# ReadyToWork Changelog

## 2.7.13 (2026-12-29)
- **Strict per-drop roll isolation:** Tightened late roll matching so a player's roll on one copy of a multi-drop raid item can never bleed onto another copy that just finished rolling.

## 2.7.12 (2026-12-29)
- **Multi-copy raid loot fix:** Fixed receiving a won item from one copy of a raid drop prematurely closing another copy still being rolled on, extended raid roll tracking to cover full 5-minute 40-player rolls, and automatically cleans up previously mixed-up multi-drop raid entries on reload.

## 2.7.11 (2026-12-29)
- **Raid multi-drop roll fix:** Fixed duplicate and mixed-up roll cards when a raid boss drops multiple copies of the same item at once (such as Tier helms on Onyxia) so every copy tracks its own votes and winner cleanly.
- **Reliable 40-player raid winners:** Opening the Loot Window or finishing a burst of raid rolls now automatically fills in any winners that arrived during heavy raid chat traffic instead of leaving items stuck as unresolved.

## 2.7.10 (2026-12-26)
- **All-Pass duplicate fix:** Fixed an issue where items everyone passed on (including Auto-Pass items) could appear twice in your Loot Window and loot roll history. Existing duplicates from recent runs are cleaned up automatically on reload.

## 2.7.9 (2026-12-23)
- **Raid run history fix:** Fixed raid runs (such as The Barrow Deeps) splitting into multiple entries during the same raid after wipes, corpse runs, breaks, or loading screens—raids now stay grouped cleanly by your raid lockout.

## 2.7.8 (2026-12-23)
- **Dropdown pickers in Manage lists:** Replaced click-to-cycle buttons with scrollable dropdowns—pick any saved dungeon, raid, or World Loot run directly in **Loot roll history** (with date and time for repeat runs), pick **Always Greed**, **Always Pass**, or **Ask every time** directly from any row's **Rule** button, choose **Quick destroy**'s drop mode clearly, and click **Page X / Y** in any list to jump straight to any page.
- **Manager icons & repeat-run timestamps:** Fixed missing icons on Manage list headers and added run times alongside dates for same-day repeat dungeon runs in the Loot Window.
- **Standalone BarVault & RollVault compatibility:** ReadyToWork now automatically stands down its built-in Bar profiles, Spell ranks, or Loot rolls if you also run the standalone **BarVault** or **RollVault** addon, keeping your saved settings untouched.

## 2.7.7 (2026-12-23)
- **Loot Window run separation:** Fixed the drop counter getting stuck at 80 across back-to-back runs of the same dungeon — each run now tracks its own drops cleanly from 0, detects resets even when another player resets the instance, and includes a **Start new run** option in the run menu.
- **Combat menu fix:** Stopped clicking dropdown menus during combat (such as the Loot Window run selector) from triggering Blizzard's "Interface action failed because of an AddOn" block.

## 2.7.6 (2026-12-22)
- **Bar profiles auto-restore:** Silently puts back spells, items, and macros wiped by loading screens, zone changes, spec swaps, or shapeshift glitches without touching your own edits.
- **Combat profile queue:** Clicking a bar profile during combat now queues it to load automatically as soon as combat ends.
- **Gather tooltips:** Added missing WoW Forever herbs, mining veins, fishing pools, and fishing zones (including Demonsage, Marefoil, Heavy Thorium Vein, Amber, wreckage pools, Hyjal, Dalaran, and Zephras Isle).

## 2.7.5 (2026-12-21)
- **Bar profiles:** Automatically restores spells whose older ranks were stripped off your bars after training new ranks on another spec, without ever putting back spells you removed yourself.
- **Action bar sounds fix:** Fixed action-bar pickup sounds triggering when mousing over creatures or NPCs while a spell is waiting to be placed.

## 2.7.4 (2026-12-20)
- **Mailbox hotfix:** Fixed the **Gold only** and **Collect all** mailbox buttons not responding when clicked.

