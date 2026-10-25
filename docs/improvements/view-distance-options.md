# Drawing more of the world: options

In October 2026 the client's editable-mesh budget limited how much of the world was drawn in detail. These are the ways around it that were compared. Baking chunk meshes was chosen (`bake-chunk-meshes`). The others are kept here for when phones, longer views or busier maps need more.

## What Roblox allows

- **No custom shaders, compute or render-to-texture** (apart from ViewportFrames, which are UI). GPU voxel techniques such as raymarching or meshing on the GPU are impossible.
- **Editable meshes** share a client budget that depends on the device. On a desktop it holds about 70 000 triangles of fixed-size meshes, and each dynamic mesh alive takes a flat ~10 000 (at most 8). A mesh holds at most 20 000 triangles.
- **Parts and MeshParts cloned from one mesh** take nothing from that budget (the distant boxes rely on this).
- **Baked content** (`AssetService:CreateDataModelContentAsync`, since May 2026) takes nothing from the budget. It is paged to disk at about 50 bytes per triangle, and a discarded bake keeps its space until the session ends. A baked part is first drawn one frame after it is added, so the part it replaces must stay a few frames longer, or the chunk flickers.
- **Published games** need "Allow Mesh & Image APIs" (Game Settings → Security) for any editable mesh, which takes a 13+, ID-verified owner.

Measurements: `openspec/changes/fit-mesh-budget/design.md` and `openspec/changes/bake-chunk-meshes/design.md`.

## What a view needs

Triangles from the map centre after lossless merging (`tests/bench/merge_experiment.luau`):

| View | Mesa | 2 km map |
|---|---|---|
| To 110 m (the fog end) | 75 000 | 46 000 |
| To 128 m | 126 000 | 62 000 |
| To 128 m, colours ignored (option 3) | 54 000 | 10 000 |

Craters add faces, so busy matches need more.

## Before and after baking

Before (Studio playtest on Mesa, `fit-mesh-budget`):
- the debug overlay showed detail to about 101 m ahead and 21 to 101 m behind, depending on the moment;
- 250 to 300 chunk columns were drawn as boxes (4 500 to 5 300 box parts);
- the learned capacity sat at 61 000 triangles;
- in a few minutes the budget refused about 150 builds, and Roblox logged about 260 "Failed to create EditableMesh" errors.

