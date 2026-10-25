Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Works together with `aos-water`.

## 1. Measure

- [x] 1.1 Budget probe in a Studio playtest: fixed-size triangles, dynamic-mesh cost, vertex and colour sharing; recorded in the design **[studio]**
- [x] 1.2 Quad counts per map and option (`tests/bench/merge_experiment.luau`, `tests/bench/view.luau`) **[lune]**

## 2. Mesher

- [x] 2.1 `Mesher.merge`: flat rectangles, runs along u and v, everything else unchanged **[lune]**
- [x] 2.2 Tests: a flat slab is one quad; colour sampled at thousands of points is unchanged **[lune]**

## 3. Renderer

- [x] 3.1 Merge before building meshes; builds in flight 4/2/1 by kept triangles; view distance 110 m **[check]**

## 4. Playtest

- [ ] 4.1 Studio on Mesa and the 2 km map: full view without "memory budget" warnings, no cracks along merged faces, build speed after joining **[studio]**
