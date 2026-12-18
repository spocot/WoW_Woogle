-- Decoders over the compact generated tables. Everything returned here is a fresh table.
local _, ns = ...
local data = ns.data
local DB = {}
ns.DB = DB

local tonumber, strsplit, gmatch, floor = tonumber, strsplit, string.gmatch, math.floor
-- Item fields 16-28 live in one table per field (data.itemX[n][itemId], Core/Namespace.lua), not
-- in the rows; itemField reads any field by number
local X = data.itemX
local function itemField(id, row, n)
  if n <= 15 then return row and row[n] end
  return X[n][id]
end

-- Long builds in slices: DB.RunInSlices(fn, done) runs `fn` as a coroutine, DB.SLICE seconds per
-- frame, then calls done(). Builders call DB.Pause() in their long loops: it yields once the slice
-- is used up (force: always, before a step that can't pause), and does nothing when the builder was called directly (the
-- caller needs the answer now). Pause only in loops over the bundled data, which never changes: not
-- inside table.sort or over recorded data, and don't publish a half-built index before pausing.
DB.SLICE = 0.010
local slice -- the job running now: { co =, deadline = }
function DB.Pause(force)
  if not slice or coroutine.running() ~= slice.co or not GetTimePreciseSec then return end
  if force or GetTimePreciseSec() >= slice.deadline then coroutine.yield() end
end
function DB.RunInSlices(fn, done)
  local job = { co = coroutine.create(fn) }
  local function step()
    job.deadline = (GetTimePreciseSec and GetTimePreciseSec() or 0) + DB.SLICE
    slice = job
    local ok, err = coroutine.resume(job.co)
    slice = nil
    if not ok and geterrorhandler then geterrorhandler()(err) end
    if coroutine.status(job.co) == "dead" then done() return end
    C_Timer.After(0, step)
  end
  step()
end

DB.RANK = { [0] = "", [1] = "Elite", [2] = "Rare Elite", [3] = "Boss", [4] = "Rare" }
DB.KIND = { drops = 7, objs = 8, skin = 9, pick = 10 } -- source kinds; recipe usage is DB.GetUsedIn, vendors DB.GetVendors
DB.UNKNOWN_CHANCE = -1 -- a source without a known chance ("npc:?" in the data); shown as "?"

