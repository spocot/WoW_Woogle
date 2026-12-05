**New in beta3**

- **Sharing works on WoW: Forever.** Forever has no realm names, and beta1/beta2 addressed players as "First Last-", which the server rejects ("No player named ... is currently playing"), so nothing was ever sent. Everyone testing sharing needs beta3; data from beta1/beta2 players is filed under their plain name.
- **World drop tab.** Random greens and blues that hundreds of mobs share are now stored once as "loot pools" instead of on every mob, so Woogle lists every one of those mobs with its chance, nearest first if you sort by Dist. Item tooltips and `/woogle chat` show a World drop section.
- **Nothing is left out of source lists any more.** Dropped by lists every mob (Aquamarine: all 1,769), so the nearest one is really the nearest. The "+N more not listed" notes are gone.
- **World drop rates from your kills.** Your kills of all the mobs that share a world drop count together: once there are enough, Woogle compares how often the item came with how often Classic data expects it, and adjusts every chance (blue). With sharing, other players' kills count too (teal). Loot you recorded before this version counts as well.
- **NPCs view:** a mob's Drops tab ends with the world-drop tables it rolls on ("Also rolls on: ..."); click one to list its items.
- **My Loot and NPCs link both ways:** right-click a mob in My Loot (list or header) to open it in the NPCs view; the NPCs view shows "you looted N" and right-click opens your loot from it.
- Very small chances show as "0.004%" instead of "0.00%".

**New in beta2**

- Sharing is ready for future versions: each player's shared data remembers which format and Woogle version it came from. When a later version shares something new, players fetch everything again once instead of missing older records. A fixed release can also drop counts sent by a buggy version.
- Data received with beta1 is fetched again once after updating.
- `/woogle sync` shows which Woogle version each player's data came from.
- Contents, Found in and Disenchants now list every item, however rare. Lockboxes and junkboxes used to leave out their rarest greens.
- Lists that leave rows out say why: "+25 more under 0.05% not listed", or "only the 120 most likely are kept" for mobs with very long lists. (It used to say "+25 rarer".)

**Beta: please help test sharing between players**

This beta adds sharing of recorded loot between Woogle players. To test it, you need at least two players running this beta in the same guild or group.

1. In Options > AddOns > Woogle > Sharing, turn on **Share my recorded data** (it is off by default). **Use other players' data** is on by default.
2. Log in, or run `/woogle sync hello`, then wait a minute or two. The first sync of a large recorder can take a few minutes in the background, and nothing is sent in combat or in instances.
3. `/woogle sync` lists whose data you have. Pooled drop rates show in teal in Dropped by, in item tooltips and in My Loot.

Please report Lua errors (`/console scriptErrors 1`) and the `/woogle sync` output from both players if nothing arrives.

**Sharing with other players (new)**

- Players in your guild or group pool what their loot recorders learned over hidden addon messages: drop, skinning, pickpocket and fishing rates, vendor stock and prices, and Forever-new mobs and items.
- Pooled rates show in teal with how many players and corpses back them. Your own rate (blue) wins once you have looted enough yourself.
- Data is accepted only from the player who recorded it, and only when Woogle asked for it. Caps limit how much any one player can claim, and a pooled rate needs 2 players by default.
- You can share anonymously and forget any player's data (`/woogle sync forget <name|all>`).
- Woogle tells you once a session when a guild or group member has a newer version.

**NPCs view and trainers (new)**

- Search any NPC by name or title, or list Vendors, Trainers, Quest givers or Rares & elites nearest first.
- Each NPC shows what it drops, is skinned or pickpocketed for, sells, trains, and the quests it starts and ends.
- Right-click an NPC in any list to open it, and click a recipe in Created By to list the trainers who teach it.

**New ways to get items**

- **Fished**: the zones where an item is fished, with chances. Your own catches are recorded per zone.
- **Found in** and **Contents**: what clams, lockboxes and sacks hold.
- **Disenchants** and **Disenchanted from**.
- World event items, vendors and NPCs are labelled (Hallow's End, Darkmoon Faire, ...).

**Sources and My Loot**

- Dropped by and Sold by put the nearest sources first, with a distance column.
- My Loot is now a search with filters by type and time, showing when you last looted each source. It updates while open.

**Options (new)**

- Options > AddOns > Woogle (or `/woogle options`): what item tooltips show, window settings, the loot recorder and sharing.

**Fixes**

- The window can no longer be resized bigger than the screen. `/woogle reset` and an options button restore its size and position.
- NPCs you recorded are searchable without a `/reload`.
