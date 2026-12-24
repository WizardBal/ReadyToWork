-- Unified searchable, paginated FULLSCREEN_DIALOG manager screens for ReadyToWork.
-- Built on Helper.Manager.Create (UI\Manager.lua): strictly 10 pre-allocated pooled rows,
-- zero idle OnUpdate, closed-window early return, UISpecialFrames Escape return-to-Settings,
-- and Store.Edit Undo integration.

local _, Helper = ...
local Manager = Helper.Manager
if not Manager then return end

local Managers = {}
Helper.Managers = Managers

local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function Strip(text)
  return Manager.StripFormatting(text)
end

local function Plain(v)
  if v == nil then return nil end
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function ItemIcon(itemID, fallback)
  if itemID and C_Item and C_Item.GetItemIconByID then
    local ok, tex = pcall(C_Item.GetItemIconByID, itemID)
    if ok and Plain(tex) then return tex end
  end
  return fallback or FALLBACK_ICON
end

local function StoreEdit(feature, label, fn, opts)
  if Helper.Store and Helper.Store.Edit then
    return Helper.Store.Edit(feature, label, fn, opts)
  end
  return fn()
end

local function SafeClearCursor()
  if type(ClearCursor) == "function" and not (InCombatLockdown and InCombatLockdown()) then
    pcall(ClearCursor)
  end
end

local function FormatClock(sec)
  sec = math.max(0, math.floor((tonumber(sec) or 0) + 0.5))
  local m = math.floor(sec / 60)
  local s = sec % 60
  return ("%d:%02d"):format(m, s)
end

local function ComparePlainName(a, b)
  local an = (a.sortName or ""):lower()
  local bn = (b.sortName or ""):lower()
  if an ~= bn then return an < bn end
  return tostring(a.id or a.key or "") < tostring(b.id or b.key or "")
end

-- #1 Spell Ranks Manager ----------------------------------------------------------------------------------

