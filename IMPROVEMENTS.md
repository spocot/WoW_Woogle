# Improvement ideas

A backlog of features, lookups and data Woogle could add. Brainstormed 2026-12-01, after 0.12.0;
the Filtering (25-46), Memory (47-54) and More to look up (55-62) sections added 2026-12-12, Data quality (63-64) on 2026-12-13.
Only what is still open is here; what has been built is in `FEATURES.md` (idea numbers are kept,
so gaps in the numbering are done ideas: 1-7, 9, 12, 16, 17, 23, 25, 26, 34, 36, 39, 43, 47, 48, 58, 60).

Effort: **S** = a few hours, **M** = about one session, **L** = several sessions.

## Suggested order of implementation

Every open idea, in the order to build them (2026-12-12). The reasoning: cheap wins on data
already bundled first; memory work before anything that adds data (each new field or table adds to
the 70-90 MB); then what a player asks most ("what can I do now", "what can I use"); new data
sources after the side tables of 52 are there to hold them; recorder work, big changes and
add-ons last. Within a phase, top to bottom. Move an idea up when players ask for it.

**Phase 1: quick wins** (all S, data already bundled): built 2026-12-12 (`FEATURES.md`).
1. ~~How to get it (25) and Minimum quality (26).~~
2. ~~Trainers by class or profession (36), Kind (34), Friendly to me, level range, rank (39).~~
3. ~~Filters at a glance, the "Clear filters" button on the Items sidebar (46, first part).~~
4. ~~Class quests (60): the Quests sidebar's "My class quests" kind.~~
5. ~~Pin a whole quest (12) and Recipe sources in tooltips (16).~~
6. ~~Minimum corpses (43).~~

**Phase 2: memory groundwork** (measure with `/woogle mem` in game before and after each)
7. Slimmer search indexes (49) and Release indexes when idle (50): the biggest saving, small changes.
8. Sparse item fields in side tables (52): lowers the figure at login, and gives new item data
   (stats, sets) a place that costs only the items that have it.
9. Lighter spawn decoding (51) and Fewer short-lived tables (53).

**Phase 3: what can I do, what can I use**
10. Available to me (11), then Rewards usable by me (33): together, "quests for me with an
    upgrade for me".
11. Record rewards and givers for Forever-new quests (13): the only fix for Forever quests missing
    from all open data; needs in-game testing.
12. Level window (27), Non-gear categories (29), Gives reputation with a faction (35).
13. Spells: not learned yet, learnable now (44).
14. ~~Reputation rewards (58)~~: built 2026-12-12 (`FEATURES.md`).

**Phase 4: new things to look up** (new data, in the side tables of 52)
15. Hunter pets (55).
16. Dungeon and raid loot by boss (57), with Zone guide, the rest (8): the same loot data, per boss
    and per zone.
17. Item sets (56).
18. Mob details (62): creature type, abilities, immunities, respawn times.
19. World event calendar (59).
20. Services (37) and Flight masters (10): "nearest repair", "nearest flight point".
20b. Prices per vendor (63) and Source disagreements (64): before more vendor data arrives.

**Phase 5: gear and professions in depth**
21. Stats (28), then Sort the browse list (31) and Near me (32).
22. Recipes I can learn (30) and Objects: gatherable at my skill (45).
23. Shopping list (14), then What a vendor sells (38).
24. Leveling path (15).

**Phase 6: My Loot and sharing**
25. Zone (40), Contains an item (41), Rate differs from Classic (42).
26. Shared drop rates, the export (21), and Lists, sharing over sync (24).

**Phase 7: big changes and extras**
27. Load rarely used data on demand (54), then Full-text search (61) on top of it.
28. Filters at a glance, the rest (46): filter words in the search box, saved presets.
29. Farm tracker (18), TomTom waypoints (19), Minimap pins (20).
30. Localization (22).

## Data already available

The CMaNGOS classic-db dump that `tools/fetch.mjs` downloads has tables Woogle does not use yet:

| Table | Rows (approx.) | Used for |
| --- | --- | --- |
| `mail_loot_template` | 75 | Items sent by mail (quest/event mail) |
| `creature_template_spells` | 2,350 | Mob abilities (possible mob detail) |

