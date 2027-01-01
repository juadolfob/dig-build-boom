# Rendering

Specs: `client/rendering`, `client/platform` (high frame rates). Decisions: P5, C1, C7, C11. Changes: `match-betterspades-look`, `aos-water`, `fit-mesh-budget`, `bake-chunk-meshes`, `support-high-frame-rates`. Code: `src/shared/Mesher`, `src/client/Renderer`, `src/shared/TopSurface`, `src/client/FarTerrain`, `src/client/Effects`.

## The look: BetterSpades

The world should look like BetterSpades (decision C7). Roblox has no custom shaders, so everything is **baked into vertex colours** when a chunk is meshed, and Roblox's own lighting is flattened:

| Effect | Rule (BetterSpades) |
|---|---|
| Face shading | the block's colour × top 1.0, bottom 0.5, ±x 0.75, −y 0.875, +y 0.625 |
| Corner shading | each face corner 1.0 minus 0.25 per solid block among its two side neighbours and its corner neighbour (0.25 when both sides are solid) |
| Sun shadow | up to 9 steps of 1 m up and 1 m toward −y; each solid step darkens by 18, 16, 14 … 2 out of 127 |
| Lighting | flat: no dynamic shadows, sun shading or time of day, so a block's colour depends only on its colour, shading and fog |
| Fog | linear from 0 to 110 m in the fog colour (the map's, changeable by the server), within 0.1 of BetterSpades' EXP2 fog 1 − e^(−(0.015·d)²) everywhere; the sky is drawn as fog-coloured slabs |
| Field of view | 70° vertical (setting 70–100°), 43° while aiming |
| Sea | the uncovered floor is drawn flat in the water colour (#2E6EA8), without corner shading or shadows |

**Why the view ends at 110 m:** Roblox only has linear fog. Linear fog to 110 m is the closest match to BetterSpades' EXP2 curve, which is already 98 % fog at 128 m, so anything further would be invisible. Drawing to 110 m in every direction is what AoS players see (decision C1).

## Meshing a chunk

`src/shared/Mesher` turns one 16 m chunk into quads, as pure Luau tested under Lune:
- **Which faces:** a face where a solid block meets air. Whole 1 m cells give 1 m quads; split or damaged cells give 0.5 m quads. Damaged blocks are darkened by up to 60 %.
- **Shading:** each quad corner carries its shaded colour (face × corner × sun shadow). The quad is split along the diagonal whose corners are less occluded, as BetterSpades does, so dark corners don't smear across the face.
- **Fast paths:** empty and unloaded chunks give nothing. A uniform chunk can only have faces on its outer cells, and none at all when every neighbouring chunk is uniformly solid, which skips most underground chunks.

### Merged faces

`Mesher.merge` (`fit-mesh-budget`) merges neighbouring quads **without changing the picture**:
- quads of one flat colour merge into rectangles;
- quads whose colour changes only along one direction merge into strips along the other, since interpolation along the strip is constant;
- anything else stays as it was.

Colours are compared at 8 bits per channel, the precision the renderer stores. A test samples thousands of points and checks the drawn colour is identical before and after.

**Why:** fewer triangles for the same picture. Mesa's 110 m view went from 134 000 to 75 000 triangles (and, before `aos-water` removed the hidden water, it needed 311 000).

## Roblox's limits

Measured in Studio playtests on a desktop (see the `fit-mesh-budget` and `bake-chunk-meshes` designs):

| Fact | Consequence |
|---|---|
| No custom shaders, compute or render-to-texture | Shading is baked; GPU voxel techniques are impossible |
| `EditableMesh`: a client budget of about **70 000 triangles** of fixed-size meshes; every dynamic mesh alive costs a flat ~10 000 (at most 8); 20 000 triangles per mesh | Editable meshes alone can't hold Mesa's 75 000-triangle view, let alone craters |
| A MeshPart goes blank when its editable mesh is destroyed | Editable chunks must keep their mesh alive |
| Parts or MeshParts cloned from one mesh cost nothing more | Distant terrain is clones of one cube |
| **Baked content** (`AssetService:CreateDataModelContentAsync`, May 2026) takes nothing from the budget: 100 baked meshes (200 000 triangles) on screen left the full 70 000 | Settled chunks are baked |
| Baking yields about a frame (50 ms for 19 800 triangles); `CreateMeshPartAsync` from baked content yields one frame; frames keep their pace | Baked chunks appear about two frames after they're built |
| A baked part is first drawn **one frame after it's added**; a removed part disappears at once (measured with `Stats.SceneTriangleCount`) | Replaced parts must stay a few frames longer, or chunks flicker |
| Each bake takes ~50 bytes per triangle on disk until the session ends, even when discarded | Don't bake unchanged chunks twice |
| Published games need "Allow Mesh & Image APIs" (owner 13+ and ID-verified) | A publishing prerequisite |

## How chunks are drawn

`src/client/Renderer`, one `ChunkState` per 16 m chunk in view.

1. **Plan:** every second, or when the camera moves 4 m or turns 10°, the renderer lists the chunks within 110 m and ranks them: near the camera and toward the view first. Build order follows that ranking.
2. **Build:** within the frame's build budget, it meshes the chunk (`Mesher.build` and `merge`) and fills a **dynamic** editable mesh. Large chunks are split at 9 900 quads. Each mesh is centred on its own bounding box, because Roblox culls by part bounds.
3. **Hot or cold:**
   - **cold** (nobody changed the chunk in the last 8 s): the dynamic mesh is **baked** and destroyed, and the MeshPart comes from the baked content. The chunk then holds nothing from the budget.
   - **hot** (changed in the last 8 s, while hot chunks fit): the dynamic mesh is copied into a **fixed-size** editable mesh that the chunk keeps, which shows in the same frame. So digging and craters update at once.
4. **Cool down:** each frame, hot chunks whose last change is 8 s old are baked from their fixed-size meshes, two at a time, without meshing again. The editable meshes are freed once the baked parts replace them. While hot chunks exceed their share, the ones changed longest ago are baked early.
5. **Swap without flicker:** when baked parts replace a chunk's parts, the old parts (and their editable meshes) stay 3 more frames and at least 50 ms, then go. A chunk drawn for the first time keeps the distant boxes for those 3 frames.
6. **Park:** a chunk that leaves the view is hidden but kept, and shown again at once if it comes back unchanged. Parked chunks are dropped when their region unloads (beyond 264 m), which bounds their number. Hot chunks leaving the view are cleared instead, to free the budget.
7. **Edits first:** a block change marks its chunk, and the neighbouring chunks within 1 m of it (faces and corner shading reach across the border), and puts them at the front of the build queue. The old mesh stays on screen until the new one replaces it.
8. **Streaming:** a chunk is built only once its region, and the regions its faces, corners and shadows read, have loaded. Loading a region rebuilds the chunks next to it.

**Why hot and cold:** baking everything would make every edit show about two frames late and use disk for every grenade, while keeping everything editable is what hit the budget.

**Why parking:** a discarded bake keeps its disk space for the session, and players come back to the same places.

**Why the swap overlap:** a 6-of-6 measured one-frame hole before the fix (whole chunks flickering during destruction, and 8 s later when changed chunks were baked), none in 12 swaps after it.

### Budgets

| Budget | Value | Why |
|---|---|---|
| Build time per frame | a quarter of the frame, between 1 and 10 ms; loading chunks rest when it is used up | Keeps 120–240 fps frames short, and a slow phone from spending a whole frame on one chunk |
| Builds in flight | 1, plus 1 per 10 000 triangles the editable capacity leaves free, at most 4 | Each build holds a dynamic mesh (~10 000 of budget) |
| Editable capacity | learned: 60 000 at first; when Roblox refuses a mesh, what's held minus 2 000; probed back up by 4 000 every 20 s | The budget depends on the device and isn't documented |
| Hot chunks | up to 20 000 triangles (less while the capacity is lower) | Leaves room for two builds |
| Drawn triangles | at most 600 000 while baking | A cap for weak devices; the ranking leaves the rest to boxes |

### When baking fails

If 3 bakes fail in a row (permission denied, storage limit exceeded, upload failed, unknown), baking stops for the session with a warning. The renderer goes back to the `fit-mesh-budget` behaviour:
- every chunk is kept editable;
- `src/shared/ViewPlan` ranks chunks by an effective distance: the real distance within 40 m or inside a 75° cone toward the view, 2.5 × otherwise, with built chunks counting 15 % nearer so the cone's edge doesn't flicker;
- chunks are kept in that order while their triangles fit the learned capacity, and the rest are drawn as boxes.

## Distant terrain

`src/shared/TopSurface` and `src/client/FarTerrain` draw boxes for every chunk column in view that isn't drawn in detail yet: while joining, while regions stream in, when a device can't draw more, and when baking is off.
- **The boxes:** each 2 m cell of a column becomes a box:
  - its top is the highest of its four 1 m columns, coloured like that column's top block at 4 bits per channel (the bare floor is the sea);
  - it reaches down to the lowest neighbouring top, so cliffs show their sides, but no further than the solid run under its top, so a bridge stays a deck.
  - Equal neighbours merge into rectangles: about 4 000 boxes for a whole 110 m view.
- **Free to draw:** every box is a clone of one 12-triangle MeshPart cube whose faces carry BetterSpades' face shading in grey, tinted by the clone's `Color`. Clones cost nothing from the editable budget. Plain Parts are used if the cube can't be made.
- **Built** nearest first within up to 2 ms per frame (an eighth of the frame at high frame rates). **Shown** only where the renderer has no detail.

## Results

Mesa, Studio on a desktop:

| | Detail reach | Boxes | Budget errors |
|---|---|---|---|
| `fit-mesh-budget` (2026-10-24) | ~101 m ahead, 21–101 m behind | 250–300 columns (4 500–5 300 parts) | ~260 refused meshes in a few minutes |
| `bake-chunk-meshes` (2026-10-25) | ~118 m ahead, 127 m to the sides, 117 m behind (part centres) | none once loaded | none |

## The debug overlay (F3)

Shows:
- frame rate and ping;
- chunks in view, queued, building and parked;
- drawn triangles, and those in editable meshes;
- detail reach ahead and behind;
- columns drawn as boxes, and box parts;
- whether baking is on, the learned capacity, and budget refusals;
- the last mesh failure;
- world memory, split cells, loaded regions;
- position, the last prediction correction, input sequence.

## Not done, and why

The other ways to draw more of the world, with their gains and gameplay effects, are in [../improvements/view-distance-options.md](../improvements/view-distance-options.md): dynamic mesh pages, colours in textures, coarser voxels far away, horizon culling, uploaded assets, Roblox terrain, server-built parts, faster meshing.
