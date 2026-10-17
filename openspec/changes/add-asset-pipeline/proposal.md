# Proposal

## Why

Players, weapons, tools, sounds and UI all need asset files. AoS uses formats that are dated (`.kv6` models, `.wav` sounds) and assets whose copyright is unclear. WebSpades should use modern, well-supported formats that can be edited with standard tools, ship only assets we have the rights to, and include converters so people can bring legacy assets they own.

## What Changes

- Voxel models are authored as MagicaVoxel `.vox` (editable in MagicaVoxel, Goxel and Blockbench), with a small TOML sidecar for pivot and scale, and converted at build time into Luau box lists that the Roblox game builds from Parts (updated for `pivot-to-roblox`).
- Sounds are kept as Ogg Vorbis sources and uploaded to Roblox as audio assets; the game uses the asset ids from the manifest.
- Images are kept as PNG sources and uploaded to Roblox as image assets.
- Converters: `kv6 → vox` (+ sidecar), `wav → ogg`, and common image formats → PNG.
- A build step validates all assets and fails on missing licence information.

## Capabilities

### New Capabilities
- `assets/models`: voxel model source format, sidecar, runtime packing, and the `.kv6` converter.
- `assets/audio`: sound file format, channel rules, and the `.wav` converter.
- `assets/images`: image format and the converter.
- `assets/licensing`: required licence and attribution for every shipped asset.

### Modified Capabilities
_None._

## Impact

- `crates/tools` gains `convert` subcommands and an `assets build` command.
- New dependencies (tools only): `dot_vox`, `vorbis_rs` (encoder), `image`. Client: `lewton` or `symphonia` (Vorbis decoding), `png`.
- New `assets/` directory with source assets and a licence manifest.
