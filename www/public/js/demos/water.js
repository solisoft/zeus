// Two arrays hold the height of the water at each point, now and just before.
// `move` computes the next heights, and `draw` the picture seen through them.
const FLAT = 420; // frames until a wave cannot be seen

export default function water({ pen, width, height, picture, code, pointer }) {
  pen.drawImage(picture, 0, 0, width, height);
  const under = pen.getImageData(0, 0, width, height).data;
  const seen = pen.getImageData(0, 0, width, height);
  let now = new Float32Array(width * height), before = new Float32Array(width * height);
  let left = 0, from = null;

  // Pushes the water down in a disc, soft at its edge.
  function press(x, y, size, depth) {
    const [x0, x1] = [Math.max(1, Math.ceil(x - size)), Math.min(width - 2, Math.floor(x + size))];
    const [y0, y1] = [Math.max(1, Math.ceil(y - size)), Math.min(height - 2, Math.floor(y + size))];
    for (let j = y0; j <= y1; j++) {
      for (let i = x0; i <= x1; i++) {
        const far = Math.hypot(i - x, j - y) / size;
        if (far < 1) now[j * width + i] -= depth * (1 + Math.cos(Math.PI * far)) / 2;
      }
    }
    left = FLAT;
  }
  const stone = (x, y) => press(x, y, 15, 210);

  pointer("pointermove", (x, y) => {
    const away = from ? Math.hypot(x - from.x, y - from.y) : 0;
    // One wake, however far apart the events are.
    for (let part = 0; part < away; part += 6) {
      press(from.x + (x - from.x) * part / away, from.y + (y - from.y) * part / away, 9, 16);
    }
    from = { x, y };
  });
  pointer("pointerleave", () => { from = null; });
  pointer("pointerdown", stone);

  return {
    begin: () => stone(width * 0.23, height * 0.3),
    again: () => stone(width * (0.15 + 0.7 * Math.random()), height * (0.15 + 0.7 * Math.random())),
    // The other program starts on water that moves, to have something to compute.
    changed: () => { if (left < FLAT / 2) stone(width * 0.5, height * 0.6); },
    frame() {
      if (!left) return;
      left -= 1;
      const { move, draw } = code();
      const began = performance.now();
      move(now, before, width);
      [now, before] = [before, now];
      draw(now, under, seen.data, width);
      const taken = performance.now() - began;
      pen.putImageData(seen, 0, 0);
      return [taken];
    }
  };
}
