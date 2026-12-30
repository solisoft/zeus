// A storm. `sky` computes every pixel of the clouds, and the light that a bolt
// gives them. The bolt itself is a few lines of the canvas.
const SIDE = 256;
const FADES = 0.28; // seconds for the light of a bolt to fall to a third
const APART = [2.6, 6]; // seconds from a bolt to the next
const REST = 40; // seconds until the sky stops, when nobody touches it

export default function storm({ pen, width, height, code, wake, pointer }) {
  const seen = pen.createImageData(width, height);
  const table = Float64Array.from({ length: SIDE * SIDE }, () => Math.random());
  let time = 0, last = 0, left = 0, next = 0, strike = { x: 0, y: 0, at: -10, lines: [] }, cores;

  // From a point of the sky to the ground, with branches that die on the way.
  function bolt(x, y) {
    const lines = [];
    const grow = (x, y, end, wide, lean) => {
      const line = [[x, y]];
      while (y < end) {
        y += 6 + Math.random() * 16;
        x += (Math.random() - 0.5) * 30 + lean;
        line.push([x, y]);
        if (wide > 1 && Math.random() < 0.14) {
          grow(x, y, y + 40 + Math.random() * 130, wide * 0.45, (Math.random() - 0.5) * 22);
        }
      }
      lines.push({ line, wide });
    };
    grow(x, y, height, 3.2, (Math.random() - 0.5) * 5);
    strike = { x, y: y + 40, at: time, lines };
    next = time + APART[0] + Math.random() * (APART[1] - APART[0]);
    left = REST;
    wake();
  }
  const anywhere = () => bolt(width * (0.12 + 0.76 * Math.random()), height * (0.08 + 0.22 * Math.random()));

  function draw(light) {
    pen.save();
    pen.globalCompositeOperation = "lighter";
    pen.lineJoin = pen.lineCap = "round";
    pen.shadowColor = "#f5e14a";
    for (const { line, wide } of strike.lines) {
      pen.beginPath();
      for (const [x, y] of line) pen.lineTo(x, y);
      pen.shadowBlur = 22 * light;
      pen.lineWidth = wide * (0.5 + light);
      pen.strokeStyle = `rgb(255 247 200 / ${Math.min(1, light * 1.2)})`;
      pen.stroke();
    }
    pen.restore();
  }

  pointer("pointerdown", (x, y) => bolt(x, Math.min(y, height * 0.6)));
  return {
    begin: anywhere,
    again: anywhere,
    changed() { left = REST; },
    frame() {
      const now = performance.now() / 1000;
      if (left <= 0) return void (last = 0);
      const step = Math.min(last ? now - last : 0, 0.25);
      last = now;
      time += step;
      left -= step;
      if (time > next && left > 5) anywhere();
      const { sky, default: zeus } = code();
      if (zeus && !cores) {
        cores = 1;
        zeus.cores?.then((n) => { cores = n; });
      }
      const light = Math.exp((strike.at - time) / FADES);
      const began = performance.now();
      sky(seen.data, width, table, time, strike.x, strike.y, light * 2.4);
      const taken = performance.now() - began;
      pen.putImageData(seen, 0, 0);
      if (light > 0.02) draw(light);
      const n = zeus ? cores : 1;
      return [taken, n > 1 ? `on ${n} cores` : "on one core"];
    }
  };
}
