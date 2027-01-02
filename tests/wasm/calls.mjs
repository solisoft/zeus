// Calls functions of the modules beside this copy, with every type.
import assert from "node:assert/strict";
import * as compact from "./compact.js";
import * as cores from "./cores.js";
import * as errors from "./errors.js";
import * as kept from "./kept.js";
import * as names from "./names.js";
import zeus, * as results from "./results.js";
import * as singles from "./singles.js";
import * as turns from "./turns.js";
import * as writes from "./writes.js";

// Results, each in the array that has the same items.
assert.deepEqual(results.squares(4), new BigInt64Array([0n, 1n, 4n, 9n]));
assert.deepEqual(results.halves([1, 2.5]), new Float64Array([0.5, 1.25]));
assert.deepEqual(results.singles(new Float64Array([0.1])), new Float32Array([0.1]));
assert.deepEqual(results.letters("é😀\0"), new TextEncoder().encode("é😀\0"));
assert.deepEqual(results.positive([1, -1n, 2 ** 40]), [true, false, true]);
assert.deepEqual(results.squares(0), new BigInt64Array(0));
assert.equal(results.squares(200000).length, 200000);
assert.equal(singles.half(0.1), Math.fround(0.05));
assert.equal(singles.similarity([1, 2], [3, 4]), 11);

assert.equal(compact.add(-3, -200, -50), -3200050);
assert.deepEqual([compact.low(-128), compact.middle(-300), compact.high(-(2 ** 31))], [-128, -300, -(2 ** 31)]);
assert.throws(() => compact.low(128), /128 does not fit in Int8 at .*compact.zs:7:3/);
assert.throws(() => compact.add(1, 32768, 1), new RangeError("`b`: 32768 does not fit in 16 bits"));
assert.equal(compact.score(new Int8Array([1, -2, 3]), [4, 5, 6]), 12);
const small = new Int16Array([1, -2]);
compact.move(small, -5);
assert.deepEqual(small, new Int16Array([-4, -7]));
assert.deepEqual(compact.places(3), new Int32Array([0, -100000, -200000]));
assert.deepEqual(compact.quantized([0.5, -1, 9], 127), new Int8Array([64, -127, 127]));

// A number when it is exact, and otherwise a BigInt.
assert.equal(names.same(2 ** 53 - 1), 2 ** 53 - 1);
assert.equal(names.same(2n ** 53n), 2n ** 53n);
assert.equal(names.same(-(2n ** 63n)), -(2n ** 63n));
assert.equal(names.after(255), 0);
assert.equal(names.opposite(true), false);
assert.equal(names.hello("Zoé \ufeff"), "hello Zoé \ufeff");
assert.equal(names.hello("\ufeff"), "hello \ufeff");
assert.equal(names.bytes(new Uint8ClampedArray([1, 300])), 256);
assert.equal(names.delete(2, 3), 23);
assert.equal(names.curve(0.5), Math.sin(0.5) + 0.5 ** 1.5);

// What a function writes comes back in the same array.
const xs = new Float32Array([1, 2]);
assert.equal(singles.scale(xs, 1.5), 4.5);
assert.deepEqual(xs, new Float32Array([1.5, 3]));
const a = new BigInt64Array([5n]), b = new BigInt64Array([6n]);
writes.direct_rw(a, b);
assert.deepEqual([a[0], b[0]], [5n, 5n]);
const given = new BigInt64Array([1n, 2n]);
assert.deepEqual(results.same(given), new BigInt64Array([7n, 2n]));
assert.deepEqual(given, new BigInt64Array([7n, 2n]));
const longer = new BigInt64Array([1n, 2n]);
assert.equal(names.adds(longer), 3);
assert.deepEqual(longer, new BigInt64Array([9n, 2n]));

// The memory grows and moves, or several threads share it and it only grows. What
// crosses is right before, after and during that, in both directions.
for (let n = 1; n <= 3e6; n = 2 * n + 1) {
  const one = Float64Array.from({ length: n }, (_, i) => i), halves = results.halves(one);
  assert.deepEqual([halves.length, halves[0], halves[n >> 1], halves[n - 1]], [n, 0, (n >> 1) / 2, (n - 1) / 2]);
  const big = new BigInt64Array(n).fill(3n);
  assert.deepEqual([names.adds(big), big[0], big[n - 1]], [n + 1, 9n, n === 1 ? 9n : 3n]);
  assert.equal(names.hello("x".repeat(n)).length, n + 6);
  assert.equal(results.letters("é").length, 2);
  const stop = new BigInt64Array(n).fill(-1n);
  stop[n - 1] = 7n;
  assert.throws(() => turns.first(3000, stop), /turn 7 at /);
}
{
  // One call makes it grow while another one waits for its array.
  const outer = new BigInt64Array([1n, 2n]);
  let more = 24e6;
  errors.default.print = () => {
    if (more) assert.equal(errors.room(more), more, (more = 0));
  };
  assert.equal(errors.writes_and_says(outer, "é".repeat(5000) + "\n"), 3);
  assert.deepEqual([...outer, more], [3n, 2n, 0]);
  errors.default.print = console.log;
}

