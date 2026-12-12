-- Name search over the bundled item list plus items only the loot recorder knows.
-- The index is built lazily on first use and rebuilt after Search.Invalidate().
local _, ns = ...
local data = ns.data
local Search = {}
ns.Search = Search

local lower = string.lower
local index -- { {id=, name=, lname=, pname=, has=bool}, ... } sorted by name
local byName -- [lname] = id
local npcIndex -- NPC search, built by buildNpcIndex (declared here so Search.Invalidate resets it)

-- Matching, best first:
--   3 exact name, 2 name starts with the query, 1 name contains the query,
--   0.5 every query word starts a word of the name, in any order ("thick clam" finds
--       "Thick-shelled Clam", "gahrrons bottle" finds "Empty Gahrron's Withering Bottle").
-- Punctuation is ignored: apostrophes are dropped, hyphens and the like split words.
local function norm(s)
  s = lower(s):gsub("'", ""):gsub("[^%w]+", " "):gsub("^ +", ""):gsub(" +$", "")
  return s
end
Search.Normalize = norm

local function queryOf(text)
  local q = lower((text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
  local nq = norm(q)
  local words = {}
  for w in nq:gmatch("%S+") do words[#words + 1] = w end
  return q, nq, words
end

-- lname = lower-case name, pname = " " .. normalized name (built once per entry)
local function score(lname, pname, q, nq, words)
  local nname = pname:sub(2)
  if lname == q or (nq ~= "" and nname == nq) then return 3 end
  local pos = lname:find(q, 1, true)
  if pos == 1 or (nq ~= "" and nname:find(nq, 1, true) == 1) then return 2 end
  if pos or (nq ~= "" and nname:find(nq, 1, true)) then return 1 end
  if #words == 0 then return nil end
  for i = 1, #words do
    if not pname:find(" " .. words[i], 1, true) then return nil end
  end
  return 0.5
end
Search.Score = function(name, query)
  local q, nq, words = queryOf(query)
  return score(lower(name), " " .. norm(name), q, nq, words)
end

local function build()
  index, byName = {}, {}
  local function add(id, name, has)
    local lname = lower(name)
    index[#index + 1] = { id = id, name = name, lname = lname, pname = " " .. norm(name), has = has }
    if not byName[lname] or has then byName[lname] = id end
  end
  for id, row in pairs(data.items) do add(id, row[1], row[7] ~= nil) end
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  if rec then
    for id, ri in pairs(rec.AllItems()) do
      if not data.items[id] and type(ri[1]) == "string" then add(id, ri[1], true) end
    end
  end
  -- items only other players have recorded (Recorder/Sync.lua)
  local seen = {}
  for _, e in ipairs(index) do seen[e.id] = true end
  for id, ri in pairs(ns.DB.PeerItemNames and ns.DB.PeerItemNames() or {}) do
    if not seen[id] and type(ri[1]) == "string" then add(id, ri[1], true) end
  end
  table.sort(index, function(a, b) if a.lname == b.lname then return a.id < b.id end return a.lname < b.lname end)
end

function Search.Invalidate() index, byName, npcIndex = nil, nil, nil end

-- For /woogle mem: { { name, entries }, ... } (entries nil: not built yet)
function Search.MemoryStats()
  return { { "item search", index and #index }, { "NPC search", npcIndex and #npcIndex } }
end

local function nameOf(id)
  local item = ns.DB.GetItem(id)
  return item and item.name
end

-- Accepts an item link, an item id, or free text. Returns an array of { id=, name=, score= }.
function Search.Find(query, limit, pred) -- pred(id): keep only those (before the limit; not ids or links)
  if not index then build() end
  limit = limit or 20
  local results = {}
  -- "de:<group>": every item in a disenchant group (Disenchanted from rows), unlimited
  local deGroup = query:match("^%s*de:(%d+)%s*$")
  if deGroup then
    for i, id in ipairs(ns.DB.ItemsInDisenchantGroup(tonumber(deGroup))) do results[i] = { id = id, name = nameOf(id), score = 1 } end
    return results
  end
  -- "pool:<id>": every item in a loot pool (a world-drop table many mobs share), most likely first
  local poolId = query:match("^%s*pool:(%d+)%s*$")
  if poolId then
    local pool = ns.DB.GetPool(tonumber(poolId))
    for i, x in ipairs(pool and pool.items or {}) do results[i] = { id = x.id, name = nameOf(x.id), score = 1 } end
    return results
  end
  local linkId = query:match("|Hitem:(%d+)")
  local numId = linkId or query:match("^%s*(%d+)%s*$")
  if numId then
    local id = tonumber(numId)
    local name = nameOf(id)
    if name then results[1] = { id = id, name = name, score = 3 } end
    return results
  end
  local q, nq, words = queryOf(query)
  if q == "" then return results end
  local exact = byName[q]
  if exact and pred and not pred(exact) then exact = nil end
  if exact then results[#results + 1] = { id = exact, name = nameOf(exact), score = 3 } end
  local groups = { [3] = {}, [2] = {}, [1] = {}, [0.5] = {} }
  for i = 1, #index do
    local e = index[i]
    if e.id ~= exact and (not pred or pred(e.id)) then
      local sc = score(e.lname, e.pname, q, nq, words)
      if sc then local g = groups[sc] g[#g + 1] = e end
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
  rank(groups[3], 3) -- same normalized name, e.g. "thick shelled clam"
  rank(groups[2], 2)
  rank(groups[1], 1)
  rank(groups[0.5], 0.5)
  return results
end

-- Same ranking as Find, over any list of { name = ... } entries: exact match, then prefix,
-- then substring, then all words; within each group `better(a, b)` decides, then the name.
-- An empty query returns everything ordered by `better`. Each returned entry gets a
-- `score` (3/2/1/0.5, or 0 for an empty query).
local GROUP_SCORE = { 3, 2, 1, 0.5, 0 }
local GROUP_OF = { [3] = 1, [2] = 2, [1] = 3, [0.5] = 4 }
function Search.Rank(entries, query, limit, better)
  local q, nq, words = queryOf(query)
  local groups = { {}, {}, {}, {}, {} } -- exact, prefix, contains, words, all (empty query)
  for _, e in ipairs(entries) do
    e.lname = e.lname or lower(e.name or "")
    if q == "" then
      groups[5][#groups[5] + 1] = e
    else
      e.pname = e.pname or (" " .. norm(e.lname))
      local sc = score(e.lname, e.pname, q, nq, words)
      if sc then local g = groups[GROUP_OF[sc]] g[#g + 1] = e end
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
      e.score = GROUP_SCORE[g]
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
      questEntries[#questEntries + 1] = { id = qid, name = row[1], lname = lower(row[1]), pname = " " .. norm(row[1]), level = row[2] or 0, side = row[4] or 0 }
    end
  end
  local mySide = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
  local entries = {}
  for i, e in ipairs(questEntries) do
    entries[i] = { id = e.id, name = e.name, lname = e.lname, pname = e.pname, level = e.level, side = e.side }
  end
  if (query or ""):gsub("%s", "") == "" then return {} end
  return Search.Rank(entries, query, limit, function(a, b)
    if mySide then
      local ma, mb = a.side == 0 or a.side == mySide, b.side == 0 or b.side == mySide
      if ma ~= mb then return ma end
    end
    if a.level ~= b.level then return a.level < b.level end
    -- same-named steps of a chain in chain order
    if a.lname == b.lname then
      local pa, pb = ns.DB.GetQuestChainPosition(a.id), ns.DB.GetQuestChainPosition(b.id)
      if pa and pb and pa ~= pb then return pa < pb end
    end
    return false
  end)
end

-- NPCs: every named NPC (bundled and recorded), without GM, test and placeholder entries.
local NPC_JUNK = { "^%[", "%(TEMP%)", "UNUSED", "%f[%a]DNT%f[%A]", "Only GM can see", "%(DND%)", "^zz", "^Test ", " Test$" }
local function isJunkNpc(name)
  for _, p in ipairs(NPC_JUNK) do if name:find(p) then return true end end
  return false
end
local function buildNpcIndex()
  npcIndex = {}
  local function add(id, name, sub)
    if type(name) ~= "string" or name == "" or isJunkNpc(name) then return end
    local e = { id = id, name = name, lname = lower(name), pname = " " .. norm(name) }
    if type(sub) == "string" and sub ~= "" then e.lsub, e.psub = lower(sub), " " .. norm(sub) end
    npcIndex[#npcIndex + 1] = e
  end
  for id, row in pairs(data.npcs) do add(id, row[1], row[7]) end
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  if rec and rec.AllNpcNames then
    for id, n in pairs(rec.AllNpcNames()) do if not data.npcs[id] then add(id, n[1]) end end
  end
  local mine = rec and rec.AllNpcNames and rec.AllNpcNames() or {}
  for id, n in pairs(ns.DB.PeerNpcNames and ns.DB.PeerNpcNames() or {}) do
    if not data.npcs[id] and not mine[id] then add(id, n[1]) end
  end
  table.sort(npcIndex, function(a, b) if a.lname == b.lname then return a.id < b.id end return a.lname < b.lname end)
end

-- NPC search: name (3/2/1/0.5 as for items), else the title ("mage trainer" finds trainers by
-- <Mage Trainer>, scored 0.25). An id or "trains:<spellId>" (the trainers of a spell) work too.
-- `pred(id)` filters; with an empty query, every NPC passing `pred` is listed (none without one).
-- Returns { {id=, name=, score=}, ... } by score, then name.
function Search.FindNpcs(query, limit, pred)
  if not npcIndex then buildNpcIndex() end
  query = query or ""
  local results = {}
  local function nameOfNpc(id) local n = ns.DB.GetNpc(id) return n and n.name end
  local trains = query:match("^%s*trains:(%d+)%s*$")
  if trains then
    for _, id in ipairs(ns.DB.TrainersOf(tonumber(trains))) do
      if not pred or pred(id) then results[#results + 1] = { id = id, name = nameOfNpc(id) or ("#" .. id), score = 1 } end
    end
    table.sort(results, function(a, b) return a.name < b.name end)
    return results
  end
  local id = tonumber(query:match("^%s*(%d+)%s*$"))
  if id then
    local name = nameOfNpc(id)
    if name then results[1] = { id = id, name = name, score = 3 } end
    return results
  end
  local q, nq, words = queryOf(query)
  if q == "" then
    if not pred then return results end
    for _, e in ipairs(npcIndex) do if pred(e.id) then results[#results + 1] = { id = e.id, name = e.name, score = 0 } end end
    return results
  end
  local groups = { [3] = {}, [2] = {}, [1] = {}, [0.5] = {}, [0.25] = {} }
  for _, e in ipairs(npcIndex) do
    if not pred or pred(e.id) then
      local sc = score(e.lname, e.pname, q, nq, words)
      if not sc and e.lsub and score(e.lsub, e.psub, q, nq, words) then sc = 0.25 end
      if sc then local g = groups[sc] g[#g + 1] = e end
    end
  end
  for _, sc in ipairs({ 3, 2, 1, 0.5, 0.25 }) do
    for _, e in ipairs(groups[sc]) do -- the index is sorted by name already
      if limit and #results >= limit then return results end
      results[#results + 1] = { id = e.id, name = e.name, score = sc }
    end
  end
  return results
end

-- A Rank over one of DB's shared lists ({ id, name, lname }), as fresh { id, name, score, entry }
-- rows; `pred(entry)` filters, an id finds just that entry. An empty query lists all that pass.
local function rankEntries(entries, query, limit, pred, better)
  local id = tonumber((query or ""):match("^%s*(%d+)%s*$"))
  local rows = {}
  for _, e in ipairs(entries) do
    if not pred or pred(e) then
      if id then
        if e.id == id then return { { id = e.id, name = e.name, score = 3, entry = e } } end
      else
        e.pname = e.pname or (" " .. norm(e.name)) -- cached on the shared entry: the name never changes
        rows[#rows + 1] = { id = e.id, name = e.name, lname = e.lname, pname = e.pname, entry = e }
      end
    end
  end
  if id then return {} end
  return Search.Rank(rows, query, limit, better)
end

-- Objects: chests, herbs, veins and quest objects (DB.GetObjects). `kind` filters ("chest", "herb",
-- "mining", "quest"; nil or "all" for every kind).
function Search.FindObjects(query, limit, kind)
  local pred = kind and kind ~= "all" and function(e) return e.kind == kind end or nil
  return rankEntries(ns.DB.GetObjects(), query, limit, pred)
end

-- Spells: trainer spells and recipes (DB.GetSpells); a spell link or id finds that spell. Ranks of
-- one spell in level order. `pred(spell)` filters.
function Search.FindSpells(query, limit, pred)
  local q = query or ""
  q = q:match("|Hspell:(%d+)") or q
  return rankEntries(ns.DB.GetSpells(), q, limit, pred, function(a, b)
    if a.lname ~= b.lname then return false end
    return (a.entry.level or a.entry.learnAt or 0) < (b.entry.level or b.entry.learnAt or 0)
  end)
end

function Search.Count()
  if not index then build() end
  return #index
end

-- Everything at once (the window's All page, /woogle <text>): items, quests, NPCs, spells, objects,
-- zones, factions and your lists matching a query, each section ranked by its own search, plus a short
-- mixed top list. An item, quest or spell link (or "quest:<id>") finds just that. Returns
-- { query, sections = { item = {...}, quest = {...}, npc = {...}, spell = {...}, object = {...},
--   zone = {...}, faction = {...}, list = {...} }, more = { [kind] = true when the section hit ALL_LIMIT }, top = {...} }
-- with entries { kind = "item"|"quest"|"npc"|"spell"|"object"|"zone"|"faction"|"list", id = (a zone's key), name, score }.
-- opts.faction ("Alliance"/"Horde") puts your side's quests first.
Search.ALL_LIMIT, Search.ALL_TOP = 100, 6
Search.ALL_KINDS = { "item", "quest", "npc", "spell", "object", "zone", "faction", "list" } -- section order; ties in the top list
function Search.All(query, opts)
  opts = opts or {}
  local out = { query = query, sections = {}, more = {}, top = {} }
  for _, k in ipairs(Search.ALL_KINDS) do out.sections[k] = {} end
  local q = (query or ""):match("^%s*(.-)%s*$")
  if q == "" then return out end
  local LIM = Search.ALL_LIMIT
  local function put(kind, list)
    local s = out.sections[kind]
    for _, r in ipairs(list) do
      s[#s + 1] = { kind = kind, id = r.id, name = r.name, score = r.score or 0 }
    end
    out.more[kind] = #s >= LIM
  end
  local questLink = q:match("|Hquest:(%d+)") or q:match("^quest:(%d+)$")
  if questLink then
    local id = tonumber(questLink)
    if data.quests[id] then put("quest", { { id = id, name = data.quests[id][1], score = 3 } }) end
  elseif q:find("|Hitem:") then
    put("item", Search.Find(q, 1))
  elseif q:find("|Hspell:") then
    put("spell", Search.FindSpells(q, 1))
  else
    put("item", Search.Find(q, LIM))
    put("quest", Search.FindQuests(q, LIM, opts.faction))
    put("npc", Search.FindNpcs(q, LIM))
    put("spell", Search.FindSpells(q, LIM))
    put("object", Search.FindObjects(q, LIM))
    local zones = {}
    for _, z in ipairs(ns.DB.GetZones and ns.DB.GetZones() or {}) do zones[#zones + 1] = { id = z.key, name = z.name } end
    put("zone", Search.Rank(zones, q, LIM))
    local factions = {}
    for _, f in ipairs(ns.DB.GetFactions and ns.DB.GetFactions() or {}) do factions[#factions + 1] = { id = f.id, name = f.name } end
    put("faction", Search.Rank(factions, q, LIM))
    local lists = {}
    for _, l in ipairs(ns.Lists and ns.Lists.All() or {}) do lists[#lists + 1] = { id = l.id, name = l.name } end
    put("list", Search.Rank(lists, q, LIM))
  end
  -- top: the best few across sections. Higher scores first; among equals, each section's best
  -- before any section's second (so the list mixes kinds), sections in ALL_KINDS order.
  local cand = {}
  for ki, k in ipairs(Search.ALL_KINDS) do
    for i, e in ipairs(out.sections[k]) do
      if i > Search.ALL_TOP then break end
      cand[#cand + 1] = { e = e, rank = i, kind = ki }
    end
  end
  table.sort(cand, function(a, b)
    if a.e.score ~= b.e.score then return a.e.score > b.e.score end
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.kind < b.kind
  end)
  for i = 1, math.min(Search.ALL_TOP, #cand) do out.top[i] = cand[i].e end
  return out
end
