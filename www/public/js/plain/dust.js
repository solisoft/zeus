// examples/dust.zs in JavaScript, for the page to compare the two.
export function move(x, y, speedX, speedY, homeX, homeY, atX, atY, push) {
  for (let i = 0; i < x.length; i++) {
    const across = x[i] - atX;
    const down = y[i] - atY;
    const near = 1 / (across * across + down * down + 90);
    const force = push * near * near;
    speedX[i] = (speedX[i] + (homeX[i] - x[i]) * 0.012 + across * force) * 0.93;
    speedY[i] = (speedY[i] + (homeY[i] - y[i]) * 0.012 + down * force) * 0.93;
    x[i] += speedX[i];
    y[i] += speedY[i];
  }
}

export function draw(x, y, light, pixels, width) {
  const height = light.length / width;
  for (let i = 0; i < light.length; i++) {
    const trace = light[i] * 0.55;
    light[i] = trace > 0.01 ? trace : 0;
  }
  for (let i = 0; i < x.length; i++) {
    const column = Math.trunc(x[i]);
    const row = Math.trunc(y[i]);
    if (column >= 0 && column < width && row >= 0 && row < height) light[row * width + column] += 0.34;
  }
  for (let i = 0; i < light.length; i++) {
    const bright = light[i] / (light[i] + 0.62);
    // The pixels are a Uint8ClampedArray, which keeps them from 0 to 255.
    pixels[i * 4] = Math.trunc(20 + bright * 330);
    pixels[i * 4 + 1] = Math.trunc(26 + bright * 322);
    pixels[i * 4 + 2] = Math.trunc(52 + bright * 290);
    pixels[i * 4 + 3] = 255;
  }
}
