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
