# ReadyToWork

Quality-of-life helpers for **World of Warcraft: Forever** (`v2.7.0`).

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
  - Each page uses category-tinted headers (Gold, Violet, Emerald, Sky), compact open left-gutter sections with horizontal segmented pills, amber/coral **Caution** cues on destructive options, sub-tabs on **Loot rolls** (`Roll Cards & Safety` | `Loot Window & Chat`), and 1-click **List Hub** jumpers that open the exact pre-filtered Manager tab directly, plus a **···** menu (**Restore defaults...**, **Copy from character** on per-character pages, **Undo this page's last change**, **Undo this page's changes since opening**).
  - **Searchable, paginated Manager windows (12 screens):** Click **Manage...** on any list module (**Auto-vendor items & Vendor log**, **Quick destroy**, **Spell ranks**, **Loot roll history**, **Loot roll rules**, **Bar profiles**, **Auto-open**, **Minimap buttons**, **Mailbox recipients**, **Character copy & cleanup**, **Flight routes**, **What's new**, or `/rtw diag`) for a fast 10-row pooled modal with live search, filter pills (mouse-wheel over pills cycles tabs), mouse-wheel paging (`Shift + Wheel` jumps 5 pages, **Right-click `Page X / Y`** jumps to Page 1), **Right-click** / **`Alt + Left-click`** row actions, **`Shift`/`Ctrl + Left-click`** item/spell chat linking, two-stage `Escape` (clears search first), and 2-click **Clear** with Undo.
  - **Smart Undo & Footer:** **Undo** automatically cancels round-trip toggles (`A → B → A` / `Add → Remove`), collapses wheel-zoom frame resizing and preview sliders into **1 before → after** step (or `0` if scrolled back to start), and lets you **Right-click Undo** to pick and undo any individual recent change out of order. Footer also includes **Revert visit** and **Reload UI**. Slider value pills support **mouse-wheel stepping** and **Right-click** to reset to default.
  - **Per-character vs. account-wide settings:** **Auto-sell & auto-repair**, **Auto-open**, **Loot rolls**, **Quick destroy**, **Spell ranks**, and **Talk & quests** are saved per character (existing characters keep their lists; new alts start clean). Copy settings between characters via **General settings > Character settings**, a page's **···** menu, or `/rtw copy [character] [helper]`.
- **Unlock mode (`/rtw unlock`, **Move frames** button, or key binding):**
  - Outlines ReadyToWork's movable frames (**Destroy button**, **Bar profile swap button**, **Flight timer**, **Loot roll window**, and **Loot window** when enabled), even while hidden.
  - Drag to move, mouse wheel to resize (in place around the center), right-click to reset. **Done**, Escape, or `/rtw unlock` ends it.
  - Alt-drag (**Destroy button**, **Bar profile swap button**) or plain drag (**Flight timer**) moves frames anytime, and **Alt + Mouse Wheel** resizes any HUD frame directly.
- **Key bindings & AddOns entry:**
  - Listed under **Options > AddOns > ReadyToWork**.
  - Bindings under **Options > Keybindings > ReadyToWork**: Settings window, Unlock frames, Skip talk, Accept quests, Turn in quests, and Loot roll Need / Greed / Pass (item `#1` in queue).
- **Introduction & What's new (`/rtw intro`, `/rtw updates`, or General settings > Introduction):**
  - The full **Introduction** opens automatically only for brand-new installs; new-module releases print a single short chat notice with a clickable **[What's New]** link, and full release notes live under **Settings > What's new**.
- **Undo & Defaults:**
  - `/rtw undo` takes back the newest settings edit (up to 50 edits per session).
  - `/rtw reset <name>` restores one helper's settings to defaults while keeping your custom lists, bar profiles, and frame positions.

---

## Helpers

### Auto-sell & auto-repair (`/rtw vendor`)
- **Auto-repair:** repairs your gear when a repair-capable vendor opens (**Repair at vendors**), optionally using guild funds first when allowed (**Use guild funds first**). Hold **Shift** while opening a vendor to skip both repair and selling once.
- **Auto-sell:** sells paid gray items (respecting Forever's per-bag **Ignore this bag** / `ExcludeJunkSell` flags) and any white or green items you add via **Drop to auto-vendor** on the merchant bar, **`Alt-click`** on a bag item while at a vendor, or the searchable **Manage items & Vendor log** window (`/rtw vendor manage`). Dropping, `+ Add`ing, or `Alt-click`ing a white or green item at an open vendor remembers it **and** immediately sells all eligible stacks right then.
- **Sell preview, Buy back & Vendor log:** hover **Sell items** under the merchant frame for an itemized preview; click **Buy back sale** to buy back only what ReadyToWork sold during that visit; browse filterable sales, repairs, and buybacks in the **Vendor log** tab.
- **Commands:** `/rtw vendor [on|off|now|manage|log|total|buyback]`, `/rtw vendor repair [on|off|now|guild on|guild off]`, `/rtw vendor chat [on|off]`.

### Auto-open (`/rtw open`)
- Automatically opens clams and other bag containers (`Clams only`, `White and gray containers`, or `Any container`) quickly and safely (out of combat, not casting or channeling Fishing, no interaction/loot window open) while keeping at least **Keep free bag slots** open (excluding reagent bags). If you start casting or fishing mid-open, Auto-open cleanly defers without stranding a loot window and resumes automatically as soon as your cast ends.
- Pauses cleanly if bags fill up and docks an **Open all** bar on your open bags so you can resume with one click; manage **Never open** items and retry session-skipped containers via **Manage containers** (with drag-drop and Bag `Alt-click`).
- Locked lockboxes and items on your **Never open** list are skipped.
- **Commands:** `/rtw open [on|off|now|openall|clams|common|all|free <n>|chat on|off|skip <item>|unskip <item>|list]`.

### Fast loot (`/rtw loot`, `/rtw fastloot`)
- Grabs every unlocked loot slot in a single frame on `LOOT_READY` / `LOOT_OPENED` without the ~0.4s loot-window delay or flash.
- Safely restores the loot window whenever a **Bind on Pickup** prompt, locked/Master Loot slot, full bag, or `Shift` override key occurs.
- **Commands:** `/rtw loot [on|off|hide [on|off]|always [on|off]]`.

### Mailbox (`/rtw mail`)
- Adds a compact bar below the Inbox with **Gold only** (works even at `0` free bag slots) and **Collect all** (respects **Keep free bag slots**, skips CoD, GM mail, and failed/`Unique` items cleanly, and reports one summary in chat).
- Adds an **Alts & recent recipients** dropdown next to `To:` on **Send Mail** showing your same-faction characters (with Forever first+last names), favorites, and recent recipients, managed via the searchable **Manage recipients** window.
- Strictly zero-loss: never deletes or returns mail, never reads unread letters, and never auto-sends.
- **Commands:** `/rtw mail [on|off|all|gold|free <0-10>|alts [on|off]|chat [on|off]|clearrecent]`.

### Quick destroy (`/rtw destroy`)
- Shows a movable button offering your cheapest junk (gray items, optional **Conjured mage food** / **Conjured mage water** smallest stack first, and any bag items dropped onto it). Choose when it appears: **`<= N free`** bag slots, **`Has junk`**, or **`Always show`** (stays pinned even with `0` junk for instant drag-and-drop, hiding at vendors).
- Click to fan out choices (or destroy the cheapest immediately if **On click** is set to **Destroy at once**). Right-click a fan tile to protect that item; right-click the main button for Quick destroy settings; or open **Manage Lists** (supports Bag `Alt-click`, drag-drop, `+ From bags`, and live queue inspection, smartly routing non-gray items to **Included** and gray/conjured items to **Protected**). Uncommon+ manually included items ask for a second click within 4 seconds.
- **Commands:** `/rtw destroy [on|off|full [slots]|always|pinned|reset|click fan|destroy|show <n>|food [on|off]|water [on|off]|keep [clear]]`.

### Bar profiles (`/rtw bars`)
- Saves and loads full action bar layouts (slots `1–180`, macros matched by name and trimmed body, items when carried, Blizzard Equipment Manager sets when configured, primary & secondary profession spells via Forever's `GetProfessions()` such as Cooking, Fishing, and First Aid, and spells upgraded to your highest known rank when **Spell ranks** is active) with frame-paced loading and cached lookups to prevent spec-swap freezes. Profiles are stored per character with spec awareness and browsable via **Manage profiles**.
- **Auto-update current spec profile:** writes your manual bar edits directly into the loaded profile as you make them, including after reloads/spec-settle and new-spell auto-placements, while automatically creating a respec profile on talent wipes (**Respec** card) and restoring deferred talent spells once relearned without overwriting unlearned saved slots.
- Optional **Swap button** fans out profiles (with right-click Copy, Rename, and Delete), **Update**, and **Save as new profile**. **Report in chat** defaults to off.
- **Commands:** `/rtw bars [save Name|load Name|update|rename Old = New|delete Name|undo|list|button on|off|reset|chat on|off|on|off]`.

### Spell ranks (`/rtw spells`, `/bms`, `/mrb`)
- Keeps action bars (including shaman totem bar slots) on the highest rank of each spell you know, and places newly learned spells into empty visible bar slots (**Place new spells**).
- Routes newly learned form- and stance-locked abilities (such as Druid Cat/Bear spells, Warrior stance spells, and any other form that pages Bar 1 on Forever) directly onto their own form/stance bar — placing multi-form abilities onto each matching bar, keeping unshifted Druid caster spells on your Caster bar even if trained while shifted, and falling back to secondary bars when a target bar is full (**Place form/stance spells on their own bar**).
- Automatically preserves lower-rank spells when a higher rank of the same spell is also on your bars (**Keep lower ranks when higher rank is on bars**), plus a searchable **Manage lower ranks** spellbook picker under **Settings > Spell ranks** to pin exact ranks.
- Suppresses Blizzard's `AutoPushSpellToActionBar` during spec switches (`/rtw spells gamepush on` to re-enable).
- **Commands:** `/rtw spells [scan|on|off|place [on|off]|formbars [on|off]|casts [on|off]|multi [on|off]|keep [id|clear]|unkeep <id>|gamepush [on|off]|status]`.

### Quest markers (`/rtw questkills`)
- Marks living, attackable quest mobs on nameplates (and distant hovered creatures above your cursor) with customizable icons for kill and loot objectives, showing both side-by-side when a mob satisfies both.
- Remaining kill and loot counts are color-coded to match WoW Forever creature difficulty (gray / green / yellow / orange / red).
- In groups, defaults to marking only mobs confirmed for your own quests; enable **Party guesses** if you also want unattributed group quest mobs marked.
- **Commands:** `/rtw questkills [on|off|preview|check|log|party on|off]`.

### Talk & quests (`/rtw talk`)
- Independent NPC switches — **Skip talk**, **Auto-accept quests**, **Auto-accept shared party quests**, **Auto-turn in quests**, and **Auto-accept soulbound quest items** (on by default, leaving non-soulbound/tradeable items like Craftsman's Writs untouched) — controlled via a strip on dialog/quest frames, Settings, key bindings, or `/rtw talk`, seamlessly resetting per NPC when clicking directly between adjacent quest givers.
- Highlights the highest vendor-price quest reward choice (stack-aware, works on quest completion and in Quest Log), while leaving reward choices, gold-cost turn-ins, PvP-flag quests, and area popups to you. Hold **Shift** when starting a conversation to pause all automation for that NPC.
- **Commands:** `/rtw talk [on|off|skip|accept|shared|turnin|items [on|off]|grey on|off|chat on|off|buttons top|bottom|hidden]`.

### Train all (`/rtw train`)
- Docks a **Train all** bar onto class and profession trainer windows (`ClassTrainerFrame`) to learn every affordable spell or recipe in one click, with a hover preview showing trainable spells and total cost.
- Safely skips pet trainers and unlearned profession skill tiers, paces chained `TRAINER_UPDATE` purchases cleanly, and caps retries on blocked trainer services.
- **Commands:** `/rtw train [on|off|all|chat]`.

### Gather tooltips (`/rtw gather`)
- Adds required skill vs. your current skill (with gear/racial/enchant bonuses, live `PROFESSION_EQUIPMENT_CHANGED` updates, and Forever starter nodes `Stunted Silverleaf`, `Wilted Peacebloom`, and `Poor Copper Vein`) to tooltips of herbs, ore veins, locked chests, fishing pools, and skinnable/gatherable corpses (including level 61 -> 305, level 62 / The Beast -> 310, and level 63 / ?? Raid Boss -> 315) — **red-only by default** (only shown when your skill is too low, plus a compact sure-catch target on fishable pools below guaranteed catch), with a **Show all skill levels** toggle (`all on|off`) syncing directly with Blizzard's live difficulty colors across Forever's orange / yellow / green / gray windows.
- Detects Forever `1.60.1` secret-text dungeon & raid corpse gather lines (including non-red green/yellow/gray corpses for trained skinners via `SetUnitCursorTexture` + `ErrorLine (41)`) while accurately distinguishing Skinning from Mining, Herbalism, and Engineering. **Auto (trained skills)** mode (default) shows tooltips only for your character's trained skills; switch to **Custom selection** to toggle **Herbs**, **Ore**, **Corpses**, **Locked chests**, and **Fishing pools** individually.
- **Commands:** `/rtw gather [on|off|auto|custom|all [on|off]|red [on|off]|herbs on|off|ore on|off|corpses on|off|chests on|off|fishing on|off|probe]`.

### Flight timer (`/rtw flight`)
- Displays a countdown bar while on a flight path, using your own timed flights first, then ForeverDungeonJournal / InFlight Classic Era estimates (`FlightTimes.lua`), then continent-pace distance estimates, adjusting for the Frequent Flier perk.
- Tracks gossip flights such as Moonglade Druid routes and shows **Stopping early** cleanly when you press Request Stop on a multi-hop flight without overwriting saved route times.
- Includes an **ETA button** to post your remaining time to party, raid, or instance chat using colloquial shorthand across all 69 WoW Forever flight paths (e.g., `Ironforge` instead of `Ironforge, Dun Morogh`, keeping zone disambiguation only where needed), adds known/estimated flight times to flight-map tooltips, separates base vs. +20% Legacy Talent speed and faction buckets, lets you browse/reset individual routes in **Manage routes**, and lets Settings **Preview timer** toggle to **Hide preview** (dismissing automatically when Settings closes).
- **Commands:** `/rtw flight [on|off|test|reset|forget|party [on|off]]`.

### Minimap buttons (`/rtw fan`, `/minifan`, `/rtw minimap`)
- Collects third-party minimap buttons into a customizable **Fan**, **Grid**, or **Line** flyout with per-page sizing, drag-and-drop button ordering in Settings (with live button artwork preview), and a searchable **Manage buttons** window with ignore toggles and 1-click pruning of uninstalled addons.
- **Commands:** `/rtw fan [on|off|reset|scan|list|status|autoclose|ignore <name>|include <name>]`, `/rtw minimap [on|off]`.

### Loot rolls (`/rtw rolls`)
- Modern Obsidian loot roll helper (**off by default**, per-character under **Bags & Vendors**, works anywhere — dungeons, raids, and open world) replacing Blizzard's group loot popups with wide, movable cards featuring centered **Need | Greed | Pass** buttons separated by clear dividers, a sleek zero-jump **live party votes row** aligned above each button (showing live teammate counts and class-colored names for Need, Greed, and Pass, orange-red Need highlights, and hover tooltips listing every voter and who hasn't rolled yet), a `0.6s` accidental-click guard, countdown timers, queue order numbers (`#1`, `#2`, `#3` and `1 of N`), and an in-card **Contrast / Modern** toggle for **High-Contrast (Accessibility)** styling (`24–96px` button sizing).
- **BoP auto-confirm & Auto-Greed/Pass rules:** automatically accepts Blizzard's Bind on Pickup roll confirmation popups (`autoConfirm`), and lets you save per-character **Auto-Greed** or **Auto-Pass** rules for repeat drops via `Shift-click` / `Alt-click` on a card's **Auto** pill, right-clicking Roll History rows, or the searchable, paginated **Manage auto-rules** window in the top stats strip (`+ From bags`, `+ From history`, drag-and-drop, 2-click **Clear all**, and Undo).
- **Queued keybinds & unrestricted rolls:** Need, Greed, and Pass buttons are always enabled and clickable (ReadyToWork never blocks or grays out Need rolls). Set Need, Greed, and Pass keybinds directly under **Settings > Loot rolls** (or **Options > Keybindings > ReadyToWork**). Card `#1` is highlighted as the active keybind target and displays your bound keys right on its buttons; pressing a keybind always rolls on item `#1` (working in combat and in **Preview rolls** mode) and advances item `#2` into `#1` as soon as `#1` completes.
- **Auto-Columnar compact chat rolls & hover tooltips:** when **Loot rolls** is enabled (and the optional Loot window is off), **Compact loot rolls in chat** (on by default) collapses multi-line roll spam into 1 summary line showing the winner's roll vs. yours, with a clickable `[+N]` / `[Hide]` toggle that expands and collapses everyone's rolls in place into pixel-aligned **1–3 columns** adapting to your chat frame width (with class colors, 4-shade same-class tint shifts, `> 6` passers summary, native gold winner star, and an emerald self dot next to `You`), plus a columnar hover tooltip preview (`All passed` and solo wins stay clean with no expand link). Preserves timestamps, scrollback, and native Loot color, supports **General** vs. **All** tab scope, and optionally hides the immediate duplicate post-win `"receives loot"` line.
- **Opt-in 4-Edge Searchable Dockable Loot Window, Ghost Peek Toasts & Smart Need Alerts (off by default):** enable **Loot window** in the top-right strip of **Settings > Loot rolls** (or `/rtw rolls window on`) for a zero-jump collapsible, live-searchable rail/header bar docked to **Left**, **Right**, **Top**, or **Bottom** that smoothly slides open/closed along any edge (`0` idle `OnUpdate`), automatically auto-tucks **4 seconds** after your pointer leaves unless **Pinned** (pausing on hover, active search, open menus, or drag/unlock), and silences loot rolls from chat while active (turning it off restores compact chat rolls). Search drops live by item name, winner, any roller, zone, or item ID; hover the **item icon** on any card or toast for the pure native WoW item tooltip (stats, slot, vendor price, Shift-compare), or hover the rest of the card for the compact columnar roll breakdown. Choose how new drops behave while tucked via **On new loot** (**Ghost toast** default — translucent 5-second peek cards for the 1–3 drops that just resolved, plus **7-second orange-red `NEED` Ghost Toasts** whenever another player clicks Need after your roll card already closed or Auto-Greeded; hover to pause & inspect item or rolls, click to open the Loot window, Shift-click to link, Right-click for Auto-Greed/Pass, Middle-click to dismiss; **Full window**; or **Badge only**) and preview anytime with **Preview toast** (`/rtw rolls window toast`). **Right-click the handle/bar** to flip sides, switch expand direction, pick **On loot** mode, toggle **Pin open**, or pick width/column density (`1 col (360)`, `2 cols (420)`, `3 cols (540)`).
- **Configurable dungeon & raid history (5–100 runs, default 10, including Raid Master Looter) + 50-roll World Loot & Context-Aware Live Session:** persists your last **5–100 dungeon & raid runs** (configurable via **Saved runs to keep** or `/rtw rolls history <5-100>`, capturing Group Loot rolls, missed rolls while dead/out of range, encounter-history drops, and Rare/Epic/Legendary **Raid Master Looter** drops without suppressing raid chat) alongside a separate **50-roll World Loot** history (including outdoor World Boss Epics in a raid) tagged with short colloquial zone names (`EPL`, `WPL`, `STV`, `Silithus`, etc.) across `/reload` and corpse runs. **Live Session** automatically shows **World Loot** outside dungeons/raids and your active instance inside dungeons/raids, with **World Loot** directly selectable in the scrollable Run Switcher and the searchable, paginated **Browse history** viewer. Includes **Preview rolls** in Settings to tune button size (`24–96px`), High-Contrast mode, keybinds, and placement in town.
- **Commands:** `/rtw rolls [on|off|test|manage|confirm|chat|compact [on|off|test]|compactscope general|all|compactloot [on|off]|window [on|off|toggle|left|right|top|bottom|flip|toast|mode <toast|expand|badge>|pin|width <340-580>|reset|test]|greed|pass|clearrule|rules|contrast|grace|size <24-96>|max <1-6>|grow up|down|timer [on|off]|keybinds [on|off]|bind <need|greed|pass> [<key>|clear]|history <5-100>|clear|reset|status]` (`/rtw rolls drawer ...` remains supported as an alias).

---

## Combat behavior

Everything ReadyToWork can safely do in combat keeps working during fights:
- **Works normally in combat:** Gather tooltips on corpses (using cached skill ranks/bonuses and tooltip corpse levels when Blizzard hides live unit/skill APIs; on Forever `1.60.1`, Blizzard secret-locks hovered 3D world-object names during combat until combat ends), Quest markers, Settings window, Unlock mode (for ReadyToWork's own frames), Minimap button dragging/toggling, Quick destroy, Flight timer, Loot rolls, Auto-sell & auto-repair, Talk & quests, and saving/auto-updating Bar profiles.
- **Deferred by WoW combat lockdown until combat ends:** Loading bar profiles, upgrading/placing spells on action bars, auto-opening bag containers, and reparenting third-party addon minimap buttons into/out of the fan.
