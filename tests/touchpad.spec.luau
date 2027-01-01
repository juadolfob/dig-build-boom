--!strict
-- Touch controls (`Shared.TouchPad`, see the `add-touch-controls` change).

local Tools = require("../src/shared/Tools")
local TouchPad = require("../src/shared/TouchPad")
local check = require("./lib/check")

-- Common phones held sideways, and a tablet, in points.
local SCREENS = { { 667, 375 }, { 780, 360 }, { 844, 390 }, { 915, 412 }, { 1024, 768 } }
local GUNS = TouchPad.arrange(844, 390, Tools.GUN, true)

local function button(layout: TouchPad.Layout, action: string): TouchPad.Button
	for _, b in layout.buttons do
		if b.action == action then
			return b
		end
	end
	error(`no {action} button`)
end

local function pad(tool: number?): TouchPad.TouchPad
	return TouchPad.new(TouchPad.arrange(844, 390, tool or Tools.GUN, true))
end

local function press(p: TouchPad.TouchPad, id: any, action: string)
	local b = button(p.layout, action)
	p:began(id, b.x, b.y)
end

-- The held actions as a sorted list, e.g. "forward,sprint".
local function held(p: TouchPad.TouchPad): string
	local list = {}
	for action, on in p:held() do
		if on then
			table.insert(list, action)
		end
	end
	table.sort(list)
	return table.concat(list, ",")
end

