--!strict
--!native
-- Player movement (see `player/movement`): the AoS 0.75 model in meters on a fixed 1/60 s
-- tick, plus floating, climbing out of water and ledge grabs. Server (authority) and client
-- (prediction) run exactly this code on the same inputs.
--
-- Positions are the bottom centre of the player's box in meters, +Z up; velocities are m/s.

local World = require("./World")

local Movement = {}

local BLOCK = 0.5
-- Gap kept between the box and blocks it rests against (m).
local SKIN = 0.001
-- Longest single collision sub-step (m); shorter than a block so nothing is skipped.
local MAX_SUBSTEP = BLOCK * 0.5

Movement.TICK = 1 / 60
Movement.SKIN = SKIN

export type Params = {
	halfWidth: number,
	standingHeight: number,
	crouchedHeight: number,
	standingEye: number,
	crouchedEye: number,
	acceleration: number,
	walkFactor: number,
	sprintFactor: number,
	sneakFactor: number,
	crouchFactor: number,
	airFactor: number,
	swimFactor: number,
	groundFriction: number,
	waterFriction: number,
	airFriction: number,
	gravity: number,
	verticalDrag: number,
	jumpSpeed: number,
	smallStep: number,
	climbStep: number,
	climbEase: number,
	landingSlowdownSpeed: number,
	fallDamageSpeed: number,
	fallDamageScale: number,
	swimSinkSpeed: number,
	swimRiseSpeed: number,
	diveSpeed: number,
	floatEyeAboveSurface: number,
	waterExitHeight: number,
	grabMinAboveFeet: number,
	grabReachAboveHead: number,
	ledgeInset: number,
	ledgeClimbTicks: number,
	regrabTicks: number,
}

-- AoS 0.75 values converted to meters (see the archived `define-core-foundation` design).
Movement.AOS = table.freeze({
	halfWidth = 0.45,
	standingHeight = 2.7,
	crouchedHeight = 1.8,
	standingEye = 2.25,
	crouchedEye = 1.35,
	acceleration = 32.0,
	walkFactor = 1.0,
	sprintFactor = 1.3,
	sneakFactor = 0.5,
	crouchFactor = 0.3,
	airFactor = 0.1,
	swimFactor = 0.5,
	groundFriction = 4.0,
	waterFriction = 6.0,
	airFriction = 1.0,
	gravity = 32.0,
	verticalDrag = 1.0,
	jumpSpeed = 11.52,
	smallStep = 0.5,
	climbStep = 1.0,
	climbEase = 0.25,
	landingSlowdownSpeed = 7.68,
	fallDamageSpeed = 18.56,
	fallDamageScale = 4.0,
	swimSinkSpeed = 1.0,
	swimRiseSpeed = 2.0,
	diveSpeed = 2.0,
	floatEyeAboveSurface = 0.5,
	waterExitHeight = 1.0,
	grabMinAboveFeet = 1.0,
	grabReachAboveHead = 0.3,
	ledgeInset = 0.5,
	ledgeClimbTicks = 30,
	regrabTicks = 12,
}) :: Params

export type Input = {
	forward: boolean,
	back: boolean,
	left: boolean,
	right: boolean,
	jump: boolean,
	crouch: boolean,
	sprint: boolean,
	sneak: boolean,
	aim: boolean,
	grab: boolean,
	-- View direction: yaw around +Z from +X, pitch up from horizontal (radians).
	yaw: number,
	pitch: number,
}

-- A ledge the player hangs from: the wall block column (`layer` along `axis` 1 = x or 2 = y,
-- `lat` along the other horizontal axis) and the block `topBlock` whose top is the ledge.
export type Ledge = {
	axis: number,
	sign: number,
	layer: number,
	lat: number,
	topBlock: number,
	top: number,
}

-- A scripted climb (out of water or up from a ledge): rise first, then move over the top.
export type Climb = {
	fromX: number,
	fromY: number,
	fromZ: number,
	toX: number,
	toY: number,
	toZ: number,
	t: number,
	crouchEnd: boolean,
}

export type Body = {
	x: number,
	y: number,
	z: number,
	vx: number,
	vy: number,
	vz: number,
	crouched: boolean,
	grounded: boolean,
	-- Camera still easing up after a 1 m step: remaining offset (m, ≤ 0) and time (s).
	easeOffset: number,
	easeTime: number,
	hang: Ledge?,
	climb: Climb?,
	prevGrab: boolean,
	regrab: number,
}

export type Landing = { impactSpeed: number, fallDamage: number }

