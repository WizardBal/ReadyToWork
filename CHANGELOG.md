# ReadyToWork Changelog

## 2.7.0 (2026-12-17): Settings Overhaul, Quick Destroy Always Show, Searchable Loot Window, Configurable Run History & Raid Loot Fixes
- **Settings Window Overhaul (`UI/Widgets.lua`, `UI/Options.lua`, `UI/Window.lua`, `Core/Features.lua`, `LootRoll.lua`):**
  - Redesigned all 15 Settings pages with category-tinted sidebar & header accents (**Bags & Vendors** = Gold, **Action bars** = Violet, **World** = Emerald, **Interface** = Sky) and 3px category stripes on Home cards.
  - Replaced heavy stacked option boxes with unboxed left-gutter sections, 1-line subtitles, horizontal segmented pills, amber/coral **Caution** cues on destructive or high-impact options, and sub-tabs on **Loot rolls** (`Roll Cards & Safety` | `Loot Window & Chat`).
  - Removed redundant inline 5-row list previews and duplicate top-strip Manage buttons in favor of direct 1-click **List Hub** jumpers opening the exact pre-filtered Manager tab (retaining quick-load rows on **Bar profiles**).
- **Quick destroy — 3rd `Always show` mode (`QuickDestroy.lua`, `Core/Features.lua`):**
  - Added **Always show** (`mode = "pinned"`, `/rtw destroy pinned | alwaysshow | keepopen`) alongside `<= N free` and `Has junk` so the Quick destroy button stays visible even with `0` junk (dimmed desaturated drop icon, safe no-op click, hides at merchants, ready for instant drag-and-drop, `0` idle `OnUpdate`).
- **Loot Window — Live Search, Unpinned Auto-Tuck, 4-Edge Slide Animation & Rename (`LootRollDrawer.lua`, `LootRoll.lua`, `LootRollChat.lua`, `Core/Features.lua`):**
  - Renamed **Loot History Drawer** → **Loot Window** across Settings, handle tooltips, right-click menus, header bar, and slash commands (`/rtw rolls window ...`, preserving `/rtw rolls drawer ...` and all existing SavedVariables).
  - Added a live **Search bar** directly inside the Loot Window to filter drops by item name, winner, any roller, zone, or item ID while updating filter pill counts live and keeping the edge tab badge on the full run total (strictly `SetAutoFocus(false)` with `ClearFocus()` on Escape, Enter, clear `X`, tuck, hide, and clicks; `0.00ms / 0.00KB` idle).
  - Added **unpinned 4-second auto-tuck** (pauses while hovered, searching, browsing a context menu, dragging/unlocked, or **Pinned**) and **smooth 4-edge slide open/closed animation** (`0.18s` open / `0.16s` close glide + fade on a dedicated hidden-when-idle driver frame, `0` idle `OnUpdate`).
- **Loot rolls — Forever `1.60.1` Party/Raid Class Colors & Persistence (`LootRollChat.lua`, `LootRoll.lua`, `LootRollDrawer.lua`):**
  - Resolves Forever two-word party & raid names (`UnitFullName` / `UnitName` surname tuples, `UnitClassBase`, `GetRaidRosterInfo`, and `C_LootHistory`), persists `classFile` and `winnerClass` in SavedVariables across reloads, and replaces misleading rainbow fallback tints with neutral slate/silver when class info is genuinely unavailable.
- **Loot rolls — Configurable Saved Run History (`LootRoll.lua`, `Core/Features.lua`, `UI/Window.lua`, `LootRollDrawer.lua`, `UI/Managers.lua`):**
  - Added **Saved runs to keep** (`5–100`, step `5`, default `10`, `/rtw rolls history <5-100>`) so players can keep up to 100 dungeon & raid runs with zero idle CPU cost. Lowering the cap trims older runs non-destructively as new runs are recorded; the Loot Window Run Switcher enables native scroll mode (`SetScrollMode(360)`) and disambiguates duplicate dungeon names with date stamps, while Settings previews the newest 10 runs inline with a clickable link to the pooled **Browse history** browser.
- **Loot rolls — Raid Master Looter & Missed-Roll History (`LootRoll.lua`, `LootRollChat.lua`, `LootRollDrawer.lua`, `UI/Managers.lua`, `UI/Window.lua`):**
  - Raids running **Master Looter** (Rare, Epic, and Legendary `quality >= 3` drops via `LOOT_ITEM` / `LOOT_ITEM_SELF`, skipping gray/white/green trash) now record cleanly into your 10-run history, Live Session, Loot Window (`(Looted)` / `You received`), Ghost Peek Toasts, Settings > Roll history, and **Browse history**, without suppressing native Blizzard raid loot chat or double-recording Group Loot wins.
  - Also records Group Loot drops when the player missed `START_LOOT_ROLL` (dead, zoning in, or out of range), Blizzard `LOOT_HISTORY_UPDATE_DROP` / `LOOT_HISTORY_UPDATE_ENCOUNTER` boss drops, and outdoor World Boss Epics (`quality >= 4`) while in a raid group.
- **Loot rolls — Multiple Identical-Item Drop Fix (`LootRoll.lua`, `LootRollChat.lua`, `LootRollDrawer.lua`):**
  - Assigned monotonic per-drop `uid`s and encounter `dropKey`s, prioritized unresolved drops on shared `|HlootHistory:N|` IDs, tightened the late numeric roll window to `8s` with player-level conflict checks, prevented finalized roll numbers from being overwritten, guarded `RecordHistoryStart` against `/reload` `rollID` reuse, and hardened `SameDrop` + Ghost Toast dedupe so multiple copies of the same item in one run (such as multiple **Righteous Orbs** in Stratholme) always keep their own distinct cards, winners, roll breakdowns, and toasts.

