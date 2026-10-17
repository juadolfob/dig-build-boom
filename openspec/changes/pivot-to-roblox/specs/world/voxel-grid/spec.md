## ADDED Requirements

### Requirement: Memory budget
A 512 m × 512 m × 64 m world SHALL take at most 80 MiB of memory on the server and on each client, plus at most 32 bytes for every 1 m cell whose eight 0.5 m blocks are not all the same.

#### Scenario: Imported classic map
- **WHEN** an imported AoS map is loaded
- **THEN** the world data takes at most 80 MiB

#### Scenario: Lots of half-meter building
- **WHEN** players have broken up 100 000 different 1 m cells into 0.5 m detail
- **THEN** the world data has grown by at most 3.2 MB
