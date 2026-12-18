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

## AllTheThings

- What Woogle uses: from AllTheThings' WoW: Forever database (`db/Camelot`, at a pinned tag),
  the vendor items the open data lacks: which NPC sells an item, what it costs in items or
  currency, and the reputation it needs (Forever's vendor-gated reputation rewards); which items
  are in the game at all (Forever items the client's item tables don't name yet), the items quests
  give that the open data lacks, and who drops Forever's new items.
- Source: <https://github.com/ATTWoWAddon/AllTheThings>
- Licence: MIT. Its notice, which applies to the parts of Woogle's data derived from it:

  > MIT License
  >
  > Copyright (c) 2026 AllTheThings WoW Addon
  >
  > Permission is hereby granted, free of charge, to any person obtaining a copy of this software
  > and associated documentation files (the "Software"), to deal in the Software without
  > restriction, including without limitation the rights to use, copy, modify, merge, publish,
  > distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
  > Software is furnished to do so, subject to the following conditions:
  >
  > The above copyright notice and this permission notice shall be included in all copies or
  > substantial portions of the Software.
  >
  > THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING
  > BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
  > NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
  > DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  > OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Woogle players' recordings

- What Woogle uses: what players recorded with Woogle and sent in (`/woogle export`): drop, skinning,
  pickpocketing and gathering counts, vendor inventories and prices, quest rewards, givers and
  experience, and NPCs, items and places the other sources lack. Anonymous: only counts and how many
  players back each fact are kept (`tools/woogle-source.json`).

## World of Warcraft client data (via wago.tools)

- What Woogle uses: item names, quality, item classes, equip slots, class restrictions, the
  reputation an item needs and vendor prices; map names; recipe
  reagents and skill levels; spell names and ranks; zone, subzone, quest category and faction
  names; subzone outlines from the world map's explored-area overlays; dungeon and raid bosses and
  their order; item sets (WoW: Forever client tables).
- Source: <https://wago.tools>
- World of Warcraft and its game data are the property of Blizzard Entertainment.

## Tools

- fengari (MIT) runs Lua inside Node.js for the data pipeline and tests; it is not part of
  the addon.
