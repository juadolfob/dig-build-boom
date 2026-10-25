## MODIFIED Requirements

### Requirement: View distance
The client SHALL draw the world out to where the fog ends (110 m) horizontally from the camera, nearest chunks first, and SHALL NOT draw blocks beyond it. When the device cannot hold the whole view, it SHALL keep the chunks nearest the camera and draw a shorter view, and try the full view again later.

#### Scenario: Distant block hidden
- **WHEN** a solid block is 140 m away from the camera
- **THEN** it is not drawn

#### Scenario: Device budget full
- **WHEN** the client runs out of mesh memory before the whole view is built
- **THEN** every chunk nearer than the shortened view distance is still drawn

## ADDED Requirements

### Requirement: Merged faces
Neighbouring block faces SHALL be drawn as one larger face wherever that leaves the colour at every point unchanged, so the same view needs fewer triangles.

#### Scenario: Flat field
- **WHEN** a flat 12 m × 12 m area of one colour lies in the open
- **THEN** its top is drawn as a single face

#### Scenario: Shading kept
- **WHEN** faces next to a wall are darkened by corner shading
- **THEN** they look exactly as they would unmerged
