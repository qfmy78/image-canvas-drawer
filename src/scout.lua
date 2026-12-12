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
