-- /woogle <text>                               searches everything at once (the All page)
-- /woogle item <item name | link | id>          opens the Items view
-- /woogle lucky <text>                          opens the top result of /woogle <text>
-- /woogle chat <item name | link | id>          prints where an item comes from
-- /woogle npc <name or title>                   opens the NPCs view
-- /woogle zone [name]                           opens the Zones view (no name: the zone you are in)
-- /woogle object [name]                         opens the Objects view (chests, herbs, veins)
-- /woogle spell [name]                          opens the Spells view (trainer spells, recipes)
-- /woogle rep [faction]                         opens the Factions view (where to gain reputation)
-- /woogle lists [name]                          opens the Lists view (your lists, Core/Lists.lua)
-- /woogle tracker                               shows or hides the list tracker (UI/Tracker.lua)
-- /woogle add <item or quest link, item id or name>  puts it on your active list
-- /woogle stats                               data counts
-- /woogle mem [full | clear]                  memory use, caches and indexes (full: collect garbage first; clear: empty them too)
local ADDON, ns = ...
local DB, Search = ns.DB, ns.Search

local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
local function colorName(name, quality)
  return "|cff" .. (QUALITY_HEX[quality or 1] or "ffffff") .. name .. "|r"
end
local function msg(text)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: " .. text)
end
local function fmtChance(c)
  if c < 0 then return "?" end -- a source without a known chance (DB.UNKNOWN_CHANCE)
  if c >= 10 then return string.format("%d%%", math.floor(c + 0.5)) end
  if c >= 1 then return string.format("%.1f%%", c) end
  -- world drops (loot pools) go far below 0.01%: "0.004%", not "0.00%"
  if c >= 0.01 or c <= 0 then return string.format("%.2f%%", c) end
  if c >= 0.001 then return string.format("%.3f%%", c) end
  return "<0.001%"
end

-- "12% (you 3/25)" when your own loot is the source of the rate, "12%" otherwise
local function chanceText(s)
  local c = fmtChance(s.chance)
  if s.fromRecord then return "|cff33ccff" .. c .. " (you " .. (s.seen or 0) .. "/" .. (s.looted or 0) .. ")|r" end
  if s.fromCommunity then return "|cff40e0d0" .. c .. " (" .. (s.cPlayers or 0) .. " players " .. (s.cSeen or 0) .. "/" .. (s.cLooted or 0) .. ")|r" end
  return c
end

local function describeSource(s, isObject)
  if isObject then
    local o = DB.GetObject(s.id)
    if not o then return "object " .. s.id end
    return string.format("%s (%s) %s", o.name, DB.DescribeLocation(o), chanceText(s))
  end
  local n = DB.GetNpc(s.id)
  if not n then return "npc " .. s.id end
  local lvl = n.minLevel == n.maxLevel and tostring(n.minLevel) or (n.minLevel .. "-" .. n.maxLevel)
  local rank = n.rankName ~= "" and (" " .. n.rankName) or ""
  local quest = s.quest and " |cffffff00(quest)|r" or ""
  local friendly = (s.farmable == false) and " |cff888888(friendly)|r" or ""
  return string.format("%s [%s%s] (%s) %s%s%s", n.name, lvl, rank, DB.DescribeLocation(n), chanceText(s), quest, friendly)
end

