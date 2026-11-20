// Builds Dropper/Data/*.lua from the extracted CMaNGOS tables, QuestieDB spawns and the
// Forever client item list.
//   node build.mjs
//
// Loot semantics follow CMaNGOS LootMgr (mangos-classic):
//  * groupid 0 rows roll independently with their own chance.
//  * groupid > 0 rows form a group that yields exactly one item: explicitly-chanced rows
//    first (their chance), then equal-chanced rows (chance 0) share what is left.
//  * mincountOrRef < 0 is a reference to reference_loot_template[-mincountOrRef]; the row's
//    own chance gates it, maxcount is the number of rolls, and a non-zero groupid means only
//    that group of the referenced template is processed.
//  * ChanceOrQuestChance < 0 means "only drops for players on a quest" (quest flag).
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { CACHE, FOREVER_BUILD, inputPath } from "./fetch.mjs";
import { parseLua, extractLuaStringBlocks, luaString, luaNumber } from "./lib/lua.mjs";
import { parseCsv, csvIndex } from "./lib/csv.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const DATA_DIR = path.join(here, "..", "Data");
const t0 = Date.now();

// ---------------------------------------------------------------- load inputs
function table(name) {
  const j = JSON.parse(fs.readFileSync(path.join(CACHE, "extract", name + ".json"), "utf8"));
  const idx = Object.fromEntries(j.columns.map((c, i) => [c.toLowerCase(), i]));
  return { rows: j.rows, col: (r, c) => r[idx[c.toLowerCase()]] };
}
const lootTables = {
  creature: table("creature_loot_template"),
  reference: table("reference_loot_template"),
  gameobject: table("gameobject_loot_template"),
  skinning: table("skinning_loot_template"),
  pickpocketing: table("pickpocketing_loot_template"),
};
const creatureTemplate = table("creature_template");
const itemTemplate = table("item_template");
const gameobjectTemplate = table("gameobject_template");
const creatureSpawns = table("creature");
const creatureSpawnEntry = table("creature_spawn_entry");

function readLuaBlock(file, varName) {
  const blocks = extractLuaStringBlocks(fs.readFileSync(inputPath(file), "utf8"));
  if (!blocks[varName]) throw new Error(`${file}: block ${varName} not found (have ${Object.keys(blocks).join(", ")})`);
  return parseLua(blocks[varName]);
}
const qNpc = readLuaBlock("qNpc", "QuestieDB.npcData");
const qObject = readLuaBlock("qObject", "QuestieDB.objectData");
const areaMain = readLuaBlock("qAreaToUiMap", "ZoneDB.private.areaIdToUiMapId");
const areaOverride = readLuaBlock("qAreaToUiMap", "ZoneDB.private.areaIdToUiMapIdOverride");
const areaToUiMap = { ...areaMain, ...areaOverride };
delete areaToUiMap.__array;
const wowheadDrops = (() => {
  const blocks = extractLuaStringBlocks(fs.readFileSync(inputPath("qDrops"), "utf8"));
  const key = Object.keys(blocks).find((k) => /wowheadData$/.test(k));
  return key ? parseLua(blocks[key]) : {};
})();
// dungeons.lua is plain Lua (not a string block): { [areaId] = {"Name", {altAreaIds} | nil, parentAreaId, {{area,x,y},...}} }
const dungeons = (() => {
  // Battleground entrances are faction conditionals; keep both so each becomes an entrance entry.
  const src = fs.readFileSync(inputPath("qDungeons"), "utf8").replace(/\(isHorde and (\{[^{}]*\})\) or (\{[^{}]*\})/g, "$1, $2");
  const m = /local dungeons = (\{[\s\S]*?\n\})/.exec(src);
  if (!m) throw new Error("dungeons.lua: table not found");
  const t = parseLua(m[1]);
  const byArea = {};
  for (const [areaId, v] of Object.entries(t)) {
    if (areaId === "__array") continue;
    byArea[areaId] = { name: v[0], parentArea: v[2], entrances: v[3] || [] };
    for (const alt of v[1] || []) byArea[alt] = byArea[areaId];
  }
  return byArea;
})();

