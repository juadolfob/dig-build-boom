# world/map-import Specification

## Purpose
Lets WebSpades reuse the existing library of Ace of Spades `.vxl` maps by converting them into WebSpades `.wsmap` files at twice the block resolution, keeping each map's real-world size; AoS's water layer becomes the indestructible floor, shown as the sea.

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
The importer SHALL flip AoS's downward Z axis to upward Z and stack, from the bottom up: the 1 m indestructible floor, made from the AoS water layer (source z = 63), then the upscaled rest of the source map. World height SHALL be rounded up to the next multiple of 32 blocks, with air on top.

#### Scenario: Default layout
- **WHEN** a map is imported
- **THEN** layers 0–1 are the floor, source layer z = 62 becomes layers 2–3, source layer z = 0 becomes layers 126–127, and the world is 128 blocks tall

#### Scenario: Custom water depth
- **WHEN** someone wants deeper water under an imported map
- **THEN** there is no such option: the sea is always the floor

### Requirement: AoS water layer becomes water
The bottom source layer (z = 63), which AoS uses as the water surface, SHALL become the indestructible floor, which the game shows as the sea (see `world/voxel-grid`). Imported worlds SHALL have no water level.

#### Scenario: Sea surface is preserved
- **WHEN** a source column holds nothing but the water layer
- **THEN** the imported column is the bare floor, shown as sea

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
