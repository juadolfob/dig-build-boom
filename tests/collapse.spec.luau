--!strict
-- `world/structural-collapse`: the support check on its own, and falling blocks end to end.

local Block = require("../src/shared/Block")
local Collapse = require("../src/shared/Collapse")
local FallingPiece = require("../src/shared/FallingPiece")
local Tools = require("../src/shared/Tools")
local World = require("../src/shared/World")
local Harness = require("./lib/harness")
local check = require("./lib/check")

local STONE = Block.solid(0x808080)

-- A world whose removals seed a support checker, like the Match does.
local function setup(sx: number?, sy: number?, sz: number?): (World.World, Collapse.Collapse)
	local w = World.new(sx or 128, sy or 128, sz or 64)
	local c = Collapse.new(w)
	w:addListener(function(x, y, z, value)
		if not Block.isSolid(value) then
			c:seedAround(x, y, z)
		end
	end)
	return w, c
end

-- Fill cells [x0, x1] × [y0, y1] × [z0, z1] (1 m cells, inclusive).
local function cells(w: World.World, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, v: number)
	for cz = z0, z1 do
		for cy = y0, y1 do
			for cx = x0, x1 do
				w:setCell(cx, cy, cz, v)
			end
		end
	end
end

-- Remove the groups that fall, like the Match does; returns the number of cells and blocks.
local function fall(w: World.World, c: Collapse.Collapse, budget: number?): (number, number)
	local groups = c:run(budget)
	local carried = c.seeds
	local wholes, blocks = 0, 0
	for _, group in groups do
		for _, n in group do
			if n.size == 2 then
				wholes += 1
				w:setCell(n.x // 2, n.y // 2, n.z // 2, Block.AIR)
			else
				blocks += 1
				w:removeBlock(n.x, n.y, n.z)
			end
		end
	end
	-- The removals above only seed blocks that just fell; keep the checks carried over.
	c.seeds = carried
	return wholes, blocks
end

return function(test)
	test("cutting a bridge: one end holds it, cutting both drops the span", function()
		local w, c = setup()
		cells(w, 2, 2, 1, 3, 3, 7, STONE) -- west pillar
		cells(w, 12, 2, 1, 13, 3, 7, STONE) -- east pillar
		cells(w, 2, 2, 8, 13, 3, 8, STONE) -- deck
		c.seeds = {}
		cells(w, 4, 2, 8, 4, 3, 8, Block.AIR)
		check.eq((fall(w, c)), 0, "still held by the east pillar")
		cells(w, 11, 2, 8, 11, 3, 8, Block.AIR)
		check.eq((fall(w, c)), 12, "the 6 m × 2 m span falls")
		check.eq(w:cellValue(7, 2, 8), Block.AIR)
		check.eq(w:cellValue(12, 2, 8), STONE, "the deck on the pillars stays")
	end)

	test("floating block: a 3 m × 3 m platform falls when its only support goes", function()
		local w, c = setup()
		cells(w, 5, 5, 1, 5, 5, 5, STONE)
		cells(w, 4, 4, 6, 6, 6, 6, STONE)
		c.seeds = {}
		cells(w, 5, 5, 5, 5, 5, 5, Block.AIR)
		check.eq((fall(w, c)), 9)
		check.eq(w:cellValue(5, 5, 4), STONE, "the pillar below stays")
	end)

	test("digging under one corner of a tower leaves it standing", function()
		local w, c = setup()
		for _, corner in { { 10, 10 }, { 13, 10 }, { 10, 13 }, { 13, 13 } } do
			cells(w, corner[1], corner[2], 1, corner[1], corner[2], 5, STONE)
		end
		cells(w, 10, 10, 6, 13, 13, 6, STONE)
		cells(w, 10, 10, 7, 13, 10, 12, STONE)
		c.seeds = {}
		cells(w, 10, 10, 1, 10, 10, 5, Block.AIR)
		check.eq((fall(w, c)), 0)
		check.eq(w:cellValue(12, 10, 12), STONE)
	end)

	test("held by one 0.5 m block: the hanging wall falls when it goes", function()
		local w, c = setup()
		cells(w, 19, 20, 1, 19, 20, 8, STONE) -- column
		cells(w, 20, 20, 8, 20, 20, 8, STONE) -- overhanging ledge
		cells(w, 21, 20, 6, 21, 20, 7, STONE) -- 2 m wall below the hook
		w:setRaw(42, 40, 16, STONE) -- the 0.5 m hook: touches the ledge and the wall's top
		c.seeds = {}
		w:removeBlock(43, 41, 17) -- nothing there: no effect
		check.eq((fall(w, c)), 0)
		check.eq(w:cellValue(21, 20, 7), STONE, "hanging")
		w:removeBlock(42, 40, 16)
		check.eq((fall(w, c)), 2, "the wall falls")
		check.eq(w:cellValue(20, 20, 8), STONE, "the ledge stays")
	end)

	test("half-meter detail: a split cell can carry or drop a structure", function()
		local w, c = setup()
		cells(w, 30, 30, 1, 30, 30, 5, STONE)
		-- A cell of four 0.5 m blocks forming a ring on top of the pillar, then a slab on top.
		for _, b in { { 60, 60, 12 }, { 61, 60, 12 }, { 60, 61, 12 }, { 61, 61, 12 } } do
			w:setRaw(b[1], b[2], b[3], STONE)
		end
		w:setRaw(60, 60, 13, STONE)
		cells(w, 29, 29, 7, 31, 31, 7, STONE)
		c.seeds = {}
		w:removeBlock(61, 61, 12)
		w:removeBlock(60, 61, 12)
		check.eq((fall(w, c)), 0, "still carried through the remaining blocks")
		w:removeBlock(60, 60, 12)
		w:removeBlock(61, 60, 12)
		local wholes, blocks = fall(w, c)
		check.eq(wholes, 9, "the slab")
		check.eq(blocks, 1, "and the 0.5 m block under it")
	end)

	test("a huge loose group counts as supported", function()
		local w, c = setup(256, 256, 64)
		cells(w, 50, 50, 1, 50, 50, 9, STONE)
		cells(w, 0, 0, 10, 127, 127, 11, STONE) -- 32 768 cells
		c.seeds = {}
		cells(w, 50, 50, 9, 50, 50, 9, Block.AIR)
		local started = os.clock()
		check.eq((fall(w, c)), 0)
		check.truthy(c.tooBig >= 1)
		check.eq(w:cellValue(100, 100, 10), STONE)
		print(string.format("    too-big search: %.0f ms, %d steps", (os.clock() - started) * 1000, c.steps))
	end)

	test("a crater cutting several structures loose drops them all in one tick", function()
		local w, c = setup()
		for i = 0, 4 do
			local x = 5 + i * 10
			cells(w, x, 40, 1, x, 40, 4, STONE)
			cells(w, x - 1, 39, 5, x + 1, 41, 5, STONE)
		end
		c.seeds = {}
		for i = 0, 4 do
			cells(w, 5 + i * 10, 40, 4, 5 + i * 10, 40, 4, Block.AIR)
		end
		check.eq((fall(w, c)), 45, "five 3 m × 3 m platforms")
	end)

	test("budget: checks that don't fit wait for the next tick", function()
		local w, c = setup()
		cells(w, 5, 5, 1, 5, 5, 5, STONE)
		cells(w, 4, 4, 6, 6, 6, 6, STONE)
		c.seeds = {}
		cells(w, 5, 5, 5, 5, 5, 5, Block.AIR)
		check.eq((fall(w, c, 4)), 0, "not finished within 4 steps")
		check.truthy(#c.seeds > 0, "carried over")
		local groups = c:run()
		check.eq(#groups, 1)
		check.eq(#groups[1], 9)
	end)

	test("removing terrain is cheap: deep ground reaches the floor in a few steps", function()
		local w, c = setup(64, 64, 256)
		for ccz = 0, 5 do
			for ccy = 0, 1 do
				for ccx = 0, 1 do
					w:setChunkUniform(w:chunkIndex(ccx, ccy, ccz), Block.DIRT)
				end
			end
		end
		c.seeds = {}
		w:removeBlock(20, 20, 191) -- the surface of 96 m of ground
		check.eq((fall(w, c)), 0)
		check.truthy(c.steps < 100, `{c.steps} steps`)
	end)

	test("falling below the water level leaves water where it touched water", function()
		local w, c = setup()
		w.waterLevel = 9
		cells(w, 0, 0, 1, 63, 63, 4, Block.WATER)
		cells(w, 10, 10, 1, 10, 10, 5, STONE) -- pillar out of the water
		cells(w, 9, 9, 3, 11, 11, 3, STONE) -- a ring under water, held by the pillar
		c.seeds = {}
		w:setCell(10, 10, 2, Block.AIR) -- cut the pillar under the ring
		w:setCell(10, 10, 1, Block.WATER)
		local groups = c:run()
		check.eq(#groups, 1, "ring and the pillar above it")
		for _, n in groups[1] do
			for i = 0, (n.size == 2 and 7 or 0) do
				w:removeBlock(n.x + i % 2, n.y + (i // 2) % 2, n.z + i // 4)
			end
		end
		check.eq(w:get(18, 18, 6), Block.WATER, "under the water level next to water")
		check.eq(w:get(20, 20, 10), Block.AIR, "above the water level")
	end)

	test("falling piece: one colour makes one box; 5-bit colours merge", function()
		local entries = {}
		for cx = 0, 3 do
			for cy = 0, 2 do
				-- Two shades that differ below 5 bits per channel.
				local rgb = if (cx + cy) % 2 == 0 then 0x808080 else 0x838283
				table.insert(entries, { 20 + cx * 2, 40 + cy * 2, 10, 2, Block.solid(rgb), Block.AIR })
			end
		end
		local boxes = FallingPiece.boxes(entries, 64)
		check.eq(#boxes, 1)
		local b = boxes[1]
		check.eq(b.x, 10)
		check.eq(b.y, 20)
		check.eq(b.z, 5)
		check.eq(b.sx, 4)
		check.eq(b.sy, 3)
		check.eq(b.sz, 1)
		-- A 0.5 m block hanging under it is its own box.
		table.insert(entries, { 20, 40, 9, 1, Block.solid(0xFF0000), Block.AIR })
		check.eq(#FallingPiece.boxes(entries, 64), 2)
	end)

	test("falling piece: too many boxes are merged again on a coarser grid", function()
		local entries = {}
		for cx = 0, 19 do
			for cy = 0, 19 do
				local rgb = if (cx + cy) % 2 == 0 then 0x202020 else 0xE0E0E0 -- checkerboard
				table.insert(entries, { cx * 2, cy * 2, 20, 2, Block.solid(rgb), Block.AIR })
			end
		end
		check.eq(#FallingPiece.boxes(entries, 64, 1000), 400, "400 cells of alternating colour")
		local boxes = FallingPiece.boxes(entries, 64)
		check.truthy(#boxes <= FallingPiece.MAX_BOXES, `{#boxes} boxes`)
		local area = 0
		for _, b in boxes do
			area += b.sx * b.sy
		end
		check.eq(area, 400, "still covers the whole 20 m × 20 m piece")
	end)

	test("falling piece: drop height is the smallest gap below its columns", function()
		local w = World.new(64, 64, 64)
		w:setCell(10, 10, 3, STONE) -- a bump 3 m under one column (top at 4 m)
		local entries = {
			{ 20, 20, 16, 2, STONE, Block.AIR }, -- 8 m up, over the bump
			{ 22, 20, 16, 2, STONE, Block.AIR },
		}
		-- The floor's top is at 1 m: 7 m of air under the second cell, 4 m over the bump.
		check.eq(FallingPiece.dropHeight(w, entries), 4)
		w:setCell(10, 10, 3, Block.AIR)
		check.eq(FallingPiece.dropHeight(w, entries), 7)
	end)

	test("end to end: a dug pillar drops its platform for everyone, with no stock back", function()
		local h = Harness.new(3, function(w)
			cells(w, 25, 61, 2, 25, 61, 4, STONE) -- pillar
			cells(w, 25, 59, 5, 25, 63, 5, STONE) -- platform on top
		end)
		local a, b = h:duel()
		h:run(2.1)
		local alice = h.match.players[1]
		alice.body.x, alice.body.y = 22.5, 61.5
		h:run(0.2)
		alice.tools.blocks = 400
		a.session.tools.blocks = 400
		Harness.aim(a, { 25.1, 61.25, 2.5 })
		a.frame.tools.tool = Tools.SPADE
		h:run(0.6)
		a.frame.tools.primary = true
		h:run(0.25)
		a.frame.tools.primary = false
		h:run(0.3)
		check.eq(h.world:cellValue(25, 61, 2), Block.AIR, "the dug cube")
		check.eq(h.world:cellValue(25, 61, 3), Block.AIR, "the pillar above fell")
		check.eq(h.world:cellValue(25, 59, 5), Block.AIR, "the platform fell")
		check.eq(alice.tools.blocks, 408, "stock for the dug cube only")
		for _, client in { a, b } do
			check.eq(client.world:cellValue(25, 63, 5), Block.AIR, "the client's copy too")
			local collapses = client.session:takeCollapses()
			check.eq(#collapses, 1)
			check.eq(#collapses[1].entries, 7, "7 whole cells in one message")
			check.eq(collapses[1].entries[1][5], STONE, "with their colours")
		end
	end)
end
