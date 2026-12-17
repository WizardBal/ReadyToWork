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

local function FlightClock(seconds)
  if Helper.Flight and Helper.Flight.TotalClock then return Helper.Flight.TotalClock(seconds) end
  seconds = math.max(0, math.floor((seconds or 0) + 0.5))
  local hours = math.floor(seconds / 3600)
  local minutes = math.floor((seconds % 3600) / 60)
  return ("%02d:%02d:%02d"):format(hours, minutes, seconds % 60)
end

local function VendorTotals(db)
  if Helper.Vendor and Helper.Vendor.TodayTotals then return Helper.Vendor.TodayTotals(db) end
  local today = type(date) == "function" and date("%Y-%m-%d") or "today"
  if type(db.today) == "table" and db.today.day == today then
    return db.today.items or 0, db.today.copper or 0, db.today.repaired or 0
  end
  local items, copper, repaired = 0, 0, 0
  for _, entry in ipairs(db.log or {}) do
    if type(entry) == "table" and entry.t and type(date) == "function" and date("%Y-%m-%d", entry.t) == today then
      if entry.items then items, copper = items + entry.items, copper + (entry.copper or 0) end
      if entry.repair then repaired = repaired + entry.repair end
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
  local option = { type = "action", label = label, tip = tip, run = function(_, command) command(word) end }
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
  local n = Count(db.included)
  return {
    chips = VendorChips(db),
    action = {
      label = n > 0 and ("Manage vendor items (%d)"):format(n) or "Manage vendor items",
      style = "primary",
      tip = "Opens the searchable, paginated Auto-vendor Items Manager to search, filter by White/Green/In bags, pick from bags, preview sales, or clear remembered items.",
      run = function()
        if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager() end
      end,
    },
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
  columns = { left = { "behaviour" }, right = { "lists" }, split = 0.45 },
  cardTitles = { lists = "Remembered items" },
  openCards = { lists = true },
  cardSummary = {
    lists = function(db)
      local n = Count(db.included)
      return n > 0 and ("%d %s"):format(n, n == 1 and "item" or "items") or "None · click to add"
    end,
  },
  options = {
    { type = "toggle", key = "repair", label = "Repair at vendors", cmd = "repair",
      tip = "Repairs all your gear when a vendor that can repair opens. Hold Shift while opening the vendor to skip it once." },
    { type = "toggle", key = "repairGuild", label = "Use guild funds first", cmd = "repair guild",
      sub = true, requires = "Repair at vendors",
      enabled = function(db) return db.repair == true end,
      tip = "Pays for repairs from the guild bank when you may withdraw enough; otherwise from your own gold." },
    { type = "toggle", key = "reportChat", label = "Report in chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what was repaired and sold at each vendor visit." },
    { type = "action", label = "Vendor log", card = "lists", header = true,
      tip = "Opens the searchable, paginated Vendor activity log (sales, repairs, and buybacks).",
      run = function()
        if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager("log") end
      end },
    { type = "custom", render = "vendorItems", card = "lists", label = "Remembered items",
      tip = "White or green items sold with your grays. Drop an item from your bags here, or choose from your bags." },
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
    return { ("Opens: %s"):format(labels[db.which] or db.which or "?"),
      db.keepFree and db.keepFree > 0 and ("Keeps %d free slot%s"):format(db.keepFree, db.keepFree == 1 and "" or "s")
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
    local n = Count(db.skip)
    return {
      chips = {
        { label = "Waiting", value = tostring(waiting), tone = waiting > 0 and "accent" or nil },
        { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
        { label = "Never opened", value = tostring(n) },
      },
      action = {
        label = n > 0 and ("Manage containers (%d)"):format(n) or "Manage containers",
        style = "primary",
        tip = "Opens the searchable Auto-open Containers Manager to manage skipped containers, inspect bag containers, and retry failed opens.",
        run = function()
          if Helper.Opener and Helper.Opener.OpenManager then Helper.Opener.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenAutoOpen then Helper.Managers.OpenAutoOpen() end
        end,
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
  cardTitles = { lists = "Never open" },
  columns = { left = { "behaviour" }, right = { "lists" }, split = 0.48 },
  openCards = { lists = true },
  cardSummary = {
    lists = function(db)
      local n = Count(db.skip)
      return n > 0 and ("%d skipped"):format(n) or "None · click to pick"
    end,
  },
  options = {
    { type = "choice", key = "which", label = "Which containers",
      tip = "Which containers open by themselves: only clams, white and gray containers, or all of them.",
      choices = function()
        local labels = Helper.Opener.WhichLabels()
        return { { "clams", labels.clams }, { "common", labels.common }, { "all", labels.all } }
      end,
      set = function(value, _, command) command(value) end },
    { type = "slider", key = "keepFree", label = "Keep free bag slots", min = 0, max = 10, cmd = "free",
      tip = "Opens containers only while at least this many bag slots are free, so the loot has room." },
    { type = "toggle", key = "chat", label = "Report in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what was opened." },
    { type = "action", label = "Manage all...", card = "lists", header = true, noEdit = true,
      tip = "Opens the searchable Auto-open Containers Manager.",
      run = function()
        if Helper.Opener and Helper.Opener.OpenManager then Helper.Opener.OpenManager()
        elseif Helper.Managers and Helper.Managers.OpenAutoOpen then Helper.Managers.OpenAutoOpen() end
      end },
    { type = "build", label = "Never open", card = "lists",
      tip = "Containers that are never opened by themselves. Tick one to leave it closed.",
      build = function(root, db, _, _, kit)
        local opener = Helper.Opener
        local never = kit.Submenu(root, "Never open")
        local entries, seen = {}, {}
        local function sortKey(text)
          if type(text) ~= "string" then return "" end
          local p = text:match("|h%[(.-)%]|h") or text
          p = p:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
          return p:lower()
        end
        for itemID, link in pairs(db.skip) do
          seen[itemID] = true
          local label = type(link) == "string" and link or ("item " .. itemID)
          entries[#entries + 1] = { id = itemID, link = link, label = label, skipped = true, sort = sortKey(label) }
        end
        for itemID, link in pairs(opener.Openable()) do
          if not seen[itemID] then
            seen[itemID] = true
            local label = link or ("item " .. itemID)
            entries[#entries + 1] = { id = itemID, link = link, label = label, skipped = false, sort = sortKey(label) }
          end
        end
        table.sort(entries, function(a, b)
          if a.skipped ~= b.skipped then return a.skipped end
          if a.sort ~= b.sort then return a.sort < b.sort end
          return a.id < b.id
        end)
        if #entries == 0 then
          never:CreateButton("No containers in your bags.")
          return
        end
        local limit = root.settingsWindow and math.min(#entries, 5) or #entries
        for i = 1, limit do
          local e = entries[i]
          kit.Check(never, e.label, function() return db.skip[e.id] ~= nil end, function()
            opener.SetSkip(e.id, e.link, db.skip[e.id] == nil)
          end)
        end
        if root.settingsWindow and #entries > 5 then
          local more = never:CreateButton("")
          more.total = #entries
          more.noun = "containers"
          more.openManager = function()
            if Helper.Opener and Helper.Opener.OpenManager then Helper.Opener.OpenManager()
            elseif Helper.Managers and Helper.Managers.OpenAutoOpen then Helper.Managers.OpenAutoOpen() end
          end
        end
      end },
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
  alert = function(db)
    if not db.always and Helper.FastLoot and Helper.FastLoot.GameAutoLootOn and not Helper.FastLoot.GameAutoLootOn() then
      return {
        tone = "warn",
        text = "WoW's built-in Auto Loot is off — Fast loot only runs while holding Shift unless you turn it on.",
        actionOption = "Enable WoW Auto Loot",
      }
    end
  end,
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
      tip = "Hides the brief loot window flash when everything can be picked up at once. Automatically shows the window if bags are full, a slot is locked, or an item needs confirmation." },
    { type = "toggle", key = "always", label = "Auto-loot even when WoW Auto Loot is off", cmd = "always",
      tip = "Fast-loots automatically even if the game's Auto Loot setting is switched off. Hold your Auto Loot key (Shift by default) to open the loot window normally." },
    { type = "note", text = "Hold your Auto Loot key (Shift by default) while looting to open the loot window normally. Bind-on-Pickup prompts, locked slots, and items that don't fit in full bags always show the loot window." },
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
    for _, run in ipairs(runs) do
      for _, item in ipairs(type(run) == "table" and type(run.items) == "table" and run.items or {}) do
        total = total + 1
        if type(item) == "table" and item.winnerIsMe then won = won + 1 end
      end
    end
    local latest = (type(h.dungeon) == "string" and h.dungeon ~= "" and h.dungeon)
      or (type(runs[1]) == "table" and runs[1].dungeon) or nil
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

local function LootRollChips(db)
  local dungeon, runCount, total, won = LootRollStats(db)
  local ruleCount = LootRollRuleCount(db)
  return {
    { label = "Style", value = db.highContrast and "High contrast" or "Modern", tone = "accent" },
    { label = "Auto rules", value = tostring(ruleCount), tone = ruleCount > 0 and "accent" or "dim" },
    { label = "Latest run", value = dungeon or "None yet", tone = dungeon and "accent" or "dim" },
    { label = "Runs", value = ("%d / 10"):format(runCount), tone = runCount > 0 and "accent" or "dim" },
    { label = "Won / rolled", value = ("%d / %d"):format(won, total), tone = total > 0 and "accent" or "dim" },
  }
end

local function LootRollStrip(db)
  local n = LootRollRuleCount(db)
  return {
    chips = LootRollChips(db),
    toggle = {
      key = "historyDrawer",
      label = "History drawer",
      tip = "Shows a compact collapsible loot history rail docked to any screen edge and silences loot rolls from chat (turn off to use compact expandable rolls with hover in chat). Right-click its tab to flip sides or change expand direction; left-click any drop card to expand Auto-Columnar rolls; right-click any drop card for Auto-Greed/Pass.",
    },
    action = {
      label = n > 0 and ("Manage auto-rules (%d)"):format(n) or "Manage auto-rules",
      style = "primary",
      tip = "Opens the searchable, paginated Auto-roll Rules Manager to add, search, filter, toggle, or clear per-character Auto-Greed and Auto-Pass rules.",
      run = function()
        if Helper.LootRoll and Helper.LootRoll.OpenRulesManager then Helper.LootRoll.OpenRulesManager() end
      end,
    },
  }
end

Declare{
  key = "lootRoll", title = "Loot rolls",
  aliases = { "rolls", "roll", "lootroll", "lootrolls", "rules", "auto rules", "drawer", "loot drawer", "history drawer", "world loot", "Loot roll", "Accessible loot rolls", "Dungeon loot rolls" },
  command = "rolls",
  icon = "INV_Misc_Dice_01", group = "Bags & Vendors", section = true, perChar = true, position = "lootRoll",
  frames = { lootRoll = "Loot roll window", lootRollDrawer = "Loot history drawer" },
  frameFilter = function(key, db) return key ~= "lootRollDrawer" or db.historyDrawer == true end,
  description = "Modern loot roll cards anywhere with BoP auto-confirm, Auto-Greed/Pass rules, High-Contrast mode, and 10-run history.",
  rowTip = "Replaces Blizzard's group loot popups anywhere (dungeons, raids, open world) with clean, wide Need / Greed / Pass cards, automatic BoP roll confirmation, per-character Auto-Greed / Auto-Pass item rules, an in-window High-Contrast (Accessibility) toggle, and collapsible 10-run dungeon & raid roll history.",
  defaults = { enabled = false, autoConfirm = true, reportChat = true, compactChat = true, compactChatScope = "general", compactChatHideLooted = true, historyDrawer = false, drawerEdge = "left", drawerOnLoot = "toast", drawerWidth = 420, drawerPinned = false, autoRules = {}, highContrast = false, clickGrace = true, buttonSize = 48, maxVisible = 3, growDirection = "up", showTimerText = true, keybinds = true, history = {} },
  prefs = { "enabled", "autoConfirm", "reportChat", "compactChat", "compactChatScope", "compactChatHideLooted", "historyDrawer", "drawerEdge", "drawerOnLoot", "drawerWidth", "drawerPinned", "autoRules", "highContrast", "clickGrace", "buttonSize", "maxVisible", "growDirection", "showTimerText", "keybinds" },
  status = function(db)
    local dungeon, runCount, total = LootRollStats(db)
    local ruleCount = LootRollRuleCount(db)
    local skin = db.highContrast and "High contrast" or "Modern"
    return {
      ("%s · %dpx · %d %s"):format(skin, db.buttonSize or 48, ruleCount, ruleCount == 1 and "auto rule" or "auto rules"),
      runCount > 0 and ("%d %s · %d %s"):format(runCount, runCount == 1 and "run" or "runs", total, total == 1 and "roll" or "rolls")
        or (dungeon and (dungeon .. ": 0 rolls") or "No dungeon or raid rolls yet"),
    }
  end,
  statusChips = LootRollChips,
  strip = LootRollStrip,
  cardOrder = { "behaviour", "appearance", "drawer", "lists" },
  columns = { left = { "behaviour", "appearance" }, right = { "drawer", "lists" }, split = 0.48 },
  cardTitles = { appearance = "Style, layout & position", drawer = "Loot history drawer", lists = "Dungeon & raid history" },
  openCards = { appearance = true, lists = true },
  cardSummary = {
    appearance = function(db)
      local skin = db.highContrast and "High contrast" or "Modern"
      return ("%s · %dpx · %d visible · grow %s"):format(skin, db.buttonSize or 48, db.maxVisible or 3, db.growDirection or "up")
    end,
    lists = function(db)
      local _, runCount, total = LootRollStats(db)
      if runCount == 0 and total == 0 then return "No dungeon or raid rolls yet" end
      return ("%d %s · %d %s"):format(runCount, runCount == 1 and "run" or "runs", total, total == 1 and "roll" or "rolls")
    end,
  },
  options = {
    { type = "toggle", key = "autoConfirm", label = "Auto-confirm Bind on Pickup rolls", cmd = "confirm",
      tip = "Automatically accepts Blizzard's Bind on Pickup confirmation popup when you roll Need or Greed so rolls go straight through." },
    { type = "toggle", key = "reportChat", label = "Report auto-rolls in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short chat line when an item on your Auto-roll rules list is automatically Greeded or Passed." },
    { type = "toggle", key = "compactChat", label = "Compact loot rolls in chat", cmd = "compact",
      tip = "Used whenever the Dockable loot history drawer is off: replaces multi-line roll spam in chat with one summary line showing the winner's roll vs yours, plus a clickable [+ N] link to expand or collapse everyone's rolls in place (and hover to preview). When the drawer is on, loot rolls are silenced from chat and shown in the drawer instead." },
    { type = "choice", key = "compactChatScope", label = "Compact chat tabs", cmd = "compactscope", columns = 2,
      choices = { { "general", "General only" }, { "all", "All tabs" } },
      when = function(db) return db.compactChat ~= false or db.historyDrawer == true end,
      tip = "General only compacts (or silences when the drawer is on) your main General chat tab while leaving any dedicated Loot tab untouched. All tabs applies to every chat window that displays Loot messages." },
    { type = "toggle", key = "compactChatHideLooted", label = "Hide duplicate loot line after win", cmd = "compactloot",
      when = function(db) return db.compactChat ~= false or db.historyDrawer == true end,
      tip = "Hides the immediate follow-up 'X receives loot: [Item]' line right after a won roll. Regular non-roll loot (cloth, coins, quest drops) is always shown." },
    { type = "note", text = "Dockable loot history drawer is ON — loot rolls are hidden from chat and shown in the drawer instead. Turn the drawer off to use compact rolls in chat.",
      when = function(db) return db.historyDrawer == true end },
    { type = "note", text = "Shift-click Auto (Always Greed) or Alt-click Auto (Always Pass) on any roll card, right-click Roll history, or click Manage auto-rules above." },
    { type = "slider", key = "maxVisible", label = "Visible roll cards", cmd = "max",
      min = 1, max = 6, step = 1,
      tip = "How many roll cards stack on screen at once. Extra simultaneous drops wait in a queue with a '+N more waiting' banner." },
    { type = "toggle", key = "clickGrace", label = "Accidental-click guard (0.6s)", cmd = "grace",
      tip = "Briefly locks roll buttons for 0.6 seconds when a new roll card appears so a sudden drop cannot be misclicked mid-combat." },
    { type = "toggle", key = "showTimerText", label = "Countdown text", cmd = "timer",
      tip = "Shows remaining seconds on each roll card alongside the countdown bar." },
    { type = "toggle", key = "keybinds", label = "Enable keybinds", cmd = "keybinds",
      tip = "Lets your Need, Greed and Pass keybinds roll on item #1 in the queue. Turn off to pause keybinds without clearing your keys." },
    { type = "custom", render = "lootRollBinds", card = "behaviour", label = "Roll keybinds",
      when = function(db) return db.keybinds ~= false end,
      tip = "Click a slot and press a key (or modifier + key) to bind it for item #1 in the queue. Right-click to clear." },
    { type = "toggle", key = "highContrast", label = "High-contrast mode (Accessibility)", cmd = "contrast", card = "appearance",
      tip = "Switches roll cards from Modern Obsidian to oversized high-contrast accessibility styling with bold borders and 24-96px button scaling. You can also toggle this directly inside any loot roll card." },
    { type = "slider", key = "buttonSize", label = "Roll button size (px)", cmd = "size", card = "appearance",
      min = 24, max = 96, step = 4,
      tip = "Controls card and button sizing (24-96px) in both Modern and High-Contrast styles. Use Preview rolls to tune live in town." },
    { type = "choice", key = "growDirection", label = "Stack direction", cmd = "grow", card = "appearance", columns = 2,
      choices = { { "up", "Upward" }, { "down", "Downward" } },
      tip = "Which way additional simultaneous roll cards stack from the anchor." },
    { type = "action", name = "Preview rolls", label = "Preview rolls", card = "appearance", header = true,
      labelFn = function()
        return Helper.LootRoll and Helper.LootRoll.IsPreviewing and Helper.LootRoll.IsPreviewing() and "Hide preview" or "Preview rolls"
      end,
      tip = "Hides Settings and opens live preview rolls with floating controls for High-Contrast mode, button size, visible cards, and stack direction. Click Done or press Escape to return to Settings.",
      run = function(_, command)
        if Helper.LootRoll and Helper.LootRoll.IsPreviewing and Helper.LootRoll.IsPreviewing() then
          Helper.LootRoll.HidePreview()
        elseif Helper.OpenLootRollPreview then
          Helper.OpenLootRollPreview()
        else
          command("test")
        end
      end },
    Word("Reset position", "reset", "Puts the loot roll window back where it started.", { name = "Reset loot roll position", card = "appearance" }),
    { type = "action", label = "Browse history", card = "lists", header = true, noEdit = true,
      tip = "Opens the searchable, paginated Loot roll history browser across all 10 saved dungeon & raid runs plus World Loot.",
      run = function()
        if Helper.LootRoll and Helper.LootRoll.OpenHistoryManager then Helper.LootRoll.OpenHistoryManager()
        elseif Helper.Managers and Helper.Managers.OpenLootHistory then Helper.Managers.OpenLootHistory() end
      end },
    { type = "action", label = "Preview toast", card = "drawer", header = true, noEdit = true,
      when = function(db) return db.historyDrawer == true end,
      tip = "Tucks the drawer and shows 2 sample translucent ghost roll notifications so you can see how they appear and fade out.",
      run = function()
        if Helper.LootRollDrawer and Helper.LootRollDrawer.TestGhostToast then
          Helper.LootRollDrawer.TestGhostToast()
        end
      end },
    { type = "choice", key = "drawerEdge", label = "Drawer dock edge", cmd = "drawer", card = "drawer", columns = 4,
      choices = { { "left", "Left" }, { "right", "Right" }, { "top", "Top" }, { "bottom", "Bottom" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Screen edge where the loot drawer handle docks and which direction it expands. You can also right-click the handle at any time to flip or switch edges." },
    { type = "choice", key = "drawerOnLoot", label = "On new loot", card = "drawer", columns = 3,
      choices = { { "toast", "Ghost toast" }, { "expand", "Full drawer" }, { "badge", "Badge only" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Ghost toast peeks translucent notification cards for the 1-3 drops that just resolved and fades them out after 5s (hover pauses fade & shows all rolls; click opens the drawer). Full drawer slides open the full history panel. Badge only stays tucked with a NEW indicator on the handle." },
    { type = "choice", key = "drawerWidth", label = "Drawer width & columns", card = "drawer", columns = 3,
      choices = { { 360, "1 col (360)" }, { 420, "2 cols (420)" }, { 540, "3 cols (540)" } },
      when = function(db) return db.historyDrawer == true end,
      tip = "Controls drawer panel width and Auto-Columnar density (1, 2, or 3 roll columns)." },
    { type = "custom", render = "lootRollRules", card = "lists", label = "Auto-roll rules",
      tip = "Per-character items set to Always Greed or Always Pass." },
    { type = "custom", render = "lootRollHistory", card = "lists", label = "Roll history",
      tip = "Rolls from your last 10 dungeons and raids, newest to oldest. Open-world rolls still use the roll window without cluttering history." },
  },
  apply = function(changed)
    if Helper.LootRoll and Helper.LootRoll.Apply then Helper.LootRoll.Apply(changed) end
    if Helper.LootRollDrawer and Helper.LootRollDrawer.Apply then Helper.LootRollDrawer.Apply(changed) end
  end,
}

Declare{
  key = "mailbox", title = "Mailbox", aliases = { "mail" }, command = "mail",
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
    local keep = db.keepFree or 0
    return {
      keep > 0 and ("Keeps %d free bag slot%s"):format(keep, keep == 1 and "" or "s")
        or "Collects until bags are full (gold always collected)",
      ("%d recent recipient%s saved"):format(#(db.recent or {}), #(db.recent or {}) == 1 and "" or "s"),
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
    chips[#chips + 1] = {
      label = "Free-slot reserve",
      value = (db.keepFree or 0) > 0 and tostring(db.keepFree) or "0 (none)",
    }
    chips[#chips + 1] = { label = "Known alts", value = tostring(alts) }
    chips[#chips + 1] = { label = "Recent", value = tostring(#(db.recent or {})) }
    return chips
  end,
  strip = function()
    local mail = Helper.Mailbox
    local chips = {}
    if mail and mail.IsOpen and mail.IsOpen() then
      local sum = mail.Summary and mail.Summary() or { gold = 0, stacks = 0 }
      chips[#chips + 1] = { label = "Inbox gold", value = sum.gold > 0 and Helper.Money(sum.gold) or "None",
        tone = sum.gold > 0 and "accent" or "dim" }
      chips[#chips + 1] = { label = "Attachments",
        value = sum.stacks > 0 and ("%d stack%s"):format(sum.stacks, sum.stacks == 1 and "" or "s") or "None",
        tone = sum.stacks > 0 and "accent" or "dim" }
    end
    return {
      chips = chips,
      action = {
        label = "Manage recipients",
        style = "primary",
        tip = "Opens the searchable Mailbox Recipients Manager to add Favorites (with Forever two-word names), inspect same-faction alts, or clear recent recipients.",
        run = function()
          if Helper.Mailbox and Helper.Mailbox.OpenManager then Helper.Mailbox.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenMailbox then Helper.Managers.OpenMailbox() end
        end,
      },
    }
  end,
  cardTitles = { lists = "Recipients" },
  columns = { left = { "behaviour" }, right = { "lists" }, split = 0.46 },
  openCards = {
    lists = function(db)
      local alts = Helper.Characters and Helper.Characters.List and #Helper.Characters.List() or 0
      return MailRecentCount(db) > 0 or alts > 0
    end,
  },
  cardSummary = {
    lists = function(db)
      local r = MailRecentCount(db)
      local a = Helper.Characters and Helper.Characters.List and #Helper.Characters.List() or 0
      return ("%d recent · %d %s"):format(r, a, a == 1 and "alt" or "alts")
    end,
  },
  options = {
    { type = "slider", key = "keepFree", label = "Keep free bag slots", min = 0, max = 10, cmd = "free",
      tip = "Stops taking item attachments once only this many bag slots remain free. Gold is still collected even with full bags." },
    { type = "toggle", key = "altPicker", label = "Show Alts & Recent picker on Send Mail", cmd = "alts",
      tip = "Adds a quick dropdown button next to the To box on Send Mail to fill in any character on your account or a recent recipient." },
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short summary line after a batch finishes showing how much gold and how many items were collected." },
    { type = "custom", render = "mailRecipients", card = "lists", label = "Recipients",
      tip = "People you have recently mailed (remove entries individually) and characters on your account." },
    { type = "action", label = "Clear recent recipients", danger = true, card = "lists",
      when = function(db) return MailRecentCount(db) > 0 end,
      tip = "Forgets recently mailed names (your own account characters stay in the list).",
      run = function(_, command) command("clearrecent") end },
    { type = "note", text = "100% zero-loss safe: Mailbox never deletes or returns mail, never auto-sends, and always skips CoD and GM messages." },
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
  -- mode "full": the button shows when `freeSlots` or fewer bag slots are free; "always": whenever there is
  -- something to destroy. mageWater and mageFood: offer conjured mage water and food. keep: item IDs never
  -- to offer. included: any bag items dropped onto the button (offered first). click "fan": the button fans
  -- out up to `fanSize` choices, cheapest first; "destroy": it destroys the cheapest at once.
  defaults = {
    enabled = true, mode = "full", freeSlots = 2,
    mageWater = true, mageFood = true, direction = "auto", keep = {}, included = {},
    click = "fan", fanSize = 8, reportDestroyed = true,
  },
  prefs = { "enabled", "mode", "freeSlots", "mageWater", "mageFood", "direction", "keep",
    "included", "click", "fanSize", "reportDestroyed" },
  status = function(db)
    return { db.mode == "always" and "Shows whenever there is junk"
        or ("Shows with %d or fewer bag slots free"):format(db.freeSlots or 2),
      ("%d protected · %d included by hand"):format(Count(db.keep), Count(db.included)) }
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
  strip = function(db)
    local k, inc = Count(db.keep), Count(db.included)
    local total = k + inc
    return {
      chips = {
        { label = "Protected", value = tostring(k), tone = k > 0 and "accent" or nil },
        { label = "Included", value = tostring(inc), tone = inc > 0 and "warn" or nil },
        { label = "Free slots", value = tostring(Helper.FreeSlots and Helper.FreeSlots() or 0) },
      },
      action = {
        label = total > 0 and ("Manage destroy lists (%d)"):format(total) or "Manage destroy lists",
        style = "primary",
        tip = "Opens the searchable, paginated Quick Destroy Manager to protect/include items, pick from bags, or inspect the destroy queue.",
        run = function()
          if Helper.Destroy and Helper.Destroy.OpenManager then Helper.Destroy.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenQuickDestroy then Helper.Managers.OpenQuickDestroy() end
        end,
      },
    }
  end,
  cardTitles = { lists = "Protected & included" },
  columns = { left = { "behaviour" }, right = { "appearance", "lists" }, split = 0.48 },
  openCards = { lists = true, appearance = true },
  cardSummary = {
    lists = function(db)
      local k, inc = Count(db.keep), Count(db.included)
      if k == 0 and inc == 0 then return "None · click to protect items" end
      local parts = {}
      if k > 0 then parts[#parts + 1] = k .. " protected" end
      if inc > 0 then parts[#parts + 1] = inc .. " included" end
      return table.concat(parts, " · ")
    end,
    appearance = function(db)
      return (db.direction or "auto"):gsub("^%l", string.upper) .. " flyout"
    end,
  },
  options = {
    Direction(),
    { type = "choice", key = "mode", label = "Show when",
      tip = "When the destroy button appears: only when your bags are nearly full, or whenever there is junk.",
      choices = function(db)
        return { { "full", ("%d or fewer bag slots free"):format(db.freeSlots or 2) }, { "always", "Whenever there is junk" } }
      end,
      set = function(value, _, command) command(value) end },
    { type = "slider", key = "freeSlots", label = "Free bag slots for the destroy button", min = 0, max = 16,
      requires = "Show when: nearly full",
      when = function(db) return db.mode ~= "always" end,
      enabled = function(db) return db.mode ~= "always" end,
      tip = "With Show when set to nearly full bags: the button appears once this many bag slots or fewer are free.",
      set = function(value, db) db.freeSlots = value; if Helper.Destroy then Helper.Destroy.Refresh() end end },
    { type = "choice", key = "click", label = "On click",
      tip = "What clicking the destroy button does: show the choices, or destroy the cheapest at once.",
      get = function(db) return db.click == "destroy" and "destroy" or "fan" end,
      choices = { { "fan", "Show choices, cheapest first" }, { "destroy", "Destroy the cheapest at once" } },
      set = function(value, _, command) command("click " .. value) end },
    { type = "choice", key = "fanSize", label = "Choices shown", columns = 3, tip = "How many items the destroy button's fan shows at most.",
      requires = "On click: Show choices",
      when = function(db) return db.click ~= "destroy" end,
      enabled = function(db) return db.click ~= "destroy" end,
      choices = { { 5, "Up to 5" }, { 8, "Up to 8" }, { 12, "Up to 12" } },
      set = function(value, _, command) command("show " .. value) end },
    { type = "toggle", key = "mageFood", label = "Conjured mage food", cmd = "food",
      tip = "Offers conjured mage food too: one tile per rank, smallest stack first." },
    { type = "toggle", key = "mageWater", label = "Conjured mage water", cmd = "water",
      tip = "Offers conjured mage water too: one tile per rank, smallest stack first." },
    { type = "toggle", key = "reportDestroyed", label = "Report in chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat what each click destroyed." },
    { type = "build", label = "Manually included items", card = "lists",
      tip = "Items you dragged onto the destroy button. Drop any bag item there to offer it first in the fan.",
      build = function(root) Helper.Destroy.AddIncludedItemsMenu(root) end },
    Word("Reset position", "reset", "Puts the destroy button back where it started.", { name = "Reset destroy position", card = "appearance" }),
    { type = "note", card = "appearance", text = "Alt-drag to move, Alt-scroll to resize, or right-click for settings." },
    { type = "custom", render = "protection", card = "lists", label = "Protected from Quick destroy",
      tip = "Items that are never offered. Drag a bag item onto the drop area to protect it." },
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
  defaults = { enabled = true, button = false, direction = "auto", reportChat = false },
  -- bars[character] = { name, profiles = { [name key] = { name, layout } }, active = { [spec] = name key },
  -- specs = { [spec] = { base, autoUpdate } } }. Undo of a load is kept for the session only.
  data = { bars = {} },
  prefs = { "enabled", "button", "direction", "reportChat" },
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
      action = {
        label = "Manage bar profiles",
        style = "primary",
        tip = "Opens the searchable, paginated Bar Profiles Manager to save, load, copy, rename, delete profiles, or inspect pending talent spells.",
        run = function()
          if Helper.BarLayouts and Helper.BarLayouts.OpenManager then Helper.BarLayouts.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenBarProfiles then Helper.Managers.OpenBarProfiles() end
        end,
      },
    }
  end,
  cardTitles = { lists = "Saved profiles" },
  columns = { left = { "behaviour" }, right = { "lists", "appearance" }, split = 0.46 },
  openCards = { lists = true, appearance = false },
  cardSummary = {
    lists = function(_, ctx)
      local bars = Bars()
      if not (bars and ctx.spec) then return "Unavailable" end
      local own, other = bars.Profiles(ctx.spec)
      return ("%d saved"):format(#own + #other)
    end,
    appearance = function(db)
      return db.button and ("Swap button on · " .. (db.direction or "auto"):gsub("^%l", string.upper)) or "Swap button off"
    end,
  },
  options = {
    { type = "toggle", label = "Auto-update current spec profile",
      tip = "Writes your bar changes into the profile loaded on this spec as you make them.",
      get = function() return Helper.BarLayouts.AutoUpdate() end,
      set = function(value) Helper.BarLayouts.AutoUpdate(value) end },
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat when profiles are loaded, saved, updated, renamed, deleted, or undone." },
    { type = "action", label = "Save as new profile...", tip = "Saves your current bars under a new name.",
      when = function(_, ctx) return ctx.spec ~= nil end,
      run = function() local _, ui = Bars(); ui.AskSaveNew() end },
    -- Offered when the profile loaded on this spec has unsaved slot changes (e.g. while Auto-update is off).
    { type = "action", name = "Update", label = "Update", tip = "Updates this profile with the action slots you changed.",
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
    { type = "action", name = "Undo last load", label = "Undo last load",
      tip = "Puts your bars back as they were before the last load on this spec, keeping slots you changed since. Kept until logout or UI reload.",
      when = function(_, ctx) return ctx.spec ~= nil and Helper.BarLayouts.HasUndo(ctx.spec) end,
      labelFn = function(_, ctx) return ("Undo last load (%s)"):format(Helper.BarLayouts.SpecName(ctx.spec)) end,
      run = function(_, _, ctx) Helper.BarLayouts.Undo(ctx.spec) end },
    { type = "custom", render = "profiles", card = "lists", label = "Saved profiles",
      tip = "Your bar profiles. Load, copy, rename or delete them here." },
    { type = "toggle", key = "button", label = "Swap button", cmd = "button", card = "appearance",
      tip = "The blue book button that switches bar profiles. Alt-drag it to move it." },
    Direction(nil, { requires = "Swap button", when = function(db) return db.button == true end }),
    Word("Reset swap button", "button reset", "Puts the blue book swap button back where it started.",
      { card = "appearance", requires = "Swap button", when = function(db) return db.button == true end }),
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
      action = {
        label = kept > 0 and ("Manage spell ranks (%d)"):format(kept) or "Manage spell ranks",
        style = "primary",
        tip = "Opens the searchable Spell Ranks Manager to browse lower-rank spells on your bars or spellbook and pin ranks.",
        run = function()
          if Helper.MaxSpells and Helper.MaxSpells.OpenManager then Helper.MaxSpells.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenSpellRanks then Helper.Managers.OpenSpellRanks() end
        end,
      },
    }
  end,
  cardTitles = { lists = "Kept lower ranks" },
  columns = { left = { "behaviour" }, right = { "lists" }, split = 0.46 },
  openCards = { lists = true },
  cardSummary = {
    lists = function(db)
      local n = Count(db.keepRanks)
      return n > 0 and ("%d %s"):format(n, n == 1 and "spell" or "spells") or "None · click to pin"
    end,
  },
  options = {
    { type = "toggle", key = "autoPlace", label = "Place new spells", cmd = "place",
      tip = "Puts spells new to this character in empty bar slots. Spells you had before, or that come back with a spec switch, stay off." },
    { type = "toggle", key = "placeFormBars", label = "Place form/stance spells on their own bar", cmd = "formbars",
      sub = true, requires = "Place new spells",
      enabled = function(db) return db.autoPlace == true end,
      tip = "Places newly learned Druid form spells, Warrior stance spells, and any other form-locked spells whose form pages Bar 1 onto their own form/stance bar (and onto every matching bar for multi-form spells), and keeps unshifted Druid caster spells on your Caster bar even if trained while shifted." },
    { type = "toggle", key = "keepLowerMulti", label = "Keep lower ranks when higher rank is on bars", cmd = "multi",
      tip = "When the same spell appears on your bars at two or more different ranks (such as max-rank Healing Wave and Rank 4), only the highest rank on your bars upgrades." },
    { type = "toggle", key = "reportChanges", label = "Report in chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Says in chat each time a bar slot is upgraded or a new spell is placed." },
    Word("Scan now", "scan", "Looks at your bars for lower spell ranks now.", { card = "behaviour", header = true }),
    { type = "custom", render = "keptSpells", card = "lists", label = "Kept lower-rank spells",
      tip = "Specific spell ranks that never auto-upgrade, even when they are the only rank of that spell on your bars." },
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
  strip = function(db)
    local tracking = (db.kills and db.loot) and "Kills & loot" or db.kills and "Kills only" or db.loot and "Loot only" or "Nothing"
    return {
      chips = {
        { label = "Tracking", value = tracking, tone = (db.kills or db.loot) and "accent" or "dim" },
        { label = "Scope", value = db.targetOnly and "Target only" or "All nameplates" },
      },
      action = {
        label = "Inspect quest log",
        style = "primary",
        tip = "Opens the searchable Diagnostics & Reference window on the Quest marker log tab.",
        run = function()
          if Helper.Managers and Helper.Managers.OpenDiagnostics then Helper.Managers.OpenDiagnostics("quests") end
        end,
      },
    }
  end,
  openCards = { appearance = true },
  columns = { left = { "behaviour" }, right = { "appearance" }, split = 0.46 },
  cardSummary = {
    appearance = function(db)
      local pos = db.placement == "left" and "Left" or db.placement == "right" and "Right" or "Above"
      return ("%s nameplate · %dpx"):format(pos, db.size or 22)
    end,
  },
  options = {
    { type = "toggle", key = "kills", label = "Kill objectives", tip = "Marks mobs you still need to kill for a quest." },
    { type = "toggle", key = "loot", label = "Loot sources", tip = "Marks mobs that drop items your quests still need." },
    { type = "toggle", key = "showCount", label = "Remaining count",
      tip = "Shows a high-contrast badge on each marker with how many kills or loot items you still need." },
    { type = "toggle", key = "cursorHover", label = "Distant hover icon at cursor",
      tip = "Shows the quest icon above your pointer while hovering a distant, unselected creature." },
    { type = "toggle", key = "targetOnly", label = "Target only", tip = "Restricts quest icons to the currently selected creature." },
    { type = "toggle", key = "partyGuesses", label = "Party guesses",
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
      run = function() Helper.QuestMarkers.preview() end },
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
  openCards = { appearance = true },
  columns = { left = { "behaviour" }, right = { "appearance" }, split = 0.56 },
  cardSummary = {
    appearance = function(db)
      if db.buttons == "bottom" then return "Buttons below window"
      elseif db.buttons == "hidden" then return "Buttons hidden" end
      return "Buttons above window"
    end,
  },
  options = {
    { type = "toggle", key = "skip", label = "Skip talk", cmd = "skip",
      tip = "Picks an NPC's only chat line for you (the speech-bubble icon), page after page, while nothing on the page waits on you: no quest to take, no finished quest to hand in. Vendor, trainer, flight, innkeeper and bank options are never picked." },
    { type = "toggle", key = "turnIn", label = "Auto-turn in quests", cmd = "turnin",
      tip = "Hands in finished quests and takes the reward when there is no choice. With a choice of rewards, or a quest that costs gold, the window stays open for you." },
    { type = "toggle", key = "accept", label = "Auto-accept quests", cmd = "accept",
      tip = "Automatically takes the quests an NPC or world object offers. Party-shared quests have their own switch below; quests that flag you for PvP are left for you." },
    { type = "toggle", key = "acceptGrey", label = "Include gray quests", cmd = "grey",
      sub = true, requires = "Auto-accept quests",
      enabled = function(db) return db.accept == true end,
      tip = "Also takes quests far below your level (gray in the list) when Auto-accept quests is on. Untick it to leave those for you." },
    { type = "toggle", key = "acceptShared", label = "Auto-accept shared party quests", cmd = "shared",
      tip = "Automatically accepts quests shared by party or raid members, including shared escort quests. Independent of Auto-accept quests; quests that flag you for PvP are still left for you." },
    { type = "toggle", key = "acceptItems", label = "Auto-accept soulbound quest items", cmd = "items",
      tip = "Automatically uses and accepts newly looted soulbound items that begin a quest. Non-soulbound or tradeable items (such as Craftsman's Writs) are never auto-accepted." },
    { type = "toggle", key = "rewardValue", label = "Highlight best vendor reward", cmd = "reward",
      tip = "When a quest offers a choice of rewards, badges the item with the highest vendor sell price (accounting for stack size)." },
    { type = "toggle", key = "chat", label = "Report in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "A chat line for each quest accepted or handed in, and when a window was left open for you (a reward to choose, a cost, PvP)." },
    { type = "choice", key = "buttons", label = "Buttons", card = "appearance", cmd = "buttons",
      tip = "Where the Skip talk, Accept and Turn in buttons sit on the dialog and quest windows.",
      choices = { { "top", "Above the window" }, { "bottom", "Below the window" }, { "hidden", "Hidden" } } },
    { type = "note", text = "Hold Shift while you start talking to an NPC to do everything yourself that time. Key bindings for each switch are under Options > Keybindings > ReadyToWork." },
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
  options = {
    { type = "toggle", key = "reportChat", label = "Report in chat", cmd = "chat",
      requires = MUTE_REQ, enabled = NotMuted,
      tip = "Prints one short summary line after Train all finishes showing how many spells or recipes were trained and total cost." },
    { type = "note", text = "Always requires clicking Train all — never trains automatically on open. Skips pet trainers (Pet Training Points) and brand-new primary professions." },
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
    return {
      chips = chips,
      action = {
        label = "Browse gather data",
        style = "primary",
        tip = "Opens the searchable Forever Gather Reference table (herbs, veins, locked chests, fishing pools, and zone skill bands).",
        run = function()
          if Helper.Managers and Helper.Managers.OpenDiagnostics then Helper.Managers.OpenDiagnostics("gather") end
        end,
      },
    }
  end,
  options = {
    { type = "choice", key = "mode", label = "Show tooltips for", cmd = "mode",
      tip = "Auto detects your character's trained gathering skills (Herbalism, Mining, Skinning, Engineering, Lockpicking and Fishing) and only shows tooltips for those. Custom selection lets you toggle each kind manually below.",
      choices = {
        { "auto", "Auto (trained skills)" },
        { "custom", "Custom selection" },
      } },
    { type = "toggle", key = "showAll", label = "Show all skill levels", cmd = "all",
      tip = "By default, tooltips show red lines when your skill is too low plus the compact sure-catch target on fishable pools below sure-catch. Turn this on for full details across red, orange, yellow, green, and gray bands everywhere." },
    { type = "toggle", key = "herbs", label = "Herbs", cmd = "herbs",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Herb tooltips show the Herbalism they need, e.g. \"Herbalism 205 · you 190\"." },
    { type = "toggle", key = "ore", label = "Ore", cmd = "ore",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Ore veins and deposits show the Mining they need." },
    { type = "toggle", key = "corpses", label = "Corpses", cmd = "corpses",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "A corpse the game calls Skinnable (or that needs Herbalism, Mining or Engineering) shows how much skill it needs, worked out from its level." },
    { type = "toggle", key = "chests", label = "Locked chests", cmd = "chests",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Locked chests and footlockers show the Lockpicking they need. Some chests of one name have different locks: then the range is shown." },
    { type = "toggle", key = "fishing", label = "Fishing pools", cmd = "fishing",
      requires = "Custom selection",
      when = function(db) return db.mode == "custom" end,
      enabled = function(db) return db.mode == "custom" end,
      tip = "Fishing pools show red warnings when your skill is too low, or a compact sure-catch target (\"Sure catch at 75 · you 1\") when fishable but below sure-catch." },
    { type = "note", text = "Default shows red lines when your skill is too low, plus the sure-catch target on fishable pools below sure-catch (hidden once at sure-catch). With Show all skill levels on, full details show across every band: red, you can't yet; orange, a skill-up every time; yellow and green, less often; gray, no more skill-ups. For fishing: red, nothing is caught; yellow, some get away; green, every catch is sure." },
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
  strip = function(db)
    local n = Count(db.times)
    return {
      chips = {},
      action = {
        label = n > 0 and ("Browse routes (%d)"):format(n) or "Browse routes",
        style = "primary",
        tip = "Opens the searchable Flight Routes Manager showing learned and bundled routes, faction, and Base vs. +20% Legacy speed buckets.",
        run = function()
          if Helper.Flight and Helper.Flight.OpenManager then Helper.Flight.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenFlightRoutes then Helper.Managers.OpenFlightRoutes() end
        end,
      },
    }
  end,
  openCards = { appearance = true },
  columns = { left = { "behaviour" }, right = { "appearance" }, split = 0.50 },
  cardSummary = { appearance = function() return "Preview & position" end },
  options = {
    { type = "toggle", key = "partyButton", label = "ETA button", cmd = "party",
      tip = "A chat button on the timer. Click it to send your ETA to your group's chat." },
    { type = "toggle", key = "showTotal", label = "Show lifetime flight time",
      tip = "Shows on the timer how long you have spent on flight paths in all." },
    { type = "toggle", key = "showRouteTime", label = "Show route time at flight masters",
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
  strip = function(db)
    local count = Helper.FanButtons and #Helper.FanButtons(true) or 0
    local ign = Count(db.ignored)
    return {
      chips = {
        { label = "In fan", value = db.enabled and tostring(count) or "Off", tone = db.enabled and "accent" or "dim" },
        { label = "On minimap", value = tostring(ign) },
      },
      action = {
        label = "Manage buttons",
        style = "primary",
        tip = "Opens the searchable Minimap Buttons Manager to filter In fan / Ignored / Not loaded buttons and prune unloaded addons.",
        run = function()
          if Helper.OpenMinimapManager then Helper.OpenMinimapManager()
          elseif Helper.Managers and Helper.Managers.OpenMinimapButtons then Helper.Managers.OpenMinimapButtons() end
        end,
      },
    }
  end,
  cardOrder = { "behaviour", "appearance", "lists" },
  columns = { left = { "behaviour", "lists" }, right = { "appearance" }, split = 0.44 },
  cardTitles = { appearance = "Fan layout", lists = "Collected buttons" },
  openCards = { appearance = true, lists = true },
  cardSummary = {
    appearance = function(db)
      return ((db.style or "fan"):gsub("^%l", string.upper)) .. " · " .. tostring(db.pageSize or 15) .. "/page"
    end,
    lists = function(db)
      local count = Helper.FanButtons and #Helper.FanButtons(true) or 0
      return ("%d in fan · %d on minimap"):format(count, Count(db.ignored))
    end,
  },
  options = {
    { type = "toggle", key = "enabled", feature = "minimap", label = "Show minimap button",
      tip = "ReadyToWork's minimap button. Hidden, the fan can't open; /rtw settings and the key bindings still work.",
      set = function(value, _, command) command(value and "on" or "off") end },
    { type = "toggle", key = "locked", feature = "minimap", label = "Lock minimap button",
      sub = true, requires = "Show minimap button",
      enabled = function(db) return db.enabled ~= false end,
      tip = "Stops the minimap button from being dragged around the minimap." },
    { type = "toggle", key = "autoClose", label = "Auto-close", tip = "Closes the fan shortly after the pointer leaves it.",
      set = function(value, db, command) if db.autoClose ~= value then command("autoclose") end end },
    { type = "note", text = "Left-click the minimap orb for the fan + Settings button · Right-click for settings." },
    Word("Rescan buttons", "scan", "Checks the minimap for newly created addon buttons.", { card = "behaviour" }),
    Word("Reset position", "reset", "Puts the minimap button back where it started on the minimap.", { name = "Reset fan position", card = "behaviour" }),
    { type = "custom", render = "fanEditor", card = "appearance", label = "Fan layout",
      tip = "How the fan opens, how many buttons a page holds, and their order." },
    { type = "custom", render = "fanButtons", card = "lists", label = "Collected buttons",
      tip = "Every minimap button the fan found. Untick one to leave it on the minimap." },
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
  singleCard = true, cardTitle = "Workspace & controls",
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
  strip = function()
    local chars = Helper.Characters and Helper.Characters.List and #Helper.Characters.List() or 0
    return {
      chips = {},
      action = {
        label = chars > 0 and ("Manage characters (%d)"):format(chars) or "Manage characters",
        style = "primary",
        tip = "Opens the searchable Characters Copy & Cleanup Manager to selectively copy per-character helpers or delete old character data.",
        run = function()
          if Helper.Characters and Helper.Characters.OpenManager then Helper.Characters.OpenManager()
          elseif Helper.Managers and Helper.Managers.OpenCharacters then Helper.Managers.OpenCharacters() end
        end,
      },
    }
  end,
  options = {
    { type = "note", text = "Move frames outlines every RTW frame so you can drag to move, scroll to resize, or right-click to reset. Alt-drag moves and Alt-scroll resizes any frame anytime." },
    { type = "toggle", key = "quietChat", label = "Mute routine chat reports",
      tip = "Silences automatic chat summaries from every helper at once. Slash command replies and warnings still print." },
    { type = "action", label = "Move frames", run = function()
      if Helper.OpenMoveFrames then Helper.OpenMoveFrames() elseif Helper.commands.unlock then Helper.commands.unlock() end
    end },
    { type = "action", label = "Key bindings", tip = "Opens the game's key bindings, where ReadyToWork's are under ReadyToWork.",
      run = function() if Helper.OpenKeyBindings then Helper.OpenKeyBindings() end end },
    { type = "action", label = "Introduction", run = function() if Helper.ShowIntro then Helper.ShowIntro() end end },
    { type = "action", label = "Reset positions", danger = true, run = function() Helper.ResetPositions() end },
    { type = "custom", render = "characterCopy", label = "Character settings",
      tip = "Copy per-character settings and item lists from another character on this account." },
  },
}
