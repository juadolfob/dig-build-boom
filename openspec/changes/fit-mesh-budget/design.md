# Design

## Context

Chunks are 16 m editable meshes. Each is built as a dynamic `EditableMesh`, copied into a fixed-size one (`CreateEditableMeshAsync(…, {FixedSize = true})`) that its `MeshPart` keeps, and the dynamic one is destroyed. Vertices, colours, normals and UVs are already shared within a mesh.

## Measurements

Studio playtest, desktop, a client with nothing else loaded (probe run through the Studio MCP server):

| Held while filling fixed-size meshes of 2 000 triangles | Triangles that fit |
|---|---|
| nothing | 70 000 |
| nothing, unshared vertices | 70 000 |
| nothing, a distinct colour per quad | 70 000 |
| 1 dynamic mesh (empty or 19 800 triangles) | 60 000 |
| 3 full dynamic meshes | 40 000 |
| 4 empty dynamic meshes | 30 000 |

8 dynamic meshes of 19 800 triangles fit on their own (158 000 triangles).

So the budget is a triangle count for fixed-size meshes, and a flat ~10 000 per dynamic mesh. The renderer used to build 4 chunks at once, which held 40 000 of the 70 000 while building.

Quads (2 triangles each) the view needs, 110 m around the map centre (`tests/bench/merge_experiment.luau`):

| | Mesa | 2 km map |
|---|---|---|
| Before (136 m view, water under the land) | 243 600 | 71 600 |
| 110 m view | 155 400 | 47 400 |
| Without the hidden water (`aos-water`) | 67 000 | 47 400 |
| Merged | 37 400 | 23 200 |

Per-chunk back-face culling (dropping the faces of a chunk that point away from the camera, with a margin) saved only 2–4 %, so it isn't worth the rebuilds when the camera moves.

## Decisions

### 1. Lossless merging

`Mesher.merge` groups quads by direction, plane and size, and merges neighbours when the colour drawn at every point stays the same:
- quads whose four corners share one colour merge into rectangles (grown along u, then v);
- quads whose colour changes only along v (both u-corners equal at each v) merge in runs along u, and the other way round; interpolation along the run is constant, so either triangle diagonal draws the same;
- anything else stays as it was, with its own diagonal.

Colours are compared at 8 bits per channel, the precision the renderer stores. A test samples thousands of points and checks the drawn colour before and after merging.

Merged quads create T-junctions (a long edge next to several short ones). If single-pixel cracks show along them in playtests, overlap merged edges by a fraction of a stud.

### 2. Builds in flight follow the budget

4 at once while the kept meshes hold under 25 000 triangles, 2 under 40 000, then 1.

### 3. View distance = fog end

Linear fog reaches the fog colour at 110 m (`Effects.FOG_END`); chunks whose nearest point is further away are invisible, so they aren't kept.

### 4. Detail where the player looks

`Shared.ViewPlan` ranks every chunk in view by an effective distance: its real distance when it is within 40 m or inside a 75° half-angle cone around the view direction (wider than the 51° half-angle of a 70° 16:9 view, so turning a little shows detail), and 2.5 times it otherwise. Chunks are kept in that order while their triangles (from their last meshing, 400 if never meshed) fit the capacity; the first that doesn't fit ends the list, so a nearer chunk never loses to a farther one. Chunks within 40 m and empty chunks are always kept. Built chunks rank as if 15 % nearer, so the edge of the cone doesn't flicker between built and evicted.

On Mesa the near circle plus the cone is about half of the 110 m circle's area, so about 37 000 of the 74 000 triangles: the view ahead fits in detail to 110 m with room for building and busier spots.

### 5. Distant terrain outside the budget

Everything not drawn in detail is drawn as boxes (`Shared.TopSurface`, `client/FarTerrain`):
- each 2 m cell of a 16 m column becomes the top of its highest 1 m column, coloured like its top block rounded to 4 bits per channel (the bare floor is the sea);
- it reaches down to the lowest neighbouring top, so steps and cliffs show their sides, but not past the solid run under its top, so a bridge deck stays a deck;
- equal neighbouring cells merge into rectangles.

The boxes are clones of one MeshPart on a 12-triangle fixed-size cube whose faces carry the BetterSpades face shading in grey; each clone's `Color` tints it. Measured on the 110 m view: about 4 000 boxes on Mesa and the 2 km map, 2 300 on the testbed (24–36 per column). They cost nothing from the editable-mesh budget, so the whole circle is always covered: turning around shows the coarse shape at once while detail is rebuilt nearest first.

If the cube can't be made, plain Parts are used (no face shading).

### 6. A learned capacity instead of a shrinking circle

The renderer keeps kept-mesh triangles under a capacity: 60 000 at first; when the budget refuses a mesh, what is kept minus 2 000; every 20 s without a refusal, while chunks are left out, 4 000 more. Each plan evicts the chunks that no longer fit. Chunks being built at once follow the free capacity: 1, plus 1 per 10 000 free, at most 4.

**Alternatives considered:** horizon (occlusion) culling ranks hidden chunks lower, but gains depend on the terrain and it pops when cresting a hill; flat shading and 4-bit colours on distant detailed chunks save 15 % on Mesa but need rebuilds as the camera moves. Both can be added to the ranking later.

## Risks

- **Box shading relies on `Color` tinting the cube's vertex colours,** as the chunk renderer assumes when it sets its parts' colour to white. To check in a Studio playtest; the plain-part fallback loses only the shading.
- **Pop-in of detail** behind the player after turning, softened by the boxes and the fog.

## Later

`bake-chunk-meshes` takes settled chunks out of the budget altogether (baked static content), so decisions 4 to 6 now only apply when baking fails. The ideas below, and the others that were compared, are kept in `docs/improvements/view-distance-options.md`.

- **Dynamic pages:** a full dynamic mesh (19 800 triangles for ~10 000 of budget) is twice as efficient as fixed-size copies. Packing chunks into up to 7 dynamic meshes edited in place would allow ~140 000 triangles, at the cost of in-place face removal and bounds handling. Worth it if bigger views or busier maps need it.
- **Flat shading far away:** colours at 4 bits and no corner shading beyond 72 m saves another 15 % on Mesa, but chunks would have to be rebuilt as the camera moves.
