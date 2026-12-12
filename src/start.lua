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
