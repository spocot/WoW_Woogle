# Woogle data pipeline

Converts open loot/spawn/quest databases into the Lua tables under `../Data/`. Needs Node 20+
and the `fengari` dev dependency (`npm install` once).

```
node fetch.mjs        # downloads inputs into .cache/
node extract.mjs      # streams the CMaNGOS SQL dump -> .cache/extract/*.json         (~1 s)
node corrections.mjs  # QuestieDB Forever quests/NPCs/objects + corrections -> .cache/corrected.json (~13 s)
node att.mjs          # AllTheThings' Forever vendor items, items, quest rewards, drops -> .cache/att.json (~2 s)
node build.mjs        # resolves loot, spawns, recipes, quests -> ../Data/*.lua + Data.xml (~3 s)
node validate.mjs     # parses the output back and checks known facts
node analyze.mjs      # optional statistics / spot checks (pass item ids as args)
```

`npm run all` runs the six steps in order, reusing cached downloads. `npm run refresh` does the same
after re-downloading every input (`fetch.mjs --force`), to pick up new CMaNGOS and QuestieDB data;
the wago.tools tables stay pinned to `FOREVER_BUILD` and AllTheThings to `ATT_TAG` (both in
`fetch.mjs`: raise them for a new client build or ATT release; wago.tools lists the builds, and the
game's `.build.info` says which one is installed). Then `git diff --ignore-cr-at-eol --stat ../Data/`
shows what changed (only `Meta.lua`'s timestamp means nothing did).

`att.mjs` runs AllTheThings' database files the same way, against stub constructors that only
record their arguments, and keeps an item with a cost or a reputation requirement under an NPC as
that NPC's vendor item. It also lists every item ATT puts in the game (not in `NeverImplemented` or
`HiddenQuestTriggers`, nor marked never implemented or removed, `u` 1 or 2), the items directly in a
quest's `g` (what it gives) and the items under an NPC that aren't sold (drops). `build.mjs` adds the
listed items the client's ItemSparse lacks (hotfixed since) when QuestieDB names them: class, subclass
and slot from the client's Item table, no quality (the addon asks the game: `itemQuality` in
`Core/DB.lua`), and not QuestieDB's vendors for them (it lists some quest givers as vendors). Quest
rewards a quest row lacks are added as `r:id:0`; drops only for items Classic doesn't have, with an
unknown chance.

`corrections.mjs` runs QuestieDB's own Forever correction files (generated delta-base, player
traces, quest relation traces, authored fixes) and its own `TablePatch` merge module inside
the fengari Lua VM, with stub `QuestieLoader` modules that hand them QuestieDB's enum tables.
Downloaded Lua is executed there, sandboxed from the file system: it can only read inputs by
key through `__read`.

Addon tests (fengari Lua VM, `npm install` once for the dev dependency):

```
node test-lua.mjs   # loads the addon headless: lookups, chat output, tooltip, simulated looting
node test-ui.mjs    # runs UI/Window.lua against mock frames: views, search, clicks, back, sorting
```

`npm test` runs both.

Release zip: `node package.mjs` (or `npm run package`) writes `../dist/Woogle-<version>.zip` with a
single `Woogle/` folder (TOC, Core, Data, Recorder, UI, LICENSE, CREDITS.md) and reads it back
to check every file.

## Inputs

