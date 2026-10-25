## MODIFIED Requirements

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
