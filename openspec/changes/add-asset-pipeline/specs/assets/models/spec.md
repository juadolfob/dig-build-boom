# Spec Delta

## Purpose

Defines how voxel models (players, weapons, tools, props) are authored, described, packed for the game, and converted from AoS `.kv6`.

## ADDED Requirements

### Requirement: Source format
Voxel models SHALL be authored as MagicaVoxel `.vox` files, using the file's palette for colours. Each model SHALL be at most 256 voxels along every axis.

#### Scenario: Model edited in MagicaVoxel
- **WHEN** an artist saves a model from MagicaVoxel and runs the asset build
- **THEN** the game uses the updated model without any other conversion step

#### Scenario: Model too large
- **WHEN** a model is 300 voxels long
- **THEN** the asset build fails and names the model and axis

### Requirement: Model sidecar
Each model SHALL have a TOML sidecar with the same name giving its pivot point (in voxels) and its scale (meters per voxel).

#### Scenario: Missing sidecar
- **WHEN** a `.vox` file has no matching `.toml` sidecar
- **THEN** the asset build fails and names the model

### Requirement: Runtime packing
The asset build SHALL convert every model into a Luau module listing boxes (merged runs of same-coloured voxels, with sizes, offsets and colours, and which colours follow the team colour). The game SHALL build its models only from these modules. A built model SHALL show exactly the same voxels and colours as its source.

#### Scenario: Packed model matches source
- **WHEN** a model is converted and built in the game
- **THEN** every voxel position and colour matches the `.vox` source

#### Scenario: Few parts
- **WHEN** a solid 10 × 10 × 10 single-colour model is converted
- **THEN** it becomes a single box

### Requirement: KV6 converter
The tools SHALL convert an AoS `.kv6` model into a `.vox` file plus sidecar, keeping every voxel, its colour and the model's pivot.

#### Scenario: Converting a legacy model
- **WHEN** a valid `.kv6` file is converted
- **THEN** the `.vox` has the same voxels and colours, and the sidecar holds the `.kv6` pivot

#### Scenario: Invalid KV6
- **WHEN** a file without the `.kv6` header is converted
- **THEN** the conversion fails with an error saying it is not a KV6 model
