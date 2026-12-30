// examples/temple.zs in JavaScript, for the page to compare the two. A page has
// one core, and its graphics card asks for another language.
const FRONT = 2.5, SIDE = 5, FLOOR = 0.45, HEIGHT = 3.1;
const { abs, atan2, cos, exp, floor, max, min, pow, round, sin, sqrt } = Math;
const clamp = (x, low, high) => min(max(x, low), high);
const point = (x, y, z) => ({ x, y, z });
const along = (from, ray, t) => point(from.x + ray.x * t, from.y + ray.y * t, from.z + ray.z * t);
const dot = (a, b) => a.x * b.x + a.y * b.y + a.z * b.z;
const mix = (a, b, part) => point(a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part, a.z + (b.z - a.z) * part);
function unit(p) {
  const size = sqrt(dot(p, p));
  return point(p.x / size, p.y / size, p.z / size);
}

function box(px, py, pz, x, y, z) {
  const dx = abs(px) - x, dy = abs(py) - y, dz = abs(pz) - z;
  const ox = max(dx, 0), oy = max(dy, 0), oz = max(dz, 0);
  return sqrt(ox * ox + oy * oy + oz * oz) + min(max(dx, dy, dz), 0);
}

function column(x, y, z) {
  const around = sqrt(x * x + z * z), up = clamp(y / HEIGHT, 0, 1);
  let far = around - (0.33 - 0.07 * up + 0.02 * up * (1 - up));
  if (far < 0.08 && y < HEIGHT - 0.3) {
    const turn = atan2(z, x) * 20 / 6.2831853, part = abs(turn - floor(turn) - 0.5);
    far += 0.03 * (1 - part * part * 4);
  }
  const shaft = max(far * 0.8, abs(y - HEIGHT / 2) - HEIGHT / 2);
  const cushion = max(around - 0.3 - (y - HEIGHT + 0.28) * 0.55, abs(y - HEIGHT + 0.19) - 0.09) * 0.8;
  return min(shaft, cushion, box(x, y - HEIGHT + 0.05, z, 0.39, 0.05, 0.39));
}

function far(px, py, pz) {
  const ax = abs(px), az = abs(pz), y = py - FLOOR;
  let d = box(px, py - 0.075, pz, 3.5, 0.075, 6);
  d = min(d, box(px, py - 0.225, pz, 3.25, 0.075, 5.75));
  d = min(d, box(px, py - 0.375, pz, 3, 0.075, 5.5));
  const room = box(px, y - HEIGHT / 2, pz, 1.55, HEIGHT / 2, 3.7);
  d = min(d, max(room, -box(px, y - 1.1, az - 3.7, 0.5, 1.1, 0.5)));
  const z = pz - clamp(round(pz), -SIDE, SIDE);
  const x = px - clamp(round(px - 0.5) + 0.5, -FRONT, FRONT);
  d = min(d, column(ax - FRONT, y, z), column(x, y, az - SIDE));
  const up = y - HEIGHT;
  d = min(d, box(px, up - 0.2, pz, 2.86, 0.2, 5.36), box(px, up - 0.6, pz, 2.82, 0.2, 5.32));
  if (ax < 2.9) d = min(d, box(px - round(px * 2) / 2, up - 0.6, az - 5.32, 0.13, 0.17, 0.05));
  if (az < 5.4) d = min(d, box(ax - 2.82, up - 0.6, pz - round(pz * 2) / 2, 0.05, 0.17, 0.13));
  d = min(d, box(px, up - 0.86, pz, 3.1, 0.06, 5.6));
  const slope = (up - 0.92) * 0.94 + ax * 0.34 - 1.05;
  const roof = max(slope, 0.92 - up, az - 5.6), hollow = max(slope + 0.16, 1.02 - up, 5.42 - az);
  return min(d, max(roof, -hollow));
}
const farAlong = (from, ray, t) => far(from.x + ray.x * t, from.y + ray.y * t, from.z + ray.z * t);

