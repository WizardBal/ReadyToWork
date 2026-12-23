-- The feature registry, and every feature declared once. The saved defaults, the settings the undo history
-- watches, the settings window's pages and cards, every entry's tooltip, the home page's status lines and what
-- each feature does after an undo or reset all come from here. Declaration order is the order of the settings
-- window and the introduction.

local _, Helper = ...

-- Registry -----------------------------------------------------------------------------------------------

-- Helper.features[key] = declaration; Helper.featureOrder lists them in declaration order.
-- A declaration:
--   key         saved section, ReadyToWorkDB[key]   title    its name everywhere (window, README)
--   command     word after /rtw                      aliases  other /rtw words for it
--   icon        icon file name                       group    settings window group
--   description one line under the title             rowTip   longer tooltip shown for the helper title
--   section     true: has a page in the settings window
--   defaults    the saved section's defaults         data     extra top-level saved sections it owns
--   prefs       the user-editable fields, journalled for undo
--   atomic      prefs restored whole on undo         noReset  prefs /rtw reset leaves alone
--   position    key in ReadyToWorkDB.positions, journalled too
--   frames      { [positions key] = title } of its movable frames (unlock mode)
--   options     typed entries, see below             tips     [entry name] = tooltip, for entries not in options
--   status      function(db, ctx) -> lines for the home page and Status checks
--   context     function() -> extra values each page build shares (bar profiles: the spec)
--   apply       function(changed, db, command, captured) after an undo or reset
--   capture     function(db) before undo, its result reaches apply
--
-- An option:
--   type     "toggle" | "choice" | "slider" | "action" | "build" | "custom" | "note"
--   key      the pref it shows (toggle, choice, slider)    feature  another declaration's section, if not this one
--   label    its name                                       tip      its tooltip
--   labelFn  function(db, ctx) -> label, when it carries a number
--   get      function(db, ctx) -> value                     set      function(value, db, command, ctx)
--   cmd      command word: toggles send "<cmd> on|off", choices and sliders "<cmd> <value>"
--   choices  { {value, label}, ... } or function(db, ctx) -> that list
--   min, max, step (slider)
--   run      function(db, command, ctx) (action)            danger  red, asks for a second click
--   build    function(root, db, command, ctx, kit) (build: entries made in code; rendered in Settings)
--   render   custom card renderer's name (custom)           text    (note)
--   card     "status" | "behaviour" | "appearance" | "lists" (default by type)
--   window   false: left out in Settings                    when    function(db, ctx) -> shown?
--   style    "direction": the window draws direction cards
Helper.features, Helper.featureOrder = {}, {}

