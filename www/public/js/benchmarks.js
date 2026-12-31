// The Markdown table also serves readers without scripts and the repository.
(function init() {
  document.addEventListener("soli:load", init);
  const table = document.querySelector(".benchmarks main table");
  if (!table || table.closest("details")) return;
  const [header, ...rows] = table.rows;
  const languages = Array.from(header.cells).slice(1).map(cell => cell.textContent.trim());
  const chart = document.createElement("section");
  chart.className = "timings";
  chart.setAttribute("aria-label", "Native running times");
  const label = document.createElement("label");
  label.textContent = "Show time in ";
  const units = document.createElement("select");
  units.add(new Option("milliseconds", "ms"));
  languages.forEach(lang => units.add(new Option("multiples of " + lang + " time", lang)));
  label.append(units);
  const grid = document.createElement("div");
  grid.setAttribute("aria-live", "polite");
  chart.append(label, grid);

  function draw() {
    const base = languages.indexOf(units.value);
    grid.replaceChildren();
    for (const row of rows) {
      const [name, ...cells] = row.cells;
      const times = cells.map(cell => Number(cell.textContent));
      const longest = Math.max(...times);
      const group = document.createElement("figure");
      const title = document.createElement("figcaption");
      title.textContent = name.textContent;
      group.append(title);
      times.forEach((time, i) => {
        const line = document.createElement("div");
        const bar = document.createElement("span");
        bar.setAttribute("aria-hidden", "true");
        bar.style.setProperty("--length", (100 * time / longest) + "%");
        const value = document.createElement("span");
        value.textContent = base < 0 ? time.toFixed(2) + " ms" : (time / times[base]).toFixed(3) + "×";
        if (languages[i] === "Zeus") line.className = "zeus-time";
        line.append(languages[i], bar, value);
        group.append(line);
      });
      grid.append(group);
    }
  }

  draw();
  units.addEventListener("change", draw);
  const details = document.createElement("details");
  const summary = document.createElement("summary");
  summary.textContent = "Table in milliseconds";
  const wrapper = table.closest(".table");
  wrapper.before(chart, details);
  details.append(summary, wrapper);
})();
