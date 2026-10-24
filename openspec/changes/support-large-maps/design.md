# Design

## Context

- **Storage today:** `Shared.World` keeps one u32 per 1 m cell in a single buffer, plus a pool of split cells for 0.5 m detail. Mesa (512 × 512 × 80 m) is 84 MB on the server and on every player.
- **Packages today:** regions are dense u32 cell arrays (zstd, Base64). The client replicates the whole package and decodes every region at join.
- **Limits:**
  - player snapshots quantise positions to u16 × 1/64 m, so 1024 m at most;
  - chunk and region keys allow up to 16 km;
  - Roblox coordinates are precise to well under 1 mm at 4096 studs (2048 m).

What dominates a map is a thin, colourful surface: air above, buried dirt below, and coloured blocks only where something is exposed. AoS's `.vxl` format and BetterSpades' libvxl store exactly that, with a solidity bitmap plus colours for surface voxels only.

## Goals / Non-Goals

**Goals**
- Maps up to 2048 × 2048 × 128 m with memory proportional to detail.
- A player's memory bounded by the area around them, whatever the map size.
- Join time independent of map size.
- Map edits stay correct for players who load a region later.
- No per-cell Luau loops when loading or sending regions.

**Non-Goals**
- Streaming the world on the server: the server holds the whole map.
- Level of detail for distant terrain. View distance is limited by the editable-mesh budget, which doesn't depend on map size (see `docs/improvements/roblox.md`).
- Maps taller than 128 m.

## Decisions

### 1. Sparse chunked storage

The world is split into 16 m chunks of 16 × 16 × 16 cells (1 m each). These are the same chunks the mesher and the Rust tools use. A `chunkValue` buffer holds one u32 per chunk:
- a **uniform value**: air, water, dirt, or a solid colour;
- or **LAYERED**, pointing at a shared, read-only pattern of 16 layer values: every horizontal 1 m layer of the chunk is uniform. The floor chunks of every map (dirt under air) and flat ground are layered, so an empty 2 km world costs 16 384 layered chunk values and one 64-byte pattern;
- or **DENSE**, pointing at a chunk object;
- or **UNLOADED**, on players only.

A dense chunk is:

| Field | Size | Purpose |
|---|---|---|
| `kinds` | 1 KB (2 bits × 4096 cells) | 0 air, 1 water, 2 dirt (solid, colour from depth), 3 solid |
| `colours` | 5 B per entry: u16 cell index + r, g, b, sorted | colours of solid cells that differ from `default` |
| `default` | u32 | the chunk's most common solid colour |
| `splits` | `{[cell]: slot}`, only if needed | cells with 0.5 m detail (kind 3), pointing into the shared split pool (8 × u32) |

Lookups:
- `isSolid`, `isWater` and the kind of a block need one u32 read from `chunkValue`, then one byte read with a shift. A colour is only needed by the mesher and colour picking; it costs a binary search (about 9 steps for 400 entries).
- A uniform chunk answers from `chunkValue` alone, a layered one with one more read from its pattern.
- The mesher asks for kinds without colours (`cellKind`, `blockKind`) for faces and corner shading, so it only looks up the colour of the cell it is drawing. It returns nothing for uniform air chunks and for uniform chunks whose neighbouring chunks hide every face, and only looks at the outer cells of other uniform chunks.

Edits: writing to a uniform or layered chunk turns it dense. A colour different from `default` inserts an entry (a shift with `buffer.copy`). A 0.5 m edit splits the cell as before, and a split cell merges back when its 8 blocks agree.

Measured: unpacking 2-bit kinds by hand (`readu8`, shift, mask) costs 5 ns in Lune, 4× faster than `buffer.readbits`.

**Memory** (estimated first, then measured in Lune by task 1.5 with `tests/bench/mesh.luau` and `tests/streaming.spec.luau`):

| | Estimate | Measured |
|---|---|---|
| Mesa (512 m) on the server | ≈ 10 MB (was 84 MB) | 2.9 MB, 1 615 dense chunks, loaded in 0.02 s |
| Generated 2 km map on the server | ≈ 100 MB | 30.5 MB, 17 990 dense chunks, loaded in 0.19 s |
| A player's share of the 2 km map (76 regions within 264 m) | ≈ 10 MB | 2.5 MiB |
| Empty 2 km world | — | under 1 MiB (16 384 layered chunk values) |

Meshing (Lune, chunks around the map centre): 1.0 ms per chunk on Mesa and the testbed, 0.3 ms on the 2 km map, with identical quads to the version without fast paths.

**Alternatives considered**
- *Dense u32 or u16 per cell inside each chunk (16 KB or 8 KB):* still 250–500 MB for 2 km, because most of a surface chunk is air or dirt.
- *A palette with bit-packed indices:* about 7 KB per noisy surface chunk; noise colours make palettes large.
- *Column spans like `.vxl`:* about as compact, but random access scans spans and edits rebuild columns. It also doesn't line up with chunked meshing.
- *A rank/select index instead of stored cell indices:* saves 2 bytes per coloured cell but makes colour lookups and edits complicated.

### 2. Package version 2 uses the in-memory encoding

