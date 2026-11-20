# Dropper data pipeline

Converts open loot/spawn databases into the Lua tables under `../Data/`. Needs Node 20+.
No npm dependencies.

```
node fetch.mjs      # downloads inputs into .cache/ (untrusted data, never executed)
node extract.mjs    # streams the CMaNGOS SQL dump -> .cache/extract/*.json  (~1 s)
node build.mjs      # resolves loot + spawns -> ../Data/*.lua + Data.xml        (~1 s)
node validate.mjs   # parses the output back and checks known facts
node analyze.mjs    # optional statistics / spot checks (pass item ids as args)
```

`npm run all` runs the four steps in order.

Addon tests (fengari Lua VM, `npm install` once for the dev dependency):

```
node test-lua.mjs   # loads the addon headless: lookups, chat output, tooltip, simulated looting
node test-ui.mjs    # runs UI/Window.lua against mock frames: views, search, clicks, back, sorting
```

`npm test` runs both.

## Inputs

| Input | Source | Used for |
| --- | --- | --- |
| `classic-world-db.zip` | github.com/cmangos/classic-db releases (GPLv3) | creature/reference/gameobject/skinning/pickpocket loot templates, creature & item templates, spawns |
| `foreverNpcDB.lua`, `foreverObjectDB.lua` | github.com/Questie/QuestieDB `data/Forever` (GPLv3) | NPC/object spawn coordinates already converted to Forever map frames, Forever name corrections |
| `areaIdToUiMapId.lua`, `dungeons.lua` | QuestieDB `support/Forever/Zones` | AreaID -> UiMapID, instance names/entrances |
| `classicItemDrops.lua` | QuestieDB `support/DropTables` | Wowhead-derived rates for quest items (off unless `DROPPER_USE_WOWHEAD=1`) |
| `ItemSparse`, `Item`, `UiMap` CSV | wago.tools, product `wowf`, build `FOREVER_BUILD` | Forever item names/quality/class (incl. new 270000+ ids), map names |
| `SpellReagents`, `SpellEffect`, `SkillLineAbility`, `SkillLine`, `SpellName` CSV | wago.tools, `wowf` build | recipes: reagents, created item/count, profession, yellow/grey difficulty |
| `SkillLineAbility` CSV (Era) | wago.tools, `wow_classic_era` build `ERA_BUILD` | recipe origin: Classic vs Season of Discovery vs new in Forever |
| `npc_trainer*`, `spell_template`, recipe items | CMaNGOS dump | recipe learn-at skill and the pattern/plans item that teaches it |

Set `FOREVER_BUILD=1.60.1.xxxxx` to target another client build; `--force` re-downloads.

## Output format

Each `Data/*.lua` file is a list of assignments into `DropperData.*` (created by
`Core/Namespace.lua`, which the TOC loads first).

- `Items_NN.lua` (ids NN*10000..): `I[id]={name, quality, classId, subclassId, itemLevel, reqLevel, drops, objs, skin, pick}`
  where each source field is a string `"npcId:chance[q];npcId:chance;...;+N"` sorted by chance
  (percent, 2 decimals), `q` = quest-only drop, `+N` = pruned rarer sources.
- `Npcs.lua`: `N[id]={name, minLvl, maxLvl, rank, spawns, zoneUiMap, subName}` with spawns
  `"uiMapId:x,y|x,y;uiMapId:...;i<areaId>"` (`i` = inside that instance area).
- Item field 11 `usedIn`: `"recipeSpellId:reagentCount;..."`; field 12 `createdBy`: `"recipeSpellId;..."`.
- `Recipes.lua`: `P[skillLineId]=name` and `R[spellId]={name, skillLine, learnAt, yellow, grey,
  createdItem, createdCount, "reagent:n;...", teachItem, origin}` (origin 0 Classic, 1 SoD, 2 Forever;
  learnAt 0 = unknown, typically starter or Forever-new recipes).
- `Objects.lua`: `O[id]={name, spawns}`; `Instances.lua`: `D[areaId]={name, parentUiMap, "uiMap:x,y;..."}`;
  `UiMaps.lua`: `M[uiMapId]=name`; `Meta.lua`: build info and counts.

## Loot resolution

Follows CMaNGOS LootMgr: ungrouped rows roll independently; each loot group yields one
item (explicit chances first, equal-chanced rows share the remainder); references
(`mincountOrRef < 0`) are gated by the row's chance, rolled `maxcount` times, and restricted
to the row's `groupid` inside the referenced template. Negative chances are quest-only.

Pruning (see `build.mjs`): keep sources >= 0.05%, always the top 20, at most 120 per item.
Without pruning the shared world-drop reference tables produce 1.3M pairs.

## Licensing

The generated data is derived from GPLv3 sources, so the addon is distributed under
GPL-3.0. Add the full licence text and the CMaNGOS `COPYRIGHT.md` before publishing.
