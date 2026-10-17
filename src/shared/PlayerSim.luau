--!strict
-- One input frame applied to one player: movement, then tools. The server (authority) and the
-- client (prediction) both use this, so they process inputs identically.

local Movement = require("./Movement")
local Protocol = require("./Protocol")
local Tools = require("./Tools")
local World = require("./World")

local PlayerSim = {}

PlayerSim.PARAMS = Movement.AOS

-- Tools can't be used while hanging from a ledge or climbing up (see `player/movement`).
local function toolInput(body: Movement.Body, frame: Protocol.Frame): Tools.Input
	local t = frame.tools
	if body.hang or body.climb then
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

-- Whether a body is swimming (feet in water and not standing on ground), for animation.
function PlayerSim.swimming(world: World.World, body: Movement.Body): boolean
	return not body.grounded
		and world:isWater(math.floor(body.x / 0.5), math.floor(body.y / 0.5), math.floor((body.z + 0.3) / 0.5))
end

return PlayerSim
