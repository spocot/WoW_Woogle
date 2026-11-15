-- Name search over the bundled item list. Index is built lazily on first use.
local _, ns = ...
local data = ns.data
local Search = {}
ns.Search = Search

local lower = string.lower
local index -- { {id=, name=, lname=}, ... } sorted by name
local byName -- [lname] = id

local function build()
  index, byName = {}, {}
  for id, row in pairs(data.items) do
    local name = row[1]
    local lname = lower(name)
    index[#index + 1] = { id = id, name = name, lname = lname }
    if not byName[lname] or data.items[id][7] then byName[lname] = id end
  end
  table.sort(index, function(a, b) if a.lname == b.lname then return a.id < b.id end return a.lname < b.lname end)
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
    if data.items[id] then results[1] = { id = id, name = data.items[id][1], score = 3 } end
    return results
  end
  local q = lower(query:gsub("^%s+", ""):gsub("%s+$", ""))
  if q == "" then return results end
  local exact = byName[q]
  if exact then results[#results + 1] = { id = exact, name = data.items[exact][1], score = 3 } end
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
      local ha, hb = data.items[a.id][7] ~= nil, data.items[b.id][7] ~= nil
      if ha ~= hb then return ha end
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

function Search.Count()
  if not index then build() end
  return #index
end
