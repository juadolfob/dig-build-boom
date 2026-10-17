--!strict
-- Builds Parts from box lists (see Models) and moves them in bulk each frame.

local Models = require(script.Parent:WaitForChild("Models"))

local ModelParts = {}

export type Colours = { team: number, block: number }

export type Built = {
	parts: { BasePart },
	offsets: { CFrame },
	boxes: { Models.Box },
}

local function darken(rgb: number, f: number): number
	local r = math.floor(bit32.rshift(rgb, 16) * f)
	local g = math.floor(bit32.band(bit32.rshift(rgb, 8), 0xFF) * f)
	local b = math.floor(bit32.band(rgb, 0xFF) * f)
	return r * 65536 + g * 256 + b
end

local function colourOf(box: Models.Box, colours: Colours): Color3
	local c = box.colour
	local rgb: number
	if c == "team" then
		rgb = colours.team
	elseif c == "teamDark" then
		rgb = darken(colours.team, 0.7)
	elseif c == "block" then
		rgb = colours.block
	else
		rgb = c :: number
	end
	return Color3.fromRGB(bit32.rshift(rgb, 16), bit32.band(bit32.rshift(rgb, 8), 0xFF), bit32.band(rgb, 0xFF))
end

-- Make the parts of a model under `parent`. Sizes and offsets are meters → studs (× 2).
function ModelParts.build(boxes: { Models.Box }, colours: Colours, parent: Instance, transparency: number?): Built
	local built: Built = { parts = {}, offsets = {}, boxes = boxes }
	for _, box in boxes do
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Material = if box.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Size = Vector3.new(box.size[1] * 2, box.size[2] * 2, box.size[3] * 2)
		part.Color = colourOf(box, colours)
		part.Transparency = transparency or 0
		part.Parent = parent
		table.insert(built.parts, part)
		local offset = CFrame.new(box.pos[1] * 2, box.pos[2] * 2, box.pos[3] * 2)
		if box.pitch then
			offset *= CFrame.Angles(math.rad(box.pitch), 0, 0)
		end
		table.insert(built.offsets, offset)
	end
	return built
end

function ModelParts.recolour(built: Built, colours: Colours)
	for i, part in built.parts do
		part.Color = colourOf(built.boxes[i], colours)
	end
end

-- Append the parts and their CFrames for `frame` (the model's pivot) to the lists passed to
-- workspace:BulkMoveTo.
function ModelParts.collect(built: Built, frame: CFrame, parts: { BasePart }, cframes: { CFrame })
	for i, part in built.parts do
		table.insert(parts, part)
		table.insert(cframes, frame * built.offsets[i])
	end
end

function ModelParts.setVisible(built: Built, visible: boolean, transparency: number?)
	for _, part in built.parts do
		part.Transparency = if visible then transparency or 0 else 1
	end
end

function ModelParts.destroy(built: Built)
	for _, part in built.parts do
		part:Destroy()
	end
	table.clear(built.parts)
end

return ModelParts
