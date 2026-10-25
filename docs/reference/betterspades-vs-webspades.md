# BetterSpades vs WebSpades — comparison

Reference: BetterSpades `standalone` branch (shallow clone, Oct 2026), GPL-3.0. Values were read from the source and are cited by file so they can be rechecked. No code was copied.

WebSpades side: the Roblox game as of 2026-10-25 (`openspec/specs/`). The first version of this comparison was made against `define-core-foundation` (the Rust prototype, 2026-10-16); the fixes it proposed are listed at the end with what became of them.

**Unit conversion.** AoS works in blocks of 1 m. In BetterSpades, velocities are in "blocks per 1/32 s" (`pos += v * dt * 32`). Values marked *(derived)* were simulated from the constants at the 60 Hz tick BetterSpades uses for physics.

**Status key**

| Status | Meaning |
|---|---|
| ✅ Same | WebSpades matches AoS in meters |
| 🔀 By design | Deliberately different (0.5 m blocks, Roblox, server authority); the decision is in `docs/decisions.md` |
| ❓ Gap | AoS has it, WebSpades doesn't yet |
| 🗓️ Planned | Specified in an open change, not built |

## 1. World and voxels

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Block edge | 1 m | 0.5 m | 🔀 By design (D1) |
| Map size (blocks) | 512 × 512 × 64 (`map.c`) | 1024 × 1024 × 128 default; up to 4096 × 4096 × 256, multiples of 32 | 🔀 By design (same meters for AoS maps) |
| Map size (meters) | 512 × 512 × 64 m | 512 × 512 × 64 m for imported maps; up to 2048 × 2048 × 128 m | ✅ Same, and bigger maps (D2) |
| Vertical axis | Protocol: z down (0 = top). Renderer: y up (`63 - z` everywhere) | +Z up in the simulation; converted to Roblox's +Y up only for drawing | 🔀 By design |
| Block contents | Air or solid + 24-bit colour | Air or solid + 24-bit RGB | ✅ Same |
| Block health | 100 HP per block, damage stored separately, cracks fade after 10 s (`map.c` `map_damage`) | 100 HP, fades after 10 s, damaged blocks drawn darker | ✅ Same |
| Indestructible bottom | Bottom **2 layers = 2 m** (destroy only if `y > 1`; the lowest is the water layer) | The water layer becomes the 1 m indestructible floor (the sea); the layer above it can be dug, so you can dig down to the sea | 🔀 By design (D7, D8) |
| Water | Bottom layer is water: wading at `z > 61`, ×6 friction, separate sounds, grenades splash (`player.c`, `grenade.c`) | The floor is the sea, drawn as water where uncovered; wading within 0.5 m of it with friction 6; no sounds or splashes yet | ✅ Same (sounds ❓) |
| Outside the map horizontally | Solid (`player_clipbox`) | Solid | ✅ Same |
| Above the map | Air | Air | ✅ Same |
| Below the map | Solid | Solid | ✅ Same |
| Placed-block colour | Player's colour XOR random `0x070707` jitter, for texture (`map_placedblock_color`) | Exact colour | ❓ Gap: decide whether to keep the jitter |
| Colour of hidden dirt | Depth-based dirt gradient with noise (`map_dirt_color`) | The importer gives hidden voxels a depth-based dirt colour with noise | ✅ Same idea |
| Storage | libvxl run-length columns | Sparse 16 m chunks: uniform, layered or dense, half-meter detail only where needed | 🔀 By design (P6) |

## 2. Map loading

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Source format | `.vxl` 512 × 512 × 64 | Imports the same `.vxl` (plus generated maps) | ✅ Same input |
| Delivery | Whole map as one zlib stream after joining (`PACKET_MAPSTART`/`MAPCHUNK`) | The package ships in the place; the server streams 64 m regions within 200 m, nearest first, each with every edit so far | 🔀 By design (N6) |
| When you can play | Only after the whole map arrives | Once the regions within 32 m of the player arrive | 🔀 By design |
| Map cache | Cached in `cache/<crc32>.vxl`; client tells the server it has it (`PACKET_MAPCACHED`) | Not needed: the map comes with the place, and regions are streamed | 🔀 By design |
| Map editing at runtime | Server-side only | Every edit is decided by the server | ✅ Same |