## 2.6.0 (2026-12-16): Live On-Card Party Votes, Ghost Peek Loot Toasts, Persisted World Loot & Settings Layout Polish
- **Loot rolls — Live Party Vote Pills on Roll Cards, Ghost Peek Toasts & 3-way `On new loot` mode (`LootRoll.lua`, `LootRollChat.lua`, `LootRollDrawer.lua`, `Core/Features.lua`):**
  - **Live party votes directly on the roll card:** every active roll card now features a sleek, zero-jump row of 3 live vote pills aligned directly above **Need**, **Greed**, and **Pass** showing live teammate counts and class-colored player names (`! 1 · Cleavesalot`, `3 · Bubble +2`, `1 · Vanish`), with instant hover tooltips on both the pills and action buttons listing every voter's full name and how many teammates are still waiting to roll. Whenever anyone clicks **Need**, the Need pill and card accent glow warning orange-red without overwriting item info.
  - **Smart anti-ninja Need alerts:** while your roll card is still open, Need votes highlight directly on the card (no duplicate toast); if another player clicks **Need** after you already rolled Greed or Auto-Greed, a distinct orange-red **`NEED` Ghost Peek Toast** (`NEED` / `NEED xN` pill, **7s hold**, upgrading in-place when resolved) alerts you immediately.
  - **Ghost Peek Toasts (`292×48`, up to 3 stacked):** when the Loot History Drawer is tucked and a roll finishes, compact translucent peek cards appear beside your handle on any dock edge (`left`, `right`, `top`, `bottom`) without shifting the handle, then fade smoothly after **5s** and detach `OnUpdate` (`0.00ms / 0.00KB` idle).
  - **Interactive & hover-to-pause with icon item tooltips:** hovering the **item icon** on any Loot History Drawer card or Ghost Peek Toast displays the pure native WoW item tooltip (stats, slot, armor, sell price, Shift-compare), while hovering the rest of the card shows the compact columnar roll breakdown (and pauses toast fade); **Left-click** opens the full drawer and auto-expands that drop; **Shift + Left-click** links in chat; **Right-click** opens the Auto-Greed/Pass menu (pausing fade while open); **Middle-click** dismisses that toast cleanly with immediate tooltip cleanup.
  - Hardened Auto-Greed, `LOOT_ITEM`, `C_LootHistory`, `LOOT_ROLL_STARTED`, Forever `|cnIQ*:` item quality colors, `lineID == 0` multi-tab chat dedupe, and instance `rollID` reset handling so drawer cards never duplicate or turn white, pending rolls show `Rolling...` instead of `Unknown`, and Auto-Greed drops always resolve & fire toasts.
  - Added a 3-way **On new loot** setting (**Ghost toast** default / **Full drawer** / **Badge only**) in the **Loot history drawer** card and right-click handle menu, a non-mutating **Preview toast** button, and `/rtw rolls drawer toast` + `/rtw rolls drawer mode <toast|expand|badge>`.
- **Loot rolls — Persisted `World Loot` (last 50 rolls) & Context-Aware `Live Session` (`LootRoll.lua`, `LootRollChat.lua`, `LootRollDrawer.lua`, `UI/Managers.lua`):**
  - Open-world party rolls now persist in a dedicated 50-roll `World Loot` history with short colloquial zone names (`EPL`, `WPL`, `STV`, `Silithus`, `Steppes`, `SoS`, `BRM`, `1K Needles`, `Un'Goro`, `Barrens`, `AV`, `WSG`, `AB`, etc.) shown compactly on drawer cards, hover tooltips (`World Loot · <zone>`), and **Browse history**, without evicting your 10 saved dungeon/raid runs.
  - Made **Live Session** context-aware: outside a dungeon/raid it displays **`World Loot · Live (N)`** instead of your last completed dungeon run; zoning into/out of a dungeon automatically switches via `ZONE_CHANGED_NEW_AREA` / `PLAYER_ENTERING_WORLD`, and **`World Loot (N)`** is always directly selectable in the Run Switcher.
- **Settings > Loot rolls top-strip & card layout (`UI/Widgets.lua`, `UI/Window.lua`, `Core/Features.lua`):**
  - Moved the **History drawer** toggle to the top-right stats strip directly next to a compact, properly centered **Manage auto-rules** button (with full Undo support).
  - Grouped drawer docking, **On new loot**, and width presets into a dedicated **Loot history drawer** card directly above **Dungeon & raid history** that appears only when **History drawer** is enabled, and shortened width choice labels to `1 col (360)`, `2 cols (420)`, and `3 cols (540)` so nothing truncates.

## 2.5.1 (2026-12-16): Hotfix — Fix WASD/Space keyboard lockout on Settings > Loot rolls
- **Settings UI (`UI/Window.lua`, `UI/Widgets.lua`):**
  - Fixed a keyboard-capture bug on **Settings > Loot rolls** where idle Need/Greed/Pass keybind tiles attached `OnKeyDown`/`OnKeyUp` scripts after `EnableKeyboard(false)`, causing WoW's frame engine to implicitly re-enable keyboard capture with `PropagateKeyboardInput = false` and swallow WASD, Space, and hotkeys while the Settings window was open. Keybind scripts are now attached strictly while actively capturing a keybind and detached immediately on key-up, Escape, combat, or hide.
  - Hardened Settings search box focus handling so clicking the clear `X` button, clicking/dragging the window, or closing Settings always clears keyboard focus immediately.

## 2.5.0 (2026-12-16): 4-Edge Dockable Loot History Drawer, Auto-Columnar Roll Chat & Dungeon Skinning Cursor Fix
- **Loot rolls — Opt-in 4-Edge Dockable Auto-Columnar Loot History Drawer (`LootRollDrawer.lua`, `LootRoll.lua`, `LootRollChat.lua`, `Core/Features.lua`, `Core/Frames.lua`, `UI/Window.lua`, `ReadyToWork.toc`):**
  - Opt-in (**off by default**, zero frames/CPU/GC when disabled, zero `OnUpdate` scripts) collapsible loot history rail that docks cleanly to any screen edge (`left`, `right`, `top`, `bottom`) with a fixed-pixel handle/header bar that never shifts or resizes when tucking or expanding.
  - **Right-click the handle/header bar** to flip sides (`Flip side`), switch expand direction (`Left`, `Right`, `Top`, `Bottom`), toggle **Auto-expand on loot** / **Pin open**, pick width & column density (`360px 1-col`, `420px 2-col`, `540px 3-col`), **Unlock & move**, **Reset position**, or **Hide drawer**.
  - Includes a **Live Session + 10-run** switcher, **5 live-count filter pills** (`All`, `Won`, `Need`, `Greed`, `Pass`), mouse-wheel scrolling, **Left-click anywhere on a card** to expand/collapse its Auto-Columnar roll breakdown (`1–3` cols, `> 6` passers summarized, `All passed` cards kept clean with no chevron), **Shift + Left-click** to link in chat, **Hover** for the shared columnar tooltip, and **Right-click anywhere on a card** for `Auto-Greed this item` / `Auto-Pass this item` / `Clear auto-rule` (quiet pill only when a rule is active).
  - **Automatic chat-vs-drawer routing:** while the drawer is ON, all loot roll messages are silenced from chat and routed straight to the drawer (regular non-roll loot stays visible); turning the drawer OFF immediately restores compact expandable rolls with hover in chat.
  - Added `/rtw rolls drawer [on|off|toggle|left|right|top|bottom|flip|auto|pin|width <340-580>|reset|test]`.
