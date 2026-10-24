## ADDED Requirements

### Requirement: Map delivery
The map SHALL reach clients as part of the place. On joining, a client SHALL load the server's current map, then apply every block change made since the server loaded it, in order. The player SHALL NOT spawn before the client reports that its world is ready.

#### Scenario: Joining a match in progress
- **WHEN** a client joins a server where 300 block changes have happened
- **THEN** after loading, its world matches the server's, and only then does the player spawn

### Requirement: Fog of war
The server SHALL NOT send a client the state of an enemy who is more than 136 m from that client's player (the 128 m view distance plus 8 m). Teammates SHALL always be sent.

#### Scenario: Distant enemy
- **WHEN** an enemy is 200 m from a player
- **THEN** that player's client receives no state for the enemy and does not draw them

#### Scenario: Enemy comes into view
- **WHEN** an enemy moves from 150 m to 120 m away
- **THEN** the client starts receiving their state and draws them

## MODIFIED Requirements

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

## REMOVED Requirements

### Requirement: Map cache
**Reason**: The map is part of the place, which Roblox delivers and caches.
**Migration**: Map delivery.

### Requirement: World streaming
**Reason**: The map is part of the place.
**Migration**: Map delivery.

### Requirement: Empty chunks are not sent
**Reason**: There is no chunk streaming any more.
**Migration**: The map package stores empty space compactly (`world/map-format`).
