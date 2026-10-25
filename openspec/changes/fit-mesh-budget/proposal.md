# Proposal

## Why

In a Studio playtest on Mesa the world showed as scattered pieces in the sky: the client's editable-mesh budget filled up and the renderer shrank the view to 36 m (the target is 136 m). The view needed 487 000 triangles; the budget holds about 70 000.

## What Changes

- **Measure the budget** and record it: fixed-size meshes cost their triangle count, about 70 000 in all on a desktop, whatever their vertices or colours; every dynamic mesh alive costs a flat ~10 000, empty or full.
- **Merge faces** before building meshes, without changing the picture: flat faces of one colour into rectangles, faces whose shading only changes in one direction into strips along the other.
- **Build fewer chunks at once** as the kept meshes fill the budget (4, then 2, then 1), since each build holds a dynamic mesh.
- **Stop the view where the fog ends** (110 m): nothing beyond is visible.
- Together with `aos-water` (no hidden water under the land), Mesa's view drops from 487 000 to 74 000 triangles, the 2 km map's to 46 000.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `client/rendering`: View distance becomes the fog distance with a shrinking fallback; new requirement Merged faces.

## Impact

- `Shared.Mesher.merge`, `client/Renderer` (merge, builds in flight, view distance), benchmarks `tests/bench/view.luau` and `tests/bench/merge_experiment.luau`.
