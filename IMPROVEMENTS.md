# Improvement ideas

A backlog of features, lookups and data Woogle could add. Brainstormed 2026-12-01, after 0.12.0.
Done: 1-7 (for 0.13.0), marked **Done** below.

Effort: **S** = a few hours, **M** = about one session, **L** = several sessions.

## Data already available

The CMaNGOS classic-db dump that `tools/fetch.mjs` downloads has tables Woogle does not use yet
(fishing, item, disenchant loot and the `game_event` tables are now used: ideas 1-4):

| Table | Rows (approx.) | Used for |
| --- | --- | --- |
| `mail_loot_template` | 75 | Items sent by mail (quest/event mail) |
| `npc_trainer` | 27,000 | Trainers and what they teach (7) |
| `creature_onkill_reputation` | 470 | Reputation per kill (9) |
| `creature_template_spells` | 2,350 | Mob abilities (possible mob detail) |

`item_template` also has `RequiredReputationFaction`, `startquest`, `Material` and `BagFamily`. Flight paths would come from wago.tools (`TaxiNodes`, `TaxiPath`) for the
Forever build.

## New ways to get items

1. **Done: Fished in** (S–M). A tab listing the zones where an item can be fished, with chances.
   The recorder logs your own catches per zone (My Loot "Fishing: <zone>").
2. **Done: Contained in items / Contents** (S). What is inside a Thick-shelled Clam, a lockbox or a
   sack, and in reverse, which containers an item comes from (pearls from clams).
3. **Done: Disenchants into / Disenchanted from** (S). The enchanting materials each item gives, and
   which items give a given material (as item groups: quality, weapon/armor, item level).
4. **Done: World event items** (S). Mark items, vendors and NPCs that only appear during an event,
   e.g. "Hallow's End only".

## Places and NPCs

5. **Done: Sort by distance** (S, high value). We know the player's position and every spawn. "Dropped
   by" and "Sold by" could put the closest sources first, with a "300 yd" column (same uiMap
   only).
6. **Done: NPC view** (M). Search any of the ~15,000 NPCs, not just ones you have looted: what they
   drop, sell, train and offer as quests, and where they stand. Most of the data is loaded;
   only the reverse indexes are missing.
7. **Done: Trainers** (M). Which trainer teaches a recipe, and where. "Learned from a trainer" in
   Created By would pin the trainers on the map.
