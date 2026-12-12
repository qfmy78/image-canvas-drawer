--[[
	mock_roblox.lua — enough of the Roblox + executor API to run the bundled
	drawer headlessly and observe what it would click.

	Installed as a preload before the test script runs.
]]

local M = {
	state = {
		clicks = {},
		downs = {},
		segments = {},
		moves = {},
		mouse = { x = 0, y = 0 },
		viewport = { w = 1280, h = 720 },
		pressed = false,
		down = nil,
		files = {},
		notifications = {},
	},
}

-- ---------------------------------------------------------------- signals
local function Signal()
	local s = { handlers = {} }
	function s:Connect(fn)
		table.insert(self.handlers, fn)
		return { Disconnect = function() end }
	end
	function s:Once(fn)
		return self:Connect(fn)
	end
	function s:Fire(...)
		for _, fn in ipairs(self.handlers) do
			fn(...)
		end
	end
	function s:Wait()
		return nil
	end
	return s
end

M.Signal = Signal

-- ---------------------------------------------------------------- vectors
local Vec2 = {}
Vec2.__index = Vec2
function Vec2.new(x, y)
	return setmetatable({ X = x or 0, Y = y or 0 }, Vec2)
end
Vec2.__add = function(a, b)
	return Vec2.new(a.X + b.X, a.Y + b.Y)
end
Vec2.__sub = function(a, b)
	return Vec2.new(a.X - b.X, a.Y - b.Y)
end
Vec2.__mul = function(a, b)
	if type(b) == "number" then
		return Vec2.new(a.X * b, a.Y * b)
	end
	return Vec2.new(a.X * b.X, a.Y * b.Y)
end
Vec2.__tostring = function(v)
	return string.format("(%.1f, %.1f)", v.X, v.Y)
end

local Vec3 = {}
Vec3.__index = Vec3
function Vec3.new(x, y, z)
	return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, Vec3)
end
Vec3.__add = function(a, b)
	return Vec3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
Vec3.__sub = function(a, b)
	return Vec3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
Vec3.__mul = function(a, b)
	if type(b) == "number" then
		return Vec3.new(a.X * b, a.Y * b, a.Z * b)
	end
	return Vec3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
Vec3.__div = function(a, b)
	return Vec3.new(a.X / b, a.Y / b, a.Z / b)
end
function Vec3.Magnitude(v)
	return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
end
function Vec3.Unit(v)
	local m = Vec3.Magnitude(v)
	if m == 0 then
		return Vec3.new(0, 0, 0)
	end
	return Vec3.new(v.X / m, v.Y / m, v.Z / m)
end
Vec3.__index = function(t, k)
	if k == "Magnitude" then
		return math.sqrt(t.X * t.X + t.Y * t.Y + t.Z * t.Z)
	elseif k == "Unit" then
		return function(self)
			return Vec3.Unit(self)
		end
	end
	return nil
end

-- CFrame with an identity rotation (axis aligned parts are enough to test)
local CF = {}
CF.__index = CF
function CF.new(x, y, z)
	return setmetatable({ Position = Vec3.new(x, y, z) }, CF)
end
function CF:VectorToWorldSpace(v)
	return v
end
function CF:VectorToObjectSpace(v)
	return v
end
function CF:PointToWorldSpace(v)
	return self.Position + v
end

-- ---------------------------------------------------------------- instance
local SIGNAL_NAMES = {
	MouseButton1Click = true, MouseButton1Down = true, MouseButton1Up = true,
	MouseEnter = true, MouseLeave = true, InputBegan = true, InputChanged = true,
	InputEnded = true, Changed = true, FocusLost = true, Focused = true,
	Activated = true, TouchTap = true, ChildAdded = true, ChildRemoved = true,
	AncestryChanged = true, Destroying = true,
}

local methods = {}
function methods:Destroy()
	rawset(self, "__destroyed", true)
	return true
end
function methods:FindFirstChild(name)
	local kids = rawget(self, "__children")
	return kids and kids[name] or nil
end
function methods:FindFirstChildOfClass(class)
	local kids = rawget(self, "__children")
	for _, child in pairs(kids or {}) do
		if rawget(child, "ClassName") == class then
			return child
		end
	end
	return nil
