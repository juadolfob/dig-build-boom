--!strict
-- Our own blocky models as box lists (see `client/viewmodel`, `client/player-models`). No AoS
-- files: bounding sizes follow AoS's models (0.1 m voxels for bodies, 0.05 m for tools); the
-- shapes are drawn to match the BetterSpades screenshots in docs/reference/screenshots.
--
-- Model space: meters, +X right, +Y up, −Z forward (Roblox's look direction). Colours are
-- 0xRRGGBB, or "team" for the owner's team colour, or "block" for the held block colour.

local Tools = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Tools"))

local Models = {}

export type Box = {
	size: { number },
	pos: { number },
	colour: number | "team" | "block" | "teamDark",
	-- Optional rotation about X (degrees), for angled parts.
	pitch: number?,
	neon: boolean?,
}

local WOOD = 0x7A5230
local WOOD_LIGHT = 0x936338
local METAL = 0x5A5A5A
local METAL_LIGHT = 0x767676
local METAL_DARK = 0x3C3C3C
local SIGHT = 0xD03030

-- Guns: pivot is where the right hand holds the grip; the barrel points along −Z.
Models.RIFLE = {
	{ size = { 0.10, 0.15, 0.40 }, pos = { 0, -0.07, 0.26 }, colour = WOOD }, -- butt stock
	{ size = { 0.09, 0.10, 0.62 }, pos = { 0, -0.03, -0.23 }, colour = WOOD_LIGHT }, -- fore-end
	{ size = { 0.08, 0.08, 0.30 }, pos = { 0, 0.04, -0.02 }, colour = METAL }, -- receiver
	{ size = { 0.05, 0.05, 0.70 }, pos = { 0, 0.04, -0.52 }, colour = METAL_LIGHT }, -- barrel
	{ size = { 0.05, 0.08, 0.07 }, pos = { 0, -0.11, -0.04 }, colour = METAL_DARK }, -- magazine
	{ size = { 0.02, 0.05, 0.02 }, pos = { 0, 0.085, -0.84 }, colour = SIGHT }, -- front sight
	{ size = { 0.02, 0.05, 0.03 }, pos = { -0.03, 0.10, 0.08 }, colour = METAL_DARK }, -- rear sight
	{ size = { 0.02, 0.05, 0.03 }, pos = { 0.03, 0.10, 0.08 }, colour = METAL_DARK },
} :: { Box }

Models.SMG = {
	{ size = { 0.09, 0.12, 0.26 }, pos = { 0, -0.06, 0.20 }, colour = WOOD }, -- stock
	{ size = { 0.09, 0.10, 0.34 }, pos = { 0, 0.01, -0.06 }, colour = METAL }, -- body
	{ size = { 0.05, 0.05, 0.36 }, pos = { 0, 0.03, -0.38 }, colour = METAL_LIGHT }, -- barrel
	{ size = { 0.08, 0.07, 0.20 }, pos = { 0, -0.05, -0.30 }, colour = WOOD_LIGHT }, -- hand guard
	{ size = { 0.05, 0.20, 0.06 }, pos = { 0, -0.15, -0.10 }, colour = METAL_DARK }, -- magazine
	{ size = { 0.02, 0.05, 0.02 }, pos = { 0, 0.08, -0.54 }, colour = SIGHT },
	{ size = { 0.02, 0.05, 0.03 }, pos = { -0.03, 0.09, 0.07 }, colour = METAL_DARK },
	{ size = { 0.02, 0.05, 0.03 }, pos = { 0.03, 0.09, 0.07 }, colour = METAL_DARK },
} :: { Box }

Models.SHOTGUN = {
	{ size = { 0.10, 0.16, 0.38 }, pos = { 0, -0.07, 0.26 }, colour = WOOD }, -- stock
	{ size = { 0.09, 0.09, 0.26 }, pos = { 0, 0.03, -0.04 }, colour = METAL }, -- receiver
	{ size = { 0.07, 0.07, 0.66 }, pos = { 0, 0.05, -0.50 }, colour = METAL_LIGHT }, -- barrel
	{ size = { 0.06, 0.05, 0.56 }, pos = { 0, -0.01, -0.44 }, colour = METAL_DARK }, -- tube
	{ size = { 0.09, 0.07, 0.24 }, pos = { 0, -0.02, -0.46 }, colour = WOOD_LIGHT }, -- pump
	{ size = { 0.02, 0.04, 0.02 }, pos = { 0, 0.10, -0.82 }, colour = SIGHT },
	{ size = { 0.02, 0.04, 0.03 }, pos = { -0.03, 0.10, 0.06 }, colour = METAL_DARK },
	{ size = { 0.02, 0.04, 0.03 }, pos = { 0.03, 0.10, 0.06 }, colour = METAL_DARK },
} :: { Box }

-- Spade: held upright, blade on top (as in BetterSpades). Pivot at the top of the handle.
Models.SPADE = {
	{ size = { 0.30, 0.34, 0.05 }, pos = { 0, 0.20, 0 }, colour = 0x8C8C8C }, -- blade
	{ size = { 0.30, 0.04, 0.06 }, pos = { 0, 0.02, 0 }, colour = 0x6E6E6E }, -- blade shoulder
	{ size = { 0.06, 0.70, 0.06 }, pos = { 0, -0.35, 0 }, colour = WOOD }, -- handle
	{ size = { 0.18, 0.05, 0.06 }, pos = { 0, -0.72, 0 }, colour = 0x4A3020 }, -- grip
} :: { Box }

Models.BLOCK = {
	{ size = { 0.5, 0.5, 0.5 }, pos = { 0, 0, 0 }, colour = "block" },
} :: { Box }

Models.GRENADE = {
	{ size = { 0.26, 0.40, 0.26 }, pos = { 0, 0, 0 }, colour = 0x4B5320 }, -- body
	{ size = { 0.28, 0.06, 0.28 }, pos = { 0, 0.05, 0 }, colour = "team" }, -- band
	{ size = { 0.10, 0.08, 0.10 }, pos = { 0, 0.24, 0 }, colour = METAL }, -- fuse
	{ size = { 0.04, 0.16, 0.04 }, pos = { 0.08, 0.2, 0 }, colour = METAL_LIGHT, pitch = 20 }, -- lever
} :: { Box }

function Models.gun(weapon: number): { Box }
	if weapon == Tools.SMG then
		return Models.SMG
	elseif weapon == Tools.SHOTGUN then
		return Models.SHOTGUN
	end
	return Models.RIFLE
end

function Models.tool(tool: number, weapon: number): { Box }
	if tool == Tools.SPADE then
		return Models.SPADE
	elseif tool == Tools.BLOCK then
		return Models.BLOCK
	elseif tool == Tools.GRENADE then
		return Models.GRENADE
	end
	return Models.gun(weapon)
end

-- Player body parts, each with its pivot at the joint (hip, neck, shoulder).
-- Standing: legs 1.2 m, torso 0.9 m, head 0.6 m = 2.7 m. Crouched fits 1.8 m.
Models.LEG = {
	{ size = { 0.3, 1.2, 0.4 }, pos = { 0, -0.6, 0 }, colour = "teamDark" },
	{ size = { 0.3, 0.12, 0.48 }, pos = { 0, -1.14, -0.04 }, colour = 0x2A2A2A }, -- boot
} :: { Box }
Models.LEG_CROUCHED = {
	{ size = { 0.3, 0.6, 0.45 }, pos = { 0, -0.3, 0 }, colour = "teamDark" },
	{ size = { 0.3, 0.12, 0.5 }, pos = { 0, -0.54, -0.04 }, colour = 0x2A2A2A },
} :: { Box }
Models.TORSO = {
	{ size = { 0.8, 0.9, 0.5 }, pos = { 0, 0.45, 0 }, colour = "team" },
	{ size = { 0.82, 0.1, 0.52 }, pos = { 0, 0.05, 0 }, colour = 0x3A2A1A }, -- belt
} :: { Box }
Models.TORSO_CROUCHED = {
	{ size = { 0.8, 0.6, 0.6 }, pos = { 0, 0.3, 0 }, colour = "team" },
	{ size = { 0.82, 0.1, 0.62 }, pos = { 0, 0.05, 0 }, colour = 0x3A2A1A },
} :: { Box }
Models.HEAD = {
	{ size = { 0.5, 0.5, 0.5 }, pos = { 0, 0.25, 0 }, colour = 0xE0B090 }, -- face
	{ size = { 0.56, 0.18, 0.56 }, pos = { 0, 0.52, 0.02 }, colour = "team" }, -- cap
	{ size = { 0.56, 0.04, 0.16 }, pos = { 0, 0.44, -0.32 }, colour = "teamDark" }, -- peak
	{ size = { 0.08, 0.08, 0.02 }, pos = { -0.12, 0.3, -0.255 }, colour = 0x202020 }, -- eyes
	{ size = { 0.08, 0.08, 0.02 }, pos = { 0.12, 0.3, -0.255 }, colour = 0x202020 },
} :: { Box }
-- One arm, pivot at the shoulder, reaching forward (−Z).
Models.ARM = {
	{ size = { 0.2, 0.2, 0.62 }, pos = { 0, 0, -0.31 }, colour = "team" },
	{ size = { 0.18, 0.18, 0.12 }, pos = { 0, 0, -0.66 }, colour = 0xE0B090 }, -- hand
} :: { Box }

return Models
