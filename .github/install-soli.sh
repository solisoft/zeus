#!/usr/bin/env bash
# Installs the soli that www/soli.toml pins, on a runner.
set -euo pipefail
version="$(sed -nE 's/^soli_version *= *"=([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' www/soli.toml)"
[ -n "$version" ] || { echo "www/soli.toml pins no exact version" >&2; exit 1; }
tmp="$(mktemp -d)"
url="https://github.com/solisoft/soli_lang/releases/download/v$version/soli-linux-amd64.tar.gz"
curl -fsSL "$url" -o "$tmp/soli.tar.gz"
curl -fsSL "$url.sha256" -o "$tmp/soli.sha256"
echo "$(grep -oE '^[0-9a-f]{64}' "$tmp/soli.sha256")  $tmp/soli.tar.gz" | sha256sum -c -
tar -xzf "$tmp/soli.tar.gz" -C "$tmp"
sudo install -m 0755 "$(find "$tmp" -type f -name soli -perm -u+x | head -1)" /usr/local/bin/soli
soli --version | tee /dev/stderr | grep -qx "Soli $version"
