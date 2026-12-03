-- Woogle's options: defaults and accessors (used headless by the tests), and a page in the game's
-- Options > AddOns panel built with the client's Settings API. Values live in WoogleDB.options;
-- the minimap button and the recorder switch keep their own saved values and are proxied here.
local ADDON, ns = ...
local Options = {}
ns.Options = Options

Options.DEFAULTS = {
  -- tooltips
  tooltip = true,              -- add Woogle lines to item tooltips
  tooltipModifier = "none",    -- "none" | "shift" | "ctrl" | "alt": only while this key is held
  tipDrops = true,             -- "Dropped by"
  tipDropLines = 3,
  tipVendors = true,           -- "Sold by"
  tipVendorLines = 2,
  tipVendorsAtMerchant = false, -- also while a merchant window is open
  tipOther = true,             -- "Fished" / "Found in" when nothing drops or sells the item
  tipEvent = true,             -- "Only during Hallow's End"
  -- window
  openView = "last",           -- "last" | "items" | "mobs" | "quests" | "npcs"
  scale = 1,
  escapeCloses = true,
  -- recorder
  recordFishing = true,
  recordVendors = true,
  minSamples = 10,             -- corpses before your own rate replaces the Classic one
}

local function store()
  if type(WoogleDB) ~= "table" then return nil end
  WoogleDB.options = WoogleDB.options or {}
  return WoogleDB.options
end

function Options.Get(key)
  local s = store()
  local v = s and s[key]
  if v == nil then return Options.DEFAULTS[key] end
  return v
end

-- Store a value and apply what depends on it right away.
function Options.Set(key, value)
  local s = store()
  if not s then return end
  if value == Options.DEFAULTS[key] then s[key] = nil else s[key] = value end -- keep the file small
  Options.Apply(key)
end

-- Values other modules read as fields (not through Get each time).
function Options.Apply(key)
  if (key == nil or key == "minSamples") and ns.Recorder then ns.Recorder.MIN_SAMPLES = Options.Get("minSamples") end
  if (key == nil or key == "scale" or key == "escapeCloses") and ns.UI and ns.UI.ApplyOptions then ns.UI.ApplyOptions() end
end

-- Should item tooltips show Woogle's lines right now (master switch and modifier key)?
function Options.TooltipActive()
  if not Options.Get("tooltip") then return false end
  local m = Options.Get("tooltipModifier")
  if m == "shift" then return IsShiftKeyDown ~= nil and IsShiftKeyDown() == true end
  if m == "ctrl" then return IsControlKeyDown ~= nil and IsControlKeyDown() == true end
  if m == "alt" then return IsAltKeyDown ~= nil and IsAltKeyDown() == true end
  return true
end

---------------------------------------------------------------- settings page (client only)
local category

-- One control: kind "check" | "slider" {min, max, step, fmt} | "dropdown" {choices}. `get`/`set`
-- default to Options.Get/Set(key). Returns the initializer (for dependencies), or nil.
local function addControl(kind, key, name, tooltip, extra, get, set)
  local default = extra and extra.default
  if default == nil then default = Options.DEFAULTS[key] end
  local varType = type(default)
  if Settings.VarType then
    varType = (varType == "boolean" and Settings.VarType.Boolean) or (varType == "number" and Settings.VarType.Number) or Settings.VarType.String
  end
  local ok, init = pcall(function()
    local setting = Settings.RegisterProxySetting(category, "WOOGLE_" .. string.upper(key), varType, name, default,
      get or function() return Options.Get(key) end, set or function(v) Options.Set(key, v) end)
    if kind == "check" then return Settings.CreateCheckbox(category, setting, tooltip) end
    if kind == "slider" then
      local o = Settings.CreateSliderOptions(extra.min, extra.max, extra.step)
      if MinimalSliderWithSteppersMixin and o.SetLabelFormatter then
        o:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, extra.fmt or function(v) return tostring(v) end)
      end
      return Settings.CreateSlider(category, setting, o, tooltip)
    end
    if kind == "dropdown" then
      local function options()
        local c = Settings.CreateControlTextContainer()
        for _, choice in ipairs(extra.choices) do c:Add(choice[1], choice[2]) end
        return c:GetData()
      end
      return (Settings.CreateDropdown or Settings.CreateDropDown)(category, setting, options, tooltip)
    end
  end)
  if not ok then -- a Settings API difference: leave the control out, report it on /woogle options
    Options.panelErrors = (Options.panelErrors or 0) + 1
    Options.lastPanelError = key .. ": " .. tostring(init)
    return nil
  end
  return init
end

-- A control that is only usable while its parent checkbox is on: `on` is the parent's option key,
-- or a function for a proxied parent whose value is not stored in the options.
local function dependsOn(child, parent, on)
  if child and parent and child.SetParentInitializer then
    child:SetParentInitializer(parent, type(on) == "function" and on or function() return Options.Get(on) == true end)
  end
end

local function recorderOn() return not ns.Recorder or ns.Recorder.IsEnabled() == true end