- **Loot rolls — Auto-Columnar Chat & Hover Tooltip Overhaul (`LootRollChat.lua`, `Media/spacer.png`):**
  - Upgraded expanded in-place chat rolls to pixel-aligned **Auto-Columnar** `1–3` columns adapting to `ChatFrame:GetWidth()`, with event-driven roster class colors, **4-shade same-class tint shifts**, `> 6` passers summary, native gold winner star (`UI-RaidTargetingIcon_1`), and a tiny `7px` emerald self-indicator dot (`circle.png`) next to `You` (stepping aside when you win so the gold star stays clean).
  - Fixed 5-man hover tooltips (removed redundant winner subtitle above row 1; aligned `Pass` rows with **Player Name** on the left and **`Pass`** on the right) and added **paired 2-column columnar** raid hover tooltips for `> 6` active rolls (20/40-man raids).
- **Gather tooltips — Non-red dungeon & raid corpse skinning (`GatherTips.lua`):**
  - Added `SetUnitCursorTexture` live cursor detection alongside `ErrorLine (41)` and `INSTANCE_CORPSE_KINDS` fallback so trained skinners see required Skinning levels on green/yellow/gray dungeon & raid corpses on Forever `1.60.1` even when Blizzard hides all tooltip text, colors, and widths as secret values.

## 2.4.2 (2026-12-15): Compact expandable loot roll chat, Gather tooltip color & raid corpse fixes, and Flight path shorthand
- **Loot rolls — Compact expandable chat rolls (`LootRollChat.lua`, `LootRoll.lua`, `Core/Features.lua`, `ReadyToWork.toc`):**
  - Compacts multi-line `CHAT_MSG_LOOT` group roll spam via taint-safe `ChatFrameUtil.AddMessageEventFilter` into 1 summary line showing the winner's roll vs. your roll, preserving native Loot chat color, timestamps, and scrollback.
  - Adds clickable `|Haddon:ReadyToWork:roll:<id>|h` links via `EventRegistry` (`SetItemRef` + `ChatFrame.OnHyperlinkEnter`/`Leave`) that expand and collapse grouped Need / Greed / DE / Tmog / Pass rolls in place via `TransformMessages` (skipping secret chat lines in `historyBuffer`) alongside an instant hover tooltip preview.
  - Smart badge rules: `[+ N rolls]` counts actual non-pass rolls (`2+`), `[+ Details]` shows for `1` roll plus passes, and `All passed` / solo no-spam wins stay clean with no expand link.
  - Includes `lineID` multi-tab deduplication, **Compact chat tabs** (`General` default vs. `All`), single-use immediate duplicate `"Winner receives loot"` hiding (`compactChatHideLooted`, on by default, never swallowing cloth/coins/quest drops), simultaneous identical-item tracking via `|HlootHistory:<id>|h`, late `LOOT_ROLL_LOST_ROLL` in-place updates, and `/rtw rolls compact [on|off|test]`, `compactscope general|all`, `compactloot [on|off]`.
- **Gather tooltips — Blizzard color sync & dungeon/raid corpse fixes (`GatherTips.lua`, `GatherData.lua`):**
  - Syncs herb, ore, locked chest (explicit `Lockpicking` lines only), and corpse skill bands directly with Blizzard's live difficulty colors (`red` / `orange` / `yellow` / `green` / `grey` across Forever's extended yellow/green windows) and fixes 5-band non-red skinning.
  - Adds Forever `1.60.1` secret-text dungeon/raid corpse `ErrorLine (41)` detection (e.g., Dire Maul & Onyxia) with FontString pixel-width disambiguation (`Skinnable` vs. `Requires Mining` / `Herbalism` / `Engineering`) and Classic instance map filtering so skinnable beasts never show Mining in **Custom selection** mode.
  - Adds Forever starter nodes (`Stunted Silverleaf = 1`, `Wilted Peacebloom = 1`, `Poor Copper Vein = 1`), `PROFESSION_EQUIPMENT_CHANGED` refresh, and upgraded `/rtw gather probe` diagnostics.
- **Flight timer — Colloquial flight path shorthand (`FlightTimes.lua`, `FlightTimer.lua`, `UI/Managers.lua`):**
  - Maps all 69 WoW Forever `1.60.1` TaxiNodes to colloquial player shorthand (e.g., `Ironforge` instead of `Ironforge, Dun Morogh`, keeping zone qualifiers only where duplicate or multi-hub names require disambiguation) across party ETA messages, timer bar titles, and **Manage routes** labels while preserving non-English locales and zero hot-path allocation.

