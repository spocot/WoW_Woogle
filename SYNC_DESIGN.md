# Recorder sync between players (design)

Status: built (all three phases) in `Recorder/Sync.lua`, pooled into lookups by `Core/DB.lua`,
settings in Options > Sharing, `/woogle sync`. Written 2026-12-02. Idea 21 (built: `FEATURES.md`; the export into the bundled data is still open in `IMPROVEMENTS.md`).

What the build does differently from the design below:

- **No relaying.** A player's data is accepted only from that player, and only in answer to a
  request we made. Merging by maximum would make relaying safe from double counting, but the
  server only vouches for who *sent* a message, so relayed data could claim any origin. Data
  from players who are never online with you is the price; relaying could come back later
  behind an option.
- **No compression yet.** Embedding LibDeflate means downloading third-party code; the text
  format is compact enough for a first sync of a few minutes. `Sync.BuildPayload` is the one
  place to add it (compress before chunking).
- **Anonymous** stores and shows your data under a random id. The receiving addon still knows
  the sender (the server says who sent every message), so it is privacy from people reading
  their own lists, not from the addon.
- **Trust as built:** hellos are heard on guild and party/raid (each switchable) and as
  whispers only within 3 minutes of our own broadcast; a request is answered only for players
  whose hello we heard; data is accepted only after we asked for it, within 15 minutes; one
  request per player per 5 minutes each way; at most 50 players, 20,000 sources per player,
  200 items per source, 100,000 corpses per source, and an item never on more corpses than were
  looted. A pooled rate needs the "players needed" option (default 2, you included) and
  `Recorder.MIN_SAMPLES` corpses; your own rate wins once you have that many yourself.
- **Versions** (added in 0.13.0-beta2; see "Changing the format" below): every hello carries a
  data format number, and each player's stored data remembers the format and the Woogle version
  it came from. `WoogleDB.sync.format` versions the stored shape.
- **Defaults:** sharing your data is off; using others' data, guild and group channels and the
  version notice are on. With all of sharing, using and the version notice off, Woogle sends
  nothing.

Goal: players running Woogle share what their loot recorder has learned (drop rates, fishing,
vendor stock and prices, positions and names of Forever-new NPCs and items), so everyone gets
Forever-specific rates without having to loot thousands of corpses themselves. A version check
rides on the same messages.

## 1. Transport: hidden addon messages

- `C_ChatInfo.RegisterAddonMessagePrefix("WOOGLE")` (prefix at most 16 characters), then
  `C_ChatInfo.SendAddonMessage(prefix, text, channel, target)`; receivers get the
  `CHAT_MSG_ADDON` event. Channels: `PARTY`, `RAID`, `INSTANCE_CHAT`, `GUILD`, `WHISPER`, or a
  custom `CHANNEL`.
- At most 255 bytes per message. The server throttles each prefix (roughly a burst of 10, then
  about one message a second), so anything larger is split into chunks and sent from a queue.
- `SendAddonMessage` returns a result code (throttled, not in a group, ...): check it and retry
  later from the queue.
- To verify on Forever before building on it: recent clients block addon messages during boss
  encounters and in some instanced content, and payloads there may be restricted. Woogle only
  syncs out of combat and outside instances anyway.

## 2. Data model: per-recorder counts that only grow

The problem to avoid is double counting: if A shares with B and B passes it on to C, C must not
count A's loot twice. So:

- Each player has an **origin id**: `Name-Realm`, or a random id when sharing anonymously.
- Peer data is stored **per origin**, apart from your own records:
  `WoogleDB.peers[origin] = { name =, t = last update, seen = last heard from, drops = {...}, skin, pick, objs, fish, vend, pos, names, items }`,
  in the same shape as `WoogleDB.rec`.
- A recorder's counts only increase (corpses looted `n`, per item times seen and total
  quantity). Merging an incoming record therefore keeps the **maximum** of each counter per
  origin, source and item. This is a state-based grow-only counter (a G-counter CRDT):
  - merging is idempotent and order-independent;
  - relaying is safe: C may get A's data from A, through B, or both, and ends up the same.
- **Catching up** uses the per-source last-updated time the recorder already stores (`src.t`):
  a request is "origin A, sources updated after time T"; the reply is the current counters of
  those sources, and the receiver merges by maximum.
- **Vendors:** last writer wins per (vendor, item), by the seen time already stored (`e.t`).
- **Positions:** union with the existing cap per NPC per map. **Names** of new NPCs and items:
  first known wins.
- Pooled ("community") rate for a source and item: sum of times seen over your records plus
  all peers, divided by the summed corpses.

## 3. Protocol

All messages are text: `<type>|<fields...>`, with a protocol version in every hello.

1. **HELLO** (at login, on joining a group or guild chat becoming available, then about every
   15 minutes, each with a random delay so a raid does not answer at once):
   `H|proto|addonVersion|dataBuild|summary`, where the summary lists known origins with their
   last update time (most recent first, as many as fit).
2. **WANT**: a peer that is behind on an origin asks `W|origin|sinceT` (by whisper, to one
   peer that has it, so a guild does not answer in chorus).
3. **DATA**: the answer, split into chunks: `D|msgId|part|of|payload`. Payload records,
   for example: `d:<sourceId>:<n>:<item>=<seen>,<qty>;...` for drops (`s`, `p`, `o`, `f` for
   skinning, pickpocket, objects, fishing), `v:<npc>:<item>=<price>,<stack>,<t>` for vendors,
   `n:<npc>=<name>` and `i:<item>=<name>,<quality>` for names.
