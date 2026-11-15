// Lua table-literal parsing (for QuestieDB data strings) and Lua emitting helpers.

// Parse a Lua expression that is a table literal (optionally prefixed by "return").
// Supports: numbers, strings ('...' / "..." with backslash escapes), nil, true, false,
// nested tables with positional and [key]= / name= fields, and -- comments.
// Positional entries land in arrays; keyed entries in a Map-like object.
export function parseLua(src) {
  let i = 0;
  const n = src.length;
  function ws() {
    for (;;) {
      while (i < n && /\s/.test(src[i])) i++;
      if (src.startsWith("--", i)) {
        if (src.startsWith("--[[", i)) { const e = src.indexOf("]]", i + 4); i = e < 0 ? n : e + 2; }
        else { while (i < n && src[i] !== "\n") i++; }
      } else return;
    }
  }
  function value() {
    ws();
    const c = src[i];
    if (c === "{") return table();
    if (c === "'" || c === '"') return string(c);
    if (src.startsWith("nil", i)) { i += 3; return null; }
    if (src.startsWith("true", i)) { i += 4; return true; }
    if (src.startsWith("false", i)) { i += 5; return false; }
    const m = /^-?(?:0x[0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?)/.exec(src.slice(i, i + 40));
    if (m) { i += m[0].length; return Number(m[0]); }
    throw new Error(`parseLua: unexpected '${src.slice(i, i + 20)}' at ${i}`);
  }
  function string(q) {
    i++;
    let s = "";
    for (;;) {
      const ch = src[i];
      if (ch === undefined) throw new Error("parseLua: unterminated string");
      if (ch === "\\") {
        const nx = src[i + 1];
        if (nx === "n") s += "\n"; else if (nx === "t") s += "\t"; else if (nx === "r") s += "\r";
        else if (/\d/.test(nx)) { const m = /^\d{1,3}/.exec(src.slice(i + 1)); s += String.fromCharCode(Number(m[0])); i += m[0].length - 1; }
        else s += nx;
        i += 2;
      } else if (ch === q) { i++; return s; }
      else { s += ch; i++; }
    }
  }
  function table() {
    i++; // {
    const arr = [];
    const map = {};
    let hasKeys = false;
    for (;;) {
      ws();
      if (src[i] === "}") { i++; break; }
      if (src[i] === "[") {
        i++;
        const k = value();
        ws(); if (src[i] !== "]") throw new Error(`parseLua: expected ] at ${i}`); i++;
        ws(); if (src[i] !== "=") throw new Error(`parseLua: expected = at ${i}`); i++;
        map[k] = value(); hasKeys = true;
      } else {
        const m = /^([A-Za-z_]\w*)\s*=/.exec(src.slice(i, i + 64));
        if (m && !src.startsWith("nil", i) && !src.startsWith("true", i) && !src.startsWith("false", i)) {
          i += m[0].length; map[m[1]] = value(); hasKeys = true;
        } else arr.push(value());
      }
      ws();
      if (src[i] === "," || src[i] === ";") i++;
    }
    if (hasKeys) { if (arr.length) map.__array = arr; return map; }
    return arr;
  }
  ws();
  if (src.startsWith("return", i)) i += 6;
  return value();
}

// Pull "NAME = [[return {...}]]" string blocks out of a QuestieDB source file.
export function extractLuaStringBlocks(fileText) {
  const out = {};
  const re = /([\w.]+)\s*=\s*\[\[\s*(return[\s\S]*?)\]\]/g;
  let m;
  while ((m = re.exec(fileText))) out[m[1]] = m[2];
  return out;
}

export function luaString(s) {
  return '"' + String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n").replace(/\r/g, "\\r") + '"';
}

export function luaNumber(x) {
  if (!Number.isFinite(x)) return "0";
  return Number.isInteger(x) ? String(x) : String(Math.round(x * 100) / 100);
}
