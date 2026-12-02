-- Adds "Dropped by" and "Sold by" lines to item tooltips (modern TooltipDataProcessor API).
local _, ns = ...
local DB = ns.DB

local MAX_LINES = 3
local MAX_VENDOR_LINES = 2

local function addVendors(tooltip, id)
  local list = DB.GetVendors(id)
  if #list == 0 then return end
  list = DB.SortVendors(list)
  tooltip:AddLine("|cff33ccffSold by|r", 1, 1, 1)
  for i = 1, math.min(MAX_VENDOR_LINES, #list) do
    local v = list[i]
    local n = v.npc
    local name = (n and n.name or ("npc " .. v.id)) .. " |cff888888(" .. (n and DB.DescribeLocation(n) or "?") .. ")|r"
    if v.limited then name = name .. " |cffffff00limited|r" end
    tooltip:AddDoubleLine("  " .. name, (v.estimated and "~" or "") .. DB.FormatVendorPrice(v), 0.8, 0.8, 0.8, 1, 1, 1)
  end
  if #list > MAX_VENDOR_LINES then tooltip:AddLine("  |cff666666+" .. (#list - MAX_VENDOR_LINES) .. " more: /woogle " .. id .. "|r") end
end

local function fmtChance(c)
  if c >= 10 then return string.format("%d%%", math.floor(c + 0.5)) end
  if c >= 1 then return string.format("%.1f%%", c) end
  return string.format("%.2f%%", c)
end

local function onItemTooltip(tooltip, tooltipData)
  if not tooltipData or tooltipData.type ~= Enum.TooltipDataType.Item then return end
  local id = tooltipData.id
  if not id or not DB.GetItem(id) then return end
  local list, more = DB.GetSources(id, "drops")
  local hasDrops = list ~= nil and #list > 0
  local item = DB.GetItem(id)
  -- skip the vendor lines while a merchant window is open (the item is right there)
  local showVendors = item.hasVendors and not (MerchantFrame and MerchantFrame:IsShown())
  -- nothing drops or sells it: say where it is fished or which container holds it instead
  local fished = not hasDrops and not showVendors and item.hasFished and DB.GetFished(id) or nil
  local foundIn = not hasDrops and not showVendors and not fished and item.hasFoundIn and DB.GetFoundIn(id) or nil
  if not hasDrops and not showVendors and not fished and not foundIn and not item.eventName then return end
  tooltip:AddLine(" ")
  if item.eventName then tooltip:AddLine("|cffff9933Only during " .. item.eventName .. "|r") end
  if showVendors then addVendors(tooltip, id) end
  if fished and #fished > 0 then
    tooltip:AddLine("|cff33ccffFished|r", 1, 1, 1)
    for i = 1, math.min(MAX_VENDOR_LINES, #fished) do
      local f = fished[i]
      tooltip:AddDoubleLine("  " .. f.name .. (f.zoneName and f.zoneName ~= f.name and (" |cff888888(" .. f.zoneName .. ")|r") or ""),
        fmtChance(f.chance), 0.8, 0.8, 0.8, f.fromRecord and 0.2 or 1, f.fromRecord and 0.8 or 1, 1)
    end
    if #fished > MAX_VENDOR_LINES then tooltip:AddLine("  |cff666666+" .. (#fished - MAX_VENDOR_LINES) .. " more: /woogle " .. id .. "|r") end
  end
  if foundIn and #foundIn > 0 then
    tooltip:AddLine("|cff33ccffFound in|r", 1, 1, 1)
    for i = 1, math.min(MAX_VENDOR_LINES, #foundIn) do
      local c = DB.GetItem(foundIn[i].id)
      tooltip:AddDoubleLine("  " .. (c and c.name or ("item " .. foundIn[i].id)), fmtChance(foundIn[i].chance), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if #foundIn > MAX_VENDOR_LINES then tooltip:AddLine("  |cff666666+" .. (#foundIn - MAX_VENDOR_LINES) .. " more: /woogle " .. id .. "|r") end
  end
  if not hasDrops then return end
  list = DB.SortSources(list)
  tooltip:AddLine("|cff33ccffDropped by|r", 1, 1, 1)
  for i = 1, math.min(MAX_LINES, #list) do
    local s = list[i]
    local n = DB.GetNpc(s.id)
    if n then
      local where = DB.DescribeLocation(n)
      if s.fromRecord then
        tooltip:AddDoubleLine("  " .. n.name .. " |cff888888(" .. where .. ")|r", fmtChance(s.chance), 0.8, 0.8, 0.8, 0.2, 0.8, 1)
      else
        tooltip:AddDoubleLine("  " .. n.name .. " |cff888888(" .. where .. ")|r", fmtChance(s.chance), 0.8, 0.8, 0.8, 1, 1, 1)
      end
    end
  end
  local rest = #list - MAX_LINES + (more or 0)
  if rest > 0 then
    tooltip:AddLine("  |cff666666+" .. rest .. " more: /woogle " .. id .. "|r")
  end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
end
