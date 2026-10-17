# client/rendering Specification

## Purpose
Defines the basic look of the world that gameplay depends on: view distance, fog, how water is drawn, and the underwater view. Visual detail (lighting, effects) is left to later changes.

## Requirements

### Requirement: View distance
The client SHALL draw the world out to 128 m horizontally from the camera and SHALL NOT draw blocks beyond it.

#### Scenario: Distant block hidden
- **WHEN** a solid block is 140 m away from the camera
- **THEN** it is not drawn

### Requirement: Distance fog
Above water, the world SHALL fade into the fog colour with distance, fully reaching the fog colour at the 128 m view distance, so the edge of the view is never a hard cut. The fog colour SHALL be the sky colour.

#### Scenario: Edge of view
- **WHEN** a block is 127 m away
- **THEN** it is drawn almost entirely in the fog colour

### Requirement: Server-chosen fog colour
The fog colour SHALL come from the map's metadata and SHALL be changeable by the server during a match. The default SHALL be AoS's sky blue, #80E8FF.

#### Scenario: Server changes the fog
- **WHEN** the server sets the fog colour to dark red during a match
- **THEN** every client's fog and sky turn dark red

### Requirement: Transparent water
Water SHALL be drawn as a slightly transparent surface (between 60% and 80% opaque), so solid blocks and players under shallow water are visible through it. Faces between water blocks SHALL NOT be drawn.

#### Scenario: Seeing the lake bed
- **WHEN** a player looks down into 1 m deep water from above
- **THEN** the blocks under the water are visible through the surface

### Requirement: Underwater view
While the camera is inside water, the view SHALL be tinted blue and the fog SHALL reach full strength at 16 m instead of 128 m.

#### Scenario: Diving
- **WHEN** a player's camera goes below the water surface
- **THEN** the view turns blue-tinted and objects more than 16 m away disappear into the fog
