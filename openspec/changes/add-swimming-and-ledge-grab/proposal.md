# Proposal

## Why

In play-testing, swimming felt stuck. Buoyancy stops with the eye exactly at the water line, so players see half underwater. Getting out of the water onto a bank or quay is nearly impossible, because the 1 m climb needs the feet near the top. We want water and climbing to feel fluid: float with the head out, swim out onto low banks, and grab ledges to pull up onto higher ones.

## What Changes

- **Floating:** in deep water players float with their eye 0.5 m above the surface (head and shoulders out). Crouch dives.
- **Climbing out of the water:** holding jump while swimming into a bank whose top is at most 1 m above the water lifts the player onto it. Against higher walls, holding jump pushes them up the wall until their feet reach the surface, from where they can grab the edge.
- **Ledge grab:** in the air or in water, pressing or holding C grabs a ledge in front of the player within reach, between 1 m above their feet and 0.3 m above their head. While hanging they can look around but not use tools. Jump climbs up over 0.5 s; crouch or C again lets go.
- **Wading** is redefined so it doesn't overlap floating.
- The hanging and climbing poses (both arms up) are drawn by the player models defined in `match-betterspades-look`.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `player/movement`:
  - Swimming changes (diving, rising to the float height).
  - Wading is narrowed to shallow water.
  - New requirements: Floating at the surface, Climbing out of the water, Grabbing a ledge, Climbing up from a ledge, Letting go.

## Impact

- `Shared.Movement`: buoyancy target, water exit, ledge detection, hang and climb states in `PlayerBody` (all deterministic, predicted and reconciled like the rest of movement).
- Input: a new action `Grab` (default C) in the input frame.
- Golden determinism value changes.
- **Differs from AoS:** AoS has neither floating with the head out nor ledge grabbing. This changes how walls work: a jump plus a grab reaches ledges about 4.6 m up. That height is a tuning value to revisit after playtests.