export type Events = {
	landing: Landing?,
	-- Height stepped up this tick (0.5 or 1.0 m), if any.
	stepped: number?,
	grabbed: boolean,
	released: boolean,
	climbStarted: boolean,
	climbFinished: boolean,
}

function Movement.input(): Input
	return {
		forward = false,
		back = false,
		left = false,
		right = false,
		jump = false,
		crouch = false,
		sprint = false,
		sneak = false,
		aim = false,
		grab = false,
		yaw = 0,
		pitch = 0,
	}
end

function Movement.newBody(x: number, y: number, z: number): Body
	return {
		x = x,
		y = y,
		z = z,
		vx = 0,
		vy = 0,
		vz = 0,
		crouched = false,
		grounded = false,
		easeOffset = 0,
		easeTime = 0,
		hang = nil,
		climb = nil,
		prevGrab = false,
		regrab = 0,
	}
end

function Movement.copy(body: Body): Body
	local c = table.clone(body)
	if body.hang then
		c.hang = table.clone(body.hang)
	end
	if body.climb then
		c.climb = table.clone(body.climb)
	end
	return c
end

function Movement.height(body: Body, p: Params): number
	return if body.crouched then p.crouchedHeight else p.standingHeight
end

function Movement.eyeHeight(body: Body, p: Params): number
	return if body.crouched then p.crouchedEye else p.standingEye
end

-- Camera position, including any step easing.
function Movement.eye(body: Body, p: Params): (number, number, number)
	return body.x, body.y, body.z + Movement.eyeHeight(body, p) + body.easeOffset
end

function Movement.horizontalSpeed(body: Body): number
	return math.sqrt(body.vx * body.vx + body.vy * body.vy)
end

-- Boxes are {minX, minY, minZ, maxX, maxY, maxZ}; axis a has min at [a] and max at [a + 3].
type Box = { number }

local function boxOf(x: number, y: number, z: number, hw: number, h: number): Box
	return { x - hw, y - hw, z, x + hw, y + hw, z + h }
end
Movement.boxOf = boxOf

local function bodyBox(body: Body, p: Params): Box
	return boxOf(body.x, body.y, body.z, p.halfWidth, Movement.height(body, p))
end
Movement.bodyBox = bodyBox

local function shifted(b: Box, axis: number, d: number): Box
	local c = table.clone(b)
	c[axis] += d
	c[axis + 3] += d
	return c
end

local function collides(world: World.World, b: Box): boolean
	local x0, x1 = math.floor(b[1] / BLOCK), math.ceil(b[4] / BLOCK) - 1
	local y0, y1 = math.floor(b[2] / BLOCK), math.ceil(b[5] / BLOCK) - 1
	local z0, z1 = math.floor(b[3] / BLOCK), math.ceil(b[6] / BLOCK) - 1
	for z = z0, z1 do
		for y = y0, y1 do
			for x = x0, x1 do
				if world:isSolid(x, y, z) then
					return true
				end
			end
		end
	end
	return false
end
Movement.collides = collides

-- The nearest face of a solid block overlapping box `b`, facing the direction of motion along
-- `axis`, or nil if `b` is free.
local function blockingFace(world: World.World, b: Box, axis: number, positive: boolean): number?
	local x0, x1 = math.floor(b[1] / BLOCK), math.ceil(b[4] / BLOCK) - 1
	local y0, y1 = math.floor(b[2] / BLOCK), math.ceil(b[5] / BLOCK) - 1
	local z0, z1 = math.floor(b[3] / BLOCK), math.ceil(b[6] / BLOCK) - 1
	local best: number? = nil
	for z = z0, z1 do
		for y = y0, y1 do
			for x = x0, x1 do
				if world:isSolid(x, y, z) then
					local index = if axis == 1 then x elseif axis == 2 then y else z
					local face = if positive then index * BLOCK else (index + 1) * BLOCK
					if best == nil or (positive and face < best) or (not positive and face > best) then
						best = face
					end
				end
			end
		end
	end
	return best
end

-- Move a box along one axis, stopping against solid blocks.
local function sweep(world: World.World, b: Box, axis: number, delta: number): (Box, boolean)
	local steps = math.max(math.ceil(math.abs(delta) / MAX_SUBSTEP), 1)
	local step = delta / steps
	for _ = 1, steps do
		local candidate = shifted(b, axis, step)
		local face = blockingFace(world, candidate, axis, step > 0)
		if face == nil then
			b = candidate
		else
			local shift = if step > 0
				then math.max(face - SKIN - b[axis + 3], 0)
				else math.min(face + SKIN - b[axis], 0)
			return shifted(b, axis, shift), true
		end
	end
	return b, false
end