## 2.4.1 (2026-12-15): Level 61+ & Raid Boss skinning tooltips
- **Gather tooltips (`GatherTips.lua`, `UI/Managers.lua`):**
  - Resolves exact Skinning skill requirements on level `61` (`305`), level `62` including **The Beast** in UBRS (`310`), and level `63` / `??` Raid Boss (`315`) corpses across Forever raids (**Barrow Deeps**, **Hyjal Summit**, **Onyxia's Lair**) and high-level zones, plus minimum `(playerLevel + 10) * 5+` estimates on `??` corpses below level cap.
  - Hooks `Enum.TooltipDataType.Corpse` alongside `Unit` and world-cursor `Object` fallthrough, strips WoW color escapes (`|c...` / `|cn...:`) and `"Corpse of %s"` titles, parses `Enum.TooltipDataLineType.UnitLevel`, and supports `tooltip:GetLeftLine(lineIndex)` fallback.
  - Supports Forever `1.60.1` secret-text dungeon/raid corpse tooltips when gather skill-band colors remain observable (anchored strictly after `UnitDead` and disambiguated across trained Skinning / Mining / Herbalism / Engineering, with zero false positives on unskinnable Elementals, Mechanicals, Undead, or PvP guards), plus open-world creature-type filtering in **Custom selection** mode and `/rtw gather probe`.
  - Added Forever Skinning level-band reference rows to **Browse gather data** (`/rtw diag skinning`).

## 2.4.0 (2026-12-14): Searchable Manager screens, Smart Undo, instant vendor drop-to-sell, profession respec & 50+ Forever fixes
- **12 searchable, paginated Manager windows & 5-item Settings previews (`UI/Manager.lua`, `UI/Managers.lua`, `AutoVendor.lua`, `UI/Window.lua`, `Core/Features.lua`):** Added a shared O(1) 10-row pooled `FULLSCREEN_DIALOG` manager architecture (single-modal mutex, live search, filter pills, 2-click **Clear**, Undo, and `0` idle `OnUpdate`) across **Auto-vendor items & Vendor log** (`/rtw vendor manage`), **Quick destroy lists**, **Spell ranks**, **Loot roll history**, **Bar profiles**, **Auto-open containers**, **Minimap buttons** (with 1-click stale-addon pruning), **Mailbox recipients** (favorites & same-faction alts), **Character copy & cleanup** (per-feature copy batched into 1 Undo), **Flight routes** (speed bucket & faction), **What's new**, and **Diagnostics** (`/rtw diag [gather | spells | quests]`). All inline Settings list previews now sort by plain name and cap at 5 items with a clickable `"Showing 5 of N — Manage all..."` link.
- **Smart Undo, surgical Right-click history & wheel-zoom coalescing (`Core/Store.lua`, `Core/Frames.lua`, `UI/Window.lua`, `UI/Widgets.lua`, `LootRoll.lua`):** Toggling a setting back (`A → B → A`) or adding and immediately removing an item cancels cleanly to `0` Undo entries; out-of-order net-zero Settings visits collapse automatically (while preserving `Reset position` / `Restore defaults`); **Right-clicking Undo** opens a context menu to undo any individual recent change out of order; and wheel-zooming any movable HUD frame (or stepping Loot Roll Preview sliders) across 30+ ticks collapses into **1 before → after `"Resize ..."` Undo step** (or `0` if scrolled back to start) with anchor-based math for zero floating-point pixel drift.
- **Manager & input micro-interactions (`UI/Manager.lua`, `UI/Window.lua`, `AutoVendor.lua`, `LootRoll.lua`):** Added mouse-wheel page flipping (`Shift + Wheel` jumps 5 pages), **Right-click `Page X / Y`** to jump to Page 1, mouse-wheel tab cycling over filter pills, **Right-click** / **`Alt + Left-click`** row actions (skipping destructive `danger` actions), **`Shift` / `Ctrl + Left-click`** item & spell linking, mouse-wheel & Right-click-default on slider value pills, and two-stage `Escape` (clears active search before closing; `Enter` unfocuses search).
- **Instant vendor drop-to-sell & conflict-free Bag `Alt-click` (`AutoVendor.lua`, `QuickDestroy.lua`, `UI/Managers.lua`):** Dropping, `+ Add`ing, or `Alt-click`ing a saleable white or green item while a vendor is open remembers it **and** immediately sells all eligible stacks right then (tracked for 1-click **Buy back sale**) while respecting Forever's `ExcludeJunkSell` / `GetBackpackSellJunkDisabled` bag flags. Bag `Alt-click` works at open Vendors, in all 4 Item Managers (`Vendor`, `Quick destroy`, `Loot roll rules`, `Auto-open`), and on their Settings pages (smartly routing non-gray items to Quick destroy's **Included** list and gray/conjured items to **Protected**), yields cleanly at the Auction House / Trade, and exports `_G.ReadyToWork_ClaimsBagAltClick()` for seamless coexistence with other addons.
- **Professions respec discovery, non-blocking Loot rolls, adjacent NPCs & Fishing Auto-open (`MaxSpells.lua`, `BarLayouts.lua`, `LootRoll.lua`, `Talk.lua`, `AutoOpen.lua`):**
  - **Bar profiles & Spell ranks:** Scans `GetProfessions()` + `GetProfessionInfo()` across primary & secondary profession slots (`Cooking`, `Fishing`, `First Aid`, `Herbalism`, `Skinning`, etc.) so respecs always recognize and restore learned profession spells, uses `C_SpellBook.PickupSpellBookItem` / `C_Spell.PickupSpell`, and trims trailing macro whitespace on Forever `1.60.1`.
  - **Loot rolls:** Removed all client-side Need/Greed button disabling and `"Need unavailable"` blocks — Need, Greed, and Pass buttons are always clickable in live rolls and Preview mode.
  - **Talk & quests:** Fixed clicking directly from one quest-giver NPC to an adjacent quest-giver NPC stalling without collecting quests (per-NPC conversation reset, secret-GUID `UnitIsPlayer == false` fast-path, empty panel auto-close, and transition deferral).
  - **Auto-open:** 3–4x faster multi-container opening after looting (`~0.05s` overhead for 2 fished trunks), rejects Forever `1.60.1` secret `GameObject` (Fishing Bobber) GUIDs on `LOOT_READY`, never calls `CloseLoot()` before `LOOT_OPENED` confirms `isFromItem == true`, and listens to `UNIT_SPELLCAST_SENT` / `START` / `CHANNEL_START` / `CHANNEL_STOP` so casting Fishing mid-open cleanly defers and auto-resumes after the cast without ever leaving a stuck loot window.
- **Forever `1.60.1` stability & 50-item hardening audit (`QuestKills.lua`, `GatherTips.lua`, `FastLoot.lua`, `Core/LootWindow.lua`, `FlightTimer.lua`, `Mailbox.lua`, `TrainAll.lua`, `UI/Launcher.lua`, `UI/Entry.lua`, `UI/Unlock.lua`, `Core/Core.lua`, `Core/Migrate.lua`):** Fixed narrow-header/collapsed-card/stat-chip/keybind-tile/two-word-winner/quest-marker-preview layout collisions, `UISpecialFrames` Escape cascade, combat-safe `SetPropagateKeyboardInput` & `Settings.OpenToCategory` guards, `Helper.GroupChannel` (`INSTANCE_CHAT` → `RAID` → `PARTY`), escaped `|` pipes in slash help, Shift-click links in `/rtw rolls`, taint-free `GroupLootContainer` suppression & mouse restore on disable, Edit Mode `LootWindow` restore, Blizzard minimap prefix whitelist before `issecurevariable`, LoadOnDemand `Blizzard_TrainerUI` hooking, `DELETE_GOOD_ITEM` popup pause in `QuickDestroy`, fail-closed `issecrettable`/`issecretvalue` guards, Reagent Bag index `5` capacity in `FastLoot`, cross-realm Forever surname safety, `BindCharacter` proxy table, and `0` idle CPU/GC across all modules.

