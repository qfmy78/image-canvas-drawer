--[[
	gui.lua — the on-screen panel.

	Small immediate-style toolkit (frame/label/button/field/toggle/slider-text)
	plus one panel wired to the App object defined in start.lua.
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
			warn("[ImageCanvasDrawer] " .. tostring(err))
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
	local function commit()
		local ok, err = pcall(onCommit, f.Text)
		if not ok then
			warn("[ImageCanvasDrawer] " .. tostring(err))
		end
	end
	f.FocusLost:Connect(commit)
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
			warn("[ImageCanvasDrawer] " .. tostring(err))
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
		Size = UDim2.fromOffset(398, 560),
		Position = UDim2.fromOffset(60, 80),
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
	label(title, "  Image Canvas Drawer", UDim2.new(1, -90, 1, 0), UDim2.fromOffset(10, 0), COL.text, true)
	local closeBtn = button(title, "×", UDim2.fromOffset(26, 26), UDim2.new(1, -32, 0, 5), Color3.fromRGB(52, 34, 38), function()
		Drawer.stop()
		Drawer.clearPreview()
		app.saveConfig()
		gui:Destroy()
	end)
	closeBtn.TextColor3 = COL.bad

	-- drag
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

	-- image source ------------------------------------------------------------
	local srcRow = row(30)
	app.srcField = field(srcRow, app.cfg.image, UDim2.new(1, -96, 0, 26), UDim2.fromOffset(0, 2), function(text)
		app.cfg.image = text
	end)
	button(srcRow, "Load", UDim2.fromOffset(60, 26), UDim2.new(1, -66, 0, 2), COL.accent, function()
		app.loadImage(app.srcField.Text)
	end)
	button(srcRow, "Fit", UDim2.fromOffset(28, 26), UDim2.new(1, -30, 0, 2), COL.panel, function()
		app.cfg.gridLocked = false
		app.applySpacing()
	end)

	-- canvas target -----------------------------------------------------------
	local canvasRow = row(30)
	app.partField = field(canvasRow, app.cfg.partName, UDim2.new(1, -160, 0, 26), UDim2.fromOffset(0, 2), function(text)
		app.cfg.partName = text
	end)
	button(canvasRow, "Auto part", UDim2.fromOffset(76, 26), UDim2.new(1, -156, 0, 2), COL.panel, function()
		app.autoDetect()
	end)
	button(canvasRow, "TL", UDim2.fromOffset(34, 26), UDim2.new(1, -74, 0, 2), COL.panel, function()
		app.pickCorner("tl")
	end)
	button(canvasRow, "BR", UDim2.fromOffset(34, 26), UDim2.new(1, -36, 0, 2), COL.panel, function()
		app.pickCorner("br")
	end)

	-- canvas scouting ---------------------------------------------------------
	local scanRow = row(30)
	button(scanRow, "Scan canvas", UDim2.fromOffset(96, 26), UDim2.fromOffset(0, 2), COL.accent, function()
		app.scanCanvas()
	end)
	button(scanRow, "Next", UDim2.fromOffset(56, 26), UDim2.fromOffset(102, 2), COL.panel, function()
		app.nextCandidate()
	end)
	app.candLabel = label(scanRow, "auto-find the drawing surface", UDim2.new(1, -168, 1, 0), UDim2.fromOffset(166, 6), COL.dim)

	local profileRow = row(30)
	button(profileRow, "Save profile", UDim2.fromOffset(96, 26), UDim2.fromOffset(0, 2), COL.panel, function()
		app.saveProfile()
	end)
	button(profileRow, "Copy profile", UDim2.fromOffset(96, 26), UDim2.fromOffset(102, 2), COL.panel, function()
		app.copyProfile()
	end)
	local placeId, placeName = app.serverInfo()
	app.placeLabel = label(profileRow, string.format("%s [%s]", tostring(placeName), tostring(placeId)),
		UDim2.new(1, -208, 1, 0), UDim2.fromOffset(204, 6), COL.dim)

	-- grid / style ------------------------------------------------------------
	local gridRow = row(30)
	label(gridRow, "Grid", UDim2.fromOffset(34, 26), UDim2.fromOffset(0, 6), COL.dim)
	app.gridWField = field(gridRow, tostring(app.cfg.gridW or 0), UDim2.fromOffset(52, 26), UDim2.fromOffset(36, 2), function(t)
		app.cfg.gridW = tonumber(t) or nil
		app.cfg.gridLocked = true
	end)
	app.gridHField = field(gridRow, tostring(app.cfg.gridH or 0), UDim2.fromOffset(52, 26), UDim2.fromOffset(94, 2), function(t)
		app.cfg.gridH = tonumber(t) or nil
		app.cfg.gridLocked = true
	end)
	label(gridRow, "spacing", UDim2.fromOffset(54, 26), UDim2.fromOffset(152, 6), COL.dim)
	app.spacingField = field(gridRow, tostring(app.cfg.spacing or 8), UDim2.fromOffset(44, 26), UDim2.fromOffset(206, 2), function(t)
		app.cfg.spacing = tonumber(t) or 8
		app.cfg.gridLocked = false
		app.applySpacing()
	end)
	app.planBtn = button(gridRow, "Plan", UDim2.fromOffset(96, 26), UDim2.fromOffset(258, 2), COL.panel, function()
		app.makePlan()
	end)

	local styleRow = row(30)
	app.modeBtn = button(styleRow, "Mode: " .. (app.cfg.mode or "dots"), UDim2.fromOffset(112, 26), UDim2.fromOffset(0, 2), COL.panel, function()
		app.cfg.mode = (app.cfg.mode == "lines") and "dots" or "lines"
		app.modeBtn.Text = "Mode: " .. app.cfg.mode
	end)
	label(styleRow, "delay", UDim2.fromOffset(38, 26), UDim2.fromOffset(118, 6), COL.dim)
	app.delayField = field(styleRow, tostring(app.cfg.stepDelay or 0.01), UDim2.fromOffset(52, 26), UDim2.fromOffset(158, 2), function(t)
		app.cfg.stepDelay = tonumber(t) or 0
	end)
	label(styleRow, "steps", UDim2.fromOffset(38, 26), UDim2.fromOffset(214, 6), COL.dim)
	app.stepsField = field(styleRow, tostring(app.cfg.lineSteps or 1), UDim2.fromOffset(40, 26), UDim2.fromOffset(252, 2), function(t)
		app.cfg.lineSteps = tonumber(t) or 1
	end)
	app.thresholdField = field(styleRow, tostring(app.cfg.threshold or 0.5), UDim2.fromOffset(46, 26), UDim2.fromOffset(300, 2), function(t)
		app.cfg.threshold = tonumber(t) or 0.5
	end)
	label(styleRow, "thr", UDim2.fromOffset(26, 26), UDim2.fromOffset(348, 6), COL.dim)

	local toggleRow = row(30)
	toggle(toggleRow, "invert", UDim2.fromOffset(78, 26), UDim2.fromOffset(0, 2), app.cfg.invert, function(v)
		app.cfg.invert = v
	end)
	toggle(toggleRow, "edges", UDim2.fromOffset(78, 26), UDim2.fromOffset(82, 2), app.cfg.edges, function(v)
		app.cfg.edges = v
	end)
	toggle(toggleRow, "dither", UDim2.fromOffset(78, 26), UDim2.fromOffset(164, 2), app.cfg.dither, function(v)
		app.cfg.dither = v
	end)
	toggle(toggleRow, "rotate90", UDim2.fromOffset(90, 26), UDim2.fromOffset(248, 2), app.cfg.rotate == 90, function(v)
		app.cfg.rotate = v and 90 or 0
		app.refreshMapper()
	end)

	local flipRow = row(30)
	toggle(flipRow, "flip X", UDim2.fromOffset(78, 26), UDim2.fromOffset(0, 2), app.cfg.flipX, function(v)
		app.cfg.flipX = v
		app.refreshMapper()
	end)
	toggle(flipRow, "flip Y", UDim2.fromOffset(78, 26), UDim2.fromOffset(82, 2), app.cfg.flipY, function(v)
		app.cfg.flipY = v
		app.refreshMapper()
	end)
	toggle(flipRow, "preview", UDim2.fromOffset(86, 26), UDim2.fromOffset(164, 2), true, function(v)
		if v then
			app.preview()
		else
			Drawer.clearPreview()
		end
	end)
	button(flipRow, "inset +", UDim2.fromOffset(62, 26), UDim2.fromOffset(258, 2), COL.panel, function()
		app.cfg.inset = (app.cfg.inset or 0) + 2
		app.refreshMapper()
		app.setStatus("inset " .. tostring(app.cfg.inset) .. "px")
	end)

	-- actions -----------------------------------------------------------------
	local actionRow = row(34)
	app.startBtn = button(actionRow, "Start drawing", UDim2.fromOffset(140, 30), UDim2.fromOffset(0, 2), COL.good, function()
		app.start()
	end)
	app.pauseBtn = button(actionRow, "Pause", UDim2.fromOffset(80, 30), UDim2.fromOffset(146, 2), COL.panel, function()
		if Drawer.state.paused then
			Drawer.resume()
			app.pauseBtn.Text = "Pause"
		else
			Drawer.pause()
			app.pauseBtn.Text = "Resume"
		end
	end)
	app.stopBtn = button(actionRow, "Stop", UDim2.fromOffset(70, 30), UDim2.fromOffset(232, 2), Color3.fromRGB(52, 34, 38), function()
		Drawer.stop()
		app.pauseBtn.Text = "Pause"
	end)
	button(actionRow, "Hide", UDim2.fromOffset(58, 30), UDim2.fromOffset(306, 2), COL.panel, function()
		gui.Enabled = false
	end)

	-- status ------------------------------------------------------------------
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

	app.statusLabel = label(root, "ready — " .. tostring(app.cfg.image or ""), UDim2.new(1, -24, 0, 20), UDim2.fromOffset(12, y), COL.dim)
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
	local layout = new("UIListLayout", {
		Parent = app.logBox,
		Padding = UDim.new(0, 1),
		SortOrder = Enum.SortOrder.LayoutOrder,
	})
	local padding = new("UIPadding", {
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

	app.log("loaded on " .. Exec.identify(), COL.dim)
	app.log("input backend: " .. Input.describe(), COL.dim)
	return gui
end

Gui.COL = COL

return Gui