local function recorderCommand(args)
  local R = ns.Recorder
  if not R or not R.IsReady() then msg("loot recorder not loaded yet") return end
  if args == "on" or args == "off" then
    R.SetEnabled(args == "on")
    msg("loot recorder " .. (args == "on" and "|cff33ff99on|r" or "|cffff5555off|r"))
    return
  end
  if args == "reset" then
    msg("this deletes everything the recorder has stored. Type |cffffd100/woogle recorder reset confirm|r to do it.")
    return
  end
  if args == "reset confirm" then
    R.Reset()
    msg("loot recorder data cleared")
    return
  end
  local s = R.Stats()
  msg(string.format("loot recorder is %s: %d corpses from %d mobs, %d objects, %d items seen.",
    s.enabled and "|cff33ff99on|r" or "|cffff5555off|r", s.corpses or 0, s.npcs or 0, s.objects or 0, s.items or 0))
  msg(string.format("  %d mobs and %d items not in the bundled data. Your rate replaces the Classic one after %d corpses.",
    s.newNpcs or 0, s.newItems or 0, R.MIN_SAMPLES))
  msg(string.format("  %d vendors visited, %d items on sale recorded; %d Forever quests seen.", s.vendors or 0, s.vendorItems or 0, s.quests or 0))
  if (s.catches or 0) > 0 then msg(string.format("  %d fishing catches in %d zones.", s.catches, s.fishingZones or 0)) end
  local disc = {}
  for reaction, k in pairs(R.Discounts and R.Discounts() or {}) do
    disc[#disc + 1] = { reaction, (DB.STANDING[reaction] or reaction) .. " " .. math.floor((1 - k) * 100 + 0.5) .. "%" }
  end
  table.sort(disc, function(a, b) return a[1] < b[1] end)
  if #disc > 0 then
    local parts = {}
    for i, d in ipairs(disc) do parts[i] = d[2] end
    msg("  reputation discounts seen: " .. table.concat(parts, ", ") .. " (prices are shown before discount)")
  end
  msg("  /woogle recorder on | off | reset")
end

local function showItem(id, maxRows)
  local item = DB.GetItem(id)
  if not item then msg("unknown item " .. tostring(id)) return end
  maxRows = maxRows or 10
  msg(string.format("%s |cff888888(id %d, ilvl %d)|r", colorName(item.name, item.quality), id, item.itemLevel or 0))
  local shown = false
  for _, kind in ipairs({ { "drops", "Dropped by", false }, { "objs", "Contained in", true }, { "skin", "Skinned from", false }, { "pick", "Pickpocketed from", false } }) do
    local list, more = DB.GetSources(id, kind[1])
    if list and #list > 0 then
      shown = true
      if not kind[3] then list = DB.SortSources(list) end
      msg(string.format("  |cffffd100%s|r (%d%s):", kind[2], #list, more > 0 and (", " .. DB.UnlistedNote(more, #list)) or ""))
      for i = 1, math.min(maxRows, #list) do
        msg("    " .. describeSource(list[i], kind[3]))
      end
      if #list > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #list - maxRows, id)) end
    end
    if kind[1] == "drops" and item.hasPool then
      -- world drop: one line per loot pool rather than hundreds of mobs
      local pools = DB.GetItemPools(id)
      local mobs = #(DB.GetSources(id, "pool") or {})
      shown = true
      msg(string.format("  |cffffd100World drop|r (%d mobs in %d loot %s):", mobs, #pools, #pools == 1 and "pool" or "pools"))
      -- kills of these mobs counted together (yours, else with other players') scale the chances
      local v = (DB.GetSources(id, "pool") or {}).summary
      local ratio = v and v.ratio or 1
      local tint = v and (v.source == "own" and "|cff33ccff" or v.source == "community" and "|cff40e0d0") or ""
      for i = 1, math.min(maxRows, #pools) do
        local p = pools[i]
        local lo, hi = fmtChance(p.low * ratio), fmtChance(p.high * ratio)
        msg(string.format("    %s, %d mobs: %s%s%s per kill%s", p.pool.label, #p.pool.mobs, tint, lo, hi ~= lo and ("-" .. hi) or "", tint ~= "" and "|r" or ""))
      end
      if v and v.own.corpses > 0 then msg("    |cff33ccffYou: " .. DB.DescribePoolCounts(v.own) .. "|r") end
      if v and v.all.corpses > v.own.corpses then msg("    |cff40e0d0With " .. v.players .. " players: " .. DB.DescribePoolCounts(v.all) .. "|r") end
      if v and v.ratio then msg(string.format("    chances x%.2f from these kills", v.ratio)) end
    end
  end
  local vendors, hidden = DB.GetVendors(id)
  if #vendors > 0 then
    shown = true
    vendors = DB.SortVendors(vendors)
    msg(string.format("  |cffffd100Sold by|r (%d%s):", #vendors, hidden > 0 and (", " .. hidden .. " no longer sell it") or ""))
    for i = 1, math.min(maxRows, #vendors) do
      local v = vendors[i]
      local n = v.npc
      local price = DB.FormatVendorPrice(v)
      if v.estimated then price = "~" .. price end
      if v.fromSeen and not v.discounted then price = price .. " |cff33ccff(seen)|r" end
      local paid = DB.DescribePaid(v)
      if paid and v.discounted then price = price .. " |cff888888(" .. paid .. ")|r" end
      local extra = {}
      if v.limited then extra[#extra + 1] = "limited" .. (v.maxCount and (" " .. v.maxCount) or "") end
      if v.requirement then extra[#extra + 1] = v.requirement end
      if v.otherFaction then extra[#extra + 1] = "other faction" end
      msg(string.format("    %s (%s) %s%s", n and n.name or ("npc " .. v.id), n and DB.DescribeLocation(n) or "?", price,
        #extra > 0 and (" |cff888888" .. table.concat(extra, ", ") .. "|r") or ""))
    end
    if #vendors > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #vendors - maxRows, id)) end
  end
  local madeBy = DB.GetCreatedBy(id)
  if madeBy and #madeBy > 0 then
    shown = true
    msg(string.format("  |cffffd100Created by|r (%d recipes):", #madeBy))
    for i = 1, math.min(maxRows, #madeBy) do
      local r = DB.GetRecipe(madeBy[i].id)
      if r then
        local skill = r.learnAt and (" " .. r.learnAt) or ""
        local tag = r.isNewInForever and " |cff33ff99New|r" or (r.isSoD and " |cff888888SoD|r" or "")
        local teach = r.teachItem and DB.GetItem(r.teachItem)
        msg(string.format("    %s |cff888888(%s%s)|r%s%s", r.name, r.profession, skill, tag, teach and (" from " .. colorName(teach.name, teach.quality)) or ""))
      end
    end
  end
  local used = DB.GetUsedIn(id)
  if used and #used > 0 then
    msg(string.format("  |cffffd100Used in|r (%d recipes):", #used))
    for i = 1, math.min(maxRows, #used) do
      local r = DB.GetRecipe(used[i].id)
      if r then
        local made = r.createdItem and DB.GetItem(r.createdItem)
        local skill = r.learnAt and (" " .. r.learnAt) or ""
        local tag = r.isNewInForever and " |cff33ff99New|r" or (r.isSoD and " |cff888888SoD|r" or "")
        msg(string.format("    %s x%d |cff888888(%s%s)|r%s", made and colorName(made.name, made.quality) or r.name, used[i].count, r.profession, skill, tag))
      end
    end
    if #used > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #used - maxRows, id)) end
  end
  local fished = DB.GetFished(id)
  if #fished > 0 then
    shown = true
    msg(string.format("  |cffffd100Fished|r (%d places):", #fished))
    for i = 1, math.min(maxRows, #fished) do
      local f = fished[i]
      msg(string.format("    %s%s %s", f.name, f.zoneName and f.zoneName ~= f.name and (" (" .. f.zoneName .. ")") or "", chanceText(f)))
    end
    if #fished > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #fished - maxRows, id)) end
  end
  local function itemList(title, list, more)
    if not list or #list == 0 then return end
    shown = true
    msg(string.format("  |cffffd100%s|r (%d%s):", title, #list, (more or 0) > 0 and (", " .. DB.UnlistedNote(more, #list)) or ""))
    for i = 1, math.min(maxRows, #list) do
      local x = list[i]
      local it = DB.GetItem(x.id)
      local count = DB.FormatCount(x.min, x.max)
      msg(string.format("    %s%s %s", it and colorName(it.name, it.quality) or ("item " .. x.id), count ~= "" and (" x" .. count) or "", fmtChance(x.chance)))
    end
    if #list > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #list - maxRows, id)) end
  end
  itemList("Found in", DB.GetFoundIn(id))
  itemList("Contents", DB.GetContents(id))
  local de, deDesc = DB.GetDisenchant(id)
  itemList("Disenchants into" .. (deDesc and (" |cff888888(" .. deDesc .. ")|r") or ""), de)
  local deFrom = DB.GetDisenchantedFrom(id)
  if deFrom and #deFrom > 0 then
    shown = true
    msg(string.format("  |cffffd100Disenchanted from|r (%d groups):", #deFrom))
    for i = 1, math.min(maxRows, #deFrom) do
      local g = deFrom[i]
      local count = DB.FormatCount(g.min, g.max)
      msg(string.format("    %s%s %s", g.description, count ~= "" and (" x" .. count) or "", fmtChance(g.chance)))
    end
  end
  if item.eventName then msg("  |cffff9933Only during " .. item.eventName .. "|r") end
  local quests = DB.QuestsForItem(id)
  if #quests > 0 then
    shown = true
    msg(string.format("  |cffffd100Quests|r (%d):", #quests))
    for i = 1, math.min(maxRows, #quests) do
      local q = DB.GetQuest(quests[i].id)
      local chain = q and DB.ChainLabel(q.id)
      if q then msg(string.format("    %s |cff888888[%d]%s (%s)|r %s", q.name, q.level, chain and (" " .. chain) or "", q.zoneName or "?", quests[i].rel)) end
    end
  end
  if not shown then msg("  no known source (drop, container, fishing, vendor, recipe or quest)") end
end

local function giverNames(g)
  local parts = {}
  for _, id in ipairs(g.npcs) do local n = DB.GetNpc(id) parts[#parts + 1] = (n and n.name or ("npc " .. id)) .. " (" .. (n and DB.DescribeLocation(n) or "?") .. ")" end
  for _, id in ipairs(g.objects) do local o = DB.GetObject(id) parts[#parts + 1] = (o and o.name or ("object " .. id)) end
  for _, id in ipairs(g.items) do local it = DB.GetItem(id) parts[#parts + 1] = (it and colorName(it.name, it.quality) or ("item " .. id)) end
  return #parts > 0 and table.concat(parts, ", ") or "unknown"
end

local function showQuest(id)
  local q = DB.GetQuest(id)
  if not q then msg("unknown quest " .. tostring(id)) return end
  local chain = DB.ChainLabel(id)
  msg(string.format("|cffffd100%s|r |cff888888(quest %d, level %d, requires %d, %s, %s%s)|r%s", q.name, id, q.level, q.reqLevel,
    q.sideName, q.zoneName or "?", chain and (", " .. chain .. " in chain") or "", (q.isNewInForever and " |cff33ff99New|r" or "") .. DB.QuestTags(q)))
  msg("  Starts: " .. giverNames(q.starts))
  msg("  Ends: " .. giverNames(q.ends))
  if q.text then msg("  " .. q.text) end
  for _, o in ipairs(q.objectives) do
    local name
    if o.kind == "npc" then local n = DB.GetNpc(o.id) name = n and n.name
    elseif o.kind == "object" then local ob = DB.GetObject(o.id) name = ob and ob.name
    elseif o.kind == "item" then local it = DB.GetItem(o.id) name = it and colorName(it.name, it.quality)
    else name = (ns.data.factions[o.id] or ("faction " .. o.id)) .. " reputation" end
    msg(string.format("  - %s%s", name or (o.kind .. " " .. o.id), (o.count or 0) > 0 and (" x" .. o.count) or ""))
  end
  if q.xp then msg("  Experience: " .. q.xp) end
  if #q.rewards > 0 then
    local parts = {}
    for _, r in ipairs(q.rewards) do
      local it = DB.GetItem(r.id)
      parts[#parts + 1] = (r.kind == "choice" and "choice: " or "") .. (it and colorName(it.name, it.quality) or ("item " .. r.id)) .. (r.count > 1 and (" x" .. r.count) or "")
    end
    msg("  Rewards: " .. table.concat(parts, ", "))
  end
  local chain = DB.GetQuestChain(id)
  for _, e in ipairs(chain.before) do local p = DB.GetQuest(e.id) msg(string.format("  before (%s): %s", e.rel, p and p.name or e.id)) end
  for _, e in ipairs(chain.after) do local p = DB.GetQuest(e.id) msg(string.format("  after (%s): %s", e.rel, p and p.name or e.id)) end
end

local function questCommand(query)
  local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
  local results = Search.FindQuests(query, 8, faction)
  if #results == 0 then msg("no quest matches '" .. query .. "'") return end
  -- one exact match opens it; several (a chain of same-named quests) are listed
  local exact = 0
  for _, r in ipairs(results) do if r.score == 3 then exact = exact + 1 end end
  if exact == 1 or #results == 1 then showQuest(results[1].id) return end
  msg("quests matching '" .. query .. "':")
  for _, r in ipairs(results) do
    local q = DB.GetQuest(r.id)
    local chain = DB.ChainLabel(r.id)
    msg(string.format("  %s |cff888888[%d]%s %s, %s (%d)|r%s", q.name, q.level, chain and (" " .. chain) or "", q.sideName, q.zoneName or "?", r.id, DB.QuestTags(q)))
  end
end

-- /woogle add: an item or quest (link, item id, or the best match of an item name) onto your active
-- list; a first list is made if you have none.
local function addCommand(arg)
  local L = ns.Lists
  local kind, id
  if ns.Lookup then kind, id = ns.Lookup.Parse(arg) end
  if not kind and arg:find("|Hspell:") then kind, id = "spell", tonumber(arg:match("|Hspell:(%d+)")) end
  if not kind and arg:match("^%d+$") then kind, id = "item", tonumber(arg) end
  if not kind and arg ~= "" and ns.Search then
    local found = ns.Search.Find(arg, 1)
    if found[1] then kind, id = "item", found[1].id end
  end
  local thing = kind == "item" and DB.GetItem(id) or kind == "quest" and DB.GetQuest(id) or kind == "spell" and DB.GetSpell(id) or nil
  if not thing then msg("nothing to add: give an item, quest or spell link, an item id or an item name") return end
  local l = L.Active() or L.Create("My list")
  if not l then return end
  local _, added = L.Add(l.id, kind, id)
  msg(string.format(added and "added %s to %s" or "%s is already on %s", thing.name, l.name))
end

-- /woogle mem [full | clear]: Woogle's memory, the decode caches and indexes built so far.
-- Plain: the figure now, garbage the game has yet to collect included. "full" runs a full garbage
-- collection first and shows what is really in use; that covers every addon and freezes the game
-- for a moment, so only when asked. "clear" empties the caches and releases the indexes
-- (DB.ReleaseIndexes, Search.ReleaseIndexes), as closing the window does after a few minutes,
-- then does the same.
local function addonMemory()
  local update = UpdateAddOnMemoryUsage or (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage)
  local get = GetAddOnMemoryUsage or (C_AddOns and C_AddOns.GetAddOnMemoryUsage)
  if update and get then
    local ok = pcall(update)
    local okGet, kb = pcall(get, ADDON)
    if ok and okGet and type(kb) == "number" then return kb, "Woogle" end
  end
  local ok, kb = pcall(collectgarbage, "count") -- (KB) without the client's per-addon count
  return ok and kb or nil, "all addons"
end
local function fmtMB(kb) return kb and string.format("%.1f MB", kb / 1024) or "unknown" end
local function statLine(list)
  local parts = {}
  for _, s in ipairs(list) do if s[2] and s[2] > 0 then parts[#parts + 1] = s[1] .. " " .. s[2] end end
  return #parts > 0 and table.concat(parts, ", ") or "none"
end
local function memCommand(arg)
  local before, who = addonMemory()
  if arg == "clear" then DB.ReleaseIndexes() Search.ReleaseIndexes() ns.MyData.Release() end
  if arg == "clear" or arg == "full" then
    pcall(collectgarbage, "collect")
    msg(string.format("%s: %s in use (%s before %s)", who, fmtMB((addonMemory())), fmtMB(before),
      arg == "clear" and "freeing what it had loaded" or "clearing out leftovers"))
  else
    msg(string.format("%s: %s in use, counting leftovers the game hasn't cleared out yet", who, fmtMB(before)))
  end
  local caches, indexes = DB.MemoryStats()
  for _, s in ipairs(Search.MemoryStats()) do indexes[#indexes + 1] = s end
  msg("caches (entries): " .. statLine(caches))
  msg("indexes built: " .. statLine(indexes))
  local cleanup = ns.UI and ns.UI.CleanupStatus and ns.UI.CleanupStatus() -- when it happens by itself
  if cleanup then msg(cleanup) end
  -- what the other forms do, a line each
  if arg == "" then msg("|cffffd100/woogle mem full|r: clears out the leftovers first, to show what Woogle really needs") end
  if arg ~= "clear" then
    msg("|cffffd100/woogle mem clear|r: also frees the data Woogle has loaded; it loads again when you next need it")
    msg("The game pauses for a moment. Your recorded data and settings are never touched.")
  end
end

-- /woogle help: one line per command, in groups; the command in gold, what it does in white
local HELP = {
  { "Search", {
    { "/woogle", "open or close the window" },
    { "/woogle <text>", "search everything: items, quests, NPCs, spells, objects, zones, factions, lists" },
    { "/woogle lucky <text>", "open the top result" },
    { "/woogle chat <item>", "print where an item comes from to chat (chat quest <name>: a quest)" },
  } },
  { "Open a view", {
    { "/woogle item <name, link or id>", "Items" },
    { "/woogle quest <name>", "Quests" },
    { "/woogle npc <name or title>", "NPCs" },
    { "/woogle zone [name]", "Zones (no name: the zone you are in)" },
    { "/woogle object [name]", "Objects: chests, herbs, veins" },
    { "/woogle spell [name]", "Spells: trainer spells and recipes" },
    { "/woogle rep [faction]", "Factions: where to gain reputation" },
    { "/woogle events [name]", "World events: what's on now and next, and what each brings" },
    { "/woogle export", "copy what you recorded into the Woogle Export addon's file, to send in" },
    { "/woogle news", "what changed in each version (the window's What's new page)" },
    { "/woogle welcome", "the first-time setup again: what Woogle does, a few choices, commands" },
    { "/woogle data [name]", "My Data: everything you have recorded (also /woogle loot)" },
    { "/woogle lists [name]", "your lists" },
  } },
  { "Lists", {
    { "/woogle add <link or name>", "put an item, quest or spell on your active list" },
    { "/woogle tracker", "show or hide the list tracker" },
  } },
  { "Settings and info", {
    { "/woogle options", "open the options" },
    { "/woogle minimap", "show or hide the minimap button" },
    { "/woogle reset", "restore the window's default size and position" },
    { "/woogle recorder [on or off]", "loot and vendor recorder status, or turn it on or off" },
    { "/woogle sync", "what other players shared (sync forget <name>: remove one)" },
    { "/woogle stats", "data counts" },
    { "/woogle mem [full | clear]", "memory use (full: leftovers cleared out first, clear: also free what is loaded)" },
  } },
}
local function showHelp()
  msg("commands (/woo works too):")
  for _, group in ipairs(HELP) do
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ccff" .. group[1] .. "|r")
    for _, c in ipairs(group[2]) do
      DEFAULT_CHAT_FRAME:AddMessage("  |cffffd100" .. c[1] .. "|r  " .. c[2])
    end
  end
end

local function handler(input)
  input = (input or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if input == "help" then showHelp() return end
  local syncArgs = input:match("^sync%s*(.*)$")
  if syncArgs then
    local S, O = ns.Sync, ns.Options
    if not S then msg("sharing is not available") return end
    local who = syncArgs:match("^forget%s+(.+)$")
    if who then
      local n = S.Forget(who)
      msg(n > 0 and string.format("forgot %d player%s' data", n, n == 1 and "'s" or "s") or ("no stored data matches '" .. who .. "'"))
      return
    end
    if syncArgs == "hello" then
      if S.HelloAll then S.HelloAll() msg("said hello to your guild and group") end
      return
    end
    local on = function(key) return O and O.Get(key) and "|cff33ff99on|r" or "|cffff5555off|r" end
    msg(string.format("sharing your data: %s%s, using others': %s, minimum players: %d", on("syncShare"),
      O and O.Get("syncAnonymous") and " (anonymous)" or "", on("syncUse"), O and O.Get("syncMinPlayers") or 2))
    local status = S.Status and S.Status() or { peers = S.List(), queued = 0 }
    local list = status.peers
    if #list == 0 then
      msg("  no other players' data stored yet")
    else
      msg(string.format("  %d players' data stored:", #list))
      local now = time and time() or 0
      for i = 1, math.min(10, #list) do
        local p = list[i]
        local ago = p.heard > 0 and math.floor((now - p.heard) / 3600) or nil
        msg(string.format("    %s: %d sources, %d vendors%s%s", p.name, p.sources, p.vendors,
          ago and (ago < 1 and ", today" or (", " .. ago .. "h ago")) or "",
          p.version and (" (Woogle " .. p.version .. ")") or ""))
      end
      if #list > 10 then msg(string.format("    ... and %d more", #list - 10)) end
    end
    if (status.queued or 0) > 0 then msg(string.format("  %d messages waiting to send (out of combat, outside instances)", status.queued)) end
    msg("  /woogle sync forget <name> | forget all | hello   (options: /woogle options)")
    if O and O.BETA_NOTE then msg("  " .. O.BETA_NOTE) end
    return
  end
  if input == "options" or input == "config" then
    if not (ns.Options and ns.Options.Open()) then msg("the options page is not available in this client") return end
    if ns.Options.panelErrors then
      msg(string.format("%d options could not be added to the page (last: %s). Please report this.", ns.Options.panelErrors, ns.Options.lastPanelError or "?"))
    end
    return
  end
  if input == "reset" then
    if not (ns.UI and ns.UI.ResetLayout) then msg("the window is not available") return end
    ns.UI.ResetLayout()
    msg("window size, position and sidebar width reset")
    return
  end
  if input == "tracker" then
    if not ns.Tracker then msg("the list tracker is not available") return end
    local on = ns.Tracker.Toggle()
    local n = #ns.Lists.Tracked()
    msg(on and (n > 0 and "list tracker shown" or "list tracker on: track a list from its right-click menu in the Lists view")
      or "list tracker hidden (/woogle tracker shows it again)")
    return
  end
  if input == "minimap" then
    if not ns.MinimapButton then msg("the minimap button is not available") return end
    local shown = ns.MinimapButton.Toggle()
    msg(shown and "minimap button shown" or "minimap button hidden (/woogle minimap shows it again)")
    return
  end
  local zoneQuery = input == "zone" and "" or input:match("^zone%s+(.+)$")
  if zoneQuery then
    if ns.UI and ns.UI.OpenZones then ns.UI.OpenZones(zoneQuery) else msg("the window is not available") end
    return
  end
  local objectQuery = (input == "object" or input == "objects") and "" or input:match("^objects?%s+(.+)$")
  if objectQuery then
    if ns.UI and ns.UI.OpenObjects then ns.UI.OpenObjects(objectQuery) else msg("the window is not available") end
    return
  end
  local spellQuery = (input == "spell" or input == "spells") and "" or input:match("^spells?%s+(.+)$")
  if spellQuery then
    if ns.UI and ns.UI.OpenSpells then ns.UI.OpenSpells(spellQuery) else msg("the window is not available") end
    return
  end
  local repQuery = (input == "rep" or input == "faction" or input == "factions") and ""
    or input:match("^rep%s+(.+)$") or input:match("^factions?%s+(.+)$")
  if repQuery then
    if ns.UI and ns.UI.OpenFactions then ns.UI.OpenFactions(repQuery) else msg("the window is not available") end
    return
  end
  if input == "welcome" or input == "setup" then
    if ns.Welcome and ns.Welcome.Open then ns.Welcome.Open() else msg("the setup is not available") end
    return
  end
  if input == "news" or input == "whatsnew" or input == "changes" then
    if ns.UI and ns.UI.OpenPage then ns.UI.OpenPage("news") else msg("the window is not available") end
    return
  end
  if input == "export" then
    if ns.Export then ns.Export.Run() end
    return
  end
  local eventQuery = (input == "events" or input == "event") and "" or input:match("^events?%s+(.+)$")
  if eventQuery then
    if ns.UI and ns.UI.OpenEvents then ns.UI.OpenEvents(eventQuery) else msg("the window is not available") end
    return
  end
  local addArg = input:match("^add%s+(.+)$")
  if addArg then addCommand(addArg) return end
  local listsQuery = (input == "list" or input == "lists") and "" or input:match("^lists?%s+(.+)$")
  if listsQuery then
    if ns.UI and ns.UI.OpenLists then ns.UI.OpenLists(listsQuery) else msg("the window is not available") end
    return
  end
  local npcQuery = input:match("^npc%s*(.*)$")
  if npcQuery then
    if ns.UI and ns.UI.OpenNpcs then ns.UI.OpenNpcs(npcQuery) else msg("the window is not available") end
    return
  end
  local lootQuery = input:match("^loot%s*(.*)$") or input:match("^data%s+(.*)$") or (input == "data" and "") or nil
  if lootQuery then
    if ns.UI then ns.UI.OpenLoot(lootQuery) else msg("the window is not available") end
    return
  end
  local chatQuest = input:match("^chat%s+quest%s+(.+)$")
  if chatQuest then questCommand(chatQuest) return end
  local questQuery = input:match("^quest%s*(.*)$")
  if questQuery then
    if ns.UI and ns.UI.OpenQuests then ns.UI.OpenQuests(questQuery)
    elseif questQuery ~= "" then questCommand(questQuery) end
    return
  end
  local memArg = input:match("^mem%s*(.*)$")
  if memArg and (memArg == "" or memArg == "full" or memArg == "clear") then memCommand(memArg) return end
  local recArgs = input:match("^recorder%s*(.*)$")
  if recArgs then
    recorderCommand((recArgs:gsub("%s+$", "")))
    return
  end
  if input == "" then
    if ns.UI then ns.UI.Toggle() else msg("usage: /woogle <item name|link|id>") end
    return
  end
  local chatQuery = input:match("^chat%s+(.+)$")
  local itemQuery = input:match("^item%s*(.*)$")
  if ns.UI and itemQuery then ns.UI.Open(itemQuery) return end
  local luckyQuery = input:match("^lucky%s+(.+)$")
  if ns.UI and luckyQuery then ns.UI.Lucky(luckyQuery) return end
  if ns.UI and not chatQuery and input ~= "stats" then
    ns.UI.OpenAll(input)
    return
  end
  input = chatQuery or input
  if input == "stats" then
    local c, m = DB.Stats()
    msg(string.format("data build %s (Forever %s): %d items, %d with drop sources, %d NPCs (%d with spawns), %d objects",
      DB.BuiltDate(true), m.foreverBuild or "?", c.items or 0, c.itemsWithAnySource or 0, c.npcs or 0, c.npcWithSpawns or 0, c.objects or 0))
    return
  end
  local results = Search.Find(input, 8)
  if #results == 0 then msg("nothing found for '" .. input .. "'") return end
  if results[1].score == 3 or #results == 1 then
    showItem(results[1].id)
  else
    msg("matches for '" .. input .. "' (use the exact name or id):")
    for _, r in ipairs(results) do
      local item = DB.GetItem(r.id)
      msg(string.format("  %s |cff888888(%d)|r%s", colorName(item.name, item.quality), r.id, item.hasDrops and "" or " |cff666666no drops|r"))
    end
  end
end

SLASH_WOOGLE1 = "/woogle"
SLASH_WOOGLE2 = "/woo"
SLASH_WOOGLE3 = "/dropper" -- the addon's former name, kept so old macros keep working
SlashCmdList.WOOGLE = handler

ns.ShowItem = showItem
ns.ShowQuest = showQuest
