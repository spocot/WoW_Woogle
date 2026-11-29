-- Loads first. The generated Data/*.lua files fill these tables.
local ADDON, ns = ...

WoogleData = WoogleData or {}
WoogleData.items = WoogleData.items or {}         -- [itemId] = {name, quality, class, subclass, ilvl, reqLvl, drops, objs, skin, pick, usedIn, createdBy}
WoogleData.recipes = WoogleData.recipes or {}     -- [spellId] = {name, skillLine, learnAt, yellow, grey, createdItem, createdCount, reagents, teachItem, origin(0 Classic,1 SoD,2 Forever)}
WoogleData.professions = WoogleData.professions or {} -- [skillLineId] = name
WoogleData.npcs = WoogleData.npcs or {}           -- [npcId]  = {name, minLvl, maxLvl, rank, spawns, zoneUiMap, subName}
WoogleData.objects = WoogleData.objects or {}     -- [objId]  = {name, spawns}
WoogleData.instances = WoogleData.instances or {} -- [areaId] = {name, parentUiMap, entrances}
WoogleData.uiMapNames = WoogleData.uiMapNames or {} -- [uiMapId] = name
-- [questId] = {name, level, reqLevel, side(0 any,1 A,2 H), classes, zoneName, zoneUiMap, starts, ends, objectives,
--              objectiveText, pre, preAll, next, rewards, money, rep, origin(0 Classic,1 changed,2 Forever), flags,
--              sourceItem, skill, breadcrumbFor, spell}
WoogleData.quests = WoogleData.quests or {}
WoogleData.factions = WoogleData.factions or {}     -- [factionId] = name
WoogleData.vendorConds = WoogleData.vendorConds or {} -- [conditionId] = requirement text for a vendor item
-- items gain fields 13 rewardedBy, 14 neededFor, 15 startsQuest; npcs 9 startsQuests, 10 endsQuests;
-- objects 3 startsQuests, 4 endsQuests (all "id;id;...")
-- items 16 soldBy "npc[:maxcount:restockSeconds][~conditionId];...", 17 buy price (copper), 18 vendor stack size

ns.name = ADDON
ns.data = WoogleData
_G.Woogle = ns
