# Gameplay and feel

- **Compare movement with BetterSpades side by side** (task 5.10, still open). The values come from BetterSpades' constants, but our collision code is our own: exact box sweeps instead of AoS's point sampling. Edge cases may feel slightly different: corners, ledges you clip while jumping, and ceilings.
- **Water is the AoS bottom layer** (`aos-water`): wading only. If deep water comes back, it needs swimming, a water rule for digging, and the hidden faces under land handled (see the `aos-water` design).
- **Wade sounds and splashes** (AoS has both, and grenades splash) once audio exists.
- **Step-up also works in mid-air**, like AoS's climb, which lets you scramble up ledges mid-jump. Check it feels right with 0.5 m blocks; maybe limit the 0.5 m step to players on the ground.
- **Looking up or down slows walking.** That's AoS behaviour, kept on purpose. It could become a server option if players dislike it.
- **Spawn areas of imported maps** are set by hand in `GameConfig.spawnAreas`, because AoS maps keep their spawn logic in Python, which we never run. A tool to set them in the `.wsmap` metadata would keep them with the map.
- **Uneven teams**: players can choose any team, however lopsided. If that spoils games, limit the difference.
- **The dirt colour gradient** is our own palette, not AoS's colour table. Compare dug walls with BetterSpades.
- **Block stock with 1 m blocks**: 100 units means only 12 full 1 m blocks per life (AoS had 50). If building feels stingy, raise `BLOCK_STOCK` in `crates/sim/src/tools.rs` (400 gives the same volume as AoS).
- **Weapon damage table and spade damage** come from AoS 0.75 reference values that BetterSpades' client doesn't contain (the server decides damage). Check them against piqueserver before release.
- **Hit zones are boxes**: a 0.6 m head box and side "arm" bands on a 0.9 m body box. Revisit when real player models exist.
- **Fall damage numbers** depend on our gravity and drag model matching AoS exactly at 60 Hz. Check a few drops against a reference client.
