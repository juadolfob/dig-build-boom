--!strict
-- Which chunks get detailed meshes (see the `fit-mesh-budget` design). The mesh budget can't
-- hold the whole view, so chunks are ranked by an effective distance: their real distance when
-- they are near the player or toward where the player looks, and BEHIND times it otherwise.
-- Chunks are then kept in that order while their triangles fit. Everything else is drawn as
-- distant terrain boxes (`Shared.TopSurface`).

local ViewPlan = {}

-- Chunks this close (m) are always detailed, whatever the direction.
ViewPlan.NEAR = 40
-- Half-angle of the view cone (wider than the screen, so turning a little shows detail).
ViewPlan.CONE = math.rad(75)
-- Chunks outside the cone count as this many times farther.
ViewPlan.BEHIND = 2.5
ViewPlan.CHUNK = 16

-- Effective distance (m) of chunk column (cx, cy) for a camera at (camX, camY) looking along the
-- horizontal unit vector (fx, fy).
function ViewPlan.effectiveDistance(cx: number, cy: number, camX: number, camY: number, fx: number, fy: number): number
	local size = ViewPlan.CHUNK
	local half = size / 2
	local mx, my = (cx + 0.5) * size, (cy + 0.5) * size
	local dx = math.max(0, math.abs(mx - camX) - half)
	local dy = math.max(0, math.abs(my - camY) - half)
	local d = math.sqrt(dx * dx + dy * dy)
	if d <= ViewPlan.NEAR then
		return d
	end
	local ox, oy = mx - camX, my - camY
	local len = math.sqrt(ox * ox + oy * oy)
	local angle = math.acos(math.clamp((ox * fx + oy * fy) / len, -1, 1))
	-- The column is seen under this half-angle; any part of it in the cone counts.
	local spread = math.asin(math.min(1, half * math.sqrt(2) / len))
	if angle - spread <= ViewPlan.CONE then
		return d
	end
	return d * ViewPlan.BEHIND
end

-- Which of the chunks, in rank order with their costs (triangles) and real distances, get
-- detail within `capacity`: the best-ranked ones until the first that doesn't fit, so a nearer
-- chunk never loses to a farther one. Chunks within NEAR and empty chunks are always kept.
function ViewPlan.fit(costs: { number }, distances: { number }, capacity: number): { boolean }
	local keep = table.create(#costs, false)
	local used = 0
	local full = false
	for i, cost in costs do
		if distances[i] <= ViewPlan.NEAR or cost == 0 then
			keep[i] = true
			used += cost
		elseif not full and used + cost <= capacity then
			keep[i] = true
			used += cost
		else
			full = true
		end
	end
	return keep
end

return ViewPlan
