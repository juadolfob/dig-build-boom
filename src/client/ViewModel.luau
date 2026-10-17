--!strict
-- The tool in first person (see `client/viewmodel`), placed and animated as BetterSpades does:
-- 0.2 m down, 0.2 m back, then 1.0 m forward and 0.34 m right of the eye; walk bob, 45° sprint
-- tilt, 0.5 s raise, per-gun recoil kick, spade swing and carve, grenade cooking, aiming down
-- the sights. Numbers are at the top for tuning against docs/reference/screenshots.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Tools = require(Shared:WaitForChild("Tools"))
local Models = require(script.Parent:WaitForChild("Models"))
local ModelParts = require(script.Parent:WaitForChild("ModelParts"))

local ViewModel = {}
ViewModel.__index = ViewModel

-- Hip position of the tool pivot relative to the eye (meters; +X right, +Y up, −Z forward).
ViewModel.HIP = { 0.34, -0.2, -0.8 }
-- Aiming: the pivot sits under the line of sight so the sights meet the crosshair.
ViewModel.ADS_DEPTH = -0.42
ViewModel.SIGHT_HEIGHT = { [Tools.RIFLE] = 0.125, [Tools.SMG] = 0.11, [Tools.SHOTGUN] = 0.12 }
ViewModel.BOB = 0.1
ViewModel.RAISE_TIME = 0.5
ViewModel.SPRINT_TILT = 45
ViewModel.COOK_SPEED = 1.3

export type Args = {
	camera: CFrame,
	visible: boolean,
	tool: number,
	weapon: number,
	blockColour: number,
	teamColour: number,
	-- Horizontal speed (m/s), ground contact and stance.
	speed: number,
	grounded: boolean,
	sprinting: boolean,
	aiming: boolean,
	-- Seconds since the tool was raised (switch, place, throw), since the last shot/swing.
	sinceRaise: number,
	sinceShot: number,
	shotInterval: number,
	magazine: number,
	sinceSwing: number,
	swingKind: string?,
	-- Seconds the grenade pin has been pulled, if it is.
	cooking: number?,
	now: number,
}

export type ViewModel = typeof(setmetatable(
	{} :: {
		folder: Folder,
		built: ModelParts.Built?,
		key: string,
		aimBlend: number,
	},
	ViewModel
))

function ViewModel.new(parent: Instance): ViewModel
	local folder = Instance.new("Folder")
	folder.Name = "ViewModel"
	folder.Parent = parent
	return setmetatable({ folder = folder, built = nil, key = "", aimBlend = 0 }, ViewModel)
end

-- Triangle wave in −1..1 with period 1 (BetterSpades' swing function).
local function tri(x: number): number
	x -= math.floor(x)
	return if x < 0.5 then x * 4 - 1 else 3 - x * 4
end

local function studs(x: number, y: number, z: number): CFrame
	return CFrame.new(x * 2, y * 2, z * 2)
end

function ViewModel.update(self: ViewModel, args: Args, dt: number)
	local key = `{args.tool}:{args.weapon}:{args.blockColour}:{args.teamColour}`
	if key ~= self.key then
		if self.built then
			ModelParts.destroy(self.built :: ModelParts.Built)
		end
		self.built = ModelParts.build(
			Models.tool(args.tool, args.weapon),
			{ team = args.teamColour, block = args.blockColour },
			self.folder
		)
		self.key = key
	end
	local built = self.built :: ModelParts.Built
	ModelParts.setVisible(built, args.visible)
	if not args.visible then
		return
	end

	-- Aim blend (0.1 s).
	local aimTarget = if args.aiming and args.tool == Tools.GUN then 1 else 0
	self.aimBlend += (aimTarget - self.aimBlend) * math.min(1, dt * 20)
	local a = self.aimBlend
	local sight = ViewModel.SIGHT_HEIGHT[args.weapon] or 0.12
	local hx, hy, hz = ViewModel.HIP[1], ViewModel.HIP[2], ViewModel.HIP[3]
	local px = hx + (0 - hx) * a
	local py = hy + (-sight - hy) * a
	local pz = hz + (ViewModel.ADS_DEPTH - hz) * a

	local frame = args.camera * studs(px, py, pz)

	-- Walk bob, forward and back with speed.
	if args.grounded and a < 0.5 then
		local bob = ViewModel.BOB * tri(args.now) * math.min(args.speed / 8, 1.3)
		frame *= studs(0, 0, -bob)
	end

	-- Recoil kick: back by the gun's kick, returning over the time between shots.
	if args.tool == Tools.GUN and args.sinceShot < args.shotInterval and args.magazine >= 0 then
		local kick = Tools.WEAPONS[args.weapon].kick * (1 - args.sinceShot / args.shotInterval)
		frame *= studs(0, 0, kick * (1 - a * 0.7))
	end

	-- Sprinting tilts the tool down.
	if args.sprinting then
		frame *= CFrame.Angles(math.rad(-ViewModel.SPRINT_TILT), 0, 0)
	end

	-- Raising a tool: from 45° below to level over 0.5 s.
	if args.sinceRaise < ViewModel.RAISE_TIME then
		local down = 45 - args.sinceRaise / ViewModel.RAISE_TIME * 45
		frame *= CFrame.Angles(math.rad(-down), 0, 0)
	end

	if args.tool == Tools.SPADE and args.swingKind and args.sinceSwing < 0.2 then
		local t = args.sinceSwing / 0.2
		if args.swingKind == "spadeCube" then
			-- Tip forward 90° at the hit and come back up.
			frame *= CFrame.Angles(math.rad(-(1 - t) * 90), 0, 0)
		else
			-- A short stab: forward and back, tilted.
			local s = math.sin(t * math.pi)
			frame *= studs(0, 0, -0.3 * s) * CFrame.Angles(math.rad(-30 * s), 0, 0)
		end
	end

	if args.tool == Tools.GRENADE and args.cooking then
		local d = args.cooking * ViewModel.COOK_SPEED
		frame *= studs(-d, d, 0)
	end

	local parts, cframes = {}, {}
	ModelParts.collect(built, frame, parts, cframes)
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

-- The world position (studs) of the muzzle, for tracers from the local gun.
function ViewModel.muzzle(self: ViewModel, camera: CFrame): Vector3
	local hx, hy, hz = ViewModel.HIP[1], ViewModel.HIP[2], ViewModel.HIP[3]
	return (camera * studs(hx, hy + 0.04, hz - 0.85)).Position
end

function ViewModel.destroy(self: ViewModel)
	self.folder:Destroy()
end

return ViewModel
