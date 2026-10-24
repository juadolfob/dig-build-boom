# Design

## Context

- `support-large-maps` gives each package an overview image (at most 512 × 512 pixels, 1–8 m per pixel, colour and top height) and streams 64 m regions to players.
- The Roblox client can draw pixels with `EditableImage` (`AssetService:CreateEditableImage`, `WritePixelsBuffer`). This is allowed by the same *Allow Mesh / Image APIs* setting as the terrain meshes, but it has its own memory budget.

## Decisions

### Two images
- **Overview image** (up to 512 × 512, 1 MB). Built once from the package's overview. Used by the full map.
- **Local image** (256 × 256 at 1 m per pixel, 256 KB). Built from the loaded regions. The minimap shows a 128 m window of it.

A big map's overview is 4 m per pixel, too coarse for a 128 m minimap. The regions near the player are always loaded (200 m radius), so the local image can be exact.

### Top maps per region
- **On load:** when a region loads, the client computes its top map (64 × 64 columns: the colour of the highest non-air block, water drawn in the water colour). Scanning skips uniform-air chunks 16 m at a time, so a column costs a few lookups. Work is spread across frames with a 2 ms budget.
- **On block change:** recompute that one column, update the local image pixel and, scaled, the overview pixel.
- **Changes in unloaded regions** (every player receives all block changes):
  - a block placed above the overview's stored height for that pixel replaces the pixel's colour and height;
  - a block removed at the stored height darkens the pixel, because the new top isn't known.

### Local image follows the player
The local image covers 4 × 4 regions (256 m) aligned to the region grid. When the player's 128 m window would leave it, the image re-centres: the region top maps are copied row by row into one RGBA buffer, then written with a single `WritePixelsBuffer`. Regions that aren't loaded fall back to the overview, scaled up.

### Drawing
- **Minimap:** an `ImageLabel` in a clipping frame. `ImageRectOffset` and `ImageRectSize` select the 128-pixel window, so moving costs no pixel writes. Grid lines are thin frames on 64 m lines; the player arrow is a text glyph rotated with the view's yaw; teammates are small dots.
- **Full map (M):** the overview image, scaled to 70% of the screen height, with sector labels.
- Image +x points right and +y points down, as in AoS's minimap.
- **If creating an EditableImage fails** (budget): the minimap shows a message, and the full map tries half resolution.

### Scores
- **Counting:**
  - `Match` keeps `kills` and `deaths` per player and a score per team;
  - a kill counts when the killer and victim differ and are on different teams;
  - grenade suicides and falls count as deaths only, and changing team doesn't count.
- **Sending:** every 60 ticks, `SV_SCORES` sends both team scores and, per player, id, kills, deaths and ping in ms (u16).
- **Ping:** the server script reads `Player:GetNetworkPing()` and passes it to the match.
- **Scoreboard:** a panel shown while the key is held, rebuilt only when the scores change.

## Risks / Trade-offs

- **Unknown EditableImage memory budget.** Two images, about 1.3 MB in total, is small next to the meshes.
- **Unloaded parts of the full map can be slightly stale** (darkened pixels) until a player loads them.
