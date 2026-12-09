-- Themes: the window's colours, border, buttons, font, font size and background opacity.
-- A theme is a preset (Classic, Dark, Alliance, Horde, Arcane) or Custom (a copy of any preset to
-- change), chosen in the options; font, font size, opacity and the button look can be set on top
-- of any theme. Theme.Resolve is pure (tested headless); the rest restyles what the window
-- registers here: its own copies of the game fonts (so every Woogle text changes at once and the
-- game's own fonts don't), its panel buttons, backgrounds, borders and panels.
local ADDON, ns = ...
local Theme = {}
ns.Theme = Theme

-- colours are { r, g, b }. bg: window background; texture: the dark dialog pattern over it;
-- border: "dialog" (the game's silver dialog frame) | "gold" (its gold one) | "thin" | "none"; accent: titles, headers and gold text;
-- text: white text; panel: boxes inside the window; buttons: "classic" (red) | "flat";
-- buttonColor: a flat button's fill; font: "default" (the game's) or a FONT_FILES key
Theme.PRESETS = {
  classic = { label = "Classic", bg = { 0.03, 0.03, 0.03 }, texture = true, border = "dialog", borderColor = { 1, 1, 1 },
              accent = { 1, 0.82, 0 }, text = { 1, 1, 1 }, panel = { 0.05, 0.05, 0.05 }, buttons = "classic",
              buttonColor = { 0.35, 0.08, 0.06 }, font = "default" },
  dark = { label = "Dark", bg = { 0.08, 0.08, 0.09 }, texture = false, border = "thin", borderColor = { 0.38, 0.38, 0.42 },
           accent = { 0.45, 0.78, 1 }, text = { 0.92, 0.92, 0.92 }, panel = { 0.12, 0.12, 0.13 }, buttons = "flat",
           buttonColor = { 0.2, 0.2, 0.23 }, font = "default" },
  alliance = { label = "Alliance", bg = { 0.03, 0.06, 0.14 }, texture = true, border = "dialog", borderColor = { 0.6, 0.75, 1 },
               accent = { 1, 0.85, 0.4 }, text = { 0.95, 0.96, 1 }, panel = { 0.05, 0.09, 0.2 }, buttons = "flat",
               buttonColor = { 0.1, 0.2, 0.45 }, font = "default" },
  horde = { label = "Horde", bg = { 0.12, 0.03, 0.02 }, texture = true, border = "dialog", borderColor = { 1, 0.5, 0.4 },
            accent = { 1, 0.62, 0.2 }, text = { 1, 0.95, 0.9 }, panel = { 0.18, 0.05, 0.03 }, buttons = "classic",
            buttonColor = { 0.45, 0.1, 0.05 }, font = "default" },
  arcane = { label = "Arcane", bg = { 0.07, 0.03, 0.12 }, texture = false, border = "thin", borderColor = { 0.62, 0.42, 0.92 },
             accent = { 0.82, 0.62, 1 }, text = { 0.95, 0.92, 1 }, panel = { 0.11, 0.05, 0.18 }, buttons = "flat",
             buttonColor = { 0.26, 0.12, 0.42 }, font = "default" },
}
Theme.ORDER = { "classic", "dark", "alliance", "horde", "arcane" }
Theme.FONT_FILES = { friz = "Fonts\\FRIZQT__.TTF", arial = "Fonts\\ARIALN.TTF", morpheus = "Fonts\\MORPHEUS.TTF", skurri = "Fonts\\SKURRI.TTF" }
Theme.FONT_LABELS = { { "theme", "The theme's" }, { "default", "The game's" }, { "friz", "Friz Quadrata" },
                      { "arial", "Arial Narrow" }, { "morpheus", "Morpheus" }, { "skurri", "Skurri" } }
Theme.COLOR_FIELDS = { { "bg", "Background" }, { "panel", "Panels" }, { "borderColor", "Border" },
                       { "accent", "Accent (titles, gold text)" }, { "text", "Text" }, { "buttonColor", "Flat buttons" } }

local function copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copy(v) end
  return c