const itemSparse = parseCsv(fs.readFileSync(inputPath("itemSparse"), "utf8"));
const itemDb2 = parseCsv(fs.readFileSync(inputPath("item"), "utf8"));
const uiMapCsv = parseCsv(fs.readFileSync(inputPath("uiMap"), "utf8"));

console.log(`inputs loaded in ${((Date.now() - t0) / 1000).toFixed(1)}s`);

// ---------------------------------------------------------------- loot resolution
function indexLoot(t) {
  const byEntry = new Map();
  for (const r of t.rows) {
    const e = t.col(r, "entry");
    let list = byEntry.get(e);
    if (!list) byEntry.set(e, (list = []));
    list.push({
      item: t.col(r, "item"),
      chance: t.col(r, "ChanceOrQuestChance"),
      group: t.col(r, "groupid"),
      minOrRef: t.col(r, "mincountOrRef"),
      maxcount: t.col(r, "maxcount"),
    });
  }
  return byEntry;
}
const loot = Object.fromEntries(Object.entries(lootTables).map(([k, t]) => [k, indexLoot(t)]));

const refCache = new Map(); // key "id:group" -> Map(item -> {p, quest})

// Returns Map(itemId -> { p: probability 0..1, quest: bool })
function resolve(store, entryId, onlyGroup = 0, depth = 0) {
  const rows = store.get(entryId);
  const out = new Map();
  if (!rows || depth > 8) return out;
  const add = (item, p, quest) => {
    const cur = out.get(item);
    if (cur) { cur.p = 1 - (1 - cur.p) * (1 - p); cur.quest = cur.quest && quest; }
    else out.set(item, { p, quest });
  };
  // entries (ungrouped items and all references) vs groups (grouped plain items)
  const entries = [];
  const groups = new Map();
  for (const r of rows) {
    if (r.group > 0 && r.minOrRef > 0) {
      let g = groups.get(r.group);
      if (!g) groups.set(r.group, (g = []));
      g.push(r);
    } else entries.push(r);
  }
  const processGroup = (g, scale) => {
    const explicit = g.filter((r) => r.chance !== 0);
    const equal = g.filter((r) => r.chance === 0);
    let sum = 0;
    for (const r of explicit) { const c = Math.min(Math.abs(r.chance), 100); sum += c; add(r.item, scale * c / 100, r.chance < 0); }
    const rest = Math.max(0, 100 - sum);
    for (const r of equal) add(r.item, scale * (rest / equal.length) / 100, false);
  };
  if (onlyGroup > 0) {
    const g = groups.get(onlyGroup);
    if (g) processGroup(g, 1);
    return out;
  }
  for (const r of entries) {
    const gate = Math.abs(r.chance) >= 100 ? 1 : Math.abs(r.chance) / 100;
    if (gate === 0) continue;
    if (r.minOrRef < 0) {
      const key = `${-r.minOrRef}:${r.group}`;
      let inner = refCache.get(key);
      if (!inner) { inner = resolve(loot.reference, -r.minOrRef, r.group, depth + 1); refCache.set(key, inner); }
      const rolls = Math.max(1, r.maxcount || 1);
      for (const [item, v] of inner) add(item, gate * (1 - Math.pow(1 - v.p, rolls)), v.quest || r.chance < 0);
    } else {
      add(r.item, gate, r.chance < 0);
    }
  }
  for (const g of groups.values()) processGroup(g, 1);
  return out;
}

