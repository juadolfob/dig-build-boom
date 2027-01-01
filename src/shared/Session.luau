--!strict
-- The client's view of a match (see `net/sync`): own-player prediction with replay on every
-- acknowledged state, remote players buffered for interpolation, the regions of the map around
-- the player streamed from the server, and every server event turned into state the renderer
-- and HUD read. Pure Luau: the Roblox client script feeds it messages and input frames; Lune
-- tests connect it to a Match in memory.

local Block = require("./Block")
local Grenade = require("./Grenade")
local MapPackage = require("./MapPackage")
local Movement = require("./Movement")
local PlayerSim = require("./PlayerSim")
local Protocol = require("./Protocol")
local Ray = require("./Ray")
local Tools = require("./Tools")
local World = require("./World")

local Session = {}
Session.__index = Session

-- Other players are shown this many ticks behind the newest update (100 ms).
Session.INTERP_TICKS = 6
-- Prediction errors are blended away over this long (s).
Session.SMOOTHING = 0.1
Session.KILL_FEED_SECONDS = 6
Session.BLOCK_DAMAGE_SECONDS = 10
-- Region streaming (metres): load regions within LOAD_RADIUS of the player (or of the team's
-- spawn areas while waiting to spawn), unload beyond UNLOAD_RADIUS, and only simulate once
-- everything within READY_RADIUS is loaded.
Session.LOAD_RADIUS = 200
Session.UNLOAD_RADIUS = 264
Session.READY_RADIUS = 32
Session.MAX_OUTSTANDING = 4
Session.REQUESTS_PER_SECOND = 8
Session.REQUEST_TIMEOUT = 10

