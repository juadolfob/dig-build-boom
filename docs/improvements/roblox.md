# Roblox version: follow-ups

Collected while building the Roblox version (`pivot-to-roblox` and the three changes on top of it). The other files in this folder were written for the Rust prototype; their ideas still apply where noted.

## Measure first (needs Studio)
- **EditableMesh client memory budget is undocumented.** Measured in a Studio playtest with `scripts/mesh-probe` (Studio 0.743):
  - a client may hold only **8 dynamic meshes**, whether empty or at the 19 800-triangle maximum;
  - **fixed-size copies** (`CreateEditableMeshAsync(Content.fromObject(mesh), { FixedSize = true })`) are charged by size: 100 copies of 500 triangles fit (the probe's cap), but only 3 of 19 800 triangles with 4 unshared vertices per quad;
  - a MeshPart goes blank once its editable mesh is destroyed, so each shown chunk keeps one.

  The renderer therefore builds each mesh dynamic, keeps a fixed-size copy, shares vertices and colours, and shrinks the view distance when the budget is full (shown in the F3 overlay). Still to measure: how far the testbed and an imported classic map (Mesa: about 77 000 quads within 72 m of the centre) get, and the budget on phones. If classic maps don't fit at 128 m, merge neighbouring faces with equal corner colours (below). Files: `src/client/Renderer.luau`.
- **Mesh creation cost.** Each quad takes about 10 API calls (AddTriangle, SetFaceColors, SetFaceNormals, SetFaceUVs, plus shared AddVertex/AddColor). If chunk builds are slow:
  - merge neighbouring faces whose four corner colours are equal;
  - move face generation (`Shared.Mesher`) into Parallel Luau actors.
- **Lighting look.** Vertex colours are multiplied by Roblox's lighting. Check that the flat Lighting setup in `default.project.json` shows colours as baked. If the `Voxel` technology is retired, switch to whatever keeps flat ambient.
- **View model and character proportions** were drawn from screenshots. Put them side by side with `docs/reference/screenshots/` and tune the numbers at the top of `src/client/ViewModel.luau` and `src/client/Models.luau`.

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
- **Mesh budget:** after `fit-mesh-budget`, Mesa needs about 74 000 triangles for the full 110 m view, right at the desktop budget. If phones have less, or maps get busier, pack chunks into dynamic meshes edited in place (twice as efficient, see the `fit-mesh-budget` design) or draw distant chunks with flat shading.

## Netcode
- **`math.sin` and `math.cos` may differ by an ulp between x86 and ARM.** Reconciliation absorbs this. If the debug overlay shows corrections on phones, switch movement to fixed polynomial approximations.
- **Remote players are sent at 30 Hz with 20 bytes each.** Delta-encode against the last acknowledged snapshot to save bandwidth on full servers.
- **Evaluate Roblox Server Authority again** once it can roll back custom Luau state.

## Tooling
- Run a Studio smoke test in CI (Open Cloud Luau Execution, or run-in-roblox) so editable-mesh and remote code is exercised automatically.
- The kill feed and messages rebuild their labels every frame; pool them if the HUD shows up in the profiler.
- A debug panel to tune view-model offsets live in a playtest.
