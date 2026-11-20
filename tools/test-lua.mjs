// Runs the addon's Lua (TOC order) inside the fengari Lua VM with a minimal WoW API stub,
// then exercises /dropper. Catches syntax errors and decoder bugs without launching the game.
//   node test-lua.mjs [query ...]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

// --- WoW API stub (only what the shell touches) ---------------------------------------
const chat = [];
const stub = `
_G = _G or _ENV
DEFAULT_CHAT_FRAME = { AddMessage = function(self, text) __chat(text) end }
SlashCmdList = {}
Enum = { TooltipDataType = { Item = 0 } }
C_Map = { GetMapInfo = function(id) return { name = "map" .. id } end }
UnitFactionGroup = function() return "Alliance" end
strsplit = function(sep, s) local t = {} for p in string.gmatch(s, "[^" .. sep .. "]+") do t[#t+1] = p end return unpack and unpack(t) or table.unpack(t) end
unpack = unpack or table.unpack
local tooltipCalls = {}
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) __tooltipFn = fn end }
function __runTooltip(itemId)
  local lines = {}
  local tt = { AddLine = function(self, t) lines[#lines+1] = t end, AddDoubleLine = function(self, l, r) lines[#lines+1] = l .. "  " .. r end }
  __tooltipFn(tt, { type = 0, id = itemId })
  return lines
end
`;
lua.lua_pushjsfunction(L, (L) => { chat.push(to_jsstring(lua.lua_tostring(L, 1))); return 0; });
lua.lua_setglobal(L, to_luastring("__chat"));
if (lauxlib.luaL_dostring(L, to_luastring(stub)) !== lua.LUA_OK) throw new Error("stub: " + to_jsstring(lua.lua_tostring(L, -1)));

// --- load files in TOC order, passing (addonName, ns) like the client does --------------
const toc = fs.readFileSync(path.join(root, "Dropper.toc"), "utf8").split(/\r?\n/).filter((l) => l && !l.startsWith("##") && !l.startsWith("#"));
const files = [];
for (const entry of toc) {
  const p = path.join(root, entry.replace(/\\/g, "/"));
  if (p.endsWith(".xml")) {
    const xml = fs.readFileSync(p, "utf8");
    for (const m of xml.matchAll(/<Script file="([^"]+)"\/>/g)) files.push(path.join(path.dirname(p), m[1]));
  } else files.push(p);
}
lauxlib.luaL_dostring(L, to_luastring("__ns = {}"));
const t0 = Date.now();
for (const f of files) {
  const src = fs.readFileSync(f, "utf8");
  if (lauxlib.luaL_loadbuffer(L, to_luastring(src), src.length, to_luastring("@" + path.relative(root, f))) !== lua.LUA_OK) {
    throw new Error("syntax: " + to_jsstring(lua.lua_tostring(L, -1)));
  }
  lua.lua_pushstring(L, to_luastring("Dropper"));
  lua.lua_getglobal(L, to_luastring("__ns"));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) throw new Error(`runtime in ${path.relative(root, f)}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}
console.log(`loaded ${files.length} files in ${Date.now() - t0} ms`);

function run(code) {
  if (lauxlib.luaL_dostring(L, to_luastring(code)) !== lua.LUA_OK) throw new Error("run: " + to_jsstring(lua.lua_tostring(L, -1)));
}
function slash(q) {
  chat.length = 0;
  run(`SlashCmdList.DROPPER(${JSON.stringify(q)})`);
  return chat.map((l) => l.replace(/\|c[0-9a-f]{8}/gi, "").replace(/\|r/g, ""));
}

const queries = process.argv.slice(2).length ? process.argv.slice(2) : ["stats", "linen cloth", "5191", "cruel", "Snapjaw", "copper ore", "lionheart helm", "|cffffffff|Hitem:2589::::::::1:::::::|h[Linen Cloth]|h|r", "zzzzzz"];
let failed = false;
for (const q of queries) {
  const t = Date.now();
  const out = slash(q);
  console.log(`\n/dropper ${q}   (${Date.now() - t} ms)\n  ` + out.join("\n  "));
  if (q === "linen cloth" && !out.some((l) => /Dropped by \(\d+/.test(l))) failed = true;
  if (q === "5191" && !out.some((l) => /Edwin VanCleef.*20%/.test(l))) failed = true;
  if (/linen cloth$/.test(q) && !out.some((l) => /Used in \(\d+ recipes\)/.test(l))) failed = true;
  if (/linen cloth$/.test(q) && !out.some((l) => /Bolt of Linen Cloth x2 \(Tailoring/.test(l))) failed = true;
  if (/lionheart helm$/.test(q) && !out.some((l) => /Lionheart Helm \(Blacksmithing 300\).*from Plans: Lionheart Helm/.test(l))) failed = true;
}
run(`__tt = __runTooltip(2589)`);
lua.lua_getglobal(L, to_luastring("__tt"));
const ttLines = [];
lua.lua_pushnil(L);
while (lua.lua_next(L, -2) !== 0) { ttLines.push(to_jsstring(lua.lua_tostring(L, -1))); lua.lua_pop(L, 1); }
console.log("\ntooltip(2589):\n  " + ttLines.map((l) => l.replace(/\|c[0-9a-f]{8}/gi, "").replace(/\|r/g, "")).join("\n  "));
if (!ttLines.some((l) => /Dropped by/.test(l))) failed = true;
if (failed) { console.error("\nTEST FAILED"); process.exit(1); }
console.log("\ntest-lua: OK");
