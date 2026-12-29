// The files of the site's demo: the page compares two programs that do the same.
import assert from "node:assert";
const [zeus, plain] = await Promise.all(process.argv.slice(2).map((file) => import(file)));
const width = 90, size = width * 60;
const picture = Uint8Array.from({ length: size * 4 }, (_, i) => (i * 7919) % 251);

function waves({ move, draw }) {
  let now = new Float32Array(size), before = new Float32Array(size);
  for (let i = 0; i < 20; i++) now[(i * 39916801) % size] = 300;
  const pixels = new Uint8ClampedArray(size * 4);
  for (let i = 0; i < 50; i++) {
    move(now, before, width);
    [now, before] = [before, now];
    draw(now, picture, pixels, width);
  }
  return pixels;
}
const seen = waves(zeus);
assert(new Set(seen).size > 200);
assert.deepEqual(seen, waves(plain));
console.log("water ok");
