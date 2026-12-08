-- Modifier-click lookup: Alt-click (the key is an option) an item (bags, bank, character sheet,
-- loot window, merchant, chat links) or a quest (quest log, objective tracker, chat links) to open
-- it in Woogle.
--
-- Left button only: right-click uses, buys or loots items. Every hook is a post-hook
-- (hooksecurefunc / HookScript), so Blizzard's own click handling runs unchanged. A click with a
-- modifier is a "modified click", which item buttons send to HandleModifiedItemClick instead of
-- picking up, buying or looting the item; Alt has no action of its own there. Shift (link in chat,
-- split a stack) and Ctrl (preview gear) do, and still happen when chosen as the key.
-- The pure part (Parse, IsLookupClick, Open, OnLink, OnQuestClick) is tested in tools/test-ui.mjs.
local _, ns = ...
local Lookup = {}
ns.Lookup = Lookup

local MODIFIERS = {
  alt = function() return IsAltKeyDown and IsAltKeyDown() end,
  ctrl = function() return IsControlKeyDown and IsControlKeyDown() end,
  shift = function() return IsShiftKeyDown and IsShiftKeyDown() end,
}

-- "item" | "quest" and the id, from a link ("|cff..|Hitem:123:...|h[Name]|h|r") or a link
-- string as SetItemRef gets it ("item:123:...", "quest:456:12")
function Lookup.Parse(link)
  if type(link) ~= "string" then return nil end
  local kind, id = link:match("|H(%a+):(%d+)")
  if not kind then kind, id = link:match("^(%a+):(%d+)") end
  if kind == "item" or kind == "quest" then return kind, tonumber(id) end
  return nil
end

-- A left click with the chosen key alone (Options "lookupModifier": "alt" | "ctrl" | "shift" |
-- "none" = off). HandleModifiedItemClick is not passed the button: the client's current click gives it.
function Lookup.IsLookupClick(button)
  local key = ns.Options and ns.Options.Get("lookupModifier") or "alt"
  if not MODIFIERS[key] or not MODIFIERS[key]() then return false end
  for other, down in pairs(MODIFIERS) do
    if other ~= key and down() then return false end
  end
  button = button or (GetMouseButtonClicked and GetMouseButtonClicked())
  return button == "LeftButton"
end

-- Open Woogle on an item or a quest. A chat link reaches both SetItemRef and HandleModifiedItemClick
-- in one click, so the same lookup within a moment opens once.
local lastKey, lastAt
function Lookup.Open(kind, id)
  if not id or id == 0 or not ns.UI then return false end
  local key, now = kind .. ":" .. id, GetTime and GetTime() or 0
  if key == lastKey and lastAt and now - lastAt < 0.5 then return false end
  lastKey, lastAt = key, now
  if kind == "quest" then ns.UI.OpenQuests(tostring(id)) else ns.UI.Open(tostring(id)) end
  return true
end

-- An item or quest link clicked (button nil: the client's current click)
function Lookup.OnLink(link, button)
  if not Lookup.IsLookupClick(button) then return false end
  local kind, id = Lookup.Parse(link)
  return kind ~= nil and Lookup.Open(kind, id)
end

-- A quest log title or tracker block clicked
function Lookup.OnQuestClick(questID, button)
  if not questID or not Lookup.IsLookupClick(button) then return false end
  return Lookup.Open("quest", questID)
end

---------------------------------------------------------------- client wiring
if not CreateFrame or not hooksecurefunc then return end

-- items: bags, bank, character sheet, loot, merchant and anything else that hands modified clicks
-- to HandleModifiedItemClick; chat links of items and quests through SetItemRef
if type(HandleModifiedItemClick) == "function" then
  hooksecurefunc("HandleModifiedItemClick", function(link) Lookup.OnLink(link) end)
end
if type(SetItemRef) == "function" then
  hooksecurefunc("SetItemRef", function(link, _, button) Lookup.OnLink(link, button) end)
end

-- quest log titles: pooled buttons made as the log is drawn, each hooked once after a redraw
local hookedTitles = setmetatable({}, { __mode = "k" })
local function titleClick(self, button) Lookup.OnQuestClick(self.questID, button) end
local function hookQuestLog()
  local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
  if not pool or not pool.EnumerateActive then return end
  for title in pool:EnumerateActive() do
    if not hookedTitles[title] then
      hookedTitles[title] = true
      title:HookScript("OnClick", titleClick)
    end
  end
end
if type(QuestLogQuests_Update) == "function" then hooksecurefunc("QuestLogQuests_Update", hookQuestLog) end

-- objective tracker: the quest modules' header clicks (block.id is the quest id)
local hookedTrackers = {}
local function hookTrackers()
  for _, name in ipairs({ "QuestObjectiveTracker", "CampaignQuestObjectiveTracker" }) do
    local module = _G[name]
    if module and not hookedTrackers[name] and type(module.OnBlockHeaderClick) == "function" then
      hookedTrackers[name] = true
      hooksecurefunc(module, "OnBlockHeaderClick", function(_, block, mouseButton)
        Lookup.OnQuestClick(block and block.id, mouseButton)
      end)
    end
  end
end
hookTrackers()
-- the tracker may load after Woogle
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_LOADED")
watcher:RegisterEvent("PLAYER_LOGIN")
watcher:SetScript("OnEvent", function()
  hookTrackers()
  if hookedTrackers.QuestObjectiveTracker then watcher:UnregisterAllEvents() end
end)
