--!strict
-- Editable-mesh budget probe. Roblox doesn't document the client's EditableMesh memory budget;
-- in a playtest of the testbed it filled up at 7–8 meshes however small they were. This
-- measures, in one playtest of a place that holds nothing else:
--   1. how many meshes fit when they are empty, chunk-sized, mid-sized and full-sized;
--   2. whether fixed-size copies (documented as using less memory) fit more;
--   3. whether a MeshPart keeps its shape after its editable mesh is destroyed (if so, the
--      budget only limits meshes being built at once).
-- Results go to the output as "[MeshProbe]" lines and on screen.
--
-- Build: rojo build scripts/mesh-probe/mesh-probe.project.json --output build/mesh-probe.rbxl
-- Then open it in Studio, turn on Game Settings → Security → Allow Mesh / Image APIs, and Play.

local AssetService = game:GetService("AssetService")
local Players = game:GetService("Players")

local lines: { string } = {}
local label: TextLabel? = nil

local function report(text: string)
	print("[MeshProbe] " .. text)
	table.insert(lines, text)
	if label then
		label.Text = table.concat(lines, "\n")
	end
end

-- Four new vertices and two triangles (four if double-sided), all in one colour.
local function addQuad(em: EditableMesh, colour: number, corners: { Vector3 }, doubleSided: boolean)
	local ids = table.create(4, 0)
	for k, p in corners do
		ids[k] = em:AddVertex(p)
	end
	local triangles = { { 1, 2, 3 }, { 1, 3, 4 } }
	if doubleSided then
		table.insert(triangles, { 3, 2, 1 })
		table.insert(triangles, { 4, 3, 1 })
	end
	for _, t in triangles do
		local face = em:AddTriangle(ids[t[1]], ids[t[2]], ids[t[3]])
		em:SetFaceColors(face, { colour, colour, colour })
	end
end

-- A flat grid of `quads` 1-stud quads with their own vertices (like the original renderer).
local function grid(quads: number): (em: EditableMesh) -> ()
	return function(em)
		local colour = em:AddColor(Color3.new(1, 1, 1), 1)
		local side = math.max(1, math.ceil(math.sqrt(quads)))
		for i = 0, quads - 1 do
			local x, z = i % side, i // side
			addQuad(em, colour, {
				Vector3.new(x, 0, z),
				Vector3.new(x, 0, z + 1),
				Vector3.new(x + 1, 0, z + 1),
				Vector3.new(x + 1, 0, z),
			}, false)
		end
	end
end

-- A 4 × 4 stud double-sided square facing the camera.
local function tile(rgb: Color3): (em: EditableMesh) -> ()
	return function(em)
		local colour = em:AddColor(rgb, 1)
		addQuad(em, colour, {
			Vector3.new(-2, -2, 0),
			Vector3.new(2, -2, 0),
			Vector3.new(2, 2, 0),
			Vector3.new(-2, 2, 0),
		}, true)
	end
end

-- A new dynamic mesh filled by `fill`, or nil and why it could not be made. A mesh that fails
-- while being filled is destroyed, so nothing leaks into the next test.
local function newMesh(fill: (em: EditableMesh) -> ()): (EditableMesh?, string)
	local okCreate, created = pcall(function()
		return AssetService:CreateEditableMesh({})
	end)
	if not okCreate then
		return nil, "CreateEditableMesh error: " .. tostring(created)
	end
	local em = created :: EditableMesh?
	if not em then
		return nil, "budget full"
	end
	-- (Returns nil so the error message types as the second result.)
	local ok, err = pcall(function(): string?
		fill(em)
		return nil
	end)
	if not ok then
		em:Destroy()
		return nil, "error while filling: " .. tostring(err)
	end
	return em, ""
end

local function makePart(em: EditableMesh): (MeshPart?, string)
	local ok, result = pcall(function()
		return AssetService:CreateMeshPartAsync(
			Content.fromObject(em),
			{ CollisionFidelity = Enum.CollisionFidelity.Box }
		)
	end)
	if not ok then
		return nil, tostring(result)
	end
	local part = result :: MeshPart
	part.Anchored = true
	part.CanCollide = false
	return part, ""
end

local function destroyAll(meshes: { EditableMesh })
	for _, em in meshes do
		em:Destroy()
	end
	table.clear(meshes)
	-- Give the engine a moment to reclaim the memory before the next test.
	task.wait(0.5)
end

