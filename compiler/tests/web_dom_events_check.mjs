import { readFileSync } from "node:fs";
import { createRequire } from "node:module";

const [wasm] = process.argv.slice(2);
if (!wasm) { console.error("usage: web_dom_events_check.mjs app.wasm"); process.exit(2); }
const require = createRequire(import.meta.url);
const TigrHost = require("../wasm/host/tigr_web.js");
async function run(mode) {
  const elements = new Map();
  const body = { appendChild: (el) => elements.set(el.id, el) };
  const document = {
    body,
    getElementById: (id) => elements.get(id) || null,
    createElement: (tag) => ({ tagName: tag.toUpperCase(), value: "", getBoundingClientRect: () => ({ left: 10, top: 20 }),
      addEventListener(name, handler) { if (mode === "pointer" && name === "pointerdown") handler({ clientX: 31, clientY: 42, buttons: 1 }); if (mode === "text" && name === "input") handler({ target: { value: "typed" } }); },
      setAttribute() {} }),
  };
  const lines = [];
  const host = TigrHost.create({ document, stdout: (bytes) => lines.push(Buffer.from(bytes).toString("utf8")), stderr: (bytes) => process.stderr.write(Buffer.from(bytes)) });
  const status = await host.run(readFileSync(wasm));
  return { status, output: lines.join("") };
}
const pointer = await run("pointer");
const text = await run("text");
if (pointer.status !== 0 || !pointer.output.includes("DOM EVENTS REGISTERED 8 0") || text.status !== 0 || !text.output.includes("DOM EVENTS REGISTERED 4 1")) {
  console.error("WEB DOM EVENTS FAIL", { pointer, text });
  process.exit(1);
}
console.log("WEB DOM EVENTS CHECK PASSED");
