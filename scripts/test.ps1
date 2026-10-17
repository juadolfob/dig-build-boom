# Run the shared-module tests with Lune (no Roblox Studio needed).
Set-Location (Join-Path $PSScriptRoot "..")
lune run tests/run @args