function between(w, from, ray, low, high) {
  const by = 1 / (abs(ray) < 0.00001 ? 0.00001 : ray), a = (low - from) * by, b = (high - from) * by;
  w.from = max(w.from, min(a, b));
  w.to = min(w.to, max(a, b));
}
function wayOf(from, ray) {
  const w = { from: 0, to: 60 };
  between(w, from.x, ray.x, -3.52, 3.52);
  between(w, from.y, ray.y, 0, 5.65);
  between(w, from.z, ray.z, -6.02, 6.02);
  return w;
}

function touches(from, ray) {
  const w = wayOf(from, ray);
  for (let t = w.from, step = 0; t < w.to && step < 90; step++) {
    const d = farAlong(from, ray, t);
    if (d < 0.0004 * t) return t;
    t += d * 0.9;
  }
  return -1;
}

function sunlight(from, sun) {
  const w = wayOf(from, sun);
  let seen = 1;
  for (let t = max(w.from, 0.03), step = 0; t < w.to && step < 48; step++) {
    const d = farAlong(from, sun, t);
    if (d < 0.0008) return 0;
    seen = min(seen, d * 26 / t);
    t += clamp(d, 0.02, 0.6);
  }
  return seen * seen * (3 - 2 * seen);
}

function outOf({ x, y, z }) {
  const e = 0.0012;
  const a = far(x + e, y - e, z - e), b = far(x - e, y - e, z + e);
  const c = far(x - e, y + e, z - e), d = far(x + e, y + e, z + e);
  return unit(point(a - b - c + d, c - a - b + d, b - a - c + d));
}

function openAt(p, out) {
  let hidden = 0, part = 1;
  for (let i = 1; i <= 4; i++) {
    hidden += (i * 0.11 - max(farAlong(p, out, i * 0.11), 0)) * part;
    part *= 0.7;
  }
  return clamp(1 - hidden * 1.5, 0, 1);
}

function skyAt(ray, sun, low) {
  const line = mix(point(0.70, 0.80, 0.90), point(0.98, 0.60, 0.34), low);
  const top = mix(point(0.13, 0.31, 0.64), point(0.15, 0.18, 0.42), low);
  let colour = mix(line, top, clamp(sqrt(max(ray.y, 0) * 1.5), 0, 1));
  const near = max(dot(ray, sun), 0);
  const glow = pow(near, 6) * 0.2 + pow(near, 60) * 0.35 + pow(near, 2200) * 10;
  colour = point(colour.x + glow, colour.y + glow * (0.86 - 0.3 * low), colour.z + glow * (0.6 - 0.4 * low));
  if (ray.y > 0.12) return colour;
  const turn = atan2(ray.x, ray.z);
  for (let i = 0; i < 2; i++) {
    const far = 1 - i;
    const top = 0.022 + far * 0.03 + sin(turn * (3 + i) + i * 2) * 0.017 + sin(turn * 11 + i * 4) * 0.006;
    if (ray.y < top + sin(turn * 37 + i) * 0.0022) {
      colour = mix(mix(point(0.20, 0.27, 0.36), point(0.30, 0.20, 0.27), low), line, 0.28 + far * 0.24);
    }
  }
  return colour;
}

function ground({ x, z }) {
  const a = sin(x * 0.9 + sin(z * 0.7) * 1.7) * sin(z * 1.1 + sin(x * 0.8) * 1.5);
  const b = sin(x * 7.3 + sin(z * 5.1) * 2) * sin(z * 6.7 + sin(x * 8.3) * 2);
  return mix(point(0.30, 0.24, 0.15), point(0.25, 0.25, 0.13), clamp(0.5 + a * 0.4 + b * 0.25, 0, 1));
}

function marble({ x, y, z }) {
  const vein = abs(sin(x * 5.1 + y * 2.7 + sin(y * 3.7 + z * 2.3 + sin(x * 9)) * 2.2));
  return mix(point(0.70, 0.65, 0.60), point(0.83, 0.78, 0.70), clamp(vein * 4, 0, 1));
}

