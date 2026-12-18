-- ReadyToWork's introduction, changelog, and new-module chat notice:
--   * Fresh install: opens the full Introduction once so new users can see and toggle every helper.
--   * New module (`newModule = true` in CHANGELOG): prints one short chat line once per version with a
--     clickable [What's New] hyperlink opening Settings > What's new (no popup windows for updates).
--   * All other updates: stay quiet; Settings > What's new (/rtw updates) always keeps release notes handy.

local _, Helper = ...
local W = Helper.Widgets

local SHOW_DELAY = 3          -- seconds after login, once the login chat has settled
local WIDTH, LINE_HEIGHT = 790, 28
local WHATS_NEW_LINK_TYPE = "addon:ReadyToWork:updates"
local WHATS_NEW_LINK = "|cff33d996|H" .. WHATS_NEW_LINK_TYPE .. "|h[What's New]|h|r"

local CHANGELOG = {
  {
    version = "2.7.0",
    newModule = false,
    notes = {
      "Settings Window Overhaul across all 15 pages: redesigned Settings with category-tinted sidebar & page headers (Bags & Vendors = Gold, Action bars = Violet, World = Emerald, Interface = Sky), unboxed open left-gutter sections with compact subtitles and horizontal segmented pills, amber/coral Caution cues on destructive or high-impact options, sub-tabs on Loot rolls (Roll Cards & Safety | Loot Window & Chat), and zero-redundancy List Hubs that jump directly to the exact pre-filtered Manager tab with 1 click.",
      "Quick destroy — 3rd 'Always show' mode: keep the Quick destroy button pinned on screen even with 0 junk (dimmed drop icon ready for instant drag-and-drop, hides at vendors, zero idle CPU) via Settings > Quick destroy > Show when > Always show or /rtw destroy pinned.",
      "Loot Window — Live Search Bar, Unpinned Auto-Tuck, 4-Edge Slide Animation & Rename: renamed the dockable Loot History Drawer to Loot Window across Settings, menus, tooltips, and slash commands (/rtw rolls window ...; /rtw rolls drawer ... still works as an alias), added an instant live Search bar inside the Loot Window (Escape or X clears search and returns keyboard focus immediately), added unpinned 4-second auto-tuck (pauses on hover, search focus, open menus, drag/unlock, or Pin), and added smooth 4-edge slide open/closed animations (zero idle OnUpdate).",
      "Loot rolls — Forever 1.60.1 Class Colors & Persistence: fixed party & raid class colors for Forever's two-word character names (combining surname tuples alongside UnitClassBase, GetRaidRosterInfo, and C_LootHistory), saved class info into roll history across reloads, and switched unknown-class fallback tints to neutral slate/silver so missing classes never mimic another WoW class.",
      "Loot rolls — Configurable Saved Run History (5-100 runs, default 10): choose how many dungeon & raid runs to keep under Settings > Loot rolls > Loot Window & Chat > Saved runs to keep (or /rtw rolls history <5-100>). Lowering the cap trims older runs only as new runs are recorded so nudging the slider never deletes saved history; the Loot Window Run Switcher scrolls cleanly and disambiguates repeat dungeons with dates.",
      "Loot rolls — Raid Master Looter & Missed-Roll History: raids using Master Looter (as well as Group Loot drops while dead or out of range, encounter-history drops, and outdoor World Boss Epics in a raid) now record Rare/Epic/Legendary loot into your saved run history, Live Session, Loot Window, Ghost Peek Toasts, and Browse history — without suppressing native raid loot chat or double-recording normal Group Loot wins.",
      "Loot rolls — Multiple Identical-Item Drop Fix (e.g. multiple Righteous Orbs in one run): fixed roll-history cross-contamination, duplicate display-cache/expansion keys, shared lootHistoryID reuse, encounter-replay overwrites, /reload rollID resets, and Ghost Toast collisions when multiple copies of the same item drop in the same run.",
    },
  },
  {
    version = "2.6.0",
    newModule = false,
    notes = {
      "Loot rolls — Live Party Vote Pills on Roll Cards, Ghost Peek Toasts & Smart Need Alerts: every active roll card now displays sleek, zero-jump live party vote pills aligned directly above Need, Greed, and Pass with class-colored player names, instant hover tooltips listing everyone's choice plus how many teammates are still rolling, and an unmistakable orange-red Need highlight on the card whenever someone clicks Need. Hovering the item icon on any Loot History Drawer card or Ghost Peek Toast displays the pure native WoW item tooltip (stats, slot, armor, sell price, Shift-compare), while hovering the rest of the card shows the compact columnar roll breakdown. When the Loot History Drawer is tucked and a roll finishes, compact translucent Ghost Peek Toasts (up to 3 stacked) peek beside your handle and fade smoothly after 5 seconds (0 idle OnUpdate); if another player clicks Need after your roll card already closed (e.g. you already Greeded or Auto-Greeded), a 7-second orange-red NEED Ghost Toast alerts you immediately (never duplicating while the roll card is still open). Hover pauses fade; Left-click opens the drawer straight to that drop; Shift-click links; Right-click sets Auto-Greed/Pass; Middle-click dismisses. Choose Ghost toast (default), Full drawer, or Badge only in Settings or right-click the handle, or click Preview toast (/rtw rolls drawer toast).",
      "Loot rolls — Persisted World Loot (last 50 rolls, colloquial zone shorthand) & context-aware Live Session: open-world party rolls now persist in their own 50-roll World Loot bucket with short colloquial zone tags (EPL, WPL, STV, Silithus, Steppes, SoS, BRM, etc.) without evicting your 10 dungeon/raid runs. Outside a dungeon, Live Session now shows World Loot instead of your last completed dungeon run, switches automatically when you zone in/out, and World Loot is directly selectable in the Run Switcher and Browse history.",
      "Settings > Loot rolls layout polish: moved the History drawer toggle to the top-right strip beside a compact, properly centered Manage auto-rules button (with Undo), placed the drawer docking & notification options into a dedicated Loot history drawer card directly above Dungeon & raid history that only appears when the drawer is enabled, and shortened width presets to 1 col (360) / 2 cols (420) / 3 cols (540) so labels never truncate.",
    },
  },
  {
    version = "2.5.1",
    newModule = false,
    notes = {
      "Hotfix — Settings keyboard lockout: fixed an issue on the Settings > Loot rolls page where idle keybind tiles implicitly enabled keyboard capture (swallowing WASD, Space, and hotkeys while Settings was open), and hardened Settings search clear/hide focus handling so keyboard control always returns to the game immediately.",
    },
  },
  {
    version = "2.5.0",
    newModule = false,
    notes = {
      "Loot rolls — Opt-in 4-Edge Dockable Auto-Columnar Loot History Drawer: enable under Settings > Loot rolls (off by default, zero idle overhead) for a fixed-pixel, zero-jump rail or header bar docked to Left, Right, Top, or Bottom. Right-click its handle/bar to flip sides, switch expand direction, toggle Auto-expand on loot or Pin open, or pick width/column density (360px 1-col / 420px 2-col / 540px 3-col). Includes a Live + 10-run switcher, 5 live-count filter pills (All, Won, Need, Greed, Pass), whole-card Left-click Auto-Columnar roll breakdowns, Shift+click chat linking, columnar hover tooltips, and Right-click card Auto-Greed/Pass quickdrop rules. Automatically silences loot rolls from chat while enabled and restores compact chat rolls when turned off (/rtw rolls drawer [on|off|toggle|left|right|top|bottom|flip|auto|pin|width|reset|test]).",
      "Loot rolls — Auto-Columnar chat & hover overhaul: upgrades in-place expanded chat rolls to pixel-aligned 1-3 columns adapting to chat frame width, adds event-driven class coloring with 4-shade same-class tint shifts, summarizes > 6 passers cleanly, displays the native gold winner star plus a subtle emerald self dot next to You (yielding to the gold star when you win), fixes 5-man hover Pass alignment (Player Name left, Pass right) with no duplicate winner subtitle, and adds paired 2-column columnar raid hover tooltips for 20/40-man raids.",
      "Gather tooltips — Non-red dungeon & raid corpse skinning: uses Forever 1.60.1's live SetUnitCursorTexture cursor probe alongside ErrorLine (41) and instance disambiguation so trained skinners see required skill levels on green, yellow, and gray dungeon & raid corpses even when Blizzard's secret tooltip text hides the skill line.",
    },
  },
  {
    version = "2.4.2",
    newModule = false,
    notes = {
      "Loot rolls — Compact expandable chat rolls: collapses multi-line group loot roll spam into 1 summary line (winner's roll vs. yours) with an in-place [+ N rolls] / [- Hide] toggle and hover tooltip preview (All passed and solo wins stay clean with no expand link), preserving timestamps, scrollback, and native Loot color, with tab scope (General vs. All) and optional duplicate post-win loot line hiding (/rtw rolls compact [on|off|test]).",
      "Gather tooltips — Blizzard color sync & dungeon/raid corpse fixes: syncs herb, ore, locked chest, and corpse skill bands with Blizzard's live difficulty colors across Forever's extended yellow/green windows, fixes 5-band non-red skinning, detects secret-text dungeon & raid corpse gather lines (ErrorLine 41, e.g. Dire Maul & Onyxia) while accurately distinguishing Skinning from Mining/Herbalism/Engineering and hiding unlearned/irrelevant professions cleanly, plus Forever starter nodes (Stunted Silverleaf, Wilted Peacebloom, Poor Copper Vein) and profession-equipment updates.",
      "Flight timer — Colloquial flight path shorthand: formats all 69 WoW Forever flight paths into natural player shorthand (e.g. Ironforge instead of Ironforge, Dun Morogh, keeping zone names only where duplicate or multi-hub routes need disambiguation) across party ETA messages, timer bar titles, and route labels.",
    },
  },
  {
    version = "2.4.1",
    newModule = false,
    notes = {
      "Gather tooltips — Level 61+ & Raid Boss skinning: resolves required Skinning skill on level 61 (305), level 62 / The Beast (310), and level 63 / '??' Raid Boss (315) corpses (plus below-cap '??' minimum estimates), hooks Corpse/world-cursor tooltips and color-escaped lines, supports secret-text dungeon/raid corpse gather lines safely without false positives on unskinnable mobs, adds Forever Skinning level bands to Browse gather data (/rtw diag skinning), and adds /rtw gather probe.",
    },
  },
  {
    version = "2.4.0",
    newModule = false,
    notes = {
      "Searchable, paginated Manager windows across 12 screens: unified O(1) pooled FULLSCREEN_DIALOG managers (live search, filter pills, mouse-wheel & Shift+wheel paging, Right-click / Alt+click row actions, Shift/Ctrl-click chat linking, two-stage Escape, 2-click Clear, and zero idle CPU) for Auto-vendor items & Vendor log, Quick destroy, Spell ranks, Loot roll history, Bar profiles, Auto-open containers, Minimap buttons, Mailbox recipients, Character copy & cleanup, Flight routes, What's new, and Diagnostics (/rtw diag), plus 5-item 'Showing 5 of N' inline Settings previews.",
      "Smart Undo & wheel-zoom coalescing: toggling a setting back (or adding and removing an item) cancels cleanly to 0 Undo steps, wheel-resizing any HUD frame or Loot Roll Preview slider collapses 30+ scroll ticks into a single before-and-after Undo step with zero pixel drift, slider value pills support mouse-wheel stepping & Right-click default reset, and Right-clicking Undo opens a history menu to undo any individual change out of order.",
      "Auto-sell drop-to-sell & conflict-free Bag Alt-click: dropping, adding, or Alt-clicking a saleable white or green item while at a vendor remembers it and sells all stacks immediately (with 1-click Buy back sale) while honoring Forever's ExcludeJunkSell bag flags; Bag Alt-click works across Vendors, Item Managers, and Settings pages while yielding cleanly at the Auction House and outside vendors.",
      "Professions respec, Loot rolls, Talk & Fishing Auto-open: discovers Forever primary and secondary profession spells (Cooking, Fishing, First Aid, Herbalism, Skinning) via GetProfessions() so respecs never report learned professions as missing; Need/Greed/Pass roll buttons are never blocked or disabled by ReadyToWork; fixed clicking between adjacent quest-giver NPCs; made Auto-open 3-4x faster and cast/channel-safe while fishing (auto-resuming after casts without stuck loot windows); and resolved 50 Forever 1.60.1 secret-value, combat-taint, and UI layout edge cases.",
    },
  },
  {
    version = "2.3.0",
    newModule = false,
    notes = {
      "Loot rolls overhaul: moved to Bags & Vendors (per-character, off by default), now works anywhere (dungeons, raids, open world) with a modern Obsidian skin, centered Need | Greed | Pass buttons with clear dividers, 0.6s accidental-click guard, live in-card High-Contrast (Accessibility) toggle, and 10-run dungeon & raid history.",
      "BoP auto-confirm & Auto-Greed/Pass rules: automatically accepts Blizzard's Bind on Pickup roll confirmation popups, plus per-character Auto-Greed/Pass item rules via Shift/Alt-click on a card's Auto pill, right-clicking Roll history, or the new searchable, paginated Manage auto-rules window in the top stats strip (with + From bags / + From history pickers and Undo).",
      "Fast loot & Auto-open: shared LootWindow coordinator stops Forever's fade-out animation from closing the loot window when your bags are full, adds pre-loot bag-capacity planning and Master Looter stand-down, and fixes Auto-open window visibility and error handling.",
      "Gather tooltips: shows a compact sure-catch target (e.g. 'Sure catch at 75 · you 1') on fishable pools below sure-catch in default mode, plus secret-safe AllTypes hooking, live skill/temp-bonus fallback, and Forever zones (Riverglades, Fresh Wreckage, Mount Hyjal).",
    },
  },
  {
    version = "2.2.0",
    newModule = false,
    notes = {
      "Settings UI: wider 2-column dashboard (1034x700 default with narrow 1-column fallback), removed the redundant disabled-page banner, wrapped card action rows, and preserved Revert visit when returning from Preview rolls or Move frames.",
      "Loot rolls: smoothly scaling compact cards (24-96px, default 48px), collapsible 10-dungeon roll history (newest to oldest, empty visits skipped), fixed resizing in preview while disabled, and fixed overlapping preview-bar and keybind-footer text.",
      "Auto-sell & auto-repair: renamed from Sell & repair and added opt-in support for saleable green (Uncommon) items via drag-and-drop or Choose from bags.",
      "Quest markers & Gather tooltips: streamlined Quest markers to 4 crisp icons (Sword, Target, Bag, Chest) in 2x2 grids, added Greater Sagefish School / Stonescale Eel Swarm / Dalaran (130) fishing data, plus parent-map and 1-line world-object tooltip fallbacks.",
    },
  },
  {
    version = "2.1.0",
    newModule = true,
    moduleName = "Loot rolls",
    notes = {
      "New module — Loot rolls (Accessibility): off by default, 5-man dungeons only — oversized Need/Greed/Pass buttons with separated Pass, #1 queue numbering & queued keybinds (in Settings or Keybindings > ReadyToWork), live Preview sliders, Blizzard BoP popup compatibility, and per-dungeon roll history.",
      "Spell ranks: routes newly learned Druid form, Warrior stance, Rogue Stealth, and Priest Shadowform spells onto their own form/stance bar (keeping caster spells on Page 1 when trained shifted, with secondary-bar fallback).",
      "Quest markers, Gather tooltips & Talk: secret-preserving dungeon quest markers hiding finished objectives, Gather tooltips red-only by default (with Show all skill levels toggle), and gray-quest acceptance/turn-in fixes preserving manual clicks.",
    },
  },
  {
    version = "2.0.0",
    newModule = true,
    moduleName = "Train all",
    notes = {
      "New module — Train all: adds a docked bar on class & profession trainers to train every affordable spell or recipe in one click with a hover preview tooltip.",
      "Bar profiles overhaul: eliminated spec-swap and profile-load freezes with frame-paced loading and cached lookups; removed false auto-update pauses/review popups; added respec auto-fork & Respec card, deferred talent-spell auto-restore, Forever Apply Changes rescan, and Equipment Manager set support.",
      "Obsidian UI 2.0 & Move frames: retired the legacy Quick Menu, streamlined Settings (collapsed secondary cards, General settings under Home, master Mute routine chat reports, one-line chat notices for new modules), redesigned Intro footer, connected Settings pill on the minimap fan, and added a centered Move frames button with live hover preview and clean single-box outlines.",
      "Talk & quests, Gather tooltips & Mailbox: added highest vendor-price quest reward badges, split NPC vs. shared party quest auto-accept, added Gather tooltips Auto (trained skills) mode, listed individual recent mail recipients for removal, fixed rounded drop shadows on floating frames, and auto-dismissed Settings previews on close.",
    },
  },
  {
    version = "1.59.2",
    newModule = false,
    notes = {
      "Quest markers now show kill and loot icons side-by-side when a mob needs both, with count badges matching Forever's creature difficulty colors.",
      "Talk & quests adds 'Auto-accept soulbound quest items' (on by default) for newly looted soulbound drops while skipping tradeable quest items like Craftsman's Writs.",
      "Frame resizing now stays centered while scrolling, scales Quick destroy and Bar profiles fans with their buttons, and works anytime via Alt + Mouse Wheel.",
      "Mailbox gold totals wait cleanly for slot shifts, Flight timer tracks Moonglade Druid/gossip flights and Request Stop, Bar profiles auto-update defaults on, and the minimap orb defaults to top-left.",
    },
  },
  {
    version = "1.59.1",
    newModule = false,
    notes = {
      "Spell ranks & Bar profiles now preserve lower-rank spells automatically whenever a higher rank of the same spell is also on your bars (toggleable via 'Keep lower ranks when higher rank is on bars').",
      "Added a per-character 'Kept lower-rank spells' drop zone and spellbook picker under Settings > Spell ranks (/rtw spells keep) to pin exact ranks even when no max-rank copy is on your bars.",
    },
  },
  {
    version = "1.59.0",
    newModule = true,
    moduleName = "Fast loot & Mailbox",
    notes = {
      "New module — Fast loot: collects all unlocked loot slots at once without the loot-window delay or flash (automatically showing the window for BoP prompts, locked slots, or full bags).",
      "New module — Mailbox: collects all gold even when your bags are full, collects attachments while respecting a free-bag-slot reserve, adds an Alts & Recent recipient menu to Send Mail, and never deletes letters or touches CoD/GM mail.",
      "Per-character settings for Sell & repair, Quick destroy, Auto-open, Spell ranks, and Talk & quests (existing characters keep their lists automatically; brand-new alts start clean).",
      "Copy settings or item lists between characters anytime from General > Character settings, a page's ... menu, or /rtw copy.",
      "Quick destroy now respects your free bag slots threshold even when manually included items are in your bags.",
      "Intro now only opens automatically for brand-new installs; recent release notes live under Settings > What's new (/rtw updates).",
    },
  },
  {
    version = "1.58.0",
    newModule = false,
    notes = {
      "Sell items (#) at vendors now sells all eligible grays and opted-in white items in one click.",
      "Quest markers now display a high-contrast remaining kill/loot count badge on nameplates, hover markers, and previews.",
      "Flight timer adds Mount Hyjal (Summit of Eternity, Tainted Foothills) and Riverglades (Farholde Keep, Rog'mar) estimates and clarifies untimed route tooltips.",
    },
  },
  {
    version = "1.57.3",
    newModule = false,
    notes = {
      "Fixed the Intro window's 'Don't show automatically on future updates' checkbox so it visually checks and saves reliably, and added a top-right close button.",
    },
  },
  {
    version = "1.57.2",
    newModule = false,
    notes = {
      "Bar profiles and Quick destroy swap buttons now dismiss their tooltip when the fan opens and anchor tooltips away from screen edges and fan tiles.",
    },
  },
  {
    version = "1.57.1",
    newModule = false,
    notes = {
      "Custom Orc Peon icon, indented parent/child switches, Bar profiles chat toggle (off by default), and a dedicated ReadyToWork keybindings category.",
    },
  },
  {
    version = "1.57.0",
    newModule = false,
    notes = {
      "Version-aware release tracking (keeping existing settings intact), quieter bar auto-update on login, and CurseForge release packaging.",
    },
  },
}

local frame, listBox, listTop, listHeight
local linkRegistered = false

local function FindRelease(version)
  if type(version) ~= "string" then return nil end
  for _, entry in ipairs(CHANGELOG) do
    if entry.version == version then return entry end
  end
end

local function IsNewModuleUpdate(version)
  local entry = FindRelease(version)
  return entry ~= nil and entry.newModule == true
end

local function ParseVersion(version)
  if type(version) ~= "string" then return nil end
  local major, minor, patch = version:match("^(%d+)%.(%d+)%.?(%d*)")
  if not major then return nil end
  return tonumber(major), tonumber(minor), tonumber(patch) or 0
end

local function IsNewer(current, seen)
  if type(current) ~= "string" or current == "" then return false end
  if type(seen) ~= "string" or seen == "" then return true end
  if current == seen then return false end
  local cmaj, cmin, cpat = ParseVersion(current)
  local smaj, smin, spat = ParseVersion(seen)
  if cmaj and smaj then
    if cmaj ~= smaj then return cmaj > smaj end
    if cmin ~= smin then return cmin > smin end
    return cpat > spat
  end
  return true
end

local function FindNewModuleRelease(currentVersion, prevVersion)
  local best
  for _, entry in ipairs(CHANGELOG) do
    if entry.newModule == true and type(entry.version) == "string"
        and not IsNewer(entry.version, currentVersion)
        and (type(prevVersion) ~= "string" or prevVersion == "" or IsNewer(entry.version, prevVersion)) then
      if not best or IsNewer(entry.version, best.version) then
        best = entry
      end
    end
  end
  return best
end

local function FormatModuleNotice(version, entry)
  if entry and type(entry.moduleName) == "string" and entry.moduleName ~= "" then
    return ("v%s - new module %s - %s"):format(version, entry.moduleName, WHATS_NEW_LINK)
  end
  return ("v%s - new module added - %s"):format(version, WHATS_NEW_LINK)
end

local function HasUnread()
  local intro = Helper.db and Helper.db.intro
  return type(intro) == "table" and IsNewer(Helper.version, intro.seenVersion)
end

local function MarkSeen()
  local intro = Helper.db and Helper.db.intro
  if type(intro) == "table" then
    intro.seenVersion = Helper.version
    intro.show = false
  end
end

local function ShouldAutoShow()
  local intro = Helper.db and Helper.db.intro
  if type(intro) == "table" and intro.show == true then
    return "intro"
  end
  return false
end

local function AnnounceIfNewModule()
  local intro = Helper.db and Helper.db.intro
  if type(intro) ~= "table" or type(Helper.version) ~= "string" or Helper.version == "" then
    return false
  end
  if intro.show == true then
    intro.announcedVersion = Helper.version
    return false
  end
  local prevAnnounced = intro.announcedVersion or intro.seenVersion
  if IsNewer(Helper.version, prevAnnounced) then
    intro.announcedVersion = Helper.version
    local release = FindNewModuleRelease(Helper.version, prevAnnounced)
    if release then
      Helper.Print(FormatModuleNotice(Helper.version, release))
      return true
    end
  end
  return false
end

Helper.Intro = {
  IsNewer = IsNewer,
  ShouldAutoShow = ShouldAutoShow,
  IsNewModuleUpdate = IsNewModuleUpdate,
  IsMajorUpdate = IsNewModuleUpdate,
  HasUnread = HasUnread,
  MarkSeen = MarkSeen,
  FindRelease = FindRelease,
  FindNewModuleRelease = FindNewModuleRelease,
  AnnounceIfNewModule = AnnounceIfNewModule,
  WhatsNewLink = WHATS_NEW_LINK,
  Changelog = CHANGELOG,
}

local function Helpers()
  local list = {}
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.section and spec.defaults and spec.defaults.enabled ~= nil then list[#list + 1] = spec end
  end
  return list
end

local function SyncRow(row)
  local key = row.spec.key
  local db = Helper.db[key]
  local on = db ~= nil and db.enabled == true and not (key == "minimapFan" and Helper.fanStandsDown)
  row.setSwitch(on)
  row.icon:SetAlpha(on and 1 or .52)
  row.name:SetAlpha(on and 1 or .52)
  row.text:SetAlpha(on and 1 or .52)
end

local function Layout(opts)
  if not frame then return end
  local updated = type(opts) == "table" and opts.updated == true
  local from = type(opts) == "table" and opts.from or nil
  frame.Title:SetText("ReadyToWork" .. (Helper.version and (" v" .. Helper.version) or ""))
  if updated then
    if type(from) == "string" and from ~= "" then
      frame.Subtitle:SetText(("Updated from v%s — your settings were kept. Toggle any helper below, or open Settings for details."):format(from))
    else
      frame.Subtitle:SetText("Updated — your settings were kept. Toggle any helper below, or open Settings for details.")
    end
  else
    frame.Subtitle:SetText("Toggle any helper right here, or open Settings for details.")
  end

  local release = updated and Helper.version and FindRelease(Helper.version)
  local note = release and release.notes and release.notes[1] or nil
  local bottomAnchor = listBox
  local whatsNewH = 0
  if note then
    frame.WhatsNew:SetHeight(0)
    frame.WhatsNew:SetText("What's new: " .. note)
    frame.WhatsNew:Show()
    local textH = math.max(18, math.ceil(tonumber(frame.WhatsNew.GetStringHeight and frame.WhatsNew:GetStringHeight()) or 18))
    frame.WhatsNew:SetHeight(textH)
    whatsNewH = textH + 8
    bottomAnchor = frame.WhatsNew
  else
    frame.WhatsNew:Hide()
  end

  frame.Footer:ClearAllPoints()
  frame.Footer:SetPoint("TOPLEFT", bottomAnchor, "BOTTOMLEFT", 0, -10)
  frame.Footer:SetHeight(0)
  local footerH = math.max(18, math.ceil(tonumber(frame.Footer.GetStringHeight and frame.Footer:GetStringHeight()) or 18))
  frame.Footer:SetHeight(footerH)
  local height = listTop + listHeight + whatsNewH + footerH + 74
  frame:SetSize(WIDTH, height)
  local sw = UIParent and UIParent.GetWidth and UIParent:GetWidth() or 0
  local sh = UIParent and UIParent.GetHeight and UIParent:GetHeight() or 0
  if sw > 0 and sh > 0 then
    frame:SetScale(math.max(.5, math.min(1, (sw - 24) / WIDTH, (sh - 24) / height)))
  end
end

local function SyncAll()
  if frame then
    for _, row in ipairs(frame.Lines) do
      SyncRow(row)
    end
  end
end

local function ToggleHelper(spec)
  if not spec then return end
  local key = spec.key
  local db = Helper.db[key]
  if not db then return end
  local command = spec.command and Helper.commands[spec.command]
  local function applyToggle()
    local oldOutput = Helper.EditorOutput
    Helper.EditorOutput = function() end
    local ok, err = pcall(function()
      if key == "minimapFan" and Helper.fanStandsDown then
        if command then command("on") end
        return
      end
      local nextOn = db.enabled ~= true
      if command then
        command(nextOn and "on" or "off")
      else
        db.enabled = nextOn
        if spec.apply then spec.apply({ enabled = true }, db, nil) end
      end
    end)
    Helper.EditorOutput = oldOutput
    if not ok then error(err, 0) end
  end
  local nextOn = db.enabled ~= true
  if Helper.Store and Helper.Store.Edit then
    Helper.Store.Edit(key, spec.title .. (nextOn and " on" or " off"), applyToggle)
  else
    applyToggle()
  end
  SyncAll()
end

local function MakeCloseX(parent, onHide)
  local closeX = W.Button(parent, "", "ghost")
  closeX:SetSize(28, 28); closeX:SetPoint("TOPRIGHT", -14, -16)
  closeX.glyph = W.Glyph(closeX, "icon_close.png", 12, W.colors.dim)
  closeX.glyph:SetPoint("CENTER")
  closeX:SetScript("OnEnter", function(self) W.SetColor(self.glyph, unpack(W.colors.text)) end)
  closeX:SetScript("OnLeave", function(self) W.SetColor(self.glyph, unpack(W.colors.dim)) end)
  closeX:SetScript("OnClick", onHide)
  return closeX
end

local function Build()
  local helpers = Helpers()
  listTop = 76
  local rowW = WIDTH - 52
  local textW = rowW - 184
  frame = CreateFrame("Frame", "ReadyToWorkIntro", UIParent)
  frame:SetSize(WIDTH, 400)
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  Helper.MakeMovable(frame, "intro", false, "CENTER", "CENTER", 0, 60)
  W.Shadow(frame, 18, .55)
  W.Surface(frame, "lg", W.colors.window, W.colors.borderStrong, "BACKGROUND", -2)

  local badge = W.IconBadge(frame, W.MEDIA .. "icon_rtw.png", 24, 36)
  badge:SetPoint("TOPLEFT", 18, -16)
  frame.Title = W.Font(frame, "title")
  frame.Title:SetPoint("TOPLEFT", badge, "TOPRIGHT", 12, -1)
  frame.Title:SetText("ReadyToWork")
  frame.Subtitle = W.Font(frame, "dim")
  frame.Subtitle:SetPoint("TOPLEFT", frame.Title, "BOTTOMLEFT", 0, -4)
  frame.Subtitle:SetWidth(WIDTH - 120)
  frame.Subtitle:SetText("Toggle any helper right here, or open Settings for details.")
  W.Rule(frame, "TOPLEFT", 18, -64, WIDTH - 36)
  frame.CloseX = MakeCloseX(frame, function() frame:Hide() end)

  listBox = CreateFrame("Frame", nil, frame)
  listBox:SetPoint("TOPLEFT", 18, -listTop)
  listBox:SetSize(WIDTH - 36, 100)
  W.Surface(listBox, "md", W.colors.card, W.colors.border)

  frame.Lines = {}
  local yOffset = 6
  for index, spec in ipairs(helpers) do
    local row = CreateFrame("Button", nil, listBox)
    row:SetPoint("TOPLEFT", 8, -yOffset)
    W.Highlight(row, "md")
    row.setSwitch, row.rail, row.knob = W.Switch(row); row.rail:SetPoint("LEFT", 6, 0)
    row.icon = W.Icon(row, "Interface\\Icons\\" .. spec.icon, 16); row.icon:SetPoint("LEFT", 48, 0)
    row.name = W.Font(row, "small"); row.name:SetPoint("LEFT", 70, 0); row.name:SetWidth(98); row.name:SetText(spec.title)
    row.name:SetTextColor(unpack(W.colors.text))
    row.text = W.Font(row, "dim"); row.text:SetPoint("LEFT", 174, 0); row.text:SetWidth(textW); row.text:SetJustifyH("LEFT")
    if row.text.SetWordWrap then row.text:SetWordWrap(true) end
    row.text:SetText(spec.description)
    local nameH = tonumber(row.name.GetStringHeight and row.name:GetStringHeight()) or 0
    local textH = tonumber(row.text.GetStringHeight and row.text:GetStringHeight()) or 0
    local h = math.max(LINE_HEIGHT, math.ceil(math.max(nameH, textH) + 12))
    row:SetSize(rowW, h)
    row.spec = spec
    row:SetScript("OnClick", function(self) ToggleHelper(self.spec) end)
    W.Tooltip(row, spec.title, function()
      local db = Helper.db[spec.key]
      local isOn = db and db.enabled == true and not (spec.key == "minimapFan" and Helper.fanStandsDown)
      return (spec.description or "") .. "\n\nClick to turn " .. (isOn and "off." or "on.")
    end, "ANCHOR_RIGHT")
    frame.Lines[index] = row
    yOffset = yOffset + h
  end
  listHeight = yOffset + 6
  listBox:SetSize(WIDTH - 36, listHeight)

  frame.WhatsNew = W.Font(frame, "small")
  frame.WhatsNew:SetPoint("TOPLEFT", listBox, "BOTTOMLEFT", 0, -10)
  frame.WhatsNew:SetWidth(WIDTH - 36)
  if frame.WhatsNew.SetWordWrap then frame.WhatsNew:SetWordWrap(true) end
  frame.WhatsNew:SetTextColor(unpack(W.colors.on))
  frame.WhatsNew:Hide()

  frame.Footer = W.Font(frame, "dim")
  frame.Footer:SetPoint("TOPLEFT", listBox, "BOTTOMLEFT", 0, -10)
  frame.Footer:SetWidth(WIDTH - 36)
  if frame.Footer.SetWordWrap then frame.Footer:SetWordWrap(true) end
  frame.Footer:SetText("Left-click the minimap button for the fan and Settings, or right-click for settings. Hover Move frames anytime (here or at the top of Settings) to preview frame locations, or click it to drag and resize them.")

  W.Rule(frame, "BOTTOMLEFT", 18, 52, WIDTH - 36)

  frame.Settings = W.Button(frame, "Open settings", "info")
  frame.Settings:SetSize(138, 28); frame.Settings:SetPoint("BOTTOMLEFT", 18, 14)
  frame.Settings:SetScript("OnClick", function() frame:Hide(); Helper.OpenSettings("home") end)
  frame.Settings:SetScript("OnEnter", function(self)
    W.SetColor(self.bg, .15, .31, .52, .94)
    if self.border then W.SetColor(self.border, .48, .76, 1, .88) end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Open settings", 1, 1, 1)
    GameTooltip:AddLine("Opens ReadyToWork's Obsidian settings window to customize every helper.", nil, nil, nil, true)
    GameTooltip:Show()
  end)
  frame.Settings:SetScript("OnLeave", function(self)
    W.Style(self, "info")
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)

  frame.MoveFrames = W.Button(frame, "Move frames", "primary")
  frame.MoveFrames:SetSize(132, 28); frame.MoveFrames:SetPoint("BOTTOM", 0, 14)
  frame.MoveFrames:SetScript("OnClick", function()
    frame:Hide()
    if Helper.Unlock and Helper.Unlock.Start then
      Helper.Unlock.Start()
    elseif Helper.commands and Helper.commands.unlock then
      Helper.commands.unlock()
    end
  end)
  frame.MoveFrames:SetScript("OnEnter", function(self)
    W.SetColor(self.bg, .15, .54, .39, .88)
    if self.border then W.SetColor(self.border, .32, .96, .70, .90) end
    if Helper.Unlock and Helper.Unlock.ShowPreviewTooltip then
      Helper.Unlock.ShowPreviewTooltip(self, "ANCHOR_TOP")
    elseif Helper.Unlock and Helper.Unlock.Preview then
      Helper.Unlock.Preview(true)
    else
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText("Move frames", 1, 1, 1)
      GameTooltip:AddLine("Click to drag, scroll to resize, or right-click ReadyToWork frames to reset them.", nil, nil, nil, true)
      GameTooltip:Show()
    end
  end)
  frame.MoveFrames:SetScript("OnLeave", function(self)
    W.Style(self, "primary")
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Helper.Unlock and Helper.Unlock.Preview then Helper.Unlock.Preview(false) end
  end)

  frame.Close = W.Button(frame, "Got it")
  frame.Close:SetSize(92, 28); frame.Close:SetPoint("BOTTOMRIGHT", -18, 14)
  frame.Close:SetScript("OnClick", function() frame:Hide() end)

  local onHide = function(self)
    if self.moving then
      self.moving = nil
      pcall(self.StopMovingOrSizing, self)
    end
    if Helper.Unlock and Helper.Unlock.Preview then Helper.Unlock.Preview(false) end
    MarkSeen()
    if self._openedOverSettings then
      self._openedOverSettings = nil
      local closedAt = type(GetTime) == "function" and GetTime() or 0
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = _G.ReadyToWorkSettingsWindow
          if sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
            if Helper.OpenSettings then Helper.OpenSettings() end
          end
        end)
      end
    end
  end
  if frame.HookScript then
    frame:HookScript("OnHide", onHide)
  else
    frame:SetScript("OnHide", onHide)
  end
  frame:Hide()
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "ReadyToWorkIntro")   -- Escape closes it
  end
