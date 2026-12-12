--[[
	input.lua — synthetic mouse input.

	Backends, best first:
	  cursor   mousemoveabs + mouse1down/mouse1up   (real cursor, works with
	           ClickDetectors, mouse.Hit raycasts and drag-to-draw games)
	  vim      VirtualInputManager:SendMouseButtonEvent (coords travel with the
	           click, so hit-testing works even when the cursor does not move)
	  relative mousemoverel + mouse1click          (last resort)

	Pick one with cfg.backend = "auto" | "cursor" | "vim" | "relative".
]]

local Input = {}

local unpack = table.unpack or unpack

local VIM = nil
local absMove, relMove, downFn, upFn, clickFn
local button, extraArg = 0, 1

Input.lastX, Input.lastY = nil, nil
Input.sent = 0
Input.holdDelay = 0

local function grab(names)
	for i = 1, #names do
		local ok, fn = pcall(function()
			return _G[names[i]]
		end)
		if ok and type(fn) == "function" then
			return fn
		end
	end
	return nil
end

local function vimCall(fnName, ...)
	if not VIM then
		VIM = game:GetService("VirtualInputManager")
	end
	local args = { ... }
	local ok, err = pcall(function()
		VIM[fnName](VIM, unpack(args))
	end)
	return ok, err
end

function Input.setup(cfg)
	cfg = cfg or {}
	VIM = nil
	button = cfg.vimButton or 0
	extraArg = cfg.vimArg6 or 1
	Input.holdDelay = cfg.holdDelay or 0
	absMove = grab({ "mousemoveabs", "mousemoveabsolute", "sync_mousemoveabs" })
	relMove = grab({ "mousemoverel", "mousemover", "sync_mousemoverel" })
	downFn = grab({ "mouse1down", "mouse1press", "mousedown", "sync_mouse1down" })
	upFn = grab({ "mouse1up", "mouse1release", "mouseup", "sync_mouse1up" })
	clickFn = grab({ "mouse1click", "click", "sync_mouse1click" })
	Input.backend = cfg.backend or "auto"
	if Input.backend == "auto" then
		if absMove and downFn then
			Input.backend = "cursor"
		else
			Input.backend = "vim"
		end
	end
	if Input.backend == "cursor" and not (absMove and downFn) then
		Input.backend = relMove and clickFn and "relative" or "vim"
	end
	if Input.backend == "relative" and not (relMove and clickFn) then
		Input.backend = "vim"
	end
	return Input.backend
end

function Input.describe()
	return string.format("%s (abs=%s rel=%s down=%s click=%s)", tostring(Input.backend),
		tostring(absMove ~= nil), tostring(relMove ~= nil), tostring(downFn ~= nil), tostring(clickFn ~= nil))
end

local function vimButtonEvent(x, y, isDown)
	local ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, game, extraArg)
	if not ok then
		ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, game)
	end
	if not ok then
		-- some builds want the GUI container as the 5th argument
		ok = vimCall("SendMouseButtonEvent", x, y, button, isDown, nil, 0)
	end
	return ok
end

function Input.moveTo(x, y)
	if Input.backend == "cursor" then
		pcall(absMove, x, y)
	elseif Input.backend == "relative" then
		if Input.lastX then
			pcall(relMove, x - Input.lastX, y - Input.lastY)
		end
	else
		vimCall("SendMouseMoveEvent", x, y, 0, game)
	end
	Input.lastX, Input.lastY = x, y
	Input.sent = Input.sent + 1
end

function Input.press(x, y)
	Input.moveTo(x, y)
	if Input.backend == "cursor" then
		pcall(downFn)
	else
		vimButtonEvent(x, y, true)
	end
end

function Input.release(x, y)
	if Input.backend == "cursor" then
		pcall(upFn)
	else
		vimButtonEvent(x, y, false)
	end
	Input.sent = Input.sent + 1
end

function Input.click(x, y)
	if Input.backend == "cursor" then
		Input.moveTo(x, y)
		pcall(downFn)
		if Input.holdDelay and Input.holdDelay > 0 then
			task.wait(Input.holdDelay)
		end
		pcall(upFn)
	elseif Input.backend == "relative" then
		Input.moveTo(x, y)
		pcall(clickFn)
	else
		vimButtonEvent(x, y, true)
		if Input.holdDelay and Input.holdDelay > 0 then
			task.wait(Input.holdDelay)
		end
		vimButtonEvent(x, y, false)
	end
	Input.sent = Input.sent + 1
end

return Input
