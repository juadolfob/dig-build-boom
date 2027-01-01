# Proposal

## Why

Players are put on a team without being asked. On Mesa, both teams also always spawn on the same spot at the bottom of the river: the map has no spawn areas, so each team gets a single point, and since `aos-water` made the sea part of the solid floor, the search for dry ground accepts the river bed.

## What Changes

- **Choosing a team on joining:** the team screen opens over a view of the map, with the players on each team. The player spawns once they choose. Any team can be chosen.
- **Spawn spots:** each spawn is a random good spot in the team's area: dry, open, at the area's usual ground height, and away from enemies and other players.
- **Areas for maps without them:** set per map in the game configuration. Mesa gets one on each team's own bank of the river. Without an entry, a team gets an area in the middle of its half.
- **Dry ground** no longer includes the sea.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `game/teams`: Joining a team, Team spawn areas; new requirement Spawn spots.
- `client/hud`: Team choice.
- `server/hosting`: Game configuration.

## Impact

- Changed: `Shared.Match` (choice, spawn spots), `Shared.MapPackage` (fallback areas), `Shared.Session`, `client/Main.client`, `client/Hud`, `server/GameConfig`, `server/Main.server`.
- Protocol: `SV_JOINED` also says whether the player has chosen. Client and server ship together, so nothing else has to follow.
