// compiler/wasm/host/serve.mjs
//
// A minimal static file server for trying the browser host: `node serve.mjs [root] [port]`
// serves `root` (default: the repository folder above compiler/) on 127.0.0.1 and prints
// `serving <root> on http://127.0.0.1:<port>/`. Port 0 (the default 8080) picks a free one.
// Used by compiler/tests/wasm_browser_check.mjs with an explicit root.

import http from "node:http";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(process.argv[2] || path.join(here, "..", "..", ".."));
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".css": "text/css" };

http.createServer(async (req, res) => {
  const name = decodeURIComponent(new URL(req.url, "http://x").pathname);
  const file = path.resolve(root, "." + name);
  if (!file.startsWith(root)) { res.writeHead(403); res.end(); return; }
  try {
    const data = await readFile(file);
    res.writeHead(200, { "Content-Type": types[path.extname(file)] || "application/octet-stream" });
    res.end(data);
  } catch (e) {
    res.writeHead(404); res.end("not found");
  }
}).listen(Number(process.argv[3] || 8080), "127.0.0.1", function () {
  console.log("serving " + root + " on http://127.0.0.1:" + this.address().port + "/");
});
