# Design

## Context

> Updated for `pivot-to-roblox`: the runtime is now Roblox. Models become Luau box lists built into Parts (no `.wsmodel`). Sounds and images are uploaded as Roblox assets and referenced by asset id; Roblox plays and decodes them, so the Rust decoders below are no longer needed. The source formats, converters and licence checks are unchanged.

AoS uses `.kv6` voxel models (Ken Silverman's format, with built-in pivot and normals), `.wav` sounds, and `.png`/`.bmp` images. BetterSpades downloads the original assets, whose copyright is unclear. WebSpades must ship only assets it has the rights to, and should use formats that today's tools can edit.

## Goals / Non-Goals

**Goals:** editable source formats, a small and fast runtime format, converters for legacy files, and licence checks enforced by the build.
**Non-Goals:** creating the actual art and sounds, music, animation formats, fonts (later).

## Decisions

### Models: MagicaVoxel `.vox` + TOML sidecar → packed runtime format
- `.vox` is the de facto standard voxel format: MagicaVoxel, Goxel, Blockbench, Qubicle export, and many tools read it. `.kv6` has almost no modern editor support.
- `.vox` has no pivot or scale concept, so a sidecar `model.toml` holds `pivot = [x, y, z]` and `scale = 0.05` (m per voxel).
- The runtime format (`.wsmodel`, postcard-encoded) stores a pre-built greedy mesh plus per-face colours, so the client never meshes models at runtime. It's produced by `webspades-tools assets build` and never edited by hand.
- **Alternatives:** glTF (great for meshes but loses the voxel grid; still possible as an extra export later), and shipping raw `.vox` (the client would have to mesh models at load time).

### KV6 conversion
Read the header (`Kvxl`), the dimensions, the pivot (float), then the voxel list (BGRA colour, z, visible faces, normal index) and the per-column counts. Write one `.vox` model with a palette made from the distinct colours. If there are more than 255 colours, merge the closest colours and report it. Write the pivot to the sidecar. AoS's built-in normals are dropped; lighting comes from our renderer.

### Audio: Ogg Vorbis, decoded in Rust
- Opus is technically better, but there's no pure-Rust Opus decoder; the C bindings complicate the wasm build. Vorbis has mature pure-Rust decoders (`lewton`, `symphonia`), so playback is identical everywhere and doesn't depend on browser decoder differences (Safari's Ogg support has long been patchy).
- The encoder (`vorbis_rs`, C bindings) is only used by the native tools, never shipped. Default quality 0.5 (≈ 96 kbps mono).
- Each sound's `positional` flag lives in the asset manifest; the build checks mono for positional sounds.

### Images: PNG
- There are few 2D assets (UI, icons, crosshair), so a GPU texture format like KTX2/Basis isn't worth its wasm decoder size yet. Revisit if a texture-heavy feature appears.
- Converter via the `image` crate.

### Licence manifest
`assets/LICENSES.toml`, one table per asset path: `licence`, `author`, `source`, optional `notes`. The allow list lives in `assets/allowed-licences.toml`. The credits screen is generated from the manifest at build time.

## Risks / Trade-offs

- `.vox` palettes are limited to 255 colours per model → plenty for AoS-style models; the converter reports when it has to merge colours.
- Some community maps' accompanying assets have unknown licences → the converters work for users locally, but those files never enter the shipped `assets/`.

## Open Questions

- Do we want glTF export for models, for trailers or external tools?
- Font format and licence (likely an OFL-licensed TTF) — decide in the HUD change.
