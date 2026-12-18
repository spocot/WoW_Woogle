-- First time with Woogle: a short setup (what it does, a few choices that set the real options,
-- commands and where everything else is). After an update: a popup with what's new since the last
-- version you saw (option whatsNew), with a button to the window's What's new page.
-- Welcome.Decide is pure (the tests); what was shown is kept in WoogleDB.welcome = { seen = version,
-- done = true once the setup was finished or closed }. /woogle welcome opens the setup again.
local ADDON, ns = ...
local Welcome = {}
ns.Welcome = Welcome

Welcome.STEPS = {
  { title = "Welcome to Woogle",
    text = "Woogle is a search engine for WoW: Forever: where an item drops, is sold or made, quests and their chains, NPCs, zones and dungeons, world events and more.\n\n"
      .. "Open it with the minimap button or |cffffd100/woogle|r; add a name to search everything at once: |cffffd100/woogle linen cloth|r. "
      .. "In the window, the icons down the left switch views (hover one for its name).\n\n"
      .. "This short setup picks a few options. You can change any of them later, and open it again with |cffffd100/woogle welcome|r." },
  { title = "Tooltips",
    text = "Woogle adds where an item comes from to its tooltip, and on mobs the reputation a kill gives and what they're immune to. Hover an option for what it does.",
    keys = { "tooltip", "tipDrops", "tipVendors", "tipRep", "tipMobDetails", "tooltipModifier" } },
  { title = "Recording what you do",
    text = "Woogle records what you loot, buy and read. Once you've looted a mob often enough, your own drop rates replace Classic's, and everything you came across is in My Data. "
      .. "It stays on your computer unless you share it (with your guild and group, in beta) or send it in for Woogle's own data (|cffffd100/woogle export|r).",
    keys = { "recordLoot", "recordVendors", "recordSeen", "recordFishing", "syncShare", "syncUse" } },
  { title = "The window",
    text = "Hold a key and click an item or quest anywhere (bags, chat links, your quest log) to open it in Woogle. Lists you make can be tracked on screen while you play.",
    keys = { "minimap", "lookupModifier", "openView", "trackerShown", "whatsNew" } },
  { title = "Good to know",
    text = "|cffffd100/woogle <name>|r  search everything\n"
      .. "|cffffd100/woogle item|r, |cffffd100quest|r, |cffffd100npc|r, |cffffd100zone|r, |cffffd100events|r ...  open a view\n"
      .. "|cffffd100/woogle help|r  every command\n"
      .. "|cffffd100/woogle options|r  the options (also the gear icon in the window, and Options > AddOns > Woogle)\n"
      .. "|cffffd100/woogle news|r  what changed in each version (the scroll icon in the window)\n"
      .. "|cffffd100/woogle welcome|r  this setup again\n\n"
      .. "Click a row to open it; right-click for more (show on the map, add to a list). Back returns where you were." },
}

-- Did this account use Woogle before (recordings, lookups, options)?
function Welcome.IsNewPlayer(db)
  if type(db) ~= "table" then return true end
  local r = db.rec or {}
  local recorded = (r.corpses or 0) > 0 or next(r.quests or {}) ~= nil or next(r.vend or {}) ~= nil or next(r.drops or {}) ~= nil
  local used = db.ui and db.ui.recent and next(db.ui.recent) ~= nil
  local set = db.options and next(db.options) ~= nil
  return not (recorded or used or set)
end

-- What to show at login: "setup", "news" (with the versions to tell about), or nil
function Welcome.Decide(db, version, wantNews)
  if not version or type(db) ~= "table" then return nil end
  local w = db.welcome
  local cmp = ns.Sync.CompareVersions
  if not w and Welcome.IsNewPlayer(db) then return "setup" end
  if wantNews == false then return nil end
  local since = w and w.seen -- (a player from before this existed: this version's news)
  if since and cmp(version, since) <= 0 then return nil end
  local list = {}
  for _, v in ipairs(ns.Changelog or {}) do
    if cmp(v.version, version) <= 0 and (not since or cmp(v.version, since) > 0) and (since or cmp(v.version, version) == 0) then
      list[#list + 1] = v
    end
  end
  if #list == 0 then return nil end
  return "news", list
end

local function remember(version, done)
  WoogleDB = WoogleDB or {}
  WoogleDB.welcome = WoogleDB.welcome or {}
  if version then WoogleDB.welcome.seen = version end
  if done then WoogleDB.welcome.done = true end
end

---------------------------------------------------------------- client only
if not CreateFrame then return end

local function panel(name, w, h)
  local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
  f:SetSize(w, h)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  end
  ns.Theme.Panel(f, 0.97)
  f.title = f:CreateFontString(nil, "ARTWORK", "WoogleFontNormalLarge")
  f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -16)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
  if ns.Theme.IconButton then ns.Theme.IconButton(close, "X", 0, "WoogleFontHighlight") end
  f.close = close
  tinsert(UISpecialFrames, name) -- Escape closes it
  return f
end

local function button(parent, text, w)
  local b = ns.Theme.Button(parent)
  b:SetSize(w or 110, 24)
  b:SetText(text)
  return b
end

---- the setup
function Welcome.Build()
  if Welcome.frame then return Welcome.frame end
  local f = panel("WoogleWelcome", 600, 470)
  f.step = 1
  f.stepText = f:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  f.stepText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -36, -20)
  f.text = f:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
  f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -50)
  f.text:SetPoint("RIGHT", f, "RIGHT", -20, 0)
  f.text:SetJustifyH("LEFT")
  f.text:SetJustifyV("TOP")
  if f.text.SetWordWrap then f.text:SetWordWrap(true) end
  f.body = CreateFrame("Frame", nil, f)
  f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -150)
  f.body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 50)
  f.rows = {}
  f.back = button(f, "Back")
  f.back:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
  f.nextB = button(f, "Next")
  f.nextB:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 14)
  f.open = button(f, "Open Woogle", 130)
  f.open:SetPoint("RIGHT", f.nextB, "LEFT", -8, 0)
  f.back:SetScript("OnClick", function() Welcome.Show(f.step - 1) end)
  f.nextB:SetScript("OnClick", function()
    if f.step < #Welcome.STEPS then Welcome.Show(f.step + 1) else Welcome.Finish() end
  end)
  f.open:SetScript("OnClick", function()
    Welcome.Finish()
    if ns.UI and ns.UI.Toggle and not (WoogleFrame and WoogleFrame:IsShown()) then ns.UI.Toggle() end
  end)
  f:SetScript("OnHide", function() remember(nil, true) end) -- (closed: not shown again by itself)
  Welcome.frame = f
  return f
