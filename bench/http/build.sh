#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work="$PWD/target/http"
mkdir -p "$work"
cp -R bench/http/blood bench/http/soli "$work/"
mkdir -p "$work/soli/native" "$work/soli/app/models" "$work/soli/app/views"
"${ZEUS:-target/release/zeus}" build bench/http/market.zs --lib -o "$work/soli/native/libmarket.so"
go build -o "$work/load" bench/http/load.go
cd "$work/blood"
blood pkg fetch
blood build --release --opt 2 -o ../market
