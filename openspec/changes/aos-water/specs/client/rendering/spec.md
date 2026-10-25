## ADDED Requirements

### Requirement: Sea surface
The top of the floor, wherever no block covers it, SHALL be drawn as the sea: flat in the water colour, without corner shading or sun shadows.

#### Scenario: Shore
- **WHEN** a player looks at the sea next to a wall standing in it
- **THEN** the water next to the wall is the same colour as the open water

## REMOVED Requirements

### Requirement: Transparent water
**Reason**: There is no deep water to see into; the sea is the floor (see Sea surface).
**Migration**: None.

### Requirement: Underwater view
**Reason**: The camera can't go under water any more.
**Migration**: None.
