-- Name search over the bundled item list plus items only the loot recorder knows.
-- The index is built lazily on first use and rebuilt after Search.Invalidate().
local _, ns = ...
local data = ns.data
local Search = {}
ns.Search = Search

local lower = string.lower
local index -- item search: { ids, lnames, nnames, has, names } (parallel lists, see build), sorted by name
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

-- The query: q (lower-case), nq (normalized), words (nq's words; words.spaced[i] = " " .. word,
-- made once here so scoring an entry builds no strings)
local function queryOf(text)
  local q = lower((text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
  local nq = norm(q)
  local words = { spaced = {} }
  for w in nq:gmatch("%S+") do words[#words + 1] = w words.spaced[#words] = " " .. w end
  return q, nq, words
end

-- lname = lower-case name, nname = normalized name (nil or false: the same as lname, the usual
-- case: only names with punctuation differ). Builds no strings.
local function score(lname, nname, q, nq, words)
  nname = nname or lname
  if lname == q or (nq ~= "" and nname == nq) then return 3 end
  local pos = lname:find(q, 1, true)
  if pos == 1 or (nq ~= "" and nname:find(nq, 1, true) == 1) then return 2 end
  if pos or (nq ~= "" and nname:find(nq, 1, true)) then return 1 end
  if #words == 0 then return nil end
  local spaced = words.spaced
  for i = 1, #words do
    if nname:find(words[i], 1, true) ~= 1 and not nname:find(spaced[i], 1, true) then return nil end
  end
  return 0.5
end
-- an entry's normalized name, or false when it is its lower-case name (letters, digits and single
-- spaces: most names, told apart without building strings)
local function nnameFor(name, lname)
  if not lname:find("[^%w ]") and not lname:find("  ", 1, true) and lname:byte(1) ~= 32 and lname:byte(-1) ~= 32 then return false end
  local n = norm(name)
  return n ~= lname and n or false
end
Search.Score = function(name, query)
  local q, nq, words = queryOf(query)
  local lname = lower(name)
  return score(lname, nnameFor(name, lname), q, nq, words)
end

-- The indexes are parallel lists rather than a table per entry (a table with named fields costs
-- about 370 bytes; 24,000 items and 16,000 NPCs made that 15 MB): ids[i], lnames[i] (lower-case
-- name), has[i]; nnames[i] (normalized name) only where it differs from lnames[i] (punctuation),
-- else nil; names[id] only for names the bundled data lacks (recorded, shared). Sorted by lname,
-- then id.
-- The sort goes first letter by first letter: a sort can't pause (DB.Pause), and many short ones
-- take less time than a long one.
local function byLname(a, b) if a[2] == b[2] then return a[1] < b[1] end return a[2] < b[2] end
local function sortedIndex(list)
  local byFirst, firsts, out = {}, {}, {}
  for _, e in ipairs(list) do
    local c = e[2]:sub(1, 1)
    local l = byFirst[c]
    if not l then l = {} byFirst[c] = l firsts[#firsts + 1] = c end
    l[#l + 1] = e
  end
  table.sort(firsts)
  for _, c in ipairs(firsts) do
    ns.DB.Pause()
    table.sort(byFirst[c], byLname)
    for _, e in ipairs(byFirst[c]) do out[#out + 1] = e end
  end
  return out
end

-- Counts Search.Invalidate calls: a build in slices (Search.Prepare) that was overtaken by one
-- started from names that changed since, and is dropped.
local generation = 0

local function build()
  local started = generation
  local list, extra, names = {}, {}, {}
  local function add(id, name, has)
    local lname = lower(name)
    list[#list + 1] = { id, lname, has, name }
    if not names[lname] or has then names[lname] = id end
  end
  for id, row in pairs(data.items) do add(id, row[1], row[7] ~= nil) ns.DB.Pause() end
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  if rec then
    for id, ri in pairs(rec.AllItems()) do
      if not data.items[id] and type(ri[1]) == "string" then add(id, ri[1], true) extra[id] = ri[1] end
    end
  end
  -- items only other players have recorded (Recorder/Sync.lua)
  for id, ri in pairs(ns.DB.PeerItemNames and ns.DB.PeerItemNames() or {}) do
    if not data.items[id] and not extra[id] and type(ri[1]) == "string" then add(id, ri[1], true) extra[id] = ri[1] end
  end
  local ix = { ids = {}, lnames = {}, nnames = {}, has = {}, names = extra }
  for i, e in ipairs(sortedIndex(list)) do
    ix.ids[i], ix.lnames[i], ix.has[i] = e[1], e[2], e[3]
    ix.nnames[i] = nnameFor(e[4], e[2]) or nil
    ns.DB.Pause()
  end
  if started == generation then index, byName = ix, names end
end
local function itemName(id)
  local row = data.items[id]
  return row and row[1] or (index and index.names[id])
end

function Search.Invalidate()
  index, byName, npcIndex = nil, nil, nil
  generation = generation + 1
end

-- For /woogle mem: { { name, entries }, ... } (entries nil: not built yet)
function Search.MemoryStats()
  return { { "item search", index and #index.ids }, { "NPC search", npcIndex and #npcIndex.ids } }
end

local function nameOf(id)
  local item = ns.DB.GetItem(id)
  return item and item.name
end

-- Accepts an item link, an item id, or free text. Returns an array of { id=, name=, score= }.
function Search.Find(query, limit, pred) -- pred(id): keep only those (before the limit; not ids or links)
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
  if not index then build() end -- (ids and links above don't need it)
  local exact = byName[q]
  if exact and pred and not pred(exact) then exact = nil end
  if exact then results[#results + 1] = { id = exact, name = nameOf(exact), score = 3 } end
  local groups = { [3] = {}, [2] = {}, [1] = {}, [0.5] = {} }
  local ids, lnames, nnames, has = index.ids, index.lnames, index.nnames, index.has
  for i = 1, #ids do
    local id = ids[i]
    if id ~= exact and (not pred or pred(id)) then
      local sc = score(lnames[i], nnames[i], q, nq, words)
      if sc then local g = groups[sc] g[#g + 1] = i end
    end
  end
  -- Items that actually have sources rank above pure catalog entries (then by name: the index
  -- order, so the positions sort as they are).
  local function rank(list, score)
    table.sort(list, function(a, b)
      if has[a] ~= has[b] then return has[a] end
      return a < b
    end)
    for _, i in ipairs(list) do
      if #results >= limit then return end
      results[#results + 1] = { id = ids[i], name = itemName(ids[i]), score = score }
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
      if e.nname == nil then e.nname = nnameFor(e.name or e.lname, e.lname) end
      local sc = score(e.lname, e.nname, q, nq, words)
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
-- Every search index, to be built again on first use (the window, a few minutes after it closes)
function Search.InvalidateQuests() questEntries = nil end -- a quest the data doesn't know was recorded
function Search.ReleaseIndexes() index, byName, npcIndex, questEntries = nil, nil, nil, nil end
local function buildQuestEntries()
  local list = {}
  for qid, row in pairs(data.quests) do
    local lname = lower(row[1])
    list[#list + 1] = { id = qid, name = row[1], lname = lname, nname = nnameFor(row[1], lname), level = row[2] or 0, side = row[4] or 0 }
    ns.DB.Pause()
  end
  -- quests only the recorder knows
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  for qid, q in pairs(rec and rec.AllQuests and rec.AllQuests() or {}) do
    if not data.quests[qid] and q.n then
      local lname = lower(q.n)
      list[#list + 1] = { id = qid, name = q.n, lname = lname, nname = nnameFor(q.n, lname), level = q.l or 0, side = 0 }
    end
  end
  questEntries = list
end
function Search.FindQuests(query, limit, faction)
  local id = tonumber((query or ""):match("^%s*(%d+)%s*$"))
  local known = id and ns.DB.GetQuest(id)
  if known then return { { id = id, name = known.name, score = 3 } } end
  if not questEntries then buildQuestEntries() end
  local mySide = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
  local entries = {}
  for i, e in ipairs(questEntries) do
    entries[i] = { id = e.id, name = e.name, lname = e.lname, nname = e.nname, level = e.level, side = e.side }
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
-- (parallel lists as for items; lsubs[i] / nsubs[i]: the title, lower-case and normalized, only
-- for NPCs that have one)
local function buildNpcIndex()
  local started = generation
  local list, extra = {}, {}
  local function add(id, name, sub)
    if type(name) ~= "string" or name == "" or isJunkNpc(name) then return end
    list[#list + 1] = { id, lower(name), name, type(sub) == "string" and sub ~= "" and sub or nil }
  end
  for id, row in pairs(data.npcs) do add(id, row[1], row[7]) ns.DB.Pause() end
  local rec = ns.Recorder and ns.Recorder.IsReady() and ns.Recorder
  if rec and rec.AllNpcNames then
    for id, n in pairs(rec.AllNpcNames()) do if not data.npcs[id] then add(id, n[1]) extra[id] = n[1] end end
  end
  local mine = rec and rec.AllNpcNames and rec.AllNpcNames() or {}
  for id, n in pairs(ns.DB.PeerNpcNames and ns.DB.PeerNpcNames() or {}) do
    if not data.npcs[id] and not mine[id] then add(id, n[1]) extra[id] = n[1] end
  end
  local ix = { ids = {}, lnames = {}, nnames = {}, lsubs = {}, nsubs = {}, names = extra }
  for i, e in ipairs(sortedIndex(list)) do
    ix.ids[i], ix.lnames[i] = e[1], e[2]
    ix.nnames[i] = nnameFor(e[3], e[2]) or nil
    if e[4] then
      local lsub = lower(e[4])
      ix.lsubs[i], ix.nsubs[i] = lsub, nnameFor(e[4], lsub) or nil
    end
    ns.DB.Pause()
  end
  if started == generation then npcIndex = ix end
end
local function npcName(id)
  local row = data.npcs[id]
  return row and row[1] or (npcIndex and npcIndex.names[id])
end

-- NPC search: name (3/2/1/0.5 as for items), else the title ("mage trainer" finds trainers by
-- <Mage Trainer>, scored 0.25). An id or "trains:<spellId>" (the trainers of a spell) work too.
-- `pred(id)` filters; with an empty query, every NPC passing `pred` is listed (none without one).
-- Returns { {id=, name=, score=}, ... } by score, then name.
function Search.FindNpcs(query, limit, pred)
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
  if not npcIndex then buildNpcIndex() end
  local ix = npcIndex
  local ids, lnames, nnames, lsubs, nsubs = ix.ids, ix.lnames, ix.nnames, ix.lsubs, ix.nsubs
  if q == "" then
    if not pred then return results end
    for i = 1, #ids do if pred(ids[i]) then results[#results + 1] = { id = ids[i], name = npcName(ids[i]), score = 0 } end end
    return results
  end
  local groups = { [3] = {}, [2] = {}, [1] = {}, [0.5] = {}, [0.25] = {} }
  for i = 1, #ids do
    if not pred or pred(ids[i]) then
      local sc = score(lnames[i], nnames[i], q, nq, words)
      if not sc and lsubs[i] and score(lsubs[i], nsubs[i], q, nq, words) then sc = 0.25 end
      if sc then local g = groups[sc] g[#g + 1] = i end
    end
  end
  for _, sc in ipairs({ 3, 2, 1, 0.5, 0.25 }) do
    for _, i in ipairs(groups[sc]) do -- the index is sorted by name already
      if limit and #results >= limit then return results end
      results[#results + 1] = { id = ids[i], name = npcName(ids[i]), score = sc }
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
    if id then -- (an id finds it whatever the filters)
      if e.id == id then return { { id = e.id, name = e.name, score = 3, entry = e } } end
    elseif not pred or pred(e) then
      if e.nname == nil then e.nname = nnameFor(e.name, e.lname) end -- cached on the shared entry: the name never changes
      rows[#rows + 1] = { id = e.id, name = e.name, lname = e.lname, nname = e.nname, entry = e }
    end
  end
  if id then return {} end
  return Search.Rank(rows, query, limit, better)
end

-- Objects: chests, herbs, veins and quest objects (DB.GetObjects). `kind` filters ("chest", "herb",
-- "mining", "quest"; nil or "all" for every kind), `pred(entry)` further.
function Search.FindObjects(query, limit, kind, pred)
  local more = pred
  if kind and kind ~= "all" then pred = function(e) return e.kind == kind and (not more or more(e)) end end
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
  return #index.ids
end

-- Building everything Search.All reads takes most of a second the first time (and again after the
-- indexes were released or invalidated). Search.Prepare(done) builds what is missing a slice per
-- frame (DB.RunInSlices), so the game doesn't freeze, then calls done(); at once when nothing is
-- missing (returns true). Asked again while it runs, only the last `done` is called; without
-- `done` it just gets ready. Search.All itself never waits: it builds what is missing on the spot.
function Search.Ready()
  return index ~= nil and npcIndex ~= nil and questEntries ~= nil and ns.DB.SearchIndexesReady()
end
local preparing, whenReady
function Search.Prepare(done)
  if Search.Ready() then
    if done then done() end
    return true
  end
  whenReady = done or whenReady
  if preparing then return false end
  preparing = true
  ns.DB.RunInSlices(function()
    if not index then build() end
    if not npcIndex then buildNpcIndex() end
    if not questEntries then buildQuestEntries() end
    ns.DB.BuildSearchIndexes()
  end, function()
    local f = whenReady
    preparing, whenReady = nil, nil
    if f then f() end
  end)
  return false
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
    local q = ns.DB.GetQuest(id)
    if q then put("quest", { { id = id, name = q.name, score = 3 } }) end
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
