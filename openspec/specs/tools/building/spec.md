# tools/building Specification

## Purpose
Defines how players place blocks: a 1 m block by default, a single 0.5 m block with the fine-placement modifier, how far they can reach, what it costs, and which colours they use.

## Requirements

### Requirement: Placement target
With the block tool, using it SHALL target the empty position next to the face of the first solid block the player's view ray hits within 5.0 m (10 blocks) of their eye. Nothing is placed if no solid block is within reach.

#### Scenario: Out of reach
- **WHEN** a player aims at a wall 6 m away and clicks
- **THEN** nothing is placed and no stock is used

### Requirement: 1 m blocks by default
Without the fine-placement modifier, placing SHALL fill the 1 m cube (2 × 2 × 2 blocks) aligned to the 1 m grid (even block coordinates) that contains the target position. Cells already solid stay unchanged; air and water cells become solid in the player's colour.

#### Scenario: Placing on flat ground
- **WHEN** a player aims at flat ground whose top is at 4.0 m and clicks without modifiers
- **THEN** a 1 m cube appears on the ground, covering 4.0–5.0 m in height and aligned to the 1 m grid

#### Scenario: Completing a partly filled cube
- **WHEN** the aligned 1 m cube around the target already contains 3 solid blocks
- **THEN** only the 5 empty cells are filled and 5 units are used

### Requirement: 0.5 m blocks with the modifier
While the sprint key (Shift) or the fine-placement key (Alt) is held, placing SHALL fill only the single 0.5 m block at the target position.

#### Scenario: Fine placement
- **WHEN** a player holds Alt and clicks on a wall
- **THEN** exactly one 0.5 m block appears next to the aimed face and 1 unit is used

### Requirement: Placement cost
Placing SHALL use one unit of block stock per cell it fills. A placement that needs more units than the player has SHALL place nothing.

#### Scenario: Not enough stock
- **WHEN** a player with 5 units tries to place a 1 m cube needing 8
- **THEN** nothing is placed and the stock stays at 5

### Requirement: Placement rules
Placing SHALL be refused when any cell to fill would overlap any living player's box or lie outside the world, and SHALL be possible at most once every 0.5 s.

#### Scenario: Building inside yourself
- **WHEN** a player aims at the ground under their own feet and the 1 m cube would overlap their box
- **THEN** nothing is placed

#### Scenario: Placement rate
- **WHEN** a player clicks twice 0.2 s apart on valid targets
- **THEN** only the first click places blocks

### Requirement: Block colour
Each player SHALL have a current block colour, set from the HUD palette or by picking the colour of the solid block they aim at (pick key, 5.0 m reach). Placed blocks SHALL use exactly that colour.

#### Scenario: Picking a colour
- **WHEN** a player aims at a red block and presses the pick key, then places a block
- **THEN** the placed block is that exact red
