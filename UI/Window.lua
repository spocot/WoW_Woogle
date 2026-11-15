-- Search window: search box -> item matches -> source tabs -> filterable, sortable rows that pin
-- spawns on the map. Resizable; the source list grows with the window.
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM
local DB, Search = ns.DB, ns.Search
local UI = {}
ns.UI = UI

local DEFAULT_W, DEFAULT_H = 540, 640
local MIN_W, MIN_H = 480, 480
local RESULT_ROWS, RESULT_H = 5, 20
local SOURCE_H = 22
local BOTTOM_RESERVE = 54 -- note + credit under the source list
local COL = { chance = 56, zone = 150, level = 44 } -- fixed column widths; name takes the rest
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
local KINDS = {
  { key = "drops", label = "Dropped by", object = false },
  { key = "objs", label = "Contained in", object = true },
  { key = "skin", label = "Skinned from", object = false },
  { key = "pick", label = "Pickpocketed", object = false },
}
local ALL_ZONES = "All zones"

local frame
local state = {
  results = {}, item = nil, kind = "drops",
  all = {},      -- every source of the current item/kind, enriched
  sources = {},  -- after filter + sort
  more = 0,
  sort = { key = "chance", desc = true },
  filter = { zone = nil, text = "", hideFriendly = false },
}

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

---------------------------------------------------------------- source model
-- Enrich a raw source with everything the list needs to show, filter and sort.
local function enrich(s, isObject)
  local e = isObject and DB.GetObject(s.id) or DB.GetNpc(s.id)
  local entry = { id = s.id, chance = s.chance, quest = s.quest, isObject = isObject, zones = {} }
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

local function buildSources()
  state.all, state.more = {}, 0
  if not state.item then return end
  local list, more = DB.GetSources(state.item.id, state.kind)
  state.more = more or 0
  local isObject = state.kind == "objs"
  for i, s in ipairs(list or {}) do state.all[i] = enrich(s, isObject) end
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
  zone = function(a, b) return a.zone < b.zone end,
  chance = function(a, b) return a.chance < b.chance end,
}

