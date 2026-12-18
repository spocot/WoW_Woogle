<img src="art/woogle-logo-400.png" alt="Woogle" width="120" align="right">

# Woogle

A search engine for **WoW: Forever**. Type an item, quest, NPC, spell, object, zone or faction
and see where it comes from, what it is for and where to go: who drops it and how often, who
sells it, which quests need or reward it, where every spawn is, and what you have looted yourself.

## What it does

- **Search everything** from one box (`/woogle <text>`): items, quests, NPCs, spells, objects,
  zones, factions and your own lists, with a view of its own for each.
- **Items**: every way to get an item (dropped by, world drops, chests and nodes, skinning,
  pickpocketing, fishing, containers, disenchanting, vendors, crafting, quests), with chances,
  levels, zones and distances. Filter by slot or weapon type, armor type, source, quality, your
  level and your class, or browse a slot with no search ("every wand I can use").
- **Quests**: objectives, givers, rewards, the whole chain and a graph of every linked quest; your
  quest log grouped by zone; what you can pick up right now, or quests that reward gear you can
  use; pin a whole quest on the map.
- **NPCs, objects, spells, zones, factions and events**: what an NPC drops, sells or trains
  (trainers by class or profession, mobs at your level), what it casts and is immune to; every
  chest, herb and vein; every trainer spell and recipe; everything in a zone, a dungeon's bosses in
  order and its notable drops; where to gain reputation and what each standing lets you buy, with
  prices in gold, items or currency; which world events are on now or next, and what each brings.
  Item sets with their bonuses and the pieces you have.
- **Filters** in every view, shown as tags you can click away: rares in your zone, objects that
  start a quest, factions you aren't exalted with yet.
- **Lists** of items, quests, NPCs, objects and spells, with goals, a tracker while you play,
  map pins and sharing as text.
- **Easy to start**: a short setup the first time (what Woogle does, the main choices, commands),
  a What's new popup after updates and a What's new page, and every option in the window too.
- **Send your data in** (`/woogle export`): your recordings, without names, for Woogle's own data
  source; once two players agree (or, for drop rates, 100 corpses in all) it takes over from the other sources.
- **Your own data**: My Data keeps what you loot, buy, read and come across, and its drop rates replace Classic's once you
  have enough, optionally pooled with guild and group members (beta).
- **Tooltips and clicks**: drop sources and vendors on item tooltips, reputation per kill on mob
  tooltips, Alt-click an item or quest anywhere in the game to look it up.

The full description, as published on CurseForge, is in [CURSEFORGE.md](CURSEFORGE.md); what is
new is at the top of [FEATURES.md](FEATURES.md).

## Install

Install **Woogle** from CurseForge (project 1839442) with your addon manager, or download a
release from this repository's Releases page and unzip it into
`World of Warcraft\_forever_\Interface\AddOns\` (the folder must be named `Woogle`).

In game: `/woogle` opens the window, `/woogle help` lists every command, and the options are in
Options > AddOns > Woogle.

## Data

The lookup tables in `Data/` are generated, not written by hand, from:

- [CMaNGOS classic-db](https://github.com/cmangos/classic-db): drop, fishing, container and
  disenchanting rates, vendors, trainers, reputation per kill, world events, Classic quests.
- [QuestieDB](https://github.com/Questie/QuestieDB): WoW: Forever NPCs, objects, quests and item
  sources, with Forever's corrections.
- The WoW: Forever client's tables, via [wago.tools](https://wago.tools): item, map, subzone,
  recipe, spell, dungeon boss and item set data.
- [AllTheThings](https://github.com/ATTWoWAddon/AllTheThings) (MIT): Forever vendors, item costs,
  reputation requirements, quest rewards and items the open data lacks.
- Woogle players' recordings (`/woogle export`, built by `tools/woogle-source.mjs`): quest rewards,
  vendors, drop counts and more, anonymous.

Drop chances are Classic server data and may differ in Forever; Forever sources with no known
chance show "?" until you (or players sharing with you) loot them. Details and licences are in
[CREDITS.md](CREDITS.md).

## Development

The repository is the addon folder itself. The data pipeline and tests are Node scripts in
`tools/` (Node 22; run `npm install` there once):

```
npm test              # headless Lua tests and the window against mock frames
node validate.mjs     # checks the generated data
npm run all           # rebuilds Data/ from the cached inputs
npm run refresh       # the same after downloading every input again
```

[tools/README.md](tools/README.md) documents the inputs and every data format;
[CLAUDE.md](CLAUDE.md) describes the architecture and the client's constraints;
[IMPROVEMENTS.md](IMPROVEMENTS.md) is the backlog, with a suggested order;
[PUBLISHING.md](PUBLISHING.md) covers releases (a `v*` tag publishes to CurseForge and GitHub).

## Licence

GNU General Public License v3 (see [LICENSE](LICENSE)), as the data derives from GPLv3 projects.
World of Warcraft and its game data are the property of Blizzard Entertainment.