-- Try to step up onto a ledge while moving `delta` along `axis`.
local function tryStep(
	world: World.World,
	b: Box,
	axis: number,
	delta: number,
	crouched: boolean,
	p: Params
): (Box?, number)
	local heights: { number } = if crouched then { p.smallStep } else { p.smallStep, p.climbStep }
	for _, height in heights do
		local raised = shifted(b, 3, height)
		if not collides(world, raised) then
			local moved, hit = sweep(world, raised, axis, delta)
			if not hit then
				return moved, height
			end
		end
	end
	return nil, 0
end

local function moveBody(world: World.World, body: Body, p: Params, events: Events)
	local dt = Movement.TICK
	local b = bodyBox(body, p)
	local vel = { body.vx, body.vy }
	for axis = 1, 2 do
		local delta = vel[axis] * dt
		if delta ~= 0 then
			local moved, hit = sweep(world, b, axis, delta)
			if not hit then
				b = moved
			else
				local stepped, height = nil, 0
				if events.stepped == nil then
					stepped, height = tryStep(world, b, axis, delta, body.crouched, p)
				end
				if stepped then
					b = stepped
					events.stepped = height
					if height > p.smallStep then
						vel[1] *= 0.5
						vel[2] *= 0.5
						body.easeOffset -= height
						body.easeTime = p.climbEase
					end
				else
					b = moved
					vel[axis] = 0
				end
			end
		end
	end
	body.vx, body.vy = vel[1], vel[2]

	local moved, hit = sweep(world, b, 3, body.vz * dt)
	b = moved
	body.grounded = false
	if hit then
		if body.vz <= 0 then
			body.grounded = true
		end
		body.vz = 0
	end
	body.x = (b[1] + b[4]) * 0.5
	body.y = (b[2] + b[5]) * 0.5
	body.z = b[3]
end

local function updateCrouch(world: World.World, body: Body, want: boolean, p: Params)
	local difference = p.standingHeight - p.crouchedHeight
	if want and not body.crouched then
		body.crouched = true
		if not body.grounded then
			-- In the air the legs pull up; the top of the box stays put.
			body.z += difference
		end
	elseif not want and body.crouched then
		local lowered = body.z - difference
		if
			not body.grounded and not collides(world, boxOf(body.x, body.y, lowered, p.halfWidth, p.standingHeight))
		then
			body.z = lowered
			body.crouched = false
		elseif not collides(world, boxOf(body.x, body.y, body.z, p.halfWidth, p.standingHeight)) then
			body.crouched = false
		end
	end
end

-- The horizontal axis (1 = x, 2 = y) and sign nearest to a yaw; ties go to x.
function Movement.facingAxis(yaw: number): (number, number)
	local c, s = math.cos(yaw), math.sin(yaw)
	if math.abs(c) >= math.abs(s) then
		return 1, if c >= 0 then 1 else -1
	end
	return 2, if s >= 0 then 1 else -1
end

local function blockAt(world: World.World, axis: number, layer: number, lat: number, z: number): boolean
	if axis == 1 then
		return world:isSolid(layer, lat, z)
	end
	return world:isSolid(lat, layer, z)
end

-- The ledge in reach in the direction of `yaw`, if any (see "Ledge reach").
function Movement.findLedge(world: World.World, body: Body, p: Params, yaw: number): Ledge?
	local axis, sign = Movement.facingAxis(yaw)
	local along = if axis == 1 then body.x else body.y
	local lateral = if axis == 1 then body.y else body.x
	local lat = math.floor(lateral / BLOCK)
	local face = along + sign * p.halfWidth
	local feet = body.z
	local minTop = feet + p.grabMinAboveFeet
	local maxTop = feet + Movement.height(body, p) + p.grabReachAboveHead
	-- The two block layers beyond the box face (blocks are 0.5 m, the reach is 0.5 m).
	local first = if sign > 0 then math.ceil((face - 1e-6) / BLOCK) else math.floor((face + 1e-6) / BLOCK) - 1
	local zFrom = math.ceil(minTop / BLOCK - 1e-9) - 1
	local zTo = math.floor(maxTop / BLOCK + 1e-9) - 1
	local feetBlock = math.floor(feet / BLOCK)
	for k = 0, 1 do
		local layer = first + k * sign
		local nearFace = if sign > 0 then layer * BLOCK else (layer + 1) * BLOCK
		if math.abs(nearFace - face) > 0.5 + 1e-6 then
			break
		end
		for z = zTo, zFrom, -1 do
			if blockAt(world, axis, layer, lat, z) and not blockAt(world, axis, layer, lat, z + 1) then
				local top = (z + 1) * BLOCK
				-- Room for the crouched box on top, 0.5 m in from the edge.
				local centre = nearFace + sign * p.ledgeInset
				local tx = if axis == 1 then centre else body.x
				local ty = if axis == 1 then body.y else centre
				local room = not collides(world, boxOf(tx, ty, top + SKIN, p.halfWidth, p.crouchedHeight))
				-- A clear path: for the far layer, the near layer must be open up to the ledge.
				local clear = true
				if k == 1 then
					for zz = feetBlock, z + 1 do
						if blockAt(world, axis, first, lat, zz) then
							clear = false
							break
						end
					end
				end
				if room and clear then
					return { axis = axis, sign = sign, layer = layer, lat = lat, topBlock = z, top = top }
				end
			end
		end
		-- A solid near layer at body height is the wall itself; don't look past it.
		if blockAt(world, axis, layer, lat, feetBlock + 2) then
			break
		end
	end
	return nil