end

function Helper.ShowIntro(opts)
  if not frame then Build() end
  local sw = _G.ReadyToWorkSettingsWindow
  frame._openedOverSettings = (sw and sw:IsShown()) == true
  MarkSeen()
  Layout(opts)
  SyncAll()
  frame:Show()
end

function Helper.ShowUpdateNotice()
  if Helper.OpenSettings then Helper.OpenSettings("updates") end
end

Helper.Feature(function()
  if Helper.Store and Helper.Store.OnChange then
    Helper.Store.OnChange(function()
      if frame and frame:IsShown() then SyncAll() end
    end)
  end
  if not linkRegistered and EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
    linkRegistered = true
    EventRegistry:RegisterCallback("SetItemRef", function(_, link)
      if issecretvalue and issecretvalue(link) then return end
      if link == WHATS_NEW_LINK_TYPE and Helper.OpenSettings then
        Helper.OpenSettings("updates")
      end
    end, Helper.Intro)
  end
  AnnounceIfNewModule()
  if ShouldAutoShow() == "intro" then
    local pendingAfterCombat = false
    local function tryShow()
      if ShouldAutoShow() ~= "intro" then return end
      if InCombatLockdown() then
        pendingAfterCombat = true
        return
      end
      Helper.ShowIntro()
    end
    Helper.On("PLAYER_REGEN_ENABLED", function()
      if pendingAfterCombat then
        pendingAfterCombat = false
        tryShow()
      end
    end)
    C_Timer.After(SHOW_DELAY, tryShow)
  end
  Helper.commands.intro = function() Helper.ShowIntro() end
  Helper.commands.updates = function()
    if Helper.OpenSettings then Helper.OpenSettings("updates") end
  end
  Helper.commands.changelog = Helper.commands.updates
  Helper.help[#Helper.help + 1] = "/rtw intro - what ReadyToWork does, in a few lines"
  Helper.help[#Helper.help + 1] = "/rtw updates - view recent ReadyToWork release notes"
end)
