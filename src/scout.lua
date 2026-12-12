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

--[[
	Scout.candidates(opts) -> list of
	  { part, rect, meta, score, label }
	sorted by score, best first. Only parts that project to the screen survive.
]]
function Scout.candidates(opts)
	opts = opts or {}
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
		local score, why, axis = Scout.scorePart(part, camPos)
		if score >= minScore then
			scored[#scored + 1] = { part = part, score = score, why = why, axis = axis }
		end
	end
	table.sort(scored, function(a, b)
		return a.score > b.score
	end)

	local list = {}
	for _, entry in ipairs(scored) do
		local okRect, rect, meta = pcall(Canvas.rectFromPart, entry.part)
		if okRect and rect then
			local s = entry.part.Size
			list[#list + 1] = {
				part = entry.part,
				rect = rect,
				meta = meta,
				score = entry.score,
				label = string.format("%s  %.0fx%.0fx%.0f  score %.0f", tostring(entry.part.Name), s.X, s.Y, s.Z, entry.score),
			}
		end
	end
	return list, nil
end

return Scout
