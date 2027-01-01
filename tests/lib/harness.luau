--!strict
-- An in-memory match: a Match and simulated clients (Sessions) exchanging encoded messages
-- with latency and optional loss, ticked at 60 Hz. Clients stream the map's regions from the
-- server like real players. Used by end-to-end tests.

local serde = require("@lune/serde")
local Block = require("../../src/shared/Block")
local Match = require("../../src/shared/Match")
local MapPackage = require("../../src/shared/MapPackage")
local Protocol = require("../../src/shared/Protocol")
local Session = require("../../src/shared/Session")
local World = require("../../src/shared/World")

local Harness = {}
Harness.__index = Harness

-- Ground top at 2.0 m (blocks z 0..3 solid) on a 128 m × 128 m map.
Harness.GROUND = 2.0

export type Client = {
	id: number,
	session: Session.Session,
	-- The client's copy of the world (set by `load`; regions stream in afterwards).
	world: World.World,
	frame: Protocol.Frame,
	toServer: { { at: number, buf: buffer } },
	toClient: { { at: number, buf: buffer } },
	-- Drop unreliable messages to the server when this returns true.
	dropInput: ((n: number) -> boolean)?,
	inputsSent: number,
}

local function flatWorld(): World.World
	local w = World.new(256, 256, 64)
	for x = 0, 255 do
		for y = 0, 255 do
			w:setRaw(x, y, 2, Block.DIRT)
			w:setRaw(x, y, 3, Block.DIRT)
		end
	end
	return w
end
Harness.flatWorld = flatWorld

local function compress(payload: buffer): buffer
	return buffer.fromstring(serde.compress("zstd", buffer.tostring(payload)))
end
Harness.compress = compress

local function decompress(data: buffer): buffer
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(data)))
end
Harness.decompress = decompress

local function header(size: { number }?): MapPackage.Header
	return {
		format = MapPackage.FORMAT,
		version = MapPackage.VERSION,
		name = "Flat",
		author = "",
		description = "",
		fogColour = 0x80E8FF,
		size = size or { 256, 256, 64 },
		waterLevel = nil,
		regionCells = 64,
		spawns = {
			{ team = 0, areas = { { { 20, 60, 2 }, { 22, 62, 2 } } } },
			{ team = 1, areas = { { { 40, 60, 2 }, { 42, 62, 2 } } } },
		},
		regions = {},
	} :: any
end

export type Harness = typeof(setmetatable(
	{} :: {
		match: Match.Match,
		world: World.World,
		clients: { [number]: Client },
		order: { number },
		latency: number,
		tick: number,
		godAllowed: { [number]: boolean },
	},
	Harness
))

-- `build(world)` may add blocks to the server's map before the match starts; `world` replaces
-- the flat 128 m map (spawn areas stay where the flat map has them).
function Harness.new(latencyTicks: number?, build: ((w: World.World) -> ())?, world: World.World?): Harness
	local world = world or flatWorld()
	if build then
		build(world)
	end
	local self = setmetatable({
		world = world,
		clients = {},
		order = {},
		latency = latencyTicks or 3,
		tick = 0,
		godAllowed = {},
	}, Harness) :: any
	local seed = 1
	self.match = Match.new(world, header({ world.sizeX, world.sizeY, world.sizeZ }), {
		mapName = "Flat",
		fogColour = 0x80E8FF,
		compress = compress,
		-- The same spawn spots on every run.
		random = function()
			seed = seed * 48271 % 2147483647
			return seed / 2147483647
		end,
	}, {
		state = function(pid, buf)
			self:deliverToClient(pid, buf)
		end,
		event = function(pid, buf)
			self:deliverToClient(pid, buf)
		end,
	})
	return self
end

function Harness.deliverToClient(self: Harness, pid: number, buf: buffer)
	local c = self.clients[pid]
	if c then
		table.insert(c.toClient, { at = self.tick + self.latency, buf = buf })
	end
end

-- Join a player. Their client gets the map's header when `load` is called and then streams
-- the regions around it from the server, like a real join.
function Harness.join(self: Harness, id: number, name: string, godAllowed: boolean?): Client
	local c: Client = {
		id = id,
		session = nil :: any,
		world = nil :: any,
		frame = Protocol.newFrame(),
		toServer = {},
		toClient = {},
		dropInput = nil,
		inputsSent = 0,
	}
	c.session = Session.new({
		event = function(buf)
			table.insert(c.toServer, { at = self.tick + self.latency, buf = buf })
		end,
		input = function(buf)
			c.inputsSent += 1
			if c.dropInput and c.dropInput(c.inputsSent) then
				return
			end
			table.insert(c.toServer, { at = self.tick + self.latency, buf = buf })
		end,
	}, decompress)
	self.clients[id] = c
	table.insert(self.order, id)
	self.match:join(id, name, godAllowed == true)
	return c
end

-- Give the client the map header (after the initial messages arrived) and join `team`, by
-- default the suggested one.
function Harness.load(self: Harness, c: Client, team: number?)
	c.session:setMap(self.match.header)
	c.world = c.session.world :: World.World
	c.session:chooseTeam(team or self.match.players[c.id].team)
end

function Harness.step(self: Harness)
	self.tick += 1
	for _, id in self.order do
		local c = self.clients[id]
		local keep = {}
		for _, m in c.toServer do
			if m.at <= self.tick then
				self.match:receive(id, m.buf)
			else
				table.insert(keep, m)
			end
		end
		c.toServer = keep
	end
	self.match:step()
	for _, id in self.order do
		local c = self.clients[id]
		local keep = {}
		for _, m in c.toClient do
			if m.at <= self.tick then
				c.session:receive(m.buf)
			else
				table.insert(keep, m)
			end
		end
		c.toClient = keep
		c.session:update(1 / 60)
		local f = Protocol.newFrame()
		f.move = table.clone(c.frame.move)
		f.tools = table.clone(c.frame.tools)
		c.session:fixedTick(f)
		c.session:stepGrenades()
		if self.tick % 2 == 0 then
			c.session:sendInputs()
		end
	end
end

function Harness.run(self: Harness, seconds: number)
	for _ = 1, math.floor(seconds * 60 + 0.5) do
		self:step()
	end
end

-- Run until `cond()` holds, at most `seconds`. Returns whether it held.
function Harness.runUntil(self: Harness, seconds: number, cond: () -> boolean): boolean
	for _ = 1, math.floor(seconds * 60 + 0.5) do
		self:step()
		if cond() then
			return true
		end
	end
	return false
end

-- Join and spawn two players on opposite teams.
function Harness.duel(self: Harness): (Client, Client)
	local a = self:join(1, "Alice")
	local b = self:join(2, "Bob")
	self:run(0.2)
	self:load(a)
	self:load(b)
	self:run(0.3)
	return a, b
end

-- Point a client's view at a point.
function Harness.aim(c: Client, target: { number })
	local x, y, z = c.session.body.x, c.session.body.y, c.session.body.z + 2.25
	local dx, dy, dz = target[1] - x, target[2] - y, target[3] - z
	c.frame.move.yaw = math.atan2(dy, dx)
	c.frame.move.pitch = math.atan2(dz, math.sqrt(dx * dx + dy * dy))
end

return Harness
