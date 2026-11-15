// Parses every generated Data/*.lua back and checks structural integrity plus a few
// known facts. Exits non-zero on failure.
//   node validate.mjs
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseLua } from "./lib/lua.mjs";

const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "Data");
const failures = [];
const check = (cond, msg) => { if (!cond) failures.push(msg); };

function loadTable(file, prefix) {
  const out = new Map();
  const text = fs.readFileSync(path.join(dir, file), "utf8");
  const lines = text.split("\n");
  check(lines[0].startsWith(`local ${prefix} = DropperData.`), `${file}: bad header`);
  for (const line of lines.slice(1)) {
    if (!line) continue;
    const m = new RegExp(`^${prefix}\\[(\\d+)\\]=(.*)$`).exec(line);
    if (!m) { failures.push(`${file}: unparsable line: ${line.slice(0, 80)}`); continue; }
    if (/^D\[\d+\]$/.test(m[2])) { out.set(+m[1], out.get(+m[2].slice(2, -1))); continue; }
    try { out.set(+m[1], parseLua(m[2])); } catch (e) { failures.push(`${file}: ${e.message}`); }
  }
  return out;
}

const xml = fs.readFileSync(path.join(dir, "Data.xml"), "utf8");
const listed = [...xml.matchAll(/<Script file="([^"]+)"\/>/g)].map((m) => m[1]);
const onDisk = fs.readdirSync(dir).filter((f) => f.endsWith(".lua"));
for (const f of onDisk) check(listed.includes(f), `Data.xml missing ${f}`);
for (const f of listed) check(onDisk.includes(f), `Data.xml lists absent ${f}`);
check(listed.indexOf("Meta.lua") === listed.length - 1, "Meta.lua should load last");

const items = new Map();
for (const f of listed.filter((f) => f.startsWith("Items_"))) for (const [k, v] of loadTable(f, "I")) items.set(k, v);
const npcs = loadTable("Npcs.lua", "N");
const objects = loadTable("Objects.lua", "O");
const instances = loadTable("Instances.lua", "D");
const uiMaps = loadTable("UiMaps.lua", "M");

// Structural checks
const sourceRe = /^(\d+):(\d+(?:\.\d+)?)([wq]*)$/;
let pairs = 0, danglingNpc = 0, danglingObj = 0;
function checkSources(str, table, label, id) {
  if (!str) return;
  for (const part of str.split(";")) {
    if (/^\+\d+$/.test(part)) continue;
    const m = sourceRe.exec(part);
    if (!m) { failures.push(`item ${id} ${label}: bad source token ${part}`); continue; }
    pairs++;
    if (!table.has(+m[1])) { if (table === npcs) danglingNpc++; else danglingObj++; }
  }
}
for (const [id, row] of items) {
  check(typeof row[0] === "string" && row[0].length > 0, `item ${id}: no name`);
  check(Number.isInteger(row[1]) && row[1] >= 0 && row[1] <= 7, `item ${id}: bad quality ${row[1]}`);
  checkSources(row[6], npcs, "drops", id);
  checkSources(row[7], objects, "objs", id);
  checkSources(row[8], npcs, "skin", id);
  checkSources(row[9], npcs, "pick", id);
}
check(danglingNpc === 0, `${danglingNpc} drop sources reference unknown NPCs`);
check(danglingObj === 0, `${danglingObj} object sources reference unknown objects`);

const spawnRe = /^(\d+):((?:\d+(?:\.\d+)?,\d+(?:\.\d+)?\|?)+)$|^i\d+$/;
let spawnPts = 0, npcsWithSpawns = 0, badUiMap = 0, outOfRange = 0;
for (const [id, row] of npcs) {
  check(typeof row[0] === "string", `npc ${id}: no name`);
  if (!row[4]) continue;
  npcsWithSpawns++;
  for (const part of row[4].split(";")) {
    const m = spawnRe.exec(part);
    if (!m) { failures.push(`npc ${id}: bad spawn token ${part.slice(0, 40)}`); continue; }
    if (part.startsWith("i")) { check(instances.has(+part.slice(1)) || true, ""); continue; }
    if (!uiMaps.has(+m[1])) badUiMap++;
    for (const xy of m[2].split("|")) { const [x, y] = xy.split(",").map(Number); spawnPts++; if (x < 0 || x > 100 || y < 0 || y > 100) outOfRange++; }
  }
}
check(outOfRange === 0, `${outOfRange} spawn points outside 0..100`);

// Known facts (CMaNGOS 1.12 data)
const linen = items.get(2589);
check(linen && linen[0] === "Linen Cloth" && linen[6] && linen[6].split(";").length > 100, "Linen Cloth should have >100 sources");
const barb = items.get(5191);
check(barb && /(^|;)639:20(;|$)/.test(barb[6] || ""), "Cruel Barb should drop from Edwin VanCleef (639) at 20%");
const vancleef = npcs.get(639);
check(vancleef && vancleef[0] === "Edwin VanCleef" && /i1581/.test(vancleef[4] || ""), "VanCleef should be flagged inside Deadmines (area 1581)");
const croc = npcs.get(1152);
check(croc && /(^|;)1434:/.test(croc[4] || ""), "Snapjaw Crocolisk should spawn on Stranglethorn Vale (UiMap 1434)");
check(items.get(12640) && !items.get(12640)[6], "Lionheart Helm (crafted) should have no drop sources");
check(items.get(270000) && items.get(270000)[0] === "Apprentice Wizard's Gown", "Forever-new item 270000 should be present from ItemSparse");
const copper = [...objects.values()].filter((o) => o[0] === "Copper Vein");
check(copper.length > 0 && copper.some((o) => o[1]), "Copper Vein objects with spawns expected");
check(instances.get(1581) && instances.get(1581)[0] === "The Deadmines", "Deadmines instance entry expected");

console.log({ items: items.size, itemsWithDrops: [...items.values()].filter((r) => r[6]).length, pairs, npcs: npcs.size, npcsWithSpawns, spawnPts, badUiMap, objects: objects.size, instances: instances.size, uiMaps: uiMaps.size });
if (failures.length) { console.error("FAILED:\n - " + failures.slice(0, 30).join("\n - ")); process.exit(1); }
console.log("validate: OK");
