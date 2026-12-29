// examples/ripples.zs in JavaScript, for the page to compare the two.
export function move(now, before, width) {
  const height = now.length / width;
  for (let y = 1; y < height - 1; y++) {
    for (let x = 1; x < width - 1; x++) {
      const at = y * width + x;
      const around = now[at - 1] + now[at + 1] + now[at - width] + now[at + width];
      before[at] = (around * 0.5 - before[at]) * 0.985;
    }
  }
}

export function draw(water, picture, pixels, width) {
  const height = water.length / width;
  for (let y = 1; y < height - 1; y++) {
    for (let x = 1; x < width - 1; x++) {
      const at = y * width + x;
      const across = water[at - 1] - water[at + 1];
      const down = water[at - width] - water[at + width];
      const from = (within(y + Math.trunc(down), height) * width + within(x + Math.trunc(across), width)) * 4;
      const light = Math.trunc(across + down);
      // The pixels are a Uint8ClampedArray, which keeps them from 0 to 255.
      for (let k = 0; k < 3; k++) pixels[at * 4 + k] = picture[from + k] + light;
      pixels[at * 4 + 3] = 255;
    }
  }
}

const within = (n, size) => (n < 0 ? 0 : n >= size ? size - 1 : n);
