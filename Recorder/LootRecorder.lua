-- Records what the player loots, from which mob or object, and where.
-- Counts are per looted corpse/object: rate = corpses that held the item / corpses looted.
-- Stored account-wide in DropperDB.rec; merged into lookups by Core/DB.lua.
local ADDON, ns = ...
local Recorder = {}
ns.Recorder = Recorder

Recorder.MIN_SAMPLES = 10   -- corpses before your own rate replaces the Classic rate
local MAX_POINTS = 40       -- recorded positions kept per NPC/object per map
local POINT_SPACING = 1.0   -- percent of map; closer points are treated as the same spot
local SEEN_LIMIT = 1000     -- GUIDs remembered this session (skinning / reopen detection)
local KINDS = { "drops", "skin", "pick", "objs" }

local rec            -- DropperDB.rec
local index          -- index[kind][itemId] = { [sourceId] = true }
local seen = {}      -- seen[guid] = { drops = {items}, skin = {items}, pick = {items}, objs = {items} }
local seenCount = 0

---------------------------------------------------------------- helpers
local function plain(v)
  if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
  return v
end

local function safe(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f = pcall(fn, ...)
  if not ok then return nil end
  return plain(a), plain(b), plain(c), plain(d), plain(e), plain(f)
end

-- "Creature-0-1-2-3-<npcId>-<spawn>" -> "npc", id ; "GameObject-..." -> "obj", id
function Recorder.ParseGUID(guid)
  guid = plain(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  id = tonumber(id)
  if not id then return nil end
  if kind == "Creature" or kind == "Vehicle" then return "npc", id end
  if kind == "GameObject" then return "obj", id end
  return nil
end

local function rebuildIndex()
  index = {}
  for _, kind in ipairs(KINDS) do
    index[kind] = {}
    for srcId, src in pairs(rec[kind]) do
      for itemId in pairs(src.i) do
        local t = index[kind][itemId]
        if not t then t = {}; index[kind][itemId] = t end
        t[srcId] = true
      end
    end
  end
end

function Recorder.Init(saved)
  saved.rec = saved.rec or {}
  rec = saved.rec
  rec.v = rec.v or 1
  if rec.enabled == nil then rec.enabled = true end
  for _, kind in ipairs(KINDS) do rec[kind] = rec[kind] or {} end
  rec.pos = rec.pos or {}      -- [npcId] = { [uiMap] = { {x, y}, ... } }
  rec.opos = rec.opos or {}    -- [objectId] = same
  rec.names = rec.names or {}  -- [npcId] = { name, minLevel, maxLevel } (only NPCs not in bundled data)
  rec.items = rec.items or {}  -- [itemId] = { name, quality } (only items not in bundled data)
  rec.corpses = rec.corpses or 0
  seen, seenCount = {}, 0
  rebuildIndex()
end

function Recorder.IsReady() return rec ~= nil end
function Recorder.IsEnabled() return rec ~= nil and rec.enabled end
function Recorder.SetEnabled(on) if rec then rec.enabled = on and true or false end end

local function addPoint(store, id, pos)
  if not pos or not pos.uiMap or not pos.x then return end
  local byMap = store[id]
  if not byMap then byMap = {}; store[id] = byMap end
  local pts = byMap[pos.uiMap]
  if not pts then pts = {}; byMap[pos.uiMap] = pts end
  if #pts >= MAX_POINTS then return end
  for i = 1, #pts do
    if math.abs(pts[i][1] - pos.x) < POINT_SPACING and math.abs(pts[i][2] - pos.y) < POINT_SPACING then return end
  end
  pts[#pts + 1] = { math.floor(pos.x * 10 + 0.5) / 10, math.floor(pos.y * 10 + 0.5) / 10 }
end

---------------------------------------------------------------- core (pure; testable without the client)
-- snapshot = {
--   slots = { { itemId = n|nil, name =, quality =, sources = { { guid =, qty = }, ... } }, ... },
--   pickpocket = bool, pos = { uiMap =, x =, y = } | nil }
-- Money slots have itemId nil; they still count the corpse as looted.
function Recorder.Record(snapshot)
  if not rec or not rec.enabled then return 0 end
  -- group slots by source GUID: guid -> { items = { [itemId] = qty }, kind, id }
  local bySource = {}
  for _, slot in ipairs(snapshot.slots or {}) do
    for _, src in ipairs(slot.sources or {}) do
      local kind, id = Recorder.ParseGUID(src.guid)
      if kind then
        local g = bySource[src.guid]
        if not g then g = { kind = kind, id = id, items = {} }; bySource[src.guid] = g end
        if slot.itemId then
          g.items[slot.itemId] = (g.items[slot.itemId] or 0) + (src.qty or 1)
          if slot.name and not (ns.data and ns.data.items[slot.itemId]) and not rec.items[slot.itemId] then
            rec.items[slot.itemId] = { slot.name, slot.quality or 1 }
            if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
          end
        end
      end
    end
  end

  local recorded = 0
  for guid, g in pairs(bySource) do
    local s = seen[guid]
    if not s then
      s = {}
      seen[guid] = s
      seenCount = seenCount + 1
      if seenCount > SEEN_LIMIT then seen, seenCount = { [guid] = s }, 1 end
    end
    -- classify this opening
    local bucket
    if g.kind == "obj" then
      bucket = "objs"
    elseif snapshot.pickpocket then
      bucket = "pick"
    elseif s.drops then
      -- corpse already looted: a reopen if nothing new, otherwise skinning/gathering on the corpse
      local new = false
      for itemId in pairs(g.items) do if not s.drops[itemId] then new = true break end end
      bucket = new and "skin" or nil
    else
      bucket = "drops"
    end
    if bucket then
      local store = rec[bucket]
      local src = store[g.id]
      if not src then src = { n = 0, i = {} }; store[g.id] = src end
      local items = s[bucket]
      if not items then
        items = {}
        s[bucket] = items
        src.n = src.n + 1
        src.t = time and time() or 0
        if bucket == "drops" then rec.corpses = rec.corpses + 1 end
        if bucket == "drops" then addPoint(rec.pos, g.id, snapshot.pos)
        elseif bucket == "objs" then addPoint(rec.opos, g.id, snapshot.pos) end
      end
      for itemId, qty in pairs(g.items) do
        if not items[itemId] then
          items[itemId] = true
          local it = src.i[itemId]
          if not it then it = { 0, 0 }; src.i[itemId] = it end
          it[1] = it[1] + 1
          it[2] = it[2] + qty
          local idx = index[bucket][itemId]
          if not idx then idx = {}; index[bucket][itemId] = idx end
          idx[g.id] = true
          recorded = recorded + 1
        end
      end
    end
  end
  return recorded
end

-- Remember names/levels of NPCs that the bundled data doesn't know (Forever-new mobs).
function Recorder.NoteNpc(npcId, name, level)
  if not rec or not npcId or type(name) ~= "string" or name == "" then return end
  if ns.data and ns.data.npcs[npcId] then return end
  local e = rec.names[npcId]
  if not e then rec.names[npcId] = { name, level or 0, level or 0 } return end
  e[1] = name
  if level and level > 0 then
    if e[2] == 0 or level < e[2] then e[2] = level end
    if level > e[3] then e[3] = level end
  end
end

---------------------------------------------------------------- queries (used by Core/DB.lua)
-- { { id = sourceId, seen = corpsesWithItem, looted = corpsesLooted, qty = totalQuantity }, ... }
function Recorder.GetSources(itemId, kind)
  if not rec then return nil end
  local idx = index[kind] and index[kind][itemId]
  if not idx then return nil end
  local out = {}
  for srcId in pairs(idx) do
    local src = rec[kind][srcId]
    local it = src and src.i[itemId]
    if it then out[#out + 1] = { id = srcId, seen = it[1], qty = it[2], looted = src.n } end
  end
  return out
end

function Recorder.HasSources(itemId, kind)
  return rec ~= nil and index[kind] ~= nil and index[kind][itemId] ~= nil
end

-- Every mob and object with recorded loot:
-- { { kind = "npc"|"obj", id =, looted = corpses/opens, skinned =, picked =, items = distinct items }, ... }
function Recorder.ListSources()
  local out = {}
  if not rec then return out end
  local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
  local npcs = {}
  for _, bucket in ipairs({ "drops", "skin", "pick" }) do
    for id, src in pairs(rec[bucket]) do
      local e = npcs[id]
      if not e then e = { kind = "npc", id = id, looted = 0, skinned = 0, picked = 0, items = 0 }; npcs[id] = e; out[#out + 1] = e end
      if bucket == "drops" then e.looted = src.n elseif bucket == "skin" then e.skinned = src.n else e.picked = src.n end
      e.items = e.items + count(src.i)
    end
  end
  for id, src in pairs(rec.objs) do
    out[#out + 1] = { kind = "obj", id = id, looted = src.n, skinned = 0, picked = 0, items = count(src.i) }
  end
  return out
end

-- Items recorded from one source: { { itemId =, seen =, qty =, looted = }, ... }
function Recorder.GetSourceItems(bucket, id)
  local src = rec and rec[bucket] and rec[bucket][id]
  if not src then return nil end
  local out = {}
  for itemId, it in pairs(src.i) do out[#out + 1] = { itemId = itemId, seen = it[1], qty = it[2], looted = src.n } end
  return out
end

function Recorder.HasSourceData(bucket, id)
  return rec ~= nil and rec[bucket] ~= nil and rec[bucket][id] ~= nil
end

function Recorder.GetItem(itemId) return rec and rec.items[itemId] end
function Recorder.GetNpcName(npcId) return rec and rec.names[npcId] end
function Recorder.GetPositions(id, isObject)
  if not rec then return nil end
  return (isObject and rec.opos or rec.pos)[id]
end
function Recorder.GetLooted(kind, sourceId)
  local src = rec and rec[kind] and rec[kind][sourceId]
  return src and src.n or 0
end
function Recorder.AllItems() return rec and rec.items or {} end

function Recorder.Stats()
  if not rec then return {} end
  local s = { corpses = rec.corpses, enabled = rec.enabled, npcs = 0, objects = 0, items = 0, newNpcs = 0, newItems = 0 }
  for _ in pairs(rec.drops) do s.npcs = s.npcs + 1 end
  for _ in pairs(rec.objs) do s.objects = s.objects + 1 end
  local items = {}
  for _, kind in ipairs(KINDS) do for itemId in pairs(index[kind]) do items[itemId] = true end end
  for _ in pairs(items) do s.items = s.items + 1 end
  for _ in pairs(rec.names) do s.newNpcs = s.newNpcs + 1 end
  for _ in pairs(rec.items) do s.newItems = s.newItems + 1 end
  return s
end

function Recorder.Reset()
  if not rec then return end
  for _, kind in ipairs(KINDS) do rec[kind] = {} end
  rec.pos, rec.opos, rec.names, rec.items, rec.corpses = {}, {}, {}, {}, 0
  seen, seenCount = {}, 0
  rebuildIndex()
  if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
end

---------------------------------------------------------------- client wiring
if not CreateFrame then return end -- headless test VM

local PICKPOCKET_ID = 921
local pickpocketName
local lastPickpocket = 0

local function playerPos()
  local uiMap = safe(C_Map and C_Map.GetBestMapForUnit, "player")
  if not uiMap then return nil end
  local ok, pos = pcall(C_Map.GetPlayerMapPosition, uiMap, "player")
  if not ok or not pos or plain(pos) == nil then return nil end
  local ok2, x, y = pcall(pos.GetXY, pos)
  x, y = plain(x), plain(y)
  if not ok2 or type(x) ~= "number" or type(y) ~= "number" or (x == 0 and y == 0) then return nil end
  return { uiMap = uiMap, x = x * 100, y = y * 100 }
end

local function snapshotLoot()
  local n = safe(GetNumLootItems)
  if type(n) ~= "number" or n == 0 then return nil end
  local snap = { slots = {}, pickpocket = (GetTime() - lastPickpocket) < 3, pos = playerPos() }
  for slot = 1, n do
    local s = { sources = {} }
    local link = safe(GetLootSlotLink, slot)
    if type(link) == "string" then s.itemId = tonumber(link:match("item:(%d+)")) end
    local _, name, qty, _, quality = safe(GetLootSlotInfo, slot)
    s.name, s.quality = name, quality
    -- area loot can list many corpses for one slot: guid1, qty1, guid2, qty2, ...
    local res = { pcall(GetLootSourceInfo, slot) }
    if res[1] then
      for i = 2, #res, 2 do
        local guid = plain(res[i])
        if type(guid) == "string" then s.sources[#s.sources + 1] = { guid = guid, qty = tonumber(plain(res[i + 1])) or qty or 1 } end
      end
    end
    snap.slots[#snap.slots + 1] = s
  end
  return snap
end

local function noteUnit(unit)
  if not rec then return end
  local guid = safe(UnitGUID, unit)
  local kind, id = Recorder.ParseGUID(guid)
  if kind ~= "npc" then return end
  local name = safe(UnitName, unit)
  local level = safe(UnitLevel, unit)
  Recorder.NoteNpc(id, name, type(level) == "number" and level or nil)
end

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
if f.RegisterUnitEvent then f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player") end
f:SetScript("OnEvent", function(_, event, arg1, _, arg3)
  if event == "ADDON_LOADED" then
    if arg1 == ADDON then
      DropperDB = DropperDB or {}
      Recorder.Init(DropperDB)
      pickpocketName = safe(C_Spell and C_Spell.GetSpellName, PICKPOCKET_ID)
    end
  elseif event == "LOOT_READY" then
    if not Recorder.IsEnabled() then return end
    if safe(IsFishingLoot) then return end
    local snap = snapshotLoot()
    if snap then pcall(Recorder.Record, snap) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local spellId = plain(arg3)
    if spellId == PICKPOCKET_ID or (pickpocketName and safe(C_Spell and C_Spell.GetSpellName, spellId) == pickpocketName) then
      lastPickpocket = GetTime()
    end
  elseif event == "PLAYER_TARGET_CHANGED" then
    noteUnit("target")
  elseif event == "UPDATE_MOUSEOVER_UNIT" then
    noteUnit("mouseover")
  elseif event == "NAME_PLATE_UNIT_ADDED" then
    if type(arg1) == "string" then noteUnit(arg1) end
  end
end)
