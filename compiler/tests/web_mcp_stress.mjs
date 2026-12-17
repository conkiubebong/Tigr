import { spawn } from "node:child_process";

const exe = process.argv[2];
const port = process.argv[3] || "18782";
const count = Number(process.argv[4] || "20");
const cli = process.argv[5] === "--cli";
const args = cli ? ["bridge-mcp-web", port, "bridge-secret"] : [port, "bridge-secret"];
const child = spawn(exe, args, { stdio: ["pipe", "pipe", "pipe"] });
let stdout = "";
let stderr = "";
let sent = 0;
let received = 0;
let finished = false;
const deadline = setTimeout(() => fail("stress timeout stdout=" + stdout + " stderr=" + stderr), 45000);

function finish() {
  if (finished) return;
  finished = true;
  clearTimeout(deadline);
  child.kill();
  console.log(`WEB MCP STRESS PASSED (${count} commands)`);
  process.exit(0);
}
function fail(message) {
  if (finished) return;
  finished = true;
  clearTimeout(deadline);
  child.kill();
  console.error(message);
  process.exit(2);
}
function sendNext() {
  if (sent >= count) return;
  sent += 1;
  child.stdin.write(JSON.stringify({
    jsonrpc: "2.0", id: String(sent), method: "tools/call",
    params: { name: sent % 2 === 0 ? "ui.accessibility_tree" : "ui.inspect_tree", arguments: {max_nodes:32} }
  }) + "\n");
}

child.stderr.on("data", b => { stderr += b.toString(); });
child.stdout.on("data", b => {
  stdout += b.toString();
  let at = stdout.indexOf("\n");
  while (at >= 0) {
    const line = stdout.slice(0, at).trim();
    stdout = stdout.slice(at + 1);
    if (line !== "") {
      let reply;
      try { reply = JSON.parse(line); } catch (e) { fail("invalid MCP response: " + line); return; }
      if (!reply.result || !reply.result.content) { fail("bad MCP response"); return; }
      received += 1;
      if (received === count) { finish(); return; }
      sendNext();
    }
    at = stdout.indexOf("\n");
  }
});
child.on("error", e => fail("child error: " + e.message));

let ws;
let attempts = 0;
let connected = false;
function connect() {
  attempts += 1;
  ws = new WebSocket(`ws://127.0.0.1:${port}/debug?token=bridge-secret`);
  ws.addEventListener("message", event => {
    const request = JSON.parse(event.data);
    ws.send(JSON.stringify({ id: request.id, ok: true, tool: request.tool, result: request.tool === "ui.accessibility_tree" ? {schema:"tigr-ui-accessibility/1",nodes:[],truncated:false} : { nodes: [] } }));
  });
  ws.addEventListener("open", () => { connected = true; });
  ws.addEventListener("error", () => {
    if (connected) return;
    if (attempts < 40) setTimeout(connect, 250);
    else fail("WebSocket connection failed stdout=" + stdout + " stderr=" + stderr);
  });
}
sendNext();
connect();
