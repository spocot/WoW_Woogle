-- What changed in each version, for players, newest first: the window's What's new page and the
-- popup after an update (UI/Welcome.lua). Each version: { version, date = "YYYY-MM-DD" (nil: not
-- released yet), highlights = { ... } (the popup's few lines), groups = { { heading, { line, ... } } } }.
-- Write a version's entry with its release (PUBLISHING.md): the top one's version is Woogle.toc's.
local _, ns = ...

ns.Changelog = {
  {
    version = "0.15.0", date = "2026-12-18",
    highlights = {
      "A view strip of icons down the left, a new layout and colours, and Filters in every view",
      "My Data: everything you recorded, browsable, with what you came across",
      "Quests: what you can do now, rewards you can use, experience",
      "Zones: dungeon bosses in order and each place's notable drops; a new Events view",
      "Item sets, mob abilities and immunities, NPC services (repair, flight, inn...)",
      "Setup and this What's new page; an Options page in the window",
    },
    groups = {
      { "Window", {
        "Icons down the left switch views (hover one for its name); the window is laid out anew with a calmer Classic look.",
        "Every view has a Filters button: each filter you turn on shows as a tag you can click away.",
        "With nothing selected, a view lists what you looked up last.",
        "What's new (this page) and Options are in the window too; a short setup runs the first time.",
        "Ctrl-click an item in Woogle to try it on, as in your bags; Shift-click still links it.",
      } },
      { "Quests", {
        "Available now: quests you can take, by level, race, class, reputation and the quests before them.",
        "Rewards you can use, quests that give reputation, a level window, quest kinds.",
        "Experience for each quest, rounded as the game does, and a sort by experience.",
        "Quests new in WoW: Forever are recorded as their giver shows them: rewards, giver, ender, experience.",
      } },
      { "My Data (was My Loot)", {
        "Everything Woogle recorded: mobs you looted, vendors, quests, items, nodes, fishing, and every NPC and item you came across.",
        "Pages for items and quests; Forget this; your recordings can be sent in for Woogle's own data (/woogle export).",
      } },
      { "Things to look up", {
        "Zones: a dungeon's bosses in fight order with their loot, the level to enter and any key; every zone's notable drops.",
        "Events: every world event, on now first, when it's on (the game's calendar) and what it brings.",
        "Items: a set's pieces, where each comes from, which you have, and its bonuses.",
        "NPCs: creature type, respawn time, abilities and immunities; services (repairs, flight masters, innkeepers, bankers...) and a filter for each.",
        "Spells: not learned yet, learnable now, already learned.",
      } },
      { "Data", {
        "About 1,300 more WoW: Forever items and 700 quest rewards, from AllTheThings; newer game, QuestieDB and AllTheThings data.",
        "Each vendor's own price and reputation where they differ.",
        "Mob tooltips: what it's immune to and when a rare comes back.",
        "Less memory: indexes are smaller and let go while the window is closed; the first search no longer stalls.",
      } },
    },
  },
  {
    version = "0.14.0", date = "2026-12-13",
    highlights = {
      "Search everything at once (All), and Objects, Spells and Factions views",
      "The quest graph: every linked quest as a chart",
      "Themes, item filters, map pins, subzones",
    },
    groups = {
      { "New views", {
        "All: one search across items, quests, NPCs, spells, objects, zones, factions and your lists.",
        "Objects (chests, herbs, veins), Spells (trainer spells and recipes) and Factions (where to gain reputation, and its rewards).",
        "The quest graph: every quest linked to one, with arrows.",
      } },
      { "Finding things", {
        "Item filters: slot, armor type, source, quality, level, your class.",
        "Subzones as pages of their own; map pins for a whole quest or list.",
        "Everyday mobs first: rares and one-spawn mobs sort after mobs you can farm.",
        "New and SoD marks on names; trainers new in Forever.",
      } },
      { "Look and data", {
        "Themes: presets or your own colours, fonts, opacity.",
        "Forever vendors and costs from AllTheThings; /woogle help and /woogle mem.",
      } },
    },
  },
  {
    version = "0.13.0", date = "2026-12-07",
    highlights = {
      "Lists with goals and a tracker, click to look up, the NPCs view",
      "Sharing recorded data with other players (beta)",
    },
    groups = {
      { "New", {
        "Lists: items, quests and NPCs to collect, with goals and a tracker.",
        "Click to look up: Alt-click an item or quest anywhere to open it.",
        "The NPCs view: what an NPC drops, sells, trains, and its quests.",
        "Zone guide, the quest log in the Quests view, Fished in, Contained in, Disenchants.",
        "Sharing recorded drop rates with guild and group (beta), and the options page.",
      } },
    },
  },
  {
    version = "0.12.0", date = "2026-12-01",
    highlights = { "The first release on CurseForge" },
    groups = {
      { "The first release", {
        "Where an item drops, is sold or made; quests with chains; a loot recorder whose rates replace Classic's.",
        "Vendors, Used In and Created By, the minimap button, a resizable window with sortable columns.",
      } },
    },
  },
}