// ---------------------------------------------------------------- creatures
const npcs = new Map(); // id -> { name, sub, min, max, rank, spawns:{uiMap:[[x,y]]}, inst:Set(areaId), zone }
const itemSources = new Map(); // itemId -> { drops:[], objs:[], skin:[], pick:[] }
function src(itemId) {
  let s = itemSources.get(itemId);
  if (!s) itemSources.set(itemId, (s = { drops: [], objs: [], skin: [], pick: [] }));
  return s;
}
const sharedLoot = new Map(); // lootId -> count of creatures using it (for stats)
for (const r of creatureTemplate.rows) {
  const c = (n) => creatureTemplate.col(r, n);
  const id = c("Entry");
  // flags: 1 friendly to Alliance, 2 friendly to Horde, 4 has an NPC function (vendor/trainer/...)
  npcs.set(id, { name: c("Name"), sub: c("SubName") || "", min: c("MinLevel"), max: c("MaxLevel"), rank: c("Rank"), spawns: {}, inst: new Set(), zone: 0, type: c("CreatureType"), flags: c("NpcFlags") ? 4 : 0 });
  const lootId = c("LootId");
  if (lootId) {
    sharedLoot.set(lootId, (sharedLoot.get(lootId) || 0) + 1);
    for (const [item, v] of resolve(loot.creature, lootId)) src(item).drops.push({ id, p: v.p, quest: v.quest });
  }
  const skinId = c("SkinningLootId");
  if (skinId) for (const [item, v] of resolve(loot.skinning, skinId)) src(item).skin.push({ id, p: v.p, quest: v.quest });
  const pickId = c("PickpocketLootId");
  if (pickId) for (const [item, v] of resolve(loot.pickpocketing, pickId)) src(item).pick.push({ id, p: v.p, quest: v.quest });
}

// Game objects: chests/veins/herbs are type 3 with data1 = loot id.
const objects = new Map(); // id -> { name, spawns, inst }
for (const r of gameobjectTemplate.rows) {
  const c = (n) => gameobjectTemplate.col(r, n);
  if (c("type") !== 3 || !c("data1")) continue;
  const id = c("entry");
  objects.set(id, { name: c("name"), spawns: {}, inst: new Set() });
  for (const [item, v] of resolve(loot.gameobject, c("data1"))) src(item).objs.push({ id, p: v.p, quest: v.quest });
}

// ---------------------------------------------------------------- spawns (QuestieDB, Forever-converted)
function applySpawns(target, spawnsField) {
  if (!spawnsField || typeof spawnsField !== "object") return;
  for (const [areaId, pts] of Object.entries(spawnsField)) {
    if (areaId === "__array") continue;
    const area = Number(areaId);
    const uiMap = areaToUiMap[area];
    for (const pt of pts) {
      if (!Array.isArray(pt)) continue;
      const [x, y] = pt;
      if (x < 0 || y < 0) { target.inst.add(area); continue; }
      if (!uiMap) { target.inst.add(area); continue; }
      (target.spawns[uiMap] ||= []).push([x, y]);
    }
  }
}
let npcWithSpawns = 0, npcQuestieOnly = 0;
for (const [idStr, row] of Object.entries(qNpc)) {
  if (idStr === "__array") continue;
  const id = Number(idStr);
  let n = npcs.get(id);
  if (!n) { // NPC known to QuestieDB but not CMaNGOS (Forever-new or corrected)
    n = { name: row[0], sub: row[13] || "", min: row[3] || 0, max: row[4] || 0, rank: row[5] || 0, spawns: {}, inst: new Set(), zone: 0, type: 0, flags: row[14] ? 4 : 0 };
    npcs.set(id, n); npcQuestieOnly++;
  } else if (row[0]) n.name = row[0]; // QuestieDB carries Forever name corrections
  applySpawns(n, row[6]);
  if (row[8]) n.zone = row[8];
  const friendly = typeof row[12] === "string" ? row[12] : "";
  if (friendly.includes("A")) n.flags |= 1;
  if (friendly.includes("H")) n.flags |= 2;
  if (Object.keys(n.spawns).length) npcWithSpawns++;
}
for (const [idStr, row] of Object.entries(qObject)) {
  if (idStr === "__array") continue;
  const o = objects.get(Number(idStr));
  if (!o) continue;
  applySpawns(o, row[3]);
}
// Fallback zone hint from CMaNGOS spawn map for NPCs with nothing: record instance map presence only.
const spawnEntry = new Map();
for (const r of creatureSpawnEntry.rows) {
  const g = creatureSpawnEntry.col(r, "guid");
  (spawnEntry.get(g) || spawnEntry.set(g, []).get(g)).push(creatureSpawnEntry.col(r, "entry"));
}
const mapCounts = new Map(); // npc -> Map(mapId -> count)
for (const r of creatureSpawns.rows) {
  const guid = creatureSpawns.col(r, "guid");
  const ids = creatureSpawns.col(r, "id") ? [creatureSpawns.col(r, "id")] : spawnEntry.get(guid) || [];
  const map = creatureSpawns.col(r, "map");
  for (const id of ids) {
    let m = mapCounts.get(id);
    if (!m) mapCounts.set(id, (m = new Map()));
    m.set(map, (m.get(map) || 0) + 1);
  }
}

