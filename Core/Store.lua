-- Settings edits and the one undo history.
--
-- Every change to a feature's settings runs as an edit: the settings window, /rtw commands and frame drags
-- all go through Store.Edit. An edit snapshots the feature's declared prefs (and its frame position) before
-- position) before and after; an edit that changed nothing leaves no trace. Undo puts a recorded edit's
-- values back without touching later, unrelated changes, then lets the feature apply them.
--
-- Only declared prefs are journalled. Counters, logs, flight times and the spellbook cache keep updating
-- while edits run. Moving or resizing the settings window is not an edit. History lasts until logout or
-- UI reload and keeps the last LIMIT edits.

local _, Helper = ...
local Store = {}
Helper.Store = Store

local LIMIT = 50
local history = {}      -- oldest first: { feature, label, entries }
local visitStart = 0    -- #history when the settings window last opened
local visitActive = false
local visitHasReset = false
local visitBaseline = {} -- [owner] = { [field] = { value = beforeCopy } } for net-zero visit detection
local active = {}       -- [feature] = true while an edit of it runs: nested edits join it
local listeners = {}

local function copy(value)
  if type(value) ~= "table" then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end
Store.Copy = copy

local function equal(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  for key, v in pairs(a) do if not equal(v, b[key]) then return false end end
  for key in pairs(b) do if a[key] == nil then return false end end
  return true
end
Store.Equal = equal

local function pack(...) return { n = select("#", ...), ... } end

local function Notify(feature, how)
  for _, listener in ipairs(listeners) do
    Helper.Safely(listener, feature, how)
  end
  if Helper.Manager and Helper.Manager.RefreshAll then
    Helper.Safely(Helper.Manager.RefreshAll)
  end
end

-- Calls `listener(feature, how)` after an edit is recorded ("edit") or undone ("undo").
function Store.OnChange(listener)
  listeners[#listeners + 1] = listener
end

-- Starts an edit of `feature`. opts.profiles: also watch this character's bar profiles (the settings window's
-- Bar profiles actions can change them).
function Store.Begin(feature, label, opts)
  local db, spec = Helper.db, Helper.features[feature]
  local entries = {}
  local function watch(owner, field, tag, atomic, ownerFeature)
    if type(owner) == "table" then
      entries[#entries + 1] = {
        owner = owner, field = field, tag = tag, atomic = atomic,
        feature = ownerFeature, before = copy(owner[field]),
      }
    end
  end
  if db and spec then
    for _, field in ipairs(spec.prefs) do watch(db[feature], field, field, spec.atomic[field] == true, feature) end
    local watchedPos = {}
    if spec.position then
      watch(db.positions, spec.position, "position", true, feature)
      watchedPos[spec.position] = true
    end
    if type(spec.frames) == "table" then
      for frameKey in pairs(spec.frames) do
        if type(frameKey) == "string" and not watchedPos[frameKey] then
          watch(db.positions, frameKey, "position:" .. frameKey, true, feature)
          watchedPos[frameKey] = true
        end
      end
    end
    if ((opts and opts.profiles) or spec.watchProfiles) and Helper.BarLayouts and Helper.BarLayouts.CharacterKey then
      local id = Helper.BarLayouts.CharacterKey()
      if id then watch(db.bars, id, "profiles", false, feature) end
    end
  end
  return { feature = feature, label = label, entries = entries, coalesceKey = opts and opts.coalesceKey or nil }
end

local function isResetOrPosition(edit, changes)
  if type(edit) ~= "table" then return false end
  if edit.isReset == true then return true end
  if type(edit.label) == "string" and (edit.label:find("^Reset ") ~= nil or edit.label:find("^Restore ") ~= nil) then
    return true
  end
  for _, entry in ipairs(changes or edit.entries or {}) do
    if entry.tag == "position" or (type(entry.tag) == "string" and entry.tag:find("^position:") ~= nil) then
      return true
    end
  end
  return false
end

local function recordVisitBaseline(changes)
  for _, entry in ipairs(changes) do
    local map = visitBaseline[entry.owner]
    if not map then
      map = {}
      visitBaseline[entry.owner] = map
    end
    if map[entry.field] == nil then
      map[entry.field] = { value = copy(entry.before) }
    end
  end
end

local function collapseNetZeroVisit()
  if not visitActive or visitHasReset or #history <= visitStart then
    if #history <= visitStart then
      visitBaseline = {}
      visitHasReset = false
    end
    return false
  end
  if next(visitBaseline) == nil then return false end
  for owner, fieldMap in pairs(visitBaseline) do
    for field, box in pairs(fieldMap) do
      if not equal(owner[field], box.value) then
        return false
      end
    end
  end
  for i = #history, visitStart + 1, -1 do
    history[i] = nil
  end
  visitBaseline = {}
  return true
end

local function tryMergeWithTop(edit, changes)
  local top = history[#history]
  if not top or top.isBatch or edit.isBatch or top.feature ~= edit.feature or #top.entries ~= #changes then
    return false
  end
  local sameGesture = (edit.coalesceKey ~= nil and top.coalesceKey == edit.coalesceKey)
    and ((not visitActive) or (#history > visitStart))
  if not sameGesture then
    if not visitActive or #history <= visitStart then return false end
    if isResetOrPosition(edit, changes) or isResetOrPosition(top, top.entries) then
      return false
    end
  end
  local matched = {}
  for i, entry in ipairs(changes) do
    local found
    for _, te in ipairs(top.entries) do
      if te.owner == entry.owner and te.field == entry.field and equal(te.after, entry.before) then
        found = te
        break
      end
    end
    if not found then return false end
    matched[i] = found
  end
  -- 0. Explicit gesture coalescing (e.g. mouse-wheel frame resize or preview slider drag):
  --    folds all intermediate ticks into a single before -> after edit, or pops if back to start.
  if sameGesture and #changes == 1 then
    matched[1].after = copy(changes[1].after)
    top.label = edit.label or top.label
    if equal(matched[1].before, matched[1].after) then
      table.remove(history, #history)
      visitStart = math.min(visitStart, #history)
      collapseNetZeroVisit()
    end
    return true
  end
  -- 1. Exact inverse cancellation (e.g. On -> Off -> On or Add -> Remove): pop top entry cleanly.
  local allInverse = true
  for i, entry in ipairs(changes) do
    if not equal(matched[i].before, entry.after) then
      allInverse = false
      break
    end
  end
  if allInverse then
    table.remove(history, #history)
    visitStart = math.min(visitStart, #history)
    collapseNetZeroVisit()
    return true
  end
  -- 2. Same-field scalar/atomic coalescing inside the active visit (e.g. radio choices or wheel-stepping a slider).
  if #changes == 1 and top.label == edit.label then
    local e = changes[1]
    if e.atomic or (type(e.before) ~= "table" and type(e.after) ~= "table") then
      matched[1].after = copy(e.after)
      if equal(matched[1].before, matched[1].after) then
        table.remove(history, #history)
      end
      collapseNetZeroVisit()
      return true
    end
  end
  return false
end

-- Ends an edit. Returns the tags that changed, or nil when nothing did (and nothing is recorded).
function Store.Finish(edit)
  local changes, tags, features = {}, {}, {}
  for _, entry in ipairs(edit.entries) do
    local after = entry.owner[entry.field]
    if not equal(entry.before, after) then
      entry.after = copy(after)
      changes[#changes + 1] = entry
      tags[entry.tag] = true
      if entry.feature then features[entry.feature] = true end
    end
  end
  if #changes == 0 then return nil end
  edit.entries = changes
  if edit.isBatch then
    edit.features = features
    if not features[edit.feature] and changes[1] and changes[1].feature then
      edit.feature = changes[1].feature
    end
  end
  if visitActive then
    if isResetOrPosition(edit, changes) and edit.coalesceKey == nil then
      visitHasReset = true
    else
      recordVisitBaseline(changes)
    end
  end
  if not tryMergeWithTop(edit, changes) then
    history[#history + 1] = edit
    while #history > LIMIT do
      table.remove(history, 1)
      visitStart = math.max(0, visitStart - 1)
    end
    collapseNetZeroVisit()
  end
  if edit.isBatch then
    for f in pairs(features) do Notify(f, "edit") end
  else
    Notify(edit.feature, "edit")
  end
  return tags
end

-- Runs `fn` as an edit of `feature` and returns what it returns. An edit already running for the same
-- feature takes this one in.
function Store.Edit(feature, label, fn, opts)
  if not Helper.db or not Helper.features[feature] or active[feature] then
    return fn()
  end
  local edit = Store.Begin(feature, label, opts)
  active[feature] = true
  local results = pack(pcall(fn))
  active[feature] = nil
  if not results[1] then error(results[2], 0) end
  Store.Finish(edit)
  return unpack(results, 2, results.n)
end

-- Runs `fn` spanning multiple features as one atomic Undo entry.
function Store.EditBatch(featureList, label, fn)
  if not Helper.db or type(featureList) ~= "table" or #featureList == 0 then
    return fn()
  end
  local entries, marked = {}, {}
  for _, f in ipairs(featureList) do
    if Helper.features[f] and not active[f] then
      local sub = Store.Begin(f, label)
      for _, e in ipairs(sub.entries) do entries[#entries + 1] = e end
      active[f] = true
      marked[#marked + 1] = f
    end
  end
  if #marked == 0 then return fn() end
  local edit = { feature = marked[1], label = label, entries = entries, isBatch = true }
  local results = pack(pcall(fn))
  for _, f in ipairs(marked) do active[f] = nil end
  if not results[1] then error(results[2], 0) end
  Store.Finish(edit)
  return unpack(results, 2, results.n)
end

-- Sets one pref as an edit, then lets the feature apply it.
function Store.Set(feature, key, value, label, opts)
  local db = Helper.db and Helper.db[feature]
  if type(db) ~= "table" then return end
  local tags
  if active[feature] then
    -- (part of an edit already running, which records it)
    if equal(db[key], value) then return end
    db[key] = copy(value)
    tags = { [key] = true }
  else
    local edit = Store.Begin(feature, label or key, opts)
    db[key] = copy(value)
    tags = Store.Finish(edit)
  end
  if tags then Store.Apply(feature, tags) end
end

-- Puts back `before` where the value is still `after`. Tables that changed in parts are restored part by part,
-- so a later, unrelated change to the same list or profile is kept.
local function restore(owner, key, before, after, atomic)
  local current = owner[key]
  if equal(current, before) then return end
  if equal(current, after) and (atomic or type(current) ~= "table" or type(before) ~= "table") then
    owner[key] = copy(before)
    return true
  end
  if atomic or type(current) ~= "table" or type(after) ~= "table" or (before ~= nil and type(before) ~= "table") then return end
  local original, changed = before or {}, false
  for k, v in pairs(after) do
    if not equal(v, original[k]) and restore(current, k, original[k], v) then changed = true end
  end
  for k, v in pairs(original) do
    if after[k] == nil and current[k] == nil then current[k] = copy(v); changed = true end
  end
  return changed
end

-- Lets `feature` act on settings that changed underneath it (after an undo or a reset): its command switches it
-- on or off, its apply hook does the rest, and a moved frame goes back to its saved place. Messages the
-- feature prints while doing so are not shown: the caller says what happened.
function Store.Apply(feature, changed, captured)
  local spec, db = Helper.features[feature], Helper.db and Helper.db[feature]
  if not spec or not db then return end
  local command = spec.command and Helper.commands[spec.command]
  local output = Helper.EditorOutput
  Helper.EditorOutput = function() end
  local ok, problem = pcall(function()
    if changed.enabled and command then command(db.enabled and "on" or "off") end
    if spec.apply then spec.apply(changed, db, command, captured) end
    if changed.position and spec.position and Helper.RestorePlacement then Helper.RestorePlacement(spec.position) end
    if Helper.RestorePlacement then
      for tag in pairs(changed) do
        if type(tag) == "string" then
          local posKey = tag:match("^position:(.+)$")
          if posKey then Helper.RestorePlacement(posKey) end
        end
      end
    end
  end)
  Helper.EditorOutput = output
  if not ok then error(problem, 0) end
end

local function undoPicked(picked)
  if #picked == 0 then return nil end
  local target = history[picked[1]].feature
  local label = history[picked[1]].label
  local captured, changed, order = {}, {}, {}
  local anyRestored = false
  for _, index in ipairs(picked) do -- (newest first; removing from the end keeps the other indexes right)
    local edit = table.remove(history, index)
    if index <= visitStart then visitStart = math.max(0, visitStart - 1) end
    for _, entry in ipairs(edit.entries) do
      local entryFeature = entry.feature or edit.feature
      if not changed[entryFeature] then
        local spec = Helper.features[entryFeature]
        captured[entryFeature] = spec and spec.capture and spec.capture(Helper.db[entryFeature])
        changed[entryFeature], order[#order + 1] = {}, entryFeature
      end
      if restore(entry.owner, entry.field, entry.before, entry.after, entry.atomic) then
        changed[entryFeature][entry.tag] = true
        anyRestored = true
      end
    end
  end
  visitStart = math.min(visitStart, #history)
  collapseNetZeroVisit()
  local problem
  for _, changedFeature in ipairs(order) do
    if next(changed[changedFeature]) then
      local ok, err = pcall(Store.Apply, changedFeature, changed[changedFeature], captured[changedFeature])
      if not ok and not problem then problem = err end
    end
    Notify(changedFeature, "undo")
  end
  if problem then error(problem, 0) end
  if not anyRestored then return nil, target, label, changed end
  local primary = (changed[target] and next(changed[target])) and changed[target] or changed[order[1]]
  return primary, target, label, changed
end

-- Undoes edits. With `feature`, the last edit of that feature, or with `all` every edit of it since the settings
-- window opened; without, the last edit of any feature. Returns the tags that changed (nil when nothing was
-- undone), the feature and the edit's label.
function Store.Undo(feature, all)
  local picked = {}
  for index = #history, 1, -1 do
    local edit = history[index]
    if all and index <= visitStart then break end
    local matches = (not feature) or (edit.feature == feature) or (edit.features and edit.features[feature] == true)
    if matches then
      picked[#picked + 1] = index
      if not all then break end
    end
  end
  return undoPicked(picked)
end

-- Surgically undoes a single history entry by index without touching newer unrelated changes.
function Store.UndoAt(targetIndex)
  if type(targetIndex) ~= "number" or not history[targetIndex] then return nil end
  return undoPicked({ targetIndex })
end

-- Returns up to `limit` newest history records (newest first) for the Right-click Undo menu.
function Store.Recent(limit)
  local max = tonumber(limit) or 8
  local out = {}
  for i = #history, 1, -1 do
    if #out >= max then break end
    local edit = history[i]
    out[#out + 1] = {
      index = i,
      feature = edit.feature,
      label = edit.label,
      inVisit = i > visitStart,
    }
  end
  return out
end

-- All recorded edits: how many, the newest one's label and feature, and how many came since the window opened.
function Store.Count()
  local last = history[#history]
  return #history, last and last.label, last and last.feature, #history - visitStart
end

-- How many edits of `feature` are recorded, the last one's label, and how many came since the window opened.
function Store.Info(feature)
  local total, label, since = 0, nil, 0
  for index, edit in ipairs(history) do
    if edit.feature == feature or (edit.features and edit.features[feature] == true) then
      total, label = total + 1, edit.label
      if index > visitStart then since = since + 1 end
    end
  end
  return total, label, since
end

function Store.StartVisit()
  visitStart = #history
  visitActive = true
  visitHasReset = false
  visitBaseline = {}
end

function Store.EnsureVisit()
  if not visitActive then Store.StartVisit() end
end

-- Puts `feature`'s settings back to their defaults, as one edit Undo can take back. Lists the player made
-- (every pref whose value is a table: chosen items, kept items, button order), profiles, logs and frame
-- positions are kept. Returns the tags that changed.
function Store.Reset(feature)
  local spec, db = Helper.features[feature], Helper.db and Helper.db[feature]
  if not spec or not db then return nil end
  local edit = Store.Begin(feature, "Restore defaults")
  edit.isReset = true
  active[feature] = true
  local ok, err = pcall(function()
    for _, field in ipairs(spec.prefs) do
      local default = spec.defaults and spec.defaults[field]
      if type(default) ~= "table" and type(db[field]) ~= "table" and not (spec.noReset and spec.noReset[field]) then
        db[field] = default
      end
    end
  end)
  active[feature] = nil
  if not ok then error(err, 0) end
  local tags = Store.Finish(edit)
  if tags then Store.Apply(feature, tags) end
  return tags
end

-- The window's and the other helpers' entry point, kept under its old name: runs `action` as an edit.
function Helper.ApplyEditorAction(key, label, action, profiles)
  return Store.Edit(key, label, action, { profiles = profiles })
end

-- /rtw undo and /rtw reset ----------------------------------------------------------------------------------

local function FindFeature(text)
  text = (text or ""):lower()
  if text == "" then return nil end
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if key:lower() == text
        or (type(spec.command) == "string" and spec.command:lower() == text)
        or (type(spec.title) == "string" and spec.title:lower() == text)
        or (type(spec.oldTitle) == "string" and spec.oldTitle:lower() == text)
        or (type(spec.menu) == "string" and spec.menu:lower() == text) then
      return key
    end
    for _, alias in ipairs(spec.aliases or {}) do
      if type(alias) == "string" and alias:lower() == text then return key end
    end
  end
end
Store.FindFeature = FindFeature

Helper.commands.undo = function()
  local changed, feature, label = Store.Undo()
  if not changed then
    Helper.Print("Nothing to undo: no settings changed since logging in.")
    return
  end
  local spec = Helper.features[feature]
  Helper.Print(("Undid %s (%s)."):format(label or "the last change", spec and spec.title or feature))
end

Helper.commands.reset = function(rest)
  local shortCmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
  local feature = FindFeature(rest)
  if not feature or not Helper.features[feature].prefs[1] then
    local names = {}
    for _, key in ipairs(Helper.featureOrder) do
      local spec = Helper.features[key]
      if spec.prefs[1] and spec.command then names[#names + 1] = spec.command end
    end
    Helper.Print(shortCmd .. " reset <name> puts one helper's settings back to their defaults: " .. table.concat(names, ", ") .. ".")
    return
  end
  local spec = Helper.features[feature]
  if Store.Reset(feature) then
    Helper.Print(("%s settings are back to their defaults. Lists you made are kept. %s undo takes it back."):format(spec.title or feature, shortCmd))
  else
    Helper.Print(("%s settings were already at their defaults."):format(spec.title or feature))
  end
end

do
  local shortCmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
  Helper.help[#Helper.help + 1] = shortCmd .. " undo - undo the last settings change, wherever it was made"
  Helper.help[#Helper.help + 1] = shortCmd .. " reset <name> - put one helper's settings back to their defaults"
end
