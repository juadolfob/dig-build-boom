--!strict
--!native
-- The voxel world (see `world/voxel-grid`). Blocks are 0.5 m; storage uses 1 m cells grouped
-- in 16 m chunks (16 × 16 × 16 cells), and memory follows detail, not volume:
--
-- - `chunkValues` holds one u32 per chunk:
--   - below LAYERED: the chunk is uniform and this is its cell value (air, water, dirt, colour);
--   - LAYERED + i: every horizontal 1 m layer is uniform; `patterns[i + 1]` holds the 16 layer
--     values (64 bytes, shared by every chunk with the same layers, never modified);
--   - DENSE + i: `dense[i + 1]` holds 2 bits per cell (air, water, dirt, solid), the colours of
--     solid cells that differ from the chunk's default colour (sorted, 5 bytes each), and the
--     cells split into 0.5 m blocks;
--   - UNLOADED: not loaded yet (players only); reads as air.
-- - Split cells keep their 8 block values in a shared pool, as before.
--
-- See the `support-large-maps` design for the reasoning and the numbers.

local Block = require("./Block")

local World = {}
World.__index = World

-- Bottom 1 m (2 block layers) can never change.
World.FLOOR_LAYERS = 2
-- World dimensions must be multiples of this many blocks (16 m).
World.DIMENSION_STEP = 32
World.MAX_SIZE_XY = 4096
World.MAX_SIZE_Z = 256
-- Chunk edge in 1 m cells (16 m) and in blocks.
World.CHUNK_CELLS = 16
World.CHUNK_BLOCKS = 32
-- Region edge in chunks (64 m).
World.REGION_CHUNKS = 4

local LAYERED = 0x10000000
local DENSE = 0x20000000
local UNLOADED = 0xFFFFFFFF
World.LAYERED = LAYERED
World.DENSE = DENSE
World.UNLOADED = UNLOADED

local AIR = Block.AIR
local WATER = Block.WATER
local DIRT = Block.DIRT
local SPLIT = Block.SPLIT
local SOLID_MIN = 0x02000000

-- Cell kinds in dense chunks.
local K_AIR, K_WATER, K_DIRT, K_SOLID = 0, 1, 2, 3
World.K_AIR, World.K_WATER, World.K_DIRT, World.K_SOLID = K_AIR, K_WATER, K_DIRT, K_SOLID
-- Bytes repeating a kind in all four 2-bit slots, for filling.
local KIND_FILL = { [0] = 0x00, 0x55, 0xAA, 0xFF }

local readu8, writeu8 = buffer.readu8, buffer.writeu8
local readu16, writeu16 = buffer.readu16, buffer.writeu16
local readu32, writeu32 = buffer.readu32, buffer.writeu32
local band, bor, bnot, rshift, lshift = bit32.band, bit32.bor, bit32.bnot, bit32.rshift, bit32.lshift

export type ChangeListener = (x: number, y: number, z: number, value: number) -> ()

export type Dense = {
	kinds: buffer,
	colours: buffer,
	count: number,
	-- Colour (0xRRGGBB) of solid cells without an entry, or -1 when there is none.
	default: number,
	splits: { [number]: number }?,
}

type WorldData = {
	sizeX: number,
	sizeY: number,
	sizeZ: number,
	cellsX: number,
	cellsY: number,
	cellsZ: number,
	chunksX: number,
	chunksY: number,
	chunksZ: number,
	chunkValues: buffer,
	dense: { Dense | false },
	freeDense: { number },
	patterns: { buffer },
	patternIndex: { [string]: number },
	splits: buffer,
	splitCapacity: number,
	splitHigh: number,
	freeSplits: { number },
	waterLevel: number?,
	listeners: { ChangeListener },
}

export type World = typeof(setmetatable({} :: WorldData, World))

local function kindOf(value: number): number
	if value == AIR then
		return K_AIR
	elseif value == WATER then
		return K_WATER
	elseif value == DIRT then
		return K_DIRT
	end
	return K_SOLID
end
World.kindOf = kindOf

