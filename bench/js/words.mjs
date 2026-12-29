function number(s) {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 48 || c > 57) return 0;
    n = n * 10 + c - 48;
  }
  return n;
}
export function run() {
  let total = 0;
  for (let i = 0; i < 3000000; i++) {
    for (const w of `id ${i} qty ${i % 97} ok`.split(" ")) total += number(w);
  }
  return total;
}
