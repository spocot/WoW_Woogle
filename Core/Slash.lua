-- /woogle <item name | item link | item id>   prints where an item comes from
-- /woogle npc <name>                          not yet
-- /woogle stats                               data counts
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
  if c >= 10 then return string.format("%d%%", math.floor(c + 0.5)) end
  if c >= 1 then return string.format("%.1f%%", c) end
  return string.format("%.2f%%", c)
end

-- "12% (you 3/25)" when your own loot is the source of the rate, "12%" otherwise
local function chanceText(s)
  local c = fmtChance(s.chance)
  if s.fromRecord then return "|cff33ccff" .. c .. " (you " .. (s.seen or 0) .. "/" .. (s.looted or 0) .. ")|r" end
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
      msg(string.format("  |cffffd100%s|r (%d%s):", kind[2], #list, more > 0 and (" shown, +" .. more .. " rarer") or ""))
      for i = 1, math.min(maxRows, #list) do
        msg("    " .. describeSource(list[i], kind[3]))
      end
      if #list > maxRows then msg(string.format("    ... %d more (/woogle %d opens the full list)", #list - maxRows, id)) end
    end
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
  if not shown then msg("  no known drop, container, skinning or pickpocket source (vendor/quest/crafted?)") end
end

local function handler(input)
  input = (input or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if input == "help" then
    msg("usage: /woogle [item name|link|id] opens the window  |  /woogle loot [mob] opens My Loot  |  /woogle chat <query> prints to chat  |  /woogle stats  |  /woogle recorder")
    return
  end
  local lootQuery = input:match("^loot%s*(.*)$")
  if lootQuery then
    if ns.UI then ns.UI.OpenLoot(lootQuery) else msg("the window is not available") end
    return
  end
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
  if ns.UI and not chatQuery and input ~= "stats" then
    ns.UI.Open(input)
    return
  end
  input = chatQuery or input
  if input == "stats" then
    local c, m = DB.Stats()
    msg(string.format("data build %s (Forever %s): %d items, %d with drop sources, %d NPCs (%d with spawns), %d objects",
      m.generated or "?", m.foreverBuild or "?", c.items or 0, c.itemsWithAnySource or 0, c.npcs or 0, c.npcWithSpawns or 0, c.objects or 0))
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
