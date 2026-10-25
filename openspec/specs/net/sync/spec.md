# net/sync Specification

## Purpose
Defines how the shared game state stays consistent between the authoritative server and each client: input handling, client prediction and correction, streaming the world region by region, and broadcasting block changes and other players.

## Requirements

### Requirement: Server authority
The server SHALL be the only source of truth for player positions and the world. Clients SHALL send inputs (movement keys, view direction, actions) tagged with a tick sequence number, never positions.

#### Scenario: Client cannot teleport
- **WHEN** a modified client sends inputs that would require moving faster than the movement rules allow
- **THEN** the server's player position follows the movement rules, not the client's claim

### Requirement: Client-side prediction
A client SHALL apply its own inputs to its local player immediately, using the shared movement rules, without waiting for the server.

#### Scenario: Instant response on a laggy connection
- **WHEN** a player with 150 ms latency presses forward
- **THEN** their own view starts moving on the next rendered frame

### Requirement: Reconciliation
The server SHALL tell each client the last input sequence number it processed together with the resulting player state. The client SHALL reset to that state and replay its unacknowledged inputs; if the result differs from its prediction, it SHALL smooth the visual correction over at most 100 ms.

#### Scenario: Prediction matches
- **WHEN** the server's state matches the client's prediction for the acknowledged tick
- **THEN** the client's displayed position does not visibly jump

#### Scenario: Prediction is wrong
- **WHEN** the server rejects movement the client predicted (for example a block appeared in the way)
- **THEN** the client ends up at the server-confirmed position, blended over no more than 100 ms

### Requirement: Remote player updates
The server SHALL send each client the state of other players at least 20 times per second. Clients SHALL display other players by interpolating between received states rather than snapping to them.

#### Scenario: Smooth remote movement
- **WHEN** another player runs in a straight line
- **THEN** the observing client shows continuous motion without stepping at the update rate

### Requirement: Player capacity
The maximum number of players per server SHALL be set in the experience's settings, defaulting to 32 and at most 64. With 64 players moving, the server SHALL send each client no more than 50 KB/s on average.

#### Scenario: Bandwidth at 64 players
- **WHEN** 64 players run around constantly for one minute
- **THEN** each client receives at most 50 KB/s on average

### Requirement: Block change broadcast
Every accepted block change SHALL be sent to all clients in the order the server applied it, including clients still loading the map, which apply the changes after loading.

#### Scenario: Change during streaming
- **WHEN** a block changes while a joining client is still loading the map
- **THEN** that client also applies the change and its world matches the server's

#### Scenario: Order is preserved
- **WHEN** a block is placed and then removed in consecutive ticks
- **THEN** every client ends with that block in the same state as the server

### Requirement: Map delivery
The server SHALL send the map to each client region by region (64 m × 64 m), each region as the server's world has it at that moment, edits included. Block changes for a region that is still loading SHALL be applied after it loads, when they are newer than the region's snapshot. The player SHALL NOT spawn before the client reports that its map header and overview are ready.

#### Scenario: Joining a match in progress
- **WHEN** a client joins a server where 300 block changes have happened
- **THEN** every region it loads already includes those changes, and its world matches the server's wherever it has loaded

#### Scenario: Change while a region loads
- **WHEN** a block in a region changes after the server encoded the region but before the client received it
- **THEN** the client's copy of the region ends up with the change

### Requirement: Region streaming
A client SHALL request the regions within 200 m of its player (or of its team's spawn areas while waiting to spawn), nearest first, with at most 4 requests outstanding, and SHALL drop regions further than 264 m. The server SHALL send at most 8 regions per second to each client.

#### Scenario: Region beyond reach
- **WHEN** a player is 500 m from a region
- **THEN** their client does not hold that region's blocks

#### Scenario: Walking across a big map
- **WHEN** a player sprints across the generated 2 km map
- **THEN** regions ahead load before they come into view, and regions left behind are dropped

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

### Requirement: Fog of war
The server SHALL NOT send a client the state of an enemy who is more than 136 m from that client's player (beyond the 110 m view distance, with a margin for players running into view). Teammates SHALL always be sent.

#### Scenario: Distant enemy
- **WHEN** an enemy is 200 m from a player
- **THEN** that player's client receives no state for the enemy and does not draw them

#### Scenario: Enemy comes into view
- **WHEN** an enemy moves from 150 m to 120 m away
- **THEN** the client starts receiving their state and draws them
