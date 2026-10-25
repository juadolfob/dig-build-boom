# tools/inventory Specification

## Purpose
Defines what a player carries (spade, blocks and one gun), how they switch between them, the ammo and block counts, and the default keys for tools and combat.

## Requirements

### Requirement: Carried tools
Every living player SHALL carry exactly four tools: the spade, blocks, one gun (rifle, SMG or shotgun) and grenades, and SHALL hold exactly one of them at a time.

#### Scenario: Spawn holding the gun
- **WHEN** a player spawns
- **THEN** they hold their gun

#### Scenario: No grenades left
- **WHEN** a player with 0 grenades selects grenades
- **THEN** they hold the empty grenade slot and pressing fire does nothing

### Requirement: Switching tools
Switching tools SHALL take 0.5 s before the new tool can be used. During that time the new tool is shown being raised.

#### Scenario: Can't fire straight after switching
- **WHEN** a player switches to the rifle and presses fire 0.2 s later
- **THEN** no shot is fired until 0.5 s after the switch

### Requirement: Ammo and blocks
Each gun SHALL have a magazine and a reserve (see `combat/weapons`). The block stock SHALL hold up to 64 blocks of 1 m, counted in units of one 0.5 m block (512 units). A player SHALL carry at most 3 grenades. The server tracks all of these.

#### Scenario: Stock limit
- **WHEN** a player with a full stock of 64 blocks digs another block
- **THEN** their stock stays at 64 blocks

#### Scenario: Half-meter refund
- **WHEN** a player with exactly 10 blocks carves one 0.5 m block
- **THEN** their stock is 10 blocks and 1 unit (81 units)

### Requirement: Refill on respawn
Respawning SHALL refill the magazine, the reserve, the block stock (64 blocks) and the grenades (3) to full.

#### Scenario: Out of everything
- **WHEN** a player with no ammo, no blocks and no grenades dies and respawns
- **THEN** they have a full magazine, a full reserve, 64 blocks and 3 grenades

### Requirement: Default keys
The default bindings SHALL follow AoS: 1 spade, 2 blocks, 3 gun, 4 grenades, the mouse wheel cycles tools, left mouse uses the tool, right mouse is the secondary use (aim with a gun, carve a 0.5 m block with the spade), R reloads, E picks a block colour from the world, arrow keys move through the colour palette, comma opens team choice, period opens weapon choice, and Left Alt is "fine placement". All of these SHALL be rebindable like the movement keys.

#### Scenario: Selecting the spade
- **WHEN** a player presses 1
- **THEN** they switch to the spade

#### Scenario: Selecting grenades
- **WHEN** a player presses 4
- **THEN** they switch to grenades

#### Scenario: Right click with the spade
- **WHEN** a player holding the spade presses the right mouse button while aiming at a block
- **THEN** that 0.5 m block is carved
