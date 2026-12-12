-- Unit tests for src/image.lua (run with fengari: node tools/luatest/run.js tests/test_image.lua)
local PNG = assert(loadfile("src/png.lua"))()
local Image = assert(loadfile("src/image.lua"))()

local pass, fail = 0, 0
local function check(name, cond, extra)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. name .. (extra and (" -> " .. tostring(extra)) or ""))
	end
end

local w, h, R, G, B, A = PNG.decode(FILE_BYTES)
local img = { w = w, h = h, r = R, g = G, b = B, a = A }
print(string.format("image %dx%d", w, h))

-- run coverage must equal ink count, and runs must be well formed
local function checkPlan(name, plan, expectColors)
	local covered, ok = 0, true
	local colorChanges = 0
	for _, run in ipairs(plan.runs) do
		if run.x0 > run.x1 or run.row < 0 or run.row >= plan.gh or run.x0 < 0 or run.x1 >= plan.gw then
			ok = false
			print("  bad run", run.row, run.x0, run.x1)
		end
		covered = covered + (run.x1 - run.x0 + 1)
		if run.color then
			colorChanges = colorChanges + 1
		end
	end
	check(name .. ": run bounds valid", ok)
	check(name .. ": runs cover ink", covered == plan.ink, covered .. " vs " .. plan.ink)
	if expectColors then
		check(name .. ": runs carry colours", colorChanges == #plan.runs)
	end
	return plan
end

-- 1. defaults
local p1 = checkPlan("default", Image.plan(img, { gridW = 40, threshold = 0.5 }))
check("default: aspect kept", p1.gh == math.floor(40 * h / w + 0.5), p1.gh)
check("default: ink in range", p1.ink > 0 and p1.ink < p1.total, p1.ink .. "/" .. p1.total)

-- 2. threshold extremes
local p0 = Image.plan(img, { gridW = 30, threshold = 0.0 })
check("threshold 0: nothing drawn", p0.ink == 0, p0.ink)
local p100 = Image.plan(img, { gridW = 30, threshold = 1.0001 })
check("threshold 1: everything drawn", p100.ink == p100.total, p100.ink .. "/" .. p100.total)

-- 3. invert
local a1 = Image.plan(img, { gridW = 30, threshold = 0.5 })
local a2 = Image.plan(img, { gridW = 30, threshold = 0.5, invert = true })
check("invert complements ink", a1.ink + a2.ink == a1.total, a1.ink .. "+" .. a2.ink)

-- 4. dither reproduces average tone (ink fraction ~= mean darkness)
local d = Image.plan(img, { gridW = 50, threshold = 0.5, dither = true })
local sum = 0
for i = 1, d.total do
	sum = sum + d.luma[i]
end
local meanInk = (255 - sum / d.total) / 255
local gotInk = d.ink / d.total
check("dither matches mean tone", math.abs(meanInk - gotInk) < 0.05,
	string.format("want %.3f got %.3f", meanInk, gotInk))

-- 5. edges
local e = checkPlan("edges", Image.plan(img, { gridW = 60, threshold = 0.9, edges = true }))
check("edges: sparse", e.ink > 0 and e.ink < e.total * 0.9, e.ink .. "/" .. e.total)

-- 6. palette + runs split by colour
local pal = { "#000000", "#ffffff", "#ff0000", "#00ff00", "#0000ff" }
local pc = checkPlan("palette", Image.plan(img, { gridW = 24, threshold = 0.55, palette = pal }), true)
local maxIdx = 0
for i = 1, pc.total do
	maxIdx = math.max(maxIdx, pc.colorIdx[i] or 0)
end
check("palette: indices valid", maxIdx >= 1 and maxIdx <= #pal, maxIdx)

-- 7. solid mode draws everything (needs palette in real use)
local s = checkPlan("solid", Image.plan(img, { gridW = 12, palette = pal, solid = true }), true)
check("solid: full coverage", s.ink == s.total, s.ink .. "/" .. s.total)

-- 8. stretch keeps the requested grid exactly
local st = Image.plan(img, { gridW = 21, gridH = 7, fit = "stretch" })
check("stretch: exact grid", st.gw == 21 and st.gh == 7, st.gw .. "x" .. st.gh)

-- 9. hex parsing
local r, g, b = Image.hexToRgb("#ff8000")
check("hex parse", r == 255 and g == 128 and b == 0, r .. "," .. g .. "," .. b)

-- 10. sample(): average of a solid image is the solid colour
local solidImg = { w = 4, h = 4, r = {}, g = {}, b = {}, a = {} }
for i = 1, 16 do
	solidImg.r[i], solidImg.g[i], solidImg.b[i], solidImg.a[i] = 10, 20, 30, 255
end
local sr, sg, sb = Image.sample(solidImg, 2, 2, true)
check("sample: box average", math.abs(sr[1] - 10) < 0.001 and math.abs(sg[4] - 20) < 0.001 and math.abs(sb[2] - 30) < 0.001)

-- 10b. no grid given -> sane default, never 1x1
local auto = Image.plan(img, {})
check("auto grid defaults", auto.gw > 1 and auto.gh > 1, auto.gw .. "x" .. auto.gh)
check("auto grid keeps aspect", math.abs(auto.gw / auto.gh - w / h) < 0.1,
	string.format("%.2f vs %.2f", auto.gw / auto.gh, w / h))
local zero = Image.plan(img, { gridW = 0, gridH = 0 })
check("zero grid treated as auto", zero.gw > 1 and zero.gh > 1, zero.gw .. "x" .. zero.gh)

-- 11. transparency composites to white
local alphaImg = { w = 2, h = 1, r = { 0, 0 }, g = { 0, 0 }, b = { 0, 0 }, a = { 0, 255 } }
local ar = Image.sample(alphaImg, 2, 1, true)
check("alpha: transparent -> white", ar[1] == 255 and ar[2] == 0, ar[1] .. "," .. ar[2])

print(string.format("\n%d passed, %d failed", pass, fail))
if fail > 0 then
	error("tests failed")
end
