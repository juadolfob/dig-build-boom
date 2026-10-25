## MODIFIED Requirements

### Requirement: Collision box
A player SHALL collide with the world as an axis-aligned box 0.9 m × 0.9 m wide, 2.7 m tall standing and 1.8 m tall crouched. The box SHALL never overlap a solid block at the end of a tick. Air does not block it.

#### Scenario: Walking into a wall
- **WHEN** a player walks straight into a solid wall
- **THEN** the player stops against the wall and their box does not overlap any solid block

#### Scenario: Fitting through a gap
- **WHEN** a standing player walks toward an opening 1.0 m wide and 3.0 m tall
- **THEN** the player passes through it

### Requirement: Acceleration and friction
Movement keys SHALL accelerate the player at 32 m/s² × the current speed factor: forward and back along the full view direction (so looking up or down walks slower, as in AoS), strafing horizontally. Each tick, horizontal velocity SHALL be divided by (1 + k·dt), with k = 6/s while wading (see Wading), otherwise 4/s on the ground and 1/s in the air.

#### Scenario: Walk speed settles at 8 m/s
- **WHEN** a player holds forward on flat ground for 3 s
- **THEN** their speed is 8.0 m/s within 1%

#### Scenario: Little control in the air
- **WHEN** a player starts holding strafe while airborne
- **THEN** their sideways acceleration is one tenth of what it is on the ground

#### Scenario: Looking down walks slower
- **WHEN** a player holds forward on flat ground for 3 s while looking 1 radian below the horizon
- **THEN** their speed settles at 8.0 × cos(1) m/s, within 1%

### Requirement: Speed factors
The speed factor SHALL be 0.1 when airborne, otherwise 0.3 crouched, 0.5 sneaking or aiming, 1.3 sprinting or 1.0 walking, the first that applies, giving steady ground speeds of 2.4, 4.0, 10.4 and 8.0 m/s.

#### Scenario: Sprint speed
- **WHEN** a player sprints forward on flat ground for 3 s
- **THEN** their speed is 10.4 m/s within 1%

#### Scenario: Crouch beats sprint
- **WHEN** a player holds crouch and sprint together on the ground
- **THEN** their speed settles at 2.4 m/s

### Requirement: Gravity
Vertical velocity SHALL gain 32 m/s² downward each tick and then be divided by (1 + 1/s · dt), giving a terminal fall speed of 32 m/s.

#### Scenario: Terminal speed
- **WHEN** a player falls for 10 s with nothing below
- **THEN** their downward speed is 32 m/s within 1%

### Requirement: Wading
The bottom layer of the world is the sea (see `world/voxel-grid` Sea at the bottom), as in AoS. A player whose feet are at most 0.5 m above its top SHALL wade: normal gravity and jumping, with water friction (k = 6/s). Players SHALL NOT drown.

#### Scenario: Wading is slower
- **WHEN** a player walks forward through the sea for 3 s
- **THEN** their speed settles at two thirds of their speed on land, within 1%

#### Scenario: Jumping out of the sea
- **WHEN** a wading player jumps
- **THEN** they jump as high as on land

## REMOVED Requirements

### Requirement: Swimming
**Reason**: Water is the AoS bottom layer again: there is no deep water to swim, float or dive in.
**Migration**: Wading covers players in the sea; ledge grabs (`add-ledge-grab`) cover climbing.
