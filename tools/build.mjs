// Builds Woogle/Data/*.lua from the extracted CMaNGOS tables, QuestieDB spawns and the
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
  fishing: table("fishing_loot_template"),       // entry = area id (zone or subzone)
  item: table("item_loot_template"),             // entry = container item id (clams, lockboxes, sacks)
  disenchant: table("disenchant_loot_template"), // entry = item_template.DisenchantID
};
const creatureTemplate = table("creature_template");
const itemTemplate = table("item_template");
const gameobjectTemplate = table("gameobject_template");
const creatureSpawns = table("creature");
const creatureSpawnEntry = table("creature_spawn_entry");
const areatriggerTeleport = table("areatrigger_teleport"); // what an instance needs to enter

function readLuaBlock(file, varName) {
  const blocks = extractLuaStringBlocks(fs.readFileSync(inputPath(file), "utf8"));
  if (!blocks[varName]) throw new Error(`${file}: block ${varName} not found (have ${Object.keys(blocks).join(", ")})`);
  return parseLua(blocks[varName]);
}
// Where the sources disagree (idea 64): a count per kind and a few examples, in the build summary
// (build-summary.json "disagreements"); validate.mjs prints the counts. Nothing here changes data.
const disagreements = {};
function disagree(kind, example) {
  const d = (disagreements[kind] ||= { count: 0, examples: [] });
  d.count++;
  if (d.examples.length < 8) d.examples.push(example);
}
// QuestieDB quests/NPCs/objects with Forever corrections applied (corrections.mjs)
const corrected = JSON.parse(fs.readFileSync(path.join(CACHE, "corrected.json"), "utf8"));
// AllTheThings' Forever vendor items (att.mjs; MIT): vendors, item/currency costs and reputation
// requirements the open data lacks. Optional: without att.json nothing is added.
const attFile = path.join(CACHE, "att.json");
const att = fs.existsSync(attFile) ? JSON.parse(fs.readFileSync(attFile, "utf8")) : { vendors: {} };
// Lua tables arrive as objects keyed "1", "2", ...; turn one into an array (holes kept).
function seq(v) {
  if (v == null) return [];
  if (Array.isArray(v)) return v;
  const out = [];
  for (const [k, x] of Object.entries(v)) { const i = Number(k); if (Number.isInteger(i) && i >= 1) out[i - 1] = x; }
  return out;
}
// spawns: { [zoneId] = { {x, y[, phase]}, ... } } -> { zoneId: [[x, y], ...] }
function spawnsOf(v) {
  if (!v || typeof v !== "object") return null;
  const out = {};
  for (const [zone, pts] of Object.entries(v)) out[zone] = seq(pts).filter(Boolean).map((p) => seq(p));
  return out;
}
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

// Loot pools: reference tables ("id:group") that at least POOL_MIN_MOBS creatures roll on directly.
// Expanding them onto every mob is ~1.2M item-mob pairs; stored once as a pool (Data/Pools.lua) they
// are ~50,000 rows. Filled before the creature loop; resolve() leaves them out when asked to.
const POOL_MIN_MOBS = 10;
const poolKeys = new Set();
const poolId = (key) => { const [ref, group] = key.split(":").map(Number); return ref * 100 + group; };

// Returns Map(itemId -> { p: probability 0..1, quest: bool, min, max: stack size per roll })
// With `links` (an array), top-level references to a pool are not expanded but pushed onto it as
// { key, gate: 0..1, rolls, quest }.
function resolve(store, entryId, onlyGroup = 0, depth = 0, links = null) {
  const rows = store.get(entryId);
  const out = new Map();
  if (!rows || depth > 8) return out;
  const add = (item, p, quest, min = 1, max = 1) => {
    min = Math.max(1, min || 1); max = Math.max(min, max || 1);
    const cur = out.get(item);
    if (cur) { cur.p = 1 - (1 - cur.p) * (1 - p); cur.quest = cur.quest && quest; cur.min = Math.min(cur.min, min); cur.max = Math.max(cur.max, max); }
    else out.set(item, { p, quest, min, max });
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
    for (const r of explicit) { const c = Math.min(Math.abs(r.chance), 100); sum += c; add(r.item, scale * c / 100, r.chance < 0, r.minOrRef, r.maxcount); }
    const rest = Math.max(0, 100 - sum);
    for (const r of equal) add(r.item, scale * (rest / equal.length) / 100, false, r.minOrRef, r.maxcount);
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
      const rolls = Math.max(1, r.maxcount || 1);
      if (links && depth === 0 && poolKeys.has(key)) { links.push({ key, gate, rolls, quest: r.chance < 0 }); continue; }
      let inner = refCache.get(key);
      if (!inner) { inner = resolve(loot.reference, -r.minOrRef, r.group, depth + 1); refCache.set(key, inner); }
      for (const [item, v] of inner) add(item, gate * (1 - Math.pow(1 - v.p, rolls)), v.quest || r.chance < 0, v.min, v.max);
    } else {
      add(r.item, gate, r.chance < 0, r.minOrRef, r.maxcount);
    }
  }
  for (const g of groups.values()) processGroup(g, 1);
  return out;
}

