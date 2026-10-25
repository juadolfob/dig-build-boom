# Proposal

## Why

We replaced Ace of Spades' water with deep water you can swim, float and dive in, and imported maps got 3 m of it under the whole map. That made the game more complex than the base game, and it cost a lot in rendering: on Mesa the water under the land produced 241 000 faces nobody can see (the land's undersides and the floor under the water), more than half of what the view needed. We go back to how water works in the base game and keep it simple for now.

## What Changes

- **Water is the bottom layer of the world, as in AoS.** The 1 m indestructible floor is the sea: it is solid to walk on, can't be dug, and is drawn as water wherever no block covers it. Digging down to it on land shows water, as in AoS.
- **Wading:** players whose feet are within 0.5 m of the water surface move with water friction (6/s instead of 4/s), so they walk at two thirds of the usual speed. Jumping works as on land.
- **Removed:** swimming, floating, diving, climbing out of the water and the underwater view. Removing a block never makes water (no flooding).
- **Importer:** the AoS water layer (z = 63) becomes the floor and the land sits directly on it, so imported maps are 64 m tall. The water depth option goes away.
- **Generated maps:** the testbed's lake and the 2 km map's lakes are open sea at the floor.
- `add-swimming-and-ledge-grab` keeps only the ledge grab and becomes `add-ledge-grab`.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `player/movement`: Collision box, Acceleration and friction, Speed factors and Gravity lose their water cases; Swimming is removed; Wading becomes wading in the sea.
- `world/voxel-grid`: blocks are air or solid; the water level, static water, flooding and placing in water are removed; new requirement Sea at the bottom.
- `world/map-import`: the AoS water layer becomes the floor; no added water.
- `client/rendering`: the sea is drawn flat in the water colour; transparent water and the underwater view are removed.

## Impact

- `Shared.Movement` (golden determinism value changes), `Shared.World` (no water rule), `Shared.Mesher` (sea faces), `Shared.PlayerSim`, `Shared.Match` and the client (no swimming pose or underwater fog).
- `crates/tools`: importer layout, testbed, `bigmap`, overview colours. Mesa must be imported again from its `.vxl`.
- Packages keep a water block kind in their encoding, but no tool produces it any more.
