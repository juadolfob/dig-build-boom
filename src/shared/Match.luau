--!strict
-- The authoritative match (see `net/sync`, `game/*`, `player/health`, `tools/*`, `combat/*`,
-- `world/structural-collapse`): players, teams, life and respawn, inputs, combat with lag
-- compensation, building, grenades, falling blocks, god mode and fog of war. Pure Luau: the Roblox server script feeds it messages and ticks,
-- and passes functions that send buffers to players. Lune tests run it with simulated clients.

local Block = require("./Block")
local Building = require("./Building")
local Collapse = require("./Collapse")
local Grenade = require("./Grenade")
local MapPackage = require("./MapPackage")
local Movement = require("./Movement")
local PlayerSim = require("./PlayerSim")
local Protocol = require("./Protocol")
local Ray = require("./Ray")
local Tools = require("./Tools")
local World = require("./World")

local Match = {}
Match.__index = Match

Match.TEAM_COLOURS = { [0] = 0x2F5FE0, [1] = 0x3FB04F }
Match.TEAM_NAMES = { [0] = "Blue", [1] = "Green" }
Match.DEFAULT_BLOCK_COLOUR = 0x7F7F7F
Match.HISTORY_TICKS = 16
Match.MAX_REWIND = 15
Match.INPUT_BURST = 6
Match.MAX_INPUTS_PER_TICK = 3
Match.STATE_EVERY = 2
Match.FOG_OF_WAR = 136
Match.MAX_GAP_FILL = 30
Match.GOD_NOTICE_TICKS = 120
-- War mode blasts go off this far (m) short of where the bullet hit, so they start in the air.
Match.BLAST_BACKOFF = 0.25
Match.MAX_QUEUE = 64
-- Region requests: served at most this many per second per player, at most this many waiting.
Match.REGIONS_PER_SECOND = 8
Match.MAX_REGION_REQUESTS = 4
-- A spawn is the best of this many random spots in the team's area.
Match.SPAWN_TRIES = 64
-- Spots within this height (blocks, 4 m) of the area's usual ground are neither roofs nor pits.
Match.SPAWN_LEVEL = 8
-- Spawns keep this far (m) from living enemies, and this far from everyone.
Match.SPAWN_ENEMY_DISTANCE = 40
Match.SPAWN_SPACING = 2

local P = PlayerSim.PARAMS
local TICK = Movement.TICK

export type Out = {
	-- Unreliable message to one player.
	state: (pid: number, buf: buffer) -> (),
	-- Reliable message to one player.
	event: (pid: number, buf: buffer) -> (),
}

export type Config = {
	mapName: string,
	fogColour: number,
	-- Compresses region snapshots (zstd through EncodingService in Roblox).
	compress: (payload: buffer) -> buffer,
	-- Random numbers in [0, 1) for spawn spots (`math.random` unless a test gives its own).
	random: (() -> number)?,
}

type Past = { tick: number, x: number, y: number, z: number, crouched: boolean, yaw: number }
type Queued = { seq: number, frame: Protocol.Frame, view: number }

export type Player = {
	id: number,
	name: string,
	-- Until the player has chosen, the team suggested to them (the smaller one).
	team: number,
	chosen: boolean,
	body: Movement.Body,
	frame: Protocol.Frame,
	tools: Tools.State,
	queue: { Queued },
	nextSeq: number?,
	ack: number?,
	tokens: number,
	life: "waiting" | "alive" | "dead",
	health: number,
	protectedUntil: number,
	respawnAt: number,
	nextWeapon: number,
	history: { Past },
	shownTool: number,
	shownColour: number,
	-- Input frames the server had to make up because they never arrived.
	gapFilled: number,
	godAllowed: boolean,
	god: boolean,
	godNotices: { [number]: number },
	-- War mode: every bullet explodes like a grenade where it hits (comes with god mode).
	war: boolean,
	ready: boolean,
	-- Region keys asked for and not yet sent, oldest first, and the tokens to send them.
	regionRequests: { number },
	regionTokens: number,
}

export type Match = typeof(setmetatable(
	{} :: {
		world: World.World,
		header: MapPackage.Header,
		config: Config,
		out: Out,
		tick: number,
		players: { [number]: Player },
		order: { number },
		blockDamage: { [number]: { damage: number, tick: number } },
		pendingBlocks: { Protocol.BlockChange },
		posScale: number,
		regionsX: number,
		regionsY: number,
		-- Per region: bumped by every block change in it, and the last compressed snapshot.
		regionVersions: { [number]: number },
		regionCache: { [number]: { version: number, data: buffer } },
		collapse: Collapse.Collapse,
		-- While a fallen group is removed: its changes go out as one SV_COLLAPSE.
		collapsing: boolean,
		nextCollapseId: number,
		grenades: { Grenade.Grenade },
		nextGrenadeId: number,
	},
	Match
))

local function blockKey(world: World.World, x: number, y: number, z: number): number
	return x + world.sizeX * (y + world.sizeY * z)
end

