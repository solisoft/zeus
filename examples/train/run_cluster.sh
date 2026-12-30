#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
ZEUS="${ZEUS:-$ROOT/target/release/zeus}"
PORT="${PORT:-19555}"
STEPS="${STEPS:-400}"

# 2*8 + 8 + 8*1 + 1 = 33 trainable parameters
PARAMS=33

echo "Building Zeus worker shared library..."
"$ZEUS" build "$DIR/cluster_worker.zs" --lib -o "$DIR/libcluster_worker.so"

echo "Building C parameter server and worker..."
cc -O2 -Wall "$DIR/cluster_server.c" -o "$DIR/cluster_server"
cc -O2 -Wall "$DIR/cluster_worker.c" -I"$DIR" -L"$DIR" -lcluster_worker -lm -Wl,-rpath,'$ORIGIN' -o "$DIR/cluster_worker"

echo "Starting parameter server and 2 workers on 127.0.0.1:$PORT..."
"$DIR/cluster_server" "$PORT" 2 "$PARAMS" "$STEPS" &
SRV_PID=$!
sleep 0.2

"$DIR/cluster_worker" 127.0.0.1 "$PORT" "$STEPS" &
W0_PID=$!
"$DIR/cluster_worker" 127.0.0.1 "$PORT" "$STEPS" &
W1_PID=$!

wait "$W0_PID"
wait "$W1_PID"
wait "$SRV_PID"
