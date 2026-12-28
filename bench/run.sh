#!/usr/bin/env bash
# Best of N runs of each program: C, Zeus, and Zeus without overflow checks.
set -euo pipefail
cd "$(dirname "$0")"
runs=${1:-3}
zeus=../target/release/zeus
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
best() {
  local min=999999 t0 t1 ms
  for _ in $(seq "$runs"); do
    t0=$(date +%s%N); "$1" > "$1.out"; t1=$(date +%s%N)
    ms=$(((t1 - t0) / 1000000)); ((ms < min)) && min=$ms
  done
  echo "$min"
}
# The same numbers, however many digits each program writes.
same() { python3 -c 'import sys; a, b = ([float(x) for x in open(f).read().split()] for f in sys.argv[1:]); sys.exit(a != b)' "$1" "$2"; }
ratio() { LC_ALL=C awk -v a="$1" -v b="$2" 'BEGIN { printf "%.2f", a / b }'; }
printf '%-8s %8s %8s %6s %8s %6s\n' program 'C ms' 'Zeus ms' ratio '--wrap' ratio
for p in fib sieve nbody words dot; do
  clang -O2 "$p.c" -o "$tmp/c" -lm
  $zeus build "$p.zs" -o "$tmp/z" > /dev/null
  $zeus build "$p.zs" --wrap -o "$tmp/w" > /dev/null
  c=$(best "$tmp/c"); z=$(best "$tmp/z"); w=$(best "$tmp/w")
  same "$tmp/c.out" "$tmp/z.out" && same "$tmp/z.out" "$tmp/w.out" || { echo "  $p: the outputs differ" >&2; exit 1; }
  printf '%-8s %8d %8d %6s %8d %6s\n' "$p" "$c" "$z" "$(ratio "$z" "$c")" "$w" "$(ratio "$w" "$c")"
done
