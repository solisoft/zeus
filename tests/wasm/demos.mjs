// The demos of the site: each one compares two programs that do the same.
// demos.mjs FOLDER OF ZEUS, FOLDER OF JAVASCRIPT
import assert from "node:assert";
const [zeus, plain] = process.argv.slice(2);
const both = (name) => Promise.all([zeus, plain].map((folder) => import(`${folder}/${name}.js`)));
const near = (a, b, by) => assert(a.length === b.length && a.every((x, i) => Math.abs(x - b[i]) <= by));
const width = 90, size = width * 60;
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
console.log("demos ok");
