--!nocheck
--[[
	Image Canvas Drawer — paste a picture and let it draw itself on a Roblox
	canvas (Free Draw, Spray Paint, Draw & Donate, sketch pads, anything that
	takes mouse input).

	Load:
		loadstring(game:HttpGet("{url}"))()

	Hotkeys:
		RightShift  show / hide the panel
		P           pause / resume
		V           stop

	Everything runs client-side through your executor's mouse functions; the
	game only ever sees ordinary clicks. See README.md for the full manual.
]]

-- ===== src/png.lua =====
local PNG = (function()
-- Pure-Lua PNG decoder (no external libs). Lua 5.1+/Luau compatible subset.
-- Returns: width, height, r, g, b, a  (flat 1-based tables, index = y*width+x+1)

local PNG = {}

local byte = string.byte
local sub = string.sub
local floor = math.floor
local concat = table.concat
local unpack = table.unpack or unpack
local char = string.char

local function u32(s, i)
	return ((byte(s, i) * 256 + byte(s, i + 1)) * 256 + byte(s, i + 2)) * 256 + byte(s, i + 3)
end

local function u16(s, i)
	return byte(s, i) * 256 + byte(s, i + 1)
end

-- ============================================================ inflate (RFC1951)

local P2 = {}
do
	local v = 1
	for i = 0, 40 do
		P2[i] = v
		v = v * 2
	end
end

local function inflate(startpos, src)
	local sp = startpos
	local bitbuf, bitcnt = 0, 0

	local function need(n)
		while bitcnt < n do
			local b = byte(src, sp)
			if not b then
				error("inflate: truncated stream", 0)
			end
			sp = sp + 1
			bitbuf = bitbuf + b * P2[bitcnt]
			bitcnt = bitcnt + 8
		end
	end

	local function getbits(n)
		if n == 0 then
			return 0
		end
		need(n)
		local p = P2[n]
		local v = bitbuf % p
		bitbuf = (bitbuf - v) / p
		bitcnt = bitcnt - n
		return v
	end

	-- output
	local out, outn = {}, 0
	local function emit(v)
		outn = outn + 1
		out[outn] = v
	end

	-- huffman: count[] (0..15), symbol[] (0-based values)
	local function construct(count, symbol, lengths, n)
		for i = 0, 15 do
			count[i] = 0
		end
		for i = 1, n do
			local l = lengths[i]
			count[l] = count[l] + 1
		end
		if count[0] == n then
			return 0
		end
		local left = 1
		for len = 1, 15 do
			left = left * 2 - count[len]
			if left < 0 then
				error("inflate: over-subscribed code", 0)
			end
		end
		local offs = {}
		offs[1] = 1
		for len = 1, 14 do
			offs[len + 1] = offs[len] + count[len]
		end
		for sym = 1, n do
			local l = lengths[sym]
			if l ~= 0 then
				symbol[offs[l]] = sym - 1
				offs[l] = offs[l] + 1
			end
		end
		return left
	end

	local function decode(count, symbol)
		local code, first, index = 0, 0, 0
		for len = 1, 15 do
			code = code + getbits(1)
			local c = count[len]
			if code - c < first then
				return symbol[index + (code - first) + 1]
			end
			index = index + c
			first = (first + c) * 2
			code = code * 2
		end
		error("inflate: bad huffman code", 0)
	end

	local lencodeC, lencodeS = {}, {}
	local distcodeC, distcodeS = {}, {}
	local lengthBase = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
	local lengthExtra = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
	local distBase = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
	local distExtra = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }

	local fixedLit, fixedDist
	local function buildFixed()
		if fixedLit then
			return
		end
		fixedLit = {}
		local lens = {}
		for i = 1, 288 do
			if i <= 144 then
				lens[i] = 8
			elseif i <= 256 then
				lens[i] = 9
			elseif i <= 280 then
				lens[i] = 7
			else
				lens[i] = 8
			end
		end
		construct(lencodeC, lencodeS, lens, 288)
		for i = 1, 30 do
			lens[i] = 5
		end
		construct(distcodeC, distcodeS, lens, 30)
		fixedDist = true
	end

	local clenOrder = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

	local last = 0
	while last == 0 do
		last = getbits(1)
		local btype = getbits(2)
		if btype == 0 then
			-- stored
			bitbuf, bitcnt = 0, 0
			local len = byte(src, sp) + byte(src, sp + 1) * 256
			local nlen = byte(src, sp + 2) + byte(src, sp + 3) * 256
			if (len + nlen) % 65536 ~= 65535 then
				error("inflate: bad stored block length", 0)
			end
			sp = sp + 4
			for i = 1, len do
				emit(byte(src, sp + i - 1))
			end
			sp = sp + len
		elseif btype == 1 then
			if not fixedLit then
				buildFixed()
			end
			while true do
				local sym = decode(lencodeC, lencodeS)
				if sym < 256 then
					emit(sym)
				elseif sym == 256 then
					break
				else
					local li = sym - 256
					local length = lengthBase[li] + getbits(lengthExtra[li])
					local dsym = decode(distcodeC, distcodeS) + 1
					local dist = distBase[dsym] + getbits(distExtra[dsym])
					local from = outn - dist + 1
					if from < 1 then
						error("inflate: distance too far back", 0)
					end
					for _ = 1, length do
						outn = outn + 1
						out[outn] = out[from]
						from = from + 1
					end
				end
			end
		elseif btype == 2 then
			local hlit = getbits(5) + 257
			local hdist = getbits(5) + 1
			local hclen = getbits(4) + 4
			local clens = {}
			for i = 1, 19 do
				clens[i] = 0
			end
			for i = 1, hclen do
				clens[clenOrder[i] + 1] = getbits(3)
			end
			local cc, cs = {}, {}
			construct(cc, cs, clens, 19)
			local lens = {}
			local i = 1
			while i <= hlit + hdist do
				local sym = decode(cc, cs)
				if sym < 16 then
					lens[i] = sym
					i = i + 1
				elseif sym == 16 then
					if i == 1 then
						error("inflate: repeat with no previous", 0)
					end
					local prev = lens[i - 1]
					for _ = 1, 3 + getbits(2) do
						lens[i] = prev
						i = i + 1
					end
				elseif sym == 17 then
					for _ = 1, 3 + getbits(3) do
						lens[i] = 0
						i = i + 1
					end
				else
					for _ = 1, 11 + getbits(7) do
						lens[i] = 0
						i = i + 1
					end
				end
			end
			local litLens, distLens = {}, {}
			for k = 1, hlit do
				litLens[k] = lens[k]
			end
			for k = 1, hdist do
				distLens[k] = lens[hlit + k] or 0
			end
			construct(lencodeC, lencodeS, litLens, hlit)
			construct(distcodeC, distcodeS, distLens, hdist)
			while true do
				local sym = decode(lencodeC, lencodeS)
				if sym < 256 then
					emit(sym)
				elseif sym == 256 then
					break
				else
					local li = sym - 256
					if not lengthBase[li] then
						error("inflate: bad length symbol " .. tostring(sym), 0)
					end
					local length = lengthBase[li] + getbits(lengthExtra[li])
					local dsym = decode(distcodeC, distcodeS) + 1
					local dist = distBase[dsym] + getbits(distExtra[dsym])
					local from = outn - dist + 1
					if from < 1 then
						error("inflate: distance too far back", 0)
					end
					for _ = 1, length do
						outn = outn + 1
						out[outn] = out[from]
						from = from + 1
					end
				end
			end
		else
			error("inflate: bad block type", 0)
		end
	end

	local parts = {}
	for i = 1, outn, 128 do
		local hi = i + 127
		if hi > outn then
			hi = outn
		end
		parts[#parts + 1] = char(unpack(out, i, hi))
	end
	return concat(parts)
end

-- ============================================================ PNG

local function paeth(a, b, c)
	local p = a + b - c
	local pa, pb, pc = math.abs(p - a), math.abs(p - b), math.abs(p - c)
	if pa <= pb and pa <= pc then
		return a
	elseif pb <= pc then
		return b
	end
	return c
end

local CHANNELS = { [0] = 1, [2] = 3, [3] = 1, [4] = 2, [6] = 4 }

function PNG.decode(bytes)
	if type(bytes) ~= "string" or #bytes < 8 or sub(bytes, 2, 4) ~= "PNG" then
		error("not a PNG", 0)
	end
	local pos = 9
	local width, height, depth, colortype, interlace
	local idat = {}
	local plte, trns
	while pos <= #bytes do
		local len = u32(bytes, pos)
		local ctype = sub(bytes, pos + 4, pos + 7)
		local dataStart = pos + 8
		if ctype == "IHDR" then
			width = u32(bytes, dataStart)
			height = u32(bytes, dataStart + 4)
			depth = byte(bytes, dataStart + 8)
			colortype = byte(bytes, dataStart + 9)
			interlace = byte(bytes, dataStart + 12)
		elseif ctype == "PLTE" then
			plte = sub(bytes, dataStart, dataStart + len - 1)
		elseif ctype == "tRNS" then
			trns = sub(bytes, dataStart, dataStart + len - 1)
		elseif ctype == "IDAT" then
			idat[#idat + 1] = sub(bytes, dataStart, dataStart + len - 1)
		elseif ctype == "IEND" then
			break
		end
		pos = dataStart + len + 4
	end
	if not width or not height then
		error("PNG: missing IHDR", 0)
	end
	if interlace ~= 0 then
		error("PNG: interlaced images are not supported (re-save without interlace)", 0)
	end
	local channels = CHANNELS[colortype]
	if not channels then
		error("PNG: unsupported color type " .. tostring(colortype), 0)
	end
	if not (depth == 1 or depth == 2 or depth == 4 or depth == 8 or depth == 16) then
		error("PNG: unsupported bit depth " .. tostring(depth), 0)
	end

	local raw = inflate(3, concat(idat)) -- zlib header is 2 bytes; deflate starts at byte 3

	local bitsPerPixel = channels * depth
	local bpp = math.max(1, floor(bitsPerPixel / 8))
	local stride = floor((width * bitsPerPixel + 7) / 8)
	local expected = height * (stride + 1)
	if #raw < expected then
		error("PNG: short pixel data (" .. #raw .. " < " .. expected .. ")", 0)
	end

	-- unfilter into a byte table
	local rows = {}
	local prev = {}
	for i = 1, stride do
		prev[i] = 0
	end
	local p = 1
	for y = 1, height do
		local ftype = byte(raw, p)
		p = p + 1
		local cur = {}
		for i = 1, stride do
			cur[i] = byte(raw, p + i - 1)
		end
		p = p + stride
		if ftype == 1 then
			for i = bpp + 1, stride do
				cur[i] = (cur[i] + cur[i - bpp]) % 256
			end
		elseif ftype == 2 then
			for i = 1, stride do
				cur[i] = (cur[i] + prev[i]) % 256
			end
		elseif ftype == 3 then
			for i = 1, stride do
				local left = i > bpp and cur[i - bpp] or 0
				cur[i] = (cur[i] + floor((left + prev[i]) / 2)) % 256
			end
		elseif ftype == 4 then
			for i = 1, stride do
				local left = i > bpp and cur[i - bpp] or 0
				local ul = i > bpp and prev[i - bpp] or 0
				cur[i] = (cur[i] + paeth(left, prev[i], ul)) % 256
			end
		elseif ftype ~= 0 then
			error("PNG: bad filter type " .. tostring(ftype), 0)
		end
		rows[y] = cur
		prev = cur
	end

	-- extract pixels
	local n = width * height
	local R, G, B, A = {}, {}, {}, {}
	local maxv = 2 ^ depth - 1
	local scale = depth == 16 and 1 / 256 or 1
	local function sample(cur, index) -- 0-based sample index within the row
		if depth == 8 then
			return cur[index + 1]
		elseif depth == 16 then
			return cur[index * 2 + 1] * 256 + cur[index * 2 + 2]
		else
			local bitPos = index * depth
			local bytePos = floor(bitPos / 8) + 1
			local shift = 8 - depth - (bitPos % 8)
			local v = floor(cur[bytePos] / (2 ^ shift)) % (2 ^ depth)
			return v
		end
	end

	-- fast path: 8-bit samples can be read straight out of the unfiltered rows
	if depth == 8 then
		if colortype == 2 then
			for y = 1, height do
				local cur = rows[y]
				local base = (y - 1) * width + 1
				local o = 1
				for x = 0, width - 1 do
					local i = base + x
					R[i], G[i], B[i], A[i] = cur[o], cur[o + 1], cur[o + 2], 255
					o = o + 3
				end
			end
		elseif colortype == 6 then
			for y = 1, height do
				local cur = rows[y]
				local base = (y - 1) * width + 1
				local o = 1
				for x = 0, width - 1 do
					local i = base + x
					R[i], G[i], B[i], A[i] = cur[o], cur[o + 1], cur[o + 2], cur[o + 3]
					o = o + 4
				end
			end
		elseif colortype == 0 then
			for y = 1, height do
				local cur = rows[y]
				local base = (y - 1) * width + 1
				for x = 0, width - 1 do
					local v = cur[x + 1]
					local i = base + x
					R[i], G[i], B[i], A[i] = v, v, v, 255
				end
			end
		elseif colortype == 3 then
			for y = 1, height do
				local cur = rows[y]
				local base = (y - 1) * width + 1
				for x = 0, width - 1 do
					local idx = cur[x + 1]
					local i = base + x
					R[i] = byte(plte, idx * 3 + 1) or 0
					G[i] = byte(plte, idx * 3 + 2) or 0
					B[i] = byte(plte, idx * 3 + 3) or 0
					A[i] = (trns and byte(trns, idx + 1)) or 255
				end
			end
		else -- 4: gray + alpha
			for y = 1, height do
				local cur = rows[y]
				local base = (y - 1) * width + 1
				local o = 1
				for x = 0, width - 1 do
					local i = base + x
					local v, av = cur[o], cur[o + 1]
					R[i], G[i], B[i], A[i] = v, v, v, av
					o = o + 2
				end
			end
		end
		return width, height, R, G, B, A
	end

	for y = 1, height do
		local cur = rows[y]
		for x = 0, width - 1 do
			local i = (y - 1) * width + x + 1
			local r, g, b, a
			if colortype == 0 then
				local v = sample(cur, x)
				r = depth == 16 and floor(v * scale) or floor(v * 255 / maxv)
				g, b, a = r, r, 255
			elseif colortype == 2 then
				r = sample(cur, x * 3)
				g = sample(cur, x * 3 + 1)
				b = sample(cur, x * 3 + 2)
				r, g, b = floor(r * scale), floor(g * scale), floor(b * scale)
				a = 255
			elseif colortype == 3 then
				local idx = sample(cur, x)
				r = byte(plte, idx * 3 + 1) or 0
				g = byte(plte, idx * 3 + 2) or 0
				b = byte(plte, idx * 3 + 3) or 0
				a = (trns and byte(trns, idx + 1)) or 255
			elseif colortype == 4 then
				local v = sample(cur, x * 2)
				local av = sample(cur, x * 2 + 1)
				r = depth == 16 and floor(v * scale) or floor(v * 255 / maxv)
				g, b = r, r
				a = depth == 16 and floor(av * scale) or floor(av * 255 / maxv)
			else -- 6
				r = sample(cur, x * 4)
				g = sample(cur, x * 4 + 1)
				b = sample(cur, x * 4 + 2)
				a = sample(cur, x * 4 + 3)
				r, g, b, a = floor(r * scale), floor(g * scale), floor(b * scale), floor(a * scale)
			end
			R[i], G[i], B[i], A[i] = r, g, b, a
		end
	end
	return width, height, R, G, B, A
end

PNG._inflate = function(bytes, pos)
	return inflate(pos, bytes)
end

return PNG
end)()

-- ===== src/image.lua =====
local Image = (function()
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
end)()

-- ===== src/exec.lua =====
local Exec = (function()
--[[
	exec.lua — executor bridge.

	Everything here is optional: each helper resolves at runtime, tries the
	common executor names, and degrades gracefully so the drawer still works
	(manually) on a bare executor.
]]

local Exec = {}

local function first(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v ~= nil then
			return v
		end
	end
	return nil
end

local function resolve(names)
	for i = 1, #names do
		local ok, fn = pcall(function()
			return rawget(getfenv and getfenv() or _G, names[i])
		end)
		if ok and type(fn) == "function" then
			return fn, names[i]
		end
		local ok2, fn2 = pcall(function()
			return _G[names[i]]
		end)
		if ok2 and type(fn2) == "function" then
			return fn2, names[i]
		end
	end
	return nil
end

function Exec.setup()
	Exec.request = resolve({ "request", "http_request", "syn", "http" })
end

-- Some executors expose syn.request / http.request as a table field, others as
-- a bare function. Normalise both into Exec.httpGet(url) -> body, status.
local function callRequest(url, headers)
	local fn = Exec.request
	if not fn then
		return nil, "no request/http_request available"
	end
	local opts = { Url = url, Method = "GET" }
	if headers then
		opts.Headers = headers
	end
	local ok, res = pcall(fn, opts)
	if ok and type(res) == "table" and type(res.Body) == "string" then
		return res.Body, res.StatusCode
	end
	-- http.request style: http.request({Url=...}) returns table too; bare fn style:
	local ok2, body = pcall(fn, url)
	if ok2 and type(body) == "string" then
		return body, 200
	end
	return nil, tostring(res)
end

local function httpGetFromGame(url)
	local ok, body = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok and type(body) == "string" and #body > 0 then
		return body, 200
	end
	return nil, "game:HttpGet failed"
end

function Exec.httpGet(url, headers)
	Exec.setup()
	local body, status = callRequest(url, headers)
	if body and #body > 0 then
		return body, status
	end
	local body2, status2 = httpGetFromGame(url)
	if body2 then
		return body2, status2
	end
	error("HTTP request failed: " .. tostring(status) .. " / " .. tostring(status2), 0)
end

function Exec.mkdir(path)
	local fn = resolve({ "makefolder", "make_folder", "createfolder" })
	if fn then
		pcall(fn, path)
	end
end

function Exec.write(path, data)
	local fn = resolve({ "writefile", "write_file", "savefile" })
	if not fn then
		return false
	end
	local ok = pcall(fn, path, data)
	return ok
end

function Exec.read(path)
	local fn = resolve({ "readfile", "read_file", "loadfile" })
	if not fn then
		return nil
	end
	local ok, data = pcall(fn, path)
	if ok and type(data) == "string" then
		return data
	end
	return nil
end

function Exec.exists(path)
	local fn = resolve({ "isfile", "file_exists", "isfileexists" })
	if fn then
		local ok, res = pcall(fn, path)
		return ok and res == true
	end
	-- fall back to trying to read it
	return Exec.read(path) ~= nil
end

function Exec.asset(path)
	local fn = resolve({ "getcustomasset", "getsynasset", "getasset" })
	if not fn then
		return nil
	end
	local ok, url = pcall(fn, path)
	if ok and type(url) == "string" then
		return url
	end
	return nil
end

function Exec.mouse(fnName)
	return resolve(fnName and { fnName } or {})
end

function Exec.named(names)
	return resolve(names)
end

function Exec.copy(text)
	local fn = resolve({ "setclipboard", "toclipboard", "set_clipboard" })
	if fn then
		pcall(fn, text)
		return true
	end
	return false
end

function Exec.identify()
	local fn = resolve({ "identifyexecutor", "getexecutorname" })
	if fn then
		local ok, name = pcall(fn)
		if ok and name then
			return tostring(name)
		end
	end
	return "unknown"
end

function Exec.hasDrawing()
	if Drawing and type(Drawing.new) == "function" then
		return true
	end
	local ok, d = pcall(function()
		return Drawing
	end)
	return ok and d ~= nil
end

function Exec.notify(text, duration)
	local fn = resolve({ "notify", "Notification" })
	if fn then
		pcall(fn, text)
		return
	end
	local ok = pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = "画布自动绘图",
			Text = tostring(text),
			Duration = duration or 4,
		})
	end)
end

Exec.first = first

return Exec
end)()

