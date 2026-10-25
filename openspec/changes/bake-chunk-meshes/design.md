# Design

## Context

After `fit-mesh-budget`, each chunk mesh is a dynamic editable mesh copied into a fixed-size one that the chunk keeps. The client's editable-mesh budget holds about 70 000 triangles of those on a desktop, and every dynamic mesh alive takes a flat ~10 000. Mesa's view needs about 75 000 triangles to 110 m after merging, so the renderer ranks chunks, keeps the best ones within a learned capacity, and draws the rest as 2 m boxes.

`AssetService:CreateDataModelContentAsync(content)` (full release in May 2026) turns an editable mesh or image into static content for the session. Roblox's announcement says this content doesn't use the editable memory budgets and is paged to disk.

## Measurements

Studio playtests on a desktop, run through the Studio MCP server on 2026-10-24:

| | Result |
|---|---|
| Fixed-size meshes of 2 000 triangles that fit, nothing else held | 70 000 triangles |
| Baked meshes of 2 000 triangles shown as MeshParts | 100 (200 000 triangles), no failure |
| Fixed-size meshes that fit with those 100 baked meshes shown | 70 000 triangles (unchanged) |
| Bake of 200 / 2 000 / 19 800 triangles | 15 / 11 / 50 ms, yielding 0 / 1 / 4 frames |
| `CreateMeshPartAsync` from baked content | ~16 ms, yielding one frame |
| `CreateMeshPartAsync` from a fixed-size editable mesh (as before) | 0.1–1.5 ms, same frame |
| Bake and part per 1 200-triangle chunk, one at a time / 4 at a time | 33 ms / 22 ms per chunk |
| Frame time while baking 30 chunks back to back (idle: 16.6 ms) | 16.7 ms on average, 23 ms at worst; one 41 ms frame with 4 at a time |
| Filling the dynamic mesh with 1 200 triangles (Luau, unchanged) | 3.4 ms |
| Colours read back from baked content | unchanged |
| RAM after baking and discarding 60 meshes of 19 800 triangles | flat (2 585 → 2 587 MB) |
| Disk (`%LOCALAPPDATA%\Roblox\rbx-storage-sc\<process id>`) | ~50 bytes per triangle (60 KB per chunk); discarded bakes stay, even after garbage collection, until the session ends, when the folder empties |

A DevForum post reports `CreateMeshPartAsync` blocking the main thread for about 22 ms per call. Here the calls yielded instead, and frames kept their pace.

Drawing, measured with `Stats.SceneTriangleCount` each frame in a playtest (2026-10-25):
- a part on an editable mesh is drawn on the first frame after it is added, and a removed part disappears on the first frame;
- a baked part is first drawn one frame later, whether 1 or 8 are added at once;
- so replacing a chunk's parts with baked ones in the same frame left the chunk missing for exactly one frame, in 6 of 6 swaps (players saw whole chunks flicker during destruction, and 8 s later when changed chunks were baked);
- keeping the old parts 3 frames and at least 50 ms after the baked ones are added: no gap in 12 of 12 swaps;
- a baked part stays drawn after its source mesh is destroyed, including a fixed-size source still shown by another part (watched for 12 s).

Views from the map centre (merged quads × 2): Mesa needs 75 000 triangles to 110 m and 126 000 to 128 m; the 2 km map 46 000 and 62 000.

## Decisions

### 1. Settled chunks are baked

A chunk nobody has changed in the last 8 s is built as a dynamic mesh, baked, and the dynamic mesh is destroyed; its MeshPart comes from the baked content. It shows about two frames later than an editable one would, and holds nothing from the budget. The old mesh stays on screen until the new one replaces it.

### 2. Changed chunks stay editable

A chunk rebuilt within 8 s (`COOL_AFTER`) of a block change in or next to it is built as before, keeping a fixed-size copy, and shows in the same frame. Each frame, changed ("hot") chunks whose last change is 8 s old are baked from their fixed-size meshes (no meshing again), two at a time, and the editable meshes are freed once the baked parts replace them. Hot chunks may hold at most 20 000 triangles (`HOT_TRIANGLES`, less while the capacity is lower). Past that, builds are baked, and the hot chunks changed longest ago are baked early.

**Why not bake everything:** rebuilds would show two frames late, and every grenade would add a bake's worth of disk space (decision 4).

### 3. Edits first

Chunks marked by a block change go to the front of the build queue, ahead of chunks that are only loading.

### 4. Parking

A discarded bake keeps its disk space until the session ends (measured), and players often come back to the same places. So chunks leaving the view are hidden but kept, and shown again at once when they come back unchanged. They are dropped when their region unloads (beyond 264 m), which bounds how many are kept. Chunks holding editable meshes are cleared instead, to free the budget.

### 5. Capacity for editable meshes only

The learned capacity now counts hot meshes, plus 10 000 per build in progress:
- 60 000 at first; when the budget refuses a mesh, what is held minus 2 000; while baking, probed back up by 4 000 every 20 s until it reaches 60 000 again;
- builds in flight: 1, plus 1 per 10 000 the hot meshes leave free, at most 4;
- hot chunks get the capacity minus room for two builds.

While baking, the plan keeps every chunk in view, up to 600 000 drawn triangles (`MAX_DRAWN`) for devices that can't draw more.

### 6. Fallback

If 3 bakes fail in a row (a `CreateContentResult` other than Success: permission denied, storage limit exceeded, upload failed, unknown), baking stops for the session with a warning. Every chunk is then kept editable, ranked and fitted to the capacity, as in `fit-mesh-budget`.

### 7. Replaced parts stay until the baked ones are drawn

When baked parts replace a chunk's parts (a settled chunk rebuilt, or a changed chunk baked), the old parts and their editable meshes are destroyed 3 frames and at least 50 ms later (`RETIRE_FRAMES`, `RETIRE_SECONDS`). For those frames old and new overlap: identical where nothing changed, and where blocks changed, the old faces linger for about 50 ms. A chunk shown for the first time, or brought back from parking, keeps the distant boxes for the same 3 frames.

### 8. The view distance and the boxes stay

The fog is unchanged: BetterSpades' EXP2 fog is 98 % opaque at 128 m, and the linear fog to 110 m matches it (`match-betterspades-look`), so drawing further would show nothing. The distant boxes stay as placeholders for columns not built yet and for what a device can't draw.

## Alternatives

`docs/improvements/view-distance-options.md` compares the other options: dynamic mesh pages, colours in textures, coarser voxels far away, horizon culling, per-chunk back-face culling, uploaded mesh assets, Roblox terrain and server-built parts. None removes the budget limit both without changing what players see and as cheaply.

## Risks

- **New API.** Bake failures fall back (decision 6).
- **Disk per session:** about 60 KB per bake. Parking and hot chunks limit bakes to chunks never shown and to settled edits. Mesa's whole map is about 0.5 million triangles (25 MB); a long match with heavy destruction adds about 60 KB per settled chunk.
- **Rebuild latency:** settled chunks show changes about two frames late (distant craters, region loads).
- **Draw cost:** the whole view in detail is about 75 000 triangles on Mesa; still to measure on phones. `MAX_DRAWN` and the ranking remain to trim it.
- **Low disk space:** not measured how the client behaves when it can't page more content; `StorageLimitExceeded` falls back.
