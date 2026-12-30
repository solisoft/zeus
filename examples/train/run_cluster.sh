#!/usr/bin/env bash
# Builds the server and the worker, and trains with several workers on this machine.
#
#   WORKERS=3 STEPS=400 PORT=19556 examples/train/run_cluster.sh
#
# On several machines, copy the folder OUT there. Then start `cluster_server` with
# the address of its machine on your private network, and `cluster_worker` with it.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
ZEUS="${ZEUS:-$root/target/release/zeus}"
OUT="${OUT:-$root/target/train}"
WORKERS="${WORKERS:-2}"
STEPS="${STEPS:-400}"
PORT="${PORT:-19556}"
PARAMETERS=33 # those of mlp.zs

mkdir -p "$OUT"
"$ZEUS" build "$here/cluster_worker.zs" --lib -o "$OUT/libcluster_worker.so"
flags=(-O2 -Wall -Wextra -I"$OUT" ${CFLAGS:-})
"${CC:-cc}" "${flags[@]}" "$here/cluster_server.c" -o "$OUT/cluster_server"
"${CC:-cc}" "${flags[@]}" "$here/cluster_worker.c" -L"$OUT" -lcluster_worker -Wl,-rpath,'$ORIGIN' -o "$OUT/cluster_worker"

# Whatever happens, nothing goes on after this script.
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
"$OUT/cluster_server" 127.0.0.1 "$PORT" "$WORKERS" "$PARAMETERS" "$STEPS" &
server=$!
workers=()
for _ in $(seq "$WORKERS"); do
    "$OUT/cluster_worker" 127.0.0.1 "$PORT" &
    workers+=($!)
done
for worker in "${workers[@]}"; do
    wait "$worker"
done
wait "$server"
