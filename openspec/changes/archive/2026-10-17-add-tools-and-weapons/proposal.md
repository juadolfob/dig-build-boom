# Proposal

## Why

Players can join and walk around, but can't do anything yet. Ace of Spades is about digging, building and shooting. This change adds the AoS 0.75 tool set (spade, blocks, rifle, SMG, shotgun), plus health, death and respawn, and two teams so fights have sides. It's built on the server-authoritative model from `define-core-foundation`.

## What Changes

- **Two teams** (Blue and Green). New players go to the smaller team and can switch. No objectives yet; CTF and Territory Control come in a later change.
- **Health and death**: 100 HP, damage from weapons, the spade and falls. On death, a 5 s respawn timer with a weapon choice, then 2 s of spawn protection that ends as soon as you shoot.
- **Tools**: spade, block, gun. Switch with 1–3 or the mouse wheel. Ammo, blocks and health refill on respawn.
- **Building**: one click places a **1 m block** (2×2×2 small blocks, aligned to the 1 m grid). Holding **Shift or Alt** places a single **0.5 m** block. Reach is 5 m. Blocks come from a stock of 100 small-block units, and digging gives 1 back per block. Choose colours from a palette or pick one up from the world.
- **Spade**: left click hits; 2 hits break one 0.5 m block, and a hit also damages players. Right click digs a 1 × 1 × 3 m column (2 × 2 × 6 blocks), at most once per second.
- **Block damage**: blocks have 100 HP. Shooting or hitting them wears them down, and they heal after 10 s untouched.
- **Weapons**: rifle, SMG and shotgun with AoS 0.75 values: fire rate, magazine and reserve, reload, spread, recoil, damage per hit zone (head, torso, arms, legs), and block damage.
- **Server-side hit detection** with up to 250 ms of lag compensation (decision N2).
- **HUD**: health, ammo, tool bar, block count, colour palette, crosshair, kill feed, respawn countdown, plus team and weapon choice screens.
- **Placeholder visuals**: simple voxel shapes made in code for the held tool and for players in team colours, plus bullet tracers. Real models come with `add-asset-pipeline`.
- **BREAKING (protocol)**: the protocol version goes up to 2. Version-1 clients are rejected, and browser clients reload once to update.

## Capabilities

### New Capabilities
- `game/teams`: two teams, joining and balancing, switching, friendly fire, spawn areas per team.
- `player/health`: health, taking damage, death, respawn timer, spawn protection, applying fall damage.
- `tools/inventory`: tools carried, switching, ammo and block stock, refilling on respawn, default keys for tools.
- `tools/building`: placing 1 m and 0.5 m blocks, reach, stock cost, colour choice and colour picking.
- `tools/spade`: spade hits, digging single blocks and columns, damage to players.
- `world/block-damage`: block health, damage from tools and weapons, healing.
- `combat/weapons`: rifle, SMG and shotgun behaviour and values.
- `combat/hit-detection`: server-side hits, lag compensation, hit zones, bullets blocked by terrain.
- `client/hud`: what the player sees: status bars, tools, palette, kill feed, choice screens, tracers.

### Modified Capabilities
_None._ The foundation's capabilities (`net/protocol`, `net/sync`, `client/input`) are still in the unarchived `define-core-foundation` change, so this change adds its own capabilities and keeps the foundation's requirements unchanged. The protocol version bump is an implementation detail of `net/protocol`'s existing version rules.

## Impact

- `crates/sim`: new modules for hit zones, raycasting, weapon and tool rules, and building geometry, shared by client and server.
- `crates/proto`: version 2. Input frames gain tool, buttons and fine-placement state, plus the client's view tick. New messages for shots, damage, deaths, respawns, team and weapon choice, inventory, block damage, and colour.
- `crates/server`: inventory, health, teams, respawn, a position history for lag compensation, and building and digging rules.
- `crates/client`: HUD, choice screens, held-tool and player placeholder meshes, tracers, local prediction of ammo and cooldowns.
- `docs/decisions.md`: record the building decisions (1 m blocks by default, Shift/Alt for 0.5 m, 100-unit stock).
- Depends on `define-core-foundation` (the code is implemented, its manual checks are still open).
