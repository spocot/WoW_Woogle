// Runs the addon's Lua (TOC order) inside the fengari Lua VM with a minimal WoW API stub,
// then exercises /woogle. Catches syntax errors and decoder bugs without launching the game.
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
Enum = { TooltipDataType = { Item = 0, Unit = 2 } }
C_Map = { GetMapInfo = function(id) return { name = "map" .. id } end }
UnitFactionGroup = function() return "Alliance" end
unpack = unpack or table.unpack
-- like the client: keeps empty fields and returns every part
strsplit = function(sep, s) local t = {} for p in string.gmatch(s .. sep, "(.-)" .. sep:gsub("%p", "%%%0")) do t[#t+1] = p end return unpack(t) end
local tooltipCalls = {}
TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) if kind == 2 then __unitTooltipFn = fn else __tooltipFn = fn end end }
function __runTooltip(itemId)
  local lines = {}
  local tt = { AddLine = function(self, t) lines[#lines+1] = t end, AddDoubleLine = function(self, l, r) lines[#lines+1] = l .. "  " .. r end }
  __tooltipFn(tt, { type = 0, id = itemId })
  return lines
end
-- a mob's tooltip: the lines Woogle adds for this GUID
function __runUnitTooltip(guid)
  local lines = {}
  local tt = { AddLine = function(self, t) lines[#lines+1] = t end, AddDoubleLine = function(self, l, r) lines[#lines+1] = l .. "  " .. r end }
  __unitTooltipFn(tt, { type = 2, guid = guid })
  return lines
end
`;
lua.lua_pushjsfunction(L, (L) => { chat.push(to_jsstring(lua.lua_tostring(L, 1))); return 0; });
lua.lua_setglobal(L, to_luastring("__chat"));
if (lauxlib.luaL_dostring(L, to_luastring(stub)) !== lua.LUA_OK) throw new Error("stub: " + to_jsstring(lua.lua_tostring(L, -1)));

// --- load files in TOC order, passing (addonName, ns) like the client does --------------
const toc = fs.readFileSync(path.join(root, "Woogle.toc"), "utf8").split(/\r?\n/).filter((l) => l && !l.startsWith("##") && !l.startsWith("#"));
const tocVersion = (fs.readFileSync(path.join(root, "Woogle.toc"), "utf8").match(/^## Version:\s*(\S+)/m) || [])[1];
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
  lua.lua_pushstring(L, to_luastring("Woogle"));
  lua.lua_getglobal(L, to_luastring("__ns"));
  if (lua.lua_pcall(L, 2, 0, 0) !== lua.LUA_OK) throw new Error(`runtime in ${path.relative(root, f)}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}
console.log(`loaded ${files.length} files in ${Date.now() - t0} ms`);
// WOOGLE_RUN=<file.lua> node test-lua.mjs: run that Lua once the addon is loaded (a quick look at
// lookups while developing; print() writes to the console), then stop without the tests
if (process.env.WOOGLE_RUN) {
  run(fs.readFileSync(process.env.WOOGLE_RUN, "utf8"));
  process.exit(0);
}

function run(code) {
  if (lauxlib.luaL_dostring(L, to_luastring(code)) !== lua.LUA_OK) throw new Error("run: " + to_jsstring(lua.lua_tostring(L, -1)));
}
function slash(q) {
  chat.length = 0;
  run(`SlashCmdList.WOOGLE(${JSON.stringify(q)})`);
  return chat.map((l) => l.replace(/\|c[0-9a-f]{8}/gi, "").replace(/\|r/g, ""));
}

const queries = process.argv.slice(2).length ? process.argv.slice(2) : ["stats", "linen cloth", "5191", "cruel", "Snapjaw", "copper ore", "lionheart helm", "|cffffffff|Hitem:2589::::::::1:::::::|h[Linen Cloth]|h|r", "zzzzzz"];
let failed = false;
for (const q of queries) {
  const t = Date.now();
  const out = slash(q);
  console.log(`\n/woogle ${q}   (${Date.now() - t} ms)\n  ` + out.join("\n  "));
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
run(`__tt = __runTooltip(159)`);
lua.lua_getglobal(L, to_luastring("__tt"));
const ttWater = [];
lua.lua_pushnil(L);
while (lua.lua_next(L, -2) !== 0) { ttWater.push(to_jsstring(lua.lua_tostring(L, -1)).replace(/\|c[0-9a-f]{8}/gi, "").replace(/\|r/g, "")); lua.lua_pop(L, 1); }
console.log("\ntooltip(159):\n  " + ttWater.join("\n  "));
if (!ttWater.some((l) => /Sold by/.test(l)) || !ttWater.some((l) => /\+\d+ more/.test(l))) failed = true;
// ---- options: what the tooltip shows
run(`
local O = Woogle.Options
local function check(cond, msg) if not cond then error("options test: " .. msg, 2) end end
local function lines(id, pattern)
  local n = 0
  for _, l in ipairs(__runTooltip(id)) do if l:find(pattern) then n = n + 1 end end
  return n
end
local function sources(id, header) -- source lines under a header ("  Name (Zone)  12%"), "more" lines excluded
  local n, inside = 0, false
  for _, l in ipairs(__runTooltip(id)) do
    if not l:find("^  ") then inside = l:find(header, 1, true) ~= nil
    elseif inside and not l:find("more:") then n = n + 1 end
  end
  return n
end
check(O.Get("tipDropLines") == 3 and O.Get("tooltip") == true, "defaults without saved options")
WoogleDB = {}
check(sources(2589, "Dropped by") == 3, "3 drop lines by default")
O.Set("tipDropLines", 6)
check(sources(2589, "Dropped by") == 6 and WoogleDB.options.tipDropLines == 6, "6 drop lines")
O.Set("tipDropLines", 3)
check(WoogleDB.options.tipDropLines == nil, "a default value is not stored")
O.Set("tipDrops", false)
check(lines(2589, "Dropped by") == 0, "Dropped by off")
O.Set("tipDrops", true)
O.Set("tipVendorLines", 4)
check(sources(159, "Sold by") == 4, "4 vendor lines")
O.Set("tipVendorLines", 2)
O.Set("tipVendors", false)
check(lines(159, "Sold by") == 0, "Sold by off")
O.Set("tipVendors", true)
check(lines(6358, "Fished") == 1, "Fished lines for a fish nothing drops or sells (Oily Blackmouth)")
O.Set("tipOther", false)
check(lines(6358, "Fished") == 0, "Fished lines off")
O.Set("tipOther", true)
check(lines(19223, "Only during Darkmoon Faire") == 1, "event line")
O.Set("tipEvent", false)
check(lines(19223, "Only during") == 0, "event line off")
O.Set("tipEvent", true)
O.Set("tooltipModifier", "shift")
local shift = false
IsShiftKeyDown = function() return shift end
check(#__runTooltip(2589) == 0, "nothing without Shift held")
shift = true
check(lines(2589, "Dropped by") == 1, "Shift held shows the lines")
IsShiftKeyDown = nil
O.Set("tooltipModifier", "none")
O.Set("tooltip", false)
check(#__runTooltip(2589) == 0, "tooltip lines off")
O.Set("tooltip", true)
check(next(WoogleDB.options) == nil, "back to defaults: nothing stored")
-- with a clock, an item's lines are built once and replayed on the tooltip's refreshes for 2 s
local now = 100
GetTime = function() return now end
local DB = Woogle.DB
local realGetItem, built = DB.GetItem, 0
DB.GetItem = function(...) built = built + 1 return realGetItem(...) end
local first = table.concat(__runTooltip(2589), "/")
check(built > 0 and first:find("Dropped by", 1, true), "lines built")
built = 0
now = 101.5
check(table.concat(__runTooltip(2589), "/") == first and built == 0, "refresh within 2 s: replayed, nothing built")
check(table.concat(__runTooltip(159), "/") ~= first and built > 0, "another item: its own lines")
built = 0
check(table.concat(__runTooltip(159), "/"):find("Sold by", 1, true) and built == 0, "the other item replayed in turn")
O.Set("tipVendors", false)
check(not table.concat(__runTooltip(159), "/"):find("Sold by", 1, true), "an option change shows at once")
O.Set("tipVendors", true)
built = 0
now = 104
__runTooltip(159)
check(built > 0, "built again after 2 s")
DB.GetItem, GetTime = realGetItem, nil
WoogleDB = nil
`);
// ---- the quest graph (DB.GetQuestGraph, UI/QuestGraph.lua's layout) on real quest groups
run(`
local DB, QG = Woogle.DB, Woogle.QuestGraph
local function check(cond, msg) if not cond then error("quest graph test: " .. msg, 2) end end
-- The Staff of the Mountain (Mount Hyjal): 24 linked quests, three branches converge on it
local g = DB.GetQuestGraph(90647)
check(#g.nodes == 24 and g.set[96321] and g.set[99670] and not g.truncated, "Hyjal group: " .. #g.nodes)
local rel = {}
for _, e in ipairs(g.edges) do rel[e.from .. ">" .. e.to] = e.rel end
check(rel["92317>90647"] == "all" and rel["92335>90647"] == "all" and rel["90647>92169"] == "req", "links into and out of the quest")
-- a layout: every quest placed once, links point down and run straight across or down
local function checkLayout(g, L, what)
  local count = 0
  for q in pairs(L.nodes) do count = count + 1 check(g.set[q], what .. ": a placed quest is in the graph") end
  check(count == #g.nodes, what .. ": every quest placed (" .. count .. " of " .. #g.nodes .. ")")
  local byLayer = {}
  for q, n in pairs(L.nodes) do
    check(n.x - n.w / 2 >= 0 and n.x + n.w / 2 <= L.width and n.y >= 0 and n.y + n.h <= L.height, what .. ": quest inside the canvas")
    if not n.inBlock then
      byLayer[n.layer] = byLayer[n.layer] or {}
      table.insert(byLayer[n.layer], n)
    end
  end
  for _, list in pairs(byLayer) do
    table.sort(list, function(a, b) return a.x < b.x end)
    for i = 2, #list do check(list[i].x - list[i].w / 2 >= list[i - 1].x + list[i - 1].w / 2, what .. ": quests in a layer don't overlap") end
  end
  -- blocks and stacks reach down over later layers: no quest box may sit inside one
  for _, b in ipairs(L.blocks) do
    for q, n in pairs(L.nodes) do
      if not n.inBlock then
        local apart = n.x + n.w / 2 <= b.x - b.w / 2 or n.x - n.w / 2 >= b.x + b.w / 2 or n.y + n.h <= b.y or n.y >= b.y + b.h
        check(apart, what .. ": quest " .. q .. " overlaps a block")
      end
    end
  end
  for _, e in ipairs(L.edges) do
    local p = e.pts
    check(#p >= 4, what .. ": a route")
    for i = 1, #p - 3, 2 do check(p[i] == p[i + 2] or p[i + 1] == p[i + 3], what .. ": straight segments") end
    local a, b = L.nodes[e.from], e.toBlock or L.nodes[e.to]
    if not e.back then check(b.y > a.y, what .. ": links point down") end
    check(p[#p] == b.y, what .. ": the arrow ends on the quest's top")
  end
end
local L = QG.Layout(g, function(q) local n, lv = DB.QuestBasics(q) return lv, n end)
checkLayout(g, L, "Hyjal")
check(L.nodes[90647].layer > L.nodes[92317].layer and L.nodes[90647].layer > L.nodes[92500].layer, "the quest sits below all it needs")
check(L.nodes[96321].layer == 0 and L.nodes[96131].x == L.nodes[96321].x, "a straight chain runs in a straight column")
-- Northshire's group (176 quests): Forever's The Great Outdoors unlocks a block of leaf quests
local t0 = os.clock()
local big = DB.GetQuestGraph(7)
local BL = QG.Layout(big, function(q) local n, lv = DB.QuestBasics(q) return lv, n end)
local took = os.clock() - t0
check(#big.nodes >= 150, "Northshire group: " .. #big.nodes)
checkLayout(big, BL, "Northshire")
local grid, stacks = nil, 0
for _, b in ipairs(BL.blocks) do
  if b.titled and #b.ids > QG.FAN_MAX then grid = b end
  if not b.titled then stacks = stacks + 1 check(b.cols == 1 and #b.ids >= 2 and #b.ids <= QG.FAN_MAX, "a stack: one column of 2 to FAN_MAX leaves") end
end
check(grid and stacks > 0, "a fan-out of leaf quests becomes a titled block, smaller groups stacks")
print(string.format("  quest graph: %d quests, %d layers, %d blocks, %.0fx%.0f px in %.0f ms", #big.nodes, BL.layers, #BL.blocks, BL.width, BL.height, took * 1000))
-- Naxxramas: Echoes of War unlocks 72 tier quests, one block
local nx = DB.GetQuestGraph(9033)
local NL = QG.Layout(nx, function(q) local n, lv = DB.QuestBasics(q) return lv, n end)
checkLayout(nx, NL, "Naxxramas")
local biggest = 0
for _, b in ipairs(NL.blocks) do biggest = math.max(biggest, #b.ids) end
check(biggest >= 70 and NL.width < 1200, "Naxxramas tier quests in one block, not one wide row: " .. biggest .. ", " .. NL.width .. " px")
-- hiding completed quests: arrows run on through them; the quest itself always stays
local hidden = { [92171] = true, [96321] = true, [96131] = true, [90647] = true }
local hg = QG.HideQuests(g, function(q) return hidden[q] end)
local hrel = {}
for _, e in ipairs(hg.edges) do hrel[e.from .. ">" .. e.to] = e.rel end
check(#hg.nodes == 21 and hg.hidden == 3 and hg.set[90647] and not hg.set[92171], "three hidden, the quest kept: " .. #hg.nodes)
check(hrel["93773>92500"] == "req" and not hrel["92171>92500"], "The Pact leads on to A Bit of the Sky past the hidden step")
check(hrel["92500>90647"] == "all", "links into the quest keep their kind")
checkLayout(hg, QG.Layout(hg), "Hyjal without completed")
-- quests an NPC or object is an objective of (the NPCs view's Quests tab, source tooltips)
local function has(list, q) for _, v in ipairs(list) do if v == q then return true end end return false end
check(has(DB.QuestsForNpc(6).objective, 7), "Kobold Vermin: kill objective of Kobold Camp Cleanup")
check(has(DB.QuestsForNpc(759).objective, 93429), "kill credit counts: Blood of My Blood")
check(has(DB.QuestsForObject(1721).objective, 498), "an object to use: The Rescue")
check(#DB.QuestsForNpc(197).objective == 0 and has(DB.QuestsForNpc(197).starts, 7), "Marshal McBride starts quests, is no objective")
-- a cycle in the data must not hang the layout: one link turns into a back link
local cyc = { nodes = { 1, 2, 3 }, set = { true, true, true }, edges = { { from = 1, to = 2, rel = "req" }, { from = 2, to = 3, rel = "req" }, { from = 3, to = 1, rel = "req" } } }
local CL = QG.Layout(cyc)
local backs = 0
for _, e in ipairs(CL.edges) do if e.back then backs = backs + 1 end end
check(backs == 1 and #CL.edges == 3, "a cycle: one back link")
-- filters: other faction and other classes are left out (and the walk does not pass through them)
UnitFactionGroup = function() return "Alliance" end
UnitClass = function() return "Warrior", "WARRIOR", 1 end
local fg = QG.Build(7, {})
local allSides = QG.Build(7, { bothSides = true, allClasses = true })
check(#fg.nodes < #allSides.nodes, "faction and class filters shrink the group: " .. #fg.nodes .. " of " .. #allSides.nodes)
for _, q in ipairs(fg.nodes) do
  local _, _, side, classes = DB.QuestBasics(q)
  check(side ~= 2 or q == 7, "no Horde quest for an Alliance player")
  check(classes == 0 or classes % 2 == 1, "no other class's quest for a warrior")
end
UnitFactionGroup, UnitClass = nil, nil
`);
// ---- the All search (Search.All, UI/SearchPage.lua's rows): everything at once
run(`
local S, SP = Woogle.Search, Woogle.SearchPage
local function check(cond, msg) if not cond then error("all search test: " .. msg, 2) end end
local r = S.All("hogger", { faction = "Alliance" })
check(r.top[1] and r.top[1].kind == "npc" and r.top[1].id == 448, "exact NPC name first: " .. tostring(r.top[1] and r.top[1].name))
check(r.top[2] and r.top[2].kind == "quest" and r.top[2].id == 176, "then the quest that contains it")
local w = S.All("westfall", { faction = "Alliance" })
check(w.top[1].kind == "zone" and w.top[1].name == "Westfall", "Westfall: the zone first")
local kinds = {}
for i = 1, 4 do kinds[w.top[i].kind] = true end
check(kinds.item and kinds.quest and kinds.npc, "equal scores mix the kinds in the top results")
check(#w.sections.item >= 3 and #w.sections.quest >= 3, "sections per kind")
local link = S.All("|cffffffff|Hitem:2589::::::::1:::::|h[Linen Cloth]|h|r")
check(#link.sections.item == 1 and link.sections.item[1].id == 2589 and #link.sections.quest == 0 and #link.sections.npc == 0, "an item link finds just the item")
local ql = S.All("quest:7")
check(#ql.top == 1 and ql.top[1].kind == "quest" and ql.top[1].id == 7, "quest:<id>")
check(#S.All("   ").top == 0 and #S.All("zzzqqxx").top == 0, "nothing for blank or unknown text")
-- the page's rows: top results, then sections without repeats, and Show all links
local rows = SP.Rows(w)
check(rows[1].header == "Top results" and rows[2].entry == w.top[1], "Top results first")
local seen, showAll, headers = {}, 0, 0
for _, row in ipairs(rows) do
  if row.entry then
    local key = row.entry.kind .. ":" .. tostring(row.entry.id)
    check(not seen[key], "no result twice: " .. key)
    seen[key] = true
  end
  if row.showAll then showAll = showAll + 1 end
  if row.header then headers = headers + 1 end
end
check(headers >= 4 and showAll >= 1, "a header per kind found, Show all where there is more")
check(SP.Rows(nil)[1].info and SP.Rows(S.All("zzzqqxx"))[1].info:find("Nothing found"), "hints when there is nothing to show")
`);
// ---- objects and spells (the Objects and Spells views): kinds, searches, trainers
run(`
local S, DB = Woogle.Search, Woogle.DB
local function check(cond, msg) if not cond then error("objects and spells test: " .. msg, 2) end end
-- an object's kind comes from what it holds
check(DB.ObjectKind(1618) == "herb" and DB.ObjectKind(1617) == "herb", "Peacebloom and Silverleaf are herbs")
check(DB.ObjectKind(1731) == "mining", "Copper Vein is a mining vein")
check(DB.ObjectKind(2843) == "chest", "Battered Chest is a chest")
check(DB.ObjectKind(68) == "quest", "Wanted Poster is a quest object: " .. tostring(DB.ObjectKind(68)))
local herbs = S.FindObjects("", nil, "herb")
check(#herbs > 20, "every herb, with an empty search: " .. #herbs)
for _, r in ipairs(herbs) do check(r.entry.kind == "herb", "only herbs: " .. r.name) end
local cv = S.FindObjects("copper vein", 10)
check(cv[1] and cv[1].name == "Copper Vein" and cv[1].score == 3, "an object by name")
check(#S.FindObjects("copper vein", 10, "herb") == 0, "the kind filters a name search")
check(#S.FindObjects("1731") == 1 and S.FindObjects("1731")[1].name == "Copper Vein", "an object by id")
local loot = DB.GetNpcLoot(1731, "objs")
local ore = false
for _, x in ipairs(loot) do if x.id == 2770 then ore = true end end
check(ore, "Copper Vein gives Copper Ore")
-- spells: trainer spells by class, recipes by profession
local fb = DB.GetSpell(143)
check(fb and fb.name == "Fireball" and fb.rank == "Rank 2" and fb.kind == "class" and fb.classId == 8 and fb.level == 6, "Fireball (Rank 2): mage, level 6")
check(DB.SpellCategory(fb) == "Mage" and (fb.cost or 0) > 0 and fb.trained, "a trainer spell's class and cost")
local silk = DB.GetSpell(3839)
check(silk and silk.recipe and silk.kind == "profession" and DB.SpellCategory(silk) == "Tailoring", "Bolt of Silk Cloth is a tailoring recipe")
local trainers = DB.SpellTrainers(3839)
check(#trainers >= 3, "tailoring trainers teach it: " .. #trainers)
for _, t in ipairs(trainers) do check(DB.GetTrainer(t.id).label == "Tailoring trainer" and t.cost >= 0, "a tailoring trainer") end
local ranks = S.FindSpells("fireball", 50)
check(#ranks >= 5 and ranks[1].name == "Fireball", "Fireball's ranks: " .. #ranks)
local last = 0
for _, r in ipairs(ranks) do
  if r.name == "Fireball" then
    check((r.entry.level or 0) >= last, "ranks in level order")
    last = r.entry.level or 0
  end
end
local mage = S.FindSpells("", nil, function(s) return s.kind == "class" and s.classId == 8 end)
check(#mage > 50, "every mage spell: " .. #mage)
check(S.FindSpells("|cff71d5ff|Hspell:143:0|h[Fireball]|h|r")[1].id == 143, "a spell link")
-- the All search has spells and objects
local a = S.All("peacebloom")
check(#a.sections.object >= 1 and a.sections.object[1].name == "Peacebloom" and #a.sections.item >= 1, "Peacebloom: the herb and the item")
local f = S.All("fireball")
check(#f.sections.spell >= 5, "Fireball: its ranks")
`);
// ---- quest experience and who can take a quest (Data/QuestXP.lua, Data/QuestLimits.lua)
run(`
local DB = Woogle.DB
local function check(cond, msg) if not cond then error("quest xp test: " .. msg, 2) end end
-- Kobold Camp Cleanup, level 2, 170: in full up to 7, then 80, 60, 40, 20 and 10%
-- (rounded as the client does: to 5 up to 100, 10 up to 500)
local want = { [1] = 170, [7] = 170, [8] = 140, [9] = 100, [10] = 70, [11] = 35, [12] = 15, [60] = 15 }
for level, xp in pairs(want) do
  local full, now, seen = DB.QuestXP(7, level)
  check(full == 170 and now == xp and seen == false, "at level " .. level .. ": " .. tostring(now))
end
check(select(2, DB.QuestXP(7)) == 170 and DB.QuestXP(999999) == nil, "no level: in full; unknown quest: nil")
-- seen in game at level 22: 290 of a level 16 quest pays 230, 270 of a level 15 one 160
check(select(2, DB.QuestXP(244, 22)) == 230 and select(2, DB.QuestXP(130, 22)) == 160 and DB.RoundXP(1612) == 1600 and DB.RoundXP(688) == 700, "rounded like the game")
check(DB.GetQuest(7).xp == 170 and #DB.GetQuest(7).raceNames == 0, "on the quest")
check(DB.GetQuest(26).raceNames[1] == "Tauren" and DB.GetQuest(27).raceNames[1] == "Night Elf", "A Lesson to Learn, one per race")
-- limits: each refuses only who it should
local row = WoogleData.questLimits
local function me(over)
  local t = { level = 60, side = nil, classId = nil, race = 6, status = function(id) return id == 783 and "done" or nil end, rep = function() return 42000 end, knows = function() return nil end }
  for k, v in pairs(over or {}) do t[k] = v end
  return t
end
local function can(id, over) return DB.QuestMatches(id, { available = me(over) }) end
local real = {}
local function limit(s) if real[1] == nil then real[1] = row[7] or false end row[7] = s end
limit("r:1,3,95")
check(not can(7) and can(7, { race = 95 }) and can(7, { race = 1 }), "races")
local noRace = me() noRace.race = nil
check(DB.QuestMatches(7, { available = noRace }), "race unknown: allowed")
limit("x:15,18")
check(can(7) and not can(7, { status = function(id) return id == 783 and "done" or id == 18 and "active" or nil end }), "ruled out by a quest in your log")
limit("m:47:9000")
check(can(7) and not can(7, { rep = function() return 8999 end }) and not can(7, { rep = function() return nil end })
  and can(7, { rep = function() return false end }), "reputation needed; not met: no; unknown: allowed")
limit("M:47:3000")
check(not can(7) and can(7, { rep = function() return 2999 end }) and can(7, { rep = function() return nil end }), "no longer offered at a reputation")
limit("l:39")
check(not can(7) and can(7, { level = 39 }), "highest level")
limit("s:33388")
check(can(7) and can(7, { knows = function() return true end }) and not can(7, { knows = function() return false end }), "a spell you must know")
limit("s:-33388")
check(not can(7, { knows = function() return true end }) and can(7, { knows = function() return false end }), "a spell you must not know")
row[7] = real[1] or nil
-- as you saw it: your own amount wins; seen from far above, only where the data has none
local saved = WoogleDB
local R = Woogle.Recorder
local store = {}
R.Init(store)
check(R.RecordQuest({ id = 7, role = "start", xp = 200, playerLevel = 3 }), "recorded")
local full, now, seen = DB.QuestXP(7, 3)
check(full == 200 and now == 200 and seen, "your own amount: " .. tostring(full))
store.rec.quests[7] = { x = 17, xl = 30 }
check(DB.QuestXP(7, 3) == 170, "a tenth seen at 30 doesn't replace 170")
R.RecordQuest({ id = 7, role = "start", xp = 10, playerLevel = 40 })
check(store.rec.quests[7].x == 17, "the most it gave is kept")
R.Init(saved or {})
WoogleDB = saved
`);
// ---- themes (UI/Theme.lua): presets, Custom as a copy, options on top of any theme
run(`
local T = Woogle.Theme
local function check(cond, msg) if not cond then error("theme test: " .. msg, 2) end end
local store = {}
local defaults = { theme = "classic", themeFont = "theme", themeFontScale = 1, themeOpacity = 1, themeButtons = "theme" }
local function get(k) if store[k] ~= nil then return store[k] end return defaults[k] end
local function set(k, v) store[k] = v end
for _, k in ipairs(T.ORDER) do
  local p = T.PRESETS[k]
  check(p.label and #p.bg == 3 and #p.accent == 3 and #p.text == 3 and #p.panel == 3 and #p.borderColor == 3 and #p.buttonColor == 3 and #p.line == 3
    and (p.border == "dialog" or p.border == "gold" or p.border == "thin" or p.border == "none") and (p.buttons == "classic" or p.buttons == "flat"), "preset " .. k .. " complete")
end
local t = T.Resolve(get)
check(t.border == "dialog" and t.buttons == "classic" and t.opacity == 1 and t.fontScale == 1 and t.font == "default", "Classic by default")
store.theme = "arcane"
check(T.Resolve(get).accent[1] == T.PRESETS.arcane.accent[1], "a preset")
store.themeButtons, store.themeOpacity, store.themeFont = "classic", 0.6, "morpheus"
t = T.Resolve(get)
check(t.buttons == "classic" and t.opacity == 0.6 and t.font == "morpheus" and t.border == "thin", "button look, opacity and font on top of a theme")
-- Custom: a copy of a preset, changed; the preset itself stays as it was
T.SetCustom("accent", { 0.1, 0.2, 0.3 }, get, set)
check(store.theme == "custom" and store.themeCustom.accent[2] == 0.2 and store.themeCustom.bg[1] == T.PRESETS.arcane.bg[1], "changing a colour on a preset starts Custom from it")
check(T.PRESETS.arcane.accent[2] ~= 0.2, "the preset is not changed")
T.SetCustom("border", "none", get, set)
check(store.themeCustom.border == "none" and store.themeCustom.accent[3] == 0.3, "Custom keeps its earlier changes")
T.StartCustom("horde", get, set)
check(store.themeCustom.bg[1] == T.PRESETS.horde.bg[1] and store.themeCustom.border == "dialog", "Start Custom from Horde replaces Custom")
store.themeCustom = { bg = { 0, 0, 0 } }
t = T.Resolve(get)
check(t.accent and t.panel and t.border == "dialog", "missing Custom fields come from Classic")
store.themeCustom = { panel = { 0.2, 0, 0 }, text = { 1, 1, 1 } }
t = T.Resolve(get)
check(math.abs(t.line[1] - 0.36) < 0.001 and math.abs(t.line[2] - 0.2) < 0.001 and store.themeCustom.line == nil, "a Custom without a line colour: one from its panels")
`);
// ---- your lists (Core/Lists.lua): create, add, goals, order, the tooltip line and /woogle add
run(`
local L, O = Woogle.Lists, Woogle.Options
local function check(cond, msg) if not cond then error("lists test: " .. msg, 2) end end
check(#L.All() == 0 and L.Create("x") == nil, "no store without the saved variables")
WoogleDB = {}
local changes = 0
L.OnChange(function() changes = changes + 1 end)
check(#L.All() == 0 and L.Active() == nil, "no lists at first")
local a = L.Create("  Westfall run  ")
check(a.name == "Westfall run" and L.Active().id == a.id, "trimmed name; the first list is active")
local b = L.Create("westfall RUN")
check(b.name == "westfall RUN 2", "names stay unique: " .. b.name)
local c = L.Create("")
check(c.name == "List 3", "an empty name: " .. c.name)
check(L.Add(a.id, "item", 2589) and select(2, L.Add(a.id, "item", 2589)) == false, "added once")
L.Add(a.id, "quest", 176) L.Add(a.id, "npc", 448) L.Add(b.id, "item", 2589)
check(not L.Add(a.id, "zone", 1) and not L.Add(999, "item", 1), "only items, quests, NPCs, objects and spells, on a list that exists")
check(L.Add(b.id, "object", 1731) and L.Add(b.id, "spell", 143) and L.Counts(b.id).object == 1 and L.Counts(b.id).spell == 1, "objects and spells go on lists")
L.Remove(b.id, "object", 1731) L.Remove(b.id, "spell", 143)
local cnt = L.Counts(a.id)
check(cnt.item == 1 and cnt.quest == 1 and cnt.npc == 1 and #L.Entries(a.id, "quest") == 1, "counts")
check(#L.Containing("item", 2589) == 2, "on two lists")
check(L.SetGoal(a.id, 2589, "20") and L.Find(a, "item", 2589).goal == 20, "goal")
GetItemCount = function(id, bank) return id == 2589 and (bank and 14 or 10) or 0 end
local text, met = L.Progress(L.Find(a, "item", 2589))
check(text == "14/20" and not met, "progress counts the bank: " .. text)
L.SetGoal(a.id, 2589, 0)
check(L.Find(a, "item", 2589).goal == nil and L.Progress(L.Find(a, "item", 2589)) == "14", "0 clears the goal")
L.SetGoal(a.id, 2589, 12)
check(select(2, L.Progress(L.Find(a, "item", 2589))), "goal met")
-- the tooltip line: each list, with the goal where there is one
local found
for _, l in ipairs(__runTooltip(2589)) do if l:find("On your list:") then found = l end end
check(found and found:find("Westfall run (14/12)", 1, true) and found:find("westfall RUN 2", 1, true), "tooltip line: " .. tostring(found))
O.Set("tipLists", false)
for _, l in ipairs(__runTooltip(2589)) do check(not l:find("On your list"), "tooltip line off") end
O.Set("tipLists", true)
-- order, active, rename, toggle, delete
check(L.Move(c.id, -1) and L.All()[2].id == c.id, "move up")
check(not L.Move(a.id, -1) and not L.Move(b.id, 1), "the ends don't move further")
L.SetActive(b.id)
check(L.Active().id == b.id, "active")
L.Rename(b.id, "Mats")
check(L.Get(b.id).name == "Mats" and L.Rename(b.id, "  ").name == "Mats", "renamed; a blank name keeps the old one")
check(L.Toggle(a.id, "quest", 176) == false and not L.Find(a, "quest", 176) and L.Toggle(a.id, "quest", 176) == true, "toggle")
L.Delete(b.id)
check(L.Active().id == L.All()[1].id and #L.All() == 2, "deleting the active list makes the first one active")
check(changes > 10, "listeners hear changes")
-- /woogle add: an item id, a quest link, an item name, onto the active list
SlashCmdList.WOOGLE("add 2592")
SlashCmdList.WOOGLE("add |cffffffff|Hquest:7:5|h[Kobold Camp Cleanup]|h|r")
SlashCmdList.WOOGLE("add thick-shelled clam")
local act = L.Active()
check(L.Find(act, "item", 2592) and L.Find(act, "quest", 7) and L.Find(act, "item", 5524), "/woogle add")
-- with no list yet, /woogle add makes one
WoogleDB = {}
SlashCmdList.WOOGLE("add 2589")
check(#L.All() == 1 and L.All()[1].name == "My list" and L.Find(L.All()[1], "item", 2589), "a first list for /woogle add")
SlashCmdList.WOOGLE("add |cff71d5ff|Hspell:143:0|h[Fireball]|h|r")
check(L.Find(L.All()[1], "spell", 143), "/woogle add <spell link>")
-- sharing: a list as text, and back
local src = L.All()[1]
L.SetGoal(src.id, 2589, 20)
L.Add(src.id, "quest", 176) L.Add(src.id, "npc", 448) L.Add(src.id, "object", 1731)
local code = L.Export(src.id)
check(code == "WOOGLE:1:i2589*20,s143,q176,n448,o1731:My list", "the share text: " .. tostring(code))
local copy, n = L.Import("some chat text " .. code)
check(copy and n == 5 and copy.name == "My list 2" and L.Find(copy, "item", 2589).goal == 20 and L.Find(copy, "object", 1731), "Import makes the list again")
check(L.Import("hello") == nil and select(2, L.Import("hello")):find("not a shared"), "Import: not a list")
check(L.Import("WOOGLE:9:i1:x") == nil and select(2, L.Import("WOOGLE:9:i1:x")):find("newer"), "Import: a newer format")
local odd = L.Import("WOOGLE:1:i5,zz,q,n7:Odd: name")
check(odd and odd.name == "Odd: name" and #odd.entries == 2, "Import skips what it can't read, keeps a name with colons")
-- tracking (UI/Tracker.lua's lines are pure)
check(#L.Tracked() == 0 and L.SetTracked(src.id, true) and #L.Tracked() == 1, "track a list")
local T = Woogle.Tracker
local opts = { count = function(id) return id == 2589 and 25 or 0 end,
               status = function(id) return id == 176 and "active" or nil end,
               known = function(id) return id == 143 end }
local lines = T.Lines(opts)
check(lines[1].header and lines[1].list == src and lines[1].total == 5 and lines[1].done == 2, "a header: 2 of 5 done (the goal met, a spell known)")
local byKind = {}
for _, line in ipairs(lines) do if line.kind then byKind[line.kind] = line end end
check(byKind.item.right:find("25/20") and byKind.item.done, "an item: have/goal, done")
check(byKind.quest.right:find("In log") and not byKind.quest.done, "a quest: its status")
check(byKind.spell.right:find("Learned") and byKind.npc.text == "Hogger" and byKind.object.text == "Copper Vein", "a spell learned, an NPC and an object")
opts.hideDone = true
check(#T.Lines(opts) == 4, "Hide completed leaves the done ones out: " .. #T.Lines(opts))
L.SetCollapsed(src.id, true)
check(#T.Lines(opts) == 1, "a folded list: its header only")
L.SetTracked(src.id, false)
check(#T.Lines(opts) == 0 and not src.collapsed, "untracked: nothing, and unfolded")
-- the map: what to pin for a list
local pins = L.MapTargets(src.id, { status = function(id) return id == 176 and "active" or nil end })
local kinds = {}
for _, p in ipairs(pins) do kinds[p.kind .. ":" .. p.id] = p end
check(kinds["npc:448"] and kinds["object:1731"], "NPCs and objects pin themselves")
local q = Woogle.DB.GetQuest(176)
check(kinds["npc:" .. q.ends.npcs[1]] and kinds["npc:" .. q.ends.npcs[1]].why[1]:find("turn in"), "a quest in your log: its turn-in")
check(#pins >= 5, "an item's best mob and a spell's trainer too: " .. #pins)
GetItemCount = nil
WoogleDB = nil
`);
// ---- sync: simulated players talking through a fake channel bus
run(`
local Sync = Woogle.Sync
local function check(cond, msg) if not cond then error("sync test: " .. msg, 2) end end
local clock = 1800000000
local bus, players = {}, {}
local function player(name, opts, version)
  local p = { name = name, opts = opts or {}, store = { peers = {} }, notes = {}, guild = true, merged = 0, sent = {} }
  p.rec = { drops = {}, skin = {}, pick = {}, objs = {}, fish = {}, vend = {}, names = {}, items = {}, pos = {}, opos = {} }
  p.node = Sync.NewNode({
    rec = function() return p.rec end, store = function() return p.store end,
    opt = function(k) local v = p.opts[k] if v == nil then v = Woogle.Options.DEFAULTS[k] end return v end,
    now = function() return clock end,
    send = function(text, channel, target)
      if (p.throttle or 0) > 0 then p.throttle = p.throttle - 1 return false end
      bus[#bus + 1] = { from = name, text = text, channel = channel, target = target }
      p.sent[#p.sent + 1] = text
      return true
    end,
    me = name, version = version or "0.13.0", build = "2026-12-02",
    notify = function(t) p.notes[#p.notes + 1] = t end, onMerged = function() p.merged = p.merged + 1 end,
    random = function() return 4660 end,
  })
  players[name] = p
  return p
end
local function run(steps)
  for _ = 1, steps or 20000 do
    local moved = false
    for _, p in pairs(players) do
      if p.node:Pump() or p.node:QueueLength() > 0 then moved = true end -- like the client's 1 s ticker, keep retrying
    end
    while #bus > 0 do
      local m = table.remove(bus, 1)
      for name, p in pairs(players) do
        if name ~= m.from and ((m.channel == "GUILD" and p.guild) or (m.channel == "WHISPER" and m.target == name)) then
          p.node:OnMessage(m.text, m.channel, m.from)
        end
      end
      moved = true
    end
    if not moved then return end
  end
  error("sync test: the bus never went quiet")
end

-- A shares; B only uses. A has loot, a vendor, and a Forever-new mob with a new item and a position.
local A = player("Alice-Realm", { syncShare = true })
local B = player("Bob-Realm", {})
A.rec.drops[448] = { n = 30, t = clock - 500, i = { [1931] = { 9, 9 } } }
A.rec.drops[999001] = { n = 12, t = clock - 400, i = { [299999] = { 3, 3 } } }
A.rec.names[999001] = { "Test Murloc: the ^Bold~", 12, 12 }
A.rec.items[299999] = { "Test Fin", 2 }
A.rec.pos[999001] = { [1429] = { { 41.5, 50.2 }, { 42, 51 } } }
A.rec.vend[66] = { t = clock - 300, full = true, i = { [2320] = { p = 12, t = clock - 300, r = 5 } } }
A.rec.fish[1411] = { n = 8, t = clock - 200, i = { [6303] = { 4, 4 } } }
local aT = Sync.LastUpdate(A.rec)
check(aT == clock - 200, "last update")
A.node:Broadcast("GUILD")
run()
local pa = B.store.peers["Alice-Realm"]
check(pa and B.merged == 1, "B got Alice's data")
check(pa.drops[448].n == 30 and pa.drops[448].i[1931][1] == 9 and pa.fish[1411].i[6303][1] == 4, "loot and fishing counts")
check(pa.vend[66].i[2320].p == 12 and pa.vend[66].i[2320].r == 5 and pa.vend[66].full, "vendor stock")
check(pa.names[999001][1] == "Test Murloc: the ^Bold~" and pa.items[299999][1] == "Test Fin", "names survive escaping")
check(pa.pos[999001][1429][2][1] == 42, "positions of a mob the bundled data can't place")
check(pa.t == aT and pa.name == "Alice-Realm", "peer time and name")
check(next(A.store.peers) == nil, "Bob does not share, so Alice gets nothing")

-- same time again: nothing to ask for; and merging the same payload twice changes nothing
clock = clock + Sync.GAP + 1
A.node:Broadcast("GUILD")
run()
check(B.merged == 1, "no request when nothing is newer")
local copy = Sync.NewPeer("x")
local payload = Sync.BuildPayload(A.rec, 0)
Sync.MergePayload(copy, payload)
Sync.MergePayload(copy, payload)
check(copy.drops[448].n == 30 and copy.drops[448].i[1931][1] == 9 and copy.sources == 3, "merging is idempotent")
-- format 2: a vendor item carries the reputation it needs; format 1 items (without it) still parse
A.rec.vend[66].i[262801] = { p = 326500, t = clock - 300, q = { 2747, 5 } }
local repPeer = Sync.NewPeer("r")
Sync.MergePayload(repPeer, Sync.BuildPayload(A.rec, 0))
local sat = repPeer.vend[66].i[262801]
check(sat and sat.p == 326500 and sat.q and sat.q[1] == 2747 and sat.q[2] == 5 and repPeer.vend[66].i[2320].q == nil, "vendor items carry their reputation need")
A.rec.vend[66].i[262801] = nil
local oldPeer = Sync.NewPeer("o")
Sync.MergePayload(oldPeer, "v5:100:1:2320=10,1,0,100,4/2321=90,1,1,100,0~e100:1")
check(oldPeer.vend[5].i[2320].p == 10 and oldPeer.vend[5].i[2320].r == 4 and oldPeer.vend[5].i[2321].l and oldPeer.vend[5].i[2321].q == nil, "format 1 vendor items")
check(Sync.FORMAT >= 2, "format 2 or later")

-- new loot: Bob asks only for what changed since Alice's last update he has
A.rec.drops[448] = { n = 40, t = clock, i = { [1931] = { 12, 12 }, [2589] = { 5, 7 } } }
clock = clock + Sync.GAP + 1
A.sent = {}
A.node:Broadcast("GUILD")
run()
check(B.merged == 2 and pa.drops[448].n == 40 and pa.drops[448].i[2589][2] == 7, "catch-up merged the new counts")
local dataMsgs = 0
for _, t in ipairs(A.sent) do if t:sub(1, 2) == "D^" then dataMsgs = dataMsgs + 1 if t:find("v66", 1, true) then error("sync test: old vendor resent") end end end
check(dataMsgs == 1, "catch-up is one small message: " .. dataMsgs)

-- data nobody asked for, untrusted channels, and stray whispers are ignored
B.node:OnMessage("D^1^1^1^d448:999:" .. clock .. ":1931=999,999~e" .. clock .. ":1", "WHISPER", "Mallory-Realm")
check(not B.store.peers["Mallory-Realm"] and pa.drops[448].n == 40, "unrequested data is dropped")
B.node:OnMessage(A.node:HelloText(), "CHANNEL", "Alice-Realm")
B.node:OnMessage("H^1^0.13.0^b^Eve-Realm^" .. (clock + 99) .. "^su", "WHISPER", "Eve-Realm")
check(#B.node.queue == 0, "no answer to an untrusted channel or a stray whisper")
B.opts.syncGuild = false
clock = clock + Sync.GAP + 1
A.rec.drops[448].t = clock
A.node:Broadcast("GUILD")
run()
check(B.merged == 2, "guild sync off: guild hellos are ignored")
B.opts.syncGuild = nil

-- a newer Woogle is announced once
local C = player("Carol-Realm", { syncShare = false }, "0.14.1")
C.node:Broadcast("GUILD")
run()
C.node:Broadcast("GUILD")
run()
check(#B.notes == 1 and B.notes[1]:find("0.14.1", 1, true) and B.notes[1]:find("Carol", 1, true), "version notice once: " .. #B.notes)
check(#A.notes == 1, "Alice is told too")
check(not B.store.peers["Carol-Realm"], "Carol doesn't share: nothing requested")

-- not sharing: a request goes unanswered
A.opts.syncShare = false
clock = clock + Sync.GAP + 1
A.rec.drops[448].t = clock
B.node.asked = {}
A.node:Broadcast("GUILD")
run()
check(B.merged == 2, "Alice stopped sharing")
A.opts.syncShare = true

-- throttled sends are retried; chunks may arrive out of order
for i = 1, 60 do A.rec.drops[700000 + i] = { n = 10 + i, t = clock + 1, i = { [2589] = { i % 10, i % 10 } } } end
clock = clock + Sync.GAP + 2
A.throttle = 5
A.node:Broadcast("GUILD")
run()
check(B.merged == 3 and pa.drops[700060] and pa.drops[700060].n == 70, "throttled sends still arrive")
local big = Sync.BuildPayload(A.rec, 0)
local parts = {}
local total = math.ceil(#big / Sync.CHUNK)
check(total > 2, "a multi-part payload")
for i = total, 1, -1 do parts[#parts + 1] = "D^77^" .. i .. "^" .. total .. "^" .. big:sub((i - 1) * Sync.CHUNK + 1, i * Sync.CHUNK) end
local D = player("Dave-Realm", {})
D.node.pending["Alice-Realm"] = { origin = "Alice-Realm", at = clock }
for _, m in ipairs(parts) do D.node:OnMessage(m, "WHISPER", "Alice-Realm") end
check(D.merged == 1 and D.store.peers["Alice-Realm"].drops[700001].n == 11, "out-of-order chunks reassemble")

-- caps: an impossible count is clamped, and an item can't be on more corpses than were looted
local capped = Sync.NewPeer("x")
Sync.MergePayload(capped, "d5:99999999:1:1931=500,500~e1:1")
Sync.MergePayload(capped, "d6:10:1:1931=50,50000")
check(capped.drops[5].n == Sync.MAX_COUNT and capped.drops[6].i[1931][1] == 10 and capped.drops[6].i[1931][2] == 10000, "caps")

-- anonymous: stored under a random id, shown without the name
A.opts.syncAnonymous = true
local E = player("Erin-Realm", {})
clock = clock + Sync.GAP + 1
A.node:Broadcast("GUILD")
run()
check(E.store.peers["anon-12341234"] and not E.store.peers["Alice-Realm"], "anonymous origin")
check(E.store.peers["anon-12341234"].name == "anonymous 1234", "anonymous display name: " .. tostring(E.store.peers["anon-12341234"].name))
A.opts.syncAnonymous = nil

-- only the most recently heard players are kept
local keep = Sync.MAX_PEERS
Sync.MAX_PEERS = 2
local F = player("Finn-Realm", {})
for i, who in ipairs({ "P1-Realm", "P2-Realm", "P3-Realm" }) do
  clock = clock + 10
  F.node:Merge(who, who, "d" .. i .. ":5:1:1931=1,1~e1:1")
end
check(not F.store.peers["P1-Realm"] and F.store.peers["P2-Realm"] and F.store.peers["P3-Realm"], "least recently heard dropped")
Sync.MAX_PEERS = keep
check(Sync.CompareVersions("0.13.10", "0.13.9") == 1 and Sync.CompareVersions("0.13", "0.13.0") == 0, "version compare")
check(Sync.CompareVersions("0.13.0", "0.13.0-beta1") == 1 and Sync.CompareVersions("0.13.0-beta2", "0.13.0-beta1") == 1
  and Sync.CompareVersions("0.13.0-beta1", "0.12.0") == 1 and Sync.CompareVersions("0.13.0-beta1", "0.13.0-beta1") == 0
  and Sync.CompareVersions("0.12.5", "0.13.0-beta1") == -1, "version compare with beta suffixes")

-- data stored without a format (0.13.0-beta1) is fetched again in full, once
local G = player("Gus-Realm", {})
local H = player("Hank-Realm", { syncShare = true })
H.rec.drops[448] = { n = 20, t = clock - 900, i = { [1931] = { 5, 5 } } } -- old: Gus never got it
H.rec.drops[449] = { n = 10, t = clock - 100, i = { [1931] = { 2, 2 } } }
local stale = Sync.NewPeer("Hank-Realm")
stale.t = Sync.LastUpdate(H.rec)
G.store.peers["Hank-Realm"] = stale
check(H.node:HelloText():match("%^(%d+)$") == tostring(Sync.FORMAT), "hello carries the format")
H.node:Broadcast("GUILD")
run()
local ph = G.store.peers["Hank-Realm"]
check(ph.drops[448] and ph.drops[448].n == 20, "format change: everything fetched again")
check(ph.format == Sync.FORMAT and ph.version == "0.13.0" and ph.t == stale.t, "format, version and time stored")
clock = clock + Sync.GAP + 1
H.node:Broadcast("GUILD")
run()
check(G.merged == 1, "same format: no full fetch again")

-- a 0.13.0-beta1 hello has no format: format 0, and a full fetch again once they update
local J = player("Jo-Realm", {})
J.node:OnMessage("H^1^0.13.0-beta1^b^Ivy-Realm^" .. clock .. "^su", "GUILD", "Ivy-Realm")
local req = J.node.pending["Ivy-Realm"]
check(req and req.since == 0 and req.format == 0 and req.version == "0.13.0-beta1", "beta1 hello reads as format 0")
J.node:Merge("Ivy-Realm", "Ivy-Realm", "d1:5:" .. clock .. ":1931=1,1~e" .. clock .. ":1", req)
check(J.store.peers["Ivy-Realm"].format == 0, "stored as format 0")
clock = clock + Sync.GAP + 1
J.node:OnMessage("H^1^0.13.0-beta2^b^Ivy-Realm^" .. clock .. "^su^" .. Sync.FORMAT, "GUILD", "Ivy-Realm")
check(J.node.pending["Ivy-Realm"].since == 0, "updated sender: full fetch")

-- a full fetch cut off early continues from where it stopped, not from the old time
local K = player("Kim-Realm", {})
K.node:Merge("Lee-Realm", "Lee-Realm", "d1:5:500:1931=1,1~e500:1", { since = 0, format = 1 })
K.node:Merge("Lee-Realm", "Lee-Realm", "d2:5:100:1931=1,1~e100:0", { since = 0, format = 1 })
check(K.store.peers["Lee-Realm"].t == 100, "cut-off full fetch resumes from its end")
K.node:Merge("Lee-Realm", "Lee-Realm", "e0:1", { since = 100, format = 1 })
check(K.store.peers["Lee-Realm"].t == 100, "an empty answer keeps the time")

-- a minimum version drops older data on load and stops asking older players
Sync.MIN_VERSION = "0.13.0"
local st = { peers = { a = { version = "0.13.0-beta2" }, b = { version = "0.13.1" }, c = {} } }
check(Sync.Prepare(st) == 2 and st.peers.b and not st.peers.a and not st.peers.c and st.format == Sync.STORE_FORMAT, "prepare drops old versions")
local M = player("Max-Realm", {})
M.node:OnMessage("H^1^0.13.0-beta2^b^Old-Realm^" .. clock .. "^su^1", "GUILD", "Old-Realm")
check(not M.node.pending["Old-Realm"], "no request to a version below the minimum")
Sync.MIN_VERSION = nil
local st2 = { peers = { a = { version = "0.13.0-beta1" }, b = {} } }
check(Sync.Prepare(st2) == 0 and st2.peers.a and st2.peers.b and st2.format == Sync.STORE_FORMAT, "no minimum: everything kept, store format set")

-- WoW: Forever: characters have a first and a last name and the client reports no realm. Names
-- must stay "Ab Cd" (beta1/2 made "Ab Cd-", which the server rejects: "No player named Ab Cd-")
check(Sync.FullName("Ab Cd", "") == "Ab Cd" and Sync.FullName("Ab Cd", nil) == "Ab Cd" and Sync.FullName("Ab Cd-", "") == "Ab Cd",
  "Forever names have no realm and no dangling dash: [" .. Sync.FullName("Ab Cd", "") .. "]")
check(Sync.FullName("Alice", "Realm") == "Alice-Realm" and Sync.FullName("Bob-Other", "Realm") == "Bob-Other", "realm names as before")
local st3 = { peers = { ["Ab Cd-"] = { name = "Ab Cd-", t = 5 }, ["Ef Gh-"] = { t = 1 }, ["Ef Gh"] = { t = 9 } } }
Sync.Prepare(st3)
check(st3.peers["Ab Cd"] and st3.peers["Ab Cd"].t == 5 and not st3.peers["Ab Cd-"] and st3.peers["Ef Gh"].t == 9 and not st3.peers["Ef Gh-"],
  "data stored under a dashed name is filed under the plain name")
local N = player("Nora Vale", {})
N.node:OnMessage("H^1^0.13.0-beta2^b^Ab Cd-^" .. clock .. "^su^1", "GUILD", "Ab Cd")
check(N.node.peers["Ab Cd"] and N.node.peers["Ab Cd"].origin == "Ab Cd" and N.node.pending["Ab Cd"].origin == "Ab Cd", "a beta2 hello's dashed origin is the plain name")
-- two Forever players (names with a space, no realm) sync over guild and whisper
local fa = player("Tam Orrin", { syncShare = true })
local fb = player("Lio Senn", {})
fa.rec.drops[448] = { n = 12, t = clock - 50, i = { [1931] = { 4, 4 } } }
fa.node:Broadcast("GUILD")
run()
check(fb.store.peers["Tam Orrin"] and fb.store.peers["Tam Orrin"].drops[448].n == 12, "Forever-named players sync")
`);
// ---- loot recorder: simulate a looting session and check the merged lookups
run(`
local R, DB, S = Woogle.Recorder, Woogle.DB, Woogle.Search
WoogleDB = {}
R.Init(WoogleDB)
local function guid(npc, n) return "Creature-0-1-0-0-" .. npc .. "-" .. n end
local function check(cond, msg) if not cond then error("recorder test: " .. msg, 2) end end
-- Forever-new mob 999001 with a new item 299999 in 3 of 12 corpses; every corpse has money
R.NoteNpc(999001, "Test Murloc", 12)
for i = 1, 12 do
  local slots = { { sources = { { guid = guid(999001, i) } } } } -- money
  if i % 4 == 0 then slots[2] = { itemId = 299999, name = "Test Fin", quality = 2, sources = { { guid = guid(999001, i), qty = 1 } } } end
  R.Record({ slots = slots, pos = { uiMap = 1429, x = 40 + i, y = 50 } })
end
-- reopening corpse 4 (same contents) must not count again
R.Record({ slots = { { itemId = 299999, name = "Test Fin", quality = 2, sources = { { guid = guid(999001, 4), qty = 1 } } } } })
check(WoogleDB.rec.drops[999001].n == 12, "reopen counted twice: n=" .. WoogleDB.rec.drops[999001].n)
-- skinning corpse 4 yields Light Leather (2318): new items on a looted corpse = skin
R.Record({ slots = { { itemId = 2318, name = "Light Leather", quality = 1, sources = { { guid = guid(999001, 4), qty = 2 } } } } })
-- pickpocket a live one
R.Record({ pickpocket = true, slots = { { itemId = 5364, name = "Dry Salt Lick", quality = 0, sources = { { guid = guid(999001, 50) } } } } })
-- VanCleef (639): Classic Cruel Barb 20%; 10 corpses with 5 barbs -> your rate 50% replaces it
for i = 1, 10 do
  local slots = { { sources = { { guid = guid(639, i) } } } }
  if i <= 5 then slots[2] = { itemId = 5191, name = "Cruel Barb", quality = 3, sources = { { guid = guid(639, i) } } } end
  R.Record({ slots = slots })
end
-- a gameobject
R.Record({ slots = { { itemId = 2770, name = "Copper Ore", quality = 1, sources = { { guid = "GameObject-0-1-0-0-1731-77" } } } }, pos = { uiMap = 1411, x = 55, y = 60 } })

local fin = DB.GetItem(299999)
check(fin and fin.name == "Test Fin" and fin.hasDrops and fin.recordedOnly, "recorded-only item lookup")
local src = DB.GetSources(299999, "drops")
check(src and #src == 1 and src[1].id == 999001 and src[1].fromRecord and math.abs(src[1].chance - 25) < 0.01, "recorded-only source rate")
local mob = DB.GetNpc(999001)
check(mob and mob.name == "Test Murloc" and mob.spawns and mob.spawns[1429] and DB.PointCount(mob.spawns[1429]) == 12, "recorded mob name/positions")
check(DB.DescribeLocation(mob) == "Elwynn Forest", "recorded mob location: " .. DB.DescribeLocation(mob))
check(DB.GetItem(2318).hasSkinning, "skinning recorded")
local skin = DB.GetSources(2318, "skin")
local foundSkin = false
for _, s in ipairs(skin) do if s.id == 999001 and s.recordedOnly then foundSkin = true end end
check(foundSkin, "skin source merged")
check(WoogleDB.rec.drops[999001].i[2318] == nil, "skinned leather must not count as a drop")
check(DB.GetItem(5364).hasPickpocket and WoogleDB.rec.pick[999001], "pickpocket recorded")
local barb = DB.GetSources(5191, "drops")
check(barb[1].id == 639 and barb[1].fromRecord and math.abs(barb[1].chance - 50) < 0.01 and barb[1].classicChance == 20, "own rate replaces Classic after 10 corpses")
check(S.Find("test fin")[1].id == 299999 and S.Find("test fin")[1].score == 3, "search finds recorded-only item")

-- word matching: each query word starts a word of the name, any order, punctuation ignored
local function findId(q, id)
  for i, r in ipairs(S.Find(q, 60)) do if r.id == id then return r, i end end
end
local clam = findId("thick clam", 5524)
check(clam and clam.score == 0.5, "thick clam finds Thick-shelled Clam")
check(findId("clam thick", 5524), "word order does not matter")
local r1 = findId("thick shelled clam", 5524)
check(r1 and r1.score == 3, "hyphen typed as a space is an exact match")
local r2 = findId("thick shelled", 5524)
check(r2 and r2.score == 2, "hyphen typed as a space is a prefix match")
check(findId("gahrrons bottle", 13189), "apostrophe ignored, middle words skipped")
check(not findId("thick clamx", 5524), "every word must match")
local _, pos = findId("clam", 5524)
local _, posW = findId("thick clam", 5524)
check(pos and posW, "plain substring still matches")
check(S.Score("Thick-shelled Clam", "shel clam") == 0.5 and S.Score("Thick-shelled Clam", "helled") == 1 and S.Score("Thick-shelled Clam", "hell clam") == nil, "Score")
local ranked2 = S.Rank({ { name = "Defias Pillager" }, { name = "Defias Trapper" }, { name = "Riverpaw Gnoll" } }, "def pill")
check(#ranked2 == 1 and ranked2[1].name == "Defias Pillager" and ranked2[1].score == 0.5, "Rank uses word matching")
local qs = S.FindQuests("defias brother", 60, "Alliance")
local foundBrotherhood = false
for _, q in ipairs(qs) do if q.name == "The Defias Brotherhood" then foundBrotherhood = true end end
check(foundBrotherhood, "quest word search")

-- chain positions: The Defias Brotherhood is several quests with the same name
local p65, t65 = DB.GetQuestChainPosition(65)
local p132, t132 = DB.GetQuestChainPosition(132)
local p166, t166 = DB.GetQuestChainPosition(166)
check(p65 and p132 == p65 + 1 and t132 == t65 and p166 == t166 and t166 >= 6, "Defias chain: " .. tostring(p65) .. "," .. tostring(p132) .. "," .. tostring(p166) .. "/" .. tostring(t166))
check(DB.ChainLabel(132) == (p132 == 2 and "2nd" or p132 .. (p132 == 3 and "rd" or "th")) .. " of " .. t132, "ChainLabel " .. tostring(DB.ChainLabel(132)))
check(DB.GetQuestChainPosition(176) == nil, "Hogger is not in a chain")
-- item tags
check(DB.GetItem(1931).isQuestItem and not DB.GetItem(2589).isQuestItem, "quest item flag (Huge Gnoll Claw vs Linen Cloth)")
check(DB.GetItem(2041).isQuestReward, "quest reward flag (VanCleef chain reward)")
check(WoogleDB.rec.objs[1731] and WoogleDB.rec.objs[1731].n == 1, "object loot recorded")
local st = R.Stats()
check(st.corpses == 22 and st.newNpcs == 1, "stats corpses=" .. tostring(st.corpses))
-- My Data listing and ranking
local list = R.ListSources()
local byKey = {}
for _, s in ipairs(list) do byKey[s.kind .. s.id] = s end
check(byKey.npc999001 and byKey.npc999001.looted == 12 and byKey.npc999001.skinned == 1 and byKey.npc999001.picked == 1, "ListSources mob counts")
check(byKey.npc639 and byKey.npc639.looted == 10 and byKey.obj1731 and byKey.obj1731.looted == 1, "ListSources VanCleef/object")
local items = R.GetSourceItems("drops", 639)
check(#items == 1 and items[1].itemId == 5191 and items[1].seen == 5 and items[1].looted == 10, "GetSourceItems")
local entries = {
  { name = "Edwin VanCleef", looted = 10 }, { name = "Test Murloc", looted = 12 },
  { name = "Murloc Forager", looted = 3 }, { name = "Murloc", looted = 1 },
}
local ranked = S.Rank(entries, "murloc", nil, function(a, b) return a.looted > b.looted end)
check(#ranked == 3 and ranked[1].name == "Murloc" and ranked[1].score == 3, "Rank exact first")
check(ranked[2].name == "Murloc Forager" and ranked[2].score == 2 and ranked[3].name == "Test Murloc" and ranked[3].score == 1, "Rank prefix then contains")
local all = S.Rank(entries, "", nil, function(a, b) return a.looted > b.looted end)
check(#all == 4 and all[1].name == "Test Murloc" and all[1].score == 0, "Rank empty query = all by corpses")

-- ---- vendors: bundled (CMaNGOS) data
local v = DB.GetVendors(2320)
local tharynn
for _, e in ipairs(v) do if e.id == 66 then tharynn = e end end
check(tharynn and tharynn.price > 0 and not tharynn.fromRecord, "Coarse Thread sold by Tharynn Bouden (bundled)")
check(DB.GetItem(2320).hasVendors and not DB.GetItem(5191).hasVendors, "hasVendors flags")
local sorted = DB.SortVendors(v)
check(sorted[1].located and not sorted[1].otherFaction, "SortVendors: located, own faction first")
local pattern = DB.GetVendors(6270)
check(#pattern >= 1 and pattern[1].limited and pattern[1].maxCount == 1 and pattern[1].restock == 9000, "limited stock pattern")
local draught = DB.GetVendors(17348)
local anyReq = false
for _, e in ipairs(draught) do if e.requirement and e.requirement:find("Honored with") then anyReq = true end end
check(anyReq, "reputation requirement text")

-- ---- vendors: what you see at merchants
-- Tharynn's whole inventory (no filter), at a different price, plus a Forever-new item; no Red Dye (2604)
local added = R.RecordMerchant({ npcId = 66, name = "Tharynn Bouden", level = 10, full = true, pos = { uiMap = 1429, x = 41.8, y = 67.2 },
  items = { { itemId = 2320, name = "Coarse Thread", price = 12, numAvailable = -1 },
            { itemId = 299998, name = "Test Thread", quality = 1, price = 50, stack = 5, numAvailable = -1 } } })
check(added == 2, "RecordMerchant added " .. tostring(added))
v = DB.GetVendors(2320)
tharynn = nil
for _, e in ipairs(v) do if e.id == 66 then tharynn = e end end
check(tharynn and tharynn.fromRecord and tharynn.price == 12 and tharynn.classicPrice ~= 12, "recorded price replaces Classic price")
local dye, hidden = DB.GetVendors(2604)
local stillThere = false
for _, e in ipairs(dye) do if e.id == 66 then stillThere = true end end
check(not stillThere and hidden == 1, "vendor whose full inventory lacks the item is hidden")
pattern = DB.GetVendors(6270)
local keptLimited = false
for _, e in ipairs(pattern) do if e.id == 66 then keptLimited = true end end
check(keptLimited, "limited item kept even when not seen (may be sold out)")
local newThread = DB.GetItem(299998)
check(newThread and newThread.recordedOnly and newThread.hasVendors, "recorded-only vendor item")
local tv = DB.GetVendors(299998)
check(#tv == 1 and tv[1].id == 66 and tv[1].recordedOnly and tv[1].stack == 5, "recorded-only vendor entry")
-- a filtered view (merchant filter on) never hides bundled items
R.RecordMerchant({ npcId = 3366, name = "Tamar", full = false, items = { { itemId = 2321, price = 90, numAvailable = -1 } } })
check(R.VendorState(3366, 2320) == "unknown" and R.VendorState(66, 2604) == "missing" and R.VendorState(66, 2320) == "sells", "VendorState")
-- a Forever-new vendor with a token cost
R.RecordMerchant({ npcId = 999002, name = "Test Peddler", level = 30, full = true, pos = { uiMap = 1429, x = 30, y = 30 },
  items = { { itemId = 17348, name = "Major Healing Draught", price = 0, numAvailable = 2, cost = { { kind = "item", id = 20560, n = 3 } } } } })
local pd = DB.GetVendors(17348)
local peddler
for _, e in ipairs(pd) do if e.id == 999002 then peddler = e end end
check(peddler and peddler.recordedOnly and peddler.limited, "recorded vendor with stock")
local priceText = DB.FormatVendorPrice(peddler)
check(priceText == "3 Alterac Valley Mark of Honor", "token price text: " .. priceText)
check(DB.GetNpc(999002).name == "Test Peddler" and DB.GetNpc(999002).spawns[1429], "recorded vendor name and position")
check(DB.FormatMoney(12345) == "|cffffd700" .. "1g|r |cffc7c7cf23s|r |cffeda55f45c|r", "FormatMoney")
local byKey2 = {}
for _, s in ipairs(R.ListSources()) do byKey2[s.kind .. s.id] = s end
check(byKey2.npc66 and byKey2.npc66.sells == 2 and byKey2.npc66.looted == 0 and byKey2.npc999002.sells == 1, "ListSources lists vendors")
local inv = R.GetVendor(66)
check(inv and inv.full and #inv.items == 2, "GetVendor inventory")
check(R.Stats().vendors == 3, "stats vendors")

-- ---- reputation discounts: the merchant shows discounted prices; Woogle keeps the base price
check(DB.MatchDiscount(10, 9) == 0.9 and DB.MatchDiscount(25, 22) == 0.9 and DB.MatchDiscount(100, 95) == 0.95 and DB.MatchDiscount(100, 70) == nil, "MatchDiscount")
-- Amy Davenport (777) at Honored (6): Coarse Thread 10c -> 9c, Fine Thread 100c -> 90c, Bleach 25c -> 22c
R.RecordMerchant({ npcId = 777, name = "Amy Davenport", full = true, reaction = 6, who = "Mainchar-Realm", items = {
  { itemId = 2320, price = 9, numAvailable = -1 }, { itemId = 2321, price = 90, numAvailable = -1 },
  { itemId = 2324, price = 22, numAvailable = -1 }, { itemId = 299997, name = "Test Spool", price = 45, numAvailable = -1 } } })
local amy
for _, e in ipairs(DB.GetVendors(2320)) do if e.id == 777 then amy = e end end
check(amy and amy.price == 10 and amy.paid == 9 and amy.discounted and amy.discountPct == 10 and amy.paidStanding == "Honored"
  and amy.paidBy == "Mainchar" and not amy.priceChanged and not amy.fromSeen, "discounted price keeps the base price")
check(DB.DescribePaid(amy) == "Mainchar paid |cffeda55f9c|r at Honored (-10%)", "DescribePaid: " .. tostring(DB.DescribePaid(amy)))
check(R.LearnedDiscount(6) == 0.9 and R.LearnedDiscount(4) == nil, "learned Honored discount")
-- a Forever-new item has no base price: estimated from the learned discount
local spool
for _, e in ipairs(DB.GetVendors(299997)) do if e.id == 777 then spool = e end end
check(spool and spool.price == 50 and spool.estimated and spool.discounted and spool.paid == 45, "estimated base for a new item")
-- the same 10% lower price at Neutral is a real price change
R.RecordMerchant({ npcId = 843, name = "Gina MacGregor", full = true, reaction = 4, items = { { itemId = 2320, price = 9, numAvailable = -1 } } })
local gina
for _, e in ipairs(DB.GetVendors(2320)) do if e.id == 843 then gina = e end end
check(gina and gina.price == 9 and gina.priceChanged and gina.fromSeen and not gina.discounted, "Neutral: lower price is a change")
-- reputation needs from vendor tooltips: Barkskin Satchel (262801) has none in the client's item
-- data; a visit to the quartermaster records "Requires Barkskin Burrow - Honored"
local labels = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
local pf, pr = R.ParseRepLine("Requires Barkskin Burrow - Honored", "Requires %s - %s", labels)
check(pf == "Barkskin Burrow" and pr == 5, "ParseRepLine: faction and standing")
check(R.ParseRepLine("Requires Level 20", "Requires %s - %s", labels) == nil and R.ParseRepLine("Requires A - B - Exalted", "Requires %s - %s", labels) == "A - B",
  "ParseRepLine: other lines, a dash in the faction's name")
check(DB.FactionIdByName("barkskin burrow") == 2747, "a faction by its name")
-- Barkskin Satchel's requirement and vendor come from AllTheThings' data (bundled)
local satchel = DB.GetItemRep(262801)
check(satchel and satchel.faction == 2747 and satchel.rankName == "Honored" and not satchel.recorded, "the satchel needs Honored with Barkskin Burrow (AllTheThings)")
local dala
for _, v in ipairs(DB.GetVendors(262801)) do if v.id == 256629 then dala = v end end
check(dala and dala.price == 0 and dala.cost and dala.cost[1].kind == "item" and dala.cost[1].id == 263439 and dala.cost[1].n == 15
  and DB.FormatVendorPrice(dala) == "15 Deadwood Tribal Beads", "Dala Fairmaw sells it for 15 Deadwood Tribal Beads: " .. tostring(dala and DB.FormatVendorPrice(dala)))
check(DB.ParseVendorCost("i:1:2,c:515:50")[2].kind == "currency" and DB.ParseVendorCost(nil) == nil, "ParseVendorCost")
-- an item no data has a requirement for: a vendor visit records it (Deadwood Tribal Beads, 263439)
check(DB.GetItemRep(263439) == nil, "no requirement before the visit")
R.RecordMerchant({ npcId = 999003, name = "Test Quartermaster", full = true, reaction = 6, items = {
  { itemId = 263439, price = 800, numAvailable = -1, repFaction = 2747, repRank = 4 } } })
local beads = DB.GetItemRep(263439)
check(beads and beads.faction == 2747 and beads.rankName == "Friendly" and beads.recorded, "the visit links the beads to Barkskin Burrow")
local barkskin, hasBeads = DB.GetFactionRewards(2747), false
for _, r in ipairs(barkskin) do if r.id == 263439 then hasBeads = true end end
check(#barkskin >= 7 and barkskin[1].id == 263439 and hasBeads, "Barkskin Burrow's rewards: AllTheThings' and the recorded one, lowest standing first")
check(DB.GetItemRep(13484).rankName == "Friendly" and not DB.GetItemRep(13484).recorded, "bundled requirements still win")
-- records from before standing was saved: a ladder match is read as a discount
R.RecordMerchant({ npcId = 960, name = "Gunder Thornbush", full = true, items = { { itemId = 2321, price = 90, numAvailable = -1 } } })
local gunder
for _, e in ipairs(DB.GetVendors(2321)) do if e.id == 960 then gunder = e end end
check(gunder and gunder.price == 100 and gunder.discounted and gunder.paidStanding == nil, "unknown standing, ladder match")
-- no base price and nothing learned for Revered: shown as seen, flagged as maybe discounted
R.RecordMerchant({ npcId = 999003, name = "Test Quartermaster", full = true, reaction = 7, items = { { itemId = 299996, name = "Test Badge", price = 80, numAvailable = -1 } } })
local qm = DB.GetVendors(299996)[1]
check(qm and qm.price == 80 and qm.maybeDiscounted and qm.fromSeen and not qm.discounted, "maybe discounted without a base")

-- ---- fishing, containers, disenchanting, world events (bundled data)
local fished = DB.GetFished(6303)
local durotar
for _, f in ipairs(fished) do if f.id == 14 then durotar = f end end
check(durotar and durotar.name == "Durotar" and durotar.uiMap == 1411 and durotar.chance == 98 and durotar.zoneName == "Durotar", "Raw Slitherskin Mackerel fished in Durotar 98%")
check(DB.GetItem(6303).hasFished and not DB.GetItem(2589).hasFished, "hasFished flags")
local contents = DB.GetContents(7973)
local meat, pearl
for _, x in ipairs(contents) do if x.id == 7974 then meat = x end if x.id == 7971 then pearl = x end end
check(meat and meat.chance == 100 and pearl and pearl.chance == 4, "Big-mouth Clam holds Zesty Clam Meat and a Black Pearl (4%)")
local inClam = false
for _, x in ipairs(DB.GetFoundIn(7971)) do if x.id == 7973 then inClam = true end end
check(inClam and DB.GetItem(7971).hasFoundIn and DB.GetItem(7973).hasContents, "Black Pearl is found in Big-mouth Clams")
local box, boxMore = DB.GetContents(16885) -- Heavy Junkbox: its rarest greens used to be cut off
check(#box > 20 and boxMore == 0 and box[#box].chance < 0.05, "container contents keep every row: " .. #box .. " +" .. boxMore)
-- the "+N not listed" note, for a data build made with pruning on (WOOGLE_MIN_CHANCE / WOOGLE_MAX_SOURCES)
local realPruning = WoogleData.meta.pruning
WoogleData.meta.pruning = { minChance = 0.05, maxSources = 120 }
check(DB.UnlistedNote(25, 30) == "+25 more under 0.05% not listed" and DB.UnlistedNote(0, 30) == "", "unlisted note: " .. DB.UnlistedNote(25, 30))
check(DB.UnlistedNote(176, 120) == "+176 more not listed: only the 120 most likely are kept", "unlisted note at the row limit: " .. DB.UnlistedNote(176, 120))
WoogleData.meta.pruning = realPruning
check(realPruning.prunedPairs == 0 and realPruning.maxSources == 0, "the bundled data prunes nothing")
local silk = DB.GetFoundIn(4306)
check(silk[1] and silk[1].min == 2 and silk[1].max == 8 and DB.FormatCount(silk[1].min, silk[1].max) == "2-8", "container counts: 2-8 Silk Cloth")
local deItem
for id, de in pairs(WoogleData.itemX[22]) do if de == 1 then deItem = id break end end
local deList, deDesc = DB.GetDisenchant(deItem)
check(deList and deList[1].id == 10940 and deList[1].chance == 80 and deDesc == "Uncommon armor, item level 5-15", "disenchanting an uncommon armor piece gives Strange Dust")
local deFrom = DB.GetDisenchantedFrom(10940)
check(deFrom and #deFrom >= 3 and deFrom[1].description:find("^Uncommon") and DB.GetItem(10940).hasDisenchantedFrom, "Strange Dust disenchanted from uncommon groups")
check(DB.GetEventName(12) == "Hallow's End" and DB.GetEventName(400) == nil, "event names; ambient timers left out")
local dog = DB.GetItem(19223)
check(dog.event and dog.eventName == "Darkmoon Faire", "Darkmoon Dog is a Darkmoon Faire item")
local dogVendor = DB.GetNpc(DB.GetVendors(19223)[1].id)
check(dogVendor.eventName == "Darkmoon Faire", "its vendor is only there during the Faire")
check(DB.GetQuest(8356).eventName ~= nil and not DB.GetItem(2589).event, "event quest; Linen Cloth is no event item")
-- quest markers: dungeon / raid / group from the quest's kind, and repeatable
check(DB.GetQuest(166).kind == "dungeon" and DB.GetQuest(4766).kind == "raid" and DB.GetQuest(19).kind == "group" and DB.GetQuest(16).repeatable,
  "quest kinds")
local function plainTags(id) return (DB.QuestTags(DB.GetQuest(id)):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
check(plainTags(166) == " Dungeon" and plainTags(4766) == " Raid" and plainTags(19) == " Group" and plainTags(16):find("Repeatable"), "quest tags: " .. plainTags(166))
-- a kind deduced from the zone (no quest type in the data) carries an asterisk
check(DB.GetQuest(167).kind == "dungeon" and DB.GetQuest(167).kindFromZone and plainTags(167) == " Dungeon*" and not DB.GetQuest(166).kindFromZone,
  "zone-deduced kind: " .. plainTags(167))
local plainQuest
for id, row in pairs(WoogleData.quests) do if not row[19] and (not plainQuest or id < plainQuest) then plainQuest = id end end
check(DB.QuestTags(DB.GetQuest(plainQuest)) == "" and not DB.GetQuest(plainQuest).kind and not DB.GetQuest(plainQuest).repeatable, "a plain quest has no tags")
check(WoogleData.vendorConds[500] == "during Love is in the Air", "event vendor requirement names the event")

-- ---- NPCs: trainers, who teaches a spell, reverse lookups, search
local khelden = DB.GetTrainer(198)
check(khelden and khelden.kind == "class" and khelden.classId == 8 and khelden.label == "Mage trainer", "Khelden Bremen is a mage trainer")
local fireball
for _, s in ipairs(khelden.spells) do if s.id == 143 then fireball = s end end
check(fireball and fireball.name == "Fireball" and fireball.rank == "Rank 2" and fireball.level == 6 and fireball.cost == 100, "Fireball (Rank 2) at level 6 for 1s")
local tailor = DB.GetTrainer(DB.TrainersOf(3839)[1])
check(tailor and tailor.kind == "profession" and tailor.label == "Tailoring trainer", "Bolt of Silk Cloth is taught by tailoring trainers")
local silkSpell
for _, s in ipairs(tailor.spells) do if s.id == 3839 then silkSpell = s end end
check(silkSpell and silkSpell.recipe and silkSpell.recipe.createdItem == 4305 and silkSpell.skillName == "Tailoring" and silkSpell.skillValue == 125, "trainer recipe links to the recipe and needs Tailoring 125")
check(#DB.TrainersOf(3839) >= 3 and DB.GetTrainer(66) == nil and DB.IsTrainer(198) and not DB.IsTrainer(66), "several tailoring trainers; vendors are not trainers")
-- trainers new in Forever have no spell list, only their kind (from their title)
local taleen = DB.GetTrainer(251991)
check(DB.IsTrainer(251991) and taleen and taleen.noList and #taleen.spells == 0 and taleen.label == "Tailoring trainer",
  "Taleen Shimmerthread (Forever): a Tailoring trainer without a list")
local xyton = DB.GetTrainer(251373)
check(xyton and xyton.kind == "class" and xyton.classId == 11 and xyton.label == "Druid trainer", "Xyton Silverwind: a druid trainer")
check(not DB.GetTrainer(198).noList, "a Classic trainer has its list")
local listed = {}
for _, id in ipairs(DB.TrainersOf(3839)) do listed[id] = true end
check(not listed[251991], "a trainer without a list teaches nothing known")
local barbFrom
for _, x in ipairs(DB.GetNpcLoot(639, "drops")) do if x.id == 5191 then barbFrom = x end end
check(barbFrom and barbFrom.classicChance == 20 and barbFrom.fromRecord, "Edwin VanCleef drops Cruel Barb (Classic 20%, your own rate)")
local thread, testThread
for _, w in ipairs(DB.GetNpcWares(66)) do if w.id == 2320 then thread = w end if w.id == 299998 then testThread = w end end
check(thread and thread.vendor.classicPrice == 10 and thread.vendor.price == 12 and testThread and testThread.vendor.recordedOnly,
  "Tharynn Bouden sells Coarse Thread (Classic 10c, 12c seen) and the thread only you saw")
check(DB.IsVendor(66) and not DB.IsVendor(198), "vendor flag")
check(DB.IsQuestGiver(197) and DB.IsEliteOrRare(639) and not DB.IsEliteOrRare(6), "quest giver and elite flags")
local hog = Woogle.Search.FindNpcs("hogger", 10)
check(hog[1] and hog[1].name == "Hogger" and hog[1].score == 3, "NPC search finds Hogger first")
local byTitle = Woogle.Search.FindNpcs("mage trainer", 50)
local titled = false
for _, r in ipairs(byTitle) do if r.id == 198 and r.score == 0.25 then titled = true end end
check(titled, "searching a title finds trainers by <Mage Trainer>")
local allTrainers = Woogle.Search.FindNpcs("", nil, DB.IsTrainer)
check(#allTrainers > 400 and #Woogle.Search.FindNpcs("", nil) == 0, "an empty search lists a filter's NPCs only: " .. #allTrainers)
check(#Woogle.Search.FindNpcs("trains:3839") == #DB.TrainersOf(3839) and Woogle.Search.FindNpcs("198")[1].name == "Khelden Bremen", "trains: and id searches")
for _, r in ipairs(Woogle.Search.FindNpcs("waypoint", 50)) do check(not r.name:find("Only GM"), "GM/test NPCs are left out") end

-- ---- loot pools: world-drop tables many mobs share, stored once (Data/Pools.lua)
local function findIn(list, id) for _, x in ipairs(list or {}) do if x.id == id then return x end end end
local p183
for _, ip in ipairs(DB.GetItemPools(8254)) do if ip.pool.id == 6018300 then p183 = ip end end
check(p183 and #p183.pool.mobs >= 10 and p183.chance > 0 and p183.pool.label:find("drops"), "Imperial Red Circlet (8254) is in pool 6018300")
check(DB.GetItem(8254).hasPool and DB.GetItem(8254).hasDrops, "the circlet: loot pools and a few direct sources")
local pm = p183.pool.mobs[1]
local viaPool = DB.GetSources(8254, "pool")
local pmRow = findIn(viaPool, pm.id)
check(pmRow and pmRow.pool and pmRow.chance >= DB.PoolMobChance(pm.gate, pm.rolls, p183.chance) - 1e-9, "a pool's mob is a World drop source: gate x chance")
check(#viaPool >= #p183.pool.mobs, "every mob of the pool is listed: " .. #viaPool)
for _, s in ipairs(DB.GetSources(8254, "drops")) do check(not s.pool, "Dropped by keeps pool mobs out") end
check(#S.Find("pool:6018300") == #p183.pool.items and findIn(S.Find("pool:6018300"), 8254), "search pool:<id> lists the pool's items")
local npcPool
for _, l in ipairs(DB.GetNpcPools(pm.id)) do if l.pool.id == 6018300 then npcPool = l end end
check(npcPool and npcPool.gate == pm.gate and npcPool.rolls == pm.rolls, "the NPC knows the pools it rolls on")
-- (your own loot from a pool's mob: tested at the end, after the recorder is reset)

-- ---- zones (the Zones view): maps and instances with their quests, NPCs, objects and fish
local zones = DB.GetZones()
local byName = {}
for _, z in ipairs(zones) do byName[z.name] = (byName[z.name] or 0) + 1 end
check(#zones > 60 and byName["Dire Maul"] == 1 and byName["Alterac Valley"] == 1 and byName["Zephras Isle"] == 1 and not byName["Kalimdor"],
  "one entry per zone and instance, no continents: " .. #zones)
local elwynn, vc = DB.GetZone(1429), DB.GetZone(-1581)
check(elwynn and elwynn.kind == "zone" and elwynn.minLevel <= 6 and elwynn.maxLevel <= 15 and elwynn.quests > 50,
  "Elwynn Forest: a low-level zone with its quests: " .. tostring(elwynn and elwynn.minLevel) .. "-" .. tostring(elwynn and elwynn.maxLevel))
check(vc and vc.kind == "instance" and vc.name == "The Deadmines" and vc.uiMap == 1436 and vc.minLevel >= 15 and vc.maxLevel <= 25, "The Deadmines: an instance in Westfall")
local function has(list, id) for _, x in ipairs(list) do if x == id then return true end end return false end
check(has(DB.ZoneQuests(1429), 176) and has(DB.ZoneQuests(-1581), 166) and not has(DB.ZoneQuests(1436), 166),
  "quests: Hogger in Elwynn; a Deadmines quest in the Deadmines, not in Westfall")
check(has(DB.ZoneNpcs(-1581), 639) and has(DB.ZoneNpcs(1429), 198), "NPCs: Edwin VanCleef in the Deadmines, Khelden Bremen in Elwynn")
local copper
for _, id in ipairs(DB.ZoneObjects(1429)) do local o = DB.GetObject(id) if o and o.name == "Copper Vein" then copper = id end end
check(copper and DB.ObjectHasLoot(copper), "objects: Copper Vein in Elwynn, with loot")
local fish = DB.ZoneFishing(1429)
check(#fish > 3 and fish[1].areaName and fish[1].chance >= fish[#fish].chance and #DB.ZoneFishing(-1581) == 0, "fishing in Elwynn, none in an instance")
-- subzones: outlined ones are pages of their own (spawns inside the outline), smaller spots open
-- the page they lie in
local goldshire = DB.GetZone(DB.SUBZONE_KEY + 87)
check(goldshire and goldshire.kind == "subzone" and goldshire.name == "Goldshire" and goldshire.parent == 1429
  and goldshire.within == "Elwynn Forest" and goldshire.uiMap == 1429 and not goldshire.alias, "Goldshire: a subzone of Elwynn Forest")
local gx, gy = DB.SubzoneCenter(goldshire)
check(gx and gx > 36 and gx < 46 and gy > 59 and gy < 70, "Goldshire's centre on the map: " .. tostring(gx) .. "," .. tostring(gy))
local nsv = DB.GetZone(DB.SUBZONE_KEY + 9)
check(nsv and has(DB.ZoneQuests(nsv.key), 783) and has(DB.ZoneNpcs(nsv.key), 197) and not has(DB.ZoneNpcs(nsv.key), 448)
  and nsv.minLevel and nsv.minLevel <= 3 and nsv.maxLevel <= 7,
  "Northshire Valley: its quests and NPCs (Marshal McBride, not Hogger), levels " .. tostring(nsv and nsv.minLevel) .. "-" .. tostring(nsv and nsv.maxLevel))
check(has(DB.ZoneNpcs(goldshire.key), 295) and not has(DB.ZoneNpcs(goldshire.key), 197), "Goldshire: Innkeeper Farley, not Marshal McBride")
local subs = DB.ZoneSubzones(1429)
local subNames = {}
for _, z in ipairs(subs) do subNames[z.name] = true end
check(#subs >= 8 and subNames["Goldshire"] and subNames["Northshire Valley"] and subNames["Fargodeep Mine"]
  and not subNames["Stormwind City"] and (subs[1].minLevel or 99) <= (subs[#subs].minLevel or 99), "Elwynn's subzones, lowest level first: " .. #subs)
local jasper = DB.GetZone(DB.SUBZONE_KEY + 54)
check(jasper and jasper.alias == 1429 and jasper.within == "Elwynn Forest" and jasper.quests == elwynn.quests, "Jasperlode Mine: no outline, opens Elwynn Forest")
local xroads = DB.GetZone(DB.SUBZONE_KEY + 380)
check(xroads and xroads.parent == 1413 and xroads.quests > 10, "The Crossroads, a subzone of The Barrens with quests: " .. tostring(xroads and xroads.quests))
local subNamedLikeZone = false
for _, z in ipairs(zones) do if z.kind == "subzone" and (z.name == "Stormwind City" or z.name == "The Deadmines") then subNamedLikeZone = true end end
check(not subNamedLikeZone, "no subzone named like a zone or an instance")
local zsearch = {}
for _, r in ipairs(S.Rank((function() local l = {} for _, z in ipairs(zones) do l[#l + 1] = { id = z.key, name = z.name } end return l end)(), "goldshire", 5)) do zsearch[#zsearch + 1] = r.id end
check(zsearch[1] == goldshire.key, "searching zones finds Goldshire")
-- where a quest takes you (grouping the quest log): turn-in and objective zones
local function zoneList(l) return table.concat(l, ",") end
check(zoneList(DB.QuestZones(109, "end")) == "1436" and zoneList(DB.QuestZones(109, "objective")) == "1436",
  "Report to Gryan Stoutmantle: an Elwynn quest that turns in in Westfall (no objectives: done where it ends)")
check(zoneList(DB.QuestZones(166, "end")) == "1436" and zoneList(DB.QuestZones(166, "objective")) == "-1581",
  "The Defias Brotherhood: kill VanCleef in the Deadmines, turn in in Westfall: " .. zoneList(DB.QuestZones(166, "objective")))
check(has(DB.QuestZones(33, "objective"), 1429) and zoneList(DB.QuestZones(33, "end")) == "1429", "Wolves Across the Border: wolf meat in Elwynn")
check(zoneList(DB.QuestZones(38, "end")) == "1436" and has(DB.QuestZones(38, "objective"), 1436) and #DB.QuestZones(38, "objective") <= DB.QUEST_ITEM_ZONES,
  "Westfall Stew: items gathered in Westfall, not everywhere they drop: " .. zoneList(DB.QuestZones(38, "objective")))
-- everyday mobs first: rares and mobs with one or two spawn points sort as a tenth of their chance
local sp, spPts = DB.IsSpecialNpc(3237)
check(sp and spPts == 1 and not DB.IsSpecialNpc(3236) and DB.IsSpecialNpc(10198) and not DB.IsSpecialNpc(7428)
  and not DB.IsSpecialNpc(657) and DB.IsSpecialNpc(639),
  "special mobs: Wooly Kodo (1 spawn), Kashoch the Reaver and VanCleef (rare elite); not Barrens Kodo, Frostmaul Giant or a Defias Pirate (inside, spawns not counted)")
local shards = DB.SortSources(DB.GetSources(12334, "drops"))
check(shards[1].id == 7428 or shards[1].id == 7429, "Frostmaul Shards: Frostmaul Giants (20%) before Kashoch the Reaver (100%, rare elite): " .. shards[1].id)
local kashochAt
for i, s in ipairs(shards) do if s.id == 10198 then kashochAt = i end end
check(kashochAt == 3 and shards[kashochAt].chance == 100, "Kashoch keeps his 100% and comes right after the giants")
Woogle.Options.Set("everydayFirst", false)
check(DB.SortSources(DB.GetSources(12334, "drops"))[1].id == 10198, "with the option off, the highest chance comes first")
Woogle.Options.Set("everydayFirst", true)
check(table.concat(__runTooltip(12334), "/"):find("Frostmaul Giant", 1, true) < table.concat(__runTooltip(12334), "/"):find("Kashoch", 1, true),
  "the tooltip lists the giants first")
-- item filters (Items sidebar): slot (item field 27), classes (28), level, class skills
local might = DB.GetItem(16866)
check(might.slot == 1 and might.classMask == 1, "Helm of Might: head, warriors only")
check(DB.GetItem(5240).slot ~= nil and DB.GetItem(5240).classMask == nil, "Torchlight Wand: a slot, any class")
check(DB.ItemMatches(16866, { slot = "head", classId = 1 }) and not DB.ItemMatches(16866, { classId = 2 }), "a warrior's helm is not a paladin's")
check(DB.ItemMatches(16866, { level = 60 }) and not DB.ItemMatches(16866, { level = 59 }), "required level 60")
check(DB.ItemUsableBy(2, 19, nil, 8) and not DB.ItemUsableBy(2, 19, nil, 1), "mages use wands, warriors don't")
check(DB.ItemUsableBy(4, 4, nil, 1) and not DB.ItemUsableBy(4, 4, nil, 1, 39) and DB.ItemUsableBy(4, 4, nil, 1, 40), "plate from level 40")
check(not DB.ItemUsableBy(4, 3, nil, 3, 30) and DB.ItemUsableBy(4, 3, nil, 3, 40) and not DB.ItemUsableBy(4, 3, nil, 8), "hunters wear mail from 40, mages never")
check(DB.ItemUsableBy(4, 1, nil, 1) and DB.ItemUsableBy(0, 0, nil, 5), "cloth and consumables: anyone")
local wands = DB.FilterItems({ slot = "wand" })
local found, sorted, allWands = false, true, true
for i, id in ipairs(wands) do
  local it = DB.GetItem(id)
  if id == 5240 then found = true end
  if it.class ~= 2 or it.subclass ~= 19 then allWands = false end
  if i > 1 and (DB.GetItem(wands[i - 1]).requiredLevel or 0) < (it.requiredLevel or 0) then sorted = false end
end
check(#wands > 30 and found and allWands and sorted, "every wand with a source, highest required level first: " .. #wands)
local low = DB.FilterItems({ slot = "wand", level = 20 })
check(#low > 3 and #low < #wands, "wands up to level 20: " .. #low)
for _, id in ipairs(low) do check((DB.GetItem(id).requiredLevel or 0) <= 20, "level filter: " .. id) end
for _, id in ipairs(DB.FilterItems({ slot = "chest", armor = "plate" })) do
  local it = DB.GetItem(id)
  check(it.class == 4 and it.subclass == 4 and (it.slot == 5 or it.slot == 20), "plate chests: " .. id)
end
for _, id in ipairs(DB.FilterItems({ slot = "twohand", classId = 5 })) do
  local it = DB.GetItem(id) -- (two-handed misc. items like quest torches: anyone)
  check(it.class ~= 2 or it.subclass == 10 or it.subclass == 20, "a priest's two-handed weapons are staves (and fishing poles): " .. id)
end
local helms = Woogle.Search.Find("helm", 60, function(id) return DB.ItemMatches(id, { classId = 8, slot = "head" }) end)
check(#helms > 5, "mage helms: " .. #helms)
for _, r in ipairs(helms) do local it = DB.GetItem(r.id) check(it.slot == 1 and (it.class ~= 4 or (it.subclass < 2 or it.subclass > 4)), "a mage helm is no leather, mail or plate: " .. r.name) end
-- memory: the decode caches empty (DB.ClearCaches) and fill again; /woogle mem reports them
DB.GetNpc(448) DB.GetSources(2589, "drops") DB.GetSources(12334, "drops")
local function cacheCount(name)
  local caches = DB.MemoryStats()
  for _, c in ipairs(caches) do if c[1] == name then return c[2] end end
end
check((cacheCount("spawns") or 0) > 0 and (cacheCount("drop sources") or 0) > 0, "lookups fill the caches")
local linenBefore = #DB.GetSources(2589, "drops")
DB.ClearCaches()
check(cacheCount("spawns") == 0 and cacheCount("drop sources") == 0 and cacheCount("NPC sort keys") == 0, "ClearCaches empties them")
check(#DB.GetSources(2589, "drops") == linenBefore and DB.GetNpc(448).spawns and next(DB.GetNpc(448).spawns), "after clearing, lookups decode again")
-- spawn points are flat lists (x1, y1, x2, y2, ...), no table per point
do
  local _, pts = next(DB.GetNpc(448).spawns)
  check(#pts % 2 == 0 and type(pts[1]) == "number" and type(pts[2]) == "number" and DB.PointCount(pts) == #pts / 2, "flat spawn points")
end
check(DB.SortSources(DB.GetSources(12334, "drops"))[1].id ~= 10198, "sort keys rebuilt: everyday mobs still first")
do
  local said, real = {}, DEFAULT_CHAT_FRAME.AddMessage
  DEFAULT_CHAT_FRAME.AddMessage = function(_, t) said[#said + 1] = t end
  SlashCmdList.WOOGLE("mem")
  check(not table.concat(said, " / "):find("before clearing out", 1, true), "plain /woogle mem runs no full garbage collection")
  local plain = #said
  SlashCmdList.WOOGLE("mem full")
  check(said[plain + 1]:find("before clearing out leftovers%)$") and said[plain + 4]:find("/woogle mem clear", 1, true), "/woogle mem full: " .. said[plain + 1])
  while #said > plain do table.remove(said) end
  SlashCmdList.WOOGLE("mem clear")
  DEFAULT_CHAT_FRAME.AddMessage = real
  local all = table.concat(said, " / ")
  check(#said == plain + 3 and all:find("/woogle mem full|r: ", 1, true) and all:find("recorded data and settings are never touched", 1, true) and all:find("caches %(entries%): [%a ]+ %d")
    and all:find("indexes built:", 1, true) and all:find("before freeing what it had loaded)", 1, true), "/woogle mem: " .. all)
  check(said[plain + 2]:find("caches %(entries%): none"), "/woogle mem clear: caches empty: " .. said[plain + 2])
  check(said[plain + 3]:find("indexes built: none"), "/woogle mem clear: indexes released: " .. said[plain + 3])
  -- released indexes come back on first use, with the same answers
  check(#Woogle.Search.Find("linen", 10) > 0 and DB.GetFaction(576) and #DB.GetZones() > 0 and Woogle.Search.FindNpcs("hogger")[1].id == 448,
    "lookups after releasing the indexes")
  -- the indexes built in slices (Search.Prepare): a clock that jumps past the slice at each look
  -- makes every DB.Pause yield
  local S = Woogle.Search
  local before = S.All("linen", { faction = "Alliance" })
  local realTimer, realClock = C_Timer, GetTimePreciseSec
  local clock, queue, frames, called = 0, {}, 0, {}
  GetTimePreciseSec = function() clock = clock + 1 return clock end
  C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
  local function frame() frames = frames + 1 table.remove(queue, 1)() end
  DB.ReleaseIndexes() S.ReleaseIndexes()
  check(not S.Ready() and S.Prepare(function() called[#called + 1] = "first" end) == false, "Prepare: not ready, runs on")
  check(S.Prepare(function() called[#called + 1] = "second" end) == false and S.Prepare() == false and #queue == 1, "asked again: still one run")
  for _ = 1, 50 do frame() end
  check(#called == 0 and not S.Ready(), "still building after 50 frames")
  check(S.Find("linen cloth", 1)[1].id == 2589, "a direct search meanwhile builds what it needs and doesn't wait")
  S.Invalidate() -- a new name was recorded: the build under way is out of date
  while #queue > 0 do frame() end
  check(#called == 1 and called[1] == "second" and frames > 1000, "done: the last callback, once, after " .. frames .. " frames")
  local after = S.All("linen", { faction = "Alliance" })
  for _, k in ipairs(S.ALL_KINDS) do
    check(#after.sections[k] == #before.sections[k], "same results built in slices: " .. k)
    for i, e in ipairs(after.sections[k]) do check(e.id == before.sections[k][i].id, "same order built in slices: " .. k) end
  end
  check(S.Ready() and S.Prepare(function() called[#called + 1] = "now" end) == true and called[2] == "now", "ready: called at once")
  C_Timer, GetTimePreciseSec = realTimer, realClock
  -- /woogle help: a heading per group and one line per command, not one long line
  said = {}
  DEFAULT_CHAT_FRAME.AddMessage = function(_, t) said[#said + 1] = t end
  SlashCmdList.WOOGLE("help")
  DEFAULT_CHAT_FRAME.AddMessage = real
  local commands = 0
  for _, line in ipairs(said) do
    check(#line < 160, "a help line stays short: " .. line)
    if line:find("^  |cffffd100/woogle") then commands = commands + 1 end
  end
  check(commands >= 20 and table.concat(said, " / "):find("/woogle mem [full | clear]", 1, true), "/woogle help lists the commands: " .. commands)
end
-- item filters: how to get it, minimum quality
check(DB.ItemMatches(2589, { source = "drop" }) and not DB.ItemMatches(2589, { source = "vendor" }), "Linen Cloth drops, isn't sold")
check(not DB.ItemMatches(2589, { minQuality = 2 }) and DB.ItemMatches(16866, { minQuality = 4 }), "quality: Linen Cloth common, Helm of Might epic")
local soldWands = DB.FilterItems({ slot = "wand", source = "vendor" })
check(#soldWands > 0, "wands sold by vendors")
for _, id in ipairs(soldWands) do check(DB.GetItem(id).hasVendors, "a sold wand has vendors: " .. id) end
-- NPC filters: trainer kinds, elites and rares, mobs for your level
local _, tailorLabel = DB.TrainerKindInfo("t197")
check(tailorLabel == "Tailoring trainer" and DB.TrainerKindOf(251991) == "t197", "trainer kinds")
local kinds = {}
for _, k in ipairs(DB.TrainerKinds()) do kinds[k[1]] = k[2] end
check(kinds.t197 == "Tailoring trainer" and kinds.c8 == "Mage trainer" and not kinds.x, "every trainer kind but plain trainers")
check(DB.IsElite(448) and not DB.IsRare(448) and DB.IsRare(10198) and not DB.IsElite(10198), "Hogger elite; Kashoch rare elite counts as rare")
check(DB.IsMobForLevel(6, 2) and not DB.IsMobForLevel(6, 20) and not DB.IsMobForLevel(197, 20), "Kobold Vermin for level 2, not 20; a marshal is no mob")
-- quest kinds: class quests (field 5 class mask), dungeon
check(DB.QuestIsKind(1713, "class", 1) and not DB.QuestIsKind(1713, "class", 8) and not DB.QuestIsKind(7, "class", 1), "The Summoning: warriors only")
local warrior = DB.QuestsOfKind("class", 1, 1)
local hasSummoning, ordered = false, true
for i, r in ipairs(warrior) do
  if r.id == 1713 then hasSummoning = true end
  if i > 1 and warrior[i - 1].level > r.level then ordered = false end
  local side = DB.GetQuest(r.id).side
  check(side == 0 or side == 1, "class quests for the Alliance: " .. r.id)
end
check(#warrior > 10 and hasSummoning and ordered, "warrior class quests, lowest level first: " .. #warrior)
for _, r in ipairs(DB.QuestsOfKind("dungeon", nil, 2)) do check(DB.GetQuest(r.id).kind == "dungeon", "dungeon quests: " .. r.id) end
-- a whole quest on the map: start, objectives, turn-in
local targets = Woogle.Lists.QuestTargets(7)
local byId = {}
for _, t in ipairs(targets) do byId[t.kind .. t.id] = table.concat(t.why, ",") end
check(byId.npc197 == "start,turn in" and byId.npc6 == "objective", "Kobold Camp Cleanup: McBride starts and ends it, Kobold Vermin to kill")
local cruel = Woogle.Lists.QuestTargets(166)
check(#cruel >= 2, "The Defias Brotherhood: giver and VanCleef's head")
-- where to get an item, in short (recipe tooltips)
local linenWhere = DB.ItemSourceLines(2589)
check(#linenWhere >= 2 and linenWhere[1]:find("^Drops from ") and linenWhere[#linenWhere]:find("^and %d+ more"), "Linen Cloth: drops, and more: " .. table.concat(linenWhere, " / "))
local threadWhere = DB.ItemSourceLines(2320)
check(threadWhere[1] and threadWhere[1]:find("^Sold by "), "Coarse Thread is sold: " .. table.concat(threadWhere, " / "))
-- reputation rewards (Factions.lua RR): items that need a standing, lowest first
local tmRewards = DB.GetFactionRewards(576)
local transmute = DB.GetItemRep(13484)
check(#tmRewards >= 10 and tmRewards[1].rank <= tmRewards[#tmRewards].rank and tmRewards[1].rankName == "Friendly", "Timbermaw Hold rewards, Friendly first")
check(transmute and transmute.faction == 576 and transmute.rankName == "Friendly" and transmute.factionName == "Timbermaw Hold", "Transmute Earth to Water needs Friendly with Timbermaw Hold")
check(DB.GetFaction(2819) and #DB.GetFactionRewards(2819) > 0 and DB.GetItemRep(2589) == nil, "a faction with only rewards is listed; Linen Cloth needs none")
-- reputation: per kill (NPC field 15) and per quest, by faction
local wf = DB.GetNpcRep(7440)
check(#wf == 1 and wf[1].faction == 576 and wf[1].name == "Timbermaw Hold" and wf[1].value == 5 and wf[1].max == 6 and wf[1].maxName == "Honored",
  "Winterfall Den Watcher: +5 Timbermaw Hold up to Honored")
local kebok = DB.GetNpcRep(737)
check(#kebok == 2 and kebok[1].faction == 87 and kebok[1].value == 5 and kebok[2].faction == 169 and kebok[2].value == -25 and not kebok[2].max,
  "Kebok: Bloodsail up, Steamwheedle down")
local wb = DB.GetNpcRep(2552)[1]
check(wb and wb.faction == 471 and wb.side == 1 and not wb.max and DB.RepAppliesTo(wb, 1) and not DB.RepAppliesTo(wb, 2),
  "Witherbark Troll: Wildhammer Clan for the Alliance only, up to Exalted")
check(#DB.GetNpcRep(198) == 0 and #DB.GetNpcRep(99999999) == 0, "no reputation for a plain NPC or an unknown one")
local l1, r1, c1 = DB.RepText(wf[1], 5)
local _, r2, c2 = DB.RepText(wf[1], 7)
check(l1 == "+5 Timbermaw Hold" and r1 == "up to Honored" and not c1 and r2 == "capped (Honored)" and c2, "rep text: up to Honored, capped once Revered")
local tm = DB.GetFaction(576)
local tmMob = false
for _, m in ipairs(tm and tm.mobs or {}) do if m.id == 7440 then tmMob = true end end
check(tm and tmMob and #tm.quests > 5 and tm.gain >= 5 and tm.mobs[1].value >= tm.mobs[#tm.mobs].value and tm.quests[1].value >= tm.quests[#tm.quests].value,
  "Timbermaw Hold: its mobs and quests, most reputation first: " .. tostring(tm and #tm.mobs) .. " mobs, " .. tostring(tm and #tm.quests) .. " quests")
local facs = DB.GetFactions()
check(#facs > 20 and facs[1].name <= facs[2].name, "factions by name: " .. #facs)
local allRep = S.All("timbermaw")
check(allRep.sections.faction[1] and allRep.sections.faction[1].id == 576, "the All page finds factions")
local tl = table.concat(__runUnitTooltip("Creature-0-1-2-3-7440-00001"), " / ")
check(tl:find("+5 Timbermaw Hold  up to Honored", 1, true), "mob tooltip: kill reputation: " .. tl)
check(#__runUnitTooltip("Player-1-00000001") == 0 and #__runUnitTooltip("Creature-0-1-2-3-198-00001") == 0, "no line for players or mobs without reputation")
check(table.concat(__runUnitTooltip("Creature-0-1-2-3-2552-00001"), "/"):find("Wildhammer", 1, true), "an Alliance-only kill shows for an Alliance player")
Woogle.Options.Set("tipRep", false)
check(not table.concat(__runUnitTooltip("Creature-0-1-2-3-7440-00001"), "/"):find("Timbermaw", 1, true), "the option turns mob reputation off")
Woogle.Options.Set("tipRep", true)
-- mob details (Classic's): type, immunities, spells, respawn; on the tooltip the commoner crowd control
-- and a rare's respawn time (option tipMobDetails)
do
  local van = DB.GetMobDetails(639)
  check(van and van.typeName == "Humanoid" and table.concat(van.immune, ",") == "Fear,Mind Control,Horror", "VanCleef: Humanoid, immune to fear: " .. table.concat(van and van.immune or {}, ","))
  local ony = DB.GetMobDetails(10184)
  check(ony and ony.typeName == "Dragonkin" and ony.schools[1] == "Fire" and #ony.spells >= 3 and ony.spells[1].name ~= "", "Onyxia: Dragonkin, immune to fire, her spells")
  check(DB.FormatRespawn(300) == "5 min" and DB.FormatRespawn(7200, 28800) == "2-8 h" and DB.FormatRespawn(5400, 9000) == "90 min - 2.5 h"
    and DB.FormatRespawn(90) == "90 sec" and DB.FormatRespawn(310) == "5.2 min", "respawn times in words")
  check(DB.GetMobDetails(99999999) == nil, "nothing for an NPC the data doesn't know")
  local t = table.concat(__runUnitTooltip("Creature-0-1-2-3-639-00001"), " / ")
  check(t:find("Immune: Fear, Mind Control", 1, true) and not t:find("Respawns", 1, true), "VanCleef's tooltip: immunities, no instance respawn: " .. t)
  -- a rare in the open world: when it comes back
  local rare
  for id, row in pairs(Woogle.data.npcs) do
    local md = DB.GetMobDetails(id)
    if row[4] == 4 and md and md.respawnMin and row[5] and not row[5]:find("^i") then rare = id break end
  end
  check(rare and table.concat(__runUnitTooltip("Creature-0-1-2-3-" .. rare .. "-00001"), "/"):find("Respawns in", 1, true), "a rare's tooltip says when it respawns")
  Woogle.Options.Set("tipMobDetails", false)
  check(#__runUnitTooltip("Creature-0-1-2-3-639-00001") == 0, "the option turns mob details off")
  Woogle.Options.Set("tipMobDetails", true)
end
check(#DB.QuestZones(99999999, "end") == 0 and #DB.QuestZones(176, "start") == 0 and DB.QuestZones(176, "end") == DB.QuestZones(176, "end"),
  "unknown quests and groupings give nothing; lists are cached")

-- ---- fishing recorder: catches are filed under the zone map, with or without IsFishingLoot
local function catch(n, item, fishingFlag)
  return { fishing = fishingFlag, pos = { uiMap = 1411, x = 50, y = 50 },
           slots = { { itemId = item, name = "Fish", quality = 1, sources = { { guid = "GameObject-0-1-2-3-35591-" .. n } } } } }
end
for i = 1, 6 do R.Record(catch(i, 6303, true)) end
for i = 7, 12 do R.Record(catch(i, 6358, false)) end -- bobber GUID alone also counts as fishing
R.Record(catch(12, 6358, true)) -- the same catch again is not counted twice
check(R.GetLooted("fish", 1411) == 12, "12 catches in Durotar: " .. R.GetLooted("fish", 1411))
check(not R.HasSourceData("objs", 35591), "the bobber is not recorded as an object")
local mine
for _, f in ipairs(DB.GetFished(6303)) do if f.id == 14 then mine = f end end
check(mine and mine.fromRecord and mine.seen == 6 and mine.looted == 12 and mine.chance == 50 and mine.classicChance == 98, "your catches replace the Classic rate for the zone")
local listed = false
for _, s in ipairs(R.ListSources()) do if s.kind == "fish" and s.id == 1411 and s.looted == 12 then listed = true end end
check(listed and R.Stats().catches == 12, "fishing zone listed in My Data")
-- options: fishing and vendor recording can be turned off; the sample size comes from options
local O = Woogle.Options
O.Set("recordFishing", false)
check(R.Record(catch(99, 6303, true)) == 0 and R.GetLooted("fish", 1411) == 12, "no fishing recorded while turned off")
O.Set("recordFishing", true)
O.Set("recordVendors", false)
check(R.RecordMerchant({ npcId = 999777, name = "Test Vendor", full = true, items = { { itemId = 2320, price = 10, numAvailable = -1 } } }) == 0
  and not R.HasVendor(999777), "no vendors recorded while turned off")
O.Set("recordVendors", true)
O.Set("minSamples", 20)
check(R.MIN_SAMPLES == 20, "sample size from options")
O.Set("minSamples", 10)

-- ---- other players' data pooled into lookups (Recorder/Sync.lua -> DB)
local Sync = Woogle.Sync
local classic = DB.GetSources(2589, "drops")
local srcNpc, classicChance = classic[1].id, classic[1].chance
local function peerWith(name, payload)
  local p = Sync.NewPeer(name)
  Sync.MergePayload(p, payload)
  Sync.Peers()[name] = p
  DB.InvalidatePeers()
end
local function find(list, id) for _, e in ipairs(list or {}) do if e.id == id then return e end end end
peerWith("P1-Realm", "d" .. srcNpc .. ":20:1:2589=10,10~d999555:10:1:2589=5,5~d999001:30:1:299999=30,30~f1429:15:1:6358=5,5"
  .. "~v999777:1:1:2320=15,1,0,1,0~n999888:Peer Murloc:7:8~i299777:Peer Pearl:3~e1:1")
peerWith("P2-Realm", "d" .. srcNpc .. ":20:1:2589=10,10~f1429:15:1:6358=5,5~e1:1")
local pooled = find(DB.GetSources(2589, "drops"), srcNpc)
check(pooled.fromCommunity and math.abs(pooled.chance - 50) < 0.01 and pooled.cPlayers == 2 and pooled.cLooted == 40 and pooled.classicChance == classicChance,
  "two players' 20/40 corpses replace the Classic rate: " .. tostring(pooled.chance))
check(not find(DB.GetSources(2589, "drops"), 999555), "a source only one other player saw needs a second")
peerWith("P3-Realm", "d999555:10:1:2589=5,5~e1:1")
local only = find(DB.GetSources(2589, "drops"), 999555)
check(only and only.fromCommunity and only.recordedOnly and math.abs(only.chance - 50) < 0.01, "a source only other players saw")
O.Set("syncMinPlayers", 3)
check(not find(DB.GetSources(2589, "drops"), srcNpc).fromCommunity, "minimum players")
O.Set("syncMinPlayers", 2)
O.Set("syncUse", false)
check(find(DB.GetSources(2589, "drops"), srcNpc).chance == classicChance and not find(DB.GetSources(2589, "drops"), 999555), "Use other players' data off")
O.Set("syncUse", true)
local murloc = find(DB.GetSources(299999, "drops"), 999001)
check(murloc.fromRecord and not murloc.fromCommunity and murloc.chance == 25, "your own rate (12 corpses) still wins")
local thread = find(DB.GetVendors(2320), 999777)
check(thread and thread.fromPeer and thread.price == 15 and thread.paidBy == "P1" and thread.recordedOnly, "a vendor another player visited")
check(DB.GetNpc(999888).name == "Peer Murloc" and DB.GetItem(299777).name == "Peer Pearl" and DB.GetItem(299777).recordedOnly, "names other players recorded")
S.Invalidate()
check(S.Find("peer pearl", 5)[1].id == 299777 and S.FindNpcs("peer murloc", 5)[1].id == 999888, "search finds them")
local fishRow
for _, f in ipairs(DB.GetFished(6358)) do if f.uiMap == 1429 and f.fromCommunity then fishRow = f end end
check(fishRow and math.abs(fishRow.chance - 100 / 3) < 0.01 and DB.GetItem(6358).hasFished, "pooled catches in Elwynn Forest")
local npcLoot = find(DB.GetNpcLoot(srcNpc, "drops"), 2589)
check(npcLoot and npcLoot.fromCommunity and math.abs(npcLoot.chance - 50) < 0.01, "NPC view loot pools too")
-- chat: /woogle sync lists the players; /woogle chat shows a pooled rate in teal with its backing
local said, realChat = {}, DEFAULT_CHAT_FRAME
DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) said[#said + 1] = (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end }
SlashCmdList.WOOGLE("sync")
SlashCmdList.WOOGLE("chat 6358")
DEFAULT_CHAT_FRAME = realChat
local function saidLine(pattern) for _, l in ipairs(said) do if l:find(pattern) then return l end end end
check(saidLine("3 players' data stored") and saidLine("P1%-Realm: 4 sources, 1 vendors"), "/woogle sync lists the players")
check(saidLine("Elwynn Forest 33%% %(2 players 10/30%)"), "/woogle chat shows the pooled catch rate")
check(#Sync.List() == 3 and Sync.Forget("P3") == 1 and #Sync.List() == 2, "forget one player by name")
check(Sync.Forget("all") == 2 and find(DB.GetSources(2589, "drops"), srcNpc).chance == classicChance, "forget everyone: back to Classic")
S.Invalidate()

-- ---- distances: mock world geometry. Elwynn (1429) is 3000x2000 yd with Westfall (1436) right
-- below it on continent 0; Durotar (1411) is on continent 1. The player stands at Elwynn 50,50.
check(DB.PlayerPosition() == nil, "no position without the map API")
CreateVector2D = function(x, y) return { x = x, y = y } end
local MAPS = { [1429] = { 0, 0, 0 }, [1436] = { 0, 0, 2000 }, [1411] = { 1, 0, 0 } }
C_Map.GetWorldPosFromMapPos = function(id, p)
  local m = MAPS[id]
  if not m then return nil end
  return m[1], { x = m[2] + p.x * 3000, y = m[3] + p.y * 2000 }
end
C_Map.GetBestMapForUnit = function() return 1429 end
C_Map.GetPlayerMapPosition = function() return { x = 0.5, y = 0.5 } end
local here = DB.PlayerPosition()
check(here and here.cont == 0 and here.x == 1500 and here.y == 1000 and here.uiMap == 1429, "player world position")
local d, m, ent = DB.DistanceTo({ spawns = { [1429] = { 10, 10, 50, 60 }, [1411] = { 50, 50 } } }, here)
check(d and math.abs(d - 200) < 0.01 and m == 1429 and not ent, "nearest spawn, other continent ignored: " .. tostring(d))
d, m = DB.DistanceTo({ spawns = { [1436] = { 50, 0 } } }, here)
check(d and math.abs(d - 1000) < 0.01 and m == 1436, "spawn in the next zone")
check(DB.DistanceTo({ spawns = { [1411] = { 50, 50 } } }, here) == nil, "other continent: no distance")
check(DB.DistanceTo({ spawns = { [1429] = { 50, 50 } } }, nil) == nil, "no position: no distance")
-- Edwin VanCleef is inside the Deadmines: distance to its entrance (Westfall 42.5,71.7)
d, m, ent = DB.DistanceTo(DB.GetNpc(639), here)
local ex, ey = 0.425 * 3000 - 1500, 2000 + 0.717 * 2000 - 1000
check(d and math.abs(d - math.sqrt(ex * ex + ey * ey)) < 0.01 and m == 1436 and ent, "instance mob: distance to the entrance")
-- services: NPC flags of both sources and titles; the nearest flight master of your side to a place
check(DB.HasService(523, "flight") and DB.HasService(295, "inn") and DB.HasService(2455, "bank") and DB.HasService(8719, "auction")
  and DB.HasService(10063, "stable") and not DB.HasService(295, "bank"), "services: Thor, Farley, Olivia, Fitch, Reggifuz")
check(table.concat(DB.NpcServices(295), ",") == "Innkeeper" and #DB.ServiceNpcs("flight") > 60 and #DB.ServiceNpcs("repair") > 200, "service lists")
local fm, fd = DB.NearestService(DB.GetNpc(234), "flight", 1)
check(fm == 523 and fd and fd < 300, "Gryan Stoutmantle's nearest Alliance flight master: Thor at Sentinel Hill: " .. tostring(fm))
check(DB.NearestService({ spawns = {} }, "flight", 1) == nil, "no place: none")
check(DB.FormatDistance(84.6) == "85 yd" and DB.FormatDistance(1234) == "1.2k yd" and DB.FormatDistance(23456) == "23k yd", "FormatDistance")
CreateVector2D, C_Map.GetWorldPosFromMapPos, C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition = nil, nil, nil, nil
`);
for (const q of ["chat quest the defias brotherhood", "recorder", "chat 299999", "chat cruel barb", "chat coarse thread", "chat 299998", "chat 2321", "chat 299997", "chat 7973", "chat 10940", "chat 19223"]) {
  const out = slash(q);
  console.log(`\n/woogle ${q}\n  ` + out.join("\n  "));
  if (q === "chat 299999" && !out.some((l) => /Test Murloc \[12\] \(Elwynn Forest\) 25% \(you 3\/12\)/.test(l))) failed = true;
  if (q === "chat cruel barb" && !out.some((l) => /Edwin VanCleef.*50% \(you 5\/10\)/.test(l))) failed = true;
  if (q === "recorder" && !out.some((l) => /22 corpses from 2 mobs/.test(l))) failed = true;
  if (q === "chat quest the defias brotherhood" && !out.some((l) => /The Defias Brotherhood \[18\] 1st of \d+/.test(l))) failed = true;
  if (q === "chat quest the defias brotherhood" && !out.some((l) => /The Defias Brotherhood .*\) Dungeon$/.test(l))) { console.error("quest chat: no Dungeon tag"); failed = true; }
  if (q === "recorder" && !out.some((l) => /7 vendors visited, 12 items on sale/.test(l))) failed = true; // (12: the test quartermaster's satchel)
  if (q === "recorder" && !out.some((l) => /reputation discounts seen: Honored 10%/.test(l))) failed = true;
  if (q === "chat 2321" && !out.some((l) => /Amy Davenport \(Redridge Mountains\) 1s \(Mainchar paid 90c at Honored \(-10%\)\)/.test(l))) failed = true;
  if (q === "chat 299997" && !out.some((l) => /Amy Davenport .* ~50c \(Mainchar paid 45c at Honored/.test(l))) failed = true;
  if (q === "chat coarse thread" && !out.some((l) => /Sold by \(\d+/.test(l))) failed = true;
  if (q === "chat 299998" && !out.some((l) => /Tharynn Bouden \(Elwynn Forest\) 50c \(seen\)/.test(l))) failed = true;
  if (q === "chat 7973" && !(out.some((l) => /Contents/.test(l)) && out.some((l) => /Black Pearl.* 4\.0%/.test(l)) && out.some((l) => /Fished/.test(l)))) failed = true;
  if (q === "chat 10940" && !out.some((l) => /Uncommon armor, item level 5-15 x1-2 80%/.test(l))) failed = true;
  if (q === "chat 19223" && !out.some((l) => /Only during Darkmoon Faire/.test(l))) failed = true;
}
run(`Woogle.Recorder.Reset()`);
const afterReset = slash("chat cruel barb");
if (!afterReset.some((l) => /Edwin VanCleef.*20%$/.test(l))) { console.error("reset did not restore Classic rate"); failed = true; }

// ---- loot pools and your own loot: an item only in pools lands in its World drop list, never as a
// recorded-only Dropped by row (the recorder files it under "drops"; DB sorts it out)
run(`
local R, DB = Woogle.Recorder, Woogle.DB
local function check(cond, msg) if not cond then error("pool recorder test: " .. msg, 2) end end
local function findIn(list, id) for _, x in ipairs(list or {}) do if x.id == id then return x end end end
local function guid(npc, n) return "Creature-0-1-0-0-" .. npc .. "-" .. n end
local onlyId
for id in pairs(WoogleData.itemX[25]) do if not WoogleData.items[id][7] and (not onlyId or id < onlyId) then onlyId = id end end
local onlyPool = DB.GetItemPools(onlyId)[1]
local om = onlyPool.pool.mobs[1].id
for i = 1, 10 do
  local slots = { { sources = { { guid = guid(om, 7000 + i) } } } }
  if i == 1 then slots[2] = { itemId = onlyId, name = DB.GetItem(onlyId).name, quality = 2, sources = { { guid = guid(om, 7000 + i) } } } end
  R.Record({ slots = slots })
end
local mine = findIn(DB.GetSources(onlyId, "pool"), om)
-- 1 in 10 corpses is no rate for a world drop: the row shows your counts and keeps the Classic chance
-- until enough kills across the pool's mobs add up (POOL_MIN_EXPECTED sightings expected)
check(mine and mine.looted == 10 and mine.seen == 1 and mine.classicChance and mine.chance == mine.classicChance
  and not mine.fromRecord and not mine.recordedOnly, "your loot from a pool's mob: your counts on its World drop row")
local s0 = DB.GetSources(onlyId, "pool").summary
check(s0 and s0.own.corpses == 10 and s0.own.seen == 1 and s0.own.expected < DB.POOL_MIN_EXPECTED and not s0.source, "too few kills: no pool rate yet")
check(#(DB.GetSources(onlyId, "drops") or {}) == 0 and not DB.GetItem(onlyId).hasDrops and DB.GetItem(onlyId).hasPool, "and no Dropped by of its own")
local npcRow = findIn(DB.GetNpcLoot(om, "drops"), onlyId)
check(npcRow and npcRow.pool and npcRow.classicChance > 0 and not npcRow.recordedOnly, "NPC loot: a pool item you looted has the pool's chance")
local tip = table.concat(__runTooltip(onlyId), "\\n")
check(tip:find("World drop") and tip:find(onlyPool.pool.label, 1, true), "tooltip: World drop line with the pool")
local said, realChat = {}, DEFAULT_CHAT_FRAME
DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) said[#said + 1] = (t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end }
SlashCmdList.WOOGLE("chat " .. onlyId)
DEFAULT_CHAT_FRAME = realChat
local all = table.concat(said, "\\n")
check(all:find("World drop %(%d+ mobs in %d+ loot pool") and all:find(onlyPool.pool.label, 1, true), "/woogle chat: World drop lines")
check(not all:find("0%.00%%"), "tiny chances are not shown as 0.00%")
-- other players' loot from a pool's mob lands on its World drop row too: sync shares it per mob,
-- like any drop, and DB sorts it into World drop or Dropped by
local Sync = Woogle.Sync
local om2 -- the pool mob most likely to drop it (a realistic farm), other than the one looted above
for _, s in ipairs(DB.GetSources(onlyId, "pool")) do if s.id ~= om then om2 = s.id break end end
local inPools = {}
for _, s in ipairs(DB.GetSources(onlyId, "pool")) do inPools[s.id] = true end
local outside
for id in pairs(WoogleData.npcs) do if not inPools[id] and (not outside or id < outside) then outside = id end end
WoogleDB.sync = { peers = {} }
for _, who in ipairs({ "P1-Realm", "P2-Realm" }) do
  local p = Sync.NewPeer(who)
  Sync.MergePayload(p, "d" .. om2 .. ":20:1:" .. onlyId .. "=2,2~d" .. outside .. ":20:1:" .. onlyId .. "=1,1~e1:1")
  WoogleDB.sync.peers[who] = p
end
DB.InvalidatePeers()
local theirs = findIn(DB.GetSources(onlyId, "pool"), om2)
check(theirs and theirs.cLooted == 40 and theirs.cSeen == 4 and theirs.cPlayers == 2 and theirs.classicChance, "other players' loot from a pool's mob is on its World drop row")
check(not findIn(DB.GetSources(onlyId, "pool"), outside), "a mob outside the pools stays out of World drop")
local other = findIn(DB.GetSources(onlyId, "drops"), outside)
check(other and other.peerOnly and other.fromCommunity and other.chance == 5, "and is a pooled Dropped by row (2 of 40)")
check(not findIn(DB.GetSources(onlyId, "drops"), om2), "the pool's mob is not a Dropped by row")
local npcPeer = findIn(DB.GetNpcLoot(om2, "drops"), onlyId)
check(npcPeer and npcPeer.pool and npcPeer.fromCommunity and npcPeer.classicChance > 0, "NPC view: a pool item other players looted, with the pool's chance")
WoogleDB.sync.peers = {}
DB.InvalidatePeers()
R.Reset()

-- ---- loot counted per pool: kills of all an item's pool mobs together scale every row
local c2 = findIn(DB.GetSources(onlyId, "pool"), om2).chance -- nobody looted: the plain Classic list
local n2 = math.ceil(2000 / c2) -- about 20 sightings expected
WoogleDB.rec.drops[om2] = { n = n2, t = 1, i = { [onlyId] = { 5, 5 } } }
R.Init(WoogleDB)
local scaled = DB.GetSources(onlyId, "pool")
local v = scaled.summary
local want = (5 + DB.POOL_PRIOR) / (n2 * c2 / 100 + DB.POOL_PRIOR)
check(v and v.source == "own" and v.own.corpses == n2 and v.own.seen == 5 and math.abs(v.ratio - want) < 1e-9, "your pool rate: 5 seen where ~20 expected")
for _, e in ipairs(scaled) do
  check(math.abs(e.chance - e.classicChance * v.ratio) < 1e-9 and e.fromRecord and e.poolScaled == "own", "every row scaled, looted or not: " .. e.id)
end
check(findIn(scaled, om).looted == nil, "a mob you never looted has no counts but is scaled")
check(table.concat(__runTooltip(onlyId), "\\n"):find("You: 5 in " .. n2 .. " corpses"), "tooltip: your pool counts")
local stats = DB.GetPoolStats(onlyPool.pool.id)
check(stats and stats.own.corpses == n2 and stats.own.seen >= 5 and stats.own.expected > 0 and stats.pool == onlyPool.pool, "pool stats over all its items")
-- per pool and not per item: the same counts against another item of the pool
-- other players: their per-mob counts (sync already shares them) give a teal pool rate when yours are too few
R.Reset()
WoogleDB.sync = { peers = {} }
for _, who in ipairs({ "P1-Realm", "P2-Realm" }) do
  local p = Sync.NewPeer(who)
  Sync.MergePayload(p, "d" .. om2 .. ":" .. n2 .. ":1:" .. onlyId .. "=3,3~e1:1")
  WoogleDB.sync.peers[who] = p
end
DB.InvalidatePeers()
local pooled = DB.GetSources(onlyId, "pool")
local pv = pooled.summary
check(pv and pv.source == "community" and pv.players == 2 and pv.all.corpses == 2 * n2 and pv.all.seen == 6 and pv.own.corpses == 0,
  "other players' kills give a pooled rate: " .. tostring(pv and pv.source) .. " players " .. tostring(pv and pv.players)
  .. " corpses " .. tostring(pv and pv.all.corpses) .. "/" .. 2 * n2 .. " seen " .. tostring(pv and pv.all.seen))
for _, e in ipairs(pooled) do check(e.fromCommunity and not e.fromRecord, "pooled rows in teal") end
local ps = DB.GetPoolStats(onlyPool.pool.id)
check(ps.all.corpses == 2 * n2 and ps.players == 2 and ps.own.corpses == 0, "pool stats with other players")
-- kills where the item did not drop count too: a recorder with corpses and no items, sent over the
-- sync protocol itself (BuildPayload -> MergePayload), lowers the pooled rate
local quiet = { drops = { [om2] = { n = 1000, t = 5, i = {} } }, skin = {}, pick = {}, objs = {}, fish = {}, vend = {}, names = {}, items = {}, pos = {}, opos = {} }
local payload = Sync.BuildPayload(quiet, 0)
check(payload:find("^d" .. om2 .. ":1000:5:"), "a mob with kills and no items is in the payload: " .. payload)
local p3 = Sync.NewPeer("P3-Realm")
Sync.MergePayload(p3, payload)
WoogleDB.sync.peers["P3-Realm"] = p3
DB.InvalidatePeers()
local pv3 = DB.GetSources(onlyId, "pool").summary
check(pv3.players == 3 and pv3.all.corpses == 2 * n2 + 1000 and pv3.all.seen == 6 and pv3.ratio < pv.ratio, "empty kills from a third player lower the rate")
WoogleDB.sync.peers = {}
DB.InvalidatePeers()
check(not DB.GetSources(onlyId, "pool").summary, "nobody looted any of them: the plain Classic list")

-- ---- QuestieDB Forever sources without a chance ("npc:?"): Bruuz's Dorsal Fin from Bruuz
R.Reset()
local fin = DB.GetSources(253710, "drops")
check(#fin == 1 and fin[1].id == 209797 and fin[1].unknown and fin[1].chance == DB.UNKNOWN_CHANCE, "Bruuz drops the fin, chance unknown")
check(DB.GetItem(253710).hasDrops, "an item with only unknown-chance sources has drops")
local finTip = table.concat(__runTooltip(253710), " | ")
check(finTip:find("Bruuz") and finTip:find("%?"), "tooltip lists Bruuz with a ?: " .. finTip)
local bruuzLoot = findIn(DB.GetNpcLoot(209797, "drops"), 253710)
check(bruuzLoot and bruuzLoot.unknown and bruuzLoot.chance == DB.UNKNOWN_CHANCE, "NPC view: Bruuz's fin, chance unknown")
-- your own loot counts from the first corpse (no Classic chance to wait for)
WoogleDB.rec.drops[209797] = { n = 2, t = 1, i = { [253710] = { 1, 1 } } }
R.Init(WoogleDB)
local own = DB.GetSources(253710, "drops")[1]
check(own.fromRecord and own.chance == 50 and own.classicChance == DB.UNKNOWN_CHANCE, "own rate after 2 corpses: " .. tostring(own.chance))
check(findIn(DB.GetNpcLoot(209797, "drops"), 253710).fromRecord, "NPC view: own rate after 2 corpses")
R.Reset()
-- reward items of a Forever-new quest (QuestieDB: no counts, reward or choice not known)
local gate = DB.GetQuest(97222)
local sharp
for _, r in ipairs(gate.rewards) do if r.id == 414 then sharp = r end end
check(gate.isNewInForever and sharp and sharp.kind == "reward" and sharp.count == 0, "Gatehouse Goods rewards Dalaran Sharp (kind reward, no count)")
local sharpQuest = findIn(DB.QuestsForItem(414), 97222)
check(sharpQuest and sharpQuest.rel == "reward", "Dalaran Sharp lists Gatehouse Goods as a reward quest")
-- first time and updates (UI/Welcome.lua, pure): the setup for a new player, what's new after an
-- update (since the version seen; a player from before: this version's), nothing when seen
do
  local W = Woogle.Welcome
  check(W.Decide({}, "0.14.0") == "setup", "a new player gets the setup")
  local what, list = W.Decide({ rec = { corpses = 5 } }, "0.14.0", true)
  check(what == "news" and #list == 1 and list[1].version == "0.14.0", "a player from before: this version's news")
  what, list = W.Decide({ rec = { corpses = 5 }, welcome = { seen = "0.13.0" } }, "0.15.0", true)
  check(what == "news" and #list == 2 and list[1].version == "0.15.0" and list[2].version == "0.14.0", "news since the version seen")
  check(W.Decide({ rec = { corpses = 5 }, welcome = { seen = "0.15.0" } }, "0.15.0", true) == nil, "nothing new")
  check(W.Decide({ rec = { corpses = 5 } }, "0.14.0", false) == nil, "the option turns the news off")
  check(W.Decide({ options = { tooltip = false } }, "0.14.0") ~= "setup", "options set: not new")
  -- this release's changes show in this release: the changelog's newest entry is the TOC's version,
  -- dated, and a player updating from the last one gets its popup
  check(Woogle.Changelog[1].version == "${tocVersion}" and Woogle.Changelog[1].date ~= nil and #Woogle.Changelog[1].highlights > 0,
    "UI/Changelog.lua's newest entry is Woogle.toc's version (${tocVersion}), dated, with highlights")
  local upd, updList = W.Decide({ rec = { corpses = 5 }, welcome = { seen = Woogle.Changelog[2].version } }, "${tocVersion}", true)
  check(upd == "news" and updList[1].version == "${tocVersion}", "an update to ${tocVersion} shows its news")
  upd, updList = W.Decide({ rec = { corpses = 5 } }, "${tocVersion}", true)
  check(upd == "news" and #updList == 1 and updList[1].version == "${tocVersion}", "a player from before the setup: this version's news")
  -- the What's new page's lines: the version you have marked, the next one ahead of it
  local lines = Woogle.NewsPage.Lines("0.14.0")
  local all = {}
  for _, l in ipairs(lines) do all[#all + 1] = l.text end
  all = table.concat(all, "|")
  check(lines[1].kind == "version" and lines[1].text:find("0.15.0") and lines[1].text:find("coming next") and all:find("0.14.0  |cff33ff99(you have this one)", 1, true),
    "What's new lines")
  -- the options list: every control's value is readable, every parent comes before its child
  local seen = {}
  for _, e in ipairs(Woogle.Options.Spec()) do
    if e.kind and e.kind ~= "button" then
      check(e.get ~= nil or Woogle.Options.DEFAULTS[e.key] ~= nil or (e.extra and e.extra.default ~= nil), "option " .. e.key .. " has a value")
      check(not e.parent or seen[e.parent], "option " .. e.key .. "'s parent comes first")
      seen[e.key] = true
    end
  end
end
-- /woogle export: a cleaned copy of the recorder's data; no character names, times, lists or other
-- players' data; the same anonymous id every time
do
  local X = Woogle.Export
  local db = { rec = { drops = { [448] = { n = 12, t = 1, i = { [2589] = { 5, 7, 99 } } } },
                       vend = { [1250] = { full = true, t = 5, i = { [159] = { p = 5, s = 1, w = "Spenny-Realm", r = 4, t = 9 } } } },
                       quests = { [176] = { n = "Hogger", r = "c:2589:1", x = 870, xl = 11, t = 77 } },
                       names = { [999] = { "Someone New", 5, 6 } }, seen = { n = { [448] = 1 } } },
               lists = { { name = "mine" } }, sync = { peers = { ["Bob-Realm"] = {} } }, options = { x = 1 } }
  local out, n = X.Build(db, { now = 1700000000, version = "0.14.0" })
  check(n == 3 and out.format == 1 and out.exported == 1700000000 and out.id == db.exportId and #out.id == 16, "export: three records, an id")
  check(out.drops[448].n == 12 and out.drops[448].i[2589][1] == 5 and out.drops[448].i[2589][3] == nil and out.drops[448].t == nil, "drop counts without times")
  local v = out.vend[1250].i[159]
  check(out.vend[1250].full and v.p == 5 and v.r == 4 and v.w == nil and v.t == nil, "vendor items without who bought them")
  check(out.quests[176].r == "c:2589:1" and out.quests[176].t == nil and out.names[999][1] == "Someone New", "quests and new NPCs")
  check(out.lists == nil and out.sync == nil and out.options == nil and out.seen == nil, "no lists, settings, shared data or sightings")
  check(X.Build(db, {}).id == out.id, "the same id next time")
end
-- an item whose vendors differ: each vendor's own reputation (a Forever faction's Alliance and Horde
-- halves); the item is a reward of both
do
  local byNpc = {}
  for _, v in ipairs(DB.GetVendors(262896)) do byNpc[v.id] = v end
  local a, h = byNpc[256672], byNpc[256742]
  check(a and h and a.repFaction == 2587 and h.repFaction == 2586 and a.requirement and a.requirement:find("Honored")
    and a.cost and a.cost[1], "per-vendor reputation for item 262896")
  local inBoth = 0
  for _, fid in ipairs({ 2586, 2587 }) do
    for _, r in ipairs(DB.GetFactionRewards(fid)) do if r.id == 262896 then inBoth = inBoth + 1 end end
  end
  check(inBoth == 2, "a reward of both factions")
end
-- world events: one per name, Classic's schedule (on now or next), what each brings
do
  local hallow
  for _, ev in ipairs(DB.GetEvents()) do if ev.name == "Hallow's End" then hallow = ev end end
  check(hallow and #hallow.ids >= 2 and #hallow.times == 1 and hallow.times[1].holiday == 324, "Hallow's End: one event of several ids, its holiday's schedule")
  -- 2026: starts 18 Oct 20:00 (UTC) yearly from 2020, 15 days
  local s, f, on = DB.EventWindow(hallow, 1792000000) -- 14 Oct 2026
  check(not on and f - s == 15 * 86400 and s > 1792000000 and s - 1792000000 < 10 * 86400, "next Hallow's End, in a few days: " .. tostring(s))
  local s2, _, on2 = DB.EventWindow(hallow, s + 3600)
  check(on2 and s2 == s, "on during it")
  local m = DB.EventMembers(hallow)
  check(#m.npcs > 5 and #m.quests >= 1 and #m.objects > 0, "Hallow's End brings NPCs, quests, objects: " .. #m.npcs .. "/" .. #m.quests .. "/" .. #m.objects)
  local lunar
  for _, ev in ipairs(DB.GetEvents()) do if ev.name == "Lunar Festival" then lunar = ev end end
  check(lunar and DB.EventWindow(lunar, 1792000000) == nil, "the Lunar Festival follows the moon: no fixed schedule")
end
-- item sets: pieces and bonuses with their values filled in; the item knows its set
do
  local setId = DB.ItemSetOf(16702)
  local set = DB.GetItemSet(setId)
  check(set and set.name == "Dreadmist Raiment" and #set.items == 8 and DB.GetItem(16702).itemSet == setId, "Dreadmist Raiment: 8 pieces")
  local three
  for _, b in ipairs(set.bonuses) do if b.count == 3 then three = b end end
  check(three and three.text:find("up to 18") and not three.ask, "a bonus with its value filled in: " .. tostring(three and three.text))
  local augur = DB.GetItemSet(DB.ItemSetOf(19609))
  check(augur and augur.bonuses[1].text == "Restores 4 mana per 5 sec.", "Augur's Regalia 2-piece bonus")
  check(DB.ItemSetOf(2589) == nil and DB.GetItem(2589).itemSet == nil, "Linen Cloth is in no set")
end
-- instances: bosses in fight order, what it takes to enter; a zone's notable drops
do
  local function key(name) for _, z in ipairs(DB.GetZones()) do if z.name == name then return z.key end end end
  local dm = DB.InstanceInfo(key("The Deadmines"))
  check(dm and #dm.bosses == 8 and DB.GetNpc(dm.bosses[1].id).name == "Rhahk'Zor" and dm.bosses[8].id == 639 and dm.level == 10, "Deadmines bosses and level")
  local ony = DB.InstanceInfo(key("Onyxia's Lair"))
  check(ony and ony.items[1] == 16309 and ony.level == 50, "Onyxia's Lair needs the Drakefire Amulet")
  local mc = DB.InstanceInfo(key("Molten Core"))
  check(mc and mc.shortcuts[1] == 7848 and #mc.quests == 0, "Molten Core: Attunement to the Core is a shortcut, not a requirement")
  local brd, named = DB.InstanceInfo(key("Blackrock Depths")), false
  for _, b in ipairs(brd.bosses) do if b.name == "The Seven" then named = true end end
  check(named, "an encounter with no single NPC keeps its name")
  check(DB.InstanceInfo(key("Elwynn Forest")) == nil, "zones have no bosses")
  local barb
  for _, x in ipairs(DB.ZoneDrops(key("The Deadmines"))) do if x.id == 5191 then barb = x end end
  check(barb and barb.npc == 639 and barb.chance > 0, "Cruel Barb drops from VanCleef")
  local n = #DB.ZoneDrops(key("The Deadmines"))
  check(n > 20 and n < 100, "only the Deadmines' own drops, not world drops: " .. n)
end
-- the build date, stored in UTC, on your own clock (summer time too); the stored day without time()
do
  local g = Woogle.data.meta.generated
  check(DB.BuiltDate() == g:sub(1, 10), "build date without the game's time functions")
  time, date = os.time, os.date
  Woogle.data.meta.generated = "2026-12-18T00:53:28.678Z"
  check(DB.BuiltDate(true) == os.date("%Y-%m-%d %H:%M", 1797555208), "build date in local time: " .. DB.BuiltDate(true))
  Woogle.data.meta.generated = "2026-07-01T03:30:00Z"
  check(DB.BuiltDate(true) == os.date("%Y-%m-%d %H:%M", 1782876600), "build date in summer: " .. DB.BuiltDate(true))
  Woogle.data.meta.generated = g
  time, date = nil, nil
end
`);

if (failed) { console.error("\nTEST FAILED"); process.exit(1); }
console.log("\ntest-lua: OK");
