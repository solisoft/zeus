// examples/network.zs in JavaScript, for the page to compare the two.
const INPUTS = 64, HIDDEN = 64, COLORS = 3, PIXELS = 256;
const SECOND = (INPUTS + 1) * HIDDEN;
const THIRD = SECOND + (HIDDEN + 1) * HIDDEN;
const WEIGHTS = THIRD + (HIDDEN + 1) * COLORS;

export function places(width, height) {
  let seed = 7;
  const along = [], down = [];
  for (let k = 0; k < INPUTS / 2; k++) {
    seed = next(seed);
    const a = chance(seed);
    seed = next(seed);
    const b = chance(seed);
    const turns = 1 + (22 * k) / (INPUTS / 2);
    along.push(a * turns * 3.14159265);
    down.push(b * turns * 3.14159265);
  }
  const waves = new Float32Array(width * height * INPUTS);
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const at = (y * width + x) * INPUTS;
      for (let k = 0; k < INPUTS / 2; k++) {
        const angle = (along[k] * x) / width + (down[k] * y) / width;
        waves[at + k * 2] = Math.sin(angle);
        waves[at + k * 2 + 1] = Math.cos(angle);
      }
    }
  }
  return waves;
}

export function fresh(seed) {
  const net = new Float32Array(WEIGHTS);
  for (let i = 0; i < WEIGHTS; i++) {
    seed = next(seed);
    net[i] = chance(seed) * 0.17;
  }
  return net;
}

export function learn(net, slope, spread, waves, picture, done, count) {
  const input = new Float32Array(PIXELS * INPUTS);
  const first = new Float32Array(PIXELS * HIDDEN);
  const second = new Float32Array(PIXELS * HIDDEN);
  const colors = new Float32Array(PIXELS * COLORS);
  const back = new Float32Array(PIXELS * HIDDEN);
  const backAgain = new Float32Array(PIXELS * HIDDEN);
  const turned = new Float32Array(HIDDEN * HIDDEN);
  const change = new Float32Array(WEIGHTS);
  const chosen = new Int32Array(PIXELS);
  let error = 0;
  let seed = ((done * 7919) % 2147483647) + 1;
  for (let step = done; step < done + count; step++) {
    for (let b = 0; b < PIXELS; b++) {
      seed = next(seed);
      chosen[b] = seed % (picture.length / 4);
      copy(waves, chosen[b] * INPUTS, input, b * INPUTS, INPUTS);
    }
    layer(net, 0, input, first, INPUTS, HIDDEN, PIXELS);
    bend(first);
    layer(net, SECOND, first, second, HIDDEN, HIDDEN, PIXELS);
    bend(second);
    layer(net, THIRD, second, colors, HIDDEN, COLORS, PIXELS);
    error = 0;
    for (let b = 0; b < PIXELS; b++) {
      for (let c = 0; c < COLORS; c++) {
        const wrong = colors[b * COLORS + c] - picture[chosen[b] * 4 + c] / 255;
        error += wrong * wrong;
        colors[b * COLORS + c] = (wrong * 2) / 256;
      }
    }
    change.fill(0);
    blame(change, THIRD, second, colors, HIDDEN, COLORS);
    through(net, THIRD, turned, colors, back, HIDDEN, COLORS, second);
    blame(change, SECOND, first, back, HIDDEN, HIDDEN);
    through(net, SECOND, turned, back, backAgain, HIDDEN, HIDDEN, first);
    blame(change, 0, input, backAgain, INPUTS, HIDDEN);
    move(net, slope, spread, change, step + 1);
  }
  return error / (PIXELS * COLORS);
}

export function paint(net, waves, pixels, from, count) {
  const input = waves.subarray(from * INPUTS, (from + count) * INPUTS);
  const first = new Float32Array(count * HIDDEN);
  const second = new Float32Array(count * HIDDEN);
  const colors = new Float32Array(count * COLORS);
  layer(net, 0, input, first, INPUTS, HIDDEN, count);
  bend(first);
  layer(net, SECOND, first, second, HIDDEN, HIDDEN, count);
  bend(second);
  layer(net, THIRD, second, colors, HIDDEN, COLORS, count);
  for (let i = 0; i < count; i++) {
    // The pixels are a Uint8ClampedArray, which keeps them from 0 to 255.
    for (let c = 0; c < COLORS; c++) pixels[(from + i) * 4 + c] = Math.trunc(colors[i * COLORS + c] * 255);
    pixels[(from + i) * 4 + 3] = 255;
  }
}

function layer(net, from, input, output, inputs, outputs, count) {
  for (let b = 0; b < count; b++) {
    const row = b * outputs;
    copy(net, from + inputs * outputs, output, row, outputs);
    for (let i = 0; i < inputs; i++) {
      const value = input[b * inputs + i];
      const weights = from + i * outputs;
      for (let o = 0; o < outputs; o++) output[row + o] += value * net[weights + o];
    }
  }
}

function bend(values) {
  for (let i = 0; i < values.length; i++) if (values[i] < 0) values[i] = 0;
}

function blame(change, from, input, blame, inputs, outputs) {
  const biases = from + inputs * outputs;
  for (let b = 0; b < PIXELS; b++) {
    const row = b * outputs;
    for (let i = 0; i < inputs; i++) {
      const value = input[b * inputs + i];
      const weights = from + i * outputs;
      for (let o = 0; o < outputs; o++) change[weights + o] += value * blame[row + o];
    }
    for (let o = 0; o < outputs; o++) change[biases + o] += blame[row + o];
  }
}

function through(net, from, turned, blame, back, inputs, outputs, input) {
  for (let i = 0; i < inputs; i++) {
    for (let o = 0; o < outputs; o++) turned[o * inputs + i] = net[from + i * outputs + o];
  }
  for (let b = 0; b < PIXELS; b++) {
    const row = b * inputs;
    for (let i = 0; i < inputs; i++) back[row + i] = 0;
    for (let o = 0; o < outputs; o++) {
      const value = blame[b * outputs + o];
      const weights = o * inputs;
      for (let i = 0; i < inputs; i++) back[row + i] += value * turned[weights + i];
    }
    for (let i = 0; i < inputs; i++) if (input[row + i] <= 0) back[row + i] = 0;
  }
}

function move(net, slope, spread, change, step) {
  const rate = 0.006 / (1 + step / 700);
  const a = 1 / (1 - 0.9 ** step), b = 1 / (1 - 0.999 ** step);
  for (let i = 0; i < net.length; i++) {
    slope[i] = slope[i] * 0.9 + change[i] * 0.1;
    spread[i] = spread[i] * 0.999 + change[i] * change[i] * 0.001;
    net[i] -= (rate * slope[i] * a) / (Math.sqrt(spread[i] * b) + 0.0000001);
  }
}

function copy(from, start, to, at, count) {
  for (let i = 0; i < count; i++) to[at + i] = from[start + i];
}

const next = (seed) => (seed * 16807) % 2147483647;
const chance = (seed) => seed / 1073741823.5 - 1;
