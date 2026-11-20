// Runs the real window code (UI/Window.lua) against mock frames in the fengari Lua VM:
// opens views, searches, clicks rows, switches views and goes back, then checks the text
// the rows would display. Catches nil errors and navigation bugs without the game client.
//   node test-ui.mjs
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

const mocks = `
unpack = unpack or table.unpack
strsplit = function(sep, s) local t = {} for p in string.gmatch(s .. sep, "(.-)" .. sep:gsub("%p", "%%%0")) do t[#t+1] = p end return unpack(t) end
tinsert = table.insert
local NOOP = function() end
local FIELDS = { Instructions = true } -- looked up as fields, not methods
local Methods = {}
local function newWidget(kind, name)
  local w = { _kind = kind, _name = name, _text = "", _shown = true, _w = 560, _h = 286, _checked = false, _enabled = true, _scripts = {} }
  return setmetatable(w, { __index = function(t, k)
    local m = Methods[k]
    if m then return m end
    if FIELDS[k] then return nil end
    if type(k) ~= "string" or k:sub(1, 1):match("%l") then return nil end -- custom fields are plain
    return NOOP
  end })
end
Methods.SetText = function(self, t) self._text = t or "" end
Methods.GetText = function(self) return self._text end
Methods.Show = function(self) self._shown = true end
Methods.Hide = function(self) self._shown = false end
Methods.SetShown = function(self, v) self._shown = v and true or false end
Methods.IsShown = function(self) return self._shown end
Methods.SetScript = function(self, n, fn) self._scripts[n] = fn end
Methods.GetScript = function(self, n) return self._scripts[n] end
Methods.HookScript = function(self, n, fn)
  local prev = self._scripts[n]
  self._scripts[n] = function(...) if prev then prev(...) end fn(...) end
end
Methods.GetHeight = function(self) return self._h end
Methods.GetWidth = function(self) return self._w end
Methods.GetPoint = function() return "CENTER", UIParent, "CENTER", 0, 0 end
Methods.SetChecked = function(self, v) self._checked = v and true or false end
Methods.GetChecked = function(self) return self._checked end
Methods.HasFocus = function() return false end
Methods.Enable = function(self) self._enabled = true end
Methods.Disable = function(self) self._enabled = false end
Methods.IsEnabled = function(self) return self._enabled end
Methods.CreateFontString = function() return newWidget("FontString") end
Methods.CreateTexture = function() return newWidget("Texture") end
function CreateFrame(kind, name, parent, template)
  local w = newWidget(kind, name)
  if template and template:find("SearchBoxTemplate") then w.Instructions = newWidget("FontString") end
  if name then _G[name] = w end
  return w
end
UIParent = newWidget("Frame", "UIParent")
GameTooltip = newWidget("GameTooltip", "GameTooltip")
UIErrorsFrame = newWidget("MessageFrame")
UISpecialFrames = {}
FauxScrollFrame_Update = NOOP
FauxScrollFrame_GetOffset = function() return 0 end
FauxScrollFrame_SetOffset = NOOP
FauxScrollFrame_OnVerticalScroll = NOOP
C_Timer = { After = function(_, fn) fn() end }
hooksecurefunc = NOOP
IsModifiedClick = function() return false end
ChatEdit_InsertLink = NOOP
DEFAULT_CHAT_FRAME = { AddMessage = NOOP }
SlashCmdList = {}
Enum = { TooltipDataType = { Item = 0 } }
TooltipDataProcessor = { AddTooltipPostCall = NOOP }
C_Map = { GetMapInfo = function(id) return { name = "map" .. id } end }
UnitFactionGroup = function() return "Alliance" end
GetTime = function() return 0 end
`;
const check = (code, name) => {
  if (lauxlib.luaL_loadbuffer(L, to_luastring(code), code.length, to_luastring(name)) !== lua.LUA_OK) throw new Error("syntax " + name + ": " + to_jsstring(lua.lua_tostring(L, -1)));
};
function run(code, name = "test") {
  check(code, name);
  if (lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
}
run(mocks, "mocks");

// load the addon in TOC order with (addonName, ns)
const toc = fs.readFileSync(path.join(root, "Dropper.toc"), "utf8").split(/\r?\n/).filter((l) => l && !l.startsWith("#"));
const files = [];
for (const entry of toc) {
  const p = path.join(root, entry.replace(/\\/g, "/"));
  if (p.endsWith(".xml")) {
    for (const m of fs.readFileSync(p, "utf8").matchAll(/<Script file="([^"]+)"\/>/g)) files.push(path.join(path.dirname(p), m[1]));
  } else files.push(p);
}
run("__ns = {}");
for (const f of files) {
  const src = fs.readFileSync(f, "utf8");
  check(src, "@" + path.relative(root, f));
  lua.lua_pushstring(L, to_luastring("Dropper"));
  lua.lua_getglobal(L, to_luastring("__ns"));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) throw new Error(`runtime in ${path.relative(root, f)}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}
console.log(`loaded ${files.length} files with mock frames`);

const scenario = `
local R, UI = Dropper.Recorder, Dropper.UI
local function fail(msg) error("ui test: " .. msg, 2) end
local function strip(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
DropperDB = {}
R.Init(DropperDB)
local function g(npc, n) return "Creature-0-1-0-0-" .. npc .. "-" .. n end
R.NoteNpc(999001, "Test Murloc", 12)
for i = 1, 12 do
  local slots = { { sources = { { guid = g(999001, i) } } } }
  if i % 4 == 0 then table.insert(slots, { itemId = 299999, name = "Test Fin", quality = 2, sources = { { guid = g(999001, i) } } }) end
  if i <= 6 then table.insert(slots, { itemId = 2589, name = "Linen Cloth", quality = 1, sources = { { guid = g(999001, i), qty = 2 } } }) end
  R.Record({ slots = slots, pos = { uiMap = 1429, x = 40 + i, y = 50 } })
end
for i = 1, 4 do R.Record({ slots = { { itemId = 5191, name = "Cruel Barb", quality = 3, sources = { { guid = g(639, i) } } } } }) end

local F = DropperFrame
local function visibleRows(list)
  local out = {}
  for i = 1, list.visible do local r = list.rows[i] if r._shown then out[#out + 1] = r end end
  return out
end
local function click(row) row._scripts.OnClick(row) end
local function hover(row) row._scripts.OnEnter(row) end

-- 1. My Loot view, empty search lists every looted source by corpses
UI.OpenLoot("")
F = DropperFrame
local res = visibleRows(F.results)
if #res ~= 2 then fail("expected 2 looted sources, got " .. #res) end
if not strip(res[1].left._text):find("Test Murloc") then fail("most-looted first, got " .. strip(res[1].left._text)) end
if strip(res[1].right._text) ~= "12 looted" then fail("corpse count text: " .. strip(res[1].right._text)) end
hover(res[1])

-- 2. select the murloc: header, tabs, loot rows sorted by drop %
click(res[1])
if strip(F.header.name._text) ~= "Test Murloc" then fail("header name " .. strip(F.header.name._text)) end
if not strip(F.header.info._text):find("12 corpses looted") then fail("header info " .. strip(F.header.info._text)) end
local rows = visibleRows(F.sources)
if #rows ~= 2 then fail("expected 2 loot rows, got " .. #rows) end
if not strip(rows[1].left._text):find("Linen Cloth") or strip(rows[1].right._text) ~= "50%" or strip(rows[1].mid._text) ~= "6 / 12" or strip(rows[1].lvl._text) ~= "2.0" then
  fail("linen row: " .. strip(rows[1].left._text) .. " | " .. strip(rows[1].lvl._text) .. " | " .. strip(rows[1].mid._text) .. " | " .. strip(rows[1].right._text))
end
if not strip(rows[2].left._text):find("Test Fin") or strip(rows[2].right._text) ~= "25%" then fail("fin row") end
if F.zoneDropdown._shown then fail("zone dropdown should be hidden in My Loot") end
if strip(F.columns[1].text._text) ~= "Drop %" then fail("column label " .. strip(F.columns[1].text._text)) end
hover(rows[1])

-- 3. search narrows with the shared ranking; exact name auto-selects
F.search:SetText("vancleef"); F.search._scripts.OnTextChanged(F.search, true)
res = visibleRows(F.results)
if #res ~= 1 or not strip(res[1].left._text):find("Edwin VanCleef") then fail("search vancleef") end
if not (strip(F.header.name._text) == "Edwin VanCleef") then fail("single match should auto-select") end
F.search:SetText("Test Murloc"); F.search._scripts.OnTextChanged(F.search, true)
if strip(F.header.name._text) ~= "Test Murloc" then fail("exact match should select") end

-- 4. click Linen Cloth -> Items view with that item; back returns to the murloc in My Loot
rows = visibleRows(F.sources)
click(rows[1])
if strip(F.header.name._text) ~= "Linen Cloth" then fail("item view header " .. strip(F.header.name._text)) end
if F.search:GetText() ~= "2589" then fail("item search text " .. F.search:GetText()) end
local src = visibleRows(F.sources)
local foundMurloc = false
for _, r in ipairs(src) do if strip(r.left._text):find("Test Murloc") then foundMurloc = true end end
if not foundMurloc then fail("recorded murloc should appear among Linen Cloth sources") end
if strip(F.columns[1].text._text) ~= "Chance" then fail("column label back to Chance") end
if not F.back._enabled then fail("back should be enabled") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Test Murloc" then fail("back should return to the murloc, got " .. strip(F.header.name._text)) end
if F.search:GetText() ~= "Test Murloc" then fail("back should restore the mob search, got " .. F.search:GetText()) end

-- 5. view buttons keep each view's state
F.viewButtons[1]._scripts.OnClick(F.viewButtons[1]) -- Items
if strip(F.header.name._text) ~= "Linen Cloth" then fail("Items view should keep Linen Cloth") end
F.viewButtons[2]._scripts.OnClick(F.viewButtons[2]) -- My Loot
if strip(F.header.name._text) ~= "Test Murloc" then fail("My Loot view should keep the murloc") end

-- 6. Items view tabs and recipe tabs still work; Hide SoD toggles the right filter on Created By
UI.Open("bolt of silk cloth")
local madeTab
for _, t in ipairs(F.tabs) do if t.kind == "made" and t._shown then madeTab = t end end
if not madeTab then fail("Created By tab should show for Bolt of Silk Cloth") end
madeTab._scripts.OnClick(madeTab)
if strip(F.hideFriendly.label._text) ~= "Hide SoD" then fail("checkbox label on Created By") end
F.hideFriendly._checked = true
F.hideFriendly._scripts.OnClick(F.hideFriendly)
if not DropperDB.ui.hideSoD or DropperDB.ui.hideFriendly then fail("Created By checkbox must toggle Hide SoD only") end
F.hideFriendly._checked = false
F.hideFriendly._scripts.OnClick(F.hideFriendly)

-- 7. sorting the loot list by column
UI.OpenLoot("Test Murloc")
local nameCol
for _, h in ipairs(F.columns) do if h.key == "name" then nameCol = h end end
nameCol._scripts.OnClick(nameCol)
rows = visibleRows(F.sources)
if not strip(rows[1].left._text):find("Linen Cloth") then fail("name sort ascending") end
nameCol._scripts.OnClick(nameCol)
rows = visibleRows(F.sources)
if not strip(rows[1].left._text):find("Test Fin") then fail("name sort descending") end

-- 8. empty recorder message
R.Reset()
UI.OpenLoot("")
if not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("Nothing recorded yet") then fail("empty message") end
print("ui scenario passed")
`;
run(scenario, "scenario");
console.log("test-ui: OK");
