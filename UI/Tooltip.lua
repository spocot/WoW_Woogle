-- Adds "Dropped by" lines to item tooltips (modern TooltipDataProcessor API).
local _, ns = ...
local DB = ns.DB

local MAX_LINES = 3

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
  if not list or #list == 0 then return end
  list = DB.SortSources(list)
  tooltip:AddLine(" ")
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
    tooltip:AddLine("  |cff666666+" .. rest .. " more: /dropper " .. id .. "|r")
  end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
  TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
end
