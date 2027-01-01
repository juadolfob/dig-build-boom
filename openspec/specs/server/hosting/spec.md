# server/hosting Specification

## Purpose
Defines where matches run on Roblox, which map a server loads, and where server-side settings live.

## Requirements

### Requirement: Roblox servers
Matches SHALL run on Roblox-hosted servers. When existing servers are full, Roblox starts new ones; the game SHALL NOT need any server of its own.

#### Scenario: More players than fit
- **WHEN** 40 players join an experience whose server size is 32
- **THEN** they are spread over at least two servers and all of them can play

### Requirement: Map choice
Each server SHALL load one map from the packages bundled in the place when it starts: the map named in the game configuration, or the bundled test map if that name is missing.

#### Scenario: Configured map
- **WHEN** the configuration names the map "pinpoint" and that package is bundled
- **THEN** new servers load pinpoint

#### Scenario: Missing map
- **WHEN** the configured map is not bundled
- **THEN** the server loads the test map and logs a warning naming the missing map

### Requirement: Game configuration
Server-side settings (map, spawn areas for maps without their own, fog colour override, developer user ids, god mode permission) SHALL live in one configuration module in the repository, so changing them needs only a rebuild and publish.

#### Scenario: Changing a setting
- **WHEN** the fog colour override is changed in the configuration module and the place is published
- **THEN** new servers use the new fog colour

#### Scenario: Spawn areas of an imported map
- **WHEN** the configured map's package has no spawn areas and the configuration has some for it
- **THEN** new servers use the configured areas