## 2.7.3 (2026-12-19)
- **Bar profiles & Spell ranks:** Fixed shared spells disappearing when swapping profiles or specs after training new ranks, and stopped auto-updates from overwriting untouched bar slots on login, reload, or spec swaps.
- **Loot Window:** Scrolling to the bottom of a long run now keeps a full page visible, auto-rolled items show the winner pop-up as soon as rolls finish, and unpinned windows tuck away faster or right when you click outside.
- **Gather tooltips:** Fixed raid and world boss corpses occasionally showing the wrong profession label.
- **General stability:** Fixed numerous small edge cases across looting, bags, mailbox, quest markers, flight timers, and settings for smoother day-to-day play.

## 2.7.2 (2026-12-18)
- **Smoother Loot Window scrolling:** Rapidly scrolling through long dungeon or raid runs no longer causes short freezes or micro-stutters, and item tooltips update cleanly as you scroll.
- **Smaller, faster saved history:** Older dungeon and raid runs are stored much more compactly and duplicate saved data is cleaned up automatically, keeping reloads fast and memory usage light even with up to 100 saved runs.

## 2.7.1 (2026-12-18)
- **Loot Window deduplication:** Fixed an issue where dungeon and raid drops could appear twice in Live Session and saved runs, while keeping multiple copies of the same item (like Righteous Orbs) cleanly separated.
- **Bar profiles trinkets:** Trinkets and other items now restore reliably when switching specs or loading bar profiles—whether equipped, in your bags, or in your bank—and automatically slot in as soon as they are equipped or pulled out.

## 2.7.0 (2026-12-17)
- **Settings redesign:** Fresh, cleaner layout across every page with color-coded categories, warning highlights on destructive options, tabs on **Loot rolls**, and one-click buttons to open each full manager list.
- **Quick destroy:** Added an **Always show** option so the destroy button stays on screen even when your bags have no junk, ready for drag-and-drop.
- **Loot Window:** Renamed the Loot History Drawer to **Loot Window**, added a live search bar, smooth slide open/close animations on all four screen edges, and automatic tucking after a few seconds unless pinned.
- **Class colors:** Fixed party and raid class colors for two-word character names, saved them into roll history, and used clean neutral colors when a player's class is unknown.
- **More run history:** Choose to keep anywhere from 5 to 100 dungeon and raid runs (default 10), with dates shown for repeat runs.
- **Raid & multi-drop fixes:** Raid Master Looter drops (Rare and above), missed rolls, and World Boss epics now save to history, and multiple drops of the same item in one run (like Righteous Orbs) stay cleanly separated.

## 2.6.0 (2026-12-16)
- **Live party votes on roll cards:** Active roll cards now show who rolled Need, Greed, or Pass in real time, highlight in orange-red when someone rolls Need, and list everyone's choice on hover.
- **Ghost loot notifications:** When the Loot Window is tucked, brief translucent pop-ups show recent results and alert you if someone rolls Need after you already Greeded.
- **Item & roll tooltips:** Hover an item's icon to inspect the item itself, or hover the card to see the roll breakdown.
- **World Loot history:** Open-world party rolls now save in their own 50-roll World Loot list with short zone names (`EPL`, `STV`, `Silithus`, etc.) alongside your dungeon and raid runs.
- **Loot rolls settings cleanup:** Put the Loot Window toggle at the top of the page and grouped its docking options right below it.

## 2.5.1 (2026-12-16)
- **Settings movement fix:** Fixed an issue where opening **Settings > Loot rolls** could block movement keys and jumping until the window closed.

## 2.5.0 (2026-12-16)
- **Dockable Loot Window:** Added an optional collapsible loot history panel that docks to any screen edge, hides roll spam from chat while active, and lets you filter, expand, link, or right-click items to set Auto-Greed or Auto-Pass.
- **Cleaner chat rolls:** Expanded chat rolls now line up into tidy columns with class colors, a gold winner star, a green marker on your own name, and cleaner raid tooltips.
- **Dungeon & raid skinning:** Trained skinners now see required Skinning levels on green, yellow, and gray dungeon and raid corpses.

