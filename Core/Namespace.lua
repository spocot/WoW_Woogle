-- Loads first. The generated Data/*.lua files fill these tables.
local ADDON, ns = ...

DropperData = DropperData or {}
DropperData.items = DropperData.items or {}         -- [itemId] = {name, quality, class, subclass, ilvl, reqLvl, drops, objs, skin, pick}
DropperData.npcs = DropperData.npcs or {}           -- [npcId]  = {name, minLvl, maxLvl, rank, spawns, zoneUiMap, subName}
DropperData.objects = DropperData.objects or {}     -- [objId]  = {name, spawns}
DropperData.instances = DropperData.instances or {} -- [areaId] = {name, parentUiMap, entrances}
DropperData.uiMapNames = DropperData.uiMapNames or {} -- [uiMapId] = name

ns.name = ADDON
ns.data = DropperData
_G.Dropper = ns
