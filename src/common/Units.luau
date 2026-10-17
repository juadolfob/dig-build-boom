--!strict
-- Conversion between simulation space (meters, +Z up, right-handed) and Roblox space
-- (studs, +Y up). 1 stud = 0.5 m = one block. Roblox (X, Y, Z) = 2 × (x, z, −y), a proper
-- rotation, so winding and handedness are preserved.

local Units = {}

Units.STUDS_PER_METER = 2

function Units.toRoblox(x: number, y: number, z: number): Vector3
	return Vector3.new(x * 2, z * 2, -y * 2)
end

function Units.fromRoblox(v: Vector3): (number, number, number)
	return v.X * 0.5, -v.Z * 0.5, v.Y * 0.5
end

-- A direction in simulation space as a Roblox unit vector.
function Units.dirToRoblox(dx: number, dy: number, dz: number): Vector3
	return Vector3.new(dx, dz, -dy)
end

-- Camera/look CFrame at simulation point (x, y, z) looking along yaw/pitch (radians;
-- yaw around +Z from +X, pitch up from horizontal).
function Units.lookCFrame(x: number, y: number, z: number, yaw: number, pitch: number): CFrame
	local cp = math.cos(pitch)
	local dir = Units.dirToRoblox(math.cos(yaw) * cp, math.sin(yaw) * cp, math.sin(pitch))
	local pos = Units.toRoblox(x, y, z)
	return CFrame.lookAt(pos, pos + dir)
end

-- Rotation for a model facing yaw (its local −Z looks along the yaw direction), upright.
function Units.yawCFrame(x: number, y: number, z: number, yaw: number): CFrame
	-- Roblox yaw: rotating −Z toward the simulation's yaw direction.
	local dir = Units.dirToRoblox(math.cos(yaw), math.sin(yaw), 0)
	local pos = Units.toRoblox(x, y, z)
	return CFrame.lookAt(pos, pos + dir)
end

function Units.colour(rgb: number): Color3
	return Color3.fromRGB(bit32.rshift(rgb, 16), bit32.band(bit32.rshift(rgb, 8), 0xFF), bit32.band(rgb, 0xFF))
end

return Units
