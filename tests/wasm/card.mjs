// Runs the modules it is given in a browser without a window, on its graphics
// card. Like run.mjs, each one leaves what it prints in a file beside it, then
// how many loops the card ran and gave back.
//
//     node card.mjs [--soft] [--seconds=60] FILE.js…
//
// With `--soft` the card is one that Chromium plays on the processor. This
// ends with 3 when there is no browser or no card here.
import { execFile, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { promisify } from "node:util";

const soft = process.argv.includes("--soft");
const seconds = Number(process.argv.find((a) => a.startsWith("--seconds="))?.slice(10) ?? 60);
const files = process.argv.slice(2).filter((a) => !a.startsWith("--"));
// A browser that needs more than this, in KB, has lost its way.
const MOST = 4_000_000;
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
  const file = readFileSync(join(folder, name));
  // A card that the processor plays is slow to prepare a loop on a busy machine,
  // and after ten seconds the cores would run it.
  const patient = soft && name.endsWith(".js");
  answer.writeHead(200, headers).end(patient ? file.toString().replace("10_000", "50_000") : file);
});
await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
const home = `http://127.0.0.1:${server.address().port}/`;

const profile = mkdtempSync(join(tmpdir(), "zeus-card-"));
let chromium;
const waiting = new Map();
let loaded;
// It listens to a pipe and not to a port: when this program ends, even killed,
// the pipe closes and the browser ends too.
async function start() {
  const card = soft
    ? ["--use-webgpu-adapter=swiftshader", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"]
    : ["--enable-features=Vulkan", "--use-angle=vulkan"];
  const options = ["--headless=new", "--no-sandbox", "--no-first-run", "--remote-debugging-pipe"];
  for (const program of browsers.filter(Boolean)) {
    const all = [...options, `--user-data-dir=${profile}`, "--enable-unsafe-webgpu", ...card, "about:blank"];
    const started = spawn(program, all, { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
    const gone = new Promise((resolve) => {
      started.on("error", resolve);
      started.on("exit", resolve);
    });
    if (!started.pid) {
      await gone;
      continue;
    }
    chromium = started;
    chromium.stdio[3].on("error", () => {});
    let text = "";
    chromium.stdio[4].setEncoding("utf8").on("data", (more) => {
      const parts = (text + more).split("\0");
      text = parts.pop();
      for (const { id, method, result } of parts.map((part) => JSON.parse(part))) {
        if (method === "Page.loadEventFired") loaded();
        waiting.get(id)?.(result);
        waiting.delete(id);
      }
    });
    if (await Promise.race([ask("Browser.getVersion"), gone.then(() => null)])) {
      gone.then(() => stop("the browser stopped"));
      return true;
    }
  }
}
let last = 0, sessionId;
function ask(method, params = {}) {
  return new Promise((resolve) => {
    waiting.set(++last, resolve);
    chromium.stdio[3].write(JSON.stringify({ id: last, method, params, sessionId }) + "\0");
  });
}

let ending = false;
async function end(code) {
  if (ending) return new Promise(() => {});
  ending = true;
  if (chromium && chromium.exitCode === null && chromium.signalCode === null) {
    const gone = new Promise((resolve) => chromium.on("exit", resolve));
    chromium.kill();
    setTimeout(() => chromium.kill("SIGKILL"), 3000).unref();
    await gone;
  }
  // What it started may write a last file there.
  for (let i = 0; i < 20 && existsSync(profile); i++) {
    rmSync(profile, { recursive: true, force: true, maxRetries: 5 });
    await new Promise((later) => setTimeout(later, 50));
  }
  process.exit(code);
}
async function stop(why) {
  if (!ending) console.error(why);
  await end(1);
}

// What the browser and the programs that it started use, in KB.
async function memory() {
  const { stdout } = await promisify(execFile)("ps", ["-A", "-o", "pid=,ppid=,rss="]);
  const all = stdout.trim().split("\n").map((line) => line.trim().split(/\s+/).map(Number));
  const ours = new Set([chromium.pid]);
  for (let before = 0; before < ours.size; ) {
    before = ours.size;
    for (const [pid, parent] of all) if (ours.has(parent)) ours.add(pid);
  }
  return all.reduce((sum, [pid, , rss]) => sum + (ours.has(pid) ? rss : 0), 0);
}

setTimeout(() => stop("the browser does not answer"), seconds * 1000).unref();
setInterval(async () => {
  const taken = chromium ? await memory().catch(() => 0) : 0;
  if (taken > MOST) await stop("the browser takes too much memory");
}, 500).unref();
for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(signal, () => end(1));
if (!(await start())) await end(3);
const { targetInfos } = await ask("Target.getTargets");
const { targetId } = targetInfos.find((t) => t.type === "page");
({ sessionId } = await ask("Target.attachToTarget", { targetId, flatten: true }));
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