## 2.3.0 (2026-12-10): Modern loot rolls anywhere, BoP auto-confirm, Auto-Greed/Pass rules & fixes
- **Loot rolls overhaul (`LootRoll.lua`, `Core/Features.lua`, `Core/Core.lua`, `UI/Window.lua`):** Moved **Loot rolls** from **Accessibility** to **Bags & Vendors** as a per-character module (off by default, lossless legacy settings migration) working anywhere (dungeons, raids, open world) while keeping 10-run Roll History scoped to dungeons & raids; redesigned cards in **Modern Obsidian** with centered **Need | Greed | Pass** buttons, uniform wide spacing and clear vertical dividers, a `0.6s` accidental-click guard, and a live in-card **Contrast / Modern** toggle for the **High-Contrast (Accessibility)** skin (`24–96px`).
- **BoP auto-confirm & Auto-Greed/Pass rules (`LootRoll.lua`, `Core/Features.lua`, `UI/Window.lua`):** Automatically confirms Blizzard's Bind on Pickup roll popups (`autoConfirm`), and adds per-character **Auto-Greed / Auto-Pass** item rules via `Shift-click` / `Alt-click` on a card's **Auto** pill, right-clicking Roll History rows, or the dedicated pop-out **Manage auto-rules** window anchored in the top stats strip (live search, `All / Greed / Pass` filters, 10-row pagination, `+ From bags` / `+ From history` pickers, 2-click **Clear all**, and Undo).
- **Fast loot & Auto-open (`Core/LootWindow.lua`, `FastLoot.lua`, `AutoOpen.lua`):** Added a shared `LootWindow` coordinator that cancels Forever's `ScrollingFlatPanel` `HideAnim` on `LOOT_READY` so full bags never close the loot window, added pre-loot bag-capacity planning and Master Looter stand-down, and fixed `AutoOpen` 0-alpha visibility and multi-item loot error handling.
- **Gather tooltips (`GatherTips.lua`, `GatherData.lua`):** Displays a compact sure-catch target (`Sure catch at 75 · you 1`) on fishable pools below sure-catch in default mode (hiding once guaranteed and keeping full red warnings when too low), plus taint-safe `TooltipDataProcessor.AllTypes` hooking, live skill + temporary bonus fallback, and Forever zones (`Riverglades`, `Fresh Wreckage`, `Mount Hyjal`).
- **Addon-wide UI & stability hardening (`UI/Window.lua`, `BarSwap.lua`, `QuestKills.lua`, `Core/Frames.lua`, `BarLayouts.lua`, `Talk.lua`, `UI/Unlock.lua`, `UI/Launcher.lua`, `UI/Intro.lua`):** Elevated pop-out dialogs/previews opened from Settings (`ReadyToWorkLootRollRulesWindow`, `ReadyToWorkBarProfileBox`, `ReadyToWorkQuestMarkerPreview`) to `FULLSCREEN_DIALOG` so they never render behind Settings cards, fixed anchor/drag/`OnHide`/combat guards, detached idle Settings `OnUpdate`, added `GameTooltip:IsOwned` guards across all `OnLeave` handlers, preserved Forever two-word character names in **Bar profiles** and **Talk & quests**, and eliminated unnecessary **Bar profiles** timer/slot scans on zone travel.

## 2.2.0 (2026-12-06): 2-column Settings dashboard, 10-dungeon roll history, green auto-sell & fixes
- **Settings UI (`UI/Window.lua`, `Core/Features.lua`):** Expanded the default Settings window to a responsive 2-column dashboard (`1034×700`, with a clean 1-column fallback when narrowed), removed the redundant "turned off" page banner (keeping subtle dimming alongside the header toggle), added action-row wrapping for narrow columns, and preserved **Revert visit** when returning from **Preview rolls** or **Move frames**.
- **Loot rolls (`LootRoll.lua`, `Core/Features.lua`, `UI/Window.lua`):** Lowered default button size to `48px` with smooth scaling down to `24px` (`24–96px`), added collapsible **10-dungeon roll history** ordered newest to oldest (skipping empty 0-item visits, separating post-reset runs, and migrating legacy single-dungeon history), fixed preview closing when adjusting sliders/options while disabled, fixed the preview bar's hint text overlapping top buttons, moved **Preview rolls** into the **Layout & position** card header, and fixed the overlapping keybind footer text.
- **Auto-sell & auto-repair (`AutoVendor.lua`, `Core/Features.lua`, `UI/Window.lua`, `README.md`):** Renamed from **Sell & repair** (keeping `"Sell & repair"` as an alias) and allowed opting saleable **green (Uncommon)** items into **Remembered items** via drag-and-drop or **Choose from bags...** while keeping quest/no-value/Rare+ safety guards intact.
- **Quest markers (`QuestKills.lua`, `Core/Features.lua`):** Replaced the 8 Blizzard raid markers with 4 quest icons (**Sword**, **Target**, **Bag**, **Chest**) in compact 2×2 grids and a 1×3 **Icon position** row.
- **Gather tooltips (`GatherData.lua`, `GatherTips.lua`):** Added missing Classic/Forever fishing pools (`Greater Sagefish School`, `Stonescale Eel Swarm`, `Lesser Sagefish School`, and wreckage/darter pools) plus `Dalaran` (`130`), added a secret-safe `C_Map` parent-zone fallback for sub-areas, and added a 1-line world-object `GameTooltip:OnShow` fallback.

