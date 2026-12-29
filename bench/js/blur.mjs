// The `blur` of examples/pixels.zs, on an image of 1920 by 1080.
export function image() {
  const pixels = new Uint8ClampedArray(1920 * 1080 * 4);
  for (let i = 0, r = 1; i < pixels.length; i++) (r = (r * 48271) % 2147483647), (pixels[i] = r % 256);
  return pixels;
}
function smooth(pixels, first, step, count, radius) {
  const line = new Int32Array(count);
  for (let channel = 0; channel < 4; channel++) {
    let sum = 0, around = 0;
    for (let i = 0; i < count; i++) {
      line[i] = pixels[first + i * step + channel];
      if (i < radius) (sum += line[i]), around++;
    }
    for (let i = 0; i < count; i++) {
      if (i + radius < count) (sum += line[i + radius]), around++;
      if (i > radius) (sum -= line[i - radius - 1]), around--;
      pixels[first + i * step + channel] = Math.trunc(sum / around);
    }
  }
}
export function blur(pixels, width, radius) {
  const height = pixels.length / 4 / width;
  for (let y = 0; y < height; y++) smooth(pixels, y * width * 4, 4, width, radius);
  for (let x = 0; x < width; x++) smooth(pixels, x * 4, width * 4, height, radius);
}
