## ADDED Requirements

### Requirement: Grabbing a ledge
A player who is not on the ground and presses or holds the grab key (C by default, rebindable) SHALL grab a ledge if one is in reach (see Ledge reach), and hang from it.

#### Scenario: Grab while jumping at a wall
- **WHEN** a player jumps toward a 4 m wall while holding C
- **THEN** they stop and hang from the top of the wall as soon as it is within reach

#### Scenario: Nothing to grab
- **WHEN** a player presses C in mid-air with no wall in front
- **THEN** nothing happens and they keep falling

#### Scenario: Standing on the ground
- **WHEN** a player standing on the ground presses C in front of a 2 m wall
- **THEN** nothing happens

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
