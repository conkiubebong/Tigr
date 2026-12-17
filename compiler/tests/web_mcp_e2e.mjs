import { spawn } from "node:child_process";
const exe = process.argv[2];
const port = process.argv[3] || "18770";
const cli = process.argv[4] === "--cli";
const noToken = process.argv.includes("--no-token");
const childArgs = cli
  ? (noToken ? ["bridge-mcp-web", port] : ["bridge-mcp-web", port, "bridge-secret"])
  : (noToken ? [port] : [port, "bridge-secret"]);
const child = spawn(exe, childArgs, { stdio: ["pipe", "pipe", "pipe"] });
let output = "";
let error = "";
let listed = false;
let screenshotChecked = false;
let replayIndex = -1;
const replay = [
  ["ui.inspect_tree", {max_nodes:2}],
  ["ui.accessibility_tree", {max_nodes:16}],
  ["ui.pick", {x:10,y:10}],
  ["ui.click", {x:10,y:10}],
  ["ui.type", {id:"name",value:"Ada"}],
  ["ui.scroll", {x:0,y:120}],
  ["ui.highlight", {id:"name",border:"#ff0000",width:2}],
  ["ui.clear_highlight", {}],
  ["ui.watch_events", {}],
  ["ui.screenshot", {max_nodes:2}]
];
function sendReplay() {
  replayIndex += 1;
  if (replayIndex >= replay.length) return;
  const [name, arguments_] = replay[replayIndex];
  child.stdin.write(JSON.stringify({jsonrpc:"2.0",id:`replay-${replayIndex}`,method:"tools/call",params:{name,arguments:arguments_}}) + "\n");
}
child.stderr.on("data", (b) => { error += b.toString(); });
child.stdout.on("data", (b) => {
  output += b.toString();
  const at = output.indexOf("\n");
  if (at < 0) return;
  const reply = JSON.parse(output.slice(0, at));
  output = output.slice(at + 1);
  if (!listed) {
    if (!reply.result || !Array.isArray(reply.result.tools) || !reply.result.tools.some((t) => t.name === "ui.screenshot") || !reply.result.tools.some((t) => t.name === "ui.accessibility_tree")) fail("MCP tool list missing Web tree tools");
    listed = true;
    child.stdin.write(JSON.stringify({jsonrpc:"2.0",id:"7",method:"tools/call",params:{name:"ui.screenshot",arguments:{max_nodes:2}}}) + "\n");
    return;
  }
  if (!screenshotChecked) {
    if (!reply.result || !reply.result.content || !reply.result.content[0] || !String(reply.result.content[0].text).includes("tigr-ui-screenshot/1")) fail("MCP screenshot schema missing: " + JSON.stringify(reply));
    screenshotChecked = true;
    child.stdin.write(JSON.stringify({jsonrpc:"2.0",id:"8",method:"tools/call",params:{name:"ui.inspect_tree",arguments:{max_nodes:2}}}) + "\n");
    return;
  }
  if (!reply.result || !reply.result.content || reply.result.isError) fail("bad MCP result: " + JSON.stringify(reply));
  if (replayIndex < 0) { sendReplay(); return; }
  if (replayIndex < replay.length - 1) { sendReplay(); return; }
  console.log("WEB MCP STDIO E2E PASSED (interaction replay)");
  finish(0);
});
const timer = setTimeout(() => fail("timeout stdout=" + output + " stderr=" + error), 8000);
function finish(code) { clearTimeout(timer); child.kill(); process.exit(code); }
function fail(message) { console.error(message); finish(2); }
// Deliberately retain JSON whitespace here: the native wrapper must accept
// normal MCP JSON, not only the compact form emitted by JSON.stringify.
child.stdin.write('{ "jsonrpc" : "2.0", "id" : "tools", "method" : "tools/list", "params" : {} }\n');
let ws;
let attempts = 0;
function connect() {
  attempts += 1;
  const wsUrl = `ws://127.0.0.1:${port}/debug${noToken ? "" : "?token=bridge-secret"}`;
  ws = noToken
    ? new WebSocket(wsUrl, {headers:{Origin:"http://localhost:3000"}})
    : new WebSocket(wsUrl);
  ws.addEventListener("message", (event) => {
    const request = JSON.parse(event.data);
    const result = request.tool === "ui.screenshot"
      ? {schema:"tigr-ui-screenshot/1",kind:"dom",viewport:{width:320,height:200},dpr:1,tree:{nodes:[]}}
      : request.tool === "ui.accessibility_tree"
        ? {schema:"tigr-ui-accessibility/1",nodes:[],truncated:false}
      : request.tool === "ui.watch_events"
        ? {events:[]}
        : request.tool === "ui.pick"
          ? {x:10,y:10,index:-1,node:null}
          : (request.tool === "ui.click" || request.tool === "ui.type" || request.tool === "ui.scroll" || request.tool === "ui.highlight" || request.tool === "ui.clear_highlight")
            ? {applied:true}
      : {nodes:[]};
    ws.send(JSON.stringify({id:request.id,ok:true,tool:request.tool,result}));
  });
  ws.addEventListener("error", () => {
    if (attempts < 20) setTimeout(connect, 250);
    else fail("websocket error stdout=" + output + " stderr=" + error);
  });
}
connect();
