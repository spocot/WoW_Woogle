# Woogle — implementation plan

> **Historical.** This is the original design and build log, kept as written up to v0.11.4
> (2026-11-29). Some of it was never built the way it is planned here (the `Providers/` layout,
> runtime ATT/FDJ providers). For the current state see `CLAUDE.md` (architecture),
> `FEATURES.md` (what is built) and `IMPROVEMENTS.md` (what is open); releases are in git tags
> and `RELEASE_NOTES.md`.

An addon for **World of Warcraft: Forever** with a search-bar interface: type any item
name (or shift-click a link) and see every mob that drops it, the drop chance, and
where those mobs spawn on the map. Coverage must include ordinary items (cloth, ores,
gems, greens, recipes, BoEs), not just quest or collection items.

Research dates: 2026-11-13. Client on this machine: product `wowf` 1.60.1.70938,
Interface `16001`, modern (12.x-family) addon API. AddOns live in
`_forever_/Interface/AddOns/`.

---

## 1. Data-source conclusion

### Do we need to save data from Wowhead's Forever site? No.

- Wowhead's Forever pages return HTTP 403 to non-browser clients (Cloudflare) and its
  `robots.txt` disallows crawlers. Scraping would be fragile and against the site's
  wishes, and redistributing the result is a licensing grey area.
- Most Forever "dropped by" data on Wowhead is Classic Era data carried over. The open
  server databases below contain the same underlying loot tables.
- Nothing in-game can fetch from the web. Whatever source we use must be converted to
  Lua tables shipped inside the addon.

### Why QuestieDB and AllTheThings are not enough on their own (measured)

| Source | Items total | Items with drop sources | Items with drop % | Verdict |
| --- | --- | --- | --- | --- |
| QuestieDB `data/Forever/foreverItemDB.lua` | 14,889 | 3,413 | 2,032 (quest objectives only) | Broad for NPCs, thin for items |
| AllTheThings `db/Camelot` | ~4,000 `i(...)` refs | nested under ~1,270 NPC nodes | none | Collectibles/instances only |
| Forever client `ItemSparse` (wago.tools) | 19,326 (223 unnamed/hidden) | n/a | n/a | Name index only; no loot |

QuestieDB does carry drops for common items it happens to include (Linen Cloth, Jade,
Peacebloom, Runecloth all have `npcDrops`), but it is a quest-oriented subset. Its NPC
table is much better: **7,520 of 10,119 NPCs have spawn coordinates already converted to
Forever map frames**. We reuse that part.

### The full-coverage source: CMaNGOS Classic world database (GPLv3)

`https://github.com/cmangos/classic-db/releases/download/latest/classic-world-db.zip`
(20 MB zip, 112 MB SQL; a SQLite build `classic-sqlite-db.zip` also exists). Verified
contents of the current release:

| Table | Rows | What we take |
| --- | --- | --- |
| `creature_loot_template` | 151,755 | entry (npc) → item, `ChanceOrQuestChance`, `groupid`, `mincountOrRef` (negative = reference table) |
| `reference_loot_template` | 32,970 | shared loot groups referenced above (world greens, gems, recipes) |
| `gameobject_loot_template` | 12,546 | chests, herbs, veins → items |
| `skinning_loot_template` / `pickpocketing_loot_template` | 2,882 / 6,993 | optional extra tabs |
| `item_template` | 17,712 | item id, name, quality, class, level, `lootid` is not needed |
| `creature_template` | 10,380 | npc id, name, subname, levels, rank, `lootid`, `skinloot`, `pickpocketloot` |
| `creature` | 66,528 | spawn rows: `id`, `map`, `position_x/y` (world coords) |
| `gameobject` | 47,420 | object spawns (for "contained in" pins) |

This gives drop sources for essentially every droppable Classic item, with the server's
drop chances. It is the same ancestry as QuestieDB's npcDrops and the private-server
rates Wowhead Classic reflects. foreverdroprate.com also credits "cMaNGOS classic
database under GPL-3.0" for its NPC data, so this is an accepted practice.

