# ReadyToWork Changelog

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
