# client/platform Delta

## MODIFIED Requirements

### Requirement: Roblox experience
The game SHALL be a Roblox experience that players join from the Roblox app on Windows, macOS, Android and iOS, with no other download. Console and VR controls are out of scope until a later change.

#### Scenario: Joining from the Roblox app
- **WHEN** a player presses Play on the experience page in the Roblox app on Windows
- **THEN** they join a server running a match

#### Scenario: Joining from a phone
- **WHEN** a player presses Play in the Roblox app on an Android phone
- **THEN** they join the same kind of server and can play by touch

## ADDED Requirements

### Requirement: Phone performance
On a mid-range phone from the last three years, the client SHALL hold at least 30 fps in a match on an imported classic map, drawing the world in detail to at least 48 m ahead, and SHALL keep running for 15 minutes without Roblox closing it for lack of memory.

#### Scenario: Reference phone
- **WHEN** the phone test build runs on the reference phone for 15 minutes
- **THEN** its stats panel shows a 1 % low of at least 30 fps and a detailed distance of at least 48 m ahead
