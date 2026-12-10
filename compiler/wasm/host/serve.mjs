// self_hosting/wasm/host/serve.mjs  (ONO-0408)
//
// Minimal static file server for the browser demo (fetching a .wasm needs
// http://, not file://). Serves <root> (default: the repository's
// directory two levels above self_hosting) on 127.0.0.1:<port>.
//   node serve.mjs [root] [port]
// Only GET of files below root; .wasm is served as application/wasm.

import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { resolve, join, extname, sep } from "node:path";
import { fileURLToPath } from "node:url";

const here = fileURLToPath(new URL(".", import.meta.url));
const root = resolve(process.argv[2] || join(here, "..", "..", ".."));
const port = Number(process.argv[3] || 8080);
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8", ".wasm": "application/wasm", ".txt": "text/plain; charset=utf-8" };

createServer(async (req, res) => {
  const path = resolve(join(root, decodeURIComponent(new URL(req.url, "http://x").pathname)));
  if (req.method !== "GET" || (path !== root && !path.startsWith(root + sep))) {
    res.writeHead(403).end();
    return;
  }
  try {
    const body = await readFile(path);
    res.writeHead(200, { "content-type": types[extname(path)] || "application/octet-stream" }).end(body);
  } catch {
    res.writeHead(404).end("not found");
  }
}).listen(port, "127.0.0.1", () => {
  console.log("serving " + root + " at http://127.0.0.1:" + port + "/");
});
