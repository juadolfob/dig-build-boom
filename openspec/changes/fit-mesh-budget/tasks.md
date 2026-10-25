Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Works together with `aos-water`.

## 1. Measure

- [x] 1.1 Budget probe in a Studio playtest: fixed-size triangles, dynamic-mesh cost, vertex and colour sharing; recorded in the design **[studio]**
- [x] 1.2 Quad counts per map and option (`tests/bench/merge_experiment.luau`, `tests/bench/view.luau`) **[lune]**

## 2. Mesher

- [x] 2.1 `Mesher.merge`: flat rectangles, runs along u and v, everything else unchanged **[lune]**
- [x] 2.2 Tests: a flat slab is one quad; colour sampled at thousands of points is unchanged **[lune]**

## 3. Renderer

- [x] 3.1 Merge before building meshes; builds in flight 4/2/1 by kept triangles; view distance 110 m **[check]**

## 4. Detail where the player looks, distant terrain

- [x] 4.1 `Shared.ViewPlan`: effective distance (near ring, view cone, behind ×2.5) and fitting a ranked list into the capacity; tests **[lune]**
- [x] 4.2 `Shared.TopSurface`: 2 m top-surface boxes (highest column, lowest neighbour, solid run, 4-bit colours, sea), merged into rectangles; tests and box counts (`tests/bench/far_terrain.luau`) **[lune]**
- [x] 4.3 `client/FarTerrain`: shaded cube template (plain-part fallback), boxes per column built nearest first, shown where the renderer has no detail, rebuilt on block changes and region loads **[check]**
- [x] 4.4 Renderer: ranking with a keep bias, learned capacity (lowered on budget refusals, probed upward), eviction, builds in flight by free capacity, column detail queries; overlay shows detail reach, boxes and capacity **[check]**

## 5. Playtest

- [ ] 5.1 Studio on Mesa and the 2 km map: detail to 110 m ahead, boxes elsewhere with face shading, turning around, no cracks along merged faces, build speed after joining **[studio]**
