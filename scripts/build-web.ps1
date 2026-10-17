# Build the browser client into dist/ (static files, host anywhere).
# Needs: rustup target wasm32-unknown-unknown, and wasm-bindgen-cli matching Cargo.lock:
#   cargo install wasm-bindgen-cli --version 0.2.129 --locked
param([string]$Profile = "release")
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")
$flag = if ($Profile -eq "debug") { @() } else { @("--release") }
cargo build -p webspades-client --lib --target wasm32-unknown-unknown @flag
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if (Test-Path dist) { Remove-Item -Recurse -Force dist }
New-Item -ItemType Directory dist | Out-Null
wasm-bindgen --target web --no-typescript --out-dir dist "target/wasm32-unknown-unknown/$Profile/webspades_client.wasm"
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Copy-Item web/* dist/
$build = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
foreach ($f in @("dist/index.html", "dist/mesh-worker.js")) {
    (Get-Content $f -Raw).Replace("__BUILD__", "$build") | Set-Content -NoNewline -Encoding utf8 $f
}
Write-Host "Built dist/"
