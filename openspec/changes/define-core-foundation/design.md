# Design

## Context

WebSpades is a new voxel FPS inspired by Ace of Spades 0.75, built from scratch in Rust, with the browser as its main target. The biggest change from AoS is 0.5 m blocks, which makes the world 8× denser and breaks compatibility with AoS servers and clients anyway. So we design our own protocol, server and file formats instead of porting a client. OpenSpades, BetterSpades and piqueserver are behavioural references only (all GPL; no code is translated). Movement values were derived from BetterSpades' constants (see `docs/reference/betterspades-vs-webspades.md`). Every decision is listed in `docs/decisions.md`.

## Goals / Non-Goals

**Goals**
- One shared simulation crate (`sim`) that client and server both run, deterministic on native and WASM.
- AoS 0.75 movement feel, reproduced exactly in meters.
- A world of 1024 × 1024 × up to 160 blocks that fits in browser memory and streams quickly, with caching.
- Server decides everything, and the game still feels responsive at 150 ms latency.
- The existing AoS map library, converted into our own format.

**Non-Goals (for this change)**
- Weapons, hit detection, lag compensation, health; tools and building; falling blocks; game modes and respawn; HUD; audio; server list; plugins; accounts; moderation.
- Model, sound and texture formats (change `add-asset-pipeline`).
- Flowing water.

## Decisions

### Workspace layout
```
crates/
  sim/     world, chunks, water rules, movement physics. No I/O, no rendering; builds for wasm32 and native.
  proto/   message types + encoding, shared by client and server.
  client/  rendering (wgpu), input, window (winit), prediction, map cache. Builds for wasm32 and native.
  server/  tokio, WebSocket + WebTransport, authoritative tick loop.
  tools/   CLI: vxl → wsmap importer, map info and validation.
```
`sim` and `proto` contain no I/O, so physics and the protocol can be tested with plain `cargo test`, and client and server are guaranteed to run the same code.

### Meters everywhere, `BLOCK_SIZE` in one place
All tuning values are in meters and seconds. Conversion to block indices happens only at world lookups.
**Differs from AoS:** AoS physics is written in block units with 1 m blocks.

### Movement: AoS formulas, converted to SI units
BetterSpades moves by `pos += v · dt · 32`, so its velocities are in units of 32 m/s. We store velocities in m/s and convert every constant:

| AoS constant | Meaning | WebSpades |
|---|---|---|
| `v += dir · dt · f` | acceleration | 32 m/s² × speed factor |
| `v /= 1 + 4dt` / `6dt` / `dt` | ground / water / air friction | k = 4, 6, 1 per s |
| `vz += dt`, `vz /= 1 + dt` | gravity + drag | 32 m/s², k = 1/s → terminal 32 m/s |
| jump `vz = −0.36` | jump | 11.52 m/s up (≈ 1.6 m peak) |
| `FALL_SLOW_DOWN 0.24` | landing slowdown | 7.68 m/s |
| `FALL_DAMAGE_VELOCITY 0.58`, scalar 4096 | fall damage | 18.56 m/s, 4 × (v − 18.56)² |
| box ±0.45, heights 2.7 / 1.8 | collision box | same in meters |