`item_template` also has `startquest`, `Material` and `BagFamily`.
For the ideas in More to look up (55-62): `page_text`, `npc_text`, `gossip_menu` (texts),
`creature_template` `Family` / `CreatureTypeFlags` / immunity masks, `creature`
`spawntimesecsmin` / `spawntimesecsmax`, `item_template` `itemset`, `PageText`, `description`.
Flight paths would come from wago.tools (`TaxiNodes`, `TaxiPath`) for the Forever build.

## Places and NPCs

8. **Zone guide, the rest** (M). The Zones view and subzones are built (`FEATURES.md`). Still
   open: a Drops tab (notable drops and world-drop pools of the zone's mobs), rares, and level
   suggestions (which zones suit your level).
10. **Flight masters** (M). Flight points per zone and the nearest one to a source.

## Quests

11. **Available to me** (M, high value). Quests you can pick up now, filtered by level, faction
    and completed prerequisites, sorted by your zone. Partly there: "Only next in chain" on quest
    lists (`DB.QuestUnlocked`) hides completed quests and ones whose prerequisites you haven't
    done; no level or class check yet.
13. **Record rewards and givers for Forever-new quests** (M). These are missing from all open
    data; the recorder would capture them on QUEST_DETAIL / QUEST_COMPLETE. The only fix for
    the "not in any open data" note.

## Professions

14. **Shopping list** (M). Pick a recipe and get every reagent, intermediates broken down, with
    where to get each, vendor cost, and how many you already have (`GetItemCount`). Could be a
    list (idea 24): a recipe's reagents with goals.
15. **Leveling path** (L). The cheapest recipes to craft from skill X to Y, using the
    yellow/grey skill ranges already in the recipe data.

## Convenience

18. **Farm tracker** (M). Star an item and see a live "3 in 41 kills (7%)" counter while
    farming, plus a tooltip reminder in zones where it drops. Could build on the list tracker
    (`UI/Tracker.lua`).
19. **TomTom waypoints** (S). If TomTom is installed, an arrow to the nearest source. TomTom is
    already in the TOC's `OptionalDeps` but unused.
20. **Minimap pins** (M). Show pinned sources on the minimap as well as the world map.
21. **Shared drop rates, the export** (M). In-game sync is built (`FEATURES.md`). Still open:
    export recorded rates as a text string so a future build can merge many players'
    Forever-specific rates into the bundled data.
22. **Localization** (M). Item, NPC and quest names in other client locales from the
    corresponding wago.tools DB2 columns.
24. **Lists, sharing over sync** (S–M). Lists are built (`FEATURES.md`), with sharing as a text
    string. Still open: sending a list to another player over the sync channel (a new message
    kind: `Sync.PROTO`).

## Filtering

The Items sidebar has slot / weapon type, armor type, source, minimum quality, My level, My
class, Hide SoD and Clear (`ItemFilter` in `UI/Window.lua`, `DB.ItemMatches` / `DB.FilterItems`);
NPCs filter by trainer kind, elites, rares, mobs at your level and hide the other faction; Quests
by kind, class quests included; My Loot by minimum corpses (`FEATURES.md`). Ideas to take
filtering further, per view.

### Items

27. **Level window** (S). Instead of only My level: "up to N levels above me" for the next
    upgrade, or a min-max required level.
28. **Stats** (L, high value). Strength, Agility, Stamina, Intellect, Spirit, armor, weapon speed
    and damage. The Forever client's ItemSparse has the stat columns; a new item field (or a
    separate stats table to keep item rows small). "Agility leather legs for levels 30-40".
29. **Non-gear categories** (S). Consumables (potions, food, elixirs, flasks), reagents, recipes per
    profession, containers, quest items, from item class and subclass (fields 3 and 4). Could
    share the slot dropdown as another submenu.
