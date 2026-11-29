# Publishing Woogle on CurseForge

A checklist for the first release and for later updates. Part A is preparation in this
repo; parts B to D happen on the CurseForge website, under your own account.

## A. Prepare the release (in this repo)

1. **Licence and credits.** The bundled data is derived from GPL-licensed projects, so Woogle
   must be released under GPL-3.0 and say where its data comes from.
   - `LICENSE`: the full GPL-3.0 text (from gnu.org).
   - `CREDITS.md`: CMaNGOS classic-db (loot, vendors, spawns, Classic quests), Questie /
     QuestieDB (Forever spawns, quests, NPCs, objects), wago.tools (Forever client tables:
     item names, prices, maps, recipes), each with its licence and a link.
2. **TOC metadata** (`Woogle.toc`): `## Author:` your name as it should appear, `## Version:`,
   and `## X-Website:` your project page or source repository. (It still points at the
   CMaNGOS repository.)
3. **Description text** for the project page: what Woogle does, feature by feature, with the
   data sources credited at the bottom. CurseForge's most common reason for sending a
   project back is a vague description ("adds items" is not enough).
4. **Logo**: 400x400 pixels, PNG or JPG (not WebP), not a plain colour or gradient, and no
   Blizzard artwork or other copyrighted images.
5. **Release zip**: `Woogle-<version>.zip` containing one `Woogle/` folder with
   `Woogle.toc`, `Core/`, `Data/`, `Recorder/`, `UI/`, `LICENSE` and `CREDITS.md`. Leave out
   `tools/`, `PLAN.md` and this file.
6. **Source code** (recommended): a public repository with the `tools/` pipeline, so the
   generated data can be rebuilt. That is the simplest way to meet the GPL's source terms.
7. **Final check**: `cd tools && npm test && node validate.mjs`, then install the zip into a
   clean `AddOns` folder and log in once.

Status: all of part A is done. Licence and credits; author and website
(<https://github.com/spocot/WoW_Woogle>) in the TOC; `CURSEFORGE.md`; logo
`art/woogle-logo-400.png` (drawn by `tools/logo.mjs`); `cd tools && npm run package` writes
`dist/Woogle-<version>.zip`; source pushed to GitHub with noreply commit emails. Publishing
without asking the Questie team was a deliberate choice (see below).

**QuestieDB licence.** QuestieDB's `LICENSE.md` says the Questie team is fine with copying under
GPLv3, but some historic contributions never had a licence ("when in doubt ... all rights
reserved"). CurseForge requires that reused content is allowed by its licence or by explicit
permission, so asking the Questie team (GitHub issue or their Discord) for an explicit OK
before publishing removes the doubt.

## B. Create the project (curseforge.com)

1. Sign in to CurseForge (an Overwolf account) and open the authors area (the "Create
   Project" / author dashboard link on curseforge.com).
2. Create a project:
   - Game: **World of Warcraft**.
   - Name: **Woogle** (English, no game or version names in it).
   - Summary: one sentence, e.g. "Search any item, mob, vendor or quest: who drops it,
     who sells it, where to find them, and what you've looted yourself."
   - Description: the text from step A3.
   - Categories: choose the closest ones offered (for example Quests & Leveling, Tooltip,
     Professions, Map & Minimap).
   - Licence: **GNU General Public License version 3 (GPLv3)**.
   - Logo: the image from step A4.
   - Source link: the repository from step A6, if you made one.
3. Save. The project is not public until it and its first file pass moderation.

## C. Upload the first file

1. In the project's Files section, upload `Woogle-<version>.zip`.
2. Display name: `Woogle <version>`.
3. Release type: **Beta** for the first public release (switch to Release once others have
   used it without problems).
4. Game version: tick the **Forever** version (1.60.1) only. Woogle uses the Forever
   client's data and API.
5. Changelog: required for every file. For the first one, a short feature list.
6. Submit. Moderation runs 8 AM to 3 PM CET, first in, first out; a late-day upload may wait
   until the next day. If they ask for changes, fix them and resubmit.

## D. After approval and for updates

1. Add `## X-Curse-Project-ID: <id>` to `Woogle.toc` (the id is on the project page).
2. Each update: bump `## Version:`, run the checks, build the zip, upload it with a
   changelog. Re-uploads without real changes are against CurseForge's rules.
3. Answer comments and bug reports on the project page; ask reporters for
   `/woogle stats` output and any Lua error (`/console scriptErrors 1`).

## CurseForge rules that matter here

- Copyrighted content is allowed only under its licence: hence GPL-3.0 and the credits.
- No external download links for files.
- Every file needs a changelog.
- Names, logo, summary and description must be distinct and descriptive.

Sources: CurseForge Moderation Policies (support.curseforge.com, article 9000197279),
CurseForge Addons FAQ (article 9000198422), CurseForge blog "How to pass moderation review".