-- A world of `sx × sy × sz` blocks: air above an indestructible floor, or entirely unloaded
-- (a player's copy, filled region by region).
function World.new(sx: number, sy: number, sz: number, unloaded: boolean?): World
	for _, v in { sx, sy, sz } do
		assert(
			v > 0 and v % World.DIMENSION_STEP == 0,
			`world dimension {v} blocks is not a positive multiple of {World.DIMENSION_STEP}`
		)
	end
	assert(sx <= World.MAX_SIZE_XY and sy <= World.MAX_SIZE_XY, `world is wider than {World.MAX_SIZE_XY} blocks`)
	assert(sz <= World.MAX_SIZE_Z, `world is taller than {World.MAX_SIZE_Z} blocks`)
	local cx, cy, cz = sx // 2, sy // 2, sz // 2
	local kx, ky, kz = cx // 16, cy // 16, cz // 16
	local self: WorldData = {
		sizeX = sx,
		sizeY = sy,
		sizeZ = sz,
		cellsX = cx,
		cellsY = cy,
		cellsZ = cz,
		chunksX = kx,
		chunksY = ky,
		chunksZ = kz,
		chunkValues = buffer.create(kx * ky * kz * 4),
		dense = {},
		freeDense = {},
		patterns = {},
		patternIndex = {},
		splits = buffer.create(64 * 32),
		splitCapacity = 64,
		splitHigh = 0,
		freeSplits = {},
		waterLevel = nil,
		listeners = {},
	}
	local world = setmetatable(self, World)
	if unloaded then
		buffer.fill(self.chunkValues, 0, 0xFF)
	else
		-- Floor: the bottom cell layer is solid; one shared pattern for the bottom chunk layer.
		local layers = buffer.create(64)
		writeu32(layers, 0, DIRT)
		local floor = LAYERED + world:internPattern(layers)
		for i = 0, kx * ky - 1 do
			writeu32(self.chunkValues, i * 4, floor)
		end
	end
	return world
end

-- Index of a shared layer pattern (16 × u32), adding it if new.
function World.internPattern(self: World, layers: buffer): number
	local key = buffer.tostring(layers)
	local index = self.patternIndex[key]
	if index == nil then
		table.insert(self.patterns, buffer.fromstring(key))
		index = #self.patterns - 1
		self.patternIndex[key] = index
	end
	return index
end

function World.inBounds(self: World, x: number, y: number, z: number): boolean
	return x >= 0 and y >= 0 and z >= 0 and x < self.sizeX and y < self.sizeY and z < self.sizeZ
end

function World.chunkIndex(self: World, ccx: number, ccy: number, ccz: number): number
	return ccx + self.chunksX * (ccy + self.chunksY * ccz)
end

-- The raw chunk value (uniform cell value, LAYERED + i, DENSE + i or UNLOADED).
function World.chunkValue(self: World, ccx: number, ccy: number, ccz: number): number
	return readu32(self.chunkValues, (ccx + self.chunksX * (ccy + self.chunksY * ccz)) * 4)
end

-- The cell value of a uniform chunk, or nil if the chunk has layers, detail, or isn't loaded.
function World.chunkUniform(self: World, ccx: number, ccy: number, ccz: number): number?
	if ccx < 0 or ccy < 0 or ccx >= self.chunksX or ccy >= self.chunksY or ccz < 0 then
		return DIRT
	end
	if ccz >= self.chunksZ then
		return AIR
	end
	local v = readu32(self.chunkValues, (ccx + self.chunksX * (ccy + self.chunksY * ccz)) * 4)
	return if v < LAYERED then v else nil
end

-- Colour of a solid cell in a dense chunk (entry, or the chunk's default).
local function colourOf(ch: Dense, li: number): number
	local colours = ch.colours
	local lo, hi = 0, ch.count - 1
	while lo <= hi do
		local mid = (lo + hi) // 2
		local at = readu16(colours, mid * 5)
		if at < li then
			lo = mid + 1
		elseif at > li then
			hi = mid - 1
		else
			local o = mid * 5
			return readu8(colours, o + 2) * 65536 + readu8(colours, o + 3) * 256 + readu8(colours, o + 4)
		end
	end
	return if ch.default >= 0 then ch.default else 0x7F7F7F
end

local function kindAt(kinds: buffer, li: number): number
	return band(rshift(readu8(kinds, rshift(li, 2)), band(li, 3) * 2), 3)
end

-- The value of cell `li` of a dense chunk (SPLIT for split cells).
local function denseCell(ch: Dense, li: number): number
	local k = kindAt(ch.kinds, li)
	if k == K_AIR then
		return AIR
	elseif k == K_WATER then
		return WATER
	elseif k == K_DIRT then
		return DIRT
	end
	local splits = ch.splits
	if splits and splits[li] then
		return SPLIT
	end
	return SOLID_MIN + colourOf(ch, li)
end

-- The block at (x, y, z) with the out-of-bounds rules: air above the world, solid below it and
-- past its sides. Unloaded chunks read as air.
function World.get(self: World, x: number, y: number, z: number): number
	if x < 0 or y < 0 or z < 0 or x >= self.sizeX or y >= self.sizeY then
		return DIRT
	end
	if z >= self.sizeZ then
		return AIR
	end
	local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
	local v = readu32(
		self.chunkValues,
		(rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))) * 4
	)
	if v < LAYERED then
		return v
	elseif v < DENSE then
		return readu32(self.patterns[v - LAYERED + 1], band(cz, 15) * 4)
	elseif v == UNLOADED then
		return AIR
	end
	local ch = self.dense[v - DENSE + 1] :: Dense
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local k = kindAt(ch.kinds, li)
	if k == K_AIR then
		return AIR
	elseif k == K_WATER then
		return WATER
	elseif k == K_DIRT then
		return DIRT
	end
	local splits = ch.splits
	if splits then
		local slot = splits[li]
		if slot then
			return readu32(self.splits, (slot * 8 + band(x, 1) + 2 * band(y, 1) + 4 * band(z, 1)) * 4)
		end
	end
	return SOLID_MIN + colourOf(ch, li)
