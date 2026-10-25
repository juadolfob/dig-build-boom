--!strict
-- `tools/*`, `combat/weapons` and `combat/grenades` timing scenarios.

local Movement = require("../src/shared/Movement")
local PlayerSim = require("../src/shared/PlayerSim")
local Protocol = require("../src/shared/Protocol")
local Tools = require("../src/shared/Tools")
local World = require("../src/shared/World")
local check = require("./lib/check")

local function input(fields: { [string]: any }): Tools.Input
	local i = Tools.input()
	for k, v in fields do
		(i :: any)[k] = v
	end
	return i
end

local function run(s: Tools.State, from: number, ticks: number, i: Tools.Input): { { any } }
	local actions = {}
	for t = from, from + ticks - 1 do
		local a = Tools.tick(s, t, i)
		if a then
			table.insert(actions, { t, a })
		end
	end
	return actions
end

local FIRE = input({ tool = Tools.GUN, primary = true })

return function(test)
	test("no shooting while running; aiming or standing still lets you shoot", function()
		local w = World.new(64, 64, 32)
		local function firesWith(move: { [string]: any }): boolean
			local body = Movement.newBody(10, 10, 1.0 + Movement.SKIN)
			body.grounded = true
			local tools = Tools.newState(Tools.RIFLE, 0x7F7F7F)
			local fired = false
			for seq = 1, 60 do
				local frame = Protocol.newFrame()
				for k, v in move do
					(frame.move :: any)[k] = v
				end
				frame.tools.tool = Tools.GUN
				frame.tools.primary = true
				frame.tools.secondary = move.aim == true
				local _, action = PlayerSim.step(w, body, tools, frame, seq)
				fired = fired or (action ~= nil and action.kind == "fire")
			end
			return fired
		end
		check.falsy(firesWith({ forward = true, sprint = true }), "running")
		check.truthy(firesWith({ sprint = true }), "Shift held standing still")
		check.truthy(firesWith({ forward = true }), "walking")
		check.truthy(firesWith({ forward = true, sprint = true, aim = true }), "aiming beats sprinting")
		check.truthy(firesWith({ forward = true, sprint = true, crouch = true }), "crouching beats sprinting")
	end)

	test("SMG fires 10 shots per second", function()
		local s = Tools.newState(Tools.SMG, 0)
		check.eq(#run(s, 0, 60, FIRE), 10)
		check.eq(s.magazine, 20)
	end)

	test("rifle fires twice per second", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		check.eq(#run(s, 0, 60, FIRE), 2)
	end)

	test("switching delays use by 0.5 s", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		Tools.tick(s, 0, input({ tool = Tools.SPADE }))
		Tools.tick(s, 1, input({ tool = Tools.GUN }))
		local shots = run(s, 2, 60, FIRE)
		check.eq(shots[1][1], 31, "first shot 0.5 s after the switch")
	end)

	test("empty magazine doesn't fire and starts reloading", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		s.magazine = 0
		check.eq(#run(s, 0, 10, FIRE), 0)
		check.truthy(s.reload ~= nil)
	end)

	test("rifle reload takes 2.5 s", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		s.magazine = 3
		Tools.tick(s, 0, input({ tool = Tools.GUN, reload = true }))
		run(s, 1, 149, input({ tool = Tools.GUN }))
		check.eq(s.magazine, 3, "not before 2.5 s")
		Tools.tick(s, 150, input({ tool = Tools.GUN }))
		check.eq(s.magazine, 10)
		check.eq(s.reserve, 43)
	end)

	test("shotgun reload is interrupted by firing", function()
		local s = Tools.newState(Tools.SHOTGUN, 0)
		s.magazine = 2
		Tools.tick(s, 0, input({ tool = Tools.GUN, reload = true }))
		run(s, 1, 71, input({ tool = Tools.GUN }))
		check.eq(s.magazine, 4, "two shells after 1.0 s")
		local a = Tools.tick(s, 72, FIRE)
		check.eq(a and a.kind, "fire")
		check.eq(s.magazine, 3)
		check.eq(s.reload, nil)
	end)

	test("can't reload a full magazine or without reserve", function()
		local s = Tools.newState(Tools.SMG, 0)
		Tools.tick(s, 0, input({ tool = Tools.GUN, reload = true }))
		check.eq(s.reload, nil, "full")
		s.magazine, s.reserve = 5, 0
		Tools.tick(s, 1, input({ tool = Tools.GUN, reload = true }))
		check.eq(s.reload, nil, "no reserve")
	end)

	test("spade primary: 5 hits per second on the 1 m cube", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		local spade = input({ tool = Tools.SPADE, primary = true })
		Tools.tick(s, 0, spade)
		local hits = run(s, 30, 60, spade)
		check.eq(#hits, 5)
		check.eq(hits[1][2].kind, "spadeCube")
	end)

	test("spade secondary: carves a 0.5 m block 5 times per second", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		local carve = input({ tool = Tools.SPADE, secondary = true })
		Tools.tick(s, 0, carve)
		local hits = run(s, 30, 60, carve)
		check.eq(#hits, 5)
		check.eq(hits[1][2].kind, "spadeCarve")
	end)

	test("spade: primary and secondary share one 0.2 s timer", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		Tools.tick(s, 0, input({ tool = Tools.SPADE }))
		local both = input({ tool = Tools.SPADE, primary = true, secondary = true })
		check.eq(#run(s, 30, 60, both), 5)
	end)

	test("placing every half second", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		local place = input({ tool = Tools.BLOCK, primary = true, fine = true })
		Tools.tick(s, 0, place)
		local placed = run(s, 30, 60, place)
		check.eq(#placed, 2)
		check.eq(placed[1][2].kind, "place")
		check.eq(placed[1][2].fine, true)
	end)

	test("stock: 64 blocks of 1 m, counted in half-meter units", function()
		local s = Tools.newState(Tools.RIFLE, 0)
		check.eq(s.blocks, 512)
		check.eq((Tools.blockCount(s.blocks)), 64)
		s.blocks = 80
		Tools.refundBlocks(s, 1)
		local blocks, units = Tools.blockCount(s.blocks)
		check.eq(blocks, 10)
		check.eq(units, 1)
		s.blocks = 512
		Tools.refundBlocks(s, 8)
		check.eq(s.blocks, 512, "stock limit")
	end)

	-- Grenades ----------------------------------------------------------------------------

	local function grenadeReady(): Tools.State
		local s = Tools.newState(Tools.RIFLE, 0)
		Tools.tick(s, 0, input({ tool = Tools.GRENADE }))
		return s
	end

	test("quick throw: fuse is 3 s from the press", function()
		local s = grenadeReady()
		check.eq(Tools.tick(s, 30, input({ tool = Tools.GRENADE, primary = true })), nil, "pin pulled")
		local a = Tools.tick(s, 31, input({ tool = Tools.GRENADE }))
		check.eq(a and a.kind, "grenade")
		check.eq(a and a.fuse, 179)
		check.eq(s.grenades, 2)
	end)

	test("cooking: throwing after 2 s leaves 1 s of fuse", function()
		local s = grenadeReady()
		run(s, 30, 120, input({ tool = Tools.GRENADE, primary = true }))
		local a = Tools.tick(s, 150, input({ tool = Tools.GRENADE }))
		check.eq(a and a.fuse, 60)
	end)

	test("cooked too long: explodes in hand after 3 s", function()
		local s = grenadeReady()
		local actions = run(s, 30, 200, input({ tool = Tools.GRENADE, primary = true }))
		check.eq(actions[1][1], 210)
		check.eq(actions[1][2].fuse, 0)
	end)

	test("switching tools while cooking drops the grenade", function()
		local s = grenadeReady()
		run(s, 30, 60, input({ tool = Tools.GRENADE, primary = true }))
		local a = Tools.tick(s, 90, input({ tool = Tools.GUN }))
		check.eq(a and a.dropped, true)
		check.eq(a and a.fuse, 120)
		check.eq(s.grenades, 2)
	end)

	test("one throw per 0.5 s, none when empty", function()
		local s = grenadeReady()
		local spam = 0
		for t = 30, 30 + 600 do
			local a = Tools.tick(s, t, input({ tool = Tools.GRENADE, primary = t % 2 == 0 }))
			if a then
				spam += 1
			end
		end
		check.eq(spam, 3, "only 3 grenades")
		check.eq(s.grenades, 0)
	end)

	test("god mode keeps everything full", function()
		local s = Tools.newState(Tools.SMG, 0)
		s.god = true
		run(s, 0, 120, FIRE)
		check.eq(s.magazine, 30)
		s.blocks = 3
		Tools.tick(s, 200, input({ tool = Tools.BLOCK }))
		check.eq(s.blocks, 512)
	end)

	test("spread is deterministic and halved when aiming", function()
		local spec = Tools.WEAPONS[Tools.RIFLE]
		local view = { 1, 0, 0 }
		local a = Tools.pelletDirection(view, spec, false, false, 3, 77, 0)
		local b = Tools.pelletDirection(view, spec, false, false, 3, 77, 0)
		check.eq(a[2], b[2])
		local function maxDev(aim: boolean): number
			local m = 0
			for seq = 0, 99 do
				local d = Tools.pelletDirection(view, spec, aim, false, 1, seq, 0)
				m = math.max(m, math.abs(d[2]), math.abs(d[3]))
			end
			return m
		end
		check.truthy(maxDev(true) <= maxDev(false) * 0.5 + 1e-6)
	end)

	test("damage table matches piqueserver", function()
		check.eq(Tools.WEAPONS[Tools.RIFLE].damage[1], 100)
		check.eq(Tools.WEAPONS[Tools.RIFLE].damage[2], 49)
		check.eq(Tools.WEAPONS[Tools.SMG].damage[1], 75)
		check.eq(Tools.WEAPONS[Tools.SHOTGUN].damage[4], 16)
		check.eq(Tools.SPADE_PLAYER_DAMAGE, 100)
	end)
end
