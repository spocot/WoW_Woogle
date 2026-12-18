# Features done

What has been built, newest first, by the date it was committed. Numbers in parentheses are idea
numbers from `IMPROVEMENTS.md` (kept there, so the two files can be read side by side); entries
without one were built outside the backlog. Open ideas, and what is still open on partly done ones,
stay in `IMPROVEMENTS.md`.

## Next release (not released yet)

Built on branch `feature/next-release` after 0.14.0.

### 2026-12-18

- **Ctrl-click to try on**: an item anywhere in Woogle's window (a result, a row, the header) opens in
  the dressing room on Ctrl-click, as in your bags; Shift-click still links it in chat (the game's own
  modified-click bindings, `UI.itemModifiedClick`). Something you can't wear opens as a plain click.
- **Setup, What's new and Options in the window**: a first-time setup (`UI/Welcome.lua`: what Woogle
  does, then tooltips, recording and the window, whose choices set the real options, then commands
  and where everything is; `/woogle welcome`); after an update a popup with what's new since the
  version last seen (option `whatsNew`); two pages over the window, opened from icons at the bottom
  of the view strip: **What's new** (every version's changes, `UI/Changelog.lua`, `UI/NewsPage.lua`,
  `/woogle news`) and **Options** (the same options as the game's page, `UI/OptionsPage.lua`: both are
  built from one list, `Options.Spec`).
- **Woogle's own data source** (21): `/woogle export` copies the recorder's data, without character
  names, times, lists, settings or other players' data, into the **Woogle Export** companion addon
  (`Woogle_Export/`, load-on-demand, its own SavedVariables file, `Recorder/Export.lua`), with an
  anonymous submitter id. `tools/woogle-source.mjs` adds up a folder of those files (one per
  submitter: the newest export wins; no id: the file name) into `tools/woogle-source.json`, and
  `build.mjs` merges it last: two submitters agreeing take over (quest rewards, money, experience,
  vendor prices, removing an unlimited item two saw missing from a whole inventory); drop rates add
  up every submitter's corpses and finds and replace Classic's from 100 corpses in all; one fills gaps (rewards with unknown counts, "?" chances from 10 corpses, items
  vendors sell, qualities, positions, new NPCs, items and quests). Limited stock, conditions, events,
  quest-only drops and world drops are never overridden. Packaged as a second folder (`.pkgmeta`
  move-folders, `package.mjs`).
- **Prices per vendor and source disagreements** (63, 64): an item whose vendors differ (price, cost,
  or the reputation it needs) keeps each vendor's own (`VendorCosts.lua` `VV`): 14 Forever items need
  a faction's Alliance half at one vendor and its Horde half at another, and are now rewards of both
  factions, each vendor showing its own requirement. The build counts where its sources disagree
  (AllTheThings' price against the client's, CMaNGOS's NPC flags against QuestieDB's, a standing)
  with examples in `build-summary.json`; `validate.mjs` prints the counts.
