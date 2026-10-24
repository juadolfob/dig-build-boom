## MODIFIED Requirements

### Requirement: Roblox map package
For the Roblox game, each map SHALL ship inside the place as a map package produced by `webspades-tools`, from a `.wsmap` or `.vxl` file or by a generator. A package holds a header (package version 2, dimensions, water level, metadata), an overview image, and the world in 64 m × 64 m regions. Each region is stored in the game's 16 m chunk encoding, compressed with zstd and stored as Base64 text. Packages SHALL stay on the server; only the header and the overview are replicated to players. Loading a package SHALL produce exactly the same world as loading the source map.

#### Scenario: Same world
- **WHEN** a `.wsmap` is exported to a package and both are loaded
- **THEN** every block, the dimensions, the water level and the metadata are identical

#### Scenario: Package from a newer version
- **WHEN** a game that reads package version 2 finds a version 3 package
- **THEN** it refuses to load that map and reports both versions

#### Scenario: Old package
- **WHEN** a game that reads package version 2 finds a version 1 package
- **THEN** it refuses to load that map and says it must be exported again

## ADDED Requirements

### Requirement: Map overview
A package SHALL include an overview image of the map seen from above: for each pixel, the colour and height in metres of the highest block within the pixel's area. Pixels SHALL cover 1, 2, 4 or 8 m (the smallest that keeps the image at most 512 × 512 pixels).

#### Scenario: Classic map overview
- **WHEN** a 512 m × 512 m map is exported
- **THEN** its overview is 512 × 512 pixels, one per metre, each showing the colour of the top block in that column

#### Scenario: Big map overview
- **WHEN** a 2048 m × 2048 m map is exported
- **THEN** its overview is 512 × 512 pixels, each covering 4 m × 4 m and showing the highest block within it
