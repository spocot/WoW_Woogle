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
  everydayFirst = true,        -- drop lists and tooltips: rares and one-spawn mobs sort after everyday ones (DB.SortChance)
  tipVendors = true,           -- "Sold by"
  tipVendorLines = 2,
  tipVendorsAtMerchant = false, -- also while a merchant window is open
  tipOther = true,             -- "Fished" / "Found in" when nothing drops or sells the item
  tipEvent = true,             -- "Only during Hallow's End"
  tipLists = true,             -- "On your list: Westfall run (14/20)" (Core/Lists.lua)
  tipRep = true,               -- mob tooltips: "+5 Timbermaw Hold" per kill
  tipMobDetails = true,        -- mob tooltips: "Immune: Stun, Fear", a rare's respawn time
  -- window
  openView = "last",           -- "last" | "all" | "items" | "mobs" | "quests" | "npcs" | "zones" | "objects" | "spells" | "factions" | "lists"
  scale = 1,
  escapeCloses = true,
  lookupModifier = "alt",      -- "alt" | "ctrl" | "shift" | "none": key-click an item or quest to open it (UI/Lookup.lua)
  graphTooltipKey = "shift",   -- "shift" | "ctrl" | "alt": the quest graph's tooltips only with this key held (UI/QuestGraph.lua)
  trackerShown = true,         -- the list tracker (UI/Tracker.lua) shows the lists you track
  -- appearance (UI/Theme.lua)
  theme = "classic",           -- a Theme.PRESETS key, or "custom" (themeCustom: a copied preset, changed)
  themeFont = "theme",         -- "theme" | "default" | a Theme.FONT_FILES key
  themeFontScale = 1,          -- 0.8 to 1.3
  themeOpacity = 1,            -- the window's background, 0.3 to 1
  themeButtons = "theme",      -- controls: "theme" | "classic" | "flat" (buttons, boxes, checkboxes, scroll bars ...)
  -- recorder
  recordFishing = true,
  recordVendors = true,
  recordSeen = true,
  minSamples = 10,             -- corpses before your own rate replaces the Classic one
  -- sharing (Recorder/Sync.lua)
  syncShare = false,           -- answer other players' requests for your recorded data
  syncUse = true,              -- ask players who share for theirs, and pool it into rates
  syncGuild = true,            -- talk on guild chat
  syncGroup = true,            -- talk in your party or raid
  syncMinPlayers = 2,          -- players (you included) a pooled rate needs before it is used
  syncAnonymous = false,       -- store and show your data under a random id instead of your name
  versionNotice = true,        -- say when another player has a newer Woogle
}

-- Sharing is a beta feature: its options' tooltips and /woogle sync say so.
Options.BETA_NOTE = "|cffff8000Beta: sharing is new and may be unstable. If you run into problems (errors, lag, odd drop rates), turning off Share my recorded data and Use other players' data is recommended.|r"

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
  if ns.Tooltip and ns.Tooltip.Forget then ns.Tooltip.Forget() end -- tooltips show it at once
  Options.Apply(key)
end

-- "Forget all" under Other players' data: asks first, saying how many players that is. Nothing stored:
-- says so instead; a client without popups deletes nothing (/woogle sync forget all still does).
function Options.AskForgetPeers()
  local function say(text) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: " .. text) end end
  local function players(n) return n .. (n == 1 and " player" or " players") end
  local n = ns.Sync and #ns.Sync.List() or 0
  if n == 0 then say("no data from other players is stored") return end
  if not (StaticPopup_Show and StaticPopupDialogs) then say("type /woogle sync forget all to delete the data of " .. players(n)) return end
  StaticPopupDialogs.WOOGLE_FORGET_PEERS = StaticPopupDialogs.WOOGLE_FORGET_PEERS or {
    text = "Delete the data Woogle has from %s? Your own recorded data stays. This can't be undone, but players who share can send theirs again.",
    button1 = "Forget all", button2 = CANCEL or "Cancel",
    OnAccept = function() say("forgot the data of " .. players(ns.Sync.Forget("all"))) end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
  }
  StaticPopup_Show("WOOGLE_FORGET_PEERS", players(n))
end

