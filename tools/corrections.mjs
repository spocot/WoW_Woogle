// Resolves QuestieDB's Forever quests, NPCs, objects and items: raw Forever data plus the Forever
// correction providers (generated delta-base -> player traces -> [quest relation traces] ->
// authored fixes), applied with QuestieDB's own TablePatch module inside the fengari Lua VM.
// Writes tools/.cache/corrected.json ({ quest, npc, object, item }) for build.mjs.
//   node corrections.mjs
import fs from "node:fs";
import path from "node:path";
import fengari from "fengari";
import { CACHE, INPUTS, inputPath } from "./fetch.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const t0 = Date.now();

const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

// Lua reads input files by key and logs back to Node.
lua.lua_pushjsfunction(L, (L) => {
  const key = to_jsstring(lua.lua_tostring(L, 1));
  if (!INPUTS[key]) return lauxlib.luaL_error(L, to_luastring("unknown input " + key));
  lua.lua_pushstring(L, to_luastring(fs.readFileSync(inputPath(key), "utf8")));
  return 1;
});
lua.lua_setglobal(L, to_luastring("__read"));
lua.lua_pushjsfunction(L, (L) => { console.log("  " + to_jsstring(lua.lua_tostring(L, 1))); return 0; });
lua.lua_setglobal(L, to_luastring("__log"));

const driver = `
unpack = unpack or table.unpack
loadstring = loadstring or load
local function run(key, ...)
  local f, err = load(__read(key), "@" .. key)
  if not f then error(err) end
  return f(...)
end

-- QuestieDB constants, schemas, normalizer and patch module, loaded as QuestieDB loads them
local Lib = { Enum = {} }
for _, key in ipairs({ "qEnumConstants", "qEnumExpansions", "qEnumFactions", "qEnumProfessions", "qEnumQuests",
                       "qEnumZones", "qEnumIcons", "qEnumItems", "qEnumNpcs", "qEnumPhases", "qEnumWaypoints" }) do
  run(key, "QuestieDB", Lib)
end
for _, key in ipairs({ "qQuestMeta", "qNpcMeta", "qObjectMeta", "qItemMeta" }) do run(key, "QuestieDB", Lib) end
run("qNormalize", "QuestieDB", Lib)
local patch = run("qTablePatch", "QuestieDB", Lib)

-- Correction aliases: field + 1000 adds, field - 1000 removes (src/corrections/tablePatch.lua)
local function aliasKeys(meta)
  local keys = {}
  for name, index in pairs(meta.keys) do
    keys[name] = index
    keys[name .. "_add"] = index + 1000
    keys[name .. "_remove"] = index - 1000
  end
  return keys
end

-- Minimal QuestieLoader: the modules the correction files import
local E, ex = Lib.Enum, Lib.Enum.byExpansion
local function autoTable() return setmetatable({}, { __index = function(t, k) local v = {} rawset(t, k, v) return v end }) end
local QuestieDBModule = {
  raceKeys = ex.Forever.raceKeys, classKeys = ex.Forever.classKeys or ex.Classic.classKeys,
  npcFlags = ex.Forever.npcFlags or ex.Classic.npcFlags, npcRanks = E.npcRanks,
  sortKeys = E.sortKeys, specialFlags = E.specialFlags, questFlags = E.questFlags, factionIDs = E.factionIDs,
  waypointPresets = E.waypointPresets, itemClasses = E.itemClasses,
}
local modules = {
  QuestieDB = QuestieDBModule,
  ZoneDB = { zoneIDs = E.zoneIDs },
  Phasing = { phases = E.phases },
  QuestieProfessions = { professionKeys = E.professionKeys, specializationKeys = E.specializationKeys, rankNames = E.rankNames },
  QuestieCorrections = autoTable(),
  l10n = setmetatable({}, { __call = function(_, s) return s end }),
}
QuestieLoader = {
  CreateModule = function(_, name) local m = modules[name] or {} modules[name] = m return m end,
  ImportModule = function(_, name) local m = modules[name] if not m then m = autoTable() modules[name] = m end return m end,
}
Questie = setmetatable({}, { __index = function() return 0 end }) -- ICON_TYPE_* in extraObjectives

local entities = {
  { name = "quest", meta = "Quest", raw = "qQuest", dataKey = "questData", keysKey = "questKeys",
    providers = { { "qQuestBase", "ForeverBaseQuest" }, { "qQuestTraces", "ForeverQuestTraces" },
                  { "qQuestRelations", "ForeverQuestRelationTraces" }, { "qQuestFixes", "ForeverQuestFixes" } } },
  { name = "npc", meta = "Npc", raw = "qNpc", dataKey = "npcData", keysKey = "npcKeys",
    providers = { { "qNpcBase", "ForeverBaseNpc" }, { "qNpcTraces", "ForeverNpcTraces" }, { "qNpcFixes", "ForeverNpcFixes" } } },
  { name = "object", meta = "Object", raw = "qObject", dataKey = "objectData", keysKey = "objectKeys",
    providers = { { "qObjectBase", "ForeverBaseObject" }, { "qObjectTraces", "ForeverObjectTraces" }, { "qObjectFixes", "ForeverObjectFixes" } } },
  { name = "item", meta = "Item", raw = "qItem", dataKey = "itemData", keysKey = "itemKeys",
    providers = { { "qItemBase", "ForeverBaseItem" }, { "qItemTraces", "ForeverItemTraces" }, { "qItemFixes", "ForeverItemFixes" } } },
}

-- Raw data first: each raw file overwrites its key table, so install the alias tables afterwards.
for _, ent in ipairs(entities) do
  run(ent.raw)
  ent.rows = loadstring(QuestieDBModule[ent.dataKey])()
  QuestieDBModule[ent.dataKey] = nil
end
for _, ent in ipairs(entities) do QuestieDBModule[ent.keysKey] = aliasKeys(Lib.Meta[ent.meta]) end

local stats, result = {}, {}
for _, ent in ipairs(entities) do
  local meta, rows, origin, rawCount = Lib.Meta[ent.meta], ent.rows, {}, 0
  for id in pairs(rows) do origin[id] = 0 rawCount = rawCount + 1 end
  local s = { raw = rawCount }
  for _, p in ipairs(ent.providers) do
    run(p[1])
    local fixes = modules[p[2]]:Load()
    local applied, created, failed = 0, 0, 0
    for id, fields in pairs(fixes) do
      local ok, resolved = pcall(patch.Resolve, fields, meta, p[2], id, rows[id])
      if ok then
        local row = rows[id]
        if not row then row = {} rows[id] = row origin[id] = 2 created = created + 1 end
        for k, v in pairs(resolved) do
          if type(v) == "table" and next(v) == nil then row[k] = nil else row[k] = v end
        end
        if origin[id] == 0 then origin[id] = 1 end -- Classic entry changed for Forever
        applied = applied + 1
      else
        failed = failed + 1
        if failed <= 5 then __log(p[2] .. " " .. ent.name .. " " .. tostring(id) .. ": " .. tostring(resolved)) end
      end
    end
    s[p[2]] = { applied = applied, created = created, failed = failed }
  end
  local keyNames = {}
  for name, index in pairs(meta.keys) do keyNames[index] = name end
  stats[ent.name] = s
  result[ent.name] = { rows = rows, origin = origin, keys = keyNames }
end

-- JSON out. Tables become objects keyed by their Lua keys, so sparse tuples survive.
local function jsonString(s)
  return '"' .. s:gsub('[%c"\\\\]', function(c)
    if c == '"' then return '\\\\"' elseif c == "\\\\" then return "\\\\\\\\" end
    return string.format("\\\\u%04x", c:byte())
  end) .. '"'
end
local function enc(v)
  local t = type(v)
  if t == "table" then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = jsonString(tostring(k)) .. ":" .. enc(x) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif t == "string" then return jsonString(v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    if math.type and math.type(v) == "integer" then return tostring(v) end
    if v == math.floor(v) and math.abs(v) < 2^53 then return string.format("%.0f", v) end
    return string.format("%.17g", v)
  elseif t == "boolean" then return tostring(v) end
  return "null"
end
result.stats = stats
result.raceMasks = { alliance = ex.Forever.raceKeys.ALL_ALLIANCE, horde = ex.Forever.raceKeys.ALL_HORDE }
__json = enc(result)
`;

