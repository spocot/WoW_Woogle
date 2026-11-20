-- Search window with two views:
--   Items:   search items -> source tabs -> filterable, sortable rows that pin spawns on the map.
--   My Loot: search mobs/nodes you have looted -> the items you got, with counts and drop %.
-- Resizable; the lower list grows with the window. A back button walks both views' history.
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM
local DB, Search = ns.DB, ns.Search
local UI = {}
ns.UI = UI

local DEFAULT_W, DEFAULT_H = 560, 640
local MIN_W, MIN_H = 540, 480
local HISTORY_MAX = 50
local RESULT_ROWS, RESULT_H = 5, 20
local SOURCE_H = 22
local BOTTOM_RESERVE = 54 -- note + credit under the source list
local COL = { chance = 56, zone = 150, level = 44 } -- fixed column widths; name takes the rest
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
-- Tabs; `mobLabel` is the label in the My Loot view (nil = not used there).
local KINDS = {
  { key = "drops", label = "Dropped by", mobLabel = "Loot" },
  { key = "objs", label = "Contained in", mobLabel = "Gathered" },
  { key = "skin", label = "Skinned", mobLabel = "Skinned" },
  { key = "pick", label = "Pickpocket", mobLabel = "Pickpocket" },
  { key = "made", label = "Created By" },
  { key = "used", label = "Used In" },
}
-- Column header labels per mode.
local COLUMN_LABELS = {
  src = { name = "Source", level = "Lvl", zone = "Zone", chance = "Chance" },
  used = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Needs" },
  made = { name = "Recipe", level = "Skill", zone = "Profession", chance = "Makes" },
  mob = { name = "Item", level = "Qty", zone = "Seen", chance = "Drop %" },
}
local ICON_MOB = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01"
local ICON_OBJ = "Interface\\Icons\\INV_Ore_Copper_01"

local frame
local state = {
  view = "items",            -- "items" | "mobs"
  results = {},              -- current view's search results
  item = nil,                -- selected item (Items view)
  mob = nil,                 -- selected source (My Loot view): { kind = "npc"|"obj", id =, name = }
  kind = "drops",            -- current tab
  kinds = { items = "drops", mobs = "drops" },
  query = "", queries = { items = "", mobs = "" },
  all = {},                  -- every row of the current item/source and tab, enriched
  sources = {},              -- after filter + sort
  more = 0,
  sorts = { src = { key = "chance", desc = true }, used = { key = "level", desc = false },
            made = { key = "level", desc = false }, mob = { key = "chance", desc = true } },
  filter = { zone = nil, text = "", hideFriendly = false, hideSoD = false },
  history = {},              -- { view, id, mobKind, kind, query }, newest last
}

local function mode()
  if state.view == "mobs" then return "mob" end
  if state.kind == "used" or state.kind == "made" then return state.kind end
  return "src"
end
local function isRecipeMode() local m = mode() return m == "used" or m == "made" end
local function currentSort() return state.sorts[mode()] end
local function allLabel() return isRecipeMode() and "All professions" or "All zones" end

local function db()
  DropperDB = DropperDB or {}
  DropperDB.window = DropperDB.window or {}
  DropperDB.ui = DropperDB.ui or {}
  return DropperDB
end

local function fmtChance(c)
  if c >= 10 then return string.format("%d%%", math.floor(c + 0.5)) end
  if c >= 1 then return string.format("%.1f%%", c) end
  return string.format("%.2f%%", c)
end
local function qcolor(name, q) return "|cff" .. (QUALITY_HEX[q or 1] or "ffffff") .. name .. "|r" end
local function itemIcon(id)
  local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
  if not icon and GetItemIcon then icon = GetItemIcon(id) end
  return icon or 134400 -- INV_Misc_QuestionMark
end
local function itemLink(item)
  if C_Item and C_Item.GetItemInfo then
    local _, link = C_Item.GetItemInfo(item.id)
    if link then return link end
  end
  return "|cff" .. (QUALITY_HEX[item.quality or 1] or "ffffff") .. "|Hitem:" .. item.id .. "::::::::1:::::::::|h[" .. item.name .. "]|h|r"
end
local function recorder() return ns.Recorder and ns.Recorder.IsReady() and ns.Recorder or nil end
local function sourceEntity(kind, id)
  local ent
  if kind == "obj" then ent = DB.GetObject(id) else ent = DB.GetNpc(id) end
  -- a recorded mob we never saw a name or position for still needs to be selectable
  return ent or { id = id, name = (kind == "obj" and "Object #" or "Unknown mob #") .. id, minLevel = 0, maxLevel = 0 }
end

---------------------------------------------------------------- row models
-- A mob/object that drops the item (Items view).
local function enrich(s, isObject)
  local e = isObject and DB.GetObject(s.id) or DB.GetNpc(s.id)
  local entry = { id = s.id, chance = s.chance, quest = s.quest, isObject = isObject, zones = {},
                  classicChance = s.classicChance, seen = s.seen, looted = s.looted, fromRecord = s.fromRecord, recordedOnly = s.recordedOnly }
  if not e then
    entry.name, entry.lname, entry.level, entry.levelText, entry.zone, entry.rankName = "#" .. s.id, "#" .. s.id, 0, "", "", ""
    return entry
  end
  entry.name = e.name
  entry.lname = string.lower(e.name)
  entry.level = e.minLevel or 0
  if e.minLevel then
    entry.levelText = e.minLevel == e.maxLevel and tostring(e.minLevel) or (e.minLevel .. "-" .. e.maxLevel)
  else
    entry.levelText = ""
  end
  entry.rankName = e.rankName or ""
  entry.farmable = (not isObject) and DB.IsFarmable(e) or nil
  local bestZone, bestCount = nil, 0
  if e.spawns then
    for uiMap, pts in pairs(e.spawns) do
      local zname = DB.GetMapName(uiMap)
      entry.zones[zname] = true
      if #pts > bestCount then bestZone, bestCount = zname, #pts end
    end
  end
  if e.instances then
    for _, area in ipairs(e.instances) do
      local inst = DB.GetInstance(area)
      local iname = inst and inst.name or ("instance " .. area)
      entry.zones[iname] = true
      if not bestZone then bestZone = iname end
    end
  end
  if not bestZone and e.zoneUiMap then
    bestZone = DB.GetMapName(e.zoneUiMap)
    entry.zones[bestZone] = true
  end
  entry.zone = bestZone or ""
  entry.located = bestZone ~= nil
  return entry
end