// ---------------------------------------------------------------- items
const items = new Map(); // id -> { name, q, cls, sub, ilvl, rlvl }
{
  const h = itemSparse.header;
  const iId = csvIndex(h, "ID"), iName = csvIndex(h, "Display_lang"), iQ = csvIndex(h, "OverallQualityID"), iIlvl = csvIndex(h, "ItemLevel"), iRlvl = csvIndex(h, "RequiredLevel");
  for (const r of itemSparse.rows) {
    const id = Number(r[iId]);
    if (!r[iName]) continue; // hidden item: no name yet
    items.set(id, { name: r[iName], q: Number(r[iQ]), cls: 0, sub: 0, ilvl: Number(r[iIlvl]), rlvl: Number(r[iRlvl]), forever: true });
  }
  const h2 = itemDb2.header;
  const jId = csvIndex(h2, "ID"), jCls = csvIndex(h2, "ClassID"), jSub = csvIndex(h2, "SubclassID");
  for (const r of itemDb2.rows) {
    const it = items.get(Number(r[jId]));
    if (it) { it.cls = Number(r[jCls]); it.sub = Number(r[jSub]); }
  }
}
let classicOnlyItems = 0;
for (const r of itemTemplate.rows) {
  const c = (n) => itemTemplate.col(r, n);
  const id = c("entry");
  if (items.has(id)) continue;
  items.set(id, { name: c("name"), q: c("Quality"), cls: c("class"), sub: c("subclass"), ilvl: c("ItemLevel"), rlvl: c("RequiredLevel"), forever: false });
  classicOnlyItems++;
}

