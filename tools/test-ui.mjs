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
Methods.SetWidth = function(self, w) self._w = w end
Methods.IsMouseOver = function() return false end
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
__cursorX = 0
GetCursorPosition = function() return __cursorX, 0 end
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
for (const f of files) {
  const src = fs.readFileSync(f, "utf8");
  check(src, "@" + path.relative(root, f));
  lua.lua_pushstring(L, to_luastring("Woogle"));
  lua.lua_getglobal(L, to_luastring("__ns"));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) throw new Error(`runtime in ${path.relative(root, f)}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}
console.log(`loaded ${files.length} files with mock frames`);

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

-- 1. My Loot view, empty search lists every looted source by corpses
UI.OpenLoot("")
F = WoogleFrame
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

-- 9. Quests view: one Details list in sections, no tabs or column headers
local function tab(kind) for _, t in ipairs(F.tabs) do if t.kind == kind and t._shown then return t end end end
local function clickTab(kind) local t = tab(kind) if not t then fail("tab " .. kind .. " not shown") end t._scripts.OnClick(t) end
local function rowText(r) return strip(r.left._text) .. " | " .. strip(r.lvl._text) .. " | " .. strip(r.mid._text) .. " | " .. strip(r.right._text) end
local function rowTexts() local out = {} for _, r in ipairs(visibleRows(F.sources)) do out[#out + 1] = rowText(r) end return out end
-- a tall list so every section is on screen
F.sourcesPanel._h = 1600
F.sourcesPanel._scripts.OnSizeChanged(F.sourcesPanel)
-- { [sectionKey] = { header = row, rows = { row, ... } } }
local function details()
  local out, cur = {}, nil
  for _, r in ipairs(visibleRows(F.sources)) do
    if r.entry.isSection then cur = r.entry.section out[cur] = { header = r, rows = {} }
    elseif cur then table.insert(out[cur].rows, r) end
  end
  return out
end
local function texts(sec) local out = {} for _, r in ipairs(sec and sec.rows or {}) do out[#out + 1] = rowText(r) end return out end
UI.OpenQuests("176")
if strip(F.header.name._text) ~= 'WANTED: "Hogger"' then fail("quest header " .. strip(F.header.name._text)) end
local info = strip(F.header.info._text)
if not info:find("Level 11") or not info:find("Alliance") or not info:find("Elwynn Forest") then fail("quest info " .. info) end
for _, t in ipairs(F.tabs) do if t._shown then fail("no tabs in the Quests view, got " .. t.kind) end end
for _, h in ipairs(F.columns) do if h._shown then fail("no column headers in quest Details, got " .. h.key) end end
if F.nameFilter._shown then fail("no name filter in quest Details") end
if not F.questText._shown or not strip(F.questText._text):find("Hogger") then fail("quest text under the header: " .. strip(F.questText._text)) end
local d = details()
local t = texts(d.obj)
if #t ~= 1 or not t[1]:find("Huge Gnoll Claw") or not t[1]:find("x1$") or not t[1]:find("dropped by 1 mob") then fail("objectives: " .. table.concat(t, " / ")) end
if not rowText(d.obj.header):find("OBJECTIVES | Lvl | Where | Need") then fail("objectives section labels: " .. rowText(d.obj.header)) end
t = texts(d.giv)
if #t ~= 3 or not t[1]:find("Wanted Poster | Start") or not t[3]:find("Marshal Dughan | End") then fail("givers: " .. table.concat(t, " / ")) end
t = texts(d.rew)
if #t ~= 4 or not t[1]:find("Footman Tunic | Choice") or not t[4]:find("Stormwind | Reputation |  | %+250") then fail("rewards: " .. table.concat(t, " / ")) end
if not strip(d.rew.header.left._text):find("Classic data") then fail("reward section notes Classic data") end
if d.chain then fail("Hogger is not in a chain") end
-- sections fold and stay folded
click(d.giv.header)
d = details()
if #d.giv.rows ~= 0 or not strip(d.giv.header.left._text):find("%[%+%] GIVERS %(3%)") or not WoogleDB.ui.questCollapsed.giv then fail("folding Givers") end
hover(d.giv.header)
UI.OpenQuests("2")
if #details().giv.rows ~= 0 then fail("a folded section stays folded on the next quest") end
UI.OpenQuests("176")
click(details().giv.header)
if #details().giv.rows ~= 3 or WoogleDB.ui.questCollapsed.giv then fail("unfolding Givers") end

-- 10. reward -> Items view and back; objective item -> its Quests tab -> back to the quest
click(details().rew.rows[1])
if strip(F.header.name._text) ~= "Footman Tunic" then fail("reward click should open the item, got " .. strip(F.header.name._text)) end
if F.questText._shown then fail("quest text hidden in the Items view") end
for _, h in ipairs(F.columns) do if h.key ~= "req" and not h._shown then fail("column headers back in the Items view: " .. h.key) end end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= 'WANTED: "Hogger"' then fail("back should return to Hogger") end
click(details().obj.rows[1])
if strip(F.header.name._text) ~= "Huge Gnoll Claw" then fail("objective item click") end
clickTab("quests")
t = rowTexts()
if #t ~= 1 or not t[1]:find('WANTED: "Hogger" | 11 | Elwynn Forest | needed') then fail("item quests tab: " .. table.concat(t, " / ")) end
click(visibleRows(F.sources)[1])
if strip(F.header.name._text) ~= 'WANTED: "Hogger"' then fail("item quests row should open the quest") end
F.back._scripts.OnClick(F.back)
if strip(F.header.name._text) ~= "Huge Gnoll Claw" then fail("back to the claw") end

-- 11. chain links: everything the old Chain tab listed is still reachable
UI.OpenQuests("2")
d = details()
local hunt, ashen
for _, key in ipairs({ "chain", "links", "before" }) do
  for _, r in ipairs(d[key] and d[key].rows or {}) do
    local txt = strip(r.left._text)
    if txt:find("The Hunt Completed") then hunt = r end
    if txt:find("The Ashenvale Hunt") then ashen = r end
  end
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
if #t ~= 1 or not t[1]:find("Not in any open data yet") then fail("forever reward note: " .. table.concat(t, " / ")) end
click(details().rew.rows[1]) -- info rows do nothing
if not strip(F.header.name._text):find("An Ancient Grudge") then fail("info row click must not navigate") end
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
click(visibleRows(F.sources)[1])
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

-- 14. merchant recording shows in My Loot (Sells) and in Sold by
R.RecordMerchant({ npcId = 66, name = "Tharynn Bouden", full = true, items = {
  { itemId = 2320, price = 12, numAvailable = -1 }, { itemId = 6270, price = 200, numAvailable = 1 } } })
UI.OpenLoot("tharynn")
res = visibleRows(F.results)
if #res ~= 1 or strip(res[1].right._text) ~= "sells 2" then fail("vendor in My Loot results: " .. (res[1] and strip(res[1].right._text) or "none")) end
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
__cursorX = 20 + 8 + 350 -- frame left 0 + padding + half gap + desired width
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 350 or WoogleDB.window.sidebar ~= 350 or F.search._w ~= 316 then fail("drag to 350: panel " .. tostring(F.resultsPanel._w) .. " saved " .. tostring(WoogleDB.window.sidebar)) end
div._scripts.OnMouseDown(div)
__cursorX = 5000
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 1000 - 20 - 20 - 16 - 440 then fail("drag is clamped to leave room for details: " .. tostring(F.resultsPanel._w)) end
div._scripts.OnMouseDown(div)
__cursorX = 10
div._scripts.OnUpdate(div)
div._scripts.OnMouseUp(div)
if F.resultsPanel._w ~= 180 then fail("drag is clamped to the minimum: " .. tostring(F.resultsPanel._w)) end
div._scripts.OnDoubleClick(div)
if F.resultsPanel._w ~= 270 then fail("double-click resets: " .. tostring(F.resultsPanel._w)) end
F._w = 560
F._scripts.OnSizeChanged(F)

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

-- 20. Chain section: every step of the Defias chain, the open quest highlighted, side quests indented
UI.OpenQuests("135")
d = details()
if not d.chain or not strip(d.chain.header.left._text):find("CHAIN %(7 steps%)") then fail("chain section header") end
local steps, current, side = {}, nil, 0
for _, r in ipairs(d.chain.rows) do
  local name, step = strip(r.left._text), strip(r.right._text)
  if step:match("^%d+%a%a$") then steps[#steps + 1] = step end
  if name:find("^  > ") then current = name .. " | " .. step end
  if step == "side" then side = side + 1 end
end
if table.concat(steps, ",") ~= "1st,2nd,3rd,4th,5th,6th,7th" then fail("chain steps: " .. table.concat(steps, ",")) end
if current ~= "  > The Defias Brotherhood | 3rd" then fail("current step highlight: " .. tostring(current)) end
if side < 1 then fail("Red Silk Bandanas should show as a side quest") end
local seventh
for _, r in ipairs(d.chain.rows) do if strip(r.right._text) == "7th" then seventh = r end end
click(seventh)
if not strip(F.header.info._text):find("7th of 7") then fail("clicking 7th should open it: " .. strip(F.header.info._text)) end
local cur7
for _, r in ipairs(details().chain.rows) do if strip(r.left._text):find("^  > ") then cur7 = strip(r.right._text) end end
if cur7 ~= "7th" then fail("highlight should move to 7th, got " .. tostring(cur7)) end
F.back._scripts.OnClick(F.back)
if not strip(F.header.info._text):find("3rd of 7") then fail("back to the 3rd step") end
click(details().chain.header)
if details().chain and #details().chain.rows ~= 0 then fail("folding the chain") end
click(details().chain.header)

-- 21. Req column in quest Details; completed and in-log quests are marked
C_QuestLog = {
  IsQuestFlaggedCompleted = function(id) return id == 65 end,
  IsOnQuest = function(id) return id == 132 end,
}
UnitLevel = function() return 12 end
UI.OpenQuests("135")
d = details()
if strip(d.chain.header.req._text) ~= "Req" then fail("chain section labels the Req column") end
local byStep = {}
for _, r in ipairs(d.chain.rows) do byStep[strip(r.right._text)] = r end
local first, second, third = byStep["1st"], byStep["2nd"], byStep["3rd"]
if not first or not first.left._text:find("ReadyCheck%-Ready") then fail("completed step should carry the check mark: " .. tostring(first and first.left._text)) end
if not second or not second.left._text:find("ReadyCheck%-Waiting") then fail("in-log step should carry the waiting mark") end
if third.left._text:find("ReadyCheck") then fail("a step you have not started has no mark") end
if strip(first.req._text) ~= "14" or not first.req._text:find("ff5555") or not first.req._shown then fail("Req 14 in red for a level 12 character: " .. first.req._text) end
UnitLevel = function() return 20 end
UI.OpenQuests("135")
for _, r in ipairs(details().chain.rows) do if strip(r.right._text) == "1st" and r.req._text ~= "14" then fail("Req not red at level 20: " .. r.req._text) end end
UI.OpenQuests("65")
if not strip(F.header.info._text):find("completed") then fail("header shows completed: " .. strip(F.header.info._text)) end
UI.OpenQuests("132")
if not strip(F.header.info._text):find("in your log") then fail("header shows in your log") end
hover(visibleRows(F.results)[1])
UI.Open("coarse thread")
clickTab("vend")
local reqHeader
for _, h in ipairs(F.columns) do if h.key == "req" then reqHeader = h end end
if reqHeader._shown then fail("Req header hidden outside quest Details") end
if visibleRows(F.sources)[1].req._shown then fail("Req cells hidden outside quest Details") end
C_QuestLog, UnitLevel = nil, nil
F.sourcesPanel._h = 286
F.sourcesPanel._scripts.OnSizeChanged(F.sourcesPanel)

-- 8. empty recorder message
R.Reset()
UI.OpenLoot("")
if not F.resultsEmpty._shown or not strip(F.resultsEmpty._text):find("Nothing recorded yet") then fail("empty message") end
print("ui scenario passed")
`;
run(scenario, "scenario");
console.log("test-ui: OK");
