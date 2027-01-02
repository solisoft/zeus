// When does a call to WebAssembly pay? Each function in JavaScript, then in Zeus,
// for more and more things to work on.
//
//     zeus build bench/crossing.zs --wasm -o crossing.js && cp crossing.js crossing.mjs
//     node bench/crossing.mjs crossing.mjs
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";

const zeus = await import(pathToFileURL(resolve(process.argv[2] ?? "crossing.mjs")));

function total(xs) {
  let sum = 0;
  for (let i = 0; i < xs.length; i++) sum += xs[i];
  return sum;
}
function histogram(data, counts) {
  for (let i = 0; i < data.length; i++) counts[data[i]]++;
}
function energy(xs, ys) {
  let sum = 0;
  for (let i = 0; i < xs.length; i++) {
    for (let j = i + 1; j < xs.length; j++) {
      const dx = xs[i] - xs[j], dy = ys[i] - ys[j];
      sum -= 1 / Math.sqrt(dx * dx + dy * dy + 0.01);
    }
  }
  return sum;
}
function longest(low, high) {
  let best = 0;
  for (let first = low; first <= high; first++) {
    let n = first, steps = 0;
    while (n !== 1) {
      n = n % 2 === 0 ? n / 2 : n * 3 + 1;
      steps++;
    }
    if (steps > best) best = steps;
  }
  return best;
}

// Nanoseconds for one call: the median of 9 samples of 5 ms or more.
let kept;
function time(f) {
  let turns = 1;
  const sample = () => {
    const start = performance.now();
    for (let i = 0; i < turns; i++) kept = f();
    return performance.now() - start;
  };
  const end = performance.now() + 60; // the engine compiles what runs for long
  while (sample() < 5 || performance.now() < end) if (sample() < 5) turns *= 2;
  const all = Array.from({ length: 9 }, sample).sort((a, b) => a - b);
  return (all[4] / turns) * 1e6;
}
const show = (what, size, ns) => {
  const shown = ns < 100 ? ns.toFixed(1) : Math.round(ns);
  console.log(`${what.padEnd(30)}${String(size).padStart(8)}${String(shown).padStart(12)}`);
};

show("a call", "", time(() => zeus.nothing(1)));
for (const n of [1, 16, 128, 1024, 16384, 131072]) {
  const xs = Float64Array.from({ length: n }, (_, i) => ((i * 7919) % 1000) / 1000);
  const ys = xs.slice().reverse(), plain = Array.from(xs);
  const data = Uint8Array.from({ length: n }, (_, i) => (i * 31) % 256);
  const wide = new BigInt64Array(n);
  show("floats, typed", n, time(() => zeus.look(xs)));
  show("floats, an array", n, time(() => zeus.look(plain)));
  show("bytes", n, time(() => zeus.look_bytes(data)));
  show("integers that change", n, time(() => zeus.look_back(wide)));
  show("sum, JavaScript", n, time(() => total(xs)));
  show("sum, Zeus", n, time(() => zeus.total(xs)));
  const counts = new Float64Array(256), big = new BigInt64Array(256);
  show("histogram, JavaScript", n, time(() => histogram(data, counts)));
  show("histogram, Zeus", n, time(() => zeus.histogram(data, big)));
  if (n > 1024) continue;
  show("energy, JavaScript", n, time(() => energy(xs, ys)));
  show("energy, Zeus", n, time(() => zeus.energy(xs, ys)));
  show("longest, JavaScript", n, time(() => longest(1, n)));
  show("longest, Zeus", n, time(() => zeus.longest(1, n)));
}
