// Called by web.sh with the folder of the modules: the best of N runs of each
// program in WebAssembly and in JavaScript, in the same process.
import { deepEqual } from "node:assert/strict";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import * as js from "./js/blur.mjs";

const [folder, runs] = [process.argv[2], Number(process.argv[3])];
const load = (name) => import(pathToFileURL(join(folder, name + ".js")));
function best(f) {
  let least = Infinity, answer;
  for (let i = 0; i < runs; i++) {
    const start = performance.now();
    answer = f();
    least = Math.min(least, performance.now() - start);
  }
  return [least, answer];
}
const row = (name, ...times) => console.log(name.padEnd(8), ...times.map((t) => (isNaN(t) ? "" : t.toFixed(0)).padStart(10)));

console.log("program ", "WebAssembly".padStart(10), "--wrap".padStart(9), "JavaScript".padStart(10));
for (const name of ["fib", "sieve", "nbody", "words", "dot"]) {
  const times = [];
  let want;
  // Without checks LLVM sees that the calls of `fib` have no effect, and makes
  // each of them once: nothing is left to measure.
  for (const kind of name === "fib" ? [name] : [name, name + "-wrap"]) {
    const { default: zeus } = await load(kind);
    let text = "";
    zeus.print = (lines) => (text = text.length > 40 ? lines : text + lines + " ");
    const [ms] = best(() => ((text = ""), zeus.run()));
    want = text.trim().split(/\s+/).map(Number);
    times.push(ms);
  }
  const { run } = await import(`./js/${name}.mjs`);
  const [ms, answer] = best(run);
  deepEqual(String(answer).split("\n").map(Number), want);
  if (times.length === 1) times.push(NaN);
  row(name, ...times, ms);
}
const times = [];
let want;
for (const f of [(await load("pixels")).blur, (await load("pixels-wrap")).blur, js.blur]) {
  const [ms, pixels] = best(() => {
    const pixels = js.image();
    const start = performance.now();
    f(pixels, 1920, 8);
    pixels.time = performance.now() - start;
    return pixels;
  });
  let least = pixels.time;
  for (let i = 1; i < runs * 3; i++) {
    const again = js.image(), start = performance.now();
    f(again, 1920, 8);
    least = Math.min(least, performance.now() - start);
  }
  if (want) deepEqual(Buffer.compare(Buffer.from(pixels.buffer), want), 0);
  want = Buffer.from(pixels.buffer);
  times.push(least);
}
row("blur", ...times);
