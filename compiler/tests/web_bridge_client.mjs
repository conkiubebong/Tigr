const port = process.argv[2] || "18766";
const token = process.argv[3] || "bridge-secret";
const origin = process.argv[4] || "http://localhost:3000";
const query = token === "" ? "" : `?token=${encodeURIComponent(token)}`;
const ws = new WebSocket(`ws://127.0.0.1:${port}/debug${query}`, {headers: {Origin: origin}});
const timeout = setTimeout(() => { console.error("bridge client timeout"); process.exit(2); }, 5000);
ws.addEventListener("open", () => {
  ws.send(JSON.stringify({ id: "1", tool: "ui.inspect_tree", arguments: {} }));
});
ws.addEventListener("message", (event) => {
  clearTimeout(timeout);
  const reply = JSON.parse(event.data);
  if (!reply.ok || reply.tool !== "ui.inspect_tree") process.exit(3);
  console.log("WEB BRIDGE CLIENT PASSED");
  ws.close();
  process.exit(0);
});
ws.addEventListener("error", () => process.exit(4));
