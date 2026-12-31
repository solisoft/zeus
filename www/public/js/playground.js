(async function init() {
  document.addEventListener("soli:load", init);
  const marker = document.querySelector("[data-playground]");
  if (!marker) return;
  const samples = {
    mean: [["Measurements", "2, 4, 4, 4, 5, 5, 7, 9"]],
    top: [["Scores", "14, 89, 42, 17, 91"], ["Limit", "3"]],
    initials: [["Words", "Zeus runs here"]]
  };
  let zeus;
  try {
    zeus = await import(marker.dataset.playground);
  } catch {
    marker.hidden = false;
    marker.textContent = "WebAssembly could not load. The source and local instructions are below.";
    return;
  }

  function numeric(text, integers) {
    if (!text.trim()) return [];
    return text.split(",").map(token => {
      const n = Number(token);
      if (!token.trim() || !Number.isFinite(n)) throw new Error("Enter numbers separated by commas.");
      if (integers && !Number.isSafeInteger(n)) throw new Error("Use whole numbers within the safe integer range.");
      return n;
    });
  }

  for (const code of document.querySelectorAll(".playground figure.zeus")) {
    const name = code.textContent.match(/export def (\w+)/)?.[1];
    if (!samples[name] || code.nextElementSibling?.classList.contains("runner")) continue;
    const form = document.createElement("form");
    form.className = "runner";
    const inputs = samples[name].map(([caption, value]) => {
      const label = document.createElement("label");
      label.textContent = caption;
      const field = document.createElement("input");
      field.defaultValue = value;
      field.maxLength = caption === "Limit" ? 5 : 512;
      if (caption === "Limit") label.className = "limit";
      label.append(field);
      form.append(label);
      return field;
    });
    const output = document.createElement("output");
    for (const [type, text] of [["submit", "Run"], ["reset", "Reset"]]) {
      const button = document.createElement("button");
      button.type = type;
      button.textContent = text;
      form.append(button);
    }
    form.append(output);
    code.after(form);
    function run() {
      const value = inputs[0].value;
      try {
        let result;
        if (name === "mean") result = zeus.mean(numeric(value, false));
        if (name === "top") {
          const limit = numeric(inputs[1].value, true);
          if (limit.length !== 1) throw new Error("Enter one integer as the limit.");
          result = "[" + zeus.top(numeric(value, true), limit[0]).join(", ") + "]";
        }
        if (name === "initials") result = JSON.stringify(zeus.initials(value));
        output.className = "";
        output.value = "Result   " + result;
      } catch (error) {
        output.className = "bad";
        output.value = error.message;
      }
    }
    form.addEventListener("submit", event => { event.preventDefault(); run(); });
    form.addEventListener("reset", () => queueMicrotask(run));
    form.addEventListener("input", () => { output.value = "Run to update the result"; });
    run();
  }
})();
