-- Search window: search box -> item matches -> source tabs -> rows that pin spawns on the map.
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM
local DB, Search = ns.DB, ns.Search
local UI = {}
ns.UI = UI

local WIDTH, HEIGHT = 480, 600
local RESULT_ROWS, RESULT_H = 5, 20
local SOURCE_ROWS, SOURCE_H = 14, 22
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }
local KINDS = {
  { key = "drops", label = "Dropped by", object = false },
  { key = "objs", label = "Contained in", object = true },
  { key = "skin", label = "Skinned from", object = false },
  { key = "pick", label = "Pickpocketed", object = false },
}

local frame
local state = { results = {}, item = nil, kind = "drops", sources = {}, more = 0 }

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

---------------------------------------------------------------- building blocks
local function makeRow(parent, height, onClick, onEnter)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(height)
  b:SetPoint("LEFT", parent, "LEFT", 0, 0)
  b:SetPoint("RIGHT", parent, "RIGHT", -22, 0)
  b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  b.left = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  b.left:SetPoint("LEFT", 4, 0)
  b.left:SetJustifyH("LEFT")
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

local function makeList(parent, rows, rowHeight, name, onClick, onEnter)
  local list = { rows = {}, rowHeight = rowHeight, visible = rows }
  list.scroll = CreateFrame("ScrollFrame", name, parent, "FauxScrollFrameTemplate")
  list.scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)
  list.scroll:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -24, 0)
  for i = 1, rows do
    local r = makeRow(parent, rowHeight, onClick, onEnter)
    r:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * rowHeight)
    r:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -24, -(i - 1) * rowHeight)
    r.index = i
    list.rows[i] = r
  end
  return list
end

---------------------------------------------------------------- rendering
local function refreshResults()
  local list = frame.results
  local total = #state.results
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  for i, row in ipairs(list.rows) do
    local r = state.results[i + offset]
    if r then
      local item = DB.GetItem(r.id)
      row.item = item
      row.left:SetText(qcolor(item.name, item.quality))
      row.mid:SetText("")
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

local function refreshSources()
  local list = frame.sources
  local total = #state.sources
  FauxScrollFrame_Update(list.scroll, total, list.visible, list.rowHeight)
  local offset = FauxScrollFrame_GetOffset(list.scroll)
  local kind = state.kind
  local isObject = kind == "objs"
  for i, row in ipairs(list.rows) do
    local s = state.sources[i + offset]
    if s then
      row.source, row.isObject = s, isObject
      if isObject then
        local o = DB.GetObject(s.id)
        row.left:SetText(o and o.name or ("object " .. s.id))
        row.mid:SetText(o and DB.DescribeLocation(o) or "")
      else
        local n = DB.GetNpc(s.id)
        if n then
          local lvl = n.minLevel == n.maxLevel and tostring(n.minLevel) or (n.minLevel .. "-" .. n.maxLevel)
          local rank = n.rankName ~= "" and (" |cffff8800" .. n.rankName .. "|r") or ""
          local friendly = s.farmable == false and " |cff888888(friendly)|r" or ""
          row.left:SetText(string.format("%s |cff888888[%s]|r%s%s", n.name, lvl, rank, friendly))
          row.mid:SetText(DB.DescribeLocation(n))
        else
          row.left:SetText("npc " .. s.id)
          row.mid:SetText("")
        end
      end
      row.right:SetText(fmtChance(s.chance) .. (s.quest and " |cffffff00Q|r" or ""))
      row:Show()
    else
      row.source = nil
      row:Hide()
    end
  end
  local note
  if state.item then
    if total == 0 then note = "No known sources of this kind."
    else note = string.format("%d sources%s. Click a row to show spawn points on the map.", total, state.more > 0 and (" (+" .. state.more .. " rarer not listed)") or "") end
  end
  frame.sourceNote:SetText(note or "")
end

local function selectKind(kind)
  state.kind = kind
  for _, tab in ipairs(frame.tabs) do
    if tab.kind == kind then tab:LockHighlight() else tab:UnlockHighlight() end
  end
  if state.item then
    local list, more = DB.GetSources(state.item.id, kind)
    list = list or {}
    if kind ~= "objs" then list = DB.SortSources(list) end
    state.sources, state.more = list, more or 0
  else
    state.sources, state.more = {}, 0
  end
  FauxScrollFrame_SetOffset(frame.sources.scroll, 0)
  refreshSources()
end

local function selectItem(id)
  local item = DB.GetItem(id)
  state.item = item
  if not item then
    frame.header:Hide()
    for _, tab in ipairs(frame.tabs) do tab:Hide() end
    state.sources = {}
    refreshSources()
    return
  end
  frame.header:Show()
  frame.header.icon:SetTexture(itemIcon(id))
  frame.header.name:SetText(qcolor(item.name, item.quality))
  frame.header.info:SetText(string.format("ilvl %d  |cff888888id %d|r", item.itemLevel or 0, id))
  -- tabs: show only kinds that have data, default to the first one with data
  local firstKind
  for _, tab in ipairs(frame.tabs) do
    local has = (tab.kind == "drops" and item.hasDrops) or (tab.kind == "objs" and item.hasObjects) or (tab.kind == "skin" and item.hasSkinning) or (tab.kind == "pick" and item.hasPickpocket)
    tab:SetShown(has)
    if has and not firstKind then firstKind = tab.kind end
  end
  local kind = state.kind
  local keep = (kind == "drops" and item.hasDrops) or (kind == "objs" and item.hasObjects) or (kind == "skin" and item.hasSkinning) or (kind == "pick" and item.hasPickpocket)
  selectKind(keep and kind or firstKind or "drops")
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