function Match.new(world: World.World, header: MapPackage.Header, config: Config, out: Out): Match
	local self = setmetatable({
		world = world,
		header = header,
		config = config,
		out = out,
		tick = 0,
		players = {},
		order = {},
		blockDamage = {},
		pendingBlocks = {},
		posScale = Protocol.positionScale(world.sizeX, world.sizeY, world.sizeZ),
		regionsX = 0,
		regionsY = 0,
		regionVersions = {},
		regionCache = {},
		collapse = Collapse.new(world),
		collapsing = false,
		nextCollapseId = 0,
		grenades = {},
		nextGrenadeId = 1,
	}, Match)
	self.regionsX, self.regionsY = MapPackage.regionCounts(world)
	world:addListener(function(x, y, z, value)
		local key = x // 128 + self.regionsX * (y // 128)
		self.regionVersions[key] = (self.regionVersions[key] or 0) + 1
		if self.collapsing then
			return
		end
		table.insert(self.pendingBlocks, { x, y, z, value })
		if not Block.isSolid(value) then
			self.collapse:seedAround(x, y, z)
		end
	end)
	return self
end

-- Messaging --------------------------------------------------------------------------------

function Match.send(self: Match, pid: number, buf: buffer)
	if self.players[pid] then
		self.out.event(pid, buf)
	end
end

function Match.broadcast(self: Match, buf: buffer, except: number?)
	for _, id in self.order do
		if id ~= except then
			self.out.event(id, buf)
		end
	end
end

local function joinedMessage(p: Player): buffer
	return Protocol.message(Protocol.SV_JOINED, function(w)
		Protocol.u8(w, p.id)
		Protocol.u8(w, p.team)
		Protocol.bool(w, p.chosen)
		Protocol.str(w, p.name)
	end)
end

local function spawnedMessage(p: Player): buffer
	return Protocol.message(Protocol.SV_SPAWNED, function(w)
		Protocol.u8(w, p.id)
		Protocol.u8(w, p.team)
		Protocol.u8(w, p.tools.weapon)
		Protocol.f64(w, p.body.x)
		Protocol.f64(w, p.body.y)
		Protocol.f64(w, p.body.z)
	end)
end

local function heldToolMessage(p: Player): buffer
	return Protocol.message(Protocol.SV_HELD_TOOL, function(w)
		Protocol.u8(w, p.id)
		Protocol.u8(w, p.tools.tool)
		Protocol.u32(w, p.tools.colour)
	end)
end

local function godMessage(p: Player): buffer
	return Protocol.message(Protocol.SV_GOD, function(w)
		Protocol.u8(w, p.id)
		Protocol.bool(w, p.god)
	end)
end

local function warMessage(p: Player): buffer
	return Protocol.message(Protocol.SV_WAR, function(w)
		Protocol.bool(w, p.war)
	end)
end

function Match.notify(self: Match, pid: number, text: string)
	self:send(
		pid,
		Protocol.message(Protocol.SV_MESSAGE, function(w)
			Protocol.u8(w, 0)
			Protocol.str(w, text)
		end)
	)
end

-- Players ------------------------------------------------------------------------------------

function Match.teamCounts(self: Match): { [number]: number }
	local counts = { [0] = 0, [1] = 0 }
	for _, p in self.players do
		counts[p.team] += 1
	end
	return counts
end

-- A player joins: they get the welcome and everyone they need to know about. They spawn once
-- their client reports its world is ready and they have chosen a team, and ask for the regions
-- around them (with every change made so far) as they need them.
function Match.join(self: Match, pid: number, name: string, godAllowed: boolean)
	local counts = self:teamCounts()
	local team = if counts[1] < counts[0] then 1 else 0
	local p: Player = {
		id = pid,
		name = name,
		team = team,
		chosen = false,
		body = Movement.newBody(0, 0, 0),
		frame = Protocol.newFrame(),
		tools = Tools.newState(Tools.RIFLE, Match.DEFAULT_BLOCK_COLOUR),
		queue = {},
		nextSeq = nil,
		ack = nil,
		tokens = Match.INPUT_BURST,
		life = "waiting",
		health = 0,
		protectedUntil = 0,
		respawnAt = 0,
		nextWeapon = Tools.RIFLE,
		history = {},
		shownTool = -1,
		shownColour = -1,
		gapFilled = 0,
		godAllowed = godAllowed,
		god = false,
		godNotices = {},
		war = false,
		ready = false,
		regionRequests = {},
		regionTokens = Match.REGIONS_PER_SECOND,
	}
	self.players[pid] = p
	table.insert(self.order, pid)
	table.sort(self.order)

	self:send(
		pid,
		Protocol.message(Protocol.SV_WELCOME, function(w)
			Protocol.u8(w, pid)
			Protocol.u32(w, self.tick)
			Protocol.bool(w, godAllowed)
			Protocol.u32(w, self.config.fogColour)
			Protocol.str(w, self.config.mapName)
		end)
	)
	for _, id in self.order do
		local other = self.players[id]
		if id ~= pid then
			self:send(pid, joinedMessage(other))
			if other.life == "alive" then
				self:send(pid, spawnedMessage(other))
				self:send(pid, heldToolMessage(other))
			end
			if other.god then
				self:send(pid, godMessage(other))
			end
		end
	end
	self:broadcast(joinedMessage(p))
end

-- Change a player's shown name (for example when another player shares their display name).
function Match.rename(self: Match, pid: number, name: string)
	local p = self.players[pid]
	if p and p.name ~= name then
		p.name = name
		self:broadcast(joinedMessage(p))
	end
end