Alternatives in the same family: VMaNGOS (progressive 1.2 to 1.12, sniff-based,
database in `vmangos/core` SQL), Elysium's 1.12 dump (`nerbos/database`). Start with
CMaNGOS since it is one zip and actively released; swap or merge later if needed.

### What CMaNGOS cannot give us (Forever-specific), and how we cover it

1. **Forever-new items and mobs.** 2,829 items with IDs ≥ 270000 exist in the Forever
   client (new dungeon gear, Skyborne items, etc.). No open loot table exists for them.
   Cover with: AllTheThings Camelot (runtime, MIT), ForeverDungeonJournal (runtime,
   ask author), ForeverDB.net `dungeons/{id}` (bundle with credit), and our own loot
   recorder (section 4.6) whose results users can share.
2. **Retuned Forever drop rates.** Label all CMaNGOS numbers "Classic data"; override
   with recorded Forever observations once a mob has enough samples (same approach as
   Blackthornes Farmer / vanThosDB / foreverdroprate.com).
3. **Map coordinates.** CMaNGOS spawns are world coordinates. Converting them needs
   per-zone map bounds. The Forever client's `UiMapAssignment` DB2 on wago.tools has
   only 60 rows (Era has 55), so Blizzard ships most map data server-side; we cannot
   rely on DB2 alone. Strategy: prefer QuestieDB `NpcDB.spawns` (7,520 NPCs, already
   Forever percent coords); for NPCs QuestieDB lacks, convert world coords using
   QuestieDB's `conversion.json` + Era bounds (QuestieDB-DBC) offline, and flag them.

---

## 2. Source inventory

### Open / reusable

1. **CMaNGOS classic-db** — GPLv3. Complete loot tables and spawns. **Primary loot
   source**, converted offline to Lua.
2. **QuestieDB** — GPLv3 with caveats. `NpcDB.spawns`, `zoneID`, names; `ItemDB`
   `npcDrops`/`objectDrops`/`vendors` as a cross-check; `Support.Get("DropDB")`
   Wowhead-derived percentages for 2,032 quest items; `ZoneDB.areaIdToUiMapId`. Can be
   used at runtime (optional dep) or offline (pull from GitHub into the generator).
   Repo: https://github.com/Questie/QuestieDB (`docs/api.md`, `docs/forever.md`).
3. **Forever client DB2 via wago.tools** (`wowf` product, build 1.60.1.70938; CSV at
   `https://wago.tools/db2/<Table>/csv?build=1.60.1.70938`). `ItemSparse` gives the
   authoritative Forever item list and names for the search index, including new IDs.
   Facts, not copyrightable expression; everyone's databases are built on it.
4. **AllTheThings Camelot DB** — MIT, installed. Items under NPCs with UiMapID coords.
   Runtime API `AllTheThings.SearchForField("itemID", id)`. Secondary provider for
   Forever instances and rares.
5. **ForeverDB.net API** — keyed JSON, free tier 5k req/day, mandatory visible credit;
   rules say to fetch and bundle. Only `dungeons/{id}` loot, recipes, vendors and quest
   NPC positions; no item→mob endpoint. Optional, for Forever-new dungeon bosses.
6. **Lootwise** — GPLv2 Forever dungeon loot addon; repo link not found.

### Closed / ask first

7. **ForeverDungeonJournal** (installed) — curated boss → loot for 35 Forever dungeons
   with `npcID`. No licence stated. Read at runtime (no redistribution) or ask Exehn.
8. **foreverdroprate.com** (Blackthornes Farmer uploads: 14,779 corpses, 1,207 mobs,
   1,923 items, real Forever rates) — no export/API, uploads invite-only. Could ask.
9. **foreverdb.app** — different project from ForeverDB.net; MIT uploader addon, drop
   sources from player uploads, no API. Could ask for a dump.
10. **Forever Guide, Loot Codex** — All Rights Reserved. Loot Codex is the closest
    Classic equivalent of what we are building (self-contained loot DB, `/lc browse`).
11. **Wowhead** — do not scrape.

---

## 3. Offline data pipeline (the core of the project)

