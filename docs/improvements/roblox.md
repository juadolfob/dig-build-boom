# Roblox version: follow-ups

Collected while building the Roblox version (`pivot-to-roblox` and the three changes on top of it). The other files in this folder were written for the Rust prototype; their ideas still apply where noted.

## Measure first (needs Studio)
- **EditableMesh client memory budget is undocumented.** Measure on the testbed and on an imported classic map (Mesa: about 77 000 quads within 72 m of the centre). If meshes fail on some devices, lower `Renderer.VIEW_DISTANCE` per device and show it in the debug overlay. Files: `src/client/Renderer.luau`.
- **Mesh creation cost.** Each quad takes about 10 API calls (AddVertex, AddColor, AddTriangle, SetFaceColors). If chunk builds are slow:
  - cache colour IDs per colour;
  - merge neighbouring faces whose four corner colours are equal;
  - move face generation (`Shared.Mesher`) into Parallel Luau actors.
- **Lighting look.** Vertex colours are multiplied by Roblox's lighting. Check that the flat Lighting setup in `default.project.json` shows colours as baked. If the `Voxel` technology is retired, switch to whatever keeps flat ambient.
- **View model and character proportions** were drawn from screenshots. Put them side by side with `docs/reference/screenshots/` and tune the numbers at the top of `src/client/ViewModel.luau` and `src/client/Models.luau`.

## Memory and size
- **World data uses 4 bytes per 1 m cell** (64 MiB for an AoS map, 84 MB for Mesa at 80 m tall). For phones:
  - mark uniform 16 m chunks so they need no per-cell storage;
  - or use 3 bytes per cell.
- **The change log for late joiners stores every changed block.** On long matches, send changed regions re-encoded (like the map package) instead of one entry per block.

## Gameplay still missing
- Falling blocks (decision D11), the minimap, the scoreboard (Tab), game modes (CTF, territory control), sounds (asset pipeline), restocking at a base.
- Blood or hit particles: settle the maturity questionnaire first (see the `pivot-to-roblox` design).
- Water colour from the map's metadata (currently fixed in `Shared.Mesher`).
- **Ledge grab reach (3.0 m above the feet) lets players get over walls about 4.6 m tall** with a jump. If walls stop mattering, lower `grabReachAboveHead` or only allow grabs from water. Files: `src/shared/Movement.luau`.

## Netcode
- **`math.sin` and `math.cos` may differ by an ulp between x86 and ARM.** Reconciliation absorbs this. If the debug overlay shows corrections on phones, switch movement to fixed polynomial approximations.
- **Remote players are sent at 30 Hz with 20 bytes each.** Delta-encode against the last acknowledged snapshot to save bandwidth on full servers.
- **Evaluate Roblox Server Authority again** once it can roll back custom Luau state.

## Tooling
- Run a Studio smoke test in CI (Open Cloud Luau Execution, or run-in-roblox) so editable-mesh and remote code is exercised automatically.
- The kill feed and messages rebuild their labels every frame; pool them if the HUD shows up in the profiler.
- A debug panel to tune view-model offsets live in a playtest.