end

-- Whether the block is solid (dirt or coloured). Never looks up colours.
function World.isSolid(self: World, x: number, y: number, z: number): boolean
	if x < 0 or y < 0 or z < 0 or x >= self.sizeX or y >= self.sizeY then
		return true
	end
	if z >= self.sizeZ then
		return false
	end
	local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
	local v = readu32(
		self.chunkValues,
		(rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))) * 4
	)
	if v < LAYERED then
		return v >= SOLID_MIN
	elseif v < DENSE then
		return readu32(self.patterns[v - LAYERED + 1], band(cz, 15) * 4) >= SOLID_MIN
	elseif v == UNLOADED then
		return false
	end
	local ch = self.dense[v - DENSE + 1] :: Dense
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local k = kindAt(ch.kinds, li)
	if k < K_DIRT then
		return false
	elseif k == K_DIRT then
		return true
	end
	local splits = ch.splits
	if splits then
		local slot = splits[li]
		if slot then
			local sub = readu32(self.splits, (slot * 8 + band(x, 1) + 2 * band(y, 1) + 4 * band(z, 1)) * 4)
			return sub >= SOLID_MIN and sub < SPLIT
		end
	end
	return true
end

function World.isWater(self: World, x: number, y: number, z: number): boolean
	return self:get(x, y, z) == WATER
end

-- The value of a 1 m cell: a uniform block value, or Block.SPLIT when it holds 0.5 m detail.
function World.cellValue(self: World, cx: number, cy: number, cz: number): number
	local v = readu32(
		self.chunkValues,
		(rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))) * 4
	)
	if v < LAYERED then
		return v
	elseif v < DENSE then
		return readu32(self.patterns[v - LAYERED + 1], band(cz, 15) * 4)
	elseif v == UNLOADED then
		return AIR
	end
	return denseCell(self.dense[v - DENSE + 1] :: Dense, band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15)))
end

-- What a stored value is, without its colour: AIR, WATER, DIRT, SPLIT, or SOLID_MIN for any
-- coloured solid.
local function kindValue(v: number): number
	return band(v, 0xFF000000)
end

-- Like `cellValue`, but coloured solids come back as `Block.solid(0)`: no colour lookup.
-- Faces and occlusion only need to know what a cell is, not its colour.
function World.cellKind(self: World, cx: number, cy: number, cz: number): number
	if cx < 0 or cy < 0 or cz < 0 or cx >= self.cellsX or cy >= self.cellsY then
		return DIRT
	end
	if cz >= self.cellsZ then
		return AIR
	end
	local v = readu32(
		self.chunkValues,
		(rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))) * 4
	)
	if v < LAYERED then
		return kindValue(v)
	elseif v < DENSE then
		return kindValue(readu32(self.patterns[v - LAYERED + 1], band(cz, 15) * 4))
	elseif v == UNLOADED then
		return AIR
	end
	local ch = self.dense[v - DENSE + 1] :: Dense
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local k = kindAt(ch.kinds, li)
	if k == K_AIR then
		return AIR
	elseif k == K_WATER then
		return WATER
	elseif k == K_DIRT then
		return DIRT
	end
	local splits = ch.splits
	return if splits and splits[li] then SPLIT else SOLID_MIN