30. **Recipes I can learn** (M). Recipe items for your professions at or below your skill
    (`GetProfessions` / `GetProfessionInfo`, the recipe's learn-at skill).
31. **Sort the browse list** (M). Required level, item level, name, best drop chance, or distance
    to the nearest source (the list now sorts by required level, item level, quality, name).
32. **Near me** (M). Only items with a source in your current zone (the zones of an item's
    sources, as `DB.QuestZones` gathers them).

### Quests

33. **Rewards usable by me** (M, high value). Quests whose reward passes the item filters
    (`DB.ItemMatches` with your class and level; a choice reward counts if any choice does):
    "quests rewarding a two-hander my class can use". Pairs with Available to me (11).
35. **Gives reputation with a faction** (S). Quests rewarding reputation with a chosen faction
    (the data the Factions view's Quests tab uses).

### NPCs

37. **Services** (M). Flight master, innkeeper, repair, banker, stable master, auctioneer. The
    client's NPC flags say so, but `build.mjs` keeps only "has a function" and the trainer bit;
    keep more bits in NPC field 8 (or a new field). "Nearest repair".
38. **What a vendor sells** (M). Recipes, limited stock, reagents, ammo, food and drink: a scan of
    the vendor's wares (`DB.GetNpcWares`).

### My Loot

40. **Zone** (S). Sources recorded in your zone or a chosen one (recorded positions).
41. **Contains an item** (M). Type an item name to list where you have looted it.
42. **Rate differs from Classic** (M). Sort or filter by how far your rate is from Classic
    data's: surfaces Forever loot changes worth sharing.

### Spells and Objects

44. **Spells: not learned yet, learnable now** (S-M). `IsSpellKnown` / `IsPlayerSpell` for what
    you know; required level and profession skill for what you can learn now.
45. **Objects: gatherable at my skill** (M). Herbs and veins your Herbalism or Mining skill can
    gather. Needs each node's required skill (CMaNGOS `gameobject_template` lock, not extracted
    yet).

### Everywhere

46. **Filters at a glance, the rest** (S-M). The Items sidebar's Clear button is built (its tooltip
    names what is on). Still open:
    - Clear on the other sidebars (NPCs, Quests, My Loot) (S).
    - Filter words in the search box, e.g. `wand lvl:20-30 q:rare src:vendor` (M).
    - Saved presets such as "Gear for me" (My level + My class + Uncommon or better) (M).

## Memory

In game Woogle uses about as much as TSM or Questie (70-90 MB), climbing to 110+ MB after a
long session with heavy use. Estimates from the data files and the code (2026-12-12, not
measured in game; Lua 5.1, 64-bit):

- Bundled data, loaded at login: about 26 MB. Items about 14 MB, NPCs about 5.6 MB. About 6 MB
  is empty fields inside rows (a row reserves 16 bytes for every field up to its last one; most
  items fill only a few of their 28). Item fields 27-28 (slot, class mask) made 14,545 rows
  longer: about 1.8 MB.
- Search indexes, built on first use and never freed: roughly 20 MB. One table per entry with
  named fields (about 370 bytes each): items about 11 MB, NPCs about 7 MB, plus objects, spells,
  quests, factions. The All page builds every one.
- Decode caches in `Core/DB.lua` that are never emptied (`spawnCache`, `sourceCache`,
  `countedCache`, `poolSourceCache`, `vendorCache`, the quest-zone and kill-reputation caches):
  spawns alone keep a table per point, up to 100,000 points (about 10 MB) once zones, vendor
  lists and World drop have decoded most NPCs; drop sources are about 250,000 entries in the
  data, about 200 bytes each once decoded. The likely cause of the climb.
- Short-lived tables: `DB.GetItem`, `DB.GetNpc` and the sort helpers build a fresh table per call
  (every tooltip hover too); reported memory runs ahead of what is really in use until the
  garbage collector catches up.
- Saved variables are small (380 KB with sync data).

The memory report (47) and emptying the caches (48) are built (`FEATURES.md`).

49. **Slimmer search indexes** (S-M, high value). Parallel lists (ids, lowercase names,
    normalized names, has-source flags) instead of a table per entry; no normalized name when it
    equals the lowercase one. About 10-15 MB.
50. **Release indexes when idle** (S). After the window has been closed for a few minutes, drop
    the search and zone indexes too (`Search.Invalidate`, the lazy indexes in `Core/DB.lua`); they
    rebuild in a fraction of a second. Could be an option.
51. **Lighter spawn decoding** (M). Flat point lists (`x1, y1, x2, y2, ...`) instead of a table per
    point, or distances computed straight from the encoded string without caching.
52. **Sparse item fields in side tables** (M, build change). Vendor price and stack, fishing,
    containers, disenchanting, events, pools, slot and class in tables keyed by item id, so only
    items that have them pay. About 5 MB at login (undoes the 1.8 MB of fields 27-28). Changes
    field numbers: `Core/DB.lua`, `validate.mjs`, the tests, `Core/Namespace.lua` and
    `tools/README.md`.