function Helper.Declare(spec)
  assert(type(spec) == "table" and type(spec.key) == "string", "Declare needs a key")
  if not Helper.features[spec.key] then
    Helper.featureOrder[#Helper.featureOrder + 1] = spec.key
  end
  spec.prefs, spec.tips, spec.atomic = spec.prefs or {}, spec.tips or {}, spec.atomic or {}
  spec.options = spec.options or {}
  Helper.features[spec.key] = spec
  return spec
end

-- Saved sections that belong to no single feature.
local CORE_DEFAULTS = { positions = {}, chars = {} }

-- The defaults for the whole saved table, built from the declarations.
function Helper.Defaults()
  local defaults = {}
  for key, value in pairs(CORE_DEFAULTS) do defaults[key] = value end
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.defaults then defaults[key] = spec.defaults end
    for name, value in pairs(spec.data or {}) do defaults[name] = value end
  end
  return defaults
end

-- The tooltip text for a settings entry, by its name: an option's label, a feature's title, or an extra name in `tips`.
Helper.generalTips = {}
function Helper.Tip(name)
  if name == nil then return nil end
  if Helper.generalTips[name] then return Helper.generalTips[name] end
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.title == name then return spec.rowTip or spec.description end
    if spec.tips[name] then return spec.tips[name] end
    for _, option in ipairs(spec.options) do
      if option.tip and (option.label == name or option.name == name) then return option.tip end
    end
  end
end

-- Attaches a tooltip to a builder node: `tip` if given, else the tooltip for `name` (or the entry's text).
function Helper.Explain(description, text, name, tip)
  tip = tip or Helper.Tip(name or text)
  if tip and description and type(description.SetTooltip) == "function" then
    description:SetTooltip(function(tooltip)
      tooltip:SetText(text, 1, 1, 1)
      tooltip:AddLine(tip, nil, nil, nil, true)
    end)
  end
  return description
end

-- The feature a /rtw word belongs to, if any.
function Helper.FeatureForCommand(word)
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.command == word then return key end
    for _, alias in ipairs(spec.aliases or {}) do
      if alias == word then return key end
    end
  end
end

-- The declaration a settings page name stands for: a title, an older title, a key, a command word, or an alias.
function Helper.FeatureByName(name)
  if type(name) ~= "string" then return nil end
  local wanted = name:lower()
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if (type(spec.title) == "string" and spec.title:lower() == wanted)
        or (type(spec.oldTitle) == "string" and spec.oldTitle:lower() == wanted)
        or key:lower() == wanted
        or (type(spec.command) == "string" and spec.command:lower() == wanted) then
      return spec
    end
    for _, alias in ipairs(spec.aliases or {}) do
      if type(alias) == "string" and alias:lower() == wanted then return spec end
    end
  end
end

local Declare = Helper.Declare

-- Shared pieces -------------------------------------------------------------------------------------------

local function Count(list)
  local n = 0
  for _ in pairs(type(list) == "table" and list or {}) do n = n + 1 end
  return n
end

local function FiniteNum(v, fallback)
  local n = tonumber(v)
  if not n or n ~= n or n == math.huge or n == -math.huge then return fallback end
  return n
end

local function FlightClock(seconds)
  if Helper.Flight and Helper.Flight.TotalClock then return Helper.Flight.TotalClock(seconds) end
  seconds = math.max(0, math.floor(FiniteNum(seconds, 0) + 0.5))
  local hours = math.floor(seconds / 3600)
  local minutes = math.floor((seconds % 3600) / 60)
  return ("%02d:%02d:%02d"):format(hours, minutes, seconds % 60)
end

local function VendorTotals(db)
  if Helper.Vendor and Helper.Vendor.TodayTotals then return Helper.Vendor.TodayTotals(db) end
  if type(db) ~= "table" then return 0, 0, 0 end
  local today = type(date) == "function" and date("%Y-%m-%d") or "today"
  if type(db.today) == "table" and db.today.day == today then
    return FiniteNum(db.today.items, 0), FiniteNum(db.today.copper, 0), FiniteNum(db.today.repaired, 0)
  end
  local items, copper, repaired = 0, 0, 0
  for _, entry in ipairs(type(db.log) == "table" and db.log or {}) do
    if type(entry) == "table" and type(entry.t) == "number" and entry.t == entry.t
        and type(date) == "function" and date("%Y-%m-%d", entry.t) == today then
      if entry.items then items, copper = items + FiniteNum(entry.items, 0), copper + FiniteNum(entry.copper, 0) end
      if entry.repair then repaired = repaired + FiniteNum(entry.repair, 0) end
    end
  end
  return items, copper, repaired
end

local DIRECTIONS = { { "auto", "Auto" }, { "left", "Left" }, { "right", "Right" }, { "up", "Up" }, { "down", "Down" } }

local function Direction(tip, extra)
  local option = { type = "choice", key = "direction", label = "Flyout direction", choices = DIRECTIONS, style = "direction",
    card = "appearance", tip = tip or "Which way the choices fan out from the button. Auto picks the side with the most room." }
  for k, v in pairs(extra or {}) do option[k] = v end
  return option
end

local function NotMuted()
  return not (Helper.ChatMuted and Helper.ChatMuted())
end

local MUTE_REQ = "Mute routine chat reports (General) to be off"

local function MailRecentCount(db)
  if Helper.Mailbox and Helper.Mailbox.Recipients then
    local _, recent = Helper.Mailbox.Recipients()
    return #recent
  end
  return type(db and db.recent) == "table" and #db.recent or 0
end

-- An action that runs one of the feature's /rtw words.
local function Word(label, word, tip, extra)
  local option = { type = "action", label = label, tip = tip, run = function(_, command) if command then command(word) end end }
  for k, v in pairs(extra or {}) do option[k] = v end
  return option
end

Helper.generalTips = {
  ["Open settings window"] = "Opens the full ReadyToWork settings window.",
  ["Reset positions"] = "Puts the flight timer, destroy button, bar swap button and loot roll window back where they started.",
  ["Introduction"] = "What ReadyToWork does, in a few lines.",
  ["Unlock frames"] = "Outlines every ReadyToWork frame on screen so you can drag, resize or reset it. Click Done, press Escape or type /rtw unlock again to finish.",
  ["Move frames"] = "Outlines every ReadyToWork frame on screen so you can drag, resize or reset it. Click Done, press Escape or type /rtw unlock again to finish.",
  ["Flyout direction"] = "Which way the choices fan out from the button. Auto picks the side with the most room.",
}

-- Bags & Vendors ------------------------------------------------------------------------------------------

local function VendorChips(db)
  local items, copper, repaired = VendorTotals(db)
  local chips = {
    { label = "Sold today",
      value = items > 0 and ("%s · %d %s"):format(Helper.Money(copper), items, items == 1 and "item" or "items") or "None yet",
      tone = items > 0 and "accent" or "dim" },
    { label = "Sold lifetime", value = Helper.Money(db.lifetime) },
    { label = "Repairs today",
      value = db.repair and (repaired > 0 and Helper.Money(repaired) or "None yet") or "Off",
      tone = (not db.repair or repaired == 0) and "dim" or nil },
    { label = "Repairs lifetime",
      value = db.repair and Helper.Money(db.repairSpent or 0) or "Off",
      tone = not db.repair and "dim" or nil },
  }
  local atVendor = MerchantFrame and MerchantFrame:IsShown()
  if atVendor and Helper.Vendor and Helper.Vendor.Preview then
    local _, total, count = Helper.Vendor.Preview()
    chips[#chips + 1] = {
      label = "Ready to sell",
      value = count > 0 and ("%s · %d %s"):format(Helper.Money(total), count, count == 1 and "item" or "items") or "Nothing",
      tone = count > 0 and "accent" or "dim",
    }
  end
  return chips
end

local function VendorStrip(db)
  return {
    chips = VendorChips(db),
  }
end

Declare{
  key = "vendor", title = "Auto-sell & auto-repair", oldTitle = "Vendors", aliases = { "Sell & repair", "Auto-sell greys", "Auto-sell grays", "vendor items", "auto-vendor" }, command = "vendor",
  icon = "INV_Misc_Coin_01", group = "Bags & Vendors", section = true, perChar = true,
  description = "Repairs and sells grays plus chosen white or green items when you open a vendor.",
  rowTip = "Repairs and sells your gray items when a vendor opens. Hold Shift while opening the vendor to skip both once.",
  -- today: { day, items, copper, repaired } daily summary. included: chosen white or green items, [item ID] = name.
  -- repair: repair everything at vendors that can; repairGuild: from guild funds when the guild bank allows it.
  -- repairSpent and repairGuildSpent: lifetime totals, the game's repair costs.
  defaults = { enabled = true, log = {}, included = {}, lifetime = 0, reportChat = true,
    repair = true, repairGuild = false, repairSpent = 0, repairGuildSpent = 0 },
  prefs = { "enabled", "included", "reportChat", "repair", "repairGuild" },
  status = function(db)
    local items, copper = VendorTotals(db)
    return {
      items > 0 and ("Sold %d item%s for %s today"):format(items, items == 1 and "" or "s", Helper.Money(copper))
        or "Nothing sold today",
      (db.repair and "Auto-repair on · " or "") .. "Lifetime: " .. Helper.Money(db.lifetime),
    }
  end,
  statusChips = VendorChips,
  strip = VendorStrip,
  layout = {
    split = 0.56,
    left = {
      { id = "repair", title = "Repair & Automation", kind = "gutter", tone = "emerald" },
      { id = "chat", title = "Chat & Feedback", kind = "gutter", tone = "violet" },
    },
    right = {
      {
        title = "Items & Vendor Log",
        kind = "hub",
        tone = "gold",
        drop = "vendor",
        jumpers = function(db)
          local n = Count(db.included)
          return {
            {
              label = "Remembered items",
              badge = tostring(n),
              tone = n > 0 and "gold" or "dim",
              tab = "list",
              tip = "Search, filter by White/Green/In bags, or remove remembered white and green items.",
              run = function()
                if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager("list") end
              end,
            },
            {
              label = "Add items from bags",
              badge = "Bags",
              tone = "emerald",
              tab = "bags",
              tip = "Pick saleable white or green items currently in your bags to auto-sell.",
              run = function()
                if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager("bags") end
              end,
            },
            {
              label = "Sales & buyback log",
              badge = Helper.Money(db.lifetime),
              tone = "sky",
              tab = "log",
              tip = "Browse recent vendor sales, repairs, and buybacks.",
              run = function()
                if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager("log") end
              end,
            },
          }
        end,
      },
      {
        kind = "tip",
        tipText = "Hold Shift when opening a vendor to skip auto-repair and auto-sell once. Grays honor per-bag Ignore Junk flags.",
      },
    },
  },
  options = {
    { type = "toggle", key = "repair", label = "Repair at vendors", cmd = "repair", card = "repair",
      hint = "Equipped & bag gear · hold Shift at vendor to skip",
      tip = "Repairs all your gear when a vendor that can repair opens. Hold Shift while opening the vendor to skip it once." },
    { type = "toggle", key = "repairGuild", label = "Use guild funds first", cmd = "repair guild", card = "repair",
      sub = true, requires = "Repair at vendors",
      hint = "Falls back to personal gold if guild bank cap is reached",
      enabled = function(db) return db.repair == true end,
      tip = "Pays for repairs from the guild bank when you may withdraw enough; otherwise from your own gold." },
    { type = "toggle", key = "reportChat", label = "Report in chat", card = "chat",
      hint = "One summary line per vendor visit",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what was repaired and sold at each vendor visit." },
  },
  capture = function(db)
    local ids = {}
    for id in pairs(db.included or {}) do ids[id] = true end
    return ids
  end,
  apply = function(changed, _, _, previous)
    local vendor = Helper.Vendor
    if not vendor then return end
    if changed.included and vendor.HoldRestoredItems then vendor.HoldRestoredItems(previous or {}) end
    if vendor.UpdateButton then vendor.UpdateButton() end
    if vendor.RefreshItemsManager then vendor.RefreshItemsManager() end
  end,
}

Declare{
  key = "open", title = "Auto-open", oldTitle = "Containers", aliases = { "Auto-open containers", "Open containers" }, command = "open",
  icon = "INV_Box_01", group = "Bags & Vendors", section = true, perChar = true,
  description = "Opens clams and other containers in your bags when it's safe to.",
  -- which: "clams", "common" (white and grey containers) or "all". keepFree: open only with this many bag
  -- slots free. skip: item IDs never to open (-> their link).
  defaults = { enabled = true, which = "common", keepFree = 1, chat = true, skip = {} },
  prefs = { "enabled", "which", "keepFree", "chat", "skip" },
  status = function(db)
    local opener = Helper.Opener
    if opener and opener.IsPausedForSpace and opener.IsPausedForSpace() then
      local waiting = opener.WaitingCount and opener.WaitingCount() or 0
      return { ("Paused · %d waiting"):format(waiting), "Open your bags to resume" }
    end
    local labels = opener and opener.WhichLabels and opener.WhichLabels() or {}
    local keep = math.floor(FiniteNum(db and db.keepFree, 0))
    return { ("Opens: %s"):format(labels[db and db.which] or tostring(db and db.which or "?")),
      keep > 0 and ("Keeps %d free slot%s"):format(keep, keep == 1 and "" or "s")
        or "Opens even with full bags" }
  end,
  statusChips = function(db)
    local opener = Helper.Opener
    local paused = opener and opener.IsPausedForSpace and opener.IsPausedForSpace()
    local waiting = opener and opener.WaitingCount and opener.WaitingCount() or 0
    local chips = {}
    if paused then
      chips[#chips + 1] = { label = "State", value = "Paused (open bags)", tone = "warn" }
    end
    chips[#chips + 1] = { label = "Waiting", value = tostring(waiting), tone = waiting > 0 and "accent" or nil }
    chips[#chips + 1] = { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) }
    chips[#chips + 1] = { label = "Never opened", value = tostring(Count(db.skip)) }
    return chips
  end,
  strip = function(db)
    local opener = Helper.Opener
    local waiting = opener and opener.WaitingCount and opener.WaitingCount() or 0
    return {
      chips = {
        { label = "Waiting", value = tostring(waiting), tone = waiting > 0 and "accent" or nil },
        { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
        { label = "Never opened", value = tostring(Count(db.skip)) },
      },
    }
  end,
  alert = function()
    local opener = Helper.Opener
    if opener and opener.IsPausedForSpace and opener.IsPausedForSpace() then
      local waiting = opener.WaitingCount and opener.WaitingCount() or 0
      return {
        tone = "warn",
        text = ("Paused with %d %s waiting — open your bags to resume."):format(waiting, waiting == 1 and "container" or "containers"),
      }
    end
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "selection", title = "Container Selection", kind = "gutter", tone = "gold" },
      { id = "chat", title = "Chat & Feedback", kind = "gutter", tone = "violet" },
    },
    right = {
      {
        title = "Containers & Skip List",
        kind = "hub",
        tone = "gold",
        jumpers = function(db)
          local opener = Helper.Opener
          local skipN = Count(db.skip)
          local bagN = Count(opener and opener.Openable and opener.Openable() or nil)
          local failN = opener and opener.FailedItems and #opener.FailedItems() or 0
          local openMgr = function(tab)
            if Helper.Opener and Helper.Opener.OpenManager then Helper.Opener.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenAutoOpen then Helper.Managers.OpenAutoOpen(tab) end
          end
          return {
            {
              label = "Never-open list",
              badge = tostring(skipN),
              tone = skipN > 0 and "gold" or "dim",
              tab = "skip",
              tip = "Containers left closed automatically. Click to search, add, or allow skipped containers.",
              run = function() openMgr("skip") end,
            },
            {
              label = "Containers in bags",
              badge = tostring(bagN),
              tone = bagN > 0 and "sky" or "dim",
              tab = "bags",
              tip = "Inspect openable containers currently in your bags and toggle skip per item.",
              run = function() openMgr("bags") end,
            },
            {
              label = "Failed opens",
              badge = tostring(failN),
              tone = failN > 0 and "caution" or "dim",
              tab = "failed",
              tip = "Inspect and retry containers that could not be opened this session.",
              run = function() openMgr("failed") end,
            },
          }
        end,
      },
      {
        kind = "tip",
        tipText = "Alt-click any container in your bags while this page or the Containers Manager is open to skip or allow it.",
      },
    },
  },
  options = {
    { type = "choice", key = "which", label = "Which containers", card = "selection", columns = 3,
      cautionValue = "all",
      cautionNote = "Opens all unlocked containers including uncommon/rare lockboxes and bags unless skipped.",
      tip = "Which containers open by themselves: only clams, white and gray containers, or all of them.",
      choices = function()
        local labels = Helper.Opener and Helper.Opener.WhichLabels and Helper.Opener.WhichLabels()
          or { clams = "Clams only", common = "Clams & common", all = "All unlocked" }
        return { { "clams", labels.clams }, { "common", labels.common }, { "all", labels.all } }
      end,
      set = function(value, _, command) if command then command(value) end end },
    { type = "slider", key = "keepFree", label = "Keep free bag slots", min = 0, max = 10, cmd = "free", card = "selection",
      tip = "Opens containers only while at least this many bag slots are free, so the loot has room." },
    { type = "toggle", key = "chat", label = "Report in chat", cmd = "chat", card = "chat",
      hint = "One short line for each container opened",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what was opened." },
  },
  apply = function()
    if Helper.Opener and Helper.Opener.Refresh then Helper.Opener.Refresh() end
  end,
}

Declare{
  key = "fastLoot", title = "Fast loot", aliases = { "fastloot", "speedloot", "Speed loot" }, command = "loot",
  icon = "INV_Misc_Bag_10", group = "Bags & Vendors", section = true,
  description = "Grabs all loot slots at once without waiting on the loot window.",
  rowTip = "Picks up every unlocked loot slot in one frame without the loot window delay or flash. Hold your Auto Loot key (Shift by default) to inspect loot normally.",
  defaults = { enabled = true, hideWindow = true, always = false },
  prefs = { "enabled", "hideWindow", "always" },
  status = function(db)
    local cvarOn = Helper.FastLoot and Helper.FastLoot.GameAutoLootOn and Helper.FastLoot.GameAutoLootOn()
    local mode = db.always and "Active even with WoW Auto Loot off"
      or (cvarOn and "WoW Auto Loot is on" or "WoW Auto Loot is off (hold Shift or enable below)")
    return { mode, db.hideWindow ~= false and "Hides loot window flash" or "Keeps loot window visible" }
  end,
  statusChips = function(db)
    local cvarOn = Helper.FastLoot and Helper.FastLoot.GameAutoLootOn and Helper.FastLoot.GameAutoLootOn()
    return {
      { label = "WoW Auto Loot", value = cvarOn and "On" or "Off",
        tone = cvarOn and "accent" or (db.always and "dim" or "warn") },
      { label = "Loot window", value = db.hideWindow ~= false and "Hidden" or "Shown",
        tone = db.hideWindow ~= false and "accent" or "dim" },
      { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
    }
  end,
  strip = function(db)
    local cvarOn = Helper.FastLoot and Helper.FastLoot.GameAutoLootOn and Helper.FastLoot.GameAutoLootOn()
    return {
      chips = {
        { label = "WoW Auto Loot", value = cvarOn and "On" or "Off",
          tone = cvarOn and "accent" or (db.always and "dim" or "warn") },
        { label = "Loot window", value = db.hideWindow ~= false and "Hidden" or "Shown",
          tone = db.hideWindow ~= false and "accent" or "dim" },
        { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
      },
    }
  end,
  alert = function(db)
    if not db.always and Helper.FastLoot and Helper.FastLoot.GameAutoLootOn and not Helper.FastLoot.GameAutoLootOn() then
      return {
        tone = "warn",
        text = "WoW's built-in Auto Loot is off — Fast loot only runs while holding Shift unless you turn it on.",
        actionOption = "Enable WoW Auto Loot",
      }
    end
  end,
  layout = {
    split = 0.58,
    left = {
      { id = "behaviour", title = "Looting Behavior", kind = "gutter", tone = "gold" },
    },
    right = {
      {
        kind = "tip",
        tipText = "Hold your Auto Loot key (Shift by default) while looting to open the loot window normally. Bind-on-Pickup prompts, Master Looter, locked slots, and items that don't fit in full bags always show the loot window.",
      },
    },
  },
  options = {
    { type = "action", label = "Enable WoW Auto Loot", card = "alert",
      tip = "Turns on the game's built-in Auto Loot setting so looting happens without holding a modifier key.",
      when = function(db)
        return not db.always and Helper.FastLoot ~= nil and Helper.FastLoot.GameAutoLootOn ~= nil
          and not Helper.FastLoot.GameAutoLootOn()
      end,
      run = function()
        if C_CVar and C_CVar.SetCVar then C_CVar.SetCVar("autoLootDefault", "1")
        elseif SetCVar then SetCVar("autoLootDefault", "1") end
      end },
    { type = "toggle", key = "hideWindow", label = "Hide loot window while fast-looting", cmd = "hide",
      hint = "Auto-reveals on full bags, BoP prompts, or locked slots",
      tip = "Hides the brief loot window flash when everything can be picked up at once. Automatically shows the window if bags are full, a slot is locked, or an item needs confirmation." },
    { type = "toggle", key = "always", label = "Auto-loot even when WoW Auto Loot is off", cmd = "always",
      caution = true,
      hint = "Overrides game Auto Loot off · hold Shift to inspect",
      tip = "Fast-loots automatically even if the game's Auto Loot setting is switched off. Hold your Auto Loot key (Shift by default) to open the loot window normally." },
  },
  apply = function()
    if Helper.FastLoot and Helper.FastLoot.Apply then Helper.FastLoot.Apply() end
  end,
}

local function LootRollStats(db)
  local h = type(db and db.history) == "table" and db.history or {}
  local runs = type(h.runs) == "table" and h.runs or {}
  local total, won = 0, 0
  if #runs > 0 then
    local runStats = Helper.LootRoll and Helper.LootRoll.RunStats
    for _, run in ipairs(runs) do
      if type(run) == "table" then
        if type(runStats) == "function" then
          local c, w = runStats(run)
          total = total + (c or 0)
          won = won + (w or 0)
        elseif type(run.items) == "table" then
          for _, item in ipairs(run.items) do
            total = total + 1
            if type(item) == "table" and item.winnerIsMe then won = won + 1 end
          end
        elseif run.id ~= nil and run.id == h.runId and type(h.items) == "table" then
          for _, item in ipairs(h.items) do
            total = total + 1
            if type(item) == "table" and item.winnerIsMe then won = won + 1 end
          end
        elseif type(run.itemCount) == "number" then
          total = total + run.itemCount
          won = won + (tonumber(run.wonCount) or 0)
        end
      end
    end
    local latest = (type(h.dungeon) == "string" and h.dungeon ~= "" and h.dungeon)
      or (type(runs[1]) == "table" and type(runs[1].dungeon) == "string" and runs[1].dungeon ~= "" and runs[1].dungeon) or nil
    return latest, #runs, total, won
  end
  local items = type(h.items) == "table" and h.items or {}
  for _, item in ipairs(items) do
    if type(item) == "table" and item.winnerIsMe then won = won + 1 end
  end
  return h.dungeon, #items > 0 and 1 or 0, #items, won
end

local function LootRollRuleCount(db)
  return Count(type(db and db.autoRules) == "table" and db.autoRules or nil)
end

local function LootRollMaxRuns(db)
  local n = tonumber(db and db.maxHistoryRuns) or 10
  if not n or n ~= n then n = 10 end
  return math.max(5, math.min(100, math.floor(n + 0.5)))
end

local function LootRollChips(db)
  local dungeon, runCount, total, won = LootRollStats(db)
  local ruleCount = LootRollRuleCount(db)
  local maxRuns = LootRollMaxRuns(db)
  return {
    { label = "Style", value = db.highContrast and "High contrast" or "Modern", tone = "accent" },
    { label = "Auto rules", value = tostring(ruleCount), tone = ruleCount > 0 and "accent" or "dim" },
    { label = "Latest run", value = dungeon or "None yet", tone = dungeon and "accent" or "dim" },
    { label = "Runs", value = ("%d / %d"):format(runCount, maxRuns), tone = runCount > 0 and "accent" or "dim" },
    { label = "Won / rolled", value = ("%d / %d"):format(won, total), tone = total > 0 and "accent" or "dim" },
  }
end

Declare{
  key = "lootRoll", title = "Loot rolls",
  aliases = { "rolls", "roll", "lootroll", "lootrolls", "rules", "auto rules", "loot window", "window", "drawer", "loot drawer", "history drawer", "world loot", "Loot roll", "Accessible loot rolls", "Dungeon loot rolls" },
  command = "rolls",
  icon = "INV_Misc_Dice_01", group = "Bags & Vendors", section = true, perChar = true, position = "lootRoll",
  frames = { lootRoll = "Loot roll window", lootRollDrawer = "Loot window" },
  frameFilter = function(key, db) return key ~= "lootRollDrawer" or db.historyDrawer == true end,
  description = "Modern loot roll cards anywhere with BoP auto-confirm, Auto-Greed/Pass rules, High-Contrast mode, and configurable run history.",
  rowTip = "Replaces Blizzard's group loot popups anywhere (dungeons, raids, open world) with clean, wide Need / Greed / Pass cards, automatic BoP roll confirmation, per-character Auto-Greed / Auto-Pass item rules, an in-window High-Contrast (Accessibility) toggle, and collapsible dungeon & raid roll history (5-100 runs).",
  defaults = { enabled = false, autoConfirm = true, reportChat = true, compactChat = true, compactChatScope = "general", compactChatHideLooted = true, historyDrawer = false, drawerEdge = "left", drawerOnLoot = "toast", drawerWidth = 420, drawerPinned = false, maxHistoryRuns = 10, autoRules = {}, highContrast = false, clickGrace = true, buttonSize = 48, maxVisible = 3, growDirection = "up", showTimerText = true, keybinds = true, history = {} },
  prefs = { "enabled", "autoConfirm", "reportChat", "compactChat", "compactChatScope", "compactChatHideLooted", "historyDrawer", "drawerEdge", "drawerOnLoot", "drawerWidth", "drawerPinned", "maxHistoryRuns", "autoRules", "highContrast", "clickGrace", "buttonSize", "maxVisible", "growDirection", "showTimerText", "keybinds" },
  context = function()
    return { subTab = Helper.ActiveSubTab and Helper.ActiveSubTab("lootRoll") or "rolls" }
  end,
  status = function(db)
    local dungeon, runCount, total = LootRollStats(db)
    local ruleCount = LootRollRuleCount(db)
    local skin = (db and db.highContrast) and "High contrast" or "Modern"
    local btnSize = math.floor(FiniteNum(db and db.buttonSize, 48))
    return {
      ("%s · %dpx · %d %s"):format(skin, btnSize, ruleCount, ruleCount == 1 and "auto rule" or "auto rules"),
      runCount > 0 and ("%d %s · %d %s"):format(runCount, runCount == 1 and "run" or "runs", total, total == 1 and "roll" or "rolls")
        or (dungeon and (dungeon .. ": 0 rolls") or "No dungeon or raid rolls yet"),
    }
  end,
  statusChips = LootRollChips,
  subTabs = {
    { key = "rolls", label = "Roll Cards & Safety", tone = "gold" },
    { key = "window", label = "Loot Window & Chat", tone = "sky" },
  },
  subTabAction = {
    labelFn = function()
      return Helper.LootRoll and Helper.LootRoll.IsPreviewing and Helper.LootRoll.IsPreviewing() and "Hide preview" or "Preview rolls"
    end,
    style = "warm",
    tip = "Hides Settings and opens live preview rolls with floating controls for High-Contrast mode, button size, visible cards, and stack direction. Click Done or press Escape to return to Settings.",
    run = function(_, command)
      if Helper.LootRoll and Helper.LootRoll.IsPreviewing and Helper.LootRoll.IsPreviewing() then
        Helper.LootRoll.HidePreview()
      elseif Helper.OpenLootRollPreview then
        Helper.OpenLootRollPreview()
      elseif command then
        command("test")
      end
    end,
  },
  tabLayouts = {
    rolls = {
      split = 0.57,
      left = {
        { id = "safety", title = "Roll Safety & Keybinds", kind = "gutter", tone = "gold" },
      },
      right = {
        {
          title = "Rules & History",
          kind = "hub",
          tone = "gold",
          jumpers = function(db)
            local ruleN = LootRollRuleCount(db)
            local _, runCount = LootRollStats(db)
            local maxRuns = LootRollMaxRuns(db)
            return {
              {
                label = "Auto-Greed / Auto-Pass rules",
                badge = tostring(ruleN),
                tone = ruleN > 0 and "gold" or "dim",
                tab = "all",
                tip = "Search, add, flip, or clear per-character Auto-Greed and Auto-Pass rules.",
                run = function()
                  if Helper.LootRoll and Helper.LootRoll.OpenRulesManager then Helper.LootRoll.OpenRulesManager("all") end
                end,
              },
              {
                label = "Saved runs & World history",
                badge = ("%d / %d"):format(runCount, maxRuns),
                tone = runCount > 0 and "sky" or "dim",
                tab = "all",
                tip = "Browse searchable dungeon, raid, and World Loot roll history across all saved runs.",
                run = function()
                  if Helper.LootRoll and Helper.LootRoll.OpenHistoryManager then Helper.LootRoll.OpenHistoryManager("all")
                  elseif Helper.Managers and Helper.Managers.OpenLootHistory then Helper.Managers.OpenLootHistory("all") end
                end,
              },
            }
          end,
        },
        { id = "sizing", title = "Card Style & Sizing", kind = "card", tone = "sky", frames = true, frameKey = "lootRoll" },
      },
    },
    window = {
      split = 0.56,
      left = {
        { id = "drawer", title = "Dockable Loot Window", kind = "gutter", tone = "sky", frames = true, frameKey = "lootRollDrawer", moveStyle = "info" },
      },
      right = {
        { id = "chat", title = "Chat & Run Retention", kind = "gutter", tone = "violet" },
        {
          kind = "tip",
          when = function(db) return db.historyDrawer == true end,
          tipText = "Loot Window is ON — loot rolls are hidden from chat and shown in the Loot Window instead. Turn it off to use compact expandable rolls in chat.",
        },
      },
    },
  },
  options = {
    -- Tab 1: Roll Cards & Safety
    { type = "toggle", key = "autoConfirm", label = "Auto-confirm Bind on Pickup rolls", cmd = "confirm",
      card = "safety", subTab = "rolls", caution = true,
      hint = "Skips BoP popup on Need & Greed",
      tip = "Automatically accepts Blizzard's Bind on Pickup confirmation popup when you roll Need or Greed so rolls go straight through." },
    { type = "toggle", key = "clickGrace", label = "Accidental-click guard (0.6s)", cmd = "grace",
      card = "safety", subTab = "rolls",
      hint = "Short lock on sudden combat drops",
      tip = "Briefly locks roll buttons for 0.6 seconds when a new roll card appears so a sudden drop cannot be misclicked mid-combat." },
    { type = "toggle", key = "showTimerText", label = "Countdown text", cmd = "timer",
      card = "safety", subTab = "rolls",
      hint = "Seconds remaining beside timer bar",
      tip = "Shows remaining seconds on each roll card alongside the countdown bar." },
    { type = "toggle", key = "keybinds", label = "Enable keybinds", cmd = "keybinds",
      card = "safety", subTab = "rolls",
      hint = "Rolls item #1 in the queue",
      tip = "Lets your Need, Greed and Pass keybinds roll on item #1 in the queue. Turn off to pause keybinds without clearing your keys." },
    { type = "custom", render = "lootRollBinds", card = "safety", subTab = "rolls", label = "Roll keybinds",
      when = function(db) return db.keybinds ~= false end,
      tip = "Click a slot and press a key (or modifier + key) to bind it for item #1 in the queue. Right-click to clear." },
    { type = "toggle", key = "highContrast", label = "High-contrast mode (Accessibility)", cmd = "contrast",
      card = "sizing", subTab = "rolls",
      tip = "Switches roll cards from Modern Obsidian to oversized high-contrast accessibility styling with bold borders and 24-96px button scaling. You can also toggle this directly inside any loot roll card." },
    { type = "slider", key = "buttonSize", label = "Roll button size (px)", cmd = "size",
      card = "sizing", subTab = "rolls", min = 24, max = 96, step = 4,
      tip = "Controls card and button sizing (24-96px) in both Modern and High-Contrast styles. Use Preview rolls to tune live in town." },
    { type = "slider", key = "maxVisible", label = "Visible roll cards", cmd = "max",
      card = "sizing", subTab = "rolls", min = 1, max = 6, step = 1,
      tip = "How many roll cards stack on screen at once. Extra simultaneous drops wait in a queue with a '+N more waiting' banner." },
    { type = "choice", key = "growDirection", label = "Stack direction", cmd = "grow",
      card = "sizing", subTab = "rolls", columns = 2,
      choices = { { "up", "Upward" }, { "down", "Downward" } },
      tip = "Which way additional simultaneous roll cards stack from the anchor." },
    Word("Reset position", "reset", "Puts the loot roll window back where it started.",
      { name = "Reset loot roll position", card = "sizing", subTab = "rolls" }),

    -- Tab 2: Loot Window & Chat
    { type = "toggle", key = "historyDrawer", label = "Enable dockable Loot Window",
      card = "drawer", subTab = "window",
      hint = "Silences roll spam from chat · right-click tab to flip",
      tip = "Shows a compact collapsible, searchable Loot Window docked to any screen edge and silences loot rolls from chat (turn off to use compact expandable rolls with hover in chat)." },
    { type = "choice", key = "drawerEdge", label = "Window dock edge", cmd = "window",
      card = "drawer", subTab = "window", columns = 4,
      choices = { { "left", "Left" }, { "right", "Right" }, { "top", "Top" }, { "bottom", "Bottom" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Screen edge where the Loot window handle docks and which direction it expands. You can also right-click the handle at any time to flip or switch edges." },
    { type = "choice", key = "drawerOnLoot", label = "On new loot",
      card = "drawer", subTab = "window", columns = 3,
      choices = { { "toast", "Ghost toast" }, { "expand", "Full window" }, { "badge", "Badge only" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Ghost toast peeks translucent notification cards for the 1-3 drops that just resolved and fades them out after 5s (hover pauses fade & shows all rolls; click opens the Loot window). Full window slides open the full Loot window. Badge only stays tucked with a NEW indicator on the handle." },
    { type = "choice", key = "drawerWidth", label = "Window width & columns",
      card = "drawer", subTab = "window", columns = 3,
      choices = { { 360, "1 col (360)" }, { 420, "2 cols (420)" }, { 540, "3 cols (540)" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Controls Loot window width and Auto-Columnar density (1, 2, or 3 roll columns)." },
    { type = "action", label = "Preview toast", card = "drawer", subTab = "window", noEdit = true,
      when = function(db) return db.historyDrawer == true end,
      tip = "Tucks the Loot window and shows 2 sample translucent ghost roll notifications so you can see how they appear and fade out.",
      run = function()
        if Helper.LootRollDrawer and Helper.LootRollDrawer.TestGhostToast then
          Helper.LootRollDrawer.TestGhostToast()
        end
      end },
    { type = "toggle", key = "compactChat", label = "Compact loot rolls in chat", cmd = "compact",
      card = "chat", subTab = "window",
      hint = "Active when Loot Window is off",
      tip = "Used whenever the Loot window is off: replaces multi-line roll spam in chat with one summary line showing the winner's roll vs yours, plus a clickable [+ N] link to expand or collapse everyone's rolls in place (and hover to preview). When the Loot window is on, loot rolls are silenced from chat and shown in the window instead." },
    { type = "choice", key = "compactChatScope", label = "Compact chat tabs", cmd = "compactscope",
      card = "chat", subTab = "window", columns = 2,
      choices = { { "general", "General only" }, { "all", "All tabs" } },
      when = function(db) return db.compactChat ~= false or db.historyDrawer == true end,
      tip = "General only compacts (or silences when the Loot window is on) your main General chat tab while leaving any dedicated Loot tab untouched. All tabs applies to every chat window that displays Loot messages." },
    { type = "toggle", key = "compactChatHideLooted", label = "Hide duplicate loot line after win", cmd = "compactloot",
      card = "chat", subTab = "window",
      hint = "Keeps regular non-roll loot visible",
      when = function(db) return db.compactChat ~= false or db.historyDrawer == true end,
      tip = "Hides the immediate follow-up 'X receives loot: [Item]' line right after a won roll. Regular non-roll loot (cloth, coins, quest drops) is always shown." },
    { type = "toggle", key = "reportChat", label = "Report auto-rolls in chat", cmd = "chat",
      card = "chat", subTab = "window",
      hint = "One short line on Auto-Greed or Auto-Pass",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short chat line when an item on your Auto-roll rules list is automatically Greeded or Passed." },
    { type = "slider", key = "maxHistoryRuns", label = "Saved runs to keep", cmd = "history",
      card = "chat", subTab = "window", min = 5, max = 100, step = 5,
      tip = "How many dungeon and raid runs to keep in history (5-100, default 10). Keeping up to 100 runs has zero idle CPU cost (~1 MB on disk). Lowering the limit trims older runs only as new runs are recorded so nudging the slider never deletes saved history." },
  },
  apply = function(changed)
    if Helper.LootRoll and Helper.LootRoll.Apply then Helper.LootRoll.Apply(changed) end
    if Helper.LootRollDrawer and Helper.LootRollDrawer.Apply then Helper.LootRollDrawer.Apply(changed) end
  end,
}

Declare{
  key = "mailbox", title = "Mailbox", aliases = { "mailbox" }, command = "mail",
  icon = "INV_Letter_15", group = "Bags & Vendors", section = true,
  description = "Collects gold & items safely, and adds an Alts & Recent picker to Send Mail.",
  rowTip = "Safe one-click Collect all / Gold only bar on your inbox plus an Alts & Recent dropdown on Send Mail. Never deletes letters or touches CoD/GM mail.",
  defaults = { enabled = true, keepFree = 0, altPicker = true, reportChat = true, recent = {}, favorites = {} },
  prefs = { "enabled", "keepFree", "altPicker", "reportChat", "recent", "favorites" },
  atomic = { recent = true, favorites = true },
  noReset = { recent = true, favorites = true },
  status = function(db)
    local mail = Helper.Mailbox
    if mail and mail.IsOpen and mail.IsOpen() then
      local sum = mail.Summary and mail.Summary() or { gold = 0, stacks = 0 }
      return {
        sum.gold > 0 and ("Inbox gold: " .. Helper.Money(sum.gold)) or "No inbox gold waiting",
        sum.stacks > 0 and ("%d item stack%s waiting"):format(sum.stacks, sum.stacks == 1 and "" or "s")
          or "No attachments waiting",
      }
    end
    local keep = math.floor(FiniteNum(db and db.keepFree, 0))
    local recentN = type(db and db.recent) == "table" and #db.recent or 0
    return {
      keep > 0 and ("Keeps %d free bag slot%s"):format(keep, keep == 1 and "" or "s")
        or "Collects until bags are full (gold always collected)",
      ("%d recent recipient%s saved"):format(recentN, recentN == 1 and "" or "s"),
    }
  end,
  statusChips = function(db)
    local mail = Helper.Mailbox
    local isOpen = mail and mail.IsOpen and mail.IsOpen()
    local sum = isOpen and mail.Summary and mail.Summary() or nil
    local alts = Helper.Characters and Helper.Characters.List and #Helper.Characters.List() or 0
    local chips = {}
    if sum then
      chips[#chips + 1] = {
        label = "Inbox gold",
        value = sum.gold > 0 and Helper.Money(sum.gold) or "None",
        tone = sum.gold > 0 and "accent" or "dim",
      }
      chips[#chips + 1] = {
        label = "Attachments",
        value = sum.stacks > 0 and ("%d stack%s"):format(sum.stacks, sum.stacks == 1 and "" or "s") or "None",
        tone = sum.stacks > 0 and "accent" or "dim",
      }
    end
    local keep = math.floor(FiniteNum(db and db.keepFree, 0))
    local recentN = type(db and db.recent) == "table" and #db.recent or 0
    chips[#chips + 1] = {
      label = "Free-slot reserve",
      value = keep > 0 and tostring(keep) or "0 (none)",
    }
    chips[#chips + 1] = { label = "Known alts", value = tostring(alts) }
    chips[#chips + 1] = { label = "Recent", value = tostring(recentN) }
    return chips
  end,
  strip = function()
    local mail = Helper.Mailbox
    if not (mail and mail.IsOpen and mail.IsOpen()) then return nil end
    local sum = mail.Summary and mail.Summary() or { gold = 0, stacks = 0 }
    return {
      chips = {
        { label = "Inbox gold", value = sum.gold > 0 and Helper.Money(sum.gold) or "None",
          tone = sum.gold > 0 and "accent" or "dim" },
        { label = "Attachments",
          value = sum.stacks > 0 and ("%d stack%s"):format(sum.stacks, sum.stacks == 1 and "" or "s") or "None",
          tone = sum.stacks > 0 and "accent" or "dim" },
      },
    }
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "collection", title = "Collection & Picker", kind = "gutter", tone = "gold" },
      { id = "chat", title = "Chat & Feedback", kind = "gutter", tone = "violet" },
    },
    right = {
      {
        title = "Recipients & Favorites",
        kind = "hub",
        tone = "gold",
        jumpers = function(db)
          local mail = Helper.Mailbox
          local favN = (mail and mail.Favorites and #mail.Favorites()) or (type(db and db.favorites) == "table" and #db.favorites or 0)
          local altN = Helper.Characters and Helper.Characters.List and #Helper.Characters.List() or 0
          local recN = MailRecentCount(db)
          local openMgr = function(tab)
            if Helper.Mailbox and Helper.Mailbox.OpenManager then Helper.Mailbox.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenMailbox then Helper.Managers.OpenMailbox(tab) end
          end
          return {
            {
              label = "Favorites",
              badge = tostring(favN),
              tone = favN > 0 and "gold" or "dim",
              tab = "fav",
              tip = "Manage pinned favorite recipients (preserves Forever two-word names).",
              run = function() openMgr("fav") end,
            },
            {
              label = "Account alts",
              badge = tostring(altN),
              tone = altN > 0 and "emerald" or "dim",
              tab = "alts",
              tip = "Browse same-faction characters on your account.",
              run = function() openMgr("alts") end,
            },
            {
              label = "Recent recipients",
              badge = tostring(recN),
              tone = recN > 0 and "sky" or "dim",
              tab = "recent",
              tip = "Search, remove, or clear recently mailed players.",
              run = function() openMgr("recent") end,
            },
          }
        end,
      },
      {
        kind = "tip",
        tipText = "100% zero-loss safe: Mailbox never deletes or returns mail, never auto-sends, and always skips CoD and GM messages.",
      },
    },
  },
  options = {
    { type = "slider", key = "keepFree", label = "Keep free bag slots", min = 0, max = 10, cmd = "free", card = "collection",
      tip = "Stops taking item attachments once only this many bag slots remain free. Gold is still collected even with full bags." },
    { type = "toggle", key = "altPicker", label = "Show Alts & Recent picker on Send Mail", cmd = "alts", card = "collection",
      hint = "Quick dropdown beside the To box on Send Mail",
      tip = "Adds a quick dropdown button next to the To box on Send Mail to fill in any character on your account or a recent recipient." },
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat", card = "chat",
      hint = "One summary line after each batch finishes",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short summary line after a batch finishes showing how much gold and how many items were collected." },
  },
  apply = function()
    if Helper.Mailbox and Helper.Mailbox.Apply then Helper.Mailbox.Apply() end
  end,
}

Declare{
  key = "destroy", title = "Quick destroy", oldTitle = "Destroy button", command = "destroy",
  icon = "INV_Gizmo_02", group = "Bags & Vendors", section = true, perChar = true, position = "destroy",
  frames = { destroy = "Destroy button" },
  description = "A button that offers your cheapest junk to destroy when your bags fill up.",
  -- mode "full": when `freeSlots` or fewer bag slots are free; "always": whenever there is junk;
  -- "pinned": always visible even with 0 junk for instant drag-and-drop.
  defaults = {
    enabled = true, mode = "full", freeSlots = 2,
    mageWater = true, mageFood = true, direction = "auto", keep = {}, included = {},
    click = "fan", fanSize = 8, reportDestroyed = true,
  },
  prefs = { "enabled", "mode", "freeSlots", "mageWater", "mageFood", "direction", "keep",
    "included", "click", "fanSize", "reportDestroyed" },
  status = function(db)
    local mode = db and db.mode
    local freeSlots = math.floor(FiniteNum(db and db.freeSlots, 2))
    local line1 = mode == "pinned" and "Always visible (even with 0 junk)"
      or (mode == "always" and "Shows whenever there is junk"
      or ("Shows with %d or fewer bag slots free"):format(freeSlots))
    return { line1, ("%d protected · %d included by hand"):format(Count(db and db.keep), Count(db and db.included)) }
  end,
  statusChips = function(db)
    return {
      chips = {
        { label = "Protected", value = tostring(Count(db.keep)) },
        { label = "Included", value = tostring(Count(db.included)) },
        { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
      },
      note = "Alt-drag to move, Alt-scroll to resize, or right-click for settings.",
    }
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "visibility", title = "Visibility & Click", kind = "gutter", tone = "gold" },
      { id = "items", title = "Eligible Items & Chat", kind = "gutter", tone = "gold" },
    },
    right = {
      {
        id = "appearance",
        title = "Flyout & Placement",
        kind = "card",
        tone = "sky",
        frames = true,
        badge = function()
          return ("%d free"):format(Helper.FreeSlots and Helper.FreeSlots() or 0)
        end,
      },
      {
        title = "Manage Lists",
        kind = "hub",
        tone = "gold",
        jumpers = function(db)
          local inc = Count(db.included)
          local keep = Count(db.keep)
          local queueN = (Helper.Destroy and Helper.Destroy.List and #Helper.Destroy.List(100)) or 0
          local openMgr = function(tab)
            if Helper.Destroy and Helper.Destroy.OpenManager then Helper.Destroy.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenQuickDestroy then Helper.Managers.OpenQuickDestroy(tab) end
          end
          return {
            {
              label = "Manually included",
              badge = tostring(inc),
              tone = inc > 0 and "gold" or "dim",
              tab = "included",
              tip = "Items you dragged onto the destroy button or Alt-clicked to offer first in the fan.",
              run = function() openMgr("included") end,
            },
            {
              label = "Protected (never destroy)",
              badge = tostring(keep),
              tone = keep > 0 and "emerald" or "dim",
              tab = "keep",
              tip = "Items protected from Quick destroy (right-click any fan tile or pick from bags).",
              run = function() openMgr("keep") end,
            },
            {
              label = "Current destroy queue",
              badge = tostring(queueN),
              tone = queueN > 0 and "sky" or "dim",
              tab = "queue",
              tip = "Preview every item currently queued for Quick destroy, cheapest first.",
              run = function() openMgr("queue") end,
            },
          }
        end,
      },
    },
  },
  options = {
    { type = "choice", key = "mode", label = "Show when", card = "visibility", columns = 3,
      tip = "When the destroy button appears: only when bags are nearly full, whenever eligible junk exists, or always visible even with 0 junk.",
      choices = function(db)
        return {
          { "full", ("<= %d free"):format(db.freeSlots or 2) },
          { "always", "Has junk" },
          { "pinned", "Always show" },
        }
      end,
      dynamicNote = function(db)
        if db.mode == "pinned" then
          return "Always visible — ready for drag-and-drop even with 0 junk."
        elseif db.mode == "always" then
          return "Shows whenever your bags contain eligible junk."
        end
      end,
      set = function(value, _, command) command(value) end },
    { type = "slider", key = "freeSlots", label = "Free bag slots for the destroy button", min = 0, max = 16, card = "visibility",
      requires = "Show when: nearly full",
      when = function(db) return db.mode == "full" end,
      enabled = function(db) return db.mode == "full" end,
      tip = "With Show when set to nearly full bags: the button appears once this many bag slots or fewer are free.",
      set = function(value, db) db.freeSlots = value; if Helper.Destroy then Helper.Destroy.Refresh() end end },
    { type = "choice", key = "click", label = "On click", card = "visibility", columns = 2,
      cautionValue = "destroy",
      cautionNote = "Destroys the cheapest stack on 1 click (uncommon or better still asks twice).",
      tip = "What clicking the destroy button does: fan out choices, or destroy the cheapest at once.",
      get = function(db) return db.click == "destroy" and "destroy" or "fan" end,
      choices = { { "fan", "Fan out choices" }, { "destroy", "Destroy at once" } },
      set = function(value, _, command) command("click " .. value) end },
    { type = "toggle", key = "mageFood", label = "Conjured mage food", cmd = "food", card = "items",
      hint = "0c value, smallest stack first",
      tip = "Offers conjured mage food too: one tile per rank, smallest stack first." },
    { type = "toggle", key = "mageWater", label = "Conjured mage water", cmd = "water", card = "items",
      hint = "Weakest rank & smallest stack first",
      tip = "Offers conjured mage water too: one tile per rank, smallest stack first." },
    { type = "toggle", key = "reportDestroyed", label = "Report in chat", card = "items",
      hint = "One short line per destroyed item",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what each click destroyed." },
    Direction(),
    { type = "choice", key = "fanSize", label = "Choices shown", card = "appearance", columns = 3,
      tip = "How many items the destroy button's fan shows at most.",
      requires = "On click: Fan out choices",
      when = function(db) return db.click ~= "destroy" end,
      enabled = function(db) return db.click ~= "destroy" end,
      choices = { { 5, "Up to 5" }, { 8, "Up to 8" }, { 12, "Up to 12" } },
      set = function(value, _, command) command("show " .. value) end },
    Word("Reset position", "reset", "Puts the destroy button back where it started.", { name = "Reset destroy position", card = "appearance" }),
  },
  apply = function()
    if Helper.Destroy and Helper.Destroy.Refresh then Helper.Destroy.Refresh() end
  end,
}

-- Action bars ---------------------------------------------------------------------------------------------

local function Bars() return Helper.BarLayouts, Helper.BarUI end

local function BarProfileChips(ctx, includeSaved)
  local bars = Bars()
  if not bars or not ctx.spec then
    return { { label = "Active spec", value = "Unavailable", tone = "dim" } }
  end
  local own, other = bars.Profiles(ctx.spec)
  local loaded
  for _, group in ipairs({ own, other }) do
    for _, entry in ipairs(group) do if entry.active then loaded = entry.name end end
  end
  local name, changed = bars.Updatable(ctx.spec)
  local chips = {
    { label = "Active spec", value = bars.SpecName(ctx.spec) },
    { label = "Loaded", value = loaded or "None", tone = loaded and "accent" or "dim" },
  }
  if includeSaved then
    chips[#chips + 1] = { label = "Saved", value = tostring(#own + #other) }
  end
  local pending = bars.PendingSpells and bars.PendingSpells(ctx.spec)
  if pending and #pending > 0 then
    chips[#chips + 1] = { label = "Waiting on talents", value = tostring(#pending), tone = "accent" }
  end
  if name and changed and changed > 0 then
    chips[#chips + 1] = { label = "Unsaved changes", value = tostring(changed), tone = "warn" }
  end
  return chips
end

Declare{
  key = "barProfiles", title = "Bar profiles", command = "bars",
  icon = "INV_Misc_Book_09", group = "Action bars", section = true, position = "barProfiles",
  frames = { barProfiles = "Bar profile swap button" },
  frameWhen = function(db) return db.button == true end,
  description = "Saved action bar layouts you can swap between, per spec.",
  -- Feature switch and the optional swap button (BarSwap.lua). The profiles live in `bars`.
  defaults = { enabled = true, button = false, direction = "auto", reportChat = false, wipeGuard = true },
  -- bars[character] = { name, profiles = { [name key] = { name, layout } }, active = { [spec] = name key },
  -- specs = { [spec] = { base, autoUpdate } } }. Undo of a load is kept for the session only.
  data = { bars = {} },
  prefs = { "enabled", "button", "direction", "reportChat", "wipeGuard" },
  watchProfiles = true,
  -- (every entry is built for the spec active when the page opens, and does nothing after a spec switch)
  context = function()
    local bars = Bars()
    return { spec = bars and bars.ActiveSpec() }
  end,
  status = function(_, ctx)
    local bars = Bars()
    if not bars or not ctx.spec then return { "Can't tell which spec is active" } end
    local own, other = bars.Profiles(ctx.spec)
    local loaded
    for _, group in ipairs({ own, other }) do
      for _, entry in ipairs(group) do if entry.active then loaded = entry.name end end
    end
    local name, changed = bars.Updatable(ctx.spec)
    local lines = { loaded and (("%s loaded on %s"):format(loaded, bars.SpecName(ctx.spec)))
      or ("No profile loaded on " .. bars.SpecName(ctx.spec)) }
    if name and changed and changed > 0 then lines[#lines + 1] = ("%d change%s since the load"):format(changed, changed == 1 and "" or "s") end
    lines[#lines + 1] = ("%d profile%s saved"):format(#own + #other, #own + #other == 1 and "" or "s")
    return lines
  end,
  statusChips = function(_, ctx)
    return BarProfileChips(ctx, true)
  end,
  strip = function(_, ctx)
    return {
      chips = BarProfileChips(ctx, false),
    }
  end,
  layout = {
    split = 0.52,
    left = {
      { id = "sync", title = "Sync & Actions", kind = "gutter", tone = "violet" },
      { id = "swap", title = "Swap Button", kind = "gutter", tone = "sky", frames = true },
    },
    right = {
      {
        id = "lists",
        title = "Saved Profiles",
        kind = "card",
        tone = "violet",
        badge = function(_, ctx)
          local bars = Bars()
          if not (bars and ctx.spec) then return "Unavailable" end
          local own, other = bars.Profiles(ctx.spec)
          return ("%d saved"):format(#own + #other)
        end,
        headerAction = {
          label = "Manage all",
          tip = "Opens the searchable Bar Profiles Manager to copy, rename, delete profiles, or inspect pending talent spells.",
          run = function()
            if Helper.BarLayouts and Helper.BarLayouts.OpenManager then Helper.BarLayouts.OpenManager("all")
            elseif Helper.Managers and Helper.Managers.OpenBarProfiles then Helper.Managers.OpenBarProfiles("all") end
          end,
        },
      },
      {
        title = "Profiles & Talents",
        kind = "hub",
        tone = "violet",
        when = function(_, ctx)
          local bars = Bars()
          if not (bars and ctx.spec) then return false end
          local own, other = bars.Profiles(ctx.spec)
          local pending = bars.PendingSpells and bars.PendingSpells(ctx.spec)
          return (pending and #pending > 0) or (#own + #other > 5)
        end,
        jumpers = function(_, ctx)
          local bars = Bars()
          local own, other = bars and ctx.spec and bars.Profiles(ctx.spec) or {}, {}
          local total = #own + #other
          local pending = bars and ctx.spec and bars.PendingSpells and bars.PendingSpells(ctx.spec) or {}
          local openMgr = function(tab)
            if Helper.BarLayouts and Helper.BarLayouts.OpenManager then Helper.BarLayouts.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenBarProfiles then Helper.Managers.OpenBarProfiles(tab) end
          end
          local list = {}
          if #pending > 0 then
            list[#list + 1] = {
              label = "Pending talent spells",
              badge = tostring(#pending),
              tone = "violet",
              tab = "pending",
              tip = "Spells saved in a profile that are waiting for you to train or re-pick their talent.",
              run = function() openMgr("pending") end,
            }
          end
          list[#list + 1] = {
            label = "Browse all profiles",
            badge = tostring(total),
            tone = total > 0 and "violet" or "dim",
            tab = "all",
            tip = "Opens the searchable, paginated Bar Profiles Manager.",
            run = function() openMgr("all") end,
          }
          return list
        end,
      },
    },
  },
  options = {
    { type = "toggle", label = "Auto-update current spec profile", card = "sync",
      hint = "Saves bar edits into the loaded profile automatically",
      tip = "Writes your bar changes into the profile loaded on this spec as you make them.",
      get = function() return Helper.BarLayouts and Helper.BarLayouts.AutoUpdate and Helper.BarLayouts.AutoUpdate() == true or false end,
      set = function(value) if Helper.BarLayouts and Helper.BarLayouts.AutoUpdate then Helper.BarLayouts.AutoUpdate(value) end end },
    { type = "toggle", key = "wipeGuard", label = "Auto-restore wiped bars", cmd = "guard", card = "sync",
      hint = "Puts back spells cleared by loading screens or spec bugs",
      tip = "Watches for action slots suddenly wiped by zoning, loading screens, or spec swaps and puts them back automatically out of combat without overwriting your edits." },
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat", card = "sync",
      hint = "Logs profile loads, saves, renames, and undos",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat when profiles are loaded, saved, updated, renamed, deleted, or undone." },
    { type = "action", label = "Save as new profile...", card = "sync", tip = "Saves your current bars under a new name.",
      when = function(_, ctx) return ctx.spec ~= nil end,
      run = function() local _, ui = Bars(); if ui and ui.AskSaveNew then ui.AskSaveNew() end end },
    -- Offered when the profile loaded on this spec has unsaved slot changes (e.g. while Auto-update is off).
    { type = "action", name = "Update", label = "Update", card = "sync", tip = "Updates this profile with the action slots you changed.",
      when = function(_, ctx)
        if not ctx.spec then return false end
        local name, changed = Helper.BarLayouts.Updatable(ctx.spec)
        return name ~= nil and changed > 0
      end,
      labelFn = function(_, ctx)
        local name, changed = Helper.BarLayouts.Updatable(ctx.spec)
        return ('Update "%s" (%d change%s)'):format(name, changed, changed == 1 and "" or "s")
      end,
      run = function(_, _, ctx) Helper.BarLayouts.UpdateActive(ctx.spec, (Helper.BarLayouts.Updatable(ctx.spec))) end },
    { type = "action", name = "Undo last load", label = "Undo last load", card = "sync",
      tip = "Puts your bars back as they were before the last load on this spec, keeping slots you changed since. Kept until logout or UI reload.",
      when = function(_, ctx) return ctx.spec ~= nil and Helper.BarLayouts.HasUndo(ctx.spec) end,
      labelFn = function(_, ctx) return ("Undo last load (%s)"):format(Helper.BarLayouts.SpecName(ctx.spec)) end,
      run = function(_, _, ctx) Helper.BarLayouts.Undo(ctx.spec) end },
    { type = "custom", render = "profiles", card = "lists", label = "Saved profiles",
      tip = "Your bar profiles. Load, copy, rename or delete them here." },
    { type = "toggle", key = "button", label = "Swap button", cmd = "button", card = "swap",
      hint = "Blue book button to quick-swap bar profiles",
      tip = "The blue book button that switches bar profiles. Alt-drag it to move it." },
    Direction(nil, { card = "swap", requires = "Swap button", when = function(db) return db.button == true end }),
    Word("Reset swap button", "button reset", "Puts the blue book swap button back where it started.",
      { card = "swap", requires = "Swap button", when = function(db) return db.button == true end }),
  },
  tips = {
    ["Load profile"] = "Puts this profile's spells, items and macros on your bars.",
    ["Copy..."] = "Saves a duplicate of a profile under a new name.",
    ["Rename..."] = "Gives a saved profile a new name.",
    ["Delete..."] = "Deletes a saved profile, after asking.",
  },
  apply = function()
    if Helper.BarUI and Helper.BarUI.Refresh then Helper.BarUI.Refresh() end
  end,
}

Declare{
  key = "maxSpells", title = "Spell ranks", oldTitle = "Max spell ranks", command = "spells", aliases = { "maxspells" },
  icon = "INV_Misc_Book_03", group = "Action bars", section = true, perChar = true,
  description = "Keeps your bars on the highest rank of each spell, and places new spells.",
  rowTip = "Keeps your action bars on the highest rank of each spell you know, and places newly learned spells in empty slots.",
  -- enabled: upgrade bar spells to the highest rank known. autoPlace: put newly learned spells in empty bar
  -- slots. placeFormBars: route form/stance-locked spells to their own bonus bar(s). blockGamePush stays on
  -- silently by default so switching specs doesn't re-push dropped spells.
  -- keepLowerMulti: keep lower ranks untouched when a higher rank of the same spell is also on the bars.
  -- keepRanks: [spellID] = label for specific downranked spells pinned individually.
  defaults = { enabled = true, autoPlace = true, placeFormBars = true, reportChanges = false, keepLowerMulti = true, keepRanks = {} },
  prefs = { "enabled", "autoPlace", "placeFormBars", "reportChanges", "keepLowerMulti", "keepRanks" },
  noReset = { keepRanks = true },
  status = function(db)
    return { db.enabled and "Upgrading bar spells" or "Rank upgrades off",
      db.autoPlace and "Places new spells" or "New spells manual" }
  end,
  statusChips = function(db)
    local kept = Count(db.keepRanks)
    return {
      { label = "Rank upgrades", value = db.enabled and "Active" or "Off", tone = db.enabled and "accent" or "dim" },
      { label = "New spells", value = db.autoPlace and "Auto-place" or "Manual", tone = db.autoPlace and "accent" or "dim" },
      { label = "Kept ranks", value = tostring(kept), tone = kept > 0 and "accent" or nil },
    }
  end,
  strip = function(db)
    local kept = Count(db.keepRanks)
    return {
      chips = {
        { label = "Rank upgrades", value = db.enabled and "Active" or "Off", tone = db.enabled and "accent" or "dim" },
        { label = "New spells", value = db.autoPlace and "Auto-place" or "Manual", tone = db.autoPlace and "accent" or "dim" },
        { label = "Kept ranks", value = tostring(kept), tone = kept > 0 and "accent" or nil },
      },
    }
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "upgrades", title = "Automatic Upgrades & Placement", kind = "gutter", tone = "violet" },
      { id = "chat", title = "Chat & Actions", kind = "gutter", tone = "sky" },
    },
    right = {
      {
        title = "Pinned Lower Ranks & Log",
        kind = "hub",
        tone = "violet",
        drop = "spell",
        jumpers = function(db)
          local kept = Count(db.keepRanks)
          local openMgr = function(tab)
            if Helper.MaxSpells and Helper.MaxSpells.OpenManager then Helper.MaxSpells.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenSpellRanks then Helper.Managers.OpenSpellRanks(tab) end
          end
          return {
            {
              label = "Pinned lower ranks",
              badge = tostring(kept),
              tone = kept > 0 and "violet" or "dim",
              tab = "pinned",
              tip = "Specific downranked spells pinned so they never auto-upgrade on your bars.",
              run = function() openMgr("pinned") end,
            },
            {
              label = "Lower ranks on bars",
              badge = "Browse",
              tone = "sky",
              tab = "onbars",
              tip = "Inspect lower-rank spells currently placed on your action bars and pin any you want to keep.",
              run = function() openMgr("onbars") end,
            },
            {
              label = "All spellbook lower ranks",
              badge = "Browse",
              tone = "dim",
              tab = "all",
              tip = "Browse every downranked spell in your spellbook to pin before placing it.",
              run = function() openMgr("all") end,
            },
            {
              label = "Spell upgrade log",
              badge = "Log",
              tone = "emerald",
              tab = "spells",
              tip = "Inspect recent automatic rank upgrades and new spell placements.",
              run = function()
                if Helper.Managers and Helper.Managers.OpenDiagnostics then Helper.Managers.OpenDiagnostics("spells") end
              end,
            },
          }
        end,
      },
    },
  },
  options = {
    { type = "toggle", key = "autoPlace", label = "Place new spells", cmd = "place", card = "upgrades",
      hint = "Puts brand-new spells in empty bar slots",
      tip = "Puts spells new to this character in empty bar slots. Spells you had before, or that come back with a spec switch, stay off." },
    { type = "toggle", key = "placeFormBars", label = "Place form/stance spells on their own bar", cmd = "formbars", card = "upgrades",
      sub = true, requires = "Place new spells",
      enabled = function(db) return db.autoPlace == true end,
      tip = "Places newly learned Druid form spells, Warrior stance spells, and any other form-locked spells whose form pages Bar 1 onto their own form/stance bar (and onto every matching bar for multi-form spells), and keeps unshifted Druid caster spells on your Caster bar even if trained while shifted." },
    { type = "toggle", key = "keepLowerMulti", label = "Keep lower ranks when higher rank is on bars", cmd = "multi", card = "upgrades",
      hint = "Only upgrades the highest rank when multiple ranks sit on bars",
      tip = "When the same spell appears on your bars at two or more different ranks (such as max-rank Healing Wave and Rank 4), only the highest rank on your bars upgrades." },
    { type = "toggle", key = "reportChanges", label = "Report in chat", card = "chat",
      hint = "Prints each automatic rank upgrade or placement",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat each time a bar slot is upgraded or a new spell is placed." },
    Word("Scan now", "scan", "Looks at your bars for lower spell ranks now.", { card = "chat" }),
  },
  apply = function(changed, db, command)
    if Helper.MaxSpells and Helper.MaxSpells.Apply then
      Helper.MaxSpells.Apply(changed)
    elseif command and changed.autoPlace then
      command(db.autoPlace and "place on" or "place off")
    end
  end,
}

-- World ---------------------------------------------------------------------------------------------------

local function QuestIcons()
  local list = {}
  for _, icon in ipairs(Helper.QuestMarkers and Helper.QuestMarkers.icons or {}) do
    list[#list + 1] = { icon.key, ("|T%s:16:16|t  %s"):format(icon.texture, icon.label) }
  end
  return list
end

Declare{
  key = "questKills", title = "Quest markers", command = "questkills",
  icon = "Ability_Hunter_SniperShot", group = "World", section = true,
  description = "Marks the mobs your quests still need, on their nameplates.",
  rowTip = "Marks nearby quest health bars, your selected target, and the distant quest creature under your pointer when its nameplate is available.",
  -- partyGuesses: in a group, also mark quest mobs the game won't tie to a quest (they may be a party member's).
  defaults = {
    enabled = true, kills = true, loot = true, showCount = true, targetOnly = false,
    killIcon = "sword", lootIcon = "bag", size = 22, placement = "above",
    partyGuesses = false, cursorHover = true,
  },
  prefs = { "enabled", "kills", "loot", "showCount", "targetOnly", "cursorHover", "partyGuesses", "killIcon", "lootIcon", "size",
    "placement" },
  status = function(db)
    local marks = (db.kills and db.loot) and "kill and loot objectives" or db.kills and "kill objectives" or db.loot and "loot sources" or "nothing"
    return { "Marks " .. marks .. (db.targetOnly and ", on your target only" or ""),
      db.partyGuesses and "In groups: includes party guesses" or "In groups: your quests only" }
  end,
  statusChips = function(db)
    local tracking = (db.kills and db.loot) and "Kills & loot" or db.kills and "Kills only" or db.loot and "Loot only" or "Nothing"
    return {
      { label = "Tracking", value = tracking, tone = (db.kills or db.loot) and "accent" or "dim" },
      { label = "Scope", value = db.targetOnly and "Target only" or "All nameplates" },
      { label = "Groups", value = db.partyGuesses and "Includes party guesses" or "Your quests only" },
    }
  end,
  layout = {
    split = 0.52,
    left = {
      { id = "mark", title = "What to Mark", kind = "gutter", tone = "emerald" },
      { id = "scope", title = "Scope & Party", kind = "gutter", tone = "sky" },
      {
        title = "Diagnostics",
        kind = "hub",
        tone = "emerald",
        jumpers = function()
          return {
            {
              label = "Inspect quest marker log",
              badge = "Log",
              tone = "emerald",
              tab = "quests",
              tip = "Opens the searchable Diagnostics & Reference window on the Quest marker log tab.",
              run = function()
                if Helper.Managers and Helper.Managers.OpenDiagnostics then Helper.Managers.OpenDiagnostics("quests") end
              end,
            },
          }
        end,
      },
    },
    right = {
      {
        id = "appearance",
        title = "Preview & Appearance",
        kind = "card",
        tone = "emerald",
        badge = function(db)
          local pos = (db and db.placement == "left") and "Left" or (db and db.placement == "right") and "Right" or "Above"
          return ("%s · %dpx"):format(pos, math.floor(FiniteNum(db and db.size, 22)))
        end,
      },
    },
  },
  options = {
    { type = "toggle", key = "kills", label = "Kill objectives", card = "mark",
      hint = "Marks creatures still needed for kill counts",
      tip = "Marks mobs you still need to kill for a quest." },
    { type = "toggle", key = "loot", label = "Loot sources", card = "mark",
      hint = "Marks creatures that drop needed quest items",
      tip = "Marks mobs that drop items your quests still need." },
    { type = "toggle", key = "showCount", label = "Remaining count", card = "mark",
      hint = "High-contrast badge showing remaining kills or drops",
      tip = "Shows a high-contrast badge on each marker with how many kills or loot items you still need." },
    { type = "toggle", key = "cursorHover", label = "Distant hover icon at cursor", card = "scope",
      hint = "Shows the quest icon above your cursor on distant hovers",
      tip = "Shows the quest icon above your pointer while hovering a distant, unselected creature." },
    { type = "toggle", key = "targetOnly", label = "Target only", card = "scope",
      hint = "Only marks your currently targeted creature",
      tip = "Restricts quest icons to the currently selected creature." },
    { type = "toggle", key = "partyGuesses", label = "Party guesses", card = "scope", caution = true,
      hint = "May mark mobs that belong to a party member's quest",
      tip = "In a group, also marks mobs that may be for a party member's quest (the game doesn't say whose)." },
    { type = "custom", render = "questSamples", card = "appearance", label = "Preview",
      tip = "How your quest icons look beside a nameplate." },
    { type = "choice", key = "killIcon", label = "Kill icon", card = "appearance", columns = 2, choices = QuestIcons,
      tip = "The icon shown by mobs you still need to kill." },
    { type = "choice", key = "lootIcon", label = "Loot icon", card = "appearance", columns = 2, choices = QuestIcons,
      tip = "The icon shown by mobs that drop items your quests still need." },
    { type = "slider", key = "size", label = "Icon size", min = 12, max = 40, card = "appearance",
      tip = "How big the quest icons are, in pixels." },
    { type = "choice", key = "placement", label = "Icon position", card = "appearance", columns = 3, tip = "Where the quest icon sits beside a nameplate.",
      choices = { { "left", "Left" }, { "right", "Right" }, { "above", "Above" } } },
    { type = "action", label = "Preview icons", tip = "Shows your chosen quest icons for a moment.", card = "appearance",
      run = function() if Helper.QuestMarkers and Helper.QuestMarkers.preview then Helper.QuestMarkers.preview() end end },
  },
  apply = function()
    if Helper.QuestMarkers and Helper.QuestMarkers.refresh then Helper.QuestMarkers.refresh() end
  end,
}

Declare{
  key = "talk", title = "Talk & quests", command = "talk",
  icon = "INV_Misc_Note_01", group = "World", section = true, perChar = true,
  description = "Skips NPC chat, accepts/turns in quests, and highlights the best vendor reward.",
  rowTip = "Separate switches for skipping NPC chat, auto-accepting NPC, shared party and soulbound item quests, auto-turning in finished quests, and badging the highest vendor-value reward choice. A strip on the dialog and quest windows flips the three main switches; hold Shift while you start talking to pause that time.",
  -- buttons: where the Skip talk / Accept / Turn in strip sits on the dialogue and quest windows.
  defaults = { enabled = true, skip = false, accept = false, turnIn = false, acceptGrey = true, acceptShared = false,
    acceptItems = true, rewardValue = true, chat = true, buttons = "top" },
  prefs = { "enabled", "skip", "accept", "turnIn", "acceptGrey", "acceptShared", "acceptItems", "rewardValue", "chat", "buttons" },
  status = function()
    return Helper.Talk and Helper.Talk.Status() or {}
  end,
  statusChips = function()
    return Helper.Talk and Helper.Talk.StatusChips and Helper.Talk.StatusChips() or {}
  end,
  layout = {
    split = 0.58,
    left = {
      { id = "dialog", title = "NPC Dialog & Turn-In", kind = "gutter", tone = "emerald" },
      { id = "accept", title = "Auto-Accept", kind = "gutter", tone = "gold" },
      { id = "chat", title = "Chat", kind = "gutter", tone = "violet" },
    },
    right = {
      {
        id = "appearance",
        title = "Dialog Strip Placement",
        kind = "card",
        tone = "sky",
        badge = function(db)
          if db.buttons == "bottom" then return "Below"
          elseif db.buttons == "hidden" then return "Hidden" end
          return "Above"
        end,
      },
      {
        kind = "tip",
        tipText = "Hold Shift while you start talking to an NPC to pause automation for that conversation. Key bindings for each switch live under Options > Keybindings > ReadyToWork.",
      },
    },
  },
  options = {
    { type = "toggle", key = "skip", label = "Skip talk", cmd = "skip", card = "dialog",
      hint = "Advances single-option NPC gossip automatically",
      tip = "Picks an NPC's only chat line for you (the speech-bubble icon), page after page, while nothing on the page waits on you: no quest to take, no finished quest to hand in. Vendor, trainer, flight, innkeeper and bank options are never picked." },
    { type = "toggle", key = "turnIn", label = "Auto-turn in quests", cmd = "turnin", card = "dialog", caution = true,
      hint = "Hands in finished quests without a reward choice",
      tip = "Hands in finished quests and takes the reward when there is no choice. With a choice of rewards, or a quest that costs gold, the window stays open for you." },
    { type = "toggle", key = "rewardValue", label = "Highlight best vendor reward", cmd = "reward", card = "dialog",
      hint = "Badges the highest vendor sell-price reward choice",
      tip = "When a quest offers a choice of rewards, badges the item with the highest vendor sell price (accounting for stack size)." },
    { type = "toggle", key = "accept", label = "Auto-accept quests", cmd = "accept", card = "accept", caution = true,
      hint = "Accepts NPC quests automatically (PvP quests still pause)",
      tip = "Automatically takes the quests an NPC or world object offers. Party-shared quests have their own switch below; quests that flag you for PvP are left for you." },
    { type = "toggle", key = "acceptGrey", label = "Include gray quests", cmd = "grey", card = "accept",
      sub = true, requires = "Auto-accept quests",
      enabled = function(db) return db.accept == true end,
      tip = "Also takes quests far below your level (gray in the list) when Auto-accept quests is on. Untick it to leave those for you." },
    { type = "toggle", key = "acceptShared", label = "Auto-accept shared party quests", cmd = "shared", card = "accept", caution = true,
      hint = "Accepts party-shared and escort quests automatically",
      tip = "Automatically accepts quests shared by party or raid members, including shared escort quests. Independent of Auto-accept quests; quests that flag you for PvP are still left for you." },
    { type = "toggle", key = "acceptItems", label = "Auto-accept soulbound quest items", cmd = "items", card = "accept", caution = true,
      hint = "Uses newly looted soulbound quest-starter items",
      tip = "Automatically uses and accepts newly looted soulbound items that begin a quest. Non-soulbound or tradeable items (such as Craftsman's Writs) are never auto-accepted." },
    { type = "toggle", key = "chat", label = "Report in chat", cmd = "chat", card = "chat",
      hint = "Logs accepted/turned-in quests and paused prompts",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "A chat line for each quest accepted or handed in, and when a window was left open for you (a reward to choose, a cost, PvP)." },
    { type = "choice", key = "buttons", label = "Buttons", card = "appearance", cmd = "buttons", columns = 3,
      tip = "Where the Skip talk, Accept and Turn in buttons sit on the dialog and quest windows.",
      choices = { { "top", "Above" }, { "bottom", "Below" }, { "hidden", "Hidden" } } },
  },
  apply = function()
    if Helper.Talk and Helper.Talk.Refresh then Helper.Talk.Refresh() end
  end,
}

Declare{
  key = "trainAll", title = "Train all", command = "train", aliases = { "trainer", "trainall" },
  icon = "INV_Misc_Book_07", group = "World", section = true,
  description = "Adds a one-click Train all bar to class and profession trainers.",
  rowTip = "Docks a Train all bar under class and profession trainers showing trainable count and total cost. Never trains automatically on open, and skips pet trainers and brand-new primary professions.",
  defaults = { enabled = true, reportChat = true },
  prefs = { "enabled", "reportChat" },
  status = function()
    local tr = Helper.TrainAll
    if tr and tr.IsOpen and tr.IsOpen() and tr.Scan then
      local scan = tr.Scan()
      if scan.isPet then
        return { "Paused on pet trainers", "Class & profession trainers active" }
      end
      if scan.affordable > 0 then
        return { ("%d trainable for %s"):format(scan.affordable,
          scan.affordableCost > 0 and Helper.Money(scan.affordableCost) or "Free"), "Click Train all on the trainer bar" }
      end
      return { "Nothing trainable at this trainer", "Skips pet trainers & new professions" }
    end
    return { "Adds Train all bar at trainers", "Skips pet trainers & new professions" }
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "trainer", title = "Trainer Bar", kind = "gutter", tone = "emerald" },
    },
    right = {
      {
        kind = "tip",
        tipText = "Safety guarantees: always requires clicking Train all — never trains automatically on open. Skips pet trainers (Pet Training Points) and brand-new primary professions.",
      },
    },
  },
  options = {
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat", card = "trainer",
      hint = "Prints a short count and total cost after training",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short summary line after Train all finishes showing how many spells or recipes were trained and total cost." },
  },
  apply = function()
    if Helper.TrainAll and Helper.TrainAll.Apply then Helper.TrainAll.Apply() end
  end,
}

Declare{
  key = "gather", title = "Gather tooltips", oldTitle = "Gathering skill", command = "gather",
  icon = "Trade_Herbalism", group = "World", section = true,
  description = "Shows required gathering skill on herb, ore, chest, pool, and corpse tooltips.",
  rowTip = "Hover a herb, ore vein, locked chest, fishing pool or skinnable corpse: by default its tooltip shows red warnings when your skill is too low, plus the compact sure-catch target (e.g. \"Sure catch at 75 · you 1\") on fishable pools below sure-catch. Turn on Show all skill levels for full details across all bands.",
  defaults = { enabled = true, mode = "auto", showAll = false, herbs = true, ore = true, corpses = true, chests = true, fishing = true },
  prefs = { "enabled", "mode", "showAll", "herbs", "ore", "corpses", "chests", "fishing" },
  status = function()
    return Helper.Gather and Helper.Gather.Status() or {}
  end,
  statusChips = function()
    return Helper.Gather and Helper.Gather.StatusChips and Helper.Gather.StatusChips() or {}
  end,
  strip = function()
    local raw = Helper.Gather and Helper.Gather.StatusChips and Helper.Gather.StatusChips() or {}
    local chips = {}
    for _, chip in ipairs(raw) do
      if chip.label ~= "Mode" and chip.label ~= "Showing" then
        chips[#chips + 1] = chip
      end
    end
    return { chips = chips }
  end,
  layout = {
    split = 0.57,
    left = {
      { id = "detection", title = "Detection & Detail", kind = "gutter", tone = "emerald" },
      {
        id = "nodes",
        title = "Tracked Node Types",
        kind = "gutter",
        tone = "gold",
        when = function(db) return db.mode == "custom" end,
      },
    },
    right = {
      {
        title = "Forever Gather Reference",
        kind = "hub",
        tone = "emerald",
        jumpers = function()
          return {
            {
              label = "Browse gather tables",
              badge = "Reference",
              tone = "emerald",
              tab = "gather",
              tip = "Opens the searchable Forever Gather Reference table (herbs, veins, locked chests, fishing pools, and zone skill bands).",
              run = function()
                if Helper.Managers and Helper.Managers.OpenDiagnostics then Helper.Managers.OpenDiagnostics("gather") end
              end,
            },
          }
        end,
      },
      {
        kind = "tip",
        tipText = "Default shows red warnings when your skill is too low plus the compact sure-catch target on fishable pools. Turn on Show all skill levels for orange/yellow/green/gray skill bands everywhere.",
      },
    },
  },
  options = {
    { type = "choice", key = "mode", label = "Show tooltips for", cmd = "mode", card = "detection", columns = 2,
      tip = "Auto detects your character's trained gathering skills (Herbalism, Mining, Skinning, Engineering, Lockpicking and Fishing) and only shows tooltips for those. Custom selection lets you toggle each kind manually below.",
      choices = {
        { "auto", "Auto (trained skills)" },
        { "custom", "Custom selection" },
      } },
    { type = "toggle", key = "showAll", label = "Show all skill levels", cmd = "all", card = "detection",
      hint = "Shows full orange, yellow, green, and gray bands everywhere",
      tip = "By default, tooltips show red lines when your skill is too low plus the compact sure-catch target on fishable pools below sure-catch. Turn this on for full details across red, orange, yellow, green, and gray bands everywhere." },
    { type = "toggle", key = "herbs", label = "Herbs", cmd = "herbs", card = "nodes",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Herb tooltips show the Herbalism they need, e.g. \"Herbalism 205 · you 190\"." },
    { type = "toggle", key = "ore", label = "Ore", cmd = "ore", card = "nodes",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Ore veins and deposits show the Mining they need." },
    { type = "toggle", key = "corpses", label = "Corpses", cmd = "corpses", card = "nodes",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "A corpse the game calls Skinnable (or that needs Herbalism, Mining or Engineering) shows how much skill it needs, worked out from its level." },
    { type = "toggle", key = "chests", label = "Locked chests", cmd = "chests", card = "nodes",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Locked chests and footlockers show the Lockpicking they need. Some chests of one name have different locks: then the range is shown." },
    { type = "toggle", key = "fishing", label = "Fishing pools", cmd = "fishing", card = "nodes",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Fishing pools show red warnings when your skill is too low, or a compact sure-catch target (\"Sure catch at 75 · you 1\") when fishable but below sure-catch." },
  },
}

Declare{
  key = "flight", title = "Flight timer", command = "flight",
  icon = "Ability_Mount_Gryphon_01", group = "World", section = true, position = "flight",
  frames = { flight = "Flight timer" },
  description = "Counts down to landing on flight paths, and learns each route's time.",
  defaults = { enabled = true, partyButton = true, showTotal = true, showRouteTime = true, times = {}, baseTimes = {}, pace = {} },
  prefs = { "enabled", "partyButton", "showRouteTime", "showTotal" },
  status = function(db)
    local seconds = db.totalSeconds or 0
    return { ("%d route%s timed"):format(Count(db.times), Count(db.times) == 1 and "" or "s"),
      FlightClock(seconds) .. " in the air" }
  end,
  statusChips = function(db)
    local seconds = db.totalSeconds or 0
    return {
      { label = "Routes timed", value = tostring(Count(db.times)) },
      { label = "Time in air", value = FlightClock(seconds), tone = seconds > 0 and "accent" or nil },
    }
  end,
  layout = {
    split = 0.55,
    left = {
      { id = "timer", title = "Timer & Flight Map", kind = "gutter", tone = "emerald" },
    },
    right = {
      {
        id = "appearance",
        title = "Preview & Placement",
        kind = "card",
        tone = "sky",
        frames = true,
      },
      {
        title = "Flight Routes",
        kind = "hub",
        tone = "emerald",
        badge = function(db) return FlightClock(db.totalSeconds or 0) end,
        jumpers = function(db)
          local learned = Count(db.times)
          local openMgr = function(tab)
            if Helper.Flight and Helper.Flight.OpenManager then Helper.Flight.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenFlightRoutes then Helper.Managers.OpenFlightRoutes(tab) end
          end
          return {
            {
              label = "Learned routes",
              badge = tostring(learned),
              tone = learned > 0 and "emerald" or "dim",
              tab = "learned",
              tip = "Routes you have timed yourself, separated by faction and Base vs. +20% Legacy speed.",
              run = function() openMgr("learned") end,
            },
            {
              label = "All bundled routes",
              badge = "Browse",
              tone = "sky",
              tab = "bundled",
              tip = "Search all bundled Forever flight paths and their base flight times.",
              run = function() openMgr("bundled") end,
            },
          }
        end,
      },
    },
  },
  options = {
    { type = "toggle", key = "partyButton", label = "ETA button", cmd = "party", card = "timer",
      hint = "One-click button to post your landing ETA to group chat",
      tip = "A chat button on the timer. Click it to send your ETA to your group's chat." },
    { type = "toggle", key = "showTotal", label = "Show lifetime flight time", card = "timer",
      hint = "Displays total time spent on flight paths",
      tip = "Shows on the timer how long you have spent on flight paths in all." },
    { type = "toggle", key = "showRouteTime", label = "Show route time at flight masters", card = "timer",
      hint = "Adds known duration to flight map destination tooltips",
      tip = "Adds each destination's known flight time to its tooltip on the flight map." },
    { type = "action", name = "Preview timer", label = "Preview timer", card = "appearance",
      labelFn = function()
        return Helper.Flight and Helper.Flight.IsPreviewing and Helper.Flight.IsPreviewing() and "Hide preview" or "Preview timer"
      end,
      tip = "Shows the timer so you can check or drag it into place. Hides automatically when you close Settings (or after 15 seconds).",
      run = function(_, command)
        if Helper.Flight and Helper.Flight.IsPreviewing and Helper.Flight.IsPreviewing() then
          Helper.Flight.HidePreview()
        else
          command("test")
        end
      end },
    Word("Reset position", "reset", "Puts the flight timer back where it started.", { name = "Reset timer position", card = "appearance" }),
  },
  apply = function()
    if Helper.Flight and Helper.Flight.RefreshOptions then Helper.Flight.RefreshOptions() end
  end,
}

-- Interface -----------------------------------------------------------------------------------------------

Declare{
  key = "minimapFan", title = "Minimap buttons", oldTitle = "Minimap fan", aliases = { "Minimap & fan" }, command = "fan",
  icon = "INV_Misc_Spyglass_03", group = "Interface", section = true,
  description = "Gathers other addons' minimap buttons into one clean fan and opens settings.",
  rowTip = "Gathers your addons' minimap buttons behind ReadyToWork's minimap button, which fans them out.",
  -- enabled: collect the minimap buttons into the fan (UI\Launcher.lua, was the addon Minimap Fan).
  defaults = { enabled = true, autoClose = true, angle = 180, ignored = {}, order = {}, pageSize = 15, style = "fan" },
  prefs = { "enabled", "autoClose", "angle", "ignored", "order", "pageSize", "style" },
  atomic = { order = true },
  noReset = { angle = true },
  status = function(db)
    local count = Helper.FanButtons and #Helper.FanButtons(true) or 0
    return { db.enabled and ("%d button%s in the fan"):format(count, count == 1 and "" or "s") or "Fan off: buttons stay on minimap",
      ("%d left on the minimap"):format(Count(db.ignored)) }
  end,
  statusChips = function(db)
    local count = Helper.FanButtons and #Helper.FanButtons(true) or 0
    return {
      chips = {
        { label = "In fan", value = db.enabled and tostring(count) or "Off", tone = db.enabled and "accent" or "dim" },
        { label = "On minimap", value = tostring(Count(db.ignored)) },
      },
      note = "Left-click: fan + Settings button · Right-click: settings",
    }
  end,
  layout = {
    split = 0.44,
    left = {
      { id = "orb", title = "Minimap Orb & Fan", kind = "gutter", tone = "sky" },
      {
        title = "Collected Buttons",
        kind = "hub",
        tone = "sky",
        jumpers = function(db)
          local count = Helper.FanButtons and #Helper.FanButtons(true) or 0
          local ign = Count(db.ignored)
          local openMgr = function(tab)
            if Helper.OpenMinimapManager then Helper.OpenMinimapManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenMinimapButtons then Helper.Managers.OpenMinimapButtons(tab) end
          end
          return {
            {
              label = "Buttons in fan",
              badge = tostring(count),
              tone = count > 0 and "sky" or "dim",
              tab = "fan",
              tip = "Addon minimap buttons currently gathered into the ReadyToWork fan.",
              run = function() openMgr("fan") end,
            },
            {
              label = "Left on minimap",
              badge = tostring(ign),
              tone = ign > 0 and "gold" or "dim",
              tab = "ignored",
              tip = "Buttons you unticked so they stay directly on the minimap ring.",
              run = function() openMgr("ignored") end,
            },
            {
              label = "Unloaded / stale",
              badge = "Prune",
              tone = "dim",
              tab = "stale",
              tip = "Saved button entries from disabled or removed addons you can clean up.",
              run = function() openMgr("stale") end,
            },
          }
        end,
      },
    },
    right = {
      {
        id = "appearance",
        title = "Fan Layout & Button Order",
        kind = "card",
        tone = "sky",
        badge = function(db)
          local style = (type(db and db.style) == "string" and db.style ~= "") and db.style or "fan"
          local ps = math.floor(FiniteNum(db and db.pageSize, 15))
          return (style:gsub("^%l", string.upper)) .. " · " .. tostring(ps) .. "/page"
        end,
      },
    },
  },
  options = {
    { type = "toggle", key = "enabled", feature = "minimap", label = "Show minimap button", card = "orb",
      hint = "Left-click for fan + Settings, right-click for Settings",
      tip = "ReadyToWork's minimap button. Hidden, the fan can't open; /rtw settings and the key bindings still work.",
      set = function(value, _, command) command(value and "on" or "off") end },
    { type = "toggle", key = "locked", feature = "minimap", label = "Lock minimap button", card = "orb",
      sub = true, requires = "Show minimap button",
      enabled = function(db) return db.enabled ~= false end,
      tip = "Stops the minimap button from being dragged around the minimap." },
    { type = "toggle", key = "autoClose", label = "Auto-close", card = "orb",
      hint = "Closes the fan shortly after your pointer leaves",
      tip = "Closes the fan shortly after the pointer leaves it.",
      set = function(value, db, command) if db and db.autoClose ~= value and command then command("autoclose") end end },
    Word("Rescan buttons", "scan", "Checks the minimap for newly created addon buttons.", { card = "orb" }),
    Word("Reset position", "reset", "Puts the minimap button back where it started on the minimap.", { name = "Reset fan position", card = "orb" }),
    { type = "custom", render = "fanEditor", card = "appearance", label = "Fan layout",
      tip = "How the fan opens, how many buttons a page holds, and their order." },
  },
  apply = function(changed)
    if Helper.RefreshFan then Helper.RefreshFan(changed.angle) end
  end,
}

-- ReadyToWork's minimap button (UI\Launcher.lua). Its options are on the Minimap & fan page.
Declare{
  key = "minimap", title = "Minimap button", command = "minimap",
  defaults = { enabled = true, locked = false },
  prefs = { "enabled", "locked" },
  apply = function()
    if Helper.RefreshLauncher then Helper.RefreshLauncher() end
  end,
}

Declare{
  key = "general", title = "General settings", oldTitle = "General",
  icon = "INV_Misc_Gear_01", section = true,
  description = "Moving ReadyToWork's frames, key bindings, chat reports and character copies.",
  -- hints: [positions key] = true once that frame's one-line hint was shown.
  defaults = { hints = {}, quietChat = false },
  prefs = { "quietChat" },
  status = function()
    local count = 0
    for _ in pairs(Helper.Frames and Helper.Frames.Movable() or {}) do count = count + 1 end
    return { ("%d movable frames"):format(count), "Key bindings under Options > Keybindings > ReadyToWork" }
  end,
  statusChips = function()
    local count = 0
    for _ in pairs(Helper.Frames and Helper.Frames.Movable() or {}) do count = count + 1 end
    return {
      { label = "Movable frames", value = tostring(count), tone = "accent" },
    }
  end,
  layout = {
    split = 0.55,
    left = {
      { id = "controls", title = "Global Controls", kind = "gutter", tone = "emerald" },
    },
    right = {
      {
        title = "Character Settings",
        kind = "hub",
        tone = "sky",
        intro = "Copy per-character helper settings and item lists from another character on this account, or prune old characters.",
        jumpers = function()
          local list = Helper.Characters and Helper.Characters.List and Helper.Characters.List() or {}
          local total = #list
          local realmName = type(GetRealmName) == "function" and GetRealmName() or nil
          local sameRealm = 0
          if realmName then
            for _, entry in ipairs(list) do
              if entry.realm == realmName then sameRealm = sameRealm + 1 end
            end
          end
          local openMgr = function(tab)
            if Helper.Characters and Helper.Characters.OpenManager then Helper.Characters.OpenManager(tab)
            elseif Helper.Managers and Helper.Managers.OpenCharacters then Helper.Managers.OpenCharacters(tab) end
          end
          local out = {
            {
              label = "Copy or clean up characters",
              badge = tostring(total),
              tone = total > 0 and "sky" or "dim",
              tab = "all",
              tip = "Opens the searchable Characters Copy & Cleanup Manager to selectively copy per-character helpers or delete old character data.",
              run = function() openMgr("all") end,
            },
          }
          if sameRealm > 0 then
            out[#out + 1] = {
              label = "Same realm characters",
              badge = tostring(sameRealm),
              tone = "emerald",
              tab = "realm",
              tip = "Filter directly to other characters on your current realm.",
              run = function() openMgr("realm") end,
            }
          end
          return out
        end,
      },
      {
        kind = "tip",
        tipText = "Move frames outlines every RTW frame so you can drag to move, scroll to resize, or right-click to reset. Alt-drag moves and Alt-scroll resizes any frame anytime.",
      },
    },
  },
  options = {
    { type = "toggle", key = "quietChat", label = "Mute routine chat reports", card = "controls", caution = true,
      hint = "Silences routine summaries from every helper at once",
      tip = "Silences automatic chat summaries from every helper at once. Slash command replies and warnings still print." },
    { type = "action", label = "Move frames", card = "controls",
      tip = "Outlines every ReadyToWork frame so you can drag to move, scroll to resize, or right-click to reset.",
      run = function()
        if Helper.OpenMoveFrames then Helper.OpenMoveFrames() elseif Helper.commands.unlock then Helper.commands.unlock() end
      end },
    { type = "action", label = "Key bindings", card = "controls",
      tip = "Opens the game's key bindings, where ReadyToWork's are under ReadyToWork.",
      run = function() if Helper.OpenKeyBindings then Helper.OpenKeyBindings() end end },
    { type = "action", label = "Introduction", card = "controls",
      tip = "Re-opens the ReadyToWork introduction and quick tour.",
      run = function() if Helper.ShowIntro then Helper.ShowIntro() end end },
    { type = "action", label = "Reset positions", card = "controls", danger = true,
      tip = "Resets every ReadyToWork frame back to its default position and scale.",
      run = function() Helper.ResetPositions() end },
  },
}