end

-- Like `get` (same bounds rules), but coloured solids come back as `Block.solid(0)`.
function World.blockKind(self: World, x: number, y: number, z: number): number
	if x < 0 or y < 0 or z < 0 or x >= self.sizeX or y >= self.sizeY then
		return DIRT
	end
	if z >= self.sizeZ then
		return AIR
	end
	local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
	local v = readu32(
		self.chunkValues,
		(rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))) * 4
	)
	if v < LAYERED then
		return kindValue(v)
	elseif v < DENSE then
		return kindValue(readu32(self.patterns[v - LAYERED + 1], band(cz, 15) * 4))
	elseif v == UNLOADED then
		return AIR
	end
	local ch = self.dense[v - DENSE + 1] :: Dense
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local k = kindAt(ch.kinds, li)
	if k == K_AIR then
		return AIR
	elseif k == K_WATER then
		return WATER
	elseif k == K_DIRT then
		return DIRT
	end
	local splits = ch.splits
	local slot = splits and splits[li]
	if slot then
		return kindValue(readu32(self.splits, (slot * 8 + band(x, 1) + 2 * band(y, 1) + 4 * band(z, 1)) * 4))
	end
	return SOLID_MIN
end

-- Split pool -------------------------------------------------------------------------------

function World.allocSplit(self: World): number
	local free = table.remove(self.freeSplits)
	if free then
		return free
	end
	if self.splitHigh == self.splitCapacity then
		local capacity = self.splitCapacity * 2
		local grown = buffer.create(capacity * 32)
		buffer.copy(grown, 0, self.splits, 0, self.splitCapacity * 32)
		self.splits = grown
		self.splitCapacity = capacity
	end
	local slot = self.splitHigh
	self.splitHigh += 1
	return slot
end

function World.splitCount(self: World): number
	return self.splitHigh - #self.freeSplits
end

-- Dense chunks -----------------------------------------------------------------------------

local function newDense(): Dense
	return { kinds = buffer.create(1024), colours = buffer.create(0), count = 0, default = -1, splits = nil }
end

-- Store a dense chunk object and point the chunk at it.
function World.attachDense(self: World, ci: number, ch: Dense)
	self:releaseChunk(ci)
	local index = table.remove(self.freeDense)
	if index then
		self.dense[index + 1] = ch
	else
		table.insert(self.dense, ch)
		index = #self.dense - 1
	end
	writeu32(self.chunkValues, ci * 4, DENSE + (index :: number))
end

-- Forget the dense data of a chunk (freeing its split slots); the chunk value is left as is.
function World.releaseChunk(self: World, ci: number)
	local v = readu32(self.chunkValues, ci * 4)
	if v >= DENSE and v ~= UNLOADED then
		local index = v - DENSE
		local entry = self.dense[index + 1]
		if entry then
			local ch = entry :: Dense
			if ch.splits then
				for _, slot in ch.splits do
					table.insert(self.freeSplits, slot)
				end
			end
			self.dense[index + 1] = false
			table.insert(self.freeDense, index)
		end
	end
end

