// examples/writer/scribe.zs in JavaScript, for the page to compare the two.
const WIDTH = 192, HEADS = 6, PART = WIDTH / HEADS, INNER = WIDTH * 4;
const LAYERS = 4, SEEN = 256, LETTERS = 128;
const FIRST = (LETTERS + SEEN) * WIDTH;
const LAYER = (WIDTH * 4 + INNER * 2) * WIDTH;
const FIRST_ROW = LETTERS + SEEN;
const LAYER_ROWS = WIDTH * 5 + INNER;

function through(x, weights, from, scales, row, m) {
  const out = new Float32Array(m);
  for (let r = 0; r < x.length; r += 4) {
    const x0 = x[r] * scales[row + r];
    const x1 = x[r + 1] * scales[row + r + 1];
    const x2 = x[r + 2] * scales[row + r + 2];
    const x3 = x[r + 3] * scales[row + r + 3];
    const a = from + r * m, b = a + m, c = b + m, d = c + m;
    for (let j = 0; j < m; j++) {
      out[j] += weights[a + j] * x0 + weights[b + j] * x1 + weights[c + j] * x2 + weights[d + j] * x3;
    }
  }
  return out;
}

function level(x) {
  let sum = 0;
  for (let j = 0; j < WIDTH; j++) sum += x[j] * x[j];
  const by = 1 / Math.sqrt(sum / WIDTH + 0.00001);
  return x.map((v) => v * by);
}

function chancesOf(row, count) {
  let best = -Infinity, sum = 0;
  for (let i = 0; i < count; i++) if (row[i] > best) best = row[i];
  for (let i = 0; i < count; i++) {
    row[i] = Math.exp(row[i] - best);
    sum += row[i];
  }
  for (let i = 0; i < count; i++) row[i] /= sum;
}

function read(weights, scales, answers, carried, letter, t) {
  const x = new Float32Array(WIDTH), row = new Float32Array(SEEN);
  const place = LETTERS + t;
  for (let j = 0; j < WIDTH; j++) {
    x[j] = weights[letter * WIDTH + j] * scales[letter] + weights[place * WIDTH + j] * scales[place];
  }
  const add = (from) => { for (let j = 0; j < WIDTH; j++) x[j] += from[j]; };
  for (let l = 0; l < LAYERS; l++) {
    const table = FIRST + l * LAYER, scale = FIRST_ROW + l * LAYER_ROWS, square = WIDTH * WIDTH;
    const before = level(x);
    const asked = through(before, weights, table, scales, scale, WIDTH);
    const answer = through(before, weights, table + square, scales, scale + WIDTH, WIDTH);
    const carry = through(before, weights, table + square * 2, scales, scale + WIDTH * 2, WIDTH);
    const first = l * WIDTH * SEEN;
    for (let j = 0; j < WIDTH; j++) {
      answers[first + j * SEEN + t] = answer[j];
      carried[first + t * WIDTH + j] = carry[j];
    }
    const looked = new Float32Array(WIDTH);
    for (let h = 0; h < HEADS; h++) {
      row.fill(0);
      for (let r = 0; r < PART; r++) {
        const by = asked[h * PART + r] / Math.sqrt(PART), at = first + (h * PART + r) * SEEN;
        for (let u = 0; u <= t; u++) row[u] += answers[at + u] * by;
      }
      chancesOf(row, t + 1);
      for (let u = 0; u <= t; u++) {
        const at = first + u * WIDTH + h * PART, by = row[u];
        for (let r = 0; r < PART; r++) looked[h * PART + r] += carried[at + r] * by;
      }
    }
    add(through(looked, weights, table + square * 3, scales, scale + WIDTH * 3, WIDTH));
    const inner = through(level(x), weights, table + square * 4, scales, scale + WIDTH * 4, INNER);
    for (let i = 0; i < INNER; i++) {
      const up = inner[i] > 0 ? inner[i] : 0;
      inner[i] = up * up;
    }
    add(through(inner, weights, table + square * 4 + WIDTH * INNER, scales, scale + WIDTH * 5, WIDTH));
  }
  return through(level(x), weights, FIRST + LAYERS * LAYER, scales, FIRST_ROW + LAYERS * LAYER_ROWS, LETTERS);
}

export function write(weights, scales, answers, carried, text, from, known, count, heat, seed, chances) {
  for (let t = from; t < from + count; t++) {
    const found = read(weights, scales, answers, carried, text[t], t);
    if (t + 1 < known) continue;
    const row = found.map((s) => s / heat);
    chancesOf(row, LETTERS);
    chances.set(row, (t - from) * LETTERS);
    seed = (seed * 48271) % 2147483647;
    let left = seed / 2147483647, letter = 0;
    while (letter < LETTERS - 1 && left >= row[letter]) left -= row[letter++];
    text[t + 1] = letter;
  }
  return seed;
}
