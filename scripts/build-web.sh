#!/usr/bin/env bash
# Build the browser client into dist/ (static files, host anywhere).
# Needs: rustup target wasm32-unknown-unknown, and wasm-bindgen-cli matching Cargo.lock:
#   cargo install wasm-bindgen-cli --version 0.2.129 --locked
set -euo pipefail
cd "$(dirname "$0")/.."
profile="${1:-release}"
flag="--release"; [ "$profile" = "debug" ] && flag=""
cargo build -p webspades-client --lib --target wasm32-unknown-unknown $flag
rm -rf dist && mkdir -p dist
wasm-bindgen --target web --no-typescript --out-dir dist \
  "target/wasm32-unknown-unknown/$profile/webspades_client.wasm"
cp web/* dist/
build="$(date +%s)"
sed -i "s/__BUILD__/$build/g" dist/index.html dist/mesh-worker.js
echo "Built dist/ ($(du -sh dist | cut -f1))"
