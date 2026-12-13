-- Sharing recorder data between players over hidden addon messages (SYNC_DESIGN.md).
--
-- Each player's data is kept per origin (the player who recorded it) in WoogleDB.sync.peers, in
-- the recorder's own shape, never mixed into your records. A recorder's counts only grow, so a
-- merge keeps the larger of each counter: merging twice or out of order changes nothing.
-- A player's data is accepted only from that player, and only in answer to a request.
--
-- Protocol (fields separated by "^"):
--   H^proto^version^build^origin^lastUpdate^flags^format   hello: on guild / party / raid, or whispered back
--     (format is missing from 0.13.0-beta1 and reads as 0; later fields may be added, never moved)
--   W^since                                          whisper: send me your records updated at or after `since`
--   D^id^part^total^payload                          whisper: the answer, in chunks
-- Payload records separated by "~" (see Sync.BuildPayload).
--
-- The core below is pure: a node holds one player's sync state and talks through env.send, so
-- the tests can run several nodes against each other. Client wiring is at the bottom.
local ADDON, ns = ...
local Sync = {}
ns.Sync = Sync

Sync.PREFIX = "WOOGLE"
Sync.PROTO = 1
-- What the payload can say. Raise it when a version shares something new (a new record code, or
-- records it used to leave out), so players fetch everything once instead of only what changed.
-- Each player's stored data remembers the format both sides understood when it was fetched.
Sync.FORMAT = 2 -- 2: vendor items carry the reputation they need
-- The shape of WoogleDB.sync; Sync.Prepare migrates older shapes on load.
Sync.STORE_FORMAT = 1
-- Data from Woogle versions older than this is dropped on load and not asked for (fetched again
-- once the player updates). Set it when a release fixes a bug that sent wrong counts: counts only
-- grow, so they would otherwise stay. nil = keep everything.
Sync.MIN_VERSION = nil
Sync.CHUNK = 220          -- payload characters per message (255 bytes with the header)
Sync.MAX_PARTS = 400      -- messages in one answer (~88 KB); the rest follows on the next request
Sync.MAX_PEERS = 50       -- players kept; the least recently heard from go first
Sync.MAX_SOURCES = 20000  -- sources kept per player
Sync.MAX_ITEMS = 200      -- items per source
Sync.MAX_COUNT = 100000   -- largest corpse count accepted for one source
Sync.GAP = 300            -- seconds before asking (or answering) the same player again
Sync.PENDING_TTL = 900    -- seconds an answer may take to arrive
Sync.WHISPER_HELLO_TTL = 180 -- a whispered hello is accepted this long after our own broadcast
Sync.QUEUE_MAX = 3000

Sync.KIND_CODE = { drops = "d", skin = "s", pick = "p", objs = "o", fish = "f" }
local CODE_KIND = {}
for k, c in pairs(Sync.KIND_CODE) do CODE_KIND[c] = k end
local KINDS = { "drops", "skin", "pick", "objs", "fish" }
Sync.KINDS = KINDS

local floor, max, min = math.floor, math.max, math.min
local function num(s) return tonumber(s) or 0 end

