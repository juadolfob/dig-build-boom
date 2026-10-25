--!strict
-- Ranking chunks for detail (`Shared.ViewPlan`, see the `fit-mesh-budget` design).

local ViewPlan = require("../src/shared/ViewPlan")
local check = require("./lib/check")

return function(test)
	test("ahead counts at its distance, behind as 2.5 times farther, near always as is", function()
		-- Camera at (8, 8) looking along +x; columns are 16 m.
		local ahead = ViewPlan.effectiveDistance(5, 0, 8, 8, 1, 0) -- 72–88 m ahead
		check.near(ahead, 72, 0.01)
		local behind = ViewPlan.effectiveDistance(-5, 0, 8, 8, 1, 0)
		check.near(behind, 72 * ViewPlan.BEHIND, 0.01)
		local nearBehind = ViewPlan.effectiveDistance(-2, 0, 8, 8, 1, 0) -- 24 m behind
		check.near(nearBehind, 24, 0.01)
		local side = ViewPlan.effectiveDistance(0, 5, 8, 8, 1, 0) -- 90° to the left
		check.near(side, 72 * ViewPlan.BEHIND, 0.01, "outside the 75° cone")
		local diagonal = ViewPlan.effectiveDistance(4, 3, 8, 8, 1, 0) -- about 37° off
		check.truthy(diagonal < 80, "inside the cone")
	end)

	test("fit keeps the best-ranked chunks until one doesn't fit; near and empty always", function()
		local keep = ViewPlan.fit({ 100, 100, 100, 0, 100 }, { 45, 50, 60, 70, 80 }, 250)
		check.truthy(keep[1] and keep[2], "the first two fit")
		check.falsy(keep[3], "the third doesn't")
		check.truthy(keep[4], "empty chunks cost nothing")
		check.falsy(keep[5], "nothing after the first that didn't fit")
		local near = ViewPlan.fit({ 300, 300 }, { 10, 20 }, 100)
		check.truthy(near[1] and near[2], "near chunks are kept even over capacity")
	end)
end
