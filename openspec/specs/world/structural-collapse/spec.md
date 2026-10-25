# world/structural-collapse Specification

## Purpose
Defines when blocks fall: groups of solid blocks no longer connected to the indestructible floor are removed and shown falling, and how the check is bounded so it stays cheap on big maps.

## Requirements

### Requirement: Unsupported blocks fall
After any removal of solid blocks, every group of solid blocks that is no longer connected to the indestructible floor through face-adjacent solid blocks SHALL be removed with the normal removal rule within 0.1 s, and announced to every client. Air SHALL NOT count as support.

#### Scenario: Cutting a bridge
- **WHEN** a player removes the last blocks joining the middle of a bridge to one of its two pillars, and the other end is still attached
- **THEN** nothing falls; when they then cut the other end, the loose span falls

#### Scenario: Floating block
- **WHEN** the only block holding up a 3 m × 3 m platform is shot away
- **THEN** the whole platform falls

#### Scenario: Digging under a tower
- **WHEN** a player digs out the ground under one corner of a tower that still rests on its other corners
- **THEN** the tower stays

### Requirement: Half-meter connections
Support SHALL be decided block by block wherever 1 m cells are split into 0.5 m blocks, so a single 0.5 m block can hold a structure up and removing it can make the structure fall.

#### Scenario: Held by one small block
- **WHEN** a 2 m wall hangs from a ledge by a single 0.5 m block
- **THEN** it stays until that block is removed, and then it falls

### Requirement: Search limit
If deciding whether a group is supported takes more than 20 000 search steps (a step is a whole uniform 1 m cell or a single 0.5 m block), the group SHALL be treated as supported. The server SHALL spend at most 40 000 search steps per tick, carrying the remaining checks to the next ticks.

#### Scenario: Huge loose structure
- **WHEN** a loose group of 30 000 whole 1 m cells is cut free
- **THEN** it stays where it is

#### Scenario: Big crater
- **WHEN** a grenade crater cuts loose several small structures at once
- **THEN** each of them falls within 0.1 s

### Requirement: Falling animation
Each fallen group SHALL be shown to every client within view as one falling piece in the blocks' colours. It falls with 32 m/s² gravity until it reaches the ground below it, then breaks into debris. Falling pieces SHALL NOT hurt players or block movement.

#### Scenario: Watching a tower fall
- **WHEN** a player sees a tower cut loose 20 m away
- **THEN** the tower's blocks disappear from the terrain and a tower-shaped piece falls, hits the ground and breaks into debris

### Requirement: No stock from falling blocks
Blocks removed because they fell SHALL NOT return stock to anyone.

#### Scenario: Collapsing your own wall
- **WHEN** a player's spade hit makes 40 blocks fall
- **THEN** they get stock only for the blocks their spade removed
