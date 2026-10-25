--!strict
-- Binary messages between client and server (see `net/protocol`). Every message is a buffer
-- starting with a type byte. Encoding and decoding are shared so both sides agree exactly.

local Movement = require("./Movement")
local Tools = require("./Tools")

local Protocol = {}

-- Unreliable messages must stay under this size (Roblox drops larger ones).
Protocol.MAX_UNRELIABLE = 900
-- Input frames repeated in each input message.
Protocol.MAX_FRAMES = 8

-- Client → server.
Protocol.CL_INPUT = 1
Protocol.CL_CHOOSE_TEAM = 10
Protocol.CL_CHOOSE_WEAPON = 11
Protocol.CL_SET_COLOUR = 12
Protocol.CL_PICK_COLOUR = 13
Protocol.CL_WORLD_READY = 14
Protocol.CL_GOD_MODE = 15
Protocol.CL_SAVE_SETTINGS = 16
Protocol.CL_REGION_REQUEST = 17
Protocol.CL_WAR_MODE = 18

-- Server → client.
Protocol.SV_STATE = 1
Protocol.SV_PLAYERS = 2
Protocol.SV_WELCOME = 20
Protocol.SV_JOINED = 21
Protocol.SV_LEFT = 22
Protocol.SV_SPAWNED = 23
Protocol.SV_BLOCKS = 24
Protocol.SV_KILLED = 25
Protocol.SV_DAMAGED = 26
Protocol.SV_SHOT = 27
Protocol.SV_BLOCK_DAMAGE = 28
Protocol.SV_HELD_TOOL = 29
Protocol.SV_TEAM = 30
Protocol.SV_GRENADE = 31
Protocol.SV_EXPLOSION = 32
Protocol.SV_GOD = 33
Protocol.SV_MESSAGE = 34
Protocol.SV_FOG = 35
Protocol.SV_SETTINGS = 36
-- 37 was the join-time change log; regions now come from the server with edits included.
Protocol.SV_REGION = 38
Protocol.SV_COLLAPSE = 39
Protocol.SV_WAR = 40

-- Kill causes.
Protocol.CAUSE_WEAPON = 0
Protocol.CAUSE_HEADSHOT = 1
Protocol.CAUSE_SPADE = 2
Protocol.CAUSE_GRENADE = 3
Protocol.CAUSE_FALL = 4
Protocol.CAUSE_TEAM_CHANGE = 5

Protocol.NONE = 255

-- Writer -------------------------------------------------------------------------------

export type Writer = { buf: buffer, pos: number }

function Protocol.writer(capacity: number?): Writer
	return { buf = buffer.create(capacity or 64), pos = 0 }
end

local function reserve(w: Writer, n: number)
	local need = w.pos + n
	local size = buffer.len(w.buf)
	if need > size then
		local grown = buffer.create(math.max(need, size * 2))
		buffer.copy(grown, 0, w.buf, 0, w.pos)
		w.buf = grown
	end
end

function Protocol.u8(w: Writer, v: number)
	reserve(w, 1)
	buffer.writeu8(w.buf, w.pos, v)
	w.pos += 1
end

function Protocol.i8(w: Writer, v: number)
	reserve(w, 1)
	buffer.writei8(w.buf, w.pos, v)
	w.pos += 1
end

function Protocol.u16(w: Writer, v: number)
	reserve(w, 2)
	buffer.writeu16(w.buf, w.pos, v)
	w.pos += 2
end

function Protocol.i16(w: Writer, v: number)
	reserve(w, 2)
	buffer.writei16(w.buf, w.pos, v)
	w.pos += 2
end

function Protocol.u32(w: Writer, v: number)
	reserve(w, 4)
	buffer.writeu32(w.buf, w.pos, v)
	w.pos += 4
end

function Protocol.f32(w: Writer, v: number)
	reserve(w, 4)
	buffer.writef32(w.buf, w.pos, v)
	w.pos += 4
end

function Protocol.f64(w: Writer, v: number)
	reserve(w, 8)
	buffer.writef64(w.buf, w.pos, v)
	w.pos += 8
end

