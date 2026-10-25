--!strict
--!native
-- The top surface of the world as boxes, for drawing distant terrain cheaply (see the
-- `fit-mesh-budget` design). Each 2 m cell of a 16 m chunk column becomes a box:
-- - its top is the highest of its four 1 m columns, coloured like that column's top block
--   (rounded to 4 bits per channel; the bare floor is the sea);
-- - it reaches down to the lowest neighbouring top, so steps and cliffs show their sides, but
--   no further than the solid run under its top, so a bridge deck stays a deck.
-- Neighbouring cells with the same top, bottom and colour merge into rectangles.

local Block = require("./Block")
local World = require("./World")

local TopSurface = {}

-- Metres per cell, and colour bits kept per channel.
TopSurface.CELL = 2
TopSurface.COLOUR_BITS = 4
TopSurface.SEA_COLOUR = 0x2E6EA8
-- Thinnest box (m), so flat ground still has a top face.
TopSurface.MIN_THICKNESS = 0.5

-- A box in metres: x0..x1 × y0..y1 × bottom..top, colour 0xRRGGBB.
export type Box = { x0: number, y0: number, x1: number, y1: number, bottom: number, top: number, rgb: number }

local function quantise(rgb: number): number
	local mask = bit32.band(bit32.lshift(0xFF, 8 - TopSurface.COLOUR_BITS), 0xFF)
	local m = mask * 65536 + mask * 256 + mask
	local q = bit32.band(rgb, m)
	-- Centre each step so rounding doesn't darken everything.
	local half = bit32.rshift(bit32.band(bit32.bnot(mask), 0xFF) + 1, 1)
	return q + half * 65536 + half * 256 + half
end

-- Boxes for chunk column (ccx, ccy) (16 m units). Columns in unloaded regions are skipped.
function TopSurface.columnBoxes(world: World.World, ccx: number, ccy: number): { Box }
	local cell = TopSurface.CELL
	local n = 16 // cell
	local x0, y0 = ccx * 16, ccy * 16
	-- 1 m column tops (block z of the top block, or -1) for the column plus a 1 m border.
	local side = 18
	local tops = table.create(side * side, -1)
	local values = table.create(side * side, 0)
	for j = 0, side - 1 do
		for i = 0, side - 1 do
			local mx, my = x0 + i - 1, y0 + j - 1
			if mx >= 0 and my >= 0 and mx < world.cellsX and my < world.cellsY then
				local z, value = world:topBlock(mx * 2, my * 2)
				tops[i + side * j + 1] = z
				values[i + side * j + 1] = value
			end
		end
	end
	local function topAt(i: number, j: number): number
		return tops[(i + 1) + side * (j + 1) + 1]
	end

	-- Per cell: top and bottom in blocks, and colour; -1 top for empty cells.
	local cellTop = table.create(n * n, -1)
	local cellBottom = table.create(n * n, 0)
	local cellColour = table.create(n * n, 0)
	for j = 0, n - 1 do
		for i = 0, n - 1 do
			-- The highest of the cell's columns.
			local best, bi, bj = -1, 0, 0
			for dj = 0, cell - 1 do
				for di = 0, cell - 1 do
					local z = topAt(i * cell + di, j * cell + dj)
					if z > best then
						best, bi, bj = z, i * cell + di, j * cell + dj
					end
				end
			end
			if best < 0 then
				continue
			end
			local value = values[(bi + 1) + side * (bj + 1) + 1]
			local rgb
			if best < World.FLOOR_LAYERS then
				rgb = TopSurface.SEA_COLOUR
			elseif value == Block.DIRT then
				rgb = Block.dirtColour((x0 + bi) * 2, (y0 + bj) * 2, best, world.sizeZ)
			else
				rgb = Block.rgb(value)
			end
			-- Lowest top among the cell's columns and the ring around it.
			local low = best
			for dj = -1, cell do
				for di = -1, cell do
					local z = topAt(i * cell + di, j * cell + dj)
					if z >= 0 and z < low then
						low = z
					end
				end
			end
			-- Down to that level, but not past the bottom of the solid run under the top.
			local bottom = low + 1
			local bx, by = (x0 + bi) * 2, (y0 + bj) * 2
			for z = best - 1, low + 1, -1 do
				if not world:isSolid(bx, by, z) then
					bottom = z + 1
					break
				end
			end
			local topBlocks = best + 1
			bottom = math.min(bottom, topBlocks - TopSurface.MIN_THICKNESS * 2)
			local k = i + n * j + 1
			cellTop[k] = topBlocks
			cellBottom[k] = bottom
			cellColour[k] = quantise(rgb)
		end
	end

	-- Merge equal cells into rectangles: along x first, then rows along y.
	local boxes: { Box } = {}
	local used = table.create(n * n, false)
	local function same(a: number, b: number): boolean
		return cellTop[a] == cellTop[b] and cellBottom[a] == cellBottom[b] and cellColour[a] == cellColour[b]
	end
	for j = 0, n - 1 do
		for i = 0, n - 1 do
			local k = i + n * j + 1
			if used[k] or cellTop[k] < 0 then
				continue
			end
			local w = 1
			while i + w < n and not used[k + w] and same(k, k + w) do
				w += 1
			end
			local h = 1
			while j + h < n do
				local row = true
				for di = 0, w - 1 do
					local kk = k + di + n * h
					if used[kk] or not same(k, kk) then
						row = false
						break
					end
				end
				if not row then
					break
				end
				h += 1
			end
			for dj = 0, h - 1 do
				for di = 0, w - 1 do
					used[k + di + n * dj] = true
				end
			end
			table.insert(boxes, {
				x0 = x0 + i * cell,
				y0 = y0 + j * cell,
				x1 = x0 + (i + w) * cell,
				y1 = y0 + (j + h) * cell,
				bottom = cellBottom[k] * 0.5,
				top = cellTop[k] * 0.5,
				rgb = cellColour[k],
			})
		end
	end
	return boxes
end

return TopSurface
