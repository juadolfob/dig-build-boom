## ADDED Requirements

### Requirement: Roblox map package
For the Roblox game, each map SHALL ship inside the place as a map package produced by `webspades-tools export-roblox` from a `.wsmap` or `.vxl` file. A package holds a header (package version, dimensions, water level, metadata) and the world in 64 m × 64 m regions, each compressed with zstd and stored as Base64 text. Loading a package SHALL produce exactly the same world as loading the source map.

#### Scenario: Same world
- **WHEN** a `.wsmap` is exported to a package and both are loaded
- **THEN** every block, the dimensions, the water level and the metadata are identical

#### Scenario: Package from a newer version
- **WHEN** a game that reads package version 1 finds a version 2 package
- **THEN** it refuses to load that map and reports both versions

### Requirement: Package size
Each stored region SHALL be at most 200 000 characters of text, so a package can be stored in ordinary string values and loaded a region at a time.

#### Scenario: Busy region
- **WHEN** a region is too detailed to fit in 200 000 characters
- **THEN** the exporter splits it into several parts that the loader joins back together