| Input | Source | Used for |
| --- | --- | --- |
| `classic-world-db.zip` | github.com/cmangos/classic-db releases (GPLv3) | creature/reference/gameobject/skinning/pickpocket/fishing/item/disenchant loot templates, creature & item templates, spawns |
| `foreverNpcDB.lua`, `foreverObjectDB.lua` | github.com/Questie/QuestieDB `data/Forever` (GPLv3) | NPC/object spawn coordinates already converted to Forever map frames, Forever name corrections |
| `areaIdToUiMapId.lua`, `dungeons.lua` | QuestieDB `support/Forever/Zones` | AreaID -> UiMapID, instance names/entrances |
| `classicItemDrops.lua` | QuestieDB `support/DropTables` | Wowhead-derived rates for quest items (off unless `WOOGLE_USE_WOWHEAD=1`) |
| `ItemSparse`, `Item`, `UiMap` CSV | wago.tools, product `wowf`, build `FOREVER_BUILD` | Forever item names/quality/class (incl. new 270000+ ids), map names |
| `SpellReagents`, `SpellEffect`, `SkillLineAbility`, `SkillLine`, `SpellName` CSV | wago.tools, `wowf` build | recipes: reagents, created item/count, profession, yellow/grey difficulty |
| `DungeonEncounter`, `ItemSet`, `ItemSetSpell` CSV | wago.tools, `wowf` build | bosses per instance in fight order (Instances.lua field 4); item sets and their bonuses |
| `creature_template` immune masks, `creature_template_spells`, `creature_spell_list`, `creature` spawn times | CMaNGOS dump | mob details: `MobDetails.lua` `MD[npcId]="type;mechanicMask;schoolMask;respawnMin;respawnMax;spellId,..."` (trailing empties left out), `MS[spellId]=name` |
| `woogle-source.json` (committed) | players' `/woogle export` files in `tools/submissions/`, by `woogle-source.mjs` | Woogle's own source, merged last in `build.mjs` (rules at its "Woogle players' data" section): counts per fact and how many submitters back each; no ids |
| `areatrigger_teleport` | CMaNGOS dump | what an instance takes to enter: level, key items, quests (Instances.lua field 5) |
| `SkillLineAbility` CSV (Era) | wago.tools, `wow_classic_era` build `ERA_BUILD` | recipe origin: Classic vs Season of Discovery vs new in Forever |
| `npc_trainer*`, `spell_template`, recipe items | CMaNGOS dump | recipe learn-at skill and the pattern/plans item that teaches it |
| `foreverQuestDB.lua` + `src/corrections/Forever/{generated,traces}/*` and `forever*Fixes.lua` | QuestieDB | quests (incl. ~1,830 Forever-new), ~5,440 Forever-new NPCs, ~800 objects, with spawns |
| `src/corrections/Forever/generated/foreverBaseItem.lua`, `traces/foreverItemTraces.lua`, `foreverItemFixes.lua` (on `foreverItemDB.lua`) | QuestieDB | who drops, sells or rewards items in Forever (no chances, prices or counts); only pairs with a Forever-new NPC, object or item are added |
| `src/meta/*Meta.lua`, `normalize.lua`, `corrections/tablePatch.lua`, `corrections/enum/*` | QuestieDB | schemas, merge rules and constants the correction files need |
| `quest_template` | CMaNGOS dump | Classic quest rewards (items, choices, money, spell) and objective counts |
| `AreaTable`, `QuestSort`, `Faction`, `QuestV2` CSV | wago.tools, `wowf` build | quest zone/category names, reputation faction names, quest id list |
| `npc_vendor`, `npc_vendor_template`, `conditions` | CMaNGOS dump | vendor inventories (limited stock, restock time) and item requirements (reputation, quest, event) |
| `ItemSparse` BuyPrice / VendorStackCount | wago.tools, `wowf` build | vendor prices (CMaNGOS `BuyPrice`/`BuyCount` for items missing there) |
| `db/Camelot/Categories/*.lua` at `ATT_TAG` (5.5.8) | github.com/ATTWoWAddon/AllTheThings (MIT) | Forever vendor items the open data lacks: vendor, item/currency cost, reputation needed; items in the game, quest rewards and drops; run in the fengari VM by `att.mjs` against stub constructors -> `.cache/att.json` |
| `ItemSparse` InventoryType / AllowableClass | wago.tools, `wowf` build | equip slot and class restrictions for the Items filters (CMaNGOS `item_template` for items missing there) |
| `creature_template` `NpcFlags`, QuestieDB `npcFlags` | CMaNGOS dump, QuestieDB | trainers without a known spell list (the trainer flag, 16) |
| `fishing_loot_template`, `item_loot_template`, `disenchant_loot_template`, `item_template.DisenchantID` | CMaNGOS dump | fishing by area, container contents (clams, lockboxes, sacks), disenchanting results |
| `game_event`, `game_event_creature`, `game_event_gameobject`, `game_event_quest` | CMaNGOS dump | world events and the NPCs, objects, quests and items that exist only during one |
| `AreaTable` CSV `ParentAreaID` | wago.tools, `wowf` build | fishing subzone -> zone; subzones of each zone |
| `WorldMapOverlay`, `UiMapXMapArt`, `UiMapArtStyleLayer` CSV | wago.tools, `wowf` build | subzone outlines: the explored-map overlays' hit rectangles on each zone map (1002 x 668 art) |
| `npc_trainer`, `npc_trainer_template`, `creature_template` `TrainerType`/`TrainerClass`/`TrainerTemplateId` | CMaNGOS dump | what each trainer teaches: spell, cost, required level and skill |
| `creature_onkill_reputation` | CMaNGOS dump | reputation per kill (mob tooltips, the Factions view) |
| `ItemSparse` MinFactionID / MinReputation, `item_template` `RequiredReputationFaction` / `RequiredReputationRank` | wago.tools `wowf` build, CMaNGOS dump for items the client lacks | reputation rewards: the standing an item needs (the Factions view's Rewards tab) |
| `Spell` CSV `NameSubtext_lang` | wago.tools, `wowf` build | spell rank text ("Rank 3") for trainer spells |

Set `FOREVER_BUILD=1.60.1.xxxxx` to target another client build; `--force` re-downloads.

## Output format

Each `Data/*.lua` file is a list of assignments into `WoogleData.*` (created by
`Core/Namespace.lua`, which the TOC loads first).

- `Items_NN.lua` (ids NN*10000..): `I[id]={name, quality, classId, subclassId, itemLevel, reqLevel, drops, objs, skin, pick}`
  where each source field is a string `"npcId:chance[q];npcId:chance;...;+N"` sorted by chance
  (percent, 2 decimals), `q` = quest-only drop, `+N` = pruned rarer sources (only with pruning
  turned on, see below). Drops leave out loot pools (field 25). `npcId:?` is a source QuestieDB
  lists for Forever without a chance (sorted last; your own loot gives it a rate from the first corpse).
- Item rows stop at field 15. Fields 16-28 (below) are filled for few items, so each has a table of its
  own, `WoogleData.itemX[n][itemId]`: lines `X16[id]=...` after the rows of the same file (a Lua row
  reserves a slot for every field up to its last one; this saved about 3.4 MB in game). Field numbers
  stay as documented here; `Core/DB.lua` reads them from `X[n][id]`, and `validate.mjs` puts them back
  into whole rows.
- Item field 26, NPC field 14, object field 6: origin, 2 = new in WoW: Forever (QuestieDB's Forever
  data creates it and CMaNGOS classic-db doesn't have it), 1 = Season of Discovery (items only: every
  recipe that makes or teaches it is a SoD recipe), nil = Classic. Shown as New / SoD in the window.
- Item field 27: equip slot, the client's `InventoryType` (1 head, 2 neck, ... 13 one-hand, 17 two-hand, 26
  ranged; ItemSparse, else CMaNGOS `item_template`); field 28: the classes allowed, a bit per class id
  (`AllowableClass` limited to Classic's classes, 1535; nil when every one may). Used by the Items sidebar's
  filters (`DB.ItemMatches`, `DB.FilterItems`).
- `Npcs.lua`: `N[id]={name, minLvl, maxLvl, rank, spawns, zoneUiMap, subName, flags}` with spawns
  `"uiMapId:x,y|x,y;uiMapId:...;i<areaId>"` (`i` = inside that instance area) and flags 1 friendly to
  the Alliance, 2 friendly to the Horde, 4 has an NPC function (vendor, trainer, ...), and services: 8 flight
  master, 16 innkeeper, 32 repairs, 64 banker, 128 auctioneer, 256 stable master, 512 spirit healer, 1024
  battlemaster (from CMaNGOS's and QuestieDB's NPC flags together, and the title when neither says).
- NPC field 15: reputation per kill, `"factionId:value:maxStanding[:a|h];..."` (value can be
  negative; maxStanding 0 Hated .. 7 Exalted, a kill counts while you are at that standing or below;
  `a` / `h`: CMaNGOS TeamDependent rows, the faction only for the Alliance / the Horde).
- Item field 11 `usedIn`: `"recipeSpellId:reagentCount;..."`; field 12 `createdBy`: `"recipeSpellId;..."`.
- `Recipes.lua`: `P[skillLineId]=name` and `R[spellId]={name, skillLine, learnAt, yellow, grey,
  createdItem, createdCount, "reagent:n;...", teachItem, origin}` (origin 0 Classic, 1 SoD, 2 Forever;
  learnAt 0 = unknown, typically starter or Forever-new recipes).
- `Objects.lua`: `O[id]={name, spawns, startsQuests, endsQuests}`; `Instances.lua`: `D[areaId]={name, parentUiMap, "uiMap:x,y;...", bosses, entry}` (bosses in fight order from the client's DungeonEncounter, "npcId;...", "=Name" for an encounter no NPC is named like; entry from CMaNGOS areatrigger_teleport, "l:level;i:keyItem;q:quest every entrance needs;o:quest some need");
  `UiMaps.lua`: `M[uiMapId]=name`; `Factions.lua`: `F[factionId]=name` and `RR[factionId]="itemId:standing;..."` (reputation rewards: items
  that need that standing, 0 Hated .. 7 Exalted, lowest first); `Meta.lua`: build info and counts.
- `Quests_NN.lua`: `Q[id]={name, level, reqLevel, side(0 any/1 A/2 H), classes, zoneName, zoneUiMap,
  starts "n:ids;o:ids;i:ids", ends "n:ids;o:ids", objectives "n|o|i|k:id:count;r:faction:value",
  objectiveText, pre "ids", preAll "ids", next, rewards "i|c|r:id:count" (r: QuestieDB reward item of a Forever-new quest, reward or choice not known, count 0), money, rep "faction:value",
  origin(0 Classic/1 changed/2 Forever), flags(1 repeatable, 2 dungeon, 4 raid, 8 group: CMaNGOS
  quest Type 81/62/1, else a dungeon or raid zone; 16 = deduced from the zone), sourceItem, skill "id:value",
  breadcrumbFor, spell}`.
- `QuestXP.lua`: `XQ[questId]=experience`, the full Classic amount, worked out from CMaNGOS's
  `RewMoneyMaxLevel` (copper paid instead at the level cap: 0.6 per point). Forever-new quests have none.
- `QuestLimits.lua`: `QL[questId]="kind:value;..."` from QuestieDB, who can take a quest beyond faction,
  level and class: `r:raceId,...` (only when not a whole faction; 95 / 96 Skyborne), `x:questId,...` (ruled
  out once one of these is done or in your log), `m:faction:points` / `M:faction:points` (reputation needed /
  no longer offered at; 0 = Neutral, 3000 Friendly, 9000 Honored, ...), `l:level` (highest), `s:spell`
  (must know; negative: must not).
- Quest back-references: item fields 13 rewardedBy, 14 neededFor, 15 startsQuest; NPC fields 9
  startsQuests, 10 endsQuests (all `"id;id"`).
- Vendors: item field 16 soldBy `"npcId[:maxcount:restockSeconds][~conditionId];..."`, 17 buy
  price in copper (0 when it costs only items or currency), 18 vendor stack size (when > 1).
  `VendorConds.lua`: `VC[conditionId]=text`. `VendorCosts.lua`: `VX[itemId]="i:itemId:n,c:currencyId:n"`
  what an item costs besides gold (from AllTheThings).
  GM/test vendors ("TEST ...", "McWeaksauce") are skipped.
- Fishing: item field 19 `"areaId:chance[q];...;+N"`; `Areas.lua`: `A[areaId]={name, zoneName (subzones), uiMap}`.
- `Subzones.lua`: `S[areaId]={name, uiMap, "x1,y1,x2,y2;..." | nil, targetArea | nil}`: every named area under a zone.
  Outlined ones have rectangles in map percent (an NPC, object or quest giver inside one is in the subzone); the
  others name the outlined subzone or dungeon they lie in (nil: the zone itself). Names with UNUSED, TEST etc. are skipped.
- Containers: item field 20 foundIn (containers that hold it) and 21 contents (what it holds), both
  `"itemId:chance[q][xMin[-Max]];...;+N"` (`x2-8` = stack of 2 to 8).
- Disenchanting: item field 22 disenchantId; 23 disenchantedFrom `"disenchantId:chance[xMin[-Max]];..."`;
  `Disenchant.lua`: `DE[disenchantId]={"Uncommon armor, item level 16-20", "itemId:chance[xMin[-Max]];..."}`.
  `VendorCosts.lua` also holds `VV[itemId]="npc|copper|cost|factionId-rank;..."`: each vendor's own price, cost and
  reputation needed, only for items whose vendors differ (a Forever faction's Alliance and Horde halves).
  Where the sources disagree (an AllTheThings price against the client's, CMaNGOS's NPC flags against
  QuestieDB's, a reputation standing) `build.mjs` counts it with examples in `.cache/build-summary.json`
  (`disagreements`); `validate.mjs` prints the counts. Nothing is changed by it.
  `ItemSets.lua`: `S[setId]={name, "itemId;...", {"[~]pieces:spellId:bonus text", ...}}` (sets with a piece Woogle knows; values
  filled in from SpellEffect; `~`: a value is left as "?" and the addon asks the game for the text).
- Trainers: NPC field 12 trainer list id, 13 kind (`c<classId>`, `t<skillLine>` profession, `m` riding,
  `p` pet skills, `x` other). `Trainers.lua`: `TL[listId]="spellId:cost:reqLevel[:skillLine:skillValue];..."`
  (identical lists stored once; the teach spells CMaNGOS lists are resolved to the spell they teach, and
  spells missing from the Forever client are left out) and `SN[spellId]={name, rank}`. Trainers without a
  type or class count as profession trainers when they teach recipes. NPCs with the trainer flag
  (`npcFlags` 16, QuestieDB's value first) that CMaNGOS has no list for (mostly new in Forever) get field 13
  only, read from their title ("Tailor" `t197`, "Druid Trainer" `c11`): what they teach is server data.
- World events: `Events.lua`: `E[eventId]=name` and `ET[eventId]="holiday;firstStart;everyMinutes;lengthMinutes"`
  (Classic's schedule from `game_event` and `game_event_time`; holiday: the client's, which the in-game calendar
  shows; the Lunar Festival and Noblegarden have none: they follow the moon and Easter) (ambient timers such as day/night and fishing
  seasons are left out); item field 24, NPC field 11, object field 5 and quest field 24 hold the
  event id. An NPC or object is an event one when every CMaNGOS spawn of it belongs to the event;
  an item when every drop, object, vendor (or event-condition vendor row) and quest-reward source is.
- Loot pools (world drops): `Pools.lua`: `P[poolId]={label, minMobLevel, maxMobLevel,
  "itemId:chance[q][xMin[-Max]];...", "npcId:gate[xRolls][q];..."}` with poolId = refId * 100 + groupId
  (stable across builds). chance = the item's chance per roll of the pool, gate = the mob's chance to
  roll it, both percent with 3 significant digits; a mob's chance for the item is
  `gate * (1 - (1 - chance)^rolls)`. Item field 25 `"poolId:chance[q];..."` lists the pools an item is
  in; item field 7 (drops) leaves pools out. The label is generated: the items' main quality, and the
  one dungeon or zone the mobs are in, else their level range.

## Loot resolution

Follows CMaNGOS LootMgr: ungrouped rows roll independently; each loot group yields one
item (explicit chances first, equal-chanced rows share the remainder); references
(`mincountOrRef < 0`) are gated by the row's chance, rolled `maxcount` times, and restricted
to the row's `groupid` inside the referenced template. Negative chances are quest-only.
Stack sizes (`mincountOrRef`..`maxcount`) are carried through for the container and disenchant lists.

Loot pools: a reference table that at least `POOL_MIN_MOBS` (10) creatures roll on directly becomes
a pool instead of being expanded onto each of them. Expanded, the shared world-drop tables produce
1.3M item-mob pairs; as 308 pools they are about 49,000 rows, and 164,000 direct pairs remain.
Smaller shared tables (a few dungeon bosses sharing one, gate 100%) are still expanded, so they show
under Dropped by. `build.mjs` checks itself: rebuilding every mob's chance from its direct drop and
its pools, with the rounded numbers and the addon's formula, must match the full expansion
(`poolCheck` in `Meta.lua`, which `validate.mjs` requires to be all matches).

Pruning: off since loot pools (every source is kept; about 1 MB). Before, lists kept sources
>= 0.05%, always the top 20, and at most 120 per item; `WOOGLE_MIN_CHANCE` and
`WOOGLE_MAX_SOURCES` bring that back, and the UI then shows "+N more ... not listed".
Container (foundIn, contents) and disenchant lists were never pruned.

## Licensing

The generated data is derived from GPLv3 sources, so the addon is distributed under
GPL-3.0 (`LICENSE`); the sources and their licences are listed in `CREDITS.md`.
