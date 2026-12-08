# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Woogle is a World of Warcraft addon for **WoW: Forever** (`## Interface: 16001`, modern 12.x client API). It searches items, quests, mobs and vendors from bundled Lua data tables and from what the player records in-game. The repo is also the addon folder itself (`.../_forever_/Interface/AddOns/Woogle`), so files here are what the game loads. Published on CurseForge (project 1839442) and GitHub (`spocot/WoW_Woogle`, branch `master`).

## Commands (run from `tools/`, Node 22; `npm install` once for the `fengari` dev dependency)

```
npm test                 # node test-lua.mjs && node test-ui.mjs
node test-lua.mjs        # headless: loads the addon in fengari, checks lookups, /woogle chat output, tooltip, recorder
node test-lua.mjs "thick clam" "5191"   # extra args = /woogle queries to print (timings included)
node test-ui.mjs         # runs UI/Window.lua against mock frames (clicks, tabs, back, sorting, layout)
node validate.mjs        # parses Data/*.lua back and checks known facts; run after any data change
npm run all              # full data rebuild: fetch -> extract -> corrections -> build -> validate (cached inputs)
npm run refresh          # the same after re-downloading every input (fetch --force): picks up source updates
node build.mjs           # rebuild Data/ from the cached inputs only (~1 s)
npm run package          # dist/Woogle-<version>.zip for a manual CurseForge upload
node icon.mjs            # redraws media/woogle-icon.tga (in-game icon: minimap button, TOC IconTexture),
                         #   art/woogle-logo-400.png (CurseForge logo) and art/woogle-icon-preview.png
node logo.mjs            # redraws art/woogle-wordmark-400.png (the original noir wordmark, unused)
```

There is no linter. Tests are single scripts with inline assertions (Lua `check(...)` / `fail(...)` blocks inside the JS files); to test one thing, add a block to the relevant scenario rather than looking for a test runner. In-game testing by the user is the final check for anything UI- or API-related.

## Architecture

**Two halves:** an offline data pipeline in `tools/` (Node) that generates `Data/*.lua`, and the addon (`Core/`, `Recorder/`, `UI/`) that decodes those tables at runtime.

**Pipeline** (`tools/README.md` documents inputs and every row format in detail):
- `fetch.mjs` downloads inputs into `tools/.cache/` (gitignored): CMaNGOS classic-db SQL dump, QuestieDB Forever data and correction files, wago.tools DB2 CSVs for the Forever client build (`FOREVER_BUILD`).
- `extract.mjs` streams the SQL dump to JSON for only the tables used.
- `corrections.mjs` runs QuestieDB's own Lua correction files and `TablePatch` inside the fengari VM with stub `QuestieLoader` modules, producing `.cache/corrected.json` (quests, NPCs, objects with Forever changes). Downloaded Lua is sandboxed there; it can only read inputs through `__read`.
- `build.mjs` resolves CMaNGOS loot semantics (groups, references, quest-only chances), prunes sources, joins spawns, recipes, quests and vendors, and writes `Data/` plus `Data/Data.xml` (load order; `Meta.lua` last).
- Generated `Data/` is committed. Never hand-edit it; change `build.mjs` and rebuild.

**Data encoding:** rows are positional arrays with compact strings (e.g. item field 7 `"npcId:chance[q];...;+N"`, where `npcId:?` is a QuestieDB Forever source with no known chance (`DB.UNKNOWN_CHANCE`, shown as "?", your own rate counts from the first corpse), field 16 vendors `"npc[:max:restock][~cond]"`). Field indices are documented in `Core/Namespace.lua` and `tools/README.md`, and are used by index in `Core/DB.lua`, `tools/validate.mjs` and the tests. Adding or moving a field means updating all four. **Loot pools:** shared world-drop tables (CMaNGOS reference tables 10+ mobs roll on) are stored once in `Data/Pools.lua` instead of on every mob; item field 7 leaves them out and field 25 names an item's pools. `DB.GetSources(id, "pool")` expands them per mob at runtime (`gate * (1 - (1 - chance)^rolls)`), shown in the Items view's World drop tab; `build.mjs` checks that formula against the full expansion. Source lists are no longer pruned. World drop rows don't use per-mob own rates: `poolList` sums your (and other players') per-mob counts over the item's pool mobs and scales every row by seen / Classic-expected (`DB.POOL_MIN_EXPECTED`, `DB.POOL_PRIOR`); `list.summary` carries the counts. Nothing is stored or synced per pool.