-- Insert, replace or remove the colour entry of cell `li`.
local function setColourEntry(ch: Dense, li: number, rgb: number?)
	local colours = ch.colours
	local lo, hi = 0, ch.count - 1
	local found = -1
	while lo <= hi do
		local mid = (lo + hi) // 2
		local at = readu16(colours, mid * 5)
		if at < li then
			lo = mid + 1
		elseif at > li then
			hi = mid - 1
		else
			found = mid
			break
		end
	end
	if found >= 0 then
		local o = found * 5
		if rgb then
			writeu8(colours, o + 2, rshift(rgb, 16))
			writeu8(colours, o + 3, band(rshift(rgb, 8), 0xFF))
			writeu8(colours, o + 4, band(rgb, 0xFF))
		else
			buffer.copy(colours, o, colours, o + 5, (ch.count - found - 1) * 5)
			ch.count -= 1
		end
		return
	end
	if not rgb then
		return
	end
	local need = (ch.count + 1) * 5
	if need > buffer.len(colours) then
		local grown = buffer.create(math.max(need, buffer.len(colours) * 3 // 2 + 40))
		buffer.copy(grown, 0, colours, 0, ch.count * 5)
		ch.colours = grown
		colours = grown
	end
	local o = lo * 5
	buffer.copy(colours, o + 5, colours, o, (ch.count - lo) * 5)
	writeu16(colours, o, li)
	writeu8(colours, o + 2, rshift(rgb, 16))
	writeu8(colours, o + 3, band(rshift(rgb, 8), 0xFF))
	writeu8(colours, o + 4, band(rgb, 0xFF))
	ch.count += 1
end

local function setKind(kinds: buffer, li: number, k: number)
	local at = rshift(li, 2)
	local shift = band(li, 3) * 2
	writeu8(kinds, at, bor(band(readu8(kinds, at), band(bnot(lshift(3, shift)), 0xFF)), lshift(k, shift)))
end

-- Set cell `li` of a dense chunk to a uniform value (not SPLIT).
local function setDenseCell(ch: Dense, li: number, value: number)
	local k = kindOf(value)
	setKind(ch.kinds, li, k)
	if k == K_SOLID then
		local rgb = band(value, 0xFFFFFF)
		if ch.default < 0 then
			ch.default = rgb
			setColourEntry(ch, li, nil)
		elseif rgb == ch.default then
			setColourEntry(ch, li, nil)
		else
			setColourEntry(ch, li, rgb)
		end
	else
		setColourEntry(ch, li, nil)
	end
end

-- Make chunk `ci` dense (converting a uniform or layered chunk) and return it.
function World.densify(self: World, ci: number): Dense?
	local v = readu32(self.chunkValues, ci * 4)
	if v == UNLOADED then
		return nil
	elseif v >= DENSE then
		return self.dense[v - DENSE + 1] :: Dense
	end
	local ch = newDense()
	if v < LAYERED then
		buffer.fill(ch.kinds, 0, KIND_FILL[kindOf(v)])
		if kindOf(v) == K_SOLID then
			ch.default = band(v, 0xFFFFFF)
		end
	else
		local layers = self.patterns[v - LAYERED + 1]
		-- The most common solid colour among the layers becomes the default.
		local votes: { [number]: number } = {}
		local best, bestVotes = -1, 0
		for z = 0, 15 do
			local value = readu32(layers, z * 4)
			if kindOf(value) == K_SOLID then
				local rgb = band(value, 0xFFFFFF)
				votes[rgb] = (votes[rgb] or 0) + 1
				if votes[rgb] > bestVotes then
					best, bestVotes = rgb, votes[rgb]
				end
			end
		end
		ch.default = best
		for z = 0, 15 do
			local value = readu32(layers, z * 4)
			local k = kindOf(value)
			buffer.fill(ch.kinds, z * 64, KIND_FILL[k], 64)
			if k == K_SOLID and band(value, 0xFFFFFF) ~= best then
				for li = z * 256, z * 256 + 255 do
					setColourEntry(ch, li, band(value, 0xFFFFFF))
				end
			end
		end
	end
	self:attachDense(ci, ch)
	return ch
end

-- Edits ------------------------------------------------------------------------------------

function World.addListener(self: World, listener: ChangeListener)
	table.insert(self.listeners, listener)
end

-- Set one block without gameplay rules. Ignores positions outside the world or not loaded.
-- Returns whether anything changed.
function World.setRaw(self: World, x: number, y: number, z: number, value: number): boolean
	if not self:inBounds(x, y, z) then
		return false
	end
	local cx, cy, cz = rshift(x, 1), rshift(y, 1), rshift(z, 1)
	local ci = rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))
	local v = readu32(self.chunkValues, ci * 4)
	if v == UNLOADED then
		return false
	end
	if v < DENSE and self:get(x, y, z) == value then
		return false
	end
	local ch = self:densify(ci) :: Dense
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local sub = band(x, 1) + 2 * band(y, 1) + 4 * band(z, 1)
	local splits = ch.splits
	local slot = if splits then splits[li] else nil
	if slot then
		local base = slot * 32
		if readu32(self.splits, base + sub * 4) == value then
			return false
		end
		writeu32(self.splits, base + sub * 4, value)
		-- Merge back when all 8 blocks agree.
		local same = true
		for i = 0, 7 do
			if readu32(self.splits, base + i * 4) ~= value then
				same = false
				break
			end
		end
		if same then
			(splits :: { [number]: number })[li] = nil
			if next(splits :: { [number]: number }) == nil then
				ch.splits = nil
			end
			table.insert(self.freeSplits, slot)
			setDenseCell(ch, li, value)
		end
	else
		local cell = denseCell(ch, li)
		if cell == value then
			return false
		end
		local newSlot = self:allocSplit()
		local base = newSlot * 32
		for i = 0, 7 do
			writeu32(self.splits, base + i * 4, cell)
		end
		writeu32(self.splits, base + sub * 4, value)
		setKind(ch.kinds, li, K_SOLID)
		setColourEntry(ch, li, nil)
		if not ch.splits then
			ch.splits = {}
		end
		(ch.splits :: { [number]: number })[li] = newSlot
	end
	for _, listener in self.listeners do
		listener(x, y, z, value)
	end
	return true
