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
}

-- what is pinned: { title =, list = { { kind = "npc"|"object", id =, name =, why = text|nil,
-- spawns = {[uiMap]={{x,y}}}, entrances = {[uiMap]={{x,y,label}}} }, ... } }
local target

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
      for i = 1, #pts do
        map:AcquirePin(TEMPLATE, t.kind, t.name, pts[i][1] / 100, pts[i][2] / 100, t.why)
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

function WoogleMapPinMixin:OnLoad()
  self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI")
  self:SetScalingLimits(1, 1.0, 1.2)
end

function WoogleMapPinMixin:OnAcquired(kind, name, x, y, label)
  self.kind, self.name, self.label = kind, name, label
  self:SetPosition(x, y)
  local size = kind == "entrance" and 22 or 18
  self:SetSize(size, size)
  self.texture:SetTexture(RAID_ICONS)
  self.texture:SetTexCoord(unpack(ICON[kind] or ICON.npc))
end

function WoogleMapPinMixin:OnMouseEnter()
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  if self.kind == "entrance" then
    GameTooltip:SetText(self.label or "Instance entrance", 1, 0.82, 0)
    GameTooltip:AddLine(self.name .. " is inside", 0.8, 0.8, 0.8)
  else
    GameTooltip:SetText(self.name, 1, 0.82, 0)
    if self.label then GameTooltip:AddLine(self.label, 1, 1, 1, true) end
    GameTooltip:AddLine(self.kind == "object" and "Object spawn point" or "Spawn point", 0.8, 0.8, 0.8)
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
      for uiMap, pts in pairs(entity.spawns or {}) do counts[uiMap] = (counts[uiMap] or 0) + #pts end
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

function Map.Clear()
  target = nil
  if provider then provider:RemoveAllData() end
end

function Map.Current() return target end
