-- The Woogle window's What's new page: every version's changes (UI/Changelog.lua), newest first,
-- the version you have marked. NewsPage.Lines is pure (the tests read it); Build draws it once.
local _, ns = ...
local NewsPage = {}
ns.NewsPage = NewsPage

NewsPage.title = "What's new"

-- The version you have (Woogle.toc), or nil
function NewsPage.MyVersion()
  local C = C_AddOns
  local get = (C and C.GetAddOnMetadata) or GetAddOnMetadata
  return get and get("Woogle", "Version") or nil
end

-- What the page shows, line by line: { { kind = "version" | "heading" | "line", text } }
function NewsPage.Lines(mine)
  local out = {}
  local cmp = ns.Sync and ns.Sync.CompareVersions
  for _, v in ipairs(ns.Changelog or {}) do
    local tag = ""
    if mine and cmp and cmp(v.version, mine) == 0 then tag = "  |cff33ff99(you have this one)|r"
    elseif mine and cmp and cmp(v.version, mine) > 0 then tag = "  |cff888888(coming next)|r"
    elseif v.date then tag = "  |cff888888" .. v.date .. "|r" end
    out[#out + 1] = { kind = "version", text = "Woogle " .. v.version .. tag }
    for _, g in ipairs(v.groups or {}) do
      out[#out + 1] = { kind = "heading", text = g[1] }
      for _, line in ipairs(g[2]) do out[#out + 1] = { kind = "line", text = line } end
    end
  end
  return out
end

local FONT = { version = "WoogleFontNormalLarge", heading = "WoogleFontNormal", line = "WoogleFontHighlight" }
local GAP = { version = 18, heading = 8, line = 2 }

function NewsPage.Build(page)
  local _, content = ns.OptionsPage.Scroll(page)
  page.content, page.strings = content, {}
end

-- (drawn again each time it shows: the width may have changed)
function NewsPage.Refresh(page)
  local content = page.content
  for _, fs in ipairs(page.strings) do fs:Hide() end
  local y, n = -4, 0
  local width = math.max(200, (content.GetWidth and content:GetWidth() or 560) - 24)
  for i, l in ipairs(NewsPage.Lines(NewsPage.MyVersion())) do
    n = n + 1
    local fs = page.strings[n]
    if not fs then
      fs = content:CreateFontString(nil, "ARTWORK", FONT[l.kind])
      fs:SetJustifyH("LEFT")
      if fs.SetWordWrap then fs:SetWordWrap(true) end
      page.strings[n] = fs
    end
    fs:SetFontObject(FONT[l.kind])
    if i > 1 then y = y - GAP[l.kind] end
    local indent = l.kind == "line" and 16 or 4
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", content, "TOPLEFT", indent, y)
    fs:SetWidth(width - indent)
    fs:SetText(l.kind == "line" and ("- " .. l.text) or l.text)
    fs:Show()
    local h = fs.GetStringHeight and fs:GetStringHeight()
    y = y - ((type(h) == "number" and h > 0) and h or 14)
  end
  content:SetHeight(-y + 12)
  page.lines = n
end
