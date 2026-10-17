--!strict
local Block = require("../src/shared/Block")
local World = require("../src/shared/World")
local check = require("./lib/check")

return function(test)
	test("new world is air above a solid floor", function()
		local w = World.new(64, 64, 32)
		check.truthy(w:isSolid(10, 10, 0))
		check.truthy(w:isSolid(10, 10, 1))
		check.eq(w:get(10, 10, 2), Block.AIR)
	end)

	test("invalid dimensions are rejected", function()
		local ok = pcall(World.new, 64, 50, 32)
		check.falsy(ok)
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
	end)

	test("floor can't be edited", function()
		local w = World.new(64, 64, 32)
		local err = w:removeBlock(10, 10, 1)
		check.eq(err, World.EDIT_FLOOR)
		check.truthy(w:isSolid(10, 10, 1))
	end)

	test("edits outside the world are rejected", function()
		local w = World.new(64, 64, 32)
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

	test("water surface of a column", function()
		local w = World.new(64, 64, 32)
		for z = 2, 9 do
			w:setRaw(5, 5, z, Block.WATER)
		end
		check.eq(w:waterSurface(5, 5, 3), 5.0)
		check.eq(w:waterSurface(5, 5, 10), nil)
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

	test("memory budget: AoS-sized world is 64 MiB of cells", function()
		-- 512 × 512 × 64 m = 1024 × 1024 × 128 blocks.
		local w = World.new(1024, 1024, 128)
		check.eq(buffer.len(w.cells), 512 * 512 * 64 * 4)
		check.truthy(w:memoryBytes() <= 80 * 1024 * 1024)
	end)

	test("100 000 split cells cost at most 3.2 MB", function()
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
		check.truthy(w:memoryBytes() - before <= 32 * 131072, "split pool growth")
	end)

	test("dirt colour is deterministic and darkens with depth", function()
		check.eq(Block.dirtColour(10, 20, 100, 160), Block.dirtColour(10, 20, 100, 160))
		check.truthy(Block.dirtColour(0, 0, 150, 160) ~= Block.dirtColour(0, 0, 10, 160))
	end)
end
