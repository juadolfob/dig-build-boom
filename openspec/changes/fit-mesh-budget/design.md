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

## Later

- **Dynamic pages:** a full dynamic mesh (19 800 triangles for ~10 000 of budget) is twice as efficient as fixed-size copies. Packing chunks into up to 7 dynamic meshes edited in place would allow ~140 000 triangles, at the cost of in-place face removal and bounds handling. Worth it if bigger views or busier maps need it.
- **Flat shading far away:** colours at 4 bits and no corner shading beyond 72 m saves another 15 % on Mesa, but chunks would have to be rebuilt as the camera moves.
