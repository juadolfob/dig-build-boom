--!strict
-- Keyboard, mouse and touch (see `client/input`): bindings to actions, held and pressed state,
-- looking around, and the 60 Hz input frame for the session. Fingers come in through
-- `Shared.TouchPad`, filled by `TouchControls`, and end up as the same actions as keys.

local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))
local Tools = require(Shared:WaitForChild("Tools"))
local TouchPad = require(Shared:WaitForChild("TouchPad"))
local Settings = require(script.Parent:WaitForChild("Settings"))

local Controls = {}
Controls.__index = Controls

-- Radians per pixel at sensitivity 1.
Controls.LOOK_SCALE = 0.0025
-- Radians per point a finger is dragged at touch sensitivity 1, and the share of it while
-- aiming (the view is zoomed in by about as much).
Controls.TOUCH_LOOK_SCALE = 0.006
Controls.TOUCH_AIM_FACTOR = 0.6

export type Controls = typeof(setmetatable(
	{} :: {
		settings: Settings.Data,
		held: { [string]: boolean },
		pressed: { [string]: boolean },
		wheel: number,
		yaw: number,
		pitch: number,
		uiOpen: boolean,
		-- When set, the next input is captured for rebinding this action.
		capture: ((key: string) -> ())?,
		connections: { RBXScriptConnection },
		-- The fingers on the screen while playing by touch, else nil, and the actions they hold.
		touch: TouchPad.TouchPad?,
		touchHeld: { [string]: boolean },
	},
	Controls
))

local function inputName(input: InputObject): string?
	local t = input.UserInputType
	if t == Enum.UserInputType.Keyboard then
		return input.KeyCode.Name
	elseif t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.MouseButton2 or t == Enum.UserInputType.MouseButton3 then
		return t.Name
	end
	return nil
end

function Controls.new(settings: Settings.Data): Controls
	local self = setmetatable({
		settings = settings,
		held = {},
		pressed = {},
		wheel = 0,
		yaw = 0,
		pitch = 0,
		uiOpen = false,
		capture = nil,
		connections = {},
		touch = nil,
		touchHeld = {},
	}, Controls)

	local function actionsFor(name: string): { string }
		local list = {}
		for action, key in self.settings.bindings do
			if key == name then
				table.insert(list, action)
			end
		end
		return list
	end

	table.insert(
		self.connections,
		UserInputService.InputBegan:Connect(function(input, processed)
			local name = inputName(input)
			if not name then
				return
			end
			local capture = self.capture
			if capture then
				self.capture = nil
				capture(name)
				return
			end
			if processed and input.UserInputType == Enum.UserInputType.Keyboard then
				-- Typing in chat or a text box.
				return
			end
			for _, action in actionsFor(name) do
				self.held[action] = true
				self.pressed[action] = true
			end
		end)
	)
	table.insert(
		self.connections,
		UserInputService.InputEnded:Connect(function(input)
			local name = inputName(input)
			if name then
				for _, action in actionsFor(name) do
					self.held[action] = false
				end
			end
		end)
	)
	table.insert(
		self.connections,
		UserInputService.InputChanged:Connect(function(input, processed)
			if input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
				self.wheel += input.Position.Z
			end
		end)
	)
	-- Releasing everything when the window loses focus avoids stuck keys.
	table.insert(
		self.connections,
		UserInputService.WindowFocusReleased:Connect(function()
			table.clear(self.held)
		end)
	)
	return self
end

-- Whether an action was pressed since the last check (consumes the press).
function Controls.take(self: Controls, action: string): boolean
	local p = self.pressed[action] == true
	self.pressed[action] = nil
	return p
end

-- Whether the game should have the mouse (no menus open).
function Controls.captured(self: Controls): boolean
	return not self.uiOpen and not GuiService.MenuIsOpen
end

-- Play by touch with this pad, or with keyboard and mouse (nil).
function Controls.setTouch(self: Controls, pad: TouchPad.TouchPad?)
	for action in self.touchHeld do
		self.held[action] = false
	end
	table.clear(self.touchHeld)
	self.touch = pad
end

-- Apply what the fingers did since the last frame: looking, held actions and taps.
local function updateTouch(self: Controls, pad: TouchPad.TouchPad)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	if not self:captured() then
		pad:reset()
		table.clear(self.held)
		table.clear(self.touchHeld)
		return
	end
	local dx, dy = pad:takeLook()
	local k = Controls.TOUCH_LOOK_SCALE * self.settings.touchSensitivity
	if pad.toggles.secondary then
		k *= Controls.TOUCH_AIM_FACTOR
	end
	self.yaw = (self.yaw - dx * k) % (2 * math.pi)
	self.pitch = math.clamp(self.pitch - dy * k, -math.pi / 2 + 0.01, math.pi / 2 - 0.01)
	local now = pad:held()
	for action in self.touchHeld do
		if not now[action] then
			self.held[action] = false
		end
	end
	for action in now do
		if not self.touchHeld[action] then
			self.held[action] = true
			self.pressed[action] = true
		end
	end
	self.touchHeld = now
	for _, action in pad:takeTaps() do
		self.pressed[action] = true
	end
end

-- Lock or free the mouse and apply mouse look, or apply touches. Call once per frame.
function Controls.update(self: Controls)
	local pad = self.touch
	if pad then
		updateTouch(self, pad)
		return
	end
	if self:captured() then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		UserInputService.MouseIconEnabled = false
		local delta = UserInputService:GetMouseDelta()
		local k = Controls.LOOK_SCALE * self.settings.sensitivity
		self.yaw = (self.yaw - delta.X * k) % (2 * math.pi)
		self.pitch = math.clamp(self.pitch - delta.Y * k, -math.pi / 2 + 0.01, math.pi / 2 - 0.01)
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		table.clear(self.held)
	end
end

-- Add recoil (radians) to the view.
function Controls.kick(self: Controls, pitch: number, yaw: number)
	self.pitch = math.clamp(self.pitch + pitch, -math.pi / 2 + 0.01, math.pi / 2 - 0.01)
	self.yaw += yaw
end

-- Whether blocks go down as 0.5 m blocks: the fine key or Shift (sprint), as in
-- `tools/building`. On touch only the button: there the stick sprints, which says nothing
-- about blocks.
function Controls.fine(self: Controls): boolean
	return self.held.fine == true or (self.held.sprint == true and self.touch == nil)
end

-- The input frame for this tick.
function Controls.frame(self: Controls, tool: number): Protocol.Frame
	local f = Protocol.newFrame()
	local h = self.held
	local m, t = f.move, f.tools
	m.forward, m.back, m.left, m.right = h.forward == true, h.back == true, h.left == true, h.right == true
	m.jump, m.crouch, m.sprint, m.sneak = h.jump == true, h.crouch == true, h.sprint == true, h.sneak == true
	m.grab = h.grab == true
	m.yaw, m.pitch = self.yaw, self.pitch
	t.tool = tool
	t.primary = h.primary == true
	t.secondary = h.secondary == true
	t.reload = h.reload == true
	t.fine = self:fine()
	t.crouch = m.crouch
	-- Aiming slows you like sneaking; only with the gun.
	m.aim = tool == Tools.GUN and t.secondary
	if self.touch then
		self.touch:ticked()
	end
	return f
end

function Controls.destroy(self: Controls)
	for _, c in self.connections do
		c:Disconnect()
	end
end

return Controls
