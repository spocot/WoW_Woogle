// Downloads every external input into tools/.cache/ (untrusted data; nothing here is executed).
//   node fetch.mjs [--force]
import fs from "node:fs";
import path from "node:path";
import { pipeline } from "node:stream/promises";
import { Readable } from "node:stream";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
export const CACHE = path.join(here, ".cache");
export const FOREVER_BUILD = process.env.FOREVER_BUILD || "1.60.1.71427";
// Classic Era client, used only to tell Classic/SoD recipes apart from Forever-new ones.
export const ERA_BUILD = process.env.ERA_BUILD || "1.15.9.71313";
const force = process.argv.includes("--force");
const UA = "WoogleTools/0.1 (WoW Forever addon data pipeline)";

const QDB = "https://raw.githubusercontent.com/Questie/QuestieDB/master";
export const INPUTS = {
  cmangosZip: { url: "https://github.com/cmangos/classic-db/releases/download/latest/classic-world-db.zip", dir: "cmangos", file: "classic-world-db.zip" },
  qNpc: { url: `${QDB}/data/Forever/foreverNpcDB.lua`, dir: "questiedb", file: "foreverNpcDB.lua" },
  qItem: { url: `${QDB}/data/Forever/foreverItemDB.lua`, dir: "questiedb", file: "foreverItemDB.lua" },
  qObject: { url: `${QDB}/data/Forever/foreverObjectDB.lua`, dir: "questiedb", file: "foreverObjectDB.lua" },
  qAreaToUiMap: { url: `${QDB}/support/Forever/Zones/areaIdToUiMapId.lua`, dir: "questiedb", file: "areaIdToUiMapId.lua" },
  qDungeons: { url: `${QDB}/support/Forever/Zones/dungeons.lua`, dir: "questiedb", file: "dungeons.lua" },
  qDrops: { url: `${QDB}/support/DropTables/classicItemDrops.lua`, dir: "questiedb", file: "classicItemDrops.lua" },
  itemSparse: { url: `https://wago.tools/db2/ItemSparse/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `ItemSparse.${FOREVER_BUILD}.csv` },
  item: { url: `https://wago.tools/db2/Item/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `Item.${FOREVER_BUILD}.csv` },
  uiMap: { url: `https://wago.tools/db2/UiMap/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `UiMap.${FOREVER_BUILD}.csv` },
  // recipes: reagents, created item, profession + difficulty
  spellReagents: { url: `https://wago.tools/db2/SpellReagents/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `SpellReagents.${FOREVER_BUILD}.csv` },
  spellEffect: { url: `https://wago.tools/db2/SpellEffect/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `SpellEffect.${FOREVER_BUILD}.csv` },
  skillLineAbility: { url: `https://wago.tools/db2/SkillLineAbility/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `SkillLineAbility.${FOREVER_BUILD}.csv` },
  skillLine: { url: `https://wago.tools/db2/SkillLine/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `SkillLine.${FOREVER_BUILD}.csv` },
  spellName: { url: `https://wago.tools/db2/SpellName/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `SpellName.${FOREVER_BUILD}.csv` },
  // trainers: rank text ("Rank 3") of the spells they teach
  spell: { url: `https://wago.tools/db2/Spell/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `Spell.${FOREVER_BUILD}.csv` },
  eraSkillLineAbility: { url: `https://wago.tools/db2/SkillLineAbility/csv?build=${ERA_BUILD}`, dir: "wago", file: `SkillLineAbility.era.${ERA_BUILD}.csv` },
  // quests: QuestieDB raw data + Forever corrections, run through QuestieDB's own patch module
  qQuest: { url: `${QDB}/data/Forever/foreverQuestDB.lua`, dir: "questiedb", file: "foreverQuestDB.lua" },
  qQuestBase: { url: `${QDB}/src/corrections/Forever/generated/foreverBaseQuest.lua`, dir: "questiedb/corrections", file: "foreverBaseQuest.lua" },
  qQuestTraces: { url: `${QDB}/src/corrections/Forever/traces/foreverQuestTraces.lua`, dir: "questiedb/corrections", file: "foreverQuestTraces.lua" },
  qQuestRelations: { url: `${QDB}/src/corrections/Forever/traces/foreverQuestRelationTraces.lua`, dir: "questiedb/corrections", file: "foreverQuestRelationTraces.lua" },
  qQuestFixes: { url: `${QDB}/src/corrections/Forever/foreverQuestFixes.lua`, dir: "questiedb/corrections", file: "foreverQuestFixes.lua" },
  qNpcBase: { url: `${QDB}/src/corrections/Forever/generated/foreverBaseNpc.lua`, dir: "questiedb/corrections", file: "foreverBaseNpc.lua" },
  qNpcTraces: { url: `${QDB}/src/corrections/Forever/traces/foreverNpcTraces.lua`, dir: "questiedb/corrections", file: "foreverNpcTraces.lua" },
  qNpcFixes: { url: `${QDB}/src/corrections/Forever/foreverNPCFixes.lua`, dir: "questiedb/corrections", file: "foreverNPCFixes.lua" },
  qObjectBase: { url: `${QDB}/src/corrections/Forever/generated/foreverBaseObject.lua`, dir: "questiedb/corrections", file: "foreverBaseObject.lua" },
  qObjectTraces: { url: `${QDB}/src/corrections/Forever/traces/foreverObjectTraces.lua`, dir: "questiedb/corrections", file: "foreverObjectTraces.lua" },
  qObjectFixes: { url: `${QDB}/src/corrections/Forever/foreverObjectFixes.lua`, dir: "questiedb/corrections", file: "foreverObjectFixes.lua" },
  qQuestMeta: { url: `${QDB}/src/meta/questMeta.lua`, dir: "questiedb/meta", file: "questMeta.lua" },
  qNpcMeta: { url: `${QDB}/src/meta/npcMeta.lua`, dir: "questiedb/meta", file: "npcMeta.lua" },
  qObjectMeta: { url: `${QDB}/src/meta/objectMeta.lua`, dir: "questiedb/meta", file: "objectMeta.lua" },
  // items: who drops, sells or rewards Forever items (no chances or prices)
  qItemBase: { url: `${QDB}/src/corrections/Forever/generated/foreverBaseItem.lua`, dir: "questiedb/corrections", file: "foreverBaseItem.lua" },
  qItemTraces: { url: `${QDB}/src/corrections/Forever/traces/foreverItemTraces.lua`, dir: "questiedb/corrections", file: "foreverItemTraces.lua" },
  qItemFixes: { url: `${QDB}/src/corrections/Forever/foreverItemFixes.lua`, dir: "questiedb/corrections", file: "foreverItemFixes.lua" },
  qItemMeta: { url: `${QDB}/src/meta/itemMeta.lua`, dir: "questiedb/meta", file: "itemMeta.lua" },
  qEnumIcons: { url: `${QDB}/src/corrections/enum/icons.lua`, dir: "questiedb/enum", file: "icons.lua" },
  qEnumItems: { url: `${QDB}/src/corrections/enum/items.lua`, dir: "questiedb/enum", file: "items.lua" },
  qEnumNpcs: { url: `${QDB}/src/corrections/enum/npcs.lua`, dir: "questiedb/enum", file: "npcs.lua" },
  qEnumPhases: { url: `${QDB}/src/corrections/enum/phases.lua`, dir: "questiedb/enum", file: "phases.lua" },
  qEnumWaypoints: { url: `${QDB}/src/corrections/enum/waypoints.lua`, dir: "questiedb/enum", file: "waypoints.lua" },
  qNormalize: { url: `${QDB}/src/meta/normalize.lua`, dir: "questiedb/meta", file: "normalize.lua" },
  qTablePatch: { url: `${QDB}/src/corrections/tablePatch.lua`, dir: "questiedb/meta", file: "tablePatch.lua" },
  qEnumConstants: { url: `${QDB}/src/corrections/enum/constants.lua`, dir: "questiedb/enum", file: "constants.lua" },
  qEnumExpansions: { url: `${QDB}/src/corrections/enum/expansions.lua`, dir: "questiedb/enum", file: "expansions.lua" },
  qEnumFactions: { url: `${QDB}/src/corrections/enum/factions.lua`, dir: "questiedb/enum", file: "factions.lua" },
  qEnumProfessions: { url: `${QDB}/src/corrections/enum/professions.lua`, dir: "questiedb/enum", file: "professions.lua" },
  qEnumQuests: { url: `${QDB}/src/corrections/enum/quests.lua`, dir: "questiedb/enum", file: "quests.lua" },
  qEnumZones: { url: `${QDB}/src/corrections/enum/zones.lua`, dir: "questiedb/enum", file: "zones.lua" },
  // names for quest zones, quest categories and reputation factions
  areaTable: { url: `https://wago.tools/db2/AreaTable/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `AreaTable.${FOREVER_BUILD}.csv` },
  questSort: { url: `https://wago.tools/db2/QuestSort/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `QuestSort.${FOREVER_BUILD}.csv` },
  faction: { url: `https://wago.tools/db2/Faction/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `Faction.${FOREVER_BUILD}.csv` },
  questV2: { url: `https://wago.tools/db2/QuestV2/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `QuestV2.${FOREVER_BUILD}.csv` },
  // subzone outlines: the explored-map overlays of each zone map (rectangles in map art pixels)
  // dungeon and raid bosses (name, instance map, order) and item sets (pieces; bonuses)
  dungeonEncounter: { url: `https://wago.tools/db2/DungeonEncounter/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `DungeonEncounter.${FOREVER_BUILD}.csv` },
  itemSet: { url: `https://wago.tools/db2/ItemSet/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `ItemSet.${FOREVER_BUILD}.csv` },
  itemSetSpell: { url: `https://wago.tools/db2/ItemSetSpell/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `ItemSetSpell.${FOREVER_BUILD}.csv` },
  worldMapOverlay: { url: `https://wago.tools/db2/WorldMapOverlay/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `WorldMapOverlay.${FOREVER_BUILD}.csv` },
  uiMapXMapArt: { url: `https://wago.tools/db2/UiMapXMapArt/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `UiMapXMapArt.${FOREVER_BUILD}.csv` },
  uiMapArtStyleLayer: { url: `https://wago.tools/db2/UiMapArtStyleLayer/csv?build=${FOREVER_BUILD}`, dir: "wago", file: `UiMapArtStyleLayer.${FOREVER_BUILD}.csv` },
};
// AllTheThings (MIT): its WoW: Forever ("Camelot") database, at a pinned tag, for vendors, item
// costs and reputation requirements the open data lacks (tools/att.mjs reads it).
export const ATT_TAG = process.env.ATT_TAG || "5.5.8";
export const ATT_FILES = ["Character", "Craftables", "ExpansionFeatures", "HiddenQuestTriggers", "Holidays", "Instances",
  "NeverImplemented", "Professions", "Promotions", "PVP", "Secrets", "Unsorted", "WorldDrops", "Zones"];
for (const name of ATT_FILES) {
  INPUTS["att" + name] = { url: `https://raw.githubusercontent.com/ATTWoWAddon/AllTheThings/${ATT_TAG}/db/Camelot/Categories/${name}.lua`,
                           dir: `att/${ATT_TAG}`, file: `${name}.lua` };
}

export function inputPath(key) {
  const { dir, file } = INPUTS[key];
  return path.join(CACHE, dir, file);
}

async function download(key) {
  const { url } = INPUTS[key];
  const dest = inputPath(key);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  if (!force && fs.existsSync(dest) && fs.statSync(dest).size > 0) {
    console.log(`skip   ${key} (cached ${fs.statSync(dest).size} bytes)`);
    return;
  }
  process.stdout.write(`fetch  ${key} <- ${url}\n`);
  const res = await fetch(url, { headers: { "User-Agent": UA }, redirect: "follow" });
  if (!res.ok) throw new Error(`${key}: HTTP ${res.status} for ${url}`);
  await pipeline(Readable.fromWeb(res.body), fs.createWriteStream(dest));
  console.log(`       ${key} -> ${dest} (${fs.statSync(dest).size} bytes)`);
}

function unzipCmangos() {
  const zip = inputPath("cmangosZip");
  const dir = path.dirname(zip);
  const existing = fs.readdirSync(dir).filter((f) => f.endsWith(".sql"));
  if (existing.length && !force) { console.log(`skip   unzip (${existing[0]})`); return; }
  console.log("unzip  classic-world-db.zip");
  if (process.platform === "win32") {
    execFileSync("powershell", ["-NoProfile", "-Command", `Expand-Archive -Force -LiteralPath '${zip}' -DestinationPath '${dir}'`], { stdio: "inherit" });
  } else {
    execFileSync("unzip", ["-o", "-q", zip, "-d", dir], { stdio: "inherit" });
  }
}

export function cmangosSqlPath() {
  const dir = path.dirname(inputPath("cmangosZip"));
  const f = fs.readdirSync(dir).find((x) => x.endsWith(".sql"));
  if (!f) throw new Error("no .sql in " + dir + " (run fetch.mjs)");
  return path.join(dir, f);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  for (const key of Object.keys(INPUTS)) await download(key);
  unzipCmangos();
  console.log("done. SQL:", cmangosSqlPath());
}
