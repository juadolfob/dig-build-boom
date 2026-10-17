--!strict
local Movement = require("../src/shared/Movement")
local Protocol = require("../src/shared/Protocol")
local Tools = require("../src/shared/Tools")
local check = require("./lib/check")

local function reader(buf: buffer): (number, Protocol.Reader)
	local r = Protocol.reader(buf)
	return Protocol.ru8(r), r
end

return function(test)
	test("input frames round trip with every key", function()
		local f = Protocol.newFrame()
		f.move.forward, f.move.jump, f.move.grab, f.move.aim = true, true, true, true
		f.tools.primary, f.tools.fine = true, true
		f.tools.tool = Tools.GRENADE
		f.move.yaw = Protocol.quantise(1.2345)
		f.move.pitch = Protocol.quantise(-0.5)
		local kind, r = reader(Protocol.encodeInput(77, 1234, { f, Protocol.newFrame() }))
		check.eq(kind, Protocol.CL_INPUT)
		local seq, view, frames = Protocol.decodeInput(r)
		check.eq(seq, 77)
		check.eq(view, 1234)
		check.eq(#frames, 2)
		local g = frames[1]
		check.truthy(g.move.forward and g.move.jump and g.move.grab and g.move.aim)
		check.falsy(g.move.back)
		check.truthy(g.tools.primary and g.tools.fine)
		check.eq(g.tools.tool, Tools.GRENADE)
		check.eq(g.move.yaw, f.move.yaw, "quantised yaw survives exactly")
		check.eq(g.move.pitch, f.move.pitch)
	end)

	test("8 input frames fit easily in one unreliable message", function()
		local frames = {}
		for i = 1, Protocol.MAX_FRAMES do
			frames[i] = Protocol.newFrame()
		end
		check.truthy(buffer.len(Protocol.encodeInput(1, 1, frames)) < 120)
	end)

	test("too many frames and truncated messages are rejected", function()
		local frames = {}
		for i = 1, 9 do
			frames[i] = Protocol.newFrame()
		end
		local _, r = reader(Protocol.encodeInput(1, 1, frames))
		check.falsy((pcall(Protocol.decodeInput, r)))
		local full = Protocol.encodeInput(1, 1, { Protocol.newFrame() })
		local cut = buffer.create(buffer.len(full) - 3)
		buffer.copy(cut, 0, full, 0, buffer.len(cut))
		local _, r2 = reader(cut)
		check.falsy((pcall(Protocol.decodeInput, r2)))
	end)

	test("own state round trips exactly, including hang and climb", function()
		local body = Movement.newBody(10.123456789, 20.5, 3.001)
		body.vx, body.vz, body.crouched, body.regrab = 1.5, -3.25, true, 7
		body.hang = { axis = 2, sign = -1, layer = 41, lat = 12, topBlock = 15, top = 8.0 }
		body.climb = { fromX = 1, fromY = 2, fromZ = 3, toX = 4, toY = 5, toZ = 6.001, t = 12, crouchEnd = true }
		local tools = Tools.newState(Tools.SHOTGUN, 0x123456)
		tools.pinAt = 99
		tools.reload = { shell = true, at = 500 }
		tools.blocks = 81
		local kind, r = reader(Protocol.encodeState({ ack = 4000, tick = 9000, health = 63, body = body, tools = tools }))
		check.eq(kind, Protocol.SV_STATE)
		local s = Protocol.decodeState(r)
		check.eq(s.ack, 4000)
		check.eq(s.health, 63)
		check.eq(s.body.x, body.x)
		check.eq(s.body.vz, body.vz)
		check.truthy(s.body.crouched)
		check.eq(s.body.regrab, 7)
		check.eq((s.body.hang :: Movement.Ledge).layer, 41)
		check.eq((s.body.hang :: Movement.Ledge).sign, -1)
		check.eq((s.body.climb :: Movement.Climb).toZ, 6.001)
		check.eq(s.tools.weapon, Tools.SHOTGUN)
		check.eq(s.tools.pinAt, 99)
		check.eq(s.tools.lastTick, nil)
		check.eq((s.tools.reload :: any).at, 500)
		check.eq(s.tools.blocks, 81)
		check.eq(s.tools.colour, 0x123456)
	end)

	test("64 player snapshots split into messages under 900 bytes", function()
		local list = {}
		for i = 1, 64 do
			list[i] = {
				id = i,
				x = i * 3.3,
				y = 200.25,
				z = 31.5,
				yaw = -1.0,
				pitch = 0.3,
				vx = 8,
				vy = -2.5,
				vz = 0,
				flags = Protocol.P_CROUCHED + Protocol.P_GOD,
				tool = 2,
			}
		end
		local messages = Protocol.encodePlayers(500, list)
		check.truthy(#messages >= 2)
		local seen = 0
		for _, m in messages do
			check.truthy(buffer.len(m) <= Protocol.MAX_UNRELIABLE)
			local _, r = reader(m)
			local tick, snaps = Protocol.decodePlayers(r)
			check.eq(tick, 500)
			for _, s in snaps do
				seen += 1
				local orig = list[s.id]
				check.near(s.x, orig.x, 1 / 64)
				check.near(s.yaw, orig.yaw % (2 * math.pi), 0.001)
				check.near(s.pitch, 0.3, 0.0001)
				check.near(s.vy, -2.5, 0.01)
				check.eq(s.flags, orig.flags)
			end
		end
		check.eq(seen, 64)
	end)

	test("block changes round trip and split", function()
		local changes = {}
		for i = 1, 20 do
			changes[i] = { i, 1000 + i, 63, 0x02FF00FF }
		end
		local messages = Protocol.encodeBlocks(Protocol.SV_BLOCKS, changes, 8)
		check.eq(#messages, 3)
		local all = {}
		for _, m in messages do
			local _, r = reader(m)
			for _, c in Protocol.decodeBlocks(r) do
				table.insert(all, c)
			end
		end
		check.eq(#all, 20)
		check.eq(all[20][2], 1020)
		check.eq(all[20][4], 0x02FF00FF)
	end)
end
