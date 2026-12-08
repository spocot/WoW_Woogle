Everything new since 0.12.0. If you tested the betas, what is new since beta4 is Lists, click to look up, Only next in chain, the NPC row clicks, the moved My Loot button and a data refresh.

**Lists (new)**

- Make any number of lists of items, quests and NPCs to keep track of: a farming run, mats for a recipe, rares to find, quests to pick up. Lists are shared by all your characters.
- Add anything with the **+ List** button by its name, or right-click it in any of Woogle's lists and pick **Add to list**. One thing can be on several lists.
- The Lists view (top right) shows each list's items (how many you have, bags and bank, and the best place to get more), quests (Turn in, In log, Available, Locked or Done) and NPCs (zone and distance).
- Give an item a goal ("14/20", green once you have enough), and see which of your lists an item is on in its tooltip.
- `/woogle add <link, id or name>` adds to your active list; `/woogle lists` opens the view.

**Click to look up (new)**

- Alt-click an item (bags, bank, character sheet, loot, merchant, chat links) or a quest (quest log, objective tracker, chat links) to open it in Woogle. The key can be changed in the options; Alt is recommended, as the game uses Shift and Ctrl for its own clicks.

**Zones view (new)**

- Zones, dungeons and raids by level, with the zone you are in at the top. Each shows its quests (where each starts), mobs (rank and distance), NPCs (vendors, trainers, flight masters, quest givers), gathering (herbs, veins, chests) and fishing. `/woogle zone [name]` opens it.

**NPCs view and trainers (new)**

- Search any NPC by name or title, or list Vendors, Trainers, Quest givers or Rares & elites nearest first.
- Each NPC shows what it drops, is skinned or pickpocketed for, sells, trains, and the quests it starts and ends.
- Click an NPC in any list (a drop source, a vendor, a quest giver, a zone's mobs) to open it here; right-click it for **Show on map** and **Add to list**. Click a recipe in Created By to list the trainers who teach it.

**Quests**

- **My quest log** in the Quests view: the sidebar can show just your quest log, grouped like the game's, searchable and filtered by zone and status.
- **Only next in chain** hides later steps of quest chains you can't pick up yet (in a zone's quests, in your lists and in quest searches). **Hide completed** and **Hide other faction** work alongside it.
- Dungeon, raid, group (elite) and repeatable quests say so after their name. Quests in your log have a grey "?" so they no longer look ready to turn in.
- Forever-new quests list their reward items.

**More of WoW: Forever**

- Woogle reads QuestieDB's Forever data: who drops, sells or rewards an item in Forever. About 17,700 drop sources, 1,000 object sources and 3,350 vendor listings with Forever-new mobs, objects or items; items with any known source went from 8,178 to 9,870.
- Open data has no drop chance for these sources, so they show "?" and sort last. Your own loot gives them a rate from the first corpse.

**Items and sources**

- **Fished** (zones with chances; your own catches are recorded), **Found in** and **Contents** (clams, lockboxes, sacks), **Disenchants** and **Disenchanted from**.
- **World drop** tab: random greens and blues that many mobs share, with every mob and its chance. Your kills of all those mobs together adjust the chances once there are enough.
- Nothing is left out of source lists any more: Dropped by lists every mob, so the nearest is really the nearest. Very small chances show as "0.004%".
- Dropped by and Sold by can sort by distance. World event items, vendors and NPCs are labelled.
- My Loot is a search with filters by type and time, and links both ways with the NPCs view. Its button is now at the top right, next to Lists.

**Sharing with other players (beta)**

- Players in your guild or group can pool what their loot recorders learned over hidden addon messages: drop, skinning, pickpocket and fishing rates, vendor stock and prices, and Forever-new mobs and items. Pooled rates show in teal; your own rate (blue) wins once you have looted enough.
- **Share my recorded data** is off by default. You can share anonymously and forget any player's data (`/woogle sync`).
- Sharing is new and may be unstable. If you run into problems (errors, lag, odd drop rates), turn off **Share my recorded data** and **Use other players' data** in the options.

**Options (new)**

- Options > AddOns > Woogle (or `/woogle options`): what item tooltips show, window settings, click to look up, the loot recorder and sharing.

**Fixes**

- The window can no longer be resized bigger than the screen. `/woogle reset` and an options button restore its size and position.
- NPCs you recorded are searchable without a `/reload`.

Data: WoW: Forever client build 1.60.1.71309, CMaNGOS classic-db, and QuestieDB's latest Forever corrections (7 Dec).
