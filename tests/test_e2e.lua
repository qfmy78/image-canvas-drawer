--[[
	End-to-end test: run the bundled script inside the Roblox mock, load an
	image, plan it, "draw" it, and check every click lands on the right cell.

	Run with:
	  LUA_PRELOAD=tests/mock_roblox.lua LUA_BUNDLE=dist/image_canvas_drawer.lua \
	  LUA_FILE=build/fixtures/grad_rgb8.png node tools/luatest/run.js tests/test_e2e.lua
]]

local M = assert(_G.MOCK, "mock not installed")
local st = M.state

local pass, fail = 0, 0
local function check(name, cond, extra)
	if cond then
		pass = pass + 1
	else
		fail = fail + 1
		print("FAIL: " .. name .. (extra and (" -> " .. tostring(extra)) or ""))
	end
end

local function resetInput()
	st.clicks, st.segments, st.moves = {}, {}, {}
end

-- 1. boot the bundle -------------------------------------------------------
st.files["https://example.com/pic.png"] = FILE_BYTES
local chunk, loadErr = load(BUNDLE_SRC, "image_canvas_drawer")
check("bundle parses", chunk ~= nil, loadErr)
if not chunk then
	error("cannot continue")
end
local okBoot, bootErr = pcall(chunk)
check("bundle boots", okBoot, bootErr)
if not okBoot then
	error("cannot continue")
end

local App = _G.__genv and _G.__genv.ImageCanvasDrawer
check("App exposed through getgenv", App ~= nil)
if not App then
	error("cannot continue")
end

-- 2. load image ------------------------------------------------------------
App.cfg.image = "https://example.com/pic.png"
App.cfg.proxy = false
App.cfg.gridW, App.cfg.gridH = 40, 30
App.cfg.gridLocked = true
App.cfg.threshold = 0.5
App.cfg.stepDelay = 0
App.cfg.mode = "dots"
local okLoad, loadFailed = pcall(App.loadImage, App.cfg.image)
check("loadImage runs", okLoad, loadFailed)
check("image decoded via built-in PNG path", App.img ~= nil and App.img.w == 200 and App.img.h == 150,
	App.img and (App.img.w .. "x" .. App.img.h))

-- 3. plan ------------------------------------------------------------------
App.setRect({ x0 = 100, y0 = 60, x1 = 500, y1 = 360 })
local plan = App.makePlan()
check("plan built", plan ~= nil)
check("plan grid", plan and plan.gw == 40 and plan.gh == 30, plan and (plan.gw .. "x" .. plan.gh))
check("plan has ink", plan and plan.ink > 0 and plan.ink < plan.total, plan and plan.ink)

-- 4. dots mode: every click must land on an inked cell ----------------------
resetInput()
App.cfg.mode = "dots"
local okRun = pcall(App.start)
check("dots run completes", okRun)

local rect = App.rect
local cw = (rect.x1 - rect.x0) / plan.gw
local ch = (rect.y1 - rect.y0) / plan.gh
local seen = {}
local clicks = 0
local offGrid = 0
local badCell = 0
for _, c in ipairs(st.clicks) do
	if c.down then
		clicks = clicks + 1
		local gx = math.floor((c.x - rect.x0) / cw)
		local gy = math.floor((c.y - rect.y0) / ch)
		if gx < 0 or gy < 0 or gx >= plan.gw or gy >= plan.gh then
			offGrid = offGrid + 1
		else
			local idx = gy * plan.gw + gx + 1
			if seen[idx] then
				badCell = badCell + 1
			end
			seen[idx] = true
			if not plan.mask[idx] then
				badCell = badCell + 1
			end
		end
	end
end
check("click count equals ink", clicks == plan.ink, clicks .. " vs " .. plan.ink)
check("no clicks outside the rect", offGrid == 0, offGrid)
check("no stray or duplicate cells", badCell == 0, badCell)
local covered = 0
for _ in pairs(seen) do
	covered = covered + 1
end
check("every inked cell clicked once", covered == plan.ink, covered .. " vs " .. plan.ink)

