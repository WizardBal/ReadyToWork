# ReadyToWork

Quality-of-life helpers for **World of Warcraft: Forever** (`v2.0.0`).

Formerly **BalHelper** and **Minimap Fan** — your settings for both carry over automatically, and `/bh`, `/balhelper`, `/minifan`, and `/mmfan` still work alongside `/rtw` and `/readytowork`.

---

## Getting around

- **One minimap button (the Orc Peon icon):**
  - **Left-click:** fan out collected minimap buttons from other addons beside a connected **Settings** button (or open Settings if the fan is off or empty).
  - **Right-click / Shift-click:** open the Obsidian Settings window.
  - **Mouse wheel:** page through the fan.
  - **Drag:** move around the minimap (round or square).
- **Settings window (`/rtw settings` or `/rtw settings <page>`):**
  - Top bar with centered **Move frames** button (hover to preview every movable frame on screen; click to enter Edit Mode).
  - Left rail with **Search**, **Home** (live summary cards with toggles), **General settings**, every page grouped by category with live on/off status dots, and **What's new** (`CHANGELOG`) at the bottom (`/rtw updates`).
  - Each page shows live summary strips, **Behavior**, **Lists**, and **Appearance & position** (including **Move**), plus a **···** menu (**Restore defaults...**, **Copy from character** on per-character pages, **Undo this page's last change**, **Undo this page's changes since opening**).
  - Footer with **Undo** (takes back the newest change made anywhere: window, `/rtw` command, or frame drag), **Revert visit**, and **Reload UI**.
  - **Per-character vs. account-wide settings:** **Sell & repair**, **Auto-open**, **Quick destroy**, **Spell ranks**, and **Talk & quests** are saved per character (existing characters keep their lists; new alts start clean). Copy settings between characters via **General settings > Character settings**, a page's **···** menu, or `/rtw copy [character] [helper]`.
- **Unlock mode (`/rtw unlock`, **Move frames** button, or key binding):**
  - Outlines ReadyToWork's movable frames (**Destroy button**, **Bar profile swap button**, **Flight timer**), even while hidden.
  - Drag to move, mouse wheel to resize (in place around the center), right-click to reset. **Done**, Escape, or `/rtw unlock` ends it.
  - Alt-drag (**Destroy button**, **Bar profile swap button**) or plain drag (**Flight timer**) moves frames anytime, and **Alt + Mouse Wheel** resizes any HUD frame directly.
- **Key bindings & AddOns entry:**
  - Listed under **Options > AddOns > ReadyToWork**.
  - Bindings under **Options > Keybindings > ReadyToWork**: Settings window, Unlock frames, Skip talk, Accept quests, Turn in quests.
