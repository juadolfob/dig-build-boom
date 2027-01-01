--!strict
-- Touch controls without the screen (see `client/input`): which finger does what, and what the
-- fingers add up to. A thumb on the left is a movement stick, a finger on the right turns the
-- view, and buttons hold, toggle or tap an action. Every finger keeps its role until it is
-- lifted, so several at once never mix up. Positions are in screen points, x right, y down.

local Tools = require("./Tools")

local TouchPad = {}
TouchPad.__index = TouchPad

-- The stick's ring, in points at scale 1: a push reaching the ring sprints, until it comes back
-- inside SPRINT_RELEASE of it. Inside DEAD_ZONE the stick is at rest.
TouchPad.STICK_RADIUS = 62
TouchPad.DEAD_ZONE = 0.22
TouchPad.SPRINT_RELEASE = 0.85
-- Fingers this far outside a button still press it (points).
TouchPad.SLOP = 6
-- A thumb landing left of this share of the width, and below this share of the height, is the
-- stick.
TouchPad.STICK_ZONE_X = 0.42
TouchPad.STICK_ZONE_Y = 0.25
-- The screen height the sizes are made for, and how far they scale for others.
TouchPad.DESIGN_HEIGHT = 390
TouchPad.MIN_SCALE = 0.85
TouchPad.MAX_SCALE = 1.4

-- sin 22.5°: splits the stick into eight equal directions.
local DIAGONAL = math.sin(math.pi / 8)

export type Button = {
	action: string,
	label: string,
	-- hold: on while touched; toggle: each press flips it; tap: one press.
	kind: "hold" | "toggle" | "tap",
	-- Centre, and half the width and height. Round buttons have equal halves.
	x: number,
	y: number,
	halfW: number,
	halfH: number,
	round: boolean,
	-- Dragging the finger that pressed it also turns the view.
	look: boolean,
}

export type Layout = {
	width: number,
	height: number,
	scale: number,
	buttons: { Button },
	-- Resting place of the stick's ring, drawn as a hint.
	stickX: number,
	stickY: number,
	stickRadius: number,
}

type Touch = {
	role: "stick" | "look" | "button" | "none",
	button: Button?,
	startX: number,
	startY: number,
	x: number,
	y: number,
}

export type TouchPad = typeof(setmetatable(
	{} :: {
		layout: Layout,
		touches: { [any]: Touch },
		toggles: { [string]: boolean },
		-- Hold buttons pressed since the last tick, so a tap shorter than a frame still counts.
		latched: { [string]: boolean },
		taps: { string },
		lookX: number,
		lookY: number,
		-- The stick is out at its ring.
		atEdge: boolean,
	},
	TouchPad
))

-- How much larger than designed everything is on a screen this high (points).
function TouchPad.scaleFor(height: number): number
	return math.clamp(height / TouchPad.DESIGN_HEIGHT, TouchPad.MIN_SCALE, TouchPad.MAX_SCALE)
end

