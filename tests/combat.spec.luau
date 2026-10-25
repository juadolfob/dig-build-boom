--!strict
-- Raycasts and hit zones, building geometry, grenade flight and damage.

local Block = require("../src/shared/Block")
local Building = require("../src/shared/Building")
local Grenade = require("../src/shared/Grenade")
local Ray = require("../src/shared/Ray")
local World = require("../src/shared/World")
local check = require("./lib/check")

local function worldWithWall(): World.World
	local w = World.new(64, 64, 64)
	for y = 0, 63 do
		for z = 2, 19 do
			w:setRaw(40, y, z, Block.DIRT) -- wall face at x = 20 m
		end
	end
	return w
end

local function flat(): World.World
	local w = World.new(256, 256, 64)
	for x = 0, 255 do
		for y = 0, 255 do
			w:setRaw(x, y, 2, Block.DIRT)
			w:setRaw(x, y, 3, Block.DIRT)
		end
	end
	return w
end

return function(test)
	test("ray hits a wall face", function()
		local hit = Ray.castBlocks(worldWithWall(), 10, 10, 5, 1, 0, 0, 50)
		check.truthy(hit)
		local h = hit :: Ray.BlockHit
		check.eq(h.x, 40)
		check.eq(h.y, 20)
		check.eq(h.z, 10)
		check.eq(h.nx, -1)
		check.near(h.distance, 10, 1e-9)
		local fx = Building.inFront(h)
		check.eq(fx, 39)
	end)

	test("ray out of range", function()
		check.eq(Ray.castBlocks(worldWithWall(), 10, 10, 5, 1, 0, 0, 9), nil)
	end)

	test("diagonal ray finds the floor", function()
		local d = 1 / math.sqrt(2)
		local hit = Ray.castBlocks(World.new(64, 64, 64), 5, 5, 5, d, 0, -d, 20) :: Ray.BlockHit
		check.eq(hit.z, 1)
		check.eq(hit.nz, 1)
	end)

	test("a wall stops a target behind it; the nearest target wins", function()
		local w = worldWithWall()
		local behind = { id = 1, min = { 21, 9.5, 4 }, max = { 22, 10.5, 7 } }
		local hit = Ray.firstHit(w, { 10, 10, 5 }, { 1, 0, 0 }, 128, { behind })
		check.truthy(hit and hit.block ~= nil)
		local open = World.new(64, 64, 64)
		local near = { id = 1, min = { 12, 9.5, 4 }, max = { 13, 10.5, 7 } }
		local far = { id = 2, min = { 15, 9.5, 4 }, max = { 16, 10.5, 7 } }
		local hit2 = Ray.firstHit(open, { 10, 10, 5 }, { 1, 0, 0 }, 128, { far, near })
		check.eq(hit2 and hit2.target, 1)
	end)

	test("hit zones of a standing player", function()
		local function zone(from: { number }, at: { number }): number
			local d = { at[1] - from[1], at[2] - from[2], at[3] - from[3] }
			local len = math.sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2)
			d = { d[1] / len, d[2] / len, d[3] / len }
			local t = Ray.rayBox(from, d, { -0.45, -0.45, 0 }, { 0.45, 0.45, 2.7 }) :: number
			local point = { from[1] + d[1] * t, from[2] + d[2] * t, from[3] + d[3] * t }
			return Ray.hitZone({ 0, 0, 0 }, 2.7, 0, from, d, point)
		end
		check.eq(zone({ -10, 0, 2.3 }, { 0, 0, 2.3 }), Ray.HEAD)
		check.eq(zone({ -10, -0.4, 1.5 }, { 0, -0.4, 1.5 }), Ray.ARMS)
		check.eq(zone({ -10, 0.1, 1.5 }, { 0, 0.1, 1.5 }), Ray.TORSO)
		check.eq(zone({ -10, 0, 0.5 }, { 0, 0, 0.5 }), Ray.LEGS)
		check.eq(zone({ -10, 0.42, 2.3 }, { 0, 0.42, 2.3 }), Ray.TORSO, "beside the head")
	end)

	test("aligned 1 m cube", function()
		local cube = Building.alignedCube(5, 8, 9)
		check.eq(#cube, 8)
		for _, c in cube do
			check.between(c[1], 4, 5)
			check.between(c[2], 8, 9)
			check.between(c[3], 8, 9)
		end
	end)

	test("placement: completing a partly filled 1 m cube fills only the empty blocks", function()
		local w = World.new(64, 64, 32)
		w:setRaw(10, 10, 4, Block.solid(0xFF0000))
		w:setRaw(11, 10, 4, Block.solid(0xFF0000))
		w:setRaw(10, 11, 4, Block.solid(0xFF0000))
		-- Aim at the floor top (z = 1) from above, in front is z = 2... use a fake hit below.
		local hit: Ray.BlockHit = { x = 10, y = 10, z = 3, nx = 0, ny = 0, nz = 1, distance = 1 }
		w:setRaw(10, 10, 3, Block.DIRT)
		local cells = Building.placementCells(w, hit, false)
		check.eq(#cells, 5)
		local fine = Building.placementCells(w, { x = 12, y = 12, z = 1, nx = 0, ny = 0, nz = 1, distance = 1 }, true)
		check.eq(#fine, 1)
	end)

	test("placement refusals", function()
		local w = World.new(64, 64, 32)
		local cells = { { 10, 10, 4 } }
		check.eq(Building.refusal(w, cells, 0, {}), Building.REFUSED_STOCK)
		check.eq(Building.refusal(w, cells, 8, { { 4.8, 4.8, 2, 5.6, 5.6, 4.7 } }), Building.REFUSED_PLAYER)
		check.eq(Building.refusal(w, { { 10, 10, 1 } }, 8, {}), Building.REFUSED_BOUNDS)
		check.eq(Building.refusal(w, cells, 8, {}), nil)
	end)

	test("grenade crater: rough at 0.5 m, solid core, nothing past 2.25 m, about 3 m across", function()
		local x, y, z = 10.3, 20.7, 5.2
		local total = 0
		for seed = 1, 20 do
			local blocks = Building.craterBlocks(x, y, z, seed)
			total += #blocks
			local removed: { [number]: boolean } = {}
			local cellCounts: { [number]: number } = {}
			for _, b in blocks do
				local d = math.sqrt(((b[1] + 0.5) * 0.5 - x) ^ 2 + ((b[2] + 0.5) * 0.5 - y) ^ 2 + ((b[3] + 0.5) * 0.5 - z) ^ 2)
				check.truthy(d <= Building.CRATER_OUTER, "nothing past the outer radius")
				removed[b[1] + 1000 * (b[2] + 1000 * b[3])] = true
				local cell = b[1] // 2 + 1000 * (b[2] // 2 + 1000 * (b[3] // 2))
				cellCounts[cell] = (cellCounts[cell] or 0) + 1
			end
			-- Every block whose centre is well inside the core is gone.
			local core = Building.CRATER_INNER / (1 + Building.CRATER_LUMP)
			for bz = 0, 30 do
				for by = 30, 50 do
					for bx = 10, 30 do
						local d = math.sqrt(((bx + 0.5) * 0.5 - x) ^ 2 + ((by + 0.5) * 0.5 - y) ^ 2 + ((bz + 0.5) * 0.5 - z) ^ 2)
						if d < core then
							check.truthy(removed[bx + 1000 * (by + 1000 * bz)], "core block removed")
						end
					end
				end
			end
			-- Rough at 0.5 m: some 1 m cells are only partly removed.
			local partial = 0
			for _, n in cellCounts do
				if n < 8 then
					partial += 1
				end
			end
			check.truthy(partial > 10, `{partial} partly removed cells`)
		end
		-- About as much as AoS's 27 m³ (216 blocks) on average.
		check.between(total / 20, 170, 240, "average blocks per crater")
	end)

	test("grenade craters differ from one grenade to the next, and repeat for the same one", function()
		local a = Building.craterBlocks(10, 10, 10, 1)
		local b = Building.craterBlocks(10, 10, 10, 2)
		local again = Building.craterBlocks(10, 10, 10, 1)
		local function key(list: { { number } }): string
			local parts = {}
			for _, c in list do
				table.insert(parts, `{c[1]},{c[2]},{c[3]}`)
			end
			table.sort(parts)
			return table.concat(parts, ";")
		end
		check.truthy(key(a) ~= key(b), "different grenades, different craters")
		check.eq(key(a), key(again), "same grenade, same crater")
	end)

	test("grenade bounces off the ground at 0.36 of its speed", function()
		local w = flat()
		local g = Grenade.new(1, 1, 0, { 10, 10, 2.05 }, { 0, 0, -10 }, 180)
		local bounced = Grenade.step(w, g, 1 / 60)
		check.truthy(bounced)
		check.near(g.vz, (10 + 32 / 60) * 0.36, 1e-9)
	end)

	test("grenade range: 45° throw lands 28–36 m away", function()
		local w = flat()
		local s = 32 / math.sqrt(2)
		local g = Grenade.new(1, 1, 0, { 20, 64, 2.0 + 2.25 }, { s, 0, s }, 600)
		for _ = 1, 600 do
			if Grenade.step(w, g, 1 / 60) then
				break
			end
		end
		check.between(g.x - 20, 28, 36, "range")
	end)

	test("grenade damage: close kills, 10 m hurts 41, walls protect, 16 m is safe", function()
		local w = flat()
		local g = Grenade.new(1, 1, 0, { 50, 50, 3 }, { 0, 0, 0 }, 0)
		check.eq(Grenade.damageAt(w, g, { 53, 50, 3 }), 100)
		check.eq(Grenade.damageAt(w, g, { 60, 50, 3 }), 41)
		check.eq(Grenade.damageAt(w, g, { 50, 50, 3 }), 100, "zero distance")
		check.eq(Grenade.damageAt(w, g, { 66, 50, 3 }), 0, "16 m")
		for y = 0, 255 do
			for z = 4, 12 do
				w:setRaw(103, y, z, Block.DIRT) -- wall at x = 51.5 m
			end
		end
		check.eq(Grenade.damageAt(w, g, { 52, 50, 3 }), 0, "behind a wall")
	end)
end
