--!strict
--!native
-- Map packages, version 2 (see `world/map-format`), and the region encoding the server streams
-- to players (see `net/sync`). A region is 4 × 4 chunk columns (64 m × 64 m) over the full
-- height, chunks in z, y, x order, each written in the same encoding the world uses in memory:
--
--   u8 tag = 0 (uniform): u32 value
--   u8 tag = 2 (layered): 16 × u32 layer values
--   u8 tag = 1 (dense):   u32 default colour (0xFFFFFFFF none), u8[1024] kinds,
--                         u16 n, n × (u16 cell, u8 r, u8 g, u8 b),
--                         u16 s, s × (u16 cell, 8 × u32 block values)
--
-- So loading a dense chunk is two buffer copies, with no loop over its cells. Decompression is
-- passed in by the caller (EncodingService in Roblox, Lune's serde in tests).

local World = require("./World")

local MapPackage = {}

MapPackage.FORMAT = "webspades-map-package"
MapPackage.VERSION = 2

local TAG_UNIFORM, TAG_DENSE, TAG_LAYERED = 0, 1, 2
local NO_DEFAULT = 0xFFFFFFFF

local readu8, writeu8 = buffer.readu8, buffer.writeu8
local readu16, writeu16 = buffer.readu16, buffer.writeu16
local readu32, writeu32 = buffer.readu32, buffer.writeu32

export type Area = { min: { number }, max: { number } }
export type Spawn = { team: number, areas: { { { number } } } }
export type RegionEntry = { x: number, y: number, parts: number, bytes: number }
export type OverviewEntry = { parts: number, width: number, height: number, metresPerPixel: number }
export type Header = {
	format: string,
	version: number,
	name: string,
	author: string,
	description: string,
	fogColour: number,
	size: { number },
	-- Older packages had a water level; water is now always the bottom layer, so it is ignored.
	waterLevel: number?,
	regionCells: number,
	spawns: { Spawn },
	regions: { RegionEntry },
	overview: OverviewEntry?,
}

export type Overview = {
	width: number,
	height: number,
	metresPerPixel: number,
	-- r, g, b, top height in metres (255 = nothing) per pixel, row by row (+y down).
	pixels: buffer,
}

-- Check a decoded header. Returns an error message for unusable headers.
function MapPackage.validate(header: any): string?
	if type(header) ~= "table" or header.format ~= MapPackage.FORMAT then
		return "not a WebSpades map package"
	end
	if type(header.version) ~= "number" then
		return "map package has no version"
	end
	if header.version > MapPackage.VERSION then
		return `map package version {header.version} is newer than this game supports ({MapPackage.VERSION})`
	end
	if header.version < MapPackage.VERSION then
		return `map package version {header.version} is too old; export the map again (this game reads version {MapPackage.VERSION})`
	end
	if type(header.size) ~= "table" or #header.size ~= 3 then
		return "map package has no size"
	end
	return nil
end

-- An empty world with the header's size: loaded (air and floor) for the server, unloaded for
-- players.
function MapPackage.newWorld(header: Header, unloaded: boolean?): World.World
	return World.new(header.size[1], header.size[2], header.size[3], unloaded)
end

-- Name of the stored text value for part `part` (1-based) of a region or of the overview.
function MapPackage.partName(entry: RegionEntry, part: number): string
	return `r_{entry.x}_{entry.y}_{part}`
end

function MapPackage.overviewPartName(part: number): string
	return `overview_{part}`
end

-- Number of regions along x and y.
function MapPackage.regionCounts(world: World.World): (number, number)
	local n = World.REGION_CHUNKS
	return (world.chunksX + n - 1) // n, (world.chunksY + n - 1) // n
end

-- The region containing block column (x, y).
function MapPackage.regionOf(x: number, y: number): (number, number)
	return x // 128, y // 128
end

local function regionChunks(world: World.World, rx: number, ry: number): (number, number, number, number)
	local n = World.REGION_CHUNKS
	return rx * n, math.min(rx * n + n, world.chunksX) - 1, ry * n, math.min(ry * n + n, world.chunksY) - 1
end

-- Load one decompressed region payload into the world (replacing what was there).
function MapPackage.loadRegion(world: World.World, rx: number, ry: number, payload: buffer)
	local x0, x1, y0, y1 = regionChunks(world, rx, ry)
	local o = 0
	local len = buffer.len(payload)
	local function need(n: number)
		assert(o + n <= len, `region {rx},{ry} is truncated`)
	end
	for ccz = 0, world.chunksZ - 1 do
		for ccy = y0, y1 do
			for ccx = x0, x1 do
				local ci = world:chunkIndex(ccx, ccy, ccz)
				need(1)
				local tag = readu8(payload, o)
				o += 1
				if tag == TAG_UNIFORM then
					need(4)
					world:setChunkUniform(ci, readu32(payload, o))
					o += 4
				elseif tag == TAG_LAYERED then
					need(64)
					local layers = buffer.create(64)
					buffer.copy(layers, 0, payload, o, 64)
					world:setChunkLayers(ci, layers)
					o += 64
				elseif tag == TAG_DENSE then
					need(4 + 1024 + 2)
					local default = readu32(payload, o)
					local kinds = buffer.create(1024)
					buffer.copy(kinds, 0, payload, o + 4, 1024)
					o += 4 + 1024
					local count = readu16(payload, o)
					o += 2
					need(count * 5 + 2)
					local colours = buffer.create(count * 5)
					buffer.copy(colours, 0, payload, o, count * 5)
					o += count * 5
					local nsplits = readu16(payload, o)
					o += 2
					need(nsplits * 34)
					local splits: { [number]: number }? = nil
					if nsplits > 0 then
						local list: { [number]: number } = {}
						for _ = 1, nsplits do
							local li = readu16(payload, o)
							local slot = world:allocSplit()
							buffer.copy(world.splits, slot * 32, payload, o + 2, 32)
							list[li] = slot
							o += 34
						end
						splits = list
					end
					world:attachDense(ci, {
						kinds = kinds,
						colours = colours,
						count = count,
						default = if default == NO_DEFAULT then -1 else default,
						splits = splits,
					})
				else
					error(`region {rx},{ry}: unknown chunk tag {tag}`)
				end
			end
		end
	end
end

-- Encode a region of a loaded world (server snapshots, tests).
function MapPackage.encodeRegion(world: World.World, rx: number, ry: number): buffer
	local x0, x1, y0, y1 = regionChunks(world, rx, ry)
	-- Size first, then write.
	local size = 0
	for ccz = 0, world.chunksZ - 1 do
		for ccy = y0, y1 do
			for ccx = x0, x1 do
				local v = world:chunkValue(ccx, ccy, ccz)
				assert(v ~= World.UNLOADED, "can't encode a region that isn't loaded")
				if v < World.LAYERED then
					size += 5
				elseif v < World.DENSE then
					size += 65
				else
					local ch = world.dense[v - World.DENSE + 1] :: World.Dense
					local nsplits = 0
					if ch.splits then
						for _ in ch.splits do
							nsplits += 1
						end
					end
					size += 1 + 4 + 1024 + 2 + ch.count * 5 + 2 + nsplits * 34
				end
			end
		end
	end
	local out = buffer.create(size)
	local o = 0
	for ccz = 0, world.chunksZ - 1 do
		for ccy = y0, y1 do
			for ccx = x0, x1 do
				local v = world:chunkValue(ccx, ccy, ccz)
				if v < World.LAYERED then
					writeu8(out, o, TAG_UNIFORM)
					writeu32(out, o + 1, v)
					o += 5
				elseif v < World.DENSE then
					writeu8(out, o, TAG_LAYERED)
					buffer.copy(out, o + 1, world.patterns[v - World.LAYERED + 1], 0, 64)
					o += 65
				else
					local ch = world.dense[v - World.DENSE + 1] :: World.Dense
					writeu8(out, o, TAG_DENSE)
					writeu32(out, o + 1, if ch.default < 0 then NO_DEFAULT else ch.default)
					buffer.copy(out, o + 5, ch.kinds, 0, 1024)
					o += 5 + 1024
					writeu16(out, o, ch.count)
					buffer.copy(out, o + 2, ch.colours, 0, ch.count * 5)
					o += 2 + ch.count * 5
					local cells = {}
					if ch.splits then
						for li in ch.splits do
							table.insert(cells, li)
						end
						table.sort(cells)
					end
					writeu16(out, o, #cells)
					o += 2
					for _, li in cells do
						writeu16(out, o, li)
						buffer.copy(out, o + 2, world.splits, (ch.splits :: { [number]: number })[li] * 32, 32)
						o += 34
					end
				end
			end
		end
	end
	return out
end

-- Decode an overview payload: u16 width, u16 height, u8 metres per pixel, then 4 bytes per
-- pixel (r, g, b, top height in metres; 255 = nothing).
function MapPackage.decodeOverview(payload: buffer): Overview
	local width, height = readu16(payload, 0), readu16(payload, 2)
	local mpp = readu8(payload, 4)
	assert(buffer.len(payload) >= 5 + width * height * 4, "overview is truncated")
	local pixels = buffer.create(width * height * 4)
	buffer.copy(pixels, 0, payload, 5, width * height * 4)
	return { width = width, height = height, metresPerPixel = mpp, pixels = pixels }
end

-- Load a whole package into a loaded world (server). `readPart(name)` returns the stored text
-- for a part name; `decode(text)` turns joined Base64 text into the decompressed payload.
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
		MapPackage.loadRegion(world, entry.x, entry.y, decode(table.concat(parts)))
	end
	return world
end

-- The overview of a package, if it has one.
function MapPackage.loadOverview(
	header: Header,
	readPart: (name: string) -> string,
	decode: (text: string) -> buffer
): Overview?
	local entry = header.overview
	if not entry then
		return nil
	end
	local parts = table.create(entry.parts)
	for part = 1, entry.parts do
		parts[part] = readPart(MapPackage.overviewPartName(part))
	end
	return MapPackage.decodeOverview(decode(table.concat(parts)))
end

-- Spawn areas of a team as {min, max} pairs in meters, at least one. A map without them gets an
-- area around the middle of its west (team 0) or east (team 1) half, at most 64 m × 128 m.
function MapPackage.spawnAreas(header: Header, team: number): { { { number } } }
	for _, spawn in header.spawns do
		if spawn.team == team then
			if #spawn.areas > 0 then
				return spawn.areas
			end
		end
	end
	local width, depth = header.size[1] * 0.5, header.size[2] * 0.5
	local x, y = width * (if team == 0 then 0.25 else 0.75), depth * 0.5
	local hx, hy = math.min(width / 16, 32), math.min(depth / 8, 64)
	return { { { x - hx, y - hy, 0 }, { x + hx, y + hy, 0 } } }
end

return MapPackage
