-- The quest graph (Quests view, Graph mode): every quest linked to the selected one through any
-- number of prerequisites, chain steps and breadcrumbs (DB.GetQuestGraph), drawn as a layered
-- top-down graph with arrows from each quest to what follows it. Drag to pan, wheel to zoom.
--
-- QuestGraph.Layout is pure (tested headless by test-lua.mjs); the drawing is below
-- `if not CreateFrame`. The window (UI/Window.lua) creates the frame and sets the callbacks.
local ADDON, ns = ...
local DB = ns.DB
local QuestGraph = {}
ns.QuestGraph = QuestGraph

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

QuestGraph.NODE_W, QuestGraph.NODE_H = 176, 26
QuestGraph.GAP_X, QuestGraph.GAP_Y = 18, 46
QuestGraph.FAN_MAX, QuestGraph.BLOCK_COLS = 8, 4 -- more leaf quests than this under one quest: a block
QuestGraph.CELL_H, QuestGraph.BLOCK_PAD, QuestGraph.BLOCK_TITLE = 22, 6, 16
QuestGraph.DUMMY_W, QuestGraph.MARGIN, QuestGraph.LEAF_DROP = 8, 24, 16

---------------------------------------------------------------- layout (pure)
-- Layered layout of DB.GetQuestGraph's result:
-- 1. leaf quests that only one quest leads to, more than FAN_MAX of them, become a block (a grid
--    of cells under that quest, with one arrow into it);
-- 2. layers: each quest one layer below everything it needs (cycles are broken; their links
--    become "back" edges); a quest nothing leads to sits just above what it leads to;
-- 3. links that skip layers get invisible waypoints in the layers between, so they route around
--    the quests there;
-- 4. order inside each layer by the average position of the neighbours (alternating sweeps);
-- 5. x: each quest as close as the order allows to the average of its neighbours (straight chains);
-- 6. edges are drawn as vertical and horizontal segments, jogging in a lane of their own between
--    layers.
-- sortKey(questId) -> level, name orders a block's cells. Returns
-- { nodes = { [questId] = { x (centre), y (top), w, h, layer, inBlock } },
--   blocks = { { parents, ids, x, y, w, h, cols, rows } },
--   edges = { { from, to (questId or the block), rel, back, pts = { x1, y1, x2, y2, ... } } },
--   width, height, layers }
function QuestGraph.Layout(g, sortKey)
  local Q = QuestGraph
  local NW, NH, GX, GY = Q.NODE_W, Q.NODE_H, Q.GAP_X, Q.GAP_Y
  local outE, inE = {}, {}
  for _, q in ipairs(g.nodes) do outE[q], inE[q] = {}, {} end
  for _, e in ipairs(g.edges) do
    if outE[e.from] and inE[e.to] then
      table.insert(outE[e.from], e)
      table.insert(inE[e.to], e)
    end
  end

  -- 1. blocks of leaf quests: leaves that the same quests lead to (Forever's seven copies of
  --    The Great Outdoors each unlock the same 87 quests). More than FAN_MAX: a titled grid;
  --    two or more: a stack (one column), so leaves don't sit between quests that go on
  local inBlock, blocks = {}, {}
  local groups, order = {}, {}
  for _, c in ipairs(g.nodes) do
    if #outE[c] == 0 and #inE[c] > 0 then
      local ps = {}
      for _, e in ipairs(inE[c]) do ps[#ps + 1] = e.from end
      table.sort(ps)
      local key = table.concat(ps, ",")
      if not groups[key] then groups[key] = { parents = ps, leaves = {} } order[#order + 1] = key end
      table.insert(groups[key].leaves, c)
    end
  end
  for _, key in ipairs(order) do
    local leaves, p = groups[key].leaves, groups[key].parents
    if #leaves >= 2 then
      if sortKey then
        local keys = {}
        for _, c in ipairs(leaves) do local lv, nm = sortKey(c) keys[c] = { lv or 0, nm or "" } end
        table.sort(leaves, function(a, b)
          local ka, kb = keys[a], keys[b]
          if ka[1] ~= kb[1] then return ka[1] < kb[1] end
          if ka[2] ~= kb[2] then return ka[2] < kb[2] end
          return a < b
        end)
      end
      local titled = #leaves > Q.FAN_MAX
      local cols = titled and min(Q.BLOCK_COLS, #leaves) or 1
      local rows = ceil(#leaves / cols)
      local pad = titled and Q.BLOCK_PAD or 3
      local b = { isBlock = true, titled = titled, parents = p, ids = leaves, cols = cols, rows = rows, pad = pad,
                  w = cols * NW + (cols - 1) * 4 + 2 * pad,
                  h = (titled and Q.BLOCK_TITLE or 0) + rows * Q.CELL_H + (rows - 1) * 2 + 2 * pad }
      for _, c in ipairs(leaves) do inBlock[c] = b end
      blocks[#blocks + 1] = b
    end
  end

  -- units: quests outside blocks, and the blocks
  local units, unitOf = {}, {}
  for _, q in ipairs(g.nodes) do
    if not inBlock[q] then
      local u = { id = q, w = NW, h = NH }
      units[#units + 1] = u
      unitOf[q] = u
    end
  end
  for _, b in ipairs(blocks) do units[#units + 1] = b end
  local preds, succs = {}, {}
  for _, u in ipairs(units) do preds[u], succs[u] = {}, {} end
  local uedges, toBlock = {}, {}
  for _, e in ipairs(g.edges) do
    local a, b = unitOf[e.from], unitOf[e.to] or inBlock[e.to]
    if a and b and a ~= b then
      if b.isBlock then -- one link from each quest that leads to the block
        toBlock[b] = toBlock[b] or {}
        if not toBlock[b][a] then
          toBlock[b][a] = true
          local ue = { from = a, to = b, rel = e.rel, qfrom = e.from }
          uedges[#uedges + 1] = ue
          table.insert(succs[a], ue) table.insert(preds[b], ue)
        end
      else
        local ue = { from = a, to = b, rel = e.rel, qfrom = e.from, qto = e.to }
        uedges[#uedges + 1] = ue
        table.insert(succs[a], ue) table.insert(preds[b], ue)
      end
    end
  end

  -- 2. layers (Kahn's algorithm; a cycle is broken at its quest with the fewest unplaced links)
  local layer, done, indeg = {}, {}, {}
  local ready, rhead, ndone = {}, 1, 0
  for _, u in ipairs(units) do
    indeg[u] = #preds[u]
    if indeg[u] == 0 then ready[#ready + 1] = u end
  end
  while ndone < #units do
    local u
    while rhead <= #ready do
      local c = ready[rhead]
      rhead = rhead + 1
      if not done[c] then u = c break end
    end
    if not u then
      for _, c in ipairs(units) do
        if not done[c] and (not u or indeg[c] < indeg[u]) then u = c end
      end
      for _, ue in ipairs(preds[u]) do if not done[ue.from] then ue.back = true end end
    end
    local l = 0
    for _, ue in ipairs(preds[u]) do
      if not ue.back and done[ue.from] then l = max(l, layer[ue.from] + 1) end
    end
    layer[u] = l
    done[u] = true
    ndone = ndone + 1
    for _, ue in ipairs(succs[u]) do
      if done[ue.to] then ue.back = true
      elseif not ue.back then
        indeg[ue.to] = indeg[ue.to] - 1
        if indeg[ue.to] == 0 then ready[#ready + 1] = ue.to end
      end
    end
  end
  -- a quest nothing leads to sits just above the first quest it leads to
  for _, u in ipairs(units) do
    local hasPred = false
    for _, ue in ipairs(preds[u]) do if not ue.back then hasPred = true end end
    if not hasPred then
      local lo
      for _, ue in ipairs(succs[u]) do
        if not ue.back and (not lo or layer[ue.to] < lo) then lo = layer[ue.to] end
      end
      if lo and lo - 1 > layer[u] then layer[u] = lo - 1 end
    end
  end

  -- 3. waypoints for links that skip layers
  local up, down = {}, {}
  local function link(a, b)
    up[b] = up[b] or {}; table.insert(up[b], a)
    down[a] = down[a] or {}; table.insert(down[a], b)
  end
  local all = {}
  for _, u in ipairs(units) do all[#all + 1] = u end
  for _, ue in ipairs(uedges) do
    if not ue.back then
      local chain = { ue.from }
      for l = layer[ue.from] + 1, layer[ue.to] - 1 do
        local d = { dummy = true, w = Q.DUMMY_W, h = 0 }
        layer[d] = l
        all[#all + 1] = d
        chain[#chain + 1] = d
      end
      chain[#chain + 1] = ue.to
      for i = 1, #chain - 1 do link(chain[i], chain[i + 1]) end
      ue.chain = chain
    end
  end
  -- a block or stack taller than a quest reserves its width in the layers it reaches down into
  -- (so its own layer keeps a quest's height, and nothing below is placed under it)
  for _, u in ipairs(units) do
    if u.h > NH then
      local prev = u
      for l = layer[u] + 1, layer[u] + ceil((u.h - NH) / (NH + GY)) do
        local d = { dummy = true, occupant = true, owner = u, w = u.w + 12, h = 0 }
        layer[d] = l
        all[#all + 1] = d
        link(prev, d)
        prev = d
      end
    end
  end
  local leaf = {}
  for _, u in ipairs(units) do leaf[u] = #succs[u] == 0 end

  -- 4. order inside layers: first a walk from the top, then barycenter sweeps
  local layers, maxL, pos = {}, 0, {}
  for _, u in ipairs(all) do maxL = max(maxL, layer[u]) end
  for l = 0, maxL do layers[l] = {} end
  local seen = {}
  local function walk(u)
    if seen[u] then return end
    seen[u] = true
    table.insert(layers[layer[u]], u)
    for _, d in ipairs(down[u] or {}) do walk(d) end
  end
  for _, u in ipairs(all) do if not up[u] then walk(u) end end
  for _, u in ipairs(all) do walk(u) end
  local function renumber(L) for i, u in ipairs(L) do pos[u] = i end end
  for l = 0, maxL do renumber(layers[l]) end
  local bary = {}
  for sweep = 1, 12 do
    local downward = sweep % 2 == 1
    local from, to, step = 1, maxL, 1
    if not downward then from, to, step = maxL - 1, 0, -1 end
    for l = from, to, step do
      local L = layers[l]
      for _, u in ipairs(L) do
        local nb = downward and up[u] or down[u]
        if nb and #nb > 0 then
          local s = 0
          for _, v in ipairs(nb) do s = s + pos[v] end
          bary[u] = s / #nb
        else
          bary[u] = pos[u]
        end
      end
      table.sort(L, function(a, b) -- siblings: quests that go on first, leaves after them
        if bary[a] ~= bary[b] then return bary[a] < bary[b] end
        if (leaf[a] or false) ~= (leaf[b] or false) then return not leaf[a] end
        return pos[a] < pos[b]
      end)
      renumber(L)
    end
  end

  -- 5. x: as close to the neighbours' average as the order allows
  local x = {}
  local function thin(u) return u.dummy and not u.occupant end
  local function sep(a, b) return (a.w + b.w) / 2 + ((thin(a) or thin(b)) and 6 or GX) end
  for l = 0, maxL do
    local L, cx = layers[l], 0
    for i, u in ipairs(L) do
      if i == 1 then cx = u.w / 2 else cx = cx + sep(L[i - 1], u) end
      x[u] = cx
    end
    local shift = (x[L[1]] + x[L[#L]]) / 2
    for _, u in ipairs(L) do x[u] = x[u] - shift end
  end
  local function place(L, want)
    local n = #L
    local F, B = {}, {}
    for i = 1, n do
      F[i] = want[i]
      if i > 1 then F[i] = max(F[i], F[i - 1] + sep(L[i - 1], L[i])) end
    end
    for i = n, 1, -1 do
      B[i] = want[i]
      if i < n then B[i] = min(B[i], B[i + 1] - sep(L[i], L[i + 1])) end
    end
    for i = 1, n do x[L[i]] = (F[i] + B[i]) / 2 end
  end
  for pass = 1, 8 do
    local downward = pass % 2 == 1
    local from, to, step = 1, maxL, 1
    if not downward then from, to, step = maxL - 1, 0, -1 end
    for l = from, to, step do
      local L, want = layers[l], {}
      for i, u in ipairs(L) do
        local nb = downward and up[u] or down[u]
        if nb and #nb > 0 then
          local s = 0
          for _, v in ipairs(nb) do s = s + x[v] end
          want[i] = s / #nb
        else
          want[i] = x[u]
        end
      end
      place(L, want)
    end
  end
  -- a block's reserved space sits exactly under it: shift the rest of the layer to make room
  -- (top-down, so a block moved this way carries its own reservations along)
  for l = 0, maxL do
    local L, pinned = layers[l], 0
    for i, d in ipairs(L) do
      if d.occupant then
        local delta = x[d.owner] - x[d]
        if delta > 0 then
          for j = i, #L do x[L[j]] = x[L[j]] + delta end
        elseif delta < 0 then
          -- move this side left, but not into an earlier pinned reservation (rare: then it stays)
          local fits = pinned == 0 or x[L[pinned + 1]] + delta >= x[L[pinned]] + sep(L[pinned], L[pinned + 1])
          if fits then for j = pinned + 1, i do x[L[j]] = x[L[j]] + delta end end
        end
        pinned = i
      end
    end
  end
  local left, right = math.huge, -math.huge
  for _, u in ipairs(all) do
    left = min(left, x[u] - u.w / 2)
    right = max(right, x[u] + u.w / 2)
  end
  local dx = Q.MARGIN - left
  for _, u in ipairs(all) do x[u] = x[u] + dx end
  right = right + dx

  -- y: layer tops. In a layer that has both, leaves (quests that lead nowhere) hang a little lower
  -- than the quests that go on, so dead ends read apart from the paths through the graph.
  local top, hgt, drop, y = {}, {}, {}, Q.MARGIN
  for l = 0, maxL do
    local h, hasLeaf, hasPath = 0, false, false
    for _, u in ipairs(layers[l]) do
      if not u.dummy then
        h = max(h, min(u.h, NH)) -- taller blocks reach down over occupants
        if leaf[u] then hasLeaf = true else hasPath = true end
      end
    end
    if h == 0 then h = NH end
    drop[l] = (hasLeaf and hasPath) and Q.LEAF_DROP or 0
    top[l], hgt[l] = y, h + drop[l]
    y = y + hgt[l] + GY
  end
  local height = y - GY + Q.MARGIN
  local function yOf(u) return top[layer[u]] + ((leaf[u] and not u.dummy) and drop[layer[u]] or 0) end

  local out = { nodes = {}, blocks = {}, edges = {}, layers = maxL + 1 }
  for _, u in ipairs(units) do
    if u.isBlock then
      u.x, u.y, u.layer = x[u], yOf(u), layer[u]
      local left0 = u.x - u.w / 2
      for i, q in ipairs(u.ids) do
        local col, row = (i - 1) % u.cols, floor((i - 1) / u.cols)
        out.nodes[q] = { x = left0 + u.pad + col * (NW + 4) + NW / 2,
                         y = u.y + u.pad + (u.titled and Q.BLOCK_TITLE or 0) + row * (Q.CELL_H + 2),
                         w = NW, h = Q.CELL_H, layer = u.layer, inBlock = true }
      end
      out.blocks[#out.blocks + 1] = u
    else
      out.nodes[u.id] = { x = x[u], y = yOf(u), w = u.w, h = u.h, layer = layer[u] }
    end
  end

  -- 6. edge routes: one lane per source between two layers
  local lanes = {}
  for l = 0, maxL do lanes[l] = {} end
  for _, ue in ipairs(uedges) do
    if ue.chain then
      for i = 1, #ue.chain - 1 do
        local a = ue.chain[i]
        lanes[layer[a]][a] = true
      end
    end
  end
  local laneY = {}
  for l = 0, maxL do
    local srcs = {}
    for a in pairs(lanes[l]) do srcs[#srcs + 1] = a end
    table.sort(srcs, function(a, b) return x[a] < x[b] end)
    local bottom, n = top[l] + hgt[l], #srcs
    local stepY = n > 1 and min(6, (GY - 22) / (n - 1)) or 0
    local first = bottom + GY / 2 - stepY * (n - 1) / 2
    for i, a in ipairs(srcs) do laneY[a] = first + (i - 1) * stepY end
  end
  local backLane = right + 14
  for _, ue in ipairs(uedges) do
    local pts = {}
    local function add(px, py)
      local n = #pts
      if n >= 2 and pts[n - 1] == px and pts[n] == py then return end
      pts[n + 1], pts[n + 2] = px, py
    end
    local a, b = ue.from, ue.to
    if ue.chain then
      add(x[a], yOf(a) + a.h)
      for i = 1, #ue.chain - 1 do
        local s, t = ue.chain[i], ue.chain[i + 1]
        if s.dummy then add(x[s], top[layer[s]] + hgt[layer[s]]) end
        local jy = laneY[s]
        add(x[s], jy)
        add(x[t], jy)
        add(x[t], yOf(t))
      end
    else -- a back link (a cycle): out to the right, up, and in from above
      local ty = yOf(b)
      add(x[a], yOf(a) + a.h)
      add(x[a], yOf(a) + a.h + 8)
      add(backLane, yOf(a) + a.h + 8)
      add(backLane, ty - 10)
      add(x[b], ty - 10)
      add(x[b], ty)
      backLane = backLane + 6
    end
    out.edges[#out.edges + 1] = { from = ue.qfrom, to = ue.qto or b, toBlock = b.isBlock and b or nil,
                                  rel = ue.rel, back = ue.back, pts = pts }
  end
  out.width = max(right, backLane) + Q.MARGIN
  out.height = height
  return out
end

-- The graph without some quests (hide(questId) true; the graph's root always stays): each quest
-- left keeps arrows from the nearest quests left before it, through the hidden ones, with the
-- kind of its own link. Returns a new graph in DB.GetQuestGraph's shape (hidden = how many).
function QuestGraph.HideQuests(g, hide)
  local parents = {}
  for _, e in ipairs(g.edges) do
    parents[e.to] = parents[e.to] or {}
    table.insert(parents[e.to], e)
  end
  local function keep(q) return q == g.root or not hide(q) end
  local out = { root = g.root, nodes = {}, set = {}, edges = {}, truncated = g.truncated, hidden = 0 }
  for _, q in ipairs(g.nodes) do
    if keep(q) then
      out.nodes[#out.nodes + 1] = q
      out.set[q] = true
    else
      out.hidden = out.hidden + 1
    end
  end
  local RANK = { all = 4, req = 3, one = 2, crumb = 1 }
  local seen = {}
  local function edge(a, b, rel)
    local key = a .. ">" .. b
    local e = seen[key]
    if e then
      if RANK[rel] > RANK[e.rel] then e.rel = rel end
      return
    end
    e = { from = a, to = b, rel = rel }
    seen[key] = e
    out.edges[#out.edges + 1] = e
  end
  for _, q in ipairs(out.nodes) do
    local visited = {}
    local function up(p, rel)
      if visited[p] then return end
      visited[p] = true
      if out.set[p] then edge(p, q, rel) return end
      for _, e in ipairs(parents[p] or {}) do up(e.from, rel) end
    end
    for _, e in ipairs(parents[q] or {}) do up(e.from, e.rel) end
  end
  return out
end

-- The graph and layout for a quest, with the faction and class filters (settings: bothSides,
-- allClasses) and, with settings.hideDone, without completed quests (isDone(questId)).
-- Returns graph, layout.
function QuestGraph.Build(id, settings, isDone)
  settings = settings or {}
  local side, classBit = 0, nil
  if not settings.bothSides then
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    side = faction == "Alliance" and 1 or faction == "Horde" and 2 or 0
  end
  if not settings.allClasses and UnitClass then
    local _, _, classId = UnitClass("player")
    if type(classId) == "number" and classId > 0 then classBit = 2 ^ (classId - 1) end
  end
  local function include(q)
    local _, _, qside, classes = DB.QuestBasics(q)
    if side ~= 0 and qside ~= 0 and qside ~= side then return false end
    if classBit and classes and classes > 0 and floor(classes / classBit) % 2 == 0 then return false end
    return true
  end
  local g = DB.GetQuestGraph(id, include)
  if settings.hideDone and isDone then g = QuestGraph.HideQuests(g, isDone) end
  local layout = QuestGraph.Layout(g, function(q) local name, level = DB.QuestBasics(q) return level, name end)
  return g, layout
end

---------------------------------------------------------------- drawing (client only)
if not CreateFrame then return end

QuestGraph.callbacks = {} -- set by the window: select(id), open(id), menu(owner, id), tooltip(owner, id), status(id), isDone(id)
QuestGraph.EDGE_COLOR = {
  req = { 1, 0.82, 0 }, all = { 1, 0.6, 0.2 }, one = { 0.4, 0.7, 1 }, crumb = { 0.6, 0.6, 0.6 }, back = { 0.9, 0.4, 0.4 },
}
QuestGraph.STATUS_BORDER = {
  done = { 0.25, 0.8, 0.4 }, ready = { 0.25, 0.8, 0.4 }, active = { 1, 0.82, 0 }, open = { 0.85, 0.85, 0.85 }, locked = { 0.4, 0.4, 0.4 },
}
QuestGraph.MIN_ZOOM, QuestGraph.MAX_ZOOM = 0.25, 1.6

local G -- the graph frame (QuestGraph.Create)
local cur = { zoom = 1, ox = 0, oy = 0 } -- graph, layout, root, selected, key, edgesOf
local pool = { nodes = {}, segs = {}, heads = {}, blocks = {} }
local used = { nodes = 0, segs = 0, heads = 0, blocks = 0 }

function QuestGraph.Settings()
  if type(WoogleDB) ~= "table" then return {} end
  WoogleDB.ui = WoogleDB.ui or {}
  WoogleDB.ui.graph = WoogleDB.ui.graph or {}
  return WoogleDB.ui.graph
end

local function take(kind, make)
  used[kind] = used[kind] + 1
  local obj = pool[kind][used[kind]]
  if not obj then
    obj = make()
    pool[kind][used[kind]] = obj
  end
  obj:Show()
  return obj
end

local function releaseAll()
  for kind, list in pairs(pool) do
    for i = 1, #list do list[i]:Hide() end
    used[kind] = 0
  end
end

---- pan and zoom: a canvas point (X, Y) shows at ((ox + X) * zoom, (oy + Y) * zoom) in the view
function QuestGraph.ApplyView()
  if not G then return end
  local c = G.canvas
  c:SetScale(cur.zoom)
  c:ClearAllPoints()
  c:SetPoint("TOPLEFT", G.view, "TOPLEFT", cur.ox, -cur.oy)
end

-- the cursor in view coordinates (y down)
local function cursorInView()
  local x, y = GetCursorPosition()
  local s = G.view:GetEffectiveScale()
  if type(s) ~= "number" or s <= 0 then s = 1 end
  return x / s - (G.view:GetLeft() or 0), (G.view:GetTop() or 0) - y / s
end

local function viewSize()
  local w, h = G.view:GetWidth(), G.view:GetHeight()
  if type(w) ~= "number" or w <= 0 then w = 600 end
  if type(h) ~= "number" or h <= 0 then h = 400 end
  return w, h
end

function QuestGraph.Fit()
  local L = cur.layout
  if not L then return end
  local vw, vh = viewSize()
  local z = min(vw / L.width, vh / L.height, 1)
  cur.zoom = max(QuestGraph.MIN_ZOOM, z)
  cur.ox = max(0, (vw / cur.zoom - L.width) / 2)
  cur.oy = max(0, (vh / cur.zoom - L.height) / 2)
  QuestGraph.ApplyView()
end

function QuestGraph.CenterOn(id)
  local n = cur.layout and cur.layout.nodes[id]
  if not n then return end
  local w = G.view:GetWidth()
  cur.needCenter = (type(w) ~= "number" or w <= 0) and id or nil -- not laid out yet: again on OnSizeChanged
  local vw, vh = viewSize()
  cur.ox = vw / (2 * cur.zoom) - n.x
  cur.oy = vh / (2 * cur.zoom) - (n.y + n.h / 2)
  QuestGraph.ApplyView()
end

function QuestGraph.ZoomAt(delta)
  local cx, cy = cursorInView()
  local X, Y = cx / cur.zoom - cur.ox, cy / cur.zoom - cur.oy
  cur.zoom = max(QuestGraph.MIN_ZOOM, min(QuestGraph.MAX_ZOOM, cur.zoom * (delta > 0 and 1.15 or 1 / 1.15)))
  cur.ox, cur.oy = cx / cur.zoom - X, cy / cur.zoom - Y
  QuestGraph.ApplyView()
end

local function dragUpdate()
  local d = cur.drag
  if not d then return end
  local cx, cy = cursorInView()
  cur.ox = d.ox + (cx - d.cx) / cur.zoom
  cur.oy = d.oy + (cy - d.cy) / cur.zoom
  QuestGraph.ApplyView()
end

local function viewMouseDown(self, button)
  if button ~= "LeftButton" then return end
  local cx, cy = cursorInView()
  cur.drag = { cx = cx, cy = cy, ox = cur.ox, oy = cur.oy }
  self:SetScript("OnUpdate", dragUpdate)
end

local function viewMouseUp(self)
  cur.drag = nil
  self:SetScript("OnUpdate", nil)
end

---- nodes
local function nodeClick(self, button)
  local cb = QuestGraph.callbacks
  if button == "RightButton" then
    if cb.menu then cb.menu(self, self.qid) end
    return
  end
  cur.keepView = true -- selecting from the graph keeps the view where it is
  if cb.select then cb.select(self.qid) end
end

local function nodeDoubleClick(self)
  if QuestGraph.callbacks.open then QuestGraph.callbacks.open(self.qid) end
end

-- hovering a quest: its links stand out, the rest dim
local function setEdgeAlpha(rec, a)
  for _, s in ipairs(rec.segs) do s:SetAlpha(a) end
  if rec.head then rec.head:SetAlpha(a) end
end

-- Tooltips: by default only while a key is held (option graphTooltipKey, Shift), so hovering a
-- quest to see its links doesn't cover them; the toolbar's checkbox (tipOnKey) shows them always.
QuestGraph.KEY_DOWN = { shift = "IsShiftKeyDown", ctrl = "IsControlKeyDown", alt = "IsAltKeyDown" }
QuestGraph.KEY_NAME = { shift = "Shift", ctrl = "Ctrl", alt = "Alt" }

function QuestGraph.TipKey()
  local k = ns.Options and ns.Options.Get("graphTooltipKey")
  return QuestGraph.KEY_DOWN[k] and k or "shift"
end

function QuestGraph.TipAllowed()
  if QuestGraph.Settings().tipOnKey == false then return true end
  local isDown = _G[QuestGraph.KEY_DOWN[QuestGraph.TipKey()]]
  return type(isDown) == "function" and isDown() and true or false
end

local function showTip(b)
  local cb = QuestGraph.callbacks
  if not cb.tooltip then return end
  GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
  cb.tooltip(b, b.qid)
  GameTooltip:AddLine("Click: select  ·  double-click: details  ·  right-click: add to a list", 0.5, 0.8, 1, true)
  GameTooltip:Show()
end

-- the key pressed or let go while over a quest
local function modifierChanged()
  local b = cur.hover
  if not b then return end
  if QuestGraph.TipAllowed() then showTip(b)
  elseif GameTooltip:GetOwner() == b then GameTooltip:Hide() end
end

local function nodeEnter(self)
  cur.hover = self
  if QuestGraph.TipAllowed() then showTip(self) end
  pcall(G.RegisterEvent, G, "MODIFIER_STATE_CHANGED")
  local mine = cur.edgesOf and cur.edgesOf[self.qid]
  if mine and cur.edgeRecs then
    for _, rec in ipairs(cur.edgeRecs) do setEdgeAlpha(rec, 0.18) end
    for _, rec in ipairs(mine) do setEdgeAlpha(rec, 1) end
  end
end

local function nodeLeave()
  cur.hover = nil
  pcall(G.UnregisterEvent, G, "MODIFIER_STATE_CHANGED")
  GameTooltip:Hide()
  if cur.edgeRecs then for _, rec in ipairs(cur.edgeRecs) do setEdgeAlpha(rec, 0.85) end end
end

local function makeNode()
  local b = CreateFrame("Button", nil, G.canvas, "BackdropTemplate")
  if b.SetBackdrop then
    b:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    tile = true, tileSize = 16, edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
  end
  b.label = b:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  b.label:SetPoint("LEFT", 6, 0)
  b.label:SetPoint("RIGHT", -24, 0)
  b.label:SetJustifyH("LEFT")
  if b.label.SetWordWrap then b.label:SetWordWrap(false) end
  b.level = b:CreateFontString(nil, "ARTWORK", "WoogleFontDisableSmall")
  b.level:SetPoint("RIGHT", -5, 0)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", nodeClick)
  b:SetScript("OnDoubleClick", nodeDoubleClick)
  b:SetScript("OnEnter", nodeEnter)
  b:SetScript("OnLeave", nodeLeave)
  return b
end

-- colours for a quest's box: selected, or by status (done, in your log, available, locked)
function QuestGraph.StyleNode(b)
  local status = b.status or "open"
  local border = QuestGraph.STATUS_BORDER[status] or QuestGraph.STATUS_BORDER.open
  if not b.SetBackdropColor then return end
  if b.qid == cur.selected then
    b:SetBackdropColor(0.08, 0.26, 0.5, 0.95)
    b:SetBackdropBorderColor(0.3, 0.85, 1, 1)
  else
    b:SetBackdropColor(0.06, 0.06, 0.06, 0.92)
    b:SetBackdropBorderColor(border[1], border[2], border[3], 1)
  end
  local dim = status == "locked" and b.qid ~= cur.selected
  b.label:SetTextColor(dim and 0.6 or 1, dim and 0.6 or 1, dim and 0.6 or 1)
end

local function drawNode(qid, n)
  local b = take("nodes", makeNode)
  b.qid = qid
  b:SetFrameLevel((G.canvas:GetFrameLevel() or 0) + 3) -- above the blocks (pooled frames keep old levels)
  b:ClearAllPoints()
  b:SetPoint("TOPLEFT", G.canvas, "TOPLEFT", n.x - n.w / 2, -n.y)
  b:SetSize(n.w, n.h)
  local name, level = DB.QuestBasics(qid)
  b.label:SetText(name or ("quest " .. qid))
  b.level:SetText(level and level > 0 and tostring(level) or "")
  b.status = QuestGraph.callbacks.status and QuestGraph.callbacks.status(qid) or "open"
  QuestGraph.StyleNode(b)
  return b
end

---- edges: vertical and horizontal segments, an arrowhead into the quest below
local function makeSeg() return G.canvas:CreateTexture(nil, "BORDER") end
local function makeHead()
  local t = G.canvas:CreateTexture(nil, "ARTWORK")
  t:SetTexture("Interface\\Buttons\\UI-SortArrow")
  t:SetTexCoord(0, 0.5625, 0, 1) -- pointing down
  return t
end

local function drawEdge(e)
  local color = QuestGraph.EDGE_COLOR[e.back and "back" or e.rel] or QuestGraph.EDGE_COLOR.req
  local thick = e.rel == "all" and 3 or 2
  local rec = { segs = {} }
  local p = e.pts
  for i = 1, #p - 3, 2 do
    local x1, y1, x2, y2 = p[i], p[i + 1], p[i + 2], p[i + 3]
    if x1 ~= x2 or y1 ~= y2 then
      local s = take("segs", makeSeg)
      s:SetColorTexture(color[1], color[2], color[3], 1)
      s:ClearAllPoints()
      if y1 == y2 then
        s:SetPoint("TOPLEFT", G.canvas, "TOPLEFT", min(x1, x2) - thick / 2, -(y1 - thick / 2))
        s:SetSize(math.abs(x2 - x1) + thick, thick)
      else
        s:SetPoint("TOPLEFT", G.canvas, "TOPLEFT", x1 - thick / 2, -(min(y1, y2) - thick / 2))
        s:SetSize(thick, math.abs(y2 - y1) + thick)
      end
      s:SetAlpha(0.85)
      rec.segs[#rec.segs + 1] = s
    end
  end
  if #p >= 4 then
    local h = take("heads", makeHead)
    h:ClearAllPoints()
    h:SetSize(11, 9)
    h:SetPoint("TOPLEFT", G.canvas, "TOPLEFT", p[#p - 1] - 5.5, -(p[#p] - 9))
    h:SetVertexColor(color[1], color[2], color[3], 1)
    h:SetAlpha(0.85)
    rec.head = h
  end
  return rec
end

local function makeBlock()
  local f = CreateFrame("Frame", nil, G.canvas, "BackdropTemplate")
  if f.SetBackdrop then
    f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                    tile = true, tileSize = 16, edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    f:SetBackdropColor(0.12, 0.1, 0.05, 0.6)
    f:SetBackdropBorderColor(0.6, 0.5, 0.3, 0.8)
  end
  f.title = f:CreateFontString(nil, "ARTWORK", "WoogleFontNormalSmall")
  f.title:SetPoint("TOPLEFT", 7, -5)
  return f
end

---- the whole graph
function QuestGraph.Restyle()
  for i = 1, used.nodes do QuestGraph.StyleNode(pool.nodes[i]) end
end

function QuestGraph.Draw()
  releaseAll()
  local L = cur.layout
  G.canvas:SetSize(L.width, L.height)
  cur.edgeRecs, cur.edgesOf = {}, {}
  for _, e in ipairs(L.edges) do
    local rec = drawEdge(e)
    cur.edgeRecs[#cur.edgeRecs + 1] = rec
    for _, q in ipairs({ e.from, not e.toBlock and e.to or nil }) do
      cur.edgesOf[q] = cur.edgesOf[q] or {}
      table.insert(cur.edgesOf[q], rec)
    end
    if e.toBlock then
      for _, q in ipairs(e.toBlock.ids) do
        cur.edgesOf[q] = cur.edgesOf[q] or {}
        table.insert(cur.edgesOf[q], rec)
      end
    end
  end
  for _, b in ipairs(L.blocks) do
    local f = take("blocks", makeBlock)
    f:SetFrameLevel((G.canvas:GetFrameLevel() or 0) + 1)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", G.canvas, "TOPLEFT", b.x - b.w / 2, -b.y)
    f:SetSize(b.w, b.h)
    f.title:SetText(b.titled and (#b.ids .. " quests") or "") -- a stack has no title
  end
  for qid, n in pairs(L.nodes) do drawNode(qid, n) end
end

local function settingsKey(s)
  return (s.bothSides and "b" or "-") .. (s.allClasses and "c" or "-") .. (s.hideDone and "d" or "-")
end

local function isDone(q) return QuestGraph.callbacks.isDone ~= nil and QuestGraph.callbacks.isDone(q) == true end

-- Show the graph around a quest. A quest already in the drawn graph (same filters) is only
-- re-highlighted; anything else is laid out and drawn anew, centred on the quest.
function QuestGraph.Show(id)
  if not G then return end
  local s = QuestGraph.Settings()
  local key = settingsKey(s)
  local keep = cur.keepView
  cur.keepView = nil
  cur.selected = id
  if cur.graph and cur.key == key and cur.graph.set[id] then
    QuestGraph.Restyle()
    if not keep then QuestGraph.CenterOn(id) end
    QuestGraph.UpdateInfo()
    return
  end
  cur.graph, cur.layout = QuestGraph.Build(id, s, isDone)
  cur.key, cur.root = key, id
  QuestGraph.Draw()
  if cur.zoom < QuestGraph.MIN_ZOOM then cur.zoom = 1 end
  QuestGraph.CenterOn(id)
  QuestGraph.UpdateInfo()
end

-- quest statuses changed (accepted, turned in): recolour without a new layout, or, hiding
-- completed quests, lay out again (keeping the view where it is)
function QuestGraph.RefreshStatus()
  if not (G and G:IsShown()) then return end
  local hiding, newlyDone = QuestGraph.Settings().hideDone, false
  for i = 1, used.nodes do
    local b = pool.nodes[i]
    b.status = QuestGraph.callbacks.status and QuestGraph.callbacks.status(b.qid) or "open"
    if hiding and b.status == "done" and b.qid ~= cur.root then newlyDone = true end
  end
  if newlyDone and cur.selected then -- a quest shown was just completed: lay out without it
    cur.graph, cur.keepView = nil, true
    QuestGraph.Show(cur.selected)
    return
  end
  QuestGraph.Restyle()
end

function QuestGraph.UpdateInfo()
  local g = cur.graph
  if not (G and g) then return end
  local n = #g.nodes
  G.info:SetText(n .. (n == 1 and " quest" or " quests") .. (g.truncated and " (the first " .. n .. ")" or "")
    .. ((g.hidden or 0) > 0 and ("  |cff888888+" .. g.hidden .. " completed|r") or ""))
end

local function filterClick(self)
  QuestGraph.Settings()[self.key] = self:GetChecked() and true or false
  cur.graph = nil
  if cur.selected then QuestGraph.Show(cur.selected) end
end

local function toolButton(text, width, onClick)
  local b = ns.Theme.Button(G)
  b:SetSize(width, 20)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function toolCheck(key, text, anchor, onClick, checked, parent)
  local c = CreateFrame("CheckButton", nil, parent or G, "UICheckButtonTemplate")
  ns.Theme.Check(c)
  c:SetSize(22, 22)
  if anchor then c:SetPoint("LEFT", anchor, "RIGHT", 10, 0) end
  c.key = key
  c.label = c:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 1, 0)
  c.label:SetText(text)
  c:SetChecked(checked and true or false)
  c:SetScript("OnClick", onClick)
  return c
end

local function tipCheckClick(self)
  QuestGraph.Settings().tipOnKey = self:GetChecked() and true or false
  modifierChanged()
end

-- the checkbox names the key chosen in the options
function QuestGraph.UpdateTipCheck()
  if not G then return end
  G.tipOnKey.label:SetText("Tooltip with " .. QuestGraph.KEY_NAME[QuestGraph.TipKey()])
  G.tipOnKey:SetChecked(QuestGraph.Settings().tipOnKey ~= false)
end

-- The graph frame: a toolbar (Fit, Center, filters, tooltips) over a clipped, pannable view, with
-- the count and the legend in a strip along the view's bottom.
function QuestGraph.Create(parent)
  G = CreateFrame("Frame", nil, parent)
  local s = QuestGraph.Settings()
  local fit = toolButton("Fit", 44, QuestGraph.Fit)
  fit:SetPoint("TOPLEFT", G, "TOPLEFT", 0, 0)
  local center = toolButton("Center", 58, function() if cur.selected then QuestGraph.CenterOn(cur.selected) end end)
  center:SetPoint("LEFT", fit, "RIGHT", 4, 0)
  G.bothSides = toolCheck("bothSides", "Both factions", center, filterClick, s.bothSides)
  G.allClasses = toolCheck("allClasses", "All classes", G.bothSides.label, filterClick, s.allClasses)
  G.hideDone = toolCheck("hideDone", "Hide completed", G.allClasses.label, filterClick, s.hideDone)
  G:SetScript("OnEvent", modifierChanged)
  local view = CreateFrame("Frame", nil, G, "BackdropTemplate")
  view:SetPoint("TOPLEFT", G, "TOPLEFT", 0, -26)
  view:SetPoint("BOTTOMRIGHT", G, "BOTTOMRIGHT", 0, 0)
  if view.SetBackdrop then
    view:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                       tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    view:SetBackdropColor(0.03, 0.03, 0.03, 0.9)
    view:SetBackdropBorderColor(0.5, 0.44, 0.3, 0.9)
  end
  ns.Theme.Panel(view, 0.9)
  if view.SetClipsChildren then view:SetClipsChildren(true) end
  view:EnableMouse(true)
  view:EnableMouseWheel(true)
  view:SetScript("OnMouseDown", viewMouseDown)
  view:SetScript("OnMouseUp", viewMouseUp)
  view:SetScript("OnHide", viewMouseUp)
  view:SetScript("OnMouseWheel", function(_, delta) QuestGraph.ZoomAt(delta) end)
  view:SetScript("OnSizeChanged", function() if cur.needCenter then QuestGraph.CenterOn(cur.needCenter) end end)
  G.view = view
  G.canvas = CreateFrame("Frame", nil, view)
  G.canvas:SetSize(10, 10)
  -- the strip along the bottom (above the canvas): the tooltip checkbox, the count, the legend
  local bar = CreateFrame("Frame", nil, view)
  bar:SetPoint("BOTTOMLEFT", view, "BOTTOMLEFT", 4, 4)
  bar:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT", -4, 4)
  bar:SetHeight(20)
  bar:SetFrameLevel((view:GetFrameLevel() or 0) + 50)
  bar.bg = bar:CreateTexture(nil, "BACKGROUND")
  bar.bg:SetAllPoints()
  bar.bg:SetColorTexture(0, 0, 0, 0.65)
  G.tipOnKey = toolCheck("tipOnKey", "", nil, tipCheckClick, s.tipOnKey ~= false, bar)
  G.tipOnKey:SetSize(20, 20)
  G.tipOnKey:SetPoint("LEFT", bar, "LEFT", 2, 0)
  QuestGraph.UpdateTipCheck()
  G.info = bar:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  G.info:SetPoint("LEFT", G.tipOnKey.label, "RIGHT", 14, 0)
  G.legend = bar:CreateFontString(nil, "ARTWORK", "WoogleFontHighlightSmall")
  G.legend:SetPoint("RIGHT", bar, "RIGHT", -6, 0)
  G.legend:SetText("|cffffd100required|r  |cffff9933needs all|r  |cff66b3ffone of|r  |cff999999breadcrumb|r")
  G.bar = bar
  QuestGraph.ApplyView()
  G:Hide()
  QuestGraph.frame = G
  return G
end

-- for tests: what is drawn
function QuestGraph.State() return cur, used, pool end