function seenBy(eye, ray, sun, low) {
  const sky = skyAt(ray, sun, low);
  let t = touches(eye, ray);
  const stone = t > 0;
  if (!stone && ray.y < -0.0001) t = -eye.y / ray.y;
  if (t <= 0) return sky;
  let p = along(eye, ray, t);
  const out = stone ? outOf(p) : point(0, 1, 0), own = stone ? marble(p) : ground(p);
  p = along(p, out, 0.004);
  let direct = max(dot(out, sun), 0);
  if (direct > 0) direct *= sunlight(p, sun);
  const open = openAt(p, out);
  const above = (0.55 + 0.45 * out.y) * open * 0.5;
  const below = (0.5 - 0.5 * out.y) * open * (0.1 + sun.y) * 0.4;
  const warm = mix(point(2.05, 1.85, 1.56), point(2.5, 1.25, 0.55), low);
  const lit = point(
    own.x * (warm.x * direct + 0.62 * above + 0.9 * below),
    own.y * (warm.y * direct + 0.74 * above + 0.72 * below),
    own.z * (warm.z * direct + above + 0.46 * below)
  );
  return mix(lit, sky, 1 - exp(-max(t - 13, 0) * 0.022));
}

function byte(x) {
  x = x * (x * 2.51 + 0.03) / (x * (x * 2.43 + 0.59) + 0.14);
  return round(pow(clamp(x, 0, 1), 1 / 2.2) * 255);
}
const apart = (a, b) =>
  max(abs((a >> 16) - (b >> 16)), abs((a >> 8 & 255) - (b >> 8 & 255)), abs((a & 255) - (b & 255)));

function looks(eye, column, row) {
  const x = (column * 2 - eye.width) / eye.height, y = 1 - row * 2 / eye.height;
  const middle = point(eye.ahead.x * 1.9, eye.ahead.y * 1.9, eye.ahead.z * 1.9);
  return unit(along(along(middle, eye.right, x), eye.up, y));
}

export function draw(pixels, width, angle, sunX, sunY, sunZ) {
  const height = pixels.length / 4 / width;
  const sun = unit(point(sunX, max(sunY, 0.02), sunZ)), low = clamp(1 - sun.y * 2.4, 0, 1);
  const at = point(sin(angle) * 12.6, 1.05, cos(angle) * 12.6);
  const ahead = unit(point(-at.x, 2.85 - at.y, -at.z)), right = unit(point(-ahead.z, 0, ahead.x));
  const up = point(-right.z * ahead.y, right.z * ahead.x - right.x * ahead.z, right.x * ahead.y);
  const eye = { ahead, right, up, width, height };

  const first = new Int32Array(width * height);
  for (let row = 0; row < height; row++) {
    for (let column = 0; column < width; column++) {
      const c = seenBy(at, looks(eye, column + 0.5, row + 0.5), sun, low);
      first[row * width + column] = byte(c.x) << 16 | byte(c.y) << 8 | byte(c.z);
    }
  }
  for (let row = 0; row < height; row++) {
    for (let column = 0; column < width; column++) {
      const i = row * width + column, here = first[i];
      let red = here >> 16, green = here >> 8 & 255, blue = here & 255;
      const other = max(
        apart(here, first[row * width + max(column - 1, 0)]),
        apart(here, first[row * width + min(column + 1, width - 1)]),
        apart(here, first[max(row - 1, 0) * width + column]),
        apart(here, first[min(row + 1, height - 1) * width + column])
      );
      if (other > 20) {
        for (let k = 0; k < 3; k++) {
          const c = seenBy(at, looks(eye, column + 0.17 + k * 0.33, row + 0.17 + (k * 2 + 1) % 3 * 0.33), sun, low);
          red += byte(c.x);
          green += byte(c.y);
          blue += byte(c.z);
        }
        red = (red + 2) >> 2;
        green = (green + 2) >> 2;
        blue = (blue + 2) >> 2;
      }
      pixels[i * 4] = red;
      pixels[i * 4 + 1] = green;
      pixels[i * 4 + 2] = blue;
      pixels[i * 4 + 3] = 255;
    }
  }
}
