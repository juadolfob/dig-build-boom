--!strict
-- Client entry point: gets the map header, then each frame samples input at a fixed 60 Hz for
-- the predicted session, and draws the world (streamed in by region around the player),
-- players, first-person tool, effects and HUD.

local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Match = require(Shared:WaitForChild("Match"))
local Movement = require(Shared:WaitForChild("Movement"))
local PlayerSim = require(Shared:WaitForChild("PlayerSim"))
local Protocol = require(Shared:WaitForChild("Protocol"))
local Ray = require(Shared:WaitForChild("Ray"))
local Session = require(Shared:WaitForChild("Session"))
local Tools = require(Shared:WaitForChild("Tools"))
local Common = ReplicatedStorage:WaitForChild("Common")
local MapLoader = require(Common:WaitForChild("MapLoader"))
local Units = require(Common:WaitForChild("Units"))

local CameraRig = require(script.Parent:WaitForChild("CameraRig"))
local Characters = require(script.Parent:WaitForChild("Characters"))
local Controls = require(script.Parent:WaitForChild("Controls"))
local Effects = require(script.Parent:WaitForChild("Effects"))
local FallingBlocks = require(script.Parent:WaitForChild("FallingBlocks"))
local FarTerrain = require(script.Parent:WaitForChild("FarTerrain"))
local Hud = require(script.Parent:WaitForChild("Hud"))
local Renderer = require(script.Parent:WaitForChild("Renderer"))
local Settings = require(script.Parent:WaitForChild("Settings"))
local TouchControls = require(script.Parent:WaitForChild("TouchControls"))
local ViewModel = require(script.Parent:WaitForChild("ViewModel"))

local TICK = 1 / 60
local P = PlayerSim.PARAMS

for _, core in { Enum.CoreGuiType.PlayerList, Enum.CoreGuiType.Health, Enum.CoreGuiType.Backpack } do
	pcall(function()
		StarterGui:SetCoreGuiEnabled(core, false)
	end)
end

-- Network ---------------------------------------------------------------------------------

local net = ReplicatedStorage:WaitForChild("Net")
local inputRemote = net:WaitForChild("Input") :: UnreliableRemoteEvent
local stateRemote = net:WaitForChild("State") :: UnreliableRemoteEvent
local eventRemote = net:WaitForChild("Event") :: RemoteEvent

local session = Session.new({
	event = function(buf)
		eventRemote:FireServer(buf)
	end,
	input = function(buf)
		inputRemote:FireServer(buf)
	end,
}, MapLoader.decompress)

local function receive(buf: unknown)
	if typeof(buf) ~= "buffer" then
		return
	end
	local message = buf :: buffer
	local ok, err = pcall(function()
		session:receive(message)
	end)
	if not ok then
		warn("bad message from the server: " .. tostring(err))
	end
end
stateRemote.OnClientEvent:Connect(receive)
eventRemote.OnClientEvent:Connect(receive)

-- Settings, controls and HUD -------------------------------------------------------------

local settings = Settings.defaults()
local controls = Controls.new(settings)
local selectedTool = Tools.GUN
local showTeamMenu, showWeaponMenu = false, false
local saveAt = 0
local settingsLoaded = false

local function save()
	saveAt = os.clock() + 2
end

local hud: Hud.Hud
hud = Hud.new(settings, {
	chooseTeam = function(team)
		session:chooseTeam(team)
		showTeamMenu = false
	end,
	chooseWeapon = function(weapon)
		session:chooseWeapon(weapon)
		showWeaponMenu = false
	end,
	setGod = function(on)
		session:setGod(on)
	end,
	setThirdPerson = function(on)
		settings.thirdPerson = on
		save()
	end,
	settingsChanged = save,
	rebind = function(action)
		controls.capture = function(key)
			settings.bindings[action] = key
			hud:buildMenu()
			save()
		end
	end,
	menuClosed = function() end,
	openTeams = function()
		showTeamMenu = true
	end,
	openWeapons = function()
		showWeaponMenu = true
	end,
})
hud:connectGod(function()
	return session.tools.god
end)
local touchControls = TouchControls.new(controls, {
	pickColour = function(row, col)
		session:setColour(hud:selectPalette(row, col))
	end,
	changed = function(active)
		hud:setTouch(active)
	end,
})

-- The phone test build adds a panel with the figures we need from a device (`src/testbuild`);
-- the normal build doesn't contain it.
local testBuild = ReplicatedFirst:FindFirstChild("TestBuild")
local statsPanel = nil
if testBuild then
	statsPanel = (require :: any)(testBuild:WaitForChild("StatsPanel")).new(touchControls, script.Parent)
