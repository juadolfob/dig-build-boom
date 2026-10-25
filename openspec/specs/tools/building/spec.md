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
Placing SHALL use one unit of stock per 0.5 m block it fills, so a complete 1 m block costs 8 units, which is one block of the 64-block stock. A placement that needs more units than the player has SHALL place nothing.

#### Scenario: Not enough stock
- **WHEN** a player with 5 units tries to place a 1 m block needing 8
- **THEN** nothing is placed and the stock stays at 5 units

#### Scenario: One 1 m block costs one block
- **WHEN** a player with a full stock places a 1 m block on empty ground
- **THEN** the HUD shows 63 blocks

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

### Requirement: Ghost block preview
While holding blocks, the client SHALL draw a translucent copy of exactly the cells the next placement would fill, in the current block colour: the 1 m block normally, or the single 0.5 m block while the fine-placement modifier is held. If that placement would be refused (overlapping a player, not enough stock, outside the world), the ghost SHALL be tinted red. Nothing SHALL be drawn when no target is within reach.

#### Scenario: Previewing a 1 m block
- **WHEN** a player holding blocks aims at the ground 3 m away
- **THEN** a translucent 1 m cube in their colour sits where clicking would place it

#### Scenario: Previewing a half-meter block
- **WHEN** the same player holds Alt
- **THEN** the ghost shrinks to the single 0.5 m block that would be placed

#### Scenario: Refused placement
- **WHEN** the ghost would overlap the player's own body
- **THEN** it is drawn red and clicking places nothing
