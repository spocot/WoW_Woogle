// Builds the CurseForge release zip: dist/Woogle-<version>.zip holding a Woogle/ folder with the
// TOC, the addon code and data, LICENSE and CREDITS.md (no tools/, docs or pipeline cache), and the
// Woogle_Export/ companion addon beside it (its own folder, as .pkgmeta's move-folders does).
//   node package.mjs
// The zip is written here (deflate, forward-slash names): Windows PowerShell 5.1's zip writers
// store backslashes, which other unzip tools treat as part of the file name.
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const toc = fs.readFileSync(path.join(root, "Woogle.toc"), "utf8");
const version = (toc.match(/^## Version:\s*(\S+)/m) || [])[1];
if (!version) throw new Error("Woogle.toc has no ## Version line");

const INCLUDE = ["Woogle.toc", "LICENSE", "CREDITS.md", "Core", "Data", "Recorder", "UI", "media"];

// Every file the TOC loads (directly or through Data.xml) must be in the package.
const tocFiles = toc.split(/\r?\n/).filter((l) => l.trim() && !l.startsWith("#")).map((l) => l.trim().replace(/\\/g, "/"));
for (const f of tocFiles) {
  if (!fs.existsSync(path.join(root, f))) throw new Error(`TOC lists missing file ${f}`);
  if (!INCLUDE.includes(f.split("/")[0])) throw new Error(`TOC file ${f} is outside the packaged folders`);
}
// The addon's own icon (## IconTexture: Interface\AddOns\Woogle\...) must be in the package too.
const icon = (toc.match(/^## IconTexture:\s*Interface[\\/]AddOns[\\/]Woogle[\\/](\S+)/m) || [])[1];
if (icon) {
  const rel = icon.replace(/\\/g, "/");
  if (![".tga", ".blp"].some((ext) => fs.existsSync(path.join(root, rel + ext)))) throw new Error(`IconTexture ${rel} has no .tga/.blp file`);
  if (!INCLUDE.includes(rel.split("/")[0])) throw new Error(`IconTexture ${rel} is outside the packaged folders`);
}
const dataXml = fs.readFileSync(path.join(root, "Data", "Data.xml"), "utf8");
for (const m of dataXml.matchAll(/<Script file="([^"]+)"\/>/g)) {
  if (!fs.existsSync(path.join(root, "Data", m[1]))) throw new Error(`Data.xml lists missing ${m[1]}`);
}

// collect files: [zip name, absolute path]
const files = [];
function walk(rel) {
  const abs = path.join(root, rel);
  if (fs.statSync(abs).isDirectory()) {
    for (const name of fs.readdirSync(abs).sort()) walk(path.join(rel, name));
  } else {
    files.push(["Woogle/" + rel.split(path.sep).join("/"), abs]);
  }
}
for (const entry of INCLUDE) {
  if (!fs.existsSync(path.join(root, entry))) throw new Error(`missing ${entry}`);
  walk(entry);
}
for (const name of fs.readdirSync(path.join(root, "Woogle_Export")).sort()) {
  files.push(["Woogle_Export/" + name, path.join(root, "Woogle_Export", name)]);
}
if ((fs.readFileSync(path.join(root, "Woogle_Export", "Woogle_Export.toc"), "utf8").match(/^## Version:\s*(\S+)/m) || [])[1] !== version) {
  throw new Error("Woogle_Export.toc's version must match Woogle.toc's");
}

// minimal zip writer
function dosTime(d) {
  return {
    time: (d.getHours() << 11) | (d.getMinutes() << 5) | Math.floor(d.getSeconds() / 2),
    date: ((d.getFullYear() - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate(),
  };
}
const parts = [], central = [];
let offset = 0;
const now = dosTime(new Date());
for (const [name, abs] of files) {
  const data = fs.readFileSync(abs);
  const comp = zlib.deflateRawSync(data, { level: 9 });
  const crc = zlib.crc32(data);
  const nameBuf = Buffer.from(name, "utf8");
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4); local.writeUInt16LE(0x0800, 6);
  local.writeUInt16LE(8, 8); local.writeUInt16LE(now.time, 10); local.writeUInt16LE(now.date, 12);
  local.writeUInt32LE(crc, 14); local.writeUInt32LE(comp.length, 18); local.writeUInt32LE(data.length, 22);
  local.writeUInt16LE(nameBuf.length, 26); local.writeUInt16LE(0, 28);
  parts.push(local, nameBuf, comp);
  const cen = Buffer.alloc(46);
  cen.writeUInt32LE(0x02014b50, 0); cen.writeUInt16LE(20, 4); cen.writeUInt16LE(20, 6); cen.writeUInt16LE(0x0800, 8);
  cen.writeUInt16LE(8, 10); cen.writeUInt16LE(now.time, 12); cen.writeUInt16LE(now.date, 14);
  cen.writeUInt32LE(crc, 16); cen.writeUInt32LE(comp.length, 20); cen.writeUInt32LE(data.length, 24);
  cen.writeUInt16LE(nameBuf.length, 28); cen.writeUInt32LE(offset, 42);
  central.push(cen, nameBuf);
  offset += 30 + nameBuf.length + comp.length;
}
const cenSize = central.reduce((n, b) => n + b.length, 0);
const end = Buffer.alloc(22);
end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(files.length, 8); end.writeUInt16LE(files.length, 10);
end.writeUInt32LE(cenSize, 12); end.writeUInt32LE(offset, 16);

const dist = path.join(root, "dist");
fs.mkdirSync(dist, { recursive: true });
const zip = path.join(dist, `Woogle-${version}.zip`);
fs.writeFileSync(zip, Buffer.concat([...parts, ...central, end]));

// read it back: every entry inflates to the original bytes
const buf = fs.readFileSync(zip);
let p = buf.length - 22, n = 0;
let cp = buf.readUInt32LE(p + 16);
for (let i = 0; i < buf.readUInt16LE(p + 10); i++) {
  const nameLen = buf.readUInt16LE(cp + 28), lo = buf.readUInt32LE(cp + 42), size = buf.readUInt32LE(cp + 20);
  const name = buf.toString("utf8", cp + 46, cp + 46 + nameLen);
  const lnameLen = buf.readUInt16LE(lo + 26);
  const out = zlib.inflateRawSync(buf.subarray(lo + 30 + lnameLen, lo + 30 + lnameLen + size));
  const [, abs] = files[i];
  if (name !== files[i][0] || !out.equals(fs.readFileSync(abs))) throw new Error("zip check failed at " + name);
  cp += 46 + nameLen;
  n++;
}
console.log(`${path.relative(root, zip)}: ${n} files, ${(buf.length / 1048576).toFixed(1)} MB (checked)`);
console.log("top level:", [...new Set(files.map(([f]) => f.split("/").slice(0, 2).join("/")))].join("  "));
