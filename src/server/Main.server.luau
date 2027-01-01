--!strict
-- Server entry point: loads the map, creates the remotes, runs the match at 60 Hz and
-- connects Roblox players to it (see `server/hosting`, `net/protocol`). Players stream map
-- regions from the match (see `net/sync`).

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Common = ReplicatedStorage:WaitForChild("Common")
local Match = require(Shared:WaitForChild("Match"))
local Protocol = require(Shared:WaitForChild("Protocol"))
local MapLoader = require(Common:WaitForChild("MapLoader"))
local GameConfig = require(script.Parent:WaitForChild("GameConfig"))

local TICK = 1 / 60

-- Remotes -------------------------------------------------------------------------------

local net = Instance.new("Folder")
net.Name = "Net"
local inputRemote = Instance.new("UnreliableRemoteEvent")
inputRemote.Name = "Input"
inputRemote.Parent = net
local stateRemote = Instance.new("UnreliableRemoteEvent")
stateRemote.Name = "State"
stateRemote.Parent = net
local eventRemote = Instance.new("RemoteEvent")
eventRemote.Name = "Event"
eventRemote.Parent = net

-- Map -------------------------------------------------------------------------------------

local maps = ServerStorage:WaitForChild("Maps")
local source = maps:FindFirstChild(GameConfig.map)
if not source then
	warn(`map "{GameConfig.map}" is not bundled; loading the test map`)
	source = maps:WaitForChild("testbed")
end
local started = os.clock()
local world, header = MapLoader.load(source :: Instance)
if #header.spawns == 0 then
	header.spawns = GameConfig.spawnAreas[(source :: Instance).Name] or {}
end
local uniform, layered, dense = world:chunkStats()
print(
	string.format(
		"loaded map %s in %.2f s: %.1f MB, %d dense, %d layered and %d uniform chunks",
		header.name,
		os.clock() - started,
		world:memoryBytes() / 1e6,
		dense,
		layered,
		uniform
	)
)
-- Players get the header and overview here, and regions from the match as they need them.
MapLoader.publish(source :: Instance, header)

-- Match -----------------------------------------------------------------------------------

local byId: { [number]: Player } = {}
local idOf: { [Player]: number } = {}

local match = Match.new(world, header, {
	mapName = header.name,
	fogColour = GameConfig.fogColour or header.fogColour,
	compress = MapLoader.compress,
}, {
	state = function(pid, buf)
		local player = byId[pid]
		if player then
			stateRemote:FireClient(player, buf)
		end
	end,
	event = function(pid, buf)
		local player = byId[pid]
		if player then
			eventRemote:FireClient(player, buf)
		end
	end,
})

net.Parent = ReplicatedStorage

-- Settings, saved per account ----------------------------------------------------------

local settingsStore: DataStore? = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore("Settings")
	end)
	if ok then
		settingsStore = store
	else
		warn("settings storage unavailable: " .. tostring(store))
	end
end
local lastSave: { [Player]: number } = {}

local function sendSettings(player: Player)
	local json = ""
	local ok = false
	if settingsStore then
		ok = pcall(function()
			json = (settingsStore :: DataStore):GetAsync(tostring(player.UserId)) or ""
		end)
	end
	local pid = idOf[player]
	if pid then
		eventRemote:FireClient(
			player,
			Protocol.message(Protocol.SV_SETTINGS, function(w)
				Protocol.bool(w, ok)
				Protocol.str(w, json)
			end)
		)
	end
end

local function saveSettings(player: Player, json: string)
	if not settingsStore or #json > 8000 then
		return
	end
	local now = os.clock()
	if lastSave[player] and now - lastSave[player] < 6 then
		return
	end
	lastSave[player] = now
	task.spawn(function()
		local ok = pcall(function()
			(settingsStore :: DataStore):SetAsync(tostring(player.UserId), json)
		end)
		if not ok and idOf[player] then
			match:notify(idOf[player], "Your settings could not be saved")
		end
	end)
end

-- Players ---------------------------------------------------------------------------------

local strikes: { [Player]: { number } } = {}

local function strike(player: Player)
	local list = strikes[player] or {}
	strikes[player] = list
	local now = os.clock()
	table.insert(list, now)
	while list[1] and now - list[1] > GameConfig.malformedWindow do
		table.remove(list, 1)
	end
	if #list >= GameConfig.maxMalformed then
		player:Kick("Too many invalid messages")
	end
end

local function freeId(): number?
	for id = 1, 254 do
		if not byId[id] then
			return id
		end
	end
	return nil
end

-- Display name, with the username added when another player shares the display name.
local function nameOf(player: Player): string
	for other in idOf do
		if other ~= player and other.DisplayName == player.DisplayName then
			return `{player.DisplayName} (@{player.Name})`
		end
	end
	return player.DisplayName
end

local function godAllowed(player: Player): boolean
	return RunService:IsStudio() or table.find(GameConfig.developers, player.UserId) ~= nil
end

local function onPlayerAdded(player: Player)
	local pid = freeId()
	if not pid then
		player:Kick("Server is full")
		return
	end
	byId[pid] = player
	idOf[player] = pid
	match:join(pid, nameOf(player), godAllowed(player))
	if GameConfig.godModeInStudio and RunService:IsStudio() then
		match:setGod(match.players[pid], true)
	end
	-- Both players sharing a display name are shown with their usernames.
	for other, otherId in idOf do
		if other ~= player and other.DisplayName == player.DisplayName then
			match:rename(otherId, nameOf(other))
		end
	end
	task.spawn(sendSettings, player)
end

local function onPlayerRemoving(player: Player)
	local pid = idOf[player]
	if pid then
		match:leave(pid)
		byId[pid] = nil
		idOf[player] = nil
	end
	strikes[player] = nil
	lastSave[player] = nil
end

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

local function onMessage(player: Player, buf: unknown)
	local pid = idOf[player]
	if not pid then
		return
	end
	if typeof(buf) ~= "buffer" then
		strike(player)
		return
	end
	local b = buf :: buffer
	if buffer.len(b) > 0 and buffer.readu8(b, 0) == Protocol.CL_SAVE_SETTINGS then
		local ok, json = pcall(function()
			local r = Protocol.reader(b)
			Protocol.ru8(r)
			return Protocol.rstr(r)
		end)
		if ok then
			saveSettings(player, json)
		else
			strike(player)
		end
		return
	end
	if not match:receive(pid, b) then
		strike(player)
	end
end

inputRemote.OnServerEvent:Connect(onMessage)
eventRemote.OnServerEvent:Connect(onMessage)

-- Fixed 60 Hz loop --------------------------------------------------------------------------

local accumulator = 0
RunService.Heartbeat:Connect(function(dt)
	accumulator = math.min(accumulator + dt, TICK * 8)
	while accumulator >= TICK do
		accumulator -= TICK
		match:step()
	end
end)