end
Theme.Copy = copy

-- The theme in effect: the chosen preset or Custom (missing fields from Classic), with the
-- options' font, font size, opacity and button look on top. get(key) reads an option.
function Theme.Resolve(get)
  local key = get("theme")
  local base = Theme.PRESETS[key]
  if key == "custom" then base = get("themeCustom") end
  if type(base) ~= "table" then base = Theme.PRESETS.classic end
  local t = copy(base)
  for k, v in pairs(Theme.PRESETS.classic) do if t[k] == nil then t[k] = copy(v) end end
  local font = get("themeFont")
  if font and font ~= "theme" then t.font = font end
  t.fontScale = tonumber(get("themeFontScale")) or 1
  t.opacity = tonumber(get("themeOpacity")) or 1
  local buttons = get("themeButtons")
  if buttons == "classic" or buttons == "flat" then t.buttons = buttons end
  return t
end

-- A preset (or the theme in use) copied into Custom, ready to change; Custom remembers which
-- preset it started from (base). The presets themselves are never changed. Returns the copy.
function Theme.StartCustom(fromKey, get, set)
  local src, base = Theme.PRESETS[fromKey], fromKey
  if not src then
    local cur = get("theme")
    local custom = get("themeCustom")
    if cur == "custom" and type(custom) == "table" then src, base = custom, custom.base
    else
      base = Theme.PRESETS[cur] and cur or "classic"
      src = Theme.PRESETS[base]
    end
  end
  local c = copy(src)
  c.label, c.base = "Custom", base
  set("themeCustom", c)
  set("theme", "custom")
  return c
end

-- Change one field of Custom; on a preset, Custom starts as a copy of it first.
function Theme.SetCustom(field, value, get, set)
  local c = get("theme") == "custom" and type(get("themeCustom")) == "table" and copy(get("themeCustom"))
    or Theme.StartCustom(nil, get, set)
  c[field] = value
  set("themeCustom", c)
  set("theme", "custom")
end

---------------------------------------------------------------- applying (client only)
if not CreateFrame then return end

local function opt(key) return ns.Options and ns.Options.Get(key) end

-- Woogle's own fonts, copies of the game's: Normal* take the accent colour, Highlight* the text
-- colour, Disable* stay grey. UI files use these names instead of GameFont*.
Theme.FONTS = {
  WoogleFontNormal = "GameFontNormal", WoogleFontNormalSmall = "GameFontNormalSmall",
  WoogleFontNormalLarge = "GameFontNormalLarge", WoogleFontNormalHuge = "GameFontNormalHuge",
  WoogleFontHighlight = "GameFontHighlight", WoogleFontHighlightSmall = "GameFontHighlightSmall",
  WoogleFontDisable = "GameFontDisable", WoogleFontDisableSmall = "GameFontDisableSmall",
}
Theme.fonts = {}
if CreateFont then
  for name, baseName in pairs(Theme.FONTS) do
    local base = _G[baseName]
    local f = CreateFont(name)
    if f and base then
      if f.CopyFontObject then f:CopyFontObject(base) end
      local face, size, flags = base:GetFont()
      local r, g, b = base:GetTextColor()
      Theme.fonts[name] = { obj = f, face = face, size = size or 12, flags = flags, color = { r or 1, g or 1, b or 1 },
                            role = name:find("Normal") and "accent" or name:find("Highlight") and "text" or nil }
    end
  end
end

local backgrounds, borders, panels, buttons = {}, {}, {}, {}

