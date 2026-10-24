--!strict
-- Falling blocks (see `world/structural-collapse` "Falling animation"): each fallen group is
-- drawn as one piece of anchored Parts that falls rigidly at 32 m/s² with a slight tumble,
-- stops at the ground below it, and breaks into debris that fades out. The terrain already
-- lost the blocks when the collapse arrived. Parts rather than an editable mesh, because the
-- terrain needs the few dynamic meshes a client may hold.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FallingPiece = require(Shared:WaitForChild("FallingPiece"))
local Session = require(Shared:WaitForChild("Session"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local FallingBlocks = {}
FallingBlocks.__index = FallingBlocks

FallingBlocks.GRAVITY = 32 -- m/s²
-- Pieces further than this from the camera aren't shown (m).
FallingBlocks.VIEW_DISTANCE = 140
-- Parts alive at once; more pieces only change the terrain.
FallingBlocks.MAX_PARTS = 1200
FallingBlocks.DEBRIS = 40
FallingBlocks.DEBRIS_SECONDS = 0.6
FallingBlocks.FADE_SECONDS = 0.3
FallingBlocks.MAX_SECONDS = 4

type Piece = {
	parts: { Part },
	-- Each part's offset from the piece's pivot, unrotated.
	offsets: { CFrame },
	pivot: Vector3,
	-- Distance fallen and to fall, speed (studs, studs/s).
	fallen: number,
	drop: number,
	speed: number,
	axis: Vector3,
	spin: number,
	angle: number,
	-- The piece's boxes in metres, for placing debris.
	boxes: { FallingPiece.Box },
	born: number,
}

type Debris = { part: Part, velocity: Vector3, born: number }

export type FallingBlocks = typeof(setmetatable(
	{} :: {
		folder: Folder,
		pieces: { Piece },
		debris: { Debris },
		partCount: number,
		random: Random,
	},
	FallingBlocks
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

function FallingBlocks.new(): FallingBlocks
	local folder = Instance.new("Folder")
	folder.Name = "FallingBlocks"
	folder.Parent = workspace
	return setmetatable({
		folder = folder,
		pieces = {},
		debris = {},
		partCount = 0,
		random = Random.new(),
	}, FallingBlocks)
end

-- Start the fall of a group that just collapsed (camera position in metres).
function FallingBlocks.add(self: FallingBlocks, world: World.World, collapse: Session.Collapse, camX: number, camY: number)
	local entries = collapse.entries
	local boxes = FallingPiece.boxes(entries, world.sizeZ)
	if #boxes == 0 or self.partCount + #boxes > FallingBlocks.MAX_PARTS then
		return
	end
	-- Centre of the piece (m), weighted by volume.
	local cx, cy, cz, volume = 0, 0, 0, 0
	local near = false
	for _, b in boxes do
		local v = b.sx * b.sy * b.sz
		cx += (b.x + b.sx / 2) * v
		cy += (b.y + b.sy / 2) * v
		cz += (b.z + b.sz / 2) * v
		volume += v
		local dx, dy = b.x + b.sx / 2 - camX, b.y + b.sy / 2 - camY
		near = near or dx * dx + dy * dy <= FallingBlocks.VIEW_DISTANCE ^ 2
	end
	if not near then
		return
	end
	cx, cy, cz = cx / volume, cy / volume, cz / volume
	local pivot = Units.toRoblox(cx, cy, cz)
	local parts, offsets = {}, {}
	for _, b in boxes do
		local size = Vector3.new(b.sx, b.sz, b.sy) * Units.STUDS_PER_METER
		local centre = Units.toRoblox(b.x + b.sx / 2, b.y + b.sy / 2, b.z + b.sz / 2)
		local rgb = b.rgb
		local colour = Color3.fromRGB(
			bit32.rshift(rgb, 16) * 0.9,
			bit32.band(bit32.rshift(rgb, 8), 0xFF) * 0.9,
			bit32.band(rgb, 0xFF) * 0.9
		)
		local part = newPart(self.folder, size, colour)
		part.CFrame = CFrame.new(centre)
		table.insert(parts, part)
		table.insert(offsets, CFrame.new(centre - pivot))
	end
	self.partCount += #parts
	local r = self.random
	local heading = r:NextNumber(0, 2 * math.pi)
	table.insert(self.pieces, {
		parts = parts,
		offsets = offsets,
		pivot = pivot,
		fallen = 0,
		drop = FallingPiece.dropHeight(world, entries) * Units.STUDS_PER_METER,
		speed = 0,
		axis = Vector3.new(math.cos(heading), 0, math.sin(heading)),
		spin = r:NextNumber(0.15, 0.45) * (if r:NextNumber() < 0.5 then -1 else 1),
		angle = 0,
		boxes = boxes,
		born = os.clock(),
	})
end

-- Break a landed piece into debris cubes around where it hit.
local function shatter(self: FallingBlocks, piece: Piece)
	local r = self.random
	local drop = piece.fallen / Units.STUDS_PER_METER
	local total = 0
	for _, b in piece.boxes do
		total += b.sx * b.sy * b.sz
	end
	local count = math.min(FallingBlocks.DEBRIS, math.max(4, math.floor(total)))
	for _ = 1, count do
		-- A random box, weighted by volume, and a random point in it.
		local pick = r:NextNumber(0, total)
		local box = piece.boxes[1]
		for _, b in piece.boxes do
			pick -= b.sx * b.sy * b.sz
			box = b
			if pick <= 0 then
				break
			end
		end
		local x = box.x + r:NextNumber() * box.sx
		local y = box.y + r:NextNumber() * box.sy
		local z = box.z + r:NextNumber() * box.sz - drop
		local part = newPart(self.folder, Vector3.new(1, 1, 1), Color3.fromRGB(
			bit32.rshift(box.rgb, 16),
			bit32.band(bit32.rshift(box.rgb, 8), 0xFF),
			bit32.band(box.rgb, 0xFF)
		))
		part.CFrame = CFrame.new(Units.toRoblox(x, y, z))
		local velocity = Vector3.new(r:NextNumber(-8, 8), r:NextNumber(4, 14), r:NextNumber(-8, 8))
		table.insert(self.debris, { part = part, velocity = velocity, born = os.clock() })
	end
	self.partCount += count
	for _, p in piece.parts do
		p:Destroy()
	end
	self.partCount -= #piece.parts
end

function FallingBlocks.update(self: FallingBlocks, dt: number)
	local now = os.clock()
	local g = FallingBlocks.GRAVITY * Units.STUDS_PER_METER
	local live = {}
	local moveParts: { BasePart } = {}
	local moveFrames: { CFrame } = {}
	for _, piece in self.pieces do
		piece.speed += g * dt
		piece.fallen = math.min(piece.fallen + piece.speed * dt, piece.drop)
		piece.angle += piece.spin * dt
		if piece.fallen >= piece.drop or now - piece.born > FallingBlocks.MAX_SECONDS then
			shatter(self, piece)
			continue
		end
		local frame = CFrame.new(piece.pivot - Vector3.new(0, piece.fallen, 0))
			* CFrame.fromAxisAngle(piece.axis, piece.angle)
		for i, part in piece.parts do
			table.insert(moveParts, part)
			table.insert(moveFrames, frame * piece.offsets[i])
		end
		table.insert(live, piece)
	end
	self.pieces = live
	if #moveParts > 0 then
		workspace:BulkMoveTo(moveParts, moveFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	local kept = {}
	for _, d in self.debris do
		local age = now - d.born
		if age > FallingBlocks.DEBRIS_SECONDS then
			d.part:Destroy()
			self.partCount -= 1
			continue
		end
		d.velocity -= Vector3.new(0, g * dt, 0)
		d.part.CFrame = d.part.CFrame + d.velocity * dt
		d.part.Transparency = math.clamp(
			(age - (FallingBlocks.DEBRIS_SECONDS - FallingBlocks.FADE_SECONDS)) / FallingBlocks.FADE_SECONDS,
			0,
			1
		)
		table.insert(kept, d)
	end
	self.debris = kept
end

return FallingBlocks
