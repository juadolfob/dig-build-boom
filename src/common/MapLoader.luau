--!strict
-- Map packages stored as string values (see `world/map-format`): a JSON header, Base64(zstd)
-- regions and an overview image, decoded with Roblox's EncodingService.
--
-- The server loads the whole package from ServerStorage and publishes only the header (without
-- its region list) and the overview to `ReplicatedStorage.Map`. Players get regions from the
-- server as they need them (see `net/sync`), compressed with the same zstd.

local EncodingService = game:GetService("EncodingService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MapPackage = require(Shared:WaitForChild("MapPackage"))
local World = require(Shared:WaitForChild("World"))

local MapLoader = {}

function MapLoader.compress(payload: buffer): buffer
	return EncodingService:CompressBuffer(payload, Enum.CompressionAlgorithm.Zstd)
end

function MapLoader.decompress(data: buffer): buffer
	return EncodingService:DecompressBuffer(data, Enum.CompressionAlgorithm.Zstd)
end

local function decode(text: string): buffer
	return MapLoader.decompress(EncodingService:Base64Decode(buffer.fromstring(text)))
end

local function readPart(folder: Instance, name: string): string
	local value = folder:WaitForChild(name, 30) :: StringValue?
	assert(value, `map part {name} is missing`)
	return value.Value
end

-- The header of a package folder.
function MapLoader.header(folder: Instance): MapPackage.Header
	local value = folder:WaitForChild("header", 30) :: StringValue?
	assert(value and value:IsA("StringValue"), `map {folder.Name} has no header`)
	local header = HttpService:JSONDecode(value.Value)
	local err = MapPackage.validate(header)
	assert(err == nil, err)
	return header :: MapPackage.Header
end

-- Load the whole world (server).
function MapLoader.load(folder: Instance): (World.World, MapPackage.Header)
	local header = MapLoader.header(folder)
	local world = MapPackage.load(header, function(name)
		return readPart(folder, name)
	end, decode)
	return world, header
end

-- Publish what players need to `ReplicatedStorage.Map` (server): the header without the
-- region list, and the overview parts.
function MapLoader.publish(folder: Instance, header: MapPackage.Header)
	local out = Instance.new("Folder")
	out.Name = "Map"
	local public = table.clone(header) :: any
	public.regions = {}
	local headerValue = Instance.new("StringValue")
	headerValue.Name = "header"
	headerValue.Value = HttpService:JSONEncode(public)
	headerValue.Parent = out
	local overview = header.overview
	if overview then
		for part = 1, overview.parts do
			local name = MapPackage.overviewPartName(part)
			local value = Instance.new("StringValue")
			value.Name = name
			value.Value = readPart(folder, name)
			value.Parent = out
		end
	end
	out.Parent = ReplicatedStorage
end

-- The published map (client): header and overview, if the package has one.
function MapLoader.published(): (MapPackage.Header, MapPackage.Overview?)
	local folder = ReplicatedStorage:WaitForChild("Map")
	local header = MapLoader.header(folder)
	local overview = MapPackage.loadOverview(header, function(name)
		return readPart(folder, name)
	end, decode)
	return header, overview
end

return MapLoader
