#!/usr/bin/env bash
# Best of N compilations of each program: `zeus check`, `zeus build`, and
# `clang -O2` on the same program in C.
set -euo pipefail
cd "$(dirname "$0")"
runs=${1:-15}
zeus=${ZEUS:-../target/release/zeus}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
best() {
  local min=999999999 t0 t1 us
  for _ in $(seq "$runs"); do
    # The clock of bash itself, in microseconds: starting `date` takes longer
    # than `zeus check`.
    t0=${EPOCHREALTIME/[.,]/}; "$@" > /dev/null; t1=${EPOCHREALTIME/[.,]/}
    us=$((t1 - t0)); ((us < min)) && min=$us
  done
  LC_ALL=C awk -v us="$min" 'BEGIN { printf "%.1f", us / 1000 }'
}
printf '%-8s %6s %9s %9s %9s\n' program lines 'check ms' 'build ms' 'C ms'
for p in fib sieve dot words nbody; do
  printf '%-8s %6d %9s %9s %9s\n' "$p" "$(wc -l < "$p.zs")" "$(best "$zeus" check "$p.zs")" \
    "$(best "$zeus" build "$p.zs" -o "$tmp/z")" "$(best clang -O2 "$p.c" -o "$tmp/c" -lm)"
done
