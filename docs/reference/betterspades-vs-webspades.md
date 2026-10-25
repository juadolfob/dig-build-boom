# BetterSpades vs WebSpades — spec comparison

Reference: BetterSpades `standalone` branch (shallow clone, Oct 2026), GPL-3.0. Values were read from the source and are cited by file so they can be rechecked. No code was copied.
WebSpades side: change `define-core-foundation` (not yet archived).

**Unit conversion.** AoS works in blocks of 1 m. In BetterSpades, velocities are in "blocks per 1/32 s" (`pos += v * dt * 32`). Values marked *(derived)* were simulated from the constants at the 60 Hz tick BetterSpades uses for physics.

**Status key**

| Status | Meaning |
|---|---|
| ✅ Same | WebSpades matches AoS in meters |
| 🔀 By design | Deliberately different (0.5 m blocks, browser, server authority) |
| ⚠️ Conflict | Our spec contradicts AoS behaviour in a way that probably is **not** intended |
| ❓ Gap | AoS defines it, our specs don't yet |
| ⏳ Later | Out of scope for `define-core-foundation`; needs its own change |

---

## 1. World and voxels

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Block edge | 1 m | 0.5 m | 🔀 By design |
| Map size (blocks) | 512 × 512 × 64 (`map.c`) | 1024 × 1024 × 128 default, any multiple of 32 | 🔀 By design (same meters) |
| Map size (meters) | 512 × 512 × 64 m | 512 × 512 × 64 m | ✅ Same |
| Vertical axis | Protocol: z down (0 = top). Renderer: y up (`63 - z` everywhere) | +Z up, one convention everywhere | 🔀 By design |
| Block contents | Air or solid + 24-bit colour | Air or solid + 24-bit RGB | ✅ Same |
| Block health | 100 HP per block, damage stored separately, cracks fade after 10 s (`map.c` `map_damage`) | Not specified | ❓ Gap (needed for digging and shooting blocks) |
| Indestructible bottom | Bottom **2 layers = 2 m** (destroy only if `y > 1`; this is the water layer) | Bottom **2 layers = 1 m** | ⚠️ Conflict: imported maps would have a breakable half of the water/floor. Use **1 m in AoS = 2 m (4 blocks)** |
| Water | Bottom layer is water: wading at `z > 61`, ×6 friction, separate sounds, grenades splash (`player.c`, `grenade.c`) | The indestructible floor is the sea; wading within 0.5 m of it with friction 6 (`aos-water`); no sounds yet | ✅ Same (sounds later) |
| Outside the map horizontally | Solid (`player_clipbox`) | Solid | ✅ Same |
| Above the map | Air | Air | ✅ Same |
| Below the map | Solid | Solid | ✅ Same |
| Placed-block colour | Player's colour XOR random `0x070707` jitter, for texture (`map_placedblock_color`) | Exact colour | ❓ Gap: decide whether to keep the jitter |
| Colour of newly exposed dirt | Depth-based dirt gradient with noise (`map_dirt_color`) | Import: nearest coloured voxel above, else a default | 🔀 Different. Consider the AoS gradient as the default |
| Storage | libvxl run-length columns | 32³ chunks, uniform/dense | 🔀 By design |
| Max world size | Hard-coded 512 × 512 × 64 | Any multiple of 32 | 🔀 By design |

## 2. Map loading

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Source format | `.vxl` 512 × 512 × 64 | Imports the same `.vxl` | ✅ Same input |
| Delivery | Whole map as one zlib stream after joining (`PACKET_MAPSTART`/`MAPCHUNK`) | Chunk by chunk, nearest first, empty chunks skipped | 🔀 By design |
| When you can play | Only after the whole map arrives | After chunks within 32 m of spawn arrive | 🔀 By design |
| Map cache | Cached in `cache/<crc32>.vxl`; client tells the server it has it (`PACKET_MAPCACHED`) | Not specified | ❓ Gap. With 8× the data, caching by hash matters even more |
| Map editing at runtime | Server-side only | Not specified | ⏳ Later |

