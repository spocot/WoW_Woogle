-- Search window with two views:
--   Items:   search items -> source tabs -> filterable, sortable rows that pin spawns on the map.
--   My Data: search mobs/nodes you have looted -> the items you got, with counts and drop %.
-- Layout: search box and results in a left sidebar, the selection's details on the right; both
-- lists grow with the window. A back button walks every view's history.
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM
local DB, Search = ns.DB, ns.Search
local UI = {}
ns.UI = UI

UI.SIDEBAR_BOTTOM = 38 -- the results list ends this far above the window's bottom edge

local DEFAULT_W, DEFAULT_H = 900, 600
local MIN_W, MIN_H = 804, 420
local LAYOUT_VERSION = 2 -- sizes saved by the old top/bottom layout are not reused
local SIDEBAR_W = 270            -- default sidebar width; drag the divider to change it (saved)
local SIDEBAR_MIN, DETAILS_MIN = 180, 440
local PAD_L, PAD_R, GAP = 62, 20, 16 -- window edge (the view strip, UI.buildNav, is left of PAD_L), window edge, sidebar-to-details gap
local TAB_H, TAB_GAP = 22, 4
local RESULT_RIGHT_W = { items = 72, mobs = 78, quests = 104, zones = 74, lists = 40, objects = 64, spells = 96, factions = 96 } -- right-hand text in result rows
local HISTORY_MAX = 50
local RESULT_H = 20
local SOURCE_H = 22
local BOTTOM_RESERVE = 62 -- the note (two lines) under the source list, the bottom bar
local COL = { chance = 56, zone = 150, level = 44, req = 36, dist = 50 } -- fixed column widths; name takes the rest
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
-- Tabs per view: `label` in Items, `mobLabel` in My Data (nil = not shown there). The Quests view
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
  { key = "iset", label = "Set" },
  -- the Objects view (`objLabel`): what a chest, herb or vein holds, where it spawns; the Spells
  -- view (`spellLabel`): who teaches a spell, a recipe's item, reagents and pattern
  { key = "oloot", objLabel = "Contains" },
  { key = "ospawns", objLabel = "Spawns" },
  { key = "strainers", spellLabel = "Trainers" },
  { key = "srecipe", spellLabel = "Recipe" },
  -- the Factions view (`repLabel`): mobs that give reputation per kill, quests that reward it,
  -- the items a standing with it lets you buy or use (rewards)
  { key = "rmobs", repLabel = "Mobs" },
  { key = "rquests", repLabel = "Quests" },
  { key = "rrewards", repLabel = "Rewards" },
  -- the Events view (`eventLabel`): what a world event brings
  { key = "enpcs", eventLabel = "NPCs" },
  { key = "equests", eventLabel = "Quests" },
  { key = "eitems", eventLabel = "Items" },
  { key = "eobjs", eventLabel = "Objects" },
  -- My Data's item pages (where you got it, who you saw sell it), quest pages (what it gave, who gave
  -- and took it), and the quests an item or NPC is part of, as you saw them
  { key = "dfrom", mobLabel = "Where you got it" },
  { key = "dsold", mobLabel = "Sold by" },
  { key = "drew", mobLabel = "Rewards" },
  { key = "dgiv", mobLabel = "Givers" },
  { key = "dquest", mobLabel = "Quests" },
  { key = "quests", label = "Quests", npcLabel = "Quests", objLabel = "Quests", spellLabel = "Quests" },
  -- the NPCs view: what a mob casts and is immune to (Classic's)
  { key = "nabil", npcLabel = "Abilities" },
  -- the Zones view (`zoneLabel`): an instance's bosses, a zone's quests, mobs, their notable drops,
  -- NPCs with a role, herbs/veins/chests, fish
  { key = "zbosses", zoneLabel = "Bosses" },
  { key = "zquests", zoneLabel = "Quests" },
  { key = "zmobs", zoneLabel = "Mobs" },
  { key = "zdrops", zoneLabel = "Drops" },
  { key = "znpcs", zoneLabel = "NPCs" },
  { key = "zgather", zoneLabel = "Gathering" },
  { key = "zfish", zoneLabel = "Fishing" },
  { key = "zsubs", zoneLabel = "Subzones" },
  -- the Lists view (`listLabel`): a list's items, quests and NPCs
  { key = "litems", listLabel = "Items" },
  { key = "lquests", listLabel = "Quests" },
  { key = "lnpcs", listLabel = "NPCs" },
  { key = "lobjects", listLabel = "Objects" },
  { key = "lspells", listLabel = "Spells" },
}
-- The NPCs view (search any NPC; its drops, wares, trainer spells, quests). Its functions are
-- defined further down; one table rather than many locals (Lua 5.1 allows 200 per file chunk).
local Npc = {}
-- The Quests view's sidebar filters: your quest log (search within it, by zone and status) or all
-- quests. One table, like Npc, to spare file-level locals.
local QuestLog = {}
-- The Zones view (a zone's or instance's quests, mobs, NPCs, herbs/veins/chests and fish).
local Zone = {}
-- The Lists view (your lists of items, quests and NPCs; data in Core/Lists.lua).
local ListView = {}
-- The Quests view's Graph mode (every linked quest as a graph; drawing in UI/QuestGraph.lua).
local GraphView = {}
-- The All page: one search across everything (UI/SearchPage.lua), shown over the window's body.
local SearchView = {}
-- The Objects view (chests, herbs, veins, quest objects) and the Spells view (trainer spells and
-- recipes). Both plug into the window through VIEWS: one generic branch wherever the window picks
-- by view, rather than one per view (see "Objects and Spells views" below).
-- The Factions view (where to gain reputation: kills and quests) plugs in the same way.
local Obj, Spell, Rep, Evt = {}, {}, {}, {}
-- The Items sidebar's filters (slot or weapon type, armor type, your level, your class, Hide SoD)
local ItemFilter = {}
local VIEWS = { objects = Obj, spells = Spell, factions = Rep, events = Evt }
-- Items-view tabs whose rows are other items (click opens that item) or disenchant groups
local ITEM_LIST_KINDS = { found = true, contents = true, de = true, defrom = true, iset = true }
-- Column header labels per mode.
local COLUMN_LABELS = {
  src = { name = "Source", level = "Lvl", zone = "Zone", dist = "Dist", chance = "Chance" },
  used = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Needs" },
  made = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Makes" },
  mob = { name = "Item", level = "Qty", zone = "Seen", chance = "Drop %" },
  dfrom = { name = "From", level = "Qty", zone = "Seen", chance = "Drop %" },
  dsold = { name = "Vendor", level = "Stack", zone = "Zone", chance = "Price" },
  drew = { name = "Reward", level = "", zone = "Type", chance = "Count" },
  dgiv = { name = "Who", level = "Role", zone = "Zone", chance = "" },
  dquest = { name = "Quest", level = "Lvl", zone = "Zone", chance = "Role" },
  vend = { name = "Vendor", level = "Stock", zone = "Zone", dist = "Dist", chance = "Price" },
  mobvend = { name = "Item", level = "Stack", zone = "Stock", chance = "Price" },
  quests = { name = "Quest", level = "Lvl", zone = "Zone", chance = "Role" },
  fish = { name = "Where", level = "", zone = "Zone", chance = "Chance" },
  found = { name = "Container", level = "Count", zone = "Also from", chance = "Chance" },
  contents = { name = "Item", level = "Count", zone = "Also from", chance = "Chance" },
  de = { name = "Material", level = "Count", zone = "Also from", chance = "Chance" },
  defrom = { name = "Disenchanting", level = "Count", zone = "", chance = "Chance" },
  iset = { name = "Piece", level = "Have", zone = "Where from", chance = "" },
  npcloot = { name = "Item", level = "", zone = "Also from", chance = "Chance" },
  npcvend = { name = "Item", level = "Stock", zone = "Requires", chance = "Price" },
  trains = { name = "Spell", level = "Lvl", zone = "Skill", chance = "Cost" },
  nabil = { name = "Ability", level = "", zone = "", chance = "" },
  enpcs = { name = "NPC", level = "Lvl", zone = "Where", dist = "Dist", chance = "" },
  equests = { name = "Quest", level = "Lvl", req = "Req", zone = "Starts at", chance = "Side" },
  eitems = { name = "Item", level = "", zone = "How", chance = "" },
  eobjs = { name = "Object", level = "", zone = "Where", dist = "Dist", chance = "" },
  zquests = { name = "Quest", level = "Lvl", req = "Req", zone = "Starts at", chance = "Side" },
  zmobs = { name = "Mob", level = "Lvl", zone = "Rank", dist = "Dist", chance = "" },
  zbosses = { name = "Boss", level = "Lvl", zone = "Notable drops", chance = "" },
  zdrops = { name = "Item", level = "Req", zone = "Dropped by", chance = "Chance" },
  znpcs = { name = "NPC", level = "Lvl", zone = "Role", dist = "Dist", chance = "" },
  zgather = { name = "Herb, vein or chest", level = "", zone = "Spawns here", dist = "Dist", chance = "" },
  zfish = { name = "Catch", level = "", zone = "Where", chance = "Chance" },
  zsubs = { name = "Subzone", level = "Lvl", zone = "Quests", dist = "Dist", chance = "" },
  litems = { name = "Item", level = "Have", zone = "Best source", chance = "Chance" },
  lquests = { name = "Quest", level = "Lvl", req = "Req", zone = "Zone", chance = "Status" },
  lnpcs = { name = "NPC", level = "Lvl", zone = "Zone", dist = "Dist", chance = "" },
  lobjects = { name = "Object", level = "", zone = "Zone", dist = "Dist", chance = "Kind" },
  lspells = { name = "Spell", level = "Lvl", zone = "Class or skill", chance = "Cost" },
  oloot = { name = "Item", level = "", zone = "Also from", chance = "Chance" },
  ospawns = { name = "Zone", level = "", zone = "Spawn points", dist = "Dist", chance = "" },
  strainers = { name = "Trainer", level = "Lvl", zone = "Zone", dist = "Dist", chance = "Cost" },
  srecipe = { name = "Item", level = "Count", zone = "Role", chance = "" },
  rmobs = { name = "Mob", level = "Lvl", zone = "Zone", dist = "Dist", chance = "Per kill" },
  rquests = { name = "Quest", level = "Lvl", zone = "Zone", chance = "Rep" },
  rrewards = { name = "Item", level = "Standing", zone = "Vendor", chance = "Price" },
  -- quest Details: no column header bar (each section row labels its own columns); Req column shown
  qdetail = { name = "", level = "", req = "", zone = "", chance = "" },
}
local QUEST_ICON = "Interface\\GossipFrame\\AvailableQuestIcon"
local SIDE_TAG = { [0] = "", [1] = "|cff3399ffA|r", [2] = "|cffff3333H|r" }
local ICON_MOB = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local ICON_OBJ = "Interface\\Icons\\INV_Ore_Copper_01"
local ICON_FISH = "Interface\\Icons\\Trade_Fishing"
-- what one loot of a My Data source is called
local LOOTED_NOUN = { npc = "corpses", obj = "opens", fish = "catches" }
-- My Data filters (sidebar): how recently updated, and the order (the types: ns.MyData.TYPES)
local LOOT_WITHIN = { { 0, "Any time" }, { 3600, "Last hour" }, { 86400, "Last 24 hours" }, { 7 * 86400, "Last 7 days" }, { 30 * 86400, "Last 30 days" } }
local LOOT_SORTS = { { "recent", "Sort by recent" }, { "looted", "Sort by most looted" }, { "name", "Sort by name" } }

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
  view = "items",            -- "items" | "mobs" | "quests" | "npcs" | "zones" | "lists" | "objects" | "spells" | "factions"
  results = {},              -- current view's search results
  item = nil,                -- selected item (Items view)
  mob = nil,                 -- selected source (My Data view): { kind = "npc"|"obj", id =, name = }
  quest = nil,               -- selected quest (Quests view), from DB.GetQuest
  npc = nil,                 -- selected NPC (NPCs view): { id =, name = }
  npcData = nil,             -- the selected NPC's lists, built once per selection (Npc.load)
  npcFilter = "all",         -- NPCs sidebar filter (saved)
  -- Quests sidebar: "log" (your quest log, searched and filtered here) or "all" (every quest);
  -- zone = one of the log's headers ("" all); status = "all" | "ready" | "active" (scope, status saved)
  questFilter = { scope = "log", zone = "", status = "all", group = "log", kind = "any" },
  zone = nil,                -- selected zone (Zones view), from DB.GetZone
  zoneData = nil,            -- its lists, built once per selection (Zone.load)
  zoneFilter = "all",        -- Zones sidebar filter: "all" | "zone" | "instance" | "city" | "subzone" (saved)
  list = nil,                -- selected list (Lists view): { id = } (read from Core/Lists.lua when shown)
  kind = "drops",            -- current tab
  kinds = { items = "drops", mobs = "drops", quests = "qdetail", npcs = "drops", zones = "zquests", lists = "litems",
            objects = "oloot", spells = "strainers", factions = "rmobs", events = "enpcs" },
  query = "", queries = { items = "", mobs = "", quests = "", npcs = "", zones = "", lists = "", objects = "", spells = "", factions = "", events = "" },
  all = {},                  -- every row of the current item/source and tab, enriched
  sources = {},              -- after filter + sort
  more = 0,
  sorts = { src = { key = "chance", desc = true }, used = { key = "level", desc = false },
            made = { key = "level", desc = false }, mob = { key = "chance", desc = true },
            vend = { key = "dist", desc = false }, mobvend = { key = "name", desc = false },
            quests = { key = "chance", desc = false }, qdetail = { key = "order", desc = false },
            fish = { key = "chance", desc = true }, found = { key = "chance", desc = true }, contents = { key = "chance", desc = true },
            de = { key = "chance", desc = true }, defrom = { key = "chance", desc = true }, iset = { key = "order", desc = false },
            npcloot = { key = "chance", desc = true }, npcvend = { key = "name", desc = false }, trains = { key = "order", desc = false }, nabil = { key = "order", desc = false },
            enpcs = { key = "name", desc = false }, equests = { key = "level", desc = false }, eitems = { key = "name", desc = false },
            eobjs = { key = "name", desc = false },
            zquests = { key = "level", desc = false }, zmobs = { key = "level", desc = false }, znpcs = { key = "zone", desc = false },
            zgather = { key = "name", desc = false }, zfish = { key = "chance", desc = true }, zsubs = { key = "level", desc = false },
            zbosses = { key = "order", desc = false }, zdrops = { key = "chance", desc = true },
            litems = { key = "order", desc = false }, lquests = { key = "chance", desc = false }, lnpcs = { key = "order", desc = false },
            lobjects = { key = "order", desc = false }, lspells = { key = "order", desc = false },
            oloot = { key = "chance", desc = true }, ospawns = { key = "dist", desc = false },
            strainers = { key = "dist", desc = false }, srecipe = { key = "order", desc = false },
            dfrom = { key = "chance", desc = true }, dsold = { key = "name", desc = false }, drew = { key = "order", desc = false },
            dgiv = { key = "order", desc = false }, dquest = { key = "chance", desc = false },
            rmobs = { key = "chance", desc = true }, rquests = { key = "chance", desc = true },
            rrewards = { key = "level", desc = false } },
  filter = { zone = nil, text = "", hideFriendly = false, hideSoD = false, hideOtherFaction = false, hideDone = false, nextOnly = false },
  loot = { kind = "all", within = 0, sort = "recent" }, -- My Data sidebar filters (saved)
  lootTotal = 0,             -- My Data sources before filters
  history = {},              -- { view, id, mobKind, kind, query }, newest last
}

UI.MINE_KINDS = { dfrom = true, dsold = true, drew = true, dgiv = true, dquest = true }
local function mode()
  if state.view == "mobs" then return state.kind == "vend" and "mobvend" or UI.MINE_KINDS[state.kind] and state.kind or "mob" end
  if state.view == "quests" or state.view == "zones" or state.view == "lists" or VIEWS[state.view] then return state.kind end
  if state.view == "npcs" then
    if state.kind == "vend" then return "npcvend" end
    if state.kind == "trains" or state.kind == "quests" or state.kind == "nabil" then return state.kind end
    return "npcloot"
  end
  if state.kind == "used" or state.kind == "made" or state.kind == "quests" or state.kind == "vend" or state.kind == "fish"
    or ITEM_LIST_KINDS[state.kind] then return state.kind end
  return "src"
end
-- The Items view's search: Search.Find through the sidebar's filters (an id or a link still finds
-- any item). With no text, a slot, armor type or source lists every item of it with a known source.
local function itemSearch(q)
  local spec = ItemFilter.spec()
  if not (q or ""):match("%S") then
    if not (spec.slot or spec.armor or spec.source) then return {} end
    local out = {}
    for i, id in ipairs(DB.FilterItems(spec)) do out[i] = { id = id, score = 0 } end
    return out
  end
  local active = spec.slot or spec.armor or spec.level or spec.classId or spec.hideSoD or spec.source or spec.minQuality
  return Search.Find(q, 60, active and function(id) return DB.ItemMatches(id, spec) end or nil)
