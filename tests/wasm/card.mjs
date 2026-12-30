// Runs the modules it is given in a browser without a window, on its graphics
// card. Like run.mjs, each one leaves what it prints in a file beside it, then
// how many loops the card ran and gave back.
//
//     node card.mjs [--soft] FILE.js…
//
// With `--soft` the card is one that Chromium plays on the processor. This
// ends with 3 when there is no browser or no card here.
import { spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";

const soft = process.argv.includes("--soft");
const files = process.argv.slice(2).filter((a) => a !== "--soft");
const folder = dirname(files[0]);
const browsers = [
  process.env.CHROME,
  "chromium",
  "google-chrome",
  "chromium-browser",
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
];

const types = { js: "text/javascript", wasm: "application/wasm", html: "text/html" };
const server = createServer((asked, answer) => {
  const name = basename(new URL(asked.url, "http://localhost").pathname) || "index.html";
  const headers = {
    "content-type": types[name.split(".").pop()] ?? "text/plain",
    // The page has threads and shared memory with these.
    "cross-origin-opener-policy": "same-origin",
    "cross-origin-embedder-policy": "require-corp",
  };
  if (name === "index.html") return answer.writeHead(200, headers).end("<!doctype html><title>card</title>");
  if (!existsSync(join(folder, name))) return answer.writeHead(404).end();
  answer.writeHead(200, headers).end(readFileSync(join(folder, name)));
});
await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
const home = `http://127.0.0.1:${server.address().port}/`;

const profile = mkdtempSync(join(tmpdir(), "zeus-card-"));
let chromium;
async function start() {
  const card = soft
    ? ["--use-webgpu-adapter=swiftshader", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"]
    : ["--enable-features=Vulkan", "--use-angle=vulkan"];
  const options = ["--headless=new", "--no-sandbox", "--no-first-run", "--remote-debugging-port=0"];
  for (const program of browsers.filter(Boolean)) {
    const all = [...options, `--user-data-dir=${profile}`, "--enable-unsafe-webgpu", ...card, "about:blank"];
    const started = spawn(program, all, { stdio: ["ignore", "ignore", "pipe"] });
    const address = await new Promise((resolve) => {
      let text = "";
      started.on("error", () => resolve());
      started.on("exit", () => resolve());
      started.stderr.on("data", (more) => {
        text += more;
        const found = text.match(/ws:\/\/\S+/);
        if (found) resolve(found[0]);
      });
    });
    if (address) return (chromium = started), address;
  }
}
async function end(code) {
  if (chromium) {
    const gone = new Promise((resolve) => chromium.on("exit", resolve));
    chromium.kill();
    await gone;
  }
  rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
  process.exit(code);
}

setTimeout(() => {
  console.error("the browser does not answer");
  end(1);
}, 60_000).unref();
const address = await start();
if (!address) await end(3);
const pages = await (await fetch(`http://127.0.0.1:${new URL(address).port}/json`)).json();
const socket = new WebSocket(pages.find((p) => p.type === "page").webSocketDebuggerUrl);
await new Promise((ready) => (socket.onopen = ready));
const waiting = new Map();
let loaded;
socket.onmessage = ({ data }) => {
  const { id, method, result } = JSON.parse(data);
  if (method === "Page.loadEventFired") loaded();
  waiting.get(id)?.(result);
};
let last = 0;
const ask = (method, params = {}) =>
  new Promise((resolve) => {
    waiting.set(++last, resolve);
    socket.send(JSON.stringify({ id: last, method, params }));
  });
await ask("Page.enable");

// What the page does.
async function run(file) {
  const { default: zeus } = await import(file);
  if (!(await zeus.card)) return null;
  let text = "";
  zeus.print = (lines) => (text += lines + "\n");
  try {
    zeus.run();
  } catch (e) {
    if (!(e instanceof zeus.Error)) throw e;
    text += `error: ${e.message.replace(/ at \S+$/, "")}\n`;
    if (e.line) text += `  --> ${e.file}:${e.line}:${e.column}\n`;
  }
  return { text, ...zeus.on_card };
}

for (const file of files) {
  // A page of its own: the card and the threads of the last one go with it.
  const ready = new Promise((resolve) => (loaded = resolve));
  await ask("Page.navigate", { url: home });
  await ready;
  const expression = `(${run})("/${basename(file)}")`;
  const { result, exceptionDetails } = await ask("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (exceptionDetails) {
    console.error(`${basename(file)}: ${exceptionDetails.exception?.description ?? exceptionDetails.text}`);
    await end(1);
  }
  if (!result.value) await end(3);
  const { text, ran, given_back } = result.value;
  writeFileSync(file + ".out", text);
  console.log(`${basename(file)}: ${ran} on the card, ${given_back} given back`);
}
await end(0);
