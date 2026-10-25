--!strict
-- Distant terrain (see the `fit-mesh-budget` design): every chunk column in view that isn't
-- drawn in detail shows its top surface as boxes from `Shared.TopSurface`. The boxes are clones
-- of one shared cube whose faces carry BetterSpades' face shading in grey, tinted by each box's
-- colour, so they take nothing from the editable-mesh budget. They are there at once in every
-- direction, while the renderer builds detailed chunks near the player and where they look.

local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared:WaitForChild("Mesher"))
local TopSurface = require(Shared:WaitForChild("TopSurface"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local FarTerrain = {}
FarTerrain.__index = FarTerrain

-- Columns are kept within this horizontal distance of the camera (m), like the renderer's.
FarTerrain.VIEW_DISTANCE = 110
-- Time spent turning columns into boxes per frame (s): this share of the frame, at least
-- MIN_BUDGET and at most BUDGET, so higher frame rates keep their frames short.
FarTerrain.BUDGET = 0.002
FarTerrain.MIN_BUDGET = 0.0005
FarTerrain.BUDGET_SHARE = 0.12

local CHUNK = 16
local REGION = 64

type Column = {
	cx: number,
	cy: number,
	parts: { BasePart },
	built: boolean,
	dirty: boolean,
	shown: boolean,
	queued: boolean,
}

export type FarTerrain = typeof(setmetatable(
	{} :: {
		world: World.World,
		hasRegion: (rx: number, ry: number) -> boolean,
		folder: Folder,
		-- The box every part is cloned from; nil until made.
		template: BasePart?,
		templateMesh: EditableMesh?,
		columns: { [number]: Column },
		queue: { Column },
		lastCentre: { number },
		partCount: number,
		-- When `update` last ran (os.clock()), to size the budget to the frame.
		lastUpdate: number,
	},
	FarTerrain
))

-- A 1-stud cube with BetterSpades' face shading baked in as grey (Mesher.FACE_SHADE).
local function shadedCube(): EditableMesh?
	local em = AssetService:CreateEditableMesh({})
	if not em then
		return nil
	end
	local uv = em:AddUV(Vector2.zero)
	for f, face in Mesher.FACES do
		local n = Units.dirToRoblox(face.n[1], face.n[2], face.n[3])
		local u = Units.dirToRoblox(face.u[1], face.u[2], face.u[3])
		local v = Units.dirToRoblox(face.v[1], face.v[2], face.v[3])
		-- Counter-clockwise from outside when u × v points along n.
		if u:Cross(v):Dot(n) < 0 then
			u, v = v, u
		end
		local c, hu, hv = n * 0.5, u * 0.5, v * 0.5
		local ids = {
			em:AddVertex(c - hu - hv),
			em:AddVertex(c + hu - hv),
			em:AddVertex(c + hu + hv),
			em:AddVertex(c - hu + hv),
		}
		local shade = Mesher.FACE_SHADE[f]
		local colour = em:AddColor(Color3.new(shade, shade, shade), 1)
		local normal = em:AddNormal(n)
		for _, t in { { 1, 2, 3 }, { 1, 3, 4 } } do
			local id = em:AddTriangle(ids[t[1]], ids[t[2]], ids[t[3]])
			em:SetFaceColors(id, { colour, colour, colour })
			em:SetFaceNormals(id, { normal, normal, normal })
			em:SetFaceUVs(id, { uv, uv, uv })
		end
	end
	em:RemoveUnused()
	return em
end

local function plainPart(): BasePart
	local p = Instance.new("Part")
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

-- `hasRegion(rx, ry)` says whether a 64 m region of the world is loaded.
function FarTerrain.new(world: World.World, hasRegion: (rx: number, ry: number) -> boolean): FarTerrain
	local folder = Instance.new("Folder")
	folder.Name = "FarTerrain"
	folder.Parent = workspace
	local self: FarTerrain = setmetatable({
		world = world,
		hasRegion = hasRegion,
		folder = folder,
		template = nil,
		templateMesh = nil,
		columns = {},
		queue = {},
		lastCentre = { math.huge, math.huge },
		partCount = 0,
		lastUpdate = 0,
	}, FarTerrain) :: any
	task.spawn(function()
		-- One shaded cube for every box: a 12-triangle fixed-size mesh (the dynamic one it is
		-- copied from is freed at once). Plain parts if that fails.
		local template: BasePart
		local ok, err = pcall(function()
			local dynamic = shadedCube()
			assert(dynamic, "no editable mesh")
			local fixed = AssetService:CreateEditableMeshAsync(Content.fromObject(dynamic), { FixedSize = true })
			dynamic:Destroy()
			assert(fixed, "no fixed-size copy")
			self.templateMesh = fixed
			template = AssetService:CreateMeshPartAsync(Content.fromObject(fixed))
		end)
		if not ok then
			warn("distant terrain uses plain parts: " .. tostring(err))
			template = plainPart()
		end
		template.Anchored = true
		template.CanCollide = false
		template.CanQuery = false
		template.CanTouch = false
		template.CastShadow = false
		template.Material = Enum.Material.SmoothPlastic
		self.template = template
	end)
	return self
end

local function columnKey(cx: number, cy: number): number
	return cx + 4096 * cy
end

local function clearColumn(self: FarTerrain, col: Column)
	for _, p in col.parts do
		p:Destroy()
	end
	self.partCount -= #col.parts
	col.parts = {}
	col.built = false
end

local function buildColumn(self: FarTerrain, col: Column)
	local template = self.template :: BasePart
	clearColumn(self, col)
	for _, box in TopSurface.columnBoxes(self.world, col.cx, col.cy) do
		local p = template:Clone()
		p.Size = Vector3.new(box.x1 - box.x0, box.top - box.bottom, box.y1 - box.y0) * Units.STUDS_PER_METER
		p.CFrame = CFrame.new(Units.toRoblox((box.x0 + box.x1) / 2, (box.y0 + box.y1) / 2, (box.bottom + box.top) / 2))
		p.Color = Units.colour(box.rgb)
		if col.shown then
			p.Parent = self.folder
		end
		table.insert(col.parts, p)
	end
	self.partCount += #col.parts
	col.built = true
	col.dirty = false
end

local function setShown(self: FarTerrain, col: Column, shown: boolean)
	if col.shown == shown then
		return
	end
	col.shown = shown
	local parent = if shown then self.folder else nil
	for _, p in col.parts do
		p.Parent = parent
	end
end

-- Blocks changed in column (x, y) (blocks): its boxes are rebuilt.
function FarTerrain.markBlock(self: FarTerrain, x: number, y: number)
	local col = self.columns[columnKey(x // (CHUNK * 2), y // (CHUNK * 2))]
	if col then
		col.dirty = true
		if not col.queued then
			col.queued = true
			table.insert(self.queue, col)
		end
	end
end

-- A region arrived: (re)build the columns in it and next to it.
function FarTerrain.regionLoaded(self: FarTerrain, rx: number, ry: number)
	local per = REGION // CHUNK
	for cy = ry * per - 1, ry * per + per do
		for cx = rx * per - 1, rx * per + per do
			local col = self.columns[columnKey(cx, cy)]
			if col then
				col.dirty = true
				if not col.queued then
					col.queued = true
					table.insert(self.queue, col)
				end
			end
		end
	end
	self.lastCentre = { math.huge, math.huge }
end

-- A region was dropped: its columns go.
function FarTerrain.regionUnloaded(self: FarTerrain, rx: number, ry: number)
	local per = REGION // CHUNK
	for cy = ry * per, ry * per + per - 1 do
		for cx = rx * per, rx * per + per - 1 do
			local key = columnKey(cx, cy)
			local col = self.columns[key]
			if col then
				clearColumn(self, col)
				self.columns[key] = nil
			end
		end
	end
end

-- Keep columns around the camera (m) and show those `detailed(cx, cy)` says aren't drawn by
-- the renderer.
function FarTerrain.update(self: FarTerrain, camX: number, camY: number, detailed: (cx: number, cy: number) -> boolean)
	local w = self.world
	if math.abs(camX - self.lastCentre[1]) + math.abs(camY - self.lastCentre[2]) > 4 then
		self.lastCentre = { camX, camY }
		local view = FarTerrain.VIEW_DISTANCE
		local maxX, maxY = w.cellsX // CHUNK - 1, w.cellsY // CHUNK - 1
		local wanted: { [number]: boolean } = {}
		for cx = math.max(0, (camX - view) // CHUNK), math.min(maxX, (camX + view) // CHUNK) do
			for cy = math.max(0, (camY - view) // CHUNK), math.min(maxY, (camY + view) // CHUNK) do
				local dx = math.max(0, math.abs((cx + 0.5) * CHUNK - camX) - CHUNK / 2)
				local dy = math.max(0, math.abs((cy + 0.5) * CHUNK - camY) - CHUNK / 2)
				if dx * dx + dy * dy <= view * view and self.hasRegion(cx * CHUNK // REGION, cy * CHUNK // REGION) then
					local key = columnKey(cx, cy)
					wanted[key] = true
					if not self.columns[key] then
						local col: Column =
							{ cx = cx, cy = cy, parts = {}, built = false, dirty = true, shown = false, queued = true }
						self.columns[key] = col
						table.insert(self.queue, col)
					end
				end
			end
		end
		for key, col in self.columns do
			if not wanted[key] then
				clearColumn(self, col)
				self.columns[key] = nil
			end
		end
		table.sort(self.queue, function(a, b)
			local da = ((a.cx + 0.5) * CHUNK - camX) ^ 2 + ((a.cy + 0.5) * CHUNK - camY) ^ 2
			local db = ((b.cx + 0.5) * CHUNK - camX) ^ 2 + ((b.cy + 0.5) * CHUNK - camY) ^ 2
			return da < db
		end)
	end

	for _, col in self.columns do
		setShown(self, col, not detailed(col.cx, col.cy))
	end

	if not self.template then
		return
	end
	local started = os.clock()
	local frame = if self.lastUpdate > 0 then started - self.lastUpdate else 1 / 60
	self.lastUpdate = started
	local budget = math.clamp(frame * FarTerrain.BUDGET_SHARE, FarTerrain.MIN_BUDGET, FarTerrain.BUDGET)
	while #self.queue > 0 and os.clock() - started < budget do
		local col = table.remove(self.queue, 1) :: Column
		col.queued = false
		if self.columns[columnKey(col.cx, col.cy)] == col and col.dirty then
			buildColumn(self, col)
		end
	end
end

function FarTerrain.destroy(self: FarTerrain)
	for _, col in self.columns do
		clearColumn(self, col)
	end
	self.folder:Destroy()
	if self.templateMesh then
		self.templateMesh:Destroy()
	end
end

return FarTerrain
