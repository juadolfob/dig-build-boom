## MODIFIED Requirements

### Requirement: Default movement keys
The default bindings SHALL follow AoS on every platform: W/A/S/D move, Space jumps, Shift sprints, V sneaks and Ctrl crouches.

#### Scenario: Fresh install in Firefox
- **WHEN** a player who used the browser prototype in Firefox joins the Roblox game for the first time
- **THEN** crouch is bound to Ctrl

#### Scenario: Native client
- **WHEN** a new player starts the game in the Roblox app
- **THEN** crouch is bound to Ctrl

### Requirement: Mouse capture
In first person the client SHALL lock the mouse to the centre of the screen so mouse movement turns the view without limit, and SHALL free the mouse while the game menu, a choice screen or Roblox's own menu is open.

#### Scenario: Escape releases the mouse
- **WHEN** a player in a match presses Escape
- **THEN** Roblox's menu opens and the mouse is free

#### Scenario: Opening the game menu frees the mouse
- **WHEN** a player in a match opens the game menu
- **THEN** the cursor is free and moving the mouse does not turn the view

### Requirement: Settings storage
Settings (bindings, mouse sensitivity, field of view, volume, graphics and camera options) SHALL be saved per Roblox account on Roblox's servers and loaded whenever the player joins any server of the experience. If loading or saving fails, the client SHALL keep working with defaults or the current values and tell the player that settings were not loaded or saved.

#### Scenario: Settings persist
- **WHEN** a player changes mouse sensitivity, leaves, and later joins a different server
- **THEN** the new sensitivity is in effect

#### Scenario: Browser storage unavailable
- **WHEN** Roblox's data storage fails while loading the player's settings
- **THEN** they play with the defaults and see a message that their settings could not be loaded

## REMOVED Requirements

### Requirement: Browser shortcut protection
**Reason**: There is no browser; Ctrl+W does nothing in the Roblox app.
**Migration**: Crouch is Ctrl everywhere (see Default movement keys).

### Requirement: Leave confirmation
**Reason**: Players leave through Roblox's own menu, which already asks.
**Migration**: None.

### Requirement: BetterSpades settings import
**Reason**: Roblox experiences cannot read files on the player's computer.
**Migration**: Players set sensitivity and field of view in the game menu.
