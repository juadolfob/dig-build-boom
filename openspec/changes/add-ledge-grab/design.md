# Design

## Context

A jump lifts the feet 1.6 m, and the 1 m climb only steps up onto blocks at most 1 m above the feet, so anything taller needs building. Water (deep water with floating and climbing out) was part of this change at first; `aos-water` replaced it with the AoS bottom-layer sea, so only the ledge grab remains.

## Decisions

### Ledge grab: C, in the air
- **Trigger:** the `Grab` action is pressed or held, and the player is not on the ground.
  - Holding the key retries every tick, so jumping at a wall while holding C grabs as soon as the edge is in reach. That's the fluid part.
- **Facing:** the grab direction is the horizontal view direction, snapped to the nearest axis (±X or ±Y).
  - The wall is the first cell column within 0.5 m beyond the box face in that direction.
- **Reach:** the ledge top must be between `feet + 1.0 m` and `feet + box height + 0.3 m`.
  - The cell above the ledge must be free for the crouched box (1.8 m).
  - The cells between the player and the wall must be free.
- **Hang:**
  - velocity is set to zero and the position is frozen;
  - looking stays free, but movement and tool inputs are ignored;
  - the state is `hang = { ledge_z, dir }`.
- **Leaving the hang:**
  - **Holding forward (W)** climbs to the top: the climb advances one tick per tick W is held (30 in all) and pauses when it is released, ending crouched or standing as above. Holding W while jumping at a wall therefore grabs and pulls up in one fluid move.
  - **Crouch or Grab** during the climb returns the player to the hanging spot and lets go (the scripted path may pass through the ledge, so letting go mid-way from there could leave the box in a block).
  - **Crouch or Grab** (a new press) lets go: normal falling resumes.
    - After letting go, a grab can't start again for 12 ticks, so the player doesn't instantly regrab.
  - If any block of the ledge disappears (digging, grenades), the player lets go.

**Why axis-snapped facing:** walls are axis-aligned voxels. Snapping makes the check a fixed set of cell lookups, which stays deterministic and cheap.

### Interaction with other rules
- **Fall damage:** landing after letting go uses the normal landing rules. Grabbing doesn't reset fall speed into damage, because velocity becomes 0 while hanging.
- **Tools and building:** a hanging or climbing player can't use tools. The server ignores tool inputs in those states.
- **Hit boxes:** a hanging player keeps their standing box for hits. A climbing player uses the box at their interpolated position.

## Risks / Trade-offs

- **Wall heights.** With a 1.6 m jump plus 3.0 m reach, ledges up to about 4.6 m above the ground can be climbed. In AoS a 3 m wall stops everyone. If walls become pointless, lower the reach (`GRAB_REACH_ABOVE_HEAD`) or forbid grabbing in the air.
- Snapping to axes may feel off at 45°. The nearest axis wins, and ties go to X.
