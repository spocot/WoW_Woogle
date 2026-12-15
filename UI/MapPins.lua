-- World map pins for the spawn points of the selected NPC or object, or of everything a list
-- needs (Map.ShowMany).
local _, ns = ...
if not CreateFrame or not MapCanvasDataProviderMixin then return end -- headless test VM
local DB = ns.DB
local Map = {}
ns.Map = Map

local TEMPLATE = "WoogleMapPinTemplate"
local RAID_ICONS = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
-- tex coords within the raid icon sheet: skull for mobs, diamond for objects, square for entrances
local ICON = {
  npc = { 0.75, 1, 0.25, 0.5 },
  object = { 0.5, 0.75, 0, 0.25 },
  entrance = { 0.25, 0.5, 0.25, 0.5 },
  area = { 0, 0.25, 0, 0.25 }, -- star: a subzone's middle
}
-- the ring around each kind's icon, in the icon's colour; behind the icon a dark disc, so a pin
-- reads on snow, sand, forest or water alike
local RING = { npc = { 1, 0.82, 0 }, object = { 0.8, 0.5, 1 }, entrance = { 0.4, 0.7, 1 }, area = { 1, 1, 1 } }
local SIZE = { npc = 24, object = 24, entrance = 28, area = 26 }
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
-- a ripple out of each pin when you ask for them (Map.Show*): PULSES times, PULSE_TIME seconds each
local PULSES, PULSE_TIME = 3, 0.9

-- what is pinned: { title =, list = { { kind = "npc"|"object"|"area", id =, name =, why = text|nil,
-- spawns = {[uiMap]={{x,y}}}, entrances = {[uiMap]={{x,y,label}}} }, ... } }
local target
-- pins put on the map before this time (GetTime) pulse: the ones a Map.Show* call just asked for
local pulseUntil = 0

---------------------------------------------------------------- data provider
local Provider = CreateFromMixins(MapCanvasDataProviderMixin)

function Provider:RemoveAllData()
  local map = self:GetMap()
  if map then map:RemoveAllPinsByTemplate(TEMPLATE) end
end

function Provider:RefreshAllData()
  local map = self:GetMap()
  if not map then return end
  self:RemoveAllData()
  if not target then return end
  local uiMapId = map:GetMapID()
  for _, t in ipairs(target.list) do
    local pts = t.spawns and t.spawns[uiMapId]
    if pts then
      for i = 1, #pts - 1, 2 do -- flat: x1, y1, x2, y2, ...
        map:AcquirePin(TEMPLATE, t.kind, t.name, pts[i] / 100, pts[i + 1] / 100, t.why)
      end
    end
    local ents = t.entrances and t.entrances[uiMapId]
    if ents then
      for i = 1, #ents do
        map:AcquirePin(TEMPLATE, "entrance", t.name, ents[i][1] / 100, ents[i][2] / 100, ents[i][3])
      end
    end
  end
end

---------------------------------------------------------------- pin
WoogleMapPinMixin = CreateFromMixins(MapCanvasPinMixin)

-- a round texture of the pin, `inset` from its edges (negative: beyond them), masked to a circle
local function disc(self, sublevel, inset)
  local t = self:CreateTexture(nil, "BACKGROUND", nil, sublevel)
  t:SetPoint("TOPLEFT", inset, -inset)
  t:SetPoint("BOTTOMRIGHT", -inset, inset)
  local m = self:CreateMaskTexture()
  m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
  m:SetAllPoints(t)
  t:AddMaskTexture(m)
  return t
end

-- The ripple, ring and backing discs, made once. On first use rather than in OnLoad only: the map's
-- pin pool resets a new pin (OnReleased) before the canvas calls its OnLoad.
local function ensureParts(self)
  if self.pulse then return end
  self.pulse = disc(self, -2, 0)
  self.ring = disc(self, -1, 0)
  self.backing = disc(self, 0, 2)
  self.backing:SetColorTexture(0, 0, 0, 0.75)
  self.pulse:Hide()
end

