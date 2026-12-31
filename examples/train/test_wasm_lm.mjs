// Run the Zeus 4-head causal Transformer LM (autograd + AdamW + generation)
// directly inside WebAssembly via Node.js.
//
//   zeus build examples/train/wasm_lm.zs --wasm -o target/wasm_lm.js
//   node examples/train/test_wasm_lm.mjs target/wasm_lm.js
import { pathToFileURL } from "node:url";

const modPath = process.argv[2] ?? "target/wasm_lm.js";
const lm = await import(pathToFileURL(modPath).href);

const params = await lm.init(1);
const corpus = "zeus builds fast native code with arenas and types. ";
const t0 = performance.now();
const loss0 = await lm.train_steps(corpus, 1, 0.015);
const loss1 = await lm.train_steps(corpus, 199, 0.015);
const trainMs = performance.now() - t0;

const t1 = performance.now();
const out = await lm.generate("zeus builds ", 24);
const genMs = performance.now() - t1;

console.log(`params=${params}`);
console.log(`wasm_train_200_ms=${trainMs.toFixed(1)}`);
console.log(`wasm_gen_24_ms=${genMs.toFixed(2)}`);
console.log(`loss=${loss0.toFixed(4)} -> ${loss1.toFixed(4)}`);
console.log(`generated=${JSON.stringify(out)}`);

if (Number(params) !== 25088) throw new Error(`unexpected params: ${params}`);
if (!(loss1 < 1.5 && loss1 < loss0 * 0.3)) {
  throw new Error(`expected loss drop (< 1.5), got ${loss0} -> ${loss1}`);
}
if (!out.startsWith("zeus builds fast")) {
  throw new Error(`unexpected generation: ${JSON.stringify(out)}`);
}
console.log("ok   wasm_lm");
