# CurseForge project text

Paste these into the project form. The description is Markdown.

## Summary (one sentence)

A search engine for WoW: Forever: any item, quest, NPC, spell, object, zone or faction, who drops or sells it, where to find it, and what you have looted yourself.

## Description

**Woogle** is a search engine for WoW: Forever. Type an item, quest, NPC, spell, object, zone or faction and see where it comes from, what it is for and where to go.

### Search everything

The **All** button (or `/woogle <text>`) is one search box across everything: items, quests, NPCs, spells, objects, zones, factions and your lists. The top results come first, mixed across kinds (exact names lead), then a section per kind with **Show all** to open that view on the same search. Click a result to open it in its own view; Back brings you back to the results. **I'm Feeling Lucky** (or `/woogle lucky <text>`) opens the top result straight away.

### Finding your way

The first time you log in with Woogle, a short setup shows what it does, lets you pick the main options (tooltips, recording, the window) and lists the commands; `/woogle welcome` opens it again. After an update, a small popup says what's new (you can turn it off), and the window's **What's new** page has every version's changes (`/woogle news`).

Ctrl-click an item in Woogle to try it on in the dressing room, as in your bags; Shift-click links it in chat.

The icons down the left edge switch between the views (hover one for its name): All, Items, Quests, NPCs, Zones, Objects, Spells, Factions and Events, then your own My Data and Lists, and at the bottom What's new and Options. Every view has a **Filters** button over its results. Each filter you turn on shows as a small tag: click a tag to take that filter off, or **Clear** for all of them. Filters combine (rares, in your zone, at your level), and Woogle remembers them. A view with nothing selected lists what you looked up last.

### Items

