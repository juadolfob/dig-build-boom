## MODIFIED Requirements

### Requirement: Block contents
Each block SHALL be exactly one of: air, or solid with a 24-bit RGB colour.

#### Scenario: Solid block keeps its colour
- **WHEN** a solid block is placed with colour #7A5C3B
- **THEN** reading that block afterwards returns solid with colour #7A5C3B

#### Scenario: Air by default
- **WHEN** reading a block that was never set
- **THEN** the result is air

## ADDED Requirements

### Requirement: Sea at the bottom
The indestructible floor (see Indestructible floor) SHALL be the sea, as AoS's bottom layer is: solid to stand on, never removable, and shown as water wherever no block covers it. Removing any other block SHALL leave air.

#### Scenario: Digging down to the sea
- **WHEN** a player digs out every block above the floor somewhere on land
- **THEN** the bottom of the hole is shown as water and they can stand in it

#### Scenario: No flooding
- **WHEN** a block next to the open sea is removed
- **THEN** it becomes air

## REMOVED Requirements

### Requirement: Water level
**Reason**: The sea is always the floor, so worlds no longer have a water level.
**Migration**: Packages may still carry a `waterLevel`; it is ignored.

### Requirement: Water is static
**Reason**: There are no water blocks any more.
**Migration**: None.

### Requirement: Removing blocks next to water
**Reason**: Removing a block always leaves air (see Sea at the bottom).
**Migration**: None.

### Requirement: Placing blocks in water
**Reason**: There are no water blocks to place into; blocks are placed in air above the sea.
**Migration**: None.
