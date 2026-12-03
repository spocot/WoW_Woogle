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
Enum = { TooltipDataType = { Item = 0 } }
C_Map = { GetMapInfo = function(id) return { name = "map" .. id } end }
UnitFactionGroup = function() return "Alliance" end
unpack = unpack or table.unpack
-- like the client: keeps empty fields and returns every part
strsplit = function(sep, s) local t = {} for p in string.gmatch(s .. sep, "(.-)" .. sep:gsub("%p", "%%%0")) do t[#t+1] = p end return unpack(t) end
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
const toc = fs.readFileSync(path.join(root, "Woogle.toc"), "utf8").split(/\r?\n/).filter((l) => l && !l.startsWith("##") && !l.startsWith("#"));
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
WoogleDB = nil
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
check(mob and mob.name == "Test Murloc" and mob.spawns and mob.spawns[1429] and #mob.spawns[1429] == 12, "recorded mob name/positions")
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
-- My Loot listing and ranking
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
local silk = DB.GetFoundIn(4306)
check(silk[1] and silk[1].min == 2 and silk[1].max == 8 and DB.FormatCount(silk[1].min, silk[1].max) == "2-8", "container counts: 2-8 Silk Cloth")
local deItem
for id, row in pairs(WoogleData.items) do if row[22] == 1 then deItem = id break end end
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
check(listed and R.Stats().catches == 12, "fishing zone listed in My Loot")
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
local d, m, ent = DB.DistanceTo({ spawns = { [1429] = { { 10, 10 }, { 50, 60 } }, [1411] = { { 50, 50 } } } }, here)
check(d and math.abs(d - 200) < 0.01 and m == 1429 and not ent, "nearest spawn, other continent ignored: " .. tostring(d))
d, m = DB.DistanceTo({ spawns = { [1436] = { { 50, 0 } } } }, here)
check(d and math.abs(d - 1000) < 0.01 and m == 1436, "spawn in the next zone")
check(DB.DistanceTo({ spawns = { [1411] = { { 50, 50 } } } }, here) == nil, "other continent: no distance")
check(DB.DistanceTo({ spawns = { [1429] = { { 50, 50 } } } }, nil) == nil, "no position: no distance")
-- Edwin VanCleef is inside the Deadmines: distance to its entrance (Westfall 42.5,71.7)
d, m, ent = DB.DistanceTo(DB.GetNpc(639), here)
local ex, ey = 0.425 * 3000 - 1500, 2000 + 0.717 * 2000 - 1000
check(d and math.abs(d - math.sqrt(ex * ex + ey * ey)) < 0.01 and m == 1436 and ent, "instance mob: distance to the entrance")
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
  if (q === "recorder" && !out.some((l) => /7 vendors visited, 11 items on sale/.test(l))) failed = true;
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

if (failed) { console.error("\nTEST FAILED"); process.exit(1); }
console.log("\ntest-lua: OK");