A region payload (before zstd) lists the region's chunks: z slowest, then y, then x, 4 × 4 chunk columns over the full height. Each chunk is:
- `u8 tag` (0 uniform, 1 dense, 2 layered);
- uniform: `u32 value`;
- layered: 16 × `u32` layer values, bottom first;
- dense: `u32 default` (`0xFFFFFFFF` for none), `u8[1024] kinds`, `u16 n` + n × (u16 cell, r, g, b), `u16 s` + s × (u16 cell, 8 × u32).

Loading a dense chunk is two `buffer.copy` calls plus allocating its slots in the split pool; nothing loops over cells. The same payload is what the server sends to players (decision 3), so there is one encoder and one decoder.

The exporter (Rust) maps its 32-block chunks one to one: uniform chunks stay uniform, and dense ones are converted cell by cell. It picks `default` as the most frequent solid colour in the chunk, which removes most entries on single-colour builds and generated maps.

The **overview** is a separate payload:
- `u16 width`, `u16 height`, `u8 metres per pixel`;
- per pixel: r, g, b and the top height in metres (255 = no block).

Metres per pixel is the smallest power of two that keeps the image at 512 pixels or less: 1 for maps up to 512 m, 4 for 2 km. Each pixel shows the highest top block within its area, which keeps buildings visible.

### 3. Players stream regions from the server

- **Packages stay in `ServerStorage`.**
  - The server decodes the whole map at start (decompressing each region once).
  - It copies only `header` and `overview` to `ReplicatedStorage.Map`.
  - Each region keeps a cached encoded snapshot that is current: a world listener bumps the region's version on any edit, and the snapshot is rebuilt and compressed (zstd) on the next request. The cache starts empty, so a region is encoded the first time someone asks for it.
- **Requests:**
  - a player asks with `CL_REGION_REQUEST (rx, ry)`;
  - the server answers `SV_REGION (rx, ry, tick, compressed payload)`;
  - at most 8 requests per player per second, and at most 4 outstanding (enforced on both sides). The server serves requests at the end of a tick, after that tick's block changes went out, and treats a fifth waiting request or a region outside the map as a malformed message.
- **Ordering:**
  - `SV_BLOCKS` (and collapses) now carry the tick.
  - A player applies changes for loaded regions and ignores them for unloaded ones.
  - For a region that is loading, it queues them and applies the ones newer than the snapshot's tick once the snapshot arrives. For a loaded region it ignores changes no newer than its snapshot. Reliable remote events arrive in order, so the result equals the server's world, and it stays equal even if a change were delivered out of order.
- **Radii:**
  - load within 200 m, the 136 m view plus a 64 m region;
  - unload beyond 264 m, so moving back and forth near the edge doesn't reload regions.
  - Requests go nearest first. Until the first spawn, and while dead, regions around the team's spawn areas are requested too; while dead, the regions around the player's body stay loaded for the camera.
- **Readiness:**
  - `CL_WORLD_READY` is sent once the header and overview are loaded.
  - The client neither simulates nor sends inputs while a region within 32 m of the player is missing: after spawning, and if the player ever outruns the streaming. The server only moves a player when inputs arrive, so they simply stand still meanwhile, and the HUD says the area is loading.
- **On the client:** unloaded chunks read as air. The renderer only builds chunks whose region and neighbouring regions are loaded, and when a region loads it marks its chunks and the border chunks next to it for rebuilding.

**Why the server sends regions instead of replicating the package:** join time and player memory no longer grow with map size. Edits need no separate change log, and a 2 km package (several MB) never has to replicate. The cost is a few KB of server upload per region crossed: running at 10.4 m/s crosses a 64 m region about every 6 s.

### 4. Remote positions scale with the map

Snapshots keep u16 positions, with a power-of-two scale that fits the largest map dimension into 65 536 steps:
- 64 per metre for maps up to 1024 m (as today);
- 32 per metre (3.2 cm) up to 2048 m.

Each `SV_PLAYERS` message carries its scale (one byte), so decoding needs no map knowledge. Snapshots are only used for drawing other players. Hits are decided on the server's exact positions.

### 5. Server and map tools

- Loading Mesa (64 regions) or a 2 km map (1 024 regions) at server start is one zstd decompress and a few buffer copies per region.
- The exporter and the generator share one chunk encoder that works on 16 m chunks of 1 m cells. It finds uniform and layered chunks, picks each dense chunk's default colour, and compresses regions on every CPU core.
- New Rust command `bigmap <out-dir>`: generates the 2 km map. It has hills from 6 m to 36 m, lakes below the 12 m water level, rock and snow, a road grid every 256 m with bridges over water, and a hollow tower at each crossing (bridges and towers also serve falling-block tests). Each 1 m column is described as a few vertical segments and written straight into chunks, so the whole package takes under a second.
- Package sizes: the testbed is 23 KB of text, Mesa 849 KB (including a 110 KB overview), and the 2 km map 4.9 MB in 1 026 files (including a 169 KB overview).

## Risks / Trade-offs

- **Colourful 2 km maps use about 100 MB on the server.** That's acceptable for Roblox servers. Maps beyond 2 km would need server-side streaming: out of scope.
- **Region bandwidth at join:** about 30 regions × 10–20 KB. Nearby regions arrive first and movement starts once the 32 m area is loaded. Measure in Studio (task 7.2).
- **Version 1 packages no longer load.** The testbed is regenerated in git; other maps must be exported again.
- **The overview is static** for areas a player hasn't loaded. The minimap change updates it approximately from block broadcasts.
