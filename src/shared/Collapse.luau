--!strict
--!native
-- Structural collapse (see `world/structural-collapse` and the `add-falling-blocks` design):
-- after blocks are removed, every group of solid blocks no longer connected to the
-- indestructible floor through face-adjacent solid blocks falls. Pure Luau; the Match feeds it
-- removed blocks and runs it once per tick.
--
-- The search works on nodes: a whole 1 m cell that is uniformly solid (8 blocks at once), or a
-- single solid 0.5 m block of a split cell. A node's key is its minimum block's index. Keys
-- never collide: whole cells have even coordinates, and a cell is either whole or split.
--
-- From each seed (a solid neighbour of a removed block) the search visits the lowest node
-- first, with one stack per height, so terrain reaches the floor in about its depth in cells.
-- From a uniformly solid 16 m chunk it jumps to the bottom of the solid chunks below. Every
-- node of a supported search stays marked supported for the rest of the tick, so the other
-- seeds of a crater stop as soon as they touch it.

local Block = require("./Block")
local World = require("./World")

local Collapse = {}
Collapse.__index = Collapse

-- A search longer than this many nodes counts as supported.
Collapse.MAX_NODES = 20000
-- Nodes visited per tick at most; the remaining seeds wait for the next tick.
Collapse.BUDGET = 40000

local DIRT, SPLIT = Block.DIRT, Block.SPLIT
local SOLID_MIN = Block.solid(0)
local FLOOR = World.FLOOR_LAYERS
local rshift = bit32.rshift

-- A node: its minimum block and its size in blocks (2 for a whole cell, 1 for a 0.5 m block).
export type Node = { x: number, y: number, z: number, size: number }

export type Collapse = typeof(setmetatable(
	{} :: {
		world: World.World,
		-- Block keys of solid neighbours of removed blocks, waiting to be checked.
		seeds: { number },
		-- Nodes visited in the last run, groups too big to check (for tests and the overlay).
		steps: number,
		tooBig: number,
	},
	Collapse
))

function Collapse.new(world: World.World): Collapse
	return setmetatable({ world = world, seeds = {}, steps = 0, tooBig = 0 }, Collapse)
end

-- A block at (x, y, z) was removed: its six neighbours need checking.
function Collapse.seedAround(self: Collapse, x: number, y: number, z: number)
	local w = self.world
	local sx, sxy = w.sizeX, w.sizeX * w.sizeY
	local seeds = self.seeds
	local key = x + sx * y + sxy * z
	if x > 0 then
		table.insert(seeds, key - 1)
	end
	if x < sx - 1 then
		table.insert(seeds, key + 1)
	end
	if y > 0 then
		table.insert(seeds, key - sx)
	end
	if y < w.sizeY - 1 then
		table.insert(seeds, key + sx)
	end
	if z > 0 then
		table.insert(seeds, key - sxy)
	end
	if z < w.sizeZ - 1 then
		table.insert(seeds, key + sxy)
	end
end

local function isWhole(kind: number): boolean
	return kind == DIRT or kind == SOLID_MIN
end

-- The node holding block (x, y, z), as (key, size), or nil if the block isn't solid.
local function nodeAt(w: World.World, x: number, y: number, z: number): (number?, number)
	if x < 0 or y < 0 or z < 0 or x >= w.sizeX or y >= w.sizeY or z >= w.sizeZ then
		return nil, 0
	end
	local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
	local kind = w:cellKind(cx, cy, cz)
	if isWhole(kind) then
		return cx * 2 + w.sizeX * (cy * 2 + w.sizeY * cz * 2), 2
	elseif kind == SPLIT and w:isSolid(x, y, z) then
		return x + w.sizeX * (y + w.sizeY * z), 1
	end
	return nil, 0
end

local SUPPORTED, FALLING, TOO_BIG, UNFINISHED = 1, 2, 3, 4

