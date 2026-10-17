--!strict
-- Tools and guns (see `tools/*`, `combat/weapons`, `combat/grenades`): AoS 0.75 values,
-- timings in ticks, and the per-tick state machine that client (prediction) and server
-- (authority) run on the same inputs. Time is the input sequence number, so both agree.

local Block = require("./Block")

local Tools = {}

-- Tools, in key order (1–4).
Tools.SPADE = 0
Tools.BLOCK = 1
Tools.GUN = 2
Tools.GRENADE = 3
Tools.COUNT = 4

Tools.RIFLE = 0
Tools.SMG = 1
Tools.SHOTGUN = 2

export type WeaponSpec = {
	name: string,
	interval: number,
	magazine: number,
	reserve: number,
	-- Whole-magazine reload time, or time per shell when `shellByShell`.
	reload: number,
	shellByShell: boolean,
	pellets: number,
	spread: number,
	-- Head, torso, arms, legs.
	damage: { number },
	blockDamage: number,
	recoilPitch: number,
	recoilYaw: number,
	-- Crouching halves the spread.
	crouchSteadies: boolean,
	-- First-person kick (m), from BetterSpades.
	kick: number,
}

Tools.WEAPONS = table.freeze({
	[Tools.RIFLE] = table.freeze({
		name = "Rifle",
		interval = 30,
		magazine = 10,
		reserve = 50,
		reload = 150,
		shellByShell = false,
		pellets = 1,
		spread = 0.006,
		damage = { 100, 49, 33, 33 },
		blockDamage = 50,
		recoilPitch = 0.05,
		recoilYaw = 0.0001,
		crouchSteadies = true,
		kick = 0.3,
	}),
	[Tools.SMG] = table.freeze({
		name = "SMG",
		interval = 6,
		magazine = 30,
		reserve = 120,
		reload = 150,
		shellByShell = false,
		pellets = 1,
		spread = 0.012,
		damage = { 75, 29, 18, 18 },
		blockDamage = 34,
		recoilPitch = 0.0125,
		recoilYaw = 0.00005,
		crouchSteadies = true,
		kick = 0.125,
	}),
	[Tools.SHOTGUN] = table.freeze({
		name = "Shotgun",
		interval = 60,
		magazine = 6,
		reserve = 48,
		reload = 30,
		shellByShell = true,
		pellets = 8,
		spread = 0.024,
		damage = { 37, 27, 16, 16 },
		blockDamage = 20,
		recoilPitch = 0.1,
		recoilYaw = 0.0002,
		crouchSteadies = false,
		kick = 0.75,
	}),
}) :: { [number]: WeaponSpec }

-- Timings (ticks) and other tool constants.
Tools.SWITCH = 30
Tools.SPADE_SWING = 12
Tools.PLACE = 30
Tools.RESPAWN = 300
Tools.PROTECTION = 120
Tools.BLOCK_HEAL = 600
-- Block stock in 0.5 m units: 64 blocks of 1 m.
Tools.BLOCK_STOCK = 512
Tools.UNITS_PER_BLOCK = 8
Tools.GRENADES = 3
Tools.GRENADE_FUSE = 180
Tools.GRENADE_RATE = 30
Tools.GRENADE_SPEED = 32
Tools.SPADE_BLOCK_DAMAGE = 50
Tools.SPADE_PLAYER_DAMAGE = 100
Tools.BLOCK_HEALTH = 100
Tools.SPADE_REACH = 4.0
Tools.BUILD_REACH = 5.0
Tools.BULLET_RANGE = 128.0
Tools.MAX_HEALTH = 100

export type Input = {
	tool: number,
	primary: boolean,
	secondary: boolean,
	reload: boolean,
	-- Fine placement modifier (Shift or Alt) is held.
	fine: boolean,
	crouch: boolean,
}

