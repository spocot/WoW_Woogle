-- The All page: one search box across items, quests, NPCs, spells, objects, zones and your lists (Search.All), a
-- la a web search: a big box with "Woogle Search" and "I'm Feeling Lucky", then the top results
-- mixed across kinds, then a section per kind with a "Show all" link into that kind's view.
-- The window (UI/Window.lua, SearchView) creates it, shows it over its body and sets the callbacks.
local ADDON, ns = ...
local SearchPage = {}
ns.SearchPage = SearchPage

SearchPage.ROW_H = 20
SearchPage.SECTION_ROWS = 5 -- rows per section; the rest behind "Show all"
SearchPage.KIND_LABEL = { item = "Items", quest = "Quests", npc = "NPCs", spell = "Spells", object = "Objects",
                          zone = "Zones", faction = "Factions", list = "Your lists" }
SearchPage.KIND_TAG = { item = "|cff66b3ffItem|r", quest = "|cffffd100Quest|r", npc = "|cffff8060NPC|r",
                        spell = "|cffb48cffSpell|r", object = "|cffd0b070Object|r",
                        zone = "|cff7fc97fZone|r", faction = "|cff33ff99Faction|r", list = "|cffc0a0ffList|r" }

-- The rows the page shows for a Search.All result: { header = text } | { entry = e } |
-- { showAll = kind, count = n, more = bool } | { info = text }. Pure (tests call it).
-- recent: entries to list while there is no query (your recent lookups).
function SearchPage.Rows(res, recent)
  local rows = {}
  if not res or not res.query or res.query:match("^%s*$") then
    rows[1] = { info = "Search items, quests, NPCs, spells, objects, zones and your lists all at once." }
    rows[2] = { info = "Enter searches; I'm Feeling Lucky opens the top result." }
    if recent and #recent > 0 then
      rows[3] = { header = "Recent" }
      for _, e in ipairs(recent) do rows[#rows + 1] = { entry = e } end
    end
    return rows
  end
  if #res.top == 0 then
    rows[1] = { info = "Nothing found for \"" .. res.query .. "\"." }
    return rows
  end
  rows[#rows + 1] = { header = "Top results" }
  local shown = {}
  for _, e in ipairs(res.top) do
    rows[#rows + 1] = { entry = e }
    shown[e.kind .. ":" .. tostring(e.id)] = true
  end
  for _, kind in ipairs(ns.Search.ALL_KINDS) do
    local list = res.sections[kind]
    if #list > 0 then
      local count = #list
      rows[#rows + 1] = { header = SearchPage.KIND_LABEL[kind] .. " |cff888888(" .. count .. (res.more[kind] and "+" or "") .. ")|r" }
      local n = 0
      for _, e in ipairs(list) do
        if n >= SearchPage.SECTION_ROWS then break end
        if not shown[e.kind .. ":" .. tostring(e.id)] then
          rows[#rows + 1] = { entry = e }
          n = n + 1
        end
      end
      if count > n then rows[#rows + 1] = { showAll = kind, count = count, more = res.more[kind] } end
    end
  end
  return rows
end

---------------------------------------------------------------- drawing (client only)
if not CreateFrame then return end

-- set by the window: open(entry), showAll(kind, query), lucky(query), label(entry) -> name text,
-- context(entry) -> text, icon(entry) -> texture, tooltip(owner, entry), menu(owner, entry)
SearchPage.callbacks = {}

local P -- the page frame
local cur = { query = "", res = nil, rows = {} }

local function cb(name, ...)
  local f = SearchPage.callbacks[name]
  if f then return f(...) end
end

local function refreshRows()
  local total, rows = #cur.rows, P.rows
  FauxScrollFrame_Update(P.scroll, total, #rows, SearchPage.ROW_H)
  local offset = FauxScrollFrame_GetOffset(P.scroll)
  for i, b in ipairs(rows) do
    local r = cur.rows[i + offset]
    b.row = r
    if not r then
      b:Hide()
    else
      b:Show()
      b.icon:SetTexture(nil)
      b.tag:SetText("")
      b.context:SetText("")
      b.left:ClearAllPoints()
      if r.entry then
        local e = r.entry
        b.icon:SetTexture(cb("icon", e))
        b.left:SetPoint("LEFT", b.icon, "RIGHT", 6, 0)
        b.left:SetPoint("RIGHT", b, "CENTER", 40, 0)
        b.left:SetText(cb("label", e) or e.name or "")
        b.tag:SetText(SearchPage.KIND_TAG[e.kind] or "")
        b.context:SetText(cb("context", e) or "")
        b.left:SetFontObject("WoogleFontHighlight")
      elseif r.header then
        b.left:SetPoint("LEFT", b, "LEFT", 2, -2)
        b.left:SetText(r.header)
        b.left:SetFontObject("WoogleFontNormal")
      elseif r.showAll then
        b.left:SetPoint("LEFT", b, "LEFT", 28, 0)
        b.left:SetText("|cff66b3ffShow all " .. r.count .. (r.more and "+" or "") .. " in "
          .. (r.showAll == "list" and "Lists" or SearchPage.KIND_LABEL[r.showAll]) .. " >|r")
        b.left:SetFontObject("WoogleFontHighlightSmall")
      else
        b.left:SetPoint("LEFT", b, "LEFT", 2, 0)
        b.left:SetText("|cff888888" .. (r.info or "") .. "|r")
        b.left:SetFontObject("WoogleFontHighlight")
      end
      local clickable = r.entry or r.showAll
      if clickable then b:Enable() else b:Disable() end
    end
  end
end

local function rowClick(self, button)
  local r = self.row
  if not r then return end
  if r.showAll then cb("showAll", r.showAll, cur.query) return end
  if not r.entry then return end
  if button == "RightButton" then cb("menu", self, r.entry) return end
  cb("open", r.entry)
end

local function rowEnter(self)
  local r = self.row
  if not (r and r.entry) then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  cb("tooltip", self, r.entry)
  GameTooltip:Show()
end

local function makeRow(parent, i)
  local b = CreateFrame("Button", nil, parent)
  b:SetHeight(SearchPage.ROW_H)
  b:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(i - 1) * SearchPage.ROW_H)
  b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -24, -(i - 1) * SearchPage.ROW_H)
  ns.Theme.RowHighlight(b)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(16, 16)
  b.icon:SetPoint("LEFT", 6, 0)
  b.left = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
  b.left:SetJustifyH("LEFT")
  if b.left.SetWordWrap then b.left:SetWordWrap(false) end
  b.tag = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.tag:SetPoint("LEFT", b, "CENTER", 48, 0)
  b.tag:SetWidth(44)
  b.tag:SetJustifyH("LEFT")
  b.context = b:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  b.context:SetPoint("LEFT", b.tag, "RIGHT", 6, 0)
  b.context:SetPoint("RIGHT", b, "RIGHT", -4, 0)
  b.context:SetJustifyH("LEFT")
  if b.context.SetWordWrap then b.context:SetWordWrap(false) end
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", rowClick)
  b:SetScript("OnEnter", rowEnter)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

-- as many rows as the list area holds
function SearchPage.Layout()
  if not P then return end
  local h = P.list:GetHeight()
  if type(h) ~= "number" or h <= 0 then h = 300 end
  local n = math.max(1, math.floor(h / SearchPage.ROW_H))
  for i = #P.rows + 1, n do P.rows[i] = makeRow(P.list, i) end
  for i = n + 1, #P.rows do P.rows[i]:Hide() P.rows[i] = nil end
  refreshRows()
end

local function runSearch()
  local faction = UnitFactionGroup and UnitFactionGroup("player") or nil
  cur.res = ns.Search.All(cur.query, { faction = faction })
  -- (their icons and places read the same indexes as a search, so only once those are built)
  local recent = cur.query:match("^%s*$") and ns.Search.Ready() and cb("recent") or nil
  cur.rows = SearchPage.Rows(cur.res, recent)
  if P then
    FauxScrollFrame_SetOffset(P.scroll, 0)
    refreshRows()
  end
  local after = cur.after
  cur.after = nil
  if after and (not P or P:IsVisible()) then after(cur.res) end
end

-- Search (the page's box shows the query), then after(result) if given. The first search has to
-- build the search indexes: that runs over a few frames (Search.Prepare) with "Searching..."
-- showing; a newer search takes over from a waiting one (and drops its `after`).
function SearchPage.Search(query, after)
  cur.query, cur.after = query or "", after
  if P and P.box:GetText() ~= cur.query then
    P.restoring = true
    P.box:SetText(cur.query)
    P.restoring = false
  end
  if cur.query:match("^%s*$") or ns.Search.Ready() then runSearch() return end
  cur.rows = { { info = "Searching..." } }
  if P then
    FauxScrollFrame_SetOffset(P.scroll, 0)
    refreshRows()
  end
  ns.Search.Prepare(runSearch)
end

-- With no query: draw the page again (the recent lookups, once the indexes are built)
function SearchPage.Refresh() if cur.query:match("^%s*$") then runSearch() end end
function SearchPage.Query() return cur.query end
function SearchPage.Result() return cur.res end

local function boxChanged(self, userInput)
  if P.restoring or not userInput then return end
  local text = self:GetText()
  P.pending = text
  C_Timer.After(0.25, function() if P.pending == text and P:IsShown() then SearchPage.Search(text) end end)
end

-- The page: the Woogle title, the box and the two buttons, then the results list.
function SearchPage.Create(parent)
  P = CreateFrame("Frame", nil, parent)
  P:EnableMouse(true) -- the window's own lists under it take no clicks while it shows
  -- the theme's background, always opaque: the views underneath must not show through
  P.bg = ns.Theme.Background(P, nil, true)
  P.title = P:CreateFontString(nil, "ARTWORK", "WoogleFontNormalHuge")
  P.title:SetPoint("TOP", P, "TOP", 0, -8)
  P.title:SetText("Woogle")
  local box = CreateFrame("EditBox", "WoogleAllSearchBox", P, "SearchBoxTemplate")
  ns.Theme.EditBox(box)
  box:SetSize(380, 26)
  box:SetPoint("TOP", P.title, "BOTTOM", 0, -10)
  box:SetAutoFocus(false)
  if box.Instructions then box.Instructions:SetText("Search items, quests, NPCs, spells, objects, zones and lists") end
  box:HookScript("OnTextChanged", boxChanged)
  box:SetScript("OnEnterPressed", function(self) P.pending = nil SearchPage.Search(self:GetText()) self:ClearFocus() end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  P.box = box
  local go = ns.Theme.Button(P)
  go:SetSize(120, 22)
  go:SetPoint("TOPRIGHT", box, "BOTTOM", -4, -8)
  go:SetText("Woogle Search")
  go:SetScript("OnClick", function() P.pending = nil SearchPage.Search(box:GetText()) end)
  P.go = go
  local lucky = ns.Theme.Button(P)
  lucky:SetSize(130, 22)
  lucky:SetPoint("TOPLEFT", box, "BOTTOM", 4, -8)
  lucky:SetText("I'm Feeling Lucky")
  lucky:SetScript("OnClick", function() P.pending = nil cb("lucky", box:GetText()) end)
  P.lucky = lucky
  P.list = CreateFrame("Frame", nil, P)
  P.list:SetPoint("TOPLEFT", P, "TOPLEFT", 20, -100)
  P.list:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -20, 4)
  P.scroll = CreateFrame("ScrollFrame", "WoogleAllSearchScroll", P.list, "FauxScrollFrameTemplate")
  ns.Theme.ScrollBar(P.scroll)
  P.scroll:SetPoint("TOPLEFT", 0, 0)
  P.scroll:SetPoint("BOTTOMRIGHT", -24, 0)
  P.scroll:SetScript("OnVerticalScroll", function(self, offset)
    FauxScrollFrame_OnVerticalScroll(self, offset, SearchPage.ROW_H, refreshRows)
  end)
  P.rows = {}
  P.list:SetScript("OnSizeChanged", SearchPage.Layout)
  cur.rows = SearchPage.Rows(nil)
  SearchPage.Layout()
  P:Hide()
  SearchPage.frame = P
  return P
end
