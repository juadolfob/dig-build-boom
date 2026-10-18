--!strict
-- Draws the world as editable-mesh chunks (see `client/rendering` and the `pivot-to-roblox`
-- design): 16 m chunks within the view distance, rebuilt nearest-first under a per-frame time
-- budget, with BetterSpades shading baked into vertex colours by the shared mesher.

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared:WaitForChild("Mesher"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local Renderer = {}
Renderer.__index = Renderer

-- Chunks are kept within this horizontal distance of the camera (m).
Renderer.VIEW_DISTANCE = 136
-- Time spent building meshes per frame (s).
Renderer.BUDGET = 0.004
-- Mesh parts being created at once (CreateMeshPartAsync yields).
Renderer.MAX_IN_FLIGHT = 4
Renderer.WATER_TRANSPARENCY = 0.3
-- Quads per mesh: EditableMesh allows 20 000 triangles.
Renderer.MAX_QUADS = 9900

local CHUNK = Mesher.CHUNK_CELLS -- 16 m
local HALF = CHUNK / 2

type ChunkState = {
	key: number,
	cx: number,
	cy: number,
	cz: number,
	parts: { MeshPart },
	meshes: { EditableMesh },
	version: number,
	built: number,
	queued: boolean,
	building: boolean,
	-- After a failed build, don't retry before this time (os.clock()).
	retryAt: number,
	triangles: number,
}

export type Renderer = typeof(setmetatable(
	{} :: {
		world: World.World,
		folder: Folder,
		chunks: { [number]: ChunkState },
		queue: { ChunkState },
		inFlight: number,
		damage: (x: number, y: number, z: number) -> number,
		damagedCells: { [number]: boolean },
		lastCentre: { number },
		failures: number,
		lastError: string?,
		triangles: number,
	},
	Renderer
))

function Renderer.new(world: World.World, damage: (x: number, y: number, z: number) -> number): Renderer
	local folder = Instance.new("Folder")
	folder.Name = "WebSpadesWorld"
	folder.Parent = workspace
	return setmetatable({
		world = world,
		folder = folder,
		chunks = {},
		queue = {},
		inFlight = 0,
		damage = damage,
		damagedCells = {},
		lastCentre = { math.huge, math.huge },
		failures = 0,
		lastError = nil,
		triangles = 0,
	}, Renderer)
end

local function chunkKey(cx: number, cy: number, cz: number): number
	return cx + 1024 * (cy + 1024 * cz)
end

function Renderer.chunkCount(self: Renderer): (number, number)
	local n = 0
	for _ in self.chunks do
		n += 1
	end
	return n, #self.queue
end

-- Mark the chunk of a block (and neighbours touching it) for rebuilding.
function Renderer.markBlock(self: Renderer, x: number, y: number, z: number)
	-- Faces, corner shading and sun shadow reach into neighbouring chunks.
	for dz = -1, 1 do
		for dy = -1, 1 do
			for dx = -1, 1 do
				local nx, ny, nz = (x + dx * 2) // (CHUNK * 2), (y + dy * 2) // (CHUNK * 2), (z + dz * 2) // (CHUNK * 2)
				local c = self.chunks[chunkKey(nx, ny, nz)]
				if c then
					c.version += 1
					if not c.queued then
						c.queued = true
						table.insert(self.queue, c)
					end
				end
			end
		end
	end
end

-- Mark cells holding damaged blocks so they are meshed per block (darkening).
function Renderer.setDamagedCell(self: Renderer, x: number, y: number, z: number, damaged: boolean)
	local w = self.world
	local key = (x // 2) + w.cellsX * ((y // 2) + w.cellsY * (z // 2))
	if damaged then
		self.damagedCells[key] = true
	else
		self.damagedCells[key] = nil
	end
	self:markBlock(x, y, z)
end

local function newMesh(quads: Mesher.Quads, first: number, last: number): EditableMesh
	local em = AssetService:CreateEditableMesh({})
	local pos, col, flip = quads.pos, quads.col, quads.flip
	local ids = table.create(4, 0)
	local colours = table.create(4, 0)
	for i = first, last do
		local base = (i - 1) * 12
		for k = 0, 3 do
			local o = base + k * 3
			-- Chunk-local meters → studs around the chunk centre, Roblox axes (x, z, −y).
			local x, y, z = pos[o + 1] - HALF, pos[o + 2] - HALF, pos[o + 3] - HALF
			ids[k + 1] = em:AddVertex(Vector3.new(x * 2, z * 2, -y * 2))
			colours[k + 1] = em:AddColor(Color3.new(col[o + 1], col[o + 2], col[o + 3]), 1)
		end
		local a, b, c, d = 1, 2, 3, 4
		if flip[i] then
			a, b, c, d = 2, 3, 4, 1
		end
		local f1 = em:AddTriangle(ids[a], ids[b], ids[c])
		em:SetFaceColors(f1, { colours[a], colours[b], colours[c] })
		local f2 = em:AddTriangle(ids[a], ids[c], ids[d])
		em:SetFaceColors(f2, { colours[a], colours[c], colours[d] })
	end
	-- Pin the bounding box to the whole chunk: two tiny (invisible) triangles at opposite
	-- corners. Roblox culls a part by its bounding box, so a box smaller than the drawn
	-- geometry makes whole chunks vanish at some view angles; and if the mesh is centred on
	-- its box, a symmetric box keeps the part's centre at the chunk's centre.
	local s, e = CHUNK, 0.002
	for _, sign in { -1, 1 } do
		local c = sign * s
		local a = em:AddVertex(Vector3.new(c, c, c))
		local b = em:AddVertex(Vector3.new(c - sign * e, c, c))
		local d = em:AddVertex(Vector3.new(c, c - sign * e, c))
		em:AddTriangle(a, b, d)
	end
	return em
end

-- Options for CreateMeshPartAsync: precise render fidelity (no automatic level of detail)
-- when this Roblox version accepts it.
local partOptions: { [string]: any }? = nil

local function createPart(em: EditableMesh): MeshPart
	local content = Content.fromObject(em)
	if partOptions == nil then
		local precise = { CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise }
		local ok, part = pcall(function()
			return AssetService:CreateMeshPartAsync(content, precise)
		end)
		if ok then
			partOptions = precise
			return part
		end
		partOptions = { CollisionFidelity = Enum.CollisionFidelity.Box }
	end
	return AssetService:CreateMeshPartAsync(content, partOptions)
end

-- Turn quads into one or more mesh parts (each under the triangle limit). Returns nil and the
-- error if any of them could not be made (nothing is left behind in that case).
local function makeParts(quads: Mesher.Quads, transparency: number): ({ MeshPart }?, { EditableMesh }?, string?)
	local parts: { MeshPart }, meshes: { EditableMesh } = {}, {}
	local function fail(err: string): (nil, nil, string)
		for _, p in parts do
			p:Destroy()
		end
		for _, m in meshes do
			m:Destroy()
		end
		return nil, nil, err
	end
	local first = 1
	while first <= quads.count do
		local last = math.min(first + Renderer.MAX_QUADS - 1, quads.count)
		local ok, em = pcall(newMesh, quads, first, last)
		if not ok then
			return fail("mesh: " .. tostring(em))
		end
		table.insert(meshes, em :: EditableMesh)
		local okPart, part = pcall(createPart, em :: EditableMesh)
		if not okPart then
			return fail("mesh part: " .. tostring(part))
		end
		local mp = part :: MeshPart
		mp.Anchored = true
		mp.CanCollide = false
		mp.CanQuery = false
		mp.CanTouch = false
		mp.CastShadow = false
		mp.Material = Enum.Material.SmoothPlastic
		mp.Color = Color3.new(1, 1, 1)
		mp.Transparency = transparency
		table.insert(parts, mp)
		first = last + 1
	end
	return parts, meshes, nil
end

local function clearChunk(self: Renderer, c: ChunkState)
	self.triangles -= c.triangles
	c.triangles = 0
	for _, part in c.parts do
		part:Destroy()
	end
	for _, mesh in c.meshes do
		mesh:Destroy()
	end
	c.parts, c.meshes = {}, {}
end

function Renderer.buildChunk(self: Renderer, c: ChunkState)
	local version = c.version
	local damagedCells = self.damagedCells
	local w = self.world
	local data = Mesher.build(self.world, c.cx, c.cy, c.cz, self.damage, function(cx, cy, cz)
		return damagedCells[cx + w.cellsX * (cy + w.cellsY * cz)] == true
	end)
	self.inFlight += 1
	c.building = true
	task.spawn(function()
		local parts, meshes, err = makeParts(data.opaque, 0)
		if parts and meshes then
			local wParts, wMeshes, wErr = makeParts(data.water, Renderer.WATER_TRANSPARENCY)
			if wParts and wMeshes then
				for i, p in wParts do
					table.insert(parts, p)
					table.insert(meshes, wMeshes[i])
				end
			else
				for _, p in parts do
					p:Destroy()
				end
				for _, m in meshes do
					m:Destroy()
				end
				parts, meshes, err = nil, nil, wErr
			end
		end
		self.inFlight -= 1
		c.building = false
		if not parts or not meshes then
			-- Keep the old mesh on screen and try again shortly.
			self.failures += 1
			self.lastError = err
			warn(`could not build chunk {c.cx},{c.cy},{c.cz}: {err}`)
			c.retryAt = os.clock() + 1 + math.random()
			if self.chunks[c.key] == c and not c.queued then
				c.queued = true
				table.insert(self.queue, c)
			end
			return
		end
		if self.chunks[c.key] ~= c then
			-- Unloaded meanwhile.
			for _, p in parts do
				p:Destroy()
			end
			for _, m in meshes do
				m:Destroy()
			end
			return
		end
		local centre = CFrame.new(Units.toRoblox((c.cx + 0.5) * CHUNK, (c.cy + 0.5) * CHUNK, (c.cz + 0.5) * CHUNK))
		for _, p in parts do
			p.CFrame = centre
			p.Parent = self.folder
		end
		clearChunk(self, c)
		c.parts, c.meshes = parts, meshes
		c.built = version
		c.triangles = (data.opaque.count + data.water.count) * 2
		self.triangles += c.triangles
		-- Changed again while building: queue another pass.
		if c.built < c.version and not c.queued then
			c.queued = true
			table.insert(self.queue, c)
		end
	end)
end

-- Keep chunks around the camera (meters) loaded and rebuild changed ones within the budget.
function Renderer.update(self: Renderer, camX: number, camY: number)
	local w = self.world
	-- Re-plan loaded chunks when the camera moved more than 4 m.
	if math.abs(camX - self.lastCentre[1]) + math.abs(camY - self.lastCentre[2]) > 4 then
		self.lastCentre = { camX, camY }
		local view = Renderer.VIEW_DISTANCE
		local maxX, maxY, maxZ = w.cellsX // CHUNK - 1, w.cellsY // CHUNK - 1, (w.cellsZ - 1) // CHUNK
		local wanted = {}
		for cx = math.max(0, math.floor((camX - view) / CHUNK)), math.min(maxX, math.floor((camX + view) / CHUNK)) do
			for cy = math.max(0, math.floor((camY - view) / CHUNK)), math.min(maxY, math.floor((camY + view) / CHUNK)) do
				local dx = math.max(0, math.abs((cx + 0.5) * CHUNK - camX) - HALF)
				local dy = math.max(0, math.abs((cy + 0.5) * CHUNK - camY) - HALF)
				if dx * dx + dy * dy <= view * view then
					for cz = 0, maxZ do
						local key = chunkKey(cx, cy, cz)
						wanted[key] = true
						if not self.chunks[key] then
							local c: ChunkState = {
								key = key,
								cx = cx,
								cy = cy,
								cz = cz,
								parts = {},
								meshes = {},
								version = 1,
								built = 0,
								queued = true,
								building = false,
								retryAt = 0,
								triangles = 0,
							}
							self.chunks[key] = c
							table.insert(self.queue, c)
						end
					end
				end
			end
		end
		for key, c in self.chunks do
			if not wanted[key] then
				clearChunk(self, c)
				self.chunks[key] = nil
			end
		end
		-- Nearest chunks first (sorted once per re-plan; new marks are appended).
		table.sort(self.queue, function(a, b)
			local da = ((a.cx + 0.5) * CHUNK - camX) ^ 2 + ((a.cy + 0.5) * CHUNK - camY) ^ 2
			local db = ((b.cx + 0.5) * CHUNK - camX) ^ 2 + ((b.cy + 0.5) * CHUNK - camY) ^ 2
			return da < db
		end)
	end

	local started = os.clock()
	local deferred = {}
	while #self.queue > 0 and self.inFlight < Renderer.MAX_IN_FLIGHT and os.clock() - started < Renderer.BUDGET do
		local c = table.remove(self.queue, 1) :: ChunkState
		if c.retryAt > started then
			-- Failed recently; keep it queued for later.
			table.insert(deferred, c)
			continue
		end
		c.queued = false
		if self.chunks[c.key] == c and c.built < c.version and not c.building then
			self:buildChunk(c)
		end
	end
	for _, c in deferred do
		table.insert(self.queue, c)
	end
end

function Renderer.destroy(self: Renderer)
	for _, c in self.chunks do
		clearChunk(self, c)
	end
	self.folder:Destroy()
end

return Renderer
