# player/movement Specification

## Purpose
Defines how a player's body moves through the voxel world: its collision box, walking, sprinting, sneaking, crouching, jumping, stepping up, falling and swimming. Values match Ace of Spades 0.75 in meters. Client and server run these rules identically.

## Requirements

### Requirement: Fixed simulation tick
Player movement SHALL advance in fixed steps of 1/60 s. The same starting state and the same sequence of inputs SHALL produce bit-identical positions on every supported platform.

#### Scenario: Determinism across platforms
- **WHEN** the same recorded input sequence is replayed from the same starting state on the browser build and the native build
- **THEN** the player positions after every tick are bit-identical

### Requirement: Collision box
A player SHALL collide with the world as an axis-aligned box 0.9 m × 0.9 m wide, 2.7 m tall standing and 1.8 m tall crouched. The box SHALL never overlap a solid block at the end of a tick. Water and air do not block it.

#### Scenario: Walking into a wall
- **WHEN** a player walks straight into a solid wall
- **THEN** the player stops against the wall and their box does not overlap any solid block

#### Scenario: Fitting through a gap
- **WHEN** a standing player walks toward an opening 1.0 m wide and 3.0 m tall
- **THEN** the player passes through it

### Requirement: Eye height
The camera SHALL sit 2.25 m above the bottom of the box when standing and 1.35 m when crouched.

#### Scenario: Crouching lowers the view
- **WHEN** a standing player crouches on flat ground
- **THEN** their eye height drops from 2.25 m to 1.35 m above the ground

### Requirement: Acceleration and friction
Movement keys SHALL accelerate the player at 32 m/s² × the current speed factor: forward and back along the full view direction (so looking up or down walks slower, as in AoS), strafing horizontally. Each tick, horizontal velocity SHALL be divided by (1 + k·dt), with k = 4/s on the ground, 6/s in water and 1/s in the air.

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
The speed factor SHALL be 0.5 when submerged, otherwise 0.1 when airborne, otherwise 0.3 crouched, 0.5 sneaking or aiming, 1.3 sprinting or 1.0 walking, the first that applies, giving steady ground speeds of 2.4, 4.0, 10.4 and 8.0 m/s.

#### Scenario: Sprint speed
- **WHEN** a player sprints forward on flat ground for 3 s
- **THEN** their speed is 10.4 m/s within 1%

#### Scenario: Crouch beats sprint
- **WHEN** a player holds crouch and sprint together on the ground
- **THEN** their speed settles at 2.4 m/s

### Requirement: Diagonal movement
Holding a forward or back key together with a strafe key SHALL scale acceleration by 1/√2, so diagonal movement is not faster than straight movement.

#### Scenario: Diagonal is not faster
- **WHEN** a player holds forward and strafe together on flat ground for 3 s
- **THEN** their speed is the same as holding forward alone, within 1%

### Requirement: Gravity
Out of water, vertical velocity SHALL gain 32 m/s² downward each tick and then be divided by (1 + 1/s · dt), giving a terminal fall speed of 32 m/s.

#### Scenario: Terminal speed
- **WHEN** a player falls for 10 s with nothing below
- **THEN** their downward speed is 32 m/s within 1%

### Requirement: Jumping
A player standing on a solid surface SHALL be able to jump, which sets their upward speed to 11.52 m/s (a peak of about 1.6 m). Players SHALL NOT be able to jump while airborne.

#### Scenario: Jump height
- **WHEN** a standing player jumps on flat ground
- **THEN** the bottom of their box peaks between 1.55 m and 1.65 m above the ground

#### Scenario: No jumping in mid-air
- **WHEN** a falling player presses jump
- **THEN** their vertical velocity is not increased

### Requirement: Half-meter step-up
A player moving into a ledge of 0.5 m (1 block) or less SHALL step onto it automatically in any stance, without losing speed, provided their box fits on top.

#### Scenario: Crouched player climbs one block
- **WHEN** a crouched player walks into a 0.5 m ledge with room above
- **THEN** they end up on top of the ledge with their speed unchanged

### Requirement: One-meter climb
A player who is not crouched and moves into a ledge higher than 0.5 m and at most 1.0 m (2 blocks) SHALL climb onto it automatically, provided their box fits on top. The climb SHALL halve their horizontal speed and ease the camera up over 0.25 s.

#### Scenario: Standing player climbs two blocks
- **WHEN** a standing player walks into a 1.0 m ledge with room above
- **THEN** they end up on top, with horizontal speed halved

#### Scenario: Crouched player is blocked
- **WHEN** a crouched player walks into a 1.0 m ledge
- **THEN** they do not climb it

#### Scenario: Ledge too high
- **WHEN** a standing player walks into a 1.5 m (3 block) ledge
- **THEN** they are blocked and do not climb it

### Requirement: Crouching and standing up
Crouching SHALL switch to the crouched box. When crouch is released, an airborne player SHALL extend their legs downward if there is room; otherwise the player SHALL raise their head if there is room; otherwise they SHALL stay crouched.

#### Scenario: Cannot stand under a low ceiling
- **WHEN** a crouched, grounded player releases crouch under a ceiling 2.0 m above the floor
- **THEN** the player stays crouched until there is room

#### Scenario: Crouch-jump
- **WHEN** a player jumps, crouches in the air, and releases crouch above a ledge
- **THEN** their legs extend downward and the top of their box stays where it was, letting them reach a higher ledge than a plain jump

### Requirement: Landing
When a player lands at a downward speed above 7.68 m/s, their horizontal speed SHALL be halved. Every landing SHALL produce a landing event with the impact speed.

#### Scenario: Hard landing slows you
- **WHEN** a running player lands after a 3 m drop
- **THEN** their horizontal speed is halved and a landing event is produced

### Requirement: Fall damage amount
For an impact speed v above 18.56 m/s, the landing event SHALL carry fall damage of 4 × (v − 18.56)² health points, out of 100. Below that speed the damage SHALL be 0. Movement itself SHALL NOT change health.

#### Scenario: Short drop is harmless
- **WHEN** a player lands after an 8 m drop
- **THEN** the landing event carries 0 fall damage

#### Scenario: Long drop hurts
- **WHEN** a player lands after a 15 m drop
- **THEN** the landing event carries between 35 and 45 fall damage

### Requirement: Swimming
A player whose eye is inside a water block SHALL be submerged: gravity is replaced by a steady sink of 1 m/s, holding jump rises at 2 m/s, and water friction applies. Players SHALL NOT drown.

#### Scenario: Swimming up
- **WHEN** a submerged player holds jump
- **THEN** they rise at 2 m/s until their eye leaves the water

#### Scenario: No drowning
- **WHEN** a player stays submerged for 5 minutes
- **THEN** they take no damage

### Requirement: Wading
A player whose feet are in water but whose eye is not SHALL use normal gravity and jumping with water friction (k = 6/s).

#### Scenario: Wading is slower
- **WHEN** a player walks forward through waist-deep water for 3 s
- **THEN** their speed settles below 8.0 m/s
