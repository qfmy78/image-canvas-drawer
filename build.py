#!/usr/bin/env python3
"""Bundle src/*.lua into a single executor-ready script."""
import os, re, sys, datetime

SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "src")
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dist", "image_canvas_drawer.lua")

MODULES = [
    ("PNG", "png.lua"),
    ("Image", "image.lua"),
    ("Exec", "exec.lua"),
    ("Canvas", "canvas.lua"),
    ("Scout", "scout.lua"),
    ("Input", "input.lua"),
    ("Loader", "loader.lua"),
    ("Drawer", "drawer.lua"),
    ("Gui", "gui.lua"),
    ("App", "start.lua"),
]

HEADER = """--!nocheck
--[[
	Image Canvas Drawer — paste a picture and let it draw itself on a Roblox
	canvas (Free Draw, Spray Paint, Draw & Donate, sketch pads, anything that
	takes mouse input).

	Load:
		loadstring(game:HttpGet("{url}"))()

	Hotkeys:
		RightShift  show / hide the panel
		P           pause / resume
		V           stop

	Everything runs client-side through your executor's mouse functions; the
	game only ever sees ordinary clicks. See README.md for the full manual.
]]

"""

def strip_nocheck(text):
    return re.sub(r"^--!nocheck\s*\n", "", text)

def main():
    parts = [HEADER]
    for name, fname in MODULES:
        path = os.path.join(SRC, fname)
        with open(path, "r", encoding="utf-8") as fh:
            body = strip_nocheck(fh.read()).rstrip()
        parts.append("-- ===== src/%s =====\nlocal %s = (function()\n%s\nend)()\n\n" % (fname, name, body))
    bundle = "".join(parts).rstrip() + "\n"
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as fh:
        fh.write(bundle)
    lines = bundle.count("\n")
    print("wrote %s (%d lines, %d bytes)" % (OUT, lines, len(bundle)))

if __name__ == "__main__":
    main()
