# world/map-format Specification

## Purpose
Defines `.wsmap`, the WebSpades map file: what it stores, how it is versioned, and the content hash used to identify and cache maps.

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
