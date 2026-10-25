--!strict
-- The HUD and screens (see `client/hud`), laid out like BetterSpades: health bottom centre,
-- ammo / blocks / grenades in yellow bottom right, kill feed top left, palette when holding
-- blocks, respawn / team / weapon screens, loading screen and the game menu (F1 or ☰).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Protocol = require(Shared:WaitForChild("Protocol"))
local Tools = require(Shared:WaitForChild("Tools"))
local Common = ReplicatedStorage:WaitForChild("Common")
local Units = require(Common:WaitForChild("Units"))
local Settings = require(script.Parent:WaitForChild("Settings"))

local Hud = {}
Hud.__index = Hud

local YELLOW = Color3.fromRGB(255, 230, 0)
local ORANGE = Color3.fromRGB(255, 120, 40)
local WHITE = Color3.new(1, 1, 1)
local FONT = Enum.Font.Arcade

-- AoS-style palette: a grey column and seven hues, eight rows from light to dark.
local function hsl(h: number, s: number, l: number): number
	local c = (1 - math.abs(2 * l - 1)) * s
	local hp = h * 6
	local x = c * (1 - math.abs(hp % 2 - 1))
	local r, g, b = 0, 0, 0
	local sector = math.floor(hp)
	if sector == 0 then
		r, g, b = c, x, 0
	elseif sector == 1 then
		r, g, b = x, c, 0
	elseif sector == 2 then
		r, g, b = 0, c, x
	elseif sector == 3 then
		r, g, b = 0, x, c
	elseif sector == 4 then
		r, g, b = x, 0, c
	else
		r, g, b = c, 0, x
	end
	local m = l - c / 2
	local function ch(v: number): number
		return math.floor(math.clamp(v + m, 0, 1) * 255)
	end
	return ch(r) * 65536 + ch(g) * 256 + ch(b)
end

Hud.PALETTE = {} :: { { number } }
for row = 0, 7 do
	local lightness = 0.85 - row * 0.1
	local line = {}
	for col = 0, 7 do
		if col == 0 then
			local v = math.floor(lightness * 255)
			line[col + 1] = v * 65536 + v * 256 + v
		else
			line[col + 1] = hsl((col - 1) / 7, 0.65, lightness * 0.8)
		end
	end
	Hud.PALETTE[row + 1] = line
end

export type Actions = {
	chooseTeam: (team: number) -> (),
	chooseWeapon: (weapon: number) -> (),
	setGod: (on: boolean) -> (),
	setThirdPerson: (on: boolean) -> (),
	settingsChanged: () -> (),
	rebind: (action: string) -> (),
	menuClosed: () -> (),
}

export type Hud = typeof(setmetatable(
	{} :: {
		gui: ScreenGui,
		health: TextLabel,
		ammo: TextLabel,
		ammoIcon: Frame,
		crosshair: Frame,
		feed: Frame,
		messages: Frame,
		flash: Frame,
		palette: Frame,
		paletteCells: { { Frame } },
		center: TextLabel,
		god: TextLabel,
		war: TextLabel,
		debug: TextLabel,
		loading: Frame,
		loadingText: TextLabel,
		teamMenu: Frame,
		teamButtons: { TextButton },
		weaponMenu: Frame,
		menu: Frame,
		menuList: ScrollingFrame,
		menuButton: TextButton,
		godButton: TextButton,
		actions: Actions,
		settings: Settings.Data,
		paletteRow: number,
		paletteCol: number,
	},
	Hud
))

