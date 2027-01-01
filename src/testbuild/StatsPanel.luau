--!strict
-- Figures from a real device, always on screen in the phone test build (`test.project.json`).
-- One screenshot should tell how the graphics hold up, so it shows the frame rate with its
-- worst moments, how far the world is drawn in detail and what that cost. The normal build
-- doesn't include this folder.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Stats = game:GetService("Stats")

local StatsPanel = {}
StatsPanel.__index = StatsPanel

local VERSION = "phone test 2"
-- Seconds between refreshes, and how far back the recent figures look.
local REFRESH = 0.5
local WINDOW = 10
-- Frames while the first chunks load don't count towards the worst one.
local SETTLE = 15

-- Our own code, by part: the functions called every frame, timed by wrapping them.
local PARTS = {
	{ name = "world", module = "Renderer", calls = { "update" } },
	{ name = "far", module = "FarTerrain", calls = { "update" } },
	{ name = "sim", module = "Session", shared = true, calls = { "fixedTick", "stepGrenades", "update" } },
	{ name = "hud", module = "Hud", calls = { "update" } },
	{ name = "touch", module = "TouchControls", calls = { "poll", "update" } },
	{ name = "fx", module = "Effects", calls = { "update", "fog", "showGrenades", "placementPreview" } },
}

export type Source = {
	-- `Renderer`, `FarTerrain` and `World`; untyped, as this folder isn't part of the client.
	renderer: any,
	farTerrain: any,
	world: any,
	regionsLoading: number,
	touch: boolean,
}

type Timer = {
	-- Seconds spent in each part, and in the whole frame function, since the last refresh.
	spent: { [string]: number },
	code: number,
	frames: number,
	-- When the frame function began (os.clock()).
	began: number,
	-- Chunks meshed since the last refresh.
	meshed: number,
}

export type StatsPanel = typeof(setmetatable(
	{} :: {
		label: TextLabel,
		gui: ScreenGui,
		-- Frame times (s) and when they ended, oldest first.
		times: { number },
		ends: { number },
		now: number,
		refreshAt: number,
		worstEver: number,
		timer: Timer,
	},
	StatsPanel
))

-- Studio's tools can't put several fingers on the simulated phone. This lets a script do it
-- (`Finger:Fire(id, "began" | "moved" | "ended", x, y)`), through the same code as real ones.
local function addFingerHook(touchControls: any)
	local hook = Instance.new("BindableEvent")
	hook.Name = "Finger"
	hook.Parent = script.Parent
	local fingers: { [any]: any } = {}
	hook.Event:Connect(function(id: any, phase: string, x: number, y: number)
		if phase == "began" then
			fingers[id] = { UserInputState = Enum.UserInputState.Begin, Position = Vector3.new(x, y, 0) }
			touchControls:press(fingers[id])
			return
		end
		local finger = fingers[id]
		if finger then
			finger.Position = Vector3.new(x, y, 0)
			if phase == "ended" then
				finger.UserInputState = Enum.UserInputState.End
				fingers[id] = nil
			else
				finger.UserInputState = Enum.UserInputState.Change
			end
		end
	end)
end

-- Time the parts of the client in `folder`. The modules are shared with the running client, so
-- replacing their functions here measures the real thing.
local function addTimers(folder: any): Timer
	local timer: Timer = { spent = {}, code = 0, frames = 0, began = 0, meshed = 0 }
	local shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
	for _, part in PARTS do
		local module = (require :: any)((if part.shared then shared else folder):WaitForChild(part.module))
		timer.spent[part.name] = 0
		for _, call in part.calls do
			local original = module[call]
			module[call] = function(...)
				local started = os.clock()
				-- The frame function begins by reading the fingers.
				if call == "poll" then
					timer.began = started
				end
				local a, b, c = original(...)
				timer.spent[part.name] += os.clock() - started
				return a, b, c
			end
		end
	end
	local mesher = (require :: any)(shared:WaitForChild("Mesher"))
	local build = mesher.build
	mesher.build = function(...)
		timer.meshed += 1
		return build(...)
	end
	return timer
end

function StatsPanel.new(touchControls: any, client: any): StatsPanel
	if RunService:IsStudio() then
		addFingerHook(touchControls)
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "WebSpadesStats"
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ResetOnSpawn = false
	-- Under the HUD, so menus cover it.
	gui.DisplayOrder = 2
	gui.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(1, 0)
	label.Position = UDim2.new(1, -6, 0, 6)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.35
	label.BorderSizePixel = 0
	label.Font = Enum.Font.RobotoMono
	label.TextSize = 12
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Top
	label.Text = "measuring…"
	label.Parent = gui
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft, padding.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
	padding.PaddingTop, padding.PaddingBottom = UDim.new(0, 4), UDim.new(0, 4)
	padding.Parent = label
	return setmetatable({
		label = label,
		gui = gui,
		times = {},
		ends = {},
		now = 0,
		refreshAt = 0,
		worstEver = 0,
		timer = addTimers(client),
	}, StatsPanel)
