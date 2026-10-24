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

-- Build the quads of chunk (ccx, ccy, ccz) (16 m units). `damage(x, y, z)` gives block damage
-- (0–100) for darkening; `damagedCell(cx, cy, cz)` says whether any block of a cell is damaged.
function Mesher.build(
	world: World.World,
	ccx: number,
	ccy: number,
	ccz: number,
	damage: ((x: number, y: number, z: number) -> number)?,
	damagedCell: ((cx: number, cy: number, cz: number) -> boolean)?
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
										emit(world, data.opaque, f, x, y, z, 1, rgb, Mesher.FACE_SHADE[f] * sun, ox, oy, oz, true)
									end
								end
							end
						end
					elseif isOpenFor(other, water) then
						if water then
							emit(world, data.water, f, bx, by, bz, 2, rgb, Mesher.FACE_SHADE[f], ox, oy, oz, false)
						else
							emit(world, data.opaque, f, bx, by, bz, 2, rgb, Mesher.FACE_SHADE[f] * sun, ox, oy, oz, true)
						end
					end
				end
			end
		end
	end
	return data
end

return Mesher