- **Services and flight masters** (37, 10): NPCs know their services (flight master, innkeeper, repairs,
  banker, auctioneer, stable master, spirit healer, battlemaster; NPC field 8 from CMaNGOS's and
  QuestieDB's NPC flags together, and titles). The NPCs view's filter lists each, nearest first ("the
  nearest repair"); an NPC's header names them; a zone's NPCs say "Innkeeper",
  "Armorer (repairs)" (`DB.HasService`, `DB.ServiceNpcs`, `DB.NearestService`, `DB.WorldPoint`).
  Respawn times from two minutes up read in minutes.
- **Events view** (59): every world event, on now first, then the soonest, with when it is on and
  how long is left, from the game's calendar (`C_Calendar`, matched by name); events it doesn't show
  go by Classic's schedule (CMaNGOS game_event and game_event_time, `Events.lua` `ET`), and say so.
  Tabs for what each brings: NPCs, quests, items and objects (`DB.GetEvents`, `DB.EventWindow`,
  `DB.EventMembers`). Filters: on now, within 30 days. Header click: the calendar. `/woogle events`.

### 2026-12-17

- **Mob details** (62): an NPC's header says its creature type and, for open-world mobs, how long it
  takes to respawn ("respawns 90 min - 2.5 h"); a new **Abilities** tab lists what it is immune to
  (stun, fear, mind control, fire, ...) and the spells it casts, each with the game's tooltip. Mob
  tooltips say "Immune: Stun, Fear" and when a rare comes back (option "Immunities and respawns on
  mobs", `tipMobDetails`). Classic's data (CMaNGOS creature_template immune masks, spell lists,
  spawn times; `Data/MobDetails.lua`, `DB.GetMobDetails`, `DB.FormatRespawn`); none for NPCs new in Forever.
- **Item sets** (56): a piece of a set gets a **Set** tab in Items: every piece with where it comes
  from and whether you have it (bags, bank or worn), then the set bonuses, green once you have enough
  pieces, and "Dreadmist Raiment: 8 pieces, 2 yours". 219 sets from the Forever client's ItemSet and
  ItemSetSpell tables (Forever's reworked bonuses too, e.g. Defias Leather), the values filled in at
  build time; for the few left (proc chances, durations) the game's own text (`DB.GetItemSet`,
  `DB.ItemSetOf`, `Data/ItemSets.lua`).
- **Bosses and drops in the Zones view** (57, 8): a dungeon or raid's **Bosses** tab lists its bosses
  in fight order (the Forever client's DungeonEncounter table, matched to NPCs by name; events like
  The Seven by name only), each with how many of the place's notable drops are its own; click one for
  its loot in NPCs. The header says the level to enter and any key (Onyxia's Drakefire Amulet), and
  the tab notes shortcut quests (Molten Core's window), from CMaNGOS's entry rules. Every zone and
  instance gets a **Drops** tab: Uncommon or better items its mobs drop that belong to the place
  (most of their droppers are here, or 5% or more), bosses in orange (`DB.InstanceInfo`,
  `DB.ZoneDrops`, Instances.lua fields 4 and 5). Hunter pets (55) put off.
- **Data refresh**: Forever client build 1.60.1.71427 (was 71346), AllTheThings 5.5.8 (was 5.5.5),
  Classic Era 1.15.9.71313 for telling recipes apart, QuestieDB's latest Forever data: 14 more quests,
  10 more NPCs, 6 more recipes, about 530 more drops; CMaNGOS classic-db unchanged.
- **More Forever items and quest rewards from AllTheThings**: about 1,300 Forever items the client's
  item tables don't name yet (added by hotfix) are now in Woogle when AllTheThings lists them and
  QuestieDB names them (e.g. Operator's Gloves); their quality comes from the game. Quests get the
  rewards Forever added that the open data lacks (about 720, e.g. Gyrodrillmatic Excavationators,
  Wanted: "Hogger"), and new items the mobs AllTheThings says drop them (`att.mjs`, `build.mjs`).
- **My Data names quest rewards**: rewards Woogle's data doesn't have keep their name and quality
  from the quest window; ones recorded before are named by asking the game.

### 2026-12-15

- **My Data** (was My Loot; 41): everything the recorder captured, whether or not Woogle's data has it
  (`Core/MyData.lua`, pure: `MyData.Search`, `Totals`).
  - Types: NPCs, looted mobs, items, quests, nodes and chests, vendors, fishing. "All activity" is
    everything, what you came across last (hovering counts) at the top; it keeps up while the window
    is open (`UI.mineTick`). Filter: Not in Woogle's data.
  - Pages of their own for items (where you got it with your own rates, who sold it, quests that gave
    it) and quests (rewards, experience, giver and ender as you saw them); NPCs say when you first and
    last saw them. Nothing selected: an overview with a count per type.
  - Right-click, Forget this: deletes one thing from the record (`Recorder.Forget`).
  - The recorder keeps a log of what you come across (`rec.seen`, `Recorder.See`: every NPC targeted,
    moused over or whose nameplate shows, every item looted, carried, on sale or offered; one number
    each, first and last time), and every quest, not only Forever's. Drop counts stay per source, as
    before: an item's rate needs the corpses that didn't have it. Option: Record what you come across.
- **Experience rounded as the client does** (`DB.RoundXP`), checked against amounts seen in game.
- **Quests: what can I do now** (11, 33, 35), filters of every quest:
  - Available now (`questAvailable` in `Core/DB.lua`): your faction, class, level and profession
    skill, not in your log or completed, every quest before it done (`DB.QuestUnlocked`), and
    neither what it leads to done nor, for a breadcrumb, its target picked up. World event quests
    are left out. Nothing typed: the zone you are in first (`QuestLog.byZone`).
  - Reward: gear your class can use, or a slot or weapon type of it. Reputation: quests that raise
    a faction (`DB.QuestFactions`). My level now leaves out other classes' quests.
- **Quest experience**: in the Rewards panel, the quest tooltip and `/woogle quest`, with what you
  would get at your level (`DB.QuestXP`), for 3,492 quests: the full Classic amount, worked out in the
  build from CMaNGOS's money paid at the level cap (`Data/QuestXP.lua`). The recorder adds it for
  Forever's own quests, and what you saw wins. A list of quests can go by "Most XP first".
- **Who can take a quest** (`Data/QuestLimits.lua`, from QuestieDB, 1,240 quests): races (also in the
  quest's header), quests that rule each other out, reputation needed, highest level, a spell you must
  or must not know. Available now follows them.
- **Quests as their giver showed them** (13): the recorder keeps the rewards (choices, counts,
  money), giver and ender of quests new or changed in Forever from the quest window
  (`Recorder.RecordQuest`, `WoogleDB.rec.quests`): no open data has the item rewards of 1,608 of
  the 1,872 new ones. `DB.GetQuest` merges them in ("as you saw them"), items and NPCs list them,
  and quests the data doesn't know at all can be searched and opened.
- **Items: required level and kinds** (27, 29): the My level checkbox is now a Level filter (up to
  my level, my last 10 levels, the next 5 or 10: `DB.ITEM_LEVEL_WINDOWS`), and the slot dropdown
  also has consumables, trade goods, recipes per profession, mounts, pets, keys and quest items.
- **Spells: not learned yet, learnable now, already learned** (44): `DB.IsSpellKnown`,
  `DB.CanLearnSpell` (class and level, or your skill in the profession, `DB.MySkills`).
- **View strip**: an icon per view down the window's left edge (`UI.NAV`, `UI.buildNav`,
  `Theme.NavButton`) instead of ten buttons along the top: All and the database views, then My Loot
  and Lists; a tooltip names each, and the view shown is marked. Room for more views.
- **New window layout**: a title bar with the view's icon and name (`UI.buildBars`; Clear map pins
  is a small icon there), the sidebar and the details each in a framed box with the selection's name
  in a tinted heading (`UI.buildBoxes`, `Theme.Section`), a bottom bar with the version and, on
  hover, the data sources. Lists have every other row tinted (`Theme.Stripe`), drop chances a thin
  bar against the list's best (`UI.chanceBar`), and tabs are text with a line under the one chosen
  (`Theme.Tab`).
- **Recent lookups**: a view with nothing selected says what to do and lists the last eight things
  you looked up in it (`UI.noteRecent`, `WoogleDB.ui.recent`); the All page lists them for every
  kind while nothing is typed.
- **Filters in every view** (40, 46 in part): one strip for all sidebars (`UI/FilterStrip.lua`,
  `UI.buildStrip`): a Filters button with how many are on, a tag per filter (a click takes it off),
  the controls folded away until you open them (remembered per view), and Clear. New filters:
  - NPCs: rank (elites, rares, bosses) apart from what they do, place (your zone, dungeons and
    raids, open world), New.
  - Quests: My zone, My level (`DB.FilterQuests`, `DB.GreyLevel`; quests without a known level
    pass), New, Hide completed; "In my quest log" is a checkbox above the filters.
  - Zones: continent, My level. Objects: place, Starts a quest, New. Spells: how it is learned, My
    level, New. Factions: gained by quests, your standing. My Loot: My zone. Lists: what they hold,
    Tracked, Unfinished.
  - An id typed in Objects or Spells finds its entry whatever the filters, as in Items.
- **Classic theme recoloured** ("stone and gold"): charcoal and cool grey, the game's yellow only
  for titles and what is selected. Every theme has a line colour of its own (`line`: lines, tags,
  headings, the highlighted row), also a Custom colour.

### 2026-12-14

- **Memory, phase 2** (49-53): what Woogle keeps after use, measured with `/woogle mem`.
  - Slimmer search indexes (49): the item and NPC search indexes are parallel lists (ids,
    lower-case names, a normalized name only where punctuation makes it differ) instead of a table
    per entry (about 40,000 of them), and scoring builds no strings per entry.
  - Release indexes when idle (50): five minutes after the window closes (`UI.INDEX_RELEASE_DELAY`)
    the lazy indexes go too (`DB.ReleaseIndexes`: zones, quest chains and objectives, objects,
    spells, factions, trainer lists, vendor and loot sets, other players' data;
    `Search.ReleaseIndexes`: item, NPC and quest search), built again on first use.
    `/woogle mem clear` releases them as well, and `/woogle mem` says when the automatic cleanup
    runs next ("auto-cleanup: caches in 0:42, indexes in 4:42 (window closed 0:18 ago; ...)",
    `UI.CleanupStatus`).
  - No freeze on the first search: an All search needs every index, which took about a second to
    build after they were released. The page now shows "Searching..." and builds them in slices of
    about 10 ms per frame (`Search.Prepare`, `DB.RunInSlices`, `DB.Pause`), starting when the page
    opens. The work itself is about half: the zone index checks a spawn only against the subzone
    outlines near it (a grid), plain names aren't normalized, and names sort letter by letter.
  - `/woogle mem` no longer runs a full garbage collection (it covers every addon and froze the
    game): `/woogle mem full` does, as does `clear`.
  - Sparse item fields (52): item rows stop at field 15; fields 16-28 (vendors, price, fishing,
    containers, disenchanting, events, pools, origin, slot, classes) are one table per field
    (`WoogleData.itemX`), so only the items that have them pay (about 3.4 MB less at login; the
    data files are about 10% smaller too).
  - Lighter spawns (51): decoded spawn points are flat lists (x1, y1, x2, y2, ...), not a table
    per point (`DB.PointCount`).
  - Fewer short-lived tables (53, tooltips): the game redraws an item tooltip about once a second
    while you hover it; Woogle's lines for it are kept for two seconds and replayed, so a hover no
    longer builds the item, its sorted sources and their NPCs again each time.

## 0.14.0 (released 2026-12-13)

Built on branch `feature/objects-spells` (and the branches merged into it) after 0.13.0, then on
`master` for the release; the player-facing summary is `RELEASE_NOTES.md`.

### 2026-12-13

- **Rewards columns**: the Factions Rewards tab widens Standing and Price (`UI.COL_MODE`; other
  tabs keep `COL`'s widths), and Price shows item and currency costs, not only gold.
- **Quests filters**: in All quests, the Kind dropdown sits beside the scope dropdown and "Only
  next in chain" at the bottom right, across from the count.
- **Data refresh**: every input downloaded again (`npm run refresh`), on the Forever client build
  1.60.1.71346 (was 1.60.1.71309): 16 more Forever quests, 7 more NPCs and objects, 35 more items
  with a source. QuestieDB no longer marks the Craftsman's Writ quests repeatable (150 quests),
  and its traces correct rewards such as WANTED: "Hogger" (+100 Stormwind, was +250).
- **AllTheThings vendor data**: AllTheThings' WoW: Forever database (MIT, `db/Camelot` at a
  pinned tag) is a new pipeline input (`fetch.mjs`, `att.mjs`): the vendor items the open data
  lacks, with their cost in items or currency and the reputation they need. `build.mjs` adds 59
  vendor entries (item field 16), 75 item costs (`Data/VendorCosts.lua`) and the vendor-gated
  Forever reputation rewards (RR entries), e.g. Barkskin Burrow's
  quartermaster Dala Fairmaw and Barkskin Satchel for 15 Deadwood Tribal Beads at Honored. Sold by
  shows item and currency costs (`DB.ParseVendorCost`, currency names from the client,
  `DB.CurrencyName`). Credited like the other sources, in `CREDITS.md` (with its MIT notice),
  `README.md` and `CURSEFORGE.md`, not per row.

### 2026-12-12

- **Reputation rewards** (58): a Rewards tab in the Factions view: every item that needs a
  standing with the faction (493 items in 25 factions, Forever's own factions included), lowest
  standing first, with the vendor that sells it and its price; the ones your standing allows are
  ticked. An item's page says the standing it needs. Data: the client's ItemSparse MinFactionID /
  MinReputation, CMaNGOS `item_template` for items the client lacks (`Data/Factions.lua` RR;
  `DB.GetFactionRewards`, `DB.GetItemRep`); a "With rewards" filter in the sidebar.
  - Requirements from vendor visits: many Forever rewards (Barkskin Burrow's, for one) have no
    requirement in the client's item data, so the recorder reads "Requires <faction> - <standing>"
    from merchant tooltips (`Recorder.ParseRepLine`, vendor item `e.q`, `Recorder.RepRequirements`)
    and sync shares it (`Sync.FORMAT` 2); those rows say "seen" (yours) or "shared".
- **Phase 1 filters and quick wins** (12, 16, 25, 26, 34, 36, 39, 43, 46 in part, 60):
  - Items: a source filter (dropped, world drop, vendor, quest reward, crafted, chests and nodes,
    fished, container, disenchanting; `DB.ITEM_SOURCES`) and a minimum quality, which also list
    with no text; a Clear button whose tooltip names the filters that are on (`ItemFilter.active`).
  - NPCs: Trainers as a submenu by kind (`DB.TrainerKinds`, `DB.TrainerKindInfo`, filter
    `trainer:<code>`), Elites and Rares apart (`DB.IsElite`, `DB.IsRare`), Mobs at my level
    (`DB.IsMobForLevel`), Hide other faction.
  - Quests: a Kind filter for All quests (My class quests from the class mask, dungeon, raid,
    group, repeatable; `DB.QuestIsKind`, `DB.QuestsOfKind`), listing with no text; an exact name or
    id always shows.
  - The quest header pins the whole quest: start, objectives (an item's best source) and turn-in
    (`Lists.QuestTargets`).
  - Recipe tooltips say where to get the recipe item (`DB.ItemSourceLines`).
  - My Loot: minimum corpses (any, 5, 10, 25, 50).
- **`/woogle help`**: one command per line in groups (Search, Open a view, Lists, Settings and
  info), from the `HELP` table in `Core/Slash.lua`, instead of one long line.
- **Memory report and cache emptying** (47, 48): `/woogle mem [clear]` shows Woogle's memory
  before and after a full garbage collection, the decode caches and the indexes built
  (`DB.MemoryStats`, `Search.MemoryStats`); the decode caches (`DB.ClearCaches`) are emptied a
  minute after the window closes and every ten minutes while it stays closed.
- **Item filters**: the Items sidebar filters by slot or weapon type, armor type, My level and My
  class (item fields 27 slot, 28 class mask; `DB.ItemMatches`, `DB.ItemUsableBy`); a slot with no
  text lists every item of it with a known source, highest required level first (`DB.FilterItems`).
- **Forever trainers**: about 100 trainers new in Forever (Shen'dar Village and others) that have
  no known spell list count as trainers (Trainers filter, header label, book icon); their Trains
  tab says so and links to their class's or profession's spells in Spells (`trainer.noList`).

### 2026-12-10

- **Everyday mobs first**: in Dropped by, World drop and tooltips a rare or a mob with one or two
  spawn points sorts as a tenth of its chance (`DB.SortChance`), and one-spawn mobs say
  "(1 spawn)"; option `everydayFirst`.
- **Reputation grinding** (9): kill reputation from CMaNGOS `creature_onkill_reputation` (NPC
  field 15): "+5 Timbermaw Hold, up to Honored" on mob tooltips (option `tipRep`) and NPC pages,
  and the Factions view (`/woogle rep`): every faction with your standing, the mobs that give
  reputation per kill and the quests that reward it.
- **Quest faction markers**: the Quests sidebar's blue A / red H before the zone in every quest
  list (item, NPC, object, spell and faction Quests tabs, lists, the Chain panel).
- **Quest log grouping**: group your log by the game's headers, by turn-in zone or by objective
  zone (`DB.QuestZones`, `QuestLog.groups`).

### 2026-12-09

- **Subzones** (8, in part): outlined subzones (from the world map's explored-area overlays) are
  pages of their own in the Zones view, with a Subzones tab on each zone, a sidebar filter, and
  search in Zones and All; smaller spots open the page they lie in.
- **Map pins**: drawn above quest markers, a coloured ring on a dark disc, and a ripple when
  Woogle pins them; a subzone gets a star pin.
- **Lists, phases 2 and 3** (24):
  - The list tracker frame (`UI/Tracker.lua`, "Track while playing", `/woogle tracker`) and "Show
    on map" per list (`Lists.MapTargets`, `Map.ShowMany`).
  - "Share..." shows a list as a text string, Import makes it again (`Lists.Export` /
    `Lists.Import`).
  - Objects and spells on lists.
- **Objects view**: every chest, herb, mining vein and quest object, browsable by kind, with its
  contents, spawns and quests.
- **Spells view**: trainer spells and recipes, by class or profession, with trainers, what a
  recipe makes and the quests that teach a spell.
- **New and SoD marks**: names new in Forever or from Season of Discovery are marked everywhere,
  with Hide SoD on the Items and Spells sidebars and in Created By.

### 2026-12-08

- **Themes**: presets and a custom theme, fonts, opacity, classic or flat controls
  (`UI/Theme.lua`); flat boxes, checkboxes, dropdowns, back and close buttons, scroll bars.
- **All search**: one box across items, quests, NPCs, spells, objects, zones, factions and lists
  (`Search.All`, `UI/SearchPage.lua`), and "I'm Feeling Lucky" (`/woogle lucky`).
- **NPC view, kill quests** (6): an NPC's Quests tab lists the quests that have you kill it.
- **Quest graph**: every quest linked to the selected one in one browsable graph
  (`UI/QuestGraph.lua`), with faction, class and Hide completed filters.

## 0.13.0 (released 2026-12-07)

Betas 1-4 on 2026-12-04 and 2026-12-05.

### 2026-12-07

- **Lists, phase 1** (24): your own lists of items, quests and NPCs (`Core/Lists.lua`, the Lists
  view): "+ List" and "Add to list" in right-click menus, item goals with counts, quest status, a
  tooltip line, `/woogle add`.
- **Click to look up** (17): `UI/Lookup.lua`: the chosen key (Alt by default) with the left button
  opens an item or quest from bags, bank, character sheet, loot, merchant, chat links, the quest
  log and the tracker.
- **Only next in chain** (`DB.QuestUnlocked`): quest lists hide completed quests and ones whose
  earlier steps you haven't done.

### 2026-12-05

- **Zone guide, phase 1** (8): the Zones view: quests, mobs, NPCs with a role, gathering and
  fishing per zone or instance, lowest level first with your zone on top.
- **Forever item sources** from QuestieDB (who drops, sells or rewards Forever items; "?" chances
  until your loot gives a rate).

### 2026-12-04

- **Quest log in the Quests view**: quest markers (Dungeon, Raid, Group, Repeatable) and a
  filterable quest log scope.
- **Loot pools for world drops** (23): shared world-drop tables (CMaNGOS reference tables 10+ mobs
  roll on, 308 pools) are stored once in `Data/Pools.lua` instead of on every mob, so no source
  list is pruned any more.
  - The World drop tab lists every mob of an item's pools (distance, zone filter, rates); the
    NPCs view shows "Also rolls on: ..." pool rows that list the pool's items.
  - A mob's chance is worked out at runtime: `gate * (1 - (1 - chanceInPool) ^ rolls)`, which
    `build.mjs` checks against the full expansion.
  - Rates per pool without new recording or sync changes: `Core/DB.lua` sums the per-mob counts
    over an item's pool mobs and scales the World drop rows by seen / expected
    (`DB.POOL_PRIOR`, `DB.POOL_MIN_EXPECTED`).
  - Why: expanding the reference tables gave 1,170,000 item-mob pairs against 132,000 direct
    ones; as pools they are 55,550 rows. Without pruning the data is 9.6 MB (8.9 MB pruned before).
- **Shared drop rates, in-game sync** (21): `Recorder/Sync.lua` shares recorder data between
  players over hidden addon messages, with a version check (design in `SYNC_DESIGN.md`). Other
  players' rates show in teal. The export to merge rates into the bundled data is open.

### 2026-12-02

- **Options page**: Options > AddOns, tooltip, window and recorder settings.
- **NPC view** (6): search any NPC: what it drops, sells, trains and offers as quests, and where
  it stands.
- **Trainers** (7): which trainer teaches a recipe or spell, and where; "Learned from a trainer"
  in Created By lists them.
- **Fished in** (1): a tab listing the zones and subzones where an item is fished, with chances.
  The recorder logs your own catches per zone (My Loot "Fishing: <zone>").
- **Contained in items / Contents** (2): what is inside a clam, lockbox or sack, and in reverse
  which containers an item comes from.
- **Disenchants into / Disenchanted from** (3): the materials each item gives, and which items
  give a material (as groups: quality, weapon or armor, item level).
- **World event items** (4): items, vendors, NPCs and quests that only exist during an event are
  marked ("Hallow's End only").
- **My Loot filters**: by type and by time, and a sort.

### 2026-12-01

- **Sort by distance** (5): a Dist column from your position to every spawn, nearest sources
  first.

## 0.12.0 and earlier (2026-11-15 to 2026-12-01)

Before the backlog in `IMPROVEMENTS.md` existed. 0.12.0 was the first CurseForge release
(2026-12-01).

- 2026-12-01: required level and your progress in quest chains; quest details as a grid of panels;
  a minimap button and the Woogle icon.
- 2026-11-29: vendors (Sold by tab, tooltip lines, the merchant recorder, reputation discounts
  told apart from price changes); search and results in a resizable left sidebar; words matched
  anywhere in a name; quest items tagged in results; the Full Chain tab; CurseForge and GitHub
  release setup.
- 2026-11-22: renamed from Dropper to Woogle; the Quests view; Forever-new NPCs and objects.
- 2026-11-19 to 2026-11-20: the Used In and Created By tabs, back-button history; the loot
  recorder, merged into lookups; the My Loot view.
- 2026-11-15: the data pipeline, bundled loot data and the search window, resizable, with
  sortable columns and zone, name and friendly filters.
