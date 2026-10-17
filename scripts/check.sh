#!/usr/bin/env bash
# Formatting (StyLua) and type check (luau-lsp with the Roblox API definitions).
set -euo pipefail
cd "$(dirname "$0")/.."
stylua --check src tests
rojo sourcemap default.project.json --output sourcemap.json
DEFS=.tools/globalTypes.d.luau
if [ ! -f "$DEFS" ]; then
	mkdir -p .tools
	curl -sSLf -o "$DEFS" https://raw.githubusercontent.com/JohnnyMorganz/luau-lsp/main/scripts/globalTypes.None.d.luau
fi
LSP="$(command -v luau-lsp || true)"
[ -n "$LSP" ] || LSP="$HOME/tools/luau-lsp/luau-lsp"
out="$("$LSP" analyze --definitions="$DEFS" --sourcemap=sourcemap.json --base-luaurc=.luaurc src 2>&1 | grep -v '^\[INFO\]\|^\[WARN\]' || true)"
if [ -n "$out" ]; then
	echo "$out"
	exit 1
fi
echo "check passed"
