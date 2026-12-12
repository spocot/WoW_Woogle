# Features done

What has been built from the backlog in `IMPROVEMENTS.md` (idea numbers kept, so the two files
can be read side by side), and what was built outside it. Open ideas, and what is still open on
partly done ones, stay in `IMPROVEMENTS.md`.

**Released** = in a published version; **Branch** = committed, not released yet (branch
`feature/objects-spells` and the branches under it, as of 2026-12-10).

## From the backlog

### New ways to get items

1. **Fished in** (Released, 0.13.0). A tab listing the zones and subzones where an item is
   fished, with chances. The recorder logs your own catches per zone (My Loot "Fishing: <zone>").
2. **Contained in items / Contents** (Released, 0.13.0). What is inside a clam, lockbox or sack,
   and in reverse which containers an item comes from.
3. **Disenchants into / Disenchanted from** (Released, 0.13.0). The materials each item gives,
   and which items give a material (as groups: quality, weapon or armor, item level).
4. **World event items** (Released, 0.13.0). Items, vendors, NPCs and quests that only exist
   during an event are marked ("Hallow's End only").

### Places and NPCs

5. **Sort by distance** (Released, 0.13.0). Dist column from your position to every spawn,
   nearest sources first.
6. **NPC view** (Released, 0.13.0). Search any NPC: what it drops, sells, trains and offers as
   quests, where it stands, and the quests that have you kill it (Branch).
7. **Trainers** (Released, 0.13.0). Which trainer teaches a recipe or spell, and where; "Learned
   from a trainer" in Created By lists them.
8. **Zone guide, phase 1** (Released, 0.13.0). The Zones view: quests, mobs, NPCs with a role,
   gathering and fishing per zone or instance, lowest level first with your zone on top.
   **Subzones** (Branch): outlined subzones (from the world map's explored-area overlays) are
   pages of their own, a Subzones tab on each zone, a sidebar filter, and search in Zones and
   All; smaller spots open the page they lie in. The rest of idea 8 is open.
9. **Reputation grinding** (Branch). Kill reputation from CMaNGOS `creature_onkill_reputation`
   (NPC field 15): "+5 Timbermaw Hold, up to Honored" on mob tooltips (option `tipRep`) and NPC
   pages, and the Factions view (`/woogle rep`): every faction with your standing, the mobs that
   give reputation per kill and the quests that reward it.

### Convenience

17. **Click to look up** (Released, 0.13.0). `UI/Lookup.lua`: the chosen key (Alt by default)
    with the left button opens an item or quest from bags, bank, character sheet, loot, merchant,
    chat links, the quest log and the tracker.
21. **Shared drop rates, in-game sync** (Released, 0.13.0). `Recorder/Sync.lua` shares recorder
    data between players over hidden addon messages, with a version check (design in
    `SYNC_DESIGN.md`). Other players' rates show in teal. The export to merge rates into the
    bundled data is open.
24. **Lists**:
    - Phase 1 (Released, 0.13.0): your own lists of items, quests and NPCs (`Core/Lists.lua`,
      the Lists view): "+ List" and "Add to list" in right-click menus, item goals with counts,
      quest status, a tooltip line, `/woogle add`.
    - Objects and spells on lists (Branch).
    - Phase 2 (Branch): the list tracker frame (`UI/Tracker.lua`, "Track while playing",
      `/woogle tracker`) and "Show on map" per list (`Lists.MapTargets`, `Map.ShowMany`).
    - Phase 3 (Branch): "Share..." shows a list as a text string, Import makes it again
      (`Lists.Export` / `Lists.Import`).
    - Sharing over the sync channel is open.

### Data layout

23. **Loot pools for world drops** (Released, 0.13.0). Shared world-drop tables (CMaNGOS
    reference tables 10+ mobs roll on, 308 pools) are stored once in `Data/Pools.lua` instead of
    on every mob, so no source list is pruned any more.
    - The World drop tab lists every mob of an item's pools (distance, zone filter, rates); the
      NPCs view shows "Also rolls on: ..." pool rows that list the pool's items.
    - A mob's chance is worked out at runtime: `gate * (1 - (1 - chanceInPool) ^ rolls)`, which
      `build.mjs` checks against the full expansion.
    - Rates per pool without new recording or sync changes: `Core/DB.lua` sums the per-mob counts
      over an item's pool mobs and scales the World drop rows by seen / expected
      (`DB.POOL_PRIOR`, `DB.POOL_MIN_EXPECTED`).
    - Why: expanding the reference tables gave 1,170,000 item-mob pairs against 132,000 direct
      ones; as pools they are 55,550 rows. Without pruning the data is 9.6 MB (8.9 MB pruned before).

## Built outside the backlog

- **Options page** (Released, 0.13.0): Options > AddOns, tooltip, window and recorder settings.
- **Quest log in the Quests view** (Released, 0.13.0): quest markers and a filterable quest log
  scope; "Only next in chain" (`DB.QuestUnlocked`).
- **Quest log grouping** (Branch): group your log by the game's headers, by turn-in zone or by
  objective zone (`DB.QuestZones`, `QuestLog.groups`).
- **Quest graph** (Branch): every quest linked to the selected one in one browsable graph
  (`UI/QuestGraph.lua`), with faction, class and Hide completed filters.
- **All search** (Branch): one box across items, quests, NPCs, spells, objects, zones, factions and lists
  (`Search.All`, `UI/SearchPage.lua`), and "I'm Feeling Lucky" (`/woogle lucky`).
- **Themes** (Branch): presets and a custom theme, fonts, opacity, classic or flat controls
  (`UI/Theme.lua`).
- **Objects view** (Branch): every chest, herb, mining vein and quest object, browsable by kind,
  with its contents, spawns and quests.
- **Spells view** (Branch): trainer spells and recipes, by class or profession, with trainers,
  what a recipe makes and the quests that teach a spell.
- **New and SoD marks** (Branch): names new in Forever or from Season of Discovery are marked
  everywhere, with Hide SoD on the Items and Spells sidebars and in Created By.
- **Map pins** (Branch): drawn above quest markers, a coloured ring on a dark disc, and a ripple
  when Woogle pins them; a subzone gets a star pin.
- **Everyday mobs first** (Branch): in Dropped by, World drop and tooltips a rare or a mob with one or
  two spawn points sorts as a tenth of its chance (`DB.SortChance`), and one-spawn mobs say "(1 spawn)";
  option `everydayFirst`.
- **Memory report and cache emptying** (Branch, ideas 47-48): `/woogle mem [clear]` shows Woogle's
  memory before and after a full garbage collection, the decode caches and the indexes built
  (`DB.MemoryStats`, `Search.MemoryStats`); the decode caches (`DB.ClearCaches`) are emptied a
  minute after the window closes and every ten minutes while it stays closed.
- **Item filters** (Branch): the Items sidebar filters by slot or weapon type, armor type, My level
  and My class (item fields 27 slot, 28 class mask; `DB.ItemMatches`, `DB.ItemUsableBy`); a slot with
  no text lists every item of it with a known source, highest required level first (`DB.FilterItems`).
- **Forever trainers** (Branch): about 100 trainers new in Forever (Shen'dar Village and others) that
  have no known spell list count as trainers (Trainers filter, header label, book icon); their Trains tab
  says so and links to their class's or profession's spells in Spells (`trainer.noList`).
- **Quest faction markers** (Branch): the Quests sidebar's blue A / red H before the zone in
  every quest list (item, NPC, object, spell and faction Quests tabs, lists, the Chain panel).