The step-up rules are deliberately **different from AoS**, now that blocks are 0.5 m:
- 0.5 m ledges: always stepped up, no slowdown. It feels like stairs, and lets crouched players move over single blocks.
- 1.0 m ledges: only when not crouched, halves speed, and the camera eases up over 0.25 s (AoS's 1-block climb).
- AoS's "not sprinting" and "not looking down" conditions are dropped.

Swimming is new; AoS only had wading. Its starting values: sink at 1 m/s, rise at 2 m/s, speed factor ×0.5, water friction. That gives a 2.7 m/s swim speed. These values are tunable.

### Deterministic physics
Movement code uses `f32` with `+ − × ÷` and `sqrt` only (IEEE 754 exact on wasm32, x86_64 and aarch64). Any other maths function comes from the pure-Rust `libm` crate. No `HashMap` iteration order is used in simulation code. A cross-target replay test enforces this.
Alternative considered: fixed-point maths. Rejected for now; revisit if the replay test fails.

### Chunk storage
Chunks are 32³. A chunk is either `Uniform(block)` (all air, all water, or all one solid colour) or `Dense`. Dense chunks store 2 bits per block for air/solid/water (8 KiB) plus colours only for solid blocks with at least one exposed face, kept in a sorted map. Buried blocks keep a colour only if they were placed by a player or imported with one; otherwise their dirt colour is computed from their position when they get exposed.
Why: an imported map is 160 blocks tall and mostly uniform chunks (air above, solid below, water at the bottom), so the browser memory target (< 512 MiB in total) holds.

### Water
- Water is a block type, not a separate layer. The physics treats it as non-solid. The world has a `water_level`.
- It's static. The only "flow" rule: a removed block at or below the water level that touches water becomes water. This is a local O(1) check, so it costs nothing to network or simulate.
- Importer: AoS has no real water; its bottom layer acts as a solid "sea floor" that players wade on. We turn that layer into water, add more water underneath (default 3 m total, minimum 1 m), and put the 1 m indestructible floor at the bottom. The result is 134 blocks tall, rounded up to 160.

### `.wsmap` format
```
magic "WSMAP\0" | u16 format version | u32 header length
header (postcard): dimensions, water_level, metadata {name, author, description, fog_colour, spawns[team] → boxes}, content hash (BLAKE3)
chunk table: for each non-air chunk → coordinates, offset, length
chunk data: each chunk compressed with zstd (Uniform chunks stored inline in the table)
```
- **Content hash:** BLAKE3 over a canonical *uncompressed* encoding (header fields without the hash, then every chunk in fixed order). Recompressing doesn't change it, and it doubles as the integrity check and the cache key.
- **zstd:** better compression and much faster decoding than deflate. Implemented with pure-Rust `ruzstd` on every target (one code path, no C toolchain). `ruzstd` only has its "fastest" level (≈ zstd level 1) so far; if map files turn out too large, native tools can switch to the C `zstd` crate for writing. The files stay standard zstd frames either way. Network chunk messages use the same per-chunk zstd data, so a server can forward chunks from the file without re-encoding them.
- **Versioning:** loaders migrate old versions in memory and refuse newer ones.
- **Alternatives considered:** keeping `.vxl` (no water, no metadata, fixed 512×512×64 size, colours only on surfaces) and MagicaVoxel `.vox` (models are limited to 256³ pieces and it has no gameplay metadata). Both rejected for maps.

### piqueserver `.txt` metadata
These are Python files. We never execute them. A small line parser reads top-level `name = '…'`, `author = '…'` and `description = '…'` string assignments and reports everything else as skipped. Spawn logic written as Python functions has to be recreated by hand as spawn areas.

### Network model
- Server tick 60 Hz. Other players' states at 30 Hz (spec minimum 20 Hz). Positions quantised to 1/256 m and angles to 16 bits, so 64 players fit the 64 KiB/s budget.
- Client → server: input commands with sequence numbers every tick, each repeating the last 3 inputs so a lost packet doesn't lose inputs.
- Encoding: `serde` + `postcard`, with a leading `u8` message type and a `u16` protocol version constant in `proto`.
- **Transports:** WebSocket (`tokio-tungstenite`) and WebTransport (`wtransport`). Both carry the same messages over one reliable ordered stream. WebTransport allows self-signed certificates up to 14 days old if the client is given their SHA-256 fingerprint. The server creates a new certificate every 7 days and publishes the fingerprint in its join link (and later in the server list). Using WebTransport datagrams for inputs and snapshots is a later optimisation.
- **Updating clients:** the browser client stores in session storage that it reloaded for version X, so a mismatch can trigger at most one reload.

**Differs from AoS:** AoS used ENet over UDP and trusted the positions clients reported. Browsers can't use UDP, and server authority stops speed and teleport cheats.

### Map cache
`welcome` carries the map's content hash. The browser stores maps in the Origin Private File System, falling back to IndexedDB; native stores them in the user cache directory. If the client has the map, it replies `have_map`. The server keeps a changed-since-load flag per chunk and sends only those chunks, then the ordered block-change stream. Otherwise the server streams the **original** map's chunks nearest-first (forwarded straight from the `.wsmap` file), then the chunks changed since load, then the block-change stream. The client saves the original chunks as the cached map under that hash, and only applies the changes on top in memory.

### Input and Ctrl+W
- `navigator.keyboard.lock()` works only in fullscreen and only in Chromium browsers. We call `requestFullscreen()` and then `keyboard.lock()` when the player clicks Play.
- The default crouch key is decided at runtime: Ctrl if the lock succeeded, otherwise C. It's stored as "default" until the player rebinds it, so moving between browsers keeps a working default.
- A `beforeunload` handler is active during matches, so the browser asks before leaving.
- Settings: one `Settings` struct serialised as TOML. Native writes the file; the web keeps the same TOML text in `localStorage`. A BetterSpades `config.ini` import maps known keys, including converting its sensitivity units.

### Rendering basics
`wgpu` with WebGPU and WebGL2 as fallback. Chunks are meshed with greedy meshing; on the web this runs in a Web Worker. Opaque blocks are drawn first, then water as a separate transparent pass sorted back-to-front by chunk. Fog is linear from 0 to 128 m, plus a sky colour shared with the fog (AoS look). Underwater, the fog distance is 16 m with a blue tint. Automatic resolution scaling renders to an offscreen target sized by a frame-time controller.

## Measurements

Real community maps converted with default options (release build, desktop PC), measured during task 4.7:

| Map | `.vxl` | `.wsmap` | Import | Load + verify | Stored / dense chunks | World memory |
|---|---|---|---|---|---|---|
| 2Fort CTF (GPL-3.0) | 2.2 MB | 1.7 MB | 0.9 s | 0.24 s | 1067 / 1067 | 11 MiB |
| Hallway C.3 (MIT) | 2.8 MB | 13.8 MB | 2.0 s | 0.84 s | 3844 / 2180 | 37 MiB |
| Pinpoint C.1 (MIT) | 2.1 MB | 1.0 MB | 0.8 s | 0.21 s | 1024 / 1024 | 9 MiB |

World memory is far inside the 512 MiB budget. Hallway's file is 5× its `.vxl`, because of its many coloured blocks plus `ruzstd`'s "fastest" level. Follow-up if download size matters: C `zstd` at a high level when writing natively (same format, same hash), and/or a palette-based chunk payload (a new format version; the hash stays defined over the canonical encoding, so it doesn't change either).

## Risks / Trade-offs

- **WebSocket runs over TCP**, so one lost packet delays the ones behind it → keep messages small, repeat inputs, and use WebTransport.
- **WebTransport browser support** (Safari only recently) → WebSocket stays the main transport; servers without a domain only work in browsers that support WebTransport.
- **Floating-point determinism across targets** → restricted maths operations plus a replay test in CI.
- **World memory in the browser** → uniform chunks plus surface-only colours; measure real converted maps early.
- **Static water can look odd** (digging a trench from the sea doesn't flood it unless each block touches water) → accepted for now; flowing water can be a later change.
- **The player is ~2.7 m "tall"** to keep AoS proportions → fine, because what matters is proportions relative to the map.

## Open Questions

- Swim values (sink and rise speeds): tune in play-testing.
- Should new maps be able to use a different footprint than 1024 × 1024? The format allows any multiple of 32; the server and streaming budgets assume ≤ 1024.
- Spectator view while chunks load?
