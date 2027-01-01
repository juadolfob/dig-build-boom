# WebSpades decision log

Decisions made so far and where each one is specified. Specs in `openspec/specs/` are the source of truth. This file records *why* in one line and gives a map of where to look. How things work, at length: [architecture/](architecture/README.md). The history of every change: [changes.md](changes.md).

Status: ✅ specified in `openspec/specs/` (the change that made it may still be open for its Studio playtest, see [changes.md](changes.md)) · 🗓️ planned change · ⛔ superseded (kept to show what changed and why)

## Platform

| # | Topic | Decision | Where |
|---|---|---|---|
| P1 | Platform | ⛔ Rust + WASM in the browser → **Roblox experience** in Luau. Roblox provides hosting, matchmaking, players and monetization. The prototype is frozen under the git tag `rust-prototype` | ✅ `client/platform`, `server/hosting` (`pivot-to-roblox`) |
| P2 | Scale | 1 stud = 0.5 m = one block (the player is 5.4 studs tall and walks at 16 studs/s, Roblox's defaults). Specs stay in meters | ✅ `world/voxel-grid` (`pivot-to-roblox` design) |
| P3 | Shared rules | Pure-Luau modules shared by server and client; tested with Lune outside Roblox, including whole matches with simulated clients | ✅ `dev/build` |
| P4 | Movement and authority | Our own movement simulation, prediction and reconciliation, not Roblox Humanoids or Roblox Server Authority (it can't roll back our voxel world or custom controller state) | ✅ `net/sync`, `player/movement` |
| P5 | World rendering | 16 m chunk meshes built from editable meshes, with BetterSpades shading baked into vertex colours (no custom shaders on Roblox). Needs "Allow Mesh / Image APIs" (to publish, the owner must be 13+ and ID-verified). How they fit Roblox's mesh budget: R1–R8 | ✅ `client/rendering` |
| P6 | World memory | ⛔ dense 1 m cells → **sparse 16 m chunks**: uniform, layered (each 1 m layer uniform) or dense (2-bit kinds + colours of cells that differ from the chunk's default), plus half-meter detail only where needed. Mesa: 84 MB → 2.9 MB; a 2 km map 30 MB on the server, about 2.5 MB per player | ✅ `world/voxel-grid` (`support-large-maps`) |
| P7 | Tooling | Rojo, Lune, StyLua (with its Luau feature), luau-lsp; Studio playtests for what can't be automated | ✅ `dev/build` |
| P8 | Spec workflow | Propose a change (proposal, design, tasks, delta specs), build it, sync its deltas into `openspec/specs/` as soon as it's built, playtest, then archive with `--skip-specs` | [architecture/workflow.md](architecture/workflow.md) |
| P9 | Measuring | Roblox's limits are measured, not assumed: probes run in Studio through the Studio MCP server (budgets, bake costs, frame times, triangles drawn per frame), and the numbers go into the change's design | [architecture/workflow.md](architecture/workflow.md) |

## Gameplay

| # | Topic | Decision | Where |
|---|---|---|---|
| D1 | Block size | 0.5 m; all values in meters | ✅ `world/voxel-grid` |
| D2 | World size | ⛔ 512 × 512 m → **up to 2048 × 2048 m × 128 m** (4096 × 4096 × 256 blocks); sizes are multiples of 16 m. Remote positions keep 1/64 m up to 1024 m and 1/32 m up to 2048 m | ✅ `world/voxel-grid`, `net/sync` (`support-large-maps`) |
| D3 | Movement values | Same as AoS 0.75 in meters: walk 8.0, sprint 10.4, sneak/aim 4.0, crouch 2.4 m/s; gravity 32 m/s²; terminal fall 32 m/s; jump ≈ 1.6 m | ✅ `player/movement` |
| D4 | Step-up | 0.5 m: always automatic, no slowdown. 1.0 m: automatic only when not crouched, halves horizontal speed | ✅ `player/movement` |
| D5 | Crouch-jump | Same as AoS: uncrouching in the air lowers the feet | ✅ `player/movement` |
| D6 | Fall damage | Same as AoS | ✅ `player/movement`, `player/health` |
| D7 | Unbreakable floor | Bottom 1 m (2 block layers) | ✅ `world/voxel-grid` |
| D8 | Water | ⛔ real deep water (swim, float, flood) → **AoS water**: the indestructible bottom layer is the sea, drawn as water where uncovered; feet within 0.5 m of it wade with water friction (6/s). No swimming, no flooding, no drowning. Deep water cost more than half of Mesa's faces, and complexity AoS doesn't have | ✅ `world/voxel-grid`, `player/movement` (`aos-water`) |
| D9 | Water depth | ⛔ importer deepens AoS water (3 m) → **none**: the AoS water layer becomes the floor and the land sits on it (maps 64 m tall) | ✅ `world/map-import` (`aos-water`) |
| D10 | Blocks, tools, weapons | Same as AoS 0.75 at first, in meters; damage tables checked against piqueserver | ✅ `combat/weapons`, `tools/*` |
| D11 | Falling blocks | Server finds groups cut off from the floor with a bounded search (lowest node first, chunk shortcuts; 20 000 steps per group, 40 000 per tick; bigger groups count as supported), removes them without refunds and announces them; clients drop them as one piece that breaks into debris | ✅ `world/structural-collapse` (`add-falling-blocks`) |
| D12 | Respawn | 5 s timer with weapon choice, 2 s spawn protection that ends when you shoot or swing | ✅ `player/health` |
| D13 | Building size | One click places a **1 m block** (2×2×2, aligned to the 1 m grid); holding **Shift or Alt** places a single 0.5 m block | ✅ `tools/building` |
| D14 | Block stock | **64 blocks of 1 m** (512 half-meter units). A 1 m block costs one block, a 0.5 m block one eighth. HUD counts 1 m blocks (+n leftover units). Was: 100 small units | ✅ `tools/inventory`, `tools/building` |
| D15 | Spade | **Left: 1 m block in two 0.2 s hits. Right: one 0.5 m block per 0.2 s hit.** 100 damage to players (piqueserver). Column dig removed (too strong). Was: 2 hits per 0.5 m block, 3 m column dig, 80 damage | ✅ `tools/spade` |
| D16 | Teams | Blue and Green; players choose on joining; no friendly fire; random good spots in each team's spawn area (since `choose-team-and-spawn-spots`) | ✅ `game/teams` |
| D17 | Grenades | AoS rules: 3 per life (key 4), 3 s fuse with cooking, 32 m/s throw, bounce × 0.36, 4096/d² damage (max 100, 16 m, line of sight), no refund. Crater: ⛔ exact 3 × 3 × 3 m cube → **rough, lumpy ball at 0.5 m** (solid core to ~1.1 m, random shell to 2.25 m, seeded per grenade; about as much as AoS on average), loose bits fall | ✅ `combat/grenades` |
| D18 | God mode | Debug aid: no damage, endless ammo/blocks/grenades. Game menu or G; Studio playtests start with it on. Only in Studio or for developer accounts. War mode (H, same players, comes with god mode): every bullet that hits explodes like a grenade, for testing destruction | ✅ `game/god-mode` |
| D19 | Floating | ⛔ removed with deep water (`aos-water`) | — |
| D20 | Climbing | Ledge grab (C) in the air, reach 1 m above the feet to 0.3 m above the head; holding W climbs up (0.5 s of holding, releasing W pauses), crouch or C lets go. Tune if walls become pointless. (Climbing out of deep water went away with it.) | ✅ `player/movement` (`add-ledge-grab`) |
| D22 | Running and shooting | No shooting or aiming while running (sprint while moving); aiming, crouching or sneaking stop the run. Other tools still work, since Shift also places 0.5 m blocks | ✅ `combat/weapons` |
| D21 | Previews | Ghost block (translucent, red when refused) for building; 1 m outline + 0.5 m highlight for the spade | ✅ `tools/building`, `tools/spade` |

## Networking and hosting

| # | Topic | Decision | Where |
|---|---|---|---|
| N1 | Position | Server decides; client predicts and corrects | ✅ `net/sync` |
| N2 | Hits | Server decides, rewinding targets up to 250 ms | ✅ `combat/hit-detection` |
| N3 | Transport | ⛔ WebSocket + WebTransport → **Roblox remote events** with binary buffers; inputs sent redundantly over unreliable events | ✅ `net/protocol` |
| N4 | Max players | Roblox server size, default 32, at most 64; ≤ 50 KB/s per client | ✅ `net/sync` |
| N5 | Version mismatch | ⛔ → Roblox runs matching versions; publishing doesn't kick running matches | ✅ `net/protocol` |
| N6 | Map download | ⛔ cache by hash → ⛔ map package replicated + change log on join → **package stays on the server; players stream 64 m regions** (current, edits included) within 200 m, nearest first, and drop them beyond 264 m. Only the header and overview replicate. Movement waits until the ground within 32 m is loaded | ✅ `net/sync`, `world/map-format` (`support-large-maps`) |
| N7 | Server list | ⛔ → Roblox discovery and matchmaking | ✅ `server/hosting` |
| N8 | Server mods | Server settings in one configuration module; plugins not planned on Roblox | ✅ `server/hosting` |
| N9 | Identity | Roblox accounts and display names | ✅ `net/protocol` |
| N10 | Moderation | Roblox's own reporting and chat filtering; admin tools later | 🗓️ |
| N11 | Fog of war | Enemies beyond 136 m are not sent to a client; teammates always | ✅ `net/sync` |

## Client

| # | Topic | Decision | Where |
|---|---|---|---|
| C1 | View distance and fog | ⛔ 128 m → **the fog's end, 110 m**: Roblox only has linear fog, and linear fog to 110 m is within 0.1 of BetterSpades' EXP2 curve (98 % fog at 128 m), so nothing further would be visible. Sky in the fog colour. The whole view is drawn in detail (R2) | ✅ `client/rendering` |
| C2 | Crouch key | ⛔ Ctrl/C browser workaround → **Ctrl everywhere** (no browser shortcuts on Roblox) | ✅ `client/input` |
| C3 | Input devices | Keyboard + mouse; phone/tablet/console later | ✅ `client/platform` |
| C4 | Performance | 60 fps on a mid-range laptop, 32 players, < 512 MiB of game data | ✅ `client/platform` |
| C5 | Audio | Roblox sounds from our own CC0/licensed sources (Ogg uploaded as assets) | 🗓️ `assets/audio` |
| C6 | Settings | Saved per Roblox account; same names as before | ✅ `client/input` |
| C7 | Look | BetterSpades: face shading, corner AO, sun shadow, flat lighting, FOV 70° (43° aiming) | ✅ `client/rendering`, `client/viewmodel` |
| C8 | Models | Our own blocky models with AoS proportions; BetterSpades view-model placement and animations; no `.kv6` files | ✅ `client/viewmodel`, `client/player-models` |
| C9 | Third person | Game menu option + F5, for seeing your own animations | ✅ `client/camera` |
| C10 | Game menu | F1 or ☰ button; Escape stays Roblox's menu | ✅ `client/hud` |
| C11 | Frame rate | Whatever Roblox's own setting allows (Default 60; 120, 144 or 240 on Windows); games can't change it. The own player is drawn between 60 Hz steps and per-frame build budgets shrink with the frame, so high frame rates look smooth and stay high | ✅ `client/platform` (`support-high-frame-rates`) |

## Rendering

How the world fits Roblox's limits. Measurements: the `fit-mesh-budget` and `bake-chunk-meshes` designs. Explanation: [architecture/rendering.md](architecture/rendering.md).

| # | Topic | Decision | Where |
|---|---|---|---|
| R1 | Merged faces | Neighbouring faces merge only where the colour at every point stays the same (flat rectangles, strips along constant shading), checked at thousands of points. Mesa's view: 134 000 → 75 000 triangles | ✅ `client/rendering` Merged faces (`fit-mesh-budget`) |
| R2 | Baked chunks | ⛔ every chunk an editable mesh within the ~70 000-triangle client budget → **chunks nobody changed in 8 s are baked** into static content (`CreateDataModelContentAsync`), which takes nothing from the budget; the whole view is drawn in detail | ✅ `client/rendering` View distance (`bake-chunk-meshes`) |
| R3 | Changed chunks | Chunks changed in the last 8 s stay editable (a fixed-size copy), so digging and craters show in the same frame; then they're baked from that copy. Edited chunks are rebuilt before loading ones | ✅ `client/rendering` Edits first |
| R4 | Parking | Chunks leaving the view are hidden and kept until their region unloads, because a discarded bake keeps ~50 bytes per triangle of disk until the session ends | `bake-chunk-meshes` design |
| R5 | No flicker | A baked part is drawn one frame after it's added, so replaced parts stay 3 frames and 50 ms, and first-shown chunks keep their boxes for 3 frames (6 of 6 swaps flickered before, 0 of 12 after) | ✅ `client/rendering` Edits first (No gaps) |
| R6 | Distant terrain | Columns not yet drawn in detail show 2 m top-surface boxes, clones of one shaded cube, free of the budget: placeholders while loading, and for what a device can't draw | ✅ `client/rendering` Distant terrain |
| R7 | Fallback | If baking fails 3 times in a row, every chunk stays editable, ranked near the player and toward the view, within a capacity learned from Roblox's refusals | `fit-mesh-budget` design |
| R8 | Not taken | Dynamic mesh pages, colours in textures, coarser voxels far away, horizon culling, uploaded assets, Roblox terrain, server-built parts | [improvements/view-distance-options.md](improvements/view-distance-options.md) |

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

Licensing: the converters let people bring maps and assets **they have the rights to**. Original AoS assets (models, sounds) are not shipped. Imported AoS maps stay out of git. Mesa is used locally for testing at the project owner's decision and must not ship unless its rights are clear. The generated test map and 2 km map are CC0.