// What does not fit is refused, with the name of the argument.
const refused = (f, kind, message) => assert.throws(f, { constructor: kind, message });
refused(() => results.squares(1.5), TypeError, "`n` must be a whole number, got 1.5");
refused(() => results.squares("1"), TypeError, "`n` must be a whole number, got String");
refused(() => results.squares(), TypeError, "`n` must be a whole number, got undefined");
refused(() => names.same(2n ** 63n), RangeError, `\`n\`: ${2n ** 63n} does not fit in 64 bits`);
refused(() => names.after(256), RangeError, "`b`: 256 does not fit in a byte");
refused(() => names.opposite(1), TypeError, "`b` must be true or false, got 1");
refused(() => names.hello(null), TypeError, "`name` must be a string, got null");
refused(() => results.halves([1, "2"]), TypeError, "`xs` must be a number, got String");
refused(() => results.halves(new Float32Array(1)), TypeError, "`xs` must be a Float64Array or an array, got Float32Array");
refused(() => results.same([1]), TypeError, "`xs` must be a BigInt64Array, got Array");

// On several cores: `ZEUS_THREADS` says how many. They come when they are asked
// for, or with the first long loop.
const same = (f) => {
  const one = f();
  for (let i = 0; i < 300; i++) assert.equal(f(), one);
  return one;
};
assert.equal(same(() => turns.words(20, 30)), 3160);
assert.equal(await turns.default.cores, Number(process.env.ZEUS_THREADS));
assert.equal(names.default.cores, undefined);
assert.equal(same(() => turns.words(20, 30)), 3160);
assert.equal(turns.words(500, 300), 1112373);
assert.equal(same(() => turns.first(3000, [])), 1538741);
for (let i = 0; i < 300; i++) {
  assert.throws(() => turns.first(3000, [2999, 2000 + i, 1500 + i]), new RegExp(`^ZeusError: turn ${1500 + i} at `));
  assert.throws(() => turns.deep(70, i % 70), /too many nested calls/);
}
assert.equal(turns.deep(70, 70), 2415);
assert.equal(same(() => turns.words(20, 30)), 3160);

// An error of the function is an exception with its place, and what comes after
// works. Its memory is given back: this would fill it otherwise.
assert.throws(
  () => cores.divide(new BigInt64Array(9), new BigInt64Array([1n, 1n, 0n])),
  (e) => e.name === "ZeusError" && e.line === 21 && e.message.startsWith("division by zero at ") && e.file.endsWith("cores.zs"),
);
for (let i = 0; i < 3000; i++) assert.throws(() => names.fails(100000));
assert.throws(() => names.down(1e9), /too many nested calls/);
for (let i = 0; i < 300; i++) assert.throws(() => names.down(1e9));
for (let i = 0; i < 300; i++) assert.throws(() => names.texts(1e9), /too many nested calls/);
assert.equal(names.down(1000), 1000);
assert.equal(names.texts(9), 56);
assert.throws(() => names.room(1e12), /out of memory|too large/);
assert.equal(names.room(3e6), 3e6);

// What the function catches does not come here. An error of this side does, and
// a call from here has its own errors.
assert.equal(errors.count_over([1, 5, 9, 9], 5), 2);
assert.throws(() => errors.count_over([9, 9, 9, 9], 5), /^ZeusError: 4 are over 5 at .*errors\.zs:15:3$/);
assert.equal(errors.depth(5), "5");
for (let i = 0; i < 300; i++) assert.match(errors.depth(1e9), /^too many nested calls: .*, and then 3$/);
assert.equal(errors.room(1e12), -1);
assert.equal(errors.room(5), 5);
const long = "é".repeat(5000); // so it is printed at once, and not after the call
let inside = 0;
errors.default.print = () => {
  if (inside++) return;
  assert.throws(() => errors.count_over([9, 9, 9, 9], 5), /4 are over 5/);
  assert.equal(errors.says("inside"), "said");
};
assert.equal(errors.says(long + "\n"), "said");
assert.equal(inside, 3); // the text, the one inside, and the end of the first line
errors.default.print = () => {
  throw new RangeError("not mine");
};
assert.throws(() => errors.says(long + "\n"), { constructor: RangeError, message: "not mine" });
errors.default.print = () => {};
assert.throws(() => errors.count_over([9, 9, 9, 9], 5), /4 are over 5/);
assert.equal(errors.says(""), "silent");

// What a library keeps from one call to the next, whatever stops one of them.
assert.deepEqual([kept.add("one"), kept.add("été"), kept.add("on" + "e"), kept.names()], [1, 2, 2, "one=6,été=5"]);
assert.deepEqual([kept.next_one(), kept.next_one(), kept.counted()], [5, 6, 4]);
assert.throws(() => kept.falls(100), /index 100 is out of bounds \(length 6\)/);
assert.deepEqual([kept.counted(), kept.falls(4), kept.counted()], [14, 3, 24]);
kept.moved(1);
assert.deepEqual(kept.moved(1), new Float32Array(5).fill(2.5));
assert.throws(() => kept.deep(1), /too many nested calls/);
assert.deepEqual([kept.counted(), kept.names(), kept.next_one()], [1000, "one=6,été=5", 7]);

// What is printed, from a call or outside, and a call during another one.
const lines = [];
names.default.print = (text) => {
  lines.push(text);
  if (text === "first") assert.equal(names.hello("again"), "hello again");
};
names.says("first");
names.says("é".repeat(5000) + "\nend");
assert.ok(lines.join("\n") === "first\n" + "é".repeat(5000) + "\nend");
assert.equal(zeus.run, undefined);
assert.equal(typeof names.default.run, "function");
console.log("calls ok");
