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
   and `## X-Website:` your project page or source repository.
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
`art/woogle-logo-400.png` (drawn by `tools/icon.mjs`, the in-game icon on a noir background; the first
logo, a wordmark, is `art/woogle-wordmark-400.png` from `tools/logo.mjs`); `cd tools && npm run package` writes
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

The project is **1839442** (`## X-Curse-Project-ID` in `Woogle.toc`). Version 0.11.4 was
uploaded by hand on 2026-11-29; since then releases go out through the release workflow below
(0.12.0 on 2026-12-01, 0.13.0 on 2026-12-07 with betas before it, 0.14.0 on 2026-12-13, 0.15.0 on 2026-12-18).

### One-time setup for automatic releases

1. On CurseForge, create an API token: open your account or profile menu on
   authors.curseforge.com and find **API Tokens**. Copy the token.
2. On GitHub, open the repository's **Settings → Secrets and variables → Actions → New
   repository secret**. Name: `CF_API_KEY`. Value: the token. Never commit the token.

### Each release

1. Make and test the changes (`cd tools && npm test && node validate.mjs`, then in-game). With new
   players' exports (`Woogle_Export.lua` files, one per player, named as you like; a newer one
   from the same player replaces the old one, by the id inside), put them in `tools/submissions/`
   (kept out of git), then `node woogle-source.mjs` (writes `tools/woogle-source.json`, commit
   it; it lists each submitter: id, export date, version, the file used and older ones it
   replaced, so a player who started over with a new id shows as a second line) and `node build.mjs && node validate.mjs`.
2. Bump `## Version:` in `Woogle.toc` (for example `0.12.0`).
3. Replace `RELEASE_NOTES.md` with the notes for this version. It is the changelog
   CurseForge shows, and every file needs one. Give the version its entry in `UI/Changelog.lua`
   too (the in-game What's new page and the popup after an update: a few highlights and short
   lines for players), with its release date; its version must be `Woogle.toc`'s (`npm test` fails
   otherwise), and `Woogle_Export/Woogle_Export.toc`'s version too (`npm run package` checks it).
4. Write everything that says the version is released into the same commit, before tagging,
   so the tagged commit is the finished release and nothing is left to commit after it:
   - `FEATURES.md`: the unreleased section's heading becomes `## 0.12.0 (released <date>)`.
   - This file: add the version and date to the release history under D.
   - Any other doc that names the next version or says "not released yet".
5. Commit and push, then tag and push the tag:
   `git tag v0.12.0` then `git push origin v0.12.0`.
6. The **Release** workflow (`.github/workflows/release.yml`) checks that the tag matches the
   TOC version, runs the tests and the validator, and then the BigWigs packager builds the
   zip and uploads it to CurseForge and to a GitHub release. Watch it under the repository's
   **Actions** tab. Without `CF_API_KEY` it only makes the GitHub release.
7. Never re-tag a version that is already on CurseForge. Re-uploads without changes are
   against CurseForge's rules, so bump the version instead.

### Local zip (manual upload)

`cd tools && npm run package` writes `dist/Woogle-<version>.zip`.

### Support

Answer comments and bug reports on the project page or GitHub issues; ask reporters for
`/woogle stats` output and any Lua error (`/console scriptErrors 1`).

## CurseForge rules that matter here

- Copyrighted content is allowed only under its licence: hence GPL-3.0 and the credits.
- No external download links for files.
- Every file needs a changelog.
- Names, logo, summary and description must be distinct and descriptive.

Sources: CurseForge Moderation Policies (support.curseforge.com, article 9000197279),
CurseForge Addons FAQ (article 9000198422), CurseForge blog "How to pass moderation review".
