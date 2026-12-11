// compiler/wasm/demo/echo_server.mjs
//
// A WebSocket echo server written against node:net only, with the HTTP upgrade
// handshake (RFC 6455 section 4) and the frame codec (section 5) done by hand; no
// packages. For the demos and checks of the WebAssembly target.
//
//   node echo_server.mjs [port]      port 0 (the default) picks a free one
//
// Prints `listening <port>` on stdout when it accepts connections. Every text or
// binary message is sent back unchanged (`ECHO_PREFIX` in the environment is put in
// front of text messages), a ping is answered with a pong, a close frame with a close
// frame. SIGTERM / stdin end stops the server.

import net from "node:net";
import crypto from "node:crypto";

const GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
const prefix = process.env.ECHO_PREFIX || "";

function frame(opcode, payload) {
  const n = payload.length;
  let head;
  if (n < 126) head = Buffer.from([0x80 | opcode, n]);
  else if (n < 65536) { head = Buffer.alloc(4); head[0] = 0x80 | opcode; head[1] = 126; head.writeUInt16BE(n, 2); }
  else { head = Buffer.alloc(10); head[0] = 0x80 | opcode; head[1] = 127; head.writeBigUInt64BE(BigInt(n), 2); }
  return Buffer.concat([head, payload]);
}

function serve(socket) {
  let buffer = Buffer.alloc(0);
  let upgraded = false;
  let message = [];
  let messageOpcode = 0;
  socket.on("error", () => {});
  socket.on("data", (chunk) => {
    buffer = Buffer.concat([buffer, chunk]);
    if (!upgraded) {
      const end = buffer.indexOf("\r\n\r\n");
      if (end < 0) return;
      const lines = buffer.subarray(0, end).toString("latin1").split("\r\n");
      buffer = buffer.subarray(end + 4);
      const headers = {};
      for (const line of lines.slice(1)) {
        const colon = line.indexOf(":");
        if (colon > 0) headers[line.slice(0, colon).trim().toLowerCase()] = line.slice(colon + 1).trim();
      }
      const key = headers["sec-websocket-key"];
      if (!key || (headers["upgrade"] || "").toLowerCase() !== "websocket") {
        socket.end("HTTP/1.1 400 Bad Request\r\nConnection: close\r\nContent-Length: 0\r\n\r\n");
        return;
      }
      const accept = crypto.createHash("sha1").update(key + GUID).digest("base64");
      socket.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n");
      upgraded = true;
    }
    for (;;) {
      if (buffer.length < 2) return;
      const fin = (buffer[0] & 0x80) !== 0;
      const opcode = buffer[0] & 0x0f;
      const masked = (buffer[1] & 0x80) !== 0;
      let length = buffer[1] & 0x7f;
      let offset = 2;
      if (length === 126) { if (buffer.length < 4) return; length = buffer.readUInt16BE(2); offset = 4; }
      else if (length === 127) { if (buffer.length < 10) return; length = Number(buffer.readBigUInt64BE(2)); offset = 10; }
      const total = offset + (masked ? 4 : 0) + length;
      if (buffer.length < total) return;
      const mask = masked ? buffer.subarray(offset, offset + 4) : null;
      const payload = Buffer.from(buffer.subarray(offset + (masked ? 4 : 0), total));
      if (mask) for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
      buffer = buffer.subarray(total);
      if (opcode === 8) { socket.end(frame(8, payload.subarray(0, 2))); return; }
      if (opcode === 9) { socket.write(frame(10, payload)); continue; }
      if (opcode === 10) continue;
      if (opcode === 1 || opcode === 2) { message = [payload]; messageOpcode = opcode; }
      else if (opcode === 0) message.push(payload);
      if (fin) {
        let body = Buffer.concat(message);
        if (messageOpcode === 1 && prefix) body = Buffer.concat([Buffer.from(prefix), body]);
        socket.write(frame(messageOpcode, body));
        message = [];
      }
    }
  });
}

const server = net.createServer(serve);
server.listen(Number(process.argv[2] || 0), "127.0.0.1", () => {
  process.stdout.write("listening " + server.address().port + "\n");
});
process.on("SIGTERM", () => process.exit(0));
process.stdin.resume();
process.stdin.on("end", () => process.exit(0));
