#!/usr/bin/env bash
# Run the shared-module tests with Lune (no Roblox Studio needed). Optional name filter.
set -euo pipefail
cd "$(dirname "$0")/.."
lune run tests/run "$@"
