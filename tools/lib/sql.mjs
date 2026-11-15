// Minimal streaming reader for mysqldump output.
// Extracts column order from CREATE TABLE and rows from extended INSERT statements.
import fs from "node:fs";
import readline from "node:readline";

// Parse the VALUES part of "INSERT INTO `t` VALUES (...),(...);" into arrays.
// Handles numbers, NULL, and single-quoted strings with backslash escapes.
export function parseValues(text, start) {
  const rows = [];
  let i = start;
  const n = text.length;
  while (i < n) {
    while (i < n && text[i] !== "(" && text[i] !== ";") i++;
    if (i >= n || text[i] === ";") break;
    i++; // past (
    const row = [];
    for (;;) {
      while (text[i] === " ") i++;
      const c = text[i];
      if (c === "'") {
        i++;
        let s = "";
        for (;;) {
          const ch = text[i];
          if (ch === "\\") {
            const nx = text[i + 1];
            switch (nx) {
              case "n": s += "\n"; break;
              case "r": s += "\r"; break;
              case "t": s += "\t"; break;
              case "0": s += "\0"; break;
              case "Z": s += "\x1a"; break;
              default: s += nx;
            }
            i += 2;
          } else if (ch === "'") {
            if (text[i + 1] === "'") { s += "'"; i += 2; } else { i++; break; }
          } else { s += ch; i++; }
        }
        row.push(s);
      } else if (c === "N" && text.startsWith("NULL", i)) {
        row.push(null); i += 4;
      } else {
        let j = i;
        while (j < n && text[j] !== "," && text[j] !== ")") j++;
        const tok = text.slice(i, j).trim();
        row.push(tok === "" ? null : Number(tok));
        i = j;
      }
      while (text[i] === " ") i++;
      if (text[i] === ",") { i++; continue; }
      if (text[i] === ")") { i++; break; }
      throw new Error(`parseValues: unexpected '${text[i]}' at ${i}`);
    }
    rows.push(row);
  }
  return rows;
}

// Stream a dump file; call onRow(table, rowArray) for tables in `wanted` (Set).
// Also returns { columns: { table: [col,...] } } for wanted tables.
export async function streamDump(file, wanted, onRow) {
  const columns = {};
  const rl = readline.createInterface({ input: fs.createReadStream(file, { encoding: "utf8" }), crlfDelay: Infinity });
  let createTable = null; // current CREATE TABLE name
  let pending = null;     // accumulating INSERT statement
  for await (const line of rl) {
    if (pending !== null) {
      pending += "\n" + line;
      if (line.endsWith(";")) { flushInsert(pending); pending = null; }
      continue;
    }
    if (line.startsWith("CREATE TABLE `")) {
      const name = line.slice(14, line.indexOf("`", 14));
      createTable = wanted.has(name) ? name : null;
      if (createTable) columns[createTable] = [];
      continue;
    }
    if (createTable) {
      const m = /^\s+`([^`]+)`\s/.exec(line);
      if (m) columns[createTable].push(m[1]);
      else if (line.startsWith(")")) createTable = null;
      continue;
    }
    if (line.startsWith("INSERT INTO `")) {
      const name = line.slice(13, line.indexOf("`", 13));
      if (!wanted.has(name)) continue;
      if (line.endsWith(";")) flushInsert(line);
      else pending = line;
    }
  }
  function flushInsert(stmt) {
    const name = stmt.slice(13, stmt.indexOf("`", 13));
    const vi = stmt.indexOf(" VALUES ");
    for (const row of parseValues(stmt, vi + 8)) onRow(name, row);
  }
  return { columns };
}

// Turn a row array into an object keyed by column name.
export function rowToObject(cols, row) {
  const o = {};
  for (let i = 0; i < cols.length; i++) o[cols[i]] = row[i];
  return o;
}