Runs on the developer machine; output is committed into `Woogle/Data/`. Node.js is
available here (`pnpm`'s node); no Python or Lua installed, so write the generator in
Node (or use QuestieDB's bundled Lua 5.1 in `tools/lua-binary/`).

```
tools/
  fetch.mjs        downloads classic-world-db.zip, QuestieDB data/Forever + support,
                   wago.tools ItemSparse/ItemSubClass CSVs; verifies sizes/hashes
  parse-sql.mjs    streams classicmangos.sql, extracts only the needed INSERT blocks
                   (creature_loot_template, reference_loot_template,
                   gameobject_loot_template, skinning/pickpocketing, item_template,
                   creature_template, creature, gameobject) into JSON
  resolve-loot.mjs expands reference loot: mincountOrRef < 0 -> reference_loot_template
                   (recursive, groupid semantics: one item per group, chance split
                   across equal-chance group members); produces
                   item -> [{npc, chance, min, max, kind=drop|skin|pickpocket}]
                   and item -> [{object, chance}]
  spawns.mjs       npc -> spawns: QuestieDB NpcDB.spawns first (Forever coords);
                   fallback: cmangos `creature` world coords -> zone percent via
                   Era bounds + QuestieDB conversion.json, flagged approx=true
  names.mjs        item names/quality/class from Forever ItemSparse (fallback
                   item_template); npc names/levels/rank from creature_template
                   (QuestieDB corrections win where present)
  emit-lua.mjs     writes Woogle/Data/Items_<bucket>.lua, Npcs.lua, Objects.lua,
                   Index.lua as compact Lua literals; buckets by itemID/1000 so a
                   lookup loads one chunk (LoadAddOn of Woogle_Data_NN or string
                   tables parsed lazily)
  validate.mjs     spot-checks: Linen Cloth has >100 sources, Snapjaw Crocolisk has
                   spawns in Barrens, no dangling npc ids
```

Output shape (illustrative):

```lua
-- Data/Items_002.lua  (items 2000-2999)
Woogle_Items[2589] = { name="Linen Cloth", q=1, cls=7,
  drops = { {36,67.1}, {38,55.2}, {40,52.0}, ... },      -- {npcId, chance%}
  objs  = { {2843,2.1} },                                -- {objectId, chance%}
  skin  = nil, pick = nil }
-- Data/Npcs.lua
Woogle_Npcs[1152] = { name="Snapjaw Crocolisk", lvl={35,36}, rank=0, zone=17,
  spawns = { [1413]={{41.42,20.72},{41.35,19.11},...} } }  -- UiMapID -> {x,y} %
```

Estimated size: ~150k drop pairs ≈ 2–3 MB of Lua; acceptable (QuestieDB is 6 MB).
Licence consequence: the bundled data is GPLv3, so Woogle ships as **GPLv3** with the
CMaNGOS COPYRIGHT/LICENSE files included and credits in the UI.

---

## 4. Addon architecture

```
Woogle/
  Woogle.toc              Interface 16001; OptionalDeps: QuestieDB, AllTheThings, TomTom
  Woogle_Data/            (or Data/ inside) generated tables, load-on-demand chunks
  Core/Init.lua            namespace, SavedVariables (WoogleDB), slash /woogle /drop
  Core/Util.lua            item link parsing, coord helpers
  Providers/Provider.lua   interface (below) + aggregator
  Providers/Bundled.lua    primary: generated CMaNGOS+QuestieDB data
  Providers/QuestieDB.lua  optional runtime: ItemDB/NpcDB/DropDB (cross-check, l10n names)
  Providers/ATT.lua        optional runtime: AllTheThings.SearchForField
  Providers/FDJ.lua        optional runtime: ForeverDungeonJournal boss loot
  Providers/Recorded.lua   own loot observations
  Search/Index.lua         name index over Forever ItemSparse names (19k), prefix +
                           substring match, built async on login, cached per session
  UI/Frame.lua             window: search box, results, item header
  UI/DropList.lua          rows: NPC, level, zone, %, source badge (Classic / Forever / You)
  UI/Tooltip.lua           item tooltip "Dropped by" lines (TooltipDataProcessor)
  UI/MapPins.lua           WorldMap data provider for selected NPC's spawns
  UI/Waypoint.lua          TomTom / Questie handoff
  Recorder/LootRecorder.lua LOOT_OPENED + GetLootSourceInfo -> npc GUID -> counts
  Locales/
```

### Provider interface

```lua
provider:GetSourcesForItem(itemId)   -- { {npcId=, objectId=, chance=, kind=, source=, samples=}, ... }
provider:GetNpc(npcId)               -- { name=, minLevel=, maxLevel=, rank=, zone=, spawns={[uiMapId]={{x,y},...}} }
provider:SearchItems(query, limit)   -- { {itemId=, name=, quality=}, ... }
```

Aggregator merges by NPC, prefers chance from: recorded (≥20 samples) > QuestieDB
DropDB (Wowhead-derived) > CMaNGOS > sources without a number; every row keeps its
source badge.

### Client facts that shape the design

- Loot tables are server-side; no DB2 or API exposes them. Everything must be bundled.
- ~12,500 Forever items shipped with hidden stats; `C_Item.GetItemInfo` may be nil until
  discovered. Use bundled names first, `C_Item.RequestLoadItemDataByID` for icons/links.
- Modern APIs confirmed in installed Forever addons: `TooltipDataProcessor.AddTooltipPostCall`,
  `C_Map.GetBestMapForUnit`, `WorldMapFrame:SetMapID`, map pin data providers,
  `C_GameRules.IsGameRuleActive`, `## AllowLoadGameType: camelot`.
- Blizzard's user-waypoint API is reported unsupported on Forever; draw our own pins.
- Encounter Journal loot availability on Forever is unverified (M0 checks it).

---

## 4b. Status (2026-11-15)

**Done (M0 + M1):**
- `tools/` Node pipeline with no runtime deps: `fetch.mjs` → `extract.mjs` (0.8 s over the
  112 MB dump) → `build.mjs` (1 s) → `validate.mjs`. See `tools/README.md`.
- `Data/` generated: 24,456 items (19,325 from the Forever client incl. 2,829 new ids,
  5,131 Classic-only), 7,620 items with drop sources after pruning (210k pairs, 4.8 MB),
  10,384 NPCs (7,520 with Forever-converted spawn coordinates, 55k points), 647 loot
  objects, 231 instance areas. Validator checks structure plus known facts (Cruel Barb 20%
  from VanCleef, Linen Cloth >100 sources, Snapjaw Crocolisk in Stranglethorn, ...).
- Addon shell: `Woogle.toc`, `Core/Namespace.lua`, `Core/DB.lua` (decoders, farmable
  sort), `Core/Search.lua` (name/link/id search), `Core/Slash.lua` (`/woogle <query>`,
  `/woogle stats`), `UI/Tooltip.lua` (top 3 "Dropped by" lines).
- `tools/test-lua.mjs` runs the addon in the fengari Lua VM with a WoW API stub; all
  queries pass. In-game check of M1 passed on 2026-11-15 (no login slowdown, tooltips
  and `/woogle` work).

**Done (M2 + first part of M3), awaiting in-game check:**
- `UI/Window.lua`: movable window (`/woogle`, `/woogle <query>`, addon compartment),
  search box with 0.2 s debounce, item matches list, item header (icon, shift-click to
  link), tabs for Dropped by / Contained in / Skinned from / Pickpocketed, scrolling
  source list sorted farmable → located → chance, hover tooltips with per-zone spawn
  counts, click a row to pin spawns on the world map. Shift-clicking a bag item while
  the search box has focus searches that item.
- `UI/MapPins.xml` + `UI/MapPins.lua`: `MapCanvasDataProviderMixin` provider on
  `WorldMapFrame`; skull pins for mob spawns, diamond for objects, square for instance
  entrances (NPCs that only live inside an instance open the parent zone). "Clear map
  pins" button in the window.
- `/woogle chat <query>` keeps the old chat output.
- In-game check of the window and pins passed on 2026-11-15.
- v0.3: window is resizable (grip, min 480x480, size/position saved in `WoogleDB`);
  the source list grows with the window; sortable columns (Source, Lvl, Zone, Chance);
  zone dropdown (modern `WowStyle1DropdownTemplate` menu with counts), name filter box,
  "Hide friendly" toggle; sort and filter preferences persist. In-game check passed.
- v0.4: "Used In" tab listing every recipe that uses the item (2,519 recipes from the
  Forever client: 1,277 Classic, 935 new in Forever, 307 Season of Discovery leftovers that
  may not be obtainable). Columns become Recipe / Skill / Profession / Needs; the zone
  dropdown filters by profession; "Hide SoD" toggle; hover shows reagents, difficulty and
  the pattern item that teaches it; click looks up the crafted item. Learn-at skill comes
  from CMaNGOS trainers/pattern items (1,232 recipes); otherwise the yellow threshold is
  shown as "~N". In-game check passed.
- v0.5: "Created By" tab (2,009 craftable items) with recipe, reagent summary, skill,
  profession and output count; clicking a row opens the pattern/plans item that teaches
  it, so its drop sources are one click away. Back button (left of the search box) with a
  50-entry history covering searches, result clicks and recipe navigation; restores the
  previous search text and tab. Tabs pack left to right and only show when they have
  data. In-game check passed.
- v0.6: loot recorder (`Recorder/LootRecorder.lua`, account-wide in `WoogleDB.rec`).
  Records each looted corpse/object by source GUID: drops, skinning (new items on an
  already-looted corpse), pickpocket (Pick Pocket cast in the last 3 s) and gathering
  objects; reopened corpses are not counted twice; fishing is ignored. Keeps up to 40
  positions per mob per map, names/levels of mobs and names of items missing from the
  bundled data. Lookups merge it: your rate (corpses with the item / corpses looted)
  replaces the Classic rate after 10 corpses and shows in blue; mobs and items only you
  have seen become searchable; mobs without bundled coordinates get yours. Rates are per
  looted corpse, so mobs that often leave no loot read high. `/woogle recorder
  [on|off|reset]`. Simulated session passes in the VM test.
- v0.7: "My Loot" view (Items | My Loot switch at the top, `/woogle loot [mob]`). Lists
  every mob and node you have looted, most-looted first, searchable with the same exact >
  prefix > contains ranking (`Search.Rank`). Selecting one shows the items you got with
  Qty (average per drop), Seen (corpses with it / corpses looted) and Drop %, sortable,
  with Loot / Skinned / Pickpocket / Gathered tabs; header click pins it on the map; item
  click opens it in the Items view. Back button history spans both views. Fixed: the
  checkbox on Created By toggled "Hide friendly" instead of "Hide SoD".
  `tools/test-ui.mjs` now runs the real window code against mock frames. Awaiting
  in-game check.
- v0.8: renamed Dropper → Woogle (`Woogle.toc`, `WoogleDB`, `/woogle`, `/woo`; `/dropper`
  kept as an alias). Remaining with the game closed: run
  `node tools/migrate-from-dropper.mjs` (copies `SavedVariables/Dropper.lua` to
  `Woogle.lua`), then rename the `AddOns/Dropper` folder to `AddOns/Woogle`.

- v0.9: Quests view built (see 4c). `tools/corrections.mjs` applies QuestieDB's Forever
  corrections for quests, NPCs and objects (0 failures): 6,073 quests (1,829 Forever-new),
  15,824 NPCs (5,440 Forever-new; 10,042 with locations, up from 7,520), 7,358 named objects.
  Window: Items | My Loot | Quests; quest header (level, side, zone, classes, skill, New tag,
  click = pin starter); tabs Objectives (mobs/objects → map, items → item view), Givers,
  Chain (before/after, click to open), Rewards (Classic items/choices, money, reputation).
  Items view gains a Quests tab (starts / needed / reward / choice). Search ranks your
  faction's quests first, then by level. `/woogle quest <name|id>`, `/woogle chat quest ...`.
  Data grew 4.8 → 8.0 MB. Not done yet: recorder capture of quest rewards/givers for
  Forever-new quests. Awaiting in-game check.
- v0.10: vendors. CMaNGOS `npc_vendor` + `npc_vendor_template` (via
  `creature_template.VendorTemplateId`): 13,087 vendor/item pairs, 913 vendors, 1,788 items;
  958 limited-stock rows (count + restock time), 445 with a requirement from `conditions`
  turned into text ("Honored with Stormpike Guard", "after <quest>", "during a world event").
  Prices from the Forever client's ItemSparse BuyPrice/VendorStackCount. Items view gains a
  **Sold by** tab (Vendor | Stock | Zone | Price; your faction, then your current zone, then
  cheapest; "Hide other faction"; click = map pin). Tooltips add up to two "Sold by" lines
  (hidden while a merchant window is open); `/woogle chat` lists vendors.
  Merchant recorder: opening a vendor records its whole inventory (price, stack, limited,
  item/currency costs), its name and where you stood, into `WoogleDB.rec.vend`. Recorded
  prices replace Classic ones; a bundled vendor whose full (unfiltered) inventory you saw
  without the item is hidden, except limited items that may be sold out. Forever-new
  vendors and items appear from your visits. My Loot lists visited vendors with a
  **Sells** tab. Awaiting in-game check.
- v0.10.1: reputation discounts. The merchant window shows prices after your discount, so the
  recorder also saves your standing with the vendor (UnitReaction) and which character paid.
  A paid price that is the base price minus 5/10/15/20% at Friendly or better (or with no
  standing saved) counts as a discount: lists show the base price and the tooltip says
  "Name paid 90s at Honored (-10%)". The factor per standing is learned from your visits
  (`/woogle recorder` lists them) and gives an estimated base ("~") for items without one.
  A lower price at Neutral is a real Forever price change. In-game: Revered = 10% (Classic
  rule, not the 5/10/15/20% ladder).
- v0.11: window layout. Search box and results in a 270 px left sidebar that runs the full
  height; header, tabs, filters and the list on the right. Default 900x600 (min 780x420);
  sizes saved by the old layout are reset once. Tabs wrap onto a second row when the details
  panel is too narrow, and re-wrap on resize.
- v0.11.1: drag the divider to resize the sidebar (180 px up to whatever leaves 440 px for
  details; saved in WoogleDB.window.sidebar; double-click resets to 270). Row names no
  longer wrap onto a second line; they are cut off with "...".
- v0.11.2: word search. After exact / prefix / contains, a name also matches when every
  query word starts one of its words, in any order ("thick clam" -> Thick-shelled Clam,
  "gahrrons bottle" -> Empty Gahrron's Withering Bottle). Apostrophes are ignored and
  hyphens split words, so "thick shelled clam" is an exact match. Items, My Loot and Quests.
- v0.11.3: result tags. Items: "quest item" (Quest class, starts a quest, or an objective that
  only drops while on the quest), else "vendor" / "quest reward" / "crafted" / "no drops".
  Quests: chain position "(2nd of 7)" in results, Chain/Quests tabs, header and chat; same-named
  steps sorted in chain order. A link follows "next in chain" (or a single follow-up) when the
  next step has that one predecessor; side quests a step unlocks do not break it. 3,110 quests
  in chains of 2-19.
- v0.11.4: Quests view "Full Chain" tab (only for quests in a chain): every step in order
  with its ordinal (last one gold), the open quest highlighted "> name", quests leading into
  step 1 first and side quests a step unlocks indented under it. Click opens a step and keeps
  the tab. DB.GetQuestChainSteps(id).

## 4c. Plan: Quests view (built in v0.9 except the quest recorder)

Goal: a third view, **Quests**, next to Items and My Loot. Search quests by name with the
same ranking; the selected quest shows where it starts and ends (map pins), its level,
side and zone, its objectives, the chain before and after it, and its rewards. Every
mob, item and quest in it is clickable, and the back button covers all three views.

### Data sources (checked 2026-11-22)

| Source | What it gives | Coverage |
| --- | --- | --- |
| QuestieDB `data/Forever/foreverQuestDB.lua` (GPLv3) | name, starters/finishers (NPC, object, item), levels, race/class masks, objective text, objectives (kill, collect, object, reputation, kill credit), prerequisites, chain, zone | 4,244 quests, all Classic |
| QuestieDB `src/corrections/Forever/generated/foreverBaseQuest.lua` | Forever changes to Classic quests (levels, races, starters) | 1,738 entries |
| QuestieDB `.../traces/foreverQuestTraces.lua` | names, levels, objective text from ~2M player sessions | 1,467 Forever-new quests (90000+ ids) |
| QuestieDB `.../foreverQuestFixes.lua` | starters, finishers, objectives, zones, chains for Forever-new quests | 1,179 Forever-new quests |
| QuestieDB `.../traces/foreverQuestRelationTraces.lua` | chain/breadcrumb relations seen by players | all quests |
| CMaNGOS `quest_template` | item rewards (fixed + choice), money, reputation, spell, objective counts | 4,240 Classic quests |
| Forever client DB2 `QuestV2`, `QuestPOIBlob/Point`, `QuestLine*`, `QuestSort`, `QuestInfo` | the full quest id list (6,626), a few map markers, sort/category names | ids only, no names |
| Loot recorder, extended | rewards, giver/turn-in NPC and position, XP and money, as you play | Forever-new quests over time |

No open source has item rewards for Forever-new quests; the recorder fills that gap
(`QUEST_DETAIL` / `QUEST_COMPLETE`: `GetQuestID`, `GetQuestItemInfo`/`GetQuestItemLink` for
rewards and choices, `GetRewardMoney`, `GetRewardXP`, `UnitGUID("npc")` + player position).

### Pipeline (tools/)

1. `fetch.mjs`: add the quest DB, the three Forever correction files, the relation traces
   and QuestieDB's enum files (`src/corrections/enum/zones.lua`, race/class keys).
2. `quests.mjs`: run the correction providers in the fengari Lua VM (already a dev dep)
   with stub `QuestieLoader` modules supplying `questKeys` (incl. `_add`/`_remove`
   operations), `raceKeys`, `classKeys`, `sortKeys` and `zoneIDs`. Apply in QuestieDB's
   order: raw data → generated base → traces → authored fixes. Join CMaNGOS rewards.
3. `build.mjs`: emit `Data/Quests_NN.lua` (`Q[id]={name, level, reqLevel, side, zone,
   starts, ends, objectives, objectiveText, pre, next, rewards, choices, money, rep, origin}`),
   plus per-item `startsQuest` / `rewardedBy` / `neededFor` and per-NPC `startsQuests` /
   `endsQuests` back-references. Zone ids map to UiMap via the existing table.
4. `validate.mjs`: known quests (Hogger 176 starts at Marshal Dughan, An Ancient Grudge
   96395 in the Hall of Thanes), no dangling NPC/item/quest ids.

### Addon

- `Core/DB.lua`: `GetQuest`, `QuestsForItem`, `QuestsForNpc`; `Search.Rank` over quest names.
- Window: **Quests** button beside Items and My Loot; header (name, level, side, zone,
  "New in Forever" tag, click = pin start and end); tabs **Objectives** (kill targets → pin
  spawns, items → open in Items view), **Chain** (previous/next/breadcrumbs, click to open),
  **Rewards** (items, choices, money, reputation; recorded rewards in blue).
- Items view: new tabs **Quest Reward** and **Quest Item** (quests that reward or need the
  item); Starts-a-quest items link straight to the quest.
- Filters: side (Alliance/Horde/both), level range, zone; sorting by name, level, zone.
- Recorder: quest rewards and giver positions; `/woogle quest <name>` opens the view.

### Risks / open questions

- Running QuestieDB's correction files outside Questie depends on their helper modules;
  if a provider needs more than key tables, stub those too or skip that file and log it.
- Trace data is player-reported; QuestieDB marks some entries "unverified". Show them as is
  and tag Forever-new quests.
- Faction filtering needs race masks including Forever's Skyborne races (95/96).
- Size estimate: about 1.5–2 MB more Lua data.

**Known gaps / next:**
- 2,398 NPCs have no spawn coordinates (QuestieDB lacks them; e.g. summoned or
  instance-only mobs) and show "unknown location". Fallback: convert CMaNGOS world
  coordinates offline (needs per-map bounds; Forever DB2 `UiMapAssignment` is too sparse).
- Objects without QuestieDB spawns likewise show "unknown location".
- No search window yet (M2); chat output caps at 10 rows per section.
- Forever-new items (270000+) have no sources until M4 providers / recorder exist.
- Add GPL-3.0 licence text and CMaNGOS `COPYRIGHT.md` before publishing.

## 5. Milestones

**M0 — Spikes (1 day).** (a) Pipeline: parse the SQL, resolve references for Linen
Cloth and a world-drop green, confirm numbers against a known reference. (b) In-game:
tooltip post-call, a test map pin, `/dump EJ_GetNumTiers()`, item name resolution for a
hidden item, QuestieDB/ATT globals present.

**M1 — Pipeline v1 + bundled provider.** Generator emits Items/Npcs/Objects/Index;
addon loads chunks lazily; `/woogle <name|link|id>` prints sources to chat.

**M2 — Search UI.** Window with search bar (prefix/substring, quality colours, icons
when cached), result list, "Dropped by" / "Contained in" / "Skinned from" tabs sorted by
chance, zone per NPC, click → open zone map with pins. Shift-click links into the box.

**M3 — Tooltips and map.** Configurable "Dropped by" tooltip lines, pins for all spawns
of the selected NPC, TomTom/Questie waypoint handoff, minimap/addon-compartment button.

**M4 — Forever-new content.** ATT and FDJ runtime providers; optional ForeverDB.net
dungeon import with credit line; badges "Classic data" vs "Forever".

**M5 — Recorder + sharing.** Record own loot per NPC with spawn position; show "seen by
you n/kills"; `/woogle export` string; consider contributing to foreverdroprate.com or
QuestieDB traces.

**M6 — Polish and release.** Settings, locales (QuestieDB `l10n` when present), perf,
GPLv3 packaging with CMaNGOS/QuestieDB credits, CurseForge.

---

## 6. Open decisions

1. **Generator language**: Node (available now) vs QuestieDB's bundled Lua 5.1.
2. **Chunking**: separate load-on-demand sub-addons vs one addon with string-encoded
   tables decoded lazily (QuestieDB uses the latter).
3. **CMaNGOS vs VMaNGOS** as the loot base (or merge, flagging disagreements).
4. **ForeverDungeonJournal** data: runtime read, ask author, or skip.
5. **ForeverDB.net key / foreverdroprate.com data request**: worth the credit line?

---

## 7. References

- CMaNGOS classic-db (GPLv3): https://github.com/cmangos/classic-db — releases: `classic-world-db.zip`, `classic-sqlite-db.zip`
- CMaNGOS loot schema: https://github.com/cmangos/issues/wiki/Creature-loot-exemples
- VMaNGOS: https://github.com/vmangos/core · Elysium 1.12 DB: https://github.com/nerbos/database
- QuestieDB: https://github.com/Questie/QuestieDB (`docs/api.md`, `docs/forever.md`, `data/Forever/conversion.json`)
- wago.tools builds (`wowf`): https://wago.tools/api/builds · CSV: `https://wago.tools/db2/ItemSparse/csv?build=1.60.1.70938`
- AllTheThings (MIT): https://github.com/DFortun81/AllTheThings (`db/Camelot`)
- ForeverDB.net API terms: https://foreverdb.net/developers
- foreverdroprate.com (Blackthornes Farmer data) · foreverdb.app uploader (MIT): https://foreverdb.app/en/info/uploader
- Forever addon API references: https://github.com/Atraeau/WoW-Addons · https://github.com/zmarotrix/ForeverAPI
- Comparable addons: Loot Codex (Classic), Forever Guide, Lootwise (GPLv2), vanThosDB, What Dropped?, Questie Drop Sources (MIT, https://github.com/byWulf/wow-questie-drop-sources)