local function label(parent: Instance, text: string, size: number, colour: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = FONT
	l.Text = text
	l.TextSize = size
	l.TextColor3 = colour
	l.TextStrokeTransparency = 0.4
	l.Parent = parent
	return l
end

local function button(parent: Instance, text: string): TextButton
	local b = Instance.new("TextButton")
	b.BackgroundColor3 = Color3.fromRGB(30, 30, 30)
	b.BackgroundTransparency = 0.2
	b.BorderSizePixel = 0
	b.Font = FONT
	b.TextSize = 20
	b.TextColor3 = WHITE
	b.Text = text
	b.AutoButtonColor = true
	b.Parent = parent
	return b
end

local function panel(parent: Instance, size: UDim2): Frame
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = size
	f.BackgroundColor3 = Color3.fromRGB(10, 10, 10)
	f.BackgroundTransparency = 0.25
	f.BorderSizePixel = 0
	f.Visible = false
	f.Parent = parent
	return f
end

function Hud.new(settings: Settings.Data, actions: Actions): Hud
	local gui = Instance.new("ScreenGui")
	gui.Name = "WebSpades"
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	gui.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")

	local flash = Instance.new("Frame")
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Color3.fromRGB(200, 0, 0)
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Parent = gui

	local health = label(gui, "100", 56, WHITE)
	health.AnchorPoint = Vector2.new(0.5, 1)
	health.Position = UDim2.new(0.5, 0, 1, -12)
	health.Size = UDim2.fromOffset(200, 56)

	local ammo = label(gui, "", 56, YELLOW)
	ammo.AnchorPoint = Vector2.new(1, 1)
	ammo.Position = UDim2.new(1, -70, 1, -12)
	ammo.Size = UDim2.fromOffset(300, 56)
	ammo.TextXAlignment = Enum.TextXAlignment.Right

	local ammoIcon = Instance.new("Frame")
	ammoIcon.AnchorPoint = Vector2.new(1, 1)
	ammoIcon.Position = UDim2.new(1, -20, 1, -20)
	ammoIcon.Size = UDim2.fromOffset(40, 40)
	ammoIcon.BackgroundColor3 = YELLOW
	ammoIcon.BorderSizePixel = 0
	ammoIcon.Parent = gui

	local crosshair = Instance.new("Frame")
	crosshair.AnchorPoint = Vector2.new(0.5, 0.5)
	crosshair.Position = UDim2.fromScale(0.5, 0.5)
	crosshair.Size = UDim2.fromOffset(14, 14)
	crosshair.BackgroundTransparency = 1
	crosshair.Parent = gui
	local ring = Instance.new("UIStroke")
	ring.Color = WHITE
	ring.Thickness = 1.5
	ring.Parent = crosshair
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = crosshair
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(2, 2)
	dot.BackgroundColor3 = WHITE
	dot.BorderSizePixel = 0
	dot.Parent = crosshair

	local feed = Instance.new("Frame")
	feed.Position = UDim2.fromOffset(16, 16)
	feed.Size = UDim2.fromOffset(520, 200)
	feed.BackgroundTransparency = 1
	feed.Parent = gui
	local feedLayout = Instance.new("UIListLayout")
	feedLayout.Parent = feed

	local messages = Instance.new("Frame")
	messages.AnchorPoint = Vector2.new(0, 1)
	messages.Position = UDim2.new(0, 16, 1, -220)
	messages.Size = UDim2.fromOffset(600, 160)
	messages.BackgroundTransparency = 1
	messages.Parent = gui
	local msgLayout = Instance.new("UIListLayout")
	msgLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	msgLayout.Parent = messages

	local palette = Instance.new("Frame")
	palette.AnchorPoint = Vector2.new(1, 1)
	palette.Position = UDim2.new(1, -20, 1, -80)
	palette.Size = UDim2.fromOffset(8 * 18, 8 * 18)
	palette.BackgroundTransparency = 1
	palette.Visible = false
	palette.Parent = gui
	local cells = {}
	for row = 1, 8 do
		cells[row] = {}
		for col = 1, 8 do
			local cell = Instance.new("Frame")
			cell.Position = UDim2.fromOffset((col - 1) * 18, (row - 1) * 18)
			cell.Size = UDim2.fromOffset(16, 16)
			cell.BackgroundColor3 = Units.colour(Hud.PALETTE[row][col])
			cell.BorderSizePixel = 0
			cell.Parent = palette
			local stroke = Instance.new("UIStroke")
			stroke.Color = WHITE
			stroke.Thickness = 2
			stroke.Enabled = false
			stroke.Parent = cell
			cells[row][col] = cell
		end
	end

	local center = label(gui, "", 36, WHITE)
	center.AnchorPoint = Vector2.new(0.5, 0.5)
	center.Position = UDim2.fromScale(0.5, 0.35)
	center.Size = UDim2.fromOffset(800, 120)
	center.TextWrapped = true

	local god = label(gui, "GOD", 28, YELLOW)
	god.AnchorPoint = Vector2.new(0.5, 1)
	god.Position = UDim2.new(0.5, 0, 1, -70)
	god.Size = UDim2.fromOffset(120, 30)
	god.Visible = false

	local war = label(gui, "WAR", 28, ORANGE)
	war.AnchorPoint = Vector2.new(0.5, 1)
	war.Position = UDim2.new(0.5, 0, 1, -100)
	war.Size = UDim2.fromOffset(120, 30)
	war.Visible = false

	local debug = label(gui, "", 16, WHITE)
	debug.AnchorPoint = Vector2.new(1, 0)
	debug.Position = UDim2.new(1, -16, 0, 16)
	debug.Size = UDim2.fromOffset(420, 200)
	debug.TextXAlignment = Enum.TextXAlignment.Right
	debug.TextYAlignment = Enum.TextYAlignment.Top
	debug.Font = Enum.Font.Code
	debug.Visible = false

	local loading = Instance.new("Frame")
	loading.Size = UDim2.fromScale(1, 1)
	loading.BackgroundColor3 = Color3.fromRGB(128, 232, 255)
	loading.BorderSizePixel = 0
	loading.ZIndex = 10
	loading.Parent = gui
	local loadingText = label(loading, "Loading…", 36, WHITE)
	loadingText.Size = UDim2.fromScale(1, 1)
	loadingText.ZIndex = 11

	-- Team choice.
	local teamMenu = panel(gui, UDim2.fromOffset(420, 180))
	local teamTitle = label(teamMenu, "Choose team", 28, WHITE)
	teamTitle.Size = UDim2.new(1, 0, 0, 50)
	local teamButtons = {}
	for team = 0, 1 do
		local b = button(teamMenu, "")
		b.Position = UDim2.fromOffset(20 + team * 200, 70)
		b.Size = UDim2.fromOffset(180, 80)
		b.BackgroundColor3 = Units.colour(if team == 0 then 0x2F5FE0 else 0x3FB04F)
		b.MouseButton1Click:Connect(function()
			actions.chooseTeam(team)
		end)
		teamButtons[team + 1] = b
	end

	-- Weapon choice.
	local weaponMenu = panel(gui, UDim2.fromOffset(620, 180))
	local weaponTitle = label(weaponMenu, "Choose weapon (1, 2, 3)", 28, WHITE)
	weaponTitle.Size = UDim2.new(1, 0, 0, 50)
	for weapon = 0, 2 do
		local b = button(weaponMenu, Tools.WEAPONS[weapon].name)
		b.Position = UDim2.fromOffset(20 + weapon * 200, 70)
		b.Size = UDim2.fromOffset(180, 80)
		b.MouseButton1Click:Connect(function()
			actions.chooseWeapon(weapon)
		end)
	end

	-- Game menu (F1 or ☰).
	-- (The pixel font has no ☰ glyph.)
	local menuButton = button(gui, "MENU")
	menuButton.Position = UDim2.fromOffset(16, 220)
	menuButton.Size = UDim2.fromOffset(64, 32)
	menuButton.TextSize = 16
	local menu = panel(gui, UDim2.fromOffset(560, 600))
	local menuTitle = label(menu, "WebSpades", 32, WHITE)
	menuTitle.Size = UDim2.new(1, 0, 0, 50)
	local list = Instance.new("ScrollingFrame")
	list.Position = UDim2.fromOffset(20, 60)
	list.Size = UDim2.new(1, -40, 1, -80)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.new()
	list.ScrollBarThickness = 6
	list.Parent = menu
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 6)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = list
	local godButton = button(list, "God mode: off")
	godButton.Size = UDim2.new(1, -10, 0, 40)
	godButton.LayoutOrder = 1
	godButton.Visible = false

	local self = setmetatable({
		gui = gui,
		health = health,
		ammo = ammo,
		ammoIcon = ammoIcon,
		crosshair = crosshair,
		feed = feed,
		messages = messages,
		flash = flash,
		palette = palette,
		paletteCells = cells,
		center = center,
		god = god,
		war = war,
		debug = debug,
		loading = loading,
		loadingText = loadingText,
		teamMenu = teamMenu,
		teamButtons = teamButtons,
		weaponMenu = weaponMenu,
		menu = menu,
		menuList = list,
		menuButton = menuButton,
		godButton = godButton,
		actions = actions,
		settings = settings,
		paletteRow = 1,
		paletteCol = 1,
	}, Hud)

	menuButton.MouseButton1Click:Connect(function()
		self:toggleMenu()
	end)
	self:buildMenu()
	return self
