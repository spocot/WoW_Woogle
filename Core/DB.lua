-- Decoders over the compact generated tables. Everything returned here is a fresh table.
local _, ns = ...
local data = ns.data
local DB = {}
ns.DB = DB

local tonumber, strsplit, gmatch, floor = tonumber, strsplit, string.gmatch, math.floor

DB.RANK = { [0] = "", [1] = "Elite", [2] = "Rare Elite", [3] = "Boss", [4] = "Rare" }
DB.KIND = { drops = 7, objs = 8, skin = 9, pick = 10 } -- source kinds; recipe usage is DB.GetUsedIn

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
    else
      local n = token:match("^%+(%d+)$")
      if n then more = tonumber(n) end
    end
  end
  sourceCache[str] = { list, more }
  return list, more
end

-- Parse "uiMap:x,y|x,y;uiMap:...;i<areaId>" into spawns={[uiMap]={{x,y},...}}, instances={areaId,...}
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
        local list = {}
        for x, y in gmatch(pts, "([%d%.]+),([%d%.]+)") do
          list[#list + 1] = { tonumber(x), tonumber(y) }
        end
        spawns[tonumber(uiMap)] = list
      end
    end
  end
  spawnCache[str] = { spawns, instances }
  return spawns, instances
end

local function rec() return ns.Recorder and ns.Recorder.IsReady() and ns.Recorder or nil end
local function recHas(id, kind) local r = rec() return r ~= nil and r.HasSources(id, kind) end

function DB.GetItem(id)
  local row = data.items[id]
  if not row then
    -- an item only the loot recorder knows (e.g. a Forever item hidden when the data was built)
    local r = rec()
    local ri = r and r.GetItem(id)
    if not ri then return nil end
    return { id = id, name = ri[1], quality = ri[2] or 1, itemLevel = 0, requiredLevel = 0, recordedOnly = true,
             hasDrops = recHas(id, "drops"), hasObjects = recHas(id, "objs"), hasSkinning = recHas(id, "skin"), hasPickpocket = recHas(id, "pick") }
  end
  return { id = id, name = row[1], quality = row[2], class = row[3], subclass = row[4], itemLevel = row[5], requiredLevel = row[6],
           hasDrops = row[7] ~= nil or recHas(id, "drops"), hasObjects = row[8] ~= nil or recHas(id, "objs"),
           hasSkinning = row[9] ~= nil or recHas(id, "skin"), hasPickpocket = row[10] ~= nil or recHas(id, "pick"),
           hasUsedIn = row[11] ~= nil, hasCreatedBy = row[12] ~= nil }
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

-- kind: "drops" | "objs" | "skin" | "pick"
-- Entries: { id, chance, quest, wowhead, classicChance, seen, looted, fromRecord, recordedOnly }.
-- chance is your own rate once a source has MIN_SAMPLES looted corpses (or when there is no
-- bundled rate), otherwise the bundled Classic rate.
function DB.GetSources(id, kind)
  kind = kind or "drops"
  local row = data.items[id]
  local static, more = nil, 0
  if row then static, more = decodeSources(row[DB.KIND[kind]]) end
  local r = rec()
  local recorded = r and r.GetSources(id, kind)
  if not recorded then return static, more end
  -- merge into a fresh list (the decoded static list is cached and must not be modified)
  local out, byId = {}, {}
  for i, s in ipairs(static or {}) do
    local e = { id = s.id, chance = s.chance, quest = s.quest, wowhead = s.wowhead, classicChance = s.chance }
    out[i] = e
    byId[s.id] = e
  end
  local minSamples = r.MIN_SAMPLES
  for _, rs in ipairs(recorded) do
    local e = byId[rs.id]
    if not e then
      e = { id = rs.id, recordedOnly = true }
      out[#out + 1] = e
    end
    e.seen, e.looted = rs.seen, rs.looted
    if e.recordedOnly or rs.looted >= minSamples then
      e.chance = rs.looted > 0 and (rs.seen / rs.looted * 100) or 0
      e.fromRecord = true
    end
  end
  table.sort(out, function(a, b) if a.chance ~= b.chance then return a.chance > b.chance end return a.id < b.id end)
  return out, more
end

-- Spawn points the recorder saw, in the same shape as bundled spawns.
local function recordedSpawns(id, isObject)
  local r = rec()
  local byMap = r and r.GetPositions(id, isObject)
  if not byMap or not next(byMap) then return nil end
  local spawns = {}
  for uiMap, pts in pairs(byMap) do spawns[uiMap] = pts end
  return spawns
end

function DB.GetNpc(id)
  local row = data.npcs[id]
  if not row then
    local r = rec()
    local named = r and r.GetNpcName(id)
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
           friendlyAlliance = flags % 2 == 1, friendlyHorde = math.floor(flags / 2) % 2 == 1, hasNpcFunction = math.floor(flags / 4) % 2 == 1 }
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

-- Copy of a drop-source list with farmable NPCs first, then by chance.
function DB.SortSources(list)
  local out = {}
  for i = 1, #list do
    local s = list[i]
    local npc = DB.GetNpc(s.id)
    local located = npc ~= nil and ((npc.spawns ~= nil and next(npc.spawns) ~= nil) or (npc.instances ~= nil and #npc.instances > 0))
    out[i] = { id = s.id, chance = s.chance, quest = s.quest, wowhead = s.wowhead, farmable = DB.IsFarmable(npc), located = located,
               classicChance = s.classicChance, seen = s.seen, looted = s.looted, fromRecord = s.fromRecord, recordedOnly = s.recordedOnly }
  end
  -- farmable and located first, then by chance
  table.sort(out, function(a, b)
    if a.farmable ~= b.farmable then return a.farmable end
    if a.located ~= b.located then return a.located end
    if a.chance ~= b.chance then return a.chance > b.chance end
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
  return { id = id, name = row[1], spawns = spawns, recordedSpawns = recordedOnlySpawns, instances = instances }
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

-- Human-readable "where" for an NPC: the zone with the most spawn points, or the instance.
function DB.DescribeLocation(entity)
  if not entity then return "" end
  local bestMap, bestCount = nil, 0
  if entity.spawns then
    for uiMap, pts in pairs(entity.spawns) do
      if #pts > bestCount then bestMap, bestCount = uiMap, #pts end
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

function DB.Stats()
  local m = data.meta or {}
  return m.counts or {}, m
end
