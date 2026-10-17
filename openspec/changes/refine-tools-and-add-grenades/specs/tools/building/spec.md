## MODIFIED Requirements

### Requirement: Placement cost
Placing SHALL use one unit of stock per 0.5 m block it fills, so a complete 1 m block costs 8 units, which is one block of the 64-block stock. A placement that needs more units than the player has SHALL place nothing.

#### Scenario: Not enough stock
- **WHEN** a player with 5 units tries to place a 1 m block needing 8
- **THEN** nothing is placed and the stock stays at 5 units

#### Scenario: One 1 m block costs one block
- **WHEN** a player with a full stock places a 1 m block on empty ground
- **THEN** the HUD shows 63 blocks

## ADDED Requirements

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
