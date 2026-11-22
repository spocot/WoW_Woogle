// One-off: carry saved data (settings + loot recorder) from the addon's old name to the new one.
// WoW names the saved-variables file after the addon folder, so Dropper.lua -> Woogle.lua with
// the global renamed DropperDB -> WoogleDB. Run only with the game closed (it rewrites saved
// variables on logout). Never overwrites an existing Woogle.lua; keeps Dropper.lua as a backup.
//   node migrate-from-dropper.mjs [path to _forever_ folder]
import fs from "node:fs";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
// tools -> addon folder -> AddOns -> Interface -> _forever_
const gameRoot = process.argv[2] || path.resolve(here, "..", "..", "..", "..");
const wtf = path.join(gameRoot, "WTF", "Account");

if (process.platform === "win32") {
  const tasks = execFileSync("tasklist", ["/FI", "IMAGENAME eq Wow.exe"], { encoding: "utf8" });
  if (/wow\.exe/i.test(tasks)) {
    console.error("World of Warcraft is running. Exit the game first: it rewrites saved variables when you log out.");
    process.exit(1);
  }
}
if (!fs.existsSync(wtf)) {
  console.error("No WTF/Account folder at " + wtf);
  process.exit(1);
}

let migrated = 0;
for (const account of fs.readdirSync(wtf)) {
  const dir = path.join(wtf, account, "SavedVariables");
  const oldFile = path.join(dir, "Dropper.lua");
  const newFile = path.join(dir, "Woogle.lua");
  if (!fs.existsSync(oldFile)) continue;
  if (fs.existsSync(newFile)) {
    console.log(`${account}: Woogle.lua already exists, leaving it alone`);
    continue;
  }
  const text = fs.readFileSync(oldFile, "utf8");
  if (!/^DropperDB = /m.test(text)) {
    console.log(`${account}: Dropper.lua has no DropperDB, skipped`);
    continue;
  }
  fs.writeFileSync(newFile, text.replace(/^DropperDB = /m, "WoogleDB = "));
  console.log(`${account}: wrote ${newFile} (${text.length} bytes); Dropper.lua kept as a backup`);
  migrated++;
}
console.log(migrated ? `migrated ${migrated} account(s)` : "nothing to migrate");
