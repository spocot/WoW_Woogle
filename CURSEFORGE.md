# CurseForge project text

Paste these into the project form. The description is Markdown.

## Summary (one sentence)

Search any item, quest, mob or vendor: who drops it, who sells it, where to find them, and what you have looted yourself.

## Description

**Woogle** is a search window for WoW: Forever. Type an item, quest, mob or vendor and see where it comes from and where to go.

### Items

Search by name, any part of a word (`thick clam` finds *Thick-shelled Clam*), an item link or an id. Each item has tabs for every way to get it:

- **Dropped by**: every mob with its drop chance, level and zone. Mobs you can farm come first, and the zone filter, name filter and "Hide friendly" narrow the list.
- **Contained in**, **Skinned**, **Pickpocket**: chests, herbs, ore, skinning and pickpocket sources.
- **Sold by**: every vendor with price, limited stock and restock time, plus any reputation or quest requirement. Vendors of your faction and in your current zone come first.
- **Created By** and **Used In**: the recipes that make the item and the recipes it is a reagent for, with profession and skill level.
- **Quests**: quests the item starts, is needed for, or is a reward of.

Click a mob, object or vendor to pin it on the world map. Item tooltips also show the top drop sources and vendors.

### Quests

Search quests by name or id. Each quest shows its level, required level, side, zone and text, and lays everything else out in one grid:

- **Objectives**: mobs to kill, objects to use and items to collect (click to pin or look up).
- **Givers**: who starts and who ends the quest.
- **Rewards**: items, choices, money and reputation.
- **Chain**: every step of the quest's chain in order, with level and required level, your step highlighted ("2nd of 7") and side quests indented. Quests outside a chain show what comes before and after them.

Quests you have completed get a check mark and quests in your log a waiting mark. Quests added in WoW: Forever are marked **New**.

### My Loot

Woogle records what you loot, from which mob or node, and where. The My Loot view lists every mob, node and vendor you have met. You see the items you got from each, how often, and your own drop rate. After 10 corpses your own rate replaces the Classic one. Visiting a vendor records its stock and prices, including mobs, items and vendors that are new in Forever. Reputation discounts are recognised, so lists show the base price and tooltips show what you paid.

### Commands

- `/woogle` (or `/woo`): open or close the window
- `/woogle <item>`: open the window on an item
- `/woogle quest <name or id>`: open a quest
- `/woogle loot [mob]`: open My Loot
- `/woogle chat <item>` and `/woogle chat quest <name>`: print to chat
- `/woogle recorder [on|off]`: loot and vendor recorder status
- `/woogle minimap`: hide or show the minimap button

The minimap button opens Woogle (left-click) or My Loot (right-click) and can be dragged around the minimap. Woogle is also in the addon compartment.

### Data sources

Drop rates, vendors and Classic quest data come from [CMaNGOS classic-db](https://github.com/cmangos/classic-db) (GPLv3). Forever spawns, quests and NPCs come from [QuestieDB](https://github.com/Questie/QuestieDB). Item, map and recipe data comes from the WoW: Forever client via [wago.tools](https://wago.tools). Drop chances are Classic server data and may differ in Forever. Your own recorded rates show in blue.

Woogle is free software under the GNU GPL v3.

## First file changelog

First public release:

- Item search with Dropped by, Contained in, Skinned, Pickpocket, Sold by, Created By, Used In and Quests tabs
- Quest search with objectives, givers, chain (with step numbers), full chain and rewards
- My Loot: your own loot and vendor records, with your own drop rates
- Map pins for mobs, objects and vendors; drop and vendor lines in item tooltips
