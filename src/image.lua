--[[
	image.lua — pure-Lua image maths for the canvas drawer.

	No Roblox API is touched here, so this module can be unit-tested with any
	Lua 5.1+/Luau interpreter (see tests/test_image.lua).

	Image object: { w, h, r, g, b, a } where r/g/b/a are 1-based flat tables,
	byte values 0..255, index = (y - 1) * w + x + 1. Alpha is composited onto
	white when sampling, so transparent areas become "paper".
]]

local Image = {}

local floor, abs, max, min, sqrt = math.floor, math.abs, math.max, math.min, math.sqrt

-- nearest palette helpers -----------------------------------------------------

local function hexToRgb(hex)
	if type(hex) == "number" then
		return floor(hex / 65536) % 256, floor(hex / 256) % 256, hex % 256
	end
	local s = tostring(hex):gsub("#", "")
	if #s == 3 then
		s = s:sub(1, 1):rep(2) .. s:sub(2, 2):rep(2) .. s:sub(3, 3):rep(2)
	end
	return tonumber(s:sub(1, 2), 16) or 0, tonumber(s:sub(3, 4), 16) or 0, tonumber(s:sub(5, 6), 16) or 0
end

Image.hexToRgb = hexToRgb

function Image.luma(r, g, b)
	return 0.299 * r + 0.587 * g + 0.114 * b
end

-- Box-filter downscale: every destination cell averages the whole source area
-- it covers, so thin lines survive instead of aliasing away.
function Image.sample(img, gw, gh, solidAlpha)
	local sw, sh = img.w, img.h
	local R, G, B, A = {}, {}, {}, {}
	local idx = 0
	for gy = 0, gh - 1 do
		local sy0 = floor(gy * sh / gh)
		local sy1 = max(sy0 + 1, floor((gy + 1) * sh / gh))
		if sy1 > sh then
			sy1 = sh
		end
		for gx = 0, gw - 1 do
			local sx0 = floor(gx * sw / gw)
			local sx1 = max(sx0 + 1, floor((gx + 1) * sw / gw))
			if sx1 > sw then
				sx1 = sw
			end
			local sr, sg, sb, sa, n = 0, 0, 0, 0, 0
			for sy = sy0, sy1 - 1 do
				local row = sy * sw
				for sx = sx0, sx1 - 1 do
					local i = row + sx + 1
					sr = sr + img.r[i]
					sg = sg + img.g[i]
					sb = sb + img.b[i]
					sa = sa + (img.a and img.a[i] or 255)
					n = n + 1
				end
			end
			idx = idx + 1
			R[idx] = sr / n
			G[idx] = sg / n
			B[idx] = sb / n
			A[idx] = sa / n
		end
	end
	-- composite over white
	if solidAlpha then
		for i = 1, idx do
			local al = A[i] / 255
			R[i] = R[i] * al + 255 * (1 - al)
			G[i] = G[i] * al + 255 * (1 - al)
			B[i] = B[i] * al + 255 * (1 - al)
			A[i] = 255
		end
	end
	return R, G, B, A
end

-- 3x3 Sobel on a luminance grid; result normalised to 0..255.
local function sobel(L, gw, gh)
	local out = {}
	for y = 0, gh - 1 do
		for x = 0, gw - 1 do
			local function at(dx, dy)
				local nx, ny = x + dx, y + dy
				if nx < 0 or ny < 0 or nx >= gw or ny >= gh then
					return 0
				end
				return L[ny * gw + nx + 1]
			end
			local gx = (at(-1, -1) + 2 * at(-1, 0) + at(-1, 1)) - (at(1, -1) + 2 * at(1, 0) + at(1, 1))
			local gy = (at(-1, -1) + 2 * at(0, -1) + at(1, -1)) - (at(-1, 1) + 2 * at(0, 1) + at(1, 1))
			local m = sqrt(gx * gx + gy * gy) / 4
			if m > 255 then
				m = 255
			end
			out[y * gw + x + 1] = m
		end
	end
	return out
end

-- Floyd–Steinberg: approximate grey levels with on/off ink only.
local function ditherMask(L, gw, gh, threshold)
	local work = {}
	for i = 1, gw * gh do
		work[i] = L[i]
	end
	local mask = {}
	local t = 255 * threshold
	for y = 0, gh - 1 do
		for x = 0, gw - 1 do
			local i = y * gw + x + 1
			local old = work[i]
			local new = old < t and 0 or 255
			mask[i] = new == 0
			local err = old - new
			local function spread(nx, ny, f)
				if nx < 0 or nx >= gw or ny < 0 or ny >= gh then
					return
				end
				local j = ny * gw + nx + 1
				work[j] = work[j] + err * f
			end
			spread(x + 1, y, 7 / 16)
			spread(x - 1, y + 1, 3 / 16)
			spread(x, y + 1, 5 / 16)
			spread(x + 1, y + 1, 1 / 16)
		end
	end
	return mask
