-- Your lists: named sets of items, quests, NPCs, objects and spells to keep track of (a farming
-- run, mats for a recipe, rares to find, herbs to gather, spells to train). Stored account-wide in WoogleDB.lists, so every character sees them;
-- what each entry shows (how many you have, a quest's status) is worked out for whoever is
-- logged in. Pure: the window (UI/Window.lua), the tooltip and /woogle add use it, and the tests
-- call it headless.
--
-- WoogleDB.lists = { nextId = 3, active = 1, lists = { { id = 1, name = "Westfall run",
--   entries = { { kind = "item", id = 2589, goal = 20 }, { kind = "quest", id = 65 }, ... } }, ... } }
local _, ns = ...
local Lists = {}
ns.Lists = Lists

Lists.KINDS = { item = true, quest = true, npc = true, object = true, spell = true }
Lists.MAX_NAME = 40
Lists.MAX_GOAL = 9999

local listeners = {}

local function store()
  if type(WoogleDB) ~= "table" then return nil end
  local s = WoogleDB.lists
  if type(s) ~= "table" then
    s = { nextId = 1, lists = {} }
    WoogleDB.lists = s
  end
  if type(s.lists) ~= "table" then s.lists = {} end
  s.nextId = tonumber(s.nextId) or 1
  return s
end

local function changed(what)
  for _, fn in ipairs(listeners) do pcall(fn, what) end
end

-- Call fn(what) after every change ("lists": created, renamed, deleted, moved, made active;
-- "entries": added, removed, a goal set).
function Lists.OnChange(fn) listeners[#listeners + 1] = fn end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- Every list, in your order.
function Lists.All()
  local s = store()
  return s and s.lists or {}
end

function Lists.Get(listId)
  for i, l in ipairs(Lists.All()) do
    if l.id == listId then return l, i end
  end
  return nil
end

-- A name no other list has: "Mats" -> "Mats 2" when taken; empty -> "List 3"
local function uniqueName(name, exceptId)
  name = trim(name):sub(1, Lists.MAX_NAME)
  if name == "" then name = "List " .. (#Lists.All() + 1) end
  local function taken(n)
    for _, l in ipairs(Lists.All()) do
      if l.id ~= exceptId and l.name:lower() == n:lower() then return true end
    end
    return false
  end
  local base, n, i = name, name, 1
  while taken(n) do i = i + 1 n = base .. " " .. i end
  return n
end

-- A new, empty list; the first one becomes the active list.
function Lists.Create(name)
  local s = store()
  if not s then return nil end
  local l = { id = s.nextId, name = uniqueName(name), entries = {} }
  s.nextId = s.nextId + 1
  s.lists[#s.lists + 1] = l
  if not Lists.Get(s.active) then s.active = l.id end
  changed("lists")
  return l
end

function Lists.Rename(listId, name)
  local l = Lists.Get(listId)
  if not l then return nil end
  l.name = uniqueName(name ~= nil and trim(name) ~= "" and name or l.name, l.id)
  changed("lists")
  return l
end

-- Delete a list; the active list moves to the first one left.
function Lists.Delete(listId)
  local s = store()
  local l, i = Lists.Get(listId)
  if not l then return false end
  table.remove(s.lists, i)
  if s.active == listId then s.active = s.lists[1] and s.lists[1].id or nil end
  changed("lists")
  return true
end

-- Move a list up (-1) or down (+1) in the order.
function Lists.Move(listId, delta)
  local s = store()
  local l, i = Lists.Get(listId)
  local j = i and i + delta
  if not l or j < 1 or j > #s.lists then return false end
  s.lists[i], s.lists[j] = s.lists[j], s.lists[i]
  changed("lists")
  return true
end

-- The active list: where quick adds (/woogle add) go.
function Lists.Active()
  local s = store()
  return s and Lists.Get(s.active) or nil
end

function Lists.SetActive(listId)
  local s = store()
  if not s or not Lists.Get(listId) then return false end
  s.active = listId
  changed("lists")
  return true
end

function Lists.Find(l, kind, id)
  if not l then return nil end
  for i, e in ipairs(l.entries) do
    if e.kind == kind and e.id == id then return e, i end
  end
  return nil
end

-- Add an item, quest or NPC to a list (kept once; the entry is returned either way).
function Lists.Add(listId, kind, id)
  local l = Lists.Get(listId)
  id = tonumber(id)
  if not l or not Lists.KINDS[kind] or not id then return nil end
  local e = Lists.Find(l, kind, id)
  if e then return e, false end
  e = { kind = kind, id = id }
  l.entries[#l.entries + 1] = e
  changed("entries")
  return e, true
end

function Lists.Remove(listId, kind, id)
  local l = Lists.Get(listId)
  local e, i = Lists.Find(l, kind, id)
  if not e then return false end
  table.remove(l.entries, i)
  changed("entries")
  return true
end

-- On the list: take it off; otherwise put it on. Returns true when it is now on the list.
function Lists.Toggle(listId, kind, id)
  if Lists.Find(Lists.Get(listId), kind, id) then Lists.Remove(listId, kind, id) return false end
  return Lists.Add(listId, kind, id) ~= nil
end

-- How many of an item you want (nil or 0: no goal).
function Lists.SetGoal(listId, itemId, goal)
  local e = Lists.Find(Lists.Get(listId), "item", itemId)
  if not e then return false end
  goal = math.floor(tonumber(goal) or 0)
  e.goal = goal > 0 and math.min(goal, Lists.MAX_GOAL) or nil
  changed("entries")
  return true
end

-- The lists an item, quest or NPC is on: { { list =, entry = }, ... } in list order.
function Lists.Containing(kind, id)
  local out = {}
  for _, l in ipairs(Lists.All()) do
    local e = Lists.Find(l, kind, id)
    if e then out[#out + 1] = { list = l, entry = e } end
  end
  return out
end

---------------------------------------------------------------- tracking (UI/Tracker.lua)
-- Tracked lists show in the tracker frame while you play; a collapsed one shows its name only.
function Lists.SetTracked(listId, on)
  local l = Lists.Get(listId)
  if not l then return false end
  l.tracked = on and true or nil
  if not on then l.collapsed = nil end
  changed("lists")
  return true
end

function Lists.SetCollapsed(listId, on)
  local l = Lists.Get(listId)
  if not l then return false end
  l.collapsed = on and true or nil
  changed("lists")
  return true
end

-- The tracked lists, in your order
function Lists.Tracked()
  local out = {}
  for _, l in ipairs(Lists.All()) do if l.tracked then out[#out + 1] = l end end
  return out
end

---------------------------------------------------------------- sharing: a list as text
-- "WOOGLE:1:i2589*20,q176,n448,o1731,s143:Westfall run" (entries, then the name, which may hold
-- anything but a line break). No "|": the chat box escapes it. Another player pastes it into
-- Import in the Lists view.
Lists.SHARE_VERSION = 1
Lists.SHARE_CODE = { item = "i", quest = "q", npc = "n", object = "o", spell = "s" }
local SHARE_KIND = { i = "item", q = "quest", n = "npc", o = "object", s = "spell" }

function Lists.Export(listId)
  local l = Lists.Get(listId)
  if not l then return nil end
  local parts = {}
  for _, e in ipairs(l.entries) do
    local code = Lists.SHARE_CODE[e.kind]
    if code then parts[#parts + 1] = code .. e.id .. (e.goal and ("*" .. e.goal) or "") end
  end
  return "WOOGLE:" .. Lists.SHARE_VERSION .. ":" .. table.concat(parts, ",") .. ":" .. l.name:gsub("[\r\n|]", " ")
end

-- A pasted share string -> a new list with its entries (named like the original, made unique).
-- Returns the list and how many entries it got, or nil and why not.
function Lists.Import(text)
  local version, body, name = tostring(text or ""):match("WOOGLE:(%d+):([^:]*):([^\r\n]*)")
  if not version then return nil, "that is not a shared Woogle list" end
  if tonumber(version) > Lists.SHARE_VERSION then return nil, "that list comes from a newer Woogle: update to import it" end
  local entries = {}
  for token in body:gmatch("[^,]+") do
    local code, id, goal = token:match("^(%a)(%d+)%*?(%d*)$")
    local kind = code and SHARE_KIND[code]
    if kind then entries[#entries + 1] = { kind = kind, id = tonumber(id), goal = tonumber(goal) } end
  end
  local l = Lists.Create(name)
  if not l then return nil, "lists are not available yet" end
  for _, x in ipairs(entries) do
    local e = Lists.Add(l.id, x.kind, x.id)
    if e and x.kind == "item" and x.goal and x.goal > 0 then e.goal = math.min(x.goal, Lists.MAX_GOAL) end
  end
  changed("entries")
  return l, #l.entries
end

---------------------------------------------------------------- the map: where to go for a list
-- The spawns to pin for a list's entries: an NPC or object itself, a quest's giver (its turn-in
-- once it is in your log), an item's best mob (else its first vendor, else an object that holds
-- it), a spell's nearest trainer of your side. `opts`: status(questId) -> "done"|"ready"|"active"|nil
-- (done quests are left out), from (DB.PlayerPosition()), faction ("Alliance"|"Horde").
-- Returns { { kind = "npc"|"object", id, why = { "Linen Cloth", ... } }, ... }, one per spawn.
function Lists.MapTargets(listId, opts)
  local l = Lists.Get(listId)
  return Lists.MapTargetsOf(l and l.entries or {}, opts)
end

-- The same for any entries ({ { kind, id }, ... }: one entry, for the tracker)
function Lists.MapTargetsOf(entries, opts)
  local DB = ns.DB
  opts = opts or {}
  local out, byKey = {}, {}
  local function add(kind, id, why)
    if not id then return end
    local key = kind .. ":" .. id
    local t = byKey[key]
    if not t then
      t = { kind = kind, id = id, why = {} }
      byKey[key] = t
      out[#out + 1] = t
    end
    if why then t.why[#t.why + 1] = why end
  end
  for _, e in ipairs(entries) do
    if e.kind == "npc" or e.kind == "object" then
      add(e.kind, e.id, nil)
    elseif e.kind == "quest" then
      local q = DB.GetQuest(e.id)
      local st = q and opts.status and opts.status(e.id)
      if q and st ~= "done" then
        local at = (st == "ready" or st == "active") and q.ends or q.starts
        local why = q.name .. ((st == "ready" or st == "active") and " (turn in)" or "")
        if at.npcs and at.npcs[1] then add("npc", at.npcs[1], why)
        elseif at.objects and at.objects[1] then add("object", at.objects[1], why) end
      end
    elseif e.kind == "item" then
      local it = DB.GetItem(e.id)
      local name = it and it.name or ("item " .. e.id)
      local drops = it and it.hasDrops and DB.GetSources(e.id, "drops")
      local best = drops and drops[1] and DB.SortSources(drops)[1]
      if best then add("npc", best.id, name)
      else
        local vendors = it and it.hasVendors and DB.GetVendors(e.id)
        local v = vendors and vendors[1] and DB.SortVendors(vendors)[1]
        if v then add("npc", v.id, name)
        else
          local objs = it and it.hasObjects and DB.GetSources(e.id, "objs")
          if objs and objs[1] then add("object", objs[1].id, name) end
        end
      end
    elseif e.kind == "spell" then
      local s = DB.GetSpell(e.id)
      local bestId, bestDist, bestOwn
      for _, t in ipairs(DB.TrainersOf(e.id)) do
        local n = DB.GetNpc(t)
        local own = not (n and opts.faction and DB.IsOtherFaction(n))
        local d = n and opts.from and DB.DistanceTo(n, opts.from) or nil
        local better = not bestId or (own and not bestOwn) or (own == bestOwn and d and (not bestDist or d < bestDist))
        if n and better then bestId, bestDist, bestOwn = t, d, own end
      end
      add("npc", bestId, s and (s.name .. (s.rank and (" (" .. s.rank .. ")") or "")) or nil)
    end
  end
  return out
end

-- Everything a quest needs on the map (Map.ShowMany): where it starts, its objectives (the mobs
-- and objects it asks for; for an item, its best source as a list pins it) and where it is turned
-- in, each with why ("start", "objective", the item's name, "turn in").
function Lists.QuestTargets(questId)
  local q = ns.DB.GetQuest(questId)
  if not q then return {} end
  local out, byKey = {}, {}
  local function add(kind, id, why)
    if not id then return end
    local key = kind .. ":" .. id
    local t = byKey[key]
    if not t then
      t = { kind = kind, id = id, why = {} }
      byKey[key] = t
      out[#out + 1] = t
    end
    if why then
      for _, w in ipairs(t.why) do if w == why then return end end
      t.why[#t.why + 1] = why
    end
  end
  local function givers(g, why)
    for _, id in ipairs(g.npcs or {}) do add("npc", id, why) end
    for _, id in ipairs(g.objects or {}) do add("object", id, why) end
  end
  givers(q.starts, "start")
  for _, o in ipairs(q.objectives) do
    if o.kind == "npc" then add("npc", o.id, "objective")
    elseif o.kind == "object" then add("object", o.id, "objective")
    elseif o.kind == "item" then
      for _, t in ipairs(Lists.MapTargetsOf({ { kind = "item", id = o.id } })) do add(t.kind, t.id, t.why[1]) end
    end
  end
  givers(q.ends, "turn in")
  return out
end

-- Entries of one kind, in the order they were added.
function Lists.Entries(listId, kind)
  local out = {}
  local l = Lists.Get(listId)
  for i, e in ipairs(l and l.entries or {}) do
    if not kind or e.kind == kind then out[#out + 1] = { entry = e, order = i } end
  end
  return out
end

-- { item = 2, quest = 3, npc = 1, object = 0, spell = 0 } for a list
function Lists.Counts(listId)
  local c = { item = 0, quest = 0, npc = 0, object = 0, spell = 0 }
  local l = Lists.Get(listId)
  for _, e in ipairs(l and l.entries or {}) do c[e.kind] = (c[e.kind] or 0) + 1 end
  return c
end

-- How many of an item you have, bank included; nil when the client can't say.
function Lists.ItemCount(itemId)
  local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
  if type(fn) ~= "function" then return nil end
  local ok, n = pcall(fn, itemId, true)
  if not ok or (type(issecretvalue) == "function" and issecretvalue(n)) or type(n) ~= "number" then return nil end
  return n
end

-- "14/20", "14", or "" when the count is unknown; and whether the goal is met
function Lists.Progress(entry)
  local have = Lists.ItemCount(entry.id)
  if not have then return entry.goal and ("?/" .. entry.goal) or "", false, nil end
  if entry.goal then return have .. "/" .. entry.goal, have >= entry.goal, have end
  return tostring(have), false, have
end
