--!strict
-- The client's view of a match (see `net/sync`): own-player prediction with replay on every
-- acknowledged state, remote players buffered for interpolation, and every server event
-- turned into state the renderer and HUD read. Pure Luau: the Roblox client script feeds it
-- messages and input frames; Lune tests connect it to a Match in memory.

local Block = require("./Block")
local Grenade = require("./Grenade")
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
	alive: boolean,
	tool: number,
	colour: number,
	weapon: number,
	god: boolean,
	snapshots: { { tick: number, snap: Protocol.Snapshot } },
	-- Interpolated state for drawing (updated by `Session.interpolate`).
	shown: Protocol.Snapshot?,
}

export type KillEntry = { killer: number?, victim: number, cause: number, weapon: number, at: number }
export type Shot = { shooter: number, origin: { number }, directions: { { number } }, at: number }
export type Explosion = { x: number, y: number, z: number, at: number }

export type Session = typeof(setmetatable(
	{} :: {
		send: Send,
		world: World.World?,
		ready: boolean,
		backlog: { buffer },
		myId: number?,
		godAllowed: boolean,
		fogColour: number,
		mapName: string,
		-- Own player.
		team: number,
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
	},
	Session
))

function Session.new(send: Send): Session
	local self = setmetatable({
		send = send,
		world = nil,
		ready = false,
		backlog = {},
		myId = nil,
		godAllowed = false,
		fogColour = 0x80E8FF,
		mapName = "",
		team = 0,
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
		lastCorrection = 0,
		deadAt = 0,
		nextWeapon = Tools.RIFLE,
		remotes = {},
		serverTick = 0,
		renderTick = 0,
		killFeed = {},
		shots = {},
		explosions = {},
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
	}, Session)
	return self
end

-- The map has loaded: apply queued messages and tell the server we're ready to spawn.
function Session.setWorld(self: Session, world: World.World)
	self.world = world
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
		end
	elseif kind == Protocol.SV_BLOCKS or kind == Protocol.SV_CHANGE_LOG then
		for _, c in Protocol.decodeBlocks(r) do
			if world then
				world:setRaw(c[1], c[2], c[3], c[4])
				if not Block.isSolid(c[4]) then
					self.blockDamage[c[1] + world.sizeX * (c[2] + world.sizeY * c[3])] = nil
				end
			end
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
		self:remote(id).team = team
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
	self.body = body
	self.tools = tools
end

-- Input --------------------------------------------------------------------------------

-- Apply one 60 Hz input frame to the predicted player. Returns the movement events and tool
-- action for local feedback (sounds, tracers, recoil).
function Session.fixedTick(self: Session, frame: Protocol.Frame): (Movement.Events?, Tools.Action?)
	if self.life ~= "alive" or self.world == nil then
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
function Session.drawPosition(self: Session): (number, number, number)
	return self.body.x + self.smoothX, self.body.y + self.smoothY, self.body.z + self.smoothZ
end

-- Take accumulated recoil (radians) to apply to the view.
function Session.takeRecoil(self: Session): (number, number)
	local p, y = self.recoilPitch, self.recoilYaw
	self.recoilPitch, self.recoilYaw = 0, 0
	return p, y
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
