## MODIFIED Requirements

### Requirement: Map delivery
The server SHALL send the map to each client region by region (64 m × 64 m), each region as the server's world has it at that moment, edits included. A client SHALL request the regions within 200 m of its player (or of its team's spawn areas while waiting to spawn), nearest first, with at most 4 requests outstanding, and SHALL drop regions further than 264 m. Block changes for a region that is still loading SHALL be applied after it loads, when they are newer than the region's snapshot. The player SHALL NOT spawn before the client reports that its map header and overview are ready.

#### Scenario: Joining a match in progress
- **WHEN** a client joins a server where 300 block changes have happened
- **THEN** every region it loads already includes those changes, and its world matches the server's wherever it has loaded

#### Scenario: Region beyond reach
- **WHEN** a player is 500 m from a region
- **THEN** their client does not hold that region's blocks

#### Scenario: Walking across a big map
- **WHEN** a player sprints across the generated 2 km map
- **THEN** regions ahead load before they come within the 136 m view distance, and regions left behind are dropped

#### Scenario: Change while a region loads
- **WHEN** a block in a region changes after the server encoded the region but before the client received it
- **THEN** the client's copy of the region ends up with the change

## ADDED Requirements

### Requirement: Waiting for nearby regions
A client SHALL NOT simulate or send movement while any region within 32 m of its player is missing, so its prediction never runs on missing ground.

#### Scenario: Spawning far from loaded regions
- **WHEN** a player spawns where no region is loaded yet
- **THEN** they stay at the spawn point until the nearby regions arrive, then move normally

#### Scenario: Outrunning the streaming
- **WHEN** a player reaches ground whose region has not arrived yet
- **THEN** they stop until it arrives, and their position never disagrees with the server's

### Requirement: Remote position precision
Positions of other players SHALL be sent with a precision of at least 1/64 m on maps up to 1024 m across and at least 1/32 m on maps up to 2048 m across.

#### Scenario: Far corner of a big map
- **WHEN** a player stands 2000 m from the origin on a 2048 m map
- **THEN** other clients receive their position within 3.2 cm