local function applyFilterSort()
  local f = state.filter
  local text = f.text ~= "" and string.lower(f.text) or nil
  local out = {}
  for _, e in ipairs(state.all) do
    local ok = true
    if f.zone and not e.zones[f.zone] then ok = false end
    if ok and text and not e.lname:find(text, 1, true) then ok = false end
    if ok and f.hideFriendly and e.farmable == false then ok = false end
    if ok then out[#out + 1] = e end
  end
  local key, desc = state.sort.key, state.sort.desc
  local less = comparators[key] or comparators.chance
  table.sort(out, function(a, b)
    if key == "chance" then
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
  for i = 1, list.visible do
    local row = list.rows[i]
    local r = state.results[i + offset]
    if r then
      local item = DB.GetItem(r.id)
      row.item = item
      row.left:SetText(qcolor(item.name, item.quality))
      row.right:SetText(item.hasDrops and "" or "|cff666666no drops|r")
      if state.item and state.item.id == item.id then row:LockHighlight() else row:UnlockHighlight() end
      row:Show()
    else
      row.item = nil
      row:Hide()
    end
  end
  frame.resultsEmpty:SetShown(total == 0 and frame.search:GetText() ~= "")
end

local function updateSortArrows()
  for _, h in ipairs(frame.columns) do
    if h.key == state.sort.key then
      h.arrow:Show()
      if state.sort.desc then h.arrow:SetTexCoord(0, 0.5625, 0, 1) else h.arrow:SetTexCoord(0, 0.5625, 1, 0) end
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
      row.right:SetText(fmtChance(e.chance) .. (e.quest and " |cffffff00Q|r" or ""))
      row:Show()
    else
      row.entry = nil
      row:Hide()
    end
  end
  local note
  if state.item then
    if #state.all == 0 then note = "No known sources of this kind."
    else
      local filtered = total ~= #state.all and string.format(" (%d of %d after filters)", total, #state.all) or ""
      note = string.format("%d sources%s%s. Click a row to show spawn points on the map.", #state.all, filtered, state.more > 0 and (" (+" .. state.more .. " rarer not listed)") or "")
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
    dd:SetDefaultText(state.filter.zone or ALL_ZONES)
    if dd.Update then dd:Update() end
  elseif dd.SetText then
    dd:SetText(state.filter.zone or ALL_ZONES) -- fallback cycling button
  end
end

local function setZoneFilter(zone)
  state.filter.zone = zone
  updateZoneDropdown()
  rebuildSourceView(true)
end

local function selectKind(kind)
  state.kind = kind
  for _, tab in ipairs(frame.tabs) do
    if tab.kind == kind then tab:LockHighlight() else tab:UnlockHighlight() end
  end
  buildSources()
  updateZoneDropdown()
  rebuildSourceView(true)
end

local function kindHasData(item, kind)
  return (kind == "drops" and item.hasDrops) or (kind == "objs" and item.hasObjects) or (kind == "skin" and item.hasSkinning) or (kind == "pick" and item.hasPickpocket) or false
end

local function selectItem(id)
  local item = DB.GetItem(id)
  state.item = item
  if not item then
    frame.header:Hide()
    for _, tab in ipairs(frame.tabs) do tab:Hide() end
    state.all = {}
    rebuildSourceView(true)
    refreshResults()
    return
  end
  frame.header:Show()
  frame.header.icon:SetTexture(itemIcon(id))
  frame.header.name:SetText(qcolor(item.name, item.quality))
  frame.header.info:SetText(string.format("ilvl %d  |cff888888id %d|r", item.itemLevel or 0, id))
  local firstKind
  for _, tab in ipairs(frame.tabs) do
    local has = kindHasData(item, tab.kind)
    tab:SetShown(has)
    if has and not firstKind then firstKind = tab.kind end
  end
  selectKind(kindHasData(item, state.kind) and state.kind or firstKind or "drops")
  refreshResults()
end

local function runSearch(text)
  state.results = Search.Find(text, 60)
  FauxScrollFrame_SetOffset(frame.results.scroll, 0)
  refreshResults()
  if #state.results == 1 or (state.results[1] and state.results[1].score == 3) then
    selectItem(state.results[1].id)
  elseif state.item and not state.results[1] then
    selectItem(nil)
  end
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

local function restoreLayout()
  local w = db().window
  frame:SetSize(math.max(MIN_W, w.width or DEFAULT_W), math.max(MIN_H, w.height or DEFAULT_H))
  frame:ClearAllPoints()
  if w.point then frame:SetPoint(w.point, UIParent, w.relPoint or w.point, w.x or 0, w.y or 0) else frame:SetPoint("CENTER") end
  local ui = db().ui
  if ui.sortKey then state.sort.key, state.sort.desc = ui.sortKey, ui.sortDesc and true or false end
  state.filter.hideFriendly = ui.hideFriendly and true or false
end

local function savePrefs()
  local ui = db().ui
  ui.sortKey, ui.sortDesc, ui.hideFriendly = state.sort.key, state.sort.desc, state.filter.hideFriendly
end

---------------------------------------------------------------- frame construction
local function makeZoneDropdown(parent)
  if DropdownButtonMixin and CreateFrame then
    local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if ok and dd and dd.SetupMenu then
      dd:SetWidth(170)
      dd:SetupMenu(function(_, root)
        if root.SetScrollMode then root:SetScrollMode(320) end
        root:CreateRadio(ALL_ZONES, function() return state.filter.zone == nil end, function() setZoneFilter(nil) end)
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
  b:SetText(ALL_ZONES)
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

  -- resize grip
  local grip = CreateFrame("Button", nil, frame)
  grip:SetSize(16, 16)
  grip:SetPoint("BOTTOMRIGHT", -10, 10)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing() saveLayout() end)

  -- search box
  local search = CreateFrame("EditBox", "DropperSearchBox", frame, "SearchBoxTemplate")
  search:SetSize(300, 24)
  search:SetPoint("TOPLEFT", 24, -44)
  search:SetAutoFocus(false)
  if search.Instructions then search.Instructions:SetText("Item name, link or id") end
  frame.search = search
  local pending
  search:HookScript("OnTextChanged", function(self, userInput)
    local text = self:GetText()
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

  -- results list (fixed height)
  local resultsPanel = CreateFrame("Frame", nil, frame)
  resultsPanel:SetPoint("TOPLEFT", 20, -76)
  resultsPanel:SetPoint("TOPRIGHT", -20, -76)
  resultsPanel:SetHeight(RESULT_ROWS * RESULT_H)
  frame.results = makeList(resultsPanel, RESULT_H, "DropperResultsScroll",
    function(row) if row.item then selectItem(row.item.id) end end,
    function(row)
      if not row.item then return end
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(row.item.id)
      GameTooltip:Show()
    end)
  ensureRows(frame.results, RESULT_ROWS)
  for _, r in ipairs(frame.results.rows) do r.left:SetPoint("RIGHT", r, "RIGHT", -70, 0) end
  frame.results.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, RESULT_H, refreshResults) end)
  frame.resultsEmpty = resultsPanel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.resultsEmpty:SetPoint("TOPLEFT", 4, -4)
  frame.resultsEmpty:SetText("No items match.")
  frame.resultsEmpty:Hide()

  -- item header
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
    if not state.item then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(state.item.id)
    GameTooltip:Show()
  end)
  header:SetScript("OnLeave", function() GameTooltip:Hide() end)
  header:SetScript("OnClick", function()
    if state.item and IsModifiedClick("CHATLINK") then ChatEdit_InsertLink(itemLink(state.item)) end
  end)
  header:Hide()
  frame.header = header

  -- tabs
  frame.tabs = {}
  local prev
  for i, k in ipairs(KINDS) do
    local tab = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    tab:SetSize(104, 22)
    tab:SetText(k.label)
    tab.kind = k.key
    if prev then tab:SetPoint("LEFT", prev, "RIGHT", 4, 0) else tab:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8) end
    tab:SetScript("OnClick", function() selectKind(k.key) end)
    tab:Hide()
    frame.tabs[i] = tab
    prev = tab
  end

  -- filter row: zone dropdown, name filter, hide friendly
  local filterRow = CreateFrame("Frame", nil, frame)
  filterRow:SetPoint("TOPLEFT", frame.tabs[1], "BOTTOMLEFT", 0, -6)
  filterRow:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -36)
  filterRow:SetHeight(24)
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
    state.filter.hideFriendly = self:GetChecked() and true or false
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
      if state.sort.key == key then state.sort.desc = not state.sort.desc
      else state.sort.key, state.sort.desc = key, (key == "chance") end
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

  -- sources list: fills the remaining height
  local sourcesPanel = CreateFrame("Frame", nil, frame)
  sourcesPanel:SetPoint("TOPLEFT", colRow, "BOTTOMLEFT", 0, -2)
  sourcesPanel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -20, BOTTOM_RESERVE)
  frame.sourcesPanel = sourcesPanel
  frame.sources = makeList(sourcesPanel, SOURCE_H, "DropperSourcesScroll",
    function(row)
      local e = row.entry
      if not e or not ns.Map then return end
      local ok, err = e.isObject and ns.Map.ShowObject(e.id) or ns.Map.ShowNpc(e.id)
      if not ok and err then UIErrorsFrame:AddMessage("Dropper: " .. err, 1, 0.5, 0) end
    end,
    function(row)
      local e = row.entry
      if not e then return end
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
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
      GameTooltip:AddLine("Chance: " .. fmtChance(e.chance) .. (e.quest and " (quest drop)" or "") .. "  |cff888888Classic data|r", 0.9, 0.9, 0.9)
      GameTooltip:AddLine("Click to show on the map", 0.5, 0.8, 1)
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
  hideFriendly:SetChecked(state.filter.hideFriendly)
  relayoutSources()
  frame:SetScript("OnShow", function() relayoutSources() refreshResults() refreshSources() end)
end

---------------------------------------------------------------- public API
function UI.Open(query)
  if not frame then build() end
  frame:Show()
  if query and query ~= "" then
    frame.search:SetText(query)
    runSearch(query)
  else
    frame.search:SetFocus()
  end
end

function UI.Toggle()
  if frame and frame:IsShown() then frame:Hide() else UI.Open() end
end

function UI.ShowItem(id)
  UI.Open(tostring(id))
end

-- Shift-clicking an item while the search box has focus puts the link into it.
hooksecurefunc("ChatEdit_InsertLink", function(link)
  if frame and frame:IsShown() and frame.search:HasFocus() and link then
    frame.search:SetText(link)
    runSearch(link)
  end
end)

function Dropper_OnAddonCompartmentClick()
  UI.Toggle()
end
