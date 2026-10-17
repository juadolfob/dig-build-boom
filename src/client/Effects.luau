--!strict
-- Visual feedback in the world: tracers, block debris, grenades and explosions, the ghost
-- block and spade previews (see `tools/building`, `tools/spade`), the fog-coloured sky and
-- underwater fog (see `client/rendering`).

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Block = require(Shared:WaitForChild("Block"))
local Building = require(Shared:WaitForChild("Building"))
local Grenade = require(Shared:WaitForChild("Grenade"))
local Ray = require(Shared:WaitForChild("Ray"))
local Tools = require(Shared:WaitForChild("Tools"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local Effects = {}
Effects.__index = Effects

-- Linear fog from 0 to 110 m stays within 0.1 of BetterSpades' EXP2 fog (see design).
Effects.FOG_END = 110
Effects.UNDERWATER_FOG_END = 16
Effects.UNDERWATER_COLOUR = Color3.fromRGB(30, 70, 130)
Effects.SKY_DISTANCE = 300
Effects.TRACER_SECONDS = 0.12
Effects.TRACER_COLOUR = Color3.fromRGB(255, 230, 120)

type Timed = { part: Part, until_: number, velocity: Vector3?, grow: boolean? }

export type Effects = typeof(setmetatable(
	{} :: {
		folder: Folder,
		sky: { Part },
		timed: { Timed },
		grenadeParts: { [number]: Part },
		ghost: { Part },
		spadeBox: Part,
		spadeSelection: SelectionBox,
		spadeSmall: Part,
		seenShots: number,
		seenExplosions: number,
	},
	Effects
))

local function newPart(parent: Instance, size: Vector3, colour: Color3): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.Color = colour
	p.Parent = parent
	return p
end

function Effects.new(): Effects
	local folder = Instance.new("Folder")
	folder.Name = "Effects"
	folder.Parent = workspace

	-- No default sky or atmosphere: the sky is the fog colour (six far slabs, fully fogged).
	for _, child in Lighting:GetChildren() do
		if child:IsA("Sky") or child:IsA("Atmosphere") or child:IsA("Clouds") then
			child:Destroy()
		end
	end
	local sky = Instance.new("Sky")
	sky.CelestialBodiesShown = false
	sky.StarCount = 0
	sky.Parent = Lighting
	local slabs = {}
	for _ = 1, 6 do
		local slab = newPart(folder, Vector3.new(2400, 2400, 4), Color3.new(1, 1, 1))
		table.insert(slabs, slab)
	end

	local spadeBox = newPart(folder, Vector3.new(2, 2, 2), Color3.new(1, 1, 1))
	spadeBox.Transparency = 1
	local selection = Instance.new("SelectionBox")
	selection.Adornee = spadeBox
	selection.LineThickness = 0.03
	selection.Color3 = Color3.fromRGB(20, 20, 20)
	selection.Transparency = 0.2
	selection.Parent = spadeBox
	local small = newPart(folder, Vector3.new(1.04, 1.04, 1.04), Color3.new(1, 1, 1))
	small.Transparency = 1

	return setmetatable({
		folder = folder,
		sky = slabs,
		timed = {},
		grenadeParts = {},
		ghost = {},
		spadeBox = spadeBox,
		spadeSelection = selection,
		spadeSmall = small,
		seenShots = 0,
		seenExplosions = 0,
	}, Effects)
end

-- Fog and sky colour; underwater the fog is blue and short.
function Effects.fog(self: Effects, rgb: number, cameraInWater: boolean, cameraPos: Vector3)
	local colour = if cameraInWater then Effects.UNDERWATER_COLOUR else Units.colour(rgb)
	Lighting.FogColor = colour
	Lighting.FogStart = 0
	Lighting.FogEnd = (if cameraInWater then Effects.UNDERWATER_FOG_END else Effects.FOG_END) * 2
	local d = Effects.SKY_DISTANCE * 2
	local dirs = {
		Vector3.new(d, 0, 0),
		Vector3.new(-d, 0, 0),
		Vector3.new(0, d, 0),
		Vector3.new(0, -d, 0),
		Vector3.new(0, 0, d),
		Vector3.new(0, 0, -d),
	}
	local parts, cframes = {}, {}
	for i, slab in self.sky do
		slab.Color = colour
		table.insert(parts, slab)
		table.insert(cframes, CFrame.lookAt(cameraPos + dirs[i], cameraPos))
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

local function timed(self: Effects, part: Part, seconds: number, now: number, velocity: Vector3?)
	table.insert(self.timed, { part = part, until_ = now + seconds, velocity = velocity })
end

-- A bullet path: a thin bright line from `from` along `dir` to the first block (studs).
function Effects.tracer(self: Effects, world: World.World, origin: { number }, dir: { number }, visualFrom: Vector3?, now: number)
	local hit = Ray.castBlocks(world, origin[1], origin[2], origin[3], dir[1], dir[2], dir[3], Tools.BULLET_RANGE)
	local dist = if hit then hit.distance else Tools.BULLET_RANGE
	local to = Units.toRoblox(origin[1] + dir[1] * dist, origin[2] + dir[2] * dist, origin[3] + dir[3] * dist)
	local from = visualFrom or Units.toRoblox(origin[1], origin[2], origin[3])
	local length = (to - from).Magnitude
	if length < 0.5 then
		return
	end
	local line = newPart(self.folder, Vector3.new(0.06, 0.06, length), Effects.TRACER_COLOUR)
	line.Material = Enum.Material.Neon
	line.CFrame = CFrame.lookAt(from, to) * CFrame.new(0, 0, -length / 2)
	timed(self, line, Effects.TRACER_SECONDS, now)
	if hit then
		local colour = Units.colour(Block.colourAt(world:get(hit.x, hit.y, hit.z), hit.x, hit.y, hit.z, world.sizeZ))
		self:debris(to, colour, 4, 4, now)
	end
end

-- Small cubes flying out from a point.
function Effects.debris(self: Effects, at: Vector3, colour: Color3, count: number, speed: number, now: number)
	for _ = 1, count do
		local cube = newPart(self.folder, Vector3.new(0.2, 0.2, 0.2), colour)
		cube.CFrame = CFrame.new(at)
		local v = Vector3.new(math.random() - 0.5, math.random() * 0.8 + 0.2, math.random() - 0.5).Unit * speed * 2
		timed(self, cube, 0.6, now, v)
	end
end

function Effects.explosion(self: Effects, x: number, y: number, z: number, now: number)
	local at = Units.toRoblox(x, y, z)
	local ball = newPart(self.folder, Vector3.new(1, 1, 1), Color3.fromRGB(255, 200, 120))
	ball.Shape = Enum.PartType.Ball
	ball.Material = Enum.Material.Neon
	ball.CFrame = CFrame.new(at)
	table.insert(self.timed, { part = ball, until_ = now + 0.35, grow = true })
	self:debris(at, Color3.fromRGB(90, 90, 90), 14, 12, now)
end

-- Grenades in flight (by id); removes the ones no longer listed.
function Effects.showGrenades(self: Effects, list: { Grenade.Grenade })
	local seen = {}
	for _, g in list do
		seen[g.id] = true
		local part = self.grenadeParts[g.id]
		if not part then
			part = newPart(self.folder, Vector3.new(0.5, 0.7, 0.5), Color3.fromRGB(75, 83, 32))
			self.grenadeParts[g.id] = part
		end
		part.CFrame = CFrame.new(Units.toRoblox(g.x, g.y, g.z))
	end
	for id, part in self.grenadeParts do
		if not seen[id] then
			part:Destroy()
			self.grenadeParts[id] = nil
		end
	end
end

-- Ghost block: translucent copies of the cells the next placement fills (red if refused).
function Effects.ghostBlock(self: Effects, cells: { { number } }, rgb: number, refused: boolean)
	local colour = if refused then Color3.fromRGB(220, 40, 40) else Units.colour(rgb)
	while #self.ghost < #cells do
		local p = newPart(self.folder, Vector3.new(1, 1, 1), colour)
		p.Transparency = 0.55
		table.insert(self.ghost, p)
	end
	for i, p in self.ghost do
		local c = cells[i]
		if c then
			p.Transparency = 0.55
			p.Color = colour
			p.Size = Vector3.new(1.02, 1.02, 1.02)
			p.CFrame = CFrame.new(Units.toRoblox((c[1] + 0.5) * 0.5, (c[2] + 0.5) * 0.5, (c[3] + 0.5) * 0.5))
		else
			p.Transparency = 1
		end
	end
end

-- Spade preview: outline the aimed 1 m cube and highlight the aimed 0.5 m block.
function Effects.spadePreview(self: Effects, hit: Ray.BlockHit?)
	if not hit then
		self.spadeSelection.Visible = false
		self.spadeSmall.Transparency = 1
		return
	end
	local h = hit :: Ray.BlockHit
	local bx, by, bz = h.x // 2 * 2, h.y // 2 * 2, h.z // 2 * 2
	self.spadeBox.CFrame = CFrame.new(Units.toRoblox((bx + 1) * 0.5, (by + 1) * 0.5, (bz + 1) * 0.5))
	self.spadeSelection.Visible = true
	self.spadeSmall.CFrame = CFrame.new(Units.toRoblox((h.x + 0.5) * 0.5, (h.y + 0.5) * 0.5, (h.z + 0.5) * 0.5))
	self.spadeSmall.Transparency = 0.6
end

-- Advance fading effects.
function Effects.update(self: Effects, dt: number, now: number)
	for i = #self.timed, 1, -1 do
		local t = self.timed[i]
		if now >= t.until_ then
			t.part:Destroy()
			table.remove(self.timed, i)
		elseif t.velocity then
			local v = t.velocity :: Vector3
			t.velocity = v + Vector3.new(0, -64 * dt, 0)
			t.part.CFrame = t.part.CFrame + v * dt
		elseif t.grow then
			t.part.Size += Vector3.new(1, 1, 1) * dt * 30
			t.part.Transparency = math.min(1, t.part.Transparency + dt * 3)
		end
	end
end

-- Cells the next placement would fill, and whether it would be refused (for the ghost).
function Effects.placementPreview(
	world: World.World,
	eye: { number },
	view: { number },
	fine: boolean,
	units: number,
	bodies: { { number } }
): ({ { number } }, boolean)
	local hit = Ray.castBlocks(world, eye[1], eye[2], eye[3], view[1], view[2], view[3], Tools.BUILD_REACH)
	if not hit then
		return {}, false
	end
	local cells = Building.placementCells(world, hit, fine)
	return cells, Building.refusal(world, cells, units, bodies) ~= nil
end

return Effects
