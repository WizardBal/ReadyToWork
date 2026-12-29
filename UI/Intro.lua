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
    version = "2.7.13",
    newModule = false,
    notes = {
      "Strict per-drop roll isolation: tightened late roll matching so a player's roll on one copy of a multi-drop raid item can never bleed onto another copy that just finished rolling.",
    },
  },
  {
    version = "2.7.12",
    newModule = false,
    notes = {
      "Multi-copy raid loot fix: fixed receiving a won item from one copy of a raid drop prematurely closing another copy still being rolled on, extended raid roll tracking for full 5-minute 40-player rolls, and automatically cleans up previously mixed-up multi-drop raid entries on reload.",
    },
  },
  {
    version = "2.7.11",
    newModule = false,
    notes = {
      "Raid multi-drop roll fix: fixed duplicate and mixed-up roll cards when a raid boss drops multiple copies of the same item at once (such as Tier helms on Onyxia), keeping each copy's votes and winner separate.",
      "Reliable 40-player raid winners: opening the Loot Window or finishing a burst of raid rolls now fills in any winners missed during heavy raid chat traffic.",
    },
  },
  {
    version = "2.7.10",
    newModule = false,
    notes = {
      "All-Pass duplicate fix: fixed items everyone passed on (including Auto-Pass items) appearing twice in your Loot Window and loot roll history. Existing duplicates from recent runs are cleaned up automatically on reload.",
    },
  },
  {
    version = "2.7.9",
    newModule = false,
    notes = {
      "Raid run history fix: fixed raid runs (such as The Barrow Deeps) splitting into multiple entries during the same raid after wipes, corpse runs, breaks, or loading screens — raids now stay grouped cleanly by your raid lockout.",
    },
  },
  {
    version = "2.7.8",
    newModule = false,
    notes = {
      "Dropdown pickers in Manage lists: pick any saved dungeon, raid, or World Loot run directly in Loot roll history, pick Auto-Greed/Pass rules directly from any row's Rule button, choose Quick destroy's drop mode clearly, and click Page X / Y to jump straight to any page.",
      "Manager icons & repeat-run timestamps: fixed missing icons on Manage list headers and added run times alongside dates for same-day repeat dungeon runs in the Loot Window.",
      "Standalone BarVault & RollVault compatibility: ReadyToWork automatically stands down its built-in Bar profiles, Spell ranks, or Loot rolls when you run the standalone BarVault or RollVault addon.",
    },
  },
  {
    version = "2.7.7",
    newModule = false,
    notes = {
      "Loot Window run separation: fixed the drop counter getting stuck at 80 across back-to-back runs of the same dungeon — each run now tracks its own drops cleanly from 0, detects resets even when another player resets the instance, and adds a Start new run option.",
      "Combat menu fix: stopped clicking dropdown menus during combat from triggering Blizzard's addon action blocked error.",
    },
  },
  {
    version = "2.7.6",
    newModule = false,
    notes = {
      "Bar profiles auto-restore: silently puts back spells, items, and macros wiped by loading screens, zone changes, spec swaps, or shapeshift glitches without touching your own edits.",
      "Combat profile queue: clicking a bar profile during combat now queues it to load automatically as soon as combat ends.",
      "Gather tooltips: added missing WoW Forever herbs, mining veins, fishing pools, and fishing zones.",
    },
  },
  {
    version = "2.7.5",
    newModule = false,
    notes = {
      "Bar profiles: automatically restores spells whose older ranks were stripped off your bars after training new ranks on another spec, without ever putting back spells you removed yourself.",
      "Action bar sounds fix: fixed action-bar pickup sounds triggering when mousing over creatures or NPCs while a spell is waiting to be placed.",
    },
  },
  {
    version = "2.7.4",
    newModule = false,
    notes = {
      "Mailbox hotfix: fixed the Gold only and Collect all mailbox buttons not responding when clicked.",
    },
  },
  {
    version = "2.7.3",
    newModule = false,
    notes = {
      "Bar profiles & Spell ranks: fixed shared spells disappearing when swapping profiles or specs after training new ranks, and stopped auto-updates from overwriting untouched bar slots on login, reload, or spec swaps.",
      "Loot Window: scrolling to the bottom of a long run keeps a full page visible, auto-rolled items show the winner pop-up as soon as rolls finish, and unpinned windows tuck away faster or right when you click outside.",
      "Gather tooltips: fixed raid and world boss corpses occasionally showing the wrong profession label.",
      "General stability: fixed numerous small edge cases across looting, bags, mailbox, quest markers, flight timers, and settings for smoother day-to-day play.",
    },
  },
  {
    version = "2.7.2",
    newModule = false,
    notes = {
      "Smoother Loot Window scrolling: rapidly scrolling through long dungeon or raid runs no longer causes short freezes or micro-stutters, and item tooltips update cleanly as you scroll.",
      "Smaller, faster saved history: older dungeon and raid runs are stored much more compactly and duplicate saved data is cleaned up automatically, keeping reloads fast and memory usage light even with up to 100 saved runs.",
    },
  },
  {
    version = "2.7.1",
    newModule = false,
    notes = {
      "Loot Window deduplication: fixed an issue where dungeon and raid drops could appear twice in Live Session and saved runs, while keeping multiple copies of the same item cleanly separated.",
      "Bar profiles trinkets: trinkets and other items now restore reliably across specs and profiles—whether equipped, in your bags, or in your bank—and slot in automatically once equipped or pulled out.",
    },
  },
  {
    version = "2.7.0",
    newModule = false,
    notes = {
      "Settings redesign: cleaner layout across all pages with color-coded categories, warning cues on destructive options, tabs on Loot rolls, and one-click List buttons.",
      "Quick destroy: added an Always show option so the destroy button stays visible even with no junk, ready for drag-and-drop.",
      "Loot Window: renamed from Loot History Drawer, added a live search bar, smooth slide open/close animations on all 4 edges, and automatic tucking unless pinned.",
      "Class colors: fixed party and raid class colors for two-word names, saved them into roll history, and used clean neutral colors when a class is unknown.",
      "More run history: keep anywhere from 5 to 100 dungeon and raid runs (default 10), with dates shown for repeat runs.",
      "Raid & multi-drop fixes: Raid Master Looter drops (Rare+), missed rolls, and World Boss epics now save to history, and multiple copies of the same item stay separated.",
    },
  },
  {
    version = "2.6.0",
    newModule = false,
    notes = {
      "Live party votes on roll cards: see who rolled Need, Greed, or Pass right on each active roll card, with orange-red Need highlights and hover details.",
      "Ghost loot pop-ups: brief translucent notifications show recent roll results when the Loot Window is tucked, and alert you if someone rolls Need after you Greeded.",
      "Item & roll tooltips: hover an item icon to inspect the item, or hover the card to see the roll breakdown.",
      "World Loot history: open-world party rolls save in their own 50-roll list with short zone names alongside your dungeon and raid runs.",
    },
  },
  {
    version = "2.5.1",
    newModule = false,
    notes = {
      "Fixed an issue where opening Settings > Loot rolls could block movement keys and jumping until the window closed.",
    },
  },
  {
    version = "2.5.0",
    newModule = false,
    notes = {
      "Dockable Loot Window: optional collapsible loot history panel for any screen edge that hides roll spam from chat and lets you filter, link, or set Auto-Greed/Pass.",
      "Cleaner chat rolls: expanded chat rolls line up in tidy columns with class colors, a gold winner star, a green marker on your name, and cleaner raid tooltips.",
      "Dungeon & raid skinning: trained skinners now see required Skinning levels on green, yellow, and gray dungeon and raid corpses.",
    },
  },
  {
    version = "2.4.2",
    newModule = false,
    notes = {
      "Compact chat rolls: collapses group roll spam into one summary line with a click-to-expand breakdown and hover preview.",
      "Gather tooltips: synced difficulty colors with WoW Forever, added starter nodes, and fixed dungeon and raid corpse tooltips.",
      "Flight path shorthand: shortened all WoW Forever flight names (like Ironforge) in party ETAs and timer bars.",
    },
  },
  {
    version = "2.4.1",
    newModule = false,
    notes = {
      "High-level & boss skinning: shows exact Skinning levels on level 61 (305), level 62 / The Beast (310), and level 63 / Raid Boss (315) corpses without false tags on unskinnable mobs.",
    },
  },
  {
    version = "2.4.0",
    newModule = false,
    notes = {
      "Searchable Manager windows: added searchable, paginated popup lists across 12 screens with mouse-wheel paging and quick shortcuts.",
      "Smarter Undo: toggling an option back cancels out cleanly, scroll-wheel resizing counts as one Undo step, and right-clicking Undo lets you revert any specific change.",
      "Instant drop-to-sell & Alt-click: dropping or Alt-clicking a white or green item at a vendor remembers it and sells your stacks right away.",
      "Respec, Loot & Fishing fixes: respecs now keep Cooking/Fishing/First Aid on your bars, roll buttons are never blocked, adjacent quest givers work cleanly, and Auto-open won't stick while fishing.",
    },
  },
  {
    version = "2.3.0",
    newModule = false,
    notes = {
      "Modern Loot rolls anywhere: works in dungeons, raids, and open world with a modern dark look, instant High-Contrast toggle, and accidental-click guard.",
      "BoP auto-confirm & Auto-rules: automatically confirms Bind on Pickup roll popups and adds per-character Auto-Greed and Auto-Pass rules.",
      "Fast loot & Auto-open: keeps the loot window open when bags fill up and steps aside cleanly under Master Looter.",
      "Fishing pool targets: shows the guaranteed-catch skill level on fishing pools when your skill is still below it.",
    },
  },
  {
    version = "2.2.0",
    newModule = false,
    notes = {
      "Wider Settings layout: upgraded Settings to a 2-column dashboard that adapts cleanly when narrowed.",
      "Loot rolls history: added 10-dungeon roll history and smaller resizable roll cards.",
      "Auto-sell green items: renamed to Auto-sell & auto-repair and added opt-in selling for chosen green items.",
      "Quest markers & fishing: streamlined quest icons to Sword, Target, Bag, and Chest, and added missing Classic/Forever fishing pools.",
    },
  },
  {
    version = "2.1.0",
    newModule = true,
    moduleName = "Loot rolls",
    notes = {
      "New module — Loot rolls: movable, high-contrast dungeon loot roll cards with queue numbers, keybinds, live preview, and roll history.",
      "Form & stance bars: Spell ranks places newly learned Druid form, Warrior stance, Rogue Stealth, and Shadowform spells onto their own bars.",
      "Quest & Gather improvements: hide completed objectives on dungeon markers, show Gather tooltips only when skill is too low by default, and fixed gray-quest handling.",
    },
  },
  {
    version = "2.0.0",
    newModule = true,
    moduleName = "Train all",
    notes = {
      "New module — Train all: adds a button on class and profession trainers to train every affordable spell or recipe in one click.",
      "Bar profiles overhaul: eliminated spec-swap freezes, saved manual edits cleanly, and added respec and Equipment Manager set support.",
      "Settings & Move frames polish: streamlined Settings, added a Move frames button with hover previews, quieted update notices, and added a Settings button to the minimap fan.",
      "Quest rewards & Gather Auto mode: highlighted the highest-value quest reward, split shared party quests, and defaulted Gather tooltips to your trained professions.",
    },
  },
  {
    version = "1.59.2",
    newModule = false,
    notes = {
      "Dual quest markers: mobs needed for both kill and loot quests show both icons side-by-side with difficulty-colored counts.",
      "Soulbound quest items: auto-accepts newly looted soulbound quest starters while leaving tradeable items untouched.",
      "Smoother resizing: frames resize from their center and work anytime via Alt + Mouse Wheel.",
      "Flight & Mailbox fixes: added Moonglade Druid gossip flights, cleaner early-stop handling, and fixed mailbox gold totals.",
    },
  },
  {
    version = "1.59.1",
    newModule = false,
    notes = {
      "Keep lower-rank spells: automatically preserves lower-rank spells when a higher rank is also on your bars, plus a per-character pin list.",
    },
  },
  {
    version = "1.59.0",
    newModule = true,
    moduleName = "Fast loot & Mailbox",
    notes = {
      "New module — Fast loot: loots all unlocked items instantly without the loot window flashing, while safely showing it for BoP prompts, locked loot, or full bags.",
      "New module — Mailbox: adds Gold only and Collect all buttons plus an Alts & recent dropdown on Send Mail — never deletes mail or touches CoD letters.",
      "Per-character settings: lists for Auto-sell, Quick destroy, Auto-open, Spell ranks, and Talk & quests save per character, with a Copy from character option.",
      "Quieter intro: the full Introduction only opens on a brand-new install, with release notes tucked under Settings > What's new.",
    },
  },
  {
    version = "1.58.0",
    newModule = false,
    notes = {
      "One-click Sell items: clicking Sell items at a vendor sells every eligible item in one click.",
      "Quest count badges: added remaining kill and loot numbers onto quest markers.",
      "New flight times: added Mount Hyjal and Riverglades flight route estimates.",
    },
  },
  {
    version = "1.57.3",
    newModule = false,
    notes = {
      "Fixed the Intro window's 'Don't show automatically on future updates' checkbox and added a close button.",
    },
  },
  {
    version = "1.57.2",
    newModule = false,
    notes = {
      "Bar profiles and Quick destroy tooltips now hide when the fan opens and stay clear of screen edges.",
    },
  },
  {
    version = "1.57.1",
    newModule = false,
    notes = {
      "Added a custom Orc Peon minimap icon, clearer nested toggles, a Bar profiles chat toggle, and a dedicated ReadyToWork keybindings section.",
    },
  },
  {
    version = "1.57.0",
    newModule = false,
    notes = {
      "Stopped login chat spam from Bar profiles and added automatic release tracking.",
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
  local standsDown = Helper.FeatureStandsDown and Helper.FeatureStandsDown(key) or (key == "minimapFan" and Helper.fanStandsDown)
  local on = db ~= nil and db.enabled == true and not standsDown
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
      if Helper.FeatureStandsDown and Helper.FeatureStandsDown(key) then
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
  frame:SetFrameStrata("FULLSCREEN_DIALOG")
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
      local standsDown = Helper.FeatureStandsDown and Helper.FeatureStandsDown(spec.key) or (spec.key == "minimapFan" and Helper.fanStandsDown)
      local isOn = db and db.enabled == true and not standsDown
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
    if Helper.OpenMoveFrames then
      Helper.OpenMoveFrames()
    elseif Helper.Unlock and Helper.Unlock.Start then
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
            if Helper.ReopenSettings then Helper.ReopenSettings()
            elseif Helper.OpenSettings then Helper.OpenSettings() end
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
  if frame.Raise then frame:Raise() end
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
