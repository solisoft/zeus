// Grains of marble, more of them where the marble is bright. `move` computes the
// place of each one, and `draw` the light that they give to each pixel.
const GRAINS = 150000;
const REST = 420; // frames until they are all at home
const PUSH = 30000;

export default function dust({ pen, width, height, picture, code, pointer }) {
  // The left half of the picture is the face. The right half is for the sky.
  const across = picture.naturalWidth / 2, tall = 562, wide = tall * across / picture.naturalHeight;
  pen.fillRect(0, 0, width, height);
  pen.drawImage(picture, 0, 0, across, picture.naturalHeight, (width - wide) / 2, 0, wide, tall);
  const face = pen.getImageData(0, 0, width, height).data;
  const seen = pen.createImageData(width, height);

  const [homeX, homeY, x, y, speedX, speedY] = Array.from({ length: 6 }, () => new Float32Array(GRAINS));
  for (let i = 0; i < GRAINS;) {
    const column = Math.random() * width, row = Math.random() * height;
    const bright = face[(Math.floor(row) * width + Math.floor(column)) * 4] / 255;
    if (Math.random() > bright * bright * 0.9 + 0.004) continue;
    homeX[i] = column;
    homeY[i] = row;
    i += 1;
  }
  x.set(homeX);
  y.set(homeY);
  const light = new Float32Array(width * height);
  let left = 1, hand = null;

  pointer("pointermove", (column, row) => {
    hand = { x: column, y: row };
    left = REST;
  });
  pointer("pointerdown", (column, row) => {
    hand = { x: column, y: row };
    left = REST;
  });
  pointer("pointerleave", () => { hand = null; });

  function scatter() {
    for (let i = 0; i < GRAINS; i++) {
      const turn = Math.random() * 2 * Math.PI, speed = 6 + 26 * Math.random();
      speedX[i] += Math.cos(turn) * speed;
      speedY[i] += Math.sin(turn) * speed;
    }
    left = REST;
  }

  return {
    begin: scatter,
    again: scatter,
    changed: () => { if (left < REST / 2) scatter(); },
    frame() {
      if (!left) return;
      left -= 1;
      const { move, draw } = code();
      const began = performance.now();
      move(x, y, speedX, speedY, homeX, homeY, hand?.x ?? 0, hand?.y ?? 0, hand ? PUSH : 0);
      draw(x, y, light, seen.data, width);
      const taken = performance.now() - began;
      pen.putImageData(seen, 0, 0);
      return [taken];
    }
  };
}
