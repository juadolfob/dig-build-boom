## ADDED Requirements

### Requirement: Merged faces
Neighbouring block faces SHALL be drawn as one larger face wherever that leaves the colour at every point unchanged, so the same view needs fewer triangles.

#### Scenario: Flat field
- **WHEN** a flat 12 m × 12 m area of one colour lies in the open
- **THEN** its top is drawn as a single face

#### Scenario: Shading kept
- **WHEN** faces next to a wall are darkened by corner shading
- **THEN** they look exactly as they would unmerged

### Requirement: Distant terrain
Chunks not drawn in detail SHALL be drawn as boxes following the top surface of the world at a 2 m resolution, in the colours of the top blocks and with the same face shading as blocks, without using the mesh budget.

#### Scenario: Turning around
- **WHEN** a player turns around on a big map
- **THEN** the terrain behind them is visible at once, and detail fills in nearest first

#### Scenario: Bridge from afar
- **WHEN** a bridge over the sea is drawn as distant terrain
- **THEN** it shows as a deck, not as a wall down to the water
