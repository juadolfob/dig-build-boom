## ADDED Requirements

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