if (lauxlib.luaL_loadbuffer(L, to_luastring(driver), null, to_luastring("@corrections-driver")) !== lua.LUA_OK) {
  throw new Error("driver syntax: " + to_jsstring(lua.lua_tostring(L, -1)));
}
if (lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) throw new Error("driver: " + to_jsstring(lua.lua_tostring(L, -1)));
lua.lua_getglobal(L, to_luastring("__json"));
const json = JSON.parse(to_jsstring(lua.lua_tostring(L, -1)));

// Positional Lua rows -> objects keyed by field name.
const out = { stats: json.stats, raceMasks: json.raceMasks };
for (const kind of ["quest", "npc", "object", "item"]) {
  const { rows, origin, keys } = json[kind];
  const named = {};
  for (const [id, row] of Object.entries(rows)) {
    const r = {};
    for (const [index, value] of Object.entries(row)) if (keys[index]) r[keys[index]] = value;
    named[id] = r;
  }
  out[kind] = { rows: named, origin };
}
fs.writeFileSync(path.join(CACHE, "corrected.json"), JSON.stringify(out));
const summary = {};
for (const kind of ["quest", "npc", "object", "item"]) {
  const o = Object.values(out[kind].origin);
  summary[kind] = { total: o.length, foreverNew: o.filter((x) => x === 2).length, changed: o.filter((x) => x === 1).length };
}
console.log(JSON.stringify({ summary, stats: json.stats }, null, 1));
console.log(`wrote corrected.json in ${((Date.now() - t0) / 1000).toFixed(1)}s`);
