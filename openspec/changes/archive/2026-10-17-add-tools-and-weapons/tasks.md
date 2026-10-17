## 1. Shared rules (`sim`)

- [x] 1.1 Add `sim::ray`: voxel traversal up to 128 m, ray-vs-box slab test, first-hit selection with a skip predicate (teammates)
- [x] 1.2 Add hit zones (37% / 72% height split, 0.6 m head area, 0.3 m arm offset along the target's right vector), with tests for the spec scenarios
- [x] 1.3 Add `sim::building`: aligned 1 m cube cells, single cell, 2 × 2 × 6 dig column, player-overlap check, with tests
- [x] 1.4 Add `sim::tools`: tool and weapon definitions (AoS value table), tick timings, magazine/reserve/reload state machine (incl. shotgun shell-by-shell and interruption), switch delay, deterministic pellet spread from (player, seq, pellet), recoil values
- [x] 1.5 Unit tests covering the `combat/weapons` scenarios (fire rate, empty magazine, rifle reload, shotgun interruption, aimed spread)

## 2. Protocol (`proto`)

- [x] 2.1 Bump `PROTOCOL_VERSION` to 2; extend `InputFrame` (buttons, tool) and `Input` (view_tick)
- [x] 2.2 Add messages: ChooseTeam, ChooseWeapon, SetColour, PickColour, TeamChanged, Killed, Damaged, Shot, BlockDamage, HeldTool; add tools + health to OwnState, team to PlayerJoined/Spawned, weapon to Spawned, tool to RemotePlayer
- [x] 2.3 Round-trip tests for every new message, and type-id order tests

## 3. Server

- [x] 3.1 Teams: assignment to the smaller team, switching (death with "changed team" cause), friendly-fire filter, spawn areas with the quarter-line fallback
- [x] 3.2 Life state: health, damage, death and kill broadcast, 5 s respawn with chosen weapon and full refill, 2 s spawn protection ended by firing or swinging; apply fall damage from landing events; drop inputs while dead
- [x] 3.3 Inventory per player, tool switching and timings from `sim::tools`, tool state sent in `OwnState`
- [x] 3.4 Position history ring buffer (16 ticks) and lag-compensated hit tests clamped to 250 ms
- [x] 3.5 Guns: firing per tick, pellets, damage by zone, block damage, `Shot` broadcast
- [x] 3.6 Spade: swing hits (blocks 50, players 80), column dig, stock refunds
- [x] 3.7 Building: placement target within 5 m, 1 m cube / 0.5 m fine (Shift or fine key), cost and stock check, player overlap, 0.5 s rate
- [x] 3.8 Block damage map with 10 s fading and `BlockDamage` broadcast; removal through the normal water rule
- [x] 3.9 Colour: `SetColour`, `PickColour` (5 m reach), `HeldTool` broadcast
- [x] 3.10 Server tests covering the `game/teams`, `player/health`, `tools/*`, `world/block-damage` and `combat/hit-detection` scenarios (incl. a 100 ms lag-compensation test and the rewind limit)

## 4. Client

- [x] 4.1 New bindings and settings: tools 1–3, wheel, primary/secondary, reload, pick colour, palette arrows, team and weapon choice keys, fine placement (Alt)
- [x] 4.2 Send the extended input (buttons, tool, view_tick) and choice messages; handle all new server messages in the session
- [x] 4.3 Local tool prediction (ammo, cooldowns, reload) corrected by `OwnState` with replay; recoil applied to the view
- [x] 4.4 Block damage map with client-side fading; darken damaged blocks in the mesher and re-mesh affected chunks
- [x] 4.5 Rendering: tracer line pipeline, team-coloured player boxes with a held-tool box, first-person placeholder tools
- [x] 4.6 HUD: health, ammo, tool bar, block count and colour, AoS-layout palette, crosshair, kill feed, damage flash
- [x] 4.7 Screens: respawn countdown with weapon choice, team choice, weapon choice
- [x] 4.8 Block placement preview: outline of the cells that will be filled (1 m or 0.5 m)

## 5. Docs and checks

- [x] 5.1 Record the building decisions in `docs/decisions.md` and new follow-ups in `docs/improvements/`
- [x] 5.2 Check weapon, spade and block values against BetterSpades and piqueserver; record any differences in design.md (damage tables match piqueserver; spade player damage is 100 there — changed in `refine-tools-and-add-grenades`)
- [x] 5.3 End-to-end test: two headless clients on opposite teams, one shoots the other to death, the victim respawns after 5 s
- [ ] 5.4 Manual play test in the browser: build, dig, shoot each gun, die, respawn, switch teams — superseded by `pivot-to-roblox` (play test moves to Roblox Studio)
