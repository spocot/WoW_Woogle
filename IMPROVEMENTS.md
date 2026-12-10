# Improvement ideas

A backlog of features, lookups and data Woogle could add. Brainstormed 2026-12-01, after 0.12.0.
Only what is still open is here; what has been built is in `FEATURES.md` (idea numbers are kept,
so gaps in the numbering are done ideas: 1-7, 17, 23).

Effort: **S** = a few hours, **M** = about one session, **L** = several sessions.

## Data already available

The CMaNGOS classic-db dump that `tools/fetch.mjs` downloads has tables Woogle does not use yet:

| Table | Rows (approx.) | Used for |
| --- | --- | --- |
| `mail_loot_template` | 75 | Items sent by mail (quest/event mail) |
| `creature_onkill_reputation` | 470 | Reputation per kill (9) |
| `creature_template_spells` | 2,350 | Mob abilities (possible mob detail) |

`item_template` also has `RequiredReputationFaction`, `startquest`, `Material` and `BagFamily`.
Flight paths would come from wago.tools (`TaxiNodes`, `TaxiPath`) for the Forever build.

## Places and NPCs

8. **Zone guide, the rest** (M). The Zones view and subzones are built (`FEATURES.md`). Still
   open: a Drops tab (notable drops and world-drop pools of the zone's mobs), rares, and level
   suggestions (which zones suit your level).
9. **Reputation grinding** (S). "+5 Timbermaw" on mob tooltips, and a "where to grind this
   faction" lookup.
10. **Flight masters** (M). Flight points per zone and the nearest one to a source.

## Quests

11. **Available to me** (M, high value). Quests you can pick up now, filtered by level, faction
    and completed prerequisites, sorted by your zone. Partly there: "Only next in chain" on quest
    lists (`DB.QuestUnlocked`) hides completed quests and ones whose prerequisites you haven't
    done; no level or class check yet.
12. **Pin a whole quest** (S). One click pins the start, every objective and the turn-in.
13. **Record rewards and givers for Forever-new quests** (M). These are missing from all open
    data; the recorder would capture them on QUEST_DETAIL / QUEST_COMPLETE. The only fix for
    the "not in any open data" note.

## Professions

14. **Shopping list** (M). Pick a recipe and get every reagent, intermediates broken down, with
    where to get each, vendor cost, and how many you already have (`GetItemCount`). Could be a
    list (idea 24): a recipe's reagents with goals.
15. **Leveling path** (L). The cheapest recipes to craft from skill X to Y, using the
    yellow/grey skill ranges already in the recipe data.
16. **Recipe sources in tooltips** (S). Where to get the pattern itself (vendors with limited
    stock, drops) in the Created By tab and tooltip.

## Convenience

18. **Farm tracker** (M). Star an item and see a live "3 in 41 kills (7%)" counter while
    farming, plus a tooltip reminder in zones where it drops. Could build on the list tracker
    (`UI/Tracker.lua`).
19. **TomTom waypoints** (S). If TomTom is installed, an arrow to the nearest source. TomTom is
    already in the TOC's `OptionalDeps` but unused.
20. **Minimap pins** (M). Show pinned sources on the minimap as well as the world map.
21. **Shared drop rates, the export** (M). In-game sync is built (`FEATURES.md`). Still open:
    export recorded rates as a text string so a future build can merge many players'
    Forever-specific rates into the bundled data.
22. **Localization** (M). Item, NPC and quest names in other client locales from the
    corresponding wago.tools DB2 columns.
24. **Lists, sharing over sync** (S–M). Lists are built (`FEATURES.md`), with sharing as a text
    string. Still open: sending a list to another player over the sync channel (a new message
    kind: `Sync.PROTO`).

## Suggested order

1. Available to me (11): the biggest new reason to open the Quests view.
2. Pin a whole quest (12) and Recipe sources (16): small, and fill gaps in views used every day.
3. Shopping list (14): reuses lists, goals and the tracker.
4. Zone guide, the rest (8): a Drops tab from the loot pools already in the data.
