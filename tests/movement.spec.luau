--!strict
-- `player/movement` scenarios (ported from the Rust prototype, plus floating, climbing out of
-- water and ledge grabs from `add-swimming-and-ledge-grab`).

local Block = require("../src/shared/Block")
local Movement = require("../src/shared/Movement")
local World = require("../src/shared/World")
local check = require("./lib/check")

local P = Movement.AOS
local TICK = Movement.TICK
-- Ground in tests: blocks up to z = 3 are solid, so the floor top is 2.0 m.
local GROUND = 2.0

local function fill(w: World.World, from: { number }, to: { number }, value: number)
	for x = from[1], to[1] do
		for y = from[2], to[2] do
			for z = from[3], to[3] do
				w:setRaw(x, y, z, value)
			end
		end
	end
end

local function flatWorld(): World.World
	local w = World.new(256, 256, 64)
	fill(w, { 0, 0, 2 }, { 255, 255, 3 }, Block.DIRT)
	return w
end

local function standingAt(x: number, y: number): Movement.Body
	local b = Movement.newBody(x, y, GROUND + Movement.SKIN)
	b.grounded = true
	return b
end

local function input(fields: { [string]: any }?): Movement.Input
	local i = Movement.input()
	for k, v in fields or {} do
		(i :: any)[k] = v
	end
	return i
end

local function run(w: World.World, b: Movement.Body, i: Movement.Input, seconds: number): { Movement.Events }
	local events = {}
	for _ = 1, math.floor(seconds / TICK + 0.5) do
		table.insert(events, Movement.tick(w, b, i, P))
	end
	return events
end

local forward = function(extra: { [string]: any }?)
	local f = { forward = true }
	for k, v in extra or {} do
		f[k] = v
	end
	return input(f)
end

-- A lake: water from 2.0 m to 6.0 m (z 4..11), 4 m deep, with a 0.5 m bank at x ≥ 30 m
-- (top 6.5 m) and a 2.0 m quay at y ≥ 30 m (top 8.0 m).
local function lake(): World.World
	local w = flatWorld()
	fill(w, { 0, 0, 4 }, { 255, 255, 11 }, Block.WATER)
	w.waterLevel = 11
	fill(w, { 60, 0, 4 }, { 255, 255, 12 }, Block.DIRT) -- bank, top at 6.5 m
	fill(w, { 0, 60, 4 }, { 59, 255, 15 }, Block.DIRT) -- quay, top at 8.0 m
	return w
end

local function floatingIn(w: World.World, x: number, y: number): Movement.Body
	local b = Movement.newBody(x, y, 3.0)
	run(w, b, input(), 3)
	return b
end

