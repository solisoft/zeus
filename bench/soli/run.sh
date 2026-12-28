#!/usr/bin/env bash
# The same work in Soli and in Zeus, best of 3. SOLI=path picks a Soli.
set -euo pipefail
cd "$(dirname "$0")"
soli=${SOLI:-soli}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
best() { sort -t: -k1,1 -k2,2n | awk -F: '!seen[$1]++'; }
"$soli" --version
for _ in 1 2 3; do for f in whole split bytes; do "$soli" "$f.sl"; done; done | best
../../target/release/zeus --version
../../target/release/zeus build same.zs -o "$tmp/same" > /dev/null
for _ in 1 2 3; do "$tmp/same"; done | best
echo "Zeus called from Soli"
mkdir "$tmp/native" && cp calls.sl "$tmp"
../../target/release/zeus build kernels.zs --lib -o "$tmp/native/libkernels.so" > /dev/null
soli=$(realpath "$(command -v "$soli")")
(cd "$tmp" && for _ in 1 2 3; do "$soli" calls.sl; done) | best
