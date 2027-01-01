--!strict
--!native
-- Builds the quads of one 16 m chunk with BetterSpades' shading baked into corner colours
-- (see `client/rendering`): face direction, corner occlusion and sun shadow. Pure, so it can
-- be tested outside Roblox; the client turns the quads into editable meshes.
--
-- Uniform 1 m cells become 1 m quads; split cells (and damaged ones) become 0.5 m quads.
-- Quad corners are in meters relative to the chunk's minimum corner, counter-clockwise seen
-- from outside (right-handed, +Z up).

local Block = require("./Block")
local World = require("./World")

local Mesher = {}

Mesher.CHUNK_CELLS = 16 -- 16 m
Mesher.CHUNK_BLOCKS = 32

-- Face directions: +x, −x, +y, −y, +z, −z.
Mesher.FACE_SHADE = { 0.75, 0.75, 0.625, 0.875, 1.0, 0.5 }
Mesher.WATER_COLOUR = 0x2E6EA8
Mesher.MAX_DAMAGE_DARKEN = 0.6

type Face = {
	n: { number },
	u: { number },
	v: { number },
	-- Corner signs along u and v, in counter-clockwise order.
	corners: { { number } },
}

local FACES: { Face } = {
	{ n = { 1, 0, 0 }, u = { 0, 1, 0 }, v = { 0, 0, 1 }, corners = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } },
	{ n = { -1, 0, 0 }, u = { 0, 1, 0 }, v = { 0, 0, 1 }, corners = { { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } } },
	{ n = { 0, 1, 0 }, u = { 1, 0, 0 }, v = { 0, 0, 1 }, corners = { { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } } },
	{ n = { 0, -1, 0 }, u = { 1, 0, 0 }, v = { 0, 0, 1 }, corners = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } },
	{ n = { 0, 0, 1 }, u = { 1, 0, 0 }, v = { 0, 1, 0 }, corners = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } } },
	{ n = { 0, 0, -1 }, u = { 1, 0, 0 }, v = { 0, 1, 0 }, corners = { { -1, -1 }, { -1, 1 }, { 1, 1 }, { 1, -1 } } },
}
Mesher.FACES = FACES

export type Quads = {
	count: number,
	-- 12 numbers per quad: 4 corners × (x, y, z), meters from the chunk's minimum corner.
	pos: { number },
	-- 12 numbers per quad: 4 corners × (r, g, b) in 0..1.
	col: { number },
	-- Face direction (1..6) per quad.
	dir: { number },
	-- Whether to split the quad along corners 1–3 instead of 0–2 (smoother occlusion).
	flip: { boolean },
}

export type MeshData = { opaque: Quads, water: Quads }

local function newQuads(): Quads
	return { count = 0, pos = {}, col = {}, dir = {}, flip = {} }
end

local SOLID_MIN = 0x02000000
local SPLIT = Block.SPLIT

local function solid(world: World.World, x: number, y: number, z: number): boolean
	return world:isSolid(x, y, z)
end

