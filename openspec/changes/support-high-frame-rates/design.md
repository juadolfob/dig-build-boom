# Design

## Context

Roblox's "Maximum Frame Rate" setting (announced on the DevForum, "Introducing the Maximum Framerate setting") offers Default (60), 60, 120, 144 and 240 fps, on Windows only for now. Scripts can't read or set it, and Roblox has no plans for an uncapped option: physics runs at 240 Hz. Roblox asks games to scale per-frame work by the frame's delta time.

WebSpades simulates and predicts the own player at a fixed 60 Hz (`Movement.TICK`). Remote players are already drawn between server snapshots on a fractional clock, and the client's animations, smoothing and effects already scale with `dt`.

## Decisions

### 1. Draw between the last two steps

Before each 60 Hz step, `Session.fixedTick` remembers the own position. The client draws at `prev + (body − prev) × α`, where α is the leftover time in the step accumulator divided by the step length, plus the existing correction smoothing. Two cases keep it continuous:
- a prediction correction moves the remembered position by the same amount as the body, while the smoothing takes the difference;
- a respawn sets both to the spawn point.

**Why not extrapolate:** predicting past the newest step would draw positions the simulation may never reach (walls, ledges), and correct them a frame later. Interpolation costs at most one step of drawing delay, and the camera's rotation, which matters most for aiming, stays immediate.

### 2. Budgets as a share of the frame

The frame time is measured between calls. The renderer spends `clamp(frame × 0.25, 1 ms, 4 ms)` per frame starting chunk builds, and the distant boxes `clamp(frame × 0.12, 0.5 ms, 2 ms)`. At 60 fps that equals the old fixed budgets; at 240 fps it is about 1 ms and 0.5 ms. A single build still runs whole once started, so frames that start one are longer while the world loads.

### 3. Point to Roblox's setting

Since games can't change the cap, the game menu shows where players set it, and the README explains it for developers.

## Risks

- **One step of drawing delay** for the own position. If it feels late, draw the newest step at 60 fps and interpolate only above it.
- **Long builds at high frame rates:** a chunk build takes several milliseconds at once (meshing plus filling the mesh). Splitting builds across frames, or running meshing in Parallel Luau, would fix it (see `docs/improvements/view-distance-options.md`).
