function dot(a, b) {
  let total = 0;
  for (let i = 0; i < a.length; i++) total += a[i] * b[i];
  return total;
}
export function run() {
  const n = 4096, a = new Float64Array(n), b = new Float64Array(n);
  for (let i = 0; i < n; i++) (a[i] = i % 7), (b[i] = i % 11);
  let sum = 0;
  for (let r = 0; r < 100000; r++) (a[r % n] = r % 5), (sum += dot(a, b));
  return sum;
}
