--!strict
-- A fallen group as clients draw it (see `world/structural-collapse` "Falling animation" and
-- the `add-falling-blocks` design): the group's nodes merged into few boxes of one colour, and
-- the height it falls before it hits the ground. Pure Luau; `client/FallingBlocks` turns the
-- boxes into Parts.

local Block = require("./Block")
local World = require("./World")

local FallingPiece = {}

-- More boxes than this are merged again at a coarser size with averaged colours.
FallingPiece.MAX_BOXES = 300

-- A box in metres: minimum corner, size, and colour (0xRRGGBB).
export type Box = { x: number, y: number, z: number, sx: number, sy: number, sz: number, rgb: number }

-- Colour rounded to 5 bits per channel, so neighbouring noise colours merge.
local function round5(rgb: number): number
	return bit32.band(rgb, 0xF8F8F8)
end

local function colourOf(value: number, x: number, y: number, z: number, worldHeight: number): number
	if value == Block.DIRT then
		return Block.dirtColour(x, y, z, worldHeight)
	elseif Block.isSolid(value) then
		return Block.rgb(value)
	end
	return 0x7F7F7F
end

-- Merge occupied grid points (key → colour, keys from `key(x, y, z)`) into boxes of one
-- colour: runs along x, then rows along y, then slabs along z.
local function greedy(points: { [number]: number }, unit: number): { Box }
	local K = 4096
	local function key(x: number, y: number, z: number): number
		return x + K * (y + K * z)
	end
	local keys = {}
	for k in points do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		-- z, then y, then x (the key's order).
		return a < b
	end)
	local used: { [number]: boolean } = {}
	local boxes: { Box } = {}
	local function free(x: number, y: number, z: number, rgb: number): boolean
		local k = key(x, y, z)
		return points[k] == rgb and not used[k]
	end
	for _, k in keys do
		if used[k] then
			continue
		end
		local rgb = points[k]
		local x0, y0, z0 = k % K, (k // K) % K, k // (K * K)
		local x1 = x0
		while free(x1 + 1, y0, z0, rgb) do
			x1 += 1
		end
		local y1 = y0
		while true do
			local ok = true
			for x = x0, x1 do
				if not free(x, y1 + 1, z0, rgb) then
					ok = false
					break
				end
			end
			if not ok then
				break
			end
			y1 += 1
		end
		local z1 = z0
		while true do
			local ok = true
			for y = y0, y1 do
				for x = x0, x1 do
					if not free(x, y, z1 + 1, rgb) then
						ok = false
						break
					end
				end
				if not ok then
					break
				end
			end
			if not ok then
				break
			end
			z1 += 1
		end
		for z = z0, z1 do
			for y = y0, y1 do
				for x = x0, x1 do
					used[key(x, y, z)] = true
				end
			end
		end
		table.insert(boxes, {
			x = x0 * unit,
			y = y0 * unit,
			z = z0 * unit,
			sx = (x1 - x0 + 1) * unit,
			sy = (y1 - y0 + 1) * unit,
			sz = (z1 - z0 + 1) * unit,
			rgb = rgb,
		})
	end
	return boxes
end

-- Boxes for collapse entries ({x, y, z, size, before, after}, blocks). Whole cells are merged
-- on the 1 m grid and 0.5 m blocks on the 0.5 m grid; above MAX_BOXES, everything is merged
-- again on a coarser grid (2 m, 4 m, …) with the colours of its cells averaged.
function FallingPiece.boxes(entries: { { number } }, worldHeight: number, maxBoxes: number?): { Box }
	local limit = maxBoxes or FallingPiece.MAX_BOXES
	-- Coordinates relative to the group's minimum, so grid keys stay small.
	local mx, my, mz = math.huge, math.huge, math.huge
	for _, e in entries do
		mx, my, mz = math.min(mx, e[1]), math.min(my, e[2]), math.min(mz, e[3])
	end
	mx, my, mz = mx - mx % 2, my - my % 2, mz - mz % 2
	local K = 4096
	local cells: { [number]: number } = {}
	local blocks: { [number]: number } = {}
	for _, e in entries do
		local rgb = round5(colourOf(e[5], e[1], e[2], e[3], worldHeight))
		local x, y, z = e[1] - mx, e[2] - my, e[3] - mz
		if e[4] == 2 then
			cells[x // 2 + K * (y // 2 + K * (z // 2))] = rgb
		else
			blocks[x + K * (y + K * z)] = rgb
		end
	end
	local origin = { mx * 0.5, my * 0.5, mz * 0.5 }
	local boxes = greedy(cells, 1)
	for _, b in greedy(blocks, 0.5) do
		table.insert(boxes, b)
	end
	-- Coarser grids: average every cell and block into cubes of `size` metres.
	local size = 2
	while #boxes > limit and size <= 64 do
		local sums: { [number]: { number } } = {}
		local function add(x: number, y: number, z: number, rgb: number, weight: number)
			local k = x // size + K * (y // size + K * (z // size))
			local s = sums[k]
			if not s then
				s = { 0, 0, 0, 0 }
				sums[k] = s
			end
			s[1] += bit32.rshift(rgb, 16) * weight
			s[2] += bit32.band(bit32.rshift(rgb, 8), 0xFF) * weight
			s[3] += bit32.band(rgb, 0xFF) * weight
			s[4] += weight
		end
		for k, rgb in cells do
			add(k % K, (k // K) % K, k // (K * K), rgb, 8)
		end
		for k, rgb in blocks do
			add((k % K) * 0.5, ((k // K) % K) * 0.5, (k // (K * K)) * 0.5, rgb, 1)
		end
		local coarse: { [number]: number } = {}
		for k, s in sums do
			local r, g, b = s[1] / s[4], s[2] / s[4], s[3] / s[4]
			coarse[k] = round5(bit32.lshift(math.floor(r + 0.5), 16) + bit32.lshift(math.floor(g + 0.5), 8) + math.floor(b + 0.5))
		end
		boxes = greedy(coarse, size)
		size *= 2
	end
	for _, b in boxes do
		b.x += origin[1]
		b.y += origin[2]
		b.z += origin[3]
	end
	return boxes
end

-- How far (m) the group falls in `world` (where it was already removed): the smallest gap
-- between the lowest block of each of its columns and the ground below it.
function FallingPiece.dropHeight(world: World.World, entries: { { number } }): number
	local lowest: { [number]: number } = {}
	local K = 65536
	for _, e in entries do
		local s = e[4]
		for dy = 0, s - 1 do
			for dx = 0, s - 1 do
				local k = e[1] + dx + K * (e[2] + dy)
				local z = lowest[k]
				if z == nil or e[3] < z then
					lowest[k] = e[3]
				end
			end
		end
	end
	local drop = math.huge
	for k, z in lowest do
		local x, y = k % K, k // K
		local gap = 0
		local below = z - 1
		while below >= 0 and gap < drop and not world:isSolid(x, y, below) do
			below -= 1
			gap += 1
		end
		drop = math.min(drop, gap)
	end
	return if drop == math.huge then 0 else drop * 0.5
end

return FallingPiece