- **Introduction & What's new (`/rtw intro`, `/rtw updates`, or General settings > Introduction):**
  - The full **Introduction** opens automatically only for brand-new installs; new-module releases print a single short chat notice with a clickable **[What's New]** link, and full release notes live under **Settings > What's new**.
- **Undo & Defaults:**
  - `/rtw undo` takes back the newest settings edit (up to 50 edits per session).
  - `/rtw reset <name>` restores one helper's settings to defaults while keeping your custom lists, bar profiles, and frame positions.

---

## Helpers

### Sell & repair (`/rtw vendor`)
- **Auto-repair:** repairs your gear when a repair-capable vendor opens (**Repair at vendors**), optionally using guild funds first when allowed (**Use guild funds first**). Hold **Shift** while opening a vendor to skip both repair and selling once.
- **Auto-sell:** sells paid gray items and any white items you add via **Drop to auto-vendor** on the merchant bar or the **Sell & repair** page.
- **Sell preview & Buy back:** hover **Sell items** under the merchant frame for an itemized preview; click **Buy back sale** to buy back only what ReadyToWork sold during that visit.
- **Commands:** `/rtw vendor [on|off|now|log|total|buyback]`, `/rtw vendor repair [on|off|now|guild on|guild off]`, `/rtw vendor chat [on|off]`.

### Auto-open (`/rtw open`)
- Automatically opens clams and other bag containers (`Clams only`, `White and gray containers`, or `Any container`) when safe (out of combat, not casting, no interaction/loot window open) while keeping at least **Keep free bag slots** open (excluding reagent bags).
- Pauses cleanly if bags fill up and docks an **Open all** bar on your open bags so you can resume with one click.
- Locked lockboxes and items on your **Never open** list are skipped.
- **Commands:** `/rtw open [on|off|now|openall|clams|common|all|free <n>|chat on|off|skip <item>|unskip <item>|list]`.

### Fast loot (`/rtw loot`, `/rtw fastloot`)
- Grabs every unlocked loot slot in a single frame on `LOOT_READY` / `LOOT_OPENED` without the ~0.4s loot-window delay or flash.
- Safely restores the loot window whenever a **Bind on Pickup** prompt, locked/Master Loot slot, full bag, or `Shift` override key occurs.
- **Commands:** `/rtw loot [on|off|hide [on|off]|always [on|off]]`.

### Mailbox (`/rtw mail`)
- Adds a compact bar below the Inbox with **Gold only** (works even at `0` free bag slots) and **Collect all** (respects **Keep free bag slots**, skips CoD, GM mail, and failed/`Unique` items cleanly, and reports one summary in chat).
- Adds an **Alts & recent recipients** dropdown next to `To:` on **Send Mail** showing your characters (with Forever first+last names) and recent recipients, with undoable individual recipient removal under **Settings > Mailbox > Lists**.
- Strictly zero-loss: never deletes or returns mail, never reads unread letters, and never auto-sends.
- **Commands:** `/rtw mail [on|off|all|gold|free <0-10>|alts [on|off]|chat [on|off]|clearrecent]`.

### Quick destroy (`/rtw destroy`)
- Shows a movable button offering your cheapest junk (gray items, optional **Conjured mage food** / **Conjured mage water** smallest stack first, and any bag items dropped onto it).
- Click to fan out choices (or destroy the cheapest immediately if **On click** is set to **Destroy the cheapest at once**). Right-click a fan tile to protect that item; right-click the main button for Quick destroy settings. Uncommon+ manually included items ask for a second click within 4 seconds.
- **Commands:** `/rtw destroy [on|off|full [slots]|always|reset|click fan|destroy|show <n>|food [on|off]|water [on|off]|keep [clear]]`.

### Bar profiles (`/rtw bars`)
- Saves and loads full action bar layouts (slots `1–180`, macros matched by name and body, items when carried, Blizzard Equipment Manager sets when configured, and spells upgraded to your highest known rank when **Spell ranks** is active) with frame-paced loading and cached lookups to prevent spec-swap freezes. Profiles are stored per character with spec awareness.
- **Auto-update current spec profile:** writes your manual bar edits directly into the loaded profile as you make them, including after reloads/spec-settle and new-spell auto-placements, while automatically creating a respec profile on talent wipes (**Respec** card) and restoring deferred talent spells once relearned without overwriting unlearned saved slots.
- Optional **Swap button** fans out profiles (with right-click Copy, Rename, and Delete), **Update**, and **Save as new profile**. **Report in chat** defaults to off.
- **Commands:** `/rtw bars [save Name|load Name|update|rename Old = New|delete Name|undo|list|button on|off|reset|chat on|off|on|off]`.

### Spell ranks (`/rtw spells`, `/bms`, `/mrb`)
- Keeps action bars (including shaman totem bar slots) on the highest rank of each spell you know, and places newly learned spells into empty visible bar slots (**Place new spells**).
- Automatically preserves lower-rank spells when a higher rank of the same spell is also on your bars (**Keep lower ranks when higher rank is on bars**), plus a per-character **Kept lower-rank spells** drop zone and spellbook picker under **Settings > Spell ranks** to pin exact ranks.
- Suppresses Blizzard's `AutoPushSpellToActionBar` during spec switches (`/rtw spells gamepush on` to re-enable).
- **Commands:** `/rtw spells [scan|on|off|place [on|off]|casts [on|off]|multi [on|off]|keep [id|clear]|unkeep <id>|gamepush [on|off]|status]`.

### Quest markers (`/rtw questkills`)
- Marks living, attackable quest mobs on nameplates (and distant hovered creatures above your cursor) with customizable icons for kill and loot objectives, showing both side-by-side when a mob satisfies both.
- Remaining kill and loot counts are color-coded to match WoW Forever creature difficulty (gray / green / yellow / orange / red).
- In groups, defaults to marking only mobs confirmed for your own quests; enable **Party guesses** if you also want unattributed group quest mobs marked.
- **Commands:** `/rtw questkills [on|off|preview|check|log|party on|off]`.

### Talk & quests (`/rtw talk`)
- Independent NPC switches — **Skip talk**, **Auto-accept quests**, **Auto-accept shared party quests**, **Auto-turn in quests**, and **Auto-accept soulbound quest items** (on by default, leaving non-soulbound/tradeable items like Craftsman's Writs untouched) — controlled via a strip on dialog/quest frames, Settings, key bindings, or `/rtw talk`.
- Highlights the highest vendor-price quest reward choice (stack-aware, works on quest completion and in Quest Log), while leaving reward choices, gold-cost turn-ins, PvP-flag quests, and area popups to you. Hold **Shift** when starting a conversation to pause all automation for that NPC.
- **Commands:** `/rtw talk [on|off|skip|accept|shared|turnin|items [on|off]|grey on|off|chat on|off|buttons top|bottom|hidden]`.

### Train all (`/rtw train`)
- Docks a **Train all** bar onto class and profession trainer windows (`ClassTrainerFrame`) to learn every affordable spell or recipe in one click, with a hover preview showing trainable spells and total cost.
- Safely skips pet trainers and unlearned profession skill tiers, paces chained `TRAINER_UPDATE` purchases cleanly, and caps retries on blocked trainer services.
- **Commands:** `/rtw train [on|off|all|chat]`.

### Gather tooltips (`/rtw gather`)
- Adds required skill vs. your current skill (with gear/racial bonuses) to tooltips of herbs, ore veins, locked chests, fishing pools, and skinnable/gatherable corpses, colored by recipe difficulty (`red` / `orange` / `yellow` / `green` / `gray`).
- **Auto (trained skills)** mode (default) shows tooltips only for your character's trained skills; switch to **Custom selection** to toggle **Herbs**, **Ore**, **Corpses**, **Locked chests**, and **Fishing pools** individually.
- **Commands:** `/rtw gather [on|off|auto|custom|herbs on|off|ore on|off|corpses on|off|chests on|off|fishing on|off]`.

### Flight timer (`/rtw flight`)
- Displays a countdown bar while on a flight path, using your own timed flights first, then ForeverDungeonJournal / InFlight Classic Era estimates (`FlightTimes.lua`), then continent-pace distance estimates, adjusting for the Frequent Flier perk.
- Tracks gossip flights such as Moonglade Druid routes and shows **Stopping early** cleanly when you press Request Stop on a multi-hop flight without overwriting saved route times.
- Includes an **ETA button** to post your remaining time to party or instance chat, adds known/estimated flight times to flight-map tooltips, and lets Settings **Preview timer** toggle to **Hide preview** (dismissing automatically when Settings closes).
- **Commands:** `/rtw flight [on|off|test|reset|forget|party [on|off]]`.

### Minimap buttons (`/rtw fan`, `/minifan`, `/rtw minimap`)
- Collects third-party minimap buttons into a customizable **Fan**, **Grid**, or **Line** flyout with per-page sizing, drag-and-drop button ordering in Settings (with live button artwork preview), and per-button ignore checkboxes.
- **Commands:** `/rtw fan [on|off|reset|scan|list|status|autoclose|ignore <name>|include <name>]`, `/rtw minimap [on|off]`.

---

## Combat behavior

Everything ReadyToWork can safely do in combat keeps working during fights:
- **Works normally in combat:** Gather tooltips on corpses (using cached skill ranks/bonuses and tooltip corpse levels when Blizzard hides live unit/skill APIs; on Forever `1.60.1`, Blizzard secret-locks hovered 3D world-object names during combat until combat ends), Quest markers, Settings window, Unlock mode (for ReadyToWork's own frames), Minimap button dragging/toggling, Quick destroy, Flight timer, Sell & repair, Talk & quests, and saving/auto-updating Bar profiles.
- **Deferred by WoW combat lockdown until combat ends:** Loading bar profiles, upgrading/placing spells on action bars, auto-opening bag containers, and reparenting third-party addon minimap buttons into/out of the fan.
