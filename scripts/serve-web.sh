#!/usr/bin/env bash
# Serve dist/ on http://localhost:8080 (any static file server works; this uses Python).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f dist/index.html ] || ./scripts/build-web.sh
echo "Open http://localhost:8080/?server=ws://localhost:32887"
exec python scripts/serve.py "${PORT:-8080}"
