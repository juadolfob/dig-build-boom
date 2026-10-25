# Roblox version: follow-ups

Collected while building the Roblox version (`pivot-to-roblox` and the three changes on top of it). The other files in this folder were written for the Rust prototype; their ideas still apply where noted.

## Measure first (needs Studio)
- **Editable-mesh budget and frame rate on phones.** On a desktop the client budget holds about 70 000 triangles of fixed-size meshes, plus ~10 000 per dynamic mesh alive (`fit-mesh-budget` design), and baked chunk meshes take nothing from it (`bake-chunk-meshes`). Still to measure on a phone: the budget, which now only bounds recently changed chunks and builds in flight, and the frame rate with the whole 110 m view in detail. If phones struggle, see [view-distance-options.md](view-distance-options.md). Files: `src/client/Renderer.luau`.
- **Disk used by baked content.** Each bake takes about 50 bytes per triangle in `%LOCALAPPDATA%\Roblox\rbx-storage-sc` until the session ends, even once discarded. Measure a long match with heavy destruction. If it grows too much, bake changed chunks less often (`COOL_AFTER`). Files: `src/client/Renderer.luau`.
- **Mesh creation cost.** Filling an editable mesh takes about 3.4 ms of API calls per 1 200 triangles (AddTriangle, SetFaceColors, SetFaceNormals, SetFaceUVs, plus shared AddVertex/AddColor), on top of `Shared.Mesher`. Now that the budget no longer limits the view, this sets how fast it fills in. If that's too slow, see "Faster meshing" in [view-distance-options.md](view-distance-options.md).
- **Lighting look.** Vertex colours are multiplied by Roblox's lighting. Check that the flat Lighting setup in `default.project.json` shows colours as baked. If the `Voxel` technology is retired, switch to whatever keeps flat ambient.
- **View model and character proportions** were drawn from screenshots. Put them side by side with `docs/reference/screenshots/` and tune the numbers at the top of `src/client/ViewModel.luau` and `src/client/Models.luau`.

## Rendering
- **Sun shadows can go stale across chunk borders.** A block's sun shadow comes from up to 9 blocks of 1 m up and toward −y (`Mesher.sunShade`), but a block change only rebuilds chunks within 1 m of it (`Renderer.markBlock`). Removing a block can leave a stale shadow (or a missing one when building) on blocks up to 9 m toward +y and below it in the neighbouring chunk, until that chunk is rebuilt for another reason. Fix: also mark the chunks within 9 m toward +y and below. That costs extra rebuilds per edit, so measure it with war mode. Files: `src/client/Renderer.luau`.
- **Merged faces create T-junctions** (a long edge next to several short ones). If single-pixel cracks show along them in playtests, overlap merged edges by a fraction of a stud (`fit-mesh-budget` design). Files: `src/client/Renderer.luau`.

## Memory and size
- Done in `support-large-maps`: sparse chunks (Mesa 84 MB → 2.9 MB) and region streaming, which replaced the change log for late joiners.
- **Edited chunks stay dense.** A chunk that becomes uniform again (dug out completely, or filled) keeps its 1 KB of kinds until the region is reloaded. Re-check chunks after big edits (grenades, collapses) and turn them back into uniform or layered ones. Files: `src/shared/World.luau`.
- **Packages are about 20 % bigger than version 1** (Mesa: 739 KB of regions against 604 KB), because colour entries compress worse than dense cells. If place size matters, store colours as separate r, g, b planes or delta-encode cell indices before zstd. Files: `crates/tools/src/roblox.rs`, `src/shared/MapPackage.luau`.
- **The server's region cache holds one compressed snapshot per region ever requested** (up to about 5 MB for the 2 km map). Drop snapshots nobody asked for in a while if server memory gets tight. Files: `src/shared/Match.luau`.
- **Measure region streaming in Studio:** join time, regions per second while sprinting, and whether RemoteEvent throttling ever delays snapshots (about 5 KB each).

## Gameplay still missing
- Game modes (CTF, territory control), sounds (asset pipeline), restocking at a base.
- Blood or hit particles: settle the maturity questionnaire first (see the `pivot-to-roblox` design).
- Water colour from the map's metadata (currently fixed in `Shared.Mesher`).
- **Ledge grab reach (3.0 m above the feet) lets players get over walls about 4.6 m tall** with a jump. If walls stop mattering, lower `grabReachAboveHead`. Files: `src/shared/Movement.luau`.

## Netcode
- **`math.sin` and `math.cos` may differ by an ulp between x86 and ARM.** Reconciliation absorbs this. If the debug overlay shows corrections on phones, switch movement to fixed polynomial approximations.
- **Remote players are sent at 30 Hz with 20 bytes each.** Delta-encode against the last acknowledged snapshot to save bandwidth on full servers.
- **Evaluate Roblox Server Authority again** once it can roll back custom Luau state.

## Tooling
- Run a Studio smoke test in CI (Open Cloud Luau Execution, or run-in-roblox) so editable-mesh and remote code is exercised automatically.
- The kill feed and messages rebuild their labels every frame; pool them if the HUD shows up in the profiler.
- A debug panel to tune view-model offsets live in a playtest.
