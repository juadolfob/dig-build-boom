# Design

## Context

`define-core-foundation` gives us a server-authoritative 60 Hz game:
- the server simulates each player's movement from input frames (`crates/server/src/game.rs`, `simulate`);
- clients predict their own movement and correct it from `OwnState` (`crates/client/src/session.rs`);
- other players arrive as quantised `RemotePlayer` updates at 30 Hz and are drawn 6 ticks behind the newest update.

This change adds actions on top of that model: tools, guns, building, damage. It follows the decisions N2 (server-side hits with lag compensation), D10 (AoS 0.75 values), D12 (respawn and spawn protection), plus the building choices from chat: 1 m blocks by default, Shift or Alt for 0.5 m, a 100-unit stock.

## Goals / Non-Goals

**Goals**
- Every rule that decides an outcome lives in `crates/sim`, so client and server share it: building geometry, column digging, the raycast, hit zones, weapon timings, spread.
- The server alone decides hits, damage, building and digging. The client predicts only what makes the game feel instant: its own movement, tracers, recoil and ammo counts.
- Shots are fired on the tick of the input that pressed the trigger, so the fire rate is exact no matter how frames are paced.

**Non-Goals**
- Grenades, game modes (CTF, Territory Control), restocking at a base, falling blocks, sound, real models, a block-line tool.

## Decisions

### Inputs carry actions; settings travel as messages
Each `InputFrame` gains:
- buttons: `primary`, `secondary`, `reload`, `fine`;
- `tool: u8`, the tool held this tick.

Each `Input` message gains `view_tick: u32`, the server tick the client was showing for other players (its interpolation tick). Choices that aren't tied to a tick are their own reliable messages: `ChooseTeam`, `ChooseWeapon`, `SetColour`, `PickColour`.
**Why:** tick-exact timing for anything that fires or builds, so cooldowns are counted in ticks on both sides. Lag compensation needs the view tick for every input, not per message.

### Timings in ticks
At 60 Hz: switching tools 30 ticks, rifle 30, SMG 6, shotgun 60, spade swing 12, column dig 60, placement 30, rifle and SMG reload 150, shotgun shell 30, respawn 300, spawn protection 120, block damage fading 600.
These live in `sim::tools::Timings`.

### Deterministic spread
The spread for a pellet comes from a small hash of (player id, input sequence number, pellet index), so the client draws its own tracers exactly where the server's bullets go. It isn't secret: the server still decides hits.
**Alternative considered:** server-only randomness. Rejected, because the shooter's tracers would visibly disagree with the hits.

### Recoil is client-side view movement
The client adds the recoil kick to its own pitch and yaw. The server reads those angles from later inputs, so both sides agree with nothing extra on the wire.

### Lag compensation
- The server keeps the last 16 ticks of each player's position, crouch state and yaw, in a ring buffer.
- For a shot, other players are tested at `clamp(view_tick, now − 15, now)`. 15 ticks is 250 ms.
- The shooter's own eye position is the current, authoritative one.
- Blocks are always the current world.

### Raycast and hit zones (`sim::ray`)
- Voxel traversal (Amanatides & Woo) through 0.5 m blocks, up to 128 m.
- Ray against each candidate player's box (slab test).
- The nearest hit wins: a block or an enemy box. Teammates are skipped.
- The zone comes from the hit point's height fraction and its sideways offset along the target's right vector, following the spec's 37% / 72% / 0.3 m / 0.6 m rule.

### Building geometry (`sim::building`)
- `aligned_cube(target) → [BlockPos; 8]`: each coordinate rounded down to an even number, then +0 or +1 on each axis.
- `column(aimed) → 24 cells`: 2 × 2 horizontally around the aimed block's 1 m column, 6 blocks vertically from the 1 m layer below to the 1 m layer above.
- The overlap check with players reuses the movement collision box.

### Block damage
- The server keeps a `BTreeMap<BlockPos, (damage, last_hit_tick)>`.
- Changes are broadcast as `BlockDamage { pos, damage }`.
- Clients expire entries themselves after 10 s, the same rule as the server, so fading needs no message.
- The mesher darkens a damaged block's colour by up to 60%. Damage changes re-mesh only that chunk. Gathering a chunk's blocks for meshing reads the client's damage map.

### Health, death, respawn (server)
- A `Life` state on the server: `Alive { health, protection_until, spawned_tick }` or `Dead { respawn_tick, cause }`.
- Fall damage comes from the movement landing event.
- Death sends `Killed { killer, victim, cause }` to everyone. `Spawned` gains team and weapon fields.
- While dead, the server drops movement and tool input.

