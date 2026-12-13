-- The list tracker: a small movable frame with the lists you track (Core/Lists.lua) while you play:
-- items with how many you have (of your goal), quests with your status, NPCs and objects with how
-- far they are, spells marked once you know them. Click an entry to open it in Woogle, right-click
-- it for the map; click a list's name to fold it, right-click it for its menu. Tracking a list:
-- its right-click menu in the Lists view. Option trackerShown (/woogle tracker) hides it all.
local _, ns = ...
local Tracker = {}
ns.Tracker = Tracker

Tracker.MAX_ROWS = 12 -- entries shown per list; the rest as "+N more"
Tracker.WIDTH, Tracker.ROW_H, Tracker.TITLE_H, Tracker.PAD = 236, 15, 20, 6
Tracker.STATUS = { ready = { "Turn in", "33ff99" }, active = { "In log", "ffd100" }, open = { "Available", "ffffff" },
                   locked = { "Locked", "888888" }, done = { "Done", "888888" } }
local QUALITY_HEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "00ccff" }

---------------------------------------------------------------- the lines (pure: tests call them)
-- One entry: { entry, kind, id, text, right, done }. opts: count(itemId), status(questId) ->
-- "done"|"ready"|"active"|nil, known(spellId), from (DB.PlayerPosition()).
function Tracker.Entry(e, opts)
  local DB = ns.DB
  local line = { entry = e, kind = e.kind, id = e.id, text = "", right = "" }
  if e.kind == "item" then
    local it = DB.GetItem(e.id)
    line.text = it and ("|cff" .. (QUALITY_HEX[it.quality or 1] or "ffffff") .. it.name .. "|r") or ("item " .. e.id)
    local have = opts.count and opts.count(e.id)
    if have then
      line.done = e.goal ~= nil and have >= e.goal
      line.right = e.goal and (have .. "/" .. e.goal) or tostring(have)
    elseif e.goal then
      line.right = "?/" .. e.goal
    end
    if line.done then line.right = "|cff33ff99" .. line.right .. "|r" end
  elseif e.kind == "quest" then
    local q = DB.GetQuest(e.id)
    line.text = q and q.name or ("quest " .. e.id)
    local st = opts.status and opts.status(e.id)
    local key = (st == "ready" or st == "active" or st == "done") and st
      or ((not q or DB.QuestUnlocked(e.id, function(id) return opts.status and opts.status(id) == "done" end)) and "open" or "locked")
    local s = Tracker.STATUS[key]
    line.right, line.done = "|cff" .. s[2] .. s[1] .. "|r", key == "done"
  elseif e.kind == "npc" or e.kind == "object" then
    local ent = e.kind == "npc" and DB.GetNpc(e.id) or DB.GetObject(e.id)
    line.text = ent and ent.name or ("#" .. e.id)
    local d, m = nil, nil
    if ent and opts.from then d, m = DB.DistanceTo(ent, opts.from) end
    if d then
      line.right = (m == opts.from.uiMap and "" or "|cff999999") .. DB.FormatDistance(d) .. (m == opts.from.uiMap and "" or "|r")
    elseif ent then
      line.right = "|cff999999" .. (DB.DescribeLocation(ent):gsub(" %(%+%d+ zones%)", "")) .. "|r"
    end
  elseif e.kind == "spell" then
    local s = DB.GetSpell(e.id)
    line.text = s and (s.name .. (s.rank and (" |cff888888(" .. s.rank .. ")|r") or "")) or ("spell " .. e.id)
    line.done = opts.known and opts.known(e.id) or false
    if line.done then line.right = "|cff33ff99Learned|r"
    elseif s then
      local lv = s.kind == "profession" and (s.learnAt or s.skillValue or 0) or (s.level or 0)
      line.right = lv > 0 and ("|cff999999" .. (s.kind == "profession" and "skill " or "level ") .. lv .. "|r") or ""
    end
  end
  return line
end

