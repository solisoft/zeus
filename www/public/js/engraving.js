// One portrait and one Zeus function. Compare the bytes before showing a time.
(function () {
  const started = new WeakSet();
  const bytes = text => Uint8Array.from(atob(text), c => c.charCodeAt(0));
  const ms = time => time.toFixed(2) + " ms";

  async function start(figure) {
    const canvas = figure.querySelector("canvas");
    const { width, height } = canvas;
    const pen = canvas.getContext("2d");
    const split = figure.querySelector("input");
    const button = figure.querySelector("button");
    const [cpu, gpu, server] = figure.querySelectorAll("dd");
    const [{ default: zeus, engrave }, light] = await Promise.all([
      import(figure.dataset.engraving),
      fetch(figure.dataset.light).then(r => r.text()).then(bytes)
    ]);
    if (light.length !== width * height) throw new Error("Wrong portrait size");

    const photo = pen.createImageData(width, height);
    const print = pen.createImageData(width, height);
    for (const [i, v] of light.entries()) photo.data.set([v, v, v, 255], i * 4);
    function show() {
      const x = split.valueAsNumber;
      split.setAttribute("aria-valuetext", Math.round(x / width * 100) + "% marble");
      pen.putImageData(print, 0, 0);
      if (x) pen.putImageData(photo, 0, 0, 0, 0, x, height);
      pen.fillStyle = "#f5e14a";
      if (x && x < width) pen.fillRect(x - 1, 0, 2, height);
    }
    split.oninput = show;
    function move(event) {
      const bounds = canvas.getBoundingClientRect();
      split.value = (event.clientX - bounds.left) * width / bounds.width;
      show();
    }
    canvas.onpointerdown = event => {
      canvas.setPointerCapture(event.pointerId);
      move(event);
    };
    canvas.onpointermove = event => {
      if (canvas.hasPointerCapture(event.pointerId)) move(event);
    };

    async function compare() {
      button.disabled = true;
      gpu.textContent = server.textContent = "Measuring…";
      const start = performance.now();
      const ink = engrave(light, width, false);
      cpu.textContent = ms(performance.now() - start);
      for (const [i, v] of ink.entries()) {
        print.data.set([20 + v * .90, 26 + v * .85, 53 + v * .58, 255], i * 4);
      }
      show();
      split.disabled = false;
      const result = (other, time) => other.length === ink.length && ink.every((v, i) => v === other[i])
        ? ms(time) : "Pixels differ";

      async function native() {
        const response = await fetch("/engraving", { cache: "no-store", signal: AbortSignal.timeout(10000) });
        const data = await response.json();
        server.textContent = data.available ? result(bytes(data.ink), data.ms) : "Not installed";
      }
      async function card() {
        if (!await zeus.card) return void (gpu.textContent = "Unavailable");
        const before = zeus.on_card.ran;
        const start = performance.now();
        const other = engrave(light, width, true);
        const elapsed = performance.now() - start;
        gpu.textContent = zeus.on_card.ran > before ? result(other, elapsed) : "CPU fallback";
      }
      await Promise.all([
        native().catch(() => { server.textContent = "Unavailable"; }),
        card().catch(() => { gpu.textContent = "Unavailable"; })
      ]);
      button.disabled = false;
    }
    button.onclick = compare;
    await compare();
  }

  function run() {
    for (const figure of document.querySelectorAll("[data-engraving]")) {
      if (started.has(figure)) continue;
      started.add(figure);
      start(figure).catch(error => {
        figure.querySelector("figcaption").textContent = "Could not load the engraving.";
        console.error(error);
      });
    }
  }
  document.addEventListener("soli:load", run);
  run();
})();