## 3. Player body and movement

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Physics tick | Fixed 1/60 s (`main.c` `PHYSICS_STEP_TIME`) | Fixed 1/60 s | ✅ Same |
| Determinism | Not a goal (float `pow`, `sqrt`; client only) | Bit-identical on server and client (shared Luau) | 🔀 By design (server authority needs it) |
| Footprint | 0.9 × 0.9 m (±0.45) | 0.9 × 0.9 m | ✅ Same |
| Standing height | 2.7 m (0.45 above eye, 2.25 below) | 2.7 m | ✅ Same |
| Crouched height | 1.8 m (eye 1.35 above feet) | 1.8 m | ✅ Same |
| Eye height | 2.25 m standing, 1.35 m crouched | 2.25 m / 1.35 m | ✅ Same |
| Movement model | Acceleration + friction: `v += dir·dt·k`, ground `v /= 1 + 4dt` | The same, forward along the full view direction | ✅ Same |
| Walk speed | **8.0 m/s** *(derived)* | 8.0 m/s | ✅ Same |
| Sprint | ×1.3 → **10.4 m/s** *(derived)* | 10.4 m/s | ✅ Same |
| Crouch | ×0.3 → **2.4 m/s** *(derived)* | 2.4 m/s | ✅ Same |
| Sneak / aiming down sights | ×0.5 → **4.0 m/s** (`sneak` key or right mouse with gun) | 4.0 m/s | ✅ Same |
| Air control | ×0.1 acceleration in the air, no ground friction | ×0.1, air friction 1/s | ✅ Same |
| Diagonal | Acceleration × 0.7071 | × 1/√2 | ✅ Same |
| Gravity | +1 per s in AoS velocity units = **32 m/s²** with drag `v /= 1 + dt` | 32 m/s² with the same drag | ✅ Same |
| Terminal fall speed | **32 m/s** *(derived)* | 32 m/s | ✅ Same |
| Jump | Vertical velocity 0.36 → peak **≈ 1.6 m** *(derived)* | 11.52 m/s → about 1.6 m | ✅ Same |
| Jump only when grounded | Yes | Yes | ✅ Same |
| Step-up height | 1 block = **1 m** | 0.5 m always; 1.0 m when not crouched | ✅ Same in meters, plus half-meter steps |
| Step-up conditions | Only when **not crouching, not sprinting, and not looking steeply down** (`orientation.z < 0.5`) | Only when not crouching | 🔀 By design (D4) |
| Step-up side effects | Halves horizontal speed; eye eases up over 0.25 s | The same | ✅ Same |
| Uncrouch | Blocked by the ceiling; **in the air, uncrouching lowers the feet instead** (crouch-jump trick) | The same | ✅ Same |
| Landing slowdown | Speed halved when landing above ~7.7 m/s (fall > ~1.2 m) *(derived)* | Above 7.68 m/s | ✅ Same |
| Fall damage | Starts at ~18.6 m/s (≈ 9.6 m drop); damage `(v − 0.58)² × 4096`: 10 m ≈ 1, 15 m ≈ 41, 20 m ≈ 113 *(derived)* | 4 × (v − 18.56)² above 18.56 m/s | ✅ Same |
| Ledges | No ledge grab | C grabs ledges in reach; holding W climbs | 🔀 Added (D20) |
| Dead body | Small box (0.7 × 0.15 × 0.7) that bounces at ×0.36 | The player model lies flat | 🔀 Simpler |

## 4. Tools: spade, blocks, grenades

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Tools | Spade, block, gun, grenade | Spade, blocks, gun, grenades (keys 1–4) | ✅ Same |
| Spade left click | 50 damage per hit, every 0.2 s; a block breaks in 2 hits; reach 4 m | 50 damage to each block of the aimed 1 m cube, every 0.2 s; breaks in 2 hits; reach 4 m | ✅ Same in meters |
| Spade right click | Digs 3 blocks in a vertical line, every 1.0 s, reach 4 m | Carves one 0.5 m block every 0.2 s | 🔀 By design (D15: the column dig was too strong) |
| Spade vs player | Hit type `SPADE` | 100 damage (piqueserver), one hit kills | ✅ Same |
| Block stock | 50; +1 back per block dug | 64 blocks of 1 m (512 half-meter units); units back per block dug | 🔀 By design (D14) |
| Build reach | 5 m (`main.c`) | 5 m | ✅ Same |
| Build rules | Not in the floor layers; not inside your own head or body | Not in the floor, not inside any player, not outside the world; previews show what would be placed | ✅ Same, plus previews (D21) |
| Block line | Drag to place a line (`PACKET_BLOCKLINE`) | Not yet | ❓ Gap |
| Grenades | 3; fuse 3 s, starts on click (cooking) | The same | ✅ Same |
| Grenade physics | Gravity 32 m/s², no drag, bounces ×0.36 per axis | The same | ✅ Same |
| Grenade damage | 4096 / d², server-side | 4096 / d², at most 100, within 16 m, line of sight | ✅ Same |
| Grenade crater | 3 × 3 × 3 blocks | A rough ball at 0.5 m, random per grenade, about the same volume on average | 🔀 By design (D17) |
| Grenade at map edge | Wraps around to the other side (quirk) | Doesn't wrap | 🔀 Quirk not copied |