return function(test)
	test("buttons stay on the screen, apart from each other and big enough to tap", function()
		for _, size in SCREENS do
			for tool = 0, Tools.COUNT - 1 do
				for _, alive in { true, false } do
					local w, h = size[1], size[2]
					local l = TouchPad.arrange(w, h, tool, alive)
					for i, a in l.buttons do
						local what = `{a.action} at {w}x{h}, tool {tool}`
						check.truthy(a.x - a.halfW >= 0 and a.x + a.halfW <= w, `{what}: across`)
						check.truthy(a.y - a.halfH >= 0 and a.y + a.halfH <= h, `{what}: down`)
						check.truthy(math.min(a.halfW, a.halfH) * 2 >= 37, `{what}: size`)
						for j = i + 1, #l.buttons do
							local b = l.buttons[j]
							-- Gap between the shapes, treating bars as boxes and round ones as circles.
							local dx, dy = math.abs(a.x - b.x), math.abs(a.y - b.y)
							local gap
							if a.round and b.round then
								gap = math.sqrt(dx * dx + dy * dy) - a.halfW - b.halfW
							elseif a.round or b.round then
								local r, box = if a.round then a else b, if a.round then b else a
								local ox, oy = math.max(0, dx - box.halfW), math.max(0, dy - box.halfH)
								gap = math.sqrt(ox * ox + oy * oy) - r.halfW
							else
								gap = math.max(dx - a.halfW - b.halfW, dy - a.halfH - b.halfH)
							end
							check.truthy(gap > 0, `{what} and {b.action}: {gap} apart`)
						end
					end
				end
			end
		end
	end)

	test("the stick moves in eight directions and sprints only at its ring", function()
		local p = pad()
		p:began("thumb", 100, 280)
		check.eq(held(p), "", "a thumb put down doesn't move")
		p:moved("thumb", 105, 275)
		check.eq(held(p), "", "nor inside the dead zone")
		p:moved("thumb", 100, 250)
		check.eq(held(p), "forward")
		p:moved("thumb", 125, 255)
		check.eq(held(p), "forward,right")
		p:moved("thumb", 130, 282)
		check.eq(held(p), "right")
		p:moved("thumb", 75, 305)
		check.eq(held(p), "back,left")
		local r = p.layout.stickRadius
		p:moved("thumb", 100, 280 - r - 1)
		check.eq(held(p), "forward,sprint", "past the ring")
		p:moved("thumb", 100, 280 - r * 0.9)
		check.eq(held(p), "forward,sprint", "still sprinting just inside it")
		p:moved("thumb", 100, 280 - r * 0.8)
		check.eq(held(p), "forward", "walking again further in")
		p:ended("thumb")
		check.eq(held(p), "")
	end)

	test("the stick is drawn no further out than its ring", function()
		local p = pad()
		p:began("thumb", 100, 280)
		p:moved("thumb", 400, 280)
		local x, y, dx, dy = p:stick()
		check.eq(x, 100)
		check.eq(y, 280)
		check.near(dx, p.layout.stickRadius, 0.001)
		check.near(dy, 0, 0.001)
	end)

	test("firing, aiming and crouching stop the sprint while they last", function()
		local p = pad()
		p:began("left", 100, 280)
		p:moved("left", 100, 180)
		check.eq(held(p), "forward,sprint")
		press(p, "right", "primary")
		check.eq(held(p), "forward,primary")
		p:ended("right")
		p:ticked()
		check.eq(held(p), "forward,sprint")
		press(p, "right", "secondary")
		p:ended("right")
		check.eq(held(p), "forward,secondary")
	end)

	test("dragging turns the view, also from the fire button, and not from the others", function()
		local p = pad()
		p:began("look", 600, 100)
		p:moved("look", 610, 95)
		p:moved("look", 625, 90)
		local x, y = p:takeLook()
		check.eq(x, 25)
		check.eq(y, -10)
		x, y = p:takeLook()
		check.eq(x, 0, "taken once")
		p:ended("look")

		local fire = button(p.layout, "primary")
		press(p, "fire", "primary")
		p:moved("fire", fire.x - 200, fire.y - 30)
		check.eq(held(p), "primary", "still firing far off the button")
		x, y = p:takeLook()
		check.eq(x, -200)
		check.eq(y, -30)
		p:ended("fire")

		local reload = button(p.layout, "reload")
		press(p, "reload", "reload")
		p:moved("reload", reload.x + 30, reload.y)
		x = p:takeLook()
		check.eq(x, 0)
	end)

	test("three fingers keep their own roles wherever they slide", function()
		local p = pad()
		p:began("move", 90, 300)
		p:moved("move", 90, 260)
		p:began("look", 560, 120)
		press(p, "fire", "primary")
		check.eq(held(p), "forward,primary")
		-- The looking finger slides over the jump button and onto the stick's side.
		local jump = button(p.layout, "jump")
		p:moved("look", jump.x, jump.y)
		check.eq(held(p), "forward,primary", "sliding over a button doesn't press it")
		p:moved("look", 50, 300)
		check.eq(held(p), "forward,primary", "nor does it move the stick")
		-- The moving thumb slides to the right half.
		p:takeLook()
		p:moved("move", 500, 260)
		check.eq((p:takeLook()), 0, "the stick never turns the view")
		p:moved("move", 90, 260)
		-- Lifting one leaves the others alone.
		p:ended("fire")
		p:ticked()
		check.eq(held(p), "forward")
		p:ended("move")
		check.eq(held(p), "")
		p:moved("look", 60, 300)
		check.eq((p:takeLook()), 10)
	end)

	test("extra fingers on the stick's side or the view do nothing", function()
		local p = pad()
		p:began("a", 90, 300)
		p:began("b", 200, 300)
		p:moved("b", 200, 200)
		check.eq(held(p), "")
		p:began("c", 560, 120)
		p:began("d", 600, 120)
		p:moved("d", 700, 120)
		check.eq((p:takeLook()), 0)
		-- An unknown or already lifted finger is ignored.
		p:moved("nobody", 1, 1)
		p:ended("nobody")
	end)

	test("toggles flip on each press and taps are reported once", function()
		local p = pad()
		press(p, 1, "crouch")
		p:ended(1)
		p:ticked()
		check.eq(held(p), "crouch")
		press(p, 2, "crouch")
		p:ended(2)
		check.eq(held(p), "")
		press(p, 3, "blocks")
		press(p, 4, "spade")
		check.eq(table.concat(p:takeTaps(), ","), "blocks,spade")
		check.eq(#p:takeTaps(), 0)
		check.eq(held(p), "", "tool slots hold nothing")
	end)

	test("a tap shorter than a frame still reaches one tick", function()
		local p = pad()
		press(p, 1, "jump")
		p:ended(1)
		check.eq(held(p), "jump")
		p:ticked()
		check.eq(held(p), "")
		press(p, 2, "jump")
		p:ticked()
		check.eq(held(p), "jump", "held as long as the finger stays")
	end)

	test("changing tools keeps the trigger finger and drops what no longer applies", function()
		local p = pad()
		press(p, "fire", "primary")
		press(p, "aim", "secondary")
		check.eq(held(p), "primary,secondary")
		p:setLayout(TouchPad.arrange(844, 390, Tools.BLOCK, true))
		p:ticked()
		check.eq(held(p), "primary", "aiming ends with the gun")
		check.eq(p.touches.aim.role, "none")
		p:setLayout(TouchPad.arrange(844, 390, Tools.GUN, false))
		check.eq(held(p), "", "nothing is held while dead")
	end)

	test("edges: near misses count, the nearest button wins, and a reset lets go", function()
		local p = pad()
		local fire = button(GUNS, "primary")
		check.eq((p:buttonAt(fire.x - fire.halfW - 5, fire.y) :: any).action, "primary")
		check.falsy(p:buttonAt(fire.x - fire.halfW - 7, fire.y))
		press(p, 1, "primary")
		press(p, 2, "crouch")
		p:began(3, 100, 280)
		p:moved(3, 100, 180)
		p:reset()
		check.eq(held(p), "")
		p:moved(1, 0, 0)
		check.eq((p:takeLook()), 0, "a finger from before the reset is forgotten")
	end)
end
