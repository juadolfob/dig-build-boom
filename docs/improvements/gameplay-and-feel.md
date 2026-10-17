# Gameplay and feel

- **Compare movement with BetterSpades side by side** (task 5.10, still open). The values come from BetterSpades' constants, but our collision code is our own: exact box sweeps instead of AoS's point sampling. Edge cases may feel slightly different: corners, ledges you clip while jumping, and ceilings.
- **The swim values are guesses** (sink at 1 m/s, rise at 2 m/s, half speed). Tune them in play-testing.
- **Players bob at the water surface.** When the eye leaves the water, gravity takes over again and the player sinks back. A short "surface" zone or buoyancy would smooth it out.
- **Water is static.** Digging a trench from the sea only floods blocks that touch water at the moment they're removed. Flowing water would be its own change.
- **Step-up also works in mid-air**, like AoS's climb, which lets you scramble up ledges mid-jump. Check it feels right with 0.5 m blocks; maybe limit the 0.5 m step to players on the ground.
- **Looking up or down slows walking.** That's AoS behaviour, kept on purpose. It could become a server option if players dislike it.
- **Spawn point fallback**: when a map has no spawn areas, players spawn on the highest block at the map's centre. Imported AoS maps keep their spawn logic in Python, which we never run. Add a tool to set team spawn areas in the `.wsmap` metadata.
- **The dirt colour gradient** is our own palette, not AoS's colour table. Compare dug walls with BetterSpades.
- **Fall damage numbers** depend on our gravity and drag model matching AoS exactly at 60 Hz. Check a few drops against a reference client.
