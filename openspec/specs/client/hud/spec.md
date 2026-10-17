# client/hud Specification

## Purpose
Defines what the player sees on screen while playing: health, ammo, tools, block stock and colour, crosshair, kill feed, respawn and choice screens, and the visual feedback for shots and the held tool.

## Requirements

### Requirement: Status display
While alive, the HUD SHALL show the player's health, the current tool, the gun's magazine and reserve (when holding the gun), and the block stock and current colour (when holding blocks).

#### Scenario: Ammo after shooting
- **WHEN** a player with a full rifle fires three shots
- **THEN** the HUD shows 7 / 50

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
The team-choice screen SHALL show both teams with their player counts and let the player pick one.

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

### Requirement: Placeholder models
Until real models exist, the held tool SHALL be drawn in first person as a simple voxel shape distinct for each tool and gun, and other players SHALL be drawn as boxes in their team colour with their held tool.

#### Scenario: Holding the spade
- **WHEN** a player switches to the spade
- **THEN** a spade-shaped placeholder is drawn in the lower right of their view
