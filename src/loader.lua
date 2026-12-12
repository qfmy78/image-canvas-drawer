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
