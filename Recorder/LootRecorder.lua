-- Records what the player loots, from which mob or object, and where; and what vendors sell.
-- Counts are per looted corpse/object: rate = corpses that held the item / corpses looted.
-- Stored account-wide in WoogleDB.rec; merged into lookups by Core/DB.lua.
local ADDON, ns = ...
local Recorder = {}
ns.Recorder = Recorder

Recorder.MIN_SAMPLES = 10   -- corpses before your own rate replaces the Classic rate
local MAX_POINTS = 40       -- recorded positions kept per NPC/object per map
local POINT_SPACING = 1.0   -- percent of map; closer points are treated as the same spot
local SEEN_LIMIT = 1000     -- GUIDs remembered this session (skinning / reopen detection)
local KINDS = { "drops", "skin", "pick", "objs", "fish" } -- fish is keyed by the zone map (uiMap), not a mob
local FISHING_BOBBER = 35591 -- the object fishing loot comes from

local rec            -- WoogleDB.rec
local index          -- index[kind][itemId] = { [sourceId] = true }; index.vend[itemId] = { [npcId] = true }
local seen = {}      -- seen[guid] = { drops = {items}, skin = {items}, pick = {items}, objs = {items} }
local seenCount = 0
local lastNoted = {}  -- [npcId] = when it was last written to rec.seen this session (seconds)
local questIndex     -- recorded quests by reward item, starter and ender; rebuilt lazily
local discountCache  -- [reaction] = price factor learned from your visits (0.9 = 10% off); rebuilt lazily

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
  index.vend = {}
  for npcId, v in pairs(rec.vend) do
    for itemId in pairs(v.i) do
      local t = index.vend[itemId]
      if not t then t = {}; index.vend[itemId] = t end
      t[npcId] = true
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
  -- [npcId] = { t = lastVisit, full = sawWholeInventory,
  --            i = { [itemId] = { p = pricePaid, s = stack, l = limited, c = cost, t = lastSeen,
  --                               r = your standing with the vendor (UnitReaction 1-8), w = "Character-Realm" } } }
  rec.vend = rec.vend or {}
  -- everything you have come across, when first and last (Recorder.See, packed by stamp()):
  -- n[npcId] (targeted, moused over, its nameplate shown), i[itemId] (looted, in your bags, on sale,
  -- a quest reward)
  rec.seen = rec.seen or {}
  rec.seen.n, rec.seen.i = rec.seen.n or {}, rec.seen.i or {}
  -- (the log's first day kept minutes, days * 1e8 + minutes: 12 digits)
  for _, t in pairs(rec.seen) do
    for id, v in pairs(t) do if v < 1e12 then t[id] = math.floor(v / 1e8) * 1e9 + v % 1e8 * 60 end end
  end
  -- quests as their givers showed them (Recorder.RecordQuest):
  -- [questId] = { n = name, l = level, z = uiMap, s = { "n:<npcId>" | "o:<objectId>", ... } (starts),
  --               e = the same (ends), r = "c:item:count;i:item:count" ("" none), m = copper,
  --               x = experience, xl = your level then (it falls once you are far above the quest), t = last seen }
  rec.quests = rec.quests or {}
  questIndex = nil
  seen, seenCount = {}, 0
  rebuildIndex()
  Recorder.version = (Recorder.version or 0) + 1
end

-- Goes up whenever something recorded changes (Core/MyData.lua keeps its lists until then)
Recorder.version = Recorder.version or 0
local function changed() Recorder.version = Recorder.version + 1 end

-- First and last time in one number, to keep the saved file small: days since 2020 * 1e9 + seconds
-- since 2020 (13 digits)
local EPOCH = 1577836800
local function stamp(old, t)
  local first = old and math.floor(old / 1e9) or math.floor((t - EPOCH) / 86400)
  return first * 1e9 + math.max(math.floor(t - EPOCH), old and old % 1e9 or 0)
end
local function lastOf(v) return v % 1e9 + EPOCH end
-- The oldest time on record for something from before there was a log (so "first seen" isn't today for a
-- mob you have looted for weeks), or nil
local function earliest(kind, id)
  local t
  local function at(x) if x and x > EPOCH and (not t or x < t) then t = x end end
  if kind == "n" then
    for _, bucket in ipairs({ "drops", "skin", "pick", "vend" }) do local s = rec[bucket][id] if s then at(s.t) end end
  else
    for _, bucket in ipairs(KINDS) do
      for src in pairs(index[bucket][id] or {}) do local it = rec[bucket][src] and rec[bucket][src].i[id] if it then at(it[3]) end end
    end
    for npc in pairs(index.vend[id] or {}) do local x = rec.vend[npc] and rec.vend[npc].i[id] if x then at(x.t) end end
  end
  return t
end
-- Is there any record of an item?
function Recorder.HasItem(id)
  if not rec then return false end
  if rec.seen.i[id] or index.vend[id] then return true end
  for _, bucket in ipairs(KINDS) do if index[bucket][id] then return true end end
  return false
end
-- You came across an NPC ("n") or an item ("i"). t: when (now). Returns true the first time.
function Recorder.See(kind, id, t)
  if not rec or not rec.enabled or not id then return false end
  if ns.Options and ns.Options.Get("recordSeen") == false then return false end
  t = t or (time and time()) or 0
  if t <= EPOCH then return false end
  local store = rec.seen[kind]
  local old = store[id]
  local before = not old and earliest(kind, id)
  local new = stamp(old or (before and stamp(nil, before)) or nil, t)
  if new ~= old then store[id] = new changed() end
  return old == nil and not before
end
-- When you first and last came across it (seconds; the first to the day), or nil
function Recorder.SeenAt(kind, id)
  local v = rec and rec.seen and rec.seen[kind][id]
  if not v then return nil end
  return math.floor(v / 1e9) * 86400 + EPOCH, lastOf(v)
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
--   pickpocket = bool, fishing = bool, time = GetTime() | nil, pos = { uiMap =, x =, y = } | nil }
-- Money slots have itemId nil; they still count the corpse as looted.
-- A catch counts once per zone map: rate = catches that held the item / catches there.
function Recorder.Record(snapshot)
  if not rec or not rec.enabled then return 0 end
  changed()
  -- fishing: every slot comes from one catch (the bobber), filed under the zone you fished in
  local fishing = snapshot.fishing
  if not fishing then
    for _, slot in ipairs(snapshot.slots or {}) do
      local kind, id = Recorder.ParseGUID(slot.sources and slot.sources[1] and slot.sources[1].guid)
      if kind == "obj" and id == FISHING_BOBBER then fishing = true break end
    end
  end
  if fishing then
    if ns.Options and ns.Options.Get("recordFishing") == false then return 0 end
    local uiMap = snapshot.pos and snapshot.pos.uiMap
    if not uiMap then return 0 end
    local key
    for _, slot in ipairs(snapshot.slots or {}) do
      if slot.sources and slot.sources[1] then key = slot.sources[1].guid break end
    end
    key = key or ("fish:" .. tostring(snapshot.time or (time and time()) or 0))
    local slots = {}
    for _, slot in ipairs(snapshot.slots or {}) do
      local qty = 0
      for _, src in ipairs(slot.sources or {}) do qty = qty + (src.qty or 1) end
      slots[#slots + 1] = { itemId = slot.itemId, name = slot.name, quality = slot.quality, sources = { { guid = key, qty = math.max(1, qty) } } }
    end
    snapshot = { slots = slots, fishUiMap = uiMap }
  end
  -- group slots by source GUID: guid -> { items = { [itemId] = qty }, kind, id }
  local bySource = {}
  for _, slot in ipairs(snapshot.slots or {}) do
    for _, src in ipairs(slot.sources or {}) do
      local kind, id = Recorder.ParseGUID(src.guid)
      if snapshot.fishUiMap then kind, id = "fish", snapshot.fishUiMap end
      if kind then
        local g = bySource[src.guid]
        if not g then g = { kind = kind, id = id, items = {} }; bySource[src.guid] = g end
        if kind == "npc" then Recorder.See("n", id) end
        if slot.itemId then
          Recorder.See("i", slot.itemId)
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
    if g.kind == "fish" then
      bucket = "fish"
    elseif g.kind == "obj" then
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
          it[3] = time and time() or 0 -- when you last got it (recorded since 0.13)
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

-- A tooltip line saying an item needs a reputation ("Requires Barkskin Burrow - Honored", the
-- client's ITEM_REQ_REPUTATION) -> faction name, standing (0 Hated .. 7 Exalted), or nil.
-- `fmt` is that format string, `labels` the standing names 1..8 (FACTION_STANDING_LABEL1..8).
function Recorder.ParseRepLine(text, fmt, labels)
  if type(text) ~= "string" or type(fmt) ~= "string" or type(labels) ~= "table" then return nil end
  local pat = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%d%$s", "(.+)"):gsub("%%s", "(.+)")
  local faction, standing = text:match("^" .. pat .. "$")
  if not faction then return nil end
  for i = 1, 8 do
    if labels[i] == standing then return faction, i - 1 end
  end
  return nil
end

-- An item the bundled data doesn't know: keep its name and quality
function Recorder.NoteItem(id, name, quality)
  if not rec or type(name) ~= "string" or name == "" or (ns.data and ns.data.items[id]) or rec.items[id] then return end
  rec.items[id] = { name, quality or 1 }
  changed()
  if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
end

-- A vendor's inventory as the merchant window showed it.
-- snap = { npcId =, name =, level =, full = bool (no merchant filter), pos = {uiMap, x, y} | nil,
--          reaction = your standing with the vendor (UnitReaction: 4 Neutral .. 8 Exalted) | nil, who = "Name-Realm" | nil,
--          items = { { itemId =, name =, quality =, price = copper paid, stack =, numAvailable = (-1 unlimited),
--                      cost = { { kind = "item"|"currency", id =, n =, name = }, ... } | nil,
--                      repFaction = factionId, repRank = 0 Hated .. 7 Exalted (the reputation it needs) | nil }, ... } }
-- Items accumulate across visits (sold-out limited items vanish from the window); returns new items.
function Recorder.RecordMerchant(snap)
  if not rec or not rec.enabled or not snap or not snap.npcId then return 0 end
  if ns.Options and ns.Options.Get("recordVendors") == false then return 0 end
  local now = time and time() or 0
  local v = rec.vend[snap.npcId]
  if not v then v = { i = {} }; rec.vend[snap.npcId] = v end
  v.t = now
  if snap.full then v.full = true end
  discountCache = nil
  changed()
  Recorder.See("n", snap.npcId)
  Recorder.NoteNpc(snap.npcId, snap.name, snap.level)
  addPoint(rec.pos, snap.npcId, snap.pos)
  local added = 0
  for _, it in ipairs(snap.items or {}) do
    local id = it.itemId
    if id then
      Recorder.See("i", id)
      local e = v.i[id]
      if not e then e = {}; v.i[id] = e; added = added + 1 end
      e.p, e.s, e.t = it.price or 0, (it.stack and it.stack > 1) and it.stack or nil, now
      e.r, e.w = snap.reaction, snap.who
      e.l = (it.numAvailable ~= nil and it.numAvailable >= 0) or nil
      local cost
      for _, c in ipairs(it.cost or {}) do
        cost = cost or {}
        cost[#cost + 1] = { c.kind == "currency" and "c" or "i", c.id or 0, c.n or 1, c.name }
      end
      e.c = cost
      -- the reputation it needs, as the tooltip said (kept from an earlier visit when not said now)
      if it.repFaction and it.repRank then
        local q = e.q
        if not q or q[1] ~= it.repFaction or q[2] ~= it.repRank then
          e.q = { it.repFaction, it.repRank }
          if ns.DB and ns.DB.InvalidateFactions then ns.DB.InvalidateFactions() end
        end
      end
      local idx = index.vend[id]
      if not idx then idx = {}; index.vend[id] = idx end
      idx[snap.npcId] = true
      if it.name and not (ns.data and ns.data.items[id]) and not rec.items[id] then
        rec.items[id] = { it.name, it.quality or 1 }
        if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
      end
    end
  end
  return added
end

-- A quest as its giver or ender showed it: for quests new in Forever no open data has the rewards of
-- most of them, and the others show whether Forever changed something.
-- snap = { id =, name =, level = | nil, role = "start"|"end", source = "n:<npcId>"|"o:<objectId>" | nil,
--          npcName = , npcLevel = (an NPC's, for ones the data doesn't know), pos = {uiMap, x, y} | nil,
--          rewards = { { choice = bool, id =, n =, name =, quality = }, ... } | nil (not shown, or not loaded yet), money = copper | nil,
--          xp = experience | nil, playerLevel = yours | nil }
-- Returns true when something new was learned.
function Recorder.RecordQuest(snap)
  if not rec or not rec.enabled or not snap or type(snap.id) ~= "number" or snap.id <= 0 then return false end
  local row = ns.data and ns.data.quests[snap.id]
  local q, new = rec.quests[snap.id], false
  if not q then q = {} rec.quests[snap.id] = q new = true end
  q.t = time and time() or 0
  changed()
  if not row then -- the data has no name, level or place for it
    if type(snap.name) == "string" and snap.name ~= "" and q.n ~= snap.name then q.n, new = snap.name, true end
    if snap.level and snap.level > 0 then q.l = snap.level end
    if snap.role == "start" and snap.pos and not q.z then q.z = snap.pos.uiMap end
  end
  if snap.source then
    local key = snap.role == "end" and "e" or "s"
    local list, known = q[key] or {}, false
    for _, s in ipairs(list) do if s == snap.source then known = true end end
    if not known then list[#list + 1] = snap.source q[key], new = list, true end
    local kind, id = snap.source:match("^(%a):(%d+)$")
    id = tonumber(id)
    if kind == "n" then
      Recorder.NoteNpc(id, snap.npcName, snap.npcLevel)
      addPoint(rec.pos, id, snap.pos)
    elseif kind == "o" then addPoint(rec.opos, id, snap.pos) end
  end
  if snap.rewards then
    local parts = {}
    for _, r in ipairs(snap.rewards) do Recorder.See("i", r.id) Recorder.NoteItem(r.id, r.name, r.quality) end
    for _, r in ipairs(snap.rewards) do parts[#parts + 1] = (r.choice and "c:" or "i:") .. r.id .. ":" .. math.max(1, r.n or 1) end
    local str = table.concat(parts, ";")
    if q.r ~= str then q.r, new = str, true end
  end
  if snap.money and snap.money > 0 then q.m = snap.money end
  -- the most it was seen to give: a character far above its level is shown less
  if snap.xp and snap.xp > 0 and snap.xp > (q.x or 0) then q.x, q.xl, new = snap.xp, snap.playerLevel, true end
  if new then
    questIndex = nil
    if ns.DB and ns.DB.InvalidateQuests then ns.DB.InvalidateQuests() end
    if not row and ns.Search and ns.Search.InvalidateQuests then ns.Search.InvalidateQuests() end
  end
  return new
end
function Recorder.GetQuest(id) return rec and rec.quests and rec.quests[id] end
function Recorder.AllQuests() return rec and rec.quests or {} end
-- Recorded quests by what they give and who starts and ends them:
-- { items = { [itemId] = { questId, ... } }, starts = { ["n:5"] = { ... } }, ends = { ... } }
function Recorder.QuestIndex()
  if questIndex then return questIndex end
  questIndex = { items = {}, starts = {}, ends = {} }
  local function put(t, key, id) t[key] = t[key] or {} table.insert(t[key], id) end
  for id, q in pairs(rec and rec.quests or {}) do
    for item in (q.r or ""):gmatch("%a:(%d+):%d+") do put(questIndex.items, tonumber(item), id) end
    for _, s in ipairs(q.s or {}) do put(questIndex.starts, s, id) end
    for _, s in ipairs(q.e or {}) do put(questIndex.ends, s, id) end
  end
  for _, t in pairs(questIndex) do for _, l in pairs(t) do table.sort(l) end end
  return questIndex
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

-- Vendors you saw selling an item:
-- { { id = npcId, price =, stack =, limited =, cost = {...}|nil, seenAt =, full = }, ... }
local function costList(c)
  if not c then return nil end
  local out = {}
  for i, x in ipairs(c) do out[i] = { kind = x[1] == "c" and "currency" or "item", id = x[2], n = x[3], name = x[4] } end
  return out
end
function Recorder.GetVendorsOf(itemId)
  local idx = rec and index.vend[itemId]
  if not idx then return nil end
  local out = {}
  for npcId in pairs(idx) do
    local v = rec.vend[npcId]
    local e = v and v.i[itemId]
    if e then
      out[#out + 1] = { id = npcId, price = e.p, stack = e.s, limited = e.l == true, cost = costList(e.c), seenAt = e.t, full = v.full == true,
                        reaction = e.r, who = e.w }
    end
  end
  return out
end
function Recorder.HasVendorsOf(itemId) return rec ~= nil and index.vend[itemId] ~= nil end

-- Reputation needs seen at vendors: { [itemId] = { faction =, rank = 0..7, npc = vendor } }
function Recorder.RepRequirements()
  local out = {}
  for npcId, v in pairs(rec and rec.vend or {}) do
    for itemId, e in pairs(v.i) do
      if type(e.q) == "table" and e.q[1] and e.q[2] then out[itemId] = { faction = e.q[1], rank = e.q[2], npc = npcId } end
    end
  end
  return out
end

-- One vendor's recorded inventory:
-- { full =, seenAt =, items = { { itemId =, price =, stack =, limited =, cost = }, ... } } | nil
function Recorder.GetVendor(npcId)
  local v = rec and rec.vend[npcId]
  if not v then return nil end
  local items = {}
  for itemId, e in pairs(v.i) do
    items[#items + 1] = { itemId = itemId, price = e.p, stack = e.s, limited = e.l == true, cost = costList(e.c), seenAt = e.t,
                          reaction = e.r, who = e.w }
  end
  return { full = v.full == true, seenAt = v.t, items = items }
end
function Recorder.HasVendor(npcId) return rec ~= nil and rec.vend[npcId] ~= nil end

-- Reputation discounts learned from your own visits: at each standing, the most common ratio
-- of price paid to the bundled base price (needs 2 matching items). { [reaction] = factor }
function Recorder.Discounts()
  if discountCache then return discountCache end
  discountCache = {}
  local DB = ns.DB
  if not rec or not DB or not DB.MatchDiscount then return discountCache end
  local tally = {}
  for _, v in pairs(rec.vend) do
    for itemId, e in pairs(v.i) do
      local base = ns.data and ns.data.itemX and ns.data.itemX[17][itemId]
      if e.r and base and base > 0 and e.p then
        local k = DB.MatchDiscount(base, e.p)
        if k then
          local t = tally[e.r]
          if not t then t = {}; tally[e.r] = t end
          t[k] = (t[k] or 0) + 1
        end
      end
    end
  end
  for reaction, t in pairs(tally) do
    local best, bestN = nil, 1
    for k, n in pairs(t) do if n > bestN or (n == bestN and best and k < best) then best, bestN = k, n end end
    if best then discountCache[reaction] = best end
  end
  return discountCache
end
function Recorder.LearnedDiscount(reaction) return reaction and Recorder.Discounts()[reaction] or nil end
-- "unknown" (never visited, or only filtered views), "sells", or "missing" (whole inventory seen, item not in it)
function Recorder.VendorState(npcId, itemId)
  local v = rec and rec.vend[npcId]
  if not v then return "unknown" end
  if v.i[itemId] then return "sells" end
  return v.full and "missing" or "unknown"
end

function Recorder.HasSources(itemId, kind)
  return rec ~= nil and index[kind] ~= nil and index[kind][itemId] ~= nil
end

-- Every mob, object, vendor and fishing zone with recorded loot:
-- { { kind = "npc"|"obj"|"fish", id =, looted = corpses/opens/catches, skinned =, picked =, items = distinct items,
--     sells = vendor items, t = when last updated (0 = unknown) }, ... }
-- all: the NPCs you have only seen, too, and seen = when you last saw an NPC
function Recorder.ListSources(all)
  local out = {}
  if not rec then return out end
  local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
  local npcs = {}
  local function npc(id)
    local e = npcs[id]
    if not e then e = { kind = "npc", id = id, looted = 0, skinned = 0, picked = 0, items = 0, sells = 0, t = 0 }; npcs[id] = e; out[#out + 1] = e end
    return e
  end
  for _, bucket in ipairs({ "drops", "skin", "pick" }) do
    for id, src in pairs(rec[bucket]) do
      local e = npc(id)
      if bucket == "drops" then e.looted = src.n elseif bucket == "skin" then e.skinned = src.n else e.picked = src.n end
      e.items = e.items + count(src.i)
      e.t = math.max(e.t, src.t or 0)
    end
  end
  for id, v in pairs(rec.vend) do
    local e = npc(id)
    e.sells = count(v.i)
    e.t = math.max(e.t, v.t or 0)
  end
  if all then
    for id, v in pairs(rec.seen.n) do npc(id).seen = lastOf(v) end
    for id in pairs(rec.names) do npc(id) end -- (noted before there was a log: no time)
  end
  for id, src in pairs(rec.objs) do
    out[#out + 1] = { kind = "obj", id = id, looted = src.n, skinned = 0, picked = 0, items = count(src.i), sells = 0, t = src.t or 0 }
  end
  for uiMap, src in pairs(rec.fish) do
    out[#out + 1] = { kind = "fish", id = uiMap, looted = src.n, skinned = 0, picked = 0, items = count(src.i), sells = 0, t = src.t or 0 }
  end
  return out
end

-- Every item you have come across:
-- { { kind = "item", id =, got = times looted, places = sources it came from, sold = vendors seen selling it,
--     reward = quests seen giving it, t = last time from one of those (0 = none or unknown),
--     seen = last time you came across it at all, or nil }, ... }
function Recorder.ListItems()
  local out, byId = {}, {}
  if not rec then return out end
  local function item(id, t)
    local e = byId[id]
    if not e then e = { kind = "item", id = id, got = 0, places = 0, sold = 0, reward = 0, t = 0 } byId[id] = e out[#out + 1] = e end
    if t and t > e.t then e.t = t end
    return e
  end
  for _, bucket in ipairs(KINDS) do
    for _, src in pairs(rec[bucket]) do
      for id, it in pairs(src.i) do
        local e = item(id, it[3])
        e.got, e.places = e.got + it[1], e.places + 1
      end
    end
  end
  for _, v in pairs(rec.vend) do
    for id, x in pairs(v.i) do local e = item(id, x.t) e.sold = e.sold + 1 end
  end
  for _, q in pairs(rec.quests) do
    for id in (q.r or ""):gmatch("%a:(%d+):%d+") do local e = item(tonumber(id), q.t) e.reward = e.reward + 1 end
  end
  for id, v in pairs(rec.seen.i) do item(id).seen = lastOf(v) end
  for id in pairs(rec.items) do item(id) end
  return out
end
-- Where you got an item: { { kind = "npc"|"obj"|"fish", bucket = "drops"|"skin"|"pick"|"objs"|"fish", id =,
--   seen =, qty =, looted =, t = }, ... }
function Recorder.ItemSources(itemId)
  local out = {}
  for _, bucket in ipairs(KINDS) do
    for id in pairs(rec and index[bucket][itemId] or {}) do
      local src = rec[bucket][id]
      local it = src and src.i[itemId]
      if it then
        out[#out + 1] = { kind = bucket == "objs" and "obj" or bucket == "fish" and "fish" or "npc", bucket = bucket, id = id,
                          seen = it[1], qty = it[2], looted = src.n, t = it[3] or 0 }
      end
    end
  end
  return out
end

-- Delete one thing from the record: kind "npc" | "obj" | "fish" | "item" | "quest". An item goes from
-- every source's counts too (the corpses stay counted, so it reads as not dropped there).
function Recorder.Forget(kind, id)
  if not rec then return false end
  if kind == "npc" then
    for _, bucket in ipairs({ "drops", "skin", "pick" }) do
      if bucket == "drops" and rec.drops[id] then rec.corpses = math.max(0, rec.corpses - rec.drops[id].n) end
      rec[bucket][id] = nil
    end
    rec.vend[id], rec.names[id], rec.pos[id], rec.seen.n[id], lastNoted[id] = nil, nil, nil, nil, nil
  elseif kind == "obj" then rec.objs[id], rec.opos[id] = nil, nil
  elseif kind == "fish" then rec.fish[id] = nil
  elseif kind == "quest" then
    rec.quests[id], questIndex = nil, nil
    if ns.DB and ns.DB.InvalidateQuests then ns.DB.InvalidateQuests() end
    if ns.Search and ns.Search.InvalidateQuests then ns.Search.InvalidateQuests() end
  elseif kind == "item" then
    for _, bucket in ipairs(KINDS) do for _, src in pairs(rec[bucket]) do src.i[id] = nil end end
    for _, v in pairs(rec.vend) do v.i[id] = nil end
    rec.items[id], rec.seen.i[id] = nil, nil
  else return false end
  discountCache = nil
  rebuildIndex()
  changed()
  if ns.DB and ns.DB.InvalidateFactions then ns.DB.InvalidateFactions() end
  if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
  return true
end

-- When a source was last updated (looted, skinned, opened, caught or visited), 0 if unknown.
function Recorder.LastUpdated(kind, id)
  if not rec then return 0 end
  if kind == "fish" then return rec.fish[id] and rec.fish[id].t or 0 end
  if kind == "obj" then return rec.objs[id] and rec.objs[id].t or 0 end
  local t = 0
  for _, bucket in ipairs({ "drops", "skin", "pick" }) do local s = rec[bucket][id] if s then t = math.max(t, s.t or 0) end end
  local v = rec.vend[id]
  if v then t = math.max(t, v.t or 0) end
  return t
end

-- Items recorded from one source: { { itemId =, seen =, qty =, looted =, t = last got (nil before 0.13) }, ... }
function Recorder.GetSourceItems(bucket, id)
  local src = rec and rec[bucket] and rec[bucket][id]
  if not src then return nil end
  local out = {}
  for itemId, it in pairs(src.i) do out[#out + 1] = { itemId = itemId, seen = it[1], qty = it[2], looted = src.n, t = it[3] } end
  return out
end

function Recorder.HasSourceData(bucket, id)
  return rec ~= nil and rec[bucket] ~= nil and rec[bucket][id] ~= nil
end

function Recorder.GetItem(itemId) return rec and rec.items[itemId] end
function Recorder.GetNpcName(npcId) return rec and rec.names[npcId] end
function Recorder.AllNpcNames() return rec and rec.names or {} end -- [npcId] = { name, minLevel, maxLevel }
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
  local s = { corpses = rec.corpses, enabled = rec.enabled, npcs = 0, objects = 0, items = 0, newNpcs = 0, newItems = 0, vendors = 0, vendorItems = 0, quests = 0,
              catches = 0, fishingZones = 0 }
  for _, f in pairs(rec.fish) do s.fishingZones, s.catches = s.fishingZones + 1, s.catches + f.n end
  for _, v in pairs(rec.vend) do
    s.vendors = s.vendors + 1
    for _ in pairs(v.i) do s.vendorItems = s.vendorItems + 1 end
  end
  for _ in pairs(rec.drops) do s.npcs = s.npcs + 1 end
  for _ in pairs(rec.objs) do s.objects = s.objects + 1 end
  local items = {}
  for _, kind in ipairs(KINDS) do for itemId in pairs(index[kind]) do items[itemId] = true end end
  for _ in pairs(items) do s.items = s.items + 1 end
  for _ in pairs(rec.quests) do s.quests = s.quests + 1 end
  for _ in pairs(rec.names) do s.newNpcs = s.newNpcs + 1 end
  for _ in pairs(rec.items) do s.newItems = s.newItems + 1 end
  return s
end

function Recorder.Reset()
  if not rec then return end
  for _, kind in ipairs(KINDS) do rec[kind] = {} end
  rec.pos, rec.opos, rec.names, rec.items, rec.corpses, rec.vend = {}, {}, {}, {}, 0, {}
  rec.quests, questIndex = {}, nil
  rec.seen, lastNoted = { n = {}, i = {} }, {}
  seen, seenCount = {}, 0
  discountCache = nil
  rebuildIndex()
  changed()
  if ns.DB and ns.DB.InvalidateQuests then ns.DB.InvalidateQuests() end
  if ns.Search and ns.Search.InvalidateQuests then ns.Search.InvalidateQuests() end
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
  local snap = { slots = {}, pickpocket = (GetTime() - lastPickpocket) < 3, pos = playerPos(), time = GetTime(),
                 fishing = safe(IsFishingLoot) == true }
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
  -- nameplates come and go all the time, so one only counts again after five minutes; pointing at an
  -- NPC or targeting it always does
  local t, plate = GetTime(), unit:find("^nameplate") ~= nil
  if plate and lastNoted[id] and t - lastNoted[id] < 300 then return end
  lastNoted[id] = t
  Recorder.See("n", id)
  local name = safe(UnitName, unit)
  local level = safe(UnitLevel, unit)
  Recorder.NoteNpc(id, name, type(level) == "number" and level or nil)
  -- one the data doesn't know: about where (your own place, the first time on a map)
  if rec.enabled and not plate and rec.names[id] then
    local pos = playerPos()
    if pos and not (rec.pos[id] and rec.pos[id][pos.uiMap]) then addPoint(rec.pos, id, pos) end
  end
end

-- What is in your bags and on you: things you made, bought, traded for or were sent
local bagsPending = false
local bagKnown = {} -- [itemId] = true once noted this session
local function noteCarried()
  if not Recorder.IsEnabled() then return end
  local function note(id)
    if type(id) ~= "number" or bagKnown[id] then return end
    bagKnown[id] = true
    if not Recorder.HasItem(id) then Recorder.See("i", id) end -- (carrying it around isn't getting it again)
    if not (ns.data and ns.data.items[id]) then
      local name, _, quality = safe((C_Item and C_Item.GetItemInfo) or GetItemInfo, id)
      if name then Recorder.NoteItem(id, name, quality) else bagKnown[id] = nil end -- (not loaded: next time)
    end
  end
  local slots = C_Container and C_Container.GetContainerNumSlots
  for bag = 0, slots and 5 or -1 do
    for slot = 1, safe(slots, bag) or 0 do note(safe(C_Container.GetContainerItemID, bag, slot)) end
  end
  for slot = 1, 19 do note(safe(GetInventoryItemID, "player", slot)) end
end
Recorder.noteCarried = noteCarried -- (for the tests)
local function noteCarriedSoon()
  if bagsPending then return end
  bagsPending = true
  C_Timer.After(2, function() bagsPending = false noteCarried() end)
end

-- The reputation a merchant item needs, from its tooltip ("Requires Barkskin Burrow - Honored"):
-- factionId, standing (0 Hated .. 7 Exalted), or nil. Forever's own reputation rewards often have
-- no requirement in the client's item data (the vendor gates them), so the tooltip is the source.
local repLabels
local function merchantRep(slot)
  if not (C_TooltipInfo and C_TooltipInfo.GetMerchantItem and ITEM_REQ_REPUTATION and ns.DB and ns.DB.FactionIdByName) then return nil end
  if not repLabels then
    repLabels = {}
    for i = 1, 8 do repLabels[i] = _G["FACTION_STANDING_LABEL" .. i] end
  end
  local ok, data = pcall(C_TooltipInfo.GetMerchantItem, slot)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
  for _, line in ipairs(data.lines) do
    local text = plain(line.leftText)
    local faction, rank = Recorder.ParseRepLine(text, ITEM_REQ_REPUTATION, repLabels)
    local fid = faction and ns.DB.FactionIdByName(faction)
    if fid then return fid, rank end
  end
  return nil
end

-- The open merchant window as a RecordMerchant snapshot.
local function snapshotMerchant(npcId)
  local n = safe(GetMerchantNumItems)
  if type(n) ~= "number" or n == 0 then return nil end
  local filter = safe(GetMerchantFilter)
  local full = filter == nil or (LE_LOOT_FILTER_ALL ~= nil and filter == LE_LOOT_FILTER_ALL)
  local level = safe(UnitLevel, "npc")
  local reaction = safe(UnitReaction, "npc", "player")
  local me, realm = safe(UnitName, "player"), safe(GetRealmName)
  local snap = { npcId = npcId, name = safe(UnitName, "npc"), level = type(level) == "number" and level or nil,
                 reaction = type(reaction) == "number" and reaction or nil,
                 who = type(me) == "string" and (me .. (type(realm) == "string" and ("-" .. realm) or "")) or nil,
                 full = full, pos = playerPos(), items = {} }
  for i = 1, n do
    local id = safe(GetMerchantItemID, i)
    if not id then
      local link = safe(GetMerchantItemLink, i)
      id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    end
    if type(id) == "number" then
      local it = { itemId = id }
      local info = C_MerchantFrame and C_MerchantFrame.GetItemInfo and select(2, pcall(C_MerchantFrame.GetItemInfo, i))
      local hasCost
      if type(info) == "table" then
        it.name, it.price, it.stack, it.numAvailable, hasCost = plain(info.name), plain(info.price), plain(info.stackCount), plain(info.numAvailable), plain(info.hasExtendedCost)
      else
        local name, _, price, stack, avail, _, _, ext = safe(GetMerchantItemInfo, i)
        it.name, it.price, it.stack, it.numAvailable, hasCost = name, price, stack, avail, ext
      end
      it.quality = safe(C_Item and C_Item.GetItemQualityByID, id)
      it.repFaction, it.repRank = merchantRep(i)
      if hasCost then
        local count = safe(GetMerchantItemCostInfo, i)
        for j = 1, (type(count) == "number" and count or 0) do
          local _, value, link, currencyName = safe(GetMerchantItemCostItem, i, j)
          local c = { n = value or 1, name = currencyName }
          local itemId = type(link) == "string" and tonumber(link:match("item:(%d+)"))
          if itemId then
            c.kind, c.id = "item", itemId
          else
            c.kind, c.id = "currency", type(link) == "string" and tonumber(link:match("currency:(%d+)")) or 0
          end
          it.cost = it.cost or {}
          it.cost[#it.cost + 1] = c
        end
      end
      snap.items[#snap.items + 1] = it
    end
  end
  return snap
end

local merchantNpc, merchantPending
local function scanMerchantSoon()
  if merchantPending or not merchantNpc then return end
  merchantPending = true
  C_Timer.After(0.3, function()
    merchantPending = false
    if not merchantNpc or not Recorder.IsEnabled() then return end
    local snap = snapshotMerchant(merchantNpc)
    if snap then pcall(Recorder.RecordMerchant, snap) end
  end)
end

-- The quest window: who shows the quest and, once their items have loaded, its rewards. Asked when a
-- quest is offered (QUEST_DETAIL) and handed in (QUEST_PROGRESS: only who takes it; QUEST_COMPLETE),
-- and again when item information arrives (QUEST_ITEM_UPDATE).
local questRole, questRewards -- "start" | "end", and whether this page lists the rewards
local function questItems(kind, count)
  local out = {}
  for i = 1, count do
    local name, _, n, quality, _, id = safe(GetQuestItemInfo, kind, i)
    if type(id) ~= "number" or id <= 0 then
      local link = safe(GetQuestItemLink, kind, i)
      id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
    end
    if not id then return nil end -- not loaded, or not an item (a currency): don't record half a list
    out[#out + 1] = { choice = kind == "choice", id = id, n = type(n) == "number" and n or 1, name = name,
                      quality = type(quality) == "number" and quality or nil }
  end
  return out
end
local function snapshotQuest()
  local id = safe(GetQuestID)
  if not questRole or type(id) ~= "number" or id <= 0 then return nil end
  local snap = { id = id, name = safe(GetTitleText), role = questRole }
  local unit = safe(UnitExists, "questnpc") and "questnpc" or "npc"
  local kind, source = Recorder.ParseGUID(safe(UnitGUID, unit)) -- (a player sharing it, or an item: nil)
  if kind then
    snap.source = (kind == "npc" and "n:" or "o:") .. source
    if kind == "npc" then snap.npcName, snap.npcLevel = safe(UnitName, unit), safe(UnitLevel, unit) end
    snap.pos = playerPos()
  end
  if questRewards then
    local choices, given = safe(GetNumQuestChoices), safe(GetNumQuestRewards)
    if type(choices) == "number" and type(given) == "number" then
      local a, b = questItems("choice", choices), questItems("reward", given)
      if a and b then
        for _, r in ipairs(b) do a[#a + 1] = r end
        snap.rewards = a
      end
    end
    snap.money = safe(GetRewardMoney)
    snap.xp, snap.playerLevel = safe(GetRewardXP), safe(UnitLevel, "player")
  end
  return snap
end
local function recordQuest()
  if not Recorder.IsEnabled() then return end
  local ok, snap = pcall(snapshotQuest)
  if ok and snap then pcall(Recorder.RecordQuest, snap) end
end

-- An item recorded without its name (quest rewards before names were kept): ask the game, which may
-- have to load it first (GET_ITEM_INFO_RECEIVED). Once per item and session; noted a frame later, so a
-- list being built doesn't change under it.
local askedName = {}
local function nameFromGame(id)
  local name, _, quality = safe((C_Item and C_Item.GetItemInfo) or GetItemInfo, id)
  if type(name) == "string" then Recorder.NoteItem(id, name, quality) return true end
end
function Recorder.AskName(id)
  if not rec or type(id) ~= "number" or askedName[id] or (ns.data and ns.data.items[id]) or rec.items[id] then return end
  askedName[id] = true
  C_Timer.After(0, function()
    if not nameFromGame(id) and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
  end)
end
-- the quests' rewards, a little after login
local function askRewardNames()
  for _, q in pairs(rec and rec.quests or {}) do
    for id in (q.r or ""):gmatch("%a:(%d+):") do Recorder.AskName(tonumber(id)) end
  end
end

local f = CreateFrame("Frame")
Recorder.eventFrame = f -- (the tests fire events at it)
pcall(f.RegisterEvent, f, "GET_ITEM_INFO_RECEIVED")
for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_ITEM_UPDATE", "QUEST_FINISHED" }) do pcall(f.RegisterEvent, f, ev) end
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("LOOT_READY")
f:RegisterEvent("PLAYER_TARGET_CHANGED")
f:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
f:RegisterEvent("MERCHANT_SHOW")
f:RegisterEvent("MERCHANT_UPDATE")
f:RegisterEvent("MERCHANT_CLOSED")
if f.RegisterUnitEvent then f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player") end
f:SetScript("OnEvent", function(_, event, arg1, _, arg3)
  if event == "ADDON_LOADED" then
    if arg1 == ADDON then
      WoogleDB = WoogleDB or {}
      Recorder.Init(WoogleDB)
      pickpocketName = safe(C_Spell and C_Spell.GetSpellName, PICKPOCKET_ID)
      C_Timer.After(5, askRewardNames)
    end
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    local id = plain(arg1)
    if askedName[id] and not (rec and rec.items[id]) then nameFromGame(id) end
  elseif event == "LOOT_READY" then
    if not Recorder.IsEnabled() then return end
    local snap = snapshotLoot() -- fishing too: Record files catches under the zone (snap.fishing)
    if snap then pcall(Recorder.Record, snap) end
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    local spellId = plain(arg3)
    if spellId == PICKPOCKET_ID or (pickpocketName and safe(C_Spell and C_Spell.GetSpellName, spellId) == pickpocketName) then
      lastPickpocket = GetTime()
    end
  elseif event == "BAG_UPDATE_DELAYED" then
    noteCarriedSoon()
  elseif event == "QUEST_DETAIL" or event == "QUEST_PROGRESS" or event == "QUEST_COMPLETE" then
    questRole, questRewards = event == "QUEST_DETAIL" and "start" or "end", event ~= "QUEST_PROGRESS"
    recordQuest()
  elseif event == "QUEST_ITEM_UPDATE" then
    if questRole then recordQuest() end
  elseif event == "QUEST_FINISHED" then
    questRole = nil
  elseif event == "PLAYER_TARGET_CHANGED" then
    noteUnit("target")
  elseif event == "UPDATE_MOUSEOVER_UNIT" then
    noteUnit("mouseover")
  elseif event == "MERCHANT_SHOW" then
    local kind, id = Recorder.ParseGUID(safe(UnitGUID, "npc"))
    merchantNpc = kind == "npc" and id or nil
    scanMerchantSoon()
  elseif event == "MERCHANT_UPDATE" then
    scanMerchantSoon() -- item info and stock arrive after the window opens
  elseif event == "MERCHANT_CLOSED" then
    merchantNpc = nil
  elseif event == "NAME_PLATE_UNIT_ADDED" then
    if type(arg1) == "string" then noteUnit(arg1) end
  end
end)
