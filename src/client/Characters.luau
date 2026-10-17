--!strict
-- Player models (see `client/player-models`): blocky figures in team colours, head and arms
-- following the view, legs swinging with speed, and poses for crouching, sprinting, the spade,
-- swimming, hanging from a ledge (arms up), climbing and death. Used for other players and
-- for yourself in third person.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))
local Tools = require(Shared:WaitForChild("Tools"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))
local Models = require(script.Parent:WaitForChild("Models"))
local ModelParts = require(script.Parent:WaitForChild("ModelParts"))

local Characters = {}
Characters.__index = Characters

-- A pose for drawing: where, which way, what state.
export type Pose = {
	x: number,
	y: number,
	z: number,
	yaw: number,
	pitch: number,
	vx: number,
	vy: number,
	flags: number,
	tool: number,
	weapon: number,
	colour: number,
	team: number,
	alive: boolean,
	god: boolean,
	name: string,
	showName: boolean,
	-- 0..1 progress through a climb (for the arm motion), if climbing.
	climb: number?,
}

type Figure = {
	key: string,
	folder: Folder,
	legL: ModelParts.Built,
	legR: ModelParts.Built,
	torso: ModelParts.Built,
	head: ModelParts.Built,
	armL: ModelParts.Built,
	armR: ModelParts.Built,
	tool: ModelParts.Built,
	tag: BillboardGui,
	label: TextLabel,
	stepPhase: number,
	seen: boolean,
}

export type Characters = typeof(setmetatable(
	{} :: {
		folder: Folder,
		figures: { [number]: Figure },
		teamColours: { [number]: number },
	},
	Characters
))

function Characters.new(teamColours: { [number]: number }): Characters
	local folder = Instance.new("Folder")
	folder.Name = "Players"
	folder.Parent = workspace
	return setmetatable({ folder = folder, figures = {}, teamColours = teamColours }, Characters)
end

local function studs(x: number, y: number, z: number): CFrame
	return CFrame.new(x * 2, y * 2, z * 2)
end

local function makeTag(parent: Instance): (BillboardGui, TextLabel)
	local tag = Instance.new("BillboardGui")
	tag.Size = UDim2.fromOffset(160, 40)
	tag.StudsOffset = Vector3.new(0, 1, 0)
	tag.AlwaysOnTop = true
	tag.MaxDistance = 120
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.Arcade
	label.TextSize = 18
	label.TextStrokeTransparency = 0.3
	label.TextColor3 = Color3.new(1, 1, 1)
	label.Parent = tag
	tag.Parent = parent
	return tag, label
end

function Characters.figure(self: Characters, id: number, pose: Pose): Figure
	local crouched = bit32.band(pose.flags, Protocol.P_CROUCHED) ~= 0
	local key = `{pose.team}:{crouched}:{pose.tool}:{pose.weapon}:{pose.colour}`
	local f = self.figures[id]
	if f and f.key == key then
		return f
	end
	if f then
		f.folder:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = tostring(id)
	folder.Parent = self.folder
	local colours = { team = self.teamColours[pose.team] or 0x808080, block = pose.colour }
	local tag, label = makeTag(folder)
	local new: Figure = {
		key = key,
		folder = folder,
		legL = ModelParts.build(if crouched then Models.LEG_CROUCHED else Models.LEG, colours, folder),
		legR = ModelParts.build(if crouched then Models.LEG_CROUCHED else Models.LEG, colours, folder),
		torso = ModelParts.build(if crouched then Models.TORSO_CROUCHED else Models.TORSO, colours, folder),
		head = ModelParts.build(Models.HEAD, colours, folder),
		armL = ModelParts.build(Models.ARM, colours, folder),
		armR = ModelParts.build(Models.ARM, colours, folder),
		tool = ModelParts.build(Models.tool(pose.tool, pose.weapon), colours, folder),
		tag = tag,
		label = label,
		stepPhase = if f then f.stepPhase else 0,
		seen = true,
	}
	self.figures[id] = new
	return new
end

local function setVisible(f: Figure, visible: boolean)
	for _, b in { f.legL, f.legR, f.torso, f.head, f.armL, f.armR, f.tool } do
		ModelParts.setVisible(b, visible)
	end
end

