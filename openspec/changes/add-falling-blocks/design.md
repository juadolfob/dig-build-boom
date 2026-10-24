# Design

## Context

- **Removals** happen in `Match`: `damageBlock` when health reaches 0, grenade craters, and spade carving. All go through `World.removeBlock` (with the water rule) and the world's change listener.
- **The world** (after `support-large-maps`) is stored in sparse 16 m chunks of 1 m cells. Cells are uniform or split into 0.5 m blocks, and chunks are uniform or dense.
- **AoS servers** (pyspades `check_node`) flood-fill from the neighbours of a removed block until they reach the map's bottom layer, and destroy whatever never reached it. That's correct but costs as much as the structure is big, every time a block is removed.

## Goals / Non-Goals

**Goals**
- Exactly the AoS rule: a group is supported if face-connected solid blocks reach the indestructible floor (block layers 0–1). Water and air don't support.
- The common case is cheap: a block removed from terrain or a well-anchored wall.
- Server time per tick stays bounded no matter what players do.
- Correct with 0.5 m detail: a structure held by a single 0.5 m block stays up.

**Non-Goals**
- Rigid-body physics on the server; the fall is visual on clients. The event carries the whole group, so real physics can come later.
- Damage from falling blocks.
- Support through diagonal contacts. AoS uses faces only.

## Decisions

### 1. Nodes: whole cells and half-meter blocks

The search works on nodes:
- a **whole cell**: a 1 m cell that is uniformly solid (one node for 8 blocks);
- a **sub-block**: one solid 0.5 m block of a split cell.

A node's key is its minimum block's index. Keys never collide: a whole cell has even coordinates, and a cell is either whole or split, never both. For each direction, a node's neighbours are the nodes holding the blocks just across that face:
- a whole cell facing a split cell gets up to 4 sub-blocks;
- a sub-block facing a whole cell gets that one cell.

Classic and 1 m-built maps then cost an eighth of a block-level search.

### 2. Downward-first search with a bucket queue

From each seed (a solid neighbour of a removed block), the search pops the lowest node first. Heights are small integers (0–255 blocks), so the queue is an array of stacks, one per height: O(1) push and pop. It ends:
- **supported**, as soon as it reaches a node in the floor layers or one already known to be supported in this tick;
- **falling**, when the queue empties: everything visited is one group;
- **too big**, after 20 000 nodes: the group is treated as supported.

A terrain column reaches the floor in about its height in cells. A wall anchored at its foot reaches it within a few cells of the removal point.

### 3. Shortcut through solid chunks

When a whole-cell node lies in a uniformly solid 16 m chunk, the search adds the bottom cell of the run of uniformly solid chunks below it as a neighbour. Those cells are solid and stacked, so connected. A column 120 m deep then costs about 8 nodes.

### 4. Batching and budget

- **Batching:**
  - removals made during a tick are queued, and their solid face-neighbours become the seeds;
  - after the tick's inputs and grenades, the server runs the searches;
  - every node of a supported search is marked supported for the rest of the batch, so later seeds stop as soon as they touch it. A grenade crater (216 blocks, hundreds of seeds) costs about as much as one search.
- **Budget:** at most 40 000 node visits per tick. Seeds left over carry to the next tick, so a fall shows up at most a few ticks late.

### 5. Removing a falling group

- **Removal:** each node is removed with the normal rule, so blocks at or below the water level that touch water become water.
- **No block-by-block messages:** the match suppresses its per-block broadcast during the removal. It sends one `SV_COLLAPSE` instead: tick, group id, and per node `(x, y, z, size, value before, value after)` in 15 bytes. Region versions still change, so region snapshots stay correct.
- **Block damage** for removed blocks is cleared, and no stock is returned.

### 6. The fall on clients

`FallingBlocks` turns the group into Parts:
1. Nodes are merged greedily into boxes of the same colour, with colours rounded to 5 bits per channel. If there are more than 300 boxes, it merges again at 2 m with averaged colours.
2. The whole piece falls rigidly with 32 m/s² and a slight random tumble.
3. It stops at the drop height found when it starts: the smallest gap between any of its bottom nodes and the ground below that node in the client's world.
4. It then breaks into at most 40 debris cubes and fades within 0.3 s, and is removed after 4 s at the latest.

Clients apply the "after" values to their world at once, so the terrain mesh loses the group as the falling piece appears in the same place.

**Why Parts and not an editable mesh:** a client may hold only 8 dynamic editable meshes, and the terrain needs them. A few hundred anchored Parts moved with one `BulkMoveTo` call are cheap.

## Risks / Trade-offs

- **The 20 000-node limit** means a large enough floating structure won't fall: about 20 000 m³ of whole cells, or fewer with 0.5 m detail. That's rare in play, and it's logged so we can tune it.
- **The tick budget** can delay a big crater's falls by a few ticks (16 ms each). That's acceptable for a visual consequence.
- **Order of removal near water:** the water rule is applied node by node in search order, which may differ from removing the blocks one at a time by hand. It's still deterministic on the server, and clients receive the final values.
