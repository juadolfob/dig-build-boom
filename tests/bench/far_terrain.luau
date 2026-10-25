--!strict
-- Experiment: how many boxes a stand-in for distant terrain needs, made of each 1 m (or 2 m)
-- column's top surface merged into rectangles of equal height and colour.
-- `lune run tests/bench/far_terrain maps/mesa`
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Base64 = require("../../src/shared/Base64")
local Block = require("../../src/shared/Block")
local MapPackage = require("../../src/shared/MapPackage")

local dir = process.args[1] or "maps/testbed"
local header = serde.decode("json", fs.readFile(`{dir}/header.txt`))
local world = MapPackage.load(header, function(name)
	return fs.readFile(`{dir}/{name}.txt`)
end, function(text)
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(Base64.decode(text))))
end)

-- Top of every 1 m column: height of its top block's top (blocks), and colour.
local cellsX, cellsY = world.cellsX, world.cellsY
local tops, colours = table.create(cellsX * cellsY, 0), table.create(cellsX * cellsY, 0)
local started = os.clock()
for cy = 0, cellsY - 1 do
	for cx = 0, cellsX - 1 do
		local z, value = world:topBlock(cx * 2, cy * 2)
		local i = cx + cellsX * cy + 1
		tops[i] = z + 1
		colours[i] = if z < 2 then 0x2E6EA8 elseif value == Block.DIRT then Block.dirtColour(cx * 2, cy * 2, z, world.sizeZ) else Block.rgb(value)
	end
end
print(string.format("column tops: %.2f s", os.clock() - started))

local function quantise(rgb: number, bits: number): number
	local step = 2 ^ (8 - bits)
	local r, g, b = rgb // 65536, (rgb // 256) % 256, rgb % 256
	return (r // step) * 65536 + (g // step) * 256 + b // step
end

-- Rectangles of one chunk column (16 m) with cells of `cell` metres.
local function rectangles(ccx: number, ccy: number, cell: number, bits: number): number
	local n = 16 // cell
	local key = table.create(n * n, 0)
	for j = 0, n - 1 do
		for i = 0, n - 1 do
			-- The highest of the cell's columns, coloured like it.
			local best, colour = -1, 0
			for dy = 0, cell - 1 do
				for dx = 0, cell - 1 do
					local idx = (ccx * 16 + i * cell + dx) + cellsX * (ccy * 16 + j * cell + dy) + 1
					if tops[idx] > best then
						best, colour = tops[idx], colours[idx]
					end
				end
			end
			key[i + n * j + 1] = best * 16777216 + quantise(colour, bits)
		end
	end
	local used = table.create(n * n, false)
	local count = 0
	for j = 0, n - 1 do
		for i = 0, n - 1 do
			local k = i + n * j + 1
			if not used[k] then
				local w = 1
				while i + w < n and not used[k + w] and key[k + w] == key[k] do
					w += 1
				end
				local h = 1
				while j + h < n do
					local ok = true
					for di = 0, w - 1 do
						local kk = k + di + n * h
						if used[kk] or key[kk] ~= key[k] then
							ok = false
							break
						end
					end
					if not ok then
						break
					end
					h += 1
				end
				for dj = 0, h - 1 do
					for di = 0, w - 1 do
						used[k + di + n * dj] = true
					end
				end
				count += 1
			end
		end
	end
	return count
end

local cx, cy = world.sizeX / 4, world.sizeY / 4
for _, option in { { 1, 8 }, { 1, 4 }, { 2, 4 }, { 2, 3 } } do
	local total, columns = 0, 0
	for ccx = 0, cellsX // 16 - 1 do
		for ccy = 0, cellsY // 16 - 1 do
			local dx = math.max(0, math.abs((ccx + 0.5) * 16 - cx) - 8)
			local dy = math.max(0, math.abs((ccy + 0.5) * 16 - cy) - 8)
			if math.sqrt(dx * dx + dy * dy) <= 110 then
				total += rectangles(ccx, ccy, option[1], option[2])
				columns += 1
			end
		end
	end
	print(
		string.format(
			"%s, %d m cells, %d-bit colours: %d boxes for the 110 m view (%d chunk columns, %.0f each)",
			header.name,
			option[1],
			option[2],
			total,
			columns,
			total / columns
		)
	)
end