-- What a tick of tool use produced; the server resolves its effect.
export type Action = {
	kind: "fire" | "spadeCube" | "spadeCarve" | "place" | "grenade",
	fine: boolean?,
	-- Grenades: ticks of fuse left when released, and whether it was dropped (tool switch)
	-- or went off in the hand.
	fuse: number?,
	dropped: boolean?,
}

type Reload = { shell: boolean, at: number }

export type State = {
	tool: number,
	weapon: number,
	magazine: number,
	reserve: number,
	blocks: number,
	grenades: number,
	colour: number,
	god: boolean,
	readyAt: number,
	nextShot: number,
	nextSwing: number,
	nextPlace: number,
	nextGrenade: number,
	pinAt: number?,
	reload: Reload?,
	lastTick: number?,
}

function Tools.input(): Input
	return { tool = Tools.GUN, primary = false, secondary = false, reload = false, fine = false, crouch = false }
end

function Tools.newState(weapon: number, colour: number): State
	local spec = Tools.WEAPONS[weapon]
	return {
		tool = Tools.GUN,
		weapon = weapon,
		magazine = spec.magazine,
		reserve = spec.reserve,
		blocks = Tools.BLOCK_STOCK,
		grenades = Tools.GRENADES,
		colour = colour,
		god = false,
		readyAt = 0,
		nextShot = 0,
		nextSwing = 0,
		nextPlace = 0,
		nextGrenade = 0,
		pinAt = nil,
		reload = nil,
		lastTick = nil,
	}
end

function Tools.copy(s: State): State
	local c = table.clone(s)
	if s.reload then
		c.reload = table.clone(s.reload)
	end
	return c
end

function Tools.spec(s: State): WeaponSpec
	return Tools.WEAPONS[s.weapon]
end

-- Refill ammo, blocks and grenades (respawn, god mode).
function Tools.refill(s: State)
	local spec = Tools.WEAPONS[s.weapon]
	s.magazine = spec.magazine
	s.reserve = spec.reserve
	s.blocks = Tools.BLOCK_STOCK
	s.grenades = Tools.GRENADES
end

-- Add block units (from digging), up to the stock limit.
function Tools.refundBlocks(s: State, units: number)
	s.blocks = math.min(s.blocks + units, Tools.BLOCK_STOCK)
end

-- Whole 1 m blocks and leftover half-meter units, as the HUD shows them.
function Tools.blockCount(units: number): (number, number)
	return units // Tools.UNITS_PER_BLOCK, units % Tools.UNITS_PER_BLOCK
end

function Tools.switching(s: State, now: number): boolean
	return now < s.readyAt
end

