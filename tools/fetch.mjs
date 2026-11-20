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
export const FOREVER_BUILD = process.env.FOREVER_BUILD || "1.60.1.70938";
// Classic Era client, used only to tell Classic/SoD recipes apart from Forever-new ones.
export const ERA_BUILD = process.env.ERA_BUILD || "1.15.9.70576";
const force = process.argv.includes("--force");
const UA = "DropperTools/0.1 (WoW Forever addon data pipeline)";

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
  eraSkillLineAbility: { url: `https://wago.tools/db2/SkillLineAbility/csv?build=${ERA_BUILD}`, dir: "wago", file: `SkillLineAbility.era.${ERA_BUILD}.csv` },
};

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