After (Studio playtest on Mesa, 2026-10-25, measured through the Studio MCP server):
- 247 chunk parts baked and 8 editable (chunks changed in the last few seconds), and no boxes shown;
- detail to the edge of the fog in every direction: about 118 m ahead, 127 m to the sides, 117 m behind (part centres);
- no budget refusals or "Failed to create EditableMesh" errors in the log;
- 54 fps over a 2 s sample (Studio, Roblox's default 60 fps cap).

## Options not taken

Gameplay effect, best first:
- **Same picture:** options 1, 2, 6 and 7.
- **Same gameplay, different look:** options 3 and 5.
- **Changes gameplay:** options 4, 8 and 9.

| # | Option | Gain | Effort | Catch |
|---|---|---|---|---|
| 1 | **Bake settled chunks** (chosen) | The budget no longer limits the view | Medium | Disk space per bake until the session ends; settled chunks update about 2 frames late |
| 2 | Dynamic mesh pages | About 2× the triangles (~140 000) | Medium–high | Still a cap; relies on how Roblox counts dynamic meshes today |
| 3 | Colours in textures | 2.3× fewer triangles on Mesa, 6× on the 2 km map (measured) | High | Blocks blur up close |
| 4 | Coarser voxels far away | About 4× fewer triangles per level | Medium | Hides 1 m details at range; popping where levels meet |
| 5 | Skip chunks hidden behind hills | Large in canyons, nothing on hilltops | Medium | Pop-in when cresting a ridge |
| 6 | Per-chunk back-face culling | 2–4 % (measured) | Medium | Not worth it |
| 7 | Upload chunk meshes as assets | No budget | High | Uploads and moderation per map; edits still need editable meshes |
| 8 | Roblox terrain | Huge, cheap view | Low–medium | Smooth, 2 m voxels, about 20 materials |
| 9 | Server-built parts with streaming | Roblox streams and simplifies | Very high | Rewrite; every crater replicates part changes |

### 2. Dynamic mesh pages
**What:** pack many chunks into up to 7 dynamic meshes and edit them in place (remove a chunk's faces, add its new ones). A full dynamic mesh shows 19 800 triangles for a flat ~10 000 of budget, so the same budget shows about twice as much.

**When:** only if baking stops working (Roblox changes it, or `StorageLimitExceeded` on some devices) and the fallback's view is too short.

**Catch:** the cap stays, Mesa's 128 m view only just fits, and Roblox may start charging dynamic meshes by size. Removing faces, keeping each page under its limits and moving chunks between pages as the player walks all take work.

**Files:** `src/client/Renderer.luau`.

### 3. Colours in textures
**What:** merge faces by shape only and paint the per-block colours into an `EditableImage` atlas, baked along with the mesh. Measured: 54 000 instead of 126 000 triangles on Mesa to 128 m, and 10 000 instead of 62 000 on the 2 km map.

**When:** if drawing the baked view is too slow on phones, for distant chunks only.

**Catch:**
- textures are filtered, so per-block colours blur up close unless each block gets several texels;
- atlases need 1-texel gutters and lose sharpness at lower mipmaps;
- corner shading would have to go into the texture too.

**Files:** `src/shared/Mesher.luau`, `src/client/Renderer.luau`.

### 4. Coarser voxels far away
**What:** mesh distant chunks from a 2 m (or 4 m) version of the world, as in Minecraft's Distant Horizons. AoS maps are already 1 m per voxel, so the first real saving is at 2 m: about 4× fewer triangles per level.

**When:** only for views beyond the fog on big maps.

**Catch:** it changes gameplay. A one-block wall, a trench or a sniper's hole at range would look different from what is really there. Levels pop as players move, and seams need skirts.

### 5. Skip chunks hidden behind hills
**What:** horizon culling. Walk outward from the camera on the 2 m top-surface map, keep the highest elevation angle per direction, and skip chunks entirely below it.

**When:** if draw cost matters, for example on phones with long views.

**Catch:** the gain depends on the terrain (large in Mesa's canyons, nothing on hilltops), and terrain pops in when cresting a ridge unless the culling is conservative. With baking it no longer saves budget.

### 6. Per-chunk back-face culling
Drop each chunk's faces that point away from the camera, with a margin. Measured in `fit-mesh-budget`: 2–4 %, and chunks must be rebuilt as the camera moves. Not worth it.

### 7. Upload chunk meshes as assets
**What:** export each map's chunk meshes from the Rust tools and upload them through Open Cloud as mesh assets.

**When:** never, unless baked content gets a per-experience limit.

**Catch:** uploads and moderation for every map and every map update, and changed chunks still need editable meshes. Baking does the same within a session, with no uploads.

### 8. Roblox terrain
**What:** draw the world, or the distance beyond the fog, with Roblox's voxel terrain, which has its own level of detail and huge view distances.

**When:** at most as a horizon beyond the fog on very big maps.

**Catch:** terrain voxels are 4 studs (2 m), surfaces are smoothed, and colours come from about 20 materials. It doesn't look like AoS, and what you see stops matching what you collide with.

### 9. Server-built parts with streaming
**What:** build the world from Parts on the server, and let `StreamingEnabled` and Roblox's model level of detail handle distance.

**When:** no.

**Catch:** a rewrite of rendering and networking. Every crater splits parts that the server must replicate, and streaming can drop or simplify distant terrain on its own schedule.

## Other ideas

- **Flat shading and 4-bit colours on distant chunks:** 15 % fewer triangles on Mesa (`fit-mesh-budget` design), but chunks must be rebuilt as the camera moves.
- **Faster meshing** (the next limit once the budget is gone):
  - filling an editable mesh costs about 3.4 ms per 1 200 triangles of API calls, on top of `Shared.Mesher`;
  - bitmask ("binary") greedy meshing suits the mesher: a chunk row is 32 blocks, one 32-bit mask, so faces and runs come from `bit32` operations;
  - `Shared.Mesher` could also run in Parallel Luau actors, though editable meshes must still be filled on the main thread.
- **A horizon panorama beyond the fog:** draw distant terrain into an image with a heightmap renderer ("voxel space") and show it on a ring of panels around the player, updated as they move. It would only matter for views longer than the fog. Seeing further than BetterSpades' fog would also change sniping, so for now: no.
