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
	local fmt = string.format("rect %dx%d px", math.floor(Canvas.width(rect)), math.floor(Canvas.height(rect)))
	if meta then
		if meta.face then
			fmt = fmt .. " face " .. meta.face
		end
		App.cfg.flipX = meta.flipX or App.cfg.flipX
		App.cfg.flipY = meta.flipY or App.cfg.flipY
	end
	App.setStatus(fmt, COL.good)
	App.log(fmt, COL.dim)
	App.refreshMapper()
	App.overlay()
end

function App.applySpacing()
	if not App.rect or App.cfg.gridLocked then
		return
	end
	local gw, gh = Canvas.gridFromSpacing(App.rect, App.cfg.spacing or 8)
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
		App.setStatus("no image source", COL.bad)
		return
	end
	App.cfg.image = source
	App.setStatus("loading " .. source .. " …")
	App.log("load: " .. tostring(source), COL.text)
	task.spawn(function()
		local okLoad, img, how = pcall(Loader.load, source, { proxy = App.cfg.proxy, proxyWidth = App.cfg.proxyWidth })
		if not okLoad then
			img, how = nil, tostring(img)
		end
		if not img then
			App.setStatus("load failed: " .. tostring(how), COL.bad)
			App.log("load failed: " .. tostring(how), COL.bad)
			return
		end
		App.img = img
		App.loaded = true
		App.plan = nil
		App.setStatus(string.format("image %dx%d (%s)", img.w, img.h, tostring(how)), COL.good)
		App.log(string.format("image %dx%d via %s", img.w, img.h, tostring(how)), COL.dim)
		App.makePlan(true)
	end)
end