-- Where the controls go on a screen of this size (points) for the tool in hand. While dead, the
-- tool bar chooses the next weapon instead.
function TouchPad.arrange(width: number, height: number, tool: number, alive: boolean): Layout
	local s = TouchPad.scaleFor(height)
	local buttons: { Button } = {}
	-- Round buttons are placed from the bottom-right corner, under the right thumb.
	local function round(
		action: string,
		label: string,
		kind: any,
		dx: number,
		dy: number,
		r: number,
		look: boolean
	)
		table.insert(buttons, {
			action = action,
			label = label,
			kind = kind,
			x = width - dx * s,
			y = height - dy * s,
			halfW = r * s,
			halfH = r * s,
			round = true,
			look = look,
		})
	end
	if alive then
		local fire = "FIRE"
		if tool == Tools.SPADE then
			fire = "DIG"
		elseif tool == Tools.BLOCK then
			fire = "PLACE"
		elseif tool == Tools.GRENADE then
			fire = "THROW"
		end
		round("primary", fire, "hold", 112, 112, 42, true)
		round("jump", "JUMP", "hold", 42, 46, 32, true)
		round("crouch", "CROUCH", "toggle", 122, 34, 27, false)
		round("grab", "CLIMB", "hold", 78, 196, 27, false)
		if tool == Tools.GUN then
			round("secondary", "AIM", "toggle", 40, 128, 28, true)
			round("reload", "RELOAD", "hold", 190, 84, 25, false)
		elseif tool == Tools.SPADE then
			round("secondary", "CARVE", "hold", 40, 128, 28, true)
		elseif tool == Tools.BLOCK then
			round("fine", "HALF", "toggle", 40, 128, 28, false)
		end
	end

	-- The tool bar, bottom centre.
	local slots: { { string } } = { { "spade", "RIFLE" }, { "blocks", "SMG" }, { "gun", "SHOTGUN" } }
	if alive then
		slots = { { "spade", "SPADE" }, { "blocks", "BLOCKS" }, { "gun", "GUN" }, { "grenades", "GRENADE" } }
	end
	local slotW, slotH, gap = (if alive then 56 else 84) * s, 44 * s, 6 * s
	local total = #slots * slotW + (#slots - 1) * gap
	local function slot(action: string, label: string, x: number, w: number)
		table.insert(buttons, {
			action = action,
			label = label,
			kind = "tap",
			x = x,
			y = height - 8 * s - slotH / 2,
			halfW = w / 2,
			halfH = slotH / 2,
			round = false,
			look = false,
		})
	end
	local left = (width - total) / 2
	for i, entry in slots do
		slot(entry[1], entry[2], left + (i - 0.5) * slotW + (i - 1) * gap, slotW)
	end
	if alive and tool == Tools.BLOCK then
		-- The colour in hand; tapping it opens the palette.
		slot("palette", "", left + total + gap + slotH / 2, slotH)
	end

	local radius = TouchPad.STICK_RADIUS * s
	return {
		width = width,
		height = height,
		scale = s,
		buttons = buttons,
		stickX = radius + 46 * s,
		stickY = height - radius - 40 * s,
		stickRadius = radius,
	}
end

function TouchPad.new(layout: Layout): TouchPad
	return setmetatable({
		layout = layout,
		touches = {},
		toggles = {},
		latched = {},
		taps = {},
		lookX = 0,
		lookY = 0,
		atEdge = false,
	}, TouchPad)
end

-- Change the buttons, for another tool or screen size. Fingers keep their roles; one on a button
-- that is gone does nothing more, and toggles without a button are switched off.
function TouchPad.setLayout(self: TouchPad, layout: Layout)
	self.layout = layout
	local byAction: { [string]: Button } = {}
	for _, b in layout.buttons do
		byAction[b.action] = b
	end
	for _, t in self.touches do
		local pressed = t.button
		if pressed then
			local now = byAction[pressed.action]
			if now and now.kind == pressed.kind then
				t.button = now
			else
				t.button = nil
				t.role = "none"
			end
		end
	end
	for action in self.toggles do
		local b = byAction[action]
		if not b or b.kind ~= "toggle" then
			self.toggles[action] = nil
		end
	end
	for action in self.latched do
		local b = byAction[action]
		if not b or b.kind ~= "hold" then
			self.latched[action] = nil
		end
	end
end

-- The button at a point: of those within reach, the one whose centre is nearest.
function TouchPad.buttonAt(self: TouchPad, x: number, y: number): Button?
	local best: Button? = nil
	local bestDistance = math.huge
	local slop = TouchPad.SLOP * self.layout.scale
	for _, b in self.layout.buttons do
		local dx, dy = math.abs(x - b.x), math.abs(y - b.y)
		local d = math.sqrt(dx * dx + dy * dy)
		local inside = if b.round then d <= b.halfW + slop else dx <= b.halfW + slop and dy <= b.halfH + slop
		if inside and d < bestDistance then
			best, bestDistance = b, d
		end
	end
	return best
end

local function hasRole(self: TouchPad, role: string): boolean
	for _, t in self.touches do
		if t.role == role then
			return true
		end
	end
	return false
end

