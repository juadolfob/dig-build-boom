# Changes

Every OpenSpec change so far, oldest first: why it was made, what it did, and where it stands. The full proposals, designs and tasks are in `openspec/changes/` (open) and `openspec/changes/archive/` (done). For how things work now, see [architecture/](architecture/README.md); for one-line decisions, [decisions.md](decisions.md).

Status:
- ✅ **archived:** done and closed;
- 🟢 **built:** implemented, committed and synced into `openspec/specs/`; only Studio playtest tasks are open;
- 🛠️ **in progress:** partly built, not synced into `openspec/specs/` yet;
- 🗓️ **planned:** specified, not started.

| # | Change | Status | Built in |
|---|---|---|---|
| 1 | `define-core-foundation` | ✅ 2026-10-17 | `f426405`, `696dfdf` |
| 2 | `add-tools-and-weapons` | ✅ 2026-10-17 | `62e5fbc`, `58452bf` |
| 3 | `pivot-to-roblox` | ✅ 2026-10-24 | `8f567fe` … `57fbe02` |
| 4 | `refine-tools-and-add-grenades` | 🟢 playtest 4.2 | `9cce1ee`, `a33dcc4`, `e875b00`, `c9fee35`, `2c9956f`, `6934c31`, `d0c479a` |
| 5 | `match-betterspades-look` | 🟢 playtests 5.1, 5.2 | `a33dcc4`, `e875b00` |
| 6 | `add-ledge-grab` | 🟢 playtest 2.3 | `9cce1ee`, `e875b00`, `ed61034`, `2c9956f` |
| 7 | `support-large-maps` | 🟢 playtests 7.1, 7.2 | `1549ffd` |
| 8 | `add-falling-blocks` | 🟢 playtest 4.1 | `89719fe` |
| 9 | `aos-water` | 🟢 playtest 4.1 | `ed61034` |
| 10 | `fit-mesh-budget` | 🟢 playtest 5.1 | `57fbe02`, `ed61034`, `1e35e57` |
| 11 | `bake-chunk-meshes` | 🟢 playtests 4.2, 4.3 | `41cf634`, `6a75524`, `3576dc4` |
| 12 | `support-high-frame-rates` | 🟢 playtest 4.1 | `d0c479a` |
| 13 | `add-minimap-and-scoreboard` | 🗓️ | — |
| 14 | `add-asset-pipeline` | 🗓️ | — |
| 15 | `add-touch-controls` | 🛠️ controls and test build done; phone test 3.2 next | not committed |
| 16 | `choose-team-and-spawn-spots` | 🟢 online check 4.2 | not committed |

## 1. `define-core-foundation` (2026-10-16, archived 2026-10-17)

**Why:** nothing was defined yet. Weapons, tools and modes all depend on one agreed baseline: the world scale, water, the map file, movement, networking, and how the client runs.

**What:** a Rust + WebAssembly prototype:
- 0.5 m blocks in meters;
- the `.wsmap` format with a content hash, and the `.vxl` importer (2 × 2 × 2 upscaling);
- AoS 0.75 movement in meters, deterministic at 60 Hz;
- an authoritative server with prediction and reconciliation;
- browser and native clients.

The comparison with AoS behind its decisions is `docs/reference/betterspades-vs-webspades.md`.

## 2. `add-tools-and-weapons` (archived 2026-10-17)

**Why:** players could walk but not dig, build or shoot, which is what AoS is about.

**What:** the AoS 0.75 tool set (spade, blocks, rifle, SMG, shotgun) with piqueserver's damage tables, health, death and respawn, spawn protection, block damage, and two teams.

## 3. `pivot-to-roblox` (2026-10-17, archived 2026-10-24)

**Why:** running our own game means hosting, matchmaking, payments and servers before the game is even fun. Roblox provides all of that. Switching was cheapest while only the foundation and the first weapons existed.

**What:**
- **Project:** a Rojo project; game rules in shared pure Luau, tested with Lune; Roblox remotes carrying binary buffers.
- **World:** an editable-mesh renderer with baked BetterSpades shading, and map packages in the place.
- **Prototype:** frozen under the git tag `rust-prototype`.

**Lessons:** Roblox's editable-mesh budget turned out to be undocumented. The first Studio probe (`c726ec4`) found 8 dynamic meshes at most, which led to fixed-size chunk meshes (`57fbe02`) and later to `fit-mesh-budget` and `bake-chunk-meshes`.

## 4. `refine-tools-and-add-grenades` (2026-10-17, built)

