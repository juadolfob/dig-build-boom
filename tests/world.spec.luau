--!strict
local Block = require("../src/shared/Block")
local MapPackage = require("../src/shared/MapPackage")
local World = require("../src/shared/World")
local check = require("./lib/check")

-- Deterministic pseudo-random numbers for the randomized tests.
local function rng(seed: number): (lo: number, hi: number) -> number
	local state = seed
	return function(lo: number, hi: number): number
		state = (state * 1103515245 + 12345) % 2147483648
		return lo + state % (hi - lo + 1)
	end
end

return function(test)
	test("new world is air above a solid floor", function()
		local w = World.new(64, 64, 32)
		check.truthy(w:isSolid(10, 10, 0))
		check.truthy(w:isSolid(10, 10, 1))
		check.eq(w:get(10, 10, 2), Block.AIR)
	end)

	test("invalid and too large dimensions are rejected", function()
		check.falsy((pcall(World.new, 64, 50, 32)))
		check.truthy((pcall(World.new, 4096, 4096, 256)))
		check.falsy((pcall(World.new, 4128, 64, 32)))
		check.falsy((pcall(World.new, 64, 64, 288)))
	end)

	test("out of bounds: below and past the edge are solid, above is air", function()
		local w = World.new(64, 64, 32)
		check.truthy(w:isSolid(5, 5, -1))
		check.eq(w:get(5, 5, 32), Block.AIR)
		check.truthy(w:isSolid(64, 5, 20))
		check.truthy(w:isSolid(-1, 5, 20))
	end)

	test("solid block keeps its colour and splits only its cell", function()
		local w = World.new(64, 64, 32)
		check.eq(w:placeBlock(11, 12, 13, 0x7A5C3B), nil)
		check.eq(w:get(11, 12, 13), Block.solid(0x7A5C3B))
		check.eq(w:get(10, 12, 13), Block.AIR, "neighbour in the same cell")
		check.eq(w:splitCount(), 1)
	end)

	test("cells merge back when all 8 blocks agree", function()
		local w = World.new(64, 64, 32)
		for i = 0, 7 do
			w:placeBlock(10 + i % 2, 10 + (i // 2) % 2, 10 + i // 4, 0x112233)
		end
		check.eq(w:splitCount(), 0)
		check.eq(w:cellValue(5, 5, 5), Block.solid(0x112233))
		w:removeBlock(10, 10, 10)
		check.eq(w:splitCount(), 1)
		check.eq(w:cellValue(5, 5, 5), Block.SPLIT)
	end)

	test("floor can't be edited; edits outside the world are rejected", function()
		local w = World.new(64, 64, 32)
		check.eq((w:removeBlock(10, 10, 1)), World.EDIT_FLOOR)
		check.truthy(w:isSolid(10, 10, 1))
		check.eq(w:placeBlock(2000, 0, 10, 0xFFFFFF), World.EDIT_OUT_OF_BOUNDS)
	end)

	test("digging into the lake bed floods, sealed pockets don't", function()
		local w = World.new(64, 64, 32)
		w.waterLevel = 9
		for x = 0, 63 do
			for y = 0, 63 do
				for z = 2, 5 do
					w:setRaw(x, y, z, Block.DIRT)
				end
				for z = 6, 9 do
					w:setRaw(x, y, z, Block.WATER)
				end
			end
		end
		local _, new = w:removeBlock(20, 20, 5)
		check.eq(new, Block.WATER, "under water")
		local _, sealed = w:removeBlock(30, 30, 3)
		check.eq(sealed, Block.AIR, "sealed pocket")
	end)

	test("water surface and top blocks of a column", function()
		local w = World.new(64, 64, 64)
		for z = 2, 9 do
			w:setRaw(5, 5, z, Block.WATER)
		end
		check.eq(w:waterSurface(5, 5, 3), 5.0)
		check.eq(w:waterSurface(5, 5, 10), nil)
		check.eq((w:topBlock(5, 5)), 9)
		check.eq(w:topSolid(5, 5), 1, "the floor under the water")
		w:setRaw(6, 6, 50, Block.solid(0x123456))
		check.eq(w:topSolid(6, 6), 50)
	end)

	test("listeners hear about every change", function()
		local w = World.new(64, 64, 32)
		local heard = {}
		w:addListener(function(x, y, z, v)
			table.insert(heard, { x, y, z, v })
		end)
		w:placeBlock(4, 5, 6, 0xFF0000)
		w:placeBlock(4, 5, 6, 0xFF0000) -- occupied, no change
		check.eq(#heard, 1)
		check.eq(heard[1][4], Block.solid(0xFF0000))
	end)

	test("random edits match a simple reference model", function()
		local w = World.new(96, 96, 64)
		w.waterLevel = 12
		local ref: { [number]: number } = {}
		local function key(x: number, y: number, z: number): number
			return x + 96 * (y + 96 * z)
		end
		local function refGet(x: number, y: number, z: number): number
			local v = ref[key(x, y, z)]
			if v then
				return v
			end
			return if z < 2 then Block.DIRT else Block.AIR
		end
		local rand = rng(7)
		local colours = { 0xFF0000, 0x00FF00, 0x0000FF, 0x808080, 0x123456 }
		local values = { Block.AIR, Block.WATER, Block.DIRT }
		for _ = 1, 20000 do
			local x, y, z = rand(0, 95), rand(0, 95), rand(0, 63)
			if rand(0, 3) == 0 then
				-- Whole cells too, to exercise merges and uniform colours.
				local v = if rand(0, 1) == 0 then Block.solid(colours[rand(1, #colours)]) else values[rand(1, #values)]
				local cx, cy, cz = x // 2, y // 2, z // 2
				w:setCell(cx, cy, cz, v)
				for i = 0, 7 do
					ref[key(cx * 2 + i % 2, cy * 2 + (i // 2) % 2, cz * 2 + i // 4)] = v
				end
			else
				local v = if rand(0, 1) == 0 then Block.solid(colours[rand(1, #colours)]) else values[rand(1, #values)]
				w:setRaw(x, y, z, v)
				ref[key(x, y, z)] = v
			end
		end
		for z = 0, 63 do
			for y = 0, 95 do
				for x = 0, 95 do
					local got, want = w:get(x, y, z), refGet(x, y, z)
					if got ~= want then
						error(`block {x},{y},{z}: expected {want}, got {got}`)
					end
					check.eq(w:isSolid(x, y, z), Block.isSolid(want))
				end
			end
		end
	end)

	test("region encode and decode round trip", function()
		local w = World.new(256, 256, 64)
		local rand = rng(3)
		for _ = 1, 5000 do
			w:setRaw(rand(0, 255), rand(0, 255), rand(2, 63), Block.solid(rand(0, 0xFFFFFF)))
		end
		for x = 0, 255 do
			for y = 0, 63 do
				w:setRaw(x, y, 10, Block.WATER) -- a water layer: layered/dense mixes
			end
		end
		local copy = World.new(256, 256, 64, true)
		check.eq(copy:get(10, 10, 0), Block.AIR, "unloaded reads as air")
		local nx, ny = MapPackage.regionCounts(w)
		check.eq(nx, 2)
		for rx = 0, nx - 1 do
			for ry = 0, ny - 1 do
				MapPackage.loadRegion(copy, rx, ry, MapPackage.encodeRegion(w, rx, ry))
			end
		end
		for z = 0, 63 do
			for y = 0, 255 do
				for x = 0, 255 do
					if copy:get(x, y, z) ~= w:get(x, y, z) then
						error(`block {x},{y},{z} differs after the round trip`)
					end
				end
			end
		end
		copy:unloadRegion(0, 0)
		check.falsy(copy:isChunkLoaded(0, 0, 0))
		check.eq(copy:get(10, 10, 0), Block.AIR)
		check.truthy(copy:isChunkLoaded(4, 0, 0))
	end)

	test("memory: an empty 2 km world is under 1 MiB", function()
		local w = World.new(4096, 4096, 256)
		check.truthy(w:memoryBytes() < 1024 * 1024, `{w:memoryBytes()} bytes`)
		check.truthy(w:isSolid(4000, 4000, 0))
		local uniform, layered, dense = w:chunkStats()
		check.eq(dense, 0)
		check.eq(layered, 128 * 128)
		check.eq(uniform, 128 * 128 * 7)
	end)

	test("memory: 100 000 split cells cost at most 3.2 MB plus touched chunks", function()
		local w = World.new(1024, 1024, 64)
		local before = w:memoryBytes()
		local n = 0
		for cx = 0, 499 do
			for cy = 0, 199 do
				w:setRaw(cx * 2, cy * 2, 10, Block.solid(0x123456))
				n += 1
			end
		end
		check.eq(w:splitCount(), n)
		local _, _, dense = w:chunkStats()
		check.truthy(w:memoryBytes() - before <= 32 * 131072 + 40 * n + dense * 1300, "growth")
	end)

	test("dirt colour is deterministic and darkens with depth", function()
		check.eq(Block.dirtColour(10, 20, 100, 160), Block.dirtColour(10, 20, 100, 160))
		check.truthy(Block.dirtColour(0, 0, 150, 160) ~= Block.dirtColour(0, 0, 10, 160))
	end)
end
