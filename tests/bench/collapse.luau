--!strict
-- Benchmark: support checks after typical removals (see the `add-falling-blocks` design).
-- `lune run tests/bench/collapse`
local Block = require("../../src/shared/Block")
local Building = require("../../src/shared/Building")
local Collapse = require("../../src/shared/Collapse")
local World = require("../../src/shared/World")

local STONE = Block.solid(0x808080)

local function setup(sx: number, sy: number, sz: number): (World.World, Collapse.Collapse)
	local w = World.new(sx, sy, sz)
	local c = Collapse.new(w)
	w:addListener(function(x, y, z, value)
		if not Block.isSolid(value) then
			c:seedAround(x, y, z)
		end
	end)
	return w, c
end

local function cells(w: World.World, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, v: number)
	for cz = z0, z1 do
		for cy = y0, y1 do
			for cx = x0, x1 do
				w:setCell(cx, cy, cz, v)
			end
		end
	end
end

local function measure(name: string, c: Collapse.Collapse)
	local started = os.clock()
	local groups = c:run()
	local fallen = 0
	for _, g in groups do
		fallen += #g
	end
	print(
		string.format(
			"%-44s %6.2f ms  %6d steps  %d groups, %d nodes",
			name,
			(os.clock() - started) * 1000,
			c.steps,
			#groups,
			fallen
		)
	)
end

-- Grenade crater on 40 m of ground (uniform chunks below 32 m).
do
	local w, c = setup(256, 256, 128)
	for ccy = 0, 7 do
		for ccx = 0, 7 do
			for ccz = 0, 1 do
				w:setChunkUniform(w:chunkIndex(ccx, ccy, ccz), Block.DIRT)
			end
		end
	end
	cells(w, 0, 0, 32, 127, 127, 39, Block.DIRT)
	c.seeds = {}
	for _, b in Building.craterBlocks(64.0, 64.0, 40.0, 1) do
		if w:isSolid(b[1], b[2], b[3]) then
			w:removeBlock(b[1], b[2], b[3])
		end
	end
	measure("crater on 40 m of ground", c)
end

-- A hollow 8 m × 8 m tower, 60 m tall, cut loose at its foot.
do
	local w, c = setup(128, 128, 256)
	cells(w, 20, 20, 1, 27, 27, 60, STONE)
	cells(w, 21, 21, 2, 26, 26, 60, Block.AIR)
	c.seeds = {}
	cells(w, 20, 20, 1, 27, 27, 1, Block.AIR)
	measure("hollow 60 m tower cut at the foot (falls)", c)
end

-- A 200 m bridge deck on two end pillars: cutting one end, then the other.
do
	local w, c = setup(512, 64, 64)
	cells(w, 10, 10, 1, 11, 11, 9, STONE)
	cells(w, 210, 10, 1, 211, 11, 9, STONE)
	cells(w, 10, 10, 10, 211, 11, 10, STONE)
	c.seeds = {}
	cells(w, 12, 10, 10, 12, 11, 10, Block.AIR)
	measure("200 m bridge cut at one end (holds)", c)
	cells(w, 209, 10, 10, 209, 11, 10, Block.AIR)
	measure("200 m bridge cut at both ends (falls)", c)
end
