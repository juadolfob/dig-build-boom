# World and maps

Specs: `world/voxel-grid`, `world/map-format`, `world/map-import`, `world/block-damage`, `world/structural-collapse` (in [gameplay.md](gameplay.md)). Decisions: P2, P6, D1, D2, D7, D8, D9, F1, N6.

## Scale

- **Blocks are 0.5 m** (AoS uses 1 m blocks at the same real size, so AoS voxels become 2 × 2 × 2 of ours). Half-meter blocks make building and digging finer while maps keep AoS's dimensions.
- **Every gameplay value is in meters** (speeds, ranges, radii), never in blocks, so block size could change without retuning (`world/voxel-grid` Block size).
- **1 stud = 0.5 m = one block.** Roblox's defaults then match AoS: a player is 5.4 studs (2.7 m) tall and walks at 16 studs/s (8 m/s) (decision P2).
- **Two coordinate systems:** the simulation uses meters with +Z up, right-handed, as AoS does (flipped from AoS's downward Z). Roblox uses studs with +Y up. `src/common/Units` converts: Roblox (X, Y, Z) = 2 × (x, z, −y), a proper rotation, so triangle winding survives.

## What a block holds

`src/shared/Block` packs a block into one number: the kind in the top byte (air, solid with colour, solid without a stored colour, and a legacy water kind no tool produces any more) and the RGB colour in the low 24 bits. The same encoding is used in memory, in map packages and on the network, so nothing is converted between them.

## How the world is stored

`src/shared/World` (decision P6, `support-large-maps`):

- **Cells and chunks.** Storage works on 1 m cells (8 blocks) grouped in 16 m chunks (16 × 16 × 16 cells). A cell is whole (one value for its 8 blocks), or split into 8 block values kept in a shared pool, only where someone built or dug at 0.5 m.
- **Each chunk is one of four kinds**, chosen by what it contains:
  - **uniform**: one value for the whole chunk (open sky, deep rock), no per-cell memory;
  - **layered**: every horizontal 1 m layer is uniform (flat ground, the floor); 16 values, shared by all chunks with the same layers;
  - **dense**: 2 bits per cell for the kind, the chunk's most common colour, and only the colours that differ from it (5 bytes each), plus its split cells;
  - **unloaded**: not streamed in yet (players only); reads as air.
- **Why:** the first version stored 4 bytes per 1 m cell. Mesa took 84 MB per player, a 2 km map would have taken over 1 GB, and every player held the whole map. Storage now follows detail, not volume: Mesa takes 2.9 MB, and an empty 2 km world under 1 MiB. On the 2 km test map a player holds about 2.5 MB (the regions around them).
- **Edits** (`setBlock`, `removeBlock`, `setCell`) split or merge cells and turn chunks dense as needed. Listeners hear every change: the server's collapse search and change log, the client's renderer and distant terrain.
- **Edges:** reads below the world or past its sides return solid, above it air, so nothing leaves the world.

### The floor is the sea

The bottom 1 m (block layers 0–1) is indestructible and is **the sea**, as AoS's bottom layer is (decisions D7, D8, `aos-water`):
- you stand on it, and where nothing covers it, it is drawn flat in the water colour;
- feet within 0.5 m of its top wade with water friction (see [gameplay.md](gameplay.md));
- removing any block leaves air: no flooding, no swimming, no water blocks.

**Why:** an earlier version had real deep water (swim, float, dive, 3 m under every imported map). It made the game more complex than AoS, and on Mesa the hidden water produced 241 000 faces nobody could see, more than half of what the view needed. Going back to AoS water fixed both.

## Map files and tools

| Format | Where | What |
|---|---|---|
| `.vxl` | AoS maps | 512 × 512 × 64 voxels, run-length columns, BGRA colours |
| `.wsmap` | `crates/tools` | WebSpades exchange format from the Rust prototype: header, every block, content hash |
| Map package v2 | `maps/<name>/` | What the Roblox game loads: JSON header, an overview image, 64 m regions as Base64(zstd) text |

The Rust tools (`crates/tools`, `cargo run --release -p webspades-tools -- <command>`):
- **`export-roblox <map.vxl|map.wsmap> <out_dir>`** imports and writes a package. Import (`vxl.rs`):
  - each AoS voxel becomes 2 × 2 × 2 blocks;
  - AoS's water layer (z = 63) becomes the floor, and source z = 62 lands on block layers 2–3, so maps are 128 blocks (64 m) tall;
  - voxels stored without a colour (hidden inside the terrain) get a dirt colour that darkens with depth, with a little deterministic noise;
  - name, author and description come from a piqueserver `.txt` next to the map, read as plain assignments and never run as Python.
- **`testbed <out_dir>`** generates the CC0 test map: walls, a lake dug to the sea with a sand shore, a quay 4 m above the water, a tower and stairs. It's the only map in git, with a summary fixture the tests check against.
- **`bigmap <out_dir>`** generates the CC0 2 km map (2048 m × 2048 m × 64 m): rolling hills, lakes where the ground reaches the sea, rock on slopes and snow on tops, a road grid every 256 m with bridges and pillars over the sea, a hollow tower at every crossing, and spawn pads in the west and east. It's written straight into package chunks per 1 m column because building it block by block would be far too slow (about a second instead).

### Package layout

`crates/tools/src/roblox.rs` and `src/shared/MapPackage` share one encoding:
- **Header** (`header.txt`): format and version 2, size in blocks, metadata (name, author, description, fog colour, spawn areas), the region list and the overview.
- **Regions** (`r_<x>_<y>_<part>.txt`): 64 m × 64 m over the full height, 4 × 4 chunk columns. Chunks are written in the same encoding the world uses in memory (uniform / layered / dense), so loading a dense chunk is two buffer copies. They are compressed with zstd level 19 (slow to write, fast to read) and Base64'd, in parts of at most 200 000 characters so they fit ordinary string values.
- **Overview** (`overview_<part>.txt`): the top colour and height of each 1, 2, 4 or 8 m pixel (whichever keeps it at most 512 × 512). It's published to players for the minimap (`add-minimap-and-scoreboard`, planned).

Rojo turns each package folder into string values under `ServerStorage.Maps`. `GameConfig.map` picks one (falling back to `testbed`).

### Loading and publishing

`src/common/MapLoader`:
- **The server** loads the whole package once (decompressing with Roblox's `EncodingService`) and keeps it. It publishes only the header (without its region list) and the overview to `ReplicatedStorage.Map`.
- **Players** create an empty world from the header and stream regions from the server as they move (see [networking.md](networking.md)).
- **Why:** replicating the whole package made every player download and hold the whole map. Streaming keeps memory per player bounded on 2 km maps, and every region arrives with the edits made so far, so late joiners need no change log (decision N6).

### Licensing

Only the generated maps are free to ship. Imported AoS maps stay out of git (`maps/*` except `testbed`, and `map-sources/`). Mesa is used for testing at the project owner's decision. Before publishing, every bundled map must be one we have the rights to (decision F1).
