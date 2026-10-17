# Proposal

## Why

WebSpades has no defined behaviour yet. Before writing code we need one agreed baseline for the world scale (0.5 m blocks) and water, the map file format, how players move, how client and server talk, and how the client runs and is controlled. Everything else (weapons, tools, game modes) depends on these. Decisions are recorded in `docs/decisions.md`. The comparison with AoS behind them is in `docs/reference/betterspades-vs-webspades.md`.

## What Changes

- Define the voxel world: 0.5 m blocks, 512 m × 512 m footprint with height per map, chunks, and air / solid / static water blocks.
- Define `.wsmap`, our own versioned map format with a content hash.
- Define importing AoS `.vxl` maps (and piqueserver `.txt` metadata) into `.wsmap` at 2×2×2 resolution, turning the AoS water layer into real water 3 m deep.
- Define player movement with AoS 0.75 values in meters: momentum and friction, sprint/sneak/crouch, jumping, 0.5 m and 1 m step-up, crouch-jump, landing, fall damage amount, swimming.
- Define the network protocol: WebSocket plus WebTransport for servers without a domain, versioned messages, handshake, updating the client when versions differ.
- Define synchronisation: the server decides, the client predicts and corrects, maps are cached by hash and streamed nearest-first, and block changes are broadcast; default 32 players, budget for 64.
- Define the client: browser (WASM) and native builds, performance targets, input (Ctrl+W protection, rebinding, settings), and the basic world look (128 m view, AoS fog, transparent water).
- Deliberately **not** compatible with AoS 0.75/0.76 servers or clients.

## Capabilities

### New Capabilities
- `world/voxel-grid`: block size, world dimensions, chunk layout, block contents including water, edit rules.
- `world/map-format`: the `.wsmap` file, its metadata, versioning, content hash and integrity check.
- `world/map-import`: converting AoS `.vxl` (+ `.txt` metadata) into `.wsmap`.
- `player/movement`: collision box, eye height, acceleration and friction, speed factors, gravity, jumping, step-up, crouching, landing, fall damage amount, swimming.
- `net/protocol`: transports, framing, versioning and updates, handshake, names, capacity, keep-alive.
- `net/sync`: server authority, prediction and correction, remote players, capacity budget, map cache, streaming, block change broadcast.
- `client/platform`: browser and native targets, hosting, join links, performance targets.
- `client/input`: default keys, mouse capture, browser shortcut protection, rebinding, settings storage and import.
- `client/rendering`: view distance, fog, water transparency, underwater view.

### Modified Capabilities
_None (first change)._

## Impact

- New Cargo workspace with `crates/sim`, `crates/proto`, `crates/client`, `crates/server`, `crates/tools`.
- Expected dependencies: `wgpu`, `winit`, `tokio`, a WebSocket library, a WebTransport library (`wtransport`), `serde` + `postcard`, `zstd` (native) / `ruzstd` (wasm), `blake3`, `toml`, `libm`.
- No existing code or users are affected.
- Not in this change: weapons and hit detection, tools and building, falling blocks, game modes and respawn, audio, server list, plugins, accounts, moderation, asset formats (separate change `add-asset-pipeline`).
