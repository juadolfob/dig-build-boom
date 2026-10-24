--!strict
-- The camera (see `client/camera`): first person at the eye, or third person behind the
-- player with block collision; field of view 70° (setting) narrowing to 43° when aiming.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Movement = require(Shared:WaitForChild("Movement"))
local PlayerSim = require(Shared:WaitForChild("PlayerSim"))
local Ray = require(Shared:WaitForChild("Ray"))
local World = require(Shared:WaitForChild("World"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))

local CameraRig = {}

CameraRig.AIM_FOV = 43
CameraRig.THIRD_BACK = 3.5
CameraRig.THIRD_UP = 0.5
CameraRig.THIRD_MARGIN = 0.2

export type View = {
	-- Eye position in meters (simulation space) and where the camera actually is.
	eye: { number },
	camera: { number },
	yaw: number,
	pitch: number,
	thirdPerson: boolean,
}

local fov = 70

-- Place the camera. Returns the view used this frame.
function CameraRig.update(
	camera: Camera,
	world: World.World,
	body: Movement.Body,
	drawX: number,
	drawY: number,
	drawZ: number,
	yaw: number,
	pitch: number,
	thirdPerson: boolean,
	aiming: boolean,
	settingsFov: number,
	dt: number
): View
	camera.CameraType = Enum.CameraType.Scriptable
	local target = if aiming and not thirdPerson then CameraRig.AIM_FOV else settingsFov
	-- Reach the target in about 0.1 s.
	fov += (target - fov) * math.min(1, dt * 20)
	camera.FieldOfView = fov

	local p = PlayerSim.PARAMS
	local ex = drawX
	local ey = drawY
	local ez = drawZ + Movement.eyeHeight(body, p) + body.easeOffset
	local vx, vy, vz = Ray.viewDirection(yaw, pitch)
	local cx, cy, cz = ex, ey, ez
	if thirdPerson then
		-- Behind and above the eye, pulled in front of any block in the way.
		local bx, by, bz = -vx, -vy, -vz + CameraRig.THIRD_UP / CameraRig.THIRD_BACK
		local len = math.sqrt(bx * bx + by * by + bz * bz)
		bx, by, bz = bx / len, by / len, bz / len
		local reach = math.sqrt(CameraRig.THIRD_BACK ^ 2 + CameraRig.THIRD_UP ^ 2)
		local hit = Ray.castBlocks(world, ex, ey, ez, bx, by, bz, reach + CameraRig.THIRD_MARGIN)
		local dist = if hit then math.max(0, hit.distance - CameraRig.THIRD_MARGIN) else reach
		cx, cy, cz = ex + bx * dist, ey + by * dist, ez + bz * dist
	end
	camera.CFrame = Units.lookCFrame(cx, cy, cz, yaw, pitch)
	return { eye = { ex, ey, ez }, camera = { cx, cy, cz }, yaw = yaw, pitch = pitch, thirdPerson = thirdPerson }
end

-- An overview while loading or waiting to spawn: slowly circle a point (m), by default the
-- map's centre.
function CameraRig.overview(camera: Camera, world: World.World, t: number, centreX: number?, centreY: number?)
	camera.CameraType = Enum.CameraType.Scriptable
	local cx, cy = centreX or world.sizeX * 0.25, centreY or world.sizeY * 0.25
	-- Within the regions loaded around the point.
	local r = math.min(world.sizeX * 0.2, world.sizeY * 0.2, 48)
	local x, y = cx + math.cos(t * 0.05) * r, cy + math.sin(t * 0.05) * r
	local z = world.sizeZ * 0.5 + 10
	local yaw = math.atan2(cy - y, cx - x)
	camera.CFrame = Units.lookCFrame(x, y, z, yaw, -0.35)
end

return CameraRig
