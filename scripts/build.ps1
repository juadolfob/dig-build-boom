# Build the Roblox place file: build/webspades.rbxl (open it in Roblox Studio).
Set-Location (Join-Path $PSScriptRoot "..")
New-Item -ItemType Directory -Force build | Out-Null
rojo build default.project.json --output build/webspades.rbxl
if ($?) { Write-Output "built build/webspades.rbxl" }
