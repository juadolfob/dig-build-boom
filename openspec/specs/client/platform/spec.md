# client/platform Specification

## Purpose
Defines where the WebSpades client runs (the Roblox app, and Roblox Studio playtests for development) and what it must achieve there: performance targets and smooth play at high frame rates.

## Requirements

### Requirement: Performance target
On a mid-range laptop with integrated graphics at 1920 × 1080, the Roblox client SHALL hold at least 60 fps in a 32-player match on an imported classic map, while the game's own data (Luau memory, world buffers and editable meshes) stays under 512 MiB.

#### Scenario: Reference laptop
- **WHEN** a 32-player match runs on the reference laptop for 5 minutes
- **THEN** the 1% low frame rate is at least 60 fps and the developer console shows under 512 MiB for the game's own data

### Requirement: Roblox experience
The game SHALL be a Roblox experience that players join from the Roblox app on Windows and macOS, with no other download. Phone, tablet and console controls are out of scope until a later change.

#### Scenario: Joining from the Roblox app
- **WHEN** a player presses Play on the experience page in the Roblox app on Windows
- **THEN** they join a server running a match

### Requirement: Studio playtest
Building the place from the repository and pressing Play in Roblox Studio SHALL start a local match on the bundled test map, so every feature can be tried without publishing.

#### Scenario: Local test
- **WHEN** a developer builds the place file, opens it in Studio and presses Play
- **THEN** they spawn on the test map and can move, dig, build and shoot

### Requirement: High frame rates
The client SHALL run at whatever frame rate the player's Roblox settings allow (up to 240 fps). The own player SHALL be drawn between simulation steps, so motion stays smooth above 60 fps, and per-frame background work such as building meshes SHALL shrink with the frame time. The game menu SHALL tell players where Roblox's frame rate setting is, since games can't change it.

#### Scenario: 144 Hz screen
- **WHEN** a player sets Roblox's maximum frame rate to 144 and strafes
- **THEN** their view moves smoothly at 144 fps, not in 60 Hz steps

#### Scenario: Loading at 240 fps
- **WHEN** the world around a player at 240 fps is still being built
- **THEN** each frame spends at most about a quarter of its time starting chunk builds

#### Scenario: Finding the setting
- **WHEN** a player opens the game menu
- **THEN** it shows where to raise Roblox's maximum frame rate
