# Gameplay

Specs: `player/movement`, `player/health`, `tools/*`, `combat/*`, `world/block-damage`, `world/structural-collapse`, `game/teams`, `game/god-mode`. Decisions: D1–D22. Everything here is shared Luau that the server runs with authority and the client runs to predict.

## Movement

`src/shared/Movement` is AoS 0.75's movement model in meters, on a fixed 1/60 s tick (decisions D3–D6). Positions are the bottom centre of the player's box.

| Value | Amount |
|---|---|
| Box | 0.9 m wide; 2.7 m tall standing, 1.8 m crouched; eye at 2.25 m / 1.35 m |
| Acceleration | 32 m/s² × speed factor; forward follows the full view direction, so looking down walks slower, as in AoS |
| Speed factors | air 0.1, crouch 0.3, sneak or aim 0.5, sprint 1.3, walk 1.0 (the first that applies) → 2.4, 4.0, 10.4 and 8.0 m/s |
| Friction | divide horizontal velocity by (1 + k·dt): ground 4/s, wading 6/s, air 1/s |
| Gravity | 32 m/s², with vertical drag 1/s, so falls top out at 32 m/s |
| Jump | 11.52 m/s up, a peak of about 1.6 m |
| Step-up | 0.5 m automatic in any stance; up to 1.0 m when not crouched, halving speed and easing the camera over 0.25 s |
| Landing | above 7.68 m/s halves horizontal speed; above 18.56 m/s deals 4 × (v − 18.56)² damage |

- **Crouch-jump:** releasing crouch in the air extends the legs downward, which reaches ledges a plain jump can't, as in AoS.
- **Wading:** feet within 0.5 m of the sea's top (the floor) use water friction, about two thirds of land speed; jumping is unchanged. No swimming or drowning (`aos-water`).
- **Determinism:** the same inputs from the same state give bit-identical positions. A Lune test pins a golden hash of a long recorded run, so any change to movement is deliberate.

### Ledge grabs

`add-ledge-grab`, decision D20. Play-testers felt stuck at walls: a jump reaches 1.6 m and nothing more.
- **Grab:** in the air, pressing or holding C grabs a ledge in reach. In reach means:
  - a solid block within 0.5 m in the (axis-rounded) look direction;
  - its column's top between 1 m above the feet and 0.3 m above the head;
  - room on top for the crouched box, and a free path to the wall.
- **Hang:** you don't move or fall and can look around, but can't use tools.
- **Climb:** holding W climbs. The climb advances only while W is held: 0.5 s of holding ends 0.5 m in from the edge, standing if there's room, else crouched. Releasing W pauses it. Jump does nothing while hanging.
- **Let go:** crouch, or C again (from a climb, you first drop back to where you hung). You can't grab again for 0.2 s. You also let go when someone digs the ledge away.
- **Why W and not jump:** climbing should feel deliberate and pausable, and jump was too easy to press by accident.
- **Tuning note:** reach 0.3 m above the head lets a jump plus grab clear walls about 4.6 m tall. If walls stop mattering, lower `grabReachAboveHead`.

## One input frame

`src/shared/PlayerSim` applies one frame: movement first, then tools. Tools are blocked:
- while hanging or climbing;
- for the gun only, while **running**: sprinting while moving and not crouching, sneaking or aiming. Running then lowers the gun, and aiming, crouching or sneaking stops the run (decision D22). **Why:** AoS players shouldn't sprint and spray at once. Shift also places 0.5 m blocks, so only the gun is blocked.

## Tools

`src/shared/Tools` is a per-tick state machine. Its clock is the input sequence number, so client and server agree on timings exactly.

### Spade

(`tools/spade`, decision D15)
- **Left: hit the 1 m cube.** 50 block damage to each of its 8 blocks every 0.2 s, so an undamaged 1 m block breaks on the second hit, as an AoS block does. 100 damage to players, one hit kills (piqueserver).
- **Right: carve one 0.5 m block** in one hit, every 0.2 s, within 4 m. It doesn't hit players.
- **Stock back:** each removed 0.5 m block returns one unit.
- **Why:** the old 3 m column dig was too strong with 1 m blocks, and there was no way to work at 0.5 m.

### Blocks

(`tools/building`, decisions D13, D14)
- **What a click places:** a 1 m block (2 × 2 × 2, aligned to the 1 m grid), or one 0.5 m block while Shift or Alt is held, within 5 m. One every 0.5 s.
- **Stock:** 64 blocks of 1 m, counted in 0.5 m units (512). The HUD shows blocks and "+n" leftover units.
- **Refused placements:** overlapping a player, not enough stock, outside the world.
- **Previews:** a translucent ghost of exactly what would be placed, red when refused. For the spade, an outline of the 1 m cube and a highlight of the 0.5 m block.

### Guns

(`combat/weapons`, decision D10; values from AoS 0.75 and piqueserver)

| | Rifle | SMG | Shotgun |
|---|---|---|---|
| Shot interval | 0.5 s | 0.1 s | 1 s |
| Magazine / reserve | 10 / 50 | 30 / 120 | 6 / 48 |
| Reload | 2.5 s | 2.5 s | 0.5 s per shell |
| Pellets, spread | 1, 0.006 | 1, 0.012 | 8, 0.024 |
| Damage head / torso / arms / legs | 100 / 49 / 33 / 33 | 75 / 29 / 18 / 18 | 37 / 27 / 16 / 16 per pellet |
| Block damage | 50 | 34 | 20 per pellet |