local REGION_METRES = 64
-- Region state while its snapshot is on the way (otherwise the snapshot's tick).
local LOADING = -1

export type Send = {
	-- Reliable message to the server.
	event: (buf: buffer) -> (),
	-- Unreliable message to the server (inputs).
	input: (buf: buffer) -> (),
}

export type Remote = {
	id: number,
	name: string,
	team: number,
	-- Has chosen a team; until then `team` is only the one suggested to them.
	chosen: boolean,
	alive: boolean,
	tool: number,
	colour: number,
	weapon: number,
	god: boolean,
	snapshots: { { tick: number, snap: Protocol.Snapshot } },
	-- Interpolated state for drawing (updated by `Session.interpolate`).
	shown: Protocol.Snapshot?,
}

-- A group of blocks that fell (removed from the world already), for the falling animation.
export type Collapse = { id: number, entries: { Protocol.CollapseEntry }, at: number }
export type KillEntry = { killer: number?, victim: number, cause: number, weapon: number, at: number }
export type Shot = { shooter: number, origin: { number }, directions: { { number } }, at: number }
export type Explosion = { x: number, y: number, z: number, at: number }

export type Session = typeof(setmetatable(
	{} :: {
		send: Send,
		decompress: (data: buffer) -> buffer,
		header: MapPackage.Header?,
		world: World.World?,
		ready: boolean,
		backlog: { buffer },
		myId: number?,
		godAllowed: boolean,
		-- War mode (every own bullet explodes), as last confirmed by the server.
		war: boolean,
		fogColour: number,
		mapName: string,
		-- Own player.
		team: number,
		chosen: boolean,
		life: "waiting" | "alive" | "dead",
		health: number,
		body: Movement.Body,
		tools: Tools.State,
		nextSeq: number,
		pending: { { seq: number, frame: Protocol.Frame } },
		lastAck: number?,
		smoothX: number,
		smoothY: number,
		smoothZ: number,
		-- Own position before the newest 60 Hz step, so that frames between steps are drawn in
		-- between (see `drawPosition`).
		prevX: number,
		prevY: number,
		prevZ: number,
		-- Size of the latest prediction correction (m), for tests and the debug overlay.
		lastCorrection: number,
		deadAt: number,
		nextWeapon: number,
		-- Others.
		remotes: { [number]: Remote },
		serverTick: number,
		renderTick: number,
		-- Feedback for the renderer and HUD (consumed by the client).
		killFeed: { KillEntry },
		shots: { Shot },
		explosions: { Explosion },
		collapses: { Collapse },
		grenades: { Grenade.Grenade },
		blockDamage: { [number]: { damage: number, at: number } },
		messages: { { text: string, at: number } },
		damageFlash: number,
		damageFrom: { number }?,
		recoilPitch: number,
		recoilYaw: number,
		lastAction: Tools.Action?,
		lastActionAt: number,
		changedBlocks: { { number } },
		-- Settings from the server: whether loading worked, and the saved JSON.
		settings: { ok: boolean, json: string }?,
		now: number,
		-- Regions: LOADING or the tick of their snapshot, by key (rx + regionsX × ry); block
		-- changes received while loading ({tick, x, y, z, value}); requests on the way.
		regionsX: number,
		regionsY: number,
		regions: { [number]: number },
		regionChanges: { [number]: { { number } } },
		inflight: { [number]: number },
		inflightCount: number,
		requestTokens: number,
		-- Regions loaded and unloaded since the renderer last asked ({rx, ry}).
		loadedRegions: { { number } },
		unloadedRegions: { { number } },
	},
	Session
))

-- `decompress` undoes the server's region compression (zstd through EncodingService in Roblox).
function Session.new(send: Send, decompress: (data: buffer) -> buffer): Session
	local self = setmetatable({
		send = send,
		decompress = decompress,
		header = nil,
		world = nil,
		ready = false,
		backlog = {},
		myId = nil,
		godAllowed = false,
		war = false,
		fogColour = 0x80E8FF,
		mapName = "",
		team = 0,
		chosen = false,
		life = "waiting" :: "waiting" | "alive" | "dead",
		health = 0,
		body = Movement.newBody(0, 0, 0),
		tools = Tools.newState(Tools.RIFLE, 0x7F7F7F),
		nextSeq = 0,
		pending = {},
		lastAck = nil,
		smoothX = 0,
		smoothY = 0,
		smoothZ = 0,
		prevX = 0,
		prevY = 0,
		prevZ = 0,
		lastCorrection = 0,
		deadAt = 0,
		nextWeapon = Tools.RIFLE,
		remotes = {},
		serverTick = 0,
		renderTick = 0,
		killFeed = {},
		shots = {},
		explosions = {},
		collapses = {},
		grenades = {},
		blockDamage = {},
		messages = {},
		damageFlash = 0,
		damageFrom = nil,
		recoilPitch = 0,
		recoilYaw = 0,
		lastAction = nil,
		lastActionAt = 0,
		changedBlocks = {},
		settings = nil,
		now = 0,
		regionsX = 0,
		regionsY = 0,
		regions = {},
		regionChanges = {},
		inflight = {},
		inflightCount = 0,
		requestTokens = Session.REQUESTS_PER_SECOND,
		loadedRegions = {},
		unloadedRegions = {},
	}, Session)
	return self
end

-- The map header has arrived: make the player's copy of the world (empty until regions stream
-- in), apply queued messages and tell the server we're ready. We spawn once we have chosen a
-- team, too.
function Session.setMap(self: Session, header: MapPackage.Header)
	local world = MapPackage.newWorld(header, true)
	self.header = header
	self.world = world
	self.regionsX, self.regionsY = MapPackage.regionCounts(world)
	world:addListener(function(x, y, z, value)
		table.insert(self.changedBlocks, { x, y, z, value })
	end)
	self.ready = true
	local backlog = self.backlog
	self.backlog = {}
	for _, buf in backlog do
		self:receive(buf)
	end
	self.send.event(Protocol.message(Protocol.CL_WORLD_READY))
end

local function name(self: Session, id: number?): string
	if id == nil then
		return ""
	end
	local r = self.remotes[id]
	return if r then r.name else "?"
end
Session.playerName = name

function Session.remote(self: Session, id: number): Remote
	local r = self.remotes[id]
	if not r then
		r = {
			id = id,
			name = "?",
			team = 0,
			chosen = false,
			alive = false,
			tool = Tools.GUN,
			colour = 0x7F7F7F,
			weapon = Tools.RIFLE,
			god = false,
			snapshots = {},
			shown = nil,
		}
		self.remotes[id] = r
	end
	return r
end

-- Messages from the server --------------------------------------------------------------

