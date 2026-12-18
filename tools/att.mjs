// Reads AllTheThings' WoW: Forever database (MIT; fetched by fetch.mjs at ATT_TAG) for what the open
// data lacks: which NPC sells an item, its cost in items or currency, and the reputation it needs.
// The files are Lua that build ATT's tree through its own constructors (n = NPC, i = item, s = item
// source, h = header, ...); they run here inside the fengari VM against stub constructors that only
// record their arguments, then the tree is walked: an item with a cost or a reputation requirement
// under an NPC is a vendor item of that NPC. Besides, what is in the game at all: every item ATT lists
// (not in NeverImplemented or HiddenQuestTriggers, nor marked never implemented or removed: u 1, 2), the
// items a quest gives (directly in its g), and the items under an NPC that aren't sold (drops).
// Writes tools/.cache/att.json for build.mjs:
//   { tag, vendors: { npcId: { coords: { uiMap: [[x, y], ...] }, items: { itemId: { copper, cost: [["i"|"c", id, n], ...],
//     rep: [factionId, standing 0 Hated .. 7 Exalted] } } } },
//     listed: [itemId, ...], rewards: { questId: [itemId, ...] }, drops: { npcId: [itemId, ...] } }
//   node att.mjs
import fs from "node:fs";
import path from "node:path";
import fengari from "fengari";
import { CACHE, ATT_TAG, ATT_FILES, inputPath } from "./fetch.mjs";

const { lua, lauxlib, lualib, to_luastring, to_jsstring } = fengari;
const t0 = Date.now();
const L = lauxlib.luaL_newstate();
lualib.luaL_openlibs(L);

let currentFile = null;
lua.lua_pushjsfunction(L, (L) => {
  lua.lua_pushstring(L, to_luastring(fs.readFileSync(inputPath("att" + currentFile), "utf8").replace(/^﻿/, "")));
  return 1;
});
lua.lua_setglobal(L, to_luastring("__read"));

// one line per vendor item / NPC position, read back in JS
const out = [];
lua.lua_pushjsfunction(L, (L) => { out.push(to_jsstring(lua.lua_tostring(L, 1))); return 0; });
lua.lua_setglobal(L, to_luastring("__emit"));

const driver = `
unpack = unpack or table.unpack
-- ATT's constructors, recording their arguments: f(id, fields) or s(sourceId, itemId, fields)
local function ctor(kind)
  return function(a, b, c)
    local t
    if type(b) == "table" then t = b; t.__id = a
    elseif type(c) == "table" then t = c; t.__id = a; t.__id2 = b
    else t = { __id = a, __id2 = b } end
    t.__kind = kind
    return t
  end
end
local handlers = {}
-- anything else ATT's files reach for (_.OnTooltipDB.X, helper functions): a stand-in that can be
-- indexed and called to any depth
local any
any = setmetatable({}, { __index = function() return any end, __call = function() return any end })
local _ = setmetatable({ AddEventHandler = function(name, fn) handlers[#handlers + 1] = fn end }, {
  __index = function(self, key)
    if type(key) == "string" and key:sub(1, 6) == "Create" then local f = ctor(key:sub(7)) rawset(self, key, f) return f end
    return any
  end,
})

-- reputation value (ATT: points from Neutral; Friendly 3000 .. Exalted 42000) -> standing 0..7
local function standing(v)
  if v >= 42000 then return 7 elseif v >= 21000 then return 6 elseif v >= 9000 then return 5 elseif v >= 3000 then return 4
  elseif v >= 0 then return 3 elseif v >= -3000 then return 2 elseif v >= -6000 then return 1 else return 0 end
end

local seenNpc = {}
skipNew = false -- (set per file)
-- quest: the quest above; given: the quest whose g this is in; gone: never implemented or removed
local function walk(node, npc, quest, given, gone)
  if type(node) ~= "table" then return end
  local kind = node.__kind
  if node.u == 1 or node.u == 2 then gone = true end
  if kind == "Quest" and type(node.__id) == "number" and node.__id > 0 then quest = node.__id end
  if kind == "NPC" and type(node.__id) == "number" and node.__id > 0 then
    npc = node.__id
    if not seenNpc[npc] and type(node.coords) == "table" then
      seenNpc[npc] = true
      for uiMap, pts in pairs(node.coords) do
        if type(pts) == "table" then
          for _, p in ipairs(pts) do
            if type(p) == "table" and tonumber(p[1]) and tonumber(p[2]) then __emit("P^" .. npc .. "^" .. uiMap .. "^" .. p[1] .. "^" .. p[2]) end
          end
        end
      end
    end
  end
  local item = (kind == "Item" and node.__id) or (kind == "ItemSource" and node.__id2) or nil
  if npc and type(item) == "number" and item > 0 and (node.cost ~= nil or node.minReputation ~= nil) then
    local copper, costs = 0, {}
    if type(node.cost) == "number" then copper = node.cost
    elseif type(node.cost) == "table" then
      for _, c in ipairs(node.cost) do
        if type(c) == "table" then
          if (c[1] == "i" or c[1] == "c") and tonumber(c[2]) then costs[#costs + 1] = c[1] .. ":" .. c[2] .. ":" .. (tonumber(c[3]) or 1)
          elseif c[1] == "g" and tonumber(c[2]) then copper = copper + c[2] end
        end
      end
    end
    local rep = ""
    local mr = node.minReputation
    if type(mr) == "table" and tonumber(mr[1]) and tonumber(mr[2]) then rep = mr[1] .. ":" .. standing(mr[2]) end
    __emit("V^" .. npc .. "^" .. item .. "^" .. copper .. "^" .. table.concat(costs, ",") .. "^" .. rep)
  end
  if not skipNew and not gone and type(item) == "number" and item > 0 then
    __emit("L^" .. item)
    if given then __emit("R^" .. given .. "^" .. item)
    elseif npc and not quest and node.cost == nil and node.minReputation == nil then __emit("D^" .. npc .. "^" .. item) end
  end
  for k, v in pairs(node) do
    if type(v) == "table" and k ~= "coords" and k ~= "cost" and k ~= "minReputation" and k ~= "maxReputation" then
      -- a quest's g: what it gives; plain lists in between pass that on
      local g = (kind == "Quest" and k == "g" and quest) or (kind == nil and given) or nil
      walk(v, npc, quest, g, gone)
    end
  end
end

function __runFile()
  handlers = {}
  local f, err = load(__read(), "@att")
  if not f then error(err) end
  f("AllTheThings", _)
  local categories = {}
  for _, h in ipairs(handlers) do h(categories) end
  walk(categories, nil)
end
`;
if (lauxlib.luaL_dostring(L, to_luastring(driver)) !== lua.LUA_OK) throw new Error("driver: " + to_jsstring(lua.lua_tostring(L, -1)));

