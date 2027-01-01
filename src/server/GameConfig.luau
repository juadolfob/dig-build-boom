--!strict
-- Server settings (see `server/hosting`). Change, rebuild, publish.

return {
	-- Map package name under ServerStorage.Maps (see maps/). Falls back to "testbed".
	map = "mesa",
	-- Spawn areas for maps whose package has none (imported Ace of Spades maps don't): opposite
	-- corners in metres, x west to east, y north to south; heights aren't used. Team 0 is Blue,
	-- team 1 Green. Without an entry, a team gets an area in the middle of its half.
	spawnAreas = {
		-- Each team's own bank of the river, in front of the bridges.
		mesa = {
			{ team = 0, areas = { { { 44, 192, 0 }, { 92, 320, 0 } } } },
			{ team = 1, areas = { { { 420, 192, 0 }, { 468, 320, 0 } } } },
		},
	} :: { [string]: { { team: number, areas: { { { number } } } } } },
	-- Fog colour override (0xRRGGBB), or nil to use the map's.
	fogColour = nil :: number?,
	-- Roblox user ids allowed to use god mode on live servers (always allowed in Studio).
	developers = { 11827462608 } :: { number },
	-- Start Studio playtests in god mode (endless ammo, blocks and grenades, no damage); G
	-- toggles it.
	godModeInStudio = true,
	-- Malformed messages tolerated per player within the window before removing them.
	maxMalformed = 20,
	malformedWindow = 10,
}
