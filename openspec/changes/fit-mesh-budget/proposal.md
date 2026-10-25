# Proposal

## Why

In a Studio playtest on Mesa the world showed as scattered pieces in the sky: the client's editable-mesh budget filled up and the renderer shrank the view to 36 m (the target is 136 m). The view needed 487 000 triangles; the budget holds about 70 000.

## What Changes

- **Measure the budget** and record it: fixed-size meshes cost their triangle count, about 70 000 in all on a desktop, whatever their vertices or colours; every dynamic mesh alive costs a flat ~10 000, empty or full.
- **Merge faces** before building meshes, without changing the picture: flat faces of one colour into rectangles, faces whose shading only changes in one direction into strips along the other.
- **Build fewer chunks at once** as the kept meshes fill the budget (4, then 2, then 1), since each build holds a dynamic mesh.
- **Stop the view where the fog ends** (110 m): nothing beyond is visible.
- **Detail where the player looks:** chunks are ranked (near, then toward the view direction, then behind) and kept in that order while they fit a capacity learned from the budget, instead of shrinking the whole circle.
- **Distant terrain outside the budget:** chunks without detail are drawn as boxes following the top surface at 2 m (about 4 000 for the whole view), tinted copies of one shaded cube, so the full circle is always covered.
- Together with `aos-water` (no hidden water under the land), Mesa's view drops from 487 000 to 74 000 triangles, the 2 km map's to 46 000.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `client/rendering`: new requirements Merged faces and Distant terrain. This change also made View distance the fog distance (110 m), drawn in detail as far as the budget allows. `bake-chunk-meshes` replaced that requirement before this change was archived, and the main specs were synced with both, so this delta no longer carries it.

## Impact

- `Shared.Mesher.merge`, `Shared.ViewPlan`, `Shared.TopSurface`, `client/Renderer` (merge, ranking, capacity, eviction), new `client/FarTerrain`; benchmarks `tests/bench/view.luau`, `tests/bench/merge_experiment.luau`, `tests/bench/far_terrain.luau`.