-- Two textures behind a frame's contents: an opaque base and the dark dialog pattern. inset(t)
-- gives the insets for a theme (the window: inside its border). cover: always opaque (the All
-- page hides the views under it whatever the window's opacity).
function Theme.Background(frame, inset, cover)
  local rec = { frame = frame, inset = inset, cover = cover }
  rec.base = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
  rec.pattern = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
  rec.pattern:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Background-Dark", "REPEAT", "REPEAT")
  if rec.pattern.SetHorizTile then rec.pattern:SetHorizTile(true) rec.pattern:SetVertTile(true) end
  backgrounds[#backgrounds + 1] = rec
  if Theme.current then Theme.ApplyBackground(rec, Theme.current) end
  return rec
end

Theme.BORDER_INSETS = { dialog = { 11, 12, 12, 11 }, gold = { 11, 12, 12, 11 }, thin = { 3, 3, 3, 3 }, none = { 0, 0, 0, 0 } }
-- the frame textures: the game's dialog border (silver) and its gold one (from the client's own
-- backdrop constant when it has one)
Theme.DIALOG_BORDER = "Interface\\DialogFrame\\UI-DialogBox-Border"
Theme.GOLD_BORDER = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border"
-- the window's insets for its theme's border
function Theme.WindowInset(t) return Theme.BORDER_INSETS[t.border] or Theme.BORDER_INSETS.dialog end

function Theme.ApplyBackground(rec, t)
  local ins = rec.inset and rec.inset(t) or { 0, 0, 0, 0 }
  for _, tex in ipairs({ rec.base, rec.pattern }) do
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", rec.frame, "TOPLEFT", ins[1], -ins[3])
    tex:SetPoint("BOTTOMRIGHT", rec.frame, "BOTTOMRIGHT", -ins[2], ins[4])
  end
  local a = rec.cover and 1 or t.opacity
  rec.base:SetColorTexture(t.bg[1], t.bg[2], t.bg[3], a)
  rec.pattern:SetShown(t.texture and true or false)
  rec.pattern:SetAlpha(a)
end

-- The window's frame border (a BackdropTemplate frame): silver or gold dialog frame, thin or none.
function Theme.Border(frame)
  borders[#borders + 1] = frame
  if Theme.current then Theme.ApplyBorder(frame, Theme.current) end
end

function Theme.ApplyBorder(frame, t)
  if not frame.SetBackdrop then return end
  if t.border == "none" then frame:SetBackdrop(nil) return end
  if t.border == "thin" then
    frame:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  else
    local gold = t.border == "gold" and ((BACKDROP_GOLD_DIALOG_32_32 and BACKDROP_GOLD_DIALOG_32_32.edgeFile) or Theme.GOLD_BORDER)
    frame:SetBackdrop({ edgeFile = gold or Theme.DIALOG_BORDER, tile = true, tileSize = 32, edgeSize = 32,
                        insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  end
  local c = t.borderColor
  if frame.SetBackdropBorderColor then frame:SetBackdropBorderColor(c[1], c[2], c[3], 1) end
end

-- A box inside the window (quest panels, the graph's view): the panel colour at `alpha` (times
-- the window's opacity) and a dimmed border colour.
function Theme.Panel(frame, alpha)
  panels[#panels + 1] = { frame = frame, alpha = alpha or 0.85 }
  if Theme.current then Theme.ApplyPanel(panels[#panels], Theme.current) end
end

function Theme.ApplyPanel(rec, t)
  local f = rec.frame
  if not f.SetBackdropColor then return end
  f:SetBackdropColor(t.panel[1], t.panel[2], t.panel[3], rec.alpha * math.max(t.opacity, 0.5))
  local c = t.borderColor
  local k = (t.border == "dialog" or t.border == "gold") and 0.55 or 0.8
  f:SetBackdropBorderColor(c[1] * k, c[2] * k, c[3] * k, 0.9)
end

-- A panel button (UIPanelButtonTemplate) that follows the theme: classic red art, or flat (a fill,
-- a thin border and an accent highlight, also shown while LockHighlight marks the active view).
function Theme.Button(parent)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b.flat = {}
  b.flat.fill = b:CreateTexture(nil, "BACKGROUND", nil, 1)
  b.flat.fill:SetAllPoints()
  for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local e = b:CreateTexture(nil, "BORDER", nil, 1)
    if i <= 2 then
      e:SetPoint(side .. "LEFT", b, side .. "LEFT", 0, 0) e:SetPoint(side .. "RIGHT", b, side .. "RIGHT", 0, 0) e:SetHeight(1)
    else
      e:SetPoint("TOP" .. side, b, "TOP" .. side, 0, 0) e:SetPoint("BOTTOM" .. side, b, "BOTTOM" .. side, 0, 0) e:SetWidth(1)
    end
    b.flat[#b.flat + 1] = e
  end
  b.flat.hl = b:CreateTexture(nil, "HIGHLIGHT")
  b.flat.hl:SetAllPoints()
  buttons[#buttons + 1] = b
  if Theme.current then Theme.ApplyButton(b, Theme.current) end
  return b
end

function Theme.ApplyButton(b, t)
  local flat = t.buttons == "flat"
  for _, k in ipairs({ "Left", "Middle", "Right" }) do
    local art = b[k]
    if type(art) == "table" and art.SetShown then art:SetShown(not flat) end
  end
  local hl = b.GetHighlightTexture and b:GetHighlightTexture()
  if hl and hl ~= b.flat.hl and hl.SetAlpha then hl:SetAlpha(flat and 0 or 1) end
  local c, e = t.buttonColor, t.borderColor
  b.flat.fill:SetShown(flat)
  b.flat.fill:SetColorTexture(c[1], c[2], c[3], 0.95)
  for i = 1, 4 do
    b.flat[i]:SetShown(flat)
    b.flat[i]:SetColorTexture(e[1], e[2], e[3], 0.7)
  end
  b.flat.hl:SetColorTexture(t.accent[1], t.accent[2], t.accent[3], flat and 0.28 or 0)
  if b.SetNormalFontObject then
    b:SetNormalFontObject("WoogleFontNormal")
    b:SetHighlightFontObject("WoogleFontHighlight")
    if b.SetDisabledFontObject then b:SetDisabledFontObject("WoogleFontDisable") end
  end
end

function Theme.ApplyFonts(t)
  local file = Theme.FONT_FILES[t.font]
  local scale = math.max(0.7, math.min(1.4, t.fontScale or 1))
  for _, f in pairs(Theme.fonts) do
    f.obj:SetFont(file or f.face, f.size * scale, f.flags)
    local c = f.role == "accent" and t.accent or f.role == "text" and t.text or f.color
    f.obj:SetTextColor(c[1], c[2], c[3])
  end
end

-- Restyle everything registered with the theme in effect now (options changed, or at start).
function Theme.Apply()
  local t = Theme.Resolve(opt)
  Theme.current = t
  Theme.ApplyFonts(t)
  for _, rec in ipairs(backgrounds) do Theme.ApplyBackground(rec, t) end
  for _, f in ipairs(borders) do Theme.ApplyBorder(f, t) end
  for _, rec in ipairs(panels) do Theme.ApplyPanel(rec, t) end
  for _, b in ipairs(buttons) do Theme.ApplyButton(b, t) end
  return t
end

-- Pick a colour for a field of Custom with the game's colour picker (on a preset, Custom starts
-- as a copy of it). Changes show live; Cancel puts the old colour back.
function Theme.PickColor(field)
  local O = ns.Options
  if not (O and ColorPickerFrame) then return end
  local t = Theme.current or Theme.Resolve(opt)
  local old = copy(t[field])
  local function set(c) Theme.SetCustom(field, c, O.Get, O.Set) end
  local function current() local r, g, b = ColorPickerFrame:GetColorRGB() return { r, g, b } end
  if ColorPickerFrame.SetupColorPickerAndShow then
    ColorPickerFrame:SetupColorPickerAndShow({ r = old[1], g = old[2], b = old[3], hasOpacity = false,
      swatchFunc = function() set(current()) end, cancelFunc = function() set(old) end })
  else
    ColorPickerFrame.func = function() set(current()) end
    ColorPickerFrame.cancelFunc = function() set(old) end
    ColorPickerFrame.hasOpacity = false
    ColorPickerFrame:SetColorRGB(old[1], old[2], old[3])
    ColorPickerFrame:Show()
  end
end

-- for tests: what is registered
function Theme.Registered() return backgrounds, borders, panels, buttons end
