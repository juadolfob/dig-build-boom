# Proposal

## Why

In play-testing, getting onto walls and quays felt stuck: a jump reaches 1.6 m and nothing more. We want climbing to feel fluid: grab ledges in reach and pull up onto them.

This change first also added floating and swimming out of deep water. Water is the AoS bottom layer again (`aos-water`), so those parts were dropped and only the ledge grab remains.

## What Changes

- **Ledge grab:** in the air, pressing or holding C grabs a ledge in front of the player within reach, between 1 m above their feet and 0.3 m above their head. While hanging they can look around but not use tools. Holding W climbs up (0.5 s of holding; releasing W pauses); crouch or C again lets go.
- The hanging and climbing poses (both arms up) are drawn by the player models defined in `match-betterspades-look`.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `player/movement`: new requirements Grabbing a ledge, Ledge reach, Hanging, Climbing up from a ledge, Letting go.

## Impact

- `Shared.Movement`: ledge detection, hang and climb states in the player body (deterministic, predicted and reconciled like the rest of movement).
- Input: a new action `Grab` (default C) in the input frame.
- Golden determinism value changes.
- **Differs from AoS:** AoS has no ledge grabbing. This changes how walls work: a jump plus a grab reaches ledges about 4.6 m up. That height is a tuning value to revisit after playtests.
