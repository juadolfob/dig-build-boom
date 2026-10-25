# WebSpades decision log

Decisions made so far and where each one is specified. Specs in `openspec/specs/` are the source of truth. This file records *why* and gives a map of where to look.

Status: ✅ specified · 📝 in an open change · 🗓️ planned change · ⛔ superseded

## Platform

| # | Topic | Decision | Where |
|---|---|---|---|
| P1 | Platform | **Roblox experience** in Luau. Roblox provides hosting, matchmaking, players and monetization. The Rust + WASM prototype is frozen under the git tag `rust-prototype` | 📝 `pivot-to-roblox` |
| P2 | Scale | 1 stud = 0.5 m = one block (the player is 5.4 studs tall and walks at 16 studs/s, Roblox's defaults). Specs stay in meters | 📝 `pivot-to-roblox` design |
| P3 | Shared rules | Pure-Luau modules shared by server and client; tested with Lune outside Roblox | 📝 `dev/build` |
| P4 | Movement and authority | Our own movement simulation, prediction and reconciliation, not Roblox Humanoids or Roblox Server Authority (it can't roll back our voxel world or custom controller state) | 📝 `pivot-to-roblox` design |
| P5 | World rendering | EditableMesh chunks with baked vertex colours and losslessly merged faces. Needs "Allow Mesh / Image APIs". The client's editable-mesh budget is about 70 000 triangles (fixed-size meshes) plus ~10 000 per dynamic mesh alive, so chunks nobody changed in the last 8 s are baked into static content (`CreateDataModelContentAsync`), which takes nothing from it; only recently changed chunks stay editable, so edits show in the same frame. The whole view, to the fog (110 m), is drawn in detail; tinted boxes cover chunks still loading. If baking fails, chunks get detail near the player and where they look first, within a learned capacity. Other options compared: `docs/improvements/view-distance-options.md` | 📝 `pivot-to-roblox` design, `fit-mesh-budget`, `bake-chunk-meshes` |
| P6 | World memory | ⛔ dense 1 m cells → **sparse 16 m chunks**: uniform, layered (each 1 m layer uniform) or dense (2-bit kinds + colours of cells that differ from the chunk's default), plus half-meter detail only where needed. Mesa: 84 MB → 2.9 MB; a 2 km map 30 MB on the server, about 2.5 MB per player | 📝 `support-large-maps` |
| P7 | Tooling | Rojo, Lune, StyLua, luau-lsp; Studio playtests for what can't be automated | 📝 `dev/build` |

## Gameplay

| # | Topic | Decision | Where |
|---|---|---|---|
| D1 | Block size | 0.5 m; all values in meters | ✅ `world/voxel-grid` |
| D2 | World size | ⛔ 512 × 512 m → **up to 2048 × 2048 m × 128 m** (4096 × 4096 × 256 blocks); sizes are multiples of 16 m. Remote positions keep 1/64 m up to 1024 m and 1/32 m up to 2048 m | 📝 `support-large-maps` |
| D3 | Movement values | Same as AoS 0.75 in meters: walk 8.0, sprint 10.4, sneak/aim 4.0, crouch 2.4 m/s; gravity 32 m/s²; terminal fall 32 m/s; jump ≈ 1.6 m | ✅ `player/movement` |
| D4 | Step-up | 0.5 m: always automatic, no slowdown. 1.0 m: automatic only when not crouched, halves horizontal speed | ✅ `player/movement` |
| D5 | Crouch-jump | Same as AoS: uncrouching in the air lowers the feet | ✅ `player/movement` |
| D6 | Fall damage | Same as AoS | ✅ `player/movement`, `player/health` |
| D7 | Unbreakable floor | Bottom 1 m (2 block layers) | ✅ `world/voxel-grid` |
| D8 | Water | ⛔ real deep water (swim, float, flood) → **AoS water**: the indestructible bottom layer is the sea, drawn as water where uncovered; feet within 0.5 m of it wade with water friction (6/s). No swimming, no flooding, no drowning | 📝 `aos-water` |
| D9 | Water depth | ⛔ importer deepens AoS water (3 m) → **none**: the AoS water layer becomes the floor and the land sits on it (maps 64 m tall) | 📝 `aos-water` |
| D10 | Blocks, tools, weapons | Same as AoS 0.75 at first, in meters; damage tables checked against piqueserver | ✅ `combat/weapons`, `tools/*` |
| D11 | Falling blocks | Server finds cut-off groups and removes them; clients animate the fall | 🗓️ `world/structural-collapse` |
| D12 | Respawn | 5 s timer with weapon choice, 2 s spawn protection that ends when you shoot or swing | ✅ `player/health` |
| D13 | Building size | One click places a **1 m block** (2×2×2, aligned to the 1 m grid); holding **Shift or Alt** places a single 0.5 m block | ✅ `tools/building` |
| D14 | Block stock | **64 blocks of 1 m** (512 half-meter units). A 1 m block costs one block, a 0.5 m block one eighth. HUD counts 1 m blocks (+n leftover units). Was: 100 small units | 📝 `refine-tools-and-add-grenades` |
| D15 | Spade | **Left: 1 m block in two 0.2 s hits. Right: one 0.5 m block per 0.2 s hit.** 100 damage to players (piqueserver). Column dig removed (too strong). Was: 2 hits per 0.5 m block, 3 m column dig, 80 damage | 📝 `refine-tools-and-add-grenades` |
| D16 | Teams | Blue and Green; join the smaller team; no friendly fire; fallback spawns on the quarter lines, moved to the nearest dry ground | ✅ `game/teams` |
| D17 | Grenades | AoS rules: 3 per life (key 4), 3 s fuse with cooking, 32 m/s throw, bounce × 0.36, 4096/d² damage (max 100, 16 m, line of sight), no refund. Crater: ⛔ exact 3 × 3 × 3 m cube → **rough, lumpy ball at 0.5 m** (solid core to ~1.1 m, random shell to 2.25 m, seeded per grenade; about as much as AoS on average), loose bits fall | 📝 `combat/grenades` |
| D18 | God mode | Debug aid: no damage, endless ammo/blocks/grenades. Game menu or G; Studio playtests start with it on. Only in Studio or for developer accounts. War mode (H, same players, comes with god mode): every bullet that hits explodes like a grenade, for testing destruction | 📝 `game/god-mode` |
| D19 | Floating | ⛔ removed with deep water (`aos-water`) | — |
| D20 | Climbing | Ledge grab (C) in the air, reach 1 m above the feet to 0.3 m above the head; holding W climbs up (0.5 s of holding, releasing W pauses), crouch or C lets go. Tune if walls become pointless. (Climbing out of deep water went away with it.) | 📝 `add-ledge-grab` |
| D22 | Running and shooting | No shooting or aiming while running (sprint while moving); aiming, crouching or sneaking stop the run. Other tools still work, since Shift also places 0.5 m blocks | 📝 `refine-tools-and-add-grenades` (`combat/weapons`) |
| D21 | Previews | Ghost block (translucent, red when refused) for building; 1 m outline + 0.5 m highlight for the spade | 📝 `tools/building`, `tools/spade` |

## Networking and hosting

| # | Topic | Decision | Where |
|---|---|---|---|
| N1 | Position | Server decides; client predicts and corrects | ✅ `net/sync` |
| N2 | Hits | Server decides, rewinding targets up to 250 ms | ✅ `combat/hit-detection` |
| N3 | Transport | ⛔ WebSocket + WebTransport → **Roblox remote events** with binary buffers; inputs sent redundantly over unreliable events | 📝 `net/protocol` |
| N4 | Max players | Roblox server size, default 32, at most 64; ≤ 50 KB/s per client | 📝 `net/sync` |
| N5 | Version mismatch | ⛔ → Roblox runs matching versions; publishing doesn't kick running matches | 📝 `net/protocol` |
| N6 | Map download | ⛔ cache by hash → ⛔ map package replicated + change log on join → **package stays on the server; players stream 64 m regions** (current, edits included) within 200 m, nearest first, and drop them beyond 264 m. Only the header and overview replicate. Movement waits until the ground within 32 m is loaded | 📝 `support-large-maps` (`net/sync`, `world/map-format`) |
| N7 | Server list | ⛔ → Roblox discovery and matchmaking | 📝 `server/hosting` |
| N8 | Server mods | Server settings in one configuration module; plugins not planned on Roblox | 📝 `server/hosting` |
| N9 | Identity | Roblox accounts and display names | 📝 `net/protocol` |
| N10 | Moderation | Roblox's own reporting and chat filtering; admin tools later | 🗓️ |
| N11 | Fog of war | Enemies beyond 136 m are not sent to a client; teammates always | 📝 `net/sync` |

## Client

| # | Topic | Decision | Where |
|---|---|---|---|
| C1 | View distance and fog | 128 m; BetterSpades' EXP2 fog curve (approximated by linear fog 0–110 m), sky in the fog colour | 📝 `client/rendering` |
| C2 | Crouch key | ⛔ Ctrl/C browser workaround → **Ctrl everywhere** (no browser shortcuts on Roblox) | 📝 `client/input` |
| C3 | Input devices | Keyboard + mouse; phone/tablet/console later | 📝 `client/platform` |
| C4 | Performance | 60 fps on a mid-range laptop, 32 players, < 512 MiB of game data | 📝 `client/platform` |
| C5 | Audio | Roblox sounds from our own CC0/licensed sources (Ogg uploaded as assets) | 🗓️ `assets/audio` |
| C6 | Settings | Saved per Roblox account; same names as before | 📝 `client/input` |
| C7 | Look | BetterSpades: face shading, corner AO, sun shadow, flat lighting, FOV 70° (43° aiming) | 📝 `match-betterspades-look` |
| C8 | Models | Our own blocky models with AoS proportions; BetterSpades view-model placement and animations; no `.kv6` files | 📝 `client/viewmodel`, `client/player-models` |
| C9 | Third person | Game menu option + F5, for seeing your own animations | 📝 `client/camera` |
| C10 | Game menu | F1 or ☰ button; Escape stays Roblox's menu | 📝 `client/hud` |
| C11 | Frame rate | Whatever Roblox's own setting allows (Default 60; 120, 144 or 240 on Windows); games can't change it. The own player is drawn between 60 Hz steps and per-frame build budgets shrink with the frame, so high frame rates look smooth and stay high | 📝 `support-high-frame-rates` |

## File formats

Rule: use the best modern format, and write a converter for each legacy AoS format.

| # | Content | AoS / BetterSpades format | WebSpades format | Converter |
|---|---|---|---|---|
| F1 | Maps | `.vxl` + piqueserver `.txt` | `.wsmap` (exchange) → **Roblox map package** (zstd + Base64 regions) in the place | `vxl → wsmap`, `wsmap/vxl → package` — `world/map-import`, `world/map-format` |
| F2 | Voxel models | `.kv6` | MagicaVoxel `.vox` + TOML sidecar → Luau box lists built as Parts | `kv6 → vox + toml` — 🗓️ `assets/models` |
| F3 | Sound | `.wav` | Ogg Vorbis sources, uploaded as Roblox audio | `wav → ogg` — 🗓️ `assets/audio` |
| F4 | Images | `.png` / `.bmp` | PNG sources, uploaded as Roblox images | `bmp/tga/jpeg → png` — 🗓️ `assets/images` |
| F5 | Config | `config.ini` | ⛔ TOML → settings saved per Roblox account | — |
| F6 | Network messages | Packed C structs | Binary buffers with a type byte, shared encoder | — |
| F7 | Licences | Unclear | Every shipped asset in `assets/LICENSES.toml` | — 🗓️ `assets/licensing` |

Licensing: the converters let people bring maps and assets **they have the rights to**. Original AoS assets (models, sounds) are not shipped.