8. **Zone guide** (M–L). **Phase 1 done** (branch `feature/zones`): a Zones view with quests, mobs, NPCs, gathering and fishing per zone or instance; still open: a Drops tab (notable drops and world-drop pools of the zone's mobs) and level suggestions. For a zone: mobs by level, rares, vendors, trainers, quests and
   herb/ore nodes.
9. **Reputation grinding** (S). "+5 Timbermaw" on mob tooltips, and a "where to grind this
   faction" lookup.
10. **Flight masters** (M). Flight points per zone and the nearest one to a source.

## Quests

11. **Available to me** (M, high value). Quests you can pick up now, filtered by level, faction
    and completed prerequisites (the completion check from 0.12.0), sorted by your zone.
    Partly there: "Only next in chain" on quest lists (`DB.QuestUnlocked`) hides completed quests
    and ones whose prerequisites you haven't done; no level or class check yet.
12. **Pin a whole quest** (S). One click pins the start, every objective and the turn-in.
13. **Record rewards and givers for Forever-new quests** (M). These are missing from all open
    data; the recorder would capture them on QUEST_DETAIL / QUEST_COMPLETE. The only fix for
    the "not in any open data" note.

## Professions

14. **Shopping list** (M). Pick a recipe and get every reagent, intermediates broken down, with
    where to get each, vendor cost, and how many you already have (`GetItemCount`).
15. **Leveling path** (L). The cheapest recipes to craft from skill X to Y, using the
    yellow/grey skill ranges already in the recipe data.
16. **Recipe sources in tooltips** (S). Where to get the pattern itself (vendors with limited
    stock, drops) in the Created By tab and tooltip.

## Convenience

17. **Done: Alt-click lookup** (S). Alt-click an item in bags or a chat link to open it in Woogle.
    Built as `UI/Lookup.lua`: left button only (right-click uses, buys or loots), items anywhere the
    game hands modified clicks to `HandleModifiedItemClick` (bags, bank, character sheet, loot,
    merchant), chat links of items and quests, quest log titles and tracker blocks. The key is an
    option (Alt, Ctrl, Shift or off).
18. **Farm tracker** (M). Star an item and see a live "3 in 41 kills (7%)" counter while
    farming, plus a tooltip reminder in zones where it drops.
19. **TomTom waypoints** (S). If TomTom is installed, an arrow to the nearest source. TomTom is
    already in the TOC's `OptionalDeps` but unused.
20. **Minimap pins** (M). Show pinned sources on the minimap as well as the world map.
21. **Done (in-game sync): Shared drop rates** (L). Export recorded rates as a text string so a future build can
    merge many players' Forever-specific rates into the bundled data. Or sync the recorder
    between players in-game over hidden addon messages, with a version check on the same
    channel: built as `Recorder/Sync.lua` (design and what changed in `SYNC_DESIGN.md`). The export to
    merge players' rates into the bundled data is still open.
22. **Localization** (M). Item, NPC and quest names in other client locales from the
    corresponding wago.tools DB2 columns.
24. **Lists** (M). **Phase 1 done** (branch `feature/alt-click`): your own lists of items, quests
    and NPCs (`Core/Lists.lua`, the window's Lists view): "+ List" by a name and "Add to list" in
    every right-click menu, item goals with counts (bags and bank), quest status, a tooltip line,
    `/woogle add`. Objects and spells can go on lists too (branch `feature/objects-spells`).
    **Phase 2 done**: a movable tracker frame (`UI/Tracker.lua`) with the lists you track ("Track
    while playing" in a list's menu; option and `/woogle tracker`), and "Show on map" per list
    (`Lists.MapTargets`, `Map.ShowMany`: NPCs and objects, quest givers or turn-ins, items' best
    mobs, spells' nearest trainers). **Phase 3, the export string, done**: "Share..." shows a list as
    text (`Lists.Export`), Import in the Lists view makes it again (`Lists.Import`). Still open:
    sharing over the sync channel (a new message kind: `Sync.PROTO`). Could also feed #14 (a
    recipe's reagents as a list) and #18 (a farm tracker).

## Data layout

23. **Loot pools for world drops** (M–L, two sessions; after the sync beta). Every source of a
    world drop, without pruning and with less data than now. Designed 2026-12-04.

    **Built (branch `feature/loot-pools`)**, with these changes from the design below:
    - Pools are tables **10+** mobs roll on (308 pools). Below that, shared tables are mostly a few
      bosses with a 100% roll (Zul'Gurub, Ruins of Ahn'Qiraj), which belong under Dropped by.
    - Mobs live only in the pool row (`P[id][5]`), not in a new NPC field: the NPC side
      (`DB.GetNpcPools`) scans the 308 pool strings, which is cheap.
    - The World drop list is its own **tab** next to Dropped by, listing every mob of the item's pools
      (with distance, zone filter and your own rates), rather than one row per pool that opens a list.
      The NPCs view does use pool rows ("Also rolls on: ..."), which list the pool's items.
    - **Pruning is off.** What is left after pools (146,000 direct pairs; cloth and gems sit in
      1,700 mobs' own loot) costs about 1 MB, so every source is kept: 9.6 MB of data in all, against
      8.9 MB with pruning before.
    - Your loot from a pool's mob shows in the World drop list (not as "recorded only").
    - **Loot counted per pool** (item 4 below), built without new recording or sync changes: the
      recorder already counts corpses and items per mob, and sync already shares those per-mob
      counts (including kills with nothing on them). `Core/DB.lua` sums them over an item's pool
      mobs when you look it up: seen, corpses, and how many sightings the Classic chances expect.
      Their ratio, pulled towards 1 by 5 expected sightings (`DB.POOL_PRIOR`), scales every row of
      the World drop list once 3 sightings were expected (`DB.POOL_MIN_EXPECTED`): your kills
      first (blue), else with other players' (teal, "players needed" option). Per-mob own rates no
      longer apply to world drops (1 drop in 10 corpses read as 10%). Loot recorded before pools
      existed counts too. `DB.GetPoolStats` does the same over all of a pool's items (NPC view pool
      row tooltip).

    *Why the data balloons.* CMaNGOS doesn't give each mob its own random greens: a mob's loot
    says "5% to roll once on reference table 60193", and that table holds about 300 level 30-35
    greens. `build.mjs` (`resolve`) expands every such roll into item-mob pairs. Measured on the
    classic-db dump (scratch script; numbers will drift a little with data updates):

    | | Rows |
    | --- | --- |
    | Item-mob pairs listed directly in creature loot | 132,000 |
    | Item-mob pairs produced by expanding reference tables | 1,170,000 |
    | The same as pools: reference contents (35,800) + which mob rolls which table (19,760) | 55,550 |

    509 reference tables are used by 3,881 mobs. The largest, 60008, is 796 mobs x 47 items =
    37,000 pairs; 74 tables used by 50+ mobs give 512,000 pairs. 4,276 items are in a reference
    table, in a median of 11 tables (at most 17). Only 17 reference rows nest another reference.
    So about 90% of the drop data is copies, and pruning (>= 0.05%, top 20, 120 max) exists to fight
    that, which is why lists say "+N more not listed".

    *Data.*
    - New `Data/Pools.lua`: `P[refId] = { label, minLevel, maxLevel, "item:chanceInPool[xMin-Max];..." }`.
      Generate the label from the contents and the mobs using it, e.g. "Level 30-35 uncommon world
      drops" (item quality and level range, mob level range).
    - New item field: pools `"refId:chanceInPool;..."` (about 11 entries per world-drop item).
    - New NPC field: pools `"refId:gate[xRolls];..."` (the mob's chance to roll the table, and how
      many rolls). The reverse, pool -> mobs, is built at runtime with a cache (like the NPC
      indexes) or stored if that is too slow.
    - Only shared tables become pools: a table used by few mobs (one dungeon's boss tables) is
      still expanded as now, by a threshold on mobs or expanded pairs. Game objects (chests) use
      references too; same treatment.
    - Direct drops are then small enough that pruning can probably go entirely.
    - New fields mean updating `Core/Namespace.lua`, `Core/DB.lua`, `tools/validate.mjs`, the tests and
      `tools/README.md`.

    *Lookup.* A mob's chance for a pooled item is worked out at runtime with the build's own
    formula: `gate * (1 - (1 - chanceInPool) ^ rolls)`, combined with any direct chance for the
    same item (`1 - (1 - a)(1 - b)`). `validate.mjs` can check that these match today's numbers for
    the sources that survive pruning.

    *What you'd see.*
    1. **Dropped by**: specific sources first (bosses, named mobs, direct drops), never pruned.
       Under them one row per pool: "World drop: level 30-35 mobs (796 mobs), ~0.02% each". Clicking it
       lists every mob in the pool, nearest first, with the zone filter; for world drops the
       closest mob of the right level is what matters.
    2. **NPCs view, Drops tab**: its own drops, plus "Also rolls on: level 30-35 world drops (300
       items)". Clicking it lists the pool's items, like a group in Disenchanted from.
    3. **Tooltips**: "World drop (level 30-35), 0.02% per kill" instead of five random mobs.
    4. **Recorder (later step)**: also count your loot per pool, across every mob that shares it.
       For world drops that is the only way to a meaningful own rate (2,000 kills of mobs sharing
       a pool, not of one mob). Sync could share pool counts too: a new record code and
       `Sync.FORMAT` 2 (see `SYNC_DESIGN.md` section 10).

## Suggested order

1. Sort by distance (5): small, and used on every lookup.
2. Fishing and containers (1, 2): cheap, data already downloaded, fills obvious gaps.
3. Available to me (11): the biggest new reason to open the Quests view.
4. NPC view (6): makes Woogle a lookup for any mob, not only items.
