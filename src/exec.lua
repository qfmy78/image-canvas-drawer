--[[
	exec.lua — executor bridge.

	Everything here is optional: each helper resolves at runtime, tries the
	common executor names, and degrades gracefully so the drawer still works
	(manually) on a bare executor.
]]

local Exec = {}

local function first(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v ~= nil then
			return v
		end
	end
	return nil
end

local function resolve(names)
	for i = 1, #names do
		local ok, fn = pcall(function()
			return rawget(getfenv and getfenv() or _G, names[i])
		end)
		if ok and type(fn) == "function" then
			return fn, names[i]
		end
		local ok2, fn2 = pcall(function()
			return _G[names[i]]
		end)
		if ok2 and type(fn2) == "function" then
			return fn2, names[i]
		end
	end
	return nil
end

function Exec.setup()
	Exec.request = resolve({ "request", "http_request", "syn", "http" })
end

-- Some executors expose syn.request / http.request as a table field, others as
-- a bare function. Normalise both into Exec.httpGet(url) -> body, status.
local function callRequest(url, headers)
	local fn = Exec.request
	if not fn then
		return nil, "no request/http_request available"
	end
	local opts = { Url = url, Method = "GET" }
	if headers then
		opts.Headers = headers
	end
	local ok, res = pcall(fn, opts)
	if ok and type(res) == "table" and type(res.Body) == "string" then
		return res.Body, res.StatusCode
	end
	-- http.request style: http.request({Url=...}) returns table too; bare fn style:
	local ok2, body = pcall(fn, url)
	if ok2 and type(body) == "string" then
		return body, 200
	end
	return nil, tostring(res)
end

local function httpGetFromGame(url)
	local ok, body = pcall(function()
		return game:HttpGet(url, true)
	end)
	if ok and type(body) == "string" and #body > 0 then
		return body, 200
	end
	return nil, "game:HttpGet failed"
end

function Exec.httpGet(url, headers)
	Exec.setup()
	local body, status = callRequest(url, headers)
	if body and #body > 0 then
		return body, status
	end
	local body2, status2 = httpGetFromGame(url)
	if body2 then
		return body2, status2
	end
	error("HTTP request failed: " .. tostring(status) .. " / " .. tostring(status2), 0)
end

function Exec.mkdir(path)
	local fn = resolve({ "makefolder", "make_folder", "createfolder" })
	if fn then
		pcall(fn, path)
	end
end

function Exec.write(path, data)
	local fn = resolve({ "writefile", "write_file", "savefile" })
	if not fn then
		return false
	end
	local ok = pcall(fn, path, data)
	return ok
end

function Exec.read(path)
	local fn = resolve({ "readfile", "read_file", "loadfile" })
	if not fn then
		return nil
	end
	local ok, data = pcall(fn, path)
	if ok and type(data) == "string" then
		return data
	end
	return nil
end

function Exec.exists(path)
	local fn = resolve({ "isfile", "file_exists", "isfileexists" })
	if fn then
		local ok, res = pcall(fn, path)
		return ok and res == true
	end
	-- fall back to trying to read it
	return Exec.read(path) ~= nil
end

function Exec.asset(path)
	local fn = resolve({ "getcustomasset", "getsynasset", "getasset" })
	if not fn then
		return nil
	end
	local ok, url = pcall(fn, path)
	if ok and type(url) == "string" then
		return url
	end
	return nil
end

function Exec.mouse(fnName)
	return resolve(fnName and { fnName } or {})
end

function Exec.named(names)
	return resolve(names)
end

function Exec.copy(text)
	local fn = resolve({ "setclipboard", "toclipboard", "set_clipboard" })
	if fn then
		pcall(fn, text)
		return true
	end
	return false
end

function Exec.identify()
	local fn = resolve({ "identifyexecutor", "getexecutorname" })
	if fn then
		local ok, name = pcall(fn)
		if ok and name then
			return tostring(name)
		end
	end
	return "unknown"
end

function Exec.hasDrawing()
	if Drawing and type(Drawing.new) == "function" then
		return true
	end
	local ok, d = pcall(function()
		return Drawing
	end)
	return ok and d ~= nil
end

function Exec.notify(text, duration)
	local fn = resolve({ "notify", "Notification" })
	if fn then
		pcall(fn, text)
		return
	end
	local ok = pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", {
			Title = "Image Canvas Drawer",
			Text = tostring(text),
			Duration = duration or 4,
		})
	end)
end

Exec.first = first

return Exec
