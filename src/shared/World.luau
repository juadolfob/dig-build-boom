--!strict
--!native
-- The voxel world (see `world/voxel-grid`). Blocks are 0.5 m; storage uses 1 m cells:
-- one u32 per cell in a single buffer, either a uniform block value or a reference into a
-- pool of split cells holding 8 block values. Classic maps are 1 m-aligned, so splits only
-- appear where players build or carve at 0.5 m.

local Block = require("./Block")

local World = {}
World.__index = World

-- Bottom 1 m (2 block layers) can never change.
World.FLOOR_LAYERS = 2
-- World dimensions must be multiples of this many blocks (16 m).
World.DIMENSION_STEP = 32

export type ChangeListener = (x: number, y: number, z: number, value: number) -> ()

type WorldData = {
	sizeX: number,
	sizeY: number,
	sizeZ: number,
	cellsX: number,
	cellsY: number,
	cellsZ: number,
	cells: buffer,
	splits: buffer,
	splitCapacity: number,
	splitHigh: number,
	freeSplits: { number },
	waterLevel: number?,
	listeners: { ChangeListener },
}

export type World = typeof(setmetatable({} :: WorldData, World))

local SPLIT = Block.SPLIT
local SOLID_MIN = 0x02000000
local DIRT = Block.DIRT
local AIR = Block.AIR
local WATER = Block.WATER

-- An empty world of `sx × sy × sz` blocks: air above an indestructible floor.
function World.new(sx: number, sy: number, sz: number): World
	for _, v in { sx, sy, sz } do
		assert(
			v > 0 and v % World.DIMENSION_STEP == 0,
			`world dimension {v} blocks is not a positive multiple of {World.DIMENSION_STEP}`
		)
	end
	local cx, cy, cz = sx // 2, sy // 2, sz // 2
	local self: WorldData = {
		sizeX = sx,
		sizeY = sy,
		sizeZ = sz,
		cellsX = cx,
		cellsY = cy,
		cellsZ = cz,
		cells = buffer.create(cx * cy * cz * 4),
		splits = buffer.create(64 * 32),
		splitCapacity = 64,
		splitHigh = 0,
		freeSplits = {},
		waterLevel = nil,
		listeners = {},
	}
	-- Floor: the bottom cell layer is solid.
	for i = 0, cx * cy - 1 do
		buffer.writeu32(self.cells, i * 4, DIRT)
	end
	return setmetatable(self, World)
end

function World.inBounds(self: World, x: number, y: number, z: number): boolean
	return x >= 0 and y >= 0 and z >= 0 and x < self.sizeX and y < self.sizeY and z < self.sizeZ
end

-- The block at (x, y, z) with the out-of-bounds rules: air above the world, solid below it and
-- past its sides.
function World.get(self: World, x: number, y: number, z: number): number
	if x < 0 or y < 0 or z < 0 or x >= self.sizeX or y >= self.sizeY then
		return DIRT
	end
	if z >= self.sizeZ then
		return AIR
	end
	local index = (x // 2) + self.cellsX * ((y // 2) + self.cellsY * (z // 2))
	local v = buffer.readu32(self.cells, index * 4)
	if v >= SPLIT then
		local slot = v - SPLIT
		local sub = (x % 2) + 2 * (y % 2) + 4 * (z % 2)
		return buffer.readu32(self.splits, (slot * 8 + sub) * 4)
	end
	return v
end

function World.isSolid(self: World, x: number, y: number, z: number): boolean
	local v = self:get(x, y, z)
	return v >= SOLID_MIN and v < SPLIT
end

function World.isWater(self: World, x: number, y: number, z: number): boolean
	return self:get(x, y, z) == WATER
end

-- The raw value of a 1 m cell (may be a split reference).
function World.cellValue(self: World, cx: number, cy: number, cz: number): number
	return buffer.readu32(self.cells, (cx + self.cellsX * (cy + self.cellsY * cz)) * 4)
end

-- Write a whole 1 m cell (used by loaders). Frees a split cell it replaces.
function World.setCellRaw(self: World, cx: number, cy: number, cz: number, value: number)
	local offset = (cx + self.cellsX * (cy + self.cellsY * cz)) * 4
	local old = buffer.readu32(self.cells, offset)
	if old >= SPLIT then
		table.insert(self.freeSplits, old - SPLIT)
	end
	buffer.writeu32(self.cells, offset, value)
end

-- Reserve a split slot and return its index.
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

-- Number of split cells in use (for the memory budget and debug overlay).
function World.splitCount(self: World): number
	return self.splitHigh - #self.freeSplits
end

-- Approximate memory used by the world data, in bytes.
function World.memoryBytes(self: World): number
	return buffer.len(self.cells) + buffer.len(self.splits)
end

function World.addListener(self: World, listener: ChangeListener)
	table.insert(self.listeners, listener)
end

-- Set one block without gameplay rules. Ignores positions outside the world. Returns whether
-- anything changed.
function World.setRaw(self: World, x: number, y: number, z: number, value: number): boolean
	if not self:inBounds(x, y, z) then
		return false
	end
	local offset = ((x // 2) + self.cellsX * ((y // 2) + self.cellsY * (z // 2))) * 4
	local cell = buffer.readu32(self.cells, offset)
	local sub = (x % 2) + 2 * (y % 2) + 4 * (z % 2)
	if cell < SPLIT then
		if cell == value then
			return false
		end
		local slot = self:allocSplit()
		local base = slot * 32
		for i = 0, 7 do
			buffer.writeu32(self.splits, base + i * 4, cell)
		end
		buffer.writeu32(self.splits, base + sub * 4, value)
		buffer.writeu32(self.cells, offset, SPLIT + slot)
	else
		local slot = cell - SPLIT
		local base = slot * 32
		if buffer.readu32(self.splits, base + sub * 4) == value then
			return false
		end
		buffer.writeu32(self.splits, base + sub * 4, value)
		-- Merge back when all 8 blocks agree.
		local same = true
		for i = 0, 7 do
			if buffer.readu32(self.splits, base + i * 4) ~= value then
				same = false
				break
			end
		end
		if same then
			buffer.writeu32(self.cells, offset, value)
			table.insert(self.freeSplits, slot)
		end
	end
	for _, listener in self.listeners do
		listener(x, y, z, value)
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

-- Remove a solid block. It becomes water if it is at or below the water level and touches
-- water; otherwise air. Returns (error code or nil, new value).
function World.removeBlock(self: World, x: number, y: number, z: number): (string?, number)
	local err = self:checkEditable(x, y, z)
	if err then
		return err, self:get(x, y, z)
	end
	if not self:isSolid(x, y, z) then
		return World.EDIT_NOT_SOLID, self:get(x, y, z)
	end
	local level = self.waterLevel
	local floods = level ~= nil
		and z <= level
		and (
			self:get(x + 1, y, z) == WATER
			or self:get(x - 1, y, z) == WATER
			or self:get(x, y + 1, z) == WATER
			or self:get(x, y - 1, z) == WATER
			or self:get(x, y, z + 1) == WATER
			or self:get(x, y, z - 1) == WATER
		)
	local new = if floods then WATER else AIR
	self:setRaw(x, y, z, new)
	return nil, new
end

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

-- The first block z, scanning down from the top, that is solid in column (x, y), or -1.
function World.topSolid(self: World, x: number, y: number): number
	for z = self.sizeZ - 1, 0, -1 do
		if self:isSolid(x, y, z) then
			return z
		end
	end
	return -1
end

return World
