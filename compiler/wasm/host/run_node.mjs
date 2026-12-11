// compiler/wasm/host/run_node.mjs
//
// Node.js host for modules made by `daomai build --target wasm32`:
//   node run_node.mjs <program.wasm> [arguments...]   (sys.argv is [program.wasm, arguments...])
// It is tigr_web.js (the same host code as in the browser) with stdout and stderr
// connected to the process, the global WebSocket and fetch of Node 22, and timers from
// the Node event loop. It runs `_start`, keeps running while a timer, a socket or a
// request is pending, and exits with the status of the program: 0 when everything
// ended, the code given to tigr.exit otherwise (70 for a trap, with its message on
// stderr), 134 for an engine trap (a bug in generated code).
//
// The program runs in a worker thread with a 256 MiB stack, so that a recursion as deep
// as the 100,000 calls the Windows executables allow fits (a browser page has the
// engine's own, smaller limit; its overflow is also `trap: stack overflow`, status 70).
// The canvas and DOM imports of the ABI do nothing here, except that TIGR_TRACE_DOM=1
// prints dom_set_text calls as `dom <id>: <text>` lines, and TIGR_REPORT_MEMORY=1 prints
// the size of linear memory at the end (`memory: N bytes`) on stderr.

import { readFileSync, writeSync } from "node:fs";
import { createRequire } from "node:module";
import { Worker, isMainThread, workerData, parentPort } from "node:worker_threads";

const require = createRequire(import.meta.url);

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

async function runProgram(path, extraArgs) {
  const TigrHost = require("./tigr_web.js");
  // stdout is collected and written when the program becomes idle (or 64 KiB are
  // waiting): a write system call per print line is slow on some systems.
  let pending = [];
  let pendingBytes = 0;
  const flushOut = () => {
    if (pendingBytes > 0) {
      writeAll(1, Buffer.concat(pending));
      pending = [];
      pendingBytes = 0;
    }
  };
  const host = TigrHost.create({
    args: [path].concat(extraArgs),
    stdout: (bytes) => {
      pending.push(Buffer.from(bytes));
      pendingBytes += bytes.length;
      if (pendingBytes > 65536) flushOut();
    },
    stderr: (bytes) => { flushOut(); writeAll(2, bytes); },
    flush: flushOut,
    domText: process.env.TIGR_TRACE_DOM ? (id, text) => writeAll(1, Buffer.from("dom " + id + ": " + text + "\n")) : undefined,
  });
  const status = await host.run(readFileSync(path));
  flushOut();
  if (process.env.TIGR_REPORT_MEMORY) writeAll(2, Buffer.from("memory: " + host.memoryBytes() + " bytes\n"));
  return status;
}

if (isMainThread) {
  const path = process.argv[2];
  if (!path) {
    process.stderr.write("usage: node run_node.mjs <program.wasm>\n");
    process.exit(2);
  }
  const worker = new Worker(new URL(import.meta.url), {
    workerData: { path, extraArgs: process.argv.slice(3) },
    resourceLimits: { stackSizeMb: 256, maxOldGenerationSizeMb: 4096 },
    stdout: false,
    stderr: false,
  });
  worker.on("message", (status) => { process.exitCode = status; });
  worker.on("error", (e) => {
    process.stderr.write("host error: " + (e && e.stack ? e.stack : String(e)) + "\n");
    process.exitCode = 134;
  });
} else {
  const status = await runProgram(workerData.path, workerData.extraArgs);
  parentPort.postMessage(status);
}
