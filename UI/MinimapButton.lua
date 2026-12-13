-- Minimap button: left-click opens or closes the window, right-click opens Woogle's options, drag to
-- move it around the minimap edge. Position and visibility are saved in WoogleDB.minimap.
-- Written without LibDBIcon so the addon needs no extra libraries.
local _, ns = ...
if not CreateFrame then return end -- headless test VM

local MB = {}
ns.MinimapButton = MB

-- Woogle's own icon (drawn by tools/icon.mjs): a "W" in a magnifying glass
local ICON = "Interface\\AddOns\\Woogle\\media\\woogle-icon"
MB.ICON = ICON
local DEFAULT_ANGLE = 200 -- degrees, counter-clockwise from the right edge (lower left)

local button

local function settings()
  WoogleDB = WoogleDB or {}
  WoogleDB.minimap = WoogleDB.minimap or {}
  local s = WoogleDB.minimap
  if s.angle == nil then s.angle = DEFAULT_ANGLE end
  return s
end

local function atan2(y, x)
  if math.atan2 then return math.atan2(y, x) end
  return math.atan(y, x)
end

-- Place the button on the minimap's edge at `angle` degrees. Square minimaps (some UI
-- replacements) push the button out to the square's edge instead of a circle.
local function place(angle)
  if not button then return end
  local rad = math.rad(angle)
  local x, y = math.cos(rad), math.sin(rad)
  local w = Minimap:GetWidth()
  local radius = (type(w) == "number" and w > 0 and w or 140) / 2 + 5
  local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
  if shape == "SQUARE" then
    local m = math.max(math.abs(x), math.abs(y))
    if m > 0 then x, y = x / m, y / m end
    radius = radius - 3
  end
  button:ClearAllPoints()
  button:SetPoint("CENTER", Minimap, "CENTER", x * radius, y * radius)
end

-- While dragging: the angle from the minimap's center to the cursor.
local function dragUpdate()
  local mx, my = Minimap:GetCenter()
  local scale = Minimap:GetEffectiveScale()
  if type(scale) ~= "number" or scale <= 0 then scale = 1 end
  local cx, cy = GetCursorPosition()
  if not mx or not cx then return end
  local angle = math.deg(atan2(cy / scale - my, cx / scale - mx)) % 360
  settings().angle = angle
  place(angle)
end

function MB.Create()
  if button or not Minimap then return button end
  local s = settings()
  button = CreateFrame("Button", "WoogleMinimapButton", Minimap)
  button:SetSize(31, 31)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8)
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = button:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(ICON)
  icon:SetSize(21, 21) -- the round icon covers the dark background disc
  icon:SetPoint("TOPLEFT", 6, -5)
  button.icon = icon
  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  button:SetScript("OnClick", function(_, mouse)
    if not ns.UI then return end
    if mouse == "RightButton" and ns.Options then ns.Options.Open() else ns.UI.Toggle() end
  end)
  button:SetScript("OnDragStart", function(self)
    self:LockHighlight()
    self:SetScript("OnUpdate", dragUpdate)
  end)
  button:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    self:UnlockHighlight()
  end)
  button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText("Woogle", 1, 0.82, 0)
    GameTooltip:AddLine("Left-click: open or close the search window", 1, 1, 1)
    GameTooltip:AddLine("Right-click: options", 1, 1, 1)
    GameTooltip:AddLine("Drag: move this button", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("/woogle minimap hides it", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  button:SetScript("OnLeave", function() GameTooltip:Hide() end)

  place(s.angle)
  button:SetShown(not s.hide)
  return button
end

-- Show or hide the button; returns true when it is now shown.
function MB.Toggle()
  local s = settings()
  s.hide = not s.hide or nil
  if not button then MB.Create() end
  if button then button:SetShown(not s.hide) end
  return not s.hide
end

function MB.IsShown() return button ~= nil and button:IsShown() end
function MB.GetButton() return button end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function() MB.Create() end)