- **Bullets** are instant rays up to 128 m that stop at the first block or player.
- **Spread and recoil** are deterministic from the shooter, sequence and pellet, so prediction and the server agree. Crouching steadies the rifle and SMG.
- **Hits** are decided by the server with rewinding (see [networking.md](networking.md)).

### Block damage

(`world/block-damage`) Blocks have 100 health. Damage fades if a block isn't hit again for 10 s. Damaged blocks are drawn darker, up to 60 % (`Mesher.MAX_DAMAGE_DARKEN`). The floor takes no damage.

### Grenades

(`combat/grenades`, decision D17)
- **Carrying and throwing:** 3 per life (key 4). Pressing pulls the pin and releasing throws at 32 m/s. The fuse is 3 s from the pin, so holding cooks it and too long explodes in hand.
- **Flight and damage:** grenades fall at 32 m/s², and bounce with velocity × 0.36, reversing the axis they hit. Damage is 4096 / d² (d in meters), at most 100, within 16 m per axis, through open space only.
- **Crater, at 0.5 m resolution** (`Building.craterBlocks`):
  - every block within 1.25 m goes, stretched or shrunk by up to 15 % per 1 m cell, so the core is lumpy;
  - from there out to 2.25 m, blocks go at random, fewer the farther out;
  - the randomness is seeded by the grenade's id, so every client sees the same crater, and on average it removes about as much as AoS's 3 × 3 × 3 m cube.
  - **Why:** AoS's exact cube looked artificial with 0.5 m blocks, and 0.5 m detail makes craters look blown out.
- **Explosion order:** the server applies damage and the crater and broadcasts the explosion. Loose bits left in the crater fall (see below).

## Falling blocks

(`world/structural-collapse`, `add-falling-blocks`, decision D11) Cutting a structure loose from the floor makes it fall, as in AoS.

**How the server finds what fell** (`src/shared/Collapse`): every removed block seeds a search from its solid neighbours. The search works on nodes: a whole 1 m cell (8 blocks at once) or a single 0.5 m block of a split cell, so a single small block can hold a structure up.
- It walks the lowest node first, with one stack per height, so ordinary terrain reaches the floor in about its depth in cells.
- From a uniformly solid 16 m chunk, it jumps straight to the bottom of the solid chunks below.
- A supported search marks its nodes supported for the rest of the tick, so the other seeds of a crater stop as soon as they touch one.

A group that can't reach the floor is removed (no stock refund) and announced (`SV_COLLAPSE`).

**Limits:**
- a group needing more than 20 000 steps is treated as supported, so something huge cut loose stays;
- the server spends at most 40 000 steps per tick, carrying the rest to the next ticks.

**Why:** a plain flood fill on a 2 km map could visit millions of blocks per edit. Measured with `tests/bench/collapse.luau` (Lune, desktop):

| Case | Time | Steps |
|---|---|---|
| Crater on 40 m of ground | 0.24 ms | 60 |
| Hollow 60 m tower cut at the foot (falls) | 2.8 ms | 1 652 |
| 200 m bridge cut at one end (holds) | 0.37 ms | 316 |
| 200 m bridge cut at both ends (falls) | 0.47 ms | 402 |

**How clients show it:**
- the blocks vanish from the terrain;
- `src/shared/FallingPiece` merges the group into a few same-colour boxes;
- `src/client/FallingBlocks` drops them as one rigid piece of Parts at 32 m/s² with a slight tumble, which breaks into debris when it lands.
- Pieces don't hurt or block anyone. They're Parts, not an editable mesh, because the terrain needs the editable-mesh budget.

## Health, teams and respawn

- **Health:** 100 (`player/health`). Damage comes from guns, the spade, grenades and falls.
- **Death:** stops all actions and announces the killer and cause (weapon, headshot, spade, grenade, fall, team change) in the kill feed.
- **Respawn:** after 5 s with the chosen weapon (decision D12), with a full magazine, reserve, 64 blocks and 3 grenades.
- **Spawn protection:** 2 s, ending early when you shoot or swing.
- **Teams:** Blue and Green; you choose on joining and spawn once you have (decision D16). No friendly fire. Switching teams later counts as a death.
- **Spawn areas:** each team's, from the map package, else `GameConfig.spawnAreas` (Mesa), else an area in the middle of the team's half.
- **Spawn spots:** the best of 64 random spots in the area (`Match.spawnPoint`): never in the sea, and if possible not in a wall, on a roof, within 40 m of an enemy or on top of someone. Reasons and weights: `choose-team-and-spawn-spots`.

## God mode and war mode

(`game/god-mode`, decision D18) These are debugging aids, allowed only in Studio playtests and for accounts in `GameConfig.developers`. The server ignores everyone else's requests.
- **God mode (G, or the game menu):** no damage of any kind, and the magazine, reserve, blocks and grenades stay full. Studio playtests start with it on (`GameConfig.godModeInStudio`). Others see a "GOD" tag, and attackers are told the target is in god mode, at most once every 2 s.
- **War mode (H):** every bullet, and each shotgun pellet, that hits a block or a player also explodes like a grenade.
  - The blast goes off 0.25 m short of the hit, so it starts in the air, and uses the grenade path (`Match.blast` → `explode`): same damage, same seeded crater, kills shown as "grenade".
  - It turns god mode on, and turning god mode off ends it, so your own blasts can't kill you.
  - The HUD shows "WAR".
  - **Why:** to stress-test destruction, streaming and rendering quickly. An SMG in war mode makes about 10 craters a second.
