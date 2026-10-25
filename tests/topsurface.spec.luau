--!strict
-- Distant terrain boxes (`Shared.TopSurface`, see the `fit-mesh-budget` design).

local Block = require("../src/shared/Block")
local TopSurface = require("../src/shared/TopSurface")
local World = require("../src/shared/World")
local check = require("./lib/check")

local GREEN = Block.solid(0x4E8A3A)

local function cells(w: World.World, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number, v: number)
	for cz = z0, z1 do
		for cy = y0, y1 do
			for cx = x0, x1 do
				w:setCell(cx, cy, cz, v)
			end
		end
	end
end

local function boxAt(boxes: { TopSurface.Box }, x: number, y: number): TopSurface.Box?
	for _, b in boxes do
		if x >= b.x0 and x < b.x1 and y >= b.y0 and y < b.y1 then
			return b
		end
	end
	return nil
end

return function(test)
	test("flat ground is one box per chunk column, coloured at 4 bits", function()
		local w = World.new(64, 64, 64)
		cells(w, 0, 0, 1, 31, 31, 3, GREEN) -- ground top at 4 m
		local boxes = TopSurface.columnBoxes(w, 0, 0)
		check.eq(#boxes, 1)
		local b = boxes[1]
		check.eq(b.x1 - b.x0, 16)
		check.eq(b.y1 - b.y0, 16)
		check.eq(b.top, 4)
		check.eq(b.bottom, 3.5, "a thin slab: nothing lower around it")
		check.eq(b.rgb, 0x488838, "0x4E8A3A rounded to the middle of its 4-bit step")
	end)

	test("a step shows its side down to the lower ground", function()
		local w = World.new(64, 64, 64)
		cells(w, 0, 0, 1, 31, 31, 3, GREEN) -- 4 m everywhere
		cells(w, 8, 0, 4, 15, 15, 5, GREEN) -- 6 m on the east half of the column
		local boxes = TopSurface.columnBoxes(w, 0, 0)
		local edge = boxAt(boxes, 8, 4) :: TopSurface.Box
		local inside = boxAt(boxes, 13, 4) :: TopSurface.Box
		local low = boxAt(boxes, 2, 4) :: TopSurface.Box
		check.eq(edge.top, 6)
		check.eq(edge.bottom, 4, "the cells along the cliff reach the lower ground")
		check.eq(inside.top, 6)
		check.eq(inside.bottom, 5.5, "cells away from it stay thin")
		check.eq(low.top, 4)
		check.eq(low.bottom, 3.5)
	end)

	test("a bridge over the sea stays a deck, and the sea is water-coloured", function()
		local w = World.new(64, 64, 64)
		cells(w, 4, 6, 2, 11, 7, 2, GREEN) -- 1 m deck from 2 m to 3 m over the bare floor
		local boxes = TopSurface.columnBoxes(w, 0, 0)
		local deck = boxAt(boxes, 6, 6) :: TopSurface.Box
		check.eq(deck.top, 3)
		check.eq(deck.bottom, 2, "not a wall down to the sea")
		local sea = boxAt(boxes, 1, 1) :: TopSurface.Box
		check.eq(sea.top, 1)
		check.eq(sea.bottom, 0.5)
		check.eq(sea.rgb, 0x2868A8, "the sea colour rounded to 4 bits")
	end)

	test("an unloaded column has no boxes", function()
		local w = World.new(256, 256, 64, true)
		check.eq(#TopSurface.columnBoxes(w, 2, 2), 0)
	end)
end