// ---------------------------------------------------------------- recipes (Forever client DB2 + CMaNGOS learn-at)
// Profession skill lines; class/spec lines, SoD engraving, companions and test lines are excluded.
const PROFESSIONS = new Set([171, 164, 333, 202, 165, 197, 186, 185, 129, 40, 356, 182, 393]);
const JUNK_NAME = /\[DNT\]|\(DND\)|\(Test\)|\bOLD\b|\bTEST\b|Deprecated|UNUSED|zzOLD/;
const recipes = new Map(); // spellId -> { name, skill, learnAt, yellow, grey, item, count, reagents:[[id,n]], teachItem }
const professionNames = new Map();
let recipeStats = {};
{
  const csv = (k) => { const c = parseCsv(fs.readFileSync(inputPath(k), "utf8")); return { rows: c.rows, ix: (n) => csvIndex(c.header, n) }; };
  const sl = csv("skillLine");
  for (const r of sl.rows) { const id = Number(r[sl.ix("ID")]); if (PROFESSIONS.has(id)) professionNames.set(id, r[sl.ix("DisplayName_lang")]); }
  const sn = csv("spellName");
  const spellNames = new Map(sn.rows.map((r) => [Number(r[sn.ix("ID")]), r[sn.ix("Name_lang")]]));
  const se = csv("spellEffect");
  const creates = new Map();
  for (const r of se.rows) {
    if (Number(r[se.ix("Effect")]) !== 24) continue; // SPELL_EFFECT_CREATE_ITEM
    const item = Number(r[se.ix("EffectItemType")]);
    if (!item) continue;
    const count = Math.max(1, Math.round(Number(r[se.ix("EffectBasePointsF")]) || 1));
    creates.set(Number(r[se.ix("SpellID")]), { item, count });
  }
  const sla = csv("skillLineAbility");
  const abilities = new Map();
  for (const r of sla.rows) {
    const skill = Number(r[sla.ix("SkillLine")]);
    if (!PROFESSIONS.has(skill)) continue;
    const spell = Number(r[sla.ix("Spell")]);
    if (abilities.has(spell)) continue;
    abilities.set(spell, { skill, minRank: Number(r[sla.ix("MinSkillLineRank")]), yellow: Number(r[sla.ix("TrivialSkillLineRankLow")]), grey: Number(r[sla.ix("TrivialSkillLineRankHigh")]) });
  }

  // learn-at skill: trainers (teach spell -> trigger -> recipe) and recipe items (RequiredSkillRank)
  const teaches = new Map(); // teach spell -> recipe spell
  const spellTpl = table("spell_template");
  for (const r of spellTpl.rows) {
    for (const i of [1, 2, 3]) {
      if (spellTpl.col(r, "Effect" + i) === 36) { const t = spellTpl.col(r, "EffectTriggerSpell" + i); if (t) teaches.set(spellTpl.col(r, "Id"), t); }
    }
  }
  const learnAt = new Map();
  const setLearn = (recipe, v) => { if (v > 0 && (!learnAt.has(recipe) || v < learnAt.get(recipe))) learnAt.set(recipe, v); };
  for (const t of ["npc_trainer", "npc_trainer_template"]) {
    const tr = table(t);
    for (const r of tr.rows) {
      const spell = tr.col(r, "spell");
      setLearn(teaches.get(spell) || spell, tr.col(r, "reqskillvalue"));
    }
  }
  const teachItem = new Map();
  for (const r of itemTemplate.rows) {
    const c = (n) => itemTemplate.col(r, n);
    if (c("class") !== 9) continue; // recipe items
    for (const s of [c("spellid_1"), c("spellid_2")]) {
      if (!s || s === 483) continue; // 483 = generic "Learning"
      const recipe = teaches.get(s) || s;
      if (!teachItem.has(recipe)) teachItem.set(recipe, c("entry"));
      setLearn(recipe, c("RequiredSkillRank"));
    }
  }

  // Origin: 0 = Classic, 1 = Season of Discovery (in the Era client, high spell id), 2 = new in Forever.
  const eraSla = csv("eraSkillLineAbility");
  const inEra = new Set(eraSla.rows.map((r) => Number(r[eraSla.ix("Spell")])));
  const originOf = (spell) => (inEra.has(spell) ? (spell < 400000 ? 0 : 1) : 2);

  const sr = csv("spellReagents");
  let skippedJunk = 0, skippedNoProf = 0;
  for (const r of sr.rows) {
    const spell = Number(r[sr.ix("SpellID")]);
    const ab = abilities.get(spell);
    if (!ab) { skippedNoProf++; continue; }
    const name = spellNames.get(spell) || "";
    if (!name || JUNK_NAME.test(name)) { skippedJunk++; continue; }
    const reagents = [];
    for (let i = 0; i < 8; i++) {
      const it = Number(r[sr.ix("Reagent_" + i)]), n = Number(r[sr.ix("ReagentCount_" + i)]);
      if (it > 0 && n > 0) reagents.push([it, n]);
    }
    if (!reagents.length) continue;
    const made = creates.get(spell);
    recipes.set(spell, {
      name, skill: ab.skill,
      learnAt: learnAt.get(spell) || (ab.minRank > 1 ? ab.minRank : 0),
      yellow: ab.yellow, grey: ab.grey,
      item: made ? made.item : 0, count: made ? made.count : 0,
      reagents, teachItem: teachItem.get(spell) || 0,
      origin: originOf(spell),
    });
  }
  const all = [...recipes.values()];
  recipeStats = {
    recipes: recipes.size, skippedJunk, skippedNoProf,
    withLearnAt: all.filter((x) => x.learnAt).length, withTeachItem: all.filter((x) => x.teachItem).length,
    recipesClassic: all.filter((x) => x.origin === 0).length, recipesSoD: all.filter((x) => x.origin === 1).length, recipesForever: all.filter((x) => x.origin === 2).length,
  };
}
// reagent item -> [{ spell, n }]
const usedIn = new Map();
for (const [spell, rec] of recipes) {
  for (const [it, n] of rec.reagents) (usedIn.get(it) || usedIn.set(it, []).get(it)).push({ spell, n });
}
// crafted item -> [spell] (recipes that create it)
const createdBy = new Map();
for (const [spell, rec] of recipes) {
  if (rec.item) (createdBy.get(rec.item) || createdBy.set(rec.item, []).get(rec.item)).push(spell);
}
function encodeCreatedBy(itemId) {
  const list = createdBy.get(itemId);
  if (!list) return null;
  list.sort((a, b) => {
    const ra = recipes.get(a), rb = recipes.get(b);
    return (ra.origin === 1) - (rb.origin === 1) || ra.skill - rb.skill || (ra.learnAt || ra.yellow || 0) - (rb.learnAt || rb.yellow || 0) || a - b;
  });
  return list.join(";");
}
function encodeUsedIn(itemId) {
  const list = usedIn.get(itemId);
  if (!list) return null;
  list.sort((a, b) => {
    const ra = recipes.get(a.spell), rb = recipes.get(b.spell);
    const sa = ra.learnAt || ra.yellow || 0, sb = rb.learnAt || rb.yellow || 0;
    return ra.skill - rb.skill || (ra.origin === 1) - (rb.origin === 1) || sa - sb || a.spell - b.spell;
  });
  return list.map((u) => `${u.spell}:${u.n}`).join(";");
}