## 5. Weapons

All from `weapon.c`; damage per zone from piqueserver, which decides it on the server.

| Item | Rifle | SMG | Shotgun | WebSpades |
|---|---|---|---|---|
| Time between shots | 0.5 s | 0.1 s | 1.0 s | ✅ Same |
| Magazine / reserve | 10 / 50 | 30 / 120 | 6 / 48 | ✅ Same |
| Reload | 2.5 s | 2.5 s | 0.5 s per shell | ✅ Same |
| Block damage | 50 | 34 | 20 per pellet | ✅ Same |
| Spread | 0.006 | 0.012 | 0.024 | ✅ Same |
| Spread modifiers | ×0.5 aiming; ×0.5 crouched (not shotgun) | same | same | ✅ Same |
| Vertical / horizontal recoil | 0.05 / 0.0001 | 0.0125 / 0.00005 | 0.1 / 0.0002 | ✅ Same |
| Hit zones | Head, torso, arms, legs | same | same | ✅ Same (damage 100/49/33/33, 75/29/18/18, 37/27/16/16 per pellet) |
| Hit detection | **Client decides** and sends `PACKET_HIT` | | | 🔀 The server decides, rewinding up to 250 ms |
| Shooting while running | Allowed | | | 🔀 Not while running (D22) |

## 6. Falling blocks

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Detection | After a block is removed, flood fill from its neighbours; groups not connected to the ground layers fall (`map_update_physics`) | The same rule, decided per 0.5 m block where cells are split | ✅ Same |
| Where it runs | Client worker thread (visual); the server removes the blocks | The server, with a bounded search (20 000 steps per group, 40 000 per tick); clients only draw | 🔀 By design (D11) |
| Visual | Group falls as one rotating mesh, bounces ×0.85, turns into particles | Group falls as one piece with a slight tumble and breaks into debris on landing | ✅ Similar |

## 7. Networking

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Transport | ENet over UDP, 1 channel; client sends everything reliable | Roblox remotes: reliable events, plus unreliable events for inputs and states | 🔀 By design (N3) |
| Version handshake | Version in ENet connect data: 0.75 = 3, 0.76 = 4; extra `VERSIONGET`/`EXTINFO` | Roblox runs matching versions | 🔀 By design (N5) |
| Message format | 1-byte id + packed C struct | 1-byte type + binary buffer, one shared encoder | ✅ Same idea |
| Who decides position | **Client**. Sends position at most once per second (if moved > 0.01); orientation up to 120 Hz; the server mostly trusts it | **Server**. Client sends inputs per tick, predicts, and is corrected | 🔀 By design (N1) |
| Inputs sent | Key bitfield (`INPUTDATA`) and fire/aim (`WEAPONINPUT`), only when changed | 60 Hz frames with sequence numbers, the last 8 repeated in every message | 🔀 By design |
| Other players | `WORLDUPDATE` with every player's position and orientation, rate set by the server | 30 Hz, interpolated 100 ms behind; enemies beyond 136 m not sent | 🔀 By design (N11) |
| Prediction / correction | Local player simulated freely; no correction step | Prediction + replay, corrections blended over 0.1 s | 🔀 By design |
| Block changes | `BLOCKACTION` (build/destroy/spade/grenade), `BLOCKLINE` | Ordered, tick-tagged broadcast of accepted changes | ✅ Same idea |
| Max players | 32 in the protocol; client array allows 256 | Roblox server size: 32 by default, at most 64 | 🔀 By design (N4) |
| Names | Fixed-size name field | Roblox display names (usernames when two share one) | 🔀 By design (N9) |
| Server list | HTTP master server list (`http.c`, `ping.c`) | Roblox discovery and matchmaking | 🔀 By design (N7) |

## 8. Game rules and HUD

