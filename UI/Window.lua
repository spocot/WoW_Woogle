-- Search window with two views:
--   Items:   search items -> source tabs -> filterable, sortable rows that pin spawns on the map.
--   My Loot: search mobs/nodes you have looted -> the items you got, with counts and drop %.
-- Layout: search box and results in a left sidebar, the selection's details on the right; both
-- lists grow with the window. A back button walks every view's history.
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM
local DB, Search = ns.DB, ns.Search
local UI = {}
ns.UI = UI

local DEFAULT_W, DEFAULT_H = 900, 600
local MIN_W, MIN_H = 780, 420
local LAYOUT_VERSION = 2 -- sizes saved by the old top/bottom layout are not reused
local SIDEBAR_W = 270            -- default sidebar width; drag the divider to change it (saved)
local SIDEBAR_MIN, DETAILS_MIN = 180, 440
local PAD_L, PAD_R, GAP = 20, 20, 16 -- window edge, window edge, sidebar-to-details gap
local TAB_H, TAB_GAP = 22, 4
local RESULT_RIGHT_W = { items = 72, mobs = 78, quests = 104, zones = 74 } -- right-hand text in result rows
local HISTORY_MAX = 50
local RESULT_H = 20
local SOURCE_H = 22
local BOTTOM_RESERVE = 54 -- note + credit under the source list
local COL = { chance = 56, zone = 150, level = 44, req = 36, dist = 50 } -- fixed column widths; name takes the rest
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
-- Tabs per view: `label` in Items, `mobLabel` in My Loot (nil = not shown there). The Quests view
-- has no tabs: a grid of panels (renderQuestGrid) replaces the list while a quest is shown.
local KINDS = { -- `npcLabel`: the NPCs view
  { key = "drops", label = "Dropped by", mobLabel = "Loot", npcLabel = "Drops" },
  -- every mob that drops it through a loot pool (a world-drop table many mobs share, DB.GetItemPools)
  { key = "pool", label = "World drop" },
  { key = "objs", label = "Contained in", mobLabel = "Gathered" },
  { key = "skin", label = "Skinned", mobLabel = "Skinned", npcLabel = "Skinning" },
  { key = "pick", label = "Pickpocket", mobLabel = "Pickpocket", npcLabel = "Pickpocket" },
  { key = "fish", label = "Fished", mobLabel = "Caught" },
  { key = "found", label = "Found in" },
  { key = "vend", label = "Sold by", mobLabel = "Sells", npcLabel = "Sells" },
  { key = "trains", npcLabel = "Trains" },
  { key = "made", label = "Created By" },
  { key = "used", label = "Used In" },
  { key = "contents", label = "Contents" },
  { key = "de", label = "Disenchants" },
  { key = "defrom", label = "Disenchanted from" },
  { key = "quests", label = "Quests", npcLabel = "Quests" },
  -- the Zones view (`zoneLabel`): a zone's quests, mobs, NPCs with a role, herbs/veins/chests, fish
  { key = "zquests", zoneLabel = "Quests" },
  { key = "zmobs", zoneLabel = "Mobs" },
  { key = "znpcs", zoneLabel = "NPCs" },
  { key = "zgather", zoneLabel = "Gathering" },
  { key = "zfish", zoneLabel = "Fishing" },
}
-- The NPCs view (search any NPC; its drops, wares, trainer spells, quests). Its functions are
-- defined further down; one table rather than many locals (Lua 5.1 allows 200 per file chunk).
local Npc = {}
-- The Quests view's sidebar filters: your quest log (search within it, by zone and status) or all
-- quests. One table, like Npc, to spare file-level locals.
local QuestLog = {}
-- The Zones view (a zone's or instance's quests, mobs, NPCs, herbs/veins/chests and fish).
local Zone = {}
-- Items-view tabs whose rows are other items (click opens that item) or disenchant groups
local ITEM_LIST_KINDS = { found = true, contents = true, de = true, defrom = true }
-- Column header labels per mode.
local COLUMN_LABELS = {
  src = { name = "Source", level = "Lvl", zone = "Zone", dist = "Dist", chance = "Chance" },
  used = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Needs" },
  made = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Makes" },
  mob = { name = "Item", level = "Qty", zone = "Seen", chance = "Drop %" },
  vend = { name = "Vendor", level = "Stock", zone = "Zone", dist = "Dist", chance = "Price" },
  mobvend = { name = "Item", level = "Stack", zone = "Stock", chance = "Price" },
  quests = { name = "Quest", level = "Lvl", zone = "Zone", chance = "Role" },
  fish = { name = "Where", level = "", zone = "Zone", chance = "Chance" },
  found = { name = "Container", level = "Count", zone = "Also from", chance = "Chance" },
  contents = { name = "Item", level = "Count", zone = "Also from", chance = "Chance" },
  de = { name = "Material", level = "Count", zone = "Also from", chance = "Chance" },
  defrom = { name = "Disenchanting", level = "Count", zone = "", chance = "Chance" },
  npcloot = { name = "Item", level = "", zone = "Also from", chance = "Chance" },
  npcvend = { name = "Item", level = "Stock", zone = "Requires", chance = "Price" },
  trains = { name = "Spell", level = "Lvl", zone = "Skill", chance = "Cost" },
  zquests = { name = "Quest", level = "Lvl", req = "Req", zone = "Starts at", chance = "Side" },
  zmobs = { name = "Mob", level = "Lvl", zone = "Rank", dist = "Dist", chance = "" },
  znpcs = { name = "NPC", level = "Lvl", zone = "Role", dist = "Dist", chance = "" },
  zgather = { name = "Herb, vein or chest", level = "", zone = "Spawns here", dist = "Dist", chance = "" },
  zfish = { name = "Catch", level = "", zone = "Where", chance = "Chance" },
  -- quest Details: no column header bar (each section row labels its own columns); Req column shown
  qdetail = { name = "", level = "", req = "", zone = "", chance = "" },
}
local QUEST_ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
local SIDE_TAG = { [0] = "", [1] = "|cff3399ffA|r", [2] = "|cffff3333H|r" }
local ICON_MOB = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local ICON_OBJ = "Interface\\Icons\\INV_Ore_Copper_01"
local ICON_FISH = "Interface\\Icons\\Trade_Fishing"
-- what one loot of a My Loot source is called
local LOOTED_NOUN = { npc = "corpses", obj = "opens", fish = "catches" }
-- My Loot filters (sidebar): source type, how recently updated, and the order
local LOOT_TYPES = { { "all", "All types" }, { "mob", "Mobs" }, { "obj", "Nodes & chests" }, { "vendor", "Vendors" }, { "fish", "Fishing" } }
local LOOT_WITHIN = { { 0, "Any time" }, { 3600, "Last hour" }, { 86400, "Last 24 hours" }, { 7 * 86400, "Last 7 days" }, { 30 * 86400, "Last 30 days" } }
local LOOT_SORTS = { { "recent", "Recent" }, { "looted", "Most looted" }, { "name", "Name" } }
local LOOT_FILTER_H = 48 -- height of the My Loot filter rows above the results

local function now() return (time and time()) or (os and os.time and os.time()) or 0 end
-- 0 -> "", 40 s -> "now", "5m ago", "3h ago", "2d ago", "3w ago", then the date
local function fmtAgo(t)
  if not t or t <= 0 then return "" end
  local d = now() - t
  if d < 60 then return "now" end
  if d < 3600 then return math.floor(d / 60) .. "m ago" end
  if d < 86400 then return math.floor(d / 3600) .. "h ago" end
  if d < 14 * 86400 then return math.floor(d / 86400) .. "d ago" end
  if d < 60 * 86400 then return math.floor(d / (7 * 86400)) .. "w ago" end
  return date and date("%b %d", t) or ""
end
local function fmtWhen(t) return (t and t > 0 and date) and date("%Y-%m-%d %H:%M", t) or nil end
-- The colour key under a list: blue = your own rates (what = "loot", "catches"), teal = pooled from
-- other players (Recorder/Sync.lua). Empty when the list has neither.
local function legend(list, what)
  local own, pooled = false, false
  for _, e in ipairs(list) do
    if e.fromRecord then own = true end
    if e.fromCommunity then pooled = true end
  end
  return (own and (" |cff33ccffBlue|r = rate from your own " .. what .. ".") or "")
    .. (pooled and " |cff40e0d0Teal|r = pooled with other players." or "")
end

local frame
local state = {
  view = "items",            -- "items" | "mobs" | "quests" | "npcs" | "zones"
  results = {},              -- current view's search results
  item = nil,                -- selected item (Items view)
  mob = nil,                 -- selected source (My Loot view): { kind = "npc"|"obj", id =, name = }
  quest = nil,               -- selected quest (Quests view), from DB.GetQuest
  npc = nil,                 -- selected NPC (NPCs view): { id =, name = }
  npcData = nil,             -- the selected NPC's lists, built once per selection (Npc.load)
  npcFilter = "all",         -- NPCs sidebar filter (saved)
  -- Quests sidebar: "log" (your quest log, searched and filtered here) or "all" (every quest);
  -- zone = one of the log's headers ("" all); status = "all" | "ready" | "active" (scope, status saved)
  questFilter = { scope = "log", zone = "", status = "all" },
  zone = nil,                -- selected zone (Zones view), from DB.GetZone
  zoneData = nil,            -- its lists, built once per selection (Zone.load)
  zoneFilter = "all",        -- Zones sidebar filter: "all" | "zone" | "instance" | "city" (saved)
  kind = "drops",            -- current tab
  kinds = { items = "drops", mobs = "drops", quests = "qdetail", npcs = "drops", zones = "zquests" },
  query = "", queries = { items = "", mobs = "", quests = "", npcs = "", zones = "" },
  all = {},                  -- every row of the current item/source and tab, enriched
  sources = {},              -- after filter + sort
  more = 0,
  sorts = { src = { key = "chance", desc = true }, used = { key = "level", desc = false },
            made = { key = "level", desc = false }, mob = { key = "chance", desc = true },
            vend = { key = "dist", desc = false }, mobvend = { key = "name", desc = false },
            quests = { key = "chance", desc = false }, qdetail = { key = "order", desc = false },
            fish = { key = "chance", desc = true }, found = { key = "chance", desc = true }, contents = { key = "chance", desc = true },
            de = { key = "chance", desc = true }, defrom = { key = "chance", desc = true },
            npcloot = { key = "chance", desc = true }, npcvend = { key = "name", desc = false }, trains = { key = "order", desc = false },
            zquests = { key = "level", desc = false }, zmobs = { key = "level", desc = false }, znpcs = { key = "zone", desc = false },
            zgather = { key = "name", desc = false }, zfish = { key = "chance", desc = true } },
  filter = { zone = nil, text = "", hideFriendly = false, hideSoD = false, hideOtherFaction = false, hideDone = false },
  loot = { kind = "all", within = 0, sort = "recent" }, -- My Loot sidebar filters (saved)
  lootTotal = 0,             -- My Loot sources before filters
  history = {},              -- { view, id, mobKind, kind, query }, newest last
}

local function mode()
  if state.view == "mobs" then return state.kind == "vend" and "mobvend" or "mob" end
  if state.view == "quests" or state.view == "zones" then return state.kind end
  if state.view == "npcs" then
    if state.kind == "vend" then return "npcvend" end
    if state.kind == "trains" or state.kind == "quests" then return state.kind end
    return "npcloot"
  end
  if state.kind == "used" or state.kind == "made" or state.kind == "quests" or state.kind == "vend" or state.kind == "fish"
    or ITEM_LIST_KINDS[state.kind] then return state.kind end
  return "src"
end
local function isRecipeMode() local m = mode() return m == "used" or m == "made" end
local function isVendorMode() local m = mode() return m == "vend" or m == "mobvend" end
local function currentSort() return state.sorts[mode()] end
local function allLabel() return isRecipeMode() and "All professions" or "All zones" end

local function db()
  WoogleDB = WoogleDB or {}
  WoogleDB.window = WoogleDB.window or {}
  WoogleDB.ui = WoogleDB.ui or {}
  return WoogleDB
end

local function fmtChance(c)
  if c < 0 then return "?" end -- a source without a known chance (DB.UNKNOWN_CHANCE)
  if c >= 10 then return string.format("%d%%", math.floor(c + 0.5)) end
  if c >= 1 then return string.format("%.1f%%", c) end
  -- world drops (loot pools) go far below 0.01%: "0.004%", not "0.00%"
  if c >= 0.01 or c <= 0 then return string.format("%.2f%%", c) end
  if c >= 0.001 then return string.format("%.3f%%", c) end
  return "<0.001%"
end
-- "Classic data: 12%" in a source tooltip; sources QuestieDB lists without a chance say so instead
local function classicDataLine(c, quest)
  if c < 0 then
    GameTooltip:AddLine("No drop chance in open data yet (Forever source from QuestieDB)", 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine("Classic data: " .. fmtChance(c) .. (quest and " (quest drop)" or ""), 0.9, 0.9, 0.9)
  end
end
local function qcolor(name, q) return "|cff" .. (QUALITY_HEX[q or 1] or "ffffff") .. name .. "|r" end
local function itemIcon(id)
  local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
  if not icon and GetItemIcon then icon = GetItemIcon(id) end
  return icon or 134400 -- INV_Misc_QuestionMark
end
local function itemLink(item)
  if C_Item and C_Item.GetItemInfo then
    local _, link = C_Item.GetItemInfo(item.id)
    if link then return link end
  end
  return "|cff" .. (QUALITY_HEX[item.quality or 1] or "ffffff") .. "|Hitem:" .. item.id .. "::::::::1:::::::::|h[" .. item.name .. "]|h|r"
end
local function recorder() return ns.Recorder and ns.Recorder.IsReady() and ns.Recorder or nil end
local EVENT_HEX = "ff9933"
local function eventTag(name) return name and (" |cff" .. EVENT_HEX .. name .. "|r") or "" end
-- How else you get an item, in a word (search results, "Also from" columns)
local function itemTag(item)
  if not item then return "" end
  if item.isQuestItem then return "|cffffd100quest item|r" end
  if item.event then return "|cff" .. EVENT_HEX .. "event|r" end
  if item.hasDrops then return "" end
  if item.hasPool then return "|cffa0a0ffworld drop|r" end
  if item.hasVendors then return "|cff5fd35fvendor|r" end
  if item.isQuestReward then return "|cffc8a85aquest reward|r" end
  if item.hasCreatedBy then return "|cffb57cffcrafted|r" end
  if item.hasFished then return "|cff66bbfffished|r" end
  if item.hasFoundIn then return "|cff4fc3c3in container|r" end
  if item.hasDisenchantedFrom then return "|cff8fa8ffdisenchant|r" end
  return "|cff666666no drops|r"
end
-- Open the world map on a zone (fishing rows have no spawn points to pin)
local function openZoneMap(uiMap)
  if not uiMap then return end
  if OpenWorldMap then OpenWorldMap(uiMap)
  elseif WorldMapFrame and WorldMapFrame.SetMapID then ShowUIPanel(WorldMapFrame) WorldMapFrame:SetMapID(uiMap) end
end
local function sourceEntity(kind, id)
  if kind == "fish" then return { id = id, name = "Fishing: " .. DB.GetMapName(id), minLevel = 0, maxLevel = 0 } end
  local ent
  if kind == "obj" then ent = DB.GetObject(id) else ent = DB.GetNpc(id) end
  -- a recorded mob we never saw a name or position for still needs to be selectable
  return ent or { id = id, name = (kind == "obj" and "Object #" or "Unknown mob #") .. id, minLevel = 0, maxLevel = 0 }
end

-- Your progress on a quest: "done" (completed on this character), "ready" (in your quest log, its
-- objectives done: turn it in), "active" (in your quest log) or nil.
local function questStatus(id)
  local QL = C_QuestLog
  if not QL then return nil end
  local function ask(fn)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, id)
    if not ok or (type(issecretvalue) == "function" and issecretvalue(v)) then return nil end
    return v
  end
  if ask(QL.IsQuestFlaggedCompleted) == true then return "done" end
  local inLog = ask(QL.IsOnQuest) == true
  if not inLog then
    local idx = ask(QL.GetLogIndexForQuestID)
    inLog = type(idx) == "number" and idx > 0
  end
  if not inLog then return nil end
  return ask(QL.IsComplete) == true and "ready" or "active"
end
-- The game's own convention: a yellow "?" is ready to turn in, a grey "?" still in progress.
-- (The ready-check "waiting" mark used before was a yellow "?" too: the two looked the same.)
local STATUS_ICON = {
  done = "|TInterface\\RaidFrame\\ReadyCheck-Ready:13:13|t ",
  ready = "|TInterface\\GossipFrame\\ActiveQuestIcon:13:13|t ",
  active = "|TInterface\\GossipFrame\\IncompleteQuestIcon:13:13|t ",
}
local STATUS_TEXT = { done = "You have completed this quest", ready = "Ready to turn in", active = "In your quest log" }

-- Required level as a column value; red when you are below it.
local function reqText(req)
  if not req or req <= 0 then return "" end
  local lvl = UnitLevel and UnitLevel("player")
  if type(issecretvalue) == "function" and issecretvalue(lvl) then lvl = nil end
  if type(lvl) == "number" and lvl < req then return "|cffff5555" .. req .. "|r" end
  return tostring(req)
end

---------------------------------------------------------------- row models
-- Distance from `from` (DB.PlayerPosition()) to the row's entity, nil when unknown.
local function setDistance(entry, from)
  entry.dist, entry.distMap, entry.distEntrance = nil, nil, nil
  if entry.entity and from then entry.dist, entry.distMap, entry.distEntrance = DB.DistanceTo(entry.entity, from) end
end
-- The player's position now; also remembers the map you are on (state.here) for the Dist colours.
local function playerPosition()
  local from = DB.PlayerPosition()
  state.here = from and from.uiMap or nil
  return from
end

-- A mob/object that drops the item (Items view). `from` is the player's position, for the Dist column.
local function enrich(s, isObject, from)
  local e = isObject and DB.GetObject(s.id) or DB.GetNpc(s.id)
  local entry = { id = s.id, chance = s.chance, quest = s.quest, isObject = isObject, zones = {},
                  classicChance = s.classicChance, seen = s.seen, looted = s.looted, fromRecord = s.fromRecord, recordedOnly = s.recordedOnly,
                  fromCommunity = s.fromCommunity, cSeen = s.cSeen, cLooted = s.cLooted, cPlayers = s.cPlayers, peerOnly = s.peerOnly,
                  pool = s.pool }
  if not e then
    entry.name, entry.lname, entry.level, entry.levelText, entry.zone, entry.rankName = "#" .. s.id, "#" .. s.id, 0, "", "", ""
    return entry
  end
  entry.name = e.name .. eventTag(e.eventName) -- "Hallow's End": only there during the event
  entry.lname = string.lower(e.name)
  entry.entity = e
  setDistance(entry, from)
  entry.level = e.minLevel or 0
  if e.minLevel then
    entry.levelText = e.minLevel == e.maxLevel and tostring(e.minLevel) or (e.minLevel .. "-" .. e.maxLevel)
  else
    entry.levelText = ""
  end
  entry.rankName = e.rankName or ""
  entry.farmable = (not isObject) and DB.IsFarmable(e) or nil
  local bestZone, bestCount = nil, 0
  if e.spawns then
    for uiMap, pts in pairs(e.spawns) do
      local zname = DB.GetMapName(uiMap)
      entry.zones[zname] = true
      if #pts > bestCount then bestZone, bestCount = zname, #pts end
    end
  end
  if e.instances then
    for _, area in ipairs(e.instances) do
      local inst = DB.GetInstance(area)
      local iname = inst and inst.name or ("instance " .. area)
      entry.zones[iname] = true
      if not bestZone then bestZone = iname end
    end
  end
  if not bestZone and e.zoneUiMap then
    bestZone = DB.GetMapName(e.zoneUiMap)
    entry.zones[bestZone] = true
  end
  entry.zone = bestZone or ""
  entry.located = bestZone ~= nil
  entry.showUnknown = true -- a mob/object without a location says so
  return entry
end