end

-- Map -------------------------------------------------------------------------------------

local camera = workspace.CurrentCamera
hud:setLoading("Loading map…")
local header = MapLoader.published()
-- Regions around the spawn stream in from the server from here on.
session:setMap(header)
local world = assert(session.world)
hud:setLoading(nil)

local renderer = Renderer.new(world, function(x, y, z)
	return session:damageAt(x, y, z)
end, function(rx, ry)
	return session:isRegionLoaded(rx, ry)
end)
local effects = Effects.new()
local falling = FallingBlocks.new()
local farTerrain = FarTerrain.new(world, function(rx, ry)
	return session:isRegionLoaded(rx, ry)
end)
-- Last horizontal facing of the camera (sim axes), kept when it looks straight up or down.
local facingX, facingY = 1, 0
local viewModel = ViewModel.new(camera)
local characters = Characters.new(Match.TEAM_COLOURS)

-- Local animation timers (seconds of session time).
local raisedAt, lastShotAt, lastSwingAt = 0, -10, -10
local swingKind: string? = nil
local lastTool = Tools.GUN
local wasAlive = false
local accumulator = 0
local tickCount = 0
local fpsFrames, fpsTime, fps = 0, 0, 0

local function myTeamColour(): number
	return Match.TEAM_COLOURS[session.team] or 0x808080
end

-- Players per team, without those who are still choosing.
local function teamCounts(): { number }
	local counts = { 0, 0 }
	for id, r in session.remotes do
		if id ~= session.myId and r.chosen then
			counts[r.team + 1] += 1
		end
	end
	if session.chosen then
		counts[session.team + 1] += 1
	end
	return counts
end

-- The team screen: on joining until a team is chosen, and whenever the player opens it. The
-- other screens go over it.
local function teamScreen(): boolean
	return (showTeamMenu or not session.chosen) and not showWeaponMenu and not hud:menuOpen()
end

-- Player boxes for the placement preview.
local function livingBoxes(): { { number } }
	local boxes = {}
	if session.life == "alive" then
		local b = session.body
		local h = Movement.height(b, P)
		table.insert(boxes, { b.x - P.halfWidth, b.y - P.halfWidth, b.z, b.x + P.halfWidth, b.y + P.halfWidth, b.z + h })
	end
	for id, r in session.remotes do
		local s = r.shown
		if id ~= session.myId and r.alive and s then
			local h = if bit32.band(s.flags, Protocol.P_CROUCHED) ~= 0 then P.crouchedHeight else P.standingHeight
			table.insert(boxes, { s.x - P.halfWidth, s.y - P.halfWidth, s.z, s.x + P.halfWidth, s.y + P.halfWidth, s.z + h })
		end
	end
	return boxes
end

local function handleKeys()
	if controls:take("menu") then
		hud:toggleMenu()
	end
	if controls:take("teamMenu") then
		showTeamMenu = not showTeamMenu
		showWeaponMenu = false
	end
	if controls:take("weaponMenu") then
		showWeaponMenu = not showWeaponMenu
		showTeamMenu = false
	end
	if controls:take("thirdPerson") then
		settings.thirdPerson = not settings.thirdPerson
		hud:buildMenu()
		save()
	end
	if controls:take("debug") then
		settings.debug = not settings.debug
		hud:buildMenu()
		save()
	end
	if controls:take("god") and session.godAllowed then
		session:setGod(not session.tools.god)
	end
	if controls:take("war") and session.godAllowed then
		session:setWar(not session.war)
	end
	local toolKeys: { [string]: number } =
		{ spade = Tools.SPADE, blocks = Tools.BLOCK, gun = Tools.GUN, grenades = Tools.GRENADE }
	for action, tool in toolKeys do
		if controls:take(action) then
			if session.life == "alive" then
				selectedTool = tool
			elseif tool <= Tools.GUN then
				-- While dead, 1–3 choose the weapon for the next life (AoS).
				session:chooseWeapon(tool)
			end
		end
	end
	if controls.wheel ~= 0 and session.life == "alive" then
		local step = if controls.wheel > 0 then -1 else 1
		selectedTool = (selectedTool + step) % Tools.COUNT
		controls.wheel = 0
	end
	local moves: { [string]: { number } } =
		{ paletteLeft = { 0, -1 }, paletteRight = { 0, 1 }, paletteUp = { -1, 0 }, paletteDown = { 1, 0 } }
	for action, d in moves do
		if controls:take(action) then
			session:setColour(hud:movePalette(d[1], d[2]))
		end
	end
	if controls:take("pickColour") and session.life == "alive" then
		session:pickColour()
	end
	if controls:take("palette") then
		touchControls:togglePalette()
	end
