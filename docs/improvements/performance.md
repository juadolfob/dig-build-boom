# Performance, memory and size

The measured numbers come from task 4.7 (release build, desktop PC). See the Measurements section in `openspec/changes/define-core-foundation/design.md`.

## Maps and world
- **Map file size.** Hallway C.3 is 13.8 MB. Two options:
  - a higher zstd level (see [when-dependencies-update.md](when-dependencies-update.md));
  - a per-chunk colour palette, since most chunks use few distinct colours. That needs a new format version, but the content hash stays the same because it's computed over the uncompressed chunk data.

  Files: `crates/sim/src/map.rs`.
- **`World::new` sets the floor one block at a time** (2 million calls for a 1024 × 1024 map). Build the floor chunks directly instead. Files: `crates/sim/src/world.rs`.
- **Inserting a block colour into a dense chunk is O(n)**, because colours are kept in a sorted `Vec`. That's fine when blocks are filled in order (importing, decoding), but slow for random edits in very colourful chunks. Switch to a small hash map or a palette if profiling shows it matters.
- **The importer converts all 5,120 chunks block by block** (about 1–2 s per map). It could skip chunks that are entirely above the map's highest voxel or below its lowest air. Files: `crates/tools/src/vxl.rs`.
- **Loading a map checks the content hash by re-encoding every chunk.** That's correct, but it doubles the loading work. The hash could be computed while decoding instead.

## Server
- **Changed chunks are re-encoded for every client that joins.** Cache the encoded chunks and invalidate one when it's edited. Files: `crates/server/src/game.rs` (`stream_chunks`).
- **Each chunk is sent as its own message.** Bundling several small chunks per message would cut per-message overhead while the map loads.
- **Player updates send every player's full state every 2 ticks.** Send only what changed since the last update the client confirmed, and on big servers only nearby players.

## Client
- **Every received chunk marks 7 chunks for re-meshing** (itself and its 6 neighbours), so loading a map re-meshes a lot. Either re-mesh the neighbours once loading ends, or only when the shared border actually changed.
- **Gathering a chunk's blocks for meshing looks up each block individually** (about 39,000 lookups per chunk, in `Neighbourhood::gather`). Copy the chunk data in bulk instead.
- **Drawing has no culling and no simplification of distant terrain yet.** Chunks outside the camera's view and hidden chunks are still drawn, and there's no lower-detail version of terrain within the 128 m view distance.
- **No ambient occlusion yet** (the darkening in corners and crevices; BetterSpades has it as an option). Add it per vertex in the mesher. Merging faces would then also have to compare the shading values.
- **Vertex positions are stored as `u8`.** That's fine for 32-block chunks, but breaks if chunks ever grow past 255 blocks.