end

-- Set a whole 1 m cell to a block value (not SPLIT), telling listeners about each block that
-- changed. Returns whether anything changed.
function World.setCell(self: World, cx: number, cy: number, cz: number, value: number): boolean
	local before = self:cellValue(cx, cy, cz)
	if before == value then
		return false
	end
	local ci = rshift(cx, 4) + self.chunksX * (rshift(cy, 4) + self.chunksY * rshift(cz, 4))
	local ch = self:densify(ci)
	if not ch then
		return false
	end
	local li = band(cx, 15) + 16 * (band(cy, 15) + 16 * band(cz, 15))
	local old = table.create(8, before)
	local splits = ch.splits
	if splits and splits[li] then
		local slot = splits[li]
		for i = 0, 7 do
			old[i + 1] = readu32(self.splits, (slot * 8 + i) * 4)
		end
		splits[li] = nil
		if next(splits) == nil then
			ch.splits = nil
		end
		table.insert(self.freeSplits, slot)
	end
	setDenseCell(ch, li, value)
	for i = 0, 7 do
		if old[i + 1] ~= value then
			local x, y, z = cx * 2 + band(i, 1), cy * 2 + band(rshift(i, 1), 1), cz * 2 + rshift(i, 2)
			for _, listener in self.listeners do
				listener(x, y, z, value)
			end
		end
	end
	return true
end

-- Why an edit was refused.
World.EDIT_OUT_OF_BOUNDS = "outOfBounds"
World.EDIT_FLOOR = "floor"
World.EDIT_OCCUPIED = "occupied"
World.EDIT_NOT_SOLID = "notSolid"

function World.checkEditable(self: World, x: number, y: number, z: number): string?
	if not self:inBounds(x, y, z) then
		return World.EDIT_OUT_OF_BOUNDS
	elseif z < World.FLOOR_LAYERS then
		return World.EDIT_FLOOR
	end
	return nil
end

-- Place a solid block of colour `rgb`, replacing air or water. Returns an error code or nil.
function World.placeBlock(self: World, x: number, y: number, z: number, rgb: number): string?
	local err = self:checkEditable(x, y, z)
	if err then
		return err
	end
	if self:isSolid(x, y, z) then
		return World.EDIT_OCCUPIED
	end
	self:setRaw(x, y, z, Block.solid(rgb))
	return nil
end

-- What a removed block becomes: water if it is at or below the water level and touches water;
-- otherwise air.
function World.removedValue(self: World, x: number, y: number, z: number): number
	local level = self.waterLevel
	if
		level ~= nil
		and z <= level
		and (
			self:blockKind(x + 1, y, z) == WATER
			or self:blockKind(x - 1, y, z) == WATER
			or self:blockKind(x, y + 1, z) == WATER
			or self:blockKind(x, y - 1, z) == WATER
			or self:blockKind(x, y, z + 1) == WATER
			or self:blockKind(x, y, z - 1) == WATER
		)
	then
		return WATER
	end
	return AIR
end

-- Remove a solid block (it becomes water or air, see `removedValue`). Returns (error code or
-- nil, new value).
function World.removeBlock(self: World, x: number, y: number, z: number): (string?, number)
	local err = self:checkEditable(x, y, z)
	if err then
		return err, self:get(x, y, z)
	end
	if not self:isSolid(x, y, z) then
		return World.EDIT_NOT_SOLID, self:get(x, y, z)
	end
	local new = self:removedValue(x, y, z)
	self:setRaw(x, y, z, new)
	return nil, new
