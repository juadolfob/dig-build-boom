--!strict
-- Benchmark: load a map package and mesh chunks around its centre.
-- `lune run tests/bench/mesh maps/mesa`
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Base64 = require("../../src/shared/Base64")
local MapPackage = require("../../src/shared/MapPackage")
local Mesher = require("../../src/shared/Mesher")

local dir = process.args[1] or "maps/testbed"
local t0 = os.clock()
local header = serde.decode("json", fs.readFile(`{dir}/header.txt`))
local world = MapPackage.load(header, function(name)
	return fs.readFile(`{dir}/{name}.txt`)
end, function(text)
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(Base64.decode(text))))
end)
print(string.format("loaded %s in %.2f s (%.1f MB)", header.name, os.clock() - t0, world:memoryBytes() / 1e6))

local cx, cy = world.cellsX // 32, world.cellsY // 32
local radius = 4 -- chunks around the centre (128 m view ≈ 8 chunks)
local chunks, quads, maxQuads, water = 0, 0, 0, 0
local t1 = os.clock()
for ccx = math.max(cx - radius, 0), math.min(cx + radius, world.cellsX // 16 - 1) do
	for ccy = math.max(cy - radius, 0), math.min(cy + radius, world.cellsY // 16 - 1) do
		for ccz = 0, world.cellsZ // 16 - 1 do
			local data = Mesher.build(world, ccx, ccy, ccz)
			chunks += 1
			quads += data.opaque.count
			water += data.water.count
			maxQuads = math.max(maxQuads, data.opaque.count)
		end
	end
end
local dt = os.clock() - t1
print(string.format("%d chunks in %.2f s (%.1f ms each): %d quads, max %d per chunk, %d water", chunks, dt, dt / chunks * 1000, quads, maxQuads, water))