-- The options page's settings (UI/Options.lua's controls), by option key; Refresh redraws their
-- controls when a value changed some other way than through the control itself.
Options.settings = {}
Options.APPEARANCE_KEYS = { "theme", "themeCopy", "themeTexture", "themeBorder" }
function Options.Refresh(keys)
  if Options.refreshing then return end
  Options.refreshing = true
  for _, key in ipairs(keys) do
    local s = Options.settings[key]
    if s then
      if Settings and Settings.NotifyUpdate then pcall(Settings.NotifyUpdate, "WOOGLE_" .. string.upper(key))
      elseif s.NotifyUpdate then pcall(s.NotifyUpdate, s) end
    end
  end
  Options.refreshing = false
end

-- Values other modules read as fields (not through Get each time).
function Options.Apply(key)
  if (key == nil or key == "minSamples") and ns.Recorder then ns.Recorder.MIN_SAMPLES = Options.Get("minSamples") end
  if (key == nil or key == "scale" or key == "escapeCloses") and ns.UI and ns.UI.ApplyOptions then ns.UI.ApplyOptions() end
  if key == "trackerShown" and ns.Tracker and ns.Tracker.Refresh then ns.Tracker.Refresh() end
  if (key == nil or key == "graphTooltipKey") and ns.QuestGraph and ns.QuestGraph.UpdateTipCheck then ns.QuestGraph.UpdateTipCheck() end
  if (key == nil or key:find("^theme")) and ns.Theme and ns.Theme.Apply then
    ns.Theme.Apply()
    Options.Refresh(Options.APPEARANCE_KEYS) -- one theme change moves the others (Custom, its base, its border)
  end
  -- sharing just turned on: introduce yourself now rather than at the next 15-minute hello
  if (key == "syncShare" or key == "syncUse") and Options.Get(key) and ns.Sync and ns.Sync.HelloAll then ns.Sync.HelloAll() end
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
    Options.settings[key] = setting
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