-- ===== src/canvas.lua =====
local Canvas = (function()
--[[
	canvas.lua — where the picture goes on screen.

	A "rect" is a plain table { x0, y0, x1, y1 } in viewport pixels:
	x0 < x1 (left→right) and y0 < y1 (top→bottom).

	Mapper math here is pure (no Roblox calls), the acquisition helpers at the
	bottom do touch the engine.
]]

local Canvas = {}

local floor, abs = math.floor, math.abs

function Canvas.normalize(x0, y0, x1, y1)
	if x0 > x1 then
		x0, x1 = x1, x0
	end
	if y0 > y1 then
		y0, y1 = y1, y0
	end
	return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

function Canvas.width(rect)
	return rect.x1 - rect.x0
end

function Canvas.height(rect)
	return rect.y1 - rect.y0
end

function Canvas.isValid(rect)
	return rect ~= nil and rect.x1 - rect.x0 >= 2 and rect.y1 - rect.y0 >= 2
end

--[[
	mapper(gx, gy) -> screenX, screenY   (cell centres, 0-based cell coords)

	opts:
	  rotate   0 | 90 | 180 | 270   (rotate the picture inside the rect)
	  flipX, flipY                  (mirror after rotation)
	  inset                         pixels trimmed off every edge (frame border)
]]
function Canvas.makeMapper(rect, gw, gh, opts)
	opts = opts or {}
	local inset = opts.inset or 0
	local x0, y0 = rect.x0 + inset, rect.y0 + inset
	local x1, y1 = rect.x1 - inset, rect.y1 - inset
	local rotate = ((opts.rotate or 0) % 360)
	-- the drawing grid may be swapped by a 90/270 rotation
	local swap = rotate == 90 or rotate == 270
	local cx, cy
	if swap then
		cx, cy = gh, gw
	else
		cx, cy = gw, gh
	end

	local function map(gx, gy)
		local u = (gx + 0.5) / gw
		local v = (gy + 0.5) / gh
		if rotate == 90 then
			u, v = 1 - v, u
		elseif rotate == 180 then
			u, v = 1 - u, 1 - v
		elseif rotate == 270 then
			u, v = v, 1 - u
		end
		if opts.flipX then
			u = 1 - u
		end
		if opts.flipY then
			v = 1 - v
		end
		return x0 + u * (x1 - x0), y0 + v * (y1 - y0)
	end

	return map, cx, cy
end

-- How many brush dots fit in a rect for a given spacing (px per dot).
function Canvas.gridFromSpacing(rect, spacing)
	spacing = spacing or 8
	local gw = floor(Canvas.width(rect) / spacing)
	local gh = floor(Canvas.height(rect) / spacing)
	if gw < 1 then
		gw = 1
	end
	if gh < 1 then
		gh = 1
	end
	return gw, gh
end

-- ============================================================ engine side

local function playerGuiRoot()
	local players = game:GetService("Players")
	local plr = players.LocalPlayer
	if not plr then
		return nil
	end
	return plr:FindFirstChildOfClass("PlayerGui")
end

function Canvas.viewportSize()
	local cam = workspace.CurrentCamera
	if cam and cam.ViewportSize then
		return cam.ViewportSize.X, cam.ViewportSize.Y
	end
	return 1920, 1080
end

function Canvas.guiInsetY()
	local ok, inset = pcall(function()
		return game:GetService("GuiService"):GetGuiInset()
	end)
	if ok and inset and inset.Y then
		return inset.Y
	end
	return 36
end

-- Rects for ScreenGui-based canvases (mobile drawing apps draw into a Frame,
-- not into a part). AbsolutePosition is relative to the GUI inset, while mouse
-- injection works in viewport pixels, so the top bar height is added back.
function Canvas.rectFromGui(obj)
	local ok, pos = pcall(function()
		return obj.AbsolutePosition
	end)
	local okSize, size = pcall(function()
		return obj.AbsoluteSize
	end)
	if not ok or not okSize or size.X < 8 or size.Y < 8 then
		return nil, "no absolute size"
	end
	local offsetY = 0
	local node = obj
	for _ = 1, 8 do
		node = node.Parent
		if not node then
			break
		end
		if node:IsA("ScreenGui") or node.ClassName == "ScreenGui" then
			offsetY = node.IgnoreGuiInset and 0 or Canvas.guiInsetY()
			break
		end
	end
	return {
		x0 = pos.X,
		y0 = pos.Y + offsetY,
		x1 = pos.X + size.X,
		y1 = pos.Y + size.Y + offsetY,
	}, nil
end

function Canvas.mouseLocation()
	local uis = game:GetService("UserInputService")
	local ok, pos = pcall(function()
		return uis:GetMouseLocation()
	end)
	if ok and pos then
		return pos.X, pos.Y
	end
	return 0, 0
end

function Canvas.partByName(name, parent)
	parent = parent or workspace
	local ok, found = pcall(function()
		return parent:FindFirstChild(name, true)
	end)
	if ok and found and found:IsA("BasePart") then
		return found
	end
	-- fall back to a descender scan for SurfaceGui canvases
	local best = nil
	local ok2 = pcall(function()
		for _, obj in ipairs(parent:GetDescendants()) do
			if obj:IsA("BasePart") and (obj.Name == name or (name == "" and obj.Name:lower():find("canvas"))) then
				best = obj
				break
			end
		end
	end)
	return ok2 and best or nil
end

-- Project a part's face that points at the camera; returns rect + axis info.
function Canvas.rectFromPart(part, pad)
	local cam = workspace.CurrentCamera
	if not cam then
		return nil, "no camera"
	end
	local cf = part.CFrame
	local toCam = cam.CFrame.Position - part.Position
	if toCam.Magnitude < 1e-3 then
		return nil, "camera inside the canvas"
	end
	local d = cf:VectorToObjectSpace(toCam)

	local axes = {
		{ name = "X", dist = abs(d.X), size = part.Size.X },
		{ name = "Y", dist = abs(d.Y), size = part.Size.Y },
		{ name = "Z", dist = abs(d.Z), size = part.Size.Z },
	}
	table.sort(axes, function(a, b)
		return a.dist > b.dist
	end)
	local normalAxis = axes[1]
	local sign = 1
	if (normalAxis.name == "X" and d.X < 0) or (normalAxis.name == "Y" and d.Y < 0) or (normalAxis.name == "Z" and d.Z < 0) then
		sign = -1
	end

	local function unit(name)
		if name == "X" then
			return cf:VectorToWorldSpace(Vector3.new(1, 0, 0))
		elseif name == "Y" then
			return cf:VectorToWorldSpace(Vector3.new(0, 1, 0))
		end
		return cf:VectorToWorldSpace(Vector3.new(0, 0, 1))
	end

	local normal = unit(normalAxis.name) * sign
	local aVec, bVec = unit(axes[2].name), unit(axes[3].name)
	local center = part.Position + normal * (normalAxis.size / 2)
	local ha, hb = axes[2].size / 2, axes[3].size / 2

	local corners = {
		center + aVec * ha + bVec * hb,
		center + aVec * ha - bVec * hb,
		center - aVec * ha - bVec * hb,
		center - aVec * ha + bVec * hb,
	}
	local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
	for i = 1, 4 do
		local p, onScreen = cam:WorldToViewportPoint(corners[i])
		if p.Z <= 0 then
			return nil, "canvas is behind the camera"
		end
		minX, maxX = math.min(minX, p.X), math.max(maxX, p.X)
		minY, maxY = math.min(minY, p.Y), math.max(maxY, p.Y)
	end

	-- orientation: does the in-plane A axis point right on screen, B axis down?
	local pc = cam:WorldToViewportPoint(center)
	local pa = cam:WorldToViewportPoint(center + aVec)
	local pb = cam:WorldToViewportPoint(center + bVec)
	local flipX = (pa.X - pc.X) < 0
	local flipY = (pb.Y - pc.Y) > 0

	local padPx = pad or 0
	local rect = Canvas.normalize(minX + padPx, minY + padPx, maxX - padPx, maxY - padPx)
	return rect, {
		flipX = flipX,
		flipY = flipY,
		part = part,
		face = normalAxis.name,
		worldSize = { axes[2].size, axes[3].size },
	}
end

return Canvas
end)()

