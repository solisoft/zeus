// Fixed samples leave the state of the live animations alone.
(function () {
  const started = new WeakSet();
  const money = n => "$" + (n / 100).toFixed(2);
  const ms = n => n < 0.01 ? "<0.01 ms" : n.toFixed(2) + " ms";
  const labels = {
    temple: "90 × 60 pixels", storm: "90 × 60 pixels", water: "20 steps and one frame",
    network: "10 training steps and one frame", dust: "150,000 grains and one frame",
    scribe: "128 probabilities after #"
  };

  async function get(url) {
    const response = await fetch(url, { cache: "no-store", signal: AbortSignal.timeout(15000) });
    if (!response.ok) throw new Error("Cannot load " + url);
    return response.json();
  }

  function timing(here, there, plain) {
    const times = ["WebAssembly " + ms(here)];
    times.push(there == null ? "Native library unavailable" : "Soli + Zeus " + ms(there));
    if (plain != null) times.push("Soli " + ms(plain));
    return times.join(" · ");
  }

  function matches(name, a, b) {
    if (a.length !== b.length) return false;
    if (name === "temple") {
      let different = 0;
      for (let i = 0; i < a.length; i++) if (Math.abs(a[i] - b[i]) > 3) different++;
      return different < a.length / 50;
    }
    const tolerance = { network: 12, scribe: 1e-4, search: 1e-6, similar: 1e-6, flight: 1e-6 }[name] || 0;
    return a.every((v, i) => Math.abs(v - b[i]) <= tolerance);
  }

  async function scene(panel, status) {
    const { zeus, demo } = panel.closest("figure").dataset;
    const { default: runtime, sample } = await import(zeus);
    const args = [];
    if (demo === "scribe") {
      const file = await fetch(new URL("scribe.bin", new URL(zeus, document.baseURI)));
      if (!file.ok) throw new Error("Cannot load the model");
      const bytes = await file.arrayBuffer();
      args.push(new Int8Array(bytes, 0, 1867776), new Float32Array(bytes, 1867776));
    }
    if (demo === "temple") await runtime.card;
    const before = runtime.on_card?.ran;
    const start = performance.now();
    const local = sample(...args);
    const elapsed = performance.now() - start;
    const device = demo === "temple" ? (runtime.on_card.ran > before ? " · WebGPU" : " · CPU") : "";
    const data = await get("/compare/" + demo);
    if (data.available) {
      const other = demo === "scribe" ? data.values : Uint8Array.from(atob(data.values), c => c.charCodeAt(0));
      if (!matches(demo, local, other)) return void (status.textContent = "The two samples differ.");
    }
    status.textContent = labels[demo] + device + " · " + timing(elapsed, data.ms);
  }

  function row(parent, label, value, href) {
    const term = document.createElement(href ? "a" : "span");
    term.textContent = label;
    if (href) term.href = href;
    const number = document.createElement("strong");
    number.textContent = value;
    parent.append(term, number);
  }

  function plot(parent, points) {
    const canvas = document.createElement("canvas");
    canvas.width = 600;
    canvas.height = 240;
    canvas.setAttribute("role", "img");
    canvas.setAttribute("aria-label", "Path of the bouncing ball");
    const pen = canvas.getContext("2d");
    pen.lineWidth = 2;
    pen.strokeStyle = "#b5c8ff";
    pen.setLineDash([4, 5]);
    pen.beginPath();
    for (let i = 0; i < points.length; i += 2) pen.lineTo(points[i], points[i + 1]);
    pen.stroke();
    pen.beginPath();
    pen.fillStyle = "#f5e14a";
    pen.arc(points.at(-2), points.at(-1), 12, 0, Math.PI * 2);
    pen.fill();
    parent.append(canvas);
    row(parent, "Position (px)", points.slice(-2).map(p => p.toFixed(2)).join(", "));
  }

  function show(parent, kind, args, values) {
    parent.replaceChildren();
    if (kind === "flight") return plot(parent, values);
    if (kind === "search" || kind === "similar") {
      const pages = document.querySelector('[data-kind="similar"] select').options;
      const best = values.map((value, i) => ({ value, i }))
        .filter(({ value, i }) => value > 0 && i !== args[2])
        .sort((a, b) => b.value - a.value).slice(0, 5);
      if (!best.length) parent.textContent = "No matching pages.";
      for (const { value, i } of best) row(parent, pages[i].text, value.toFixed(3), pages[i].dataset.path);
      return;
    }
    const names = {
      traffic: ["Requests", "Errors", "p50", "p95", "p99"],
      sales: ["North", "Central", "South"],
      discounts: ["Large orders", "Bulk orders", "Full price", "Total saved"],
      sheet: ["Ivory paper", "Ink", "Blue cloth", "Pen", "Unlabelled", "Brush", "Total"]
    };
    values.forEach((v, i) => {
      const dollars = kind === "sheet" || (kind === "discounts" && i === 3) || (kind === "sales" && args[1]);
      row(parent, names[kind][i], dollars ? money(v) : v.toLocaleString("en-US") + (kind === "traffic" && i > 1 ? " ms" : ""));
    });
  }

  async function experiment(form, status) {
    const { kind, module } = form.dataset;
    const params = new URLSearchParams(new FormData(form));
    const [data, code] = await Promise.all([get("/workshop/" + kind + "?" + params), import(module)]);
    const start = performance.now();
    const result = code[kind](...data.args);
    const elapsed = performance.now() - start;
    const local = Array.from(result, Number);
    if ([data.values, data.reference].some(other => other && !matches(kind, local, other))) {
      status.textContent = "The results differ. No times shown.";
      return;
    }
    show(form.querySelector(".results"), kind, data.args, local);
    status.textContent = timing(elapsed, data.ms, data.soli);
  }

  function run() {
    for (const panel of document.querySelectorAll(".comparison, .experiment")) {
      if (started.has(panel)) continue;
      started.add(panel);
      panel.hidden = false;
      const form = panel.matches("form");
      const status = panel.querySelector('[role="status"]');
      const controls = panel.querySelectorAll("button,input,select");
      async function compare(event) {
        event?.preventDefault();
        if (panel.getAttribute("aria-busy") === "true") return;
        panel.setAttribute("aria-busy", "true");
        status.textContent = "Measuring…";
        panel.querySelector(".results")?.replaceChildren();
        try {
          const done = form ? experiment(panel, status) : scene(panel, status);
          controls.forEach(el => { el.disabled = true; });
          await done;
        } catch (error) {
          status.textContent = "Could not run the comparison. Try again.";
          console.error(error);
        } finally {
          controls.forEach(el => { el.disabled = false; });
          panel.removeAttribute("aria-busy");
        }
      }
      if (!form) {
        panel.querySelector("button").onclick = compare;
        continue;
      }
      panel.onsubmit = compare;
      if (panel.dataset.kind === "flight") {
        const steps = panel.elements.steps;
        panel.querySelector("[data-step]").onclick = () => { steps.stepUp(); panel.requestSubmit(); };
        panel.querySelector("[data-reset]").onclick = () => { steps.value = 0; panel.requestSubmit(); };
      }
      // A long page should not call every library on first load.
      new IntersectionObserver(([entry], observer) => {
        if (!entry.isIntersecting) return;
        observer.disconnect();
        if (!status.textContent && panel.isConnected) panel.requestSubmit();
      }).observe(panel);
    }
  }
  document.addEventListener("soli:load", run);
  run();
})();
