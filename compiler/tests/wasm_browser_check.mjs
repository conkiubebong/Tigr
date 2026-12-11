// compiler/tests/wasm_browser_check.mjs
//
// Runs a wasm32 program in a headless Chrome or Edge and compares what it prints.
//   node wasm_browser_check.mjs <browser.exe> <program.wasm> <expected-stdout-file> [program arguments...]
// A static server (host/serve.mjs logic, rooted at the folder of the program and the
// host files) serves host/index.html, which loads tigr_web.js and the module; the page
// is driven over the DevTools protocol: console.log lines of the page are the program's
// stdout. Exit status 0 when the lines equal the expected file, 1 otherwise, 2 for a
// setup problem. No packages: node:http, node:child_process and the global WebSocket.

import http from "node:http";
import { spawn } from "node:child_process";
import { readFileSync, mkdtempSync, rmSync, existsSync, copyFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const [browser, wasmPath, expectedPath, ...programArgs] = process.argv.slice(2);
if (!browser || !wasmPath || !expectedPath) { console.error("usage: wasm_browser_check.mjs browser program.wasm expected.txt [args]"); process.exit(2); }
const hostDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "wasm", "host");
const types = { ".html": "text/html", ".js": "text/javascript", ".wasm": "application/wasm" };

const server = http.createServer((req, res) => {
  const name = decodeURIComponent(new URL(req.url, "http://x").pathname);
  const file = name === "/program.wasm" ? path.resolve(wasmPath) : path.join(hostDir, path.basename(name));
  if (!existsSync(file)) { res.writeHead(404); res.end(); return; }
  res.writeHead(200, { "Content-Type": types[path.extname(file)] || "application/octet-stream" });
  res.end(readFileSync(file));
});
await new Promise((r) => server.listen(0, "127.0.0.1", r));
const pagePort = server.address().port;

const profile = mkdtempSync(path.join(tmpdir(), "tigr-browser-"));
const chrome = spawn(browser, ["--headless=new", "--remote-debugging-port=0", "--user-data-dir=" + profile, "--no-first-run",
  "--no-default-browser-check", "--disable-gpu", "--disable-extensions", "about:blank"], { stdio: "ignore" });
function cleanup() {
  try { chrome.kill(); } catch (e) { /* ignore */ }
  server.close();
  setTimeout(() => { try { rmSync(profile, { recursive: true, force: true }); } catch (e) { /* ignore */ } }, 1500);
}
function die(code, message) { console.error(message); cleanup(); setTimeout(() => process.exit(code), 100); }

// DevToolsActivePort: line 1 the port, line 2 the browser endpoint path
let endpoint = null;
for (let i = 0; i < 100 && !endpoint; i++) {
  const f = path.join(profile, "DevToolsActivePort");
  if (existsSync(f)) {
    const lines = readFileSync(f, "utf8").split("\n");
    if (lines.length >= 2 && lines[1]) endpoint = "ws://127.0.0.1:" + lines[0].trim() + lines[1].trim();
  }
  if (!endpoint) await new Promise((r) => setTimeout(r, 100));
}
if (!endpoint) die(2, "the browser did not open a DevTools port");

const ws = new WebSocket(endpoint);
await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = () => reject(new Error("DevTools connection failed")); }).catch((e) => die(2, e.message));
let nextId = 1;
const waiting = new Map();
const lines = [];
let finished = false;
let sessionId = null;
ws.onmessage = (event) => {
  const m = JSON.parse(event.data);
  if (m.id && waiting.has(m.id)) { waiting.get(m.id)(m.result || m.error); waiting.delete(m.id); return; }
  if (m.method === "Runtime.consoleAPICalled" && m.params.type === "log") {
    const text = m.params.args.map((a) => (a.value !== undefined ? String(a.value) : a.description || "")).join(" ");
    if (text.startsWith("tigr: exit ")) finished = text;
    else lines.push(text);
  }
  if (m.method === "Runtime.exceptionThrown") lines.push("EXCEPTION " + JSON.stringify(m.params.exceptionDetails.exception || m.params.exceptionDetails.text));
};
const send = (method, params, session) => new Promise((resolve) => {
  const id = nextId++;
  waiting.set(id, resolve);
  ws.send(JSON.stringify({ id, method, params: params || {}, sessionId: session }));
});

const created = await send("Target.createTarget", { url: "about:blank" });
const attached = await send("Target.attachToTarget", { targetId: created.targetId, flatten: true });
sessionId = attached.sessionId;
await send("Runtime.enable", {}, sessionId);
await send("Page.enable", {}, sessionId);
const query = "wasm=/program.wasm" + programArgs.map((a) => "&arg=" + encodeURIComponent(a)).join("");
await send("Page.navigate", { url: "http://127.0.0.1:" + pagePort + "/index.html?" + query }, sessionId);

const deadline = Date.now() + 40000;
while (!finished && Date.now() < deadline) await new Promise((r) => setTimeout(r, 100));
const expected = readFileSync(expectedPath, "utf8").replace(/\r\n/g, "\n").replace(/\n$/, "").split("\n");
const same = finished === "tigr: exit 0" && JSON.stringify(lines) === JSON.stringify(expected);
console.log(same ? "BROWSER-OK " + lines.length + " lines, " + finished
  : "BROWSER-FAIL " + (finished || "no exit within 40 s") + "; got " + JSON.stringify(lines.slice(0, 5)) + " ... expected " + JSON.stringify(expected.slice(0, 5)) + " ...");
cleanup();
setTimeout(() => process.exit(same ? 0 : 1), 100);