end

local function ledgeStillThere(world: World.World, ledge: Ledge): boolean
	return blockAt(world, ledge.axis, ledge.layer, ledge.lat, ledge.topBlock)
		and not blockAt(world, ledge.axis, ledge.layer, ledge.lat, ledge.topBlock + 1)
end

-- Whether a solid block is right in front of the player at chest height.
local function wallInFront(world: World.World, body: Body, p: Params, yaw: number): boolean
	local axis, sign = Movement.facingAxis(yaw)
	local along = if axis == 1 then body.x else body.y
	local lateral = if axis == 1 then body.y else body.x
	local face = along + sign * (p.halfWidth + 0.05)
	local layer = math.floor(face / BLOCK)
	local z = math.floor((body.z + Movement.height(body, p) * 0.5) / BLOCK)
	return blockAt(world, axis, layer, math.floor(lateral / BLOCK), z)
end

local function startClimb(world: World.World, body: Body, p: Params, ledge: Ledge, events: Events)
	local nearFace = if ledge.sign > 0 then ledge.layer * BLOCK else (ledge.layer + 1) * BLOCK
	local centre = nearFace + ledge.sign * p.ledgeInset
	local toX = if ledge.axis == 1 then centre else body.x
	local toY = if ledge.axis == 1 then body.y else centre
	local toZ = ledge.top + SKIN
	local standing = not collides(world, boxOf(toX, toY, toZ, p.halfWidth, p.standingHeight))
	if not standing and not body.crouched then
		body.crouched = true
	end
	body.climb = {
		fromX = body.x,
		fromY = body.y,
		fromZ = body.z,
		toX = toX,
		toY = toY,
		toZ = toZ,
		t = 0,
		crouchEnd = not standing,
	}
	body.hang = nil
	body.vx, body.vy, body.vz = 0, 0, 0
	body.grounded = false
	events.climbStarted = true
end

local function advanceClimb(body: Body, p: Params, events: Events)
	local c = body.climb :: Climb
	c.t += 1
	local total = p.ledgeClimbTicks
	local rise = math.floor(total * 0.6)
	if c.t <= rise then
		body.z = c.fromZ + (c.toZ - c.fromZ) * (c.t / rise)
	else
		local f = (c.t - rise) / (total - rise)
		body.z = c.toZ
		body.x = c.fromX + (c.toX - c.fromX) * f
		body.y = c.fromY + (c.toY - c.fromY) * f
	end
	if c.t >= total then
		body.x, body.y, body.z = c.toX, c.toY, c.toZ
		body.crouched = c.crouchEnd
		body.climb = nil
		body.grounded = true
		events.climbFinished = true
	end
end

