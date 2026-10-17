## MODIFIED Requirements

### Requirement: Swimming
A player whose eye is inside a water block SHALL be submerged: gravity is replaced by a steady sink of 1 m/s, holding jump rises at 2 m/s, holding crouch dives at 2 m/s, and water friction applies. In water deep enough to float, floating (see Floating at the surface) replaces the sink, so a swimmer who isn't diving rises and ends up floating. Players SHALL NOT drown.

#### Scenario: Swimming up
- **WHEN** a submerged player in deep water holds jump
- **THEN** they rise at 2 m/s and end up floating at the surface

#### Scenario: Diving
- **WHEN** a floating player holds crouch
- **THEN** they sink at 2 m/s

#### Scenario: No drowning
- **WHEN** a player stays submerged for 5 minutes
- **THEN** they take no damage

### Requirement: Wading
A player whose feet are in water but who is neither submerged nor floating SHALL use normal gravity and jumping with water friction (k = 6/s).

#### Scenario: Wading is slower
- **WHEN** a player walks forward through waist-deep water for 3 s
- **THEN** their speed settles below 8.0 m/s

## ADDED Requirements

### Requirement: Floating at the surface
A player who is not holding crouch, in water too deep to stand with the eye 0.5 m above the surface, SHALL float: buoyancy lifts them at up to 2 m/s until their eye is 0.5 m above the water surface and then holds them there.

#### Scenario: Head above water
- **WHEN** a player in deep water releases all keys
- **THEN** within 2 s their eye settles 0.5 m (± 0.05 m) above the water surface and stays there

#### Scenario: Shallow water
- **WHEN** a player stands in water 1.0 m deep
- **THEN** they wade with their feet on the bottom instead of floating

### Requirement: Climbing out of the water
A floating or submerged player who holds jump while moving into a wall SHALL climb out onto it when the top of the wall is at most 1.0 m above the water surface and there is room for their crouched box on top. The climb SHALL take 0.5 s and end on top of the wall, standing if there is room and crouched otherwise. When the wall is higher, holding jump while moving into it SHALL instead lift the player along the wall at 2 m/s until their feet reach the water surface, so they can grab its ledge.

#### Scenario: Low bank
- **WHEN** a floating player holds forward and jump against a bank whose top is 0.5 m above the water
- **THEN** within 0.6 s they stand on the bank

#### Scenario: High quay
- **WHEN** a floating player holds forward and jump against a quay whose top is 2.0 m above the water
- **THEN** they rise along the wall until their feet are at the water surface, and stay in the water

### Requirement: Grabbing a ledge
A player who is not on the ground (airborne, floating or submerged) and presses or holds the grab key (C by default, rebindable) SHALL grab a ledge if one is in reach (see Ledge reach), and hang from it.

#### Scenario: Grab while jumping at a wall
- **WHEN** a player jumps toward a 4 m wall while holding C
- **THEN** they stop and hang from the top of the wall as soon as it is within reach

#### Scenario: Nothing to grab
- **WHEN** a player presses C in mid-air with no wall in front
- **THEN** nothing happens and they keep falling

#### Scenario: Standing on the ground
- **WHEN** a player standing on the ground presses C in front of a 2 m wall
- **THEN** nothing happens

#### Scenario: Grabbing out of the water
- **WHEN** a floating player holds forward and jump against a quay whose top is 2.0 m above the water, then presses C
- **THEN** they rise along the wall and hang from the quay's edge

### Requirement: Ledge reach
A ledge SHALL be in reach when:
- a solid block lies within 0.5 m of the player's box in the horizontal direction they are looking, rounded to the nearest axis;
- the top of that block's column is between 1.0 m above their feet and 0.3 m above the top of their box;
- their crouched box fits on top;
- the space between them and the wall is free.

#### Scenario: Too high
- **WHEN** a falling player presses C next to a wall whose top is 1 m above their head
- **THEN** they do not grab it

#### Scenario: No room on top
- **WHEN** the space above a ledge is only 1.0 m high
- **THEN** the player cannot grab it

### Requirement: Hanging
While hanging, the player SHALL NOT move or fall, SHALL be able to look around, and SHALL NOT be able to use tools.

#### Scenario: No shooting while hanging
- **WHEN** a hanging player presses fire
- **THEN** no shot is fired

#### Scenario: Looking around
- **WHEN** a hanging player moves the mouse
- **THEN** their view turns while their body stays in place

### Requirement: Climbing up from a ledge
While hanging, pressing jump SHALL climb onto the ledge: the player moves up and over in 0.5 s and ends on top, 0.5 m in from the edge, standing if there is room and crouched otherwise.

#### Scenario: Pulling up
- **WHEN** a hanging player presses jump
- **THEN** 0.5 s later they are on top of the ledge

#### Scenario: Low ceiling above the ledge
- **WHEN** a hanging player climbs onto a ledge with 2.0 m of headroom
- **THEN** they end up crouched on top

### Requirement: Letting go
While hanging, pressing crouch or pressing the grab key again SHALL let go, and the player falls normally; they SHALL NOT grab again for 0.2 s. If any block of the ledge they hang from is removed, they SHALL let go.

#### Scenario: Dropping down
- **WHEN** a hanging player presses crouch
- **THEN** they fall and land with normal landing rules

#### Scenario: Ledge dug away
- **WHEN** an enemy removes the block a player is hanging from
- **THEN** that player falls