| Item | BetterSpades / AoS 0.75 | WebSpades | Status |
|---|---|---|---|
| Teams | 2 teams + spectator | Blue and Green; join the smaller team | ✅ Same (no spectator) |
| Modes | CTF and Territory Control | Team deathmatch only | ❓ Gap |
| Class / weapon choice | Team-select and gun-select screens | Team (`,`) and weapon (`.`) screens; the weapon applies on respawn | ✅ Same |
| Restock | `PACKET_RESTOCK` (ammo, blocks, grenades refilled) | Only on respawn | ❓ Gap (restocking at a base) |
| Kill types | Weapon, headshot, melee, grenade, fall, team change, class change | Weapon, headshot, spade, grenade, fall, team change | ✅ Same (no class change: weapons change on respawn) |
| Chat | All, team, plus system/big/info/warning/error messages | Roblox chat, plus server messages in the feed | 🔀 By design |
| Fog colour | Set by the server (`PACKET_FOGCOLOR`), default sky blue | From the map, changeable by the server, default #80E8FF | ✅ Same |
| Spectating | Free camera and follow-player modes | Not yet | ❓ Gap |
| Minimap | Built from chunk top colours | From the package overview and live top colours | 🗓️ Planned (`add-minimap-and-scoreboard`) |
| Scoreboard | Tab | Tab, with team scores and pings | 🗓️ Planned |

## 9. Client, rendering, platform

| Item | BetterSpades | WebSpades | Status |
|---|---|---|---|
| Platforms | Windows, Linux, macOS, Haiku; runs on very old hardware | The Roblox app (Windows, macOS; phones later) | 🔀 By design (P1) |
| Graphics API | OpenGL 1.1 / ES; GLFW or SDL | Roblox's renderer; chunk meshes from editable meshes, baked into static content once settled | 🔀 By design (P5, R2) |
| Render chunks | 16 × 16 full-height columns, built on up to 16 worker threads | 16 m chunks (32³ blocks), meshed on the main thread under a per-frame time budget | 🔀 By design |
| Meshing | Greedy (optional) or simple with ambient occlusion | Lossless merging that keeps the shading exactly | ✅ Similar (R1) |
| Ambient occlusion | Corner darkening by neighbours | The same rule, baked into vertex colours | ✅ Same |
| Lighting | Simple sun shading (`map_sunblock`) + fixed per-face brightness | The same, baked; flat Roblox lighting | ✅ Same |
| View distance | 128 m default, EXP2 fog at the end | Linear fog to 110 m, within 0.1 of the EXP2 curve (98 % fog at 128 m); everything in view drawn in detail | ✅ Same look (C1) |
| Field of view | 70° default, up to 100° | 70° default, 70–100°, 43° when aiming | ✅ Same |
| Frame rate | Not checked in the source | Roblox's setting, up to 240 fps on Windows; smooth above 60 fps | 🔀 By design (C11) |
| Mouse | Captured; sensitivity setting | Captured; sensitivity setting | ✅ Same |
| Settings | `config.ini`, in-game settings menu, rebindable keys | In-game menu (F1), rebindable keys, saved per Roblox account | ✅ Same |
| Audio | OpenAL 3D sound, `.wav` | Not yet | ❓ Gap (`add-asset-pipeline`) |
| Assets | Downloads original AoS assets (copyright unclear) | Our own blocky models; no AoS assets | 🔀 By design (C8, F2) |

---

## What became of the first comparison's fixes

The first version of this document proposed these fixes to `define-core-foundation`:

| # | Proposal | Outcome |
|---|---|---|
| 1 | Indestructible floor 1 m → 2 m | Not taken: the AoS water layer became the 1 m floor, the sea (`aos-water`), and digging down to it is allowed |
| 2 | Jump height 1.0 m → 1.6 m | ✅ Done |
| 3 | Step-up conditions, speed halving, 0.25 s eye easing | Speed halving and easing ✅; only crouching blocks the 1 m step (D4) |
| 4 | Acceleration and friction model with AoS values | ✅ Done |
| 5 | Eye heights | ✅ Done |
| 6 | Crouch-jump | ✅ Done |
| 7 | Landing slowdown | ✅ Done |
| 8 | Bottom layer counts as water, with wading friction | ✅ Done (`aos-water`) |
| 9 | Map caching by content hash | Replaced by shipping maps in the place and streaming regions (N6) |

Still open from the AoS feature set: game modes (CTF, Territory Control), restocking, block lines, spectating, placed-block colour jitter, audio, the minimap and the scoreboard.
