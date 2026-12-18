// Builds Woogle's own data source from the exports players send in (/woogle export: each a
// Woogle_Export.lua SavedVariables file, WoogleExport = { ... }). Reads every *.lua in a folder (by
// default tools/submissions/, kept out of git), parses them as data (nothing in them is run), keeps
// one export per submitter (the anonymous id inside; the newest export wins, so a player's update
// replaces their old one; a file without an id counts as its file name), and adds them up into
// tools/woogle-source.json, which build.mjs merges with the other sources. The JSON holds counts and
// how many submitters back each fact ("by"), no ids or file names.
//   node woogle-source.mjs [folder] [out.json]
//
// woogle-source.json:
//   { format, built, submitters, versions: { "0.14.0": n },
//     drops|skin|pick|objs|fish: { [source]: { n: corpses, by, i: { [itemId]: [seen, qty, by] } } },
//     vendors: { [npcId]: { by, full: submitters who saw the whole inventory, i: { [itemId]: { by,
//       limited: by how many it was limited, stack, paid: { "copper@standing": by }, cost: { "i:..": by },
//       rep: { "factionId-rank": by } } } } },
//     quests: { [questId]: { by, name, level, zone, starts: { "n:123": by }, ends: { ... },
//       rewards: { "c:2589:1;i:159:4": by }, money: { copper: by }, xp: { "xp@playerLevel": by } } },
//     npcs: { [npcId]: { name, min, max, by } }, items: { [itemId]: { name, quality, by } },
//     pos / opos: { [id]: { [uiMap]: [[x, y], ...] } } (a few points per map, from every submitter) }
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseLua } from "./lib/lua.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const dir = path.resolve(process.argv[2] || path.join(here, "submissions"));
const OUT = path.resolve(process.argv[3] || path.join(here, "woogle-source.json"));
const MAX_POINTS = 8; // per NPC or object and map

// a Lua table parsed by parseLua: positional or [n]= keyed entries as a list, in key order
const list = (t) => (Array.isArray(t) ? t : t && typeof t === "object" ? Object.keys(t).sort((a, b) => a - b).map((k) => t[k]) : []);
const entries = (t) => (t && typeof t === "object" ? Object.entries(t) : []);
const bump = (map, key, n = 1) => { map[key] = (map[key] || 0) + n; };

// ---- read and keep one export per submitter (each file remembered, to list them at the end)
const bySubmitter = new Map(), filesOf = new Map(), notExports = [];
let files = 0, skipped = 0;
if (fs.existsSync(dir)) {
  for (const name of fs.readdirSync(dir).filter((f) => f.toLowerCase().endsWith(".lua")).sort()) {
    files++;
    const text = fs.readFileSync(path.join(dir, name), "utf8");
    const at = text.indexOf("WoogleExport = ");
    let data = null;
    try { data = at >= 0 ? parseLua(text.slice(at + "WoogleExport = ".length)) : null; } catch (e) { console.warn(`skip ${name}: ${e.message}`); }
    if (!data || data.format !== 1) { skipped++; notExports.push(name); continue; }
    const key = typeof data.id === "string" && data.id ? "id:" + data.id : "file:" + name.toLowerCase();
    (filesOf.get(key) || filesOf.set(key, []).get(key)).push({ name, exported: Number(data.exported) || 0 });
    const old = bySubmitter.get(key);
    if (old && (old.exported || 0) >= (data.exported || 0)) continue; // (an older copy of the same submitter's)
    data.__file = name;
    bySubmitter.set(key, data);
  }
}
const exports = [...bySubmitter.values()];

// ---- the submitters (printed only: no ids or file names go into the source). Each: its id (or
// "no id": counted by file name), when it exported, its Woogle version, the file used and any older
// ones it replaced, and what it holds.
const day = (t) => (t ? new Date(t * 1000).toISOString().slice(0, 16).replace("T", " ") : "?");
const size = (x) => [["drops", "mobs"], ["vend", "vendors"], ["quests", "quests"]]
  .map(([k, label]) => `${Object.keys(x[k] || {}).length} ${label}`).join(", ");
const submitterLines = [...bySubmitter].sort((a, b) => (b[1].exported || 0) - (a[1].exported || 0)).map(([key, x]) => {
  const older = (filesOf.get(key) || []).filter((f) => f.name !== x.__file).map((f) => f.name);
  return `  ${key.startsWith("id:") ? key.slice(3) : "(no id)"}  ${day(x.exported)}  v${x.version || "?"}  ${x.__file}`
    + `  (${size(x)})${older.length ? `  replaces ${older.join(", ")}` : ""}`;
});

