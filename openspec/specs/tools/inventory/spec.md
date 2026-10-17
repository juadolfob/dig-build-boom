# tools/inventory Specification

## Purpose
Defines what a player carries (spade, blocks and one gun), how they switch between them, the ammo and block counts, and the default keys for tools and combat.

## Requirements

### Requirement: Carried tools
Every living player SHALL carry exactly three tools: the spade, blocks, and one gun (rifle, SMG or shotgun), and SHALL hold exactly one of them at a time.

#### Scenario: Spawn holding the gun
- **WHEN** a player spawns
- **THEN** they hold their gun

### Requirement: Switching tools
Switching tools SHALL take 0.5 s before the new tool can be used. During that time the new tool is shown being raised.

#### Scenario: Can't fire straight after switching
- **WHEN** a player switches to the rifle and presses fire 0.2 s later
- **THEN** no shot is fired until 0.5 s after the switch

### Requirement: Ammo and blocks
Each gun SHALL have a magazine and a reserve (see `combat/weapons`). The block stock SHALL hold up to 100 small-block units (0.5 m blocks). Both are tracked by the server.

#### Scenario: Stock limit
- **WHEN** a player with 100 units digs another block
- **THEN** their stock stays at 100

### Requirement: Refill on respawn
Respawning SHALL refill the magazine, reserve and block stock to full.

#### Scenario: Out of everything
- **WHEN** a player with no ammo and no blocks dies and respawns
- **THEN** they have a full magazine, full reserve and 100 block units

### Requirement: Default keys
The default bindings SHALL follow AoS: 1 spade, 2 blocks, 3 gun, mouse wheel cycles tools, left mouse uses the tool, right mouse is the secondary use (aim, or spade column dig), R reloads, E picks a block colour from the world, arrow keys move through the colour palette, comma opens team choice, period opens weapon choice, and Left Alt is "fine placement". All of these SHALL be rebindable like the movement keys.

#### Scenario: Selecting the spade
- **WHEN** a player presses 1
- **THEN** they switch to the spade
