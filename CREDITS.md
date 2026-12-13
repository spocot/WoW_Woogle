# Woogle credits and data sources

Woogle is released under the GNU General Public License version 3 (see `LICENSE`).
The lookup tables in `Data/` are generated from the projects below by the pipeline in
`tools/` and keep their licences and attribution.

## CMaNGOS classic-db

- What Woogle uses: creature, gameobject, skinning, pickpocketing, fishing, item (container),
  disenchant and reference loot tables; vendor inventories and their conditions; world events
  and their creatures, objects and quests; creature, item and quest templates (including equip
  slots and class restrictions of items the Forever client lacks); trainer lists
  (spells, costs, required levels and skills); reputation per kill; spawn positions.
- Source: <https://github.com/cmangos/classic-db>
- Licence: GNU GPL version 3 (`LICENSE.md` in that repository).

## Questie / QuestieDB

- What Woogle uses: WoW: Forever NPC, object and quest data with Forever corrections
  (spawn coordinates, quest givers, objectives and chains), Forever item corrections (which
  NPCs and objects drop an item, which vendors sell it and which quests reward it), zone and
  dungeon tables.
- Source: <https://github.com/Questie/QuestieDB> (content imported from
  <https://github.com/Questie/Questie>)
- Licence: per QuestieDB's `LICENSE.md`, the Questie team permits copying under the GPLv3
  terms; some historic contributions have no explicit licence. The Questie name and logo
  are not used by Woogle.

## World of Warcraft client data (via wago.tools)

- What Woogle uses: item names, quality, item classes, equip slots, class restrictions, the
  reputation an item needs and vendor prices; map names; recipe
  reagents and skill levels; spell names and ranks; zone, subzone, quest category and faction
  names; subzone outlines from the world map's explored-area overlays (WoW: Forever client tables).
- Source: <https://wago.tools>
- World of Warcraft and its game data are the property of Blizzard Entertainment.

## Tools

- fengari (MIT) runs Lua inside Node.js for the data pipeline and tests; it is not part of
  the addon.
