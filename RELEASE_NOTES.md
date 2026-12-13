Everything new since 0.13.0: Woogle is now a search engine for all of WoW: Forever. Four new ways in (All search, Objects, Spells, Factions), filters on every list, a quest graph, themes, and much more of Forever's own content.

**Search everything (new)**

- The **All** button (or `/woogle <text>`) searches items, quests, NPCs, spells, objects, zones, factions and your lists at once: the best matches first, then a section per kind with **Show all**. Back returns to the results.
- **I'm Feeling Lucky** (or `/woogle lucky <text>`) opens the top result straight away.

**Objects and Spells (new views)**

- **Objects**: every chest, container, herb, mining vein and quest object, by kind and nearest first, with what it contains (and your own rates), where it spawns and its quests. `/woogle object [name]`.
- **Spells**: every trainer spell and profession recipe, by class or profession in learning order, with the trainers who teach it (cost, distance), what a recipe makes and needs, and the quests that teach it. `/woogle spell [name]`.
- Items, NPCs, objects, quests and recipes new in Forever are marked **New**; Season of Discovery recipes, and the items only they make, **SoD**. **Hide SoD** leaves those out.

**Factions and reputation (new)**

- The **Factions** view (`/woogle rep [faction]`): every faction with your standing, the **mobs** that give reputation per kill (and where it stops counting), the **quests** that reward it, and its **rewards**: every item a standing lets you buy or use, from Friendly to Exalted, with the vendor and price, the ones you can already get ticked.
- Mob tooltips show what a kill gives ("+5 Timbermaw Hold, up to Honored").
- Many of Forever's own factions only gate their rewards at the vendor, so no open data had them. Woogle now includes AllTheThings' Forever vendor data (MIT licensed, with thanks): Barkskin Burrow's quartermaster and her rewards, for example, with costs such as "15 Deadwood Tribal Beads". Woogle also records the "Requires ... - Honored" line from vendor tooltips you see, for anything still missing.
- Sold by shows costs in items and currencies (badges, tickets, beads), not just gold.
- An item's page says which standing it needs.

**Items**

- **Filters**: slot or weapon type (Neck, Two-handed, Wands, Daggers...), armor type, how to get it (dropped, world drop, vendor, quest, crafted, chests and nodes, fished, containers, disenchanting), minimum quality, **My level** and **My class**. Pick a slot or a source with nothing typed to list every such item, highest level first: every wand you can buy and use right now, say. **Clear** turns them off.
- **Everyday mobs first**: a rare or a named mob with one or two spawn points no longer tops Dropped by and tooltips with its 100%; it sorts as a tenth of its chance, and one-spawn mobs say so. An option turns it off.
- A recipe's tooltip in Created By says where to get the recipe itself (vendors, drops, quests).

**Quests**

- **Graph** (the button by a quest's name): every quest linked to it in one browsable graph, with what you have done, what is in your log and what is still locked. Drag, zoom, hover, filter by faction and class, hide completed.
- **My quest log** can be grouped by the game's headers, by turn-in zone or by objective zone.
- All quests have a **kind**: **My class quests** (demons, forms, class weapons...), dungeon, raid, group, repeatable; with nothing typed, every quest of that kind for your faction, lowest level first.
- Click a quest's header to pin the whole quest on the map: start, objectives (and the best source of items it asks for) and turn-in.
- Alliance-only and Horde-only quests carry a blue **A** or red **H** in every quest list.

**NPCs**

- Pick **Trainers** by class or profession (Tailoring trainers, Mage trainers...), **Elites**, **Rares** or **Mobs at my level**, nearest first; **Hide other faction**.
- About 100 trainers new in Forever (Shen'dar Village and others) now count as trainers; their Trains tab links to their class's or profession's spells.
- An NPC's Quests tab lists the quests that have you kill it.

**Zones**

- **Subzones** (Goldshire, The Crossroads, Northshire Valley...) are pages of their own, with the quests, mobs, NPCs and nodes inside them, and come up in searches.

**Lists**

- Lists hold objects and spells too.
- **Track while playing**: a small movable frame shows your tracked lists as you play (item counts, quest status, distances, learned spells).
- **Show on map** pins everything a list needs at once.
- **Share...** turns a list into text a friend can **Import**.

**My Loot**

- **Min** hides sources with too few corpses to trust (5 to 50).

**Look and feel**

- **Themes**: Classic, Dark, Alliance, Horde, Arcane, or a custom one with your own colours; the font, its size and how see-through the window is; the game's controls or flat ones in the theme's colours.
- Map pins sit above quest markers, ripple when they appear, and subzones get a star.
- `/woogle help` lists every command, one per line.
- `/woogle mem` shows Woogle's memory use; its caches are emptied a minute after you close the window.

**Sharing with other players (beta)**

- Vendor visits now share the reputation an item needs. Players on this version fetch each other's data once more after updating; older versions keep working alongside.
- Sharing is still new and may be unstable. If you run into problems, turn off **Share my recorded data** and **Use other players' data** in the options.

**Fixes**

- My Loot's and the NPC list's counts no longer run under the buttons beside them.

Data: WoW: Forever client build 1.60.1.71346, CMaNGOS classic-db, QuestieDB's latest Forever corrections (13 Dec: 16 more Forever quests, more NPCs and objects, corrected quest rewards), and AllTheThings 5.5.5's Forever vendor data.
