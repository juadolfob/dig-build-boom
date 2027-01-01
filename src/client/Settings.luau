--!strict
-- Player settings (see `client/input`): bindings, sensitivity, field of view, camera, debug.
-- Saved per account through the server; decoded leniently so old saves keep working.

local HttpService = game:GetService("HttpService")

local Settings = {}

export type Action = { name: string, label: string, key: string }

-- Default bindings follow AoS; keys are Enum.KeyCode names or mouse button names.
Settings.ACTIONS = {
	{ name = "forward", label = "Forward", key = "W" },
	{ name = "back", label = "Back", key = "S" },
	{ name = "left", label = "Left", key = "A" },
	{ name = "right", label = "Right", key = "D" },
	{ name = "jump", label = "Jump", key = "Space" },
	{ name = "crouch", label = "Crouch", key = "LeftControl" },
	{ name = "sprint", label = "Sprint", key = "LeftShift" },
	{ name = "sneak", label = "Sneak", key = "V" },
	{ name = "grab", label = "Grab ledge", key = "C" },
	{ name = "primary", label = "Fire / hit / place / throw", key = "MouseButton1" },
	{ name = "secondary", label = "Aim / carve 0.5 m", key = "MouseButton2" },
	{ name = "reload", label = "Reload", key = "R" },
	{ name = "spade", label = "Spade", key = "One" },
	{ name = "blocks", label = "Blocks", key = "Two" },
	{ name = "gun", label = "Gun", key = "Three" },
	{ name = "grenades", label = "Grenades", key = "Four" },
	{ name = "pickColour", label = "Pick block colour", key = "E" },
	{ name = "fine", label = "Place 0.5 m block", key = "LeftAlt" },
	{ name = "paletteLeft", label = "Palette left", key = "Left" },
	{ name = "paletteRight", label = "Palette right", key = "Right" },
	{ name = "paletteUp", label = "Palette up", key = "Up" },
	{ name = "paletteDown", label = "Palette down", key = "Down" },
	{ name = "teamMenu", label = "Choose team", key = "Comma" },
	{ name = "weaponMenu", label = "Choose weapon", key = "Period" },
	{ name = "menu", label = "Game menu", key = "F1" },
	{ name = "thirdPerson", label = "Third person", key = "F5" },
	{ name = "debug", label = "Debug overlay", key = "F3" },
	{ name = "god", label = "God mode", key = "G" },
	{ name = "war", label = "War mode (explosive bullets)", key = "H" },
} :: { Action }

export type Data = {
	sensitivity: number,
	touchSensitivity: number,
	fov: number,
	thirdPerson: boolean,
	debug: boolean,
	bindings: { [string]: string },
}

function Settings.defaults(): Data
	local bindings = {}
	for _, a in Settings.ACTIONS do
		bindings[a.name] = a.key
	end
	return {
		sensitivity = 1,
		touchSensitivity = 1,
		fov = 70,
		thirdPerson = false,
		debug = false,
		bindings = bindings,
	}
end

-- Settings from saved JSON, falling back to defaults for anything missing or invalid.
function Settings.decode(json: string): Data
	local data = Settings.defaults()
	if json == "" then
		return data
	end
	local ok, saved = pcall(function()
		return HttpService:JSONDecode(json)
	end)
	if not ok or type(saved) ~= "table" then
		return data
	end
	if type(saved.sensitivity) == "number" then
		data.sensitivity = math.clamp(saved.sensitivity, 0.1, 10)
	end
	if type(saved.touchSensitivity) == "number" then
		data.touchSensitivity = math.clamp(saved.touchSensitivity, 0.1, 10)
	end
	if type(saved.fov) == "number" then
		data.fov = math.clamp(saved.fov, 70, 100)
	end
	data.thirdPerson = saved.thirdPerson == true
	data.debug = saved.debug == true
	if type(saved.bindings) == "table" then
		for name, key in saved.bindings do
			if type(name) == "string" and type(key) == "string" and data.bindings[name] then
				data.bindings[name] = key
			end
		end
	end
	return data
end

function Settings.encode(data: Data): string
	return HttpService:JSONEncode(data)
end

-- Actions bound to the same input, for the rebinding warning.
function Settings.conflicts(data: Data): { [string]: { string } }
	local byKey: { [string]: { string } } = {}
	for _, a in Settings.ACTIONS do
		local key = data.bindings[a.name]
		byKey[key] = byKey[key] or {}
		table.insert(byKey[key], a.label)
	end
	local out = {}
	for key, labels in byKey do
		if #labels > 1 then
			out[key] = labels
		end
	end
	return out
end

return Settings
