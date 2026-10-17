## MODIFIED Requirements

### Requirement: Status display
While alive, the HUD SHALL show the player's health and the current tool, and depending on the tool held:
- the gun's magazine and reserve, with the gun;
- the block stock in 1 m blocks, followed by "+n" when n half-meter units are left over, and the current colour, with blocks;
- the grenade count, with grenades.

#### Scenario: Ammo after shooting
- **WHEN** a player with a full rifle fires three shots
- **THEN** the HUD shows 7 / 50

#### Scenario: Blocks after carving
- **WHEN** a player with 60 blocks carves three 0.5 m blocks and selects blocks
- **THEN** the HUD shows 60 +3

#### Scenario: Grenade count
- **WHEN** a player who has thrown one grenade holds grenades
- **THEN** the HUD shows 2 next to a grenade icon

## ADDED Requirements

### Requirement: Game menu
Pressing F1 or the menu button in the top-left corner SHALL open the WebSpades game menu and free the mouse. It holds the game's own options, including the god mode switch for players allowed to use it. Escape SHALL keep opening Roblox's own menu.

#### Scenario: Opening the menu
- **WHEN** a player presses F1 during a match
- **THEN** the game menu opens and the mouse is free

#### Scenario: Closing the menu
- **WHEN** the menu is open and the player presses F1 again
- **THEN** the menu closes and the mouse is locked again