end

local function gridDims(img, opts)
	local gw = opts.gridW
	local gh = opts.gridH
	if gw == 0 then
		gw = nil
	end
	if gh == 0 then
		gh = nil
	end
	if not gw and not gh then
		-- default: keep the longest side at 64 dots, keep the aspect ratio
		local biggest = max(img.w, img.h)
		local scale = min(1, 64 / biggest)
		gw = max(1, floor(img.w * scale + 0.5))
		gh = max(1, floor(img.h * scale + 0.5))
	end
	if gw and not gh then
		if opts.fit == "contain" or opts.fit == nil then
			gh = max(1, floor(gw * img.h / img.w + 0.5))
		else
			gh = gw
		end
	end
	if gh and not gw then
		gw = max(1, floor(gh * img.w / img.h + 0.5))
	end
	gw = max(1, floor(gw))
	gh = max(1, floor(gh))
	return gw, gh
end

--[[
	Build a draw plan.

	opts:
	  gridW, gridH        target resolution in brush dots
	  fit                 "contain" (keep aspect) | "stretch"
	  threshold           0..1, luminance below this = ink (default 0.5)
	  invert              swap ink/paper
	  edges               keep only Sobel edges (line-art mode)
	  dither              Floyd–Steinberg before thresholding
	  palette             array of hex strings/numbers → per-cell nearest colour
	  solid               draw paper cells too (needs palette/solid colour)
]]
function Image.plan(img, opts)
	opts = opts or {}
	local gw, gh = gridDims(img, opts)
	local R, G, B = Image.sample(img, gw, gh, true)

	local L = {}
	for i = 1, gw * gh do
		L[i] = Image.luma(R[i], G[i], B[i])
	end

	if opts.edges then
		L = sobel(L, gw, gh)
		-- edge magnitude is "ink strength": high = line
		for i = 1, gw * gh do
			L[i] = 255 - L[i]
		end
	end

	local threshold = opts.threshold
	if threshold == nil then
		threshold = 0.5
	end

	local mask
	if opts.dither then
		mask = ditherMask(L, gw, gh, threshold)
	else
		mask = {}
		local t = 255 * threshold
		for i = 1, gw * gh do
			mask[i] = L[i] < t
		end
	end
	if opts.invert then
		for i = 1, gw * gh do
			mask[i] = not mask[i]
		end
	end

	local palette = opts.palette
	local pal = nil
	if palette and #palette > 0 then
		pal = {}
		for i = 1, #palette do
			local r, g, b = hexToRgb(palette[i])
			pal[i] = { r = r, g = g, b = b, hex = palette[i] }
		end
	end

	local colorIdx = {}
	if pal then
		for i = 1, gw * gh do
			local best, bestD = 1, math.huge
			for p = 1, #pal do
				local dr, dg, db = R[i] - pal[p].r, G[i] - pal[p].g, B[i] - pal[p].b
				local d = dr * dr + dg * dg + db * db
				if d < bestD then
					bestD, best = d, p
				end
			end
			colorIdx[i] = best
		end
	end

	if opts.solid then
		for i = 1, gw * gh do
			mask[i] = true
		end
	end

	-- runs per row for line/stroke modes
	local runs, ink = {}, 0
	for y = 0, gh - 1 do
		local startX = nil
		for x = 0, gw do
			local on = false
			if x < gw then
				local i = y * gw + x + 1
				on = mask[i]
				if on then
					ink = ink + 1
				end
			end
			if on and not startX then
				startX = x
			elseif (not on) and startX then
				local first = y * gw + startX + 1
				local last = y * gw + x
				-- split a run when the palette colour changes
				if pal then
					local runStart = startX
					local curColor = colorIdx[first]
					for xx = startX + 1, x do
						local ci = colorIdx[y * gw + xx]
						if ci ~= curColor then
							runs[#runs + 1] = { row = y, x0 = runStart, x1 = xx - 2, color = curColor }
							runStart, curColor = xx - 1, ci
						end
					end
					runs[#runs + 1] = { row = y, x0 = runStart, x1 = x - 1, color = curColor }
				else
					runs[#runs + 1] = { row = y, x0 = startX, x1 = x - 1 }
				end
				startX = nil
			end
		end
	end

	return {
		gw = gw,
		gh = gh,
		mask = mask,
		luma = L,
		rgb = { r = R, g = G, b = B },
		colorIdx = colorIdx,
		palette = pal,
		runs = runs,
		ink = ink,
		total = gw * gh,
	}
end

return Image
