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
-- text: white text; panel: boxes inside the window; line: the thin lines around boxes and icons, and
-- (mixed into the panel colour) headings, tags and the row under the mouse, so the accent is left
-- for titles and what is selected; buttons: the controls' look, "classic" (the
-- game's: red buttons, gold-rimmed boxes) | "flat" (the theme's colours);
-- buttonColor: a flat button's fill; font: "default" (the game's) or a FONT_FILES key
Theme.PRESETS = {
  -- Classic: charcoal and cool grey ("stone"), the game's yellow only for titles and the selection
  classic = { label = "Classic", bg = { 0.043, 0.047, 0.055 }, texture = true, border = "dialog", borderColor = { 1, 1, 1 },
              accent = { 1, 0.82, 0 }, text = { 1, 1, 1 }, panel = { 0.09, 0.098, 0.114 }, line = { 0.263, 0.286, 0.329 }, buttons = "classic",
              buttonColor = { 0.35, 0.08, 0.06 }, font = "default" },
  dark = { label = "Dark", bg = { 0.08, 0.08, 0.09 }, texture = false, border = "thin", borderColor = { 0.38, 0.38, 0.42 },
           accent = { 0.45, 0.78, 1 }, text = { 0.92, 0.92, 0.92 }, panel = { 0.12, 0.12, 0.13 }, line = { 0.28, 0.3, 0.34 }, buttons = "flat",
           buttonColor = { 0.2, 0.2, 0.23 }, font = "default" },
  alliance = { label = "Alliance", bg = { 0.03, 0.06, 0.14 }, texture = true, border = "dialog", borderColor = { 0.6, 0.75, 1 },
               accent = { 1, 0.85, 0.4 }, text = { 0.95, 0.96, 1 }, panel = { 0.05, 0.09, 0.2 }, line = { 0.22, 0.3, 0.46 }, buttons = "flat",
               buttonColor = { 0.1, 0.2, 0.45 }, font = "default" },
  horde = { label = "Horde", bg = { 0.12, 0.03, 0.02 }, texture = true, border = "dialog", borderColor = { 1, 0.5, 0.4 },
            accent = { 1, 0.62, 0.2 }, text = { 1, 0.95, 0.9 }, panel = { 0.18, 0.05, 0.03 }, line = { 0.4, 0.2, 0.15 }, buttons = "classic",
            buttonColor = { 0.45, 0.1, 0.05 }, font = "default" },
  arcane = { label = "Arcane", bg = { 0.07, 0.03, 0.12 }, texture = false, border = "thin", borderColor = { 0.62, 0.42, 0.92 },
             accent = { 0.82, 0.62, 1 }, text = { 0.95, 0.92, 1 }, panel = { 0.11, 0.05, 0.18 }, line = { 0.34, 0.23, 0.48 }, buttons = "flat",
             buttonColor = { 0.26, 0.12, 0.42 }, font = "default" },
}
Theme.ORDER = { "classic", "dark", "alliance", "horde", "arcane" }
Theme.FONT_FILES = { friz = "Fonts\\FRIZQT__.TTF", arial = "Fonts\\ARIALN.TTF", morpheus = "Fonts\\MORPHEUS.TTF", skurri = "Fonts\\SKURRI.TTF" }
Theme.FONT_LABELS = { { "theme", "The theme's" }, { "default", "The game's" }, { "friz", "Friz Quadrata" },
                      { "arial", "Arial Narrow" }, { "morpheus", "Morpheus" }, { "skurri", "Skurri" } }
Theme.COLOR_FIELDS = { { "bg", "Background" }, { "panel", "Panels" }, { "line", "Lines and tags" }, { "borderColor", "Border" },
                       { "accent", "Accent (titles, gold text)" }, { "text", "Text" }, { "buttonColor", "Flat buttons" } } -- (flat controls: panel colour, border colour)

local function copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copy(v) end
  return c
end
Theme.Copy = copy

-- one colour with a share k (0 to 1) of another mixed in
function Theme.Mix(a, b, k) return { a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k } end