end

-- Step n of the setup
function Welcome.Show(n)
  local f = Welcome.Build()
  n = math.max(1, math.min(#Welcome.STEPS, n or 1))
  f.step = n
  local s = Welcome.STEPS[n]
  f.title:SetText(s.title)
  f.stepText:SetText(n .. " of " .. #Welcome.STEPS)
  f.text:SetText(s.text)
  for _, row in ipairs(f.rows) do row:Hide() end
  f.rows = {}
  local byKey = {}
  for _, e in ipairs(ns.Options.Spec()) do if e.key then byKey[e.key] = e end end
  local y = 0
  local function changed() for _, row in ipairs(f.rows) do row.Refresh() end end
  for _, key in ipairs(s.keys or {}) do
    local e = byKey[key]
    if e then
      f.cache = f.cache or {}
      local row = f.cache[key]
      if not row then row = ns.OptionsPage.Control(f.body, e, changed, 560) f.cache[key] = row end
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, y)
      row:SetPoint("RIGHT", f.body, "RIGHT", 0, 0)
      row:Show()
      f.rows[#f.rows + 1] = row
      y = y - ns.OptionsPage.ROW_H
    end
  end
  changed()
  f.back:SetShown(n > 1)
  f.nextB:SetText(n < #Welcome.STEPS and "Next" or "Finish")
  f.open:SetShown(n == #Welcome.STEPS)
  f:Show()
end

function Welcome.Open() Welcome.Show(1) end

function Welcome.Finish()
  remember(Welcome.version, true)
  if Welcome.frame then Welcome.frame:Hide() end
end

---- the update popup
function Welcome.ShowNews(list, version)
  local f = Welcome.news
  if not f then
    f = panel("WoogleWhatsNew", 520, 300)
    f.text = f:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -48)
    f.text:SetPoint("RIGHT", f, "RIGHT", -20, 0)
    f.text:SetJustifyH("LEFT")
    f.text:SetJustifyV("TOP")
    if f.text.SetWordWrap then f.text:SetWordWrap(true) end
    f.all = button(f, "All changes", 130)
    f.all:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 14)
    f.all:SetScript("OnClick", function() f:Hide() if ns.UI and ns.UI.OpenPage then ns.UI.OpenPage("news") end end)
    f.ok = button(f, "Close", 90)
    f.ok:SetPoint("RIGHT", f.all, "LEFT", -8, 0)
    f.ok:SetScript("OnClick", function() f:Hide() end)
    local spec
    for _, e in ipairs(ns.Options.Spec()) do if e.key == "whatsNew" then spec = e end end
    if spec then
      f.option = ns.OptionsPage.Control(f, spec, nil, 300)
      f.option:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 12)
      f.option:SetWidth(300)
    end
    Welcome.news = f
  end
  local lines = {}
  for _, v in ipairs(list) do
    if #list > 1 then lines[#lines + 1] = "|cffffd100" .. v.version .. "|r" end
    for _, h in ipairs(v.highlights or {}) do lines[#lines + 1] = "- " .. h end
  end
  f.title:SetText("Woogle " .. tostring(version) .. ": what's new")
  f.text:SetText(table.concat(lines, "\n"))
  if f.option then f.option.Refresh() end
  local h = f.text.GetStringHeight and f.text:GetStringHeight()
  f:SetHeight(math.max(200, 110 + ((type(h) == "number" and h) or (#lines * 14))))
  f:Show()
end

---- at login: once a session, a few seconds after the world shows
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_ENTERING_WORLD")
  local version = ns.NewsPage and ns.NewsPage.MyVersion()
  Welcome.version = version
  C_Timer.After(4, function()
    local what, list = Welcome.Decide(WoogleDB, version, ns.Options.Get("whatsNew"))
    if what == "setup" then
      remember(version)
      Welcome.Open()
    elseif what == "news" then
      remember(version)
      Welcome.ShowNews(list, version)
    elseif version and type(WoogleDB) == "table" then
      remember(version) -- (nothing to say: this version is the one seen now)
    end
  end)
end)
