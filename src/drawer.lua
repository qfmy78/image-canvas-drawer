--[[
	drawer.lua — turns a plan into mouse input.

	Two shapes of work:
	  dots   one click per inked cell (pixel-pen games)
	  lines  press at the start of a run, drag to its end, release
	         (very fast for scanline-friendly games)

	Colour mode: when a palette is configured, each run first clicks its
	on-screen swatch so per-pixel colours are possible.
]]

local Drawer = {}

Drawer.state = {
	running = false,
	paused = false,
	stopped = false,
	done = 0,
	total = 0,
	started = 0,
}

local state = Drawer.state

function Drawer.resetProgress(total)
	state.done = 0
	state.total = total or 0
	state.started = os.clock()
end

function Drawer.stop()
	state.stopped = true
	state.running = false
	state.paused = false
end

function Drawer.pause()
	if state.running then
		state.paused = true
	end
end

function Drawer.resume()
	state.paused = false
end

function Drawer.isRunning()
	return state.running
end

local function sleep(cfg, tick)
	local delay = cfg.stepDelay
	if delay and delay > 0 then
		task.wait(delay)
	elseif tick % (cfg.batch or 10) == 0 then
		task.wait()
	end
end

local function waitWhilePaused()
	while state.paused and not state.stopped do
		task.wait(0.1)
	end
end

-- cfg.palette = { { color = "#000000", x = 120, y = 340 }, ... }
function Drawer.paletteColors(cfg)
	local hexes = {}
	if cfg.palette and #cfg.palette > 0 then
		for i = 1, #cfg.palette do
			local entry = cfg.palette[i]
			hexes[i] = type(entry) == "table" and (entry.color or entry.hex or entry[1]) or entry
		end
	end
	return hexes
end

local function planOptions(cfg)
	local hexes = Drawer.paletteColors(cfg)
	return {
		gridW = (cfg.gridW and cfg.gridW > 0) and cfg.gridW or nil,
		gridH = (cfg.gridH and cfg.gridH > 0) and cfg.gridH or nil,
		fit = cfg.fit or "contain",
		threshold = cfg.threshold or 0.5,
		invert = cfg.invert,
		edges = cfg.edges,
		dither = cfg.dither,
		solid = cfg.solid,
		palette = (#hexes > 0) and hexes or nil,
	}
end

function Drawer.buildPlan(img, cfg)
	return Image.plan(img, planOptions(cfg))
end

local function selectColor(cfg, colorIdx, hooks)
	if not colorIdx or not cfg.palette then
		return
	end
	local entry = cfg.palette[colorIdx]
	if type(entry) ~= "table" or not entry.x or not entry.y then
		if not state.warnedColor then
			state.warnedColor = true
			if hooks and hooks.onStatus then
				hooks.onStatus("palette entry " .. tostring(colorIdx) .. " has no screen position; drawing with the current colour")
			end
		end
		return
	end
	Input.click(entry.x, entry.y)
	if cfg.colorDelay and cfg.colorDelay > 0 then
		task.wait(cfg.colorDelay)
	end
	if hooks and hooks.onStatus then
		hooks.onStatus("colour " .. tostring(entry.color or colorIdx))
	end
end

--[[
	Draw the plan.

	plan     from Drawer.buildPlan
	mapper   Canvas.makeMapper(rect, plan.gw, plan.gh, opts)
	cfg      mode = "dots" | "lines", stepDelay, lineSteps, passes, ...
	hooks    onProgress(done, total, etaSeconds), onStatus(text)
]]
function Drawer.run(plan, mapper, cfg, hooks)
	cfg = cfg or {}
	hooks = hooks or {}
	local mode = cfg.mode or "dots"
	local passes = cfg.passes or 1
	local lineSteps = math.max(1, cfg.lineSteps or 1)

	state.running = true
	state.stopped = false
	state.paused = false
	state.warnedColor = false
	state.done = 0
	state.total = plan.ink * passes
	state.started = os.clock()

	local tick = 0
	local function report()
		local elapsed = os.clock() - state.started
		local frac = state.total > 0 and state.done / state.total or 0
		local eta = frac > 0.01 and (elapsed / frac - elapsed) or nil
		if hooks.onProgress then
			hooks.onProgress(state.done, state.total, eta, elapsed)
		end
	end

	for pass = 1, passes do
		if state.stopped then
			break
		end
		for _, run in ipairs(plan.runs) do
			if state.stopped then
				break
			end
			waitWhilePaused()
			if run.color then
				selectColor(cfg, run.color, hooks)
			end
			if mode == "lines" then
				local sx, sy = mapper(run.x0, run.row)
				local ex, ey = mapper(run.x1, run.row)
				Input.press(sx, sy)
				if lineSteps > 1 then
					for s = 1, lineSteps do
						local t = s / lineSteps
						Input.moveTo(sx + (ex - sx) * t, sy + (ey - sy) * t)
						if cfg.strokeDelay and cfg.strokeDelay > 0 then
							task.wait(cfg.strokeDelay)
						end
					end
				else
					Input.moveTo(ex, ey)
				end
				Input.release(ex, ey)
				tick = tick + 1
				state.done = state.done + (run.x1 - run.x0 + 1)
				sleep(cfg, tick)
			else
				for x = run.x0, run.x1 do
					if state.stopped then
						break
					end
					waitWhilePaused()
					local px, py = mapper(x, run.row)
					if cfg.clicksPerCell and cfg.clicksPerCell > 1 then
						for _ = 1, cfg.clicksPerCell do
							Input.click(px, py)
						end
					else
						Input.click(px, py)
					end
					state.done = state.done + 1
					tick = tick + 1
					sleep(cfg, tick)
				end
			end
			if hooks.onProgress and (tick % 20 == 0) then
				report()
			end
		end
	end

	state.running = false
	local elapsed = os.clock() - state.started
	if hooks.onProgress then
		hooks.onProgress(state.done, state.total, 0, elapsed)
	end
	if hooks.onStatus then
		if state.stopped then
			hooks.onStatus(string.format("stopped after %d/%d in %.1fs", state.done, state.total, elapsed))
		else
			hooks.onStatus(string.format("done: %d/%d in %.1fs", state.done, state.total, elapsed))
		end
	end
	return state.done, elapsed
end

-- Ghost preview of the plan on screen with the executor's Drawing API.
function Drawer.preview(plan, mapper, cfg)
	if not Exec.hasDrawing() then
		return false, "Drawing API not available"
	end
	Drawer.clearPreview()
	local objects = {}
	local limit = math.min(plan.ink, (cfg and cfg.previewLimit) or 400)
	local skip = math.max(1, math.floor(plan.ink / limit))
	local n = 0
	for _, run in ipairs(plan.runs) do
		for x = run.x0, run.x1 do
			n = n + 1
			if n % skip == 0 then
				local px, py = mapper(x, run.row)
				local sq = Drawing.new("Square")
				sq.Position = Vector2.new(px - 2, py - 2)
				sq.Size = Vector2.new(4, 4)
				sq.Color = run.color and Color3.new(0, 0.7, 1) or Color3.new(0, 0.9, 0.4)
				sq.Filled = true
				sq.Visible = true
				objects[#objects + 1] = sq
				if #objects >= limit then
					break
				end
			end
		end
		if #objects >= limit then
			break
		end
	end
	Drawer._preview = objects
	return true, string.format("%d preview dots", #objects)
end

function Drawer.clearPreview()
	if Drawer._preview then
		for _, obj in ipairs(Drawer._preview) do
			pcall(function()
				obj:Remove()
			end)
		end
	end
	Drawer._preview = nil
end

return Drawer
