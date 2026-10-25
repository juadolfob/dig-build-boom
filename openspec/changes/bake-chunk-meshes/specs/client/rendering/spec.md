## MODIFIED Requirements

### Requirement: View distance
The client SHALL show the terrain out to where the fog ends (110 m) horizontally from the camera in every direction, and SHALL NOT draw blocks beyond it. Every chunk in view SHALL be drawn in detail once it is built, nearest and toward the view direction first. Only chunks not built yet, or beyond what the device can draw, SHALL be drawn as distant terrain (see Distant terrain).

#### Scenario: Distant block hidden
- **WHEN** a solid block is 140 m away from the camera
- **THEN** it is not drawn

#### Scenario: Looking back
- **WHEN** a player turns around after the terrain around them has been built
- **THEN** the terrain behind them is drawn in detail at once, not as boxes

#### Scenario: Device limit
- **WHEN** a device can't draw every chunk in view
- **THEN** the chunks nearest the player and those ahead of them are drawn in detail, and the rest as distant terrain

### Requirement: Distant terrain
Chunks in view that aren't drawn in detail (not built yet, or beyond what the device can draw) SHALL be drawn as boxes following the top surface of the world at a 2 m resolution, in the colours of the top blocks and with the same face shading as blocks, without using the mesh budget.

#### Scenario: Joining
- **WHEN** a player joins and the terrain around them is still being built
- **THEN** it is visible at once as boxes, and detail replaces them nearest first

#### Scenario: Bridge from afar
- **WHEN** a bridge over the sea is drawn as distant terrain
- **THEN** it shows as a deck, not as a wall down to the water

## ADDED Requirements

### Requirement: Edits first
Chunks changed by block edits SHALL be redrawn before chunks that are only loading, and a chunk being redrawn SHALL keep showing its previous look until the new one replaces it.

#### Scenario: Digging while the view loads
- **WHEN** a player digs a block while distant chunks are still being built
- **THEN** the hole is drawn before those chunks

#### Scenario: No gaps
- **WHEN** a chunk is redrawn after a change
- **THEN** its previous look stays visible until the new look replaces it
