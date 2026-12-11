// compiler/tests/wasm_bench/startup.mjs: node startup.mjs <program.wasm> [runs]
// Median time to compile, instantiate and run `_start` of a module in this process
// (stdout of the program is discarded), in milliseconds.
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
const require = createRequire(import.meta.url);
const TigrHost = require("../../wasm/host/tigr_web.js");
const bytes = readFileSync(process.argv[2]);
const runs = Number(process.argv[3] || 20);
const times = [];
for (let i = 0; i < runs; i++) {
  const t0 = performance.now();
  const host = TigrHost.create({ stdout: () => {}, stderr: () => {} });
  await host.run(bytes);
  times.push(performance.now() - t0);
}
times.sort((a, b) => a - b);
console.log(times[Math.floor(times.length / 2)].toFixed(2));