end

-- Queries ----------------------------------------------------------------------------------

-- Top of the water column containing block (x, y, z), in meters, or nil if that block isn't
-- water.
function World.waterSurface(self: World, x: number, y: number, z: number): number?
	if self:get(x, y, z) ~= WATER then
		return nil
	end
	local top = z
	while top + 1 < self.sizeZ and self:get(x, y, top + 1) == WATER do
		top += 1
	end
	return (top + 1) * 0.5
end

-- The highest block in column (x, y) that is not air (water counts), and its value; skips
-- uniform air chunks 16 m at a time. Returns -1 if the column is empty or unloaded.
function World.topBlock(self: World, x: number, y: number): (number, number)
	if x < 0 or y < 0 or x >= self.sizeX or y >= self.sizeY then
		return -1, AIR
	end
	local ccx, ccy = rshift(x, 5), rshift(y, 5)
	for ccz = self.chunksZ - 1, 0, -1 do
		local v = readu32(self.chunkValues, (ccx + self.chunksX * (ccy + self.chunksY * ccz)) * 4)
		if v ~= AIR and v ~= UNLOADED then
			for z = ccz * 32 + 31, ccz * 32, -1 do
				local b = self:get(x, y, z)
				if b ~= AIR then
					return z, b
				end
			end
		end
	end
	return -1, AIR
end

-- The first block z, scanning down from the top, that is solid in column (x, y), or -1.
function World.topSolid(self: World, x: number, y: number): number
	local z, value = self:topBlock(x, y)
	while z >= 0 and not Block.isSolid(value) do
		z -= 1
		value = self:get(x, y, z)
	end
	return z
end

-- Loading and memory -------------------------------------------------------------------------

function World.isChunkLoaded(self: World, ccx: number, ccy: number, ccz: number): boolean
	return self:chunkValue(ccx, ccy, ccz) ~= UNLOADED
end

-- Set a chunk to a uniform value or a layer pattern (loaders).
function World.setChunkUniform(self: World, ci: number, value: number)
	self:releaseChunk(ci)
	writeu32(self.chunkValues, ci * 4, value)
end

function World.setChunkLayers(self: World, ci: number, layers: buffer)
	self:releaseChunk(ci)
	writeu32(self.chunkValues, ci * 4, LAYERED + self:internPattern(layers))
end

-- Mark every chunk of region (rx, ry) as not loaded, freeing its data.
function World.unloadRegion(self: World, rx: number, ry: number)
	local n = World.REGION_CHUNKS
	for ccz = 0, self.chunksZ - 1 do
		for ccy = ry * n, math.min(ry * n + n, self.chunksY) - 1 do
			for ccx = rx * n, math.min(rx * n + n, self.chunksX) - 1 do
				local ci = self:chunkIndex(ccx, ccy, ccz)
				self:releaseChunk(ci)
				writeu32(self.chunkValues, ci * 4, UNLOADED)
			end
		end
	end
end

-- Approximate memory used by the world data, in bytes (buffers plus table overhead).
function World.memoryBytes(self: World): number
	local total = buffer.len(self.chunkValues) + buffer.len(self.splits) + #self.patterns * 96
	for _, entry in self.dense do
		if entry then
			local ch = entry :: Dense
			total += 160 + buffer.len(ch.kinds) + buffer.len(ch.colours)
			if ch.splits then
				for _ in ch.splits do
					total += 40
				end
			end
		end
	end
	return total
end

-- Chunk counts by storage kind, for the debug overlay and benchmarks.
function World.chunkStats(self: World): (number, number, number, number)
	local uniform, layered, dense, unloaded = 0, 0, 0, 0
	for i = 0, self.chunksX * self.chunksY * self.chunksZ - 1 do
		local v = readu32(self.chunkValues, i * 4)
		if v < LAYERED then
			uniform += 1
		elseif v < DENSE then
			layered += 1
		elseif v == UNLOADED then
			unloaded += 1
		else
			dense += 1
		end
	end
	return uniform, layered, dense, unloaded
end

World.colourOf = colourOf
World.kindAt = kindAt

return World