-- Recipe rows: name = crafted item (Used In) or recipe + reagents (Created By), level = learn-at
-- skill, zone = profession, chance = reagents needed (Used In) or items made (Created By).
local function enrichRecipe(u, isMade)
  local r = DB.GetRecipe(u.id)
  local entry = { id = u.id, isRecipe = true, isMade = isMade, chance = u.count or 1, located = true, zones = {} }
  if not r then
    entry.name, entry.lname, entry.level, entry.levelText, entry.zone, entry.rankName = "recipe " .. u.id, "recipe " .. u.id, 0, "", "", ""
    return entry
  end
  entry.recipe = r
  local name
  if isMade then
    entry.chance = r.createdCount or 1
    name = r.name
    local parts = {}
    for i, rg in ipairs(r.reagents) do
      if i > 3 then parts[#parts + 1] = "..." break end
      local it = DB.GetItem(rg.id)
      parts[#parts + 1] = rg.count .. " " .. (it and it.name or ("item " .. rg.id))
    end
    entry.name = name .. " |cff888888(" .. table.concat(parts, ", ") .. ")|r"
  else
    local made = r.createdItem and DB.GetItem(r.createdItem)
    name = made and made.name or r.name
    entry.name = made and qcolor(made.name, made.quality) or name
    if r.createdCount and r.createdCount > 1 then entry.name = entry.name .. " |cff888888x" .. r.createdCount .. "|r" end
  end
  if r.isNewInForever then entry.name = entry.name .. " |cff33ff99New|r"
  elseif r.isSoD then entry.name = entry.name .. " |cff888888SoD|r" end
  entry.isSoD = r.isSoD
  entry.lname = string.lower(name .. " " .. r.name)
  entry.rankName = ""
  if r.learnAt then
    entry.level, entry.levelText = r.learnAt, tostring(r.learnAt)
  else
    entry.level, entry.levelText = r.yellow or 0, (r.yellow and r.yellow > 0) and ("|cffffff00~" .. r.yellow .. "|r") or ""
  end
  entry.zone = r.profession
  entry.zones[r.profession] = true
  return entry
end

-- An item you looted from the selected mob/object (My Loot view): level = average quantity,
-- zone = "seen / looted", chance = your drop rate.
local function enrichLoot(it)
  local item = DB.GetItem(it.itemId)
  local name = item and item.name or ("item " .. it.itemId)
  local avg = it.seen > 0 and it.qty / it.seen or 0
  return {
    id = it.itemId, isLoot = true, item = item, seen = it.seen, qty = it.qty, looted = it.looted, lastGot = it.t,
    name = item and qcolor(item.name, item.quality) or name, lname = string.lower(name),
    level = avg, levelText = (avg >= 1.05) and string.format("%.1f", avg) or "1",
    zone = it.seen .. " / " .. it.looted, zoneSort = it.seen,
    chance = it.looted > 0 and it.seen / it.looted * 100 or 0, rankName = "", located = true, zones = {},
  }
end

local function fmtMoney(copper) return DB.FormatMoney(copper) end

-- 3600 -> "1h", 9000 -> "2.5h", 1800 -> "30m"
local function fmtDuration(sec)
  if not sec or sec <= 0 then return nil end
  if sec >= 86400 then return (math.floor(sec / 8640 + 0.5) / 10) .. "d" end
  if sec >= 3600 then return (math.floor(sec / 360 + 0.5) / 10) .. "h" end
  return math.max(1, math.floor(sec / 60 + 0.5)) .. "m"
end

-- A vendor that sells the item (Items view, Sold by): level = limited stock, chance = price in copper.
local function enrichVendor(v, from)
  local entry = enrich({ id = v.id }, false, from)
  entry.isVendor, entry.vendor = true, v
  entry.farmable = nil -- vendors are never "farmable"; the faction filter uses otherFaction
  entry.otherFaction = v.otherFaction
  entry.rankName = ""
  local npc = v.npc
  local name = entry.name
  if npc and npc.subName and npc.subName ~= "" then
    name = name .. " |cff888888<" .. npc.subName .. ">|r"
    entry.lname = entry.lname .. " " .. string.lower(npc.subName)
  end
  if v.requirement then name = name .. " |cffffd100*|r" end
  if v.otherFaction then name = name .. " |cffff5555(other faction)|r" end
  if v.inMyZone then entry.zoneSort, entry.zone = entry.zone, "|cff33ff99" .. entry.zone .. "|r" end
  if v.recordedOnly then name = name .. " |cff33ccffseen|r" end
  entry.name = name
  if v.limited then
    entry.level = v.maxCount or 1
    local restock = fmtDuration(v.restock)
    entry.levelText = "|cffffff00" .. (v.maxCount and tostring(v.maxCount) or "ltd") .. "|r" .. (restock and ("|cff888888/" .. restock .. "|r") or "")
  else
    entry.level, entry.levelText = 0, ""
  end
  entry.chance = v.price or 0
  local price = (v.estimated and "~" or "") .. DB.FormatVendorPrice(v)
  entry.rightText = v.fromPeer and ("|cff40e0d0" .. price .. "|r") or v.fromSeen and ("|cff33ccff" .. price .. "|r") or price
  return entry
end

-- An item the selected vendor sells (My Loot view, Sells).
local function enrichSold(it)
  local item = DB.GetItem(it.itemId)
  local name = item and item.name or ("item " .. it.itemId)
  local p = DB.ResolvePrice(it.itemId, it.price, it.reaction)
  local shown = { price = p.price, cost = it.cost }
  return {
    id = it.itemId, isSold = true, item = item, sold = it, zones = {}, located = true, rankName = "",
    name = item and qcolor(item.name, item.quality) or name, lname = string.lower(name),
    level = it.stack or 1, levelText = (it.stack or 1) > 1 and ("x" .. it.stack) or "",
    zone = it.limited and "|cffffff00limited|r" or "", zoneSort = it.limited and 1 or 0,
    chance = p.price or 0, rightText = (p.estimated and "~" or "") .. DB.FormatVendorPrice(shown), resolved = p,
  }
end

-- A zone or subzone where the item is fished (Items view, Fished).
local function enrichFish(f)
  local zone = f.zoneName or ""
  local entry = { id = f.id or -f.uiMap, isFish = true, fish = f, uiMap = f.uiMap, name = f.name, lname = string.lower(f.name),
                  level = 0, levelText = "", zone = zone, zones = {}, chance = f.chance, quest = f.quest, rankName = "",
                  located = f.uiMap ~= nil, classicChance = f.classicChance, seen = f.seen, looted = f.looted,
                  fromRecord = f.fromRecord, recordedOnly = f.recordedOnly, fromCommunity = f.fromCommunity }
  if f.peerOnly then entry.name = entry.name .. " |cff40e0d0other players' catches|r"
  elseif f.recordedOnly then entry.name = entry.name .. " |cff33ccffyour catches|r" end
  if zone ~= "" then entry.zones[zone] = true end
  entry.zones[f.name] = true
  return entry
end

-- Another item in a list (Found in, Contents, Disenchants): click opens it.
local function enrichItemRef(x)
  local item = DB.GetItem(x.id)
  local name = item and item.name or ("item " .. x.id)
  local tag = itemTag(item)
  return {
    id = x.id, isItemRef = true, item = item, zones = {}, located = true, rankName = "", quest = x.quest,
    name = item and qcolor(item.name, item.quality) or name, lname = string.lower(name),
    level = x.max or 1, levelText = DB.FormatCount(x.min, x.max), zone = tag, zoneSort = (tag:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")),
    chance = x.chance, min = x.min, max = x.max,
  }
end

-- A group of items that disenchant into the material (Disenchanted from).
local function enrichDeGroup(g)
  return { id = g.id, isDeGroup = true, group = g, zones = {}, located = true, rankName = "",
           name = g.description, lname = string.lower(g.description), level = g.max or 1,
           levelText = DB.FormatCount(g.min, g.max), zone = "", chance = g.chance }
end

local QUEST_ROLE = { starts = { 1, "|cff33ff99starts|r" }, needed = { 2, "|cffffff00needed|r" },
                     reward = { 3, "|cffffd100reward|r" }, choice = { 4, "|cffffd100choice|r" },
                     ends = { 5, "|cff88ccffends|r" } }

-- A quest as a row (Items view Quests tab, Quests view Chain tab).
local function enrichQuestRef(qid, relText, order, roleKey)
  local q = DB.GetQuest(qid)
  local entry = { id = qid, isQuest = true, zones = {}, located = true, rankName = "", order = order or 0 }
  if not q then
    entry.name, entry.lname, entry.level, entry.levelText, entry.zone, entry.chance = "quest " .. qid, "quest " .. qid, 0, "", "", 0
    return entry
  end
  entry.quest = q
  local chain = DB.ChainLabel(qid)
  entry.status = questStatus(qid)
  entry.name = (STATUS_ICON[entry.status] or "") .. q.name .. (chain and (" |cffd0b070(" .. chain .. ")|r") or "")
    .. (q.isNewInForever and " |cff33ff99New|r" or "") .. DB.QuestTags(q) .. eventTag(q.eventName)
  entry.req, entry.reqText = q.reqLevel, reqText(q.reqLevel)
  entry.lname = string.lower(q.name)
  entry.level, entry.levelText = q.level, tostring(q.level)
  if roleKey then
    entry.zone = q.zoneName or ""
    if entry.zone ~= "" then entry.zones[entry.zone] = true end
    local role = QUEST_ROLE[roleKey] or { 9, roleKey }
    entry.chance, entry.rightText = role[1], role[2]
  else
    entry.zone = relText or ""
    entry.chance, entry.rightText = q.side, SIDE_TAG[q.side]
  end
  return entry
end

-- Objectives tab rows: kill targets, objects to use, items to collect, reputation.
local function questObjectiveRows(q)
  local rows = {}
  for i, o in ipairs(q.objectives) do
    local e = { id = o.id, isObjective = true, objKind = o.kind, order = i, zones = {}, located = true, rankName = "",
                chance = o.count or 0, rightText = (o.count or 0) > 0 and ("x" .. o.count) or "" }
    if o.kind == "npc" then
      local n = DB.GetNpc(o.id)
      e.name = n and n.name or ("npc " .. o.id)
      e.level = n and n.minLevel or 0
      e.levelText = n and n.minLevel and n.minLevel > 0 and (n.minLevel == n.maxLevel and tostring(n.minLevel) or (n.minLevel .. "-" .. n.maxLevel)) or ""
      e.zone = n and DB.DescribeLocation(n) or ""
      e.rankName = n and n.rankName or ""
      if o.killCredit then e.name = e.name .. " |cff888888(kill credit)|r" end
    elseif o.kind == "object" then
      local ob = DB.GetObject(o.id)
      e.name = "|cffc0c0ff" .. (ob and ob.name or ("object " .. o.id)) .. "|r"
      e.level, e.levelText = 0, ""
      e.zone = ob and DB.DescribeLocation(ob) or ""
    elseif o.kind == "item" then
      local it = DB.GetItem(o.id)
      e.name = it and qcolor(it.name, it.quality) or ("item " .. o.id)
      e.level, e.levelText = 0, ""
      local src = it and DB.GetSources(o.id, "drops")
      e.zone = (src and #src > 0) and ("dropped by " .. #src .. (#src == 1 and " mob" or " mobs")) or ""
      e.item = it
    else -- reputation
      e.name = (ns.data.factions[o.id] or ("Faction " .. o.id)) .. " reputation"
      e.level, e.levelText, e.zone = 0, "", ""
      e.rightText = o.count and o.count ~= 0 and tostring(o.count) or ""
    end
    e.lname = string.lower((e.name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    rows[#rows + 1] = e
  end
  return rows
end

-- Givers tab rows: who starts and who ends the quest.
local function questGiverRows(q)
  local rows = {}
  local function add(kind, id, roleOrder, roleText)
    local e = { id = id, isGiver = true, objKind = kind, zones = {}, located = true, rankName = "", level = roleOrder,
                levelText = roleText, chance = 0, rightText = "", order = #rows + 1 }
    if kind == "npc" then
      local n = DB.GetNpc(id)
      e.name = n and n.name or ("npc " .. id)
      e.zone = n and DB.DescribeLocation(n) or ""
    elseif kind == "object" then
      local ob = DB.GetObject(id)
      e.name = "|cffc0c0ff" .. (ob and ob.name or ("object " .. id)) .. "|r"
      e.zone = ob and DB.DescribeLocation(ob) or ""
    else
      local it = DB.GetItem(id)
      e.name = it and qcolor(it.name, it.quality) or ("item " .. id)
      e.zone = "starts the quest when used"
      e.item = it
    end
    e.lname = string.lower(e.name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    rows[#rows + 1] = e
  end
  for _, id in ipairs(q.starts.npcs) do add("npc", id, 1, "|cff33ff99Start|r") end
  for _, id in ipairs(q.starts.objects) do add("object", id, 1, "|cff33ff99Start|r") end
  for _, id in ipairs(q.starts.items) do add("item", id, 1, "|cff33ff99Start|r") end
  for _, id in ipairs(q.ends.npcs) do add("npc", id, 2, "|cffffd100End|r") end
  for _, id in ipairs(q.ends.objects) do add("object", id, 2, "|cffffd100End|r") end
  return rows
end

-- Chain panel: every step in order, the selected quest highlighted; quests that lead into
-- the chain come first and side quests a step unlocks are indented under it.
local function questFullChainRows(q)
  local rows = {}
  local c = DB.GetQuestChainSteps(q.id)
  if not c then return rows end
  local function add(qid, order, stepText, indent, current)
    local e = enrichQuestRef(qid, nil, order)
    local qq = e.quest
    local name = qq and qq.name or ("quest " .. qid)
    local icon = STATUS_ICON[e.status] or ""
    if current then
      e.name = "|cff33ccff> |r" .. icon .. "|cff33ccff" .. name .. "|r"
    elseif indent then
      e.name = "    " .. icon .. "|cffaaaaaa" .. name .. "|r"
    else
      e.name = icon .. name
    end
    if qq and qq.isNewInForever then e.name = e.name .. " |cff33ff99New|r" end
    e.name = e.name .. DB.QuestTags(qq)
    e.zone = qq and qq.zoneName or ""
    e.zones = {}
    if e.zone ~= "" then e.zones[e.zone] = true end
    e.chance, e.rightText = order, stepText
    e.isCurrent = current
    rows[#rows + 1] = e
  end
  for j, b in ipairs(c.before) do add(b.id, j, "|cff888888" .. b.rel .. "|r", true) end
  for i, qid in ipairs(c.steps) do
    add(qid, i * 100, (i == #c.steps and "|cffffd100" or "|cffd0b070") .. DB.Ordinal(i) .. "|r", false, i == c.pos)
    for j, s in ipairs(c.side[i] or {}) do add(s.id, i * 100 + j, "|cff888888side|r", true) end
  end
  return rows
end

local function questRewardRows(q)
  local rows = {}
  for i, r in ipairs(q.rewards) do
    local it = DB.GetItem(r.id)
    rows[#rows + 1] = { id = r.id, isReward = true, item = it, order = i, zones = {}, located = true, rankName = "",
      name = it and qcolor(it.name, it.quality) or ("item " .. r.id), lname = string.lower(it and it.name or ""),
      level = r.kind == "choice" and 2 or 1, levelText = r.kind == "choice" and "Choice" or "Reward",
      zone = "", chance = r.count, rightText = r.count > 0 and ("x" .. r.count) or "" } -- count 0: unknown (QuestieDB)
  end
  if (q.money or 0) > 0 then
    rows[#rows + 1] = { id = 0, isMoney = true, order = 90, zones = {}, located = true, rankName = "", name = fmtMoney(q.money),
      lname = "money", level = 3, levelText = "Money", zone = "", chance = 0, rightText = "" }
  end
  for i, r in ipairs(q.rep) do
    rows[#rows + 1] = { id = r.faction, isRep = true, order = 100 + i, zones = {}, located = true, rankName = "", name = r.name,
      lname = string.lower(r.name), level = 4, levelText = "Reputation", zone = "", chance = r.value,
      rightText = (r.value >= 0 and "+" or "") .. r.value }
  end
  return rows
end

---------------------------------------------------------------- quest grid (Quests view)
-- Four fixed panels so each kind of information has its own place: Objectives, Givers and
-- Rewards stacked on the left (sized to their content), Chain on the right at full height.
-- Each panel has its own title, column labels and scrolling; rows reuse the list's row models
-- and click/tooltip handlers.
local GRID_ROW_H, GRID_TITLE_H, GRID_GAP, GRID_SCROLL_W = 18, 24, 8, 20
local QUEST_PANELS = {
  obj = { title = "Objectives", empty = "No objectives listed",
          cols = { { key = "zone", label = "Where", w = 100 }, { key = "right", label = "Need", w = 32 } } },
  giv = { title = "Givers", empty = "Unknown",
          cols = { { key = "zone", label = "Where", w = 100 }, { key = "lvl", label = "Role", w = 34 } } },
  rew = { title = "Rewards", empty = "None known",
          cols = { { key = "lvl", label = "Type", w = 62 }, { key = "right", label = "Count", w = 36 } } },
  chain = { title = "Chain", empty = "Not part of a chain",
            cols = { { key = "lvl", label = "Lvl", w = 24 }, { key = "req", label = "Req", w = 26 }, { key = "right", label = "Step", w = 58 } } },
}
local LEFT_PANELS = { "obj", "giv", "rew" }

local function cellText(e, key)
  if key == "zone" then return e.zone or "" end
  if key == "lvl" then return e.levelText or "" end
  if key == "req" then return e.reqText or "" end
  return e.rightText or ""
end

-- right-edge offset of each column inside a row (columns are right-aligned, name takes the rest)
local function panelColumnOffsets(spec)
  local offs, off = {}, 2
  for i = #spec.cols, 1, -1 do offs[i] = off off = off + spec.cols[i].w + 4 end
  return offs, off
end

local function infoRow(text)
  return { isInfo = true, id = 0, zones = {}, located = true, rankName = "", lname = "", level = 0, levelText = "",
           zone = "", chance = 0, rightText = "", name = "|cff888888" .. text .. "|r" }
end

local function refreshPanel(p)
  local total = #p.data
  FauxScrollFrame_Update(p.scroll, total, p.visible, GRID_ROW_H)
  local offset = FauxScrollFrame_GetOffset(p.scroll)
  for i = 1, p.visible do
    local row, e = p.rows[i], p.data[i + offset]
    row.entry = e
    if e then
      row.left:SetText(e.name or "")
      for ci, c in ipairs(p.spec.cols) do row.cells[ci]:SetText(cellText(e, c.key)) end
      row:Show()
    else
      row:Hide()
    end
  end
  p.empty:SetShown(total == 0)
end

local function ensurePanelRows(p, n)
  local offs, nameOff = panelColumnOffsets(p.spec)
  for i = #p.rows + 1, n do
    local b = CreateFrame("Button", nil, p.body)
    b:SetHeight(GRID_ROW_H)
    b:SetPoint("TOPLEFT", p.body, "TOPLEFT", 0, -(i - 1) * GRID_ROW_H)
    b:SetPoint("TOPRIGHT", p.body, "TOPRIGHT", -GRID_SCROLL_W, -(i - 1) * GRID_ROW_H)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    b.left = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    b.left:SetPoint("LEFT", 4, 0)
    b.left:SetPoint("RIGHT", b, "RIGHT", -nameOff, 0)
    b.left:SetJustifyH("LEFT")
    if b.left.SetWordWrap then b.left:SetWordWrap(false) end
    b.cells = {}
    for ci, c in ipairs(p.spec.cols) do
      local fs = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
      fs:SetPoint("RIGHT", b, "RIGHT", -offs[ci], 0)
      fs:SetWidth(c.w)
      fs:SetJustifyH("LEFT")
      if fs.SetWordWrap then fs:SetWordWrap(false) end
      fs:SetTextColor(0.8, 0.8, 0.8)
      b.cells[ci] = fs
    end
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- right-click an NPC: open it in NPCs
    b:SetScript("OnClick", function(self, button) if p.onClick then p.onClick(self, button) end end)
    b:SetScript("OnEnter", function(self) if p.onEnter then p.onEnter(self) end end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    p.rows[i] = b
  end
  for i = n + 1, #p.rows do p.rows[i]:Hide() end
  p.visible = n
end

local function makeQuestPanel(parent, key)
  local spec = QUEST_PANELS[key]
  local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  if p.SetBackdrop then
    p:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    p:SetBackdropColor(0.05, 0.05, 0.05, 0.85)
    p:SetBackdropBorderColor(0.5, 0.44, 0.3, 0.9)
  end
  p.key, p.spec, p.data, p.rows, p.visible = key, spec, {}, {}, 0
  p.title = p:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  p.title:SetPoint("TOPLEFT", 9, -7)
  p.title:SetText(spec.title)
  p.labels = {}
  local offs = panelColumnOffsets(spec)
  for ci, c in ipairs(spec.cols) do
    local fs = p:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    fs:SetPoint("TOPRIGHT", p, "TOPRIGHT", -(4 + GRID_SCROLL_W + offs[ci]), -9)
    fs:SetWidth(c.w)
    fs:SetJustifyH("LEFT")
    fs:SetText(c.label)
    p.labels[ci] = fs
  end
  p.body = CreateFrame("Frame", nil, p)
  p.body:SetPoint("TOPLEFT", 4, -GRID_TITLE_H)
  p.body:SetPoint("BOTTOMRIGHT", -4, 4)
  p.scroll = CreateFrame("ScrollFrame", "WoogleQuestPanel_" .. key, p.body, "FauxScrollFrameTemplate")
  p.scroll:SetPoint("TOPLEFT", 0, 0)
  p.scroll:SetPoint("BOTTOMRIGHT", -GRID_SCROLL_W, 0)
  p.scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, GRID_ROW_H, function() refreshPanel(p) end)
  end)
  p.empty = p.body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  p.empty:SetPoint("TOPLEFT", 6, -3)
  p.empty:SetText(spec.empty)
  p.empty:Hide()
  return p
end

-- Left panels get heights for their rows (shrunk to fit, Rewards takes what is left);
-- Chain fills the right column.
local function layoutQuestGrid()
  local g = frame.questGrid
  local P = g.panels
  local w, h = g:GetWidth(), g:GetHeight()
  if type(w) ~= "number" or w <= 0 then w = 560 end
  if type(h) ~= "number" or h <= 0 then h = 400 end
  local leftW = math.floor((w - GRID_GAP) / 2)
  P.chain:ClearAllPoints()
  P.chain:SetPoint("TOPRIGHT", g, "TOPRIGHT", 0, 0)
  P.chain:SetPoint("BOTTOMRIGHT", g, "BOTTOMRIGHT", 0, 0)
  P.chain:SetWidth(w - leftW - GRID_GAP)
  local want, total = {}, 0
  for _, k in ipairs(LEFT_PANELS) do
    want[k] = GRID_TITLE_H + 8 + math.max(1, #P[k].data) * GRID_ROW_H
    total = total + want[k]
  end
  local avail = h - GRID_GAP * (#LEFT_PANELS - 1)
  local scale = total > avail and avail / total or 1
  local minH = GRID_TITLE_H + 8 + GRID_ROW_H
  local y = 0
  for i, k in ipairs(LEFT_PANELS) do
    local ph = math.max(minH, math.floor(want[k] * scale))
    if i == #LEFT_PANELS then ph = math.max(minH, h - y) end
    P[k]:ClearAllPoints()
    P[k]:SetPoint("TOPLEFT", g, "TOPLEFT", 0, -y)
    P[k]:SetSize(leftW, ph)
    P[k].height = ph
    y = y + ph + GRID_GAP
  end
  P.chain.height = h
  for _, p in pairs(P) do
    ensurePanelRows(p, math.max(1, math.floor((p.height - GRID_TITLE_H - 6) / GRID_ROW_H)))
    refreshPanel(p)
  end
end

local SHORT_REL = { requires = "requires", ["requires one"] = "requires one", ["requires all"] = "requires all",
                    previous = "previous", breadcrumb = "breadcrumb", next = "next", unlocks = "unlocks", ["leads to"] = "leads to" }
local function linkRow(id, rel, before, order)
  local e = enrichQuestRef(id, nil, order)
  e.rightText = (before and "|cff9a9a9a" or "|cff7fc97f") .. (SHORT_REL[rel] or rel) .. "|r"
  return e
end

local function renderQuestGrid(q)
  local g = frame.questGrid
  local P = g.panels
  g:ClearAllPoints()
  if frame.questText:IsShown() then
    g:SetPoint("TOPLEFT", frame.questText, "BOTTOMLEFT", -4, -8)
  else
    g:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT", 0, -8)
  end
  g:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD_R, BOTTOM_RESERVE)
  P.obj.data = questObjectiveRows(q)
  P.giv.data = questGiverRows(q)
  local rew = questRewardRows(q)
  if #rew == 0 then
    rew = q.isNewInForever and { infoRow("Not in any open data yet (new in Forever)") } or {}
    P.rew.title:SetText("Rewards")
  else
    -- Forever-new quests: reward items from QuestieDB (rewarded or a choice; no counts or money)
    P.rew.title:SetText("Rewards" .. (q.isNewInForever and " |cff888888(items only, from QuestieDB)|r" or " |cff888888(Classic data)|r"))
  end
  P.rew.data = rew
  local chain = DB.GetQuestChain(q.id)
  local c = DB.GetQuestChainSteps(q.id)
  local data = {}
  if c then
    data = questFullChainRows(q)
    P.chain.title:SetText("Chain |cff888888(" .. #c.steps .. " steps)|r")
    local inChain = {}
    for _, e in ipairs(data) do inChain[e.id] = true end
    local extra = {}
    for i, e in ipairs(chain.before) do if not inChain[e.id] then extra[#extra + 1] = linkRow(e.id, e.rel, true, 1000 + i) end end
    for i, e in ipairs(chain.after) do if not inChain[e.id] then extra[#extra + 1] = linkRow(e.id, e.rel, false, 2000 + i) end end
    if #extra > 0 then
      data[#data + 1] = infoRow("Also linked:")
      for _, e in ipairs(extra) do data[#data + 1] = e end
    end
  else
    P.chain.title:SetText((#chain.before + #chain.after > 0) and "Before and after" or "Chain")
    for i, e in ipairs(chain.before) do data[#data + 1] = linkRow(e.id, e.rel, true, i) end
    for i, e in ipairs(chain.after) do data[#data + 1] = linkRow(e.id, e.rel, false, 100 + i) end
  end
  P.chain.data = data
  for _, p in pairs(P) do FauxScrollFrame_SetOffset(p.scroll, 0) end
  layoutQuestGrid()
end

local function buildSources()
  state.all, state.more = {}, 0
  if state.view == "quests" then
    local q = state.quest
    if not q then return end
    return -- shown in the quest grid (renderQuestGrid)
  end
  if state.view == "npcs" then
    if state.npc then Npc.rows(state.kind) end
    return
  end
  if state.view == "zones" then
    if state.zone then Zone.rows(state.kind) end
    return
  end
  if state.view == "items" and state.kind == "quests" then
    if not state.item then return end
    for i, r in ipairs(DB.QuestsForItem(state.item.id)) do state.all[i] = enrichQuestRef(r.id, nil, i, r.rel) end
    return
  end
  if state.view == "mobs" then
    local R = recorder()
    if not state.mob or not R then return end
    if state.kind == "vend" then
      local v = R.GetVendor(state.mob.id)
      for i, it in ipairs(v and v.items or {}) do state.all[i] = enrichSold(it) end
      return
    end
    for i, it in ipairs(R.GetSourceItems(state.kind, state.mob.id) or {}) do state.all[i] = enrichLoot(it) end
    return
  end
  if not state.item then return end
  if state.kind == "used" then
    for i, u in ipairs(DB.GetUsedIn(state.item.id) or {}) do state.all[i] = enrichRecipe(u, false) end
  elseif state.kind == "made" then
    for i, u in ipairs(DB.GetCreatedBy(state.item.id) or {}) do state.all[i] = enrichRecipe(u, true) end
  elseif state.kind == "fish" then
    local list, more = DB.GetFished(state.item.id)
    state.more = more or 0
    for i, f in ipairs(list) do state.all[i] = enrichFish(f) end
  elseif state.kind == "found" or state.kind == "contents" or state.kind == "de" then
    local list, more
    if state.kind == "found" then list, more = DB.GetFoundIn(state.item.id)
    elseif state.kind == "contents" then list, more = DB.GetContents(state.item.id)
    else list = DB.GetDisenchant(state.item.id) end
    state.more = more or 0
    for i, x in ipairs(list or {}) do state.all[i] = enrichItemRef(x) end
  elseif state.kind == "defrom" then
    for i, g in ipairs(DB.GetDisenchantedFrom(state.item.id) or {}) do state.all[i] = enrichDeGroup(g) end
  elseif state.kind == "vend" then
    local list, hidden = DB.GetVendors(state.item.id)
    state.more = hidden or 0
    local from = playerPosition()
    for i, v in ipairs(DB.SortVendors(list)) do state.all[i] = enrichVendor(v, from) end
  else
    local list, more = DB.GetSources(state.item.id, state.kind)
    state.more = more or 0
    state.poolSummary = state.kind == "pool" and list and list.summary or nil -- World drop: kills counted together
    local isObject = state.kind == "objs"
    local from = playerPosition()
    for i, s in ipairs(list or {}) do state.all[i] = enrich(s, isObject, from) end
  end
  -- keep the zone filter only if that zone still exists
  if state.filter.zone then
    local keep = false
    for _, e in ipairs(state.all) do if e.zones[state.filter.zone] then keep = true break end end
    if not keep then state.filter.zone = nil end
  end
end

local comparators = {
  name = function(a, b) return a.lname < b.lname end,
  level = function(a, b) return a.level < b.level end,
  req = function(a, b) return (a.req or 0) < (b.req or 0) end,
  zone = function(a, b) return (a.zoneSort or a.zone) < (b.zoneSort or b.zone) end,
  chance = function(a, b) return a.chance < b.chance end,
  order = function(a, b) return (a.order or 0) < (b.order or 0) end, -- the data's own order
  -- dist is compared in applyFilterSort (rows without a distance stay last)
}

local function applyFilterSort()
  local f = state.filter
  local text = f.text ~= "" and string.lower(f.text) or nil
  local itemsView = state.view == "items"
  local out = {}
  for _, e in ipairs(state.all) do
    local ok = true
    if itemsView and f.zone and not e.zones[f.zone] then ok = false end
    if ok and text and not e.lname:find(text, 1, true) then ok = false end
    if ok and (itemsView or state.view == "zones") and f.hideFriendly and e.farmable == false and not e.isQuest then ok = false end
    if ok and state.view == "zones" and f.hideDone and e.isQuest and e.status == "done" then ok = false end
    if ok and state.view == "zones" and f.hideOtherFaction and e.isQuest and Zone.otherSide(e.quest) then ok = false end
    if ok and itemsView and f.hideSoD and e.isSoD then ok = false end
    if ok and itemsView and f.hideOtherFaction and e.otherFaction then ok = false end
    if ok then out[#out + 1] = e end
  end
  local sort = currentSort()
  local key, desc = sort.key, sort.desc
  local less = comparators[key] or comparators.chance
  local sourceMode = mode() == "src"
  local vendorMode = mode() == "vend"
  table.sort(out, function(a, b)
    if key == "chance" and sourceMode then
      -- default view: farmable and located first, then chance
      local fa, fb = a.farmable ~= false, b.farmable ~= false
      if fa ~= fb then return fa end
      if (a.located or false) ~= (b.located or false) then return a.located or false end
    end
    if key == "dist" then
      -- nearest first; your faction's vendors first; rows without a distance last in either direction,
      -- then ordered as the default (Chance / Price) sort would
      if vendorMode and (a.otherFaction or false) ~= (b.otherFaction or false) then return b.otherFaction or false end
      if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
      if a.dist and a.dist ~= b.dist then
        if a.dist < b.dist then return not desc end
        return desc
      end
      if vendorMode then
        local za, zb = a.vendor.inMyZone or false, b.vendor.inMyZone or false
        if za ~= zb then return za end
        if (a.located or false) ~= (b.located or false) then return a.located or false end
        if a.chance ~= b.chance then return a.chance < b.chance end
      elseif sourceMode then
        local fa, fb = a.farmable ~= false, b.farmable ~= false
        if fa ~= fb then return fa end
        if (a.located or false) ~= (b.located or false) then return a.located or false end
      end
    end
    if key == "chance" and vendorMode then
      -- by price: your faction's vendors with a known location first
      if (a.otherFaction or false) ~= (b.otherFaction or false) then return b.otherFaction or false end
      local za, zb = a.vendor.inMyZone or false, b.vendor.inMyZone or false
      if za ~= zb then return za end
      if (a.located or false) ~= (b.located or false) then return a.located or false end
    end
    if key ~= "dist" then
      if less(a, b) then return not desc end
      if less(b, a) then return desc end
    end
    if (a.order or 0) ~= (b.order or 0) then return (a.order or 0) < (b.order or 0) end -- keep the data's order on ties
    if a.chance ~= b.chance then return a.chance > b.chance end
    return a.id < b.id
  end)
  state.sources = out
end

---------------------------------------------------------------- building blocks
local function makeRow(parent, height, onClick, onEnter)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- right-click an NPC row: open it in NPCs
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  b.left = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.left:SetPoint("LEFT", 4, 0)
  b.left:SetJustifyH("LEFT")
  if b.left.SetWordWrap then b.left:SetWordWrap(false) end
  b.lvl = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.lvl:SetJustifyH("LEFT")
  b.lvl:SetTextColor(0.8, 0.8, 0.8)
  b.req = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.req:SetJustifyH("LEFT")
  b.req:SetTextColor(0.8, 0.8, 0.8)
  b.req:Hide()
  b.mid = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.mid:SetJustifyH("LEFT")
  b.mid:SetTextColor(0.7, 0.7, 0.7)
  b.dist = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.dist:SetJustifyH("RIGHT")
  b.dist:SetTextColor(0.8, 0.8, 0.8)
  b.dist:Hide()
  b.right = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.right:SetPoint("RIGHT", -4, 0)
  b.right:SetJustifyH("RIGHT")
  b:SetScript("OnClick", onClick)
  b:SetScript("OnEnter", onEnter)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

-- Right-edge offsets of the columns: Name | Lvl | Req | Zone | Dist | Chance. Req (quest
-- chains) and Dist (drop sources and vendors) are shown only in the modes that label them.
local reqColumnShown, distColumnShown = false, false
local function columnOffsets()
  local r = reqColumnShown and (COL.req + 4) or 0
  local d = distColumnShown and (COL.dist + 4) or 0
  return { dist = COL.chance + 8, zone = COL.chance + 8 + d, req = COL.chance + COL.zone + 12 + d,
           level = COL.chance + COL.zone + 12 + r + d, name = COL.chance + COL.zone + COL.level + 16 + r + d }
end

local function layoutSourceColumns(row)
  local o = columnOffsets()
  row.right:SetWidth(COL.chance)
  row.dist:ClearAllPoints()
  row.dist:SetPoint("RIGHT", row, "RIGHT", -o.dist, 0)
  row.dist:SetWidth(COL.dist)
  row.dist:SetShown(distColumnShown)
  row.mid:ClearAllPoints()
  row.mid:SetPoint("RIGHT", row, "RIGHT", -o.zone, 0)
  row.mid:SetWidth(COL.zone)
  row.req:ClearAllPoints()
  row.req:SetPoint("RIGHT", row, "RIGHT", -o.req, 0)
  row.req:SetWidth(COL.req)
  row.req:SetShown(reqColumnShown)
  row.lvl:ClearAllPoints()
  row.lvl:SetPoint("RIGHT", row, "RIGHT", -o.level, 0)
  row.lvl:SetWidth(COL.level)
  row.left:ClearAllPoints()
  row.left:SetPoint("LEFT", 4, 0)
  row.left:SetPoint("RIGHT", row, "RIGHT", -o.name, 0)
end

local function makeList(parent, rowHeight, name, onClick, onEnter, columns)
  local list = { rows = {}, rowHeight = rowHeight, visible = 0, parent = parent, onClick = onClick, onEnter = onEnter, columns = columns }
  list.scroll = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
  list.scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
  list.scroll:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -24, 0)
  return list
end

-- Create rows on demand so the list can grow when the window is resized.
local function ensureRows(list, n)
  for i = #list.rows + 1, n do
    local r = makeRow(list.parent, list.rowHeight, list.onClick, list.onEnter)
    r:SetPoint("TOPLEFT", list.parent, "TOPLEFT", 0, -(i - 1) * list.rowHeight)
    r:SetPoint("TOPRIGHT", list.parent, "TOPRIGHT", -24, -(i - 1) * list.rowHeight)
    r.index = i
    if list.columns then list.columns(r) end
    list.rows[i] = r
  end
  for i = n + 1, #list.rows do list.rows[i]:Hide() end
  list.visible = n
end

---------------------------------------------------------------- rendering
local function labelOf(choices, value)
  for _, c in ipairs(choices) do if c[1] == value then return c[2] end end
  return choices[1][2]
end

-- My Loot's filter rows show above the results; other views give the results that space.
local function layoutSidebar()
  local loot, npcs, quests = state.view == "mobs", state.view == "npcs", state.view == "quests"
  if frame.lootFilters then frame.lootFilters:SetShown(loot) end
  if frame.npcFilters then frame.npcFilters:SetShown(npcs) end
  if frame.questFilters then frame.questFilters:SetShown(quests) end
  if frame.zoneFilters then frame.zoneFilters:SetShown(state.view == "zones") end
  local h = (loot or npcs or state.view == "zones") and LOOT_FILTER_H or (quests and frame.questFilters and QuestLog.filterHeight()) or 0
  -- the quest strip shrinks with its zone row (All quests), so its count stays above the results
  if frame.questFilters then frame.questFilters:SetHeight(QuestLog.filterHeight()) end
  frame.resultsPanel:ClearAllPoints()
  frame.resultsPanel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -74 - h)
  frame.resultsPanel:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD_L, BOTTOM_RESERVE)
end

-- Dropdown labels, sort and "12 of 310" under the My Loot filters.
local function refreshLootFilters()
  local lf = frame.lootFilters
  if not lf then return end
  lf.kind:Refresh()
  lf.within:Refresh()
  lf.sort:SetText("Sort: |cffffffff" .. labelOf(LOOT_SORTS, state.loot.sort) .. "|r")
  local shown = #state.results
  local filtered = state.loot.kind ~= "all" or state.loot.within > 0 or state.query ~= ""
  lf.count:SetText(filtered and string.format("%d of %d sources", shown, state.lootTotal) or string.format("%d sources", state.lootTotal))
end

local function refreshResults()
  local list = frame.results
  local total = #state.results
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  local mobsView = state.view == "mobs"
  local questsView = state.view == "quests"
  local rightW = RESULT_RIGHT_W[state.view] or 62
  for i = 1, list.visible do
    local row = list.rows[i]
    local r = state.results[i + offset]
    row.item, row.src, row.questId, row.npcId, row.zoneKey = nil, nil, nil, nil, nil
    row.right:SetWidth(rightW)
    if r and state.view == "npcs" then
      Npc.resultRow(row, r)
      row:Show()
    elseif r and state.view == "zones" then
      Zone.resultRow(row, r)
      row:Show()
    elseif r and questsView and r.header then
      -- quest log heading (the log's zone headers, and "Your quest log (N)" on top)
      row.left:SetText("|cffffd100" .. r.header .. "|r")
      row.right:SetText("")
      row:UnlockHighlight()
      row:Show()
    elseif r and questsView then
      local q = DB.GetQuest(r.id)
      row.questId = r.id
      local chain = DB.ChainLabel(r.id)
      row.left:SetText((r.inLog and "  " or "") .. (STATUS_ICON[questStatus(r.id)] or "") .. (q and q.name or r.name) .. " |cff888888[" .. (q and q.level or "?") .. "]|r"
        .. (chain and (" |cffd0b070(" .. chain .. ")|r") or "") .. (q and q.isNewInForever and " |cff33ff99New|r" or "")
        .. DB.QuestTags(q) .. eventTag(q and q.eventName))
      row.right:SetText((q and SIDE_TAG[q.side] or "") .. " |cff888888" .. (q and q.zoneName or "") .. "|r")
      if state.quest and state.quest.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    elseif r and mobsView then
      row.src = r
      -- name, what you did there ("12 looted, 3 skinned", "sells 5"), and when you were last there
      local counts = {}
      if r.looted > 0 then counts[#counts + 1] = r.looted .. (r.kind == "obj" and " opened" or r.kind == "fish" and " caught" or " looted") end
      if r.skinned > 0 then counts[#counts + 1] = r.skinned .. " skinned" end
      if r.picked > 0 then counts[#counts + 1] = r.picked .. " picked" end
      local text = #counts > 0 and (" |cff888888" .. table.concat(counts, ", ") .. "|r") or ""
      if (r.sells or 0) > 0 then text = text .. " |cff5fd35fsells " .. r.sells .. "|r" end
      local tint = r.kind == "obj" and "|cffc0c0ff" or r.kind == "fish" and "|cff66bbff" or nil
      row.left:SetText((tint or "") .. r.name .. (tint and "|r" or "") .. text)
      local age = now() - (r.t or 0)
      row.right:SetText(((r.t or 0) > 0 and age < 3600 and "|cff33ff99" or age < 86400 and "|cffcccccc" or "|cff888888") .. fmtAgo(r.t) .. "|r")
      if state.mob and state.mob.kind == r.kind and state.mob.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    elseif r then
      local item = DB.GetItem(r.id)
      row.item = item
      row.left:SetText(qcolor(item.name, item.quality))
      row.right:SetText(itemTag(item))
      if state.item and state.item.id == item.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    else
      row:Hide()
    end
  end
  if questsView then
    local log, typed, f = state.questFilter.scope == "log", frame.search:GetText() ~= "", state.questFilter
    frame.resultsEmpty:SetText(not log and (typed and "No quest matches." or "Type a quest name, or a quest id.")
      or QuestLog.total == 0 and "Your quest log is empty. Choose All quests above to search every quest."
      or (typed and f.zone == "" and f.status == "all") and "No quest in your log matches. Choose All quests above to search every quest."
      or "No quest in your log matches these filters.")
    frame.resultsEmpty:SetShown(total == 0)
    QuestLog.refreshFilters()
  elseif mobsView then
    local R = recorder()
    local none = not R or #R.ListSources() == 0
    frame.resultsEmpty:SetText(none and "Nothing recorded yet. Loot mobs, fish or open a vendor and they appear here."
      or (state.query ~= "" and "Nothing you recorded matches." or "Nothing recorded matches these filters."))
    refreshLootFilters()
    frame.resultsEmpty:SetShown(total == 0)
  elseif state.view == "zones" then
    frame.resultsEmpty:SetText("No zone matches.")
    frame.resultsEmpty:SetShown(total == 0)
    Zone.refreshFilters()
  elseif state.view == "npcs" then
    frame.resultsEmpty:SetText((state.query == "" and state.npcFilter == "all")
      and "Type an NPC's name or title, or pick Vendors, Trainers or Quest givers above to list the nearest."
      or "No NPC matches.")
    frame.resultsEmpty:SetShown(total == 0)
    Npc.refreshFilters()
  else
    frame.resultsEmpty:SetText("No items match.")
    frame.resultsEmpty:SetShown(total == 0 and frame.search:GetText() ~= "")
  end
end

local function setOptionalColumns(req, dist)
  if req == reqColumnShown and dist == distColumnShown then return end
  reqColumnShown, distColumnShown = req, dist
  for _, row in ipairs(frame.sources.rows) do layoutSourceColumns(row) end
  if frame.layoutHeaders then frame.layoutHeaders() end
end

local function updateSortArrows()
  local sort = currentSort()
  local labels = COLUMN_LABELS[mode()]
  setOptionalColumns(labels.req ~= nil, labels.dist ~= nil)
  for _, h in ipairs(frame.columns) do
    h.text:SetText(labels[h.key] or "")
    if mode() == "qdetail" then h:Hide()
    elseif h.key == "req" or h.key == "dist" then h:SetShown(labels[h.key] ~= nil)
    else h:Show() end
    if h.key == sort.key then
      h.arrow:Show()
      if sort.desc then h.arrow:SetTexCoord(0, 0.5625, 0, 1) else h.arrow:SetTexCoord(0, 0.5625, 1, 0) end
    else
      h.arrow:Hide()
    end
  end
end

local function refreshSources()
  local list = frame.sources
  local total = #state.sources
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  for i = 1, list.visible do
    local row = list.rows[i]
    local e = state.sources[i + offset]
    if e then
      row.entry = e
      local rank = e.rankName ~= "" and (" |cffff8800" .. e.rankName .. "|r") or ""
      local friendly = e.farmable == false and " |cff888888(friendly)|r" or ""
      row.left:SetText(e.name .. rank .. friendly)
      row.lvl:SetText(e.levelText)
      row.req:SetText(e.reqText or "")
      if e.dist then
        -- entrance distances in the dungeon colour; others grey once you leave the source's zone
        local color = e.distEntrance and "|cffc0a0ff" or (state.here and e.distMap == state.here and "" or "|cff999999")
        row.dist:SetText(color .. DB.FormatDistance(e.dist) .. (color ~= "" and "|r" or ""))
      else
        row.dist:SetText("")
      end
      row.mid:SetText(e.zone ~= "" and e.zone or (e.showUnknown and "|cff666666unknown|r" or ""))
      if e.rightText then
        row.right:SetText(e.rightText)
      elseif e.isRecipe then
        row.right:SetText("x" .. e.chance)
      elseif e.isLoot then
        row.right:SetText("|cff33ccff" .. fmtChance(e.chance) .. "|r")
      else
        local chance = e.chance < 0 and "|cff888888?|r" or fmtChance(e.chance) -- "?": no chance known yet
        if e.fromRecord then chance = "|cff33ccff" .. chance .. "|r" -- your own loot
        elseif e.fromCommunity then chance = "|cff40e0d0" .. chance .. "|r" end -- pooled with other players
        row.right:SetText(chance .. (e.quest and " |cffffff00Q|r" or ""))
      end
      row:Show()
    else
      row.entry = nil
      row:Hide()
    end
  end
  local note
  local filtered = total ~= #state.all and string.format(" (%d of %d after filters)", total, #state.all) or ""
  if state.view == "quests" then
    local q = state.quest
    if q then
      note = "Click a mob or object to pin it, an item to look it up, a quest to open it."
    end
  elseif state.view == "npcs" then
    if state.npc then note = Npc.note(filtered) end
  elseif state.view == "zones" then
    if state.zone then note = Zone.note(filtered) end
  elseif state.view == "mobs" then
    if state.mob then
      if #state.all == 0 then note = "Nothing recorded of this kind."
      elseif state.kind == "vend" then
        local R = recorder()
        local v = R and R.GetVendor(state.mob.id)
        note = string.format("%d items%s you saw for sale here%s. Click an item to look it up.", #state.all, filtered,
          v and not v.full and " (merchant filter was on: may be partial)" or "")
      else
        local R = recorder()
        local looted = R and R.GetLooted(state.kind, state.mob.id) or 0
        note = string.format("%d items%s from %d %s. Click an item to look it up; shift-click to link it.", #state.all, filtered,
          looted, LOOTED_NOUN[state.mob.kind] or "corpses")
      end
    end
  elseif state.item then
    if #state.all == 0 then note = "No known sources of this kind."
    elseif mode() == "quests" then
      note = string.format("%d quests%s. Click a quest to open it in the Quests view.", #state.all, filtered)
    elseif mode() == "used" then
      note = string.format("%d recipes%s. Click a row to look up the crafted item; shift-click to link it.", #state.all, filtered)
    elseif mode() == "made" then
      note = string.format("%d recipes%s. Click a row to look up the pattern or plans that teach it.", #state.all, filtered)
    elseif mode() == "vend" then
      local anyReq, anyRecorded, anyPeer = false, false, false
      for _, e in ipairs(state.all) do
        if e.vendor.requirement then anyReq = true end
        if e.vendor.fromPeer then anyPeer = true elseif e.vendor.fromSeen then anyRecorded = true end
      end
      note = string.format("%d vendors%s%s. Click a row to show the vendor on the map.%s%s", #state.all, filtered,
        state.more > 0 and (" (" .. state.more .. " did not have it when you visited)") or "",
        anyReq and " |cffffd100*|r = requirement (hover)." or "",
        (anyRecorded and " |cff33ccffBlue|r = price you saw." or "") .. (anyPeer and " |cff40e0d0Teal|r = price another player saw." or ""))
    elseif mode() == "fish" then
      note = string.format("%d places%s%s. Click a row to open its map.%s", #state.all, filtered,
        state.more > 0 and (" (" .. DB.UnlistedNote(state.more, #state.all) .. ")") or "", legend(state.all, "catches"))
    elseif mode() == "found" then
      note = string.format("Opening one of these %d items%s can give it. Click a row to look it up.", #state.all, filtered)
    elseif mode() == "contents" then
      note = string.format("%d items%s can come out of it%s. Click a row to look it up.", #state.all, filtered,
        state.more > 0 and (" (" .. DB.UnlistedNote(state.more, #state.all) .. ")") or "")
    elseif mode() == "de" then
      local _, desc = DB.GetDisenchant(state.item.id)
      note = string.format("What disenchanting it gives%s. Click a row to look it up.", desc and (" (" .. desc .. ")") or "")
    elseif mode() == "defrom" then
      note = string.format("Disenchanting items from these %d groups%s gives it. Click a group to list its items.", #state.all, filtered)
    elseif state.kind == "pool" then
      local pools = DB.GetItemPools(state.item.id)
      local first = pools[1] and pools[1].pool.label or ""
      local v = state.poolSummary
      local counts = ""
      if v and v.own.corpses > 0 then counts = " |cff33ccffYou: " .. DB.DescribePoolCounts(v.own) .. ".|r" end
      if v and v.all.corpses > v.own.corpses then counts = counts .. " |cff40e0d0With " .. v.players .. " players: " .. DB.DescribePoolCounts(v.all) .. ".|r" end
      if v and v.ratio then counts = counts .. string.format(" Chances x%.2f from these kills.", v.ratio) end
      note = string.format("A world drop from %d mobs%s, in %s%s.%s%s", #state.all, filtered, first,
        #pools > 1 and (" and " .. (#pools - 1) .. " more loot " .. (#pools > 2 and "pools" or "pool")) or "",
        counts ~= "" and counts or " Sort by Dist for the nearest. Click a row to show spawn points.", legend(state.all, "loot"))
    else
      note = string.format("%d sources%s%s. Click a row to show spawn points on the map.%s", #state.all, filtered,
        state.more > 0 and (" (" .. DB.UnlistedNote(state.more, #state.all) .. ")") or "", legend(state.all, "loot"))
    end
  end
  frame.sourceNote:SetText(note or "")
  updateSortArrows()
end

local function rebuildSourceView(resetScroll)
  applyFilterSort()
  if resetScroll then FauxScrollFrame_SetOffset(frame.sources.scroll, 0) end
  refreshSources()
end

-- You moved: new distances, and a re-sort if the list is sorted by them. Runs when the window
-- opens and on zone changes, not continuously, so rows do not move under the mouse.
local function updateDistances()
  if not COLUMN_LABELS[mode()].dist then return end
  local from = playerPosition()
  for _, e in ipairs(state.all) do setDistance(e, from) end
  rebuildSourceView(false)
end

local function updateZoneDropdown()
  local dd = frame.zoneDropdown
  if dd.SetDefaultText then
    dd:SetDefaultText(state.filter.zone or allLabel())
    if dd.Update then dd:Update() end
  elseif dd.SetText then
    dd:SetText(state.filter.zone or allLabel()) -- fallback cycling button
  end
end

local function setZoneFilter(zone)
  state.filter.zone = zone
  updateZoneDropdown()
  rebuildSourceView(true)
end

-- Filter-row controls that apply to the current view/tab.
local function updateFilterControls()
  local itemsView = state.view == "items"
  local itemList = itemsView and ITEM_LIST_KINDS[state.kind]
  frame.zoneDropdown:SetShown(itemsView and not itemList)
  local cb = frame.hideFriendly
  -- Zones: "Hide completed" on its quests, "Hide friendly" on its mobs and NPCs
  local zoneCheck = state.view == "zones" and (state.kind == "zquests" or state.kind == "zmobs" or state.kind == "znpcs")
  cb:SetShown((itemsView and not itemList and state.kind ~= "objs" and state.kind ~= "quests" and state.kind ~= "fish") or zoneCheck)
  if isRecipeMode() then
    cb.label:SetText("Hide SoD")
    cb:SetChecked(state.filter.hideSoD)
  elseif mode() == "zquests" then
    cb.label:SetText("Hide completed")
    cb:SetChecked(state.filter.hideDone)
  elseif isVendorMode() then
    cb.label:SetText("Hide other faction")
    cb:SetChecked(state.filter.hideOtherFaction)
  else
    cb.label:SetText("Hide friendly")
    cb:SetChecked(state.filter.hideFriendly)
  end
  -- Zones quests also get "Hide other faction" (the vendor lists' preference)
  frame.hideOtherSide:SetShown(zoneCheck and state.kind == "zquests")
  frame.hideOtherSide:SetChecked(state.filter.hideOtherFaction)
  local questsView = state.view == "quests"
  frame.nameFilter:SetShown(not questsView)
  frame.questText:SetShown(questsView and state.quest ~= nil and state.quest.text ~= nil)
  frame.sourcesPanel:SetShown(not questsView)
  frame.questGrid:SetShown(questsView and state.quest ~= nil)
  frame.nameFilter:ClearAllPoints()
  if itemsView and not itemList then
    frame.nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  else
    frame.nameFilter:SetPoint("LEFT", frame.filterRow, "LEFT", 6, 0)
  end
end

local function selectKind(kind)
  state.kind = kind
  state.kinds[state.view] = kind
  for _, tab in ipairs(frame.tabs) do
    if tab.kind == kind then tab:LockHighlight() else tab:UnlockHighlight() end
  end
  updateFilterControls()
  buildSources()
  updateZoneDropdown()
  rebuildSourceView(true)
end

local function kindHasData(item, kind)
  return (kind == "drops" and item.hasDrops) or (kind == "pool" and item.hasPool) or (kind == "objs" and item.hasObjects) or (kind == "skin" and item.hasSkinning)
    or (kind == "pick" and item.hasPickpocket) or (kind == "made" and item.hasCreatedBy) or (kind == "used" and item.hasUsedIn)
    or (kind == "quests" and item.hasQuests) or (kind == "vend" and item.hasVendors)
    or (kind == "fish" and item.hasFished) or (kind == "found" and item.hasFoundIn) or (kind == "contents" and item.hasContents)
    or (kind == "de" and item.hasDisenchant) or (kind == "defrom" and item.hasDisenchantedFrom) or false
end

local function mobKindHasData(mob, kind)
  local R = recorder()
  if not R or not mob then return false end
  if mob.kind == "fish" then return kind == "fish" and R.HasSourceData("fish", mob.id) end
  if mob.kind == "obj" then return kind == "objs" and R.HasSourceData("objs", mob.id) end
  if kind == "vend" then return R.HasVendor(mob.id) end
  return (kind == "drops" or kind == "skin" or kind == "pick") and R.HasSourceData(kind, mob.id)
end

-- Show the tabs for which `has(kind)` is true, packed left to right; pick one to select.
local function layoutTabs(has, preferred)
  local firstKind, prev
  local avail = frame.header:GetWidth()
  if type(avail) ~= "number" or avail <= 0 then avail = 500 end
  local x, rows = 0, 1
  for i, tab in ipairs(frame.tabs) do
    local k = KINDS[i]
    local label = (state.view == "mobs" and k.mobLabel) or (state.view == "items" and k.label) or (state.view == "npcs" and k.npcLabel)
      or (state.view == "zones" and k.zoneLabel) or nil
    local show = label ~= nil and has(tab.kind)
    if label then tab:SetText(label) end
    -- size each tab to its label so seven fit on narrow windows
    local textWidth = tab.GetTextWidth and tab:GetTextWidth()
    local w = math.max(64, (type(textWidth) == "number" and textWidth or 56) + 20)
    tab:SetWidth(w)
    tab:SetShown(show)
    if show then
      -- wrap onto another row when the details panel is too narrow for every tab
      if prev and x + TAB_GAP + w > avail then x, prev, rows = 0, nil, rows + 1 end
      tab:ClearAllPoints()
      if prev then
        tab:SetPoint("LEFT", prev, "RIGHT", TAB_GAP, 0)
        x = x + TAB_GAP + w
      else
        tab:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT", 0, -8 - (rows - 1) * (TAB_H + TAB_GAP))
        x = w
      end
      prev = tab
      if not firstKind then firstKind = tab.kind end
    end
  end
  frame.tabRows, frame.tabHas = rows, has
  local fy = -36 - (rows - 1) * (TAB_H + TAB_GAP)
  frame.filterRow:ClearAllPoints()
  frame.filterRow:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT", 0, fy)
  frame.filterRow:SetPoint("TOPRIGHT", frame.header, "BOTTOMRIGHT", 0, fy)
  return has(preferred) and preferred or firstKind or "drops"
end

---------------------------------------------------------------- navigation history
local function updateBackButton()
  if state.history[#state.history] then frame.back:Enable() else frame.back:Disable() end
end

local function currentEntry()
  if state.view == "mobs" then
    if not state.mob then return nil end
    return { view = "mobs", id = state.mob.id, mobKind = state.mob.kind, kind = state.kind, query = state.query }
  end
  if state.view == "quests" then
    if not state.quest then return nil end
    return { view = "quests", id = state.quest.id, kind = state.kind, query = state.query, scope = state.questFilter.scope }
  end
  if state.view == "npcs" then
    if not state.npc then return nil end
    return { view = "npcs", id = state.npc.id, kind = state.kind, query = state.query }
  end
  if state.view == "zones" then
    if not state.zone then return nil end
    return { view = "zones", id = state.zone.key, kind = state.kind, query = state.query }
  end
  if not state.item then return nil end
  return { view = "items", id = state.item.id, kind = state.kind, query = state.query }
end

local function pushHistory()
  local e = currentEntry()
  if not e then return end
  local h = state.history
  local top = h[#h]
  if top and top.view == e.view and top.id == e.id and top.mobKind == e.mobKind and top.query == e.query then return end
  h[#h + 1] = e
  if #h > HISTORY_MAX then table.remove(h, 1) end
end

local function clearSelectionDisplay()
  frame.header:Hide()
  for _, tab in ipairs(frame.tabs) do tab:Hide() end
  frame.tabHas = nil
  state.all = {}
  updateFilterControls()
  rebuildSourceView(true)
end

-- Show an item (Items view). Records the previous selection for the back button unless restoring.
local function selectItem(id, restoring)
  if not restoring and (not state.item or state.item.id ~= id) then pushHistory() end
  local item = id and DB.GetItem(id)
  state.item = item
  updateBackButton()
  if not item then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  frame.header:Show()
  frame.header.icon:SetTexture(itemIcon(id))
  frame.header.name:SetText(qcolor(item.name, item.quality))
  frame.header.info:SetText(string.format("ilvl %d  |cff888888id %d|r", item.itemLevel or 0, id)
    .. (item.eventName and ("  ·  |cff" .. EVENT_HEX .. item.eventName .. " only|r") or ""))
  selectKind(layoutTabs(function(k) return kindHasData(item, k) end, state.kind))
  refreshResults()
end

-- Show a looted mob/object (My Loot view).
local function selectMob(kind, id, restoring)
  if not restoring and (not state.mob or state.mob.kind ~= kind or state.mob.id ~= id) then pushHistory() end
  local ent = kind and id and sourceEntity(kind, id)
  state.mob = ent and { kind = kind, id = id, name = ent.name } or nil
  updateBackButton()
  if not state.mob then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  local R = recorder()
  frame.header:Show()
  frame.header.icon:SetTexture(kind == "obj" and ICON_OBJ or kind == "fish" and ICON_FISH or ICON_MOB)
  frame.header.name:SetText(ent.name)
  local parts = {}
  if kind == "npc" and ent.minLevel and ent.minLevel > 0 then
    parts[#parts + 1] = "Lvl " .. (ent.minLevel == ent.maxLevel and ent.minLevel or (ent.minLevel .. "-" .. ent.maxLevel))
  end
  if kind ~= "fish" then parts[#parts + 1] = DB.DescribeLocation(ent) end
  if R then
    if kind == "fish" then parts[#parts + 1] = R.GetLooted("fish", id) .. " catches"
    elseif kind == "obj" then parts[#parts + 1] = R.GetLooted("objs", id) .. " opened"
    else
      local looted = R.GetLooted("drops", id)
      local v = R.GetVendor(id)
      if looted > 0 or not v then parts[#parts + 1] = looted .. " corpses looted" end
      if v then parts[#parts + 1] = "sells " .. #v.items .. " items" end
    end
  end
  local last = R and R.LastUpdated(kind, id) or 0
  if last > 0 then parts[#parts + 1] = "last " .. fmtAgo(last) end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map" .. (kind == "npc" and "  ·  right-click: NPC details" or "") .. "|r")
  local mob = state.mob
  selectKind(layoutTabs(function(k) return mobKindHasData(mob, k) end, state.kind))
  refreshResults()
end

-- Show a quest (Quests view).
local function selectQuest(id, restoring)
  if not restoring and (not state.quest or state.quest.id ~= id) then pushHistory() end
  local q = id and DB.GetQuest(id)
  state.quest = q
  updateBackButton()
  if not q then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  frame.header:Show()
  frame.header.icon:SetTexture(QUEST_ICON)
  frame.header.name:SetText(q.name .. (q.isNewInForever and "  |cff33ff99New in Forever|r" or "") .. DB.QuestTags(q))
  local parts = { "Level " .. q.level .. (q.reqLevel > 0 and (" (req " .. q.reqLevel .. ")") or "") }
  if q.side ~= 0 then parts[#parts + 1] = (q.side == 1 and "|cff3399ff" or "|cffff3333") .. q.sideName .. "|r" end
  if q.zoneName then parts[#parts + 1] = q.zoneName end
  if #q.classNames > 0 then parts[#parts + 1] = table.concat(q.classNames, "/") end
  if q.skill then parts[#parts + 1] = q.skill.name .. " " .. q.skill.value end
  if q.eventName then parts[#parts + 1] = "|cff" .. EVENT_HEX .. q.eventName .. "|r" end
  local status = questStatus(q.id)
  if status == "done" then parts[#parts + 1] = "|cff33ff99completed|r"
  elseif status == "ready" then parts[#parts + 1] = "|cff33ff99ready to turn in|r"
  elseif status == "active" then parts[#parts + 1] = "|cffffd100in your log|r" end
  local chain = DB.ChainLabel(q.id)
  if chain then parts[#parts + 1] = "|cffd0b070" .. chain .. " in chain|r" end
  local hasGiver = #q.starts.npcs + #q.starts.objects > 0
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. (hasGiver and "  |cff888888click: map|r" or ""))
  frame.questText:SetText(q.text or "")
  frame.questText:SetShown(q.text ~= nil)
  layoutTabs(function() return false end)
  selectKind("qdetail")
  renderQuestGrid(q)
  refreshResults()
end

local function setSearchText(text)
  frame.restoring = true
  frame.search:SetText(text or "")
  frame.restoring = false
end

-- Does a My Loot source pass the type and time filters?
local function lootFilterPass(s)
  local f, kind = state.loot, state.loot.kind
  if kind == "mob" and not (s.kind == "npc" and (s.looted > 0 or s.skinned > 0 or s.picked > 0)) then return false end
  if kind == "vendor" and not (s.kind == "npc" and (s.sells or 0) > 0) then return false end
  if (kind == "obj" or kind == "fish") and s.kind ~= kind then return false end
  if f.within > 0 and (s.t or 0) < now() - f.within then return false end
  return true
end

-- My Loot results: name search over recorded sources, filtered, in the chosen order
-- (within each search score group). Sets state.lootTotal to the unfiltered count.
local function mobSearch(text)
  local R = recorder()
  local entries, total = {}, 0
  for _, s in ipairs(R and R.ListSources() or {}) do
    total = total + 1
    if lootFilterPass(s) then
      local ent = sourceEntity(s.kind, s.id)
      entries[#entries + 1] = { kind = s.kind, id = s.id, name = ent and ent.name or ("#" .. s.id), t = s.t or 0,
                                looted = s.looted, skinned = s.skinned, picked = s.picked, items = s.items, sells = s.sells or 0 }
    end
  end
  state.lootTotal = total
  local sort = state.loot.sort
  return Search.Rank(entries, text, nil, function(a, b)
    if sort == "recent" and a.t ~= b.t then return a.t > b.t end
    if sort == "name" then return false end -- Rank breaks ties by name
    if a.looted ~= b.looted then return a.looted > b.looted end
    if a.sells ~= b.sells then return a.sells > b.sells end
    return a.t > b.t
  end)
end

-- Your quest log, in log order: { { id, name, zone = the log header above it }, ... }. Headers you
-- collapsed in the game's quest log hide their quests here too (the game doesn't list them).
function QuestLog.read()
  local QL, out = C_QuestLog, {}
  local function plainv(v) if type(issecretvalue) == "function" and issecretvalue(v) then return nil end return v end
  local entries = QL and QL.GetNumQuestLogEntries and plainv((QL.GetNumQuestLogEntries())) or 0
  local zone
  for i = 1, type(entries) == "number" and entries or 0 do
    local ok, info = pcall(QL.GetInfo, i)
    info = ok and type(info) == "table" and info or nil
    local title, id = info and plainv(info.title), info and plainv(info.questID)
    if info and plainv(info.isHeader) then
      zone = title
    elseif info and type(id) == "number" and id > 0 and not plainv(info.isHidden) then
      out[#out + 1] = { id = id, name = title or ("quest " .. id), zone = zone }
    end
  end
  return out
end

QuestLog.SCOPES = { { "log", "My quest log" }, { "all", "All quests" } }
QuestLog.STATUS = { { "all", "Any status" }, { "ready", "Ready to turn in" }, { "active", "In progress" } }
QuestLog.zones = { { "", "All zones" } } -- refilled from the log's headers (the dropdown reads it when opened)
QuestLog.total, QuestLog.shown = 0, 0

-- The quest log filtered by the sidebar (zone, status) and the search text (every word in the
-- name, or the quest id): the log's headers ({ header = zone }) each followed by its quests
-- ({ id, name, score = 1, inLog = true }), in log order.
function QuestLog.search(text)
  local f = state.questFilter
  local all = QuestLog.read()
  local zones, seen = QuestLog.zones, {}
  for i = #zones, 2, -1 do zones[i] = nil end
  for _, e in ipairs(all) do
    if e.zone and not seen[e.zone] then seen[e.zone] = true zones[#zones + 1] = { e.zone, e.zone } end
  end
  if f.zone ~= "" and not seen[f.zone] then f.zone = "" end -- that zone's quests are gone
  local words = {}
  for w in string.lower(text or ""):gmatch("%S+") do words[#words + 1] = w end
  local out, shown, lastZone = {}, 0, false
  for _, e in ipairs(all) do
    local ok = f.zone == "" or e.zone == f.zone
    if ok and f.status ~= "all" then ok = questStatus(e.id) == f.status end
    if ok then
      local lname = string.lower(e.name)
      for _, w in ipairs(words) do
        if not lname:find(w, 1, true) and tostring(e.id) ~= w then ok = false break end
      end
    end
    if ok then
      if e.zone ~= lastZone then out[#out + 1] = { header = e.zone or "Other quests" } lastZone = e.zone end
      out[#out + 1] = { id = e.id, name = e.name, score = 1, inLog = true }
      shown = shown + 1
    end
  end
  QuestLog.total, QuestLog.shown = #all, shown
  return out
end

-- Quests for the sidebar: your quest log (filtered), or every quest matching the text.
local function questSearch(text)
  if state.questFilter.scope == "log" then return QuestLog.search(text) end
  if (text or ""):match("^%s*$") then return {} end
  local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
  return Search.FindQuests(text, 60, faction)
end

local VIEW_HINT = { items = "Item name, link or id", mobs = "Mob, node, vendor or zone", quests = "Quest name or id", npcs = "NPC name or title", zones = "Zone or dungeon name" }

-- Switch between the Items, My Loot and Quests views, keeping each view's search and selection.
local function setView(view)
  if state.view == view then return end
  state.queries[state.view] = state.query
  state.kinds[state.view] = state.kind
  state.view = view
  state.query = state.queries[view] or ""
  state.kind = state.kinds[view] or "drops"
  state.filter.text = ""
  frame.nameFilter:SetText("")
  for _, b in ipairs(frame.viewButtons) do
    if b.view == view then b:LockHighlight() else b:UnlockHighlight() end
  end
  if frame.search.Instructions then frame.search.Instructions:SetText(VIEW_HINT[view]) end
  layoutSidebar()
  setSearchText(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  if view == "mobs" then
    state.results = mobSearch(state.query)
    if state.mob then selectMob(state.mob.kind, state.mob.id, true) else clearSelectionDisplay() refreshResults() end
  elseif view == "quests" then
    state.results = questSearch(state.query)
    if state.quest then selectQuest(state.quest.id, true) else clearSelectionDisplay() refreshResults() end
  elseif view == "npcs" then
    state.results = Npc.search(state.query)
    if state.npc then Npc.select(state.npc.id, true) else clearSelectionDisplay() refreshResults() end
  elseif view == "zones" then
    state.results = Zone.search(state.query)
    local here = not state.zone and DB.CurrentZoneKey()
    if state.zone or here then Zone.select(state.zone and state.zone.key or here, true) else clearSelectionDisplay() refreshResults() end
  else
    state.results = state.query ~= "" and Search.Find(state.query, 60) or {}
    if state.item then selectItem(state.item.id, true) else clearSelectionDisplay() refreshResults() end
  end
end

local function goBack()
  local entry = table.remove(state.history)
  if not entry then return end
  if entry.view ~= state.view then
    -- switch without disturbing the other view's saved state, then restore the entry
    setView(entry.view)
  end
  state.query = entry.query or ""
  setSearchText(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  state.kind = entry.kind or state.kind
  if entry.view == "mobs" then
    state.results = mobSearch(state.query)
    selectMob(entry.mobKind, entry.id, true)
  elseif entry.view == "quests" then
    if entry.scope then state.questFilter.scope = entry.scope layoutSidebar() end -- the list you came from
    state.results = questSearch(state.query)
    selectQuest(entry.id, true)
  elseif entry.view == "npcs" then
    state.results = Npc.search(state.query)
    Npc.select(entry.id, true)
  elseif entry.view == "zones" then
    state.results = Zone.search(state.query)
    Zone.select(entry.id, true)
  else
    state.results = state.query ~= "" and Search.Find(state.query, 60) or {}
    selectItem(entry.id, true)
  end
end

local function runSearch(text)
  state.query = text or ""
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  if state.view == "mobs" then
    state.results = mobSearch(state.query)
    refreshResults()
    local first = state.results[1]
    if first and (first.score == 3 or (#state.results == 1 and state.query ~= "")) then selectMob(first.kind, first.id) end
    return
  end
  if state.view == "quests" then
    state.results = questSearch(state.query)
    refreshResults()
    local first = state.results[1]
    if first and (first.score == 3 or #state.results == 1) then selectQuest(first.id) end
    return
  end
  if state.view == "zones" then
    state.results = Zone.search(state.query)
    refreshResults()
    local first = state.results[1]
    if first and state.query ~= "" and (first.score == 3 or #state.results == 1) then Zone.select(first.key) end
    return
  end
  if state.view == "npcs" then
    state.results = Npc.search(state.query)
    refreshResults()
    local first = state.results[1]
    -- a single exact name selects it (many NPCs share a name: then pick from the list)
    if first and state.query ~= "" and (#state.results == 1 or (first.score == 3 and not (state.results[2] and state.results[2].score == 3))) then
      Npc.select(first.id)
    end
    return
  end
  state.results = Search.Find(state.query, 60)
  refreshResults()
  if #state.results == 1 or (state.results[1] and state.results[1].score == 3) then
    selectItem(state.results[1].id)
  elseif state.item and not state.results[1] then
    selectItem(nil)
  end
end

-- From another view: open an item in the Items view (one back step returns).
local function openItemFromOther(itemId)
  pushHistory()
  setView("items")
  state.query = tostring(itemId)
  setSearchText(state.query)
  state.results = Search.Find(state.query, 60)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  selectItem(itemId, true)
  updateBackButton()
end
local openItemFromLoot = openItemFromOther

-- Open a quest in the Quests view (from the Items view, or from the Chain tab).
local function openQuest(questId)
  if state.view == "quests" then selectQuest(questId) return end
  pushHistory()
  -- searched by its id: a quest not in your log needs the All quests scope to be listed
  local st = questStatus(questId)
  if st ~= "ready" and st ~= "active" then state.questFilter.scope = "all" end
  setView("quests")
  state.query = tostring(questId)
  setSearchText(state.query)
  state.results = questSearch(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  selectQuest(questId, true)
  updateBackButton()
end

---------------------------------------------------------------- layout / persistence
local function relayoutSources()
  -- the details panel changed size: re-wrap the tabs (this can move the list, so measure after)
  if frame.tabHas then
    local before = frame.tabRows
    layoutTabs(frame.tabHas, state.kind)
    if frame.tabRows ~= before then return end -- the list moves; OnSizeChanged runs again
  end
  local h = frame.sourcesPanel:GetHeight()
  local n = math.max(1, math.floor(h / SOURCE_H))
  if n ~= frame.sources.visible then
    ensureRows(frame.sources, n)
    refreshSources()
  end
end

-- Sidebar width: the saved one, kept between SIDEBAR_MIN and what leaves DETAILS_MIN for details.
local function applySidebarWidth()
  local want = db().window.sidebar or SIDEBAR_W
  local fw = frame:GetWidth()
  if type(fw) ~= "number" or fw <= 0 then fw = DEFAULT_W end
  local w = math.floor(math.max(SIDEBAR_MIN, math.min(want, fw - PAD_L - PAD_R - GAP - DETAILS_MIN)))
  if w == frame.sidebarW then return end
  frame.sidebarW = w
  frame.resultsPanel:SetWidth(w)
  frame.search:SetWidth(w - 34)
  if frame.layoutLootFilters then frame.layoutLootFilters(w) end
  if frame.layoutNpcFilters then frame.layoutNpcFilters(w) end
  if frame.layoutQuestFilters then frame.layoutQuestFilters(w) end
  if frame.layoutZoneFilters then frame.layoutZoneFilters(w) end
  frame.header:ClearAllPoints()
  frame.header:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L + w + GAP, -40)
  frame.header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD_R, -40)
end

local function relayoutResults()
  local h = frame.resultsPanel:GetHeight()
  local n = math.max(1, math.floor(h / RESULT_H))
  if n ~= frame.results.visible then
    ensureRows(frame.results, n)
    for _, r in ipairs(frame.results.rows) do
      if not r.sidebarLayout then
        r.left:SetPoint("RIGHT", r.right, "LEFT", -4, 0)
        r.right:SetWidth(RESULT_RIGHT_W.items)
        r.sidebarLayout = true
      end
    end
    refreshResults()
  end
end

local function saveLayout()
  local w = db().window
  w.width, w.height, w.layout = frame:GetWidth(), frame:GetHeight(), LAYOUT_VERSION
  local point, _, relPoint, x, y = frame:GetPoint(1)
  w.point, w.relPoint, w.x, w.y = point, relPoint, x, y
end

-- The largest size that keeps the whole window on screen, resize grip included.
local SCREEN_MARGIN = 16
local function screenMax()
  local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
  if type(sw) ~= "number" or sw <= 0 then sw = DEFAULT_W + SCREEN_MARGIN end
  if type(sh) ~= "number" or sh <= 0 then sh = DEFAULT_H + SCREEN_MARGIN end
  -- the window's own units shrink as its scale (Options) grows
  local scale = frame and frame:GetScale()
  if type(scale) ~= "number" or scale <= 0 then scale = 1 end
  sw, sh = sw / scale, sh / scale
  return math.max(MIN_W, math.floor(sw - SCREEN_MARGIN)), math.max(MIN_H, math.floor(sh - SCREEN_MARGIN))
end

-- Dragging the grip can't make the window bigger than the screen; a saved size that no longer
-- fits (smaller resolution, bigger UI scale, or saved before this limit) shrinks and re-centres.
local function fitToScreen()
  local maxW, maxH = screenMax()
  if frame.SetResizeBounds then frame:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
  elseif frame.SetMinResize then
    frame:SetMinResize(MIN_W, MIN_H)
    if frame.SetMaxResize then frame:SetMaxResize(maxW, maxH) end
  end
  local w, h = frame:GetWidth(), frame:GetHeight()
  if w > maxW or h > maxH then
    frame:SetSize(math.min(w, maxW), math.min(h, maxH))
    frame:ClearAllPoints()
    frame:SetPoint("CENTER")
    saveLayout()
  end
end

-- Default size, centred, default sidebar width (/woogle reset, double-click the resize grip).
-- Scale and Escape from Options (UI/Options.lua); called when they change and when the window is built.
function UI.ApplyOptions()
  if not frame or not ns.Options then return end
  frame:SetScale(ns.Options.Get("scale") or 1)
  fitToScreen()
  local at
  for i, name in ipairs(UISpecialFrames) do if name == "WoogleFrame" then at = i end end
  if ns.Options.Get("escapeCloses") then
    if not at then tinsert(UISpecialFrames, "WoogleFrame") end
  elseif at then
    table.remove(UISpecialFrames, at)
  end
end

function UI.ResetLayout()
  local w = db().window
  w.width, w.height, w.point, w.relPoint, w.x, w.y, w.sidebar = DEFAULT_W, DEFAULT_H, nil, nil, nil, nil, nil
  if not frame then return end
  frame:SetSize(DEFAULT_W, DEFAULT_H)
  frame:ClearAllPoints()
  frame:SetPoint("CENTER")
  fitToScreen()
  saveLayout()
  applySidebarWidth()
end

local SORT_PREFS = { src = "sort", used = "usedSort", made = "madeSort", mob = "mobSort", quests = "itemQuestSort",
                     vend = "vendorSort", mobvend = "mobVendorSort",
                   }

local function restoreLayout()
  local w = db().window
  if w.layout ~= LAYOUT_VERSION then w.width, w.height, w.layout = DEFAULT_W, DEFAULT_H, LAYOUT_VERSION end
  frame:SetSize(math.max(MIN_W, w.width or DEFAULT_W), math.max(MIN_H, w.height or DEFAULT_H))
  frame:ClearAllPoints()
  if w.point then frame:SetPoint(w.point, UIParent, w.relPoint or w.point, w.x or 0, w.y or 0) else frame:SetPoint("CENTER") end
  fitToScreen()
  local ui = db().ui
  -- 0.13: Sold by sorts nearest-first by default; forget the price sort saved before that existed
  if (ui.sortVersion or 1) < 2 then ui.vendorSortKey, ui.vendorSortDesc, ui.sortVersion = nil, nil, 2 end
  for m, prefix in pairs(SORT_PREFS) do
    if ui[prefix .. "Key"] then state.sorts[m].key, state.sorts[m].desc = ui[prefix .. "Key"], ui[prefix .. "Desc"] and true or false end
  end
  state.filter.hideFriendly = ui.hideFriendly and true or false
  state.filter.hideSoD = ui.hideSoD and true or false
  state.filter.hideOtherFaction = ui.hideOtherFaction and true or false
  state.loot.kind = ui.lootKind or state.loot.kind
  state.loot.within = ui.lootWithin or state.loot.within
  state.loot.sort = ui.lootSort or state.loot.sort
  state.npcFilter = ui.npcFilter or state.npcFilter
  state.zoneFilter = ui.zoneFilter or state.zoneFilter
  state.filter.hideDone = ui.hideDone and true or false
  state.questFilter.scope = ui.questScope or state.questFilter.scope
  state.questFilter.status = ui.questStatus or state.questFilter.status
end

local function savePrefs()
  local ui = db().ui
  for m, prefix in pairs(SORT_PREFS) do ui[prefix .. "Key"], ui[prefix .. "Desc"] = state.sorts[m].key, state.sorts[m].desc end
  ui.hideFriendly = state.filter.hideFriendly
  ui.hideSoD = state.filter.hideSoD
  ui.hideOtherFaction = state.filter.hideOtherFaction
  ui.lootKind, ui.lootWithin, ui.lootSort = state.loot.kind, state.loot.within, state.loot.sort
  ui.npcFilter = state.npcFilter
  ui.zoneFilter, ui.hideDone = state.zoneFilter, state.filter.hideDone
  ui.questScope, ui.questStatus = state.questFilter.scope, state.questFilter.status
end

---------------------------------------------------------------- tooltips
local function recipeTooltip(e)
  local r = e.recipe
  if not r then return end
  GameTooltip:SetText(r.name, 1, 0.82, 0)
  GameTooltip:AddLine(r.profession .. (r.learnAt and ("  |cffffffff(learn at " .. r.learnAt .. ")|r") or "  |cff888888(learn-at skill unknown)|r"), 0.8, 0.8, 0.8)
  if r.isNewInForever then
    GameTooltip:AddLine("New in WoW: Forever", 0.2, 1, 0.6)
  elseif r.isSoD then
    GameTooltip:AddLine("Season of Discovery recipe in the client data; may not be obtainable in Forever", 0.6, 0.6, 0.6, true)
  end
  if (r.yellow or 0) > 0 or (r.grey or 0) > 0 then
    GameTooltip:AddLine(string.format("|cffffff00yellow %d|r  |cff40c040green %d|r  |cff808080grey %d|r", r.yellow or 0, math.floor(((r.yellow or 0) + (r.grey or 0)) / 2), r.grey or 0), 1, 1, 1)
  end
  local made = r.createdItem and DB.GetItem(r.createdItem)
  if made then GameTooltip:AddLine("Creates: " .. qcolor(made.name, made.quality) .. (r.createdCount > 1 and (" x" .. r.createdCount) or ""), 1, 1, 1) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Reagents:", 1, 0.82, 0)
  for _, rg in ipairs(r.reagents) do
    local it = DB.GetItem(rg.id)
    local nm = it and qcolor(it.name, it.quality) or ("item " .. rg.id)
    local mark = (state.item and rg.id == state.item.id) and "|cff33ccff> |r" or "  "
    GameTooltip:AddLine(mark .. rg.count .. " x " .. nm, 1, 1, 1)
  end
  local trainers = #DB.TrainersOf(r.id)
  if r.teachItem then
    local ti = DB.GetItem(r.teachItem)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Learned from: " .. (ti and qcolor(ti.name, ti.quality) or ("item " .. r.teachItem)), 0.9, 0.9, 0.9)
  elseif trainers > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Taught by " .. trainers .. (trainers == 1 and " trainer" or " trainers"), 0.9, 0.9, 0.9)
  elseif r.learnAt then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Learned from a trainer", 0.9, 0.9, 0.9)
  end
  if not e.isMade then
    GameTooltip:AddLine("Click to look up the crafted item", 0.5, 0.8, 1)
  elseif r.teachItem then
    GameTooltip:AddLine("Click to see where the recipe item comes from", 0.5, 0.8, 1)
  elseif trainers > 0 then
    GameTooltip:AddLine("Click to list the trainers, nearest first", 0.5, 0.8, 1)
  end
end

-- The bundled (Classic) rate for this item from the selected source, if any.
local function classicChanceFor(itemId, kind, sourceId)
  for _, s in ipairs(DB.GetSources(itemId, kind) or {}) do
    if s.id == sourceId then return s.classicChance or (not s.fromRecord and s.chance) or nil end
  end
  return nil
end

local function lootTooltip(e)
  if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(string.format("You got it from %d of %d %s (%s)", e.seen, e.looted,
    state.mob and LOOTED_NOUN[state.mob.kind] or "corpses", fmtChance(e.chance)), 0.2, 0.8, 1)
  if e.qty > e.seen then GameTooltip:AddLine(string.format("%d in total, %.1f each time", e.qty, e.qty / e.seen), 0.8, 0.8, 0.8) end
  local when = fmtWhen(e.lastGot)
  if when then GameTooltip:AddLine("Last got " .. when .. " (" .. fmtAgo(e.lastGot) .. ")", 0.6, 0.8, 1) end
  local classic = state.mob and classicChanceFor(e.id, state.kind, state.mob.id)
  if classic then classicDataLine(classic) end
  GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
end

-- "With other players: 34 of 120 corpses, 5 players (28%)" for a pooled rate (Recorder/Sync.lua).
local function communityLine(e, noun)
  if not e.cLooted or e.cLooted <= 0 then return end
  GameTooltip:AddLine(string.format("With other players: %d of %d %s, %d players (%s)", e.cSeen or 0, e.cLooted, noun,
    e.cPlayers or 0, fmtChance((e.cSeen or 0) / e.cLooted * 100)), 0.25, 0.88, 0.82)
  if not e.fromCommunity and not e.fromRecord then
    GameTooltip:AddLine(string.format("Used once %d players and %d %s back it", ns.Options and ns.Options.Get("syncMinPlayers") or 2,
      ns.Recorder and ns.Recorder.MIN_SAMPLES or 10, noun), 0.5, 0.5, 0.5)
  end
end

local function fishTooltip(e)
  GameTooltip:SetText(e.fish.name, 1, 0.82, 0)
  if e.zone ~= "" and e.zone ~= e.fish.name then GameTooltip:AddLine(e.zone, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  if e.looted then
    GameTooltip:AddLine(string.format("Your catches here: %d of %d (%s)", e.seen or 0, e.looted, fmtChance((e.seen or 0) / e.looted * 100)), 0.2, 0.8, 1)
    if not e.fromRecord then
      GameTooltip:AddLine(string.format("Used once you have %d catches", ns.Recorder and ns.Recorder.MIN_SAMPLES or 10), 0.5, 0.5, 0.5)
    end
  end
  communityLine(e.fish, "catches")
  if e.classicChance then GameTooltip:AddLine("Classic data: " .. fmtChance(e.classicChance) .. " of catches", 0.9, 0.9, 0.9) end
  if e.uiMap then GameTooltip:AddLine("Click to open the map", 0.5, 0.8, 1) end
end

local function itemRefTooltip(e)
  if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  local count = DB.FormatCount(e.min, e.max)
  local what = state.kind == "found" and ("Opening it gives " .. (state.item and state.item.name or "the item"))
    or state.kind == "contents" and "Comes out of it" or "Disenchanting gives it"
  GameTooltip:AddLine(string.format("%s%s: %s", what, count ~= "" and (" (" .. count .. ")") or "", fmtChance(e.chance)), 0.8, 0.8, 0.8)
  if e.quest then GameTooltip:AddLine("Only while on a quest that needs it", 1, 1, 0) end
  GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
end

-- "Nearest: 320 yd in Westfall" for a row with a distance.
local function distanceLine(e)
  if not e.dist then return end
  local where = e.distEntrance and " to the instance entrance" or (e.distMap and (" in " .. DB.GetMapName(e.distMap)) or "")
  GameTooltip:AddLine("Nearest: " .. DB.FormatDistance(e.dist) .. where, 0.75, 0.75, 1)
end

local function sourceTooltip(e)
  local ent = e.isObject and DB.GetObject(e.id) or DB.GetNpc(e.id)
  if not ent then return end
  GameTooltip:SetText(ent.name, 1, 0.82, 0)
  if ent.subName and ent.subName ~= "" then GameTooltip:AddLine(ent.subName, 0.8, 0.8, 0.8) end
  if ent.spawns then
    for uiMap, pts in pairs(ent.spawns) do
      GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), #pts .. " spawn points", 1, 1, 1, 0.7, 0.7, 0.7)
    end
  end
  if ent.instances then
    for _, area in ipairs(ent.instances) do
      local inst = DB.GetInstance(area)
      GameTooltip:AddLine("Inside " .. (inst and inst.name or ("instance " .. area)), 1, 1, 1)
    end
  end
  distanceLine(e)
  GameTooltip:AddLine(" ")
  if e.looted then
    GameTooltip:AddLine(string.format("Your loot: %d of %d corpses (%s)", e.seen or 0, e.looted, fmtChance((e.seen or 0) / e.looted * 100)), 0.2, 0.8, 1)
    if e.pool then -- a world drop: counted with the other mobs of its pools, never alone
      if not e.poolScaled then GameTooltip:AddLine("Counted with the other mobs of its loot pools (see the note below the list)", 0.5, 0.5, 0.5, true) end
    elseif not e.fromRecord then
      GameTooltip:AddLine(string.format("Used once you have looted %d", ns.Recorder and ns.Recorder.MIN_SAMPLES or 10), 0.5, 0.5, 0.5)
    end
  end
  communityLine(e, "corpses")
  if e.classicChance then
    classicDataLine(e.classicChance, e.quest)
    local pool = e.pool and DB.GetPool(e.pool)
    if pool then GameTooltip:AddLine("World drop: " .. pool.label .. " (" .. #pool.mobs .. " mobs share it)", 0.63, 0.63, 1, true) end
    local v = e.poolScaled and state.poolSummary
    if v then
      GameTooltip:AddLine(string.format("Chance x%.2f: %s across this item's world-drop mobs (%s)", v.ratio,
        v.source == "own" and "your kills" or "kills by you and other players", DB.DescribePoolCounts(v.source == "own" and v.own or v.all)),
        v.source == "own" and 0.2 or 0.25, v.source == "own" and 0.8 or 0.88, v.source == "own" and 1 or 0.82, true)
    end
  elseif e.peerOnly then
    GameTooltip:AddLine("Not in the bundled data: seen by other players", 0.6, 0.6, 0.6)
  elseif e.recordedOnly then
    GameTooltip:AddLine("Not in the bundled data: seen only in your own loot", 0.6, 0.6, 0.6)
  end
  if ent.recordedSpawns then GameTooltip:AddLine("Location from where you met it", 0.6, 0.6, 0.6) end
  local qs = e.isObject and DB.QuestsForObject(e.id) or DB.QuestsForNpc(e.id)
  if #qs.starts > 0 then GameTooltip:AddLine("Starts " .. #qs.starts .. (#qs.starts == 1 and " quest" or " quests"), 1, 0.82, 0) end
  if #qs.ends > 0 then GameTooltip:AddLine("Ends " .. #qs.ends .. (#qs.ends == 1 and " quest" or " quests"), 1, 0.82, 0) end
  if not e.isObject then
    local tr = DB.GetTrainer(e.id)
    if tr then GameTooltip:AddLine(tr.label .. ": " .. #tr.spells .. " spells", 1, 0.82, 0) end
  end
  if e.inNpcView then GameTooltip:AddLine("Click to open", 0.5, 0.8, 1) return end
  GameTooltip:AddLine("Click to show on the map", 0.5, 0.8, 1)
  if not e.isObject then GameTooltip:AddLine("Right-click to open in NPCs", 0.5, 0.8, 1) end
end

local function vendorTooltip(e)
  local v = e.vendor
  local ent = DB.GetNpc(e.id)
  if not ent then return end
  GameTooltip:SetText(ent.name, 1, 0.82, 0)
  if ent.subName and ent.subName ~= "" then GameTooltip:AddLine("<" .. ent.subName .. ">", 0.8, 0.8, 0.8) end
  if ent.spawns then
    for uiMap, pts in pairs(ent.spawns) do
      GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), #pts .. (#pts == 1 and " spot" or " spots"), 1, 1, 1, 0.7, 0.7, 0.7)
    end
  end
  if ent.instances then
    for _, area in ipairs(ent.instances) do
      local inst = DB.GetInstance(area)
      GameTooltip:AddLine("Inside " .. (inst and inst.name or ("instance " .. area)), 1, 1, 1)
    end
  end
  distanceLine(e)
  GameTooltip:AddLine(" ")
  local label = v.estimated and "Base price (estimated)" or (v.discounted and "Base price" or "Price")
  GameTooltip:AddDoubleLine(label .. ((v.stack or 1) > 1 and (" (stack of " .. v.stack .. ")") or ""), DB.FormatVendorPrice(v), 1, 1, 1, 1, 1, 1)
  local paid = DB.DescribePaid(v)
  if paid then GameTooltip:AddLine(paid .. (v.discounted and " with a reputation discount" or ""), 0.2, 0.8, 1, true) end
  if v.maybeDiscounted then
    GameTooltip:AddLine("Seen at " .. (v.paidStanding or "Friendly or better") .. ": may include a reputation discount", 0.6, 0.6, 0.6, true)
  end
  if v.priceChanged and v.classicPrice and v.classicPrice ~= v.price then
    GameTooltip:AddLine("Classic data: " .. DB.FormatMoney(v.classicPrice), 0.9, 0.9, 0.9)
  end
  if v.limited then
    local restock = fmtDuration(v.restock)
    GameTooltip:AddLine("Limited stock" .. (v.maxCount and (": " .. v.maxCount) or "") .. (restock and (", restocks every " .. restock) or ""), 1, 1, 0)
  end
  if v.requirement then GameTooltip:AddLine("Requires: " .. v.requirement, 1, 0.5, 0.25, true) end
  if v.otherFaction then GameTooltip:AddLine("Friendly to the other faction only", 1, 0.33, 0.33) end
  if v.seenAt and v.seenAt > 0 and date then
    if v.fromPeer then GameTooltip:AddLine((v.paidBy or "Another player") .. " saw it for sale here on " .. date("%Y-%m-%d", v.seenAt), 0.25, 0.88, 0.82)
    else GameTooltip:AddLine("You saw it for sale here on " .. date("%Y-%m-%d", v.seenAt), 0.2, 0.8, 1) end
  end
  if v.recordedOnly then GameTooltip:AddLine("Not in the bundled data: seen when you visited", 0.6, 0.6, 0.6) end
  if ent.recordedSpawns then GameTooltip:AddLine("Location from where you met it", 0.6, 0.6, 0.6) end
  GameTooltip:AddLine("Click to show on the map", 0.5, 0.8, 1)
  GameTooltip:AddLine("Right-click to open in NPCs", 0.5, 0.8, 1)
end

local function questTooltip(questId)
  local q = DB.GetQuest(questId)
  if not q then return end
  GameTooltip:SetText(q.name, 1, 0.82, 0)
  GameTooltip:AddLine(string.format("Level %d%s  ·  %s%s", q.level, q.reqLevel > 0 and (" (req " .. q.reqLevel .. ")") or "",
    q.sideName, q.zoneName and ("  ·  " .. q.zoneName) or ""), 0.8, 0.8, 0.8)
  if q.isNewInForever then GameTooltip:AddLine("New in WoW: Forever", 0.2, 1, 0.6) end
  local tags = DB.QuestTags(q)
  if tags ~= "" then GameTooltip:AddLine(((tags:gsub("^ ", "")):gsub("|r |c", "|r  ·  |c")) .. " quest", 1, 1, 1) end
  if q.kindFromZone then GameTooltip:AddLine("* deduced from its zone: the quest data gives no type", 0.6, 0.6, 0.6, true) end
  local status = questStatus(questId)
  if status then GameTooltip:AddLine(STATUS_TEXT[status], status == "done" and 0.2 or 1, status == "done" and 1 or 0.82, status == "done" and 0.6 or 0) end
  if q.text then GameTooltip:AddLine(q.text, 1, 1, 1, true) end
  GameTooltip:AddLine("Click to open the quest", 0.5, 0.8, 1)
end

---------------------------------------------------------------- frame construction
local function makeZoneDropdown(parent)
  if DropdownButtonMixin and CreateFrame then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      dd:SetWidth(170)
      dd:SetupMenu(function(_, root)
        if root.SetScrollMode then root:SetScrollMode(320) end
        root:CreateRadio(allLabel(), function() return state.filter.zone == nil end, function() setZoneFilter(nil) end)
        local counts, names = {}, {}
        for _, e in ipairs(state.all) do
          for z in pairs(e.zones) do
            if not counts[z] then names[#names + 1] = z end
            counts[z] = (counts[z] or 0) + 1
          end
        end
        table.sort(names)
        for _, z in ipairs(names) do
          root:CreateRadio(string.format("%s (%d)", z, counts[z]), function() return state.filter.zone == z end, function() setZoneFilter(z) end)
        end
      end)
      return dd
    end
  end
  -- Fallback: a button that cycles through zones.
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(170, 22)
  b:SetText(allLabel())
  b:SetScript("OnClick", function()
    local names, seen = {}, {}
    for _, e in ipairs(state.all) do for z in pairs(e.zones) do if not seen[z] then seen[z] = true names[#names + 1] = z end end end
    table.sort(names)
    local idx = 0
    for i, z in ipairs(names) do if z == state.filter.zone then idx = i end end
    setZoneFilter(names[idx + 1]) -- nil after the last one = all zones
  end)
  return b
end

-- A dropdown over fixed choices { {value, label}, ... }; `get()` returns the current value and
-- `set(value)` applies one. :Refresh() updates its label. Falls back to a cycling button.
local function makeChoiceDropdown(parent, choices, get, set)
  if DropdownButtonMixin then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      dd:SetupMenu(function(_, root)
        for _, c in ipairs(choices) do
          root:CreateRadio(c[2], function() return get() == c[1] end, function() set(c[1]) end)
        end
      end)
      dd.Refresh = function(self)
        if self.SetDefaultText then self:SetDefaultText(labelOf(choices, get())) end
        if self.Update then self:Update() end
      end
      return dd
    end
  end
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetHeight(22)
  b.Refresh = function(self) self:SetText(labelOf(choices, get())) end
  b:SetScript("OnClick", function()
    local idx = 1
    for i, c in ipairs(choices) do if c[1] == get() then idx = i end end
    set(choices[idx % #choices + 1][1])
  end)
  return b
end

-- My Loot filters under the search box: type and time dropdowns, then the count and the sort.
local function applyLootFilters()
  savePrefs()
  state.results = mobSearch(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  refreshResults()
end

local function buildLootFilters()
  local lf = CreateFrame("Frame", nil, frame)
  lf:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -74)
  lf:SetSize(SIDEBAR_W, LOOT_FILTER_H)
  lf.kind = makeChoiceDropdown(lf, LOOT_TYPES, function() return state.loot.kind end,
    function(v) state.loot.kind = v applyLootFilters() end)
  lf.kind:SetPoint("TOPLEFT", lf, "TOPLEFT", 0, 0)
  lf.within = makeChoiceDropdown(lf, LOOT_WITHIN, function() return state.loot.within end,
    function(v) state.loot.within = v applyLootFilters() end)
  lf.within:SetPoint("TOPRIGHT", lf, "TOPRIGHT", 0, 0)
  lf.count = lf:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  lf.count:SetPoint("BOTTOMLEFT", lf, "BOTTOMLEFT", 4, 6)
  lf.sort = CreateFrame("Button", nil, lf)
  lf.sort:SetSize(130, 16)
  lf.sort:SetPoint("BOTTOMRIGHT", lf, "BOTTOMRIGHT", 0, 4)
  lf.sort:SetNormalFontObject("GameFontNormalSmall")
  lf.sort:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  if lf.sort.GetFontString and lf.sort:GetFontString() then lf.sort:GetFontString():SetJustifyH("RIGHT") end
  lf.sort:SetScript("OnClick", function()
    local idx = 1
    for i, c in ipairs(LOOT_SORTS) do if c[1] == state.loot.sort then idx = i end end
    state.loot.sort = LOOT_SORTS[idx % #LOOT_SORTS + 1][1]
    applyLootFilters()
  end)
  lf.sort:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Click to change the order", 1, 1, 1)
    GameTooltip:AddLine("Recent: last looted, caught or visited first. Most looted: by corpses, opens and catches. Name: A to Z.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  lf.sort:SetScript("OnLeave", function() GameTooltip:Hide() end)
  -- the two dropdowns share the sidebar's width
  function frame.layoutLootFilters(w)
    lf:SetWidth(w)
    local half = math.floor((w - 6) / 2)
    lf.kind:SetWidth(half)
    lf.within:SetWidth(half)
  end
  lf:Hide()
  frame.lootFilters = lf
end

-- New loot since the lists were built: My Loot rebuilds its results and the selected source
-- (header counts, tabs, rows); the Items view rebuilds the open tab (your own rates may have
-- changed), keeping the scroll position.
local function refreshRecorded()
  if state.view == "mobs" then
    state.results = mobSearch(state.query)
    if state.mob then selectMob(state.mob.kind, state.mob.id, true) else refreshResults() end
  elseif state.view == "npcs" and state.npc then
    Npc.select(state.npc.id, true)
  elseif state.view == "items" and state.item then
    buildSources()
    rebuildSourceView(false)
  end
end

---------------------------------------------------------------- NPCs view
Npc.FILTERS = { { "all", "All NPCs" }, { "vendor", "Vendors" }, { "trainer", "Trainers" }, { "quest", "Quest givers" }, { "elite", "Rares & elites" } }
Npc.PRED = { vendor = DB.IsVendor, trainer = DB.IsTrainer, quest = DB.IsQuestGiver, elite = DB.IsEliteOrRare }
Npc.ICON_TRAINER = "Interface\\Icons\\INV_Misc_Book_09"
Npc.ICON_VENDOR = "Interface\\Icons\\INV_Misc_Coin_01"

local function isListQuery(q) return q == "" or q:find("^%s*trains:") ~= nil end

-- Results for the sidebar: a name search keeps its ranking; a list (a filter with no name, or the
-- trainers of a spell) reads your faction first, then nearest first.
function Npc.search(text)
  local q = text or ""
  local list = isListQuery(q)
  local results = Search.FindNpcs(q, not list and 100 or nil, Npc.PRED[state.npcFilter])
  local from = playerPosition()
  for _, r in ipairs(results) do
    local n = DB.GetNpc(r.id)
    r.npc, r.other = n, n ~= nil and DB.IsOtherFaction(n)
    if from and n then r.dist, r.distMap = DB.DistanceTo(n, from) end
  end
  if list then
    table.sort(results, function(a, b)
      if (a.other or false) ~= (b.other or false) then return b.other or false end
      if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
      if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
      return a.name < b.name
    end)
  end
  return results
end

function Npc.resultRow(row, r)
  row.npcId, row.npcDist, row.npcDistMap = r.id, r.dist, r.distMap
  local n = r.npc or DB.GetNpc(r.id)
  local rank = n and n.rankName ~= "" and (" |cffff8800" .. n.rankName .. "|r") or ""
  local sub = n and n.subName and n.subName ~= "" and (" |cff888888<" .. n.subName .. ">|r") or ""
  local other = r.other and " |cffff5555(other faction)|r" or ""
  row.left:SetText((n and n.name or r.name) .. rank .. sub .. other)
  row.right:SetText(r.dist and ((r.distMap == state.here and "" or "|cff999999") .. DB.FormatDistance(r.dist) .. (r.distMap == state.here and "" or "|r")) or "")
  if state.npc and state.npc.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

-- Everything shown for one NPC, built once per selection.
function Npc.load(id)
  state.npcData = { drops = DB.GetNpcLoot(id, "drops"), skin = DB.GetNpcLoot(id, "skin"), pick = DB.GetNpcLoot(id, "pick"),
                    pools = DB.GetNpcPools(id),
                    wares = DB.GetNpcWares(id), trainer = DB.GetTrainer(id), quests = DB.QuestsForNpc(id) }
end

function Npc.hasKind(kind)
  local d = state.npcData
  if not d then return false end
  if kind == "drops" and #d.pools > 0 then return true end
  if kind == "drops" or kind == "skin" or kind == "pick" then return #d[kind] > 0 end
  if kind == "vend" then return #d.wares > 0 end
  if kind == "trains" then return d.trainer ~= nil end
  if kind == "quests" then return #d.quests.starts + #d.quests.ends > 0 end
  return false
end

-- Show an NPC (NPCs view). Records the previous selection for the back button unless restoring.
function Npc.select(id, restoring)
  if not restoring and (not state.npc or state.npc.id ~= id) then pushHistory() end
  local n = id and sourceEntity("npc", id)
  state.npc = n and { id = id, name = n.name } or nil
  updateBackButton()
  if not state.npc then
    state.npcData = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  Npc.load(id)
  local d = state.npcData
  frame.header:Show()
  frame.header.icon:SetTexture(d.trainer and Npc.ICON_TRAINER or (#d.wares > 0 and Npc.ICON_VENDOR) or ICON_MOB)
  frame.header.name:SetText(n.name .. ((n.subName and n.subName ~= "") and ("  |cff888888<" .. n.subName .. ">|r") or ""))
  local parts = {}
  if n.minLevel and n.minLevel > 0 then
    parts[#parts + 1] = "Lvl " .. (n.minLevel == n.maxLevel and n.minLevel or (n.minLevel .. "-" .. n.maxLevel))
  end
  if n.rankName and n.rankName ~= "" then parts[#parts + 1] = "|cffff8800" .. n.rankName .. "|r" end
  parts[#parts + 1] = DB.DescribeLocation(n)
  local from = playerPosition()
  local dist = from and DB.DistanceTo(n, from)
  if dist then parts[#parts + 1] = DB.FormatDistance(dist) end
  if n.friendlyAlliance and n.friendlyHorde then parts[#parts + 1] = "friendly to both"
  elseif n.friendlyAlliance then parts[#parts + 1] = "|cff3399ffAlliance|r"
  elseif n.friendlyHorde then parts[#parts + 1] = "|cffff3333Horde|r" end
  if d.trainer then parts[#parts + 1] = "|cffffd100" .. d.trainer.label .. "|r" end
  if n.eventName then parts[#parts + 1] = "|cff" .. EVENT_HEX .. n.eventName .. "|r" end
  -- your record of it (My Loot): corpses looted and when
  local R, mine = recorder(), Npc.hasLoot(id)
  if mine then
    local looted, ago = R.GetLooted("drops", id), fmtAgo(R.LastUpdated("npc", id))
    parts[#parts + 1] = "|cff33ccff" .. (looted > 0 and ("you looted " .. looted) or "in My Loot") .. (ago ~= "" and (", " .. ago) or "") .. "|r"
  end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map" .. (mine and "  ·  right-click: My Loot" or "") .. "|r")
  selectKind(layoutTabs(Npc.hasKind, state.kind))
  refreshResults()
end

-- A spell a trainer teaches, as a list row.
function Npc.spellRow(s, order)
  local made = s.recipe and s.recipe.createdItem and DB.GetItem(s.recipe.createdItem)
  local name = (made and qcolor(s.name, made.quality) or s.name) .. ((s.rank and s.rank ~= "") and (" |cff888888(" .. s.rank .. ")|r") or "")
  local lvl = s.level or 0
  return { id = s.id, isTrainSpell = true, spell = s, order = order, zones = {}, located = true, rankName = "",
           name = name, lname = string.lower(s.name), level = lvl, levelText = lvl > 0 and reqText(lvl) or "",
           zone = s.skill and ((s.skillName or "Skill") .. " " .. (s.skillValue or 0)) or "", zoneSort = s.skillValue or 0,
           chance = s.cost or 0, rightText = (s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "|cff888888free|r" }
end

-- Rows of the selected NPC's tab (buildSources).
function Npc.rows(kind)
  local d = state.npcData
  if not d then return end
  if kind == "drops" or kind == "skin" or kind == "pick" then
    for i, x in ipairs(d[kind]) do
      local e = enrichItemRef(x)
      e.npcItem, e.fromRecord, e.seen, e.looted, e.classicChance, e.recordedOnly = true, x.fromRecord, x.seen, x.looted, x.classicChance, x.recordedOnly
      e.fromCommunity, e.cSeen, e.cLooted, e.cPlayers = x.fromCommunity, x.cSeen, x.cLooted, x.cPlayers
      e.level, e.levelText = 0, ""
      state.all[i] = e
    end
    -- the world-drop pools it rolls on: one row each (click lists the pool's items)
    if kind == "drops" then
      for _, l in ipairs(d.pools) do
        local p = l.pool
        state.all[#state.all + 1] = { id = p.id, isPoolRow = true, poolLink = l, zones = {}, located = true, rankName = "",
          name = "|cffa0a0ffAlso rolls on:|r " .. p.label, lname = string.lower(p.label), level = 0, levelText = "",
          zone = #p.items .. " items", zoneSort = string.format("%05d", #p.items), order = 1e6,
          chance = -1, rightText = "|cffa0a0ff" .. fmtChance(l.gate) .. (l.rolls > 1 and (" x" .. l.rolls) or "") .. "|r" } -- listed after the items
      end
    end
  elseif kind == "vend" then
    for i, w in ipairs(d.wares) do
      local v = w.vendor
      local e = enrichItemRef({ id = w.id, chance = v.price or 0 })
      e.npcItem, e.vendor = true, v
      if v.limited then
        local restock = fmtDuration(v.restock)
        e.level = v.maxCount or 1
        e.levelText = "|cffffff00" .. (v.maxCount and tostring(v.maxCount) or "ltd") .. "|r" .. (restock and ("|cff888888/" .. restock .. "|r") or "")
      else
        e.level, e.levelText = 0, ""
      end
      e.zone, e.zoneSort = v.requirement and ("|cffffd100" .. v.requirement .. "|r") or "", v.requirement or ""
      local price = (v.estimated and "~" or "") .. DB.FormatVendorPrice(v)
      e.rightText = v.fromPeer and ("|cff40e0d0" .. price .. "|r") or v.fromSeen and ("|cff33ccff" .. price .. "|r") or price
      state.all[i] = e
    end
  elseif kind == "trains" then
    for i, s in ipairs(d.trainer and d.trainer.spells or {}) do state.all[i] = Npc.spellRow(s, i) end
  elseif kind == "quests" then
    local n = 0
    for _, q in ipairs(d.quests.starts) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "starts") end
    for _, q in ipairs(d.quests.ends) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "ends") end
  end
end

function Npc.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then return "Nothing known of this kind." end
  if k == "trains" then
    return string.format("%d spells%s (Classic trainer data). Click a recipe to look up what it makes.", n, filtered)
  end
  if k == "quests" then return string.format("%d quests%s. Click a quest to open it.", n, filtered) end
  if k == "vend" then return string.format("%d items%s. Click an item to look it up.", n, filtered) end
  local pools = k == "drops" and state.npcData and #state.npcData.pools or 0
  if pools > 0 then
    return string.format("%d items%s, and %d world-drop %s (click one to list its items).%s", n - pools, filtered, pools,
      pools == 1 and "pool" or "pools", legend(state.all, "loot"))
  end
  return string.format("%d items%s. Click an item to look it up.%s", n, filtered, legend(state.all, "loot"))
end

function Npc.rowTooltip(e)
  if e.isPoolRow then
    local l, p = e.poolLink, e.poolLink.pool
    GameTooltip:SetText(p.label, 0.63, 0.63, 1, 1, true)
    GameTooltip:AddLine(string.format("A world-drop table %d mobs share: %d items.", #p.mobs, #p.items), 1, 1, 1, true)
    GameTooltip:AddLine(string.format("This mob rolls on it %s%s.", l.rolls > 1 and (l.rolls .. " times, each ") or "", fmtChance(l.gate) .. " of kills"), 0.8, 0.8, 0.8, true)
    local top = p.items[1]
    if top then
      local it = DB.GetItem(top.id)
      GameTooltip:AddLine(string.format("Most likely: %s, %s per kill", it and it.name or ("item " .. top.id),
        fmtChance(DB.PoolMobChance(l.gate, l.rolls, top.chance))), 0.8, 0.8, 0.8, true)
    end
    -- kills of all its mobs, and how many of its items came (Classic data's count for comparison)
    local st = DB.GetPoolStats(p.id)
    if st and st.own.corpses > 0 then GameTooltip:AddLine("Its items from your kills of its mobs: " .. DB.DescribePoolCounts(st.own), 0.2, 0.8, 1, true) end
    if st and st.all.corpses > st.own.corpses then
      GameTooltip:AddLine("With " .. st.players .. " players: " .. DB.DescribePoolCounts(st.all), 0.25, 0.88, 0.82, true)
    end
    GameTooltip:AddLine("Click to list its items", 0.5, 0.8, 1)
    return
  end
  if e.isTrainSpell then
    local s = e.spell
    if s.recipe then
      recipeTooltip({ recipe = s.recipe, isMade = false })
    elseif not (GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, s.id)) then
      GameTooltip:SetText(s.name .. ((s.rank and s.rank ~= "") and (" (" .. s.rank .. ")") or ""), 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Training cost", (s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "free", 1, 1, 1, 1, 1, 1)
    if (s.level or 0) > 0 then GameTooltip:AddLine("Requires level " .. s.level, 1, 1, 1) end
    if s.skill then GameTooltip:AddLine("Requires " .. (s.skillName or "skill") .. " " .. (s.skillValue or 0), 1, 1, 1) end
    return
  end
  if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  local v = e.vendor
  if v then
    GameTooltip:AddDoubleLine((v.estimated and "Base price (estimated)" or "Price") .. ((v.stack or 1) > 1 and (" (stack of " .. v.stack .. ")") or ""),
      DB.FormatVendorPrice(v), 1, 1, 1, 1, 1, 1)
    local paid = DB.DescribePaid(v)
    if paid then GameTooltip:AddLine(paid, 0.2, 0.8, 1, true) end
    if v.limited then GameTooltip:AddLine("Limited stock" .. (v.maxCount and (": " .. v.maxCount) or ""), 1, 1, 0) end
    if v.requirement then GameTooltip:AddLine("Requires: " .. v.requirement, 1, 0.5, 0.25, true) end
  else
    if e.looted then
      GameTooltip:AddLine(string.format("Your loot: %d of %d %s (%s)", e.seen or 0, e.looted, state.kind == "skin" and "skins" or "corpses",
        fmtChance((e.seen or 0) / e.looted * 100)), 0.2, 0.8, 1)
    end
    communityLine(e, state.kind == "skin" and "skins" or "corpses")
    if e.classicChance then classicDataLine(e.classicChance, e.quest) end
  end
  GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
end

-- Trains tab: a recipe opens the item it makes.
function Npc.clickSpell(e)
  local made = e.spell.recipe and e.spell.recipe.createdItem
  if not made or not DB.GetItem(made) then return end
  if IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(itemLink(DB.GetItem(made))) return end
  openItemFromOther(made)
end

-- The NPC a list row stands for, if any (right-click opens it).
function Npc.ofRow(e)
  if e.isVendor then return e.id end
  if (e.isObjective or e.isGiver) and e.objKind == "npc" then return e.id end
  if e.entity and not e.isObject and not e.isRecipe and not e.isQuest and not e.isFish then return e.id end
  return nil
end

-- From any view: open an NPC in the NPCs view (one back step returns).
function Npc.open(id)
  pushHistory()
  setView("npcs")
  state.query = tostring(id)
  setSearchText(state.query)
  state.results = Npc.search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  Npc.select(id, true)
  updateBackButton()
end

-- Have you recorded anything from this NPC (loot, skinning, pickpocket, its wares)? Then it is in My Loot.
function Npc.hasLoot(id)
  local R = recorder()
  if not R then return false end
  -- (not LastUpdated: sources recorded before 0.13 have no time)
  return R.HasSourceData("drops", id) or R.HasSourceData("skin", id) or R.HasSourceData("pick", id) or R.GetVendor(id) ~= nil
end

-- From the NPCs view: the same NPC in My Loot (its name as the search; one back step returns).
function Npc.openLoot(id)
  pushHistory()
  setView("mobs")
  local ent = sourceEntity("npc", id)
  state.query = ent and ent.name or ""
  setSearchText(state.query)
  state.results = mobSearch(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  selectMob("npc", id, true)
  updateBackButton()
end

-- The header (selected item, mob, quest or NPC). Click: the map (or link an item); right-click
-- crosses between My Loot and NPCs for the same NPC. File-level, not in build() (upvalue limit).
-- The filter row's checkbox: what it hides depends on the list (SoD recipes, other-faction
-- vendors, completed quests in a zone, else friendly mobs). File-level, not in build().
local function filterCheckClick(self)
  local on = self:GetChecked() and true or false
  if isRecipeMode() then state.filter.hideSoD = on
  elseif isVendorMode() then state.filter.hideOtherFaction = on
  elseif mode() == "zquests" then state.filter.hideDone = on
  else state.filter.hideFriendly = on end
  savePrefs()
  rebuildSourceView(true)
end

local function headerClick(_, button)
  if button == "RightButton" then
    if state.view == "mobs" and state.mob and state.mob.kind == "npc" then Npc.open(state.mob.id)
    elseif state.view == "npcs" and state.npc and Npc.hasLoot(state.npc.id) then Npc.openLoot(state.npc.id) end
    return
  end
  if state.view == "quests" and state.quest and ns.Map then
    -- pin where the quest starts (first NPC, else first object)
    local q = state.quest
    local ok, err
    if q.starts.npcs[1] then ok, err = ns.Map.ShowNpc(q.starts.npcs[1])
    elseif q.starts.objects[1] then ok, err = ns.Map.ShowObject(q.starts.objects[1]) end
    if ok == false and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.view == "mobs" and state.mob and state.mob.kind == "fish" then
    openZoneMap(state.mob.id)
  elseif state.view == "zones" and state.zone then
    openZoneMap(state.zone.uiMap) -- an instance opens the map of the zone outside it
  elseif state.view == "npcs" and state.npc and ns.Map then
    local ok, err = ns.Map.ShowNpc(state.npc.id)
    if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.view == "mobs" and state.mob and ns.Map then
    local ok, err
    if state.mob.kind == "obj" then ok, err = ns.Map.ShowObject(state.mob.id) else ok, err = ns.Map.ShowNpc(state.mob.id) end
    if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.item and IsModifiedClick("CHATLINK") then
    ChatEdit_InsertLink(itemLink(state.item))
  end
end

-- Created By: list the trainers who teach a recipe, nearest first ("trains:<spell>").
function Npc.openTrainersOf(spellId)
  pushHistory()
  setView("npcs")
  local q = "trains:" .. spellId
  setSearchText(q)
  runSearch(q)
  updateBackButton()
end

-- Sidebar filter (All NPCs, Vendors, Trainers, Quest givers, Rares & elites) and the count.
function Npc.buildFilters()
  local nf = CreateFrame("Frame", nil, frame)
  nf:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -74)
  nf:SetSize(SIDEBAR_W, LOOT_FILTER_H)
  nf.kind = makeChoiceDropdown(nf, Npc.FILTERS, function() return state.npcFilter end, function(v)
    state.npcFilter = v
    savePrefs()
    state.results = Npc.search(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    refreshResults()
  end)
  nf.kind:SetPoint("TOPLEFT", nf, "TOPLEFT", 0, 0)
  nf.count = nf:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  nf.count:SetPoint("BOTTOMLEFT", nf, "BOTTOMLEFT", 4, 6)
  function frame.layoutNpcFilters(w)
    nf:SetWidth(w)
    nf.kind:SetWidth(w)
  end
  nf:Hide()
  frame.npcFilters = nf
end

-- Quests sidebar: scope (My quest log / All quests) and status side by side, the log's zones
-- below (both only for the log), then the count.
QuestLog.FILTER_H = 74
function QuestLog.buildFilters()
  local qf = CreateFrame("Frame", nil, frame)
  qf:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -74)
  qf:SetSize(SIDEBAR_W, QuestLog.FILTER_H)
  local f = state.questFilter
  local function apply()
    savePrefs()
    layoutSidebar()
    state.results = questSearch(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    refreshResults()
  end
  qf.scope = makeChoiceDropdown(qf, QuestLog.SCOPES, function() return f.scope end, function(v) f.scope = v apply() end)
  qf.scope:SetPoint("TOPLEFT", qf, "TOPLEFT", 0, 0)
  qf.status = makeChoiceDropdown(qf, QuestLog.STATUS, function() return f.status end, function(v) f.status = v apply() end)
  qf.status:SetPoint("TOPRIGHT", qf, "TOPRIGHT", 0, 0)
  qf.zone = makeChoiceDropdown(qf, QuestLog.zones, function() return f.zone end, function(v) f.zone = v apply() end)
  qf.zone:SetPoint("TOPLEFT", qf.scope, "BOTTOMLEFT", 0, -4)
  qf.count = qf:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  qf.count:SetPoint("BOTTOMLEFT", qf, "BOTTOMLEFT", 4, 6)
  function frame.layoutQuestFilters(w)
    qf:SetWidth(w)
    local half = math.floor((w - 6) / 2)
    qf.scope:SetWidth(half)
    qf.status:SetWidth(half)
    qf.zone:SetWidth(w)
  end
  qf:Hide()
  frame.questFilters = qf
end

-- The filter strip's height: the log's zone row only shows for the log
function QuestLog.filterHeight() return state.questFilter.scope == "log" and QuestLog.FILTER_H or LOOT_FILTER_H end

function QuestLog.refreshFilters()
  local qf = frame.questFilters
  if not qf then return end
  local log = state.questFilter.scope == "log"
  qf.scope:Refresh()
  qf.status:SetShown(log)
  qf.zone:SetShown(log)
  if log then qf.status:Refresh() qf.zone:Refresh() end
  local n = log and QuestLog.shown or 0
  if not log then for _, r in ipairs(state.results) do if not r.header then n = n + 1 end end end
  local filtered = log and QuestLog.shown < QuestLog.total
  qf.count:SetText(log and (QuestLog.total == 0 and "" or filtered and (n .. " of " .. QuestLog.total .. " quests in your log")
    or (QuestLog.total .. (QuestLog.total == 1 and " quest" or " quests") .. " in your log"))
    or (n == 0 and "" or (n .. (n == 1 and " quest" or " quests"))))
end

function Npc.refreshFilters()
  local nf = frame.npcFilters
  if not nf then return end
  nf.kind:Refresh()
  local n = #state.results
  local nearest = isListQuery(state.query) and state.here ~= nil
  nf.count:SetText(n == 0 and "" or (n .. (n == 1 and " NPC" or " NPCs") .. (nearest and ", nearest first" or "")))
end

---------------------------------------------------------------- Zones view
-- Pick a zone (or a dungeon or raid) in the sidebar, lowest level first with the zone you are in
-- on top; its tabs list its quests, mobs, NPCs with a role, herbs/veins/chests and fish.
Zone.FILTERS = { { "all", "All zones" }, { "zone", "Zones" }, { "instance", "Dungeons & raids" }, { "city", "Cities & battlegrounds" } }
Zone.KIND_SHORT = { city = "City", battleground = "PvP", instance = "Instance" }
Zone.ICON = "Interface\\Icons\\INV_Misc_Map_01"
Zone.ICON_INSTANCE = "Interface\\Icons\\INV_Misc_Key_04"
Zone.FLIGHT = { "Flight Master", "Gryphon Master", "Wind Rider Master", "Hippogryph Master", "Bat Handler" }

-- "30-40" (cities and battlegrounds have no level range: "")
function Zone.levelText(z)
  if not z or z.kind == "city" or z.kind == "battleground" or not z.minLevel then return "" end
  return z.minLevel == z.maxLevel and tostring(z.minLevel) or (z.minLevel .. "-" .. z.maxLevel)
end

-- Zones matching every word of the text and the sidebar filter; the one you are in first.
function Zone.search(text)
  local here = DB.CurrentZoneKey()
  local f = state.zoneFilter
  local q = string.lower((text or ""):match("^%s*(.-)%s*$"))
  local words = {}
  for w in q:gmatch("%S+") do words[#words + 1] = w end
  local out, mine = {}, nil
  for _, z in ipairs(DB.GetZones()) do
    local ok = f == "all" or z.kind == f or (f == "city" and z.kind == "battleground")
    if ok then for _, w in ipairs(words) do if not z.lname:find(w, 1, true) then ok = false break end end end
    if ok then
      local r = { key = z.key, zone = z, name = z.name, here = z.key == here, score = (q ~= "" and z.lname == q) and 3 or 1 }
      if r.here then mine = r else out[#out + 1] = r end
    end
  end
  if mine then table.insert(out, 1, mine) end
  return out
end

function Zone.resultRow(row, r)
  local z = r.zone
  row.zoneKey = r.key
  local lv = Zone.levelText(z)
  row.left:SetText((r.here and "|cff33ff99> |r" or "") .. z.name .. (lv ~= "" and (" |cff888888[" .. lv .. "]|r") or ""))
  row.right:SetText("|cff888888" .. (Zone.KIND_SHORT[z.kind] or (z.quests .. " quests")) .. "|r")
  if state.zone and state.zone.key == r.key then row:LockHighlight() else row:UnlockHighlight() end
end

function Zone.tooltip(key)
  local z = DB.GetZone(key)
  if not z then return end
  GameTooltip:SetText(z.name, 1, 0.82, 0)
  local lv = Zone.levelText(z)
  GameTooltip:AddLine(DB.ZONE_KIND[z.kind] .. (lv ~= "" and ("  ·  level " .. lv) or ""), 0.8, 0.8, 0.8)
  if z.kind == "instance" and z.uiMap then GameTooltip:AddLine("Entrance in " .. DB.GetMapName(z.uiMap), 0.8, 0.8, 0.8) end
  GameTooltip:AddLine(string.format("%d quests  ·  %d mobs  ·  %d NPCs with a role", z.quests, z.mobs, z.npcs - z.mobs), 1, 1, 1)
  if key == DB.CurrentZoneKey() then GameTooltip:AddLine("You are here", 0.2, 1, 0.6) end
end

-- What an NPC does, for the NPCs tab's Role column
function Zone.role(n)
  local tr = DB.GetTrainer(n.id)
  if tr then return tr.label end
  local sub = n.subName or ""
  for _, f in ipairs(Zone.FLIGHT) do if sub:find(f, 1, true) then return "|cff66ccffFlight master|r" end end
  if sub ~= "" then return sub end
  if DB.IsVendor(n.id) then return "Vendor" end
  if DB.IsQuestGiver(n.id) then return "Quest giver" end
  return ""
end

-- The selected zone's lists: quests, mobs (no role), NPCs with a role, objects with loot
function Zone.load(z)
  local d = { quests = DB.ZoneQuests(z.key), mobs = {}, npcs = {}, nodes = {} }
  for _, id in ipairs(DB.ZoneNpcs(z.key)) do
    local n = DB.GetNpc(id)
    if n and n.hasNpcFunction then d.npcs[#d.npcs + 1] = id else d.mobs[#d.mobs + 1] = id end
  end
  for _, id in ipairs(DB.ZoneObjects(z.key)) do if DB.ObjectHasLoot(id) then d.nodes[#d.nodes + 1] = id end end
  state.zoneData = d
end

function Zone.hasKind(kind)
  local d = state.zoneData
  if not d then return false end
  if kind == "zquests" then return #d.quests > 0 end
  if kind == "zmobs" then return #d.mobs > 0 end
  if kind == "znpcs" then return #d.npcs > 0 end
  if kind == "zgather" then return #d.nodes > 0 end
  if kind == "zfish" then return #DB.ZoneFishing(state.zone.key) > 0 end
  return false
end

-- Show a zone (Zones view). Records the previous selection for the back button unless restoring.
function Zone.select(key, restoring)
  if not restoring and (not state.zone or state.zone.key ~= key) then pushHistory() end
  local z = DB.GetZone(key)
  state.zone = z
  updateBackButton()
  if not z then
    state.zoneData = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  Zone.load(z)
  local d = state.zoneData
  frame.header:Show()
  frame.header.icon:SetTexture(z.kind == "instance" and Zone.ICON_INSTANCE or Zone.ICON)
  frame.header.name:SetText(z.name)
  local parts = {}
  local lv = Zone.levelText(z)
  if lv ~= "" then parts[#parts + 1] = "Level " .. lv end
  parts[#parts + 1] = DB.ZONE_KIND[z.kind] .. ((z.kind == "instance" and z.uiMap) and (" in " .. DB.GetMapName(z.uiMap)) or "")
  parts[#parts + 1] = string.format("%d quests  ·  %d mobs  ·  %d NPCs", #d.quests, #d.mobs, #d.npcs)
  if key == DB.CurrentZoneKey() then parts[#parts + 1] = "|cff33ff99you are here|r" end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. (z.uiMap and "  |cff888888click: map|r" or ""))
  selectKind(layoutTabs(Zone.hasKind, state.kind))
  refreshResults()
end

-- True for a quest only the other faction can take (side 1 Alliance, 2 Horde, 0 both).
function Zone.otherSide(q)
  if not q or (q.side or 0) == 0 then return false end
  local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
  local mine = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
  return mine ~= nil and q.side ~= mine
end

-- The Quests tab's second checkbox, after the first one's label. Built here, not in build()
-- (upvalue limit).
function Zone.buildSideCheck(first)
  local cb = CreateFrame("CheckButton", nil, first:GetParent(), "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  cb:SetPoint("LEFT", first.label, "RIGHT", 10, 0)
  cb.label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  cb.label:SetText("Hide other faction")
  cb:SetScript("OnClick", function(self)
    state.filter.hideOtherFaction = self:GetChecked() and true or false
    savePrefs()
    rebuildSourceView(true)
  end)
  cb:Hide()
  return cb
end

-- Rows of the selected zone's tab (buildSources)
function Zone.rows(kind)
  local d, z = state.zoneData, state.zone
  if not d then return end
  local from = playerPosition()
  local function add(e) e.zones = {} state.all[#state.all + 1] = e end
  if kind == "zquests" then
    for i, qid in ipairs(d.quests) do
      -- the Starts at column: its first NPC, object or item
      local q, giver = DB.GetQuest(qid), ""
      if q then
        local n = q.starts.npcs[1] and DB.GetNpc(q.starts.npcs[1])
        local o = not n and q.starts.objects[1] and DB.GetObject(q.starts.objects[1])
        local it = not n and not o and q.starts.items and q.starts.items[1] and DB.GetItem(q.starts.items[1])
        giver = (n and n.name) or (o and o.name) or (it and it.name) or ""
      end
      add(enrichQuestRef(qid, giver, i))
    end
  elseif kind == "zmobs" or kind == "znpcs" then
    for _, id in ipairs(kind == "zmobs" and d.mobs or d.npcs) do
      local e = enrich({ id = id, chance = 0 }, false, from)
      local n = e.entity
      if kind == "zmobs" then
        e.zone = (n and n.rankName ~= "") and ("|cffff8800" .. n.rankName .. "|r") or ""
        e.zoneSort = tostring(n and n.rank or 0)
      else
        e.zone = n and Zone.role(n) or ""
        e.zoneSort = (e.zone:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
      end
      e.chance, e.rightText = 0, ""
      add(e)
    end
  elseif kind == "zgather" then
    for _, id in ipairs(d.nodes) do
      local e = enrich({ id = id, chance = 0 }, true, from)
      local pts = z.kind ~= "instance" and e.entity and e.entity.spawns and e.entity.spawns[z.uiMap]
      local n = pts and #pts or 0
      e.zone, e.zoneSort = n > 0 and tostring(n) or "", string.format("%05d", n)
      e.chance, e.rightText = 0, ""
      add(e)
    end
  elseif kind == "zfish" then
    for _, f in ipairs(DB.ZoneFishing(z.key)) do
      local e = enrichItemRef({ id = f.id, chance = f.chance, quest = f.quest })
      e.zone, e.zoneSort, e.level, e.levelText = f.areaName or "", f.areaName or "", 0, ""
      add(e)
    end
  end
end

function Zone.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then return "Nothing known of this kind here." end
  if k == "zquests" then
    local done = 0
    for _, e in ipairs(state.all) do if e.status == "done" then done = done + 1 end end
    return string.format("%d quests%s%s. Click one to open it in the Quests view.", n, filtered,
      done > 0 and (", " .. done .. " completed") or "")
  end
  if k == "zmobs" then return string.format("%d mobs%s. Click one to show it on the map; right-click opens it in NPCs.", n, filtered) end
  if k == "znpcs" then
    return string.format("%d NPCs%s: vendors, trainers, flight masters, quest givers. Click one to show it on the map; right-click opens it in NPCs.", n, filtered)
  end
  if k == "zgather" then return string.format("%d herbs, veins and chests%s. Click one to show where it spawns.", n, filtered) end
  return string.format("%d catches%s (each where its chance is best). Click one to look it up.", n, filtered)
end

-- Sidebar filter (All zones, Zones, Dungeons & raids, Cities & battlegrounds) and the count
function Zone.buildFilters()
  local zf = CreateFrame("Frame", nil, frame)
  zf:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -74)
  zf:SetSize(SIDEBAR_W, LOOT_FILTER_H)
  zf.kind = makeChoiceDropdown(zf, Zone.FILTERS, function() return state.zoneFilter end, function(v)
    state.zoneFilter = v
    savePrefs()
    state.results = Zone.search(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    refreshResults()
  end)
  zf.kind:SetPoint("TOPLEFT", zf, "TOPLEFT", 0, 0)
  zf.count = zf:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  zf.count:SetPoint("BOTTOMLEFT", zf, "BOTTOMLEFT", 4, 6)
  function frame.layoutZoneFilters(w)
    zf:SetWidth(w)
    zf.kind:SetWidth(w)
  end
  zf:Hide()
  frame.zoneFilters = zf
end

function Zone.refreshFilters()
  local zf = frame.zoneFilters
  if not zf then return end
  zf.kind:Refresh()
  local n = #state.results
  zf.count:SetText(n == 0 and "" or (n .. (n == 1 and " zone" or " zones") .. ", lowest level first"))
end

-- Showing the window refreshes it; so does closing a loot or merchant window while it is open;
-- moving zones updates distances; a new resolution or UI scale changes how big the window may be.
local function wireWindowEvents()
  frame:SetScript("OnShow", function()
    fitToScreen()
    relayoutSources()
    relayoutResults()
    refreshResults()
    refreshRecorded() -- pick up loot from while the window was closed
    refreshSources()
    updateDistances()
  end)
  local zoneWatch = CreateFrame("Frame")
  for _, ev in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED_INDOORS" }) do zoneWatch:RegisterEvent(ev) end
  zoneWatch:SetScript("OnEvent", function()
    if not frame:IsShown() then return end
    updateDistances()
    -- the Zones list marks and leads with the zone you are in
    if state.view == "zones" then state.results = Zone.search(state.query) refreshResults() end
  end)
  -- the recorder files loot as the window opens (LOOT_READY) and stock while the merchant is open
  local lootWatch = CreateFrame("Frame")
  for _, ev in ipairs({ "LOOT_CLOSED", "MERCHANT_CLOSED" }) do lootWatch:RegisterEvent(ev) end
  lootWatch:SetScript("OnEvent", function() if frame:IsShown() then refreshRecorded() end end)
  frame.lootWatch = lootWatch
  local screenWatch = CreateFrame("Frame")
  for _, ev in ipairs({ "DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED" }) do screenWatch:RegisterEvent(ev) end
  screenWatch:SetScript("OnEvent", fitToScreen)
  -- the Quests view with an empty search lists your quest log: keep it (and the status marks) current
  local questWatch = CreateFrame("Frame")
  for _, ev in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }) do pcall(questWatch.RegisterEvent, questWatch, ev) end
  questWatch:SetScript("OnEvent", function()
    if not frame:IsShown() or state.view ~= "quests" then return end
    if state.query == "" then state.results = questSearch("") end
    refreshResults()
  end)
  frame.questWatch = questWatch
end

-- List a group of items in the Items view's search results; back returns. q = "de:<group>" (a
-- Disenchanted from row) or "pool:<id>" (a world-drop pool row in the NPCs view).
local function listItemGroup(q)
  pushHistory()
  if state.view ~= "items" then setView("items") end
  setSearchText(q)
  runSearch(q)
  updateBackButton()
end

-- Search result rows (left sidebar): click selects, hover explains. Right-click crosses between the
-- two views of one NPC: a mob in My Loot opens in NPCs, an NPC you have loot from opens in My Loot.
local function resultRowClick(row, button)
  if button == "RightButton" then
    if row.src and row.src.kind == "npc" then Npc.open(row.src.id) return end
    if row.npcId and Npc.hasLoot(row.npcId) then Npc.openLoot(row.npcId) return end
  end
  if row.npcId then Npc.select(row.npcId)
  elseif row.zoneKey then Zone.select(row.zoneKey)
  elseif row.questId then selectQuest(row.questId)
  elseif row.src then selectMob(row.src.kind, row.src.id)
  elseif row.item then selectItem(row.item.id) end
end

local function resultRowEnter(row)
  if row.zoneKey then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    Zone.tooltip(row.zoneKey)
    GameTooltip:Show()
  elseif row.npcId then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    sourceTooltip({ id = row.npcId, dist = row.npcDist, distMap = row.npcDistMap, inNpcView = true })
    if Npc.hasLoot(row.npcId) then GameTooltip:AddLine("Right-click: your loot from it (My Loot)", 0.5, 0.8, 1) end
    GameTooltip:Show()
  elseif row.questId then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    questTooltip(row.questId)
    GameTooltip:Show()
  elseif row.item then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(row.item.id)
    GameTooltip:Show()
  elseif row.src then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(row.src.name, 1, 0.82, 0)
    local when = fmtWhen(row.src.t)
    if when then GameTooltip:AddLine("Last updated " .. when .. " (" .. fmtAgo(row.src.t) .. ")", 0.6, 0.8, 1) end
    if row.src.looted > 0 or (row.src.sells or 0) == 0 then
      GameTooltip:AddLine(string.format("%d %s, %d different items", row.src.looted, row.src.kind == "obj" and "opened" or row.src.kind == "fish" and "catches" or "corpses looted", row.src.items), 0.8, 0.8, 0.8)
    end
    if (row.src.sells or 0) > 0 then GameTooltip:AddLine("Vendor: " .. row.src.sells .. " items seen for sale", 0.8, 0.8, 0.8) end
    if row.src.kind == "npc" then GameTooltip:AddLine("Right-click: NPC details", 0.5, 0.8, 1) end
    GameTooltip:Show()
  end
end

-- Sortable column headers above the source list; returns their row.
local function buildColumnHeaders(filterRow)
  local colRow = CreateFrame("Frame", nil, frame)
  colRow:SetPoint("TOPLEFT", filterRow, "BOTTOMLEFT", 0, -6)
  colRow:SetPoint("TOPRIGHT", filterRow, "BOTTOMRIGHT", -24, -6)
  colRow:SetHeight(18)
  frame.columns = {}
  local function colHeader(key, text, anchorFn)
    local h = CreateFrame("Button", nil, colRow)
    h:SetHeight(18)
    h.key = key
    h.text = h:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    h.text:SetPoint("LEFT", 4, 0)
    h.text:SetText(text)
    h.arrow = h:CreateTexture(nil, "ARTWORK")
    h.arrow:SetSize(8, 8)
    h.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    h.arrow:SetPoint("LEFT", h.text, "RIGHT", 2, 0)
    h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    h:SetScript("OnClick", function()
      local sort = currentSort()
      if sort.key == key then sort.desc = not sort.desc
      else sort.key, sort.desc = key, (key == "chance" and not isVendorMode()) end
      savePrefs()
      rebuildSourceView(true)
    end)
    anchorFn(h)
    frame.columns[#frame.columns + 1] = h
    return h
  end
  colHeader("chance", "Chance", function(h) h:SetPoint("RIGHT", colRow, "RIGHT", 0, 0) h:SetWidth(COL.chance + 4) h.text:ClearAllPoints() h.text:SetPoint("RIGHT", -4, 0) h.arrow:ClearAllPoints() h.arrow:SetPoint("RIGHT", h.text, "LEFT", -2, 0) end)
  local headers = {}
  headers.zone = colHeader("zone", "Zone", function(h) h:SetWidth(COL.zone) end)
  headers.req = colHeader("req", "Req", function(h) h:SetWidth(COL.req) h:Hide() end)
  headers.dist = colHeader("dist", "Dist", function(h)
    h:SetWidth(COL.dist) h:Hide()
    h.text:ClearAllPoints() h.text:SetPoint("RIGHT", 0, 0) h.arrow:ClearAllPoints() h.arrow:SetPoint("RIGHT", h.text, "LEFT", -2, 0)
  end)
  headers.level = colHeader("level", "Lvl", function(h) h:SetWidth(COL.level) end)
  headers.name = colHeader("name", "Source", function() end)
  function frame.layoutHeaders()
    local o = columnOffsets()
    for _, key in ipairs({ "zone", "dist", "req", "level" }) do
      headers[key]:ClearAllPoints()
      headers[key]:SetPoint("RIGHT", colRow, "RIGHT", -o[key], 0)
    end
    headers.name:ClearAllPoints()
    headers.name:SetPoint("LEFT", colRow, "LEFT", 0, 0)
    headers.name:SetPoint("RIGHT", colRow, "RIGHT", -o.name, 0)
  end
  frame.layoutHeaders()
  return colRow
end

-- Source list rows (Items and My Loot tabs; the quest grid's panels reuse these): click and hover.
-- File-level rather than inline in build(): the client's Lua 5.1 allows a function at most 60
-- upvalues, and build() would count every helper these use.
local function sourceRowClick(row, button)
    local e = row.entry
    if not e then return end
    if button == "RightButton" then -- an NPC row: open it in the NPCs view
      local npcId = Npc.ofRow(e)
      if npcId then Npc.open(npcId) end
      return
    end
    if e.isInfo then return end
    if e.isTrainSpell then Npc.clickSpell(e) return end
    if e.isDeGroup then listItemGroup("de:" .. e.id) return end
    if e.isPoolRow then listItemGroup("pool:" .. e.id) return end
    if e.isFish then openZoneMap(e.uiMap) return end
    if e.isLoot or e.isReward or e.isSold or e.isItemRef then
      if IsModifiedClick("CHATLINK") and e.item then ChatEdit_InsertLink(itemLink(e.item)) return end
      openItemFromOther(e.id)
      return
    end
    if e.isQuest then openQuest(e.id) return end
    if e.isMoney or e.isRep then return end
    if e.isObjective or e.isGiver then
      if e.objKind == "item" then
        if IsModifiedClick("CHATLINK") and e.item then ChatEdit_InsertLink(itemLink(e.item)) return end
        openItemFromOther(e.id)
        return
      end
      if e.objKind == "rep" or not ns.Map then return end
      local ok, err
      if e.objKind == "object" then ok, err = ns.Map.ShowObject(e.id) else ok, err = ns.Map.ShowNpc(e.id) end
      if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
      return
    end
    if e.isRecipe then
      -- Used In: go to the crafted item. Created By: go to the pattern/plans that teach it.
      local targetId = e.recipe and (e.isMade and e.recipe.teachItem or (not e.isMade and e.recipe.createdItem))
      local target = targetId and DB.GetItem(targetId)
      if not target then
        if e.isMade and e.recipe and #DB.TrainersOf(e.recipe.id) > 0 then Npc.openTrainersOf(e.recipe.id)
        elseif e.isMade then UIErrorsFrame:AddMessage("Woogle: no recipe item or trainer known for this recipe", 1, 0.8, 0) end
        return
      end
      if IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(itemLink(target)) return end
      UI.Open(tostring(target.id))
      return
    end
    if not ns.Map then return end
    local ok, err
    if e.isObject then ok, err = ns.Map.ShowObject(e.id) else ok, err = ns.Map.ShowNpc(e.id) end
    if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
end

local function sourceRowEnter(row)
    local e = row.entry
    if not e then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if e.isInfo then GameTooltip:SetText(e.name, 1, 1, 1)
    elseif e.isFish then fishTooltip(e)
    elseif e.isTrainSpell or e.npcItem or e.isPoolRow then Npc.rowTooltip(e)
    elseif e.isItemRef then itemRefTooltip(e)
    elseif e.isDeGroup then
      GameTooltip:SetText(e.name, 1, 1, 1, 1, true)
      GameTooltip:AddLine(string.format("Disenchanting one gives %s%s (%s)", DB.FormatCount(e.group.min, e.group.max) ~= "" and (DB.FormatCount(e.group.min, e.group.max) .. " ") or "",
        state.item and state.item.name or "it", fmtChance(e.chance)), 0.8, 0.8, 0.8, true)
      GameTooltip:AddLine("Click to list its " .. #DB.ItemsInDisenchantGroup(e.id) .. " items", 0.5, 0.8, 1)
      GameTooltip:AddLine("Classic data", 0.6, 0.6, 0.6)
    elseif e.isLoot then lootTooltip(e)
    elseif e.isVendor then vendorTooltip(e)
    elseif e.isSold then
      if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
      GameTooltip:AddLine(" ")
      local p = e.resolved
      GameTooltip:AddDoubleLine((p.estimated and "Base price (estimated)" or (p.discounted and "Base price" or "Price here"))
        .. ((e.sold.stack or 1) > 1 and (" (stack of " .. e.sold.stack .. ")") or ""), e.rightText, 0.2, 0.8, 1, 1, 1, 1)
      if p.paid and p.paid ~= p.price then
        GameTooltip:AddLine((type(e.sold.who) == "string" and e.sold.who:match("^[^%-]+") or "You") .. " paid " .. DB.FormatMoney(p.paid)
          .. (e.sold.reaction and DB.STANDING[e.sold.reaction] and (" at " .. DB.STANDING[e.sold.reaction]) or "")
          .. (p.discountPct and (" (-" .. p.discountPct .. "%)") or ""), 0.2, 0.8, 1)
      end
      if p.maybeDiscounted then GameTooltip:AddLine("May include a reputation discount", 0.6, 0.6, 0.6) end
      if e.sold.limited then GameTooltip:AddLine("Limited stock", 1, 1, 0) end
      GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
    elseif e.isRecipe then recipeTooltip(e)
    elseif e.isQuest then questTooltip(e.id)
    elseif e.isReward or ((e.isObjective or e.isGiver) and e.objKind == "item") then
      if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
    elseif (e.isObjective or e.isGiver) and (e.objKind == "npc" or e.objKind == "object") then
      sourceTooltip({ id = e.id, isObject = e.objKind == "object" })
    elseif e.isMoney or e.isRep or e.objKind == "rep" then
      GameTooltip:SetText(e.name, 1, 1, 1)
    else sourceTooltip(e) end
    GameTooltip:Show()
end

local function build()
  frame = CreateFrame("Frame", "WoogleFrame", UIParent, "BackdropTemplate")
  frame:SetSize(DEFAULT_W, DEFAULT_H)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetMovable(true)
  frame:SetResizable(true) -- size limits: fitToScreen (from restoreLayout below)
  frame:EnableMouse(true)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() saveLayout() end)
  frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  frame:Hide()
  tinsert(UISpecialFrames, "WoogleFrame")

  local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -16)
  title:SetText("Woogle")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  -- view switch: Items | My Loot | Quests | NPCs | Zones
  frame.viewButtons = {}
  local prevView
  for _, v in ipairs({ { "items", "Items" }, { "mobs", "My Loot" }, { "quests", "Quests" }, { "npcs", "NPCs" }, { "zones", "Zones" } }) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(60, 20) -- five fit left of the title at the window's minimum width
    b:SetText(v[2])
    b.view = v[1]
    if prevView then b:SetPoint("LEFT", prevView, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 18, -14) end
    b:SetScript("OnClick", function() setView(v[1]) end)
    frame.viewButtons[#frame.viewButtons + 1] = b
    prevView = b
  end
  frame.viewButtons[1]:LockHighlight()

  -- resize grip
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -10, 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  frame.resizeGrip = grip
  grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() fitToScreen() saveLayout() end)
  grip:SetScript("OnDoubleClick", function() UI.ResetLayout() end)
  grip:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Drag to resize", 1, 1, 1)
    GameTooltip:AddLine("Double-click (or /woogle reset) for the default size", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", function() GameTooltip:Hide() end)

  -- back button: returns to the previously shown item or mob
  local back = CreateFrame("Button", nil, frame)
  back:SetSize(26, 26)
  back:SetPoint("TOPLEFT", 18, -43)
  back:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
  back:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
  back:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
  back:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  back:SetScript("OnClick", function() goBack() end)
  back:SetScript("OnEnter", function(self)
    local prev = state.history[#state.history]
    if not prev then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Back", 1, 0.82, 0)
    if prev.view == "mobs" then
      local ent = sourceEntity(prev.mobKind, prev.id)
      if ent then GameTooltip:AddLine(ent.name .. " |cff888888(My Loot)|r", 1, 1, 1) end
    elseif prev.view == "quests" then
      local q = DB.GetQuest(prev.id)
      if q then GameTooltip:AddLine(q.name .. " |cff888888(Quests)|r", 1, 1, 1) end
    else
      local it = DB.GetItem(prev.id)
      if it then GameTooltip:AddLine(qcolor(it.name, it.quality), 1, 1, 1) end
    end
    GameTooltip:AddLine(#state.history .. " in history", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  back:SetScript("OnLeave", function() GameTooltip:Hide() end)
  back:Disable()
  frame.back = back

  -- search box
  local search = CreateFrame("EditBox", "WoogleSearchBox", frame, "SearchBoxTemplate")
  search:SetSize(SIDEBAR_W - 34, 24)
  search:SetPoint("LEFT", back, "RIGHT", 8, 0)
  search:SetAutoFocus(false)
  if search.Instructions then search.Instructions:SetText("Item name, link or id") end
  frame.search = search
  local pending
  search:HookScript("OnTextChanged", function(self, userInput)
    local text = self:GetText()
    if frame.restoring then return end -- view switches and goBack set the text themselves
    if not userInput and text ~= "" then return end
    pending = text
    C_Timer.After(0.2, function()
      if pending == text and frame:IsShown() then runSearch(text) end
    end)
  end)
  search:SetScript("OnEnterPressed", function(self) runSearch(self:GetText()) self:ClearFocus() end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local clearPins = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  clearPins:SetSize(110, 20)
  clearPins:SetPoint("TOPRIGHT", -36, -14)
  clearPins:SetText("Clear map pins")
  clearPins:SetScript("OnClick", function() if ns.Map then ns.Map.Clear() end end)

  -- left sidebar: search results (items, looted mobs/nodes/vendors, quests), full height
  local resultsPanel = CreateFrame("Frame", nil, frame)
  resultsPanel:SetPoint("TOPLEFT", 20, -74)
  resultsPanel:SetPoint("BOTTOMLEFT", 20, BOTTOM_RESERVE)
  resultsPanel:SetWidth(SIDEBAR_W)
  frame.resultsPanel = resultsPanel
  -- divider between sidebar and details: drag to resize the sidebar, double-click to reset
  local divider = CreateFrame("Button", nil, frame)
  divider:SetWidth(GAP - 2)
  divider:SetPoint("TOPLEFT", resultsPanel, "TOPRIGHT", 1, 34)
  divider:SetPoint("BOTTOMLEFT", resultsPanel, "BOTTOMRIGHT", 1, 0)
  divider.line = divider:CreateTexture(nil, "ARTWORK")
  divider.line:SetWidth(1)
  divider.line:SetPoint("TOP")
  divider.line:SetPoint("BOTTOM")
  local function lineColor(hot) divider.line:SetColorTexture(1, hot and 0.82 or 1, hot and 0 or 1, hot and 0.7 or 0.12) end
  lineColor(false)
  divider:SetScript("OnEnter", function(self)
    lineColor(true)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Drag to resize the sidebar", 1, 1, 1)
    GameTooltip:AddLine("Double-click to reset", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  divider:SetScript("OnLeave", function(self) if not self.dragging then lineColor(false) end GameTooltip:Hide() end)
  divider:SetScript("OnMouseDown", function(self)
    self.dragging = true
    GameTooltip:Hide()
    self:SetScript("OnUpdate", function()
      local x = GetCursorPosition()
      local scale = frame:GetEffectiveScale()
      if type(scale) ~= "number" or scale <= 0 then scale = 1 end
      local left = frame:GetLeft() or 0
      db().window.sidebar = math.floor(x / scale - left - PAD_L - GAP / 2)
      applySidebarWidth()
    end)
  end)
  divider:SetScript("OnMouseUp", function(self)
    self.dragging = false
    self:SetScript("OnUpdate", nil)
    db().window.sidebar = frame.sidebarW -- keep the width actually shown
    if not self:IsMouseOver() then lineColor(false) end
  end)
  divider:SetScript("OnDoubleClick", function()
    db().window.sidebar = SIDEBAR_W
    applySidebarWidth()
  end)
  frame.divider = divider
  frame.results = makeList(resultsPanel, RESULT_H, "WoogleResultsScroll", resultRowClick, resultRowEnter)
  frame.results.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, RESULT_H, refreshResults) end)
  frame.resultsEmpty = resultsPanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.resultsEmpty:SetPoint("TOPLEFT", 4, -4)
  frame.resultsEmpty:SetPoint("TOPRIGHT", -28, -4)
  frame.resultsEmpty:SetJustifyH("LEFT")
  frame.resultsEmpty:SetText("No items match.")
  frame.resultsEmpty:Hide()

  -- header: selected item or mob
  local header = CreateFrame("Button", nil, frame)
  header:SetPoint("TOPLEFT", frame, "TOPLEFT", 20 + SIDEBAR_W + 16, -40)
  header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -40)
  header:SetHeight(36)
  header.icon = header:CreateTexture(nil, "ARTWORK")
  header.icon:SetSize(32, 32)
  header.icon:SetPoint("LEFT", 2, 0)
  header.name = header:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  header.name:SetPoint("TOPLEFT", header.icon, "TOPRIGHT", 8, -1)
  header.name:SetPoint("RIGHT", header, "RIGHT", -4, 0)
  header.name:SetJustifyH("LEFT")
  header.info = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  header.info:SetPoint("BOTTOMLEFT", header.icon, "BOTTOMRIGHT", 8, 1)
  header:SetScript("OnEnter", function(self)
    if state.view == "items" and state.item then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(state.item.id)
      GameTooltip:Show()
    end
  end)
  header:SetScript("OnLeave", function() GameTooltip:Hide() end)
  header:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  header:SetScript("OnClick", headerClick)
  header:Hide()
  frame.header = header

  -- quest text (Quests view): up to three wrapped lines under the header, where tabs sit elsewhere
  local questText = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  questText:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 4, -6)
  questText:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", -4, -6)
  questText:SetJustifyH("LEFT")
  questText:SetJustifyV("TOP")
  if questText.SetMaxLines then questText:SetMaxLines(3) end
  questText:SetTextColor(0.85, 0.82, 0.7)
  questText:Hide()
  frame.questText = questText

  -- tabs
  frame.tabs = {}
  local prev
  for i, k in ipairs(KINDS) do
    local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    tab:SetSize(80, 22)
    tab:SetText(k.label)
    tab.kind = k.key
    if prev then tab:SetPoint("LEFT", prev, "RIGHT", 4, 0) else tab:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8) end
    tab:SetScript("OnClick", function() selectKind(k.key) end)
    tab:Hide()
    frame.tabs[i] = tab
    prev = tab
  end

  -- filter row: zone dropdown, name filter, hide friendly / hide SoD
  local filterRow = CreateFrame("Frame", nil, frame)
  filterRow:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -36)
  filterRow:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -36)
  filterRow:SetHeight(24)
  frame.filterRow = filterRow
  frame.zoneDropdown = makeZoneDropdown(filterRow)
  frame.zoneDropdown:SetPoint("LEFT", filterRow, "LEFT", 0, 0)
  updateZoneDropdown()

  local nameFilter = CreateFrame("EditBox", "WoogleNameFilter", filterRow, "InputBoxTemplate")
  nameFilter:SetSize(120, 20)
  nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  nameFilter:SetAutoFocus(false)
  nameFilter:SetTextInsets(4, 4, 0, 0)
  nameFilter.placeholder = nameFilter:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  nameFilter.placeholder:SetPoint("LEFT", 6, 0)
  nameFilter.placeholder:SetText("filter name")
  local pendingFilter
  nameFilter:SetScript("OnTextChanged", function(self)
    local text = self:GetText()
    self.placeholder:SetShown(text == "")
    pendingFilter = text
    C_Timer.After(0.15, function()
      if pendingFilter == text then state.filter.text = text rebuildSourceView(true) end
    end)
  end)
  nameFilter:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
  nameFilter:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  frame.nameFilter = nameFilter

  local hideFriendly = CreateFrame("CheckButton", nil, filterRow, "UICheckButtonTemplate")
  hideFriendly:SetSize(24, 24)
  hideFriendly:SetPoint("LEFT", nameFilter, "RIGHT", 10, 0)
  hideFriendly.label = hideFriendly:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  hideFriendly.label:SetPoint("LEFT", hideFriendly, "RIGHT", 2, 0)
  hideFriendly.label:SetText("Hide friendly")
  hideFriendly:SetScript("OnClick", filterCheckClick)
  frame.hideFriendly = hideFriendly
  frame.hideOtherSide = Zone.buildSideCheck(hideFriendly)

  -- column headers
  local colRow = buildColumnHeaders(filterRow)

  -- lower list: fills the remaining height
  local sourcesPanel = CreateFrame("Frame", nil, frame)
  sourcesPanel:SetPoint("TOPLEFT", colRow, "BOTTOMLEFT", 0, -2)
  sourcesPanel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, BOTTOM_RESERVE)
  frame.sourcesPanel = sourcesPanel
  frame.sources = makeList(sourcesPanel, SOURCE_H, "WoogleSourcesScroll",
    sourceRowClick,
    sourceRowEnter,
    layoutSourceColumns)
  frame.sources.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, SOURCE_H, refreshSources) end)
  sourcesPanel:SetScript("OnSizeChanged", relayoutSources)
  resultsPanel:SetScript("OnSizeChanged", relayoutResults)

  -- quest grid (Quests view): replaces the list while a quest is shown
  local grid = CreateFrame("Frame", nil, frame)
  grid:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
  grid:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD_R, BOTTOM_RESERVE)
  grid.panels = {}
  for key in pairs(QUEST_PANELS) do
    local p = makeQuestPanel(grid, key)
    p.onClick, p.onEnter = frame.sources.onClick, frame.sources.onEnter
    grid.panels[key] = p
  end
  grid:SetScript("OnSizeChanged", function() if grid:IsShown() then layoutQuestGrid() end end)
  grid:Hide()
  frame.questGrid = grid
  frame:SetScript("OnSizeChanged", applySidebarWidth) -- a narrower window can squeeze the sidebar

  frame.sourceNote = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.sourceNote:SetPoint("TOPLEFT", sourcesPanel, "BOTTOMLEFT", 4, -4)
  frame.sourceNote:SetPoint("TOPRIGHT", sourcesPanel, "BOTTOMRIGHT", -4, -4)
  frame.sourceNote:SetJustifyH("LEFT")

  local credit = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  credit:SetPoint("BOTTOM", 0, 14)
  local _, meta = DB.Stats()
  credit:SetText("Drops and vendors: CMaNGOS classic-db · spawns, quests: QuestieDB · build " .. tostring((meta.generated or "?"):sub(1, 10)))

  buildLootFilters()
  Npc.buildFilters()
  QuestLog.buildFilters()
  Zone.buildFilters()
  restoreLayout()
  applySidebarWidth()
  layoutSidebar()
  updateFilterControls()
  relayoutSources()
  relayoutResults()
  wireWindowEvents()
  UI.ApplyOptions()
end

---------------------------------------------------------------- public API
-- Open the Items view, optionally searching for `query`.
function UI.Open(query)
  if not frame then build() end
  frame:Show()
  setView("items")
  if query and query ~= "" then
    setSearchText(query)
    runSearch(query)
  else
    frame.search:SetFocus()
  end
end

-- Open the My Loot view, optionally searching for a mob/node name.
-- Open the Quests view, optionally searching for a quest name or id.
function UI.OpenQuests(query)
  if not frame then build() end
  frame:Show()
  -- /woogle quest <name>: a search of every quest; with nothing to search, the scope you left it on
  if query and query ~= "" then state.questFilter.scope = "all" layoutSidebar() end
  setView("quests")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- Open the NPCs view, optionally searching for an NPC name, title or id.
function UI.OpenNpcs(query)
  if not frame then build() end
  frame:Show()
  setView("npcs")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- The Zones view: a zone by name, or with no name the zone you are in
function UI.OpenZones(query)
  if not frame then build() end
  frame:Show()
  setView("zones")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then
    local here = DB.CurrentZoneKey()
    if here then Zone.select(here) end
  end
end

function UI.OpenLoot(query)
  if not frame then build() end
  frame:Show()
  setView("mobs")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- Show/hide, keeping whichever view was open.
-- Show/hide. Opens on the view chosen in Options ("Open on"), or the last one used.
function UI.Toggle()
  local view = ns.Options and ns.Options.Get("openView") or "last"
  if not frame then
    UI.Open()
    if view ~= "last" and view ~= "items" then setView(view) end
    return
  end
  if frame:IsShown() then frame:Hide() return end
  frame:Show()
  if view ~= "last" then setView(view) end
end

function UI.ShowItem(id)
  UI.Open(tostring(id))
end

-- Shift-clicking an item while the search box has focus searches it in the Items view.
hooksecurefunc("ChatEdit_InsertLink", function(link)
  if frame and frame:IsShown() and frame.search:HasFocus() and link and link:find("|Hitem:") then
    setView("items")
    setSearchText(link)
    runSearch(link)
  end
end)

function Woogle_OnAddonCompartmentClick()
  UI.Toggle()
end
