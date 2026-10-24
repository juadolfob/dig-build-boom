## MODIFIED Requirements

### Requirement: World dimensions
A world SHALL declare its size in blocks along X, Y and Z, each a multiple of 32, at most 4096 × 4096 blocks across (2048 m × 2048 m) and 256 blocks tall (128 m). The default footprint SHALL be 1024 × 1024 blocks (512 m × 512 m). Height is chosen per world; the default height SHALL be 128 blocks (64 m).

#### Scenario: Default world size
- **WHEN** a world is created without explicit dimensions
- **THEN** it measures 1024 × 1024 × 128 blocks

#### Scenario: Taller world
- **WHEN** a world is created with height 160 blocks
- **THEN** it measures 1024 × 1024 × 160 blocks

#### Scenario: Invalid dimensions are rejected
- **WHEN** a world is created with a dimension that is not a multiple of 32 blocks
- **THEN** creation fails with an error naming the invalid dimension

#### Scenario: Largest world
- **WHEN** a world of 4096 × 4096 × 256 blocks is created
- **THEN** it is created, and one of 4128 blocks across is rejected

### Requirement: Memory budget
World memory SHALL grow with the map's detail, not its volume: a 16 m chunk that is all air, all water or all dirt SHALL take no per-cell memory, and any other chunk at most 1 KB plus 5 bytes per solid 1 m cell whose colour differs from the chunk's most common colour, plus at most 32 bytes for every 1 m cell whose eight 0.5 m blocks are not all the same.

#### Scenario: Imported classic map
- **WHEN** an imported AoS map (Mesa, 512 m × 512 m × 80 m) is loaded on the server
- **THEN** the world data takes at most 16 MiB

#### Scenario: Lots of half-meter building
- **WHEN** players have broken up 100 000 different 1 m cells into 0.5 m detail
- **THEN** the world data has grown by at most 3.2 MB plus the chunk overhead of the chunks touched

#### Scenario: Empty sky is free
- **WHEN** a 2 km × 2 km × 128 m world is created empty
- **THEN** it takes less than 1 MiB

#### Scenario: A player's share of a big map
- **WHEN** a player stands anywhere on the generated 2 km test map
- **THEN** the world data their client holds is at most 24 MiB
