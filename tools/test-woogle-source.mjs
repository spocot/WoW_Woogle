// Tests woogle-source.mjs on made-up exports: one export per submitter (the newest wins), a file
// without an id counts by its name, other files are skipped, counts add up with how many back each.
//   node test-woogle-source.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "woogle-subs-"));
const out = path.join(dir, "out.json");
const failures = [];
const check = (ok, what) => { if (!ok) failures.push(what); };

const exp = (id, exported, body) => `\nWoogleExport = {\n${id ? `["id"] = "${id}",\n` : ""}["format"] = 1,\n["exported"] = ${exported},\n["version"] = "0.14.0",\n${body}\n}\n`;
// A, then A again later with more corpses (replaces the first); B; a file with no id; not an export
fs.writeFileSync(path.join(dir, "a-old.lua"), exp("aaa", 100, `["drops"] = { [448] = { ["n"] = 5, ["i"] = { [2589] = { 1, 1 } } } },`));
fs.writeFileSync(path.join(dir, "a-new.lua"), exp("aaa", 200, `["drops"] = { [448] = { ["n"] = 20, ["i"] = { [2589] = { 6, 9 } } } },
["vend"] = { [1250] = { ["full"] = true, ["i"] = { [159] = { ["p"] = 5, ["r"] = 4 } } } },
["quests"] = { [176] = { ["n"] = "Hogger", ["r"] = "c:2589:1", ["x"] = 870, ["xl"] = 11, ["s"] = { "n:448" } } },`));
fs.writeFileSync(path.join(dir, "b.lua"), exp("bbb", 150, `["drops"] = { [448] = { ["n"] = 10, ["i"] = { [2589] = { 4, 4 }, [159] = { 2, 2 } } } },
["vend"] = { [1250] = { ["full"] = true, ["i"] = { [159] = { ["p"] = 5, ["r"] = 4 }, [2589] = { ["p"] = 9, ["l"] = true } } } },
["quests"] = { [176] = { ["r"] = "c:2589:1", ["x"] = 870, ["xl"] = 12 } },
["names"] = { [999001] = { "Someone New", 5, 6 } }, ["pos"] = { [999001] = { [1429] = { { 40.5, 60.5 }, { 40.6, 60.4 }, { 70, 10 } } } },`));
fs.writeFileSync(path.join(dir, "Carol.lua"), exp(null, 50, `["drops"] = { [448] = { ["n"] = 3, ["i"] = {} } },`));
fs.writeFileSync(path.join(dir, "notes.lua"), `-- not an export\nSomethingElse = { }\n`);
fs.writeFileSync(path.join(dir, "readme.txt"), "ignored");

const printed = execFileSync(process.execPath, [path.join(here, "woogle-source.mjs"), dir, out], { encoding: "utf8" });
// the submitter list: newest first, the file used and the older one it replaces, skipped files
const lines = printed.split("\n").filter((l) => l.startsWith("  "));
check(lines.length === 3 && lines[0].includes("aaa") && lines[0].includes("a-new.lua") && lines[0].includes("replaces a-old.lua")
  && lines[2].includes("(no id)") && lines[2].includes("Carol.lua"), "submitter list: " + lines.join(" | "));
check(printed.includes("not exports, skipped: notes.lua"), "skipped files listed");
const j = JSON.parse(fs.readFileSync(out, "utf8"));
check(j.submitters === 3, `three submitters (aaa, bbb, Carol.lua): ${j.submitters}`);
const hogger = j.drops[448];
check(hogger && hogger.n === 33 && hogger.by === 3, `corpses: 20 (A's newer export) + 10 + 3 = 33 from 3: ${JSON.stringify(hogger)}`);
check(hogger.i[2589][0] === 10 && hogger.i[2589][2] === 2 && hogger.i[159][2] === 1, "item counts and how many saw each");
const v = j.vendors[1250];
check(v.by === 2 && v.full === 2 && v.i[159].by === 2 && v.i[159].paid["5@4"] === 2 && v.i[2589].limited === 1, "vendor: seen by two, limited once");
const q = j.quests[176];
check(q.by === 2 && q.name === "Hogger" && q.rewards["c:2589:1"] === 2 && q.starts["n:448"] === 1 && q.xp["870@11"] === 1 && q.xp["870@12"] === 1, "quest: two agree on the rewards");
check(j.npcs[999001]?.name === "Someone New" && j.pos[999001][1429].length === 2, "a new NPC; nearby points kept once");
check(!JSON.stringify(j).includes("aaa") && !JSON.stringify(j).includes("Carol"), "no ids or file names in the source");

fs.rmSync(dir, { recursive: true, force: true });
if (failures.length) { console.error("FAILED:\n - " + failures.join("\n - ")); process.exit(1); }
console.log("test-woogle-source: OK");
