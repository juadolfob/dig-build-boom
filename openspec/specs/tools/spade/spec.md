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
A primary spade hit on a block SHALL deal 50 block damage to every removable block of the 1 m cube (2 × 2 × 2 blocks, aligned to the 1 m grid) that contains the hit block, so an undamaged 1 m block breaks on the second hit, as a block does in AoS. Each block removed this way SHALL return 1 unit (one 0.5 m block) to the player's stock.

#### Scenario: Two hits break a block
- **WHEN** a player hits an undamaged, completely solid 1 m block twice with the spade
- **THEN** all 8 of its blocks are removed after the second hit and their stock grows by 8 units (one 1 m block)

#### Scenario: Partly built cube
- **WHEN** the aimed 1 m cube contains only 3 solid blocks and the player hits it twice
- **THEN** those 3 blocks are removed and the stock grows by 3 units

#### Scenario: Floor is safe
- **WHEN** the aimed 1 m cube is part of the indestructible floor
- **THEN** nothing is damaged or removed

### Requirement: Hitting players
A primary spade hit on an enemy player SHALL deal 100 damage, regardless of hit zone (piqueserver's default).

#### Scenario: Two spade hits kill
- **WHEN** a full-health enemy is hit with the spade
- **THEN** they die on the first hit (a second is never needed) and the kill feed shows "spade"

### Requirement: Carving half-meter blocks
The spade's secondary use SHALL remove the single 0.5 m block it aims at within 4.0 m (8 blocks) in one hit, at most once every 0.2 s, and return 1 unit to the stock. The secondary use SHALL NOT damage players; if a player is the first thing on the view ray, nothing happens.

#### Scenario: One hit, one small block
- **WHEN** a player aims at a solid block 2 m away and uses the secondary spade action once
- **THEN** exactly that 0.5 m block is removed and their stock grows by 1 unit

#### Scenario: Carving rate
- **WHEN** a player holds the secondary button for 1 s while aiming at a thick wall
- **THEN** 5 blocks are removed, one per hit

#### Scenario: Player in the way
- **WHEN** an enemy stands between the player and the aimed wall
- **THEN** the secondary use removes nothing and the enemy takes no damage

### Requirement: Spade target preview
While holding the spade, the client SHALL outline the 1 m cube the next primary hit would damage and highlight, inside it, the 0.5 m block the secondary use would remove. Nothing SHALL be shown when no block is within reach.

#### Scenario: Aiming at a wall
- **WHEN** a player holding the spade aims at a wall 3 m away
- **THEN** an outline surrounds the aimed 1 m cube and the aimed 0.5 m block inside it is highlighted

#### Scenario: Out of reach
- **WHEN** the nearest block on the view ray is 6 m away
- **THEN** no outline or highlight is shown
