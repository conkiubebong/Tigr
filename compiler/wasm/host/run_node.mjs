// self_hosting/wasm/host/run_node.mjs  (ONO-0408)
//
// Generic Node.js host for modules made by the Tigr WebAssembly back end:
//   node run_node.mjs <program.wasm>
// Provides the two imports of module `env` (write(ptr, len) -> stdout,
// exit(code)), runs the export `_start`, and exits with the program's
// status: 0 when _start returns, the code given to env.exit otherwise.
// When the program stops through env.exit with a non-zero status and the
// exported global `tigr_trap` holds the address of a str object, that
// message is printed to stderr. An engine trap (a bug in generated code)
// prints the engine's message and exits with 134.

import { readFileSync, writeSync } from "node:fs";

const path = process.argv[2];
if (!path) {
  process.stderr.write("usage: node run_node.mjs <program.wasm>\n");
  process.exit(2);
}

class TigrExit {
  constructor(code) { this.code = code; }
}

let memory = null;
const env = {
  write(ptr, len) {
    if (len > 0) writeSync(1, new Uint8Array(memory.buffer, ptr >>> 0, len >>> 0));
  },
  exit(code) {
    throw new TigrExit(code);
  },
};

let status = 0;
let exports = null;
try {
  const { instance } = await WebAssembly.instantiate(readFileSync(path), { env });
  exports = instance.exports;
  memory = exports.memory;
  exports._start();
} catch (e) {
  if (e instanceof TigrExit) {
    status = e.code;
    const trap = exports && exports.tigr_trap ? exports.tigr_trap.value >>> 0 : 0;
    if (status !== 0 && trap !== 0) {
      const view = new DataView(memory.buffer);
      const len = view.getUint32(trap + 8, true);
      process.stderr.write(Buffer.from(new Uint8Array(memory.buffer, trap + 16, len)));
    }
  } else {
    process.stderr.write("wasm trap: " + (e && e.stack ? e.stack : String(e)) + "\n");
    status = 134;
  }
}
process.exitCode = status;
