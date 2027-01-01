--!strict
-- On-screen controls for phones and tablets (see `client/input`): draws the stick, the buttons
-- and the tool bar, and passes each finger to `Shared.TouchPad`, which decides what it does.
-- They show only while touch is the preferred input; with a keyboard or mouse connected the
-- game plays as on a computer.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Tools = require(Shared:WaitForChild("Tools"))
local TouchPad = require(Shared:WaitForChild("TouchPad"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))
local Controls = require(script.Parent:WaitForChild("Controls"))
local Hud = require(script.Parent:WaitForChild("Hud"))

local TouchControls = {}
TouchControls.__index = TouchControls

local WHITE = Color3.new(1, 1, 1)
local DARK = Color3.fromRGB(20, 20, 20)
local YELLOW = Color3.fromRGB(255, 230, 0)
-- Actions of the tool bar and the tool each one picks.
local SLOTS = { spade = Tools.SPADE, blocks = Tools.BLOCK, gun = Tools.GUN, grenades = Tools.GRENADE }

export type Actions = {
	-- A palette colour was tapped.
	pickColour: (row: number, col: number) -> (),
	-- Touch became (or stopped being) the way to play.
	changed: (active: boolean) -> (),
}

export type View = {
	alive: boolean,
	tool: number,
	-- The weapon for the next life.
	weapon: number,
	colour: number,
	-- A menu or choice screen is open: the controls hide.
	hidden: boolean,
}

type Shape = { frame: Frame, stroke: UIStroke, label: TextLabel, button: TouchPad.Button }

export type TouchControls = typeof(setmetatable(
	{} :: {
		controls: Controls.Controls,
		actions: Actions,
		pad: TouchPad.TouchPad,
		gui: ScreenGui,
		shapes: { Shape },
		ring: Frame,
		ringStroke: UIStroke,
		knob: Frame,
		palette: Frame,
		-- Fingers the pad is following.
		fingers: { [InputObject]: boolean },
		active: boolean,
		-- What the buttons were last laid out for.
		layoutKey: string,
	},
	TouchControls
))

local function corner(parent: Instance, radius: UDim)
	local c = Instance.new("UICorner")
	c.CornerRadius = radius
	c.Parent = parent
end

local function outline(parent: Instance): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = WHITE
	s.Thickness = 2
	s.Transparency = 0.45
	s.Parent = parent
	return s
end

local function plate(parent: Instance, transparency: number): Frame
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.BackgroundColor3 = DARK
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.Parent = parent
	return f
end

-- The block colours as a grid to tap, with a button taking the colour of the aimed block.
local function makePalette(
	gui: ScreenGui,
	controls: Controls.Controls,
	pick: (row: number, col: number) -> ()
): Frame
	local cell, gap = 30, 3
	local size = 8 * cell + 9 * gap
	local palette = plate(gui, 0.15)
	palette.Size = UDim2.fromOffset(size, size + 36)
	-- Fingers between the cells stop here instead of reaching the world.
	palette.Active = true
	palette.Visible = false
	palette.ZIndex = 5
	local scale = Instance.new("UIScale")
	scale.Parent = palette
	for row = 1, 8 do
		for col = 1, 8 do
			local b = Instance.new("TextButton")
			b.Text = ""
			b.BorderSizePixel = 0
			b.BackgroundColor3 = Units.colour(Hud.PALETTE[row][col])
			b.Position = UDim2.fromOffset(gap + (col - 1) * (cell + gap), gap + (row - 1) * (cell + gap))
			b.Size = UDim2.fromOffset(cell, cell)
			b.ZIndex = 6
			b.Parent = palette
			b.MouseButton1Click:Connect(function()
				pick(row, col)
				palette.Visible = false
			end)
		end
	end
	local copy = Instance.new("TextButton")
	copy.Text = "COPY AIMED BLOCK"
	copy.Font = Enum.Font.Arcade
	copy.TextSize = 16
	copy.TextColor3 = WHITE
	copy.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
	copy.BorderSizePixel = 0
	copy.Position = UDim2.fromOffset(gap, size)
	copy.Size = UDim2.new(1, -2 * gap, 0, 33)
	copy.ZIndex = 6
	copy.Parent = palette
	copy.MouseButton1Click:Connect(function()
		controls.pressed.pickColour = true
		palette.Visible = false
	end)
	return palette
end

function TouchControls.new(controls: Controls.Controls, actions: Actions): TouchControls
	local player = Players.LocalPlayer :: Player
	local gui = Instance.new("ScreenGui")
	gui.Name = "WebSpadesTouch"
	-- Clear of the camera notch and the rounded corners; Roblox's top bar is above everything
	-- here anyway.
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ResetOnSpawn = false
	-- Over the HUD's texts (5) for the palette; hidden while a menu is open.
	gui.DisplayOrder = 6
	gui.Enabled = false
	gui.Parent = player:WaitForChild("PlayerGui")

	local ring = plate(gui, 0.75)
	corner(ring, UDim.new(1, 0))
	local ringStroke = outline(ring)
	local knob = plate(gui, 0.4)
	knob.BackgroundColor3 = WHITE
	corner(knob, UDim.new(1, 0))

	local self = setmetatable({
		controls = controls,
		actions = actions,
		pad = TouchPad.new(TouchPad.arrange(844, 390, Tools.GUN, false)),
		gui = gui,
		shapes = {},
		ring = ring,
		ringStroke = ringStroke,
		knob = knob,
		palette = makePalette(gui, controls, actions.pickColour),
		fingers = {},
		active = false,
		layoutKey = "",
	}, TouchControls)

	UserInputService.InputBegan:Connect(function(input, processed)
		-- Roblox's own buttons, chat and our menus take their touches (`processed`).
		if input.UserInputType == Enum.UserInputType.Touch and not processed then
			self:press(input)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if self.fingers[input] then
			self:lift(input)
		end
	end)
	UserInputService.WindowFocusReleased:Connect(function()
		self:release()
	end)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		self:choose()
	end)
	self:choose()
	return self
