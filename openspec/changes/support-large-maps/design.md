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
- A uniform chunk answers from `chunkValue` alone.

Edits: writing to a uniform chunk turns it dense. A colour different from `default` inserts an entry (a shift with `buffer.copy`). A 0.5 m edit splits the cell as before, and a split cell merges back when its 8 blocks agree.

Measured: unpacking 2-bit kinds by hand (`readu8`, shift, mask) costs 5 ns in Lune, 4× faster than `buffer.readbits`.

**Memory estimates** (checked by task 1.5):
- Mesa: about 2 000 dense chunks × about 4.5 KB ≈ 10 MB (was 84 MB).
- A colourful 2 km map: about 30 000 dense chunks ≈ 100 MB on the server.
- A player within 264 m holds at most 81 regions, about 10 MB.

**Alternatives considered**
- *Dense u32 or u16 per cell inside each chunk (16 KB or 8 KB):* still 250–500 MB for 2 km, because most of a surface chunk is air or dirt.
- *A palette with bit-packed indices:* about 7 KB per noisy surface chunk; noise colours make palettes large.
- *Column spans like `.vxl`:* about as compact, but random access scans spans and edits rebuild columns. It also doesn't line up with chunked meshing.
- *A rank/select index instead of stored cell indices:* saves 2 bytes per coloured cell but makes colour lookups and edits complicated.

### 2. Package version 2 uses the in-memory encoding

A region payload (before zstd) lists the region's chunks: z slowest, then y, then x, 4 × 4 chunk columns over the full height. Each chunk is:
- `u8 tag` (0 uniform, 1 dense);
- uniform: `u32 value`;
- dense: `u32 default`, `u8[1024] kinds`, `u16 n` + n × (u16 cell, r, g, b), `u16 s` + s × (u16 cell, 8 × u32).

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
  - Each region keeps a cached encoded snapshot that is current: a world listener bumps the region's version on any edit, and the snapshot is rebuilt and compressed (zstd) on the next request.
- **Requests:**
  - a player asks with `CL_REGION_REQUEST (rx, ry)`;
  - the server answers `SV_REGION (rx, ry, tick, compressed payload)`;
  - at most 8 requests per player per second, and at most 4 outstanding (enforced on both sides).
- **Ordering:**
  - `SV_BLOCKS` (and collapses) now carry the tick.
  - A player applies changes for loaded regions and ignores them for unloaded ones.
  - For a region that is loading, it queues them and applies the ones newer than the snapshot's tick once the snapshot arrives. Reliable remote events arrive in order, so the result equals the server's world.
- **Radii:**
  - load within 200 m, the 136 m view plus a 64 m region;
  - unload beyond 264 m, so moving back and forth near the edge doesn't reload regions.
  - Requests go nearest first. While dead, regions around the team's spawn areas are requested too.
- **Readiness:**
  - `CL_WORLD_READY` is sent once the header and overview are loaded.
  - After spawning, the client neither simulates nor sends inputs until every region within 32 m of the player is loaded. The server only moves a player when inputs arrive, so they simply stand at the spawn point meanwhile.
- **On the client:** unloaded chunks read as air. The renderer only builds chunks whose region and neighbouring regions are loaded, and when a region loads it marks its chunks and the border chunks next to it for rebuilding.

**Why the server sends regions instead of replicating the package:** join time and player memory no longer grow with map size. Edits need no separate change log, and a 2 km package (several MB) never has to replicate. The cost is a few KB of server upload per region crossed: running at 10.4 m/s crosses a 64 m region about every 6 s.

### 4. Remote positions scale with the map

Snapshots keep u16 positions with scale = 65 535 / (largest map dimension in metres):
- 64 per metre for maps up to 1024 m (as today);
- 32 per metre (3.2 cm) at 2048 m.

Snapshots are only used for drawing other players. Hits are decided on the server's exact positions.

### 5. Server and map tools

- The server keeps the compressed region buffers from the package for its cache. Loading Mesa (65 regions) or a 2 km map (1 024 regions) at server start is one zstd decompress and a few buffer copies per region.
- New Rust command `bigmap <out-dir>`: generates a 2 km map with hills, a lake, roads and a few bridges and towers (bridges also serve falling-block tests). It writes uniform chunks directly, so generation stays fast.

## Risks / Trade-offs

- **Colourful 2 km maps use about 100 MB on the server.** That's acceptable for Roblox servers. Maps beyond 2 km would need server-side streaming: out of scope.
- **Region bandwidth at join:** about 30 regions × 10–20 KB. Nearby regions arrive first and movement starts once the 32 m area is loaded. Measure in Studio (task 7.2).
- **Version 1 packages no longer load.** The testbed is regenerated in git; other maps must be exported again.
- **The overview is static** for areas a player hasn't loaded. The minimap change updates it approximately from block broadcasts.