// ---- add them up
const out = { format: 1, built: new Date().toISOString(), submitters: exports.length, versions: {} };
const KINDS = ["drops", "skin", "pick", "objs", "fish"];
for (const k of KINDS) out[k] = {};
out.vendors = {}; out.quests = {}; out.npcs = {}; out.items = {}; out.pos = {}; out.opos = {};

for (const x of exports) {
  bump(out.versions, String(x.version || "?"));
  for (const k of KINDS) {
    for (const [src, s] of entries(x[k])) {
      const n = Number(s.n) || 0;
      if (n <= 0) continue;
      const o = (out[k][src] ||= { n: 0, by: 0, i: {} });
      o.n += n; o.by++;
      for (const [item, it] of entries(s.i)) {
        const [seen, qty] = list(it).map(Number);
        const e = (o.i[item] ||= [0, 0, 0]);
        e[0] += seen || 0; e[1] += qty || 0; e[2]++;
      }
    }
  }
  for (const [npc, v] of entries(x.vend)) {
    const o = (out.vendors[npc] ||= { by: 0, full: 0, i: {} });
    o.by++;
    if (v.full) o.full++;
    for (const [item, e] of entries(v.i)) {
      const t = (o.i[item] ||= { by: 0, limited: 0, paid: {} });
      t.by++;
      if (e.l) t.limited++;
      if (Number(e.s) > 1) t.stack = Number(e.s);
      if (Number(e.p) >= 0 && e.p != null) bump(t.paid, `${Number(e.p)}@${e.r || 0}`);
      const cost = list(e.c).map((c) => { const f = list(c); return f.length >= 3 ? `${f[0]}:${f[1]}:${f[2]}` : null; }).filter(Boolean).join(",");
      if (cost) bump((t.cost ||= {}), cost);
      const q = list(e.q);
      if (q.length >= 2) bump((t.rep ||= {}), `${q[0]}-${q[1]}`);
    }
  }
  for (const [id, q] of entries(x.quests)) {
    const o = (out.quests[id] ||= { by: 0, starts: {}, ends: {}, rewards: {}, money: {}, xp: {} });
    o.by++;
    if (typeof q.n === "string" && q.n) o.name ||= q.n;
    if (Number(q.l) > 0) o.level ||= Number(q.l);
    if (Number(q.z) > 0) o.zone ||= Number(q.z);
    for (const s of list(q.s)) if (typeof s === "string") bump(o.starts, s);
    for (const s of list(q.e)) if (typeof s === "string") bump(o.ends, s);
    if (typeof q.r === "string") bump(o.rewards, q.r);
    if (Number(q.m) > 0) bump(o.money, String(Number(q.m)));
    if (Number(q.x) > 0) bump(o.xp, `${Number(q.x)}@${Number(q.xl) || 0}`);
  }
  for (const [id, n] of entries(x.names)) {
    const f = list(n);
    if (typeof f[0] !== "string") continue;
    const o = (out.npcs[id] ||= { name: f[0], min: Number(f[1]) || 0, max: Number(f[2]) || Number(f[1]) || 0, by: 0 });
    o.by++;
  }
  for (const [id, n] of entries(x.items)) {
    const f = list(n);
    if (typeof f[0] !== "string") continue;
    const o = (out.items[id] ||= { name: f[0], quality: Number(f[1]) || 1, by: 0 });
    o.by++;
  }
  for (const [store, key] of [[out.pos, "pos"], [out.opos, "opos"]]) {
    for (const [id, maps] of entries(x[key])) {
      for (const [uiMap, pts] of entries(maps)) {
        const o = ((store[id] ||= {})[uiMap] ||= []);
        for (const p of list(pts)) {
          const [px, py] = list(p).map(Number);
          if (!(px >= 0 && py >= 0) || o.length >= MAX_POINTS) continue;
          if (o.some(([ox, oy]) => Math.abs(ox - px) < 2 && Math.abs(oy - py) < 2)) continue; // (the same spot)
          o.push([px, py]);
        }
      }
    }
  }
}

for (const x of exports) delete x.__file;
fs.writeFileSync(OUT, JSON.stringify(out) + "\n");
const count = (o) => Object.keys(o).length;
console.log(`woogle source: ${files} files, ${exports.length} submitters${skipped ? `, ${skipped} not exports` : ""}: `
  + `${count(out.drops)} looted mobs, ${count(out.vendors)} vendors, ${count(out.quests)} quests, ${count(out.npcs)} new NPCs, `
  + `${count(out.items)} new items -> ${OUT}`);
if (submitterLines.length) console.log("submitters (newest first; id, exported, version, file used):\n" + submitterLines.join("\n"));
if (notExports.length) console.log("not exports, skipped: " + notExports.join(", "));
