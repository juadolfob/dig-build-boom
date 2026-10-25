--!strict
-- Server settings (see `server/hosting`). Change, rebuild, publish.

return {
	-- Map package name under ServerStorage.Maps (see maps/). Falls back to "testbed".
	map = "mesa",
	-- Fog colour override (0xRRGGBB), or nil to use the map's.
	fogColour = nil :: number?,
	-- Roblox user ids allowed to use god mode on live servers (always allowed in Studio).
	developers = {} :: { number },
	-- Start Studio playtests in god mode (endless ammo, blocks and grenades, no damage); G
	-- toggles it.
	godModeInStudio = true,
	-- Malformed messages tolerated per player within the window before removing them.
	maxMalformed = 20,
	malformedWindow = 10,
}