-- Check the queued seeds within `budget` node visits (default BUDGET). Returns the groups that
-- fall; seeds left when the budget runs out stay queued for the next run.
function Collapse.run(self: Collapse, budget: number?): { { Node } }
	local w = self.world
	local sx, sy, sz = w.sizeX, w.sizeY, w.sizeZ
	local sxy = sx * sy
	local cellsX, cellsY, cellsZ = w.cellsX, w.cellsY, w.cellsZ
	local remaining = budget or Collapse.BUDGET
	local seeds = self.seeds
	self.seeds = {}
	self.steps = 0

	local supported: { [number]: boolean } = {}
	local doomed: { [number]: boolean } = {}
	local groups: { { Node } } = {}
	-- Per search, reused: visited nodes (key → size) in visit order, and one stack per height.
	local visited: { [number]: number } = {}
	local order: { number } = {}
	local buckets: { { number } } = table.create(sz)
	for i = 1, sz do
		buckets[i] = {}
	end
	local low, high = 0, -1
	local found = false

	local function push(key: number, size: number, z: number)
		if visited[key] then
			return
		end
		if z < FLOOR or supported[key] then
			found = true
			return
		end
		visited[key] = size
		table.insert(order, key)
		table.insert(buckets[z + 1], key)
		if z < low then
			low = z
		end
		if z > high then
			high = z
		end
	end

	-- Neighbours of a whole cell (cx, cy, cz) across one face: the cell, or its solid blocks on
	-- that face if it is split.
	local function cellNeighbour(ncx: number, ncy: number, ncz: number, ax: number, ay: number, az: number)
		if ncx < 0 or ncy < 0 or ncz < 0 or ncx >= cellsX or ncy >= cellsY or ncz >= cellsZ then
			return
		end
		local kind = w:cellKind(ncx, ncy, ncz)
		if isWhole(kind) then
			push(ncx * 2 + sx * (ncy * 2 + sy * ncz * 2), 2, ncz * 2)
		elseif kind == SPLIT then
			-- (ax, ay, az): the fixed local coordinate on the face axis (0 or 1), or -1 for
			-- the two axes that span the face.
			for i = 0, 7 do
				local lx, ly, lz = i % 2, (i // 2) % 2, i // 4
				if (ax < 0 or lx == ax) and (ay < 0 or ly == ay) and (az < 0 or lz == az) then
					local bx, by, bz = ncx * 2 + lx, ncy * 2 + ly, ncz * 2 + lz
					if w:isSolid(bx, by, bz) then
						push(bx + sx * (by + sy * bz), 1, bz)
					end
				end
			end
		end
	end

	-- Neighbour of a 0.5 m block across one face: a block of the same split cell, a whole cell,
	-- or a block of another split cell.
	local function blockNeighbour(x: number, y: number, z: number, nx: number, ny: number, nz: number)
		if nx < 0 or ny < 0 or nz < 0 or nx >= sx or ny >= sy or nz >= sz then
			return
		end
		local ncx, ncy, ncz = rshift(nx, 1), rshift(ny, 1), rshift(nz, 1)
		if ncx == rshift(x, 1) and ncy == rshift(y, 1) and ncz == rshift(z, 1) then
			if w:isSolid(nx, ny, nz) then
				push(nx + sx * (ny + sy * nz), 1, nz)
			end
			return
		end
		local kind = w:cellKind(ncx, ncy, ncz)
		if isWhole(kind) then
			push(ncx * 2 + sx * (ncy * 2 + sy * ncz * 2), 2, ncz * 2)
		elseif kind == SPLIT and w:isSolid(nx, ny, nz) then
			push(nx + sx * (ny + sy * nz), 1, nz)
		end
	end

	local function expand(key: number, size: number)
		local x, y, z = key % sx, (key // sx) % sy, key // sxy
		if size == 2 then
			local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
			-- Down first: it is where support usually is.
			cellNeighbour(cx, cy, cz - 1, -1, -1, 1)
			cellNeighbour(cx + 1, cy, cz, 0, -1, -1)
			cellNeighbour(cx - 1, cy, cz, 1, -1, -1)
			cellNeighbour(cx, cy + 1, cz, -1, 0, -1)
			cellNeighbour(cx, cy - 1, cz, -1, 1, -1)
			cellNeighbour(cx, cy, cz + 1, -1, -1, 0)
			-- Inside a uniformly solid chunk, the cells straight down to the bottom of the solid
			-- chunks below are all solid: jump there.
			local ccx, ccy, ccz = rshift(cx, 4), rshift(cy, 4), rshift(cz, 4)
			local uniform = w:chunkUniform(ccx, ccy, ccz)
			if uniform and Block.isSolid(uniform) then
				while ccz > 0 do
					local below = w:chunkUniform(ccx, ccy, ccz - 1)
					if not (below and Block.isSolid(below)) then
						break
					end
					ccz -= 1
				end
				local bottom = ccz * 16
				if bottom < cz then
					push(cx * 2 + sx * (cy * 2 + sy * bottom * 2), 2, bottom * 2)
				end
			end
		else
			blockNeighbour(x, y, z, x, y, z - 1)
			blockNeighbour(x, y, z, x + 1, y, z)
			blockNeighbour(x, y, z, x - 1, y, z)
			blockNeighbour(x, y, z, x, y + 1, z)
			blockNeighbour(x, y, z, x, y - 1, z)
			blockNeighbour(x, y, z, x, y, z + 1)
		end
	end

	-- One search from a seed node. Returns the outcome and the nodes visited.
	local function search(seed: number, size: number, limit: number): (number, number)
		table.clear(visited)
		table.clear(order)
		low, high = math.huge, -1
		found = false
		push(seed, size, seed // sxy)
		local steps = 0
		local outcome = FALLING
		while not found do
			local key: number? = nil
			while low <= high do
				local bucket = buckets[low + 1]
				local n = #bucket
				if n > 0 then
					key = bucket[n]
					bucket[n] = nil
					break
				end
				low += 1
			end
			if key == nil then
				break
			end
			steps += 1
			if steps > limit then
				outcome = if limit >= Collapse.MAX_NODES then TOO_BIG else UNFINISHED
				break
			end
			expand(key, visited[key])
		end
		if found then
			outcome = SUPPORTED
		end
		-- Empty the stacks for the next search.
		if high >= 0 then
			for z = math.max(low, 0), high do
				table.clear(buckets[z + 1])
			end
		end
		return outcome, steps
	end

	for i, seed in seeds do
		if remaining <= 0 then
			table.move(seeds, i, #seeds, #self.seeds + 1, self.seeds)
			break
		end
		local key, size = nodeAt(w, seed % sx, (seed // sx) % sy, seed // sxy)
		if key == nil or supported[key] or doomed[key] then
			continue
		end
		local outcome, steps = search(key, size, math.min(Collapse.MAX_NODES, remaining))
		remaining -= steps
		self.steps += steps
		if outcome == SUPPORTED or outcome == TOO_BIG then
			if outcome == TOO_BIG then
				self.tooBig += 1
			end
			for _, k in order do
				supported[k] = true
			end
		elseif outcome == FALLING then
			local group = table.create(#order)
			for j, k in order do
				doomed[k] = true
				group[j] = { x = k % sx, y = (k // sx) % sy, z = k // sxy, size = visited[k] }
			end
			table.insert(groups, group)
		else
			table.insert(self.seeds, seed)
		end
	end
	return groups
end

return Collapse
