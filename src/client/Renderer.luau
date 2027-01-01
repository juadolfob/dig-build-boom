--!strict
-- Draws the world as mesh chunks (see `client/rendering` and the `pivot-to-roblox` design):
-- 16 m chunks within the view distance, rebuilt nearest-first under a per-frame time budget,
-- with BetterSpades shading baked into vertex colours by the shared mesher, and faces merged
-- first (without changing the picture) so the same view needs fewer triangles.
--
-- Mesh memory (measured in Studio, see the `fit-mesh-budget` and `bake-chunk-meshes` designs):
-- editable meshes share a client budget of about 70 000 triangles on a desktop (fixed-size
-- meshes cost their triangle count, each dynamic mesh alive a flat ~10 000, at most 8 alive),
-- but meshes baked into static content (`CreateDataModelContentAsync`) take nothing from it.
-- So each mesh is built dynamic, and then:
-- - baked, for a chunk nobody changed lately ("cold"): its MeshPart shows about two frames
--   later and the chunk holds nothing from the budget;
-- - copied into a fixed-size mesh that the chunk keeps, for a chunk changed in the last few
--   seconds ("hot"): it shows in the same frame, and once its changes settle it is baked from
--   that copy, which is then freed.
-- The budget only holds hot chunks and builds in progress, within a capacity learned from it
-- (lowered when it fills up, probed upward now and then). Chunks that leave the view are
-- parked (hidden but kept) until their region unloads, since a discarded bake keeps its disk
-- space for the rest of the session. If baking keeps failing, every chunk stays editable as
-- before: ranked (`Shared.ViewPlan`: near the camera and toward where it looks first), kept in
-- that order while they fit the capacity, and the rest left to `client/FarTerrain`'s boxes.
--
-- The world streams in by 64 m regions (see `net/sync`): a chunk is only built once its region
-- and the regions its faces, corner shading and sun shadows read are loaded, and the chunks
-- around a region are rebuilt when it arrives.

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared:WaitForChild("Mesher"))
local ViewPlan = require(Shared:WaitForChild("ViewPlan"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local Renderer = {}
Renderer.__index = Renderer

-- Chunks are kept within this horizontal distance of the camera (m): where the fog ends
-- (`Effects.FOG_END`), since nothing further away is visible.
Renderer.VIEW_DISTANCE = 110
-- Time spent building meshes per frame (s): this share of the frame, at least MIN_BUDGET and
-- at most BUDGET, so higher frame rates keep their frames short. Chunks that are only loading
-- stop when it is used up and go on in the next frame; a chunk changed lately is built whole.
Renderer.BUDGET = 0.01
Renderer.MIN_BUDGET = 0.001
Renderer.BUDGET_SHARE = 0.25
-- Chunks being built at once (bakes, mesh copies and parts are made asynchronously). Each
-- holds one dynamic mesh while building, so fewer are built at once as editable meshes fill
-- the capacity (see `allowedInFlight`).
Renderer.MAX_IN_FLIGHT = 4
-- Budget a dynamic mesh takes while alive, in triangles of fixed-size meshes.
Renderer.DYNAMIC_COST = 10000
Renderer.WATER_TRANSPARENCY = 0.3
-- Quads per mesh: EditableMesh allows 20 000 triangles.
Renderer.MAX_QUADS = 9900
-- Editable-mesh triangles (kept meshes, plus DYNAMIC_COST per build) to aim for before the
-- budget is known, the least to fall back to, and how this capacity is probed upward (s
-- without a budget failure, triangles per step).
Renderer.START_CAPACITY = 60000
Renderer.MIN_CAPACITY = 15000
Renderer.PROBE_AFTER = 20
Renderer.PROBE_STEP = 4000
-- A chunk rebuilt within this long (s) of a block change in or next to it stays editable
-- ("hot"); it is baked once this long has passed since its last change.
Renderer.COOL_AFTER = 8
-- Most triangles hot chunks may hold (less while the capacity is low, see `hotCapacity`).
Renderer.HOT_TRIANGLES = 20000
-- Hot chunks being baked at once.
Renderer.MAX_COOLING = 2
-- Bakes failing in a row before the renderer stops baking and keeps every chunk editable.
Renderer.BAKE_FAILURES = 3
-- Most triangles drawn at once while baking: baked meshes take nothing from the budget, but
-- the device still draws them. The ranking leaves the rest to the distant terrain.
Renderer.MAX_DRAWN = 600000
-- A baked part is first drawn one frame after it is added, while a removed part disappears at
-- once (measured with `Stats.SceneTriangleCount`). So parts replaced by baked ones stay this
-- many frames, and at least this long (s), or the chunk would vanish for a frame.
Renderer.RETIRE_FRAMES = 3
Renderer.RETIRE_SECONDS = 0.05
-- Assumed triangles of a chunk that was never meshed (the average on Mesa after merging).
Renderer.GUESS_TRIANGLES = 400
-- Built chunks rank as if this much nearer, so chunks at the edge of the view cone don't flip
-- between built and evicted as the camera turns.
Renderer.KEEP_BIAS = 0.85
-- Re-plan after the view turned this much (radians) or this long (s).
Renderer.REPLAN_TURN = math.rad(10)
Renderer.REPLAN_AFTER = 1

local CHUNK = Mesher.CHUNK_CELLS -- 16 m
local HALF = CHUNK / 2
local REGION = 64 -- m
-- The mesher reads 1 m around a chunk, and sun shadows up to 10 m toward −y.
local MARGIN, SUN_MARGIN = 1, 10
-- Quad corners lie on the chunk's 0.5 m grid: 0..32 steps per axis.
local GRID = CHUNK * 2 + 1
-- makeParts' error when the client's editable-mesh memory budget is full, and the start of
-- its error when a bake failed.
local BUDGET_FULL = "memory budget full"
local BAKE_FAILED = "bake: "
-- Error that ends the meshing of a chunk that changed or isn't needed any more.
local OUTDATED = "outdated"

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
	-- While hot, the fixed-size editable mesh behind each part; empty once baked.
	meshes: { EditableMesh },
	version: number,
	built: number,
	queued: boolean,
	building: boolean,
	-- After a failed build, don't retry before this time (os.clock()).
	retryAt: number,
	-- Triangles drawn, and those held in editable meshes (all of them while hot, else 0).
	triangles: number,
	editable: number,
	-- Last block change in or next to the chunk, and a time before which its builds are baked
	-- even if hot (os.clock()).
	editedAt: number,
	coldUntil: number,
	-- Being baked from its editable meshes; out of view (parts hidden but kept).
	cooling: boolean,
	parked: boolean,
	-- Frame (`frames`) from which its parts are surely drawn: baked parts show a frame late, so
	-- the distant terrain keeps covering a chunk shown for the first time until then.
	shownFrom: number,
	-- Triangles the chunk had when last meshed (nil if never), its distance and rank (m).
	lastTriangles: number?,
	dist: number,
	eff: number,
	wanted: boolean,
}

export type Renderer = typeof(setmetatable(
	{} :: {
		world: World.World,
		hasRegion: (rx: number, ry: number) -> boolean,
		folder: Folder,
		chunks: { [number]: ChunkState },
		-- Chunks holding editable meshes, by key.
		hot: { [number]: ChunkState },
		-- Parts replaced by baked ones (and the editable meshes behind them), kept until the
		-- baked ones are drawn (see RETIRE_FRAMES).
		retired: { { parts: { MeshPart }, meshes: { EditableMesh }, frames: number, at: number } },
		queue: { ChunkState },
		inFlight: number,
		-- Builds resting until the next frame, oldest first, when they have to rest in this one
		-- (os.clock()), and whether a loading chunk is being meshed (one at a time).
		resting: { thread },
		deadline: number,
		meshing: boolean,
		-- Whether chunks are baked (false after BAKE_FAILURES failures in a row), and that count.
		baking: boolean,
		bakeFailures: number,
		-- Hot chunks being baked.
		coolingCount: number,
		damage: (x: number, y: number, z: number) -> number,
		damagedCells: { [number]: boolean },
		-- Camera position and facing at the last plan, and when it was made.
		planX: number,
		planY: number,
		planFx: number,
		planFy: number,
		plannedAt: number,
		-- When `update` last ran (os.clock()), to size the build budget to the frame, and how many
		-- times it has run.
		lastUpdate: number,
		frames: number,
		-- Editable-mesh triangles that fit the budget (learned), and when it last changed.
		capacity: number,
		capacityChangedAt: number,
		-- Chunks in view that don't fit (drawn as distant terrain).
		unwanted: number,
		-- Farthest detailed chunk toward the view and away from it (m), for the overlay.
		detailFront: number,
		detailBehind: number,
		failures: number,
		lastError: string?,
		-- Triangles drawn; triangles and meshes kept editable.
		triangles: number,
		editableTriangles: number,
		meshCount: number,
		budgetHits: number,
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
		hot = {},
		retired = {},
		queue = {},
		inFlight = 0,
		resting = {},
		deadline = 0,
		meshing = false,
		baking = true,
		bakeFailures = 0,
		coolingCount = 0,
		damage = damage,
		damagedCells = {},
		planX = math.huge,
		planY = math.huge,
		planFx = 1,
		planFy = 0,
		plannedAt = 0,
		lastUpdate = 0,
		frames = 0,
		capacity = Renderer.START_CAPACITY,
		capacityChangedAt = os.clock(),
		unwanted = 0,
		detailFront = 0,
		detailBehind = 0,
		failures = 0,
		lastError = nil,
		triangles = 0,
		editableTriangles = 0,
		meshCount = 0,
		budgetHits = 0,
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

-- Chunks in view, queued for building, and parked.
function Renderer.chunkCount(self: Renderer): (number, number, number)
	local n, parked = 0, 0
	for _, c in self.chunks do
		if c.parked then
			parked += 1
		else
			n += 1
		end
	end
	return n, #self.queue, parked
end

-- Mesh parts on screen: baked, and still editable.
function Renderer.partCounts(self: Renderer): (number, number)
	local baked, editable = 0, 0
	for _, c in self.chunks do
		if c.parked then
			continue
		elseif #c.meshes > 0 then
			editable += #c.parts
		else
			baked += #c.parts
		end
	end
	return baked, editable
end

-- Mark the chunk of a block (and neighbours touching it) for rebuilding, ahead of chunks that
-- are only loading.
function Renderer.markBlock(self: Renderer, x: number, y: number, z: number)
	local now = os.clock()
	-- Faces, corner shading and sun shadow reach into neighbouring chunks.
	for dz = -1, 1 do
		for dy = -1, 1 do
			for dx = -1, 1 do
				local nx, ny, nz = (x + dx * 2) // (CHUNK * 2), (y + dy * 2) // (CHUNK * 2), (z + dz * 2) // (CHUNK * 2)
				local c = self.chunks[chunkKey(nx, ny, nz)]
				if c then
					c.version += 1
					c.editedAt = now
					if not c.queued then
						c.queued = true
						table.insert(self.queue, 1, c)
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
-- own vertex, colour, normal and UV). `rest` as in `Mesher.merge`.
local function newMesh(
	quads: Mesher.Quads,
	first: number,
	last: number,
	rest: (() -> ())?
): (EditableMesh?, Vector3)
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
	local faceNormals: { { number } } = {}
	for f = 1, 6 do
		local id = em:AddNormal(NORMALS[f])
		faceNormals[f] = { id, id, id }
	end
	local uv = em:AddUV(Vector2.zero)
	local uvs = { uv, uv, uv }
	local ids = table.create(4, 0)
	local colours = table.create(4, 0)
	for i = first, last do
		if rest and i % 16 == 0 then
			rest()
		end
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
		local normals = faceNormals[f]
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

-- Static content baked from `em`, which takes nothing from the budget; or nil and why the bake
-- failed. Yields about a frame.
local function bake(em: EditableMesh): (Content?, string?)
	local ok, result, content = pcall(function()
		return AssetService:CreateDataModelContentAsync(Content.fromObject(em))
	end)
	if not ok then
		return nil, tostring(result)
	elseif result ~= Enum.CreateContentResult.Success then
		return nil, tostring(result)
	end
	return content :: Content, nil
end

-- Options for CreateMeshPartAsync: precise render fidelity (no automatic level of detail)
-- when this Roblox version accepts it.
local partOptions: { [string]: any }? = nil

local function createPart(content: Content): MeshPart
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

local function isBakeError(err: string): boolean
	return string.sub(err, 1, #BAKE_FAILED) == BAKE_FAILED
end

-- What every chunk part is: drawn only (no collisions, queries or shadows) and white, so the
-- vertex colours show as they are.
local function setupPart(mp: MeshPart, transparency: number)
	mp.Anchored = true
	mp.CanCollide = false
	mp.CanQuery = false
	mp.CanTouch = false
	mp.CastShadow = false
	mp.Material = Enum.Material.SmoothPlastic
	mp.Color = Color3.new(1, 1, 1)
	mp.Transparency = transparency
end

-- Turn quads into one or more mesh parts (each under the triangle limit): baked, or, when
-- `editable`, each with the fixed-size editable mesh it shows (returned alongside, in the same
-- order). Returns nil and the error if any of them could not be made (nothing is left behind
-- in that case).
local function makeParts(
	quads: Mesher.Quads,
	transparency: number,
	editable: boolean,
	rest: (() -> ())?
): ({ MeshPart }?, { EditableMesh }?, string?)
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
		local ok, result, offset = pcall(newMesh, quads, first, last, rest)
		if not ok then
			return fail("mesh: " .. tostring(result))
		end
		local em = result :: EditableMesh?
		if not em then
			return fail(BUDGET_FULL)
		end
		local content: Content
		if editable then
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
			content = Content.fromObject(fixed)
		else
			local baked, reason = bake(em)
			em:Destroy()
			if not baked then
				return fail(BAKE_FAILED .. tostring(reason))
			end
			content = baked
		end
		local okPart, part = pcall(createPart, content)
		if not okPart then
			return fail("mesh part: " .. tostring(part))
		end
		local mp = part :: MeshPart
		setupPart(mp, transparency)
		-- The mesh is centred on its own box, `offset` from the chunk centre: pivot on the chunk
		-- centre so `PivotTo(chunk centre)` places it.
		mp.PivotOffset = CFrame.new(-offset)
		table.insert(parts, mp)
		first = last + 1
	end
	return parts, meshes, nil
end

-- Destroy parts and the editable meshes behind them, or, when baked parts replace them
-- (`untilBakedShow`), a few frames later, once the baked ones are drawn.
local function release(
	self: Renderer,
	parts: { MeshPart },
	meshes: { EditableMesh },
	untilBakedShow: boolean?
)
	if untilBakedShow and #parts > 0 then
		table.insert(self.retired, {
			parts = parts,
			meshes = meshes,
			frames = Renderer.RETIRE_FRAMES,
			at = os.clock() + Renderer.RETIRE_SECONDS,
		})
		return
	end
	for _, part in parts do
		part:Destroy()
	end
	for _, mesh in meshes do
		mesh:Destroy()
	end
end

local function clearChunk(self: Renderer, c: ChunkState, untilBakedShow: boolean?)
	self.triangles -= c.triangles
	self.editableTriangles -= c.editable
	self.meshCount -= #c.meshes
	c.triangles, c.editable = 0, 0
	self.hot[c.key] = nil
	release(self, c.parts, c.meshes, untilBakedShow)
	c.parts, c.meshes = {}, {}
end

-- The mesh memory budget was full while building chunk `c`: what editable meshes hold now
-- (kept ones, and the other builds' dynamic meshes) is about all that fits, so that becomes
-- the capacity. Fewer chunks are then built at once and hot chunks over the new limit are
-- baked (or, without baking, the plan drops the lowest-ranked chunks); `c`'s retry is baked.
local function budgetFull(self: Renderer, c: ChunkState)
	local now = os.clock()
	self.budgetHits += 1
	local used = self.editableTriangles + Renderer.DYNAMIC_COST * self.inFlight
	local capacity = math.max(Renderer.MIN_CAPACITY, used - 2000)
	if capacity < self.capacity then
		warn(`mesh budget full at {self.meshCount} editable meshes, {used // 1000}k triangles: keeping {capacity // 1000}k`)
		self.capacity = capacity
	end
	self.capacityChangedAt = now
	self.plannedAt = 0
	c.coldUntil = now + Renderer.COOL_AFTER
	c.retryAt = now + 0.2 + 0.3 * math.random()
end

-- A bake failed (`reason`): after BAKE_FAILURES in a row, stop baking and keep every chunk
-- editable within the capacity, as before baking existed.
local function bakeFailed(self: Renderer, reason: string)
	self.bakeFailures += 1
	if self.baking and self.bakeFailures >= Renderer.BAKE_FAILURES then
		self.baking = false
		self.plannedAt = 0
		warn(`baking chunk meshes failed {self.bakeFailures} times ({reason}): keeping them editable, within the mesh budget`)
	end
end

-- Queue a chunk for another build: ahead of loading chunks if it changed lately.
local function requeue(self: Renderer, c: ChunkState)
	if self.chunks[c.key] ~= c or c.queued then
		return
	end
	c.queued = true
	if os.clock() - c.editedAt < Renderer.COOL_AFTER then
		table.insert(self.queue, 1, c)
	else
		table.insert(self.queue, c)
	end
end

-- The quads of a chunk. When it may rest, it gives up (OUTDATED) if the chunk changes or leaves
-- the view meanwhile.
local function meshChunk(self: Renderer, c: ChunkState, rest: (() -> ())?): Mesher.MeshData
	local version = c.version
	local damagedCells = self.damagedCells
	local w = self.world
	local pause = rest
		and function()
			(rest :: () -> ())()
			if c.version ~= version or self.chunks[c.key] ~= c or not c.wanted then
				error(OUTDATED, 0)
			end
		end
	local data = Mesher.build(w, c.cx, c.cy, c.cz, self.damage, function(cx, cy, cz)
		return damagedCells[cx + w.cellsX * (cy + w.cellsY * cz)] == true
	end, pause)
	data.opaque = Mesher.merge(data.opaque, pause)
	data.water = Mesher.merge(data.water, pause)
	return data
end

-- Turn the quads of chunk `c`, meshed at `version`, into parts and show them instead of the old
-- ones. Yields.
local function showChunk(
	self: Renderer,
	c: ChunkState,
	version: number,
	data: Mesher.MeshData,
	rest: (() -> ())?
)
	local triangles = (data.opaque.count + data.water.count) * 2
	c.lastTriangles = triangles
	-- Meshed bigger than planned and it doesn't fit: leave it to the distant terrain until the
	-- next plan (chunks within NEAR always try).
	if c.dist > ViewPlan.NEAR and self.triangles - c.triangles + triangles > self:planCapacity() then
		c.wanted = false
		c.building = false
		self.plannedAt = 0
		return
	end
	-- A chunk changed lately stays editable while hot chunks fit, so the change shows in this
	-- frame; everything else is baked.
	local now = os.clock()
	local editable = not self.baking
		or (
			now - c.editedAt < Renderer.COOL_AFTER
			and now >= c.coldUntil
			and self.editableTriangles - c.editable + triangles <= self:hotCapacity()
		)
	self.inFlight += 1
	local parts, meshes, err = makeParts(data.opaque, 0, editable, rest)
	if parts and meshes then
		local wParts, wMeshes, wErr = makeParts(data.water, Renderer.WATER_TRANSPARENCY, editable, rest)
		if wParts and wMeshes then
			for _, p in wParts do
				table.insert(parts, p)
			end
			for _, m in wMeshes do
				table.insert(meshes, m)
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
		if isBakeError(reason) then
			bakeFailed(self, string.sub(reason, #BAKE_FAILED + 1))
			c.retryAt = os.clock() + 0.5 + math.random()
		elseif isBudgetError(reason) then
			budgetFull(self, c)
		else
			warn(`could not build chunk {c.cx},{c.cy},{c.cz}: {reason}`)
			c.retryAt = os.clock() + 1 + math.random()
		end
		requeue(self, c)
		return
	end
	if self.chunks[c.key] ~= c or (c.parked and #meshes > 0) then
		-- Unloaded meanwhile, or left the view (editable meshes aren't kept out of view).
		for _, p in parts do
			p:Destroy()
		end
		for _, m in meshes do
			m:Destroy()
		end
		return
	end
	if not editable and #parts > 0 then
		self.bakeFailures = 0
	end
	local centre = CFrame.new(Units.toRoblox((c.cx + 0.5) * CHUNK, (c.cy + 0.5) * CHUNK, (c.cz + 0.5) * CHUNK))
	for _, p in parts do
		p:PivotTo(centre)
		p.Parent = if c.parked then nil else self.folder
	end
	-- Baked parts show a frame late: the old ones stay until then, and a chunk shown for the
	-- first time stays covered by the distant terrain until then.
	if not editable and #parts > 0 and #c.parts == 0 then
		c.shownFrom = self.frames + Renderer.RETIRE_FRAMES
	end
	clearChunk(self, c, not editable)
	c.parts, c.meshes = parts, meshes
	c.built = version
	c.triangles = triangles
	c.editable = if #meshes > 0 then triangles else 0
	self.triangles += c.triangles
	self.editableTriangles += c.editable
	self.meshCount += #meshes
	if #meshes > 0 then
		self.hot[c.key] = c
	end
	-- Changed again while building: queue another pass.
	if c.built < c.version then
		requeue(self, c)
	end
end

function Renderer.buildChunk(self: Renderer, c: ChunkState)
	local version = c.version
	-- Changed lately: shown in this frame. Loading chunks may take several.
	local rest: (() -> ())? = nil
	if os.clock() - c.editedAt >= Renderer.COOL_AFTER then
		self.meshing = true
		rest = function()
			if os.clock() >= self.deadline then
				table.insert(self.resting, coroutine.running())
				coroutine.yield()
			end
		end
	end
	c.building = true
	task.spawn(function()
		local ok, result: any = pcall(meshChunk, self, c, rest)
		if rest then
			self.meshing = false
		end
		if ok then
			showChunk(self, c, version, result, rest)
			return
		end
		c.building = false
		if result ~= OUTDATED then
			warn(`could not mesh chunk {c.cx},{c.cy},{c.cz}: {result}`)
			self.failures += 1
			self.lastError = tostring(result)
			c.retryAt = os.clock() + 1 + math.random()
		end
		requeue(self, c)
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

-- A region was dropped: its chunks show nothing until it loads again, and parked ones go.
function Renderer.regionUnloaded(self: Renderer, rx: number, ry: number)
	local per = REGION // CHUNK
	local maxZ = (self.world.cellsZ - 1) // CHUNK
	for cy = ry * per, ry * per + per - 1 do
		for cx = rx * per, rx * per + per - 1 do
			for cz = 0, maxZ do
				local key = chunkKey(cx, cy, cz)
				local c = self.chunks[key]
				if c then
					clearChunk(self, c)
					c.built = 0
					-- A build going on reads blocks that are gone.
					c.version += 1
					if c.parked then
						self.chunks[key] = nil
					end
				end
			end
		end
	end
end

-- How many chunks may be built at once: each build holds a dynamic mesh that costs
-- DYNAMIC_COST of budget, so one, plus one more per DYNAMIC_COST of capacity that editable
-- meshes leave free.
function Renderer.allowedInFlight(self: Renderer): number
	local free = self.capacity - self.editableTriangles
	return math.clamp(1 + free // Renderer.DYNAMIC_COST, 1, Renderer.MAX_IN_FLIGHT)
end

-- Triangles hot chunks may hold: up to HOT_TRIANGLES, leaving room in the capacity for two
-- builds.
function Renderer.hotCapacity(self: Renderer): number
	return math.clamp(self.capacity - 2 * Renderer.DYNAMIC_COST, 0, Renderer.HOT_TRIANGLES)
end

-- Triangles of kept chunks the plan allows: what the device draws while baking, the editable
-- capacity otherwise.
function Renderer.planCapacity(self: Renderer): number
	return if self.baking then Renderer.MAX_DRAWN else self.capacity
end

-- Whether chunk column (cx, cy) is fully drawn in detail (every chunk of it built, kept, and
-- drawn: see `shownFrom`).
function Renderer.columnDetailed(self: Renderer, cx: number, cy: number): boolean
	local maxZ = (self.world.cellsZ - 1) // CHUNK
	for cz = 0, maxZ do
		local c = self.chunks[chunkKey(cx, cy, cz)]
		if not c or c.built == 0 or c.shownFrom > self.frames then
			return false
		end
	end
	return true
end

-- Rank every chunk in view and decide which get detail (see the header). Chunks that no longer
-- fit are evicted, and the distant terrain draws them; chunks out of view are parked.
function Renderer.plan(self: Renderer, camX: number, camY: number, fx: number, fy: number)
	local w = self.world
	local view = Renderer.VIEW_DISTANCE
	local maxX, maxY, maxZ = w.cellsX // CHUNK - 1, w.cellsY // CHUNK - 1, (w.cellsZ - 1) // CHUNK
	local present: { [number]: boolean } = {}
	for cx = math.max(0, math.floor((camX - view) / CHUNK)), math.min(maxX, math.floor((camX + view) / CHUNK)) do
		for cy = math.max(0, math.floor((camY - view) / CHUNK)), math.min(maxY, math.floor((camY + view) / CHUNK)) do
			local dist = columnDistance(cx, cy, camX, camY)
			if dist <= view then
				local eff = ViewPlan.effectiveDistance(cx, cy, camX, camY, fx, fy)
				for cz = 0, maxZ do
					local key = chunkKey(cx, cy, cz)
					present[key] = true
					local c = self.chunks[key]
					if not c then
						c = {
							key = key,
							cx = cx,
							cy = cy,
							cz = cz,
							parts = {},
							meshes = {},
							version = 1,
							built = 0,
							queued = false,
							building = false,
							retryAt = 0,
							triangles = 0,
							editable = 0,
							editedAt = -math.huge,
							coldUntil = 0,
							cooling = false,
							parked = false,
							shownFrom = 0,
							lastTriangles = nil,
							dist = dist,
							eff = eff,
							wanted = false,
						}
						self.chunks[key] = c
					end
					c.dist, c.eff = dist, eff
				end
			end
		end
	end
	local list: { ChunkState } = {}
	for _, c in self.chunks do
		if present[c.key] then
			if c.parked then
				-- Back in view: shown again at once (and rebuilt below if it changed meanwhile).
				c.parked = false
				for _, p in c.parts do
					p.Parent = self.folder
				end
				c.shownFrom = self.frames + Renderer.RETIRE_FRAMES
			end
			table.insert(list, c)
		elseif not c.parked then
			-- Out of view: hidden but kept until its region unloads, so coming back needs no new
			-- bake. Editable meshes are freed instead, for the budget.
			c.parked = true
			c.wanted = false
			if #c.meshes > 0 then
				clearChunk(self, c)
				c.built = 0
			else
				for _, p in c.parts do
					p.Parent = nil
				end
			end
		end
	end
	local function rank(c: ChunkState): number
		return if c.built > 0 then c.eff * Renderer.KEEP_BIAS else c.eff
	end
	table.sort(list, function(a, b)
		local ra, rb = rank(a), rank(b)
		if ra ~= rb then
			return ra < rb
		end
		return a.cz < b.cz
	end)
	local costs, distances = table.create(#list, 0), table.create(#list, 0)
	for i, c in list do
		costs[i] = c.lastTriangles or Renderer.GUESS_TRIANGLES
		distances[i] = c.dist
	end
	local keep = ViewPlan.fit(costs, distances, self:planCapacity())
	local queue: { ChunkState } = {}
	self.unwanted, self.detailFront, self.detailBehind = 0, 0, 0
	for i, c in list do
		c.wanted = keep[i]
		c.queued = false
		if c.wanted then
			if c.eff == c.dist then
				self.detailFront = math.max(self.detailFront, c.dist)
			else
				self.detailBehind = math.max(self.detailBehind, c.dist)
			end
			if c.built < c.version and not c.building then
				c.queued = true
				table.insert(queue, c)
			end
		else
			self.unwanted += 1
			if c.built > 0 and not c.building then
				-- Evicted: its budget goes to better-ranked chunks; rebuilt if wanted again.
				clearChunk(self, c)
				c.built = 0
			end
		end
	end
	self.queue = queue
	self.planX, self.planY, self.planFx, self.planFy = camX, camY, fx, fy
	self.plannedAt = os.clock()
end

-- Bake hot chunk `c` from its fixed-size meshes (no meshing again) and free them once the
-- baked parts have replaced the editable ones.
local function cool(self: Renderer, c: ChunkState)
	c.cooling = true
	self.coolingCount += 1
	local oldParts, meshes = c.parts, c.meshes
	task.spawn(function()
		local parts: { MeshPart } = {}
		local err: string? = nil
		for i, fixed in meshes do
			local content, reason = bake(fixed)
			if not content then
				err = BAKE_FAILED .. tostring(reason)
				break
			end
			local ok, part = pcall(createPart, content)
			if not ok then
				err = "mesh part: " .. tostring(part)
				break
			end
			local old = oldParts[i]
			setupPart(part, old.Transparency)
			part.PivotOffset = old.PivotOffset
			part.CFrame = old.CFrame
			table.insert(parts, part)
		end
		c.cooling = false
		self.coolingCount -= 1
		if self.chunks[c.key] ~= c or c.parts ~= oldParts or err then
			-- Rebuilt, cleared or unloaded meanwhile, or failed: keep what is shown.
			for _, p in parts do
				p:Destroy()
			end
			if err and c.parts == oldParts then
				self.failures += 1
				self.lastError = err
				if isBakeError(err) then
					bakeFailed(self, string.sub(err, #BAKE_FAILED + 1))
				end
				-- Try again after another wait.
				c.editedAt = os.clock()
			end
			return
		end
		self.bakeFailures = 0
		for _, p in parts do
			p.Parent = if c.parked then nil else self.folder
		end
		-- The editable parts stay until the baked ones are drawn.
		release(self, oldParts, meshes, true)
		self.editableTriangles -= c.editable
		self.meshCount -= #meshes
		c.parts, c.meshes, c.editable = parts, {}, 0
		self.hot[c.key] = nil
	end)
end

-- Bake hot chunks whose changes have settled, the longest settled first, and more while hot
-- chunks hold more than they may (see `hotCapacity`).
local function coolChunks(self: Renderer, now: number)
	if not self.baking or self.coolingCount >= Renderer.MAX_COOLING then
		return
	end
	local ready: { ChunkState } = {}
	for _, c in self.hot do
		if not c.cooling and not c.building and c.built == c.version then
			table.insert(ready, c)
		end
	end
	table.sort(ready, function(a, b)
		return a.editedAt < b.editedAt
	end)
	local over = self.editableTriangles - self:hotCapacity()
	for _, c in ready do
		if
			self.coolingCount >= Renderer.MAX_COOLING
			or (now - c.editedAt < Renderer.COOL_AFTER and over <= 0)
		then
			break
		end
		over -= c.editable
		cool(self, c)
	end
end

-- Keep the chunks around the camera (m; facing the horizontal unit vector (fx, fy)) planned,
-- and build wanted ones within the time budget.
function Renderer.update(self: Renderer, camX: number, camY: number, fx: number, fy: number)
	local now = os.clock()
	self.frames += 1
	-- Parts replaced by baked ones go once those are drawn.
	for i = #self.retired, 1, -1 do
		local r = self.retired[i]
		r.frames -= 1
		if r.frames <= 0 and now >= r.at then
			release(self, r.parts, r.meshes)
			table.remove(self.retired, i)
		end
	end
	-- Now and then try a bigger capacity: while chunks are left out, or, when baking, until it
	-- is back where it started after a budget failure.
	local wantsMore = if self.baking then self.capacity < Renderer.START_CAPACITY else self.unwanted > 0
	if wantsMore and now - self.capacityChangedAt > Renderer.PROBE_AFTER then
		self.capacity += Renderer.PROBE_STEP
		self.capacityChangedAt = now
		self.plannedAt = 0
	end
	local moved = math.abs(camX - self.planX) + math.abs(camY - self.planY) > 4
	local turned = fx * self.planFx + fy * self.planFy < math.cos(Renderer.REPLAN_TURN)
	if moved or turned or now - self.plannedAt > Renderer.REPLAN_AFTER then
		self:plan(camX, camY, fx, fy)
	end
	coolChunks(self, now)

	local frame = if self.lastUpdate > 0 then now - self.lastUpdate else 1 / 60
	self.lastUpdate = now
	local budget = math.clamp(frame * Renderer.BUDGET_SHARE, Renderer.MIN_BUDGET, Renderer.BUDGET)
	local started = os.clock()
	self.deadline = started + budget
	-- Go on with the builds that rested.
	local resting = self.resting
	self.resting = {}
	for _, build in resting do
		if os.clock() < self.deadline then
			task.spawn(build)
		else
			table.insert(self.resting, build)
		end
	end
	local deferred = {}
	local allowed = self:allowedInFlight()
	while #self.queue > 0 and self.inFlight < allowed and os.clock() < self.deadline do
		if self.meshing and now - self.queue[1].editedAt >= Renderer.COOL_AFTER then
			break
		end
		local c = table.remove(self.queue, 1) :: ChunkState
		if c.retryAt > started then
			-- Failed recently; keep it queued for later.
			table.insert(deferred, c)
			continue
		end
		c.queued = false
		-- Chunks waiting for regions are queued again when those regions load.
		if
			self.chunks[c.key] == c
			and c.wanted
			and c.built < c.version
			and not c.building
			and self:columnReady(c.cx, c.cy)
		then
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
	for _, r in self.retired do
		release(self, r.parts, r.meshes)
	end
	self.retired = {}
	self.folder:Destroy()
end

return Renderer