function WoogleMapPinMixin:OnLoad()
  -- above quest markers and other addons' area pins; below your own arrow and your group
  self:UseFrameLevelType("PIN_FRAME_LEVEL_SUPER_TRACKED_QUEST")
  self:SetScalingLimits(1, 1.0, 1.2)
  ensureParts(self)
end

function WoogleMapPinMixin:OnAcquired(kind, name, x, y, label)
  ensureParts(self)
  self.kind, self.name, self.label = kind, name, label
  self:SetPosition(x, y)
  local size = SIZE[kind] or SIZE.npc
  self:SetSize(size, size)
  self.texture:SetTexture(RAID_ICONS)
  self.texture:SetTexCoord(unpack(ICON[kind] or ICON.npc))
  local c = RING[kind] or RING.npc
  self.ring:SetColorTexture(c[1], c[2], c[3], 0.9)
  self.pulse:SetColorTexture(c[1], c[2], c[3], 1)
  if GetTime() < pulseUntil then self:StartPulse() else self:StopPulse() end
end

-- the ripple: a disc in the ring's colour growing out of the pin and fading, PULSES times
function WoogleMapPinMixin:StartPulse()
  self.pulseStart = GetTime()
  self.pulse:Show()
  self:SetScript("OnUpdate", self.OnPulse)
end

function WoogleMapPinMixin:StopPulse()
  if self.pulse then self.pulse:Hide() end
  self:SetScript("OnUpdate", nil)
end

function WoogleMapPinMixin:OnPulse()
  local t = (GetTime() - self.pulseStart) / PULSE_TIME
  if t >= PULSES then self:StopPulse() return end
  local f = t % 1
  local grow = self:GetWidth() * f
  self.pulse:SetPoint("TOPLEFT", -grow, grow)
  self.pulse:SetPoint("BOTTOMRIGHT", grow, -grow)
  self.pulse:SetAlpha(0.6 * (1 - f))
end

function WoogleMapPinMixin:OnReleased()
  self:StopPulse()
end

function WoogleMapPinMixin:OnMouseEnter()
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if self.kind == "entrance" then
    GameTooltip:SetText(self.label or "Instance entrance", 1, 0.82, 0)
    GameTooltip:AddLine(self.name .. " is inside", 0.8, 0.8, 0.8)
  else
    GameTooltip:SetText(self.name, 1, 0.82, 0)
    if self.label then GameTooltip:AddLine(self.label, 1, 1, 1, true) end
    GameTooltip:AddLine(self.kind == "object" and "Object spawn point" or self.kind == "area" and "Middle of its outline on the map"
      or "Spawn point", 0.8, 0.8, 0.8)
  end
  GameTooltip:AddLine("|cff888888Woogle|r", 0.5, 0.5, 0.5)
  GameTooltip:Show()
end

function WoogleMapPinMixin:OnMouseLeave()
  GameTooltip:Hide()
end

---------------------------------------------------------------- public API
local provider
local function ensureProvider()
  if provider then return end
  provider = CreateFromMixins(Provider)
  WorldMapFrame:AddDataProvider(provider)
end

local function refresh()
  if provider and WorldMapFrame:IsShown() then provider:RefreshAllData() end
end

-- Pick the UiMap with the most spawn points; otherwise the parent zone of the first instance.
local function chooseMap(entity)
  local best, bestCount = nil, 0
  if entity.spawns then
    for uiMap, pts in pairs(entity.spawns) do
      if #pts > bestCount then best, bestCount = uiMap, #pts end
    end
  end
  if best then return best end
  if entity.instances then
    for _, area in ipairs(entity.instances) do
      local inst = DB.GetInstance(area)
      if inst and inst.parentUiMap and inst.parentUiMap ~= 0 then return inst.parentUiMap end
      -- no parent zone: the map of its first entrance
      local m = inst and inst.entrances and tonumber(inst.entrances:match("^(%d+):"))
      if m and m ~= 0 then return m end
    end
  end
  return entity.zoneUiMap
end

