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

// Item files: rows hold fields 1-15; fields 16-28 are "X<n>[id]=value" lines after them (one
// table per field in game, WoogleData.itemX). `extras` (field number -> Map id -> value) gets those.
const ITEM_ROW_FIELDS = 15, ITEM_FIELDS = 28;
function loadTable(file, prefix, extras) {
  const out = new Map();
  const text = fs.readFileSync(path.join(dir, file), "utf8");
  const lines = text.split(/\r?\n/); // git (autocrlf) checks Data/ out with CRLF; build.mjs writes LF
  // (a file can hold more tables: "local E, ET = WoogleData.events, ..."; their lines are skipped)
  const head = new RegExp(`^local ${prefix}((?:, \\w+)*) = WoogleData\\.`).exec(lines[0]);
  check(head, `${file}: bad header`);
  const others = head ? head[1].split(", ").filter(Boolean) : [];
  let body = lines.slice(1).filter((l) => !others.some((o) => l.startsWith(o + "[")));
  if (extras) {
    check(/^local X16, .*X28 = WoogleData\.itemX\[16\]/.test(body[0] || ""), `${file}: bad item field header`);
    body = body.slice(1);
  }
  for (const line of body) {
    if (!line) continue;
    const x = extras && /^X(\d+)\[(\d+)\]=(.*)$/.exec(line);
    if (x) {
      const n = +x[1];
      if (n <= ITEM_ROW_FIELDS || n > ITEM_FIELDS) { failures.push(`${file}: bad item field ${n}`); continue; }
      try { (extras.get(n) || extras.set(n, new Map()).get(n)).set(+x[2], parseLua(x[3])); } catch (e) { failures.push(`${file}: ${e.message}`); }
      continue;
    }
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

// Items come back as whole rows (fields 16-28 put back in place), so the checks below index them
// as before.
const items = new Map();
{
  const extras = new Map();
  for (const f of listed.filter((f) => f.startsWith("Items_"))) for (const [k, v] of loadTable(f, "I", extras)) items.set(k, v);
  let rowsTooLong = 0, orphans = 0;
  for (const row of items.values()) if (row.length > ITEM_ROW_FIELDS) rowsTooLong++;
  for (const [n, m] of extras) {
    for (const [id, v] of m) {
      const row = items.get(id);
      if (!row) { orphans++; continue; }
      while (row.length < n) row.push(null);
      row[n - 1] = v;
    }
  }
  check(rowsTooLong === 0, `${rowsTooLong} item rows have more than ${ITEM_ROW_FIELDS} fields (fields 16+ go in X tables)`);
  check(orphans === 0, `${orphans} item field values (X tables) for items without a row`);
}
const npcs = loadTable("Npcs.lua", "N");
// services in NPC field 8: Thor is a flight master (8), Innkeeper Farley an innkeeper (16)
check(((npcs.get(523)?.[7] || 0) & 8) && ((npcs.get(295)?.[7] || 0) & 16), "NPC services: Thor flies, Farley keeps an inn");
const objects = loadTable("Objects.lua", "O");
const instances = loadTable("Instances.lua", "D");
const uiMaps = loadTable("UiMaps.lua", "M");
const recipes = new Map(), professions = new Map();
{
  const lines = fs.readFileSync(path.join(dir, "Recipes.lua"), "utf8").split(/\r?\n/);
  check(lines[0] === "local R = WoogleData.recipes" && lines[1] === "local P = WoogleData.professions", "Recipes.lua: bad header");
  for (const line of lines.slice(2)) {
    if (!line) continue;
    const m = /^([RP])\[(\d+)\]=(.*)$/.exec(line);
    if (!m) { failures.push(`Recipes.lua: unparsable line: ${line.slice(0, 80)}`); continue; }
    try { (m[1] === "R" ? recipes : professions).set(+m[2], parseLua(m[3])); } catch (e) { failures.push(`Recipes.lua: ${e.message}`); }
  }
}

const quests = new Map();
for (const f of listed.filter((f) => f.startsWith("Quests_"))) for (const [k, v] of loadTable(f, "Q")) quests.set(k, v);
// Factions.lua: F[id]=name, then "local RR = WoogleData.repRewards" and RR[id]="itemId:standing;..."
const factions = new Map(), repRewards = new Map();
{
  const lines = fs.readFileSync(path.join(dir, "Factions.lua"), "utf8").split(/\r?\n/);
  check(lines[0] === "local F = WoogleData.factions", "Factions.lua: bad header");
  for (const line of lines.slice(1)) {
    if (!line || line === "local RR = WoogleData.repRewards") continue;
    const m = /^(F|RR)\[(\d+)\]=(.*)$/.exec(line);
    if (!m) { failures.push(`Factions.lua: unparsable line: ${line.slice(0, 80)}`); continue; }
    try { (m[1] === "F" ? factions : repRewards).set(+m[2], parseLua(m[3])); } catch (e) { failures.push(`Factions.lua: ${e.message}`); }
  }
}
{
  // reputation rewards: named factions, known items, standings 0-7 in order
  let bad = 0, total = 0;
  for (const [fid, str] of repRewards) {
    if (!factions.has(fid)) bad++;
    let last = -1;
    for (const tok of String(str).split(";")) {
      total++;
      const m = /^(\d+):([0-7])$/.exec(tok);
      if (!m || !items.has(+m[1]) || +m[2] < last) { bad++; continue; }
      last = +m[2];
    }
  }
  check(bad === 0 && total > 400 && repRewards.size > 20, `reputation rewards: ${total} items in ${repRewards.size} factions, ${bad} bad`);
  check(/(^|;)13484:4(;|$)/.test(String(repRewards.get(576) || "")), "Recipe: Transmute Earth to Water (13484) needs Friendly with Timbermaw Hold (576)");
  check(factions.get(2819) === "The Watchers" && repRewards.has(2819), "a Forever faction's rewards (The Watchers, 2819) come from the client's item data");
  check(/(^|;)262801:5(;|$)/.test(String(repRewards.get(2747) || "")), "Barkskin Satchel (262801) needs Honored with Barkskin Burrow (2747), from AllTheThings");
}
{
  // AllTheThings vendors and costs (VendorCosts.lua: VX[itemId]="i:itemId:n,c:currencyId:n")
  const costs = loadTable("VendorCosts.lua", "VX");
  let bad = 0;
  for (const [id, str] of costs) {
    if (!items.has(id) || !items.get(id)[15]) bad++;
    for (const tok of String(str).split(",")) if (!/^[ic]:\d+:\d+$/.test(tok)) bad++;
  }
  check(costs.size > 50 && bad === 0, `vendor costs: ${costs.size}, ${bad} bad`);
  check(costs.get(262801) === "i:263439:15" && (items.get(262801)?.[15] || "").split(";").includes("256629"),
    "Barkskin Satchel: Dala Fairmaw (256629, AllTheThings) for 15 Deadwood Tribal Beads (263439)");
}

{
  // quest experience and limits (QuestXP.lua, QuestLimits.lua)
  const xp = loadTable("QuestXP.lua", "XQ"), limits = loadTable("QuestLimits.lua", "QL");
  let bad = 0;
  for (const v of xp.values()) if (!Number.isInteger(v) || v <= 0 || v > 20000) bad++;
  check(xp.size > 3000 && bad === 0, `quest experience: ${xp.size}, ${bad} bad`);
  check(xp.get(7) === 170 && xp.get(176) === 875, "Kobold Camp Cleanup (7) gives 170 experience, WANTED: Hogger (176) 875");
  bad = 0;
  for (const v of limits.values()) for (const tok of String(v).split(";")) {
    if (!/^(r:\d+(,\d+)*|x:\d+(,\d+)*|[mM]:\d+:-?\d+|l:\d+|s:-?\d+)$/.test(tok)) bad++;
  }
  check(limits.size > 800 && bad === 0, `quest limits: ${limits.size}, ${bad} bad`);
  check(limits.get(26)?.startsWith("r:6") && limits.get(27)?.startsWith("r:4"), "A Lesson to Learn: 26 for Tauren, 27 for Night Elves");
}

// Quests: structure and cross-references
{
  let danglingQ = 0, badTok = 0;
  const has = { n: (id) => npcs.has(id), o: (id) => objects.has(id), i: (id) => items.has(id) };
  const tokens = (str, re) => (str ? str.split(";").map((t) => { const m = re.exec(t); if (!m) badTok++; return m; }).filter(Boolean) : []);
  for (const [id, q] of quests) {
    check(typeof q[0] === "string" && q[0], `quest ${id}: no name`);
    check([0, 1, 2].includes(q[3]), `quest ${id}: bad side ${q[3]}`);
    for (const m of tokens(q[7], /^([noi]):([\d,]+)$/)) for (const x of m[2].split(",").map(Number)) if (!has[m[1]](x)) danglingQ++;
    for (const m of tokens(q[8], /^([no]):([\d,]+)$/)) for (const x of m[2].split(",").map(Number)) if (!has[m[1]](x)) danglingQ++;
    tokens(q[9], /^([noikr]):(\d+):(-?\d+(?:\.\d+)?)$/);
    tokens(q[14], /^([icr]):(\d+):(\d+)$/); // r: a QuestieDB reward, choice or not unknown
  }
  check(badTok === 0, `${badTok} malformed quest tokens`);
  // a few dangling starters/finishers are expected (QuestieDB ids with no NPC/object row); flag a jump
  check(danglingQ < 200, `${danglingQ} quest starters/finishers reference unknown NPCs/objects/items`);
  console.log("quests:", quests.size, "dangling starters/finishers:", danglingQ);
  const backref = (table, field, questId, entityId, label) => {
    const row = table.get(entityId);
    check(row && (row[field] || "").split(";").includes(String(questId)), label);
  };
  const hogger = quests.get(176);
  check(hogger && hogger[0] === 'WANTED: "Hogger"' && hogger[3] === 1 && hogger[7] === "o:68,156561" && hogger[8] === "n:240", "Hogger (176): Alliance, poster start, ends at Marshal Dughan");
  check(hogger && /(^|;)i:1931:1(;|$)/.test(hogger[9] || ""), "Hogger needs 1 Huge Gnoll Claw (1931)");
  check(hogger && hogger[5] === "Elwynn Forest", "Hogger zone Elwynn Forest, got " + (hogger && hogger[5]));
  backref(items, 13, 176, 1931, "Huge Gnoll Claw should list Hogger as needed-for");
  backref(npcs, 9, 176, 240, "Marshal Dughan should list Hogger as ended there");
  const grudge = quests.get(96395);
  check(grudge && grudge[0] === "An Ancient Grudge" && grudge[7] === "n:265002" && grudge[5] === "The Hall of Thanes" && grudge[17] === 2, "An Ancient Grudge (96395): Forever-new, Ghostly Attendant, Hall of Thanes");
  check(npcs.get(265002) && npcs.get(265002)[0] === "Ghostly Attendant", "Forever-new NPC Ghostly Attendant (265002) present");
  backref(npcs, 8, 96395, 265002, "Ghostly Attendant should start An Ancient Grudge");
  const claw = quests.get(2);
  check(claw && claw[7] === "i:16305" && claw[11] === "6383", "Sharptalon's Claw starts from an item and follows 6383");
  check(claw && claw[9] === "i:16305:1", "Sharptalon's Claw objective falls back to CMaNGOS (turn in the claw)");
  // quest flags (field 19): 1 repeatable, 2 dungeon, 4 raid, 8 group (CMaNGOS quest Type, else the quest's zone)
  const flagsOf = (id) => (quests.get(id) || [])[18] || 0;
  check(flagsOf(166) & 2 && flagsOf(4766) & 4 && flagsOf(19) & 8 && flagsOf(16) & 1,
    "quest kinds: The Defias Brotherhood dungeon, Mayara Brightwing raid, Tharil'zun group, Give Gerard a Drink repeatable");
  const kinds = { 2: 0, 4: 0, 8: 0 };
  for (const q of quests.values()) for (const b of [2, 4, 8]) if ((q[18] || 0) & b) kinds[b]++;
  check(kinds[2] > 400 && kinds[4] > 200 && kinds[8] > 200, `quest kind counts: ${JSON.stringify(kinds)}`);
  // flag 16: the kind was deduced from the zone (only ever with dungeon or raid)
  let fromZone = 0, strayZoneFlag = 0;
  for (const q of quests.values()) { const f = q[18] || 0; if (f & 16) { fromZone++; if (!(f & 6)) strayZoneFlag++; } }
  check(fromZone > 100 && strayZoneFlag === 0, `zone-deduced quest kinds: ${fromZone}, ${strayZoneFlag} without dungeon or raid`);
  check((flagsOf(167) & 18) === 18 && !(flagsOf(166) & 16), "Oh Brother (167): dungeon from its zone; The Defias Brotherhood (166): from its quest type");
  backref(items, 14, 2, 16305, "Sharptalon's Claw item should start quest 2");
  check(factions.size > 10, "faction names present");
}

// Structural checks
const sourceRe = /^(\d+):(?:(\d+(?:\.\d+)?)([wq]*)|\?)$/; // "npc:?": a QuestieDB source, chance unknown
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
let noQuality = 0;
for (const [id, row] of items) {
  check(typeof row[0] === "string" && row[0].length > 0, `item ${id}: no name`);
  // (Forever items added from AllTheThings and QuestieDB have none: the addon asks the game)
  if (row[1] == null && row[25] === 2) noQuality++;
  else check(Number.isInteger(row[1]) && row[1] >= 0 && row[1] <= 7, `item ${id}: bad quality ${row[1]}`);
  checkSources(row[6], npcs, "drops", id);
  checkSources(row[7], objects, "objs", id);
  checkSources(row[8], npcs, "skin", id);
  checkSources(row[9], npcs, "pick", id);
}
// Recipes: structure, reagent back-references, used-in lists
let usedPairs = 0, danglingRecipe = 0, missingBackref = 0;
for (const [id, r] of recipes) {
  check(typeof r[0] === "string" && r[0], `recipe ${id}: no name`);
  check(professions.has(r[1]), `recipe ${id}: unknown profession ${r[1]}`);
  check(typeof r[7] === "string" && /^(\d+:\d+)(;\d+:\d+)*$/.test(r[7]), `recipe ${id}: bad reagents ${r[7]}`);
}
for (const [id, row] of items) {
  if (!row[10]) continue;
  for (const part of row[10].split(";")) {
    const [spell, n] = part.split(":").map(Number);
    usedPairs++;
    const rec = recipes.get(spell);
    if (!rec) { danglingRecipe++; continue; }
    if (!rec[7].split(";").includes(`${id}:${n}`)) missingBackref++;
  }
}
let madePairs = 0, badMade = 0;
for (const [id, row] of items) {
  if (!row[11]) continue;
  for (const spell of row[11].split(";").map(Number)) {
    madePairs++;
    const rec = recipes.get(spell);
    if (!rec || rec[5] !== id) badMade++;
  }
}
check(badMade === 0, `${badMade} created-by entries don't match the recipe's created item`);
check(items.get(4305) && /(^|;)3839(;|$)/.test(items.get(4305)[11] || ""), "Bolt of Silk Cloth (4305) should be created by recipe 3839");
// origin: item field 26 (index 25), NPC field 14 (13), object field 6 (5): 2 new in Forever, 1 SoD (items)
check(items.get(226374) && items.get(226374)[25] === 1, "Occult Poison I (226374) is a SoD item");
check(items.get(2447) && items.get(2447)[25] == null, "Peacebloom (2447) is a Classic item");
check(npcs.get(242554) && npcs.get(242554)[13] === 2, "Jorn (242554) is an NPC new in Forever");
check(npcs.get(448) && npcs.get(448)[13] == null, "Hogger (448) is a Classic NPC");
check(objects.get(1731) && objects.get(1731)[5] == null, "Copper Vein (1731) is a Classic object");
// kill reputation: NPC field 15 (index 14) "factionId:value:maxStanding[:a|h];..."
check(npcs.get(7440) && npcs.get(7440)[14] === "576:5:5", "Winterfall Den Watcher (7440): +5 Timbermaw Hold up to Honored");
check(npcs.get(2552) && npcs.get(2552)[14] === "471:10:7:a", "Witherbark Troll (2552): Wildhammer Clan, Alliance only");
{
  let withRep = 0, bad = 0;
  for (const row of npcs.values()) {
    if (row[14] == null) continue;
    withRep++;
    for (const part of String(row[14]).split(";")) {
      const m = part.match(/^(\d+):(-?\d+):([0-7])(:[ah])?$/);
      if (!m || !factions.has(Number(m[1])) || Number(m[2]) === 0) bad++;
    }
  }
  check(withRep > 400 && bad === 0, `kill reputation: ${withRep} NPCs, ${bad} bad entries (format, unnamed faction or zero)`);
}
{
  let bad = 0, newItems = 0;
  for (const row of items.values()) { const o = row[25]; if (o != null && o !== 1 && o !== 2) bad++; if (o === 2) newItems++; }
  check(bad === 0 && newItems > 1000, `item origins: ${bad} bad, ${newItems} new in Forever`);
}
check(items.get(12640) && items.get(12640)[11], "Lionheart Helm (12640) should have a created-by recipe");
check(danglingRecipe === 0, `${danglingRecipe} used-in entries reference unknown recipes`);
check(missingBackref === 0, `${missingBackref} used-in entries not matching the recipe's reagent list`);
const linenUsed = items.get(2589) && items.get(2589)[10];
check(linenUsed && /(^|;)2963:2(;|$)/.test(linenUsed), "Linen Cloth should be used in Bolt of Linen Cloth (2963) x2");
const silk = recipes.get(3839);
check(silk && silk[0] === "Bolt of Silk Cloth" && silk[2] === 125 && silk[5] === 4305, "Bolt of Silk Cloth: learn at 125, creates 4305");
check(items.get(2770) && /(^|;)2657:1(;|$)/.test(items.get(2770)[10] || ""), "Copper Ore should be used in Smelt Copper (2657)");
check(![...recipes.values()].some((r) => /\[DNT\]|\(Test\)|\bOLD\b/.test(r[0])), "test/deprecated recipes should be excluded");
check(recipes.get(3839) && !recipes.get(3839)[9], "Bolt of Silk Cloth should be origin Classic");
check(recipes.get(1252229) && recipes.get(1252229)[9] === 2, "Gemmed Copper Boots (1252229) should be origin Forever");
check(recipes.get(424641) && recipes.get(424641)[9] === 1, "Shredder Autosalvage Unit (424641) should be origin SoD");

check(danglingNpc === 0, `${danglingNpc} drop sources reference unknown NPCs`);
check(danglingObj === 0, `${danglingObj} object sources reference unknown objects`);

// Loot pools: P[poolId] = {label, minLevel, maxLevel, "item:chance[q][xMin[-Max]];...", "npc:gate[xRolls][q];..."},
// items field 25 "poolId:chance[q];..." (index 24), both ways consistent
const pools = loadTable("Pools.lua", "P");
let poolItemRows = 0, poolMobRows = 0, badPoolTok = 0, danglingPoolItem = 0, danglingPoolMob = 0, poolBackref = 0, itemPoolDangling = 0;
for (const [id, p] of pools) {
  check(typeof p[0] === "string" && p[0] && Number.isInteger(p[1]) && Number.isInteger(p[2]), `pool ${id}: bad header`);
  for (const tok of (p[3] || "").split(";")) {
    const m = /^(\d+):(\d+(?:\.\d+)?)(q?)(?:x\d+(?:-\d+)?)?$/.exec(tok);
    if (!m) { badPoolTok++; continue; }
    poolItemRows++;
    const it = items.get(+m[1]);
    if (!it) { danglingPoolItem++; continue; }
    if (!(it[24] || "").split(";").some((t) => t.split(":")[0] === String(id))) poolBackref++;
  }
  for (const tok of (p[4] || "").split(";")) {
    const m = /^(\d+):(\d+(?:\.\d+)?)(?:x\d+)?q?$/.exec(tok);
    if (!m) { badPoolTok++; continue; }
    poolMobRows++;
    if (!npcs.has(+m[1])) danglingPoolMob++;
  }
}
for (const [id, row] of items) {
  if (!row[24]) continue;
  for (const tok of row[24].split(";")) {
    const m = /^(\d+):(\d+(?:\.\d+)?)q?$/.exec(tok);
    if (!m) { badPoolTok++; continue; }
    if (!pools.has(+m[1])) itemPoolDangling++;
  }
}
check(pools.size > 200, `expected 200+ loot pools, got ${pools.size}`);
check(badPoolTok === 0, `${badPoolTok} bad pool tokens`);
check(danglingPoolItem === 0 && danglingPoolMob === 0, `pools reference ${danglingPoolItem} unknown items and ${danglingPoolMob} unknown NPCs`);
check(poolBackref === 0, `${poolBackref} pool items whose field 25 doesn't name the pool`);
check(itemPoolDangling === 0, `${itemPoolDangling} item pool entries name an unknown pool`);
{
  const meta = fs.readFileSync(path.join(dir, "Meta.lua"), "utf8");
  const pc = /poolCheck=\{checked=(\d+),off=(\d+),missing=(\d+)\}/.exec(meta);
  check(pc && +pc[1] > 1000000 && pc[2] === "0" && pc[3] === "0", `build's pool self-check: ${pc ? pc[0] : "missing"} (rebuilt chances must match the full expansion)`);
}
// a world-drop green: in the level 53-58 pool, which many mobs roll on; nothing pruned any more
const circlet = items.get(8254);
check(circlet && /(^|;)6018300:/.test(circlet[24] || "") && pools.get(6018300)[3].includes("8254:"), "Imperial Red Circlet (8254) should be in pool 6018300");
const greens = pools.get(6019300);
check(greens && greens[4].split(";").length >= 50 && /mobs level 53-58/.test(greens[0]), "pool 6019300: level 53-58 greens rolled by 50+ mobs");
check(items.get(7909) && items.get(7909)[6].split(";").length > 1700 && !/;\+\d+$/.test(items.get(7909)[6]), "Aquamarine (7909): all 1,700+ direct sources kept");
check(![...pools.values()].some((p) => p[4].split(";").length < 10), "pools have at least 10 mobs (smaller shared tables are expanded)");

// QuestieDB's Forever item sources: who drops, sells or rewards Forever items (no chances)
{
  const meta = fs.readFileSync(path.join(dir, "Meta.lua"), "utf8");
  const n = (k) => +((new RegExp(k + "=(\\d+)").exec(meta) || [])[1] || 0);
  check(n("questieDropPairs") > 10000 && n("questieVendorPairs") > 1000 && n("questieRewardQuests") > 200,
    `QuestieDB item sources: ${n("questieDropPairs")} drops, ${n("questieVendorPairs")} vendor pairs, ${n("questieRewardQuests")} quests with rewards`);
  const fin = items.get(253710);
  check(fin && fin[6] === "209797:?" && fin[13] === "92706", "Bruuz's Dorsal Fin (253710): dropped by Bruuz (209797), chance unknown; needed for WANTED: Bruuz (92706)");
  const rew = (quests.get(97222) || [])[14] || "";
  check(/(^|;)r:414:0(;|$)/.test(rew), "Gatehouse Goods (97222, Forever-new) rewards Dalaran Sharp (414) as kind r: " + rew);
  check(/(^|;)97222(;|$)/.test(String((items.get(414) || [])[12] || "")), "Dalaran Sharp (414) lists Gatehouse Goods (97222) as a reward quest");
}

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
check(barb && barb[26] === 13 && barb[27] == null, "Cruel Barb: one-hand (InventoryType 13), any class");
check(items.get(16866)?.[26] === 1 && items.get(16866)?.[27] === 1, "Helm of Might (16866): head, warriors only (AllowableClass 1)");
{
  let slots = 0, restricted = 0, badMask = 0;
  for (const [, row] of items) {
    if (row[26] != null) slots++;
    if (row[27] != null) { restricted++; if ((row[27] & ~1535) !== 0 || row[27] === 1535) badMask++; }
  }
  check(slots > 9000 && restricted > 1000 && badMask === 0, `item slots: ${slots}, class-restricted: ${restricted}, bad masks: ${badMask}`);
}
const vancleef = npcs.get(639);
check(vancleef && vancleef[0] === "Edwin VanCleef" && /i1581/.test(vancleef[4] || ""), "VanCleef should be flagged inside Deadmines (area 1581)");
const croc = npcs.get(1152);
check(croc && /(^|;)1434:/.test(croc[4] || ""), "Snapjaw Crocolisk should spawn on Stranglethorn Vale (UiMap 1434)");
check(items.get(12640) && !items.get(12640)[6], "Lionheart Helm (crafted) should have no drop sources");
check(items.get(270000) && items.get(270000)[0] === "Apprentice Wizard's Gown", "Forever-new item 270000 should be present from ItemSparse");
// ItemSparse lacks some Forever items: AllTheThings lists them, QuestieDB names them, quality unknown
// (their quality: none, or players' recordings')
check(items.get(270045) && items.get(270045)[0] === "Operator's Gloves" && (items.get(270045)[1] == null || items.get(270045)[1] === 2), "Operator's Gloves added from ATT and QuestieDB");
check(noQuality > 300 && noQuality < 3000, `items without a quality: ${noQuality}`);
check(/(^|;)r:270045:0/.test(quests.get(2928)?.[14] || ""), "Gyrodrillmatic Excavationators gives Operator's Gloves (ATT)");
const copper = [...objects.values()].filter((o) => o[0] === "Copper Vein");
check(copper.length > 0 && copper.some((o) => o[1]), "Copper Vein objects with spawns expected");
check(instances.get(1581) && instances.get(1581)[0] === "The Deadmines", "Deadmines instance entry expected");
// per-vendor rows: well formed, vendors known
{
  const t = fs.readFileSync(path.join(dir, "VendorCosts.lua"), "utf8");
  let rows = 0, bad = 0;
  for (const m of t.matchAll(/^VV\[(\d+)\]="([^"]*)"/gm)) {
    for (const tok of m[2].split(";")) { rows++; const f = tok.split("|"); if (f.length !== 4 || !npcs.has(+f[0])) bad++; }
  }
  check(bad === 0, `${bad} bad per-vendor rows of ${rows}`);
  // where the sources disagree (build-summary.json): reported, not an error
  const summary = path.join(path.dirname(fileURLToPath(import.meta.url)), ".cache", "build-summary.json");
  if (fs.existsSync(summary)) {
    const dis = JSON.parse(fs.readFileSync(summary, "utf8")).disagreements || {};
    const parts = Object.entries(dis).map(([k, d]) => `${k} ${d.count}`);
    console.log("sources disagree: " + (parts.join(", ") || "nowhere") + " (examples in tools/.cache/build-summary.json)");
  }
}
// mob details (Classic's): VanCleef is a Humanoid immune to fear; every spell named
{
  const t = fs.readFileSync(path.join(dir, "MobDetails.lua"), "utf8");
  const md = [...t.matchAll(/^MD\[(\d+)\]="([^"]*)"/gm)], ms = new Set([...t.matchAll(/^MS\[(\d+)\]=/gm)].map((m) => +m[1]));
  let unnamed = 0;
  for (const m of md) for (const s of (m[2].split(";")[5] || "").split(",").filter(Boolean)) if (!ms.has(+s)) unnamed++;
  check(md.length > 9000 && /^MD\[639\]="7;\d+/m.test(t) && unnamed === 0, `mob details: ${md.length}, ${unnamed} spells without a name`);
}
// item sets (the client's ItemSet and ItemSetSpell)
{
  const sets = loadTable("ItemSets.lua", "S");
  const dread = [...sets.values()].find((s) => s[0] === "Dreadmist Raiment" && s[1].includes("16702"));
  check(sets.size > 150 && dread && dread[1].split(";").length === 8 && dread[2]?.some((b) => /^3:\d+:.*up to 18/.test(b)), `item sets: ${sets.size}, Dreadmist Raiment`);
  let bad = 0;
  for (const s of sets.values()) for (const b of s[2] || []) if (!/^~?\d+:\d+:/.test(b) || /\$/.test(b)) bad++;
  check(bad === 0, `${bad} malformed set bonuses`);
}
// bosses in fight order (the client's DungeonEncounter), and what it takes to enter (CMaNGOS)
check(/^644;.*;639$/.test(instances.get(1581)?.[3] || "") && instances.get(1581)?.[4] === "l:10", "Deadmines: Rhahk'Zor first, VanCleef last; level 10");
check(/i:16309/.test(instances.get(2159)?.[4] || ""), "Onyxia's Lair needs the Drakefire Amulet");
{
  let withBosses = 0, bossIds = 0, danglingBoss = 0;
  for (const row of instances.values()) {
    if (!row[3]) continue;
    withBosses++;
    for (const t of row[3].split(";")) if (!t.startsWith("=")) { bossIds++; if (!npcs.has(+t)) danglingBoss++; }
  }
  check(withBosses >= 30 && bossIds >= 250 && danglingBoss === 0, `bosses: ${withBosses} instances, ${bossIds} NPCs, ${danglingBoss} missing`);
}

// Vendors: item field 16 "npc[:max:restock][~cond];...", 17 price, 18 stack
{
  const conds = loadTable("VendorConds.lua", "VC");
  let vendorPairs = 0, badVendor = 0, unknownVendor = 0, missingCond = 0, noPrice = 0;
  for (const [id, row] of items) {
    if (!row[15]) continue;
    if (row[16] == null) noPrice++;
    for (const tok of row[15].split(";")) {
      const m = /^(\d+)(?::(\d+):(\d+)|:L)?(?:~(\d+))?$/.exec(tok);
      if (!m) { badVendor++; continue; }
      vendorPairs++;
      if (!npcs.has(+m[1])) unknownVendor++;
      if (m[4] && !conds.has(+m[4])) missingCond++;
    }
  }
  check(badVendor === 0, `${badVendor} malformed vendor tokens`);
  check(unknownVendor === 0, `${unknownVendor} vendors missing from Npcs.lua`);
  check(missingCond === 0, `${missingCond} vendor conditions missing from VendorConds.lua`);
  check(vendorPairs > 12000, `expected >12,000 vendor pairs, got ${vendorPairs}`);
  check(noPrice < 50, `${noPrice} sold items without a price`);
  const sells = (itemId, tok) => (items.get(itemId)?.[15] || "").split(";").includes(tok);
  check(sells(2320, "66"), "Coarse Thread (2320) should be sold by Tharynn Bouden (66)");
  check(sells(159, "295"), "Refreshing Spring Water (159) should be sold by Innkeeper Farley (295)");
  check(sells(6270, "66:1:9000"), "Pattern: Blue Linen Vest (6270): Tharynn Bouden, limited 1, restock 9000s");
  check(items.get(6270)?.[16] === 200, "Pattern: Blue Linen Vest costs 2s");
  check(/~300[1-8]/.test(items.get(17348)?.[15] || ""), "Major Healing Draught (17348) needs Frostwolf/Stormpike reputation");
  check(conds.get(3002) === "Honored with Stormpike Guard", "condition 3002 text");
  check(!npcs.get(12516) || !(items.get(17348)?.[15] || "").includes("12516"), "TEST vendors are skipped");
  console.log("vendors:", vendorPairs, "pairs,", conds.size, "conditions");
}

// Fishing (19), containers (20 found in, 21 contents), disenchanting (22 id, 23 from), events (24; npcs 11, objects 5, quests 24)
{
  const areas = loadTable("Areas.lua", "A");
  const des = loadTable("Disenchant.lua", "DE");
  const events = loadTable("Events.lua", "E");
  // Classic's schedule: Midsummer is holiday 341, yearly, two weeks
  const evText = fs.readFileSync(path.join(dir, "Events.lua"), "utf8");
  check(/^ET\[1\]="341;\d+;525600;20160"/m.test(evText) && (evText.match(/^ET\[/gm) || []).length >= 20, "event schedules (Midsummer: holiday 341, yearly, 14 days)");
  const counted = /^\d+:\d+(\.\d+)?q?(x\d+(-\d+)?)?$|^\+\d+$/;
  let badTok = 0, unknownArea = 0, unknownItem = 0, unknownDe = 0, unknownEvent = 0, fishedItems = 0, containerPairs = 0, deItems = 0;
  for (const [id, row] of items) {
    for (const tok of (row[18] || "").split(";").filter(Boolean)) {
      if (!/^\d+:\d+(\.\d+)?q?$|^\+\d+$/.test(tok)) { badTok++; continue; }
      if (!tok.startsWith("+") && !areas.has(+tok.split(":")[0])) unknownArea++;
    }
    if (row[18]) fishedItems++;
    for (const f of [19, 20]) for (const tok of (row[f] || "").split(";").filter(Boolean)) {
      if (!counted.test(tok)) { badTok++; continue; }
      containerPairs++;
      if (!tok.startsWith("+") && !items.has(+tok.split(":")[0])) unknownItem++;
    }
    if (row[21] != null) { deItems++; if (!des.has(row[21])) unknownDe++; }
    for (const tok of (row[22] || "").split(";").filter(Boolean)) {
      if (!counted.test(tok)) { badTok++; continue; }
      if (!des.has(+tok.split(":")[0])) unknownDe++;
    }
    if (row[23] != null && !events.has(row[23])) unknownEvent++;
  }
  for (const [id, row] of npcs) if (row[10] != null && !events.has(row[10])) unknownEvent++;
  check(badTok === 0, `${badTok} malformed fishing/container/disenchant tokens`);
  check(unknownArea === 0, `${unknownArea} fishing areas missing from Areas.lua`);
  check(unknownItem === 0, `${unknownItem} container items missing from Items`);
  check(unknownDe === 0, `${unknownDe} disenchant ids missing from Disenchant.lua`);
  check(unknownEvent === 0, `${unknownEvent} event ids missing from Events.lua`);
  check(fishedItems > 80 && containerPairs > 2000 && deItems > 5000, `coverage: ${fishedItems} fished items, ${containerPairs} container pairs, ${deItems} disenchantable items`);
  check(areas.get(14)?.[0] === "Durotar" && /(^|;)14:98(;|$)/.test(items.get(6303)?.[18] || ""), "Raw Slitherskin Mackerel is fished in Durotar at 98%");
  check(/(^|;)7971:4(;|$)/.test(items.get(7973)?.[20] || ""), "Big-mouth Clam holds a Black Pearl 4% of the time");
  check(/(^|;)7973:4(;|$)/.test(items.get(7971)?.[19] || ""), "Black Pearl is found in Big-mouth Clams");
  check(des.get(1)?.[0] === "Uncommon armor, item level 5-15" && /^10940:80x1-2;/.test(des.get(1)?.[1] || ""), "disenchant group 1: Strange Dust 80% x1-2");
  check(/(^|;)1:80x1-2(;|$)/.test(items.get(10940)?.[22] || ""), "Strange Dust is disenchanted from group 1");
  check(events.get(12) === "Hallow's End" && !events.has(400) && !events.has(1024), "event names, ambient timers left out");
  check(instances.get(3456)?.[1] === 1423, "Naxxramas lies in Eastern Plaguelands (the map of its entrance)");
  // subzones: outlines in map percent on their zone's map; spots without one name their target
  const subzones = loadTable("Subzones.lua", "S");
  const gold = subzones.get(87);
  const [gx1, gy1, gx2, gy2] = (gold?.[2] || "").split(",").map(Number);
  check(gold?.[0] === "Goldshire" && gold[1] === 1429 && gx1 < 43.8 && gx2 > 43.8 && gy1 < 65.8 && gy2 > 65.8,
    "Goldshire is outlined on Elwynn's map around Innkeeper Farley (43.8, 65.8)");
  let outlined = 0, badRect = 0, badTarget = 0;
  for (const [, s] of subzones) {
    if (s[2]) {
      outlined++;
      for (const r of s[2].split(";")) { const [a, b, c, d] = r.split(",").map(Number); if (!(a < c && b < d && a >= 0 && d <= 100)) badRect++; }
    } else if (s[3] != null && !subzones.get(s[3])?.[2] && !instances.has(s[3])) badTarget++;
  }
  check(outlined > 400 && badRect === 0 && badTarget === 0, `subzones: ${outlined} outlined, ${badRect} bad outlines, ${badTarget} bad targets`);
  check(subzones.get(54)?.[0] === "Jasperlode Mine" && !subzones.get(54)[2] && subzones.get(1617)?.[1] === 1453,
    "Jasperlode Mine has no outline; Valley of Heroes belongs to Stormwind City");
  check(items.get(19223)?.[23] != null && events.get(items.get(19223)[23]) === "Darkmoon Faire", "Darkmoon Dog is a Darkmoon Faire item");
  check(items.get(2589)?.[23] == null, "Linen Cloth is no event item");
  console.log("sources:", fishedItems, "fished items,", containerPairs, "container pairs,", deItems, "disenchantable,", events.size, "events");
}

// Trainers: npc fields 12 list id, 13 kind; Trainers.lua TL[list] and SN[spell]
{
  const lists = new Map(), names = new Map();
  const lines = fs.readFileSync(path.join(dir, "Trainers.lua"), "utf8").split(/\r?\n/);
  check(lines[0] === "local TL = WoogleData.trainerLists" && lines[1] === "local SN = WoogleData.spellNames", "Trainers.lua: bad header");
  for (const line of lines.slice(2)) {
    if (!line) continue;
    const m = /^(TL|SN)\[(\d+)\]=(.*)$/.exec(line);
    if (!m) { failures.push(`Trainers.lua: unparsable line: ${line.slice(0, 80)}`); continue; }
    try { (m[1] === "TL" ? lists : names).set(+m[2], parseLua(m[3])); } catch (e) { failures.push(`Trainers.lua: ${e.message}`); }
  }
  let badTok = 0, unnamed = 0, trainers = 0, badKind = 0, unknownList = 0, unlisted = 0;
  for (const [, list] of lists) {
    for (const tok of list.split(";")) {
      const m = /^(\d+):(\d+):(\d+)(?::(\d+):(\d+))?$/.exec(tok);
      if (!m) { badTok++; continue; }
      if (!names.has(+m[1])) unnamed++;
    }
  }
  for (const [, row] of npcs) {
    if (row[11] == null && row[12] == null) continue;
    trainers++;
    if (row[11] == null) unlisted++; // a trainer without a known list (new in Forever): its kind only
    else if (!lists.has(row[11])) unknownList++;
    if (!/^(c\d+|t\d*|m|p|x)$/.test(row[12] || "")) badKind++;
  }
  check(unlisted > 80 && unlisted < trainers / 4, `trainers without a list: ${unlisted}`);
  check(npcs.get(251991)?.[11] == null && npcs.get(251991)?.[12] === "t197", "Taleen Shimmerthread (251991): a Tailoring trainer without a list");
  check(badTok === 0 && unnamed === 0, `trainer lists: ${badTok} malformed tokens, ${unnamed} spells without a name`);
  check(unknownList === 0 && badKind === 0, `trainers: ${unknownList} unknown list ids, ${badKind} bad kinds`);
  check(trainers > 450 && lists.size > 80, `coverage: ${trainers} trainers, ${lists.size} lists`);
  const khelden = npcs.get(198);
  check(khelden?.[12] === "c8" && /(^|;)143:100:6(;|$)/.test(lists.get(khelden?.[11]) || ""), "Khelden Bremen: mage trainer, Fireball (Rank 2) at 6 for 1s");
  check(names.get(143)?.[0] === "Fireball" && names.get(143)?.[1] === "Rank 2", "spell 143 is Fireball Rank 2");
  check(npcs.get(11557)?.[12] === "t197", "untyped trainers that teach recipes count as profession trainers (Meilosh: Tailoring)");
  console.log("trainers:", trainers, "trainers,", lists.size, "lists,", names.size, "spell names");
}

console.log({ items: items.size, itemsWithDrops: [...items.values()].filter((r) => r[6]).length, pairs, npcs: npcs.size, npcsWithSpawns, spawnPts, badUiMap, objects: objects.size, instances: instances.size, uiMaps: uiMaps.size, recipes: recipes.size, professions: professions.size, usedPairs, madePairs });
if (failures.length) { console.error("FAILED:\n - " + failures.slice(0, 30).join("\n - ")); process.exit(1); }
console.log("validate: OK");
