# world/block-damage Specification

## Purpose
Defines block health: how tools and bullets wear blocks down until they break, and how damage fades if left alone.

## Requirements

### Requirement: Block health
Every block that can be removed SHALL have 100 health. Damage SHALL accumulate per block, and a block whose damage reaches 100 SHALL be removed with the normal removal rules (it may become water).

#### Scenario: SMG breaks a block in three shots
- **WHEN** a block is hit by three SMG bullets (34 damage each)
- **THEN** it is removed on the third hit

### Requirement: Damage fades
A damaged block that receives no further damage for 10 s SHALL return to full health.

#### Scenario: Waiting it out
- **WHEN** a block hit once by a rifle (50 damage) is left alone for 10 s and then hit by the rifle again
- **THEN** it is still standing after the second hit

### Requirement: Visible damage
All clients SHALL see how damaged each block is, as darkening that grows with damage, and it SHALL disappear when the damage fades.

#### Scenario: Cracked block
- **WHEN** a block has taken 50 damage
- **THEN** every client draws it visibly darker than an undamaged block of the same colour

### Requirement: Indestructible floor
The floor layers SHALL take no damage.

#### Scenario: Shooting the floor
- **WHEN** the bottom floor layer is hit by bullets
- **THEN** nothing happens to it