-- Recipe rows: name = crafted item (Used In) or recipe + reagents (Created By), level = learn-at
-- skill, zone = profession, chance = reagents needed (Used In) or items made (Created By).
local function enrichRecipe(u, isMade)
  local r = DB.GetRecipe(u.id)
  local entry = { id = u.id, isRecipe = true, isMade = isMade, chance = u.count or 1, located = true, zones = {} }
  if not r then
    entry.name, entry.lname, entry.level, entry.levelText, entry.zone, entry.rankName = "recipe " .. u.id, "recipe " .. u.id, 0, "", "", ""
    return entry
  end
  entry.recipe = r
  local name
  if isMade then
    entry.chance = r.createdCount or 1
    name = r.name
    local parts = {}
    for i, rg in ipairs(r.reagents) do
      if i > 3 then parts[#parts + 1] = "..." break end
      local it = DB.GetItem(rg.id)
      parts[#parts + 1] = rg.count .. " " .. (it and it.name or ("item " .. rg.id))
    end
    entry.name = name .. " |cff888888(" .. table.concat(parts, ", ") .. ")|r"
  else
    local made = r.createdItem and DB.GetItem(r.createdItem)
    name = made and made.name or r.name
    entry.name = made and qcolor(made.name, made.quality) or name
    if r.createdCount and r.createdCount > 1 then entry.name = entry.name .. " |cff888888x" .. r.createdCount .. "|r" end
  end
  if r.isNewInForever then entry.name = entry.name .. " |cff33ff99New|r"
  elseif r.isSoD then entry.name = entry.name .. " |cff888888SoD|r" end
  entry.isSoD = r.isSoD
  entry.lname = string.lower(name .. " " .. r.name)
  entry.rankName = ""
  if r.learnAt then
    entry.level, entry.levelText = r.learnAt, tostring(r.learnAt)
  else
    entry.level, entry.levelText = r.yellow or 0, (r.yellow and r.yellow > 0) and ("|cffffff00~" .. r.yellow .. "|r") or ""
  end
  entry.zone = r.profession
  entry.zones[r.profession] = true
  return entry
end

-- An item you looted from the selected mob/object (My Loot view): level = average quantity,
-- zone = "seen / looted", chance = your drop rate.
local function enrichLoot(it)
  local item = DB.GetItem(it.itemId)
  local name = item and item.name or ("item " .. it.itemId)
  local avg = it.seen > 0 and it.qty / it.seen or 0
  return {
    id = it.itemId, isLoot = true, item = item, seen = it.seen, qty = it.qty, looted = it.looted,
    name = item and qcolor(item.name, item.quality) or name, lname = string.lower(name),
    level = avg, levelText = (avg >= 1.05) and string.format("%.1f", avg) or "1",
    zone = it.seen .. " / " .. it.looted, zoneSort = it.seen,
    chance = it.looted > 0 and it.seen / it.looted * 100 or 0, rankName = "", located = true, zones = {},
  }
end

local function buildSources()
  state.all, state.more = {}, 0
  if state.view == "mobs" then
    local R = recorder()
    if not state.mob or not R then return end
    for i, it in ipairs(R.GetSourceItems(state.kind, state.mob.id) or {}) do state.all[i] = enrichLoot(it) end
    return
  end
  if not state.item then return end
  if state.kind == "used" then
    for i, u in ipairs(DB.GetUsedIn(state.item.id) or {}) do state.all[i] = enrichRecipe(u, false) end
  elseif state.kind == "made" then
    for i, u in ipairs(DB.GetCreatedBy(state.item.id) or {}) do state.all[i] = enrichRecipe(u, true) end
  else
    local list, more = DB.GetSources(state.item.id, state.kind)
    state.more = more or 0
    local isObject = state.kind == "objs"
    for i, s in ipairs(list or {}) do state.all[i] = enrich(s, isObject) end
  end
  -- keep the zone filter only if that zone still exists
  if state.filter.zone then
    local keep = false
    for _, e in ipairs(state.all) do if e.zones[state.filter.zone] then keep = true break end end
    if not keep then state.filter.zone = nil end
  end
end

local comparators = {
  name = function(a, b) return a.lname < b.lname end,
  level = function(a, b) return a.level < b.level end,
  zone = function(a, b) return (a.zoneSort or a.zone) < (b.zoneSort or b.zone) end,
  chance = function(a, b) return a.chance < b.chance end,
}

local function applyFilterSort()
  local f = state.filter
  local text = f.text ~= "" and string.lower(f.text) or nil
  local itemsView = state.view == "items"
  local out = {}
  for _, e in ipairs(state.all) do
    local ok = true
    if itemsView and f.zone and not e.zones[f.zone] then ok = false end
    if ok and text and not e.lname:find(text, 1, true) then ok = false end
    if ok and itemsView and f.hideFriendly and e.farmable == false then ok = false end
    if ok and itemsView and f.hideSoD and e.isSoD then ok = false end
    if ok then out[#out + 1] = e end
  end
  local sort = currentSort()
  local key, desc = sort.key, sort.desc
  local less = comparators[key] or comparators.chance
  local sourceMode = mode() == "src"
  table.sort(out, function(a, b)
    if key == "chance" and sourceMode then
      -- default view: farmable and located first, then chance
      local fa, fb = a.farmable ~= false, b.farmable ~= false
      if fa ~= fb then return fa end
      if (a.located or false) ~= (b.located or false) then return a.located or false end
    end
    if less(a, b) then return not desc end
    if less(b, a) then return desc end
    if a.chance ~= b.chance then return a.chance > b.chance end
    return a.id < b.id
  end)
  state.sources = out
end

---------------------------------------------------------------- building blocks
local function makeRow(parent, height, onClick, onEnter)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  b.left = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.left:SetPoint("LEFT", 4, 0)
  b.left:SetJustifyH("LEFT")
  b.lvl = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.lvl:SetJustifyH("LEFT")
  b.lvl:SetTextColor(0.8, 0.8, 0.8)
  b.mid = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.mid:SetJustifyH("LEFT")
  b.mid:SetTextColor(0.7, 0.7, 0.7)
  b.right = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.right:SetPoint("RIGHT", -4, 0)
  b.right:SetJustifyH("RIGHT")
  b:SetScript("OnClick", onClick)
  b:SetScript("OnEnter", onEnter)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function layoutSourceColumns(row)
  row.right:SetWidth(COL.chance)
  row.mid:ClearAllPoints()
  row.mid:SetPoint("RIGHT", row, "RIGHT", -(COL.chance + 8), 0)
  row.mid:SetWidth(COL.zone)
  row.lvl:ClearAllPoints()
  row.lvl:SetPoint("RIGHT", row, "RIGHT", -(COL.chance + COL.zone + 12), 0)
  row.lvl:SetWidth(COL.level)
  row.left:SetPoint("RIGHT", row, "RIGHT", -(COL.chance + COL.zone + COL.level + 16), 0)
end

local function makeList(parent, rowHeight, name, onClick, onEnter, columns)
  local list = { rows = {}, rowHeight = rowHeight, visible = 0, parent = parent, onClick = onClick, onEnter = onEnter, columns = columns }
  list.scroll = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
  list.scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
  list.scroll:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -24, 0)
  return list
end

-- Create rows on demand so the list can grow when the window is resized.
local function ensureRows(list, n)
  for i = #list.rows + 1, n do
    local r = makeRow(list.parent, list.rowHeight, list.onClick, list.onEnter)
    r:SetPoint("TOPLEFT", list.parent, "TOPLEFT", 0, -(i - 1) * list.rowHeight)
    r:SetPoint("TOPRIGHT", list.parent, "TOPRIGHT", -24, -(i - 1) * list.rowHeight)
    r.index = i
    if list.columns then list.columns(r) end
    list.rows[i] = r
  end
  for i = n + 1, #list.rows do list.rows[i]:Hide() end
  list.visible = n
end

---------------------------------------------------------------- rendering
local function refreshResults()
  local list = frame.results
  local total = #state.results
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  local mobsView = state.view == "mobs"
  for i = 1, list.visible do
    local row = list.rows[i]
    local r = state.results[i + offset]
    row.item, row.src = nil, nil
    if r and mobsView then
      row.src = r
      local extra = {}
      if r.skinned > 0 then extra[#extra + 1] = r.skinned .. " skinned" end
      if r.picked > 0 then extra[#extra + 1] = r.picked .. " picked" end
      row.left:SetText((r.kind == "obj" and "|cffc0c0ff" or "") .. r.name .. (r.kind == "obj" and "|r" or "")
        .. (#extra > 0 and (" |cff888888(" .. table.concat(extra, ", ") .. ")|r") or ""))
      row.right:SetText(r.looted > 0 and ("|cff888888" .. r.looted .. (r.kind == "obj" and " opened" or " looted") .. "|r") or "")
      if state.mob and state.mob.kind == r.kind and state.mob.id == r.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    elseif r then
      local item = DB.GetItem(r.id)
      row.item = item
      row.left:SetText(qcolor(item.name, item.quality))
      row.right:SetText(item.hasDrops and "" or "|cff666666no drops|r")
      if state.item and state.item.id == item.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    else
      row:Hide()
    end
  end
  if mobsView then
    local R = recorder()
    local none = not R or #R.ListSources() == 0
    frame.resultsEmpty:SetText(none and "Nothing recorded yet. Loot some mobs and they appear here." or "No looted mob or node matches.")
    frame.resultsEmpty:SetShown(total == 0)
  else
    frame.resultsEmpty:SetText("No items match.")
    frame.resultsEmpty:SetShown(total == 0 and frame.search:GetText() ~= "")
  end
end

local function updateSortArrows()
  local sort = currentSort()
  local labels = COLUMN_LABELS[mode()]
  for _, h in ipairs(frame.columns) do
    h.text:SetText(labels[h.key])
    if h.key == sort.key then
      h.arrow:Show()
      if sort.desc then h.arrow:SetTexCoord(0, 0.5625, 0, 1) else h.arrow:SetTexCoord(0, 0.5625, 1, 0) end
    else
      h.arrow:Hide()
    end
  end
end

local function refreshSources()
  local list = frame.sources
  local total = #state.sources
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  for i = 1, list.visible do
    local row = list.rows[i]
    local e = state.sources[i + offset]
    if e then
      row.entry = e
      local rank = e.rankName ~= "" and (" |cffff8800" .. e.rankName .. "|r") or ""
      local friendly = e.farmable == false and " |cff888888(friendly)|r" or ""
      row.left:SetText(e.name .. rank .. friendly)
      row.lvl:SetText(e.levelText)
      row.mid:SetText(e.zone ~= "" and e.zone or "|cff666666unknown|r")
      if e.isRecipe then
        row.right:SetText("x" .. e.chance)
      elseif e.isLoot then
        row.right:SetText("|cff33ccff" .. fmtChance(e.chance) .. "|r")
      else
        local chance = fmtChance(e.chance)
        if e.fromRecord then chance = "|cff33ccff" .. chance .. "|r" end -- your own loot
        row.right:SetText(chance .. (e.quest and " |cffffff00Q|r" or ""))
      end
      row:Show()
    else
      row.entry = nil
      row:Hide()
    end
  end
  local note
  local filtered = total ~= #state.all and string.format(" (%d of %d after filters)", total, #state.all) or ""
  if state.view == "mobs" then
    if state.mob then
      if #state.all == 0 then note = "Nothing recorded of this kind."
      else
        local R = recorder()
        local looted = R and R.GetLooted(state.kind, state.mob.id) or 0
        note = string.format("%d items%s from %d %s. Click an item to look it up; shift-click to link it.", #state.all, filtered,
          looted, state.mob.kind == "obj" and "opens" or "corpses")
      end
    end
  elseif state.item then
    if #state.all == 0 then note = "No known sources of this kind."
    elseif mode() == "used" then
      note = string.format("%d recipes%s. Click a row to look up the crafted item; shift-click to link it.", #state.all, filtered)
    elseif mode() == "made" then
      note = string.format("%d recipes%s. Click a row to look up the pattern or plans that teach it.", #state.all, filtered)
    else
      local anyRecorded = false
      for _, e in ipairs(state.all) do if e.fromRecord then anyRecorded = true break end end
      note = string.format("%d sources%s%s. Click a row to show spawn points on the map.%s", #state.all, filtered,
        state.more > 0 and (" (+" .. state.more .. " rarer not listed)") or "",
        anyRecorded and " |cff33ccffBlue|r = rate from your own loot." or "")
    end
  end
  frame.sourceNote:SetText(note or "")
  updateSortArrows()
end

local function rebuildSourceView(resetScroll)
  applyFilterSort()
  if resetScroll then FauxScrollFrame_SetOffset(frame.sources.scroll, 0) end
  refreshSources()
end

local function updateZoneDropdown()
  local dd = frame.zoneDropdown
  if dd.SetDefaultText then
    dd:SetDefaultText(state.filter.zone or allLabel())
    if dd.Update then dd:Update() end
  elseif dd.SetText then
    dd:SetText(state.filter.zone or allLabel()) -- fallback cycling button
  end
end

local function setZoneFilter(zone)
  state.filter.zone = zone
  updateZoneDropdown()
  rebuildSourceView(true)
end

-- Filter-row controls that apply to the current view/tab.
local function updateFilterControls()
  local itemsView = state.view == "items"
  frame.zoneDropdown:SetShown(itemsView)
  local cb = frame.hideFriendly
  cb:SetShown(itemsView and state.kind ~= "objs")
  if isRecipeMode() then
    cb.label:SetText("Hide SoD")
    cb:SetChecked(state.filter.hideSoD)
  else
    cb.label:SetText("Hide friendly")
    cb:SetChecked(state.filter.hideFriendly)
  end
  frame.nameFilter:ClearAllPoints()
  if itemsView then
    frame.nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  else
    frame.nameFilter:SetPoint("LEFT", frame.filterRow, "LEFT", 6, 0)
  end
end

local function selectKind(kind)
  state.kind = kind
  state.kinds[state.view] = kind
  for _, tab in ipairs(frame.tabs) do
    if tab.kind == kind then tab:LockHighlight() else tab:UnlockHighlight() end
  end
  updateFilterControls()
  buildSources()
  updateZoneDropdown()
  rebuildSourceView(true)
end

local function kindHasData(item, kind)
  return (kind == "drops" and item.hasDrops) or (kind == "objs" and item.hasObjects) or (kind == "skin" and item.hasSkinning)
    or (kind == "pick" and item.hasPickpocket) or (kind == "made" and item.hasCreatedBy) or (kind == "used" and item.hasUsedIn) or false
end

local function mobKindHasData(mob, kind)
  local R = recorder()
  if not R or not mob then return false end
  if mob.kind == "obj" then return kind == "objs" and R.HasSourceData("objs", mob.id) end
  return (kind == "drops" or kind == "skin" or kind == "pick") and R.HasSourceData(kind, mob.id)
end

-- Show the tabs for which `has(kind)` is true, packed left to right; pick one to select.
local function layoutTabs(has, preferred)
  local firstKind, prev
  local mobsView = state.view == "mobs"
  for i, tab in ipairs(frame.tabs) do
    local k = KINDS[i]
    tab:SetText(mobsView and (k.mobLabel or k.label) or k.label)
    local show = has(tab.kind) and (not mobsView or k.mobLabel ~= nil)
    tab:SetShown(show)
    if show then
      tab:ClearAllPoints()
      if prev then tab:SetPoint("LEFT", prev, "RIGHT", 4, 0) else tab:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT", 0, -8) end
      prev = tab
      if not firstKind then firstKind = tab.kind end
    end
  end
  return has(preferred) and preferred or firstKind or "drops"
end

---------------------------------------------------------------- navigation history
local function updateBackButton()
  if state.history[#state.history] then frame.back:Enable() else frame.back:Disable() end
end

local function currentEntry()
  if state.view == "mobs" then
    if not state.mob then return nil end
    return { view = "mobs", id = state.mob.id, mobKind = state.mob.kind, kind = state.kind, query = state.query }
  end
  if not state.item then return nil end
  return { view = "items", id = state.item.id, kind = state.kind, query = state.query }
end

local function pushHistory()
  local e = currentEntry()
  if not e then return end
  local h = state.history
  local top = h[#h]
  if top and top.view == e.view and top.id == e.id and top.mobKind == e.mobKind and top.query == e.query then return end
  h[#h + 1] = e
  if #h > HISTORY_MAX then table.remove(h, 1) end
end

local function clearSelectionDisplay()
  frame.header:Hide()
  for _, tab in ipairs(frame.tabs) do tab:Hide() end
  state.all = {}
  updateFilterControls()
  rebuildSourceView(true)
end

-- Show an item (Items view). Records the previous selection for the back button unless restoring.
local function selectItem(id, restoring)
  if not restoring and (not state.item or state.item.id ~= id) then pushHistory() end
  local item = id and DB.GetItem(id)
  state.item = item
  updateBackButton()
  if not item then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  frame.header:Show()
  frame.header.icon:SetTexture(itemIcon(id))
  frame.header.name:SetText(qcolor(item.name, item.quality))
  frame.header.info:SetText(string.format("ilvl %d  |cff888888id %d|r", item.itemLevel or 0, id))
  selectKind(layoutTabs(function(k) return kindHasData(item, k) end, state.kind))
  refreshResults()
end

-- Show a looted mob/object (My Loot view).
local function selectMob(kind, id, restoring)
  if not restoring and (not state.mob or state.mob.kind ~= kind or state.mob.id ~= id) then pushHistory() end
  local ent = kind and id and sourceEntity(kind, id)
  state.mob = ent and { kind = kind, id = id, name = ent.name } or nil
  updateBackButton()
  if not state.mob then
    clearSelectionDisplay()
    refreshResults()
    return
  end
  local R = recorder()
  frame.header:Show()
  frame.header.icon:SetTexture(kind == "obj" and ICON_OBJ or ICON_MOB)
  frame.header.name:SetText(ent.name)
  local parts = {}
  if kind == "npc" and ent.minLevel and ent.minLevel > 0 then
    parts[#parts + 1] = "Lvl " .. (ent.minLevel == ent.maxLevel and ent.minLevel or (ent.minLevel .. "-" .. ent.maxLevel))
  end
  parts[#parts + 1] = DB.DescribeLocation(ent)
  if R then
    if kind == "obj" then parts[#parts + 1] = R.GetLooted("objs", id) .. " opened"
    else parts[#parts + 1] = R.GetLooted("drops", id) .. " corpses looted" end
  end
  frame.header.info:SetText(table.concat(parts, "  ·  ") .. "  |cff888888click: map|r")
  local mob = state.mob
  selectKind(layoutTabs(function(k) return mobKindHasData(mob, k) end, state.kind))
  refreshResults()
end

local function setSearchText(text)
  frame.restoring = true
  frame.search:SetText(text or "")
  frame.restoring = false
end

local function mobSearch(text)
  local R = recorder()
  local entries = {}
  for _, s in ipairs(R and R.ListSources() or {}) do
    local ent = sourceEntity(s.kind, s.id)
    entries[#entries + 1] = { kind = s.kind, id = s.id, name = ent and ent.name or ("#" .. s.id),
                              looted = s.looted, skinned = s.skinned, picked = s.picked, items = s.items }
  end
  return Search.Rank(entries, text, nil, function(a, b) return a.looted > b.looted end)
end

-- Switch between the Items and My Loot views, keeping each view's search and selection.
local function setView(view)
  if state.view == view then return end
  state.queries[state.view] = state.query
  state.kinds[state.view] = state.kind
  state.view = view
  state.query = state.queries[view] or ""
  state.kind = state.kinds[view] or "drops"
  state.filter.text = ""
  frame.nameFilter:SetText("")
  for _, b in ipairs(frame.viewButtons) do
    if b.view == view then b:LockHighlight() else b:UnlockHighlight() end
  end
  if frame.search.Instructions then
    frame.search.Instructions:SetText(view == "mobs" and "Mob or node you looted" or "Item name, link or id")
  end
  setSearchText(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  if view == "mobs" then
    state.results = mobSearch(state.query)
    if state.mob then selectMob(state.mob.kind, state.mob.id, true) else clearSelectionDisplay() refreshResults() end
  else
    state.results = state.query ~= "" and Search.Find(state.query, 60) or {}
    if state.item then selectItem(state.item.id, true) else clearSelectionDisplay() refreshResults() end
  end
end

local function goBack()
  local entry = table.remove(state.history)
  if not entry then return end
  if entry.view ~= state.view then
    -- switch without disturbing the other view's saved state, then restore the entry
    setView(entry.view)
  end
  state.query = entry.query or ""
  setSearchText(state.query)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  state.kind = entry.kind or state.kind
  if entry.view == "mobs" then
    state.results = mobSearch(state.query)
    selectMob(entry.mobKind, entry.id, true)
  else
    state.results = state.query ~= "" and Search.Find(state.query, 60) or {}
    selectItem(entry.id, true)
  end
end

local function runSearch(text)
  state.query = text or ""
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  if state.view == "mobs" then
    state.results = mobSearch(state.query)
    refreshResults()
    local first = state.results[1]
    if first and (first.score == 3 or (#state.results == 1 and state.query ~= "")) then selectMob(first.kind, first.id) end
    return
  end
  state.results = Search.Find(state.query, 60)
  refreshResults()
  if #state.results == 1 or (state.results[1] and state.results[1].score == 3) then
    selectItem(state.results[1].id)
  elseif state.item and not state.results[1] then
    selectItem(nil)
  end
end

-- From My Loot: open an item in the Items view (one back step returns to the mob).
local function openItemFromLoot(itemId)
  pushHistory()
  setView("items")
  state.query = tostring(itemId)
  setSearchText(state.query)
  state.results = Search.Find(state.query, 60)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  selectItem(itemId, true)
  updateBackButton()
end

---------------------------------------------------------------- layout / persistence
local function relayoutSources()
  local h = frame.sourcesPanel:GetHeight()
  local n = math.max(1, math.floor(h / SOURCE_H))
  if n ~= frame.sources.visible then
    ensureRows(frame.sources, n)
    refreshSources()
  end
end

local function saveLayout()
  local w = db().window
  w.width, w.height = frame:GetWidth(), frame:GetHeight()
  local point, _, relPoint, x, y = frame:GetPoint(1)
  w.point, w.relPoint, w.x, w.y = point, relPoint, x, y
end

local SORT_PREFS = { src = "sort", used = "usedSort", made = "madeSort", mob = "mobSort" }

local function restoreLayout()
  local w = db().window
  frame:SetSize(math.max(MIN_W, w.width or DEFAULT_W), math.max(MIN_H, w.height or DEFAULT_H))
  frame:ClearAllPoints()
  if w.point then frame:SetPoint(w.point, UIParent, w.relPoint or w.point, w.x or 0, w.y or 0) else frame:SetPoint("CENTER") end
  local ui = db().ui
  for m, prefix in pairs(SORT_PREFS) do
    if ui[prefix .. "Key"] then state.sorts[m].key, state.sorts[m].desc = ui[prefix .. "Key"], ui[prefix .. "Desc"] and true or false end
  end
  state.filter.hideFriendly = ui.hideFriendly and true or false
  state.filter.hideSoD = ui.hideSoD and true or false
end

local function savePrefs()
  local ui = db().ui
  for m, prefix in pairs(SORT_PREFS) do ui[prefix .. "Key"], ui[prefix .. "Desc"] = state.sorts[m].key, state.sorts[m].desc end
  ui.hideFriendly = state.filter.hideFriendly
  ui.hideSoD = state.filter.hideSoD
end

---------------------------------------------------------------- tooltips
local function recipeTooltip(e)
  local r = e.recipe
  if not r then return end
  GameTooltip:SetText(r.name, 1, 0.82, 0)
  GameTooltip:AddLine(r.profession .. (r.learnAt and ("  |cffffffff(learn at " .. r.learnAt .. ")|r") or "  |cff888888(learn-at skill unknown)|r"), 0.8, 0.8, 0.8)
  if r.isNewInForever then
    GameTooltip:AddLine("New in WoW: Forever", 0.2, 1, 0.6)
  elseif r.isSoD then
    GameTooltip:AddLine("Season of Discovery recipe in the client data; may not be obtainable in Forever", 0.6, 0.6, 0.6, true)
  end
  if (r.yellow or 0) > 0 or (r.grey or 0) > 0 then
    GameTooltip:AddLine(string.format("|cffffff00yellow %d|r  |cff40c040green %d|r  |cff808080grey %d|r", r.yellow or 0, math.floor(((r.yellow or 0) + (r.grey or 0)) / 2), r.grey or 0), 1, 1, 1)
  end
  local made = r.createdItem and DB.GetItem(r.createdItem)
  if made then GameTooltip:AddLine("Creates: " .. qcolor(made.name, made.quality) .. (r.createdCount > 1 and (" x" .. r.createdCount) or ""), 1, 1, 1) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("Reagents:", 1, 0.82, 0)
  for _, rg in ipairs(r.reagents) do
    local it = DB.GetItem(rg.id)
    local nm = it and qcolor(it.name, it.quality) or ("item " .. rg.id)
    local mark = (state.item and rg.id == state.item.id) and "|cff33ccff> |r" or "  "
    GameTooltip:AddLine(mark .. rg.count .. " x " .. nm, 1, 1, 1)
  end
  if r.teachItem then
    local ti = DB.GetItem(r.teachItem)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Learned from: " .. (ti and qcolor(ti.name, ti.quality) or ("item " .. r.teachItem)), 0.9, 0.9, 0.9)
  elseif r.learnAt then
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Learned from a trainer", 0.9, 0.9, 0.9)
  end
  if not e.isMade then
    GameTooltip:AddLine("Click to look up the crafted item", 0.5, 0.8, 1)
  elseif r.teachItem then
    GameTooltip:AddLine("Click to see where the recipe item comes from", 0.5, 0.8, 1)
  end
end

-- The bundled (Classic) rate for this item from the selected source, if any.
local function classicChanceFor(itemId, kind, sourceId)
  for _, s in ipairs(DB.GetSources(itemId, kind) or {}) do
    if s.id == sourceId then return s.classicChance or (not s.fromRecord and s.chance) or nil end
  end
  return nil
end

local function lootTooltip(e)
  if e.item and not e.item.recordedOnly then GameTooltip:SetItemByID(e.id) else GameTooltip:SetText(e.name, 1, 1, 1) end
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine(string.format("You got it from %d of %d %s (%s)", e.seen, e.looted,
    state.mob and state.mob.kind == "obj" and "opens" or "corpses", fmtChance(e.chance)), 0.2, 0.8, 1)
  if e.qty > e.seen then GameTooltip:AddLine(string.format("%d in total, %.1f each time", e.qty, e.qty / e.seen), 0.8, 0.8, 0.8) end
  local classic = state.mob and classicChanceFor(e.id, state.kind, state.mob.id)
  if classic then GameTooltip:AddLine("Classic data: " .. fmtChance(classic), 0.9, 0.9, 0.9) end
  GameTooltip:AddLine("Click to look up this item", 0.5, 0.8, 1)
end

local function sourceTooltip(e)
  local ent = e.isObject and DB.GetObject(e.id) or DB.GetNpc(e.id)
  if not ent then return end
  GameTooltip:SetText(ent.name, 1, 0.82, 0)
  if ent.subName and ent.subName ~= "" then GameTooltip:AddLine(ent.subName, 0.8, 0.8, 0.8) end
  if ent.spawns then
    for uiMap, pts in pairs(ent.spawns) do
      GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), #pts .. " spawn points", 1, 1, 1, 0.7, 0.7, 0.7)
    end
  end
  if ent.instances then
    for _, area in ipairs(ent.instances) do
      local inst = DB.GetInstance(area)
      GameTooltip:AddLine("Inside " .. (inst and inst.name or ("instance " .. area)), 1, 1, 1)
    end
  end
  GameTooltip:AddLine(" ")
  if e.looted then
    GameTooltip:AddLine(string.format("Your loot: %d of %d corpses (%s)", e.seen or 0, e.looted, fmtChance((e.seen or 0) / e.looted * 100)), 0.2, 0.8, 1)
    if not e.fromRecord then
      GameTooltip:AddLine(string.format("Used once you have looted %d", ns.Recorder and ns.Recorder.MIN_SAMPLES or 10), 0.5, 0.5, 0.5)
    end
  end
  if e.classicChance then
    GameTooltip:AddLine("Classic data: " .. fmtChance(e.classicChance) .. (e.quest and " (quest drop)" or ""), 0.9, 0.9, 0.9)
  elseif e.recordedOnly then
    GameTooltip:AddLine("Not in the bundled data: seen only in your own loot", 0.6, 0.6, 0.6)
  end
  if ent.recordedSpawns then GameTooltip:AddLine("Location from where you looted it", 0.6, 0.6, 0.6) end
  GameTooltip:AddLine("Click to show on the map", 0.5, 0.8, 1)
end

---------------------------------------------------------------- frame construction
local function makeZoneDropdown(parent)
  if DropdownButtonMixin and CreateFrame then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      dd:SetWidth(170)
      dd:SetupMenu(function(_, root)
        if root.SetScrollMode then root:SetScrollMode(320) end
        root:CreateRadio(allLabel(), function() return state.filter.zone == nil end, function() setZoneFilter(nil) end)
        local counts, names = {}, {}
        for _, e in ipairs(state.all) do
          for z in pairs(e.zones) do
            if not counts[z] then names[#names + 1] = z end
            counts[z] = (counts[z] or 0) + 1
          end
        end
        table.sort(names)
        for _, z in ipairs(names) do
          root:CreateRadio(string.format("%s (%d)", z, counts[z]), function() return state.filter.zone == z end, function() setZoneFilter(z) end)
        end
      end)
      return dd
    end
  end
  -- Fallback: a button that cycles through zones.
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(170, 22)
  b:SetText(allLabel())
  b:SetScript("OnClick", function()
    local names, seen = {}, {}
    for _, e in ipairs(state.all) do for z in pairs(e.zones) do if not seen[z] then seen[z] = true names[#names + 1] = z end end end
    table.sort(names)
    local idx = 0
    for i, z in ipairs(names) do if z == state.filter.zone then idx = i end end
    setZoneFilter(names[idx + 1]) -- nil after the last one = all zones
  end)
  return b
end

local function build()
  frame = CreateFrame("Frame", "DropperFrame", UIParent, "BackdropTemplate")
  frame:SetSize(DEFAULT_W, DEFAULT_H)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetMovable(true)
  frame:SetResizable(true)
  if frame.SetResizeBounds then frame:SetResizeBounds(MIN_W, MIN_H) elseif frame.SetMinResize then frame:SetMinResize(MIN_W, MIN_H) end
  frame:EnableMouse(true)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() saveLayout() end)
  frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  frame:Hide()
  tinsert(UISpecialFrames, "DropperFrame")

  local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -16)
  title:SetText("Dropper")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  -- view switch: Items | My Loot
  frame.viewButtons = {}
  local prevView
  for _, v in ipairs({ { "items", "Items" }, { "mobs", "My Loot" } }) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b:SetSize(72, 20)
    b:SetText(v[2])
    b.view = v[1]
    if prevView then b:SetPoint("LEFT", prevView, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 18, -14) end
    b:SetScript("OnClick", function() setView(v[1]) end)
    frame.viewButtons[#frame.viewButtons + 1] = b
    prevView = b
  end
  frame.viewButtons[1]:LockHighlight()

  -- resize grip
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -10, 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() saveLayout() end)

  -- back button: returns to the previously shown item or mob
  local back = CreateFrame("Button", nil, frame)
  back:SetSize(26, 26)
  back:SetPoint("TOPLEFT", 18, -43)
  back:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
  back:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
  back:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
  back:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  back:SetScript("OnClick", function() goBack() end)
  back:SetScript("OnEnter", function(self)
    local prev = state.history[#state.history]
    if not prev then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Back", 1, 0.82, 0)
    if prev.view == "mobs" then
      local ent = sourceEntity(prev.mobKind, prev.id)
      if ent then GameTooltip:AddLine(ent.name .. " |cff888888(My Loot)|r", 1, 1, 1) end
    else
      local it = DB.GetItem(prev.id)
      if it then GameTooltip:AddLine(qcolor(it.name, it.quality), 1, 1, 1) end
    end
    GameTooltip:AddLine(#state.history .. " in history", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  back:SetScript("OnLeave", function() GameTooltip:Hide() end)
  back:Disable()
  frame.back = back

  -- search box
  local search = CreateFrame("EditBox", "DropperSearchBox", frame, "SearchBoxTemplate")
  search:SetSize(280, 24)
  search:SetPoint("LEFT", back, "RIGHT", 8, 0)
  search:SetAutoFocus(false)
  if search.Instructions then search.Instructions:SetText("Item name, link or id") end
  frame.search = search
  local pending
  search:HookScript("OnTextChanged", function(self, userInput)
    local text = self:GetText()
    if frame.restoring then return end -- view switches and goBack set the text themselves
    if not userInput and text ~= "" then return end
    pending = text
    C_Timer.After(0.2, function()
      if pending == text and frame:IsShown() then runSearch(text) end
    end)
  end)
  search:SetScript("OnEnterPressed", function(self) runSearch(self:GetText()) self:ClearFocus() end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

  local clearPins = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  clearPins:SetSize(110, 22)
  clearPins:SetPoint("LEFT", search, "RIGHT", 10, 0)
  clearPins:SetText("Clear map pins")
  clearPins:SetScript("OnClick", function() if ns.Map then ns.Map.Clear() end end)

  -- results list (fixed height): items or looted mobs/nodes
  local resultsPanel = CreateFrame("Frame", nil, frame)
  resultsPanel:SetPoint("TOPLEFT", 20, -76)
  resultsPanel:SetPoint("TOPRIGHT", -20, -76)
  resultsPanel:SetHeight(RESULT_ROWS * RESULT_H)
  frame.results = makeList(resultsPanel, RESULT_H, "DropperResultsScroll",
    function(row)
      if row.src then selectMob(row.src.kind, row.src.id)
      elseif row.item then selectItem(row.item.id) end
    end,
    function(row)
      if row.item then
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        GameTooltip:SetItemByID(row.item.id)
        GameTooltip:Show()
      elseif row.src then
        GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
        GameTooltip:SetText(row.src.name, 1, 0.82, 0)
        GameTooltip:AddLine(string.format("%d %s, %d different items", row.src.looted, row.src.kind == "obj" and "opened" or "corpses looted", row.src.items), 0.8, 0.8, 0.8)
        GameTooltip:Show()
      end
    end)
  ensureRows(frame.results, RESULT_ROWS)
  for _, r in ipairs(frame.results.rows) do r.left:SetPoint("RIGHT", r, "RIGHT", -90, 0) end
  frame.results.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, RESULT_H, refreshResults) end)
  frame.resultsEmpty = resultsPanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.resultsEmpty:SetPoint("TOPLEFT", 4, -4)
  frame.resultsEmpty:SetText("No items match.")
  frame.resultsEmpty:Hide()

  -- header: selected item or mob
  local header = CreateFrame("Button", nil, frame)
  header:SetPoint("TOPLEFT", resultsPanel, "BOTTOMLEFT", 0, -10)
  header:SetPoint("TOPRIGHT", resultsPanel, "BOTTOMRIGHT", 0, -10)
  header:SetHeight(36)
  header.icon = header:CreateTexture(nil, "ARTWORK")
  header.icon:SetSize(32, 32)
  header.icon:SetPoint("LEFT", 2, 0)
  header.name = header:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  header.name:SetPoint("TOPLEFT", header.icon, "TOPRIGHT", 8, -1)
  header.name:SetPoint("RIGHT", header, "RIGHT", -4, 0)
  header.name:SetJustifyH("LEFT")
  header.info = header:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  header.info:SetPoint("BOTTOMLEFT", header.icon, "BOTTOMRIGHT", 8, 1)
  header:SetScript("OnEnter", function(self)
    if state.view == "items" and state.item then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(state.item.id)
      GameTooltip:Show()
    end
  end)
  header:SetScript("OnLeave", function() GameTooltip:Hide() end)
  header:SetScript("OnClick", function()
    if state.view == "mobs" and state.mob and ns.Map then
      local ok, err
      if state.mob.kind == "obj" then ok, err = ns.Map.ShowObject(state.mob.id) else ok, err = ns.Map.ShowNpc(state.mob.id) end
      if not ok and err then UIErrorsFrame:AddMessage("Dropper: " .. err, 1, 0.5, 0) end
    elseif state.item and IsModifiedClick("CHATLINK") then
      ChatEdit_InsertLink(itemLink(state.item))
    end
  end)
  header:Hide()
  frame.header = header

  -- tabs
  frame.tabs = {}
  local prev
  for i, k in ipairs(KINDS) do
    local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    tab:SetSize(80, 22)
    tab:SetText(k.label)
    tab.kind = k.key
    if prev then tab:SetPoint("LEFT", prev, "RIGHT", 4, 0) else tab:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8) end
    tab:SetScript("OnClick", function() selectKind(k.key) end)
    tab:Hide()
    frame.tabs[i] = tab
    prev = tab
  end

  -- filter row: zone dropdown, name filter, hide friendly / hide SoD
  local filterRow = CreateFrame("Frame", nil, frame)
  filterRow:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -36)
  filterRow:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -36)
  filterRow:SetHeight(24)
  frame.filterRow = filterRow
  frame.zoneDropdown = makeZoneDropdown(filterRow)
  frame.zoneDropdown:SetPoint("LEFT", filterRow, "LEFT", 0, 0)
  updateZoneDropdown()

  local nameFilter = CreateFrame("EditBox", "DropperNameFilter", filterRow, "InputBoxTemplate")
  nameFilter:SetSize(120, 20)
  nameFilter:SetPoint("LEFT", frame.zoneDropdown, "RIGHT", 14, 0)
  nameFilter:SetAutoFocus(false)
  nameFilter:SetTextInsets(4, 4, 0, 0)
  nameFilter.placeholder = nameFilter:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  nameFilter.placeholder:SetPoint("LEFT", 6, 0)
  nameFilter.placeholder:SetText("filter name")
  local pendingFilter
  nameFilter:SetScript("OnTextChanged", function(self)
    local text = self:GetText()
    self.placeholder:SetShown(text == "")
    pendingFilter = text
    C_Timer.After(0.15, function()
      if pendingFilter == text then state.filter.text = text rebuildSourceView(true) end
    end)
  end)
  nameFilter:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
  nameFilter:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  frame.nameFilter = nameFilter

  local hideFriendly = CreateFrame("CheckButton", nil, filterRow, "UICheckButtonTemplate")
  hideFriendly:SetSize(24, 24)
  hideFriendly:SetPoint("LEFT", nameFilter, "RIGHT", 10, 0)
  hideFriendly.label = hideFriendly:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  hideFriendly.label:SetPoint("LEFT", hideFriendly, "RIGHT", 2, 0)
  hideFriendly.label:SetText("Hide friendly")
  hideFriendly:SetScript("OnClick", function(self)
    if isRecipeMode() then
      state.filter.hideSoD = self:GetChecked() and true or false
    else
      state.filter.hideFriendly = self:GetChecked() and true or false
    end
    savePrefs()
    rebuildSourceView(true)
  end)
  frame.hideFriendly = hideFriendly

  -- column headers
  local colRow = CreateFrame("Frame", nil, frame)
  colRow:SetPoint("TOPLEFT", filterRow, "BOTTOMLEFT", 0, -6)
  colRow:SetPoint("TOPRIGHT", filterRow, "BOTTOMRIGHT", -24, -6)
  colRow:SetHeight(18)
  frame.columns = {}
  local function colHeader(key, text, anchorFn)
    local h = CreateFrame("Button", nil, colRow)
    h:SetHeight(18)
    h.key = key
    h.text = h:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    h.text:SetPoint("LEFT", 4, 0)
    h.text:SetText(text)
    h.arrow = h:CreateTexture(nil, "ARTWORK")
    h.arrow:SetSize(8, 8)
    h.arrow:SetTexture("Interface\\Buttons\\UI-SortArrow")
    h.arrow:SetPoint("LEFT", h.text, "RIGHT", 2, 0)
    h:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    h:SetScript("OnClick", function()
      local sort = currentSort()
      if sort.key == key then sort.desc = not sort.desc
      else sort.key, sort.desc = key, (key == "chance") end
      savePrefs()
      rebuildSourceView(true)
    end)
    anchorFn(h)
    frame.columns[#frame.columns + 1] = h
    return h
  end
  colHeader("chance", "Chance", function(h) h:SetPoint("RIGHT", colRow, "RIGHT", 0, 0) h:SetWidth(COL.chance + 4) h.text:ClearAllPoints() h.text:SetPoint("RIGHT", -4, 0) h.arrow:ClearAllPoints() h.arrow:SetPoint("RIGHT", h.text, "LEFT", -2, 0) end)
  colHeader("zone", "Zone", function(h) h:SetPoint("RIGHT", colRow, "RIGHT", -(COL.chance + 8), 0) h:SetWidth(COL.zone) end)
  colHeader("level", "Lvl", function(h) h:SetPoint("RIGHT", colRow, "RIGHT", -(COL.chance + COL.zone + 12), 0) h:SetWidth(COL.level) end)
  colHeader("name", "Source", function(h) h:SetPoint("LEFT", colRow, "LEFT", 0, 0) h:SetPoint("RIGHT", colRow, "RIGHT", -(COL.chance + COL.zone + COL.level + 16), 0) end)

  -- lower list: fills the remaining height
  local sourcesPanel = CreateFrame("Frame", nil, frame)
  sourcesPanel:SetPoint("TOPLEFT", colRow, "BOTTOMLEFT", 0, -2)
  sourcesPanel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, BOTTOM_RESERVE)
  frame.sourcesPanel = sourcesPanel
  frame.sources = makeList(sourcesPanel, SOURCE_H, "DropperSourcesScroll",
    function(row)
      local e = row.entry
      if not e then return end
      if e.isLoot then
        if IsModifiedClick("CHATLINK") and e.item then ChatEdit_InsertLink(itemLink(e.item)) return end
        openItemFromLoot(e.id)
        return
      end
      if e.isRecipe then
        -- Used In: go to the crafted item. Created By: go to the pattern/plans that teach it.
        local targetId = e.recipe and (e.isMade and e.recipe.teachItem or (not e.isMade and e.recipe.createdItem))
        local target = targetId and DB.GetItem(targetId)
        if not target then
          if e.isMade then UIErrorsFrame:AddMessage("Dropper: taught by a trainer, no recipe item to look up", 1, 0.8, 0) end
          return
        end
        if IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(itemLink(target)) return end
        UI.Open(tostring(target.id))
        return
      end
      if not ns.Map then return end
      local ok, err
      if e.isObject then ok, err = ns.Map.ShowObject(e.id) else ok, err = ns.Map.ShowNpc(e.id) end
      if not ok and err then UIErrorsFrame:AddMessage("Dropper: " .. err, 1, 0.5, 0) end
    end,
    function(row)
      local e = row.entry
      if not e then return end
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      if e.isLoot then lootTooltip(e)
      elseif e.isRecipe then recipeTooltip(e)
      else sourceTooltip(e) end
      GameTooltip:Show()
    end,
    layoutSourceColumns)
  frame.sources.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, SOURCE_H, refreshSources) end)
  sourcesPanel:SetScript("OnSizeChanged", relayoutSources)

  frame.sourceNote = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.sourceNote:SetPoint("TOPLEFT", sourcesPanel, "BOTTOMLEFT", 4, -4)
  frame.sourceNote:SetPoint("TOPRIGHT", sourcesPanel, "BOTTOMRIGHT", -4, -4)
  frame.sourceNote:SetJustifyH("LEFT")

  local credit = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  credit:SetPoint("BOTTOM", 0, 14)
  local _, meta = DB.Stats()
  credit:SetText("Drop data: CMaNGOS classic-db · spawns: QuestieDB · build " .. tostring((meta.generated or "?"):sub(1, 10)))

  restoreLayout()
  updateFilterControls()
  relayoutSources()
  frame:SetScript("OnShow", function()
    relayoutSources()
    if state.view == "mobs" then state.results = mobSearch(state.query) end -- pick up new loot
    refreshResults()
    refreshSources()
  end)
end

---------------------------------------------------------------- public API
-- Open the Items view, optionally searching for `query`.
function UI.Open(query)
  if not frame then build() end
  frame:Show()
  setView("items")
  if query and query ~= "" then
    setSearchText(query)
    runSearch(query)
  else
    frame.search:SetFocus()
  end
end

-- Open the My Loot view, optionally searching for a mob/node name.
function UI.OpenLoot(query)
  if not frame then build() end
  frame:Show()
  setView("mobs")
  setSearchText(query or "")
  runSearch(query or "")
  if not query or query == "" then frame.search:SetFocus() end
end

-- Show/hide, keeping whichever view was open.
function UI.Toggle()
  if not frame then UI.Open() return end
  if frame:IsShown() then frame:Hide() else frame:Show() end
end

function UI.ShowItem(id)
  UI.Open(tostring(id))
end

-- Shift-clicking an item while the search box has focus searches it in the Items view.
hooksecurefunc("ChatEdit_InsertLink", function(link)
  if frame and frame:IsShown() and frame.search:HasFocus() and link and link:find("|Hitem:") then
    setView("items")
    setSearchText(link)
    runSearch(link)
  end
end)

function Dropper_OnAddonCompartmentClick()
  UI.Toggle()
end