## 3. Player body and movement

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Physics tick | Fixed 1/60 s (`main.c` `PHYSICS_STEP_TIME`) | Fixed 1/60 s | ✅ Same |
| Determinism | Not a goal (float `pow`, `sqrt`; client only) | Bit-identical on native and wasm | 🔀 By design (server authority needs it) |
| Footprint | 0.9 × 0.9 m (±0.45) | 0.9 × 0.9 m | ✅ Same |
| Standing height | 2.7 m (0.45 above eye, 2.25 below) | 2.7 m | ✅ Same |
| Crouched height | 1.8 m (eye 1.35 above feet) | 1.8 m | ✅ Same |
| Eye height | 2.25 m standing, 1.35 m crouched | Not specified | ❓ Gap |
| Movement model | Acceleration + friction: `v += dir·dt·k`, ground `v /= 1 + 4dt` | Fixed "speeds" only | ❓ Gap: spec should describe acceleration and friction, or the feel changes |
| Walk speed | **8.0 m/s** *(derived)* | Tuning value TBD | ❓ Fill in |
| Sprint | ×1.3 → **10.4 m/s** *(derived)* | Tuning value TBD | ❓ Fill in |
| Crouch | ×0.3 → **2.4 m/s** *(derived)* | Tuning value TBD | ❓ Fill in |
| Sneak / aiming down sights | ×0.5 → **4.0 m/s** (`sneak` key or right mouse with gun) | Not specified | ❓ Gap |
| Air control | ×0.1 acceleration in the air, no ground friction | Not specified | ❓ Gap |
| Diagonal | Acceleration × 0.7071 | No faster than straight | ✅ Same intent |
| Gravity | +1 per s in AoS velocity units = **32 m/s²** with drag `v /= 1 + dt` | Tuning value TBD | ❓ Fill in |
| Terminal fall speed | **32 m/s** *(derived)* | Not specified | ❓ Gap |
| Jump | Vertical velocity 0.36 → peak **≈ 1.6 m** *(derived)* | Scenario uses 1.0 m | ⚠️ Conflict: use 1.6 m to match AoS |
| Jump only when grounded | Yes | Yes | ✅ Same |
| Step-up height | 1 block = **1 m** | 1.0 m (2 blocks) | ✅ Same in meters |
| Step-up conditions | Only when **not crouching, not sprinting, and not looking steeply down** (`orientation.z < 0.5`) | Any grounded player | ⚠️ Conflict: AoS's limits stop accidental climbing while sprinting or building. Copy them, or decide not to on purpose |
| Step-up side effects | Halves horizontal speed; eye eases up over 0.25 s | Not specified | ❓ Gap |
| Uncrouch | Blocked by the ceiling; **in the air, uncrouching lowers the feet instead** (crouch-jump trick) | Blocked by the ceiling only | ❓ Gap: the crouch-jump trick is part of AoS movement |
| Landing slowdown | Speed halved when landing above ~7.7 m/s (fall > ~1.2 m) *(derived)* | Not specified | ❓ Gap |
| Fall damage | Starts at ~18.6 m/s (≈ 9.6 m drop); damage `(v − 0.58)² × 4096`: 10 m ≈ 1, 15 m ≈ 41, 20 m ≈ 113 *(derived)* | Movement reports impact speed; damage not specified | ⏳ Later (health/combat change) |
| Dead body | Small box (0.7 × 0.15 × 0.7) that bounces at ×0.36 | Not specified | ⏳ Later |