function App.makePlan(quiet)
	if not App.img then
		App.setStatus("load an image first", COL.bad)
		return nil
	end
	if not App.rect then
		App.autoDetect()
	end
	if not App.rect then
		App.setStatus("set the canvas area first (Auto part / TL+BR)", COL.bad)
		return nil
	end
	local ok, plan = pcall(Drawer.buildPlan, App.img, App.cfg)
	if not ok then
		App.setStatus("plan failed: " .. tostring(plan), COL.bad)
		App.log("plan failed: " .. tostring(plan), COL.bad)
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
	local msg = string.format("plan %dx%d, %d/%d cells inked (%d runs)", plan.gw, plan.gh, plan.ink, plan.total, #plan.runs)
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
		App.setStatus("no part named '" .. tostring(App.cfg.partName) .. "' found", COL.bad)
		return
	end
	local rect, meta = Canvas.rectFromPart(part)
	if not rect then
		App.setStatus("cannot project " .. tostring(part) .. ": " .. tostring(meta), COL.bad)
		return
	end
	App.setRect(rect, meta)
	App.applySpacing()
	App.log("auto-detected " .. part:GetFullName(), COL.good)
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
			App.setStatus("no saved profile for this place — tune it, then Save profile", COL.dim)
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
	App.log(string.format("profile for %s [%s] applied", tostring(placeName), key), COL.good)
	if not silent then
		App.setStatus("profile applied for this place", COL.good)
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
	App.log("profile saved for " .. tostring(placeName) .. " [" .. key .. "]", COL.good)
	App.setStatus("profile saved for this place", COL.good)
end

function App.copyProfile()
	local json = JSON()
	if not json then
		App.setStatus("HttpService unavailable", COL.bad)
		return
	end
	local okEnc, encoded = pcall(function()
		return json:JSONEncode(App.currentProfile())
	end)
	if not okEnc then
		App.setStatus("encode failed: " .. tostring(encoded), COL.bad)
		return
	end
	local copied = Exec.copy(encoded)
	App.log("profile JSON: " .. encoded, COL.dim)
	App.setStatus(copied and "profile copied to clipboard" or "clipboard unavailable — JSON printed to the log", COL.good)
end

function App.scanCanvas()
	local list = Scout.candidates({ limit = 6000 })
	App._candidates = list
	App._candIdx = 0
	if not list or #list == 0 then
		App.setStatus("no canvas-like part found — use TL/BR to frame it by hand", COL.bad)
		App.log("scan: no candidates", COL.bad)
		if App.candLabel then
			App.candLabel.Text = "0 candidates — use TL/BR"
		end
		return
	end
	App.log(string.format("scan found %d candidate(s)", #list), COL.good)
	App.nextCandidate()
end

function App.nextCandidate()
	if not App._candidates or #App._candidates == 0 then
		App.scanCanvas()
		return
	end
	App._candIdx = ((App._candIdx or 0) % #App._candidates) + 1
	local candidate = App._candidates[App._candIdx]
	App.cfg.partName = tostring(candidate.part.Name)
	if App.partField then
		App.partField.Text = App.cfg.partName
	end
	App.setRect(candidate.rect, candidate.meta)
	App.applySpacing()
	App.log(string.format("candidate %d/%d: %s", App._candIdx, #App._candidates, candidate.label), COL.dim)
	App.setStatus(string.format("canvas: %s (%d/%d)", candidate.part.Name, App._candIdx, #App._candidates), COL.good)
	if App.candLabel then
		App.candLabel.Text = string.format("%d/%d  %s", App._candIdx, #App._candidates, tostring(candidate.part.Name))
	end
end

function App.pickCorner(which)
	App.picking = which
	App.setStatus("click the " .. (which == "tl" and "top-left" or "bottom-right") .. " corner of the canvas", COL.accent)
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
			App.setStatus(which .. " set at " .. tostring(x) .. "," .. tostring(y), COL.dim)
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

function App.start()
	if Drawer.isRunning() then
		App.setStatus("already drawing", COL.bad)
		return
	end
	if not App.rect and not App._candidates then
		-- first run in an unknown place: try to find the canvas for the user
		App.log("no rect yet — scanning for a drawing surface", COL.dim)
		App.scanCanvas()
	end
	if not App.plan then
		App.makePlan(true)
	end
	if not App.plan or not App.rect then
		App.setStatus("load an image and set the canvas rect first", COL.bad)
		return
	end
	local mapper = App.refreshMapper()
	if not mapper then
		App.setStatus("no mapper — set the canvas rect", COL.bad)
		return
	end
	Input.setup(App.cfg)
	App.log("start (" .. tostring(App.cfg.mode) .. ", backend " .. Input.describe() .. ")", COL.good)
	App.setProgress(0)
	task.spawn(function()
		local ok, err = pcall(Drawer.run, App.plan, mapper, App.cfg, {
			onProgress = function(done, total, eta, elapsed)
				App.setProgress(total > 0 and done / total or 0)
				if eta and eta > 0 then
					App.setStatus(string.format("%d/%d  %.0fs left", done, total, eta), COL.text)
				else
					App.setStatus(string.format("%d/%d  %.1fs", done, total, elapsed or 0), COL.text)
				end
			end,
			onStatus = function(text)
				App.setStatus(text, COL.dim)
				App.log(text, COL.dim)
			end,
		})
		if not ok then
			App.setStatus("draw error: " .. tostring(err), COL.bad)
			App.log("draw error: " .. tostring(err), COL.bad)
		end
	end)
end

function App.stop()
	Drawer.stop()
	App.setStatus("stopped", COL.bad)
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
		App.log(string.format("server: %s [%s]", tostring(placeName), tostring(placeId)), COL.dim)
		App.applyProfile(true)
		App.log("RightShift hide/show · P pause · V stop", COL.dim)
		if App.cfg.autoload and App.cfg.image ~= "" then
			App.loadImage(App.cfg.image)
		end
	end)
	if not ok then
		warn("[ImageCanvasDrawer] " .. tostring(err))
		pcall(function()
			Exec.notify("Image Canvas Drawer failed: " .. tostring(err))
		end)
	end
end

if not App.__booted then
	App.__booted = true
	bootstrap()
end

return App