## 2.4.2 (2026-12-15)
- **Compact chat rolls:** Collapses group loot roll spam into a single line showing the winner's roll vs. yours, with a click-to-expand breakdown and hover preview.
- **Gather tooltips:** Synced herb, ore, chest, and corpse difficulty colors with WoW Forever, added starter nodes, and fixed dungeon and raid corpse tooltips.
- **Flight path shorthand:** Shortened all WoW Forever flight names (like `Ironforge` instead of `Ironforge, Dun Morogh`) in party ETAs and timer bars.

## 2.4.1 (2026-12-15)
- **High-level & boss skinning:** Added exact Skinning skill requirements for level 61 (305), level 62 / The Beast (310), and level 63 / Raid Boss (315) corpses, without false tags on unskinnable mobs.

## 2.4.0 (2026-12-14)
- **Searchable Manager windows:** Added searchable, paginated popup lists across Auto-sell, Quick destroy, Spell ranks, Loot rolls, Bar profiles, Auto-open, Minimap buttons, Mailbox, Character copy, Flight routes, and What's new — with mouse-wheel paging and quick keyboard/mouse shortcuts.
- **Smarter Undo:** Toggling an option back cancels out cleanly, resizing a frame with the scroll wheel counts as one Undo step, and right-clicking Undo lets you revert any specific change.
- **Instant drop-to-sell & Alt-click:** Dropping or Alt-clicking a saleable white or green item while at a vendor remembers it and sells your stacks right away.
- **Profession respec fix:** Respeccing now properly detects learned professions like Cooking, Fishing, and First Aid when restoring your action bars.
- **Unrestricted loot rolls:** Need, Greed, and Pass buttons are always clickable — ReadyToWork never blocks or grays out rolls.
- **Adjacent quest givers & fishing fixes:** Fixed stalling when clicking directly between two nearby quest givers, and made Auto-open faster and safe while fishing so loot windows never get stuck.

## 2.3.0 (2026-12-10)
- **Modern Loot rolls anywhere:** Moved Loot rolls to **Bags & Vendors**, enabled it in dungeons, raids, and open world, added a modern dark card look with an instant High-Contrast toggle, and added an accidental-click delay.
- **BoP auto-confirm & Auto-rules:** Automatically confirms Bind on Pickup roll popups and lets you save per-character Auto-Greed or Auto-Pass rules for repeat items.
- **Fast loot & Auto-open:** Kept the loot window open when bags fill up mid-loot and stood down cleanly under Master Looter.
- **Fishing pool targets:** Shows the guaranteed-catch skill level on fishing pools when your skill is still below it, plus new Forever zones.

## 2.2.0 (2026-12-06)
- **Wider Settings layout:** Upgraded Settings to a 2-column dashboard with a compact 1-column view when narrowed.
- **Loot rolls history:** Added 10-dungeon roll history and smaller resizable roll cards.
- **Auto-sell green items:** Renamed to **Auto-sell & auto-repair** and added opt-in selling for chosen green items.
- **Quest markers & fishing:** Streamlined quest icons to Sword, Target, Bag, and Chest, and added missing Classic/Forever fishing pools.

## 2.1.0 (2026-12-05)
- **New module — Loot rolls:** Movable, high-contrast dungeon loot roll cards with queue numbers, keybinds, live preview, and roll history.
- **Form & stance bars:** Spell ranks now places newly learned Druid form, Warrior stance, Rogue Stealth, and Shadowform spells onto their own bars.
- **Quest & Gather improvements:** Hide completed quest objectives on dungeon markers, show Gather tooltips only when your skill is too low by default, and fixed gray-quest handling.

## 2.0.0 (2026-12-02)
- **New module — Train all:** Adds a button to class and profession trainers to train every affordable spell or recipe in one click with a cost preview.
- **Bar profiles overhaul:** Eliminated spec-swap freezes, saved edits smoothly without nagging popups, added respec profile support, and added Equipment Manager set support.
- **Settings & Move frames polish:** Streamlined the Settings window, added a **Move frames** button with hover previews, quieted update notices, and added a Settings button right on the minimap fan.
- **Quest rewards & Gather Auto mode:** Highlighted the highest-value quest reward, split shared party quest auto-accept, and defaulted Gather tooltips to only show your trained professions.

