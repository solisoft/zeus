/* A game of Connect Four against the model that a post has trained. Zeus knows the
 * rules, chooses the moves of the model and says what it thinks of the board; this
 * file holds the columns that were played, and draws them. */
(function () {
  "use strict";

  const COLUMNS = 7, ROWS = 6, PLACES = 42;
  const PAUSE = 420; // milliseconds before the model answers, while the stone falls
  const SVG = "http://www.w3.org/2000/svg";
  const started = new WeakSet();
  const across = (column) => 40 + column * 60;
  const down = (row) => 340 - row * 60;

  function drawn(name, attributes) {
    const shape = document.createElementNS(SVG, name);
    for (const key in attributes) shape.setAttribute(key, attributes[key]);
    return shape;
  }

  // Lightning, from above the board to the highest of the four, then through the others.
  function bolt(places) {
    const four = places.map(([column, row]) => [across(column), down(row)]).sort((a, b) => a[1] - b[1] || b[0] - a[0]);
    const points = [[four[0][0] + 60, -10], [four[0][0] + 20, four[0][1] / 2 - 8], [four[0][0] + 42, four[0][1] / 2], four[0]];
    for (let i = 1; i < four.length; i++) {
      const [[ax, ay], [bx, by]] = [four[i - 1], four[i]];
      const [x, y, turn] = [(ax + bx) / 2, (ay + by) / 2, 0.16];
      points.push([x - (by - ay) * turn, y + (bx - ax) * turn], [x + (by - ay) * turn, y - (bx - ax) * turn], [bx, by]);
    }
    return `M${points.map((point) => point.map(Math.round).join(" ")).join("L")}`;
  }

  async function start(figure) {
    if (started.has(figure)) return;
    started.add(figure);

    const find = (what) => figure.querySelector(what);
    const [picture, stones, said, mark] = ["svg", "svg g", ".said", ".scale i"].map(find);
    const columns = [...figure.querySelectorAll(".columns button")];
    const [zeus, weights] = await Promise.all([
      import(figure.dataset.zeus),
      fetch(figure.dataset.weights).then((answer) => {
        if (!answer.ok) throw new Error(`the weights: ${answer.status}`);
        return answer.arrayBuffer();
      })
    ]);
    zeus.teach(new Float32Array(weights));

    // `yours` is 0 when you begin, and 1 when the model does.
    let played = [], yours = 0, over = false, waiting = 0, ghost = null;
    const chosen = (name) => find(`[name=duel-${name}]:checked`).value;
    const trained = () => chosen("model") === "trained";
    const height = (column) => played.filter((other) => other === column).length;
    const yourTurn = () => !over && !waiting && played.length % 2 === yours;

    function stone(column, row, player) {
      const from = down(row) + 30;
      const shape = drawn("circle", { class: `stone ${player}`, cx: across(column), cy: down(row), r: 26 });
      shape.style.cssText = `--turn: 0; --from: -${from}px; --fall: ${0.18 + from * 0.0007}s`;
      return shape;
    }

    // Where your stone would fall, under the pointer or the keyboard.
    function aim(column) {
      ghost?.remove();
      ghost = null;
      if (column < 0 || !yourTurn() || height(column) === ROWS) return;
      ghost = stone(column, height(column), "careful ghost");
      stones.append(ghost);
    }

    function show(text, more = "") {
      // the model speaks for whoever plays now, and a full board is a draw
      const worth = zeus.judge(played, trained()) * (played.length % 2 === yours ? -1 : 1);
      mark.style.left = `${over && !line().length ? 50 : 50 + 50 * worth}%`;
      columns.forEach((button, column) => {
        button.setAttribute("aria-disabled", String(!yourTurn() || height(column) === ROWS));
      });
      said.textContent = text;
      find(".took").textContent = more;
      picture.setAttribute("aria-label", described());
    }

    function described() {
      if (!played.length) return "An empty board of Connect Four";
      const moves = played.map((column, turn) => `${turn % 2 === yours ? "you" : "model"} ${column + 1}`);
      return `A board of Connect Four. Columns played: ${moves.join(", ")}.`;
    }

    const line = () => Array.from(zeus.won(played), Number).map((place) => [Math.floor(place / 7), place % 7]);

    // Puts a stone, and says whether the game goes on.
    function drop(column) {
      const player = played.length % 2 === yours ? "careful" : "model";
      aim(-1);
      stones.append(stone(column, height(column), player));
      played.push(column);
      const four = line();
      over = four.length > 0 || played.length === PLACES;
      if (!four.length) return !over;
      for (const [column, row] of four) {
        stones.querySelector(`[cx="${across(column)}"][cy="${down(row)}"]`).classList.add("struck");
      }
      picture.append(drawn("path", { class: "flash", d: bolt(four) }));
      return false;
    }

    function ended() {
      if (!line().length) return "A draw: the board is full.";
      return (played.length - 1) % 2 === yours ? "You win." : "The model wins.";
    }

    function answer() {
      const before = performance.now();
      const column = zeus.answer(played, Number(chosen("further")), trained());
      const taken = performance.now() - before;
      waiting = 0;
      const time = taken < 0.1 ? "less than 0.1" : taken.toFixed(1);
      show(drop(column) ? "Your turn." : ended(), `The model chose column ${column + 1} in ${time} ms.`);
    }

    function wait() {
      waiting = setTimeout(answer, PAUSE);
      show("The model is playing.");
    }

    function again() {
      clearTimeout(waiting);
      waiting = 0;
      yours = played.length ? 1 - yours : yours;
      played = [];
      over = false;
      stones.replaceChildren();
      find(".flash")?.remove();
      if (yours === 1) wait();
      else show("Your turn.", "Choose a column.");
    }

    columns.forEach((button, column) => {
      button.addEventListener("click", () => {
        if (!yourTurn() || height(column) === ROWS) return;
        if (drop(column)) wait();
        else show(ended());
      });
      for (const event of ["pointerenter", "focus"]) button.addEventListener(event, () => aim(column));
      for (const event of ["pointerleave", "blur"]) button.addEventListener(event, () => aim(-1));
    });
    find(".again").addEventListener("click", again);
    // Another model thinks something else of the same board, and plays the next moves.
    figure.addEventListener("change", () => show(said.textContent, find(".took").textContent));

    figure.classList.add("live");
    show("Your turn.", "Choose a column.");
  }

  // Soli swaps the body when a link is followed, and runs a file only once.
  function run() {
    for (const figure of document.querySelectorAll("[data-duel]")) {
      start(figure).catch((error) => {
        console.error("the game cannot start:", error);
        figure.querySelector(".said").textContent = "The game did not load.";
        figure.querySelector(".took").textContent = "Reload the page to try again.";
      });
    }
  }
  document.addEventListener("soli:load", run);
  run();
})();
