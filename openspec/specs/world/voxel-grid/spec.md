# world/voxel-grid Specification

## Purpose
Defines the shape of a WebSpades world: block size, coordinate system, world dimensions, chunk layout, what a block can contain (air, solid, water), and the rules for changing blocks.

## Requirements

### Requirement: Block size
Every block SHALL be an axis-aligned cube with an edge length of exactly 0.5 m. All gameplay and physics quantities SHALL be expressed in meters, so block size can change without retuning those quantities.

#### Scenario: Block occupies a half-meter cube
- **WHEN** block (x, y, z) is solid
- **THEN** it occupies the world-space region [0.5x, 0.5x+0.5) × [0.5y, 0.5y+0.5) × [0.5z, 0.5z+0.5) in meters

### Requirement: Coordinate system
The world SHALL use a right-handed coordinate system with +Z pointing up, the origin at the bottom corner of block (0, 0, 0), and integer block indices that are never negative inside the world.

#### Scenario: Higher block index is higher in the world
- **WHEN** block (10, 10, 5) and block (10, 10, 6) are both solid
- **THEN** block (10, 10, 6) sits directly on top of block (10, 10, 5)

### Requirement: World dimensions
A world SHALL declare its size in blocks along X, Y and Z, each a multiple of 32. The default footprint SHALL be 1024 × 1024 blocks (512 m × 512 m). Height is chosen per world; the default height SHALL be 128 blocks (64 m).

#### Scenario: Default world size
- **WHEN** a world is created without explicit dimensions
- **THEN** it measures 1024 × 1024 × 128 blocks

#### Scenario: Taller world
- **WHEN** a world is created with height 160 blocks
- **THEN** it measures 1024 × 1024 × 160 blocks

#### Scenario: Invalid dimensions are rejected
- **WHEN** a world is created with a dimension that is not a multiple of 32 blocks
- **THEN** creation fails with an error naming the invalid dimension

### Requirement: Chunk layout
The world SHALL be divided into chunks of 32 × 32 × 32 blocks (16 m per side), each identified by integer chunk coordinates equal to the block coordinates divided by 32 and rounded down.

#### Scenario: Block to chunk mapping
- **WHEN** looking up the chunk that contains block (70, 5, 33)
- **THEN** the result is chunk (2, 0, 1)

### Requirement: Block contents
Each block SHALL be exactly one of: air, solid with a 24-bit RGB colour, or water.

#### Scenario: Solid block keeps its colour
- **WHEN** a solid block is placed with colour #7A5C3B
- **THEN** reading that block afterwards returns solid with colour #7A5C3B

#### Scenario: Air by default
- **WHEN** reading a block that was never set
- **THEN** the result is air

### Requirement: Water level
A world SHALL have an optional water level: the Z index of the highest water layer. With no water level, the world has no water unless water blocks are placed explicitly.

#### Scenario: World without water
- **WHEN** a world has no water level and a block below layer 10 is removed
- **THEN** that block becomes air

### Requirement: Water is static
Water SHALL NOT spread or flow. Water blocks only appear where the world or map defines them, or where a removed block is filled as described in "Removing blocks next to water".

#### Scenario: Water does not flow into a new pit
- **WHEN** a pit is dug next to a lake but above the water level
- **THEN** the pit stays air

### Requirement: Removing blocks next to water
When a solid block is removed, it SHALL become water if it is at or below the water level and at least one of its six neighbours is water; otherwise it SHALL become air.

#### Scenario: Digging into the lake bed
- **WHEN** a solid block below the water level, directly under a water block, is removed
- **THEN** it becomes water

#### Scenario: Sealed underwater pocket
- **WHEN** a solid block below the water level is removed and none of its six neighbours is water
- **THEN** it becomes air

### Requirement: Placing blocks in water
Placing a solid block where there is water SHALL replace the water with that solid block.

#### Scenario: Building a pier
- **WHEN** a player places a solid block at a water position
- **THEN** that position becomes solid with the placed colour

### Requirement: Out-of-bounds reads
Reading a block outside the world SHALL return air above the top of the world and solid below the bottom or past the horizontal edges, so nothing can leave the world.

#### Scenario: Below the world is solid
- **WHEN** reading block (5, 5, -1)
- **THEN** the result is solid

#### Scenario: Above the world is air
- **WHEN** reading block (5, 5, 128) in a 128-block-tall world
- **THEN** the result is air

#### Scenario: Past the edge is solid
- **WHEN** reading block (1024, 5, 40) in a 1024-wide world
- **THEN** the result is solid

### Requirement: Indestructible floor
The bottom 1.0 m of the world (block layers z = 0 and z = 1) SHALL always be solid and SHALL NOT be changed by any block edit.

#### Scenario: Removing a floor block fails
- **WHEN** an edit tries to remove block (100, 100, 1)
- **THEN** the edit is rejected and the block stays solid

### Requirement: Block edits
Placing or removing a block SHALL change only that block, SHALL be rejected for out-of-bounds positions, and SHALL mark the containing chunk as changed.

#### Scenario: Placing a block
- **WHEN** an edit places a solid block at an air position inside the world
- **THEN** the block becomes solid with the given colour and its chunk is reported as changed

#### Scenario: Edit outside the world
- **WHEN** an edit targets block (2000, 0, 10) in a 1024-wide world
- **THEN** the edit is rejected and no chunk is reported as changed

### Requirement: Memory budget
A 512 m × 512 m × 64 m world SHALL take at most 80 MiB of memory on the server and on each client, plus at most 32 bytes for every 1 m cell whose eight 0.5 m blocks are not all the same.

#### Scenario: Imported classic map
- **WHEN** an imported AoS map is loaded
- **THEN** the world data takes at most 80 MiB

#### Scenario: Lots of half-meter building
- **WHEN** players have broken up 100 000 different 1 m cells into 0.5 m detail
- **THEN** the world data has grown by at most 3.2 MB
