// Streams the 100+ MB CMaNGOS dump once and writes only the tables we need as JSON
// into tools/.cache/extract/<table>.json  ({ columns: [...], rows: [[...]] }).
//   node extract.mjs
import fs from "node:fs";
import path from "node:path";
import { streamDump } from "./lib/sql.mjs";
import { CACHE, cmangosSqlPath } from "./fetch.mjs";

const WANTED = new Set([
  "creature_loot_template",
  "reference_loot_template",
  "gameobject_loot_template",
  "skinning_loot_template",
  "pickpocketing_loot_template",
  "item_template",
  "creature_template",
  // what an instance needs to enter: level, key items, a quest
  "areatrigger_teleport",
  // the spells a mob casts (its template's list and its spell list)
  "creature_template_spells",
  "creature_spell_list",
  "creature",
  "creature_spawn_entry",
  "creature_zone",
  "gameobject_template",
  "gameobject",
  // recipe learn-at skill: trainer teach spell -> spell_template trigger -> recipe
  "npc_trainer",
  "npc_trainer_template",
  "spell_template",
  // quest rewards and objective counts for Classic quests
  "quest_template",
  // vendor inventories (per NPC, plus shared templates via creature_template.VendorTemplateId)
  "npc_vendor",
  "npc_vendor_template",
  "conditions", // vendor item requirements (reputation rank, quest done, world event)
  // more ways to get items: fishing by zone, contents of clams/lockboxes/sacks, disenchanting
  "fishing_loot_template",
  "item_loot_template",
  "disenchant_loot_template",
  // world events and the creatures, objects and quests that exist only while one runs
  "game_event",
  "game_event_time", // when an event first starts (its schedule repeats from there)
  "game_event_creature",
  "game_event_gameobject",
  "game_event_quest",
  // reputation per kill (mob tooltips, where to grind a faction)
  "creature_onkill_reputation",
]);

const outDir = path.join(CACHE, "extract");
fs.mkdirSync(outDir, { recursive: true });
const sql = cmangosSqlPath();
console.log("reading", sql);
const t0 = Date.now();
const rows = {};
for (const t of WANTED) rows[t] = [];
const { columns } = await streamDump(sql, WANTED, (table, row) => rows[table].push(row));
for (const t of WANTED) {
  const cols = columns[t] || [];
  if (!cols.length) { console.warn(`WARN table ${t} not found in dump`); continue; }
  // Keep only columns we use for the big tables to shrink the JSON.
  let keep = cols;
  if (t === "creature_template") keep = cols.filter((c) => /^(Entry|Name|SubName|MinLevel|MaxLevel|Rank|CreatureType|MechanicImmuneMask|SchoolImmuneMask|SpellList|LootId|PickpocketLootId|SkinningLootId|NpcFlags|Faction|VendorTemplateId|TrainerType|TrainerClass|TrainerTemplateId)$/i.test(c));
  if (t === "item_template") keep = cols.filter((c) => /^(entry|class|subclass|name|Quality|ItemLevel|RequiredLevel|InventoryType|AllowableClass|RequiredReputationFaction|RequiredReputationRank|RequiredSkill|RequiredSkillRank|spellid_[12]|BuyPrice|BuyCount|DisenchantID|Flags)$/i.test(c));
  if (t === "game_event") keep = cols.filter((c) => /^(entry|schedule_type|occurence|length|holiday|linkedTo|description)$/i.test(c));
  if (t === "spell_template") keep = cols.filter((c) => /^(Id|Effect[123]|EffectTriggerSpell[123])$/.test(c));
  if (/^npc_vendor/.test(t)) keep = cols.filter((c) => /^(entry|item|maxcount|incrtime|condition_id)$/i.test(c));
  if (t === "conditions") keep = cols.filter((c) => /^(condition_entry|type|value1|value2)$/.test(c));
  if (/^npc_trainer/.test(t)) keep = cols.filter((c) => /^(entry|spell|spellcost|reqskill|reqskillvalue|reqlevel)$/i.test(c));
  if (t === "quest_template") keep = cols.filter((c) => /^(entry|Title|RewChoiceItemId\d|RewChoiceItemCount\d|RewItemId\d|RewItemCount\d|RewOrReqMoney|RewMoneyMaxLevel|QuestLevel|RewSpell|RewSpellCast|ReqItemId\d|ReqItemCount\d|ReqCreatureOrGOId\d|ReqCreatureOrGOCount\d|SrcItemId|Type|SuggestedPlayers)$/.test(c));
  if (t === "gameobject_template") keep = cols.filter((c) => /^(entry|type|name|data0|data1)$/i.test(c));
  if (t === "creature") keep = cols.filter((c) => /^(guid|id|map|position_x|position_y|spawntimesecsmin|spawntimesecsmax)$/i.test(c));
  if (t === "gameobject") keep = cols.filter((c) => /^(guid|id|map|position_x|position_y)$/i.test(c));
  if (t === "creature_spell_list") keep = cols.filter((c) => /^(Id|Position|SpellId)$/.test(c));
  if (/_loot_template$/.test(t)) keep = cols.filter((c) => /^(entry|item|ChanceOrQuestChance|groupid|mincountOrRef|maxcount)$/i.test(c));
  const idx = keep.map((c) => cols.indexOf(c));
  const out = { columns: keep, rows: rows[t].map((r) => idx.map((i) => r[i])) };
  fs.writeFileSync(path.join(outDir, t + ".json"), JSON.stringify(out));
  console.log(`${t.padEnd(28)} ${String(out.rows.length).padStart(7)} rows  cols=${keep.join(",")}`);
}
console.log(`done in ${((Date.now() - t0) / 1000).toFixed(1)}s -> ${outDir}`);
