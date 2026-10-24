--!strict
-- Region streaming (see `net/sync` "Map delivery", "Waiting for nearby regions"): a player's
-- Session asks the server for the regions around it and keeps block changes in order with the
-- snapshots; the Match serves and caches snapshots within limits.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Base64 = require("../src/shared/Base64")
local Block = require("../src/shared/Block")
local MapPackage = require("../src/shared/MapPackage")
local Protocol = require("../src/shared/Protocol")
local Session = require("../src/shared/Session")
local World = require("../src/shared/World")
local Harness = require("./lib/harness")
local check = require("./lib/check")

-- A 1 km × 1 km header with Blue spawning around (101, 101) m.
local function bigHeader(): MapPackage.Header
	return {
		format = MapPackage.FORMAT,
		version = MapPackage.VERSION,
		name = "Big",
		author = "",
		description = "",
		fogColour = 0,
		size = { 2048, 2048, 64 },
		waterLevel = nil,
		regionCells = 64,
		spawns = { { team = 0, areas = { { { 100, 100, 2 }, { 102, 102, 2 } } } } },
		regions = {},
	} :: any
end

-- A world with solid ground up to 2 m everywhere, built from layered chunks (no per-block work).
local function groundWorld(sx: number, sy: number, sz: number): World.World
	local w = World.new(sx, sy, sz)
	local layers = buffer.create(64)
	buffer.writeu32(layers, 0, Block.DIRT)
	buffer.writeu32(layers, 4, Block.DIRT)
	for ccy = 0, w.chunksY - 1 do
		for ccx = 0, w.chunksX - 1 do
			w:setChunkLayers(w:chunkIndex(ccx, ccy, 0), layers)
		end
	end
	return w
end

local function newSession(): (Session.Session, { buffer })
	local sent: { buffer } = {}
	local s = Session.new({
		event = function(b)
			table.insert(sent, b)
		end,
		input = function() end,
	}, Harness.decompress)
	return s, sent
end

-- Region requests among sent messages, from index `from` on.
local function requests(sent: { buffer }, from: number?): { { number } }
	local out = {}
	for i = from or 1, #sent do
		local r = Protocol.reader(sent[i])
		if Protocol.ru8(r) == Protocol.CL_REGION_REQUEST then
			table.insert(out, { Protocol.ru16(r), Protocol.ru16(r) })
		end
	end
	return out
end

local function regionMessage(world: World.World, rx: number, ry: number, tick: number): buffer
	return Protocol.encodeRegion(rx, ry, tick, Harness.compress(MapPackage.encodeRegion(world, rx, ry)))
end

local function blocksMessage(tick: number, changes: { { number } }): buffer
	return Protocol.encodeBlocks(Protocol.SV_BLOCKS, tick, changes)[1]
end

local function distance(rx: number, ry: number, px: number, py: number): number
	local dx = math.max(rx * 64 - px, 0, px - (rx * 64 + 64))
	local dy = math.max(ry * 64 - py, 0, py - (ry * 64 + 64))
	return math.sqrt(dx * dx + dy * dy)
end