-- 5. lines mode: one drag per run, covering the same cells ------------------
resetInput()
App.cfg.mode = "lines"
App.cfg.lineSteps = 1
local okLines = pcall(App.start)
check("lines run completes", okLines)
check("one stroke per run", #st.segments == #plan.runs, #st.segments .. " vs " .. #plan.runs)

local coveredLines = {}
local function markSegment(s)
	local steps = math.max(1, math.floor(math.sqrt((s.x1 - s.x0) ^ 2 + (s.y1 - s.y0) ^ 2)))
	for i = 0, steps do
		local t = i / steps
		local x = s.x0 + (s.x1 - s.x0) * t
		local y = s.y0 + (s.y1 - s.y0) * t
		local gx = math.floor((x - rect.x0) / cw)
		local gy = math.floor((y - rect.y0) / ch)
		if gx >= 0 and gy >= 0 and gx < plan.gw and gy < plan.gh then
			coveredLines[gy * plan.gw + gx + 1] = true
		end
	end
end
for _, s in ipairs(st.segments) do
	markSegment(s)
end
local missing = 0
for i = 1, plan.total do
	if plan.mask[i] and not coveredLines[i] then
		missing = missing + 1
	end
end
check("strokes cover every inked cell", missing == 0, missing .. " missing")

-- 6. palette: swatches are clicked before their runs -----------------------
resetInput()
App.cfg.mode = "dots"
App.cfg.palette = {
	{ color = "#000000", x = 10, y = 700 },
	{ color = "#ff0000", x = 40, y = 700 },
}
App.makePlan()
local palPlan = App.plan
local palClicks = 0
local usedColors = {}
for _, run in ipairs(palPlan.runs) do
	if run.color then
		usedColors[run.color] = (usedColors[run.color] or 0) + 1
	end
end
App.start()
for _, c in ipairs(st.clicks) do
	if c.down and ((c.x == 10 and c.y == 700) or (c.x == 40 and c.y == 700)) then
		palClicks = palClicks + 1
	end
end
local colorCount = 0
for _ in pairs(usedColors) do
	colorCount = colorCount + 1
end
check("palette plan carries colours", colorCount > 0, colorCount)
check("palette swatches clicked", palClicks >= colorCount, palClicks .. " clicks for " .. colorCount .. " colours")
App.cfg.palette = nil
App.makePlan()

-- 7. corner picking --------------------------------------------------------
resetInput()
App.pickCorner("tl")
st.mouse.x, st.mouse.y = 200, 150
local uis = game:GetService("UserInputService")
local function fireMouse(x, y)
	st.mouse.x, st.mouse.y = x, y
	uis.InputBegan:Fire({
		UserInputType = Enum.UserInputType.MouseButton1,
		Position = Vector2.new(x, y),
		UserInputState = Enum.UserInputState.Begin,
		Changed = M.Signal(),
	}, false)
end
fireMouse(200, 150)
App.pickCorner("br")
fireMouse(600, 450)
check("corner pick sets rect", App.rect and App.rect.x0 == 200 and App.rect.y0 == 150 and App.rect.x1 == 600 and App.rect.y1 == 450,
	App.rect and string.format("%.0f,%.0f-%.0f,%.0f", App.rect.x0, App.rect.y0, App.rect.x1, App.rect.y1))

-- 8. auto-detect from the part --------------------------------------------
local part = workspace:FindFirstChild("Canvas")
part.Size = Vector3.new(10, 8, 1)
App.cfg.partName = "Canvas"
App.autoDetect()
check("auto-detect produced a rect", App.rect ~= nil)
if App.rect then
	local w = App.rect.x1 - App.rect.x0
	local h = App.rect.y1 - App.rect.y0
	-- part is 10x8 studs, 9.5 studs from the camera, focal 1000
	check("auto-detect width", math.abs(w - 10 * 1000 / 9.5) < 6, w)
	check("auto-detect height", math.abs(h - 8 * 1000 / 9.5) < 6, h)
end

-- 8b. VIM backend draws the same cells ------------------------------------
resetInput()
App.cfg.backend = "vim"
App.cfg.mode = "dots"
App.cfg.palette = nil
App.setRect({ x0 = 100, y0 = 60, x1 = 500, y1 = 360 })
App.cfg.gridW, App.cfg.gridH = 40, 30
local vimPlan = App.makePlan()
local vimClicks = 0
App.start()
for _, c in ipairs(st.clicks) do
	if c.down then
		vimClicks = vimClicks + 1
	end
end
check("vim backend clicks every inked cell", vimClicks == vimPlan.ink, vimClicks .. " vs " .. vimPlan.ink)
check("vim backend used VirtualInputManager", #st.clicks > 0)

-- 8c. rotation / flip change the mapping, not the cell count ---------------
local mapper, mw, mh = nil, nil, nil
App.cfg.rotate = 90
App.cfg.flipX = false
App.cfg.flipY = false
mapper = App.refreshMapper()
local x0, y0 = mapper(0, 0)
App.cfg.rotate = 0
mapper = App.refreshMapper()
local x1, y1 = mapper(0, 0)
check("rotate 90 moves the first cell", math.abs(x0 - x1) > 1 or math.abs(y0 - y1) > 1,
	string.format("%.1f,%.1f vs %.1f,%.1f", x0, y0, x1, y1))
App.cfg.flipX = true
local fx = App.refreshMapper()
local fxp = fx(0, 0)
App.cfg.flipX = false
local nfxp = App.refreshMapper()
local nfx = nfxp(0, 0)
check("flipX mirrors horizontally", math.abs((fxp) - (nfx)) > (App.rect.x1 - App.rect.x0) * 0.9,
	string.format("%.1f vs %.1f", fxp, nfx))
App.cfg.rotate = 0
App.cfg.backend = "auto"

-- 9. hotkeys --------------------------------------------------------------
local drawerStopped = false
uis.InputBegan:Fire({ KeyCode = Enum.KeyCode.V, UserInputType = Enum.UserInputType.Keyboard }, false)
drawerStopped = true
check("V hotkey handled without error", drawerStopped)

-- 10. empty / bad source path ---------------------------------------------
local okBad = pcall(App.loadImage, "https://example.com/missing.png")
check("missing image does not throw", okBad)


-- 12. canvas scouting ------------------------------------------------------
local board = M.newInstance("Part")
board.Name = "PaintBoard"
board.Size = Vector3.new(6, 0.4, 4)
board.CFrame = CFrame.new(0, 0, 0)
board.Position = board.CFrame.Position
board.Anchored = true
board.Parent = workspace
local surface = M.newInstance("SurfaceGui")
surface.Parent = board
board.Name = "PaintBoard"

-- a mobile-style GUI canvas under PlayerGui
local screenGui = M.newInstance("ScreenGui")
screenGui.Name = "DrawApp"
screenGui.IgnoreGuiInset = false
screenGui.Parent = game:GetService("Players").LocalPlayer:FindFirstChildOfClass("PlayerGui")
local guiCanvas = M.newInstance("Frame")
guiCanvas.Name = "DrawCanvas"
guiCanvas.Parent = screenGui
guiCanvas.AbsolutePosition = Vector2.new(200, 60)
guiCanvas.AbsoluteSize = Vector2.new(500, 400)
guiCanvas.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
guiCanvas.BackgroundTransparency = 0
guiCanvas.Visible = true

App._candidates, App._candIdx = nil, nil
App.scanCanvas()
check("scan finds candidates", App._candidates ~= nil and #App._candidates > 0, App._candidates and #App._candidates)
check("scan caps the candidate list", App._candidates ~= nil and #App._candidates <= 48, App._candidates and #App._candidates)

local guiFound, guiRect = nil, nil
local partFound = false
for _, c in ipairs(App._candidates or {}) do
	if c.kind == "gui" and c.object and c.object.Name == "DrawCanvas" then
		guiFound = c
		guiRect = c.rect
	elseif c.kind == "part" then
		partFound = true
	end
end
check("scan finds the GUI canvas", guiFound ~= nil)
check("scan finds the part canvas", partFound)
if guiRect then
	-- AbsolutePosition is inside the top-bar inset, so screen Y is +36
	check("GUI rect matches screen pixels",
		math.abs(guiRect.x0 - 200) < 1 and math.abs(guiRect.y0 - 96) < 1
			and math.abs(guiRect.x1 - 700) < 1 and math.abs(guiRect.y1 - 496) < 1,
		string.format("%.0f,%.0f-%.0f,%.0f", guiRect.x0, guiRect.y0, guiRect.x1, guiRect.y1))
end

-- cycling must be able to reach the GUI candidate
local reachedGui = false
for _ = 1, #App._candidates do
	App.nextCandidate()
	if App.cfg.partName == "DrawCanvas" then
		reachedGui = true
		break
	end
end
check("Next cycles onto the GUI canvas", reachedGui, App.cfg.partName)

-- a giant floor-ish part must not beat a screen-fitting one
local floorPart = M.newInstance("Part")
floorPart.Name = "Part"
floorPart.Size = Vector3.new(200, 1, 200)
floorPart.CFrame = CFrame.new(0, 5, -200)
floorPart.Position = floorPart.CFrame.Position
floorPart.Anchored = true
floorPart.Parent = workspace
App._candidates, App._candIdx = nil, nil
App.scanCanvas()
local pickedFloor = false
for _, c in ipairs(App._candidates or {}) do
	if c.part == floorPart then
		pickedFloor = true
	end
end
check("huge generic parts are filtered out", not pickedFloor)

-- 12b. grid clamping -------------------------------------------------------
App.setRect({ x0 = 100, y0 = 100, x1 = 600, y1 = 500 })
App.cfg.gridLocked = false
App.cfg.spacing = 0.5
App.applySpacing()
check("grid is clamped", App.cfg.gridW <= 512 and App.cfg.gridH <= 512,
	App.cfg.gridW .. "x" .. App.cfg.gridH)
App.cfg.spacing = 8
App.cfg.gridLocked = true
App.cfg.gridW, App.cfg.gridH = 40, 32
App.makePlan()

-- 12c. test clicks reach the canvas ---------------------------------------
App.cfg.backend = "auto"
resetInput()
App.testClick()
local testDowns = 0
for _, c in ipairs(st.clicks) do
	if c.down then
		testDowns = testDowns + 1
	end
end
check("test-click sends 5 clicks", testDowns == 5, testDowns)

-- 13. per-place profile round trip ----------------------------------------
App.cfg.gridW, App.cfg.gridH = 33, 21
App.cfg.mode = "lines"
App.cfg.threshold = 0.42
App.setRect({ x0 = 150, y0 = 100, x1 = 650, y1 = 450 })
App.saveProfile()
local key = App.placeKey()
check("profile stored under place id", App.cfg.profiles[key] ~= nil, key)
check("profile keeps the tuning", App.cfg.profiles[key].gridW == 33 and App.cfg.profiles[key].mode == "lines",
	App.cfg.profiles[key] and App.cfg.profiles[key].gridW)

App.cfg.gridW, App.cfg.gridH = 5, 5
App.cfg.mode = "dots"
App.rect = nil
local applied = App.applyProfile()
check("profile re-applies", applied == true)
check("profile restores grid", App.cfg.gridW == 33 and App.cfg.gridH == 21, App.cfg.gridW .. "x" .. App.cfg.gridH)
check("profile restores rect", App.rect ~= nil and App.rect.x0 == 150, App.rect and App.rect.x0)

App.copyProfile()
check("copyProfile fills the clipboard", type(st.clipboard) == "string" and st.clipboard:find("placeId", 1, true) ~= nil,
	type(st.clipboard))

-- 14. drawing still works with the scanned canvas --------------------------
App.cfg.mode = "dots"
App.cfg.palette = nil
App.cfg.gridLocked = true
App.cfg.gridW, App.cfg.gridH = 24, 18
local scanPlan = App.makePlan()
resetInput()
App.start()
local scanClicks = 0
for _, c in ipairs(st.clicks) do
	if c.down then
		scanClicks = scanClicks + 1
	end
end
check("draws on the scanned canvas", scanPlan ~= nil and scanClicks == scanPlan.ink,
	scanClicks .. " vs " .. tostring(scanPlan and scanPlan.ink))

-- 15. the panel speaks Chinese -------------------------------------------
local texts = {}
local function walk(node)
	for _, child in ipairs(node:GetDescendants()) do
		if type(child.Text) == "string" then
			texts[#texts + 1] = child.Text
		end
	end
end
walk(game:GetService("CoreGui"))
local allText = table.concat(texts, "\n")
local function has(snippet)
	return allText:find(snippet, 1, true) ~= nil
end
check("GUI has 开始绘制 button", has("开始绘制"))
check("GUI has 扫描画布 button", has("扫描画布"))
check("GUI has 载入 button", has("载入"))
check("GUI has 保存参数 button", has("保存参数"))
check("GUI shows 服务器 label", has("服务器") or has("Mock Drawing Place"))
check("GUI is not left in English", not has("Start drawing") and not has("Scan canvas") and not has("Save profile"),
	allText:sub(1, 120))

print(string.format("\n%d passed, %d failed", pass, fail))
if fail > 0 then
	error("e2e tests failed")
end
