--!strict
-- Draws the world as editable-mesh chunks (see `client/rendering` and the `pivot-to-roblox`
-- design): 16 m chunks within the view distance, rebuilt nearest-first under a per-frame time
-- budget, with BetterSpades shading baked into vertex colours by the shared mesher.
--
-- Mesh memory (measured in Studio, see the `fit-mesh-budget` design): fixed-size editable
-- meshes cost their triangle count, about 70 000 triangles in all on a desktop, however their
-- vertices and colours are shared; each dynamic mesh alive costs a flat ~10 000 of that, empty
-- or full, and at most 8 may exist. So each mesh is built dynamic, copied into a fixed-size
-- mesh that the chunk keeps (a MeshPart goes blank once its editable mesh is destroyed), and
-- the dynamic one is destroyed; fewer chunks are built at once as the budget fills, and faces
-- are merged first (without changing the picture) so the same view needs fewer triangles.
-- When the budget fills up anyway, the view distance shrinks so the chunks nearest the camera
-- always fit, and grows again later.
--
-- The world streams in by 64 m regions (see `net/sync`): a chunk is only built once its region
-- and the regions its faces, corner shading and sun shadows read are loaded, and the chunks
-- around a region are rebuilt when it arrives.

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared:WaitForChild("Mesher"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local Renderer = {}
Renderer.__index = Renderer

-- Chunks are kept within this horizontal distance of the camera (m): where the fog ends
-- (`Effects.FOG_END`), since nothing further away is visible.
Renderer.VIEW_DISTANCE = 110
-- Time spent building meshes per frame (s).
Renderer.BUDGET = 0.004
-- Chunks being built at once (mesh copies and parts are made asynchronously). Each holds one
-- dynamic mesh while building, which costs ~10 000 triangles of budget, so fewer are built at
-- once as the kept meshes fill the budget (see `allowedInFlight`).
Renderer.MAX_IN_FLIGHT = 4
-- Kept triangles above which only 2, then only 1, chunk is built at a time.
Renderer.IN_FLIGHT_STEPS = { 25000, 40000 }
Renderer.WATER_TRANSPARENCY = 0.3
-- Quads per mesh: EditableMesh allows 20 000 triangles.
Renderer.MAX_QUADS = 9900
-- After the mesh memory budget filled up, try a wider view again this long after the last
-- change (s).
Renderer.GROW_AFTER = 15

local CHUNK = Mesher.CHUNK_CELLS -- 16 m
local HALF = CHUNK / 2
local REGION = 64 -- m
-- The mesher reads 1 m around a chunk, and sun shadows up to 10 m toward −y.
local MARGIN, SUN_MARGIN = 1, 10
-- Quad corners lie on the chunk's 0.5 m grid: 0..32 steps per axis.
local GRID = CHUNK * 2 + 1
-- makeParts' error when the client's editable-mesh memory budget is full.
local BUDGET_FULL = "memory budget full"

local NORMALS: { Vector3 } = {}
for f, face in Mesher.FACES do
	NORMALS[f] = Units.dirToRoblox(face.n[1], face.n[2], face.n[3])
end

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
		hasRegion: (rx: number, ry: number) -> boolean,
		folder: Folder,
		chunks: { [number]: ChunkState },
		queue: { ChunkState },
		inFlight: number,
		damage: (x: number, y: number, z: number) -> number,
		damagedCells: { [number]: boolean },
		lastCentre: { number },
		-- Camera position at the last update (m).
		camX: number,
		camY: number,
		-- View distance that fits the mesh memory budget (m), at most VIEW_DISTANCE.
		viewLimit: number,
		-- When the budget last filled up or the view last grew (os.clock()).
		settledAt: number,
		failures: number,
		lastError: string?,
		triangles: number,
		meshCount: number,
		budgetHits: number,
		-- Meshes and triangles alive the first time the budget filled up.
		budgetMeshes: number?,
		budgetTriangles: number?,
	},
	Renderer
))

