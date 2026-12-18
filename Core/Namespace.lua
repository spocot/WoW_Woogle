-- Loads first. The generated Data/*.lua files fill these tables.
local ADDON, ns = ...

WoogleData = WoogleData or {}
WoogleData.items = WoogleData.items or {}         -- [itemId] = {name, quality, class, subclass, ilvl, reqLvl, drops, objs, skin, pick, usedIn, createdBy}
-- Item fields 16-28 (rare: vendors ... classes, listed below) are not in the rows but one table per
-- field: WoogleData.itemX[n][itemId] (a row reserves a slot for every field up to its last one)
WoogleData.itemX = WoogleData.itemX or {}
for n = 16, 28 do WoogleData.itemX[n] = WoogleData.itemX[n] or {} end
WoogleData.recipes = WoogleData.recipes or {}     -- [spellId] = {name, skillLine, learnAt, yellow, grey, createdItem, createdCount, reagents, teachItem, origin(0 Classic,1 SoD,2 Forever)}
WoogleData.professions = WoogleData.professions or {} -- [skillLineId] = name
WoogleData.npcs = WoogleData.npcs or {}           -- [npcId]  = {name, minLvl, maxLvl, rank, spawns, zoneUiMap, subName, flags(1 friendly A, 2 friendly H, 4 NPC function; services: 8 flight master, 16 innkeeper, 32 repairs, 64 banker, 128 auctioneer, 256 stable master, 512 spirit healer, 1024 battlemaster)}
WoogleData.objects = WoogleData.objects or {}     -- [objId]  = {name, spawns}
WoogleData.mobDetails = WoogleData.mobDetails or {} -- [npcId] = "type;mechanicImmuneMask;schoolImmuneMask;respawnMin;respawnMax;spellId,..." (Classic's)
WoogleData.mobSpells = WoogleData.mobSpells or {} -- [spellId] = name (the spells mobs cast)
WoogleData.itemSets = WoogleData.itemSets or {} -- [setId] = {name, "itemId;...", {"[~]count:spellId:bonus text", ...}} (~: ask the game for the text)
WoogleData.instances = WoogleData.instances or {} -- [areaId] = {name, parentUiMap, entrances, bosses ("npcId;...;=Name"), entry ("l:level;i:item;q:quest;o:shortcut quest")}
WoogleData.uiMapNames = WoogleData.uiMapNames or {} -- [uiMapId] = name
-- [questId] = {name, level, reqLevel, side(0 any,1 A,2 H), classes, zoneName, zoneUiMap, starts, ends, objectives,
--              objectiveText, pre, preAll, next, rewards("i|c|r:id:count", r = QuestieDB, count unknown), money, rep, origin(0 Classic,1 changed,2 Forever), flags(1 repeatable,2 dungeon,4 raid,8 group,16 kind from zone),
--              sourceItem, skill, breadcrumbFor, spell}
WoogleData.quests = WoogleData.quests or {}
WoogleData.factions = WoogleData.factions or {}     -- [factionId] = name
WoogleData.repRewards = WoogleData.repRewards or {} -- [factionId] = "itemId:standing;..." items needing that standing (0 Hated .. 7 Exalted)
WoogleData.vendorConds = WoogleData.vendorConds or {} -- [conditionId] = requirement text for a vendor item
WoogleData.questXP = WoogleData.questXP or {}         -- [questId] = experience (Classic, full amount)
WoogleData.questLimits = WoogleData.questLimits or {} -- [questId] = "r:races;x:questIds;m:faction:points;M:faction:points;l:maxLevel;s:spell" (who can take it)
WoogleData.vendorByNpc = WoogleData.vendorByNpc or {} -- [itemId] = "npc|copper|cost|factionId-rank;..." per vendor, for items whose vendors differ
WoogleData.vendorCosts = WoogleData.vendorCosts or {} -- [itemId] = "i:itemId:n,c:currencyId:n" cost besides gold (AllTheThings)
-- items gain fields 13 rewardedBy, 14 neededFor, 15 startsQuest; npcs 9 startsQuests, 10 endsQuests;
-- objects 3 startsQuests, 4 endsQuests (all "id;id;...")
-- items 16 soldBy "npc[:maxcount:restockSeconds][~conditionId];...", 17 buy price (copper), 18 vendor stack size
-- items 19 fished "areaId:chance[q];...", 20 foundIn (containers) and 21 contents "itemId:chance[q][xmin[-max]];...",
--       22 disenchantId (-> disenchant), 23 disenchantedFrom "disenchantId:chance[xmin[-max]];...", 24 eventId
-- npcs 11 and objects 5 eventId (every spawn belongs to that world event); quests 24 eventId
-- npcs 12 trainer list id (-> trainerLists), 13 trainer kind: "c<classId>" | "t<skillLine>" | "m" (mounts) | "p" (pet skills) | "x"
--      (13 without 12: a trainer whose spells aren't known, mostly new in Forever)
WoogleData.trainerLists = WoogleData.trainerLists or {} -- [listId] = "spellId:cost:reqLevel[:skillLine:skillValue];..."
WoogleData.spellNames = WoogleData.spellNames or {}     -- [spellId] = {name, rank} (spells trainers teach)
WoogleData.eventTimes = WoogleData.eventTimes or {} -- [eventId] = "holiday;firstStart;everyMinutes;lengthMinutes" (Classic's schedule; holiday: the calendar's id)
WoogleData.events = WoogleData.events or {}         -- [eventId] = name
WoogleData.areas = WoogleData.areas or {}           -- [areaId] = {name, zoneName, uiMap} (fishing areas)
WoogleData.subzones = WoogleData.subzones or {}     -- [areaId] = {name, uiMap, "x1,y1,x2,y2;..." (outline, map %), targetArea}
WoogleData.disenchant = WoogleData.disenchant or {} -- [disenchantId] = {description, "itemId:chance[xmin[-max]];..."}
-- Loot pools: shared loot tables many mobs roll on (world drops), stored once instead of on every mob.
-- [poolId] = {label, minMobLevel, maxMobLevel, "itemId:chance[q][xmin[-max]];...", "npcId:gate[xRolls][q];..."}
-- (chance per roll and gate in percent; a mob's chance = gate * (1 - (1 - chance)^rolls)).
-- items 25 pools "poolId:chance[q];..." (the pools an item is in; item field 7 drops leaves pools out)
-- npcs 15 kill reputation "factionId:value:maxStanding[:a|h];..." (maxStanding 0 Hated .. 7 Exalted)
-- items 26, npcs 14, objects 6 origin: 2 new in WoW: Forever (not in Classic), 1 Season of Discovery (items
-- only: made or taught only by SoD recipes), nil Classic
-- items 27 equip slot (InventoryType), 28 classes allowed (a bit per class id; nil: any class)
WoogleData.pools = WoogleData.pools or {}

ns.name = ADDON
ns.data = WoogleData
_G.Woogle = ns
