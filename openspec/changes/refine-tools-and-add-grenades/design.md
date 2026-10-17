# Design

## Context

Tools are specified in `tools/*`, `world/block-damage` and `combat/*`. The rules live in `Shared.Tools` (timings, state machine) and `Shared.Building` (cell geometry). The server applies outcomes; the client predicts timings and draws feedback. This change adjusts the spade and the stock and adds grenades and god mode. Reference values come from piqueserver (`pyspades/player.py`, `world.pyx`, `weapon.py`) and BetterSpades (`grenade.c`, `hud.c`, `main.c`), read only for numbers.

## Decisions

### Spade: left = 1 m, right = 0.5 m
- **Primary:** every 0.2 s, deal 50 damage to each removable block of the aligned 1 m cube around the hit block. Undamaged cubes break on the second hit, the same time as AoS's two hits on a 1 m block. A cube already partly damaged by bullets may break sooner; that's consistent with per-block damage.
- **Secondary:** every 0.2 s, deal 100 damage to the aimed block only (one-hit removal). It doesn't hurt players. A player in the line of sight blocks it, so carving can't be used through someone.
- Refunds are 1 unit per removed block.

**Differs from AoS:** AoS's secondary dig removed a 1 × 1 × 3 block column once per second. Play-testing found that too strong with 1 m blocks and asked for finer control instead.

### Stock in half-meter units
- The server keeps the stock as integer units: one unit is one 0.5 m block, and the maximum is 512, which is 64 blocks of 1 m.
- The HUD shows `floor(units / 8)`, plus `+n` when there are leftover units.
- **Why:** placement and refunds stay exact per block, while players think in 1 m blocks. AoS had 50 blocks; 64 is the play-test choice.

### Grenades follow piqueserver and BetterSpades
| Value | Reference | WebSpades |
|---|---|---|
| Count per life | 3 (`refill`) | 3 |
| Fuse | 3.0 s from pressing (`fuse_length = 3 - held`) | 3.0 s |
| Throw velocity | view direction × 1 AoS unit (= 32 blocks/s) + player velocity | view × 32 m/s + player velocity |
| Gravity / drag | 32 blocks/s², no drag (`grenade_move`) | 32 m/s², none |
| Bounce | go back to previous position, flip the crossed axis, × 0.36 all axes | same |
| Damage | 4096 / d², 100 at d = 0, each axis < 16, line of sight over blocks (`get_damage`) | same in meters, to the eye |
| Who is hurt | enemies and the thrower (`grenade_exploded`) | same |
| Blocks | 3 × 3 × 3 cube around the floored position (`grenade_exploded`) | 27 aligned 1 m cells = 6 × 6 × 6 blocks |
| Rate | 0.5 s item show-up after a throw | 0.5 s |

Simulation:
- `Shared.Grenade` steps at 1/60 s with the same arithmetic on server and clients.
- The server broadcasts each throw (start position, velocity, remaining fuse, thrower); clients simulate the flight locally and show the explosion when the server's explosion event arrives. Server and client flights match because both step the same way.
- The explosion is applied by the server only.

**Differs from AoS:**
- AoS clients send the grenade's position and velocity, and the server trusts them. Here the client sends only "pin pulled at tick T" and "released at tick T". The server computes everything from its own state.
- Line of sight is tested from the eye, because our players have an explicit eye position.

### Cooking
`ToolState` gains a grenade sub-state:
- pin pulled at tick `p` (primary pressed with grenades held and count > 0);
- release at tick `r` (primary released). The fuse left is `180 − (r − p)` ticks. When it reaches 0 while still held, the grenade explodes at the eye.
- Switching tools while cooking drops the grenade at the feet with the remaining fuse (AoS players also lost it).

### God mode
- Allowed when `RunService:IsStudio()`, or when the player's `UserId` is in `GameConfig.developers`.
- The client asks with an event. The server checks the permission, sets `player.god`, and tells everyone (so others see a "GOD" tag and the message).
- The server enforces the effects:
  - damage functions return early for god players;
  - after each use, stock, grenades, magazine and reserve are set back to full.
- Prediction treats god mode as "never decrease", so the HUD doesn't flicker.

### Previews are client-only
- The ghost block uses `Shared.Building.placementCells` with the same inputs the server uses: aim, the fine flag and the world. It is tinted red when `Shared.Building.canPlace` would refuse.
- The spade preview uses `Shared.Ray` and `Shared.Building.alignedCube`.
- Neither affects the server.

### Game menu
- F1, or the ☰ button top-left, opens the WebSpades menu; Escape remains Roblox's menu.
- This change puts the god mode switch in it. `match-betterspades-look` adds the camera options.

## Risks / Trade-offs

- **Spade 100 damage** makes melee one-hit kills (as on piqueserver). If that's too strong, the value is one constant (`SPADE_PLAYER_DAMAGE`).
- **Grenade craters at 1 m resolution** ignore half-meter edits around them, which is fine.
- **Ledge grab** (in `add-swimming-and-ledge-grab`) and grenades together may make walls weak. Tune after playtests.
