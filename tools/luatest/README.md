# Lua test runner

`run.js` runs a Lua file inside [fengari](https://github.com/fengari-lua/fengari)
(Lua 5.3 compiled to JavaScript) so the test suite can run anywhere Node exists.

```bash
npm install          # installs fengari
node run.js ../../tests/parse_all.lua
```

Environment variables used by the harness:

| var | meaning |
| --- | --- |
| `LUA_PRELOAD` | Lua file executed before the test (the Roblox mock) |
| `LUA_BUNDLE`  | file pushed to the test as the global `BUNDLE_SRC` |
| `LUA_FILE`    | file pushed as the global `FILE_BYTES` (test image) |
| `LUA_FILE2`   | file pushed as the global `FILE_BYTES2` |
