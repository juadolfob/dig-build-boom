# Serve dist/ on http://localhost:8080 (any static file server works; this uses Python).
$ErrorActionPreference = "Stop"
Set-Location (Join-Path $PSScriptRoot "..")
if (-not (Test-Path dist/index.html)) { & ./scripts/build-web.ps1 }
$port = if ($env:PORT) { $env:PORT } else { 8080 }
Write-Host "Open http://localhost:$port/?server=ws://localhost:32887"
python scripts/serve.py $port
