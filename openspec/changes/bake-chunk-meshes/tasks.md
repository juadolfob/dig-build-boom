Verification tags: **[lune]** automated Lune tests · **[check]** StyLua + luau-lsp · **[studio]** manual Studio playtest. Builds on `fit-mesh-budget`.

## 1. Measure

- [x] 1.1 Studio probes: baked meshes don't use the budget; bake and part costs; frame time; colours; RAM and disk after discarding bakes; recorded in the design **[studio]**
- [x] 1.2 Triangles per view to 110 and 128 m, and with colours ignored, for the options document **[lune]**

## 2. Renderer

- [x] 2.1 Settled chunks baked (`CreateDataModelContentAsync`); changed chunks editable for 8 s after a change, then baked from their fixed-size meshes **[check]**
- [x] 2.2 Changed chunks first in the build queue; chunks out of view parked until their region unloads **[check]**
- [x] 2.3 Capacity for editable meshes only, a drawn-triangle limit while baking, fallback after 3 failed bakes **[check]**
- [x] 2.4 Overlay: drawn and editable triangles, parked chunks, baking state **[check]**
- [x] 2.5 No flicker: parts replaced by baked ones stay 3 frames and 50 ms; chunks shown for the first time keep the distant boxes for 3 frames; A/B measured in Studio (6 of 6 swaps flickered before, 0 of 12 after) **[studio]**

## 3. Docs

- [x] 3.1 `docs/improvements/view-distance-options.md` with the options not taken; decision log, Roblox follow-ups, README and the `fit-mesh-budget` design updated **[check]**

## 4. Playtest

- [x] 4.1 Studio on Mesa: the whole view in detail in every direction, no budget warnings, boxes only while loading; frame rate (recorded in `docs/improvements/view-distance-options.md`) **[studio]**
- [ ] 4.2 Digging and grenades: holes show at once, and the changed chunks are baked about 8 s later (overlay: editable triangles back to 0) **[studio]**
- [ ] 4.3 Walking away on the 2 km map and back: parked chunks shown again without rebuilding; session storage size **[studio]**
