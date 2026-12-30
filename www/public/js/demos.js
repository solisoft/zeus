/* The demos: a canvas, computed by Zeus in WebAssembly or by the same loops in
 * JavaScript, and the time that each one takes.
 *
 * A scene (js/demos/*.js) knows what is in the canvas. This file loads it with
 * the two programs, times them, and lets a demo run only when it is in sight and
 * has something to do. With reduced motion, nothing moves before the button is
 * pressed.
 *
 * A scene has `begin`, `again` for the button, `changed` when the other program
 * is chosen, and `frame(code)`, which returns the milliseconds to show and maybe
 * a note, or nothing when all is still. */
(function () {
  "use strict";

  const STEP = 1000 / 60;
  const started = new WeakSet();

  async function start(figure) {
    if (started.has(figure)) return figure.classList.add("live");
    started.add(figure);

    const canvas = figure.querySelector("canvas");
    const { width, height } = canvas;
    const pen = canvas.getContext("2d", { willReadFrequently: true });
    const { scene, zeus, plain, unit } = figure.dataset;
    const picture = new Image();
    picture.src = figure.dataset.picture;
    const [{ default: open }, ofZeus, ofPlain] = await Promise.all([
      import(scene), import(zeus), import(plain), picture.decode()
    ]);

    const code = { zeus: ofZeus, plain: ofPlain };
    const still = window.matchMedia("(prefers-reduced-motion: reduce)");
    let times = [], noted, frame = 0, last = 0, told = 0, visible = false, begun = false;
    const chosen = () => figure.querySelector("input:checked");
    const now = open({ canvas, pen, width, height, picture, code: () => code[chosen().value], wake, pointer });

    function tell(time, note) {
      // The first ones are slower. Not when each takes a second.
      const enough = times.length >= 15 || times.reduce((a, b) => a + b, 0) > 2000;
      if (time - told < 300 || !enough) return;
      told = time;
      const sorted = times.toSorted((a, b) => a - b);
      const shown = figure.querySelector("input:checked ~ output");
      shown.textContent = `${sorted[sorted.length >> 1].toFixed(1)} ms a ${unit}${note ? `, ${note}` : ""}`;
    }
    function step(time) {
      frame = 0;
      if (!figure.isConnected || !visible) return;
      // Screens that show more than 60 frames a second do not make it faster.
      if (time - last > STEP - 2) {
        last = time;
        const [taken, note] = now.frame() ?? [];
        if (taken === undefined) return;
        if (note !== noted) times = [];
        noted = note;
        times.push(taken);
        if (times.length > 60) times.shift();
        tell(time, note);
      }
      wake();
    }
    function wake() {
      if (!frame) frame = requestAnimationFrame(step);
    }

    // Where the pointer is, in pixels of the canvas.
    function pointer(kind, then) {
      canvas.addEventListener(kind, (event) => {
        if (still.matches && kind !== "pointerdown") return;
        const box = canvas.getBoundingClientRect();
        then((event.clientX - box.left) * width / box.width, (event.clientY - box.top) * height / box.height);
        wake();
      });
    }
    figure.querySelector("button").addEventListener("click", () => {
      begun = true;
      now.again();
      wake();
    });
    figure.querySelector("fieldset").addEventListener("change", () => {
      times = [];
      told = performance.now();
      if (!begun) return;
      now.changed();
      wake();
    });

    figure.classList.add("live");
    new IntersectionObserver((entries, observer) => {
      if (!figure.isConnected) return observer.disconnect();
      visible = entries.at(-1).isIntersecting;
      if (!visible) return;
      if (!begun && !still.matches) {
        begun = true;
        now.begin();
      }
      wake();
    }, { threshold: 0.4 }).observe(canvas);
  }

  // Soli swaps the body when a link is followed, and runs a file only once.
  function run() {
    for (const figure of document.querySelectorAll("[data-demo]")) {
      start(figure).catch((error) => console.error("a demo cannot start:", error));
    }
  }
  document.addEventListener("soli:load", run);
  run();
})();
