# WebSpades decision log

Decisions made so far and where each one is specified. Specs in `openspec/specs/` are the source of truth. This file records *why* and gives a map of where to look.

Status: ✅ specified · 📝 in an open change · 🗓️ planned change

## Gameplay

| # | Topic | Decision | Where |
|---|---|---|---|
| D1 | Block size | 0.5 m; all values in meters | 📝 `world/voxel-grid` |
| D2 | World size | 512 × 512 m footprint (1024 × 1024 blocks); height per map, a multiple of 16 m | 📝 `world/voxel-grid` |
| D3 | Movement values | Same as AoS 0.75 in meters: walk 8.0, sprint 10.4, sneak/aim 4.0, crouch 2.4 m/s; gravity 32 m/s²; terminal fall 32 m/s; jump ≈ 1.6 m | 📝 `player/movement` |
| D4 | Step-up | 0.5 m: always automatic, no slowdown. 1.0 m: automatic only when not crouched, halves horizontal speed. No sprint or look-down limits | 📝 `player/movement` |
| D5 | Crouch-jump | Same as AoS: uncrouching in the air lowers the feet | 📝 `player/movement` |
| D6 | Fall damage | Same as AoS (formula in `player/movement`, applied by the health rules) | 📝 `player/movement` · 🗓️ `combat` |
| D7 | Unbreakable floor | Bottom 1 m (2 block layers) | 📝 `world/voxel-grid` |
| D8 | Water | Real water: a non-solid block you can be submerged in, drawn slightly transparent. Static (doesn't spread); dug holes below water level fill with water. Swim, move slower, blue tint, no drowning | 📝 `world/voxel-grid`, `player/movement`, `world/map-import` |
| D9 | Water depth | Importer deepens AoS water (default 3 m); new maps set their own water level | 📝 `world/map-import`, `world/map-format` |
| D10 | Blocks, tools, weapons | Same as AoS 0.75 at first, in meters; rebalance for 0.5 m blocks later | 📝 `combat/weapons`, `tools/*` |
| D11 | Falling blocks | Server finds cut-off groups and removes them; clients animate the fall. Designed so full physics can come later | 🗓️ `world/structural-collapse` |
| D12 | Respawn | 5 s timer with weapon choice, 2 s spawn protection that ends when you shoot or swing | 📝 `player/health` |
| D13 | Building size | One click places a **1 m block** (2×2×2, aligned to the 1 m grid); holding **Shift or Alt** places a single 0.5 m block | 📝 `tools/building` |
| D14 | Block stock | 100 units of 0.5 m blocks (a 1 m block costs up to 8); +1 per block dug. Tune in play-testing | 📝 `tools/inventory` |
| D15 | Spade | Left: 2 hits break a 0.5 m block. Right: 1 × 1 × 3 m column once per second. 80 damage to players | 📝 `tools/spade` |
| D16 | Teams | Blue and Green; join the smaller team; no friendly fire; fallback spawns on the quarter lines, moved to the nearest dry ground | 📝 `game/teams` |

## Networking and hosting

| # | Topic | Decision | Where |
|---|---|---|---|
| N1 | Position | Server decides; client predicts and corrects | 📝 `net/sync` |
| N2 | Hits | Server decides, rewinding targets up to 250 ms | 📝 `combat/hit-detection` |
| N3 | Transport | WebSocket (`wss://` with a normal certificate) + WebTransport with a self-signed certificate fingerprint for servers without a domain; `ws://` for local play | 📝 `net/protocol` |
| N4 | Max players | Configurable, default 32, network budget planned for 64 | 📝 `net/sync` |
| N5 | Version mismatch | Server rejects; browser client reloads to get the matching version | 📝 `net/protocol` |
| N6 | Map download | Streamed in chunks; client caches maps by content hash | 📝 `net/sync`, `world/map-format` |
| N7 | Server list | In-game server browser backed by our own list service | 🗓️ `net/server-list` |
| N8 | Server mods | Built-in features now, plugin interface designed with WASM plugins as the target | 🗓️ `server/plugins` |
| N9 | Identity | Guest names now; optional accounts later | 🗓️ `accounts` |
| N10 | Moderation | Admin password, kick, ban, vote-kick, map rotation, report button | 🗓️ `server/admin` |

## Client

| # | Topic | Decision | Where |
|---|---|---|---|
| C1 | View distance and fog | 128 m with AoS-style fog; server chooses the fog colour | 📝 `client/rendering` |
| C2 | Crouch key | Ctrl when Keyboard Lock is active (fullscreen, Chromium); otherwise default C. "Leave site?" prompt always on in a match. All keys rebindable | 📝 `client/input` |
| C3 | Input devices | Keyboard + mouse; gamepad later | 📝 `client/input` |
| C4 | Performance | 60 fps at 1080p on integrated graphics with < 512 MB memory; uncapped frame rate on fast hardware; automatic resolution scaling | 📝 `client/platform` |
| C5 | Audio | One Rust audio library for browser + native (`kira`); our own CC0 sounds | 🗓️ `client/audio` |
| C6 | Settings | TOML file on native, browser storage on web; same keys | 📝 `client/input` |

## File formats

Rule: use the best modern format, and write a converter for each legacy AoS format.

| # | Content | AoS / BetterSpades format | WebSpades format | Converter |
|---|---|---|---|---|
| F1 | Maps | `.vxl` (run-length columns, colour only on surfaces) + piqueserver `.txt` (Python) | `.wsmap`: chunked, zstd, metadata block, BLAKE3 content hash | `vxl → wsmap` (+ name/author from `.txt`) — 📝 `world/map-import` |
| F2 | Voxel models | `.kv6` | MagicaVoxel `.vox` + TOML sidecar (pivot, scale) as the editable source (MagicaVoxel, Goxel, Blockbench), packed into `.wsmodel` at build time | `kv6 → vox + toml` — 📝 `assets/models` |
| F3 | Sound | `.wav` | Ogg Vorbis (`.ogg`), decoded in pure Rust on every target; positional sounds mono | `wav → ogg` — 📝 `assets/audio` |
| F4 | Images | `.png` / `.bmp` | PNG (GPU texture format such as KTX2 only if a texture-heavy feature appears) | `bmp/tga/jpeg → png` — 📝 `assets/images` |
| F7 | Licences | Unclear (original AoS assets) | Every shipped asset listed in `assets/LICENSES.toml`; build fails without an allowed licence | — 📝 `assets/licensing` |
| F5 | Config | `config.ini` | TOML | `ini → toml` for BetterSpades settings — 📝 `client/input` |
| F6 | Network messages | Packed C structs | postcard (serde), versioned | — (no compatibility) |

Licensing: the converters let people bring maps and assets **they have the rights to**. Original AoS assets (models, sounds) are not shipped.