-- Every line of the tracker: per tracked list a header { header = true, list, done, total }, then
-- its entries (none while folded; done ones left out with opts.hideDone), { more = n } past
-- MAX_ROWS, or { empty = true } for an empty list.
function Tracker.Lines(opts)
  opts = opts or {}
  local lines = {}
  for _, l in ipairs(ns.Lists.Tracked()) do
    local header = { header = true, list = l, done = 0, total = #l.entries }
    lines[#lines + 1] = header
    local shown, hidden = 0, 0
    for _, e in ipairs(l.entries) do
      local line = Tracker.Entry(e, opts)
      line.list = l
      if line.done then header.done = header.done + 1 end
      if not l.collapsed and not (opts.hideDone and line.done) then
        if shown < Tracker.MAX_ROWS then lines[#lines + 1] = line shown = shown + 1 else hidden = hidden + 1 end
      end
    end
    if hidden > 0 then lines[#lines + 1] = { more = hidden, list = l } end
    if #l.entries == 0 and not l.collapsed then lines[#lines + 1] = { empty = true, list = l } end
  end
  return lines
end

---------------------------------------------------------------- the frame (client only)
if not CreateFrame then return end

local frame
local function ui()
  WoogleDB = WoogleDB or {}
  WoogleDB.ui = WoogleDB.ui or {}
  return WoogleDB.ui
end

-- What the client says about you, for the lines
function Tracker.Opts()
  local UI = ns.UI
  return {
    count = ns.Lists.ItemCount,
    status = UI and UI.QuestStatus,
    known = function(id)
      local ok, v = pcall(function() return (IsPlayerSpell and IsPlayerSpell(id)) or (IsSpellKnown and IsSpellKnown(id)) end)
      if not ok or (type(issecretvalue) == "function" and issecretvalue(v)) then return false end
      return v == true
    end,
    from = ns.DB.PlayerPosition(),
    hideDone = ui().trackerHideDone and true or false,
  }
end

function Tracker.Enabled() return not ns.Options or ns.Options.Get("trackerShown") ~= false end

-- An entry's thing in its own Woogle view
function Tracker.Open(line)
  local UI = ns.UI
  if not UI then return end
  local id = tostring(line.id)
  if line.kind == "item" then UI.ShowItem(line.id)
  elseif line.kind == "quest" then UI.OpenQuests(id)
  elseif line.kind == "npc" then UI.OpenNpcs(id)
  elseif line.kind == "object" then UI.OpenObjects(id)
  elseif line.kind == "spell" then UI.OpenSpells(id) end
end

-- Pins for one entry, or a whole list
function Tracker.Map(listId, entry)
  if not ns.Map then return end
  local o = Tracker.Opts()
  local opts = { status = o.status, from = o.from, faction = UnitFactionGroup and UnitFactionGroup("player") }
  local targets = entry and ns.Lists.MapTargetsOf({ entry }, opts) or ns.Lists.MapTargets(listId, opts)
  local l = ns.Lists.Get(listId)
  local ok, err = ns.Map.ShowMany(targets, l and l.name)
  if not ok and err and UIErrorsFrame then UIErrorsFrame:AddMessage("Woogle: " .. err, 1, 0.5, 0) end
end

function Tracker.HeaderMenu(owner, l)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then Tracker.Map(l.id) return end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    if root.CreateTitle then root:CreateTitle(l.name) end
    root:CreateButton("Open in Woogle", function() if ns.UI then ns.UI.OpenLists(l.name) end end)
    root:CreateButton("Show on map", function() Tracker.Map(l.id) end)
    root:CreateCheckbox("Hide completed", function() return ui().trackerHideDone == true end,
      function() ui().trackerHideDone = not ui().trackerHideDone or nil Tracker.Refresh() end)
    root:CreateButton("Stop tracking", function() ns.Lists.SetTracked(l.id, false) end)
  end)
end

local function rowClick(row, button)
  local line = row.line
  if not line then return end
  if line.header then
    if button == "RightButton" then Tracker.HeaderMenu(row, line.list)
    else ns.Lists.SetCollapsed(line.list.id, not line.list.collapsed) end
  elseif line.entry then
    if button == "RightButton" then Tracker.Map(line.list.id, line.entry) else Tracker.Open(line) end
  end
end

local function rowEnter(row)
  local line = row.line
  if not line or not (line.header or line.entry) then return end
  GameTooltip:SetOwner(row, "ANCHOR_LEFT")
  if line.header then
    GameTooltip:SetText(line.list.name, 1, 0.82, 0)
    GameTooltip:AddLine(line.done .. " of " .. line.total .. " done", 0.8, 0.8, 0.8)
    GameTooltip:AddLine("Click to fold; right-click for the map, hiding completed, untracking", 0.5, 0.8, 1, true)
  else
    local item = line.kind == "item" and ns.DB.GetItem(line.id)
    if item and not item.recordedOnly then GameTooltip:SetItemByID(line.id) else GameTooltip:SetText(line.text, 1, 1, 1) end
    if line.right ~= "" then GameTooltip:AddLine(line.right, 1, 1, 1) end
    GameTooltip:AddLine("Click to open in Woogle; right-click for the map", 0.5, 0.8, 1)
  end
  GameTooltip:Show()
end

local function makeRow(i)
  local row = CreateFrame("Button", nil, frame)
  row:SetHeight(Tracker.ROW_H)
  row:SetPoint("TOPLEFT", frame, "TOPLEFT", Tracker.PAD, -Tracker.TITLE_H - (i - 1) * Tracker.ROW_H)
  row:SetPoint("RIGHT", frame, "RIGHT", -Tracker.PAD, 0)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  row.left = row:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  row.left:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.left:SetJustifyH("LEFT")
  if row.left.SetWordWrap then row.left:SetWordWrap(false) end
  row.right = row:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  row.right:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.right:SetJustifyH("RIGHT")
  row.left:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
  ns.Theme.RowHighlight(row)
  row:SetScript("OnClick", rowClick)
  row:SetScript("OnEnter", rowEnter)
  row:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return row
end

local function savePosition()
  local point, _, relPoint, x, y = frame:GetPoint(1)
  ui().tracker = { point = point, relPoint = relPoint, x = x, y = y }
end

local function build()
  frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
  frame:SetSize(Tracker.WIDTH, 60)
  frame:SetFrameStrata("MEDIUM")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() savePosition() end)
  local p = ui().tracker
  if p and p.point then frame:SetPoint(p.point, UIParent, p.relPoint or p.point, p.x or 0, p.y or 0)
  else frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -40, -260) end
  ns.Theme.Panel(frame, 0.75)
  frame.title = frame:CreateFontString(nil, "ARTWORK", "WoogleFontNormalSmall")
  frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", Tracker.PAD, -5)
  frame.title:SetText("Woogle lists")
  local close = CreateFrame("Button", nil, frame)
  close:SetSize(16, 16)
  close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
  close.text = close:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  close.text:SetPoint("CENTER", 0, 0)
  close.text:SetText("x")
  ns.Theme.RowHighlight(close)
  close:SetScript("OnClick", function()
    if ns.Options then ns.Options.Set("trackerShown", false) end
    Tracker.Refresh()
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: list tracker hidden (/woogle tracker shows it again)") end
  end)
  close:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Hide the tracker", 1, 1, 1)
    GameTooltip:AddLine("/woogle tracker shows it again; your lists stay tracked", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
  end)
  close:SetScript("OnLeave", function() GameTooltip:Hide() end)
  frame.close = close
  frame.rows = {}
  frame:Hide()
  Tracker.frame = frame
  -- what changes the lines while you play: bags, the quest log, spells learned, where you are
  local watch = CreateFrame("Frame")
  for _, ev in ipairs({ "BAG_UPDATE_DELAYED", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE",
                        "LEARNED_SPELL_IN_TAB", "SPELLS_CHANGED", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
    pcall(watch.RegisterEvent, watch, ev)
  end
  watch:SetScript("OnEvent", function() Tracker.Soon() end)
  frame.watch = watch
end

-- Redraw shortly (events come in bursts)
function Tracker.Soon()
  if Tracker.pending then return end
  Tracker.pending = true
  C_Timer.After(0.3, function() Tracker.pending = nil Tracker.Refresh() end)
end

-- Redraw now: shown while a list is tracked and the option is on
function Tracker.Refresh()
  if not frame then build() end
  local lines = (Tracker.Enabled() and #ns.Lists.Tracked() > 0) and Tracker.Lines(Tracker.Opts()) or {}
  if #lines == 0 then
    frame:Hide()
    if Tracker.ticker then Tracker.ticker:Cancel() Tracker.ticker = nil end
    return
  end
  local far = false
  for i, line in ipairs(lines) do
    local row = frame.rows[i] or makeRow(i)
    frame.rows[i] = row
    row.line = line
    if line.header then
      row.left:SetFontObject("WoogleFontNormal")
      row.left:SetText((line.list.collapsed and "+ " or "- ") .. line.list.name)
      row.right:SetText(line.total > 0 and ("|cff999999" .. line.done .. "/" .. line.total .. "|r") or "")
    else
      row.left:SetFontObject("WoogleFontHighlightSmall")
      if line.more then row.left:SetText("   |cff888888+" .. line.more .. " more (open the list in Woogle)|r") row.right:SetText("")
      elseif line.empty then row.left:SetText("   |cff888888empty|r") row.right:SetText("")
      else
        row.left:SetText("   " .. (line.done and ("|cff888888" .. line.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r") or line.text))
        row.right:SetText(line.right)
        if line.kind == "npc" or line.kind == "object" then far = true end
      end
    end
    row:Show()
  end
  for i = #lines + 1, #frame.rows do frame.rows[i].line = nil frame.rows[i]:Hide() end
  frame:SetHeight(Tracker.TITLE_H + #lines * Tracker.ROW_H + Tracker.PAD)
  frame:Show()
  -- distances change as you walk: redraw every 2 s while an NPC or object is listed
  if far and not Tracker.ticker and C_Timer.NewTicker then
    Tracker.ticker = C_Timer.NewTicker(2, function() if frame:IsShown() then Tracker.Refresh() end end)
  elseif not far and Tracker.ticker then
    Tracker.ticker:Cancel()
    Tracker.ticker = nil
  end
end

-- /woogle tracker: show or hide it (lists stay tracked)
function Tracker.Toggle()
  local on = not Tracker.Enabled()
  if ns.Options then ns.Options.Set("trackerShown", on) end
  Tracker.Refresh()
  return on
end

-- Start once the saved variables are in
local boot = CreateFrame("Frame")
boot:RegisterEvent("PLAYER_LOGIN")
boot:SetScript("OnEvent", function()
  ns.Lists.OnChange(function() Tracker.Refresh() end)
  Tracker.Refresh()
end)
