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
		local messages = Protocol.encodePlayers(500, list, 64)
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

	test("position scale: 1/64 m up to 1024 m, 1/32 m at 2048 m", function()
		check.eq(Protocol.positionScale(1024, 1024, 128), 64)
		check.eq(Protocol.positionScale(2048, 2048, 256), 64)
		check.eq(Protocol.positionScale(2080, 2048, 256), 32)
		check.eq(Protocol.positionScale(4096, 4096, 256), 32)
		local far = {
			{ id = 1, x = 2047.9, y = 1500.33, z = 127.5, yaw = 0, pitch = 0, vx = 0, vy = 0, vz = 0, flags = 0, tool = 0 },
		}
		local _, r = reader(Protocol.encodePlayers(9, far, 32)[1])
		local _, snaps = Protocol.decodePlayers(r)
		check.near(snaps[1].x, 2047.9, 1 / 32)
		check.near(snaps[1].y, 1500.33, 1 / 32)
		check.near(snaps[1].z, 127.5, 1 / 32)
	end)

	test("block changes carry their tick, round trip and split", function()
		local changes = {}
		for i = 1, 20 do
			changes[i] = { i, 1000 + i, 63, 0x02FF00FF }
		end
		local messages = Protocol.encodeBlocks(Protocol.SV_BLOCKS, 777, changes, 8)
		check.eq(#messages, 3)
		local all = {}
		for _, m in messages do
			local _, r = reader(m)
			local tick, list = Protocol.decodeBlocks(r)
			check.eq(tick, 777)
			for _, c in list do
				table.insert(all, c)
			end
		end
		check.eq(#all, 20)
		check.eq(all[20][2], 1020)
		check.eq(all[20][4], 0x02FF00FF)
	end)

	test("collapse: entries round trip, split into messages with one id", function()
		local entries = {}
		for i = 1, 4500 do
			entries[i] = { i % 4096, 7, 30 + i % 2, if i % 3 == 0 then 1 else 2, 0x02123456, 0x01000000 }
		end
		local messages = Protocol.encodeCollapse(99, 12, entries)
		check.eq(#messages, 2)
		local all = {}
		for _, m in messages do
			local kind, r = reader(m)
			check.eq(kind, Protocol.SV_COLLAPSE)
			local tick, id, list = Protocol.decodeCollapse(r)
			check.eq(tick, 99)
			check.eq(id, 12)
			for _, e in list do
				table.insert(all, e)
			end
		end
		check.eq(#all, 4500)
		check.eq(all[4500][1], 4500 % 4096)
		check.eq(all[3][4], 1)
		check.eq(all[3][5], 0x02123456)
		check.eq(all[3][6], 0x01000000)
	end)

	test("region request and region snapshot round trip", function()
		local kind, r = reader(Protocol.encodeRegionRequest(31, 7))
		check.eq(kind, Protocol.CL_REGION_REQUEST)
		check.eq(Protocol.ru16(r), 31)
		check.eq(Protocol.ru16(r), 7)
		local payload = buffer.fromstring("compressed bytes")
		local kind2, r2 = reader(Protocol.encodeRegion(3, 4, 123456, payload))
		check.eq(kind2, Protocol.SV_REGION)
		local rx, ry, tick, data = Protocol.decodeRegion(r2)
		check.eq(rx, 3)
		check.eq(ry, 4)
		check.eq(tick, 123456)
		check.eq(buffer.tostring(data), "compressed bytes")
		-- A truncated snapshot is rejected.
		local short = buffer.create(12)
		buffer.copy(short, 0, Protocol.encodeRegion(3, 4, 1, payload), 0, 12)
		local _, r3 = reader(short)
		check.falsy((pcall(Protocol.decodeRegion, r3)))
	end)
end
