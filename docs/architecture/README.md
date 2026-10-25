# How WebSpades works

This folder explains how the game is built and why: the moving parts, how they fit together, and the reasoning and measurements behind them. The other documents answer different questions:

| Question | Where |
|---|---|
| What must the game do? (requirements with testable scenarios) | `openspec/specs/` |
| What was decided, in one line, and where is it specified? | [../decisions.md](../decisions.md) |
| What changed, when, and why? | [../changes.md](../changes.md) |
| How does it work, and why this way? | this folder |
| What could be better later? | [../improvements/](../improvements/README.md) |

| Page | What it covers |
|---|---|
| [world-and-maps.md](world-and-maps.md) | Scale and units, blocks, cells, chunks and regions, how the world is stored, the sea floor, map formats and tools |
| [networking.md](networking.md) | Server authority, the protocol, inputs, prediction and reconciliation, remote players, lag compensation, streaming the map, fog of war |
| [gameplay.md](gameplay.md) | Movement, ledge grabs, tools and guns, grenades and craters, falling blocks, health and teams, god mode and war mode |
| [rendering.md](rendering.md) | The BetterSpades look, the mesher, merged faces, Roblox's mesh budget, baked chunks, distant terrain, flicker |
| [client.md](client.md) | The client's frame, controls and settings, camera, first-person tools, player models, effects, HUD, high frame rates |
| [workflow.md](workflow.md) | Building, Studio, tests and checks, measuring in Studio, the OpenSpec workflow, publishing |

## The big picture

WebSpades is a Roblox experience written in Luau. Most of the game is **pure Luau shared by the server and the client** (`src/shared`), which also runs outside Roblox under Lune for tests.

```
 ServerStorage: map package (header, overview, regions)
        │ loaded once
        ▼
 server script ──► Match (authoritative, 60 Hz) ──── reliable events ─────────────► Session (client)
 (src/server)        ▲  simulation: Movement,          (block changes, collapses,      predicts own player,
                     │  PlayerSim, Tools, Grenade,       regions, kills, spawns)        buffers others,
                     │  Building, Collapse, World      ─ unreliable states (30 Hz) ─►   holds nearby regions
                     │                                                                     │
                     └──── unreliable inputs (60 Hz frames, 8 per message) ◄───────────────┤
                                                                                           ▼
                                               Renderer + FarTerrain + FallingBlocks + Characters
                                               + ViewModel + Effects + HUD (src/client)
```

- **The server decides everything** (positions, hits, the world). Clients send only inputs and predict their own player with the same code the server runs, so prediction is right almost always (see [networking.md](networking.md)).
- **Why our own simulation, not Roblox Humanoids or physics:** AoS movement (crouch-jumps, 0.5 m step-ups, ledge grabs) and a destructible voxel world need deterministic rules that both sides run identically and that can be rewound for lag compensation. Roblox's Humanoids and Server Authority can't roll back our voxel world (decision P4).
- **Why shared pure Luau:** one implementation for server, client and tests. The Lune test harness runs a real `Match` with simulated `Session` clients exchanging the real encoded messages, with latency and loss, so most of the game is tested without Roblox (decision P3).
- **What only exists in Roblox:** drawing (`src/client`), the remotes and the 60 Hz loop (`src/server`), map loading (`src/common/MapLoader`). These are type-checked and tried in Studio playtests.

## Code map

