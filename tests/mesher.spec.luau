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

	test("the bare floor is drawn as the sea: flat water colour, no corner shading", function()
		local w = World.new(64, 64, 64)
		cube(w, 20, 20, 2, 0xFFFFFF) -- a 1 m block standing in the sea
		local q = Mesher.build(w, 0, 0, 0).opaque
		local sea = 0
		for i = 1, q.count do
			local o = (i - 1) * 12
			if q.dir[i] == 5 and q.pos[o + 3] == 1.0 then
				sea += 1
				for k = 0, 3 do
					local r, g, b = q.col[o + k * 3 + 1], q.col[o + k * 3 + 2], q.col[o + k * 3 + 3]
					check.near(r, 0x2E / 255, 0.002, "no darkening next to the block")
					check.near(g, 0x6E / 255, 0.002)
					check.near(b, 0xA8 / 255, 0.002)
				end
			end
		end
		check.truthy(sea > 0, "sea faces")
	end)

	-- Merging ----------------------------------------------------------------------------

	local function axisOf(v: { number }): number
		return if v[1] ~= 0 then 1 elseif v[2] ~= 0 then 2 else 3
	end

	-- The colour drawn at in-plane point (u, v) of face direction f and plane `plane`, as the
	-- renderer's two triangles interpolate it; nil if no quad covers the point.
	local function drawnColour(q: Mesher.Quads, f: number, plane: number, u: number, v: number): { number }?
		local face = Mesher.FACES[f]
		local na, ua, va = axisOf(face.n), axisOf(face.u), axisOf(face.v)
		for i = 1, q.count do
			if q.dir[i] ~= f then
				continue
			end
			local base = (i - 1) * 12
			if math.abs(q.pos[base + na] - plane) > 1e-9 then
				continue
			end
			local slots, slotOf = {}, {}
			local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge
			for k = 1, 4 do
				local o = base + (k - 1) * 3
				local su, sv = face.corners[k][1], face.corners[k][2]
				local slot = if su < 0 then (if sv < 0 then 1 else 4) else (if sv < 0 then 2 else 3)
				slots[slot] = { q.col[o + 1], q.col[o + 2], q.col[o + 3] }
				slotOf[k] = slot
				u0, u1 = math.min(u0, q.pos[o + ua]), math.max(u1, q.pos[o + ua])
				v0, v1 = math.min(v0, q.pos[o + va]), math.max(v1, q.pos[o + va])
			end
			if u > u0 and u < u1 and v > v0 and v < v1 then
				local a, b = (u - u0) / (u1 - u0), (v - v0) / (v1 - v0)
				local p00, p10, p11, p01 = slots[1], slots[2], slots[3], slots[4]
				-- The renderer splits along corners 1–3, or 2–4 when flipped.
				local d1 = if q.flip[i] then slotOf[2] else slotOf[1]
				local mainDiagonal = d1 == 1 or d1 == 3
				local out = {}
				for c = 1, 3 do
					if mainDiagonal then
						out[c] = if a >= b
							then p00[c] + a * (p10[c] - p00[c]) + b * (p11[c] - p10[c])
							else p00[c] + b * (p01[c] - p00[c]) + a * (p11[c] - p01[c])
					else
						out[c] = if a + b <= 1
							then p00[c] + a * (p10[c] - p00[c]) + b * (p01[c] - p00[c])
							else p11[c] + (1 - a) * (p01[c] - p11[c]) + (1 - b) * (p10[c] - p11[c])
					end
				end
				return out
			end
		end
		return nil
	end

	test("merging: a flat coloured slab is one quad on top", function()
		local w = World.new(64, 64, 64)
		-- Away from the world's edges, which count as solid and shade corners next to them.
		for cy = 2, 13 do
			for cx = 2, 13 do
				w:setCell(cx, cy, 3, Block.solid(0x808080))
			end
		end
		local raw = Mesher.build(w, 0, 0, 0).opaque
		local merged = Mesher.merge(raw)
		local tops = 0
		for i = 1, merged.count do
			if merged.dir[i] == 5 and merged.pos[(i - 1) * 12 + 3] == 4 then
				tops += 1
			end
		end
		check.eq(tops, 1)
		check.truthy(merged.count < raw.count / 10, `{merged.count} of {raw.count} quads`)
	end)

	test("merging never changes the colour drawn at any point", function()
		local w = World.new(64, 64, 64)
		local state = 12345
		local function rand(n: number): number
			state = (state * 1103515245 + 12345) % 2147483648
			return state % n
		end
		-- Terraces of a few colours, some 0.5 m detail and a cave: plenty of corner shading.
		local colours = { 0x808080, 0x808080, 0x9A7B5A, 0x5A8A3A }
		for cy = 0, 15 do
			for cx = 0, 15 do
				local h = 2 + (cx // 4 + cy // 5) % 4 + (if rand(9) == 0 then 1 else 0)
				for cz = 1, h do
					w:setCell(cx, cy, cz, Block.solid(colours[rand(#colours) + 1]))
				end
			end
		end
		for _ = 1, 60 do
			w:setRaw(rand(32), rand(32), 4 + rand(10), Block.solid(0xC04040))
		end
		for cx = 4, 9 do
			w:setCell(cx, 7, 2, Block.AIR)
		end
		local raw = Mesher.build(w, 0, 0, 0).opaque
		local merged = Mesher.merge(raw)
		check.truthy(merged.count < raw.count, `{merged.count} of {raw.count}`)
		-- Sample points inside every original quad.
		local checked = 0
		for i = 1, raw.count do
			local f = raw.dir[i]
			local face = Mesher.FACES[f]
			local na, ua, va = axisOf(face.n), axisOf(face.u), axisOf(face.v)
			local base = (i - 1) * 12
			local u0, v0, u1, v1 = math.huge, math.huge, -math.huge, -math.huge
			for k = 0, 3 do
				u0, u1 = math.min(u0, raw.pos[base + k * 3 + ua]), math.max(u1, raw.pos[base + k * 3 + ua])
				v0, v1 = math.min(v0, raw.pos[base + k * 3 + va]), math.max(v1, raw.pos[base + k * 3 + va])
			end
			for _, t in { { 0.5, 0.5 }, { 0.2, 0.7 }, { 0.8, 0.15 }, { 0.33, 0.9 } } do
				local u, v = u0 + (u1 - u0) * t[1], v0 + (v1 - v0) * t[2]
				local want = drawnColour(raw, f, raw.pos[base + na], u, v) :: { number }
				local got = drawnColour(merged, f, raw.pos[base + na], u, v)
				assert(got, `quad {i}: point not covered after merging`)
				for c = 1, 3 do
					if math.abs(got[c] - want[c]) > 1 / 255 then
						error(`quad {i} (dir {f}): colour {got[c]} instead of {want[c]}`)
					end
				end
				checked += 1
			end
		end
		check.truthy(checked > 1000, `{checked} points`)
	end)

	test("mesher: resting between steps gives the same mesh", function()
		local w = World.new(32, 32, 32)
		for cy = 0, 15 do
			for cx = 0, 15 do
				for cz = 0, 1 + (cx * 7 + cy * 3) % 5 do
					w:setCell(cx, cy, cz, Block.solid(if (cx + cy) % 3 == 0 then 0x80A040 else 0x807060))
				end
			end
		end
		w:setRaw(9, 9, 13, Block.solid(0xC04040))
		local whole = Mesher.merge(Mesher.build(w, 0, 0, 0).opaque)
		local rests = 0
		local thread = coroutine.create(function()
			local data = Mesher.build(w, 0, 0, 0, nil, nil, coroutine.yield)
			return Mesher.merge(data.opaque, coroutine.yield)
		end)
		local rested: any = nil
		while coroutine.status(thread) ~= "dead" do
			local ok, result = coroutine.resume(thread)
			assert(ok, tostring(result))
			rests += 1
			rested = result
		end
		check.truthy(rests > 100, `{rests} rests`)
		check.eq(rested.count, whole.count)
		for _, list in { "pos", "col", "dir", "flip" } do
			for i, v in whole[list] do
				check.eq(rested[list][i], v, `{list}[{i}]`)
			end
		end
	end)
end
