# client/hud Specification

## Purpose
Defines what the player sees on screen while playing: health, ammo, tools, block stock and colour, crosshair, kill feed, respawn and choice screens, and the visual feedback for shots and the held tool.

## Requirements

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

### Requirement: Colour palette
With the block tool, the HUD SHALL show a palette of colours in the AoS layout. The selected colour SHALL be highlighted, and changing it (arrow keys or the pick key) SHALL update the display right away.

#### Scenario: Choosing a colour
- **WHEN** a player presses the right arrow key with the block tool
- **THEN** the next palette colour is highlighted and becomes the block colour

### Requirement: Kill feed
Every death SHALL appear in a kill feed for 6 s, showing the killer and victim in their team colours and the cause.

#### Scenario: Fall death
- **WHEN** a player dies from a fall
- **THEN** the feed shows only the victim's name with a "fell" cause

### Requirement: Respawn screen
While dead, the HUD SHALL show the seconds until respawning and let the player choose the weapon for their next life.

#### Scenario: Countdown
- **WHEN** a player has been dead for 2 s
- **THEN** the screen shows 3 seconds until respawning

### Requirement: Team choice
The team-choice screen SHALL show both teams with their player counts and let the player pick one. It SHALL open by itself when a player joins, over a view of the map, and stay until they pick.

#### Scenario: Joining
- **WHEN** a player joins and the map header has loaded
- **THEN** the screen shows Blue and Green with their player counts, and the mouse is free

#### Scenario: Opening team choice
- **WHEN** a player presses the team-choice key
- **THEN** a screen shows Blue and Green with their player counts

### Requirement: Damage feedback
When the local player takes damage, the screen SHALL flash red, stronger for more damage.

#### Scenario: Getting shot
- **WHEN** the local player takes 49 damage
- **THEN** a red flash appears and fades within 0.5 s

### Requirement: Shot visuals
Every shot by any player SHALL be drawn as a short-lived tracer from the shooter's gun along the bullet's path, so players can see where fire comes from.

#### Scenario: Seeing enemy fire
- **WHEN** an enemy 40 m away fires an SMG burst
- **THEN** the local player sees tracers coming from the enemy's position

### Requirement: Game menu
Pressing F1 or the menu button in the top-left corner SHALL open the WebSpades game menu and free the mouse. It holds the game's own options, including the god mode switch for players allowed to use it. Escape SHALL keep opening Roblox's own menu.

#### Scenario: Opening the menu
- **WHEN** a player presses F1 during a match
- **THEN** the game menu opens and the mouse is free

#### Scenario: Closing the menu
- **WHEN** the menu is open and the player presses F1 again
- **THEN** the menu closes and the mouse is locked again
