-- Name search over the bundled item list plus items only the loot recorder knows.
-- The index is built lazily on first use and rebuilt after Search.Invalidate().
local _, ns = ...
local data = ns.data
local Search = {}
ns.Search = Search

local lower = string.lower
local index -- { {id=, name=, lname=, has=bool}, ... } sorted by name
local byName -- [lname] = id

local function build()
  index, byName = {}, {}
  local function add(id, name, has)
    local lname = lower(name)
    index[#index + 1] = { id = id, name = name, lname = lname, has = has }
    if not byName[lname] or has then byName[lname] = id end
  end
  for id, row in pairs(data.items) do add(id, row[1], row[7] ~= nil) end
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  if rec then
    for id, ri in pairs(rec.AllItems()) do
      if not data.items[id] and type(ri[1]) == "string" then add(id, ri[1], true) end
    end
  end
  table.sort(index, function(a, b) if a.lname == b.lname then return a.id < b.id end return a.lname < b.lname end)
end

function Search.Invalidate() index, byName = nil, nil end

local function nameOf(id)
  local item = ns.DB.GetItem(id)
  return item and item.name
end

-- Accepts an item link, an item id, or free text. Returns an array of { id=, name=, score= }.
function Search.Find(query, limit)
  if not index then build() end
  limit = limit or 20
  local results = {}
  local linkId = query:match("|Hitem:(%d+)")
  local numId = linkId or query:match("^%s*(%d+)%s*$")
  if numId then
    local id = tonumber(numId)
    local name = nameOf(id)
    if name then results[1] = { id = id, name = name, score = 3 } end
    return results
  end
  local q = lower(query:gsub("^%s+", ""):gsub("%s+$", ""))
  if q == "" then return results end
  local exact = byName[q]
  if exact then results[#results + 1] = { id = exact, name = nameOf(exact), score = 3 } end
  local prefix, contains = {}, {}
  for i = 1, #index do
    local e = index[i]
    if e.id ~= exact then
      local pos = e.lname:find(q, 1, true)
      if pos == 1 then prefix[#prefix + 1] = e elseif pos then contains[#contains + 1] = e end
    end
  end
  -- Items that actually have sources rank above pure catalog entries.
  local function rank(list, score)
    table.sort(list, function(a, b)
      if a.has ~= b.has then return a.has end
      return a.lname < b.lname
    end)
    for _, e in ipairs(list) do
      if #results >= limit then return end
      results[#results + 1] = { id = e.id, name = e.name, score = score }
    end
  end
  rank(prefix, 2)
  rank(contains, 1)
  return results
end

-- Same ranking as Find, over any list of { name = ... } entries: exact match, then prefix,
-- then substring; within each group `better(a, b)` decides, then the name. An empty query
-- returns everything ordered by `better`. Each returned entry gets a `score` (3/2/1/0).
function Search.Rank(entries, query, limit, better)
  local q = lower((query or ""):gsub("^%s+", ""):gsub("%s+$", ""))
  local groups = { {}, {}, {}, {} } -- exact, prefix, contains, all (empty query)
  for _, e in ipairs(entries) do
    e.lname = e.lname or lower(e.name or "")
    if q == "" then
      groups[4][#groups[4] + 1] = e
    elseif e.lname == q then
      groups[1][#groups[1] + 1] = e
    else
      local pos = e.lname:find(q, 1, true)
      if pos == 1 then groups[2][#groups[2] + 1] = e elseif pos then groups[3][#groups[3] + 1] = e end
    end
  end
  local out = {}
  for g, list in ipairs(groups) do
    table.sort(list, function(a, b)
      if better then
        if better(a, b) then return true end
        if better(b, a) then return false end
      end
      return a.lname < b.lname
    end)
    for _, e in ipairs(list) do
      if limit and #out >= limit then return out end
      e.score = (g == 4) and 0 or (4 - g)
      out[#out + 1] = e
    end
  end
  return out
end

-- Quest names, ranked like items. Same-name quests (one per faction) stay separate rows.
-- `faction` ("Alliance"/"Horde") sorts quests the player can take first.
local questEntries
function Search.FindQuests(query, limit, faction)
  local id = tonumber((query or ""):match("^%s*(%d+)%s*$"))
  if id and data.quests[id] then return { { id = id, name = data.quests[id][1], score = 3 } } end
  if not questEntries then
    questEntries = {}
    for qid, row in pairs(data.quests) do
      questEntries[#questEntries + 1] = { id = qid, name = row[1], lname = lower(row[1]), level = row[2] or 0, side = row[4] or 0 }
    end
  end
  local mySide = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
  local entries = {}
  for i, e in ipairs(questEntries) do
    entries[i] = { id = e.id, name = e.name, lname = e.lname, level = e.level, side = e.side }
  end
  if (query or ""):gsub("%s", "") == "" then return {} end
  return Search.Rank(entries, query, limit, function(a, b)
    if mySide then
      local ma, mb = a.side == 0 or a.side == mySide, b.side == 0 or b.side == mySide
      if ma ~= mb then return ma end
    end
    if a.level ~= b.level then return a.level < b.level end
    return false
  end)
end

function Search.Count()
  if not index then build() end
  return #index
end
