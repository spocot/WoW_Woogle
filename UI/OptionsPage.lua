-- The Woogle window's Options page: the same options as Options > AddOns > Woogle, built from the
-- same list (Options.Spec), drawn in the window. OptionsPage.Control makes one control of that list
-- (the setup wizard, UI/Welcome.lua, uses it too). A change goes through Options.SetValue, so the
-- game's page shows it as well; every control is redrawn after any change (a parent switching its
-- children on or off, a theme moving the others).
local _, ns = ...
local OptionsPage = {}
ns.OptionsPage = OptionsPage

OptionsPage.ROW_H = 30
OptionsPage.LABEL_W = 230

local function tooltip(owner, e)
  if not (GameTooltip and e.tip) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(e.name, 1, 0.82, 0)
  GameTooltip:AddLine(e.tip, 1, 1, 1, true)
  GameTooltip:Show()
end
local function untip() if GameTooltip then GameTooltip:Hide() end end

-- Is a control usable now (its parent on)?
local function usable(e) return not e.enabled or e.enabled() end
local function enable(control, ok) if ok then control:Enable() else control:Disable() end end

-- One control of Options.Spec() in a row of its own: returns the row (row.Refresh redraws it from
-- the option's value). `changed` is called after the control sets a value.
function OptionsPage.Control(parent, e, changed, width)
  local row = CreateFrame("Frame", nil, parent)
  row:SetHeight(OptionsPage.ROW_H)
  row.entry = e
  local indent = e.parent and 18 or 0
  local function after() if changed then changed(e) end end
  if e.kind == "check" then
    local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    if ns.Theme then ns.Theme.Check(cb) end
    cb:SetPoint("LEFT", row, "LEFT", indent, 0)
    cb.label = cb:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
    cb.label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    cb.label:SetText(e.name)
    cb:SetScript("OnClick", function(self) ns.Options.SetValue(e, self:GetChecked() and true or false) after() end)
    cb:SetScript("OnEnter", function(self) tooltip(self, e) end)
    cb:SetScript("OnLeave", untip)
    row.control = cb
    row.Refresh = function()
      cb:SetChecked(ns.Options.ValueOf(e) and true or false)
      local ok = usable(e)
      enable(cb, ok)
      cb.label:SetAlpha(ok and 1 or 0.45)
    end
    return row
  end
  -- the rest: a label, then the control
  local label = row:CreateFontString(nil, "ARTWORK", "WoogleFontHighlight")
  label:SetPoint("LEFT", row, "LEFT", indent + 4, 0)
  label:SetWidth(OptionsPage.LABEL_W - indent)
  label:SetJustifyH("LEFT")
  label:SetText(e.name)
  row.label = label
  local x = OptionsPage.LABEL_W + 8
  if e.kind == "button" then
    local b = ns.Theme and ns.Theme.Button(row) or CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    b:SetSize(140, 22)
    b:SetPoint("LEFT", row, "LEFT", x, 0)
    b:SetText(e.button)
    b:SetScript("OnClick", function() e.run() after() end)
    b:SetScript("OnEnter", function(self) tooltip(self, e) end)
    b:SetScript("OnLeave", untip)
    row.control = b
    row.Refresh = function() end
    return row
  end
  if e.kind == "slider" then
    local o = e.extra
    local s = CreateFrame("Slider", nil, row, "UISliderTemplate")
    s:SetOrientation("HORIZONTAL")
    s:SetSize(math.min(220, (width or 460) - x - 70), 16)
    s:SetPoint("LEFT", row, "LEFT", x, 0)
    s:SetMinMaxValues(o.min, o.max)
    s:SetValueStep(o.step)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    s.value = row:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
    s.value:SetPoint("LEFT", s, "RIGHT", 8, 0)
    local function show(v) s.value:SetText((o.fmt or tostring)(v)) end
    s:SetScript("OnValueChanged", function(self, v, byUser)
      v = math.floor(v / o.step + 0.5) * o.step
      show(v)
      if row.refreshing or byUser == false then return end
      if ns.Options.ValueOf(e) ~= v then ns.Options.SetValue(e, v) after() end
    end)
    s:SetScript("OnEnter", function(self) tooltip(self, e) end)
    s:SetScript("OnLeave", untip)
    row.control = s
    -- (as if dragged there: the tests)
    row.Set = function(v) s:SetValue(v) local f = s:GetScript("OnValueChanged") if f then f(s, v, true) end end
    row.Refresh = function()
      row.refreshing = true
      local v = ns.Options.ValueOf(e)
      s:SetValue(v)
      show(v)
      row.refreshing = false
      local ok = usable(e)
      enable(s, ok)
      label:SetAlpha(ok and 1 or 0.45)
    end
    return row
  end
  -- dropdown: the game's menu of choices, else a button that steps through them
  local choices = e.extra.choices
  local function labelOf(v) for _, c in ipairs(choices) do if c[1] == v then return c[2] end end return tostring(v) end
  local function pick(v) if ns.Options.ValueOf(e) ~= v then ns.Options.SetValue(e, v) end after() end
  local dd
  if DropdownButtonMixin then
    local ok, made = pcall(CreateFrame, "DropdownButton", nil, row, "WowStyle1DropdownTemplate")
    if ok and made and made.SetupMenu then
      dd = made
      if ns.Theme then ns.Theme.Dropdown(dd) end
      dd:SetupMenu(function(_, root)
        for _, c in ipairs(choices) do
          root:CreateRadio(c[2], function() return ns.Options.ValueOf(e) == c[1] end, function() pick(c[1]) end)
        end
      end)
    end
  end
  if not dd then
    dd = ns.Theme and ns.Theme.Button(row) or CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    dd:SetScript("OnClick", function()
      local cur, nextV = ns.Options.ValueOf(e), choices[1][1]
      for i, c in ipairs(choices) do if c[1] == cur then nextV = (choices[i + 1] or choices[1])[1] end end
      pick(nextV)
    end)
  end
  dd:SetSize(220, 24)
  dd:SetPoint("LEFT", row, "LEFT", x, 0)
  dd:HookScript("OnEnter", function(self) tooltip(self, e) end)
  dd:HookScript("OnLeave", untip)
  row.control = dd
  row.Pick = pick
  row.Refresh = function()
    local text = labelOf(ns.Options.ValueOf(e))
    if dd.SetDefaultText then dd:SetDefaultText(text) end
    if dd.GenerateMenu then dd:GenerateMenu() end
    if not dd.SetupMenu then dd:SetText(text) end
    local ok = usable(e)
    enable(dd, ok)
    label:SetAlpha(ok and 1 or 0.45)
  end
  return row
end

-- A scrolling column for a page: returns the scroll frame and its content frame (content:SetHeight
-- once filled)
function OptionsPage.Scroll(page, top)
  local scroll = CreateFrame("ScrollFrame", nil, page, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", page, "TOPLEFT", 14, top or -14)
  scroll:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -32, 12)
  if ns.Theme and ns.Theme.ScrollBar then ns.Theme.ScrollBar(scroll) end
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(560, 100)
  scroll:SetScrollChild(content)
  scroll:SetScript("OnSizeChanged", function(self, w) if w and w > 0 then content:SetWidth(w) end end)
  return scroll, content
end

-- The page (built once, by the window): a note on where else the options are, then every control
OptionsPage.title = "Options"
function OptionsPage.Build(page)
  local _, content = OptionsPage.Scroll(page)
  page.rows = {}
  local y = -4
  local intro = content:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  intro:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y)
  intro:SetPoint("RIGHT", content, "RIGHT", -4, 0)
  intro:SetJustifyH("LEFT")
  intro:SetText("The same options are in the game's Options > AddOns > Woogle (/woogle options). Hover one for what it does.")
  y = y - 26
  local function changed() OptionsPage.Refresh(page) end
  for _, e in ipairs(ns.Options.Spec()) do
    if e.header then
      y = y - 8
      local h = content:CreateFontString(nil, "ARTWORK", "WoogleFontNormal")
      h:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y)
      h:SetText(e.header)
      local rule = ns.Theme and ns.Theme.Rule(content)
      if rule then
        rule:SetPoint("TOPLEFT", content, "TOPLEFT", 4, y - 18)
        rule:SetPoint("TOPRIGHT", content, "TOPRIGHT", -4, y - 18)
      end
      y = y - 24
    else
      local row = OptionsPage.Control(content, e, changed)
      row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
      row:SetPoint("RIGHT", content, "RIGHT", 0, 0)
      page.rows[#page.rows + 1] = row
      y = y - OptionsPage.ROW_H
    end
  end
  content:SetHeight(-y + 10)
end

function OptionsPage.Refresh(page)
  for _, row in ipairs(page.rows or {}) do row.Refresh() end
end

-- the row of an option (tests, the wizard)
function OptionsPage.Row(page, key)
  for _, row in ipairs(page.rows or {}) do if row.entry.key == key then return row end end
end