## 2.1.0 (2026-12-05): Accessible dungeon loot rolls, form/stance bars & fixes
- **New module — Loot rolls (`LootRoll.lua`, `Core/Features.lua`, `UI/Window.lua`, `Bindings.xml`, `UI/Entry.lua`, `UI/Unlock.lua`):** Low-vision accessibility helper under **Accessibility** (off by default, 5-man dungeons only) replacing Blizzard's group loot popups with movable, high-contrast cards featuring oversized **NEED / GREED / PASS** icons + labels (with **PASS** separated), queue order numbers (`#1 · NEXT` / `1 of N`) and queued Need/Greed/Pass keybinds (configurable right in Settings or under `Options > Keybindings > ReadyToWork`), Blizzard BoP popup compatibility, a floating **Preview rolls** bar with live sliders, click-through `GroupLootContainer` suppression, and per-dungeon roll history (`/rtw rolls`).
- **Spell ranks (`MaxSpells.lua`, `Core/Features.lua`):** Route newly learned form/stance-locked abilities (Druid forms, Warrior stances, Rogue Stealth, Priest Shadowform) onto their own form/stance bar with multi-form placement, caster-bar protection when trained shifted, secondary-bar fallback, and the **Place form/stance spells on their own bar** (`formbars`) toggle.
- **Quest markers (`QuestKills.lua`):** Secret-preserving dungeon quest markers hiding completed objectives and displaying only unfinished ones.
- **Gather tooltips (`GatherTips.lua`, `Core/Features.lua`):** Default to red-only warnings when your skill is too low, with a **Show all skill levels** toggle to reveal orange/yellow/green/gray skill-up bands.
- **Talk & quests (`Talk.lua`):** Fixed single-quest `QUEST_DETAIL`, turn-in/existing-gray handling respecting **Include gray quests** while preserving manual player clicks, and shifting-index `QUEST_GREETING` acceptance.

## 2.0.0 (2026-12-02): Train all, Bar profiles overhaul, Obsidian UI 2.0 & Move frames
- **New module — Train all (`TrainAll.lua`, `Core/Features.lua`):** Docked bar on `ClassTrainerFrame` to train all affordable spells or recipes in one click, with a hover preview tooltip, paced `TRAINER_UPDATE` chaining, retry caps, and safe skipping of pet trainers and unlearned profession slots (`/rtw train [on|off|all|chat]`).
- **Bar profiles overhaul & performance (`BarLayouts.lua`, `BarSwap.lua`, `MaxSpells.lua`):** Eliminated spec-swap and profile-load freezes via frame-paced loading, cached spellbook lookups, and coalesced spec-swap settle timers; removed false auto-update pauses and review popups so manual edits save directly; added respec auto-fork & inline Respec card, deferred talent-spell auto-restore without overwriting unlearned slots, Forever `CommitConfig` rescan, right-click tile Copy/Rename/Delete, paired bottom defaults with Quick destroy, and Blizzard Equipment Manager set save/swap/undo support.
- **Obsidian UI 2.0, Intro, Minimap & Move frames (`UI/Window.lua`, `UI/Intro.lua`, `UI/Unlock.lua`, `UI/Launcher.lua`, `UI/Widgets.lua`, `Media/shadow.png`, removed `UI/Menu.lua`):** Retired the legacy Quick Menu; removed redundant Status cards, collapsed secondary cards with summaries, hid inactive dependent options, placed **General settings** directly under **Home**, and added **Mute routine chat reports** (`quietChat`); limited auto-Intro to fresh installs and switched update notices to a quiet one-line `[What's New]` chat notice for new modules; redesigned the Intro footer (**Open settings** / **Move frames** / **Got it**); defaulted the minimap orb to `180°` with a connected **Settings** pill; added a centered header **Move frames** button with live hover preview, clean single-box Edit Mode outlines with faded underlying frames and clamped pill tags, and a 9-part rounded drop shadow eliminating bright-sky corner seams.
- **Talk & quests, Gather tooltips, Mailbox & Flight timer (`Talk.lua`, `GatherTips.lua`, `Mailbox.lua`, `FlightTimer.lua`, `QuestKills.lua`):** Added stack-aware highest vendor-price quest reward badges and separated shared party quests (`shared`); defaulted **Gather tooltips** to **Auto (trained skills)** mode alongside **Custom selection**; populated individual recent recipients in **Settings > Mailbox > Lists** with undoable removal; and added a toggling **Hide preview** control for Flight timer plus automatic preview dismissal when closing Settings or switching pages.

