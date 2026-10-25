--!strict
-- Cross-check: the Rust exporter's test map, decoded here, matches the summary the exporter
-- wrote (block counts per kind and probe blocks). Regenerate both with
-- `cargo run -p webspades-tools -- testbed maps/testbed --summary tests/fixtures/testbed-summary.json`.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Base64 = require("../src/shared/Base64")
local MapPackage = require("../src/shared/MapPackage")
local World = require("../src/shared/World")
local check = require("./lib/check")

local DIR = "maps/testbed"

local function decode(text: string): buffer
	local compressed = Base64.decode(text)
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(compressed)))
end

local function loadTestbed()
	local header = serde.decode("json", fs.readFile(`{DIR}/header.txt`))
	local world = MapPackage.load(header, function(name)
		return fs.readFile(`{DIR}/{name}.txt`)
	end, decode)
	return world, header
end

return function(test)
	test("base64 round trip of all lengths", function()
		local samples = { [""] = "", ["Zg=="] = "f", ["Zm8="] = "fo", ["Zm9v"] = "foo", ["Zm9vYg=="] = "foob" }
		for encoded, plain in samples do
			check.eq(buffer.tostring(Base64.decode(encoded)), plain, encoded)
		end
	end)

	test("header validation", function()
		check.truthy(MapPackage.validate({ format = "nope" }) ~= nil)
		local newer = MapPackage.validate({ format = MapPackage.FORMAT, version = 99, size = { 32, 32, 32 } })
		check.truthy(newer and string.find(newer, "99") ~= nil, "names the version")
		local older = MapPackage.validate({ format = MapPackage.FORMAT, version = 1, size = { 32, 32, 32 } })
		check.truthy(older and string.find(older, "export the map again") ~= nil, "asks for a new export")
	end)

	test("testbed package matches the exporter's summary", function()
		local world, header = loadTestbed()
		local summary = serde.decode("json", fs.readFile("tests/fixtures/testbed-summary.json"))
		check.eq(header.name, "Testbed")
		check.eq(header.waterLevel, nil, "the water is the floor")

		local counts = { [0] = 0, 0, 0, 0 }
		for z = 0, world.sizeZ - 1 do
			for y = 0, world.sizeY - 1 do
				for x = 0, world.sizeX - 1 do
					local kind = bit32.rshift(world:get(x, y, z), 24)
					counts[kind] += 1
				end
			end
		end
		check.eq(counts[0], summary.air, "air blocks")
		check.eq(counts[1], summary.water, "water blocks")
		check.eq(counts[2], summary.solid, "coloured blocks")
		check.eq(counts[3], summary.dirt, "dirt blocks")
		for _, probe in summary.probes do
			check.eq(world:get(probe[1], probe[2], probe[3]), probe[4], `block {probe[1]},{probe[2]},{probe[3]}`)
		end
	end)

	test("testbed overview: top colour and height per metre", function()
		local world, header = loadTestbed()
		local overview = MapPackage.loadOverview(header, function(name)
			return fs.readFile(`{DIR}/{name}.txt`)
		end, decode)
		assert(overview, "the package has an overview")
		check.eq(overview.width, 128)
		check.eq(overview.height, 128)
		check.eq(overview.metresPerPixel, 1)
		local function pixel(x: number, y: number): (number, number)
			local o = (x + y * overview.width) * 4
			local p = overview.pixels
			return buffer.readu8(p, o) * 65536 + buffer.readu8(p, o + 1) * 256 + buffer.readu8(p, o + 2), buffer.readu8(p, o + 3)
		end
		-- Every pixel matches the top block of its column's first 0.5 m column.
		for y = 0, 127 do
			for x = 0, 127 do
				local rgb, height = pixel(x, y)
				local z, value = world:topBlock(x * 2, y * 2)
				check.eq(height, z // 2, `height at {x},{y}`)
				if z < World.FLOOR_LAYERS then
					check.eq(rgb, 0x2E6EA8, `sea at {x},{y}`)
				elseif bit32.rshift(value, 24) == 2 then
					check.eq(rgb, bit32.band(value, 0xFFFFFF), `colour at {x},{y}`)
				end
			end
		end
	end)
end