-- Advance one player by one tick.
function Movement.tick(world: World.World, body: Body, input: Input, p: Params): Events
	local dt = Movement.TICK
	local events: Events = {
		landing = nil,
		stepped = nil,
		grabbed = false,
		released = false,
		climbStarted = false,
		climbFinished = false,
	}
	local grabPressed = input.grab and not body.prevGrab
	body.prevGrab = input.grab
	if body.regrab > 0 then
		body.regrab -= 1
	end

	if body.climb then
		advanceClimb(body, p, events)
		return events
	end

	local hang = body.hang
	if hang then
		if not ledgeStillThere(world, hang) or input.crouch or grabPressed then
			body.hang = nil
			body.regrab = p.regrabTicks
			events.released = true
		elseif input.jump then
			startClimb(world, body, p, hang, events)
			return events
		else
			body.vx, body.vy, body.vz = 0, 0, 0
			return events
		end
	elseif input.grab and body.regrab == 0 and not body.grounded then
		local ledge = Movement.findLedge(world, body, p, input.yaw)
		if ledge then
			body.hang = ledge
			body.vx, body.vy, body.vz = 0, 0, 0
			events.grabbed = true
			return events
		end
	end

	updateCrouch(world, body, input.crouch, p)

	local _, _, ez = Movement.eye(body, p)
	local bx, by = math.floor(body.x / BLOCK), math.floor(body.y / BLOCK)
	local submerged = world:isWater(bx, by, math.floor(ez / BLOCK))
	local feetBlock = math.floor((body.z + 0.05) / BLOCK)
	local surface = world:waterSurface(bx, by, feetBlock)
	-- Deep enough to float: the feet sit below the line where the eye is 0.5 m above water.
	local floatLine = if surface then surface + p.floatEyeAboveSurface - Movement.eyeHeight(body, p) else nil
	local deep = floatLine ~= nil and body.z <= floatLine + 1e-6
	local floating = deep and not input.crouch
	local inWater = submerged or deep

	-- Climbing out of the water, or pushing up a wall that is too high (while the feet are
	-- still in the water).
	local pushing = false
	if surface and input.jump and input.forward and (inWater or body.z < surface) then
		local ledge = Movement.findLedge(world, body, p, input.yaw)
		if ledge and ledge.top - surface <= p.waterExitHeight + 1e-6 then
			startClimb(world, body, p, ledge, events)
			return events
		end
		pushing = body.z < surface and wallInFront(world, body, p, input.yaw)
	end

	-- Jumping.
	if input.jump and body.grounded and not inWater then
		body.vz = p.jumpSpeed
		body.grounded = false
	end

	-- Acceleration from movement keys.
	local factor
	if inWater then
		factor = p.swimFactor
	elseif not body.grounded then
		factor = p.airFactor
	elseif body.crouched then
		factor = p.crouchFactor
	elseif input.sneak or input.aim then
		factor = p.sneakFactor
	elseif input.sprint then
		factor = p.sprintFactor
	else
		factor = p.walkFactor
	end
	if (input.forward or input.back) and (input.left or input.right) then
		factor *= math.sqrt(0.5)
	end
	local a = p.acceleration * factor * dt
	local sy, cy = math.sin(input.yaw), math.cos(input.yaw)
	local cp = math.cos(input.pitch)
	-- Forward follows the full view direction (looking up or down walks slower, as in AoS);
	-- strafing is always horizontal.
	local fx, fy = cy * cp, sy * cp
	local rx, ry = sy, -cy
	local along = (if input.forward then 1 else 0) - (if input.back and not input.forward then 1 else 0)
	local side = (if input.right then 1 else 0) - (if input.left and not input.right then 1 else 0)
	body.vx += (fx * along + rx * side) * a
	body.vy += (fy * along + ry * side) * a

	-- Vertical forces.
	if pushing then
		body.vz = p.swimRiseSpeed
	elseif deep and input.crouch then
		body.vz = -p.diveSpeed
	elseif floating then
		-- Buoyancy: rise at up to 2 m/s, landing exactly on the float line.
		body.vz = math.min(p.swimRiseSpeed, ((floatLine :: number) - body.z) / dt)
	elseif submerged then
		body.vz = if input.crouch
			then -p.diveSpeed
			elseif input.jump then p.swimRiseSpeed
			else -p.swimSinkSpeed
	else
		body.vz -= p.gravity * dt
		body.vz /= 1 + p.verticalDrag * dt
	end

	-- Horizontal friction.
	local k
	if inWater or surface ~= nil then
		k = p.waterFriction
	elseif body.grounded then
		k = p.groundFriction
	else
		k = p.airFriction
	end
	body.vx /= 1 + k * dt
	body.vy /= 1 + k * dt

	local wasGrounded = body.grounded
	local fallingSpeed = -body.vz
	moveBody(world, body, p, events)

	if body.grounded and not wasGrounded then
		if fallingSpeed > p.landingSlowdownSpeed then
			body.vx *= 0.5
			body.vy *= 0.5
		end
		local over = fallingSpeed - p.fallDamageSpeed
		events.landing = {
			impactSpeed = math.max(fallingSpeed, 0),
			fallDamage = if over > 0 then p.fallDamageScale * over * over else 0,
		}
	end

	-- Camera ease after stepping up 1 m.
	if body.easeTime > 0 then
		local remaining = math.max(body.easeTime - dt, 0)
		body.easeOffset *= remaining / body.easeTime
		body.easeTime = remaining
	end
	return events
end

-- Whether the box overlaps any solid block (for tests and spawn checks).
function Movement.bodyCollides(world: World.World, body: Body, p: Params): boolean
	return collides(world, bodyBox(body, p))
end

return Movement