**Why:** the first playtest showed:
- the spade's 3 m column dig was too strong, and it couldn't work at 0.5 m;
- 100 small units felt like few blocks;
- nobody could see where a block would go;
- grenades were missing, and testing needed a god mode.

**What:**
- **Spade:** left hits the 1 m cube (two hits), right carves 0.5 m.
- **Blocks:** a stock of 64 blocks of 1 m; ghost and spade previews.
- **Grenades:** AoS grenades (cook, throw, bounce, 4096 / d² damage).
- **Game menu** (F1) and **god mode**, which Studio playtests start with (`c9fee35`).

Added later in this change:
- no shooting or aiming while running (`2c9956f`);
- rough, random craters at 0.5 m instead of AoS's cube (`6934c31`);
- **war mode** (H): every bullet explodes like a grenade, for testing destruction (`d0c479a`).

**Open:** 4.2, a Studio playtest of the spade, previews, stock, grenades, and god and war mode.

## 5. `match-betterspades-look` (2026-10-17, built)

**Why:** next to BetterSpades screenshots the game didn't look or feel right:
- the guns were off;
- the spade had no animations;
- players were plain boxes;
- without a third-person view you couldn't check your own animations.

**What:**
- **Shading and lighting:** BetterSpades face shading, corner shading and sun shadow baked into vertex colours; flat lighting.
- **Fog:** linear fog matching BetterSpades' EXP2 curve.
- **Field of view:** 70°, 43° while aiming.
- **Models:** our own blocky tool models placed and animated like BetterSpades; blocky team-coloured player models with poses.
- **Third person** (F5).

**Open:** 5.1, comparing side by side with the screenshots; 5.2, checking the poses in third person.

## 6. `add-ledge-grab` (2026-10-17 as `add-swimming-and-ledge-grab`, built)

**Why:** getting onto walls and quays felt stuck, because a jump reaches 1.6 m and nothing more.

**What:**
- **Grab:** C grabs ledges in reach while in the air; you hang without moving or using tools.
- **Climb:** holding W climbs over 0.5 s; releasing W pauses (`2c9956f`).
- **Let go:** crouch or C lets go.
- **Dropped:** the swimming and floating half went away with `aos-water`.

**Open:** 2.3, a Studio playtest on walls and the testbed quay.

## 7. `support-large-maps` (2026-10-24, built)

**Why:** maps were limited to about 512 m. Every player stored the whole world at 4 bytes per 1 m cell (Mesa 84 MB, a 2 km map over 1 GB), the whole package was replicated on join, and positions only reached 1024 m.

**What:**
- **World storage:** sparse 16 m chunks (uniform, layered or dense) and half-meter detail only where needed. Mesa dropped to 2.9 MB.
- **Package v2:** regions in the game's chunk encoding, plus an overview image.
- **Streaming:** players stream 64 m regions within 200 m, drop them beyond 264 m, and order block changes against snapshots by tick. Movement waits for the ground within 32 m.
- **Positions** scale with the map (1/32 m at 2 km).
- **Test map:** the generated CC0 2 km map.

**Open:** 7.1 and 7.2, Studio playtests on the testbed, Mesa and the 2 km map.

## 8. `add-falling-blocks` (2026-10-24, built)

**Why:** in AoS, structures cut loose from the ground fall. Without that, floating bridges and towers stayed, and undermining a fort did nothing.

**What:**
- **Server:** a bounded support search (lowest node first, chunk shortcuts, 20 000 steps per group, 40 000 per tick) finds groups cut off from the floor, removes them without refunds, and announces them (`SV_COLLAPSE`).
- **Clients:** they draw each group as a falling piece that breaks into debris.

**Open:** 4.1, a Studio playtest (bridge, tower, floating platform, half-meter hanging wall).

## 9. `aos-water` (2026-10-24, built)

**Why:** deep water (swimming, floating, diving, 3 m under every imported map) made the game more complex than AoS. On Mesa it also produced 241 000 hidden faces, more than half of what the view needed.

**What:** water works as in AoS:
- the indestructible bottom layer is the sea, drawn as water where uncovered;
- wading slows you to two thirds;
- no swimming, flooding or underwater view.

The importer turns AoS's water layer into the floor, so maps are 64 m tall.

**Open:** 4.1, a Studio playtest of wading and digging down to the sea.

## 10. `fit-mesh-budget` (2026-10-24, built)

**Why:** on Mesa the world showed as scattered pieces. The client's editable-mesh budget (about 70 000 triangles) filled up, and the view shrank to 36 m, while the view needed 487 000 triangles.

