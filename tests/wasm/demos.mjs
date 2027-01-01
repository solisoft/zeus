// The demos of the site: each one compares two programs that do the same.
// demos.mjs FOLDER OF ZEUS, FOLDER OF JAVASCRIPT
import assert from "node:assert";
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";
const [zeus, plain] = process.argv.slice(2);
const both = (name) => Promise.all([zeus, plain].map((folder) => import(pathToFileURL(`${folder}/${name}.js`))));
const near = (a, b, by) => assert(a.length === b.length && a.every((x, i) => Math.abs(x - b[i]) <= by));
const width = 90, size = width * 60;
{
  const { mean, top, initials } = await import(pathToFileURL(zeus + "/playground.js"));
  assert.equal(mean([2,4,4,4,5,5,7,9]), 5);
  assert.deepEqual([...top([3,-5,9], 2)], [9n,3n]);
  assert.equal(initials("Zeus  runs here"), "ZRH");
  assert.throws(() => mean([]), /Enter at least/);
}
{
  const { teach, answer, judge, won } = await import(pathToFileURL(zeus + "/duel.js"));
  const bytes = readFileSync("www/public/js/zeus/duel.bin");
  assert.throws(() => teach([1, 2]), /6401 weights, and not 2/);
  const trap = [3, 3, 2, 2];
  assert.equal(answer(trap, 1, true), answer(trap, 1, false));
  teach(new Float32Array(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length)));
  // What the post says of this board: one move ahead misses the win, four find it.
  assert.equal(answer(trap, 1, true), 2);
  assert.equal(answer(trap, 4, true), 1);
  assert(judge(trap, true) > 0 && judge(trap, true) < 1);
  assert.notEqual(judge(trap, true), judge(trap, false));
  const game = [2, 0, 3, 4, 2, 5, 2, 2, 4, 4, 3, 5, 1, 1, 3, 3, 4];
  assert.deepEqual([...won(game)], [7n, 15n, 23n, 31n]);
  assert.equal(won(game.slice(0, -1)).length, 0);
  assert.equal(answer(game, 4, true), -1);
  assert.throws(() => answer([3, 3, 3, 3, 3, 3, 3], 1, true), /no stone can go in column 3/);
}
{
  const { engrave } = await import(pathToFileURL(zeus + "/engraving.js"));
  const light = Uint8Array.from({ length: size }, (_, i) => (i * 13) % 256);
  const ink = engrave(light, width, false);
  assert.equal(ink.length, size);
  assert(new Set(ink).size > 1);
  assert.deepEqual(engrave(light, width, true), ink);
  assert.deepEqual(engrave(Uint8Array.of(255), 1, false), Uint8Array.of(255));
}
{
  const zeusIsland = await import(pathToFileURL(zeus + "/island.js"));
  const { rise, pull, rain, dry, gather, shade, view, find } = zeusIsland;
  const side = 128, high = 60, eye = [1.2, 36, 150];
  const [land, wet, clouds] = [side, side, 128].map((n) => new Float32Array(n * n));
  const look = new Float32Array(side * side * 4), pixels = new Uint8ClampedArray(width * high * 4);
  rise(land, side, 8);
  gather(clouds, 128, 21);
  const [before, top] = [land.slice(), Math.max(...land)];
  assert(top > 0.2 && land[0] < 0);
  rain(land, wet, side, 5000, 1);
  assert(land.every(Number.isFinite) && Math.max(...land) <= top);
  assert(land.filter((h, i) => h !== before[i]).length > 1000);
  assert(wet.some((w) => w > 0));
  dry(wet, 1);
  assert(wet.every((w) => w === 0));
  shade(land, wet, clouds, look, side, 18.5, 1);
  view(land, look, clouds, pixels, side, width, high, ...eye, 18.5, 1);
  assert(pixels.every((x, i) => i % 4 !== 3 || x === 255));
  assert(new Set(pixels).size > 100);
  // The horizon is over the land, and the land is in the middle.
  assert.equal(find(land, side, width, high, ...eye, 45, 2).length, 0);
  const [x, y] = find(land, side, width, high, ...eye, 45, 30), at = Math.floor(y) * side + Math.floor(x);
  const was = land[at];
  pull(land, side, x, y, 9, 0.2);
  assert(land[at] > was + 0.1, `${was} became ${land[at]}`);
}

{
  const lab = await import(pathToFileURL(zeus + "/workshop.js"));
  const ints = array => Array.from(array, Number);
  const log = "0 1 200 3\n1 2 500 1\n2 1 404 9\n";
  assert.deepEqual(ints(lab.traffic(log, 1, 3)), [2, 1, 3, 9, 9]);
  assert.deepEqual(ints(lab.traffic(log, 2, 1)), [0, 0, 0, 0, 0]);
  const csv = '0,"a,b",2,3\n1,"a\nb",3,5\n2,"",1,7\n';
  assert.deepEqual(ints(lab.sales(csv, 1)), [6, 15, 7]);
  assert.deepEqual(ints(lab.sales(csv, 0)), [2, 3, 1]);
  assert.deepEqual(ints(lab.sheet([0, 0, 7, 1], 3, 1, 50)), [2, 4, 6]);
  assert.deepEqual(ints(lab.discounts([20, 5, 10, 5, 1, 1], 100, 5)), [1, 1, 1, 18]);
  assert(lab.search("ink ink\nblue ink", "ink")[0] > lab.search("ink ink\nblue ink", "ink")[1]);
  near(lab.similar([3, 4, 0, 0, 6, 8], 2, 0), [1, 0, 1], 1e-8);
  near(lab.flight(420, 10, 0), [12, 60], 0);
  assert(lab.flight(50, 0, 480).every((p, i) => p >= 12 && p <= (i % 2 ? 228 : 588)));
}

