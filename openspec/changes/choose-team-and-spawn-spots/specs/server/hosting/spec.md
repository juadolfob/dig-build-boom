# server/hosting Delta

## MODIFIED Requirements

### Requirement: Game configuration
Server-side settings (map, spawn areas for maps without their own, fog colour override, developer user ids, god mode permission) SHALL live in one configuration module in the repository, so changing them needs only a rebuild and publish.

#### Scenario: Changing a setting
- **WHEN** the fog colour override is changed in the configuration module and the place is published
- **THEN** new servers use the new fog colour

#### Scenario: Spawn areas of an imported map
- **WHEN** the configured map's package has no spawn areas and the configuration has some for it
- **THEN** new servers use the configured areas
