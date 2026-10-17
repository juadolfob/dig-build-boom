# combat/hit-detection Specification

## Purpose
Defines how the server decides what a shot or spade swing hits: rewinding for lag, the hit zones of a player's body, and what blocks a bullet.

## Requirements

### Requirement: Server decides hits
Only the server SHALL decide what a shot or swing hits, using the shooter's position and view direction at the tick of that input. Clients SHALL NOT report hits.

#### Scenario: Client claims a hit
- **WHEN** a modified client sends a message claiming it hit a player
- **THEN** the server ignores it and that player takes no damage

### Requirement: Lag compensation
For each input, the client SHALL tell the server which server tick its view of other players showed. The server SHALL test hits against other players' positions at that tick, but never more than 250 ms in the past. Blocks are always tested in their current state.

#### Scenario: Shooting a running enemy at 100 ms latency
- **WHEN** a player with 100 ms latency fires exactly at a running enemy as drawn on their screen
- **THEN** the server registers the hit

#### Scenario: Rewind limit
- **WHEN** a client claims a view 500 ms in the past
- **THEN** the server tests against positions from 250 ms ago

### Requirement: Hit zones
A player's box SHALL be split into zones by height above its bottom: legs below 37% of the box height, head from 72% upward within a 0.6 m wide area at the centre, and the torso in between. Torso-height hits more than 0.3 m to the side of the centre, measured along the player's facing direction's right vector, SHALL count as arms. Head-height hits outside the head area SHALL count as torso.

#### Scenario: Standing player zones
- **WHEN** a standing player (2.7 m box) is hit at 2.3 m height through the centre
- **THEN** the hit counts as a head hit

#### Scenario: Arm hit
- **WHEN** a standing player is hit at 1.5 m height, 0.4 m to their right of centre
- **THEN** the hit counts as an arm hit

### Requirement: First thing hit
A bullet or swing SHALL hit only the first solid block or enemy box along its path. Teammates SHALL NOT stop bullets.

#### Scenario: Two enemies in a line
- **WHEN** a rifle bullet passes through the position of two enemies standing one behind the other
- **THEN** only the nearer enemy takes damage
