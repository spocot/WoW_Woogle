// Runs the real window code (UI/Window.lua) against mock frames in the fengari Lua VM:
// opens views, searches, clicks rows, switches views and goes back, then checks the text
// the rows would display. Catches nil errors and navigation bugs without the game client.
//   node test-ui.mjs
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import fengari from "fengari";
import { lua51Problems } from "./lib/upvalues.mjs";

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
Methods.IsVisible = Methods.IsShown -- (parents aren't followed)
Methods.SetScript = function(self, n, fn) self._scripts[n] = fn end
Methods.GetScript = function(self, n) return self._scripts[n] end
Methods.HookScript = function(self, n, fn)
  local prev = self._scripts[n]
  self._scripts[n] = function(...) if prev then prev(...) end fn(...) end
end
Methods.GetHeight = function(self) return self._h end
Methods.GetWidth = function(self) return self._w end
Methods.SetWidth = function(self, w) self._w = w end
Methods.SetScale = function(self, s) self._scale = s end
Methods.GetScale = function(self) return self._scale or 1 end
Methods.SetSize = function(self, w, h) self._setW, self._setH = w, h end -- recorded only: layout tests set _w/_h themselves
Methods.SetHeight = function(self, h) self._setH = h end -- recorded only, like SetSize
Methods.SetResizeBounds = function(self, ...) self._bounds = { ... } end
Methods.IsMouseOver = function() return false end
Methods.GetPoint = function() return "CENTER", UIParent, "CENTER", 0, 0 end
Methods.SetChecked = function(self, v) self._checked = v and true or false end
Methods.GetChecked = function(self) return self._checked end
Methods.HasFocus = function() return false end
Methods.Enable = function(self) self._enabled = true end
Methods.Disable = function(self) self._enabled = false end
Methods.IsEnabled = function(self) return self._enabled end
Methods.CreateFontString = function() return newWidget("FontString") end
Methods.SetFont = function(self, file, size, flags) self._font = { file, size, flags } end
Methods.GetFont = function(self) local f = rawget(self, "_font") if f then return f[1], f[2], f[3] end return "Fonts/FRIZQT__.TTF", 12, "" end
Methods.SetTextColor = function(self, r, g, b) self._color = { r, g, b } end
CreateFont = function(name) local f = newWidget("Font", name) rawset(_G, name, f) return f end
for _, n in ipairs({ "GameFontNormal", "GameFontNormalSmall", "GameFontNormalLarge", "GameFontNormalHuge", "GameFontHighlight",
                     "GameFontHighlightSmall", "GameFontDisable", "GameFontDisableSmall" }) do _G[n] = newWidget("Font", n) end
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
time, date = os.time, os.date
__cursorX, __cursorY = 0, 0
GetCursorPosition = function() return __cursorX, __cursorY end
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
const toc = fs.readFileSync(path.join(root, "Woogle.toc"), "utf8").split(/\r?\n/).filter((l) => l && !l.startsWith("#"));
const files = [];
for (const entry of toc) {
  const p = path.join(root, entry.replace(/\\/g, "/"));
  if (p.endsWith(".xml")) {
    for (const m of fs.readFileSync(p, "utf8").matchAll(/<Script file="([^"]+)"\/>/g)) files.push(path.join(path.dirname(p), m[1]));
  } else files.push(p);
}
run("__ns = {}");
// Globals the addon's own files create (during load and the whole scenario) must be intended
// ones: a misspelled or out-of-scope name silently becomes a global otherwise.
run(`
__strayGlobals = {}
local ALLOWED = { Woogle = true, WoogleData = true, WoogleDB = true, SLASH_WOOGLE1 = true, SLASH_WOOGLE2 = true,
                  SLASH_WOOGLE3 = true, Woogle_OnAddonCompartmentClick = true }
setmetatable(_G, { __newindex = function(t, k, v)
  local info = debug.getinfo(2, "S")
  local src = info and info.source or ""
  local dir = src:match("^@(%a+)[^%w]") -- "@Core/DB.lua" or, on Windows, "@Core\\DB.lua"
  if not ALLOWED[k] and (dir == "Core" or dir == "UI" or dir == "Recorder") then
    __strayGlobals[#__strayGlobals + 1] = tostring(k) .. " (" .. src:sub(2) .. ")"
  end
  rawset(t, k, v)
end })
`, "globals guard");
for (const f of files) {
  const src = fs.readFileSync(f, "utf8");
  check(src, "@" + path.relative(root, f));
  lua.lua_pushstring(L, to_luastring("Woogle"));
  lua.lua_getglobal(L, to_luastring("__ns"));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) throw new Error(`runtime in ${path.relative(root, f)}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}
console.log(`loaded ${files.length} files with mock frames`);

// The client runs Lua 5.1 (60 upvalues per function, 200 active locals); this VM is 5.3 and
// would accept more, so check the addon's own code against 5.1's limits. Data files are tables only.
{
  const problems = files.filter((f) => !f.includes(path.sep + "Data" + path.sep)).flatMap(lua51Problems);
  if (problems.length) throw new Error("Lua 5.1 limits:\n  " + problems.join("\n  "));
}

const scenario = `
local R, UI = Woogle.Recorder, Woogle.UI
local function fail(msg) error("ui test: " .. msg, 2) end
local function strip(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
WoogleDB = {}
R.Init(WoogleDB)
local function g(npc, n) return "Creature-0-1-0-0-" .. npc .. "-" .. n end
R.NoteNpc(999001, "Test Murloc", 12)
for i = 1, 12 do
  local slots = { { sources = { { guid = g(999001, i) } } } }
  if i % 4 == 0 then table.insert(slots, { itemId = 299999, name = "Test Fin", quality = 2, sources = { { guid = g(999001, i) } } }) end
  if i <= 6 then table.insert(slots, { itemId = 2589, name = "Linen Cloth", quality = 1, sources = { { guid = g(999001, i), qty = 2 } } }) end
  R.Record({ slots = slots, pos = { uiMap = 1429, x = 40 + i, y = 50 } })
end
for i = 1, 4 do R.Record({ slots = { { itemId = 5191, name = "Cruel Barb", quality = 3, sources = { { guid = g(639, i) } } } } }) end

local F = WoogleFrame
local function visibleRows(list)
  local out = {}
  for i = 1, list.visible do local r = list.rows[i] if r._shown then out[#out + 1] = r end end
  return out
end
local function click(row) row._scripts.OnClick(row) end
local function hover(row) row._scripts.OnEnter(row) end

-- 1. My Data view, empty search lists every looted source by corpses
UI.OpenLoot("")
F = WoogleFrame
-- (My Data lists the items too, test 49: here only where they came from)
local function sourceRows() local out = {} for _, r in ipairs(visibleRows(F.results)) do if r.src.kind ~= "item" then out[#out + 1] = r end end return out end
local res = sourceRows()
if #res ~= 2 then fail("expected 2 looted sources, got " .. #res) end
if not strip(res[1].left._text):find("Test Murloc") then fail("most-looted first, got " .. strip(res[1].left._text)) end
if not strip(res[1].left._text):find("12 looted") or strip(res[1].right._text) ~= "now" then fail("count and time: " .. strip(res[1].left._text) .. " | " .. strip(res[1].right._text)) end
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
if F.zoneDropdown._shown then fail("zone dropdown should be hidden in My Data") end
if strip(F.columns[1].text._text) ~= "Drop %" then fail("column label " .. strip(F.columns[1].text._text)) end
hover(rows[1])

-- 3. search narrows with the shared ranking; exact name auto-selects
F.search:SetText("vancleef"); F.search._scripts.OnTextChanged(F.search, true)
res = visibleRows(F.results)
if #res ~= 1 or not strip(res[1].left._text):find("Edwin VanCleef") then fail("search vancleef") end
if not (strip(F.header.name._text) == "Edwin VanCleef") then fail("single match should auto-select") end
F.search:SetText("Test Murloc"); F.search._scripts.OnTextChanged(F.search, true)
if strip(F.header.name._text) ~= "Test Murloc" then fail("exact match should select") end

-- 4. click Linen Cloth -> Items view with that item; back returns to the murloc in My Data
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
F.viewButtons[2]._scripts.OnClick(F.viewButtons[2]) -- My Data
if strip(F.header.name._text) ~= "Test Murloc" then fail("My Data view should keep the murloc") end

-- 6. Items view tabs and recipe tabs still work; Hide SoD toggles the right filter on Created By
UI.Open("bolt of silk cloth")
local madeTab
for _, t in ipairs(F.tabs) do if t.kind == "made" and t._shown then madeTab = t end end
if not madeTab then fail("Created By tab should show for Bolt of Silk Cloth") end
madeTab._scripts.OnClick(madeTab)
if strip(F.hideFriendly.label._text) ~= "Hide SoD" then fail("checkbox label on Created By") end
F.hideFriendly._checked = true
F.hideFriendly._scripts.OnClick(F.hideFriendly)
if not WoogleDB.ui.hideSoD or WoogleDB.ui.hideFriendly then fail("Created By checkbox must toggle Hide SoD only") end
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

-- 9. Quests view: a grid of panels (Objectives, Givers, Rewards on the left; Chain on the right)
local function tab(kind) for _, t in ipairs(F.tabs) do if t.kind == kind and t._shown then return t end end end
local function clickTab(kind) local t = tab(kind) if not t then fail("tab " .. kind .. " not shown") end t._scripts.OnClick(t) end
local function rowTexts() local out = {} for _, r in ipairs(visibleRows(F.sources)) do out[#out + 1] = strip(r.left._text) .. " | " .. strip(r.lvl._text) .. " | " .. strip(r.mid._text) .. " | " .. strip(r.right._text) end return out end
local function cellsText(r)
  local parts = { strip(r.left._text) }
  for _, c in ipairs(r.cells) do parts[#parts + 1] = strip(c._text) end
  return table.concat(parts, " | ")
end
-- { [panelKey] = { panel = p, rows = { visible rows } } }
local function details()
  local out = {}
  for key, p in pairs(F.questGrid.panels) do
    local rows = {}
    for i = 1, p.visible do if p.rows[i]._shown then rows[#rows + 1] = p.rows[i] end end
    out[key] = { panel = p, rows = rows }
  end
  return out
end
local function texts(sec) local out = {} for _, r in ipairs(sec.rows) do out[#out + 1] = cellsText(r) end return out end
local function labels(p) local out = {} for _, l in ipairs(p.labels) do out[#out + 1] = l._text end return table.concat(out, ",") end
UI.OpenQuests("176")
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("quest header (an elite quest: Group) " .. strip(F.header.name._text)) end
local info = strip(F.header.info._text)
if not info:find("Level 11") or not info:find("Alliance") or not info:find("Elwynn Forest") then fail("quest info " .. info) end
for _, t in ipairs(F.tabs) do if t._shown then fail("no tabs in the Quests view, got " .. t.kind) end end
if not F.questGrid._shown or F.sourcesPanel._shown then fail("the quest grid replaces the list") end
if F.nameFilter._shown then fail("no name filter in the Quests view") end
if not F.questText._shown or not strip(F.questText._text):find("Hogger") then fail("quest text under the header: " .. strip(F.questText._text)) end
local d = details()
if labels(d.obj.panel) ~= "Where,Need" or labels(d.giv.panel) ~= "Where,Role" or labels(d.rew.panel) ~= "Type,Count"
  or labels(d.chain.panel) ~= "Lvl,Req,Step" then fail("panel column labels") end
local t = texts(d.obj)
if #t ~= 1 or not t[1]:find("Huge Gnoll Claw") or not t[1]:find("x1$") or not t[1]:find("dropped by 1 mob") then fail("objectives: " .. table.concat(t, " / ")) end
t = texts(d.giv)
if #t ~= 3 or not t[1]:find("^Wanted Poster") or not t[1]:find("Start$") or not t[3]:find("^Marshal Dughan") or not t[3]:find("End$") then fail("givers: " .. table.concat(t, " / ")) end
t = texts(d.rew)
-- (Forever added a fourth item, from AllTheThings: whether it is a choice and how many isn't known;
-- the reputation row is below the panel's five)
if #t ~= 5 or not t[1]:find("^Footman Tunic | Choice | x1") or not t[4]:find("^Apprentice Wizard's Gown") or t[5] ~= "Experience | XP | 875" then
  fail("rewards: " .. table.concat(t, " / ")) end
if not strip(d.rew.panel.title._text):find("Classic data") then fail("rewards title notes Classic data") end
if strip(d.chain.panel.title._text):find("steps") then fail("Hogger is not in a chain") end
hover(d.giv.rows[1])

-- 10. reward -> Items view and back; objective item -> its Quests tab -> back to the quest
click(details().rew.rows[1])
if strip(F.header.name._text) ~= "Footman Tunic" then fail("reward click should open the item, got " .. strip(F.header.name._text)) end
if F.questText._shown or F.questGrid._shown or not F.sourcesPanel._shown then fail("Items view shows the list, not the quest grid") end
for _, h in ipairs(F.columns) do if h.key ~= "req" and h.key ~= "dist" and not h._shown then fail("column headers back in the Items view: " .. h.key) end end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("back should return to Hogger") end
click(details().obj.rows[1])
if strip(F.header.name._text) ~= "Huge Gnoll Claw" then fail("objective item click") end
clickTab("quests")
t = rowTexts()
-- the faction marker before the zone, as the Quests sidebar shows it
if #t ~= 1 or not t[1]:find('WANTED: "Hogger" Group | 11 | A Elwynn Forest | needed') then fail("item quests tab: " .. table.concat(t, " / ")) end
click(visibleRows(F.sources)[1])
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("item quests row should open the quest") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Huge Gnoll Claw" then fail("back to the claw") end

-- 11. a quest outside a chain lists what comes before and after it
UI.OpenQuests("2")
d = details()
if strip(d.chain.panel.title._text) ~= "Before and after" then fail("chain panel title for a quest outside a chain: " .. strip(d.chain.panel.title._text)) end
local hunt, ashen
for _, r in ipairs(d.chain.rows) do
  local txt = cellsText(r)
  if txt:find("The Hunt Completed") then hunt = r if not txt:find("unlocks$") then fail("after link: " .. txt) end end
  if txt:find("The Ashenvale Hunt") then ashen = r if not txt:find("requires$") then fail("before link: " .. txt) end end
end
if not hunt or not ashen then fail("Sharptalon's Claw should link The Ashenvale Hunt and The Hunt Completed") end
click(hunt)
if strip(F.header.name._text) ~= "The Hunt Completed" then fail("chain click, got " .. strip(F.header.name._text)) end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Sharptalon's Claw" then fail("back from chain") end

-- 12. Forever-new quest: tag and reward note; search ranks your faction first
UI.OpenQuests("an ancient grudge")
if not strip(F.header.name._text):find("An Ancient Grudge") or not strip(F.header.name._text):find("New in Forever") then fail("forever quest header") end
t = texts(details().rew)
-- (its rewards come from AllTheThings)
if #t < 2 or not t[1]:find("^Deepgrave Trousers New | Reward") then fail("forever quest rewards: " .. table.concat(t, " / ")) end
UI.OpenQuests("490")
t = texts(details().rew)
local note
for i, s in ipairs(t) do if s:find("^Items not in any open data yet") then note = i end end
if not note then fail("forever reward note: " .. table.concat(t, " / ")) end
click(details().rew.rows[note]) -- info rows do nothing
if not strip(F.header.name._text):find("Gnarlpine Furbolg") then fail("info row click must not navigate") end
UI.OpenQuests("defias")
res = visibleRows(F.results)
if #res < 2 then fail("defias quest search") end
for i = 1, 2 do if strip(res[i].right._text):find("^H") then fail("Horde quest ranked above Alliance ones for an Alliance player") end end

-- 13. Sold by tab: bundled vendors, price column, faction filter, tooltip, map click
local function colLabel(key) for _, h in ipairs(F.columns) do if h.key == key then return strip(h.text._text) end end end
UI.Open("coarse thread")
if strip(F.header.name._text) ~= "Coarse Thread" then fail("coarse thread header") end
if not tab("vend") or strip(tab("vend")._text) ~= "Sold by" then fail("Sold by tab missing") end
clickTab("vend")
if colLabel("name") ~= "Vendor" or colLabel("level") ~= "Stock" or colLabel("chance") ~= "Price" then fail("vendor column labels") end
if strip(F.hideFriendly.label._text) ~= "Hide other faction" or not F.hideFriendly._shown then fail("vendor checkbox label") end
t = rowTexts()
if #t < 5 then fail("expected vendor rows, got " .. #t) end
if not t[1]:find("| 10c$") then fail("cheapest first, price text: " .. t[1]) end
if not strip(F.sourceNote._text):find("^%d+ vendors") then fail("vendor note: " .. strip(F.sourceNote._text)) end
hover(visibleRows(F.sources)[1])
visibleRows(F.sources)[1]._scripts.OnClick(visibleRows(F.sources)[1], "RightButton") -- no menus here: the map
if strip(F.header.name._text) ~= "Coarse Thread" then fail("right-click a vendor without menus pins it, staying here") end
-- the faction filter drops Horde-only vendors
local before = #rowTexts()
F.hideFriendly._checked = true
F.hideFriendly._scripts.OnClick(F.hideFriendly)
if not WoogleDB.ui.hideOtherFaction or WoogleDB.ui.hideFriendly then fail("vendor checkbox must toggle Hide other faction only") end
for _, line in ipairs(rowTexts()) do if line:find("other faction") then fail("other-faction vendor still listed: " .. line) end end
F.hideFriendly._checked = false
F.hideFriendly._scripts.OnClick(F.hideFriendly)
-- limited stock and reputation requirements
UI.Open("6270")
clickTab("vend")
t = rowTexts()
if not t[1]:find("| 1/2.5h |") then fail("limited stock text: " .. t[1]) end
UI.Open("17348")
clickTab("vend")
local starred = false
for _, line in ipairs(rowTexts()) do if line:find("%*") then starred = true end end
if not starred then fail("requirement marker on reputation vendors") end
hover(visibleRows(F.sources)[1])

-- 14. merchant recording shows in My Data (Sells) and in Sold by
R.RecordMerchant({ npcId = 66, name = "Tharynn Bouden", full = true, items = {
  { itemId = 2320, price = 12, numAvailable = -1 }, { itemId = 6270, price = 200, numAvailable = 1 } } })
UI.OpenLoot("tharynn")
res = visibleRows(F.results)
if #res ~= 1 or not strip(res[1].left._text):find("sells 2$") then fail("vendor in My Data results: " .. (res[1] and strip(res[1].left._text) or "none")) end
if strip(F.header.name._text) ~= "Tharynn Bouden" or not strip(F.header.info._text):find("sells 2 items") then fail("vendor header " .. strip(F.header.info._text)) end
if not tab("vend") or strip(tab("vend")._text) ~= "Sells" then fail("Sells tab") end
if tab("drops") then fail("no Loot tab for a vendor you never looted") end
if colLabel("level") ~= "Stack" or colLabel("chance") ~= "Price" then fail("Sells column labels") end
t = rowTexts()
if #t ~= 2 or not t[1]:find("Coarse Thread") or not t[1]:find("12c$") or not t[2]:find("limited") then fail("Sells rows: " .. table.concat(t, " / ")) end
click(visibleRows(F.sources)[1])
if strip(F.header.name._text) ~= "Coarse Thread" then fail("Sells row should open the item") end
clickTab("vend")
F.nameFilter:SetText("tharynn"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local seenRow
for _, line in ipairs(rowTexts()) do if line:find("Tharynn Bouden") then seenRow = line end end
if not seenRow or not seenRow:find("12c$") then fail("recorded price in Sold by: " .. tostring(seenRow)) end
if not strip(F.sourceNote._text):find("price you saw") then fail("recorded price note") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Tharynn Bouden" then fail("back to the vendor") end

-- 15. a price paid with a reputation discount shows the base price (not blue); Sells shows base too
R.RecordMerchant({ npcId = 777, name = "Amy Davenport", full = true, reaction = 6, who = "Mainchar-Realm", items = {
  { itemId = 2320, price = 9, numAvailable = -1 }, { itemId = 2321, price = 90, numAvailable = -1 } } })
UI.Open("coarse thread")
clickTab("vend")
F.nameFilter:SetText("amy"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local rowsAmy = visibleRows(F.sources)
if #rowsAmy ~= 1 or strip(rowsAmy[1].right._text) ~= "10c" or rowsAmy[1].right._text:find("33ccff") then fail("discounted row should show base 10c in white: " .. (rowsAmy[1] and rowsAmy[1].right._text or "none")) end
hover(rowsAmy[1])
UI.OpenLoot("amy")
clickTab("vend")
t = rowTexts()
local fine
for _, line in ipairs(t) do if line:find("Fine Thread") then fine = line end end
if not fine or not fine:find("1s$") then fail("Sells shows base price: " .. tostring(fine)) end
hover(visibleRows(F.sources)[1])

-- 16. sidebar layout: results list fills the sidebar, tabs wrap when the details panel is narrow
if F.results.visible < 10 then fail("sidebar results list should be tall, got " .. F.results.visible .. " rows") end
UI.Open("coarse thread")
if F.tabRows ~= 1 then fail("three tabs should fit one row, got " .. tostring(F.tabRows)) end
F.header._w = 150
F.sourcesPanel._scripts.OnSizeChanged(F.sourcesPanel)
if F.tabRows < 2 then fail("tabs should wrap on a narrow panel, got " .. tostring(F.tabRows)) end
F.header._w = 560
F.sourcesPanel._scripts.OnSizeChanged(F.sourcesPanel)
if F.tabRows ~= 1 then fail("tabs should unwrap again") end
if not tab("vend") then fail("tabs must stay shown after re-wrapping") end

-- 17. dragging the divider resizes the sidebar, is clamped, saved, and double-click resets it
F._w = 1000
F._scripts.OnSizeChanged(F)
local div = F.divider
div._scripts.OnMouseDown(div)
__cursorX = 62 + 8 + 350 -- frame left 0 + padding + half gap + desired width
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 350 or WoogleDB.window.sidebar ~= 350 or F.search._w ~= 316 then fail("drag to 350: panel " .. tostring(F.resultsPanel._w) .. " saved " .. tostring(WoogleDB.window.sidebar)) end
div._scripts.OnMouseDown(div)
__cursorX = 5000
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 1000 - 62 - 20 - 16 - 440 then fail("drag is clamped to leave room for details: " .. tostring(F.resultsPanel._w)) end
div._scripts.OnMouseDown(div)
__cursorX = 10
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 180 then fail("drag is clamped to the minimum: " .. tostring(F.resultsPanel._w)) end
div._scripts.OnDoubleClick(div)
if F.resultsPanel._w ~= 270 then fail("double-click resets: " .. tostring(F.resultsPanel._w)) end
F._w = 560
F._scripts.OnSizeChanged(F)

-- 17b. the view strip: an icon per view, a tooltip naming it, only the view shown marked
do
  if #F.viewButtons ~= 13 or #UI.NAV ~= 13 then fail("view strip: " .. #F.viewButtons .. " buttons") end
  local function marked()
    local on = {}
    for _, b in ipairs(F.viewButtons) do
      if b.active ~= b.bar._shown then fail("view strip: the bar follows the mark: " .. b.view) end
      if b.active then on[#on + 1] = b.view end
    end
    return table.concat(on, ",")
  end
  for _, b in ipairs(F.viewButtons) do
    b._scripts.OnClick(b)
    if marked() ~= b.view then fail("view strip: " .. b.view .. " clicked, marked: " .. marked()) end
    if F.title._shown ~= (b.view ~= "all") then fail("the window title hides only on the All page: " .. b.view) end
    b._scripts.OnEnter(b)
    b._scripts.OnLeave(b)
  end
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 17c. nothing selected: the view's page with a hint and what you looked up last, no filter row or
-- column headers; a recent row opens; the title bar names the view; chance bars; the tab chosen
do
  local D = Woogle.DB
  UI.ShowItem(2589)
  if F.empty._shown or not F.filterRow._shown or not F.colRow._shown then fail("an item shown: no empty page") end
  if strip(F.viewName._text) ~= "Items" then fail("title bar: " .. strip(F.viewName._text)) end
  UI.ShowItem(2592)
  local r = WoogleDB.ui.recent
  if r[1].k ~= "item" or r[1].i ~= 2592 or r[1].n ~= "Wool Cloth" or r[2].i ~= 2589 then fail("recent lookups, newest first") end
  UI.ShowItem(2589)
  local seen = 0
  for _, x in ipairs(WoogleDB.ui.recent) do if x.k == "item" and x.i == 2589 then seen = seen + 1 end end
  if seen ~= 1 or WoogleDB.ui.recent[1].i ~= 2589 then fail("looked up again: moved to the front, once") end
  clickTab("drops")
  local active = {}
  for _, t in ipairs(F.tabs) do if t.active then active[#active + 1] = t.kind end end
  if #active ~= 1 or active[1] ~= "drops" then fail("one tab marked: " .. table.concat(active, ",")) end
  local rows, full = visibleRows(F.sources), 0
  for _, row in ipairs(rows) do
    if row.entry.chance > 0 then
      if not row.bar or not row.bar._shown or row.bar._w > row.barBack._w then fail("a chance bar, at most full: " .. row.left._text) end
      if row.bar._w == row.barBack._w then full = full + 1 end
    end
  end
  -- an unknown item: nothing selected
  UI.ShowItem(987654321)
  if F.header._shown or not F.empty._shown or F.filterRow._shown or F.colRow._shown then fail("nothing selected: the empty page") end
  if strip(F.empty.title._text) ~= "Items" or not F.empty.recent._shown then fail("empty page: the view and its recent lookups") end
  local first = F.empty.rows[1]
  if not first._shown or strip(first.left._text) ~= "Linen Cloth" then fail("recent row: " .. strip(first.left._text)) end
  for _, b in ipairs(F.empty.rows) do if b._shown and b.entry.kind ~= "item" then fail("only items on the Items page") end end
  first._scripts.OnEnter(first)
  first._scripts.OnClick(first)
  if strip(F.header.name._text) ~= "Linen Cloth" or F.empty._shown then fail("a recent row opens") end
  -- never more than RECENT_MAX of a kind
  for _, id in ipairs({ 117, 159, 774, 2070, 2318, 2447, 2449, 2770, 2835, 765, 4306, 4338 }) do if D.GetItem(id) then UI.ShowItem(id) end end
  if #UI.recents("item", 99) ~= UI.RECENT_MAX then fail("recent lookups kept: " .. #UI.recents("item", 99)) end
  -- the All page with no query lists them too, every kind
  UI.OpenAll("")
  local P = Woogle.SearchPage.frame
  local header, entries = false, 0
  for _, b in ipairs(P.rows) do
    if b._shown and b.row and b.row.header == "Recent" then header = true end
    if b._shown and b.row and b.row.entry then entries = entries + 1 end
  end
  if not header or entries < 1 then fail("All page: recent lookups") end
  F.credit._scripts.OnEnter(F.credit)
  F.clearPins._scripts.OnEnter(F.clearPins)
  F.clearPins._scripts.OnClick(F.clearPins)
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 18. word search in the window: "thick clam" lists Thick-shelled Clam
UI.Open("thick clam")
local foundClam = false
for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text) == "Thick-shelled Clam" then foundClam = true end end
if not foundClam then fail("thick clam should list Thick-shelled Clam") end

-- 19. result tags and chain positions
UI.Open("huge gnoll claw")
local tagged
for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text) == "Huge Gnoll Claw" then tagged = strip(r.right._text) end end
if tagged ~= "quest item" then fail("Huge Gnoll Claw should be tagged quest item, got " .. tostring(tagged)) end
UI.OpenQuests("the defias brotherhood")
local labels = {}
for _, r in ipairs(visibleRows(F.results)) do
  local txt = strip(r.left._text)
  if txt:find("^The Defias Brotherhood") then labels[#labels + 1] = txt:match("%((%d+%a%a of %d+)%)") or "none" end
end
if #labels < 6 then fail("expected the Defias Brotherhood chain in results, got " .. #labels) end
for _, l in ipairs(labels) do if l == "none" then fail("every Defias Brotherhood quest should show its chain position") end end
UI.OpenQuests("132")
if not strip(F.header.info._text):find("2nd of %d+ in chain") then fail("quest header chain position: " .. strip(F.header.info._text)) end

-- 20. Chain panel: every step of the Defias chain, the open quest highlighted, side quests indented
UI.OpenQuests("135")
d = details()
if strip(d.chain.panel.title._text) ~= "Chain (7 steps)" then fail("chain panel title: " .. strip(d.chain.panel.title._text)) end
local steps, current, side = {}, nil, 0
for _, r in ipairs(d.chain.rows) do
  local name, step = strip(r.left._text), strip(r.cells[3]._text)
  if step:match("^%d+%a%a$") then steps[#steps + 1] = step end
  if name:find("^> ") then current = name .. " | " .. step end
  if step == "side" then side = side + 1 end
end
if table.concat(steps, ",") ~= "1st,2nd,3rd,4th,5th,6th,7th" then fail("chain steps: " .. table.concat(steps, ",")) end
if current ~= "> The Defias Brotherhood | 3rd" then fail("current step highlight: " .. tostring(current)) end
if side < 1 then fail("Red Silk Bandanas should show as a side quest") end
local seventh
for _, r in ipairs(d.chain.rows) do if strip(r.cells[3]._text) == "7th" then seventh = r end end
click(seventh)
if not strip(F.header.info._text):find("7th of 7") then fail("clicking 7th should open it: " .. strip(F.header.info._text)) end
local cur7
for _, r in ipairs(details().chain.rows) do if strip(r.left._text):find("^> ") then cur7 = strip(r.cells[3]._text) end end
if cur7 ~= "7th" then fail("highlight should move to 7th, got " .. tostring(cur7)) end
F.back._scripts.OnClick(F.back)
if not strip(F.header.info._text):find("3rd of 7") then fail("back to the 3rd step") end

-- 21. Req column in the chain panel; completed and in-log quests are marked
C_QuestLog = {
  IsQuestFlaggedCompleted = function(id) return id == 65 end,
  IsOnQuest = function(id) return id == 132 end,
}
UnitLevel = function() return 12 end
UI.OpenQuests("135")
local byStep = {}
for _, r in ipairs(details().chain.rows) do byStep[strip(r.cells[3]._text)] = r end
local first, second, third = byStep["1st"], byStep["2nd"], byStep["3rd"]
if not first or not first.left._text:find("ReadyCheck%-Ready") then fail("completed step should carry the check mark: " .. tostring(first and first.left._text)) end
if not second or not second.left._text:find("IncompleteQuestIcon") then fail("in-log step should carry the grey in-progress mark") end
if third.left._text:find("ReadyCheck") then fail("a step you have not started has no mark") end
if strip(first.cells[2]._text) ~= "14" or not first.cells[2]._text:find("ff5555") then fail("Req 14 in red for a level 12 character: " .. first.cells[2]._text) end
UnitLevel = function() return 20 end
UI.OpenQuests("135")
for _, r in ipairs(details().chain.rows) do if strip(r.cells[3]._text) == "1st" and r.cells[2]._text ~= "14" then fail("Req not red at level 20: " .. r.cells[2]._text) end end
UI.OpenQuests("65")
if not strip(F.header.info._text):find("completed") then fail("header shows completed: " .. strip(F.header.info._text)) end
UI.OpenQuests("132")
if not strip(F.header.info._text):find("in your log") then fail("header shows in your log") end
hover(visibleRows(F.results)[1])
hover(details().chain.rows[1])
UI.Open("coarse thread")
clickTab("vend")
local reqHeader
for _, h in ipairs(F.columns) do if h.key == "req" then reqHeader = h end end
if reqHeader._shown then fail("Req header hidden in the Items view") end
if visibleRows(F.sources)[1].req._shown then fail("Req cells hidden in the Items view") end
C_QuestLog, UnitLevel = nil, nil

-- 22. minimap button: toggles the window, right-click opens the options, drag moves it, /woogle minimap hides it
Minimap = CreateFrame("Frame", "Minimap")
Minimap._w = 140
Minimap.GetCenter = function() return 500, 400 end
local MB = Woogle.MinimapButton
if not MB then fail("minimap button module not loaded") end
local btn = MB.Create()
if not btn or not btn._shown then fail("minimap button created and shown") end
if WoogleDB.minimap.angle ~= 200 then fail("default angle") end
local wasShown = F._shown
btn._scripts.OnClick(btn, "LeftButton")
if F._shown == wasShown then fail("left-click toggles the window") end
btn._scripts.OnClick(btn, "LeftButton")
local realOpen, optionsOpened = Woogle.Options.Open, 0
Woogle.Options.Open = function() optionsOpened = optionsOpened + 1 return true end
btn._scripts.OnClick(btn, "RightButton")
if optionsOpened ~= 1 then fail("right-click opens the options") end
-- the addon compartment: the same clicks
local shownBefore = F._shown
Woogle_OnAddonCompartmentClick("Woogle", "RightButton")
if optionsOpened ~= 2 or F._shown ~= shownBefore then fail("compartment right-click opens the options") end
Woogle_OnAddonCompartmentClick("Woogle", "LeftButton")
if F._shown == shownBefore then fail("compartment left-click toggles the window") end
Woogle_OnAddonCompartmentClick("Woogle", "LeftButton")
Woogle.Options.Open = realOpen
btn._scripts.OnEnter(btn)
btn._scripts.OnDragStart(btn)
__cursorX, __cursorY = 500, 470 -- straight above the minimap's center
btn._scripts.OnUpdate(btn)
btn._scripts.OnDragStop(btn)
if math.abs(WoogleDB.minimap.angle - 90) > 0.01 then fail("dragging sets the angle: " .. tostring(WoogleDB.minimap.angle)) end
if btn._scripts.OnUpdate then fail("drag stops updating") end
SlashCmdList.WOOGLE("minimap")
if btn._shown or not WoogleDB.minimap.hide then fail("/woogle minimap hides the button") end
SlashCmdList.WOOGLE("minimap")
if not btn._shown or WoogleDB.minimap.hide then fail("/woogle minimap shows it again") end
if MB.Create() ~= btn then fail("Create is idempotent") end
__cursorX, __cursorY = 0, 0

-- 23. Dist column: nearest vendor first, distances in Dropped by, unknown distances last
local function colShown(key) for _, h in ipairs(F.columns) do if h.key == key then return h._shown end end end
local function distHeader() for _, h in ipairs(F.columns) do if h.key == "dist" then return h end end end
UI.Open("coarse thread")
clickTab("vend")
if not colShown("dist") or strip(visibleRows(F.sources)[1].dist._text) ~= "" then fail("Dist column shown, empty without a position") end
CreateVector2D = function(x, y) return { x = x, y = y } end
local MAPS = { [1429] = { 0, 0, 0 }, [1436] = { 0, 0, 2000 } } -- Elwynn above Westfall, 3000x2000 yd each
C_Map.GetWorldPosFromMapPos = function(id, p)
  local m = MAPS[id]
  if not m then return nil end
  return m[1], { x = m[2] + p.x * 3000, y = m[3] + p.y * 2000 }
end
C_Map.GetBestMapForUnit = function() return 1429 end
__px, __py = 0.42, 0.67 -- next to Tharynn Bouden (Elwynn 41.82,67.16)
C_Map.GetPlayerMapPosition = function() return { x = __px, y = __py } end
UI.Open("coarse thread")
clickTab("vend")
if not colShown("dist") or colLabel("dist") ~= "Dist" then fail("Dist column in Sold by") end
local vrows = visibleRows(F.sources)
if not vrows[1].dist._shown then fail("Dist cells shown in Sold by") end
if not strip(vrows[1].left._text):find("Tharynn Bouden") or strip(vrows[1].dist._text) ~= "6 yd" then
  fail("nearest vendor first: " .. strip(vrows[1].left._text) .. " | " .. strip(vrows[1].dist._text))
end
if vrows[1].dist._text:find("|c") then fail("a vendor in your zone is not greyed") end
local sawBlank = false
for _, r in ipairs(vrows) do
  local txt = strip(r.dist._text)
  if txt == "" then sawBlank = true
  elseif sawBlank then fail("vendors without a distance must come last") end
end
hover(vrows[1])
local dh = distHeader()
dh._scripts.OnClick(dh) -- farthest first; unknown distances stay last
vrows = visibleRows(F.sources)
if strip(vrows[1].dist._text) == "" or strip(vrows[1].left._text):find("Tharynn Bouden") then fail("descending distance: " .. strip(vrows[1].left._text)) end
dh._scripts.OnClick(dh)
-- walking away and reopening the window updates the distances
__px, __py = 0.42, 0.97
F._scripts.OnShow(F)
vrows = visibleRows(F.sources)
local tharynnDist
for _, r in ipairs(vrows) do if strip(r.left._text):find("Tharynn Bouden") then tharynnDist = strip(r.dist._text) end end
if tharynnDist ~= "597 yd" then fail("distance after moving: " .. tostring(tharynnDist)) end
-- Dropped by: distances too, and the default sort stays by chance
UI.Open("2589")
if not colShown("dist") then fail("Dist column in Dropped by") end
local anyDist = false
for _, r in ipairs(visibleRows(F.sources)) do if strip(r.dist._text):find("yd$") then anyDist = true end end
if not anyDist then fail("Linen Cloth sources in Elwynn have distances") end
if strip(F.columns[1].text._text) ~= "Chance" then fail("Dropped by keeps the Chance column") end
local arrowKey
for _, h in ipairs(F.columns) do if h.arrow._shown then arrowKey = h.key end end
if arrowKey ~= "chance" then fail("Dropped by still sorts by chance by default, got " .. tostring(arrowKey)) end
-- My Data lists items, not places: no Dist column
UI.OpenLoot("tharynn")
clickTab("vend")
if colShown("dist") or visibleRows(F.sources)[1].dist._shown then fail("no Dist column in Sells") end
CreateVector2D, C_Map.GetWorldPosFromMapPos, C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition = nil, nil, nil, nil

-- 24. the window can't outgrow the screen; /woogle reset and double-clicking the grip restore it
UIParent._w, UIParent._h = 1600, 900
F._w, F._h = 900, 2000 -- saved taller than the screen, so the grip was off screen
F._scripts.OnShow(F)
if F._setW ~= 900 or F._setH ~= 884 then fail("oversized window shrinks to the screen: " .. tostring(F._setW) .. "x" .. tostring(F._setH)) end
if not F._bounds or F._bounds[3] ~= 1584 or F._bounds[4] ~= 884 then fail("resize bounds stop at the screen") end
-- the least height keeps the whole view strip above the bottom bar (What's new and Options included)
if F._bounds[2] < UI.navBottom() + UI.FOOT_TOP or UI.navBottom() < 13 * 30 then fail("minimum height fits the view strip: " .. tostring(F._bounds[2])) end
F._setW, F._setH = false, false
F._w, F._h = 900, 600
F._scripts.OnShow(F)
if F._setW then fail("a window that fits is left alone") end
WoogleDB.window.sidebar = 400
WoogleDB.window.x = 300
SlashCmdList.WOOGLE("reset")
if F._setW ~= 900 or F._setH ~= 600 or WoogleDB.window.sidebar ~= nil or WoogleDB.window.point ~= "CENTER" or WoogleDB.window.x ~= 0 then
  fail("/woogle reset: " .. tostring(F._setW) .. "x" .. tostring(F._setH) .. " sidebar " .. tostring(WoogleDB.window.sidebar))
end
WoogleDB.window.sidebar = 400
F._setW = false
F.resizeGrip._scripts.OnEnter(F.resizeGrip)
F.resizeGrip._scripts.OnDoubleClick(F.resizeGrip)
if F._setW ~= 900 or WoogleDB.window.sidebar ~= nil then fail("double-clicking the grip resets the window") end
UIParent._w, UIParent._h = 560, 286

-- 25. new item tabs: Fished, Contents, Found in, Disenchants, Disenchanted from; event and source tags
UI.Open("7973") -- Big-mouth Clam
if not tab("fish") or strip(tab("fish")._text) ~= "Fished" or not tab("contents") then fail("clam tabs: Fished and Contents") end
clickTab("contents")
if colLabel("name") ~= "Item" or colLabel("level") ~= "Count" or F.zoneDropdown._shown or F.hideFriendly._shown then fail("Contents columns and filters") end
t = rowTexts()
if not t[1]:find("^Zesty Clam Meat |") or not t[1]:find("100%%$") or not t[2]:find("^Black Pearl") or not t[2]:find("4%.0%%$") then fail("clam contents: " .. table.concat(t, " / ")) end
hover(visibleRows(F.sources)[2])
click(visibleRows(F.sources)[2])
if strip(F.header.name._text) ~= "Black Pearl" then fail("contents row opens the item, got " .. strip(F.header.name._text)) end
clickTab("found")
t = rowTexts()
local clamRow
for _, line in ipairs(t) do if line:find("^Big%-mouth Clam") then clamRow = line end end
if not clamRow or not clamRow:find("4%.0%%$") then fail("Black Pearl found in Big-mouth Clam: " .. table.concat(t, " / ")) end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Big-mouth Clam" then fail("back to the clam") end
local mapOpened
OpenWorldMap = function(id) mapOpened = id end
clickTab("fish")
if colLabel("name") ~= "Where" or colLabel("zone") ~= "Zone" or not F.zoneDropdown._shown or F.hideFriendly._shown then fail("Fished columns and filters") end
t = rowTexts()
if not t[1]:find("Azshara | 10%%$") then fail("first fishing spot: " .. t[1]) end
hover(visibleRows(F.sources)[1])
click(visibleRows(F.sources)[1])
if not mapOpened then fail("clicking a fishing spot opens its map") end
OpenWorldMap = nil
UI.Open("strange dust")
clickTab("defrom")
t = rowTexts()
if not t[1]:find("^Uncommon armor, item level 5%-15 | 1%-2 |  | 80%%$") then fail("disenchanted from: " .. t[1]) end
hover(visibleRows(F.sources)[1])
click(visibleRows(F.sources)[1]) -- a group lists its items in the results; the selection stays
if strip(F.header.name._text) ~= "Strange Dust" or F.search:GetText() ~= "de:1" then fail("group click: " .. F.search:GetText()) end
res = visibleRows(F.results)
if #res < 10 then fail("disenchant group 1 should list its items, got " .. #res) end

for _, r in ipairs(res) do
  local it = r.item
  if not it or it.quality ~= 2 or (it.itemLevel or 0) < 5 or (it.itemLevel or 0) > 15 then fail("group 1 lists uncommon items of level 5-15, got " .. strip(r.left._text)) end
end
click(res[1])
clickTab("de")
if not rowTexts()[1]:find("^Strange Dust | 1%-2 |") then fail("a listed item disenchants into Strange Dust: " .. rowTexts()[1]) end
F.back._scripts.OnClick(F.back)
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Strange Dust" or F.search:GetText() ~= "strange dust" then fail("back returns to the Strange Dust search: " .. F.search:GetText()) end
local deItem
for id, de in pairs(WoogleData.itemX[22]) do if de == 1 then deItem = id break end end
UI.Open(tostring(deItem))
clickTab("de")
t = rowTexts()
if not t[1]:find("^Strange Dust | 1%-2 |") or not strip(F.sourceNote._text):find("Uncommon armor, item level 5%-15") then fail("disenchants into: " .. t[1] .. " / " .. strip(F.sourceNote._text)) end
UI.Open("darkmoon dog")
if not strip(F.header.info._text):find("Darkmoon Faire only") then fail("event item header: " .. strip(F.header.info._text)) end
local dogTag
for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text) == "Darkmoon Dog" then dogTag = strip(r.right._text) end end
if dogTag ~= "event" then fail("Darkmoon Dog tagged event, got " .. tostring(dogTag)) end
clickTab("vend")
if not rowTexts()[1]:find("Darkmoon Faire") then fail("event vendor carries the event name: " .. rowTexts()[1]) end
UI.Open("oily blackmouth")
local fishTag
for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text) == "Oily Blackmouth" then fishTag = strip(r.right._text) end end
if fishTag ~= "fished" then fail("Oily Blackmouth tagged fished, got " .. tostring(fishTag)) end
-- My Data: your catches per zone
for i = 1, 3 do
  R.Record({ fishing = true, pos = { uiMap = 1429, x = 40, y = 60 },
             slots = { { itemId = 6303, name = "Raw Slitherskin Mackerel", quality = 1, sources = { { guid = "GameObject-0-1-2-3-35591-" .. i } } } } })
end
UI.OpenLoot("fishing")
res = visibleRows(F.results)
if #res ~= 1 or not strip(res[1].left._text):find("Fishing: Elwynn Forest") or not strip(res[1].left._text):find("3 caught") then fail("fishing zone in My Data: " .. (res[1] and strip(res[1].left._text) or "none")) end
hover(res[1])
if strip(F.header.name._text) ~= "Fishing: Elwynn Forest" or not strip(F.header.info._text):find("3 catches") then fail("fishing header: " .. strip(F.header.info._text)) end
if not tab("fish") or strip(tab("fish")._text) ~= "Caught" then fail("Caught tab") end
t = rowTexts()
if #t ~= 1 or not t[1]:find("^Raw Slitherskin Mackerel") or not t[1]:find("100%%$") then fail("caught rows: " .. table.concat(t, " / ")) end
hover(visibleRows(F.sources)[1])
if not strip(F.sourceNote._text):find("from 3 catches") then fail("caught note: " .. strip(F.sourceNote._text)) end
-- a new catch while the window is closed shows when it opens again, on the same selection
F._shown = false
R.Record({ fishing = true, pos = { uiMap = 1429, x = 40, y = 60 },
           slots = { { itemId = 6358, name = "Oily Blackmouth", quality = 1, sources = { { guid = "GameObject-0-1-2-3-35591-4" } } } } })
F._shown = true
F._scripts.OnShow(F)
t = rowTexts()
if strip(F.header.name._text) ~= "Fishing: Elwynn Forest" or not strip(F.header.info._text):find("4 catches") or #t ~= 2 then
  fail("reopening refreshes the selected source: " .. strip(F.header.info._text) .. " / " .. table.concat(t, " / "))
end
-- and while it is open, closing the loot window refreshes it
R.Record({ fishing = true, pos = { uiMap = 1429, x = 40, y = 60 },
           slots = { { itemId = 6358, name = "Oily Blackmouth", quality = 1, sources = { { guid = "GameObject-0-1-2-3-35591-5" } } } } })
F.lootWatch._scripts.OnEvent(F.lootWatch, "LOOT_CLOSED")
if not strip(F.header.info._text):find("5 catches") or not strip(visibleRows(F.results)[1].left._text):find("5 caught") then
  fail("closing the loot window refreshes My Data: " .. strip(F.header.info._text))
end

-- 26. My Data: newest first with last-updated times; type and time filters; sort; saved choices
local T = os.time()
WoogleDB.rec.drops[999001].t = T - 2 * 86400 -- Test Murloc: 2 days ago
WoogleDB.rec.drops[639].t = T - 600           -- Edwin VanCleef: 10 minutes ago
WoogleDB.rec.vend[66].t = T - 40 * 86400      -- Tharynn Bouden: 40 days ago
WoogleDB.rec.vend[777].t = T - 3 * 3600       -- Amy Davenport: 3 hours ago
WoogleDB.rec.fish[1429].t = T                 -- Fishing: Elwynn Forest: now
WoogleDB.rec.seen = { n = {}, i = {} } -- (else all were seen just now)
Woogle.MyData.Release() -- (edited behind the recorder's back)
local LF = F.lootFilters
UI.OpenLoot("")
if not LF._shown then fail("My Data shows its filters") end
local function names() local out = {} for _, r in ipairs(sourceRows()) do local x = strip(r.left._text):gsub(" %*", "") out[#out + 1] = x:match("^(.-) [%d|s]") or x end return table.concat(out, ",") end
local function ages() local out = {} for _, r in ipairs(sourceRows()) do out[#out + 1] = strip(r.right._text) end return table.concat(out, ",") end
if names() ~= "Fishing: Elwynn Forest,Edwin VanCleef,Amy Davenport,Test Murloc,Tharynn Bouden" then fail("newest first: " .. names()) end
if ages() ~= "now,10m ago,3h ago,2d ago,5w ago" then fail("last-updated column: " .. ages()) end
if not strip(LF.count._text):find("^%d+ records$") or strip(LF.sort._text) ~= "Sort by recent" then fail("count and sort: " .. strip(LF.count._text) .. " / " .. strip(LF.sort._text)) end
hover(sourceRows()[2])
click(sourceRows()[2])
if not strip(F.header.info._text):find("last 10m ago") then fail("header shows when it was last looted: " .. strip(F.header.info._text)) end
-- type filter: Mobs, Nodes & chests (none), Vendors, Fishing, back to All
local function cycle(b) b._scripts.OnClick(b) end
local function to(label) for _ = 1, 9 do if strip(LF.kind._text) == label then return end cycle(LF.kind) end fail("no type " .. label) end
to("Looted mobs")
if names() ~= "Edwin VanCleef,Test Murloc" or strip(LF.count._text) ~= "2 records" then fail("Mobs: " .. names() .. " / " .. strip(LF.count._text)) end
to("Nodes & chests")
if #visibleRows(F.results) ~= 0 or not F.resultsEmpty._shown or strip(F.resultsEmpty._text) ~= "Nothing recorded matches these filters." then fail("no nodes recorded: " .. strip(F.resultsEmpty._text)) end
to("Vendors")
if names() ~= "Amy Davenport,Tharynn Bouden" then fail("Vendors: " .. names()) end
to("Fishing")
if names() ~= "Fishing: Elwynn Forest" then fail("Fishing: " .. names()) end
to("All activity")
if strip(LF.kind._text) ~= "All activity" then fail("type filter cycles back to All") end
-- time filter: last hour, then last 24 hours
cycle(LF.within)
if strip(LF.within._text) ~= "Last hour" or names() ~= "Fishing: Elwynn Forest,Edwin VanCleef" then fail("Last hour: " .. names()) end
cycle(LF.within)
if names() ~= "Fishing: Elwynn Forest,Edwin VanCleef,Amy Davenport" then fail("Last 24 hours: " .. names()) end
-- the search still narrows within the filters
F.search:SetText("amy"); F.search._scripts.OnTextChanged(F.search, true)
if names() ~= "Amy Davenport" or not strip(LF.count._text):find("^1 of %d+ records$") then fail("search within filters: " .. names()) end
F.search:SetText(""); F.search._scripts.OnTextChanged(F.search, true)
for _ = 1, 3 do cycle(LF.within) end -- back to Any time
if strip(LF.within._text) ~= "Any time" then fail("time filter cycles back: " .. strip(LF.within._text)) end
-- sort: Most looted, then Name, then Recent
cycle(LF.sort)
if strip(LF.sort._text) ~= "Sort by most looted" or not names():find("^Test Murloc,Fishing: Elwynn Forest,Edwin VanCleef") then fail("Most looted: " .. names()) end
cycle(LF.sort)
if names() ~= "Amy Davenport,Edwin VanCleef,Fishing: Elwynn Forest,Test Murloc,Tharynn Bouden" then fail("Name: " .. names()) end
if WoogleDB.ui.lootSort ~= "name" or WoogleDB.ui.lootKind ~= "all" or WoogleDB.ui.lootWithin ~= 0 then fail("filter choices are saved") end
cycle(LF.sort)
hover(LF.min)
-- other views give the results their space back
UI.Open("coarse thread")
if LF._shown then fail("filters only in My Data") end

-- 27. NPCs view: search, header, Trains / Drops / Sells / Quests tabs, filters, links from other views
local NB = F.viewButtons[4]
if NB.view ~= "npcs" then fail("fourth view button is NPCs") end
NB._scripts.OnClick(NB)
if strip(F.search.Instructions._text) ~= "NPC name or title" or not F.npcFilters._shown or F.lootFilters._shown then fail("NPCs view sidebar") end
if not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("open Filters to list") then fail("NPCs empty hint: " .. strip(F.resultsEmpty._text)) end
F.search:SetText("khelden"); F.search._scripts.OnTextChanged(F.search, true)
if not strip(F.header.name._text):find("^Khelden Bremen") or not strip(F.header.name._text):find("<Mage Trainer>") then fail("NPC header: " .. strip(F.header.name._text)) end
if not strip(F.header.info._text):find("Mage trainer") or not strip(F.header.info._text):find("Elwynn Forest") then fail("NPC info: " .. strip(F.header.info._text)) end
if not tab("trains") or strip(tab("trains")._text) ~= "Trains" or tab("drops") then fail("a trainer has Trains and no Drops") end
clickTab("trains")
if colLabel("name") ~= "Spell" or colLabel("level") ~= "Lvl" or colLabel("chance") ~= "Cost" then fail("Trains columns") end
local fb
for _, line in ipairs(rowTexts()) do if line:find("^Fireball %(Rank 2%)") then fb = line end end
if not fb or not fb:find("| 6 |") or not fb:find("1s$") then fail("Fireball row: " .. tostring(fb)) end
hover(visibleRows(F.sources)[1])
-- a mob: Drops tab, an item click goes to Items and back returns
F.search:SetText("hogger"); F.search._scripts.OnTextChanged(F.search, true)
if strip(F.header.name._text) ~= "Hogger" or not tab("drops") or strip(tab("drops")._text) ~= "Drops" then fail("Hogger: " .. strip(F.header.name._text)) end
clickTab("drops")
if colLabel("name") ~= "Item" or colLabel("chance") ~= "Chance" or #rowTexts() < 3 then fail("Hogger drops: " .. #rowTexts()) end
local firstDrop = strip(visibleRows(F.sources)[1].left._text)
hover(visibleRows(F.sources)[1])
click(visibleRows(F.sources)[1])
if strip(F.header.name._text) ~= firstDrop then fail("drop row opens the item: " .. strip(F.header.name._text) .. " vs " .. firstDrop) end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Hogger" or not F.npcFilters._shown then fail("back returns to Hogger in NPCs") end
hover(visibleRows(F.results)[1])
-- filters: Vendors with no name lists every vendor; the count line says how many
local NF = F.npcFilters
F.search:SetText(""); F.search._scripts.OnTextChanged(F.search, true)
NF.kind._scripts.OnClick(NF.kind)
if strip(NF.kind._text) ~= "Vendors" or #visibleRows(F.results) < 10 or not strip(NF.count._text):find("^%d+ NPCs$") then fail("Vendors list: " .. strip(NF.count._text)) end
if WoogleDB.ui.npcFilter ~= "vendor" then fail("NPC filter is saved") end
for _ = 1, 80 do if strip(NF.kind._text) == "All NPCs" then break end NF.kind._scripts.OnClick(NF.kind) end
if strip(NF.kind._text) ~= "All NPCs" then fail("filter cycles back to All NPCs: " .. strip(NF.kind._text)) end
-- Items view: click a vendor in Sold by opens it in NPCs, with its Sells tab
UI.Open("coarse thread")
clickTab("vend")
local vrow = visibleRows(F.sources)[1]
local vname = strip(vrow.left._text):match("^(.-) <") or strip(vrow.left._text)
vrow._scripts.OnClick(vrow, "LeftButton")
if not F.npcFilters._shown or not strip(F.header.name._text):find(vname, 1, true) or not tab("vend") then fail("click opens the vendor in NPCs: " .. strip(F.header.name._text)) end
clickTab("vend")
local sellsThread = false
for _, line in ipairs(rowTexts()) do if line:find("^Coarse Thread") then sellsThread = true end end
if not sellsThread or colLabel("chance") ~= "Price" then fail("Sells tab lists Coarse Thread") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Coarse Thread" then fail("back from the vendor: " .. strip(F.header.name._text)) end
-- Created By: a recipe taught by trainers lists them in NPCs
UI.Open("bolt of silk cloth")
clickTab("made")
hover(visibleRows(F.sources)[1])
click(visibleRows(F.sources)[1])
if F.search:GetText() ~= "trains:3839" or #visibleRows(F.results) < 3 then fail("trainers of Bolt of Silk Cloth: " .. F.search:GetText() .. " / " .. #visibleRows(F.results)) end
for _, r in ipairs(visibleRows(F.results)) do
  local tr = Woogle.DB.GetTrainer(r.npcId)
  if not tr or tr.label ~= "Tailoring trainer" then fail("lists tailoring trainers: " .. strip(r.left._text) .. " / " .. tostring(tr and tr.label)) end
end
click(visibleRows(F.results)[1])
clickTab("trains")
F.nameFilter:SetText("bolt of silk"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local silkRow
for _, line in ipairs(rowTexts()) do if line:find("^Bolt of Silk Cloth") then silkRow = line end end
if not silkRow or not silkRow:find("Tailoring 125") then fail("the trainer teaches Bolt of Silk Cloth at Tailoring 125: " .. tostring(silkRow)) end
for _, r in ipairs(visibleRows(F.sources)) do if strip(r.left._text):find("^Bolt of Silk Cloth") then click(r) break end end
if strip(F.header.name._text) ~= "Bolt of Silk Cloth" or strip(F.search.Instructions._text) ~= "Spell or recipe name" then fail("a trainer's spell row opens it in Spells: " .. strip(F.header.name._text)) end
-- Quests view: click an NPC in the Givers panel opens it; an object giver opens in Objects
UI.OpenQuests("176")
local givers = details().giv.rows
local poster, dughan
for _, r in ipairs(givers) do
  local name = strip(r.left._text)
  if name:find("^Wanted Poster") then poster = r end
  if name:find("^Marshal Dughan") then dughan = r end
end
poster._scripts.OnClick(poster, "RightButton")
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("right-clicking an object giver stays on the quest") end
poster._scripts.OnClick(poster, "LeftButton")
if not strip(F.header.name._text):find("^Wanted Poster") or not strip(F.header.info._text):find("Quest object") then
  fail("clicking an object giver opens it in Objects: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("back from Objects to the quest: " .. strip(F.header.name._text)) end
givers = details().giv.rows
for _, r in ipairs(givers) do if strip(r.left._text):find("^Marshal Dughan") then dughan = r end end
dughan._scripts.OnClick(dughan, "RightButton")
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("right-click a quest giver without menus pins it, staying here") end
dughan._scripts.OnClick(dughan, "LeftButton")
if not F.npcFilters._shown or not strip(F.header.name._text):find("^Marshal Dughan") then fail("click a quest giver opens it in NPCs: " .. strip(F.header.name._text)) end
if not tab("quests") then fail("the giver's Quests tab") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= 'WANTED: "Hogger" Group' then fail("back returns to the quest: " .. strip(F.header.name._text)) end
SlashCmdList.WOOGLE("npc hogger")
if strip(F.header.name._text) ~= "Hogger" or not F.npcFilters._shown then fail("/woogle npc opens the NPCs view: " .. strip(F.header.name._text)) end
UI.Open("coarse thread")

-- 28. Options page (game Settings API mocked): controls read and write through Woogle's options
local settings, inits, controls = {}, {}, {}
local function control(c) c.SetParentInitializer = function(self, p, on) self.parent, self.enabled = p, on end controls[#controls + 1] = c return c end
local registered, opened
Settings = {
  VarType = { Boolean = "boolean", Number = "number", String = "string" },
  RegisterVerticalLayoutCategory = function(name) return { name = name, GetID = function() return "woogle-category" end } end,
  RegisterProxySetting = function(cat, variable, varType, name, default, get, set)
    local s = { variable = variable, varType = varType, name = name, default = default, get = get, set = set }
    settings[variable] = s
    return s
  end,
  CreateCheckbox = function(cat, setting) return control({ setting = setting }) end,
  CreateSliderOptions = function(min, max, step) return { min = min, max = max, step = step, SetLabelFormatter = function(self, _, fmt) self.fmt = fmt end } end,
  CreateSlider = function(cat, setting, o) return control({ setting = setting, options = o }) end,
  CreateControlTextContainer = function()
    local d = {}
    return { Add = function(self, v, l) d[#d + 1] = { value = v, label = l } end, GetData = function() return d end }
  end,
  CreateDropdown = function(cat, setting, options) return control({ setting = setting, choices = options() }) end,
  RegisterAddOnCategory = function(c) registered = c end,
  OpenToCategory = function(id) opened = id end,
}
SettingsPanel = { GetLayout = function() return { AddInitializer = function(self, i) inits[#inits + 1] = i end } end }
CreateSettingsListSectionHeaderInitializer = function(text) return { header = text } end
CreateSettingsButtonInitializer = function(name, text, click) return { button = name, click = click } end
MinimalSliderWithSteppersMixin = { Label = { Right = 1 } }
local O = Woogle.Options
local cat = O.BuildPanel()
if not cat or registered ~= cat or cat.name ~= "Woogle" then fail("options page registered as Woogle") end
local headers = {}
for _, i in ipairs(inits) do if i.header then headers[#headers + 1] = i.header end end
if table.concat(headers, ",") ~= "Item tooltips,Window,Appearance: theme,Appearance: any theme,Loot recorder,Sharing with other players (beta)" then fail("option sections: " .. table.concat(headers, ",")) end
-- Appearance (UI/Theme.lua): presets, Start Custom from, Custom's fields, and options on any theme
do
  local T = Woogle.Theme
  local function S(key) local s = settings["WOOGLE_" .. key] if not s then fail("no setting " .. key) end return s end
  local themeChoices = {}
  for _, c in ipairs(controls) do
    if c.setting.variable == "WOOGLE_THEME" then for _, ch in ipairs(c.choices) do themeChoices[#themeChoices + 1] = ch.value end end
  end
  if table.concat(themeChoices, ",") ~= "classic,dark,alliance,horde,arcane,custom" then fail("theme choices: " .. table.concat(themeChoices, ",")) end
  local colorButtons = 0
  for _, i in ipairs(inits) do if i.button and i.button:find("colour$") then colorButtons = colorButtons + 1 end end
  if colorButtons ~= #T.COLOR_FIELDS then fail("a colour button per Custom colour: " .. colorButtons) end
  local _, _, _, buttons = T.Registered()
  if #buttons < 13 then fail("the window's panel buttons follow the theme: " .. #buttons) end
  S("THEME").set("dark")
  if T.current.border ~= "thin" or T.current.buttons ~= "flat" then fail("Dark: thin border, flat buttons") end
  if buttons[1].flat.fill._shown ~= true then fail("flat buttons drawn flat") end
  -- the other controls follow: edit boxes, checkboxes, back and close, scroll bars, rows, the grip
  local _, _, _, _, ctl = T.Registered()
  local kinds = {}
  for _, rec in ipairs(ctl) do kinds[rec.kind] = (kinds[rec.kind] or 0) + 1 end
  if (kinds.edit or 0) < 3 or (kinds.check or 0) < 3 or (kinds.icon or 0) ~= 2 or (kinds.row or 0) < 10 or (kinds.tint or 0) ~= 1 then
    local list = {}
    for k, n in pairs(kinds) do list[#list + 1] = k .. "=" .. n end
    fail("themed controls: " .. table.concat(list, ","))
  end
  local function first(kind) for _, rec in ipairs(ctl) do if rec.kind == kind then return rec end end end
  if not first("edit").flat.fill._shown or not first("check").flat.fill._shown or not first("icon").glyph._shown then fail("Dark: flat boxes, checkboxes and icon buttons") end
  S("THEMEBUTTONS").set("classic")
  if T.current.buttons ~= "classic" or buttons[1].flat.fill._shown then fail("Controls: Classic on top of Dark") end
  if first("edit").flat.fill._shown or first("check").flat.fill._shown or first("icon").glyph._shown then fail("Classic controls: the game's art again") end
  S("THEMEBUTTONS").set("theme")
  -- changing a Custom field on a preset: Custom starts as a copy of it
  S("THEMEBORDER").set("none")
  if O.Get("theme") ~= "custom" or T.current.border ~= "none" or T.current.accent[3] ~= T.PRESETS.dark.accent[3] then fail("Custom from Dark, border none") end
  S("THEMEBORDER").set("gold")
  if T.current.border ~= "gold" or O.Get("themeCustom").border ~= "gold" then fail("Custom: the gold frame") end
  S("THEMECOPY").set("horde")
  if O.Get("theme") ~= "custom" or T.current.bg[1] ~= T.PRESETS.horde.bg[1] or T.current.border ~= "dialog" then fail("Start Custom from Horde") end
  if S("THEMECOPY").get() ~= "horde" or O.Get("themeCustom").base ~= "horde" then fail("Start Custom from shows Horde") end
  if T.PRESETS.horde.border ~= "dialog" or T.PRESETS.dark.border ~= "thin" then fail("the presets themselves never change") end
  S("THEMETEXTURE").set(false)
  if T.current.texture ~= false or O.Get("themeCustom").texture ~= false then fail("Custom: no background pattern") end
  S("THEMEOPACITY").set(0.5)
  S("THEMEFONTSCALE").set(1.2)
  S("THEMEFONT").set("arial")
  if T.current.opacity ~= 0.5 or T.current.fontScale ~= 1.2 or T.current.font ~= "arial" then fail("opacity, font size and font") end
  local wf = WoogleFontNormal
  if not wf or not rawget(wf, "_font") or not wf._font[1]:find("ARIALN") or math.abs(wf._font[2] - 14.4) > 0.01 then fail("Woogle's fonts: Arial Narrow at 120%") end
  if not rawget(wf, "_color") or wf._color[1] ~= T.current.accent[1] or WoogleFontHighlight._color[3] ~= T.current.text[3] then fail("accent and text colours on the fonts") end
  if rawget(GameFontNormal, "_font") then fail("the game's own fonts stay as they are") end
  local bgs = T.Registered()
  local windowBg, pageBg
  for _, rec in ipairs(bgs) do if rec.cover then pageBg = rec else windowBg = rec end end
  if not windowBg or not pageBg then fail("the window's and the All page's backgrounds follow the theme") end
  -- back to the defaults
  for _, k in ipairs({ "theme", "themeCustom", "themeFont", "themeFontScale", "themeOpacity", "themeButtons" }) do WoogleDB.options[k] = nil end
  O.Apply(nil)
  if T.current.border ~= "dialog" or T.current.buttons ~= "classic" or T.current.opacity ~= 1 then fail("Classic by default") end
end
local count = 0
for _ in pairs(settings) do count = count + 1 end
if count < 16 then fail("expected the full set of options, got " .. count) end
local function S(key) local s = settings["WOOGLE_" .. key] if not s then fail("no setting " .. key) end return s end
-- every control that depends on a checkbox is usable exactly while that checkbox is on
local function checkDependencies(when)
  local n = 0
  for _, c in ipairs(controls) do
    if c.parent then
      n = n + 1
      local expect = c.parent.setting.get()
      -- the channel switches matter while you share or use other players' data
      if c.setting.variable == "WOOGLE_SYNCGUILD" or c.setting.variable == "WOOGLE_SYNCGROUP" then
        expect = settings.WOOGLE_SYNCSHARE.get() or settings.WOOGLE_SYNCUSE.get()
      end
      if (c.enabled() and true or false) ~= (expect and true or false) then
        fail(c.setting.variable .. " follows " .. c.parent.setting.variable .. " (" .. when .. ")")
      end
    end
  end
  if n < 8 then fail("dependent controls: " .. n) end
end
checkDependencies("all on")
for _, parent in ipairs({ "TOOLTIP", "TIPDROPS", "TIPVENDORS", "RECORDLOOT", "SYNCUSE" }) do
  local was = S(parent).get()
  S(parent).set(not was)
  checkDependencies(parent .. " toggled")
  S(parent).set(was)
end
S("SYNCSHARE").set(true)
checkDependencies("sharing on")
S("SYNCUSE").set(false)
checkDependencies("sharing on, using off")
S("SYNCSHARE").set(false)
checkDependencies("both off")
S("SYNCUSE").set(true)
checkDependencies("all on again")
-- tooltip options write WoogleDB.options
S("TIPDROPS").set(false)
if O.Get("tipDrops") ~= false or WoogleDB.options.tipDrops ~= false or S("TIPDROPS").get() ~= false then fail("Dropped by checkbox") end
S("TIPDROPS").set(true)
S("TOOLTIPMODIFIER").set("alt")
if O.Get("tooltipModifier") ~= "alt" then fail("modifier dropdown") end
S("TOOLTIPMODIFIER").set("none")
-- window: scale, Escape, default view, reset button
S("SCALE").set(1.2)
if F._scale ~= 1.2 then fail("window scale applies at once: " .. tostring(F._scale)) end
S("SCALE").set(1)
S("ESCAPECLOSES").set(false)
for _, name in ipairs(UISpecialFrames) do if name == "WoogleFrame" then fail("Escape no longer closes the window") end end
S("ESCAPECLOSES").set(true)
local inSpecial = 0
for _, name in ipairs(UISpecialFrames) do if name == "WoogleFrame" then inSpecial = inSpecial + 1 end end
if inSpecial ~= 1 then fail("Escape closes the window again (listed once): " .. inSpecial) end
S("OPENVIEW").set("npcs")
UI.Toggle() UI.Toggle() -- close, then open on NPCs
if not F._shown or not F.npcFilters._shown then fail("the window opens on NPCs") end
S("OPENVIEW").set("last")
UI.Open("coarse thread")
UI.Toggle() UI.Toggle()
if not strip(F.header.name._text):find("Coarse Thread") then fail("Open on: last used keeps the view") end
UIParent._w, UIParent._h = 1600, 900
F._w, F._h = 900, 600
local function button(name) for _, i in ipairs(inits) do if i.button == name then return i end end fail("no button " .. name) end
F._setW = false
button("Window size and position").click()
if F._setW ~= 900 then fail("Reset button resets the window: " .. tostring(F._setW)) end
WoogleDB.sync = { peers = { ["X-Realm"] = Woogle.Sync.NewPeer("X-Realm") } }
-- Forget all asks first: nothing goes until the popup is accepted
do
  local asked
  StaticPopupDialogs = {}
  StaticPopup_Show = function(which, arg) asked = StaticPopupDialogs[which] asked.arg = arg end
  button("Other players' data").click()
  if not asked or asked.arg ~= "1 player" or next(WoogleDB.sync.peers) == nil then fail("Forget all asks before it deletes") end
  asked.OnAccept()
  if next(WoogleDB.sync.peers) ~= nil then fail("Forget all clears other players' data") end
  asked = nil
  button("Other players' data").click()
  if asked then fail("nothing stored: nothing to ask") end
  StaticPopup_Show, StaticPopupDialogs = nil, nil
  WoogleDB.sync = { peers = { ["X-Realm"] = Woogle.Sync.NewPeer("X-Realm") } }
  button("Other players' data").click()
  if next(WoogleDB.sync.peers) == nil then fail("no popups: nothing is deleted unasked") end
  WoogleDB.sync = { peers = {} }
end
UIParent._w, UIParent._h = 560, 286
-- proxied: minimap button and recorder switch keep their own saved values
if S("MINIMAP").get() ~= true then fail("minimap shown") end
S("MINIMAP").set(false)
if not WoogleDB.minimap.hide or S("MINIMAP").get() ~= false then fail("minimap checkbox hides the button") end
S("MINIMAP").set(true)
if WoogleDB.minimap.hide then fail("minimap checkbox shows it again") end
S("RECORDLOOT").set(false)
if R.IsEnabled() or S("RECORDLOOT").get() ~= false then fail("recorder switch off") end
S("RECORDLOOT").set(true)
if not R.IsEnabled() then fail("recorder switch back on") end
S("MINSAMPLES").set(25)
if R.MIN_SAMPLES ~= 25 then fail("own-rate threshold") end
S("MINSAMPLES").set(10)
SlashCmdList.WOOGLE("options")
if opened ~= "woogle-category" then fail("/woogle options opens the page") end
if next(WoogleDB.options) ~= nil then fail("all back to defaults, nothing stored") end
Settings, SettingsPanel, CreateSettingsListSectionHeaderInitializer, CreateSettingsButtonInitializer, MinimalSliderWithSteppersMixin = nil, nil, nil, nil, nil

-- 29. other players' data in the window: pooled rates and prices in teal, with the legend
local SY = Woogle.Sync
local srcNpc = Woogle.DB.GetSources(2589, "drops")[1].id
local function peerWith(name, payload) local p = SY.NewPeer(name) SY.MergePayload(p, payload) WoogleDB.sync.peers[name] = p end
WoogleDB.sync = { peers = {} }
peerWith("P1-Realm", "d" .. srcNpc .. ":20:1:2589=10,10~v66:1:1:2320=11,1,0,1,0~e1:1")
peerWith("P2-Realm", "d" .. srcNpc .. ":20:1:2589=10,10~e1:1")
Woogle.DB.InvalidatePeers()
UI.Open("2589")
clickTab("drops")
F.nameFilter:SetText(strip(Woogle.DB.GetNpc(srcNpc).name):lower()); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local pooledRow = visibleRows(F.sources)[1]
if not pooledRow or not pooledRow.right._text:find("40e0d0") or strip(pooledRow.right._text) ~= "50%" then
  fail("pooled rate in teal: " .. tostring(pooledRow and pooledRow.right._text))
end
if not strip(F.sourceNote._text):find("Teal = pooled with other players") then fail("teal legend: " .. strip(F.sourceNote._text)) end
hover(pooledRow)
F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
UI.Open("coarse thread")
clickTab("vend")
F.nameFilter:SetText("tharynn"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
-- Tharynn was visited by you in step 14 (your own price wins); another player's price shows for a vendor you did not visit
local mine = visibleRows(F.sources)[1]
if not mine or mine.right._text:find("40e0d0") then fail("your own visit wins over another player's") end
F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
WoogleDB.sync.peers = {}
peerWith("P1-Realm", "v295:1:1:2320=11,1,0,1,0~e1:1")
Woogle.DB.InvalidatePeers()
UI.Open("coarse thread")
clickTab("vend")
F.nameFilter:SetText("farley"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local peerRow = visibleRows(F.sources)[1]
if not peerRow or not peerRow.right._text:find("40e0d0") or not strip(F.sourceNote._text):find("Teal = price another player saw") then
  fail("another player's price in teal: " .. tostring(peerRow and peerRow.right._text) .. " / " .. strip(F.sourceNote._text))
end
hover(peerRow)
F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
WoogleDB.sync.peers = {}
Woogle.DB.InvalidatePeers()

-- 30. loot pools: the World drop tab lists every mob of the item's pools; an NPC's Drops tab ends
-- with the pools it rolls on, and clicking one lists the pool's items in the Items view
UI.Open("8254")
if not tab("pool") or strip(tab("pool")._text) ~= "World drop" or not tab("drops") then fail("Imperial Red Circlet: Dropped by and World drop tabs") end
clickTab("pool")
local poolCount = #Woogle.DB.GetSources(8254, "pool")
if not strip(F.sourceNote._text):find("^A world drop from " .. poolCount .. " mobs") then fail("World drop note: " .. strip(F.sourceNote._text)) end
if colLabel("dist") ~= "Dist" or #visibleRows(F.sources) < 5 then fail("World drop rows are mob sources with a Dist column") end
hover(visibleRows(F.sources)[1])
-- your kills of its mobs, counted together, scale the whole list (blue) and show in the note
local topMob = Woogle.DB.GetSources(8254, "pool")[1].id
WoogleDB.rec.drops[topMob] = { n = 5000, t = 1, i = { [8254] = { 2, 2 } } }
R.Init(WoogleDB)
UI.Open("8254")
clickTab("pool")
local poolNote = strip(F.sourceNote._text)
if not poolNote:find("You: 2 in 5000 corpses, Classic data expects") or not poolNote:find("Chances x0%.%d%d from these kills") then fail("World drop note with your counts: " .. poolNote) end
local scaledRow = visibleRows(F.sources)[1]
if not scaledRow.right._text:find("33ccff") then fail("scaled World drop rows in blue: " .. scaledRow.right._text) end
hover(scaledRow)
WoogleDB.rec.drops[topMob] = nil
R.Init(WoogleDB)
local firstPool = Woogle.DB.GetItemPools(8254)[1].pool
local pm = firstPool.mobs[1].id
UI.OpenNpcs(tostring(pm))
if not F.npcFilters._shown or not tab("drops") then fail("pool mob " .. pm .. " opens in NPCs with a Drops tab") end
clickTab("drops")
F.nameFilter:SetText(firstPool.label:lower()); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
local poolRow = visibleRows(F.sources)[1]
if not poolRow or not strip(poolRow.left._text):find("^Also rolls on: " .. firstPool.label:gsub("%p", "%%%0")) then fail("pool row in NPC drops: " .. tostring(poolRow and strip(poolRow.left._text))) end
if not strip(F.sourceNote._text):find("world%-drop pool") then fail("NPC drops note names the pools: " .. strip(F.sourceNote._text)) end
hover(poolRow)
local npcName = strip(F.header.name._text)
click(poolRow)
if F.npcFilters._shown or strip(F.search._text) ~= "pool:" .. firstPool.id or #visibleRows(F.results) < 5 then
  fail("clicking a pool lists its items in Items: " .. strip(F.search._text) .. ", " .. #visibleRows(F.results))
end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= npcName or not F.npcFilters._shown then fail("back returns to the NPC: " .. strip(F.header.name._text)) end
F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)

-- 31. one NPC in My Data and in NPCs: right-click (a sidebar row or the header) crosses over, back returns
WoogleDB.rec.drops[448] = { n = 7, t = (time or os.time)() - 7200, i = { [1931] = { 2, 2 } } }
R.Init(WoogleDB)
UI.OpenLoot("hogger")
if strip(F.header.name._text) ~= "Hogger" or not strip(F.header.info._text):find("right%-click: NPC details") then
  fail("My Data header for Hogger: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
end
local lootRow
for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text):find("^Hogger") then lootRow = r end end
if not lootRow then fail("Hogger in the My Data list") end
hover(lootRow)
lootRow._scripts.OnClick(lootRow, "RightButton")
if not F.npcFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("right-click in My Data opens Hogger in NPCs") end
local npcInfo = strip(F.header.info._text)
if not npcInfo:find("you looted 7, 2h ago") or not npcInfo:find("right%-click: My Data") then fail("NPC header shows your record: " .. npcInfo) end
F.back._scripts.OnClick(F.back)
if not F.lootFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("back returns to My Data") end
F.header._scripts.OnClick(F.header, "RightButton")
if not F.npcFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("header right-click: My Data to NPCs") end
F.header._scripts.OnClick(F.header, "RightButton")
if not F.lootFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("header right-click: NPCs to My Data") end
-- an NPCs sidebar row: right-click opens its loot when you have some; otherwise it just selects
UI.OpenNpcs("hogger")
local npcRow = visibleRows(F.results)[1]
hover(npcRow)
npcRow._scripts.OnClick(npcRow, "RightButton")
if not F.lootFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("NPCs row right-click opens My Data") end
WoogleDB.rec.drops[448] = nil
R.Init(WoogleDB)
UI.OpenNpcs("hogger")
if strip(F.header.info._text):find("My Data") then fail("no My Data hint without a record") end
npcRow = visibleRows(F.results)[1]
npcRow._scripts.OnClick(npcRow, "RightButton")
if not F.npcFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("without loot, right-click just selects") end
-- an NPC's Quests tab: the quests that have you kill it, too (Kobold Vermin: Kobold Camp Cleanup)
UI.OpenNpcs("6")
if not strip(F.header.name._text):find("^Kobold Vermin") or not tab("quests") then fail("Kobold Vermin has a Quests tab: " .. strip(F.header.name._text)) end
clickTab("quests")
local killRow
for _, line in ipairs(rowTexts()) do if line:find("Kobold Camp Cleanup") then killRow = line end end
if not killRow or not killRow:find("objective") then fail("Kobold Camp Cleanup listed as an objective: " .. tostring(killRow)) end

-- 32. quest markers: Dungeon / Raid / Group / Repeatable after the name, in lists, the header and the chain
UI.OpenQuests("the defias brotherhood")
local tagged = {}
for _, r in ipairs(visibleRows(F.results)) do local t = strip(r.left._text) if t:find("Dungeon$") or t:find("Group$") then tagged[#tagged + 1] = t end end
if #tagged < 2 then fail("quest results show Dungeon and Group markers: " .. #tagged) end
UI.OpenQuests("166")
if not strip(F.header.name._text):find("^The Defias Brotherhood Dungeon$") then fail("quest header marker: " .. strip(F.header.name._text)) end
hover(visibleRows(F.results)[1])
UI.OpenQuests("16")
if not strip(F.header.name._text):find("Repeatable$") then fail("repeatable marker: " .. strip(F.header.name._text)) end
UI.OpenQuests("167")
if not strip(F.header.name._text):find("Dungeon%*$") then fail("zone-deduced marker has an asterisk: " .. strip(F.header.name._text)) end

-- 33. the Quests view with an empty search lists your quest log, under the log's own headers;
-- ready-to-turn-in quests are marked; it follows quest log changes
local logEntries = {
  { title = "Elwynn Forest", isHeader = true },
  { title = 'WANTED: "Hogger"', questID = 176 },
  { title = "Collapsed Zone", isHeader = true }, -- its quests are hidden: the header is left out
  { title = "Westfall", isHeader = true },
  { title = "The Defias Brotherhood", questID = 65 },
  { title = "A Forever Quest", questID = 999999 },
  { title = "Hidden", questID = 132, isHidden = true },
}
C_QuestLog = {
  GetNumQuestLogEntries = function() return #logEntries, 3 end,
  GetInfo = function(i) return logEntries[i] end,
  IsOnQuest = function(id) for _, e in ipairs(logEntries) do if e.questID == id then return true end end return false end,
  IsComplete = function(id) return id == 176 end,
  IsQuestFlaggedCompleted = function() return false end,
}
UI.OpenQuests("")
local QF = F.questFilters
if not QF._shown then fail("the Quests view shows its filters") end
-- pick a filter value by clicking the (fallback cycling) dropdown until it reads the label
local function pick(dd, label)
  for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
  fail("filter never reads " .. label .. ": " .. strip(dd._text))
end
local function setSearch(t) F.search:SetText(t); F.search._scripts.OnTextChanged(F.search, true) end
local function logList()
  local out = {}
  for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = strip(r.left._text) end
  return out, table.concat(out, " / ")
end
QF.scope:SetChecked(true) QF.scope._scripts.OnClick(QF.scope)
if not QF.status._shown or not QF.zone._shown then fail("status and zone filters for the log") end
local logRows, logText = logList()
if logRows[1] ~= "Elwynn Forest" or not logRows[2]:find('WANTED: "Hogger"') or logRows[3] ~= "Westfall"
  or not logRows[4]:find("The Defias Brotherhood") or not logRows[5]:find("A Forever Quest") or #logRows ~= 5 then
  fail("quest log list: " .. logText)
end
if strip(QF.count._text) ~= "3 quests in your log" then fail("log count: " .. strip(QF.count._text)) end
if not visibleRows(F.results)[2].left._text:find("ActiveQuestIcon") then fail("a quest ready to turn in carries the turn-in mark") end
if not visibleRows(F.results)[4].left._text:find("IncompleteQuestIcon") then fail("other log quests carry the grey in-progress mark") end
click(visibleRows(F.results)[1]) -- a header: nothing happens
hover(visibleRows(F.results)[1])
click(visibleRows(F.results)[2])
if not strip(F.header.name._text):find('^WANTED: "Hogger"') or not strip(F.header.info._text):find("ready to turn in") then
  fail("clicking a log quest opens it: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
end
-- search within the log: every word in the name, or the quest id
setSearch("defias")
logRows, logText = logList()
if #logRows ~= 2 or logRows[1] ~= "Westfall" or not logRows[2]:find("The Defias Brotherhood") or strip(QF.count._text) ~= "1 of 3 quests in your log" then
  fail("searching the log: " .. logText .. " / " .. strip(QF.count._text))
end
setSearch("999999")
if #visibleRows(F.results) ~= 2 then fail("a quest id finds the log quest") end
setSearch("zzzz")
if #visibleRows(F.results) ~= 0 or not strip(F.resultsEmpty._text):find("No quest in your log matches%. Untick In my quest log") then fail("no log match hint: " .. strip(F.resultsEmpty._text)) end
setSearch("")
-- status and zone filters
pick(QF.status, "Ready to turn in")
logRows, logText = logList()
if #logRows ~= 2 or not logRows[2]:find("Hogger") then fail("ready to turn in only: " .. logText) end
pick(QF.status, "In progress")
logRows, logText = logList()
if #logRows ~= 3 or logRows[1] ~= "Westfall" then fail("in progress only: " .. logText) end
pick(QF.status, "Any status")
pick(QF.zone, "Westfall")
logRows, logText = logList()
if #logRows ~= 3 or logRows[1] ~= "Westfall" or strip(QF.count._text) ~= "2 of 3 quests in your log" then fail("Westfall only: " .. logText) end
pick(QF.zone, "Elwynn Forest")
pick(QF.status, "In progress")
if #visibleRows(F.results) ~= 0 or not strip(F.resultsEmpty._text):find("No quest in your log matches these filters") then fail("filters hint: " .. strip(F.resultsEmpty._text)) end
pick(QF.status, "Any status")
pick(QF.zone, "All zones")
-- group by where quests are turned in, or where their objectives are: The Defias Brotherhood
-- (a Westfall header) is handed in in Redridge; a quest the data doesn't know goes last
if strip(QF.group._text) ~= "Log headers" or not QF.group._shown then fail("grouped by the log's headers at first") end
pick(QF.group, "Turn-in zone")
logRows, logText = logList()
if #logRows ~= 6 or logRows[1] ~= "Elwynn Forest" or not logRows[2]:find("Hogger") or logRows[3] ~= "Redridge Mountains"
  or not logRows[4]:find("The Defias Brotherhood") or logRows[5] ~= "Other quests" or not logRows[6]:find("A Forever Quest")
  or strip(QF.count._text) ~= "3 quests in your log" then
  fail("grouped by turn-in zone: " .. logText .. " / " .. strip(QF.count._text))
end
if WoogleDB.ui.questGroup ~= "end" then fail("the grouping is saved: " .. tostring(WoogleDB.ui.questGroup)) end
pick(QF.zone, "Redridge Mountains")
logRows, logText = logList()
if #logRows ~= 2 or not logRows[2]:find("The Defias Brotherhood") then fail("turn-in zone filter: " .. logText) end
pick(QF.group, "Objective zone") -- a delivery: its objective is where it is turned in
logRows, logText = logList()
if #logRows ~= 2 or logRows[1] ~= "Redridge Mountains" or strip(QF.zone._text) ~= "Redridge Mountains" then fail("grouped by objective zone: " .. logText) end
pick(QF.group, "Log headers") -- Redridge is no group of the log's: All zones
logRows, logText = logList()
if #logRows ~= 5 or logRows[1] ~= "Elwynn Forest" or strip(QF.zone._text) ~= "All zones" then fail("back to the log's headers: " .. logText) end
QF.group._scripts.OnEnter(QF.group)
-- you turn in Hogger: the list follows; a zone that is gone resets to All zones
pick(QF.zone, "Elwynn Forest")
table.remove(logEntries, 2)
F.questWatch._scripts.OnEvent(F.questWatch, "QUEST_LOG_UPDATE")
logRows, logText = logList()
if logRows[1] ~= "Westfall" or strip(QF.count._text) ~= "2 quests in your log" or strip(QF.zone._text) ~= "All zones" then
  fail("quest log after turning one in: " .. logText .. " / " .. strip(QF.count._text) .. " / " .. strip(QF.zone._text))
end
-- All quests: every quest is searched; the log's filters hide
if QF._setH ~= QF.height() then fail("the log's filter strip has room for its zone row: " .. tostring(QF._setH)) end
QF.scope:SetChecked(false) QF.scope._scripts.OnClick(QF.scope)
if QF.status._shown or QF.zone._shown then fail("no log filters for All quests") end
-- the strip shrinks to the results' top, so its count isn't covered by the first result
if QF._setH ~= QF.height() then fail("All quests: the filter strip ends where the results begin: " .. tostring(QF._setH)) end
setSearch("hogger")
if not strip(visibleRows(F.results)[1].left._text):find("Hogger") then fail("All quests finds quests not in the log") end
setSearch("")
if #visibleRows(F.results) ~= 0 or not strip(F.resultsEmpty._text):find("Type a quest name") then fail("All quests with no search: " .. strip(F.resultsEmpty._text)) end
-- an empty log
QF.scope:SetChecked(true) QF.scope._scripts.OnClick(QF.scope)
logEntries = {}
F.questWatch._scripts.OnEvent(F.questWatch, "QUEST_LOG_UPDATE")
if #visibleRows(F.results) ~= 0 or not strip(F.resultsEmpty._text):find("Your quest log is empty") then fail("empty quest log hint: " .. strip(F.resultsEmpty._text)) end
-- /woogle quest <name> searches every quest whatever the scope
UI.OpenQuests("hogger")
if QF.scope:GetChecked() or not strip(visibleRows(F.results)[1].left._text):find("Hogger") then fail("/woogle quest searches all quests") end
if WoogleDB.ui.questScope ~= "log" then fail("the scope you picked is saved; an automatic switch is not: " .. tostring(WoogleDB.ui.questScope)) end
C_QuestLog = nil

-- 34. Zones view: zones by level (yours on top), a zone's quests, mobs, NPCs, gathering and fishing
do
  local ZB = F.viewButtons[5]
  if ZB.view ~= "zones" then fail("fifth view button is Zones") end
  C_Map.GetBestMapForUnit = function() return 1429 end
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 176 end }
  ZB._scripts.OnClick(ZB)
  if not F.zoneFilters._shown or strip(F.search.Instructions._text) ~= "Zone or dungeon name" then fail("Zones sidebar") end
  -- opening the view shows the zone you are in, first in the list and marked
  if strip(F.header.name._text) ~= "Elwynn Forest" or not strip(F.header.info._text):find("you are here") then
    fail("Zones opens on your zone: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  local first = strip(visibleRows(F.results)[1].left._text)
  if not first:find("^> Elwynn Forest %[%d+%-%d+%]$") then fail("your zone leads the list: " .. first) end
  if not strip(F.zoneFilters.count._text):find("zones, lowest level first") then fail("zone count: " .. strip(F.zoneFilters.count._text)) end
  hover(visibleRows(F.results)[1])
  for _, k in ipairs({ "zquests", "zmobs", "znpcs", "zgather", "zfish", "zdrops" }) do if not tab(k) then fail("Elwynn tab " .. k) end end
  if tab("zbosses") then fail("no Bosses tab outside instances") end
  if strip(tab("zquests")._text) ~= "Quests" or strip(tab("zgather")._text) ~= "Gathering" then fail("zone tab labels") end
  -- Quests: Starts at, Side; completed ones can be hidden
  clickTab("zquests")
  if colLabel("name") ~= "Quest" or colLabel("zone") ~= "Starts at" then fail("zone quest columns") end
  local function rowsWith(pat) local n = 0 for _, l in ipairs(rowTexts()) do if l:find(pat) then n = n + 1 end end return n end
  F.nameFilter:SetText("hogger"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith('WANTED: "Hogger"') ~= 1 or not rowTexts()[1]:find("| Wanted Poster |") then fail("Hogger in Elwynn's quests, started at the Wanted Poster: " .. table.concat(rowTexts(), " / ")) end
  if not F.hideFriendly._shown or strip(F.hideFriendly.label._text) ~= "Hide completed" then fail("Hide completed checkbox") end
  F.hideFriendly:SetChecked(true); F.hideFriendly._scripts.OnClick(F.hideFriendly)
  if rowsWith("Hogger") ~= 0 then fail("completed quests hidden") end
  F.hideFriendly:SetChecked(false); F.hideFriendly._scripts.OnClick(F.hideFriendly)
  -- and so can the other faction's (Hogger is Alliance: hidden for a Horde player only)
  local HS = F.hideOtherSide
  if not HS._shown or strip(HS.label._text) ~= "Hide other faction" then fail("Hide other faction checkbox on zone quests") end
  HS:SetChecked(true); HS._scripts.OnClick(HS)
  if rowsWith("Hogger") ~= 1 or not WoogleDB.ui.hideOtherFaction then fail("own faction's quests stay") end
  local realFaction = UnitFactionGroup
  UnitFactionGroup = function() return "Horde" end
  F.nameFilter:SetText("hogge"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith("Hogger") ~= 0 then fail("other faction's quests hidden") end
  UnitFactionGroup = realFaction
  HS:SetChecked(false); HS._scripts.OnClick(HS)
  F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  -- Mobs: rank and distance; a click opens the NPC
  clickTab("zmobs")
  if colLabel("name") ~= "Mob" or colLabel("zone") ~= "Rank" or colLabel("dist") ~= "Dist" or #visibleRows(F.sources) < 5 then fail("zone mobs") end
  if strip(F.hideFriendly.label._text) ~= "Hide friendly" then fail("Hide friendly on mobs") end
  if F.hideOtherSide._shown then fail("Hide other faction is for zone quests only") end
  local mobRow = visibleRows(F.sources)[1]
  hover(mobRow)
  mobRow._scripts.OnClick(mobRow, "LeftButton")
  if not F.npcFilters._shown then fail("click a zone mob opens NPCs") end
  F.back._scripts.OnClick(F.back)
  if strip(F.header.name._text) ~= "Elwynn Forest" or not F.zoneFilters._shown then fail("back returns to the zone") end
  -- NPCs: roles
  clickTab("znpcs")
  F.nameFilter:SetText("khelden"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if not (rowTexts()[1] or ""):find("Khelden Bremen.*| Mage trainer |") then fail("Khelden Bremen, Mage trainer: " .. tostring(rowTexts()[1])) end
  F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  -- Gathering and Fishing
  clickTab("zgather")
  if rowsWith("^Copper Vein") ~= 1 then fail("Copper Vein in Elwynn's gathering") end
  clickTab("zfish")
  local fishRow = visibleRows(F.sources)[1]
  local fishName = strip(fishRow.left._text)
  click(fishRow)
  if strip(F.header.name._text) ~= fishName or F.zoneFilters._shown then fail("a catch opens the item: " .. strip(F.header.name._text)) end
  F.back._scripts.OnClick(F.back)
  if strip(F.header.name._text) ~= "Elwynn Forest" then fail("back to the zone from an item") end
  -- Subzones: a tab of the zone; one opens as a page of its own (right-click on its name: the zone)
  for _, r in ipairs(visibleRows(F.results)) do if strip(r.right._text) == "Elwynn Forest" then fail("no subzones listed without a search") end end
  if not strip(F.zoneFilters.count._text):find("search for subzones") then fail("the count says how to find subzones") end
  clickTab("zsubs")
  if strip(tab("zsubs")._text) ~= "Subzones" or colLabel("name") ~= "Subzone" or colLabel("zone") ~= "Quests" then fail("Subzones tab") end
  if rowsWith("^Goldshire") ~= 1 or rowsWith("^Northshire Valley") ~= 1 then fail("Elwynn's subzones: " .. table.concat(rowTexts(), " / ")) end
  local goldRow
  for _, r in ipairs(visibleRows(F.sources)) do if strip(r.left._text):find("^Goldshire") then goldRow = r end end
  hover(goldRow)
  GetSubZoneText = function() return "Goldshire" end
  click(goldRow)
  if strip(F.header.name._text) ~= "Goldshire" or not strip(F.header.info._text):find("Subzone of Elwynn Forest")
    or not strip(F.header.info._text):find("you are here") then
    fail("Goldshire's page: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  clickTab("znpcs")
  F.nameFilter:SetText("farley"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith("Innkeeper Farley") ~= 1 then fail("Goldshire's NPCs: " .. table.concat(rowTexts(), " / ")) end
  F.nameFilter:SetText("khelden"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith("Khelden Bremen") ~= 0 then fail("Khelden Bremen (Northshire) is not in Goldshire") end
  F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  F.header._scripts.OnClick(F.header, "RightButton")
  if strip(F.header.name._text) ~= "Elwynn Forest" then fail("right-click a subzone's name: its zone") end
  F.back._scripts.OnClick(F.back)
  if strip(F.header.name._text) ~= "Goldshire" then fail("back to the subzone") end
  -- searching finds subzones; a spot without an outline opens the page it lies in
  F.search:SetText("jasperlode"); F.search._scripts.OnTextChanged(F.search, true)
  local jr = visibleRows(F.results)[1]
  if not jr or not strip(jr.left._text):find("Jasperlode Mine") or strip(jr.right._text) ~= "Elwynn Forest" then fail("Jasperlode Mine in the results") end
  if strip(F.header.name._text) ~= "Elwynn Forest" then fail("Jasperlode Mine opens Elwynn Forest: " .. strip(F.header.name._text)) end
  F.search:SetText(""); F.search._scripts.OnTextChanged(F.search, true)
  pick(F.zoneFilters.kind, "Subzones")
  local subRows = visibleRows(F.results)
  if #subRows < 5 then fail("the Subzones filter lists subzones") end
  for _, r in ipairs(subRows) do if strip(r.right._text) == "" then fail("a subzone row names its zone: " .. strip(r.left._text)) end end
  pick(F.zoneFilters.kind, "All zones")
  GetSubZoneText = nil
  -- Dungeons & raids filter; an instance's quests and mobs
  pick(F.zoneFilters.kind, "Dungeons & raids")
  for _, r in ipairs(visibleRows(F.results)) do if strip(r.right._text) ~= "Instance" then fail("only instances: " .. strip(r.left._text)) end end
  F.search:SetText("deadmines"); F.search._scripts.OnTextChanged(F.search, true)
  if strip(F.header.name._text) ~= "The Deadmines" or not strip(F.header.info._text):find("Dungeon or raid in Westfall") then
    fail("The Deadmines: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  clickTab("zquests")
  if rowsWith("The Defias Brotherhood") < 1 then fail("Deadmines quests") end
  clickTab("zmobs")
  F.nameFilter:SetText("vancleef"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith("Edwin VanCleef") ~= 1 then fail("Edwin VanCleef in the Deadmines") end
  F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  -- Bosses: fight order (Rhahk'Zor first, VanCleef last), each with its notable drops; the header
  -- says the level to enter
  if not strip(F.header.info._text):find("enter at 10") then fail("Deadmines entry level: " .. strip(F.header.info._text)) end
  clickTab("zbosses")
  local bossRows = rowTexts()
  if colLabel("name") ~= "Boss" or #bossRows ~= 8 or not bossRows[1]:find("^Rhahk'Zor") or not bossRows[8]:find("^Edwin VanCleef")
    or not bossRows[8]:find("items") then fail("Deadmines bosses: " .. table.concat(bossRows, " / ")) end
  if not strip(F.sourceNote._text):find("bosses in fight order") then fail("bosses note: " .. strip(F.sourceNote._text)) end
  -- Drops: Cruel Barb from VanCleef; world drops left out
  clickTab("zdrops")
  F.nameFilter:SetText("cruel barb"); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if rowsWith("Cruel Barb") ~= 1 or not rowTexts()[1]:find("Edwin VanCleef") or colLabel("zone") ~= "Dropped by" then
    fail("Deadmines drops: " .. table.concat(rowTexts(), " / ")) end
  F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
  if #Woogle.DB.ZoneDrops(-1581) > 100 then fail("only this place's drops") end
  pick(F.zoneFilters.kind, "All zones")
  -- /woogle zone <name>, and /woogle zone for the one you are in
  SlashCmdList.WOOGLE("zone westfall")
  if strip(F.header.name._text) ~= "Westfall" then fail("/woogle zone westfall: " .. strip(F.header.name._text)) end
  SlashCmdList.WOOGLE("zone")
  if strip(F.header.name._text) ~= "Elwynn Forest" then fail("/woogle zone: your zone") end
  C_Map.GetBestMapForUnit, C_QuestLog = nil, nil
end

-- 33b. NPC services: the NPCs view's filter lists flight masters with no name typed, said in the header
do
  UI.OpenNpcs("")
  local NF = F.npcFilters
  for _ = 1, 80 do if strip(NF.kind._text) == "Flight masters" then break end NF.kind._scripts.OnClick(NF.kind) end
  local names = {}
  for _, r in ipairs(visibleRows(F.results)) do names[#names + 1] = strip(r.left._text) end
  local all = table.concat(names, "/")
  if strip(NF.kind._text) ~= "Flight masters" or #names < 10 or not all:find("Thor") and not all:find("Dungar") and #names < 10 then
    fail("Flight masters list: " .. all) end
  for _ = 1, 80 do if strip(NF.kind._text) == "All NPCs" then break end NF.kind._scripts.OnClick(NF.kind) end
  UI.OpenNpcs("innkeeper farley")
  if not strip(F.header.name._text):find("^Innkeeper Farley") or not strip(F.header.info._text):find("Innkeeper") then
    fail("services in the header: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text)) end
end

-- 34a. An NPC's Abilities tab: immunities, then the spells it casts; type in the header
do
  UI.OpenNpcs("edwin vancleef")
  if not strip(F.header.info._text):find("Humanoid") then fail("NPC type in the header: " .. strip(F.header.info._text)) end
  clickTab("nabil")
  local t = rowTexts()
  if #t < 1 or not t[1]:find("^Immune to: Fear, Mind Control, Horror") then fail("Abilities: " .. table.concat(t, " / ")) end
end

-- 34e. Ctrl-click an item: the dressing room, as in your bags (Shift still links it); something you
-- can't wear opens as a plain click would
do
  local dressed, linked
  local realMod, realDress, realLink = IsModifiedClick, DressUpItemLink, ChatEdit_InsertLink
  local held
  IsModifiedClick = function(what) return what == held end
  DressUpItemLink = function(link) dressed = link return link:find("item:2163") ~= nil end -- (Shadowblade: wearable)
  ChatEdit_InsertLink = function(link) linked = link end
  held = "DRESSUP"
  if not Woogle.UI.itemModifiedClick(Woogle.DB.GetItem(2163)) or not dressed then fail("Ctrl-click: the dressing room") end
  dressed = nil
  if Woogle.UI.itemModifiedClick(Woogle.DB.GetItem(2589)) then fail("Ctrl-click on Linen Cloth falls through") end
  dressed = nil
  held = "CHATLINK"
  if not Woogle.UI.itemModifiedClick(Woogle.DB.GetItem(2163)) or not linked or dressed then fail("Shift-click still links") end
  held = nil
  if Woogle.UI.itemModifiedClick(Woogle.DB.GetItem(2163)) then fail("a plain click isn't a modified one") end
  IsModifiedClick, DressUpItemLink, ChatEdit_InsertLink = realMod, realDress, realLink
end

-- 34d. What's new and Options: pages over the window (not views); the options page sets the real
-- options, a child greys out with its parent; the setup's steps set them too; the update popup
do
  local NB, OB = F.viewButtons[12], F.viewButtons[13]
  if NB.view ~= "news" or OB.view ~= "options" then fail("page buttons") end
  local viewBefore = Woogle.UI.CurrentView and Woogle.UI.CurrentView() or nil
  NB._scripts.OnClick(NB)
  local news = Woogle.UI.pageFrames.news
  if not news or not news._shown or Woogle.UI.page ~= "news" or (news.lines or 0) < 20 or not NB.active then fail("What's new page: " .. tostring(news and news.lines)) end
  OB._scripts.OnClick(OB)
  local opt = Woogle.UI.pageFrames.options
  if not opt._shown or news._shown or Woogle.UI.page ~= "options" then fail("Options page replaces What's new") end
  local OP = Woogle.OptionsPage
  local drops, tip = OP.Row(opt, "tipDrops"), OP.Row(opt, "tooltip")
  if not drops or not tip or #opt.rows < 40 then fail("Options page rows: " .. #opt.rows) end
  drops.control:SetChecked(false); drops.control._scripts.OnClick(drops.control)
  if Woogle.Options.Get("tipDrops") ~= false then fail("a check sets its option") end
  drops.control:SetChecked(true); drops.control._scripts.OnClick(drops.control)
  tip.control:SetChecked(false); tip.control._scripts.OnClick(tip.control)
  if Woogle.Options.Get("tooltip") ~= false or drops.control._enabled ~= false then fail("a child greys out with its parent") end
  tip.control:SetChecked(true); tip.control._scripts.OnClick(tip.control)
  if drops.control._enabled ~= true then fail("and comes back") end
  OP.Row(opt, "tooltipModifier").Pick("shift")
  if Woogle.Options.Get("tooltipModifier") ~= "shift" then fail("a dropdown sets its option") end
  OP.Row(opt, "tooltipModifier").Pick("none")
  OP.Row(opt, "tipDropLines").Set(5)
  if Woogle.Options.Get("tipDropLines") ~= 5 then fail("a slider sets its option: " .. tostring(Woogle.Options.Get("tipDropLines"))) end
  OP.Row(opt, "tipDropLines").Set(3)
  -- a view switch leaves the page
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
  if Woogle.UI.page or opt._shown then fail("a view switch hides the page") end
  -- the setup: steps, controls, finish
  local W = Woogle.Welcome
  W.Open()
  local wf = W.frame
  if not wf._shown or strip(wf.title._text) ~= "Welcome to Woogle" or wf.back._shown or #wf.rows ~= 0 then fail("setup step 1") end
  wf.nextB._scripts.OnClick(wf.nextB)
  if strip(wf.title._text) ~= "Tooltips" or #wf.rows < 5 or strip(wf.stepText._text) ~= "2 of 5" then fail("setup step 2: " .. #wf.rows) end
  local r = wf.rows[2] -- Dropped by
  r.control:SetChecked(false); r.control._scripts.OnClick(r.control)
  if Woogle.Options.Get("tipDrops") ~= false then fail("the setup sets options") end
  r.control:SetChecked(true); r.control._scripts.OnClick(r.control)
  for _ = 1, 5 do wf.nextB._scripts.OnClick(wf.nextB) end
  if wf._shown or not (WoogleDB.welcome and WoogleDB.welcome.done) then fail("Finish closes the setup and remembers it") end
  W.ShowNews({ Woogle.Changelog[1] }, "0.15.0")
  if not W.news._shown or not strip(W.news.text._text):find(Woogle.Changelog[1].highlights[1], 1, true) then fail("update popup") end
  W.news.all._scripts.OnClick(W.news.all)
  if W.news._shown or Woogle.UI.page ~= "news" then fail("All changes opens the What's new page") end
  Woogle.UI.HidePage()
end

-- 34c. The Events view: on now first (the game's calendar when it has the holiday), what each brings
do
  local realTime, realDate, realCal = time, date, C_Calendar
  local now = 1792000000 -- 14 Oct 2026
  time = function(t) return t and os.time(t) or now end
  date = os.date
  local today = os.date("*t", now)
  -- the calendar knows Hallow's End, on now (it isn't, by Classic's schedule)
  C_Calendar = {
    OpenCalendar = function() end,
    GetMonthInfo = function(off) return { month = today.month, year = today.year, numDays = 31 } end,
    GetNumDayEvents = function(off, day) return (off == 0 and day == today.day) and 1 or 0 end,
    GetDayEvent = function() return { title = "Hallow's End", calendarType = "HOLIDAY",
      startTime = { year = today.year, month = today.month, monthDay = today.day - 1, hour = 0, minute = 0 },
      endTime = { year = today.year, month = today.month, monthDay = today.day + 3, hour = 0, minute = 0 } } end,
  }
  UI.OpenEvents("")
  -- on now first; Hallow's End among them
  local first, seenOff
  for _, r in ipairs(visibleRows(F.results)) do
    local isOn = strip(r.right._text):find("on now") ~= nil
    if isOn and seenOff then fail("events: on now first") end
    if not isOn then seenOff = true end
    if strip(r.left._text) == "Hallow's End" then first = r end
  end
  if not first or not strip(first.right._text):find("on now") then fail("events: Hallow's End on now (calendar)") end
  first._scripts.OnClick(first)
  local info = strip(F.header.info._text)
  if strip(F.header.name._text) ~= "Hallow's End" or not info:find("on now") or info:find("Classic") then fail("event header: " .. info) end
  for _, k in ipairs({ "enpcs", "equests", "eobjs" }) do if not tab(k) then fail("event tab " .. k) end end
  clickTab("enpcs")
  if #rowTexts() < 5 or colLabel("name") ~= "NPC" then fail("Hallow's End NPCs: " .. table.concat(rowTexts(), " / ")) end
  -- no calendar: Classic's schedule, said so
  C_Calendar = nil
  Woogle.UI.OpenEvents("midsummer")
  local row = visibleRows(F.results)[1]
  row._scripts.OnClick(row)
  if not strip(F.header.info._text):find("Classic's schedule") then fail("Classic's schedule: " .. strip(F.header.info._text)) end
  SlashCmdList.WOOGLE("events")
  if strip(F.search:GetText() or "") ~= "" then fail("/woogle events") end
  -- an event the data has nothing for (Edge of Madness), opened from another view's tab: no tabs, no error
  Woogle.UI.OpenEvents("edge of madness")
  row = visibleRows(F.results)[1]
  row._scripts.OnClick(row)
  if not strip(F.header.name._text):find("Edge of Madness") or tab("enpcs") or not strip(F.sourceNote._text):find("only with this event") then
    fail("an event with nothing: " .. strip(F.header.name._text) .. " / " .. strip(F.sourceNote._text)) end
  time, date, C_Calendar = realTime, realDate, realCal
end

-- 34b. An item's Set tab: every piece (yours marked, where each comes from), then the bonuses, green
-- when you have enough pieces
do
  local realCount = C_Item and C_Item.GetItemCount
  C_Item = C_Item or {}
  C_Item.GetItemCount = function(id) return (id == 16702 or id == 16703) and 1 or 0 end
  UI.Open("16702")
  clickTab("iset")
  local t = rowTexts()
  if colLabel("name") ~= "Piece" or colLabel("level") ~= "Have" or #t < 9 then fail("Set tab: " .. table.concat(t, " / ")) end
  local mine, bonus2, bonus3 = 0, nil, nil
  for _, r in ipairs(visibleRows(F.sources)) do
    if strip(r.lvl._text) == "yes" then mine = mine + 1 end
    if r.left._text:find("%(2%)") then bonus2 = r.left._text end
    if r.left._text:find("%(3%)") then bonus3 = r.left._text end
  end
  if mine ~= 2 or not (bonus2 and bonus2:find("33ff99")) or not (bonus3 and bonus3:find("888888")) then
    fail("owned pieces and bonuses: " .. mine .. " " .. tostring(bonus2) .. " " .. tostring(bonus3)) end
  if not strip(F.sourceNote._text):find("Dreadmist Raiment: 8 pieces, 2 yours") then fail("set note: " .. strip(F.sourceNote._text)) end
  C_Item.GetItemCount = realCount
end

-- 35. Click to look up (UI/Lookup.lua): the chosen key with the left button opens an item or a quest
do
  local L = Woogle.Lookup
  local kind, id = L.Parse("|cff1eff00|Hitem:2589:0:0:0|h[Linen Cloth]|h|r")
  if kind ~= "item" or id ~= 2589 then fail("parse an item link") end
  kind, id = L.Parse("quest:176:10")
  if kind ~= "quest" or id ~= 176 then fail("parse a quest link string") end
  if L.Parse("player:Bob") or L.Parse(nil) then fail("other links are not looked up") end
  local keys = {}
  IsAltKeyDown = function() return keys.alt end
  IsControlKeyDown = function() return keys.ctrl end
  IsShiftKeyDown = function() return keys.shift end
  local clicked = "LeftButton"
  GetMouseButtonClicked = function() return clicked end
  local now = 100
  GetTime = function() return now end
  -- Alt by default; left button only (right-click uses, buys or loots); Alt alone
  keys.alt = true
  if not L.IsLookupClick("LeftButton") or L.IsLookupClick("RightButton") then fail("Alt with the left button only") end
  keys.shift = true
  if L.IsLookupClick("LeftButton") then fail("Alt+Shift is not a lookup") end
  keys.shift = nil
  -- an item link (bags, chat): the button comes from the client's current click
  if not L.OnLink("|cffffffff|Hitem:2589:0|h[Linen Cloth]|h|r") or not strip(F.header.name._text):find("Linen Cloth") then
    fail("Alt-click an item opens it: " .. strip(F.header.name._text))
  end
  -- the same link through SetItemRef in the same click opens once
  if L.OnLink("item:2589:0", "LeftButton") then fail("one click, one lookup") end
  now = now + 1
  clicked = "RightButton"
  if L.OnLink("|Hitem:2592|h[Wool Cloth]|h") then fail("Alt+right-click is not a lookup") end
  clicked = "LeftButton"
  -- a quest (quest log title, tracker block)
  if not L.OnQuestClick(176, "LeftButton") or not F.questGrid._shown or not strip(F.header.name._text):find("Hogger") then
    fail("Alt-click a quest opens it: " .. strip(F.header.name._text))
  end
  keys.alt = nil
  now = now + 1
  if L.OnQuestClick(176, "LeftButton") or L.OnLink("item:2589", "LeftButton") then fail("no lookup without the key") end
  -- the key is an option: Ctrl, or off
  Woogle.Options.Set("lookupModifier", "ctrl")
  keys.ctrl = true
  if not L.OnLink("item:2589", "LeftButton") then fail("Ctrl-click when Ctrl is chosen") end
  keys.ctrl, keys.alt = nil, true
  now = now + 1
  if L.OnLink("item:2592", "LeftButton") then fail("Alt-click does nothing when Ctrl is chosen") end
  Woogle.Options.Set("lookupModifier", "none")
  if L.IsLookupClick("LeftButton") then fail("lookup turned off") end
  Woogle.Options.Set("lookupModifier", "alt")
  if WoogleDB.options.lookupModifier ~= nil then fail("the default is not stored") end
  IsAltKeyDown, IsControlKeyDown, IsShiftKeyDown, GetMouseButtonClicked = nil, nil, nil, nil
  GetTime = function() return 0 end
end

-- 36. "Only next in chain": A Threat Within (783) -> Kobold Camp Cleanup (7) -> Investigate Echo
-- Ridge (15) -> Skirmish at Echo Ridge (21) in Elwynn, with 783 completed
do
  local done = { [783] = true }
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return done[id] == true end }
  local DB = Woogle.DB
  local isDone = function(id) return done[id] == true end
  if not DB.QuestUnlocked(7, isDone) or DB.QuestUnlocked(15, isDone) or not DB.QuestUnlocked(176, isDone) then
    fail("QuestUnlocked: 7 open after 783, 15 not yet, Hogger has no prerequisite")
  end
  -- a row with this name in the list (the name filter narrows it so the row is on screen)
  local function has(name)
    F.nameFilter:SetText(name:lower()); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
    local found = false
    for _, l in ipairs(rowTexts()) do if l:find(name, 1, true) then found = true end end
    F.nameFilter:SetText(""); F.nameFilter._scripts.OnTextChanged(F.nameFilter)
    return found
  end
  -- the Zones view's Quests tab
  SlashCmdList.WOOGLE("zone elwynn forest")
  clickTab("zquests")
  local NX = F.nextOnly
  if not NX._shown or strip(NX.label._text) ~= "Only next in chain" then fail("Only next in chain on zone quests") end
  for _, name in ipairs({ "A Threat Within", "Kobold Camp Cleanup", "Investigate Echo Ridge", "Skirmish at Echo Ridge" }) do
    if not has(name) then fail("listed without the filter: " .. name) end
  end
  NX:SetChecked(true); NX._scripts.OnClick(NX)
  if not WoogleDB.ui.nextOnly then fail("the choice is saved") end
  if not has("Kobold Camp Cleanup") or has("Investigate Echo Ridge") or has("Skirmish at Echo Ridge") or has("A Threat Within") then
    fail("only the next step: Kobold Camp Cleanup, not its later steps or the completed one")
  end
  if not has("Hogger") then fail("a quest without prerequisites stays") end
  done[7] = true
  clickTab("zmobs") clickTab("zquests")
  if has("Kobold Camp Cleanup") or not has("Investigate Echo Ridge") or has("Skirmish at Echo Ridge") then fail("completing a step moves to the next") end
  clickTab("zmobs")
  if F.nextOnly._shown then fail("not on the mobs tab") end
  -- an NPC's Quests tab: Marshal McBride starts A Threat Within and Kobold Camp Cleanup
  UI.OpenNpcs("marshal mcbride")
  clickTab("quests")
  if not F.nextOnly._shown or not F.nextOnly:GetChecked() then fail("Only next in chain on an NPC's quests, checked") end
  if has("A Threat Within") then fail("NPC quests: the completed one is hidden") end
  -- the Quests view's All quests list: the same setting; an exact name or id always shows
  UI.OpenQuests("echo ridge")
  local QF = F.questFilters
  if not QF.next._shown or not QF.next:GetChecked() then fail("Only next in chain in the All quests sidebar, checked") end
  local names = {}
  for _, r in ipairs(visibleRows(F.results)) do names[#names + 1] = strip(r.left._text) end
  local joined = table.concat(names, " / ")
  if not joined:find("Investigate Echo Ridge") or joined:find("Skirmish at Echo Ridge") then fail("All quests, next only: " .. joined) end
  UI.OpenQuests("21")
  if not strip(F.header.name._text):find("Skirmish at Echo Ridge") then fail("an exact id opens a locked quest") end
  UI.OpenQuests("echo ridge")
  QF.next:SetChecked(false); QF.next._scripts.OnClick(QF.next)
  joined = ""
  for _, r in ipairs(visibleRows(F.results)) do joined = joined .. strip(r.left._text) .. " / " end
  if not joined:find("Skirmish at Echo Ridge") or WoogleDB.ui.nextOnly then fail("unchecked: every match again") end
  C_QuestLog = nil
end

-- 37. Lists (Core/Lists.lua, the Lists view): new list, "+ List" by a name, right-click menus on
-- rows and results, goals, quest status, rename, delete; and the fallbacks without menus
do
  local Lists = Woogle.Lists
  WoogleDB.lists = nil
  -- the game's Menu API, mocked: the last menu opened is kept to pick from ("Add to list/Mats")
  local menu
  local function newDesc()
    local d = { items = {} }
    function d:CreateButton(text, fn) local x = newDesc() x.text, x.fn = text, fn self.items[#self.items + 1] = x return x end
    function d:CreateCheckbox(text, isSel, setSel) local x = newDesc() x.text, x.isSel, x.fn = text, isSel, setSel self.items[#self.items + 1] = x return x end
    function d:CreateTitle(text) self.items[#self.items + 1] = { text = text, items = {} } end
    function d:CreateDivider() end
    return d
  end
  MenuUtil = { CreateContextMenu = function(owner, gen) menu = newDesc() gen(owner, menu) end }
  local function find(node, part)
    for _, x in ipairs(node.items) do if x.text and strip(x.text):find(part, 1, true) == 1 then return x end end
  end
  local function pick(path)
    local node = menu
    for part in path:gmatch("[^/]+") do
      local nx = find(node, part)
      if not nx then fail("no menu entry " .. part .. " (" .. path .. ")") end
      node = nx
    end
    node.fn()
    return node
  end
  -- popups (StaticPopup), mocked: answer() types into the edit box and accepts
  StaticPopupDialogs = {}
  local popup
  StaticPopup_Show = function(which, arg, _, data)
    local dlg = { data = data, editBox = CreateFrame("EditBox") }
    local d = StaticPopupDialogs[which]
    if d.OnShow then d.OnShow(dlg, data) end
    popup = { d = d, dlg = dlg, which = which, arg = arg }
    return dlg
  end
  local function answer(text)
    if not popup then fail("no popup open") end
    local p = popup
    popup = nil
    p.dlg.editBox:SetText(text)
    p.d.OnAccept(p.dlg, p.dlg.data)
  end
  GetItemCount = function(id) return id == 2589 and 14 or 0 end
  local done = {}
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return done[id] == true end, IsOnQuest = function(id) return id == 176 end }

  -- an empty Lists view, then a first list
  UI.OpenLists()
  local vb
  for _, b in ipairs(F.viewButtons) do if b.view == "lists" then vb = b end end
  if not vb or not F.listFilters._shown or F.header._shown then fail("the Lists view: button, sidebar strip, no list yet") end
  if not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("No lists yet") then fail("no lists yet: " .. strip(F.resultsEmpty._text)) end
  F.listFilters.new._scripts.OnClick(F.listFilters.new)
  if not popup or popup.which ~= "WOOGLE_LIST_NEW" then fail("New list asks for a name") end
  answer("Westfall run")
  if strip(F.header.name._text) ~= "Westfall run" or not strip(F.sourceNote._text):find("This list is empty") then fail("the new list is shown, empty") end

  -- the header's "+ List" on an item: a menu of your lists
  UI.Open("linen cloth")
  local LB = F.listButton
  if not LB._shown or strip(LB._text) ~= "+ List" then fail("+ List by the item's name") end
  LB._scripts.OnClick(LB)
  if not find(menu, "Westfall run") or not find(menu, "New list") then fail("the menu lists your lists and New list") end
  pick("Westfall run")
  if strip(LB._text) ~= "On list" or not Lists.Find(Lists.All()[1], "item", 2589) then fail("added from the header: " .. strip(LB._text)) end
  -- right-click a Dropped by row (an NPC): Show on map, Add to list (a click opens it in NPCs)
  clickTab("drops")
  local row = visibleRows(F.sources)[1]
  local npcId = row.entry.id
  local pinned
  Woogle.Map = { ShowNpc = function(id) pinned = id return true end } -- MapPins skips itself here
  row._scripts.OnClick(row, "RightButton")
  if not find(menu, "Show on map") or find(menu, "Open in NPCs") then fail("an NPC row's menu: Show on map, not Open in NPCs") end
  pick("Show on map")
  if pinned ~= npcId or strip(F.header.name._text) ~= "Linen Cloth" then fail("Show on map pins it and stays on the item") end
  row._scripts.OnClick(row, "RightButton")
  pick("Add to list/Westfall run")
  if not Lists.Find(Lists.All()[1], "npc", npcId) then fail("NPC added from a row") end
  -- quests: a sidebar result's menu, and "New list..." from the header
  UI.OpenQuests("783")
  local qrow
  for _, r in ipairs(visibleRows(F.results)) do if r.questId == 783 then qrow = r end end
  qrow._scripts.OnClick(qrow, "RightButton")
  pick("Add to list/Westfall run")
  UI.OpenQuests("7")
  F.listButton._scripts.OnClick(F.listButton)
  pick("Westfall run")
  UI.OpenQuests("176")
  F.listButton._scripts.OnClick(F.listButton)
  pick("New list")
  answer("Elwynn")
  local elwynn = Lists.All()[2]
  if not elwynn or elwynn.name ~= "Elwynn" or not Lists.Find(elwynn, "quest", 176) then fail("New list... from the menu makes the list with the quest on it") end
  F.listButton._scripts.OnClick(F.listButton)
  pick("Westfall run")

  -- the list: Items (Have, best source), Quests (status), NPCs
  UI.OpenLists()
  if strip(F.header.name._text) ~= "Westfall run" or not strip(F.header.info._text):find("1 item, 3 quests, 1 NPC") then
    fail("Westfall run: " .. strip(F.header.info._text))
  end
  if F.listButton._shown then fail("no + List on a list itself") end
  local names = {}
  for _, r in ipairs(visibleRows(F.results)) do names[#names + 1] = strip(r.left._text):gsub("|T.-|t ", "") .. "=" .. strip(r.right._text) end
  if table.concat(names, ",") ~= "Westfall run=5,Elwynn=1" or not visibleRows(F.results)[1].left._text:find("RaidTargetingIcon") then
    fail("sidebar: your lists with their counts, the active one starred: " .. table.concat(names, ","))
  end
  clickTab("litems")
  local t = rowTexts()
  if #t ~= 1 or not t[1]:find("^Linen Cloth | 14 | ") or colLabel("level") ~= "Have" then fail("item row: " .. tostring(t[1])) end
  row = visibleRows(F.sources)[1]
  hover(row)
  row._scripts.OnClick(row, "RightButton")
  pick("Set a goal")
  answer("20")
  if not rowTexts()[1]:find("^Linen Cloth | 14/20 | ") then fail("goal: " .. rowTexts()[1]) end
  row = visibleRows(F.sources)[1]
  row._scripts.OnClick(row, "RightButton")
  pick("Change goal")
  if popup.dlg.editBox:GetText() ~= "20" then fail("the goal popup starts with the goal") end
  answer("10")
  if not rowTexts()[1]:find("^Linen Cloth | 14/10 | ") then fail("goal met: " .. rowTexts()[1]) end
  clickTab("lquests")
  t = rowTexts()
  local status = {}
  for _, l in ipairs(t) do status[#status + 1] = l:match("| ([^|]+)$") end
  if table.concat(status, ",") ~= "In log,Available,Locked" or colLabel("chance") ~= "Status" then
    fail("quest status, in log first: " .. table.concat(t, " / "))
  end
  if not F.nextOnly._shown then fail("Only next in chain on a list's quests") end
  done[783] = true
  clickTab("litems") clickTab("lquests")
  status = {}
  for _, l in ipairs(rowTexts()) do status[#status + 1] = l:match("| ([^|]+)$") end
  if table.concat(status, ",") ~= "In log,Available,Done" then fail("status follows your progress: " .. table.concat(status, ",")) end
  clickTab("lnpcs")
  row = visibleRows(F.sources)[1]
  if not row or row.entry.id ~= npcId then fail("the NPC row") end
  hover(row)
  row._scripts.OnClick(row, "LeftButton")
  if not F.npcFilters._shown then fail("click a list's NPC opens it in NPCs") end
  F.back._scripts.OnClick(F.back)
  if strip(F.header.name._text) ~= "Westfall run" then fail("back returns to the list: " .. strip(F.header.name._text)) end
  row = visibleRows(F.sources)[1]
  row._scripts.OnClick(row, "RightButton")
  if not find(menu, "Show on map") then fail("a list's NPC: Show on map in its menu") end
  Woogle.Map = nil
  pick("Remove from Westfall run")
  if tab("lnpcs") or Lists.Find(Lists.All()[1], "npc", npcId) then fail("removing the only NPC hides the NPCs tab") end

  -- rename, move and delete from a list's menu
  local first = visibleRows(F.results)[1]
  first._scripts.OnClick(first, "RightButton")
  if find(menu, "Move up") or not find(menu, "Move down") or find(menu, "Make active") then fail("the first, active list's menu") end
  pick("Rename")
  if popup.dlg.editBox:GetText() ~= "Westfall run" then fail("rename starts with the name") end
  answer("Westfall")
  if strip(F.header.name._text) ~= "Westfall" or strip(visibleRows(F.results)[1].left._text):gsub("|T.-|t ", "") ~= "Westfall" then fail("renamed in the header and sidebar") end
  local second = visibleRows(F.results)[2]
  second._scripts.OnClick(second)
  if strip(F.header.name._text) ~= "Elwynn" then fail("click a list to show it") end
  F.back._scripts.OnClick(F.back)
  if strip(F.header.name._text) ~= "Westfall" then fail("back returns to the list before") end
  second._scripts.OnClick(second)
  F.listFilters.delete._scripts.OnClick(F.listFilters.delete)
  if popup.which ~= "WOOGLE_LIST_DELETE" or popup.arg ~= "Elwynn" then fail("Delete asks first, naming the list") end
  answer("")
  if #Lists.All() ~= 1 or strip(F.header.name._text) ~= "Westfall" then fail("deleted; the view shows the list left") end
  if not WoogleDB.lists or #WoogleDB.lists.lists ~= 1 then fail("lists are saved in WoogleDB.lists") end

  -- the tracker (UI/Tracker.lua): Track while playing in a list's menu
  local T = Woogle.Tracker
  local wl = Lists.All()[1]
  first = visibleRows(F.results)[1]
  first._scripts.OnClick(first, "RightButton")
  if not find(menu, "Track while playing") or not find(menu, "Show on map") or not find(menu, "Share") then fail("a list's menu: track, map, share") end
  pick("Track while playing")
  T.Refresh()
  local TF = T.frame
  if not wl.tracked or not TF or not TF._shown then fail("tracking a list shows the tracker") end
  if not strip(F.header.info._text):find("in the tracker") then fail("the list's header says it is tracked") end
  local function trackerRows() local out = {} for _, r in ipairs(TF.rows) do if r._shown then out[#out + 1] = r end end return out end
  local trows = trackerRows()
  if not strip(trows[1].left._text):find("Westfall") then fail("the list's name heads the tracker: " .. strip(trows[1].left._text)) end
  local linen, quest
  for _, r in ipairs(trows) do
    local t = strip(r.left._text)
    if t:find("Linen Cloth") then linen = r end
    if r.line and r.line.kind == "quest" and r.line.id == 176 then quest = r end
  end
  if not linen or strip(linen.right._text) ~= "14/10" or not linen.right._text:find("33ff99") then fail("the tracker: Linen Cloth with how many you have, of the goal (met: green): " .. (linen and strip(linen.right._text) or "none")) end
  if not quest or strip(quest.right._text) ~= "In log" then fail("the tracker: a quest with its status") end
  hover(linen) hover(trows[1])
  -- right-click an entry: its place on the map; right-click the list's name: Show on map for all
  local pinned
  Woogle.Map = { ShowMany = function(t) pinned = t return true end }
  linen._scripts.OnClick(linen, "RightButton")
  if not pinned or #pinned ~= 1 or pinned[1].kind ~= "npc" then fail("right-click an item in the tracker pins its best mob") end
  trows[1]._scripts.OnClick(trows[1], "RightButton")
  pick("Show on map")
  if not pinned or #pinned < 2 then fail("Show on map pins the list's places: " .. (pinned and #pinned or 0)) end
  -- click the name: fold; click an entry: open it in Woogle
  trows[1]._scripts.OnClick(trows[1], "LeftButton")
  T.Refresh()
  if #trackerRows() ~= 1 or not strip(TF.rows[1].left._text):find("^%+ Westfall") then fail("a folded list shows its name only") end
  TF.rows[1]._scripts.OnClick(TF.rows[1], "LeftButton")
  T.Refresh()
  for _, r in ipairs(trackerRows()) do if strip(r.left._text):find("Linen Cloth") then linen = r end end
  linen._scripts.OnClick(linen, "LeftButton")
  if strip(F.header.name._text) ~= "Linen Cloth" then fail("click an entry: it opens in Woogle") end
  -- the x hides the tracker; /woogle tracker shows it again
  TF.close._scripts.OnClick(TF.close)
  if TF._shown or Woogle.Options.Get("trackerShown") ~= false then fail("the tracker's x hides it") end
  SlashCmdList.WOOGLE("tracker")
  if not TF._shown then fail("/woogle tracker shows it again") end
  -- share and import: the list as text, and back into a new list
  UI.OpenLists()
  first = visibleRows(F.results)[1]
  first._scripts.OnClick(first, "RightButton")
  pick("Share")
  local code = popup and popup.dlg.editBox:GetText() or ""
  if popup.which ~= "WOOGLE_LIST_SHARE" or not code:find("^WOOGLE:1:i2589") or not code:find(":Westfall$") then fail("Share shows the list as text: " .. code) end
  answer(code)
  F.listFilters.import._scripts.OnClick(F.listFilters.import)
  if not popup or popup.which ~= "WOOGLE_LIST_IMPORT" then fail("Import asks for the text") end
  answer(code)
  local copy = Lists.All()[2]
  if not copy or copy.name ~= "Westfall 2" or #copy.entries ~= #wl.entries or strip(F.header.name._text) ~= "Westfall 2" then
    fail("Import makes the list again: " .. (copy and (copy.name .. " " .. #copy.entries) or "none"))
  end
  Lists.Delete(copy.id)
  Lists.SetTracked(wl.id, false)
  T.Refresh()
  if TF._shown then fail("no tracked list: no tracker") end
  Woogle.Map = nil
  UI.OpenLists()

  -- without the Menu API: right-click works as before, + List uses the active list
  MenuUtil = nil
  UI.Open("wool cloth")
  F.listButton._scripts.OnClick(F.listButton)
  if not Lists.Find(Lists.Active(), "item", 2592) or strip(F.listButton._text) ~= "On list" then fail("+ List without menus: the active list") end
  MenuUtil, StaticPopup_Show, StaticPopupDialogs, GetItemCount, C_QuestLog = nil, nil, nil, nil, nil
end

-- 38. Quest graph (UI/QuestGraph.lua): the Graph button swaps a quest's details for every quest
-- linked to it; click selects, double-click goes back to the details, filters, zoom, back
do
  local QG = Woogle.QuestGraph
  UI.OpenQuests("90647")
  local GB = F.graphButton
  if not GB or not GB._shown or strip(GB._text) ~= "Graph" then fail("Graph button by a quest's name") end
  GB._scripts.OnEnter(GB)
  GB._scripts.OnClick(GB)
  if not F.questGraph._shown or F.questGrid._shown or F.questText._shown or strip(GB._text) ~= "Details" then fail("Graph mode: the graph instead of the details") end
  if WoogleDB.ui.questMode ~= "graph" then fail("Graph mode is remembered") end
  local cur, used, pool = QG.State()
  if used.nodes ~= 24 or not cur.graph or cur.selected ~= 90647 then fail("Hyjal graph: " .. used.nodes .. " quests drawn") end
  if used.segs < 24 or used.heads < 20 then fail("links drawn: " .. used.segs .. " segments, " .. used.heads .. " arrows") end
  if not strip(F.questGraph.info._text):find("^24 quests") then fail("graph info: " .. strip(F.questGraph.info._text)) end
  -- click another quest: it is selected (header), the graph stays as drawn
  local function node(qid) for i = 1, used.nodes do if pool.nodes[i].qid == qid then return pool.nodes[i] end end end
  local target = node(92169)
  local drawn = cur.graph
  target._scripts.OnClick(target, "LeftButton")
  if not strip(F.header.name._text):find("^Paying Back the Pact") or cur.selected ~= 92169 or cur.graph ~= drawn then
    fail("click a quest in the graph selects it: " .. strip(F.header.name._text))
  end
  if not F.questGraph._shown then fail("still in Graph mode") end
  -- hover: links light up; the tooltip only while Shift is held (the default), or always
  local cb, tips = QG.callbacks, 0
  local realTip = cb.tooltip
  cb.tooltip = function(...) tips = tips + 1 return realTip(...) end
  local TC = F.questGraph.tipOnKey
  if not TC._checked or strip(TC.label._text) ~= "Tooltip with Shift" then fail("Tooltip with Shift, ticked by default: " .. strip(TC.label._text)) end
  target._scripts.OnEnter(target)
  if tips ~= 0 then fail("no tooltip on hover without Shift") end
  IsShiftKeyDown = function() return true end
  F.questGraph._scripts.OnEvent(F.questGraph, "MODIFIER_STATE_CHANGED")
  if tips ~= 1 then fail("pressing Shift over a quest shows its tooltip") end
  IsShiftKeyDown = nil
  F.questGraph._scripts.OnEvent(F.questGraph, "MODIFIER_STATE_CHANGED")
  target._scripts.OnLeave(target)
  TC._checked = false
  TC._scripts.OnClick(TC)
  target._scripts.OnEnter(target)
  if tips ~= 2 or WoogleDB.ui.graph.tipOnKey ~= false then fail("unticked: the tooltip on hover") end
  target._scripts.OnLeave(target)
  TC._checked = true
  TC._scripts.OnClick(TC)
  Woogle.Options.Set("graphTooltipKey", "ctrl")
  if strip(TC.label._text) ~= "Tooltip with Ctrl" then fail("the checkbox names the key from the options") end
  Woogle.Options.Set("graphTooltipKey", "shift")
  cb.tooltip = realTip
  -- Hide completed (off by default): the first six steps done; completing another lays out again
  local doneQ = { [96321] = true, [96131] = true, [92612] = true, [96209] = true, [95006] = true, [93773] = true }
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return doneQ[id] == true end }
  local HD = F.questGraph.hideDone
  if HD._checked or strip(HD.label._text) ~= "Hide completed" then fail("Hide completed, off by default") end
  HD._checked = true
  HD._scripts.OnClick(HD)
  if #cur.graph.nodes ~= 18 or cur.graph.hidden ~= 6 or not strip(F.questGraph.info._text):find("^18 quests.*%+6 completed") then
    fail("Hide completed: " .. #cur.graph.nodes .. " shown, " .. strip(F.questGraph.info._text))
  end
  if cur.selected ~= 92169 or not node(92169) then fail("the selected quest stays") end
  QG.RefreshStatus()
  if #cur.graph.nodes ~= 18 then fail("nothing new completed: no new layout") end
  doneQ[92171] = true
  QG.RefreshStatus()
  if #cur.graph.nodes ~= 17 or WoogleDB.ui.graph.hideDone ~= true then fail("a quest completed while shown is hidden: " .. #cur.graph.nodes) end
  HD._checked = false
  HD._scripts.OnClick(HD)
  if #cur.graph.nodes ~= 24 then fail("Hide completed off: all 24 again") end
  C_QuestLog = nil
  -- zoom, fit, center, back
  F.questGraph.view._scripts.OnMouseWheel(F.questGraph.view, 1)
  if math.abs(cur.zoom - 1.15) > 0.01 then fail("the wheel zooms in: " .. cur.zoom) end
  F.questGraph.view._scripts.OnMouseDown(F.questGraph.view, "LeftButton")
  F.questGraph.view._scripts.OnMouseUp(F.questGraph.view)
  QG.Fit()
  QG.CenterOn(90647)
  F.back._scripts.OnClick(F.back)
  if not strip(F.header.name._text):find("^The Staff of the Mountain") or cur.selected ~= 90647 then fail("back returns to the first quest") end
  -- filters: Both factions adds the other faction's quests to Northshire's group
  UI.OpenQuests("7")
  if cur.selected ~= 7 then fail("Kobold Camp Cleanup in the graph") end
  local alliance = #cur.graph.nodes
  F.questGraph.bothSides._checked = true
  F.questGraph.bothSides._scripts.OnClick(F.questGraph.bothSides)
  if #cur.graph.nodes <= alliance then fail("Both factions adds the other faction's quests: " .. alliance .. " -> " .. #cur.graph.nodes) end
  F.questGraph.bothSides._checked = false
  F.questGraph.bothSides._scripts.OnClick(F.questGraph.bothSides)
  if #cur.graph.nodes ~= alliance or WoogleDB.ui.graph.bothSides ~= false then fail("Both factions off again, and remembered") end
  -- right-click: Add to list (menus); double-click: back to that quest's details
  target = node(783)
  target._scripts.OnClick(target, "RightButton")
  target._scripts.OnDoubleClick(target)
  if F.questGraph._shown or not F.questGrid._shown or strip(GB._text) ~= "Graph" or strip(F.header.name._text) ~= "A Threat Within" then
    fail("double-click opens the quest's details: " .. strip(F.header.name._text))
  end
  -- other views have no graph
  UI.Open("linen cloth")
  if F.graphButton._shown or F.questGraph._shown then fail("no graph outside the Quests view") end
end

-- 39. The All page (UI/SearchPage.lua): one search across everything; results open in their own
-- view and Back returns; Show all, I'm Feeling Lucky, links, /woogle <text> and /woogle item
do
  local P = F.searchPage
  local AB
  for _, b in ipairs(F.viewButtons) do if b.view == "all" then AB = b end end
  if not P or not AB or AB.view ~= "all" then fail("an All button and its page") end
  local function pageRows()
    local out = {}
    for _, b in ipairs(P.rows) do if b._shown and b.row then out[#out + 1] = b end end
    return out
  end
  local function find(pred) for _, b in ipairs(pageRows()) do if pred(b.row) then return b end end end
  -- the All button: the page over the window, nothing searched yet
  UI.Open("linen cloth")
  AB._scripts.OnClick(AB)
  if not P._shown then fail("the All button shows the page") end
  local first = pageRows()[1]
  if not first or not first.row.info then fail("hints before a search") end
  -- /woogle hogger: the page searches; Hogger (NPC) first, then WANTED: "Hogger"
  SlashCmdList.WOOGLE("hogger")
  if not P._shown or P.box:GetText() ~= "hogger" then fail("/woogle <text> opens the page searching it") end
  local rows = pageRows()
  if not rows[1].row.header or not (rows[2].row.entry and rows[2].row.entry.id == 448) then fail("Top results: Hogger first") end
  if not strip(rows[2].left._text):find("^Hogger") or not strip(rows[2].tag._text):find("NPC") or strip(rows[2].context._text) == "" then
    fail("a result row: name, kind and a context line: " .. strip(rows[2].left._text) .. " / " .. strip(rows[2].context._text))
  end
  hover(rows[2])
  -- a result opens in its own view; Back returns to the results
  rows[2]._scripts.OnClick(rows[2], "LeftButton")
  if P._shown or not F.npcFilters._shown or strip(F.header.name._text) ~= "Hogger" then fail("an NPC result opens in NPCs: " .. strip(F.header.name._text)) end
  F.back._scripts.OnClick(F.back)
  if not P._shown or P.box:GetText() ~= "hogger" then fail("Back returns to the All results") end
  local questRow = find(function(r) return r.entry and r.entry.kind == "quest" end)
  questRow._scripts.OnClick(questRow, "LeftButton")
  if P._shown or not strip(F.header.name._text):find("Hogger") or not F.questGraph then fail("a quest result opens in Quests") end
  F.back._scripts.OnClick(F.back)
  -- Show all: that kind's view searching the same text
  P.box:SetText("westfall")
  P.box._scripts.OnEnterPressed(P.box)
  local zoneRow = find(function(r) return r.entry and r.entry.kind == "zone" end)
  if not zoneRow then fail("Westfall: the zone among the results") end
  local more = find(function(r) return r.showAll == "item" end)
  if not more or not strip(more.left._text):find("^Show all %d+ in Items") then fail("Show all ... in Items") end
  more._scripts.OnClick(more, "LeftButton")
  if P._shown or F.search:GetText() ~= "westfall" or #visibleRows(F.results) < 3 then fail("Show all: the Items view searching westfall") end
  F.back._scripts.OnClick(F.back)
  if not P._shown or P.box:GetText() ~= "westfall" then fail("Back from Show all") end
  zoneRow = find(function(r) return r.entry and r.entry.kind == "zone" end)
  zoneRow._scripts.OnClick(zoneRow, "LeftButton")
  if not F.zoneFilters._shown or strip(F.header.name._text) ~= "Westfall" then fail("a zone result opens in Zones: " .. strip(F.header.name._text)) end
  -- I'm Feeling Lucky, from the page and from /woogle lucky
  UI.OpenAll("linen cloth")
  P.lucky._scripts.OnClick(P.lucky)
  if P._shown or strip(F.header.name._text) ~= "Linen Cloth" then fail("I'm Feeling Lucky opens the top result") end
  F.back._scripts.OnClick(F.back)
  if not P._shown then fail("Back from a lucky result") end
  SlashCmdList.WOOGLE("lucky hogger")
  if P._shown or strip(F.header.name._text) ~= "Hogger" then fail("/woogle lucky <text>") end
  -- the first search after the indexes were released: "Searching..." while they are built a slice
  -- per frame; Feeling Lucky opens its result once they are, unless the page was left meanwhile
  do
    local realAfter, queue, clock = C_Timer.After, {}, 0
    C_Timer.After = function(_, fn) queue[#queue + 1] = fn end
    GetTimePreciseSec = function() clock = clock + 0.001 return clock end
    local function finish() while #queue > 0 do table.remove(queue, 1)() end end
    UI.ReleaseIndexes()
    SlashCmdList.WOOGLE("linen cloth")
    if not P._shown or not find(function(r) return r.info == "Searching..." end) then fail("first search: Searching...") end
    if find(function(r) return r.entry end) then fail("no results yet") end
    finish()
    if not find(function(r) return r.entry and r.entry.id == 2589 end) then fail("the results once the indexes are built") end
    UI.ReleaseIndexes()
    SlashCmdList.WOOGLE("lucky hogger")
    if not P._shown then fail("lucky: waits on the page") end
    finish()
    if P._shown or strip(F.header.name._text) ~= "Hogger" then fail("lucky: opens when ready") end
    UI.ReleaseIndexes()
    SlashCmdList.WOOGLE("lucky linen cloth")
    SlashCmdList.WOOGLE("item wool cloth")
    local name = strip(F.header.name._text)
    finish()
    if P._shown or strip(F.header.name._text) ~= name then fail("lucky: dropped when the page was left") end
    C_Timer.After, GetTimePreciseSec = realAfter, nil
    SlashCmdList.WOOGLE("lucky hogger") -- (as before this block)
  end
  -- an item link opens the item; /woogle item searches Items; a view button leaves the page
  SlashCmdList.WOOGLE("|cffffffff|Hitem:2592::::::::1:::::|h[Wool Cloth]|h|r")
  if P._shown or strip(F.header.name._text) ~= "Wool Cloth" then fail("a link opens the item directly") end
  SlashCmdList.WOOGLE("item linen")
  if P._shown or F.search:GetText() ~= "linen" then fail("/woogle item <text>: the Items view") end
  AB._scripts.OnClick(AB)
  if not P._shown or P.box:GetText() ~= "hogger" then fail("the All button keeps the last search: " .. P.box:GetText()) end
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
  if P._shown then fail("a view button hides the page") end
  -- Open on: All
  Woogle.Options.Set("openView", "all")
  UI.Toggle() UI.Toggle()
  if not P._shown then fail("Open on All") end
  Woogle.Options.Set("openView", "last")
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
  -- closing the game's options (which closes Woogle too) leaves the Woogle window open
  local savedPanel = SettingsPanel
  SettingsPanel = CreateFrame("Frame")
  UI.optionsHooked = nil
  UI.KeepOpenWithOptions()
  F:Show() SettingsPanel:Show()
  F:Hide() F._scripts.OnHide(F)
  SettingsPanel:Hide() SettingsPanel._scripts.OnHide(SettingsPanel)
  if not F._shown then fail("closing the options keeps the Woogle window open") end
  -- closing just the Woogle window still closes it
  SettingsPanel:Show()
  F:Hide() F._scripts.OnHide(F)
  if F._shown then fail("closing Woogle alone closes it") end
  F:Show()
  SettingsPanel = savedPanel
end

-- 40. Objects and Spells views: browse chests, herbs and veins by kind, what one holds and where;
-- a spell's trainers, recipe and ranks; clicks from other views open them; the All page has both
do
  local OB, SB
  for _, b in ipairs(F.viewButtons) do if b.view == "objects" then OB = b elseif b.view == "spells" then SB = b end end
  if not OB or OB.view ~= "objects" or not SB or SB.view ~= "spells" then fail("Objects and Spells view buttons") end
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function results() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = strip(r.left._text) end return out end
  OB._scripts.OnClick(OB)
  local OF = F.objectFilters
  if not OF or not OF._shown or strip(F.search.Instructions._text) ~= "Chest, herb, vein or object" then fail("the Objects sidebar") end
  -- Herbs: every herb with nothing typed
  setSearch("")
  choose(OF.kind, "Herbs")
  local herbs = results()
  if #herbs < 10 or not strip(OF.count._text):find("objects") then fail("Herbs lists herbs: " .. #herbs .. " / " .. strip(OF.count._text)) end
  for _, id in ipairs({ 1618 }) do if Woogle.DB.ObjectKind(id) ~= "herb" then fail("Peacebloom is a herb") end end
  -- a name: Copper Vein, under Mining veins; several share the name, each says where
  choose(OF.kind, "Mining veins")
  setSearch("copper vein")
  local veins = results()
  if #veins < 2 or not veins[1]:find("^Copper Vein ") then fail("Copper Veins with their places: " .. table.concat(veins, " / ")) end
  hover(visibleRows(F.results)[1])
  click(visibleRows(F.results)[1])
  if not strip(F.header.name._text):find("^Copper Vein") or not strip(F.header.info._text):find("Mining") then fail("a vein's header: " .. strip(F.header.info._text)) end
  if not tab("oloot") or not tab("ospawns") then fail("Contains and Spawns tabs") end
  clickTab("oloot")
  local ore = false
  for _, line in ipairs(rowTexts()) do if line:find("^Copper Ore") then ore = true end end
  if not ore then fail("Copper Vein holds Copper Ore: " .. table.concat(rowTexts(), " / ")) end
  hover(visibleRows(F.sources)[1])
  clickTab("ospawns")
  local spawnRows = visibleRows(F.sources)
  if #spawnRows < 1 or not strip(F.sourceNote._text):find("places") then fail("Spawns: a row per zone") end
  hover(spawnRows[1])
  click(spawnRows[1])
  -- Back from an item it holds returns to the vein
  clickTab("oloot")
  for _, r in ipairs(visibleRows(F.sources)) do if strip(r.left._text):find("^Copper Ore") then click(r) break end end
  if strip(F.header.name._text) ~= "Copper Ore" then fail("an item it holds opens in Items") end
  F.back._scripts.OnClick(F.back)
  if not strip(F.header.name._text):find("^Copper Vein") or not OF._shown then fail("Back returns to the vein: " .. strip(F.header.name._text)) end
  choose(OF.kind, "All objects")
  -- from another view: the Zones view's gathering rows and Items' Contained in open in Objects
  UI.Open("copper ore")
  clickTab("objs")
  local objRow = visibleRows(F.sources)[1]
  objRow._scripts.OnClick(objRow, "RightButton") -- the map; stays here
  if strip(F.header.name._text) ~= "Copper Ore" then fail("right-click an object row stays") end
  click(objRow)
  if not OF._shown or not strip(F.header.name._text):find("Vein") then fail("Contained in: an object opens in Objects: " .. strip(F.header.name._text)) end
  F.back._scripts.OnClick(F.back)

  -- Spells: a class's spells in level order; Fireball's ranks; trainers
  SB._scripts.OnClick(SB)
  local SF = F.spellFilters
  if not SF or not SF._shown or OF._shown or strip(F.search.Instructions._text) ~= "Spell or recipe name" then fail("the Spells sidebar") end
  setSearch("")
  choose(SF.kind, "Mage")
  local mage = results()
  if #mage < 10 or not strip(SF.count._text):find("spells") then fail("Mage spells: " .. #mage) end
  choose(SF.kind, "All spells")
  setSearch("fireball")
  local ranks = results()
  if #ranks < 5 or not ranks[1]:find("^Fireball %(Rank") then fail("Fireball's ranks: " .. table.concat(ranks, " / ")) end
  if strip(F.header.name._text):find("Fireball") and F.header._shown then fail("ranks share a name: nothing selected") end
  hover(visibleRows(F.results)[2])
  click(visibleRows(F.results)[2])
  if not strip(F.header.name._text):find("^Fireball %(Rank") or not strip(F.header.info._text):find("Mage") then fail("a rank's header: " .. strip(F.header.info._text)) end
  hover(F.header)
  clickTab("strainers")
  local tr = visibleRows(F.sources)
  if #tr < 2 or not strip(F.sourceNote._text):find("trainers") then fail("Fireball's trainers: " .. #tr) end
  click(tr[1])
  if not F.npcFilters._shown or not strip(F.header.info._text):find("Mage trainer") then
    fail("a trainer row opens the NPC: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  F.back._scripts.OnClick(F.back)
  if not SF._shown or not strip(F.header.name._text):find("^Fireball") then fail("Back to the spell") end
  -- a recipe: what it makes, reagents, the trainers
  setSearch("bolt of silk cloth")
  if not strip(F.header.name._text):find("^Bolt of Silk Cloth") then fail("one name selects it: " .. strip(F.header.name._text)) end
  clickTab("srecipe")
  local recipe = rowTexts()
  if not recipe[1] or not recipe[1]:find("^Bolt of Silk Cloth .*makes") or not table.concat(recipe, " / "):find("Silk Cloth | 4 | reagent") then
    fail("the recipe tab: " .. table.concat(recipe, " / "))
  end
  -- SoD and New recipes say so in the sidebar (as quests do)
  setSearch("occult poison")
  local occult = results()
  if not occult[1] or not occult[1]:find("^Occult Poison.* SoD$") then fail("a SoD recipe is marked: " .. table.concat(occult, " / ")) end
  setSearch("acolyte's silvered chain leggings")
  local acolyte = results()
  if not acolyte[1] or not acolyte[1]:find(" New$") then fail("a recipe new in Forever is marked: " .. table.concat(acolyte, " / ")) end
  if not strip(F.header.name._text):find("New in Forever$") then fail("the header says New in Forever: " .. strip(F.header.name._text)) end
  -- Hide SoD (shared with Created By's checkbox) leaves SoD recipes out
  setSearch("occult poison")
  local cb = SF.hideSoD
  cb:SetChecked(true) cb._scripts.OnClick(cb)
  if #results() ~= 0 then fail("Hide SoD hides Occult Poison: " .. table.concat(results(), " / ")) end
  setSearch("instant poison")
  if #results() < 3 then fail("Hide SoD keeps the other poisons") end
  cb:SetChecked(false) cb._scripts.OnClick(cb)
  setSearch("occult poison")
  if #results() == 0 then fail("unticked, Occult Poison is back") end
  -- items, NPCs and objects carry the marks too; Hide SoD works on the Items sidebar
  UI.Open("occult poison")
  local function itemResults() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = strip(r.left._text) end return out end
  local found = itemResults()
  if not found[1] or not found[1]:find("^Occult Poison I SoD$") then fail("a SoD item in the Items sidebar: " .. table.concat(found, " / ")) end
  if not F.itemFilters or not F.itemFilters._shown then fail("the Items sidebar's Hide SoD") end
  local icb = F.itemFilters.hideSoD
  icb:SetChecked(true) icb._scripts.OnClick(icb)
  if #itemResults() ~= 0 then fail("Hide SoD hides both Occult Poisons") end
  UI.Open("poison")
  for _, name in ipairs(itemResults()) do if name:find("SoD$") then fail("Hide SoD hides SoD items: " .. name) end end
  if #itemResults() < 1 then fail("Hide SoD keeps other poisons in Items") end
  UI.Open("226374") -- an id still finds it
  if not strip(F.header.name._text):find("^Occult Poison I.*SoD: may not be in Forever") then fail("a SoD item's header: " .. strip(F.header.name._text)) end
  icb:SetChecked(false) icb._scripts.OnClick(icb)
  UI.OpenNpcs("242554")
  if not strip(visibleRows(F.results)[1].left._text):find("^Jorn New") or not strip(F.header.name._text):find("New in Forever") then
    fail("an NPC new in Forever: " .. strip(visibleRows(F.results)[1].left._text) .. " / " .. strip(F.header.name._text))
  end
  UI.OpenNpcs("hogger")
  if strip(visibleRows(F.results)[1].left._text):find("New") then fail("a Classic NPC has no mark") end
  -- /woogle spell and /woogle object; the All page has both kinds
  SlashCmdList.WOOGLE("object peacebloom")
  if not OF._shown or F.search:GetText() ~= "peacebloom" then fail("/woogle object <name>") end
  SlashCmdList.WOOGLE("spell frost armor")
  if not SF._shown or F.search:GetText() ~= "frost armor" then fail("/woogle spell <name>") end
  local res = Woogle.Search.All("peacebloom")
  if #res.sections.object == 0 then fail("All: objects") end
  UI.OpenAll("peacebloom")
  local P = F.searchPage
  local objRes
  for _, b in ipairs(P.rows) do if b._shown and b.row and b.row.entry and b.row.entry.kind == "object" then objRes = b end end
  if not objRes or not strip(objRes.context._text):find("Herb") then fail("an object on the All page: " .. (objRes and strip(objRes.context._text) or "none")) end
  hover(objRes)
  objRes._scripts.OnClick(objRes, "LeftButton")
  if P._shown or not OF._shown or not strip(F.header.name._text):find("^Peacebloom") then fail("an object result opens in Objects") end
  -- lists take objects and spells: + List by their names, and tabs of their own on the list
  if not F.listButton._shown or strip(F.listButton._text) ~= "+ List" then fail("+ List by an object's name") end
  local L = Woogle.Lists
  local gl = L.Create("Gathering")
  L.Add(gl.id, "object", 1731)
  L.Add(gl.id, "spell", 143)
  UI.OpenObjects("1731")
  if strip(F.listButton._text) ~= "On list" then fail("an object on a list says so") end
  UI.OpenSpells("143")
  if not F.listButton._shown or strip(F.listButton._text) ~= "On list" then fail("a spell on a list says so") end
  UI.OpenLists("Gathering")
  if strip(F.header.name._text) ~= "Gathering" or not strip(F.header.info._text):find("1 object, 1 spell") then fail("the list's summary: " .. strip(F.header.info._text)) end
  if not tab("lobjects") or not tab("lspells") or tab("litems") then fail("Objects and Spells tabs on the list") end
  clickTab("lobjects")
  local orow = visibleRows(F.sources)[1]
  if not orow or not strip(orow.left._text):find("^Copper Vein") or not strip(orow.right._text):find("Mining") then fail("the object row: " .. table.concat(rowTexts(), " / ")) end
  hover(orow)
  click(orow)
  if not OF._shown or not strip(F.header.name._text):find("^Copper Vein") then fail("a listed object opens in Objects") end
  F.back._scripts.OnClick(F.back)
  clickTab("lspells")
  local srow = visibleRows(F.sources)[1]
  if not srow or not strip(srow.left._text):find("^Fireball %(Rank 2%)") or not strip(srow.mid._text):find("Mage") then fail("the spell row: " .. table.concat(rowTexts(), " / ")) end
  hover(srow)
  click(srow)
  if not SF._shown or not strip(F.header.name._text):find("^Fireball %(Rank 2%)") then fail("a listed spell opens in Spells") end
  L.Delete(gl.id)
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 41. Factions view: every faction, the mobs that give reputation per kill and the quests that
-- reward it; your standing; a mob opens in NPCs, whose header says what a kill gives; /woogle rep
do
  local RB
  for _, b in ipairs(F.viewButtons) do if b.view == "factions" then RB = b end end
  if not RB or RB.view ~= "factions" then fail("Factions view button") end
  C_Reputation = { GetFactionDataByID = function(id)
    if id == 576 then return { reaction = 5, currentReactionThreshold = 3000, nextReactionThreshold = 9000, currentStanding = 4200 } end
  end }
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  RB._scripts.OnClick(RB)
  local RF = F.repFilters
  if not RF or not RF._shown or strip(F.search.Instructions._text) ~= "Faction name" then fail("the Factions sidebar") end
  setSearch("")
  local allN = tonumber(strip(RF.count._text):match("^(%d+) factions"))
  choose(RF.kind, "Gained by killing")
  local killN = tonumber(strip(RF.count._text):match("^(%d+) factions"))
  if not allN or not killN or allN < 20 or killN < 5 or killN >= allN then fail("factions, and those gained by killing: " .. tostring(allN) .. " / " .. tostring(killN)) end
  choose(RF.kind, "All factions")
  setSearch("timbermaw")
  local first = visibleRows(F.results)[1]
  if not first or strip(first.left._text) ~= "Timbermaw Hold" or strip(first.right._text) ~= "Friendly" then fail("Timbermaw Hold with your standing: " .. (first and strip(first.right._text) or "none")) end
  hover(first)
  if strip(F.header.name._text) ~= "Timbermaw Hold" or not strip(F.header.info._text):find("Friendly 1200/6000", 1, true)
    or not strip(F.header.info._text):find("up to %+%d+ a kill") then
    fail("the faction's header: " .. strip(F.header.info._text))
  end
  hover(F.header)
  if not tab("rmobs") or not tab("rquests") then fail("Mobs and Quests tabs") end
  clickTab("rmobs")
  local mrow = visibleRows(F.sources)[1]
  if not mrow or not strip(mrow.right._text):find("^%+%d+$") or not strip(F.sourceNote._text):find("mobs") then fail("Mobs: reputation per kill: " .. table.concat(rowTexts(), " / ")) end
  local capped = false
  for _, line in ipairs(rowTexts()) do if line:find("(up to Honored)", 1, true) then capped = true end end
  if not capped then fail("a mob says where its reputation stops: " .. table.concat(rowTexts(), " / ")) end
  hover(mrow)
  local mobName = strip(mrow.left._text):match("^(.-) %(") or strip(mrow.left._text)
  click(mrow)
  if not F.npcFilters._shown or strip(F.header.name._text) ~= mobName or not strip(F.header.info._text):find("Timbermaw Hold", 1, true) then
    fail("a mob opens in NPCs with its reputation: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  F.back._scripts.OnClick(F.back)
  if not RF._shown or strip(F.header.name._text) ~= "Timbermaw Hold" then fail("Back returns to the faction") end
  clickTab("rquests")
  local qrow = visibleRows(F.sources)[1]
  if not qrow or not strip(qrow.right._text):find("^%+%d+$") or not strip(F.sourceNote._text):find("quests") then fail("Quests: reputation rewards: " .. table.concat(rowTexts(), " / ")) end
  click(qrow)
  if not F.questFilters._shown then fail("a quest opens in Quests") end
  F.back._scripts.OnClick(F.back)
  -- Rewards: items a standing allows, lowest first; Friendly ones ticked for a Friendly player
  if not tab("rrewards") or not strip(F.header.info._text):find("%d+ rewards") then fail("a Rewards tab and count in the header") end
  clickTab("rrewards")
  local rrows = visibleRows(F.sources)
  if #rrows < 5 or not strip(F.sourceNote._text):find("open to you") then fail("Rewards rows and note: " .. strip(F.sourceNote._text)) end
  local friendlyTicked, honoredTicked, honored, sold = false, false, false, false
  for _, r in ipairs(rrows) do
    local e, lvl = r.entry, strip(r.lvl._text)
    if lvl == "Friendly" and e.unlocked then friendlyTicked = true end
    if lvl == "Honored" then honored = true if e.unlocked then honoredTicked = true end end
    if strip(r.right._text) ~= "" and strip(r.mid._text) ~= "" then sold = true end
  end
  if not friendlyTicked or not honored or honoredTicked or not sold then
    fail("Friendly rewards open, Honored ones not; a vendor and price: " .. table.concat(rowTexts(), " / "))
  end
  local rewardName = strip(rrows[1].left._text)
  hover(rrows[1])
  click(rrows[1])
  if not F.itemFilters._shown or not strip(F.header.info._text):find("needs .- with Timbermaw Hold") then
    fail("a reward opens in Items, saying the standing it needs: " .. rewardName .. " / " .. strip(F.header.info._text))
  end
  F.back._scripts.OnClick(F.back)
  -- the Rewards tab widens Standing and Price (a price in items: Barkskin Satchel's beads) and
  -- gives the widths back on other tabs
  UI.OpenFactions("2747")
  clickTab("rrewards")
  local brow = visibleRows(F.sources)[1]
  if not brow or brow.lvl._w < 60 or brow.right._w < 140 or not strip(brow.right._text):find("15 Deadwood Tribal Beads", 1, true) then
    fail("Rewards: wide Standing and Price, the bead cost: " .. table.concat(rowTexts(), " / ") .. " lvl " .. tostring(brow and brow.lvl._w) .. " price " .. tostring(brow and brow.right._w))
  end
  clickTab("rquests")
  if visibleRows(F.sources)[1].lvl._w ~= 44 or visibleRows(F.sources)[1].right._w ~= 56 then fail("other tabs get the usual widths back") end
  setSearch("")
  choose(RF.kind, "With rewards")
  local rewN = tonumber(strip(RF.count._text):match("^(%d+) factions"))
  if not rewN or rewN < 20 or rewN >= allN then fail("factions with rewards: " .. tostring(rewN)) end
  choose(RF.kind, "All factions")
  -- by id, and from chat
  UI.OpenFactions("87")
  if strip(F.header.name._text) ~= "Bloodsail Buccaneers" then fail("a faction by id: " .. strip(F.header.name._text)) end
  SlashCmdList.WOOGLE("rep timbermaw")
  if not RF._shown or strip(F.header.name._text) ~= "Timbermaw Hold" then fail("/woogle rep opens Factions") end
  C_Reputation = nil
  -- a quest on a list carries the faction marker before its zone (its Status column takes the side's place)
  local sl = Woogle.Lists.Create("Sides")
  Woogle.Lists.Add(sl.id, "quest", 176)
  UI.OpenLists("Sides")
  clickTab("lquests")
  local lrow = visibleRows(F.sources)[1]
  if not lrow or strip(lrow.mid._text) ~= "A Elwynn Forest" then fail("a listed quest's faction marker: " .. table.concat(rowTexts(), " / ")) end
  Woogle.Lists.Delete(sl.id)
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 42. everyday mobs first: in Dropped by a rare or one-spawn mob's chance counts a tenth for the
-- default sort, and a one-spawn mob says so
do
  UI.Open("12334")
  clickTab("drops")
  local rows = rowTexts()
  if not rows[1] or not rows[1]:find("^Frostmaul Giant") or not (rows[3] or ""):find("^Kashoch the Reaver Rare Elite") then
    fail("Frostmaul Shards: the giants before Kashoch: " .. table.concat(rows, " / "))
  end
  UI.Open("5082")
  clickTab("drops")
  local wooly
  for _, line in ipairs(rowTexts()) do if line:find("^Wooly Kodo") then wooly = line end end
  if not wooly or not wooly:find("(1 spawn)", 1, true) then fail("a one-spawn mob says so: " .. tostring(wooly)) end
  -- a trainer list doesn't tag its (one-spawn) trainers
  UI.OpenSpells("143")
  for _, line in ipairs(rowTexts()) do if line:find("spawn)", 1, true) then fail("no spawn tag on trainers: " .. line) end end
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 43. trainers without a spell list (new in Forever): under Trainers, a Trains tab that says so, and
-- a row that lists their kind's spells in Spells
do
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function results() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = strip(r.left._text) end return out end
  UI.OpenNpcs("251991")
  if not strip(F.header.name._text):find("^Taleen Shimmerthread") or not strip(F.header.info._text):find("Tailoring trainer") then
    fail("Taleen's header: " .. strip(F.header.name._text) .. " / " .. strip(F.header.info._text))
  end
  if not tab("trains") then fail("Taleen has a Trains tab") end
  clickTab("trains")
  local rows = visibleRows(F.sources)
  if #rows ~= 1 or not strip(rows[1].left._text):find("Tailoring trainers teach") or not strip(F.sourceNote._text):find("No spell list") then
    fail("Taleen's Trains tab: " .. table.concat(rowTexts(), " / ") .. " / " .. strip(F.sourceNote._text))
  end
  hover(rows[1])
  click(rows[1])
  local SF = F.spellFilters
  local names = results()
  if not SF._shown or F.header._shown or strip(SF.kind._text) ~= "Tailoring" or #names < 5 or not strip(SF.count._text):find("spells") then
    fail("the row lists Tailoring spells: " .. strip(SF.kind._text) .. " " .. #names .. " " .. tostring(names[1]))
  end
  for _, n in ipairs(names) do if n:find("^Fireball") then fail("only Tailoring: " .. n) end end
  F.back._scripts.OnClick(F.back)
  if not F.npcFilters._shown or not strip(F.header.name._text):find("^Taleen") then fail("Back returns to Taleen") end
  UI.OpenSpells("")
  choose(SF.kind, "All spells")
  -- the NPCs sidebar's Trainers filter lists her
  UI.OpenNpcs("taleen")
  choose(F.npcFilters.kind, "Trainers")
  local found
  for _, n in ipairs(results()) do if n:find("^Taleen Shimmerthread") then found = true end end
  if not found then fail("Taleen under Trainers: " .. table.concat(results(), " / ")) end
  choose(F.npcFilters.kind, "All NPCs")
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 44. the Items sidebar's filters: a slot or weapon type lists every item of it with no text;
-- My level, My class and the armor type narrow it and a typed search
do
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function items() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = r.item end return out end
  local function tick(cb, on) cb:SetChecked(on) cb._scripts.OnClick(cb) end
  UnitLevel = function() return 20 end
  UnitClass = function() return "Mage", "MAGE", 8 end
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
  local IF = F.itemFilters
  if not IF or not IF._shown or not IF.slot or not IF.armor or not IF.level or not IF.myClass then fail("the Items filters") end
  setSearch("")
  if #items() ~= 0 then fail("no text, no slot: nothing listed") end
  choose(IF.slot, "Wands")
  local wands = items()
  if #wands < 5 or WoogleDB.ui.itemSlot ~= "wand" then fail("Wands lists wands: " .. #wands) end
  for _, it in ipairs(wands) do if it.class ~= 2 or it.subclass ~= 19 then fail("only wands: " .. it.name) end end
  local first = visibleRows(F.results)[1]
  if not strip(first.right._text):find("^Lvl %d+$") then fail("browsing shows the required level: " .. strip(first.right._text)) end
  choose(IF.level, "Up to my level")
  for _, it in ipairs(items()) do if (it.requiredLevel or 0) > 20 then fail("My level at 20: " .. it.name .. " " .. it.requiredLevel) end end
  if #items() == 0 then fail("wands up to level 20") end
  tick(IF.myClass, true)
  if #items() == 0 then fail("a mage uses wands") end
  choose(IF.slot, "Two-handed")
  for _, it in ipairs(items()) do if it.class == 2 and it.subclass ~= 10 and it.subclass ~= 20 then fail("a mage's two-handers are staves: " .. it.name) end end
  choose(IF.slot, "Chest")
  choose(IF.armor, "Plate")
  if #items() ~= 0 or not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("known source") then fail("no plate for a mage") end
  tick(IF.myClass, false)
  choose(IF.level, "Any level")
  local plate = items()
  if #plate == 0 then fail("plate chests") end
  for _, it in ipairs(plate) do if it.class ~= 4 or it.subclass ~= 4 or (it.slot ~= 5 and it.slot ~= 20) then fail("only plate chests: " .. it.name) end end
  choose(IF.armor, "Any armor")
  choose(IF.slot, "Any slot or type")
  if WoogleDB.ui.itemSlot ~= nil or WoogleDB.ui.itemArmor ~= nil then fail("cleared filters are saved") end
  -- a typed search goes through them too
  tick(IF.myClass, true)
  setSearch("helm of")
  local helms = items()
  for _, it in ipairs(helms) do if it.classMask and it.classMask ~= 128 then fail("another class's helm: " .. it.name) end
    if it.class == 4 and it.subclass >= 2 and it.subclass <= 4 then fail("a mage helm is not leather, mail or plate: " .. it.name) end end
  tick(IF.myClass, false)
  setSearch("helm of might")
  if not strip(F.header.name._text):find("^Helm of Might") then fail("filters off: Helm of Might: " .. strip(F.header.name._text)) end
  -- the Filters button: folded by default, unfolds the controls (remembered); folded, a tag per
  -- filter that is on, and a click on it takes just that one off
  setSearch("")
  local function click(b) b._scripts.OnClick(b) end
  local function tags() local out = {} for _, b in ipairs(IF.tags) do if b._shown then out[#out + 1] = b.field end end return table.concat(out, ",") end
  local function tag(field) for _, b in ipairs(IF.tags) do if b._shown and b.field == field then return b end end fail("no tag " .. field .. ": " .. tags()) end
  if IF.body._shown or (WoogleDB.ui.filtersOpen and WoogleDB.ui.filtersOpen.items) then fail("Filters start folded") end
  if IF.button._text ~= "Filters" or tags() ~= "" or IF.clear._shown then fail("no filter on: " .. IF.button._text .. " " .. tags()) end
  local bare = IF._setH
  choose(IF.slot, "Wands")
  choose(IF.quality, "Rare or better")
  choose(IF.level, "Up to my level")
  tick(IF.hideSoD, true)
  if IF.button._text ~= "Filters (4)" or tags() ~= "slot,quality,level,hideSoD" or not IF.clear._shown then fail("four on: " .. IF.button._text .. " " .. tags()) end
  if not tag("slot")._text:find("^Wands ") then fail("a tag names its filter: " .. tag("slot")._text) end
  if not (IF._setH > bare) then fail("the tags take a row: " .. IF._setH) end
  local before = #items()
  click(tag("level"))
  if tags() ~= "slot,quality,hideSoD" or strip(IF.level._text) ~= "Any level" or #items() < before then fail("a tag takes its filter off: " .. tags()) end
  -- a narrow sidebar wraps the tags, and the strip grows
  local oneRow = IF._setH
  IF.layout(120)
  if IF.tagRows < 2 or not (IF._setH > oneRow) then fail("tags wrap: " .. IF.tagRows .. " rows") end
  IF.layout(400)
  click(IF.button)
  if not IF.body._shown or not WoogleDB.ui.filtersOpen.items or tags() ~= "" or IF.button._text ~= "Filters (3)" or IF._setH ~= 139 then fail("unfolded: the controls, no tags") end
  click(IF.button)
  if IF.body._shown or WoogleDB.ui.filtersOpen.items ~= nil or tags() ~= "slot,quality,hideSoD" then fail("folded again") end
  click(IF.clear)
  if tags() ~= "hideSoD" or IF.clear._shown or #items() ~= 0 then fail("Clear leaves Hide SoD: " .. tags()) end
  click(tag("hideSoD"))
  if tags() ~= "" or IF.button._text ~= "Filters" or WoogleDB.ui.hideSoD then fail("Hide SoD off by its tag") end
  IF.button._scripts.OnEnter(IF.button)
  UnitLevel, UnitClass = nil, nil
end

-- 45. closing the window empties the decode caches (after UI.CACHE_CLEAR_DELAY; the mock timer
-- runs at once), unless the window is open again by then
do
  local DB = Woogle.DB
  local function spawns() for _, c in ipairs((DB.MemoryStats())) do if c[1] == "spawns" then return c[2] end end end
  UI.Open("2589")
  clickTab("drops")
  if (spawns() or 0) == 0 then fail("Dropped by decodes spawns") end
  local realAfter = C_Timer.After
  local pending
  C_Timer.After = function(_, fn) pending = fn end
  F:Hide() F._scripts.OnHide(F)
  F:Show()
  pending()
  if (spawns() or 0) == 0 then fail("open again before the delay: caches kept") end
  F:Hide() F._scripts.OnHide(F)
  pending()
  if spawns() ~= 0 then fail("closed: caches emptied: " .. tostring(spawns())) end
  C_Timer.After = realAfter
  F:Show()
  UI.Open("2589")
  clickTab("drops")
  if #visibleRows(F.sources) < 5 then fail("after emptying, Dropped by still lists mobs") end
  -- /woogle mem's countdown (UI.CleanupStatus): the close timers first, then the ten-minute ticker
  local function expect(now, want)
    local s = UI.CleanupStatus(now)
    if s ~= want then fail("cleanup status at " .. now .. ": " .. tostring(s)) end
  end
  expect(50, "auto-cleanup: when the window closes (caches 1:00 after, indexes 5:00 after)")
  local realGetTime, savedStart = GetTime, UI.tickerStart
  C_Timer.After = function() end
  GetTime = function() return 1000 end
  F:Hide() F._scripts.OnHide(F)
  GetTime, C_Timer.After = realGetTime, realAfter
  UI.tickerStart = nil -- no ticker
  expect(1018, "auto-cleanup: caches in 0:42, indexes in 4:42 (window closed 0:18 ago)")
  UI.tickerStart = 0 -- ticks at 1200, 1800, ...
  expect(1018, "auto-cleanup: caches in 0:42, indexes in 4:42 (window closed 0:18 ago; then every 10 minutes while it stays closed)")
  expect(1190, "auto-cleanup: caches in 0:10, indexes in 1:50 (window closed 3:10 ago; then every 10 minutes while it stays closed)")
  expect(1400, "auto-cleanup: caches and indexes in 6:40 (window closed 6:40 ago; then every 10 minutes while it stays closed)")
  UI.tickerStart = savedStart
  F:Show()
end

-- 46. phase 1 filters: Items source and quality with Clear; NPC trainer kinds and Hide other
-- faction; quest kinds (class quests); a whole quest on the map; My Data's minimum corpses
do
  local DB = Woogle.DB
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function items() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = r.item end return out end
  -- Items: Sold by a vendor + Wands, Rare or better; Clear resets them (Hide SoD stays)
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
  local IF = F.itemFilters
  setSearch("")
  if IF.clear._shown then fail("no filter on: no Clear") end
  choose(IF.source, "Sold by a vendor")
  if #items() == 0 then fail("a source alone lists its items") end
  for _, it in ipairs(items()) do if not it.hasVendors then fail("only sold items: " .. it.name) end end
  choose(IF.slot, "Wands")
  for _, it in ipairs(items()) do if it.subclass ~= 19 or not it.hasVendors then fail("sold wands: " .. it.name) end end
  choose(IF.quality, "Rare or better")
  for _, it in ipairs(items()) do if it.quality < 3 then fail("rare or better: " .. it.name) end end
  if not IF.clear._shown or WoogleDB.ui.itemSource ~= "vendor" or WoogleDB.ui.itemQuality ~= 3 then fail("Clear shows; filters saved") end
  hover(IF.clear)
  IF.clear._scripts.OnClick(IF.clear)
  if IF.clear._shown or WoogleDB.ui.itemSlot or WoogleDB.ui.itemSource or WoogleDB.ui.itemQuality or #items() ~= 0 then fail("Clear resets every filter") end
  -- NPCs: Tailoring trainers, nearest first; Hide other faction
  UI.OpenNpcs("")
  local NF = F.npcFilters
  choose(NF.kind, "Tailoring trainers")
  local rows = visibleRows(F.results)
  if #rows < 3 then fail("Tailoring trainers listed: " .. #rows) end
  for _, r in ipairs(rows) do if DB.TrainerKindOf(r.npcId) ~= "t197" then fail("only tailoring trainers: " .. strip(r.left._text)) end end
  choose(NF.kind, "Vendors")
  NF.hideOther:SetChecked(true) NF.hideOther._scripts.OnClick(NF.hideOther)
  for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text):find("other faction") then fail("Hide other faction: " .. strip(r.left._text)) end end
  if not WoogleDB.ui.npcHideOther then fail("Hide other faction is saved") end
  NF.hideOther:SetChecked(false) NF.hideOther._scripts.OnClick(NF.hideOther)
  choose(NF.kind, "All NPCs")
  -- Quests: All quests, My class quests with no name (a warrior: The Summoning)
  UnitClass = function() return "Warrior", "WARRIOR", 1 end
  UI.OpenQuests("")
  local QF = F.questFilters
  QF.scope:SetChecked(false) QF.scope._scripts.OnClick(QF.scope)
  if not QF.kind._shown then fail("All quests shows the kind") end
  choose(QF.kind, "My class quests")
  local found
  for _, r in ipairs(visibleRows(F.results)) do if strip(r.left._text):find("^The Summoning") then found = true end end
  if not found and #visibleRows(F.results) < 10 then fail("warrior class quests listed") end
  setSearch("the summoning")
  if not strip(F.header.name._text):find("^The Summoning") then fail("class quests by name: " .. strip(F.header.name._text)) end
  -- the header pins the whole quest
  local pinned, title
  Woogle.Map = { ShowMany = function(t, name) pinned, title = t, name return true end }
  UI.OpenQuests("7")
  if not strip(F.header.info._text):find("start, objectives, turn%-in") then fail("quest header hint: " .. strip(F.header.info._text)) end
  F.header._scripts.OnClick(F.header, "LeftButton")
  if not pinned or #pinned < 2 or title ~= "Kobold Camp Cleanup" then fail("a quest pins its start, objectives and turn-in") end
  Woogle.Map = nil
  choose(QF.kind, "Any kind")
  QF.scope:SetChecked(true) QF.scope._scripts.OnClick(QF.scope)
  UnitClass = nil
  -- My Data: minimum corpses hides thin sources
  UI.OpenLoot("")
  local LF = F.lootFilters
  local before = #visibleRows(F.results)
  for _ = 1, 4 do LF.min._scripts.OnClick(LF.min) if strip(LF.min._text) == "50 or more" then break end end
  if strip(LF.min._text) ~= "50 or more" or WoogleDB.ui.lootMin ~= 50 then fail("Min cycles to 50+: " .. strip(LF.min._text)) end
  if #visibleRows(F.results) > before then fail("a minimum never adds sources") end
  hover(LF.min)
  LF.min._scripts.OnClick(LF.min)
  if strip(LF.min._text) ~= "Any number" then fail("back to any: " .. strip(LF.min._text)) end
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 47. every sidebar has the same strip: Filters folds its controls away, a tag per filter on, Clear;
-- and each view's own filters do what they say
do
  local DB, L = Woogle.DB, Woogle.Lists
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function tick(cb, on) cb:SetChecked(on) cb._scripts.OnClick(cb) end
  local function tags(S) local out = {} for _, b in ipairs(S.tags) do if b._shown then out[#out + 1] = b.field end end return table.concat(out, ",") end
  local function count(S) return tonumber(strip(S.count._text):match("^(%d+)")) or 0 end
  local function ids(key) local out = {} for _, r in ipairs(visibleRows(F.results)) do if r[key] then out[#out + 1] = r[key] end end return out end
  local function view(v) for _, b in ipairs(F.viewButtons) do if b.view == v then b._scripts.OnClick(b) end end setSearch("") end
  local function set(list) local s = {} for _, id in ipairs(list) do s[id] = true end return s end
  UnitLevel = function() return 20 end
  local realHere, here = DB.CurrentZoneKey, 1429 -- Elwynn Forest
  DB.CurrentZoneKey = function() return here end

  -- the strip itself, in every view: folded, unfolded (remembered per view), cleared
  for v, S in pairs(UI.strips) do
    view(v)
    if not S._shown then fail(v .. ": its strip shows") end
    for o, T in pairs(UI.strips) do if o ~= v and T._shown then fail(v .. ": only its own strip, not " .. o) end end
    local folded = S.height()
    if S.body._shown or S.button._text ~= "Filters" or tags(S) ~= "" then fail(v .. ": folded, nothing on: " .. S.button._text .. " " .. tags(S)) end
    S.button._scripts.OnEnter(S.button)
    S.button._scripts.OnClick(S.button)
    if not S.body._shown or not WoogleDB.ui.filtersOpen[v] or S.height() <= folded then fail(v .. ": unfolds") end
    S.button._scripts.OnClick(S.button)
    if S.body._shown or S.height() ~= folded then fail(v .. ": folds again") end
    for _, f in ipairs(S.filters) do if not S[f.key] then fail(v .. ": a control for " .. f.key) end end
    if not S.rule or not S.rule._shown then fail(v .. ": a line under the filters") end
  end

  -- NPCs: rank and place list with no name; My level, My faction and New narrow; tags and Clear
  view("npcs")
  local NF = F.npcFilters
  if count(NF) ~= 0 or not strip(F.resultsEmpty._text):find("open Filters") then fail("NPCs: nothing on, nothing listed") end
  choose(NF.rank, "Rares")
  local rares = count(NF)
  if rares < 50 then fail("rares listed: " .. rares) end
  for _, id in ipairs(ids("npcId")) do if not DB.IsRare(id) then fail("only rares: " .. id) end end
  choose(NF.place, "My zone")
  local zoneNpcs = set(DB.ZoneNpcs(1429))
  if count(NF) == 0 or count(NF) >= rares then fail("rares in Elwynn: " .. count(NF)) end
  for _, id in ipairs(ids("npcId")) do if not zoneNpcs[id] or not DB.IsRare(id) then fail("a rare of Elwynn: " .. id) end end
  if tags(NF) ~= "rank,place" or NF.button._text ~= "Filters (2)" then fail("NPC tags: " .. tags(NF)) end
  choose(NF.rank, "Bosses")
  choose(NF.place, "Dungeons & raids")
  if count(NF) < 5 then fail("bosses inside: " .. count(NF)) end
  for _, id in ipairs(ids("npcId")) do local _, inside = DB.NpcPlace(id) if not DB.IsBoss(id) or not inside then fail("a boss inside: " .. id) end end
  NF.clear._scripts.OnEnter(NF.clear)
  NF.clear._scripts.OnClick(NF.clear)
  if tags(NF) ~= "" or count(NF) ~= 0 or next(WoogleDB.ui.viewFilters.npcs) then fail("NPC filters cleared") end
  tick(NF.new, true)
  if count(NF) ~= 0 then fail("New alone doesn't list thousands") end
  choose(NF.kind, "Vendors")
  if count(NF) == 0 then fail("new vendors") end
  for _, id in ipairs(ids("npcId")) do if not DB.IsNewNpc(id) or not DB.IsVendor(id) then fail("a new vendor: " .. id) end end
  NF.clear._scripts.OnClick(NF.clear)
  tick(NF.myLevel, true)
  for _, id in ipairs(ids("npcId")) do if not DB.IsMobForLevel(id, 20) then fail("a mob for level 20: " .. id) end end
  if count(NF) < 20 then fail("mobs at my level: " .. count(NF)) end
  setSearch("448") -- an id finds it whatever the filters
  if ids("npcId")[1] ~= 448 then fail("an id ignores the filters") end
  setSearch("")
  NF.clear._scripts.OnClick(NF.clear)

  -- Objects
  view("objects")
  local OF = F.objectFilters
  local all = count(OF)
  tick(OF.starts, true)
  local starts = count(OF)
  if starts < 5 or starts >= all then fail("objects that start quests: " .. starts .. " of " .. all) end
  for _, id in ipairs(ids("viewId")) do if not DB.ObjectStartsQuest(id) then fail("starts a quest: " .. id) end end
  tick(OF.starts, false)
  choose(OF.place, "My zone")
  local zoneObjs = set(DB.ZoneObjects(1429))
  if count(OF) == 0 or count(OF) >= all then fail("objects in Elwynn: " .. count(OF)) end
  for _, id in ipairs(ids("viewId")) do if not zoneObjs[id] then fail("an object of Elwynn: " .. id) end end
  tick(OF.new, true)
  if tags(OF) ~= "place,new" then fail("object tags: " .. tags(OF)) end
  OF.clear._scripts.OnClick(OF.clear)
  if count(OF) ~= all then fail("objects cleared: " .. count(OF)) end

  -- Spells
  view("spells")
  local SF = F.spellFilters
  local spells = count(SF)
  choose(SF.learn, "From a trainer")
  local trained = count(SF)
  if trained == 0 or trained >= spells then fail("trainer spells: " .. trained) end
  tick(SF.myLevel, true)
  if count(SF) == 0 or count(SF) >= trained then fail("trainer spells at 20: " .. count(SF)) end
  for _, id in ipairs(ids("viewId")) do local s = DB.GetSpell(id) if not s.trained or (s.level or 0) > 20 then fail("learnable at 20: " .. s.name) end end
  SF.clear._scripts.OnClick(SF.clear)
  tick(SF.new, true)
  if count(SF) == 0 then fail("new recipes") end
  for _, id in ipairs(ids("viewId")) do if not DB.GetSpell(id).isNew then fail("a new recipe: " .. id) end end
  SF.clear._scripts.OnClick(SF.clear)
  tick(SF.hideSoD, true)
  if tags(SF) ~= "hideSoD" or SF.clear._shown or count(SF) >= spells then fail("Hide SoD in Spells: a tag, not cleared") end
  SF.tags[1]._scripts.OnClick(SF.tags[1])
  if tags(SF) ~= "" or count(SF) ~= spells then fail("Hide SoD off by its tag in Spells") end

  -- Factions: standing
  C_Reputation = { GetFactionDataByID = function(id) if id == 576 then return { reaction = 5 } elseif id == 59 then return { reaction = 8 } elseif id == 87 then return { reaction = 2 } end end }
  view("factions")
  local RF = F.repFilters
  choose(RF.standing, "Factions you have met")
  if count(RF) ~= 3 then fail("met: " .. strip(RF.count._text)) end
  choose(RF.standing, "Not exalted yet")
  if count(RF) ~= 2 then fail("not exalted: " .. strip(RF.count._text)) end
  choose(RF.standing, "Friendly or better")
  if count(RF) ~= 2 then fail("friendly: " .. strip(RF.count._text)) end
  choose(RF.standing, "Unfriendly or worse")
  if count(RF) ~= 1 then fail("hostile: " .. strip(RF.count._text)) end
  RF.clear._scripts.OnClick(RF.clear)
  choose(RF.kind, "Gained by quests")
  for _, id in ipairs(ids("viewId")) do if #DB.GetFaction(id).quests == 0 then fail("a faction quests change: " .. id) end end
  RF.clear._scripts.OnClick(RF.clear)
  C_Reputation = nil

  -- Zones: my level, continent
  view("zones")
  local ZF = F.zoneFilters
  local zones = count(ZF)
  tick(ZF.myLevel, true)
  if count(ZF) == 0 or count(ZF) >= zones then fail("zones for 20: " .. count(ZF)) end
  for _, key in ipairs(ids("zoneKey")) do local z = DB.GetZone(key) if z.minLevel > 20 or z.maxLevel < 20 then fail("a zone for 20: " .. z.name) end end
  ZF.clear._scripts.OnClick(ZF.clear)
  local realCont = DB.MapContinent
  DB.MapContinent = function(m) return m == 1429 and 0 or 1 end
  choose(ZF.continent, "Eastern Kingdoms")
  for _, key in ipairs(ids("zoneKey")) do if DB.GetZone(key).uiMap ~= 1429 then fail("only that continent") end end
  if count(ZF) == 0 or tags(ZF) ~= "continent" then fail("Eastern Kingdoms: " .. count(ZF) .. " " .. tags(ZF)) end
  DB.MapContinent = realCont
  ZF.clear._scripts.OnClick(ZF.clear)

  -- Quests: the log and All quests have their own filters; the scope always shows
  UI.OpenQuests("")
  local QF = F.questFilters
  QF.scope:SetChecked(true) QF.scope._scripts.OnClick(QF.scope)
  if not QF.status._shown or QF.kind._shown or QF.here._shown then fail("the log's filters") end
  choose(QF.group, "Turn-in zone")
  if tags(QF) ~= "" then fail("a grouping is no filter: " .. tags(QF)) end
  choose(QF.group, "Log headers")
  QF.scope:SetChecked(false) QF.scope._scripts.OnClick(QF.scope)
  if QF.status._shown or not QF.kind._shown or not QF.here._shown then fail("All quests' filters") end
  setSearch("")
  if count(QF) ~= 0 then fail("All quests with nothing on lists nothing: " .. strip(QF.count._text)) end
  tick(QF.myLevel, true)
  local mine = count(QF)
  if mine < 50 then fail("quests for 20: " .. mine) end
  for _, id in ipairs(ids("questId")) do
    local q = DB.GetQuest(id)
    if q.reqLevel > 20 or (q.level > 0 and (q.level > 25 or q.level <= DB.GreyLevel(20))) then fail("a quest for 20: " .. q.name .. " " .. q.level) end
  end
  tick(QF.myLevel, false)
  tick(QF.here, true)
  local zoneQuests = set(DB.ZoneQuests(1429))
  if count(QF) < 10 then fail("Elwynn's quests: " .. count(QF)) end
  for _, id in ipairs(ids("questId")) do if not zoneQuests[id] then fail("a quest of Elwynn: " .. id) end end
  local n = count(QF)
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return id == 7 end }
  tick(QF.hideDone, true)
  if count(QF) ~= n - 1 or tags(QF) ~= "here,hideDone" then fail("Hide completed: " .. count(QF) .. " of " .. n .. " " .. tags(QF)) end
  QF.clear._scripts.OnClick(QF.clear)
  if tags(QF) ~= "hideDone" then fail("Clear leaves a shared setting: " .. tags(QF)) end
  tick(QF.hideDone, false)
  C_QuestLog = nil
  tick(QF.new, true)
  setSearch("the")
  for _, id in ipairs(ids("questId")) do if not DB.GetQuest(id).isNewInForever then fail("a new quest: " .. id) end end
  QF.clear._scripts.OnClick(QF.clear)
  setSearch("")
  QF.scope:SetChecked(true) QF.scope._scripts.OnClick(QF.scope)

  -- My Data: your zone; the order is no filter
  view("mobs")
  local LF = F.lootFilters
  local total = count(LF)
  choose(LF.sort, "Sort by name")
  if tags(LF) ~= "" then fail("an order is no filter: " .. tags(LF)) end
  choose(LF.sort, "Sort by recent")
  tick(LF.here, true)
  if count(LF) >= total then fail("My Data here: " .. strip(LF.count._text)) end
  here = nil -- the client can't say where you are: nothing is in your zone
  tick(LF.here, true)
  if #visibleRows(F.results) ~= 0 then fail("zone unknown: none") end
  here = 1429
  LF.clear._scripts.OnClick(LF.clear)
  if count(LF) ~= total then fail("My Data cleared") end

  -- Lists: what they hold, tracked, unfinished
  local a, b = L.Create("Strip cloth"), L.Create("Strip quests")
  L.Add(a.id, "item", 2589) L.Add(b.id, "quest", 7)
  view("lists")
  local IL = F.listFilters
  local lists = #visibleRows(F.results)
  choose(IL.holds, "Holds quests")
  for _, id in ipairs(ids("listId")) do if L.Counts(id).quest == 0 then fail("a list with quests") end end
  local held = #visibleRows(F.results)
  if held == 0 or held >= lists or not strip(IL.count._text):find("^" .. held .. " of ") then fail("lists with quests: " .. strip(IL.count._text)) end
  IL.clear._scripts.OnClick(IL.clear)
  tick(IL.unfinished, true)
  local open = set(ids("listId"))
  if open[a.id] or not open[b.id] then fail("unfinished: an open quest, not an item without a goal") end
  IL.clear._scripts.OnClick(IL.clear)
  L.Delete(a.id) L.Delete(b.id)

  -- settings from 0.14: rank and level were choices of the NPCs dropdown
  if #UI.strips.npcs.filters ~= 6 then fail("NPC filters") end
  DB.CurrentZoneKey, UnitLevel = realHere, nil
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 48. phase 3: quests you can pick up now, rewards you can use, reputation; quests as their giver
-- showed them; item level windows and categories; spells not learned and learnable now
do
  local DB = Woogle.DB
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function tick(cb, on) cb:SetChecked(on) cb._scripts.OnClick(cb) end
  local function view(v) for _, b in ipairs(F.viewButtons) do if b.view == v then b._scripts.OnClick(b) end end setSearch("") end
  local function count(S) return tonumber(strip(S.count._text):match("^(%d+)")) or 0 end
  local function rows(key) local out = {} for _, r in ipairs(visibleRows(F.results)) do if r[key] then out[#out + 1] = r[key] end end return out end
  local function texts() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = strip(r.left._text) end return out end
  UnitLevel = function() return 10 end
  UnitClass = function() return "Warrior", "WARRIOR", 1 end
  local realHere = DB.CurrentZoneKey
  DB.CurrentZoneKey = function() return 1429 end
  local done = { [7] = true }
  C_QuestLog = { IsQuestFlaggedCompleted = function(id) return done[id] or false end }

  UI.OpenQuests("")
  local QF = F.questFilters
  tick(QF.scope, false)
  setSearch("")
  tick(QF.available, true)
  local t = texts()
  if t[1] ~= "In Elwynn Forest" then fail("available: your zone first: " .. tostring(t[1])) end
  local n = count(QF)
  if n < 20 then fail("quests to pick up: " .. n) end
  for _, id in ipairs(rows("questId")) do
    local q = DB.GetQuest(id)
    if q.reqLevel > 10 or q.side == 2 or done[id] then fail("can't pick up " .. q.name) end
    if q.classes > 0 and q.classes % 2 ~= 1 then fail("another class's quest: " .. q.name) end
  end
  -- 7 done unlocks 15 (Investigate Echo Ridge), which in turn locks 21 until it is done
  setSearch("echo ridge")
  t = table.concat(texts(), " / ")
  if not t:find("Investigate Echo Ridge") or t:find("Skirmish at Echo Ridge") then fail("available follows the chain: " .. t) end
  setSearch("")
  tick(QF.available, false)

  -- most experience first, at your level; a search keeps its best matches first
  tick(QF.here, true)
  choose(QF.order, "Most XP first")
  local last
  for _, r in ipairs(visibleRows(F.results)) do
    local _, now = DB.QuestXP(r.questId, 10)
    now = now or 0
    if last and now > last then fail("most experience first: " .. now .. " after " .. last) end
    last = now
    if not strip(r.right._text):find("XP$") then fail("the row says how much: " .. strip(r.right._text)) end
  end
  if QF.button._text ~= "Filters (1)" then fail("an order is no filter: " .. QF.button._text) end
  choose(QF.order, "Lowest level first")
  tick(QF.here, false)
  -- the Rewards panel: in full, and what you would get
  UnitLevel = function() return 9 end
  UI.OpenQuests("7")
  local xpRow
  for _, r in ipairs(F.questGrid.panels.rew.rows) do if r._shown and strip(r.left._text):find("^Experience") then xpRow = r end end
  if not xpRow or not strip(xpRow.left._text):find("100 at your level", 1, true) then fail("Experience in Rewards: " .. (xpRow and strip(xpRow.left._text) or "none")) end
  hover(xpRow)
  click(xpRow)
  UnitLevel = function() return 10 end
  UI.OpenQuests("26")
  if not strip(F.header.info._text):find("Tauren", 1, true) then fail("the header says which races: " .. strip(F.header.info._text)) end
  UI.OpenQuests("")
  setSearch("")

  -- rewards you can use
  choose(QF.reward, "Gear I can use")
  local gear = count(QF)
  choose(QF.reward, "Two-handed")
  if count(QF) == 0 or count(QF) >= gear then fail("two-handers: " .. count(QF) .. " of " .. gear) end
  for _, id in ipairs(rows("questId")) do
    local ok = false
    for _, r in ipairs(DB.GetQuest(id).rewards) do local it = DB.GetItem(r.id) if it and it.slot == 17 and DB.ItemUsableBy(it.class, it.subclass, it.classMask, 1, 10) then ok = true end end
    if not ok then fail("a two-hander for a warrior: " .. id) end
  end
  if QF.tags[1].filter.label() ~= "Reward: Two-handed" then fail("the reward's tag: " .. QF.tags[1].filter.label()) end
  choose(QF.reward, "Any reward")
  -- reputation
  choose(QF.rep, "Timbermaw Hold")
  if count(QF) == 0 then fail("Timbermaw quests") end
  for _, id in ipairs(rows("questId")) do
    local up = false
    for _, r in ipairs(DB.GetQuest(id).rep) do if r.faction == 576 and r.value > 0 then up = true end end
    if not up then fail("raises Timbermaw Hold: " .. id) end
  end
  QF.clear._scripts.OnClick(QF.clear)

  -- a Forever quest without rewards in the data: read at its giver, they show, and its NPC and item know it
  local newId
  for id, row in pairs(WoogleData.quests) do if row[18] == 2 and not row[15] and (not newId or id < newId) then newId = id end end
  UI.OpenQuests(tostring(newId))
  local unknown = false
  for _, r in ipairs(F.questGrid.panels.rew.rows) do if r._shown and strip(r.left._text):find("^Items not in any open data yet") then unknown = true end end
  if not unknown then fail("says the item rewards aren't known") end
  if not R.RecordQuest({ id = newId, role = "start", source = "n:448", rewards = { { choice = true, id = 2589, n = 3 }, { choice = false, id = 159, n = 5 } }, money = 250 }) then fail("recorded") end
  UI.OpenQuests(tostring(newId))
  local P = F.questGrid.panels.rew
  if not strip(P.title._text):find("as you saw them") or not strip(P.rows[1].left._text):find("^Linen Cloth") then fail("recorded rewards show: " .. strip(P.title._text)) end
  -- one the data doesn't know at all: found by name and id, opens with what was seen
  R.RecordQuest({ id = 999001, name = "The Unwritten Errand", role = "start", source = "n:448", level = 9, pos = { uiMap = 1429, x = 40, y = 60 }, rewards = {} })
  UI.OpenQuests("unwritten errand")
  if not strip(F.header.name._text):find("^The Unwritten Errand") then fail("a quest only you have seen: " .. strip(F.header.name._text)) end
  if not strip(P.rows[1].left._text):find("^No items or gold") then fail("no rewards seen: " .. strip(P.rows[1].left._text)) end
  hover(visibleRows(F.results)[1])
  UI.OpenNpcs("448")
  clickTab("quests")
  local found = false
  for _, r in ipairs(visibleRows(F.sources)) do if strip(r.left._text):find("The Unwritten Errand") then found = true end end
  if not found then fail("the NPC's quests list it") end

  -- the quest window's events: offered (items still loading, then loaded), handed in elsewhere;
  -- a quest a player shares has no giver, and a Classic quest is left alone
  do
    local fire = Woogle.Recorder.eventFrame._scripts.OnEvent
    local function ev(name) fire(nil, name) end
    local quest, guid, loaded = 999002, "Creature-0-1-2-3-448-00001", false
    GetQuestID = function() return quest end
    GetTitleText = function() return "A Late Delivery" end
    UnitGUID = function() return guid end
    UnitExists = function(u) return u == "npc" end
    UnitName = function() return "Hogger" end
    GetNumQuestChoices = function() return 1 end
    GetNumQuestRewards = function() return 1 end
    GetQuestItemInfo = function(kind) if loaded then return "x", 1, kind == "choice" and 1 or 4, 1, true, kind == "choice" and 2589 or 159 end end
    GetQuestItemLink = function() end
    GetRewardMoney = function() return 150 end
    ev("QUEST_DETAIL")
    local q = R.GetQuest(999002)
    if not q or q.n ~= "A Late Delivery" or q.s[1] ~= "n:448" or q.r ~= nil or q.m ~= 150 then fail("offered: giver and money, no half list of items") end
    loaded = true
    ev("QUEST_ITEM_UPDATE")
    if q.r ~= "c:2589:1;i:159:4" then fail("items once loaded: " .. tostring(q.r)) end
    -- a reward Woogle's data doesn't have keeps its name and quality
    GetQuestItemInfo = function(kind) return kind == "choice" and "Shoni's Spare Gear" or "x", 1, 1, 3, true, kind == "choice" and 999301 or 159 end
    ev("QUEST_ITEM_UPDATE")
    local named = R.GetItem(999301)
    if not named or named[1] ~= "Shoni's Spare Gear" or named[2] ~= 3 then fail("a new reward's name is kept") end
    -- one recorded before names were kept: the game is asked, and may have to load it first
    do
      local known, asked = false, 0
      local realItem = C_Item
      C_Item = { GetItemInfo = function(id) if id == 999302 and known then return "Polished Gear", nil, 2 end end,
                 RequestLoadItemDataByID = function() asked = asked + 1 end }
      if Woogle.MyData.Name("item", 999302) ~= "Item #999302" or asked ~= 1 then fail("not known yet: the game is asked to load it") end
      Woogle.MyData.Name("item", 999302)
      if asked ~= 1 then fail("asked once") end
      known = true
      R.eventFrame._scripts.OnEvent(nil, "GET_ITEM_INFO_RECEIVED", 999302, true)
      if Woogle.MyData.Name("item", 999302) ~= "Polished Gear" then fail("named once it loads") end
      C_Item = realItem
      R.Forget("item", 999301) R.Forget("item", 999302)
    end
    GetQuestItemInfo = function(kind) return "x", 1, kind == "choice" and 1 or 4, 1, true, kind == "choice" and 2589 or 159 end
    ev("QUEST_ITEM_UPDATE")
    ev("QUEST_FINISHED")
    GetNumQuestChoices = function() return 0 end
    ev("QUEST_ITEM_UPDATE") -- the window is closed: nothing to read
    if q.r ~= "c:2589:1;i:159:4" then fail("closed: not read again") end
    GetNumQuestChoices = function() return 1 end
    guid = "GameObject-0-1-2-3-68-00001"
    ev("QUEST_PROGRESS")
    if not q.e or q.e[1] ~= "o:68" then fail("handed in at a poster") end
    ev("QUEST_COMPLETE")
    if #q.e ~= 1 or #q.s ~= 1 then fail("each once") end
    ev("QUEST_FINISHED")
    quest, guid = 999003, "Player-1-00000001"
    ev("QUEST_DETAIL")
    if not R.GetQuest(999003) or R.GetQuest(999003).s then fail("shared by a player: no giver") end
    ev("QUEST_FINISHED")
    for id, row in pairs(WoogleData.quests) do if (row[18] or 0) == 0 then quest = id break end end
    guid = "Creature-0-1-2-3-197-00001"
    ev("QUEST_DETAIL")
    if not R.GetQuest(quest) then fail("a Classic quest is recorded too") end
    ev("QUEST_FINISHED")
    R.SetEnabled(false)
    quest = 999004
    ev("QUEST_DETAIL")
    if R.GetQuest(999004) then fail("the recorder is off") end
    R.SetEnabled(true)
    ev("QUEST_FINISHED")
    if #DB.QuestsForItem(159) == 0 or not DB.GetItem(159).hasQuests then fail("the reward's item lists the quest") end
    GetQuestID, GetTitleText, GetNumQuestChoices, GetNumQuestRewards, GetQuestItemInfo, GetQuestItemLink, GetRewardMoney = nil, nil, nil, nil, nil, nil, nil
    UnitGUID, UnitExists, UnitName = nil, nil, nil
  end

  -- items: the next levels, and kinds that aren't gear
  view("items")
  local IF = F.itemFilters
  choose(IF.slot, "Potions")
  if #rows("item") < 10 then fail("potions: " .. #rows("item")) end
  for _, it in ipairs(rows("item")) do if it.class ~= 0 or it.subclass ~= 1 then fail("only potions: " .. it.name) end end
  choose(IF.level, "Next 5 levels")
  if #rows("item") == 0 then fail("potions for 11 to 15") end
  for _, it in ipairs(rows("item")) do if it.requiredLevel < 11 or it.requiredLevel > 15 then fail("11 to 15: " .. it.name .. " " .. it.requiredLevel) end end
  if WoogleDB.ui.itemLevel ~= "next5" or WoogleDB.ui.itemMyLevel ~= nil then fail("the level window is saved") end
  IF.clear._scripts.OnClick(IF.clear)

  -- spells: a warrior of 10 who has learned one spell from the trainer; Tailoring 60
  local mine
  for _, sp in ipairs(DB.GetSpells()) do if sp.kind == "class" and sp.classId == 1 and (sp.level or 99) <= 10 and (not mine or sp.id < mine) then mine = sp.id end end
  IsPlayerSpell = function(id) return id == mine end
  GetProfessions = function() return 1, nil, nil, nil, nil end
  GetProfessionInfo = function() return "Tailoring", 1, 60, 75, 1, 1, 197 end
  view("spells")
  local SF = F.spellFilters
  choose(SF.known, "Already learned")
  if count(SF) ~= 1 or rows("viewId")[1] ~= mine then fail("already learned: " .. count(SF)) end
  choose(SF.known, "Learnable now")
  local now = count(SF)
  if now < 5 then fail("learnable now: " .. now) end
  for _, id in ipairs(rows("viewId")) do
    local sp = DB.GetSpell(id)
    if id == mine or (sp.level or 0) > 10 or (sp.kind == "class" and sp.classId ~= 1)
      or (sp.kind == "profession" and (sp.skillLine ~= 197 or (sp.skillValue or sp.learnAt or 0) > 60)) then fail("learnable now: " .. sp.name) end
  end
  choose(SF.known, "Not learned yet")
  if count(SF) <= now then fail("not learned yet: " .. count(SF)) end
  SF.clear._scripts.OnClick(SF.clear)
  IsPlayerSpell, GetProfessions, GetProfessionInfo, C_QuestLog, UnitLevel, UnitClass = nil, nil, nil, nil, nil, nil
  DB.CurrentZoneKey = realHere
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 49. My Data: everything recorded, in one list; items, quests and NPCs have pages of their own; the
-- overview, what Woogle's data lacks, and forgetting one thing
do
  local DB, MD = Woogle.DB, Woogle.MyData
  local LF = F.lootFilters
  local function choose(dd, label)
    for _ = 1, 160 do if strip(dd._text) == label then return end dd._scripts.OnClick(dd) end
    fail("filter never reads " .. label .. ": " .. strip(dd._text))
  end
  local function srcs() local out = {} for _, r in ipairs(visibleRows(F.results)) do out[#out + 1] = r.src end return out end
  local function has(kind, id) for _, e in ipairs(MD.Search("", { kind = kind })) do if e.id == id then return e end end end
  local function rowsText() local out = {} for _, r in ipairs(visibleRows(F.sources)) do out[#out + 1] = strip(r.left._text) .. " | " .. strip(r.mid._text) .. " | " .. strip(r.right._text) end return out end
  time = function() return 1797000000 end
  R.Reset()
  local g = 0
  local function loot(npc, items, t)
    g = g + 1
    local slots = {}
    for _, it in ipairs(items) do slots[#slots + 1] = { itemId = it[1], name = it[2], quality = 1, sources = { { guid = "Creature-0-1-2-3-" .. npc .. "-" .. g, qty = it[3] or 1 } } } end
    R.Record({ slots = slots, pos = { uiMap = 1429, x = 40, y = 60 } })
  end
  loot(448, { { 2589, "Linen Cloth", 2 } }) loot(448, { { 117, "Tough Jerky" } }) loot(40, { { 2589, "Linen Cloth" }, { 888001, "Odd Trinket" } })
  R.RecordMerchant({ npcId = 66, name = "Tharynn Bouden", full = true, items = { { itemId = 2320, name = "Coarse Thread", price = 10, stack = 1, numAvailable = -1 } } })
  R.RecordQuest({ id = 7, role = "start", source = "n:197", rewards = { { choice = true, id = 2589, n = 3 } }, money = 25, xp = 170, playerLevel = 2 })
  R.RecordQuest({ id = 7, role = "end", source = "n:448" })
  R.See("n", 299) -- walked past a wolf
  R.See("n", 448, 1797000000 + 9000)

  -- the overview: how much of each; a line shows just that
  F.viewButtons[2]._scripts.OnClick(F.viewButtons[2])
  UI.mineShow({ key = "all" })
  setSearch("")
  F.viewButtons[2]._scripts.OnClick(F.viewButtons[2]) -- again: back to the overview
  if not F.empty._shown or strip(F.empty.title._text) ~= "My Data" then fail("My Data starts with its overview") end
  local want = { ["NPCs"] = 4, ["Looted mobs"] = 2, ["Items"] = 4, ["Quests"] = 1, ["Nodes & chests"] = 0, ["Vendors"] = 1, ["Fishing"] = 0, ["Not in Woogle's data"] = 1 }
  local lines = 0
  for _, b in ipairs(F.empty.rows) do
    if b._shown then
      lines = lines + 1
      if tonumber(strip(b.context._text)) ~= want[strip(b.left._text)] then fail("overview: " .. strip(b.left._text) .. " " .. strip(b.context._text)) end
    end
  end
  if lines ~= 8 then fail("overview lines: " .. lines) end
  -- All activity: everything, what you only walked past too; what you came across last is on top
  local s = srcs()
  if #s ~= 9 or not strip(LF.count._text):find("^9 records") then fail("all activity: " .. #s .. " / " .. strip(LF.count._text)) end
  if s[1].id ~= 448 then fail("seen again: Hogger on top, got " .. s[1].name) end
  -- hovering one while the window is open brings it into the list by itself
  R.See("n", 113, 1797000000 + 20000)
  UI.mineTick()
  if #srcs() ~= 10 or srcs()[1].id ~= 113 then fail("a new NPC joins the open list") end
  -- looted mobs go by when you looted them, not by when you saw them
  for _, e in ipairs(MD.Search("", { kind = "mob" })) do if e.when ~= e.t then fail("looted mobs by loot time") end end
  R.Forget("npc", 113)
  UI.mineTick()
  -- back and forth between two, seconds apart: the one under the mouse last is on top; its nameplate
  -- showing again doesn't count within five minutes
  do
    local fire, at, guid = R.eventFrame._scripts.OnEvent, 1797000000 + 30000, nil
    local realTime, realGetTime = time, GetTime
    time, GetTime = function() return at end, function() return at end
    UnitGUID = function() return "Creature-0-1-2-3-" .. guid .. "-1" end
    local function point(id, event, unit) at, guid = at + 3, id fire(nil, event or "UPDATE_MOUSEOVER_UNIT", unit) UI.mineTick() return srcs()[1].id end
    if point(113) ~= 113 or point(299) ~= 299 or point(113) ~= 113 or point(299) ~= 299 then fail("hovering back moves it to the top: " .. srcs()[1].name) end
    if point(113, "PLAYER_TARGET_CHANGED") ~= 113 then fail("targeting counts too") end
    if point(299, "NAME_PLATE_UNIT_ADDED", "nameplate1") ~= 113 then fail("a nameplate flickering doesn't") end
    at = at + 400
    if point(299, "NAME_PLATE_UNIT_ADDED", "nameplate1") ~= 299 then fail("a nameplate after a while does") end
    time, GetTime, UnitGUID = realTime, realGetTime, nil
    R.Forget("npc", 113)
    UI.mineTick()
  end
  setSearch("wolf")
  if not srcs()[1] then fail("a search finds an NPC you only saw") end
  setSearch("odd trinket")
  if #srcs() ~= 1 or srcs()[1].kind ~= "item" or not F.header._shown then fail("a search finds an item, and one match opens") end
  setSearch("")

  -- an item's page: where you got it with your rate, the quest that gives it; its rows open pages here
  for _, b in ipairs(F.empty.rows) do if b.total and b.total.key == "item" then b._scripts.OnClick(b) end end
  if strip(LF.kind._text) ~= "Items" or #srcs() ~= 4 then fail("the Items line lists items: " .. strip(LF.kind._text) .. " " .. #srcs()) end
  for _, r in ipairs(visibleRows(F.results)) do if r.src.id == 2589 then hover(r) click(r) break end end
  if not strip(F.header.name._text):find("^Linen Cloth") or not strip(F.header.info._text):find("got 2 times from 2 sources", 1, true) then fail("an item's heading: " .. strip(F.header.info._text)) end
  clickTab("dfrom")
  local t = rowsText()
  if #t ~= 2 or not t[1]:find("1 / 1 | 100%%") or not t[2]:find("^Hogger") or not t[2]:find("1 / 2 | 50%%") then fail("where you got it: " .. table.concat(t, " // ")) end
  hover(visibleRows(F.sources)[2])
  clickTab("dquest")
  if not rowsText()[1]:find("^Kobold Camp Cleanup") then fail("its quest: " .. tostring(rowsText()[1])) end
  click(visibleRows(F.sources)[1])
  -- the quest's page: only what was recorded; the giver opens; right-click the heading for the full page
  if not strip(F.header.name._text):find("^Kobold Camp Cleanup") then fail("the quest's page: " .. strip(F.header.name._text)) end
  t = rowsText()
  if #t ~= 3 or not t[1]:find("^Linen Cloth") or not t[2]:find("^Experience") or not t[2]:find("170$") then fail("what it gave: " .. table.concat(t, " // ")) end
  clickTab("dgiv")
  t = rowsText()
  if #t ~= 2 or not t[2]:find("^Hogger") then fail("who gave and took it: " .. table.concat(t, " // ")) end
  F.back._scripts.OnClick(F.back)
  if not strip(F.header.name._text):find("^Linen Cloth") then fail("Back to the item") end
  F.header._scripts.OnClick(F.header, "RightButton")
  if not F.itemFilters._shown then fail("right-click: the Items view") end
  F.back._scripts.OnClick(F.back)

  -- an NPC you only saw; when first and last
  choose(LF.kind, "NPCs")
  if #srcs() ~= 4 then fail("every NPC: " .. #srcs()) end
  for _, r in ipairs(visibleRows(F.results)) do if r.src.id == 299 then click(r) break end end
  if not strip(F.header.info._text):find("first seen 2026%-12") or not strip(F.sourceNote._text):find("not looted it") then fail("only seen: " .. strip(F.header.info._text) .. " / " .. strip(F.sourceNote._text)) end
  -- only what Woogle's data lacks
  choose(LF.kind, "All activity")
  LF.new:SetChecked(true) LF.new._scripts.OnClick(LF.new)
  if #srcs() ~= 1 or srcs()[1].id ~= 888001 or not strip(visibleRows(F.results)[1].left._text):find("%*") then fail("not in Woogle's data: " .. #srcs()) end
  LF.clear._scripts.OnClick(LF.clear)

  -- forgetting one thing, and only that
  UI.forget("npc", 40)
  if has("npc", 40) or R.HasSourceData("drops", 40) or not has("npc", 448) then fail("forget an NPC") end
  if has("item", 2589).got ~= 1 then fail("an item keeps its other sources: " .. has("item", 2589).got) end
  UI.forget("item", 117)
  if has("item", 117) or R.GetLooted("drops", 448) ~= 2 then fail("forget an item: the corpses stay counted") end
  UI.forget("quest", 7)
  if has("quest", 7) or R.GetQuest(7) then fail("forget a quest") end

  -- the log's first day kept minutes: read as before
  do
    local store = { rec = { seen = { n = { [448] = 2541 * 1e8 + 3659220 }, i = {} } } }
    local saved = WoogleDB
    R.Init(store)
    local f, l = R.SeenAt("n", 448)
    if f ~= 1577836800 + 2541 * 86400 or l ~= 1577836800 + 3659220 * 60 then fail("old log times: " .. f .. " " .. l) end
    R.Init(store)
    if select(2, R.SeenAt("n", 448)) ~= l then fail("converted once") end
    R.Init(saved)
  end
  -- the log: first seen stays, last moves on; what you carry is noted once, quietly
  local first, last = R.SeenAt("n", 448)
  if last - first < 9000 or last > 1797000000 + 9000 then fail("first and last: " .. tostring(first) .. " " .. tostring(last)) end
  C_Container = { GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end, GetContainerItemID = function(_, slot) return slot == 1 and 2589 or 159 end }
  local before = R.ListItems()
  R.noteCarried()
  if #R.ListItems() ~= #before + 1 or not has("item", 159) then fail("an item in your bags joins the list") end
  local n = R.version
  R.noteCarried()
  if R.version ~= n then fail("carrying it changes nothing") end
  C_Container = nil
  Woogle.Options.Set("recordSeen", false)
  if R.See("n", 1) or has("npc", 1) then fail("the log can be turned off") end
  Woogle.Options.Set("recordSeen", true)
  SlashCmdList.WOOGLE("data hogger")
  if not LF._shown or not strip(F.header.name._text):find("^Hogger") then fail("/woogle data <name>") end
  time = nil
  F.viewButtons[1]._scripts.OnClick(F.viewButtons[1])
end

-- 8. empty recorder message
R.Reset()
UI.OpenLoot("")
if not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("Nothing recorded yet") then fail("empty message") end
print("ui scenario passed")
`;
run(scenario, "scenario");
run(`if #__strayGlobals > 0 then error("stray globals set by the addon: " .. table.concat(__strayGlobals, ", ")) end`, "globals check");
console.log("test-ui: OK");
