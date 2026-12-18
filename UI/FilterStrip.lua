-- The sidebars' filter strip, the same in every view: a "Filters" button (with how many are on) and
-- "Clear" (while one is on). Folded (the default) each filter that is on shows as a tag under the
-- button, and a click on a tag takes just that one off; unfolded, the controls show: dropdowns in
-- pairs, then checkboxes side by side, wrapped to the sidebar's width. The window describes a view's
-- filters (UI/Window.lua, UI.buildStrip); the strip reads and writes them through get and set.
--
-- A filter: { key, type = "choice" | "check", get(), set(value), default (check: false), and
--   choices = { { value, label }, ... } (choice), or make(parent, get, set) for a dropdown of its own,
--   label = text or function (a check's label; a tag's text, else the choice's label), tip (check),
--   full = true: a dropdown on a row of its own; when(): whether it applies now (else left out);
--   arrange = true: an order or grouping, not a filter: no tag, not counted, Clear leaves it;
--   keep = true: a setting shared with other views: Clear leaves it (its tag takes it off);
--   own = true: set() redraws the results itself }
--
-- FilterStrip.New{ parent, x, y, width, filters, dropdown(parent, choices, get, set),
--   check(parent, label, tip, onClick), isOpen(), setOpen(on), apply() (search again), resized()
--   (its height changed), tip (the button's tooltip), split (the right dropdown's share of a row),
--   count = true (a line for strip.count under it), top (room kept above the button, for controls
--   of the view's own that always show) }
-- A line closes the strip off from the results under it.
-- returns the strip, a frame with strip[key] = each control and layout(width), refresh(), height().
local ADDON, ns = ...
if not CreateFrame then return end -- headless test VM

local FS = {}
ns.FilterStrip = FS
FS.BUTTON_H, FS.ROW_H, FS.CHECK_H, FS.TAG_H, FS.COUNT_H, FS.CLEAR_W, FS.RULE_H = 28, 26, 22, 18, 16, 48, 7

local function applies(f) return not f.when or f.when() end
local function isOn(f) return not f.arrange and applies(f) and (f.get() or false) ~= (f.default or false) end
local function textOf(f)
  if type(f.label) == "function" then return f.label() end
  if f.label then return f.label end
  local v = f.get()
  for _, c in ipairs(f.choices or {}) do if c[1] == v then return c[2] end end
  return f.key
end
-- a text's width; a guess when the client can't measure it yet
local function widthOf(fs, text)
  local w = fs.GetStringWidth and fs:GetStringWidth()
  return type(w) == "number" and w > 0 and w or #text * 6
end

local function tooltip(owner, title, lines)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText(title, 1, 0.82, 0)
  for _, l in ipairs(lines) do GameTooltip:AddLine(l, 0.9, 0.9, 0.9, true) end
  GameTooltip:Show()
end
local function hideTooltip() GameTooltip:Hide() end

-- The filters that are on, in order
local function active(strip)
  local out = {}
  for _, f in ipairs(strip.filters) do if isOn(f) then out[#out + 1] = f end end
  return out
end

local function change(strip, f, value)
  f.set(value)
  if not f.own then strip.o.apply() end
  strip.refresh()
end

local function clearAll(strip)
  for _, f in ipairs(strip.filters) do
    if isOn(f) and not f.keep then f.set(f.default or false) end
  end
  strip.o.apply()
  strip.refresh()
end

-- One control, made when the strip is
local function makeControl(strip, f)
  local function set(v) change(strip, f, v) end
  if f.type == "check" then
    return strip.o.check(strip.body, f.label, f.tip, function(self) set(self:GetChecked() and true or false) end)
  end
  if f.make then return f.make(strip.body, f.get, set) end
  return strip.o.dropdown(strip.body, f.choices, f.get, set)
end

-- Place the controls that apply now; returns their height
local function layoutBody(strip)
  local w, y = strip.width, 0
  local choices, checks = {}, {}
  for _, f in ipairs(strip.filters) do
    local on, c = applies(f), strip[f.key]
    c:SetShown(on)
    if c.label and c.label.SetShown then c.label:SetShown(on) end
    if on then local l = f.type == "check" and checks or choices l[#l + 1] = f end
  end
  local function place(c, x, width)
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", strip.body, "TOPLEFT", x, -y)
    c:SetWidth(width)
  end
  local right = math.floor(w * (strip.o.split or 0.5))
  local i = 1
  while i <= #choices do
    local a, b = choices[i], choices[i + 1]
    if a.full or not b or b.full then
      place(strip[a.key], 0, w)
      i = i + 1
    else
      place(strip[a.key], 0, w - right - 6)
      place(strip[b.key], w - right, right)
      i = i + 2
    end
    y = y + FS.ROW_H
  end
  local x = 0
  for _, f in ipairs(checks) do
    local c = strip[f.key]
    local cw = FS.CHECK_H + 1 + math.ceil(widthOf(c.label, f.label))
    if x > 0 and x + cw > w then x, y = 0, y + FS.CHECK_H end
    c:ClearAllPoints()
    c:SetPoint("TOPLEFT", strip.body, "TOPLEFT", x, -y)
    x = x + cw + 8
  end
  if #checks > 0 then y = y + FS.CHECK_H end
  return y
end

local function tagButton(strip, i)
  local b = strip.tags[i]
  if b then return b end
  b = ns.Theme.Box(strip, true)
  b:SetHeight(FS.TAG_H)
  b:SetScript("OnClick", function(self) hideTooltip() change(strip, self.filter, self.filter.default or false) end)
  b:SetScript("OnEnter", function(self) tooltip(self, "Click to take this filter off", {}) end)
  b:SetScript("OnLeave", hideTooltip)
  strip.tags[i] = b
  return b
end

-- The tags, wrapped to the sidebar's width (none while unfolded: the controls say it); returns the rows
local function layoutTags(strip, list)
  local x, row, w = 0, 1, strip.width
  for i, f in ipairs(list) do
    local b = tagButton(strip, i)
    b.filter, b.field = f, f.key
    local text = textOf(f) .. " \195\151" -- a multiplication sign, as a small cross
    b:SetText(text)
    local bw = math.min(w, math.ceil(widthOf(b.text, text)) + 12)
    if x > 0 and x + bw > w then x, row = 0, row + 1 end
    b:SetWidth(bw)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", strip, "TOPLEFT", x, -(strip.top + FS.BUTTON_H - 1) - (row - 1) * (FS.TAG_H + 3))
    b:Show()
    x = x + bw + 4
  end
  for i = #list + 1, #strip.tags do strip.tags[i]:Hide() end
  return #list > 0 and row or 0
end

local function build(strip)
  local o = strip.o
  local b = ns.Theme.Box(strip)
  b:SetHeight(22)
  b:SetPoint("TOPLEFT", strip, "TOPLEFT", 0, -strip.top)
  b.sign = b:CreateTexture(nil, "ARTWORK")
  b.sign:SetSize(14, 14)
  b.sign:SetPoint("LEFT", 6, 0)
  b:SetScript("OnClick", function() hideTooltip() o.setOpen(not o.isOpen()) strip.refresh() end)
  b:SetScript("OnEnter", function(self) tooltip(self, "Filters", { o.tip }) end)
  b:SetScript("OnLeave", hideTooltip)
  strip.button = b
  strip.clear = ns.Theme.Box(strip)
  strip.clear:SetSize(FS.CLEAR_W, 22)
  strip.clear:SetText("Clear")
  strip.clear:SetPoint("TOPRIGHT", strip, "TOPRIGHT", 0, -strip.top)
  strip.clear:SetScript("OnClick", function() hideTooltip() clearAll(strip) end)
  strip.clear:SetScript("OnEnter", function(self)
    local names, kept = {}, {}
    for _, f in ipairs(active(strip)) do local l = f.keep and kept or names l[#l + 1] = textOf(f) end
    local lines = { "On: " .. table.concat(names, ", ") }
    if #kept > 0 then lines[2] = table.concat(kept, ", ") .. " stays as it is: other views share it." end
    tooltip(self, "Clear filters", lines)
  end)
  strip.clear:SetScript("OnLeave", hideTooltip)
  strip.body = CreateFrame("Frame", nil, strip)
  strip.body:SetPoint("TOPLEFT", strip, "TOPLEFT", 0, -(strip.top + FS.BUTTON_H))
  strip.body:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", 0, 0)
  for _, f in ipairs(strip.filters) do strip[f.key] = makeControl(strip, f) end
  if o.count then
    strip.count = strip:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
    strip.count:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", 4, FS.RULE_H + 2)
    strip.count:SetPoint("RIGHT", strip, "RIGHT", -2, 0)
    strip.count:SetJustifyH("LEFT")
    if strip.count.SetWordWrap then strip.count:SetWordWrap(false) end
  end
  strip.rule = ns.Theme.Rule(strip)
  strip.rule:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", -5, 4) -- edge to edge of the sidebar's box
  strip.rule:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", 5, 4)
end

function FS.New(o)
  local strip = CreateFrame("Frame", nil, o.parent)
  strip:SetPoint("TOPLEFT", o.parent, "TOPLEFT", o.x, o.y)
  strip.o, strip.filters, strip.tags, strip.top, strip.width = o, o.filters, {}, o.top or 0, o.width
  strip.tagRows, strip.bodyH = 0, 0

  function strip.height()
    local h = strip.top + FS.BUTTON_H
    if o.isOpen() then h = h + strip.bodyH + 4
    elseif strip.tagRows > 0 then h = h + strip.tagRows * (FS.TAG_H + 3) + 2 end
    return h + (o.count and FS.COUNT_H or 0) + FS.RULE_H
  end

  -- Draw what the filters say now; tells the window when the strip got taller or shorter
  function strip.refresh()
    local open, on, clearable = o.isOpen(), active(strip), false
    for _, f in ipairs(on) do if not f.keep then clearable = true end end
    for _, f in ipairs(strip.filters) do
      if f.type == "check" then strip[f.key]:SetChecked(f.get() and true or false) else strip[f.key]:Refresh() end
    end
    strip.button:SetText(#on > 0 and "Filters (" .. #on .. ")" or "Filters")
    strip.button.sign:SetTexture(open and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
    strip.button:SetWidth(strip.width - (clearable and FS.CLEAR_W + 4 or 0))
    strip.clear:SetShown(clearable)
    strip.body:SetShown(open)
    strip.bodyH = layoutBody(strip)
    strip.tagRows = layoutTags(strip, open and {} or on)
    local h = strip.height()
    if h ~= strip.shownH then
      strip.shownH = h
      strip:SetHeight(h)
      o.resized()
    end
  end

  function strip.layout(w)
    strip.width = w
    strip:SetWidth(w)
    strip.refresh()
  end

  build(strip)
  strip:SetSize(o.width, strip.height())
  strip:Hide()
  return strip
end