return function(test)
	test("requests nearest first, at most 4 at once and 8 per second", function()
		local server = groundWorld(2048, 2048, 64)
		local s, sent = newSession()
		s:setMap(bigHeader())
		s:update(0)
		local first = requests(sent)
		check.eq(#first, 4, "4 outstanding")
		check.eq(first[1][1], 1)
		check.eq(first[1][2], 1, "the spawn area's own region first")
		local last = 0
		for _, rq in first do
			local d = distance(rq[1], rq[2], 101, 101)
			check.truthy(d >= last, "nearest first")
			last = d
		end
		for _, rq in first do
			s:receive(regionMessage(server, rq[1], rq[2], 0))
		end
		s:update(0)
		local second = requests(sent, #sent - 3)
		check.eq(#second, 4, "4 more: 8 per second")
		for _, rq in second do
			s:receive(regionMessage(server, rq[1], rq[2], 0))
		end
		local count = #sent
		s:update(0)
		check.eq(#sent, count, "out of request tokens")
		s:update(0.25)
		check.eq(#sent, count + 2, "2 tokens after a quarter second")
		check.eq(s:loadedRegionCount(), 8)
	end)

	test("block changes are ordered against region snapshots by tick", function()
		local server = groundWorld(2048, 2048, 64)
		local s = newSession()
		s:setMap(bigHeader())
		s:update(0) -- asks for region (1, 1) first
		local a, b = { 130, 130, 10 }, { 140, 140, 10 }
		-- An old change (tick 3) the snapshot (tick 5) already reverted, and a newer one
		-- (tick 7) that overtook the snapshot.
		s:receive(blocksMessage(3, { { a[1], a[2], a[3], Block.solid(0x111111) } }))
		s:receive(blocksMessage(7, { { b[1], b[2], b[3], Block.solid(0x222222) } }))
		s:receive(regionMessage(server, 1, 1, 5))
		local w = s.world :: World.World
		check.eq(w:get(a[1], a[2], a[3]), Block.AIR, "older than the snapshot: dropped")
		check.eq(w:get(b[1], b[2], b[3]), Block.solid(0x222222), "newer: applied after loading")
		-- Once loaded: late old changes are ignored, new ones apply.
		s:receive(blocksMessage(4, { { b[1], b[2], b[3], Block.AIR } }))
		check.eq(w:get(b[1], b[2], b[3]), Block.solid(0x222222))
		s:receive(blocksMessage(8, { { a[1], a[2], a[3], Block.solid(0x333333) } }))
		check.eq(w:get(a[1], a[2], a[3]), Block.solid(0x333333))
		-- Changes in regions that aren't held are ignored.
		s:receive(blocksMessage(9, { { 1000, 1000, 10, Block.solid(0x444444) } }))
		check.eq(w:get(1000, 1000, 10), Block.AIR)
		check.falsy(w:isChunkLoaded(1000 // 32, 1000 // 32, 0))
	end)

	test("collapses are ordered against region snapshots too", function()
		local server = groundWorld(2048, 2048, 64)
		local s = newSession()
		s:setMap(bigHeader())
		s:update(0) -- asks for region (1, 1) first
		-- The snapshot (tick 5) has a 1 m cube that a collapse at tick 7 removes, and one that a
		-- collapse at tick 3 removed before the snapshot was taken (rebuilt since).
		for i = 0, 7 do
			server:setRaw(130 + i % 2, 130 + (i // 2) % 2, 10 + i // 4, Block.solid(0x555555))
			server:setRaw(140 + i % 2, 140 + (i // 2) % 2, 10 + i // 4, Block.solid(0x666666))
		end
		local function collapse(tick: number, x: number): buffer
			return Protocol.encodeCollapse(tick, 1, { { x, x, 10, 2, Block.solid(0x555555), Block.AIR } })[1]
		end
		s:receive(collapse(3, 140))
		s:receive(collapse(7, 130))
		s:receive(regionMessage(server, 1, 1, 5))
		local w = s.world :: World.World
		check.eq(w:get(131, 131, 11), Block.AIR, "newer collapse applied after loading")
		check.eq(w:get(141, 141, 11), Block.solid(0x666666), "older collapse dropped")
		check.eq(#s:takeCollapses(), 0, "nothing to animate for a region that was loading")
		s:receive(collapse(9, 140))
		check.eq(w:get(140, 140, 10), Block.AIR)
		local shown = s:takeCollapses()
		check.eq(#shown, 1, "a loaded region's collapse is animated")
		check.eq(#shown[1].entries, 1)
	end)

	test("no simulation until the ground within 32 m is loaded", function()
		local server = groundWorld(2048, 2048, 64)
		local s = newSession()
		s:setMap(bigHeader())
		s:receive(Protocol.message(Protocol.SV_WELCOME, function(w)
			Protocol.u8(w, 1)
			Protocol.u32(w, 0)
			Protocol.bool(w, false)
			Protocol.u32(w, 0)
			Protocol.str(w, "Big")
		end))
		s:receive(Protocol.message(Protocol.SV_SPAWNED, function(w)
			Protocol.u8(w, 1)
			Protocol.u8(w, 0)
			Protocol.u8(w, 0)
			Protocol.f64(w, 101)
			Protocol.f64(w, 101)
			Protocol.f64(w, 2.01)
		end))
		check.eq(s.life, "alive")
		local frame = Protocol.newFrame()
		frame.move.forward = true
		s:fixedTick(frame)
		check.eq(#s.pending, 0, "waiting for the ground")
		-- Regions within 32 m of (101, 101): (1, 1), (2, 1) and (1, 2), requested first.
		s:update(0)
		s:receive(regionMessage(server, 1, 1, 0))
		s:receive(regionMessage(server, 2, 1, 0))
		s:fixedTick(frame)
		check.eq(#s.pending, 0, "one region still missing")
		s:receive(regionMessage(server, 1, 2, 0))
		s:fixedTick(frame)
		check.eq(#s.pending, 1, "simulating")
	end)

	test("server: region requests are limited and checked", function()
		local h = Harness.new(1, nil, groundWorld(1024, 1024, 64)) -- 512 m: 8 × 8 regions
		h:join(1, "Bob")
		local function request(rx: number, ry: number): boolean
			return h.match:receive(1, Protocol.encodeRegionRequest(rx, ry))
		end
		check.falsy(request(8, 0), "out of range")
		for i = 0, 3 do
			check.truthy(request(i, 0))
		end
		check.truthy(request(2, 0), "a repeated request is merged")
		check.eq(#h.match.players[1].regionRequests, 4)
		check.falsy(request(4, 0), "a fifth waiting request is refused")
		h.match:step()
		check.eq(#h.match.players[1].regionRequests, 0, "served within the burst")
	end)

	test("server: snapshots are cached until their region changes", function()
		local h = Harness.new(1)
		local first = h.match:regionSnapshot(0)
		check.truthy(rawequal(first, h.match:regionSnapshot(0)), "reused")
		local other = h.match:regionSnapshot(1)
		h.match.world:placeBlock(10, 10, 10, 0x123456) -- region (0, 0)
		local again = h.match:regionSnapshot(0)
		check.falsy(rawequal(first, again), "re-encoded after an edit")
		check.truthy(rawequal(other, h.match:regionSnapshot(1)), "other regions keep theirs")
		local copy = World.new(256, 256, 64, true)
		MapPackage.loadRegion(copy, 0, 0, Harness.decompress(again))
		check.eq(copy:get(10, 10, 10), Block.solid(0x123456))
	end)

	test("late joiner sees changes made before and while loading", function()
		local h = Harness.new(5)
		local a = h:duel()
		h.match.world:placeBlock(30, 30, 10, 0xABCDEF)
		h.match.world:removeBlock(31, 31, 3)
		h:run(0.2)
		local c = h:join(3, "Late")
		h:run(0.2)
		h:load(c)
		-- Keep editing every region while the snapshots are on their way.
		local edits = 0
		for _ = 1, 30 do
			h:step()
			for rx = 0, 1 do
				for ry = 0, 1 do
					h.match.world:placeBlock(rx * 128 + 20 + edits % 40, ry * 128 + 20, 12, 0x100000 + edits)
				end
			end
			edits += 1
		end
		check.truthy(h:runUntil(2, function()
			return c.session:loadedRegionCount() == 4
		end))
		h:run(0.2)
		check.eq(c.world:get(30, 30, 10), Block.solid(0xABCDEF))
		check.eq(c.world:get(31, 31, 3), Block.AIR)
		for z = 0, 15 do
			for y = 0, 255 do
				for x = 0, 255 do
					if c.world:get(x, y, z) ~= h.match.world:get(x, y, z) then
						error(`block {x},{y},{z} differs from the server`)
					end
				end
			end
		end
		check.eq(a.world:get(30, 30, 10), Block.solid(0xABCDEF), "existing players got it live")
	end)

	test("walking across a big map loads ahead and unloads behind", function()
		local h = Harness.new(2, nil, groundWorld(2048, 512, 64))
		local a = h:join(1, "Walker")
		h:run(0.1)
		h:load(a)
		check.truthy(h:runUntil(2, function()
			return a.session.life == "alive" and a.session:nearbyLoaded()
		end))
		a.frame.move.forward = true
		a.frame.move.sprint = true
		a.frame.move.yaw = 0
		local most = 0
		local walked = h:runUntil(120, function()
			most = math.max(most, a.session:loadedRegionCount())
			return h.match.players[1].body.x > 340
		end)
		check.truthy(walked, `walked to x = {h.match.players[1].body.x}`)
		check.falsy(a.session:isRegionLoaded(0, 0), "the start is far behind")
		check.truthy(a.session:isRegionLoaded(7, 0), "ahead (448–512 m) is loaded")
		check.truthy(most <= 9 * 4, `at most {most} regions held`)
		check.truthy(a.session.lastCorrection < 0.01, "prediction never disagreed")
		check.falsy(a.world:isChunkLoaded(0, 0, 0))
	end)

	test("memory: a player's share of the 2 km map is under 24 MiB", function()
		local dir = "maps/bigmap"
		if not fs.isFile(`{dir}/header.txt`) then
			print("    (skipped: generate it with `cargo run --release -p webspades-tools -- bigmap maps/bigmap`)")
			return
		end
		local header = serde.decode("json", fs.readFile(`{dir}/header.txt`))
		local world = MapPackage.newWorld(header, true)
		local cx, cy = 1024, 1024
		local loaded = 0
		for _, entry in header.regions do
			if distance(entry.x, entry.y, cx, cy) <= Session.UNLOAD_RADIUS then
				local parts = {}
				for part = 1, entry.parts do
					parts[part] = fs.readFile(`{dir}/{MapPackage.partName(entry, part)}.txt`)
				end
				local data = serde.decompress("zstd", buffer.tostring(Base64.decode(table.concat(parts))))
				MapPackage.loadRegion(world, entry.x, entry.y, buffer.fromstring(data))
				loaded += 1
			end
		end
		local bytes = world:memoryBytes()
		print(string.format("    %d regions within %d m: %.1f MiB", loaded, Session.UNLOAD_RADIUS, bytes / 1048576))
		check.truthy(bytes < 24 * 1048576)
	end)
end
