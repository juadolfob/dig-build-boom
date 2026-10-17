# client/input Specification

## Purpose
Defines how players control the client and keep their settings: default keys, mouse capture, protection against browser shortcuts that would close the game, rebinding, and where settings are stored.

## Requirements

### Requirement: Default movement keys
The default bindings SHALL follow AoS: W/A/S/D move, Space jumps, Shift sprints, V sneaks, and crouch is Ctrl when shortcuts are locked (see "Browser shortcut protection") and C otherwise.

#### Scenario: Fresh install in Firefox
- **WHEN** a new player starts the browser client in Firefox
- **THEN** crouch is bound to C

#### Scenario: Native client
- **WHEN** a new player starts the native client
- **THEN** crouch is bound to Ctrl

### Requirement: Mouse capture
In-game, the client SHALL capture the mouse pointer (pointer lock in the browser) so mouse movement turns the view without limit, and SHALL release it when the player opens a menu or presses Escape.

#### Scenario: Escape releases the mouse
- **WHEN** a player in-game presses Escape
- **THEN** the pointer is released and a menu is shown

### Requirement: Browser shortcut protection
When the browser supports it, joining a match SHALL enter fullscreen and lock the keyboard, so Ctrl+W, Ctrl+T, Ctrl+N and similar shortcuts go to the game instead of the browser.

#### Scenario: Crouch-walk in Chrome
- **WHEN** a player in fullscreen in Chrome holds Ctrl and W
- **THEN** the player crouch-walks forward and the tab stays open

#### Scenario: Keyboard lock unavailable
- **WHEN** keyboard lock is not available (Firefox, Safari, or windowed mode) and crouch is still bound to Ctrl
- **THEN** the client warns once that Ctrl+W can close the tab and offers to switch crouch to C

### Requirement: Leave confirmation
While the player is in a match, the browser client SHALL ask the browser to confirm before the page is closed or navigated away from.

#### Scenario: Accidental Ctrl+W
- **WHEN** a player in a windowed Firefox match presses Ctrl+W
- **THEN** the browser asks whether to leave the page, and cancelling keeps the match running

### Requirement: Rebinding
Every action SHALL be rebindable to any key or mouse button, and the client SHALL warn when one input is bound to two actions.

#### Scenario: Rebind crouch
- **WHEN** a player binds crouch to Q
- **THEN** pressing Q crouches and Ctrl and C no longer do

### Requirement: Settings storage
Settings (bindings, mouse sensitivity, field of view, volume, graphics options) SHALL be stored as a TOML file on native and in browser storage on the web, using the same setting names. Settings SHALL survive restarts.

#### Scenario: Settings persist
- **WHEN** a player changes mouse sensitivity and restarts the client
- **THEN** the new sensitivity is still in effect

#### Scenario: Browser storage unavailable
- **WHEN** browser storage is blocked (for example in a private window)
- **THEN** the client runs with defaults and tells the player that settings won't be saved

### Requirement: BetterSpades settings import
The native client SHALL offer to import mouse sensitivity, field of view, volume and key bindings from a BetterSpades `config.ini`, mapping each to the matching WebSpades setting and ignoring the rest.

#### Scenario: Import sensitivity
- **WHEN** a player imports a `config.ini` with `mouse_sensitivity = 0.5`
- **THEN** the WebSpades setting gives the same turn per mouse movement as BetterSpades did