---------------------------------------------------------------- frame construction
local function build()
  frame = CreateFrame("Frame", "DropperFrame", UIParent, "BackdropTemplate")
  frame:SetSize(WIDTH, HEIGHT)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("HIGH")
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:SetClampedToScreen(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
  frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  frame:Hide()
  tinsert(UISpecialFrames, "DropperFrame")

  local title = frame:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -16)
  title:SetText("Dropper")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  -- search box
  local search = CreateFrame("EditBox", "DropperSearchBox", frame, "SearchBoxTemplate")
  search:SetSize(300, 24)
  search:SetPoint("TOPLEFT", 24, -44)
  search:SetAutoFocus(false)
  search.Instructions:SetText("Item name, link or id")
  frame.search = search
  local pending
  search:HookScript("OnTextChanged", function(self, userInput)
    local text = self:GetText()
    if not userInput and text ~= "" then return end -- programmatic SetText already ran its search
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

  -- results list
  local resultsPanel = CreateFrame("Frame", nil, frame)
  resultsPanel:SetPoint("TOPLEFT", 20, -76)
  resultsPanel:SetPoint("TOPRIGHT", -20, -76)
  resultsPanel:SetHeight(RESULT_ROWS * RESULT_H)
  frame.results = makeList(resultsPanel, RESULT_ROWS, RESULT_H, "DropperResultsScroll",
    function(row) if row.item then selectItem(row.item.id) end end,
    function(row)
      if not row.item then return end
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      GameTooltip:SetItemByID(row.item.id)
      GameTooltip:Show()
    end)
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

  -- sources list
  local sourcesPanel = CreateFrame("Frame", nil, frame)
  sourcesPanel:SetPoint("TOPLEFT", frame.tabs[1], "BOTTOMLEFT", 0, -8)
  sourcesPanel:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -38)
  sourcesPanel:SetHeight(SOURCE_ROWS * SOURCE_H)
  frame.sources = makeList(sourcesPanel, SOURCE_ROWS, SOURCE_H, "DropperSourcesScroll",
    function(row)
      local s = row.source
      if not s or not ns.Map then return end
      local ok, err = row.isObject and ns.Map.ShowObject(s.id) or ns.Map.ShowNpc(s.id)
      if not ok and err then UIErrorsFrame:AddMessage("Dropper: " .. err, 1, 0.5, 0) end
    end,
    function(row)
      local s = row.source
      if not s then return end
      GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
      local e = row.isObject and DB.GetObject(s.id) or DB.GetNpc(s.id)
      if not e then return end
      GameTooltip:SetText(e.name, 1, 0.82, 0)
      if e.subName and e.subName ~= "" then GameTooltip:AddLine(e.subName, 0.8, 0.8, 0.8) end
      if e.spawns then
        for uiMap, pts in pairs(e.spawns) do
          GameTooltip:AddDoubleLine(DB.GetMapName(uiMap), #pts .. " spawn points", 1, 1, 1, 0.7, 0.7, 0.7)
        end
      end
      if e.instances then
        for _, area in ipairs(e.instances) do
          local inst = DB.GetInstance(area)
          GameTooltip:AddLine("Inside " .. (inst and inst.name or ("instance " .. area)), 1, 1, 1)
        end
      end
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Chance: " .. fmtChance(s.chance) .. (s.quest and " (quest drop)" or "") .. "  |cff888888Classic data|r", 0.9, 0.9, 0.9)
      GameTooltip:AddLine("Click to show on the map", 0.5, 0.8, 1)
      GameTooltip:Show()
    end)
  frame.sources.scroll:SetScript("OnVerticalScroll", function(self, offset) FauxScrollFrame_OnVerticalScroll(self, offset, SOURCE_H, refreshSources) end)
  for _, row in ipairs(frame.sources.rows) do
    row.left:SetPoint("RIGHT", row, "RIGHT", -170, 0)
    row.mid:SetPoint("RIGHT", row, "RIGHT", -54, 0)
    row.mid:SetWidth(112)
  end

  frame.sourceNote = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  frame.sourceNote:SetPoint("TOPLEFT", sourcesPanel, "BOTTOMLEFT", 4, -6)
  frame.sourceNote:SetPoint("TOPRIGHT", sourcesPanel, "BOTTOMRIGHT", -4, -6)
  frame.sourceNote:SetJustifyH("LEFT")

  local credit = frame:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  credit:SetPoint("BOTTOM", 0, 14)
  local _, meta = DB.Stats()
  credit:SetText("Drop data: CMaNGOS classic-db · spawns: QuestieDB · build " .. tostring((meta.generated or "?"):sub(1, 10)))

  frame:SetScript("OnShow", function() refreshResults() refreshSources() end)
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
  UI.Open()
  frame.search:SetText(tostring(id))
  runSearch(tostring(id))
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
