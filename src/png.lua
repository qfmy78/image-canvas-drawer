--!nocheck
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
