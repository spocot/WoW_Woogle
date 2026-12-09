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
