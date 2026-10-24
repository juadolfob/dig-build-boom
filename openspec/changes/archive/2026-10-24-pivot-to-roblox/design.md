# Design

## Context

The Rust prototype (tag `rust-prototype`) implements the archived changes `define-core-foundation` and `add-tools-and-weapons`:
- a deterministic shared simulation (`crates/sim`): world, `.wsmap`, movement, raycasts, tools;
- an authoritative 60 Hz server with lag compensation;
- a wgpu client for the browser and desktop.

Moving to Roblox keeps the gameplay specs and the authority model. It replaces everything the platform now provides: hosting, transport, versioning, map delivery, rendering API, input plumbing.

Roblox facts this design depends on (checked October 2026):
- **EditableMesh:** at most 60 000 vertices and 20 000 triangles per mesh. Strict, undocumented client memory budgets. Per-corner vertex colours (`AddColor`, `SetFaceColors`). Shown via `AssetService:CreateMeshPartAsync(Content.fromObject(mesh))`. Needs "Allow Mesh / Image APIs" in the experience settings.
- **EncodingService:** `DecompressBuffer(buffer, Enum.CompressionAlgorithm.Zstd)` and `Base64Decode(buffer)`. The zstd frame must contain its decompressed size.
- **UnreliableRemoteEvent:** payloads above roughly 900 bytes are dropped. Messages are unordered and may be lost.
- **Server Authority** (`Workspace.AuthorityMode = Server`, `RunService:BindToSimulation`), released July 2026: it rolls back instance properties and attributes (64 per instance, strings up to 50 characters), not Luau tables or buffers. It requires StreamingEnabled and the Input Action System.

## Goals / Non-Goals

**Goals**
- Same gameplay as specified, with the same numbers.
- One copy of every rule, shared by server and client, testable without Studio.
- An AoS-sized map (512 × 512 × 64 m) playable on a mid-range PC: memory, meshing time and frame rate within `client/platform`.
- Most of the game's code testable without the Roblox engine: pure-Luau modules under Lune, and everything type-checked against the Roblox API definitions.

**Non-Goals**
- Phone, tablet, console and VR controls (later change).
- Monetization (later change; see Open Questions).
- Keeping the Rust client working.

## Decisions

### 1. Luau + Rojo, three source trees
- `src/shared` → `ReplicatedStorage.Shared`: pure modules (world, map package, movement, ray, tools, grenades, protocol, config). Allowed: Luau standard library, `buffer`, `bit32`, `math`, and functions passed in (for example a zstd decompressor). No `game`, `Instance`, `workspace` or other Roblox globals.
- `src/server` → `ServerScriptService.Server`: match loop, players, combat, remotes, map loading.
- `src/client` → `StarterPlayer.StarterPlayerScripts.Client`: renderer, camera, view models, characters, HUD, input, prediction.
- Maps → `ServerStorage.Maps` (packages). The active one is copied to `ReplicatedStorage.Map` at start.

**Why:** Rojo keeps everything in git and works with normal editors. Pure shared modules run unchanged in Lune for tests, the same role `crates/sim` played. Alternatives considered: editing in Studio only (no git, no tests); roblox-ts (another compile step; Luau has types already).

### 2. Units and axes
The simulation works in meters with +Z up, exactly as the specs. Conversion happens only where Roblox objects are positioned:
- Roblox (X, Y, Z) = 2 × (x, z, −y) studs. Both systems stay right-handed.
- 1 stud = 0.5 m = one block, so a 1 m block is 2 studs.

**Why:** the specs and the ported tests keep their numbers. The player (2.7 m = 5.4 studs) and walk speed (8 m/s = 16 studs/s) match Roblox's defaults, so camera near-plane, sound distances and Studio tools all feel natural.

### 3. Our own movement and prediction, not Humanoid or Server Authority
- Characters are not Roblox avatars: `Players.CharacterAutoLoads = false`.
- Each player is a `PlayerBody` table simulated by `Shared.Movement` at a fixed 1/60 s:
  - on the server, for authority;
  - on the owning client, for prediction.
- The client sends input frames; the server applies them in sequence and replies with acknowledged state. The client rewinds and replays, as in `net/sync`.
- Remote players are drawn by each client from received states (interpolated).

**Why:**
- Humanoid physics can't do AoS movement: crouch-jump, 0.5/1 m step-up, the friction model, fall damage formula, swimming and ledge grab.
- Roblox Server Authority rolls back instance properties and attributes only. Our state lives in Luau tables and a world buffer that it can't rewind.
- The prototype's prediction model is already specified and tested.

Revisit Server Authority when it supports custom state.

### 4. World storage: dense 1 m cells plus a pool of split cells
- One `buffer` of u32 per 1 m cell, indexed x + y·W + z·W·D. Encoding:
  - kind in the high byte: 0 air, 1 water, 2 solid with colour, 3 solid with no colour (depth dirt colour), 4 split;
  - RGB or split index in the low 24 bits.
- A split cell points into a pool of 8 × u32 sub-cells. Freed slots are reused.
- Memory for a 512 × 512 × 64 m map: 16.8 M cells × 4 B = 64 MiB, plus 32 B per split cell.
- The public API stays in 0.5 m block coordinates (`get(x, y, z)`, `set`, `remove` with the water rule). A cell is merged back to uniform when its 8 blocks become equal.

**Why:** the prototype's 32³ chunks at 0.5 m would need about 250 MB for an imported map in Luau, far beyond a Roblox client. Classic maps are 1 m-aligned. Half-meter detail appears only where players build or carve, which is sparse. This differs from AoS only in storage, not behaviour.