end

-- Menu contents: god mode, camera, sensitivity, field of view, debug, key bindings.
function Hud.buildMenu(self: Hud)
	local list = self.menuList
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") and child ~= self.godButton then
			child:Destroy()
		end
	end
	local order = 1
	local function row(text: string, onClick: (() -> ())?): TextButton
		order += 1
		local b = button(list, text)
		b.Size = UDim2.new(1, -10, 0, 36)
		b.TextSize = 18
		b.LayoutOrder = order
		if onClick then
			b.MouseButton1Click:Connect(onClick)
		end
		return b
	end
	local s = self.settings
	local third: TextButton
	third = row(`Third person (F5): {if s.thirdPerson then "on" else "off"}`, function()
		self.actions.setThirdPerson(not s.thirdPerson)
		third.Text = `Third person (F5): {if s.thirdPerson then "on" else "off"}`
	end)
	local sens: TextButton
	sens = row(`Mouse sensitivity: {string.format("%.2f", s.sensitivity)}  (click: +, right click: −)`, function()
		s.sensitivity = math.min(10, s.sensitivity * 1.1)
		sens.Text = `Mouse sensitivity: {string.format("%.2f", s.sensitivity)}  (click: +, right click: −)`
		self.actions.settingsChanged()
	end)
	sens.MouseButton2Click:Connect(function()
		s.sensitivity = math.max(0.1, s.sensitivity / 1.1)
		sens.Text = `Mouse sensitivity: {string.format("%.2f", s.sensitivity)}  (click: +, right click: −)`
		self.actions.settingsChanged()
	end)
	local fov: TextButton
	fov = row(`Field of view: {s.fov}°  (click: +5, right click: −5)`, function()
		s.fov = math.min(100, s.fov + 5)
		fov.Text = `Field of view: {s.fov}°  (click: +5, right click: −5)`
		self.actions.settingsChanged()
	end)
	fov.MouseButton2Click:Connect(function()
		s.fov = math.max(70, s.fov - 5)
		fov.Text = `Field of view: {s.fov}°  (click: +5, right click: −5)`
		self.actions.settingsChanged()
	end)
	local dbg: TextButton
	dbg = row(`Debug overlay (F3): {if s.debug then "on" else "off"}`, function()
		s.debug = not s.debug
		dbg.Text = `Debug overlay (F3): {if s.debug then "on" else "off"}`
		self.actions.settingsChanged()
	end)
	-- Roblox doesn't let games change the frame rate cap; players set it in Roblox's own menu.
	local fps = row("Frame rate: Esc → Settings → Maximum Frame Rate (up to 240 fps, Windows)", nil)
	fps.AutoButtonColor = false
	fps.BackgroundTransparency = 1
	local heading = row("Keys — click one, then press the new key", nil)
	heading.AutoButtonColor = false
	heading.BackgroundTransparency = 1
	local conflicts = Settings.conflicts(s)
	for _, action in Settings.ACTIONS do
		local key = s.bindings[action.name]
		local clash = conflicts[key] ~= nil
		local b = row(`{action.label}: {key}{if clash then "  (also used by another action)" else ""}`, function()
			self.actions.rebind(action.name)
		end)
		if clash then
			b.TextColor3 = Color3.fromRGB(255, 140, 120)
		end
	end