-- Advance to tick `now` with this input. Returns what the player did, if anything.
function Tools.tick(s: State, now: number, input: Input): Action?
	if s.lastTick == nil then
		s.readyAt = now
	end
	s.lastTick = now
	local spec = Tools.WEAPONS[s.weapon]
	local action: Action? = nil

	if input.tool ~= s.tool then
		-- A pulled pin goes with the grenade: it drops at the player's feet.
		if s.pinAt then
			action = { kind = "grenade", fuse = Tools.GRENADE_FUSE - (now - s.pinAt), dropped = true }
			s.pinAt = nil
			s.grenades -= 1
		end
		s.tool = input.tool
		s.readyAt = now + Tools.SWITCH
		s.reload = nil
	end

	-- Reload progress.
	local reload = s.reload
	if reload and now >= reload.at then
		if reload.shell then
			s.magazine += 1
			s.reserve -= 1
			s.reload = if s.magazine < spec.magazine and s.reserve > 0
				then { shell = true, at = now + spec.reload }
				else nil
		else
			local moved = math.min(spec.magazine - s.magazine, s.reserve)
			s.magazine += moved
			s.reserve -= moved
			s.reload = nil
		end
	end

	local ready = now >= s.readyAt
	if action then
		-- Dropped grenade this tick; nothing else happens.
	elseif s.tool == Tools.GUN then
		local wantsReload = input.reload or (input.primary and s.magazine == 0 and s.reload == nil)
		if
			wantsReload
			and s.reload == nil
			and s.magazine < spec.magazine
			and s.reserve > 0
			and not (input.primary and s.magazine > 0)
		then
			s.reload = { shell = spec.shellByShell, at = now + spec.reload }
		end
		local interruptible = s.reload ~= nil and (s.reload :: Reload).shell
		if
			input.primary
			and ready
			and now >= s.nextShot
			and s.magazine > 0
			and (s.reload == nil or interruptible)
		then
			s.reload = nil
			s.magazine -= 1
			s.nextShot = now + spec.interval
			action = { kind = "fire" }
		end
	elseif s.tool == Tools.SPADE then
		if ready and now >= s.nextSwing then
			if input.primary then
				s.nextSwing = now + Tools.SPADE_SWING
				action = { kind = "spadeCube" }
			elseif input.secondary then
				s.nextSwing = now + Tools.SPADE_SWING
				action = { kind = "spadeCarve" }
			end
		end
	elseif s.tool == Tools.BLOCK then
		if input.primary and ready and now >= s.nextPlace then
			s.nextPlace = now + Tools.PLACE
			action = { kind = "place", fine = input.fine }
		end
	elseif s.tool == Tools.GRENADE then
		local pinAt = s.pinAt
		if pinAt then
			local held = now - pinAt
			if held >= Tools.GRENADE_FUSE then
				action = { kind = "grenade", fuse = 0 }
			elseif not input.primary then
				action = { kind = "grenade", fuse = Tools.GRENADE_FUSE - held }
			end
			if action then
				s.pinAt = nil
				s.grenades -= 1
				s.nextGrenade = now + Tools.GRENADE_RATE
				s.readyAt = math.max(s.readyAt, now + Tools.GRENADE_RATE)
			end
		elseif input.primary and ready and now >= s.nextGrenade and s.grenades > 0 then
			s.pinAt = now
		end
	end

	if s.god then
		local full = Tools.WEAPONS[s.weapon]
		s.magazine = full.magazine
		s.reserve = full.reserve
		s.blocks = Tools.BLOCK_STOCK
		s.grenades = Tools.GRENADES
	end
	return action
end

-- Deterministic pseudo-random value in −1..1 for (player, sequence, pellet, axis).
local function noise(player: number, seq: number, pellet: number, axis: number): number
	local imul = Block.imul
	local h = bit32.bxor(imul(player, 0x9E3779B1), imul(seq % 0x100000000, 0x85EBCA77))
	h = bit32.bxor(h, imul(bit32.bor(bit32.lshift(pellet, 8), axis), 0xC2B2AE3D))
	h = bit32.bxor(h, bit32.rshift(h, 15))
	h = imul(h, 0x2C1B3C6D)
	h = bit32.bxor(h, bit32.rshift(h, 12))
	h = imul(h, 0x297A2D39)
	h = bit32.bxor(h, bit32.rshift(h, 15))
	return bit32.rshift(h, 8) / 8388608 - 1
end

-- Direction of one pellet: the view direction plus spread, normalised. The same inputs
-- always give the same direction, on client and server alike.
function Tools.pelletDirection(
	view: { number },
	spec: WeaponSpec,
	aiming: boolean,
	crouched: boolean,
	player: number,
	seq: number,
	pellet: number
): { number }
	local spread = spec.spread
	if aiming then
		spread *= 0.5
	end
	if crouched and spec.crouchSteadies then
		spread *= 0.5
	end
	local d = {
		view[1] + noise(player, seq, pellet, 0) * spread,
		view[2] + noise(player, seq, pellet, 1) * spread,
		view[3] + noise(player, seq, pellet, 2) * spread,
	}
	local len = math.sqrt(d[1] * d[1] + d[2] * d[2] + d[3] * d[3])
	return { d[1] / len, d[2] / len, d[3] / len }
end

return Tools