function Protocol.str(w: Writer, s: string)
	local n = math.min(#s, 65535)
	Protocol.u16(w, n)
	reserve(w, n)
	buffer.writestring(w.buf, w.pos, s, n)
	w.pos += n
end

function Protocol.bool(w: Writer, v: boolean)
	Protocol.u8(w, if v then 1 else 0)
end

-- A byte string with a u32 length.
function Protocol.bytes(w: Writer, b: buffer)
	local n = buffer.len(b)
	Protocol.u32(w, n)
	reserve(w, n)
	buffer.copy(w.buf, w.pos, b, 0, n)
	w.pos += n
end

-- The written bytes as a buffer of exactly that length.
function Protocol.finish(w: Writer): buffer
	local out = buffer.create(w.pos)
	buffer.copy(out, 0, w.buf, 0, w.pos)
	return out
end

-- Reader (errors on malformed input; callers pcall) --------------------------------------

export type Reader = { buf: buffer, pos: number }

function Protocol.reader(buf: buffer): Reader
	return { buf = buf, pos = 0 }
end

local function need(r: Reader, n: number)
	if r.pos + n > buffer.len(r.buf) then
		error("message too short", 0)
	end
end

function Protocol.ru8(r: Reader): number
	need(r, 1)
	local v = buffer.readu8(r.buf, r.pos)
	r.pos += 1
	return v
end

function Protocol.ri8(r: Reader): number
	need(r, 1)
	local v = buffer.readi8(r.buf, r.pos)
	r.pos += 1
	return v
end

function Protocol.ru16(r: Reader): number
	need(r, 2)
	local v = buffer.readu16(r.buf, r.pos)
	r.pos += 2
	return v
end

function Protocol.ri16(r: Reader): number
	need(r, 2)
	local v = buffer.readi16(r.buf, r.pos)
	r.pos += 2
	return v
end

function Protocol.ru32(r: Reader): number
	need(r, 4)
	local v = buffer.readu32(r.buf, r.pos)
	r.pos += 4
	return v
end

function Protocol.rf32(r: Reader): number
	need(r, 4)
	local v = buffer.readf32(r.buf, r.pos)
	r.pos += 4
	if v ~= v or v == math.huge or v == -math.huge then
		error("bad number", 0)
	end
	return v
end

function Protocol.rf64(r: Reader): number
	need(r, 8)
	local v = buffer.readf64(r.buf, r.pos)
	r.pos += 8
	if v ~= v or v == math.huge or v == -math.huge then
		error("bad number", 0)
	end
	return v
end

function Protocol.rstr(r: Reader): string
	local n = Protocol.ru16(r)
	need(r, n)
	local s = buffer.readstring(r.buf, r.pos, n)
	r.pos += n
	return s
end

function Protocol.rbytes(r: Reader): buffer
	local n = Protocol.ru32(r)
	need(r, n)
	local out = buffer.create(n)
	buffer.copy(out, 0, r.buf, r.pos, n)
	r.pos += n
	return out
end

function Protocol.rbool(r: Reader): boolean
	return Protocol.ru8(r) ~= 0
end

-- The value a number has after a round trip through f32 (inputs are simulated with exactly
-- the values the server will see).
local scratch = buffer.create(4)
function Protocol.quantise(v: number): number
	buffer.writef32(scratch, 0, v)
	return buffer.readf32(scratch, 0)
end

-- Input frames -------------------------------------------------------------------------

export type Frame = { move: Movement.Input, tools: Tools.Input }

local KEY_BITS = {
	"forward",
	"back",
	"left",
	"right",
	"jump",
	"crouch",
	"sprint",
	"sneak",
	"aim",
	"primary",
	"secondary",
	"reload",
	"fine",
	"grab",
}

local function frameKeys(f: Frame): number
	local m, t = f.move :: any, f.tools :: any
	local keys = 0
	for i, name in KEY_BITS do
		local v = if m[name] ~= nil then m[name] else t[name]
		if v then
			keys += bit32.lshift(1, i - 1)
		end
	end
	return keys
end

function Protocol.newFrame(): Frame
	return { move = Movement.input(), tools = Tools.input() }
end

local function writeFrame(w: Writer, f: Frame)
	Protocol.u16(w, frameKeys(f))
	Protocol.u8(w, f.tools.tool)
	Protocol.f32(w, f.move.yaw)
	Protocol.f32(w, f.move.pitch)
end

local function readFrame(r: Reader): Frame
	local keys = Protocol.ru16(r)
	local f = Protocol.newFrame()
	local m, t = f.move :: any, f.tools :: any
	for i, name in KEY_BITS do
		local on = bit32.band(keys, bit32.lshift(1, i - 1)) ~= 0
		if m[name] ~= nil then
			m[name] = on
		else
			t[name] = on
		end
	end
	f.tools.crouch = f.move.crouch
	local tool = Protocol.ru8(r)
	if tool >= Tools.COUNT then
		error("bad tool", 0)
	end
	f.tools.tool = tool
	f.move.yaw = Protocol.rf32(r)
	f.move.pitch = math.clamp(Protocol.rf32(r), -math.pi / 2, math.pi / 2)
	return f
end

-- An input message: frames `firstSeq ..` with the tick of other players the client showed.
function Protocol.encodeInput(firstSeq: number, viewTick: number, frames: { Frame }): buffer
	local w = Protocol.writer(10 + #frames * 11)
	Protocol.u8(w, Protocol.CL_INPUT)
	Protocol.u32(w, firstSeq)
	Protocol.u32(w, viewTick)
	Protocol.u8(w, #frames)
	for _, f in frames do
		writeFrame(w, f)
	end
	return Protocol.finish(w)
end

function Protocol.decodeInput(r: Reader): (number, number, { Frame })
	local firstSeq = Protocol.ru32(r)
	local viewTick = Protocol.ru32(r)
	local count = Protocol.ru8(r)
	if count > Protocol.MAX_FRAMES then
		error("too many frames", 0)
	end
	local frames = table.create(count)
	for i = 1, count do
		frames[i] = readFrame(r)
	end
	return firstSeq, viewTick, frames
end

-- Own state ----------------------------------------------------------------------------

local NO_TICK = 0xFFFFFFFF

export type OwnState = {
	ack: number,
	tick: number,
	health: number,
	body: Movement.Body,
	tools: Tools.State,
}

local function writeBody(w: Writer, b: Movement.Body)
	Protocol.f64(w, b.x)
	Protocol.f64(w, b.y)
	Protocol.f64(w, b.z)
	Protocol.f64(w, b.vx)
	Protocol.f64(w, b.vy)
	Protocol.f64(w, b.vz)
	Protocol.f64(w, b.easeOffset)
	Protocol.f64(w, b.easeTime)
	local flags = (if b.crouched then 1 else 0)
		+ (if b.grounded then 2 else 0)
		+ (if b.prevGrab then 4 else 0)
		+ (if b.hang then 8 else 0)
		+ (if b.climb then 16 else 0)
	Protocol.u8(w, flags)
	Protocol.u8(w, b.regrab)
	local hang = b.hang
	if hang then
		Protocol.u8(w, hang.axis)
		Protocol.i8(w, hang.sign)
		Protocol.i16(w, hang.layer)
		Protocol.i16(w, hang.lat)
		Protocol.i16(w, hang.topBlock)
		Protocol.f64(w, hang.top)
	end
	local climb = b.climb
	if climb then
		Protocol.f64(w, climb.fromX)
		Protocol.f64(w, climb.fromY)
		Protocol.f64(w, climb.fromZ)
		Protocol.f64(w, climb.toX)
		Protocol.f64(w, climb.toY)
		Protocol.f64(w, climb.toZ)
		Protocol.u8(w, climb.t)
		Protocol.bool(w, climb.crouchEnd)
	end
end

local function readBody(r: Reader): Movement.Body
	local b = Movement.newBody(Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r))
	b.vx, b.vy, b.vz = Protocol.rf64(r), Protocol.rf64(r), Protocol.rf64(r)
	b.easeOffset, b.easeTime = Protocol.rf64(r), Protocol.rf64(r)
	local flags = Protocol.ru8(r)
	b.crouched = bit32.band(flags, 1) ~= 0
	b.grounded = bit32.band(flags, 2) ~= 0
	b.prevGrab = bit32.band(flags, 4) ~= 0
	b.regrab = Protocol.ru8(r)
	if bit32.band(flags, 8) ~= 0 then
		b.hang = {
			axis = Protocol.ru8(r),
			sign = Protocol.ri8(r),
			layer = Protocol.ri16(r),
			lat = Protocol.ri16(r),
			topBlock = Protocol.ri16(r),
			top = Protocol.rf64(r),
		}
	end
	if bit32.band(flags, 16) ~= 0 then
		b.climb = {
			fromX = Protocol.rf64(r),
			fromY = Protocol.rf64(r),
			fromZ = Protocol.rf64(r),
			toX = Protocol.rf64(r),
			toY = Protocol.rf64(r),
			toZ = Protocol.rf64(r),
			t = Protocol.ru8(r),
			crouchEnd = Protocol.rbool(r),
		}
	end
	return b
end

local function tickOrNone(v: number?): number
	return if v == nil then NO_TICK else v
end

local function readTick(r: Reader): number?
	local v = Protocol.ru32(r)
	return if v == NO_TICK then nil else v
end

local function writeTools(w: Writer, s: Tools.State)
	Protocol.u8(w, s.tool)
	Protocol.u8(w, s.weapon)
	Protocol.u8(w, s.magazine)
	Protocol.u16(w, s.reserve)
	Protocol.u16(w, s.blocks)
	Protocol.u8(w, s.grenades)
	Protocol.u32(w, s.colour)
	Protocol.bool(w, s.god)
	Protocol.u32(w, s.readyAt)
	Protocol.u32(w, s.nextShot)
	Protocol.u32(w, s.nextSwing)
	Protocol.u32(w, s.nextPlace)
	Protocol.u32(w, s.nextGrenade)
	Protocol.u32(w, tickOrNone(s.pinAt))
	Protocol.u32(w, tickOrNone(s.lastTick))
	local reload = s.reload
	if reload then
		Protocol.u8(w, if reload.shell then 2 else 1)
		Protocol.u32(w, reload.at)
	else
		Protocol.u8(w, 0)
	end
end

local function readTools(r: Reader): Tools.State
	local tool = Protocol.ru8(r)
	local weapon = Protocol.ru8(r)
	local s = Tools.newState(math.clamp(weapon, 0, 2), 0)
	s.tool = tool
	s.magazine = Protocol.ru8(r)
	s.reserve = Protocol.ru16(r)
	s.blocks = Protocol.ru16(r)
	s.grenades = Protocol.ru8(r)
	s.colour = Protocol.ru32(r)
	s.god = Protocol.rbool(r)
	s.readyAt = Protocol.ru32(r)
	s.nextShot = Protocol.ru32(r)
	s.nextSwing = Protocol.ru32(r)
	s.nextPlace = Protocol.ru32(r)
	s.nextGrenade = Protocol.ru32(r)
	s.pinAt = readTick(r)
	s.lastTick = readTick(r)
	local kind = Protocol.ru8(r)
	if kind ~= 0 then
		s.reload = { shell = kind == 2, at = Protocol.ru32(r) }
	end
	return s
end

function Protocol.encodeState(state: OwnState): buffer
	local w = Protocol.writer(256)
	Protocol.u8(w, Protocol.SV_STATE)
	Protocol.u32(w, state.ack)
	Protocol.u32(w, state.tick)
	Protocol.u8(w, state.health)
	writeBody(w, state.body)
	writeTools(w, state.tools)
	return Protocol.finish(w)
end

function Protocol.decodeState(r: Reader): OwnState
	local ack = Protocol.ru32(r)
	local tick = Protocol.ru32(r)
	local health = Protocol.ru8(r)
	local body = readBody(r)
	local tools = readTools(r)
	return { ack = ack, tick = tick, health = health, body = body, tools = tools }
end

-- Other players ------------------------------------------------------------------------

-- Flags in a player snapshot.
Protocol.P_CROUCHED = 1
Protocol.P_GROUNDED = 2
Protocol.P_SPRINT = 4
Protocol.P_AIM = 8
Protocol.P_HANG = 16
Protocol.P_CLIMB = 32
-- 64 was swimming, before water became the AoS bottom layer.
Protocol.P_PRIMARY = 128
Protocol.P_SECONDARY = 256
Protocol.P_GOD = 512

export type Snapshot = {
	id: number,
	x: number,
	y: number,
	z: number,
	yaw: number,
	pitch: number,
	vx: number,
	vy: number,
	vz: number,
	flags: number,
	tool: number,
}

local ANGLE_SCALE = 65536 / (2 * math.pi)
local PITCH_SCALE = 20000
local VEL_SCALE = 100

-- Snapshot positions per metre for a map: 64 up to 1024 m, halved for each doubling beyond.
function Protocol.positionScale(sizeX: number, sizeY: number, sizeZ: number): number
	local metres = math.max(sizeX, sizeY, sizeZ) * 0.5
	local scale = 64
	while metres * scale > 65536 and scale > 1 do
		scale //= 2
	end
	return scale
end

local function writeSnapshot(w: Writer, s: Snapshot, scale: number)
	Protocol.u8(w, s.id)
	Protocol.u16(w, math.clamp(math.floor(s.x * scale + 0.5), 0, 65535))
	Protocol.u16(w, math.clamp(math.floor(s.y * scale + 0.5), 0, 65535))
	Protocol.u16(w, math.clamp(math.floor(s.z * scale + 0.5), 0, 65535))
	Protocol.u16(w, math.floor((s.yaw % (2 * math.pi)) * ANGLE_SCALE + 0.5) % 65536)
	Protocol.i16(w, math.clamp(math.floor(s.pitch * PITCH_SCALE + 0.5), -32767, 32767))
	Protocol.i16(w, math.clamp(math.floor(s.vx * VEL_SCALE + 0.5), -32767, 32767))
	Protocol.i16(w, math.clamp(math.floor(s.vy * VEL_SCALE + 0.5), -32767, 32767))
	Protocol.i16(w, math.clamp(math.floor(s.vz * VEL_SCALE + 0.5), -32767, 32767))
	Protocol.u16(w, s.flags)
	Protocol.u8(w, s.tool)
end

local function readSnapshot(r: Reader, scale: number): Snapshot
	return {
		id = Protocol.ru8(r),
		x = Protocol.ru16(r) / scale,
		y = Protocol.ru16(r) / scale,
		z = Protocol.ru16(r) / scale,
		yaw = Protocol.ru16(r) / ANGLE_SCALE,
		pitch = Protocol.ri16(r) / PITCH_SCALE,
		vx = Protocol.ri16(r) / VEL_SCALE,
		vy = Protocol.ri16(r) / VEL_SCALE,
		vz = Protocol.ri16(r) / VEL_SCALE,
		flags = Protocol.ru16(r),
		tool = Protocol.ru8(r),
	}
end

Protocol.SNAPSHOT_BYTES = 20

-- Player snapshots for one tick, split into messages under the unreliable size limit.
-- `scale` is the map's position scale (see `positionScale`), sent along.
function Protocol.encodePlayers(tick: number, snapshots: { Snapshot }, scale: number): { buffer }
	local perMessage = (Protocol.MAX_UNRELIABLE - 7) // Protocol.SNAPSHOT_BYTES
	local out = {}
	local i = 1
	repeat
		local count = math.min(perMessage, #snapshots - i + 1)
		local w = Protocol.writer(7 + count * Protocol.SNAPSHOT_BYTES)
		Protocol.u8(w, Protocol.SV_PLAYERS)
		Protocol.u32(w, tick)
		Protocol.u8(w, scale)
		Protocol.u8(w, count)
		for k = i, i + count - 1 do
			writeSnapshot(w, snapshots[k], scale)
		end
		table.insert(out, Protocol.finish(w))
		i += count
	until i > #snapshots
	return out
end

function Protocol.decodePlayers(r: Reader): (number, { Snapshot })
	local tick = Protocol.ru32(r)
	local scale = math.max(Protocol.ru8(r), 1)
	local count = Protocol.ru8(r)
	local list = table.create(count)
	for k = 1, count do
		list[k] = readSnapshot(r, scale)
	end
	return tick, list
end

-- Block changes ------------------------------------------------------------------------

export type BlockChange = { number } -- {x, y, z, value}

-- Block changes made in server tick `tick`, in messages of at most `perMessage` entries.
-- Players use the tick to order them against region snapshots (see `net/sync`).
function Protocol.encodeBlocks(kind: number, tick: number, changes: { BlockChange }, perMessage: number?): { buffer }
	local limit = perMessage or 8000
	local out = {}
	local i = 1
	repeat
		local count = math.min(limit, #changes - i + 1)
		local w = Protocol.writer(7 + count * 10)
		Protocol.u8(w, kind)
		Protocol.u32(w, tick)
		Protocol.u16(w, count)
		for k = i, i + count - 1 do
			local c = changes[k]
			Protocol.u16(w, c[1])
			Protocol.u16(w, c[2])
			Protocol.u16(w, c[3])
			Protocol.u32(w, c[4])
		end
		table.insert(out, Protocol.finish(w))
		i += count
	until i > #changes
	return out
end

function Protocol.decodeBlocks(r: Reader): (number, { BlockChange })
	local tick = Protocol.ru32(r)
	local count = Protocol.ru16(r)
	local list = table.create(count)
	for k = 1, count do
		list[k] = { Protocol.ru16(r), Protocol.ru16(r), Protocol.ru16(r), Protocol.ru32(r) }
	end
	return tick, list
end

-- Falling blocks --------------------------------------------------------------------------

-- One removed node of a fallen group: its minimum block, size in blocks (2 for a whole 1 m
-- cell, 1 for a 0.5 m block), and the value before and after removal.
export type CollapseEntry = { number } -- {x, y, z, size, before, after}

Protocol.COLLAPSE_PER_MESSAGE = 4000

-- A group of blocks that fell in server tick `tick`, in messages of at most
-- COLLAPSE_PER_MESSAGE entries sharing the group's id.
function Protocol.encodeCollapse(tick: number, id: number, entries: { CollapseEntry }): { buffer }
	local out = {}
	local i = 1
	repeat
		local count = math.min(Protocol.COLLAPSE_PER_MESSAGE, #entries - i + 1)
		local w = Protocol.writer(9 + count * 15)
		Protocol.u8(w, Protocol.SV_COLLAPSE)
		Protocol.u32(w, tick)
		Protocol.u16(w, id)
		Protocol.u16(w, count)
		for k = i, i + count - 1 do
			local e = entries[k]
			Protocol.u16(w, e[1])
			Protocol.u16(w, e[2])
			Protocol.u16(w, e[3])
			Protocol.u8(w, e[4])
			Protocol.u32(w, e[5])
			Protocol.u32(w, e[6])
		end
		table.insert(out, Protocol.finish(w))
		i += count
	until i > #entries
	return out
end

function Protocol.decodeCollapse(r: Reader): (number, number, { CollapseEntry })
	local tick, id, count = Protocol.ru32(r), Protocol.ru16(r), Protocol.ru16(r)
	local list = table.create(count)
	for k = 1, count do
		local x, y, z, size = Protocol.ru16(r), Protocol.ru16(r), Protocol.ru16(r), Protocol.ru8(r)
		if size ~= 1 and size ~= 2 then
			error("bad collapse entry size", 0)
		end
		list[k] = { x, y, z, size, Protocol.ru32(r), Protocol.ru32(r) }
	end
	return tick, id, list
end

-- Regions ------------------------------------------------------------------------------

function Protocol.encodeRegionRequest(rx: number, ry: number): buffer
	return Protocol.message(Protocol.CL_REGION_REQUEST, function(w)
		Protocol.u16(w, rx)
		Protocol.u16(w, ry)
	end)
end

-- A region snapshot: the compressed region payload (see `Shared.MapPackage`) as it was at the
-- end of server tick `tick`.
function Protocol.encodeRegion(rx: number, ry: number, tick: number, compressed: buffer): buffer
	local w = Protocol.writer(13 + buffer.len(compressed))
	Protocol.u8(w, Protocol.SV_REGION)
	Protocol.u16(w, rx)
	Protocol.u16(w, ry)
	Protocol.u32(w, tick)
	Protocol.bytes(w, compressed)
	return Protocol.finish(w)
end

function Protocol.decodeRegion(r: Reader): (number, number, number, buffer)
	local rx, ry, tick = Protocol.ru16(r), Protocol.ru16(r), Protocol.ru32(r)
	return rx, ry, tick, Protocol.rbytes(r)
end

-- Small helper for one-off event messages: `Protocol.message(type, function(w) ... end)`.
function Protocol.message(kind: number, body: ((w: Writer) -> ())?): buffer
	local w = Protocol.writer(32)
	Protocol.u8(w, kind)
	if body then
		body(w)
	end
	return Protocol.finish(w)
end

return Protocol