**Addon load order** is the TOC: `Core/Namespace.lua` (creates `WoogleData.*` and `ns`; `_G.Woogle = ns`) → `Data/Data.xml` → `Core/DB.lua` → `Core/Search.lua` → `Core/Lists.lua` → `Recorder/LootRecorder.lua` → `Recorder/Sync.lua` → `UI/MapPins.*` → `UI/Window.lua` → `UI/Tooltip.lua` → `UI/MinimapButton.lua` → `UI/Options.lua` → `UI/Lookup.lua` → `Core/Slash.lua`.
- `UI/Lookup.lua` is click to look up: the chosen key (option `lookupModifier`, Alt by default) with the left button opens an item or quest. Only post-hooks (`hooksecurefunc` on `HandleModifiedItemClick`, `SetItemRef`, `QuestLogQuests_Update` to hook quest log title buttons, the quest tracker modules' `OnBlockHeaderClick`), never right-click (it uses, buys or loots items). The Forever client's UI source is mirrored in Gethe/wow-ui-source, branch `forever` (mainline UI with "camelot" overrides).
- `Recorder/Sync.lua` shares recorder data between players over hidden addon messages (design and deviations in `SYNC_DESIGN.md`). Its core is a node (`Sync.NewNode(env)`) with injected send/clock/options, so `test-lua.mjs` runs several simulated players over a fake bus; client wiring is below `if not CreateFrame`. Other players' data lives per origin in `WoogleDB.sync.peers` (counts only grow; merges keep the maximum). `Core/DB.lua` pools it through one lazily built index (`peerIndex`, reset by `DB.InvalidatePeers`): `applyCommunity` sets `fromCommunity` / `cSeen` / `cLooted` / `cPlayers` on source entries, shown in teal (`40e0d0`); your own rate (blue) wins after `MIN_SAMPLES`. When changing what sync sends, raise `Sync.FORMAT` (additions), `Sync.PROTO` (incompatible changes), `Sync.MIN_VERSION` (to drop counts from a buggy version) or `Sync.STORE_FORMAT` (stored shape, migrated in `Sync.Prepare`); the table is in `SYNC_DESIGN.md` section 10. Hello fields are only added at the end.
- `UI/Options.lua` holds the user options (`Options.Get/Set`, defaults in `Options.DEFAULTS`, stored sparsely in `WoogleDB.options`) and builds the Options > AddOns page with the client's Settings API (proxy settings, so changes apply at once). Tooltip, window and recorder read options at use; add a new option to `DEFAULTS` and `BuildPanel`, and the Settings mock in `test-ui.mjs` step 28 exercises the page.
- `Core/DB.lua` is the only reader of the raw tables. It decodes rows (with caches) and **merges recorder data** into lookups: your own drop rates replace Classic rates after `Recorder.MIN_SAMPLES` corpses; recorded vendor prices are resolved against base prices and reputation discounts (`DB.ResolvePrice`); recorded positions fill missing NPC locations. Quest chain positions are derived lazily (`DB.GetQuestChainPosition`).
- `Core/Lists.lua` holds your lists (items, quests, NPCs; goals on items) in `WoogleDB.lists`, account-wide. Pure (create, add, toggle, goals, order, active list, `Lists.Progress` from `GetItemCount`); listeners (`Lists.OnChange`) redraw the window. The window's Lists view, the item tooltip line (option `tipLists`) and `/woogle add` / `/woogle lists` read it.
- `Core/Search.lua` ranks names: exact 3, prefix 2, contains 1, all words 0.5 (`Search.Rank` is reused for mobs and quests). The UI auto-selects on score 3.
- `Recorder/LootRecorder.lua` has a pure core (`Recorder.Record`, `Recorder.RecordMerchant`, queries) that tests call directly, and client wiring below `if not CreateFrame then return end`. It stores everything in the `WoogleDB.rec` SavedVariable.
- `UI/Window.lua` holds a single `state` table with six views (`items`, `mobs` = My Loot, `quests`, `npcs`, `zones`, `lists`). The NPCs view lives in one table, `Npc` (search, select, rows, filters), to spare file-level locals (the Quests sidebar's quest log scope and filters likewise live in `QuestLog`, and the Zones view in `Zone`, its tabs being `KINDS` entries with a `zoneLabel` and its lists `DB.GetZones` / `DB.ZoneQuests` / `DB.ZoneNpcs` / `DB.ZoneObjects` / `DB.ZoneFishing`); its lists come from `DB.GetNpcLoot` / `DB.GetNpcWares` (scans of the item rows) and `DB.GetTrainer`. Tabs come from `KINDS` (label per view); `mode()` picks column labels, sort and filter behaviour; `buildSources()` turns DB results into row models (`enrich*` / `quest*Rows`), then `applyFilterSort()` and `refreshSources()`. The Quests view has no tabs: while a quest is selected the list is hidden and `renderQuestGrid` fills a grid of panels (Objectives, Givers, Rewards on the left; Chain on the right), each with its own rows and scrolling but the list's row models and click/tooltip handlers. The Lists view lives in `ListView` (tabs `litems` / `lquests` / `lnpcs`, `listLabel` in `KINDS`), along with every "add to list" path: the header's "+ List" button and the right-click menus of list rows and sidebar results (the client's `MenuUtil.CreateContextMenu`; without it right-click on a sidebar result keeps its old meaning, and on an NPC row pins the map). A click on an NPC row in any list opens it in the NPCs view (`Npc.ofRow`, `Npc.open`); the map is the menu's "Show on map" (`Npc.showOnMap`); objects still pin the map on click. Name, goal and delete prompts (`StaticPopupDialogs`). Navigation history (`pushHistory` / `goBack`) spans views. The window and `UI/MapPins.lua` skip themselves headless (no `CreateFrame`).

## Client and environment constraints

- Modern Forever API: `TooltipDataProcessor`, `C_MerchantFrame`, map canvas data providers, `issecretvalue` (values can be secret; recorder code wraps calls in `safe()` / `plain()`).
- `test-ui.mjs` fails on any global the addon's own files create other than `Woogle`, `WoogleData`, `WoogleDB`, `SLASH_WOOGLE*` and `Woogle_OnAddonCompartmentClick`: declare file-level locals before the first function that uses them (a local declared later is a different, global name there).
- The client runs Lua 5.1: at most 60 upvalues per function and 200 active locals per function. fengari (the test VM) is Lua 5.3 and accepts more, so `test-ui.mjs` checks the addon's files with `tools/lib/upvalues.mjs` (`node lib/upvalues.mjs ../UI/Window.lua` prints the worst functions). `build()` in `UI/Window.lua` is the one near the limit: give new handlers and widgets their own file-level function instead of growing it.
- No Python, Lua interpreter or sqlite on this machine; tooling is Node only. Bash heredocs and `node -e` here lose backslashes (and `\b` once became a backspace character), so write scripts or regex-heavy edits with the Write/Edit tools. File patches must handle CRLF: git uses autocrlf, so working files may be CRLF.
- Line endings: git (`core.autocrlf`) checks `Data/*.lua` out as CRLF, while `build.mjs` writes LF; the addon and `validate.mjs` accept both. After a rebuild that changed nothing, `git status` still lists the data files (only the timestamp in `Meta.lua` differs; check with `git diff --ignore-cr-at-eol --stat`); `git checkout -- Data/` clears that.
- Check that WoW (`Wow.exe`) is closed before touching `WTF/.../SavedVariables/Woogle.lua`; the game overwrites it on logout.
- Commits use the noreply email set in this repo's git config; keep it that way (the repo is public).

## Releases

`.github/workflows/release.yml` runs on `v*` tags. The tag must equal `## Version:` in `Woogle.toc` (`v0.12.0` ↔ `0.12.0`). The workflow runs `npm test` and `validate.mjs`, then the BigWigs packager uploads to CurseForge (`CF_API_KEY` repo secret) and creates a GitHub release. `.pkgmeta` names the folder `Woogle` and excludes `tools/`, `art/` and docs. `RELEASE_NOTES.md` is the per-release changelog. Never re-upload an already published version. Steps are in `PUBLISHING.md`.

## Licensing

GPL-3.0 because the data derives from CMaNGOS classic-db (GPL-3.0) and QuestieDB. `CREDITS.md` must stay accurate when data sources change.