-- The theme in effect: the chosen preset or Custom (missing fields from Classic), with the
-- options' font, font size, opacity and button look on top. get(key) reads an option.
function Theme.Resolve(get)
  local key = get("theme")
  local base = Theme.PRESETS[key]
  if key == "custom" then base = get("themeCustom") end
  if type(base) ~= "table" then base = Theme.PRESETS.classic end
  local t = copy(base)
  -- a Custom from before themes had a line colour: one that goes with its panels
  if t.line == nil and t.panel then t.line = Theme.Mix(t.panel, t.text or { 1, 1, 1 }, 0.2) end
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

local backgrounds, borders, panels, buttons, controls = {}, {}, {}, {}, {}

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
  local c = Theme.Line(t, 1.6) -- (its border art is itself dark)
  f:SetBackdropBorderColor(c[1], c[2], c[3], 0.9)
end

-- the theme's line colour, k times as bright
function Theme.Line(t, k)
  local c = t.line
  return { math.min(1, c[1] * k), math.min(1, c[2] * k), math.min(1, c[3] * k) }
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

---------------------------------------------------------------- the game's other controls
-- With flat controls (the theme's "buttons", or the Controls option) Woogle's edit boxes,
-- checkboxes, dropdown, back and close buttons, scroll bars, row highlights and resize grip are
-- drawn in the theme's colours too: the template's own art pieces (as named in the client's UI
-- source) are hidden and flat pieces drawn instead; classic shows the art again. A piece the
-- client doesn't have is left alone, so a template difference leaves a control in its game look.

-- A fill, a 1 px border and a hover wash inside a control, offset from its edges (l, r, t, b;
-- negative reaches outside it). Hidden until a flat theme shows them.
local function flatPieces(f, l, r, t, b)
  local p = { edges = {} }
  l, r, t, b = l or 0, r or 0, t or 0, b or 0
  p.fill = f:CreateTexture(nil, "BACKGROUND", nil, 2)
  p.fill:SetPoint("TOPLEFT", f, "TOPLEFT", l, -t)
  p.fill:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -r, b)
  local function edge(p1, x1, y1, p2, x2, y2, w, h)
    local e = f:CreateTexture(nil, "BORDER", nil, 2)
    e:SetPoint(p1, f, p1, x1, y1)
    e:SetPoint(p2, f, p2, x2, y2)
    if w then e:SetWidth(w) else e:SetHeight(h) end
    p.edges[#p.edges + 1] = e
  end
  edge("TOPLEFT", l, -t, "TOPRIGHT", -r, -t, nil, 1)
  edge("BOTTOMLEFT", l, b, "BOTTOMRIGHT", -r, b, nil, 1)
  edge("TOPLEFT", l, -t, "BOTTOMLEFT", l, b, 1)
  edge("TOPRIGHT", -r, -t, "BOTTOMRIGHT", -r, b, 1)
  p.hl = f:CreateTexture(nil, "HIGHLIGHT")
  p.hl:SetPoint("TOPLEFT", f, "TOPLEFT", l, -t)
  p.hl:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -r, b)
  for _, x in ipairs({ p.fill, p.hl, unpack(p.edges) }) do x:Hide() end
  return p
end

local function showFlat(p, on, fill, edge, accent, fillAlpha)
  p.fill:SetShown(on)
  p.fill:SetColorTexture(fill[1], fill[2], fill[3], fillAlpha or 0.95)
  for _, e in ipairs(p.edges) do
    e:SetShown(on)
    e:SetColorTexture(edge[1], edge[2], edge[3], 0.7)
  end
  p.hl:SetShown(on)
  p.hl:SetColorTexture(accent[1], accent[2], accent[3], on and 0.22 or 0)
end