-- `hasRegion(rx, ry)` says whether a 64 m region of the world is loaded.
function Renderer.new(
	world: World.World,
	damage: (x: number, y: number, z: number) -> number,
	hasRegion: (rx: number, ry: number) -> boolean
): Renderer
	local folder = Instance.new("Folder")
	folder.Name = "WebSpadesWorld"
	folder.Parent = workspace
	return setmetatable({
		world = world,
		hasRegion = hasRegion,
		folder = folder,
		chunks = {},
		queue = {},
		inFlight = 0,
		damage = damage,
		damagedCells = {},
		lastCentre = { math.huge, math.huge },
		camX = 0,
		camY = 0,
		viewLimit = Renderer.VIEW_DISTANCE,
		settledAt = 0,
		failures = 0,
		lastError = nil,
		triangles = 0,
		meshCount = 0,
		budgetHits = 0,
		budgetMeshes = nil,
		budgetTriangles = nil,
	}, Renderer)
end

local function chunkKey(cx: number, cy: number, cz: number): number
	return cx + 1024 * (cy + 1024 * cz)
end

-- Horizontal distance (m) from (x, y) to the nearest point of chunk column (cx, cy).
local function columnDistance(cx: number, cy: number, x: number, y: number): number
	local dx = math.max(0, math.abs((cx + 0.5) * CHUNK - x) - HALF)
	local dy = math.max(0, math.abs((cy + 0.5) * CHUNK - y) - HALF)
	return math.sqrt(dx * dx + dy * dy)
end

