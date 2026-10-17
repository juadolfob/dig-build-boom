--!strict
-- Which blocks building, digging and explosions affect (see `tools/building`, `tools/spade`,
-- `combat/grenades`). Positions are block coordinates (0.5 m).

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

-- The blocks a grenade removes: the 27 one-meter cells (3 × 3 × 3 m) around the 1 m cell
-- containing the point (x, y, z) in meters.
function Building.craterBlocks(x: number, y: number, z: number): { Cell }
	local cx, cy, cz = math.floor(x), math.floor(y), math.floor(z)
	local cells = table.create(216)
	for k = cz - 1, cz + 1 do
		for j = cy - 1, cy + 1 do
			for i = cx - 1, cx + 1 do
				for b = 0, 7 do
					table.insert(cells, { i * 2 + b % 2, j * 2 + (b // 2) % 2, k * 2 + b // 4 })
				end
			end
		end
	end
	return cells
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
