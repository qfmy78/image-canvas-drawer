-- Parse every Lua source + the bundle. Catches syntax errors before the game does.
local files = {
	"src/png.lua", "src/image.lua", "src/exec.lua", "src/canvas.lua", "src/input.lua",
	"src/loader.lua", "src/drawer.lua", "src/gui.lua", "src/start.lua",
	"dist/image_canvas_drawer.lua",
	"tests/test_png.lua", "tests/test_image.lua", "tests/test_e2e.lua", "tests/mock_roblox.lua",
}
local bad = 0
for _, f in ipairs(files) do
	local fn, err = loadfile(f)
	if fn then
		print("OK   " .. f)
	else
		bad = bad + 1
		print("FAIL " .. f .. ": " .. tostring(err))
	end
end
if bad > 0 then
	error(bad .. " file(s) failed to parse")
end
print("all files parse")