end
local function isRecipeMode() local m = mode() return m == "used" or m == "made" end
local function isVendorMode() local m = mode() return m == "vend" or m == "mobvend" end
-- (a tab with no sort of its own, such as a page with no tabs at all, keeps the data's order)
local NO_SORT = { key = "order", desc = false }
local function currentSort() return state.sorts[mode()] or NO_SORT end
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
-- " New" after the name of anything new in WoW: Forever (not in Classic: an item, NPC, object,
-- quest or recipe), " SoD" after a Season of Discovery recipe or item (in the client's data, likely
-- not in Forever). long: the header's words.
local function originTag(x, long)
  if not x then return "" end
  if x.isNewInForever then return long and "  |cff33ff99New in Forever|r" or " |cff33ff99New|r" end
  if x.isSoD then return long and "  |cff888888SoD: may not be in Forever|r" or " |cff888888SoD|r" end
  return ""
end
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
-- A modified click on an item, as in the game's bags: Shift links it in chat, Ctrl tries it on in the
-- dressing room (the player's own modified-click bindings: CHATLINK, DRESSUP). True when it was one
-- of those (an item you can't wear: Ctrl falls through to the plain click).
function UI.itemModifiedClick(item)
  if not item then return false end
  if IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(itemLink(item)) return true end
  if IsModifiedClick("DRESSUP") and DressUpItemLink then
    local ok, shown = pcall(DressUpItemLink, itemLink(item))
    return ok and shown ~= false
  end
  return false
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
  if C_Map and C_Map.GetMapInfo and not C_Map.GetMapInfo(uiMap) then return end -- not a map of this client
  if OpenWorldMap then OpenWorldMap(uiMap)
  elseif WorldMapFrame and WorldMapFrame.SetMapID then ShowUIPanel(WorldMapFrame) WorldMapFrame:SetMapID(uiMap) end
end
local function sourceEntity(kind, id)
  if kind == "item" or kind == "quest" then return { id = id, name = ns.MyData.Name(kind, id) } end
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
  entry.name = e.name .. originTag(e) .. eventTag(e.eventName) -- "Hallow's End": only there during the event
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
  -- a rare, or a mob with one or two spawn points: sorts after everyday mobs (DB.SortChance)
  if not isObject then entry.special, entry.spawnPoints = DB.IsSpecialNpc(s.id) end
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

-- An item you looted from the selected mob/object (My Data view): level = average quantity,
-- zone = "seen / looted", chance = your drop rate.
local function enrichLoot(it)
  local item = DB.GetItem(it.itemId)
  local name = item and item.name or ("item " .. it.itemId)
  local avg = it.seen > 0 and it.qty / it.seen or 0
  return {
    id = it.itemId, isLoot = true, item = item, seen = it.seen, qty = it.qty, looted = it.looted, lastGot = it.t,
    name = item and (qcolor(item.name, item.quality) .. originTag(item)) or name, lname = string.lower(name),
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

-- An item the selected vendor sells (My Data view, Sells).
local function enrichSold(it)
  local item = DB.GetItem(it.itemId)
  local name = item and item.name or ("item " .. it.itemId)
  local p = DB.ResolvePrice(it.itemId, it.price, it.reaction)
  local shown = { price = p.price, cost = it.cost }
  return {
    id = it.itemId, isSold = true, item = item, sold = it, zones = {}, located = true, rankName = "",
    name = item and (qcolor(item.name, item.quality) .. originTag(item)) or name, lname = string.lower(name),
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
    name = item and (qcolor(item.name, item.quality) .. originTag(item)) or name, lname = string.lower(name),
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
                     ends = { 5, "|cff88ccffends|r" }, objective = { 2, "|cffff8060objective|r" } }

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
  -- the faction marker the Quests sidebar shows ("A" / "H"; "" for both sides), put before the zone
  -- where the row's own column isn't the side already
  entry.sideTag = SIDE_TAG[q.side] or ""
  if roleKey then
    entry.zone = q.zoneName or ""
    if entry.zone ~= "" then entry.zones[entry.zone] = true end
    entry.zoneSort = entry.zone
    if entry.sideTag ~= "" then entry.zone = entry.sideTag .. (entry.zone ~= "" and (" " .. entry.zone) or "") end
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
      e.name = it and (qcolor(it.name, it.quality) .. originTag(it)) or ("item " .. o.id)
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
      e.name = it and (qcolor(it.name, it.quality) .. originTag(it)) or ("item " .. id)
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
    e.zoneSort = e.zone
    if (e.sideTag or "") ~= "" then e.zone = e.sideTag .. (e.zone ~= "" and (" " .. e.zone) or "") end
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

-- (q.mine: only what you recorded, for My Data)
local function questRewardRows(q)
  local rows = {}
  for i, r in ipairs(q.rewards) do
    local it = DB.GetItem(r.id)
    rows[#rows + 1] = { id = r.id, isReward = true, item = it, order = i, zones = {}, located = true, rankName = "",
      name = it and (qcolor(it.name, it.quality) .. originTag(it)) or ("item " .. r.id), lname = string.lower(it and it.name or ""),
      level = r.kind == "choice" and 2 or 1, levelText = r.kind == "choice" and "Choice" or "Reward",
      zone = "", chance = r.count, rightText = r.count > 0 and ("x" .. r.count) or "" } -- count 0: unknown (QuestieDB)
  end
  local xp, now = DB.QuestXP(q.id, ItemFilter.myLevel())
  if q.mine then xp, now = q.mine.x, q.mine.x end
  if xp then
    rows[#rows + 1] = { id = 0, isXP = true, xp = xp, xpNow = now, order = 80, zones = {}, located = true, rankName = "",
      name = "Experience" .. (now < xp and (" |cff888888(" .. now .. " at your level)|r") or ""),
      lname = "experience", level = 3, levelText = "XP", zone = "", chance = xp, rightText = tostring(xp) }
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
    ns.Theme.RowHighlight(b)
    b.left = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
    b.left:SetPoint("LEFT", 4, 0)
    b.left:SetPoint("RIGHT", b, "RIGHT", -nameOff, 0)
    b.left:SetJustifyH("LEFT")
    if b.left.SetWordWrap then b.left:SetWordWrap(false) end
    b.cells = {}
    for ci, c in ipairs(p.spec.cols) do
      local fs = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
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
    if i % 2 == 0 then ns.Theme.Stripe(b) end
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
  ns.Theme.Panel(p, 0.85)
  p.key, p.spec, p.data, p.rows, p.visible = key, spec, {}, {}, 0
  p.title = p:CreateFontString(nil, "ARTWORK", "WoogleFontNormal")
  p.title:SetPoint("TOPLEFT", 9, -7)
  p.title:SetText(spec.title)
  p.labels = {}
  local offs = panelColumnOffsets(spec)
  for ci, c in ipairs(spec.cols) do
    local fs = p:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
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
  ns.Theme.ScrollBar(p.scroll)
  p.scroll:SetPoint("TOPLEFT", 0, 0)
  p.scroll:SetPoint("BOTTOMRIGHT", -GRID_SCROLL_W, 0)
  p.scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, GRID_ROW_H, function() refreshPanel(p) end)
  end)
  p.empty = p.body:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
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
  if q.recordedRewards then
    if #rew == 0 then rew = { infoRow("No items or gold") } end
    P.rew.title:SetText("Rewards |cff33ccff(as you saw them)|r")
  elseif q.isNewInForever and #q.rewards == 0 then
    -- no open data has its items (what it does have, such as reputation, shows above)
    rew[#rew + 1] = infoRow("Items not in any open data yet: read the quest")
    rew[#rew + 1] = infoRow("at its giver and Woogle remembers them")
    P.rew.title:SetText("Rewards")
  elseif #rew == 0 then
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
  if state.view == "lists" then
    if state.list then ListView.rows(state.kind) end
    return
  end
  if VIEWS[state.view] then
    if VIEWS[state.view].selectedId() then VIEWS[state.view].rows(state.kind) end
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
    if UI.MINE_KINDS[state.kind] then UI.mineRows(state.kind, state.mob) return end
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
  elseif state.kind == "iset" then
    UI.setRows()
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
    if ok and f.nextOnly and e.isQuest and state.view ~= "quests" and not QuestLog.isNext(e.id, e.status) then ok = false end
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
      -- default view: farmable and located first, then chance, special mobs' weighted
      -- (DB.SortChance: everyday mobs before rares and one-spawn mobs)
      local fa, fb = a.farmable ~= false, b.farmable ~= false
      if fa ~= fb then return fa end
      if (a.located or false) ~= (b.located or false) then return a.located or false end
      local ea, eb = DB.SortChance(a.chance, a.special), DB.SortChance(b.chance, b.special)
      if ea ~= eb then
        if ea < eb then return not desc end
        return desc
      end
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
  ns.Theme.RowHighlight(b)
  b.left = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.left:SetPoint("LEFT", 4, 0)
  b.left:SetJustifyH("LEFT")
  if b.left.SetWordWrap then b.left:SetWordWrap(false) end
  b.lvl = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.lvl:SetJustifyH("LEFT")
  b.lvl:SetTextColor(0.8, 0.8, 0.8)
  b.req = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.req:SetJustifyH("LEFT")
  b.req:SetTextColor(0.8, 0.8, 0.8)
  b.req:Hide()
  b.mid = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.mid:SetJustifyH("LEFT")
  b.mid:SetTextColor(0.7, 0.7, 0.7)
  b.dist = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.dist:SetJustifyH("RIGHT")
  b.dist:SetTextColor(0.8, 0.8, 0.8)
  b.dist:Hide()
  b.right = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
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
  ns.Theme.ScrollBar(list.scroll)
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
    if i % 2 == 0 then ns.Theme.Stripe(r) end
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

-- The sidebar strips, by view (UI/FilterStrip.lua; made by UI.buildStrip)
UI.strips = {}

-- The view's filter strip shows above the results, which start where it ends.
local function layoutSidebar()
  for view, s in pairs(UI.strips) do s:SetShown(view == state.view) end
  local strip = UI.strips[state.view]
  local h = strip and strip.height() or 0
  frame.resultsPanel:ClearAllPoints()
  frame.resultsPanel:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L, -80 - h)
  frame.resultsPanel:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD_L, UI.SIDEBAR_BOTTOM)
end

-- The filters each view has besides its first ones, as saved (WoogleDB.ui.viewFilters[view][key];
-- only those that are on)
function UI.more(view)
  local ui = db().ui
  ui.viewFilters = ui.viewFilters or {}
  ui.viewFilters[view] = ui.viewFilters[view] or {}
  return ui.viewFilters[view]
end

-- The strip's "12 of 310 sources" line
local function refreshLootFilters()
  local strip = UI.strips.mobs
  if not strip then return end
  strip.refresh()
  local shown = #state.results
  strip.count:SetText(shown < state.lootTotal and string.format("%d of %d records", shown, state.lootTotal) or string.format("%d records", state.lootTotal))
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
    row.item, row.src, row.questId, row.npcId, row.zoneKey, row.listId, row.viewId = nil, nil, nil, nil, nil, nil, nil
    row.right:SetWidth(rightW)
    if r and VIEWS[state.view] then
      row.viewId = r.id
      VIEWS[state.view].resultRow(row, r)
      row:Show()
    elseif r and state.view == "npcs" then
      Npc.resultRow(row, r)
      row:Show()
    elseif r and state.view == "zones" then
      Zone.resultRow(row, r)
      row:Show()
    elseif r and state.view == "lists" then
      ListView.resultRow(row, r)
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
      -- ordered by experience: how much, at your level
      row.right:SetText(r.xp and (r.xp > 0 and (r.xp .. " XP") or "|cff888888? XP|r")
        or (q and SIDE_TAG[q.side] or "") .. " |cff888888" .. (q and q.zoneName or "") .. "|r")
      if state.quest and state.quest.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    elseif r and mobsView then
      row.src = r
      UI.mineResultRow(row, r)
      if state.mob and state.mob.kind == r.kind and state.mob.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    elseif r then
      local item = DB.GetItem(r.id)
      row.item = item
      row.left:SetText(qcolor(item.name, item.quality) .. originTag(item))
      row.right:SetText(ItemFilter.browsing() and ItemFilter.rightText(item) or itemTag(item))
      if state.item and state.item.id == item.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    else
      row:Hide()
    end
  end
  if questsView then
    local log, typed, f = state.questFilter.scope == "log", frame.search:GetText() ~= "", state.questFilter
    frame.resultsEmpty:SetText(not log and (typed and "No quest matches."
        or QuestLog.browsing() and "No quest for you matches these filters." or "Type a quest name or id, or open Filters to list what you can pick up now, or by kind, zone, level or reward.")
      or QuestLog.total == 0 and "Your quest log is empty. Untick In my quest log to search every quest."
      or (typed and f.zone == "" and f.status == "all") and "No quest in your log matches. Untick In my quest log to search every quest."
      or "No quest in your log matches these filters.")
    frame.resultsEmpty:SetShown(total == 0)
    QuestLog.refreshFilters()
  elseif mobsView then
    local R = recorder()
    local none = not R or #ns.MyData.Entries() == 0
    frame.resultsEmpty:SetText(none and "Nothing recorded yet. Loot mobs, fish or open a vendor and they appear here."
      or (state.query ~= "" and "Nothing you recorded matches." or "Nothing recorded matches these filters."))
    refreshLootFilters()
    frame.resultsEmpty:SetShown(total == 0)
  elseif VIEWS[state.view] then
    frame.resultsEmpty:SetText(VIEWS[state.view].emptyText())
    frame.resultsEmpty:SetShown(total == 0)
    VIEWS[state.view].refreshFilters()
  elseif state.view == "zones" then
    frame.resultsEmpty:SetText("No zone matches.")
    frame.resultsEmpty:SetShown(total == 0)
    Zone.refreshFilters()
  elseif state.view == "lists" then
    frame.resultsEmpty:SetText(#ns.Lists.All() == 0
      and "No lists yet. Click New list above, or right-click an item, quest or NPC anywhere in Woogle and pick Add to list."
      or "No list matches.")
    frame.resultsEmpty:SetShown(total == 0)
    ListView.refreshFilters()
  elseif state.view == "npcs" then
    frame.resultsEmpty:SetText((state.query == "" and not Npc.browsing())
      and "Type an NPC's name or title, or open Filters to list the nearest vendors, trainers, rares and more."
      or "No NPC matches.")
    frame.resultsEmpty:SetShown(total == 0)
    Npc.refreshFilters()
  else
    local browsing = ItemFilter.browsing()
    frame.resultsEmpty:SetText(browsing and "No item with a known source matches these filters." or "No items match.")
    frame.resultsEmpty:SetShown(total == 0 and (frame.search:GetText() ~= "" or browsing))
    ItemFilter.refresh()
  end
  ListView.updateHeaderButton()
  GraphView.update()
end

-- Column widths some tabs need wider than COL's (a long standing, a price in items or currency);
-- COL is changed in place for that tab and set back for the others.
UI.COL_BASE = { chance = COL.chance, zone = COL.zone, level = COL.level, req = COL.req, dist = COL.dist }
UI.COL_MODE = { rrewards = { level = 64, chance = 150 } }
local function setOptionalColumns(req, dist, m)
  local widths, changed = UI.COL_MODE[m or ""] or {}, false
  for k, base in pairs(UI.COL_BASE) do
    local w = widths[k] or base
    if COL[k] ~= w then COL[k], changed = w, true end
  end
  if not changed and req == reqColumnShown and dist == distColumnShown then return end
  reqColumnShown, distColumnShown = req, dist
  for _, row in ipairs(frame.sources.rows) do layoutSourceColumns(row) end
  if frame.layoutHeaders then frame.layoutHeaders() end
end

local function updateSortArrows()
  local sort = currentSort()
  local labels = COLUMN_LABELS[mode()]
  setOptionalColumns(labels.req ~= nil, labels.dist ~= nil, mode())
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

-- A thin bar under a row's chance, as long as its share of the list's best chance, in the rate's
-- colour (yours, pooled with other players, else the theme's accent).
function UI.barChance(e)
  if e.rightText or e.isRecipe or type(e.chance) ~= "number" or e.chance <= 0 then return nil end
  return e.chance
end
function UI.chanceBar(row, e, top)
  local chance = e and UI.barChance(e)
  if not chance or top <= 0 then
    if row.bar then row.bar:Hide() row.barBack:Hide() end
    return
  end
  local w = COL.chance - 6
  if not row.bar then
    row.barBack = row:CreateTexture(nil, "BORDER")
    row.barBack:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -4, 2)
    row.barBack:SetHeight(2)
    row.barBack:SetColorTexture(1, 1, 1, 0.1)
    row.bar = row:CreateTexture(nil, "ARTWORK")
    row.bar:SetPoint("LEFT", row.barBack, "LEFT", 0, 0)
    row.bar:SetHeight(2)
  end
  row.barBack:SetWidth(w)
  row.bar:SetWidth(math.max(1, w * math.min(1, chance / top)))
  local a = ns.Theme.current and ns.Theme.current.accent or { 1, 0.82, 0 }
  if e.fromRecord or e.isLoot then row.bar:SetColorTexture(0.2, 0.8, 1, 0.8)
  elseif e.fromCommunity then row.bar:SetColorTexture(0.25, 0.88, 0.82, 0.8)
  else row.bar:SetColorTexture(a[1], a[2], a[3], 0.6) end
  row.barBack:Show()
  row.bar:Show()
end

local function refreshSources()
  local list = frame.sources
  local top = 0 -- the list's best chance (the bars' full length)
  for _, e in ipairs(state.sources) do top = math.max(top, UI.barChance(e) or 0) end
  local total = #state.sources
  local srcRows = mode() == "src" -- drop lists: one-spawn mobs say so
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  for i = 1, list.visible do
    local row = list.rows[i]
    local e = state.sources[i + offset]
    if e then
      row.entry = e
      local rank = e.rankName ~= "" and (" |cffff8800" .. e.rankName .. "|r") or ""
      local friendly = e.farmable == false and " |cff888888(friendly)|r" or ""
      -- why a high chance sorts low: a mob with one or two spawn points (rares say Rare already)
      -- (drop lists only: trainers and vendors mostly have one spawn too)
      local few = (srcRows and e.special and e.spawnPoints and e.rankName ~= "Rare" and e.rankName ~= "Rare Elite")
        and (" |cff888888(" .. e.spawnPoints .. (e.spawnPoints == 1 and " spawn" or " spawns") .. ")|r") or ""
      row.left:SetText(e.name .. rank .. few .. friendly)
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
      UI.chanceBar(row, e, top)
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
      note = "Click a mob or object to open it, an item to look it up, a quest to open it; right-click a mob or object for the map."
    end
  elseif state.view == "npcs" then
    if state.npc then note = Npc.note(filtered) end
  elseif state.view == "zones" then
    if state.zone then note = Zone.note(filtered) end
  elseif state.view == "lists" then
    if state.list then note = ListView.note(filtered) end
  elseif VIEWS[state.view] then
    if VIEWS[state.view].selectedId() then note = VIEWS[state.view].note(filtered) end
  elseif state.view == "mobs" then
    if state.mob then
      if UI.MINE_KINDS[state.kind] then note = UI.mineNote(state.kind, #state.all, filtered)
      elseif #state.all == 0 then
        note = state.mob.kind == "npc" and "You have seen it, but not looted it or bought from it." or "Nothing recorded of this kind."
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
      note = string.format("%d vendors%s%s. Click a row to open the vendor in NPCs; right-click for the map.%s%s", #state.all, filtered,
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
    elseif mode() == "iset" then
      local set = state.set or {}
      note = string.format("%s: %d pieces, %d yours (bags, bank and worn). Bonuses in green are on. Click a piece to look it up.",
        set.name or "Set", set.items and #set.items or 0, state.setOwned or 0)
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
        counts ~= "" and counts or " Sort by Dist for the nearest. Click a mob to open it in NPCs; right-click for the map.", legend(state.all, "loot"))
    else
      note = string.format("%d sources%s%s. Click a mob or object to open it in NPCs or Objects; right-click for the map.%s", #state.all, filtered,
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
  -- every quest list (a zone's, an item's, an NPC's): "Only next in chain"
  local nextCb = frame.nextOnly
  nextCb:SetShown(state.kind == "zquests" or state.kind == "lquests" or (state.kind == "quests" and state.view ~= "quests"))
  nextCb:SetChecked(state.filter.nextOnly)
  nextCb:ClearAllPoints()
  nextCb:SetPoint("LEFT", state.kind == "zquests" and frame.hideOtherSide.label or frame.nameFilter, "RIGHT", 10, 0)
  local questsView = state.view == "quests"
  frame.nameFilter:SetShown(not questsView)
  local graph = GraphView.on()
  frame.questText:SetShown(questsView and state.quest ~= nil and state.quest.text ~= nil and not graph)
  frame.sourcesPanel:SetShown(not questsView)
  frame.questGrid:SetShown(questsView and state.quest ~= nil and not graph)
  if frame.questGraph then frame.questGraph:SetShown(questsView and state.quest ~= nil and graph) end
  frame.nameFilter:ClearAllPoints()
  if itemsView and not itemList then
    frame.nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  else
    frame.nameFilter:SetPoint("LEFT", frame.filterRow, "LEFT", 6, 0)
  end
  UI.showEmpty(not frame.header:IsShown())
end

local function selectKind(kind)
  state.kind = kind
  state.kinds[state.view] = kind
  for _, tab in ipairs(frame.tabs) do
    tab:SetActive(tab.kind == kind)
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
    or (kind == "de" and item.hasDisenchant) or (kind == "defrom" and item.hasDisenchantedFrom) or (kind == "iset" and item.itemSet ~= nil) or false
end

local function mobKindHasData(mob, kind)
  local R = recorder()
  if not R or not mob then return false end
  if mob.kind == "item" or mob.kind == "quest" or UI.MINE_KINDS[kind] then return UI.mineHas(mob, kind) end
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
      or (state.view == "zones" and k.zoneLabel) or (state.view == "lists" and k.listLabel)
      or (VIEWS[state.view] and k[VIEWS[state.view].LABEL]) or nil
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
  if SearchView.shown then return { view = "all", query = ns.SearchPage.Query() } end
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
  if state.view == "lists" then
    if not state.list then return nil end
    return { view = "lists", id = state.list.id, kind = state.kind, query = state.query }
  end
  if VIEWS[state.view] then
    local id = VIEWS[state.view].selectedId()
    if not id then return nil end
    return { view = state.view, id = id, kind = state.kind, query = state.query }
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
  frame.header.name:SetText(qcolor(item.name, item.quality) .. originTag(item, true))
  local rep = DB.GetItemRep(id) -- a reputation reward: the standing it needs
  frame.header.info:SetText(string.format("ilvl %d  |cff888888id %d|r", item.itemLevel or 0, id)
    .. (item.eventName and ("  ·  |cff" .. EVENT_HEX .. item.eventName .. " only|r") or "")
    .. (rep and ("  ·  needs |cff" .. (Rep.HEX[rep.rank + 1] or "ffffff") .. rep.rankName .. "|r with " .. rep.factionName) or ""))
  selectKind(layoutTabs(function(k) return kindHasData(item, k) end, state.kind))
  refreshResults()
end

-- Show a looted mob/object (My Data view).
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
  if kind == "item" or kind == "quest" then
    UI.mineHeader(kind, id)
    local mob = state.mob
    selectKind(layoutTabs(function(k) return mobKindHasData(mob, k) end, state.kind))
    refreshResults()
    return
  end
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
  if kind == "npc" then UI.mineSeen(parts, "n", id, last) end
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
  if #q.raceNames > 0 then parts[#parts + 1] = table.concat(q.raceNames, "/") end
  if #q.classNames > 0 then parts[#parts + 1] = table.concat(q.classNames, "/") end
  if q.skill then parts[#parts + 1] = q.skill.name .. " " .. q.skill.value end
  if q.eventName then parts[#parts + 1] = "|cff" .. EVENT_HEX .. q.eventName .. "|r" end
  local status = questStatus(q.id)
  if status == "done" then parts[#parts + 1] = "|cff33ff99completed|r"
  elseif status == "ready" then parts[#parts + 1] = "|cff33ff99ready to turn in|r"
  elseif status == "active" then parts[#parts + 1] = "|cffffd100in your log|r" end
  local chain = DB.ChainLabel(q.id)
  if chain then parts[#parts + 1] = "|cffd0b070" .. chain .. " in chain|r" end
  local onMap = #q.starts.npcs + #q.starts.objects + #q.ends.npcs + #q.ends.objects + #q.objectives > 0
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. (onMap and "  |cff888888click: map (start, objectives, turn-in)|r" or ""))
  frame.questText:SetText(q.text or "")
  frame.questText:SetShown(q.text ~= nil and not GraphView.on())
  layoutTabs(function() return false end)
  selectKind("qdetail")
  renderQuestGrid(q)
  GraphView.render()
  refreshResults()
end

local function setSearchText(text)
  frame.restoring = true
  frame.search:SetText(text or "")
  frame.restoring = false
end

-- One test out of several (nil: none)
function UI.allOf(tests)
  if #tests < 2 then return tests[1] end
  return function(x)
    for i = 1, #tests do if not tests[i](x) then return false end end
    return true
  end
end
-- A test on ids for a Place filter: "here" (the zone or dungeon you are in), "inside" (dungeons and
-- raids), "outside"; nil for "any". ids(key): a zone's ids; placeOf(id): DB.NpcPlace / DB.ObjectPlace.
UI.PLACES = { { "any", "Anywhere" }, { "here", "My zone" }, { "inside", "Dungeons & raids" }, { "outside", "Open world" } }
function UI.placeTest(place, ids, placeOf)
  if place == "here" then
    local set, key = {}, DB.CurrentZoneKey()
    for _, id in ipairs(key and ids(key) or {}) do set[id] = true end
    return function(id) return set[id] == true end
  end
  if place == "inside" then return function(id) local _, inside = placeOf(id) return inside end end
  if place == "outside" then return function(id) return (placeOf(id)) end end
end

-- My Data's minimum corpses
UI.LOOT_MIN = { { 0, "Any number" }, { 5, "5 or more" }, { 10, "10 or more" }, { 25, "25 or more" }, { 50, "50 or more" } }

-- My Data's "My zone": a test on its entries. By the data, or where you looted it yourself; an item
-- by where you got it.
function UI.mineHere()
  local key, R = DB.CurrentZoneKey(), recorder()
  if not key or not R then return function() return false end end
  local npcs, objects, quests = UI.placeTest("here", DB.ZoneNpcs), UI.placeTest("here", DB.ZoneObjects), UI.placeTest("here", DB.ZoneQuests)
  local function here(kind, id)
    if kind == "fish" then return id == key end
    if kind == "quest" then return quests(id) end
    local pos = R.GetPositions(id, kind == "obj")
    return (kind == "obj" and objects or npcs)(id) or (pos ~= nil and pos[key] ~= nil)
  end
  return function(e)
    if e.kind ~= "item" then return here(e.kind, e.id) end
    for _, s in ipairs(R.ItemSources(e.id)) do if here(s.kind, s.id) then return true end end
    for _, v in ipairs(R.GetVendorsOf(e.id) or {}) do if here("npc", v.id) then return true end end
    return false
  end
end

-- My Data results (Core/MyData.lua). Sets state.lootTotal to how many there are before the filters.
local function mobSearch(text)
  local l, m = state.loot, UI.more("mobs")
  local list, total = ns.MyData.Search(text, { kind = l.kind, within = l.within, min = l.minCorpses, sort = l.sort, new = m.new,
                                               here = m.here and UI.mineHere() or nil, now = now() })
  state.lootTotal = total
  return list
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

QuestLog.STATUS = { { "all", "Any status" }, { "ready", "Ready to turn in" }, { "active", "In progress" } }
QuestLog.FACTIONS = { { "any", "Any reputation" } } -- and every faction quests give reputation with (DB.QuestFactions, when first shown)
QuestLog.ORDERS = { { "level", "Lowest level first" }, { "xp", "Most XP first" } }
QuestLog.KINDS = { { "any", "Any kind" }, { "class", "My class quests" }, { "dungeon", "Dungeon" }, { "raid", "Raid" },
                   { "group", "Group" }, { "repeatable", "Repeatable" } }
QuestLog.zones = { { "", "All zones" } } -- refilled from the log's groups (the dropdown reads it when opened)
QuestLog.total, QuestLog.shown = 0, 0
-- how the log is grouped: the game's own headers, or where each quest takes you (DB.QuestZones)
QuestLog.GROUPS = { { "log", "Log headers" }, { "end", "Turn-in zone" }, { "objective", "Objective zone" } }
QuestLog.OTHER = "Other quests"

-- The log's quests in groups: { { name, quests = { entry, ... } }, ... }. "log": the log's own
-- headers, in log order. "end" / "objective": the zones DB.QuestZones gives (a quest with
-- objectives in two zones is in both), the zone you are in first, then by name, and quests the
-- data doesn't place last. Quests keep log order within a group.
function QuestLog.groups(all, by)
  local out, byName = {}, {}
  local function put(name, e)
    local g = byName[name]
    if not g then g = { name = name, quests = {} } byName[name] = g out[#out + 1] = g end
    g.quests[#g.quests + 1] = e
  end
  if by ~= "end" and by ~= "objective" then
    for _, e in ipairs(all) do put(e.zone or QuestLog.OTHER, e) end
    return out
  end
  for _, e in ipairs(all) do
    local seen = {}
    for _, key in ipairs(DB.QuestZones(e.id, by)) do
      local z = DB.GetZone(key)
      if z and not seen[z.name] then seen[z.name] = true put(z.name, e) end
    end
    if not next(seen) then put(QuestLog.OTHER, e) end
  end
  local here = DB.GetZone(DB.CurrentZoneKey())
  here = here and here.name
  local function rank(g) return g.name == here and 0 or g.name == QuestLog.OTHER and 2 or 1 end
  table.sort(out, function(a, b)
    if rank(a) ~= rank(b) then return rank(a) < rank(b) end
    return a.name < b.name
  end)
  return out
end

-- The quest log filtered by the sidebar (zone, status) and the search text (every word in the
-- name, or the quest id): each group's header ({ header = zone }) followed by its quests
-- ({ id, name, score = 1, inLog = true }); see QuestLog.groups. QuestLog.shown counts each quest once.
function QuestLog.search(text)
  local f = state.questFilter
  local all = QuestLog.read()
  local groups = QuestLog.groups(all, f.group)
  local zones, seen = QuestLog.zones, {}
  for i = #zones, 2, -1 do zones[i] = nil end
  for _, g in ipairs(groups) do seen[g.name] = true zones[#zones + 1] = { g.name, g.name } end
  if f.zone ~= "" and not seen[f.zone] then f.zone = "" end -- that zone's quests are gone
  local words = {}
  for w in string.lower(text or ""):gmatch("%S+") do words[#words + 1] = w end
  local out, counted, shown = {}, {}, 0
  for _, g in ipairs(groups) do
    local headed = false
    for _, e in ipairs((f.zone == "" or g.name == f.zone) and g.quests or {}) do
      local ok = f.status == "all" or questStatus(e.id) == f.status
      if ok then
        local lname = string.lower(e.name)
        for _, w in ipairs(words) do
          if not lname:find(w, 1, true) and tostring(e.id) ~= w then ok = false break end
        end
      end
      if ok then
        if not headed then out[#out + 1] = { header = g.name } headed = true end
        out[#out + 1] = { id = e.id, name = e.name, score = 1, inLog = true }
        if not counted[e.id] then counted[e.id] = true shown = shown + 1 end
      end
    end
  end
  QuestLog.total, QuestLog.shown = #all, shown
  return out
end

-- your race id, or nil when the client doesn't say
function QuestLog.myRace()
  if not UnitRace then return nil end
  local _, _, id = UnitRace("player")
  if type(issecretvalue) == "function" and issecretvalue(id) then return nil end
  return type(id) == "number" and id or nil
end
-- All quests: the sidebar's filters as DB.FilterQuests takes them, or nil when none is on
function QuestLog.spec()
  local f, m = state.questFilter, UI.more("quests")
  local classId, level = Spell.myClass(), ItemFilter.myLevel()
  local spec = { kind = f.kind ~= "any" and f.kind or nil, classId = classId, new = m.new, rep = m.rep,
                 level = m.myLevel and level or nil }
  if m.reward then spec.reward = { slot = m.reward ~= "gear" and m.reward or nil, classId = classId, level = level } end
  if m.available then
    local skills = DB.MySkills()
    spec.available = { level = level, classId = classId, side = Rep.mySide(), status = questStatus,
                       skill = skills and function(line) return skills[line] or 0 end,
                       race = QuestLog.myRace(), rep = DB.FactionPoints, knows = DB.IsSpellKnown }
  end
  if m.here then
    spec.ids = {}
    local key = DB.CurrentZoneKey()
    for _, id in ipairs(key and DB.ZoneQuests(key) or {}) do spec.ids[id] = true end
  end
  return (spec.kind or spec.new or spec.level or spec.ids or spec.rep or spec.reward or spec.available) and spec or nil
end
-- With no name typed, any filter but New lists every quest that passes
function QuestLog.browsing()
  local m = UI.more("quests")
  return state.questFilter.kind ~= "any" or m.here or m.myLevel or m.available or m.reward ~= nil or m.rep ~= nil or false
end
-- What you can pick up now, the zone you are in first, under a heading each
function QuestLog.byZone(found)
  local key = DB.CurrentZoneKey()
  local z = key and DB.GetZone(key)
  if not z or #found == 0 then return found end
  local here, near, far = {}, {}, {}
  for _, id in ipairs(DB.ZoneQuests(key)) do here[id] = true end
  for _, r in ipairs(found) do local l = here[r.id] and near or far l[#l + 1] = r end
  if #near == 0 or #far == 0 then return found end
  local out = { { header = "In " .. z.name } }
  for _, r in ipairs(near) do out[#out + 1] = r end
  out[#out + 1] = { header = "Elsewhere" }
  for _, r in ipairs(far) do out[#out + 1] = r end
  return out
end

-- Quests for the sidebar: your quest log (filtered), or every quest matching the text.
local function questSearch(text)
  if state.questFilter.scope == "log" then return QuestLog.search(text) end
  local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
  local spec, hideDone = QuestLog.spec(), state.filter.hideDone
  local blank = (text or ""):match("^%s*$") ~= nil
  local found
  if blank then
    -- no name: every quest that passes, for your faction, lowest level first
    if not spec or not QuestLog.browsing() then return {} end
    found = DB.FilterQuests(spec, faction == "Alliance" and 1 or faction == "Horde" and 2 or nil)
  else
    found = Search.FindQuests(text, (spec or hideDone) and 1000 or 60, faction)
  end
  if hideDone or (spec and not blank) then
    local kept, max = {}, blank and math.huge or 60
    -- (an exact name or id always shows, as with Only next in chain)
    for _, r in ipairs(found) do
      if #kept < max and ((r.score or 0) >= 3
        or (blank or not spec or DB.QuestMatches(r.id, spec)) and not (hideDone and questStatus(r.id) == "done")) then kept[#kept + 1] = r end
    end
    found = kept
  end
  if state.filter.nextOnly then
    -- only the next step of each chain; an exact name or id (/woogle quest, a click to look up) always shows
    local out = {}
    for _, r in ipairs(found) do
      if (r.score or 0) >= 3 or QuestLog.isNext(r.id) then out[#out + 1] = r end
    end
    found = out
  end
  if blank and UI.more("quests").order == "xp" then
    local level = ItemFilter.myLevel()
    for _, r in ipairs(found) do local _, now = DB.QuestXP(r.id, level) r.xp = now or 0 end
    table.sort(found, function(a, b)
      if a.xp ~= b.xp then return a.xp > b.xp end
      if a.name ~= b.name then return a.name < b.name end
      return a.id < b.id
    end)
  end
  return blank and spec.available and QuestLog.byZone(found) or found
end

local VIEW_HINT = { items = "Item name, link or id", mobs = "Mob, node, vendor or zone", quests = "Quest name or id", npcs = "NPC name or title", zones = "Zone or dungeon name", lists = "List name",
                    objects = "Chest, herb, vein or object", spells = "Spell or recipe name", factions = "Faction name",
                    events = "World event name" }

-- Switch between the Items, My Data and Quests views, keeping each view's search and selection.
local function setView(view)
  SearchView.hide() -- any view switch leaves the All page
  UI.HidePage() -- and What's new or Options
  if state.view == view then return end
  state.queries[state.view] = state.query
  state.kinds[state.view] = state.kind
  state.view = view
  state.query = state.queries[view] or ""
  state.kind = state.kinds[view] or "drops"
  state.filter.text = ""
  frame.nameFilter:SetText("")
  SearchView.highlight()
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
  elseif view == "lists" then
    state.results = ListView.search(state.query)
    local id = ListView.defaultId()
    if id then ListView.select(id, true) else clearSelectionDisplay() refreshResults() end
  elseif VIEWS[view] then
    local V = VIEWS[view]
    state.results = V.search(state.query)
    if V.selectedId() then V.select(V.selectedId(), true) else clearSelectionDisplay() refreshResults() end
  else
    state.results = itemSearch(state.query)
    if state.item then selectItem(state.item.id, true) else clearSelectionDisplay() refreshResults() end
  end
end

local function goBack()
  local entry = table.remove(state.history)
  if not entry then return end
  if entry.view == "all" then SearchView.show(entry.query, true) return end
  SearchView.hide()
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
  elseif entry.view == "lists" then
    state.results = ListView.search(state.query)
    ListView.select(entry.id, true)
  elseif VIEWS[entry.view] then
    state.results = VIEWS[entry.view].search(state.query)
    VIEWS[entry.view].select(entry.id, true)
  else
    state.results = itemSearch(state.query)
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
  if state.view == "lists" then
    state.results = ListView.search(state.query)
    refreshResults()
    local first = state.results[1]
    if first and state.query ~= "" and (first.score == 3 or #state.results == 1) then ListView.select(first.id) end
    return
  end
  if VIEWS[state.view] then
    local V = VIEWS[state.view]
    state.results = V.search(state.query)
    refreshResults()
    -- one result, or one exact name, selects it (ranks of a spell share a name: pick from the list)
    local first, second = state.results[1], state.results[2]
    if first and state.query ~= "" and (#state.results == 1 or (first.score == 3 and not (second and second.score == 3))) then
      V.select(first.id)
    end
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
  state.results = itemSearch(state.query)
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
  state.results = itemSearch(state.query)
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
  for _, s in pairs(UI.strips) do s.layout(w) end
  frame.header:ClearAllPoints()
  frame.header:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L + w + GAP, -46)
  frame.header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD_R, -46)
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
  state.loot.minCorpses = tonumber(ui.lootMin) or 0
  state.loot.sort = ui.lootSort or state.loot.sort
  state.npcFilter = ui.npcFilter or state.npcFilter
  state.npcHideOther = ui.npcHideOther and true or false
  -- up to 0.14 rank and level were choices of the NPCs filter itself
  if ui.npcFilter == "elite" or ui.npcFilter == "rare" then
    UI.more("npcs").rank, state.npcFilter = ui.npcFilter, "all"
  elseif ui.npcFilter == "mylevel" then
    UI.more("npcs").myLevel, state.npcFilter = true, "all"
  end
  state.zoneFilter = ui.zoneFilter or state.zoneFilter
  state.filter.hideDone = ui.hideDone and true or false
  state.filter.nextOnly = ui.nextOnly and true or false
  state.questFilter.scope = ui.questScope or state.questFilter.scope
  state.questFilter.status = ui.questStatus or state.questFilter.status
  state.questFilter.group = ui.questGroup or state.questFilter.group
  state.questFilter.kind = ui.questKind or state.questFilter.kind
  for _, V in pairs(VIEWS) do V.filter = ui[V.PREF] or V.filter end
  ItemFilter.load(ui)
end

local function savePrefs()
  local ui = db().ui
  for m, prefix in pairs(SORT_PREFS) do ui[prefix .. "Key"], ui[prefix .. "Desc"] = state.sorts[m].key, state.sorts[m].desc end
  ui.hideFriendly = state.filter.hideFriendly
  ui.hideSoD = state.filter.hideSoD
  ui.hideOtherFaction = state.filter.hideOtherFaction
  ui.lootKind, ui.lootWithin, ui.lootSort = state.loot.kind, state.loot.within, state.loot.sort
  ui.lootMin = (state.loot.minCorpses or 0) > 0 and state.loot.minCorpses or nil
  ui.npcFilter = state.npcFilter
  ui.npcHideOther = state.npcHideOther or nil
  ui.zoneFilter, ui.hideDone = state.zoneFilter, state.filter.hideDone
  ui.nextOnly = state.filter.nextOnly
  ui.questScope, ui.questStatus, ui.questGroup = state.questFilter.scope, state.questFilter.status, state.questFilter.group
  ui.questKind = state.questFilter.kind
  for _, V in pairs(VIEWS) do ui[V.PREF] = V.filter end
  ItemFilter.save(ui)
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
    -- where to get the recipe item itself
    local where = DB.ItemSourceLines(r.teachItem, 4)
    for _, line in ipairs(where) do GameTooltip:AddLine("  " .. line, 0.75, 0.75, 0.75, true) end
    if #where == 0 then GameTooltip:AddLine("  no known source", 0.6, 0.6, 0.6) end
  elseif trainers > 0 then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Taught by " .. trainers .. (trainers == 1 and " trainer" or " trainers"), 0.9, 0.9, 0.9)
  elseif r.learnAt then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Learned from a trainer", 0.9, 0.9, 0.9)
  end
  if e.noHint then return end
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
      GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), DB.PointCount(pts) .. " spawn points", 1, 1, 1, 0.7, 0.7, 0.7)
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
  if #qs.objective > 0 then
    GameTooltip:AddLine((e.isObject and "Used in " or "Objective of ") .. #qs.objective .. (#qs.objective == 1 and " quest" or " quests"), 1, 0.5, 0.38)
  end
  if not e.isObject then
    local tr = DB.GetTrainer(e.id)
    if tr then GameTooltip:AddLine(tr.label .. (tr.noList and "" or (": " .. #tr.spells .. " spells")), 1, 0.82, 0) end
  end
  if e.inNpcView then GameTooltip:AddLine("Click to open", 0.5, 0.8, 1) return end
  Npc.clickHint(e.isObject)
end

local function vendorTooltip(e)
  local v = e.vendor
  local ent = DB.GetNpc(e.id)
  if not ent then return end
  GameTooltip:SetText(ent.name, 1, 0.82, 0)
  if ent.subName and ent.subName ~= "" then GameTooltip:AddLine("<" .. ent.subName .. ">", 0.8, 0.8, 0.8) end
  if ent.spawns then
    for uiMap, pts in pairs(ent.spawns) do
      local n = DB.PointCount(pts)
      GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), n .. (n == 1 and " spot" or " spots"), 1, 1, 1, 0.7, 0.7, 0.7)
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
  local rep = not v.requirement and state.item and DB.GetItemRep(state.item.id)
  if rep then GameTooltip:AddLine("Requires " .. rep.rankName .. " with " .. rep.factionName, 1, 0.5, 0.25, true) end
  if v.otherFaction then GameTooltip:AddLine("Friendly to the other faction only", 1, 0.33, 0.33) end
  if v.seenAt and v.seenAt > 0 and date then
    if v.fromPeer then GameTooltip:AddLine((v.paidBy or "Another player") .. " saw it for sale here on " .. date("%Y-%m-%d", v.seenAt), 0.25, 0.88, 0.82)
    else GameTooltip:AddLine("You saw it for sale here on " .. date("%Y-%m-%d", v.seenAt), 0.2, 0.8, 1) end
  end
  if v.recordedOnly then GameTooltip:AddLine("Not in the bundled data: seen when you visited", 0.6, 0.6, 0.6) end
  if ent.recordedSpawns then GameTooltip:AddLine("Location from where you met it", 0.6, 0.6, 0.6) end
  Npc.clickHint(false)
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
  if #q.raceNames > 0 then GameTooltip:AddLine("Only for: " .. table.concat(q.raceNames, ", "), 0.8, 0.8, 0.8, true) end
  local xp, now = DB.QuestXP(questId, ItemFilter.myLevel())
  if xp then GameTooltip:AddLine(xp .. " experience" .. (now < xp and (" (" .. now .. " at your level)") or ""), 0.8, 0.8, 0.8) end
  if q.text then GameTooltip:AddLine(q.text, 1, 1, 1, true) end
  GameTooltip:AddLine("Click to open the quest", 0.5, 0.8, 1)
end

---------------------------------------------------------------- frame construction
local function makeZoneDropdown(parent)
  if DropdownButtonMixin and CreateFrame then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      dd:SetWidth(170)
      ns.Theme.Dropdown(dd)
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
  local b = ns.Theme.Button(parent)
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
      ns.Theme.Dropdown(dd)
      dd:SetupMenu(function(_, root)
        if #choices > 20 and root.SetScrollMode then root:SetScrollMode(400) end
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
  local b = ns.Theme.Button(parent)
  b:SetHeight(22)
  b.Refresh = function(self) self:SetText(labelOf(choices, get())) end
  b:SetScript("OnClick", function()
    local idx = 1
    for i, c in ipairs(choices) do if c[1] == get() then idx = i end end
    set(choices[idx % #choices + 1][1])
  end)
  return b
end

-- A view's sidebar strip (UI/FilterStrip.lua): o = its filters, tip, and what else FilterStrip.New
-- takes. Folded or not is remembered per view (WoogleDB.ui.filtersOpen).
function UI.buildStrip(view, o)
  o.parent, o.x, o.y, o.width = frame, PAD_L, -80, SIDEBAR_W
  o.dropdown, o.check = makeChoiceDropdown, ItemFilter.check
  o.isOpen = function() local t = db().ui.filtersOpen return t ~= nil and t[view] or false end
  o.setOpen = function(on)
    local ui = db().ui
    ui.filtersOpen = ui.filtersOpen or {}
    ui.filtersOpen[view] = on or nil
  end
  o.resized = function() if state.view == view then layoutSidebar() end end
  local s = ns.FilterStrip.New(o)
  UI.strips[view] = s
  return s
end
-- A filter kept in UI.more(view)[key]: a dropdown (its first choice is "off") or a checkbox
function UI.choice(view, key, choices)
  local default = choices[1][1]
  return { key = key, type = "choice", choices = choices, default = default,
           get = function() local v = UI.more(view)[key] if v == nil then return default end return v end,
           set = function(v) if v == default then v = nil end UI.more(view)[key] = v end }
end
function UI.checkFilter(view, key, label, tip)
  return { key = key, type = "check", label = label, tip = tip,
           get = function() return UI.more(view)[key] or false end,
           set = function(v) UI.more(view)[key] = v or nil end }
end
-- The filters changed: save, search again with the same text, from the top of the list
function UI.searchAgain(search)
  savePrefs()
  state.results = search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  refreshResults()
end

-- What My Data's minimum means
function UI.lootMinTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText("How often you looted it", 1, 1, 1)
  GameTooltip:AddLine("Hide sources you looted (skinned, picked, opened or fished) fewer times than this: their rates are too thin to trust. Your own rate replaces Classic's from "
    .. (recorder() and recorder().MIN_SAMPLES or 10) .. ". Vendors have none and are hidden too.", 0.8, 0.8, 0.8, true)
  GameTooltip:Show()
end
local function buildLootFilters()
  local l = state.loot
  local function of(key, field, default, choices)
    return { key = key, type = "choice", choices = choices, default = default,
             get = function() return l[field] or default end, set = function(v) l[field] = v end }
  end
  local min, sort = of("min", "minCorpses", 0, UI.LOOT_MIN), of("sort", "sort", "recent", LOOT_SORTS)
  min.label = function() return "Looted " .. labelOf(UI.LOOT_MIN, l.minCorpses or 0) end
  sort.arrange = true
  local lf = UI.buildStrip("mobs", {
    count = true, apply = function() UI.searchAgain(mobSearch) end,
    tip = "What kind of thing, when you last came across it, how often you got it, whether it is in your zone or new to Woogle; and the order of the list. All activity is everything, with what you came across last at the top.",
    filters = {
      of("kind", "kind", "all", ns.MyData.TYPES), of("within", "within", 0, LOOT_WITHIN), min, sort,
      UI.checkFilter("mobs", "here", "My zone", "Only what is in the zone or dungeon you are in."),
      UI.checkFilter("mobs", "new", "Not in Woogle's data", "Only what you discovered: NPCs, items, objects and quests that Woogle's own data doesn't have."),
    },
  })
  lf.min:HookScript("OnEnter", UI.lootMinTooltip)
  lf.min:HookScript("OnLeave", GameTooltip_Hide)
  frame.lootFilters = lf
end

-- New loot since the lists were built: My Data rebuilds its results and the selected source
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
-- The sidebar filter; "trainer:<kind code>" (NPC field 13) is one kind of trainer (Trainers submenu)
Npc.FILTERS = { { "all", "All NPCs" }, { "vendor", "Vendors" }, { "trainer", "Trainers" }, { "quest", "Quest givers" },
  { "flight", "Flight masters" }, { "inn", "Innkeepers" }, { "repair", "Repairs" }, { "bank", "Bankers" },
  { "auction", "Auctioneers" }, { "stable", "Stable masters" }, { "spirit", "Spirit healers" }, { "battle", "Battlemasters" } }
Npc.RANKS = { { "any", "Any rank" }, { "elite", "Elites" }, { "rare", "Rares" }, { "boss", "Bosses" } }
Npc.PRED = { vendor = DB.IsVendor, trainer = DB.IsTrainer, quest = DB.IsQuestGiver, elite = DB.IsElite, rare = DB.IsRare, boss = DB.IsBoss }
for _, s in ipairs(DB.SERVICES) do Npc.PRED[s.key] = function(id) return DB.HasService(id, s.key) end end
-- The filters as one test on an NPC id (nil: every NPC). The cheap tests run first.
function Npc.pred()
  local f, m, tests = state.npcFilter or "all", UI.more("npcs"), {}
  local code = f:match("^trainer:(.+)$")
  if m.rank then tests[1] = Npc.PRED[m.rank] end
  if m.new then tests[#tests + 1] = DB.IsNewNpc end
  if m.myLevel then
    local lvl = ItemFilter.myLevel()
    tests[#tests + 1] = function(id) return DB.IsMobForLevel(id, lvl) end
  end
  if m.place then tests[#tests + 1] = UI.placeTest(m.place, DB.ZoneNpcs, DB.NpcPlace) end
  if code then tests[#tests + 1] = function(id) return DB.TrainerKindOf(id) == code end
  elseif Npc.PRED[f] then tests[#tests + 1] = Npc.PRED[f] end
  return UI.allOf(tests)
end
-- With no name typed, a role, a rank, your level or a place (but the open world: most of them) lists
-- every NPC that passes; New and My faction only narrow a list
function Npc.browsing()
  local m = UI.more("npcs")
  return (state.npcFilter or "all") ~= "all" or m.rank ~= nil or m.myLevel or (m.place ~= nil and m.place ~= "outside") or false
end
function Npc.filterLabel()
  local code = (state.npcFilter or ""):match("^trainer:(.+)$")
  if code then local _, label = DB.TrainerKindInfo(code) return label .. "s" end
  return labelOf(Npc.FILTERS, state.npcFilter)
end
-- The filter dropdown: the choices, with Trainers a submenu (all trainers, then each class and
-- profession); without the client's menu a button that cycles through them all
function Npc.filterDropdown(parent, get, set)
  local flat, kinds = {}, DB.TrainerKinds()
  for _, c in ipairs(Npc.FILTERS) do
    flat[#flat + 1] = c
    if c[1] == "trainer" then
      for _, k in ipairs(kinds) do flat[#flat + 1] = { "trainer:" .. k[1], k[2] .. "s" } end
    end
  end
  if DropdownButtonMixin then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      ns.Theme.Dropdown(dd)
      dd:SetupMenu(function(_, root)
        for _, c in ipairs(Npc.FILTERS) do
          if c[1] == "trainer" then
            local sub = root:CreateButton("Trainers")
            sub:CreateRadio("All trainers", function() return get() == "trainer" end, function() set("trainer") end)
            for _, k in ipairs(kinds) do
              local v = "trainer:" .. k[1]
              sub:CreateRadio(k[2] .. "s", function() return get() == v end, function() set(v) end)
            end
          else
            root:CreateRadio(c[2], function() return get() == c[1] end, function() set(c[1]) end)
          end
        end
      end)
      dd.Refresh = function(self)
        if self.SetDefaultText then self:SetDefaultText(Npc.filterLabel()) end
        if self.Update then self:Update() end
      end
      return dd
    end
  end
  return makeChoiceDropdown(parent, flat, get, set)
end
Npc.ICON_TRAINER = "Interface\\Icons\\INV_Misc_Book_09"
Npc.ICON_VENDOR = "Interface\\Icons\\INV_Misc_Coin_01"

local function isListQuery(q) return q == "" or q:find("^%s*trains:") ~= nil end

-- Results for the sidebar: a name search keeps its ranking; a list (a filter with no name, or the
-- trainers of a spell) reads your faction first, then nearest first.
function Npc.search(text)
  local q = text or ""
  local list = isListQuery(q)
  if q == "" and not Npc.browsing() then return {} end
  local results = Search.FindNpcs(q, not list and 100 or nil, Npc.pred())
  local from = playerPosition()
  for _, r in ipairs(results) do
    local n = DB.GetNpc(r.id)
    r.npc, r.other = n, n ~= nil and DB.IsOtherFaction(n)
    if from and n then r.dist, r.distMap = DB.DistanceTo(n, from) end
  end
  if state.npcHideOther then
    local kept = {}
    for _, r in ipairs(results) do if not r.other then kept[#kept + 1] = r end end
    results = kept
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
  row.left:SetText((n and n.name or r.name) .. originTag(n) .. rank .. sub .. other)
  row.right:SetText(r.dist and ((r.distMap == state.here and "" or "|cff999999") .. DB.FormatDistance(r.dist) .. (r.distMap == state.here and "" or "|r")) or "")
  if state.npc and state.npc.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

-- Everything shown for one NPC, built once per selection.
function Npc.load(id)
  state.npcData = { details = DB.GetMobDetails(id), drops = DB.GetNpcLoot(id, "drops"), skin = DB.GetNpcLoot(id, "skin"), pick = DB.GetNpcLoot(id, "pick"),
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
  if kind == "nabil" then return d.details ~= nil and (#d.details.spells + #d.details.immune + #d.details.schools) > 0 end
  if kind == "quests" then return #d.quests.starts + #d.quests.ends + #d.quests.objective > 0 end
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
  frame.header.name:SetText(n.name .. ((n.subName and n.subName ~= "") and ("  |cff888888<" .. n.subName .. ">|r") or "") .. originTag(n, true))
  local parts = {}
  if n.minLevel and n.minLevel > 0 then
    parts[#parts + 1] = "Lvl " .. (n.minLevel == n.maxLevel and n.minLevel or (n.minLevel .. "-" .. n.maxLevel))
  end
  if n.rankName and n.rankName ~= "" then parts[#parts + 1] = "|cffff8800" .. n.rankName .. "|r" end
  local md = state.npcData and state.npcData.details
  if md and md.typeName and md.type ~= 10 then parts[#parts + 1] = md.typeName end
  -- (open-world spawns only: inside an instance it's the reset that counts)
  if md and md.respawnMin and n.spawns and next(n.spawns) then parts[#parts + 1] = "respawns " .. DB.FormatRespawn(md.respawnMin, md.respawnMax) end
  parts[#parts + 1] = DB.DescribeLocation(n)
  local from = playerPosition()
  local dist = from and DB.DistanceTo(n, from)
  if dist then parts[#parts + 1] = DB.FormatDistance(dist) end
  if n.friendlyAlliance and n.friendlyHorde then parts[#parts + 1] = "friendly to both"
  elseif n.friendlyAlliance then parts[#parts + 1] = "|cff3399ffAlliance|r"
  elseif n.friendlyHorde then parts[#parts + 1] = "|cffff3333Horde|r" end
  if d.trainer then parts[#parts + 1] = "|cffffd100" .. d.trainer.label .. "|r" end
  local services = DB.NpcServices(n.id)
  if #services > 0 then parts[#parts + 1] = "|cff66ccff" .. table.concat(services, ", ") .. "|r" end
  if n.eventName then parts[#parts + 1] = "|cff" .. EVENT_HEX .. n.eventName .. "|r" end
  -- the reputation a kill gives or costs ("+5 Timbermaw Hold")
  for _, r in ipairs(DB.GetNpcRep(id)) do
    if DB.RepAppliesTo(r, Rep.mySide()) then parts[#parts + 1] = Rep.valueText(r.value) .. " " .. r.name end
  end
  -- your record of it (My Data): corpses looted and when
  local R, mine = recorder(), Npc.hasLoot(id)
  if mine then
    local looted, ago = R.GetLooted("drops", id), fmtAgo(R.LastUpdated("npc", id))
    parts[#parts + 1] = "|cff33ccff" .. (looted > 0 and ("you looted " .. looted) or "in My Data") .. (ago ~= "" and (", " .. ago) or "") .. "|r"
  end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map" .. (mine and "  ·  right-click: My Data" or "") .. "|r")
  selectKind(layoutTabs(Npc.hasKind, state.kind))
  refreshResults()
end

-- A spell a trainer teaches, as a list row.
function Npc.spellRow(s, order)
  local made = s.recipe and s.recipe.createdItem and DB.GetItem(s.recipe.createdItem)
  local name = (made and qcolor(s.name, made.quality) or s.name) .. ((s.rank and s.rank ~= "") and (" |cff888888(" .. s.rank .. ")|r") or "")
    .. Spell.tag(s.recipe)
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
  elseif kind == "nabil" then
    Npc.abilityRows(d.details)
  elseif kind == "trains" then
    for i, s in ipairs(d.trainer and d.trainer.spells or {}) do state.all[i] = Npc.spellRow(s, i) end
    local f = d.trainer and d.trainer.noList and Npc.spellFilterOf(d.trainer)
    if f then
      state.all[1] = { id = 0, isTrainerKind = true, spellFilter = f, order = 1, zones = {}, located = true, rankName = "",
        name = "|cffffd100Spells " .. d.trainer.label .. "s teach|r", lname = "", level = 0, levelText = "",
        zone = "", zoneSort = "", chance = -1, rightText = "|cff888888in Spells|r" }
    end
  elseif kind == "quests" then
    local n = 0
    for _, q in ipairs(d.quests.starts) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "starts") end
    for _, q in ipairs(d.quests.ends) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "ends") end
    -- quests that have you kill it (or count it for another kill: kill credit)
    for _, q in ipairs(d.quests.objective) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "objective") end
  end
end

-- The Spells view's filter for a trainer's kind ("prof:197", "class:8", "riding", "pet"), or nil
function Npc.spellFilterOf(t)
  if t.kind == "profession" and t.skillLine then return "prof:" .. t.skillLine end
  if t.kind == "class" and t.classId then return "class:" .. t.classId end
  if t.kind == "mount" then return "riding" end
  if t.kind == "pet" then return "pet" end
  return nil
end

-- The Abilities tab: what it's immune to, then the spells it casts (hover one for the game's tooltip)
function Npc.abilityRows(md)
  local function add(e) e.order = #state.all + 1 state.all[#state.all + 1] = e end
  if #md.immune > 0 then add(infoRow("Immune to: " .. table.concat(md.immune, ", "))) end
  if #md.schools > 0 then add(infoRow("Immune to " .. table.concat(md.schools, ", ") .. " damage")) end
  for _, s in ipairs(md.spells) do
    local e = infoRow(s.name)
    e.name, e.spellId = s.name, s.id
    add(e)
  end
end

function Npc.note(filtered)
  local k, n = state.kind, #state.all
  local tr = state.npcData and state.npcData.trainer
  if k == "trains" and tr and tr.noList then
    return "No spell list for this trainer: what trainers teach comes from Classic data, and this one is new in Forever (the game client doesn't carry it)."
      .. (n > 0 and " Click the row to see what " .. tr.label .. "s teach." or "")
  end
  if n == 0 then return "Nothing known of this kind." end
  if k == "trains" then
    return string.format("%d spells%s (Classic trainer data). Click a spell to open it in Spells.", n, filtered)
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
  if e.isTrainerKind then
    GameTooltip:SetText("Spells of this kind of trainer", 1, 0.82, 0)
    GameTooltip:AddLine("Woogle doesn't know which of them this trainer teaches; trainers of a kind mostly teach the same.", 1, 1, 1, true)
    GameTooltip:AddLine("Click to list them in Spells", 0.5, 0.8, 1)
    return
  end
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
      recipeTooltip({ recipe = s.recipe, isMade = false, noHint = true })
    elseif not (GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, s.id)) then
      GameTooltip:SetText(s.name .. ((s.rank and s.rank ~= "") and (" (" .. s.rank .. ")") or ""), 1, 1, 1)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine("Training cost", (s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "free", 1, 1, 1, 1, 1, 1)
    if (s.level or 0) > 0 then GameTooltip:AddLine("Requires level " .. s.level, 1, 1, 1) end
    if s.skill then GameTooltip:AddLine("Requires " .. (s.skillName or "skill") .. " " .. (s.skillValue or 0), 1, 1, 1) end
    GameTooltip:AddLine("Click to open in Spells", 0.5, 0.8, 1)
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
      GameTooltip:AddLine(string.format("Your loot: %d of %d %s (%s)", e.seen or 0, e.looted, state.kind == "skin" and "skins" or state.view == "objects" and "opens" or "corpses",
        fmtChance((e.seen or 0) / e.looted * 100)), 0.2, 0.8, 1)
    end
    communityLine(e, state.kind == "skin" and "skins" or state.view == "objects" and "opens" or "corpses")
    if e.classicChance then classicDataLine(e.classicChance, e.quest) end
  end
  GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
end

-- Trains tab: a click opens the spell in Spells; shift-click links what a recipe makes.
function Npc.clickSpell(e)
  local made = e.spell.recipe and e.spell.recipe.createdItem
  if made and DB.GetItem(made) and UI.itemModifiedClick(DB.GetItem(made)) then return end
  if DB.GetSpell(e.spell.id) then Spell.open(e.spell.id) end
end

-- The NPC a list row stands for, if any (a click opens it in the NPCs view).
function Npc.ofRow(e)
  if e.isVendor then return e.id end
  if (e.isObjective or e.isGiver) and e.objKind == "npc" then return e.id end
  if e.entity and not e.isObject and not e.isRecipe and not e.isQuest and not e.isFish then return e.id end
  return nil
end

-- Pin an NPC (or object) on the world map; errors go to the error frame.
function Npc.showOnMap(id, isObject)
  if not ns.Map then return end
  local ok, err
  if isObject then ok, err = ns.Map.ShowObject(id) else ok, err = ns.Map.ShowNpc(id) end
  if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
end

-- Tooltip hint for an NPC or object row: what a click and a right-click do
function Npc.clickHint(isObject)
  if isObject then
    GameTooltip:AddLine("Click to open in Objects", 0.5, 0.8, 1)
    GameTooltip:AddLine("Right-click to show on the map", 0.5, 0.8, 1)
    return
  end
  GameTooltip:AddLine("Click to open in NPCs", 0.5, 0.8, 1)
  GameTooltip:AddLine(ListView.hasMenus() and "Right-click: show on the map, add to a list" or "Right-click to show on the map", 0.5, 0.8, 1)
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

-- Have you recorded anything from this NPC (loot, skinning, pickpocket, its wares)? Then it is in My Data.
function Npc.hasLoot(id)
  local R = recorder()
  if not R then return false end
  -- (not LastUpdated: sources recorded before 0.13 have no time)
  return R.HasSourceData("drops", id) or R.HasSourceData("skin", id) or R.HasSourceData("pick", id) or R.GetVendor(id) ~= nil
end

-- From the NPCs view: the same NPC in My Data (its name as the search; one back step returns).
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
-- crosses between My Data and NPCs for the same NPC. File-level, not in build() (upvalue limit).
-- The filter row's checkbox: what it hides depends on the list (SoD recipes, other-faction
-- vendors, completed quests in a zone, else friendly mobs). File-level, not in build().
local function filterCheckClick(self)
  local on = self:GetChecked() and true or false
  if isRecipeMode() then
    state.filter.hideSoD = on
    state.results = itemSearch(state.query) -- the sidebar shares it
    refreshResults()
  elseif isVendorMode() then state.filter.hideOtherFaction = on
  elseif mode() == "zquests" then state.filter.hideDone = on
  else state.filter.hideFriendly = on end
  savePrefs()
  rebuildSourceView(true)
end

local function headerClick(self, button)
  local V = VIEWS[state.view]
  if V and V.selectedId() then V.headerClick(button) return end
  if button == "RightButton" then
    if state.view == "lists" and state.list then ListView.listMenu(self, state.list.id) return end
    if state.view == "zones" and state.zone and state.zone.kind == "subzone" then Zone.select(state.zone.parent) return end
    if state.view == "mobs" and state.mob and state.mob.kind == "obj" then Obj.open(state.mob.id) return end
    if state.view == "mobs" and state.mob and state.mob.kind == "item" then openItemFromOther(state.mob.id) return end
    if state.view == "mobs" and state.mob and state.mob.kind == "quest" then openQuest(state.mob.id) return end
    if state.view == "mobs" and state.mob and state.mob.kind == "npc" then Npc.open(state.mob.id)
    elseif state.view == "npcs" and state.npc and Npc.hasLoot(state.npc.id) then Npc.openLoot(state.npc.id) end
    return
  end
  if state.view == "quests" and state.quest and ns.Map then
    -- pin the whole quest: where it starts, its objectives and where it is turned in
    local q = state.quest
    local ok, err = ns.Map.ShowMany(ns.Lists.QuestTargets(q.id), q.name)
    if ok == false and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.view == "mobs" and state.mob and state.mob.kind == "item" then
    local it = DB.GetItem(state.mob.id)
    if it then UI.itemModifiedClick(it) end
  elseif state.view == "mobs" and state.mob and state.mob.kind == "quest" then
    if ns.Map then ns.Map.ShowMany(ns.Lists.QuestTargets(state.mob.id), state.mob.name) end
  elseif state.view == "mobs" and state.mob and state.mob.kind == "fish" then
    openZoneMap(state.mob.id)
  elseif state.view == "zones" and state.zone then
    Zone.showMap(state.zone)
  elseif state.view == "npcs" and state.npc and ns.Map then
    local ok, err = ns.Map.ShowNpc(state.npc.id)
    if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.view == "mobs" and state.mob and ns.Map then
    local ok, err
    if state.mob.kind == "obj" then ok, err = ns.Map.ShowObject(state.mob.id) else ok, err = ns.Map.ShowNpc(state.mob.id) end
    if not ok and err then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
  elseif state.item then
    UI.itemModifiedClick(state.item)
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

function Npc.buildFilters()
  frame.npcFilters = UI.buildStrip("npcs", {
    count = true, apply = function() UI.searchAgain(Npc.search) end,
    tip = "What an NPC does, its rank, where it is, your level and your faction. With no text in the search box, these list the nearest NPCs that match.",
    filters = {
      { key = "kind", type = "choice", default = "all", make = Npc.filterDropdown, label = Npc.filterLabel,
        get = function() return state.npcFilter or "all" end, set = function(v) state.npcFilter = v end },
      UI.choice("npcs", "rank", Npc.RANKS),
      UI.choice("npcs", "place", UI.PLACES),
      UI.checkFilter("npcs", "myLevel", "My level", "Only mobs to fight at your level: a few levels around yours, not friendly to you, no vendors or trainers."),
      { key = "hideOther", type = "check", label = "My faction",
        tip = "Leave out NPCs friendly only to the other faction: their vendors, trainers and quest givers.",
        get = function() return state.npcHideOther end, set = function(v) state.npcHideOther = v end },
      UI.checkFilter("npcs", "new", "New", "Only NPCs that are new in WoW: Forever."),
    },
  })
end

-- Quests sidebar: "In my quest log" always shows, over the Filters button: ticked the list is your
-- quest log, unticked every quest, each with its own filters (state.questFilter.scope).
function QuestLog.buildFilters()
  local f = state.questFilter
  local function log() return f.scope == "log" end
  local function all() return f.scope ~= "log" end
  local function of(key, default, choices, when)
    return { key = key, type = "choice", choices = choices, default = default, when = when,
             get = function() return f[key] end, set = function(v) f[key] = v end }
  end
  local function check(key, label, tip)
    local x = UI.checkFilter("quests", key, label, tip)
    x.when = all
    return x
  end
  local function apply() UI.searchAgain(questSearch) end
  local zone, group, kind = of("zone", "", QuestLog.zones, log), of("group", "log", QuestLog.GROUPS, log), of("kind", "any", QuestLog.KINDS, all)
  zone.label = function() return f.zone end
  group.arrange, group.full = true, true
  -- a reward you can wear: any gear, or a slot
  local reward = UI.choice("quests", "reward", { { "any", "Any reward" } })
  local first, groups = { { "any", "Any reward" }, { "gear", "Gear I can use" } }, { DB.ITEM_SLOT_GROUPS[1], DB.ITEM_SLOT_GROUPS[2] }
  reward.make = function(parent, get, set) return ItemFilter.slotDropdown(parent, get, set, first, groups) end
  reward.label = function() return "Reward: " .. ItemFilter.slotLabel(reward.get(), first) end
  local rep = UI.choice("quests", "rep", QuestLog.FACTIONS)
  rep.label = function() return "Reputation: " .. labelOf(QuestLog.FACTIONS, rep.get()) end
  -- the order of a list with nothing typed (a search keeps its best matches first)
  local order = UI.choice("quests", "order", QuestLog.ORDERS)
  order.arrange = true
  reward.when, rep.when, order.when = all, all, all
  local qf = UI.buildStrip("quests", {
    count = true, top = 25, apply = apply,
    tip = "In your quest log: status and zone, and how it is grouped. For every quest: what you can pick up now, kind, reward, reputation, zone and level; with no text in the search box they list every quest that matches.",
    filters = {
      of("status", "all", QuestLog.STATUS, log), zone, group, kind, reward, rep, order,
      check("available", "Available now", "Only quests you can pick up now: your faction, race, class, level and reputation, not in your log or completed, not ruled out by another quest, and every quest before them done. With nothing typed, the zone you are in comes first. Quests of a world event are left out."),
      check("here", "My zone", "Only quests of the zone or dungeon you are in."),
      check("myLevel", "My level", "Only quests you can take at your level that are still worth doing (not grey, and not far above you)."),
      check("new", "New", "Only quests that are new in WoW: Forever."),
      { key = "hideDone", type = "check", label = "Hide completed", when = all, keep = true,
        tip = "Leave out quests you have completed. The Zones view's quests share this setting.",
        get = function() return state.filter.hideDone end, set = function(v) state.filter.hideDone = v end },
      { key = "next", type = "check", label = "Only next in chain", when = all, keep = true,
        tip = "Hide quests you have completed, and quests whose earlier steps you haven't done yet: what is left is what you can pick up now, or have in your log. Every quest list shares this setting.",
        get = function() return state.filter.nextOnly end,
        set = function(v) state.filter.nextOnly = v if frame.nextOnly then frame.nextOnly:SetChecked(v) end end },
    },
  })
  qf.scope = ItemFilter.check(qf, "In my quest log",
    "Ticked: only the quests in your log, grouped like the game's. Unticked: search or browse every quest.",
    function(self) f.scope = self:GetChecked() and "log" or "all" apply() end)
  qf.scope:SetPoint("TOPLEFT", qf, "TOPLEFT", 0, 1)
  qf.group:HookScript("OnEnter", QuestLog.groupTooltip)
  qf.group:HookScript("OnLeave", GameTooltip_Hide)
  qf.kind:HookScript("OnEnter", QuestLog.kindTooltip)
  qf.kind:HookScript("OnLeave", GameTooltip_Hide)
  frame.questFilters = qf
end

function QuestLog.kindTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText("Kind of quest", 1, 1, 1)
  GameTooltip:AddLine("With no name typed, lists every quest of the kind your faction can take, lowest level first.", 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine("My class quests: the quests only some classes may do, yours among them (demons, forms, class weapons and more).", 0.8, 0.8, 0.8, true)
  GameTooltip:Show()
end

function QuestLog.groupTooltip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText("Group your quests by", 1, 1, 1)
  GameTooltip:AddLine("Log headers: as the game's quest log does, mostly where you picked a quest up.", 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine("Turn-in zone: where you hand each quest in.", 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine("Objective zone: where its mobs, objects and items are (a quest can be in several zones). A quest without any, such as a delivery, is done where it is turned in.", 0.8, 0.8, 0.8, true)
  GameTooltip:Show()
end

function QuestLog.refreshFilters()
  local qf = frame.questFilters
  if not qf then return end
  local log = state.questFilter.scope == "log"
  if #QuestLog.FACTIONS == 1 then for _, f in ipairs(DB.QuestFactions()) do QuestLog.FACTIONS[#QuestLog.FACTIONS + 1] = f end end
  qf.scope:SetChecked(log)
  qf.refresh()
  local n = log and QuestLog.shown or 0
  if not log then for _, r in ipairs(state.results) do if not r.header then n = n + 1 end end end
  local filtered = log and QuestLog.shown < QuestLog.total
  qf.count:SetText(log and (QuestLog.total == 0 and "" or filtered and (n .. " of " .. QuestLog.total .. " quests in your log")
    or (QuestLog.total .. (QuestLog.total == 1 and " quest" or " quests") .. " in your log"))
    or (n == 0 and "" or (n .. (n == 1 and " quest" or " quests"))))
end

-- A quest that is the next step for you: not completed, and every quest before it done
-- (DB.QuestUnlocked). Quests in your log count. Status may be passed when the row knows it.
function QuestLog.isDone(id) return questStatus(id) == "done" end
function QuestLog.isNext(id, status)
  if status == nil then status = questStatus(id) end
  if status == "done" then return false end
  return status == "active" or status == "ready" or DB.QuestUnlocked(id, QuestLog.isDone)
end

-- An "Only next in chain" checkbox (the quest-list filter row and the Quests sidebar share one
-- setting). File-level, not in build() (upvalue limit).
local function nextOnlyClick(self)
  state.filter.nextOnly = self:GetChecked() and true or false
  savePrefs()
  if frame.nextOnly then frame.nextOnly:SetChecked(state.filter.nextOnly) end
  if state.view == "quests" then
    state.results = questSearch(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    refreshResults()
  else
    rebuildSourceView(true)
  end
end
function QuestLog.buildNextCheck(parent)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(24, 24)
  ns.Theme.Check(cb)
  cb.label = cb:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
  cb.label:SetText("Only next in chain")
  cb:SetScript("OnClick", nextOnlyClick)
  cb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Only next in chain", 1, 1, 1)
    GameTooltip:AddLine("Hide quests you have completed, and quests whose earlier steps you haven't done yet: what is left is what you can pick up now, or have in your log.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  cb:Hide()
  return cb
end

function Npc.refreshFilters()
  local nf = frame.npcFilters
  if not nf then return end
  nf.refresh()
  local n = #state.results
  local nearest = isListQuery(state.query) and state.here ~= nil
  nf.count:SetText(n == 0 and "" or (n .. (n == 1 and " NPC" or " NPCs") .. (nearest and ", nearest first" or "")))
end

---------------------------------------------------------------- Zones view
-- Pick a zone (or a dungeon or raid) in the sidebar, lowest level first with the zone you are in
-- on top; its tabs list its quests, mobs, NPCs with a role, herbs/veins/chests and fish.
Zone.FILTERS = { { "all", "All zones" }, { "zone", "Zones" }, { "instance", "Dungeons & raids" }, { "city", "Cities & battlegrounds" },
                 { "subzone", "Subzones" } }
Zone.CONTINENTS = { { "any", "Any continent" }, { 0, "Eastern Kingdoms" }, { 1, "Kalimdor" } } -- (DB.MapContinent)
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
-- Subzones only when searching (or with the Subzones filter): there are hundreds.
function Zone.search(text)
  local here, hereSub = DB.CurrentZoneKey(), DB.CurrentSubzoneKey()
  local f, m = state.zoneFilter, UI.more("zones")
  local continent, level = m.continent, m.myLevel and ItemFilter.myLevel()
  local q = string.lower((text or ""):match("^%s*(.-)%s*$"))
  local words = {}
  for w in q:gmatch("%S+") do words[#words + 1] = w end
  local out, mine = {}, nil
  for _, z in ipairs(DB.GetZones()) do
    local ok = f == "all" or z.kind == f or (f == "city" and z.kind == "battleground")
    if ok and continent then ok = DB.MapContinent(z.uiMap) == continent end
    if ok and level then ok = z.minLevel ~= nil and z.minLevel <= level and z.maxLevel >= level end
    if z.kind == "subzone" and f ~= "subzone" and #words == 0 then ok = false end
    if ok then for _, w in ipairs(words) do if not z.lname:find(w, 1, true) then ok = false break end end end
    if ok then
      local r = { key = z.key, zone = z, name = z.name, here = z.key == here or (z.alias or z.key) == hereSub,
                  score = (q ~= "" and z.lname == q) and 3 or 1 }
      if z.kind == "subzone" then r.here = r.here and "sub" end
      if r.here == true then mine = r else out[#out + 1] = r end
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
  row.right:SetText("|cff888888" .. (z.within or Zone.KIND_SHORT[z.kind] or (z.quests .. " quests")) .. "|r")
  if state.zone and state.zone.key == (z.alias or r.key) then row:LockHighlight() else row:UnlockHighlight() end
end

function Zone.tooltip(key)
  local z = DB.GetZone(key)
  if not z then return end
  GameTooltip:SetText(z.name, 1, 0.82, 0)
  local lv = Zone.levelText(z)
  local parent = z.parent and DB.GetZone(z.parent)
  GameTooltip:AddLine(DB.ZONE_KIND[z.kind] .. (parent and (" of " .. parent.name) or "") .. (lv ~= "" and ("  ·  level " .. lv) or ""), 0.8, 0.8, 0.8)
  if z.alias then GameTooltip:AddLine("Opens " .. z.within .. ": it has no outline on the map of its own", 0.8, 0.8, 0.8, true) end
  if z.kind == "instance" and z.uiMap then GameTooltip:AddLine("Entrance in " .. DB.GetMapName(z.uiMap), 0.8, 0.8, 0.8) end
  GameTooltip:AddLine(string.format("%d quests  ·  %d mobs  ·  %d NPCs with a role", z.quests, z.mobs, z.npcs - z.mobs), 1, 1, 1)
  if key == DB.CurrentZoneKey() or (z.alias or key) == DB.CurrentSubzoneKey() then GameTooltip:AddLine("You are here", 0.2, 1, 0.6) end
end

-- What an NPC does, for the NPCs tab's Role column
function Zone.role(n)
  local tr = DB.GetTrainer(n.id)
  if tr then return tr.label end
  local sub = n.subName or ""
  if DB.HasService(n.id, "flight") then return "|cff66ccffFlight master|r" end
  for _, f in ipairs(Zone.FLIGHT) do if sub:find(f, 1, true) then return "|cff66ccffFlight master|r" end end
  local services = DB.NpcServices(n.id)
  if sub ~= "" then return sub .. ((DB.HasService(n.id, "repair") and not sub:find("Repair")) and " |cff888888(repairs)|r" or "") end
  if #services > 0 then return table.concat(services, ", ") end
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
  d.instance = DB.InstanceInfo(z.key)
  state.zoneData = d
end

function Zone.hasKind(kind)
  local d = state.zoneData
  if not d then return false end
  if kind == "zquests" then return #d.quests > 0 end
  if kind == "zmobs" then return #d.mobs > 0 end
  if kind == "zbosses" then return d.instance ~= nil and #d.instance.bosses > 0 end
  if kind == "zdrops" then return #DB.ZoneDrops(state.zone.key) > 0 end
  if kind == "znpcs" then return #d.npcs > 0 end
  if kind == "zgather" then return #d.nodes > 0 end
  if kind == "zfish" then return #DB.ZoneFishing(state.zone.key) > 0 end
  if kind == "zsubs" then return #DB.ZoneSubzones(state.zone.key) > 0 end
  return false
end

-- Show a zone (Zones view). Records the previous selection for the back button unless restoring.
function Zone.select(key, restoring)
  local alias = DB.GetZone(key)
  if alias and alias.alias then key = alias.alias end -- a spot without an outline: the page it lies in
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
    .. (z.kind == "subzone" and (" of " .. z.within) or "")
  parts[#parts + 1] = string.format("%d quests  ·  %d mobs  ·  %d NPCs", #d.quests, #d.mobs, #d.npcs)
  if d.instance then parts[#parts + 1] = Zone.entryText(d.instance) end
  if key == DB.CurrentZoneKey() or key == DB.CurrentSubzoneKey() then parts[#parts + 1] = "|cff33ff99you are here|r" end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. (z.uiMap and "  |cff888888click: map|r" or "")
    .. (z.kind == "subzone" and ("  |cff888888right-click: " .. z.within .. "|r") or ""))
  selectKind(layoutTabs(Zone.hasKind, state.kind))
  refreshResults()
end

-- What it takes to enter an instance, for the header: "enter at 50 · key: Drakefire Amulet"
-- (Classic's rules; a quest only some entrances need is the Bosses tab's note)
function Zone.entryText(info)
  local parts = {}
  if info.level then parts[#parts + 1] = "enter at " .. info.level end
  for _, id in ipairs(info.items) do
    local it = DB.GetItem(id)
    parts[#parts + 1] = "key: " .. (it and it.name or ("item " .. id))
  end
  for _, id in ipairs(info.quests) do
    local q = DB.GetQuest(id)
    parts[#parts + 1] = "quest: " .. (q and q.name or ("quest " .. id))
  end
  return #parts > 0 and ("|cffffd100" .. table.concat(parts, "  ·  ") .. "|r") or nil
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
  ns.Theme.Check(cb)
  cb:SetPoint("LEFT", first.label, "RIGHT", 10, 0)
  cb.label = cb:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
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
  elseif kind == "zbosses" then
    -- fight order; each with how many of the instance's notable drops are its own
    local own = {}
    for _, x in ipairs(DB.ZoneDrops(z.key)) do own[x.npc] = (own[x.npc] or 0) + 1 end
    for i, b in ipairs(d.instance.bosses) do
      local e
      if b.id then
        e = enrich({ id = b.id, chance = 0 }, false, from)
        local n = own[b.id] or 0
        e.zone, e.zoneSort, e.chance, e.rightText = n > 0 and (n .. (n == 1 and " item" or " items")) or "", string.format("%04d", n), 0, ""
      else
        e = infoRow(b.name)
      end
      e.order = i
      add(e)
    end
  elseif kind == "zdrops" then
    local bosses = {}
    for _, b in ipairs(d.instance and d.instance.bosses or {}) do if b.id then bosses[b.id] = true end end
    for _, x in ipairs(DB.ZoneDrops(z.key)) do
      local e = enrichItemRef({ id = x.id, chance = x.chance, quest = x.quest })
      local n = DB.GetNpc(x.npc)
      local who = n and n.name or ("NPC " .. x.npc)
      e.zone, e.zoneSort = bosses[x.npc] and ("|cffff8800" .. who .. "|r") or who, who
      e.level = e.item and e.item.requiredLevel or 0
      e.levelText = e.level > 0 and tostring(e.level) or ""
      if x.unknown then e.rightText = "?" end
      add(e)
    end
  elseif kind == "zgather" then
    for _, id in ipairs(d.nodes) do
      local e = enrich({ id = id, chance = 0 }, true, from)
      local pts = z.kind ~= "instance" and e.entity and e.entity.spawns and e.entity.spawns[z.uiMap]
      local n = DB.PointCount(pts)
      if pts and z.rects then n = Zone.countInside(z, pts) end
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
  elseif kind == "zsubs" then
    for _, s in ipairs(DB.ZoneSubzones(z.key)) do
      local cx, cy = DB.SubzoneCenter(s)
      local e = { id = s.key, isSubzone = true, name = s.name, lname = s.lname, level = s.minLevel or 0,
                  levelText = Zone.levelText(s), zone = tostring(s.quests), zoneSort = string.format("%05d", s.quests),
                  chance = 0, rightText = "", located = true, rankName = "",
                  entity = cx and { spawns = { [s.uiMap] = { cx, cy } } } or nil }
      setDistance(e, from)
      add(e)
    end
  end
end

-- How many of the points (flat: x1, y1, x2, y2, ...) lie in a subzone's outline
function Zone.countInside(z, pts)
  local n = 0
  for i = 1, #pts - 1, 2 do
    local x, y = pts[i], pts[i + 1]
    for _, r in ipairs(z.rects) do
      if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then n = n + 1 break end
    end
  end
  return n
end

-- The world map on a zone; a subzone gets a pin in its middle
function Zone.showMap(z)
  if z and z.rects and ns.Map and ns.Map.ShowArea then
    local x, y = DB.SubzoneCenter(z)
    ns.Map.ShowArea(z.uiMap, x, y, z.name, DB.ZONE_KIND.subzone .. " of " .. z.within)
  elseif z then
    openZoneMap(z.uiMap) -- an instance opens the map of the zone outside it
  end
end

-- A row of the Subzones tab: click opens it, right-click shows it on the map
function Zone.rowClick(e, button)
  if button == "RightButton" then Zone.showMap(DB.GetZone(e.id)) else Zone.select(e.id) end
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
  if k == "zmobs" then return string.format("%d mobs%s. Click one to open it in NPCs; right-click to show it on the map.", n, filtered) end
  if k == "zbosses" then
    local cut = {}
    for _, id in ipairs(state.zoneData.instance.shortcuts) do
      local q = DB.GetQuest(id)
      cut[#cut + 1] = q and q.name or ("quest " .. id)
    end
    return string.format("%d bosses in fight order%s. Click one for its loot in NPCs.%s", n, filtered,
      #cut > 0 and ("  Shortcut in: " .. table.concat(cut, ", ") .. ".") or "")
  end
  if k == "zdrops" then
    return string.format("%d Uncommon or better items%s dropped by mobs here (bosses in orange), each from the mob with the best chance. World drops aren't listed. Click one to look it up.", n, filtered)
  end
  if k == "znpcs" then
    return string.format("%d NPCs%s: vendors, trainers, flight masters, quest givers. Click one to open it in NPCs; right-click to show it on the map.", n, filtered)
  end
  if k == "zgather" then return string.format("%d herbs, veins and chests%s. Click one to open it in Objects; right-click for the map.", n, filtered) end
  if k == "zsubs" then
    return string.format("%d subzones%s. Click one to open it; right-click shows it on the map. Their outlines (from the map) are approximate.", n, filtered)
  end
  return string.format("%d catches%s (each where its chance is best). Click one to look it up.", n, filtered)
end

function Zone.buildFilters()
  frame.zoneFilters = UI.buildStrip("zones", {
    count = true, apply = function() UI.searchAgain(Zone.search) end,
    tip = "Zones, dungeons, cities or subzones, the continent, and whether they suit your level.",
    filters = {
      { key = "kind", type = "choice", choices = Zone.FILTERS, default = "all",
        get = function() return state.zoneFilter end, set = function(v) state.zoneFilter = v end },
      UI.choice("zones", "continent", Zone.CONTINENTS),
      UI.checkFilter("zones", "myLevel", "My level", "Only zones and dungeons whose level range includes yours."),
    },
  })
end

function Zone.refreshFilters()
  local zf = frame.zoneFilters
  if not zf then return end
  zf.refresh()
  local n = #state.results
  zf.count:SetText(n == 0 and "" or (n .. (n == 1 and " zone" or " zones") .. ", lowest level first"
    .. ((state.zoneFilter ~= "subzone" and state.query == "") and "; search for subzones" or "")))
end

---------------------------------------------------------------- Lists view
-- Your lists (Core/Lists.lua) in the sidebar; a list's items, quests and NPCs in its tabs, with
-- how many you have, the quest's status for you, where the NPC is. Anything in Woogle can be put
-- on a list: right-click its row, or the "+ List" button by its name in the header.
ListView.ICON = "Interface\\Icons\\INV_Misc_Note_01"
ListView.ACTIVE = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12:12|t "
ListView.KIND = { litems = "item", lquests = "quest", lnpcs = "npc", lobjects = "object", lspells = "spell" }
-- a quest's status on a list: sort order and the Status column
ListView.STATUS = { ready = { 1, "|cff33ff99Turn in|r" }, active = { 2, "|cffffd100In log|r" }, open = { 3, "Available" },
                    locked = { 4, "|cff888888Locked|r" }, done = { 5, "|cff888888Done|r" } }
ListView.DIALOGS = {
  new = { "Name of the new list:", "Create" },
  rename = { "New name for the list:", "Rename" },
  goal = { "How many do you want? (0 for no goal)", "Set" },
  forget = { "Forget everything you recorded about \"%s\"? Your own rates for it start again. This can't be undone.", "Forget" },
  delete = { "Delete the list \"%s\"? This can't be undone.", "Delete" },
  share = { "Copy this (Ctrl+C) and send it to another player: they paste it into Import in the Lists view.", "Done" },
  import = { "Paste a shared list (Ctrl+V):", "Import" },
}
ListView.SHARE_LETTERS = 4000 -- share and import boxes: a long list's text

-- "2 items, 3 quests, 1 NPC, 4 objects, 1 spell" (or "empty")
function ListView.summary(listId)
  local c = ns.Lists.Counts(listId)
  local parts = {}
  for _, k in ipairs({ { "item", "item", "items" }, { "quest", "quest", "quests" }, { "npc", "NPC", "NPCs" },
                      { "object", "object", "objects" }, { "spell", "spell", "spells" } }) do
    local n = c[k[1]]
    if n > 0 then parts[#parts + 1] = n .. " " .. (n == 1 and k[2] or k[3]) end
  end
  return #parts > 0 and table.concat(parts, ", ") or "empty"
end

-- The sidebar's filters: what a list holds, tracked ones, ones with something left to do (an item
-- short of its goal, a quest not completed)
ListView.HOLDS = { { "any", "Holds anything" }, { "item", "Holds items" }, { "quest", "Holds quests" }, { "npc", "Holds NPCs" },
                   { "object", "Holds objects" }, { "spell", "Holds spells" } }
function ListView.passes(l)
  local m = UI.more("lists")
  if m.holds and ns.Lists.Counts(l.id)[m.holds] == 0 then return false end
  if m.tracked and not l.tracked then return false end
  if not m.unfinished then return true end
  for _, e in ipairs(l.entries) do
    if e.kind == "quest" and questStatus(e.id) ~= "done" then return true end
    if e.kind == "item" and e.goal then
      local _, reached = ns.Lists.Progress(e)
      if not reached then return true end
    end
  end
  return false
end

-- Lists whose name has every word of the text, in your order.
function ListView.search(text)
  local q = string.lower((text or ""):match("^%s*(.-)%s*$"))
  local words = {}
  for w in q:gmatch("%S+") do words[#words + 1] = w end
  local active, out = ns.Lists.Active(), {}
  for _, l in ipairs(ns.Lists.All()) do
    local lname, ok = string.lower(l.name), true
    for _, w in ipairs(words) do if not lname:find(w, 1, true) then ok = false break end end
    if ok and ListView.passes(l) then
      out[#out + 1] = { id = l.id, list = l, name = l.name, score = (q ~= "" and lname == q) and 3 or 1,
                        active = active ~= nil and active.id == l.id }
    end
  end
  return out
end

-- The list to show on entering the view: the one shown last, else the active one, else the first.
function ListView.defaultId()
  if state.list and ns.Lists.Get(state.list.id) then return state.list.id end
  local l = ns.Lists.Active() or ns.Lists.All()[1]
  return l and l.id or nil
end

function ListView.resultRow(row, r)
  row.listId = r.id
  row.left:SetText((r.active and ListView.ACTIVE or "") .. r.list.name)
  row.right:SetText("|cff888888" .. #r.list.entries .. "|r")
  if state.list and state.list.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

function ListView.tooltip(listId)
  local l = ns.Lists.Get(listId)
  if not l then return end
  GameTooltip:SetText(l.name, 1, 0.82, 0)
  GameTooltip:AddLine(ListView.summary(listId), 0.8, 0.8, 0.8)
  local active = ns.Lists.Active()
  if active and active.id == listId then GameTooltip:AddLine("Active list: /woogle add <link> puts things here", 1, 0.82, 0, true) end
  if l.tracked then GameTooltip:AddLine("In the tracker while you play", 0.4, 0.7, 1) end
  GameTooltip:AddLine("Right-click: track, show on map, share, rename, move, delete", 0.5, 0.8, 1, true)
end

function ListView.hasKind(kind)
  local k = ListView.KIND[kind]
  return k ~= nil and state.list ~= nil and ns.Lists.Counts(state.list.id)[k] > 0
end

function ListView.showHeader(l)
  frame.header:Show()
  frame.header.icon:SetTexture(ListView.ICON)
  frame.header.name:SetText(l.name)
  local active = ns.Lists.Active()
  frame.header.info:SetText(ListView.summary(l.id) .. ((active and active.id == l.id) and "  ·  |cffffd100active list|r" or "")
    .. (l.tracked and "  ·  |cff66b3ffin the tracker|r" or "") .. "  |cff888888right-click: track, map, share, rename|r")
end

-- Show a list (Lists view). Records the previous selection for the back button unless restoring.
function ListView.select(listId, restoring)
  if not restoring and (not state.list or state.list.id ~= listId) then pushHistory() end
  local l = listId and ns.Lists.Get(listId)
  state.list = l and { id = l.id } or nil
  updateBackButton()
  if not l then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  ListView.showHeader(l)
  local kind = layoutTabs(ListView.hasKind, state.kind)
  if not ListView.KIND[kind] then kind = "litems" end -- an empty list: no tabs
  selectKind(kind)
  refreshResults()
end

-- An item on a list: how many you have (of how many you want) and its best drop source.
function ListView.itemRow(le)
  local e = enrichItemRef({ id = le.id, chance = 0 })
  local text, met, have = ns.Lists.Progress(le)
  e.level, e.levelText = have or -1, met and ("|cff33ff99" .. text .. "|r") or text
  local list = e.item and e.item.hasDrops and DB.GetSources(le.id, "drops")
  local best = list and list[1] and DB.SortSources(list)[1]
  local n = best and DB.GetNpc(best.id)
  if n then
    e.zone, e.zoneSort, e.chance = n.name, n.name, best.chance
    e.fromRecord, e.fromCommunity, e.bestSource = best.fromRecord, best.fromCommunity, n
  else
    e.chance, e.rightText = 0, "" -- the Best source column says vendor, crafted, quest reward...
  end
  return e
end

-- A quest on a list: its status for you in the Status column.
function ListView.questRow(le)
  local q = DB.GetQuest(le.id)
  local e = enrichQuestRef(le.id, q and q.zoneName or "", 0)
  -- the Status column takes the side's place: the faction marker goes before the zone
  if e.sideTag and e.sideTag ~= "" then e.zoneSort, e.zone = e.zone, e.sideTag .. (e.zone ~= "" and (" " .. e.zone) or "") end
  local st = e.status
  local key = (st == "ready" or st == "active" or st == "done") and st or ((not q or QuestLog.isNext(le.id, st)) and "open" or "locked")
  e.listStatus = key
  e.chance, e.rightText = ListView.STATUS[key][1], ListView.STATUS[key][2]
  return e
end

-- An object on a list: where it is, how far, and its kind
function ListView.objectRow(le, from)
  local e = enrich({ id = le.id, chance = 0 }, true, from)
  local kind = DB.ObjectKind(le.id)
  e.chance, e.rightText = 0, kind and ("|cff" .. (Obj.COLOR[kind] or "ffffff") .. DB.OBJECT_KINDS[kind] .. "|r") or ""
  return e
end

-- A spell on a list: the level or skill it is learned at, its class or profession, the cost
function ListView.spellRow(le)
  local s = DB.GetSpell(le.id)
  if not s then
    local name = "spell " .. le.id
    return { id = le.id, isSpellRef = true, zones = {}, located = true, rankName = "", name = name, lname = name,
             level = 0, levelText = "", zone = "", chance = 0, rightText = "" }
  end
  local lv = Spell.levelOf(s)
  return { id = le.id, isSpellRef = true, zones = {}, located = true, rankName = "",
           name = Spell.label(s), lname = s.lname, level = lv, levelText = lv > 0 and tostring(lv) or "",
           zone = DB.SpellCategory(s), chance = s.cost or 0,
           rightText = s.trained and ((s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "|cff888888free|r") or "" }
end

-- Rows of the selected list's tab (buildSources)
function ListView.rows(kind)
  local k = ListView.KIND[kind]
  if not k or not state.list then return end
  local from = (k == "npc" or k == "object") and playerPosition() or nil
  for _, x in ipairs(ns.Lists.Entries(state.list.id, k)) do
    local le, e = x.entry, nil
    if k == "item" then e = ListView.itemRow(le)
    elseif k == "quest" then e = ListView.questRow(le)
    elseif k == "object" then e = ListView.objectRow(le, from)
    elseif k == "spell" then e = ListView.spellRow(le)
    else
      e = enrich({ id = le.id, chance = 0 }, false, from)
      local n = e.entity
      if n and n.subName and n.subName ~= "" then e.name = e.name .. " |cff888888<" .. n.subName .. ">|r" end
      e.chance, e.rightText = 0, ""
    end
    e.listEntry, e.order = le, x.order
    state.all[#state.all + 1] = e
  end
end

function ListView.note(filtered)
  local n, k = #state.all, state.kind
  if n == 0 then return "This list is empty. Right-click an item, quest, NPC, object or spell anywhere in Woogle, or use + List by its name, to add it here." end
  if k == "lobjects" then return string.format("%d objects%s. Click one to open it in Objects; right-click to show it on the map or remove it.", n, filtered) end
  if k == "lspells" then return string.format("%d spells%s. Click one to open it in Spells; right-click to remove it.", n, filtered) end
  if k == "litems" then return string.format("%d items%s. Have counts your bags and bank. Click to look one up; right-click to set a goal or remove it.", n, filtered) end
  if k == "lquests" then return string.format("%d quests%s. Click one to open it; right-click to remove it.", n, filtered) end
  return string.format("%d NPCs%s. Click one to open it in NPCs; right-click to show it on the map or remove it.", n, filtered)
end

function ListView.rowTooltip(e)
  local le = e.listEntry
  if le.kind == "item" then
    if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(le.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
    GameTooltip:AddLine(" ")
    local _, met, have = ns.Lists.Progress(le)
    if have then
      GameTooltip:AddLine((le.goal and string.format("You have %d of %d", have, le.goal) or ("You have " .. have)) .. " (bags and bank)",
        met and 0.2 or 1, 1, met and 0.6 or 1)
    end
    if e.bestSource then GameTooltip:AddLine("Best source: " .. e.bestSource.name .. " (" .. DB.DescribeLocation(e.bestSource) .. ")", 0.8, 0.8, 0.8, true) end
    GameTooltip:AddLine("Click to look it up; right-click to set a goal or remove it", 0.5, 0.8, 1, true)
  elseif le.kind == "quest" then
    questTooltip(le.id)
    if e.listStatus == "locked" then GameTooltip:AddLine("Earlier steps of its chain aren't done yet", 0.6, 0.6, 0.6, true) end
    GameTooltip:AddLine("Right-click to remove it", 0.5, 0.8, 1)
  elseif le.kind == "spell" then
    Spell.tooltip(le.id, "Click to open; right-click to remove it")
  else
    sourceTooltip(e)
    if ListView.hasMenus() then GameTooltip:AddLine("Right-click also removes it", 0.5, 0.8, 1) end
  end
end

---- adding and removing (menus; the game's Menu API, with fallbacks for clients without it)
function ListView.hasMenus() return MenuUtil ~= nil and MenuUtil.CreateContextMenu ~= nil end

-- What a list row stands for: "item" | "quest" | "npc" and its id, or nil
function ListView.rowTarget(e)
  if e.isMine then return UI.MINE_LIST[e.isMine], e.id end
  if e.listEntry then return e.listEntry.kind, e.listEntry.id end
  if e.isQuest then return "quest", e.id end
  if e.isLoot or e.isReward or e.isSold or e.isItemRef then return "item", e.id end
  if (e.isObjective or e.isGiver) and e.objKind == "item" then return "item", e.id end
  local npc = Npc.ofRow(e)
  if npc then return "npc", npc end
  local obj = Obj.ofRow(e)
  if obj then return "object", obj end
  if e.isSpellRef then return "spell", e.id end
  if e.isTrainSpell and DB.GetSpell(e.spell.id) then return "spell", e.spell.id end
  if e.isRecipe and e.recipe and DB.GetSpell(e.recipe.id) then return "spell", e.recipe.id end
  return nil
end

-- What the header shows (the "+ List" button adds it)
function ListView.headerTarget()
  if state.view == "items" and state.item then return "item", state.item.id end
  if state.view == "quests" and state.quest then return "quest", state.quest.id end
  if state.view == "npcs" and state.npc then return "npc", state.npc.id end
  if state.view == "mobs" and state.mob and UI.MINE_LIST[state.mob.kind] then return UI.MINE_LIST[state.mob.kind], state.mob.id end
  if state.view == "objects" and Obj.sel then return "object", Obj.sel.id end
  if state.view == "spells" and Spell.sel then return "spell", Spell.sel.id end
  return nil
end

-- One checkbox per list (ticked when it is on it), then "New list..."
function ListView.addListItems(root, kind, id)
  local all = ns.Lists.All()
  for _, l in ipairs(all) do
    local listId = l.id
    root:CreateCheckbox(l.name, function() return ns.Lists.Find(ns.Lists.Get(listId), kind, id) ~= nil end,
      function() ns.Lists.Toggle(listId, kind, id) end)
  end
  if #all > 0 and root.CreateDivider then root:CreateDivider() end
  root:CreateButton("New list...", function() ListView.prompt("new", { kind = kind, id = id }) end)
end

-- A right-click menu: `extra(root)` first, then "Add to list" for the thing. False without menus.
function ListView.menu(owner, kind, id, extra)
  if not ListView.hasMenus() then return false end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if extra then extra(root) end
    if kind then ListView.addListItems(root:CreateButton("Add to list"), kind, id) end
  end)
  return true
end

-- Right-click a row of the details list: show an NPC on the map (a click opens it in NPCs), add
-- to a list. On a list's own rows also: set a goal, remove it.
function ListView.rowMenu(owner, e)
  local kind, id = ListView.rowTarget(e)
  local npcId = Npc.ofRow(e)
  local objId = not npcId and Obj.ofRow(e) or nil
  if not kind and not npcId then return false end
  local le = e.listEntry
  local l = le and state.list and ns.Lists.Get(state.list.id)
  local map = (npcId or objId) and ns.Map
  return ListView.menu(owner, kind, id, function(root)
    if l then
      if le.kind == "item" then
        root:CreateButton(le.goal and ("Change goal (" .. le.goal .. ")...") or "Set a goal...",
          function() ListView.prompt("goal", { listId = l.id, id = le.id }) end)
      end
      root:CreateButton("Remove from " .. l.name, function() ns.Lists.Remove(l.id, le.kind, le.id) end)
    end
    if map then root:CreateButton("Show on map", function() if objId then Npc.showOnMap(objId, true) else Npc.showOnMap(npcId) end end) end
    if (l or map) and root.CreateDivider then root:CreateDivider() end
  end)
end

-- Right-click a sidebar result (an item, quest, NPC, or a mob in My Data).
function ListView.resultMenu(row)
  local kind, id
  if row.item then kind, id = "item", row.item.id
  elseif row.questId then kind, id = "quest", row.questId
  elseif row.npcId then kind, id = "npc", row.npcId
  elseif row.src then kind, id = UI.MINE_LIST[row.src.kind], row.src.id
  elseif row.viewId and state.view == "objects" then kind, id = "object", row.viewId
  elseif row.viewId and state.view == "spells" then kind, id = "spell", row.viewId end
  if not kind and not row.src then return false end
  local src = row.src
  local open = src and UI.MINE_OPEN[src.kind]
  local toLoot = row.npcId ~= nil and Npc.hasLoot(row.npcId)
  return ListView.menu(row, kind, id, function(root)
    if open then root:CreateButton("Open in " .. open[1], function() open[2](src.id) end) end
    if src then root:CreateButton("|cffff5555Forget this...|r", function() ListView.prompt("forget", { kind = src.kind, id = src.id, name = src.name }) end) end
    if toLoot then root:CreateButton("Open in My Data", function() Npc.openLoot(id) end) end
    if (src or toLoot) and kind and root.CreateDivider then root:CreateDivider() end
  end)
end

-- Right-click a list (sidebar row, or the header in the Lists view).
function ListView.listMenu(owner, listId)
  local L = ns.Lists
  local l, i = L.Get(listId)
  if not l then return end
  if not ListView.hasMenus() then ListView.prompt("rename", { listId = listId }) return end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if root.CreateTitle then root:CreateTitle(l.name) end
    root:CreateCheckbox("Track while playing", function() local x = L.Get(listId) return x ~= nil and x.tracked == true end,
      function() local x = L.Get(listId) if x then ListView.setTracked(listId, not x.tracked) end end)
    root:CreateButton("Show on map", function() ListView.showOnMap(listId) end)
    root:CreateButton("Share...", function() ListView.prompt("share", { listId = listId }) end)
    if root.CreateDivider then root:CreateDivider() end
    root:CreateButton("Rename...", function() ListView.prompt("rename", { listId = listId }) end)
    local active = L.Active()
    if not (active and active.id == listId) then root:CreateButton("Make active (/woogle add)", function() L.SetActive(listId) end) end
    if i > 1 then root:CreateButton("Move up", function() L.Move(listId, -1) end) end
    if i < #L.All() then root:CreateButton("Move down", function() L.Move(listId, 1) end) end
    root:CreateButton("|cffff5555Delete...|r", function() ListView.prompt("delete", { listId = listId, name = l.name }) end)
  end)
end

-- Track a list (the tracker comes back if it was hidden)
function ListView.setTracked(listId, on)
  if on and ns.Options and ns.Options.Get("trackerShown") == false then ns.Options.Set("trackerShown", true) end
  ns.Lists.SetTracked(listId, on)
end

-- The header's "+ List" button: a menu of your lists; without menus, the active list.
function ListView.headerButtonClick(self)
  local kind, id = ListView.headerTarget()
  if not kind then return end
  if ListView.hasMenus() then
    MenuUtil.CreateContextMenu(self, function(_, root)
      if root.CreateTitle then root:CreateTitle("Add to list") end
      ListView.addListItems(root, kind, id)
    end)
    return
  end
  local l = ns.Lists.Active() or ns.Lists.Create("My list")
  if l then ns.Lists.Toggle(l.id, kind, id) end
end

function ListView.headerButtonEnter(self)
  local kind, id = ListView.headerTarget()
  if not kind then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetText("Add to a list", 1, 1, 1)
  local names = {}
  for _, x in ipairs(ns.Lists.Containing(kind, id)) do names[#names + 1] = x.list.name end
  if #names > 0 then GameTooltip:AddLine("On " .. table.concat(names, ", "), 0.2, 1, 0.6, true) end
  GameTooltip:AddLine("Your lists are in the Lists view (button at the top).", 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end

function ListView.updateHeaderButton()
  local b = frame and frame.listButton
  if not b then return end
  local kind, id = ListView.headerTarget()
  local show = kind ~= nil and frame.header:IsShown()
  b:SetShown(show)
  if show then b:SetText(#ns.Lists.Containing(kind, id) > 0 and "|cff33ff99On list|r" or "+ List") end
end

function ListView.buildHeaderButton(header)
  local b = ns.Theme.Button(header)
  b:SetSize(70, 20)
  b:SetPoint("TOPRIGHT", header, "TOPRIGHT", 0, -2)
  b:SetText("+ List")
  b:SetScript("OnClick", ListView.headerButtonClick)
  b:SetScript("OnEnter", ListView.headerButtonEnter)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  b:Hide()
  header.name:SetPoint("RIGHT", b, "LEFT", -6, 0) -- long names stop short of the button
  frame.listButton = b
end

---- naming, goals and deleting: the game's popup dialogs (StaticPopup)
function ListView.editBox(dlg) return (dlg.GetEditBox and dlg:GetEditBox()) or dlg.editBox or dlg.EditBox end

function ListView.promptDefault(kind, data)
  local l = data and data.listId and ns.Lists.Get(data.listId)
  if kind == "rename" and l then return l.name end
  if kind == "share" and l then return ns.Lists.Export(l.id) or "" end
  if kind == "goal" and l then
    local e = ns.Lists.Find(l, "item", data.id)
    return e and e.goal and tostring(e.goal) or ""
  end
  return ""
end

-- What a popup's button does: kind "new" (data may carry a thing to add), "rename", "goal", "delete"
function ListView.accept(kind, data, text)
  local L = ns.Lists
  data = data or {}
  if kind == "new" then
    local l = L.Create(text)
    if not l then return end
    if data.kind then L.Add(l.id, data.kind, data.id)
    elseif frame and frame:IsShown() and state.view == "lists" then ListView.select(l.id) end
  elseif kind == "import" then ListView.import(text)
  elseif kind == "rename" then L.Rename(data.listId, text)
  elseif kind == "goal" then L.SetGoal(data.listId, data.id, text)
  elseif kind == "forget" then UI.forget(data.kind, data.id)
  elseif kind == "delete" then L.Delete(data.listId) end
end

-- A pasted share string becomes a new list (shown when the window is on Lists)
function ListView.import(text)
  local l, n = ns.Lists.Import(text)
  local say = DEFAULT_CHAT_FRAME and function(m) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: " .. m) end or print
  if not l then say("could not import: " .. tostring(n)) return end
  say(string.format("imported the list %s (%d %s)", l.name, n, n == 1 and "entry" or "entries"))
  if frame and frame:IsShown() and state.view == "lists" then
    state.results = ListView.search(state.query)
    ListView.select(l.id)
  end
end

-- Everything on a list on the world map (UI/Tracker.lua works out where: Lists.MapTargets)
function ListView.showOnMap(listId) if ns.Tracker then ns.Tracker.Map(listId) end end

-- Ask for a name or a goal, or confirm a delete. False when the client has no popups.
function ListView.prompt(kind, data)
  if not (StaticPopup_Show and StaticPopupDialogs) then return false end
  local which = "WOOGLE_LIST_" .. string.upper(kind)
  if not StaticPopupDialogs[which] then
    local d = ListView.DIALOGS[kind]
    StaticPopupDialogs[which] = {
      text = d[1], button1 = d[2], button2 = kind ~= "share" and (CANCEL or "Cancel") or nil,
      hasEditBox = kind ~= "delete" and kind ~= "forget",
      maxLetters = kind == "goal" and 4 or (kind == "share" or kind == "import") and ListView.SHARE_LETTERS or ns.Lists.MAX_NAME,
      timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
      OnShow = function(self, dt)
        local eb = ListView.editBox(self)
        if eb then
          eb:SetText(ListView.promptDefault(kind, dt or self.data))
          if eb.HighlightText then eb:HighlightText() end
          if eb.SetFocus then eb:SetFocus() end
        end
      end,
      OnAccept = function(self, dt)
        local eb = ListView.editBox(self)
        ListView.accept(kind, dt or self.data, eb and eb:GetText() or "")
      end,
      EditBoxOnEnterPressed = function(self, dt)
        local p = self:GetParent()
        ListView.accept(kind, dt or (p and p.data), self:GetText())
        if p then p:Hide() end
      end,
      EditBoxOnEscapePressed = function(self) local p = self:GetParent() if p then p:Hide() end end,
    }
  end
  StaticPopup_Show(which, data and data.name or nil, nil, data)
  return true
end

---- the view's sidebar, button and upkeep
function ListView.refreshFilters()
  local lf = frame.listFilters
  if not lf then return end
  if state.list then lf.rename:Enable() lf.delete:Enable() else lf.rename:Disable() lf.delete:Disable() end
  lf.refresh()
  local n, shown = #ns.Lists.All(), #state.results
  lf.count:SetText(n == 0 and "" or ((shown < n and (shown .. " of ") or "") .. n .. (n == 1 and " list" or " lists") .. "  |cff888888" .. ListView.ACTIVE .. "= active list|r"))
end

-- Something on a list changed: redraw the view (or just the header's button).
function ListView.onChange()
  if not frame then return end
  if not (frame:IsShown() and state.view == "lists") then ListView.updateHeaderButton() return end
  state.results = ListView.search(state.query)
  local id = ListView.defaultId()
  if id then ListView.select(id, true) else state.list = nil clearSelectionDisplay() refreshResults() end
end

-- The back button's line for a Lists, NPCs or Zones entry ("" if it is gone); nil for other views
function ListView.historyLine(prev)
  if VIEWS[prev.view] then return VIEWS[prev.view].historyLine(prev) end
  if prev.view == "all" then return "Search: " .. (prev.query or "") .. " |cff888888(All)|r" end
  if prev.view == "lists" then local l = ns.Lists.Get(prev.id) return l and (l.name .. " |cff888888(Lists)|r") or "" end
  if prev.view == "npcs" then local n = DB.GetNpc(prev.id) return n and (n.name .. " |cff888888(NPCs)|r") or "" end
  if prev.view == "zones" then local z = DB.GetZone(prev.id) return z and (z.name .. " |cff888888(Zones)|r") or "" end
  return nil
end

-- The sidebar strip (New list, Import, Rename and Delete over the filters) and the events that change counts and quest status. Called from build().
function ListView.build()
  local lf = UI.buildStrip("lists", {
    count = true, top = 28, apply = function() UI.searchAgain(ListView.search) end,
    tip = "What a list holds, lists in the tracker, and lists with something left to do.",
    filters = {
      UI.choice("lists", "holds", ListView.HOLDS),
      UI.checkFilter("lists", "tracked", "Tracked", "Only lists shown in the tracker."),
      UI.checkFilter("lists", "unfinished", "Unfinished", "Only lists with something left to do: an item short of its goal, or a quest you haven't completed."),
    },
  })
  local function button(text, fn)
    local b = ns.Theme.Button(lf)
    b:SetHeight(22)
    b:SetText(text)
    b:SetScript("OnClick", fn)
    return b
  end
  lf.new = button("New list", function() if not ListView.prompt("new") then ListView.accept("new", nil, "") end end)
  lf.import = button("Import", function() ListView.prompt("import") end)
  lf.rename = button("Rename", function() if state.list then ListView.prompt("rename", { listId = state.list.id }) end end)
  lf.delete = button("Delete", function()
    local l = state.list and ns.Lists.Get(state.list.id)
    if l then ListView.prompt("delete", { listId = l.id, name = l.name }) end
  end)
  lf.new:SetPoint("TOPLEFT", lf, "TOPLEFT", 0, 0)
  lf.import:SetPoint("LEFT", lf.new, "RIGHT", 4, 0)
  lf.rename:SetPoint("LEFT", lf.import, "RIGHT", 4, 0)
  lf.delete:SetPoint("LEFT", lf.rename, "RIGHT", 4, 0)
  local layout = lf.layout
  function lf.layout(w)
    layout(w)
    local quarter = math.floor((w - 12) / 4)
    lf.new:SetWidth(quarter)
    lf.import:SetWidth(quarter)
    lf.rename:SetWidth(quarter)
    lf.delete:SetWidth(quarter)
  end
  frame.listFilters = lf
  -- bags (Have) and the quest log (Status) change while you play: redraw, at most twice a second
  local watch = CreateFrame("Frame")
  for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }) do
    pcall(watch.RegisterEvent, watch, ev)
  end
  watch:SetScript("OnEvent", function()
    if ListView.pending or not frame:IsShown() or state.view ~= "lists" or not state.list then return end
    ListView.pending = true
    C_Timer.After(0.5, function()
      ListView.pending = nil
      if frame:IsShown() and state.view == "lists" and state.list then buildSources() rebuildSourceView(false) end
    end)
  end)
  frame.listWatch = watch
  ns.Lists.OnChange(ListView.onChange)
end

---------------------------------------------------------------- quest graph (Quests view, Graph mode)
-- A "Graph" button by the quest's name switches the Quests view between Details (quest text and
-- the panel grid) and Graph (every linked quest; UI/QuestGraph.lua). The choice is remembered.
function GraphView.on() return frame ~= nil and frame.questGraph ~= nil and db().ui.questMode == "graph" end

-- a quest's box colour: done, ready to turn in, in your log, available (next in its chain) or locked
function GraphView.status(id)
  local s = questStatus(id)
  if s == "done" or s == "ready" or s == "active" then return s end
  return QuestLog.isNext(id, s) and "open" or "locked"
end

function GraphView.render()
  if GraphView.on() and state.view == "quests" and state.quest then ns.QuestGraph.Show(state.quest.id) end
end

function GraphView.setMode(m)
  db().ui.questMode = m
  updateFilterControls()
  if state.quest then
    if m ~= "graph" then
      frame.questText:SetShown(state.quest.text ~= nil and state.view == "quests")
      renderQuestGrid(state.quest)
    end
    GraphView.render()
  end
  GraphView.update()
end

function GraphView.update()
  local b = frame and frame.graphButton
  if not b then return end
  local show = state.view == "quests" and state.quest ~= nil and frame.header:IsShown()
  b:SetShown(show)
  b:SetText(GraphView.on() and "Details" or "Graph")
  frame.header.name:SetPoint("RIGHT", show and b or frame.listButton, "LEFT", -6, 0)
end

-- quest log changes recolour the graph's boxes, at most twice a second
function GraphView.refreshStatus()
  if GraphView.pending or not GraphView.on() then return end
  GraphView.pending = true
  C_Timer.After(0.5, function()
    GraphView.pending = nil
    ns.QuestGraph.RefreshStatus()
  end)
end

function GraphView.buttonClick() GraphView.setMode(GraphView.on() and "details" or "graph") end
function GraphView.buttonEnter(self)
  GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
  if GraphView.on() then
    GameTooltip:SetText("Back to the quest's details", 1, 1, 1)
  else
    GameTooltip:SetText("Quest graph", 1, 1, 1)
    GameTooltip:AddLine("Every quest linked to this one: prerequisites, chain steps, side quests and breadcrumbs, with arrows to what comes next.", 0.8, 0.8, 0.8, true)
  end
  GameTooltip:Show()
end

-- The graph frame (where the quest grid is) and the header button. Called from build().
function GraphView.build(header)
  local QG = ns.QuestGraph
  if not (QG and QG.Create) then return end
  local g = QG.Create(frame)
  g:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
  g:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD_R, BOTTOM_RESERVE)
  frame.questGraph = g
  local cb = QG.callbacks
  cb.select = function(id) selectQuest(id) end
  cb.open = function(id) GraphView.setMode("details") selectQuest(id) end
  cb.menu = function(owner, id) ListView.menu(owner, "quest", id) end
  cb.tooltip = function(_, id) questTooltip(id) end
  cb.status = GraphView.status
  cb.isDone = function(id) return questStatus(id) == "done" end
  local b = ns.Theme.Button(header)
  b:SetSize(70, 20)
  b:SetPoint("RIGHT", frame.listButton, "LEFT", -4, 0)
  b:SetScript("OnClick", GraphView.buttonClick)
  b:SetScript("OnEnter", GraphView.buttonEnter)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  b:Hide()
  frame.graphButton = b
end

---------------------------------------------------------------- the Items sidebar's strip
-- Hide SoD over the item results (Season of Discovery items, made only by SoD recipes). One
-- setting with Created By's checkbox and the Spells sidebar's.
function Spell.setHideSoD(on)
  state.filter.hideSoD = on and true or false
  savePrefs()
  if state.view == "items" then
    state.results = itemSearch(state.query)
    refreshResults()
  elseif state.view == "spells" then
    state.results = Spell.search(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    refreshResults()
  end
  updateFilterControls()
  rebuildSourceView(false)
end

-- Hide SoD as a strip's filter (Items and Spells)
function Spell.hideSoDFilter()
  return { key = "hideSoD", type = "check", label = "Hide SoD", keep = true, own = true,
           tip = "Leave out Season of Discovery recipes and the items only they make: they are in the client's data, but most are not in WoW: Forever.",
           get = function() return state.filter.hideSoD end, set = Spell.setHideSoD }
end

-- The filters' settings (state.filter.slot / armor / level (DB.ITEM_LEVEL_WINDOWS) / myClass; saved in
-- WoogleDB.ui)
ItemFilter.ARMOR = { { "any", "Any armor" }, { "cloth", "Cloth" }, { "leather", "Leather" }, { "mail", "Mail" }, { "plate", "Plate" } }
function ItemFilter.load(ui)
  local f = state.filter
  f.slot = DB.ITEM_SLOTS[ui.itemSlot or ""] and ui.itemSlot or nil
  f.armor = DB.ARMOR_TYPES[ui.itemArmor or ""] and ui.itemArmor or nil
  f.source = DB.ITEM_SOURCES[ui.itemSource or ""] and ui.itemSource or nil
  f.minQuality = (tonumber(ui.itemQuality) or 0) > 0 and tonumber(ui.itemQuality) or nil
  -- (up to 0.14 the level was a checkbox, My level: ui.itemMyLevel)
  f.level = ui.itemLevel or (ui.itemMyLevel and "mine") or nil
  f.myClass = ui.itemMyClass and true or false
end
function ItemFilter.save(ui)
  local f = state.filter
  ui.itemSlot, ui.itemArmor, ui.itemLevel, ui.itemMyLevel, ui.itemMyClass = f.slot, f.armor, f.level, nil, f.myClass or nil
  ui.itemSource, ui.itemQuality = f.source, f.minQuality
end

function ItemFilter.myLevel()
  local lvl = UnitLevel and UnitLevel("player")
  if type(lvl) ~= "number" or (type(issecretvalue) == "function" and issecretvalue(lvl)) or lvl <= 0 then return nil end
  return lvl
end

-- What DB.ItemMatches / DB.FilterItems take
function ItemFilter.spec()
  local f = state.filter
  local lowest, highest = DB.LevelWindow(f.level, ItemFilter.myLevel())
  return { slot = f.slot, armor = f.armor, level = highest, minLevel = lowest,
           classId = f.myClass and Spell.myClass() or nil, hideSoD = f.hideSoD,
           source = f.source, minQuality = f.minQuality }
end

-- No text, but a slot, armor type or source: the list is every item of it (required level on the right)
function ItemFilter.browsing()
  local f = state.filter
  return state.view == "items" and (f.slot ~= nil or f.armor ~= nil or f.source ~= nil)
end
function ItemFilter.rightText(item)
  local lvl = item.requiredLevel or 0
  return lvl > 0 and ("|cff888888Lvl " .. lvl .. "|r") or ""
end

ItemFilter.SLOT_FIRST = { { "any", "Any slot or type" } }
-- a slot's or category's name; `first`: the choices before the groups
function ItemFilter.slotLabel(key, first)
  for _, g in ipairs(DB.ITEM_SLOT_GROUPS) do
    for _, c in ipairs(g[2]) do if c[1] == key then return c[2] end end
  end
  return labelOf(first or ItemFilter.SLOT_FIRST, key)
end

-- The slot and category dropdown: any, then a submenu per group (armor and jewelry, weapons,
-- consumables, ...; the client's menu); without it a button that cycles through them all.
function ItemFilter.slotDropdown(parent, get, set, first, groups)
  first, groups = first or ItemFilter.SLOT_FIRST, groups or DB.ITEM_SLOT_GROUPS
  local flat = {}
  for _, c in ipairs(first) do flat[#flat + 1] = c end
  for _, g in ipairs(groups) do for _, c in ipairs(g[2]) do flat[#flat + 1] = c end end
  if DropdownButtonMixin then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      ns.Theme.Dropdown(dd)
      dd:SetupMenu(function(_, root)
        for _, c in ipairs(first) do root:CreateRadio(c[2], function() return get() == c[1] end, function() set(c[1]) end) end
        for _, g in ipairs(groups) do
          local sub = root:CreateButton(g[1])
          for _, c in ipairs(g[2]) do
            sub:CreateRadio(c[2], function() return get() == c[1] end, function() set(c[1]) end)
          end
        end
      end)
      dd.Refresh = function(self)
        if self.SetDefaultText then self:SetDefaultText(ItemFilter.slotLabel(get(), first)) end
        if self.Update then self:Update() end
      end
      return dd
    end
  end
  return makeChoiceDropdown(parent, flat, get, set)
end

-- A checkbox with a label and a tooltip
function ItemFilter.check(parent, label, tip, onClick)
  local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
  cb:SetSize(22, 22)
  ns.Theme.Check(cb)
  cb.label = cb:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  cb.label:SetPoint("LEFT", cb, "RIGHT", 1, 0)
  cb.label:SetText(label)
  cb:SetScript("OnClick", onClick)
  cb:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(label, 1, 1, 1)
    GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return cb
end

-- The Items strip: slot or category and armor; source and quality; required level; My class and Hide SoD
function ItemFilter.build()
  local s = state.filter
  local function of(key, field, default, choices)
    return { key = key, type = "choice", choices = choices, default = default,
             get = function() return s[field] or default end, set = function(v) s[field] = v ~= default and v or nil end }
  end
  local function check(key, label, tip)
    return { key = key, type = "check", label = label, tip = tip,
             get = function() return s[key] end, set = function(v) s[key] = v and true or false end }
  end
  local slot = of("slot", "slot", "any")
  slot.make, slot.label = ItemFilter.slotDropdown, function() return ItemFilter.slotLabel(s.slot) end
  frame.itemFilters = UI.buildStrip("items", {
    split = 0.4, apply = function() UI.searchAgain(itemSearch) end,
    tip = "Slot or kind of item, armor type, source, quality, required level and your class. With no text in the search box, a slot or kind, armor type or source lists every item of it.",
    filters = {
      slot, of("armor", "armor", "any", ItemFilter.ARMOR),
      of("source", "source", "any", DB.ITEM_SOURCE_CHOICES), of("quality", "minQuality", 0, DB.ITEM_QUALITY_CHOICES),
      of("level", "level", "any", DB.ITEM_LEVEL_WINDOWS),
      check("myClass", "My class", "Only items your class can use: weapons it can learn, armor it can wear, and items made for other classes left out."),
      Spell.hideSoDFilter(),
    },
  })
end
function ItemFilter.refresh() if frame.itemFilters then frame.itemFilters.refresh() end end

---------------------------------------------------------------- Objects and Spells views
-- Two views on the plan of NPCs and Zones, plugged in through VIEWS. Each module has LABEL (its
-- tabs' label key in KINDS), PREF (where its sidebar filter V.filter is saved in WoogleDB.ui),
-- FRAME (the sidebar strip's key on the window frame),
-- search(text), resultRow(row, r), resultTooltip(id), select(id, restoring), selectedId(),
-- hasKind(kind), rows(kind), note(filtered), emptyText(), buildFilters() (sets V.filters, the strip:
-- UI.buildViewFilters), refreshFilters(), historyLine(entry), headerClick(button), headerTooltip()
-- and open(id) (from any view; one back step returns).

-- Such a view's strip: V.filter (what it lists) first, then `more` filters
function UI.buildViewFilters(V, view, choices, tip, more)
  local filters = { { key = "kind", type = "choice", choices = choices, default = "all",
                      get = function() return V.filter end, set = function(v) V.filter = v end } }
  for _, f in ipairs(more) do filters[#filters + 1] = f end
  V.filters = UI.buildStrip(view, { count = true, tip = tip, filters = filters,
                                    apply = function() UI.searchAgain(V.search) end })
  frame[V.FRAME] = V.filters
end

---- Objects: chests, herbs, mining veins and quest objects (DB.GetObjects)
Obj.LABEL, Obj.PREF, Obj.FRAME, Obj.filter = "objLabel", "objFilter", "objectFilters", "all"
Obj.FILTERS = { { "all", "All objects" }, { "chest", "Containers" }, { "herb", "Herbs" }, { "mining", "Mining veins" }, { "quest", "Quest objects" } }
Obj.ICON = { herb = "Interface\\Icons\\INV_Misc_Flower_02", mining = ICON_OBJ, chest = "Interface\\Icons\\INV_Box_01",
             quest = "Interface\\Icons\\INV_Misc_Note_02" }
Obj.COLOR = { herb = "7fd67f", mining = "e0a060", chest = "ffd100", quest = "ffff80" }
Obj.LIST_DIST_MAX = 400 -- distances for lists up to this long (a kind's list; every object is too many)

function Obj.selectedId() return Obj.sel and Obj.sel.id end

-- Results for the sidebar: a name search keeps its ranking; with no name, every object of the
-- filter's kind, nearest first. Names several objects share ("Battered Chest") say where each is.
function Obj.search(text)
  local q = text or ""
  local list = q:match("^%s*$") ~= nil
  local results = Search.FindObjects(q, not list and 200 or nil, Obj.filter, Obj.pred())
  local from = playerPosition()
  if from and #results <= Obj.LIST_DIST_MAX then
    for _, r in ipairs(results) do
      r.obj = DB.GetObject(r.id)
      r.dist, r.distMap = DB.DistanceTo(r.obj, from)
    end
  end
  if list and from and #results <= Obj.LIST_DIST_MAX then
    table.sort(results, function(a, b)
      if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
      if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
      if a.name ~= b.name then return a.name < b.name end
      return a.id < b.id
    end)
  end
  local count = {}
  for _, r in ipairs(results) do count[r.name] = (count[r.name] or 0) + 1 end
  for _, r in ipairs(results) do r.shared = count[r.name] > 1 end
  return results
end

function Obj.resultRow(row, r)
  local kind = r.entry and r.entry.kind
  local where = r.shared and (" |cff888888" .. DB.DescribeLocation(r.obj or DB.GetObject(r.id)) .. "|r") or ""
  row.left:SetText("|cff" .. (Obj.COLOR[kind] or "ffffff") .. r.name .. "|r" .. originTag(r.entry) .. where)
  row.right:SetText(r.dist and ((r.distMap == state.here and "" or "|cff999999") .. DB.FormatDistance(r.dist) .. (r.distMap == state.here and "" or "|r")) or "")
  if Obj.sel and Obj.sel.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

function Obj.resultTooltip(id)
  sourceTooltip({ id = id, isObject = true, inNpcView = true })
  local kind = DB.ObjectKind(id)
  if kind then GameTooltip:AddLine(DB.OBJECT_KINDS[kind], 0.6, 0.6, 0.6) end
end

-- Have you looted it (My Data)?
function Obj.hasLoot(id)
  local R = recorder()
  return R ~= nil and R.HasSourceData("objs", id)
end

function Obj.hasKind(kind)
  local d = Obj.data
  if not d then return false end
  if kind == "oloot" then return #d.loot > 0 end
  if kind == "ospawns" then return next(d.obj.spawns or {}) ~= nil or #(d.obj.instances or {}) > 0 end
  if kind == "quests" then return #d.quests.starts + #d.quests.ends + #d.quests.objective > 0 end
  return false
end

-- Show an object (Objects view). Records the previous selection for the back button unless restoring.
function Obj.select(id, restoring)
  if not restoring and (not Obj.sel or Obj.sel.id ~= id) then pushHistory() end
  local o = id and DB.GetObject(id)
  local kind = o and DB.ObjectKind(id)
  Obj.sel = o and { id = id, name = o.name, kind = kind } or nil
  updateBackButton()
  if not o then
    Obj.data = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  Obj.data = { obj = o, loot = DB.GetNpcLoot(id, "objs"), quests = DB.QuestsForObject(id) }
  frame.header:Show()
  frame.header.icon:SetTexture(Obj.ICON[kind] or ICON_OBJ)
  frame.header.name:SetText(o.name .. originTag(o, true))
  local parts = { "|cff" .. (Obj.COLOR[kind] or "ffffff") .. (DB.OBJECT_KINDS[kind] or "Object") .. "|r", DB.DescribeLocation(o) }
  local from = playerPosition()
  local dist = from and DB.DistanceTo(o, from)
  if dist then parts[#parts + 1] = DB.FormatDistance(dist) end
  if o.eventName then parts[#parts + 1] = "|cff" .. EVENT_HEX .. o.eventName .. "|r" end
  local mine = Obj.hasLoot(id)
  if mine then
    local R = recorder()
    local opened, ago = R.GetLooted("objs", id), fmtAgo(R.LastUpdated("obj", id))
    parts[#parts + 1] = "|cff33ccff" .. (opened > 0 and ("you opened " .. opened) or "in My Data") .. (ago ~= "" and (", " .. ago) or "") .. "|r"
  end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map" .. (mine and "  ·  right-click: My Data" or "") .. "|r")
  selectKind(layoutTabs(Obj.hasKind, state.kind))
  refreshResults()
end

-- Rows of the selected object's tab (buildSources)
function Obj.rows(kind)
  local d = Obj.data
  if not d then return end
  if kind == "oloot" then
    for i, x in ipairs(d.loot) do
      local e = enrichItemRef(x)
      e.npcItem, e.fromRecord, e.seen, e.looted, e.classicChance, e.recordedOnly = true, x.fromRecord, x.seen, x.looted, x.classicChance, x.recordedOnly
      e.fromCommunity, e.cSeen, e.cLooted, e.cPlayers = x.fromCommunity, x.cSeen, x.cLooted, x.cPlayers
      e.level, e.levelText = 0, ""
      state.all[i] = e
    end
  elseif kind == "ospawns" then
    -- a row per zone it spawns in (the nearest point's distance), and per instance it is inside
    local from = playerPosition()
    for uiMap, pts in pairs(d.obj.spawns or {}) do
      local name, n = DB.GetMapName(uiMap), DB.PointCount(pts)
      local e = { id = uiMap, isSpawnZone = true, uiMap = uiMap, points = n, zones = {}, located = true, rankName = "",
                  name = name, lname = string.lower(name), level = 0, levelText = "",
                  zone = tostring(n), zoneSort = string.format("%05d", n), chance = 0, rightText = "",
                  entity = { spawns = { [uiMap] = pts } } }
      setDistance(e, from)
      state.all[#state.all + 1] = e
    end
    for _, area in ipairs(d.obj.instances or {}) do
      local inst = DB.GetInstance(area)
      local name = "Inside " .. (inst and inst.name or ("instance " .. area))
      state.all[#state.all + 1] = { id = -area, isSpawnZone = true, uiMap = inst and inst.parentUiMap, zones = {}, located = true, rankName = "",
                                    name = name, lname = string.lower(name), level = 0, levelText = "", zone = "", zoneSort = "",
                                    chance = 0, rightText = "" }
    end
  elseif kind == "quests" then
    local n = 0
    for _, q in ipairs(d.quests.starts) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "starts") end
    for _, q in ipairs(d.quests.ends) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "ends") end
    for _, q in ipairs(d.quests.objective) do n = n + 1 state.all[n] = enrichQuestRef(q, nil, n, "objective") end
  end
end

function Obj.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then return "Nothing known of this kind." end
  if k == "ospawns" then return string.format("%d places%s. Click one to show its spawn points on the map.", n, filtered) end
  if k == "quests" then return string.format("%d quests%s. Click a quest to open it.", n, filtered) end
  return string.format("%d items%s. Click an item to look it up.%s", n, filtered, legend(state.all, "loot"))
end

function Obj.emptyText()
  return (state.query == "" and Obj.filter == "all") and "No objects known." or "No object matches."
end

-- The filters besides the kind, as a test on a DB.GetObjects entry (nil: none on)
function Obj.pred()
  local m, tests = UI.more("objects"), {}
  if m.new then tests[1] = function(e) return e.isNewInForever end end
  if m.starts then tests[#tests + 1] = function(e) return DB.ObjectStartsQuest(e.id) end end
  local place = UI.placeTest(m.place, DB.ZoneObjects, DB.ObjectPlace)
  if place then tests[#tests + 1] = function(e) return place(e.id) end end
  return UI.allOf(tests)
end
function Obj.buildFilters()
  UI.buildViewFilters(Obj, "objects", Obj.FILTERS, "Containers, herbs, veins or quest objects, where they are, and whether they start a quest.", {
    UI.choice("objects", "place", UI.PLACES),
    UI.checkFilter("objects", "starts", "Starts a quest", "Only objects that start a quest, such as wanted posters."),
    UI.checkFilter("objects", "new", "New", "Only objects that are new in WoW: Forever."),
  })
end

function Obj.refreshFilters()
  local f = Obj.filters
  if not f then return end
  f.refresh()
  local n = #state.results
  local nearest = state.query:match("^%s*$") and state.here ~= nil and n <= Obj.LIST_DIST_MAX
  f.count:SetText(n == 0 and "" or (n .. (n == 1 and " object" or " objects") .. (nearest and ", nearest first" or "")))
end

function Obj.historyLine(prev)
  local o = DB.GetObject(prev.id)
  return o and (o.name .. " |cff888888(Objects)|r") or ""
end

function Obj.headerClick(button)
  local id = Obj.sel.id
  if button == "RightButton" then
    if Obj.hasLoot(id) then Obj.openLoot(id) end
    return
  end
  Npc.showOnMap(id, true)
end

function Obj.headerTooltip() return false end

-- From any view: open an object in the Objects view (one back step returns).
function Obj.open(id)
  pushHistory()
  setView("objects")
  state.query = tostring(id)
  setSearchText(state.query)
  state.results = Obj.search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  Obj.select(id, true)
  updateBackButton()
end

-- From the Objects view: the same object in My Data (its name as the search; one back step returns).
function Obj.openLoot(id)
  pushHistory()
  setView("mobs")
  local ent = sourceEntity("obj", id)
  state.query = ent and ent.name or ""
  setSearchText(state.query)
  state.results = mobSearch(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  selectMob("obj", id, true)
  updateBackButton()
end

-- The object a list row stands for, if any (a click opens it in the Objects view).
function Obj.ofRow(e)
  if e.isObject and e.entity then return e.id end
  if (e.isObjective or e.isGiver) and e.objKind == "object" then return e.id end
  return nil
end

-- Right-click an object's row: show it on the map (a menu where the client has them).
function Obj.rowMenu(owner, id)
  if not ListView.hasMenus() then Npc.showOnMap(id, true) return end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    root:CreateButton("Show on map", function() Npc.showOnMap(id, true) end)
  end)
end

-- A Spawns row: pin the object, then open that zone's map
function Obj.showZone(e)
  if Obj.sel then Npc.showOnMap(Obj.sel.id, true) end
  openZoneMap(e.uiMap)
end

function Obj.spawnTooltip(e)
  GameTooltip:SetText(e.name, 1, 0.82, 0)
  if e.points then GameTooltip:AddLine(e.points .. (e.points == 1 and " spawn point" or " spawn points"), 1, 1, 1) end
  distanceLine(e)
  GameTooltip:AddLine("Click to show them on the map", 0.5, 0.8, 1)
end

---- Spells: what trainers teach and every recipe (DB.GetSpells)
Spell.LABEL, Spell.PREF, Spell.FRAME, Spell.filter = "spellLabel", "spellFilter", "spellFilters", "all"
Spell.ICON = "Interface\\Icons\\INV_Misc_Book_09"

function Spell.selectedId() return Spell.sel and Spell.sel.id end

-- The filter's choices: all, your class, each class, each profession, riding, pet training
function Spell.choices()
  local out = { { "all", "All spells" }, { "mine", "Your class" } }
  local classes, profs, other = {}, {}, {}
  for _, s in ipairs(DB.GetSpells()) do
    if s.kind == "class" and s.classId then classes[s.classId] = true
    elseif s.kind == "profession" and s.skillLine then profs[s.skillLine] = true
    elseif s.kind then other[s.kind] = true end
  end
  local list = {}
  for id in pairs(classes) do list[#list + 1] = id end
  table.sort(list)
  for _, id in ipairs(list) do out[#out + 1] = { "class:" .. id, DB.CLASS_NAMES[id] or ("Class " .. id) } end
  list = {}
  for id in pairs(profs) do list[#list + 1] = { "prof:" .. id, DB.GetProfessionName(id) } end
  table.sort(list, function(a, b) return a[2] < b[2] end)
  for _, c in ipairs(list) do out[#out + 1] = c end
  for _, k in ipairs({ "riding", "pet", "other" }) do
    if other[k] then out[#out + 1] = { k, DB.SPELL_KIND_NAMES[k] } end
  end
  return out
end

function Spell.myClass()
  if not UnitClass then return nil end
  local _, _, id = UnitClass("player")
  if type(issecretvalue) == "function" and issecretvalue(id) then return nil end
  return id
end

-- The sidebar filter as a test on a spell (nil: every spell)
-- (Hide SoD, the setting Created By's checkbox shares, leaves out Season of Discovery recipes)
Spell.LEARN = { { "any", "Learned anywhere" }, { "trainer", "From a trainer" }, { "recipe", "Not from a trainer" } }
Spell.KNOWN = { { "any", "Learned or not" }, { "unknown", "Not learned yet" }, { "now", "Learnable now" }, { "known", "Already learned" } }
function Spell.pred()
  local m, tests = UI.more("spells"), { Spell.kindPred() }
  if state.filter.hideSoD then tests[#tests + 1] = function(s) return not s.isSoD end end
  if m.learn == "trainer" then tests[#tests + 1] = function(s) return s.trained end
  elseif m.learn == "recipe" then tests[#tests + 1] = function(s) return not s.trained end end
  if m.new then tests[#tests + 1] = function(s) return s.isNew end end
  local lvl = m.myLevel and ItemFilter.myLevel()
  if lvl then tests[#tests + 1] = function(s) return (s.level or 0) <= lvl end end
  if m.known then
    local me = m.known == "now" and { level = ItemFilter.myLevel(), classId = Spell.myClass(), skills = DB.MySkills() }
    local want = m.known == "known"
    tests[#tests + 1] = function(s) return (not me or DB.CanLearnSpell(s, me)) and (DB.IsSpellKnown(s.id) == true) == want end
  end
  return UI.allOf(tests)
end
function Spell.kindPred()
  local f = Spell.filter
  if f == "all" then return nil end
  if f == "mine" then
    local id = Spell.myClass()
    return function(s) return s.kind == "class" and s.classId == id end
  end
  local k, arg = f:match("^(%a+):?(%d*)$")
  arg = tonumber(arg)
  if k == "class" then return function(s) return s.kind == "class" and s.classId == arg end end
  if k == "prof" then return function(s) return s.kind == "profession" and s.skillLine == arg end end
  return function(s) return s.kind == k end
end

-- The level or skill a spell is learned at (0 unknown)
function Spell.levelOf(s)
  if s.kind == "profession" then return s.learnAt or s.skillValue or s.level or 0 end
  return s.level or 0
end

-- Results for the sidebar: a name search keeps its ranking; with no name, every spell of the
-- filter in learning order (all spells: by name).
function Spell.search(text)
  local q = text or ""
  local list = q:match("^%s*$") ~= nil
  local results = Search.FindSpells(q, not list and 200 or nil, Spell.pred())
  if list and Spell.filter ~= "all" then
    table.sort(results, function(a, b)
      local la, lb = Spell.levelOf(a.entry), Spell.levelOf(b.entry)
      if la ~= lb then return la < lb end
      if a.name ~= b.name then return a.name < b.name end
      return a.id < b.id
    end)
  end
  return results
end

-- "Fireball (Rank 3)"; a recipe in the colour of what it makes
-- (" New": a recipe new in WoW: Forever; " SoD": one from Season of Discovery, likely not in Forever;
-- as the quest lists and Created By mark them). noTag: without that mark (the header says it).
function Spell.label(s, noTag)
  local r = s.recipe and DB.GetRecipe(s.id)
  local item = r and r.createdItem and DB.GetItem(r.createdItem)
  return (item and qcolor(s.name, item.quality) or s.name) .. (s.rank and (" |cff888888(" .. s.rank .. ")|r") or "")
    .. (noTag and "" or Spell.tag(r))
end

-- " New" / " SoD" after a recipe's name ("" for anything else)
function Spell.tag(r) return originTag(r) end

-- "Mage 12", "Blacksmithing 125", "Riding 40"
function Spell.context(s)
  local lv = Spell.levelOf(s)
  return DB.SpellCategory(s) .. (lv > 0 and (" " .. lv) or "")
end

function Spell.resultRow(row, r)
  row.left:SetText(Spell.label(r.entry))
  row.right:SetText("|cff888888" .. Spell.context(r.entry) .. "|r")
  if Spell.sel and Spell.sel.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

function Spell.icon(id)
  local tex = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id)
  if not tex and GetSpellTexture then tex = GetSpellTexture(id) end
  if tex and not (type(issecretvalue) == "function" and issecretvalue(tex)) then return tex end
  local r = DB.GetRecipe(id)
  if r and r.createdItem then return itemIcon(r.createdItem) end
  return Spell.ICON
end

function Spell.link(id)
  local link = C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(id)
  if not link and GetSpellLink then link = GetSpellLink(id) end
  return link
end

-- The game's tooltip for the spell (a recipe's own), then where it is learned
function Spell.tooltip(id, hint)
  local s = DB.GetSpell(id)
  if not s then return end
  local r = s.recipe and DB.GetRecipe(id)
  if r then
    recipeTooltip({ recipe = r, isMade = true, noHint = true })
  elseif not (GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, id)) then
    GameTooltip:SetText(s.name .. (s.rank and (" (" .. s.rank .. ")") or ""), 1, 1, 1)
  end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(Spell.context(s), 1, 0.82, 0)
  if s.trained then
    local n = #DB.TrainersOf(id)
    GameTooltip:AddDoubleLine("Taught by " .. n .. (n == 1 and " trainer" or " trainers"),
      (s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "free", 1, 1, 1, 1, 1, 1)
    if (s.level or 0) > 0 then GameTooltip:AddLine("Requires level " .. s.level, 1, 1, 1) end
  end
  if hint then GameTooltip:AddLine(hint, 0.5, 0.8, 1) end
end

function Spell.resultTooltip(id) Spell.tooltip(id, "Click to open") end

function Spell.hasKind(kind)
  local d = Spell.data
  if not d then return false end
  if kind == "strainers" then return #d.trainers > 0 end
  if kind == "srecipe" then return d.recipe ~= nil end
  if kind == "quests" then return #d.quests > 0 end
  return false
end

-- Show a spell (Spells view). Records the previous selection for the back button unless restoring.
function Spell.select(id, restoring)
  if not restoring and (not Spell.sel or Spell.sel.id ~= id) then pushHistory() end
  local s = id and DB.GetSpell(id)
  Spell.sel = s and { id = id, name = s.name } or nil
  updateBackButton()
  if not s then
    Spell.data = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  local r = s.recipe and DB.GetRecipe(id) or nil
  Spell.data = { spell = s, recipe = r, trainers = DB.SpellTrainers(id), quests = DB.QuestsForSpell(id) }
  frame.header:Show()
  frame.header.icon:SetTexture(Spell.icon(id))
  frame.header.name:SetText(Spell.label(s, true) .. originTag(r, true))
  local parts = { "|cffffd100" .. DB.SpellCategory(s) .. "|r" }
  if s.kind == "profession" then
    local lv = Spell.levelOf(s)
    if lv > 0 then parts[#parts + 1] = "skill " .. lv end
  elseif (s.level or 0) > 0 then
    parts[#parts + 1] = "level " .. reqText(s.level)
  end
  if s.trained then
    local n = #Spell.data.trainers
    parts[#parts + 1] = ((s.cost or 0) > 0 and DB.FormatMoney(s.cost) or "free") .. " at " .. n .. (n == 1 and " trainer" or " trainers")
  end
  if r and r.teachItem then parts[#parts + 1] = "from a recipe item" end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888shift-click: link|r")
  selectKind(layoutTabs(Spell.hasKind, state.kind))
  refreshResults()
end

-- Rows of the selected spell's tab (buildSources)
function Spell.rows(kind)
  local d = Spell.data
  if not d then return end
  if kind == "strainers" then
    local from = playerPosition()
    for _, t in ipairs(d.trainers) do
      local e = enrich({ id = t.id, chance = t.cost }, false, from)
      e.chance, e.rightText = t.cost, t.cost > 0 and DB.FormatMoney(t.cost) or "|cff888888free|r"
      e.farmable = nil
      if e.entity and DB.IsOtherFaction(e.entity) then
        e.otherFaction = true
        e.name = e.name .. " |cffff5555(other faction)|r"
      end
      state.all[#state.all + 1] = e
    end
  elseif kind == "srecipe" then
    local r = d.recipe
    local function add(id, count, role, order)
      local e = enrichItemRef({ id = id, min = count, max = count })
      e.isItemRef, e.isReward = nil, true
      e.level, e.levelText = count or 0, (count and count > 0) and tostring(count) or ""
      e.zone, e.zoneSort, e.order, e.chance, e.rightText = role, tostring(order), order, 0, ""
      state.all[#state.all + 1] = e
    end
    if r.createdItem then add(r.createdItem, r.createdCount, "|cff33ff99makes|r", 1) end
    for i, rg in ipairs(r.reagents) do add(rg.id, rg.count, "reagent", 10 + i) end
    if r.teachItem then add(r.teachItem, nil, "|cffffd100teaches it|r", 100) end
  elseif kind == "quests" then
    for i, q in ipairs(d.quests) do state.all[i] = enrichQuestRef(q, nil, i, "reward") end
  end
end

function Spell.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then return "Nothing known of this kind." end
  if k == "strainers" then
    return string.format("%d trainers%s (Classic trainer data). Sort by Dist for the nearest. Click one to open it in NPCs; right-click for the map.", n, filtered)
  end
  if k == "quests" then return string.format("%d quests%s whose reward teaches or casts it. Click a quest to open it.", n, filtered) end
  return "What it makes, its reagents and the recipe item that teaches it. Click an item to look it up; shift-click to link it."
end

function Spell.emptyText() return "No spell matches." end

function Spell.buildFilters()
  local known = UI.choice("spells", "known", Spell.KNOWN)
  known.full = true
  UI.buildViewFilters(Spell, "spells", Spell.choices(), "The class or profession, how it is learned, whether you know it, and your level. Learnable now: your class's spells at your level, and your professions' at your skill (a recipe that no trainer teaches still needs its item).", {
    UI.choice("spells", "learn", Spell.LEARN), known,
    UI.checkFilter("spells", "myLevel", "My level", "Only what you can learn at your level. Recipes without a required level always show."),
    UI.checkFilter("spells", "new", "New", "Only recipes that are new in WoW: Forever."),
    Spell.hideSoDFilter(),
  })
end

function Spell.refreshFilters()
  local f = Spell.filters
  if not f then return end
  f.refresh()
  local n = #state.results
  f.count:SetText(n == 0 and "" or (n .. (n == 1 and " spell" or " spells")))
end

function Spell.historyLine(prev)
  local s = DB.GetSpell(prev.id)
  return s and (s.name .. (s.rank and (" (" .. s.rank .. ")") or "") .. " |cff888888(Spells)|r") or ""
end

function Spell.headerClick()
  local link = IsModifiedClick("CHATLINK") and Spell.link(Spell.sel.id)
  if link then ChatEdit_InsertLink(link) end
end

function Spell.headerTooltip()
  Spell.tooltip(Spell.sel.id)
  return true
end

-- From any view: open a spell in the Spells view (one back step returns).
function Spell.open(id)
  pushHistory()
  setView("spells")
  state.query = tostring(id)
  setSearchText(state.query)
  state.results = Spell.search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  Spell.select(id, true)
  updateBackButton()
end

-- From any view: list one kind of spells in the Spells view ("prof:197", "class:8"; Spell.choices).
function Spell.openKind(filter)
  pushHistory()
  Spell.filter = filter
  savePrefs()
  Spell.sel, Spell.data = nil, nil
  setView("spells")
  state.query = ""
  setSearchText("")
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  state.results = Spell.search("")
  clearSelectionDisplay()
  refreshResults()
  updateBackButton()
end

---- Factions: where to gain (or lose) reputation (DB.GetFactions: kills and quest rewards)
Rep.LABEL, Rep.PREF, Rep.FRAME, Rep.filter = "repLabel", "repFilter", "repFilters", "all"
Rep.FILTERS = { { "all", "All factions" }, { "kills", "Gained by killing" }, { "quests", "Gained by quests" }, { "rewards", "With rewards" } }
Rep.STANDINGS = { { "any", "Any standing" }, { "known", "Factions you have met" }, { "below", "Not exalted yet" }, { "friendly", "Friendly or better" },
                  { "hostile", "Unfriendly or worse" }, { "exalted", "Exalted" } }
-- Does a standing (1 Hated .. 8 Exalted, nil unknown) pass the Standing filter?
function Rep.standingPasses(want, st)
  if want == "any" then return true end
  if not st then return false end
  return want == "known" or (want == "below" and st < 8) or (want == "friendly" and st >= 5) or (want == "hostile" and st <= 3) or (want == "exalted" and st == 8)
end
Rep.ICON = "Interface\\Icons\\INV_Shirt_GuildTabard_01"
-- standing colours, Hated .. Exalted
Rep.HEX = { "cc2222", "ff3333", "ee6622", "ffff00", "33ff33", "33ff99", "33ffcc", "33ccff" }

function Rep.selectedId() return Rep.sel and Rep.sel.id end

-- your side: 1 Alliance, 2 Horde, nil unknown
function Rep.mySide()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  if type(issecretvalue) == "function" and issecretvalue(f) then return nil end
  return f == "Alliance" and 1 or f == "Horde" and 2 or nil
end

-- "Friendly" in its colour, "Friendly 1200/6000" with progress; "" when the client doesn't know it
function Rep.standingText(fid, withProgress)
  local r, cur, max = DB.FactionStanding(fid)
  if not r or not DB.STANDING[r] then return "" end
  return "|cff" .. Rep.HEX[r] .. DB.STANDING[r] .. ((withProgress and cur and max) and (" " .. cur .. "/" .. max) or "") .. "|r"
end

-- "+25" in green, "-25" in red, grey when `grey`
function Rep.valueText(v, grey)
  local s = (v > 0 and "+" or "") .. v
  if grey then return "|cff888888" .. s .. "|r" end
  return (v > 0 and "|cff40ff40" or "|cffff5050") .. s .. "|r"
end

-- Results for the sidebar: every faction (or those you gain by killing) by name, or ranked by a
-- name; an id finds that faction.
function Rep.search(text)
  local q = text or ""
  local id = tonumber(q:match("^%s*(%d+)%s*$") or "")
  if id then
    local f = DB.GetFaction(id)
    return f and { { id = f.id, name = f.name, score = 3, entry = f } } or {}
  end
  local list, want = {}, UI.more("factions").standing or "any"
  for _, f in ipairs(DB.GetFactions()) do
    local ok = (Rep.filter ~= "kills" or f.gain > 0) and (Rep.filter ~= "rewards" or #f.rewards > 0) and (Rep.filter ~= "quests" or #f.quests > 0)
      and (want == "any" or Rep.standingPasses(want, (DB.FactionStanding(f.id))))
    if ok then list[#list + 1] = { id = f.id, name = f.name, entry = f } end
  end
  return Search.Rank(list, q, 200)
end

function Rep.resultRow(row, r)
  local f = r.entry or DB.GetFaction(r.id)
  row.left:SetText(r.name)
  local st = Rep.standingText(r.id)
  row.right:SetText(st ~= "" and st or (f and f.gain > 0 and ("|cff888888+" .. f.gain .. " a kill|r") or ""))
  if Rep.sel and Rep.sel.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

function Rep.tooltip(id, hint)
  local f = DB.GetFaction(id)
  if not f then return end
  GameTooltip:SetText(f.name, 1, 1, 1)
  local st = Rep.standingText(id, true)
  if st ~= "" then GameTooltip:AddLine("You: " .. st, 1, 1, 1) end
  local gain = 0
  for _, m in ipairs(f.mobs) do if m.value > 0 then gain = gain + 1 end end
  if gain > 0 then GameTooltip:AddLine(gain .. (gain == 1 and " mob gives" or " mobs give") .. " reputation per kill, up to +" .. f.gain, 1, 0.82, 0) end
  if #f.quests > 0 then GameTooltip:AddLine(#f.quests .. (#f.quests == 1 and " quest changes" or " quests change") .. " it", 1, 0.82, 0) end
  if #f.rewards > 0 then GameTooltip:AddLine(#f.rewards .. (#f.rewards == 1 and " item needs" or " items need") .. " a standing with it", 1, 0.82, 0) end
  if hint then GameTooltip:AddLine(hint, 0.5, 0.8, 1) end
end

function Rep.resultTooltip(id) Rep.tooltip(id, "Click to open") end

-- the All page's line under a faction: your standing, then the most a kill gives
function Rep.context(id)
  local f = DB.GetFaction(id)
  if not f then return "" end
  local parts = {}
  local st = Rep.standingText(id)
  if st ~= "" then parts[#parts + 1] = st end
  if f.gain > 0 then parts[#parts + 1] = "up to +" .. f.gain .. " a kill" end
  if #f.quests > 0 then parts[#parts + 1] = #f.quests .. (#f.quests == 1 and " quest" or " quests") end
  if #f.rewards > 0 then parts[#parts + 1] = #f.rewards .. (#f.rewards == 1 and " reward" or " rewards") end
  return table.concat(parts, " · ")
end

-- the faction's mobs that apply to your side
function Rep.mobsFor(f)
  local side, out = Rep.mySide(), {}
  for _, m in ipairs(f.mobs) do if DB.RepAppliesTo(m, side) then out[#out + 1] = m end end
  return out
end

function Rep.hasKind(kind)
  local d = Rep.data
  if not d then return false end
  if kind == "rmobs" then return #d.mobs > 0 end
  if kind == "rquests" then return #d.f.quests > 0 end
  if kind == "rrewards" then return #d.f.rewards > 0 end
  return false
end

-- Show a faction (Factions view). Records the previous selection for the back button unless restoring.
function Rep.select(id, restoring)
  if not restoring and (not Rep.sel or Rep.sel.id ~= id) then pushHistory() end
  local f = DB.GetFaction(id)
  Rep.sel = f and { id = id, name = f.name } or nil
  updateBackButton()
  if not f then
    Rep.data = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  Rep.data = { f = f, mobs = Rep.mobsFor(f) }
  frame.header:Show()
  frame.header.icon:SetTexture(Rep.ICON)
  frame.header.name:SetText(f.name)
  local parts = { "|cffffd100Faction|r" }
  local st = Rep.standingText(id, true)
  if st ~= "" then parts[#parts + 1] = st end
  local best = Rep.data.mobs[1]
  if best and best.value > 0 then parts[#parts + 1] = "up to +" .. best.value .. " a kill" end
  local nm, nq = #Rep.data.mobs, #f.quests
  if nm > 0 then parts[#parts + 1] = nm .. (nm == 1 and " mob" or " mobs") end
  if nq > 0 then parts[#parts + 1] = nq .. (nq == 1 and " quest" or " quests") end
  local nr = #f.rewards
  if nr > 0 then parts[#parts + 1] = nr .. (nr == 1 and " reward" or " rewards") end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: your reputation|r")
  selectKind(layoutTabs(Rep.hasKind, state.kind))
  refreshResults()
end

-- Rows of the selected faction's tab (buildSources)
function Rep.rows(kind)
  local d = Rep.data
  if not d then return end
  local standing = DB.FactionStanding(d.f.id)
  if kind == "rmobs" then
    local from = playerPosition()
    for _, m in ipairs(d.mobs) do
      local e = enrich({ id = m.id, chance = m.value }, false, from)
      local _, stop, capped = DB.RepText({ value = m.value, max = m.max, maxName = m.maxName, name = "" }, standing)
      e.chance, e.rightText, e.farmable = m.value, Rep.valueText(m.value, capped), nil
      if stop ~= "" then e.name = e.name .. " |cff888888(" .. stop .. ")|r" end
      state.all[#state.all + 1] = e
    end
  elseif kind == "rquests" then
    for i, q in ipairs(d.f.quests) do
      local e = enrichQuestRef(q.id, nil, i, "reward")
      e.chance, e.rightText = q.value, Rep.valueText(q.value)
      state.all[#state.all + 1] = e
    end
  elseif kind == "rrewards" then
    for i, r in ipairs(d.f.rewards) do state.all[#state.all + 1] = Rep.rewardRow(r, i, standing) end
  end
end

-- A reputation reward as a row: the item (a tick when your standing allows it), the standing it
-- needs in its colour, the vendor that sells it (your faction's first; "+2" more), its price.
function Rep.rewardRow(r, order, standing)
  local e = enrichItemRef({ id = r.id })
  local unlocked = standing ~= nil and standing >= r.rank + 1
  if unlocked then e.name = STATUS_ICON.done .. e.name end
  -- a requirement a vendor's tooltip told us (your visit: blue; another player's: teal)
  if r.recorded then e.name = e.name .. " |cff33ccffseen|r" elseif r.fromPeer then e.name = e.name .. " |cff40e0d0shared|r" end
  e.order, e.repReward, e.unlocked = order, r, unlocked
  e.level, e.levelText = r.rank, "|cff" .. (Rep.HEX[r.rank + 1] or "ffffff") .. r.rankName .. "|r"
  local vendors = e.item and e.item.hasVendors and DB.SortVendors(DB.GetVendors(r.id)) or {}
  local v = vendors[1]
  if v then
    local n = DB.GetNpc(v.id)
    e.zone = (n and n.name or ("NPC " .. v.id)) .. (#vendors > 1 and (" |cff888888+" .. (#vendors - 1) .. "|r") or "")
    e.zoneSort = n and n.name or ""
    e.chance = v.price or 0
    e.rightText = ((v.price or 0) > 0 or v.cost) and DB.FormatVendorPrice(v) or "" -- gold, or items and currency
  else
    e.chance, e.rightText = -1, "" -- not sold: the zone column keeps where it comes from (itemTag)
  end
  return e
end

function Rep.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then return "Nothing known of this kind." end
  if k == "rmobs" then
    return string.format("%d mobs%s and the reputation one kill gives (Classic data); a kill stops counting past the standing shown. Click one to open it in NPCs; right-click for the map.", n, filtered)
  end
  if k == "rrewards" then
    local open = 0
    for _, e in ipairs(state.all) do if e.unlocked then open = open + 1 end end
    return string.format("%d items%s that need a standing with it%s, with the vendor that sells each (your faction's first) and its price. \"seen\": a vendor's tooltip told you (shared: another player's). Click an item to look it up.",
      n, filtered, open > 0 and (" (" .. open .. " open to you: ticked)") or "")
  end
  return string.format("%d quests%s whose reward changes it. Click a quest to open it.", n, filtered)
end

function Rep.emptyText() return "No faction matches." end

function Rep.buildFilters()
  UI.buildViewFilters(Rep, "factions", Rep.FILTERS, "How you gain reputation, whether it has rewards, and your standing.", {
    UI.choice("factions", "standing", Rep.STANDINGS),
  })
end

function Rep.refreshFilters()
  local f = Rep.filters
  if not f then return end
  f.refresh()
  local n = #state.results
  f.count:SetText(n == 0 and "" or (n .. (n == 1 and " faction" or " factions")))
end

function Rep.historyLine(prev)
  local f = DB.GetFaction(prev.id)
  return f and (f.name .. " |cff888888(Factions)|r") or ""
end

-- the game's reputation panel
function Rep.headerClick()
  if ToggleCharacter then pcall(ToggleCharacter, "ReputationFrame") end
end

function Rep.headerTooltip()
  Rep.tooltip(Rep.sel.id, "Click to open your reputation panel")
  return true
end

-- From any view: open a faction in the Factions view (one back step returns).
function Rep.open(id)
  pushHistory()
  setView("factions")
  local f = DB.GetFaction(id)
  state.query = f and f.name or ""
  setSearchText(state.query)
  state.results = Rep.search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  Rep.select(id, true)
  updateBackButton()
end

---- Events: world events, when they are on (the game's calendar, else Classic's schedule) and what
---- each brings (DB.GetEvents, DB.EventMembers)
Evt.LABEL, Evt.PREF, Evt.FRAME, Evt.filter = "eventLabel", "eventFilter", "eventFilters", "all"
Evt.FILTERS = { { "all", "All events" }, { "now", "On now" }, { "soon", "On within 30 days" } }
Evt.ICON = "Interface\\Icons\\INV_Misc_PocketWatch_01"
Evt.CAL_TTL = 300 -- seconds the calendar's holidays are kept

function Evt.selectedId() return Evt.sel and Evt.sel.id end
function Evt.norm(s) return (string.lower(s or ""):gsub("[^%a%d]", "")) end
function Evt.epoch(t)
  return t and time and time({ year = t.year, month = t.month, day = t.monthDay, hour = t.hour or 0, min = t.minute or 0 }) or nil
end

-- The game's calendar: holidays from this month on, a year ahead: { [normalized title] = { start,
-- finish } } (the current or next window), or nil when the client has none (yet: the first look asks
-- it to load, and an empty answer isn't kept)
function Evt.calendar()
  local C = C_Calendar
  if not (C and C.GetNumDayEvents and C.GetDayEvent and C.GetMonthInfo and time and date) then return nil end
  local now = time()
  if Evt.cal and now - Evt.calAt < Evt.CAL_TTL then return Evt.cal end
  if not Evt.opened and C.OpenCalendar then Evt.opened = true pcall(C.OpenCalendar) end
  local ok, out = pcall(function()
    local found, any = {}, false
    local today, shown = date("*t", now), C.GetMonthInfo(0)
    local shift = (today.year - shown.year) * 12 + (today.month - shown.month)
    for m = shift, shift + 12 do
      local info = C.GetMonthInfo(m)
      for d = 1, (info and info.numDays or 0) do
        for i = 1, (C.GetNumDayEvents(m, d) or 0) do
          local e = C.GetDayEvent(m, d, i)
          if e and e.calendarType == "HOLIDAY" and type(e.title) == "string" then
            local s, f = Evt.epoch(e.startTime), Evt.epoch(e.endTime)
            local k = Evt.norm(e.title)
            if s and f and f > now and (not found[k] or s < found[k].start) then found[k] = { start = s, finish = f, title = e.title } any = true end
          end
        end
      end
    end
    return any and found or nil
  end)
  if ok and out then Evt.cal, Evt.calAt = out, now return out end
  return nil
end

-- When an event is on: start, finish, on now, and where that came from ("calendar" or "classic")
function Evt.window(ev)
  local now = time and time() or 0
  local cal = Evt.calendar()
  if cal then
    local k = Evt.norm(ev.name)
    for title, w in pairs(cal) do
      if title == k or title:find(k, 1, true) == 1 or k:find(title, 1, true) == 1 then
        return w.start, w.finish, now >= w.start and now < w.finish, "calendar"
      end
    end
  end
  local s, f, on = DB.EventWindow(ev, now)
  if s then return s, f, on, "classic" end
  return nil
end

-- "in 3 days", "in 5 h", "2 days left"
function Evt.span(secs)
  if secs >= 86400 * 2 then return math.floor(secs / 86400) .. " days" end
  if secs >= 3600 then return math.floor(secs / 3600) .. " h" end
  return math.max(1, math.floor(secs / 60)) .. " min"
end
function Evt.dateText(t) return date and date("%a %d %b", t) or tostring(t) end

-- Results: every event (on now first, then the soonest; none known last), or ranked by a name
function Evt.search(text)
  local q = text or ""
  local now = time and time() or 0
  local list = {}
  for _, ev in ipairs(DB.GetEvents()) do
    local s, f, on, src = Evt.window(ev)
    local keep = Evt.filter == "all" or (Evt.filter == "now" and on) or (Evt.filter == "soon" and s and (on or s - now <= 30 * 86400))
    if keep then list[#list + 1] = { id = ev.key, name = ev.name, entry = ev, start = s, finish = f, on = on, src = src } end
  end
  if q:match("^%s*$") then
    table.sort(list, function(a, b)
      if a.on ~= b.on then return a.on end
      if (a.start ~= nil) ~= (b.start ~= nil) then return a.start ~= nil end
      if a.start and a.start ~= b.start then return a.start < b.start end
      return a.name < b.name
    end)
    return list
  end
  return Search.Rank(list, q, 200)
end

function Evt.status(r)
  local now = time and time() or 0
  if r.on then return "|cff33ff99on now|r", r.finish - now end
  if r.start then return "|cff888888in " .. Evt.span(r.start - now) .. "|r", r.start - now end
  return "", nil
end

function Evt.resultRow(row, r)
  row.left:SetText(r.name)
  row.right:SetText((Evt.status(r)))
  if Evt.sel and Evt.sel.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
end

function Evt.tooltip(id, hint)
  local ev = DB.GetEventGroup(id)
  if not ev then return end
  GameTooltip:SetText(ev.name, 1, 1, 1)
  local s, f, on, src = Evt.window(ev)
  if s then
    local now = time and time() or 0
    GameTooltip:AddLine(on and ("On now, until " .. Evt.dateText(f) .. " (" .. Evt.span(f - now) .. " left)")
      or ("Next: " .. Evt.dateText(s) .. " - " .. Evt.dateText(f) .. " (in " .. Evt.span(s - now) .. ")"), 1, 0.82, 0)
    if src == "classic" then GameTooltip:AddLine("From Classic's schedule: WoW: Forever's dates may differ.", 0.6, 0.6, 0.6, true) end
  else
    GameTooltip:AddLine("When it is on isn't known: see the game's calendar.", 0.6, 0.6, 0.6, true)
  end
  if hint then GameTooltip:AddLine(hint, 0.5, 0.8, 1) end
end
function Evt.resultTooltip(id) Evt.tooltip(id, "Click to open") end

function Evt.hasKind(kind)
  local d = Evt.data
  if not d then return false end
  local m = d.members
  return (kind == "enpcs" and #m.npcs > 0) or (kind == "equests" and #m.quests > 0) or (kind == "eitems" and #m.items > 0)
    or (kind == "eobjs" and #m.objects > 0) or false
end

-- Show an event (Events view). Records the previous selection for the back button unless restoring.
function Evt.select(id, restoring)
  if not restoring and (not Evt.sel or Evt.sel.id ~= id) then pushHistory() end
  local ev = DB.GetEventGroup(id)
  Evt.sel = ev and { id = id, name = ev.name } or nil
  updateBackButton()
  if not ev then
    Evt.data = nil
    clearSelectionDisplay()
    refreshResults()
    return
  end
  local m = DB.EventMembers(ev)
  Evt.data = { ev = ev, members = m }
  frame.header:Show()
  frame.header.icon:SetTexture(Evt.ICON)
  frame.header.name:SetText(ev.name)
  local parts = { "|cffffd100World event|r" }
  local s, f, on, src = Evt.window(ev)
  local now = time and time() or 0
  if s then
    parts[#parts + 1] = on and ("|cff33ff99on now|r, until " .. Evt.dateText(f) .. " (" .. Evt.span(f - now) .. " left)")
      or ("next " .. Evt.dateText(s) .. " - " .. Evt.dateText(f) .. " (in " .. Evt.span(s - now) .. ")")
    if src == "classic" then parts[#parts + 1] = "|cff888888Classic's schedule|r" end
  end
  local function count(n, one, many) if n > 0 then parts[#parts + 1] = n .. " " .. (n == 1 and one or many) end end
  count(#m.npcs, "NPC", "NPCs")
  count(#m.quests, "quest", "quests")
  count(#m.items, "item", "items")
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: calendar|r")
  -- (an event the data has nothing for, like Edge of Madness, shows no tabs: its first one stays chosen)
  local kind = layoutTabs(Evt.hasKind, state.kind)
  selectKind(Evt.hasKind(kind) and kind or "enpcs")
  refreshResults()
end

-- Rows of the selected event's tab (buildSources)
function Evt.rows(kind)
  local d = Evt.data
  if not d then return end
  local m, from = d.members, playerPosition()
  if kind == "enpcs" then
    for _, id in ipairs(m.npcs) do state.all[#state.all + 1] = enrich({ id = id, chance = 0 }, false, from) end
  elseif kind == "equests" then
    for i, qid in ipairs(m.quests) do state.all[#state.all + 1] = enrichQuestRef(qid, nil, i) end
  elseif kind == "eitems" then
    for _, id in ipairs(m.items) do state.all[#state.all + 1] = enrichItemRef({ id = id, chance = 0 }) end
  elseif kind == "eobjs" then
    for _, id in ipairs(m.objects) do state.all[#state.all + 1] = enrich({ id = id, chance = 0 }, true, from) end
  end
  for _, e in ipairs(state.all) do e.rightText = e.rightText or "" end
end

function Evt.note(filtered)
  local k, n = state.kind, #state.all
  if n == 0 then
    if not Evt.data or not (Evt.hasKind("enpcs") or Evt.hasKind("equests") or Evt.hasKind("eitems") or Evt.hasKind("eobjs")) then
      return "Woogle's data has no NPCs, quests, items or objects that come only with this event."
    end
    return "Nothing known of this kind."
  end
  if k == "enpcs" then return string.format("%d NPCs%s that are only out during it. Click one to open it in NPCs; right-click for the map.", n, filtered) end
  if k == "equests" then return string.format("%d quests%s you can only do during it. Click one to open it.", n, filtered) end
  if k == "eitems" then return string.format("%d items%s that only drop or are only sold during it. Click one to look it up.", n, filtered) end
  return string.format("%d objects%s that are only there during it. Click one to open it in Objects.", n, filtered)
end

function Evt.emptyText() return "No event matches." end

function Evt.buildFilters()
  UI.buildViewFilters(Evt, "events", Evt.FILTERS, "Every event, those on now, or those on within the next 30 days.", {})
end

function Evt.refreshFilters()
  local f = Evt.filters
  if not f then return end
  f.refresh()
  local n = #state.results
  f.count:SetText(n == 0 and "" or (n .. (n == 1 and " event" or " events") .. (Evt.filter == "all" and ", on now first" or "")))
end

function Evt.historyLine(prev)
  local ev = DB.GetEventGroup(prev.id)
  return ev and (ev.name .. " |cff888888(Events)|r") or ""
end

-- the game's calendar
function Evt.headerClick()
  if ToggleCalendar then pcall(ToggleCalendar) elseif Calendar_Toggle then pcall(Calendar_Toggle) end
end

function Evt.headerTooltip()
  Evt.tooltip(Evt.sel.id, "Click to open the calendar")
  return true
end

-- From any view: open an event in the Events view (one back step returns).
function Evt.open(id)
  pushHistory()
  setView("events")
  local ev = DB.GetEventGroup(id)
  state.query = ev and ev.name or ""
  setSearchText(state.query)
  state.results = Evt.search(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  Evt.select(id, true)
  updateBackButton()
end

---------------------------------------------------------------- the All page (UI/SearchPage.lua)
-- The "All" button shows one search across everything over the window's body; the views keep
-- their state underneath and any view switch hides the page. While it shows, it is the history's
-- current entry, so a result opened from it comes back to it with Back.
function SearchView.highlight()
  for _, b in ipairs(frame.viewButtons) do
    local on
    if UI.page then on = b.view == UI.page
    elseif SearchView.shown then on = b.view == "all" else on = b.view == state.view end
    b:SetActive(on)
    if on then
      frame.viewIcon:SetTexture(b.nav[4])
      if b.nav[5] then frame.viewIcon:SetTexCoord(0, 1, 0, 1) else frame.viewIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
      frame.viewName:SetText(b.nav[2])
    end
  end
  frame.title:SetShown(not SearchView.shown or UI.page ~= nil) -- the All page has its own, bigger
end

-- Show the page, searching `query` (nil keeps the last search). restoring: from Back (no history).
function SearchView.show(query, restoring)
  local page = frame and frame.searchPage
  if not page then return end
  UI.HidePage()
  local P = ns.SearchPage
  if not restoring and (not SearchView.shown or (query ~= nil and query ~= P.Query())) then pushHistory() end
  if not SearchView.shown then
    SearchView.shown = true
    page:Show()
    frame.back:SetFrameLevel((page:GetFrameLevel() or 0) + 5) -- Back stays usable over the page
    SearchView.highlight()
  end
  if query ~= nil then P.Search(query) end
  -- get ready for the first search while you type; then the page can list your recent lookups
  -- (with a search waiting, that one is called instead)
  ns.Search.Prepare((P.Query() or ""):match("^%s*$") and P.Refresh or nil)
  if not query or query == "" then page.box:SetFocus() end
  updateBackButton()
end

function SearchView.hide()
  if not SearchView.shown then return end
  SearchView.shown = false
  frame.searchPage:Hide()
  frame.back:SetFrameLevel(SearchView.backLevel or ((frame:GetFrameLevel() or 0) + 1))
  SearchView.highlight()
end

---- Pages over the window's body, like the All page but not views: What's new (UI/NewsPage.lua) and
---- Options (UI/OptionsPage.lua). Each module has title, Build(page) (once) and Refresh(page) (each
---- time it shows). Switching views or opening the All page hides them; they aren't in the history.
UI.PAGES = { news = "NewsPage", options = "OptionsPage" }
UI.pageFrames = {}
function UI.ShowPage(name)
  local M = ns[UI.PAGES[name] or ""]
  if not (frame and M) then return end
  SearchView.hide()
  local page = UI.pageFrames[name]
  if not page then
    page = CreateFrame("Frame", nil, frame)
    page:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L - 6, -UI.BAR_BOTTOM)
    page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 30)
    page:SetFrameLevel((frame:GetFrameLevel() or 0) + 100)
    page:EnableMouse(true)
    local box = ns.Theme.Section(page, "panel")
    box:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -3)
    box:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 3)
    M.Build(page)
    UI.pageFrames[name] = page
  end
  for other, f in pairs(UI.pageFrames) do if other ~= name then f:Hide() end end
  UI.page = name
  page:Show()
  M.Refresh(page)
  SearchView.highlight()
end
function UI.HidePage()
  if not UI.page then return end
  local page = UI.pageFrames[UI.page]
  UI.page = nil
  if page then page:Hide() end
  if frame then SearchView.highlight() end
end
-- A result: open it in its own view (the open functions record the page for Back).
function SearchView.openResult(e)
  if e.kind == "item" then openItemFromOther(e.id)
  elseif e.kind == "npc" then Npc.open(e.id)
  elseif e.kind == "object" then Obj.open(e.id)
  elseif e.kind == "spell" then Spell.open(e.id)
  elseif e.kind == "faction" then Rep.open(e.id)
  elseif e.kind == "quest" then
    if state.view == "quests" then
      pushHistory()
      SearchView.hide()
      selectQuest(e.id, true)
      updateBackButton()
    else
      openQuest(e.id)
    end
  elseif e.kind == "zone" then
    pushHistory()
    setView("zones")
    local z = DB.GetZone(e.id)
    state.query = z and z.name or ""
    setSearchText(state.query)
    state.results = Zone.search(state.query)
    FauxScrollFrame_SetOffset(frame.results.scroll, 0)
    Zone.select(e.id, true)
    updateBackButton()
  elseif e.kind == "list" then
    pushHistory()
    setView("lists")
    state.query = ""
    setSearchText("")
    state.results = ListView.search("")
    ListView.select(e.id, true)
    updateBackButton()
  end
end

-- "Show all N": that kind's view searching the same text
function SearchView.showAll(kind, query)
  pushHistory()
  if kind == "item" then UI.Open(query)
  elseif kind == "quest" then UI.OpenQuests(query)
  elseif kind == "npc" then UI.OpenNpcs(query)
  elseif kind == "zone" then UI.OpenZones(query)
  elseif kind == "object" then UI.OpenObjects(query)
  elseif kind == "spell" then UI.OpenSpells(query)
  elseif kind == "faction" then UI.OpenFactions(query)
  else UI.OpenLists(query) end
  updateBackButton()
end

-- I'm Feeling Lucky: the top result, straight away
function SearchView.lucky(query)
  ns.SearchPage.Search(query or "", function(res)
    if res.top[1] then SearchView.openResult(res.top[1]) end
  end)
end

function SearchView.label(e)
  if e.kind == "item" then
    local it = DB.GetItem(e.id)
    return it and (qcolor(it.name, it.quality) .. originTag(it)) or e.name
  end
  if e.kind == "quest" then
    local q = DB.GetQuest(e.id)
    return (STATUS_ICON[questStatus(e.id)] or "") .. (e.name or "") .. originTag(q) .. (q and DB.QuestTags(q) or "")
  end
  if e.kind == "spell" then
    local s = DB.GetSpell(e.id)
    return s and Spell.label(s) or e.name
  end
  if e.kind == "object" then
    local kind = DB.ObjectKind(e.id)
    return "|cff" .. (Obj.COLOR[kind] or "ffffff") .. (e.name or "") .. "|r" .. originTag(DB.GetObject(e.id))
  end
  if e.kind == "npc" then return (e.name or "") .. originTag(DB.GetNpc(e.id)) end
  return e.name
end

function SearchView.icon(e)
  if e.kind == "item" then return itemIcon(e.id) end
  if e.kind == "quest" then return QUEST_ICON end
  if e.kind == "npc" then
    local tr = DB.GetTrainer(e.id)
    return tr and Npc.ICON_TRAINER or (DB.GetNpcWares(e.id)[1] and Npc.ICON_VENDOR) or ICON_MOB
  end
  if e.kind == "zone" then
    local z = DB.GetZone(e.id)
    return z and z.kind == "instance" and Zone.ICON_INSTANCE or Zone.ICON
  end
  if e.kind == "spell" then return Spell.icon(e.id) end
  if e.kind == "object" then return Obj.ICON[DB.ObjectKind(e.id)] or ICON_OBJ end
  if e.kind == "faction" then return Rep.ICON end
  return ListView.ICON
end

SearchView.ITEM_WAYS = { { "hasDrops", "drops" }, { "hasVendors", "vendors" }, { "hasCreatedBy", "crafted" },
                         { "hasQuests", "quests" }, { "hasFished", "fished" }, { "hasObjects", "gathered" },
                         { "hasFoundIn", "containers" }, { "hasPool", "world drop" } }

-- the line after a result: how you get an item; a quest's level and zone; an NPC's level, title
-- and place; a zone's kind and levels; how much a list holds
function SearchView.context(e)
  if e.kind == "item" then
    local it, ways = DB.GetItem(e.id), {}
    for _, w in ipairs(SearchView.ITEM_WAYS) do
      if it and it[w[1]] and #ways < 3 then ways[#ways + 1] = w[2] end
    end
    return #ways > 0 and table.concat(ways, " · ") or "no known source"
  end
  if e.kind == "quest" then
    local q = DB.GetQuest(e.id)
    if not q then return "" end
    return "Lvl " .. q.level .. (q.zoneName and (" · " .. q.zoneName) or "") .. (q.side ~= 0 and ("  " .. SIDE_TAG[q.side]) or "")
  end
  if e.kind == "npc" then
    local n = DB.GetNpc(e.id)
    if not n then return "" end
    local lv = n.minLevel and n.minLevel > 0 and ("Lvl " .. (n.minLevel == n.maxLevel and n.minLevel or (n.minLevel .. "-" .. n.maxLevel))) or ""
    local parts = {}
    if lv ~= "" then parts[#parts + 1] = lv .. ((n.rankName or "") ~= "" and (" " .. n.rankName) or "") end
    if (n.subName or "") ~= "" then parts[#parts + 1] = "<" .. n.subName .. ">" end
    local where = DB.DescribeLocation(n)
    if where and where ~= "" then parts[#parts + 1] = where end
    return table.concat(parts, " · ")
  end
  if e.kind == "spell" then
    local s = DB.GetSpell(e.id)
    return s and Spell.context(s) or ""
  end
  if e.kind == "object" then
    local kind = DB.ObjectKind(e.id)
    return (DB.OBJECT_KINDS[kind] or "Object") .. " · " .. DB.DescribeLocation(DB.GetObject(e.id))
  end
  if e.kind == "zone" then
    local z = DB.GetZone(e.id)
    if not z then return "" end
    local lv = Zone.levelText(z)
    return (DB.ZONE_KIND[z.kind] or "") .. (z.within and (" · " .. z.within) or "") .. (lv ~= "" and (" · " .. lv) or "")
  end
  if e.kind == "faction" then return Rep.context(e.id) end
  local l = ns.Lists.Get(e.id)
  return l and (#l.entries .. (#l.entries == 1 and " entry" or " entries")) or ""
end

function SearchView.tooltip(_, e)
  if e.kind == "item" then
    local it = DB.GetItem(e.id)
    if it and not it.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name or "", 1, 1, 1) end
  elseif e.kind == "quest" then questTooltip(e.id)
  elseif e.kind == "npc" then sourceTooltip({ id = e.id, inNpcView = true })
  elseif e.kind == "zone" then Zone.tooltip(e.id)
  elseif e.kind == "spell" then Spell.tooltip(e.id)
  elseif e.kind == "object" then Obj.resultTooltip(e.id)
  elseif e.kind == "faction" then Rep.tooltip(e.id)
  else ListView.tooltip(e.id) end
end

-- The page over the window's body (the view strip at its left stays). From build().
function SearchView.build()
  local SP = ns.SearchPage
  if not (SP and SP.Create) then return end
  local page = SP.Create(frame)
  page:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L - 6, -UI.BAR_BOTTOM) -- covers the boxes under it
  page:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 30)
  page:SetFrameLevel((frame:GetFrameLevel() or 0) + 100) -- above the views' own frames (the graph's included)
  frame.searchPage = page
  local box = ns.Theme.Section(page, "panel")
  box:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -3)
  box:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", 0, 3)
  SearchView.backLevel = frame.back:GetFrameLevel()
  local cb = SP.callbacks
  cb.recent = function() return UI.recents(nil, 12) end
  cb.open, cb.showAll, cb.lucky = SearchView.openResult, SearchView.showAll, SearchView.lucky
  cb.label, cb.icon, cb.context, cb.tooltip = SearchView.label, SearchView.icon, SearchView.context, SearchView.tooltip
  cb.menu = function(owner, e) if ns.Lists.KINDS[e.kind] then ListView.menu(owner, e.kind, e.id) end end
end

-- Showing the window refreshes it; so does closing a loot or merchant window while it is open;
-- moving zones updates distances; a new resolution or UI scale changes how big the window may be.
-- Closing the game's options (Escape or Close) hides every frame Escape closes, this window too:
-- when the window and the options hide together, the window opens again (so you can watch it
-- change while you set the options, then close just the options).
function UI.KeepOpenWithOptions()
  local SP = SettingsPanel
  if UI.optionsHooked or not (SP and SP.HookScript and frame) then return end
  UI.optionsHooked = true
  local optionsHidAt, windowHidAt = -1, -1
  local function reopen()
    if not frame:IsShown() and math.abs(optionsHidAt - windowHidAt) < 0.25 then frame:Show() end
    optionsHidAt, windowHidAt = -1, -1
  end
  SP:HookScript("OnHide", function() optionsHidAt = GetTime() C_Timer.After(0, reopen) end)
  frame:HookScript("OnHide", function() if SP:IsShown() or GetTime() - optionsHidAt < 0.25 then windowHidAt = GetTime() end end)
end

local function wireWindowEvents()
  UI.KeepOpenWithOptions()
  frame:SetScript("OnShow", function()
    fitToScreen()
    relayoutSources()
    relayoutResults()
    refreshResults()
    refreshRecorded() -- pick up loot from while the window was closed
    refreshSources()
    updateDistances()
  end)
  frame:HookScript("OnHide", function() UI.ClearCachesLater() end)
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
    GraphView.refreshStatus()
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
-- two views of one NPC: a mob in My Data opens in NPCs, an NPC you have loot from opens in My Data.
local function resultRowClick(row, button)
  if button == "RightButton" then
    if row.listId then ListView.listMenu(row, row.listId) return end
    if ListView.resultMenu(row) then return end -- a menu: open elsewhere, add to a list
    if row.src and row.src.kind == "npc" then Npc.open(row.src.id) return end
    if row.src and row.src.kind == "obj" then Obj.open(row.src.id) return end
    if row.npcId and Npc.hasLoot(row.npcId) then Npc.openLoot(row.npcId) return end
  end
  if row.viewId then VIEWS[state.view].select(row.viewId)
  elseif row.listId then ListView.select(row.listId)
  elseif row.npcId then Npc.select(row.npcId)
  elseif row.zoneKey then Zone.select(row.zoneKey)
  elseif row.questId then selectQuest(row.questId)
  elseif row.src then selectMob(row.src.kind, row.src.id)
  elseif row.item then
    local it = DB.GetItem(row.item.id)
    if not (it and UI.itemModifiedClick(it)) then selectItem(row.item.id) end
  end
end

local function resultRowEnter(row)
  if row.viewId then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    VIEWS[state.view].resultTooltip(row.viewId)
    GameTooltip:Show()
  elseif row.listId then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    ListView.tooltip(row.listId)
    GameTooltip:Show()
  elseif row.zoneKey then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    Zone.tooltip(row.zoneKey)
    GameTooltip:Show()
  elseif row.npcId then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    sourceTooltip({ id = row.npcId, dist = row.npcDist, distMap = row.npcDistMap, inNpcView = true })
    if Npc.hasLoot(row.npcId) then GameTooltip:AddLine("Right-click: your loot from it (My Data)", 0.5, 0.8, 1) end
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
    if row.src.kind == "item" or row.src.kind == "quest" then UI.mineTooltip(row.src) GameTooltip:Show() return end
    GameTooltip:SetText(row.src.name, 1, 0.82, 0)
    local when = fmtWhen(row.src.t)
    if when then GameTooltip:AddLine("Last updated " .. when .. " (" .. fmtAgo(row.src.t) .. ")", 0.6, 0.8, 1) end
    local seen = (row.src.seen or 0) > row.src.t and fmtWhen(row.src.seen)
    if seen then GameTooltip:AddLine("Last seen " .. seen .. " (" .. fmtAgo(row.src.seen) .. ")", 0.6, 0.8, 1) end
    if row.src.looted > 0 or (row.src.sells or 0) == 0 then
      GameTooltip:AddLine(string.format("%d %s, %d different items", row.src.looted, row.src.kind == "obj" and "opened" or row.src.kind == "fish" and "catches" or "corpses looted", row.src.items), 0.8, 0.8, 0.8)
    end
    if (row.src.sells or 0) > 0 then GameTooltip:AddLine("Vendor: " .. row.src.sells .. " items seen for sale", 0.8, 0.8, 0.8) end
    if row.src.kind == "npc" then GameTooltip:AddLine("Right-click: NPC details", 0.5, 0.8, 1) end
    if row.src.kind == "obj" then GameTooltip:AddLine("Right-click: object details (Objects)", 0.5, 0.8, 1) end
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
    h.text = h:CreateFontString(nil, "ARTWORK", "WoogleFontNormalSmall")
    h.text:SetPoint("LEFT", 4, 0)
    h.text:SetText(text)
    h.arrow = h:CreateTexture(nil, "ARTWORK")
    h.arrow:SetSize(8, 8)
    h.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    h.arrow:SetPoint("LEFT", h.text, "RIGHT", 2, 0)
    ns.Theme.RowHighlight(h)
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
  local headers = {}
  headers.chance = colHeader("chance", "Chance", function(h) h:SetPoint("RIGHT", colRow, "RIGHT", 0, 0) h:SetWidth(COL.chance + 4) h.text:ClearAllPoints() h.text:SetPoint("RIGHT", -4, 0) h.arrow:ClearAllPoints() h.arrow:SetPoint("RIGHT", h.text, "LEFT", -2, 0) end)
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
      headers[key]:SetWidth(COL[key]) -- (a tab may widen it: UI.COL_MODE)
    end
    headers.chance:SetWidth(COL.chance + 4)
    headers.name:ClearAllPoints()
    headers.name:SetPoint("LEFT", colRow, "LEFT", 0, 0)
    headers.name:SetPoint("RIGHT", colRow, "RIGHT", -o.name, 0)
  end
  frame.layoutHeaders()
  return colRow
end

-- Source list rows (Items and My Data tabs; the quest grid's panels reuse these): click and hover.
-- File-level rather than inline in build(): the client's Lua 5.1 allows a function at most 60
-- upvalues, and build() would count every helper these use.
local function sourceRowClick(row, button)
    local e = row.entry
    if not e then return end
    if e.isSubzone then Zone.rowClick(e, button) return end
    if e.isMine and button ~= "RightButton" then selectMob(e.isMine, e.id) return end
    if button == "RightButton" then
      if ListView.rowMenu(row, e) then return end -- a menu: show an NPC on the map, add to a list
      local objId = Obj.ofRow(e)
      if objId then Obj.rowMenu(row, objId) return end
      -- no menus in this client: an NPC row shows on the map
      local npcId = Npc.ofRow(e)
      if npcId then Npc.showOnMap(npcId) end
      return
    end
    if e.isInfo then return end
    if e.isTrainSpell then Npc.clickSpell(e) return end
    if e.isTrainerKind then Spell.openKind(e.spellFilter) return end
    if e.isSpellRef then Spell.open(e.id) return end
    if e.isDeGroup then listItemGroup("de:" .. e.id) return end
    if e.isPoolRow then listItemGroup("pool:" .. e.id) return end
    if e.isFish then openZoneMap(e.uiMap) return end
    if e.isSpawnZone then Obj.showZone(e) return end
    if e.isLoot or e.isReward or e.isSold or e.isItemRef then
      if e.item and UI.itemModifiedClick(e.item) then return end
      openItemFromOther(e.id)
      return
    end
    if e.isQuest then openQuest(e.id) return end
    if e.isMoney or e.isXP or e.isRep then return end
    if e.isObjective or e.isGiver then
      if e.objKind == "item" then
        if e.item and UI.itemModifiedClick(e.item) then return end
        openItemFromOther(e.id)
        return
      end
      if e.objKind == "npc" then Npc.open(e.id) elseif e.objKind == "object" then Obj.open(e.id) end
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
      if UI.itemModifiedClick(target) then return end
      UI.Open(tostring(target.id))
      return
    end
    -- a mob, vendor or NPC opens in the NPCs view (right-click: the map); an object shows on the map
    local npcId = Npc.ofRow(e)
    if npcId then Npc.open(npcId)
    elseif Obj.ofRow(e) then Obj.open(e.id)
    else Npc.showOnMap(e.id, e.isObject) end
end

local function sourceRowEnter(row)
    local e = row.entry
    if not e then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    if e.isMine then UI.mineTooltip({ kind = e.isMine, id = e.id, name = e.plainName, t = e.t or 0 }) GameTooltip:Show() return end
    if e.listEntry then ListView.rowTooltip(e)
    elseif e.isInfo and e.spellId and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(e.spellId)
    elseif e.isInfo then GameTooltip:SetText(e.name, 1, 1, 1)
    elseif e.isFish then fishTooltip(e)
    elseif e.isSpawnZone then Obj.spawnTooltip(e)
    elseif e.isSubzone then Zone.tooltip(e.id) GameTooltip:AddLine("Click: open it  ·  right-click: map", 0.5, 0.8, 1)
    elseif e.isTrainSpell or e.npcItem or e.isPoolRow or e.isTrainerKind then Npc.rowTooltip(e)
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
    elseif e.isXP then
      GameTooltip:SetText(e.xp .. " experience", 1, 1, 1)
      if e.xpNow < e.xp then GameTooltip:AddLine("You are more than 5 levels above this quest, so Classic pays " .. e.xpNow .. ".", 0.8, 0.8, 0.8, true) end
    elseif e.isMoney or e.isRep or e.objKind == "rep" then
      GameTooltip:SetText(e.name, 1, 1, 1)
    else sourceTooltip(e) end
    GameTooltip:Show()
end

-- The view strip: an icon per view down the window's left edge, All and the database views first,
-- then (after a gap) your own data. { view, name, what it holds (tooltip), icon, icon inset }
UI.NAV = {
  { "all", "All", "Search everything at once", "Interface\\Icons\\INV_Misc_Spyglass_03" },
  { "items", "Items", "Where an item drops, is sold or made", "Interface\\Icons\\INV_Sword_04" },
  { "quests", "Quests", "Objectives, rewards and quest chains", QUEST_ICON, 5 },
  { "npcs", "NPCs", "Mobs, vendors and trainers", ICON_MOB },
  { "zones", "Zones", "What is in a zone, subzone or dungeon", Zone.ICON },
  { "objects", "Objects", "Chests, herbs, veins and quest objects", Obj.ICON.chest },
  { "spells", "Spells", "Trainer spells and recipes", Spell.ICON },
  { "factions", "Factions", "Reputation from mobs and quests, and rewards", Rep.ICON },
  { "events", "Events", "World events: what's on now, what's next, and what each brings", Evt.ICON },
  { "mobs", "My Data", "Everything you have recorded: loot with your own rates, vendors, quests, what you have seen", "Interface\\Icons\\INV_Misc_Bag_08", nil, true },
  { "lists", "Lists", "Your own lists, shared by every character", ListView.ICON },
  -- pages over the window (UI.ShowPage), not views
  { "news", "What's new", "What changed in each version of Woogle", "Interface\\Icons\\INV_Scroll_03", nil, true },
  { "options", "Options", "Woogle's options (the same as Options > AddOns > Woogle)", "Interface\\Icons\\INV_Misc_Gear_01" },
}
UI.NAV_SIZE, UI.NAV_GAP, UI.NAV_GROUP_GAP = 30, 3, 10
function UI.buildNav()
  local byView, y = {}, -UI.NAV_TOP
  for _, v in ipairs(UI.NAV) do
    local b = ns.Theme.NavButton(frame, v[4], v[5])
    if v[6] then y = y - UI.NAV_GROUP_GAP + UI.NAV_GAP end
    b:SetSize(UI.NAV_SIZE, UI.NAV_SIZE)
    b:SetPoint("TOPLEFT", frame, "TOPLEFT", 18, y)
    y = y - UI.NAV_SIZE - UI.NAV_GAP
    b.view, b.nav = v[1], v
    b:SetScript("OnClick", function()
      if v[1] == "all" then SearchView.show() return end
      if UI.PAGES[v[1]] then UI.ShowPage(v[1]) return end
      -- My Data's icon again: back to its overview
      if v[1] == "mobs" and state.view == "mobs" and not SearchView.shown and state.mob then selectMob(nil) return end
      setView(v[1])
    end)
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(v[2], 1, 0.82, 0)
      GameTooltip:AddLine(v[3], 1, 1, 1)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    byView[v[1]] = b
  end
  -- (the order other code and the tests know them by)
  frame.viewButtons = {}
  for i, view in ipairs({ "items", "mobs", "quests", "npcs", "zones", "objects", "spells", "factions", "lists", "all", "events", "news", "options" }) do
    frame.viewButtons[i] = byView[view]
  end
  SearchView.highlight()
end

-- The window's fixed parts: the title bar (the view's icon and name, "Woogle", Clear map pins),
-- the strip's column and the bottom bar (version, where the data comes from).
UI.BAR_BOTTOM, UI.FOOT_TOP = 40, 30
-- How far down the view strip reaches (its top at 46, a group's extra gap), and so the least height
-- the window may have: the strip clear of the bottom bar
UI.NAV_TOP = 46
function UI.navBottom()
  local y = UI.NAV_TOP
  for i, v in ipairs(UI.NAV) do
    if v[6] then y = y + UI.NAV_GROUP_GAP - UI.NAV_GAP end
    y = y + UI.NAV_SIZE + (i < #UI.NAV and UI.NAV_GAP or 0)
  end
  return y
end
MIN_H = math.max(MIN_H, UI.navBottom() + UI.FOOT_TOP + 6)
function UI.buildBars()
  local T = ns.Theme
  T.Section(frame, "bar", function(s, t)
    local i = T.WindowInset(t)
    s:SetPoint("TOPLEFT", frame, "TOPLEFT", i[1], -i[3])
    s:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -i[2], -UI.BAR_BOTTOM)
  end)
  T.Section(frame, "strip", function(s, t)
    s:SetPoint("TOPLEFT", frame, "TOPLEFT", T.WindowInset(t)[1], -UI.BAR_BOTTOM)
    s:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", 52, UI.FOOT_TOP)
  end)
  T.Section(frame, "foot", function(s, t)
    local i = T.WindowInset(t)
    s:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", i[1], UI.FOOT_TOP)
    s:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -i[2], i[4])
  end)
  frame.viewIcon = frame:CreateTexture(nil, "ARTWORK")
  frame.viewIcon:SetSize(18, 18)
  frame.viewIcon:SetPoint("TOPLEFT", 22, -17)
  frame.viewName = frame:CreateFontString(nil, "ARTWORK", "WoogleFontNormalLarge")
  frame.viewName:SetPoint("LEFT", frame.viewIcon, "RIGHT", 8, 0)

  local pins = T.NavButton(frame, Zone.ICON) -- a map with a red cross over it
  pins:SetSize(20, 20)
  pins:SetPoint("TOPRIGHT", -40, -16)
  local cross = pins:CreateTexture(nil, "OVERLAY")
  cross:SetSize(12, 12)
  cross:SetPoint("BOTTOMRIGHT", 2, -2)
  cross:SetTexture("Interface\\RaidFrame\\ReadyCheck-NotReady")
  pins:SetScript("OnClick", function() if ns.Map then ns.Map.Clear() end end)
  pins:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Clear map pins", 1, 0.82, 0)
    GameTooltip:AddLine("Takes Woogle's pins off the world map", 1, 1, 1)
    GameTooltip:Show()
  end)
  pins:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.clearPins = pins

  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local version = get and get("Woogle", "Version")
  local left = frame:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  left:SetPoint("BOTTOMLEFT", 22, 15)
  left:SetText("Woogle" .. (type(version) == "string" and (" " .. version) or ""))
  local credit = CreateFrame("Button", nil, frame)
  credit:SetSize(90, 16)
  credit:SetPoint("BOTTOMRIGHT", -30, 12)
  credit.text = credit:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  credit.text:SetPoint("RIGHT")
  credit.text:SetText("Data sources")
  credit:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOPRIGHT")
    GameTooltip:SetText("Where the data comes from", 1, 0.82, 0)
    GameTooltip:AddLine("Drops and vendors: CMaNGOS classic-db", 1, 1, 1)
    GameTooltip:AddLine("Spawns and quests: QuestieDB", 1, 1, 1)
    GameTooltip:AddLine("Forever items, rewards and vendors: AllTheThings", 1, 1, 1)
    GameTooltip:AddLine("Items, spells and maps: the game client (wago.tools)", 1, 1, 1)
    GameTooltip:AddLine("Data built " .. DB.BuiltDate(), 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  credit:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.credit = credit
end

-- The two boxes of the window's body (search and results | details), the details' heading and the
-- line under its tabs. They follow resultsPanel and header, so the divider moves them too.
function UI.buildBoxes()
  local T = ns.Theme
  local side = T.Section(frame, "panel")
  side:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L - 6, -43)
  side:SetPoint("BOTTOMRIGHT", frame.resultsPanel, "BOTTOMRIGHT", 5, -5)
  local details = T.Section(frame, "panel")
  details:SetPoint("TOPLEFT", frame.header, "TOPLEFT", -6, 3)
  details:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -14, 33)
  local head = T.Section(frame.header, "head") -- shown with the header
  head:SetPoint("TOPLEFT", frame.header, "TOPLEFT", -5, 2)
  head:SetPoint("BOTTOMRIGHT", frame.header, "BOTTOMRIGHT", 5, -3)
end

---------------------------------------------------------------- nothing selected: recent lookups
-- What you looked up last, per kind, newest first (WoogleDB.ui.recent = { { k = kind, i = id,
-- n = name }, ... }): shown on a view's page while nothing is selected, and on the All page.
UI.RECENT_KIND = { items = "item", quests = "quest", npcs = "npc", zones = "zone", lists = "list",
                   objects = "object", spells = "spell", factions = "faction" }
UI.RECENT_MAX = 8 -- of each kind
function UI.noteRecent()
  local e = currentEntry()
  local kind = e and UI.RECENT_KIND[e.view]
  if not kind then return end
  local V = VIEWS[e.view]
  local sel = V and V.sel
    or state[e.view == "items" and "item" or kind]
  local name = sel and sel.name
  if type(name) ~= "string" then return end
  local ui = db().ui
  local out, n = { { k = kind, i = e.id, n = name } }, 1
  for _, r in ipairs(ui.recent or {}) do
    if r.k ~= kind then out[#out + 1] = r
    elseif r.i ~= e.id and n < UI.RECENT_MAX then n = n + 1 out[#out + 1] = r end
  end
  ui.recent = out
end
-- as search results ({ kind, id, name }); kind nil: every kind
function UI.recents(kind, max)
  local out = {}
  for _, r in ipairs(db().ui.recent or {}) do
    if (not kind or r.k == kind) and #out < max and (r.k ~= "list" or ns.Lists.Get(r.i)) then
      out[#out + 1] = { kind = r.k, id = r.i, name = r.n }
    end
  end
  return out
end

UI.EMPTY_HINT = {
  items = "Search by name, link or id, or open Filters to browse a slot, a kind of item or a source.",
  quests = "Pick a quest from the list, or untick In my quest log to search or browse every quest.",
  npcs = "Search by name or title, or open Filters to list vendors, trainers, rares and more near you.",
  zones = "Pick a zone, dungeon or subzone from the list.",
  objects = "Search by name, or open Filters to browse herbs, veins, containers and quest objects.",
  spells = "Search by name, or open Filters to browse a class or profession.",
  factions = "Pick a faction from the list.",
  mobs = "Everything Woogle recorded while you played. Pick something from the list, search, or click a line below.",
  lists = "Pick one of your lists, or make a new one.",
}
function UI.buildEmpty()
  local f = CreateFrame("Frame", nil, frame)
  f:SetPoint("TOPLEFT", frame.header, "TOPLEFT", 0, 0)
  f:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD_R, BOTTOM_RESERVE)
  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetSize(32, 32)
  f.icon:SetPoint("TOPLEFT", 6, -10)
  f.title = f:CreateFontString(nil, "ARTWORK", "WoogleFontNormalLarge")
  f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, 0)
  f.hint = f:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  f.hint:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMRIGHT", 10, 0)
  f.hint:SetPoint("RIGHT", f, "RIGHT", -6, 0)
  f.hint:SetJustifyH("LEFT")
  f.recent = f:CreateFontString(nil, "ARTWORK", "WoogleFontNormalSmall")
  f.recent:SetPoint("TOPLEFT", 8, -62)
  f.recent:SetText("Recent")
  f.rows = {}
  for i = 1, UI.RECENT_MAX do
    local b = CreateFrame("Button", nil, f)
    b:SetHeight(SOURCE_H)
    b:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -78 - (i - 1) * SOURCE_H)
    b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -78 - (i - 1) * SOURCE_H)
    ns.Theme.RowHighlight(b)
    if i % 2 == 0 then ns.Theme.Stripe(b) end
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("LEFT", 4, 0)
    b.left = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
    b.left:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
    b.left:SetPoint("RIGHT", b, "CENTER", 0, 0)
    b.left:SetJustifyH("LEFT")
    if b.left.SetWordWrap then b.left:SetWordWrap(false) end
    b.context = b:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
    b.context:SetPoint("LEFT", b, "CENTER", 8, 0)
    b.context:SetPoint("RIGHT", b, "RIGHT", -4, 0)
    b.context:SetJustifyH("LEFT")
    if b.context.SetWordWrap then b.context:SetWordWrap(false) end
    b:SetScript("OnClick", function(self)
      if self.total then UI.mineShow(self.total) elseif self.entry then SearchView.openResult(self.entry) end
    end)
    b:SetScript("OnEnter", function(self)
      if not self.entry then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      SearchView.tooltip(self, self.entry)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.rows[i] = b
  end
  f:Hide()
  frame.empty = f
end

---------------------------------------------------------------- My Data: pages and overview
UI.MINE_LIST = { npc = "npc", obj = "object", item = "item", quest = "quest" } -- what "Add to list" calls them
UI.MINE_OPEN = { npc = { "NPCs", function(id) Npc.open(id) end }, obj = { "Objects", function(id) Obj.open(id) end },
                 item = { "Items", openItemFromOther }, quest = { "Quests", openQuest } }
UI.MINE_ICON = { npc = ICON_MOB, mob = ICON_MOB, item = "Interface\\Icons\\INV_Misc_Bag_08", quest = QUEST_ICON, obj = ICON_OBJ,
                 vendor = Npc.ICON_VENDOR, fish = ICON_FISH, new = "Interface\\Icons\\INV_Misc_Spyglass_03" }

-- A sidebar row: its name, what you did with it, and when last
function UI.mineResultRow(row, r)
  local counts, left = {}, r.name
  if r.kind == "item" then
    local it = DB.GetItem(r.id)
    if it then left = qcolor(it.name, it.quality) .. originTag(it) end
    if r.got > 0 then counts[1] = "got " .. r.got end
    if r.sold > 0 then counts[#counts + 1] = "on sale" end
    if r.reward > 0 then counts[#counts + 1] = "quest reward" end
  elseif r.kind == "quest" then
    left = "|T" .. QUEST_ICON .. ":14:14|t " .. (STATUS_ICON[questStatus(r.id)] or "") .. r.name
  else
    if r.looted > 0 then counts[1] = r.looted .. (r.kind == "obj" and " opened" or r.kind == "fish" and " caught" or " looted") end
    if r.skinned > 0 then counts[#counts + 1] = r.skinned .. " skinned" end
    if r.picked > 0 then counts[#counts + 1] = r.picked .. " picked" end
    local tint = r.kind == "obj" and "|cffc0c0ff" or r.kind == "fish" and "|cff66bbff" or nil
    if tint then left = tint .. left .. "|r" end
  end
  if not ns.MyData.Known(r.kind, r.id) then left = left .. " |cff33ff99*|r" end
  local text = #counts > 0 and (" |cff888888" .. table.concat(counts, ", ") .. "|r") or ""
  if (r.sells or 0) > 0 then text = text .. " |cff5fd35fsells " .. r.sells .. "|r" end
  row.left:SetText(left .. text)
  local t = r.when or r.t or 0
  local age = now() - t
  row.right:SetText(t > 0 and ((age < 3600 and "|cff33ff99" or age < 86400 and "|cffcccccc" or "|cff888888") .. fmtAgo(t) .. "|r") or "")
end

-- "first seen 12 Dec": when you first came across it, and last if that is later than `last`
function UI.mineSeen(parts, store, id, last)
  local R = recorder()
  local first, seen = nil, nil
  if R then first, seen = R.SeenAt(store, id) end
  if not first then return end
  parts[#parts + 1] = "first seen " .. (date and date("%Y-%m-%d", first) or "")
  if store == "n" and seen - (last or 0) > 3600 then parts[#parts + 1] = "last seen " .. fmtAgo(seen) end
end

-- An item's or quest's heading
function UI.mineHeader(kind, id)
  local R, h, parts = recorder(), frame.header, {}
  if kind == "item" then
    local it = DB.GetItem(id)
    h.icon:SetTexture(itemIcon(id))
    h.name:SetText(it and (qcolor(it.name, it.quality) .. originTag(it, true)) or state.mob.name)
    local got, places = 0, 0
    for _, s in ipairs(R and R.ItemSources(id) or {}) do got, places = got + s.seen, places + 1 end
    if got > 0 then parts[1] = string.format("got %d %s from %d %s", got, got == 1 and "time" or "times", places, places == 1 and "source" or "sources") end
    UI.mineSeen(parts, "i", id)
    h.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888right-click: open in Items|r")
  else
    local q, rq = DB.GetQuest(id), R and R.GetQuest(id)
    h.icon:SetTexture(QUEST_ICON)
    h.name:SetText(state.mob.name .. ((q and q.isNewInForever) and "  |cff33ff99New in Forever|r" or ""))
    if q and q.level ~= 0 then parts[1] = "Level " .. q.level end
    if q and q.zoneName then parts[#parts + 1] = q.zoneName end
    if rq and (rq.t or 0) > 0 then parts[#parts + 1] = "read " .. fmtAgo(rq.t) end
    h.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map  ·  right-click: open in Quests|r")
  end
end

function UI.mineHas(mob, kind)
  local R = recorder()
  if not R then return false end
  if mob.kind == "item" then
    if kind == "dfrom" then return #R.ItemSources(mob.id) > 0 end
    if kind == "dsold" then return R.GetVendorsOf(mob.id) ~= nil end
    return kind == "dquest" and R.QuestIndex().items[mob.id] ~= nil
  elseif mob.kind == "quest" then
    local q = R.GetQuest(mob.id)
    if not q then return false end
    return kind == "drew" or (kind == "dgiv" and (q.s ~= nil or q.e ~= nil))
  end
  local key = (mob.kind == "obj" and "o:" or "n:") .. mob.id
  return kind == "dquest" and mob.kind ~= "fish" and (R.QuestIndex().starts[key] ~= nil or R.QuestIndex().ends[key] ~= nil)
end

-- A tab's rows (state.all). e.isMine: a row that opens its own page here.
function UI.mineRows(kind, mob)
  local R, out = recorder(), state.all
  local function quest(id, role)
    local e = enrichQuestRef(id, nil, #out + 1, role)
    e.isQuest, e.isMine, e.plainName = nil, "quest", ns.MyData.Name("quest", id)
    out[#out + 1] = e
  end
  if kind == "dfrom" then
    for _, s in ipairs(R.ItemSources(mob.id)) do
      local name = ns.MyData.Name(s.kind, s.id)
      local avg = s.seen > 0 and s.qty / s.seen or 0
      out[#out + 1] = { id = s.id, isMine = s.kind, plainName = name, lname = string.lower(name), t = s.t, zones = {}, located = true, rankName = "",
        name = name .. (s.bucket == "skin" and " |cff888888(skinned)|r" or s.bucket == "pick" and " |cff888888(pickpocketed)|r" or ""),
        level = avg, levelText = avg >= 1.05 and string.format("%.1f", avg) or "1", zone = s.seen .. " / " .. s.looted, zoneSort = s.seen,
        chance = s.looted > 0 and s.seen / s.looted * 100 or 0, fromRecord = true }
    end
  elseif kind == "dsold" then
    for _, v in ipairs(R.GetVendorsOf(mob.id) or {}) do
      local n, name = DB.GetNpc(v.id), ns.MyData.Name("npc", v.id)
      local p = DB.ResolvePrice(mob.id, v.price, v.reaction)
      out[#out + 1] = { id = v.id, isMine = "npc", plainName = name, name = name, lname = string.lower(name), t = v.seenAt, zones = {}, located = true, rankName = "",
        level = v.stack or 1, levelText = (v.stack or 1) > 1 and ("x" .. v.stack) or "", zone = n and DB.DescribeLocation(n) or "",
        chance = p.price or 0, rightText = (p.estimated and "~" or "") .. DB.FormatVendorPrice({ price = p.price, cost = v.cost }) }
    end
  elseif kind == "dquest" then
    local ix = R.QuestIndex()
    if mob.kind == "item" then for _, id in ipairs(ix.items[mob.id] or {}) do quest(id, "reward") end return end
    local key = (mob.kind == "obj" and "o:" or "n:") .. mob.id
    for _, id in ipairs(ix.starts[key] or {}) do quest(id, "starts") end
    for _, id in ipairs(ix.ends[key] or {}) do quest(id, "ends") end
  else
    local rq = R.GetQuest(mob.id)
    if not rq then return end
    local q = { id = mob.id, mine = rq, rewards = {}, rep = {}, money = rq.m or 0, starts = { npcs = {}, objects = {}, items = {} },
                ends = { npcs = {}, objects = {} } }
    for c, id, n in (rq.r or ""):gmatch("(%a):(%d+):(%d+)") do
      q.rewards[#q.rewards + 1] = { kind = c == "c" and "choice" or "item", id = tonumber(id), count = tonumber(n) }
    end
    for key, into in pairs({ s = q.starts, e = q.ends }) do
      for _, s in ipairs(rq[key] or {}) do
        local c, id = s:match("^(%a):(%d+)$")
        table.insert(c == "o" and into.objects or into.npcs, tonumber(id))
      end
    end
    for _, e in ipairs(kind == "drew" and questRewardRows(q) or questGiverRows(q)) do
      if kind == "drew" then e.zone, e.levelText = e.levelText, "" end -- the type has the wider column
      out[#out + 1] = e
    end
  end
end

function UI.mineNote(kind, n, filtered)
  if kind == "drew" then
    return n == 0 and "It offered nothing when you read it, or it was read before Woogle kept rewards." or "What the quest window showed you. Click an item to look it up."
  elseif kind == "dgiv" then return "Who gave it to you and who took it. Click one to open it."
  elseif kind == "dquest" then return string.format("%d quests%s you have read. Click one to see what you recorded.", n, filtered)
  elseif kind == "dsold" then return string.format("%d vendors%s you saw selling it, with the price you saw.", n, filtered) end
  return string.format("%d sources%s, with your own rates. Click one to see everything you got there.", n, filtered)
end

function UI.mineTooltip(e)
  local open = UI.MINE_OPEN[e.kind]
  if e.kind == "item" then
    if DB.GetItem(e.id) and ns.MyData.Known("item", e.id) then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name or "", 1, 1, 1) end
  elseif e.kind == "quest" then questTooltip(e.id)
  elseif e.kind == "fish" then GameTooltip:SetText(e.name, 1, 0.82, 0)
  else sourceTooltip({ id = e.id, isObject = e.kind == "obj" }) end
  local t = math.max(e.t or 0, e.seen or 0)
  local when = fmtWhen(t)
  if when then GameTooltip:AddLine("Last on " .. when .. " (" .. fmtAgo(t) .. ")", 0.6, 0.8, 1) end
  if open then GameTooltip:AddLine("Right-click: open in " .. open[1] .. ", forget it", 0.5, 0.8, 1) end
end

-- The overview: how much there is of each kind; a click shows just that
function UI.mineOverview(f)
  local totals = recorder() and ns.MyData.Totals() or {}
  f.recent:SetText("What you have recorded")
  f.recent:SetShown(#totals > 0)
  for i, b in ipairs(f.rows) do
    local t = totals[i]
    b.entry, b.total = nil, t
    b:SetShown(t ~= nil)
    if t then
      b.icon:SetTexture(UI.MINE_ICON[t.key])
      b.left:SetText(t.label)
      b.context:SetText(tostring(t.count))
    end
  end
end
-- While the window is open on My Data: what you come across joins the list (every two seconds at most,
-- and not while the mouse is on it: rows don't move under a click)
function UI.mineTick()
  local R = recorder()
  if not R or not frame or not frame:IsShown() or state.view ~= "mobs" or SearchView.shown or UI.mineVersion == R.version then return end
  if frame.resultsPanel:IsMouseOver() then return end
  UI.mineVersion = R.version
  state.results = mobSearch(state.query)
  refreshResults()
  if frame.empty:IsShown() then UI.mineOverview(frame.empty) end
end
if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(2, UI.mineTick) end
function UI.mineShow(total)
  local m = UI.more("mobs")
  if total.key == "new" then m.new, state.loot.kind = true, "all" else m.new, state.loot.kind = nil, total.key end
  UI.searchAgain(mobSearch)
end

-- The Items view's Set tab: every piece of the item's set (yours marked, where each comes from),
-- then the set bonuses, green when you have enough pieces
function UI.setRows()
  local set = DB.GetItemSet(DB.ItemSetOf(state.item.id))
  state.set, state.setOwned = set, 0
  if not set then return end
  local owned = 0
  for i, id in ipairs(set.items) do
    local e = enrichItemRef({ id = id, chance = 0 })
    local have = ns.Lists and ns.Lists.ItemCount(id) or 0
    if (have or 0) > 0 then owned = owned + 1 end
    e.level, e.levelText = (have or 0) > 0 and 1 or 0, (have or 0) > 0 and "|cff33ff99yes|r" or ""
    local from = DB.ItemSourceLines(id, 1)[1] or ""
    e.zone, e.zoneSort, e.rightText, e.order = from, from, "", i
    state.all[#state.all + 1] = e
  end
  for i, b in ipairs(set.bonuses) do
    local text = string.format("(%d) %s", b.count, DB.ItemSetBonusText(b))
    local r = infoRow(text)
    if owned >= b.count then r.name = "|cff33ff99" .. text .. "|r" end
    r.order = #set.items + i
    state.all[#state.all + 1] = r
  end
  state.setOwned = owned
end

-- "Forget this", once confirmed
function UI.forget(kind, id)
  local R = recorder()
  if not R or not R.Forget(kind, id) then return end
  if ns.Tooltip and ns.Tooltip.Forget then ns.Tooltip.Forget() end
  if state.mob and state.mob.kind == kind and state.mob.id == id then state.mob = nil end
  if frame and state.view == "mobs" then
    state.results = mobSearch(state.query)
    if state.mob then selectMob(state.mob.kind, state.mob.id, true) else clearSelectionDisplay() refreshResults() end
  end
end

-- The details with nothing selected: the view's name, what to do and your recent lookups of its
-- kind, in place of the filter row and column headers. From updateFilterControls.
function UI.showEmpty(on)
  local f = frame.empty
  if not f then return end
  if not on then UI.noteRecent() end
  frame.filterRow:SetShown(not on)
  frame.colRow:SetShown(not on and state.view ~= "quests")
  f:SetShown(on)
  if not on then return end
  local nav
  for _, v in ipairs(UI.NAV) do if v[1] == state.view then nav = v end end
  f.icon:SetTexture(nav[4])
  f.title:SetText(nav[2])
  f.hint:SetText(UI.EMPTY_HINT[state.view] or nav[3])
  for _, b in ipairs(f.rows) do b.total = nil end
  if state.view == "mobs" then UI.mineOverview(f) return end
  f.recent:SetText("Recent")
  local kind = UI.RECENT_KIND[state.view]
  local list = kind and UI.recents(kind, #f.rows) or {}
  f.recent:SetShown(#list > 0)
  for i, b in ipairs(f.rows) do
    local e = list[i]
    b.entry = e
    b:SetShown(e ~= nil)
    if e then
      b.icon:SetTexture(SearchView.icon(e))
      b.left:SetText(SearchView.label(e) or e.name)
      b.context:SetText(SearchView.context(e) or "")
    end
  end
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
  -- the border from the backdrop; the background (an opaque base at the theme's opacity, under the
  -- dark dialog pattern, which is partly see-through) and the border's style from the theme
  frame:SetBackdrop({ edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  ns.Theme.Background(frame, ns.Theme.WindowInset)
  ns.Theme.Border(frame)
  frame:Hide()
  tinsert(UISpecialFrames, "WoogleFrame")

  -- (hidden while the All page shows: SearchView.highlight)
  local title = frame:CreateFontString(nil, "ARTWORK", "WoogleFontNormalLarge")
  title:SetPoint("TOP", 0, -18)
  title:SetText("Woogle")
  frame.title = title
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)
  -- flat: the button itself becomes a 20 px square level with Clear map pins, 4 px right of
  -- it (which ends 36 px from the right edge)
  ns.Theme.IconButton(close, "X", 0, "WoogleFontHighlight", { 20, 20, "TOPRIGHT", frame, "TOPRIGHT", -12, -14 }, 1)

  UI.buildBars()
  UI.buildNav()

  -- resize grip
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -10, 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  ns.Theme.Tint(grip)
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
  back:SetPoint("TOPLEFT", PAD_L - 2, -49)
  back:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
  back:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
  back:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
  back:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  ns.Theme.IconButton(back, "<", 2)
  back:SetScript("OnClick", function() goBack() end)
  back:SetScript("OnEnter", function(self)
    local prev = state.history[#state.history]
    if not prev then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Back", 1, 0.82, 0)
    local other = ListView.historyLine(prev)
    if other then
      if other ~= "" then GameTooltip:AddLine(other, 1, 1, 1) end
    elseif prev.view == "mobs" then
      local ent = sourceEntity(prev.mobKind, prev.id)
      if ent then GameTooltip:AddLine(ent.name .. " |cff888888(My Data)|r", 1, 1, 1) end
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
  ns.Theme.EditBox(search)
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

  -- left sidebar: search results (items, looted mobs/nodes/vendors, quests), full height
  local resultsPanel = CreateFrame("Frame", nil, frame)
  resultsPanel:SetPoint("TOPLEFT", PAD_L, -80)
  resultsPanel:SetPoint("BOTTOMLEFT", PAD_L, UI.SIDEBAR_BOTTOM)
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
  local function lineColor(hot) divider.line:SetColorTexture(1, hot and 0.82 or 1, hot and 0 or 1, hot and 0.7 or 0) end -- (the boxes' edges mark it; a line only on hover)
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
  frame.resultsEmpty = resultsPanel:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  frame.resultsEmpty:SetPoint("TOPLEFT", 4, -4)
  frame.resultsEmpty:SetPoint("TOPRIGHT", -28, -4)
  frame.resultsEmpty:SetJustifyH("LEFT")
  frame.resultsEmpty:SetText("No items match.")
  frame.resultsEmpty:Hide()

  -- header: selected item or mob
  local header = CreateFrame("Button", nil, frame)
  header:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD_L + SIDEBAR_W + GAP, -46)
  header:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -20, -46)
  header:SetHeight(36)
  header.icon = header:CreateTexture(nil, "ARTWORK")
  header.icon:SetSize(32, 32)
  header.icon:SetPoint("LEFT", 2, 0)
  header.name = header:CreateFontString(nil, "ARTWORK", "WoogleFontNormalLarge")
  header.name:SetPoint("TOPLEFT", header.icon, "TOPRIGHT", 8, -1)
  header.name:SetPoint("RIGHT", header, "RIGHT", -4, 0)
  header.name:SetJustifyH("LEFT")
  header.info = header:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  header.info:SetPoint("BOTTOMLEFT", header.icon, "BOTTOMRIGHT", 8, 1)
  header:SetScript("OnEnter", function(self)
    local V = VIEWS[state.view]
    if V and V.selectedId() then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if V.headerTooltip() then GameTooltip:Show() else GameTooltip:Hide() end
    elseif state.view == "items" and state.item then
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
  ListView.buildHeaderButton(header)

  -- quest text (Quests view): up to three wrapped lines under the header, where tabs sit elsewhere
  local questText = frame:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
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
    local tab = ns.Theme.Tab(frame)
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
  ns.Theme.EditBox(nameFilter)
  nameFilter:SetSize(120, 20)
  nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  nameFilter:SetAutoFocus(false)
  nameFilter:SetTextInsets(4, 4, 0, 0)
  nameFilter.placeholder = nameFilter:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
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
  ns.Theme.Check(hideFriendly)
  hideFriendly:SetSize(24, 24)
  hideFriendly:SetPoint("LEFT", nameFilter, "RIGHT", 10, 0)
  hideFriendly.label = hideFriendly:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  hideFriendly.label:SetPoint("LEFT", hideFriendly, "RIGHT", 2, 0)
  hideFriendly.label:SetText("Hide friendly")
  hideFriendly:SetScript("OnClick", filterCheckClick)
  frame.hideFriendly = hideFriendly
  frame.hideOtherSide = Zone.buildSideCheck(hideFriendly)
  frame.nextOnly = QuestLog.buildNextCheck(filterRow)

  -- column headers
  local colRow = buildColumnHeaders(filterRow)
  frame.colRow = colRow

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
  GraphView.build(header)
  frame:SetScript("OnSizeChanged", applySidebarWidth) -- a narrower window can squeeze the sidebar

  frame.sourceNote = frame:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  frame.sourceNote:SetPoint("TOPLEFT", sourcesPanel, "BOTTOMLEFT", 4, -4)
  frame.sourceNote:SetPoint("TOPRIGHT", sourcesPanel, "BOTTOMRIGHT", -4, -4)
  frame.sourceNote:SetJustifyH("LEFT")

  UI.buildBoxes()
  UI.buildEmpty()
  buildLootFilters()
  Npc.buildFilters()
  QuestLog.buildFilters()
  Zone.buildFilters()
  for _, V in pairs(VIEWS) do V.buildFilters() end
  ItemFilter.build()
  ListView.build()
  SearchView.build()
  restoreLayout()
  applySidebarWidth()
  layoutSidebar()
  updateFilterControls()
  relayoutSources()
  relayoutResults()
  wireWindowEvents()
  UI.ApplyOptions()
  ns.Theme.Apply()
end

---------------------------------------------------------------- public API
-- Your progress on a quest ("done", "ready", "active" or nil), for the tracker
UI.QuestStatus = questStatus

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

-- Open the My Data view, optionally searching for a mob/node name.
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

-- The Objects view (chests, herbs, veins, quest objects), optionally searching a name.
function UI.OpenObjects(query)
  if not frame then build() end
  frame:Show()
  setView("objects")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- The Spells view (trainer spells and recipes), optionally searching a name.
function UI.OpenSpells(query)
  if not frame then build() end
  frame:Show()
  setView("spells")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- The Factions view (where to gain reputation), optionally searching a name.
function UI.OpenFactions(query)
  if not frame then build() end
  frame:Show()
  setView("factions")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- From anywhere (the setup, the update popup, /woogle news): the window on a page
function UI.OpenPage(name)
  if not frame then build() end
  frame:Show()
  UI.ShowPage(name)
end

-- The Events view, optionally searching a name.
function UI.OpenEvents(query)
  if not frame then build() end
  frame:Show()
  setView("events")
  setSearchText(query or "")
  runSearch(query or "")
end

-- The Lists view, optionally on the list with this name.
function UI.OpenLists(query)
  if not frame then build() end
  frame:Show()
  setView("lists")
  if query and query ~= "" then
    setSearchText(query)
    runSearch(query)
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

-- The All page: one search across items, quests, NPCs, spells, objects, zones and your lists
-- (/woogle <text>). An item, quest or spell link is unambiguous: it opens straight away.
function UI.OpenAll(query)
  if not frame then build() end
  frame:Show()
  if query and (query:find("|Hitem:") or query:find("|Hquest:") or query:find("|Hspell:")) then
    local res = ns.Search.All(query)
    if res.top[1] then SearchView.openResult(res.top[1]) return end
  end
  SearchView.show(query or nil)
end

-- I'm Feeling Lucky: the top result of the All search, opened in its own view (Back: the results).
function UI.Lucky(query)
  if not frame then build() end
  frame:Show()
  SearchView.show(query or "")
  SearchView.lucky(query or "")
end

-- Show/hide. Opens on the view chosen in Options ("Open on"), or the last one used.
local function openOn(view)
  if view == "all" then SearchView.show() elseif view ~= "last" then setView(view) end
end
function UI.Toggle()
  local view = ns.Options and ns.Options.Get("openView") or "last"
  if not frame then
    UI.Open()
    if view ~= "items" then openOn(view) end
    return
  end
  if frame:IsShown() then frame:Hide() return end
  frame:Show()
  openOn(view)
end

function UI.ShowItem(id)
  UI.Open(tostring(id))
end

-- Memory: the decode caches (DB.ClearCaches) are emptied UI.CACHE_CLEAR_DELAY seconds after the
-- window closes, unless it opens again first, and every UI.CACHE_CLEAR_EVERY seconds while it stays
-- closed (tooltips fill them too, with or without the window).
-- The indexes (DB.ReleaseIndexes, Search.ReleaseIndexes) go UI.INDEX_RELEASE_DELAY seconds after
-- the window closes: they take a moment to build again, so only once it has stayed closed a while.
UI.CACHE_CLEAR_DELAY, UI.CACHE_CLEAR_EVERY, UI.INDEX_RELEASE_DELAY, UI.cacheClearToken = 60, 600, 300, 0
function UI.IsShown() return frame ~= nil and frame:IsShown() end
function UI.ReleaseIndexes()
  ns.MyData.Release()
  DB.ReleaseIndexes()
  Search.ReleaseIndexes()
end
function UI.ClearCachesLater()
  UI.cacheClearToken = UI.cacheClearToken + 1
  UI.hiddenAt = GetTime and GetTime() or nil
  local token = UI.cacheClearToken
  C_Timer.After(UI.CACHE_CLEAR_DELAY, function()
    if token == UI.cacheClearToken and not UI.IsShown() then DB.ClearCaches() end
  end)
  C_Timer.After(UI.INDEX_RELEASE_DELAY, function()
    if token == UI.cacheClearToken and not UI.IsShown() then UI.ReleaseIndexes() end
  end)
end
-- For /woogle mem: when the automatic cleanup next empties the caches and releases the indexes
-- (the timers of UI.ClearCachesLater, else the ticker below), as a line of text; nil without a clock.
function UI.CleanupStatus(now)
  now = now or (GetTime and GetTime())
  if not now then return nil end
  local function clock(s) s = math.max(0, math.floor(s + 0.5)) return string.format("%d:%02d", math.floor(s / 60), s % 60) end
  if UI.IsShown() then
    return string.format("auto-cleanup: when the window closes (caches %s after, indexes %s after)",
      clock(UI.CACHE_CLEAR_DELAY), clock(UI.INDEX_RELEASE_DELAY))
  end
  local every = UI.CACHE_CLEAR_EVERY
  local tick = UI.tickerStart and (every - (now - UI.tickerStart) % every) or nil
  local since = UI.hiddenAt and (now - UI.hiddenAt) or nil
  local cachesIn, indexesIn = tick, tick
  if since and since < UI.CACHE_CLEAR_DELAY then cachesIn = math.min(UI.CACHE_CLEAR_DELAY - since, tick or math.huge) end
  if since and since < UI.INDEX_RELEASE_DELAY then indexesIn = UI.INDEX_RELEASE_DELAY - since end -- the ticker waits for it
  local parts = {}
  if cachesIn and indexesIn and clock(cachesIn) == clock(indexesIn) then
    parts[1] = "caches and indexes in " .. clock(cachesIn)
  else
    if cachesIn then parts[#parts + 1] = "caches in " .. clock(cachesIn) end
    if indexesIn then parts[#parts + 1] = "indexes in " .. clock(indexesIn) end
  end
  if #parts == 0 then return nil end
  local after = tick and string.format("; then every %d minutes while it stays closed", every / 60) or ""
  return "auto-cleanup: " .. table.concat(parts, ", ")
    .. (since and (" (window closed " .. clock(since) .. " ago" .. after .. ")") or (" (window not opened yet" .. after .. ")"))
end
if C_Timer and C_Timer.NewTicker then
  UI.tickerStart = GetTime and GetTime() or nil
  -- while the window stays closed (tooltips build caches and indexes too, window or not)
  C_Timer.NewTicker(UI.CACHE_CLEAR_EVERY, function()
    if UI.IsShown() then return end
    local closedFor = (GetTime and UI.hiddenAt) and (GetTime() - UI.hiddenAt) or math.huge
    if closedFor >= UI.INDEX_RELEASE_DELAY then UI.ReleaseIndexes() else DB.ClearCaches() end
  end)
end

-- Shift-clicking an item while the search box has focus searches it in the Items view.
hooksecurefunc("ChatEdit_InsertLink", function(link)
  if frame and frame:IsShown() and frame.search:HasFocus() and link and link:find("|Hitem:") then
    setView("items")
    setSearchText(link)
    runSearch(link)
  end
end)

-- The addon compartment (the minimap's addon list): left-click opens or closes the window,
-- right-click opens Woogle's options, like the minimap button.
function Woogle_OnAddonCompartmentClick(_, mouse)
  if mouse == "RightButton" and ns.Options then ns.Options.Open() else UI.Toggle() end
end