end

function Hud.menuOpen(self: Hud): boolean
	return self.menu.Visible
end

function Hud.toggleMenu(self: Hud)
	self.menu.Visible = not self.menu.Visible
	if not self.menu.Visible then
		self.actions.menuClosed()
	end
end

function Hud.setGodAvailable(self: Hud, allowed: boolean, on: boolean)
	self.godButton.Visible = allowed
	self.godButton.Text = `God mode: {if on then "on" else "off"}`
end

function Hud.connectGod(self: Hud, getOn: () -> boolean)
	self.godButton.MouseButton1Click:Connect(function()
		self.actions.setGod(not getOn())
	end)
end

function Hud.setLoading(self: Hud, text: string?)
	self.loading.Visible = text ~= nil
	if text then
		self.loadingText.Text = text
	end
end

function Hud.movePalette(self: Hud, dRow: number, dCol: number): number
	self.paletteRow = (self.paletteRow - 1 + dRow) % 8 + 1
	self.paletteCol = (self.paletteCol - 1 + dCol) % 8 + 1
	return Hud.PALETTE[self.paletteRow][self.paletteCol]
end

export type View = {
	alive: boolean,
	waiting: boolean,
	health: number,
	tool: number,
	weapon: number,
	magazine: number,
	reserve: number,
	reloading: boolean,
	blocks: number,
	grenades: number,
	colour: number,
	god: boolean,
	war: boolean,
	respawnIn: number,
	damageFlash: number,
	killFeed: { { text: string, colour: Color3 } },
	messages: { string },
	crosshair: Vector2?,
	showTeamMenu: boolean,
	teamCounts: { number },
	showWeaponMenu: boolean,
	debugText: string?,
}

