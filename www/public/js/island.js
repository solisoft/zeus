/* An island that rain carves. Zeus computes the land, the rain, the light and the
 * picture; this file holds the arrays, the pointer and the clock.
 *
 * A figure with `data-race` shows the same island twice, after the rain that Soli
 * lets fall in the same time alone and with Zeus. */
(function () {
  "use strict";

  const SIDE = 400, SKY = 256;
  const EYE = { up: 112, far: 470 };
  const BEGIN = { turn: 1.5, seed: 8 };
  const DOWNPOUR = 450000, SHOWER = 150000; // drops, at first and after a bolt
  const RAIN = 4; // milliseconds of rain in a picture, at most
  const REST = 40000; // milliseconds until everything stops, when nobody touches it
  const FLASH = 260; // milliseconds that a bolt is seen
  const started = new WeakSet();
  const still = window.matchMedia("(prefers-reduced-motion: reduce)");
  const count = (n) => Math.round(n).toLocaleString("en");

  function island(zeus, seed) {
    const it = {
      land: new Float32Array(SIDE * SIDE),
      wet: new Float32Array(SIDE * SIDE),
      look: new Float32Array(SIDE * SIDE * 4),
      falls: 0,
      again(seed) {
        it.wet.fill(0);
        it.falls = 0;
        zeus.rise(it.land, SIDE, seed);
      },
      rain(drops) {
        zeus.dry(it.wet, Math.min(drops / 90000, 1));
        zeus.rain(it.land, it.wet, SIDE, drops, it.falls++);
      },
      paint(seen, clouds, turn, hour, time) {
        zeus.shade(it.land, it.wet, clouds, it.look, SIDE, hour, time);
        zeus.view(it.land, it.look, clouds, seen.data, SIDE, seen.width, seen.height, turn, EYE.up, EYE.far, hour, time);
      }
    };
    it.again(seed);
    return it;
  }

  // Draws at each frame while the figure is in sight, `frame` asks for more, and
  // somebody touched it a short time ago.
  function run(figure, frame) {
    let next = 0, last = 0, touched = 0, visible = false;
    function step(now) {
      next = 0;
      if (!figure.isConnected || !visible) return void (last = 0);
      const passed = Math.min(last ? now - last : 16, 50) / 1000;
      last = now;
      if (frame(passed, now) && now - touched < REST) more();
      else last = 0;
    }
    function more() {
      if (!next) next = requestAnimationFrame(step);
    }
    function wake() {
      touched = performance.now();
      more();
    }
    figure.querySelector("canvas").addEventListener("pointermove", wake);
    new IntersectionObserver((entries, observer) => {
      if (!figure.isConnected) return observer.disconnect();
      visible = entries.at(-1).isIntersecting;
      if (visible) wake();
    }, { threshold: 0.2 }).observe(figure.querySelector("canvas"));
    return wake;
  }

  function place(canvas, event) {
    const box = canvas.getBoundingClientRect();
    return [(event.clientX - box.left) * canvas.width / box.width, (event.clientY - box.top) * canvas.height / box.height];
  }

  // From the top of the picture to where it strikes, in shorter and shorter steps.
  function bolt([x, y]) {
    const lines = [];
    (function split(ax, ay, bx, by, wide, deep) {
      if (deep === 0) return void lines.push([ax, ay, bx, by, wide]);
      const spread = Math.hypot(bx - ax, by - ay) * 0.22;
      const mx = (ax + bx) / 2 + (Math.random() - 0.5) * spread, my = (ay + by) / 2 + (Math.random() - 0.5) * spread * 0.4;
      split(ax, ay, mx, my, wide, deep - 1);
      split(mx, my, bx, by, wide, deep - 1);
      if (wide > 1 && deep > 2 && Math.random() < 0.55) {
        split(mx, my, mx + (Math.random() - 0.5) * 190, my + 40 + Math.random() * 90, wide * 0.4, deep - 2);
      }
    })(x + (Math.random() - 0.5) * 260, -10, x, y, 3.4, 6);
    return lines;
  }

  function carve(figure, zeus, clouds) {
    const canvas = figure.querySelector("canvas"), pen = canvas.getContext("2d");
    const { width, height } = canvas;
    const [hour, rains] = figure.querySelectorAll("input"), told = figure.querySelector("output");
    const [other, strike] = figure.querySelectorAll("button");
    const seen = pen.createImageData(width, height);
    const here = island(zeus, BEGIN.seed);
    let turn = BEGIN.turn, time = 0, said = 0, took = 0, begun = 0;
    // The drops that are still to fall, those that fell, and how many at a time.
    let left = DOWNPOUR, fallen = 0, drops = 1500;
    let held = null, pull = 0, lines = [], struck = -FLASH;

    function hit(at, now) {
      const [x, y] = zeus.find(here.land, SIDE, width, height, turn, EYE.up, EYE.far, ...at);
      if (x === undefined) return;
      // One bolt at a time: a light that flickers can hurt.
      if (now - struck > 700) {
        struck = now;
        lines = bolt(at);
      }
      held = [x, y];
      pull = Math.max(pull, 0.45);
      // The bolt brings the rain.
      left = Math.max(left, SHOWER);
    }
    const wake = run(figure, (passed, now) => {
      begun ||= now;
      const moves = !still.matches;
      time += moves ? passed : 0;
      if (moves && !pointed) turn += passed * 0.045;
      if (aim) hit(aim, now);
      const began = performance.now();
      if (pull > 0 && held) {
        zeus.pull(here.land, SIDE, ...held, 15, Math.min(passed, pull) * 0.42);
        pull -= passed;
      }
      // The hills are seen as they were for a moment.
      const raining = left > 0 && (now - begun > 1200 || !moves);
      if (raining) {
        const start = performance.now(), falls = Math.min(drops, left);
        here.rain(falls);
        fallen += falls;
        left -= falls;
        const taken = performance.now() - start;
        drops = Math.round(Math.min(1200, Math.max(200, drops * Math.min(1.2, RAIN / Math.max(taken, 0.1)))));
        // Without motion, only what the rain made of it is seen.
        if (!moves && left > 0) return true;
      }
      rains.checked = left > 0;
      here.paint(seen, clouds, turn, hour.valueAsNumber, time);
      took += (performance.now() - began - took) * (took ? 0.08 : 1);
      pen.putImageData(seen, 0, 0);
      if (raining && moves) shower(Math.min(1, left / 40000));
      const flash = 1 - (now - struck) / FLASH;
      if (flash > 0) light(flash);
      figure.classList.add("live");
      if (now - said > 300) {
        said = now;
        told.textContent = `${count(fallen)} drops, ${took.toFixed(0)} ms a picture`;
      }
      return moves || pull > 0 || flash > 0 || aim;
    });

    function shower(strong) {
      pen.beginPath();
      for (let i = 0; i < 110 * strong; i++) {
        const x = Math.random() * width, y = Math.random() * height * 0.92, long = 10 + Math.random() * 16;
        pen.moveTo(x, y);
        pen.lineTo(x - long * 0.16, y + long);
      }
      pen.lineWidth = 1;
      pen.strokeStyle = "rgb(225 235 255 / .22)";
      pen.stroke();
    }
    function light(strong) {
      if (!still.matches) {
        pen.fillStyle = `rgb(245 225 74 / ${strong * 0.10})`;
        pen.fillRect(0, 0, width, height);
      }
      pen.lineCap = pen.lineJoin = "round";
      for (const [colour, wider] of [[`rgb(245 225 74 / ${strong * 0.35})`, 4.5], [`rgb(255 251 220 / ${strong})`, 1]]) {
        pen.strokeStyle = colour;
        for (const wide of new Set(lines.map((line) => line[4]))) {
          pen.lineWidth = wide * wider;
          pen.beginPath();
          let end;
          for (const [ax, ay, bx, by, own] of lines) {
            if (own !== wide) continue;
            if (!end || end[0] !== ax || end[1] !== ay) pen.moveTo(ax, ay);
            pen.lineTo(bx, by);
            end = [bx, by];
          }
          pen.stroke();
        }
      }
    }

    let aim = null, pointed = false;
    canvas.addEventListener("pointerdown", (event) => {
      canvas.setPointerCapture(event.pointerId);
      aim = place(canvas, event);
      pointed = true;
      wake();
    });
    canvas.addEventListener("pointermove", (event) => { if (aim) aim = place(canvas, event); });
    for (const kind of ["pointerup", "pointercancel"]) canvas.addEventListener(kind, () => { aim = null; pointed = false; });
    strike.addEventListener("click", () => {
      hit([width * (0.35 + Math.random() * 0.3), height * (0.52 + Math.random() * 0.2)], performance.now());
      wake();
    });
    other.addEventListener("click", () => {
      here.again(1 + Math.floor(Math.random() * 1e6));
      left = DOWNPOUR;
      fallen = begun = 0;
      wake();
    });
    hour.addEventListener("input", wake);
    rains.addEventListener("change", () => {
      left = rains.checked ? DOWNPOUR : 0;
      wake();
    });
  }

  async function race(figure, zeus, clouds) {
    const told = figure.querySelectorAll("dd");
    const result = await fetch(figure.dataset.race).then((r) => r.json());
    if (!result.zeus) return void figure.replaceChildren("The server of this site cannot compare them now.");
    const canvas = figure.querySelector("canvas"), pen = canvas.getContext("2d");
    const { width, height } = canvas, split = figure.querySelector("input");
    const sides = [result.soli, result.zeus].map(({ drops, times }, i) => {
      told[i].textContent = `${count(drops * times)} drops`;
      return { it: island(zeus, BEGIN.seed), seen: pen.createImageData(width, height), drops, left: times };
    });
    let turn = BEGIN.turn, time = 0;
    const wake = run(figure, (passed) => {
      const moves = !still.matches;
      if (moves) {
        time += passed;
        turn += passed * 0.045;
      }
      // The same drops as on the server, a few at each frame.
      const start = performance.now();
      for (const side of sides) {
        while (side.left > 0 && performance.now() - start < 12) {
          side.it.rain(side.drops);
          side.left--;
        }
      }
      const x = split.valueAsNumber;
      for (const { it, seen } of sides) it.paint(seen, clouds, turn, 18.5, time);
      pen.putImageData(sides[1].seen, 0, 0);
      if (x) pen.putImageData(sides[0].seen, 0, 0, 0, 0, x, height);
      pen.fillStyle = "#f5e14a";
      if (x && x < width) pen.fillRect(x - 1, 0, 2, height);
      figure.classList.add("live");
      return moves || sides.some((side) => side.left > 0);
    });
    const move = (event) => {
      split.value = place(canvas, event)[0];
      wake();
    };
    split.addEventListener("input", wake);
    canvas.addEventListener("pointerdown", (event) => {
      canvas.setPointerCapture(event.pointerId);
      move(event);
    });
    canvas.addEventListener("pointermove", (event) => { if (canvas.hasPointerCapture(event.pointerId)) move(event); });
  }

  async function start(figure) {
    if (started.has(figure)) return;
    started.add(figure);
    const zeus = await import(figure.dataset.island);
    await zeus.default.cores;
    const clouds = new Float32Array(SKY * SKY);
    zeus.gather(clouds, SKY, 21);
    await (figure.dataset.race ? race : carve)(figure, zeus, clouds);
  }

  // Soli swaps the body when a link is followed, and runs a file only once.
  function all() {
    for (const figure of document.querySelectorAll("[data-island]")) {
      start(figure).catch((error) => console.error("the island cannot start:", error));
    }
  }
  document.addEventListener("soli:load", all);
  all();
})();
