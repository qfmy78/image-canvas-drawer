#!/usr/bin/env bash
# Full test suite. Needs node + the fengari Lua VM (tools/luatest) and python3.
set -euo pipefail
cd "$(dirname "$0")/.."

RUN="node tools/luatest/run.js"

if [ ! -d tools/luatest/node_modules ]; then
	( cd tools/luatest && npm install --silent )
fi

echo "== build =="
python3 build.py

echo
echo "== syntax =="
$RUN tests/parse_all.lua

echo
echo "== fixtures =="
python3 tests/gen_fixtures.py > /dev/null
python3 tests/gen_extra.py > /dev/null
python3 tests/verify.py > /tmp/expected_png.txt
fail_png=0
while read -r name w h n cs; do
	out=$(LUA_FILE="tests/fixtures/$name" $RUN tests/test_png.lua 2>&1 | tail -1)
	exp="$w $h $n $cs"
	if [ "$out" = "$exp" ]; then
		printf "  %-22s ok\n" "$name"
	else
		printf "  %-22s FAIL (%s != %s)\n" "$name" "$out" "$exp"
		fail_png=1
	fi
done < /tmp/expected_png.txt
[ "$fail_png" -eq 0 ] || { echo "PNG decoder tests failed"; exit 1; }

echo
echo "== image maths =="
LUA_FILE=tests/fixtures/grad_rgb8.png $RUN tests/test_image.lua

echo
echo "== end to end =="
LUA_PRELOAD=tests/mock_roblox.lua LUA_BUNDLE=dist/image_canvas_drawer.lua \
	LUA_FILE=tests/fixtures/grad_rgb8.png $RUN tests/test_e2e.lua

echo
echo "all tests passed"
