// Live regression for separate pointer_down/pointer_up WebSocket commands.
// The release is intentionally checked after a host turn because the Web
// bridge splits press and release into separate WASM frames.

import http from "node:http";
import crypto from "node:crypto";
import { spawn } from "node:child_process";

const [runner, wasm] = process.argv.slice(2);
if (!runner || !wasm) { console.error("usage: web_pointer_split_check.mjs run_node.mjs app.wasm"); process.exit(2); }

let phase = 0;
let failed = "";
let client = null;
let server;

function frame(text) {
  const body = Buffer.from(text, "utf8");
  return Buffer.concat([Buffer.from([0x81, body.length]), body]);
}
function send(text) { if (client) client.write(frame(text)); }

function handle(text) {
  if (phase === 0) {
    if (text !== "DAOMAIUI-DEBUG/1 web-live-token\n") failed = "handshake mismatch";
    else { phase = 1; send("OK"); send("{\"tool\":\"ui.inspect_tree\",\"arguments\":{}}\n"); }
    return;
  }
  let value;
  try { value = JSON.parse(text); } catch (e) { failed = "invalid JSON response"; return; }
  if (phase === 1) {
    if (value.ok !== true || !JSON.stringify(value).includes("Web live")) failed = "initial tree mismatch";
    else { phase = 2; send("{\"tool\":\"ui.pointer_down\",\"arguments\":{\"x\":20,\"y\":20}}\n"); }
  } else if (phase === 2) {
    if (value.ok !== true || value.tool !== "ui.pointer_down" || value.result?.applied !== true) failed = "pointer_down mismatch";
    else { phase = 3; send("{\"tool\":\"ui.pointer_up\",\"arguments\":{\"x\":20,\"y\":20}}\n"); }
  } else if (phase === 3) {
    if (value.ok !== true || value.tool !== "ui.pointer_up" || value.result?.applied !== true) failed = "pointer_up mismatch";
    else { phase = 4; setTimeout(() => send("{\"tool\":\"ui.inspect_tree\",\"arguments\":{}}\n"), 100); }
  } else if (phase === 4) {
    if (value.ok !== true || value.tool !== "ui.inspect_tree" || !JSON.stringify(value).includes('"clicked":true')) failed = "split pointer did not click";
    else { phase = 5; client.write(Buffer.from([0x88, 0])); client.end(); }
  }
}

server = http.createServer();
server.on("upgrade", (req, socket) => {
  const key = req.headers["sec-websocket-key"];
  const accept = crypto.createHash("sha1").update(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
  client = socket;
  let pending = Buffer.alloc(0);
  socket.on("data", (chunk) => {
    pending = Buffer.concat([pending, chunk]);
    while (pending.length >= 2) {
      const first = pending[0];
      const second = pending[1];
      let length = second & 127; let head = 2;
      if (length === 126) { if (pending.length < 4) return; length = pending.readUInt16BE(2); head = 4; }
      if (length === 127) { failed = "large websocket frame"; return; }
      if ((second & 128) !== 0) head += 4;
      if (pending.length < head + length) return;
      const payload = Buffer.from(pending.subarray(head, head + length));
      const mask = (second & 128) !== 0 ? pending.subarray(head - 4, head) : null;
      if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
      pending = pending.subarray(head + length);
      if ((first & 15) === 1) handle(payload.toString("utf8"));
    }
  });
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const url = "ws://127.0.0.1:" + server.address().port + "/debug";
const child = spawn(process.execPath, [runner, wasm, url], { stdio: ["ignore", "pipe", "pipe"] });
let stdout = ""; let stderr = "";
child.stdout.on("data", (b) => { stdout += b.toString(); });
child.stderr.on("data", (b) => { stderr += b.toString(); });
const code = await new Promise((resolve) => {
  const timer = setTimeout(() => { failed = "timeout phase=" + phase; try { child.kill(); } catch (e) {} resolve(124); }, 10000);
  child.on("close", (value) => { clearTimeout(timer); resolve(value); });
});
server.close();
if (code !== 0 || failed || phase !== 5) {
  console.error("WEB POINTER SPLIT FAIL", failed || ("phase=" + phase + " exit=" + code), "stdout=" + stdout, "stderr=" + stderr);
  process.exit(1);
}
console.log("WEB POINTER SPLIT CHECK PASSED");