## 4. Tools: spade, blocks, grenades

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Tools | Spade, block, gun, grenade | — | ⏳ Later |
| Spade left click | 50 damage per hit, every 0.2 s; a block breaks in 2 hits; reach 4 m | — | ⏳ Later. With 0.5 m blocks, decide the dig area per hit (e.g. 2 × 2 × 2) |
| Spade right click | Digs 3 blocks in a vertical line, every 1.0 s, reach 4 m | — | ⏳ Later |
| Spade vs player | Hit type `SPADE` | — | ⏳ Later |
| Block stock | 50; +1 back per block dug | — | ⏳ Later. Rebalance for 8× smaller blocks |
| Build reach | 5 m (`main.c`) | — | ⏳ Later |
| Build rules | Not in the floor layers; not inside your own head or body | — | ⏳ Later |
| Block line | Drag to place a line (`PACKET_BLOCKLINE`) | — | ⏳ Later |
| Grenades | 3; fuse 3 s, starts on click (cooking) | — | ⏳ Later |
| Grenade physics | Gravity 32 m/s², no drag, bounces ×0.36 per axis | — | ⏳ Later |
| Grenade at map edge | Wraps around to the other side (quirk) | — | ⏳ Later (don't copy) |

## 5. Weapons

All from `weapon.c`. Damage to players is decided by the server (piqueserver), not the client, so it isn't listed.

| Item | Rifle | SMG | Shotgun | WebSpades |
|---|---|---|---|---|
| Time between shots | 0.5 s | 0.1 s | 1.0 s | ⏳ Later |
| Magazine / reserve | 10 / 50 | 30 / 120 | 6 / 48 | ⏳ Later |
| Reload | 2.5 s | 2.5 s | 0.5 s per shell | ⏳ Later |
| Block damage | 50 | 34 | 20 per pellet | ⏳ Later |
| Spread | 0.006 | 0.012 | 0.024 | ⏳ Later |
| Spread modifiers | ×0.5 aiming; ×0.5 crouched (not shotgun) | same | same | ⏳ Later |
| Vertical / horizontal recoil | 0.05 / 0.0001 | 0.0125 / 0.00005 | 0.1 / 0.0002 | ⏳ Later |
| Hit zones | Head, torso, arms, legs | same | same | ⏳ Later |
| Hit detection | **Client decides** and sends `PACKET_HIT` | | | 🔀 Planned: server checks hits with lag compensation |

## 6. Falling blocks

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Detection | After a block is removed, flood fill from its neighbours; groups not connected to the ground layers fall (`map_update_physics`) | Non-goal | ⏳ Later |
| Where it runs | Client worker thread (visual); the server removes the blocks | — | ⏳ Later. Must be server-authoritative and incremental (8× more cells) |
| Visual | Group falls as one rotating mesh, bounces ×0.85, turns into particles | — | ⏳ Later |

## 7. Networking

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Transport | ENet over UDP, 1 channel; client sends everything reliable | WebSocket (TCP), binary frames | 🔀 By design (browsers have no UDP) |
| Version handshake | Version in ENet connect data: 0.75 = 3, 0.76 = 4; extra `VERSIONGET`/`EXTINFO` | `hello` with protocol version, then welcome or rejection | 🔀 By design |
| Message format | 1-byte id + packed C struct | 1-byte type + postcard payload, ≤ 1 MiB | 🔀 By design |
| Who decides position | **Client**. Sends position at most once per second (if moved > 0.01); orientation up to 120 Hz; the server mostly trusts it | **Server**. Client sends inputs per tick, server corrects | 🔀 By design (no speed or teleport cheats) |
| Inputs sent | Key bitfield (`INPUTDATA`) and fire/aim (`WEAPONINPUT`), only when changed | Per-tick inputs with sequence numbers, last 3 repeated | 🔀 By design |
| Other players | `WORLDUPDATE` with every player's position and orientation, rate set by the server | ≥ 20 Hz (30 Hz planned), interpolated | 🔀 By design |
| Prediction / correction | Local player simulated freely; no correction step | Prediction + correction smoothed over ≤ 100 ms | 🔀 By design |
| Block changes | `BLOCKACTION` (build/destroy/spade/grenade), `BLOCKLINE` | Ordered broadcast of accepted changes | ✅ Same idea, different encoding |
| Max players | 32 in the protocol; client array allows 256 | Not specified | ❓ Gap |
| Name rules | Fixed-size name field | 1–20 characters, unique, no control characters | 🔀 By design |
| Timeout / keep-alive | ENet built-in | 10 s timeout, ≥ 1 message/s | 🔀 By design |
| Server list | HTTP master server list (`http.c`, `ping.c`) | Not specified | ❓ Gap (join links via `?server=` only) |

## 8. Game rules and HUD

| Item | BetterSpades / AoS 0.75 | WebSpades spec | Status |
|---|---|---|---|
| Teams | 2 teams + spectator | — | ⏳ Later |
| Modes | CTF and Territory Control | — | ⏳ Later (assumed same modes) |
| Class / weapon choice | Team-select and gun-select screens | — | ⏳ Later |
| Restock | `PACKET_RESTOCK` (ammo, blocks, grenades refilled) | — | ⏳ Later |
| Kill types | Weapon, headshot, melee, grenade, fall, team change, class change | — | ⏳ Later |
| Chat | All, team, plus system/big/info/warning/error messages | — | ⏳ Later |
| Fog colour | Set by the server (`PACKET_FOGCOLOR`), default sky blue | Not specified | ❓ Gap |
| Spectating | Free camera and follow-player modes | Open question in design.md | ❓ Gap |
| Minimap | Built from chunk top colours | — | ⏳ Later |

## 9. Client, rendering, platform

| Item | BetterSpades | WebSpades spec | Status |
|---|---|---|---|
| Platforms | Windows, Linux, macOS, Haiku; runs on very old hardware | Browser (WASM) + Windows/Linux/macOS native | 🔀 By design |
| Graphics API | OpenGL 1.1 / ES; GLFW or SDL | WebGPU, falling back to WebGL2 | 🔀 By design |
| Render chunks | 16 × 16 full-height columns, built on up to 16 worker threads | 32³ chunks, meshed in a Web Worker | 🔀 By design |
| Meshing | Greedy (optional) or simple with ambient occlusion | Greedy | ✅ Similar. AO is a ❓ Gap |
| Lighting | Simple sun shading (`map_sunblock`) + fixed per-face brightness | Not specified | ❓ Gap |
| View distance | 128 m default, fog at the end | Not specified | ❓ Gap (affects how much world must be meshed) |
| Field of view | 70° default, up to 100° | Not specified | ❓ Gap |
| Mouse | Captured; sensitivity setting | Pointer lock, Escape releases it | ✅ Same intent |
| Settings | `config.ini`, in-game settings menu, rebindable keys | Not specified | ❓ Gap |
| Audio | OpenAL 3D sound, `.wav` | Not specified | ❓ Gap (Web Audio needed) |
| Assets | Downloads original AoS assets (copyright unclear) | Not specified | ❓ Gap: we need our own assets |

---

## Proposed fixes to `define-core-foundation`

Conflicts, which should be fixed before implementing:
1. **Indestructible floor:** 1 m → **2 m (block layers 0–3)**, so the water/floor of imported maps stays unbreakable.
2. **Jump height:** scenario 1.0 m → **1.6 m**.
3. **Step-up:** add AoS's conditions (not crouching, not sprinting, not looking steeply down), the speed halving, and the 0.25 s eye easing. Or record a decision not to.

Gaps that belong in this change because they are movement or world basics:
4. Movement model: acceleration + ground/air/water friction, with initial values walk 8.0, sprint 10.4, sneak/aim 4.0, crouch 2.4 m/s, air control ×0.1, gravity 32 m/s², terminal fall 32 m/s.
5. Eye heights: 2.25 m standing, 1.35 m crouched.
6. Uncrouching in the air lowers the feet (crouch-jump).
7. Landing slowdown.
8. Water: the bottom layer counts as water, with wading friction.
9. Map caching by content hash on the client.

Things for later changes: tools and building, weapons, grenades, falling blocks, game modes, HUD, audio, rendering settings (view distance, FOV, fog, AO).