local spellRanksMgr = Manager.Create({
  frameName = "ReadyToWorkSpellRanksWindow",
  icon = "INV_Misc_Book_03",
  title = "Spell ranks",
  width = 620,
  metaWidth = 112,
  searchPlaceholder = "Search spell name, rank, or ID...",
  defaultFilter = "pinned",
  filters = {
    { key = "pinned", label = "Pinned", width = 86 },
    { key = "onbars", label = "On bars", width = 86 },
    { key = "all", label = "All lower", width = 96 },
  },
  barMode = "drop",
  dropHint = "Drop a ranked spell from your spellbook or bars to pin its rank",
  onDrop = function()
    local ms = Helper.MaxSpells
    if not (ms and ms.CursorSpell) then return false end
    local id, label = ms.CursorSpell()
    if not id then return false end
    SafeClearCursor()
    StoreEdit("maxSpells", "Keep lower rank", function()
      ms.SetKept(id, true, label)
    end)
    if Helper.RefreshSettings then Helper.RefreshSettings("Spell ranks") end
    return true
  end,
  getData = function(mgr)
    local db = Helper.db and Helper.db.maxSpells
    local keepRanks = type(db and db.keepRanks) == "table" and db.keepRanks or {}
    local ms = Helper.MaxSpells
    local byID, list = {}, {}

    for id, stored in pairs(keepRanks) do
      local label = (ms and ms.Label and ms.Label(id)) or (type(stored) == "string" and stored) or ("Spell #" .. tostring(id))
      local plain = Strip(label)
      local rec = {
        id = id,
        isSpell = true,
        label = label,
        sortName = plain,
        icon = (ms and ms.Icon and ms.Icon(id)) or FALLBACK_ICON,
        pinned = true,
        onBar = false,
        search = (plain .. " " .. tostring(id)):lower(),
      }
      byID[id] = rec
      list[#list + 1] = rec
    end

    local choices = (ms and ms.LowerRankChoices and ms.LowerRankChoices()) or {}
    for _, ch in ipairs(choices) do
      local id = ch.id
      if id then
        local existing = byID[id]
        if existing then
          existing.onBar = existing.onBar or (ch.onBar == true)
        else
          local label = ch.label or ("Spell #" .. tostring(id))
          local plain = Strip(label)
          local rec = {
            id = id,
            isSpell = true,
            label = label,
            sortName = plain,
            icon = (ms and ms.Icon and ms.Icon(id)) or FALLBACK_ICON,
            pinned = false,
            onBar = ch.onBar == true,
            search = (plain .. " " .. tostring(id)):lower(),
          }
          byID[id] = rec
          list[#list + 1] = rec
        end
      end
    end

    table.sort(list, ComparePlainName)

    local pinnedCount, onBarCount = 0, 0
    for _, rec in ipairs(list) do
      if rec.pinned then pinnedCount = pinnedCount + 1 end
      if rec.onBar then onBarCount = onBarCount + 1 end
      if rec.pinned and rec.onBar then
        rec.meta = "Pinned · On bar"
        rec.metaColor = { 0.32, 0.92, 0.68, 1 }
      elseif rec.pinned then
        rec.meta = "Pinned"
        rec.metaColor = { 0.32, 0.92, 0.68, 1 }
      elseif rec.onBar then
        rec.meta = "On bar"
        rec.metaColor = { 0.96, 0.80, 0.36, 1 }
      else
        rec.meta = "Spellbook"
        rec.metaColor = { 0.66, 0.72, 0.80, 1 }
      end
      local spellID, spellLabel, isPinned = rec.id, rec.label, rec.pinned
      rec.actions = {
        {
          label = isPinned and "Unpin" or "Pin",
          width = 68,
          primary = not isPinned,
          onClick = function()
            StoreEdit("maxSpells", isPinned and "Unpin spell rank" or "Keep lower rank", function()
              if ms and ms.SetKept then
                ms.SetKept(spellID, not isPinned, spellLabel)
              elseif db then
                db.keepRanks = db.keepRanks or {}
                db.keepRanks[spellID] = (not isPinned) and spellLabel or nil
              end
            end)
            if Helper.RefreshSettings then Helper.RefreshSettings("Spell ranks") end
          end,
        },
      }
    end

    local anyPinnedInFilter = (mgr.filter == "pinned") or (pinnedCount > 0)
    return {
      title = ("Spell ranks (%d pinned)"):format(pinnedCount),
      subtitle = "Pinned lower-rank spells never auto-upgrade, even when no higher rank is on your bars.",
      items = list,
      counts = { pinned = pinnedCount, onbars = onBarCount, all = #list },
      showClear = mgr.filter == "pinned",
      canClear = anyPinnedInFilter and pinnedCount > 0,
      clearLabel = "Clear pinned",
      emptyText = mgr.filter == "pinned"
        and "No pinned lower-rank spells. Drop a ranked spell above or switch to All lower."
        or "No matching lower-rank spells found in your spellbook.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "pinned" then return rec.pinned == true end
    if filter == "onbars" then return rec.onBar == true end
    return true
  end,
  onTooltip = function(tip, rec)
    local shown = false
    if rec.id and type(tip.SetSpellByID) == "function" then
      shown = pcall(tip.SetSpellByID, tip, rec.id)
    end
    if not shown then
      tip:SetText(rec.label or ("Spell #" .. tostring(rec.id)), 1, 1, 1)
    end
    tip:AddLine(" ")
    tip:AddLine("Spell ID: " .. tostring(rec.id), 0.70, 0.76, 0.84)
    tip:AddLine(rec.pinned and "Status: Pinned (never auto-upgrades)" or "Status: Eligible for rank upgrades",
      rec.pinned and 0.32 or 0.80, rec.pinned and 0.92 or 0.84, rec.pinned and 0.68 or 0.90)
  end,
  onClear = function(_, matches)
    local db = Helper.db and Helper.db.maxSpells
    local ms = Helper.MaxSpells
    StoreEdit("maxSpells", "Clear pinned spell ranks", function()
      for _, rec in ipairs(matches) do
        if rec.pinned then
          if ms and ms.SetKept then ms.SetKept(rec.id, false)
          elseif db and type(db.keepRanks) == "table" then db.keepRanks[rec.id] = nil end
        end
      end
    end)
    if Helper.RefreshSettings then Helper.RefreshSettings("Spell ranks") end
  end,
})

Managers.OpenSpellRanks = function(tab, search)
  return spellRanksMgr:Open(tab, search)
end
if Helper.MaxSpells then Helper.MaxSpells.OpenManager = Managers.OpenSpellRanks end

-- #2 Loot Roll History Manager ----------------------------------------------------------------------------

local function LootRunsList()
  local lr = Helper.LootRoll
  local history = (lr and lr.History and lr.History()) or (Helper.db and Helper.db.lootRoll and Helper.db.lootRoll.history) or {}
  local srcRuns = (lr and lr.Runs and lr.Runs()) or (type(history.runs) == "table" and history.runs) or {}
  local runs = {}
  for i = 1, #srcRuns do runs[i] = srcRuns[i] end
  if #runs == 0 and type(history.items) == "table" and #history.items > 0 then
    runs[1] = { id = history.runId or "current", dungeon = history.dungeon or "Dungeon", startedAt = history.startedAt, items = history.items }
  end
  local worldItems = (lr and lr.WorldHistory and lr.WorldHistory()) or (type(history.world) == "table" and history.world) or nil
  if type(worldItems) == "table" and #worldItems > 0 then
    runs[#runs + 1] = { id = "world", dungeon = "World Loot", isWorld = true, items = worldItems }
  end
  return runs
end

local function SetLootAutoRule(rec, rule)
  local lr = Helper.LootRoll
  if not (rec and rec.itemID and lr and lr.SetAutoRule) then return end
  local label = (rule == "greed" and "Always Greed item")
    or (rule == "pass" and "Always Pass item")
    or "Clear auto-roll rule"
  StoreEdit("lootRoll", label, function()
    lr.SetAutoRule(rec.itemID, rule, rec.link or rec.name)
  end)
  if lr.RefreshRulesManager then lr.RefreshRulesManager() end
  if Helper.RefreshSettings then Helper.RefreshSettings("Loot rolls") end
end

local function CycleLootAutoRule(rec)
  local lr = Helper.LootRoll
  if not (rec and rec.itemID and lr and lr.SetAutoRule) then return end
  local cur = lr.GetAutoRule and lr.GetAutoRule(rec.itemID) or nil
  local nxt = (cur == nil and "greed") or (cur == "greed" and "pass") or nil
  SetLootAutoRule(rec, nxt)
end

local function LootRunItemCount(run)
  if type(run) ~= "table" then return 0 end
  local lr = Helper.LootRoll
  if lr and type(lr.RunStats) == "function" and not run.isWorld then
    local c = lr.RunStats(run)
    if type(c) == "number" then return c end
  end
  if type(run.items) == "table" then return #run.items end
  return tonumber(run.itemCount) or 0
end

local function ResolveSelectedRunIdx(mgr, runs)
  if mgr.state.runId ~= nil then
    for i = 1, #runs do
      if runs[i] and runs[i].id == mgr.state.runId then
        mgr.state.runIdx = i
        return i
      end
    end
    mgr.state.runId = nil
    mgr.state.runIdx = nil
    return nil
  end
  if mgr.state.runIdx and runs[mgr.state.runIdx] then
    mgr.state.runId = runs[mgr.state.runIdx].id
    return mgr.state.runIdx
  end
  mgr.state.runIdx = nil
  return nil
end

local lootHistoryMgr = Manager.Create({
  frameName = "ReadyToWorkLootHistoryWindow",
  icon = "INV_Misc_Dice_01",
  title = "Loot roll history",
  width = 680,
  metaWidth = 175,
  searchPlaceholder = "Search item, dungeon, winner, or roller...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "won", label = "Won", width = 72 },
    { key = "need", label = "My Need", width = 88 },
    { key = "auto", label = "Auto", width = 72 },
  },
  barMode = "actions",
  barHint = "Click Rule to choose Auto-Greed / Auto-Pass (or right-click a row to cycle)",
  barButtons = {
    {
      key = "runCycle",
      label = "Run: All runs",
      width = 190,
      dropdown = true,
      labelFn = function(mgr)
        local runs = LootRunsList()
        local idx = ResolveSelectedRunIdx(mgr, runs)
        if idx and runs[idx] then
          local name = tostring(runs[idx].dungeon or ("Run #" .. idx))
          if #name > 18 then name = name:sub(1, 17) .. ".." end
          return "Run: " .. name
        end
        return ("Run: All (%d)"):format(#runs)
      end,
      isActive = function(mgr) return mgr.state.runId ~= nil or mgr.state.runIdx ~= nil end,
      getMenu = function(mgr)
        local runs = LootRunsList()
        local activeIdx = ResolveSelectedRunIdx(mgr, runs)
        local totalRolls = 0
        local worldIdx, worldCount = nil, 0
        for i = 1, #runs do
          local c = LootRunItemCount(runs[i])
          totalRolls = totalRolls + c
          if runs[i] and runs[i].isWorld then
            worldIdx, worldCount = i, c
          end
        end

        local items = {}
        items[#items + 1] = {
          label = "All runs",
          meta = ("%d %s"):format(totalRolls, totalRolls == 1 and "roll" or "rolls"),
          selected = activeIdx == nil,
          onSelect = function()
            mgr.state.runId = nil
            mgr.state.runIdx = nil
            mgr.page = 1
          end,
        }
        if worldIdx then
          items[#items + 1] = {
            label = "World Loot",
            meta = ("%d %s"):format(worldCount, worldCount == 1 and "roll" or "rolls"),
            selected = activeIdx == worldIdx,
            onSelect = function()
              mgr.state.runId = "world"
              mgr.state.runIdx = worldIdx
              mgr.page = 1
            end,
          }
        end

        local hasDungeon = false
        for i = 1, #runs do
          if runs[i] and not runs[i].isWorld then hasDungeon = true; break end
        end
        if hasDungeon then
          items[#items + 1] = { divider = true }
          for i = 1, #runs do
            local run = runs[i]
            if run and not run.isWorld then
              local count = LootRunItemCount(run)
              local dName = tostring(run.dungeon or ("Run #" .. i))
              local ts = (type(run.startedAt) == "number" and type(date) == "function")
                and date("%b %d %H:%M", run.startedAt) or nil
              local meta = ts and ("%d · %s"):format(count, ts) or ("%d %s"):format(count, count == 1 and "roll" or "rolls")
              local rId, rIdx = run.id, i
              items[#items + 1] = {
                label = dName,
                meta = meta,
                selected = activeIdx == rIdx,
                onSelect = function()
                  mgr.state.runId = rId
                  mgr.state.runIdx = rIdx
                  mgr.page = 1
                end,
              }
            end
          end
        end

        return {
          title = ("Select run (%d saved)"):format(#runs),
          width = 290,
          items = items,
        }
      end,
    },
    {
      key = "rules",
      label = "Auto-rules...",
      width = 104,
      onClick = function()
        if Helper.LootRoll and Helper.LootRoll.OpenRulesManager then
          Helper.LootRoll.OpenRulesManager()
        end
      end,
    },
  },
  onOpen = function(mgr)
    mgr.state.runId = nil
    mgr.state.runIdx = nil
  end,
  getData = function(mgr)
    local lr = Helper.LootRoll
    local runs = LootRunsList()
    local selectedIdx = ResolveSelectedRunIdx(mgr, runs)

    local items = {}
    local wonCount, needCount, autoCount = 0, 0, 0
    local startR = selectedIdx or 1
    local endR = selectedIdx or #runs

    for rIdx = startR, endR do
      local run = runs[rIdx]
      local runItems = type(run) == "table"
        and ((lr and lr.RunItems and lr.RunItems(run)) or (type(run.items) == "table" and run.items) or nil)
        or nil
      if type(runItems) == "table" then
        local dungeon = run.dungeon or "Dungeon"
        for i = #runItems, 1, -1 do
          local item = runItems[i]
          if type(item) == "table" then
            local display = item.link or item.name or ("Item #" .. tostring(item.itemID or "?"))
            local plain = Strip(display)
            local rollers = {}
            if type(item.rolls) == "table" then
              for _, r in ipairs(item.rolls) do
                if type(r) == "table" and type(r.name) == "string" then
                  rollers[#rollers + 1] = r.name
                end
              end
            end
            local won = item.winnerIsMe == true
            local isNeed = item.myChoice == "need"
            local isAuto = (item.autoRolled == "greed" or item.autoRolled == "pass")
            if won then wonCount = wonCount + 1 end
            if isNeed then needCount = needCount + 1 end
            if isAuto then autoCount = autoCount + 1 end

            local outcome, metaColor
            if item.allPassed then
              outcome = "All passed"
              metaColor = { 0.56, 0.60, 0.68, 1 }
            elseif item.directLoot or item.winnerChoice == "loot" then
              local who = item.winnerIsMe and "You" or tostring(item.winner or "Player")
              outcome = ("Looted: %s"):format(who)
              metaColor = item.winnerIsMe and { 0.28, 0.90, 0.64, 1 } or { 0.48, 0.77, 1.0, 1 }
            elseif item.winner then
              local who = item.winnerIsMe and "You" or tostring(item.winner)
              outcome = (type(item.winnerRoll) == "number" and item.winnerRoll > 0)
                and ("Won: %s (%d)"):format(who, item.winnerRoll)
                or ("Won: %s"):format(who)
              metaColor = item.winnerIsMe and { 0.28, 0.90, 0.64, 1 } or { 0.86, 0.89, 0.94, 1 }
            else
              outcome = "Pending..."
              metaColor = { 0.66, 0.72, 0.80, 1 }
            end

            local rule = (item.itemID and lr and lr.GetAutoRule) and lr.GetAutoRule(item.itemID) or nil
            local ruleLbl = (rule == "greed" and "Greed") or (rule == "pass" and "Pass") or "Rule"
            local locLabel = (run.isWorld and type(item.zone) == "string" and item.zone ~= "")
              and ("World Loot · " .. item.zone)
              or dungeon
            local labelText = display
            if (item.count or 1) > 1 then labelText = labelText .. " x" .. tostring(item.count) end
            if (not mgr.state.runIdx and #runs > 1) or (run.isWorld and type(item.zone) == "string" and item.zone ~= "") then
              labelText = labelText .. "  |cff7f8a98" .. locLabel .. "|r"
            end

            local rec = {
              itemID = item.itemID,
              link = item.link,
              name = item.name or plain,
              label = labelText,
              icon = item.icon or ItemIcon(item.itemID),
              dungeon = locLabel,
              rolls = item.rolls,
              winner = item.winner,
              winnerIsMe = won,
              myChoice = item.myChoice,
              autoRolled = item.autoRolled,
              rule = rule,
              meta = outcome,
              metaColor = metaColor,
              search = (plain .. " " .. locLabel .. " " .. tostring(item.winner or "") .. " " .. table.concat(rollers, " ") .. " " .. tostring(item.itemID or "")):lower(),
            }
            if item.itemID and lr and lr.SetAutoRule then
              rec.actions = {
                {
                  label = ruleLbl,
                  width = 74,
                  dropdown = true,
                  primary = rule == "greed",
                  danger = rule == "pass",
                  getMenu = function(r)
                    local cur = (r.itemID and lr and lr.GetAutoRule) and lr.GetAutoRule(r.itemID) or nil
                    return {
                      title = "Auto-roll rule",
                      width = 212,
                      items = {
                        {
                          label = "Ask every time",
                          meta = "No rule",
                          selected = cur == nil,
                          onSelect = function() SetLootAutoRule(r, nil) end,
                        },
                        {
                          label = "Always Greed",
                          color = { 1.0, 0.86, 0.36, 1 },
                          selected = cur == "greed",
                          onSelect = function() SetLootAutoRule(r, "greed") end,
                        },
                        {
                          label = "Always Pass",
                          color = { 0.98, 0.46, 0.48, 1 },
                          selected = cur == "pass",
                          onSelect = function() SetLootAutoRule(r, "pass") end,
                        },
                      },
                    }
                  end,
                },
              }
            end
            items[#items + 1] = rec
          end
        end
      end
    end

    local dungeonRunCount, hasWorld = 0, false
    for _, run in ipairs(runs) do
      if type(run) == "table" then
        if run.isWorld then hasWorld = true else dungeonRunCount = dungeonRunCount + 1 end
      end
    end

    local maxRuns = (lr and lr.MaxHistoryRuns and lr.MaxHistoryRuns())
      or (Helper.db and Helper.db.lootRoll and tonumber(Helper.db.lootRoll.maxHistoryRuns)) or 10
    maxRuns = math.max(5, math.min(100, math.floor(maxRuns + 0.5)))

    return {
      title = ("Loot roll history (%d %s)"):format(#items, #items == 1 and "roll" or "rolls"),
      subtitle = hasWorld
        and ("Showing %d of %d dungeon/raid runs + World Loot. Right-click any item to cycle Auto-Greed / Auto-Pass."):format(dungeonRunCount, maxRuns)
        or ("Showing %d of %d saved dungeon/raid runs. Right-click any item to cycle Auto-Greed / Auto-Pass."):format(dungeonRunCount, maxRuns),
      items = items,
      counts = { all = #items, won = wonCount, need = needCount, auto = autoCount },
      showClear = true,
      canClear = #runs > 0,
      clearLabel = "Clear history",
      emptyText = #runs == 0
        and "No dungeon, raid, or world loot rolls recorded yet."
        or "No loot rolls match this filter or search.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "won" then return rec.winnerIsMe == true end
    if filter == "need" then return rec.myChoice == "need" end
    if filter == "auto" then return rec.autoRolled == "greed" or rec.autoRolled == "pass" end
    return true
  end,
  onRowRightClick = function(rec)
    CycleLootAutoRule(rec)
  end,
  onRowClick = function(rec)
    if type(rec.link) == "string" and type(HandleModifiedItemClick) == "function" then
      pcall(HandleModifiedItemClick, rec.link)
    end
  end,
  onTooltip = function(tip, rec)
    local shown = false
    if type(rec.link) == "string" and type(tip.SetHyperlink) == "function" then
      shown = pcall(tip.SetHyperlink, tip, rec.link)
    end
    if not shown then tip:SetText(rec.name or "Item", 1, 1, 1) end
    if rec.dungeon then
      tip:AddLine("Run: " .. rec.dungeon, 0.72, 0.78, 0.86)
    end
    if type(rec.rolls) == "table" and #rec.rolls > 0 then
      tip:AddLine(" ")
      tip:AddLine("Party rolls:", 0.22, 0.84, 0.62)
      for _, r in ipairs(rec.rolls) do
        if type(r) == "table" and type(r.name) == "string" then
          local tag = (r.choice == "need" and "Need") or (r.choice == "greed" and "Greed")
            or (r.choice == "pass" and "Pass") or (r.choice == "autopass" and "Auto-pass") or "Rolled"
          local who = r.isMe and "You" or r.name
          local right = (type(r.roll) == "number" and r.roll > 0) and ("%s (%d)"):format(tag, r.roll) or tag
          tip:AddDoubleLine(who, right, 0.92, 0.94, 0.96, 1, 0.88, 0.45)
        end
      end
    end
    if rec.itemID then
      tip:AddLine(" ")
      if rec.rule == "greed" then tip:AddLine("Auto-roll rule: Always Greed", 1.0, 0.84, 0.28)
      elseif rec.rule == "pass" then tip:AddLine("Auto-roll rule: Always Pass", 0.96, 0.42, 0.44) end
      tip:AddLine("Right-click: cycle Auto-Greed / Auto-Pass rule", 0.66, 0.72, 0.80)
    end
  end,
  onClear = function()
    if Helper.LootRoll and Helper.LootRoll.ClearHistory then
      Helper.LootRoll.ClearHistory()
    elseif Helper.db and Helper.db.lootRoll then
      Helper.db.lootRoll.history = { items = {}, runs = {} }
    end
    if Helper.RefreshSettings then Helper.RefreshSettings("Loot rolls") end
  end,
})

Managers.OpenLootHistory = function(tab, search)
  return lootHistoryMgr:Open(tab, search)
end
if Helper.LootRoll then Helper.LootRoll.OpenHistoryManager = Managers.OpenLootHistory end

-- #3 Quick Destroy Manager --------------------------------------------------------------------------------

local function DestroyDropMode(mgr)
  if not mgr then return nil end
  if mgr.filter == "included" then return "included" end
  if mgr.filter == "keep" then return "keep" end
  return mgr.state and mgr.state.dropTarget or nil
end

local function DestroyDropHint(mode)
  if mode == "included" then
    return "Drop or Alt-click bag items to INCLUDE in Quick destroy"
  elseif mode == "keep" then
    return "Drop or Alt-click bag items to PROTECT from Quick destroy"
  end
  return "Drop or Alt-click bag items (non-gray: destroy · gray: protect)"
end

local destroyMgr
destroyMgr = Manager.Create({
  frameName = "ReadyToWorkDestroyManagerWindow",
  icon = "INV_Gizmo_02",
  title = "Quick destroy lists",
  width = 660,
  metaWidth = 112,
  searchPlaceholder = "Search protected, included, or bag items...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "keep", label = "Protected", width = 96 },
    { key = "included", label = "Included", width = 92 },
    { key = "queue", label = "Queue", width = 78 },
  },
  barMode = "drop",
  dropHint = "Drop or Alt-click bag items (non-gray: destroy · gray: protect)",
  barButtons = {
    {
      key = "target",
      label = "Alt/Drop: Auto",
      width = 148,
      dropdown = true,
      labelFn = function(mgr)
        local m = DestroyDropMode(mgr)
        if m == "included" then return "Alt/Drop: Destroy" end
        if m == "keep" then return "Alt/Drop: Protect" end
        return "Alt/Drop: Auto"
      end,
      isActive = function(mgr) return DestroyDropMode(mgr) ~= nil end,
      getMenu = function(mgr)
        local curMode = DestroyDropMode(mgr)
        local function setMode(targetMode)
          if mgr.filter == "included" or mgr.filter == "keep" then
            mgr.filter = "all"
          end
          mgr.state.dropTarget = targetMode
        end
        return {
          title = "Alt-click / Drop target",
          width = 276,
          items = {
            {
              label = "Auto",
              meta = "Non-gray: Destroy · Gray: Protect",
              selected = curMode == nil,
              onSelect = function() setMode(nil) end,
            },
            {
              label = "Always Destroy list",
              color = { 0.98, 0.46, 0.48, 1 },
              selected = curMode == "included",
              onSelect = function() setMode("included") end,
            },
            {
              label = "Always Protect list",
              color = { 0.32, 0.92, 0.68, 1 },
              selected = curMode == "keep",
              onSelect = function() setMode("keep") end,
            },
          },
        }
      end,
    },
    {
      key = "bags",
      label = "+ From bags",
      width = 110,
      labelFn = function(mgr)
        return mgr.state.bagMode and "Back to lists" or "+ From bags"
      end,
      isActive = function(mgr) return mgr.state.bagMode == true end,
      onClick = function(mgr)
        mgr.state.bagMode = not mgr.state.bagMode
        mgr.page = 1
      end,
    },
  },
  onOpen = function(mgr)
    mgr.state.bagMode = false
    mgr.state.dropTarget = nil
  end,
  onFilterChanged = function(mgr)
    mgr.state.bagMode = false
  end,
  onDrop = function()
    if not (Helper.CursorBagItem and Helper.Destroy) then return false end
    local id, link, bag, slot = Helper.CursorBagItem()
    if not id then return false end
    local quality
    if type(bag) == "number" and type(slot) == "number" and C_Container and C_Container.GetContainerItemInfo then
      local info = C_Container.GetContainerItemInfo(bag, slot)
      quality = type(info) == "table" and Plain(info.quality) or nil
    end
    SafeClearCursor()
    if quality == nil and C_Item and C_Item.GetItemQualityByID then
      local ok, q = pcall(C_Item.GetItemQualityByID, id)
      if ok then quality = Plain(q) end
    end
    if Helper.Destroy.ToggleSmart then
      Helper.Destroy.ToggleSmart(id, link, quality, DestroyDropMode(destroyMgr))
    elseif Helper.Destroy.SetKept then
      Helper.Destroy.SetKept(id, link)
    end
    return true
  end,
  onRowRightClick = function(rec, mgr)
    if not (rec and rec.itemID and Helper.Destroy) then return end
    if mgr.state.bagMode and Helper.Destroy.ToggleSmart then
      Helper.Destroy.ToggleSmart(rec.itemID, rec.link or rec.name, rec.quality, DestroyDropMode(mgr))
    elseif rec.kind == "keep" and Helper.Destroy.SetKept then
      Helper.Destroy.SetKept(rec.itemID, nil)
    elseif rec.kind == "included" and Helper.Destroy.SetIncluded then
      Helper.Destroy.SetIncluded(rec.itemID, nil)
    elseif rec.kind == "queue" and Helper.Destroy.SetKept then
      Helper.Destroy.SetKept(rec.itemID, rec.link or rec.sortName)
    end
  end,
  getData = function(mgr)
    local db = Helper.db and Helper.db.destroy or {}
    local keep = type(db.keep) == "table" and db.keep or {}
    local included = type(db.included) == "table" and db.included or {}
    local destroy = Helper.Destroy

    local keepCount, incCount = 0, 0
    for _ in pairs(keep) do keepCount = keepCount + 1 end
    for _ in pairs(included) do incCount = incCount + 1 end
    local queueItems = (destroy and destroy.List and destroy.List(100)) or {}

    if mgr.state.bagMode then
      local cands = (destroy and destroy.BagCandidates and destroy.BagCandidates()) or {}
      local bagRows = {}
      for _, c in ipairs(cands) do
        local id, link, name = c.itemID, c.link, c.name
        local status = c.kept and "Protected" or (c.included and "Included" or ((c.count or 1) > 1 and ("x" .. c.count) or "In bags"))
        local color = c.kept and { 0.32, 0.92, 0.68, 1 } or (c.included and { 0.96, 0.56, 0.36, 1 } or { 0.72, 0.78, 0.86, 1 })
        bagRows[#bagRows + 1] = {
          itemID = id,
          link = link,
          label = link or name,
          sortName = name,
          quality = c.quality,
          icon = c.icon or ItemIcon(id),
          meta = status,
          metaColor = color,
          kind = "bag",
          search = (name .. " " .. tostring(id)):lower(),
          actions = {
            {
              label = c.kept and "Unprotect" or "Protect",
              width = 76,
              primary = not c.kept,
              onClick = function()
                if destroy and destroy.SetKept then
                  destroy.SetKept(id, (not c.kept) and (link or name) or nil)
                end
              end,
            },
            {
              label = c.included and "Exclude" or "Include",
              width = 68,
              danger = c.included == true,
              onClick = function()
                if destroy and destroy.SetIncluded then
                  destroy.SetIncluded(id, (not c.included) and (link or name) or nil)
                end
              end,
            },
          },
        }
      end
      return {
        title = ("Pick from bags (%d items)"):format(#bagRows),
        subtitle = "Protect items so Quick destroy never offers them, or Include items to offer them first.",
        items = bagRows,
        counts = { all = keepCount + incCount, keep = keepCount, included = incCount, queue = #queueItems },
        showClear = false,
        dropHint = DestroyDropHint(DestroyDropMode(mgr)),
        emptyText = "No unlocked items found in your bags.",
      }
    end

    local rows = {}
    for id, val in pairs(keep) do
      local raw = type(val) == "string" and val or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ("Item #" .. tostring(id))
      local plain = Strip(raw)
      local itemID = id
      rows[#rows + 1] = {
        itemID = itemID,
        link = type(val) == "string" and val or nil,
        label = raw,
        sortName = plain,
        icon = ItemIcon(itemID),
        kind = "keep",
        meta = "Protected",
        metaColor = { 0.32, 0.92, 0.68, 1 },
        search = (plain .. " protected " .. tostring(itemID)):lower(),
        actions = {
          {
            label = "Remove",
            width = 68,
            onClick = function()
              if destroy and destroy.SetKept then destroy.SetKept(itemID, nil) end
            end,
          },
        },
      }
    end
    for id, val in pairs(included) do
      local raw = type(val) == "string" and val or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ("Item #" .. tostring(id))
      local plain = Strip(raw)
      local itemID = id
      rows[#rows + 1] = {
        itemID = itemID,
        link = type(val) == "string" and val or nil,
        label = raw,
        sortName = plain,
        icon = ItemIcon(itemID),
        kind = "included",
        meta = "Included",
        metaColor = { 0.96, 0.56, 0.36, 1 },
        search = (plain .. " included " .. tostring(itemID)):lower(),
        actions = {
          {
            label = "Remove",
            width = 68,
            onClick = function()
              if destroy and destroy.SetIncluded then destroy.SetIncluded(itemID, nil) end
            end,
          },
        },
      }
    end
    table.sort(rows, ComparePlainName)

    if mgr.filter == "queue" then
      local qRows = {}
      for _, q in ipairs(queueItems) do
        local raw = q.link or ("Item #" .. tostring(q.itemID or "?"))
        local plain = Strip(raw)
        local itemID, link = q.itemID, q.link
        local valText = (q.value and q.value > 0 and Helper.Money) and Helper.Money(q.value) or "0c"
        if (q.count or 1) > 1 then valText = ("x%d · %s"):format(q.count, valText) end
        qRows[#qRows + 1] = {
          itemID = itemID,
          link = link,
          label = raw,
          sortName = plain,
          icon = q.icon or ItemIcon(itemID),
          kind = "queue",
          meta = valText,
          metaColor = { 0.96, 0.80, 0.36, 1 },
          search = (plain .. " queue " .. tostring(itemID or "")):lower(),
          actions = {
            {
              label = "Protect",
              width = 68,
              primary = true,
              onClick = function()
                if destroy and destroy.SetKept and itemID then destroy.SetKept(itemID, link or plain) end
              end,
            },
          },
        }
      end
      return {
        title = ("Quick destroy queue (%d)"):format(#qRows),
        subtitle = "Items currently queued for Quick destroy, cheapest first. Click Protect to keep an item safe.",
        items = qRows,
        counts = { all = keepCount + incCount, keep = keepCount, included = incCount, queue = #queueItems },
        showClear = false,
        emptyText = "Nothing is currently queued to destroy in your bags.",
      }
    end

    return {
      title = ("Quick destroy (%d protected · %d included)"):format(keepCount, incCount),
      subtitle = "Manage protected (never destroy) and manually included items, or click + From bags.",
      items = rows,
      counts = { all = keepCount + incCount, keep = keepCount, included = incCount, queue = #queueItems },
      showClear = true,
      canClear = #rows > 0,
      clearLabel = "Clear shown",
      dropHint = DestroyDropHint(DestroyDropMode(mgr)),
      emptyText = "No protected or included items yet. Drop a bag item above or click + From bags.",
    }
  end,
  matchesFilter = function(rec, filter, mgr)
    if mgr.state.bagMode or filter == "all" or filter == "queue" then return true end
    return rec.kind == filter
  end,
  onTooltip = function(tip, rec)
    local shown = false
    if type(rec.link) == "string" and type(tip.SetHyperlink) == "function" then
      shown = pcall(tip.SetHyperlink, tip, rec.link)
    end
    if not shown then tip:SetText(rec.sortName or rec.label or "Item", 1, 1, 1) end
    if rec.itemID then tip:AddLine("Item ID: " .. tostring(rec.itemID), 0.70, 0.76, 0.84) end
  end,
  onClear = function(_, matches)
    local db = Helper.db and Helper.db.destroy
    if not db then return end
    StoreEdit("destroy", "Clear Quick destroy list", function()
      for _, rec in ipairs(matches) do
        if rec.kind == "keep" and type(db.keep) == "table" then
          db.keep[rec.itemID] = nil
        elseif rec.kind == "included" and type(db.included) == "table" then
          db.included[rec.itemID] = nil
        end
      end
    end)
    if Helper.Destroy and Helper.Destroy.Refresh then Helper.Destroy.Refresh() end
    if Helper.RefreshSettings then Helper.RefreshSettings("Quick destroy") end
  end,
})

Managers.OpenQuickDestroy = function(tab, search)
  return destroyMgr:Open(tab, search)
end
if Helper.Destroy then Helper.Destroy.OpenManager = Managers.OpenQuickDestroy end

-- #4 Bar Profiles Manager ---------------------------------------------------------------------------------

local barProfilesMgr = Manager.Create({
  frameName = "ReadyToWorkBarProfilesWindow",
  icon = "INV_Misc_Book_09",
  title = "Bar profiles",
  width = 650,
  metaWidth = 116,
  searchPlaceholder = "Search profile name, spec, or pending spell...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "spec1", label = "Spec 1", width = 80 },
    { key = "spec2", label = "Spec 2", width = 80 },
    { key = "pending", label = "Pending", width = 88 },
  },
  barMode = "input",
  addPlaceholder = "New profile name (saves current bars)...",
  addLabel = "+ Save",
  addWidth = 86,
  onAdd = function(_, text)
    local name = (text or ""):match("^%s*(.-)%s*$")
    if name == "" or not (Helper.BarLayouts and Helper.BarLayouts.SaveNew) then return false end
    local ok = Helper.BarLayouts.SaveNew(name)
    if Helper.RefreshSettings then Helper.RefreshSettings("Bar profiles") end
    return ok == true
  end,
  getData = function(mgr)
    local bars = Helper.BarLayouts
    local ui = Helper.BarUI
    local spec = bars and bars.ActiveSpec and bars.ActiveSpec() or 1
    local own, other = {}, {}
    if bars and bars.Profiles then
      own, other = bars.Profiles(spec)
    end
    local pending = (bars and bars.PendingSpells and bars.PendingSpells(spec)) or {}

    local allProfiles = {}
    local s1Count, s2Count = 0, 0
    for _, group in ipairs({ own, other }) do
      for _, entry in ipairs(group) do
        if entry.spec == 1 then s1Count = s1Count + 1
        elseif entry.spec == 2 then s2Count = s2Count + 1 end
        local specLbl = (bars and bars.SpecName and bars.SpecName(entry.spec)) or ("Spec " .. tostring(entry.spec or 1))
        local eKey, eName, eActive = entry.key, entry.name, entry.active == true
        allProfiles[#allProfiles + 1] = {
          key = eKey,
          name = eName,
          label = eName,
          sortName = eName,
          spec = entry.spec or 1,
          active = eActive,
          icon = "Interface\\Icons\\INV_Misc_Book_09",
          meta = eActive and ("Active · " .. specLbl) or specLbl,
          metaColor = eActive and { 0.32, 0.92, 0.68, 1 } or { 0.72, 0.78, 0.86, 1 },
          search = (eName .. " " .. specLbl .. (eActive and " active" or "")):lower(),
          actions = {
            {
              label = "Load",
              width = 48,
              primary = not eActive,
              onClick = function()
                if bars and bars.Load then bars.Load(eKey, spec) end
                if Helper.RefreshSettings then Helper.RefreshSettings("Bar profiles") end
              end,
            },
            {
              label = "Copy",
              width = 48,
              onClick = function()
                if ui and ui.AskCopy then ui.AskCopy(eName) end
              end,
            },
            {
              label = "Rename",
              width = 58,
              onClick = function()
                if ui and ui.AskRename then ui.AskRename(eName) end
              end,
            },
            {
              label = "Delete",
              width = 54,
              danger = true,
              onClick = function()
                if ui and ui.AskDelete then ui.AskDelete(eName) end
              end,
            },
          },
        }
      end
    end

    if mgr.filter == "pending" then
      local pRows = {}
      for _, p in ipairs(pending) do
        local sid = p.entry and p.entry.id
        local sIcon = (sid and Helper.MaxSpells and Helper.MaxSpells.Icon and Helper.MaxSpells.Icon(sid)) or "Interface\\Icons\\INV_Misc_Book_03"
        pRows[#pRows + 1] = {
          id = sid,
          isSpell = true,
          slot = p.slot,
          label = p.label or ("Slot " .. tostring(p.slot)),
          icon = sIcon,
          meta = "Action slot " .. tostring(p.slot or "?"),
          metaColor = { 0.96, 0.80, 0.36, 1 },
          search = ((p.label or "") .. " slot " .. tostring(p.slot or "")):lower(),
          isPending = true,
        }
      end
      return {
        title = ("Pending talent spells (%d)"):format(#pRows),
        subtitle = "Unlearned spells saved in your active profile — placed automatically once you learn them.",
        items = pRows,
        counts = { all = #allProfiles, spec1 = s1Count, spec2 = s2Count, pending = #pending },
        emptyText = "No pending unlearned spells waiting for your active profile.",
      }
    end

    local specName = (bars and bars.SpecName and bars.SpecName(spec)) or ("Spec " .. tostring(spec))
    return {
      title = ("Bar profiles (%d saved)"):format(#allProfiles),
      subtitle = ("Active spec: %s. Type a name above and click + Save to snapshot your current action bars."):format(specName),
      items = allProfiles,
      counts = { all = #allProfiles, spec1 = s1Count, spec2 = s2Count, pending = #pending },
      emptyText = "No bar profiles saved yet. Enter a name above and click + Save.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "pending" then return rec.isPending == true end
    if filter == "spec1" then return rec.spec == 1 end
    if filter == "spec2" then return rec.spec == 2 end
    return not rec.isPending
  end,
  onTooltip = function(tip, rec)
    if rec.isPending and rec.id and type(tip.SetSpellByID) == "function" then
      local ok = pcall(tip.SetSpellByID, tip, rec.id)
      if ok then
        tip:AddLine("Waiting for action slot " .. tostring(rec.slot), 0.96, 0.80, 0.36)
        return
      end
    end
    tip:SetText(rec.label or "Bar profile", 1, 1, 1)
    if rec.meta then tip:AddLine(rec.meta, 0.72, 0.78, 0.86) end
  end,
})

Managers.OpenBarProfiles = function(tab, search)
  return barProfilesMgr:Open(tab, search)
end
if Helper.BarLayouts then Helper.BarLayouts.OpenManager = Managers.OpenBarProfiles end

-- #5 Auto-Open Containers Manager -------------------------------------------------------------------------

local autoOpenMgr = Manager.Create({
  frameName = "ReadyToWorkAutoOpenWindow",
  icon = "INV_Box_01",
  title = "Auto-open containers",
  width = 620,
  metaWidth = 128,
  searchPlaceholder = "Search container name or ID...",
  defaultFilter = "skip",
  filters = {
    { key = "skip", label = "Skipped", width = 90 },
    { key = "bags", label = "In bags", width = 88 },
    { key = "failed", label = "Failed", width = 82 },
  },
  barMode = "drop",
  dropHint = "Drop a container here — or Alt-click items in your bags",
  onDrop = function()
    if not (Helper.CursorBagItem and Helper.Opener and Helper.Opener.SetSkip) then return false end
    local id, link = Helper.CursorBagItem()
    if not id then return false end
    SafeClearCursor()
    StoreEdit("open", "Never auto-open container", function()
      Helper.Opener.SetSkip(id, link, true)
    end)
    if Helper.RefreshSettings then Helper.RefreshSettings("Auto-open") end
    return true
  end,
  footerButton = {
    label = "Retry failed",
    width = 104,
    onClick = function()
      if Helper.Opener and Helper.Opener.ClearFailed then
        Helper.Opener.ClearFailed()
      end
    end,
  },
  getData = function(mgr)
    local db = Helper.db and Helper.db.open or {}
    local skip = type(db.skip) == "table" and db.skip or {}
    local opener = Helper.Opener
    local openable = (opener and opener.Openable and opener.Openable()) or {}
    local failed = (opener and opener.FailedItems and opener.FailedItems()) or {}

    local skipCount, bagCount = 0, 0
    for _ in pairs(skip) do skipCount = skipCount + 1 end
    for _ in pairs(openable) do bagCount = bagCount + 1 end

    local rows = {}
    if mgr.filter == "skip" then
      for id, val in pairs(skip) do
        local raw = type(val) == "string" and val or ("Item #" .. tostring(id))
        local plain = Strip(raw)
        local itemID = id
        rows[#rows + 1] = {
          itemID = itemID,
          link = type(val) == "string" and val or nil,
          label = raw,
          sortName = plain,
          icon = ItemIcon(itemID, "Interface\\Icons\\INV_Box_01"),
          meta = "Never open",
          metaColor = { 0.96, 0.56, 0.36, 1 },
          search = (plain .. " " .. tostring(itemID)):lower(),
          actions = {
            {
              label = "Allow",
              width = 68,
              onClick = function()
                StoreEdit("open", "Allow auto-open container", function()
                  if opener and opener.SetSkip then opener.SetSkip(itemID, nil, false)
                  elseif type(db.skip) == "table" then db.skip[itemID] = nil end
                end)
                if Helper.RefreshSettings then Helper.RefreshSettings("Auto-open") end
              end,
            },
          },
        }
      end
      table.sort(rows, ComparePlainName)
    elseif mgr.filter == "bags" then
      for id, link in pairs(openable) do
        local raw = type(link) == "string" and link or ("Item #" .. tostring(id))
        local plain = Strip(raw)
        local isSkipped = skip[id] ~= nil
        local itemID = id
        rows[#rows + 1] = {
          itemID = itemID,
          link = type(link) == "string" and link or nil,
          label = raw,
          sortName = plain,
          icon = ItemIcon(itemID, "Interface\\Icons\\INV_Box_01"),
          meta = isSkipped and "Skipped" or "Will open",
          metaColor = isSkipped and { 0.96, 0.56, 0.36, 1 } or { 0.32, 0.92, 0.68, 1 },
          search = (plain .. " " .. tostring(itemID)):lower(),
          actions = {
            {
              label = isSkipped and "Allow" or "Skip",
              width = 68,
              primary = not isSkipped,
              onClick = function()
                StoreEdit("open", isSkipped and "Allow auto-open container" or "Never auto-open container", function()
                  if opener and opener.SetSkip then opener.SetSkip(itemID, link, not isSkipped)
                  elseif type(db.skip) == "table" then db.skip[itemID] = (not isSkipped) and raw or nil end
                end)
                if Helper.RefreshSettings then Helper.RefreshSettings("Auto-open") end
              end,
            },
          },
        }
      end
      table.sort(rows, ComparePlainName)
    else
      for _, f in ipairs(failed) do
        local raw = f.link or ("Item #" .. tostring(f.itemID or "?"))
        local plain = Strip(raw)
        local fKey = f.key
        rows[#rows + 1] = {
          key = fKey,
          itemID = f.itemID,
          link = f.link,
          label = raw,
          sortName = plain,
          icon = ItemIcon(f.itemID, "Interface\\Icons\\INV_Box_01"),
          meta = f.reason or "Failed",
          metaColor = { 0.96, 0.42, 0.44, 1 },
          search = (plain .. " " .. tostring(f.reason or "") .. " " .. tostring(f.itemID or "")):lower(),
          actions = {
            {
              label = "Retry",
              width = 68,
              primary = true,
              onClick = function()
                if opener and opener.ClearFailed then opener.ClearFailed(fKey) end
              end,
            },
          },
        }
      end
    end

    return {
      title = ("Auto-open containers (%d skipped)"):format(skipCount),
      subtitle = "Skip specific containers, inspect containers in your bags, or retry failed opens.",
      items = rows,
      counts = { skip = skipCount, bags = bagCount, failed = #failed },
      showClear = mgr.filter == "skip",
      canClear = mgr.filter == "skip" and skipCount > 0,
      clearLabel = "Clear skipped",
      showFooterBtn = true,
      footerLabel = #failed > 0 and ("Retry failed (%d)"):format(#failed) or "Retry failed",
      footerEnabled = #failed > 0,
      emptyText = mgr.filter == "skip"
        and "No containers on your never-open list. Drop a container above or pick from In bags."
        or (mgr.filter == "bags" and "No openable containers currently in your bags." or "No failed container opens recorded this session."),
    }
  end,
  onTooltip = function(tip, rec)
    local shown = false
    if type(rec.link) == "string" and type(tip.SetHyperlink) == "function" then
      shown = pcall(tip.SetHyperlink, tip, rec.link)
    end
    if not shown then tip:SetText(rec.sortName or rec.label or "Container", 1, 1, 1) end
    if rec.itemID then tip:AddLine("Item ID: " .. tostring(rec.itemID), 0.70, 0.76, 0.84) end
  end,
  onClear = function(_, matches)
    local db = Helper.db and Helper.db.open
    local opener = Helper.Opener
    StoreEdit("open", "Clear never-open list", function()
      for _, rec in ipairs(matches) do
        if opener and opener.SetSkip then opener.SetSkip(rec.itemID, nil, false)
        elseif db and type(db.skip) == "table" then db.skip[rec.itemID] = nil end
      end
    end)
    if Helper.RefreshSettings then Helper.RefreshSettings("Auto-open") end
  end,
})

Managers.OpenAutoOpen = function(tab, search)
  return autoOpenMgr:Open(tab, search)
end
if Helper.Opener then Helper.Opener.OpenManager = Managers.OpenAutoOpen end

-- #6 Minimap Buttons Manager ------------------------------------------------------------------------------

local minimapMgr = Manager.Create({
  frameName = "ReadyToWorkMinimapManagerWindow",
  icon = "INV_Misc_Spyglass_03",
  title = "Minimap buttons",
  width = 620,
  metaWidth = 112,
  searchPlaceholder = "Search addon button name or frame key...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "fan", label = "In fan", width = 80 },
    { key = "ignored", label = "Ignored", width = 86 },
    { key = "stale", label = "Not loaded", width = 102 },
  },
  footerButton = {
    label = "Prune stale",
    width = 108,
    onClick = function()
      if Helper.PruneIgnoredFanButtons then
        Helper.PruneIgnoredFanButtons()
      end
    end,
  },
  getData = function()
    local live = (Helper.FanEntries and Helper.FanEntries()) or {}
    local stale = (Helper.StaleIgnoredFanButtons and Helper.StaleIgnoredFanButtons()) or {}

    local rows = {}
    local fanCount, ignCount = 0, 0
    for _, entry in ipairs(live) do
      local isIgn = entry.ignored == true
      if isIgn then ignCount = ignCount + 1 else fanCount = fanCount + 1 end
      local eKey, eLabel = entry.key, entry.label or entry.key
      rows[#rows + 1] = {
        key = eKey,
        label = eLabel,
        sortName = Strip(eLabel),
        icon = entry.icon or "Interface\\Icons\\INV_Misc_Spyglass_03",
        kind = isIgn and "ignored" or "fan",
        ignored = isIgn,
        meta = isIgn and "On minimap" or "In fan",
        metaColor = isIgn and { 0.96, 0.80, 0.36, 1 } or { 0.32, 0.92, 0.68, 1 },
        search = (Strip(eLabel) .. " " .. tostring(eKey)):lower(),
        actions = {
          {
            label = isIgn and "To fan" or "To minimap",
            width = 86,
            primary = isIgn,
            onClick = function()
              StoreEdit("minimapFan", eLabel, function()
                if Helper.SetFanIgnored then Helper.SetFanIgnored(eKey, not isIgn) end
              end)
              if Helper.RefreshSettings then Helper.RefreshSettings("Minimap buttons") end
            end,
          },
        },
      }
    end
    for _, s in ipairs(stale) do
      local sKey = type(s) == "table" and s.key or tostring(s)
      local sLabel = type(s) == "table" and (s.label or sKey) or sKey
      rows[#rows + 1] = {
        key = sKey,
        label = sLabel,
        sortName = Strip(sLabel),
        icon = "Interface\\Icons\\INV_Misc_QuestionMark",
        kind = "stale",
        meta = "Not loaded",
        metaColor = { 0.66, 0.72, 0.80, 1 },
        search = (Strip(sLabel) .. " " .. tostring(sKey) .. " stale"):lower(),
        actions = {
          {
            label = "Forget",
            width = 72,
            danger = true,
            onClick = function()
              local db = Helper.db and Helper.db.minimapFan
              if not (db and type(db.ignored) == "table") then return end
              StoreEdit("minimapFan", "Forget stale minimap button", function()
                db.ignored[sKey] = nil
              end)
              if Helper.RefreshSettings then Helper.RefreshSettings("Minimap buttons") end
            end,
          },
        },
      }
    end
    table.sort(rows, ComparePlainName)

    return {
      title = ("Minimap buttons (%d in fan · %d ignored)"):format(fanCount, ignCount),
      subtitle = "Move buttons between the minimap fan and the minimap rim, or prune unloaded addons.",
      items = rows,
      counts = { all = #rows, fan = fanCount, ignored = ignCount, stale = #stale },
      showFooterBtn = true,
      footerLabel = #stale > 0 and ("Prune stale (%d)"):format(#stale) or "Prune stale",
      footerEnabled = #stale > 0,
      emptyText = "No minimap buttons match this filter.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "all" then return true end
    return rec.kind == filter
  end,
  onTooltip = function(tip, rec)
    tip:SetText(rec.label or "Minimap button", 1, 1, 1)
    tip:AddLine("Frame key: " .. tostring(rec.key), 0.70, 0.76, 0.84)
    tip:AddLine("State: " .. tostring(rec.meta or ""), 0.82, 0.88, 0.94)
  end,
})

Managers.OpenMinimapButtons = function(tab, search)
  return minimapMgr:Open(tab, search)
end
Helper.OpenMinimapManager = Managers.OpenMinimapButtons

-- #7 Mailbox Recipients Manager ---------------------------------------------------------------------------

local mailboxMgr = Manager.Create({
  frameName = "ReadyToWorkMailboxManagerWindow",
  icon = "INV_Letter_15",
  title = "Mailbox recipients",
  width = 640,
  metaWidth = 112,
  searchPlaceholder = "Search favorites, alts, or recent names...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "fav", label = "Favorites", width = 96 },
    { key = "alts", label = "Alts", width = 72 },
    { key = "recent", label = "Recent", width = 84 },
  },
  barMode = "input",
  addPlaceholder = "Add favorite name (e.g. First Last)...",
  addLabel = "+ Favorite",
  addWidth = 96,
  onAdd = function(_, text)
    local mail = Helper.Mailbox
    local clean = (text or ""):match("^%s*(.-)%s*$")
    if clean == "" or not (mail and mail.AddFavorite) then return false end
    return mail.AddFavorite(clean) == true
  end,
  getData = function()
    local mail = Helper.Mailbox
    local isOpen = mail and mail.IsOpen and mail.IsOpen() == true
    local favs = (mail and mail.Favorites and mail.Favorites()) or {}
    local alts, recent = {}, {}
    if mail and mail.Recipients then
      alts, recent = mail.Recipients()
    end

    local byLower, list = {}, {}
    local function addEntry(target, display, kind, icon)
      if type(target) ~= "string" or target == "" then return end
      local low = target:lower()
      local rec = byLower[low]
      if not rec then
        rec = {
          target = target,
          label = display or target,
          sortName = Strip(display or target),
          icon = icon or "Interface\\Icons\\INV_Letter_15",
          isFav = false,
          isAlt = false,
          isRecent = false,
        }
        byLower[low] = rec
        list[#list + 1] = rec
      end
      if kind == "fav" then rec.isFav = true
      elseif kind == "alt" then
        rec.isAlt = true
        if display and display ~= "" then rec.label = display; rec.sortName = Strip(display) end
      elseif kind == "recent" then rec.isRecent = true end
    end

    for _, name in ipairs(favs) do addEntry(name, name, "fav") end
    for _, alt in ipairs(alts) do
      if type(alt) == "table" then addEntry(alt.target, alt.label or alt.target, "alt")
      elseif type(alt) == "string" then addEntry(alt, alt, "alt") end
    end
    for _, name in ipairs(recent) do addEntry(name, name, "recent") end

    table.sort(list, function(a, b)
      if a.isFav ~= b.isFav then return a.isFav end
      if a.isAlt ~= b.isAlt then return a.isAlt end
      return ComparePlainName(a, b)
    end)

    for _, rec in ipairs(list) do
      local tags = {}
      if rec.isFav then tags[#tags + 1] = "Favorite" end
      if rec.isAlt then tags[#tags + 1] = "Alt" end
      if rec.isRecent then tags[#tags + 1] = "Recent" end
      rec.meta = table.concat(tags, " · ")
      rec.metaColor = rec.isFav and { 1.0, 0.84, 0.30, 1 } or (rec.isAlt and { 0.32, 0.92, 0.68, 1 } or { 0.72, 0.78, 0.86, 1 })
      rec.search = (rec.sortName .. " " .. rec.target .. " " .. rec.meta):lower()

      local target = rec.target
      local acts = {}
      if isOpen and mail and mail.FillRecipient then
        acts[#acts + 1] = {
          label = "Fill",
          width = 50,
          primary = true,
          onClick = function() mail.FillRecipient(target) end,
        }
      end
      acts[#acts + 1] = {
        label = rec.isFav and "Unstar" or "Star",
        width = 62,
        onClick = function()
          if not mail then return end
          if rec.isFav and mail.RemoveFavorite then mail.RemoveFavorite(target)
          elseif (not rec.isFav) and mail.AddFavorite then mail.AddFavorite(target) end
        end,
      }
      if rec.isRecent then
        acts[#acts + 1] = {
          label = "Remove",
          width = 66,
          danger = true,
          onClick = function()
            StoreEdit("mailbox", "Remove recent recipient", function()
              if mail and mail.RemoveRecent then mail.RemoveRecent(target) end
            end)
            if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
          end,
        }
      end
      rec.actions = acts
    end

    return {
      title = ("Mailbox recipients (%d favorites · %d alts)"):format(#favs, #alts),
      subtitle = "Same-faction alts, pinned favorites, and recent recipients. Forever two-word names are preserved.",
      items = list,
      counts = { all = #list, fav = #favs, alts = #alts, recent = #recent },
      showClear = true,
      canClear = #recent > 0,
      clearLabel = "Clear recent",
      emptyText = "No recipients found. Add a favorite name above (e.g. First Last) or mail someone in-game.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "fav" then return rec.isFav == true end
    if filter == "alts" then return rec.isAlt == true end
    if filter == "recent" then return rec.isRecent == true end
    return true
  end,
  onTooltip = function(tip, rec)
    tip:SetText(rec.label or rec.target or "Recipient", 1, 1, 1)
    tip:AddLine("Mail target: " .. tostring(rec.target), 0.74, 0.80, 0.88)
    if rec.meta and rec.meta ~= "" then tip:AddLine(rec.meta, 0.88, 0.84, 0.56) end
    tip:AddLine("Right-click: toggle Favorite star", 0.66, 0.72, 0.80)
  end,
  onRowRightClick = function(rec)
    local mail = Helper.Mailbox
    if not (mail and rec and rec.target) then return end
    if rec.isFav and mail.RemoveFavorite then mail.RemoveFavorite(rec.target)
    elseif (not rec.isFav) and mail.AddFavorite then mail.AddFavorite(rec.target) end
  end,
  onClear = function()
    local db = Helper.db and Helper.db.mailbox
    if not db then return end
    StoreEdit("mailbox", "Clear recent recipients", function()
      db.recent = {}
    end)
    if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
  end,
})

Managers.OpenMailbox = function(tab, search)
  return mailboxMgr:Open(tab, search)
end
if Helper.Mailbox then Helper.Mailbox.OpenManager = Managers.OpenMailbox end

-- #9 Characters Copy & Cleanup Manager --------------------------------------------------------------------

local CHAR_TOGGLES = {
  { key = "vendor", label = "Vendor", width = 74 },
  { key = "lootRoll", label = "Rolls", width = 66 },
  { key = "destroy", label = "Destroy", width = 74 },
  { key = "open", label = "Open", width = 66 },
  { key = "maxSpells", label = "Spells", width = 68 },
  { key = "talk", label = "Talk", width = 62 },
}

local function SelectedCharFeatures(mgr)
  local sel = mgr.state.selected
  if type(sel) ~= "table" then
    sel = {}
    for _, t in ipairs(CHAR_TOGGLES) do sel[t.key] = true end
    mgr.state.selected = sel
  end
  local out = {}
  for _, t in ipairs(CHAR_TOGGLES) do
    if sel[t.key] then out[#out + 1] = t.key end
  end
  return out, sel
end

local charactersMgr = Manager.Create({
  frameName = "ReadyToWorkCharactersWindow",
  icon = "INV_Misc_Gear_01",
  title = "Character settings copy & cleanup",
  width = 650,
  metaWidth = 158,
  searchPlaceholder = "Search character name, realm, or class...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "realm", label = "Same realm", width = 102 },
    { key = "class", label = "Same class", width = 102 },
  },
  barMode = "toggles",
  toggles = CHAR_TOGGLES,
  isToggleOn = function(mgr, key)
    local _, sel = SelectedCharFeatures(mgr)
    return sel[key] == true
  end,
  onToggle = function(mgr, key)
    local _, sel = SelectedCharFeatures(mgr)
    sel[key] = not sel[key]
    mgr.state.confirmDeleteKey = nil
  end,
  onOpen = function(mgr)
    local sel = {}
    for _, t in ipairs(CHAR_TOGGLES) do sel[t.key] = true end
    mgr.state.selected = sel
    mgr.state.confirmDeleteKey = nil
  end,
  onRowRightClick = function() end,
  getData = function(mgr)
    local selectedList = SelectedCharFeatures(mgr)
    local others = (Helper.Characters and Helper.Characters.List and Helper.Characters.List()) or {}
    local curChar
    if Helper.Characters and Helper.Characters.Current then
      local _, rec = Helper.Characters.Current()
      curChar = rec
    end
    local curRealm = curChar and curChar.realm or (type(GetRealmName) == "function" and Plain(GetRealmName())) or ""
    local curClass = curChar and curChar.class or (type(UnitClass) == "function" and Plain(select(2, UnitClass("player")))) or ""

    local realmCount, classCount = 0, 0
    local rows = {}
    for _, info in ipairs(others) do
      local sameRealm = curRealm ~= "" and info.realm == curRealm
      local sameClass = curClass ~= "" and info.class == curClass
      if sameRealm then realmCount = realmCount + 1 end
      if sameClass then classCount = classCount + 1 end
      local cKey = info.key
      local confirming = mgr.state.confirmDeleteKey == cKey
      local lvlText = info.level and ("Lv " .. tostring(info.level)) or nil
      local metaParts = {}
      if lvlText then metaParts[#metaParts + 1] = lvlText end
      if info.class then metaParts[#metaParts + 1] = info.class end
      if info.realm then metaParts[#metaParts + 1] = info.realm end

      rows[#rows + 1] = {
        key = cKey,
        label = info.name or info.label or cKey,
        sortName = Strip(info.name or info.label or cKey),
        icon = "Interface\\Icons\\INV_Misc_Gear_01",
        sameRealm = sameRealm,
        sameClass = sameClass,
        meta = table.concat(metaParts, " · "),
        metaColor = { 0.76, 0.82, 0.90, 1 },
        search = (tostring(info.label or "") .. " " .. tostring(info.name or "") .. " " .. tostring(info.realm or "") .. " " .. tostring(info.class or "")):lower(),
        actions = {
          {
            label = "Copy",
            width = 58,
            primary = true,
            enabled = #selectedList > 0,
            onClick = function()
              mgr.state.confirmDeleteKey = nil
              if Helper.Characters and Helper.Characters.CopySelected then
                Helper.Characters.CopySelected(cKey, selectedList)
              end
              if Helper.RefreshSettings then Helper.RefreshSettings("General") end
            end,
          },
          {
            label = confirming and "Confirm?" or "Delete",
            width = 72,
            danger = true,
            onClick = function()
              if mgr.state.confirmDeleteKey ~= cKey then
                mgr.state.confirmDeleteKey = cKey
                return
              end
              mgr.state.confirmDeleteKey = nil
              if Helper.Characters and Helper.Characters.Delete then
                Helper.Characters.Delete(cKey)
              end
              if Helper.RefreshSettings then Helper.RefreshSettings("General") end
            end,
          },
        },
      }
    end

    return {
      title = ("Characters (%d other%s)"):format(#rows, #rows == 1 and "" or "s"),
      subtitle = ("Toggle which %d of 6 per-character helpers to copy (single Undo step), or clean up deleted alts."):format(#selectedList),
      items = rows,
      counts = { all = #rows, realm = realmCount, class = classCount },
      emptyText = "Log in on another character on this account to copy settings or clean up old characters.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "realm" then return rec.sameRealm == true end
    if filter == "class" then return rec.sameClass == true end
    return true
  end,
  onTooltip = function(tip, rec)
    tip:SetText(rec.label or "Character", 1, 1, 1)
    if rec.meta and rec.meta ~= "" then tip:AddLine(rec.meta, 0.74, 0.80, 0.88) end
    tip:AddLine("Click Copy to import toggled helpers with one Undo step. Click Delete twice to remove saved data.", 0.66, 0.72, 0.80, true)
  end,
})

Managers.OpenCharacters = function(tab, search)
  return charactersMgr:Open(tab, search)
end
if Helper.Characters then Helper.Characters.OpenManager = Managers.OpenCharacters end

-- #10 Flight Routes Manager -------------------------------------------------------------------------------

local flightRoutesMgr = Manager.Create({
  frameName = "ReadyToWorkFlightRoutesWindow",
  icon = "Ability_Mount_Gryphon_01",
  title = "Flight routes",
  width = 660,
  metaWidth = 166,
  searchPlaceholder = "Search origin, destination, faction, or node ID...",
  defaultFilter = "learned",
  filters = {
    { key = "learned", label = "Learned", width = 92 },
    { key = "bundled", label = "Bundled", width = 92 },
    { key = "Alliance", label = "Alliance", width = 90 },
    { key = "Horde", label = "Horde", width = 80 },
  },
  getData = function(mgr)
    local flight = Helper.Flight
    local db = Helper.db and Helper.db.flight or {}
    local hasLegacy = false
    if flight and flight.SpeedInfo then
      local _, legacy = flight.SpeedInfo()
      hasLegacy = legacy == true
    end
    local learned, bundled = {}, {}
    if flight and flight.Routes then
      local l, b = flight.Routes()
      learned = type(l) == "table" and l or {}
      bundled = type(b) == "table" and b or {}
    end

    local allianceCount, hordeCount = 0, 0
    local rows = {}
    local function push(entry, isLearned)
      if entry.faction == "Alliance" then allianceCount = allianceCount + 1
      elseif entry.faction == "Horde" then hordeCount = hordeCount + 1 end
      local eKey = entry.key
      local meta = ("%s · %s · %s"):format(FormatClock(entry.seconds), tostring(entry.faction or "Shared"), tostring(entry.speedTag or "Base"))
      local acts
      if isLearned then
        acts = {
          {
            label = "Reset",
            width = 64,
            danger = true,
            onClick = function()
              if flight and flight.DeleteRoute then flight.DeleteRoute(eKey) end
            end,
          },
        }
      end
      rows[#rows + 1] = {
        key = eKey,
        label = entry.label or eKey,
        fullLabel = entry.fullLabel,
        sortName = Strip(entry.label or eKey),
        icon = "Interface\\Icons\\Ability_Mount_Gryphon_01",
        source = isLearned and "learned" or "bundled",
        faction = entry.faction or "Shared",
        seconds = entry.seconds or 0,
        baseSeconds = entry.baseSeconds or entry.seconds or 0,
        speedTag = entry.speedTag or "Base",
        meta = meta,
        metaColor = isLearned and { 0.32, 0.92, 0.68, 1 } or { 0.72, 0.78, 0.86, 1 },
        search = (tostring(entry.label or "") .. " " .. tostring(entry.fullLabel or "") .. " " .. tostring(entry.faction or "") .. " " .. tostring(eKey) .. " " .. tostring(entry.speedTag or "")):lower(),
        actions = acts,
      }
    end
    for _, e in ipairs(learned) do push(e, true) end
    for _, e in ipairs(bundled) do push(e, false) end

    local totalClock = (flight and flight.TotalClock and flight.TotalClock(db.totalSeconds or 0)) or "00:00:00"
    local speedDesc = hasLegacy and "+20% Legacy speed active" or "Base flight speed"
    return {
      title = ("Flight routes (%d learned · %d bundled)"):format(#learned, #bundled),
      subtitle = ("%s  ·  Lifetime in air: %s"):format(speedDesc, totalClock),
      items = rows,
      counts = { learned = #learned, bundled = #bundled, Alliance = allianceCount, Horde = hordeCount },
      showClear = mgr.filter == "learned",
      canClear = mgr.filter == "learned" and #learned > 0,
      clearLabel = "Clear learned",
      emptyText = mgr.filter == "learned"
        and "No learned flight routes recorded yet. Take a flight path to time it automatically."
        or "No flight routes match your search.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "learned" then return rec.source == "learned" end
    if filter == "bundled" then return rec.source == "bundled" end
    if filter == "Alliance" or filter == "Horde" then return rec.faction == filter end
    return true
  end,
  onTooltip = function(tip, rec)
    tip:SetText(rec.label or "Flight route", 1, 1, 1)
    if rec.fullLabel and rec.fullLabel ~= rec.label then
      tip:AddLine(rec.fullLabel, 0.78, 0.84, 0.92)
    end
    tip:AddLine(("Estimated time (%s): %s"):format(rec.speedTag, FormatClock(rec.seconds)), 0.32, 0.92, 0.68)
    tip:AddLine(("Base time: %s  ·  Faction: %s"):format(FormatClock(rec.baseSeconds), tostring(rec.faction)), 0.76, 0.82, 0.90)
    tip:AddLine("Key: " .. tostring(rec.key), 0.56, 0.62, 0.70)
  end,
  onClear = function(_, matches)
    local flight = Helper.Flight
    local deletedAny = false
    for _, rec in ipairs(matches) do
      if rec.source == "learned" and flight and flight.DeleteRoute then
        if flight.DeleteRoute(rec.key, true) then deletedAny = true end
      end
    end
    if deletedAny and Helper.RefreshSettings then Helper.RefreshSettings("Flight timer") end
  end,
})

Managers.OpenFlightRoutes = function(tab, search)
  return flightRoutesMgr:Open(tab, search)
end
if Helper.Flight then Helper.Flight.OpenManager = Managers.OpenFlightRoutes end

-- #11a What's New Searchable Changelog Manager ------------------------------------------------------------

local updatesMgr = Manager.Create({
  frameName = "ReadyToWorkUpdatesManagerWindow",
  icon = "INV_Scroll_03",
  title = "What's new — Release archive",
  width = 660,
  showIcon = false,
  metaWidth = 104,
  searchPlaceholder = "Search version or release note text...",
  defaultFilter = "all",
  filters = {
    { key = "all", label = "All", width = 68 },
    { key = "modules", label = "New modules", width = 110 },
    { key = "latest", label = "Latest", width = 78 },
  },
  onOpen = function()
    if Helper.Intro and Helper.Intro.MarkSeen then Helper.Intro.MarkSeen() end
  end,
  getData = function()
    local changelog = (Helper.Intro and Helper.Intro.Changelog) or {}
    local latestVer = changelog[1] and changelog[1].version or Helper.version
    local rows = {}
    local modCount, latestCount = 0, 0
    for idx, rel in ipairs(changelog) do
      local ver = tostring(rel.version or "")
      local isMod = rel.newModule == true
      local isLatest = (idx == 1) or (ver == latestVer)
      for nIdx, line in ipairs(rel.notes or {}) do
        if isMod then modCount = modCount + 1 end
        if isLatest then latestCount = latestCount + 1 end
        rows[#rows + 1] = {
          key = ver .. ":" .. nIdx,
          version = ver,
          label = line,
          fullText = line,
          isMod = isMod,
          isLatest = isLatest,
          moduleName = rel.moduleName,
          meta = isMod and ("v" .. ver .. " · New") or ("v" .. ver),
          metaColor = isMod and { 0.32, 0.92, 0.68, 1 } or { 0.72, 0.78, 0.86, 1 },
          search = ("v" .. ver .. " " .. tostring(rel.moduleName or "") .. " " .. line):lower(),
        }
      end
    end
    return {
      title = ("What's new (%d notes across %d releases)"):format(#rows, #changelog),
      subtitle = "Hover any row to read the full release note. Search by version or keyword.",
      items = rows,
      counts = { all = #rows, modules = modCount, latest = latestCount },
      emptyText = "No release notes match your search.",
    }
  end,
  matchesFilter = function(rec, filter)
    if filter == "modules" then return rec.isMod == true end
    if filter == "latest" then return rec.isLatest == true end
    return true
  end,
  onTooltip = function(tip, rec)
    tip:SetText("Version " .. tostring(rec.version or ""), 1, 1, 1)
    if rec.moduleName then tip:AddLine("New module: " .. tostring(rec.moduleName), 0.32, 0.92, 0.68) end
    tip:AddLine(rec.fullText or rec.label or "", 0.92, 0.94, 0.98, true)
  end,
})

Managers.OpenUpdates = function(tab, search)
  return updatesMgr:Open(tab, search)
end

-- #11b Diagnostics & Reference Browser (Gather Data / Spell Log / Quest Log) ------------------------------

local function FormatSkillVal(val)
  if type(val) == "table" then
    local parts = {}
    for _, v in ipairs(val) do parts[#parts + 1] = tostring(v) end
    return table.concat(parts, "/")
  end
  return tostring(val)
end

local function BuildGatherReferenceRows()
  local gd = Helper.GatherData
  if type(gd) ~= "table" then return {} end
  local rows = {}
  local function addMap(tbl, kind, fmt)
    if type(tbl) ~= "table" then return end
    for k, v in pairs(tbl) do
      local name = tostring(k):gsub("\t", " — ")
      local req = fmt(v)
      rows[#rows + 1] = {
        key = kind .. ":" .. name,
        label = name,
        sortName = name,
        kind = "gather",
        category = kind,
        meta = kind .. " · " .. req,
        metaColor = { 0.32, 0.92, 0.68, 1 },
        search = (name .. " " .. kind .. " " .. req):lower(),
      }
    end
  end
  addMap(gd.herbs, "Herb", function(v) return "Skill " .. FormatSkillVal(v) end)
  addMap(gd.mine, "Mining", function(v) return "Skill " .. FormatSkillVal(v) end)
  addMap(gd.lock, "Lockpick", function(v) return "Skill " .. FormatSkillVal(v) end)
  addMap(gd.pools, "Pool", function() return "Fishing pool" end)
  addMap(gd.fishZones, "Fishing", function(v)
    local req = math.max(1, tonumber(v) or 1)
    local sure = (tonumber(v) or 0) + 95
    return ("Min %d · Sure %d"):format(req, math.max(1, sure))
  end)
  addMap(gd.fishSubzones, "Subzone", function(v)
    local req = math.max(1, tonumber(v) or 1)
    local sure = (tonumber(v) or 0) + 95
    return ("Min %d · Sure %d"):format(req, math.max(1, sure))
  end)
  for _, band in ipairs({
    { "Corpse Level 1–9", "Skill 1" },
    { "Corpse Level 10–19", "Skill (level - 10) × 10 (10–90)" },
    { "Corpse Level 20–59", "Skill level × 5 (100–295)" },
    { "Corpse Level 60", "Skill 300" },
    { "Corpse Level 61", "Skill 305" },
    { "Corpse Level 62 (incl. The Beast)", "Skill 310" },
    { "Corpse Level 63 / Raid Boss (??)", "Skill 315" },
  }) do
    rows[#rows + 1] = {
      key = "Skinning:" .. band[1],
      label = band[1],
      sortName = band[1],
      kind = "gather",
      category = "Skinning",
      meta = "Skinning · " .. band[2],
      metaColor = { 0.32, 0.92, 0.68, 1 },
      search = (band[1] .. " skinning corpse boss " .. band[2]):lower(),
    }
  end
  table.sort(rows, ComparePlainName)
  return rows
end

local gatherCache
local diagMgr = Manager.Create({
  frameName = "ReadyToWorkDiagnosticsWindow",
  icon = "INV_Misc_Note_01",
  title = "Diagnostics & reference",
  width = 660,
  showIcon = false,
  metaWidth = 148,
  searchPlaceholder = "Search herb, vein, pool, zone, spell, or quest mob...",
  defaultFilter = "gather",
  filters = {
    { key = "gather", label = "Gather data", width = 104 },
    { key = "spells", label = "Spell log", width = 94 },
    { key = "quests", label = "Quest log", width = 94 },
  },
  getData = function(mgr)
    if not gatherCache then
      local built = BuildGatherReferenceRows()
      if #built > 0 or Helper.GatherData ~= nil then
        gatherCache = built
      end
    end
    local gatherRows = gatherCache or {}
    local spellLog = type(Helper.db and Helper.db.maxSpells and Helper.db.maxSpells.learnLog) == "table"
      and Helper.db.maxSpells.learnLog or {}
    local questLog = type(Helper.db and Helper.db.questKills and Helper.db.questKills.log) == "table"
      and Helper.db.questKills.log or {}

    local rows = {}
    if mgr.filter == "gather" then
      rows = gatherRows
    elseif mgr.filter == "spells" then
      for i = #spellLog, 1, -1 do
        local line = tostring(spellLog[i] or "")
        rows[#rows + 1] = {
          key = "spell:" .. i,
          label = line,
          fullText = line,
          kind = "spells",
          meta = "#" .. tostring(i),
          metaColor = { 0.72, 0.78, 0.86, 1 },
          search = line:lower(),
        }
      end
    else
      for i = #questLog, 1, -1 do
        local line = tostring(questLog[i] or "")
        rows[#rows + 1] = {
          key = "quest:" .. i,
          label = line,
          fullText = line,
          kind = "quests",
          meta = "#" .. tostring(i),
          metaColor = { 0.72, 0.78, 0.86, 1 },
          search = line:lower(),
        }
      end
    end

    local isLog = (mgr.filter == "spells" or mgr.filter == "quests")
    return {
      title = mgr.filter == "gather"
        and ("Gather reference (%d entries)"):format(#gatherRows)
        or (mgr.filter == "spells" and ("Spell rank log (%d)"):format(#spellLog) or ("Quest marker log (%d)"):format(#questLog)),
      subtitle = "Browse built-in Forever gathering skill tables or inspect Spell rank and Quest marker logs.",
      items = rows,
      counts = { gather = #gatherRows, spells = #spellLog, quests = #questLog },
      showClear = isLog,
      canClear = isLog and #rows > 0,
      clearLabel = "Clear log",
      emptyText = mgr.filter == "gather"
        and "No gathering entries match your search."
        or (mgr.filter == "spells" and "No spell rank changes logged yet." or "No quest mob diagnostics logged yet."),
    }
  end,
  onTooltip = function(tip, rec)
    tip:SetText(rec.category or "Diagnostic entry", 1, 1, 1)
    tip:AddLine(rec.fullText or rec.label or "", 0.92, 0.94, 0.98, true)
    if rec.meta and rec.meta ~= "" then tip:AddLine(rec.meta, 0.32, 0.92, 0.68) end
  end,
  onClear = function(mgr)
    if mgr.filter == "spells" and Helper.db and Helper.db.maxSpells then
      Helper.db.maxSpells.learnLog = {}
    elseif mgr.filter == "quests" and Helper.db and Helper.db.questKills then
      Helper.db.questKills.log = {}
    end
  end,
})

Managers.OpenDiagnostics = function(tab, search)
  local mapped = tab
  if tab == "gather" or tab == "herbs" or tab == "mining" or tab == "fishing"
    or tab == "skinning" or tab == "skin" or tab == "corpses" then
    mapped = "gather"
  elseif tab == "spells" or tab == "spell" then mapped = "spells"
  elseif tab == "quests" or tab == "quest" or tab == "questkills" then mapped = "quests" end
  return diagMgr:Open(mapped, search)
end

Helper.commands.diag = function(rest)
  local word = (rest or ""):match("^%s*(%S*)") or ""
  Managers.OpenDiagnostics(word ~= "" and word:lower() or nil)
end
Helper.help[#Helper.help + 1] = "/rtw diag [gather | spells | quests] - browse gathering data and diagnostic logs"

-- Unified Alt-Click Bag Shortcut into Open Item Managers, Vendors & Settings Pages ------------------------
-- Steps aside immediately at the Auction House or Trade so Bazaar and Blizzard UI keep full priority.
-- Exposes `_G.ReadyToWork_ClaimsBagAltClick()` so Bazaar (and sibling addons) can yield cleanly while
-- a vendor or ReadyToWork item manager is active, without breaking Alt-click anywhere else.

local BAG_ALT_CONFLICT_FRAMES = {
  "AuctionHouseFrame", "TradeFrame",
}
local SECONDARY_ALT_CONFLICT_FRAMES = {
  "MailFrame", "BankFrame", "GuildBankFrame",
}

local function HasBagAltConflict()
  for _, name in ipairs(BAG_ALT_CONFLICT_FRAMES) do
    local f = _G[name]
    if f and f.IsShown and f:IsShown() then return true end
  end
  return false
end

local function HasSecondaryAltConflict()
  for _, name in ipairs(SECONDARY_ALT_CONFLICT_FRAMES) do
    local f = _G[name]
    if f and f.IsShown and f:IsShown() then return true end
  end
  return false
end

local function ResolveBagSlot(link, itemLocation)
  if type(itemLocation) == "table" and type(itemLocation.IsBagAndSlot) == "function"
      and itemLocation:IsBagAndSlot() and type(itemLocation.GetBagAndSlot) == "function" then
    local bag, slot = itemLocation:GetBagAndSlot()
    bag, slot = Plain(bag), Plain(slot)
    if type(bag) == "number" and type(slot) == "number" then
      return bag, slot
    end
  end
  local wantID = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
  local foci = {}
  if type(GetMouseFoci) == "function" then
    local ok, list = pcall(GetMouseFoci)
    if ok and type(list) == "table" then foci = list end
  elseif type(GetMouseFocus) == "function" then
    local ok, f = pcall(GetMouseFocus)
    if ok and f then foci = { f } end
  end
  for _, f in ipairs(foci) do
    if type(f) == "table" and type(f.GetBagID) == "function" and type(f.GetID) == "function" then
      local okB, b = pcall(f.GetBagID, f)
      local okS, s = pcall(f.GetID, f)
      b, s = okB and Plain(b) or nil, okS and Plain(s) or nil
      if type(b) == "number" and type(s) == "number" and s > 0 and C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(b, s)
        local id = type(info) == "table" and Plain(info.itemID) or nil
        if type(id) == "number" and (not wantID or id == wantID) then
          return b, s
        end
      end
    end
  end
  return nil, nil
end

local function ActiveItemSettingsPage()
  local page = Helper.ActiveSettingsPage and Helper.ActiveSettingsPage() or nil
  if page == "vendor" or page == "destroy" or page == "lootRoll" or page == "open" then
    return page
  end
  return nil
end

function Managers.ClaimsBagAltClick()
  if HasBagAltConflict() then return false end
  local vWin = _G.ReadyToWorkVendorItemsWindow
  if vWin and vWin.IsShown and vWin:IsShown() then return true end
  local rWin = _G.ReadyToWorkLootRollRulesWindow
  if rWin and rWin.IsShown and rWin:IsShown() then return true end
  local dWin = destroyMgr and destroyMgr:GetFrame()
  if dWin and dWin:IsShown() then return true end
  local oWin = autoOpenMgr and autoOpenMgr:GetFrame()
  if oWin and oWin:IsShown() then return true end
  if HasSecondaryAltConflict() then return false end
  local mf = _G.MerchantFrame
  if mf and mf.IsShown and mf:IsShown() and Helper.Vendor then return true end
  if ActiveItemSettingsPage() ~= nil then return true end
  return false
end
_G.ReadyToWork_ClaimsBagAltClick = Managers.ClaimsBagAltClick

local function ToggleDestroyBagSlot(bag, slot, mode)
  if not (Helper.Destroy and C_Container and C_Container.GetContainerItemInfo) then return false end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  local id = type(info) == "table" and Plain(info.itemID) or nil
  if type(id) ~= "number" or id <= 0 then return false end
  local itemLink = Plain(info.hyperlink) or Plain(info.itemName) or ("Item #" .. tostring(id))
  local quality = Plain(info.quality)
  if Helper.Destroy.ToggleSmart then
    Helper.Destroy.ToggleSmart(id, itemLink, quality, mode)
  elseif mode == "included" and Helper.Destroy.SetIncluded then
    local db = Helper.db and Helper.db.destroy
    local has = type(db and db.included) == "table" and db.included[id] ~= nil
    Helper.Destroy.SetIncluded(id, (not has) and itemLink or nil)
  elseif Helper.Destroy.SetKept then
    local db = Helper.db and Helper.db.destroy
    local has = type(db and db.keep) == "table" and db.keep[id] ~= nil
    Helper.Destroy.SetKept(id, (not has) and itemLink or nil)
  end
  return true
end

local function ToggleAutoOpenBagSlot(bag, slot)
  if not (Helper.Opener and Helper.Opener.SetSkip and C_Container and C_Container.GetContainerItemInfo) then return false end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  local id = type(info) == "table" and Plain(info.itemID) or nil
  if type(id) ~= "number" or id <= 0 then return false end
  local itemLink = Plain(info.hyperlink) or Plain(info.itemName) or ("Item #" .. tostring(id))
  local db = Helper.db and Helper.db.open
  local skipped = type(db and db.skip) == "table" and db.skip[id] ~= nil
  StoreEdit("open", skipped and "Allow auto-open container" or "Never auto-open container", function()
    Helper.Opener.SetSkip(id, itemLink, not skipped)
  end)
  if Helper.RefreshSettings then Helper.RefreshSettings("Auto-open") end
  return true
end

function Managers.HandleBagAltClick(link, itemLocation)
  if not (type(IsAltKeyDown) == "function" and IsAltKeyDown()) then return false end
  if (type(IsShiftKeyDown) == "function" and IsShiftKeyDown())
      or (type(IsControlKeyDown) == "function" and IsControlKeyDown()) then
    return false
  end
  if HasBagAltConflict() then return false end
  local bag, slot = ResolveBagSlot(link, itemLocation)
  if type(bag) ~= "number" or type(slot) ~= "number" then return false end

  local vWin = _G.ReadyToWorkVendorItemsWindow
  if vWin and vWin.IsShown and vWin:IsShown() and Helper.Vendor and Helper.Vendor.ToggleBagSlot then
    return Helper.Vendor.ToggleBagSlot(bag, slot)
  end

  local rWin = _G.ReadyToWorkLootRollRulesWindow
  if rWin and rWin.IsShown and rWin:IsShown() and Helper.LootRoll and Helper.LootRoll.AltClickBagSlot then
    return Helper.LootRoll.AltClickBagSlot(bag, slot)
  end

  local dWin = destroyMgr and destroyMgr:GetFrame()
  if dWin and dWin:IsShown() then
    if ToggleDestroyBagSlot(bag, slot, DestroyDropMode(destroyMgr)) then
      destroyMgr:Refresh()
      return true
    end
    return false
  end

  local oWin = autoOpenMgr and autoOpenMgr:GetFrame()
  if oWin and oWin:IsShown() then
    if ToggleAutoOpenBagSlot(bag, slot) then
      autoOpenMgr:Refresh()
      return true
    end
    return false
  end

  if HasSecondaryAltConflict() then return false end

  local mf = _G.MerchantFrame
  if mf and mf.IsShown and mf:IsShown() and Helper.Vendor and Helper.Vendor.AltClickAtVendor then
    return Helper.Vendor.AltClickAtVendor(bag, slot)
  end

  local page = ActiveItemSettingsPage()
  if page == "vendor" and Helper.Vendor and Helper.Vendor.ToggleBagSlot then
    return Helper.Vendor.ToggleBagSlot(bag, slot)
  elseif page == "destroy" then
    return ToggleDestroyBagSlot(bag, slot, nil)
  elseif page == "lootRoll" and Helper.LootRoll and Helper.LootRoll.AltClickBagSlot then
    return Helper.LootRoll.AltClickBagSlot(bag, slot)
  elseif page == "open" then
    return ToggleAutoOpenBagSlot(bag, slot)
  end

  return false
end

if type(HandleModifiedItemClick) == "function" and type(hooksecurefunc) == "function" then
  hooksecurefunc("HandleModifiedItemClick", Managers.HandleBagAltClick)
end
