// Live transport check for dui_web_debug.tg. No third-party WebSocket package.
// The server verifies the shared handshake, inspect/click responses and the
// bounded 10,000-event stress contract.

import http from "node:http";
import crypto from "node:crypto";
import { spawn } from "node:child_process";

const [runner, wasm, token = "web-live-token", firstLabel = "Web live", secondLabel = "Web secondary"] = process.argv.slice(2);
if (!runner || !wasm) { console.error("usage: web_debug_bridge_check.mjs run_node.mjs app.wasm"); process.exit(2); }

let phase = 0;
let failed = "";
let client = null;
let server;

function frame(text) {
  const body = Buffer.from(text, "utf8");
  if (body.length >= 126) throw new Error("test frame is too large");
  return Buffer.concat([Buffer.from([0x81, body.length]), body]);
}

function send(text) { if (client) client.write(frame(text)); }

function handle(text) {
  console.error("server <-", JSON.stringify(text));
  if (phase === 0) {
    if (text !== "DAOMAIUI-DEBUG/1 " + token + "\n") failed = "handshake mismatch: " + JSON.stringify(text);
    else { phase = 1; send("OK"); send("{\"tool\":\"ui.inspect_tree\",\"arguments\":{}}\n"); }
    return;
  }
  let value;
  try { value = JSON.parse(text); } catch (e) { failed = "invalid JSON response: " + text; return; }
  if (phase === 1) {
    if (value.ok !== true || !JSON.stringify(value).includes(firstLabel) || !JSON.stringify(value).includes(secondLabel)) failed = "inspect response mismatch";
    else { phase = 2; setTimeout(() => send("{\"tool\":\"ui.click\",\"arguments\":{\"x\":20,\"y\":20}}\n"), 10); }
  } else if (phase === 2) {
    if (value.ok !== true || value.tool !== "ui.click" || value.result?.applied !== true) failed = "click response mismatch";
    else { phase = 3; setTimeout(() => send("{\"tool\":\"ui.inspect_tree\",\"arguments\":{}}\n"), 10); }
  } else if (phase === 3) {
    if (value.ok !== true || value.tool !== "ui.inspect_tree" || !JSON.stringify(value).includes('"clicked":true')) failed = "post-click frame mismatch";
    else { phase = 4; setTimeout(() => send("{\"tool\":\"ui.type_text\",\"arguments\":{\"text\":\"Xin chao MCP\"}}\n"), 10); }
  } else if (phase === 4) {
    if (value.ok !== true || value.tool !== "ui.type_text" || value.result?.applied !== true) failed = "type_text response mismatch";
    else { phase = 5; setTimeout(() => send("{\"tool\":\"ui.inspect_tree\",\"arguments\":{}}\n"), 10); }
  } else if (phase === 5) {
    if (value.ok !== true || value.tool !== "ui.inspect_tree" || !JSON.stringify(value).includes("Xin chao MCP")) failed = "type_text frame mismatch";
    else { phase = 6; setTimeout(() => send("{\"tool\":\"ui.stress\",\"arguments\":{\"x\":20,\"y\":20,\"repeat\":10000}}\n"), 10); }
  } else if (phase === 6) {
    if (value.ok !== true || value.tool !== "ui.stress" || value.result?.applied !== true || value.result?.repeat !== 10000) failed = "stress response mismatch";
    else { phase = 7; setTimeout(() => send("{\"tool\":\"ui.stress\",\"arguments\":{\"x\":20,\"y\":20,\"repeat\":10001}}\n"), 10); }
  } else if (phase === 7) {
    if (value.ok !== false || value.tool !== "ui.stress" || !value.error || value.error.code !== 2) failed = "stress limit response mismatch";
    else { phase = 8; if (client) { client.write(Buffer.from([0x88, 0])); client.end(); } }
  }
}

server = http.createServer();
server.on("upgrade", (req, socket) => {
  const key = req.headers["sec-websocket-key"];
  if (!key) { socket.destroy(); return; }
  const accept = crypto.createHash("sha1").update(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").digest("base64");
  socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
  client = socket;
  console.error("server: websocket connected");
  let pending = Buffer.alloc(0);
  socket.on("data", (chunk) => {
    pending = Buffer.concat([pending, chunk]);
    while (pending.length >= 2) {
      const first = pending[0]; const second = pending[1];
      let length = second & 127; let head = 2;
      if (length === 126) { if (pending.length < 4) return; length = pending.readUInt16BE(2); head = 4; }
      else if (length === 127) { failed = "large websocket frame"; return; }
      const masked = (second & 128) !== 0;
      if (masked) head += 4;
      if (pending.length < head + length) return;
      let payload = Buffer.from(pending.subarray(head, head + length));
      if (masked) { const mask = pending.subarray(head - 4, head); for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3]; }
      pending = pending.subarray(head + length);
      if ((first & 15) === 1) handle(payload.toString("utf8"));
    }
  });
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const url = "ws://127.0.0.1:" + server.address().port + "/debug";
const child = spawn(process.execPath, [runner, wasm, url], { stdio: ["ignore", "pipe", "pipe"] });
let stdout = "";
child.stdout.on("data", (b) => { stdout += b.toString(); });
let stderr = "";
child.stderr.on("data", (b) => { stderr += b.toString(); });
const code = await new Promise((resolve) => {
  const timer = setTimeout(() => { failed = "timeout phase=" + phase; try { child.kill(); } catch (e) {} resolve(124); }, 10000);
  child.on("close", (value) => { clearTimeout(timer); resolve(value); });
});
server.close();
if (code !== 0 || failed || phase !== 8) {
  console.error("WEB DEBUG BRIDGE FAIL", failed || ("phase=" + phase + " exit=" + code), "stdout=" + stdout, "stderr=" + stderr);
  process.exit(1);
}
console.log("WEB DEBUG BRIDGE LIVE CHECK PASSED");
