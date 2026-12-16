import { readFileSync } from "node:fs";
import { createRequire } from "node:module";

const [wasm] = process.argv.slice(2);
if (!wasm) { console.error("usage: web_dom_tree_check.mjs app.wasm"); process.exit(2); }
const require = createRequire(import.meta.url);
const TigrHost = require("../wasm/host/tigr_web.js");
const elements = new Map();
const body = { appendChild: (el) => { el.parentNode = body; elements.set(el.id, el); } };
const document = {
  body,
  getElementById: (id) => elements.get(id) || null,
  createElement: (tag) => {
    const el = { tagName: tag.toUpperCase(), style: { cssText: "" }, children: [], firstChild: null,
      appendChild(child) { child.parentNode = el; el.children.push(child); el.firstChild = el.children[0]; elements.set(child.id, child); },
      removeChild(child) { el.children = el.children.filter((item) => item !== child); el.firstChild = el.children[0] || null; elements.delete(child.id); },
      setAttribute(name, value) { if (!el.attributes) el.attributes = {}; el.attributes[name] = value; } };
    return el;
  },
};
const host = TigrHost.create({ document, stdout: () => {}, stderr: (bytes) => process.stderr.write(Buffer.from(bytes)) });
const status = await host.run(readFileSync(wasm));
const root = elements.get("daomaiui-root");
const node = root && root.firstChild;
if (status !== 0 || !root || !node || node.tagName !== "BUTTON" || node.textContent !== "DOM button" || node.attributes["data-tigr-type"] !== "Button" || !node.style.cssText.includes("position:absolute")) {
  console.error("WEB DOM TREE FAIL", { status, root, node });
  process.exit(1);
}
console.log("WEB DOM TREE CHECK PASSED");
