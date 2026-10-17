# tools/spade Specification

## Purpose
Defines the spade: the melee tool for breaking single blocks, digging columns, and hitting players up close.

## Requirements

### Requirement: Spade hit
The spade's primary use SHALL strike the first solid block or player within 4.0 m (8 blocks) along the view ray, at most once every 0.2 s.

#### Scenario: Swing rate
- **WHEN** a player holds the primary button with the spade for 1 s
- **THEN** exactly 5 swings happen

### Requirement: Breaking blocks
A spade hit on a block SHALL deal 50 block damage, so an undamaged block breaks on the second hit. Each block broken by the spade SHALL return 1 unit to the player's block stock.

#### Scenario: Two hits break a block
- **WHEN** a player hits the same undamaged block twice with the spade
- **THEN** the block is removed after the second hit and their stock grows by 1

### Requirement: Digging a column
The spade's secondary use SHALL, at most once every 1.0 s, remove every non-floor solid cell in a 1 × 1 × 3 m column (2 × 2 × 6 blocks): the 1 m-aligned column containing the aimed block, from the 1 m layer below it to the 1 m layer above it. It SHALL return 1 unit per removed cell.

#### Scenario: Tunnelling forward
- **WHEN** a player aims at a wall of solid ground 2 m in front of them and uses the secondary spade action
- **THEN** a 1 m wide, 3 m tall opening appears in the wall, centred vertically on the aimed block

#### Scenario: Floor is safe
- **WHEN** the column would include the indestructible floor layers
- **THEN** the floor blocks stay and only the others are removed

### Requirement: Hitting players
A spade hit on an enemy player SHALL deal 80 damage, regardless of hit zone.

#### Scenario: Two spade hits kill
- **WHEN** a full-health enemy is hit twice with the spade
- **THEN** they die
