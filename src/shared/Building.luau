--!strict
-- Which blocks building, digging and explosions affect (see `tools/building`, `tools/spade`,
-- `combat/grenades`). Positions are block coordinates (0.5 m).

local Block = require("./Block")
local World = require("./World")
local Ray = require("./Ray")

local Building = {}

local BLOCK = 0.5

export type Cell = { number } -- {x, y, z}

-- The 8 blocks of the 1 m cube (aligned to the 1 m grid) that contains block (x, y, z).
function Building.alignedCube(x: number, y: number, z: number): { Cell }
	local bx, by, bz = x // 2 * 2, y // 2 * 2, z // 2 * 2
	local cells = table.create(8)
	for i = 0, 7 do
		cells[i + 1] = { bx + i % 2, by + (i // 2) % 2, bz + i // 4 }
	end
	return cells
end

-- Crater shape (m): blocks whose centre is within INNER of the explosion always go; out to
-- OUTER, fewer and fewer go at random. LUMP stretches or shrinks distances per 1 m cell.
Building.CRATER_INNER = 1.25
Building.CRATER_OUTER = 2.25
Building.CRATER_LUMP = 0.15

-- A deterministic value in 0..1 for (seed, x, y, z, salt).
local function noise(seed: number, x: number, y: number, z: number, salt: number): number
	local imul = Block.imul
	local h = bit32.bxor(imul(seed % 0x100000000, 0x9E3779B1), imul(x % 0x100000000, 0x85EBCA77))
	h = bit32.bxor(h, imul(y % 0x100000000, 0xC2B2AE3D))
	h = bit32.bxor(h, imul((z * 8 + salt) % 0x100000000, 0x27D4EB2F))
	h = bit32.bxor(h, bit32.rshift(h, 15))
	h = imul(h, 0x2C1B3C6D)
	h = bit32.bxor(h, bit32.rshift(h, 12))
	h = imul(h, 0x297A2D39)
	h = bit32.bxor(h, bit32.rshift(h, 15))
	return h / 4294967296
end

-- The blocks a grenade exploding at (x, y, z) (meters) removes, at 0.5 m resolution: a rough,
-- lumpy ball about 3 m across (see `combat/grenades`), different for every `seed` and the same
-- for the same seed.
function Building.craterBlocks(x: number, y: number, z: number, seed: number): { Cell }
	local inner, outer, lump = Building.CRATER_INNER, Building.CRATER_OUTER, Building.CRATER_LUMP
	local blocks = {}
	for bz = math.floor((z - outer) / BLOCK), math.floor((z + outer) / BLOCK) do
		for by = math.floor((y - outer) / BLOCK), math.floor((y + outer) / BLOCK) do
			for bx = math.floor((x - outer) / BLOCK), math.floor((x + outer) / BLOCK) do
				local dx, dy, dz = (bx + 0.5) * BLOCK - x, (by + 0.5) * BLOCK - y, (bz + 0.5) * BLOCK - z
				local d = math.sqrt(dx * dx + dy * dy + dz * dz)
				if d <= outer then
					-- Lumps: the distance counts up to LUMP more or less, per 1 m cell.
					local e = d * (1 + lump * (2 * noise(seed, bx // 2, by // 2, bz // 2, 1) - 1))
					local keep = (e - inner) / (outer - inner)
					if e <= inner or noise(seed, bx, by, bz, 2) > keep then
						table.insert(blocks, { bx, by, bz })
					end
				end
			end
		end
	end
	return blocks
end

-- Whether a block overlaps a box {minX, minY, minZ, maxX, maxY, maxZ} in meters.
function Building.blockOverlaps(x: number, y: number, z: number, box: { number }): boolean
	local lx, ly, lz = x * BLOCK, y * BLOCK, z * BLOCK
	return lx < box[4] and lx + BLOCK > box[1] and ly < box[5] and ly + BLOCK > box[2] and lz < box[6] and lz + BLOCK > box[3]
end

-- The empty block in front of the face a ray hit.
function Building.inFront(hit: Ray.BlockHit): (number, number, number)
	return hit.x + hit.nx, hit.y + hit.ny, hit.z + hit.nz
end

-- The blocks the next placement would fill when aiming at `hit`: the 1 m cube around the
-- position in front of the hit face (only empty or water blocks), or just that block when
-- `fine`.
function Building.placementCells(world: World.World, hit: Ray.BlockHit, fine: boolean): { Cell }
	local x, y, z = Building.inFront(hit)
	if fine then
		if world:isSolid(x, y, z) then
			return {}
		end
		return { { x, y, z } }
	end
	local cells = {}
	for _, c in Building.alignedCube(x, y, z) do
		if not world:isSolid(c[1], c[2], c[3]) then
			table.insert(cells, c)
		end
	end
	return cells
end

-- Why a placement would be refused, or nil if it is allowed. `bodies` are the boxes of
-- living players.
Building.REFUSED_EMPTY = "nothing to fill"
Building.REFUSED_BOUNDS = "outside the world"
Building.REFUSED_PLAYER = "a player is in the way"
Building.REFUSED_STOCK = "not enough blocks"

function Building.refusal(world: World.World, cells: { Cell }, units: number, bodies: { { number } }): string?
	if #cells == 0 then
		return Building.REFUSED_EMPTY
	end
	for _, c in cells do
		if world:checkEditable(c[1], c[2], c[3]) then
			return Building.REFUSED_BOUNDS
		end
		for _, box in bodies do
			if Building.blockOverlaps(c[1], c[2], c[3], box) then
				return Building.REFUSED_PLAYER
			end
		end
	end
	if #cells > units then
		return Building.REFUSED_STOCK
	end
	return nil
end

return Building
