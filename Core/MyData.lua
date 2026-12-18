-- My Data: everything the recorder has captured, as one searchable list (the window's My Data view,
-- UI/Window.lua). Pure: no frames; the tests call it directly. Entries come from the recorder's own
-- lists (Recorder.ListSources, ListItems, AllQuests) and are kept until something recorded changes
-- (Recorder.version).
--
-- An entry: { kind = "npc"|"obj"|"fish"|"item"|"quest", id, name, t = when you last did something with it
--   (0 unknown), seen = when you last came across it, when = the one the list goes by (MyData.Search), and
--   npc, obj, fish: looted, skinned, picked, items, sells (Recorder.ListSources)
--   item: got, places, sold, reward (Recorder.ListItems);  quest: q = the record }
local _, ns = ...
local MyData = {}
ns.MyData = MyData
local data, DB = ns.data, ns.DB

-- The sidebar's types. "all" is everything, what you only came across too.
MyData.TYPES = { { "all", "All activity" }, { "npc", "NPCs" }, { "mob", "Looted mobs" }, { "item", "Items" }, { "quest", "Quests" },
                 { "obj", "Nodes & chests" }, { "vendor", "Vendors" }, { "fish", "Fishing" } }

local function recorder() return ns.Recorder and ns.Recorder.IsReady() and ns.Recorder or nil end

-- Is it in the bundled data?
function MyData.Known(kind, id)
  if kind == "npc" then return data.npcs[id] ~= nil end
  if kind == "obj" then return data.objects[id] ~= nil end
  if kind == "item" then return data.items[id] ~= nil end
  if kind == "quest" then return data.quests[id] ~= nil end
  return true
end

-- A name without decoding the whole thing (there can be thousands)
function MyData.Name(kind, id)
  local R = recorder()
  if kind == "npc" then
    local row, n = data.npcs[id], R and R.GetNpcName(id)
    return row and row[1] or n and n[1] or ("Unknown mob #" .. id)
  elseif kind == "obj" then return data.objects[id] and data.objects[id][1] or ("Object #" .. id)
  elseif kind == "fish" then return "Fishing: " .. DB.GetMapName(id)
  elseif kind == "item" then
    local row, n = data.items[id], R and R.GetItem(id)
    if not (row or n) and R and R.AskName then R.AskName(id) end -- (the game may know it: next refresh)
    return row and row[1] or n and n[1] or ("Item #" .. id)
  end
  local row, q = data.quests[id], R and R.GetQuest(id)
  return row and row[1] or q and q.n or ("Quest #" .. id)
end

-- The time an entry goes by in a list of a type: mobs you looted and vendors by when you did, the rest by
-- when you last came across them (hovering counts).
function MyData.When(e, kind)
  if kind == "mob" or kind == "vendor" then return e.t end
  return math.max(e.t, e.seen or 0)
end

function MyData.IsType(e, want)
  if want == "all" then return true end
  if want == "mob" then return e.kind == "npc" and (e.looted > 0 or e.skinned > 0 or e.picked > 0) end
  if want == "vendor" then return e.kind == "npc" and (e.sells or 0) > 0 end
  return e.kind == want
end

local cache, cacheVersion, cacheRecorder
function MyData.Entries()
  local R = recorder()
  if not R then return {} end
  if cache and cacheVersion == R.version and cacheRecorder == R.AllQuests() then return cache end
  local out = R.ListSources(true)
  for _, e in ipairs(R.ListItems()) do out[#out + 1] = e end
  for id, q in pairs(R.AllQuests()) do out[#out + 1] = { kind = "quest", id = id, q = q, t = q.t or 0 } end
  for _, e in ipairs(out) do e.name = MyData.Name(e.kind, e.id) end
  cache, cacheVersion, cacheRecorder = out, R.version, R.AllQuests()
  return out
end
function MyData.Release() cache = nil end

-- How often you got it, for the minimum and "most looted"
function MyData.Count(e)
  if e.kind == "item" then return e.got end
  if e.kind == "quest" then return 0 end
  return (e.looted or 0) + (e.skinned or 0) + (e.picked or 0)
end

-- f = { kind = MyData.TYPES key, within = seconds (0 any), min = times at least, sort = "recent"|"looted"|
--   "name", new = only what the bundled data lacks, here = function(e) | nil, now = time() }
-- Returns the entries that pass, best match first then in the chosen order, and how many there are of
-- that type before the other filters and the text.
function MyData.Search(text, f)
  local now, total, list = f.now or (time and time()) or 0, 0, {}
  local kind = f.kind or "all"
  for _, e in ipairs(MyData.Entries()) do
    if MyData.IsType(e, kind) then
      total = total + 1
      e.when = MyData.When(e, kind)
      if ((f.within or 0) == 0 or e.when >= now - f.within) and ((f.min or 0) == 0 or MyData.Count(e) >= f.min)
        and (not f.new or not MyData.Known(e.kind, e.id)) and (not f.here or f.here(e)) then list[#list + 1] = e end
    end
  end
  local sort = f.sort or "recent"
  return ns.Search.Rank(list, text or "", nil, function(a, b)
    if sort == "name" then return false end -- Rank breaks ties by name
    if sort == "recent" and a.when ~= b.when then return a.when > b.when end
    local ca, cb = MyData.Count(a), MyData.Count(b)
    if ca ~= cb then return ca > cb end
    if (a.sells or 0) ~= (b.sells or 0) then return (a.sells or 0) > (b.sells or 0) end
    return a.when > b.when
  end), total
end

-- The overview: how much there is of each type, { { key = type | "new", label, count }, ... }
function MyData.Totals()
  local n, new = {}, 0
  for _, e in ipairs(MyData.Entries()) do
    for _, t in ipairs(MyData.TYPES) do if t[1] ~= "all" and MyData.IsType(e, t[1]) then n[t[1]] = (n[t[1]] or 0) + 1 end end
    if not MyData.Known(e.kind, e.id) then new = new + 1 end
  end
  local out = {}
  for _, t in ipairs(MyData.TYPES) do if t[1] ~= "all" then out[#out + 1] = { key = t[1], label = t[2], count = n[t[1]] or 0 } end end
  out[#out + 1] = { key = "new", label = "Not in Woogle's data", count = new }
  return out
end
