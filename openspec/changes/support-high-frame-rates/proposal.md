# Proposal

## Why

Roblox caps the frame rate at 60 by default, but players on Windows can raise it to 120, 144 or 240 in Roblox's own menu. Games can't change that setting, and two things in WebSpades kept high frame rates from paying off:
- the own player was drawn where the latest 60 Hz simulation step left it, so above 60 fps the view still moved in 60 Hz steps (only turning was smooth);
- the renderer and the distant boxes spent a fixed 4 ms and 2 ms per frame building meshes, nearly a whole frame at 240 fps.

## What Changes

- **The own player is drawn between simulation steps:** each frame draws the position part of the way from the step before to the newest one, by the time elapsed since that step. Prediction corrections and respawns stay continuous. Drawing is at most one step (17 ms) behind the simulation; turning the view isn't delayed.
- **Per-frame build budgets follow the frame:** a quarter of the frame for chunk meshes (at least 1 ms, at most the old 4 ms) and an eighth for the distant boxes (at least 0.5 ms, at most 2 ms). At 60 fps nothing changes.
- **The game menu says where the setting is:** "Frame rate: Esc → Settings → Maximum Frame Rate (up to 240 fps, Windows)". The README says the same.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `client/platform`: new requirement High frame rates.

## Impact

- `Shared.Session` (position before the newest step, drawn position between steps), `client/Main.client`, `client/Renderer` and `client/FarTerrain` (budgets), `client/Hud` (menu line).
- No protocol or simulation change: the server and prediction still run at 60 Hz.
