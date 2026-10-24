# Proposal

## Why

Maps are limited to about 512 m × 512 m. Every player stores the whole world as 4 bytes per 1 m cell, so Mesa takes 84 MB, and a 2 km map would need over 1 GB. The whole map package is also replicated to every player when they join. Player positions on the network only reach 1024 m. Bigger maps need storage that follows the detail rather than the size, and players should only hold the part of the map around them.

## What Changes

- **Maps up to 2048 m × 2048 m × 128 m** (4096 × 4096 × 256 blocks), 16× the area of an Ace of Spades map.
- **Sparse world storage.** The world is split into 16 m chunks. A chunk that is all air, all water or all dirt costs no per-cell memory. Other chunks store 2 bits per 1 m cell plus a sorted list of colours, where cells that match the chunk's most common colour need no entry. Half-meter detail stays as it is. Mesa drops from 84 MB to about 10 MB.
- **Region streaming.**
  - Players load the 64 m regions within 200 m of them, nearest first, and drop regions beyond 264 m.
  - The server sends each region as it is now (edits included), compressed, and caches the encoded region until it changes. Late joiners no longer need a separate log of block changes.
  - Players only start moving once the regions around them have loaded.
  - While waiting to respawn, the client loads the area around its team's spawn in advance.
- **BREAKING: map package version 2.**
  - Regions are stored in the same chunk encoding the game uses in memory, so loading copies buffers instead of decoding cells one by one.
  - Packages gain an overview image (top colour and height, at most 512 × 512 pixels) for the minimap.
  - Packages stay on the server; only the header and the overview are replicated to players.
- **Player position precision** scales with the map: 3.2 cm on a 2 km map, 1.6 cm up to 1024 m.
- **Test map:** a generated 2 km map for performance and streaming tests.

## Capabilities

### New Capabilities
_None._

### Modified Capabilities
- `world/voxel-grid`: maximum dimensions; the memory budget becomes proportional to detail and per-player memory is bounded.
- `world/map-format`: package version 2 (chunk-encoded regions and the overview image); packages stay on the server.
- `net/sync`: maps are delivered as regions streamed around each player instead of with the place; remote positions scale with the map size.

## Impact

- **Shared code:** `World` is rewritten (same interface, plus chunk and region loading and unloading). `MapPackage` gets version 2 encode and decode. The mesher learns to skip uniform chunks. `Protocol` gains region request and region messages, and block messages carry the tick. `Match` serves regions. `Session` streams them.
- **Client:** the renderer only builds chunks whose regions are loaded. Startup no longer decodes the whole map.
- **Server:** loads the package at start and replicates only the header and the overview.
- **Rust tools:** the exporter writes version 2 with the overview. The new `bigmap` command generates the 2 km test map. All packages must be exported again; Mesa is local only, and the testbed is regenerated.
- The minimap (`add-minimap-and-scoreboard`) and falling blocks (`add-falling-blocks`) build on the new storage.
