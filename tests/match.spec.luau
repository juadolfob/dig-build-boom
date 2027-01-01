--!strict
-- End to end: a Match with simulated clients (see tests/lib/harness.luau).

local Block = require("../src/shared/Block")
local Protocol = require("../src/shared/Protocol")
local Tools = require("../src/shared/Tools")
local Harness = require("./lib/harness")
local check = require("./lib/check")

local function server(h: Harness.Harness, id: number): any
	return h.match.players[id]
end

return function(test)
	test("join, load the world, spawn on balanced teams", function()
		local h = Harness.new()
		local a, b = h:duel()
		check.eq(a.session.myId, 1)
		check.eq(b.session.myId, 2)
		check.eq(a.session.life, "alive")
		check.eq(b.session.life, "alive")
		check.eq(server(h, 1).team, 0)
		check.eq(server(h, 2).team, 1)
		check.eq(a.session.remotes[2].name, "Bob")
	end)

	test("not spawned before the world is ready", function()
		local h = Harness.new()
		local a = h:join(1, "Alice")
		h:run(1)
		check.eq(server(h, 1).life, "waiting")
		h:load(a)
		h:run(0.2)
		check.eq(server(h, 1).life, "alive")
	end)

	test("prediction matches the server: no correction while walking", function()
		local h = Harness.new(4)
		local a = h:duel()
		a.frame.move.forward = true
		a.frame.move.yaw = math.pi / 2
		local worst = 0
		for _ = 1, 150 do
			h:step()
			worst = math.max(worst, a.session.lastCorrection)
		end
		check.eq(worst, 0, "prediction never corrected")
		check.truthy(server(h, 1).body.y > 70, "walked")
	end)

	test("lost input messages are covered by the redundant frames", function()
		local h = Harness.new(3)
		local a = h:duel()
		a.dropInput = function(n)
			return n % 3 == 0
		end
		a.frame.move.forward = true
		h:run(2)
		a.frame.move.forward = false
		h:run(0.5)
		local s = server(h, 1)
		check.eq(s.gapFilled, 0, "no frame was lost")
		check.eq(a.session.lastCorrection, 0)
		check.truthy(s.ack > 150, "frames applied")
	end)

	test("shooting an enemy to death; respawn 5 s later", function()
		local h = Harness.new(3)
		local a, b = h:duel()
		h:run(2.1) -- spawn protection
		local killed = h:runUntil(10, function()
			Harness.aim(a, { b.session.body.x, b.session.body.y, b.session.body.z + 2.4 })
			a.frame.tools.tool = Tools.GUN
			a.frame.tools.primary = true
			return b.session.life == "dead"
		end)
		check.truthy(killed, "target died")
		a.frame.tools.primary = false
		local feed = a.session.killFeed[#a.session.killFeed]
		check.eq(feed.killer, 1)
		check.eq(feed.victim, 2)
		check.eq(feed.cause, Protocol.CAUSE_HEADSHOT)
		h:run(4.5)
		check.eq(b.session.life, "dead", "still dead at 4.5 s")
		h:run(0.7)
		check.eq(b.session.life, "alive", "respawned at 5 s")
		check.eq(b.session.health, 100)
	end)

	test("spawn protection blocks damage for 2 s", function()
		local h = Harness.new(3)
		local a, b = h:duel()
		Harness.aim(a, { b.session.body.x, b.session.body.y, b.session.body.z + 1.5 })
		a.frame.tools.primary = true
		h:run(0.4)
		a.frame.tools.primary = false
		check.eq(server(h, 2).health, 100)
	end)

	test("spade: one hit kills; left breaks a 1 m block in two hits; right carves 0.5 m", function()
		local h = Harness.new(3, function(w)
			for x = 50, 51 do
				for y = 120, 125 do
					for z = 4, 9 do
						w:setRaw(x, y, z, Block.solid(0x808080)) -- wall at x = 25 m
					end
				end
			end
		end)
		local a, b = h:duel()
		h:run(2.1)
		-- Walk Bob next to Alice and hit him.
		local bob = server(h, 2)
		bob.body.x, bob.body.y = server(h, 1).body.x + 1.5, server(h, 1).body.y
		h:run(0.1)
		Harness.aim(a, { bob.body.x, bob.body.y, bob.body.z + 1.5 })
		a.frame.tools.tool = Tools.SPADE
		h:run(0.6)
		a.frame.tools.primary = true
		local dead = h:runUntil(1, function()
			return server(h, 2).life == "dead"
		end)
		a.frame.tools.primary = false
		check.truthy(dead, "spade kill")
		h:run(0.1)
		local feed = a.session.killFeed[#a.session.killFeed]
		check.eq(feed.cause, Protocol.CAUSE_SPADE)

		-- Move Alice in front of the wall and dig.
		local alice = server(h, 1)
		alice.body.x, alice.body.y = 22.5, 61.5
		h:run(0.2)
		local stockBefore = alice.tools.blocks
		alice.tools.blocks = 400
		a.session.tools.blocks = 400
		Harness.aim(a, { 25.25, 61.25, 2.25 + 2.0 })
		a.frame.tools.primary = true
		h:run(0.25)
		a.frame.tools.primary = false
		h:run(0.3)
		check.eq(h.world:get(50, 122, 8), Block.AIR, "the 1 m cube is gone after two hits")
		check.eq(alice.tools.blocks, 408, "refunded one 1 m block")
		check.truthy(stockBefore >= 0)

		-- Carve a block below the new hole (the ray would go through the hole otherwise).
		Harness.aim(a, { 25.25, 61.25, 3.25 })
		h:run(0.1)
		a.frame.tools.secondary = true
		h:run(0.05)
		a.frame.tools.secondary = false
		h:run(0.3)
		check.eq(alice.tools.blocks, 409, "carved one 0.5 m block")
		check.eq(h.world:get(50, 122, 6), Block.AIR, "the aimed 0.5 m block")
		check.eq(h.world:get(50, 122, 7), Block.solid(0x808080), "its cell neighbour stays")
	end)

	test("building: a 1 m block costs one block, a 0.5 m block one unit", function()
		local h = Harness.new(3)
		local a = h:duel()
		local alice = server(h, 1)
		a.frame.tools.tool = Tools.BLOCK
		h:run(0.6)
		-- Aim at the ground 3 m ahead.
		Harness.aim(a, { alice.body.x + 3.25, alice.body.y + 0.25, 2.0 })
		a.frame.tools.primary = true
		h:run(0.05)
		a.frame.tools.primary = false
		h:run(0.6)
		check.eq(alice.tools.blocks, 512 - 8)
		local blocks = Tools.blockCount(a.session.tools.blocks)
		check.eq(blocks, 63)
		a.frame.tools.fine = true
		a.frame.tools.primary = true
		h:run(0.05)
		a.frame.tools.primary = false
		a.frame.tools.fine = false
		h:run(0.6)
		check.eq(alice.tools.blocks, 512 - 9)
	end)

	test("grenade: thrown, explodes after the fuse, kills a nearby enemy, leaves a crater", function()
		local h = Harness.new(3)
		local a, b = h:duel()
		h:run(2.1)
		local bob = server(h, 2)
		local alice = server(h, 1)
		-- Throw at the ground next to Bob: aim low, short fuse by cooking 2 s.
		bob.body.x, bob.body.y = alice.body.x + 6, alice.body.y
		h:run(0.1)
		Harness.aim(a, { bob.body.x - 1, bob.body.y, 1.0 })
		a.frame.tools.tool = Tools.GRENADE
		h:run(0.6)
		a.frame.tools.primary = true
		h:run(2.0)
		a.frame.tools.primary = false
		local died = h:runUntil(2, function()
			return bob.life == "dead"
		end)
		check.truthy(died, "enemy killed by the grenade")
		h:run(0.1)
		check.eq(a.session.killFeed[#a.session.killFeed].cause, Protocol.CAUSE_GRENADE)
		check.eq(alice.tools.grenades, 2)
		local explosion = a.session.explosions[#a.session.explosions]
		check.truthy(explosion, "everyone sees the explosion")
		local holes = 0
		for x = 0, 255 do
			if h.world:get(x, 122, 3) == Block.AIR then
				holes += 1
			end
		end
		check.truthy(holes > 0, "crater in the ground")
	end)

	test("god mode: immune, endless stock, attacker told; not for regular players", function()
		local h = Harness.new(3)
		local a = h:join(1, "Dev", true)
		local b = h:join(2, "Player", false)
		h:run(0.2)
		h:load(a)
		h:load(b)
		h:run(2.5)
		a.session:setGod(true)
		b.session:setGod(true)
		h:run(0.2)
		check.truthy(server(h, 1).god)
		check.falsy(server(h, 2).god, "not allowed")
		check.truthy(b.session.remotes[1].god, "others see the tag")
		Harness.aim(b, { a.session.body.x, a.session.body.y, a.session.body.z + 2.4 })
		b.frame.tools.primary = true
		h:run(2)
		b.frame.tools.primary = false
		check.eq(server(h, 1).health, 100)
		check.truthy(#b.session.messages >= 1 and #b.session.messages <= 2, "told once per 2 s")
		a.frame.tools.tool = Tools.BLOCK
		h:run(0.6)
		check.eq(server(h, 1).tools.blocks, 512)
	end)

	test("war mode: bullets blow up like grenades, comes with god mode; not for regular players", function()
		local h = Harness.new(3)
		local a = h:join(1, "Dev", true)
		local b = h:join(2, "Player", false)
		h:run(0.2)
		h:load(a)
		h:load(b)
		h:run(2.5)
		a.session:setWar(true)
		b.session:setWar(true)
		h:run(0.2)
		local dev = server(h, 1)
		check.truthy(dev.war)
		check.truthy(dev.god, "war mode turns god mode on")
		check.truthy(a.session.war, "confirmed to the player")
		check.falsy(server(h, 2).war, "not allowed")
		-- One rifle shot at the ground 8 m ahead: a grenade-sized crater that everyone sees.
		local tx, ty = dev.body.x + 8, dev.body.y
		Harness.aim(a, { tx, ty, Harness.GROUND })
		a.frame.tools.tool = Tools.GUN
		h:run(0.6)
		local seen = #b.session.explosions
		a.frame.tools.primary = true
		h:run(0.05)
		a.frame.tools.primary = false
		h:run(0.5)
		check.truthy(#b.session.explosions > seen, "others see the blast")
		local removed = 0
		for x = math.floor(tx * 2) - 6, math.floor(tx * 2) + 6 do
			for y = math.floor(ty * 2) - 6, math.floor(ty * 2) + 6 do
				for z = 2, 3 do
					if h.world:get(x, y, z) == Block.AIR then
						removed += 1
					end
				end
			end
		end
		check.truthy(removed >= 20, `{removed} blocks blown away`)
		check.eq(dev.health, 100, "the shooter is unhurt")
		-- Turning god mode off ends war mode too.
		a.session:setGod(false)
		h:run(0.2)
		check.falsy(dev.war)
		check.falsy(a.session.war)
	end)

	test("own player drawn between 60 Hz steps, so motion is smooth above 60 fps", function()
		local h = Harness.new(3)
		local a = h:join(1, "A")
		h:run(0.2)
		h:load(a)
		h:run(2.5)
		a.frame.move.forward = true
		h:run(0.5)
		local s = a.session
		local x0, y0 = s:drawPosition(0)
		local x1, y1 = s:drawPosition(1)
		local xh, yh = s:drawPosition(0.5)
		check.truthy(math.abs(x1 - x0) + math.abs(y1 - y0) > 0.05, "moved during the last step")
		check.near(x0, s.prevX + s.smoothX, 1e-9, "a step ago")
		check.near(x1, s.body.x + s.smoothX, 1e-9, "the newest step")
		check.near(xh, (x0 + x1) / 2, 1e-9, "halfway")
		check.near(yh, (y0 + y1) / 2, 1e-9, "halfway")
	end)

	test("fog of war: distant enemies aren't sent, teammates are", function()
		local h = Harness.new(2)
		local a = h:join(1, "A")
		local b = h:join(2, "B")
		local c = h:join(3, "C")
		h:run(0.2)
		h:load(a)
		h:load(b)
		h:load(c)
		h:run(0.5)
		-- Move B (green) far away from A (blue); C is A's teammate, also far.
		server(h, 2).body.x, server(h, 2).body.y = 127, 127
		server(h, 3).team = 0
		server(h, 3).body.x, server(h, 3).body.y = 127, 1
		server(h, 1).body.x, server(h, 1).body.y = 1, 1
		h:run(0.1)
		a.session.remotes[2].snapshots = {}
		a.session.remotes[3].snapshots = {}
		h:run(0.5)
		check.eq(#a.session.remotes[2].snapshots, 0, "enemy 179 m away")
		check.truthy(#a.session.remotes[3].snapshots > 0, "teammate always sent")
	end)

	test("changing team kills and switches", function()
		local h = Harness.new(2)
		local a = h:duel()
		a.session:chooseTeam(1)
		h:run(0.2)
		check.eq(server(h, 1).team, 1)
		check.eq(a.session.life, "dead")
		check.eq(a.session.killFeed[#a.session.killFeed].cause, Protocol.CAUSE_TEAM_CHANGE)
	end)

	test("a new player picks the team: no spawn before, and either team is fine", function()
		local h = Harness.new(2)
		local a = h:join(1, "Alice")
		local b = h:join(2, "Bob")
		h:run(0.2)
		h:load(a)
		b.session:setMap(h.match.header)
		b.world = b.session.world :: any
		h:run(1)
		check.eq(a.session.life, "alive")
		check.eq(server(h, 2).life, "waiting", "still choosing")
		check.eq(b.session.team, 1, "the smaller team is suggested")
		check.truthy(b.session.remotes[1].chosen)
		check.falsy(a.session.remotes[2].chosen, "others don't count them yet")
		b.session:chooseTeam(0)
		h:run(0.2)
		check.eq(b.session.life, "alive")
		check.eq(server(h, 2).team, 0, "their pick, not the suggestion")
		check.truthy(a.session.remotes[2].chosen)
		check.eq(a.session.remotes[2].team, 0)
		check.eq(#a.session.killFeed, 0, "the first choice is no team change")
	end)

	test("choosing before the world is ready spawns once it is", function()
		local h = Harness.new(2)
		local a = h:join(1, "Alice")
		a.session:chooseTeam(1)
		h:run(0.2)
		check.eq(server(h, 1).life, "waiting")
		a.session:setMap(h.match.header)
		a.world = a.session.world :: any
		h:run(0.2)
		check.eq(a.session.life, "alive")
		check.eq(server(h, 1).team, 1)
	end)

	-- Blue's area on rough ground: a river through it, a tall roof, a wall and a thin tree.
	local function roughArea(): Harness.Harness
		local h = Harness.new(0, function(w)
			for x = 0, 99 do
				for y = 0, 255 do
					if x >= 40 and x < 60 then
						w:setRaw(x, y, 2, Block.AIR)
						w:setRaw(x, y, 3, Block.AIR)
					elseif x >= 88 then
						for z = 4, 30 do
							w:setRaw(x, y, z, Block.DIRT)
						end
					elseif x == 30 or (x == 10 and y % 8 == 0) then
						for z = 4, 8 do
							w:setRaw(x, y, z, Block.DIRT)
						end
					end
				end
			end
		end)
		h.match.header.spawns = {
			{ team = 0, areas = { { { 0, 20, 0 }, { 50, 100, 0 } } } },
			{ team = 1, areas = { { { 100, 20, 0 }, { 120, 100, 0 } } } },
		}
		return h
	end

	test("spawn spots: spread over the area, on open dry ground", function()
		local h = roughArea()
		local seen, different = {}, 0
		for _ = 1, 400 do
			local at = h.match:spawnPoint(0)
			local x, y = math.floor(at[1] * 2), math.floor(at[2] * 2)
			check.truthy(at[1] >= 0 and at[1] <= 50 and at[2] >= 20 and at[2] <= 100, "inside the area")
			check.truthy(math.abs(at[3] - Harness.GROUND) < 0.01, `on the ground, not in the river or on a roof ({at[3]} m)`)
			for dx = -1, 1 do
				for dy = -1, 1 do
					check.truthy(h.world:topBlock(x + dx, y + dy) <= 3, "not inside a wall")
				end
			end
			if not seen[x + y * 256] then
				seen[x + y * 256] = true
				different += 1
			end
		end
		check.truthy(different > 350, `{different} different spots of 400`)
	end)

	test("spawn spots: away from enemies and not on top of anyone", function()
		local h = roughArea()
		local a, b = h:duel()
		local enemy, friend = server(h, 2), server(h, 1)
		enemy.body.x, enemy.body.y = 35, 30
		friend.body.x, friend.body.y = 10, 90
		for _ = 1, 200 do
			local at = h.match:spawnPoint(0)
			local function away(p: any): number
				return math.sqrt((p.body.x - at[1]) ^ 2 + (p.body.y - at[2]) ^ 2)
			end
			check.truthy(away(enemy) >= 39, `{away(enemy)} m from the enemy`)
			check.truthy(away(friend) >= 1.9, `{away(friend)} m from a teammate`)
		end
		check.truthy(a and b)
	end)

	test("a map without spawn areas: an area in each half; all sea falls back to the nearest ground", function()
		local h = Harness.new(0)
		h.match.header.spawns = {}
		for team = 0, 1 do
			for _ = 1, 50 do
				local at = h.match:spawnPoint(team)
				check.near(at[1], if team == 0 then 32 else 96, 8.5, "in the middle of the half")
				check.near(at[2], 64, 16.5)
			end
		end
		for x = 0, 127 do
			for y = 0, 255 do
				h.world:setRaw(x, y, 2, Block.AIR)
				h.world:setRaw(x, y, 3, Block.AIR)
			end
		end
		local at = h.match:spawnPoint(0)
		check.near(at[1], 64.25, 0.01, "the shore")
	end)
end
