# ReadyToWork

Quality-of-life helpers for **World of Warcraft: Forever** (`v2.7.10`).

Formerly **BalHelper** and **Minimap Fan** — existing settings carry over automatically, and `/bh`, `/balhelper`, `/minifan`, and `/mmfan` still work alongside `/rtw` and `/readytowork`.

---

## Getting around

- **Minimap button (Orc Peon icon):**
  - **Left-click:** open the minimap button fan (or Settings if the fan is off or empty).
  - **Right-click / Shift-click:** open the Settings window.
  - **Mouse wheel / Drag:** page through the fan or move the button around the minimap.
- **Settings window (`/rtw settings`):**
  - Color-coded categories, live search, a **Home** overview with quick toggles, **What's new** release notes (`/rtw updates`), and searchable **Manage** popup lists with mouse-wheel paging.
  - **Smart Undo:** toggling a setting back cancels out cleanly, scroll-wheel resizing counts as one Undo step, and right-clicking **Undo** lets you revert any specific recent change.
  - **Per-character settings:** Auto-sell, Auto-open, Loot rolls, Quick destroy, Spell ranks, and Talk & quests save per character, with a **Copy from character** option under **General settings** or `/rtw copy`.
- **Move frames (`/rtw unlock` or Move frames button):**
  - Drag to move, scroll wheel to resize from center, right-click to reset, and **Escape** or **Done** to finish.
  - You can also **Alt-drag** or **Alt + Mouse Wheel** movable HUD frames anytime.
- **Keybindings:**
  - Found under **Options > Keybindings > ReadyToWork** (Settings, Unlock frames, Skip talk, Accept/Turn in quests, and Loot roll Need / Greed / Pass).

---

## Helpers

### Auto-sell & auto-repair (`/rtw vendor`)
- Repairs your gear automatically at vendors (with optional guild-funds priority); hold **Shift** while opening a vendor to skip once.
- Sells gray junk (respecting your per-bag ignore-junk flags) plus any white or green items you drop onto the merchant bar or **Alt-click** in your bags at a vendor — adding an item sells your stacks right away.
- Includes a sell preview tooltip, one-click **Buy back sale**, and a searchable **Vendor log**.
- **Commands:** `/rtw vendor [on|off|now|manage|log|total|buyback]`, `/rtw vendor repair [on|off|now|guild on|guild off]`, `/rtw vendor chat [on|off]`.

### Auto-open (`/rtw open`)
- Automatically opens clams and chosen bag containers out of combat while keeping your preferred number of free bag slots open.
- Pauses cleanly if you start casting or fishing, resumes when done, and docks an **Open all** bar on your bags if they fill up.
- **Commands:** `/rtw open [on|off|now|openall|clams|common|all|free <n>|chat on|off|skip <item>|unskip <item>|list]`.

### Fast loot (`/rtw loot`, `/rtw fastloot`)
- Loots all unlocked items immediately without the loot window delay or flash.
- Automatically shows the loot window for Bind on Pickup prompts, locked/Master Loot items, full bags, or when holding **Shift**.
- **Commands:** `/rtw loot [on|off|hide [on|off]|always [on|off]]`.

### Mailbox (`/rtw mail`)
- Adds **Gold only** (works even with full bags) and **Collect all** (respects a free-bag-slot reserve) buttons to your Inbox.
- Adds an **Alts & recent** dropdown next to `To:` on Send Mail, and never deletes mail, reads unread letters, or touches CoD/GM mail.
- **Commands:** `/rtw mail [on|off|all|gold|free <0-10>|alts [on|off]|chat [on|off]|clearrecent]`.

### Quick destroy (`/rtw destroy`)
- Shows a movable button offering your cheapest junk, optional conjured mage food/water, and items you drop onto it.
- Choose when it appears: **low free slots**, **when you have junk**, or **Always show** (stays visible even with no junk, hides at vendors).
- **Commands:** `/rtw destroy [on|off|full [slots]|always|pinned|reset|click fan|destroy|show <n>|food [on|off]|water [on|off]|keep [clear]]`.

### Bar profiles (`/rtw bars`)
- Saves and loads full action bar layouts per character and spec — including macros, items, Equipment Manager sets, and professions like Cooking, Fishing, and First Aid.
- Automatically updates your active profile as you edit your bars, handles respecs cleanly, and includes an optional swap button.
- **Commands:** `/rtw bars [save Name|load Name|update|rename Old = New|delete Name|undo|list|button on|off|reset|chat on|off|on|off]`.