end

-- A figure of Roblox's own, or "?" where the device doesn't report it.
local function read(format: string, get: () -> number): string
	local ok, value = pcall(get)
	return if ok then string.format(format, value) else "?"
end

function StatsPanel.update(self: StatsPanel, dt: number, source: Source)
	self.now += dt
	local timer = self.timer
	timer.code += os.clock() - timer.began
	timer.frames += 1
	table.insert(self.times, dt)
	table.insert(self.ends, self.now)
	if self.now > SETTLE then
		self.worstEver = math.max(self.worstEver, dt)
	end
	if self.now < self.refreshAt then
		return
	end
	self.refreshAt = self.now + REFRESH
	local perFrame = 1000 / timer.frames
	local spent = {}
	for _, part in PARTS do
		table.insert(spent, string.format("%s %.1f", part.name, timer.spent[part.name] * perFrame))
		timer.spent[part.name] = 0
	end
	local code = timer.code * perFrame
	local meshed = timer.meshed
	timer.code, timer.frames, timer.meshed = 0, 0, 0

	local keep = 1
	while keep < #self.ends and self.ends[keep] < self.now - WINDOW do
		keep += 1
	end
	self.times = table.move(self.times, keep, #self.times, 1, {})
	self.ends = table.move(self.ends, keep, #self.ends, 1, {})
	local sorted = table.clone(self.times)
	table.sort(sorted, function(a, b)
		return a > b
	end)
	local total = 0
	for _, t in sorted do
		total += t
	end
	-- "1 % low": the frame rate of the slowest hundredth of the frames.
	local slowCount = math.max(1, #sorted // 100)
	local slow = 0
	for i = 1, slowCount do
		slow += sorted[i]
	end

	local r, far = source.renderer, source.farTerrain
	local baked, editable = r:partCounts()
	local _, queued = r:chunkCount()
	local camera = workspace.CurrentCamera
	local view = if camera then camera.ViewportSize else Vector2.zero
	local cpu = read("%.1f", function()
		return Stats.RenderCPUFrameTime * 1000
	end)
	local gpu = read("%.1f", function()
		return Stats.RenderGPUFrameTime * 1000
	end)
	-- 0 means Roblox picks the quality.
	local quality = read("%d", function()
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel.Value
	end)
	local scene = read("%d", function()
		return Stats.SceneTriangleCount
	end)
	local draws = read("%d", function()
		return Stats.SceneDrawcallCount
	end)
	local memory = read("%.0f", function()
		return Stats:GetTotalMemoryUsageMb()
	end)
	local worldMb = source.world:memoryBytes() / 1e6
	local ping = (Players.LocalPlayer :: Player):GetNetworkPing() * 1000
	local input = if source.touch then "touch" else "keys"
	local screen = `{math.round(view.X)}x{math.round(view.Y)} {GuiService.ViewportDisplaySize.Name}`
	local baking = if r.baking then "baking ok" else "BAKING OFF"
	local lines = {
		`Dig Build Boom {VERSION}  {input}  {screen}`,
		string.format("FPS %.0f   1%% low %.0f   (last %d s)", #sorted / total, slowCount / slow, WINDOW),
		string.format("worst frame %.0f ms   since start %.0f ms", sorted[1] * 1000, self.worstEver * 1000),
		`CPU {cpu} ms   GPU {gpu} ms   quality {quality}`,
		string.format("our code %.1f ms:  %s", code, table.concat(spent, "  ", 1, 3)),
		"   " .. table.concat(spent, "  ", 4, #spent),
		string.format("detail %.0f m ahead, %.0f m behind", r.detailFront, r.detailBehind),
		string.format("baked %d   editable %d   boxes %d (%d chunks)", baked, editable, far.partCount, r.unwanted),
		string.format("refused %d   failed %d   %s", r.budgetHits, r.failures, baking),
		string.format("loading %d chunks (%d a second), %d regions", queued + r.inFlight, meshed // REFRESH, source.regionsLoading),
		string.format("triangles %dk   scene %s   draws %s", r.triangles // 1000, scene, draws),
		string.format("memory %s MB   world %.1f MB", memory, worldMb),
		string.format("ping %.0f ms   up %d:%02d", ping, self.now // 60, self.now % 60),
	}
	if r.lastError then
		table.insert(lines, string.sub(r.lastError, 1, 48))
	end
	self.label.Text = table.concat(lines, "\n")
end

return StatsPanel
