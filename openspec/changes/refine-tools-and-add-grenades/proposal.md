# Proposal

## Why

The first play test showed problems with the tools:
- The spade's 3 m column dig was too strong with 1 m blocks.
- The spade had no way to work at 0.5 m.
- A stock of 100 small units felt like very few blocks.
- Players couldn't see where a block would go or what the spade would remove.

AoS grenades are missing. Testing all of this needs a god mode.

## What Changes

- **Spade:**
  - Left click damages the aimed 1 m block (2 × 2 × 2 blocks), which breaks in two hits as in AoS.
  - Right click carves the single aimed 0.5 m block in one hit, at the same 0.2 s rate.
  - **BREAKING:** the column dig is removed.
- Spade damage to players becomes 100, piqueserver's default (was 80).
- **Block stock:** 64 blocks of 1 m (512 half-meter units). A 1 m block costs one block of stock and a 0.5 m block costs one eighth. The HUD counts whole 1 m blocks.
- **Ghost block:** while holding blocks, a translucent copy of the block in the current colour shows exactly where it will go. It is red when the placement isn't allowed.
- **Spade preview:** an outline shows the 1 m block the left click will hit, with the 0.5 m block the right click will carve highlighted inside it.
- **Grenades** (AoS rules):
  - 3 per life, key 4;
  - pull the pin on press and throw on release; the fuse is 3 s and cooking it too long makes it explode in hand;
  - bouncing flight;
  - damage 4096 / d², up to 100, through open space only;
  - destroys a 3 × 3 × 3 m crater.
- **God mode** for debugging, only in Studio and for developer accounts: no damage, and endless ammo, blocks and grenades. It is switched on from the game menu, a new menu that this change adds.
- **War mode** (H) for testing destruction, for the same players: every bullet that hits something explodes there like a grenade. It comes with god mode.

## Capabilities

### New Capabilities
- `combat/grenades`: carrying, cooking and throwing, flight, explosion damage, crater, what everyone sees.
- `game/god-mode`: who may use it, how to switch it, what it does, what others see; war mode.

### Modified Capabilities
- `tools/spade`: 1 m hits on left click, 0.5 m carving on right click, column dig removed, 100 player damage, target preview.
- `tools/inventory`: four tools, a stock of 64 blocks of 1 m, 3 grenades, key 4, right-click meaning.
- `tools/building`: cost in half-meter units with 1 m blocks costing one block, ghost block preview.
- `player/health`: grenades as a damage source and kill cause.
- `client/hud`: stock shown in 1 m blocks, grenade count, game menu.

## Impact

- `Shared.Tools`, `Shared.Building` and new `Shared.Grenade` (Luau). Server combat and the god-mode flag; client previews, HUD and game menu.
- Protocol: grenade throw and explosion events, god-mode request and state, new kill cause.
- `docs/decisions.md`: D14 and D15 change; D17 (grenades) and D18 (god mode) are new.
- Depends on `pivot-to-roblox` (implemented in the Luau code base).
