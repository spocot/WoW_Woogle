// Small RFC-4180 CSV parser returning { header: [...], rows: [[...]] }.
export function parseCsv(text) {
  const rows = [];
  let row = [], field = "", i = 0, inQ = false;
  const n = text.length;
  while (i < n) {
    const c = text[i];
    if (inQ) {
      if (c === '"') { if (text[i + 1] === '"') { field += '"'; i += 2; } else { inQ = false; i++; } }
      else { field += c; i++; }
    } else if (c === '"') { inQ = true; i++; }
    else if (c === ",") { row.push(field); field = ""; i++; }
    else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i++;
      row.push(field); field = ""; rows.push(row); row = []; i++;
    } else { field += c; i++; }
  }
  if (field !== "" || row.length) { row.push(field); rows.push(row); }
  const header = rows.shift() || [];
  return { header, rows: rows.filter((r) => r.length > 1 || (r.length === 1 && r[0] !== "")) };
}

export function csvIndex(header, name) {
  const i = header.indexOf(name);
  if (i < 0) throw new Error(`CSV column not found: ${name} (have: ${header.slice(0, 12).join(",")}...)`);
  return i;
}
