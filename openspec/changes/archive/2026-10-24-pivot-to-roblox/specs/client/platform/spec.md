## ADDED Requirements

### Requirement: Roblox experience
The game SHALL be a Roblox experience that players join from the Roblox app on Windows and macOS, with no other download. Phone, tablet and console controls are out of scope until a later change.

#### Scenario: Joining from the Roblox app
- **WHEN** a player presses Play on the experience page in the Roblox app on Windows
- **THEN** they join a server running a match

### Requirement: Studio playtest
Building the place from the repository and pressing Play in Roblox Studio SHALL start a local match on the bundled test map, so every feature can be tried without publishing.

#### Scenario: Local test
- **WHEN** a developer builds the place file, opens it in Studio and presses Play
- **THEN** they spawn on the test map and can move, dig, build and shoot

## MODIFIED Requirements

### Requirement: Performance target
On a mid-range laptop with integrated graphics at 1920 × 1080, the Roblox client SHALL hold at least 60 fps in a 32-player match on an imported classic map, while the game's own data (Luau memory, world buffers and editable meshes) stays under 512 MiB.

#### Scenario: Reference laptop
- **WHEN** a 32-player match runs on the reference laptop for 5 minutes
- **THEN** the 1% low frame rate is at least 60 fps and the developer console shows under 512 MiB for the game's own data

## REMOVED Requirements

### Requirement: Browser target
**Reason**: The game runs in the Roblox app, not in a browser.
**Migration**: None. The Rust browser build stays available under the `rust-prototype` tag.

### Requirement: Native target
**Reason**: Roblox provides the desktop apps.
**Migration**: None.

### Requirement: Static hosting
**Reason**: Roblox delivers the game.
**Migration**: None.

### Requirement: Server address
**Reason**: Roblox matchmaking places players on servers; there are no addresses to enter.
**Migration**: Join links become Roblox experience links (private server links in a later change).

### Requirement: Uncapped frame rate
**Reason**: The Roblox app controls the frame rate; players can set a cap in Roblox's own settings.
**Migration**: None.

### Requirement: Automatic resolution scaling
**Reason**: Roblox adjusts graphics quality automatically.
**Migration**: None.
