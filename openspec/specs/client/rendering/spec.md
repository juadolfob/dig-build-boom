# client/rendering Specification

## Purpose
Defines how the world looks and how much of it is drawn: view distance and fog, BetterSpades shading and lighting, field of view, the sea, merged faces, how chunks are drawn within the client's mesh budget, and the distant terrain.

## Requirements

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

### Requirement: Distance fog
The world and players SHALL fade into the fog colour with distance, staying within 0.1 of BetterSpades' fog amount 1 − e^(−(0.015·d)²) (d in meters) at every distance, and SHALL be drawn entirely in the fog colour from 120 m on, so the edge of the view is never a hard cut. The sky SHALL be drawn in the fog colour.

#### Scenario: Edge of view
- **WHEN** a block is 125 m away
- **THEN** it is drawn in the fog colour

#### Scenario: Middle distance
- **WHEN** a block is 64 m away
- **THEN** its colour is between 50% and 70% fog colour

#### Scenario: Sky
- **WHEN** a player looks straight up in the open
- **THEN** they see only the fog colour

### Requirement: Server-chosen fog colour
The fog colour SHALL come from the map's metadata and SHALL be changeable by the server during a match. The default SHALL be AoS's sky blue, #80E8FF.

#### Scenario: Server changes the fog
- **WHEN** the server sets the fog colour to dark red during a match
- **THEN** every client's fog and sky turn dark red

### Requirement: Face shading
Each visible block face SHALL be drawn in the block's colour multiplied by a factor for its direction, as in BetterSpades: top 1.0, bottom 0.5, ±x 0.75, −y 0.875, +y 0.625.

#### Scenario: Side faces are darker
- **WHEN** a lone white block stands in the open
- **THEN** its top is drawn white and its +x face at 75% brightness

### Requirement: Corner shading
Each face corner SHALL be darkened by its neighbours, as in BetterSpades: 1.0 minus 0.25 for each solid block among its two side neighbours and its corner neighbour, or 0.25 when both side neighbours are solid.

#### Scenario: Inside corner
- **WHEN** a floor meets a wall
- **THEN** the floor corners along the wall are drawn darker than the middle of the floor

### Requirement: Sun shadow
Each block SHALL be darkened by blocks above it toward the sun, as in BetterSpades: checking up to 9 steps of 1 m up and 1 m toward −y, each solid step subtracts 18, 16, 14 … 2 out of 127 from full brightness.

#### Scenario: Under an overhang
- **WHEN** a floor block has a solid roof 1 m above and 1 m toward −y
- **THEN** it is drawn darker than the same floor in the open

### Requirement: Flat lighting
The world SHALL be lit only by the baked shading: no dynamic shadows, sun shading, reflections or time of day, so a block's on-screen colour depends only on its colour, its shading and fog.

#### Scenario: Same colour everywhere
- **WHEN** two identical blocks with identical neighbours are in different parts of the map
- **THEN** they are drawn in the same colour at the same distance

### Requirement: Field of view
The vertical field of view SHALL default to 70° and be adjustable from 70° to 100° in the settings. While aiming a gun (and not sprinting) it SHALL narrow to 43°.

#### Scenario: Aiming zoom
- **WHEN** a player holding the rifle presses the right mouse button
- **THEN** the field of view narrows from 70° to 43°

### Requirement: Sea surface
The top of the floor, wherever no block covers it, SHALL be drawn as the sea: flat in the water colour, without corner shading or sun shadows.

#### Scenario: Shore
- **WHEN** a player looks at the sea next to a wall standing in it
- **THEN** the water next to the wall is the same colour as the open water

### Requirement: Merged faces
Neighbouring block faces SHALL be drawn as one larger face wherever that leaves the colour at every point unchanged, so the same view needs fewer triangles.

#### Scenario: Flat field
- **WHEN** a flat 12 m × 12 m area of one colour lies in the open
- **THEN** its top is drawn as a single face

#### Scenario: Shading kept
- **WHEN** faces next to a wall are darkened by corner shading
- **THEN** they look exactly as they would unmerged

### Requirement: Distant terrain
Chunks in view that aren't drawn in detail (not built yet, or beyond what the device can draw) SHALL be drawn as boxes following the top surface of the world at a 2 m resolution, in the colours of the top blocks and with the same face shading as blocks, without using the mesh budget.

#### Scenario: Joining
- **WHEN** a player joins and the terrain around them is still being built
- **THEN** it is visible at once as boxes, and detail replaces them nearest first

#### Scenario: Bridge from afar
- **WHEN** a bridge over the sea is drawn as distant terrain
- **THEN** it shows as a deck, not as a wall down to the water

### Requirement: Edits first
Chunks changed by block edits SHALL be redrawn before chunks that are only loading, and a chunk being redrawn SHALL keep showing its previous look until the new one replaces it.

#### Scenario: Digging while the view loads
- **WHEN** a player digs a block while distant chunks are still being built
- **THEN** the hole is drawn before those chunks

#### Scenario: No gaps
- **WHEN** a chunk is redrawn after a change
- **THEN** its previous look stays visible until the new look replaces it