-- Whether every region chunk column (cx, cy) reads from is loaded.
function Renderer.columnReady(self: Renderer, cx: number, cy: number): boolean
	local w = self.world
	local maxRx, maxRy = (w.cellsX - 1) // REGION, (w.cellsY - 1) // REGION
	for ry = math.max(0, (cy * CHUNK - SUN_MARGIN) // REGION), math.min(maxRy, (cy * CHUNK + CHUNK - 1 + MARGIN) // REGION) do
		for rx = math.max(0, (cx * CHUNK - MARGIN) // REGION), math.min(maxRx, (cx * CHUNK + CHUNK - 1 + MARGIN) // REGION) do
			if not self.hasRegion(rx, ry) then
				return false
			end
		end
	end
	return true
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

-- One editable mesh for quads first..last, centred on its own bounding box, and that centre
-- relative to the chunk centre (studs); or nil when the client's mesh memory budget is full.
-- Centring keeps the part's bounding box (which Roblox culls by) on the geometry. To save
-- budget, quads facing the same way share corner vertices, and corners share one colour per
-- distinct shade, one normal per direction and a single UV (instead of each corner getting its
-- own vertex, colour, normal and UV).
local function newMesh(quads: Mesher.Quads, first: number, last: number): (EditableMesh?, Vector3)
	local em = AssetService:CreateEditableMesh({})
	if not em then
		return nil, Vector3.zero
	end
	local pos, col, dir, flip = quads.pos, quads.col, quads.dir, quads.flip
	local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
	for o = (first - 1) * 12 + 1, last * 12, 3 do
		for a = 1, 3 do
			local v = pos[o + a - 1]
			lo[a], hi[a] = math.min(lo[a], v), math.max(hi[a], v)
		end
	end
	local mx, my, mz = (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2, (lo[3] + hi[3]) / 2
	local vertexIds: { [number]: number } = {}
	local colourIds: { [number]: number } = {}
	local normalIds = table.create(6, 0)
	for f = 1, 6 do
		normalIds[f] = em:AddNormal(NORMALS[f])
	end
	local uv = em:AddUV(Vector2.zero)
	local uvs = { uv, uv, uv }
	local ids = table.create(4, 0)
	local colours = table.create(4, 0)
	for i = first, last do
		local base = (i - 1) * 12
		local f = dir[i]
		for k = 0, 3 do
			local o = base + k * 3
			local x, y, z = pos[o + 1], pos[o + 2], pos[o + 3]
			local key = f + 8 * (math.round(x * 2) + GRID * (math.round(y * 2) + GRID * math.round(z * 2)))
			local id = vertexIds[key]
			if not id then
				-- Chunk-local meters → studs around the mesh centre, Roblox axes (x, z, −y).
				id = em:AddVertex(Vector3.new((x - mx) * 2, (z - mz) * 2, -(y - my) * 2))
				vertexIds[key] = id
			end
			ids[k + 1] = id
			local r, g, bl = math.round(col[o + 1] * 255), math.round(col[o + 2] * 255), math.round(col[o + 3] * 255)
			local rgb = r * 65536 + g * 256 + bl
			local colourId = colourIds[rgb]
			if not colourId then
				colourId = em:AddColor(Color3.fromRGB(r, g, bl), 1)
				colourIds[rgb] = colourId
			end
			colours[k + 1] = colourId
		end
		local a, b, c, d = 1, 2, 3, 4
		if flip[i] then
			a, b, c, d = 2, 3, 4, 1
		end
		local normal = normalIds[f]
		local normals = { normal, normal, normal }
		local f1 = em:AddTriangle(ids[a], ids[b], ids[c])
		em:SetFaceColors(f1, { colours[a], colours[b], colours[c] })
		em:SetFaceNormals(f1, normals)
		em:SetFaceUVs(f1, uvs)
		local f2 = em:AddTriangle(ids[a], ids[c], ids[d])
		em:SetFaceColors(f2, { colours[a], colours[c], colours[d] })
		em:SetFaceNormals(f2, normals)
		em:SetFaceUVs(f2, uvs)
	end
	-- Free the default attributes that the shared ones above replaced.
	em:RemoveUnused()
	return em, Vector3.new((mx - HALF) * 2, (mz - HALF) * 2, -(my - HALF) * 2)
end

-- A fixed-size copy of `em`, or nil when the budget is full. Yields.
local function fixedCopy(em: EditableMesh): EditableMesh?
	return AssetService:CreateEditableMeshAsync(Content.fromObject(em), { FixedSize = true })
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

local function isBudgetError(err: string): boolean
	return err == BUDGET_FULL or string.find(string.lower(err), "budget", 1, true) ~= nil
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
		local ok, result, offset = pcall(newMesh, quads, first, last)
		if not ok then
			return fail("mesh: " .. tostring(result))
		end
		local em = result :: EditableMesh?
		if not em then
			return fail(BUDGET_FULL)
		end
		-- Keep a fixed-size copy and free the dynamic mesh (only 8 may exist at once).
		local okCopy, copy = pcall(fixedCopy, em)
		em:Destroy()
		if not okCopy then
			return fail("fixed-size copy: " .. tostring(copy))
		end
		local fixed = copy :: EditableMesh?
		if not fixed then
			return fail(BUDGET_FULL)
		end
		table.insert(meshes, fixed)
		local okPart, part = pcall(createPart, fixed)
		if not okPart then
			return fail("mesh part: " .. tostring(part))
		end
		local mp = part :: MeshPart
		-- The mesh is centred on its own box, `offset` from the chunk centre: pivot on the chunk
		-- centre so `PivotTo(chunk centre)` places it.
		mp.PivotOffset = CFrame.new(-offset)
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
	self.meshCount -= #c.meshes
	c.triangles = 0
	for _, part in c.parts do
		part:Destroy()
	end
	for _, mesh in c.meshes do
		mesh:Destroy()
	end
	c.parts, c.meshes = {}, {}
end

-- The mesh memory budget is full while building chunk `c`. Shrink the view to drop the
-- farthest ring of built chunks (or the ring of `c`, if no built chunk is farther), so the
-- chunks nearest the camera always find room. `update` widens the view again later.
local function budgetFull(self: Renderer, c: ChunkState)
	local now = os.clock()
	self.budgetHits += 1
	self.settledAt = now
	if self.budgetMeshes == nil then
		self.budgetMeshes, self.budgetTriangles = self.meshCount, self.triangles
	end
	local far = columnDistance(c.cx, c.cy, self.camX, self.camY)
	for _, other in self.chunks do
		if #other.parts > 0 then
			far = math.max(far, columnDistance(other.cx, other.cy, self.camX, self.camY))
		end
	end
	local limit = math.max(0, far - 0.5)
	if limit < self.viewLimit then
		self.viewLimit = limit
		-- Re-plan on the next update: unloading the far ring frees its meshes.
		self.lastCentre = { math.huge, math.huge }
		warn(
			`mesh memory budget full at {self.meshCount} meshes, {self.triangles // 1000}k triangles: view distance {math.floor(limit)} m`
		)
	end
	c.retryAt = now + 0.2 + 0.3 * math.random()
end

function Renderer.buildChunk(self: Renderer, c: ChunkState)
	local version = c.version
	local damagedCells = self.damagedCells
	local w = self.world
	local data = Mesher.build(self.world, c.cx, c.cy, c.cz, self.damage, function(cx, cy, cz)
		return damagedCells[cx + w.cellsX * (cy + w.cellsY * cz)] == true
	end)
	data.opaque = Mesher.merge(data.opaque)
	data.water = Mesher.merge(data.water)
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
			local reason = err or "unknown error"
			self.failures += 1
			self.lastError = reason
			if isBudgetError(reason) then
				budgetFull(self, c)
			else
				warn(`could not build chunk {c.cx},{c.cy},{c.cz}: {reason}`)
				c.retryAt = os.clock() + 1 + math.random()
			end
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
			p:PivotTo(centre)
			p.Parent = self.folder
		end
		clearChunk(self, c)
		c.parts, c.meshes = parts, meshes
		self.meshCount += #meshes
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

-- A region arrived: rebuild the chunks that read from it.
function Renderer.regionLoaded(self: Renderer, rx: number, ry: number)
	local per = REGION // CHUNK
	local maxZ = (self.world.cellsZ - 1) // CHUNK
	for cy = ry * per - 1, ry * per + per do
		for cx = rx * per - 1, rx * per + per do
			for cz = 0, maxZ do
				local c = self.chunks[chunkKey(cx, cy, cz)]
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

-- A region was dropped: its chunks show nothing until it loads again.
function Renderer.regionUnloaded(self: Renderer, rx: number, ry: number)
	local per = REGION // CHUNK
	local maxZ = (self.world.cellsZ - 1) // CHUNK
	for cy = ry * per, ry * per + per - 1 do
		for cx = rx * per, rx * per + per - 1 do
			for cz = 0, maxZ do
				local c = self.chunks[chunkKey(cx, cy, cz)]
				if c then
					clearChunk(self, c)
					c.built = 0
				end
			end
		end
	end
end

-- How many chunks may be built at once: each build holds a dynamic mesh that costs budget, so
-- fewer as the kept meshes fill it.
function Renderer.allowedInFlight(self: Renderer): number
	local steps = Renderer.IN_FLIGHT_STEPS
	if self.triangles < steps[1] then
		return Renderer.MAX_IN_FLIGHT
	elseif self.triangles < steps[2] then
		return 2
	end
	return 1
end

-- Keep chunks around the camera (meters) loaded and rebuild changed ones within the budget.
function Renderer.update(self: Renderer, camX: number, camY: number)
	local w = self.world
	self.camX, self.camY = camX, camY
	-- A while after the mesh memory budget last filled up, try a wider view again.
	if self.viewLimit < Renderer.VIEW_DISTANCE and os.clock() - self.settledAt > Renderer.GROW_AFTER then
		self.viewLimit = math.min(Renderer.VIEW_DISTANCE, self.viewLimit + CHUNK)
		self.settledAt = os.clock()
		self.lastCentre = { math.huge, math.huge }
	end
	-- Re-plan loaded chunks when the camera moved more than 4 m (or the view changed).
	if math.abs(camX - self.lastCentre[1]) + math.abs(camY - self.lastCentre[2]) > 4 then
		self.lastCentre = { camX, camY }
		local view = math.min(Renderer.VIEW_DISTANCE, self.viewLimit)
		local maxX, maxY, maxZ = w.cellsX // CHUNK - 1, w.cellsY // CHUNK - 1, (w.cellsZ - 1) // CHUNK
		local wanted = {}
		for cx = math.max(0, math.floor((camX - view) / CHUNK)), math.min(maxX, math.floor((camX + view) / CHUNK)) do
			for cy = math.max(0, math.floor((camY - view) / CHUNK)), math.min(maxY, math.floor((camY + view) / CHUNK)) do
				if columnDistance(cx, cy, camX, camY) <= view then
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
	local allowed = self:allowedInFlight()
	while #self.queue > 0 and self.inFlight < allowed and os.clock() - started < Renderer.BUDGET do
		local c = table.remove(self.queue, 1) :: ChunkState
		if c.retryAt > started then
			-- Failed recently; keep it queued for later.
			table.insert(deferred, c)
			continue
		end
		c.queued = false
		-- Chunks waiting for regions are queued again when those regions load.
		if self.chunks[c.key] == c and c.built < c.version and not c.building and self:columnReady(c.cx, c.cy) then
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
