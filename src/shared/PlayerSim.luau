--!strict
-- One input frame applied to one player: movement, then tools. The server (authority) and the
-- client (prediction) both use this, so they process inputs identically.

local Movement = require("./Movement")
local Protocol = require("./Protocol")
local Tools = require("./Tools")
local World = require("./World")

local PlayerSim = {}

PlayerSim.PARAMS = Movement.AOS

-- Whether a player is running: sprinting while moving, as movement counts it (crouching,
-- sneaking and aiming all beat sprinting).
function PlayerSim.running(body: Movement.Body, move: Movement.Input): boolean
	return move.sprint
		and not move.aim
		and not move.sneak
		and not body.crouched
		and (move.forward or move.back or move.left or move.right)
end

-- Tools can't be used while hanging from a ledge or climbing up (see `player/movement`), and
-- the gun can't fire or aim while running (see `combat/weapons`).
local function toolInput(body: Movement.Body, frame: Protocol.Frame): Tools.Input
	local t = frame.tools
	if body.hang or body.climb or (t.tool == Tools.GUN and PlayerSim.running(body, frame.move)) then
		return {
			tool = t.tool,
			primary = false,
			secondary = false,
			reload = t.reload,
			fine = t.fine,
			crouch = t.crouch,
		}
	end
	return t
end

function PlayerSim.step(
	world: World.World,
	body: Movement.Body,
	tools: Tools.State,
	frame: Protocol.Frame,
	seq: number
): (Movement.Events, Tools.Action?)
	local events = Movement.tick(world, body, frame.move, PlayerSim.PARAMS)
	local action = Tools.tick(tools, seq, toolInput(body, frame))
	return events, action
end

return PlayerSim