-- A finger touched the screen. `id` stays the same until it is lifted.
function TouchPad.began(self: TouchPad, id: any, x: number, y: number)
	local touch: Touch = { role = "none", button = nil, startX = x, startY = y, x = x, y = y }
	local b = self:buttonAt(x, y)
	if b then
		touch.role = "button"
		touch.button = b
		if b.kind == "hold" then
			self.latched[b.action] = true
		elseif b.kind == "toggle" then
			if self.toggles[b.action] then
				self.toggles[b.action] = nil
			else
				self.toggles[b.action] = true
			end
		else
			table.insert(self.taps, b.action)
		end
	elseif x < self.layout.width * TouchPad.STICK_ZONE_X and y > self.layout.height * TouchPad.STICK_ZONE_Y then
		-- A second thumb on the left does nothing.
		if not hasRole(self, "stick") then
			touch.role = "stick"
			self.atEdge = false
		end
	elseif not hasRole(self, "look") then
		touch.role = "look"
	end
	self.touches[id] = touch
end

function TouchPad.moved(self: TouchPad, id: any, x: number, y: number)
	local t = self.touches[id]
	if not t then
		return
	end
	local b = t.button
	if t.role == "look" or (t.role == "button" and b and b.look) then
		self.lookX += x - t.x
		self.lookY += y - t.y
	end
	t.x, t.y = x, y
	if t.role == "stick" then
		local dx, dy = x - t.startX, y - t.startY
		local push = math.sqrt(dx * dx + dy * dy) / self.layout.stickRadius
		self.atEdge = push >= (if self.atEdge then TouchPad.SPRINT_RELEASE else 1)
	end
end

function TouchPad.ended(self: TouchPad, id: any)
	local t = self.touches[id]
	if t and t.role == "stick" then
		self.atEdge = false
	end
	self.touches[id] = nil
end

-- Let go of everything (a menu opened, the app went to the background).
function TouchPad.reset(self: TouchPad)
	table.clear(self.touches)
	table.clear(self.toggles)
	table.clear(self.latched)
	table.clear(self.taps)
	self.lookX, self.lookY = 0, 0
	self.atEdge = false
end

-- How far the view was dragged since the last call (points).
function TouchPad.takeLook(self: TouchPad): (number, number)
	local x, y = self.lookX, self.lookY
	self.lookX, self.lookY = 0, 0
	return x, y
end

-- Actions tapped since the last call, in order.
function TouchPad.takeTaps(self: TouchPad): { string }
	local taps = self.taps
	self.taps = {}
	return taps
end

-- Where the stick was put down and how far it is pushed (at most its radius), or nil at rest.
function TouchPad.stick(self: TouchPad): (number?, number?, number, number)
	for _, t in self.touches do
		if t.role == "stick" then
			local dx, dy = t.x - t.startX, t.y - t.startY
			local push = math.sqrt(dx * dx + dy * dy)
			local most = self.layout.stickRadius
			if push > most then
				dx, dy = dx * most / push, dy * most / push
			end
			return t.startX, t.startY, dx, dy
		end
	end
	return nil, nil, 0, 0
end

-- The actions held right now. Firing, aiming and crouching win over sprinting: the gun can't
-- fire on the run (`combat/weapons`), and a thumb at the ring shouldn't block the trigger.
function TouchPad.held(self: TouchPad): { [string]: boolean }
	local held: { [string]: boolean } = {}
	for action in self.latched do
		held[action] = true
	end
	for action in self.toggles do
		held[action] = true
	end
	for _, t in self.touches do
		local b = t.button
		if b and b.kind == "hold" then
			held[b.action] = true
		end
	end
	local x, _, dx, dy = self:stick()
	if x then
		local push = math.sqrt(dx * dx + dy * dy)
		if push >= TouchPad.DEAD_ZONE * self.layout.stickRadius then
			if math.abs(dy) > DIAGONAL * push then
				held[if dy < 0 then "forward" else "back"] = true
			end
			if math.abs(dx) > DIAGONAL * push then
				held[if dx < 0 then "left" else "right"] = true
			end
			if self.atEdge and not (held.primary or held.secondary or held.crouch) then
				held.sprint = true
			end
		end
	end
	return held
end

-- A simulation tick has used the held actions: short taps are done.
function TouchPad.ticked(self: TouchPad)
	table.clear(self.latched)
end

return TouchPad
