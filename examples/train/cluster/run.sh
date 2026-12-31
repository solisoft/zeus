#!/usr/bin/env bash
# Builds the program that each machine runs, and trains with several of them on this
# one. What follows goes to each: see worker.c.
#
#   MACHINES=3 STEPS=300 examples/train/cluster/run.sh --start "Zeus "
#
# For several machines, copy the folder OUT to each, with the same text, and start
# `worker` there.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
ZEUS="${ZEUS:-$root/target/release/zeus}"
OUT="${OUT:-$root/target/train}"
MACHINES="${MACHINES:-3}"
STEPS="${STEPS:-300}"
TEXT="${TEXT:-$root/README.md}"
PORT="${PORT:-19610}" # and those after it

mkdir -p "$OUT"
"$ZEUS" build "$here/model.zs" --lib -o "$OUT/libmodel.so"
"${CC:-cc}" -O2 -Wall -Wextra ${CFLAGS:-} -I"$OUT" "$here/worker.c" "$here/ring.c" -L"$OUT" -lmodel -lm \
    -Wl,-rpath,'$ORIGIN' -o "$OUT/worker"

addresses=""
for ((i = 0; i < MACHINES; i++)); do
    addresses+="${addresses:+,}127.0.0.1:$((PORT + i))"
done

# Whatever happens, nothing goes on after this script.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
machines=()
for ((i = 0; i < MACHINES; i++)); do
    "$OUT/worker" "$addresses" "$i" "$TEXT" "$STEPS" "$@" &
    machines+=($!)
done
for one in "${machines[@]}"; do
    wait "$one"
done
