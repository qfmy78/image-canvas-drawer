const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');
const fs = require('fs');
const args = process.argv.slice(2);
const script = args.shift();
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);
lua.lua_createtable(L, args.length, 1);
args.forEach((a, i) => { lua.lua_pushstring(L, to_luastring(a)); lua.lua_rawseti(L, -2, i + 1); });
lua.lua_setglobal(L, to_luastring('arg'));
if (process.env.LUA_FILE) {
  const buf = fs.readFileSync(process.env.LUA_FILE);
  lua.lua_pushlstring(L, new Uint8Array(buf), buf.length);
  lua.lua_setglobal(L, to_luastring('FILE_BYTES'));
}
if (process.env.LUA_PRELOAD) {
  const pre = fs.readFileSync(process.env.LUA_PRELOAD, 'utf8');
  const pst = lauxlib.luaL_dostring(L, to_luastring(pre));
  if (pst !== lua.LUA_OK) {
    console.error('PRELOAD ERROR: ' + to_jsstring(lua.lua_tostring(L, -1)));
    process.exit(1);
  }
}
if (process.env.LUA_BUNDLE) {
  const b = fs.readFileSync(process.env.LUA_BUNDLE);
  lua.lua_pushlstring(L, new Uint8Array(b), b.length);
  lua.lua_setglobal(L, to_luastring('BUNDLE_SRC'));
}
if (process.env.LUA_FILE2) {
  const buf2 = fs.readFileSync(process.env.LUA_FILE2);
  lua.lua_pushlstring(L, new Uint8Array(buf2), buf2.length);
  lua.lua_setglobal(L, to_luastring('FILE_BYTES2'));
}
const src = fs.readFileSync(script, 'utf8');
const st = lauxlib.luaL_dostring(L, to_luastring(src));
if (st !== lua.LUA_OK) {
  console.error('LUA ERROR: ' + to_jsstring(lua.lua_tostring(L, -1)));
  process.exit(1);
}
