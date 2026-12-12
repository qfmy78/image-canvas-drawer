local PNG = assert(loadfile("src/png.lua"))()
local w, h, R, G, B, A = PNG.decode(FILE_BYTES)
-- int32-safe rolling hash (fengari uses 32-bit ints)
local s = 0
for i = 1, w * h do
	s = (s * 7 + R[i] + 3 * G[i] + 5 * B[i] + 7 * A[i]) % 1000003
end
print(string.format("%d %d %d %d", w, h, w * h, s))
