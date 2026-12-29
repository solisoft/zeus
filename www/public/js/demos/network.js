// A small network learns the picture while it is shown. At each frame it learns
// for some milliseconds, then paints a few lines of what it knows.
const WIDTH = 210, HEIGHT = 130;
const LEARN = 9, PAINT = 4; // milliseconds in a frame
const ENOUGH = 12000; // steps

export default function network({ pen, width, height, picture, code }) {
  const small = new OffscreenCanvas(WIDTH, HEIGHT).getContext("2d", { willReadFrequently: true });
  small.drawImage(picture, 0, 0, WIDTH, HEIGHT);
  const lesson = small.getImageData(0, 0, WIDTH, HEIGHT).data;
  const seen = small.createImageData(WIDTH, HEIGHT);
  let waves, net, slope, spread, done, line, painted, steps, lines;

  function forget() {
    waves ??= code().places(WIDTH, HEIGHT);
    net = code().fresh(5);
    slope = new Float32Array(net.length);
    spread = new Float32Array(net.length);
    done = line = painted = 0;
    steps = lines = 1;
  }

  return {
    begin: forget,
    again: forget,
    changed: forget,
    frame() {
      // The last lines are painted once it has learnt everything.
      if (!net || painted >= HEIGHT) return;
      const { learn, paint } = code();
      const began = performance.now();
      if (done < ENOUGH) {
        learn(net, slope, spread, waves, lesson, done, steps);
        done += steps;
      } else {
        painted += lines;
      }
      const learnt = performance.now();
      paint(net, waves, seen.data, line * WIDTH, lines * WIDTH);
      const taken = (learnt - began) / steps, drawing = (performance.now() - learnt) / lines;
      small.putImageData(seen, 0, 0);
      pen.imageSmoothingQuality = "high";
      pen.drawImage(small.canvas, 0, 0, width, height);

      line = (line + lines) % HEIGHT;
      // As many as there is time for. It changes slowly: one slow frame is nothing.
      if (done < ENOUGH) steps = Math.max(1, Math.min(steps + 1, Math.round(LEARN / taken)));
      lines = Math.max(1, Math.min(lines + 1, Math.round(PAINT / drawing), HEIGHT - line));
      return [taken, `${done.toLocaleString("en")} steps`];
    }
  };
}
