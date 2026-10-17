--!strict
-- Cross-check: the Rust exporter's test map, decoded here, matches the summary the exporter
-- wrote (block counts per kind and probe blocks). Regenerate both with
-- `cargo run -p webspades-tools -- testbed maps/testbed --summary tests/fixtures/testbed-summary.json`.

local fs = require("@lune/fs")
local serde = require("@lune/serde")
local Base64 = require("../src/shared/Base64")
local MapPackage = require("../src/shared/MapPackage")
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
	end)

	test("testbed package matches the exporter's summary", function()
		local world, header = loadTestbed()
		local summary = serde.decode("json", fs.readFile("tests/fixtures/testbed-summary.json"))
		check.eq(header.name, "Testbed")
		check.eq(world.waterLevel, 14)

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
end
