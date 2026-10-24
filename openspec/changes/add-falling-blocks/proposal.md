# Proposal

## Why

In AoS, cutting a structure loose from the ground makes it fall. Without that, players leave floating bridges and towers hanging in the air, and undermining a fort does nothing. This was decided early on (D11): the server finds cut-off groups and removes them, and clients animate the fall. It's the last core AoS world rule we're missing.

## What Changes

- After blocks are removed (by spade, bullets, grenades or anything else), the server checks whether the blocks next to them are still connected to the indestructible floor through solid blocks. Any group that isn't gets removed and announced to everyone.
- The check is fast on big maps:
  - it searches downward first, so most checks follow a column straight to the floor;
  - it moves through whole 1 m cells, only stepping into 0.5 m blocks where there's half-meter detail;
  - it jumps through solid 16 m chunks in one step;
  - results are shared between all the removals in a tick, with a per-tick work budget and a per-search limit. A group too big to check stays up.
- Clients animate each fallen group as one falling piece: merged boxes, gravity, a slight tumble, and debris when it hits the ground. This uses no editable-mesh memory.
- Falling blocks don't hurt anyone and give no blocks back.

## Capabilities

### New Capabilities
- `world/structural-collapse`: when groups of blocks fall, how support is decided, limits, what everyone sees.

### Modified Capabilities
_None._

## Impact

- New `Shared.Collapse` (pure, tested with Lune).
- `Match` gathers removals each tick, runs the check and broadcasts `SV_COLLAPSE`.
- `Protocol` gains the collapse message. `Session` applies collapses (queued for regions still loading).
- New client `FallingBlocks` module for the animation.
- Builds on `support-large-maps` (sparse chunks, uniform-chunk lookups).
