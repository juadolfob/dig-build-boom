--!strict
--!native
-- Ray casting through the voxel world and against player boxes, plus hit zones
-- (see `combat/hit-detection`).

local World = require("./World")

local Ray = {}

local BLOCK = 0.5
local INF = math.huge

export type BlockHit = {
	x: number,
	y: number,
	z: number,
	-- Outward normal of the face that was hit (one axis is ±1; all 0 if the ray starts inside).
	nx: number,
	ny: number,
	nz: number,
	distance: number,
}

-- Unit view direction from yaw (around +Z from +X) and pitch (up from horizontal).
function Ray.viewDirection(yaw: number, pitch: number): (number, number, number)
	local cp = math.cos(pitch)
	return math.cos(yaw) * cp, math.sin(yaw) * cp, math.sin(pitch)
end

-- Walk the blocks along a ray (Amanatides & Woo) and return the first solid one within
-- `maxDistance` meters. The direction must be normalised.
function Ray.castBlocks(
	world: World.World,
	ox: number,
	oy: number,
	oz: number,
	dx: number,
	dy: number,
	dz: number,
	maxDistance: number
): BlockHit?
	local cx, cy, cz = math.floor(ox / BLOCK), math.floor(oy / BLOCK), math.floor(oz / BLOCK)
	if world:isSolid(cx, cy, cz) then
		return { x = cx, y = cy, z = cz, nx = 0, ny = 0, nz = 0, distance = 0 }
	end
	local stepX, stepY, stepZ = 0, 0, 0
	local tMaxX, tMaxY, tMaxZ = INF, INF, INF
	local tDeltaX, tDeltaY, tDeltaZ = INF, INF, INF
	if dx > 0 then
		stepX, tMaxX, tDeltaX = 1, ((cx + 1) * BLOCK - ox) / dx, BLOCK / dx
	elseif dx < 0 then
		stepX, tMaxX, tDeltaX = -1, (cx * BLOCK - ox) / dx, -BLOCK / dx
	end
	if dy > 0 then
		stepY, tMaxY, tDeltaY = 1, ((cy + 1) * BLOCK - oy) / dy, BLOCK / dy
	elseif dy < 0 then
		stepY, tMaxY, tDeltaY = -1, (cy * BLOCK - oy) / dy, -BLOCK / dy
	end
	if dz > 0 then
		stepZ, tMaxZ, tDeltaZ = 1, ((cz + 1) * BLOCK - oz) / dz, BLOCK / dz
	elseif dz < 0 then
		stepZ, tMaxZ, tDeltaZ = -1, (cz * BLOCK - oz) / dz, -BLOCK / dz
	end
	while true do
		local nx, ny, nz = 0, 0, 0
		local distance
		if tMaxX < tMaxY then
			if tMaxX < tMaxZ then
				distance = tMaxX
				cx += stepX
				tMaxX += tDeltaX
				nx = -stepX
			else
				distance = tMaxZ
				cz += stepZ
				tMaxZ += tDeltaZ
				nz = -stepZ
			end
		elseif tMaxY < tMaxZ then
			distance = tMaxY
			cy += stepY
			tMaxY += tDeltaY
			ny = -stepY
		else
			distance = tMaxZ
			cz += stepZ
			tMaxZ += tDeltaZ
			nz = -stepZ
		end
		if distance > maxDistance then
			return nil
		end
		if world:isSolid(cx, cy, cz) then
			return { x = cx, y = cy, z = cz, nx = nx, ny = ny, nz = nz, distance = distance }
		end
	end
end

-- Whether no solid block lies on the straight line between two points.
function Ray.clearLine(world: World.World, ax: number, ay: number, az: number, bx: number, by: number, bz: number): boolean
	local dx, dy, dz = bx - ax, by - ay, bz - az
	local len = math.sqrt(dx * dx + dy * dy + dz * dz)
	if len == 0 then
		return not world:isSolid(math.floor(ax / BLOCK), math.floor(ay / BLOCK), math.floor(az / BLOCK))
	end
	return Ray.castBlocks(world, ax, ay, az, dx / len, dy / len, dz / len, len) == nil
end

-- Distance along a ray to an axis-aligned box, if it hits (slab test).
function Ray.rayBox(o: { number }, d: { number }, min: { number }, max: { number }): number?
	local near, far = 0, INF
	for a = 1, 3 do
		if d[a] == 0 then
			if o[a] < min[a] or o[a] > max[a] then
				return nil
			end
		else
			local t0 = (min[a] - o[a]) / d[a]
			local t1 = (max[a] - o[a]) / d[a]
			if t0 > t1 then
				t0, t1 = t1, t0
			end
			near = math.max(near, t0)
			far = math.min(far, t1)
			if near > far then
				return nil
			end
		end
	end
	return near
end

export type Target<T> = { id: T, min: { number }, max: { number } }
export type Hit<T> = { block: BlockHit?, target: T?, point: { number }?, distance: number }

-- The first solid block or target box along a ray within `maxDistance`.
function Ray.firstHit<T>(
	world: World.World,
	o: { number },
	d: { number },
	maxDistance: number,
	targets: { Target<T> }
): Hit<T>?
	local block = Ray.castBlocks(world, o[1], o[2], o[3], d[1], d[2], d[3], maxDistance)
	local limit = if block then block.distance else maxDistance
	local best: Target<T>?, bestDistance = nil, INF
	for _, t in targets do
		local dist = Ray.rayBox(o, d, t.min, t.max)
		if dist and dist <= limit and dist < bestDistance then
			best, bestDistance = t, dist
		end
	end
	if best then
		return {
			block = nil,
			target = best.id,
			point = { o[1] + d[1] * bestDistance, o[2] + d[2] * bestDistance, o[3] + d[3] * bestDistance },
			distance = bestDistance,
		}
	elseif block then
		return { block = block, target = nil, point = nil, distance = block.distance }
	end
	return nil
end

-- Hit zones: head, torso, arms, legs (index order of damage tables).
Ray.HEAD = 1
Ray.TORSO = 2
Ray.ARMS = 3
Ray.LEGS = 4

Ray.LEGS_TOP = 0.37
Ray.HEAD_BOTTOM = 0.72
Ray.HEAD_HALF_WIDTH = 0.3
Ray.ARM_OFFSET = 0.3

-- The zone hit by a ray (`o`, `d`) that struck a player's box at `point`. The player's box
-- stands at `base` (bottom centre), is `height` tall and faces `yaw`.
function Ray.hitZone(
	base: { number },
	height: number,
	yaw: number,
	o: { number },
	d: { number },
	point: { number }
): number
	local hw = Ray.HEAD_HALF_WIDTH
	local headMin = { base[1] - hw, base[2] - hw, base[3] + height * Ray.HEAD_BOTTOM }
	local headMax = { base[1] + hw, base[2] + hw, base[3] + height }
	if Ray.rayBox(o, d, headMin, headMax) then
		return Ray.HEAD
	end
	local frac = (point[3] - base[3]) / height
	local lateral = (point[1] - base[1]) * math.sin(yaw) - (point[2] - base[2]) * math.cos(yaw)
	if frac < Ray.LEGS_TOP then
		return Ray.LEGS
	elseif frac >= Ray.HEAD_BOTTOM or math.abs(lateral) <= Ray.ARM_OFFSET then
		return Ray.TORSO
	end
	return Ray.ARMS
end

return Ray