function Session.receive(self: Session, buf: buffer)
	local r = Protocol.reader(buf)
	local kind = Protocol.ru8(r)
	-- Until the world is loaded, keep everything that changes it for later.
	if
		not self.ready
		and kind ~= Protocol.SV_WELCOME
		and kind ~= Protocol.SV_STATE
		and kind ~= Protocol.SV_PLAYERS
		and kind ~= Protocol.SV_SETTINGS
	then
		table.insert(self.backlog, buf)
		return
	end
	local world = self.world
	if kind == Protocol.SV_WELCOME then
		self.myId = Protocol.ru8(r)
		self.serverTick = Protocol.ru32(r)
		self.renderTick = self.serverTick
		self.godAllowed = Protocol.rbool(r)
		self.fogColour = Protocol.ru32(r)
		self.mapName = Protocol.rstr(r)
	elseif kind == Protocol.SV_STATE then
		self:reconcile(Protocol.decodeState(r))
	elseif kind == Protocol.SV_PLAYERS then
		local tick, list = Protocol.decodePlayers(r)
		self.serverTick = math.max(self.serverTick, tick)
		for _, snap in list do
			local remote = self:remote(snap.id)
			table.insert(remote.snapshots, { tick = tick, snap = snap })
			while #remote.snapshots > 32 do
				table.remove(remote.snapshots, 1)
			end
		end
	elseif kind == Protocol.SV_JOINED then
		local id = Protocol.ru8(r)
		local remote = self:remote(id)
		remote.team = Protocol.ru8(r)
		remote.chosen = Protocol.rbool(r)
		remote.name = Protocol.rstr(r)
		if id == self.myId then
			self.team = remote.team
		end
	elseif kind == Protocol.SV_LEFT then
		self.remotes[Protocol.ru8(r)] = nil
	elseif kind == Protocol.SV_SPAWNED then
		local id = Protocol.ru8(r)
		local team, weapon = Protocol.ru8(r), Protocol.ru8(r)
		local x, y, z = Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r)
		local remote = self:remote(id)
		remote.team, remote.weapon, remote.alive = team, weapon, true
		remote.snapshots = {}
		if id == self.myId then
			self.team = team
			self.life = "alive"
			self.health = Tools.MAX_HEALTH
			self.body = Movement.newBody(x, y, z)
			local god = self.tools.god
			self.tools = Tools.newState(weapon, self.tools.colour)
			self.tools.god = god
			self.pending = {}
			self.smoothX, self.smoothY, self.smoothZ = 0, 0, 0
			self.prevX, self.prevY, self.prevZ = self.body.x, self.body.y, self.body.z
		end
	elseif kind == Protocol.SV_BLOCKS then
		local tick, changes = Protocol.decodeBlocks(r)
		if world then
			-- Loaded regions take changes newer than their snapshot; loading ones keep them for
			-- when the snapshot arrives; the rest of the map isn't held here.
			for _, c in changes do
				local key = c[1] // 128 + self.regionsX * (c[2] // 128)
				local state = self.regions[key]
				if state == LOADING then
					table.insert(self.regionChanges[key], { tick, c[1], c[2], c[3], c[4] })
				elseif state and tick > state then
					self:applyChange(world, c[1], c[2], c[3], c[4])
				end
			end
		end
	elseif kind == Protocol.SV_COLLAPSE then
		local tick, id, entries = Protocol.decodeCollapse(r)
		if world then
			local shown = {}
			for _, e in entries do
				local key = e[1] // 128 + self.regionsX * (e[2] // 128)
				local state = self.regions[key]
				if state == LOADING then
					local queue = self.regionChanges[key]
					if e[4] == 2 then
						for i = 0, 7 do
							table.insert(queue, { tick, e[1] + i % 2, e[2] + (i // 2) % 2, e[3] + i // 4, e[6] })
						end
					else
						table.insert(queue, { tick, e[1], e[2], e[3], e[6] })
					end
				elseif state and tick > state then
					if e[4] == 2 then
						world:setCell(e[1] // 2, e[2] // 2, e[3] // 2, e[6])
						for i = 0, 7 do
							self.blockDamage[e[1] + i % 2 + world.sizeX * (e[2] + (i // 2) % 2 + world.sizeY * (e[3] + i // 4))] =
								nil
						end
					else
						self:applyChange(world, e[1], e[2], e[3], e[6])
					end
					table.insert(shown, e)
				end
			end
			if #shown > 0 then
				table.insert(self.collapses, { id = id, entries = shown, at = self.now })
			end
		end
	elseif kind == Protocol.SV_REGION then
		local rx, ry, tick, data = Protocol.decodeRegion(r)
		local key = rx + self.regionsX * ry
		if self.inflight[key] then
			self.inflight[key] = nil
			self.inflightCount -= 1
		end
		if world and self.regions[key] == LOADING then
			MapPackage.loadRegion(world, rx, ry, self.decompress(data))
			self.regions[key] = tick
			for _, c in self.regionChanges[key] do
				if c[1] > tick then
					self:applyChange(world, c[2], c[3], c[4], c[5])
				end
			end
			self.regionChanges[key] = nil
			table.insert(self.loadedRegions, { rx, ry })
		end
	elseif kind == Protocol.SV_KILLED then
		local killer = Protocol.ru8(r)
		local victim = Protocol.ru8(r)
		local cause, weapon = Protocol.ru8(r), Protocol.ru8(r)
		table.insert(self.killFeed, {
			killer = if killer == Protocol.NONE then nil else killer,
			victim = victim,
			cause = cause,
			weapon = weapon,
			at = self.now,
		})
		self:remote(victim).alive = false
		if victim == self.myId then
			self.life = "dead"
			self.health = 0
			self.deadAt = self.now
			self.pending = {}
		end
	elseif kind == Protocol.SV_DAMAGED then
		local amount, health = Protocol.ru8(r), Protocol.ru8(r)
		self.health = health
		self.damageFlash = math.min(1, self.damageFlash + amount / 50)
		if Protocol.rbool(r) then
			self.damageFrom = { Protocol.rf32(r), Protocol.rf32(r), Protocol.rf32(r) }
		end
	elseif kind == Protocol.SV_SHOT then
		local shooter = Protocol.ru8(r)
		local origin = { Protocol.rf32(r), Protocol.rf32(r), Protocol.rf32(r) }
		local dirs = {}
		for _ = 1, Protocol.ru8(r) do
			table.insert(dirs, { Protocol.rf32(r), Protocol.rf32(r), Protocol.rf32(r) })
		end
		table.insert(self.shots, { shooter = shooter, origin = origin, directions = dirs, at = self.now })
	elseif kind == Protocol.SV_BLOCK_DAMAGE then
		local x, y, z = Protocol.ru16(r), Protocol.ru16(r), Protocol.ru16(r)
		local damage = Protocol.ru8(r)
		if world then
			self.blockDamage[x + world.sizeX * (y + world.sizeY * z)] = { damage = damage, at = self.now }
			table.insert(self.changedBlocks, { x, y, z, world:get(x, y, z) })
		end
	elseif kind == Protocol.SV_HELD_TOOL then
		local remote = self:remote(Protocol.ru8(r))
		remote.tool = Protocol.ru8(r)
		remote.colour = Protocol.ru32(r)
	elseif kind == Protocol.SV_TEAM then
		local id, team = Protocol.ru8(r), Protocol.ru8(r)
		local remote = self:remote(id)
		remote.team, remote.chosen = team, true
		if id == self.myId then
			self.team = team
		end
	elseif kind == Protocol.SV_GRENADE then
		local id, owner, team = Protocol.ru16(r), Protocol.ru8(r), Protocol.ru8(r)
		local pos = { Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r) }
		local vel = { Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r) }
		table.insert(self.grenades, Grenade.new(id, owner, team, pos, vel, Protocol.ru16(r)))
	elseif kind == Protocol.SV_EXPLOSION then
		local id = Protocol.ru16(r)
		local x, y, z = Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r)
		for i, g in self.grenades do
			if g.id == id then
				table.remove(self.grenades, i)
				break
			end
		end
		table.insert(self.explosions, { x = x, y = y, z = z, at = self.now })
	elseif kind == Protocol.SV_GOD then
		local id, on = Protocol.ru8(r), Protocol.rbool(r)
		self:remote(id).god = on
		if id == self.myId then
			self.tools.god = on
		end
	elseif kind == Protocol.SV_WAR then
		self.war = Protocol.rbool(r)
	elseif kind == Protocol.SV_MESSAGE then
		Protocol.ru8(r)
		table.insert(self.messages, { text = Protocol.rstr(r), at = self.now })
	elseif kind == Protocol.SV_FOG then
		self.fogColour = Protocol.ru32(r)
	elseif kind == Protocol.SV_SETTINGS then
		local ok = Protocol.rbool(r)
		self.settings = { ok = ok, json = Protocol.rstr(r) }
	end
end

function Session.applyChange(self: Session, world: World.World, x: number, y: number, z: number, value: number)
	world:setRaw(x, y, z, value)
	if not Block.isSolid(value) then
		self.blockDamage[x + world.sizeX * (y + world.sizeY * z)] = nil
	end
end

-- Regions ----------------------------------------------------------------------------------

-- Distance (m) from a point to the nearest point of region (rx, ry).
local function regionDistance(rx: number, ry: number, px: number, py: number): number
	local x0, y0 = rx * REGION_METRES, ry * REGION_METRES
	local dx = math.max(x0 - px, 0, px - (x0 + REGION_METRES))
	local dy = math.max(y0 - py, 0, py - (y0 + REGION_METRES))
	return math.sqrt(dx * dx + dy * dy)
end

-- Where regions are needed: the own player, plus the team's spawn areas until spawned and
-- while dead.
function Session.focusPoints(self: Session): { { number } }
	local points = {}
	if self.life ~= "waiting" then
		table.insert(points, { self.body.x, self.body.y })
	end
	local world, header = self.world, self.header
	if self.life ~= "alive" and world and header then
		for _, area in MapPackage.spawnAreas(header, self.team) do
			table.insert(points, { (area[1][1] + area[2][1]) / 2, (area[1][2] + area[2][2]) / 2 })
		end
	end
	return points
end

-- Whether every region within READY_RADIUS of the own player is loaded.
function Session.nearbyLoaded(self: Session): boolean
	if not self.world then
		return false
	end
	local px, py, r = self.body.x, self.body.y, Session.READY_RADIUS
	for ry = math.max(0, (py - r) // REGION_METRES), math.min(self.regionsY - 1, (py + r) // REGION_METRES) do
		for rx = math.max(0, (px - r) // REGION_METRES), math.min(self.regionsX - 1, (px + r) // REGION_METRES) do
			if regionDistance(rx, ry, px, py) <= r then
				local state = self.regions[rx + self.regionsX * ry]
				if state == nil or state == LOADING then
					return false
				end
			end
		end
	end
	return true
end

-- Unload far regions, give up on lost requests, and ask for missing regions nearest first.
function Session.updateRegions(self: Session, dt: number)
	local world = self.world
	if not world then
		return
	end
	self.requestTokens = math.min(self.requestTokens + dt * Session.REQUESTS_PER_SECOND, Session.REQUESTS_PER_SECOND)
	local points = self:focusPoints()
	local function distance(rx: number, ry: number): number
		local best = math.huge
		for _, p in points do
			best = math.min(best, regionDistance(rx, ry, p[1], p[2]))
		end
		return best
	end
	for key, state in self.regions do
		local rx, ry = key % self.regionsX, key // self.regionsX
		if distance(rx, ry) > Session.UNLOAD_RADIUS then
			self.regions[key] = nil
			self.regionChanges[key] = nil
			if state ~= LOADING then
				world:unloadRegion(rx, ry)
				table.insert(self.unloadedRegions, { rx, ry })
			end
		end
	end
	for key, at in self.inflight do
		if self.now - at > Session.REQUEST_TIMEOUT then
			self.inflight[key] = nil
			self.inflightCount -= 1
			if self.regions[key] == LOADING then
				self.regions[key] = nil
				self.regionChanges[key] = nil
			end
		end
	end
	if self.inflightCount >= Session.MAX_OUTSTANDING or self.requestTokens < 1 then
		return
	end
	local wanted: { { number } } = {}
	local seen: { [number]: boolean } = {}
	local r = Session.LOAD_RADIUS
	for _, p in points do
		for ry = math.max(0, (p[2] - r) // REGION_METRES), math.min(self.regionsY - 1, (p[2] + r) // REGION_METRES) do
			for rx = math.max(0, (p[1] - r) // REGION_METRES), math.min(self.regionsX - 1, (p[1] + r) // REGION_METRES) do
				local key = rx + self.regionsX * ry
				if self.regions[key] == nil and not seen[key] then
					seen[key] = true
					local d = distance(rx, ry)
					if d <= r then
						table.insert(wanted, { key, d })
					end
				end
			end
		end
	end
	table.sort(wanted, function(a, b)
		return a[2] < b[2]
	end)
	for _, entry in wanted do
		if self.inflightCount >= Session.MAX_OUTSTANDING or self.requestTokens < 1 then
			break
		end
		local key = entry[1]
		self.regions[key] = LOADING
		self.regionChanges[key] = {}
		self.inflight[key] = self.now
		self.inflightCount += 1
		self.requestTokens -= 1
		self.send.event(Protocol.encodeRegionRequest(key % self.regionsX, key // self.regionsX))
	end
end

-- Number of loaded regions (for the debug overlay and tests).
function Session.loadedRegionCount(self: Session): number
	local n = 0
	for _, state in self.regions do
		if state ~= LOADING then
			n += 1
		end
	end
	return n
end

-- Whether region (rx, ry) is loaded.
function Session.isRegionLoaded(self: Session, rx: number, ry: number): boolean
	if rx < 0 or ry < 0 or rx >= self.regionsX or ry >= self.regionsY then
		return false
	end
	local state = self.regions[rx + self.regionsX * ry]
	return state ~= nil and state ~= LOADING
end

-- Take the regions loaded and unloaded since the last call (for the renderer).
function Session.takeRegionEvents(self: Session): ({ { number } }, { { number } })
	local loaded, unloaded = self.loadedRegions, self.unloadedRegions
	self.loadedRegions, self.unloadedRegions = {}, {}
	return loaded, unloaded
end

-- Reset to the server's state for the newest acknowledged input and replay the rest.
function Session.reconcile(self: Session, state: Protocol.OwnState)
	self.serverTick = math.max(self.serverTick, state.tick)
	if self.life ~= "alive" or self.world == nil then
		return
	end
	if self.lastAck and state.ack <= self.lastAck then
		return
	end
	self.lastAck = state.ack
	self.health = state.health
	local before = self.body
	while #self.pending > 0 and self.pending[1].seq <= state.ack do
		table.remove(self.pending, 1)
	end
	local body = Movement.copy(state.body)
	local tools = Tools.copy(state.tools)
	for _, p in self.pending do
		PlayerSim.step(self.world :: World.World, body, tools, p.frame, p.seq)
	end
	-- Blend away the visual difference instead of snapping.
	local dx, dy, dz = before.x - body.x, before.y - body.y, before.z - body.z
	self.lastCorrection = math.sqrt(dx * dx + dy * dy + dz * dz)
	self.smoothX += before.x - body.x
	self.smoothY += before.y - body.y
	self.smoothZ += before.z - body.z
	-- The step drawn from moves by the same correction, so what is drawn doesn't jump.
	self.prevX += body.x - before.x
	self.prevY += body.y - before.y
	self.prevZ += body.z - before.z
	self.body = body
	self.tools = tools
end

-- Input --------------------------------------------------------------------------------

-- Apply one 60 Hz input frame to the predicted player. Returns the movement events and tool
-- action for local feedback (sounds, tracers, recoil).
function Session.fixedTick(self: Session, frame: Protocol.Frame): (Movement.Events?, Tools.Action?)
	self.prevX, self.prevY, self.prevZ = self.body.x, self.body.y, self.body.z
	-- Without the ground around the player, prediction would differ from the server: wait. The
	-- server doesn't move a player whose inputs don't arrive.
	if self.life ~= "alive" or self.world == nil or not self:nearbyLoaded() then
		return nil, nil
	end
	-- Simulate with exactly the angles the server will receive.
	frame.move.yaw = Protocol.quantise(frame.move.yaw)
	frame.move.pitch = Protocol.quantise(frame.move.pitch)
	local seq = self.nextSeq
	self.nextSeq += 1
	table.insert(self.pending, { seq = seq, frame = frame })
	while #self.pending > 120 do
		table.remove(self.pending, 1)
	end
	local events, action = PlayerSim.step(self.world :: World.World, self.body, self.tools, frame, seq)
	if action then
		self.lastAction = action
		self.lastActionAt = self.now
		if action.kind == "fire" then
			local spec = Tools.WEAPONS[self.tools.weapon]
			local ex, ey, ez = Movement.eye(self.body, PlayerSim.PARAMS)
			local vx, vy, vz = Ray.viewDirection(frame.move.yaw, frame.move.pitch)
			local dirs = {}
			for pellet = 0, spec.pellets - 1 do
				table.insert(
					dirs,
					Tools.pelletDirection({ vx, vy, vz }, spec, frame.move.aim, self.body.crouched, self.myId or 0, seq, pellet)
				)
			end
			table.insert(self.shots, { shooter = self.myId or 0, origin = { ex, ey, ez }, directions = dirs, at = self.now })
			self.recoilPitch += spec.recoilPitch
			self.recoilYaw += spec.recoilYaw * (if seq % 2 == 0 then 1 else -1)
		end
	end
	return events, action
end

-- Send the newest unacknowledged frames (up to 8) to the server.
function Session.sendInputs(self: Session)
	if #self.pending == 0 then
		return
	end
	local first = math.max(1, #self.pending - Protocol.MAX_FRAMES + 1)
	local frames = {}
	for i = first, #self.pending do
		table.insert(frames, self.pending[i].frame)
	end
	self.send.input(Protocol.encodeInput(self.pending[first].seq, math.floor(self.renderTick), frames))
end

function Session.chooseTeam(self: Session, team: number)
	self.chosen = true
	self.send.event(Protocol.message(Protocol.CL_CHOOSE_TEAM, function(w)
		Protocol.u8(w, team)
	end))
end

function Session.chooseWeapon(self: Session, weapon: number)
	self.nextWeapon = weapon
	self.send.event(Protocol.message(Protocol.CL_CHOOSE_WEAPON, function(w)
		Protocol.u8(w, weapon)
	end))
end

function Session.setColour(self: Session, rgb: number)
	self.tools.colour = rgb
	self.send.event(Protocol.message(Protocol.CL_SET_COLOUR, function(w)
		Protocol.u32(w, rgb)
	end))
end

function Session.pickColour(self: Session)
	self.send.event(Protocol.message(Protocol.CL_PICK_COLOUR))
end

function Session.setGod(self: Session, on: boolean)
	self.send.event(Protocol.message(Protocol.CL_GOD_MODE, function(w)
		Protocol.bool(w, on)
	end))
end

function Session.setWar(self: Session, on: boolean)
	self.send.event(Protocol.message(Protocol.CL_WAR_MODE, function(w)
		Protocol.bool(w, on)
	end))
end

-- Time ---------------------------------------------------------------------------------

-- Advance real time by `dt` seconds: interpolation clock, smoothing, fading effects.
function Session.update(self: Session, dt: number)
	self.now += dt
	-- Remote players are drawn a fixed delay behind the newest server tick, catching up
	-- smoothly when updates arrive late or early.
	local target = self.serverTick - Session.INTERP_TICKS
	self.renderTick += dt * 60
	local drift = target - self.renderTick
	if math.abs(drift) > 30 then
		self.renderTick = target
	else
		self.renderTick += drift * math.min(1, dt * 2)
	end
	local decay = math.max(0, 1 - dt / Session.SMOOTHING)
	self.smoothX *= decay
	self.smoothY *= decay
	self.smoothZ *= decay
	self.damageFlash = math.max(0, self.damageFlash - dt * 2)
	self:updateRegions(dt)
	for i = #self.killFeed, 1, -1 do
		if self.now - self.killFeed[i].at > Session.KILL_FEED_SECONDS then
			table.remove(self.killFeed, i)
		end
	end
	for i = #self.messages, 1, -1 do
		if self.now - self.messages[i].at > Session.KILL_FEED_SECONDS then
			table.remove(self.messages, i)
		end
	end
	if self.world then
		for key, entry in self.blockDamage do
			if self.now - entry.at > Session.BLOCK_DAMAGE_SECONDS then
				self.blockDamage[key] = nil
				local w = self.world :: World.World
				local x, y, z = key % w.sizeX, (key // w.sizeX) % w.sizeY, key // (w.sizeX * w.sizeY)
				table.insert(self.changedBlocks, { x, y, z, w:get(x, y, z) })
			end
		end
	end
	self:interpolate()
end

-- Grenades in flight advance on the same fixed tick as the server.
function Session.stepGrenades(self: Session)
	local world = self.world
	if not world then
		return
	end
	for _, g in self.grenades do
		if g.fuse > 1 then
			g.fuse -= 1
			Grenade.step(world, g, Movement.TICK)
		end
	end
end

-- Interpolated remote player states at the current render tick.
function Session.interpolate(self: Session)
	local t = self.renderTick
	for _, remote in self.remotes do
		local snaps = remote.snapshots
		if #snaps == 0 then
			remote.shown = nil
			continue
		end
		local a, b = snaps[1], snaps[#snaps]
		for i = 1, #snaps - 1 do
			if snaps[i].tick <= t and snaps[i + 1].tick >= t then
				a, b = snaps[i], snaps[i + 1]
				break
			end
		end
		if t >= b.tick then
			a = b
		end
		local f = if b.tick > a.tick then math.clamp((t - a.tick) / (b.tick - a.tick), 0, 1) else 0
		local sa, sb = a.snap, b.snap
		local dyaw = (sb.yaw - sa.yaw + math.pi) % (2 * math.pi) - math.pi
		remote.shown = {
			id = sb.id,
			x = sa.x + (sb.x - sa.x) * f,
			y = sa.y + (sb.y - sa.y) * f,
			z = sa.z + (sb.z - sa.z) * f,
			yaw = sa.yaw + dyaw * f,
			pitch = sa.pitch + (sb.pitch - sa.pitch) * f,
			vx = sb.vx,
			vy = sb.vy,
			vz = sb.vz,
			flags = sb.flags,
			tool = sb.tool,
		}
	end
end

-- Where to draw the own player (predicted position plus the fading correction).
-- Where to draw the own player: `alpha` of the way from the position before the newest 60 Hz
-- step to the one after it (the fraction of a step since then; 1 draws the newest), plus the
-- correction being blended away. Drawing between steps keeps motion smooth above 60 fps.
function Session.drawPosition(self: Session, alpha: number?): (number, number, number)
	local a, b = alpha or 1, self.body
	return self.prevX + (b.x - self.prevX) * a + self.smoothX,
		self.prevY + (b.y - self.prevY) * a + self.smoothY,
		self.prevZ + (b.z - self.prevZ) * a + self.smoothZ
end

-- Take accumulated recoil (radians) to apply to the view.
function Session.takeRecoil(self: Session): (number, number)
	local p, y = self.recoilPitch, self.recoilYaw
	self.recoilPitch, self.recoilYaw = 0, 0
	return p, y
end

-- Take the groups that fell since the last call (for the falling animation).
function Session.takeCollapses(self: Session): { Collapse }
	local c = self.collapses
	self.collapses = {}
	return c
end

-- Take the blocks changed since the last call (for re-meshing).
function Session.takeChangedBlocks(self: Session): { { number } }
	local c = self.changedBlocks
	self.changedBlocks = {}
	return c
end

-- Damage (0–100) of a block, for darkening.
function Session.damageAt(self: Session, x: number, y: number, z: number): number
	local w = self.world
	if not w then
		return 0
	end
	local entry = self.blockDamage[x + w.sizeX * (y + w.sizeY * z)]
	return if entry then entry.damage else 0
end

function Session.saveSettings(self: Session, json: string)
	self.send.event(Protocol.message(Protocol.CL_SAVE_SETTINGS, function(w)
		Protocol.str(w, json)
	end))
end

function Session.respawnIn(self: Session): number
	return math.max(0, Tools.RESPAWN / 60 - (self.now - self.deadAt))
end

return Session
