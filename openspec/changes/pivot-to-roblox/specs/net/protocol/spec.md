## ADDED Requirements

### Requirement: Roblox remote messages
Client and server SHALL exchange game messages only through the remote events the server creates at start-up: unreliable events for input frames and player states, a reliable event for everything else. Each message SHALL be a binary buffer that starts with a message type, encoded and decoded by shared code.

#### Scenario: Unknown message type
- **WHEN** the server receives a message whose type it does not know
- **THEN** it ignores the message

#### Scenario: Flood of malformed messages
- **WHEN** a client sends 20 malformed messages within 10 s
- **THEN** the server removes that player from the server

### Requirement: Unreliable message size
Every message sent over an unreliable event SHALL be at most 900 bytes after encoding. Data that can be larger SHALL be split into several messages or sent reliably.

#### Scenario: Many players in view
- **WHEN** 32 players are in view of a client
- **THEN** their states arrive in several unreliable messages, each at most 900 bytes

### Requirement: Inputs survive packet loss
Each input message SHALL carry the most recent unacknowledged input frames (up to 8) with their sequence numbers. The server SHALL apply each input frame exactly once and in sequence order.

#### Scenario: One message lost
- **WHEN** one of a client's input messages is dropped
- **THEN** the server still applies every input frame in order, using the copies in the next message

#### Scenario: Duplicate frames
- **WHEN** the server receives an input frame it has already applied
- **THEN** it ignores that frame

### Requirement: Same version on server and client
Clients SHALL run the same game version as the server they join. Publishing a new version SHALL NOT disconnect players in a running match: existing servers keep their version until they empty or are migrated with Roblox's update migration.

#### Scenario: Update published
- **WHEN** a new version is published while matches are running
- **THEN** players already in a match keep playing, and newly started servers run the new version

## MODIFIED Requirements

### Requirement: Player names
Players SHALL be shown by their Roblox display name. When two players on a server share a display name, both SHALL be shown with their username after it, for example "Builder (@builder_two)".

#### Scenario: Duplicate name
- **WHEN** two players whose display name is "Builder" are on one server
- **THEN** the kill feed and scoreboard show each of them as "Builder (@username)"

## REMOVED Requirements

### Requirement: WebSocket transport
**Reason**: Roblox handles the connection.
**Migration**: Roblox remote messages.

### Requirement: WebTransport for servers without a domain
**Reason**: Roblox hosts the servers.
**Migration**: None.

### Requirement: Same messages on every transport
**Reason**: There is one transport, Roblox's.
**Migration**: None.

### Requirement: Message framing
**Reason**: Roblox frames messages; our buffers only carry a type byte.
**Migration**: Roblox remote messages, Unreliable message size.

### Requirement: Protocol version handshake
**Reason**: Roblox authenticates players and guarantees that clients run the server's version.
**Migration**: Same version on server and client.

### Requirement: Version mismatch handling
**Reason**: Versions cannot differ on Roblox.
**Migration**: Same version on server and client.

### Requirement: Server full
**Reason**: Roblox does not send players to full servers.
**Migration**: Server size in `server/hosting`.

### Requirement: Keep-alive and timeout
**Reason**: Roblox detects lost connections and removes the player.
**Migration**: None.
