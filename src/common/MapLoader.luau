--!strict
-- Loading a map package stored as string values (see `world/map-format`): JSON header and
-- Base64(zstd) regions, decoded with Roblox's EncodingService.

local EncodingService = game:GetService("EncodingService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapPackage = require(Shared:WaitForChild("MapPackage"))
local World = require(Shared:WaitForChild("World"))

local MapLoader = {}

-- The header of a package folder.
function MapLoader.header(folder: Instance): MapPackage.Header
	local value = folder:FindFirstChild("header") :: StringValue?
	assert(value and value:IsA("StringValue"), `map {folder.Name} has no header`)
	local header = HttpService:JSONDecode(value.Value)
	local err = MapPackage.validate(header)
	assert(err == nil, err)
	return header :: MapPackage.Header
end

local function decode(text: string): buffer
	local compressed = EncodingService:Base64Decode(buffer.fromstring(text))
	return EncodingService:DecompressBuffer(compressed, Enum.CompressionAlgorithm.Zstd)
end

local function readPart(folder: Instance, name: string): string
	local value = folder:WaitForChild(name, 30) :: StringValue?
	assert(value, `map region {name} is missing`)
	return value.Value
end

-- Load the whole world at once (server).
function MapLoader.load(folder: Instance): (World.World, MapPackage.Header)
	local header = MapLoader.header(folder)
	local world = MapPackage.load(header, function(name)
		return readPart(folder, name)
	end, decode)
	return world, header
end

-- Load region by region, yielding between regions and reporting progress (client).
function MapLoader.loadGradually(
	folder: Instance,
	progress: (done: number, total: number) -> ()
): (World.World, MapPackage.Header)
	local header = MapLoader.header(folder)
	local world = MapPackage.newWorld(header)
	local total = #header.regions
	for i, entry in header.regions do
		local parts = table.create(entry.parts)
		for part = 1, entry.parts do
			parts[part] = readPart(folder, MapPackage.partName(entry, part))
		end
		MapPackage.loadRegion(world, header, entry, decode(table.concat(parts)))
		progress(i, total)
		task.wait()
	end
	return world, header
end

return MapLoader