end

-- Screen position → position in our gui, which starts at the safe area's corner.
function TouchControls.toLocal(self: TouchControls, position: Vector3): (number, number)
	local origin = self.gui.AbsolutePosition
	return position.X - origin.X, position.Y - origin.Y
end

function TouchControls.press(self: TouchControls, input: InputObject)
	if self.active and self.controls:captured() then
		local x, y = self:toLocal(input.Position)
		self.fingers[input] = true
		self.pad:began(input, x, y)
	end
end

function TouchControls.lift(self: TouchControls, input: InputObject)
	local x, y = self:toLocal(input.Position)
	self.pad:moved(input, x, y)
	self.pad:ended(input)
	self.fingers[input] = nil
end

function TouchControls.release(self: TouchControls)
	table.clear(self.fingers)
	self.pad:reset()
end

-- Show the controls while touch is the preferred input.
function TouchControls.choose(self: TouchControls)
	local active = UserInputService.PreferredInput == Enum.PreferredInput.Touch
	if active or UserInputService.TouchEnabled then
		-- Roblox's own thumbstick and jump button would take fingers away.
		GuiService.TouchControlsEnabled = false
	end
	if active == self.active then
		return
	end
	self.active = active
	self:release()
	self.controls:setTouch(if active then self.pad else nil)
	self.gui.Enabled = active
	self.palette.Visible = false
	self.actions.changed(active)
end

-- Follow the fingers. Call once per frame, before `Controls.update`.
function TouchControls.poll(self: TouchControls)
	if not self.active then
		return
	end
	if not self.controls:captured() then
		self:release()
		return
	end
	for input in self.fingers do
		local state = input.UserInputState
		if state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
			-- Lifted without an event reaching us.
			self:lift(input)
		else
			local x, y = self:toLocal(input.Position)
			self.pad:moved(input, x, y)
		end
	end
end

function TouchControls.togglePalette(self: TouchControls)
	self.palette.Visible = not self.palette.Visible
end

local function rebuild(self: TouchControls)
	for _, shape in self.shapes do
		shape.frame:Destroy()
	end
	table.clear(self.shapes)
	local scale = self.pad.layout.scale
	for _, b in self.pad.layout.buttons do
		local f = plate(self.gui, 0.55)
		f.Position = UDim2.fromOffset(b.x, b.y)
		f.Size = UDim2.fromOffset(b.halfW * 2, b.halfH * 2)
		corner(f, if b.round then UDim.new(1, 0) else UDim.new(0, 6))
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Position = UDim2.fromScale(0.5, 0.5)
		l.Size = UDim2.fromScale(0.86, 0.5)
		-- Narrower than the HUD's pixel font, so words stay readable on small buttons.
		l.Font = Enum.Font.GothamBold
		l.Text = b.label
		l.TextColor3 = WHITE
		l.TextScaled = true
		l.Parent = f
		local limit = Instance.new("UITextSizeConstraint")
		limit.MaxTextSize = math.floor(17 * scale)
		limit.Parent = l
		table.insert(self.shapes, { frame = f, stroke = outline(f), label = l, button = b })
	end

	-- The palette fills the space above the tool bar on small phones.
	local space = self.pad.layout.height - 60 * scale
	local paletteScale = self.palette:FindFirstChildOfClass("UIScale")
	if paletteScale then
		paletteScale.Scale = math.min(1, (space - 8) / self.palette.Size.Y.Offset)
	end
	self.palette.Position = UDim2.new(0.5, 0, 0, space / 2)
end

-- Draw the controls for this frame.
function TouchControls.update(self: TouchControls, v: View)
	if not self.active then
		return
	end
	self.gui.Enabled = not v.hidden
	local size = self.gui.AbsoluteSize
	local key = `{size.X}x{size.Y}:{v.tool}:{v.alive}`
	if key ~= self.layoutKey and size.X > 0 then
		self.layoutKey = key
		self.pad:setLayout(TouchPad.arrange(size.X, size.Y, v.tool, v.alive))
		rebuild(self)
	end
	if not v.alive or v.tool ~= Tools.BLOCK then
		self.palette.Visible = false
	end
	local held = self.controls.touchHeld
	for _, shape in self.shapes do
		local action = shape.button.action
		local on = held[action] == true
		if SLOTS[action] then
			on = SLOTS[action] == (if v.alive then v.tool else v.weapon)
		end
		if action == "palette" then
			shape.frame.BackgroundColor3 = Units.colour(v.colour)
			shape.frame.BackgroundTransparency = 0
		else
			shape.frame.BackgroundTransparency = if on then 0.25 else 0.55
		end
		shape.stroke.Color = if on then YELLOW else WHITE
		shape.stroke.Transparency = if on then 0 else 0.45
	end

	-- The stick rests at its place until a thumb puts it down somewhere else.
	local layout = self.pad.layout
	local x, y, dx, dy = self.pad:stick()
	self.ring.Visible = v.alive
	self.knob.Visible = v.alive
	local cx, cy = x or layout.stickX, y or layout.stickY
	self.ring.Position = UDim2.fromOffset(cx, cy)
	self.ring.Size = UDim2.fromOffset(layout.stickRadius * 2, layout.stickRadius * 2)
	self.ringStroke.Color = if held.sprint then YELLOW else WHITE
	self.knob.Position = UDim2.fromOffset(cx + dx, cy + dy)
	self.knob.Size = UDim2.fromOffset(layout.stickRadius * 0.9, layout.stickRadius * 0.9)
end

return TouchControls
