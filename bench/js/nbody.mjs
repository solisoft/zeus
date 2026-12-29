const MASS = 4 * Math.PI * Math.PI, DAYS = 365.24;
const PLANETS = [
  [4.8414314424647209, -1.16032004402742839, -0.103622044471123109, 0.00166007664274403694, 0.00769901118419740425, -0.0000690460016972063023, 0.000954791938424326609],
  [8.34336671824457987, 4.12479856412430479, -0.403523417114321381, -0.00276742510726411831, 0.00499852801234917238, 0.0000230417297573763929, 0.000285885980666130812],
  [12.894369562139131, -15.1111514016986312, -0.223307578892655734, 0.00296460137564761618, 0.0023784717395948095, -0.0000296589568540237556, 0.0000436624404335156298],
  [15.3796971148509165, -25.9193146099879641, 0.179258772950371181, 0.00268067772490389322, 0.00162824170038242295, -0.000095159225451971587, 0.0000515138902046611451],
];
function advance(bs, dt) {
  for (let i = 0; i < bs.length; i++) {
    const a = bs[i];
    for (let j = i + 1; j < bs.length; j++) {
      const b = bs[j], dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
      const d2 = dx * dx + dy * dy + dz * dz, mag = dt / (d2 * Math.sqrt(d2));
      const mi = a.mass * mag, mj = b.mass * mag;
      a.vx -= dx * mj; a.vy -= dy * mj; a.vz -= dz * mj;
      b.vx += dx * mi; b.vy += dy * mi; b.vz += dz * mi;
    }
  }
  for (const b of bs) (b.x += dt * b.vx), (b.y += dt * b.vy), (b.z += dt * b.vz);
}
function energy(bs) {
  let e = 0;
  bs.forEach((b, i) => {
    e += 0.5 * b.mass * (b.vx * b.vx + b.vy * b.vy + b.vz * b.vz);
    for (const o of bs.slice(i + 1)) e -= (b.mass * o.mass) / Math.sqrt((b.x - o.x) ** 2 + (b.y - o.y) ** 2 + (b.z - o.z) ** 2);
  });
  return e;
}
export function run() {
  const bs = [{ x: 0, y: 0, z: 0, vx: 0, vy: 0, vz: 0, mass: MASS }];
  for (const [x, y, z, vx, vy, vz, m] of PLANETS) bs.push({ x, y, z, vx: vx * DAYS, vy: vy * DAYS, vz: vz * DAYS, mass: m * MASS });
  for (const k of ["vx", "vy", "vz"]) bs[0][k] = -bs.reduce((p, b) => p + b[k] * b.mass, 0) / MASS;
  const first = energy(bs);
  for (let i = 0; i < 6000000; i++) advance(bs, 0.01);
  return `${first}\n${energy(bs)}`;
}
