## MODIFIED Requirements

### Requirement: Distance fog
Above water, the world and players SHALL fade into the fog colour with distance, staying within 0.1 of BetterSpades' fog amount 1 − e^(−(0.015·d)²) (d in meters) at every distance, and SHALL be drawn entirely in the fog colour from 120 m on, so the edge of the view is never a hard cut. The sky SHALL be drawn in the fog colour.

#### Scenario: Edge of view
- **WHEN** a block is 125 m away
- **THEN** it is drawn in the fog colour

#### Scenario: Middle distance
- **WHEN** a block is 64 m away
- **THEN** its colour is between 50% and 70% fog colour

#### Scenario: Sky
- **WHEN** a player looks straight up in the open
- **THEN** they see only the fog colour

## ADDED Requirements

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