-- Entrances for every instance the entity lives in: { [uiMap] = { {x, y, "Name entrance"}, ... } }
local function collectEntrances(entity)
  if not entity.instances or #entity.instances == 0 then return nil end
  local out = {}
  for _, area in ipairs(entity.instances) do
    local inst = DB.GetInstance(area)
    if inst and inst.entrances then
      for uiMap, x, y in string.gmatch(inst.entrances, "(%d+):([%d%.]+),([%d%.]+)") do
        uiMap = tonumber(uiMap)
        if uiMap ~= 0 then
          out[uiMap] = out[uiMap] or {}
          table.insert(out[uiMap], { tonumber(x), tonumber(y), inst.name .. " (entrance)" })
        end
      end
    end
  end
  return next(out) and out or nil
end

local function openMap(uiMapId)
  if not uiMapId or uiMapId == 0 then return false end
  -- a map this client doesn't have (some data names a later expansion's map, like 166 for
  -- Naxxramas) would break the world map: refuse it
  if C_Map and C_Map.GetMapInfo and not C_Map.GetMapInfo(uiMapId) then return false end
  pulseUntil = GetTime() + 1
  if OpenWorldMap then
    OpenWorldMap(uiMapId)
  else
    ShowUIPanel(WorldMapFrame)
    WorldMapFrame:SetMapID(uiMapId)
  end
  if WorldMapFrame:GetMapID() ~= uiMapId then WorldMapFrame:SetMapID(uiMapId) end
  return true
end

local function pinOf(kind, id, why)
  local entity = kind == "npc" and DB.GetNpc(id) or DB.GetObject(id)
  if not entity then return nil end
  return { kind = kind, id = id, name = entity.name, why = why, spawns = entity.spawns, entrances = collectEntrances(entity) }, entity
end

local function show(kind, id)
  local pin, entity = pinOf(kind, id)
  if not pin then return false end
  ensureProvider()
  target = { title = pin.name, list = { pin } }
  local uiMap = chooseMap(entity)
  if not uiMap then
    target = nil
    return false, "no known location"
  end
  if not openMap(uiMap) then return false, "cannot open map " .. uiMap end
  refresh()
  return true
end

function Map.ShowNpc(id) return show("npc", id) end
function Map.ShowObject(id) return show("object", id) end

-- Pin several NPCs and objects at once (a list: Lists.MapTargets), each with why it is there
-- ({ "Linen Cloth", ... }). Opens the map you are on when something is pinned there, else the one
-- with the most pins. Returns true, or false and why not.
function Map.ShowMany(targets, title)
  local list, counts = {}, {}
  for _, t in ipairs(targets or {}) do
    local pin, entity = pinOf(t.kind, t.id, t.why and #t.why > 0 and table.concat(t.why, ", ") or nil)
    if pin then
      list[#list + 1] = pin
      for uiMap, pts in pairs(entity.spawns or {}) do counts[uiMap] = (counts[uiMap] or 0) + DB.PointCount(pts) end
      if not next(entity.spawns or {}) then
        local m = chooseMap(entity)
        if m then counts[m] = (counts[m] or 0) + 1 end
      end
    end
  end
  if #list == 0 then return false, "nothing on it with a known location" end
  local here = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if type(issecretvalue) == "function" and issecretvalue(here) then here = nil end
  local uiMap = here and counts[here] and here or nil
  if not uiMap then
    local best = 0
    for m, n in pairs(counts) do if n > best then uiMap, best = m, n end end
  end
  if not uiMap then return false, "nothing on it with a known location" end
  ensureProvider()
  target = { title = title, list = list }
  if not openMap(uiMap) then return false, "cannot open map " .. uiMap end
  refresh()
  return true
end

-- One pin on a map (a subzone's middle, x and y in percent), labelled `why`
function Map.ShowArea(uiMap, x, y, name, why)
  if not uiMap then return false, "no known location" end
  ensureProvider()
  target = { title = name, list = x and { { kind = "area", name = name, why = why, spawns = { [uiMap] = { x, y } } } } or {} }
  if not openMap(uiMap) then return false, "cannot open map " .. uiMap end
  refresh()
  return true
end

function Map.Clear()
  target = nil
  if provider then provider:RemoveAllData() end
end

function Map.Current() return target end