// ---------------------------------------------------------------- emit
fs.rmSync(DATA_DIR, { recursive: true, force: true });
fs.mkdirSync(DATA_DIR, { recursive: true });

// Pruning: shared "world drop" reference tables attach >1,000 near-zero sources to every
// gem and green. Keep every source at or above MIN_CHANCE, always keep the top KEEP_TOP, and
// cap at MAX_SOURCES per item. The dropped count is recorded so the UI can say "+N more".
const MIN_CHANCE = Number(process.env.DROPPER_MIN_CHANCE ?? 0.05); // percent
const KEEP_TOP = 20;
const MAX_SOURCES = 120;
// QuestieDB's Wowhead-derived rates exist only for quest items and have tiny samples for
// incidental sources; off by default so all numbers share one origin (CMaNGOS).
const USE_WOWHEAD = process.env.DROPPER_USE_WOWHEAD === "1";
let prunedPairs = 0;

const pct = (p) => Math.round(p * 10000) / 100; // percent, 2 decimals
function encodeSources(list, itemId, allowWowhead) {
  if (!list.length) return null;
  const wh = USE_WOWHEAD && allowWowhead ? wowheadDrops[itemId] : null;
  const parts = list
    .map((s) => {
      let chance = pct(s.p), flag = "";
      if (wh && wh[s.id] != null) { chance = Math.round(wh[s.id] * 100) / 100; flag += "w"; }
      if (s.quest) flag += "q";
      return { id: s.id, chance, flag };
    })
    .sort((a, b) => b.chance - a.chance || a.id - b.id);
  const kept = parts.filter((p, i) => i < KEEP_TOP || p.chance >= MIN_CHANCE).slice(0, MAX_SOURCES);
  const dropped = parts.length - kept.length;
  prunedPairs += dropped;
  return kept.map((p) => `${p.id}:${luaNumber(p.chance)}${p.flag}`).join(";") + (dropped ? `;+${dropped}` : "");
}
function encodeSpawns(entity) {
  const parts = [];
  for (const [uiMap, pts] of Object.entries(entity.spawns)) {
    const seen = new Set();
    const uniq = pts.filter(([x, y]) => { const k = `${x},${y}`; if (seen.has(k)) return false; seen.add(k); return true; });
    parts.push(`${uiMap}:${uniq.map(([x, y]) => `${luaNumber(x)},${luaNumber(y)}`).join("|")}`);
  }
  for (const area of entity.inst) parts.push(`i${area}`);
  return parts.length ? parts.join(";") : null;
}
function trimNil(arr) { while (arr.length && arr[arr.length - 1] == null) arr.pop(); return arr; }
function luaRow(fields) { return "{" + trimNil(fields).map((f) => f == null ? "nil" : typeof f === "string" ? luaString(f) : luaNumber(f)).join(",") + "}"; }

