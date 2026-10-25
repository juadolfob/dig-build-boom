# Design

## Context

- AoS 0.75 and BetterSpades: the bottom voxel layer (z = 63) is water. Players stand on it and "wade" (`z > 61`), which raises friction to 6; the bottom two layers can't be destroyed (see `docs/reference/betterspades-vs-webspades.md`).
- WebSpades so far: a water block kind, a water level, flooding when digging below it, swimming, floating and climbing out (`add-swimming-and-ledge-grab`), and an importer that put 3 m of water under every map.
- Measured on Mesa within the 110 m view: 155 000 quads, of which 46 000 were undersides of land resting on water and 44 000 were the floor's top under that water. None of them can be seen.

## Decisions

### 1. The floor is the sea

The indestructible floor (block layers 0–1, 1 m) already exists. It becomes the water: the mesher draws its top face, where nothing covers it, flat in the water colour (no corner shading, no sun shadow), and movement treats its top (1.0 m) as the water surface. No block kind changes: the floor stays solid.

**Why not keep a thin water layer:** water blocks above the floor would bring back the hidden faces (land on water, floor under water) and the flooding rule, for no gameplay.

### 2. Wading by height

`wading = feet ≤ water surface + 0.5 m`. While wading, horizontal friction is 6/s (water) instead of 4/s (ground) or 1/s (air), as in AoS. Everything else is normal movement, including jumping and fall damage.

### 3. Importer layout

Source z = 63 → layers 0–1 (floor), z = 62 → layers 2–3, …, z = 0 → layers 126–127; height 128 blocks (64 m). Columns that are only the water layer in AoS become bare floor, which is the sea.

### 4. Leftovers

- The package and world encodings keep the water kind (kind 1). Nothing produces it; a block of it would be drawn as transparent water and treated as air by movement.
- The swimming flag in player snapshots (bit 64) is retired.

## Risks / Trade-offs

- **Digging down on land reaches the sea at 1 m.** AoS shows water at the bottom of every hole too, so this is faithful.
- **Lakes on generated maps are at floor level,** so the 2 km map was lowered by 11 m to keep its lakes; terrain now tops out around 25 m.
