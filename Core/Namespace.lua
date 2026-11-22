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

ns.name = ADDON
ns.data = WoogleData
_G.Woogle = ns