const files = [];
function writeData(name, body) {
  const file = `${name}.lua`;
  fs.writeFileSync(path.join(DATA_DIR, file), body);
  files.push(file);
}

// Items in buckets of 10,000 ids so a file stays a few hundred KB.
const bucketed = new Map();
for (const id of [...items.keys()].sort((a, b) => a - b)) {
  const b = Math.floor(id / 10000);
  (bucketed.get(b) || bucketed.set(b, []).get(b)).push(id);
}
let itemsWithAnySource = 0, dropPairs = 0, itemsUsedInRecipes = 0, itemsCrafted = 0;
for (const [b, ids] of bucketed) {
  const lines = ["local I = DropperData.items"];
  for (const id of ids) {
    const it = items.get(id);
    const s = itemSources.get(id);
    const drops = s ? encodeSources(s.drops, id, true) : null;
    const objs = s ? encodeSources(s.objs, id, false) : null;
    const skin = s ? encodeSources(s.skin, id, false) : null;
    const pick = s ? encodeSources(s.pick, id, false) : null;
    const used = encodeUsedIn(id);
    const made = encodeCreatedBy(id);
    if (drops || objs || skin || pick) itemsWithAnySource++;
    if (used) itemsUsedInRecipes++;
    if (made) itemsCrafted++;
    if (s) dropPairs += s.drops.length;
    lines.push(`I[${id}]=${luaRow([it.name, it.q, it.cls, it.sub, it.ilvl, it.rlvl, drops, objs, skin, pick, used, made])}`);
  }
  writeData(`Items_${String(b).padStart(2, "0")}`, lines.join("\n") + "\n");
}
// Items referenced by loot but absent from both item lists (hidden Forever items etc.)
const orphanItems = [...itemSources.keys()].filter((id) => !items.has(id));