function Hud.update(self: Hud, v: View)
	self.flash.BackgroundTransparency = 1 - math.clamp(v.damageFlash, 0, 1) * 0.5
	self.health.Visible = v.alive
	self.health.Text = tostring(v.health)
	self.god.Visible = v.god and v.alive
	self.war.Visible = v.war and v.alive

	local tool = v.tool
	self.ammo.Visible = v.alive
	self.ammoIcon.Visible = v.alive
	self.palette.Visible = v.alive and tool == Tools.BLOCK
	if tool == Tools.GUN then
		self.ammo.Text = if v.reloading then `{v.magazine}-{v.reserve} R` else `{v.magazine}-{v.reserve}`
		self.ammoIcon.BackgroundColor3 = YELLOW
		self.ammoIcon.Size = UDim2.fromOffset(16, 40)
	elseif tool == Tools.BLOCK then
		local blocks, units = Tools.blockCount(v.blocks)
		self.ammo.Text = if units > 0 then `{blocks} +{units}` else tostring(blocks)
		self.ammoIcon.BackgroundColor3 = Units.colour(v.colour)
		self.ammoIcon.Size = UDim2.fromOffset(40, 40)
	elseif tool == Tools.GRENADE then
		self.ammo.Text = tostring(v.grenades)
		self.ammoIcon.BackgroundColor3 = Color3.fromRGB(75, 83, 32)
		self.ammoIcon.Size = UDim2.fromOffset(28, 40)
	else
		self.ammo.Text = ""
		self.ammoIcon.Visible = false
	end
	for row = 1, 8 do
		for col = 1, 8 do
			local stroke = self.paletteCells[row][col]:FindFirstChildOfClass("UIStroke")
			if stroke then
				stroke.Enabled = Hud.PALETTE[row][col] == v.colour
			end
		end
	end

	self.crosshair.Visible = v.alive
	if v.crosshair then
		self.crosshair.Position = UDim2.fromOffset(v.crosshair.X, v.crosshair.Y)
	else
		self.crosshair.Position = UDim2.fromScale(0.5, 0.5)
	end

	if v.waiting then
		self.center.Text = "Waiting to spawn…"
	elseif not v.alive then
		self.center.Text = `Respawning in {math.ceil(v.respawnIn)}\n1 Rifle   2 SMG   3 Shotgun`
	else
		self.center.Text = ""
	end
	self.weaponMenu.Visible = v.showWeaponMenu
	self.teamMenu.Visible = v.showTeamMenu
	self.teamButtons[1].Text = `Blue ({v.teamCounts[1]})`
	self.teamButtons[2].Text = `Green ({v.teamCounts[2]})`

	-- Kill feed and messages.
	for _, child in self.feed:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for _, entry in v.killFeed do
		local l = label(self.feed, entry.text, 18, entry.colour)
		l.Size = UDim2.new(1, 0, 0, 20)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Font = Enum.Font.Code
	end
	for _, child in self.messages:GetChildren() do
		if child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	for _, text in v.messages do
		local l = label(self.messages, text, 18, Color3.fromRGB(255, 90, 90))
		l.Size = UDim2.new(1, 0, 0, 20)
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Font = Enum.Font.Code
	end
	self.debug.Visible = v.debugText ~= nil
	self.debug.Text = v.debugText or ""
end

-- Text for a kill feed entry, e.g. "Alice killed Bob (Headshot)".
function Hud.killText(killer: string?, victim: string, cause: number, weapon: number): string
	local how
	if cause == Protocol.CAUSE_HEADSHOT then
		how = "Headshot"
	elseif cause == Protocol.CAUSE_SPADE then
		how = "Spade"
	elseif cause == Protocol.CAUSE_GRENADE then
		how = "Grenade"
	elseif cause == Protocol.CAUSE_FALL then
		return `{victim} fell too far`
	elseif cause == Protocol.CAUSE_TEAM_CHANGE then
		return `{victim} changed teams`
	else
		how = Tools.WEAPONS[weapon] and Tools.WEAPONS[weapon].name or "?"
	end
	if killer == nil or killer == victim then
		return `{victim} killed themselves ({how})`
	end
	return `{killer} killed {victim} ({how})`
end

return Hud
