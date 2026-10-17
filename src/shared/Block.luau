--!strict
--!native
-- What a block can contain, as one number: the kind in the top byte and, for coloured solid
-- blocks, the RGB colour in the low 24 bits. The same encoding is used in the world buffer,
-- map packages and network messages.

local Block = {}

Block.KIND_AIR = 0
Block.KIND_WATER = 1
Block.KIND_SOLID = 2
-- Solid without a stored colour: buried ground whose colour comes from its depth.
Block.KIND_DIRT = 3
-- Only in world storage: a 1 m cell whose 8 blocks differ.
Block.KIND_SPLIT = 4

Block.AIR = 0
Block.WATER = 0x01000000
Block.DIRT = 0x03000000
Block.SPLIT = 0x04000000

local SOLID_BASE = 0x02000000

function Block.kind(value: number): number
	return bit32.rshift(value, 24)
end

function Block.isSolid(value: number): boolean
	return value >= SOLID_BASE and value < Block.SPLIT
end

function Block.isWater(value: number): boolean
	return value == Block.WATER
end

-- A solid block with colour 0xRRGGBB.
function Block.solid(rgb: number): number
	return SOLID_BASE + bit32.band(rgb, 0xFFFFFF)
end

function Block.rgb(value: number): number
	return bit32.band(value, 0xFFFFFF)
end

-- 32-bit wrapping multiply (Luau numbers are doubles; split to stay exact).
local function imul(a: number, b: number): number
	local lo = bit32.band(a, 0xFFFF)
	local hi = bit32.rshift(a, 16)
	return bit32.band(lo * b + bit32.lshift(bit32.band(hi * b, 0xFFFF), 16), 0xFFFFFFFF)
end
Block.imul = imul

-- Small stable hash of a block position.
local function noiseHash(x: number, y: number, z: number): number
	local h = bit32.bxor(imul(x % 0x100000000, 0x9E3779B1), imul(y % 0x100000000, 0x85EBCA77))
	h = bit32.bxor(h, imul(z % 0x100000000, 0xC2B2AE3D))
	h = bit32.bxor(h, bit32.rshift(h, 15))
	h = imul(h, 0x2C1B3C6D)
	h = bit32.bxor(h, bit32.rshift(h, 12))
	return h
end

-- Dirt colours from the surface down to bedrock, one entry per 8 m of depth.
local DIRT_GRADIENT = {
	0x6B4F2E,
	0x654829,
	0x5E4226,
	0x573D24,
	0x4F3822,
	0x473422,
	0x403024,
	0x3A2D26,
	0x352B28,
}
local DIRT_STEP = 16 -- blocks (8 m)

-- Colour of a solid block without a stored colour: an earthy gradient that darkens with depth
-- below the top of the world, with a little per-block noise so dug walls look textured.
function Block.dirtColour(x: number, y: number, z: number, worldHeight: number): number
	local depth = math.max(worldHeight - 1 - z, 0)
	local slice = math.min(depth // DIRT_STEP, #DIRT_GRADIENT - 2)
	local t = depth % DIRT_STEP
	local a, b = DIRT_GRADIENT[slice + 1], DIRT_GRADIENT[slice + 2]
	local h = noiseHash(x, y, z)
	local function channel(shift: number, noiseShift: number): number
		local ca = bit32.band(bit32.rshift(a, shift), 0xFF)
		local cb = bit32.band(bit32.rshift(b, shift), 0xFF)
		local base = ca + (cb - ca) * t // DIRT_STEP
		local n = bit32.band(bit32.rshift(h, noiseShift), 7)
		return math.clamp(base + n, 0, 255)
	end
	return channel(16, 0) * 65536 + channel(8, 3) * 256 + channel(0, 6)
end

-- The colour a block is drawn with (0xRRGGBB), resolving dirt by position.
function Block.colourAt(value: number, x: number, y: number, z: number, worldHeight: number): number
	if value == Block.DIRT then
		return Block.dirtColour(x, y, z, worldHeight)
	end
	return bit32.band(value, 0xFFFFFF)
end

return Block
