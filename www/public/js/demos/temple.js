// A temple of marble. `draw` computes every pixel from the place of the eye and
// of the sun: there is no model and no picture of it. The sun follows the
// pointer, and goes through a day by itself when nobody holds it.
const DAY = 14; // seconds from one side of the sky to the other
const HOLDS = 2.5; // seconds until the sun leaves the pointer
const REST = 30; // seconds until everything stops, when nobody touches it
const SLOW = 100; // a picture that takes longer, in ms, leaves as much to the page

export default function temple({ pen, width, height, code, wake, pointer }) {
  const seen = pen.createImageData(width, height);
  // Where the sun is: around the temple, and above the ground.
  let around = -0.9, above = 0.12, day = 0, last = 0, left = 0, held = -HOLDS, time = 0, on, free = 0;
  let aim = [around, above];

  pointer("pointermove", hold);
  pointer("pointerdown", hold);
  function hold(x, y) {
    held = time;
    left = REST;
    aim = [(x / width - 0.5) * 3.6, 0.06 + (1 - y / height) * 1.1];
  }

  return {
    begin() { left = REST; },
    again() { day = 0; held = time - HOLDS; left = REST; },
    changed() { left = REST; },
    frame() {
      const wait = free - performance.now();
      if (wait > 0) return void setTimeout(wake, wait);
      const now = performance.now() / 1000;
      if (left <= 0) return void (last = 0);
      const passed = last ? now - last : 0, step = Math.min(passed, 0.25);
      last = now;
      time += step;
      left -= passed;
      if (time - held >= HOLDS) {
        day = (day + step / DAY) % 1;
        aim = [(day - 0.5) * 3.6, 0.06 + Math.sin(day * Math.PI) * 0.85];
      }
      // It never jumps from one place to the next.
      const part = 1 - Math.exp(-step * 5);
      around += (aim[0] - around) * part;
      above += (aim[1] - above) * part;

      const { draw, default: zeus } = code();
      if (zeus && on === undefined) {
        on = null;
        zeus.cores?.then((n) => { on ??= n > 1 ? `on ${n} cores` : "on one core"; });
        zeus.card?.then((there) => { if (there) on = "on the graphics card"; });
      }
      const eye = 0.62 + Math.sin(time * 0.12) * 0.28, away = eye + around;
      const began = performance.now();
      draw(seen.data, width, eye, Math.sin(away) * Math.cos(above), Math.sin(above), Math.cos(away) * Math.cos(above));
      const taken = performance.now() - began;
      if (taken > SLOW) free = performance.now() + taken;
      pen.putImageData(seen, 0, 0);
      return [taken, zeus ? on ?? "on one core" : "on one core"];
    }
  };
}