## 1.59.2 (2026-11-30): Quest markers, soulbound quest items, frame resizing & fixes
- **Quest markers (`QuestKills.lua`):** Show kill and loot icons side-by-side with independent counts when a mob satisfies both objectives, and match badge count/border colors to WoW Forever creature difficulty (`C_PlayerInfo.GetContentDifficultyCreatureForPlayer` and Forever nameplate bands).
- **Talk & quests (`Talk.lua`, `Core/Features.lua`):** Added **Auto-accept soulbound quest items** (`/rtw talk items [on|off]`, on by default) to auto-use and accept newly looted soulbound quest-starting items when safe while keeping pre-existing items and non-soulbound/tradeable items (such as Craftsman's Writs) untouched.
- **Quick destroy, Bar profiles & Unlock resizing (`Core/Frames.lua`, `UI/Unlock.lua`, `QuickDestroy.lua`, `BarSwap.lua`, `FlightTimer.lua`):**
  - Resizing now stays pinned around a frame's visual center without drifting while scrolling, Unlock mode keeps overlays steady with a scaled footprint indicator, **Quick destroy** and **Bar profiles** fans scale proportionally with their buttons, and **Alt + Mouse Wheel** resizes any HUD frame directly anytime without leaving camera scroll blocked.
- **Mailbox (`Mailbox.lua`):** Fixed batch gold summaries double-counting when mail slots shifted during async deletion, waiting for `PLAYER_MONEY` settlement before reporting.
- **Flight timer (`FlightTimer.lua`, `FlightTimes.lua`):** Added Alliance/Horde Moonglade Druid gossip flights and generic gossip-flight learning, plus clean **Stopping early** handling for multi-hop Request Stop without overwriting full-route times.
- **Defaults & Minimap layout (`BarLayouts.lua`, `Core/Features.lua`, `UI/Launcher.lua`):** Turned **Auto-update current spec profile** on by default for Bar profiles, and moved the default minimap button position to the top-left (`135°`) so fresh profiles clear the LFG eye.

## 1.59.1 (2026-11-28): Keep lower-rank spells
- **Automatic multi-rank preservation (Spell ranks & Bar profiles):** Lower-rank spells on your action bars and saved Bar profiles are now left untouched whenever a higher rank of the same spell is also present (controlled by **Keep lower ranks when higher rank is on bars** / `/rtw spells multi [on|off]`, on by default).
- **Per-character kept-rank pins:** Added a **Kept lower-rank spells** drop zone and spellbook picker under **Settings > Spell ranks** (`/rtw spells keep [id|clear]`, `/rtw spells unkeep <id>`) to pin exact spell ranks even when no max-rank copy is on your bars.

## 1.59.0 (2026-11-28): Fast loot, Mailbox, per-character settings & quiet changelog

- **New module — Fast loot (`FastLoot.lua`):**
  - Collects all unlocked loot slots in one frame on `LOOT_READY` / `LOOT_OPENED` without the ~0.4s loot window delay or flash, while standing aside for **Auto-open** container loot sessions.
  - Safely suppresses the brief `LootFrame` visual flash with `SetAlpha(0)` (never calling `Hide()` or `CloseLoot()` while server loot is in flight) and immediately restores the window for `LOOT_BIND_CONFIRM`, locked/Master Loot slots, full-bag errors (`ERR_INV_FULL`), modifier-key holds (`Shift`), or a `0.30s` safety reveal check.
  - Supports **Hide loot window while fast-looting** and **Auto-loot even when WoW Auto Loot is off** toggles plus an inline **Enable WoW Auto Loot** quick action (`/rtw loot [on|off|hide|always]`).
- **New module — Mailbox (`Mailbox.lua`):**
  - Adds a compact Inbox bottom bar with **Gold only** and **Collect all** plus a high-contrast emerald dropdown beside `To:` on **Send Mail** for **Alts & recent recipients**.
  - Collects gold even when your bags have `0` free slots, honors a configurable **Keep free bag slots** reserve (`0–10`) for item attachments, and skips CoD, GM mail, and failed/`Unique` items cleanly with one chat summary.
  - Strictly zero-loss: never calls `DeleteInboxItem`, `ReturnInboxItem`, `GetInboxText`, or `SendMail`.
- **WoW Forever full character names & Per-character settings (`Core/Core.lua`, `Core/Migrate.lua`, `Core/Features.lua`):**
  - Split **Sell & repair**, **Auto-open**, **Quick destroy**, **Spell ranks**, and **Talk & quests** per character while keeping **Fast loot**, **Mailbox**, **Bar profiles** (per-char/per-spec storage), **Quest markers**, **Gather tooltips**, **Flight timer**, **Minimap buttons**, and frame positions account-wide; existing characters automatically inherit their lists while brand-new level-1 alts start clean.
  - Added **Copy from character** under **General → Character settings**, each per-character page's `···` menu, and `/rtw copy [character] [helper]`.
  - Resolved WoW Forever two-word character names (`UnitFullName("player")` / `UnitNameFromGUID` / `GetPlayerInfoByGUID`, e.g. `"Hexual Angst"`) and live `PLAYER_LEVEL_UP` level updates across character lists, Mail recipients, and `/rtw copy`.
- **Quick destroy & Changelog UI polish (`QuickDestroy.lua`, `UI/Intro.lua`, `UI/Window.lua`):**
  - Fixed **Quick destroy** showing while plenty of bag slots are free even when manually included items are in your bags.
  - Full **Introduction** now auto-shows only for brand-new installs (`"Show update notifications in chat"` opt-in, off by default), compact **New module** popup shows only when `newModule = true`, and a quiet **What's new** button lives at the bottom of the Settings sidebar (`/rtw updates`), with its unread dot completely hidden once read and **General** workspace buttons grouped above **Character settings**.

## 1.58.0 (2026-11-27): Batch Sell items, quest count badges & Hyjal/Riverglades flight times

- **Sell & repair (`AutoVendor.lua`):** Fixed manual **Sell items (#)** stopping after a single stack; clicking once now sells all eligible gray and opted-in white items across async merchant ticks (unless Blizzard blocks bulk sales).
- **Quest markers (`QuestKills.lua`, `Core/Features.lua`, `UI/Window.lua`):** Added high-contrast remaining kill/loot count pill badges on nameplate markers, cursor hover markers, and Settings previews (`Show remaining count`).
- **Flight timer (`FlightTimes.lua`, `FlightTimer.lua`):** Added Mount Hyjal (`Summit of Eternity`, `Tainted Foothills`) and Riverglades (`Farholde Keep`, `Rog'mar`) route estimates and clearer untimed-route wording.

## 1.57.3 (2026-11-26): Intro checkbox & close button fix

- **Introduction window (`UI/Intro.lua`, `UI/Widgets.lua`):**
  - Fixed `W.Checkbox` click synchronization so clicking **Don't show automatically on future updates** reliably displays its checkmark/accent state and saves `skipUpdates`.
  - Added a top-right **Close (`X`)** button, clean footer/release-note text wrapping, and `OnHide` persistence for `seenVersion`.

## 1.57.2 (2026-11-26): Clean fan button tooltips

- **Bar profiles & Quick destroy buttons:**
  - Opening the fan immediately dismisses the main button's tooltip and suppresses it while the fan stays open (and right-clicking hides it before opening Settings; closing the fan hides any open tile tooltip).
  - Main-button and fan-tile tooltips now anchor toward the interior of the screen and away from the fan axis (`ANCHOR_LEFT` / `ANCHOR_RIGHT` on vertical fans; `ANCHOR_TOP` / `ANCHOR_BOTTOM` on horizontal fans) so the buttons can sit anywhere on screen cleanly.

## 1.57.1 (2026-11-25): Custom Orc Peon icon, UI hierarchy, chat toggles & keybindings

- **Custom branding & icons:**
  - Added a custom Orc Peon icon (`Media/icon_rtw.png`) with a circular mask on the minimap button and updated **Minimap buttons** to use a distinct spyglass icon.
- **Settings UI hierarchy & polish:**
  - Stacked child switches directly beneath their parent toggle with an indented L-shaped connector (`Include gray quests`, `Use guild funds first`, `Lock minimap button`) and dimmed/disabled dependent sliders and choices when their parent turns them off.
  - Fixed multi-line `note()` text wrapping, widened the header subheading margin, added 4 symmetric **Sell & repair** status chips (`Sold today`, `Sold lifetime`, `Repairs today`, `Repairs lifetime`), renamed pages for clarity (`Sell & repair`, `Auto-open`, `Gather tooltips`, `Minimap buttons`) with old-name aliases preserved, reordered the **World** section (`Quest markers`, `Talk & quests`, `Gather tooltips`, `Flight timer`), and standardized on American English (`Behavior`, `gray`, `dialog`).
- **Chat reporting controls:**
  - Added a **Report in chat** toggle (off by default; `/rtw bars chat on|off`) to **Bar profiles**, plus sealed remaining unguarded automatic chat prints across **Spell ranks**, **Sell & repair**, and **Quick destroy**.
  - Added a quiet once-per-version chat notice on first load after an update.
- **Keybindings & Gather tooltips:**
  - Moved ReadyToWork's keybindings into their own **Options > Keybindings > ReadyToWork** category.
  - Cleaned up **Gather tooltips** and documented Forever `1.60.1.71139` combat secret-string behavior on hovered 3D world-object names (skill ranks, zone fishing data, and corpse tooltips continue working in combat).

## 1.57.0 (2026-11-25): Quiet bar auto-update, version-aware intro & release packaging

- **Bar profiles auto-update:**
  - Stopped login / `/reload` auto-update chat warning spam: background post-settle checks now run quietly (any hold reason still displays on the **Bar profiles** Status card in Settings).
  - Deleted or renamed macros on the same spec's saved profile no longer stall auto-update as unknown cross-spec buttons.
- **Version-aware Introduction:**
  - Automatically opens once after every version, minor, or patch update while preserving all saved settings, showing your previous version and a **What's new** note.
  - Replaced **Don't show this again** with **Don't show automatically on future updates**.
- **Community release prep:**
  - Added `.pkgmeta`, `.gitignore`, `.github/workflows/release.yml` (`BigWigsMods/packager`), and CurseForge/Wago ID placeholders in `ReadyToWork.toc`.

## 1.56.0 (2026-11-25): Combat resilience, Bar auto-update fix & polish

- **Combat support:**
  - **Gathering skill:** caches your learned skill ranks/bonuses and current zone/subzone so herb, ore, chest, fishing pool, and skinnable corpse tooltips continue working during combat even when Blizzard hides live skill/unit APIs (with tooltip-line fallback for corpse levels).
  - **Unlock mode & Minimap button:** unlock mode now opens and stays usable during combat for ReadyToWork's own unprotected frames, and ReadyToWork's minimap button can be shown, hidden, or dragged in combat.
- **Bar profiles auto-update:**
  - Automatically syncs pending safe changes after login/`/reload` settle and immediately when **Auto-update current spec profile** is switched on.
  - No longer drops bar edits made during casting or the post-reload settle window, and tracks new spells auto-placed by **Spell ranks**.
  - Deduplicates repeated automatic-pause chat warnings and displays the hold reason directly on the **Bar profiles** Status card when manual review is needed.
- **UI & glitch fixes:**
  - Fixed the Quick destroy main button tooltip when set to immediate destroy mode (`Right-click: settings.`).
  - Cancelled any prior `/rtw flight test` preview timer before starting a new preview, landing on a real flight, or turning the timer off.
  - Settings window rail dot and header switch now reflect `fanStandsDown` accurately when the legacy standalone `MinimapFan` addon is loaded.
  - Toggling items in **Never open** (`Open.SetSkip`) now updates the docked Containers bag bar count immediately.
  - `/rtw vendor log` now prints recent vendor log lines in chat.
- **Performance & cleanup:**
  - **Launcher** now detaches its `OnUpdate` completely when the fan menu and unread badge are hidden, using `LibDataBroker-1.1` callbacks for badge updates.
  - **Settings window** coalesces rapid `BAG_UPDATE_DELAYED` redraws.
  - **Quest markers** clears its log-throttle cache on zone/reload transitions.
  - Removed duplicate `PartyChat` helper in `FlightTimer.lua` (reusing `Helper.GroupChannel`), unused `SECURE` table in `Frames.lua`, and stale `MaxSpells.lua` text/comments.
  - Refreshed `README.md` and `CHANGELOG.md`.

## 1.55.0: Rare detection removed

- Removed the Rares helper and added SavedVariables schema migration `4 -> 5` to clean up `rares` settings, placement, and hints.

## 1.54.0: UI refinements & Containers bag bar

- Containers pauses cleanly on full-bag stalls and docks an **Open all** bar onto open bag frames.
- Status cards render stat chips and header actions; Flight timer shows `HH:MM:SS` for lifetime flight time; General uses a single card.
- Dragging sliders deduplicates integer steps and suppresses chat spam until release.
- Removed inline History cards from the Settings window.

## 1.53.1 (2026-11-22): Talk buttons readable

- Anchored Skip talk / Accept / Turn in tooltips beside the button strip so they never cover the buttons.
- Active Talk switches render as filled green buttons with white text and live-update open tooltips on click.

## 1.53.0 (2026-11-22): Talk & quests

- Added **Talk & quests** with independent **Skip talk**, **Accept**, and **Turn in** switches, a dockable 3-button strip, quick menu entries, `/rtw talk`, and key bindings.

## 1.52.0 (2026-11-22): Gathering skill on tooltips

- Added **Gathering skill** tooltips for herbs, ore veins, locked chests, fishing pools, and skinnable/gatherable corpses (`GatherData.lua`).

## 1.51.0 (2026-11-22): Vendors overhaul

- Added **Auto-repair** (including optional guild funds), **Sell items** itemized preview tooltip, **Buy back sale** for ReadyToWork's own sales, and SavedVariables schema `3 -> 4` (remembered white items stored by plain name).

## 1.50.0 (2026-11-22): Settings window & single minimap button

- Combined ReadyToWork's settings bag and Minimap Fan into one minimap button (schema `2 -> 3`).
- Built the Settings window, Quick menu, Unlock mode, Introduction, and AddOns panel from the unified registry in `Core\Features.lua`.

## 1.40.0 (2026-11-22): Core registry & unified Undo

- Added `Core\Features.lua`, `Core\Store.lua` (50-edit undo history across window, menu, commands, and frame drags), `Core\Migrate.lua` (schema `1 -> 2`), `/rtw reset <name>`, and tooltips on all quick menu entries.

## 1.30.0 (2026-11-22): Reliability & performance pass

- Bar profile rank/macro/undo fixes, spec-switch spell rank passes, objective-diff quest marker rebuilds, fewer Quick destroy rescans, bag-confirmed vendor sales, and settled Minimap Fan rendering.