### Spell ranks (`/rtw spells`, `/bms`, `/mrb`)
- Keeps your action bars on the highest spell ranks you know and places newly learned spells into empty slots.
- Routes form and stance abilities onto their own bars, preserves lower-rank spells when a higher rank is also on your bars, and lets you pin exact ranks to keep.
- **Commands:** `/rtw spells [scan|on|off|place [on|off]|formbars [on|off]|casts [on|off]|multi [on|off]|keep [id|clear]|unkeep <id>|gamepush [on|off]|status]`.

### Quest markers (`/rtw questkills`)
- Marks quest mobs on nameplates and hovered enemies with Sword, Target, Bag, or Chest icons and difficulty-colored remaining counts.
- Shows both kill and loot icons side-by-side when a mob counts for both.
- **Commands:** `/rtw questkills [on|off|preview|check|log|party on|off]`.

### Talk & quests (`/rtw talk`)
- Independent toggles for **Skip talk**, **Auto-accept**, **Shared party quests**, **Auto-turn in**, and **Soulbound quest items**.
- Highlights the highest vendor-value quest reward while leaving reward choices, gold turn-ins, and PvP quests to you; hold **Shift** to pause for one NPC.
- **Commands:** `/rtw talk [on|off|skip|accept|shared|turnin|items [on|off]|grey on|off|chat on|off|buttons top|bottom|hidden]`.

### Train all (`/rtw train`)
- Docks a **Train all** button onto class and profession trainers to learn every affordable spell or recipe in one click with a cost preview.
- **Commands:** `/rtw train [on|off|all|chat]`.

### Gather tooltips (`/rtw gather`)
- Shows required vs. current skill on herbs, ore veins, locked chests, fishing pools (including guaranteed-catch targets), and skinnable corpses (including level 61–63 and raid bosses).
- Defaults to showing your trained skills only when too low, with an option to show all skill bands and difficulty colors.
- **Commands:** `/rtw gather [on|off|auto|custom|all [on|off]|red [on|off]|herbs on|off|ore on|off|corpses on|off|chests on|off|fishing on|off|probe]`.

### Flight timer (`/rtw flight`)
- Displays a countdown bar while flying, learns your own flight times (separating base vs. +20% Legacy Talent speed), and adds flight times to flight-map tooltips.
- Includes an **ETA** button to post your remaining time to party or raid chat using short flight names (like `Ironforge`).
- **Commands:** `/rtw flight [on|off|test|reset|forget|party [on|off]]`.

### Minimap buttons (`/rtw fan`, `/minifan`, `/rtw minimap`)
- Collects third-party minimap buttons into a customizable **Fan**, **Grid**, or **Line** flyout with drag-and-drop ordering and ignore toggles.
- **Commands:** `/rtw fan [on|off|reset|scan|list|status|autoclose|ignore <name>|include <name>]`, `/rtw minimap [on|off]`.

### Loot rolls (`/rtw rolls`)
- Optional modern or high-contrast loot roll cards (off by default) with live party vote counts, orange-red Need highlights, accidental-click protection, queued keybinds, and automatic Bind on Pickup confirmation — Need, Greed, and Pass are always clickable.
- **Auto-Greed / Auto-Pass:** save per-character rules for repeat drops from roll cards, roll history, or the searchable **Manage auto-rules** window.
- **Compact chat rolls & Dockable Loot Window:** collapses roll spam into one expandable summary line in chat, or enable the optional **Loot Window** on any screen edge (with live search, smooth slide animation, automatic tucking unless pinned, and ghost loot notifications) to keep rolls out of chat altogether.
- **Run & World Loot history:** keeps 5–100 dungeon and raid runs (including Raid Master Looter drops and missed rolls) plus a separate 50-roll World Loot list with short zone names.
- **Commands:** `/rtw rolls [on|off|test|manage|confirm|chat|compact [on|off|test]|window [on|off|toggle|left|right|top|bottom|flip|toast|mode <toast|expand|badge>|pin|width <340-580>|reset|test]|greed|pass|clearrule|rules|contrast|grace|size <24-96>|max <1-6>|grow up|down|timer [on|off]|keybinds [on|off]|bind <need|greed|pass> [<key>|clear]|history <5-100>|clear|reset|status]`.

---

## Combat behavior

- **Works in combat:** Gather tooltips on corpses, Quest markers, Settings, Unlock mode (ReadyToWork frames), Minimap button, Quick destroy, Flight timer, Loot rolls, Auto-sell, Talk & quests, and saving Bar profiles.
- **Waits until combat ends:** Loading bar profiles, updating or placing spells on action bars, auto-opening bag containers, and moving third-party minimap buttons.