const chance = (n, of) => Float32Array.from({ length: n }, (_, i) => ((i * 7919) % 9973) / 9973 * of);

{
  const picture = Uint8Array.from({ length: size * 4 }, (_, i) => (i * 7919) % 251);
  const [a, b] = (await both("ripples")).map(({ move, draw }) => {
    let now = new Float32Array(size), before = new Float32Array(size);
    for (let i = 0; i < 20; i++) now[(i * 39916801) % size] = 300;
    const pixels = new Uint8ClampedArray(size * 4);
    for (let i = 0; i < 50; i++) {
      move(now, before, width);
      [now, before] = [before, now];
      draw(now, picture, pixels, width);
    }
    return pixels;
  });
  assert(new Set(a).size > 200);
  assert.deepEqual(a, b);
}
{
  const picture = Uint8Array.from({ length: 20 * 12 * 4 }, (_, i) => (i % 80) * 3);
  const [a, b] = (await both("network")).map(({ places, fresh, learn, paint }) => {
    const waves = places(20, 12), net = fresh(5);
    const [slope, spread] = [new Float32Array(net.length), new Float32Array(net.length)];
    const errors = [0, 10, 20, 30].map((done) => learn(net, slope, spread, waves, picture, done, 10));
    const pixels = new Uint8ClampedArray(20 * 12 * 4);
    paint(net, waves, pixels, 0, 120);
    paint(net, waves, pixels, 120, 120);
    return { waves, errors, pixels };
  });
  assert(a.errors[3] < a.errors[0] / 5, `it does not learn: ${a.errors}`);
  near(a.waves, b.waves, 1e-6);
  near(a.errors, b.errors, 2e-3);
  near(a.pixels, b.pixels, 12);
}
{
  const [a, b] = (await both("dust")).map(({ move, draw }) => {
    const count = 3000, [x, homeX] = [chance(count, width + 20), chance(count, width)];
    const [y, homeY] = [chance(count, 80).reverse(), chance(count, 60)];
    const [speedX, speedY] = [new Float32Array(count), new Float32Array(count)];
    const light = new Float32Array(size), pixels = new Uint8ClampedArray(size * 4);
    for (let i = 0; i < 40; i++) {
      move(x, y, speedX, speedY, homeX, homeY, 40, 30, i < 20 ? 30000 : 0);
      draw(x, y, light, pixels, width);
    }
    return { x, y, light: light.reduce((a, b) => a + b), pixels };
  });
  near(a.x, b.x, 1e-3);
  near(a.y, b.y, 1e-3);
  near([a.light], [b.light], a.light / 1000);
  assert(new Set(a.pixels).size > 50);
}
{
  // Any weights do: both write the same text.
  const count = 1867776, seen = 256, size = 4 * 192 * seen;
  const weights = Int8Array.from({ length: count }, (_, i) => (((i * 7919) % 9973) * (i % 101)) % 255 - 127);
  const scales = new Float32Array(7488).fill(0.002);
  const [a, b] = (await both("scribe")).map(({ write }) => {
    const [answers, carried] = [new Float32Array(size), new Float32Array(size)];
    const text = new Uint8Array(seen + 1), chances = new Float32Array(128 * 16);
    text.set([90, 101, 117, 115]);
    let seed = 3;
    for (let at = 0; at < 48; at += 16) {
      seed = write(weights, scales, answers, carried, text, at, 4, 16, 1, seed, chances);
    }
    return { text, chances, total: [chances.reduce((x, y) => x + y)] };
  });
  assert(new Set(a.text).size > 10);
  assert.deepEqual(a.text, b.text);
  near(a.chances, b.chances, 1e-4);
  near(a.total, [16], 1e-3);
}
{
  const table = Float64Array.from({ length: 256 * 256 }, (_, i) => ((i * 7919) % 9973) / 9973);
  const [a, b] = (await both("storm")).map(({ sky, default: zeus }) => {
    const pixels = new Uint8ClampedArray(size * 4), calm = new Uint8ClampedArray(size * 4);
    sky(pixels, width, table, 7.5, 40, 12, 1.5);
    sky(calm, width, table, 7.5, 40, 12, 0);
    assert.notDeepEqual(pixels, calm);
    return { pixels, cores: zeus?.cores };
  });
  assert(new Set(a.pixels).size > 100);
  assert.deepEqual(a.pixels, b.pixels);
  assert.equal(await a.cores, Number(process.env.ZEUS_THREADS));
}
{
  const [a, b] = (await both("temple")).map(({ draw }) => {
    const pixels = new Uint8ClampedArray(size * 4);
    draw(pixels, width, 0.6, 0.8, 0.45, 0.3);
    return pixels;
  });
  // A ray that touches an edge for one can miss it for the other.
  const other = a.filter((x, i) => Math.abs(x - b[i]) > 3).length;
  assert(new Set(a).size > 150);
  assert(other < a.length / 50, `${other} of ${a.length} are not the same`);
}
console.log("demos ok");
