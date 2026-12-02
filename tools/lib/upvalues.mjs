// The WoW client runs Lua 5.1, which refuses a function with more than 60 upvalues; the
// fengari test VM (Lua 5.3) allows 255, so the tests would not notice. This compiles a Lua
// file with fengari and walks the function prototypes to find the worst offenders.
import fs from "node:fs";
import fengari from "fengari";

const { lua, lauxlib, to_luastring, to_jsstring } = fengari;
export const LUA51_MAX_UPVALUES = 60;

// [{ line, upvalues }] for every function in the file, most upvalues first
export function upvalueCounts(file) {
  const L = lauxlib.luaL_newstate();
  const src = fs.readFileSync(file);
  if (lauxlib.luaL_loadbuffer(L, src, src.length, to_luastring("@" + file)) !== lua.LUA_OK) {
    throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  }
  const closure = L.stack[L.top - 1].value; // the main chunk's LClosure
  const out = [];
  const walk = (p) => {
    for (const child of p.p) {
      out.push({ line: child.linedefined, upvalues: child.upvalues.length });
      walk(child);
    }
  };
  walk(closure.p);
  return out.sort((a, b) => b.upvalues - a.upvalues);
}

// Lua 5.1 also allows at most 200 locals active at once in one function; the file's main chunk
// (all the file-level locals) is the one that grows.
export const LUA51_MAX_LOCALS = 200;
export function mainChunkLocals(file) {
  const L = lauxlib.luaL_newstate();
  const src = fs.readFileSync(file);
  if (lauxlib.luaL_loadbuffer(L, src, src.length, to_luastring("@" + file)) !== lua.LUA_OK) {
    throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
  }
  const events = [];
  for (const v of L.stack[L.top - 1].value.p.locvars) events.push([v.startpc, 1], [v.endpc, -1]);
  events.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  let cur = 0, max = 0;
  for (const [, d] of events) { cur += d; if (cur > max) max = cur; }
  return max;
}

// Problems with the client's Lua 5.1 limits, as messages (empty when fine).
export function lua51Problems(file) {
  const out = [];
  const worst = upvalueCounts(file)[0];
  if (worst && worst.upvalues > LUA51_MAX_UPVALUES) out.push(`${file}: function at line ${worst.line} has ${worst.upvalues} upvalues (Lua 5.1 allows ${LUA51_MAX_UPVALUES})`);
  const locals = mainChunkLocals(file);
  if (locals > LUA51_MAX_LOCALS) out.push(`${file}: ${locals} file-level locals (Lua 5.1 allows ${LUA51_MAX_LOCALS})`);
  return out;
}

// node lib/upvalues.mjs <file.lua> ...
if (process.argv[1] && process.argv[1].endsWith("upvalues.mjs")) {
  for (const f of process.argv.slice(2)) {
    const top = upvalueCounts(f).slice(0, 5);
    console.log(f, top.map((x) => `line ${x.line}: ${x.upvalues}`).join(", "), `| file-level locals: ${mainChunkLocals(f)}`);
  }
}