{
  const lines = ["local N = DropperData.npcs"];
  for (const id of [...npcs.keys()].sort((a, b) => a - b)) {
    const n = npcs.get(id);
    const zoneUi = n.zone ? areaToUiMap[n.zone] || null : null;
    lines.push(`N[${id}]=${luaRow([n.name, n.min, n.max, n.rank, encodeSpawns(n), zoneUi, n.sub || null, n.flags || null])}`);
  }
  writeData("Npcs", lines.join("\n") + "\n");
}
{
  const lines = ["local O = DropperData.objects"];
  for (const id of [...objects.keys()].sort((a, b) => a - b)) {
    const o = objects.get(id);
    lines.push(`O[${id}]=${luaRow([o.name, encodeSpawns(o)])}`);
  }
  writeData("Objects", lines.join("\n") + "\n");
}
{
  // Instance areas: name + parent zone UiMap + entrance coords, so "inside <dungeon>" can be shown and pinned.
  const lines = ["local D = DropperData.instances"];
  const seen = new Set();
  for (const [area, d] of Object.entries(dungeons)) {
    if (seen.has(d)) { lines.push(`D[${area}]=D[${[...Object.entries(dungeons)].find(([, v]) => v === d)[0]}]`); continue; }
    seen.add(d);
    const ent = d.entrances.map((e) => `${areaToUiMap[e[0]] || 0}:${luaNumber(e[1])},${luaNumber(e[2])}`).join(";");
    lines.push(`D[${area}]=${luaRow([d.name, areaToUiMap[d.parentArea] || null, ent || null])}`);
  }
  writeData("Instances", lines.join("\n") + "\n");
}
{
  // R[spellId]={name, skillLineId, learnAt, yellow, grey, createdItem, createdCount, "reagent:n;...", teachItem, origin}
  const lines = ["local R = DropperData.recipes", "local P = DropperData.professions"];
  for (const [id, name] of [...professionNames].sort((a, b) => a[0] - b[0])) lines.push(`P[${id}]=${luaString(name)}`);
  for (const id of [...recipes.keys()].sort((a, b) => a - b)) {
    const r = recipes.get(id);
    lines.push(`R[${id}]=${luaRow([r.name, r.skill, r.learnAt || 0, r.yellow || 0, r.grey || 0, r.item || 0, r.count || 0, r.reagents.map(([i, n]) => `${i}:${n}`).join(";"), r.teachItem || 0, r.origin || null])}`);
  }
  writeData("Recipes", lines.join("\n") + "\n");
}
{
  const h = uiMapCsv.header;
  const iName = csvIndex(h, "Name_lang"), iId = csvIndex(h, "ID");
  const lines = ["local M = DropperData.uiMapNames"];
  for (const r of uiMapCsv.rows) lines.push(`M[${r[iId]}]=${luaString(r[iName])}`);
  writeData("UiMaps", lines.join("\n") + "\n");
}

const meta = {
  generated: new Date().toISOString(),
  foreverBuild: FOREVER_BUILD,
  sources: ["cmangos/classic-db (GPLv3)", "Questie/QuestieDB data/Forever (GPLv3)", "wago.tools ItemSparse/Item/UiMap/Spell*/SkillLine* " + FOREVER_BUILD],
  pruning: { minChance: MIN_CHANCE, keepTop: KEEP_TOP, maxSources: MAX_SOURCES, prunedPairs },
  counts: { items: items.size, itemsWithAnySource, dropPairs, npcs: npcs.size, npcWithSpawns, npcQuestieOnly, objects: objects.size, classicOnlyItems, orphanLootItems: orphanItems.length, itemsUsedInRecipes, itemsCrafted, ...recipeStats },
};
writeData("Meta", `DropperData.meta=${JSON.stringify(meta).replace(/"(\w+)":/g, "$1=").replace(/\[/g, "{").replace(/\]/g, "}")}\n`);

// Load order manifest: the TOC includes this XML.
const xml = ['<Ui xmlns="http://www.blizzard.com/wow/ui/">', ...files.map((f) => `  <Script file="${f}"/>`), "</Ui>", ""].join("\n");
fs.writeFileSync(path.join(DATA_DIR, "Data.xml"), xml);

fs.writeFileSync(path.join(CACHE, "build-summary.json"), JSON.stringify({ meta, orphanItems: orphanItems.slice(0, 50) }, null, 2));
console.log(JSON.stringify(meta.counts, null, 2));
console.log(`wrote ${files.length} data files to ${DATA_DIR} in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
