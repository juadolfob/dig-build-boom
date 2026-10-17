# net/protocol Specification

## Purpose
Defines how a WebSpades client and server connect and exchange messages: the transports, how messages are framed, protocol versioning and updates, and the join handshake.

## Requirements

### Requirement: WebSocket transport
Servers SHALL accept WebSocket connections with binary frames only: `wss://` when configured with a certificate trusted by browsers, and `ws://` for local and LAN play.

#### Scenario: Browser connects over wss
- **WHEN** the browser client connects to a server's `wss://` URL backed by a trusted certificate
- **THEN** the connection opens without any plugin or extension

#### Scenario: Text frame received
- **WHEN** the server receives a text frame
- **THEN** it closes the connection with a protocol-error close reason

### Requirement: WebTransport for servers without a domain
Servers SHALL be able to accept WebTransport connections with a self-signed certificate valid for at most 14 days, renewed automatically. The server SHALL publish the certificate's SHA-256 fingerprint so clients can connect without a trusted certificate.

#### Scenario: Join a self-hosted server by IP
- **WHEN** a browser client is given a server address and its current certificate fingerprint
- **THEN** it connects over WebTransport without a domain name or trusted certificate

#### Scenario: Certificate renewal
- **WHEN** a server's self-signed certificate is 13 days old
- **THEN** the server has already created a new certificate and publishes its fingerprint

### Requirement: Same messages on every transport
Message contents and behaviour SHALL be identical regardless of transport.

#### Scenario: Mixed transports
- **WHEN** one client joins over WebSocket and another over WebTransport
- **THEN** both play together with identical behaviour

### Requirement: Message framing
Each message SHALL start with a message type identifier followed by its payload, and SHALL NOT exceed 1 MiB.

#### Scenario: Oversized message
- **WHEN** a peer receives a message larger than 1 MiB
- **THEN** it closes the connection with a protocol-error close reason

#### Scenario: Unknown message type
- **WHEN** a peer receives a message with a type identifier it does not know
- **THEN** it closes the connection with a protocol-error close reason

### Requirement: Protocol version handshake
The first message from a client SHALL be a hello carrying the protocol version and the player's chosen name. The server SHALL reply with either a welcome or a rejection with a reason, before sending anything else.

#### Scenario: Matching version
- **WHEN** a client sends hello with the server's protocol version and a valid name
- **THEN** the server replies welcome with the player's assigned id, the world dimensions and the map's content hash

#### Scenario: Message before hello
- **WHEN** a client sends any other message before hello
- **THEN** the server closes the connection with a protocol-error close reason

### Requirement: Version mismatch handling
On a version mismatch the server SHALL reject the hello with the version it expects. A browser client older than the server SHALL reload once to fetch the current client; a client newer than the server, or one that already reloaded, SHALL explain the mismatch instead.

#### Scenario: Outdated browser client
- **WHEN** a browser client with protocol version 3 joins a version 4 server
- **THEN** the client reloads the page once and joins with the updated client

#### Scenario: Server is older
- **WHEN** a version 5 client joins a version 4 server
- **THEN** the client shows that the server runs an older version and does not reload

### Requirement: Player names
Player names SHALL be 1 to 20 Unicode characters after trimming whitespace, SHALL NOT contain control characters, and SHALL be unique on the server among connected players.

#### Scenario: Duplicate name
- **WHEN** a client says hello with a name already used by a connected player
- **THEN** the server rejects the hello with a reason saying the name is taken

### Requirement: Server full
A server SHALL reject a hello with a "server full" reason when it already has its configured maximum number of players.

#### Scenario: Full server
- **WHEN** a client says hello to a server whose 32 player slots are all taken
- **THEN** the server rejects it with "server full"

### Requirement: Keep-alive and timeout
Each side SHALL treat the connection as dead and close it after 10 s without receiving any message. Each side SHALL send something at least once per second while connected.

#### Scenario: Silent client
- **WHEN** the server receives nothing from a client for 10 s
- **THEN** the server closes that connection and removes the player