end
function methods:GetChildren()
	local out = {}
	local kids = rawget(self, "__children")
	for _, child in pairs(kids or {}) do
		out[#out + 1] = child
	end
	return out
end

function methods:GetDescendants()
	local out = {}
	local function walk(node)
		for _, child in pairs(rawget(node, "__children") or {}) do
			out[#out + 1] = child
			walk(child)
		end
	end
	walk(self)
	return out
end
local ANCESTORS = {
	Part = { BasePart = true, PVInstance = true },
	MeshPart = { BasePart = true, PVInstance = true },
	WedgePart = { BasePart = true },
	Frame = { GuiObject = true, GuiBase2d = true },
	TextButton = { GuiObject = true, GuiBase2d = true },
	TextLabel = { GuiObject = true, GuiBase2d = true },
	TextBox = { GuiObject = true, GuiBase2d = true },
	ScrollingFrame = { GuiObject = true, GuiBase2d = true },
	PlayerGui = { BasePlayerGui = true },
}

function methods:IsA(class)
	local c = rawget(self, "ClassName")
	if c == class or class == "Instance" then
		return true
	end
	local anc = ANCESTORS[c]
	return anc ~= nil and anc[class] == true
end
function methods:GetFullName()
	local n = rawget(self, "Name") or rawget(self, "ClassName") or "?"
	return "Workspace." .. tostring(n)
end
function methods:WaitForChild(name)
	return self:FindFirstChild(name)
end
function methods:Clone()
	return nil
end

local instances = 0

local function newInstance(class)
	instances = instances + 1
	local obj = { ClassName = class, Name = class }
	rawset(obj, "__uid", instances)
	local signals = {}
	setmetatable(obj, {
		__index = function(t, k)
			if SIGNAL_NAMES[k] then
				if not signals[k] then
					signals[k] = Signal()
				end
				return signals[k]
			end
			if methods[k] then
				return methods[k]
			end
			return nil
		end,
		__newindex = function(t, k, v)
			if k == "Parent" and v ~= nil then
				local kids = rawget(v, "__children")
				if not kids then
					kids = {}
					rawset(v, "__children", kids)
				end
				kids[rawget(t, "__uid") or tostring(t)] = t
			end
			rawset(t, k, v)
		end,
	})
	rawset(obj, "__children", {})
	return obj
end

M.newInstance = newInstance

-- ---------------------------------------------------------------- install
function M.install()
	-- vectors / types
	_G.Vector2 = { new = Vec2.new }
	_G.Vector3 = setmetatable({ new = Vec3.new }, {})
	_G.CFrame = { new = CF.new }
	_G.UDim = { new = function(s, o)
		return { Scale = s or 0, Offset = o or 0 }
	end }
	_G.UDim2 = {
		new = function(xs, xo, ys, yo)
			return { X = { Scale = xs or 0, Offset = xo or 0 }, Y = { Scale = ys or 0, Offset = yo or 0 } }
		end,
		fromOffset = function(x, y)
			return { X = { Scale = 0, Offset = x or 0 }, Y = { Scale = 0, Offset = y or 0 } }
		end,
		fromScale = function(x, y)
			return { X = { Scale = x or 0, Offset = 0 }, Y = { Scale = y or 0, Offset = 0 } }
		end,
	}
	_G.Color3 = {
		new = function(r, g, b)
			return { R = r or 0, G = g or 0, B = b or 0 }
		end,
		fromRGB = function(r, g, b)
			return { R = (r or 0) / 255, G = (g or 0) / 255, B = (b or 0) / 255 }
		end,
	}

	local enumCache = {}
	local function enumGroup(name, values)
		enumCache[name] = {}
		for _, v in ipairs(values) do
			enumCache[name][v] = { Name = v, Value = v, EnumType = name }
		end
	end
	enumGroup("Font", { "Gotham", "GothamBold", "GothamMedium", "Code" })
	enumGroup("TextXAlignment", { "Left", "Center", "Right" })
	enumGroup("TextYAlignment", { "Top", "Center", "Bottom" })
	enumGroup("ZIndexBehavior", { "Sibling", "Global" })
	enumGroup("AutomaticSize", { "None", "X", "Y", "XY" })
	enumGroup("SortOrder", { "LayoutOrder", "Name" })
	enumGroup("UserInputType", { "MouseButton1", "MouseButton2", "MouseMovement", "Touch", "Keyboard" })
	enumGroup("UserInputState", { "Begin", "Change", "End", "Cancel" })
	enumGroup("KeyCode", { "RightShift", "P", "V", "Unknown" })
	enumGroup("FillDirection", { "Vertical", "Horizontal" })
	_G.Enum = enumCache

	-- task / os
	_G.task = {
		spawn = function(fn, ...)
			local args = { ... }
			local ok, err = pcall(fn, table.unpack(args))
			if not ok then
				print("[task.spawn error] " .. tostring(err))
			end
			return true
		end,
		defer = function(fn, ...)
			return _G.task.spawn(fn, ...)
		end,
		delay = function(_, fn, ...)
			return _G.task.spawn(fn, ...)
		end,
		wait = function()
			return 0
		end,
	}
	_G.wait = function()
		return 0
	end
	_G.warn = function(...)
		print("[warn]", ...)
	end
	_G.tick = os.clock

	-- buffer library (loader's native path only; AssetService is stubbed to fail)
	_G.buffer = {
		readu8 = function()
			return 0
		end,
		fromstring = function(s)
			return s
		end,
	}

	-- services -------------------------------------------------------------
	local st = M.state
	local userInputService = newInstance("UserInputService")
	userInputService.GetMouseLocation = function()
		return Vec2.new(st.mouse.x, st.mouse.y)
	end
	userInputService.InputBegan = Signal()
	userInputService.InputChanged = Signal()
	userInputService.InputEnded = Signal()
	userInputService.GetFocusedTextBox = function()
		return nil
	end

	local vim = newInstance("VirtualInputManager")
	vim.SendMouseButtonEvent = function(_, x, y, button, isDown)
		table.insert(st.clicks, { x = x, y = y, down = isDown, button = button })
		if isDown then
			st.pressed = true
			st.down = { x = x, y = y }
			st.mouse.x, st.mouse.y = x, y
		else
			if st.down then
				table.insert(st.segments, { x0 = st.down.x, y0 = st.down.y, x1 = x, y1 = y })
			end
			st.pressed = false
			st.down = nil
		end
	end
	vim.SendMouseMoveEvent = function(_, x, y)
		st.mouse.x, st.mouse.y = x, y
		table.insert(st.moves, { x = x, y = y })
	end
	vim.SendKeyEvent = function() end

	local playerGui = newInstance("PlayerGui")
	local player = newInstance("Player")
	player.Name = "Tester"
	playerGui.Parent = player

	local players = newInstance("Players")
	players.LocalPlayer = player

	local httpService = newInstance("HttpService")
	httpService.UrlEncode = function(_, s)
		return (tostring(s):gsub("[^%w%-%._~]", function(c)
			return string.format("%%%02X", c:byte())
		end))
	end
	httpService.JSONEncode = function(_, value)
		local function enc(v, depth)
			depth = depth or 0
			local t = type(v)
			if t == "nil" then
				return "null"
			elseif t == "boolean" then
				return tostring(v)
			elseif t == "number" then
				if v ~= v or v == math.huge or v == -math.huge then
					return "null"
				end
				if math.floor(v) == v then
					return string.format("%d", v)
				end
				return string.format("%.6f", v)
			elseif t == "string" then
				return '"' .. v:gsub('[%c"\\]', function(c)
					if c == '"' then
						return '\\"'
					elseif c == "\\" then
						return "\\\\"
					end
					return string.format("\\u%04x", c:byte())
				end) .. '"'
			elseif t == "table" then
				local isArray = true
				local count = 0
				for k in pairs(v) do
					count = count + 1
					if type(k) ~= "number" or k ~= math.floor(k) or k < 1 then
						isArray = false
					end
				end
				if count == 0 then
					return "{}"
				end
				local out = {}
				if isArray then
					for i = 1, count do
						out[#out + 1] = enc(v[i], depth + 1)
					end
					return "[" .. table.concat(out, ",") .. "]"
				end
				for k, val in pairs(v) do
					out[#out + 1] = '"' .. tostring(k) .. '":' .. enc(val, depth + 1)
				end
				return "{" .. table.concat(out, ",") .. "}"
			end
			return "null"
		end
		return enc(value)
	end
	httpService.JSONDecode = function(_, s)
		return {}
	end

	local assetService = newInstance("AssetService")
	assetService.CreateEditableImageAsync = function()
		error("editable images disabled in the harness")
	end

	local guiService = newInstance("GuiService")
	guiService.GetGuiInset = function()
		return Vec2.new(0, 36), Vec2.new(0, 0)
	end

	local starterGui = newInstance("StarterGui")
	starterGui.SetCore = function(_, name, payload)
		if name == "SendNotification" then
			table.insert(st.notifications, payload)
		end
	end

	local coreGui = newInstance("CoreGui")
	_G.gethui = function()
		return coreGui
	end

	-- camera / workspace ---------------------------------------------------
	local cam = newInstance("Camera")
	cam.CFrame = CF.new(0, 0, 10)
	cam.FieldOfView = 70
	cam.ViewportSize = Vec2.new(st.viewport.w, st.viewport.h)
	cam.WorldToViewportPoint = function(_, p)
		local cs = Vec3.new(p.X - cam.CFrame.Position.X, p.Y - cam.CFrame.Position.Y, p.Z - cam.CFrame.Position.Z)
		local depth = -cs.Z
		if depth <= 0 then
			depth = 0.0001
		end
		local f = 1000
		local x = st.viewport.w / 2 + cs.X * f / depth
		local y = st.viewport.h / 2 - cs.Y * f / depth
		return Vec3.new(x, y, depth)
	end

	local workspaceFolder = newInstance("Workspace")
	workspaceFolder.CurrentCamera = cam

	local function makePart(name, size, cframe)
		local part = newInstance("Part")
		part.Name = name
		part.Size = size
		part.CFrame = cframe or CF.new(0, 0, 0)
		part.Position = part.CFrame.Position
		return part
	end

	local canvasPart = makePart("Canvas", Vec3.new(40, 30, 1), CF.new(0, 0, 0))
	workspaceFolder.__children = { Canvas = canvasPart, ["mock"] = canvasPart }

	local services = {
		Players = players,
		VirtualInputManager = vim,
		UserInputService = userInputService,
		HttpService = httpService,
		AssetService = assetService,
		StarterGui = starterGui,
		GuiService = guiService,
		CoreGui = coreGui,
		Workspace = workspaceFolder,
		RunService = newInstance("RunService"),
		TweenService = newInstance("TweenService"),
	}

	_G.game = {
		PlaceId = 1234567890,
		Name = "Mock Drawing Place",
		PlaceVersion = 1,
		JobId = "mock-job",
		GetService = function(_, name)
			local svc = services[name]
			if not svc then
				error("mock: unknown service " .. tostring(name))
			end
			return svc
		end,
		HttpGet = function(_, url)
			if st.files[url] then
				return st.files[url]
			end
			error("mock: no file for " .. tostring(url))
		end,
		Players = players,
		Workspace = workspaceFolder,
		HttpGetAsync = nil,
	}
	_G.workspace = workspaceFolder

	-- executor functions ---------------------------------------------------
	_G.mousemoveabs = function(x, y)
		st.mouse.x, st.mouse.y = x, y
		table.insert(st.moves, { x = x, y = y })
	end
	_G.mousemoverel = function(dx, dy)
		st.mouse.x, st.mouse.y = st.mouse.x + dx, st.mouse.y + dy
	end
	_G.mouse1down = function()
		st.pressed = true
		st.down = { x = st.mouse.x, y = st.mouse.y }
		table.insert(st.clicks, { x = st.mouse.x, y = st.mouse.y, down = true })
	end
	_G.mouse1up = function()
		if st.down then
			table.insert(st.segments, { x0 = st.down.x, y0 = st.down.y, x1 = st.mouse.x, y1 = st.mouse.y })
		end
		st.pressed = false
		st.down = nil
	end
	_G.mouse1click = function()
		table.insert(st.clicks, { x = st.mouse.x, y = st.mouse.y, down = true })
		table.insert(st.clicks, { x = st.mouse.x, y = st.mouse.y, down = false })
	end

	_G.writefile = function(path, data)
		st.files[path] = data
	end
	_G.readfile = function(path)
		return st.files[path]
	end
	_G.isfile = function(path)
		return st.files[path] ~= nil
	end
	_G.makefolder = function(path)
		st.folders = st.folders or {}
		st.folders[path] = true
	end
	_G.getcustomasset = function(path)
		return "rbxasset://" .. tostring(path)
	end
	_G.identifyexecutor = function()
		return "MockExecutor"
	end
	_G.setclipboard = function(text)
		st.clipboard = text
	end
	_G.request = function(opts)
		if type(opts) == "string" then
			opts = { Url = opts }
		end
		local body = st.files[opts.Url]
		if body then
			return { StatusCode = 200, Body = body, Success = true }
		end
		return { StatusCode = 404, Body = "", Success = false }
	end
	_G.getgenv = function()
		_G.__genv = _G.__genv or {}
		return _G.__genv
	end
	_G.Instance = { new = newInstance }

	if not math.clamp then
		math.clamp = function(v, lo, hi)
			if v < lo then
				return lo
			elseif v > hi then
				return hi
			end
			return v
		end
	end

	_G.MOCK = M

	return M
end

if not _G.MOCK then
	M.install()
end

return M