## 1.59.2 (2026-11-30)
- **Dual quest markers:** Mobs needed for both kill and loot quests now show both icons side-by-side with difficulty-colored counts.
- **Soulbound quest items:** Auto-accepts newly looted soulbound quest starters while leaving tradeable items untouched.
- **Smoother resizing:** Frames now resize cleanly from their center and can be resized anytime with Alt + Mouse Wheel.
- **Flight & Mailbox fixes:** Added Moonglade Druid gossip flights, cleaner early-stop handling, and fixed mailbox gold totals.

## 1.59.1 (2026-11-28)
- **Keep lower-rank spells:** Automatically leaves lower-rank spells on your bars when a higher rank is also placed, plus a list to pin exact spell ranks per character.

## 1.59.0 (2026-11-28)
- **New module — Fast loot:** Loots all unlocked items instantly without the loot window flashing, while safely showing the window for BoP prompts, locked loot, or full bags.
- **New module — Mailbox:** Adds **Gold only** and **Collect all** buttons to the Inbox plus an **Alts & recent** dropdown on Send Mail — never deletes mail or touches CoD letters.
- **Per-character settings:** Lists for Auto-sell, Quick destroy, Auto-open, Spell ranks, and Talk & quests are now saved per character, with a **Copy from character** option.
- **Quieter intro:** The full Introduction now only opens on a brand-new install, with release notes tucked under **Settings > What's new**.

## 1.58.0 (2026-11-27)
- **One-click Sell items:** Clicking **Sell items** at a vendor now sells every eligible item in one click instead of stopping after one stack.
- **Quest count badges:** Added remaining kill/loot numbers directly onto quest markers.
- **New flight times:** Added Mount Hyjal and Riverglades flight route estimates.

## 1.57.3 (2026-11-26)
- **Intro window fix:** Fixed the "Don't show automatically on future updates" checkbox and added a close button.

## 1.57.2 (2026-11-26)
- **Cleaner fan tooltips:** Main button tooltips now hide when a fan opens and stay clear of screen edges.

## 1.57.1 (2026-11-25)
- **Custom Orc Peon icon:** Added a custom minimap icon, clearer nested settings toggles, a Bar profiles chat toggle, and a dedicated ReadyToWork keybindings section.

## 1.57.0 (2026-11-25)
- **Quieter login & updates:** Stopped login chat spam from Bar profiles and added automatic release tracking.

## 1.56.0 (2026-11-25)
- **Better combat support:** Gather tooltips, Unlock mode, and the minimap button keep working smoothly during fights.
- **Bar profiles sync:** Edits made while casting or right after logging in now save reliably without getting dropped.

## 1.55.0
- **Cleanup:** Removed the old Rares helper.

## 1.54.0
- **Auto-open bag bar:** Pauses cleanly when bags are full and docks an **Open all** button on your bags to resume in one click.

## 1.53.1 (2026-11-22)
- **Readable Talk buttons:** Moved Talk button tooltips beside the bar so they never cover the buttons.

## 1.53.0 (2026-11-22)
- **New module — Talk & quests:** Added independent **Skip talk**, **Accept**, and **Turn in** toggles with a bar on NPC dialogs and keybindings.

## 1.52.0 (2026-11-22)
- **New module — Gather tooltips:** Added required skill levels to tooltips for herbs, ore, locked chests, fishing pools, and skinnable corpses.

## 1.51.0 (2026-11-22)
- **Vendors overhaul:** Added auto-repair (including guild funds), a sell preview tooltip, and one-click buyback for items sold by ReadyToWork.

## 1.50.0 (2026-11-22)
- **Single minimap button & Settings:** Combined the minimap fan and settings into one minimap button and added the Settings window, Unlock mode, and Introduction.

## 1.40.0 (2026-11-22)
- **Undo & reset:** Added 50-step Undo across settings and frame moves, plus `/rtw reset <name>`.

## 1.30.0 (2026-11-22)
- **Reliability pass:** Improved Bar profiles, Spell ranks, Quest markers, Quick destroy, Auto-sell, and Minimap fan stability.
