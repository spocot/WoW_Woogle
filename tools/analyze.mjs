// Quick statistics over generated Data/Items_*.lua (dev aid).
//   node analyze.mjs [itemId ...]
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseLua } from "./lib/lua.mjs";

const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "Data");
const items = [];
for (const f of fs.readdirSync(dir).filter((f) => /^Items_/.test(f))) {
  for (const line of fs.readFileSync(path.join(dir, f), "utf8").split("\n")) {
    const m = /^I\[(\d+)\]=(\{.*\})$/.exec(line);
    if (!m) continue;
    const row = parseLua(m[2]);
    const drops = row[6] ? row[6].split(";") : [];
    items.push({ id: +m[1], name: row[0], q: row[1], n: drops.length, drops, objs: row[7] ? row[7].split(";").length : 0 });
  }
}
const chanceOf = (d) => parseFloat(d.split(":")[1]);
const withDrops = items.filter((i) => i.n);
console.log("items", items.length, "with drops", withDrops.length, "pairs", withDrops.reduce((a, i) => a + i.n, 0));
const buckets = {};
for (const i of withDrops) for (const d of i.drops) { const c = chanceOf(d); const b = c >= 10 ? ">=10" : c >= 1 ? "1-10" : c >= 0.1 ? "0.1-1" : c >= 0.01 ? "0.01-0.1" : "<0.01"; buckets[b] = (buckets[b] || 0) + 1; }
console.log("chance buckets", buckets);
withDrops.sort((a, b) => b.n - a.n);
console.log("most sources:\n  " + withDrops.slice(0, 8).map((i) => `${i.name}(${i.id}) q${i.q} n=${i.n} top=${i.drops[0]} p50=${i.drops[Math.floor(i.n / 2)]} min=${i.drops[i.n - 1]}`).join("\n  "));
const hist = {};
for (const i of withDrops) { const b = i.n <= 5 ? "1-5" : i.n <= 20 ? "6-20" : i.n <= 60 ? "21-60" : i.n <= 200 ? "61-200" : ">200"; hist[b] = (hist[b] || 0) + 1; }
console.log("sources per item", hist);
for (const th of [0.01, 0.05, 0.1, 0.2, 0.5]) { let k = 0; for (const i of withDrops) for (const d of i.drops) if (chanceOf(d) >= th) k++; console.log(`pairs with chance >= ${th}%:`, k); }
const ids = process.argv.slice(2).map(Number);
for (const id of ids.length ? ids : [2589, 5191, 12640, 4306, 14047, 13262, 2593, 3012, 7909, 818, 4296, 1121, 7975, 19019]) {
  const i = items.find((x) => x.id === id);
  console.log(id, i ? `${i.name} q${i.q} n=${i.n} objs=${i.objs} ${i.drops.slice(0, 6).join(" ")}` : "missing");
}