-- Parse "npc:chance[flags];npc:chance;+N" into { {id=, chance=, quest=bool}, ... }, more
local sourceCache = {}
local function decodeSources(str)
  if not str then return nil, 0 end
  local cached = sourceCache[str]
  if cached then return cached[1], cached[2] end
  local list, more = {}, 0
  for token in gmatch(str, "[^;]+") do
    local id, chance, flags = token:match("^(%d+):([%d%.]+)(%a*)$")
    if id then
      list[#list + 1] = { id = tonumber(id), chance = tonumber(chance), quest = flags:find("q") ~= nil, wowhead = flags:find("w") ~= nil }
    elseif token:match("^%d+:%?$") then
      -- "npc:?": QuestieDB says this source has it in Forever, but no open data gives a chance.
      -- chance -1 sorts it last and shows as "?" until your own (or pooled) loot gives a rate.
      list[#list + 1] = { id = tonumber(token:match("^%d+")), chance = DB.UNKNOWN_CHANCE, unknown = true }
    else
      local n = token:match("^%+(%d+)$")
      if n then more = tonumber(n) end
    end
  end
  sourceCache[str] = { list, more }
  return list, more
end

-- Parse "uiMap:x,y|x,y;uiMap:...;i<areaId>" into spawns={[uiMap]={x1,y1,x2,y2,...}}, instances={areaId,...}
-- Points are flat lists (x and y in turn: a table per point cost about 10 MB once most NPCs were
-- decoded): DB.PointCount(pts) counts them, point i is pts[2i-1], pts[2i].
local spawnCache = {}
local function decodeSpawns(str)
  if not str then return nil, nil end
  local cached = spawnCache[str]
  if cached then return cached[1], cached[2] end
  local spawns, instances = {}, {}
  for token in gmatch(str, "[^;]+") do
    local area = token:match("^i(%d+)$")
    if area then
      instances[#instances + 1] = tonumber(area)
    else
      local uiMap, pts = token:match("^(%d+):(.+)$")
      if uiMap then
        local list, n = {}, 0
        for x, y in gmatch(pts, "([%d%.]+),([%d%.]+)") do
          list[n + 1], list[n + 2], n = tonumber(x), tonumber(y), n + 2
        end
        spawns[tonumber(uiMap)] = list
      end
    end
  end
  spawnCache[str] = { spawns, instances }
  return spawns, instances
end

local function rec() return ns.Recorder and ns.Recorder.IsReady() and ns.Recorder or nil end

---------------------------------------------------------------- other players' data (Recorder/Sync.lua)
-- One index over every stored player, built on first use and after new data arrives:
--   src[kind][source] = { n = corpses, players = }   seen[kind][item][source] = times seen
--   items[kind][source] = { [item] = true }           vend[item][npc] = newest sighting
--   names[npc], itemNames[item], pos[npc], opos[object]: first player's
local peerIdx
function DB.InvalidatePeers() peerIdx = nil if DB.InvalidateFactions then DB.InvalidateFactions() end end
local function opt(key) return ns.Options and ns.Options.Get(key) end
local function useCommunity() return opt("syncUse") ~= false and ns.Sync ~= nil end
local function peerIndex()
  if peerIdx then return peerIdx end
  local idx = { src = {}, seen = {}, items = {}, vend = {}, names = {}, itemNames = {}, pos = {}, opos = {} }
  for _, kind in ipairs({ "drops", "skin", "pick", "objs", "fish" }) do idx.src[kind], idx.seen[kind], idx.items[kind] = {}, {}, {} end
  for origin, p in pairs(ns.Sync and ns.Sync.Peers() or {}) do
    for kind, bySrc in pairs(idx.src) do
      for source, s in pairs(p[kind] or {}) do
        local st = bySrc[source]
        if not st then st = { n = 0, players = 0 } bySrc[source] = st end
        st.n, st.players = st.n + (s.n or 0), st.players + 1
        local list = idx.items[kind][source]
        if not list then list = {} idx.items[kind][source] = list end
        for item, it in pairs(s.i or {}) do
          local bi = idx.seen[kind][item]
          if not bi then bi = {} idx.seen[kind][item] = bi end
          bi[source] = (bi[source] or 0) + (it[1] or 0)
          list[item] = true
        end
      end
    end
    for npc, v in pairs(p.vend or {}) do
      for item, e in pairs(v.i or {}) do
        local byNpc = idx.vend[item]
        if not byNpc then byNpc = {} idx.vend[item] = byNpc end
        local cur = byNpc[npc]
        if not cur or (e.t or 0) > (cur.t or 0) then
          byNpc[npc] = { p = e.p, s = e.s, l = e.l, t = e.t, r = e.r, q = e.q, who = p.name or origin }
        end
      end
    end
    for npc, n in pairs(p.names or {}) do idx.names[npc] = idx.names[npc] or n end
    for item, it in pairs(p.items or {}) do idx.itemNames[item] = idx.itemNames[item] or it end
    for npc, byMap in pairs(p.pos or {}) do idx.pos[npc] = idx.pos[npc] or byMap end
    for obj, byMap in pairs(p.opos or {}) do idx.opos[obj] = idx.opos[obj] or byMap end
  end
  peerIdx = idx
  return idx
end

-- The pooled rate of `item` from `source`: your counts plus every stored player's. Returns
-- { seen, looted, players, chance } with chance set only when enough players and corpses back it
-- (Options: minimum players; Recorder.MIN_SAMPLES corpses). nil when nobody else has the source.
local function community(kind, source, item, ownSeen, ownLooted)
  if not useCommunity() then return nil end
  local idx = peerIndex()
  local st = idx.src[kind] and idx.src[kind][source]
  if not st then return nil end
  local bi = idx.seen[kind] and idx.seen[kind][item]
  local c = { seen = (bi and bi[source] or 0) + (ownSeen or 0), looted = st.n + (ownLooted or 0),
              players = st.players + ((ownLooted or 0) > 0 and 1 or 0) }
  local r = rec()
  if c.looted > 0 and c.players >= (opt("syncMinPlayers") or 2) and c.looted >= (r and r.MIN_SAMPLES or 10) then
    c.chance = c.seen / c.looted * 100
  end
  return c
end
DB.Community = community

-- Pool a source entry (from GetSources, GetFished, GetNpcLoot): unless your own rate already
-- counts (MIN_SAMPLES corpses), a pooled rate replaces the Classic one. Sets cSeen, cLooted,
-- cPlayers and fromCommunity.
local function applyCommunity(e, kind, source, item)
  local r = rec()
  if e.fromRecord and (e.looted or 0) >= (r and r.MIN_SAMPLES or 10) then return end
  local c = community(kind, source, item, e.seen, e.looted)
  if not c then return end
  e.cSeen, e.cLooted, e.cPlayers = c.seen, c.looted, c.players
  if c.chance then e.chance, e.fromCommunity, e.fromRecord = c.chance, true, nil end
end

-- Sources other players got an item from (kind): { [source] = true }, or nil
local function peerSourcesOf(kind, item)
  if not useCommunity() then return nil end
  local bi = peerIndex().seen[kind]
  return bi and bi[item] or nil
end

local function recHas(id, kind)
  local r = rec()
  return (r ~= nil and r.HasSources(id, kind)) or peerSourcesOf(kind, id) ~= nil
end

-- Names, items and positions other players recorded (for NPCs, items and objects the bundled data lacks)
function DB.PeerNpcNames() return useCommunity() and peerIndex().names or {} end
function DB.PeerItemNames() return useCommunity() and peerIndex().itemNames or {} end

-- true when every drop source is quest-only (the item drops only while you are on the quest)
local function questOnlyDrops(str)
  local list = decodeSources(str)
  if not list or #list == 0 then return false end
  for i = 1, #list do if not list[i].quest then return false end end
  return true
end

-- Quests the recorder saw give an item (Recorder.RecordQuest): { questId, ... } or nil
local function recordedRewardOf(itemId)
  local r = rec()
  return r and r.QuestIndex and r.QuestIndex().items[itemId] or nil
end

-- An item's quality: the data's, or for an item it has none for (Forever items added from
-- AllTheThings and QuestieDB, which don't say) the game's once it knows the item, else Common
-- (and the game is asked to load it, once).
local qualityAsked = {}
local function itemQuality(id, row)
  if row[2] then return row[2] end
  local get = C_Item and C_Item.GetItemQualityByID
  if get then
    local ok, q = pcall(get, id)
    if ok and type(q) == "number" then return q end
    if not qualityAsked[id] and C_Item.RequestLoadItemDataByID then qualityAsked[id] = true pcall(C_Item.RequestLoadItemDataByID, id) end
  end
  return 1
end

function DB.GetItem(id)
  local row = data.items[id]
  if not row then
    -- an item only the loot recorder knows (e.g. a Forever item hidden when the data was built)
    local r = rec()
    local ri = (r and r.GetItem(id)) or DB.PeerItemNames()[id]
    if not ri then return nil end
    return { id = id, name = ri[1], quality = ri[2] or 1, itemLevel = 0, requiredLevel = 0, recordedOnly = true,
             hasDrops = recHas(id, "drops"), hasObjects = recHas(id, "objs"), hasSkinning = recHas(id, "skin"), hasPickpocket = recHas(id, "pick"),
             hasFished = recHas(id, "fish"),
             hasVendors = (r ~= nil and r.HasVendorsOf(id)) or (useCommunity() and peerIndex().vend[id] ~= nil) }
  end
  return { id = id, name = row[1], quality = itemQuality(id, row), class = row[3], subclass = row[4], itemLevel = row[5], requiredLevel = row[6],
           -- (your loot from a pool's mobs is listed under the pool, so it alone doesn't make a Dropped by)
           hasDrops = row[7] ~= nil or (recHas(id, "drops") and (X[25][id] == nil or #(DB.GetSources(id, "drops") or {}) > 0)),
           hasObjects = row[8] ~= nil or recHas(id, "objs"),
           hasSkinning = row[9] ~= nil or recHas(id, "skin"), hasPickpocket = row[10] ~= nil or recHas(id, "pick"),
           hasUsedIn = row[11] ~= nil, hasCreatedBy = row[12] ~= nil,
           hasQuests = row[13] ~= nil or row[14] ~= nil or row[15] ~= nil or recordedRewardOf(id) ~= nil,
           -- quest item: Quest class, starts a quest, or a quest objective that only drops while on the quest
           isQuestItem = row[3] == 12 or row[15] ~= nil or (row[14] ~= nil and questOnlyDrops(row[7])), isQuestReward = row[13] ~= nil,
           hasVendors = X[16][id] ~= nil or (rec() ~= nil and rec().HasVendorsOf(id)) or (useCommunity() and peerIndex().vend[id] ~= nil),
           buyPrice = X[17][id], buyStack = X[18][id],
           hasFished = X[19][id] ~= nil or recHas(id, "fish"), hasFoundIn = X[20][id] ~= nil, hasContents = X[21][id] ~= nil,
           hasDisenchant = X[22][id] ~= nil and data.disenchant[X[22][id]] ~= nil, hasDisenchantedFrom = X[23][id] ~= nil,
           event = X[24][id], eventName = X[24][id] and DB.GetEventName(X[24][id]) or nil, itemSet = DB.ItemSetOf(id),
           hasPool = X[25][id] ~= nil, -- a world drop: in loot pools many mobs share (DB.GetItemPools)
           isNewInForever = X[26][id] == 2, isSoD = X[26][id] == 1,
           slot = X[27][id], classMask = X[28][id] } -- equip slot (InventoryType), classes allowed (nil: any)
end

---------------------------------------------------------------- item filters (Items sidebar)
-- Slots and weapon types, keyed for the Items sidebar's dropdown: inv = InventoryType ids, or
-- cls (item class) and sub (subclass). DB.ITEM_SLOT_GROUPS orders them for the menu.
DB.ITEM_SLOTS = {
  head = { inv = { 1 } }, neck = { inv = { 2 } }, shoulder = { inv = { 3 } }, back = { inv = { 16 } },
  chest = { inv = { 5, 20 } }, shirt = { inv = { 4 } }, tabard = { inv = { 19 } }, wrist = { inv = { 9 } },
  hands = { inv = { 10 } }, waist = { inv = { 6 } }, legs = { inv = { 7 } }, feet = { inv = { 8 } },
  finger = { inv = { 11 } }, trinket = { inv = { 12 } }, shield = { inv = { 14 } }, holdable = { inv = { 23 } },
  relic = { inv = { 28 } },
  weapon = { cls = 2 }, onehand = { inv = { 13, 21, 22 } }, twohand = { inv = { 17 } }, ranged = { inv = { 15, 25, 26 } },
  dagger = { cls = 2, sub = 15 }, fist = { cls = 2, sub = 13 }, axe1 = { cls = 2, sub = 0 }, axe2 = { cls = 2, sub = 1 },
  mace1 = { cls = 2, sub = 4 }, mace2 = { cls = 2, sub = 5 }, sword1 = { cls = 2, sub = 7 }, sword2 = { cls = 2, sub = 8 },
  polearm = { cls = 2, sub = 6 }, staff = { cls = 2, sub = 10 }, bow = { cls = 2, sub = 2 }, gun = { cls = 2, sub = 3 },
  crossbow = { cls = 2, sub = 18 }, wand = { cls = 2, sub = 19 }, thrown = { cls = 2, sub = 16 }, fishing = { cls = 2, sub = 20 },
  bag = { inv = { 18 } }, ammo = { inv = { 24 } },
  -- not gear: by item class and subclass
  consumable = { cls = 0 }, potion = { cls = 0, sub = 1 }, elixir = { cls = 0, sub = 2 }, flask = { cls = 0, sub = 3 },
  scroll = { cls = 0, sub = 4 }, food = { cls = 0, sub = 5 }, kit = { cls = 0, sub = 6 }, bandage = { cls = 0, sub = 7 },
  trade = { cls = 7 }, parts = { cls = 7, sub = 1 }, cloth = { cls = 7, sub = 5 }, hide = { cls = 7, sub = 6 }, ore = { cls = 7, sub = 7 },
  meat = { cls = 7, sub = 8 }, herb = { cls = 7, sub = 9 }, elemental = { cls = 7, sub = 10 }, reagent = { cls = 5 },
  recipe = { cls = 9 }, r_alchemy = { cls = 9, sub = 6 }, r_smith = { cls = 9, sub = 4 }, r_cooking = { cls = 9, sub = 5 },
  r_enchant = { cls = 9, sub = 8 }, r_engineer = { cls = 9, sub = 3 }, r_firstaid = { cls = 9, sub = 7 },
  r_leather = { cls = 9, sub = 1 }, r_tailor = { cls = 9, sub = 2 }, r_book = { cls = 9, sub = 0 },
  mount = { cls = 15, sub = 5 }, pet = { cls = 15, sub = 2 }, key = { cls = 13 }, questitem = { cls = 12 },
}
for _, s in pairs(DB.ITEM_SLOTS) do
  if s.inv then local set = {} for _, v in ipairs(s.inv) do set[v] = true end s.invSet = set end
end
DB.ITEM_SLOT_GROUPS = {
  { "Armor and jewelry", { { "head", "Head" }, { "neck", "Neck" }, { "shoulder", "Shoulder" }, { "back", "Back" }, { "chest", "Chest" },
    { "wrist", "Wrist" }, { "hands", "Hands" }, { "waist", "Waist" }, { "legs", "Legs" }, { "feet", "Feet" }, { "finger", "Finger" },
    { "trinket", "Trinket" }, { "shield", "Shield" }, { "holdable", "Held in off-hand" }, { "relic", "Relic" }, { "shirt", "Shirt" },
    { "tabard", "Tabard" } } },
  { "Weapons", { { "weapon", "All weapons" }, { "onehand", "One-handed" }, { "twohand", "Two-handed" }, { "ranged", "Ranged" },
    { "dagger", "Daggers" }, { "fist", "Fist weapons" }, { "axe1", "One-handed axes" }, { "axe2", "Two-handed axes" },
    { "mace1", "One-handed maces" }, { "mace2", "Two-handed maces" }, { "sword1", "One-handed swords" }, { "sword2", "Two-handed swords" },
    { "polearm", "Polearms" }, { "staff", "Staves" }, { "bow", "Bows" }, { "gun", "Guns" }, { "crossbow", "Crossbows" },
    { "wand", "Wands" }, { "thrown", "Thrown" }, { "fishing", "Fishing poles" } } },
  { "Consumables", { { "consumable", "All consumables" }, { "potion", "Potions" }, { "elixir", "Elixirs" }, { "flask", "Flasks" },
    { "scroll", "Scrolls" }, { "food", "Food and drink" }, { "bandage", "Bandages" }, { "kit", "Armor kits and oils" } } },
  { "Trade goods", { { "trade", "All trade goods" }, { "cloth", "Cloth and thread" }, { "hide", "Leather and hides" }, { "ore", "Metal and stone" },
    { "herb", "Herbs" }, { "meat", "Meat and fish" }, { "elemental", "Elemental" }, { "parts", "Parts" }, { "reagent", "Reagents" } } },
  { "Recipes", { { "recipe", "All recipes" }, { "r_alchemy", "Alchemy recipes" }, { "r_smith", "Blacksmithing plans" }, { "r_cooking", "Cooking recipes" },
    { "r_enchant", "Enchanting formulas" }, { "r_engineer", "Engineering schematics" }, { "r_firstaid", "First Aid manuals" },
    { "r_leather", "Leatherworking patterns" }, { "r_tailor", "Tailoring patterns" }, { "r_book", "Class books" } } },
  { "Other", { { "bag", "Bags" }, { "ammo", "Ammo" }, { "mount", "Mounts" }, { "pet", "Companion pets" }, { "key", "Keys" },
    { "questitem", "Quest items" } } },
}
-- Armor types: item class 4 subclasses
DB.ARMOR_TYPES = { cloth = 1, leather = 2, mail = 3, plate = 4 }

-- Who can use what (Classic): weapon subclass -> classes; armor subclass -> { [classId] = from level }
local ALL_CLASSES = { [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [7] = true, [8] = true, [9] = true, [11] = true }
local function classSet(...) local t = {} for _, c in ipairs({ ... }) do t[c] = true end return t end
DB.WEAPON_USERS = {
  [0] = classSet(1, 2, 3, 7), [1] = classSet(1, 2, 3, 7), [2] = classSet(1, 3, 4), [3] = classSet(1, 3, 4),
  [4] = classSet(1, 2, 4, 5, 7, 11), [5] = classSet(1, 2, 7, 11), [6] = classSet(1, 2, 3), [7] = classSet(1, 2, 3, 4, 8, 9),
  [8] = classSet(1, 2, 3), [10] = classSet(1, 3, 5, 7, 8, 9, 11), [13] = classSet(1, 3, 4, 7, 11), [14] = ALL_CLASSES,
  [15] = classSet(1, 3, 4, 5, 7, 8, 9, 11), [16] = classSet(1, 3, 4), [18] = classSet(1, 3, 4), [19] = classSet(5, 8, 9),
  [20] = ALL_CLASSES,
}
DB.ARMOR_USERS = {
  [2] = { [1] = 1, [2] = 1, [3] = 1, [4] = 1, [7] = 1, [11] = 1 },
  [3] = { [1] = 1, [2] = 1, [3] = 40, [7] = 40 },
  [4] = { [1] = 40, [2] = 40 },
  [6] = { [1] = 1, [2] = 1, [7] = 1 }, [7] = { [2] = 1 }, [8] = { [11] = 1 }, [9] = { [7] = 1 },
}

-- Can a class use an item (its class restriction, weapon skills, armor; level: the level mail and
-- plate need, when given)? Items that aren't weapons or armor only check the restriction.
function DB.ItemUsableBy(cls, sub, mask, classId, level)
  if not classId then return true end
  if mask and math.floor(mask / 2 ^ (classId - 1)) % 2 ~= 1 then return false end
  if cls == 2 then
    local users = DB.WEAPON_USERS[sub or -1]
    return users ~= nil and users[classId] == true
  end
  if cls == 4 then
    local users = DB.ARMOR_USERS[sub or -1]
    if not users then return true end -- cloth, jewelry, cloaks
    local from = users[classId]
    return from ~= nil and (not level or level >= from)
  end
  return true
end

-- How to get an item, for the Items sidebar's Source filter: the item row fields that say so
-- (drops 7, objects 8, crafted 12, quest reward 13, vendor 16, fished 19, in a container 20,
-- disenchanting 23, world drop: loot pools 25). Bundled data only: your own loot doesn't count.
DB.ITEM_SOURCES = {
  drop = { 7 }, world = { 25 }, vendor = { 16 }, quest = { 13 }, crafted = { 12 }, object = { 8 },
  fished = { 19 }, container = { 20 }, disenchant = { 23 },
}
DB.ITEM_SOURCE_CHOICES = {
  { "any", "Any source" }, { "drop", "Dropped by mobs" }, { "world", "World drop" }, { "vendor", "Sold by a vendor" },
  { "quest", "Quest reward" }, { "crafted", "Crafted" }, { "object", "From chests and nodes" }, { "fished", "Fished" },
  { "container", "In a container" }, { "disenchant", "Disenchanting" },
}
-- Required levels around yours, for the Level filter: { key, label, from, to } (added to your level;
-- no from: no lower limit)
DB.ITEM_LEVEL_WINDOWS = { { "any", "Any level" }, { "mine", "Up to my level", nil, 0 }, { "near", "My last 10 levels", -10, 0 },
                          { "next5", "Next 5 levels", 1, 5 }, { "next10", "Next 10 levels", 1, 10 } }
-- -> lowest, highest required level (nil: no limit)
function DB.LevelWindow(key, level)
  for _, w in ipairs(DB.ITEM_LEVEL_WINDOWS) do
    if w[1] == key and w[4] and level then return w[3] and level + w[3] or nil, level + w[4] end
  end
end
DB.ITEM_QUALITY_CHOICES = { { 0, "Any quality" }, { 2, "Uncommon or better" }, { 3, "Rare or better" }, { 4, "Epic or better" } }

-- Does an item row pass the Items sidebar's filters? spec = { slot = DB.ITEM_SLOTS key, armor =
-- DB.ARMOR_TYPES key, level / minLevel = highest / lowest required level, classId = your class, hideSoD,
-- source = DB.ITEM_SOURCES key, minQuality }
local function itemRowMatches(id, row, spec)
  if spec.hideSoD and X[26][id] == 1 then return false end
  if spec.minQuality and itemQuality(id, row) < spec.minQuality then return false end
  local src = spec.source and DB.ITEM_SOURCES[spec.source]
  if src then
    local any = false
    for _, f in ipairs(src) do if itemField(id, row, f) ~= nil then any = true break end end
    if not any then return false end
  end
  local s = spec.slot and DB.ITEM_SLOTS[spec.slot]
  if s then
    if s.invSet and not s.invSet[X[27][id] or 0] then return false end
    if s.cls and row[3] ~= s.cls then return false end
    if s.sub and row[4] ~= s.sub then return false end
  end
  local armor = spec.armor and DB.ARMOR_TYPES[spec.armor]
  if armor and (row[3] ~= 4 or row[4] ~= armor or (X[27][id] or 0) == 0) then return false end
  if spec.level and (row[6] or 0) > spec.level then return false end
  if spec.minLevel and (row[6] or 0) < spec.minLevel then return false end
  if spec.classId and not DB.ItemUsableBy(row[3], row[4], X[28][id], spec.classId, spec.level) then return false end
  return true
end
function DB.ItemMatches(id, spec)
  local row = data.items[id]
  if not row then return not (spec.slot or spec.armor or spec.source or spec.minQuality) end -- recorder-only items
  return itemRowMatches(id, row, spec)
end

-- Every item with a known source (drops, vendors, quests, crafting, ...) that passes the filters,
-- for browsing a slot without a name: highest required level first, then item level, quality, name.
function DB.FilterItems(spec)
  local out = {}
  for id, row in pairs(data.items) do
    local known = row[7] or row[8] or row[9] or row[10] or row[12] or row[13]
      or X[16][id] or X[19][id] or X[20][id] or X[23][id] or X[25][id]
    if known and itemRowMatches(id, row, spec) then out[#out + 1] = id end
  end
  local items = data.items
  table.sort(out, function(a, b)
    local ra, rb = items[a], items[b]
    if (ra[6] or 0) ~= (rb[6] or 0) then return (ra[6] or 0) > (rb[6] or 0) end
    if (ra[5] or 0) ~= (rb[5] or 0) then return (ra[5] or 0) > (rb[5] or 0) end
    if (ra[2] or 0) ~= (rb[2] or 0) then return (ra[2] or 0) > (rb[2] or 0) end
    if ra[1] ~= rb[1] then return ra[1] < rb[1] end
    return a < b
  end)
  return out
end

-- A world event's name ("Hallow's End"), or nil.
function DB.GetEventName(id) return id and data.events[id] or nil end

-- World events, one per name (the Darkmoon Faire and Hallow's End have several ids):
-- { key = its first id, name, lname, ids = { ... }, times = { { holiday, start, every, length }, ... }
-- (Classic's schedule in seconds, from its ids that are holidays, else all) }, by name
local eventList
function DB.GetEvents()
  if eventList then return eventList end
  local byName = {}
  eventList = {}
  local ids = {}
  for id in pairs(data.events) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    local name = data.events[id]
    local ev = byName[name]
    if not ev then
      ev = { key = id, name = name, lname = string.lower(name), ids = {}, times = {} }
      byName[name] = ev
      eventList[#eventList + 1] = ev
    end
    ev.ids[#ev.ids + 1] = id
    local t = data.eventTimes[id]
    if t then
      local h, s, every, len = t:match("^(%d+);(%d+);(%d+);(%d+)$")
      if h then ev.times[#ev.times + 1] = { holiday = tonumber(h), start = tonumber(s), every = tonumber(every) * 60, length = tonumber(len) * 60 } end
    end
  end
  for _, ev in ipairs(eventList) do
    local holidays = {}
    for _, t in ipairs(ev.times) do if t.holiday > 0 then holidays[#holidays + 1] = t end end
    if #holidays > 0 then ev.times = holidays end
  end
  table.sort(eventList, function(a, b) return a.name < b.name end)
  return eventList
end

function DB.GetEventGroup(key)
  for _, ev in ipairs(DB.GetEvents()) do if ev.key == key then return ev end end
  return nil
end

-- Classic's schedule: the window it is on now (start, finish, true) or the next one (start, finish,
-- false), as epochs, or nil when it has no schedule. Yearly ones drift a day or two (365-day years).
function DB.EventWindow(ev, now)
  local bestS, bestE, on
  for _, t in ipairs(ev.times) do
    local s
    if now < t.start then s = t.start
    else
      s = t.start + floor((now - t.start) / t.every) * t.every
      if now >= s + t.length then s = s + t.every end
    end
    local isOn = now >= s and now < s + t.length
    if not bestS or (isOn and not on) or (isOn == (on or false) and s < bestS) then bestS, bestE, on = s, s + t.length, isOn end
  end
  return bestS, bestE, on or false
end

-- What belongs to an event (any of its ids): { npcs, objects, quests, items } of ids (an index built
-- on first use: NPC field 11, object field 5, quest field 24, item field 24)
local eventMembers
function DB.EventMembers(ev)
  if not eventMembers then
    eventMembers = {}
    local function add(e, kind, id)
      local m = eventMembers[e]
      if not m then m = { npcs = {}, objects = {}, quests = {}, items = {} } eventMembers[e] = m end
      m[kind][#m[kind] + 1] = id
    end
    for id, row in pairs(data.npcs) do if row[11] then add(row[11], "npcs", id) end end
    for id, row in pairs(data.objects) do if row[5] then add(row[5], "objects", id) end end
    for id, row in pairs(data.quests) do if row[24] then add(row[24], "quests", id) end end
    for id, e in pairs(X[24]) do add(e, "items", id) end
  end
  local out = { npcs = {}, objects = {}, quests = {}, items = {} }
  for _, id in ipairs(ev.ids) do
    local m = eventMembers[id]
    if m then for kind, list in pairs(m) do for _, x in ipairs(list) do out[kind][#out[kind] + 1] = x end end end
  end
  for _, list in pairs(out) do table.sort(list) end
  return out
end

-- When the data was built, on your own clock: Meta.lua stores UTC ("2026-12-18T00:53:28.678Z"), which
-- is the evening before in America. "YYYY-MM-DD", or with the time ("YYYY-MM-DD HH:MM"); the stored
-- day when the game's time functions aren't there.
function DB.BuiltDate(withTime)
  local g = data.meta and data.meta.generated
  if type(g) ~= "string" then return "?" end
  local y, mo, d, h, mi, s = g:match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not (y and time and date) then return g:sub(1, 10) end
  -- time() reads a table as local time: add the difference between local time and UTC
  local asLocal = time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(s) })
  local u = date("!*t", asLocal)
  u.isdst = nil -- (let it work summer time out)
  return date(withTime and "%Y-%m-%d %H:%M" or "%Y-%m-%d", asLocal + (asLocal - time(u)))
end

---------------------------------------------------------------- fishing, containers, disenchanting
-- "id:chance[q][xmin[-max]];...;+N" -> { {id=, chance=, quest=, min=, max=}, ... }, more
local countedCache = {}
local function decodeCounted(str)
  if not str then return nil, 0 end
  local cached = countedCache[str]
  if cached then return cached[1], cached[2] end
  local list, more = {}, 0
  for token in gmatch(str, "[^;]+") do
    local id, chance, flags, lo, hi = token:match("^(%d+):([%d%.]+)(q?)x?(%d*)%-?(%d*)$")
    if id then
      lo = tonumber(lo) or 1
      list[#list + 1] = { id = tonumber(id), chance = tonumber(chance), quest = flags == "q", min = lo, max = tonumber(hi) or lo }
    else
      local n = token:match("^%+(%d+)$")
      if n then more = tonumber(n) end
    end
  end
  countedCache[str] = { list, more }
  return list, more
end

-- "2-8", "3" or "" for a stack size range
function DB.FormatCount(min, max)
  if not min or (min <= 1 and (max or 1) <= 1) then return "" end
  if not max or max == min then return tostring(min) end
  return min .. "-" .. max
end

-- Where an item is fished, bundled (Classic, per area) merged with your own catches (per zone map):
-- { { id = areaId | nil, uiMap =, name =, zoneName =, chance =, quest =, classicChance =, seen =, looted =,
--     fromRecord =, recordedOnly = }, ... }, more
-- Your rate replaces the Classic one for the zone itself (not its subzones) after MIN_SAMPLES catches.
function DB.GetFished(itemId)
  local row = data.items[itemId]
  local static, more = decodeSources(X[19][itemId])
  local out, zoneRow = {}, {}
  for i, s in ipairs(static or {}) do
    local a = data.areas[s.id]
    local e = { id = s.id, uiMap = a and a[3], name = a and a[1] or ("area " .. s.id), zoneName = a and a[2],
                chance = s.chance, quest = s.quest, classicChance = s.chance }
    if not e.zoneName and e.uiMap then e.zoneName = DB.GetMapName(e.uiMap) end
    out[i] = e
    if a and not a[2] and a[3] and not zoneRow[a[3]] then zoneRow[a[3]] = e end -- the zone's own row
  end
  local r = rec()
  for _, rs in ipairs(r and r.GetSources(itemId, "fish") or {}) do
    local e = zoneRow[rs.id]
    if not e then
      e = { uiMap = rs.id, name = DB.GetMapName(rs.id), recordedOnly = true }
      out[#out + 1] = e
      zoneRow[rs.id] = e
    end
    e.seen, e.looted = rs.seen, rs.looted
    if e.recordedOnly or rs.looted >= r.MIN_SAMPLES then
      e.chance, e.fromRecord = rs.looted > 0 and (rs.seen / rs.looted * 100) or 0, true
    end
  end
  -- other players' catches pool into the zone's row (never a subzone's), or a row of their own
  local peers = peerSourcesOf("fish", itemId)
  if peers then
    for uiMap in pairs(peers) do
      if not zoneRow[uiMap] then
        local e = { uiMap = uiMap, name = DB.GetMapName(uiMap), recordedOnly = true, peerOnly = true }
        out[#out + 1] = e
        zoneRow[uiMap] = e
      end
    end
    for uiMap, e in pairs(zoneRow) do applyCommunity(e, "fish", uiMap, itemId) end
    local kept = {}
    for _, e in ipairs(out) do if not e.peerOnly or e.fromCommunity then kept[#kept + 1] = e end end
    out = kept
  end
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return (a.id or 0) < (b.id or 0) end)
  return out, more or 0
end

-- Containers (clams, lockboxes, sacks) that can hold the item: { {id = containerItemId, chance, quest, min, max}, ... }, more
function DB.GetFoundIn(itemId)
  return decodeCounted(X[20][itemId])
end

-- What opening the item can give: { {id = itemId, chance, quest, min, max}, ... }, more
function DB.GetContents(itemId)
  return decodeCounted(X[21][itemId])
end

-- What disenchanting the item gives: { {id = itemId, chance, min, max}, ... }, description of its group
function DB.GetDisenchant(itemId)
  local de = X[22][itemId] and data.disenchant[X[22][itemId]]
  if not de then return nil end
  return (decodeCounted(de[2])), de[1]
end

-- Items whose disenchanting uses a group, by item level then name (built once on first use)
local deMembers
function DB.ItemsInDisenchantGroup(disenchantId)
  if not deMembers then
    deMembers = {}
    for id, de in pairs(X[22]) do
      local row = data.items[id]
      if de then
        local list = deMembers[de]
        if not list then list = {}; deMembers[de] = list end
        list[#list + 1] = id
      end
    end
    for _, list in pairs(deMembers) do
      table.sort(list, function(a, b)
        local ra, rb = data.items[a], data.items[b]
        if (ra[5] or 0) ~= (rb[5] or 0) then return (ra[5] or 0) < (rb[5] or 0) end
        if ra[1] ~= rb[1] then return ra[1] < rb[1] end
        return a < b
      end)
    end
  end
  return deMembers[disenchantId] or {}
end

-- Which items disenchant into this material, as groups:
-- { {id = disenchantId, description = "Uncommon armor, item level 16-20", chance, min, max}, ... }
function DB.GetDisenchantedFrom(itemId)
  local list = decodeCounted(X[23][itemId])
  if not list then return nil end
  local out = {}
  for i, x in ipairs(list) do
    local de = data.disenchant[x.id]
    out[i] = { id = x.id, description = de and de[1] or ("disenchant group " .. x.id), chance = x.chance, min = x.min, max = x.max }
  end
  return out
end

---------------------------------------------------------------- loot pools (world drops)
-- A pool is a shared loot table many mobs roll on (Data/Pools.lua), stored once instead of on
-- every mob. Item field 7 (drops) leaves pools out; field 25 names the pools an item is in.
-- A mob's chance for a pool item: gate * (1 - (1 - chance)^rolls), all in percent.
local function poolMobChance(gate, rolls, chance)
  return gate * (1 - (1 - chance / 100) ^ (rolls or 1))
end
DB.PoolMobChance = poolMobChance

-- { id, label, minLevel, maxLevel, items = { {id, chance, quest, min, max}, ... } most likely first,
--   chances = { [itemId] = chance per roll }, mobs = { {id = npcId, gate, rolls, quest}, ... } }, or nil
local poolCache = {}
function DB.GetPool(id)
  local cached = poolCache[id]
  if cached then return cached end
  local row = id and data.pools[id]
  if not row then return nil end
  local pool = { id = id, label = row[1], minLevel = row[2], maxLevel = row[3], items = {}, chances = {}, mobs = {} }
  for token in gmatch(row[4] or "", "[^;]+") do
    local item, chance, q, lo, hi = token:match("^(%d+):([%d%.]+)(q?)x?(%d*)%-?(%d*)$")
    if item then
      item, chance, lo = tonumber(item), tonumber(chance), tonumber(lo) or 1
      pool.items[#pool.items + 1] = { id = item, chance = chance, quest = q == "q", min = lo, max = tonumber(hi) or lo }
      pool.chances[item] = chance
    end
  end
  for token in gmatch(row[5] or "", "[^;]+") do
    local npc, gate, rolls, q = token:match("^(%d+):([%d%.]+)x?(%d*)(q?)$")
    if npc then pool.mobs[#pool.mobs + 1] = { id = tonumber(npc), gate = tonumber(gate), rolls = tonumber(rolls) or 1, quest = q == "q" } end
  end
  poolCache[id] = pool
  return pool
end

-- The pools an item is in: { { pool = DB.GetPool(), chance = per roll, quest, low, high }, ... } by label;
-- low/high = the smallest and largest chance any of the pool's mobs has for the item.
function DB.GetItemPools(itemId)
  local out = {}
  for token in gmatch(X[25][itemId] or "", "[^;]+") do
    local pid, chance, q = token:match("^(%d+):([%d%.]+)(q?)$")
    local pool = pid and DB.GetPool(tonumber(pid))
    if pool then
      chance = tonumber(chance)
      local low, high
      for _, m in ipairs(pool.mobs) do
        local c = poolMobChance(m.gate, m.rolls, chance)
        if not low or c < low then low = c end
        if not high or c > high then high = c end
      end
      out[#out + 1] = { pool = pool, chance = chance, quest = q == "q", low = low or 0, high = high or 0 }
    end
  end
  table.sort(out, function(a, b) return a.high > b.high end)
  return out
end

-- Every mob that can drop the item through its pools: { {id = npcId, chance, quest, pool = poolId}, ... }
-- by chance (a mob in two of the item's pools combines both). Cached: the list is shared, don't modify it.
local poolSourceCache = {}
local function poolSources(itemId)
  local cached = poolSourceCache[itemId]
  if cached then return cached end
  local out, byId = {}, {}
  for _, ip in ipairs(DB.GetItemPools(itemId)) do
    for _, m in ipairs(ip.pool.mobs) do
      local c = poolMobChance(m.gate, m.rolls, ip.chance)
      local e = byId[m.id]
      if e then
        e.chance = 100 - (100 - e.chance) * (100 - c) / 100
      else
        e = { id = m.id, chance = c, quest = m.quest or ip.quest, pool = ip.pool.id }
        out[#out + 1] = e
        byId[m.id] = e
      end
    end
  end
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  poolSourceCache[itemId] = out
  return out
end

-- The pools an NPC rolls on: { { pool = DB.GetPool(), gate, rolls, quest }, ... } by label
function DB.GetNpcPools(npcId)
  local out = {}
  local prefix, needle = npcId .. ":", ";" .. npcId .. ":"
  for pid, row in pairs(data.pools) do
    local str = row[5]
    local p = str and ((str:sub(1, #prefix) == prefix and 1) or str:find(needle, 1, true))
    if p then
      if p > 1 then p = p + 1 end
      local gate, rolls, q = str:match("^%d+:([%d%.]+)x?(%d*)(q?)", p)
      if gate then out[#out + 1] = { pool = DB.GetPool(pid), gate = tonumber(gate), rolls = tonumber(rolls) or 1, quest = q == "q" } end
    end
  end
  table.sort(out, function(a, b) return a.pool.label < b.pool.label end)
  return out
end

---------------------------------------------------------------- vendors
-- "npc[:max:restock][~cond];..." -> { {id, max, restock, cond}, ... }
local vendorCache = {}
local function decodeVendors(str)
  if not str then return nil end
  local cached = vendorCache[str]
  if cached then return cached end
  local list = {}
  for token in gmatch(str, "[^;]+") do
    local npc, rest = token:match("^(%d+)(.*)$")
    if npc then
      local max, restock = rest:match("^:(%d+):(%d+)")
      local cond = rest:match("~(%d+)")
      -- ":L": limited, how many not known (seen by players)
      list[#list + 1] = { id = tonumber(npc), max = tonumber(max) or (rest:find("^:L") and 1) or 0, restock = tonumber(restock) or 0,
                          cond = tonumber(cond), countUnknown = rest:find("^:L") ~= nil }
    end
  end
  vendorCache[str] = list
  return list
end

-- Reputation discounts: the client shows prices with your discount applied. Candidate factors
-- cover Classic (10% from Honored) and the later 5/10/15/20% ladder; the factor actually used
-- per standing is learned from your visits (Recorder.Discounts).
DB.STANDING = { [1] = "Hated", [2] = "Hostile", [3] = "Unfriendly", [4] = "Neutral", [5] = "Friendly", [6] = "Honored", [7] = "Revered", [8] = "Exalted" }
local DISCOUNT_FACTORS = { 0.95, 0.9, 0.85, 0.8 }

-- The discount factor that turns base into paid, allowing for rounding, or nil. On cheap items
-- several factors fit (10c -> 9c is 5% rounded down or 10%): the closest one wins.
function DB.MatchDiscount(base, paid)
  if not base or base <= 0 or not paid or paid >= base then return nil end
  local best, bestErr
  for _, k in ipairs(DISCOUNT_FACTORS) do
    local err = math.abs(paid - base * k)
    if err < 1 and (not bestErr or err < bestErr) then best, bestErr = k, err end
  end
  return best
end

-- What a recorded price means: { price = base price to show, paid =, discounted =, discountPct =,
--   estimated = (base worked out from a learned discount), changed = (differs from Classic),
--   maybeDiscounted = (no base to compare, bought at Friendly or better), fromSeen = (price comes from your visit) }
function DB.ResolvePrice(itemId, paid, reaction)
  local base = X[17][itemId]
  local out = { price = paid or base or 0, paid = paid }
  if not paid then out.price = base or 0 return out end
  if base and base > 0 then
    if math.abs(paid - base) <= 1 and paid >= base then out.price = base return out end
    -- the factor already learned for this standing settles ambiguous cheap items
    local r = reaction and rec()
    local learned = r and r.LearnedDiscount and r.LearnedDiscount(reaction)
    local k = (learned and paid < base and math.abs(paid - base * learned) < 1) and learned or DB.MatchDiscount(base, paid)
    if k and (reaction == nil or reaction >= 5) then
      out.price, out.discounted, out.discountPct = base, true, math.floor((1 - k) * 100 + 0.5)
    else
      out.price, out.changed, out.fromSeen = paid, true, true
    end
    return out
  end
  out.fromSeen = true
  if reaction and reaction >= 5 and paid > 0 then
    local r = rec()
    local k = r and r.LearnedDiscount and r.LearnedDiscount(reaction)
    if k and k < 1 then
      out.price, out.discounted, out.estimated, out.discountPct = math.floor(paid / k + 0.5), true, true, math.floor((1 - k) * 100 + 0.5)
    else
      out.maybeDiscounted = true
    end
  end
  return out
end

-- Vendors selling an item, bundled (Classic) merged with what you saw at merchants:
-- { { id = npcId, price = copper, stack =, limited = bool, maxCount =, restock = seconds, requirement = text,
--     cost = { {kind, id, n, name}, ... }, classicPrice =, fromRecord = (you visited), recordedOnly = bool, seenAt =,
--     paid =, paidStanding = "Honored", paidBy = "Name", discounted =, discountPct =, estimated =, priceChanged =,
--     maybeDiscounted =, fromSeen = }, ... }, hidden
-- price is always the base (undiscounted) price when it can be told apart from your discount.
-- A bundled vendor whose whole inventory you saw without the item is left out (counted in hidden),
-- unless it is limited stock that may simply have been sold out.
function DB.GetVendors(itemId)
  local row = data.items[itemId]
  local r = rec()
  local out, byId, hidden = {}, {}, 0
  local price, stack = X[17][itemId] or 0, X[18][itemId]
  local bundledCost = DB.ParseVendorCost(data.vendorCosts and data.vendorCosts[itemId])
  -- an item whose vendors differ (price, cost, the reputation it needs): each vendor's own
  local per = {}
  for npc, copper, cost, fid, rank in gmatch(data.vendorByNpc and data.vendorByNpc[itemId] or "", "(%d+)|(%d*)|([^|]*)|(%d*)%-?(%d*)") do
    per[tonumber(npc)] = { price = tonumber(copper) or 0, cost = cost ~= "" and DB.ParseVendorCost(cost) or false,
                           faction = tonumber(fid), rank = tonumber(rank) }
  end
  for _, b in ipairs(decodeVendors(X[16][itemId]) or {}) do
    local limited = b.max > 0
    if not limited and r and r.VendorState(b.id, itemId) == "missing" then
      hidden = hidden + 1
    else
      local e = { id = b.id, price = price, classicPrice = price, stack = stack, limited = limited,
                  maxCount = (limited and not b.countUnknown) and b.max or nil, restock = (limited and b.restock > 0) and b.restock or nil, cost = bundledCost,
                  requirement = b.cond and (data.vendorConds[b.cond] or "has a requirement") or nil }
      local own = per[b.id]
      if own then
        e.price, e.classicPrice, e.cost = own.price, own.price, own.cost or nil
        if own.faction and own.rank then
          local need = (DB.STANDING[own.rank + 1] or "?") .. " with " .. (data.factions[own.faction] or ("faction " .. own.faction))
          e.repFaction, e.repRank = own.faction, own.rank
          e.requirement = e.requirement and (e.requirement .. "; " .. need) or need
        end
      end
      out[#out + 1] = e
      byId[b.id] = e
    end
  end
  for _, rs in ipairs(r and r.GetVendorsOf(itemId) or {}) do
    local e = byId[rs.id]
    if not e then
      e = { id = rs.id, recordedOnly = true }
      out[#out + 1] = e
      byId[rs.id] = e
    end
    local p = DB.ResolvePrice(itemId, rs.price, rs.reaction)
    e.price, e.paid, e.discounted, e.discountPct, e.estimated = p.price, rs.price, p.discounted, p.discountPct, p.estimated
    e.priceChanged, e.maybeDiscounted, e.fromSeen = p.changed, p.maybeDiscounted, p.fromSeen
    e.paidStanding = rs.reaction and DB.STANDING[rs.reaction] or nil
    e.paidBy = type(rs.who) == "string" and rs.who:match("^[^%-]+") or nil
    e.stack, e.cost, e.seenAt, e.fromRecord = rs.stack or e.stack, rs.cost, rs.seenAt, true
    e.limited = e.limited or rs.limited
  end
  -- other players' visits: vendors you have not visited yourself (your own visit always wins)
  for npc, pv in pairs(useCommunity() and peerIndex().vend[itemId] or {}) do
    local e = byId[npc]
    if not e then
      e = { id = npc, recordedOnly = true }
      out[#out + 1] = e
      byId[npc] = e
    end
    if not e.fromRecord then
      local p = DB.ResolvePrice(itemId, pv.p, pv.r)
      e.price, e.paid, e.discounted, e.discountPct, e.estimated = p.price, pv.p, p.discounted, p.discountPct, p.estimated
      e.priceChanged, e.maybeDiscounted, e.fromSeen, e.fromPeer = p.changed, p.maybeDiscounted, p.fromSeen, true
      e.paidStanding = pv.r and DB.STANDING[pv.r] or nil
      e.paidBy = type(pv.who) == "string" and pv.who:match("^[^%-]+") or nil
      e.stack, e.seenAt = pv.s or e.stack, pv.t
      e.limited = e.limited or pv.l
    end
  end
  return out, hidden
end

---------------------------------------------------------------- quests
local function idList(str)
  local out = {}
  if str then for id in gmatch(str, "%d+") do out[#out + 1] = tonumber(id) end end
  return out
end

DB.CLASS_NAMES = { [1] = "Warrior", [2] = "Paladin", [3] = "Hunter", [4] = "Rogue", [5] = "Priest", [7] = "Shaman",
                   [8] = "Mage", [9] = "Warlock", [11] = "Druid" }
DB.SIDE_NAMES = { [0] = "Both", [1] = "Alliance", [2] = "Horde" }

-- "n:1,2;o:3;i:4" -> { npcs = {1,2}, objects = {3}, items = {4} }
local function decodeGivers(str)
  local out = { npcs = {}, objects = {}, items = {} }
  if not str then return out end
  for kind, list in gmatch(str, "(%a):([%d,]+)") do
    local key = kind == "n" and "npcs" or kind == "o" and "objects" or "items"
    for id in gmatch(list, "%d+") do table.insert(out[key], tonumber(id)) end
  end
  return out
end

local OBJECTIVE_KIND = { n = "npc", o = "object", i = "item", r = "rep", k = "npc" }

-- Markers after a quest's name, so repeatable and dungeon/raid/group quests stand out in lists:
-- " Dungeon", " Raid", " Group", " Repeatable" in their colours ("" for a plain quest). An
-- asterisk ("Dungeon*") means the kind was deduced from the quest's zone, not given by the data.
DB.QUEST_KIND = { dungeon = { "Dungeon", "ff8040" }, raid = { "Raid", "ff4d4d" }, group = { "Group", "e6b84d" } }
function DB.QuestTags(q)
  if not q then return "" end
  local k = q.kind and DB.QUEST_KIND[q.kind]
  return (k and (" |cff" .. k[2] .. k[1] .. (q.kindFromZone and "*" or "") .. "|r") or "") .. (q.repeatable and " |cff4dc3ffRepeatable|r" or "")
end

-- Quest kinds for the Quests sidebar: flag bits of field 19 (1 repeatable, 2 dungeon, 4 raid,
-- 8 group), or "class": only some classes may take it (field 5, a bit per class id) and yours is one.
DB.QUEST_KIND_BITS = { repeatable = 1, dungeon = 2, raid = 4, group = 8 }
local function questRowOfKind(row, kind, classId)
  if kind == "class" then
    local mask = row[5] or 0
    return mask > 0 and classId ~= nil and floor(mask / 2 ^ (classId - 1)) % 2 == 1
  end
  local bit = DB.QUEST_KIND_BITS[kind]
  return bit == nil or floor((row[19] or 0) / bit) % 2 == 1
end
function DB.QuestIsKind(id, kind, classId)
  local row = data.quests[id]
  return row ~= nil and questRowOfKind(row, kind, classId)
end
-- Every quest of a kind your faction can take (side 0 or yours: 1 Alliance, 2 Horde), lowest level
-- first, then by name: { { id, name, score = 0 }, ... }
function DB.QuestsOfKind(kind, classId, side) return DB.FilterQuests({ kind = kind, classId = classId }, side) end

-- The highest quest level that is grey (no longer worth doing) at your level
function DB.GreyLevel(level)
  if level <= 5 then return 0 end
  if level <= 39 then return level - 5 - floor(level / 10) end
  if level <= 59 then return level - 1 - floor(level / 5) end
  return level - 9
end
-- The Quests sidebar's filters: spec = { kind, classId (for kind "class"), ids = { [questId] = true }
-- (a zone's quests), level = yours: a quest you can take (its required level) that isn't grey nor
-- more than DB.QUEST_LEVEL_ABOVE above you, new = only new in Forever, rep = a faction it raises,
-- reward = { slot = DB.ITEM_SLOTS key or nil (any gear), classId, level }: it gives gear you can use,
-- available = { level, classId, side, status(questId) -> "done"|"ready"|"active"|nil,
--   skill(skillLine) -> your skill, or nil when the client doesn't say; race = your race id,
--   rep(factionId) -> your reputation points (0 = Neutral), nil when not met, false when the client
--   doesn't say; knows(spellId) -> true, false or nil }: you can pick it up now }
DB.QUEST_LEVEL_ABOVE = 5
local function rewardFits(itemId, want)
  local row = data.items[itemId]
  local inv = X[27][itemId] or 0
  if not row or (row[3] ~= 2 and row[3] ~= 4) or inv == 0 then return false end
  if want.slot and not itemRowMatches(itemId, row, { slot = want.slot }) then return false end
  return DB.ItemUsableBy(row[3], row[4], X[28][itemId], want.classId, want.level)
end
local function questRewardFits(id, row, want)
  local r = rec()
  local rq = r and r.GetQuest and r.GetQuest(id)
  for item in gmatch(rq and rq.r or row[15] or "", "%a:(%d+):") do if rewardFits(tonumber(item), want) then return true end end
  return false
end
-- A quest's limits beyond faction, level and class (Data/QuestLimits.lua), for a character
local function limitsAllow(id, me)
  for kind, v in gmatch(data.questLimits[id] or "", "(%a):([^;]+)") do
    if kind == "r" then
      if me.race and not ("," .. v .. ","):find("," .. me.race .. ",", 1, true) then return false end
    elseif kind == "x" then
      for other in gmatch(v, "%d+") do if me.status(tonumber(other)) then return false end end
    elseif kind == "l" then
      if me.level and me.level > tonumber(v) then return false end
    elseif kind == "s" then
      local spell = tonumber(v)
      local known = me.knows and me.knows(math.abs(spell))
      if known ~= nil and known ~= (spell > 0) then return false end
    else -- m: reputation needed, M: no longer offered at
      local fid, points = v:match("^(%d+):(%-?%d+)$")
      local mine = false
      if me.rep then mine = me.rep(tonumber(fid)) end
      points = tonumber(points)
      if mine ~= false then
        if kind == "m" and (mine or 0) < points then return false end
        if kind == "M" and mine and mine >= points then return false end
      end
    end
  end
  return true
end
local function questAvailable(id, row, me)
  if row[24] then return false end -- only during a world event
  if not limitsAllow(id, me) then return false end
  if (row[3] or 0) > (me.level or 60) then return false end
  if me.side and (row[4] or 0) ~= 0 and row[4] ~= me.side then return false end
  if (row[5] or 0) > 0 and me.classId and floor(row[5] / 2 ^ (me.classId - 1)) % 2 ~= 1 then return false end
  if me.status(id) then return false end
  if row[21] then
    local line, need = row[21]:match("(%d+):(%d+)")
    local have = line and me.skill and me.skill(tonumber(line))
    if have and have < tonumber(need) then return false end
  end
  -- what it leads to is already done or under way: its giver no longer offers it
  if (row[14] or 0) > 0 and me.status(row[14]) == "done" then return false end
  if (row[22] or 0) > 0 and me.status(row[22]) then return false end
  return DB.QuestUnlocked(id, function(p) return me.status(p) == "done" end)
end
local function questRowMatches(id, row, spec)
  if spec.ids and not spec.ids[id] then return false end
  if spec.new and row[18] ~= 2 then return false end
  if spec.level then
    local lv = row[2] or 0
    if (row[3] or 0) > spec.level then return false end
    if (row[5] or 0) > 0 and spec.classId and floor(row[5] / 2 ^ (spec.classId - 1)) % 2 ~= 1 then return false end -- another class's
    if lv > 0 and (lv <= DB.GreyLevel(spec.level) or lv > spec.level + DB.QUEST_LEVEL_ABOVE) then return false end
  end
  if spec.kind and not questRowOfKind(row, spec.kind, spec.classId) then return false end
  if spec.rep then
    local value = tonumber((";" .. (row[17] or "")):match("[^%d]" .. spec.rep .. ":(%-?[%d%.]+)") or "")
    if not value or value <= 0 then return false end
  end
  if spec.reward and not questRewardFits(id, row, spec.reward) then return false end
  return not spec.available or questAvailable(id, row, spec.available)
end
-- Experience a quest gives: the full amount, what you would get at `level` (nil: full), and whether you
-- saw it yourself (the recorder's amount wins: Forever may differ from Classic). nil: not known.
-- Classic pays in full up to 5 levels above the quest, then 80, 60, 40, 20 and 10%.
DB.XP_SHARE = { [6] = 0.8, [7] = 0.6, [8] = 0.4, [9] = 0.2 }
function DB.QuestXP(id, level)
  local row = data.quests[id]
  local questLevel = row and row[2] or 0
  local function share(l)
    local above = l and questLevel > 0 and l - questLevel or 0
    return above <= 5 and 1 or DB.XP_SHARE[above] or 0.1
  end
  local r = rec()
  local rq = r and r.GetQuest and r.GetQuest(id)
  local full, seen = data.questXP[id], false
  if rq and rq.x then
    -- (seen from far above its level: only a part, so worth less than the data's full amount)
    if share(rq.xl) == 1 then full, seen = rq.x, true
    elseif not full then full, seen = math.ceil(rq.x / share(rq.xl)), true end
  end
  if not full then return nil end
  local k = share(level)
  return full, k == 1 and full or DB.RoundXP(full * k), seen
end
-- The client rounds what it pays: to 5 up to 100, 10 up to 500, 25 up to 1000, then 50
function DB.RoundXP(xp)
  local step = xp <= 100 and 5 or xp <= 500 and 10 or xp <= 1000 and 25 or 50
  return floor(xp / step + 0.5) * step
end

-- The factions quests give reputation with: { { factionId, name }, ... } by name
function DB.QuestFactions()
  local seen, out = {}, {}
  for _, row in pairs(data.quests) do
    for fid, v in gmatch(row[17] or "", "(%d+):(%-?[%d%.]+)") do
      if not seen[fid] and tonumber(v) > 0 then
        seen[fid] = true
        out[#out + 1] = { tonumber(fid), data.factions[tonumber(fid)] or ("Faction " .. fid) }
      end
    end
  end
  table.sort(out, function(a, b) return a[2] < b[2] end)
  return out
end
function DB.QuestMatches(id, spec)
  local row = data.quests[id]
  return row ~= nil and questRowMatches(id, row, spec)
end
-- Every quest that passes and your faction can take, as QuestsOfKind lists them
function DB.FilterQuests(spec, side)
  local out = {}
  for id, row in pairs(data.quests) do
    if questRowMatches(id, row, spec) and (not side or (row[4] or 0) == 0 or row[4] == side) then
      out[#out + 1] = { id = id, name = row[1], score = 0, level = row[2] or 0 }
    end
  end
  table.sort(out, function(a, b)
    if a.level ~= b.level then return a.level < b.level end
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
  end)
  return out
end

-- Add what the recorder saw to a decoded quest: its rewards (complete, with counts: they replace the
-- data's), and givers and enders the data lacks. q.recordedRewards / q.recordedGivers say so.
local function addRecordedQuest(q, rq)
  if rq.r then
    q.rewards, q.recordedRewards = {}, true
    for kind, iid, count in gmatch(rq.r, "(%a):(%d+):(%d+)") do
      q.rewards[#q.rewards + 1] = { kind = kind == "c" and "choice" or "item", id = tonumber(iid), count = tonumber(count) }
    end
  end
  if rq.m and q.money <= 0 then q.money = rq.m end
  for key, into in pairs({ s = q.starts, e = q.ends }) do
    for _, s in ipairs(rq[key] or {}) do
      local kind, id = s:match("^(%a):(%d+)$")
      local list, known = kind == "o" and into.objects or into.npcs, false
      id = tonumber(id)
      for _, x in ipairs(list) do if x == id then known = true end end
      if not known then list[#list + 1] = id q.recordedGivers = true end
    end
  end
end

DB.RACE_NAMES = { [1] = "Human", [2] = "Orc", [3] = "Dwarf", [4] = "Night Elf", [5] = "Undead", [6] = "Tauren", [7] = "Gnome",
                  [8] = "Troll", [95] = "Skyborne", [96] = "Skyborne" }
function DB.GetQuest(id)
  local row = data.quests[id]
  local r = rec()
  local rq = r and r.GetQuest and r.GetQuest(id)
  local recordedOnly = not row
  if recordedOnly then -- a quest only the recorder knows
    if not rq or not rq.n then return nil end
    row = { rq.n, rq.l or 0, [6] = rq.z and DB.GetMapName(rq.z) or nil, [7] = rq.z, [18] = 2 }
  end
  local q = { id = id, name = row[1], level = row[2] or 0, reqLevel = row[3] or 0, side = row[4] or 0,
              classes = row[5] or 0, zoneName = row[6], zoneUiMap = row[7], text = row[11],
              starts = decodeGivers(row[8]), ends = decodeGivers(row[9]),
              pre = idList(row[12]), preAll = idList(row[13]), next = row[14],
              money = row[16] or 0, origin = row[18] or 0, repeatable = (row[19] or 0) % 2 == 1,
              -- quest kind from the flags (2 dungeon, 4 raid, 8 group/elite): "dungeon" | "raid" | "group" | nil
              kind = (floor((row[19] or 0) / 2) % 2 == 1 and "dungeon") or (floor((row[19] or 0) / 4) % 2 == 1 and "raid")
                or (floor((row[19] or 0) / 8) % 2 == 1 and "group") or nil,
              -- flag 16: the kind was deduced from the quest's zone (no quest type in the source data)
              kindFromZone = floor((row[19] or 0) / 16) % 2 == 1,
              sourceItem = row[20], breadcrumbFor = row[22], spell = row[23], event = row[24], eventName = DB.GetEventName(row[24]) }
  q.sideName = DB.SIDE_NAMES[q.side]
  q.isNewInForever = q.origin == 2
  q.recordedOnly = recordedOnly or nil
  -- objectives: { kind = "npc"|"object"|"item"|"rep", id =, count =, killCredit = bool }
  q.objectives = {}
  if row[10] then
    for kind, oid, count in gmatch(row[10], "(%a):(%d+):(%-?[%d%.]+)") do
      q.objectives[#q.objectives + 1] = { kind = OBJECTIVE_KIND[kind], id = tonumber(oid), count = tonumber(count), killCredit = kind == "k" }
    end
  end
  -- rewards: { kind = "item"|"choice"|"reward", id =, count = }; "reward" (QuestieDB, Forever-new
  -- quests): rewarded or offered as a choice, count unknown (0)
  q.rewards = {}
  if row[15] then
    for kind, iid, count in gmatch(row[15], "(%a):(%d+):(%d+)") do
      q.rewards[#q.rewards + 1] = { kind = kind == "c" and "choice" or kind == "r" and "reward" or "item", id = tonumber(iid), count = tonumber(count) }
    end
  end
  q.rep = {}
  if row[17] then
    for fid, value in gmatch(row[17], "(%d+):(%-?[%d%.]+)") do
      fid = tonumber(fid)
      q.rep[#q.rep + 1] = { faction = fid, name = data.factions[fid] or ("Faction " .. fid), value = tonumber(value) }
    end
  end
  if row[21] then
    local sk, val = row[21]:match("(%d+):(%d+)")
    if sk then q.skill = { id = tonumber(sk), value = tonumber(val), name = DB.GetProfessionName(tonumber(sk)) } end
  end
  q.classNames = {}
  if q.classes > 0 then
    for cid, cname in pairs(DB.CLASS_NAMES) do
      if math.floor(q.classes / 2 ^ (cid - 1)) % 2 == 1 then q.classNames[#q.classNames + 1] = cname end
    end
    table.sort(q.classNames)
  end
  if rq then addRecordedQuest(q, rq) end
  local xp, _, seen = DB.QuestXP(id)
  q.xp, q.recordedXP = xp, seen or nil
  -- races, when it isn't for a whole faction
  q.raceNames = {}
  local races = (data.questLimits[id] or ""):match("r:([%d,]+)")
  local named = {}
  for race in gmatch(races or "", "%d+") do
    local name = DB.RACE_NAMES[tonumber(race)]
    if name and not named[name] then named[name] = true q.raceNames[#q.raceNames + 1] = name end
  end
  return q
end

-- Reverse links, built once: which quests come after a quest.
local chainIndex
local function buildChainIndex()
  chainIndex = { after = {}, before = {} }
  local function link(fromId, toId, rel)
    if not data.quests[fromId] or not data.quests[toId] then return end
    chainIndex.after[fromId] = chainIndex.after[fromId] or {}
    table.insert(chainIndex.after[fromId], { id = toId, rel = rel })
  end
  for id, row in pairs(data.quests) do
    for _, p in ipairs(idList(row[12])) do link(p, id, "unlocks") end
    for _, p in ipairs(idList(row[13])) do link(p, id, "unlocks") end
    if row[14] and row[14] > 0 then
      chainIndex.before[row[14]] = chainIndex.before[row[14]] or {}
      table.insert(chainIndex.before[row[14]], { id = id, rel = "previous" })
    end
    if row[22] and row[22] > 0 then
      chainIndex.before[row[22]] = chainIndex.before[row[22]] or {}
      table.insert(chainIndex.before[row[22]], { id = id, rel = "breadcrumb" })
    end
  end
end

-- Linear chains: A -> B is a chain link when A's "next in chain" is B (or A leads to exactly
-- one quest, B) and B's only predecessor is A (or the one whose "next in chain" is B).
-- Side quests a step unlocks do not break the chain; real branches and "one of" prerequisites end it.
local chainPos -- [questId] = { pos, total }
local function buildChainPositions()
  chainPos = {}
  local succ, pred = {}, {}
  local function link(a, b)
    if a == b or not data.quests[a] or not data.quests[b] then return end
    succ[a] = succ[a] or {}; succ[a][b] = true
    pred[b] = pred[b] or {}; pred[b][a] = true
  end
  for id, row in pairs(data.quests) do
    local pre, preAll = idList(row[12]), idList(row[13])
    if #pre + #preAll == 1 then link(pre[1] or preAll[1], id) end
    if row[14] and row[14] > 0 then link(id, row[14]) end
  end
  local function only(set)
    if not set then return nil end
    local one
    for k in pairs(set) do if one then return nil end one = k end
    return one
  end
  local function nextRaw(a)
    local n = data.quests[a][14]
    if n and n > 0 and data.quests[n] and n ~= a then return n end
    return only(succ[a])
  end
  local function prevRaw(b)
    local a = only(pred[b])
    if a then return a end
    for p in pairs(pred[b] or {}) do -- several lead here: the one that names b as next in chain
      if data.quests[p][14] == b then if a then return nil end a = p end
    end
    return a
  end
  local function nextOf(a) local b = nextRaw(a) if b and prevRaw(b) == a then return b end end
  local function prevOf(b) local a = prevRaw(b) if a and nextRaw(a) == b then return a end end
  for id in pairs(data.quests) do
    if not chainPos[id] and not prevOf(id) and nextOf(id) then
      -- id starts a chain: walk it once and number every quest
      local list, seen, cur = {}, {}, id
      while cur and not seen[cur] and #list < 100 do
        seen[cur] = true
        list[#list + 1] = cur
        cur = nextOf(cur)
      end
      for i, q in ipairs(list) do chainPos[q] = { i, #list, list } end
    end
  end
end

-- Position of a quest in its chain: pos, total (nil when it is not part of a linear chain).
function DB.GetQuestChainPosition(id)
  if not chainPos then buildChainPositions() end
  local p = chainPos[id]
  if p then return p[1], p[2] end
  return nil
end

-- The whole chain a quest belongs to:
-- { steps = { questId, ... } in order, pos = this quest's step,
--   before = { {id, rel}, ... } (quests that lead into step 1, e.g. breadcrumbs),
--   side = { [step] = { {id, rel}, ... } } (quests a step also unlocks that are not in the chain) } | nil
function DB.GetQuestChainSteps(id)
  if not chainPos then buildChainPositions() end
  local p = chainPos[id]
  if not p then return nil end
  local steps = {}
  local inChain = {}
  for i, q in ipairs(p[3]) do steps[i] = q inChain[q] = true end
  local out = { steps = steps, pos = p[1], before = {}, side = {} }
  for _, e in ipairs(DB.GetQuestChain(steps[1]).before) do
    if not inChain[e.id] then out.before[#out.before + 1] = { id = e.id, rel = e.rel } end
  end
  for i, q in ipairs(steps) do
    for _, e in ipairs(DB.GetQuestChain(q).after) do
      if not inChain[e.id] then
        out.side[i] = out.side[i] or {}
        table.insert(out.side[i], { id = e.id, rel = e.rel })
      end
    end
  end
  return out
end

local function ordinal(n)
  local suffix = "th"
  if n % 100 < 11 or n % 100 > 13 then suffix = ({ "st", "nd", "rd" })[n % 10] or "th" end
  return n .. suffix
end
DB.Ordinal = ordinal
-- "2nd of 5" for a quest in a chain, else nil.
function DB.ChainLabel(id)
  local pos, total = DB.GetQuestChainPosition(id)
  if not pos then return nil end
  return ordinal(pos) .. " of " .. total
end

-- { before = { {id, rel}, ... }, after = { {id, rel}, ... } }
-- rel: "requires" (one of), "requires all", "previous", "breadcrumb", "next", "unlocks", "leads to"
function DB.GetQuestChain(id)
  local row = data.quests[id]
  if not row then return { before = {}, after = {} } end
  if not chainIndex then buildChainIndex() end
  local before, after, seenB, seenA = {}, {}, {}, {}
  local function addB(qid, rel) if data.quests[qid] and not seenB[qid] then seenB[qid] = true before[#before + 1] = { id = qid, rel = rel } end end
  local function addA(qid, rel) if data.quests[qid] and not seenA[qid] then seenA[qid] = true after[#after + 1] = { id = qid, rel = rel } end end
  local pre = idList(row[12])
  for _, p in ipairs(pre) do addB(p, #pre > 1 and "requires one" or "requires") end
  for _, p in ipairs(idList(row[13])) do addB(p, "requires all") end
  for _, e in ipairs(chainIndex.before[id] or {}) do addB(e.id, e.rel) end
  if row[14] and row[14] > 0 then addA(row[14], "next") end
  if row[22] and row[22] > 0 then addA(row[22], "leads to") end
  for _, e in ipairs(chainIndex.after[id] or {}) do addA(e.id, e.rel) end
  return { before = before, after = after }
end

-- Every quest linked to a quest through any number of links in either direction (prerequisites,
-- next in chain, breadcrumbs, what it unlocks): the quest graph (UI/QuestGraph.lua).
-- include(questId): false leaves a quest out, and the walk does not pass through it (the selected
-- quest is always in). Returns { root = id, nodes = { questId, ... } (walk order), set = { [questId] = true },
-- edges = { { from =, to =, rel = "req" | "one" | "all" | "crumb" } }, truncated = bool }.
-- rel: "req" (its only prerequisite, or next in chain), "one" (one of several), "all" (requires all),
-- "crumb" (an optional breadcrumb). Edges point from the earlier quest to the later one.
DB.QUEST_GRAPH_MAX = 600

-- name, level, side (0 both, 1 Alliance, 2 Horde) and class mask of a quest, without decoding the
-- rest of its row (the quest graph's filters and node labels)
function DB.QuestBasics(id)
  local row = data.quests[id]
  if not row then return nil end
  return row[1], row[2] or 0, row[4] or 0, row[5] or 0
end

function DB.GetQuestGraph(id, include)
  if not data.quests[id] then return { root = id, nodes = {}, set = {}, edges = {}, truncated = false } end
  if not chainIndex then buildChainIndex() end
  local set, nodes, queue, head, truncated = { [id] = true }, { id }, { id }, 1, false
  local function visit(q)
    if set[q] or not data.quests[q] or (include and not include(q)) then return end
    if #nodes >= DB.QUEST_GRAPH_MAX then truncated = true return end
    set[q] = true
    nodes[#nodes + 1] = q
    queue[#queue + 1] = q
  end
  while head <= #queue do
    local q = queue[head]
    head = head + 1
    local row = data.quests[q]
    for _, p in ipairs(idList(row[12])) do visit(p) end
    for _, p in ipairs(idList(row[13])) do visit(p) end
    if row[14] and row[14] > 0 then visit(row[14]) end
    if row[22] and row[22] > 0 then visit(row[22]) end
    for _, e in ipairs(chainIndex.after[q] or {}) do visit(e.id) end
    for _, e in ipairs(chainIndex.before[q] or {}) do visit(e.id) end
  end
  local edges, seen = {}, {}
  local RANK = { all = 4, req = 3, one = 2, crumb = 1 }
  local function edge(a, b, rel)
    if a == b or not set[a] or not set[b] then return end
    local key = a .. ">" .. b
    local e = seen[key]
    if e then
      if RANK[rel] > RANK[e.rel] then e.rel = rel end
      return
    end
    e = { from = a, to = b, rel = rel }
    seen[key] = e
    edges[#edges + 1] = e
  end
  for _, q in ipairs(nodes) do
    local row = data.quests[q]
    local pre = idList(row[12])
    for _, p in ipairs(pre) do edge(p, q, #pre > 1 and "one" or "req") end
    for _, p in ipairs(idList(row[13])) do edge(p, q, "all") end
    if row[14] and row[14] > 0 then edge(q, row[14], "req") end
    if row[22] and row[22] > 0 then edge(q, row[22], "crumb") end
  end
  return { root = id, nodes = nodes, set = set, edges = edges, truncated = truncated }
end

-- Whether a quest's earlier steps are done, judged by isDone(questId) (the caller's completion
-- check): every "requires all" quest, at least one of its "requires" quests, and at least one quest
-- that names it as next in chain. Breadcrumbs are optional. True for a quest with none of these.
-- Prerequisites missing from the data don't count.
function DB.QuestUnlocked(id, isDone)
  local row = data.quests[id]
  if not row then return true end
  for _, p in ipairs(idList(row[13])) do
    if data.quests[p] and not isDone(p) then return false end
  end
  local function anyDone(list)
    local known = false
    for _, p in ipairs(list) do
      if data.quests[p] then
        if isDone(p) then return true end
        known = true
      end
    end
    return not known
  end
  if not anyDone(idList(row[12])) then return false end
  if not chainIndex then buildChainIndex() end
  local previous = {}
  for _, e in ipairs(chainIndex.before[id] or {}) do
    if e.rel == "previous" then previous[#previous + 1] = e.id end
  end
  return anyDone(previous)
end

-- Quests that reward, need or are started by an item:
-- { { id = questId, rel = "reward"|"choice"|"needed"|"starts" }, ... }
function DB.QuestsForItem(itemId)
  local row = data.items[itemId] or {}
  local out, seen = {}, {}
  for _, qid in ipairs(idList(row[15])) do if not seen[qid] then seen[qid] = true out[#out + 1] = { id = qid, rel = "starts" } end end
  for _, qid in ipairs(idList(row[14])) do if not seen[qid] then seen[qid] = true out[#out + 1] = { id = qid, rel = "needed" } end end
  for _, qid in ipairs(idList(row[13])) do
    if not seen[qid] then
      seen[qid] = true
      local rel = "reward"
      local q = data.quests[qid]
      if q and q[15] and q[15]:find("c:" .. itemId .. ":", 1, true) then rel = "choice" end
      out[#out + 1] = { id = qid, rel = rel }
    end
  end
  for _, qid in ipairs(recordedRewardOf(itemId) or {}) do
    if not seen[qid] then
      seen[qid] = true
      local rq = rec().GetQuest(qid)
      out[#out + 1] = { id = qid, rel = rq and rq.r:find("c:" .. itemId .. ":", 1, true) and "choice" or "reward" }
    end
  end
  return out
end
-- `list` with the quests the recorder saw this NPC or object ("n:5", "o:6") start or end
local function withRecorded(list, which, key)
  local r = rec()
  local more = r and r.QuestIndex and r.QuestIndex()[which][key]
  if not more then return list end
  local out, seen = {}, {}
  for _, l in ipairs({ list, more }) do
    for _, id in ipairs(l) do if not seen[id] then seen[id] = true out[#out + 1] = id end end
  end
  return out
end

-- Quests whose objectives name an NPC (to kill, or killing it counts for another: kill credit) or
-- an object (to use), built once: objectiveIndex.npc[npcId] / .object[objectId] = { questId, ... }
local objectiveIndex
local function buildObjectiveIndex()
  objectiveIndex = { npc = {}, object = {} }
  for qid, row in pairs(data.quests) do
    if row[10] then
      for kind, oid in gmatch(row[10], "(%a):(%d+):") do
        local into = (kind == "n" or kind == "k") and objectiveIndex.npc or kind == "o" and objectiveIndex.object or nil
        if into then
          oid = tonumber(oid)
          into[oid] = into[oid] or {}
          local list = into[oid]
          if list[#list] ~= qid then list[#list + 1] = qid end
        end
      end
    end
  end
  for _, byId in pairs(objectiveIndex) do
    for _, list in pairs(byId) do table.sort(list) end
  end
end

-- { starts = {questId...}, ends = {questId...}, objective = {questId...} } for an NPC or object
-- (objective: quests that have you kill the NPC, or use the object)
function DB.QuestsForNpc(npcId)
  local row = data.npcs[npcId]
  if not objectiveIndex then buildObjectiveIndex() end
  local key = "n:" .. npcId
  return { starts = withRecorded(idList(row and row[9]), "starts", key), ends = withRecorded(idList(row and row[10]), "ends", key),
           objective = objectiveIndex.npc[npcId] or {} }
end
function DB.QuestsForObject(objectId)
  local row = data.objects[objectId]
  if not objectiveIndex then buildObjectiveIndex() end
  local key = "o:" .. objectId
  return { starts = withRecorded(idList(row and row[3]), "starts", key), ends = withRecorded(idList(row and row[4]), "ends", key),
           objective = objectiveIndex.object[objectId] or {} }
end

-- Recipes that create this item: { {id = recipeSpellId}, ... }
function DB.GetCreatedBy(itemId)
  local row = data.items[itemId]
  local str = row and row[12]
  if not str then return nil end
  local list = {}
  for spell in gmatch(str, "%d+") do list[#list + 1] = { id = tonumber(spell) } end
  return list
end

-- Recipes this item is a reagent for: { {id = recipeSpellId, count = reagentsNeeded}, ... }
function DB.GetUsedIn(itemId)
  local row = data.items[itemId]
  local str = row and row[11]
  if not str then return nil end
  local list = {}
  for spell, n in gmatch(str, "(%d+):(%d+)") do
    list[#list + 1] = { id = tonumber(spell), count = tonumber(n) }
  end
  return list
end

function DB.GetProfessionName(skillLine)
  return data.professions[skillLine] or ("Skill " .. tostring(skillLine))
end

function DB.GetRecipe(spellId)
  local row = data.recipes[spellId]
  if not row then return nil end
  local reagents = {}
  for item, n in gmatch(row[8] or "", "(%d+):(%d+)") do
    reagents[#reagents + 1] = { id = tonumber(item), count = tonumber(n) }
  end
  return { id = spellId, name = row[1], skillLine = row[2], profession = DB.GetProfessionName(row[2]),
           learnAt = row[3] ~= 0 and row[3] or nil, yellow = row[4], grey = row[5],
           createdItem = row[6] ~= 0 and row[6] or nil, createdCount = row[7] or 0,
           reagents = reagents, teachItem = (row[9] and row[9] ~= 0) and row[9] or nil,
           origin = row[10] or 0, isSoD = row[10] == 1, isNewInForever = row[10] == 2 }
end

---------------------------------------------------------------- loot counted per pool
-- World drops are too rare for per-mob rates (one lucky drop in 10 corpses reads as 10%), so a
-- world drop's mobs are counted together: corpses of all of them, how often the item came, and
-- how often the Classic chances say it should have ("expected"). The ratio, pulled towards 1 by
-- POOL_PRIOR expected sightings, scales every mob's chance once POOL_MIN_EXPECTED sightings were
-- expected. Your counts first; else yours plus other players' (sync shares loot per mob, so
-- nothing new is sent). Nothing is stored per pool: it is all summed from the per-mob records,
-- so loot recorded before pools existed counts too.
DB.POOL_MIN_EXPECTED, DB.POOL_PRIOR = 3, 5

local function newCounts() return { seen = 0, corpses = 0, expected = 0 } end

-- How many other players have loot from any of these mobs ({ [npcId] = true })
local function peerPlayersOf(mobs)
  local n = 0
  for _, p in pairs(useCommunity() and ns.Sync.Peers() or {}) do
    local d = p.drops or {}
    for m in pairs(mobs) do if d[m] then n = n + 1 break end end
  end
  return n
end

-- { own = counts, all = counts (yours + other players'), players, source = "own"|"community"|nil, ratio }
local function poolVerdict(own, all, players)
  local v = { own = own, all = all, players = players }
  local use
  if own.expected >= DB.POOL_MIN_EXPECTED then use, v.source = own, "own"
  elseif all.corpses > own.corpses and all.expected >= DB.POOL_MIN_EXPECTED and players >= (opt("syncMinPlayers") or 2) then
    use, v.source = all, "community"
  end
  if use then v.ratio = (use.seen + DB.POOL_PRIOR) / (use.expected + DB.POOL_PRIOR) end
  return v
end

-- The World drop list (GetSources kind "pool"): the pools' mobs with your and other players'
-- counts on each row, scaled by poolVerdict; list.summary holds the verdict. The cached list
-- itself when nobody has looted any of the mobs.
local function poolList(itemId)
  local static = poolSources(itemId)
  local r = rec()
  local idx = useCommunity() and peerIndex() or nil
  local peerSrc = idx and idx.src.drops
  local peerSeen = idx and idx.seen.drops[itemId]
  local any = false
  for _, s in ipairs(static) do
    if (r and r.GetLooted("drops", s.id) > 0) or (peerSrc and peerSrc[s.id]) then any = true break end
  end
  if not any then return static end
  local ownSeen = {}
  for _, rs in ipairs(r and r.GetSources(itemId, "drops") or {}) do ownSeen[rs.id] = rs.seen end
  local out, mobs, own, all = {}, {}, newCounts(), newCounts()
  for i, s in ipairs(static) do
    local e = { id = s.id, chance = s.chance, quest = s.quest, classicChance = s.chance, pool = s.pool }
    out[i] = e
    mobs[s.id] = true
    local n = r and r.GetLooted("drops", s.id) or 0
    local seen = ownSeen[s.id] or 0
    if n > 0 then
      e.seen, e.looted = seen, n
      own.seen, own.corpses, own.expected = own.seen + seen, own.corpses + n, own.expected + n * s.chance / 100
    end
    local ps = peerSrc and peerSrc[s.id]
    if ps then
      seen, n = seen + (peerSeen and peerSeen[s.id] or 0), n + ps.n
      e.cSeen, e.cLooted, e.cPlayers = seen, n, ps.players + ((e.looted or 0) > 0 and 1 or 0)
    end
    all.seen, all.corpses, all.expected = all.seen + seen, all.corpses + n, all.expected + n * s.chance / 100
  end
  local v = poolVerdict(own, all, (own.corpses > 0 and 1 or 0) + (idx and peerPlayersOf(mobs) or 0))
  if v.ratio then
    for _, e in ipairs(out) do
      e.chance, e.poolScaled = e.classicChance * v.ratio, v.source
      if v.source == "own" then e.fromRecord = true else e.fromCommunity = true end
    end
  end
  out.summary = v
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  return out
end

-- One pool's counts over all its items: corpses of its mobs, how many of its items came, and how
-- many the Classic chances expect. { pool, own, all, players, source, ratio } (as poolVerdict).
local poolPerKill = {} -- [poolId][rolls] = items expected per roll of the pool
function DB.GetPoolStats(poolId)
  local pool = DB.GetPool(poolId)
  if not pool then return nil end
  local per = poolPerKill[poolId]
  if not per then per = {} poolPerKill[poolId] = per end
  local r = rec()
  local idx = useCommunity() and peerIndex() or nil
  local own, all, mobs = newCounts(), newCounts(), {}
  for _, m in ipairs(pool.mobs) do
    mobs[m.id] = true
    local k = per[m.rolls]
    if not k then
      k = 0
      for _, it in ipairs(pool.items) do k = k + poolMobChance(100, m.rolls, it.chance) / 100 end
      per[m.rolls] = k
    end
    local perKill = m.gate / 100 * k
    local n, seen = r and r.GetLooted("drops", m.id) or 0, 0
    if n > 0 then
      for _, it in ipairs(r.GetSourceItems("drops", m.id) or {}) do if pool.chances[it.itemId] then seen = seen + it.seen end end
      own.seen, own.corpses, own.expected = own.seen + seen, own.corpses + n, own.expected + n * perKill
    end
    local ps = idx and idx.src.drops[m.id]
    if ps then
      n = n + ps.n
      for item in pairs(idx.items.drops[m.id] or {}) do
        if pool.chances[item] then seen = seen + (idx.seen.drops[item] and idx.seen.drops[item][m.id] or 0) end
      end
    end
    all.seen, all.corpses, all.expected = all.seen + seen, all.corpses + n, all.expected + n * perKill
  end
  local v = poolVerdict(own, all, (own.corpses > 0 and 1 or 0) + (idx and peerPlayersOf(mobs) or 0))
  v.pool = pool
  return v
end

-- "3 in 2400 corpses, Classic data expects 7.4" for a counts table
function DB.DescribePoolCounts(c)
  local e = c.expected
  return string.format("%d in %d corpses, Classic data expects %s", c.seen, c.corpses,
    e >= 100 and string.format("%d", floor(e + 0.5)) or string.format("%.1f", e))
end

-- kind: "drops" | "objs" | "skin" | "pick" | "pool" (every mob dropping it through its loot pools)
-- Entries: { id, chance, quest, wowhead, classicChance, seen, looted, fromRecord, recordedOnly, pool }.
-- chance is your own rate once a source has MIN_SAMPLES looted corpses (or when there is no
-- bundled rate), otherwise the bundled Classic rate. "pool" counts the pools' mobs together
-- (poolList); your loot from a pool's mob counts there, not as a recorded-only row in "drops".
function DB.GetSources(id, kind)
  kind = kind or "drops"
  if kind == "pool" then return poolList(id), 0 end
  local row = data.items[id]
  local static, more = nil, 0
  local recKind = kind
  if row then static, more = decodeSources(row[DB.KIND[kind]]) end
  local r = rec()
  local recorded = r and r.GetSources(id, recKind)
  local peers = peerSourcesOf(recKind, id)
  if not recorded and not peers then return static, more end
  -- a source new to this list: "drops" leaves the item's pool mobs to "pool"
  local inPool
  if kind == "drops" and X[25][id] then
    inPool = {}
    for _, e in ipairs(poolSources(id)) do inPool[e.id] = true end
  end
  local function addable(source) return not (inPool and inPool[source]) end
  -- merge into a fresh list (the decoded static list is cached and must not be modified)
  local out, byId = {}, {}
  for i, s in ipairs(static or {}) do
    local e = { id = s.id, chance = s.chance, quest = s.quest, wowhead = s.wowhead, classicChance = s.chance, pool = s.pool, unknown = s.unknown }
    out[i] = e
    byId[s.id] = e
  end
  local minSamples = r and r.MIN_SAMPLES or 10
  for _, rs in ipairs(recorded or {}) do
    local e = byId[rs.id]
    if not e and addable(rs.id) then
      e = { id = rs.id, recordedOnly = true }
      out[#out + 1] = e
      byId[rs.id] = e
    end
    if e then
      e.seen, e.looted = rs.seen, rs.looted
      -- no Classic chance to compare with: your rate counts from the first corpse
      if e.recordedOnly or e.unknown or rs.looted >= minSamples then
        e.chance = rs.looted > 0 and (rs.seen / rs.looted * 100) or 0
        e.fromRecord = true
      end
    end
  end
  -- other players: pooled rates where yours are too few, and sources only they have seen
  if peers then
    for source in pairs(peers) do
      if not byId[source] and addable(source) then
        local e = { id = source, recordedOnly = true, peerOnly = true, chance = 0 }
        out[#out + 1] = e
        byId[source] = e
      end
    end
    local kept = {}
    for _, e in ipairs(out) do
      applyCommunity(e, recKind, e.id, id)
      if not e.peerOnly or e.fromCommunity then kept[#kept + 1] = e end
    end
    out = kept
  end
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  return out, more
end

-- Spawn points the recorder saw (yours, else another player's), in the same shape as bundled spawns
-- (the recorder keeps { x, y } pairs; they are made flat here).
local function recordedSpawns(id, isObject)
  local r = rec()
  local byMap = r and r.GetPositions(id, isObject)
  if (not byMap or not next(byMap)) and useCommunity() then byMap = (isObject and peerIndex().opos or peerIndex().pos)[id] end
  if not byMap or not next(byMap) then return nil end
  local spawns = {}
  for uiMap, pts in pairs(byMap) do
    local flat = {}
    for i = 1, #pts do flat[2 * i - 1], flat[2 * i] = pts[i][1], pts[i][2] end
    spawns[uiMap] = flat
  end
  return spawns
end

function DB.GetNpc(id)
  local row = data.npcs[id]
  if not row then
    local r = rec()
    local named = (r and r.GetNpcName(id)) or DB.PeerNpcNames()[id]
    local spawns = recordedSpawns(id, false)
    if not named and not spawns then return nil end
    local minL, maxL = named and named[2] or 0, named and named[3] or 0
    return { id = id, name = named and named[1] or ("Unknown mob #" .. id), minLevel = minL, maxLevel = maxL, rank = 0, rankName = "",
             spawns = spawns, recordedSpawns = spawns ~= nil, instances = nil, flags = 0, recordedOnly = true,
             friendlyAlliance = false, friendlyHorde = false, hasNpcFunction = false }
  end
  local spawns, instances = decodeSpawns(row[5])
  local recordedOnlySpawns = false
  if (not spawns or not next(spawns)) and (not instances or #instances == 0) then
    -- bundled data has no location: fall back to where you looted it
    local rs = recordedSpawns(id, false)
    if rs then spawns, recordedOnlySpawns = rs, true end
  end
  local flags = row[8] or 0
  return { id = id, name = row[1], minLevel = row[2], maxLevel = row[3], rank = row[4], rankName = DB.RANK[row[4]] or "",
           spawns = spawns, recordedSpawns = recordedOnlySpawns, instances = instances, zoneUiMap = row[6], subName = row[7], flags = flags,
           friendlyAlliance = flags % 2 == 1, friendlyHorde = math.floor(flags / 2) % 2 == 1, hasNpcFunction = math.floor(flags / 4) % 2 == 1,
           event = row[11], eventName = DB.GetEventName(row[11]), isNewInForever = row[14] == 2 }
end

-- True when the player can reasonably farm this NPC (hostile to them, no vendor/trainer role).
local playerFaction
function DB.IsFarmable(npc)
  if not npc then return false end
  if npc.hasNpcFunction then return false end
  playerFaction = playerFaction or (UnitFactionGroup and UnitFactionGroup("player")) or "Alliance"
  if playerFaction == "Alliance" and npc.friendlyAlliance then return false end
  if playerFaction == "Horde" and npc.friendlyHorde then return false end
  return true
end

-- Copy of a drop-source list with farmable NPCs first, then by chance. Lists run to 1,700+ mobs
-- (cloth, gems) and item tooltips sort on every show, so "farmable" and "located" are remembered
-- per bundled NPC (they don't change within a session) instead of building each NPC again.
local npcSortKeys = {}

-- Everyday mobs before special ones. A mob is special when it is a rare (rare or rare elite) or,
-- out in the world, has only DB.SPECIAL_MAX_POINTS spawn points or fewer: a named mob, a quest
-- target, one wandering beast. Sorting by chance, a special mob's chance counts DB.SPECIAL_WEIGHT
-- times (a 100% named mob sorts like 10%), so the mobs you can farm come first unless the
-- difference is tenfold. Mobs inside instances only (whose spawn points the data doesn't list)
-- are never special by count. Option everydayFirst turns it off.
DB.SPECIAL_MAX_POINTS, DB.SPECIAL_WEIGHT = 2, 0.1
-- `spawns` (an NPC row's field 5) -> special, open-world spawn points (nil inside instances)
local function specialOf(rank, spawns)
  local points, inside = 0, false
  for token in gmatch(spawns or "", "[^;]+") do
    local pts = token:match("^%d+:(.*)$")
    if pts then
      if pts ~= "" then local _, bars = pts:gsub("|", "") points = points + bars + 1 end
    else
      inside = true
    end
  end
  local special = rank == 2 or rank == 4 or (not inside and points > 0 and points <= DB.SPECIAL_MAX_POINTS)
  return special, (not inside) and points or nil
end

local function sortKeys(id)
  local k = npcSortKeys[id]
  if k then return k[1], k[2], k[3] end
  local row = data.npcs[id]
  local special = false
  if row then special = specialOf(row[4], row[5]) end
  if row and row[5] then
    -- bundled spawns or instance: located; friendliness from the flags (no need to decode spawns)
    local flags = row[8] or 0
    local farmable = DB.IsFarmable({ friendlyAlliance = flags % 2 == 1, friendlyHorde = floor(flags / 2) % 2 == 1,
                                     hasNpcFunction = floor(flags / 4) % 2 == 1 })
    npcSortKeys[id] = { farmable, true, special }
    return farmable, true, special
  end
  local npc = DB.GetNpc(id)
  local located = npc ~= nil and ((npc.spawns ~= nil and next(npc.spawns) ~= nil) or (npc.instances ~= nil and #npc.instances > 0))
  local farmable = DB.IsFarmable(npc)
  if data.npcs[id] and not (npc and npc.recordedSpawns) then npcSortKeys[id] = { farmable, located, special } end
  return farmable, located, special
end

-- Is this NPC a special mob (see above)? Also its open-world spawn points (nil: inside an
-- instance, or not in the bundled data).
function DB.IsSpecialNpc(id)
  local row = data.npcs[id]
  if not row then return false, nil end
  return specialOf(row[4], row[5])
end

-- The chance a drop source sorts by: a special mob's counts DB.SPECIAL_WEIGHT times (unknown
-- chances stay as they are, last). `special` from DB.IsSpecialNpc or a sorted entry.
function DB.SortChance(chance, special)
  if not special or not chance or chance < 0 then return chance or 0 end
  if ns.Options and ns.Options.Get("everydayFirst") == false then return chance end
  return chance * DB.SPECIAL_WEIGHT
end

function DB.SortSources(list)
  local out = {}
  for i = 1, #list do
    local s = list[i]
    local farmable, located, special = sortKeys(s.id)
    out[i] = { id = s.id, chance = s.chance, quest = s.quest, wowhead = s.wowhead, unknown = s.unknown, farmable = farmable, located = located,
               classicChance = s.classicChance, seen = s.seen, looted = s.looted, fromRecord = s.fromRecord, recordedOnly = s.recordedOnly,
               fromCommunity = s.fromCommunity, cSeen = s.cSeen, cLooted = s.cLooted, cPlayers = s.cPlayers, peerOnly = s.peerOnly, pool = s.pool,
               special = special, sortChance = DB.SortChance(s.chance, special) }
  end
  -- farmable and located first, then by chance (special mobs' weighted), then the real chance
  table.sort(out, function(a, b)
    if a.farmable ~= b.farmable then return a.farmable end
    if a.located ~= b.located then return a.located end
    if a.sortChance ~= b.sortChance then return a.sortChance > b.sortChance end
    if a.chance ~= b.chance then return a.chance > b.chance end
    return a.id < b.id
  end)
  return out
end

-- "1g 5s 20c" with coin colours; "0c" for free items.
function DB.FormatMoney(copper)
  copper = math.floor(copper or 0)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = "|cffffd700" .. g .. "g|r" end
  if s > 0 then parts[#parts + 1] = "|cffc7c7cf" .. s .. "s|r" end
  if c > 0 or #parts == 0 then parts[#parts + 1] = "|cffeda55f" .. c .. "c|r" end
  return table.concat(parts, " ")
end

-- "you paid 90s at Honored (-10%)" for a discounted or seen price, or nil.
function DB.DescribePaid(v)
  if not v.paid or v.paid == v.price then return nil end
  return string.format("%s paid %s%s%s", v.paidBy or "You", DB.FormatMoney(v.paid),
    v.paidStanding and (" at " .. v.paidStanding) or "", v.discountPct and (" (-" .. v.discountPct .. "%)") or "")
end

-- What an item costs besides gold (Data/VendorCosts.lua): "i:itemId:n,c:currencyId:n"
-- -> { { kind = "item"|"currency", id =, n = }, ... }, or nil
function DB.ParseVendorCost(str)
  if not str then return nil end
  local out = {}
  for k, id, n in gmatch(str, "([ic]):(%d+):(%d+)") do
    out[#out + 1] = { kind = k == "i" and "item" or "currency", id = tonumber(id), n = tonumber(n) }
  end
  return #out > 0 and out or nil
end

-- A currency's name from the client ("Darkmoon Prize Ticket"), or nil
function DB.CurrencyName(id)
  if not (C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo) then return nil end
  local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, id)
  local name = ok and type(info) == "table" and info.name or nil
  if type(issecretvalue) == "function" and issecretvalue(name) then return nil end
  if type(name) ~= "string" or name == "" then return nil end
  return name
end

-- A vendor entry's full price: money plus any item/currency cost ("2 Mark of Honor").
function DB.FormatVendorPrice(v)
  local parts = {}
  if (v.price or 0) > 0 or not v.cost then parts[1] = DB.FormatMoney(v.price) end
  for _, c in ipairs(v.cost or {}) do
    local name = c.name
    if c.kind == "item" then local it = DB.GetItem(c.id) name = it and it.name or name
    elseif not name then name = DB.CurrencyName(c.id) end
    parts[#parts + 1] = (c.n or 1) .. " " .. (name or (c.kind .. " " .. tostring(c.id)))
  end
  return table.concat(parts, " + ")
end

-- True when an NPC is friendly only to the other faction (you can't use its services).
function DB.IsOtherFaction(npc)
  if not npc then return false end
  playerFaction = playerFaction or (UnitFactionGroup and UnitFactionGroup("player")) or "Alliance"
  if playerFaction == "Alliance" then return npc.friendlyHorde and not npc.friendlyAlliance end
  return npc.friendlyAlliance and not npc.friendlyHorde
end

-- Copy of DB.GetVendors' list: your faction first, then vendors in your current zone, located ones, cheapest.
function DB.SortVendors(list)
  local out = {}
  local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if type(issecretvalue) == "function" and issecretvalue(here) then here = nil end
  for i = 1, #list do
    local v = list[i]
    local npc = DB.GetNpc(v.id)
    local e = {}
    for k, x in pairs(v) do e[k] = x end
    e.npc = npc
    e.otherFaction = DB.IsOtherFaction(npc) and true or false
    e.located = npc ~= nil and ((npc.spawns ~= nil and next(npc.spawns) ~= nil) or (npc.instances ~= nil and #npc.instances > 0))
    e.inMyZone = here ~= nil and npc ~= nil and npc.spawns ~= nil and npc.spawns[here] ~= nil
    out[i] = e
  end
  table.sort(out, function(a, b)
    if a.otherFaction ~= b.otherFaction then return b.otherFaction end
    if a.inMyZone ~= b.inMyZone then return a.inMyZone end
    if a.located ~= b.located then return a.located end
    if (a.price or 0) ~= (b.price or 0) then return (a.price or 0) < (b.price or 0) end
    return a.id < b.id
  end)
  return out
end

function DB.GetObject(id)
  local row = data.objects[id]
  if not row then
    local spawns = recordedSpawns(id, true)
    return { id = id, name = "Object #" .. id, spawns = spawns, recordedSpawns = spawns ~= nil, recordedOnly = true }
  end
  local spawns, instances = decodeSpawns(row[2])
  local recordedOnlySpawns = false
  if (not spawns or not next(spawns)) and (not instances or #instances == 0) then
    local rs = recordedSpawns(id, true)
    if rs then spawns, recordedOnlySpawns = rs, true end
  end
  return { id = id, name = row[1], spawns = spawns, recordedSpawns = recordedOnlySpawns, instances = instances,
           event = row[5], eventName = DB.GetEventName(row[5]), isNewInForever = row[6] == 2 }
end

-- Mob details (Data/MobDetails.lua, Classic's): { type = 7, typeName = "Humanoid", immune = { "Stun", ... }
-- (mechanics, DB.MECHANICS order), schools = { "Fire", ... }, respawnMin =, respawnMax = (seconds),
-- spells = { { id =, name = }, ... } }, or nil for an NPC the data has none for (Forever's own).
DB.CREATURE_TYPES = { "Beast", "Dragonkin", "Demon", "Elemental", "Giant", "Undead", "Humanoid", "Critter", "Mechanical",
  "Not specified", "Totem" }
-- the mechanics worth knowing, by bit (1 << (mechanic - 1)); the first ones also go on mob tooltips
DB.MECHANICS = { { 12, "Stun" }, { 5, "Fear" }, { 7, "Root" }, { 11, "Slow" }, { 9, "Silence" }, { 26, "Interrupt" },
  { 17, "Polymorph" }, { 10, "Sleep" }, { 1, "Mind Control" }, { 15, "Bleed" }, { 30, "Sap" }, { 14, "Incapacitate" },
  { 24, "Horror" }, { 2, "Disorient" }, { 3, "Disarm" }, { 13, "Freeze" }, { 18, "Banish" }, { 20, "Shackle" },
  { 23, "Turn Undead" }, { 27, "Daze" }, { 4, "Distract" }, { 8, "Pacify" } }
DB.MECHANICS_ON_TOOLTIP = 10
DB.SCHOOLS = { { 1, "Physical" }, { 2, "Holy" }, { 4, "Fire" }, { 8, "Nature" }, { 16, "Frost" }, { 32, "Shadow" }, { 64, "Arcane" } }
local function hasBit(mask, bit) return mask % (bit * 2) >= bit end
function DB.GetMobDetails(npcId)
  local s = data.mobDetails[npcId]
  if not s then return nil end
  local f, i = {}, 0
  for part in gmatch(s .. ";", "([^;]*);") do i = i + 1 f[i] = part end
  local mech, school = tonumber(f[2]) or 0, tonumber(f[3]) or 0
  local d = { type = tonumber(f[1]), immune = {}, schools = {}, spells = {},
              respawnMin = tonumber(f[4]), respawnMax = tonumber(f[5]) or tonumber(f[4]) }
  d.typeName = d.type and DB.CREATURE_TYPES[d.type] or nil
  for _, m in ipairs(DB.MECHANICS) do if hasBit(mech, 2 ^ (m[1] - 1)) then d.immune[#d.immune + 1] = m[2] end end
  for _, sc in ipairs(DB.SCHOOLS) do if hasBit(school, sc[1]) then d.schools[#d.schools + 1] = sc[2] end end
  for id in gmatch(f[6] or "", "%d+") do
    id = tonumber(id)
    d.spells[#d.spells + 1] = { id = id, name = data.mobSpells[id] or ("spell " .. id) }
  end
  return d
end

-- A respawn time as words: "5 min", "2-8 h", "90 sec"
function DB.FormatRespawn(lo, hi)
  if not lo then return nil end
  hi = hi or lo
  local function unit(s)
    if s >= 3600 and s % 3600 == 0 or s >= 7200 then return s / 3600, "h" end
    if s >= 60 and s % 60 == 0 or s >= 120 then return s / 60, "min" end
    return s, "sec"
  end
  local a, ua = unit(lo)
  local b, ub = unit(hi)
  local function n(x) return x == floor(x) and string.format("%d", x) or string.format("%.1f", x) end
  if lo == hi then return n(a) .. " " .. ua end
  if ua == ub then return n(a) .. "-" .. n(b) .. " " .. ub end
  return n(a) .. " " .. ua .. " - " .. n(b) .. " " .. ub
end

-- Item sets (Data/ItemSets.lua): { id, name, items = { itemId, ... }, bonuses = { { count =, spell =,
-- text = }, ... } }; DB.ItemSetOf(itemId) -> the set an item belongs to (an index built on first use).
local setOfItem
function DB.ItemSetOf(itemId)
  if not setOfItem then
    setOfItem = {}
    for id, row in pairs(data.itemSets) do
      for piece in gmatch(row[2] or "", "%d+") do setOfItem[tonumber(piece)] = id end
    end
  end
  return setOfItem[itemId]
end

function DB.GetItemSet(id)
  local row = id and data.itemSets[id]
  if not row then return nil end
  local set = { id = id, name = row[1], items = {}, bonuses = {} }
  for piece in gmatch(row[2] or "", "%d+") do set.items[#set.items + 1] = tonumber(piece) end
  for _, b in ipairs(row[3] or {}) do
    local ask, n, spell, text = b:match("^(~?)(%d+):(%d+):(.*)$")
    if n then set.bonuses[#set.bonuses + 1] = { count = tonumber(n), spell = tonumber(spell), text = text, ask = ask == "~" } end
  end
  return set
end

-- A set bonus's text: the bundled one, or the game's own description when the bundled one has a
-- value it couldn't fill in ("?"), once the game has it.
function DB.ItemSetBonusText(b)
  if b.ask and C_Spell and C_Spell.GetSpellDescription then
    local ok, t = pcall(C_Spell.GetSpellDescription, b.spell)
    if ok and type(t) == "string" and t ~= "" then return t end
  end
  return b.text
end

function DB.GetInstance(areaId)
  local row = data.instances[areaId]
  if not row then return nil end
  return { areaId = areaId, name = row[1], parentUiMap = row[2], entrances = row[3] }
end

function DB.GetMapName(uiMapId)
  if not uiMapId or uiMapId == 0 then return nil end
  local name = data.uiMapNames[uiMapId]
  if name then return name end
  if C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(uiMapId)
    if info then return info.name end
  end
  return "Map " .. uiMapId
end

-- How many points a spawn list (entity.spawns[uiMap]) holds
function DB.PointCount(pts) return pts and floor(#pts / 2) or 0 end

-- Human-readable "where" for an NPC: the zone with the most spawn points, or the instance.
function DB.DescribeLocation(entity)
  if not entity then return "" end
  local bestMap, bestCount = nil, 0
  if entity.spawns then
    for uiMap, pts in pairs(entity.spawns) do
      if #pts > bestCount then bestMap, bestCount = uiMap, #pts end -- (twice the points: compares the same)
    end
  end
  if bestMap then
    local extra = 0
    for _ in pairs(entity.spawns) do extra = extra + 1 end
    local s = DB.GetMapName(bestMap)
    if extra > 1 then s = s .. " (+" .. (extra - 1) .. " zones)" end
    return s
  end
  if entity.instances and #entity.instances > 0 then
    local inst = DB.GetInstance(entity.instances[1])
    return inst and inst.name or ("instance " .. entity.instances[1])
  end
  if entity.zoneUiMap then return DB.GetMapName(entity.zoneUiMap) end
  return "unknown location"
end

---------------------------------------------------------------- NPCs: trainers and reverse lookups
-- A trainer kind code (NPC field 13: "c8", "t197", "m", "p", "x") -> kind, label, classId, skillLine
function DB.TrainerKindInfo(code)
  code = code or ""
  local k, arg = code:sub(1, 1), tonumber(code:sub(2))
  if k == "c" then return "class", (DB.CLASS_NAMES[arg] or "Class") .. " trainer", arg, nil end
  if k == "t" then return "profession", (arg and data.professions[arg] or "Profession") .. " trainer", nil, arg end
  if k == "m" then return "mount", "Riding trainer" end
  if k == "p" then return "pet", "Pet skill trainer" end
  return "other", "Trainer"
end
-- An NPC's trainer kind code, or nil
function DB.TrainerKindOf(npcId) local row = data.npcs[npcId] return row and row[13] end
-- Every trainer kind in the data: { { code, label }, ... }, classes first, then professions, by label
function DB.TrainerKinds()
  local seen, out = {}, {}
  for _, row in pairs(data.npcs) do
    local code = row[13]
    if code and code ~= "x" and not seen[code] then
      seen[code] = true
      local kind, label = DB.TrainerKindInfo(code)
      out[#out + 1] = { code, label, kind == "class" and 1 or kind == "profession" and 2 or 3 }
    end
  end
  table.sort(out, function(a, b) if a[3] ~= b[3] then return a[3] < b[3] end return a[2] < b[2] end)
  return out
end
-- An NPC's trainer list, or nil (noList = true: a trainer whose spells aren't known, spells empty):
-- { kind = "class"|"profession"|"mount"|"pet"|"other", label = "Mage trainer", classId =, skillLine =, noList =,
--   spells = { { id =, name =, rank =, cost = copper, level = required level, skill =, skillValue =,
--                skillName =, recipe = DB.GetRecipe(id) | nil }, ... } } (as the data orders them: by level, then skill)
function DB.GetTrainer(npcId)
  local row = data.npcs[npcId]
  local list = row and row[12] and data.trainerLists[row[12]]
  -- a trainer kind without a list: a trainer (mostly new in Forever) whose spells nobody knows
  if not list and not (row and row[13]) then return nil end
  local t = { listId = row[12], spells = {}, noList = not list or nil }
  t.kind, t.label, t.classId, t.skillLine = DB.TrainerKindInfo(row[13])
  for spell, cost, lvl, rest in gmatch(list or "", "(%d+):(%d+):(%d+)([^;]*)") do
    spell = tonumber(spell)
    local sk, skv = rest:match("^:(%d+):(%d+)")
    local sn = data.spellNames[spell]
    local s = { id = spell, name = sn and sn[1] or ("spell " .. spell), rank = sn and sn[2], cost = tonumber(cost), level = tonumber(lvl),
                skill = tonumber(sk), skillValue = tonumber(skv) }
    if s.skill then s.skillName = data.professions[s.skill] end
    if data.recipes[spell] then s.recipe = DB.GetRecipe(spell) end
    t.spells[#t.spells + 1] = s
  end
  return t
end

-- NPCs who teach a spell (a recipe or a class spell), by id
local npcsByTrainerList
function DB.TrainersOf(spellId)
  if not npcsByTrainerList then
    npcsByTrainerList = {}
    for id, row in pairs(data.npcs) do
      local l = row[12]
      if l then
        local t = npcsByTrainerList[l]
        if not t then t = {}; npcsByTrainerList[l] = t end
        t[#t + 1] = id
      end
    end
  end
  local out = {}
  local needle, prefix = ";" .. spellId .. ":", spellId .. ":"
  for listId, list in pairs(data.trainerLists) do
    if list:sub(1, #prefix) == prefix or list:find(needle, 1, true) then
      for _, id in ipairs(npcsByTrainerList[listId] or {}) do out[#out + 1] = id end
    end
  end
  table.sort(out)
  return out
end

-- Where `id` appears as a source in a "id:chance[flags];..." string: chance, flags (or nil)
local function sourceIn(str, id, prefix, needle)
  local p
  if str:sub(1, #prefix) == prefix then p = 1 else
    p = str:find(needle, 1, true)
    if p then p = p + 1 end
  end
  if not p then return nil end
  local chance, flags = str:match("^%d+:([%d%.]+)(%a*)", p)
  if not chance and str:match("^%d+:%?", p) then return DB.UNKNOWN_CHANCE, "u" end -- chance unknown
  return tonumber(chance), flags
end

-- What an NPC drops, is skinned for or pickpocketed for (kind "drops"|"skin"|"pick"), bundled merged
-- with your own loot: { { id = itemId, chance, quest, classicChance, seen, looted, fromRecord, recordedOnly }, ... }
-- by chance. Scans the item rows (fast enough for one NPC; nothing is precomputed).
function DB.GetNpcLoot(npcId, kind)
  local field = DB.KIND[kind]
  local prefix, needle = npcId .. ":", ";" .. npcId .. ":"
  local out, byId = {}, {}
  for itemId, row in pairs(data.items) do
    local str = row[field]
    if str then
      local chance, flags = sourceIn(str, npcId, prefix, needle)
      if chance then
        local e = { id = itemId, chance = chance, classicChance = chance, quest = flags:find("q") ~= nil, unknown = flags == "u" or nil }
        out[#out + 1] = e
        byId[itemId] = e
      end
    end
  end
  local r = rec()
  -- items this NPC drops through its loot pools: listed as pool rows (Window), but your own loot of
  -- one gets its row with the pool's chance as the bundled rate
  local poolChance
  local function fromPool(itemId)
    if kind ~= "drops" then return nil end
    if not poolChance then
      poolChance = {}
      for _, l in ipairs(DB.GetNpcPools(npcId)) do
        for item, ch in pairs(l.pool.chances) do
          local c = poolMobChance(l.gate, l.rolls, ch)
          poolChance[item] = poolChance[item] and (100 - (100 - poolChance[item]) * (100 - c) / 100) or c
        end
      end
    end
    local c = poolChance[itemId]
    return c and { id = itemId, chance = c, classicChance = c, pool = true } or nil
  end
  for _, it in ipairs(r and r.GetSourceItems(kind, npcId) or {}) do
    local e = byId[it.itemId]
    if not e then
      e = fromPool(it.itemId) or { id = it.itemId, recordedOnly = true }
      out[#out + 1] = e
    end
    e.seen, e.looted = it.seen, it.looted
    if e.recordedOnly or e.unknown or it.looted >= r.MIN_SAMPLES then
      e.chance, e.fromRecord = it.looted > 0 and (it.seen / it.looted * 100) or 0, true
    end
    byId[it.itemId] = e
  end
  -- other players' loot from this NPC: pooled rates, and items only they got
  local peerItems = useCommunity() and peerIndex().items[kind] and peerIndex().items[kind][npcId]
  if peerItems then
    for itemId in pairs(peerItems) do
      if not byId[itemId] then
        local e = fromPool(itemId) or { id = itemId, recordedOnly = true, peerOnly = true, chance = 0 }
        e.peerPool = e.pool -- a pool item only other players looted: kept only with a pooled rate
        out[#out + 1] = e
        byId[itemId] = e
      end
    end
    local kept = {}
    for _, e in ipairs(out) do
      applyCommunity(e, kind, npcId, e.id)
      if not (e.peerOnly or e.peerPool) or e.fromCommunity then kept[#kept + 1] = e end
    end
    out = kept
  end
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  return out
end

-- What an NPC sells, bundled and seen: { { id = itemId, vendor = the DB.GetVendors entry for this NPC }, ... }
-- (an item you saw it no longer stock is left out, as in Sold by)
function DB.GetNpcWares(npcId)
  local ids, seen = {}, {}
  local s = tostring(npcId)
  for itemId, str in pairs(X[16]) do
    if str:find(s, 1, true) then
      for _, v in ipairs(decodeVendors(str)) do
        if v.id == npcId and not seen[itemId] then seen[itemId] = true ids[#ids + 1] = itemId end
      end
    end
  end
  local r = rec()
  local recorded = r and r.GetVendor(npcId)
  for _, it in ipairs(recorded and recorded.items or {}) do
    if not seen[it.itemId] then seen[it.itemId] = true ids[#ids + 1] = it.itemId end
  end
  local out = {}
  for _, itemId in ipairs(ids) do
    for _, v in ipairs((DB.GetVendors(itemId))) do
      if v.id == npcId then out[#out + 1] = { id = itemId, vendor = v } break end
    end
  end
  return out
end

-- Is the NPC a vendor (bundled or seen)? Built once.
local vendorSet
function DB.IsVendor(npcId)
  if not vendorSet then
    vendorSet = {}
    for _, str in pairs(X[16]) do
      for _, v in ipairs(decodeVendors(str)) do vendorSet[v.id] = true end
    end
  end
  local r = rec()
  return vendorSet[npcId] or (r ~= nil and r.HasVendor(npcId)) or false
end

-- Services (NPC field 8): what an NPC does for you, by key; DB.HasService(npcId, key), and every NPC
-- with one (an index built on first use)
DB.SERVICES = { { key = "flight", bit = 8, label = "Flight master" }, { key = "inn", bit = 16, label = "Innkeeper" },
  { key = "repair", bit = 32, label = "Repairs" }, { key = "bank", bit = 64, label = "Banker" },
  { key = "auction", bit = 128, label = "Auctioneer" }, { key = "stable", bit = 256, label = "Stable master" },
  { key = "spirit", bit = 512, label = "Spirit healer" }, { key = "battle", bit = 1024, label = "Battlemaster" } }
local serviceBit, serviceNpcs = {}, nil
for _, s in ipairs(DB.SERVICES) do serviceBit[s.key] = s.bit end
local function flagSet(flags, bit) return (flags or 0) % (bit * 2) >= bit end
function DB.HasService(npcId, key)
  local row = data.npcs[npcId]
  return row ~= nil and serviceBit[key] ~= nil and flagSet(row[8], serviceBit[key])
end
-- The services of an NPC as labels, in DB.SERVICES order
function DB.NpcServices(npcId)
  local row, out = data.npcs[npcId], {}
  if row and (row[8] or 0) >= 8 then
    for _, s in ipairs(DB.SERVICES) do if flagSet(row[8], s.bit) then out[#out + 1] = s.label end end
  end
  return out
end
function DB.ServiceNpcs(key)
  if not serviceNpcs then
    serviceNpcs = {}
    for _, s in ipairs(DB.SERVICES) do serviceNpcs[s.key] = {} end
    for id, row in pairs(data.npcs) do
      if (row[8] or 0) >= 8 then
        for _, s in ipairs(DB.SERVICES) do if flagSet(row[8], s.bit) then local l = serviceNpcs[s.key] l[#l + 1] = id end end
      end
    end
  end
  return serviceNpcs[key] or {}
end

-- The nearest NPC with a service to a place (an entity's first open-world spawn), friendly to your
-- side (1 Alliance, 2 Horde, nil either): npcId, distance; nil without a position or a map
function DB.NearestService(entity, key, side)
  local from
  for uiMap, pts in pairs(entity and entity.spawns or {}) do
    if pts[1] then from = DB.WorldPoint(uiMap, pts[1], pts[2]) end
    if from then break end
  end
  if not from then return nil end
  local best, bestD
  for _, id in ipairs(DB.ServiceNpcs(key)) do
    local row = data.npcs[id]
    local ok = side == nil or flagSet(row[8], side == 1 and 1 or 2)
    if ok and id ~= entity.id then
      local d = DB.DistanceTo(DB.GetNpc(id), from)
      if d and (not bestD or d < bestD) then best, bestD = id, d end
    end
  end
  return best, bestD
end

function DB.IsTrainer(npcId) local row = data.npcs[npcId] return row ~= nil and (row[12] ~= nil or row[13] ~= nil) end
function DB.IsQuestGiver(npcId) local row = data.npcs[npcId] return row ~= nil and (row[9] ~= nil or row[10] ~= nil) end
function DB.IsEliteOrRare(npcId) local row = data.npcs[npcId] return row ~= nil and (row[4] or 0) > 0 end
-- Elite or boss (ranks 1, 3); rare or rare elite (ranks 2, 4)
function DB.IsElite(npcId) local row = data.npcs[npcId] local r = row and row[4] return r == 1 or r == 3 end
function DB.IsRare(npcId) local row = data.npcs[npcId] local r = row and row[4] return r == 2 or r == 4 end
function DB.IsBoss(npcId) local row = data.npcs[npcId] return row ~= nil and row[4] == 3 end
function DB.IsNewNpc(npcId) local row = data.npcs[npcId] return row ~= nil and row[14] == 2 end
function DB.ObjectStartsQuest(id) local row = data.objects[id] return row ~= nil and row[3] ~= nil end
-- Where it spawns: in the open world, inside a dungeon or raid (both can be true)
local function spawnPlace(str)
  if not str then return false, false end
  return str:find("%d:") ~= nil, str:find("^i%d") ~= nil or str:find(";i%d") ~= nil
end
function DB.NpcPlace(npcId) local row = data.npcs[npcId] return spawnPlace(row and row[5]) end
function DB.ObjectPlace(id) local row = data.objects[id] return spawnPlace(row and row[2]) end
-- A mob to fight at your level: no NPC role (vendor, trainer, ...), not friendly to your faction,
-- and its level range within DB.MOB_LEVEL_BELOW below to DB.MOB_LEVEL_ABOVE above yours
DB.MOB_LEVEL_BELOW, DB.MOB_LEVEL_ABOVE = 3, 2
function DB.IsMobForLevel(npcId, level)
  local row = data.npcs[npcId]
  if not row or not level then return false end
  local flags = row[8] or 0
  if floor(flags / 4) % 2 == 1 then return false end
  playerFaction = playerFaction or (UnitFactionGroup and UnitFactionGroup("player")) or "Alliance"
  if (playerFaction == "Alliance" and flags % 2 == 1) or (playerFaction == "Horde" and floor(flags / 2) % 2 == 1) then return false end
  local lo, hi = row[2] or 0, row[3] or 0
  return lo > 0 and lo <= level + DB.MOB_LEVEL_ABOVE and hi >= level - DB.MOB_LEVEL_BELOW
end

---------------------------------------------------------------- distances
-- Map positions (0-100) become world yards through each map's corners, asked once per map:
-- world = origin + u * (1,0 corner - origin) + v * (0,1 corner - origin). Maps the client
-- cannot place (or places on another continent per corner) have no transform.
local function secret(v) return type(issecretvalue) == "function" and issecretvalue(v) end
local mapXform = {}
local function corner(uiMap, u, v)
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMap, CreateVector2D(u, v))
  if not ok or not cont or not pos or secret(cont) or secret(pos) then return nil end
  local x, y = pos.x, pos.y
  if type(x) ~= "number" or type(y) ~= "number" or secret(x) or secret(y) then return nil end
  return cont, x, y
end
local function mapTransform(uiMap)
  local t = mapXform[uiMap]
  if t ~= nil then return t or nil end
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  t = false
  local c0, x0, y0 = corner(uiMap, 0, 0)
  local c1, x1, y1 = corner(uiMap, 1, 0)
  local c2, x2, y2 = corner(uiMap, 0, 1)
  if c0 and c0 == c1 and c0 == c2 then
    t = { cont = c0, x0 = x0, y0 = y0, ux = x1 - x0, uy = y1 - y0, vx = x2 - x0, vy = y2 - y0 }
  end
  mapXform[uiMap] = t
  return t or nil
end

-- The continent a map is on (0 Eastern Kingdoms, 1 Kalimdor), or nil when the client can't say
function DB.MapContinent(uiMap) local t = uiMap and mapTransform(uiMap) return t and t.cont or nil end

-- The player's world position as { cont =, x =, y =, uiMap = }, or nil (instances, loading screens).
-- A map point (percent) as a world position, like DB.PlayerPosition's; nil without the client's maps
function DB.WorldPoint(uiMap, x, y)
  local t = mapTransform(uiMap)
  if not t then return nil end
  local u, v = x / 100, y / 100
  return { cont = t.cont, x = t.x0 + u * t.ux + v * t.vx, y = t.y0 + u * t.uy + v * t.vy, uiMap = uiMap }
end

function DB.PlayerPosition()
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return nil end
  local here = C_Map.GetBestMapForUnit("player")
  if not here or secret(here) then return nil end
  local ok, pos = pcall(C_Map.GetPlayerMapPosition, here, "player")
  if not ok or not pos or secret(pos) then return nil end
  local u, v = pos.x, pos.y
  if type(u) ~= "number" or type(v) ~= "number" or secret(u) or secret(v) then return nil end
  local t = mapTransform(here)
  if not t then return nil end
  return { cont = t.cont, x = t.x0 + u * t.ux + v * t.vx, y = t.y0 + u * t.uy + v * t.vy, uiMap = here }
end

-- Yards from `from` (DB.PlayerPosition()) to an NPC's or object's nearest spawn on the same
-- continent; mobs inside an instance count from its entrance. Returns dist, uiMap of that
-- spawn, and true when it is an instance entrance; nil when unknown or on another continent.
function DB.DistanceTo(entity, from)
  if not entity or not from then return nil end
  local best, bestMap, viaEntrance
  local fx, fy = from.x, from.y
  local function scan(uiMap, pts, entrance)
    local t = mapTransform(uiMap)
    if not t or t.cont ~= from.cont then return end
    for i = 1, #pts - 1, 2 do
      local u, v = pts[i] / 100, pts[i + 1] / 100
      local dx, dy = t.x0 + u * t.ux + v * t.vx - fx, t.y0 + u * t.uy + v * t.vy - fy
      local d = dx * dx + dy * dy
      if not best or d < best then best, bestMap, viaEntrance = d, uiMap, entrance end
    end
  end
  if entity.spawns then
    for uiMap, pts in pairs(entity.spawns) do scan(uiMap, pts, false) end
  end
  if entity.instances then
    for _, area in ipairs(entity.instances) do
      local inst = DB.GetInstance(area)
      if inst and inst.entrances then
        for uiMap, x, y in gmatch(inst.entrances, "(%d+):([%d%.]+),([%d%.]+)") do
          scan(tonumber(uiMap), { tonumber(x), tonumber(y) }, true)
        end
      end
    end
  end
  if not best then return nil end
  return math.sqrt(best), bestMap, viaEntrance
end

-- 85 -> "85 yd", 1234 -> "1.2k yd", 23456 -> "23k yd"
function DB.FormatDistance(d)
  if not d then return "" end
  if d < 1000 then return string.format("%d yd", math.floor(d + 0.5)) end
  if d < 10000 then return string.format("%.1fk yd", d / 1000) end
  return string.format("%dk yd", math.floor(d / 1000 + 0.5))
end

---------------------------------------------------------------- zones (the Zones view)
-- A zone is a map (zone, city or battleground: key = its uiMap) or an instance (dungeon or raid:
-- key = -(its area id); areas that are aliases of one instance share it). Built once on first use
-- from the spawn strings and quest zones: NPCs, objects and quests per zone.
local CONTINENTS = { [947] = true, [1414] = true, [1415] = true, [1463] = true, [1464] = true }
local CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }
local BATTLEGROUNDS = { [1459] = true, [1460] = true, [1461] = true }
DB.ZONE_KIND = { zone = "Zone", city = "City", battleground = "Battleground", instance = "Dungeon or raid", subzone = "Subzone" }
-- a subzone's key: this + its area id (Data/Subzones.lua)
DB.SUBZONE_KEY = 1000000
local zoneIdx
local NONE = {}

-- the value at fraction p (0..1) of { { value, weight }, ... } (sorted in place), weights summed
local function quantile(list, p)
  if #list == 0 then return nil end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local total = 0
  for _, x in ipairs(list) do total = total + x[2] end
  local acc = 0
  for _, x in ipairs(list) do
    acc = acc + x[2]
    if acc >= p * total then return x[1] end
  end
  return list[#list][1]
end

local function zoneIndex()
  if zoneIdx then return zoneIdx end
  local idx = { list = {}, byKey = {}, npcs = {}, objs = {}, quests = {}, fish = {}, points = {}, subs = {} }
  -- maps: one per name (Zephras Isle has two map ids), the smallest id
  local mapByName = {}
  for uiMap, name in pairs(data.uiMapNames) do
    if not CONTINENTS[uiMap] and (not mapByName[name] or uiMap < mapByName[name]) then mapByName[name] = uiMap end
  end
  local function mapKey(uiMap) local name = data.uiMapNames[uiMap] return name and mapByName[name] or uiMap end
  -- instances: one per name (Dire Maul, Scholomance and Stratholme have several area ids and
  -- tables), keyed by its smallest area id; an instance named like a map (a battleground) is that map
  local instByName = {}
  for area, t in pairs(data.instances) do
    if not instByName[t[1]] or area < instByName[t[1]] then instByName[t[1]] = area end
  end
  local function instanceKey(name) return mapByName[name] or (instByName[name] and -instByName[name]) end
  local function add(bucket, key, id)
    local l = bucket[key]
    if not l then l = {} bucket[key] = l end
    l[#l + 1] = id
  end
  -- outlined subzones per zone key: { { key, area, rects = { {x1, y1, x2, y2}, ... } }, ... },
  -- smallest area id first
  local subAreas = {}
  for area in pairs(data.subzones) do subAreas[#subAreas + 1] = area end
  table.sort(subAreas)
  local subsByMap, subByArea = {}, {}
  for _, area in ipairs(subAreas) do
    local s = data.subzones[area]
    if s[3] and s[2] then
      local sz = { key = DB.SUBZONE_KEY + area, area = area, rects = {} }
      for a, b, c, d in gmatch(s[3], "([%d%.]+),([%d%.]+),([%d%.]+),([%d%.]+)") do
        sz.rects[#sz.rects + 1] = { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
      end
      local key = mapKey(s[2])
      subsByMap[key] = subsByMap[key] or {}
      table.insert(subsByMap[key], sz)
      subByArea[area] = sz
    end
  end
  -- the outlines near a point, so each spawn is checked against a few of them and not the whole
  -- zone's: grids[key][cell] = { { key, rects = those touching the cell }, ... }, cells 5% wide
  local CELL = 5
  local function cellOf(x, y) return floor(x / CELL) * 100 + floor(y / CELL) end
  local grids = {}
  for key, subs in pairs(subsByMap) do
    local grid = {}
    for _, sz in ipairs(subs) do
      for _, r in ipairs(sz.rects) do
        for cx = floor(r[1] / CELL), floor(r[3] / CELL) do
          for cy = floor(r[2] / CELL), floor(r[4] / CELL) do
            local c = cx * 100 + cy
            local near = grid[c]
            if not near then near = {} grid[c] = near end
            local last = near[#near]
            if not last or last.key ~= sz.key then last = { key = sz.key, rects = {} } near[#near + 1] = last end
            last.rects[#last.rects + 1] = r
          end
        end
      end
    end
    grids[key] = grid
    DB.Pause()
  end
  -- the spawn points of `pts` ("x,y|x,y") inside each outlined subzone of the zone `key`
  local function spreadSubzones(bucket, id, key, pts, points, seen)
    local grid = grids[key]
    if not grid or pts == "" then return end
    for x, y in gmatch(pts, "([%d%.]+),([%d%.]+)") do
      x, y = tonumber(x), tonumber(y)
      for _, sz in ipairs(grid[cellOf(x, y)] or NONE) do
        for _, r in ipairs(sz.rects) do
          if x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] then
            if not seen[sz.key] then seen[sz.key] = true add(bucket, sz.key, id) end
            if points then
              local byId = points[sz.key]
              if not byId then byId = {} points[sz.key] = byId end
              byId[id] = (byId[id] or 0) + 1
            end
            break
          end
        end
      end
    end
  end
  -- "uiMap:x,y|...;i<area>" -> every zone key the spawns touch, once each; `points` (NPCs) counts
  -- the spawn points per zone ([key][id]), so a zone's level range follows what you meet there.
  -- Subzones: the spawns inside their outlines.
  local function spread(bucket, id, spawns, points)
    if not spawns then return end
    local seen = {}
    for token in gmatch(spawns, "[^;]+") do
      local m, pts = token:match("^(%d+):(.*)$")
      local key = m and mapKey(tonumber(m))
      if not key then
        local area = tonumber(token:match("^i(%d+)$") or "")
        local t = area and data.instances[area]
        key = area and ((t and instanceKey(t[1])) or -area)
        pts = ""
      end
      if key then
        if not seen[key] then seen[key] = true add(bucket, key, id) end
        if points then
          local byId = points[key]
          if not byId then byId = {} points[key] = byId end
          local _, bars = (pts or ""):gsub("|", "")
          byId[id] = (byId[id] or 0) + bars + 1
        end
        if key > 0 then spreadSubzones(bucket, id, key, pts or "", points, seen) end
      end
    end
  end
  for id, row in pairs(data.npcs) do spread(idx.npcs, id, row[5], idx.points) DB.Pause() end
  for id, row in pairs(data.objects) do spread(idx.objs, id, row[2]) DB.Pause() end
  -- a quest belongs to its zone map, or to the dungeon its zone names (dungeon quests carry the
  -- map of the zone outside as their map)
  idx.questKey = {} -- [questId] = that zone key (DB.QuestZones falls back to it)
  for id, row in pairs(data.quests) do
    local key = (row[6] and instanceKey(row[6])) or (row[7] and mapKey(row[7]))
    if key and (key < 0 or not CONTINENTS[key]) then add(idx.quests, key, id) idx.questKey[id] = key end
  end
  -- a subzone's quests: those whose zone is the subzone ("Northshire Valley"), and those an NPC or
  -- object in its outline starts
  local inSub, subByName = { n = {}, o = {} }, {}
  for mapKeyOf, subs in pairs(subsByMap) do
    for _, sz in ipairs(subs) do
      subByName[mapKeyOf .. ":" .. data.subzones[sz.area][1]] = subByName[mapKeyOf .. ":" .. data.subzones[sz.area][1]] or sz.key
      for kind, bucket in pairs({ n = idx.npcs, o = idx.objs }) do
        for _, id in ipairs(bucket[sz.key] or {}) do
          inSub[kind][id] = inSub[kind][id] or {}
          table.insert(inSub[kind][id], sz.key)
        end
      end
    end
  end
  for id, row in pairs(data.quests) do
    local got = {}
    local byName = row[6] and row[7] and subByName[mapKey(row[7]) .. ":" .. row[6]]
    if byName then got[byName] = true add(idx.quests, byName, id) end
    if row[8] then
      for kind, list in gmatch(row[8], "([no]):([%d,]+)") do
        for g in gmatch(list, "%d+") do
          for _, key in ipairs(inSub[kind][tonumber(g)] or {}) do
            if not got[key] then got[key] = true add(idx.quests, key, id) end
          end
        end
      end
    end
    DB.Pause()
  end
  for _, l in pairs(idx.quests) do table.sort(l) end
  -- level range: the middle of its hostile mobs' levels (no vendor role, friendly to nobody;
  -- level 2 to 63, which leaves out critters, triggers and placeholder levels), else of its quests'
  local function levelRange(key, inInstance)
    local lo, hi = {}, {}
    local pts = idx.points[key] or {}
    for _, n in ipairs(idx.npcs[key] or {}) do
      local row = data.npcs[n]
      local a, b = row[2] or 0, row[3] or row[2] or 0
      -- inside an instance spawns are not listed by point: each mob counts once
      local w = inInstance and 1 or (pts[n] or 1)
      -- (world-event mobs, such as invasions at 60 all over, are left out: row[11] = event id; so
      -- are elites and rares outside instances: a zone's range is its normal mobs')
      if not row[8] and not row[11] and a >= 2 and b <= 63 and (inInstance or (row[4] or 0) == 0) then
        lo[#lo + 1] = { a, w } hi[#hi + 1] = { b, w }
      end
    end
    if #lo < 4 then
      lo, hi = {}, {}
      for _, q in ipairs(idx.quests[key] or {}) do
        local lv = data.quests[q][2] or 0
        if lv > 0 then lo[#lo + 1] = { lv, 1 } hi[#hi + 1] = { lv, 1 } end
      end
    end
    local p = inInstance and 0.05 or 0.1
    return quantile(lo, p), quantile(hi, 1 - p)
  end
  local function record(z)
    local n, mobs = idx.npcs[z.key] or {}, 0
    for _, id in ipairs(n) do if floor((data.npcs[id][8] or 0) / 4) % 2 == 0 then mobs = mobs + 1 end end
    z.quests, z.npcs, z.mobs, z.objects = #(idx.quests[z.key] or {}), #n, mobs, #(idx.objs[z.key] or {})
    z.minLevel, z.maxLevel = levelRange(z.key, z.kind == "instance")
    z.lname = string.lower(z.name)
    idx.list[#idx.list + 1] = z
    idx.byKey[z.key] = z
    DB.Pause()
  end
  for uiMap, name in pairs(data.uiMapNames) do
    if not CONTINENTS[uiMap] and (idx.npcs[uiMap] or idx.quests[uiMap]) then
      record({ key = uiMap, uiMap = uiMap, name = name,
               kind = CITIES[uiMap] and "city" or BATTLEGROUNDS[uiMap] and "battleground" or "zone" })
    end
  end
  for name, area in pairs(instByName) do
    if not mapByName[name] and (idx.npcs[-area] or idx.quests[-area]) then
      record({ key = -area, area = area, name = name, kind = "instance", uiMap = data.instances[area][2] })
    end
  end
  -- subzones: outlined ones are pages of their own (counted like a zone); the others are other
  -- names for the page they lie in (`alias` = its key), with its counts. One per name in a zone,
  -- and none named like a zone.
  local named = {}
  local function free(name, parentKey)
    if mapByName[name] or instByName[name] or named[parentKey .. ":" .. name] then return false end
    named[parentKey .. ":" .. name] = true
    return true
  end
  for _, area in ipairs(subAreas) do
    local s, sz = data.subzones[area], subByArea[area]
    local parent = sz and idx.byKey[mapKey(s[2])]
    if parent and free(s[1], parent.key) then
      record({ key = sz.key, area = area, uiMap = parent.uiMap, name = s[1], kind = "subzone", parent = parent.key,
               within = parent.name, rects = sz.rects })
      idx.subs[parent.key] = idx.subs[parent.key] or {}
      table.insert(idx.subs[parent.key], idx.byKey[sz.key])
    end
  end
  for _, area in ipairs(subAreas) do
    local s = data.subzones[area]
    if not s[3] then
      local t = s[4] and idx.byKey[DB.SUBZONE_KEY + s[4]]
      if not t and s[4] and data.instances[s[4]] then t = idx.byKey[instanceKey(data.instances[s[4]][1]) or 0] end
      if not t and not s[4] and s[2] then t = idx.byKey[mapKey(s[2])] end
      if t and t.name ~= s[1] and free(s[1], t.parent or t.key) then
        local z = { key = DB.SUBZONE_KEY + area, area = area, name = s[1], lname = string.lower(s[1]), kind = "subzone",
                    alias = t.key, within = t.name, parent = t.parent or t.key, uiMap = t.uiMap }
        for _, f in ipairs({ "minLevel", "maxLevel", "quests", "npcs", "mobs", "objects" }) do z[f] = t[f] end
        idx.list[#idx.list + 1] = z
        idx.byKey[z.key] = z
      end
    end
  end
  for _, l in pairs(idx.subs) do
    table.sort(l, function(a, b)
      if (a.minLevel or 99) ~= (b.minLevel or 99) then return (a.minLevel or 99) < (b.minLevel or 99) end
      return a.name < b.name
    end)
  end
  table.sort(idx.list, function(a, b)
    if (a.minLevel or 99) ~= (b.minLevel or 99) then return (a.minLevel or 99) < (b.minLevel or 99) end
    if a.name ~= b.name then return a.name < b.name end
    return a.key < b.key
  end)
  zoneIdx = idx
  return idx
end

-- Every zone, lowest level first: { { key, name, kind = "zone"|"city"|"battleground"|"instance"|"subzone",
--   uiMap (the zone, or the map outside an instance), area (instances, subzones), minLevel, maxLevel,
--   quests, npcs, mobs (NPCs without a vendor/trainer/... role), objects, lname }, ... }
-- Subzones also have parent (the zone's key), within (the name of the page they lie in), and
-- rects (outlined: { {x1, y1, x2, y2}, ... } in map percent) or alias (the key of the page to open).
function DB.GetZones() return zoneIndex().list end
function DB.GetZone(key) return key and zoneIndex().byKey[key] or nil end
-- Ids in a zone (shared lists: don't modify): quests by id, NPCs, objects (herbs, ore, chests)
function DB.ZoneQuests(key) return zoneIndex().quests[key] or {} end
function DB.ZoneNpcs(key) return zoneIndex().npcs[key] or {} end
function DB.ZoneObjects(key) return zoneIndex().objs[key] or {} end
-- A zone's outlined subzones (pages of their own), lowest level first (shared list)
function DB.ZoneSubzones(key) return zoneIndex().subs[key] or {} end

-- An instance's bosses in fight order and what it takes to enter (Data/Instances.lua fields 4 and 5,
-- over every area named like it: Stratholme and Dire Maul have several), or nil for other pages:
-- { bosses = { { id = npcId } | { name = "The Seven" }, ... }, level = | nil, items = { itemId, ... },
--   quests = { questId, ... } (every entrance), shortcuts = { questId, ... } (some entrances) }
function DB.InstanceInfo(key)
  local z = DB.GetZone(key)
  if not z or z.kind ~= "instance" then return nil end
  local areas = {}
  for area, row in pairs(data.instances) do if row[1] == z.name then areas[#areas + 1] = area end end
  table.sort(areas)
  local info, seen, rowsDone = { bosses = {}, items = {}, quests = {}, shortcuts = {} }, {}, {}
  local lists = { i = info.items, q = info.quests, o = info.shortcuts }
  for _, area in ipairs(areas) do
    local row = data.instances[area]
    if not rowsDone[row] then
      rowsDone[row] = true
      for tok in gmatch(row[4] or "", "[^;]+") do
        if not seen[tok] then
          seen[tok] = true
          local id = tonumber(tok)
          info.bosses[#info.bosses + 1] = id and { id = id } or { name = tok:sub(2) }
        end
      end
      for k, v in gmatch(row[5] or "", "(%a):(%d+)") do
        v = tonumber(v)
        if k == "l" then info.level = math.min(info.level or v, v)
        elseif lists[k] and not seen[k .. v] then seen[k .. v] = true lists[k][#lists[k] + 1] = v end
      end
    end
  end
  return info
end

-- A zone's notable drops from its mobs, the Zones view's Drops tab: Uncommon or better, and of this
-- place: most of the mobs that drop it are here, or its best chance here is 5% or more (not the world
-- drops every mob of a level rolls). One per item, from the mob with the best chance: { { id = itemId, chance = (0 when unknown), unknown =,
-- npc = npcId, quest = only on a quest }, ... }. One pass over the item rows, kept per zone until
-- DB.ClearCaches. World-drop pools aren't in it.
local zoneDropCache = {}
function DB.ZoneDrops(key)
  if zoneDropCache[key] then return zoneDropCache[key] end
  local mobs, out = {}, {}
  for _, id in ipairs(DB.ZoneNpcs(key)) do mobs[id] = true end
  if next(mobs) then
    for itemId, row in pairs(data.items) do
      local str = row[7]
      if str and (row[2] or 2) >= 2 then
        local best, npc, quest, total, inside = nil, nil, nil, 0, 0
        for n, ch, fl in gmatch(str, "(%d+):([%d%.%?]+)(%a*)") do
          n = tonumber(n)
          total = total + 1
          if mobs[n] then
            inside = inside + 1
            local c = tonumber(ch) or -1 -- ("?": a source with no known chance)
            if not best or c > best then best, npc, quest = c, n, fl:find("q") ~= nil end
          end
        end
        if npc and (inside * 2 >= total or best >= 5) then out[#out + 1] = { id = itemId, chance = math.max(best, 0), unknown = best < 0 or nil, npc = npc, quest = quest } end
      end
    end
  end
  zoneDropCache[key] = out
  return out
end

-- Where a quest takes you, as keys of Zones view pages (zones and instances, not subzones), for
-- grouping your quest log:
--   by = "end": where the NPCs and objects that take it back stand;
--   by = "objective": where the mobs and objects it asks for are, and the mobs and objects that
--     drop the items it asks for (quest-only drops first; an item found in more than
--     DB.QUEST_ITEM_ZONES zones counts nowhere); a quest with none of those, such as a delivery,
--     is done where it ends.
-- Givers and enders the data doesn't place fall back to the quest's own zone. Sorted, cached;
-- {} for a quest not in the data.
DB.QUEST_ITEM_ZONES = 4
local questZones, entityZones = { ["end"] = {}, objective = {} }, nil
-- the recorder learned something about a quest
function DB.InvalidateQuests() questZones = { ["end"] = {}, objective = {} } end
-- [kind][id] = { zone key, ... } for NPCs ("n") and objects ("o"), from the Zones index
local function zonesOfEntity(kind, id)
  if not entityZones then
    local idx = zoneIndex()
    entityZones = { n = {}, o = {} }
    for kindKey, bucket in pairs({ n = idx.npcs, o = idx.objs }) do
      local out = entityZones[kindKey]
      for key, ids in pairs(bucket) do
        if key < DB.SUBZONE_KEY and idx.byKey[key] then
          for _, e in ipairs(ids) do
            local l = out[e]
            if not l then l = {} out[e] = l end
            l[#l + 1] = key
          end
        end
      end
    end
  end
  return entityZones[kind][id]
end
-- the zones an item comes from (drops and objects): quest-only sources if it has any; zones whose
-- best chance is at least half the best zone's; nil when that leaves none, or it is found all over
local function zonesOfItem(itemId)
  local row = data.items[itemId]
  if not row then return nil end
  local all, questOnly = {}, {} -- [zone key] = best chance there
  for kind, field in pairs({ n = 7, o = 8 }) do
    for _, s in ipairs(decodeSources(row[field]) or {}) do
      local ch = s.unknown and 0 or (s.chance or 0)
      for _, key in ipairs(zonesOfEntity(kind, s.id) or {}) do
        all[key] = math.max(all[key] or 0, ch)
        if s.quest then questOnly[key] = math.max(questOnly[key] or 0, ch) end
      end
    end
  end
  local use = next(questOnly) and questOnly or all
  local top = 0
  for _, ch in pairs(use) do top = math.max(top, ch) end
  local out, n = {}, 0
  for key, ch in pairs(use) do
    if ch >= top / 2 then out[key] = true n = n + 1 end
  end
  if n == 0 or n > DB.QUEST_ITEM_ZONES then return nil end
  return out
end
function DB.QuestZones(id, by)
  local cache = questZones[by]
  if not cache then return {} end
  if cache[id] then return cache[id] end
  local q = DB.GetQuest(id)
  if not q then return {} end
  local set = {}
  local function addEntity(kind, eid)
    local l = zonesOfEntity(kind, eid)
    if l then for _, key in ipairs(l) do set[key] = true end end
    return l ~= nil
  end
  local function enders()
    local placed = false
    for _, n in ipairs(q.ends.npcs) do placed = addEntity("n", n) or placed end
    for _, o in ipairs(q.ends.objects) do placed = addEntity("o", o) or placed end
    local own = zoneIndex().questKey[id]
    if not placed and own then set[own] = true end
  end
  if by == "end" then
    enders()
  else
    for _, ob in ipairs(q.objectives) do
      if ob.kind == "npc" then addEntity("n", ob.id)
      elseif ob.kind == "object" then addEntity("o", ob.id)
      elseif ob.kind == "item" and ob.id ~= q.sourceItem then
        for key in pairs(zonesOfItem(ob.id) or {}) do set[key] = true end
      end
    end
    if not next(set) then enders() end
  end
  local out = {}
  for key in pairs(set) do out[#out + 1] = key end
  table.sort(out)
  cache[id] = out
  return out
end
-- The middle of a subzone's outline on its zone's map: x, y (percent), or nil
function DB.SubzoneCenter(z)
  local r = z and z.rects and z.rects[1]
  if not r then return nil end
  local x1, y1, x2, y2 = r[1], r[2], r[3], r[4]
  for i = 2, #z.rects do
    local q = z.rects[i]
    x1, y1, x2, y2 = math.min(x1, q[1]), math.min(y1, q[2]), math.max(x2, q[3]), math.max(y2, q[4])
  end
  return (x1 + x2) / 2, (y1 + y2) / 2
end

-- What is fished in a zone (its own area and its subzones): { { id = itemId, chance, quest,
-- area = areaId, areaName }, ... } by chance; an item fished in several places once, where its
-- chance is best.
function DB.ZoneFishing(key)
  local idx = zoneIndex()
  local cached = idx.fish[key]
  if cached then return cached end
  local out = {}
  local z = idx.byKey[key]
  if z and z.kind ~= "instance" then
    local areas = {}
    for areaId, a in pairs(data.areas) do
      local s = data.subzones[areaId]
      -- a subzone: its own area and the spots named in it
      if z.kind == "subzone" then
        if areaId == z.area or (s and s[4] == z.area) then areas[areaId] = a end
      elseif a[3] == z.uiMap then areas[areaId] = a end
    end
    local best = {}
    for itemId, fished in pairs(X[19]) do
      do
        for _, s in ipairs((decodeSources(fished))) do
          local a = areas[s.id]
          if a and (not best[itemId] or s.chance > best[itemId].chance) then
            best[itemId] = { id = itemId, chance = s.chance, quest = s.quest, area = s.id, areaName = a[1] }
          end
        end
      end
    end
    for _, e in pairs(best) do out[#out + 1] = e end
    table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  end
  idx.fish[key] = out
  return out
end

-- Does an object hold loot (herb, vein, chest)? Rather than a quest object you only click.
-- (A set of every object in item field 8, built once.)
local lootObjects
function DB.ObjectHasLoot(id)
  if not lootObjects then
    lootObjects = {}
    for _, row in pairs(data.items) do
      if row[8] then for o in gmatch(row[8], "(%d+):") do lootObjects[tonumber(o)] = true end end
    end
  end
  return lootObjects[id] == true
end

---------------------------------------------------------------- the Objects and Spells views
-- What an object is, from what it holds: "herb" or "mining" when most of its loot (by chance, not
-- counting quest-only items) is herbs or ore and stone (trade goods subclass 9 / 7) and its name
-- is not a container's ("chest", ...), "chest" (a container) for any other loot, "quest" when it holds only quest items or starts,
-- ends or is used in quests. Objects with none of that (a name only) are left out. Built once over
-- item field 8, the objects and the quest objectives.
DB.OBJECT_KINDS = { herb = "Herb", mining = "Mining", chest = "Container", quest = "Quest object" }
DB.CHEST_WORDS = { "chest", "crate", "box", "locker", "trunk", "coffer", "cache", "barrel", "strongbox", "stash", "sack" }
local objectList
local function buildObjectList()
  local sums, questLoot = {}, {} -- sums[objId] = { herb, ore, other } chance totals
  for itemId, row in pairs(data.items) do
    if row[8] then
      local k = row[3] == 7 and (row[4] == 9 and 1 or row[4] == 7 and 2) or 3
      for token in gmatch(row[8], "[^;]+") do
        local o, ch, fl = token:match("^(%d+):([%d%.%?]*)(%a*)$")
        o = tonumber(o)
        if o and fl:find("q") then questLoot[o] = true
        elseif o then
          local s = sums[o]
          if not s then s = { 0, 0, 0 } sums[o] = s end
          s[k] = s[k] + (tonumber(ch) or 1)
        end
      end
    end
  end
  if not objectiveIndex then buildObjectiveIndex() end
  objectList = { list = {}, byId = {} }
  for id, row in pairs(data.objects) do
    local kind
    local s = sums[id]
    if s then
      local lname = string.lower(row[1] or "")
      local chestName = false
      for _, w in ipairs(DB.CHEST_WORDS) do if lname:find(w, 1, true) then chestName = true break end end
      kind = chestName and "chest" or (s[1] > s[2] + s[3]) and "herb" or (s[2] > s[1] + s[3]) and "mining" or "chest"
    elseif questLoot[id] or row[3] or row[4] or objectiveIndex.object[id] then
      kind = "quest"
    end
    if kind and type(row[1]) == "string" and row[1] ~= "" then
      local e = { id = id, name = row[1], lname = string.lower(row[1]), kind = kind, isNewInForever = row[6] == 2 }
      objectList.list[#objectList.list + 1] = e
      objectList.byId[id] = e
    end
  end
  table.sort(objectList.list, function(a, b) if a.lname ~= b.lname then return a.lname < b.lname end return a.id < b.id end)
end
-- Every object with loot or a quest: { { id, name, lname, kind, isNewInForever }, ... } by name (shared: don't modify)
function DB.GetObjects()
  if not objectList then buildObjectList() end
  return objectList.list
end
function DB.ObjectKind(id)
  if not objectList then buildObjectList() end
  local e = objectList.byId[id]
  return e and e.kind
end

-- Every spell Woogle knows: what trainers teach (WoogleData.spellNames) and every recipe.
-- { { id, name, rank, lname, kind = "class"|"profession"|"riding"|"pet"|"other", classId, skillLine,
--     level = lowest required level, cost = lowest training cost, skillValue = lowest required skill
--     (trainer spells), trained = taught by a trainer, recipe = a recipe, learnAt = its skill,
--     isSoD = a Season of Discovery recipe }, ... }
--     by name, then level
DB.SPELL_KIND_NAMES = { riding = "Riding", pet = "Pet training", other = "Other" }
local spellList
local function buildSpellList()
  spellList = { list = {}, byId = {} }
  local codes = {} -- [trainer list id] = its trainers' kind code (DB.GetTrainer)
  for _, row in pairs(data.npcs) do
    if row[12] and row[13] and not codes[row[12]] then codes[row[12]] = row[13] end
  end
  local function entry(id, name)
    local e = spellList.byId[id]
    if not e then
      e = { id = id, name = name, lname = string.lower(name) }
      spellList.byId[id] = e
      spellList.list[#spellList.list + 1] = e
    end
    return e
  end
  for listId, list in pairs(data.trainerLists) do
    local code = codes[listId] or ""
    local k, arg = code:sub(1, 1), tonumber(code:sub(2))
    for spell, cost, lvl, rest in gmatch(list, "(%d+):(%d+):(%d+)([^;]*)") do
      spell, cost, lvl = tonumber(spell), tonumber(cost), tonumber(lvl)
      local sn = data.spellNames[spell]
      local e = entry(spell, sn and sn[1] or ("Spell " .. spell))
      if sn and sn[2] and sn[2] ~= "" then e.rank = sn[2] end
      e.trained = true
      local sk, skv = rest:match("^:(%d+):(%d+)")
      sk, skv = tonumber(sk), tonumber(skv)
      if skv and (not e.skillValue or skv < e.skillValue) then e.skillValue = skv end
      if k == "c" then e.kind, e.classId = "class", arg
      elseif sk or k == "t" then e.kind, e.skillLine = "profession", sk or arg
      elseif not e.kind then e.kind = k == "m" and "riding" or k == "p" and "pet" or "other" end
      if not e.level or lvl < e.level then e.level = lvl end
      if not e.cost or cost < e.cost then e.cost = cost end
    end
  end
  for id, row in pairs(data.recipes) do
    local e = entry(id, row[1])
    e.recipe, e.kind, e.skillLine = true, "profession", row[2]
    e.learnAt = (row[3] and row[3] ~= 0) and row[3] or nil
    e.isNew = row[10] == 2 or nil -- new in WoW: Forever
    e.isSoD = row[10] == 1 or nil -- a Season of Discovery recipe (likely not in Forever)
  end
  table.sort(spellList.list, function(a, b)
    if a.lname ~= b.lname then return a.lname < b.lname end
    if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
    return a.id < b.id
  end)
end
-- Every spell (shared: don't modify); one by id (or nil)
function DB.GetSpells()
  if not spellList then buildSpellList() end
  return spellList.list
end
function DB.GetSpell(id)
  if not spellList then buildSpellList() end
  return id and spellList.byId[id] or nil
end
-- Do you know a spell? nil when the client doesn't say
function DB.IsSpellKnown(id)
  if not (IsPlayerSpell or IsSpellKnown) then return nil end
  local ok, v = pcall(function() return (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id)) end)
  if not ok or secret(v) then return nil end
  return v == true
end
-- Your reputation points with a faction (0 = Neutral, 3000 Friendly, 9000 Honored, ...): nil when you
-- haven't met it, false when the client can't say
function DB.FactionPoints(fid)
  if not (C_Reputation and C_Reputation.GetFactionDataByID) then return false end
  local ok, d = pcall(C_Reputation.GetFactionDataByID, fid)
  if not ok or secret(d) then return false end
  if type(d) ~= "table" then return nil end
  local v = d.currentStanding
  if secret(v) or type(v) ~= "number" then return false end
  return v
end
-- Your professions' skill, by skill line; nil when the client doesn't say
function DB.MySkills()
  if not (GetProfessions and GetProfessionInfo) then return nil end
  local out = {}
  for i, index in pairs({ pcall(GetProfessions) }) do
    if i > 1 and type(index) == "number" then
      local ok, _, _, skill, _, _, _, line = pcall(GetProfessionInfo, index)
      if ok and not secret(skill) and not secret(line) and type(skill) == "number" and type(line) == "number" then out[line] = skill end
    end
  end
  return out
end
-- Could you learn a spell now (known or not)? me = { level, classId, skills = DB.MySkills() }. A class
-- spell: your class, at its level; a profession's: your skill in it (a recipe item is still needed for
-- what trainers don't teach). Others by level only.
function DB.CanLearnSpell(s, me)
  if me.level and (s.level or 0) > me.level then return false end
  if s.kind == "class" then return s.classId == me.classId end
  if s.kind == "profession" then
    local have = me.skills and s.skillLine and me.skills[s.skillLine]
    return have ~= nil and have >= (s.skillValue or s.learnAt or 0)
  end
  return true
end

-- What a spell belongs to: its class, its profession, "Riding", "Pet training"
function DB.SpellCategory(s)
  if not s then return "" end
  if s.kind == "class" then return DB.CLASS_NAMES[s.classId] or "Class" end
  if s.kind == "profession" then return s.skillLine and DB.GetProfessionName(s.skillLine) or "Profession" end
  return DB.SPELL_KIND_NAMES[s.kind] or ""
end

-- Who teaches a spell, with what it costs there: { { id = npcId, cost, level }, ... } by NPC id
function DB.SpellTrainers(spellId)
  local out = {}
  local needle, prefix = ";" .. spellId .. ":", spellId .. ":"
  for _, npcId in ipairs(DB.TrainersOf(spellId)) do
    local list = data.trainerLists[data.npcs[npcId][12]]
    local p = list:sub(1, #prefix) == prefix and 1 or ((list:find(needle, 1, true) or 0) + 1)
    local cost, lvl = list:match("^%d+:(%d+):(%d+)", p)
    out[#out + 1] = { id = npcId, cost = tonumber(cost) or 0, level = tonumber(lvl) or 0 }
  end
  return out
end

-- Quests whose reward casts or teaches the spell (quest field 23), by id
local spellQuests
function DB.QuestsForSpell(spellId)
  if not spellQuests then
    spellQuests = {}
    for qid, row in pairs(data.quests) do
      local s = row[23]
      if s and s ~= 0 then
        spellQuests[s] = spellQuests[s] or {}
        table.insert(spellQuests[s], qid)
      end
    end
    for _, l in pairs(spellQuests) do table.sort(l) end
  end
  return spellQuests[spellId] or {}
end

-- The zone you are in (a key for DB.GetZone), or nil: your map, else an instance named like the
-- zone you are in.
function DB.CurrentZoneKey()
  local pos = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  local idx = zoneIndex()
  if pos and not secret(pos) and idx.byKey[pos] then return pos end
  local name = GetRealZoneText and GetRealZoneText()
  if type(name) == "string" and not secret(name) then
    for _, z in ipairs(idx.list) do if z.kind == "instance" and z.name == name then return z.key end end
  end
  return nil
end

-- The subzone you are in (its page: an outlined subzone, or the page a smaller spot belongs to),
-- from GetSubZoneText, or nil
function DB.CurrentSubzoneKey()
  local zone = DB.CurrentZoneKey()
  local name = zone and GetSubZoneText and GetSubZoneText()
  if type(name) ~= "string" or secret(name) or name == "" then return nil end
  for _, z in ipairs(zoneIndex().list) do
    if z.kind == "subzone" and z.parent == zone and z.name == name then return z.alias or z.key end
  end
  return nil
end

---------------------------------------------------------------- reputation
-- Reputation per kill (NPC field 15, "factionId:value:maxStanding[:a|h];...") and per quest (quest
-- field 17), for mob tooltips and the Factions view. Standings are DB.STANDING indexes (1 Hated ..
-- 8 Exalted); the data's maxStanding is 0-based.
local npcRepCache = {}
-- { { faction, name, value, max = standing index the gain stops at (nil: no limit), maxName,
--     side = 1 Alliance | 2 Horde | nil both }, ... }; {} when killing it gives none
function DB.GetNpcRep(npcId)
  local c = npcRepCache[npcId]
  if c then return c end
  c = {}
  local row = data.npcs[npcId]
  for f, v, m, side in gmatch(row and row[15] or "", "(%d+):(%-?%d+):(%d+):?(%a?)") do
    f, m = tonumber(f), tonumber(m)
    local max = m > 0 and m < 7 and m + 1 or nil
    c[#c + 1] = { faction = f, name = data.factions[f] or ("Faction " .. f), value = tonumber(v), max = max,
                  maxName = max and DB.STANDING[max] or nil, side = side == "a" and 1 or side == "h" and 2 or nil }
  end
  npcRepCache[npcId] = c
  return c
end

-- Every faction a kill or a quest changes, by name:
-- { { id, name, lname, mobs = { { id = npcId, value, max, maxName, side }, ... } (most per kill first),
--     quests = { { id = questId, value }, ... } (most first), gain = the most one kill gives }, ... }
local factionIdx
local function factionIndex()
  if factionIdx then return factionIdx end
  local idx = { list = {}, byId = {} }
  local function get(fid)
    local f = idx.byId[fid]
    if not f then
      local name = data.factions[fid] or ("Faction " .. fid)
      f = { id = fid, name = name, lname = string.lower(name), mobs = {}, quests = {}, rewards = {}, gain = 0 }
      idx.byId[fid] = f
      idx.list[#idx.list + 1] = f
    end
    return f
  end
  for npc, row in pairs(data.npcs) do
    if row[15] then
      for _, r in ipairs(DB.GetNpcRep(npc)) do
        local f = get(r.faction)
        f.mobs[#f.mobs + 1] = { id = npc, value = r.value, max = r.max, maxName = r.maxName, side = r.side }
        if r.value > f.gain then f.gain = r.value end
      end
    end
  end
  for qid, row in pairs(data.quests) do
    for fid, v in gmatch(row[17] or "", "(%d+):(%-?[%d%.]+)") do
      local f = get(tonumber(fid))
      f.quests[#f.quests + 1] = { id = qid, value = tonumber(v) }
    end
  end
  -- rewards: items that need a standing (Factions.lua RR, lowest standing first); itemRep[itemId]
  -- = the reward entry, for item pages. Then what vendor tooltips said (your visits, recorded; other
  -- players' shared visits, fromPeer) for items the bundled data has no requirement for.
  -- (an item the bundled data lists under two factions, a Forever faction's Alliance and Horde halves,
  -- is a reward of each; its page names the first)
  idx.itemRep = {}
  local listed = {}
  local function addReward(fid, item, rank, how)
    if not fid or not rank or listed[fid .. ":" .. item] or (how and idx.itemRep[item]) then return end
    listed[fid .. ":" .. item] = true
    local f = get(fid)
    local e = { id = item, faction = fid, factionName = f.name, rank = rank, rankName = DB.STANDING[rank + 1] or ("standing " .. rank) }
    if how == "own" then e.recorded = true elseif how == "peer" then e.fromPeer = true end
    f.rewards[#f.rewards + 1] = e
    idx.itemRep[item] = idx.itemRep[item] or e
  end
  local fids = {}
  for fid in pairs(data.repRewards or {}) do fids[#fids + 1] = fid end
  table.sort(fids) -- (the same first faction every time)
  for _, fid in ipairs(fids) do
    for item, rank in gmatch(data.repRewards[fid], "(%d+):(%d+)") do addReward(fid, tonumber(item), tonumber(rank)) end
  end
  local r = rec()
  for item, q in pairs(r and r.RepRequirements and r.RepRequirements() or {}) do addReward(q.faction, item, q.rank, "own") end
  if useCommunity() then
    for item, byNpc in pairs(peerIndex().vend) do
      for _, pv in pairs(byNpc) do
        if type(pv.q) == "table" then addReward(pv.q[1], item, pv.q[2], "peer") break end
      end
    end
  end
  local function byValue(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.id < b.id
  end
  local function byRank(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.id < b.id
  end
  for _, f in ipairs(idx.list) do
    table.sort(f.mobs, byValue)
    table.sort(f.quests, byValue)
    table.sort(f.rewards, byRank)
  end
  table.sort(idx.list, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.id < b.id end)
  factionIdx = idx
  return idx
end
-- A kill's reputation as text: "+5 Timbermaw Hold", then where it stops ("up to Honored": you
-- gain while you are at that standing or below), or "capped" when your standing is past it.
-- `standing`: yours (DB.FactionStanding), or nil. Returns left, right, capped.
function DB.RepText(r, standing)
  local left = (r.value > 0 and "+" or "") .. r.value .. " " .. r.name
  if r.value <= 0 or not r.max then return left, "", false end
  if standing and standing > r.max then return left, "capped (" .. r.maxName .. ")", true end
  return left, "up to " .. r.maxName, false
end

-- Whether a reputation row applies to your side (TeamDependent rows: one faction per side).
-- `side`: 1 Alliance, 2 Horde, nil unknown (everything applies).
function DB.RepAppliesTo(r, side) return not r.side or not side or r.side == side end

function DB.GetFactions() return factionIndex().list end
function DB.GetFaction(id) return id and factionIndex().byId[id] or nil end
-- The index again after a vendor tooltip told us a new reputation need (Recorder.RecordMerchant)
-- or other players' data changed (DB.InvalidatePeers)
function DB.InvalidateFactions() factionIdx = nil end
-- A faction's id by its name as the client shows it ("Barkskin Burrow"), case ignored, or nil
local factionByName
function DB.FactionIdByName(name)
  if type(name) ~= "string" then return nil end
  if not factionByName then
    factionByName = {}
    for fid, n in pairs(data.factions) do factionByName[string.lower(n)] = fid end
  end
  return factionByName[string.lower(name)]
end
-- The standing an item needs: { faction, factionName, rank (0 Hated .. 7 Exalted), rankName,
-- recorded = from your own vendor visit, fromPeer = from another player's }, or nil
function DB.GetItemRep(itemId) return itemId and factionIndex().itemRep[itemId] or nil end
-- A faction's reputation rewards: { { id = itemId, rank, rankName, faction, factionName }, ... }
-- lowest standing first (shared list: don't modify)
function DB.GetFactionRewards(fid)
  local f = DB.GetFaction(fid)
  return f and f.rewards or {}
end

-- Your standing with a faction (1 Hated .. 8 Exalted) and, when the client says, how far into it
-- (cur / max), or nil when the client doesn't know the faction (or the values are secret)
function DB.FactionStanding(fid)
  local function plain(v) if secret(v) then return nil end return v end
  if C_Reputation and C_Reputation.GetFactionDataByID then
    local ok, d = pcall(C_Reputation.GetFactionDataByID, fid)
    if ok and type(d) == "table" then
      local r = plain(d.reaction)
      if type(r) == "number" and r > 0 then
        local lo, hi, cur = plain(d.currentReactionThreshold), plain(d.nextReactionThreshold), plain(d.currentStanding)
        if type(lo) == "number" and type(hi) == "number" and type(cur) == "number" and hi > lo then return r, cur - lo, hi - lo end
        return r
      end
    end
  end
  if GetFactionInfoByID then
    local ok, _, _, r, lo, hi, cur = pcall(GetFactionInfoByID, fid)
    r = ok and plain(r) or nil
    if type(r) == "number" and r > 0 then
      lo, hi, cur = plain(lo), plain(hi), plain(cur)
      if type(lo) == "number" and type(hi) == "number" and type(cur) == "number" and hi > lo then return r, cur - lo, hi - lo end
      return r
    end
  end
  return nil
end

function DB.Stats()
  local m = data.meta or {}
  return m.counts or {}, m
end

-- What the "+N" left out of a source list means (tools/build.mjs keeps the top rows and everything
-- at or above a chance, up to a row limit). `shown` = rows listed: at the limit, rows above that
-- chance may be left out too, so say which rule cut them. "" when nothing was left out.
function DB.UnlistedNote(more, shown)
  if not more or more <= 0 then return "" end
  local p = data.meta and data.meta.pruning or {}
  local cap = tonumber(p.maxSources) or 0 -- 0: no row limit (the default since loot pools)
  if cap > 0 and shown and shown >= cap then
    return string.format("+%d more not listed: only the %d most likely are kept", more, cap)
  end
  local min = tonumber(p.minChance) or 0.05
  return string.format("+%d more under %s%% not listed", more, (string.format("%.2f", min):gsub("0+$", ""):gsub("%.$", "")))
end

---------------------------------------------------------------- memory
-- The decode caches fill as lookups run and never shrink on their own (a long session can decode
-- most NPCs' spawn points and many items' sources). Everything in them is derived from the data,
-- so emptying them only costs decoding again. The window does it a while after it closes
-- (UI/Window.lua); /woogle mem reports them. Lists already handed out stay valid (new lookups
-- get new copies). The indexes (zones, chains, search) are kept: rebuilding them costs more.
function DB.ClearCaches()
  sourceCache, spawnCache, countedCache, vendorCache = {}, {}, {}, {}
  poolCache, poolSourceCache, poolPerKill = {}, {}, {}
  npcSortKeys, npcRepCache = {}, {}
  questZones, entityZones = { ["end"] = {}, objective = {} }, nil
  zoneDropCache = {}
end

-- The indexes too (zones, quest chains and objectives, objects, spells, factions, trainer lists,
-- vendor and loot sets, other players' data): each is built again on first use, as at login.
-- The window does it a few minutes after it closes (UI.ReleaseLater), with the caches.
function DB.ReleaseIndexes()
  DB.ClearCaches()
  zoneIdx, chainIndex, objectiveIndex, objectList, spellList, spellQuests = nil, nil, nil, nil, nil, nil
  factionIdx, npcsByTrainerList, vendorSet, lootObjects, deMembers, peerIdx = nil, nil, nil, nil, nil, nil
  setOfItem, eventList, eventMembers, serviceNpcs = nil, nil, nil, nil
end

-- The indexes a search of everything reads (Search.Prepare): built yet? And the missing ones, each
-- its own step (DB.Pause between them, and inside the zone index, the one that takes long).
function DB.SearchIndexesReady()
  return (objectList and spellList and factionIdx and chainIndex and zoneIdx) ~= nil
end
function DB.BuildSearchIndexes()
  for _, get in ipairs({ DB.GetSpells, DB.GetObjects, DB.GetFactions, DB.GetZones }) do DB.Pause(true) get() end
  DB.Pause(true)
  if not chainIndex then buildChainIndex() end
end

local function countKeys(t)
  if type(t) ~= "table" then return nil end
  local n = 0
  for _ in pairs(t) do n = n + 1 end
  return n
end
-- For /woogle mem: { { name, entries }, ... } for the caches, and for the indexes (entries nil:
-- not built yet)
function DB.MemoryStats()
  local caches = {
    { "spawns", countKeys(spawnCache) }, { "drop sources", countKeys(sourceCache) },
    { "containers & disenchant", countKeys(countedCache) }, { "vendors", countKeys(vendorCache) },
    { "loot pools", countKeys(poolCache) }, { "world-drop sources", countKeys(poolSourceCache) },
    { "NPC sort keys", countKeys(npcSortKeys) }, { "kill reputation", countKeys(npcRepCache) },
    { "zone drops", countKeys(zoneDropCache) },
    { "quest zones", countKeys(questZones["end"]) + countKeys(questZones.objective) },
  }
  local indexes = {
    { "zones", zoneIdx and #zoneIdx.list }, { "NPC and object zones", entityZones and countKeys(entityZones.n) },
    { "quest chains", chainIndex and countKeys(chainIndex.after) },
    { "quest objectives", objectiveIndex and (countKeys(objectiveIndex.npc) + countKeys(objectiveIndex.object)) },
    { "objects", objectList and #objectList.list }, { "spells", spellList and #spellList.list },
    { "factions", factionIdx and #factionIdx.list }, { "trainer lists", countKeys(npcsByTrainerList) },
    { "other players' items", peerIdx and countKeys(peerIdx.itemNames) },
    { "item sets", setOfItem and countKeys(setOfItem) }, { "world events", eventList and #eventList },
    { "event members", eventMembers and countKeys(eventMembers) }, { "NPC services", serviceNpcs and countKeys(serviceNpcs) },
  }
  return caches, indexes
end

---------------------------------------------------------------- where to get an item, in short
-- A few lines saying where an item comes from, best first (recipe tooltips: where to get the
-- pattern): vendors (limited stock says so), the most likely drops, a world drop, quest rewards,
-- objects and containers. At most `max` lines (default 4), the last one "and N more" when cut.
local function shortChance(c)
  if not c or c < 0 then return "?" end
  if c >= 10 then return string.format("%d%%", floor(c + 0.5)) end
  if c >= 1 then return (string.format("%.1f%%", c):gsub("%.0%%", "%%")) end
  return (string.format("%.2f%%", c):gsub("0+%%$", "%%"))
end
function DB.ItemSourceLines(itemId, max)
  max = max or 4
  local it = DB.GetItem(itemId)
  if not it then return {} end
  local lines, more = {}, 0
  local function add(text) if #lines < max then lines[#lines + 1] = text else more = more + 1 end end
  local function where(npcId)
    local n = DB.GetNpc(npcId)
    local loc = n and DB.DescribeLocation(n) or ""
    return (n and n.name or ("NPC " .. npcId)) .. (loc ~= "" and (" (" .. loc .. ")") or "")
  end
  if it.hasVendors then
    local vendors = DB.SortVendors(DB.GetVendors(itemId))
    for i, v in ipairs(vendors) do
      if i <= 2 then add("Sold by " .. where(v.id) .. (v.limited and ", limited stock" or "")) else more = more + 1 end
    end
  end
  if it.hasDrops then
    local drops = DB.SortSources(DB.GetSources(itemId, "drops") or {})
    for i, s in ipairs(drops) do
      if i <= 2 then add("Drops from " .. where(s.id) .. " " .. shortChance(s.chance)) else more = more + 1 end
    end
  end
  if it.hasPool then add("World drop: many mobs, a small chance each") end
  for _, q in ipairs(DB.QuestsForItem(itemId)) do
    if q.rel == "reward" or q.rel == "choice" then
      local row = data.quests[q.id]
      add("Reward from " .. (row and row[1] or ("quest " .. q.id)))
    end
  end
  if it.hasObjects then
    for i, s in ipairs(DB.GetSources(itemId, "objs") or {}) do
      if i <= 1 then add("Found in " .. (DB.GetObject(s.id).name or "an object") .. " " .. shortChance(s.chance)) else more = more + 1 end
    end
  end
  if it.hasFoundIn then
    for i, s in ipairs((DB.GetFoundIn(itemId))) do
      local c = DB.GetItem(s.id)
      if i <= 1 then add("Inside " .. (c and c.name or ("item " .. s.id))) else more = more + 1 end
    end
  end
  if more > 0 then lines[#lines + 1] = "and " .. more .. " more" end
  return lines
end