-- Draw one player for this frame.
function Characters.draw(self: Characters, id: number, pose: Pose, dt: number, parts: { BasePart }, cframes: { CFrame })
	local f = self:figure(id, pose)
	f.seen = true
	setVisible(f, true)
	local flags = pose.flags
	local crouched = bit32.band(flags, Protocol.P_CROUCHED) ~= 0
	local hanging = bit32.band(flags, Protocol.P_HANG) ~= 0
	local climbing = pose.climb ~= nil or bit32.band(flags, Protocol.P_CLIMB) ~= 0
	local swimming = bit32.band(flags, Protocol.P_SWIM) ~= 0
	local sprinting = bit32.band(flags, Protocol.P_SPRINT) ~= 0
	local primary = bit32.band(flags, Protocol.P_PRIMARY) ~= 0

	local root = Units.yawCFrame(pose.x, pose.y, pose.z, pose.yaw)
	if not pose.alive then
		-- Lying on the back.
		root = root * studs(0, 0.25, 0) * CFrame.Angles(math.rad(90), 0, 0) * studs(0, 0, -1.3)
	end

	local legLength = if crouched then 0.6 else 1.2
	local torsoHeight = if crouched then 0.6 else 0.9
	local hip = legLength
	local neck = hip + torsoHeight
	local shoulder = neck - 0.15

	-- Legs swing along the direction of movement: one step every 0.5 s (0.385 s sprinting).
	local speed = math.sqrt(pose.vx * pose.vx + pose.vy * pose.vy)
	local forward = math.cos(pose.yaw) * pose.vx + math.sin(pose.yaw) * pose.vy
	f.stepPhase += dt / (if sprinting then 0.77 else 1.0) * math.min(speed / 4, 1) * 2
	local wave = math.sin(f.stepPhase * math.pi)
	local swing = math.rad(45) * wave * math.min(speed / 8, 1) * (if forward < -0.5 then -1 else 1)
	local legPose = 0
	if swimming then
		legPose = math.rad(-60)
		swing = math.rad(15) * math.sin(f.stepPhase * math.pi * 2)
	elseif not pose.alive or hanging then
		swing = 0
	end
	ModelParts.collect(f.legL, root * studs(-0.2, hip, 0) * CFrame.Angles(legPose + swing, 0, 0), parts, cframes)
	ModelParts.collect(f.legR, root * studs(0.2, hip, 0) * CFrame.Angles(legPose - swing, 0, 0), parts, cframes)

	local lean = if crouched then math.rad(-15) elseif climbing then math.rad(-20) else 0
	local torso = root * studs(0, hip, 0) * CFrame.Angles(lean, 0, 0)
	ModelParts.collect(f.torso, torso, parts, cframes)
	ModelParts.collect(f.head, torso * studs(0, torsoHeight, 0) * CFrame.Angles(pose.pitch - lean, 0, 0), parts, cframes)

	-- Arms: follow the view pitch and hold the tool, or go up for ledges.
	local armPitch = pose.pitch - lean
	if hanging then
		armPitch = math.rad(90)
	elseif climbing then
		local t = pose.climb or 0.5
		armPitch = math.rad(90 - 120 * t)
	elseif sprinting then
		armPitch -= math.rad(45)
	elseif swimming then
		armPitch = math.rad(-10) + math.rad(20) * math.sin(f.stepPhase * math.pi * 2)
	end
	if pose.tool == Tools.SPADE and primary and not hanging then
		armPitch += math.rad(30) * math.sin(os.clock() * 15)
	end
	local inward = if hanging or climbing then 0 else math.rad(14)
	local shoulderY = shoulder - hip
	local armL = torso * studs(-0.5, shoulderY, 0) * CFrame.Angles(armPitch, -inward, 0)
	local armR = torso * studs(0.5, shoulderY, 0) * CFrame.Angles(armPitch, inward, 0)
	ModelParts.collect(f.armL, armL, parts, cframes)
	ModelParts.collect(f.armR, armR, parts, cframes)

	-- The tool in the hands (hidden while hanging or climbing).
	local toolVisible = not hanging and not climbing and pose.alive
	ModelParts.setVisible(f.tool, toolVisible)
	if toolVisible then
		local hands = torso * studs(0.15, shoulderY, 0) * CFrame.Angles(armPitch, 0, 0) * studs(0, -0.05, -0.62)
		ModelParts.collect(f.tool, hands, parts, cframes)
	end

	-- Name for teammates, GOD for players in god mode.
	local label = if pose.god then "GOD" else pose.name
	f.tag.Enabled = pose.alive and (pose.god or pose.showName)
	f.label.Text = label
	f.label.TextColor3 = if pose.god then Color3.fromRGB(255, 220, 60) else Color3.new(1, 1, 1)
	f.tag.StudsOffset = Vector3.new(0, 0.5, 0)
	f.tag.Adornee = f.head.parts[1]
end

-- Hide figures that were not drawn this frame, and remove those of players who left
-- (`present(id)` is false); call once per frame after drawing.
function Characters.finish(self: Characters, present: (id: number) -> boolean)
	for id, f in self.figures do
		if not present(id) then
			f.folder:Destroy()
			self.figures[id] = nil
		elseif not f.seen then
			setVisible(f, false)
			f.tag.Enabled = false
		end
		f.seen = false
	end
end

function Characters.remove(self: Characters, id: number)
	local f = self.figures[id]
	if f then
		f.folder:Destroy()
		self.figures[id] = nil
	end
end

return Characters