local function addHeader(layout, text)
  if layout and CreateSettingsListSectionHeaderInitializer then
    pcall(function() layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text)) end)
  end
end

local function minimapShown()
  local m = type(WoogleDB) == "table" and WoogleDB.minimap
  return not (m and m.hide)
end

function Options.BuildPanel()
  if category or not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterProxySetting) then return category end
  category = Settings.RegisterVerticalLayoutCategory("Woogle")
  local layout = SettingsPanel and SettingsPanel.GetLayout and SettingsPanel:GetLayout(category)

  addHeader(layout, "Item tooltips")
  local tip = addControl("check", "tooltip", "Show Woogle info in item tooltips",
    "Add where an item comes from (drops, vendors, fishing, containers) to item tooltips.")
  dependsOn(addControl("dropdown", "tooltipModifier", "Only while holding",
    "Show Woogle's tooltip lines only while this key is held down.",
    { choices = { { "none", "Always show" }, { "shift", "Shift" }, { "ctrl", "Ctrl" }, { "alt", "Alt" } } }), tip, "tooltip")
  local drops = addControl("check", "tipDrops", "Dropped by", "List the mobs that drop the item, best farm first.")
  dependsOn(drops, tip, "tooltip")
  dependsOn(addControl("slider", "tipDropLines", "Drop sources shown", "How many mobs to list.", { min = 1, max = 10, step = 1 }), drops, "tipDrops")
  local vendors = addControl("check", "tipVendors", "Sold by", "List vendors that sell the item, nearest of your faction first.")
  dependsOn(vendors, tip, "tooltip")
  dependsOn(addControl("slider", "tipVendorLines", "Vendors shown", "How many vendors to list.", { min = 1, max = 10, step = 1 }), vendors, "tipVendors")
  dependsOn(addControl("check", "tipVendorsAtMerchant", "Sold by at merchants",
    "Also list vendors while a merchant window is open (the item is usually right there)."), vendors, "tipVendors")
  dependsOn(addControl("check", "tipOther", "Fished and found in",
    "When nothing drops or sells an item, say where it is fished or which container holds it."), tip, "tooltip")
  dependsOn(addControl("check", "tipEvent", "World events", "Mark items you can only get during a world event."), tip, "tooltip")

  addHeader(layout, "Window")
  addControl("check", "minimap", "Minimap button", "Show Woogle's button on the minimap (also /woogle minimap).",
    { default = true }, minimapShown,
    function(v) if ns.MinimapButton and minimapShown() ~= v then ns.MinimapButton.Toggle() end end)
  addControl("dropdown", "openView", "Open on", "Which view the window opens on from the minimap button or /woogle.",
    { choices = { { "last", "The last one used" }, { "items", "Items" }, { "mobs", "My Loot" }, { "quests", "Quests" }, { "npcs", "NPCs" } } })
  addControl("slider", "scale", "Window scale", "Size of the Woogle window.",
    { min = 0.7, max = 1.3, step = 0.05, fmt = function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end })
  addControl("check", "escapeCloses", "Close with Escape", "Pressing Escape closes the Woogle window.")
  if layout and CreateSettingsButtonInitializer then
    pcall(function()
      layout:AddInitializer(CreateSettingsButtonInitializer("Window size and position", "Reset",
        function() if ns.UI and ns.UI.ResetLayout then ns.UI.ResetLayout() end end,
        "Put the window back to its default size, position and sidebar width (also /woogle reset).", true))
    end)
  end

  addHeader(layout, "Loot recorder")
  local recordOn = addControl("check", "recordLoot", "Record your loot",
    "Record what you loot, skin, pickpocket and gather, and where (My Loot). Your own drop rates then replace the Classic ones.",
    { default = true }, recorderOn, function(v) if ns.Recorder then ns.Recorder.SetEnabled(v) end end)
  dependsOn(addControl("check", "recordFishing", "Record fishing", "Record what you catch, per zone."), recordOn, recorderOn)
  dependsOn(addControl("check", "recordVendors", "Record vendors", "Record what vendors sell and what you paid."), recordOn, recorderOn)
  addControl("slider", "minSamples", "Use your own rates after",
    "How many corpses (or catches) of a source you need to have looted before your own drop rate replaces the Classic one.",
    { min = 5, max = 50, step = 5, fmt = function(v) return string.format("%d", v) end })

  Settings.RegisterAddOnCategory(category)
  return category
end

-- Open Woogle's page in the game's options (/woogle options).
function Options.Open()
  local c = Options.BuildPanel()
  if c and Settings.OpenToCategory then
    Settings.OpenToCategory(c.GetID and c:GetID() or c)
    return true
  end
  return false
end

if not CreateFrame then return end -- headless test VM

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("MODIFIER_STATE_CHANGED")
f:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" then
    if arg1 ~= ADDON then return end
    store()
    Options.Apply()
    Options.BuildPanel()
  elseif Options.Get("tooltipModifier") ~= "none" and GameTooltip and GameTooltip:IsShown() and GameTooltip.RefreshData then
    GameTooltip:RefreshData() -- the held key changed: redraw the tooltip with or without Woogle's lines
  end
end)