-- 1. How many dynamic meshes of `quads` quads fit before the budget refuses one.
local function countMeshes(name: string, quads: number, cap: number)
	local meshes: { EditableMesh } = {}
	local stop = "stopped at the cap"
	while #meshes < cap do
		local em, why = newMesh(grid(quads))
		if not em then
			stop = why
			break
		end
		table.insert(meshes, em)
		task.wait()
	end
	report(`{name}: {#meshes} meshes of {quads * 2} triangles ({#meshes * quads * 2} in all), then {stop}`)
	destroyAll(meshes)
end

-- 2. How many fixed-size copies of `quads` quads fit. Each copy is made from a dynamic mesh
-- that is destroyed right after copying.
local function countFixedCopies(quads: number, cap: number)
	local copies: { EditableMesh } = {}
	local stop = "stopped at the cap"
	while #copies < cap do
		local src, why = newMesh(grid(quads))
		if not src then
			stop = "source mesh: " .. why
			break
		end
		local ok, result = pcall(function()
			return AssetService:CreateEditableMeshAsync(Content.fromObject(src), { FixedSize = true })
		end)
		src:Destroy()
		if not ok then
			stop = "copy error: " .. tostring(result)
			break
		end
		local copy = result :: EditableMesh?
		if not copy then
			stop = "copy refused (budget full)"
			break
		end
		table.insert(copies, copy)
		task.wait()
	end
	report(`fixed-size copies: {#copies} meshes of {quads * 2} triangles, then {stop}`)
	local first = copies[1]
	if first then
		local part, err = makePart(first)
		report(`  FixedSize = {first.FixedSize}; mesh part from a copy: {if part then "ok" else "failed: " .. err}`)
		if part then
			part:Destroy()
		end
	end
	destroyAll(copies)
end

-- 3. Make orange tiles, destroying each tile's editable mesh right after its MeshPart is made.
-- A green control tile keeps its mesh. Tiles stay on screen for a visual check.
local TILES = 24
local function destroyAfterPart()
	local control, why = newMesh(tile(Color3.fromRGB(40, 200, 60)))
	if control then
		local part, err = makePart(control)
		if part then
			part.CFrame = CFrame.new(-22, 10, 0)
			part.Parent = workspace
		else
			report("  green control tile failed: " .. err)
		end
	else
		report("  green control tile failed: " .. why)
	end
	local made, stop = 0, "all made"
	local first: MeshPart? = nil
	for i = 1, TILES do
		local em, whyTile = newMesh(tile(Color3.fromRGB(255, 140, 0)))
		if not em then
			stop = whyTile
			break
		end
		local part, err = makePart(em)
		if not part then
			em:Destroy()
			stop = "mesh part: " .. err
			break
		end
		part.CFrame = CFrame.new(((i - 1) % 6 - 2.5) * 5, 2.5 + (i - 1) // 6 * 5, 0)
		part.Parent = workspace
		em:Destroy()
		made += 1
		first = first or part
		task.wait()
	end
	report(`destroy after part: {made} of {TILES} orange tiles made, each mesh destroyed after its part; {stop}`)
	if first then
		task.wait(0.5)
		local content = first.MeshContent
		report(
			`  first orange tile after Destroy: Size {first.Size}, MeshContent {content.SourceType.Name}, object {if content.Object then "still set" else "gone"}`
		)
	end
	report("  LOOK at the screen: green = mesh kept alive; orange shown = parts keep their shape after Destroy")
end

-- Screen and camera ---------------------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.ResetOnSpawn = false
local text = Instance.new("TextLabel")
text.BackgroundColor3 = Color3.new(0, 0, 0)
text.BackgroundTransparency = 0.3
text.TextColor3 = Color3.new(1, 1, 1)
text.Font = Enum.Font.Code
text.TextSize = 14
text.TextWrapped = true
text.TextXAlignment = Enum.TextXAlignment.Left
text.TextYAlignment = Enum.TextYAlignment.Top
text.Position = UDim2.fromOffset(10, 10)
text.Size = UDim2.new(0.7, 0, 0.45, 0)
text.Parent = gui
gui.Parent = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
label = text

local camera = workspace.CurrentCamera
camera.CameraType = Enum.CameraType.Scriptable
camera.CFrame = CFrame.lookAt(Vector3.new(0, 10, 45), Vector3.new(0, 10, 0))

if not game:IsLoaded() then
	game.Loaded:Wait()
end
task.wait(1)
report("started; this takes up to a minute")
countMeshes("empty", 0, 200)
countMeshes("chunk-sized", 250, 200)
countMeshes("mid-sized", 2500, 100)
countMeshes("full-sized", 9900, 40)
countFixedCopies(250, 100)
countFixedCopies(9900, 40)
destroyAfterPart()
report("done")
