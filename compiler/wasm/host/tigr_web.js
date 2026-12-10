// self_hosting/wasm/host/tigr_web.js  (ONO-0408)
//
// Generic browser host for modules made by the Tigr WebAssembly back end.
// Same contract as run_node.mjs: imports env.write(ptr, len) (stdout) and
// env.exit(code); runs the export `_start`; on a non-zero exit the str at
// the exported global `tigr_trap` (if any) is the error message.
// No program logic lives here. A classic script (not a module), so the page
// also works when opened as a file:// URL with the file picker.

class TigrExit {
  constructor(code) { this.code = code; }
}

// Runs the module bytes; calls out(text) for stdout and err(text) for
// diagnostics; resolves to the exit status.
async function runTigrWasm(bytes, out, err) {
  const decoder = new TextDecoder();
  let memory = null;
  let exports = null;
  const env = {
    write(ptr, len) {
      out(decoder.decode(new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0)));
    },
    exit(code) {
      throw new TigrExit(code);
    },
  };
  try {
    const { instance } = await WebAssembly.instantiate(bytes, { env });
    exports = instance.exports;
    memory = exports.memory;
    exports._start();
    return 0;
  } catch (e) {
    if (e instanceof TigrExit) {
      const trap = exports && exports.tigr_trap ? exports.tigr_trap.value >>> 0 : 0;
      if (e.code !== 0 && trap !== 0) {
        const len = new DataView(memory.buffer).getUint32(trap + 8, true);
        err(decoder.decode(new Uint8Array(memory.buffer, trap + 16, len)));
      }
      return e.code;
    }
    err("wasm trap: " + e + "\n");
    return 134;
  }
}

function wire() {
  const output = document.getElementById("output");
  const status = document.getElementById("status");
  const out = (text) => { output.append(text); };
  const err = (text) => {
    const span = document.createElement("span");
    span.className = "err";
    span.textContent = text;
    output.append(span);
  };
  async function start(name, bytes) {
    output.textContent = "";
    status.textContent = "running " + name + " ...";
    const t0 = performance.now();
    const code = await runTigrWasm(bytes, out, err);
    status.textContent = name + ": exit status " + code + " (" + (performance.now() - t0).toFixed(1) + " ms)";
  }
  document.getElementById("file").addEventListener("change", async (ev) => {
    const file = ev.target.files[0];
    if (file) await start(file.name, await file.arrayBuffer());
  });
  const url = new URLSearchParams(location.search).get("wasm");
  if (url) {
    fetch(url)
      .then((r) => { if (!r.ok) throw new Error(r.status + " " + r.statusText); return r.arrayBuffer(); })
      .then((bytes) => start(url, bytes))
      .catch((e) => { status.textContent = "could not load " + url + ": " + e.message; });
  }
}

if (typeof document !== "undefined") wire();
