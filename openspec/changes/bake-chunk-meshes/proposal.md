# Proposal

## Why

The client's editable-mesh budget (about 70 000 triangles on a desktop) still decides how much of the world is drawn in detail. Mesa's 110 m view needs about 75 000 triangles after merging, more with craters, so the renderer keeps running into the budget. In one Studio playtest it logged about 260 refused meshes and drew 250 to 300 chunk columns as 2 m boxes, which hide trenches, tunnels and small holes at range.

Since May 2026, Roblox can bake an editable mesh into static content (`AssetService:CreateDataModelContentAsync`), which takes nothing from the budget. Measured in Studio: with 100 baked meshes of 2 000 triangles on screen, the budget still held its full 70 000 triangles of editable meshes.

## What Changes

- **Finished chunks are baked:** each chunk mesh is built as a dynamic editable mesh, baked, and shown from the baked content, so it holds nothing from the budget. The whole view is drawn in detail, in every direction.
- **Changed chunks stay editable for a while:** a chunk rebuilt within 8 s of a block change in or next to it keeps a fixed-size editable mesh as before, so digging and craters still show in the same frame. 8 s after its last change, it is baked from that mesh and the mesh is freed.
- **Block changes are rebuilt first,** ahead of chunks that are only loading.
- **Chunks leaving the view are parked** (hidden but kept) until their region unloads, so coming back needs no new bake: a discarded bake keeps its disk space until the session ends.
- **The learned capacity only covers editable meshes** (changed chunks and builds in progress). If baking fails 3 times in a row (permission, storage limit, upload failure), the renderer goes back to the `fit-mesh-budget` behaviour.
- The distant boxes stay, as placeholders while chunks are built (joining, streaming) and for whatever a device can't draw.
- The view distance stays at the fog end (110 m), which already matches BetterSpades' fog.
- The other ways considered to draw more of the world are documented in `docs/improvements/view-distance-options.md`.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `client/rendering`: View distance (every chunk in view in detail, instead of as far as the budget allows) and Distant terrain (only while chunks are built, or beyond what the device draws); new requirement Edits first.

## Impact

- `client/Renderer` (baking, changed and settled chunks, parking, capacity, fallback) and the debug overlay in `client/Main.client`.
- Builds on `fit-mesh-budget`: archive that change first.
- Published games still need "Allow Mesh & Image APIs": baking starts from editable meshes.