// ---------------------------------------------------------------- creatures
const npcs = new Map(); // id -> { name, sub, min, max, rank, spawns:{uiMap:[[x,y]]}, inst:Set(areaId), zone }
// drops = every mob (pools expanded: world events and stats use it); direct = what the item's drop
// field stores, i.e. without the pools (those are in Data/Pools.lua and item field 25)
const itemSources = new Map(); // itemId -> { drops:[], direct:[], objs:[], skin:[], pick:[] }
function src(itemId) {
  let s = itemSources.get(itemId);
  if (!s) itemSources.set(itemId, (s = { drops: [], direct: [], objs: [], skin: [], pick: [] }));
  return s;
}
const sharedLoot = new Map(); // lootId -> count of creatures using it (for stats)
// Which reference tables are pools: count the creatures rolling on each directly
{
  const users = new Map();
  for (const r of creatureTemplate.rows) {
    const lootId = creatureTemplate.col(r, "LootId");
    for (const row of (lootId && loot.creature.get(lootId)) || []) {
      if (row.minOrRef >= 0 || (row.group > 0 && row.minOrRef > 0)) continue;
      const key = `${-row.minOrRef}:${row.group}`;
      (users.get(key) || users.set(key, new Set()).get(key)).add(creatureTemplate.col(r, "Entry"));
    }
  }
  for (const [key, set] of users) if (set.size >= POOL_MIN_MOBS) poolKeys.add(key);
}
const poolMobs = new Map(); // pool key -> [{ id: npcId, gate, rolls, quest }]
for (const r of creatureTemplate.rows) {
  const c = (n) => creatureTemplate.col(r, n);
  const id = c("Entry");
  // flags: 1 friendly to Alliance, 2 friendly to Horde, 4 has an NPC function (vendor/trainer/...)
  npcs.set(id, { name: c("Name"), sub: c("SubName") || "", min: c("MinLevel"), max: c("MaxLevel"), rank: c("Rank"), spawns: {}, inst: new Set(), zone: 0, type: c("CreatureType"), flags: c("NpcFlags") ? 4 : 0, npcFlags: c("NpcFlags") || 0 });
  const lootId = c("LootId");
  if (lootId) {
    sharedLoot.set(lootId, (sharedLoot.get(lootId) || 0) + 1);
    for (const [item, v] of resolve(loot.creature, lootId)) src(item).drops.push({ id, p: v.p, quest: v.quest });
    const links = [];
    for (const [item, v] of resolve(loot.creature, lootId, 0, 0, links)) src(item).direct.push({ id, p: v.p, quest: v.quest });
    for (const l of links) (poolMobs.get(l.key) || poolMobs.set(l.key, []).get(l.key)).push({ id, gate: l.gate, rolls: l.rolls, quest: l.quest });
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
let npcWithSpawns = 0, npcQuestieOnly = 0, npcForeverNew = 0;
for (const [idStr, r] of Object.entries(corrected.npc.rows)) {
  const id = Number(idStr);
  if (!r.name) continue;
  let n = npcs.get(id);
  if (!n) { // NPC known to QuestieDB but not CMaNGOS (mostly Forever-new)
    n = { name: r.name, sub: r.subName || "", min: r.minLevel || 0, max: r.maxLevel || 0, rank: r.rank || 0, spawns: {}, inst: new Set(), zone: 0, type: 0, flags: r.npcFlags ? 4 : 0, npcFlags: r.npcFlags || 0 };
    npcs.set(id, n); npcQuestieOnly++;
    if (corrected.npc.origin[idStr] === 2) npcForeverNew++;
  } else {
    n.name = r.name; // QuestieDB carries Forever name corrections
    if (r.minLevel) n.min = r.minLevel;
    if (r.maxLevel) n.max = r.maxLevel;
    if (r.subName) n.sub = r.subName;
    if (r.npcFlags != null) n.npcFlags = r.npcFlags;
  }
  applySpawns(n, spawnsOf(r.spawns));
  if (r.zoneID) n.zone = r.zoneID;
  const friendly = typeof r.friendlyToFaction === "string" ? r.friendlyToFaction : "";
  if (friendly.includes("A")) n.flags |= 1;
  if (friendly.includes("H")) n.flags |= 2;
  if (Object.keys(n.spawns).length) npcWithSpawns++;
}
// Object names for everything QuestieDB knows (quest starters, objective objects, recorded
// nodes); spawns only for loot objects and quest-related ones (added in the quest section).
const objectNames = new Map();
for (const [idStr, r] of Object.entries(corrected.object.rows)) {
  if (!r.name) continue;
  const id = Number(idStr);
  objectNames.set(id, r.name);
  const o = objects.get(id);
  if (o) { o.name = r.name; applySpawns(o, spawnsOf(r.spawns)); }
}
function ensureObject(id) {
  let o = objects.get(id);
  if (o) return o;
  const r = corrected.object.rows[id];
  if (!r || !r.name) return null;
  o = { name: r.name, spawns: {}, inst: new Set() };
  applySpawns(o, spawnsOf(r.spawns));
  objects.set(id, o);
  return o;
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
const items = new Map(); // id -> { name, q, cls, sub, ilvl, rlvl, inv, classes }
// AllowableClass: a bit per class id (1 << (classId - 1)); only Classic's classes (1-9, 11) count, and a
// mask that allows all of them (-1, 32767, 1535) is no restriction (null).
const CLASSIC_CLASSES = 1535;
const classMask = (v) => {
  const m = Number(v);
  if (!Number.isFinite(m) || m <= 0) return null;
  const c = m & CLASSIC_CLASSES;
  return c === 0 || c === CLASSIC_CLASSES ? null : c;
};
{
  const h = itemSparse.header;
  const iId = csvIndex(h, "ID"), iName = csvIndex(h, "Display_lang"), iQ = csvIndex(h, "OverallQualityID"), iIlvl = csvIndex(h, "ItemLevel"), iRlvl = csvIndex(h, "RequiredLevel");
  const iInv = csvIndex(h, "InventoryType"), iCls = csvIndex(h, "AllowableClass");
  const iRepF = csvIndex(h, "MinFactionID"), iRepR = csvIndex(h, "MinReputation");
  for (const r of itemSparse.rows) {
    const id = Number(r[iId]);
    if (!r[iName]) continue; // hidden item: no name yet
    items.set(id, { name: r[iName], q: Number(r[iQ]), cls: 0, sub: 0, ilvl: Number(r[iIlvl]), rlvl: Number(r[iRlvl]), forever: true,
                    inv: Number(r[iInv]) || 0, classes: classMask(r[iCls]),
                    repFaction: Number(r[iRepF]) || 0, repRank: Number(r[iRepR]) || 0 });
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
  items.set(id, { name: c("name"), q: c("Quality"), cls: c("class"), sub: c("subclass"), ilvl: c("ItemLevel"), rlvl: c("RequiredLevel"), forever: false,
                  inv: c("InventoryType") || 0, classes: classMask(c("AllowableClass")),
                  repFaction: c("RequiredReputationFaction") || 0, repRank: c("RequiredReputationRank") || 0 });
  classicOnlyItems++;
}

// Forever items the client's ItemSparse doesn't have (added since by hotfix, so not in its DB2 files)
// but AllTheThings lists in the game and QuestieDB names: name and levels from QuestieDB, class,
// subclass and slot from the client's Item table. Neither says the quality: left out (nil), the addon
// asks the game (DB.GetItem).
let attNewItems = 0;
{
  const h2 = itemDb2.header;
  const jId = csvIndex(h2, "ID"), jCls = csvIndex(h2, "ClassID"), jSub = csvIndex(h2, "SubclassID"), jInv = csvIndex(h2, "InventoryType");
  const client = new Map(itemDb2.rows.map((r) => [Number(r[jId]), r]));
  for (const id of att.listed || []) {
    const qi = corrected.item.rows[id], r = client.get(id);
    if (items.has(id) || !r || !qi || typeof qi.name !== "string" || !qi.name || /\(DNT\)|\(DND\)|\bTEST\b|\bTest\b/.test(qi.name)) continue;
    items.set(id, { name: qi.name, q: null, cls: Number(r[jCls]) || 0, sub: Number(r[jSub]) || 0, ilvl: Number(qi.itemLevel) || 0,
                    rlvl: Number(qi.requiredLevel) || 0, forever: true, inv: Number(r[jInv]) || 0, classes: null, repFaction: 0, repRank: 0,
                    fromAtt: true });
    attNewItems++;
  }
}

// ---------------------------------------------------------------- recipes (Forever client DB2 + CMaNGOS learn-at)
// Profession skill lines; class/spec lines, SoD engraving, companions and test lines are excluded.
const PROFESSIONS = new Set([171, 164, 333, 202, 165, 197, 186, 185, 129, 40, 356, 182, 393]);
const JUNK_NAME = /\[DNT\]|\(DND\)|\(Test\)|\bOLD\b|\bTEST\b|Deprecated|UNUSED|zzOLD/;
const recipes = new Map(); // spellId -> { name, skill, learnAt, yellow, grey, item, count, reagents:[[id,n]], teachItem }
const spellTeaches = new Map(); // CMaNGOS teach spell (what trainers and recipe items cast) -> the spell it teaches
let spellNames = new Map();     // spellId -> name (Forever client)
const professionNames = new Map();
let recipeStats = {};
{
  const csv = (k) => { const c = parseCsv(fs.readFileSync(inputPath(k), "utf8")); return { rows: c.rows, ix: (n) => csvIndex(c.header, n) }; };
  const sl = csv("skillLine");
  for (const r of sl.rows) { const id = Number(r[sl.ix("ID")]); if (PROFESSIONS.has(id)) professionNames.set(id, r[sl.ix("DisplayName_lang")]); }
  const sn = csv("spellName");
  spellNames = new Map(sn.rows.map((r) => [Number(r[sn.ix("ID")]), r[sn.ix("Name_lang")]]));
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
  const teaches = spellTeaches; // teach spell -> recipe spell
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

// ---------------------------------------------------------------- quests
// QuestieDB (Forever-corrected) for structure; CMaNGOS quest_template for Classic rewards and
// objective counts; Forever client tables for zone, category and faction names.
const quests = new Map();
const itemQuests = new Map(); // itemId -> { reward: Set, needed: Set, starts: Set }
const npcQuests = new Map();  // npcId -> { starts: Set, ends: Set }
const objQuests = new Map();  // objectId -> { starts: Set, ends: Set }
const factionNames = new Map();
const allFactionNames = new Map(); // every faction the client has (players' recorded requirements)
const npcKillRep = new Map(); // npcId -> "factionId:value:maxStanding[:a|h];..." (NPC field 15)
const repRewards = new Map(); // factionId -> [{ id: itemId, rank: standing needed }] (Factions.lua RR[])
let questStats = {};
{
  const csv = (k) => { const c = parseCsv(fs.readFileSync(inputPath(k), "utf8")); return { rows: c.rows, ix: (n) => csvIndex(c.header, n) }; };
  const area = csv("areaTable"), sort = csv("questSort"), fac = csv("faction");
  const areaNames = new Map(area.rows.map((r) => [Number(r[area.ix("ID")]), r[area.ix("AreaName_lang")]]));
  const sortNames = new Map(sort.rows.map((r) => [Number(r[sort.ix("ID")]), r[sort.ix("SortName_lang")]]));
  const allFactions = new Map(fac.rows.map((r) => [Number(r[fac.ix("ID")]), r[fac.ix("Name_lang")]]));
  for (const [k, v] of allFactions) allFactionNames.set(k, v);
  const qt = table("quest_template");
  const tpl = new Map(qt.rows.map((r) => [qt.col(r, "entry"), r]));
  const ALLIANCE = BigInt(corrected.raceMasks.alliance), HORDE = BigInt(corrected.raceMasks.horde);
  const add = (map, id, key, questId) => {
    let e = map.get(id);
    if (!e) { e = { reward: new Set(), needed: new Set(), starts: new Set(), ends: new Set() }; map.set(id, e); }
    e[key].add(questId);
  };
  const ids = (v) => seq(v).filter((x) => typeof x === "number" && x > 0);
  let withRewards = 0, withObjectives = 0, foreverNew = 0;
  // Classic raid areas (AreaTable): Molten Core, Blackwing Lair, Onyxia's Lair, Zul'Gurub, Ruins and
  // Temple of Ahn'Qiraj, Naxxramas. Other instance areas in dungeons.lua are dungeons.
  const RAID_AREAS = new Set([2717, 2677, 2159, 1977, 3429, 3428, 3456]);
  const kindStats = { dungeon: 0, raid: 0, group: 0, repeatable: 0, fromZone: 0 };
  let withXp = 0, withLimits = 0;
  // CMaNGOS slips: one of the four Atiesh quests (9257, 9269-9271) has ten times the others' value
  const XP_FIXES = new Map([[9257, 14300]]);
  // race ids by their bit in QuestieDB's masks (its enum/expansions.lua, raceMaskById: 95 and 96 are
  // Forever's Skyborne, Alliance and Horde)
  const RACES = [[1, 1n], [2, 2n], [3, 4n], [4, 8n], [5, 16n], [6, 32n], [7, 64n], [8, 128n], [95, 1n << 32n], [96, 1n << 33n]];

  for (const [idStr, q] of Object.entries(corrected.quest.rows)) {
    if (!q.name) continue;
    const id = Number(idStr);
    const origin = corrected.quest.origin[idStr] || 0;
    if (origin === 2) foreverNew++;
    // side from the race mask (0 = anyone)
    let side = 0;
    const mask = BigInt(Math.round(q.requiredRaces || 0));
    if (mask !== 0n) {
      const a = (mask & ALLIANCE) !== 0n, h = (mask & HORDE) !== 0n;
      side = a && !h ? 1 : h && !a ? 2 : 0;
    }
    // who can take it beyond faction, level and class (Data/QuestLimits.lua), "kind:value;...":
    // r races (only when not a whole faction), x quests that rule it out once done or in your log,
    // m / M reputation needed / no longer offered at (faction:points, 0 = Neutral), l highest level,
    // s spell you must know (negative: must not know)
    const limits = [];
    {
      const a = mask & ALLIANCE, h = mask & HORDE;
      if (mask !== 0n && !((a === 0n || a === ALLIANCE) && (h === 0n || h === HORDE))) {
        const races = RACES.filter(([, bit]) => (mask & bit) !== 0n).map(([r]) => r);
        if (races.length) limits.push("r:" + races.join(","));
      }
      const not = new Set([...ids(q.exclusiveTo), ...(q.disabledByQuest ? [q.disabledByQuest] : [])]);
      not.delete(id);
      if (not.size) limits.push("x:" + [...not].sort((p, r) => p - r).join(","));
      const minRep = seq(q.requiredMinRep), maxRep = seq(q.requiredMaxRep);
      if (typeof minRep[0] === "number") limits.push(`m:${minRep[0]}:${minRep[1] || 0}`);
      if (typeof maxRep[0] === "number") limits.push(`M:${maxRep[0]}:${maxRep[1] || 0}`);
      if (q.requiredMaxLevel) limits.push("l:" + q.requiredMaxLevel);
      if (typeof q.requiredSpell === "number" && q.requiredSpell !== 0) limits.push("s:" + q.requiredSpell);
    }
    if (limits.length) withLimits++;
    // zone: >0 AreaTable id, <0 QuestSort category
    let zoneName = null, zoneUi = null;
    const z = q.zoneOrSort || 0;
    if (z > 0) {
      zoneName = areaNames.get(z) || null;
      zoneUi = areaToUiMap[z] || (dungeons[z] && areaToUiMap[dungeons[z].parentArea]) || null;
      if (dungeons[z]) zoneName = dungeons[z].name;
    } else if (z < 0) zoneName = sortNames.get(-z) || null;
    // starters / finishers: { [1] = npcs, [2] = objects, [3] = items }
    const sb = seq(q.startedBy), fb = seq(q.finishedBy);
    const enc = (groups, letters) => groups.map((g, i) => (g && ids(g).length ? `${letters[i]}:${ids(g).join(",")}` : null)).filter(Boolean).join(";") || null;
    for (const n of ids(sb[0])) add(npcQuests, n, "starts", id);
    for (const o of ids(sb[1])) { add(objQuests, o, "starts", id); ensureObject(o); }
    for (const it of ids(sb[2])) add(itemQuests, it, "starts", id);
    for (const n of ids(fb[0])) add(npcQuests, n, "ends", id);
    for (const o of ids(fb[1])) { add(objQuests, o, "ends", id); ensureObject(o); }
    // objectives, with Classic counts where CMaNGOS has them
    const t = tpl.get(id);
    const counts = new Map();
    if (t) {
      for (const i of [1, 2, 3, 4]) {
        const item = qt.col(t, "ReqItemId" + i), ic = qt.col(t, "ReqItemCount" + i);
        if (item) counts.set("i" + item, ic);
        const cg = qt.col(t, "ReqCreatureOrGOId" + i), cc = qt.col(t, "ReqCreatureOrGOCount" + i);
        if (cg > 0) counts.set("n" + cg, cc); else if (cg < 0) counts.set("o" + -cg, cc);
      }
    }
    const obj = seq(q.objectives);
    const parts = [];
    const pushRows = (rows, letter) => {
      for (const row of seq(rows)) {
        const r = seq(row);
        const oid = r[0];
        if (typeof oid !== "number") continue;
        parts.push(`${letter}:${oid}:${counts.get(letter + oid) || 0}`);
        if (letter === "i") add(itemQuests, oid, "needed", id);
        if (letter === "o") ensureObject(oid);
      }
    };
    pushRows(obj[0], "n");
    pushRows(obj[1], "o");
    pushRows(obj[2], "i");
    const rep = seq(obj[3]);
    if (typeof rep[0] === "number") parts.push(`r:${rep[0]}:${rep[1] || 0}`);
    for (const row of seq(obj[4])) { // kill credit: { {creature, ...}, baseCreature, text }
      const r = seq(row);
      const base = r[1] || ids(r[0])[0];
      if (base) parts.push(`k:${base}:${counts.get("n" + base) || 0}`);
    }
    for (const it of ids(q.requiredSourceItems)) add(itemQuests, it, "needed", id);
    // no structured objectives in QuestieDB: fall back to CMaNGOS's required items and kills
    if (!parts.length && counts.size) {
      for (const [key, count] of counts) {
        const letter = key[0], oid = Number(key.slice(1));
        parts.push(`${letter}:${oid}:${count || 0}`);
        if (letter === "i") add(itemQuests, oid, "needed", id);
        if (letter === "o") ensureObject(oid);
      }
    }
    if (parts.length) withObjectives++;
    // rewards: CMaNGOS (Classic quests only)
    let rewards = null, money = 0, spell = 0, xp = 0;
    if (t) {
      // experience: CMaNGOS has the copper paid instead at the level cap, 0.6 for each point (Classic,
      // quests up to level 60; its Quest::XPValue). The full amount, at up to 5 levels above the quest.
      const capMoney = qt.col(t, "RewMoneyMaxLevel") || 0;
      if (capMoney > 0 && (qt.col(t, "QuestLevel") || 0) > 0) { xp = XP_FIXES.get(id) || Math.ceil(capMoney / 0.6 - 1e-6); withXp++; }
      const rw = [];
      for (const i of [1, 2, 3, 4]) { const it = qt.col(t, "RewItemId" + i); if (it) { rw.push(`i:${it}:${qt.col(t, "RewItemCount" + i) || 1}`); add(itemQuests, it, "reward", id); } }
      for (const i of [1, 2, 3, 4, 5, 6]) { const it = qt.col(t, "RewChoiceItemId" + i); if (it) { rw.push(`c:${it}:${qt.col(t, "RewChoiceItemCount" + i) || 1}`); add(itemQuests, it, "reward", id); } }
      rewards = rw.length ? rw.join(";") : null;
      money = Math.max(0, qt.col(t, "RewOrReqMoney") || 0);
      spell = qt.col(t, "RewSpellCast") || qt.col(t, "RewSpell") || 0;
      if (rewards || money) withRewards++;
    }
    const repRewards = seq(q.reputationReward).map((p) => seq(p)).filter((p) => typeof p[0] === "number")
      .map(([f, v]) => { if (allFactions.has(f)) factionNames.set(f, allFactions.get(f)); return `${f}:${v}`; }).join(";") || null;
    const skill = seq(q.requiredSkill);
    // flags: 1 repeatable, 2 dungeon, 4 raid, 8 group (elite), 16 = the kind was deduced from the
    // zone. The kind is CMaNGOS's quest Type (81 dungeon, 62 raid, 1 elite); quests without a
    // CMaNGOS row (Forever-new) or typed 0 count as dungeon or raid quests when their zone is one.
    const type = t ? qt.col(t, "Type") || 0 : 0;
    let kind = type === 81 ? 2 : type === 62 ? 4 : type === 1 ? 8 : 0;
    if (!kind && z > 0 && dungeons[z]) { kind = (RAID_AREAS.has(z) ? 4 : 2) | 16; kindStats.fromZone++; }
    if (kind & 2) kindStats.dungeon++; else if (kind & 4) kindStats.raid++; else if (kind & 8) kindStats.group++;
    if ((q.specialFlags || 0) & 1) kindStats.repeatable++;
    quests.set(id, {
      name: q.name, level: q.questLevel || 0, req: q.requiredLevel || 0, side, classes: q.requiredClasses || 0,
      zoneName, zoneUi, starts: enc(sb, ["n", "o", "i"]), ends: enc(fb, ["n", "o"]),
      objectives: parts.join(";") || null, text: seq(q.objectivesText).filter((s) => typeof s === "string").join(" ") || null,
      pre: ids(q.preQuestSingle).join(",") || null, preAll: ids(q.preQuestGroup).join(",") || null,
      next: q.nextQuestInChain || 0, rewards, money, rep: repRewards, origin,
      flags: ((q.specialFlags || 0) & 1) | kind, sourceItem: q.sourceItemId || 0,
      skill: typeof skill[0] === "number" ? `${skill[0]}:${skill[1] || 0}` : null,
      breadcrumbFor: q.breadcrumbForQuestId || 0, spell, classic: !!t, xp, limits: limits.join(";") || null,
    });
  }
  questStats = { quests: quests.size, questsForeverNew: foreverNew, questsWithObjectives: withObjectives, questsWithRewards: withRewards, questsWithXp: withXp, questsLimited: withLimits, questKinds: kindStats };

  // Reputation per kill (CMaNGOS creature_onkill_reputation): NPC field 15
  // "factionId:value:maxStanding[:a|h];..." (maxStanding 0 Hated .. 7 Exalted: no gain once you
  // reach it; a / h: TeamDependent rows, faction 1 for the Alliance, faction 2 for the Horde).
  const ok = table("creature_onkill_reputation");
  for (const r of ok.rows) {
    const team = ok.col(r, "TeamDependent") ? ["a", "h"] : [null, null];
    const parts = [];
    for (const i of [1, 2]) {
      const f = ok.col(r, "RewOnKillRepFaction" + i), v = ok.col(r, "RewOnKillRepValue" + i);
      if (!f || !v || !allFactions.has(f)) continue;
      factionNames.set(f, allFactions.get(f));
      parts.push(`${f}:${v}:${ok.col(r, "MaxStanding" + i) || 0}` + (team[i - 1] ? ":" + team[i - 1] : ""));
    }
    if (parts.length) npcKillRep.set(ok.col(r, "creature_id"), parts.join(";"));
  }
  questStats.npcsWithKillRep = npcKillRep.size;

  // Reputation rewards: items that need a standing with a faction (client ItemSparse MinFactionID /
  // MinReputation, CMaNGOS RequiredReputationFaction / Rank for items the client lacks; standing 0
  // Hated .. 7 Exalted). Per faction, lowest standing first, then by item id.
  // AllTheThings' requirements fill items the client data has none for (vendor-gated Forever
  // rewards such as Barkskin Satchel)
  // rewards such as Barkskin Satchel). An item one vendor sells for one faction's standing and
  // another for another's (a Forever faction's Alliance and Horde halves) is a reward of each.
  const otherReps = new Map(); // itemId -> Map(factionId -> rank)
  for (const v of Object.values(att.vendors)) {
    for (const [itemStr, e] of Object.entries(v.items)) {
      const it = items.get(Number(itemStr));
      if (!it || !e.rep) continue;
      if (!it.repFaction) { it.repFaction = e.rep[0]; it.repRank = e.rep[1]; }
      else if (it.repFaction !== e.rep[0]) (otherReps.get(Number(itemStr)) || otherReps.set(Number(itemStr), new Map()).get(Number(itemStr))).set(e.rep[0], e.rep[1]);
      if (it.repFaction === e.rep[0] && it.repRank !== e.rep[1]) disagree("repRank", `item ${itemStr}: standing ${it.repRank} (client) or ${e.rep[1]} (ATT)`);
    }
  }
  for (const [id, it] of items) {
    const reps = [[it.repFaction, it.repRank], ...(otherReps.get(id) || [])];
    for (const [fid, rank] of reps) {
      if (!fid || !allFactions.has(fid)) continue;
      factionNames.set(fid, allFactions.get(fid));
      (repRewards.get(fid) || repRewards.set(fid, []).get(fid)).push({ id, rank });
    }
  }
  for (const list of repRewards.values()) list.sort((a, b) => a.rank - b.rank || a.id - b.id);
  questStats.repRewardItems = [...repRewards.values()].reduce((n, l) => n + l.length, 0);
  questStats.repRewardFactions = repRewards.size;
}

// ---------------------------------------------------------------- world events
// CMaNGOS game_event: holidays, the Darkmoon Faire, invasions. Creatures and objects whose every
// spawn belongs to an event (game_event_creature/_gameobject, positive event) exist only while it
// runs; game_event_quest does the same for quests. Ambient timers (day/night, bells, fishing
// seasons) and post-Classic events are not world events to a player and are left out.
const eventNames = new Map(); // eventId -> display name
const npcEvent = new Map();   // npcId -> eventId
const objEvent = new Map();   // objectId -> eventId
const questEvent = new Map(); // questId -> eventId
let eventStats = {};
{
  const ev = table("game_event");
  const AMBIENT = /^DayTime|^Nights$|^Hourly Bells|Season Fishing|\(TBC\+\)|Before the Storm|Expansion Launch/;
  const raw = new Map(ev.rows.map((r) => [ev.col(r, "entry"), { name: (ev.col(r, "description") || "").trim(), linked: ev.col(r, "linkedTo") || 0 }]));
  const clean = (d) => d
    .replace(/^Darkmoon Faire.*/, "Darkmoon Faire")
    .replace(/^Scourge Invasion.*/, "Scourge Invasion")
    .replace(/^AQ War Effort.*/, "AQ War Effort")
    .replace(/^Fishing Extravaganza.*/, "Stranglethorn Fishing Extravaganza")
    .replace(/^Edge of Madness, (.+)/, "Edge of Madness ($1)")
    .replace(/^Winter Veil: Gifts$/, "Feast of Winter Veil");
  for (const [id, e] of raw) {
    if (!e.name || AMBIENT.test(e.name)) continue;
    const base = e.linked && raw.get(e.linked) ? raw.get(e.linked).name : e.name; // "Hallow's End - Banshee Queen" -> "Hallow's End"
    eventNames.set(id, clean(base));
  }
  // spawn guid -> entity id
  const tagEntities = (spawnTable, eventTable, idsOf, out) => {
    const total = new Map(), inEvent = new Map(); // entity -> count, entity -> Map(event -> count)
    const guidEvent = new Map();
    for (const r of eventTable.rows) {
      const e = eventTable.col(r, "event");
      if (e > 0 && eventNames.has(e)) guidEvent.set(eventTable.col(r, "guid"), e);
    }
    for (const r of spawnTable.rows) {
      const guid = spawnTable.col(r, "guid");
      for (const id of idsOf(r, guid)) {
        total.set(id, (total.get(id) || 0) + 1);
        const e = guidEvent.get(guid);
        if (!e) continue;
        let m = inEvent.get(id);
        if (!m) inEvent.set(id, (m = new Map()));
        m.set(e, (m.get(e) || 0) + 1);
      }
    }
    for (const [id, m] of inEvent) {
      let n = 0, best = 0, bestN = 0;
      for (const [e, c] of m) { n += c; if (c > bestN) { best = e; bestN = c; } }
      if (n === total.get(id)) out.set(id, best); // every spawn is an event spawn
    }
  };
  tagEntities(creatureSpawns, table("game_event_creature"),
    (r, guid) => (creatureSpawns.col(r, "id") ? [creatureSpawns.col(r, "id")] : spawnEntry.get(guid) || []), npcEvent);
  const goSpawns = table("gameobject");
  tagEntities(goSpawns, table("game_event_gameobject"), (r) => [goSpawns.col(r, "id")], objEvent);
  const gq = table("game_event_quest");
  for (const r of gq.rows) { const e = gq.col(r, "event"); if (eventNames.has(e)) questEvent.set(gq.col(r, "quest"), e); }
  eventStats = { events: new Set(eventNames.values()).size, eventNpcs: npcEvent.size, eventObjects: objEvent.size, eventQuests: questEvent.size };
}

// ---------------------------------------------------------------- vendors
// CMaNGOS npc_vendor rows plus shared npc_vendor_template inventories (creature_template.VendorTemplateId).
// Prices: Forever client ItemSparse BuyPrice/VendorStackCount, else CMaNGOS item_template.
const itemVendors = new Map(); // itemId -> [{ npc, max, incr, cond }]
const vendorConds = new Map(); // conditionId -> readable text
const itemPrice = new Map();   // itemId -> { price, stack }
let vendorStats = {};
{
  const v = table("npc_vendor"), vt = table("npc_vendor_template"), cond = table("conditions");
  const row = (t, r) => ({ item: t.col(r, "item"), max: t.col(r, "maxcount") || 0, incr: t.col(r, "incrtime") || 0, cond: t.col(r, "condition_id") || 0 });
  const templates = new Map();
  for (const r of vt.rows) (templates.get(vt.col(r, "entry")) || templates.set(vt.col(r, "entry"), []).get(vt.col(r, "entry"))).push(row(vt, r));
  const inventories = new Map(); // npc -> Map(item -> row)
  const addInv = (npc, x) => { let m = inventories.get(npc); if (!m) inventories.set(npc, (m = new Map())); if (!m.has(x.item)) m.set(x.item, x); };
  for (const r of v.rows) addInv(v.col(r, "entry"), row(v, r));
  for (const r of creatureTemplate.rows) {
    const tid = creatureTemplate.col(r, "VendorTemplateId");
    if (tid && templates.has(tid)) for (const x of templates.get(tid)) addInv(creatureTemplate.col(r, "Entry"), x);
  }
  // Unspawned vendors are kept (event, summoned and scripted ones such as Field Repair Bot 74A),
  // except unknown NPCs and the GM/test vendors left in the dump.
  let skippedVendors = 0;
  const TEST_VENDOR = /\bTEST\b|McWeaksauce/;
  const inWorld = (id) => {
    const n = npcs.get(id);
    return !!n && !TEST_VENDOR.test(n.name);
  };
  // conditions -> text ("Honored with Timbermaw Hold", "after Quest Name", ...)
  const conds = new Map(cond.rows.map((r) => [cond.col(r, "condition_entry"), { type: cond.col(r, "type"), v1: cond.col(r, "value1"), v2: cond.col(r, "value2") }]));
  const fac = parseCsv(fs.readFileSync(inputPath("faction"), "utf8"));
  const facName = new Map(fac.rows.map((r) => [Number(r[csvIndex(fac.header, "ID")]), r[csvIndex(fac.header, "Name_lang")]]));
  const RANKS = ["Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted"];
  const condText = (id, depth = 0) => {
    const c = conds.get(id);
    if (!c || depth > 6) return null;
    if (c.type === 5) return `${RANKS[c.v2] || "rank " + c.v2} with ${facName.get(c.v1) || "faction " + c.v1}`;
    if (c.type === 8) { const q = quests.get(c.v1); return `after "${q ? q.name : "quest " + c.v1}"`; }
    if (c.type === 12) return eventNames.has(c.v1) ? `during ${eventNames.get(c.v1)}` : "during a world event";
    if (c.type === -1 || c.type === -2) {
      const a = condText(c.v1, depth + 1), b = condText(c.v2, depth + 1);
      if (!a || !b) return a || b;
      const word = c.type === -1 ? " and " : " or ";
      return [...new Set(`${a}${word}${b}`.split(word))].join(word); // the same quest under several ids reads once
    }
    return null;
  };
  // the world event a condition requires (alone or as part of an AND), else 0
  const condEvent = (id, depth = 0) => {
    const c = conds.get(id);
    if (!c || depth > 6) return 0;
    if (c.type === 12) return eventNames.has(c.v1) ? c.v1 : 0;
    if (c.type === -1) return condEvent(c.v1, depth + 1) || condEvent(c.v2, depth + 1);
    return 0;
  };
  let pairs = 0, limited = 0, conditional = 0;
  const vendorsKept = new Set();
  for (const [npc, inv] of inventories) {
    if (!inWorld(npc)) { skippedVendors++; continue; }
    vendorsKept.add(npc);
    for (const x of inv.values()) {
      let condId = 0;
      if (x.cond) {
        const text = condText(x.cond);
        condId = x.cond;
        vendorConds.set(condId, text || "has a requirement");
        conditional++;
      }
      if (x.max) limited++;
      (itemVendors.get(x.item) || itemVendors.set(x.item, []).get(x.item)).push({ npc, max: x.max, incr: x.incr, cond: condId, ev: x.cond ? condEvent(x.cond) : 0 });
      pairs++;
    }
  }
  // prices for sold items
  const h = itemSparse.header;
  const iId = csvIndex(h, "ID"), iBuy = csvIndex(h, "BuyPrice"), iStack = csvIndex(h, "VendorStackCount");
  for (const r of itemSparse.rows) {
    const id = Number(r[iId]);
    if (itemVendors.has(id)) itemPrice.set(id, { price: Number(r[iBuy]) || 0, stack: Number(r[iStack]) || 1 });
  }
  for (const r of itemTemplate.rows) {
    const id = itemTemplate.col(r, "entry");
    if (itemVendors.has(id) && !itemPrice.has(id)) itemPrice.set(id, { price: itemTemplate.col(r, "BuyPrice") || 0, stack: itemTemplate.col(r, "BuyCount") || 1 });
  }
  vendorStats = { vendors: vendorsKept.size, vendorPairs: pairs, itemsSold: itemVendors.size, vendorLimited: limited, vendorConditional: conditional, vendorsSkipped: skippedVendors };
}
// ---------------------------------------------------------------- QuestieDB item sources (Forever)
// QuestieDB's Forever item corrections (a generated base, player traces, authored fixes) say who
// drops, sells or rewards an item in Forever, but not how often, at what price or how many. Only
// pairs CMaNGOS cannot have are added: a Forever-new NPC or object, or a Forever-new item. Drops
// get an unknown chance ("npc:?"), vendors no stock limit, and quest rewards (for quests CMaNGOS
// lacks) the kind "r" with count 0: reward or choice is not known.
let questieStats = {};
{
  const classicNpc = new Set(creatureTemplate.rows.map((r) => creatureTemplate.col(r, "Entry")));
  const classicObj = new Set(gameobjectTemplate.rows.map((r) => gameobjectTemplate.col(r, "entry")));
  const classicItem = new Set(itemTemplate.rows.map((r) => itemTemplate.col(r, "entry")));
  const ids = (v) => seq(v).filter((x) => typeof x === "number" && x > 0);
  const rewards = new Map(); // questId -> [itemId]
  let dropPairs = 0, objPairs = 0, vendPairs = 0, rewardPairs = 0;
  for (const [idStr, r] of Object.entries(corrected.item.rows)) {
    const id = Number(idStr);
    if (!items.has(id)) continue;
    const newItem = !classicItem.has(id);
    const s = () => src(id);
    for (const npc of ids(r.npcDrops)) {
      if (!npcs.has(npc) || (!newItem && classicNpc.has(npc))) continue;
      if (s().direct.some((x) => x.id === npc)) continue;
      s().direct.push({ id: npc, p: 0, unknown: true });
      dropPairs++;
    }
    for (const obj of ids(r.objectDrops)) {
      if (!newItem && classicObj.has(obj)) continue;
      if (!objects.has(obj) && !ensureObject(obj)) continue;
      if (s().objs.some((x) => x.id === obj)) continue;
      s().objs.push({ id: obj, p: 0, unknown: true });
      objPairs++;
    }
    // (not for items only ATT puts in the game: QuestieDB lists the givers of some quest rewards as their
    // vendors, and there is no price; ATT's own vendors are added below)
    for (const npc of items.get(id).fromAtt ? [] : ids(r.vendors)) {
      if (!npcs.has(npc) || (!newItem && classicNpc.has(npc))) continue;
      const list = itemVendors.get(id) || itemVendors.set(id, []).get(id);
      if (list.some((x) => x.npc === npc)) continue;
      list.push({ npc, max: 0, incr: 0, cond: 0, ev: 0 });
      vendPairs++;
    }
    for (const qid of ids(r.questRewards)) {
      const q = quests.get(qid);
      if (!q || q.classic) continue;
      (rewards.get(qid) || rewards.set(qid, []).get(qid)).push(id);
      let e = itemQuests.get(id);
      if (!e) { e = { reward: new Set(), needed: new Set(), starts: new Set(), ends: new Set() }; itemQuests.set(id, e); }
      e.reward.add(qid);
      rewardPairs++;
    }
  }
  for (const [qid, list] of rewards) quests.get(qid).rewards = list.sort((a, b) => a - b).map((i) => `r:${i}:0`).join(";");
  // prices for the items these vendors add (Forever client)
  const h = itemSparse.header;
  const iId = csvIndex(h, "ID"), iBuy = csvIndex(h, "BuyPrice"), iStack = csvIndex(h, "VendorStackCount");
  for (const r of itemSparse.rows) {
    const id = Number(r[iId]);
    if (itemVendors.has(id) && !itemPrice.has(id)) itemPrice.set(id, { price: Number(r[iBuy]) || 0, stack: Number(r[iStack]) || 1 });
  }
  questieStats = { questieDropPairs: dropPairs, questieObjectPairs: objPairs, questieVendorPairs: vendPairs,
                   questieRewardPairs: rewardPairs, questieRewardQuests: rewards.size };
}

// ---------------------------------------------------------------- AllTheThings quest rewards and drops (Forever)
// What a quest gives in Forever that its row lacks: Forever added rewards to many Classic quests
// (CMaNGOS has the Classic ones, QuestieDB only fills quests new in Forever). Added as "r:id:0"
// (choice or not and count unknown), unless it is already a reward, an objective or the item the
// quest hands you. Drops: only for items Classic doesn't have, with an unknown chance, like QuestieDB's.
let attExtraStats = {};
{
  const classicItem = new Set(itemTemplate.rows.map((r) => itemTemplate.col(r, "entry")));
  let rewardPairs = 0, dropPairs = 0;
  for (const [qStr, list] of Object.entries(att.rewards || {})) {
    const qid = Number(qStr), q = quests.get(qid);
    if (!q) continue;
    for (const id of list) {
      const has = new RegExp(`(^|;)[icr]:${id}(:|;|$)`);
      if (!items.has(id) || has.test(q.rewards || "") || has.test(q.objectives || "") || q.sourceItem === id) continue;
      q.rewards = (q.rewards ? q.rewards + ";" : "") + `r:${id}:0`;
      let e = itemQuests.get(id);
      if (!e) { e = { reward: new Set(), needed: new Set(), starts: new Set(), ends: new Set() }; itemQuests.set(id, e); }
      e.reward.add(qid);
      rewardPairs++;
    }
  }
  for (const [npcStr, list] of Object.entries(att.drops || {})) {
    const npc = Number(npcStr);
    if (!npcs.has(npc)) continue;
    for (const id of list) {
      if (!items.has(id) || classicItem.has(id) || src(id).direct.some((x) => x.id === npc)) continue;
      src(id).direct.push({ id: npc, p: 0, unknown: true });
      dropPairs++;
    }
  }
  attExtraStats = { attNewItems, attRewardPairs: rewardPairs, attDropPairs: dropPairs };
}

// ---------------------------------------------------------------- AllTheThings vendors (Forever)
// Vendor items from AllTheThings (att.json) that no other source has: the vendor (item field 16),
// the item or currency cost (VendorCosts.lua, per item), and a gold price when ATT gives one (else
// none when the item costs items or currency).
const itemCosts = new Map(); // itemId -> "i:itemId:n,c:currencyId:n"
let attStats = {};
// Per vendor, for items whose vendors differ in price, cost or reputation needed (AllTheThings' vendors
// with each other, or with vendors from other sources when ATT's charge items or currency):
// itemId -> [{ npc, copper, cost, rep: [factionId, rank] | null }]
const vendorByNpc = new Map();
{
  let vendPairs = 0, costs = 0, skipped = 0;
  for (const [npcStr, v] of Object.entries(att.vendors)) {
    const npc = Number(npcStr);
    if (!npcs.has(npc)) { skipped += Object.keys(v.items).length; continue; }
    for (const [itemStr, e] of Object.entries(v.items)) {
      const id = Number(itemStr);
      if (!items.has(id)) { skipped++; continue; }
      const list = itemVendors.get(id) || itemVendors.set(id, []).get(id);
      if (!list.some((x) => x.npc === npc)) { list.push({ npc, max: 0, incr: 0, cond: 0, ev: 0 }); vendPairs++; }
      if (e.cost && !itemCosts.has(id)) { itemCosts.set(id, e.cost.map(([k, cid, n]) => `${k}:${cid}:${n}`).join(",")); costs++; }
      if (itemPrice.has(id) && !e.cost && e.copper > 0 && itemPrice.get(id).price > 0 && itemPrice.get(id).price !== e.copper) {
        disagree("price", `item ${id} at NPC ${npc}: ${itemPrice.get(id).price} copper (client) or ${e.copper} (ATT)`);
      }
      if (!itemPrice.has(id) || e.cost) itemPrice.set(id, { price: e.copper || 0, stack: itemPrice.get(id)?.stack || 1 });
    }
  }
  // the per-vendor table: only where the vendors of an item differ
  const byItem = new Map();
  for (const [npcStr, v] of Object.entries(att.vendors)) {
    if (!npcs.has(Number(npcStr))) continue;
    for (const [itemStr, e] of Object.entries(v.items)) {
      const id = Number(itemStr);
      if (!items.has(id)) continue;
      (byItem.get(id) || byItem.set(id, []).get(id)).push({ npc: Number(npcStr), copper: e.copper || 0,
        cost: e.cost ? e.cost.map(([k, cid, n]) => `${k}:${cid}:${n}`).join(",") : "", rep: e.rep || null });
    }
  }
  for (const [id, list] of byItem) {
    const key = (x) => `${x.copper}|${x.cost}|${x.rep ? x.rep.join("-") : ""}`;
    const attNpcs = new Set(list.map((x) => x.npc));
    const others = (itemVendors.get(id) || []).filter((x) => !attNpcs.has(x.npc));
    const anyCost = list.some((x) => x.cost);
    if (new Set(list.map(key)).size > 1 || (anyCost && others.length)) {
      const rows = list.slice();
      for (const o of anyCost ? others : []) rows.push({ npc: o.npc, copper: itemPrice.get(id)?.price || 0, cost: "", rep: null });
      vendorByNpc.set(id, rows);
    }
  }
  attStats = { attTag: att.tag || null, attVendorPairs: vendPairs, attItemCosts: costs, attSkipped: skipped, ...attExtraStats,
               vendorsDiffering: vendorByNpc.size };
}

// ---------------------------------------------------------------- Woogle players' data (woogle-source.json)
// What players recorded and sent in (/woogle export, tools/woogle-source.mjs), merged last. A fact
// two or more submitters agree on (WOOGLE_CONFIRM) wins over the other sources; one submitter's only
// fills what the others leave empty. Never where the recording can't tell: an item a vendor didn't
// show is removed only when it is unlimited, has no condition or event, and that many submitters saw
// the vendor's whole inventory (a limited item may just have been sold out); quest-only drops and
// world-drop pool items keep their chances (one player's corpses are no measure of them).
// - quest rewards: the agreed list replaces the others' (with choice and count); one submitter's
//   fills a quest with none or with only "r:" rewards (count unknown); givers, enders, money and
//   experience (seen at most 5 levels above the quest) the same way; quests no source has, added
// - vendors: items seen are added (limited: "npc:L", count unknown); an agreed price at Neutral
//   standing or below that differs from the client's is that vendor's own (VendorCosts.lua VV); a
//   cost in items or currency and the reputation an item needs fill gaps
// - drops, skinning, pickpocketing, objects: every submitter's corpses and finds added up, the rate
//   is all the times it dropped / all the corpses looted (looted ones: a corpse with nothing can't be
//   opened, so it isn't counted). It replaces Classic's from WOOGLE_MIN_CORPSES corpses in all (how
//   many players looted them doesn't matter); fills an unknown ("?") chance from WOOGLE_FILL_CORPSES;
//   a pair no source has is added from two finds ("?" below WOOGLE_FILL_CORPSES corpses)
// - NPCs and items no source names, added (items: quality also fills ATT-added items'); positions fill
//   NPCs and objects that have none
const WOOGLE_CONFIRM = 2, WOOGLE_MIN_CORPSES = 100, WOOGLE_FILL_CORPSES = 10;
const woogleFile = path.join(here, "woogle-source.json");
const woogle = fs.existsSync(woogleFile) ? JSON.parse(fs.readFileSync(woogleFile, "utf8")) : null;
let woogleStats = {};
if (woogle && woogle.submitters > 0) {
  const st = { submitters: woogle.submitters, rewardsReplaced: 0, rewardsFilled: 0, questsAdded: 0, giversAdded: 0, xpSet: 0,
               vendorItemsAdded: 0, vendorItemsRemoved: 0, vendorPrices: 0, ratesReplaced: 0, ratesFilled: 0, pairsAdded: 0,
               npcsAdded: 0, itemsAdded: 0, qualitiesFilled: 0, positionsFilled: 0 };
  const best = (counts) => { let k = null, n = 0; for (const [key, c] of Object.entries(counts || {})) if (c > n || (c === n && key < k)) { k = key; n = c; } return [k, n]; };
  const pts = (maps) => { const out = {}; for (const [m, list] of Object.entries(maps || {})) out[m] = list.map(([x, y]) => [x, y]); return out; };
  // items: names (and quality) for items no source has; class, subclass and slot from the client
  const client = new Map(itemDb2.rows.map((r) => [Number(r[csvIndex(itemDb2.header, "ID")]), r]));
  for (const [idStr, w] of Object.entries(woogle.items || {})) {
    const id = Number(idStr), it = items.get(id);
    if (it) { if (it.q == null && w.quality != null) { it.q = w.quality; st.qualitiesFilled++; } continue; }
    const r = client.get(id);
    items.set(id, { name: w.name, q: w.quality ?? 1, cls: r ? Number(r[csvIndex(itemDb2.header, "ClassID")]) || 0 : 0,
                    sub: r ? Number(r[csvIndex(itemDb2.header, "SubclassID")]) || 0 : 0, ilvl: 0, rlvl: 0, forever: true,
                    inv: r ? Number(r[csvIndex(itemDb2.header, "InventoryType")]) || 0 : 0, classes: null, repFaction: 0, repRank: 0, fromWoogle: true });
    st.itemsAdded++;
  }
  // NPCs no source has; positions for NPCs and objects with none
  for (const [idStr, w] of Object.entries(woogle.npcs || {})) {
    const id = Number(idStr);
    if (npcs.has(id)) continue;
    npcs.set(id, { name: w.name, sub: "", min: w.min || 0, max: w.max || w.min || 0, rank: 0, spawns: pts(woogle.pos?.[idStr]), inst: new Set(),
                   zone: 0, type: 0, flags: 0, npcFlags: 0, fromWoogle: true });
    st.npcsAdded++;
  }
  for (const [store, pos] of [[npcs, woogle.pos], [objects, woogle.opos]]) {
    for (const [idStr, maps] of Object.entries(pos || {})) {
      const e = store.get(Number(idStr));
      if (e && !Object.keys(e.spawns || {}).length && !(e.inst && e.inst.size)) { e.spawns = pts(maps); st.positionsFilled++; }
    }
  }
  // drops, skinning, pickpocketing, objects
  const LISTS = { drops: "direct", skin: "skin", pick: "pick", objs: "objs" };
  for (const [kind, field] of Object.entries(LISTS)) {
    for (const [srcStr, w] of Object.entries(woogle[kind] || {})) {
      const sid = Number(srcStr);
      if (!(kind === "objs" ? objects.has(sid) : npcs.has(sid))) continue;
      for (const [itemStr, [seen, , by]] of Object.entries(w.i)) {
        const id = Number(itemStr);
        if (!items.has(id)) continue;
        const s = src(id), list = s[field];
        const e = list.find((x) => x.id === sid);
        if (e && e.quest) continue; // (only while on a quest)
        if (!e && kind === "drops" && s.drops.some((x) => x.id === sid)) continue; // (a world-drop pool's)
        const rate = seen / w.n;
        if (e && !e.unknown) {
          if (w.n >= WOOGLE_MIN_CORPSES) { e.p = rate; st.ratesReplaced++; }
        } else if (e) {
          if (w.n >= WOOGLE_FILL_CORPSES) { e.p = rate; delete e.unknown; st.ratesFilled++; }
        } else if (seen >= 2) {
          list.push(w.n >= WOOGLE_FILL_CORPSES ? { id: sid, p: rate } : { id: sid, p: 0, unknown: true });
          st.pairsAdded++;
        }
      }
    }
  }
  // vendors
  for (const [npcStr, v] of Object.entries(woogle.vendors || {})) {
    const npc = Number(npcStr);
    if (!npcs.has(npc)) continue;
    for (const [itemStr, t] of Object.entries(v.i)) {
      const id = Number(itemStr);
      if (!items.has(id)) continue;
      const list = itemVendors.get(id) || itemVendors.set(id, []).get(id);
      if (!list.some((x) => x.npc === npc)) {
        list.push({ npc, max: t.limited > 0 ? "L" : 0, incr: 0, cond: 0, ev: 0 });
        st.vendorItemsAdded++;
      }
      // its price: at Neutral standing or below (no discount); agreed and different: this vendor's own
      const neutral = {};
      // (no gold at all only with a cost in items or currency: else it's a recording gap)
      for (const [key, c] of Object.entries(t.paid || {})) {
        const [p, r] = key.split("@").map(Number);
        if (r <= 4 && (p > 0 || t.cost)) neutral[p] = (neutral[p] || 0) + c;
      }
      const [paid, n] = best(neutral);
      const base = itemPrice.get(id);
      if (paid != null && !base) itemPrice.set(id, { price: Number(paid), stack: t.stack || 1 });
      else if (paid != null && n >= WOOGLE_CONFIRM && base && Number(paid) !== base.price) {
        const rows = vendorByNpc.get(id) || vendorByNpc.set(id, []).get(id);
        const row = rows.find((x) => x.npc === npc);
        if (row) row.copper = Number(paid); else rows.push({ npc, copper: Number(paid), cost: "", rep: null });
        st.vendorPrices++;
      }
      const [cost] = best(t.cost);
      if (cost && !itemCosts.has(id)) itemCosts.set(id, cost);
      const [rep] = best(t.rep);
      const it = items.get(id);
      if (rep && !it.repFaction) {
        const [fid, rank] = rep.split("-").map(Number);
        it.repFaction = fid; it.repRank = rank;
        if (allFactionNames.has(fid)) {
          factionNames.set(fid, allFactionNames.get(fid));
          (repRewards.get(fid) || repRewards.set(fid, []).get(fid)).push({ id, rank });
        }
      }
    }
    // what it doesn't sell: unlimited, unconditioned items no submitter saw, when enough saw it all
    if (v.full >= WOOGLE_CONFIRM) {
      for (const [id, list] of itemVendors) {
        const i = list.findIndex((x) => x.npc === npc);
        if (i < 0 || v.i[id]) continue;
        const x = list[i];
        if (x.max || x.cond || x.ev || npcEvent.get(npc)) continue;
        list.splice(i, 1);
        st.vendorItemsRemoved++;
      }
    }
  }
  // quests
  const uiName = new Map(uiMapCsv.rows.map((r) => [Number(r[csvIndex(uiMapCsv.header, "ID")]), r[csvIndex(uiMapCsv.header, "Name_lang")]]));
  const addGiver = (str, giver) => {
    const [, kind, id] = /^([no]):(\d+)$/.exec(giver) || [];
    if (!kind) return str;
    const parts = new Map((str || "").split(";").filter(Boolean).map((p) => p.split(":")).map(([k, v]) => [k, v.split(",")]));
    if ((parts.get(kind) || []).includes(id)) return str;
    parts.set(kind, [...(parts.get(kind) || []), id]);
    return [...parts].map(([k, v]) => `${k}:${v.join(",")}`).join(";");
  };
  const rewardItems = (str) => [...String(str || "").matchAll(/[icr]:(\d+)/g)].map((m) => Number(m[1]));
  for (const [idStr, w] of Object.entries(woogle.quests || {})) {
    const id = Number(idStr);
    let q = quests.get(id);
    if (!q) {
      if (!w.name) continue;
      q = { name: w.name, level: w.level || 0, req: 0, side: 0, classes: 0, zoneName: w.zone ? uiName.get(w.zone) || null : null,
            zoneUi: w.zone || null, starts: null, ends: null, objectives: null, text: null, pre: null, preAll: null, next: 0,
            rewards: null, money: 0, rep: null, origin: 2, flags: 0, sourceItem: 0 };
      quests.set(id, q);
      st.questsAdded++;
    }
    for (const [key, role] of [["starts", "starts"], ["ends", "ends"]]) {
      for (const giver of Object.keys(w[key] || {})) {
        const before = q[key];
        q[key] = addGiver(q[key], giver);
        if (q[key] !== before) {
          st.giversAdded++;
          const [, kind, gid] = /^([no]):(\d+)$/.exec(giver);
          let e = (kind === "n" ? npcQuests : objQuests).get(Number(gid));
          if (!e) { e = { starts: new Set(), ends: new Set() }; (kind === "n" ? npcQuests : objQuests).set(Number(gid), e); }
          e[role].add(id);
        }
      }
    }
    const [rw, rn] = best(w.rewards);
    const onlyUnknown = !q.rewards || /^(r:\d+:\d+;?)+$/.test(q.rewards);
    if (rw && (rn >= WOOGLE_CONFIRM || onlyUnknown) && rw !== q.rewards) {
      for (const it of rewardItems(q.rewards)) itemQuests.get(it)?.reward.delete(id);
      q.rewards = rw || null;
      for (const it of rewardItems(rw)) {
        let e = itemQuests.get(it);
        if (!e) { e = { reward: new Set(), needed: new Set(), starts: new Set(), ends: new Set() }; itemQuests.set(it, e); }
        e.reward.add(id);
      }
      if (rn >= WOOGLE_CONFIRM) st.rewardsReplaced++; else st.rewardsFilled++;
    }
    const [money, mn] = best(w.money);
    if (money && (mn >= WOOGLE_CONFIRM || !q.money)) q.money = Number(money);
    // experience: the full amount, seen at most 5 levels above the quest
    const full = {};
    for (const [key, c] of Object.entries(w.xp || {})) {
      const [x, lvl] = key.split("@").map(Number);
      if (!q.level || !lvl || lvl <= q.level + 5) full[x] = (full[x] || 0) + c;
    }
    const [xp, xn] = best(full);
    if (xp && (xn >= WOOGLE_CONFIRM || !q.xp) && Number(xp) !== q.xp) { q.xp = Number(xp); st.xpSet++; }
  }
  woogleStats = { woogle: st };
}

function encodeVendors(itemId) {
  const list = itemVendors.get(itemId);
  if (!list) return null;
  list.sort((a, b) => a.npc - b.npc);
  return list.map((x) => `${x.npc}${x.max === "L" ? ":L" : x.max ? `:${x.max}:${x.incr}` : ""}${x.cond ? `~${x.cond}` : ""}`).join(";");
}

// ---------------------------------------------------------------- trainers
// CMaNGOS npc_trainer rows (per NPC) plus shared npc_trainer_template lists (creature_template.
// TrainerTemplateId). Rows name the teach spell; spellTeaches gives the spell it teaches. Identical
// lists are stored once (class trainers of a class share theirs): trainer -> list id.
// A trainer's kind code from its title ("Tailor", "Druid Trainer", "Expert Engineer"): pets, riding,
// a class, a profession, else "x" (a plain trainer).
const TITLE_CLASSES = { warrior: 1, paladin: 2, hunter: 3, rogue: 4, priest: 5, shaman: 7, mage: 8, warlock: 9, druid: 11 };
const TITLE_PROFESSIONS = [
  [171, /alchem/], [164, /blacksmith|armorsmith|weaponsmith/], [333, /enchant/], [202, /engineer/],
  [182, /herbalis/], [165, /leatherwork/], [197, /tailor/], [393, /skinn/], [186, /\bmin(er|ing)\b/],
  [185, /\bcook|\bchef\b/], [356, /\bfish/], [129, /first aid|\bmedic\b|physician|\bdoctor\b/],
];
function trainerKindFromTitle(title) {
  const t = title.toLowerCase();
  if (/\bpet trainer\b/.test(t)) return "p";
  if (/\briding\b/.test(t)) return "m";
  const cls = /\b(warrior|paladin|hunter|rogue|priest|shaman|mage|warlock|druid)\b/.exec(t);
  if (cls) return "c" + TITLE_CLASSES[cls[1]];
  for (const [skill, re] of TITLE_PROFESSIONS) if (re.test(t)) return "t" + skill;
  return "x";
}
const trainerLists = [];          // list id - 1 -> "spell:cost:reqLevel[:skillLine:skillValue];..."
const npcTrainer = new Map();     // npcId -> { list (null: no known list), kind: "c<classId>" | "t<skillLine>" | "m" | "p" | "x" }
const trainedSpells = new Map();  // spellId -> { name, rank }
let trainerStats = {};
{
  const nt = table("npc_trainer"), ntt = table("npc_trainer_template");
  const sp = parseCsv(fs.readFileSync(inputPath("spell"), "utf8"));
  const iId = csvIndex(sp.header, "ID"), iSub = csvIndex(sp.header, "NameSubtext_lang");
  const rankOf = new Map(sp.rows.map((r) => [Number(r[iId]), r[iSub] || ""]));
  const rowOf = (t, r) => ({ spell: t.col(r, "spell"), cost: t.col(r, "spellcost") || 0, lvl: t.col(r, "reqlevel") || 0,
                             skill: t.col(r, "reqskill") || 0, skillValue: t.col(r, "reqskillvalue") || 0 });
  const byTemplate = new Map(), byNpc = new Map();
  for (const r of ntt.rows) (byTemplate.get(ntt.col(r, "entry")) || byTemplate.set(ntt.col(r, "entry"), []).get(ntt.col(r, "entry"))).push(rowOf(ntt, r));
  for (const r of nt.rows) (byNpc.get(nt.col(r, "entry")) || byNpc.set(nt.col(r, "entry"), []).get(nt.col(r, "entry"))).push(rowOf(nt, r));
  const listIds = new Map(); // encoded list -> id
  let skippedJunk = 0, unnamed = 0;
  for (const r of creatureTemplate.rows) {
    const c = (n) => creatureTemplate.col(r, n);
    const id = c("Entry");
    const tpl = c("TrainerTemplateId");
    const rows = [...(byNpc.get(id) || []), ...(tpl ? byTemplate.get(tpl) || [] : [])];
    if (!rows.length) continue;
    const n = npcs.get(id);
    if (!n || /^\[|\(TEMP\)|\bUNUSED\b|\bDNT\b/.test(n.name)) { skippedJunk++; continue; }
    const seen = new Set(), spells = [];
    for (const x of rows) {
      const learn = spellTeaches.get(x.spell) || x.spell;
      if (seen.has(learn)) continue;
      seen.add(learn);
      const name = (recipes.get(learn) && recipes.get(learn).name) || spellNames.get(learn);
      if (!name) { unnamed++; continue; } // not in the Forever client
      trainedSpells.set(learn, { name, rank: rankOf.get(learn) || "" });
      spells.push({ ...x, learn, name });
    }
    if (!spells.length) continue;
    spells.sort((a, b) => a.lvl - b.lvl || a.skillValue - b.skillValue || a.name.localeCompare(b.name) || a.learn - b.learn);
    const enc = spells.map((x) => `${x.learn}:${x.cost}:${x.lvl}${x.skill ? `:${x.skill}:${x.skillValue}` : ""}`).join(";");
    let list = listIds.get(enc);
    if (!list) { trainerLists.push(enc); list = trainerLists.length; listIds.set(enc, list); }
    // what kind of trainer: class (with class), mounts, pets, or a profession (the skill line most of
    // its recipes belong to). A few CMaNGOS trainers have no type or class (Meilosh, Henry Stern):
    // they count as profession trainers when they teach recipes, else as plain trainers ("x").
    const type = c("TrainerType") || 0;
    let kind = "x";
    if (type === 0 && c("TrainerClass")) kind = "c" + c("TrainerClass");
    else if (type === 1) kind = "m";
    else if (type === 3) kind = "p";
    else {
      const count = new Map();
      for (const x of spells) {
        const rec = recipes.get(x.learn);
        const sk = (rec && rec.skill) || (type === 2 && PROFESSIONS.has(x.skill) ? x.skill : 0);
        if (sk) count.set(sk, (count.get(sk) || 0) + 1);
      }
      const best = [...count].sort((a, b) => b[1] - a[1])[0];
      kind = best ? "t" + best[0] : type === 2 ? "t" : "x";
    }
    npcTrainer.set(id, { list, kind });
  }
  // Trainers without a list: NPCs with the trainer flag (npcFlags 16; QuestieDB's value wins, so
  // Forever-new trainers count) that CMaNGOS teaches nothing for. What they teach lives on the
  // server, not in the client's tables, so only their kind is kept, read from their title.
  let unlisted = 0;
  for (const [id, n] of npcs) {
    if (npcTrainer.has(id) || !((n.npcFlags || 0) & 16) || /^\[|\(TEMP\)|\bUNUSED\b|\bDNT\b/.test(n.name)) continue;
    npcTrainer.set(id, { list: null, kind: trainerKindFromTitle(n.sub || "") });
    unlisted++;
  }
  trainerStats = { trainers: npcTrainer.size, trainersWithoutList: unlisted, trainerLists: trainerLists.length, trainedSpells: trainedSpells.size, trainersSkipped: skippedJunk, trainerSpellsNotInClient: unnamed };
}

// ---------------------------------------------------------------- fishing, containers, disenchanting
const fishAreas = new Map();     // areaId -> { name, zoneName, uiMap }
const itemFished = new Map();    // itemId -> [{ id: areaId, p, quest }]
const itemFromItems = new Map(); // itemId -> [{ id: containerId, p, quest, min, max }]
const itemContents = new Map();  // containerId -> [{ id: itemId, p, quest, min, max }]
const itemDeId = new Map();      // itemId -> DisenchantID
const deLoot = new Map();        // DisenchantID -> [{ id: itemId, p, min, max }]
const deFrom = new Map();        // material itemId -> [{ id: DisenchantID, p, min, max }]
const deDesc = new Map();        // DisenchantID -> "Uncommon armor, item level 16-20"
const push = (map, key, v) => (map.get(key) || map.set(key, []).get(key)).push(v);
let sourceStats = {};
{
  // fishing: entry = AreaTable id; a subzone rolls up to its zone for the Zone column and the map
  const at = parseCsv(fs.readFileSync(inputPath("areaTable"), "utf8"));
  const ix = (n) => csvIndex(at.header, n);
  const areas = new Map(at.rows.map((r) => [Number(r[ix("ID")]), { name: r[ix("AreaName_lang")], parent: Number(r[ix("ParentAreaID")]) || 0 }]));
  for (const entry of loot.fishing.keys()) {
    if (!entry) continue; // 0 = junk caught when the cast fails
    const a = areas.get(entry);
    const zoneArea = a && a.parent ? a.parent : entry;
    const zone = areas.get(zoneArea);
    const name = dungeons[entry] ? dungeons[entry].name : a ? a.name : `area ${entry}`;
    fishAreas.set(entry, { name, zoneName: zoneArea !== entry && zone ? zone.name : null, uiMap: areaToUiMap[entry] || areaToUiMap[zoneArea] || null });
    for (const [item, v] of resolve(loot.fishing, entry)) push(itemFished, item, { id: entry, p: v.p, quest: v.quest });
  }
  // containers: opening item `entry` yields these items
  for (const entry of loot.item.keys()) {
    if (!items.has(entry)) continue;
    for (const [item, v] of resolve(loot.item, entry)) {
      push(itemContents, entry, { id: item, p: v.p, quest: v.quest, min: v.min, max: v.max });
      push(itemFromItems, item, { id: entry, p: v.p, quest: v.quest, min: v.min, max: v.max });
    }
  }
  // disenchanting: item_template.DisenchantID picks a loot entry; each entry gets a description
  // of the items that use it (quality, weapon/armor, item level range) for "Disenchanted from"
  const QUALITY = ["Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary"];
  const groups = new Map(); // deId -> { q:Set, cls:Set, lo, hi, n }
  for (const r of itemTemplate.rows) {
    const de = itemTemplate.col(r, "DisenchantID");
    if (!de || !loot.disenchant.has(de)) continue;
    const id = itemTemplate.col(r, "entry");
    if (!items.has(id)) continue;
    itemDeId.set(id, de);
    let g = groups.get(de);
    if (!g) groups.set(de, (g = { q: new Set(), cls: new Set(), lo: Infinity, hi: 0, n: 0 }));
    g.q.add(itemTemplate.col(r, "Quality")); g.cls.add(itemTemplate.col(r, "class"));
    const il = itemTemplate.col(r, "ItemLevel");
    g.lo = Math.min(g.lo, il); g.hi = Math.max(g.hi, il); g.n++;
  }
  for (const [de, g] of groups) {
    const list = [...resolve(loot.disenchant, de)].map(([item, v]) => ({ id: item, p: v.p, min: v.min, max: v.max }));
    deLoot.set(de, list);
    for (const x of list) push(deFrom, x.id, { id: de, p: x.p, min: x.min, max: x.max });
    const q = [...g.q].sort().map((x) => QUALITY[x] || "quality " + x).join(" or ");
    const kinds = [...g.cls].sort().map((c) => (c === 2 ? "weapons" : c === 4 ? "armor" : "items"));
    const range = g.lo === g.hi ? `item level ${g.lo}` : `item level ${g.lo}-${g.hi}`;
    deDesc.set(de, `${q} ${[...new Set(kinds)].join(" and ")}, ${range}`);
  }
  sourceStats = { fishingAreas: fishAreas.size, itemsFished: itemFished.size, containers: itemContents.size, itemsInContainers: itemFromItems.size,
                  disenchantGroups: deLoot.size, itemsDisenchantable: itemDeId.size, disenchantMaterials: deFrom.size };
}
// Items you can get only during a world event: at least one source, and every drop, object,
// skinning, pickpocket and vendor source (and quest reward) belongs to an event.
const itemEvent = new Map(); // itemId -> eventId
{
  const candidates = new Set([...itemSources.keys(), ...itemVendors.keys()]);
  for (const id of candidates) {
    if (createdBy.has(id) || itemFished.has(id) || itemFromItems.has(id)) continue;
    const s = itemSources.get(id);
    const tags = [];
    if (s) {
      for (const x of [...s.drops, ...s.skin, ...s.pick]) tags.push(npcEvent.get(x.id) || 0);
      for (const x of s.objs) tags.push(objEvent.get(x.id) || 0);
    }
    for (const v of itemVendors.get(id) || []) tags.push(v.ev || npcEvent.get(v.npc) || 0);
    const iq = itemQuests.get(id);
    if (iq) for (const q of iq.reward) tags.push(questEvent.get(q) || 0);
    if (!tags.length || tags.includes(0)) continue;
    const count = new Map();
    for (const e of tags) count.set(eventNames.get(e), (count.get(eventNames.get(e)) || 0) + 1);
    const best = [...count].sort((a, b) => b[1] - a[1])[0][0];
    itemEvent.set(id, tags.find((e) => eventNames.get(e) === best));
  }
  eventStats.eventItems = itemEvent.size;
}

// "id:chance[q][xmin-max];..." for container contents, "found in" and disenchant lists. Unlike drop
// sources these are short (a lockbox holds dozens of items, not thousands of mobs), so every row is
// kept: a 1-in-5,000 item from a box can be exactly what someone is looking for. The decoder still
// reads a trailing ";+N" in case a list ever needs a cap.
function encodeCounted(list) {
  if (!list || !list.length) return null;
  const parts = list.map((s) => ({ id: s.id, chance: pct(s.p), q: s.quest ? "q" : "", n: s.min === s.max ? (s.min > 1 ? `x${s.min}` : "") : `x${s.min}-${s.max}` }))
    .sort((a, b) => b.chance - a.chance || a.id - b.id);
  countedMax = Math.max(countedMax, parts.length);
  return parts.map((p) => `${p.id}:${luaNumber(p.chance)}${p.q}${p.n}`).join(";");
}
let countedMax = 0;

// ---------------------------------------------------------------- emit
fs.rmSync(DATA_DIR, { recursive: true, force: true });
fs.mkdirSync(DATA_DIR, { recursive: true });

// Pruning: off. Shared "world drop" tables used to attach >1,000 near-zero sources to every gem
// and green (1.3M pairs), so lists kept sources >= 0.05%, the top 20, and at most 120. Loot pools
// now store those tables once, and what is left (137,000 pairs, e.g. cloth or gems listed in
// 1,700 mobs' own loot) costs about 1 MB in full, so every source is kept and "nearest first"
// sees them all. The env variables bring pruning back (the UI still shows a "+N not listed" count).
const MIN_CHANCE = Number(process.env.WOOGLE_MIN_CHANCE ?? 0); // percent
const KEEP_TOP = 20;
const MAX_SOURCES = Number(process.env.WOOGLE_MAX_SOURCES ?? Infinity);
// QuestieDB's Wowhead-derived rates exist only for quest items and have tiny samples for
// incidental sources; off by default so all numbers share one origin (CMaNGOS).
const USE_WOWHEAD = process.env.WOOGLE_USE_WOWHEAD === "1";
let prunedPairs = 0;

const pct = (p) => Math.round(p * 10000) / 100; // percent, 2 decimals
function encodeSources(list, itemId, allowWowhead) {
  if (!list.length) return null;
  const wh = USE_WOWHEAD && allowWowhead ? wowheadDrops[itemId] : null;
  const parts = list
    .map((s) => {
      if (s.unknown) return { id: s.id, chance: -1, flag: "", unknown: true }; // QuestieDB: no chance known
      let chance = pct(s.p), flag = "";
      if (wh && wh[s.id] != null) { chance = Math.round(wh[s.id] * 100) / 100; flag += "w"; }
      if (s.quest) flag += "q";
      return { id: s.id, chance, flag };
    })
    .sort((a, b) => b.chance - a.chance || a.id - b.id);
  const kept = parts.filter((p, i) => i < KEEP_TOP || p.unknown || p.chance >= MIN_CHANCE).slice(0, MAX_SOURCES);
  const dropped = parts.length - kept.length;
  prunedPairs += dropped;
  return kept.map((p) => p.unknown ? `${p.id}:?` : `${p.id}:${luaNumber(p.chance)}${p.flag}`).join(";") + (dropped ? `;+${dropped}` : "");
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

// ---------------------------------------------------------------- loot pools
// Pools.lua: P[poolId] = { label, minMobLevel, maxMobLevel, "item:chance[q][xMin[-Max]];...", "npc:gate[xRolls][q];..." }
// poolId = refId * 100 + group (stable across builds). Chances are percent: an item's chance per
// roll of the pool, and a mob's chance (gate) to roll it. A mob's chance for an item is
// gate * (1 - (1 - chance)^rolls). Items get field 25: "poolId:chance[q];..." (the pools they are in).
const itemPools = new Map(); // itemId -> [{ pool, p, quest }]
let poolStats = {};
// percent with 3 significant digits and no exponent (the decoders read [%d.]+)
const p3 = (p) => { const v = Number((p * 100).toPrecision(3)); return v.toFixed(10).replace(/0+$/, "").replace(/\.$/, ""); };
{
  const uiMapName = new Map();
  { const h = uiMapCsv.header, iName = csvIndex(h, "Name_lang"), iId = csvIndex(h, "ID"); for (const r of uiMapCsv.rows) uiMapName.set(Number(r[iId]), r[iName]); }
  const QUALITY_WORD = ["Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary"];
  const lines = ["local P = WoogleData.pools"];
  let itemRows = 0, mobRows = 0;
  for (const key of [...poolMobs.keys()].sort((a, b) => poolId(a) - poolId(b))) {
    const [ref, group] = key.split(":").map(Number);
    let inner = refCache.get(key);
    if (!inner) { inner = resolve(loot.reference, ref, group, 1); refCache.set(key, inner); }
    if (!inner.size) continue;
    const id = poolId(key);
    const mobs = poolMobs.get(key);
    // label: the items' quality, and where the mobs are (one dungeon or zone) or their levels
    const qCount = new Map();
    for (const item of inner.keys()) { const q = items.get(item)?.q ?? 1; qCount.set(q, (qCount.get(q) || 0) + 1); }
    const [topQ, topN] = [...qCount].sort((a, b) => b[1] - a[1])[0];
    const what = topN >= inner.size * 0.8 ? `${QUALITY_WORD[topQ] || "Mixed"} drops` : "Mixed drops";
    let lo = Infinity, hi = 0;
    const places = new Set();
    for (const m of mobs) {
      const n = npcs.get(m.id);
      if (!n) continue;
      if (n.min) lo = Math.min(lo, n.min);
      if (n.max) hi = Math.max(hi, n.max);
      for (const area of n.inst) places.add(dungeons[area]?.name || `instance ${area}`);
      if (!n.inst.size) for (const ui of Object.keys(n.spawns)) places.add(uiMapName.get(Number(ui)) || `map ${ui}`);
    }
    if (lo === Infinity) lo = 0;
    const levels = lo === hi ? `level ${lo}` : `level ${lo}-${hi}`;
    const label = places.size === 1 ? `${what} in ${[...places][0]}` : `${what}, mobs ${levels}`;
    const parts = [...inner].map(([item, v]) => ({ item, v })).sort((a, b) => b.v.p - a.v.p || a.item - b.item);
    const itemStr = parts.map(({ item, v }) => {
      const n = v.min === v.max ? (v.min > 1 ? `x${v.min}` : "") : `x${v.min}-${v.max}`;
      (itemPools.get(item) || itemPools.set(item, []).get(item)).push({ pool: id, p: v.p, quest: v.quest });
      return `${item}:${p3(v.p)}${v.quest ? "q" : ""}${n}`;
    }).join(";");
    const mobStr = mobs.sort((a, b) => a.id - b.id).map((m) => `${m.id}:${p3(m.gate)}${m.rolls > 1 ? "x" + m.rolls : ""}${m.quest ? "q" : ""}`).join(";");
    itemRows += parts.length;
    mobRows += mobs.length;
    lines.push(`P[${id}]=${luaRow([label, lo, hi, itemStr, mobStr])}`);
  }
  poolStats = { pools: lines.length - 1, poolItemRows: itemRows, poolMobRows: mobRows, poolMinMobs: POOL_MIN_MOBS };
  writeData("Pools", lines.join("\n") + "\n");
}
const encodePools = (list) => list && list.length
  ? list.sort((a, b) => a.pool - b.pool).map((x) => `${x.pool}:${p3(x.p)}${x.quest ? "q" : ""}`).join(";") : null;

// Self-check: rebuilding each mob's chance from its direct drop and its pools, with the rounded
// numbers and the formula the addon uses (Core/DB.lua), must give the fully expanded chance.
{
  const mobsOfPool = new Map([...poolMobs].map(([key, mobs]) => [poolId(key), mobs]));
  const r = (p) => Number(p3(p)) / 100; // what the data file holds
  let checked = 0, off = 0, missing = 0;
  const worst = [];
  for (const [item, pools] of itemPools) {
    const s = itemSources.get(item);
    if (!s) continue;
    const miss = new Map(); // mob -> probability of not getting the item
    for (const d of s.direct) miss.set(d.id, 1 - d.p);
    for (const x of pools) {
      for (const m of mobsOfPool.get(x.pool) || []) {
        const c = r(m.gate) * (1 - Math.pow(1 - r(x.p), m.rolls));
        miss.set(m.id, (miss.has(m.id) ? miss.get(m.id) : 1) * (1 - c));
      }
    }
    for (const full of s.drops) {
      if (!miss.has(full.id)) { missing++; continue; }
      const got = 1 - miss.get(full.id);
      checked++;
      if (Math.abs(got - full.p) > Math.max(1e-6, full.p * 0.02)) { off++; if (worst.length < 5) worst.push(`${item}@${full.id}: ${got} vs ${full.p}`); }
    }
  }
  poolStats.poolCheck = { checked, off, missing };
  if (off || missing) console.warn(`pool self-check: ${off} chances off, ${missing} mobs missing`, worst);
}

// Where an item, NPC or object comes from (item field 26, NPC field 14, object field 6): 2 = new in
// WoW: Forever (QuestieDB's Forever data creates it and CMaNGOS classic-db doesn't have it), 1 =
// Season of Discovery (items only: every recipe that makes or teaches it is a SoD recipe, so it is
// likely not in Forever either), nil = Classic.
const itemOrigin = new Map(), npcOrigin = new Map(), objOrigin = new Map();
let originStats = {};
{
  const classicItems = new Set(itemTemplate.rows.map((r) => itemTemplate.col(r, "entry")));
  const classicNpcs = new Set(creatureTemplate.rows.map((r) => creatureTemplate.col(r, "Entry")));
  const classicObjs = new Set(gameobjectTemplate.rows.map((r) => gameobjectTemplate.col(r, "entry")));
  const sodOnly = new Map(); // item -> true while every recipe making or teaching it is SoD
  for (const r of recipes.values()) {
    for (const id of [r.item, r.teachItem]) if (id) sodOnly.set(id, (sodOnly.has(id) ? sodOnly.get(id) : true) && r.origin === 1);
  }
  for (const [id, sod] of sodOnly) if (sod && !classicItems.has(id) && items.has(id)) itemOrigin.set(id, 1);
  const forever = (origins, classic, into, known) => {
    for (const [idStr, o] of Object.entries(origins)) {
      const id = Number(idStr);
      if (o === 2 && !classic.has(id) && known(id) && !into.has(id)) into.set(id, 2);
    }
  };
  forever(corrected.item.origin, classicItems, itemOrigin, (id) => items.has(id));
  forever(corrected.npc.origin, classicNpcs, npcOrigin, (id) => npcs.has(id));
  forever(corrected.object.origin, classicObjs, objOrigin, () => true);
  // added from players' recordings: new in Forever unless Classic has them
  for (const [id, it] of items) if (it.fromWoogle && !classicItems.has(id) && !itemOrigin.has(id)) itemOrigin.set(id, 2);
  for (const [id, n] of npcs) if (n.fromWoogle && !classicNpcs.has(id) && !npcOrigin.has(id)) npcOrigin.set(id, 2);
  const count = (m, v) => [...m.values()].filter((x) => x === v).length;
  originStats = { itemsNew: count(itemOrigin, 2), itemsSoD: count(itemOrigin, 1), npcsNew: npcOrigin.size, objectsNew: objOrigin.size };
}

// Items in buckets of 10,000 ids so a file stays a few hundred KB.
const bucketed = new Map();
for (const id of [...items.keys()].sort((a, b) => a - b)) {
  const b = Math.floor(id / 10000);
  (bucketed.get(b) || bucketed.set(b, []).get(b)).push(id);
}
let itemsWithAnySource = 0, dropPairs = 0, directPairs = 0, itemsUsedInRecipes = 0, itemsCrafted = 0, itemsSold = 0;
// Item fields 16-28 are filled for few items (vendors, fishing, containers, disenchanting, events,
// pools, origin, slot, classes), and a Lua row reserves a slot for every field up to its last one,
// so they live in one table per field instead (WoogleData.itemX[n][itemId], "X16[id]=..." lines
// after the rows of the same file): rows stop at field 15. That saved about 3.4 MB in game.
const ITEM_ROW_FIELDS = 15, ITEM_FIELDS = 28;
const xLocals = [];
for (let n = ITEM_ROW_FIELDS + 1; n <= ITEM_FIELDS; n++) xLocals.push(`X${n}`);
const xHeader = `local ${xLocals.join(", ")} = ${xLocals.map((x) => `WoogleData.itemX[${x.slice(1)}]`).join(", ")}`;
for (const [b, ids] of bucketed) {
  const lines = ["local I = WoogleData.items", xHeader];
  const extras = [];
  for (const id of ids) {
    const it = items.get(id);
    const s = itemSources.get(id);
    const drops = s ? encodeSources(s.direct, id, true) : null;
    const pools = encodePools(itemPools.get(id));
    const objs = s ? encodeSources(s.objs, id, false) : null;
    const skin = s ? encodeSources(s.skin, id, false) : null;
    const pick = s ? encodeSources(s.pick, id, false) : null;
    const used = encodeUsedIn(id);
    const made = encodeCreatedBy(id);
    if (drops || pools || objs || skin || pick) itemsWithAnySource++;
    if (used) itemsUsedInRecipes++;
    if (made) itemsCrafted++;
    if (s) { dropPairs += s.drops.length; directPairs += s.direct.length; }
    const iq = itemQuests.get(id);
    const qlist = (set) => (set && set.size ? [...set].sort((a, b) => a - b).join(";") : null);
    const sold = encodeVendors(id);
    const price = sold ? itemPrice.get(id) : null;
    if (sold) itemsSold++;
    const fished = itemFished.has(id) ? encodeSources(itemFished.get(id), id, false) : null;
    const de = deFrom.get(id);
    const fields = [it.name, it.q, it.cls, it.sub, it.ilvl, it.rlvl, drops, objs, skin, pick, used, made,
      iq && qlist(iq.reward), iq && qlist(iq.needed), iq && qlist(iq.starts), sold, price ? price.price : null, price && price.stack > 1 ? price.stack : null,
      fished, encodeCounted(itemFromItems.get(id)), encodeCounted(itemContents.get(id)), itemDeId.get(id) || null,
      de ? encodeCounted(de) : null, itemEvent.get(id) || null, pools, itemOrigin.get(id) || null, it.inv || null, it.classes || null];
    lines.push(`I[${id}]=${luaRow(fields.slice(0, ITEM_ROW_FIELDS))}`);
    for (let n = ITEM_ROW_FIELDS + 1; n <= ITEM_FIELDS; n++) {
      const v = fields[n - 1];
      if (v != null) extras.push(`X${n}[${id}]=${typeof v === "string" ? luaString(v) : luaNumber(v)}`);
    }
  }
  writeData(`Items_${String(b).padStart(2, "0")}`, lines.concat(extras).join("\n") + "\n");
}
// Items referenced by loot but absent from both item lists (hidden Forever items etc.)
const orphanItems = [...itemSources.keys()].filter((id) => !items.has(id));

// NPC services in NPC field 8 beside the friendly bits (1 Alliance, 2 Horde, 4 has a function):
// 8 flight master, 16 innkeeper, 32 repairs, 64 banker, 128 auctioneer, 256 stable master, 512 spirit
// healer, 1024 battlemaster, from the NPC flags of CMaNGOS and QuestieDB together (they disagree on
// about a hundred) and the title ("<Innkeeper>") when neither says
const SERVICE_FLAGS = [[8, 8, "flight"], [128, 16, "inn"], [16384, 32, "repair"], [256, 64, "bank"], [4096, 128, "auction"],
  [8192, 256, "stable"], [32, 512, "spirit"], [2048, 1024, "battle"]];
const SERVICE_TITLES = [[/Flight Master|Gryphon Master|Wind Rider Master|Hippogryph Master|Bat Handler/, 8], [/^Innkeeper$/, 16],
  [/^Banker$/, 64], [/^Auctioneer$/, 128], [/^Stable Master$/, 256], [/^Spirit Healer$/, 512], [/Battlemaster$/, 1024]];
const classicNpcFlags = new Map(creatureTemplate.rows.map((r) => [creatureTemplate.col(r, "Entry"), creatureTemplate.col(r, "NpcFlags") || 0]));
const serviceStats = {};
function serviceBits(id, n) {
  const f = (n.npcFlags || 0) | (classicNpcFlags.get(id) || 0);
  if (classicNpcFlags.has(id) && n.npcFlags != null && n.npcFlags !== classicNpcFlags.get(id)) {
    disagree("npcFlags", `NPC ${id} ${n.name}: ${classicNpcFlags.get(id)} (CMaNGOS) or ${n.npcFlags} (QuestieDB)`);
  }
  let bits = 0;
  for (const [flag, bit] of SERVICE_FLAGS) if (f & flag) bits |= bit;
  for (const [re, bit] of SERVICE_TITLES) if (re.test(n.sub || "")) bits |= bit;
  for (const [, bit, name] of SERVICE_FLAGS) if (bits & bit) serviceStats[name] = (serviceStats[name] || 0) + 1;
  return bits ? bits | 4 : 0;
}
{
  const lines = ["local N = WoogleData.npcs"];
  for (const id of [...npcs.keys()].sort((a, b) => a - b)) {
    const n = npcs.get(id);
    n.flags = (n.flags || 0) | serviceBits(id, n);
    const zoneUi = n.zone ? areaToUiMap[n.zone] || null : null;
    const nq = npcQuests.get(id);
    const qlist = (set) => (set && set.size ? [...set].sort((a, b) => a - b).join(";") : null);
    lines.push(`N[${id}]=${luaRow([n.name, n.min, n.max, n.rank, encodeSpawns(n), zoneUi, n.sub || null, n.flags || null,
      nq && qlist(nq.starts), nq && qlist(nq.ends), npcEvent.get(id) || null,
      npcTrainer.has(id) ? npcTrainer.get(id).list : null, npcTrainer.has(id) ? npcTrainer.get(id).kind : null, npcOrigin.get(id) || null,
      npcKillRep.get(id) || null])}`);
  }
  writeData("Npcs", lines.join("\n") + "\n");
}
{
  // O[id]={name, spawns, startsQuests, endsQuests, event, origin}; objects with neither loot nor quests carry a name only
  const lines = ["local O = WoogleData.objects"];
  const qlist = (set) => (set && set.size ? [...set].sort((a, b) => a - b).join(";") : null);
  const allIds = new Set([...objects.keys(), ...objectNames.keys()]);
  for (const id of [...allIds].sort((a, b) => a - b)) {
    const o = objects.get(id);
    const oq = objQuests.get(id);
    lines.push(`O[${id}]=${luaRow([o ? o.name : objectNames.get(id), o ? encodeSpawns(o) : null, oq && qlist(oq.starts), oq && qlist(oq.ends), objEvent.get(id) || null, objOrigin.get(id) || null])}`);
  }
  writeData("Objects", lines.join("\n") + "\n");
}
{
  // Q[id]={name, level, reqLevel, side, classes, zoneName, zoneUiMap, starts, ends, objectives, objectiveText,
  //        pre, preAll, next, rewards, money, rep, origin, flags, sourceItem, skill, breadcrumbFor, spell, event}
  const byBucket = new Map();
  for (const id of [...quests.keys()].sort((a, b) => a - b)) {
    const b = Math.floor(id / 10000);
    (byBucket.get(b) || byBucket.set(b, []).get(b)).push(id);
  }
  for (const [b, ids] of byBucket) {
    const lines = ["local Q = WoogleData.quests"];
    for (const id of ids) {
      const q = quests.get(id);
      lines.push(`Q[${id}]=${luaRow([q.name, q.level, q.req, q.side, q.classes, q.zoneName, q.zoneUi, q.starts, q.ends, q.objectives, q.text,
        q.pre, q.preAll, q.next || null, q.rewards, q.money || null, q.rep, q.origin || null, q.flags || null, q.sourceItem || null,
        q.skill, q.breadcrumbFor || null, q.spell || null, questEvent.get(id) || null])}`);
    }
    writeData(`Quests_${String(b).padStart(2, "0")}`, lines.join("\n") + "\n");
  }
  // few quests have limits and many no XP: a table each rather than more row fields
  const xq = ["local XQ = WoogleData.questXP"], ql = ["local QL = WoogleData.questLimits"];
  for (const id of [...quests.keys()].sort((a, b) => a - b)) {
    const q = quests.get(id);
    if (q.xp) xq.push(`XQ[${id}]=${q.xp}`);
    if (q.limits) ql.push(`QL[${id}]=${luaString(q.limits)}`);
  }
  writeData("QuestXP", xq.join("\n") + "\n");
  writeData("QuestLimits", ql.join("\n") + "\n");
  const vc = ["local VC = WoogleData.vendorConds"];
  for (const [id, text] of [...vendorConds].sort((a, b) => a[0] - b[0])) vc.push(`VC[${id}]=${luaString(text)}`);
  writeData("VendorConds", vc.join("\n") + "\n");
  // VX[itemId]="i:itemId:n,c:currencyId:n" what an item costs besides gold (AllTheThings);
  // VV[itemId]="npc|copper|cost|factionId-rank;..." per vendor, for items whose vendors differ
  const vx = ["local VX, VV = WoogleData.vendorCosts, WoogleData.vendorByNpc"];
  for (const [id, text] of [...itemCosts].sort((a, b) => a[0] - b[0])) vx.push(`VX[${id}]=${luaString(text)}`);
  for (const [id, rows] of [...vendorByNpc].sort((a, b) => a[0] - b[0])) {
    vx.push(`VV[${id}]=${luaString(rows.map((x) => `${x.npc}|${x.copper}|${x.cost}|${x.rep ? x.rep.join("-") : ""}`).join(";"))}`);
  }
  writeData("VendorCosts", vx.join("\n") + "\n");
  const lines = ["local F = WoogleData.factions"];
  for (const [id, name] of [...factionNames].sort((a, b) => a[0] - b[0])) lines.push(`F[${id}]=${luaString(name)}`);
  // RR[factionId]="itemId:standing;..." items that need that standing (0 Hated .. 7 Exalted)
  lines.push("local RR = WoogleData.repRewards");
  for (const [fid, list] of [...repRewards].sort((a, b) => a[0] - b[0])) lines.push(`RR[${fid}]=${luaString(list.map((x) => `${x.id}:${x.rank}`).join(";"))}`);
  writeData("Factions", lines.join("\n") + "\n");
}
{
  // E[eventId]=name; A[areaId]={name, zoneName, uiMap} (fishing areas); DE[disenchantId]={description, "item:chance[xn];..."}
  // ET[eventId]="holiday;firstStart;every;length": the client's holiday id (the calendar's), and
  // Classic's schedule (CMaNGOS game_event and game_event_time): first start (epoch), every and
  // how long, in minutes
  const ev = ["local E, ET = WoogleData.events, WoogleData.eventTimes"];
  const gev = table("game_event"), times = table("game_event_time");
  const firstStart = new Map(times.rows.map((r) => [times.col(r, "entry"), times.col(r, "start_time")]));
  for (const [id, name] of [...eventNames].sort((a, b) => a[0] - b[0])) ev.push(`E[${id}]=${luaString(name)}`);
  let timed = 0;
  for (const r of gev.rows) {
    const id = gev.col(r, "entry");
    if (!eventNames.has(id)) continue;
    const start = Date.parse(String(firstStart.get(id) || "").replace(" ", "T") + "Z") / 1000;
    const every = gev.col(r, "occurence") || 0, length = gev.col(r, "length") || 0;
    if (!(start > 0) || every <= 0 || length <= 0) continue;
    ev.push(`ET[${id}]=${luaString([gev.col(r, "holiday") || 0, start, every, length].join(";"))}`);
    timed++;
  }
  eventStats.eventsTimed = timed;
  writeData("Events", ev.join("\n") + "\n");
  const ar = ["local A = WoogleData.areas"];
  for (const [id, a] of [...fishAreas].sort((x, y) => x[0] - y[0])) ar.push(`A[${id}]=${luaRow([a.name, a.zoneName, a.uiMap])}`);
  writeData("Areas", ar.join("\n") + "\n");
  // TL[listId]="spell:cost:reqLevel[:skillLine:skillValue];..."; SN[spellId]={name, rank}
  const tr = ["local TL = WoogleData.trainerLists", "local SN = WoogleData.spellNames"];
  trainerLists.forEach((enc, i) => tr.push(`TL[${i + 1}]=${luaString(enc)}`));
  for (const [id, s] of [...trainedSpells].sort((a, b) => a[0] - b[0])) tr.push(`SN[${id}]=${luaRow([s.name, s.rank || null])}`);
  writeData("Trainers", tr.join("\n") + "\n");
  const de = ["local DE = WoogleData.disenchant"];
  for (const [id, list] of [...deLoot].sort((a, b) => a[0] - b[0])) de.push(`DE[${id}]=${luaRow([deDesc.get(id), encodeCounted(list)])}`);
  writeData("Disenchant", de.join("\n") + "\n");
}
// Bosses: the Forever client's DungeonEncounter (name, instance map, order). Each boss is the NPC
// named like it inside the instance, else the one of that name anywhere with the most loot ("A and
// B": both; inside, a name that begins the other also does: Kirtonos the Herald); none found, the
// name alone. An encounter map belongs to the instance whose NPCs its
// names match most (the client's AreaTable puts Blackrock Depths and Onyxia's Lair on the wrong
// map), else the instance area on that map. What it takes to enter: CMaNGOS areatrigger_teleport
// (Classic's) per map: the lowest required level, and key items and quests every entrance needs;
// a quest only some need is a shortcut (Molten Core's window).
const instanceBosses = new Map(); // dungeons value -> ["npcId" | "=Name", ...]
const instanceEntry = new Map();  // dungeons value -> "l:45;i:16309;q:7761;o:7848"
let bossStats = {};
{
  const norm = (s) => String(s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
  const groups = new Map(); // dungeons value -> [areaIds]
  for (const [area, d] of Object.entries(dungeons)) (groups.get(d) || groups.set(d, []).get(d)).push(Number(area));
  const inside = new Map(); // dungeons value -> Map(norm name -> npcId)
  const anywhere = new Map(); // norm name -> [npcIds]
  const lootCount = new Map();
  for (const s of itemSources.values()) for (const x of s.direct) lootCount.set(x.id, (lootCount.get(x.id) || 0) + 1);
  for (const [id, n] of npcs) {
    const k = norm(n.name);
    (anywhere.get(k) || anywhere.set(k, []).get(k)).push(id);
    for (const area of n.inst) {
      const d = dungeons[area];
      if (!d) continue;
      const m = inside.get(d) || inside.set(d, new Map()).get(d);
      if (!m.has(k) || (lootCount.get(id) || 0) > (lootCount.get(m.get(k)) || 0)) m.set(k, id);
    }
  }
  const best = (k) => (anywhere.get(k) || []).slice().sort((a, b) => (lootCount.get(b) || 0) - (lootCount.get(a) || 0) || a - b)[0];
  const at = parseCsv(fs.readFileSync(inputPath("areaTable"), "utf8"));
  const continentOf = new Map(at.rows.map((r) => [Number(r[csvIndex(at.header, "ID")]), Number(r[csvIndex(at.header, "ContinentID")])]));
  const enc = parseCsv(fs.readFileSync(inputPath("dungeonEncounter"), "utf8"));
  const ex = (n) => csvIndex(enc.header, n);
  const byMap = new Map(); // mapId -> [{ name, order, id }]
  for (const r of enc.rows) {
    const map = Number(r[ex("MapID")]);
    (byMap.get(map) || byMap.set(map, []).get(map)).push({ name: r[ex("Name_lang")], order: Number(r[ex("OrderIndex")]) || 0, id: Number(r[ex("ID")]) });
  }
  const groupOfMap = new Map();
  let matched = 0, named = 0, unmatched = 0, maps = 0;
  for (const [map, list] of byMap) {
    let pick = null, score = 0;
    for (const [d] of groups) {
      const m = inside.get(d);
      const s = m ? list.filter((e) => m.has(norm(e.name))).length : 0;
      if (s > score) { pick = d; score = s; }
    }
    if (!pick) for (const [d, areas] of groups) if (areas.some((a) => continentOf.get(a) === map)) { pick = d; break; }
    if (!pick) continue;
    groupOfMap.set(map, pick);
    maps++;
    const m = inside.get(pick) || new Map();
    const out = instanceBosses.get(pick) || [];
    const names = new Set();
    for (const e of list.sort((a, b) => a.order - b.order || a.id - b.id)) {
      const k = norm(e.name);
      if (!k || names.has(k) || /no longer in use|unused|\btest\b/i.test(e.name)) continue; // (the same boss at several difficulties; placeholders)
      names.add(k);
      let ids = m.has(k) ? [m.get(k)] : best(k) ? [best(k)] : null;
      if (!ids && k.length >= 6) {
        const near = [...m.keys()].filter((n) => n.length >= 6 && (n.startsWith(k) || k.startsWith(n)));
        if (near.length === 1) ids = [m.get(near[0])];
      }
      if (!ids && / and /.test(e.name)) {
        const parts = e.name.split(/ and /).map((p) => m.get(norm(p)) || best(norm(p)));
        if (parts.every(Boolean)) ids = parts;
      }
      if (ids) { for (const id of ids) if (!out.includes(String(id))) out.push(String(id)); matched++; if (!m.has(k)) named++; }
      else { out.push("=" + e.name.replace(/;/g, ",")); unmatched++; }
    }
    instanceBosses.set(pick, out);
  }
  // entry rules
  const tc = (r, n) => areatriggerTeleport.col(r, n);
  const triggers = new Map(); // map -> rows
  for (const r of areatriggerTeleport.rows) (triggers.get(tc(r, "target_map")) || triggers.set(tc(r, "target_map"), []).get(tc(r, "target_map"))).push(r);
  for (const [map, rows] of triggers) {
    let d = groupOfMap.get(map);
    if (!d) for (const [g, areas] of groups) if (areas.some((a) => continentOf.get(a) === map)) { d = g; break; }
    if (!d) continue;
    const level = Math.min(...rows.map((r) => tc(r, "required_level") || 0));
    const all = (key) => [...new Set(rows.flatMap((r) => [tc(r, key)]).filter(Boolean))];
    const every = (key) => all(key).filter((v) => rows.every((r) => tc(r, key) === v));
    const items = [...new Set([...every("required_item"), ...every("required_item2")])];
    const quests = every("required_quest_done");
    const shortcut = all("required_quest_done").filter((q) => !quests.includes(q));
    const parts = [];
    if (level > 0) parts.push(`l:${level}`);
    for (const i of items) parts.push(`i:${i}`);
    for (const q of quests) parts.push(`q:${q}`);
    for (const q of shortcut) parts.push(`o:${q}`);
    if (parts.length) instanceEntry.set(d, parts.join(";"));
  }
  bossStats = { bossMaps: maps, bosses: matched, bossesNamedElsewhere: named, bossesNameOnly: unmatched, instancesWithEntry: instanceEntry.size };
}
{
  // Instance areas: name + parent zone UiMap + entrance coords, so "inside <dungeon>" can be shown and
  // pinned; then its bosses in order and what it takes to enter.
  const lines = ["local D = WoogleData.instances"];
  const seen = new Set();
  for (const [area, d] of Object.entries(dungeons)) {
    if (seen.has(d)) { lines.push(`D[${area}]=D[${[...Object.entries(dungeons)].find(([, v]) => v === d)[0]}]`); continue; }
    seen.add(d);
    const ent = d.entrances.map((e) => `${areaToUiMap[e[0]] || 0}:${luaNumber(e[1])},${luaNumber(e[2])}`).join(";");
    // parent zone: QuestieDB's, else the map of its first entrance (Naxxramas has none in Forever)
    const entMap = d.entrances.map((e) => areaToUiMap[e[0]]).find((m) => m);
    lines.push(`D[${area}]=${luaRow([d.name, areaToUiMap[d.parentArea] || entMap || null, ent || null,
      instanceBosses.get(d)?.join(";") || null, instanceEntry.get(d) || null])}`);
  }
  writeData("Instances", lines.join("\n") + "\n");
}
// Item sets: the Forever client's ItemSet (name, pieces) and ItemSetSpell (the bonus spell for N pieces),
// for sets with a piece Woogle knows. Bonus texts are the spells' descriptions with their values
// filled in from SpellEffect ($s1 = EffectBasePointsF, "$/1000;s1" divided, "$12345s1" another
// spell's); one with something else left ($d, $h) is marked "~" and the addon asks the game for it.
let itemSetStats = {};
{
  const sets = parseCsv(fs.readFileSync(inputPath("itemSet"), "utf8"));
  const bonusCsv = parseCsv(fs.readFileSync(inputPath("itemSetSpell"), "utf8"));
  const sp = parseCsv(fs.readFileSync(inputPath("spell"), "utf8"));
  const se = parseCsv(fs.readFileSync(inputPath("spellEffect"), "utf8"));
  const desc = new Map(sp.rows.map((r) => [Number(r[csvIndex(sp.header, "ID")]), r[csvIndex(sp.header, "Description_lang")] || ""]));
  const points = new Map(); // "spell:index" -> value
  const eS = csvIndex(se.header, "SpellID"), eI = csvIndex(se.header, "EffectIndex"), eB = csvIndex(se.header, "EffectBasePointsF");
  for (const r of se.rows) points.set(`${r[eS]}:${r[eI]}`, Number(r[eB]) || 0);
  const num = (v) => String(Math.round(Math.abs(v) * 100) / 100);
  const fill = (spell) => {
    let t = (desc.get(spell) || "").replace(/\r?\n/g, " ").trim();
    const val = (other, n) => points.get(`${other || spell}:${Number(n) - 1}`);
    t = t.replace(/\$\/(\d+);(\d*)[sSmM](\d)/g, (m, div, other, n) => { const v = val(other, n); return v == null ? m : num(v / Number(div)); });
    t = t.replace(/\$(\d*)[sSmM](\d)/g, (m, other, n) => { const v = val(other, n); return v == null ? m : num(v); });
    // the newer form, a sum in braces with the decimals to show: "${5/10}.1%" (only digits and
    // operators are worked out)
    t = t.replace(/\$\{([\d\s.+\-*\/()]+)\}(?:\.\d)?/g, (m, expr) => {
      const v = Function(`"use strict"; return (${expr});`)();
      return Number.isFinite(v) ? num(v) : m;
    });
    return t;
  };
  const bonusesOf = new Map();
  const bS = csvIndex(bonusCsv.header, "SpellID"), bT = csvIndex(bonusCsv.header, "Threshold"), bSet = csvIndex(bonusCsv.header, "ItemSetID");
  for (const r of bonusCsv.rows) (bonusesOf.get(Number(r[bSet])) || bonusesOf.set(Number(r[bSet]), []).get(Number(r[bSet]))).push({ spell: Number(r[bS]), n: Number(r[bT]) });
  const lines = ["local S = WoogleData.itemSets"];
  let kept = 0, bonuses = 0, partial = 0;
  const iId = csvIndex(sets.header, "ID"), iName = csvIndex(sets.header, "Name_lang");
  const pieceCols = sets.header.map((h, i) => (/^ItemID_\d+$/.test(h) ? i : -1)).filter((i) => i >= 0);
  for (const r of sets.rows) {
    const id = Number(r[iId]);
    const pieces = pieceCols.map((i) => Number(r[i])).filter((x) => x > 0);
    if (!r[iName] || !pieces.some((p) => items.has(p))) continue;
    const bs = (bonusesOf.get(id) || []).sort((a, b) => a.n - b.n || a.spell - b.spell).map((b) => {
      const text = fill(b.spell);
      const left = /\$/.test(text);
      bonuses++;
      if (left) partial++;
      return (left ? "~" : "") + `${b.n}:${b.spell}:${left ? text.replace(/\$\{[^}]*\}(?:\.\d)?/g, "?").replace(/\$[\w\/;@<>]+/g, "?") : text}`;
    });
    lines.push(`S[${id}]={${luaString(r[iName])},${luaString(pieces.join(";"))}${bs.length ? ",{" + bs.map(luaString).join(",") + "}" : ""}}`);
    kept++;
  }
  writeData("ItemSets", lines.join("\n") + "\n");
  itemSetStats = { itemSets: kept, itemSetBonuses: bonuses, itemSetBonusesAskGame: partial };
}
// Mob details (Classic's, CMaNGOS): creature type, what it is immune to (MechanicImmuneMask,
// SchoolImmuneMask), the spells it casts (creature_template_spells and its creature_spell_list), and
// how long its spawns take to come back (creature spawntimesecsmin/max, over all its spawns).
// MD[npcId]="type;mechanicMask;schoolMask;respawnMin;respawnMax;spellId,..." (trailing empties left
// out), MS[spellId]=name for those spells (the client's SpellName).
let mobStats = {};
{
  const cts = table("creature_template_spells"), csl = table("creature_spell_list");
  const listSpells = new Map();
  for (const r of csl.rows) (listSpells.get(csl.col(r, "Id")) || listSpells.set(csl.col(r, "Id"), []).get(csl.col(r, "Id"))).push(csl.col(r, "SpellId"));
  const tplSpells = new Map();
  for (const r of cts.rows) {
    if (cts.col(r, "setId") !== 0) continue;
    const list = [];
    for (let i = 1; i <= 10; i++) { const s = cts.col(r, "spell" + i); if (s) list.push(s); }
    tplSpells.set(cts.col(r, "entry"), list);
  }
  // respawn per creature: guids of spawn groups name their entries in creature_spawn_entry
  const groupEntries = new Map();
  for (const r of creatureSpawnEntry.rows) {
    const g = creatureSpawnEntry.col(r, "guid");
    (groupEntries.get(g) || groupEntries.set(g, []).get(g)).push(creatureSpawnEntry.col(r, "entry"));
  }
  const respawn = new Map(); // id -> [min, max]
  for (const r of creatureSpawns.rows) {
    const lo = creatureSpawns.col(r, "spawntimesecsmin"), hi = creatureSpawns.col(r, "spawntimesecsmax");
    if (!(lo > 0)) continue;
    const id = creatureSpawns.col(r, "id");
    for (const e of id ? [id] : groupEntries.get(creatureSpawns.col(r, "guid")) || []) {
      const cur = respawn.get(e);
      respawn.set(e, cur ? [Math.min(cur[0], lo), Math.max(cur[1], Math.max(lo, hi))] : [lo, Math.max(lo, hi)]);
    }
  }
  const nameCsv = parseCsv(fs.readFileSync(inputPath("spellName"), "utf8"));
  const spellNames = new Map(nameCsv.rows.map((r) => [Number(r[csvIndex(nameCsv.header, "ID")]), r[csvIndex(nameCsv.header, "Name_lang")]]));
  const used = new Set();
  const lines = ["local MD, MS = WoogleData.mobDetails, WoogleData.mobSpells"];
  let withSpells = 0, withImmune = 0;
  for (const r of creatureTemplate.rows) {
    const c = (n) => creatureTemplate.col(r, n);
    const id = c("Entry");
    if (!npcs.has(id)) continue;
    const spells = [...new Set([...(tplSpells.get(id) || []), ...(listSpells.get(c("SpellList")) || [])])]
      .filter((s) => spellNames.get(s) && !/\[DNT\]|\(DND\)|\bTEST\b|\bDND\b/.test(spellNames.get(s)));
    spells.forEach((s) => used.add(s));
    if (spells.length) withSpells++;
    if (c("MechanicImmuneMask") || c("SchoolImmuneMask")) withImmune++;
    const rs = respawn.get(id);
    const f = [c("CreatureType") || "", c("MechanicImmuneMask") || "", c("SchoolImmuneMask") || "", rs ? rs[0] : "", rs && rs[1] !== rs[0] ? rs[1] : "", spells.join(",")];
    while (f.length && f[f.length - 1] === "") f.pop();
    if (f.length) lines.push(`MD[${id}]=${luaString(f.join(";"))}`);
  }
  for (const s of [...used].sort((a, b) => a - b)) lines.push(`MS[${s}]=${luaString(spellNames.get(s))}`);
  writeData("MobDetails", lines.join("\n") + "\n");
  mobStats = { mobDetails: lines.length - 1 - used.size, mobsWithSpells: withSpells, mobsWithImmunities: withImmune, mobSpells: used.size, mobsWithRespawn: respawn.size };
}
let subzoneStats = {};
{
  // Subzones: S[areaId]={name, uiMap, "x1,y1,x2,y2;..." | nil, targetArea | nil}. Areas under a zone
  // (AreaTable ParentAreaID). Outlined ones have rectangles on their zone's map, in percent: the
  // hit rects of the explored-map overlays (WorldMapOverlay on the map art, UiMapXMapArt; zone
  // maps are 1002 x 668, UiMapArtStyleLayer), so a subzone's bounds are approximate. The others
  // (inns, small spots, rooms of a dungeon) name a target: the nearest outlined subzone or the
  // dungeon above them (an area of Instances.lua); nil = the zone itself.
  const rd = (k) => { const c = parseCsv(fs.readFileSync(inputPath(k), "utf8")); return { rows: c.rows, ix: (n) => csvIndex(c.header, n) }; };
  const at = rd("areaTable"), ov = rd("worldMapOverlay"), xa = rd("uiMapXMapArt"), st = rd("uiMapArtStyleLayer");
  const layer = st.rows.find((r) => r[st.ix("UiMapArtStyleID")] === "1" && r[st.ix("LayerIndex")] === "0");
  const W = layer ? Number(layer[st.ix("LayerWidth")]) : 1002, H = layer ? Number(layer[st.ix("LayerHeight")]) : 668;
  const areas = new Map(at.rows.map((r) => [Number(r[at.ix("ID")]), { name: r[at.ix("AreaName_lang")], parent: Number(r[at.ix("ParentAreaID")]) || 0 }]));
  const artToMap = new Map(xa.rows.map((r) => [Number(r[xa.ix("UiMapArtID")]), Number(r[xa.ix("UiMapID")])]));
  const chain = (id) => { const out = []; const seen = new Set(); for (let a = id; a && !seen.has(a); a = areas.get(a)?.parent) { seen.add(a); out.push(a); } return out; };
  const rootOf = (id) => { const c = chain(id); return c[c.length - 1]; };
  const rects = new Map(); // areaId -> [[x1,y1,x2,y2], ...] on its zone's map
  for (const r of ov.rows) {
    const uiMap = artToMap.get(Number(r[ov.ix("UiMapArtID")]));
    if (!uiMap) continue;
    let x1 = Number(r[ov.ix("HitRectLeft")]), y1 = Number(r[ov.ix("HitRectTop")]), x2 = Number(r[ov.ix("HitRectRight")]), y2 = Number(r[ov.ix("HitRectBottom")]);
    if (!(x2 > x1 && y2 > y1)) {
      x1 = Number(r[ov.ix("OffsetX")]); y1 = Number(r[ov.ix("OffsetY")]);
      x2 = x1 + Number(r[ov.ix("TextureWidth")]); y2 = y1 + Number(r[ov.ix("TextureHeight")]);
    }
    const pct = (v, d) => Math.round(Math.min(100, Math.max(0, v / d * 100)) * 10) / 10;
    for (let i = 0; i < 4; i++) {
      const a = Number(r[ov.ix("AreaID_" + i)]);
      const info = a && areas.get(a);
      // only an area of the zone this map shows (Valley of Heroes is drawn on Elwynn's map, but
      // belongs to Stormwind City)
      if (!info || !info.parent || dungeons[a] || Number(areaToUiMap[rootOf(a)]) !== uiMap) continue;
      if (!rects.has(a)) rects.set(a, { uiMap, list: [] });
      rects.get(a).list.push([pct(x1, W), pct(y1, H), pct(x2, W), pct(y2, H)]);
    }
  }
  const JUNK = /unused|\btest\b|deprecated|\bzz|^\[|\(old\)|\bdnd\b|placeholder/i;
  const lines = ["local S = WoogleData.subzones"];
  let outlined = 0, aliases = 0;
  for (const [id, a] of [...areas].sort((x, y) => x[0] - y[0])) {
    if (!a.parent || dungeons[id] || !a.name || JUNK.test(a.name)) continue;
    const c = chain(id);
    const root = c[c.length - 1];
    const own = rects.get(id);
    if (own) {
      outlined++;
      lines.push(`S[${id}]=${luaRow([a.name, own.uiMap, own.list.map((q) => q.map(luaNumber).join(",")).join(";")])}`);
      continue;
    }
    // the nearest outlined subzone or dungeon above it
    let target = null, uiMap = Number(areaToUiMap[root]) || null;
    for (const p of c.slice(1)) {
      if (rects.has(p)) { target = p; uiMap = rects.get(p).uiMap; break; }
      if (dungeons[p]) { target = p; uiMap = Number(areaToUiMap[dungeons[p].parentArea]) || null; break; }
    }
    if (!uiMap && !target) continue;
    aliases++;
    lines.push(`S[${id}]=${luaRow([a.name, uiMap, null, target])}`);
  }
  writeData("Subzones", lines.join("\n") + "\n");
  subzoneStats = { subzonesOutlined: outlined, subzonesOther: aliases };
}
{
  // R[spellId]={name, skillLineId, learnAt, yellow, grey, createdItem, createdCount, "reagent:n;...", teachItem, origin}
  const lines = ["local R = WoogleData.recipes", "local P = WoogleData.professions"];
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
  const lines = ["local M = WoogleData.uiMapNames"];
  for (const r of uiMapCsv.rows) lines.push(`M[${r[iId]}]=${luaString(r[iName])}`);
  writeData("UiMaps", lines.join("\n") + "\n");
}

const meta = {
  generated: new Date().toISOString(),
  foreverBuild: FOREVER_BUILD,
  sources: ["cmangos/classic-db (GPLv3)", "Questie/QuestieDB data/Forever (GPLv3)", "wago.tools ItemSparse/Item/UiMap/Spell*/SkillLine*/AreaTable/WorldMapOverlay " + FOREVER_BUILD,
            ...(att.tag ? ["AllTheThings db/Camelot " + att.tag + " (MIT)"] : []),
            ...(woogle && woogle.submitters ? [`Woogle players' recordings (${woogle.submitters} submitter${woogle.submitters === 1 ? "" : "s"})`] : [])],
  pruning: { minChance: MIN_CHANCE, keepTop: KEEP_TOP, maxSources: Number.isFinite(MAX_SOURCES) ? MAX_SOURCES : 0, prunedPairs, longestContainerList: countedMax }, // maxSources 0 = no cap
  counts: { items: items.size, itemsWithAnySource, dropPairs, directPairs, ...poolStats, npcs: npcs.size, npcWithSpawns, npcQuestieOnly, objects: objects.size, classicOnlyItems, orphanLootItems: orphanItems.length, itemsUsedInRecipes, itemsCrafted, npcForeverNew, objectNames: objectNames.size, ...recipeStats, ...questStats, ...vendorStats, ...questieStats, itemsSoldEmitted: itemsSold, ...sourceStats, ...eventStats, ...trainerStats, ...originStats, ...subzoneStats, ...attStats, ...bossStats, ...itemSetStats, ...mobStats, npcServices: serviceStats, ...woogleStats },
};
writeData("Meta", `WoogleData.meta=${JSON.stringify(meta).replace(/"(\w+)":/g, "$1=").replace(/\[/g, "{").replace(/\]/g, "}")}\n`);

// Load order manifest: the TOC includes this XML.
const xml = ['<Ui xmlns="http://www.blizzard.com/wow/ui/">', ...files.map((f) => `  <Script file="${f}"/>`), "</Ui>", ""].join("\n");
fs.writeFileSync(path.join(DATA_DIR, "Data.xml"), xml);

fs.writeFileSync(path.join(CACHE, "build-summary.json"), JSON.stringify({ meta, orphanItems: orphanItems.slice(0, 50), disagreements }, null, 2));
console.log("disagreements between sources: " + (Object.entries(disagreements).map(([k, d]) => `${k} ${d.count}`).join(", ") || "none"));
console.log(JSON.stringify(meta.counts, null, 2));
console.log(`wrote ${files.length} data files to ${DATA_DIR} in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
