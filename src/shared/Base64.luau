--!strict
--!native
-- Standard Base64 decoding into a buffer. Roblox code uses EncodingService instead; this is
-- for Lune tests and as a fallback.

local Base64 = {}

local lookup = buffer.create(256)
do
	buffer.fill(lookup, 0, 255)
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, #alphabet do
		buffer.writeu8(lookup, string.byte(alphabet, i), i - 1)
	end
end

function Base64.decode(text: string): buffer
	local n = #text
	while n > 0 and string.byte(text, n) == 61 do -- '='
		n -= 1
	end
	local out = buffer.create(n * 3 // 4)
	local o = 0
	local i = 1
	while i + 3 <= n do
		local a, b, c, d = string.byte(text, i, i + 3)
		local v = buffer.readu8(lookup, a) * 262144
			+ buffer.readu8(lookup, b) * 4096
			+ buffer.readu8(lookup, c) * 64
			+ buffer.readu8(lookup, d)
		buffer.writeu8(out, o, v // 65536)
		buffer.writeu8(out, o + 1, (v // 256) % 256)
		buffer.writeu8(out, o + 2, v % 256)
		o += 3
		i += 4
	end
	local rest = n - i + 1
	if rest == 2 then
		local a, b = string.byte(text, i, i + 1)
		local v = buffer.readu8(lookup, a) * 4 + buffer.readu8(lookup, b) // 16
		buffer.writeu8(out, o, v)
	elseif rest == 3 then
		local a, b, c = string.byte(text, i, i + 2)
		local v = buffer.readu8(lookup, a) * 1024 + buffer.readu8(lookup, b) * 16 + buffer.readu8(lookup, c) // 4
		buffer.writeu8(out, o, v // 256)
		buffer.writeu8(out, o + 1, v % 256)
	end
	return out
end

return Base64