-- Corner occlusion, as in BetterSpades (0fps.net's vertex AO).
local function vertexAO(side1: boolean, side2: boolean, corner: boolean): number
	if side1 and side2 then
		return 0.25
	end
	return 1 - ((if side1 then 0.25 else 0) + (if side2 then 0.25 else 0) + (if corner then 0.25 else 0))
end
Mesher.vertexAO = vertexAO

-- Sun shadow for a block: walk up and toward −y in 1 m steps (9 steps), as BetterSpades.
function Mesher.sunShade(world: World.World, x: number, y: number, z: number): number
	local i = 127
	local dec = 18
	local by, bz = y, z
	while dec > 0 do
		by -= 2
		bz += 2
		-- Past the map edge or above the world there is nothing to cast a shadow.
		if by < 0 or bz >= world.sizeZ then
			break
		end
		if solid(world, x, by, bz) then
			i -= dec
		end
		dec -= 2
	end
	return i / 127
end

-- Emit one face of a box of `s` blocks whose minimum block is (bx, by, bz).
local function emit(
	world: World.World,
	quads: Quads,
	f: number,
	bx: number,
	by: number,
	bz: number,
	s: number,
	rgb: number,
	shade: number,
	originX: number,
	originY: number,
	originZ: number,
	occlusion: boolean
)
	local face = FACES[f]
	local n, u, v = face.n, face.u, face.v
	-- Outer layer origin: the blocks just outside this face.
	local ox = bx + (if n[1] > 0 then s elseif n[1] < 0 then -1 else 0)
	local oy = by + (if n[2] > 0 then s elseif n[2] < 0 then -1 else 0)
	local oz = bz + (if n[3] > 0 then s elseif n[3] < 0 then -1 else 0)
	local r = bit32.rshift(rgb, 16) / 255 * shade
	local g = bit32.band(bit32.rshift(rgb, 8), 0xFF) / 255 * shade
	local b = bit32.band(rgb, 0xFF) / 255 * shade
	local pos, col = quads.pos, quads.col
	local base = #pos
	local aos = table.create(4, 1)
	for k = 1, 4 do
		local su, sv = face.corners[k][1], face.corners[k][2]
		-- Corner position (blocks).
		local cu = if su > 0 then s else 0
		local cv = if sv > 0 then s else 0
		local px = bx + (if n[1] > 0 then s else 0) + u[1] * cu + v[1] * cv
		local py = by + (if n[2] > 0 then s else 0) + u[2] * cu + v[2] * cv
		local pz = bz + (if n[3] > 0 then s else 0) + u[3] * cu + v[3] * cv
		pos[base + (k - 1) * 3 + 1] = px * 0.5 - originX
		pos[base + (k - 1) * 3 + 2] = py * 0.5 - originY
		pos[base + (k - 1) * 3 + 3] = pz * 0.5 - originZ
		local ao = 1
		if occlusion then
			-- Outer-layer blocks beside this corner along u, along v, and diagonally.
			local du = if su > 0 then s else -1
			local dv = if sv > 0 then s else -1
			local iu = if su > 0 then s - 1 else 0
			local iv = if sv > 0 then s - 1 else 0
			local s1 = solid(world, ox + u[1] * du + v[1] * iv, oy + u[2] * du + v[2] * iv, oz + u[3] * du + v[3] * iv)
			local s2 = solid(world, ox + u[1] * iu + v[1] * dv, oy + u[2] * iu + v[2] * dv, oz + u[3] * iu + v[3] * dv)
			local c = solid(world, ox + u[1] * du + v[1] * dv, oy + u[2] * du + v[2] * dv, oz + u[3] * du + v[3] * dv)
			ao = vertexAO(s1, s2, c)
		end
		aos[k] = ao
		col[base + (k - 1) * 3 + 1] = r * ao
		col[base + (k - 1) * 3 + 2] = g * ao
		col[base + (k - 1) * 3 + 3] = b * ao
	end
	quads.count += 1
	quads.dir[quads.count] = f
	quads.flip[quads.count] = aos[1] + aos[3] < aos[2] + aos[4]
end

local function isOpenFor(value: number, water: boolean): boolean
	-- Solid faces show against air and water; water faces show only against air.
	if water then
		return value == Block.AIR
	end
	return value < SOLID_MIN or value >= SPLIT
end

-- Whether a uniform neighbouring chunk (or nil) hides every face toward it.
local function closes(neighbour: number?, water: boolean): boolean
	if neighbour == nil then
		return false
	elseif water then
		return neighbour ~= Block.AIR
	end
	return neighbour >= SOLID_MIN and neighbour < SPLIT
end

-- Faces of one 0.5 m block at (x, y, z).
local function meshBlock(
	world: World.World,
	data: MeshData,
	x: number,
	y: number,
	z: number,
	value: number,
	damage: number,
	ox: number,
	oy: number,
	oz: number
)
	local water = value == Block.WATER
	if not water and (value < SOLID_MIN or value >= SPLIT) then
		return
	end
	local rgb = if water then Mesher.WATER_COLOUR else Block.colourAt(value, x, y, z, world.sizeZ)
	local sun = if water then 1 else Mesher.sunShade(world, x, y, z)
	local dark = 1 - Mesher.MAX_DAMAGE_DARKEN * math.clamp(damage, 0, 100) / 100
	for f = 1, 6 do
		local n = FACES[f].n
		local other = world:blockKind(x + n[1], y + n[2], z + n[3])
		if isOpenFor(other, water) and not (water and other == Block.WATER) then
			if water then
				emit(world, data.water, f, x, y, z, 1, rgb, Mesher.FACE_SHADE[f], ox, oy, oz, false)
			else
				emit(world, data.opaque, f, x, y, z, 1, rgb, Mesher.FACE_SHADE[f] * sun * dark, ox, oy, oz, true)
			end
		end
	end
end

-- Merging ------------------------------------------------------------------------------------

local function axisOf(v: { number }): number
	return if v[1] ~= 0 then 1 elseif v[2] ~= 0 then 2 else 3
end

-- A corner colour as drawn (8 bits per channel, as the renderer stores it).
local function colourKey(col: { number }, o: number): number
	return math.round(col[o + 1] * 255) * 65536 + math.round(col[o + 2] * 255) * 256 + math.round(col[o + 3] * 255)
end

type Cell = {
	quad: number,
	-- Colour keys at (u0, v0), (u1, v0), (u1, v1), (u0, v1).
	c: { number },
	-- Offsets into `col` of those corners.
	o: { number },
}

-- Merge quads into fewer, bigger ones without changing the picture (see the `fit-mesh-budget`
-- design). Quads of one direction, plane and size merge with their neighbours when the colours
-- interpolated over the merged quad equal the originals everywhere: quads of one flat colour
-- into rectangles, quads whose colour only changes along v into runs along u, and quads whose
-- colour only changes along u into runs along v. `pause` is called every now and then, so the
-- caller can spread the work over several frames by yielding in it.
function Mesher.merge(q: Quads, pause: (() -> ())?): Quads
	local out = newQuads()
	type Group = { f: number, plane: number, s: number, cells: { [number]: Cell } }
	local groups: { [string]: Group } = {}
	local order: { string } = {}
	local pos, col = q.pos, q.col
	for i = 1, q.count do
		if pause and i % 32 == 0 then
			pause()
		end
		local f = q.dir[i]
		local face = FACES[f]
		local na, ua, va = axisOf(face.n), axisOf(face.u), axisOf(face.v)
		local base = (i - 1) * 12
		local c, o = table.create(4, 0), table.create(4, 0)
		local u0, v0, u1 = math.huge, math.huge, -math.huge
		for k = 1, 4 do
			local ko = base + (k - 1) * 3
			local su, sv = face.corners[k][1], face.corners[k][2]
			local slot = if su < 0 then (if sv < 0 then 1 else 4) else (if sv < 0 then 2 else 3)
			c[slot] = colourKey(col, ko)
			o[slot] = ko
			local u, v = pos[ko + ua], pos[ko + va]
			u0, v0, u1 = math.min(u0, u), math.min(v0, v), math.max(u1, u)
		end
		local s = u1 - u0
		local plane = pos[base + na]
		local key = `{f}:{plane}:{s}`
		local g = groups[key]
		if not g then
			g = { f = f, plane = plane, s = s, cells = {} }
			groups[key] = g
			table.insert(order, key)
		end
		g.cells[math.round(u0 / s) + 4096 * math.round(v0 / s)] = { quad = i, c = c, o = o }
	end

	-- Emit a quad spanning cells (iu0, iv0)..(iu1, iv1) of size s, with the corner colours of
	-- the cells at those corners.
	local function emitMerged(
		g: { [number]: Cell },
		f: number,
		plane: number,
		s: number,
		iu0: number,
		iv0: number,
		iu1: number,
		iv1: number,
		flip: boolean
	)
		local face = FACES[f]
		local na, ua, va = axisOf(face.n), axisOf(face.u), axisOf(face.v)
		local corner = {
			g[iu0 + 4096 * iv0].o[1],
			g[iu1 + 4096 * iv0].o[2],
			g[iu1 + 4096 * iv1].o[3],
			g[iu0 + 4096 * iv1].o[4],
		}
		local p = out.pos
		local base = #p
		for k = 1, 4 do
			local su, sv = face.corners[k][1], face.corners[k][2]
			local slot = if su < 0 then (if sv < 0 then 1 else 4) else (if sv < 0 then 2 else 3)
			local xyz = { 0, 0, 0 }
			xyz[na] = plane
			xyz[ua] = (if su < 0 then iu0 else iu1 + 1) * s
			xyz[va] = (if sv < 0 then iv0 else iv1 + 1) * s
			local ko = corner[slot]
			p[base + (k - 1) * 3 + 1] = xyz[1]
			p[base + (k - 1) * 3 + 2] = xyz[2]
			p[base + (k - 1) * 3 + 3] = xyz[3]
			out.col[base + (k - 1) * 3 + 1] = col[ko + 1]
			out.col[base + (k - 1) * 3 + 2] = col[ko + 2]
			out.col[base + (k - 1) * 3 + 3] = col[ko + 3]
		end
		out.count += 1
		out.dir[out.count] = f
		out.flip[out.count] = flip
	end

	for _, key in order do
		if pause then
			pause()
		end
		local group = groups[key]
		local g, f, plane, s = group.cells, group.f, group.plane, group.s
		local keys = {}
		for k in g do
			table.insert(keys, k)
		end
		table.sort(keys)
		local used: { [number]: boolean } = {}
		local function flat(e: Cell): boolean
			local c = e.c
			return c[1] == c[2] and c[2] == c[3] and c[3] == c[4]
		end
		local function uniformU(e: Cell): boolean
			return e.c[1] == e.c[2] and e.c[4] == e.c[3]
		end
		local function uniformV(e: Cell): boolean
			return e.c[1] == e.c[4] and e.c[2] == e.c[3]
		end
		local function same(a: Cell, b: Cell): boolean
			return a.c[1] == b.c[1] and a.c[2] == b.c[2] and a.c[3] == b.c[3] and a.c[4] == b.c[4]
		end
		-- Flat rectangles: grow along u, then along v while the whole row matches.
		for _, k in keys do
			local e = g[k]
			if used[k] or not flat(e) then
				continue
			end
			local function fits(kk: number): boolean
				local x = g[kk]
				return x ~= nil and not used[kk] and flat(x) and x.c[1] == e.c[1]
			end
			local w = 1
			while fits(k + w) do
				w += 1
			end
			local h = 1
			while true do
				local row = true
				for du = 0, w - 1 do
					if not fits(k + du + 4096 * h) then
						row = false
						break
					end
				end
				if not row then
					break
				end
				h += 1
			end
			for dv = 0, h - 1 do
				for du = 0, w - 1 do
					used[k + du + 4096 * dv] = true
				end
			end
			local iu, iv = k % 4096, k // 4096
			emitMerged(g, f, plane, s, iu, iv, iu + w - 1, iv + h - 1, false)
		end
		-- Runs along u (colour changes only along v), then runs along v.
		for pass = 1, 2 do
			local step = if pass == 1 then 1 else 4096
			local test: (e: Cell) -> boolean = if pass == 1 then uniformU else uniformV
			for _, k in keys do
				local e = g[k]
				if used[k] or not test(e) then
					continue
				end
				local n = 1
				while true do
					local x = g[k + n * step]
					if x == nil or used[k + n * step] or not same(x, e) then
						break
					end
					n += 1
				end
				for j = 0, n - 1 do
					used[k + j * step] = true
				end
				local iu, iv = k % 4096, k // 4096
				if pass == 1 then
					emitMerged(g, f, plane, s, iu, iv, iu + n - 1, iv, false)
				else
					emitMerged(g, f, plane, s, iu, iv, iu, iv + n - 1, false)
				end
			end
		end
		-- Everything else stays as it was.
		for _, k in keys do
			if not used[k] then
				local i = g[k].quad
				local iu, iv = k % 4096, k // 4096
				emitMerged(g, f, plane, s, iu, iv, iu, iv, q.flip[i])
			end
		end
	end
	return out
end

-- Build the quads of chunk (ccx, ccy, ccz) (16 m units). `damage(x, y, z)` gives block damage
-- (0–100) for darkening; `damagedCell(cx, cy, cz)` says whether any block of a cell is damaged.
-- `pause` is called for every row of cells, as in `merge`.
function Mesher.build(
	world: World.World,
	ccx: number,
	ccy: number,
	ccz: number,
	damage: ((x: number, y: number, z: number) -> number)?,
	damagedCell: ((cx: number, cy: number, cz: number) -> boolean)?,
	pause: (() -> ())?
): MeshData
	local data: MeshData = { opaque = newQuads(), water = newQuads() }
	local size = Mesher.CHUNK_CELLS
	local ox, oy, oz = ccx * size, ccy * size, ccz * size
	local cx0, cy0, cz0 = ccx * size, ccy * size, ccz * size
	local cx1 = math.min(cx0 + size, world.cellsX) - 1
	local cy1 = math.min(cy0 + size, world.cellsY) - 1
	local cz1 = math.min(cz0 + size, world.cellsZ) - 1

	-- Fast paths: empty and unloaded chunks have nothing; a uniform chunk can only have faces
	-- on its outer cells, and none at all when every neighbouring chunk closes them.
	local chunkValue = world:chunkValue(ccx, ccy, ccz)
	if chunkValue == Block.AIR or chunkValue == World.UNLOADED then
		return data
	end
	local uniform = chunkValue < World.LAYERED
	if uniform then
		local water = chunkValue == Block.WATER
		local open = false
		for f = 1, 6 do
			local n = FACES[f].n
			if not closes(world:chunkUniform(ccx + n[1], ccy + n[2], ccz + n[3]), water) then
				open = true
				break
			end
		end
		if not open then
			return data
		end
	end

	for cz = cz0, cz1 do
		for cy = cy0, cy1 do
			if pause then
				pause()
			end
			for cx = cx0, cx1 do
				if uniform and cx > cx0 and cx < cx1 and cy > cy0 and cy < cy1 and cz > cz0 and cz < cz1 then
					continue
				end
				local value = world:cellValue(cx, cy, cz)
				if value == Block.AIR then
					continue
				end
				local bx, by, bz = cx * 2, cy * 2, cz * 2
				local damaged = damagedCell ~= nil and damagedCell(cx, cy, cz)
				if value >= SPLIT or damaged then
					for i = 0, 7 do
						local x, y, z = bx + i % 2, by + (i // 2) % 2, bz + i // 4
						meshBlock(world, data, x, y, z, world:get(x, y, z), if damage then damage(x, y, z) else 0, ox, oy, oz)
					end
					continue
				end
				local water = value == Block.WATER
				local rgb = if water then Mesher.WATER_COLOUR else Block.colourAt(value, bx, by, bz, world.sizeZ)
				local sun = if water then 1 else Mesher.sunShade(world, bx, by, bz)
				for f = 1, 6 do
					local n = FACES[f].n
					local other = world:cellKind(cx + n[1], cy + n[2], cz + n[3])
					-- The top of the bottom layer is the sea, as in AoS: flat, in the water colour.
					local sea = cz == 0 and f == 5 and not water
					local faceRgb = if sea then Mesher.WATER_COLOUR else rgb
					local shade = if sea then Mesher.FACE_SHADE[f] else Mesher.FACE_SHADE[f] * sun
					if other >= SPLIT then
						-- Neighbour has detail: emit this face per 0.5 m block where it is open.
						local face = FACES[f]
						for a = 0, 1 do
							for b = 0, 1 do
								local x = bx + (if n[1] > 0 then 1 else 0) + face.u[1] * a + face.v[1] * b
								local y = by + (if n[2] > 0 then 1 else 0) + face.u[2] * a + face.v[2] * b
								local z = bz + (if n[3] > 0 then 1 else 0) + face.u[3] * a + face.v[3] * b
								if n[1] ~= 0 then
									x = bx + (if n[1] > 0 then 1 else 0)
								end
								if n[2] ~= 0 then
									y = by + (if n[2] > 0 then 1 else 0)
								end
								if n[3] ~= 0 then
									z = bz + (if n[3] > 0 then 1 else 0)
								end
								local neighbour = world:blockKind(x + n[1], y + n[2], z + n[3])
								if isOpenFor(neighbour, water) then
									if water then
										emit(world, data.water, f, x, y, z, 1, rgb, Mesher.FACE_SHADE[f], ox, oy, oz, false)
									else
										emit(world, data.opaque, f, x, y, z, 1, faceRgb, shade, ox, oy, oz, not sea)
									end
								end
							end
						end
					elseif isOpenFor(other, water) then
						if water then
							emit(world, data.water, f, bx, by, bz, 2, rgb, Mesher.FACE_SHADE[f], ox, oy, oz, false)
						else
							emit(world, data.opaque, f, bx, by, bz, 2, faceRgb, shade, ox, oy, oz, not sea)
						end
					end
				end
			end
		end
	end
	return data
end

return Mesher
