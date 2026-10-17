# Design

## Context

BetterSpades is the visual reference. Its source was read for numbers only (`chunk.c`, `player.c`, `weapon.c`, `camera.c`, `main.c`, `model.c`); no code or assets are copied. All values below use AoS units, where one AoS block is 1 m in WebSpades.

## Reference values

| Thing | BetterSpades | WebSpades |
|---|---|---|
| Face shade | +Y(up) 1.0, −Y(down) 0.5, ±X 0.75, −Z(GL) 0.875, +Z(GL) 0.625 | top 1.0, bottom 0.5, ±x 0.75, −y 0.875, +y 0.625 |
| Corner AO | 0.25 if both side neighbours solid, else 1 − 0.25 × (solid sides + solid corner) | same, per 0.5 m block |
| Sun shadow | Walk up and toward −Z(GL) up to 9 steps; each solid step subtracts 18, 16, …, 2 out of 127 | same, 1 m steps toward −y |
| Fog | `GL_EXP2`, density 0.015 per block, colour = sky | 1 − e^(−(0.015·d)²) target; Roblox linear fog 0 → 110 m is within 0.1 everywhere |
| FOV | 70° vertical; aiming: 70 × atan(tan(35°)/2) × 2 ≈ 43° | 70° / 43° |
| Tool position | eye → translate (0, −0.2, −0.2) → pitch/yaw → translate (−0.34, 0, 1.0) in model space | 0.2 m down, 0.2 m back, then 1.0 m forward and 0.34 m right |
| Walk bob | z += 0.1 × tri(t) × speed / walk speed, `tri` period 1 s | same |
| Sprint | rotate 45° about the model's x axis | tool pitched 45° down |
| Raise | rotate 45° − 90°·t over 0.5 s after a switch | from 45° down to level over 0.5 s |
| Recoil kick | back by kick × (time left / delay); kick rifle 0.3, SMG 0.125, shotgun 0.75 | same |
| Spade primary | angle = (1 − frac(5t)) × 90°, rotated about the blade's grip | 90° → 0° each 0.2 s hit |
| Spade secondary (old dig) | 1 s: tilt to 60°, yaw −22.5°, push 0.8 forward | 0.2 s stab: 0.3 m forward and back, 30° tilt (our secondary is now a fast carve) |
| Grenade cooking | translate (−1.3 t, +1.3 t, 0) | same |
| Leg swing | ±45° × foot(t) × (forward, sideways speed / 0.25) with 0.5 s steps (÷1.3 sprinting) | ±45° × speed / 8 m/s, 0.5 s steps (0.385 s sprinting) |
| Model sizes (0.1 m voxels) | head 6×8×6, torso 8×7×9 (crouched 8×10×7), arms 12×10×5, leg 3×5×12 (crouched 3×7×8) | same bounding sizes, our own shapes |
| Tool models (0.05 m voxels) | spade 6×2×26, block 10³, grenade 6×7×11; guns are separate AoS files we don't have | spade 0.3 × 0.1 × 1.3 m, block 0.5 m, grenade 0.3 × 0.35 × 0.55 m, guns drawn to match the screenshots |

## Decisions

### Shading baked into vertex colours, Roblox lighting flattened
- The mesher multiplies each corner's colour by face shade × AO × sun shadow, as BetterSpades does.
- Lighting settings for a flat look:
  - `GlobalShadows = false`, `Brightness = 0`;
  - `Ambient` and `OutdoorAmbient` white;
  - `EnvironmentDiffuseScale` and `EnvironmentSpecularScale` 0;
  - `ExposureCompensation = 0`;
  - no `Atmosphere` object, because it would disable Lighting fog.
- Meshes use `SmoothPlastic`.

**Why:** BetterSpades has no dynamic light. Baking keeps colours identical on every device and quality level.

### Fog and sky
- Roblox has only linear fog (`FogStart`, `FogEnd`, `FogColor`). Linear fog from 0 m to 110 m (0 → 220 studs) stays within 0.1 of BetterSpades' EXP2 curve:
  - 16 m: 0.15 vs 0.06;
  - 64 m: 0.58 vs 0.60;
  - 96 m: 0.87 vs 0.87;
  - 128 m: 1.0 vs 0.98.
- The sky becomes the fog colour by placing six large slabs around the camera, 300 m out. They're fully fogged, so they show exactly the fog colour from any direction.
- The default Roblox skybox and celestial bodies are hidden.

### Our own models as box lists
- View models and player models are Luau tables of boxes `{size, offset, colour, [team]}` in model space, built into Parts (`Anchored`, `CanCollide = false`, `CanQuery = false`, `CastShadow = false`).
- Team-coloured boxes use the team colour, as AoS's kv6 team palette does.
- Gun shapes follow the screenshots: grey metal on top (barrel, receiver, sights), brown wood below (stock and fore-end), long and thin, about 1.2 m (rifle), 0.9 m (SMG) and 1.1 m (shotgun).

**Why:** AoS's `.kv6` files can't be shipped. Boxes are enough for the blocky look and can later be replaced by `.vox` models from the asset pipeline.

### View model rendering
- View models are parented to the camera each frame (`RenderStepped`, bound at camera priority + 1), so they never lag the view.
- Roblox can't clear depth for a separate pass, so the model is drawn at true scale but kept within 1.3 m of the eye. Clipping into walls is accepted; BetterSpades clips too.
- Aiming:
  - FOV goes to 43°;
  - the gun moves to the centre with the sights on the crosshair: the screenshot look, with grey rear posts either side and the front post in the middle;
  - the transition takes 0.1 s.

### Player models and animation
- Each remote player's model is rebuilt only when their team or tool changes. Every frame the parts are moved with `BulkMoveTo` from computed CFrames:
  - head: yaw + pitch;
  - torso and legs: yaw;
  - arms and tool: yaw + pitch;
  - legs: swing by the foot function.
- The local player's model exists only in third person.
- Poses:
  - **crouch:** crouched torso and leg boxes;
  - **sprint:** arms and tool pitched 45° down;
  - **spade use:** arm swing as in BetterSpades' third-person `player_swing_func`;
  - **floating and swimming:** legs trail backwards (60°) and arms spread forward;
  - **hanging:** both arms straight up, hands at the ledge;
  - **climbing:** arms rotate from up to down over the 0.5 s climb, body pitched 20° forward;
  - **dead:** the whole model lying flat on its back on the ground.

### Third-person camera
- Toggled from the game menu or with F5. The setting is saved.
- The camera sits 3.5 m behind and 0.5 m above the eye along the view direction. It is pulled closer when a voxel raycast from the eye hits a block, with a 0.2 m margin.
- Shooting and building still use the eye ray. The crosshair is drawn where the eye ray's first hit projects on screen.
- View models are hidden in third person.

## Risks / Trade-offs

- **Gun shapes are drawn from screenshots,** not exact AoS proportions, and need a side-by-side check in Studio.
- **Linear fog** can't match EXP2 exactly at very short range. The difference is at most 0.1, below 20 m.
- **Many Parts per player:** about 12 boxes for the body plus 10 for the tool, times 32 players, is about 700 Parts. That's fine for Roblox; BulkMoveTo keeps updates cheap.
