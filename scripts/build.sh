#!/usr/bin/env bash
# Build the Roblox place file: build/webspades.rbxl (open it in Roblox Studio).
# For live sync into an open Studio session instead: `rojo serve` and the Rojo plugin.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rojo build default.project.json --output build/webspades.rbxl
echo "built build/webspades.rbxl"
