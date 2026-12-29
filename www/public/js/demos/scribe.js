// A small language model writes. It computes some characters ahead, and each
// frame shows one. On the right are those that it could have written there, and
// how likely it found each of them.
const WEIGHTS = 1867776, SEEN = 256, MEMORY = 4 * 192 * SEEN, LETTERS = 128;
const AHEAD = 8;
const KEPT = 96; // characters it reads again when it has seen as many as it can
const STARTS = ["## How ", "## The ", "# A ", "## What ", "An array ", "## In ", "A struct ", "### When "];
const HEAT = 0.55;
const LINE = 26, LEFT = 32, TOP = 44, COLUMNS = 54, ROWS = 18, RIGHT = 640;
const FONT = '17px "Atkinson Hyperlegible Mono", monospace';

export default function scribe({ pen, width, height, code, wake }) {
  const answers = new Float32Array(MEMORY), carried = new Float32Array(MEMORY);
  const chances = new Float32Array(LETTERS * AHEAD), text = new Uint8Array(SEEN + 1);
  let weights, scales, seed, read, known, lines, count, coming, taken, turn = 0;

  async function load() {
    const answer = await fetch(new URL("../zeus/scribe.bin", import.meta.url));
    if (!answer.ok) throw new Error(`the weights are not there: ${answer.status}`);
    const bytes = await answer.arrayBuffer();
    weights = new Int8Array(bytes, 0, WEIGHTS);
    scales = new Float32Array(bytes, WEIGHTS);
    await document.fonts.load(FONT);
    wake();
  }
  function start() {
    seed = 1 + Math.floor(Math.random() * 2147483000);
    const first = STARTS[turn++ % STARTS.length];
    text.set(new TextEncoder().encode(first));
    read = count = 0;
    known = first.length;
    lines = [""];
    coming = [];
    for (const letter of first) put(letter);
    if (!weights) load().catch((error) => console.error("the model cannot start:", error));
  }

  // Adds a character. A word that is too long goes to the next line.
  function put(letter) {
    if (letter === "\n") {
      // One empty line is enough.
      if (lines.at(-1) || lines.at(-2)) lines.push("");
    } else {
      lines[lines.length - 1] += letter;
      const line = lines.at(-1);
      if (line.length > COLUMNS) {
        const cut = line.lastIndexOf(" ") + 1 || COLUMNS;
        lines[lines.length - 1] = line.slice(0, cut);
        lines.push(line.slice(cut));
      }
    }
    if (lines.length > ROWS) lines.shift();
  }

  function paint(chances) {
    pen.fillStyle = "#1b2342";
    pen.fillRect(0, 0, width, height);
    pen.font = FONT;
    pen.textBaseline = "alphabetic";
    lines.forEach((line, row) => {
      const last = row === lines.length - 1;
      pen.fillStyle = /^#+ /.test(line) ? "#f5e14a" : /^( |```|\|)/.test(line) ? "#9fb0f5" : "#e6ebf9";
      pen.fillText(line, LEFT, TOP + row * LINE);
      if (last) {
        pen.fillStyle = "#f5e14a";
        pen.fillRect(LEFT + pen.measureText(line).width + 2, TOP + row * LINE - 15, 9, 20);
      }
    });
    const best = [...chances.keys()].sort((a, b) => chances[b] - chances[a]).slice(0, 8);
    best.forEach((letter, row) => {
      const y = TOP + row * 40;
      pen.fillStyle = "#e6ebf9";
      pen.fillText(letter === 10 ? "↵" : letter === 32 ? "␣" : String.fromCharCode(letter), RIGHT, y + 6);
      pen.fillStyle = "#33406f";
      pen.fillRect(RIGHT + 26, y - 7, 140, 14);
      pen.fillStyle = "#f5e14a";
      pen.fillRect(RIGHT + 26, y - 7, 140 * chances[letter], 14);
    });
  }

  function compute() {
    if (read === SEEN) {
      text.copyWithin(0, known - KEPT, known);
      read = 0;
      known = KEPT;
    }
    const began = performance.now();
    seed = code().write(weights, scales, answers, carried, text, read, known, AHEAD, HEAT, seed, chances);
    taken = (performance.now() - began) / AHEAD;
    for (let i = 0; i < AHEAD; i++, read++) {
      if (read + 1 < known) continue;
      known = read + 2;
      coming.push([String.fromCharCode(text[read + 1]), chances.slice(i * LETTERS, (i + 1) * LETTERS)]);
    }
  }

  return {
    begin: start,
    again: start,
    changed() {},
    frame() {
      if (!weights) return;
      while (!coming.length) compute();
      const [letter, chances] = coming.shift();
      put(letter);
      count += 1;
      paint(chances);
      return [taken, `${count.toLocaleString("en")} written`];
    }
  };
}
