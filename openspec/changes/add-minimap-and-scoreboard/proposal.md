# Proposal

## Why

Every BetterSpades screenshot shows the minimap in the top-right corner, and AoS players rely on it to find their way, see where teammates are and read sector callouts. Tab shows the scoreboard. Neither exists yet, and on maps up to 2 km a map is even more necessary.

## What Changes

- **Minimap** (top right, as in BetterSpades):
  - a 128 m window around the player, drawn at 1 m per pixel from the regions the player has loaded, and updated live as blocks change;
  - a 64 m grid;
  - the player as a cyan arrow pointing where they look, and teammates as dots in the team colour. Enemies are never shown.
- **Full map (M):**
  - the whole map from the package's overview image, with live updates;
  - 64 m sector labels (columns A, B, C…, rows 1, 2, 3…);
  - the same player and teammate markers.
- **Scoreboard (hold Tab):**
  - Blue and Green side by side with their team scores;
  - each player's kills, deaths and ping, best first, with your own row highlighted.
- **Scores on the server:**
  - killing an enemy gives the killer a kill and their team a point;
  - every death counts, except changing team;
  - the server sends scores to everyone at least once a second.

## Capabilities

### New Capabilities
- `game/scores`: kills, deaths, team score and how they reach players.

### Modified Capabilities
- `client/hud`: adds the minimap, the full map and the scoreboard (new requirements only).

## Impact

- `Match` keeps kills and deaths, and its pings come from the Roblox server script. `Protocol` gains `SV_SCORES`, and `Session` keeps the scores.
- New client modules: `MapView` (minimap and full map, EditableImage) and `Scoreboard`.
- New key bindings: M for the map, Tab for the scoreboard.
- Uses the overview image and region streaming from `support-large-maps`.
