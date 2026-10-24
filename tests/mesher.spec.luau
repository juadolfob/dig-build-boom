--!strict
-- `client/rendering` shading scenarios on the pure mesher.

local Block = require("../src/shared/Block")
local Mesher = require("../src/shared/Mesher")
local World = require("../src/shared/World")
local check = require("./lib/check")

-- Find the quad facing direction `dir` whose corners are all within the box (meters).
local function quadsFacing(q: Mesher.Quads, dir: number): { number }
	local out = {}
	for i = 1, q.count do
		if q.dir[i] == dir then
			table.insert(out, i)
		end
	end
	return out
end

local function corner(q: Mesher.Quads, quad: number, k: number): (number, number, number)
	local base = (quad - 1) * 12 + (k - 1) * 3
	return q.col[base + 1], q.col[base + 2], q.col[base + 3]
end

local function cube(w: World.World, x: number, y: number, z: number, rgb: number)
	for i = 0, 7 do
		w:setRaw(x + i % 2, y + (i // 2) % 2, z + i // 4, Block.solid(rgb))
	end
end

return function(test)
	test("a lone 1 m cube makes 6 one-meter quads", function()
		local w = World.new(64, 64, 64)
		cube(w, 10, 10, 40, 0xFFFFFF)
		local data = Mesher.build(w, 0, 0, 1)
		check.eq(data.opaque.count, 6)
		check.eq(data.water.count, 0)
	end)

	test("face shading: top is full brightness, +x is 75%", function()
		local w = World.new(64, 64, 64)
		cube(w, 10, 10, 40, 0xFFFFFF)
		local q = Mesher.build(w, 0, 0, 1).opaque
		local top = quadsFacing(q, 5)[1]
		for k = 1, 4 do
			local r, g, b = corner(q, top, k)
			check.near(r, 1, 1e-9)
			check.near(g, 1, 1e-9)
			check.near(b, 1, 1e-9)
		end
		local side = quadsFacing(q, 1)[1]
		check.near((corner(q, side, 3)), 0.75, 1e-9)
		local south = quadsFacing(q, 4)[1]
		check.near((corner(q, south, 3)), 0.875, 1e-9)
		local bottom = quadsFacing(q, 6)[1]
		check.near((corner(q, bottom, 1)), 0.5, 1e-9)
	end)

	test("corner shading: floor corners along a wall are darker", function()
		local w = World.new(64, 64, 64)
		for x = 0, 31 do
			for y = 0, 31 do
				w:setRaw(x, y, 2, Block.solid(0xFFFFFF))
				w:setRaw(x, y, 3, Block.solid(0xFFFFFF))
			end
		end
		for y = 0, 31 do
			for z = 4, 9 do
				w:setRaw(20, y, z, Block.solid(0xFFFFFF))
				w:setRaw(21, y, z, Block.solid(0xFFFFFF))
			end
		end
		local q = Mesher.build(w, 0, 0, 0).opaque
		-- Floor top quads: the one just west of the wall (x 9–10 m) vs one in the middle.
		local nearWall, open = nil, nil
		for _, i in quadsFacing(q, 5) do
			local x0 = q.pos[(i - 1) * 12 + 1]
			local y0 = q.pos[(i - 1) * 12 + 2]
			local z0 = q.pos[(i - 1) * 12 + 3]
			if z0 == 2 and y0 == 5 then
				if x0 == 9 then
					nearWall = i
				elseif x0 == 4 then
					open = i
				end
			end
		end
		check.truthy(nearWall and open, "found both quads")
		-- Corner 2 is (+x, −y): touching the wall.
		local dark = corner(q, nearWall :: number, 2)
		local light = corner(q, open :: number, 2)
		check.near(light, 1, 1e-9)
		-- Wall beside the corner (side) and diagonally (corner): two solid neighbours.
		check.near(dark, 0.5, 1e-9)
	end)

	test("sun shadow: a roof up and toward −y darkens the floor", function()
		local w = World.new(64, 64, 64)
		check.eq(Mesher.sunShade(w, 10, 20, 10), 1)
		w:setRaw(10, 18, 12, Block.solid(0xFFFFFF)) -- 1 m up and 1 m toward −y
		check.near(Mesher.sunShade(w, 10, 20, 10), (127 - 18) / 127, 1e-9)
	end)

	test("half-meter detail makes half-meter quads", function()
		local w = World.new(64, 64, 64)
		w:setRaw(10, 10, 40, Block.solid(0xFF0000))
		local q = Mesher.build(w, 0, 0, 1).opaque
		check.eq(q.count, 6)
		check.near(q.pos[4] - q.pos[1] + q.pos[5] - q.pos[2] + q.pos[6] - q.pos[3], 0.5, 1e-9)
	end)

	test("water: surface only against air, nothing between water blocks", function()
		local w = World.new(64, 64, 64)
		for x = 0, 63 do
			for y = 0, 63 do
				for z = 2, 5 do
					w:setRaw(x, y, z, Block.WATER)
				end
			end
		end
		local data = Mesher.build(w, 0, 0, 0)
		check.eq(data.water.count, 16 * 16, "one 1 m quad per column on top")
		check.eq(data.opaque.count, 16 * 16, "the lake bed is drawn under the water")
	end)

	test("damage darkens a block and splits its cell", function()
		local w = World.new(64, 64, 64)
		cube(w, 10, 10, 40, 0xFFFFFF)
		local q = Mesher.build(w, 0, 0, 1, function(x, y, z)
			return if x == 11 and y == 11 and z == 41 then 50 else 0
		end, function(cx, cy, cz)
			return cx == 5 and cy == 5 and cz == 20
		end).opaque
		check.eq(q.count, 24, "4 small quads per face")
		local darkest = 1
		for i = 1, q.count do
			if q.dir[i] == 5 then
				darkest = math.min(darkest, (corner(q, i, 1)))
			end
		end
		check.near(darkest, 0.7, 1e-9)
	end)

	test("uniform chunks: buried ones have no faces, exposed ones only outer faces", function()
		local w = World.new(64, 64, 128)
		-- Fill the bottom two chunk layers with dirt through whole-cell writes.
		for cz = 0, 31 do
			for cy = 0, 31 do
				for cx = 0, 31 do
					w:setCell(cx, cy, cz, Block.DIRT)
				end
			end
		end
		-- Edited chunks are dense; make them uniform, as a loaded package would have them.
		for ccy = 0, 1 do
			for ccx = 0, 1 do
				for ccz = 0, 1 do
					w:setChunkUniform(w:chunkIndex(ccx, ccy, ccz), Block.DIRT)
				end
			end
		end
		local _, _, dense = w:chunkStats()
		check.eq(dense, 0)
		check.eq(Mesher.build(w, 0, 0, 0).opaque.count, 0, "buried under dirt")
		local top = Mesher.build(w, 0, 0, 1)
		check.eq(top.opaque.count, 16 * 16, "one top face per cell under the air")
		for i = 1, top.opaque.count do
			check.eq(top.opaque.dir[i], 5, "faces up")
		end
		check.eq(Mesher.build(w, 0, 0, 2).opaque.count, 0, "empty air chunk")
	end)
end