Search by name, any part of a word (`thick clam` finds *Thick-shelled Clam*), an item link or an id. **Filters** narrow it to a **slot** or **weapon type** (Neck, Two-handed, Wands, Daggers...) or a **kind of item** (potions, food, cloth, herbs, recipes of a profession, mounts, quest items...), an **armor type** (cloth to plate), a **source** (dropped by mobs, world drop, sold by a vendor, quest reward, crafted, chests and nodes, fished, in a container, disenchanting), a **minimum quality** (uncommon, rare or epic and better), a **level** (what you can use now, only your last 10 levels, or the next 5 or 10 to plan an upgrade) and **My class** (weapons your class can learn, armor it can wear, no other class's items). Pick a slot or a source without typing a name to list every item of it with a known source, highest required level first: every wand you can buy and use right now, say. Each item has tabs for every way to get it:

- **Dropped by**: every mob with its drop chance, level and zone, with nothing left out. Mobs you can farm come first: everyday mobs lead, and a rare or a named mob with only one or two spawn points sorts as if its chance were a tenth (a 100% named mob comes after everyday mobs at 10% or more; tooltips do the same, and the option **Everyday mobs first** turns it off). The zone filter, name filter and "Hide friendly" narrow the list.
- **World drop**: for random greens and blues from loot tables that hundreds of mobs share, every one of those mobs with its chance. Sort by distance for the nearest one. Your kills of all those mobs count together: once there are enough, Woogle compares how often the item came with how often Classic data expects, and adjusts every chance (with other players' kills too when you share).
- **Contained in**, **Skinned**, **Pickpocket**: chests, herbs, ore, skinning and pickpocket sources.
- **Fished**: the zones and subzones where it is fished, with chances. Click one to open its map.
- **Found in** and **Contents**: which clams, lockboxes and sacks hold an item, and what opening a container gives (with stack sizes).
- **Disenchants** and **Disenchanted from**: the enchanting materials an item gives, and which groups of items give a material.
- **Set**: for a piece of an item set, every piece with where it comes from and whether you have it (bags, bank or worn), and the set bonuses, in green once you have enough pieces.
- **Sold by**: every vendor with price (gold, or items and currencies such as badges and tickets), distance, limited stock and restock time, plus any reputation, quest or world event requirement. The nearest vendors of your faction come first.
- **Created By** and **Used In**: the recipes that make the item and the recipes it is a reagent for, with profession and skill level. A recipe's tooltip says where to get the recipe item itself (vendors, with limited stock marked, the most likely drops, quests).
- **Quests**: quests the item starts, is needed for, or is a reward of.

Items, NPCs, objects, quests and recipes that are not in Classic are marked **New** wherever they are listed; Season of Discovery recipes, and items only they make, are marked **SoD** (they are in the client's data, but most are not in Forever). **Hide SoD**, a filter in Items and Spells (and on Created By; one setting), leaves them out.

Click a mob or vendor to open it in the NPCs view and an object in the Objects view (right-click either and pick **Show on map** to pin it on the world map); the Dist column shows how far away the nearest one is. Woogle's map pins sit above quest markers and other addons' icons, each a coloured ring on a dark disc, and ripple for a moment when they appear so they are easy to spot. Items, mobs, vendors and quests that exist only during a world event (Hallow's End, the Darkmoon Faire, invasions) are labelled with it. Item tooltips also show the top drop sources and vendors, or where an item is fished or found.

### Quests

Search quests by name or id, or tick **In my quest log**: your log grouped like the game's, or by the zone where each quest is turned in or where its objectives are, searchable on its own and filtered by zone and status (ready to turn in, in progress). Unticked, every quest can be narrowed to a **kind**: **My class quests** (the quests only some classes may do, yours among them: demons, forms, class weapons), dungeon, raid, group or repeatable; to what is **Available now** (your faction, race, class, level and reputation, every quest before it done, not in your log: the zone you are in first), to a **reward** (gear your class can use, or a slot such as two-handed weapons), to **reputation** with a faction, to **My zone**, **My level** (quests you can take that are still worth doing, and those whose level isn't known), **New** in Forever; and **Hide completed**. With no name typed, any of them lists every quest that matches for your faction, lowest level first or most experience first. **Only next in chain** (here, and on every quest list: a zone's, an item's, an NPC's) hides quests you have completed and quests whose earlier steps you haven't done, leaving what you can pick up now. Each quest shows its level, required level, side, zone and text, and lays everything else out in one grid:

- **Objectives**: mobs to kill, objects to use and items to collect (click to open or look up; right-click a mob or object for the map).
- **Givers**: who starts and who ends the quest.
- **Rewards**: items, choices, experience (and what you would get at your level), money and reputation.
- **Chain**: every step of the quest's chain in order, with level and required level, your step highlighted ("2nd of 7") and side quests indented. Quests outside a chain show what comes before and after them.

Click the quest's header to pin the whole quest on the map: where it starts, its mobs and objects (and the best source of each item it asks for) and where it is turned in.

**Graph** (the button by the quest's name) shows every quest linked to it instead: prerequisites, chain steps, side quests, breadcrumbs and their own side chains, all in one graph with arrows from each quest to what follows it. Colours show what you have done, what is in your log, what you can pick up and what is still locked; the selected quest is highlighted. Drag to move around, use the mouse wheel to zoom, hover a quest to light up its links (hold Shift for its tooltip, or untick **Tooltip with Shift** to always get it; the key can be changed in the options), click to select it and double-click for its details. Other factions' and classes' quests are left out unless you tick **Both factions** or **All classes**; **Hide completed** leaves out what you have done, with the arrows running on through it.

Quests you have completed get a check mark, quests in your log a grey ?, and quests ready to turn in a yellow ?. Quests added in WoW: Forever are marked **New**, and dungeon, raid, group (elite) and repeatable quests say so after their name (with an asterisk, "Dungeon*", when that was deduced from the quest's zone rather than given by the quest data). Alliance-only and Horde-only quests carry a blue **A** or red **H** wherever quests are listed (an item's, NPC's, object's, spell's or faction's quests, a zone's, the chain, your lists).

### NPCs

Search any NPC by name or by title ("mage trainer"), or open **Filters** to list them nearest first: Vendors, Trainers (all, or one class or profession: Tailoring trainers, Mage trainers...), Quest givers, or a service: Flight masters, Innkeepers, Repairs, Bankers, Auctioneers, Stable masters, Spirit healers or Battlemasters (the nearest repair, say); elites, rares or bosses; in your zone, in dungeons and raids, or in the open world; **My level** (mobs to fight at your level). **My faction** leaves out the other faction's NPCs, and **New** keeps those new in Forever. Each NPC shows its level, creature type (Beast, Humanoid, ...), its services, location, distance, faction and, for open-world mobs, how long it takes to respawn (Classic's times), and tabs for its **abilities** (what it is immune to and the spells it casts; hover one for the game's tooltip), what it **drops**, is **skinned** or **pickpocketed** for, **sells** (with prices and stock), **trains** (every spell with rank, required level and skill, and cost; click one to open it in Spells; for trainers new in WoW: Forever, whose spells aren't known, a link to their class's or profession's spells) and the **quests** it starts, ends or is the objective of (the ones that have you kill it). Click the header to pin it on the map. Click any NPC in another list (a drop source, a vendor, a quest giver) to open it here, or right-click it and pick **Show on map** to pin it instead; click a recipe taught by trainers in Created By to list them, nearest first.

### Zones

Pick a zone, or a dungeon or raid, to see everything in it. The list runs from the lowest level up, with the zone you are in at the top, and can be narrowed to zones, dungeons and raids, or cities and battlegrounds, to a continent, and to those whose level range includes yours. Each zone shows its level range and tabs for its **quests** (where each one starts; completed ones, the other faction's, and later steps of chains you haven't reached can be hidden), **mobs** (with rank and distance), **NPCs** (vendors, trainers, flight masters, quest givers), **gathering** (herbs, veins and chests) **fishing** and **subzones**, plus **drops**: the notable items its mobs drop (Uncommon or better, from this place rather than world drops). Dungeons and raids also list their **bosses** in fight order, each with its loot, and the header says the level to enter and any key needed. Subzones (Goldshire, The Crossroads, Northshire Valley) are pages of their own, with the quests, mobs, NPCs and nodes inside their outline on the map (outlines are approximate), and come up when you search; smaller spots, like a mine or an inn, open the page they lie in. Click a mob or NPC to open it in the NPCs view, and right-click it to show it on the map or put it on a list; click a quest to open it, or a herb, vein or chest to open it in the Objects view. `/woogle zone` opens the zone you are in.

### Objects

Every chest, container, herb, mining vein and quest object in the world, browsable on its own: pick **Containers**, **Herbs**, **Mining veins** or **Quest objects** to list them all, nearest first, or search by name (objects that share a name, like *Battered Chest*, say where each one is). Filter by place (your zone, dungeons and raids, open world), those that **start a quest**, or those new in Forever. Each object shows what it **contains** (with chances, and your own rates from My Data), where it **spawns** (each zone with its number of spawn points and the nearest one's distance; click one to pin them on that zone's map) and the **quests** it starts, ends or is used in. Click the header to pin it on the map, or right-click it for your loot from it in My Data. A herb, vein or chest in any other list (an item's Contained in, a zone's gathering, a quest's objectives) opens here. `/woogle object [name]` opens it.

### Spells

Every spell trainers teach and every profession recipe, searchable by name: pick a class, a profession, riding or pet training to list them all in the order you learn them, and narrow it to what trainers teach (or don't), to what you have **not learned yet** or could **learn now** (your class and level, your professions and skill), or to what is new. Recipes added in WoW: Forever are marked **New**, and Season of Discovery recipes (in the client data, but mostly not in Forever) **SoD**; **Hide SoD** leaves those out. Each spell shows the **trainers** who teach it (with cost, level, zone and distance; click one to open it in NPCs), for a recipe what it **makes**, its **reagents** and the recipe item that teaches it, and the **quests** whose reward teaches it. Hover the header for the game's own tooltip, shift-click it to link the spell. `/woogle spell [name]` opens it.

### Events

Every world event, the ones on now first, then the soonest: when it is on and how long is left (from the game's calendar; events the calendar doesn't show go by Classic's schedule, and say so), and what it brings: its **NPCs**, **quests**, **items** and **objects**, only there while it is on. Filter by on now or within the next 30 days. Click the header for the game's calendar. `/woogle events` opens it.

### Factions

Where to gain reputation: every faction you can gain or lose standing with, and your own standing with each. Filter by how you gain it (killing, quests), by whether it has rewards, and by your standing (not exalted yet, say). Pick one to see the **mobs** that give reputation when you kill them (how much per kill, and the standing where it stops counting; your side's only, nearest or best first) and the **quests** that reward it, and its **rewards**: every item that needs a standing with it (recipes, gear, mounts, tabards), from Friendly to Exalted, with the vendor that sells each and its price, the ones your standing already allows ticked. Many of WoW: Forever's own factions only gate their rewards at the vendor; those come from AllTheThings' data, and anything still missing appears once you (or a player sharing with you) have opened that vendor: Woogle reads "Requires ... - Honored" from the vendor's item tooltips. An item's own page says which standing it needs. Mob tooltips show what a kill gives or costs ("+5 Timbermaw Hold, up to Honored", grey once you are past it), and so does an NPC's page. Click the header for your reputation panel. `/woogle rep [faction]` opens it.

### Lists

Make your own lists of items, quests, NPCs, objects and spells to keep track of: a farming run, mats for a recipe, rares to find, herbs and veins to gather, quests to pick up, spells and recipes to train. Add anything with the **+ List** button by its name, or right-click it in any of Woogle's lists and pick **Add to list**; one thing can be on several lists. The Lists view shows each list's **items** (how many you have, bags and bank, against a goal you can set, and the best mob to farm), **quests** (in your log, available, locked behind earlier steps, or done), **NPCs** and **objects** (where they are, how far) and **spells** (class or profession, level or skill, training cost). Item tooltips say which lists an item is on. Filter your lists by what they hold, those you track and those with something left to do. Right-click a list for **Track while playing**: a small frame you can move anywhere shows your tracked lists while you play, with how many of each item you have, each quest's status, how far each NPC and object is, and which spells you have learned (click an entry to open it in Woogle, right-click it for the map, click a list's name to fold it). **Show on map** pins everything a list needs at once: its NPCs and objects, where each quest starts (or ends, once it is in your log), the best mob for each item and the nearest trainer for each spell. **Share...** turns a list into text to send to a friend, who pastes it into **Import**. Lists are shared by all your characters; what they show is for the one you are playing.

### My Data

Everything Woogle records while you play, in one place: what you **loot**, skin, pickpocket, gather and fish, from what and where; what **vendors** sell and for how much; the **quests** you read, with their rewards, experience, giver and turn-in; and every **NPC** and **item** you come across, with when you first and last did. Open it for an overview of how much there is of each, and click a line to list just that.

Search by name, or filter by type, by time (last hour to last 30 days), by how often you got something (5 to 50: hides rates too thin to trust), to your zone, or to what you discovered that Woogle's own data doesn't have. Newest first, or most looted, or by name. A mob, chest or fishing zone shows what you got from it, how often, and your own drop rate: after 10 corpses it replaces the Classic one everywhere in Woogle. An item shows every place you got it, with your rate at each, the vendors you saw selling it and the quests that gave it. A quest shows what its window showed you. Right-click anything to open its full page in Woogle, to put it on a list, or to **forget** it.

Visiting a vendor records its stock, prices and the reputation each item needs; reputation discounts are recognised, so lists show the base price and tooltips what you paid. Reading a quest at its giver records its rewards and experience, for the many Forever quests whose rewards no open data has; quests Woogle had never heard of can be looked up from then on.

### Sending your data in

Woogle's own data source grows from what players record. `/woogle export` copies your recordings (drops, vendors, quests, new NPCs and items) into the **Woogle Export** addon that comes with Woogle; after a `/reload` or logging out, send the file `WTF\Account\<your account>\SavedVariables\Woogle_Export.lua`. It holds no character names, times, lists or settings. Once two players agree, their data takes over from the other sources (quest rewards, what a vendor sells); drop rates add up everyone's corpses and replace Classic's from 100 corpses. Below that, players' data fills gaps. Export again later to send an update: it replaces your earlier one.

### Sharing with other players (beta)

> **Beta:** sharing is new and may be unstable. If you run into problems (errors, lag, odd drop rates), turning off **Share my recorded data** and **Use other players' data** in the options is recommended.

Woogle players in your guild or group can pool what their loot recorders learned, over hidden addon messages. Turn on **Share my recorded data** (off by default) to send yours to players who ask; with **Use other players' data** (on by default), drop rates, fishing rates, vendor prices and Forever-new mobs and items from players who share fill in where your own loot is too thin. Pooled rates show in **teal** and say how many players and corpses back them; your own rates (blue) always win once you have enough. Data is accepted only from the player who recorded it and only when Woogle asked for it, and you can share anonymously or forget any player's data (`/woogle sync`). Woogle also tells you once a session when a guild or group member has a newer version.

### Options

The gear icon in Woogle's window, or Options > AddOns > Woogle (`/woogle options`); both show the same options:

- **Item tooltips**: turn Woogle's lines on or off, show them only while holding Shift, Ctrl or Alt, and choose what they include: drop sources and vendors (and how many of each, everyday mobs first or not), vendors while a merchant is open, where an item is fished or found, world events, and which of your lists an item is on; on mob tooltips, the reputation a kill gives, and what a mob is immune to (stun, fear, fire, ...) and when a rare comes back.
- **Appearance: theme**: a theme (Classic, Dark, Alliance, Horde, Arcane) or **Custom**: start it from any theme and change its colours (background, panels, lines and tags, border, accent, text, flat buttons), background pattern and border (silver or gold frame, thin, or none). **Appearance: any theme**: the look of the controls (the game's, or flat in the theme's colours: buttons, search boxes, checkboxes, the dropdown, scroll bars and highlights), the font, the font size and how see-through the window's background is.
- **Window**: the minimap button, which view the window opens on, the What's new popup after updates, the setup again, window scale, closing with Escape, the list tracker, the key for click to look up (Alt, Ctrl, Shift or off), the key for quest tooltips in the quest graph, and a reset for its size and position.
- **Loot recorder**: record loot, fishing and vendor visits, and how many corpses you need to loot before your own drop rates replace the Classic ones.
- **Sharing with other players**: share your data, use others', guild and group channels, players needed for a pooled rate, sharing anonymously, the version notice, and forgetting other players' data.

### Commands

- `/woogle` (or `/woo`): open or close the window
- `/woogle help`: every command, one per line
- `/woogle <text>`: search everything (the All page); an item, quest or spell link opens it directly
- `/woogle lucky <text>`: open the top result
- `/woogle item <item>`: open the Items view on an item
- `/woogle quest <name or id>`: open a quest
- `/woogle npc <name or title>`: open the NPCs view
- `/woogle zone [name]`: open the Zones view (without a name: the zone you are in)
- `/woogle object [name]`: open the Objects view (chests, containers, herbs, veins, quest objects)
- `/woogle spell [name]`: open the Spells view (trainer spells and recipes)
- `/woogle rep [faction]`: open the Factions view (where to gain reputation)
- `/woogle events [name]`: open the Events view (what's on now and next)
- `/woogle data [name]` (or `/woogle loot`): open My Data, on one thing you recorded if you name it
- `/woogle lists`: open your lists; `/woogle add <link>`: put an item, quest or spell on your active list
- `/woogle tracker`: show or hide the list tracker
- `/woogle chat <item>` and `/woogle chat quest <name>`: print to chat
- `/woogle recorder [on|off]`: loot and vendor recorder status
- `/woogle stats`: what the bundled data holds (items, sources, NPCs, objects)
- `/woogle minimap`: hide or show the minimap button
- `/woogle reset`: put the window back to its default size and position
- `/woogle options`: open Woogle's options
- `/woogle sync`: what other players shared with you; `/woogle sync forget <name>` removes one
- `/woogle export`: copy your recordings into the Woogle Export addon's file, to send in
- `/woogle news`: what changed in each version; `/woogle welcome`: the first-time setup again
- `/woogle mem`: how much memory Woogle uses and what it has cached (`/woogle mem full` clears out leftovers first, for the real figure); `/woogle mem clear` also frees the data it has loaded, never your recorded data (closing the window does that by itself after a few minutes)

**Alt-click to look up:** Alt-click an item in your bags, bank, character sheet, loot window or at a merchant, an item or quest link in chat, or a quest in your quest log or objective tracker, and Woogle opens on it. The key can be changed in the options.

The minimap button opens Woogle (left-click) or Woogle's options (right-click) and can be dragged around the minimap. Woogle is also in the addon compartment, with the same clicks.

### Data sources

Drop, fishing, container and disenchanting rates, vendors, trainers, reputation per kill, world events and Classic quest data come from [CMaNGOS classic-db](https://github.com/cmangos/classic-db) (GPLv3). Forever spawns, quests and NPCs, and who drops, sells or rewards Forever items, come from [QuestieDB](https://github.com/Questie/QuestieDB). Item, map, subzone, recipe, dungeon boss and item set data comes from the WoW: Forever client via [wago.tools](https://wago.tools). Forever vendors, item costs, reputation requirements, quest rewards and items the open data lacks come from [AllTheThings](https://github.com/ATTWoWAddon/AllTheThings) (MIT). What Woogle players recorded and sent in (`/woogle export`) fills gaps and, once confirmed, takes over: quest rewards, what vendors sell, and drop rates from 100 corpses. Other drop chances are Classic server data and may differ in Forever; Forever sources with no known chance show "?" until you (or players sharing with you) loot them. Your own recorded rates show in blue.

Woogle is free software under the GNU GPL v3.

## First file changelog

First public release:

- Item search with Dropped by, Contained in, Skinned, Pickpocket, Sold by, Created By, Used In and Quests tabs
- Quest search with objectives, givers, chain (with step numbers), full chain and rewards
- My Data: your own loot, vendors, quests, items and NPCs, with your own drop rates
- Map pins for mobs, objects and vendors; drop and vendor lines in item tooltips
