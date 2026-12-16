// compiler/wasm/host/tigr_web.js
//
// The host of modules made by `daomai build --target wasm32`: a classic script (no
// build step, no module syntax) that works in a browser page and, through
// `require`, under Node.js (run_node.mjs). The ABI it implements, the imports of the
// module `tigr`, the exports it expects and the events it delivers, is written down in
// README_WASM.md. No program logic lives here.
//
//   const host = TigrHost.create({ stdout, stderr, canvas, document, ... });
//   const status = await host.run(bytes);   // runs _start; resolves when the program
//                                           // ended (exit) or became idle for good
//
// Event model. A page cannot block: `_start` runs the module-level code and returns;
// after that the module is entered again only through its export
// `tigr_event(kind, a, b, c)`, for timers, network, input and frames. The program
// registers interest with the imports (set_timeout, ws_open, fetch, request_frame) and
// returns to the browser when idle.

(function (root) {
  "use strict";

  // Event kinds delivered to tigr_event (README_WASM.md).
  var EV = { TIMER: 1, WS_OPEN: 2, WS_MESSAGE: 3, WS_CLOSE: 4, WS_ERROR: 5, KEY: 7, POINTER: 8, FRAME: 9, TEXT: 10 };

  function TigrExit(code) { this.code = code; }

  function create(options) {
    options = options || {};
    var decoder = new TextDecoder("utf-8");
    var encoder = new TextEncoder();
    var env = {
      setTimeout: options.setTimeout || root.setTimeout.bind(root),
      clearTimeout: options.clearTimeout || root.clearTimeout.bind(root),
      now: options.now || function () { return (root.performance || Date).now(); },
      WebSocket: options.WebSocket || root.WebSocket,
      fetch: options.fetch || (root.fetch ? root.fetch.bind(root) : undefined),
      requestAnimationFrame: options.requestAnimationFrame || (root.requestAnimationFrame ? root.requestAnimationFrame.bind(root) : undefined),
      document: options.document || root.document,
    };
    var stdout = options.stdout || function (bytes) { console.log(decoder.decode(bytes)); };
    var stderr = options.stderr || function (bytes) { console.error(decoder.decode(bytes)); };
    var startedAt = env.now();
    var args = (options.args || ["tigr.wasm"]).slice();

    var instance = null;
    var memory = null;
    var exports = null;
    var ended = false;
    var status = 0;
    var resolveRun = null;
    var pending = 0; // timers + open sockets + requests + frame requests
    var timers = new Map();
    var sockets = new Map();
    var inbox = new Map(); // id -> queue of Uint8Array (ws messages) / response bodies
    var domTextInbox = new Map();
    var domBound = new Set();
    var domInputIds = new Map();
    var domInputNames = new Map();
    var nextDomInputId = 1;
    var canvas = null;
    var ctx = null;
    var canvasClipBaseline = false;
    var keepAlive = options.keepAlive === true;

    function bytes(ptr, len) { return new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0); }
    function text(ptr, len) { return decoder.decode(bytes(ptr, len)); }
    function copyOut(ptr, len) { return new Uint8Array(bytes(ptr, len)); }

    function flush() { if (options.flush) options.flush(); }

    function finish(code) {
      if (ended) return;
      ended = true;
      flush();
      status = code;
      timers.forEach(function (t) { env.clearTimeout(t); });
      timers.clear();
      sockets.forEach(function (s) { try { s.close(); } catch (e) { /* ignore */ } });
      sockets.clear();
      if (resolveRun) resolveRun(status);
    }

    function failure(e) {
      if (e instanceof TigrExit) { finish(e.code); return; }
      if (e instanceof RangeError && /call stack/i.test(String(e.message))) {
        stderr(encoder.encode("trap: stack overflow\n"));
        finish(70);
        return;
      }
      if (e instanceof WebAssembly.RuntimeError && /out of bounds/.test(String(e.message))) {
        stderr(encoder.encode("trap: memory access out of bounds\n"));
        finish(70);
        return;
      }
      stderr(encoder.encode("wasm trap: " + (e && e.stack ? e.stack : String(e)) + "\n"));
      finish(134);
    }

    // Enter the module at tigr_event; an exit or a trap ends the program.
    function dispatch(kind, a, b, c) {
      if (ended || !exports || !exports.tigr_event) return;
      if (options.domStyleTrace) console.error("dispatch " + kind + " " + a + " " + b);
      try {
        exports.tigr_event(kind | 0, a | 0, b | 0, c | 0);
      } catch (e) { failure(e); return; }
      flush();
      idleCheck();
    }

    function idleCheck() {
      if (!ended && pending === 0 && !keepAlive) finish(0);
    }

    var lineBuffer = [];
    function writeOut(fd, ptr, len) {
      var chunk = copyOut(ptr, len);
      (fd === 2 ? stderr : stdout)(chunk);
    }

    function ensureCanvas(w, h) {
      if (ctx && canvasClipBaseline) { ctx.restore(); canvasClipBaseline = false; }
      var doc = env.document;
      if (options.canvas) canvas = options.canvas;
      else if (doc) {
        canvas = doc.getElementById("tigr-canvas");
        if (!canvas) { canvas = doc.createElement("canvas"); canvas.id = "tigr-canvas"; doc.body.appendChild(canvas); }
      }
      if (canvas) {
        if (w > 0) canvas.width = w;
        if (h > 0) canvas.height = h;
        ctx = canvas.getContext("2d");
        if (ctx) { ctx.save(); canvasClipBaseline = true; }
      }
    }

    function css(rgba) {
      rgba = rgba >>> 0;
      return "rgba(" + ((rgba >>> 24) & 255) + "," + ((rgba >>> 16) & 255) + "," + ((rgba >>> 8) & 255) + "," + ((rgba & 255) / 255) + ")";
    }

    var imports = {
      // ---- output and process
      write: function (fd, ptr, len) { if (len > 0) writeOut(fd, ptr, len); },
      exit: function (code) { throw new TigrExit(code); },
      console_log: function (level, ptr, len) {
        var line = text(ptr, len);
        if (level === 2) console.error(line); else if (level === 1) console.warn(line); else console.log(line);
      },
      now_ms: function () { return BigInt(Math.floor(env.now() - startedAt)); },
      argc: function () { return args.length; },
      argv: function (i, dst, cap) {
        if (i < 0 || i >= args.length) return -1;
        var raw = encoder.encode(args[i]);
        var n = Math.min(raw.length, cap >>> 0);
        if (n > 0) bytes(dst, n).set(raw.subarray(0, n));
        return raw.length;
      },
      now_us: function () { return BigInt(Math.floor((env.now() - startedAt) * 1000)); },
      math_sin: Math.sin, math_cos: Math.cos, math_exp: Math.exp, math_log: Math.log,
      // ---- timers
      set_timeout: function (ms, id) {
        if (timers.has(id)) { env.clearTimeout(timers.get(id)); pending--; }
        pending++;
        var t = env.setTimeout(function () { timers.delete(id); pending--; dispatch(EV.TIMER, id, 0, 0); }, Math.max(0, ms >>> 0));
        timers.set(id, t);
      },
      clear_timeout: function (id) {
        if (timers.has(id)) { env.clearTimeout(timers.get(id)); timers.delete(id); pending--; idleCheck(); }
      },
      // ---- WebSocket
      ws_open: function (id, urlPtr, urlLen) {
        if (!env.WebSocket) { dispatch(EV.WS_ERROR, id, 0, 0); return; }
        var ws;
        try { ws = new env.WebSocket(text(urlPtr, urlLen)); } catch (e) { dispatch(EV.WS_ERROR, id, 0, 0); return; }
        ws.binaryType = "arraybuffer";
        sockets.set(id, ws);
        inbox.set(id, []);
        pending++;
        ws.onopen = function () { dispatch(EV.WS_OPEN, id, 0, 0); };
        ws.onmessage = function (ev) {
          var data = typeof ev.data === "string" ? encoder.encode(ev.data) : new Uint8Array(ev.data);
          inbox.get(id).push(data);
          dispatch(EV.WS_MESSAGE, id, data.length, typeof ev.data === "string" ? 0 : 1);
        };
        ws.onerror = function () { dispatch(EV.WS_ERROR, id, 0, 0); };
        ws.onclose = function (ev) {
          if (sockets.get(id) === ws) { sockets.delete(id); pending--; }
          dispatch(EV.WS_CLOSE, id, ev.code | 0, 0);
        };
      },
      ws_send: function (id, ptr, len, binary) {
        var ws = sockets.get(id);
        if (!ws || ws.readyState !== 1) return -1;
        var data = copyOut(ptr, len);
        ws.send(binary ? data : decoder.decode(data));
        return 0;
      },
      ws_take: function (id, dst) {
        var q = inbox.get(id);
        if (!q || q.length === 0) return -1;
        var msg = q.shift();
        bytes(dst, msg.length).set(msg);
        return msg.length;
      },
      ws_close: function (id, code) {
        var ws = sockets.get(id);
        if (ws) { try { ws.close(code === 0 ? 1000 : code); } catch (e) { /* ignore */ } }
      },
      // ---- fetch
      fetch: function (id, urlPtr, urlLen, bodyPtr, bodyLen) {
        if (!env.fetch) { dispatch(EV.FETCH, id, 0, 0); return; }
        var init = { method: "GET" };
        if (bodyPtr !== 0) { init.method = "POST"; init.body = copyOut(bodyPtr, bodyLen); }
        pending++;
        env.fetch(text(urlPtr, urlLen), init).then(function (r) {
          return r.arrayBuffer().then(function (buf) { return { status: r.status, body: new Uint8Array(buf) }; });
        }).catch(function () { return { status: 0, body: new Uint8Array(0) }; }).then(function (res) {
          pending--;
          inbox.set(-id - 1, [res.body]);
          dispatch(EV.FETCH, id, res.status, res.body.length);
        });
      },
      fetch_take: function (id, dst) {
        var q = inbox.get(-id - 1);
        if (!q || q.length === 0) return -1;
        var body = q.shift();
        bytes(dst, body.length).set(body);
        inbox.delete(-id - 1);
        return body.length;
      },
      // ---- frames and input
      request_frame: function () {
        if (!env.requestAnimationFrame) { dispatch(EV.FRAME, 0, 0, 0); return; }
        pending++;
        env.requestAnimationFrame(function (t) { pending--; dispatch(EV.FRAME, t | 0, 0, 0); });
      },
      // ---- canvas
      canvas_init: function (w, h) { ensureCanvas(w, h); },
      canvas_fill_rect: function (x, y, w, h, rgba) { if (ctx) { ctx.fillStyle = css(rgba); ctx.fillRect(x, y, w, h); } },
      canvas_fill_rrect: function (x, y, w, h, radius, rgba) {
        if (!ctx) return;
        radius = Math.max(0, Math.min(radius, Math.abs(w) / 2, Math.abs(h) / 2));
        ctx.beginPath();
        if (ctx.roundRect) ctx.roundRect(x, y, w, h, radius);
        else { ctx.rect(x, y, w, h); }
        ctx.fillStyle = css(rgba); ctx.fill();
      },
      canvas_stroke_rrect: function (x, y, w, h, radius, width, rgba) {
        if (!ctx || width <= 0) return;
        radius = Math.max(0, Math.min(radius, Math.abs(w) / 2, Math.abs(h) / 2));
        ctx.beginPath();
        if (ctx.roundRect) ctx.roundRect(x + width / 2, y + width / 2, w - width, h - width, Math.max(0, radius - width / 2));
        else { ctx.rect(x + width / 2, y + width / 2, w - width, h - width); }
        ctx.strokeStyle = css(rgba); ctx.lineWidth = width; ctx.stroke();
      },
      canvas_line: function (x0, y0, x1, y1, width, rgba) {
        if (!ctx) return;
        ctx.beginPath(); ctx.moveTo(x0, y0); ctx.lineTo(x1, y1);
        ctx.strokeStyle = css(rgba); ctx.lineWidth = Math.max(1, width); ctx.stroke();
      },
      canvas_clip_rect: function (x, y, w, h) {
        if (!ctx) return;
        // canvas_init establishes one saved baseline. Each CLIP replaces the
        // previous absolute clip so the draw-list contract does not accumulate
        // stale intersections across frames.
        ctx.restore(); ctx.save(); ctx.beginPath(); ctx.rect(x, y, w, h); ctx.clip();
      },
      canvas_draw_rgba: function (x, y, w, h, ptr) {
        if (!ctx) return;
        var data = new Uint8ClampedArray(copyOut(ptr, w * h * 4).buffer);
        ctx.putImageData(new ImageData(data, w, h), x, y);
      },
      canvas_text: function (x, y, ptr, len, rgba, size) {
        if (!ctx) return;
        ctx.fillStyle = css(rgba);
        ctx.font = (size || 14) + "px sans-serif";
        ctx.textBaseline = "top";
        ctx.fillText(text(ptr, len), x, y);
      },
      // ---- DOM
      dom_set_text: function (idPtr, idLen, ptr, len) {
        var doc = env.document;
        if (!doc) { if (options.domText) options.domText(text(idPtr, idLen), text(ptr, len)); return; }
        var id = text(idPtr, idLen);
        var el = doc.getElementById(id);
        if (!el) { el = doc.createElement("div"); el.id = id; doc.body.appendChild(el); }
        el.textContent = text(ptr, len);
      },
      dom_set_style: function (idPtr, idLen, ptr, len) {
        var doc = env.document;
        var id = text(idPtr, idLen);
        var value = text(ptr, len);
        if (!doc) { if (options.domStyle) options.domStyle(id, value); return; }
        var el = doc.getElementById(id);
        if (!el) { el = doc.createElement("div"); el.id = id; doc.body.appendChild(el); }
        el.style.cssText = value;
      },
      dom_create: function (tagPtr, tagLen, idPtr, idLen, parentPtr, parentLen) {
        var doc = env.document;
        if (!doc) return;
        var id = text(idPtr, idLen);
        var el = doc.getElementById(id);
        if (el) return;
        el = doc.createElement(text(tagPtr, tagLen));
        el.id = id;
        var parent = parentLen > 0 ? doc.getElementById(text(parentPtr, parentLen)) : doc.body;
        (parent || doc.body).appendChild(el);
      },
      dom_clear: function (idPtr, idLen) {
        var doc = env.document;
        if (!doc) return;
        var el = doc.getElementById(text(idPtr, idLen));
        if (!el) return;
        while (el.firstChild) el.removeChild(el.firstChild);
      },
      dom_set_attr: function (idPtr, idLen, namePtr, nameLen, ptr, len) {
        var doc = env.document;
        if (!doc) return;
        var el = doc.getElementById(text(idPtr, idLen));
        if (el) el.setAttribute(text(namePtr, nameLen), text(ptr, len));
      },
      dom_bind_input: function (idPtr, idLen) {
        var doc = env.document;
        if (!doc) return 0;
        var id = text(idPtr, idLen);
        var el = doc.getElementById(id);
        if (!el) return 0;
        if (domInputIds.has(id)) return domInputIds.get(id);
        var inputId = nextDomInputId++;
        domInputIds.set(id, inputId);
        domInputNames.set(inputId, id);
        domBound.add(id);
        var pointer = function (e) {
          var r = el.getBoundingClientRect();
          dispatch(EV.POINTER, Math.round(e.clientX - r.left), Math.round(e.clientY - r.top), e.buttons | 0);
        };
        ["pointermove", "pointerdown", "pointerup"].forEach(function (name) { el.addEventListener(name, pointer); });
        el.addEventListener("input", function (e) {
          var value = e && e.target && typeof e.target.value === "string" ? e.target.value : "";
          var raw = encoder.encode(value);
          domTextInbox.set(inputId, raw);
          dispatch(EV.TEXT, inputId, raw.length, 0);
        });
        return inputId;
      },
      dom_text_take: function (inputId, dst) {
        var raw = domTextInbox.get(inputId);
        if (!raw) return -1;
        bytes(dst, raw.length).set(raw);
        domTextInbox.delete(inputId);
        return raw.length;
      },
    };
    // Browser input is wired by the page script through host.input(...).
    var api = {
      EV: EV,
      imports: imports,
      dispatch: dispatch,
      run: function (wasmBytes) {
        return new Promise(function (resolve) {
          resolveRun = resolve;
          WebAssembly.instantiate(wasmBytes, hostImports(wasmBytes)).then(function (r) {
            instance = r.instance;
            exports = instance.exports;
            memory = exports.memory;
            try {
              exports._start();
            } catch (e) { failure(e); return; }
            flush();
            idleCheck();
          }, failure);
        });
      },
      input: function (kind, a, b, c) { dispatch(kind, a, b, c); },
      memoryBytes: function () { return memory ? memory.buffer.byteLength : 0; },
      // Forward keyboard and pointer events of a page to the program (EV.KEY, EV.POINTER).
      attachInput: function (target) {
        var doc = env.document;
        if (!doc) return;
        doc.addEventListener("keydown", function (e) { dispatch(EV.KEY, e.keyCode, 1, 0); });
        doc.addEventListener("keyup", function (e) { dispatch(EV.KEY, e.keyCode, 0, 0); });
        var pointer = function (e) {
          var r = (target || canvas || doc.body).getBoundingClientRect();
          dispatch(EV.POINTER, Math.round(e.clientX - r.left), Math.round(e.clientY - r.top), e.buttons | 0);
        };
        ["pointermove", "pointerdown", "pointerup"].forEach(function (name) { (target || doc).addEventListener(name, pointer); });
      },
    };

    function hostImports(wasmBytes) {
      var wanted = WebAssembly.Module.imports(new WebAssembly.Module(wasmBytes));
      var out = {};
      wanted.forEach(function (imp) {
        if (!out[imp.module]) out[imp.module] = {};
        var fn = imp.module === "tigr" ? imports[imp.name] : undefined;
        if (!fn) {
          fn = function () { throw new Error("host import " + imp.module + "." + imp.name + " is not provided by this host"); };
        }
        out[imp.module][imp.name] = fn;
      });
      return out;
    }
    return api;
  }

  var exported = { create: create, EV: EV, TigrExit: TigrExit };
  if (typeof module === "object" && module && module.exports) module.exports = exported;
  else root.TigrHost = exported;
})(typeof globalThis !== "undefined" ? globalThis : this);
