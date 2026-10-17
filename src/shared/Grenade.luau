--!strict
--!native
-- Grenade flight and explosion damage (see `combat/grenades`). Values follow piqueserver and
-- BetterSpades in meters: 32 m/s² gravity, bounce × 0.36, damage 4096 / d².

local World = require("./World")
local Ray = require("./Ray")

local Grenade = {}

local BLOCK = 0.5
Grenade.GRAVITY = 32
Grenade.BOUNCE = 0.36
Grenade.DAMAGE_RANGE = 16
Grenade.DAMAGE_SCALE = 4096
Grenade.MAX_DAMAGE = 100

export type Grenade = {
	id: number,
	owner: number,
	team: number,
	x: number,
	y: number,
	z: number,
	vx: number,
	vy: number,
	vz: number,
	-- Ticks until it explodes.
	fuse: number,
}

function Grenade.new(
	id: number,
	owner: number,
	team: number,
	pos: { number },
	vel: { number },
	fuse: number
): Grenade
	return {
		id = id,
		owner = owner,
		team = team,
		x = pos[1],
		y = pos[2],
		z = pos[3],
		vx = vel[1],
		vy = vel[2],
		vz = vel[3],
		fuse = fuse,
	}
end

-- Throw velocity: view direction × 32 m/s plus the thrower's velocity.
function Grenade.throwVelocity(view: { number }, playerVel: { number }, speed: number): { number }
	return { view[1] * speed + playerVel[1], view[2] * speed + playerVel[2], view[3] * speed + playerVel[3] }
end

-- Advance one tick. Returns true if it bounced.
function Grenade.step(world: World.World, g: Grenade, dt: number): boolean
	local ox, oy, oz = g.x, g.y, g.z
	g.vz -= Grenade.GRAVITY * dt
	local nx, ny, nz = ox + g.vx * dt, oy + g.vy * dt, oz + g.vz * dt
	local bx, by, bz = math.floor(nx / BLOCK), math.floor(ny / BLOCK), math.floor(nz / BLOCK)
	if not world:isSolid(bx, by, bz) then
		g.x, g.y, g.z = nx, ny, nz
		return false
	end
	-- Which axis it crossed (BetterSpades' order: z, then x, then y).
	local px, py, pz = math.floor(ox / BLOCK), math.floor(oy / BLOCK), math.floor(oz / BLOCK)
	if bz ~= pz and ((bx == px and by == py) or not world:isSolid(bx, by, pz)) then
		g.vz = -g.vz
	elseif bx ~= px and ((by == py and bz == pz) or not world:isSolid(px, by, bz)) then
		g.vx = -g.vx
	elseif by ~= py and ((bx == px and bz == pz) or not world:isSolid(bx, py, bz)) then
		g.vy = -g.vy
	end
	g.vx *= Grenade.BOUNCE
	g.vy *= Grenade.BOUNCE
	g.vz *= Grenade.BOUNCE
	return true
end

-- Damage to a player whose eye is at `eye`, from an explosion at the grenade's position.
function Grenade.damageAt(world: World.World, g: Grenade, eye: { number }): number
	local dx, dy, dz = eye[1] - g.x, eye[2] - g.y, eye[3] - g.z
	local r = Grenade.DAMAGE_RANGE
	if math.abs(dx) >= r or math.abs(dy) >= r or math.abs(dz) >= r then
		return 0
	end
	if not Ray.clearLine(world, g.x, g.y, g.z, eye[1], eye[2], eye[3]) then
		return 0
	end
	local value = dx * dx + dy * dy + dz * dz
	if value == 0 then
		return Grenade.MAX_DAMAGE
	end
	return math.min(math.floor(Grenade.DAMAGE_SCALE / value + 0.5), Grenade.MAX_DAMAGE)
end

return Grenade
