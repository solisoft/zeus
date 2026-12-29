#!/usr/bin/env bash
# Best of N compilations of each program: `zeus check`, `zeus build`, the same
# build again, and `clang -O2` on the same program in C.
set -euo pipefail
cd "$(dirname "$0")"
runs=${1:-15}
zeus=${ZEUS:-../target/release/zeus}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export XDG_CACHE_HOME=$tmp/cache
echo 'print(1)' > "$tmp/one.zs"
"$zeus" build "$tmp/one.zs" -o "$tmp/one"
cp -r "$tmp/cache" "$tmp/runtime"
# The cache with the runtime, and without the program.
forget() { rm -rf "$tmp/cache"; cp -r "$tmp/runtime" "$tmp/cache"; }
keep() { :; }
best() {
  local before=$1
  shift
  local min=999999999 t0 t1 us
  for _ in $(seq "$runs"); do
    "$before"
    # The clock of bash itself, in microseconds: starting `date` takes longer
    # than `zeus check`.
    t0=${EPOCHREALTIME/[.,]/}; "$@" > /dev/null; t1=${EPOCHREALTIME/[.,]/}
    us=$((t1 - t0)); ((us < min)) && min=$us
  done
  LC_ALL=C awk -v us="$min" 'BEGIN { printf "%.1f", us / 1000 }'
}
printf '%-8s %6s %9s %9s %9s %9s\n' program lines 'check ms' 'build ms' 'again ms' 'C ms'
for p in fib sieve dot words nbody; do
  printf '%-8s %6d %9s %9s %9s %9s\n' "$p" "$(wc -l < "$p.zs")" "$(best keep "$zeus" check "$p.zs")" \
    "$(best forget "$zeus" build "$p.zs" -o "$tmp/z")" "$(best keep "$zeus" build "$p.zs" -o "$tmp/z")" \
    "$(best keep clang -O2 "$p.c" -o "$tmp/c" -lm)"
done
