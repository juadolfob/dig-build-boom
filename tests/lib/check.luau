--!strict
-- Assertions for Lune tests.

local check = {}

local function fmt(v: any): string
	if type(v) == "number" then
		return string.format("%.6g", v)
	end
	return tostring(v)
end

function check.eq(actual: any, expected: any, what: string?)
	if actual ~= expected then
		error(`{what or "value"}: expected {fmt(expected)}, got {fmt(actual)}`, 2)
	end
end

function check.near(actual: number, expected: number, tolerance: number, what: string?)
	if math.abs(actual - expected) > tolerance then
		error(`{what or "value"}: {fmt(actual)} is not within {fmt(tolerance)} of {fmt(expected)}`, 2)
	end
end

function check.truthy(value: any, what: string?)
	if not value then
		error(`{what or "condition"} is not true`, 2)
	end
end

function check.falsy(value: any, what: string?)
	if value then
		error(`{what or "condition"} should be false`, 2)
	end
end

function check.between(actual: number, lo: number, hi: number, what: string?)
	if actual < lo or actual > hi then
		error(`{what or "value"}: {fmt(actual)} is not in [{fmt(lo)}, {fmt(hi)}]`, 2)
	end
end

return check
