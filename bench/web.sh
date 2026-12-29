#!/usr/bin/env bash
# The same programs in WebAssembly, with and without overflow checks, and in
# JavaScript. Needs node.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for p in fib sieve nbody words dot ../examples/pixels; do
  n=$(basename "$p")
  ../target/release/zeus build "$p.zs" --wasm -o "$tmp/$n.js" > /dev/null
  ../target/release/zeus build "$p.zs" --wasm --wrap -o "$tmp/$n-wrap.js" > /dev/null
done
node web.mjs "$tmp" "${1:-5}"