-- a texture or nil (the test VM's mock frames answer any field with a function)
local function region(x) return type(x) == "table" and x.SetShown and x or nil end
local function stateTextures(b)
  local out = {}
  for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetDisabledTexture" }) do
    local tex = b[get] and region(b[get](b))
    if tex then out[#out + 1] = tex end
  end
  return out
end

local function register(rec)
  controls[#controls + 1] = rec
  if Theme.current then Theme.ApplyControl(rec, Theme.current) end
  return rec
end

-- edit boxes (InputBoxTemplate's nine border pieces, SearchBoxTemplate's magnifier)
Theme.EDIT_PIECES = { "TopLeftTex", "TopRightTex", "TopTex", "BottomLeftTex", "BottomRightTex", "BottomTex",
                      "LeftTex", "RightTex", "MiddleTex", "Left", "Right", "Middle" }
function Theme.EditBox(box)
  return register({ kind = "edit", obj = box, flat = flatPieces(box, -5, 0, 0, 0) })
end

-- checkboxes (UICheckButtonTemplate): a flat square; the tick in the accent colour
function Theme.Check(cb)
  return register({ kind = "check", obj = cb, flat = flatPieces(cb, 4, 4, 4, 4) })
end

-- the zone dropdown (WowStyle1DropdownTemplate: Background, Arrow)
function Theme.Dropdown(dd)
  return register({ kind = "dropdown", obj = dd, flat = flatPieces(dd, 0, 0, 0, 0) })
end

-- the back and close buttons: a flat square with a glyph (dimmed while disabled). inset: one
-- number, or { l, r, t, b } (the square's offsets inside the button; the glyph centres on it).
-- flatGeom { w, h, point, relativeTo, relativePoint, x, y }: in flat, the button itself takes this
-- size and place (classic puts back the game's), for a button whose art size isn't known.
-- nudge: x pixels to move the glyph (a letter's box includes the space after it, so its ink sits
-- a little left of the box's centre).
function Theme.IconButton(b, glyph, inset, font, flatGeom, nudge)
  local l, r, t, bt
  if type(inset) == "table" then l, r, t, bt = inset[1], inset[2], inset[3], inset[4] else l, r, t, bt = inset, inset, inset, inset end
  local rec = { kind = "icon", obj = b, flat = flatPieces(b, l, r, t, bt), flatGeom = flatGeom }
  if flatGeom then
    rec.classicSize = { b:GetSize() }
    rec.classicPoint = { b:GetPoint(1) }
  end
  rec.glyph = b:CreateFontString(nil, "OVERLAY", font or "WoogleFontNormal")
  rec.glyph:SetPoint("CENTER", b, "CENTER", (l - r) / 2 + (nudge or 0), (bt - t) / 2)
  rec.glyph:SetText(glyph)
  rec.glyph:Hide()
  local function refresh() if Theme.current then Theme.ApplyControl(rec, Theme.current) end end
  if b.HookScript then b:HookScript("OnEnable", refresh) b:HookScript("OnDisable", refresh) end
  return register(rec)
end

-- a scroll frame's bar (UIPanelScrollBarTemplate: ScrollUpButton, ScrollDownButton, ThumbTexture):
-- a thin track and a plain knob in the border colour; the arrow buttons tinted
function Theme.ScrollBar(scroll)
  local name = scroll.GetName and scroll:GetName()
  local bar = region(scroll.ScrollBar) or (name and region(_G[name .. "ScrollBar"]))
  if not bar then return nil end
  local thumb = region(bar.ThumbTexture) or (bar.GetThumbTexture and region(bar:GetThumbTexture()))
  local rec = { kind = "scroll", obj = bar, thumb = thumb, up = region(bar.ScrollUpButton), down = region(bar.ScrollDownButton) }
  if thumb then
    rec.thumbFile = thumb.GetTexture and thumb:GetTexture()
    rec.thumbCoords = { thumb:GetTexCoord() }
    rec.thumbW = thumb:GetWidth()
  end
  rec.track = bar:CreateTexture(nil, "BACKGROUND", nil, 1)
  rec.track:SetPoint("TOP", bar, "TOP", 0, 0)
  rec.track:SetPoint("BOTTOM", bar, "BOTTOM", 0, 0)
  rec.track:SetWidth(4)
  rec.track:Hide()
  return register(rec)
end

-- a list row's highlight (under the mouse, and the row selected): a wash of the line colour, or of
-- the accent colour with flat controls
Theme.ROW_HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight" -- until a theme is applied
function Theme.RowHighlight(b)
  b:SetHighlightTexture(Theme.ROW_HIGHLIGHT, "ADD")
  return register({ kind = "row", obj = b })
end

-- An area of the window: a fill and the lines that set it off, drawn on the frame itself, so it is
-- always behind what the frame holds. Roles: "panel" (a framed box), "bar" (the title bar),
-- "head" (a box's heading), "foot" (the bottom bar), "strip" (the view icons' column). Place the
-- returned texture; the lines follow it. place(section, t) places it when the theme decides where.
Theme.SECTION_EDGES = { panel = { "TOP", "BOTTOM", "LEFT", "RIGHT" }, bar = { "BOTTOM" }, head = { "BOTTOM" }, foot = { "TOP" }, strip = { "RIGHT" } }
function Theme.Section(frame, role, place)
  local s = frame:CreateTexture(nil, "BACKGROUND", nil, role == "head" and 1 or -6)
  local rec = { kind = "section", obj = s, role = role, place = place, edges = {} }
  for _, side in ipairs(Theme.SECTION_EDGES[role]) do
    local e = frame:CreateTexture(nil, "BACKGROUND", nil, 2)
    if side == "TOP" or side == "BOTTOM" then
      e:SetPoint(side .. "LEFT", s, side .. "LEFT", 0, 0) e:SetPoint(side .. "RIGHT", s, side .. "RIGHT", 0, 0) e:SetHeight(1)
    else
      e:SetPoint("TOP" .. side, s, "TOP" .. side, 0, 0) e:SetPoint("BOTTOM" .. side, s, "BOTTOM" .. side, 0, 0) e:SetWidth(1)
    end
    rec.edges[#rec.edges + 1] = e
  end
  register(rec)
  return s
end

-- a thin line across, in the theme's line colour (place and size the returned texture)
function Theme.Rule(frame)
  local x = frame:CreateTexture(nil, "ARTWORK")
  x:SetHeight(1)
  register({ kind = "rule", obj = x })
  return x
end

-- every other row of a list, a little lighter
function Theme.Stripe(row)
  local x = row:CreateTexture(nil, "BACKGROUND", nil, 1)
  x:SetAllPoints()
  return register({ kind = "stripe", obj = x })
end

-- A tab: plain text, the one chosen (b:SetActive) in the accent colour with a line under it.
function Theme.Tab(parent)
  local b = CreateFrame("Button", nil, parent)
  local rec = { kind = "tab", obj = b }
  b.text = b:CreateFontString(nil, "ARTWORK", "WoogleFontNormal")
  b.text:SetPoint("CENTER", 0, 0)
  b:SetFontString(b.text)
  b.line = b:CreateTexture(nil, "ARTWORK")
  b.line:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 4, 0)
  b.line:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 0)
  b.line:SetHeight(2)
  b.hl = b:CreateTexture(nil, "HIGHLIGHT")
  b.hl:SetAllPoints()
  function b:SetActive(on)
    self.active = on and true or false
    if Theme.current then Theme.ApplyControl(rec, Theme.current) end
  end
  b:SetActive(false)
  register(rec)
  return b
end

-- A quiet button: plain text in a thin box, drawn the same with classic and flat controls (the
-- Items sidebar's Filters and Clear, and the tags of the filters that are on: lit).
function Theme.Box(parent, lit)
  local b = CreateFrame("Button", nil, parent)
  b.text = b:CreateFontString(nil, "ARTWORK", "WoogleFontNormalSmall")
  b.text:SetPoint("CENTER", 0, 0)
  b:SetFontString(b.text)
  register({ kind = "box", obj = b, lit = lit, flat = flatPieces(b) })
  return b
end

-- an icon button of the window's view strip: a square with a thin border; b:SetActive(on) marks the
-- view shown (full colour, an accent border and bar at its left edge; the others are dimmed).
-- iconInset: how far the icon stays off the edges (art that isn't a framed icon needs more room).
function Theme.NavButton(parent, icon, iconInset)
  local b = CreateFrame("Button", nil, parent)
  local rec = { kind = "nav", obj = b, flat = flatPieces(b) }
  local i = iconInset or 2
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", i, -i)
  b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -i, i)
  b.icon:SetTexture(icon)
  if not iconInset then b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end -- cut the icon's own frame
  b.bar = b:CreateTexture(nil, "OVERLAY")
  b.bar:SetPoint("TOPRIGHT", b, "TOPLEFT", -1, 0)
  b.bar:SetPoint("BOTTOMRIGHT", b, "BOTTOMLEFT", -1, 0)
  b.bar:SetWidth(3)
  function b:SetActive(on)
    self.active = on and true or false
    if Theme.current then Theme.ApplyControl(rec, Theme.current) end
  end
  b:SetActive(false)
  register(rec)
  return b
end

-- textures that only take a tint (the resize grip): the border colour, or as drawn
function Theme.Tint(b)
  return register({ kind = "tint", obj = b })
end

function Theme.ApplyControl(rec, t)
  local flat, o = t.buttons == "flat", rec.obj
  local accent, edge, panel = t.accent, t.borderColor, t.panel
  if rec.kind == "edit" then
    for _, k in ipairs(Theme.EDIT_PIECES) do local x = region(o[k]) if x then x:SetShown(not flat) end end
    showFlat(rec.flat, flat, panel, edge, accent)
    rec.flat.hl:SetShown(false) -- an edit box doesn't light up on hover
    local icon = region(o.searchIcon)
    if icon then if flat then icon:SetVertexColor(accent[1], accent[2], accent[3]) else icon:SetVertexColor(1, 1, 1) end end
  elseif rec.kind == "check" then
    for _, tex in ipairs(stateTextures(o)) do tex:SetAlpha(flat and 0 or 1) end
    showFlat(rec.flat, flat, panel, edge, accent)
    local tick = o.GetCheckedTexture and region(o:GetCheckedTexture())
    if tick then if flat then tick:SetVertexColor(accent[1], accent[2], accent[3]) else tick:SetVertexColor(1, 1, 1) end end
  elseif rec.kind == "dropdown" then
    -- the template swaps the arrow's atlas on hover and clicks but never shows the background
    -- again, so hiding it holds; the arrow's gold button is desaturated, then tinted
    local bg, arrow, text = region(o.Background), region(o.Arrow), region(o.Text)
    if bg then bg:SetShown(not flat) end
    showFlat(rec.flat, flat, panel, edge, accent)
    if arrow then
      if arrow.SetDesaturated then arrow:SetDesaturated(flat) end
      if flat then arrow:SetVertexColor(accent[1], accent[2], accent[3]) else arrow:SetVertexColor(1, 1, 1) end
    end
    if text and text.SetFontObject then text:SetFontObject("WoogleFontHighlight") end
  elseif rec.kind == "icon" then
    local g = rec.flatGeom
    if g then
      local cs, cp = rec.classicSize, rec.classicPoint
      if flat then
        o:SetSize(g[1], g[2])
        o:ClearAllPoints()
        o:SetPoint(g[3], g[4], g[5], g[6], g[7])
      elseif cp and cp[1] then
        if cs[1] and cs[2] then o:SetSize(cs[1], cs[2]) end
        o:ClearAllPoints()
        o:SetPoint(cp[1], cp[2], cp[3], cp[4], cp[5])
      end
    end
    for _, tex in ipairs(stateTextures(o)) do tex:SetAlpha(flat and 0 or 1) end
    showFlat(rec.flat, flat, t.buttonColor, edge, accent)
    rec.glyph:SetShown(flat)
    local on = not o.IsEnabled or o:IsEnabled()
    if on then rec.glyph:SetTextColor(accent[1], accent[2], accent[3]) else rec.glyph:SetTextColor(0.45, 0.45, 0.45) end
  elseif rec.kind == "scroll" then
    rec.track:SetShown(flat)
    rec.track:SetColorTexture(panel[1] * 1.6, panel[2] * 1.6, panel[3] * 1.6, 0.9)
    local th = rec.thumb
    if th then
      if flat then
        th:SetColorTexture(edge[1], edge[2], edge[3], 0.9)
        th:SetWidth(8)
      else
        if rec.thumbFile then th:SetTexture(rec.thumbFile) end
        if #rec.thumbCoords == 8 then th:SetTexCoord(unpack(rec.thumbCoords)) end
        if rec.thumbW and rec.thumbW > 0 then th:SetWidth(rec.thumbW) end
      end
    end
    for _, btn in ipairs({ rec.up, rec.down }) do
      for _, tex in ipairs(stateTextures(btn)) do
        if flat then tex:SetVertexColor(edge[1], edge[2], edge[3]) else tex:SetVertexColor(1, 1, 1) end
      end
    end
  elseif rec.kind == "row" then
    local hl = o.GetHighlightTexture and region(o:GetHighlightTexture())
    if hl then
      if flat then
        hl:SetColorTexture(accent[1], accent[2], accent[3], 0.16)
      else
        local c = Theme.Line(t, 1.2)
        hl:SetColorTexture(c[1], c[2], c[3], 0.5)
      end
      if hl.SetBlendMode then hl:SetBlendMode("ADD") end
    end
  elseif rec.kind == "section" then
    local a = math.max(t.opacity, 0.5)
    local fill = panel
    if rec.role == "strip" then fill, a = { 0, 0, 0 }, a * 0.45
    elseif rec.role == "foot" then fill, a = { 0, 0, 0 }, a * 0.3
    elseif rec.role ~= "panel" then fill = Theme.Mix(panel, t.line, 0.2) end
    o:SetColorTexture(fill[1], fill[2], fill[3], a * (rec.role == "panel" and 0.9 or 1))
    local c = t.line
    for _, e in ipairs(rec.edges) do e:SetColorTexture(c[1], c[2], c[3], 1) end
    if rec.place then o:ClearAllPoints() rec.place(o, t) end
  elseif rec.kind == "rule" then
    o:SetColorTexture(t.line[1], t.line[2], t.line[3], 1)
  elseif rec.kind == "stripe" then
    o:SetColorTexture(t.text[1], t.text[2], t.text[3], 0.035)
  elseif rec.kind == "box" then
    showFlat(rec.flat, true, Theme.Mix(panel, t.line, rec.lit and 0.45 or 0.15), Theme.Line(t, 1.5), accent)
    o.text:SetTextColor(t.text[1] * 0.9, t.text[2] * 0.9, t.text[3] * 0.9)
  elseif rec.kind == "tab" then
    local c = o.active and accent or Theme.Mix({ 0, 0, 0 }, t.text, 0.7)
    o.text:SetTextColor(c[1], c[2], c[3])
    o.line:SetColorTexture(accent[1], accent[2], accent[3], 1)
    o.line:SetShown(o.active)
    o.hl:SetColorTexture(accent[1], accent[2], accent[3], 0.12)
  elseif rec.kind == "nav" then -- drawn the same with classic and flat controls
    showFlat(rec.flat, true, o.active and Theme.Mix(panel, t.line, 0.6) or panel, o.active and accent or Theme.Line(t, 1.3), accent)
    o.bar:SetColorTexture(accent[1], accent[2], accent[3], 1)
    o.bar:SetShown(o.active)
    o.icon:SetAlpha(o.active and 1 or 0.65)
  elseif rec.kind == "tint" then
    for _, tex in ipairs(stateTextures(o)) do
      if flat then tex:SetVertexColor(edge[1], edge[2], edge[3]) else tex:SetVertexColor(1, 1, 1) end
    end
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
  for _, rec in ipairs(controls) do Theme.ApplyControl(rec, t) end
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
function Theme.Registered() return backgrounds, borders, panels, buttons, controls end
