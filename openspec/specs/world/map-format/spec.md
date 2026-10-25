# world/map-format Specification

## Purpose
Defines `.wsmap`, the WebSpades map exchange file (what it stores, how it is versioned, its content hash), and the Roblox map package the game loads: regions in the game's chunk encoding plus an overview image.

## Requirements

### Requirement: File contents
A `.wsmap` file SHALL store the world dimensions, the water level, every block, and map metadata: name, author, description, fog colour, and optional per-team spawn areas.

#### Scenario: Round trip
- **WHEN** a world is saved to `.wsmap` and loaded again
- **THEN** every block, the dimensions, the water level and all metadata are identical

### Requirement: Format versioning
A `.wsmap` file SHALL begin with a fixed identifier and a format version. Loaders SHALL read every older format version and SHALL reject newer ones with an error naming both versions.

#### Scenario: Not a map file
- **WHEN** a file without the `.wsmap` identifier is loaded
- **THEN** loading fails with an error saying it is not a WebSpades map

#### Scenario: File from a newer version
- **WHEN** a loader that supports format version 1 opens a version 2 file
- **THEN** loading fails with an error saying the file is version 2 and the loader supports up to version 1

### Requirement: Content hash
Each map SHALL have a content hash computed from its dimensions, water level, blocks and metadata, independent of how the file is compressed. Two maps SHALL have the same hash only if their contents are identical.

#### Scenario: Recompression keeps the hash
- **WHEN** the same map is saved with two different compression settings
- **THEN** both files report the same content hash

#### Scenario: One block changes the hash
- **WHEN** a single block of a map is changed and the map is saved
- **THEN** its content hash differs from the original

### Requirement: Integrity check
Loading SHALL verify the content hash stored in the file and SHALL reject a file whose contents do not match it.

#### Scenario: Corrupted download
- **WHEN** a `.wsmap` file has a damaged chunk
- **THEN** loading fails with an integrity error instead of producing a damaged world

### Requirement: Roblox map package
For the Roblox game, each map SHALL ship inside the place as a map package produced by `webspades-tools`, from a `.wsmap` or `.vxl` file or by a generator. A package holds a header (package version 2, dimensions, water level, metadata), an overview image, and the world in 64 m × 64 m regions. Each region is stored in the game's 16 m chunk encoding, compressed with zstd and stored as Base64 text. Loading a package SHALL produce exactly the same world as loading the source map.

#### Scenario: Same world
- **WHEN** a `.wsmap` is exported to a package and both are loaded
- **THEN** every block, the dimensions, the water level and the metadata are identical

#### Scenario: Package from a newer version
- **WHEN** a game that reads package version 2 finds a version 3 package
- **THEN** it refuses to load that map and reports both versions

#### Scenario: Old package
- **WHEN** a game that reads package version 2 finds a version 1 package
- **THEN** it refuses to load that map and says it must be exported again

### Requirement: Package stays on the server
The package's regions SHALL stay on the server: only the header and the overview SHALL be replicated to players, who receive regions as they stream them (see `net/sync`).

#### Scenario: Joining a big map
- **WHEN** a player joins a match on the 2 km map
- **THEN** their client receives the header and the overview at once, and the world only region by region around them

### Requirement: Package size
Each stored region SHALL be at most 200 000 characters of text, so a package can be stored in ordinary string values and loaded a region at a time.

#### Scenario: Busy region
- **WHEN** a region is too detailed to fit in 200 000 characters
- **THEN** the exporter splits it into several parts that the loader joins back together

### Requirement: Map overview
A package SHALL include an overview image of the map seen from above: for each pixel, the colour and height in metres of the highest block within the pixel's area. Pixels SHALL cover 1, 2, 4 or 8 m (the smallest that keeps the image at most 512 × 512 pixels).

#### Scenario: Classic map overview
- **WHEN** a 512 m × 512 m map is exported
- **THEN** its overview is 512 × 512 pixels, one per metre, each showing the colour of the top block in that column

#### Scenario: Big map overview
- **WHEN** a 2048 m × 2048 m map is exported
- **THEN** its overview is 512 × 512 pixels, each covering 4 m × 4 m and showing the highest block within it