-- ===== src/scout.lua =====
local Scout = (function()
--[[
	scout.lua — find the drawing surface in an unknown place.

	Instead of guessing a part name, walk the workspace, score everything that
	looks like a canvas (flat, large, canvas-ish name, SurfaceGui/Decal/Texture,
	facing the camera) and hand back the ones that can be projected to screen.
]]

local Scout = {}

local KEYWORDS = {
	"canvas", "draw", "drawing", "paint", "painting", "art", "board", "sketch",
	"paper", "whiteboard", "easel", "poster", "billboard", "sign", "pixel",
	"画", "画板", "画布", "涂鸦",
}

local GENERIC_NAMES = {
	part = true, baseplate = true, terrain = true, handle = true, head = true,
	torso = true, humanoidrootpart = true, mesh = true, model = true, block = true,
	wedge = true, sphere = true, cylinder = true, union = true, negate = true,
	door = true, wall = true, floor = true, roof = true, glass = true, brick = true,
}

local function dimension(part)
	local s = part.Size
	local t = { s.X, s.Y, s.Z }
	table.sort(t, function(a, b)
		return a > b
	end)
	return t[1], t[2], t[3]
end

local function nameScore(name)
	local lower = tostring(name):lower()
	for _, kw in ipairs(KEYWORDS) do
		if lower:find(kw, 1, true) then
			return 25
		end
	end
	return 0
end

local function surfaceScore(part)
	local ok, has = pcall(function()
		for _, child in ipairs(part:GetChildren()) do
			local c = child.ClassName
			if c == "SurfaceGui" or c == "Decal" or c == "Texture" or c == "SurfaceAppearance" then
				return true
			end
		end
		return false
	end)
	return ok and has
end

local function facingScore(part, camPos, normalAxis)
	local ok, face, dot = pcall(function()
		local toCam = camPos - part.Position
		local localDir = part.CFrame:VectorToObjectSpace(toCam)
		local v
		if normalAxis == "X" then
			v = localDir.X
		elseif normalAxis == "Y" then
			v = localDir.Y
		else
			v = localDir.Z
		end
		local len = toCam.Magnitude
		if len < 1e-3 then
			return 0
		end
		return math.abs(v) / len
	end)
	if not ok or not face then
		return 0
	end
	return face
end

-- Returns score, reasons[], and the axis the camera is looking at.
function Scout.scorePart(part, camPos)
	local score, why = 0, {}
	local d1, d2, d3 = dimension(part)
	if d1 <= 0 then
		return 0, why, "Z"
	end
	local flatness = d3 / d1
	if flatness <= 0.15 then
		score = score + 40
		why[#why + 1] = "very flat"
	elseif flatness <= 0.35 then
		score = score + 25
		why[#why + 1] = "flat"
	end
	local area = d1 * d2
	local areaScore = math.min(25, area / 250)
	score = score + areaScore
	if area >= 50 then
		why[#why + 1] = string.format("area %.0f", area)
	end
	local kw = nameScore(part.Name)
	if kw > 0 then
		score = score + kw
		why[#why + 1] = "name"
	end
	if surfaceScore(part) then
		score = score + 15
		why[#why + 1] = "surface gui"
	end
	-- which face points at the camera
	local localDir
	local okDir = pcall(function()
		localDir = part.CFrame:VectorToObjectSpace(camPos - part.Position)
	end)
	local normalAxis = "Z"
	if okDir and localDir then
		local ax, ay, az = math.abs(localDir.X), math.abs(localDir.Y), math.abs(localDir.Z)
		if ax >= ay and ax >= az then
			normalAxis = "X"
		elseif ay >= az then
			normalAxis = "Y"
		end
	end
	local face = facingScore(part, camPos, normalAxis)
	if face > 0.6 then
		score = score + 20
		why[#why + 1] = "faces camera"
	elseif face > 0.3 then
		score = score + 10
		why[#why + 1] = "angled"
	end
	if part.Anchored then
		score = score + 5
	end
	if part.Transparency and part.Transparency >= 0.95 then
		score = score - 40
		why[#why + 1] = "invisible"
	end
	if part.Size.Magnitude < 2 then
		score = score - 30
		why[#why + 1] = "tiny"
	end
	return score, why, normalAxis
end

local function isOwnCharacter(part, character)
	if not character then
		return false
	end
	local node = part
	for _ = 1, 6 do
		if node == nil then
			return false
		end
		if node == character then
			return true
		end
		node = node.Parent
	end
	return false
end

local function viewport()
	return Canvas.viewportSize()
end

local function screenFit(rect)
	local vw, vh = viewport()
	local x0 = math.max(rect.x0, 0)
	local y0 = math.max(rect.y0, 0)
	local x1 = math.min(rect.x1, vw)
	local y1 = math.min(rect.y1, vh)
	if x1 <= x0 or y1 <= y0 then
		return 0, 0
	end
	local area = (rect.x1 - rect.x0) * (rect.y1 - rect.y0)
	local visible = (x1 - x0) * (y1 - y0)
	return visible / area, visible / (vw * vh)
end

-- GUI canvases: mobile drawing games paint into a Frame/ImageLabel, so those
-- beat any part in the workspace.
local function inOwnGui(obj)
	local node = obj
	for _ = 1, 10 do
		if not node then
			return false
		end
		local name = node.Name
		if name == "ImageCanvasDrawer" or name == "ImageCanvasDrawerRect" then
			return true
		end
		node = node.Parent
	end
	return false
end

function Scout.scoreGui(obj)
	local size = obj.AbsoluteSize
	if not size or size.X < 40 or size.Y < 40 then
		return 0
	end
	local vw, vh = viewport()
	local coverage = (size.X * size.Y) / (vw * vh)
	if coverage < 0.05 or coverage > 0.98 then
		return 0
	end
	local score = 0
	if coverage >= 0.12 then
		score = score + 30
	end
	if coverage >= 0.30 then
		score = score + 15
	end
	local okBg, bg = pcall(function()
		return obj.BackgroundColor3
	end)
	local transparency = obj.BackgroundTransparency or 0
	if okBg and bg and transparency < 0.2 then
		local lum = (bg.R + bg.G + bg.B) / 3
		if lum > 0.55 then
			score = score + 30
		end
	end
	local klass = obj.ClassName
	if klass == "ImageLabel" or klass == "ImageButton" or klass == "ViewportFrame" then
		score = score + 10
	end
	if klass == "TextButton" or klass == "TextLabel" then
		score = score - 25
	end
	if nameScore(obj.Name) > 0 then
		score = score + 20
	end
	local ratio = size.X / size.Y
	if ratio > 0.45 and ratio < 2.4 then
		score = score + 5
	end
	if obj.Visible == false then
		score = score - 60
	end
	return score
end

function Scout.guiCandidates(opts)
	opts = opts or {}
	local list = {}
	local ok = pcall(function()
		local players = game:GetService("Players")
		local plr = players.LocalPlayer
		if not plr then
			return
		end
		local playerGui = plr:FindFirstChildOfClass("PlayerGui")
		if not playerGui then
			return
		end
		for _, obj in ipairs(playerGui:GetDescendants()) do
			local isGui = false
			pcall(function()
				isGui = obj:IsA("GuiObject")
			end)
			if isGui and not inOwnGui(obj) then
				local score = Scout.scoreGui(obj)
				if score >= (opts.minGuiScore or 45) then
					local rect = Canvas.rectFromGui(obj)
					if rect then
						local fit, coverage = screenFit(rect)
						if fit > 0.9 then
							list[#list + 1] = {
								part = nil,
								kind = "gui",
								object = obj,
								rect = rect,
								meta = nil,
								score = score + coverage * 40,
								label = string.format("界面画布 %s  %.0fx%.0f  评分 %.0f", tostring(obj.Name), obj.AbsoluteSize.X, obj.AbsoluteSize.Y, score),
							}
						end
					end
				end
			end
		end
	end)
	if not ok then
		return {}, "gui scan failed"
	end
	return list, nil
end

--[[
	Scout.candidates(opts) -> list of
	  { part, rect, meta, score, label }
	sorted by score, best first. Only parts that project to the screen survive.
]]
local function mergeLists(a, b, cap)
	local out = {}
	for _, item in ipairs(a) do
		out[#out + 1] = item
	end
	for _, item in ipairs(b) do
		out[#out + 1] = item
	end
	table.sort(out, function(x, y)
		return x.score > y.score
	end)
	while #out > (cap or 48) do
		table.remove(out)
	end
	return out
end

function Scout.candidates(opts)
	opts = opts or {}
	local guis = Scout.guiCandidates(opts) or {}
	local cam = workspace.CurrentCamera
	if not cam then
		return {}, "no camera"
	end
	local camPos = cam.CFrame.Position
	local character = nil
	pcall(function()
		local players = game:GetService("Players")
		if players.LocalPlayer then
			character = players.LocalPlayer.Character
		end
	end)

	local limit = opts.limit or 5000
	local minScore = opts.minScore or 35
	local parts = {}
	local ok = pcall(function()
		for _, obj in ipairs(workspace:GetDescendants()) do
			if #parts >= limit then
				break
			end
			if obj:IsA("BasePart") and not isOwnCharacter(obj, character) then
				parts[#parts + 1] = obj
			end
		end
	end)
	if not ok then
		return {}, "workspace scan failed"
	end

	local scored = {}
	for _, part in ipairs(parts) do
		local generic = GENERIC_NAMES[tostring(part.Name):lower()]
		local score, why, axis = Scout.scorePart(part, camPos)
		if generic then
			score = score - 45
			why[#why + 1] = "generic name"
		end
		if score >= minScore then
			scored[#scored + 1] = { part = part, score = score, why = why, axis = axis }
		end
	end
	table.sort(scored, function(a, b)
		return a.score > b.score
	end)

	local list = {}
	local seen = {}
	for _, entry in ipairs(scored) do
		if #list >= (opts.maxParts or 40) then
			break
		end
		local okRect, rect, meta = pcall(Canvas.rectFromPart, entry.part)
		if okRect and rect then
			local fit, coverage = screenFit(rect)
			-- a "canvas" that only partly fits the screen is almost always a wall
			-- or the floor, not the drawing surface
			if fit > 0.75 and coverage > 0.02 and coverage < 1.6 then
				local key = string.format("%d:%d", math.floor(rect.x0 / 8), math.floor(rect.y0 / 8))
				if not seen[key] then
					seen[key] = true
					local s = entry.part.Size
					list[#list + 1] = {
						part = entry.part,
						kind = "part",
						rect = rect,
						meta = meta,
						score = entry.score + coverage * 40,
						label = string.format("%s  %.0fx%.0fx%.0f  评分 %.0f", tostring(entry.part.Name), s.X, s.Y, s.Z, entry.score),
					}
				end
			end
		end
	end
	table.sort(list, function(a, b)
		return a.score > b.score
	end)
	return mergeLists(guis, list, opts.maxTotal or 48), nil
end

return Scout
end)()

-- ===== src/input.lua =====
local Input = (function()
--[[
	input.lua — synthetic mouse input.

	Backends, best first:
	  cursor   mousemoveabs + mouse1down/mouse1up   (real cursor, works with
	           ClickDetectors, mouse.Hit raycasts and drag-to-draw games)
	  vim      VirtualInputManager:SendMouseButtonEvent (coords travel with the
	           click, so hit-testing works even when the cursor does not move)
	  relative mousemoverel + mouse1click          (last resort)

	Pick one with cfg.backend = "auto" | "cursor" | "vim" | "relative".
]]

local Input = {}

local unpack = table.unpack or unpack

local VIM = nil
local absMove, relMove, downFn, upFn, clickFn
local button, extraArg = 0, 1

Input.lastX, Input.lastY = nil, nil
Input.sent = 0
Input.holdDelay = 0

local function grab(names)
	for i = 1, #names do
		local ok, fn = pcall(function()
			return _G[names[i]]
		end)
		if ok and type(fn) == "function" then
			return fn
		end
	end
	return nil
end

local function vimCall(fnName, ...)
	if not VIM then
		VIM = game:GetService("VirtualInputManager")
	end
	local args = { ... }
	local ok, err = pcall(function()
		VIM[fnName](VIM, unpack(args))
	end)
	return ok, err
end

function Input.setup(cfg)
	cfg = cfg or {}
	VIM = nil
	button = cfg.vimButton or 0
	extraArg = cfg.vimArg6 or 1
	Input.holdDelay = cfg.holdDelay or 0
	absMove = grab({ "mousemoveabs", "mousemoveabsolute", "sync_mousemoveabs" })
	relMove = grab({ "mousemoverel", "mousemover", "sync_mousemoverel" })
	downFn = grab({ "mouse1down", "mouse1press", "mousedown", "sync_mouse1down" })
	upFn = grab({ "mouse1up", "mouse1release", "mouseup", "sync_mouse1up" })
	clickFn = grab({ "mouse1click", "click", "sync_mouse1click" })
	Input.backend = cfg.backend or "auto"
	if Input.backend == "auto" then
		if absMove and downFn then
			Input.backend = "cursor"
		else
			Input.backend = "vim"
		end
	end
	if Input.backend == "cursor" and not (absMove and downFn) then
		Input.backend = relMove and clickFn and "relative" or "vim"
	end
	if Input.backend == "relative" and not (relMove and clickFn) then
		Input.backend = "vim"
	end
	return Input.backend
end

function Input.describe()
	return string.format("%s（绝对移动=%s 相对移动=%s 按下=%s 单击=%s）", tostring(Input.backend),
		tostring(absMove ~= nil), tostring(relMove ~= nil), tostring(downFn ~= nil), tostring(clickFn ~= nil))
end

local function vimButtonEvent(x, y, isDown)
	local ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, game, extraArg)
	if not ok then
		ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, game)
	end
	if not ok then
		-- some builds want the GUI container as the 5th argument
		ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, nil, 0)
	end
	return ok
end

function Input.moveTo(x, y)
	if Input.backend == "cursor" then
		pcall(absMove, x, y)
	elseif Input.backend == "relative" then
		if Input.lastX then
			pcall(relMove, x - Input.lastX, y - Input.lastY)
		end
	else
		vimCall("SendMouseMoveEvent", x, y, 0, game)
	end
	Input.lastX, Input.lastY = x, y
	Input.sent = Input.sent + 1
end

function Input.press(x, y)
	Input.moveTo(x, y)
	if Input.backend == "cursor" then
		pcall(downFn)
	else
		vimButtonEvent(x, y, true)
	end
end

function Input.release(x, y)
	if Input.backend == "cursor" then
		pcall(upFn)
	else
		vimButtonEvent(x, y, false)
	end
	Input.sent = Input.sent + 1
end

function Input.click(x, y)
	if Input.backend == "cursor" then
		Input.moveTo(x, y)
		pcall(downFn)
		if Input.holdDelay and Input.holdDelay > 0 then
			task.wait(Input.holdDelay)
		end
		pcall(upFn)
	elseif Input.backend == "relative" then
		Input.moveTo(x, y)
		pcall(clickFn)
	else
		vimButtonEvent(x, y, true)
		if Input.holdDelay and Input.holdDelay > 0 then
			task.wait(Input.holdDelay)
		end
		vimButtonEvent(x, y, false)
	end
	Input.sent = Input.sent + 1
end

return Input
end)()

-- ===== src/loader.lua =====
local Loader = (function()
--[[
	loader.lua — get pixels from anywhere.

	Sources:
	  https://...  direct image URL (or any URL the proxy can fetch)
	  rbxassetid://123456 or 123456   an uploaded Roblox image/decal
	  path/on/disk.png                executor workspace file (readfile)

	Decoding:
	  1. AssetService:CreateEditableImageAsync + ReadPixelsBuffer  (fast, native)
	  2. built-in pure-Lua PNG decoder                             (no asset needed)
]]

local Loader = {}

local function sniffExt(bytes)
	if type(bytes) ~= "string" or #bytes < 8 then
		return "png"
	end
	if bytes:sub(2, 4) == "PNG" then
		return "png"
	end
	if bytes:byte(1) == 0xFF and bytes:byte(2) == 0xD8 then
		return "jpg"
	end
	if bytes:sub(1, 4) == "RIFF" and bytes:sub(9, 12) == "WEBP" then
		return "webp"
	end
	if bytes:sub(1, 3) == "GIF" then
		return "gif"
	end
	return "png"
end

Loader.sniffExt = sniffExt

local function packFromBuffer(buf, w, h)
	local n = w * h
	local R, G, B, A = {}, {}, {}, {}
	local o = 0
	for i = 1, n do
		R[i] = buffer.readu8(buf, o)
		G[i] = buffer.readu8(buf, o + 1)
		B[i] = buffer.readu8(buf, o + 2)
		A[i] = buffer.readu8(buf, o + 3)
		o = o + 4
	end
	return { w = w, h = h, r = R, g = G, b = B, a = A }
end

-- Native decode through the engine's editable-image API.
local function decodeWithEditableImage(bytes, ext)
	local okAsset, AssetService = pcall(function()
		return game:GetService("AssetService")
	end)
	if not okAsset or not AssetService then
		return nil, "AssetService unavailable"
	end
	Exec.mkdir("image_canvas_drawer")
	local path = string.format("image_canvas_drawer/img_%d_%d.%s", os.time(), math.random(100000, 999999), ext)
	if not Exec.write(path, bytes) then
		return nil, "writefile unavailable"
	end
	local asset = Exec.asset(path)
	if not asset then
		return nil, "getcustomasset unavailable"
	end
	local ok, image = pcall(function()
		return AssetService:CreateEditableImageAsync(Content.fromUri(asset))
	end)
	if not ok or not image then
		return nil, "CreateEditableImageAsync failed: " .. tostring(image)
	end
	local okRead, result = pcall(function()
		local size = image.Size
		local buf = image:ReadPixelsBuffer(Vector2.zero, size)
		local packed = packFromBuffer(buf, size.X, size.Y)
		image:Destroy()
		return packed
	end)
	if not okRead then
		pcall(function()
			image:Destroy()
		end)
		return nil, "ReadPixelsBuffer failed: " .. tostring(result)
	end
	return result
end

local function decodePNG(bytes)
	local ok, w, h, R, G, B, A = pcall(PNG.decode, bytes)
	if not ok then
		return nil, tostring(w)
	end
	return { w = w, h = h, r = R, g = G, b = B, a = A }
end

function Loader.decodeBytes(bytes)
	local ext = sniffExt(bytes)
	local img, err = decodeWithEditableImage(bytes, ext)
	if img then
		return img, ext .. " via EditableImage"
	end
	if ext == "png" then
		local img2, err2 = decodePNG(bytes)
		if img2 then
			return img2, "png via built-in decoder"
		end
		return nil, string.format("%s; %s", tostring(err), tostring(err2))
	end
	return nil, string.format("%s; %s needs the EditableImage decoder — save it as PNG or set proxy = true", tostring(err), ext)
end

function Loader.fromFile(path)
	local data = Exec.read(path)
	if not data then
		return nil, "cannot read file: " .. tostring(path)
	end
	return Loader.decodeBytes(data)
end

function Loader.proxyUrl(url, width)
	local encoded = url
	local ok, enc = pcall(function()
		return game:GetService("HttpService"):UrlEncode(url)
	end)
	if ok then
		encoded = enc
	end
	return string.format("https://images.weserv.nl/?url=%s&w=%d&output=png&cbg=ffffff", encoded, width or 1024)
end

function Loader.fromUrl(url, opts)
	opts = opts or {}
	local body, status = Exec.httpGet(url)
	if not body then
		return nil, "download failed: " .. tostring(status)
	end
	local img, how = Loader.decodeBytes(body)
	if img then
		return img, how
	end
	if opts.proxy ~= false then
		local proxy = Loader.proxyUrl(url, opts.proxyWidth or 1024)
		local okBody = Exec.httpGet(proxy)
		if okBody then
			local img2, how2 = Loader.decodeBytes(okBody)
			if img2 then
				return img2, how2 .. " via weserv proxy"
			end
		end
	end
	return nil, "decode failed: " .. tostring(how)
end

function Loader.fromAsset(id, opts)
	local clean = tostring(id):gsub("rbxassetid://", ""):gsub("%D", "")
	if clean == "" then
		return nil, "bad asset id"
	end
	local okAsset, AssetService = pcall(function()
		return game:GetService("AssetService")
	end)
	if okAsset and AssetService then
		local ok, image = pcall(function()
			return AssetService:CreateEditableImageAsync(Content.fromUri("rbxassetid://" .. clean))
		end)
		if ok and image then
			local okRead, packed = pcall(function()
				local size = image.Size
				local buf = image:ReadPixelsBuffer(Vector2.zero, size)
				local p = packFromBuffer(buf, size.X, size.Y)
				image:Destroy()
				return p
			end)
			if okRead then
				return packed, "asset " .. clean .. " via EditableImage"
			end
		end
	end
	-- last resort: download the rendered asset through the image proxy
	return Loader.fromUrl("https://assetdelivery.roblox.com/v1/asset/?id=" .. clean, opts)
end

function Loader.load(source, opts)
	source = tostring(source or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if source == "" then
		return nil, "empty image source"
	end
	if source:match("^https?://") then
		return Loader.fromUrl(source, opts)
	end
	if source:match("^rbxassetid://") or source:match("^%d+$") then
		return Loader.fromAsset(source, opts)
	end
	return Loader.fromFile(source)
end

return Loader
end)()

-- ===== src/drawer.lua =====
local Drawer = (function()
--[[
	drawer.lua — turns a plan into mouse input.

	Two shapes of work:
	  dots   one click per inked cell (pixel-pen games)
	  lines  press at the start of a run, drag to its end, release
	         (very fast for scanline-friendly games)

	Colour mode: when a palette is configured, each run first clicks its
	on-screen swatch so per-pixel colours are possible.
]]

local Drawer = {}

Drawer.state = {
	running = false,
	paused = false,
	stopped = false,
	done = 0,
	total = 0,
	started = 0,
}

local state = Drawer.state

function Drawer.resetProgress(total)
	state.done = 0
	state.total = total or 0
	state.started = os.clock()
end

function Drawer.stop()
	state.stopped = true
	state.running = false
	state.paused = false
end

function Drawer.pause()
	if state.running then
		state.paused = true
	end
end

function Drawer.resume()
	state.paused = false
end

function Drawer.isRunning()
	return state.running
end

local function sleep(cfg, tick)
	local delay = cfg.stepDelay
	if delay and delay > 0 then
		task.wait(delay)
	elseif tick % (cfg.batch or 10) == 0 then
		task.wait()
	end
end

local function waitWhilePaused()
	while state.paused and not state.stopped do
		task.wait(0.1)
	end
end

-- cfg.palette = { { color = "#000000", x = 120, y = 340 }, ... }
function Drawer.paletteColors(cfg)
	local hexes = {}
	if cfg.palette and #cfg.palette > 0 then
		for i = 1, #cfg.palette do
			local entry = cfg.palette[i]
			hexes[i] = type(entry) == "table" and (entry.color or entry.hex or entry[1]) or entry
		end
	end
	return hexes
end

local function planOptions(cfg)
	local hexes = Drawer.paletteColors(cfg)
	return {
		gridW = (cfg.gridW and cfg.gridW > 0) and cfg.gridW or nil,
		gridH = (cfg.gridH and cfg.gridH > 0) and cfg.gridH or nil,
		fit = cfg.fit or "contain",
		threshold = cfg.threshold or 0.5,
		invert = cfg.invert,
		edges = cfg.edges,
		dither = cfg.dither,
		solid = cfg.solid,
		palette = (#hexes > 0) and hexes or nil,
	}
end

function Drawer.buildPlan(img, cfg)
	return Image.plan(img, planOptions(cfg))
end

local function selectColor(cfg, colorIdx, hooks)
	if not colorIdx or not cfg.palette then
		return
	end
	local entry = cfg.palette[colorIdx]
	if type(entry) ~= "table" or not entry.x or not entry.y then
		if not state.warnedColor then
			state.warnedColor = true
			if hooks and hooks.onStatus then
				hooks.onStatus("调色板第 " .. tostring(colorIdx) .. " 项没有屏幕坐标，沿用当前颜色")
			end
		end
		return
	end
	Input.click(entry.x, entry.y)
	if cfg.colorDelay and cfg.colorDelay > 0 then
		task.wait(cfg.colorDelay)
	end
	if hooks and hooks.onStatus then
		hooks.onStatus("切换颜色：" .. tostring(entry.color or colorIdx))
	end
end

--[[
	Draw the plan.

	plan     from Drawer.buildPlan
	mapper   Canvas.makeMapper(rect, plan.gw, plan.gh, opts)
	cfg      mode = "dots" | "lines", stepDelay, lineSteps, passes, ...
	hooks    onProgress(done, total, etaSeconds), onStatus(text)
]]
function Drawer.run(plan, mapper, cfg, hooks)
	cfg = cfg or {}
	hooks = hooks or {}
	local mode = cfg.mode or "dots"
	local passes = cfg.passes or 1
	local lineSteps = math.max(1, cfg.lineSteps or 1)

	state.running = true
	state.stopped = false
	state.paused = false
	state.warnedColor = false
	state.done = 0
	state.total = plan.ink * passes
	state.started = os.clock()

	local tick = 0
	local function report()
		local elapsed = os.clock() - state.started
		local frac = state.total > 0 and state.done / state.total or 0
		local eta = frac > 0.01 and (elapsed / frac - elapsed) or nil
		if hooks.onProgress then
			hooks.onProgress(state.done, state.total, eta, elapsed)
		end
	end

	for pass = 1, passes do
		if state.stopped then
			break
		end
		for _, run in ipairs(plan.runs) do
			if state.stopped then
				break
			end
			waitWhilePaused()
			if run.color then
				selectColor(cfg, run.color, hooks)
			end
			if mode == "lines" then
				local sx, sy = mapper(run.x0, run.row)
				local ex, ey = mapper(run.x1, run.row)
				Input.press(sx, sy)
				if lineSteps > 1 then
					for s = 1, lineSteps do
						local t = s / lineSteps
						Input.moveTo(sx + (ex - sx) * t, sy + (ey - sy) * t)
						if cfg.strokeDelay and cfg.strokeDelay > 0 then
							task.wait(cfg.strokeDelay)
						end
					end
				else
					Input.moveTo(ex, ey)
				end
				Input.release(ex, ey)
				tick = tick + 1
				state.done = state.done + (run.x1 - run.x0 + 1)
				sleep(cfg, tick)
			else
				for x = run.x0, run.x1 do
					if state.stopped then
						break
					end
					waitWhilePaused()
					local px, py = mapper(x, run.row)
					if cfg.clicksPerCell and cfg.clicksPerCell > 1 then
						for _ = 1, cfg.clicksPerCell do
							Input.click(px, py)
						end
					else
						Input.click(px, py)
					end
					state.done = state.done + 1
					tick = tick + 1
					sleep(cfg, tick)
				end
			end
			if hooks.onProgress and (tick % 20 == 0) then
				report()
			end
		end
	end

	state.running = false
	local elapsed = os.clock() - state.started
	if hooks.onProgress then
		hooks.onProgress(state.done, state.total, 0, elapsed)
	end
	if hooks.onStatus then
		if state.stopped then
			hooks.onStatus(string.format("已停止：%d/%d，用时 %.1f 秒", state.done, state.total, elapsed))
		else
			hooks.onStatus(string.format("绘制完成：%d/%d，用时 %.1f 秒", state.done, state.total, elapsed))
		end
	end
	return state.done, elapsed
end

-- Ghost preview of the plan on screen with the executor's Drawing API.
function Drawer.preview(plan, mapper, cfg)
	if not Exec.hasDrawing() then
		return false, "执行器没有 Drawing 库"
	end
	Drawer.clearPreview()
	local objects = {}
	local limit = math.min(plan.ink, (cfg and cfg.previewLimit) or 400)
	local skip = math.max(1, math.floor(plan.ink / limit))
	local n = 0
	for _, run in ipairs(plan.runs) do
		for x = run.x0, run.x1 do
			n = n + 1
			if n % skip == 0 then
				local px, py = mapper(x, run.row)
				local sq = Drawing.new("Square")
				sq.Position = Vector2.new(px - 2, py - 2)
				sq.Size = Vector2.new(4, 4)
				sq.Color = run.color and Color3.new(0, 0.7, 1) or Color3.new(0, 0.9, 0.4)
				sq.Filled = true
				sq.Visible = true
				objects[#objects + 1] = sq
				if #objects >= limit then
					break
				end
			end
		end
		if #objects >= limit then
			break
		end
	end
	Drawer._preview = objects
	return true, string.format("预览 %d 个点", #objects)
end

function Drawer.clearPreview()
	if Drawer._preview then
		for _, obj in ipairs(Drawer._preview) do
			pcall(function()
				obj:Remove()
			end)
		end
	end
	Drawer._preview = nil
end

return Drawer
end)()

-- ===== src/gui.lua =====
local Gui = (function()
--[[
	gui.lua — the on-screen panel (Chinese UI).

	Small immediate-style toolkit (frame/label/button/field/toggle) plus one
	panel wired to the App object defined in start.lua.
]]

local Gui = {}

local function new(class, props, children)
	local obj = Instance.new(class)
	for k, v in pairs(props or {}) do
		obj[k] = v
	end
	for _, child in ipairs(children or {}) do
		child.Parent = obj
	end
	return obj
end

local COL = {
	bg = Color3.fromRGB(18, 19, 24),
	panel = Color3.fromRGB(26, 28, 35),
	line = Color3.fromRGB(45, 48, 58),
	text = Color3.fromRGB(228, 231, 238),
	dim = Color3.fromRGB(150, 156, 170),
	accent = Color3.fromRGB(78, 158, 255),
	good = Color3.fromRGB(74, 200, 120),
	bad = Color3.fromRGB(235, 92, 92),
}

local function corner(obj, r)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r or 6)
	c.Parent = obj
	return c
end

local function stroke(obj, color, thickness)
	local s = Instance.new("UIStroke")
	s.Color = color or COL.line
	s.Thickness = thickness or 1
	s.Parent = obj
	return s
end

local function label(parent, text, size, pos, color, bold)
	return new("TextLabel", {
		Parent = parent,
		Text = text,
		Size = size,
		Position = pos,
		BackgroundTransparency = 1,
		Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham,
		TextSize = 13,
		TextColor3 = color or COL.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		RichText = true,
	})
end

local function button(parent, text, size, pos, color, onClick)
	local b = new("TextButton", {
		Parent = parent,
		Text = text,
		Size = size,
		Position = pos,
		BackgroundColor3 = color or COL.panel,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = COL.text,
		AutoButtonColor = true,
		BorderSizePixel = 0,
	})
	corner(b, 6)
	stroke(b, COL.line)
	b.MouseButton1Click:Connect(function()
		local ok, err = pcall(onClick)
		if not ok then
			warn("[画布自动绘图] " .. tostring(err))
		end
	end)
	return b
end

local function field(parent, text, size, pos, onCommit)
	local f = new("TextBox", {
		Parent = parent,
		Text = text or "",
		Size = size,
		Position = pos,
		BackgroundColor3 = Color3.fromRGB(15, 16, 20),
		Font = Enum.Font.Code,
		TextSize = 13,
		TextColor3 = COL.text,
		PlaceholderText = "",
		TextXAlignment = Enum.TextXAlignment.Left,
		ClearTextOnFocus = false,
		BorderSizePixel = 0,
	})
	corner(f, 6)
	stroke(f, COL.line)
	f.FocusLost:Connect(function()
		local ok, err = pcall(onCommit, f.Text)
		if not ok then
			warn("[画布自动绘图] " .. tostring(err))
		end
	end)
	return f
end

local function toggle(parent, text, size, pos, initial, onChange)
	local holder = new("TextButton", {
		Parent = parent,
		Text = "",
		Size = size,
		Position = pos,
		BackgroundTransparency = 1,
		AutoButtonColor = false,
	})
	local box = new("Frame", {
		Parent = holder,
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.fromOffset(0, 1),
		BackgroundColor3 = initial and COL.accent or Color3.fromRGB(40, 43, 52),
		BorderSizePixel = 0,
	})
	corner(box, 4)
	stroke(box, COL.line)
	label(holder, text, UDim2.new(1, -20, 1, 0), UDim2.fromOffset(20, 0), COL.text)
	local value = initial and true or false
	holder.MouseButton1Click:Connect(function()
		value = not value
		box.BackgroundColor3 = value and COL.accent or Color3.fromRGB(40, 43, 52)
		local ok, err = pcall(onChange, value)
		if not ok then
			warn("[画布自动绘图] " .. tostring(err))
		end
	end)
	return holder, function()
		return value
	end
end

function Gui.mount(app)
	local playerGui = app.guiParent()
	local gui = new("ScreenGui", {
		Name = "ImageCanvasDrawer",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		IgnoreGuiInset = true,
		DisplayOrder = 90,
	})
	gui.Parent = playerGui

	local root = new("Frame", {
		Parent = gui,
		Size = UDim2.fromOffset(398, 574),
		Position = UDim2.fromOffset(60, 70),
		BackgroundColor3 = COL.bg,
		BorderSizePixel = 0,
		Active = true,
	})
	corner(root, 10)
	stroke(root, COL.line)

	local title = new("Frame", {
		Parent = root,
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundColor3 = COL.panel,
		BorderSizePixel = 0,
	})
	corner(title, 10)
	label(title, "  画布自动绘图", UDim2.new(1, -90, 1, 0), UDim2.fromOffset(10, 0), COL.text, true)
	local closeBtn = button(title, "×", UDim2.fromOffset(26, 26), UDim2.new(1, -32, 0, 5), Color3.fromRGB(52, 34, 38), function()
		Drawer.stop()
		Drawer.clearPreview()
		app.saveConfig()
		gui:Destroy()
	end)
	closeBtn.TextColor3 = COL.bad

	-- 拖动标题栏移动窗口
	local dragging, dragStart, startPos = false, nil, nil
	title.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			dragStart = input.Position
			startPos = root.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
				end
			end)
		end
	end)
	app.inputService().InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - dragStart
			root.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)
		end
	end)

	local y = 44
	local function row(h)
		local frame = new("Frame", {
			Parent = root,
			Size = UDim2.new(1, -24, 0, h),
			Position = UDim2.fromOffset(12, y),
			BackgroundTransparency = 1,
		})
		y = y + h + 4
		return frame
	end

	-- 图片 --------------------------------------------------------------------
	local srcRow = row(30)
	app.srcField = field(srcRow, app.cfg.image, UDim2.new(1, -98, 0, 26), UDim2.fromOffset(0, 2), function(text)
		app.cfg.image = text
	end)
	button(srcRow, "载入", UDim2.fromOffset(56, 26), UDim2.fromOffset(280, 2), COL.accent, function()
		app.loadImage(app.srcField.Text)
	end)
	button(srcRow, "适配", UDim2.fromOffset(30, 26), UDim2.fromOffset(340, 2), COL.panel, function()
		app.cfg.gridLocked = false
		app.applySpacing()
	end)

	-- 画布定位 ----------------------------------------------------------------
	local canvasRow = row(30)
	app.partField = field(canvasRow, app.cfg.partName, UDim2.new(1, -160, 0, 26), UDim2.fromOffset(0, 2), function(text)
		app.cfg.partName = text
	end)
	button(canvasRow, "按名定位", UDim2.fromOffset(76, 26), UDim2.new(1, -156, 0, 2), COL.panel, function()
		app.autoDetect()
	end)
	button(canvasRow, "左上", UDim2.fromOffset(34, 26), UDim2.new(1, -74, 0, 2), COL.panel, function()
		app.pickCorner("tl")
	end)
	button(canvasRow, "右下", UDim2.fromOffset(34, 26), UDim2.new(1, -36, 0, 2), COL.panel, function()
		app.pickCorner("br")
	end)

	local scanRow = row(30)
	button(scanRow, "扫描画布", UDim2.fromOffset(96, 26), UDim2.fromOffset(0, 2), COL.accent, function()
		app.scanCanvas()
	end)
	button(scanRow, "下一个", UDim2.fromOffset(60, 26), UDim2.fromOffset(102, 2), COL.panel, function()
		app.nextCandidate()
	end)
	app.candLabel = label(scanRow, "自动寻找画布表面", UDim2.new(1, -172, 1, 0), UDim2.fromOffset(170, 6), COL.dim)

	local profileRow = row(30)
	button(profileRow, "保存参数", UDim2.fromOffset(96, 26), UDim2.fromOffset(0, 2), COL.panel, function()
		app.saveProfile()
	end)
	button(profileRow, "复制参数", UDim2.fromOffset(96, 26), UDim2.fromOffset(102, 2), COL.panel, function()
		app.copyProfile()
	end)
	local placeId, placeName = app.serverInfo()
	app.placeLabel = label(profileRow, string.format("%s [%s]", tostring(placeName), tostring(placeId)),
		UDim2.new(1, -208, 1, 0), UDim2.fromOffset(204, 6), COL.dim)

	-- 网格 / 笔触 -------------------------------------------------------------
	local gridRow = row(30)
	label(gridRow, "网格", UDim2.fromOffset(30, 26), UDim2.fromOffset(0, 6), COL.dim)
	app.gridWField = field(gridRow, tostring(app.cfg.gridW or 0), UDim2.fromOffset(52, 26), UDim2.fromOffset(32, 2), function(t)
		app.cfg.gridW = tonumber(t) or nil
		app.cfg.gridLocked = true
	end)
	app.gridHField = field(gridRow, tostring(app.cfg.gridH or 0), UDim2.fromOffset(52, 26), UDim2.fromOffset(90, 2), function(t)
		app.cfg.gridH = tonumber(t) or nil
		app.cfg.gridLocked = true
	end)
	label(gridRow, "间距", UDim2.fromOffset(30, 26), UDim2.fromOffset(148, 6), COL.dim)
	app.spacingField = field(gridRow, tostring(app.cfg.spacing or 8), UDim2.fromOffset(44, 26), UDim2.fromOffset(180, 2), function(t)
		app.cfg.spacing = tonumber(t) or 8
		app.cfg.gridLocked = false
		app.applySpacing()
	end)
	app.planBtn = button(gridRow, "重新规划", UDim2.fromOffset(96, 26), UDim2.fromOffset(232, 2), COL.panel, function()
		app.makePlan()
	end)

	local styleRow = row(30)
	app.modeBtn = button(styleRow, "笔触：" .. (app.cfg.mode == "lines" and "拖线" or "点击"),
		UDim2.fromOffset(100, 26), UDim2.fromOffset(0, 2), COL.panel, function()
			app.cfg.mode = (app.cfg.mode == "lines") and "dots" or "lines"
			app.modeBtn.Text = "笔触：" .. (app.cfg.mode == "lines" and "拖线" or "点击")
		end)
	label(styleRow, "间隔", UDim2.fromOffset(30, 26), UDim2.fromOffset(104, 6), COL.dim)
	app.delayField = field(styleRow, tostring(app.cfg.stepDelay or 0.01), UDim2.fromOffset(46, 26), UDim2.fromOffset(136, 2), function(t)
		app.cfg.stepDelay = tonumber(t) or 0
	end)
	label(styleRow, "补点", UDim2.fromOffset(30, 26), UDim2.fromOffset(186, 6), COL.dim)
	app.stepsField = field(styleRow, tostring(app.cfg.lineSteps or 1), UDim2.fromOffset(36, 26), UDim2.fromOffset(216, 2), function(t)
		app.cfg.lineSteps = tonumber(t) or 1
	end)
	label(styleRow, "阈值", UDim2.fromOffset(30, 26), UDim2.fromOffset(258, 6), COL.dim)
	app.thresholdField = field(styleRow, tostring(app.cfg.threshold or 0.5), UDim2.fromOffset(46, 26), UDim2.fromOffset(288, 2), function(t)
		app.cfg.threshold = tonumber(t) or 0.5
	end)

	local toggleRow = row(30)
	toggle(toggleRow, "反相", UDim2.fromOffset(66, 26), UDim2.fromOffset(0, 2), app.cfg.invert, function(v)
		app.cfg.invert = v
	end)
	toggle(toggleRow, "描边", UDim2.fromOffset(66, 26), UDim2.fromOffset(70, 2), app.cfg.edges, function(v)
		app.cfg.edges = v
	end)
	toggle(toggleRow, "抖动", UDim2.fromOffset(66, 26), UDim2.fromOffset(140, 2), app.cfg.dither, function(v)
		app.cfg.dither = v
	end)
	toggle(toggleRow, "旋转90°", UDim2.fromOffset(88, 26), UDim2.fromOffset(210, 2), app.cfg.rotate == 90, function(v)
		app.cfg.rotate = v and 90 or 0
		app.refreshMapper()
	end)

	local flipRow = row(30)
	toggle(flipRow, "左右翻转", UDim2.fromOffset(88, 26), UDim2.fromOffset(0, 2), app.cfg.flipX, function(v)
		app.cfg.flipX = v
		app.refreshMapper()
	end)
	toggle(flipRow, "上下翻转", UDim2.fromOffset(88, 26), UDim2.fromOffset(92, 2), app.cfg.flipY, function(v)
		app.cfg.flipY = v
		app.refreshMapper()
	end)
	toggle(flipRow, "预览", UDim2.fromOffset(60, 26), UDim2.fromOffset(184, 2), true, function(v)
		if v then
			app.preview()
		else
			Drawer.clearPreview()
		end
	end)
	button(flipRow, "内缩+", UDim2.fromOffset(56, 26), UDim2.fromOffset(258, 2), COL.panel, function()
		app.cfg.inset = (app.cfg.inset or 0) + 2
		app.refreshMapper()
		app.setStatus("边框内缩 " .. tostring(app.cfg.inset) .. " 像素")
	end)

	-- 操作 --------------------------------------------------------------------
	local actionRow = row(34)
	app.startBtn = button(actionRow, "开始绘制", UDim2.fromOffset(112, 30), UDim2.fromOffset(0, 2), COL.good, function()
		app.start()
	end)
	app.pauseBtn = button(actionRow, "暂停", UDim2.fromOffset(64, 30), UDim2.fromOffset(118, 2), COL.panel, function()
		if Drawer.state.paused then
			Drawer.resume()
			app.pauseBtn.Text = "暂停"
		else
			Drawer.pause()
			app.pauseBtn.Text = "继续"
		end
	end)
	app.stopBtn = button(actionRow, "停止", UDim2.fromOffset(56, 30), UDim2.fromOffset(188, 2), Color3.fromRGB(52, 34, 38), function()
		Drawer.stop()
		app.pauseBtn.Text = "暂停"
	end)
	button(actionRow, "测试点击", UDim2.fromOffset(56, 30), UDim2.fromOffset(250, 2), COL.panel, function()
		app.testClick()
	end)
	button(actionRow, "隐藏", UDim2.fromOffset(52, 30), UDim2.fromOffset(312, 2), COL.panel, function()
		gui.Enabled = false
	end)

	-- 状态 --------------------------------------------------------------------
	app.progressBg = new("Frame", {
		Parent = root,
		Size = UDim2.new(1, -24, 0, 8),
		Position = UDim2.fromOffset(12, y + 4),
		BackgroundColor3 = Color3.fromRGB(35, 37, 45),
		BorderSizePixel = 0,
	})
	corner(app.progressBg, 4)
	app.progressFill = new("Frame", {
		Parent = app.progressBg,
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = COL.accent,
		BorderSizePixel = 0,
	})
	corner(app.progressFill, 4)
	y = y + 16

	app.statusLabel = label(root, "就绪 · " .. tostring(app.cfg.image or ""), UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, y), COL.dim)
	y = y + 22

	app.logBox = new("ScrollingFrame", {
		Parent = root,
		Size = UDim2.new(1, -24, 1, -(y + 8)),
		Position = UDim2.fromOffset(12, y),
		BackgroundColor3 = Color3.fromRGB(15, 16, 20),
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	})
	corner(app.logBox, 6)
	stroke(app.logBox, COL.line)
	new("UIListLayout", {
		Parent = app.logBox,
		Padding = UDim.new(0, 1),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	new("UIPadding", {
		Parent = app.logBox,
		PaddingLeft = UDim.new(0, 6),
		PaddingTop = UDim.new(0, 4),
		PaddingRight = UDim.new(0, 6),
		PaddingBottom = UDim.new(0, 4),
	})

	local counter = 0
	function app.log(text, color)
		counter = counter + 1
		local line = label(app.logBox, tostring(text), UDim2.new(1, -12, 0, 15), UDim2.fromOffset(0, 0), color or COL.dim)
		line.LayoutOrder = counter
		line.TextSize = 12
		return line
	end

	function app.setStatus(text, color)
		app.statusLabel.Text = tostring(text)
		app.statusLabel.TextColor3 = color or COL.dim
	end

	function app.setProgress(frac)
		frac = math.clamp(frac or 0, 0, 1)
		app.progressFill.Size = UDim2.new(frac, 0, 1, 0)
	end

	app.toggleVisibility = function()
		gui.Enabled = not gui.Enabled
	end

	app.destroy = function()
		Drawer.stop()
		Drawer.clearPreview()
		app.saveConfig()
		gui:Destroy()
	end

	app.log("已加载 · 执行器：" .. Exec.identify(), COL.dim)
	app.log("输入后端：" .. Input.describe(), COL.dim)
	return gui
end

Gui.COL = COL

return Gui
end)()

-- ===== src/start.lua =====
local App = (function()
--[[
	start.lua — wiring: config, hotkeys, App object, bootstrap.
]]

local COL = Gui.COL

local function deepCopy(t)
	local out = {}
	for k, v in pairs(t or {}) do
		if type(v) == "table" then
			out[k] = deepCopy(v)
		else
			out[k] = v
		end
	end
	return out
end

local DEFAULTS = {
	image = "",
	partName = "Canvas",
	gridW = 0,
	gridH = 0,
	gridLocked = false,
	spacing = 8,
	mode = "dots",
	stepDelay = 0.01,
	holdDelay = 0,
	strokeDelay = 0.004,
	lineSteps = 1,
	threshold = 0.5,
	invert = false,
	edges = false,
	dither = false,
	solid = false,
	rotate = 0,
	flipX = false,
	flipY = false,
	inset = 0,
	backend = "auto",
	vimButton = 0,
	vimArg6 = 1,
	clicksPerCell = 1,
	passes = 1,
	proxy = true,
	proxyWidth = 1024,
	palette = nil,
	autoload = false,
	previewLimit = 400,
	profiles = {},
}

local CONFIG_PATH = "image_canvas_drawer/config.json"

local App = {
	cfg = deepCopy(DEFAULTS),
	img = nil,
	plan = nil,
	rect = nil,
	mapper = nil,
	meta = nil,
	loaded = false,
}

local function JSON()
	local ok, svc = pcall(function()
		return game:GetService("HttpService")
	end)
	if ok then
		return svc
	end
	return nil
end

function App.guiParent()
	local ok, hui = pcall(function()
		return gethui and gethui() or nil
	end)
	if ok and hui then
		return hui
	end
	local okCore, core = pcall(function()
		return game:GetService("CoreGui")
	end)
	if okCore and core then
		return core
	end
	return game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
end

function App.inputService()
	return game:GetService("UserInputService")
end

function App.saveConfig()
	local json = JSON()
	if not json then
		return
	end
	local ok, encoded = pcall(function()
		return json:JSONEncode(App.cfg)
	end)
	if ok then
		pcall(function()
			Exec.mkdir("image_canvas_drawer")
			Exec.write(CONFIG_PATH, encoded)
		end)
	end
end

function App.loadConfig()
	local data = Exec.read(CONFIG_PATH)
	if not data then
		return
	end
	local json = JSON()
	if not json then
		return
	end
	local ok, decoded = pcall(function()
		return json:JSONDecode(data)
	end)
	if ok and type(decoded) == "table" then
		for k, v in pairs(decoded) do
			if DEFAULTS[k] ~= nil or k == "palette" or k == "profiles" then
				App.cfg[k] = v
			end
		end
	end
end

function App.refreshMapper()
	if not App.rect then
		return nil
	end
	if not App.plan then
		return nil
	end
	App.mapper = Canvas.makeMapper(App.rect, App.plan.gw, App.plan.gh, {
		rotate = App.cfg.rotate,
		flipX = App.cfg.flipX,
		flipY = App.cfg.flipY,
		inset = App.cfg.inset,
	})
	return App.mapper
end

function App.overlay()
	local ok = pcall(function()
		if App._overlay and App._overlay.Parent then
			App._overlay.Parent = nil
		end
		if not App.rect then
			return
		end
		local gui = App._overlayGui
		if not gui then
			gui = Instance.new("ScreenGui")
			gui.Name = "ImageCanvasDrawerRect"
			gui.ResetOnSpawn = false
			gui.IgnoreGuiInset = true
			gui.DisplayOrder = 80
			gui.Parent = App.guiParent()
			App._overlayGui = gui
		end
		local frame = Instance.new("Frame")
		frame.Name = "Target"
		frame.BackgroundTransparency = 1
		frame.Position = UDim2.fromOffset(App.rect.x0, App.rect.y0)
		frame.Size = UDim2.fromOffset(math.max(1, App.rect.x1 - App.rect.x0), math.max(1, App.rect.y1 - App.rect.y0))
		frame.Parent = gui
		local stroke = Instance.new("UIStroke")
		stroke.Color = Color3.fromRGB(78, 158, 255)
		stroke.Thickness = 2
		stroke.Parent = frame
		App._overlay = frame
	end)
	return ok
end

function App.setRect(rect, meta)
	App.rect = rect
	App.meta = meta
	local fmt = string.format("画布区 %dx%d 像素", math.floor(Canvas.width(rect)), math.floor(Canvas.height(rect)))
	if meta then
		if meta.face then
			fmt = fmt .. "，朝向面 " .. meta.face
		end
		App.cfg.flipX = meta.flipX or App.cfg.flipX
		App.cfg.flipY = meta.flipY or App.cfg.flipY
	end
	App.setStatus(fmt, COL.good)
	App.log(fmt, COL.dim)
	local vw, vh = Canvas.viewportSize()
	local area = math.max(1, Canvas.width(rect) * Canvas.height(rect))
	if area > vw * vh * 2.5 then
		App.log(string.format("注意：框比整个屏幕还大 %.1f 倍，多半不是画布，换「下一个」或手动框", area / (vw * vh)), COL.bad)
	end
	App.refreshMapper()
	App.overlay()
end

local MAX_GRID = 512

function App.clampGrid(gw, gh)
	if not gw or not gh or gw <= 0 or gh <= 0 then
		return gw, gh
	end
	local biggest = math.max(gw, gh)
	if biggest <= MAX_GRID then
		return gw, gh
	end
	local scale = MAX_GRID / biggest
	local ngw = math.max(1, math.floor(gw * scale))
	local ngh = math.max(1, math.floor(gh * scale))
	App.log(string.format("网格 %dx%d 太大，压到 %dx%d（可调「间距」）", gw, gh, ngw, ngh), COL.bad)
	return ngw, ngh
end

function App.applySpacing()
	if not App.rect or App.cfg.gridLocked then
		return
	end
	local gw, gh = Canvas.gridFromSpacing(App.rect, App.cfg.spacing or 8)
	gw, gh = App.clampGrid(gw, gh)
	App.cfg.gridW, App.cfg.gridH = gw, gh
	if App.gridWField then
		App.gridWField.Text = tostring(gw)
	end
	if App.gridHField then
		App.gridHField.Text = tostring(gh)
	end
	App.preview()
end

function App.loadImage(source)
	source = source or App.cfg.image
	if not source or source == "" then
		App.setStatus("请先填图片地址", COL.bad)
		return
	end
	App.cfg.image = source
	App.setStatus("正在载入 " .. source .. " …")
	App.log("载入：" .. tostring(source), COL.text)
	task.spawn(function()
		local okLoad, img, how = pcall(Loader.load, source, { proxy = App.cfg.proxy, proxyWidth = App.cfg.proxyWidth })
		if not okLoad then
			img, how = nil, tostring(img)
		end
		if not img then
			App.setStatus("载入失败：" .. tostring(how), COL.bad)
			App.log("载入失败：" .. tostring(how), COL.bad)
			return
		end
		App.img = img
		App.loaded = true
		App.plan = nil
		App.setStatus(string.format("图片 %dx%d（%s）", img.w, img.h, tostring(how)), COL.good)
		App.log(string.format("图片 %dx%d，解码方式：%s", img.w, img.h, tostring(how)), COL.dim)
		App.makePlan(true)
	end)
end

function App.makePlan(quiet)
	if not App.img then
		App.setStatus("请先载入图片", COL.bad)
		return nil
	end
	if not App.rect then
		App.autoDetect()
	end
	if not App.rect then
		App.setStatus("请先框定画布（扫描画布 / 按名定位 / 左上+右下）", COL.bad)
		return nil
	end
	if App.cfg.gridW and App.cfg.gridH and App.cfg.gridW > 0 and App.cfg.gridH > 0 then
		App.cfg.gridW, App.cfg.gridH = App.clampGrid(App.cfg.gridW, App.cfg.gridH)
	end
	local ok, plan = pcall(Drawer.buildPlan, App.img, App.cfg)
	if not ok then
		App.setStatus("规划失败：" .. tostring(plan), COL.bad)
		App.log("规划失败：" .. tostring(plan), COL.bad)
		return nil
	end
	App.plan = plan
	App.cfg.gridW, App.cfg.gridH = plan.gw, plan.gh
	if App.gridWField then
		App.gridWField.Text = tostring(plan.gw)
	end
	if App.gridHField then
		App.gridHField.Text = tostring(plan.gh)
	end
	App.refreshMapper()
	local msg = string.format("规划 %dx%d，落墨 %d/%d 格（%d 段）", plan.gw, plan.gh, plan.ink, plan.total, #plan.runs)
	App.log(msg, COL.dim)
	if not quiet then
		App.setStatus(msg, COL.text)
	end
	App.preview()
	return plan
end

function App.autoDetect()
	local part = Canvas.partByName(App.cfg.partName or "Canvas")
	if not part then
		App.setStatus("没找到名为「" .. tostring(App.cfg.partName) .. "」的零件", COL.bad)
		return
	end
	local rect, meta = Canvas.rectFromPart(part)
	if not rect then
		App.setStatus("无法投影 " .. tostring(part) .. "：" .. tostring(meta), COL.bad)
		return
	end
	App.setRect(rect, meta)
	App.applySpacing()
	App.log("已自动定位：" .. part:GetFullName(), COL.good)
end

local PROFILE_FIELDS = {
	"partName", "gridW", "gridH", "gridLocked", "spacing", "mode", "stepDelay",
	"strokeDelay", "lineSteps", "threshold", "invert", "edges", "dither", "solid",
	"rotate", "flipX", "flipY", "inset", "backend", "holdDelay", "clicksPerCell",
	"passes", "palette",
}

function App.serverInfo()
	local placeId, placeName = 0, "?"
	pcall(function()
		placeId = game.PlaceId
		placeName = game.Name
	end)
	return placeId, placeName
end

function App.placeKey()
	local placeId = App.serverInfo()
	return tostring(placeId)
end

-- Tuning remembered per place: applied automatically next time you join it.
function App.applyProfile(silent)
	local key = App.placeKey()
	local profile = App.cfg.profiles and App.cfg.profiles[key]
	if type(profile) ~= "table" then
		if not silent then
			App.setStatus("这个服务器还没存过参数：调好后点「保存参数」", COL.dim)
		end
		return false
	end
	for _, field in ipairs(PROFILE_FIELDS) do
		if profile[field] ~= nil then
			App.cfg[field] = profile[field]
		end
	end
	if type(profile.rect) == "table" then
		App.rect = profile.rect
	end
	if App.gridWField then
		App.gridWField.Text = tostring(App.cfg.gridW or 0)
		App.gridHField.Text = tostring(App.cfg.gridH or 0)
	end
	if App.rect then
		App.overlay()
		App.refreshMapper()
	end
	local _, placeName = App.serverInfo()
	App.log(string.format("已套用 %s [%s] 的参数", tostring(placeName), key), COL.good)
	if not silent then
		App.setStatus("已套用本服务器的参数", COL.good)
	end
	return true
end

function App.currentProfile()
	local profile = { savedAt = os.time() }
	for _, field in ipairs(PROFILE_FIELDS) do
		profile[field] = App.cfg[field]
	end
	if App.rect then
		profile.rect = { x0 = App.rect.x0, y0 = App.rect.y0, x1 = App.rect.x1, y1 = App.rect.y1 }
	end
	local placeId, placeName = App.serverInfo()
	profile.placeId = placeId
	profile.placeName = placeName
	if App.plan then
		profile.grid = { App.plan.gw, App.plan.gh }
	end
	return profile
end

function App.saveProfile()
	App.cfg.profiles = App.cfg.profiles or {}
	local key = App.placeKey()
	App.cfg.profiles[key] = App.currentProfile()
	App.saveConfig()
	local _, placeName = App.serverInfo()
	App.log("已保存参数：" .. tostring(placeName) .. " [" .. key .. "]", COL.good)
	App.setStatus("参数已保存到本服务器", COL.good)
end

function App.copyProfile()
	local json = JSON()
	if not json then
		App.setStatus("取不到 HttpService", COL.bad)
		return
	end
	local okEnc, encoded = pcall(function()
		return json:JSONEncode(App.currentProfile())
	end)
	if not okEnc then
		App.setStatus("参数编码失败：" .. tostring(encoded), COL.bad)
		return
	end
	local copied = Exec.copy(encoded)
	App.log("参数 JSON：" .. encoded, COL.dim)
	App.setStatus(copied and "参数已复制到剪贴板" or "剪贴板不可用，JSON 已打印到日志", COL.good)
end

function App.scanCanvas()
	local list = Scout.candidates({ limit = 6000 })
	App._candidates = list
	App._candIdx = 0
	if not list or #list == 0 then
		App.setStatus("没找到像画布的表面，请用「左上/右下」手动框", COL.bad)
		App.log("扫描：没有候选", COL.bad)
		if App.candLabel then
			App.candLabel.Text = "0 个候选，请手动框"
		end
		return
	end
	App.log(string.format("扫描到 %d 个候选", #list), COL.good)
	App.nextCandidate()
end

function App.nextCandidate()
	if not App._candidates or #App._candidates == 0 then
		App.scanCanvas()
		return
	end
	App._candIdx = ((App._candIdx or 0) % #App._candidates) + 1
	local candidate = App._candidates[App._candIdx]
	local kind = candidate.kind or (candidate.part and "part" or "gui")
	local displayName = candidate.part and tostring(candidate.part.Name)
		or (candidate.object and tostring(candidate.object.Name))
		or "画布"
	App.cfg.partName = displayName
	if App.partField then
		App.partField.Text = App.cfg.partName
	end
	App.setRect(candidate.rect, candidate.meta)
	App.applySpacing()
	App.log(string.format("候选 %d/%d（%s）：%s", App._candIdx, #App._candidates, kind == "gui" and "界面" or "零件", candidate.label), COL.dim)
	App.setStatus(string.format("画布：%s（%d/%d，%s）", displayName, App._candIdx, #App._candidates, kind == "gui" and "界面" or "零件"), COL.good)
	if App.candLabel then
		App.candLabel.Text = string.format("%d/%d %s %s", App._candIdx, #App._candidates, kind == "gui" and "界面" or "零件", displayName)
	end
end

function App.pickCorner(which)
	App.picking = which
	App.setStatus(which == "tl" and "请在画布左上角点一下" or "请在画布右下角点一下", COL.accent)
end

local function installPicker()
	local uis = App.inputService()
	uis.InputBegan:Connect(function(input, processed)
		if not App.picking then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local x, y = Canvas.mouseLocation()
		if App.picking == "tl" then
			App.tl = { x = x, y = y }
		else
			App.tl = App.tl or { x = x - 200, y = y - 200 }
			App.br = { x = x, y = y }
		end
		local which = App.picking
		App.picking = nil
		if App.tl and App.br then
			local rect = Canvas.normalize(App.tl.x, App.tl.y, App.br.x, App.br.y)
			App.tl, App.br = nil, nil
			App.setRect(rect, nil)
			App.applySpacing()
		else
			App.setStatus((which == "tl" and "左上角" or "右下角") .. "已设为 " .. tostring(math.floor(x)) .. "," .. tostring(math.floor(y)), COL.dim)
		end
	end)
end

function App.preview()
	if not App.plan or not App.rect then
		return
	end
	App.refreshMapper()
	if not App.mapper then
		return
	end
	local ok, msg = Drawer.preview(App.plan, App.mapper, App.cfg)
	if not ok then
		App.log("preview: " .. tostring(msg), COL.dim)
	end
end

function App.testClick()
	if not App.rect then
		App.setStatus("先框定画布，再测试点击", COL.bad)
		return
	end
	Input.setup(App.cfg)
	local rect = App.rect
	App.log("发送 5 次测试点击（中心 + 四角）…", COL.text)
	task.spawn(function()
		local points = {
			{ (rect.x0 + rect.x1) / 2, (rect.y0 + rect.y1) / 2 },
			{ rect.x0 + 8, rect.y0 + 8 },
			{ rect.x1 - 8, rect.y0 + 8 },
			{ rect.x0 + 8, rect.y1 - 8 },
			{ rect.x1 - 8, rect.y1 - 8 },
		}
		for _, p in ipairs(points) do
			Input.click(p[1], p[2])
			task.wait(0.25)
		end
		App.setStatus("已发 5 次测试点击：画布上有反应才说明点击有效", COL.good)
		App.log("没反应 → 换「笔触：拖线」，或换有鼠标注入的执行器（当前：" .. Input.describe() .. "）", COL.dim)
	end)
end

function App.start()
	if Drawer.isRunning() then
		App.setStatus("正在绘制中", COL.bad)
		return
	end
	if not App.rect and not App._candidates then
		-- first run in an unknown place: try to find the canvas for the user
		App.log("还没有画布区，先自动扫描一次", COL.dim)
		App.scanCanvas()
	end
	if not App.plan then
		App.makePlan(true)
	end
	if not App.plan or not App.rect then
		App.setStatus("请先载入图片并框定画布区域", COL.bad)
		return
	end
	local mapper = App.refreshMapper()
	if not mapper then
		App.setStatus("还没有映射，请先框定画布", COL.bad)
		return
	end
	Input.setup(App.cfg)
	App.log("开始绘制（" .. (App.cfg.mode == "lines" and "拖线" or "点击") .. "，后端 " .. Input.describe() .. "）", COL.good)
	App.setProgress(0)
	task.spawn(function()
		local ok, err = pcall(Drawer.run, App.plan, mapper, App.cfg, {
			onProgress = function(done, total, eta, elapsed)
				App.setProgress(total > 0 and done / total or 0)
				if eta and eta > 0 then
					App.setStatus(string.format("已画 %d/%d，剩余约 %.0f 秒", done, total, eta), COL.text)
				else
					App.setStatus(string.format("已画 %d/%d，用时 %.1f 秒", done, total, elapsed or 0), COL.text)
				end
			end,
			onStatus = function(text)
				App.setStatus(text, COL.dim)
				App.log(text, COL.dim)
			end,
		})
		if not ok then
			App.setStatus("绘制出错：" .. tostring(err), COL.bad)
			App.log("绘制出错：" .. tostring(err), COL.bad)
		end
	end)
end

function App.stop()
	Drawer.stop()
	App.setStatus("已停止", COL.bad)
end

function App.installHotkeys()
	local uis = App.inputService()
	uis.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		local focused = false
		pcall(function()
			focused = uis:GetFocusedTextBox() ~= nil
		end)
		if focused then
			return
		end
		local key = input.KeyCode
		if key == Enum.KeyCode.RightShift then
			App.toggleVisibility()
		elseif key == Enum.KeyCode.P then
			if Drawer.state.paused then
				Drawer.resume()
			else
				Drawer.pause()
			end
		elseif key == Enum.KeyCode.V then
			Drawer.stop()
		end
	end)
end

-- ============================================================ bootstrap

local function bootstrap()
	local ok, err = pcall(function()
		App.loadConfig()
		Exec.setup()
		Input.setup(App.cfg)
		Gui.mount(App)
		installPicker()
		App.installHotkeys()
		local genv = rawget(_G, "getgenv")
		if type(genv) == "function" then
			genv().ImageCanvasDrawer = App
		end
		local placeId, placeName = App.serverInfo()
		App.log(string.format("服务器：%s [%s]", tostring(placeName), tostring(placeId)), COL.dim)
		App.applyProfile(true)
		App.log("热键：RightShift 显示/隐藏 · P 暂停/继续 · V 停止", COL.dim)
		if App.cfg.autoload and App.cfg.image ~= "" then
			App.loadImage(App.cfg.image)
		end
	end)
	if not ok then
		warn("[画布自动绘图] " .. tostring(err))
		pcall(function()
			Exec.notify("画布自动绘图启动失败：" .. tostring(err))
		end)
	end
end

if not App.__booted then
	App.__booted = true
	bootstrap()
end

return App
end)()
