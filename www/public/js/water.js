/* The water on the page about JavaScript.
 *
 * Two arrays hold the height of each point, now and just before. At each frame
 * `move` computes the next heights and `draw` the picture seen through them,
 * both in Zeus (ripples.wasm) or both in JavaScript (ripples-plain.js). This
 * file only disturbs the water, times the two calls and shows the pixels.
 *
 * It stops when the water is flat or out of sight. With reduced motion, nothing
 * moves before the button is pressed. */
(function () {
  "use strict";

  const FLAT = 420; // frames until a wave cannot be seen
  const STEP = 1000 / 60;
  const started = new WeakSet();

  async function start() {
    const figure = document.querySelector("[data-water]");
    if (!figure) return;
    if (started.has(figure)) return figure.classList.add("live");
    started.add(figure);

    const canvas = figure.querySelector("canvas");
    const { width, height } = canvas;
    const pen = canvas.getContext("2d", { willReadFrequently: true });
    const picture = new Image();
    picture.src = figure.dataset.picture;
    const [zeus, plain] = await Promise.all([
      import(figure.dataset.zeus),
      import(figure.dataset.plain),
      picture.decode()
    ]);
    pen.drawImage(picture, 0, 0, width, height);
    const under = pen.getImageData(0, 0, width, height).data;
    const seen = pen.getImageData(0, 0, width, height);

    const by = { zeus, plain };
    const times = { zeus: [], plain: [] };
    const still = window.matchMedia("(prefers-reduced-motion: reduce)");
    let now = new Float32Array(width * height), before = new Float32Array(width * height);
    let left = 0, frame = 0, last = 0, told = 0, visible = false, from = null;

    const chosen = () => figure.querySelector("input:checked").value;

    function compute() {
      const { move, draw } = by[chosen()];
      const began = performance.now();
      move(now, before, width);
      [now, before] = [before, now];
      draw(now, under, seen.data, width);
      const taken = times[chosen()];
      taken.push(performance.now() - began);
      if (taken.length > 60) taken.shift();
      pen.putImageData(seen, 0, 0);
    }
    function tell(time) {
      if (time - told < 300) return;
      told = time;
      const taken = times[chosen()].toSorted((a, b) => a - b);
      if (taken.length < 20) return;
      const shown = figure.querySelector("input:checked ~ output");
      shown.textContent = `${taken[taken.length >> 1].toFixed(1)} ms`;
    }
    function step(time) {
      frame = 0;
      if (!figure.isConnected || !visible || !left) return;
      // Screens that show more than 60 frames a second do not make it faster.
      if (time - last > STEP - 2) {
        last = time;
        left -= 1;
        compute();
        tell(time);
      }
      go();
    }
    function go() {
      if (!frame) frame = requestAnimationFrame(step);
    }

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
      go();
    }
    const stone = (x, y) => press(x, y, 15, 210);

    function place(event) {
      const box = canvas.getBoundingClientRect();
      return { x: (event.clientX - box.left) * width / box.width, y: (event.clientY - box.top) * height / box.height };
    }
    canvas.addEventListener("pointermove", (event) => {
      if (still.matches) return;
      const to = place(event);
      const away = from ? Math.hypot(to.x - from.x, to.y - from.y) : 0;
      // One wake, however far apart the events are.
      for (let part = 0; part < away; part += 6) {
        press(from.x + (to.x - from.x) * part / away, from.y + (to.y - from.y) * part / away, 9, 16);
      }
      from = to;
    });
    canvas.addEventListener("pointerleave", () => { from = null; });
    canvas.addEventListener("pointerdown", (event) => {
      const at = place(event);
      stone(at.x, at.y);
    });
    figure.querySelector("button").addEventListener("click", () => {
      stone(width * (0.15 + 0.7 * Math.random()), height * (0.15 + 0.7 * Math.random()));
    });
    // The other one starts on water that moves, to have something to compute.
    figure.querySelector("fieldset").addEventListener("change", () => {
      told = performance.now();
      if (left < FLAT / 2) stone(width * 0.5, height * 0.6);
    });

    figure.classList.add("live");
    new IntersectionObserver((entries, observer) => {
      if (!figure.isConnected) return observer.disconnect();
      const first = !visible && !last && !still.matches;
      visible = entries.at(-1).isIntersecting;
      if (visible && first) stone(width * 0.23, height * 0.3);
      if (visible) go();
    }, { threshold: 0.4 }).observe(canvas);
  }

  // Soli swaps the body when a link is followed, and runs a file only once.
  const run = () => start().catch((error) => console.error("the water cannot start:", error));
  document.addEventListener("soli:load", run);
  run();
})();