53. **Fewer short-lived tables** (M). Reuse decoded item, NPC and quest tables in tight loops and
    tooltip hovers; remember a tooltip's lines per item for a short while.
54. **Load rarely used data on demand** (L). Loot pools, subzone outlines, disenchanting, trainer
    lists and quest objective texts in a LoadOnDemand data addon loaded when a view needs it.
    Changes packaging (`.pkgmeta`, a second folder on CurseForge).

## More to look up

New things to find and read about, for "a search engine for WoW: Forever". "Classic data" is
the CMaNGOS classic-db dump `tools/fetch.mjs` already downloads; "client data" is the Forever
client's tables on wago.tools.

55. **Hunter pets** (M, high value). Tameable beasts by family (Cat, Wolf, Raptor, ...), level and
    zone, nearest first, and the pet abilities each one teaches when tamed ("Bite (Rank 3): tame a
    Savannah Prowler"). Classic data: `creature_template` `Family`, `CreatureTypeFlags` (tameable),
    `creature_template_spells` (what a beast knows). Neither the game nor Questie answers this.
56. **Item sets** (M). A set page: every piece, where each comes from, the set bonuses, which
    pieces you have (`GetItemCount`): "Dreadmist Raiment: 8 pieces, 3 owned". Classic data:
    `item_template` `itemset`; set names and bonuses from the client's `ItemSet` table (not fetched
    yet).
57. **Dungeon and raid loot by boss** (M). Each boss of an instance with its drops and chances,
    plus what you need to get in or start it: keys, opening quests and chains, level range,
    entrance. Uses which mobs are inside which instance and what they drop (both in the data).
    Idea 8's Drops tab is the general zone version; this is per boss, plus keys and opening quests.
59. **World event calendar** (S-M). An Events page: what is on now, what is next and when, how
    long it lasts, and each event's quests, NPCs, items and vendors. Classic data: `game_event`
    start, `occurence`, `length` (Forever's dates may differ: say they are Classic's). Event
    membership of NPCs, objects, quests and items is already bundled.
61. **Full-text search** (M). Search the words inside the game's texts, not just names: quest
    descriptions and objectives, item descriptions (the italic line), books, letters and plaques
    (`page_text`, `item_template` `PageText`), NPC dialogue (`npc_text`, `gossip_menu`). "Who
    mentions Mankrik's wife"; read a book's pages from its item. Item descriptions are also in the
    client's `ItemSparse` (`Description_lang`). A lot of text: suits load on demand (54).
62. **Mob details** (S-M). Creature type (Beast, Humanoid, Undead, ...: whether it can be skinned
    or pickpocketed), the spells it casts, what it is immune to (stuns, fears, fire, ...), and its
    respawn time ("respawns in 5 min"; a rare: "2-8 h"). Classic data: `creature_template`
    `CreatureType`, `MechanicImmuneMask`, `SchoolImmuneMask`, `creature_template_spells`;
    `creature` `spawntimesecsmin` / `spawntimesecsmax`. Respawn windows help rare hunting and
    farming, and fit Everyday mobs first.

## Data quality

Gaps found while adding AllTheThings' vendor data and refreshing every source (2026-12-13).

63. **Prices per vendor** (S-M, build change). A gold price and an item or currency cost are
    stored once per item (item field 17, `Data/VendorCosts.lua`), so every vendor of an item shows
    the same price. True today (none of the 75 items with a cost has a vendor from another source),
    but an item sold for gold by one vendor and for tokens by another would show tokens at both.
    Move the cost into the vendor token of item field 16 (or key `VendorCosts.lua` by item and NPC).
64. **Source disagreements** (M). Sources are merged in a fixed order and the first wins (vendors
    are a union; prices, costs and reputation requirements are filled only where missing); nothing
    checks one source against another. A `validate.mjs` report of disagreements (a different
    reputation requirement or price in two sources) would show where one is wrong. Example after
    the refresh: QuestieDB no longer marks the 150 Forever Craftsman's Writs repeatable; if they
    are, a small corrections file of Woogle's own (applied last in `build.mjs`) could keep the flag
    until QuestieDB fixes it.
