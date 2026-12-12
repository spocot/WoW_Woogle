# Improvement ideas

A backlog of features, lookups and data Woogle could add. Brainstormed 2026-12-01, after 0.12.0;
the Filtering (25-46) and Memory (47-54) sections added 2026-12-12.
Only what is still open is here; what has been built is in `FEATURES.md` (idea numbers are kept,
so gaps in the numbering are done ideas: 1-7, 9, 17, 23).

Effort: **S** = a few hours, **M** = about one session, **L** = several sessions.

## Data already available

The CMaNGOS classic-db dump that `tools/fetch.mjs` downloads has tables Woogle does not use yet:

| Table | Rows (approx.) | Used for |
| --- | --- | --- |
| `mail_loot_template` | 75 | Items sent by mail (quest/event mail) |
| `creature_template_spells` | 2,350 | Mob abilities (possible mob detail) |

`item_template` also has `RequiredReputationFaction`, `startquest`, `Material` and `BagFamily`.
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
12. **Pin a whole quest** (S). One click pins the start, every objective and the turn-in.
13. **Record rewards and givers for Forever-new quests** (M). These are missing from all open
    data; the recorder would capture them on QUEST_DETAIL / QUEST_COMPLETE. The only fix for
    the "not in any open data" note.

## Professions

14. **Shopping list** (M). Pick a recipe and get every reagent, intermediates broken down, with
    where to get each, vendor cost, and how many you already have (`GetItemCount`). Could be a
    list (idea 24): a recipe's reagents with goals.
15. **Leveling path** (L). The cheapest recipes to craft from skill X to Y, using the
    yellow/grey skill ranges already in the recipe data.
16. **Recipe sources in tooltips** (S). Where to get the pattern itself (vendors with limited
    stock, drops) in the Created By tab and tooltip.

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

The Items sidebar has slot / weapon type, armor type, My level, My class and Hide SoD
(`ItemFilter` in `UI/Window.lua`, `DB.ItemMatches` / `DB.FilterItems`; `FEATURES.md`). Ideas to
take filtering further, per view.

### Items

25. **How to get it** (S, high value). Dropped, World drop, Sold by vendor, Quest reward,
    Crafted, Fished, In a container: the item row already says which (`hasDrops`, `hasPool`,
    `hasVendors`, `isQuestReward`, `hasCreatedBy`, `hasFished`, `hasFoundIn`). With the slot
    filters: "wands I can buy at my level".
26. **Minimum quality** (S, high value). Uncommon or better, Rare or better, Epic (item field 2);
    trims grey and white clutter when browsing a slot.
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
34. **Kind** (S). Dungeon, Raid, Group, Repeatable, from the quest flags (field 24 markers).
35. **Gives reputation with a faction** (S). Quests rewarding reputation with a chosen faction
    (the data the Factions view's Quests tab uses).

### NPCs

36. **Trainers by class or profession** (S). Trainers as a submenu (Tailoring, Mage, Riding, ...)
    from the trainer kind (NPC field 13, including Forever trainers without a list).
37. **Services** (M). Flight master, innkeeper, repair, banker, stable master, auctioneer. The
    client's NPC flags say so, but `build.mjs` keeps only "has a function" and the trainer bit;
    keep more bits in NPC field 8 (or a new field). "Nearest repair".
38. **What a vendor sells** (M). Recipes, limited stock, reagents, ammo, food and drink: a scan of
    the vendor's wares (`DB.GetNpcWares`).
39. **Friendly to me, level range, rank** (S). Hide NPCs hostile to your faction (NPC flags 1 and
    2), a level range for mobs, and Rare / Rare elite apart from Elite.

### My Loot

40. **Zone** (S). Sources recorded in your zone or a chosen one (recorded positions).
41. **Contains an item** (M). Type an item name to list where you have looted it.
42. **Rate differs from Classic** (M). Sort or filter by how far your rate is from Classic
    data's: surfaces Forever loot changes worth sharing.
43. **Minimum corpses** (S). Hide sources with too few kills to trust (below
    `Recorder.MIN_SAMPLES` or a chosen number).

### Spells and Objects

44. **Spells: not learned yet, learnable now** (S-M). `IsSpellKnown` / `IsPlayerSpell` for what
    you know; required level and profession skill for what you can learn now.
45. **Objects: gatherable at my skill** (M). Herbs and veins your Herbalism or Mining skill can
    gather. Needs each node's required skill (CMaNGOS `gameobject_template` lock, not extracted
    yet).

### Everywhere

46. **Filters at a glance** (S, then M).
    - A line under a sidebar's filters naming what is on, with a "Clear filters" link (S).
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

47. **Memory report** (S, first). `/woogle mem`: Woogle's memory before and after a full garbage
    collection, and the size of each cache and index. Tells real growth from uncollected garbage.
48. **Empty the caches** (S, high value). Clear the decode caches a while after the window
    closes, or make them weak tables so the garbage collector drops entries. Decoding again is cheap.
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

## Suggested order

1. Available to me (11): the biggest new reason to open the Quests view.
2. Pin a whole quest (12) and Recipe sources (16): small, and fill gaps in views used every day.
3. Shopping list (14): reuses lists, goals and the tracker.
4. Zone guide, the rest (8): a Drops tab from the loot pools already in the data.
5. Filtering: How to get it and Minimum quality (25, 26), then Rewards usable by me (33) and
   Trainers by profession (36): small, on data already there. Stats (28) when gear search needs more.
6. Memory: the report (47) first, then Empty the caches (48), Slimmer search indexes (49) and
   Release indexes when idle (50); Sparse item fields (52) to lower the figure at login.
