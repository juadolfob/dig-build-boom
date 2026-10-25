--!strict
-- Experiment: how many quads (2 triangles each) the view needs on a map, and what merging
-- faces exactly, or with flat shading and fewer colour bits far away, would save (see the
-- `fit-mesh-budget` design). `lune run tests/bench/merge_experiment maps/mesa`
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Base64 = require("../../src/shared/Base64")
local MapPackage = require("../../src/shared/MapPackage")
local Mesher = require("../../src/shared/Mesher")

local dir = process.args[1] or "maps/mesa"
local header = serde.decode("json", fs.readFile(`{dir}/header.txt`))
local world = MapPackage.load(header, function(name)
	return fs.readFile(`{dir}/{name}.txt`)
end, function(text)
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(Base64.decode(text))))
end)

local FACES = Mesher.FACES
local function axisOf(v: { number }): number
	return if v[1] ~= 0 then 1 elseif v[2] ~= 0 then 2 else 3
end

local function rgbAt(q: Mesher.Quads, i: number, k: number): number
	local o = (i - 1) * 12 + (k - 1) * 3
	return math.round(q.col[o + 1] * 255) * 65536 + math.round(q.col[o + 2] * 255) * 256 + math.round(q.col[o + 3] * 255)
end

-- Count quads after merging: flat faces into rectangles, faces whose shade only changes
-- across u (or v) into runs along u (or v).
local function quantise(rgb: number, bits: number): number
	if bits >= 8 then
		return rgb
	end
	local step = 2 ^ (8 - bits)
	local r, g, b = rgb // 65536, (rgb // 256) % 256, rgb % 256
	return (r // step) * 65536 + (g // step) * 256 + b // step
end

local function luma(rgb: number): number
	return (rgb // 65536) * 3 + ((rgb // 256) % 256) * 6 + rgb % 256
end

local function mergedCount(q: Mesher.Quads, flatShade: boolean?, bits: number?): number
	local groups: { [string]: { [number]: { number } } } = {}
	for i = 1, q.count do
		local f = q.dir[i]
		local face = FACES[f]
		local na, ua, va = axisOf(face.n), axisOf(face.u), axisOf(face.v)
		local c: { [number]: number } = {}
		local minU, minV, maxU, plane = math.huge, math.huge, -math.huge, 0
		for k = 1, 4 do
			local o = (i - 1) * 12 + (k - 1) * 3
			local p = { q.pos[o + 1], q.pos[o + 2], q.pos[o + 3] }
			local su, sv = face.corners[k][1], face.corners[k][2]
			c[(if su > 0 then 1 else 0) + (if sv > 0 then 2 else 0)] = rgbAt(q, i, k)
			minU, minV, maxU = math.min(minU, p[ua]), math.min(minV, p[va]), math.max(maxU, p[ua])
			plane = p[na]
		end
		if flatShade then
			local best = c[0]
			for k = 1, 3 do
				if luma(c[k]) > luma(best) then
					best = c[k]
				end
			end
			for k = 0, 3 do
				c[k] = best
			end
		end
		for k = 0, 3 do
			c[k] = quantise(c[k], bits or 8)
		end
		local s = maxU - minU
		local key = `{f}:{plane}:{s}`
		local g = groups[key]
		if not g then
			g = {}
			groups[key] = g
		end
		local iu, iv = math.round(minU / s), math.round(minV / s)
		g[iu + 1000 * iv] = { c[0], c[1], c[3], c[2] } -- (u0v0, u1v0, u1v1, u0v1)
	end
	local total = 0
	for _, g in groups do
		local used: { [number]: boolean } = {}
		local keys = {}
		for k in g do
			table.insert(keys, k)
		end
		table.sort(keys)
		local function flat(e: { number }): boolean
			return e[1] == e[2] and e[2] == e[3] and e[3] == e[4]
		end
		local function uUni(e: { number }): boolean
			return e[1] == e[2] and e[4] == e[3]
		end
		local function vUni(e: { number }): boolean
			return e[1] == e[4] and e[2] == e[3]
		end
		-- Flat rectangles.
		for _, k in keys do
			local e = g[k]
			if used[k] or not flat(e) then
				continue
			end
			local colour = e[1]
			local function ok(kk: number): boolean
				local x = g[kk]
				return x ~= nil and not used[kk] and flat(x) and x[1] == colour
			end
			local w = 1
			while ok(k + w) do
				w += 1
			end
			local h = 1
			while true do
				local all = true
				for du = 0, w - 1 do
					if not ok(k + du + 1000 * h) then
						all = false
						break
					end
				end
				if not all then
					break
				end
				h += 1
			end
			for dv = 0, h - 1 do
				for du = 0, w - 1 do
					used[k + du + 1000 * dv] = true
				end
			end
			total += 1
		end
		-- Runs along u (shade changes only along v), then along v.
		for _, pass in { { 1, uUni }, { 1000, vUni } } do
			local step, test = pass[1] :: number, pass[2] :: (e: { number }) -> boolean
			for _, k in keys do
				local e = g[k]
				if used[k] or not test(e) then
					continue
				end
				local n = 1
				while true do
					local x = g[k + n * step]
					if x == nil or used[k + n * step] or not test(x) or x[1] ~= e[1] or x[2] ~= e[2] or x[3] ~= e[3] or x[4] ~= e[4] then
						break
					end
					n += 1
				end
				for j = 0, n - 1 do
					used[k + j * step] = true
				end
				total += 1
			end
		end
		for _, k in keys do
			if not used[k] then
				total += 1
			end
		end
	end
	return total
end

-- Quads facing away from a camera at (cx, cy, cz) (exact, per face).
local function backFacing(q: Mesher.Quads, ox: number, oy: number, oz: number, cx: number, cy: number, cz: number): number
	local n = 0
	for i = 1, q.count do
		local face = FACES[q.dir[i]]
		local o = (i - 1) * 12
		local p = { q.pos[o + 1] + ox, q.pos[o + 2] + oy, q.pos[o + 3] + oz }
		local cam = { cx, cy, cz }
		local a = axisOf(face.n)
		local sign = face.n[a]
		if (cam[a] - p[a]) * sign <= 0 then
			n += 1
		end
	end
	return n
end

local cx, cy = world.sizeX / 4, world.sizeY / 4 -- map centre (m)
local camZ = 0
for z = world.sizeZ - 1, 0, -1 do
	if world:isSolid(cx * 2, cy * 2, z) then
		camZ = (z + 1) * 0.5 + 1.6
		break
	end
end
print(string.format("%s, camera at %.0f %.0f %.1f", header.name, cx, cy, camZ))
local maxZ = (world.cellsZ - 1) // 16
local rings = { { 0, 40, 8 }, { 40, 72, 8 }, { 72, 110, 8 } }
local total, totalExact, water = 0, 0, 0
local byDir = { 0, 0, 0, 0, 0, 0 }
for _, ring in rings do
	local quads, exact, chosen = 0, 0, 0
	for ccx = 0, world.cellsX // 16 - 1 do
		for ccy = 0, world.cellsY // 16 - 1 do
			local dx = math.max(0, math.abs((ccx + 0.5) * 16 - cx) - 8)
			local dy = math.max(0, math.abs((ccy + 0.5) * 16 - cy) - 8)
			local d = math.sqrt(dx * dx + dy * dy)
			if d <= ring[2] and (d > ring[1] or ring[1] == 0) then
				for ccz = 0, maxZ do
					local q = Mesher.build(world, ccx, ccy, ccz).opaque
					quads += q.count
					for i = 1, q.count do
						byDir[q.dir[i]] += 1
					end
					exact += mergedCount(q)
					chosen += mergedCount(q, ring[1] >= 72, if ring[1] >= 72 then 4 else 8)
					water += Mesher.build(world, ccx, ccy, ccz).water.count
				end
			end
		end
	end
	total += chosen
	totalExact += exact
	print(string.format("ring %3d-%3d m: %6d quads | exact %6d | AO + %d-bit colours %6d", ring[1], ring[2], quads, exact, ring[3], chosen))
end
print(string.format("faces by direction (+x -x +y -y +z -z): %d %d %d %d %d %d", table.unpack(byDir)))
print("water quads within 110 m:", water)
print(string.format("total within 110 m: exact %d quads (%dk triangles); tiered %d quads (%dk triangles)", totalExact, totalExact * 2 // 1000, total, total * 2 // 1000))
