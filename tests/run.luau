--!strict
-- Lune test runner: `lune run tests` (optionally with a name filter).
-- Every `tests/*.spec.luau` returns `function(test)`; call `test(name, fn)` for each case.

local fs = require("@lune/fs")
local process = require("@lune/process")
local stdio = require("@lune/stdio")

local filter = process.args[1]
local passed, failed = 0, 0
local failures = {}

local files = fs.readDir("tests")
table.sort(files)
for _, file in files do
	if string.sub(file, -10) ~= ".spec.luau" then
		continue
	end
	local name = string.sub(file, 1, -6)
	local suite = (require :: any)("./" .. name)
	suite(function(case: string, fn: () -> ())
		local full = `{string.sub(file, 1, -11)}: {case}`
		if filter and not string.find(full, filter, 1, true) then
			return
		end
		local started = os.clock()
		local ok, err = pcall(fn)
		local ms = (os.clock() - started) * 1000
		if ok then
			passed += 1
			print(stdio.color("green") .. "  ok   " .. stdio.color("reset") .. `{full} ({string.format("%.0f", ms)} ms)`)
		else
			failed += 1
			table.insert(failures, `{full}\n      {err}`)
			print(stdio.color("red") .. "  FAIL " .. stdio.color("reset") .. full)
		end
	end)
end

print("")
for _, f in failures do
	print(stdio.color("red") .. "FAIL " .. stdio.color("reset") .. f)
end
print(`{passed} passed, {failed} failed`)
process.exit(if failed == 0 then 0 else 1)
