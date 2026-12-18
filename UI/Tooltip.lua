-- Adds "Dropped by" and "Sold by" lines to item tooltips (modern TooltipDataProcessor API), plus
-- where an item is fished or found when nothing drops or sells it. What shows is set in
-- Options > AddOns > Woogle (UI/Options.lua).
local _, ns = ...
local DB = ns.DB

local function opt(key) return ns.Options and ns.Options.Get(key) end

local function addVendors(tooltip, id, max)
  local list = DB.GetVendors(id)
  if #list == 0 then return end
  list = DB.SortVendors(list)
  tooltip:AddLine("|cff33ccffSold by|r", 1, 1, 1)
  for i = 1, math.min(max, #list) do
    local v = list[i]
    local n = v.npc
    local name = (n and n.name or ("npc " .. v.id)) .. " |cff888888(" .. (n and DB.DescribeLocation(n) or "?") .. ")|r"
    if v.limited then name = name .. " |cffffff00limited|r" end
    tooltip:AddDoubleLine("  " .. name, (v.estimated and "~" or "") .. DB.FormatVendorPrice(v), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  if #list > max then tooltip:AddLine("  |cff666666+" .. (#list - max) .. " more: /woogle " .. id .. "|r") end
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

local OTHER_LINES = 2 -- "Fished" / "Found in"

-- rate colour: blue = your own loot, teal = pooled with other players, white = Classic data
local function rateColor(s)
  if s.fromRecord then return 0.2, 0.8, 1 end
  if s.fromCommunity then return 0.25, 0.88, 0.82 end
  return 1, 1, 1
end

-- Woogle's lines for an item tooltip, added to `tooltip` (the game's, or a recorder: itemLines)
local function addItemLines(tooltip, id, atMerchant)
  local item = DB.GetItem(id)
  if not item then return end
  local list, more = DB.GetSources(id, "drops")
  local hasDrops = list ~= nil and #list > 0
  local showDrops = hasDrops and opt("tipDrops") ~= false
  -- a world drop: the loot pools it is in, one line each (they hold hundreds of mobs)
  local pools = item.hasPool and opt("tipDrops") ~= false and DB.GetItemPools(id) or nil
  -- the vendor lines skip an open merchant window by default (the item is right there)
  local showVendors = item.hasVendors and opt("tipVendors") ~= false and (not atMerchant or opt("tipVendorsAtMerchant") == true)
  -- nothing drops or sells it: say where it is fished or which container holds it instead
  local other = not hasDrops and not item.hasPool and not item.hasVendors and opt("tipOther") ~= false
  local fished = other and item.hasFished and DB.GetFished(id) or nil
  local foundIn = other and not fished and item.hasFoundIn and DB.GetFoundIn(id) or nil
  local event = item.eventName and opt("tipEvent") ~= false and item.eventName or nil
  -- your lists it is on (Core/Lists.lua), with how many you have of how many you want
  local onLists = opt("tipLists") ~= false and ns.Lists and ns.Lists.Containing("item", id) or nil
  if onLists and #onLists == 0 then onLists = nil end
  if not showDrops and not pools and not showVendors and not fished and not foundIn and not event and not onLists then return end
  tooltip:AddLine(" ")
  if onLists then
    local parts = {}
    for _, x in ipairs(onLists) do
      parts[#parts + 1] = x.list.name .. (x.entry.goal and (" (" .. (ns.Lists.Progress(x.entry)) .. ")") or "")
    end
    tooltip:AddLine("|cffffd100On your list:|r " .. table.concat(parts, ", "), 1, 1, 1, true)
  end
  if event then tooltip:AddLine("|cffff9933Only during " .. event .. "|r") end
  if showVendors then addVendors(tooltip, id, opt("tipVendorLines") or 2) end
  if fished and #fished > 0 then
    tooltip:AddLine("|cff33ccffFished|r", 1, 1, 1)
    for i = 1, math.min(OTHER_LINES, #fished) do
      local f = fished[i]
      tooltip:AddDoubleLine("  " .. f.name .. (f.zoneName and f.zoneName ~= f.name and (" |cff888888(" .. f.zoneName .. ")|r") or ""),
        fmtChance(f.chance), 0.8, 0.8, 0.8, rateColor(f))
    end
    if #fished > OTHER_LINES then tooltip:AddLine("  |cff666666+" .. (#fished - OTHER_LINES) .. " more: /woogle " .. id .. "|r") end
  end
  if foundIn and #foundIn > 0 then
    tooltip:AddLine("|cff33ccffFound in|r", 1, 1, 1)
    for i = 1, math.min(OTHER_LINES, #foundIn) do
      local c = DB.GetItem(foundIn[i].id)
      tooltip:AddDoubleLine("  " .. (c and c.name or ("item " .. foundIn[i].id)), fmtChance(foundIn[i].chance), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if #foundIn > OTHER_LINES then tooltip:AddLine("  |cff666666+" .. (#foundIn - OTHER_LINES) .. " more: /woogle " .. id .. "|r") end
  end
  if showDrops then
    local max = opt("tipDropLines") or 3
    list = DB.SortSources(list)
    tooltip:AddLine("|cff33ccffDropped by|r", 1, 1, 1)
    for i = 1, math.min(max, #list) do
      local s = list[i]
      local n = DB.GetNpc(s.id)
      if n then
        local where = DB.DescribeLocation(n)
        tooltip:AddDoubleLine("  " .. n.name .. " |cff888888(" .. where .. ")|r", fmtChance(s.chance), 0.8, 0.8, 0.8, rateColor(s))
      end
    end
    local rest = #list - max + (more or 0)
    if rest > 0 then
      tooltip:AddLine("  |cff666666+" .. rest .. " more: /woogle " .. id .. "|r")
    end
  end
  if pools and #pools > 0 then
    -- your (or other players') kills of the pools' mobs, counted together, scale the chances
    local v = (DB.GetSources(id, "pool") or {}).summary
    local ratio = v and v.ratio or 1
    local cr, cg, cb = 1, 1, 1
    if v and v.source == "own" then cr, cg, cb = 0.2, 0.8, 1 elseif v and v.source == "community" then cr, cg, cb = 0.25, 0.88, 0.82 end
    tooltip:AddLine("|cff33ccffWorld drop|r", 1, 1, 1)
    for i = 1, math.min(OTHER_LINES, #pools) do
      local p = pools[i]
      local lo, hi = fmtChance(p.low * ratio), fmtChance(p.high * ratio)
      tooltip:AddDoubleLine("  " .. p.pool.label .. " |cff888888(" .. #p.pool.mobs .. " mobs)|r", (p.low > 0 and lo ~= hi) and (lo .. "-" .. hi) or hi,
        0.8, 0.8, 0.8, cr, cg, cb)
    end
    if #pools > OTHER_LINES then tooltip:AddLine("  |cff666666+" .. (#pools - OTHER_LINES) .. " more: /woogle " .. id .. "|r") end
    if v and v.own.corpses > 0 then tooltip:AddLine("  You: " .. DB.DescribePoolCounts(v.own), 0.2, 0.8, 1) end
    if v and v.all.corpses > v.own.corpses then
      tooltip:AddLine("  With " .. v.players .. " players: " .. DB.DescribePoolCounts(v.all), 0.25, 0.88, 0.82)
    end
  end
end

-- The game runs the handler again on every refresh of a tooltip it shows (about once a second,
-- and on each modifier key), which built the item, its sorted sources and their NPCs again for
-- the same lines. The last item's lines are kept for LINES_SECONDS and replayed instead; an option
-- change forgets them (Tooltip.Forget). Off without a clock (headless tests, unless they set one).
local LINES_SECONDS = 2
local lastLines -- { id =, merchant =, at =, lines = { { double, n, ... }, ... } }
local function lineRecorder()
  local lines = {}
  local function add(double, ...) lines[#lines + 1] = { double, select("#", ...), ... } end
  return lines, { AddLine = function(_, ...) add(false, ...) end, AddDoubleLine = function(_, ...) add(true, ...) end }
end
local function itemLines(id, atMerchant)
  local now = GetTime and GetTime()
  local c = lastLines
  if now and c and c.id == id and c.merchant == atMerchant and now - c.at < LINES_SECONDS then return c.lines end
  local lines, rec = lineRecorder()
  addItemLines(rec, id, atMerchant)
  lastLines = now and { id = id, merchant = atMerchant, at = now, lines = lines } or nil
  return lines
end

local function onItemTooltip(tooltip, tooltipData)
  if not tooltipData or tooltipData.type ~= Enum.TooltipDataType.Item then return end
  if ns.Options and not ns.Options.TooltipActive() then return end
  local id = tooltipData.id
  if not id then return end
  local atMerchant = (MerchantFrame and MerchantFrame:IsShown()) and true or false
  for _, l in ipairs(itemLines(id, atMerchant)) do
    if l[1] then tooltip:AddDoubleLine(unpack(l, 3, l[2] + 2)) else tooltip:AddLine(unpack(l, 3, l[2] + 2)) end
  end
end

local function plain(v)
  if type(issecretvalue) == "function" and issecretvalue(v) then return nil end
  return v
end

-- "Creature-0-1-2-3-<npcId>-<spawn>" (or Vehicle-) -> npcId; nil for players, pets and secret GUIDs
local function npcIdOf(guid)
  guid = plain(guid)
  if type(guid) ~= "string" then return nil end
  local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
  return tonumber(id)
end

-- your side: 1 Alliance, 2 Horde, nil unknown
local function mySide()
  local f = UnitFactionGroup and plain((UnitFactionGroup("player")))
  return f == "Alliance" and 1 or f == "Horde" and 2 or nil
end

-- Mob tooltips: the reputation one kill gives (green) or costs (red), and where it stops
-- (grey once your standing is past it), option tipRep; what it is immune to (the commoner crowd
-- control) and, for a rare, how long it takes to come back, option tipMobDetails.
local function onUnitTooltip(tooltip, tooltipData)
  if not tooltipData or tooltipData.type ~= Enum.TooltipDataType.Unit then return end
  if ns.Options and not ns.Options.TooltipActive() then return end
  local showRep, showDetails = opt("tipRep") ~= false, opt("tipMobDetails") ~= false
  if not showRep and not showDetails then return end
  local id = npcIdOf(tooltipData.guid)
  if not id and tooltip.GetUnit then
    local _, unit = tooltip:GetUnit()
    unit = plain(unit)
    id = unit and UnitGUID and npcIdOf(UnitGUID(unit))
  end
  if not id then return end
  local side = mySide()
  for _, r in ipairs(showRep and DB.GetNpcRep(id) or {}) do
    if DB.RepAppliesTo(r, side) then
      local left, right, capped = DB.RepText(r, DB.FactionStanding(r.faction))
      local lr, lg, lb = 0.25, 1, 0.25
      if capped then lr, lg, lb = 0.6, 0.6, 0.6 elseif r.value < 0 then lr, lg, lb = 1, 0.3, 0.3 end
      tooltip:AddDoubleLine(left, right, lr, lg, lb, 0.6, 0.6, 0.6)
    end
  end
  local md = showDetails and DB.GetMobDetails(id)
  if not md then return end
  local immune = {}
  for i, name in ipairs(md.immune) do
    for j = 1, DB.MECHANICS_ON_TOOLTIP do if DB.MECHANICS[j][2] == name then immune[#immune + 1] = name end end
  end
  for _, s in ipairs(md.schools) do immune[#immune + 1] = s end
  if #immune > 0 then tooltip:AddLine("Immune: " .. table.concat(immune, ", "), 1, 0.5, 0.25, true) end
  local n = DB.GetNpc(id)
  if md.respawnMin and n and (n.rank == 2 or n.rank == 4) and n.spawns and next(n.spawns) then
    tooltip:AddLine("Respawns in " .. DB.FormatRespawn(md.respawnMin, md.respawnMax) .. " (Classic)", 0.6, 0.6, 0.6)
  end
end

-- exposed for tests
ns.Tooltip = { OnItem = onItemTooltip, OnUnit = onUnitTooltip, NpcIdOf = npcIdOf,
  Forget = function() lastLines = nil end } -- the kept item lines (an option or the data changed)

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
  if Enum.TooltipDataType.Unit then TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, onUnitTooltip) end
end