**What:**
- **Measurements:** the budget, by Studio probe.
- **Merging:** lossless merging of faces.
- **Fewer builds at once** as the budget fills.
- **View distance:** the fog end, 110 m.
- **Detail where you look:** chunks ranked near the player and toward the view, within a learned capacity, with the rest drawn as distant terrain boxes.

Together with `aos-water`, Mesa's view went from 487 000 to 75 000 triangles.

**Now:** since `bake-chunk-meshes`, the ranking and capacity only apply if baking fails. The boxes remain as placeholders while chunks load.

**Open:** 5.1, a Studio playtest. Its "detail ahead, boxes elsewhere" part is superseded by baking; the merged-face cracks and build speed are still worth checking.

## 11. `bake-chunk-meshes` (2026-10-25, built)

**Why:** even after merging, the budget limited the view. Mesa needs 75 000 triangles, craters add more, and a playtest logged about 260 refused meshes and 250–300 columns drawn as boxes, which hide trenches and holes at range.

**What:**
- **Baking:** chunks nobody changed in 8 s are baked into static content (`CreateDataModelContentAsync`, Roblox, May 2026), which takes nothing from the budget.
- **Recent edits stay instant:** changed chunks stay editable, then get baked.
- **Parking:** chunks leaving the view are parked, so they're never baked twice.
- **Flicker fix** (`3576dc4`): replaced parts stay 3 frames, because a baked part is drawn one frame late. That frame was the whole-chunk flicker during destruction; measured 6 of 6 swaps flickering before, 0 of 12 after.
- **Options doc:** the other options were compared and kept in `docs/improvements/view-distance-options.md`.

**Result:** on Mesa the whole view is in detail in every direction, with no budget errors.

**Open:** 4.2 (holes show at once, then get baked) and 4.3 (walking away on the 2 km map and back, session storage size).

## 12. `support-high-frame-rates` (2026-10-25, built)

**Why:** players on Windows can raise Roblox's frame-rate cap to 240, but the own player still moved in 60 Hz steps, and fixed mesh-building budgets ate most of a 240 fps frame.

**What:**
- **Drawing between steps:** the own player is drawn between the last two 60 Hz steps.
- **Budgets:** per-frame build budgets follow the frame time.
- **Where the setting is:** games can't change the cap, so the game menu says where to raise it.

**Open:** 4.1, a Studio playtest at 144 or 240 fps.

## 13. `add-minimap-and-scoreboard` (2026-10-24, planned)

**Why:** BetterSpades shows a minimap and players rely on it, which matters even more on 2 km maps. Tab should show the scoreboard.

**Plan:**
- **Minimap and full map:** a minimap and full map built from the package overview and live top colours, with sector labels, teammate dots and markers.
- **Scoreboard:** scores and pings every second.

## 14. `add-asset-pipeline` (2026-10-16, planned)

**Why:** models, sounds and images need modern formats we can edit, and every shipped asset must be one we have the rights to.

**Plan:**
- **Licences:** an asset manifest with a licence for every file.
- **Converters:** `.kv6` → MagicaVoxel `.vox` (built as Parts in the game), `.wav` → Ogg, and images → PNG.

## 15. `add-touch-controls` (2026-12-31, in progress)

**Why:** most Roblox sessions are on phones, and the game only reads keys and a mouse.

**Plan:**
- **Touch controls:** stick, look by dragging, buttons, tool bar and palette, driving the same actions as keys (built).
- **Touch layout:** menus, health and ammo fit a phone held sideways (built).
- **Phone test build:** `test.project.json` adds a stats panel; one screenshot shows how a phone copes (built).
- **Graphics for phones** from what the test shows, then mobile and tablet switched on for the public game.

**Open:** 3.2, the test build on the owner's phone, and everything after it.

## 16. `choose-team-and-spawn-spots` (2026-12-31, built)

**Why:** players were put on a team without being asked, and on Mesa both teams always spawned on one spot at the bottom of the river. Mesa has no spawn areas, and since `aos-water` the search for dry ground accepted the river bed.

**What:**
- **Team screen on joining:** the player spawns after choosing Blue or Green.
- **Spawn spots:** a random good spot in the team's area each time: dry, open, on the ground, away from enemies.
- **Areas:** Mesa's are in `GameConfig.spawnAreas`, one on each team's bank.

**Live** in the public game since 2026-12-31.

**Open:** 4.2, several real players on both teams.
