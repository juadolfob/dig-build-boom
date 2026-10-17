# Design

## Context

`player/movement` models water with two states:
- **submerged:** the eye is in water; the player sinks at 1 m/s, or rises at 2 m/s holding jump;
- **wading:** the feet are in water but the eye is not; normal gravity applies.

A swimmer rising to the surface therefore oscillates with the eye at the water line. The 1 m climb only triggers when the feet are within 1 m of the ledge top, so a floating player can never climb out.

## Decisions

### Float height: eye 0.5 m above the surface
**Options considered:**
- A. Eye at the surface (as before).
- B. Eye 0.5 m above the surface, head and shoulders out.
- C. Eye 1.0 m above the surface, chest out.

**Choice: B.**
- Players can see and shoot over the water.
- They still look like they're swimming.
- The head (hit zone) is exposed, as you'd expect.

C would make water nearly irrelevant.

**Rule:** the float line is `surface + 0.5 m − eye height`, the feet position at which the eye sits 0.5 m above the water.
- Floating applies when the water surface above the player's column is higher than `feet + eye height − 0.5 m`, that is, the water is too deep to stand with the head out.
- Buoyancy then sets vertical speed toward the float line: rising at up to 2 m/s, and snapping exactly onto the line when within one tick's travel. The snap keeps the result deterministic.
- Holding crouch while floating dives at 2 m/s. Jump has no effect except at a bank (below).

The surface height is the top of the highest water block in the column overlapping the player's centre. Water is static, so this is a simple column scan of at most 4 m.

### Climbing out: jump + forward into a low bank
- A player who is floating or submerged, and holds jump while their horizontal input pushes into a solid block, gets a ledge check.
- The **ledge** is the first block-top above the water surface in the cell column directly in front, with room for the crouched box above it.
- If the ledge top is at most 1.0 m above the water surface, the player starts a **climb**:
  - lasting 30 ticks (0.5 s);
  - position interpolated linearly from the start to the end spot: centred 0.5 m inside the ledge edge, feet on the ledge;
  - ending standing if there is 2.7 m of headroom, otherwise crouched.

The climb is a movement state (`climb = { from, to, t }`), so it is predicted and reconciled like everything else.

**Higher walls:**
- If the wall is higher than 1.0 m above the water, holding jump while pushing into it lifts the player along the wall at 2 m/s until their feet reach the water surface ("pushing up the wall").
- From there the box top is 2.7 m above the water, so a grab (below) reaches ledges up to 3.0 m above the water.
- Without this, a floating player's grab would only reach 1.25 m above the water.

### Ledge grab: C, airborne or in water
- **Trigger:** the `Grab` action is pressed or held, and the player is not on the ground (airborne, floating or submerged).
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
  - **Jump** starts a climb to the top: 30 ticks, ending crouched or standing as above.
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
