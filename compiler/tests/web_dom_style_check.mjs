import { readFileSync } from "node:fs";
import { createRequire } from "node:module";

const [wasm] = process.argv.slice(2);
if (!wasm) { console.error("usage: web_dom_style_check.mjs app.wasm"); process.exit(2); }
const require = createRequire(import.meta.url);
const TigrHost = require("../wasm/host/tigr_web.js");
const elements = new Map();
const body = { appendChild: (el) => elements.set(el.id, el) };
const document = {
  body,
  getElementById: (id) => elements.get(id) || null,
  createElement: (tag) => ({ tagName: tag.toUpperCase(), style: { cssText: "" } }),
};
const host = TigrHost.create({ document, stdout: () => {}, stderr: (bytes) => process.stderr.write(Buffer.from(bytes)) });
const status = await host.run(readFileSync(wasm));
const element = elements.get("daomaiui-test");
const expected = "color:#ffffffff;background:#112233ff;border-radius:8px;padding:12px;";
if (status !== 0 || !element || element.style.cssText !== expected) {
  console.error("WEB DOM STYLE FAIL", { status, style: element && element.style.cssText, expected });
  process.exit(1);
}
console.log("WEB DOM STYLE CHECK PASSED");