for (const name of ATT_FILES) {
  currentFile = name;
  if (!fs.existsSync(inputPath("att" + name))) throw new Error(`missing ${inputPath("att" + name)} (run fetch.mjs)`);
  lua.lua_pushboolean(L, name === "NeverImplemented" || name === "HiddenQuestTriggers");
  lua.lua_setglobal(L, to_luastring("skipNew"));
  lua.lua_getglobal(L, to_luastring("__runFile"));
  if (lua.lua_pcall(L, 0, 0, 0) !== lua.LUA_OK) throw new Error(`${name}: ` + to_jsstring(lua.lua_tostring(L, -1)));
}

const vendors = {};
const listed = new Set(), rewards = {}, drops = {};
const addTo = (map, k, id) => { const l = (map[k] ||= []); if (!l.includes(id)) l.push(id); };
let pairs = 0, withRep = 0, withCost = 0;
for (const line of out) {
  const f = line.split("^");
  if (f[0] === "L") listed.add(Number(f[1]));
  else if (f[0] === "R") addTo(rewards, f[1], Number(f[2]));
  else if (f[0] === "D") addTo(drops, f[1], Number(f[2]));
  else if (f[0] === "P") {
    const v = (vendors[f[1]] ||= { coords: {}, items: {} });
    (v.coords[f[2]] ||= []).push([Number(f[3]), Number(f[4])]);
  } else if (f[0] === "V") {
    const v = (vendors[f[1]] ||= { coords: {}, items: {} });
    if (v.items[f[2]]) continue; // the same item listed twice under one NPC
    const e = {};
    if (Number(f[3]) > 0) e.copper = Number(f[3]);
    if (f[4]) { e.cost = f[4].split(",").map((c) => { const [k, id, n] = c.split(":"); return [k, Number(id), Number(n)]; }); withCost++; }
    if (f[5]) { const [fid, st] = f[5].split(":"); e.rep = [Number(fid), Number(st)]; withRep++; }
    v.items[f[2]] = e;
    pairs++;
  }
}
for (const [npc, v] of Object.entries(vendors)) if (!Object.keys(v.items).length) delete vendors[npc]; // positions only for sellers
const file = path.join(CACHE, "att.json");
fs.writeFileSync(file, JSON.stringify({ tag: ATT_TAG, vendors, listed: [...listed].sort((a, b) => a - b), rewards, drops }));
console.log(`att: ${Object.keys(vendors).length} NPCs, ${pairs} vendor items (${withCost} with item/currency costs, ${withRep} with a reputation), ` +
  `${listed.size} items, rewards of ${Object.keys(rewards).length} quests, drops of ${Object.keys(drops).length} NPCs -> ${file} in ${Date.now() - t0} ms`);
