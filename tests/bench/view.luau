--!strict
-- Benchmark: triangles needed for the whole view around a map's centre, before and after
-- merging faces (see the `fit-mesh-budget` design).
-- `lune run tests/bench/view maps/mesa`
local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Base64 = require("../../src/shared/Base64")
local MapPackage = require("../../src/shared/MapPackage")
local Mesher = require("../../src/shared/Mesher")

local dir = process.args[1] or "maps/testbed"
local view = tonumber(process.args[2]) or 110
local header = serde.decode("json", fs.readFile(`{dir}/header.txt`))
local world = MapPackage.load(header, function(name)
	return fs.readFile(`{dir}/{name}.txt`)
end, function(text)
	return buffer.fromstring(serde.decompress("zstd", buffer.tostring(Base64.decode(text))))
end)
local cx, cy = world.sizeX / 4, world.sizeY / 4
local raw, merged, chunks = 0, 0, 0
local started = os.clock()
for ccx = 0, world.cellsX // 16 - 1 do
	for ccy = 0, world.cellsY // 16 - 1 do
		local dx = math.max(0, math.abs((ccx + 0.5) * 16 - cx) - 8)
		local dy = math.max(0, math.abs((ccy + 0.5) * 16 - cy) - 8)
		if math.sqrt(dx * dx + dy * dy) <= view then
			for ccz = 0, (world.cellsZ - 1) // 16 do
				local data = Mesher.build(world, ccx, ccy, ccz)
				local q = data.opaque.count + data.water.count
				if q > 0 then
					chunks += 1
					raw += q
					merged += Mesher.merge(data.opaque).count + Mesher.merge(data.water).count
				end
			end
		end
	end
end
print(
	string.format(
		"%s, %d m around the centre: %d chunks, %dk triangles raw, %dk merged (%.0f%%) in %.1f s",
		header.name,
		view,
		chunks,
		raw * 2 // 1000,
		merged * 2 // 1000,
		merged / raw * 100,
		os.clock() - started
	)
)
