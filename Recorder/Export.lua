-- /woogle export: a cleaned copy of what the recorder has, to send in for Woogle's own data
-- (tools/woogle-source.mjs builds it into the data with the other sources). It goes into the
-- Woogle_Export companion addon's SavedVariables (WoogleExport), so the file a player sends,
-- WTF/Account/<account>/SavedVariables/Woogle_Export.lua, holds only this: no character names,
-- times, lists, settings or other players' shared data. Woogle_Export is load-on-demand: it is only
-- loaded (and its file only written) in a session that exports.
local _, ns = ...
local Export = {}
ns.Export = Export

Export.FORMAT = 1
Export.COMPANION = "Woogle_Export"
Export.SOURCES = { "drops", "skin", "pick", "objs", "fish" }

local function msg(text)
  if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: " .. text) end
end

-- A copy of a small table of plain values (positions, names), nothing deeper than `depth`
local function copy(t, depth)
  if type(t) ~= "table" then return t end
  local out = {}
  for k, v in pairs(t) do
    if type(v) ~= "table" then out[k] = v elseif depth > 0 then out[k] = copy(v, depth - 1) end
  end
  return out
end

-- An anonymous id for this account's exports (kept in WoogleDB, the same on every character), so a
-- newer export replaces the older one when the data is built
function Export.Id(db)
  if type(db.exportId) ~= "string" or db.exportId == "" then
    local t = (time and time() or 0) % 4294967296
    db.exportId = string.format("%08x%04x%04x", t, math.random(0, 65535), math.random(0, 65535))
  end
  return db.exportId
end

-- The export of a saved WoogleDB (pure): { format, id, exported, version, dataBuild, client,
--   drops/skin/pick/objs/fish = { [source] = { n = corpses, i = { [itemId] = { seen, qty } } } },
--   vend = { [npcId] = { full = true|nil, i = { [itemId] = { p = price paid, s = stack, l = limited,
--     c = cost, q = { factionId, rank } (reputation it needs), r = your standing when you bought } } } },
--   quests = { [questId] = { n, l, z, s, e, r, m, x, xl } (the recorder's fields, no times) },
--   names = { [npcId] = { name, minLevel, maxLevel } }, items = { [itemId] = { name, quality } },
--   pos = { [npcId] = { [uiMap] = { { x, y }, ... } } }, opos = same for objects }, and how many records
function Export.Build(db, info)
  local rec = db and db.rec or {}
  info = info or {}
  local out = { format = Export.FORMAT, id = Export.Id(db), exported = info.now or (time and time()) or 0,
                version = info.version, dataBuild = info.dataBuild, client = info.client }
  local n = 0
  for _, kind in ipairs(Export.SOURCES) do
    local t = {}
    for src, s in pairs(rec[kind] or {}) do
      if type(s) == "table" and (s.n or 0) > 0 then
        local items = {}
        for item, it in pairs(s.i or {}) do items[item] = { it[1] or 0, it[2] or 0 } end
        t[src] = { n = s.n, i = items }
        n = n + 1
      end
    end
    out[kind] = t
  end
  out.vend = {}
  for npc, v in pairs(rec.vend or {}) do
    local items = {}
    for item, e in pairs(v.i or {}) do
      items[item] = { p = e.p, s = e.s, l = e.l, c = copy(e.c, 2), q = copy(e.q, 0), r = e.r } -- (no e.w: who bought it)
    end
    out.vend[npc] = { full = v.full or nil, i = items }
    n = n + 1
  end
  out.quests = {}
  for id, q in pairs(rec.quests or {}) do
    out.quests[id] = { n = q.n, l = q.l, z = q.z, s = copy(q.s, 0), e = copy(q.e, 0), r = q.r, m = q.m, x = q.x, xl = q.xl }
    n = n + 1
  end
  out.names, out.items = copy(rec.names, 1), copy(rec.items, 1)
  out.pos, out.opos = copy(rec.pos, 3), copy(rec.opos, 3)
  return out, n
end

-- /woogle export (client): load the companion addon and fill its saved table
function Export.Run()
  local C = C_AddOns
  local load = (C and C.LoadAddOn) or LoadAddOn
  if not load then msg("exporting isn't available on this client") return end
  local ok, loaded, reason = pcall(load, Export.COMPANION)
  if ok and not loaded and reason == "DISABLED" and C and C.EnableAddOn then
    pcall(C.EnableAddOn, Export.COMPANION)
    ok, loaded, reason = pcall(load, Export.COMPANION)
  end
  if not (ok and loaded) then
    msg("the Woogle Export addon is needed: it comes with Woogle (folder Woogle_Export); enable it in the AddOns list"
      .. ((ok and reason) and (" (" .. tostring(reason) .. ")") or ""))
    return
  end
  local version = C and C.GetAddOnMetadata and C.GetAddOnMetadata("Woogle", "Version") or nil
  local data, n = Export.Build(WoogleDB, { version = version, dataBuild = ns.data and ns.data.meta and ns.data.meta.generated,
                                           client = GetBuildInfo and select(2, GetBuildInfo()) or nil })
  WoogleExport = data
  msg(string.format("exported %d records (id %s). /reload or log out to save it, then send this file: "
    .. "WTF\\Account\\<your account>\\SavedVariables\\Woogle_Export.lua. It holds no character names.", n, data.id))
end
