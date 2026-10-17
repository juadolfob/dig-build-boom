--!strict
--!native
-- Loading a Roblox map package (see `world/map-format`): a JSON header and 64 m × 64 m
-- regions of 1 m cells. Decompression is passed in by the caller (EncodingService in Roblox,
-- Lune's serde in tests), so this module stays pure.

local World = require("./World")
local Block = require("./Block")

local MapPackage = {}

MapPackage.FORMAT = "webspades-map-package"
MapPackage.VERSION = 1

export type Area = { min: { number }, max: { number } }
export type Spawn = { team: number, areas: { { { number } } } }
export type RegionEntry = { x: number, y: number, parts: number, bytes: number }
export type Header = {
	format: string,
	version: number,
	name: string,
	author: string,
	description: string,
	fogColour: number,
	size: { number },
	waterLevel: number?,
	regionCells: number,
	spawns: { Spawn },
	regions: { RegionEntry },
}

-- Check a decoded header. Returns an error message for unusable headers.
function MapPackage.validate(header: any): string?
	if type(header) ~= "table" or header.format ~= MapPackage.FORMAT then
		return "not a WebSpades map package"
	end
	if type(header.version) ~= "number" or header.version > MapPackage.VERSION then
		return `map package version {header.version} is newer than this game supports ({MapPackage.VERSION})`
	end
	if type(header.size) ~= "table" or #header.size ~= 3 then
		return "map package has no size"
	end
	return nil
end

-- An empty world with the header's size and water level.
function MapPackage.newWorld(header: Header): World.World
	local world = World.new(header.size[1], header.size[2], header.size[3])
	world.waterLevel = header.waterLevel
	return world
end

-- Name of the stored text value for part `part` (1-based) of a region.
function MapPackage.partName(entry: RegionEntry, part: number): string
	return `r_{entry.x}_{entry.y}_{part}`
end

-- Copy one decompressed region payload into the world.
function MapPackage.loadRegion(world: World.World, header: Header, entry: RegionEntry, payload: buffer)
	local size = header.regionCells
	local x0, y0 = entry.x * size, entry.y * size
	local w = math.min(size, world.cellsX - x0)
	local d = math.min(size, world.cellsY - y0)
	local rowBytes = w * 4
	local expected = w * d * world.cellsZ * 4
	assert(buffer.len(payload) >= expected + 4, `region {entry.x},{entry.y} is truncated`)

	local cells = world.cells
	local cellsX, cellsY = world.cellsX, world.cellsY
	local src = 0
	for z = 0, world.cellsZ - 1 do
		for y = y0, y0 + d - 1 do
			buffer.copy(cells, (x0 + cellsX * (y + cellsY * z)) * 4, payload, src, rowBytes)
			src += rowBytes
		end
	end

	local splits = buffer.readu32(payload, src)
	src += 4
	for _ = 1, splits do
		local index = buffer.readu32(payload, src)
		local lx = index % w
		local ly = (index // w) % d
		local lz = index // (w * d)
		local slot = world:allocSplit()
		buffer.copy(world.splits, slot * 32, payload, src + 4, 32)
		buffer.writeu32(cells, ((x0 + lx) + cellsX * ((y0 + ly) + cellsY * lz)) * 4, Block.SPLIT + slot)
		src += 36
	end
end

-- Load a whole package. `readPart(name)` returns the stored text for a part name;
-- `decode(text)` turns joined Base64 text into the decompressed payload buffer.
function MapPackage.load(
	header: Header,
	readPart: (name: string) -> string,
	decode: (text: string) -> buffer
): World.World
	local err = MapPackage.validate(header)
	assert(err == nil, err)
	local world = MapPackage.newWorld(header)
	for _, entry in header.regions do
		local parts = table.create(entry.parts)
		for part = 1, entry.parts do
			parts[part] = readPart(MapPackage.partName(entry, part))
		end
		MapPackage.loadRegion(world, header, entry, decode(table.concat(parts)))
	end
	return world
end

-- Spawn areas of a team as {min, max} pairs in meters.
function MapPackage.spawnAreas(header: Header, team: number): { { { number } } }
	for _, spawn in header.spawns do
		if spawn.team == team then
			return spawn.areas
		end
	end
	return {}
end

return MapPackage