local function percent(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

-- Appearance (UI/Theme.lua): the theme; Custom's colours, pattern and border (changing one on
-- another theme starts Custom as a copy of it); and buttons, font, size and opacity on any theme.
function Options.BuildAppearance(layout)
  local T = ns.Theme
  if not T then return end
  addHeader(layout, "Appearance: theme") -- the theme and Custom's own settings
  local themes, copies = {}, { { "pick", "Pick a theme..." } }
  for _, k in ipairs(T.ORDER) do
    themes[#themes + 1] = { k, T.PRESETS[k].label }
    copies[#copies + 1] = { k, T.PRESETS[k].label }
  end
  themes[#themes + 1] = { "custom", "Custom" }
  addControl("dropdown", "theme", "Theme",
    "The window's colours, border and buttons. Custom is your own: start it from any theme, then change its colours below.", { choices = themes })
  -- shows the theme Custom started from; picking one copies it into Custom (never changes it)
  addControl("dropdown", "themeCopy", "Start Custom from",
    "Copies a theme into Custom, replacing Custom's colours, and switches to Custom. The theme you copy from is never changed; shows which theme your Custom started from.",
    { choices = copies, default = "pick" },
    function()
      local c = Options.Get("themeCustom")
      return type(c) == "table" and T.PRESETS[c.base] and c.base or "pick"
    end,
    function(v) if v ~= "pick" then T.StartCustom(v, Options.Get, Options.Set) end end)
  local function cur() return T.current or T.Resolve(Options.Get) end
  if layout and CreateSettingsButtonInitializer then
    for _, f in ipairs(T.COLOR_FIELDS) do
      pcall(function()
        layout:AddInitializer(CreateSettingsButtonInitializer(f[2] .. " colour", "Change", function() T.PickColor(f[1]) end,
          "Pick a colour for Custom (on another theme, Custom starts as a copy of it).", true))
      end)
    end
  end
  addControl("check", "themeTexture", "Background pattern", "The dark dialog pattern over the background colour (Custom).",
    { default = true }, function() return cur().texture and true or false end,
    function(v) T.SetCustom("texture", v, Options.Get, Options.Set) end)
  addControl("dropdown", "themeBorder", "Border", "The window's border (Custom).",
    { default = "dialog", choices = { { "dialog", "Silver frame" }, { "gold", "Gold frame" }, { "thin", "Thin" }, { "none", "None" } } },
    function() return cur().border end, function(v) T.SetCustom("border", v, Options.Get, Options.Set) end)
  addHeader(layout, "Appearance: any theme") -- settings that apply on top of whichever theme
  addControl("dropdown", "themeButtons", "Controls",
    "The look of Woogle's buttons, search boxes, checkboxes, dropdown, scroll bars and row highlights, on any theme: the game's own (Classic) or flat in the theme's colours.",
    { choices = { { "theme", "The theme's" }, { "classic", "Classic (the game's look)" }, { "flat", "Flat (the theme's colours)" } } })
  addControl("dropdown", "themeFont", "Font", "The font of Woogle's text, on any theme.", { choices = T.FONT_LABELS })
  addControl("slider", "themeFontScale", "Font size", "The size of Woogle's text.", { min = 0.8, max = 1.3, step = 0.05, fmt = percent })
  addControl("slider", "themeOpacity", "Background opacity",
    "How solid the window's background is; lower lets the game show through (the All page stays solid).",
    { min = 0.3, max = 1, step = 0.05, fmt = percent })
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
  addControl("check", "everydayFirst", "Everyday mobs first",
    "In tooltips and Dropped by, a rare or a mob with only one or two spawn points (a named mob) sorts as if its chance were a tenth, so a 100% named mob comes after everyday mobs at 10% or more.")
  local vendors = addControl("check", "tipVendors", "Sold by", "List vendors that sell the item, nearest of your faction first.")
  dependsOn(vendors, tip, "tooltip")
  dependsOn(addControl("slider", "tipVendorLines", "Vendors shown", "How many vendors to list.", { min = 1, max = 10, step = 1 }), vendors, "tipVendors")
  dependsOn(addControl("check", "tipVendorsAtMerchant", "Sold by at merchants",
    "Also list vendors while a merchant window is open (the item is usually right there)."), vendors, "tipVendors")
  dependsOn(addControl("check", "tipOther", "Fished and found in",
    "When nothing drops or sells an item, say where it is fished or which container holds it."), tip, "tooltip")
  dependsOn(addControl("check", "tipEvent", "World events", "Mark items you can only get during a world event."), tip, "tooltip")
  dependsOn(addControl("check", "tipLists", "Your lists", "Say which of your lists an item is on, with how many you have of how many you want."), tip, "tooltip")
  dependsOn(addControl("check", "tipRep", "Reputation on mobs", "On a mob's tooltip, the reputation one kill gives or costs, and the standing where it stops."), tip, "tooltip")
  dependsOn(addControl("check", "tipMobDetails", "Immunities and respawns on mobs",
    "On a mob's tooltip, the crowd control and spell schools it is immune to, and how long a rare takes to come back (Classic's times)."), tip, "tooltip")

  addHeader(layout, "Window")
  addControl("check", "minimap", "Minimap button", "Show Woogle's button on the minimap (also /woogle minimap).",
    { default = true }, minimapShown,
    function(v) if ns.MinimapButton and minimapShown() ~= v then ns.MinimapButton.Toggle() end end)
  addControl("dropdown", "openView", "Open on", "Which view the window opens on from the minimap button or /woogle.",
    { choices = { { "last", "The last one used" }, { "all", "All (search everything)" }, { "items", "Items" }, { "mobs", "My Data" }, { "quests", "Quests" }, { "npcs", "NPCs" }, { "zones", "Zones" }, { "objects", "Objects" }, { "spells", "Spells" }, { "factions", "Factions" }, { "lists", "Lists" } } })
  addControl("slider", "scale", "Window scale", "Size of the Woogle window.",
    { min = 0.7, max = 1.3, step = 0.05, fmt = function(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end })
  addControl("check", "escapeCloses", "Close with Escape", "Pressing Escape closes the Woogle window.")
  addControl("check", "trackerShown", "List tracker", "Show the lists you track (Track while playing, in a list's right-click menu) in a small frame while you play (also /woogle tracker).")
  addControl("dropdown", "lookupModifier", "Click to look up",
    "Hold this key and left-click an item (bags, bank, character sheet, loot, merchant, chat links) or a quest (quest log, objective tracker, chat links) to open it in Woogle. Alt is recommended: the game uses Shift and Ctrl for its own clicks (link in chat, split a stack, preview gear), and those still happen with them.",
    { choices = { { "alt", "Alt-click (recommended)" }, { "ctrl", "Ctrl-click" }, { "shift", "Shift-click" }, { "none", "Off" } } })
  addControl("dropdown", "graphTooltipKey", "Quest graph tooltip key",
    "In the Quests view's graph, with \"Tooltip with Shift\" (or your key) ticked, a quest's tooltip shows only while you hold this key, so it doesn't cover the links that light up when you hover the quest.",
    { choices = { { "shift", "Shift" }, { "ctrl", "Ctrl" }, { "alt", "Alt" } } })
  if layout and CreateSettingsButtonInitializer then
    pcall(function()
      layout:AddInitializer(CreateSettingsButtonInitializer("Window size and position", "Reset",
        function() if ns.UI and ns.UI.ResetLayout then ns.UI.ResetLayout() end end,
        "Put the window back to its default size, position and sidebar width (also /woogle reset).", true))
    end)
  end

  Options.BuildAppearance(layout)

  addHeader(layout, "Loot recorder")
  local recordOn = addControl("check", "recordLoot", "Record your loot",
    "Record what you loot, skin, pickpocket and gather, and where (My Data). Your own drop rates then replace the Classic ones.",
    { default = true }, recorderOn, function(v) if ns.Recorder then ns.Recorder.SetEnabled(v) end end)
  dependsOn(addControl("check", "recordFishing", "Record fishing", "Record what you catch, per zone."), recordOn, recorderOn)
  dependsOn(addControl("check", "recordVendors", "Record vendors", "Record what vendors sell and what you paid."), recordOn, recorderOn)
  dependsOn(addControl("check", "recordSeen", "Record what you come across", "Keep a log of every NPC you see and every item you get, with when you first and last did (My Data)."), recordOn, recorderOn)
  addControl("slider", "minSamples", "Use your own rates after",
    "How many corpses (or catches) of a source you need to have looted before your own drop rate replaces the Classic one.",
    { min = 5, max = 50, step = 5, fmt = function(v) return string.format("%d", v) end })

  addHeader(layout, "Sharing with other players (beta)")
  local share = addControl("check", "syncShare", "Share my recorded data (beta)",
    "Send what your loot recorder learned (drop rates, fishing, vendors, Forever-new mobs and items) to other Woogle players who ask, in your guild or group. Your character name goes with it unless you share anonymously.\n\n" .. Options.BETA_NOTE)
  local use = addControl("check", "syncUse", "Use other players' data (beta)",
    "Ask Woogle players who share for their recorded data and pool it into drop rates (shown in teal), fishing, vendors and names.\n\n" .. Options.BETA_NOTE)
  local function talking() return Options.Get("syncShare") == true or Options.Get("syncUse") == true end
  dependsOn(addControl("check", "syncGuild", "Guild", "Share and ask on guild chat (hidden addon messages)."), share, talking)
  dependsOn(addControl("check", "syncGroup", "Party and raid", "Share and ask in your party or raid."), share, talking)
  dependsOn(addControl("slider", "syncMinPlayers", "Players needed for a pooled rate",
    "How many players (you included) must have looted a source before a pooled rate replaces the Classic one.",
    { min = 1, max = 5, step = 1 }), use, "syncUse")
  dependsOn(addControl("check", "syncAnonymous", "Share anonymously",
    "Other players store and see your data under a random id instead of your character name. Their addon still knows who sent it."), share, "syncShare")
  addControl("check", "versionNotice", "Tell me about newer versions",
    "Say once a session when a guild or group member has a newer Woogle.")
  if layout and CreateSettingsButtonInitializer then
    pcall(function()
      layout:AddInitializer(CreateSettingsButtonInitializer("Other players' data", "Forget all",
        Options.AskForgetPeers,
        "Delete every other player's data Woogle has stored (/woogle sync lists them; /woogle sync forget <name> removes one).", true))
    end)
  end

  Settings.RegisterAddOnCategory(category)
  return category
end

-- Open Woogle's page in the game's options (/woogle options).
function Options.Open()
  local c = Options.BuildPanel()
  if c and Settings.OpenToCategory then
    Settings.OpenToCategory(c.GetID and c:GetID() or c)
    if ns.UI and ns.UI.KeepOpenWithOptions then ns.UI.KeepOpenWithOptions() end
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
