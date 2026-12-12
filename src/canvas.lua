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
