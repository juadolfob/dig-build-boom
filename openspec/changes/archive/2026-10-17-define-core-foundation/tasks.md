## 1. Workspace setup

- [x] 1.1 Create the Cargo workspace with `crates/{sim,proto,client,server,tools}`, shared lints and a `rust-toolchain.toml`
- [x] 1.2 Add the `wasm32-unknown-unknown` target and confirm `sim` and `proto` build for it
- [x] 1.3 Add CI (fmt, clippy, tests on native, `sim` tests on wasm via `wasm-bindgen-test`)

## 2. Voxel world (`sim`)

- [x] 2.1 Define `BLOCK_SIZE`, block/chunk coordinate types and conversions (tests for the block → chunk mapping)
- [x] 2.2 Implement block contents (air / solid + RGB / water) and chunks with `Uniform` and `Dense` variants (2-bit kinds + surface colours)
- [x] 2.3 Implement the world: dimension validation, default 1024 × 1024 × 128, water level, out-of-bounds rules
- [x] 2.4 Implement block edits: bounds check, indestructible floor (z = 0, 1), placing into water, water fill on removal, changed-chunk tracking
- [x] 2.5 Implement the depth-based dirt colour for exposed buried blocks
- [x] 2.6 Write tests covering every `world/voxel-grid` scenario

## 3. Map format (`sim` + `tools`)

- [x] 3.1 Implement the `.wsmap` header (magic, version, postcard metadata) and chunk table
- [x] 3.2 Implement per-chunk zstd (`ruzstd` on every target, see design.md) and confirm wasm decoding works
- [x] 3.3 Implement the canonical BLAKE3 content hash and the integrity check on load
- [x] 3.4 Implement version checks (reject newer versions) and a migration hook for older ones
- [x] 3.5 Write tests covering every `world/map-format` scenario

## 4. Map import (`tools`)

- [x] 4.1 Implement a `.vxl` reader for 512 × 512 × 64 maps with errors for wrong size and truncated columns
- [x] 4.2 Implement 2×2×2 upscaling, Z flip, floor + added water + AoS water layer → water, height rounded up to a multiple of 32
- [x] 4.3 Add the `--water-depth <m>` option (default 3.0, minimum 1.0)
- [x] 4.4 Give hidden voxels the dirt colour
- [x] 4.5 Implement the safe piqueserver `.txt` parser (name/author/description; report skipped content)
- [x] 4.6 Add `webspades-tools import <in.vxl> [-o out.wsmap]` and `webspades-tools info <map.wsmap>`
- [x] 4.7 Convert 3 well-known community maps; record file size, load time, world memory and chunk counts
- [x] 4.8 Write tests covering every `world/map-import` scenario

## 5. Player movement (`sim`)

- [x] 5.1 Define the tuning struct with the converted AoS constants (see design.md table)
- [x] 5.2 Implement box-vs-voxel collision on the fixed 1/60 s tick (water and air don't block)
- [x] 5.3 Implement acceleration, speed factors and priority, diagonal scaling, and ground/air/water friction
- [x] 5.4 Implement gravity with drag, jumping, grounded detection, landing slowdown and the landing event with fall damage
- [x] 5.5 Implement the 0.5 m step-up and the 1.0 m climb (not crouched, halves speed, 0.25 s camera ease)
- [x] 5.6 Implement crouch / uncrouch, including legs extending in mid-air (crouch-jump)
- [x] 5.7 Implement wading and swimming (sink, rise, ×0.5 speed)
- [x] 5.8 Write tests covering every `player/movement` scenario
- [x] 5.9 Add the cross-target determinism replay test (record on native, replay on wasm)
- [ ] 5.10 Compare movement side by side with BetterSpades on the same imported map and record any differences — superseded by `pivot-to-roblox` (the Rust client is no longer the product)

## 6. Protocol (`proto`)

- [x] 6.1 Define message types: hello, welcome (incl. map hash), reject (reason + expected version), have_map, input, player state, chunk data, end-of-stream, block change, fog colour, keep-alive
- [x] 6.2 Implement encoding/decoding with the message type byte, 1 MiB limit and unknown-type errors
- [x] 6.3 Define the protocol version constant, name validation and rejection reasons (version, name taken, server full)
- [x] 6.4 Write round-trip and error tests covering every `net/protocol` scenario

## 7. Server (`server`)

- [x] 7.1 Accept WebSocket (`ws`/`wss`), reject text frames, enforce hello-first, version, name and capacity checks
- [x] 7.2 Add WebTransport with self-signed certificates: create every 7 days, valid ≤ 14 days, publish the fingerprint in the join link
- [x] 7.3 Implement the 60 Hz tick loop applying queued inputs with `sim` movement
- [x] 7.4 Send acks + own state each tick, and others' states at 30 Hz, quantised; measure bandwidth with 64 simulated players
- [x] 7.5 Implement map loading from `.wsmap`, per-chunk change flags, `have_map` handling, nearest-first streaming, end-of-stream and spawn gating at 32 m
- [x] 7.6 Broadcast block changes in order, including to clients still streaming
- [x] 7.7 Implement keep-alive, the 10 s timeout and configurable max players
- [x] 7.8 Add an integration test with headless clients covering the `net/sync` scenarios

## 8. Client (`client`)

- [x] 8.1 Create the window and wgpu surface on native and in the browser (WebGPU → WebGL2 fallback, unsupported-browser message)
- [x] 8.2 Render chunks with greedy meshing, rebuild only changed chunks, mesh in a Web Worker on wasm
- [x] 8.3 Implement the 128 m view distance, linear fog with the server fog colour, transparent water pass, and underwater tint + 16 m fog
- [x] 8.4 Implement the first-person camera, pointer lock and the Escape menu
- [x] 8.5 Implement input bindings with AoS defaults, rebinding with conflict warnings, fullscreen + keyboard lock, the runtime crouch default, and the leave confirmation
- [x] 8.6 Implement settings (TOML on native, browser storage on web, defaults if storage is blocked) and the BetterSpades `config.ini` import
- [x] 8.7 Connect via WebSocket or WebTransport (URL parameters + menu), handshake, one-time reload on an outdated version
- [x] 8.8 Implement the map cache (OPFS → IndexedDB fallback; cache dir on native) and `have_map`
- [x] 8.9 Implement local prediction, reconciliation with ≤ 100 ms smoothing, and remote player interpolation
- [x] 8.10 Implement automatic resolution scaling and an uncapped frame rate
- [x] 8.11 Build the browser client as static files and test it from a plain static host
- [ ] 8.12 Performance check on the reference laptop: 32 players, imported map, ≥ 60 fps 1% low, < 512 MiB — superseded by `pivot-to-roblox` (the Rust client is no longer the product)
- [ ] 8.13 Manual check: a native client and a browser client play together on one server with an imported map — superseded by `pivot-to-roblox` (the Rust client is no longer the product)