end

local function applySettingsFromServer()
	local s = session.settings
	if settingsLoaded or not s then
		return
	end
	settingsLoaded = true
	local loaded = Settings.decode(s.json)
	settings.sensitivity, settings.fov = loaded.sensitivity, loaded.fov
	settings.touchSensitivity = loaded.touchSensitivity
	settings.thirdPerson, settings.debug = loaded.thirdPerson, loaded.debug
	settings.bindings = loaded.bindings
	hud:buildMenu()
	if not s.ok then
		table.insert(session.messages, { text = "Your settings could not be loaded; using defaults", at = session.now })
	end
end

local function frame(dt: number)
	applySettingsFromServer()
	controls.uiOpen = hud:menuOpen() or teamScreen() or showWeaponMenu or controls.capture ~= nil
	touchControls:poll()
	controls:update()
	handleKeys()

	-- Fixed 60 Hz input and prediction.
	accumulator = math.min(accumulator + dt, TICK * 8)
	while accumulator >= TICK do
		accumulator -= TICK
		local f = controls:frame(selectedTool)
		local _, action = session:fixedTick(f)
		if action then
			if action.kind == "fire" then
				lastShotAt = session.now
			elseif action.kind == "spadeCube" or action.kind == "spadeCarve" then
				lastSwingAt = session.now
				swingKind = action.kind
			elseif action.kind == "place" or action.kind == "grenade" then
				raisedAt = session.now
			end
		end
		session:stepGrenades()
		tickCount += 1
		if tickCount % 2 == 0 then
			session:sendInputs()
		end
	end
	local recoilPitch, recoilYaw = session:takeRecoil()
	controls:kick(recoilPitch, recoilYaw)
	session:update(dt)

	local alive = session.life == "alive"
	if alive and not wasAlive then
		selectedTool = Tools.GUN
		raisedAt = session.now
	end
	wasAlive = alive
	if session.tools.tool ~= lastTool then
		lastTool = session.tools.tool
		raisedAt = session.now
	end

	-- World changes → meshes.
	local loadedRegions, unloadedRegions = session:takeRegionEvents()
	for _, r in loadedRegions do
		renderer:regionLoaded(r[1], r[2])
		farTerrain:regionLoaded(r[1], r[2])
	end
	for _, r in unloadedRegions do
		renderer:regionUnloaded(r[1], r[2])
		farTerrain:regionUnloaded(r[1], r[2])
	end
	for _, c in session:takeChangedBlocks() do
		renderer:setDamagedCell(c[1], c[2], c[3], session:damageAt(c[1], c[2], c[3]) > 0)
		farTerrain:markBlock(c[1], c[2])
	end
	hud:setLoading(if alive and not session:nearbyLoaded() then "Loading the area…" else nil)

	-- Camera.
	-- Between the last two 60 Hz steps, so motion stays smooth at any frame rate.
	local dx, dy, dz = session:drawPosition(accumulator / TICK)
	local tool = session.tools.tool
	local aiming = alive and tool == Tools.GUN and controls.held.secondary == true and not controls.held.sprint
	local view: CameraRig.View? = nil
	if session.life ~= "waiting" then
		view = CameraRig.update(
			camera,
			world,
			session.body,
			dx,
			dy,
			dz,
			controls.yaw,
			controls.pitch,
			settings.thirdPerson,
			aiming,
			settings.fov,
			dt
		)
	else
		local focus = session:focusPoints()[1]
		CameraRig.overview(camera, world, session.now, focus and focus[1], focus and focus[2])
	end
	local camX, camY = Units.fromRoblox(camera.CFrame.Position)
	for _, collapse in session:takeCollapses() do
		falling:add(world, collapse, camX, camY)
	end
	falling:update(dt)
	local look = camera.CFrame.LookVector
	local flat = math.sqrt(look.X * look.X + look.Z * look.Z)
	if flat > 0.05 then
		facingX, facingY = look.X / flat, -look.Z / flat
	end
	renderer:update(camX, camY, facingX, facingY)
	farTerrain:update(camX, camY, function(cx, cy)
		return renderer:columnDetailed(cx, cy)
	end)
	effects:fog(session.fogColour, camera.CFrame.Position)

	-- First-person tool.
	local firstPerson = alive and not settings.thirdPerson
	local spec = Tools.WEAPONS[session.tools.weapon]
	viewModel:update({
		camera = camera.CFrame,
		visible = firstPerson,
		tool = tool,
		weapon = session.tools.weapon,
		blockColour = session.tools.colour,
		teamColour = myTeamColour(),
		speed = Movement.horizontalSpeed(session.body),
		grounded = session.body.grounded,
		sprinting = PlayerSim.running(session.body, {
			forward = controls.held.forward == true,
			back = controls.held.back == true,
			left = controls.held.left == true,
			right = controls.held.right == true,
			sprint = controls.held.sprint == true,
			sneak = controls.held.sneak == true,
			aim = tool == Tools.GUN and controls.held.secondary == true,
		} :: any),
		aiming = aiming,
		sinceRaise = session.now - raisedAt,
		sinceShot = session.now - lastShotAt,
		shotInterval = spec.interval / 60,
		magazine = session.tools.magazine,
		sinceSwing = session.now - lastSwingAt,
		swingKind = swingKind,
		cooking = if session.tools.pinAt then (session.nextSeq - 1 - (session.tools.pinAt :: number)) / 60 else nil,
		now = session.now,
	}, dt)

	-- Players.
	local parts, cframes = {}, {}
	for id, r in session.remotes do
		local s = r.shown
		if id ~= session.myId and s then
			characters:draw(id, {
				x = s.x,
				y = s.y,
				z = s.z,
				yaw = s.yaw,
				pitch = s.pitch,
				vx = s.vx,
				vy = s.vy,
				flags = s.flags,
				tool = s.tool,
				weapon = r.weapon,
				colour = r.colour,
				team = r.team,
				alive = r.alive,
				god = r.god,
				name = r.name,
				showName = r.team == session.team,
				climb = nil,
			}, dt, parts, cframes)
		end
	end
	if settings.thirdPerson and session.life ~= "waiting" and session.myId then
		local b = session.body
		local flags = (if b.crouched then Protocol.P_CROUCHED else 0)
			+ (if b.grounded then Protocol.P_GROUNDED else 0)
			+ (if controls.held.sprint and not b.crouched then Protocol.P_SPRINT else 0)
			+ (if b.hang then Protocol.P_HANG else 0)
			+ (if b.climb then Protocol.P_CLIMB else 0)
			+ (if controls.held.primary then Protocol.P_PRIMARY else 0)
		local climb = b.climb
		characters:draw(session.myId :: number, {
			x = dx,
			y = dy,
			z = dz,
			yaw = controls.yaw,
			pitch = controls.pitch,
			vx = b.vx,
			vy = b.vy,
			flags = flags,
			tool = tool,
			weapon = session.tools.weapon,
			colour = session.tools.colour,
			team = session.team,
			alive = alive,
			god = session.tools.god,
			name = "",
			showName = false,
			climb = if climb then climb.t / P.ledgeClimbTicks else nil,
		}, dt, parts, cframes)
	end
	workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	characters:finish(function(id)
		return session.remotes[id] ~= nil or id == session.myId
	end)

	-- Effects: tracers, explosions, grenades, previews.
	for _, shot in session.shots do
		local from = if shot.shooter == session.myId and firstPerson then viewModel:muzzle(camera.CFrame) else nil
		for _, d in shot.directions do
			effects:tracer(world, shot.origin, d, from, session.now)
		end
	end
	table.clear(session.shots)
	for _, e in session.explosions do
		effects:explosion(e.x, e.y, e.z, session.now)
	end
	table.clear(session.explosions)
	effects:showGrenades(session.grenades)
	if alive and view then
		local v = view :: CameraRig.View
		local vx, vy, vz = Ray.viewDirection(controls.yaw, controls.pitch)
		if tool == Tools.BLOCK then
			local fine = controls:fine()
			local cells, refused =
				Effects.placementPreview(world, v.eye, { vx, vy, vz }, fine, session.tools.blocks, livingBoxes())
			effects:ghostBlock(cells, session.tools.colour, refused)
		else
			effects:ghostBlock({}, 0, false)
		end
		if tool == Tools.SPADE then
			effects:spadePreview(Ray.castBlocks(world, v.eye[1], v.eye[2], v.eye[3], vx, vy, vz, Tools.SPADE_REACH))
		else
			effects:spadePreview(nil)
		end
	else
		effects:ghostBlock({}, 0, false)
		effects:spadePreview(nil)
	end
	effects:update(dt, session.now)

	-- Crosshair: in third person it marks where the eye ray hits.
	local crosshair: Vector2? = nil
	if view and view.thirdPerson then
		local vx, vy, vz = Ray.viewDirection(controls.yaw, controls.pitch)
		local e = view.eye
		local hit = Ray.castBlocks(world, e[1], e[2], e[3], vx, vy, vz, Tools.BULLET_RANGE)
		local d = if hit then hit.distance else 60
		local point = Units.toRoblox(e[1] + vx * d, e[2] + vy * d, e[3] + vz * d)
		local screen, onScreen = camera:WorldToViewportPoint(point)
		if onScreen then
			crosshair = Vector2.new(screen.X, screen.Y)
		end
	end

	-- HUD.
	fpsFrames += 1
	fpsTime += dt
	if fpsTime >= 0.5 then
		fps = fpsFrames / fpsTime
		fpsFrames, fpsTime = 0, 0
	end
	local feed = {}
	for _, k in session.killFeed do
		local killer = if k.killer then session:playerName(k.killer) else nil
		local victim = session:playerName(k.victim)
		if k.killer == session.myId then
			killer = "You"
		end
		if k.victim == session.myId then
			victim = "you"
		end
		local team = if k.killer and session.remotes[k.killer] then session.remotes[k.killer].team else session.remotes[k.victim] and session.remotes[k.victim].team or 0
		table.insert(feed, { text = Hud.killText(killer, victim, k.cause, k.weapon), colour = Units.colour(Match.TEAM_COLOURS[team] or 0xFFFFFF) })
	end
	local messages = {}
	for _, m in session.messages do
		table.insert(messages, m.text)
	end
	local debugText: string? = nil
	if settings.debug then
		local loaded, queued, parked = renderer:chunkCount()
		local ping = (Players.LocalPlayer :: Player):GetNetworkPing() * 1000
		local budget = string.format(
			"detail to %d m ahead, %d m behind; %d chunks as boxes (%d parts); %s; capacity %dk, budget full %d×",
			math.floor(renderer.detailFront),
			math.floor(renderer.detailBehind),
			renderer.unwanted,
			farTerrain.partCount,
			if renderer.baking then "baking" else "baking off",
			renderer.capacity // 1000,
			renderer.budgetHits
		)
		debugText = string.format(
			"%d fps  ping %d ms\nchunks %d (+%d queued, %d building, %d parked)  tris %dk (%dk editable in %d meshes)  view %d m\n%s\nmesh failures %d %s\nworld %.1f MB, %d split cells, %d regions (+%d loading)\npos %.2f %.2f %.2f  correction %.3f m\nseq %d  pending %d",
			math.floor(fps + 0.5),
			math.floor(ping + 0.5),
			loaded,
			queued,
			renderer.inFlight,
			parked,
			renderer.triangles // 1000,
			renderer.editableTriangles // 1000,
			renderer.meshCount,
			Renderer.VIEW_DISTANCE,
			budget,
			renderer.failures,
			renderer.lastError or "",
			world:memoryBytes() / 1e6,
			world:splitCount(),
			session:loadedRegionCount(),
			session.inflightCount,
			session.body.x,
			session.body.y,
			session.body.z,
			session.lastCorrection,
			session.nextSeq,
			#session.pending
		)
	end
	hud:setGodAvailable(session.godAllowed, session.tools.god)
	hud:update({
		alive = alive,
		waiting = session.life == "waiting",
		choosing = not session.chosen,
		health = session.health,
		tool = tool,
		weapon = session.tools.weapon,
		magazine = session.tools.magazine,
		reserve = session.tools.reserve,
		reloading = session.tools.reload ~= nil,
		blocks = session.tools.blocks,
		grenades = session.tools.grenades,
		colour = session.tools.colour,
		god = session.tools.god,
		war = session.war,
		respawnIn = session:respawnIn(),
		damageFlash = session.damageFlash,
		killFeed = feed,
		messages = messages,
		crosshair = crosshair,
		showTeamMenu = teamScreen(),
		teamCounts = teamCounts(),
		showWeaponMenu = showWeaponMenu,
		debugText = debugText,
	})
	touchControls:update({
		alive = alive,
		tool = selectedTool,
		weapon = session.nextWeapon,
		colour = session.tools.colour,
		hidden = controls.uiOpen or session.life == "waiting",
	})
	if statsPanel then
		statsPanel:update(dt, {
			renderer = renderer,
			farTerrain = farTerrain,
			world = world,
			regionsLoading = session.inflightCount,
			touch = controls.touch ~= nil,
		})
	end

	if saveAt > 0 and os.clock() >= saveAt then
		saveAt = 0
		session:saveSettings(Settings.encode(settings))
	end
end

RunService:BindToRenderStep("WebSpades", Enum.RenderPriority.Camera.Value + 1, frame)
print(`Dig Build Boom: joined, map {header.name}`)