### New and changed messages (protocol version 2)
**Server → client**
- `PlayerJoined` gains `team`.
- `OwnState` gains the full `ToolState` (tool, weapon, magazine, reserve, blocks, colour, timers) and health, every tick.
- New: `TeamChanged`, `Killed`, `Damaged { amount, health, from }` (to the victim only), `Shot { shooter, origin, directions }` (to everyone else), `BlockDamage`, `HeldTool { id, tool, colour }`.
- `RemotePlayer` gains `tool`.

**Client → server**
- `ChooseTeam`, `ChooseWeapon`, `SetColour`, `PickColour`.

### Client prediction of tools
- The client runs the same `sim::tools` state machine locally for its own player, so ammo, cooldowns and reloads update instantly.
- `OwnState` carries the server's `ToolState` for the acknowledged input. The client resets to it and replays unacknowledged inputs, exactly like movement. Timers count input sequence numbers, so the replay is exact. (This replaces the separate `Inventory` message planned at first: less code, and exact agreement.)
- Building and digging aren't predicted: the world change arrives within one round trip. That's AoS behaviour too, and it avoids undoing wrong guesses.

### Rendering additions
- **Tracers:** a line-list pipeline drawing short-lived segments that fade over 0.15 s.
- **Held tool:** placeholder voxel shapes built from `BoxInstance`s in camera space. Each tool and gun has a distinct shape and colour.
- **Players:** boxes in team colours, Blue `#2F5FE0` and Green `#3FB04F`, plus a small box for the held tool.

### Colour palette
8 hues × 8 shades in the AoS layout: rows by shade, the left column greys. It's generated in code, not copied from AoS assets.

## Risks / Trade-offs

- **AoS values from memory and reference code**: damage tables and recoil numbers need checking against piqueserver and BetterSpades before release. There's a task for it.
- **1 m blocks at 8 units each**: with 100 units, that's only 12 full 1 m blocks per life, which may feel stingy compared to AoS's 50. The stock size is one constant (`BLOCK_STOCK`); tune it in play-testing.
- **Shift is both sprint and the fine-placement modifier**: harmless, because players build standing still. Alt is the dedicated key. In browsers, Alt can open the browser menu unless the page prevents its default action; winit already prevents defaults on the canvas.
- **Lag compensation lets high-ping players hit you just after you reach cover**: the cap is 250 ms, as decided (N2).
- **Box-shaped hit zones** are a simplification of AoS's model-shaped hitboxes. Acceptable until real models exist.

## Verification (task 5.2)

Checked against BetterSpades' client source (`weapon.c`, `player.c`, `main.c`):

| Value | BetterSpades | WebSpades | Match |
|---|---|---|---|
| Time between shots (rifle / SMG / shotgun) | 0.5 / 0.1 / 1.0 s | 30 / 6 / 60 ticks | ✅ |
| Magazine / reserve | 10/50, 30/120, 6/48 | same | ✅ |
| Reload | 2.5 s, 2.5 s, 0.5 s per shell | 150, 150, 30 ticks per shell | ✅ |
| Spread | 0.006 / 0.012 / 0.024, halved aiming, halved crouching (not shotgun) | same | ✅ |
| Vertical recoil | 0.05 / 0.0125 / 0.1 | same (rad) | ✅ |
| Block damage per bullet | 50 / 34 / 20 | same | ✅ |
| Spade swing / column dig | every 0.2 s / every 1.0 s, reach 4 blocks | 12 / 60 ticks, 4 m | ✅ (reach in meters) |
| Spade block damage | 50 (2 hits) | 50 | ✅ |
| Build reach | 5 blocks | 5 m | ✅ (in meters) |
| Stock | 50 blocks, 3 grenades | 100 small blocks | 🔀 by decision D14 |
| Player damage by zone (head / torso / arms / legs) | piqueserver `weapon.py`: rifle 100/49/33/33, SMG 75/29/18/18, shotgun 37/27/16/16 per pellet | same | ✅ |
| SMG time between shots | piqueserver 0.11 s (comment: true value about 0.1 s) | 0.1 s, as BetterSpades | ✅ (client value) |
| Spade damage to players | piqueserver `melee_damage` default 100 | 80 | 🔀 changed to 100 in `refine-tools-and-add-grenades` |
| Pellets per shotgun shot | not in piqueserver (client decides) | 8 | ✅ AoS client value |

## Open Questions

- Block stock size, to tune in play-testing (100 units).
- Should building be slowed while sprinting? Not for now.
