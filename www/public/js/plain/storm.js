// examples/storm.zs in JavaScript, for the page to compare the two. It has one
// core: to share a loop, a page needs workers and a way to talk to them.
const SIDE = 256;

function noise(table, x, y) {
  const column = Math.floor(x), row = Math.floor(y);
  let across = x - column, down = y - row;
  across = across * across * (3 - 2 * across);
  down = down * down * (3 - 2 * down);
  const left = column & (SIDE - 1), right = (column + 1) & (SIDE - 1);
  const above = (row & (SIDE - 1)) * SIDE, below = ((row + 1) & (SIDE - 1)) * SIDE;
  const high = table[above + left] + (table[above + right] - table[above + left]) * across;
  const low = table[below + left] + (table[below + right] - table[below + left]) * across;
  return high + (low - high) * down;
}

function cloud(table, x, y, scales) {
  let sum = 0, part = 0.5;
  for (let scale = 0; scale < scales; scale++) {
    sum += noise(table, x, y) * part;
    x = x * 2.03 + 17.1;
    y = y * 2.03 + 9.7;
    part *= 0.53;
  }
  return sum;
}

export function sky(pixels, width, table, time, strikeX, strikeY, strength) {
  const height = pixels.length / 4 / width, step = 4.2 / width;
  for (let row = 0; row < height; row++) {
    for (let column = 0; column < width; column++) {
      let x = column * step + time * 0.05, y = row * step * 1.35;
      const foldX = cloud(table, x + time * 0.02, y, 3);
      const foldY = cloud(table, x + 5.2, y + 1.3 - time * 0.03, 3);
      x += foldX * 1.15;
      y += foldY * 1.15;
      const thick = cloud(table, x * 1.3, y * 1.3, 7);
      const rise = thick - cloud(table, x * 1.3 - 0.11, y * 1.3 - 0.16, 5);
      const dense = Math.min(Math.max((thick - 0.33) * 3, 0), 1);
      const awayX = (column - strikeX) * step, awayY = (row - strikeY) * step;
      const near = strength / (1 + (awayX * awayX + awayY * awayY) * 3.5);
      const flash = near * (0.12 + dense * 0.75 - rise * 1.2);
      const light = dense * 0.3 + rise * 1.35 + 0.12 - row / height * 0.14;
      // The pixels are a Uint8ClampedArray, which keeps them from 0 to 255.
      const at = (row * width + column) * 4;
      pixels[at] = Math.trunc(14 + light * 150 + flash * 245);
      pixels[at + 1] = Math.trunc(18 + light * 168 + flash * 232);
      pixels[at + 2] = Math.trunc(40 + light * 205 + flash * 180);
      pixels[at + 3] = 255;
    }
  }
}