function Match.leave(self: Match, pid: number)
	if not self.players[pid] then
		return
	end
	self.players[pid] = nil
	table.remove(self.order, table.find(self.order, pid) :: number)
	self:broadcast(Protocol.message(Protocol.SV_LEFT, function(w)
		Protocol.u8(w, pid)
	end))
end

-- The top block of column (x, y) if it is open, dry ground (the sea is the world's bare floor).
function Match.dryGround(self: Match, x: number, y: number): number?
	local z, value = self.world:topBlock(x, y)
	return if z >= World.FLOOR_LAYERS and Block.isSolid(value) then z else nil
end

-- Feet position of a player standing on block (x, y, z).
local function standingOn(x: number, y: number, z: number): { number }
	return { (x + 0.5) * 0.5, (y + 0.5) * 0.5, (z + 1) * 0.5 + Movement.SKIN }
end

-- The dry ground nearest to column (x, y), searching outward.
function Match.dryStandingSpot(self: Match, x: number, y: number): { number }
	local world = self.world
	for r = 0, math.max(world.sizeX, world.sizeY) do
		for d = -r, r do
			for _, c in { { x + d, y - r }, { x + d, y + r }, { x - r, y + d }, { x + r, y + d } } do
				local z = self:dryGround(c[1], c[2])
				if z then
					return standingOn(c[1], c[2], z)
				end
			end
		end
	end
	return { x * 0.5, y * 0.5, world.sizeZ * 0.5 }
end

-- What is wrong with spawning on block (x, y, z), worst first; 0 is a good spot. `usual` is the
-- height of the area's ground (blocks).
function Match.spawnFaults(self: Match, team: number, x: number, y: number, z: number, usual: number): number
	local faults = 0
	local blocked, edge = false, false
	for dx = -1, 1 do
		for dy = -1, 1 do
			local top = self.world:topBlock(x + dx, y + dy)
			blocked = blocked or top > z
			edge = edge or top < z - 2
		end
	end
	if blocked then
		faults += 16 -- a wall where the player would stand
	end
	local at = standingOn(x, y, z)
	local crowded, enemyNear = false, false
	for _, p in self.players do
		if p.life == "alive" then
			local bx, by, bz = p.body.x - at[1], p.body.y - at[2], p.body.z - at[3]
			local d = math.sqrt(bx * bx + by * by + bz * bz)
			crowded = crowded or d < Match.SPAWN_SPACING
			enemyNear = enemyNear or (p.team ~= team and d < Match.SPAWN_ENEMY_DISTANCE)
		end
	end
	if crowded then
		faults += 8
	end
	if enemyNear then
		faults += 4
	end
	if math.abs(z - usual) > Match.SPAWN_LEVEL then
		faults += 2 -- a roof or a pit
	end
	if edge then
		faults += 1 -- a treetop or the rim of a hole
	end
	return faults
end

-- Where the next player of a team spawns: a random good spot in one of its spawn areas.
function Match.spawnPoint(self: Match, team: number): { number }
	local random: () -> number = self.config.random or function()
		return math.random()
	end
	local areas = MapPackage.spawnAreas(self.header, team)
	local area = areas[math.floor(random() * #areas) + 1]
	local min, max = area[1], area[2]
	local spots: { { number } } = {}
	local heights: { number } = {}
	for _ = 1, Match.SPAWN_TRIES do
		local x = math.floor((min[1] + (max[1] - min[1]) * random()) / 0.5)
		local y = math.floor((min[2] + (max[2] - min[2]) * random()) / 0.5)
		local z = self:dryGround(x, y)
		if z then
			table.insert(spots, { x, y, z })
			table.insert(heights, z)
		end
	end
	if #spots == 0 then
		return self:dryStandingSpot((min[1] + max[1]) // 1, (min[2] + max[2]) // 1)
	end
	table.sort(heights)
	local usual = heights[(#heights + 1) // 2]
	local best, fewest = spots[1], math.huge
	for _, s in spots do
		local faults = self:spawnFaults(team, s[1], s[2], s[3], usual)
		if faults < fewest then
			best, fewest = s, faults
		end
		if faults == 0 then
			break
		end
	end
	return standingOn(best[1], best[2], best[3])
end

function Match.spawn(self: Match, p: Player)
	local pos = self:spawnPoint(p.team)
	p.body = Movement.newBody(pos[1], pos[2], pos[3])
	p.queue = {}
	p.history = {}
	local colour = p.tools.colour
	p.tools = Tools.newState(p.nextWeapon, colour)
	p.tools.god = p.god
	p.life = "alive"
	p.health = Tools.MAX_HEALTH
	p.protectedUntil = self.tick + Tools.PROTECTION
	p.shownTool, p.shownColour = -1, -1
	self:broadcast(spawnedMessage(p))
end

-- Damage a player (respects spawn protection and god mode; kills at 0 health).
function Match.hurt(
	self: Match,
	victim: Player,
	amount: number,
	attacker: Player?,
	cause: number,
	weapon: number,
	from: { number }?
)
	if victim.life ~= "alive" or amount <= 0 then
		return
	end
	if self.tick < victim.protectedUntil then
		return
	end
	if victim.god then
		if attacker and attacker ~= victim then
			local last = attacker.godNotices[victim.id]
			if last == nil or self.tick - last >= Match.GOD_NOTICE_TICKS then
				attacker.godNotices[victim.id] = self.tick
				self:notify(attacker.id, `{victim.name} is in god mode`)
			end
		end
		return
	end
	amount = math.min(math.floor(amount), victim.health)
	victim.health -= amount
	self:send(
		victim.id,
		Protocol.message(Protocol.SV_DAMAGED, function(w)
			Protocol.u8(w, amount)
			Protocol.u8(w, victim.health)
			Protocol.bool(w, from ~= nil)
			if from then
				Protocol.f32(w, from[1])
				Protocol.f32(w, from[2])
				Protocol.f32(w, from[3])
			end
		end)
	)
	if victim.health <= 0 then
		self:kill(victim, attacker, cause, weapon)
	end
end

function Match.kill(self: Match, victim: Player, killer: Player?, cause: number, weapon: number)
	victim.life = "dead"
	victim.health = 0
	victim.respawnAt = self.tick + Tools.RESPAWN
	victim.queue = {}
	victim.body.hang = nil
	victim.body.climb = nil
	self:broadcast(Protocol.message(Protocol.SV_KILLED, function(w)
		Protocol.u8(w, if killer then killer.id else Protocol.NONE)
		Protocol.u8(w, victim.id)
		Protocol.u8(w, cause)
		Protocol.u8(w, weapon)
	end))
end

-- Messages from clients --------------------------------------------------------------------

-- Handle one message. Returns false if it was malformed (the caller counts those).
function Match.receive(self: Match, pid: number, buf: buffer): boolean
	local p = self.players[pid]
	if not p then
		return true
	end
	local ok = pcall(function()
		local r = Protocol.reader(buf)
		local kind = Protocol.ru8(r)
		if kind == Protocol.CL_INPUT then
			local firstSeq, viewTick, frames = Protocol.decodeInput(r)
			self:queueInputs(p, firstSeq, viewTick, frames)
		elseif kind == Protocol.CL_WORLD_READY then
			if p.life == "waiting" and not p.ready then
				p.ready = true
				if p.chosen then
					self:spawn(p)
				end
			end
		elseif kind == Protocol.CL_CHOOSE_TEAM then
			self:chooseTeam(p, math.clamp(Protocol.ru8(r), 0, 1))
		elseif kind == Protocol.CL_CHOOSE_WEAPON then
			p.nextWeapon = math.clamp(Protocol.ru8(r), 0, 2)
		elseif kind == Protocol.CL_SET_COLOUR then
			p.tools.colour = bit32.band(Protocol.ru32(r), 0xFFFFFF)
		elseif kind == Protocol.CL_PICK_COLOUR then
			self:pickColour(p)
		elseif kind == Protocol.CL_GOD_MODE then
			self:setGod(p, Protocol.rbool(r))
		elseif kind == Protocol.CL_WAR_MODE then
			self:setWar(p, Protocol.rbool(r))
		elseif kind == Protocol.CL_SAVE_SETTINGS then
			-- Handled by the Roblox server script (settings storage).
		elseif kind == Protocol.CL_REGION_REQUEST then
			local rx, ry = Protocol.ru16(r), Protocol.ru16(r)
			if rx >= self.regionsX or ry >= self.regionsY then
				error("region out of range", 0)
			end
			local key = rx + self.regionsX * ry
			if not table.find(p.regionRequests, key) then
				if #p.regionRequests >= Match.MAX_REGION_REQUESTS then
					error("too many region requests", 0)
				end
				table.insert(p.regionRequests, key)
			end
		else
			error("unknown message", 0)
		end
	end)
	return ok
end

function Match.queueInputs(self: Match, p: Player, firstSeq: number, viewTick: number, frames: { Protocol.Frame })
	if p.life == "waiting" or #frames == 0 then
		return
	end
	if p.nextSeq == nil then
		p.nextSeq = firstSeq
	end
	for i, frame in frames do
		local seq = firstSeq + i - 1
		local expected = p.nextSeq :: number
		if seq > expected then
			-- Frames before this one were lost: repeat the last input for them, or resync.
			if seq - expected <= Match.MAX_GAP_FILL then
				local last = if #p.queue > 0 then p.queue[#p.queue].frame else p.frame
				for s = expected, seq - 1 do
					table.insert(p.queue, { seq = s, frame = last, view = viewTick })
				end
				p.gapFilled += seq - expected
			end
			expected = seq
		end
		if seq == expected then
			table.insert(p.queue, { seq = seq, frame = frame, view = viewTick })
			p.nextSeq = seq + 1
		end
	end
	while #p.queue > Match.MAX_QUEUE do
		table.remove(p.queue, 1)
	end
end

function Match.chooseTeam(self: Match, p: Player, team: number)
	local first = not p.chosen
	if team == p.team and not first then
		return
	end
	if p.life == "alive" then
		self:kill(p, nil, Protocol.CAUSE_TEAM_CHANGE, 0)
	end
	p.team = team
	p.chosen = true
	self:broadcast(Protocol.message(Protocol.SV_TEAM, function(w)
		Protocol.u8(w, p.id)
		Protocol.u8(w, team)
	end))
	if first and p.ready then
		self:spawn(p)
	end
end

function Match.setGod(self: Match, p: Player, on: boolean)
	if not p.godAllowed then
		return
	end
	p.god = on
	p.tools.god = on
	if on then
		Tools.refill(p.tools)
		if p.life == "alive" then
			p.health = Tools.MAX_HEALTH
		end
	end
	self:broadcast(godMessage(p))
	-- War mode needs god mode: without it, a blast next to you would kill you.
	if not on and p.war then
		p.war = false
		self:send(p.id, warMessage(p))
	end
end

-- War mode, a testing aid for players allowed god mode: every bullet that hits something
-- explodes there like a grenade. Turning it on turns god mode on too.
function Match.setWar(self: Match, p: Player, on: boolean)
	if not p.godAllowed then
		return
	end
	if on and not p.god then
		self:setGod(p, true)
	end
	p.war = on
	self:send(p.id, warMessage(p))
end

-- Simulation -------------------------------------------------------------------------------

function Match.eye(self: Match, p: Player): { number }
	local x, y, z = Movement.eye(p.body, P)
	return { x, y, z }
end

function Match.view(self: Match, p: Player): { number }
	local dx, dy, dz = Ray.viewDirection(p.frame.move.yaw, p.frame.move.pitch)
	return { dx, dy, dz }
end

local function boxAt(x: number, y: number, z: number, crouched: boolean): ({ number }, { number })
	local h = if crouched then P.crouchedHeight else P.standingHeight
	return { x - P.halfWidth, y - P.halfWidth, z }, { x + P.halfWidth, y + P.halfWidth, z + h }
end

-- Where a player stood at `tick` (the newest record at or before it, else the oldest).
local function pastOf(p: Player, tick: number): Past
	for i = #p.history, 1, -1 do
		if p.history[i].tick <= tick then
			return p.history[i]
		end
	end
	return p.history[1]
		or { tick = tick, x = p.body.x, y = p.body.y, z = p.body.z, crouched = p.body.crouched, yaw = p.frame.move.yaw }
end

function Match.rewindTick(self: Match, viewTick: number): number
	return math.clamp(viewTick, math.max(self.tick - Match.MAX_REWIND, 0), self.tick)
end

-- Enemy boxes as they were at the (clamped) tick the shooter was seeing.
function Match.rewoundEnemies(self: Match, shooter: Player, viewTick: number): { Ray.Target<number> }
	local at = self:rewindTick(viewTick)
	local targets = {}
	for _, id in self.order do
		local p = self.players[id]
		if id ~= shooter.id and p.life == "alive" and p.team ~= shooter.team then
			local past = pastOf(p, at)
			local min, max = boxAt(past.x, past.y, past.z, past.crouched)
			table.insert(targets, { id = id, min = min, max = max })
		end
	end
	return targets
end

-- Add block damage. Returns whether the block broke.
function Match.damageBlock(self: Match, x: number, y: number, z: number, amount: number): boolean
	local world = self.world
	if z < World.FLOOR_LAYERS or not world:isSolid(x, y, z) then
		return false
	end
	local key = blockKey(world, x, y, z)
	local entry = self.blockDamage[key]
	if entry == nil or self.tick - entry.tick >= Tools.BLOCK_HEAL then
		entry = { damage = 0, tick = self.tick }
		self.blockDamage[key] = entry
	end
	entry.damage = math.min(entry.damage + amount, Tools.BLOCK_HEALTH)
	entry.tick = self.tick
	if entry.damage >= Tools.BLOCK_HEALTH then
		self.blockDamage[key] = nil
		return world:removeBlock(x, y, z) == nil
	end
	self:broadcast(Protocol.message(Protocol.SV_BLOCK_DAMAGE, function(w)
		Protocol.u16(w, x)
		Protocol.u16(w, y)
		Protocol.u16(w, z)
		Protocol.u8(w, entry.damage)
	end))
	return false
end

function Match.fire(self: Match, p: Player, seq: number, viewTick: number)
	p.protectedUntil = 0
	local spec = Tools.WEAPONS[p.tools.weapon]
	local eye, view = self:eye(p), self:view(p)
	local directions = {}
	-- War mode: where each pellet that hit something blows up.
	local blasts: { { number } } = {}
	for pellet = 0, spec.pellets - 1 do
		local dir = Tools.pelletDirection(view, spec, p.frame.move.aim, p.body.crouched, p.id, seq, pellet)
		table.insert(directions, dir)
		local hit = Ray.firstHit(self.world, eye, dir, Tools.BULLET_RANGE, self:rewoundEnemies(p, viewTick))
		if hit and hit.target then
			local victim = self.players[hit.target]
			local past = pastOf(victim, self:rewindTick(viewTick))
			local height = if past.crouched then P.crouchedHeight else P.standingHeight
			local zone = Ray.hitZone({ past.x, past.y, past.z }, height, past.yaw, eye, dir, hit.point :: { number })
			local cause = if zone == Ray.HEAD then Protocol.CAUSE_HEADSHOT else Protocol.CAUSE_WEAPON
			self:hurt(victim, spec.damage[zone], p, cause, p.tools.weapon, eye)
		elseif hit and hit.block and not p.war then
			local b = hit.block
			self:damageBlock(b.x, b.y, b.z, spec.blockDamage)
		end
		if hit and p.war then
			local d = math.max(0, hit.distance - Match.BLAST_BACKOFF)
			table.insert(blasts, { eye[1] + dir[1] * d, eye[2] + dir[2] * d, eye[3] + dir[3] * d })
		end
	end
	local shot = Protocol.message(Protocol.SV_SHOT, function(w)
		Protocol.u8(w, p.id)
		Protocol.f32(w, eye[1])
		Protocol.f32(w, eye[2])
		Protocol.f32(w, eye[3])
		Protocol.u8(w, #directions)
		for _, d in directions do
			Protocol.f32(w, d[1])
			Protocol.f32(w, d[2])
			Protocol.f32(w, d[3])
		end
	end)
	self:broadcast(shot, p.id)
	for _, at in blasts do
		self:blast(p, at)
	end
end

-- A blast like a grenade's at `at` (m), set off by `p`: same damage and crater.
function Match.blast(self: Match, p: Player, at: { number })
	local g = Grenade.new(self.nextGrenadeId, p.id, p.team, at, { 0, 0, 0 }, 0)
	self.nextGrenadeId = self.nextGrenadeId % 65535 + 1
	self:explode(g)
end

-- Spade, primary: damage the aimed 1 m cube (two hits break it) or hit a player.
function Match.spadeCube(self: Match, p: Player, viewTick: number)
	p.protectedUntil = 0
	local eye, view = self:eye(p), self:view(p)
	local hit = Ray.firstHit(self.world, eye, view, Tools.SPADE_REACH, self:rewoundEnemies(p, viewTick))
	if hit and hit.target then
		self:hurt(self.players[hit.target], Tools.SPADE_PLAYER_DAMAGE, p, Protocol.CAUSE_SPADE, 0, eye)
	elseif hit and hit.block then
		local b = hit.block
		local removed = 0
		for _, c in Building.alignedCube(b.x, b.y, b.z) do
			if self:damageBlock(c[1], c[2], c[3], Tools.SPADE_BLOCK_DAMAGE) then
				removed += 1
			end
		end
		Tools.refundBlocks(p.tools, removed)
	end
end

-- Spade, secondary: carve the aimed 0.5 m block in one hit; players block it.
function Match.spadeCarve(self: Match, p: Player, viewTick: number)
	p.protectedUntil = 0
	local eye, view = self:eye(p), self:view(p)
	local hit = Ray.firstHit(self.world, eye, view, Tools.SPADE_REACH, self:rewoundEnemies(p, viewTick))
	if hit and hit.block then
		local b = hit.block
		if self:damageBlock(b.x, b.y, b.z, Tools.BLOCK_HEALTH) then
			Tools.refundBlocks(p.tools, 1)
		end
	end
end

function Match.livingBoxes(self: Match): { { number } }
	local boxes = {}
	for _, id in self.order do
		local q = self.players[id]
		if q.life == "alive" then
			local min, max = boxAt(q.body.x, q.body.y, q.body.z, q.body.crouched)
			table.insert(boxes, { min[1], min[2], min[3], max[1], max[2], max[3] })
		end
	end
	return boxes
end

function Match.place(self: Match, p: Player, fine: boolean)
	local eye, view = self:eye(p), self:view(p)
	local hit = Ray.castBlocks(self.world, eye[1], eye[2], eye[3], view[1], view[2], view[3], Tools.BUILD_REACH)
	if not hit then
		return
	end
	local cells = Building.placementCells(self.world, hit, fine)
	if Building.refusal(self.world, cells, p.tools.blocks, self:livingBoxes()) then
		return
	end
	for _, c in cells do
		self.world:placeBlock(c[1], c[2], c[3], p.tools.colour)
	end
	if not p.god then
		p.tools.blocks -= #cells
	end
end

function Match.pickColour(self: Match, p: Player)
	if p.life ~= "alive" then
		return
	end
	local eye, view = self:eye(p), self:view(p)
	local hit = Ray.castBlocks(self.world, eye[1], eye[2], eye[3], view[1], view[2], view[3], Tools.BUILD_REACH)
	if hit then
		local v = self.world:get(hit.x, hit.y, hit.z)
		p.tools.colour = Block.colourAt(v, hit.x, hit.y, hit.z, self.world.sizeZ)
	end
end

function Match.throwGrenade(self: Match, p: Player, action: Tools.Action)
	p.protectedUntil = 0
	local eye = self:eye(p)
	local pos, vel
	if action.dropped then
		pos = { p.body.x, p.body.y, p.body.z + 0.3 }
		vel = { 0, 0, 0 }
	else
		pos = eye
		vel = if action.fuse == 0
			then { 0, 0, 0 }
			else Grenade.throwVelocity(self:view(p), { p.body.vx, p.body.vy, p.body.vz }, Tools.GRENADE_SPEED)
	end
	local g = Grenade.new(self.nextGrenadeId, p.id, p.team, pos, vel, action.fuse or 0)
	self.nextGrenadeId = self.nextGrenadeId % 65535 + 1
	if g.fuse <= 0 then
		self:explode(g)
		return
	end
	table.insert(self.grenades, g)
	self:broadcast(Protocol.message(Protocol.SV_GRENADE, function(w)
		Protocol.u16(w, g.id)
		Protocol.u8(w, g.owner)
		Protocol.u8(w, g.team)
		Protocol.f64(w, g.x)
		Protocol.f64(w, g.y)
		Protocol.f64(w, g.z)
		Protocol.f64(w, g.vx)
		Protocol.f64(w, g.vy)
		Protocol.f64(w, g.vz)
		Protocol.u16(w, g.fuse)
	end))
end

function Match.explode(self: Match, g: Grenade.Grenade)
	self:broadcast(Protocol.message(Protocol.SV_EXPLOSION, function(w)
		Protocol.u16(w, g.id)
		Protocol.f64(w, g.x)
		Protocol.f64(w, g.y)
		Protocol.f64(w, g.z)
	end))
	local thrower = self.players[g.owner]
	for _, id in table.clone(self.order) do
		local victim = self.players[id]
		if victim and victim.life == "alive" and (victim.team ~= g.team or id == g.owner) then
			local damage = Grenade.damageAt(self.world, g, self:eye(victim))
			if damage > 0 then
				self:hurt(victim, damage, thrower, Protocol.CAUSE_GRENADE, 0, { g.x, g.y, g.z })
			end
		end
	end
	for _, c in Building.craterBlocks(g.x, g.y, g.z, g.id) do
		if c[3] >= World.FLOOR_LAYERS and self.world:isSolid(c[1], c[2], c[3]) then
			self.world:removeBlock(c[1], c[2], c[3])
			self.blockDamage[blockKey(self.world, c[1], c[2], c[3])] = nil
		end
	end
end

function Match.act(self: Match, p: Player, seq: number, viewTick: number, action: Tools.Action)
	if action.kind == "fire" then
		self:fire(p, seq, viewTick)
	elseif action.kind == "spadeCube" then
		self:spadeCube(p, viewTick)
	elseif action.kind == "spadeCarve" then
		self:spadeCarve(p, viewTick)
	elseif action.kind == "place" then
		self:place(p, action.fine == true)
	elseif action.kind == "grenade" then
		self:throwGrenade(p, action)
	end
end

function Match.simulate(self: Match)
	for _, id in table.clone(self.order) do
		local p = self.players[id]
		if not p or p.life == "waiting" then
			continue
		end
		p.tokens = math.min(p.tokens + 1, Match.INPUT_BURST)
		local done = 0
		while done < Match.MAX_INPUTS_PER_TICK and p.tokens >= 1 and #p.queue > 0 do
			local q = table.remove(p.queue, 1) :: Queued
			p.tokens -= 1
			p.ack = q.seq
			done += 1
			if p.life ~= "alive" then
				continue
			end
			p.frame = q.frame
			local events, action = PlayerSim.step(self.world, p.body, p.tools, q.frame, q.seq)
			local landing = events.landing
			if landing and landing.fallDamage >= 1 then
				self:hurt(p, math.min(math.floor(landing.fallDamage), 255), nil, Protocol.CAUSE_FALL, 0, nil)
			end
			if action and p.life == "alive" then
				self:act(p, q.seq, q.view, action)
			end
		end
	end
end

function Match.stepGrenades(self: Match)
	local live = {}
	for _, g in self.grenades do
		g.fuse -= 1
		if g.fuse <= 0 then
			self:explode(g)
		else
			Grenade.step(self.world, g, TICK)
			table.insert(live, g)
		end
	end
	self.grenades = live
end

function Match.recordHistory(self: Match)
	for _, id in self.order do
		local p = self.players[id]
		if p.life == "alive" then
			if #p.history == Match.HISTORY_TICKS then
				table.remove(p.history, 1)
			end
			table.insert(p.history, {
				tick = self.tick,
				x = p.body.x,
				y = p.body.y,
				z = p.body.z,
				crouched = p.body.crouched,
				yaw = p.frame.move.yaw,
			})
		end
	end
end

function Match.snapshot(self: Match, p: Player): Protocol.Snapshot
	local m, t, b = p.frame.move, p.frame.tools, p.body
	local moving = math.abs(b.vx) + math.abs(b.vy) > 0.5
	local flags = (if b.crouched then Protocol.P_CROUCHED else 0)
		+ (if b.grounded then Protocol.P_GROUNDED else 0)
		+ (if m.sprint and moving and not b.crouched then Protocol.P_SPRINT else 0)
		+ (if m.aim then Protocol.P_AIM else 0)
		+ (if b.hang then Protocol.P_HANG else 0)
		+ (if b.climb then Protocol.P_CLIMB else 0)
		+ (if t.primary then Protocol.P_PRIMARY else 0)
		+ (if t.secondary then Protocol.P_SECONDARY else 0)
		+ (if p.god then Protocol.P_GOD else 0)
	return {
		id = p.id,
		x = b.x,
		y = b.y,
		z = b.z,
		yaw = m.yaw,
		pitch = m.pitch,
		vx = b.vx,
		vy = b.vy,
		vz = b.vz,
		flags = flags,
		tool = p.tools.tool,
	}
end

function Match.sendStates(self: Match)
	-- Tool and colour changes are announced reliably.
	for _, id in self.order do
		local p = self.players[id]
		if p.life == "alive" and (p.tools.tool ~= p.shownTool or p.tools.colour ~= p.shownColour) then
			p.shownTool, p.shownColour = p.tools.tool, p.tools.colour
			self:broadcast(heldToolMessage(p))
		end
	end
	if self.tick % Match.STATE_EVERY ~= 0 then
		return
	end
	local living = {}
	for _, id in self.order do
		local p = self.players[id]
		if p.life == "alive" then
			table.insert(living, p)
		end
	end
	for _, id in self.order do
		local me = self.players[id]
		if me.life == "waiting" then
			continue
		end
		if me.ack then
			self.out.state(
				id,
				Protocol.encodeState({
					ack = me.ack,
					tick = self.tick,
					health = me.health,
					body = me.body,
					tools = me.tools,
				})
			)
		end
		-- Fog of war: enemies further than 136 m are not sent; teammates always are.
		local list = {}
		for _, other in living do
			if other ~= me then
				local dx, dy, dz = other.body.x - me.body.x, other.body.y - me.body.y, other.body.z - me.body.z
				local far = dx * dx + dy * dy + dz * dz > Match.FOG_OF_WAR * Match.FOG_OF_WAR
				if other.team == me.team or not far then
					table.insert(list, self:snapshot(other))
				end
			end
		end
		for _, buf in Protocol.encodePlayers(self.tick, list, self.posScale) do
			self.out.state(id, buf)
		end
	end
end

function Match.flushBlocks(self: Match)
	if #self.pendingBlocks == 0 then
		return
	end
	local pending = self.pendingBlocks
	self.pendingBlocks = {}
	for _, buf in Protocol.encodeBlocks(Protocol.SV_BLOCKS, self.tick, pending) do
		self:broadcast(buf)
	end
end

-- Remove the groups of blocks that lost their support this tick and announce each one as a
-- single SV_COLLAPSE. Falling blocks give no stock back.
function Match.runCollapse(self: Match)
	local groups = self.collapse:run()
	if #groups == 0 then
		return
	end
	local world = self.world
	for _, group in groups do
		local entries: { Protocol.CollapseEntry } = {}
		self.collapsing = true
		for _, n in group do
			if n.size == 2 then
				local before = world:cellValue(n.x // 2, n.y // 2, n.z // 2)
				local after = table.create(8, 0)
				for i = 0, 7 do
					local x, y, z = n.x + i % 2, n.y + (i // 2) % 2, n.z + i // 4
					local _, new = world:removeBlock(x, y, z)
					after[i + 1] = new
					self.blockDamage[blockKey(world, x, y, z)] = nil
				end
				local same = true
				for i = 2, 8 do
					same = same and after[i] == after[1]
				end
				if same then
					table.insert(entries, { n.x, n.y, n.z, 2, before, after[1] })
				else
					-- The water rule made the cell partly water: send its blocks one by one.
					for i = 0, 7 do
						table.insert(entries, { n.x + i % 2, n.y + (i // 2) % 2, n.z + i // 4, 1, before, after[i + 1] })
					end
				end
			else
				local before = world:get(n.x, n.y, n.z)
				local _, new = world:removeBlock(n.x, n.y, n.z)
				self.blockDamage[blockKey(world, n.x, n.y, n.z)] = nil
				table.insert(entries, { n.x, n.y, n.z, 1, before, new })
			end
		end
		self.collapsing = false
		self.nextCollapseId = (self.nextCollapseId + 1) % 65536
		for _, buf in Protocol.encodeCollapse(self.tick, self.nextCollapseId, entries) do
			self:broadcast(buf)
		end
	end
end

-- The compressed snapshot of a region as it is now, re-encoded only after it changed.
function Match.regionSnapshot(self: Match, key: number): buffer
	local version = self.regionVersions[key] or 0
	local cached = self.regionCache[key]
	if cached and cached.version == version then
		return cached.data
	end
	local payload = MapPackage.encodeRegion(self.world, key % self.regionsX, key // self.regionsX)
	local data = self.config.compress(payload)
	self.regionCache[key] = { version = version, data = data }
	return data
end

-- Send requested regions, within each player's rate. Runs after this tick's block changes went
-- out, so a snapshot holds every change up to and including this tick.
function Match.serveRegions(self: Match)
	local refill = Match.REGIONS_PER_SECOND / 60
	for _, id in self.order do
		local p = self.players[id]
		p.regionTokens = math.min(p.regionTokens + refill, Match.REGIONS_PER_SECOND)
		while #p.regionRequests > 0 and p.regionTokens >= 1 do
			local key = table.remove(p.regionRequests, 1) :: number
			p.regionTokens -= 1
			self:send(
				id,
				Protocol.encodeRegion(key % self.regionsX, key // self.regionsX, self.tick, self:regionSnapshot(key))
			)
		end
	end
end

function Match.respawnDue(self: Match)
	for _, id in table.clone(self.order) do
		local p = self.players[id]
		if p and p.life == "dead" and self.tick >= p.respawnAt then
			self:spawn(p)
		end
	end
end

-- Advance the match by one 1/60 s tick.
function Match.step(self: Match)
	self.tick += 1
	self:respawnDue()
	self:simulate()
	self:stepGrenades()
	self:recordHistory()
	self:flushBlocks()
	self:runCollapse()
	self:serveRegions()
	self:sendStates()
	if self.tick % 60 == 0 then
		for key, entry in self.blockDamage do
			if self.tick - entry.tick >= Tools.BLOCK_HEAL then
				self.blockDamage[key] = nil
			end
		end
	end
end

-- Change the fog colour for everyone.
function Match.setFog(self: Match, rgb: number)
	self.config.fogColour = rgb
	self:broadcast(Protocol.message(Protocol.SV_FOG, function(w)
		Protocol.u32(w, rgb)
	end))
end

return Match