-- names may hold any character but the separators
local function esc(s) return (tostring(s or ""):gsub("[%%~%^:/=,@]", function(c) return string.format("%%%02X", c:byte()) end)) end
local function unesc(s) return (tostring(s or ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
Sync.Escape, Sync.Unescape = esc, unesc

-- "0.13.2" vs "0.14.0": -1, 0 or 1
-- A pre-release suffix ("0.13.0-beta1") sorts before the release itself ("0.13.0").
local function numbers(s)
  local t = {}
  for n in s:gmatch("%d+") do t[#t + 1] = tonumber(n) end
  return t
end

local function compareNumbers(pa, pb)
  for i = 1, max(#pa, #pb) do
    local x, y = pa[i] or 0, pb[i] or 0
    if x ~= y then return x < y and -1 or 1 end
  end
  return 0
end

function Sync.CompareVersions(a, b)
  local ca, sa = tostring(a or ""):match("^([^%-]*)%-?(.*)$")
  local cb, sb = tostring(b or ""):match("^([^%-]*)%-?(.*)$")
  local c = compareNumbers(numbers(ca), numbers(cb))
  if c ~= 0 then return c end
  if sa == "" and sb == "" then return 0 end
  if sa == "" then return 1 end
  if sb == "" then return -1 end
  return compareNumbers(numbers(sa), numbers(sb))
end

-- Is data from this Woogle version accepted (see Sync.MIN_VERSION)?
function Sync.Trustworthy(version)
  return not Sync.MIN_VERSION or Sync.CompareVersions(version or "0", Sync.MIN_VERSION) >= 0
end

-- A player's name as whispers need it: "Name-Realm", or the bare name when there is no realm.
-- WoW: Forever reports no realm and gives characters a first and a last name ("Ab Cd"): appending
-- "-" there made "Ab Cd-", a player the server doesn't know, so every whisper failed.
-- `name` may already carry a realm ("Ab-Other"); a dangling "-" is dropped.
function Sync.FullName(name, realm)
  name = (tostring(name or ""):gsub("%-+$", ""))
  if name:find("-", 1, true) then return name end
  if type(realm) == "string" and realm ~= "" then return name .. "-" .. realm end
  return name
end

-- How an origin reads in lists: "Name-Realm", or "anonymous ab12" for an anonymous id
function Sync.DisplayName(origin)
  local anon = tostring(origin or ""):match("^anon%-(%w+)$")
  return anon and ("anonymous " .. anon:sub(1, 4)) or tostring(origin or "?")
end

-- The newest time anything in a recorder table was updated (0 when empty)
function Sync.LastUpdate(rec)
  local t = 0
  if not rec then return t end
  for _, kind in ipairs(KINDS) do
    for _, s in pairs(rec[kind] or {}) do t = max(t, s.t or 0) end
  end
  for _, v in pairs(rec.vend or {}) do t = max(t, v.t or 0) end
  return t
end

---------------------------------------------------------------- payload
-- Records of `rec` updated at or after `since`, oldest first, as one "~"-separated string, with the
-- names and positions they need placed before them. Stops before `maxChars`; returns the payload,
-- the newest time included, and whether everything was included.
--   d|s|p|o|f<source>:<n>:<t>:<item>=<seen>,<qty>/...   loot by kind (fish: source = zone map)
--   v<npc>:<t>:<full>:<item>=<price>,<stack>,<limited>,<t>,<reaction>/...   a vendor's stock
--   n<npc>:<name>:<min>:<max>      an NPC not in the bundled data
--   i<item>:<name>:<quality>       an item not in the bundled data
--   x<npc>:<map>=<x>,<y>/...@<map>=...   where you met an NPC the bundled data has no position for
--   y<object>:...                  the same for an object
--   e<t>:<complete>                the end: newest time sent, 1 when nothing was left out
function Sync.BuildPayload(rec, since, maxChars)
  since = since or 0
  maxChars = maxChars or (Sync.CHUNK * Sync.MAX_PARTS)
  local data = ns.data or {}
  local entries = {}
  for _, kind in ipairs(KINDS) do
    local code = Sync.KIND_CODE[kind]
    for src, s in pairs(rec and rec[kind] or {}) do
      local t = s.t or 0
      if t >= since and (s.n or 0) > 0 then
        local parts, items = {}, {}
        for item, it in pairs(s.i or {}) do
          if #parts >= Sync.MAX_ITEMS then break end
          parts[#parts + 1] = item .. "=" .. (it[1] or 0) .. "," .. (it[2] or 0)
          items[#items + 1] = item
        end
        local e = { t = t, text = code .. src .. ":" .. s.n .. ":" .. t .. ":" .. table.concat(parts, "/"), items = items }
        if kind == "objs" then e.obj = src elseif kind ~= "fish" then e.npc = src end
        entries[#entries + 1] = e
      end
    end
  end
  for npc, v in pairs(rec and rec.vend or {}) do
    local t = v.t or 0
    if t >= since then
      local parts, items = {}, {}
      for item, x in pairs(v.i or {}) do
        -- (format 2: the reputation it needs, ",factionId,standing", when a tooltip said so)
        local q = type(x.q) == "table" and x.q[1] and x.q[2] and ("," .. x.q[1] .. "," .. x.q[2]) or ""
        parts[#parts + 1] = item .. "=" .. (x.p or 0) .. "," .. (x.s or 1) .. "," .. (x.l and 1 or 0) .. "," .. (x.t or 0) .. "," .. (x.r or 0) .. q
        items[#items + 1] = item
      end
      entries[#entries + 1] = { t = t, npc = npc, items = items,
        text = "v" .. npc .. ":" .. t .. ":" .. (v.full and 1 or 0) .. ":" .. table.concat(parts, "/") }
    end
  end
  table.sort(entries, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.text < b.text end)

  local function positions(store, id)
    local byMap = store and store[id]
    if not byMap then return nil end
    local maps = {}
    for uiMap, pts in pairs(byMap) do
      local p = {}
      for i = 1, min(#pts, 40) do p[i] = pts[i][1] .. "," .. pts[i][2] end
      if #p > 0 then maps[#maps + 1] = uiMap .. "=" .. table.concat(p, "/") end
    end
    return #maps > 0 and table.concat(maps, "@") or nil
  end
  local out, size, sent, newest, complete = {}, 0, {}, 0, true
  local function deps(e)
    local d = {}
    if e.npc and not sent["n" .. e.npc] then
      sent["n" .. e.npc] = true
      local nm = rec.names and rec.names[e.npc]
      if nm then d[#d + 1] = "n" .. e.npc .. ":" .. esc(nm[1]) .. ":" .. (nm[2] or 0) .. ":" .. (nm[3] or 0) end
      local row = data.npcs and data.npcs[e.npc]
      if not (row and row[5]) then
        local pos = positions(rec.pos, e.npc)
        if pos then d[#d + 1] = "x" .. e.npc .. ":" .. pos end
      end
    end
    if e.obj and not sent["y" .. e.obj] then
      sent["y" .. e.obj] = true
      local row = data.objects and data.objects[e.obj]
      if not (row and row[2]) then
        local pos = positions(rec.opos, e.obj)
        if pos then d[#d + 1] = "y" .. e.obj .. ":" .. pos end
      end
    end
    for _, item in ipairs(e.items) do
      if not sent["i" .. item] then
        sent["i" .. item] = true
        local it = rec.items and rec.items[item]
        if it then d[#d + 1] = "i" .. item .. ":" .. esc(it[1]) .. ":" .. (it[2] or 1) end
      end
    end
    return d
  end
  for _, e in ipairs(entries) do
    local group = deps(e)
    group[#group + 1] = e.text
    local text = table.concat(group, "~")
    if size + #text + 1 > maxChars and #out > 0 then complete = false break end
    out[#out + 1] = text
    size = size + #text + 1
    newest = max(newest, e.t)
  end
  out[#out + 1] = "e" .. newest .. ":" .. (complete and 1 or 0)
  return table.concat(out, "~"), newest, complete
end

---------------------------------------------------------------- merge
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

local function newPeer(name)
  local p = { name = name, t = 0, heard = 0, sources = 0, vend = {}, names = {}, items = {}, pos = {}, opos = {} }
  for _, kind in ipairs(KINDS) do p[kind] = {} end
  return p
end
Sync.NewPeer = newPeer

local function parsePositions(text)
  local byMap = {}
  for part in text:gmatch("[^@]+") do
    local uiMap, pts = part:match("^(%d+)=(.+)$")
    if uiMap then
      local list = {}
      for x, y in pts:gmatch("([%d%.]+),([%d%.]+)") do
        if #list < 40 then list[#list + 1] = { tonumber(x), tonumber(y) } end
      end
      if #list > 0 then byMap[tonumber(uiMap)] = list end
    end
  end
  return next(byMap) and byMap or nil
end

-- Merge a payload into one player's peer table: counts by maximum, vendor items by newest sighting,
-- names first-known, positions replaced. Returns the end marker's time (or nil) and completeness.
function Sync.MergePayload(peer, payload)
  local endT, complete
  for r in payload:gmatch("[^~]+") do
    local code = r:sub(1, 1)
    local kind = CODE_KIND[code]
    if kind then
      local src, n, t, items = r:match("^%a(%d+):(%d+):(%d+):(.*)$")
      if src then
        src, n, t = tonumber(src), min(num(n), Sync.MAX_COUNT), num(t)
        local bucket = peer[kind]
        local s = bucket[src]
        if not s and peer.sources < Sync.MAX_SOURCES then
          s = { n = 0, t = 0, i = {} }
          bucket[src] = s
          peer.sources = peer.sources + 1
        end
        if s then
          s.n, s.t = max(s.n, n), max(s.t, t)
          local k = count(s.i)
          for item, seen, qty in items:gmatch("(%d+)=(%d+),(%d+)") do
            item = tonumber(item)
            local it = s.i[item]
            if not it and k < Sync.MAX_ITEMS then it = { 0, 0 } s.i[item] = it k = k + 1 end
            if it then
              local sv = min(num(seen), s.n) -- an item can't be on more corpses than were looted
              it[1] = max(it[1], sv)
              it[2] = max(it[2], min(num(qty), sv * 1000))
            end
          end
        end
      end
    elseif code == "v" then
      local npc, t, full, items = r:match("^v(%d+):(%d+):(%d):(.*)$")
      if npc then
        npc, t = tonumber(npc), num(t)
        local v = peer.vend[npc]
        if not v then v = { t = 0, i = {} } peer.vend[npc] = v end
        if t >= v.t then v.full = full == "1" end
        v.t = max(v.t, t)
        -- "item=price,stack,limited,seen,reaction[,factionId,standing]" ("/" between items; the
        -- reputation part is format 2, older versions skip it)
        for tok in items:gmatch("[^/]+") do
          local item, p, st, l, it, rr, rest = tok:match("^(%d+)=(%d+),(%d+),(%d),(%d+),(%d+)(.*)$")
          if item then
            item = tonumber(item)
            local e = v.i[item]
            if not e or num(it) >= (e.t or 0) then
              local qf, qr = rest:match("^,(%d+),([0-7])$")
              v.i[item] = { p = num(p), s = num(st) > 1 and num(st) or nil, l = l == "1" or nil, t = num(it), r = num(rr) > 0 and num(rr) or nil,
                            q = qf and { tonumber(qf), tonumber(qr) } or nil }
            end
          end
        end
      end
    elseif code == "n" then
      local npc, name, lo, hi = r:match("^n(%d+):([^:]*):(%d+):(%d+)$")
      if npc and not peer.names[tonumber(npc)] then peer.names[tonumber(npc)] = { unesc(name), num(lo), num(hi) } end
    elseif code == "i" then
      local item, name, q = r:match("^i(%d+):([^:]*):(%d+)$")
      if item and not peer.items[tonumber(item)] then peer.items[tonumber(item)] = { unesc(name), num(q) } end
    elseif code == "x" or code == "y" then
      local id, pos = r:match("^%a(%d+):(.+)$")
      local byMap = id and parsePositions(pos)
      if byMap then (code == "x" and peer.pos or peer.opos)[tonumber(id)] = byMap end
    elseif code == "e" then
      local t, c = r:match("^e(%d+):(%d)$")
      endT, complete = tonumber(t), c == "1"
    end
  end
  return endT, complete
end

---------------------------------------------------------------- node (one player's protocol state)
-- env: rec() -> your recorder table; store() -> { peers = {}, anonId = }; opt(key); now();
--      send(text, channel, target) -> true when sent (false: throttled, try again later);
--      me = "Name-Realm"; version; build; notify(text); onMerged(); random(n) (optional)
local Node = {}
Node.__index = Node

function Sync.NewNode(env)
  return setmetatable({ env = env, queue = {}, peers = {}, pending = {}, asked = {}, served = {},
                        helloTo = {}, inbox = {}, nextId = 0, lastBroadcast = -math.huge, notified = false }, Node)
end

function Node:opt(key) return self.env.opt(key) end
function Node:now() return self.env.now() end

-- Is any part of sharing on (otherwise the node stays silent)?
function Node:Active() return self:opt("syncShare") or self:opt("syncUse") or self:opt("versionNotice") end

function Node:Origin()
  if not self:opt("syncAnonymous") then return self.env.me end
  local store = self.env.store()
  if not store.anonId then
    local r = self.env.random or math.random
    store.anonId = string.format("anon-%04x%04x", r(0, 65535), r(0, 65535))
  end
  return store.anonId
end

function Node:Enqueue(text, channel, target)
  if #self.queue >= Sync.QUEUE_MAX then return false end
  self.queue[#self.queue + 1] = { text = text, channel = channel, target = target }
  return true
end

function Node:HelloText()
  local flags = (self:opt("syncShare") and "s" or "-") .. (self:opt("syncUse") and "u" or "-")
  return table.concat({ "H", Sync.PROTO, esc(self.env.version), esc(self.env.build), esc(self:Origin()),
                        Sync.LastUpdate(self.env.rec()), flags, Sync.FORMAT }, "^")
end

-- Announce yourself on a channel ("GUILD", "PARTY", "RAID")
function Node:Broadcast(channel)
  if not self:Active() then return end
  self.lastBroadcast = self:now()
  self:Enqueue(self:HelloText(), channel)
end

-- Is a broadcast channel one the options let us listen on?
function Node:Trusted(channel)
  if channel == "GUILD" then return self:opt("syncGuild") == true end
  if channel == "PARTY" or channel == "RAID" then return self:opt("syncGroup") == true end
  return false
end

function Node:OnMessage(text, channel, sender)
  if type(text) ~= "string" or type(sender) ~= "string" or sender == self.env.me then return end
  local f = {}
  for field in (text .. "^"):gmatch("([^%^]*)%^") do f[#f + 1] = field end
  local kind = f[1]
  if kind == "H" then self:OnHello(f, channel, sender)
  elseif kind == "W" then self:OnWant(f, channel, sender)
  elseif kind == "D" then self:OnData(text, channel, sender) end
end

function Node:OnHello(f, channel, sender)
  if not self:Active() then return end
  local now = self:now()
  if channel == "WHISPER" then
    -- a reply to our own broadcast; anything else whispered at us is ignored
    if now - self.lastBroadcast > Sync.WHISPER_HELLO_TTL then return end
  elseif not self:Trusted(channel) then
    return
  end
  local proto, version, origin, t, flags = num(f[2]), unesc(f[3]), unesc(f[5]), num(f[6]), f[7] or ""
  -- 0.13.0-beta1/2 on Forever announced "Ab Cd-": the same player as "Ab Cd" (one origin, not two)
  origin = (origin:gsub("%-+$", ""))
  if proto < 1 or origin == "" then return end
  -- the format both of us understand: what their payload can say, and what we can read of it
  local format = min(num(f[8]), Sync.FORMAT)
  self.peers[sender] = { origin = origin, t = t, shares = flags:sub(1, 1) == "s", version = version, proto = proto, format = format }
  -- a newer Woogle: say so once a session
  if self:opt("versionNotice") and not self.notified and Sync.CompareVersions(version, self.env.version) > 0 then
    self.notified = true
    self.env.notify(string.format("Woogle %s is available (you have %s; seen from %s). Update it on CurseForge.",
      version, tostring(self.env.version), sender:match("^[^%-]+") or sender))
  end
  if proto ~= Sync.PROTO then return end -- talk data only with the same protocol
  -- introduce ourselves back once, so they can ask for our data too
  if channel ~= "WHISPER" and not self.helloTo[sender] then
    self.helloTo[sender] = true
    self:Enqueue(self:HelloText(), "WHISPER", sender)
  end
  -- ask for their records we don't have yet
  if self:opt("syncUse") and self.peers[sender].shares and origin ~= self:Origin() and Sync.Trustworthy(version) then
    local have = self.env.store().peers[origin]
    -- only what changed since we last heard, unless the format changed: then everything once
    local since = (have and have.format == format) and have.t or 0
    if t > since and (not self.asked[sender] or now - self.asked[sender] >= Sync.GAP) then
      self.asked[sender] = now
      self.pending[sender] = { origin = origin, at = now, since = since, format = format, version = version }
      self:Enqueue("W^" .. (since > 0 and since or 0), "WHISPER", sender)
    end
  end
end

function Node:OnWant(f, channel, sender)
  if channel ~= "WHISPER" or not self:opt("syncShare") then return end
  if not self.peers[sender] then return end -- only players who said hello on a channel we trust
  local now = self:now()
  if self.served[sender] and now - self.served[sender] < Sync.GAP then return end
  self.served[sender] = now
  local payload = Sync.BuildPayload(self.env.rec(), num(f[2]))
  self.nextId = self.nextId % 9999 + 1
  local total = math.ceil(#payload / Sync.CHUNK)
  for part = 1, total do
    local slice = payload:sub((part - 1) * Sync.CHUNK + 1, part * Sync.CHUNK)
    self:Enqueue("D^" .. self.nextId .. "^" .. part .. "^" .. total .. "^" .. slice, "WHISPER", sender)
  end
end

function Node:OnData(text, channel, sender)
  if channel ~= "WHISPER" then return end
  local pend = self.pending[sender]
  local now = self:now()
  if not pend or now - pend.at > Sync.PENDING_TTL then return end -- data nobody asked for is dropped
  local id, part, total, slice = text:match("^D%^(%d+)%^(%d+)%^(%d+)%^(.*)$")
  if not id then return end
  part, total = tonumber(part), tonumber(total)
  if total < 1 or total > Sync.MAX_PARTS + 1 or part < 1 or part > total then return end
  local key = sender .. "#" .. id
  local box = self.inbox[key]
  if not box then box = { parts = {}, got = 0, total = total } self.inbox[key] = box end
  if box.total ~= total or box.parts[part] then return end
  box.parts[part] = slice
  box.got = box.got + 1
  if box.got < total then return end
  self.inbox[key] = nil
  self.pending[sender] = nil
  self:Merge(pend.origin, sender, table.concat(box.parts), pend)
end

-- Store a complete answer under its origin. `req` is the request it answers: { since, format, version }.
function Node:Merge(origin, sender, payload, req)
  req = req or {}
  local store = self.env.store()
  store.peers = store.peers or {}
  local peer = store.peers[origin]
  if not peer then
    peer = newPeer(Sync.DisplayName(origin))
    store.peers[origin] = peer
  end
  local endT = Sync.MergePayload(peer, payload)
  -- The answer covers records from `since` up to endT (oldest first, so a cut-off answer is
  -- continued from endT). A full fetch (since 0) may end before the time we had: start from there.
  if endT then
    local since = req.since or peer.t or 0
    peer.t = since < (peer.t or 0) and max(endT, since) or max(peer.t or 0, endT)
  end
  peer.format = req.format or peer.format
  peer.version = req.version or peer.version
  peer.heard, peer.via = self:now(), sender
  -- keep the most recently heard players only
  local n = count(store.peers)
  while n > Sync.MAX_PEERS do
    local oldest, oldestT
    for o, p in pairs(store.peers) do if not oldestT or (p.heard or 0) < oldestT then oldest, oldestT = o, p.heard or 0 end end
    store.peers[oldest] = nil
    n = n - 1
  end
  if self.env.onMerged then self.env.onMerged() end
end

-- Send the next queued message; returns true when one went out.
function Node:Pump()
  local m = self.queue[1]
  if not m then return false end
  if self.env.send(m.text, m.channel, m.target) == false then return false end -- throttled: try again later
  table.remove(self.queue, 1)
  return true
end

function Node:QueueLength() return #self.queue end

---------------------------------------------------------------- stored peer data (DB reads this)
local function storeOf()
  if type(WoogleDB) ~= "table" then return nil end
  WoogleDB.sync = WoogleDB.sync or {}
  WoogleDB.sync.peers = WoogleDB.sync.peers or {}
  return WoogleDB.sync
end
Sync.Store = storeOf

-- Bring stored sync data up to date on load: migrate older shapes of WoogleDB.sync, then drop data
-- from versions below Sync.MIN_VERSION. Returns how many players' data was dropped.
-- Data stored by 0.13.0-beta1 has no format or version: the format check fetches it again once.
function Sync.Prepare(store)
  if type(store) ~= "table" then return 0 end
  store.peers = store.peers or {}
  -- (store.format nil = 0.13.0-beta1; its shape is format 1)
  store.format = Sync.STORE_FORMAT
  -- 0.13.0-beta1/2 named Forever players "Ab Cd-" (no realm): file such data under "Ab Cd"
  local renamed = {}
  for origin in pairs(store.peers) do if origin:find("%-$") then renamed[#renamed + 1] = origin end end
  for _, origin in ipairs(renamed) do
    local clean = (origin:gsub("%-+$", ""))
    if store.peers[clean] == nil then store.peers[clean] = store.peers[origin] end
    store.peers[origin] = nil
  end
  local dropped = 0
  for origin, p in pairs(store.peers) do
    if type(p) ~= "table" or not Sync.Trustworthy(p.version) then
      store.peers[origin] = nil
      dropped = dropped + 1
    end
  end
  return dropped
end

function Sync.Peers()
  local s = storeOf()
  return s and s.peers or {}
end

-- Forget one player's data (origin or display name, case-insensitive), or everyone's with "all"
function Sync.Forget(who)
  local s = storeOf()
  if not s then return 0 end
  local n = 0
  for origin, p in pairs(s.peers) do
    if who == "all" or origin:lower() == tostring(who):lower() or (p.name or ""):lower() == tostring(who):lower()
      or (origin:match("^([^%-]+)") or ""):lower() == tostring(who):lower() then
      s.peers[origin] = nil
      n = n + 1
    end
  end
  if n > 0 and ns.DB and ns.DB.InvalidatePeers then ns.DB.InvalidatePeers() end
  if n > 0 and ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
  return n
end

-- { { origin =, name =, sources =, vendors =, heard =, version = }, ... } most recently heard first
function Sync.List()
  local out = {}
  for origin, p in pairs(Sync.Peers()) do
    out[#out + 1] = { origin = origin, name = p.name or Sync.DisplayName(origin), sources = p.sources or 0, vendors = count(p.vend or {}),
                      heard = p.heard or 0, version = p.version }
  end
  table.sort(out, function(a, b) return a.heard > b.heard end)
  return out
end

---------------------------------------------------------------- client wiring
if not CreateFrame then return end -- headless test VM

local node
local plain = function(v) if type(issecretvalue) == "function" and issecretvalue(v) then return nil end return v end
local function opt(key) return ns.Options and ns.Options.Get(key) end

local function realmName()
  local r = GetNormalizedRealmName and plain(GetNormalizedRealmName())
  return type(r) == "string" and r or nil
end

local function myName()
  local name, realm = UnitFullName("player")
  return Sync.FullName(plain(name) or "?", plain(realm) or realmName())
end

local function fullSender(sender)
  sender = plain(sender)
  if type(sender) ~= "string" or sender == "" then return nil end
  return Sync.FullName(sender, realmName())
end

local function version()
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  return get and get(ADDON, "Version") or "0"
end

local function send(text, channel, target)
  local ok, res = pcall(C_ChatInfo.SendAddonMessage, Sync.PREFIX, text, channel, target)
  if not ok then return false end
  if res == nil or res == true then return true end
  local success = Enum and Enum.SendAddonMessageResult and Enum.SendAddonMessageResult.Success
  return res == success or res == 0
end

-- Broadcast on every channel the options allow
local function helloAll()
  if not node or not node:Active() then return end
  if opt("syncGuild") and IsInGuild and IsInGuild() then node:Broadcast("GUILD") end
  if opt("syncGroup") and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_HOME) then
    node:Broadcast(IsInRaid and IsInRaid(LE_PARTY_CATEGORY_HOME) and "RAID" or "PARTY")
  end
end
Sync.HelloAll = helloAll

-- Messages go out about one a second, out of combat and outside instances only
local function pump()
  if not node or node:QueueLength() == 0 then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if IsInInstance and IsInInstance() then return end
  node:Pump()
end

function Sync.Status()
  return { active = node ~= nil and node:Active() or false, queued = node and node:QueueLength() or 0, peers = Sync.List() }
end

local wasInGroup = false
local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("GROUP_ROSTER_UPDATE")
f:RegisterEvent("CHAT_MSG_ADDON")
f:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
  if event == "ADDON_LOADED" then
    if a1 ~= ADDON then return end
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(Sync.PREFIX) end
    Sync.Prepare(storeOf())
    node = Sync.NewNode({
      rec = function() return WoogleDB and WoogleDB.rec end,
      store = storeOf, opt = opt, now = function() return time() end, send = send,
      me = myName(), version = version(),
      build = (ns.data and ns.data.meta and tostring(ns.data.meta.generated or "")):sub(1, 10),
      notify = function(text) DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoogle|r: " .. text) end,
      onMerged = function()
        if ns.DB and ns.DB.InvalidatePeers then ns.DB.InvalidatePeers() end
        if ns.Search and ns.Search.Invalidate then ns.Search.Invalidate() end
      end,
      random = math.random,
    })
    Sync.node = node
    C_Timer.NewTicker(1, pump)
    C_Timer.NewTicker(900, helloAll)
  elseif event == "PLAYER_ENTERING_WORLD" then
    if a1 or a2 then -- first login (a1) or a reload (a2): introduce ourselves after the loading rush
      node.env.me = myName()
      C_Timer.After(15 + math.random(0, 15), helloAll)
    end
  elseif event == "GROUP_ROSTER_UPDATE" then
    local inGroup = IsInGroup and IsInGroup(LE_PARTY_CATEGORY_HOME) or false
    if inGroup and not wasInGroup and node and node:Active() and opt("syncGroup") then
      C_Timer.After(5 + math.random(0, 10), function()
        if IsInGroup(LE_PARTY_CATEGORY_HOME) then node:Broadcast(IsInRaid(LE_PARTY_CATEGORY_HOME) and "RAID" or "PARTY") end
      end)
    end
    wasInGroup = inGroup
  elseif event == "CHAT_MSG_ADDON" then
    if plain(a1) ~= Sync.PREFIX or not node then return end
    local text, channel, sender = plain(a2), plain(a3), fullSender(a4)
    if text and channel and sender then node:OnMessage(text, channel, sender) end
  end
end)
