# Design

## Context

Mesa is 512 m × 512 m with a ring-shaped river. Both old spawn points, (128, 256) and (384, 256) m, are in it, at 1 m height; the banks around them are at about 22 m. Imported AoS maps keep their spawn logic in Python scripts, which we never run, so their packages have no spawn areas.

## Decisions

### 1. Undecided players have a suggested team

The server still gives a new player the smaller team, but marks them as not having chosen (`Player.chosen`). The client uses the suggestion to load the map around that team's area and to place the overview camera; the team screen doesn't show it. They aren't counted in the numbers on the screen. Choosing the other team only means its area loads after the choice, which took under 4 s in Studio.

**Why not a third "no team" value:** every place that reads a team would need to handle it.

**No limit on uneven teams:** friends can play together, and switching was already free. To be revisited if teams end up lopsided.

### 2. The best of 64 random spots

Each spawn draws 64 random columns in the area, drops the ones over the sea, and takes the median height as the area's usual ground. It uses the first spot without a fault, or else the one with the fewest. Faults, worst first:

| Weight | Fault |
|---|---|
| 16 | a neighbouring block is higher, so the player would stand in a wall |
| 8 | another living player within 2 m |
| 4 | a living enemy within 40 m |
| 2 | more than 4 m above or below the usual ground (roofs, pits) |
| 1 | a drop of more than 1 m next to it (treetops, rims) |

Players always get a spot, even if the area has been dug up or overrun. It costs about 0.1 ms per spawn. With 32 draws, an area that was one quarter roof sometimes took the roof for the usual ground (1 test run in a few hundred spawns), hence 64.

**Why not fixed points:** players learn them and wait there, and digging or building can ruin them.

### 3. Mesa's areas

48 m × 128 m each: x 44–92 m (Blue) and x 420–468 m (Green), y 192–320 m. That is level ground 10–50 m behind each bank, with a bridge in front of it. 2,000 test spawns were all at 18–27 m height.

The areas are in `GameConfig`, not in the package, because Mesa's package isn't in git.

## Risks / Trade-offs

- **Someone who never chooses keeps a place on the server** until Roblox removes them for being idle (20 minutes).
- **Enemies in the area:** if they spread over all of it, a player can still spawn near one. Spawn protection (2 s) covers that.
