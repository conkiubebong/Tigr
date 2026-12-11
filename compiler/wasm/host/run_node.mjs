// compiler/wasm/host/run_node.mjs
//
// Node.js host for modules made by `daomai build --target wasm32`:
//   node run_node.mjs <program.wasm>
// It is tigr_web.js (the same host code as in the browser) with stdout and stderr
// connected to the process, the global WebSocket and fetch of Node 22, and timers from
// the Node event loop. It runs `_start`, keeps running while a timer, a socket or a
// request is pending, and exits with the status of the program: 0 when everything
// ended, the code given to tigr.exit otherwise (70 for a trap, with its message on
// stderr), 134 for an engine trap (a bug in generated code).
// The canvas and DOM imports of the ABI do nothing here, except that
// TIGR_TRACE_DOM=1 prints dom_set_text calls as `dom <id>: <text>` lines.

import { readFileSync, writeSync } from "node:fs";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const TigrHost = require("./tigr_web.js");

const path = process.argv[2];
if (!path) {
  process.stderr.write("usage: node run_node.mjs <program.wasm>\n");
  process.exit(2);
}

function writeAll(fd, bytes) {
  let off = 0;
  while (off < bytes.length) {
    try {
      off += writeSync(fd, bytes, off, bytes.length - off);
    } catch (e) {
      if (e.code !== "EAGAIN") throw e;
    }
  }
}

const host = TigrHost.create({
  stdout: (bytes) => writeAll(1, bytes),
  stderr: (bytes) => writeAll(2, bytes),
  domText: process.env.TIGR_TRACE_DOM ? (id, text) => writeAll(1, Buffer.from("dom " + id + ": " + text + "\n")) : undefined,
});
process.exitCode = await host.run(readFileSync(path));