return function(test)
	test("walk speed settles at 8 m/s", function()
		local w, b = flatWorld(), standingAt(10, 16)
		run(w, b, forward(), 3)
		check.near(Movement.horizontalSpeed(b), 8.0, 0.08)
		check.truthy(b.grounded)
	end)

	test("sprint speed", function()
		local w, b = flatWorld(), standingAt(10, 16)
		run(w, b, forward({ sprint = true }), 3)
		check.near(Movement.horizontalSpeed(b), 10.4, 0.104)
	end)

	test("sneak and crouch speeds; crouch beats sprint", function()
		local w = flatWorld()
		local b = standingAt(10, 16)
		run(w, b, forward({ sneak = true }), 3)
		check.near(Movement.horizontalSpeed(b), 4.0, 0.04)
		b = standingAt(10, 16)
		run(w, b, forward({ crouch = true, sprint = true }), 3)
		check.near(Movement.horizontalSpeed(b), 2.4, 0.024)
	end)

	test("diagonal is not faster", function()
		local w, b = flatWorld(), standingAt(10, 64)
		run(w, b, forward({ right = true }), 3)
		check.near(Movement.horizontalSpeed(b), 8.0, 0.08)
	end)

	test("little control in the air", function()
		local w = flatWorld()
		local ground, air = standingAt(10, 16), Movement.newBody(10, 16, 20)
		Movement.tick(w, ground, input({ right = true }), P)
		Movement.tick(w, air, input({ right = true }), P)
		local ratio = Movement.horizontalSpeed(air) / Movement.horizontalSpeed(ground)
		check.near(ratio, 0.1 * (1 + 4 * TICK) / (1 + TICK), 1e-6)
	end)

	test("terminal fall speed", function()
		local w = World.new(32, 32, 32)
		local b = Movement.newBody(8, 8, 1e6)
		run(w, b, input(), 10)
		check.near(-b.vz, 32, 0.32)
	end)

	test("jump height", function()
		local w, b = flatWorld(), standingAt(10, 16)
		local peak = 0
		local i = input({ jump = true })
		for _ = 1, 120 do
			Movement.tick(w, b, i, P)
			i.jump = false
			peak = math.max(peak, b.z - GROUND)
		end
		check.between(peak, 1.55, 1.65, "peak")
		check.truthy(b.grounded)
	end)

	test("no jumping in mid-air", function()
		local w = flatWorld()
		local b = Movement.newBody(10, 16, 20)
		b.vz = -5
		Movement.tick(w, b, input({ jump = true }), P)
		check.truthy(b.vz < -5)
	end)

	test("walking into a wall", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 41, 255, 20 }, Block.DIRT) -- wall face at x = 20 m
		local b = standingAt(15, 16)
		run(w, b, forward(), 3)
		check.near(b.x + P.halfWidth, 20, 0.01)
		check.falsy(Movement.bodyCollides(w, b, P))
		check.eq(b.vx, 0)
	end)

	test("fitting through a gap", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 41, 255, 20 }, Block.DIRT)
		fill(w, { 40, 16, 4 }, { 41, 17, 9 }, Block.AIR) -- 1.0 m wide, 3.0 m tall
		local b = standingAt(15, 8.5)
		run(w, b, forward(), 2)
		check.truthy(b.x > 21, "passed the wall")
	end)

	test("eye height standing and crouched", function()
		local w, b = flatWorld(), standingAt(10, 16)
		local _, _, ez = Movement.eye(b, P)
		check.near(ez - GROUND, 2.25, 0.01)
		Movement.tick(w, b, input({ crouch = true }), P)
		_, _, ez = Movement.eye(b, P)
		check.near(ez - GROUND, 1.35, 0.01)
	end)

	test("crouched player climbs a 0.5 m ledge without slowing", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 60, 255, 4 }, Block.DIRT)
		local b = standingAt(14, 16)
		local i = forward({ crouch = true })
		local result
		for _ = 1, 600 do
			local before = Movement.horizontalSpeed(b)
			local e = Movement.tick(w, b, i, P)
			if e.stepped then
				result = { e.stepped, before, Movement.horizontalSpeed(b) }
				break
			end
		end
		check.truthy(result, "climbed")
		check.eq(result[1], 0.5)
		check.near(result[3], result[2], 0.05)
		run(w, b, i, 1)
		check.truthy(b.x > 20.5)
		check.near(b.z, GROUND + 0.5, 0.01)
	end)

	test("standing player climbs 1 m at half speed", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 60, 255, 5 }, Block.DIRT)
		local b = standingAt(16, 16)
		local result
		for _ = 1, 240 do
			local before = Movement.horizontalSpeed(b)
			local e = Movement.tick(w, b, forward(), P)
			if e.stepped then
				result = { e.stepped, before, Movement.horizontalSpeed(b) }
				break
			end
		end
		check.truthy(result, "climbed")
		check.eq(result[1], 1.0)
		check.truthy(result[3] < result[2] * 0.55, "halved")
		check.truthy(b.easeOffset < 0)
		run(w, b, forward(), 1)
		check.near(b.z, GROUND + 1.0, 0.01)
		check.eq(b.easeOffset, 0)
	end)

	test("crouched player is blocked by 1 m", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 60, 255, 5 }, Block.DIRT)
		local b = standingAt(16, 16)
		run(w, b, forward({ crouch = true }), 4)
		check.truthy(b.x < 20)
		check.near(b.z, GROUND, 0.01)
	end)

	test("1.5 m ledge is too high to walk up", function()
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 60, 255, 6 }, Block.DIRT)
		local b = standingAt(16, 16)
		run(w, b, forward(), 3)
		check.truthy(b.x < 20)
		check.near(b.z, GROUND, 0.01)
	end)

	test("cannot stand under a low ceiling", function()
		local w = flatWorld()
		fill(w, { 0, 0, 8 }, { 255, 255, 8 }, Block.DIRT) -- 2.0 m above the floor
		local b = standingAt(10, 16)
		Movement.tick(w, b, input({ crouch = true }), P)
		run(w, b, input(), 0.5)
		check.truthy(b.crouched)
		fill(w, { 0, 0, 8 }, { 255, 255, 8 }, Block.AIR)
		Movement.tick(w, b, input(), P)
		check.falsy(b.crouched)
	end)

	test("crouch-jump reaches higher; legs extend downward", function()
		local w = flatWorld()
		local b = standingAt(10, 16)
		local peak = 0
		local i = input({ jump = true })
		for n = 0, 99 do
			i.crouch = n >= 5
			Movement.tick(w, b, i, P)
			i.jump = false
			peak = math.max(peak, b.z - GROUND)
		end
		check.truthy(peak > 2.4, "crouch-jump feet peak")
		local c = Movement.newBody(10, 16, 10)
		c.crouched = true
		local top = c.z + P.crouchedHeight
		Movement.tick(w, c, input(), P)
		check.falsy(c.crouched)
		check.near(c.z + P.standingHeight, top + c.vz * TICK, 0.01)
	end)

	local function dropFrom(height: number, running: boolean): (Movement.Landing, Movement.Body, number)
		local w = flatWorld()
		local b = Movement.newBody(10, 16, GROUND + height)
		if running then
			b.vx = 8
		end
		for _ = 1, 600 do
			local speed = Movement.horizontalSpeed(b)
			local e = Movement.tick(w, b, input(), P)
			if e.landing then
				return e.landing, b, speed
			end
		end
		error("never landed")
	end

	test("hard landing slows you", function()
		local landing, b, before = dropFrom(3, true)
		check.truthy(landing.impactSpeed > P.landingSlowdownSpeed)
		check.truthy(Movement.horizontalSpeed(b) < before * 0.55)
	end)

	test("fall damage: 8 m is harmless, 15 m hurts 35–45", function()
		check.eq((dropFrom(8, false)).fallDamage, 0)
		check.between((dropFrom(15, false)).fallDamage, 35, 45, "damage")
	end)

	test("wading is slower", function()
		local w = flatWorld()
		fill(w, { 0, 0, 4 }, { 255, 255, 5 }, Block.WATER) -- 1 m deep
		local b = standingAt(10, 16)
		run(w, b, forward(), 3)
		check.truthy(Movement.horizontalSpeed(b) < 8 * 0.75)
	end)

	test("looking down walks slower", function()
		local w, b = flatWorld(), standingAt(10, 16)
		run(w, b, forward({ pitch = -1 }), 3)
		check.near(Movement.horizontalSpeed(b), 8 * math.cos(1), 0.05)
	end)

	test("standing still stays put", function()
		local w, b = flatWorld(), standingAt(10, 16)
		run(w, b, input(), 2)
		check.eq(b.x, 10)
		check.eq(b.y, 16)
		check.near(b.z, GROUND, 0.002)
		check.truthy(b.grounded)
	end)

	-- Floating and swimming -------------------------------------------------------------

	test("floating: eye settles 0.5 m above the surface within 2 s", function()
		local w = lake()
		local b = Movement.newBody(10, 16, GROUND + 0.1)
		run(w, b, input(), 2)
		local _, _, ez = Movement.eye(b, P)
		check.near(ez, 6.0 + 0.5, 0.05, "eye above surface")
		run(w, b, input(), 2)
		local _, _, ez2 = Movement.eye(b, P)
		check.near(ez2, 6.5, 0.05, "stays there")
	end)

	test("swimming up from the bottom ends floating", function()
		local w = lake()
		local b = Movement.newBody(10, 16, GROUND + 0.1)
		Movement.tick(w, b, input({ jump = true }), P)
		check.eq(b.vz, 2)
		run(w, b, input({ jump = true }), 3)
		local _, _, ez = Movement.eye(b, P)
		check.near(ez, 6.5, 0.05)
	end)

	test("diving: crouch sinks at 2 m/s", function()
		local w = lake()
		local b = floatingIn(w, 10, 16)
		Movement.tick(w, b, input({ crouch = true }), P)
		Movement.tick(w, b, input({ crouch = true }), P)
		check.eq(b.vz, -2)
	end)

	test("shallow water: wade with feet on the bottom", function()
		local w = flatWorld()
		fill(w, { 0, 0, 4 }, { 255, 255, 5 }, Block.WATER) -- 1.0 m deep
		local b = standingAt(10, 16)
		run(w, b, input(), 2)
		check.near(b.z, GROUND, 0.01)
		check.truthy(b.grounded)
	end)

	test("no drowning: 5 minutes underwater never hurts", function()
		local w = lake()
		local b = Movement.newBody(10, 16, 3.0)
		local events = run(w, b, input({ crouch = true }), 300)
		for _, e in events do
			check.truthy(e.landing == nil or e.landing.fallDamage == 0)
		end
	end)

	test("climbing out onto a low bank", function()
		local w = lake()
		local b = floatingIn(w, 29.5, 16) -- the bank face is at x = 30 m
		local i = forward({ jump = true }) -- yaw 0 faces +x
		local ticks = 0
		repeat
			ticks += 1
		until Movement.tick(w, b, i, P).climbFinished or ticks > 600
		check.truthy(ticks <= 36, `on the bank within 0.6 s ({ticks} ticks)`)
		check.truthy(b.x > 30, "on the bank")
		check.near(b.z, 6.5, 0.01)
		check.truthy(b.grounded)
	end)

	test("high quay: pushing up the wall keeps you in the water", function()
		local w = lake()
		local b = floatingIn(w, 10, 29.5) -- quay face at y = 30 m
		local i = forward({ jump = true, yaw = math.pi / 2 })
		local highest = b.z
		for _ = 1, 120 do
			Movement.tick(w, b, i, P)
			highest = math.max(highest, b.z)
		end
		check.truthy(b.y < 30, "still in the water")
		check.near(highest, 6.0, 0.05, "feet rose to the surface")
	end)

	test("grabbing out of the water after pushing up", function()
		local w = lake()
		local b = floatingIn(w, 10, 29.5)
		local yaw = math.pi / 2
		run(w, b, forward({ jump = true, yaw = yaw }), 1.5)
		local e = Movement.tick(w, b, input({ grab = true, yaw = yaw }), P)
		check.truthy(e.grabbed, "grabbed the quay")
		check.truthy(b.hang ~= nil)
		check.eq((b.hang :: Movement.Ledge).top, 8.0)
	end)

	-- Ledge grab ------------------------------------------------------------------------

	local function wallWorld(heightBlocks: number): World.World
		local w = flatWorld()
		fill(w, { 40, 0, 4 }, { 60, 255, 3 + heightBlocks }, Block.DIRT) -- face at x = 20 m
		return w
	end

	local function jumpAndGrab(w: World.World): (Movement.Body, boolean)
		local b = standingAt(19.4, 16)
		local i = input({ jump = true, grab = true })
		local grabbed = false
		for _ = 1, 90 do
			if Movement.tick(w, b, i, P).grabbed then
				grabbed = true
				break
			end
			i.jump = false
		end
		return b, grabbed
	end

	test("grab a 4 m wall while jumping with C held", function()
		local w = wallWorld(8)
		local b, grabbed = jumpAndGrab(w)
		check.truthy(grabbed)
		check.eq((b.hang :: Movement.Ledge).top, GROUND + 4)
		local z = b.z
		run(w, b, input({ grab = true }), 1)
		check.eq(b.z, z, "hanging doesn't fall")
	end)

	test("too high: 5 m wall can't be reached from a jump", function()
		local w = wallWorld(10)
		local _, grabbed = jumpAndGrab(w)
		check.falsy(grabbed)
	end)

	test("no room on top: no grab", function()
		local w = wallWorld(8) -- ledge at 6.0 m
		fill(w, { 40, 0, 14 }, { 60, 255, 14 }, Block.DIRT) -- slab leaving only 1.0 m above it
		local _, grabbed = jumpAndGrab(w)
		-- The ledge at 6.0 m has no room; the slab's top at 7.5 m is out of reach.
		check.falsy(grabbed)
	end)

	test("nothing to grab in mid-air", function()
		local w = flatWorld()
		local b = Movement.newBody(10, 16, 10)
		local e = Movement.tick(w, b, input({ grab = true }), P)
		check.falsy(e.grabbed)
		check.truthy(b.vz < 0, "still falling")
	end)

	test("no grabbing from the ground", function()
		local w = wallWorld(4)
		local b = standingAt(19.4, 16)
		local e = Movement.tick(w, b, input({ grab = true }), P)
		check.falsy(e.grabbed)
	end)

	test("climbing up from a ledge takes 0.5 s and ends on top", function()
		local w = wallWorld(8)
		local b = jumpAndGrab(w)
		local e = Movement.tick(w, b, input({ jump = true }), P)
		check.truthy(e.climbStarted)
		local finished = false
		for _ = 1, 30 do
			finished = Movement.tick(w, b, input(), P).climbFinished or finished
		end
		check.truthy(finished, "finished 0.5 s after pressing jump")
		check.near(b.z, GROUND + 4, 0.01)
		check.near(b.x, 20.5, 0.01)
		check.falsy(b.crouched)
		check.falsy(Movement.bodyCollides(w, b, P))
	end)

	test("climbing under a low ceiling ends crouched", function()
		local w = wallWorld(8)
		fill(w, { 40, 0, 16 }, { 60, 255, 16 }, Block.DIRT) -- ceiling 2.0 m above the ledge
		local b = jumpAndGrab(w)
		check.truthy(b.hang ~= nil, "grabbed")
		Movement.tick(w, b, input({ jump = true }), P)
		run(w, b, input(), 0.5)
		check.truthy(b.crouched)
		check.near(b.z, GROUND + 4, 0.01)
	end)

	test("letting go with crouch, no instant regrab", function()
		local w = wallWorld(8)
		local b = jumpAndGrab(w)
		local e = Movement.tick(w, b, input({ crouch = true, grab = true }), P)
		check.truthy(e.released)
		check.truthy(b.hang == nil)
		local again = Movement.tick(w, b, input({ grab = true }), P)
		check.falsy(again.grabbed, "regrab delay")
	end)

	test("ledge dug away: the player falls", function()
		local w = wallWorld(8)
		local b = jumpAndGrab(w)
		local ledge = b.hang :: Movement.Ledge
		w:setRaw(ledge.layer, ledge.lat, ledge.topBlock, Block.AIR)
		local e = Movement.tick(w, b, input(), P)
		check.truthy(e.released)
		run(w, b, input(), 0.5)
		check.truthy(b.vz <= 0)
	end)

	test("no tools while hanging is enforced by the hang state", function()
		local w = wallWorld(8)
		local b = jumpAndGrab(w)
		check.truthy(b.hang ~= nil)
	end)

	-- Determinism -----------------------------------------------------------------------

	test("golden determinism hash", function()
		local w = lake()
		fill(w, { 100, 0, 4 }, { 110, 255, 13 }, Block.DIRT)
		local b = standingAt(20, 10) -- on the lake bed
		local h = 2166136261
		local function mix(v: number)
			local s = string.pack("<d", v)
			for k = 1, 8 do
				h = bit32.bxor(h, string.byte(s, k))
				h = Block.imul(h, 16777619)
			end
		end
		for n = 0, 1199 do
			local i = Movement.input()
			i.forward = n % 200 < 150
			i.left = n % 90 < 20
			i.jump = n % 70 == 0
			i.crouch = n % 300 > 280
			i.sprint = n % 400 < 100
			i.grab = n % 50 < 10
			i.yaw = (n % 360) * 0.02
			i.pitch = math.sin(n * 0.01) * 0.3
			Movement.tick(w, b, i, P)
			mix(b.x)
			mix(b.y)
			mix(b.z)
			mix(b.vx)
			mix(b.vy)
			mix(b.vz)
		end
		-- Update deliberately when movement rules change (see `dev/build`).
		check.eq(string.format("%08x", h), "7e0ca60f")
	end)
end
