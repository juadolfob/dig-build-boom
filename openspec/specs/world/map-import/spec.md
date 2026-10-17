# world/map-import Specification

## Purpose
Lets WebSpades reuse the existing library of Ace of Spades `.vxl` maps by converting them into WebSpades `.wsmap` files at twice the block resolution, keeping each map's real-world size and turning its water layer into real, deeper water.

## Requirements

### Requirement: Supported source format
The importer SHALL read Ace of Spades `.vxl` maps of 512 × 512 × 64 voxels and SHALL reject any other size or a corrupt file with a clear error.

#### Scenario: Valid classic map
- **WHEN** a valid 512 × 512 × 64 `.vxl` file is imported
- **THEN** a `.wsmap` file is produced

#### Scenario: Truncated file
- **WHEN** a `.vxl` file ends in the middle of a column
- **THEN** the import fails with an error saying which column is incomplete, and no output file is written

### Requirement: 2×2×2 upscaling
Each source voxel SHALL become a 2 × 2 × 2 group of WebSpades blocks with the same contents and colour, so the map covers the same meters as in AoS.

#### Scenario: One source voxel becomes eight blocks
- **WHEN** source voxel (10, 20, z) is solid with colour C and is not in the water layer
- **THEN** all eight blocks with x in {20, 21}, y in {40, 41} and the matching two Z layers are solid with colour C

### Requirement: Vertical layout of imported maps
The importer SHALL flip AoS's downward Z axis to upward Z and stack, from the bottom up: the 1 m indestructible floor, added water to reach the chosen water depth (default 3.0 m), then the upscaled source map. World height SHALL be rounded up to the next multiple of 32 blocks, with air on top.

#### Scenario: Default layout
- **WHEN** a map is imported with the default water depth of 3.0 m
- **THEN** layers 0–1 are floor, layers 2–7 are water (3.0 m), source layer z = 62 becomes layers 8–9, source layer z = 0 becomes layers 132–133, and the world is 160 blocks tall

#### Scenario: Custom water depth
- **WHEN** a map is imported with water depth 1.0 m
- **THEN** exactly 2 block layers of water lie between the floor and the lowest land layer

### Requirement: AoS water layer becomes water
The bottom source layer (z = 63), which AoS uses as the water surface, SHALL become water blocks forming the top of the added water. The world's water level SHALL be set to its highest water layer.

#### Scenario: Sea surface is preserved
- **WHEN** a map is imported with the default water depth
- **THEN** layers 6–7 (from source z = 63) are water and the world's water level is 7

### Requirement: Colour for hidden voxels
Solid source voxels that the `.vxl` stores without a colour (hidden interior voxels) SHALL receive a dirt colour chosen by depth, with slight per-block noise, in the style of AoS's dirt gradient.

#### Scenario: Buried voxel gets dirt colour
- **WHEN** a hidden solid voxel is imported
- **THEN** its blocks are solid with a dirt colour, and blocks at different depths can differ in colour

### Requirement: Metadata from piqueserver map files
When a piqueserver map `.txt` file sits next to the `.vxl`, the importer SHALL copy the plain `name`, `author` and `description` assignments into the map metadata and SHALL ignore anything else in it, never running it as code.

#### Scenario: Name and author imported
- **WHEN** `hallway.txt` contains `name = 'Hallway'` and `author = 'Someone'`
- **THEN** the produced map's metadata has name "Hallway" and author "Someone"

#### Scenario: Script content ignored
- **WHEN** the `.txt` file defines Python functions
- **THEN** the import succeeds, the functions are ignored, and the importer reports that they were skipped

### Requirement: Deterministic output
Importing the same files with the same options twice SHALL produce byte-identical `.wsmap` files.

#### Scenario: Repeat import
- **WHEN** the same `.vxl` is imported twice with the same options
- **THEN** both output files are byte-identical and have the same content hash