### 5. Map package
- Built by `webspades-tools export-roblox <map.vxl|map.wsmap> <out-dir>` into a Rojo-ready folder:
  - `header` holds JSON metadata (version, dimensions, water level, name, author, fog colour, spawns);
  - `r_<i>_<j>` holds one 64 × 64 m column region each: zstd-compressed (with content size) then Base64. Rojo turns these `.txt` files into StringValues.
- Region payload: cell u32s in the world encoding, with split cells inlined after the cell array.
- Loading decodes regions with an injected `decompress(buffer)`:
  - in Roblox, EncodingService base64 then zstd;
  - in Lune tests, `serde.decode("base64")` and `serde.decompress("zstd")`.
- Regions keep each StringValue small (about 100 KB) and allow loading them over several frames.

### 6. Rendering with EditableMesh chunks
- The client meshes 16 m × 16 m × 16 m chunks:
  - visible faces at 0.5 m resolution (merged into 1 m quads where the four blocks agree);
  - vertex colours with BetterSpades shading baked in (see `match-betterspades-look`).
- Each chunk becomes one or more MeshParts with `CanCollide`, `CanQuery` and `CanTouch` off and `CollisionFidelity = Box`. A chunk with more than 20 000 triangles is split into several meshes.
- Only chunks within 136 m of the camera exist. Chunk rebuilds are queued nearest-first under a per-frame time budget (4 ms). Face generation runs in Parallel Luau actors, and mesh creation happens in the serial phase.
- Water is a second mesh per chunk with transparency.

**Why:** Parts can't hold per-block colours at this scale, and Terrain has no per-voxel colours. Collision and raycasts use our own world data, so the meshes need no physics.

### 7. Remotes and messages
Created by the server in `ReplicatedStorage.Net`:
- `Input` (UnreliableRemoteEvent, client → server): up to 8 latest unacknowledged input frames with their sequence numbers. The server ignores ones already applied.
- `State` (UnreliableRemoteEvent, server → client): own acknowledged state plus nearby players, split under 900 bytes.
- `Event` (RemoteEvent, both ways): everything else, such as block changes, kills, team and weapon choice, grenades, god mode, colour, and world-ready.

Payloads are `buffer`s encoded by `Shared.Protocol` with a type byte. The server counts malformed messages and kicks after 20 in 10 s.

**Why:** buffers are compact and Roblox compresses them. Redundant inputs hide unreliable-channel loss without head-of-line blocking.

### 8. Server loop
- `RunService.Heartbeat` accumulates time and runs whole 1/60 s ticks: apply queued input frames per player, simulate, record history, resolve tool actions, grenades and block damage.
- States are sent every 2nd tick (30 Hz).
- Lag compensation is unchanged: a 16-tick history and at most 250 ms rewind.

### 9. Testing and checks
- `lune run tests`: ports the prototype's sim tests (world, movement, ray, tools, building) plus new ones (map package round trip against `export-roblox` output, protocol round trips, golden determinism hash).
- `luau-lsp analyze` with the Roblox API definitions over all of `src`: catches misspelled APIs and type errors without Studio.
- `stylua --check`.
- Studio playtests are listed as manual tasks. Studio's "Local Server, 2 players" covers multiplayer.

### 10. Repository and the Rust code
- Tag the last Rust commit `rust-prototype`.
- Keep `crates/tools` (vxl import, `.wsmap`, new `export-roblox`) and its dependency `crates/sim`.
- `crates/proto`, `crates/client` and `crates/server` stay in the tree but are frozen. Delete them in a later change once Studio playtests cover their behaviour.

## Spec mapping

| Spec | Outcome |
|---|---|
| world/voxel-grid, world/map-import, player/movement, player/health, game/teams, tools/*, combat/*, world/block-damage | Kept as is (behaviour), re-implemented in Luau |
| world/map-format | `.wsmap` kept; Roblox package added |
| net/sync | Authority, prediction, reconciliation, remote players kept; map cache and streaming replaced by package + change log; fog of war added |
| net/protocol | Transport-level requirements removed; Roblox remotes added |
| client/platform | Browser/native/hosting removed; Roblox experience and Studio playtest added |
| client/input | Browser protections and ini import removed; Ctrl crouch everywhere; settings per account |
| client/rendering, client/hud | Kept; look and models changed in `match-betterspades-look` |

## Risks / Trade-offs

- **EditableMesh client memory budget is undocumented.** If a full 128 m view doesn't fit, we lower the view distance for that device and report it in the debug overlay. Measured in the Studio performance task.
- **Luau speed for meshing and decoding.** Mitigations: `--!native`, buffers instead of tables, Parallel Luau, and nearest-first budgets. Map decoding happens once at join behind a loading screen.
- **Platform dependence.**
  - Roblox can change APIs, rules and revenue share.
  - Gameplay rules stay in pure modules, so another front end remains possible.
  - The Rust prototype stays tagged.
- **Content rules.** Guns and blood particles require completing Roblox's maturity questionnaire before publishing. Blood is drawn as small red cubes and can be switched off.
- **Studio is required to see anything.** Only Lune tests and static checks run without it. Tasks that need Studio are marked manual.

## Migration Plan

1. Tag `rust-prototype`, add the Rojo project and tooling.
2. Port shared modules with tests, then the server, then the client.
3. Playtest in Studio. Publish privately, then publicly after the maturity questionnaire.

## Open Questions

- Monetization model. Suggested default: cosmetics only (skins, tracers, name colours), never stats.
- Whether to use Roblox's matchmaking only, or also offer private servers for clans.
- Mobile controls: AoS needs many keys, so this deserves its own design.
