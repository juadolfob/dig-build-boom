# net/sync Specification

## Purpose
Defines how the shared game state stays consistent between the authoritative server and each client: input handling, client prediction and correction, world delivery and caching, and broadcasting block changes and other players.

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
The maximum number of players SHALL be configurable per server, defaulting to 32. With 64 players moving, the server SHALL send each client no more than 64 KiB/s of player updates on average.

#### Scenario: Bandwidth at 64 players
- **WHEN** 64 players run around constantly for one minute
- **THEN** each client receives at most 64 KiB/s of player update data on average

### Requirement: Map cache
Clients SHALL keep downloaded maps in a local cache keyed by content hash. When the welcome's map hash is already cached, the client SHALL tell the server, and the server SHALL send only the chunks that have changed since the map was loaded.

#### Scenario: Rejoining the same map
- **WHEN** a client that has the map cached joins a server where 20 chunks have changed
- **THEN** the server sends only those 20 chunks, and the client's world matches the server's

#### Scenario: Cache miss
- **WHEN** the client does not have the map cached
- **THEN** the server streams the whole world and the client caches the original map once it has it

### Requirement: World streaming
When the client needs the world, the server SHALL send it chunk by chunk, closest chunks to the player's spawn point first, and SHALL NOT spawn the player until every chunk within 32 m of the spawn point has been delivered.

#### Scenario: Spawning waits for nearby terrain
- **WHEN** a client has received only half of the chunks within 32 m of its spawn point
- **THEN** the player is not yet spawned

#### Scenario: Full world eventually arrives
- **WHEN** a client stays connected
- **THEN** it eventually receives every chunk that is not entirely air

### Requirement: Empty chunks are not sent
Chunks that are entirely air SHALL NOT be sent; a client SHALL treat any chunk it has not received, after the server signals the end of streaming, as air.

#### Scenario: Sky chunks skipped
- **WHEN** a world whose top two chunk layers are entirely air is streamed
- **THEN** no chunk data is sent for those layers

### Requirement: Block change broadcast
Every accepted block change SHALL be sent to all connected clients, in the order the server applied them, including clients still streaming the world.

#### Scenario: Change during streaming
- **WHEN** a block changes in a chunk that a joining client has already received
- **THEN** that client also receives the change and its copy of the world matches the server's

#### Scenario: Order is preserved
- **WHEN** a block is placed and then removed in consecutive ticks
- **THEN** every client ends with that block in the same state as the server