4. Compression: LibDeflate (zlib licence, compatible with GPL-3.0) compresses the payload and
   encodes it for the addon channel; compress before splitting into chunks.
5. Out of combat and outside instances only; about one message a second from a queue that
   retries throttled sends.

Size: a source with five items is about 50 bytes. The recorder part of a well-used
SavedVariables file (about 60 KB of 160 KB) compresses to perhaps 20 KB, which is 1 to 2
minutes of trickle for a first full sync; after that, updates are a few messages.

## 4. Trust

Anyone can send made-up numbers. The stakes are low (drop rates), but:

- **Opt-in by channel:** guild and party on by default; public channels off.
- **Caps:** at most about 50 origins (least recently heard from dropped first); a cap on the
  corpses any one origin can claim per source, and on records per origin.
- **Separate tiers, shown separately:** your own rate (blue), then the community rate (its own
  colour, for example teal), then Classic data. Tooltips and lists say where a number comes
  from: "Community: 34/120 corpses from 5 players".
- **Minimum contributors** (for example 2) before a community rate replaces Classic data.
- **Forget a player's data**, and an option to accept data from guild members and friends only.

## 5. Privacy

Sharing reveals your character name and roughly where and when you looted. An anonymous
option labels your data with a random origin id instead. Nothing is shared unless syncing is
turned on.

## 6. Options (an Options page section, "Sharing")

- Share my recorded data (off by default)
- Use other players' data (on by default once sharing exists, so rates improve for everyone)
- Channels: guild, party/raid, friends (whisper)
- Minimum contributors for a community rate
- Share anonymously
- Show the version notice
- A list of known players with "Forget"

## 7. Version check

The hello carries the addon version and data build, so Woogle can say once per session:
"Woogle 0.14.0 is available (seen from Thrall)". It costs a few hundred bytes a day and proves
that addon messages work on Forever before the data sync is built on them.

## 8. Phases

1. **Version check** (small): register the prefix, send and answer hellos, the once-a-session
   notice, an option to turn it off.
2. **Sync engine** (medium to large): encoding, chunking, send queue, `WoogleDB.peers`,
   merging, pooled rates in DB lookups, the view and the tooltips.
3. **Trust and privacy** (medium): caps, minimum contributors, forget, anonymous ids, the
   Options section and a list of known players.

## 9. Testing

The merge and the protocol are plain Lua with no client calls, like the recorder's core, so
`test-lua.mjs` can run two or three fake players over a pretend channel and check that:

- merging is idempotent and order-independent, and relayed data is not counted twice;
- catching up with "since T" sends only newer sources;
- chunks reassemble, out of order and with losses retried;
- caps and minimum contributors apply.

The final check needs two accounts (or a friend) in a group and a guild.

## 10. Changing the format (for later versions)

What is shared is raw observations keyed by game ids (NPC, item, object, zone map), not
Woogle's bundled data, and each player pools it against their own bundled data when they look
something up. So a new data build (new items, corrected rates) needs nothing from sync. For
changes to sync itself, `Recorder/Sync.lua` has three switches:

| Change | What to do | Effect |
| --- | --- | --- |
| New record code, a new field at the end of a record, or records that used to be left out | Raise `Sync.FORMAT` | Older versions skip codes and fields they don't know. Each pair of players fetches everything once at the format both understand (`min` of the two), since "since T" catch-up would skip records older than the last sync. |
| A field changes meaning, or a message changes shape | Raise `Sync.PROTO` | Players on different protocols still see each other's version (the notice) but stop exchanging data until both update. |
| A release fixes a bug that sent wrong counts | Set `Sync.MIN_VERSION` to the fixed version | Counts only grow, so bad ones would stay forever. Data from older versions is dropped on load (`Sync.Prepare`), is not asked for, and is fetched again once the player updates. |
| The shape of `WoogleDB.sync` changes | Raise `Sync.STORE_FORMAT` and migrate in `Sync.Prepare` | Runs once on load. |

Hello fields are only ever added at the end. Data stored by 0.13.0-beta1 has no format or
version: it reads as format 0 and is fetched again once.

## 11. Loot pools (world drops)

World drops are stored as loot pools in the bundled data (`Data/Pools.lua`), and their rates
are counted per pool: all of an item's pool mobs together (`Core/DB.lua`, `poolList` and
`DB.GetPoolStats`). Sync needed no change for that. It already shares every mob's corpse count,
including mobs whose corpses held nothing worth recording (a source with an empty item list),
and the per-pool sums are made from those per-mob counts when someone looks an item up. So
`Sync.FORMAT` stayed 1, and beta1/beta2 players' data counts in the pools as it is.

## 12. Format 2: reputation needs on vendor items

Forever's own reputation rewards often have no requirement in the client's item data (the vendor
gates them), so the recorder reads it from the merchant tooltip ("Requires Barkskin Burrow -
Honored", the client's `ITEM_REQ_REPUTATION`; `Recorder.ParseRepLine`) and keeps it with the
vendor item (`e.q = { factionId, standing }`, standing 0 Hated .. 7 Exalted). Sync shares it as
two more numbers at the end of a vendor item: `<item>=<price>,<stack>,<limited>,<t>,<reaction>,<factionId>,<standing>`.
Older versions match the first five numbers and skip the rest, so this was a "new field at the
end": `Sync.FORMAT` went to 2, and each pair of players fetches everything once. The bundled
requirement (`Data/Factions.lua` RR) wins over recorded ones; yours win over other players'
(`Core/DB.lua`, the faction index).