| Module | Role |
|---|---|
| `src/shared/World` | The voxel world: 0.5 m blocks in sparse 16 m chunks |
| `src/shared/Block` | One number per block: kind and RGB colour |
| `src/shared/MapPackage` | Map package v2 and the region encoding streamed to players |
| `src/shared/Movement` | AoS movement on a fixed 1/60 s tick, wading, ledge grabs |
| `src/shared/PlayerSim` | One input frame for one player: movement, then tools |
| `src/shared/Tools` | Spade, blocks, guns, grenades: the per-tick tool state machine |
| `src/shared/Building` | Which blocks building, digging and explosions affect (craters) |
| `src/shared/Grenade` | Grenade flight and explosion damage |
| `src/shared/Ray` | Ray casts through blocks and against player boxes, hit zones |
| `src/shared/Collapse` | Finding groups no longer connected to the floor |
| `src/shared/FallingPiece` | A fallen group as a few boxes, for the falling animation |
| `src/shared/Protocol` | Binary messages, encoded and decoded the same way on both sides |
| `src/shared/Match` | The authoritative match: players, inputs, combat, building, grenades, collapse, streaming |
| `src/shared/Session` | The client's view of a match: prediction, remote players, regions, events |
| `src/shared/Mesher` | Chunk faces with BetterSpades shading, and lossless merging |
| `src/shared/ViewPlan` | Ranking chunks (only used when baking is unavailable) |
| `src/shared/TopSurface` | The top surface as boxes, for distant terrain |
| `src/common/MapLoader` | Loading packages from string values, publishing the header and overview |
| `src/common/Units` | Meters ↔ studs, simulation axes ↔ Roblox axes |
| `src/server/Main.server` | Remotes, players, settings storage, the 60 Hz loop |
| `src/server/GameConfig` | Map, fog, developer accounts, god mode in Studio, abuse limits |
| `src/client/Main.client` | The client frame: input, prediction, drawing, HUD |
| `src/client/Renderer` | Chunk meshes: baking, changed chunks, parking, budgets |
| `src/client/FarTerrain` | Distant terrain boxes while chunks load |
| `src/client/FallingBlocks` | Falling pieces and debris |
| `src/client/CameraRig`, `Controls`, `Settings` | Camera, input, saved settings |
| `src/client/ViewModel`, `Characters`, `Models`, `ModelParts` | First-person tools and player models |
| `src/client/Effects`, `Hud` | Tracers, explosions, previews, fog and sky; HUD and menus |
| `crates/tools` | Rust map tools: `.vxl` import, packages, the test map and the 2 km map |

## Words used everywhere

| Word | Meaning |
|---|---|
| block | 0.5 m cube, the smallest piece of the world (1 stud in Roblox) |
| cell | 1 m cube of 2 × 2 × 2 blocks; usually whole (one value), split into 8 blocks only where needed |
| chunk | 16 m cube (32 blocks, 16 cells per side); the unit of storage and of meshing |
| column | the chunks stacked at one (x, y) |
| region | 64 m × 64 m, the full height: the unit the server streams to players |
| tick | 1/60 s, one simulation step on both sides |
| sim space / Roblox space | meters with +Z up / studs with +Y up; `Units` converts (Roblox (X, Y, Z) = 2 × (x, z, −y)) |

## One server tick

`src/server/Main.server` runs `Match.step` at 60 Hz from `Heartbeat` (catching up at most 8 ticks). Each step, in order:
1. **respawn** players whose 5 s are up;
2. **simulate** queued inputs (up to 3 per player per tick) with `PlayerSim`, firing, digging, building and throwing as they come;
3. **grenades** fly and explode;
4. **history** of every living player's box, for rewinding hits;
5. **flush** the tick's block changes to everyone (tagged with the tick);
6. **collapse**: check what lost support, within 40 000 search steps, and announce what fell;
7. **serve regions** players asked for (8 per second each);
8. **send states** every second tick (30 Hz).

## One client frame

`src/client/Main.client` runs once per rendered frame (`BindToRenderStep`, after Roblox's camera step):
1. **input** at a fixed 60 Hz: each tick samples the controls into a frame, predicts it, and every second tick sends the newest frames;
2. **session update**: interpolation clock, smoothing, region requests;
3. **world events**: loaded and unloaded regions and changed blocks go to the renderer and the distant terrain;
4. **camera**, drawn between the last two simulation steps;
5. **falling pieces**, **renderer** and **distant terrain** updates (each with a time budget);
6. **effects**, **first-person tool**, **player models**, **HUD**.

Because the frame runs in `BindToRenderStep`, it only runs while Studio or the Roblox app is drawing. A minimized or hidden Studio window doesn't advance the client.
