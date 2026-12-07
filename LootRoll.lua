-- High-visibility dungeon loot roll cards for low-vision accessibility, plus current-dungeon roll history.
--
-- Active only in 5-man dungeons (IsInInstance() == true, instanceType == "party") and off by default.
-- Replaces Blizzard's GroupLootFrame popups with oversized Need / Greed / Pass buttons (Pass separated from
-- Need/Greed to avoid misclicks), leaves Blizzard's default BoP StaticPopup confirmation intact, stacks up
-- to maxVisible cards with a "+N more waiting" banner, and logs rolls for the current dungeon until you
-- enter a new dungeon or reset the instance.

local _, Helper = ...

local LootRoll = {}
Helper.LootRoll = LootRoll

local MIN_BTN_SIZE, MAX_BTN_SIZE = 24, 96
local MIN_VISIBLE, MAX_VISIBLE = 1, 6
local OUTSIDE_GRACE = 15 * 60
local MAX_HISTORY_DUNGEONS = 10
local MAX_HISTORY_ITEMS = 200
local CARD_GAP = 8
local runSeq = 0

local ICON_NEED = "Interface\\Buttons\\UI-GroupLoot-Dice-Up"
local ICON_GREED = "Interface\\Buttons\\UI-GroupLoot-Coin-Up"
local ICON_PASS = "Interface\\Buttons\\UI-GroupLoot-Pass-Up"
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local QUALITY_COLORS = {
  [0] = { 0.66, 0.68, 0.72 },
  [1] = { 0.96, 0.97, 0.98 },
  [2] = { 0.22, 0.91, 0.22 },
  [3] = { 0.24, 0.66, 1.00 },
  [4] = { 0.81, 0.47, 1.00 },
  [5] = { 1.00, 0.62, 0.14 },
}

local BUTTON_STYLES = {
  need = {
    label = "NEED",
    icon = ICON_NEED,
    rollType = 1,
    bg = { 0.06, 0.25, 0.13, 0.96 },
    bgHover = { 0.10, 0.36, 0.19, 1.0 },
    border = { 0.22, 0.92, 0.48, 1.0 },
    text = { 0.86, 1.00, 0.90, 1.0 },
  },
  greed = {
    label = "GREED",
    icon = ICON_GREED,
    rollType = 2,
    bg = { 0.27, 0.20, 0.05, 0.96 },
    bgHover = { 0.38, 0.29, 0.08, 1.0 },
    border = { 1.00, 0.82, 0.22, 1.0 },
    text = { 1.00, 0.95, 0.78, 1.0 },
  },
  pass = {
    label = "PASS",
    icon = ICON_PASS,
    rollType = 0,
    bg = { 0.28, 0.07, 0.08, 0.96 },
    bgHover = { 0.40, 0.11, 0.12, 1.0 },
    border = { 0.98, 0.34, 0.36, 1.0 },
    text = { 1.00, 0.86, 0.86, 1.0 },
  },
}

local DISABLED_BG = { 0.10, 0.11, 0.13, 0.75 }
local DISABLED_BORDER = { 0.32, 0.34, 0.38, 0.65 }
local DISABLED_TEXT = { 0.48, 0.50, 0.54, 0.85 }

local CHILD_BUTTON_KEYS = {
  "NeedButton", "GreedButton", "PassButton", "DisenchantButton", "TransmogButton", "IconFrame",
}

local BINDING_CMDS = {
  need = "READYTOWORK_LOOT_NEED",
  greed = "READYTOWORK_LOOT_GREED",
  pass = "READYTOWORK_LOOT_PASS",
}

local BINDING_TITLES = {
  need = "Need",
  greed = "Greed",
  pass = "Pass",
}

local settings
local anchor, overflowBanner
local cardPool = {}
local activeRolls = {}     -- ordered list of live roll records
local activeByID = {}      -- [rollID] = record
local hijacked = {}        -- [rollID] = true for live rolls owned by RTW
local previewRolls = {}    -- ordered list of preview roll records
local previewActive = false
local previewBar
local previewStopCallback
local hidingPreviewBar = false
local syncingBar = false
local hooksInstalled = false
local hookedBlizzFrames = {}
local hookedContainer = false
local containerSuppressed = false
local suppressedFallback = {}
local refreshPending = false
local patterns

-- Secret-safe helpers -------------------------------------------------------------------------------------

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local function Read(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return Plain(v) end
end

local function Now()
  if type(time) == "function" then return time() end
  return math.floor((type(GetTime) == "function" and GetTime() or 0) + 0.5)
end

local function Clock()
  return type(GetTime) == "function" and GetTime() or 0
end

local function PlayerName()
  local name = Read(UnitName, "player")
  if type(name) == "string" and name ~= "" then return name end
  return type(_G.YOU) == "string" and _G.YOU or "You"
end

local function IsMe(name)
  name = Plain(name)
  if type(name) ~= "string" or name == "" then return false end
  local me = PlayerName():lower()
  local lower = name:lower()
  local you = (type(_G.YOU) == "string" and _G.YOU or "You"):lower()
  if lower == me or lower == you then return true end
  return lower:sub(1, #me + 1) == me .. "-" or lower:sub(1, #me + 1) == me .. " "
end

local function ItemIDOf(link)
  link = Plain(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("Hitem:(%d+)"))
end

local function QualityColor(quality)
  local c = QUALITY_COLORS[tonumber(quality) or 1]
  if c then return c[1], c[2], c[3] end
  if C_Item and type(C_Item.GetItemQualityColor) == "function" then
    local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
    if ok and r and g and b then return r, g, b end
  end
  if type(GetItemQualityColor) == "function" then
    local ok, r, g, b = pcall(GetItemQualityColor, quality)
    if ok and r and g and b then return r, g, b end
  end
  return 0.96, 0.97, 0.98
end

local function DisabledReasonText(reason)
  local r = tonumber(Plain(reason))
  local E = Enum and Enum.LootRollDisabledReason
  if r == (E and E.NotAllowed or 1) then
    return "Your class or spec cannot roll Need on this item."
  elseif r == (E and E.UniqueRestriction or 2) then
    return "You already have the maximum amount of this unique item."
  elseif r == (E and E.NotDisenchantable or 3) then
    return "This item cannot be disenchanted."
  elseif r == (E and E.InsufficientEnchantSkill or 4) then
    return "Your Enchanting skill is too low."
  elseif r == (E and E.GreedOnly or 5) then
    return "This item is Greed only."
  elseif r == (E and E.HasBetterExactItem or 6) then
    return "You already own a better version of this item."
  elseif r == (E and E.MissingProfession or 7) then
    return "You do not have the required profession for this item."
  end
  return "You cannot select this roll option."
end

local function FormatCountdown(sec)
  sec = math.max(0, math.floor(sec))
  if sec >= 60 then
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
  end
  return ("%ds"):format(sec)
end

local function InPartyDungeon()
  if type(IsInInstance) ~= "function" then return false end
  local ok, inInst, kind = pcall(IsInInstance)
  if not ok then return false end
  inInst, kind = Plain(inInst), Plain(kind)
  if inInst ~= true or kind ~= "party" then return false end
  local name, mapID
  if type(GetInstanceInfo) == "function" then
    local okI, n, _, _, _, _, _, _, m = pcall(GetInstanceInfo)
    if okI then
      name = Plain(n)
      mapID = tonumber(Plain(m))
    end
  end
  return true, (type(name) == "string" and name ~= "") and name or "Dungeon", mapID or 0
end

local function ReadRollItemInfo(rollID)
  if type(GetLootRollItemInfo) ~= "function" then return nil end
  local ok, texture, name, count, quality, bop, canNeed, canGreed, arg8, arg9, arg10 =
    pcall(GetLootRollItemInfo, rollID)
  if not ok then return nil end
  texture, name, count, quality, bop, canNeed, canGreed, arg8, arg9, arg10 =
    Plain(texture), Plain(name), Plain(count), Plain(quality), Plain(bop),
    Plain(canNeed), Plain(canGreed), Plain(arg8), Plain(arg9), Plain(arg10)
  if name == nil and texture == nil then return nil end
  local reasonNeed, reasonGreed
  if type(arg8) == "number" then
    reasonNeed, reasonGreed = arg8, arg9
  else
    reasonNeed, reasonGreed = arg9, arg10
  end
  return {
    texture = texture or FALLBACK_ICON,
    name = (type(name) == "string" and name ~= "") and name or "Unknown Item",
    count = math.max(1, tonumber(count) or 1),
    quality = tonumber(quality) or 1,
    bop = bop == true or bop == 1,
    canNeed = canNeed == true or canNeed == 1,
    canGreed = canGreed == true or canGreed == 1,
    reasonNeed = tonumber(reasonNeed) or 0,
    reasonGreed = tonumber(reasonGreed) or 0,
  }
end

local function ReadRollTimeLeftMs(rollID)
  if type(GetLootRollTimeLeft) ~= "function" then return nil end
  local left = Read(GetLootRollTimeLeft, rollID)
  return tonumber(left)
end

local function ReadRollDurationMs(rollID, eventRollTime)
  local dur = tonumber(Plain(eventRollTime))
  if dur and dur > 0 then return dur end
  if C_Loot and type(C_Loot.GetLootRollDuration) == "function" then
    local apiDur = tonumber(Read(C_Loot.GetLootRollDuration, rollID))
    if apiDur and apiDur > 0 then return apiDur end
  end
  local left = ReadRollTimeLeftMs(rollID)
  if left and left > 0 then return left end
  return 60000
end

local function ItemSubline(link, bop)
  local parts = {}
  if type(link) == "string" and link ~= "" then
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if type(getInfo) == "function" then
      local ok, _, _, _, _, _, _, subType, _, equipLoc = pcall(getInfo, link)
      if ok then
        subType = Plain(subType)
        equipLoc = Plain(equipLoc)
        local slotText = type(equipLoc) == "string" and equipLoc ~= "" and Plain(_G[equipLoc]) or nil
        if type(subType) == "string" and subType ~= "" then parts[#parts + 1] = subType end
        if type(slotText) == "string" and slotText ~= "" and slotText ~= subType then
          parts[#parts + 1] = slotText
        end
      end
    end
  end
  if bop then parts[#parts + 1] = "Bind on Pickup" end
  return table.concat(parts, "  ·  ")
end

-- Blizzard GroupLootFrame suppression ---------------------------------------------------------------------

local function IsEditMode(frame)
  if frame and frame.isInEditMode == true then return true end
  if EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive) == "function" then
    return Read(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame) == true
  end
  return false
end

local function IsProtectedInCombat(frame)
  if type(InCombatLockdown) ~= "function" or InCombatLockdown() ~= true then return false end
  if not frame or type(frame.IsProtected) ~= "function" then return false end
  return Read(frame.IsProtected, frame) == true
end

local function SetChildrenMouse(frame, enabled, savedMap)
  if not frame then return end
  local seen = {}
  local function handle(child)
    if not child or seen[child] or type(child) ~= "table" then return end
    seen[child] = true
    if child.IsForbidden and child:IsForbidden() then return end
    if IsProtectedInCombat(child) then return end
    if not child.EnableMouse then return end
    if not enabled then
      if savedMap and savedMap[child] == nil then
        local was = child.IsMouseEnabled and Read(child.IsMouseEnabled, child)
        savedMap[child] = (was ~= false)
      end
      pcall(child.EnableMouse, child, false)
    elseif not savedMap or savedMap[child] ~= false then
      pcall(child.EnableMouse, child, true)
    end
  end
  for _, key in ipairs(CHILD_BUTTON_KEYS) do
    handle(frame[key])
  end
  if type(frame.GetChildren) == "function" then
    local children = { pcall(frame.GetChildren, frame) }
    if children[1] then
      for i = 2, #children do
        handle(children[i])
      end
    end
  end
end

local function HasVisibleNonHijackedBlizzRoll()
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and not suppressedFallback[frame] and frame.IsShown and Read(frame.IsShown, frame) == true then
      local rid = frame.rollID
      if rid ~= nil and not hijacked[rid] and (ReadRollTimeLeftMs(rid) or 0) > 0 then
        return true
      end
    end
  end
  return false
end

local function SyncBlizzardContainer()
  if not GroupLootContainer then return end
  if IsEditMode(GroupLootContainer) then return end
  if GroupLootContainer.IsForbidden and GroupLootContainer:IsForbidden() then return end
  if HasVisibleNonHijackedBlizzRoll() then
    if containerSuppressed then
      containerSuppressed = false
      if GroupLootContainer.EnableMouse and not IsProtectedInCombat(GroupLootContainer) then
        pcall(GroupLootContainer.EnableMouse, GroupLootContainer, true)
      end
    end
    return
  end
  local shown = GroupLootContainer.IsShown and Read(GroupLootContainer.IsShown, GroupLootContainer) == true
  if next(hijacked) or containerSuppressed or (shown and settings and settings.enabled) then
    containerSuppressed = true
    if GroupLootContainer.EnableMouse then
      pcall(GroupLootContainer.EnableMouse, GroupLootContainer, false)
    end
    if not IsProtectedInCombat(GroupLootContainer) and GroupLootContainer.Hide then
      pcall(GroupLootContainer.Hide, GroupLootContainer)
    end
  end
end

local function RemoveFromBlizzContainer(frame)
  if type(GroupLootContainer_RemoveFrame) == "function" and GroupLootContainer then
    pcall(GroupLootContainer_RemoveFrame, GroupLootContainer, frame)
  end
end

local function SuppressBlizzardFrame(frame)
  if not frame or IsEditMode(frame) or IsEditMode(GroupLootContainer) then return end
  if frame.IsForbidden and frame:IsForbidden() then return end
  if not IsProtectedInCombat(frame) then
    if suppressedFallback[frame] then
      local saved = suppressedFallback[frame]
      suppressedFallback[frame] = nil
      if frame.SetAlpha then pcall(frame.SetAlpha, frame, saved.alpha or 1) end
    end
    if frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
    SetChildrenMouse(frame, false)
    RemoveFromBlizzContainer(frame)
    if frame.Hide then pcall(frame.Hide, frame) end
  else
    local saved = suppressedFallback[frame]
    if not saved then
      local cur = frame.GetAlpha and Read(frame.GetAlpha, frame)
      saved = { alpha = (type(cur) == "number" and cur > 0) and cur or 1, children = {} }
      suppressedFallback[frame] = saved
    end
    if frame.SetAlpha then pcall(frame.SetAlpha, frame, 0) end
    if frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
    SetChildrenMouse(frame, false, saved.children)
  end
  SyncBlizzardContainer()
end

local function SuppressBlizzardFrames()
  if not next(hijacked) then
    SyncBlizzardContainer()
    return
  end
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and frame.rollID and hijacked[frame.rollID] then
      SuppressBlizzardFrame(frame)
    end
  end
  SyncBlizzardContainer()
end

local function RestoreFallbackFrames()
  for frame, saved in pairs(suppressedFallback) do
    suppressedFallback[frame] = nil
    if frame and not (frame.IsForbidden and frame:IsForbidden()) then
      if frame.SetAlpha then pcall(frame.SetAlpha, frame, saved.alpha or 1) end
      local rid = frame.rollID
      local stillHijacked = rid ~= nil and hijacked[rid] == true
      local stillActive = not stillHijacked and rid ~= nil and (ReadRollTimeLeftMs(rid) or 0) > 0
      if stillActive and frame.IsShown and Read(frame.IsShown, frame) == true then
        if frame.EnableMouse then pcall(frame.EnableMouse, frame, true) end
        SetChildrenMouse(frame, true, saved.children)
      else
        if frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
        SetChildrenMouse(frame, false)
        if not IsProtectedInCombat(frame) then
          RemoveFromBlizzContainer(frame)
          if frame.Hide then pcall(frame.Hide, frame) end
        end
      end
    end
  end
  SyncBlizzardContainer()
end

local function EnsureBlizzardHooks()
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and not hookedBlizzFrames[frame] and type(frame.HookScript) == "function" then
      hookedBlizzFrames[frame] = true
      frame:HookScript("OnShow", function(self)
        if self.rollID and hijacked[self.rollID] then
          SuppressBlizzardFrame(self)
        end
      end)
    end
  end
  if not hookedContainer and GroupLootContainer and type(GroupLootContainer.HookScript) == "function" then
    hookedContainer = true
    GroupLootContainer:HookScript("OnShow", function()
      if settings and settings.enabled then
        SyncBlizzardContainer()
      end
    end)
  end
  if hooksInstalled then return end
  hooksInstalled = true
  if type(hooksecurefunc) == "function" then
    if type(GroupLootFrame_OpenNewFrame) == "function" then
      hooksecurefunc("GroupLootFrame_OpenNewFrame", function(rollID)
        if hijacked[rollID] then
          SuppressBlizzardFrames()
        end
      end)
    end
    if type(GroupLootContainer_AddFrame) == "function" then
      hooksecurefunc("GroupLootContainer_AddFrame", function()
        if next(hijacked) or containerSuppressed then
          SuppressBlizzardFrames()
        end
      end)
    end
    if type(GroupLootContainer_Update) == "function" then
      hooksecurefunc("GroupLootContainer_Update", function()
        if next(hijacked) or containerSuppressed then
          SyncBlizzardContainer()
        end
      end)
    end
  end
end

-- History management --------------------------------------------------------------------------------------

local function CoalesceSettingsRefresh()
  if refreshPending then return end
  if not (Helper.RefreshSettings) then return end
  refreshPending = true
  local function flush()
    refreshPending = false
    if Helper.RefreshSettings then Helper.RefreshSettings("lootRoll") end
  end
  if C_Timer and type(C_Timer.After) == "function" then
    C_Timer.After(0, flush)
  else
    flush()
  end
end

local function EnsureHistoryTable()
  if not settings then return nil end
  if type(settings.history) ~= "table" then settings.history = {} end
  local h = settings.history
  if type(h.items) ~= "table" then h.items = {} end
  if type(h.runs) ~= "table" then h.runs = {} end
  if #h.runs == 0 and type(h.dungeon) == "string" and h.dungeon ~= "" and #h.items > 0 then
    local id = h.runId or (tostring(h.startedAt or Now()) .. "-0")
    h.runId = id
    h.runs[1] = {
      id = id,
      dungeon = h.dungeon,
      mapID = h.mapID or 0,
      startedAt = h.startedAt or Now(),
      items = h.items,
    }
  end
  return h
end

local function EnsureActiveRunArchived(h)
  if not h or #h.items == 0 then return end
  if type(h.runs) ~= "table" then h.runs = {} end
  if h.runId and h.runs[1] and h.runs[1].id == h.runId then
    h.runs[1].dungeon = h.dungeon or h.runs[1].dungeon
    h.runs[1].items = h.items
    return
  end
  runSeq = runSeq + 1
  local started = h.startedAt or Now()
  local id = tostring(started) .. "-" .. tostring(runSeq)
  h.runId = id
  table.insert(h.runs, 1, {
    id = id,
    dungeon = h.dungeon or "Dungeon",
    mapID = h.mapID or 0,
    startedAt = started,
    items = h.items,
  })
  while #h.runs > MAX_HISTORY_DUNGEONS do
    table.remove(h.runs)
  end
end

local function ResetHistoryForDungeon(dungeonName, mapID)
  if not settings then return nil end
  local prev = EnsureHistoryTable()
  local runs = prev and type(prev.runs) == "table" and prev.runs or {}
  settings.history = {
    dungeon = dungeonName,
    mapID = mapID or 0,
    startedAt = Now(),
    items = {},
    runs = runs,
  }
  CoalesceSettingsRefresh()
  return settings.history
end

local function EnsureDungeonHistory(dungeonName, mapID)
  local h = EnsureHistoryTable()
  if not h then return nil end
  local now = Now()
  local different = (h.dungeon == nil)
    or ((mapID or 0) > 0 and (h.mapID or 0) > 0 and h.mapID ~= mapID)
    or (((mapID or 0) == 0 or (h.mapID or 0) == 0) and h.dungeon ~= dungeonName)
  local timedOut = h.outsideAt ~= nil and (now - h.outsideAt) > OUTSIDE_GRACE
  if different or h.resetPending == true or timedOut then
    return ResetHistoryForDungeon(dungeonName, mapID)
  end
  h.dungeon = dungeonName or h.dungeon
  if (mapID or 0) > 0 then h.mapID = mapID end
  h.outsideAt = nil
  h.resetPending = nil
  return h
end

local function RecordHistoryStart(roll)
  local inDungeon, dungeonName, mapID = InPartyDungeon()
  if not inDungeon then return nil end
  local h = EnsureDungeonHistory(dungeonName, mapID)
  if not h then return nil end
  for i = #h.items, 1, -1 do
    local existing = h.items[i]
    if existing.rollID == roll.rollID then
      existing.link = roll.link or existing.link
      existing.name = roll.name or existing.name
      existing.icon = roll.texture or existing.icon
      existing.quality = roll.quality or existing.quality
      existing.count = roll.count or existing.count
      existing.bop = roll.bop
      return existing
    end
  end
  local entry = {
    rollID = roll.rollID,
    itemID = roll.itemID or ItemIDOf(roll.link),
    link = roll.link,
    name = roll.name,
    icon = roll.texture,
    quality = roll.quality,
    count = roll.count,
    bop = roll.bop == true,
    at = Now(),
    rolls = {},
  }
  h.items[#h.items + 1] = entry
  while #h.items > MAX_HISTORY_ITEMS do
    table.remove(h.items, 1)
  end
  EnsureActiveRunArchived(h)
  CoalesceSettingsRefresh()
  return entry
end

local function FindHistoryByRollID(rollID)
  local h = EnsureHistoryTable()
  if not h then return nil end
  for i = #h.items, 1, -1 do
    if h.items[i].rollID == rollID then return h.items[i] end
  end
end

local function FindHistoryForChat(link, preferUnresolved)
  local h = EnsureHistoryTable()
  if not h or #h.items == 0 then return nil end
  local key = Helper.ItemLinkKey and Helper.ItemLinkKey(link) or nil
  local id = ItemIDOf(link)
  if not key and not id then return nil end
  local function matches(entry)
    if key and entry.link and Helper.ItemLinkKey and Helper.ItemLinkKey(entry.link) == key then
      return true
    end
    return id ~= nil and entry.itemID == id
  end
  if preferUnresolved ~= false then
    -- FIFO: match oldest unresolved entry first so duplicate drops resolve in order.
    for i = 1, #h.items do
      local entry = h.items[i]
      if not entry.resolved and matches(entry) then return entry end
    end
  end
  -- Fallback: newest matching entry within 120s (for late roll numbers arriving after win line).
  local now = Now()
  for i = #h.items, 1, -1 do
    local entry = h.items[i]
    if matches(entry) and (now - (entry.at or 0)) <= 120 then
      return entry
    end
  end
end

local function UpsertPartyRoll(entry, name, choice, rollNum, isSelf)
  if not entry then return end
  if type(entry.rolls) ~= "table" then entry.rolls = {} end
  local mine = isSelf == true or IsMe(name)
  local displayName = mine and PlayerName() or Plain(name)
  if type(displayName) ~= "string" or displayName == "" then return end
  local targetKey = displayName:lower()
  local rec
  for _, existing in ipairs(entry.rolls) do
    if type(existing.name) == "string" and existing.name:lower() == targetKey then
      rec = existing
      break
    end
  end
  if not rec then
    rec = { name = displayName, isMe = mine }
    entry.rolls[#entry.rolls + 1] = rec
  end
  if choice then rec.choice = choice end
  if type(rollNum) == "number" and rollNum > 0 then rec.roll = rollNum end
  if mine then
    rec.isMe = true
    if choice then entry.myChoice = choice end
    if type(rollNum) == "number" and rollNum > 0 then entry.myRoll = rollNum end
  end
  CoalesceSettingsRefresh()
end

-- Localized chat pattern parser (handles |HlootHistory:...|h prefixes in Forever 1.60.1) -----------------

local function LootFormat(fmt)
  if type(fmt) ~= "string" then return nil end
  local s, e = fmt:find("|HlootHistory:.-|h.-|h:?%s*")
  if not s then return fmt end
  local tagPos = tonumber(fmt:sub(s, e):match("%%(%d)%$"))
  local rest = fmt:sub(1, s - 1) .. fmt:sub(e + 1)
  if tagPos then
    rest = rest:gsub("%%(%d)%$", function(pos)
      local n = tonumber(pos)
      return "%" .. (n > tagPos and n - 1 or n) .. "$"
    end)
  end
  return rest
end

local function MakePattern(fmt)
  if type(fmt) ~= "string" or fmt == "" then return nil end
  local out, order, auto = {}, {}, 0
  local i, len = 1, #fmt
  while i <= len do
    local c = fmt:sub(i, i)
    if c == "%" then
      local pos, spec = fmt:match("^%%(%d+)%$([sd])", i)
      if pos then
        order[#order + 1] = tonumber(pos)
        out[#out + 1] = (spec == "d") and "(%d+)" or "(.+)"
        i = i + #pos + 3
      else
        local simple = fmt:sub(i + 1, i + 1)
        if simple == "s" or simple == "d" then
          auto = auto + 1
          order[#order + 1] = auto
          out[#out + 1] = (simple == "d") and "(%d+)" or "(.+)"
          i = i + 2
        elseif simple == "%" then
          out[#out + 1] = "%%"
          i = i + 2
        else
          out[#out + 1] = "%%"
          i = i + 1
        end
      end
    elseif c:find("[%(%)%.%+%-%*%?%[%]%^%$]") then
      out[#out + 1] = "%" .. c
      i = i + 1
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return { pattern = "^" .. table.concat(out) .. "$", order = order }
end

local function MatchPattern(p, text)
  if not p or type(text) ~= "string" then return nil end
  local stripped = text:gsub("|HlootHistory:[^|]*|h.-|h:?%s*", "")
  local caps = { stripped:match(p.pattern) }
  if #caps == 0 then
    local clean = stripped
      :gsub("|Hplayer:[^|]*|h%[?([^%]|]*)%]?|h", "%1")
      :gsub("|c%x%x%x%x%x%x%x%x([^|]*)|r", "%1")
    caps = { clean:match(p.pattern) }
  end
  if #caps == 0 then return nil end
  local args = {}
  for k, argIdx in ipairs(p.order) do
    local v = caps[k]
    if type(v) == "string" and not v:find("|Hitem:", 1, true) then
      v = v:gsub("|Hplayer:[^|]*|h%[?([^%]|]*)%]?|h", "%1")
        :gsub("|c%x%x%x%x%x%x%x%x", "")
        :gsub("|r", "")
    end
    args[argIdx] = v
  end
  return args
end

local function ExtractRollArgs(args)
  local link, num, name
  for _, v in pairs(args or {}) do
    if type(v) == "string" then
      if v:find("|Hitem:", 1, true) then
        link = link or v
      elseif not num and v:match("^%d+$") then
        num = tonumber(v)
      elseif v ~= "" then
        name = name or v
      end
    end
  end
  return link, num, name
end

local function Patterns()
  if patterns then return patterns end
  patterns = {
    needSelf = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_SELF)),
    greedSelf = MakePattern(LootFormat(_G.LOOT_ROLL_GREED_SELF)),
    passSelf = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_SELF)),
    passAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO)),
    passAutoF = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO_FEMALE)),
    needOther = MakePattern(LootFormat(_G.LOOT_ROLL_NEED)),
    greedOther = MakePattern(LootFormat(_G.LOOT_ROLL_GREED)),
    passOther = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED)),
    rolledNeed = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED)),
    rolledNeedBonus = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED_ROLE_BONUS)),
    rolledGreed = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_GREED)),
    youWon = MakePattern(LootFormat(_G.LOOT_ROLL_YOU_WON)),
    won = MakePattern(LootFormat(_G.LOOT_ROLL_WON)),
    allPassed = MakePattern(LootFormat(_G.LOOT_ROLL_ALL_PASSED)),
    reset = MakePattern(_G.INSTANCE_RESET_SUCCESS or "%s has been reset."),
    noSpam = {},
  }
  for _, kind in ipairs({ "NEED", "GREED" }) do
    for _, who in ipairs({ "YOU_WON", "WON" }) do
      local pat = MakePattern(LootFormat(_G["LOOT_ROLL_" .. who .. "_NO_SPAM_" .. kind]))
      if pat then
        patterns.noSpam[#patterns.noSpam + 1] = {
          p = pat,
          me = (who == "YOU_WON"),
          kind = kind:lower(),
        }
      end
    end
  end
  return patterns
end

local function OnLootChat(text)
  if not settings or not settings.enabled then return end
  local h = EnsureHistoryTable()
  if not h or #h.items == 0 then return end
  text = Plain(text)
  if type(text) ~= "string" or text == "" then return end
  local p = Patterns()

  for _, ns in ipairs(p.noSpam) do
    local a = MatchPattern(ns.p, text)
    if a then
      local link, num, name = ExtractRollArgs(a)
      if ns.me or not name then name = PlayerName() end
      local entry = link and FindHistoryForChat(link, true)
      if entry then
        UpsertPartyRoll(entry, name, ns.kind, num, ns.me)
        entry.winner = ns.me and PlayerName() or name
        entry.winnerIsMe = ns.me or IsMe(name)
        if num then entry.winnerRoll = num end
        entry.winnerChoice = ns.kind
        entry.resolved = true
        CoalesceSettingsRefresh()
      end
      return
    end
  end

  local a = MatchPattern(p.youWon, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then
      entry.winner = PlayerName()
      entry.winnerIsMe = true
      entry.winnerRoll = entry.myRoll or entry.winnerRoll
      entry.winnerChoice = entry.myChoice or entry.winnerChoice
      entry.resolved = true
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.won, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then
      entry.winner = IsMe(name) and PlayerName() or name
      entry.winnerIsMe = IsMe(name)
      for _, r in ipairs(entry.rolls or {}) do
        if type(r.name) == "string" and r.name:lower() == entry.winner:lower() then
          if r.roll then entry.winnerRoll = r.roll end
          if r.choice then entry.winnerChoice = r.choice end
          break
        end
      end
      entry.resolved = true
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.allPassed, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then
      entry.allPassed = true
      entry.resolved = true
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.rolledNeed, text) or MatchPattern(p.rolledNeedBonus, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then UpsertPartyRoll(entry, name, "need", num) end
    return
  end

  a = MatchPattern(p.rolledGreed, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then UpsertPartyRoll(entry, name, "greed", num) end
    return
  end

  a = MatchPattern(p.needSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then UpsertPartyRoll(entry, PlayerName(), "need", nil, true) end
    return
  end

  a = MatchPattern(p.greedSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then UpsertPartyRoll(entry, PlayerName(), "greed", nil, true) end
    return
  end

  a = MatchPattern(p.passSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then UpsertPartyRoll(entry, PlayerName(), "pass", nil, true) end
    return
  end

  a = MatchPattern(p.passAuto, text) or MatchPattern(p.passAutoF, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry then
      if not name or IsMe(name) then
        UpsertPartyRoll(entry, PlayerName(), "autopass", nil, true)
      else
        UpsertPartyRoll(entry, name, "pass")
      end
    end
    return
  end

  a = MatchPattern(p.needOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then UpsertPartyRoll(entry, name, "need") end
    return
  end

  a = MatchPattern(p.greedOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then UpsertPartyRoll(entry, name, "greed") end
    return
  end

  a = MatchPattern(p.passOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = link and FindHistoryForChat(link, true)
    if entry and name then UpsertPartyRoll(entry, name, "pass") end
  end
end

local function MergeLootHistoryDrop(info)
  if type(info) ~= "table" then return end
  local link = Plain(info.itemHyperlink)
  if type(link) ~= "string" or link == "" then return end
  local entry = FindHistoryForChat(link, true)
  if not entry then return end
  local S = Enum and Enum.EncounterLootDropRollState or {}
  local function mapState(st)
    if st == (S.NeedMainSpec or 0) or st == (S.NeedOffSpec or 1) then return "need" end
    if st == (S.Greed or 3) then return "greed" end
    if st == (S.Pass or 5) then return "pass" end
  end
  if type(info.rollInfos) == "table" then
    for _, r in ipairs(info.rollInfos) do
      if type(r) == "table" then
        local choice = mapState(Plain(r.state))
        local rollVal = tonumber(Plain(r.roll))
        local isSelf = Plain(r.isSelf) == true
        local name = isSelf and PlayerName() or Plain(r.playerName)
        if name and (choice or rollVal) then
          UpsertPartyRoll(entry, name, choice, rollVal, isSelf)
        end
      end
    end
  end
  if Plain(info.allPassed) == true then
    entry.allPassed = true
    entry.resolved = true
  elseif type(info.winner) == "table" then
    local wSelf = Plain(info.winner.isSelf) == true
    local wName = wSelf and PlayerName() or Plain(info.winner.playerName)
    if type(wName) == "string" and wName ~= "" then
      entry.winner = wName
      entry.winnerIsMe = wSelf or IsMe(wName)
      local wRoll = tonumber(Plain(info.winner.roll))
      if wRoll and wRoll > 0 then entry.winnerRoll = wRoll end
      local wChoice = mapState(Plain(info.winner.state))
      if wChoice then entry.winnerChoice = wChoice end
      entry.resolved = true
    end
  end
  CoalesceSettingsRefresh()
end

-- Accessible UI -------------------------------------------------------------------------------------------

local function ButtonSize()
  local s = settings and tonumber(settings.buttonSize) or 48
  return math.max(MIN_BTN_SIZE, math.min(MAX_BTN_SIZE, math.floor(s + 0.5)))
end

local function MaxVisible()
  local n = settings and tonumber(settings.maxVisible) or 3
  return math.max(MIN_VISIBLE, math.min(MAX_VISIBLE, math.floor(n + 0.5)))
end

local function GrowDirection()
  return (settings and settings.growDirection == "down") and "down" or "up"
end

local function CardMetrics()
  local s = ButtonSize()
  local pad = math.max(5, math.floor(2 + s * 0.13))
  local ngGap = math.max(4, math.floor(2 + s * 0.09))
  local passGap = math.max(10, math.floor(4 + s * 0.24))
  local btnW = math.floor(28 + s * 0.85)
  local btnIcon = math.max(14, math.floor(s * 0.65))
  local btnH = btnIcon + math.max(14, math.floor(10 + s * 0.18))
  local iconSize = math.max(22, math.floor(s * 0.72))
  local queueH = math.max(14, math.floor(10 + s * 0.17))
  local headerH = math.max(26, math.floor(12 + s * 0.56))
  local barH = math.max(5, math.floor(3 + s * 0.09))
  local cardW = pad * 2 + btnW * 3 + ngGap + passGap
  local cardH = pad + queueH + 3 + headerH + 4 + barH + 5 + btnH + pad
  return {
    s = s, pad = pad, ngGap = ngGap, passGap = passGap,
    btnW = btnW, btnH = btnH, btnIcon = btnIcon, iconSize = iconSize,
    queueH = queueH, headerH = headerH, barH = barH,
    cardW = cardW, cardH = cardH,
    queueFont = math.max(9, math.floor(7 + s * 0.09)),
    nameFont = math.max(10, math.floor(7 + s * 0.13)),
    subFont = math.max(9, math.floor(6 + s * 0.10)),
    timerFont = math.max(11, math.floor(7 + s * 0.15)),
    btnFont = math.max(9, math.floor(6 + s * 0.11)),
    keyFont = math.max(9, math.floor(6 + s * 0.09)),
  }
end

local function ApplyFont(fs, size)
  if not fs or not fs.SetFont then return end
  local font = (type(STANDARD_TEXT_FONT) == "string" and STANDARD_TEXT_FONT) or "Fonts\\FRIZQT__.TTF"
  pcall(fs.SetFont, fs, font, size, "OUTLINE")
end

local function SetSolid(tex, r, g, b, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  elseif tex.SetVertexColor then
    tex:SetVertexColor(r, g, b, a or 1)
  end
end

local function MakeBorder(frame, thickness)
  local edges = {}
  for _, side in ipairs({ "top", "bottom", "left", "right" }) do
    local t = frame:CreateTexture(nil, "BORDER")
    SetSolid(t, 1, 1, 1, 1)
    edges[side] = t
  end
  edges.top:SetPoint("TOPLEFT", 0, 0); edges.top:SetPoint("TOPRIGHT", 0, 0); edges.top:SetHeight(thickness)
  edges.bottom:SetPoint("BOTTOMLEFT", 0, 0); edges.bottom:SetPoint("BOTTOMRIGHT", 0, 0); edges.bottom:SetHeight(thickness)
  edges.left:SetPoint("TOPLEFT", 0, 0); edges.left:SetPoint("BOTTOMLEFT", 0, 0); edges.left:SetWidth(thickness)
  edges.right:SetPoint("TOPRIGHT", 0, 0); edges.right:SetPoint("BOTTOMRIGHT", 0, 0); edges.right:SetWidth(thickness)
  return function(r, g, b, a)
    for _, t in pairs(edges) do SetSolid(t, r, g, b, a or 1) end
  end
end

local function CurrentQueue()
  if #previewRolls > 0 then return previewRolls, true end
  return activeRolls, false
end

local LayoutCards, StopUpdates, SyncPreviewBar

local function FormatKey(key)
  key = Plain(key)
  if type(key) ~= "string" or key == "" then return nil end
  local out = key:upper()
  out = out:gsub("NUMPAD", "NUM")
  out = out:gsub("MIDDLEBUTTON", "M3")
  out = out:gsub("BUTTON(%d+)", "M%1")
  out = out:gsub("MOUSEWHEELUP", "MWU")
  out = out:gsub("MOUSEWHEELDOWN", "MWD")
  return out
end

function LootRoll.FormatKey(key)
  return FormatKey(key)
end

function LootRoll.BindingName(kind)
  return BINDING_CMDS[kind]
end

function LootRoll.GetBind(kind)
  local cmd = BINDING_CMDS[kind]
  if not cmd or type(GetBindingKey) ~= "function" then return nil, nil end
  local ok, key1 = pcall(GetBindingKey, cmd)
  key1 = ok and Plain(key1) or nil
  if type(key1) ~= "string" or key1 == "" then return nil, nil end
  return key1, FormatKey(key1)
end

function LootRoll.HasAnyBind()
  return LootRoll.GetBind("need") ~= nil
    or LootRoll.GetBind("greed") ~= nil
    or LootRoll.GetBind("pass") ~= nil
end

local function SaveCurrentBindings()
  if type(SaveBindings) == "function" and type(GetCurrentBindingSet) == "function" then
    local ok, setID = pcall(GetCurrentBindingSet)
    if ok and setID then pcall(SaveBindings, setID) end
  end
end

function LootRoll.SetBind(kind, combo)
  local cmd = BINDING_CMDS[kind]
  if not cmd or type(combo) ~= "string" or combo == "" then return false end
  if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
    Helper.Print("Cannot change keybinds during combat.")
    return false
  end
  if type(SetBinding) ~= "function" then return false end
  combo = combo:upper()
  local prevAction
  if type(GetBindingAction) == "function" then
    local ok, act = pcall(GetBindingAction, combo)
    prevAction = ok and Plain(act) or nil
  end
  if type(GetBindingKey) == "function" then
    local ok, k1, k2 = pcall(GetBindingKey, cmd)
    if ok then
      if type(k1) == "string" and k1 ~= "" then pcall(SetBinding, k1) end
      if type(k2) == "string" and k2 ~= "" then pcall(SetBinding, k2) end
    end
  end
  local okSet = pcall(SetBinding, combo, cmd)
  if not okSet then return false end
  SaveCurrentBindings()
  if type(prevAction) == "string" and prevAction ~= "" and prevAction ~= cmd then
    Helper.Print(("Bound %s to Loot roll: %s (replaced %s).")
      :format(FormatKey(combo) or combo, BINDING_TITLES[kind] or kind, prevAction))
  end
  LayoutCards()
  CoalesceSettingsRefresh()
  return true
end

function LootRoll.ClearBind(kind)
  local cmd = BINDING_CMDS[kind]
  if not cmd then return false end
  if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
    Helper.Print("Cannot change keybinds during combat.")
    return false
  end
  if type(GetBindingKey) ~= "function" or type(SetBinding) ~= "function" then return false end
  local ok, k1, k2 = pcall(GetBindingKey, cmd)
  if ok then
    if type(k1) == "string" and k1 ~= "" then pcall(SetBinding, k1) end
    if type(k2) == "string" and k2 ~= "" then pcall(SetBinding, k2) end
  end
  SaveCurrentBindings()
  LayoutCards()
  CoalesceSettingsRefresh()
  return true
end

local function DismissPreview(rollID)
  for i = #previewRolls, 1, -1 do
    if previewRolls[i].rollID == rollID then
      table.remove(previewRolls, i)
      break
    end
  end
  LayoutCards()
  if SyncPreviewBar then SyncPreviewBar() end
end

local function ShowCardTooltip(owner, roll)
  if not (GameTooltip and roll) then return end
  local side = "ANCHOR_RIGHT"
  if owner and owner.GetCenter and UIParent and UIParent.GetWidth then
    local cx = owner:GetCenter()
    local pw = UIParent:GetWidth()
    if cx and pw and cx > pw * 0.62 then side = "ANCHOR_LEFT" end
  end
  GameTooltip:SetOwner(owner, side)
  if not roll.preview and type(GameTooltip.SetLootRollItem) == "function" then
    local ok = pcall(GameTooltip.SetLootRollItem, GameTooltip, roll.rollID)
    if ok then GameTooltip:Show(); return end
  end
  if not roll.preview and type(roll.link) == "string" and type(GameTooltip.SetHyperlink) == "function" then
    local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, roll.link)
    if ok then GameTooltip:Show(); return end
  end
  local r, g, b = QualityColor(roll.quality)
  GameTooltip:SetText(roll.name or "Item", r, g, b)
  if roll.subline and roll.subline ~= "" then
    GameTooltip:AddLine(roll.subline, 0.85, 0.88, 0.92, true)
  end
  if roll.preview then
    GameTooltip:AddLine("Preview roll: clicking Need, Greed, or Pass only closes this sample card.", 0.25, 0.90, 0.62, true)
  end
  GameTooltip:Show()
end

local function BuildActionButton(card, kind)
  local style = BUTTON_STYLES[kind]
  local btn = CreateFrame("Button", nil, card)
  btn.kind = kind
  btn.style = style
  btn.bg = btn:CreateTexture(nil, "BACKGROUND")
  btn.bg:SetAllPoints()
  SetSolid(btn.bg, unpack(style.bg))
  btn.setBorder = MakeBorder(btn, 2)
  btn.setBorder(unpack(style.border))

  btn.icon = btn:CreateTexture(nil, "ARTWORK")
  btn.icon:SetTexture(style.icon)
  btn.icon:SetPoint("TOP", 0, -5)

  btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  btn.label:SetPoint("BOTTOM", 0, 4)
  btn.label:SetText(style.label)
  btn.label:SetTextColor(unpack(style.text))

  btn.keyBg = btn:CreateTexture(nil, "OVERLAY")
  SetSolid(btn.keyBg, 0.03, 0.04, 0.06, 0.88)
  btn.keyBg:SetPoint("TOPRIGHT", -3, -3)
  btn.keyBg:SetHeight(18)
  btn.keyBg:Hide()

  btn.keyText = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  btn.keyText:SetPoint("CENTER", btn.keyBg, "CENTER", 0, 0)
  btn.keyText:SetTextColor(1.0, 0.92, 0.42)
  btn.keyText:Hide()

  btn:SetScript("OnEnter", function(self)
    if self.disabled then
      if GameTooltip and self.disabledReason then
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(style.label .. " unavailable", 0.95, 0.44, 0.46)
        GameTooltip:AddLine(self.disabledReason, 1, 1, 1, true)
        GameTooltip:Show()
      end
      return
    end
    SetSolid(self.bg, unpack(style.bgHover))
    if GameTooltip then
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      local title = style.label
      if card.queueIndex == 1 and settings and settings.keybinds ~= false then
        local _, pretty = LootRoll.GetBind(kind)
        if pretty then title = title .. "  [" .. pretty .. "]" end
      end
      GameTooltip:SetText(title, style.border[1], style.border[2], style.border[3])
      if card.roll and card.roll.preview then
        GameTooltip:AddLine("Preview only — dismisses this sample card.", 0.82, 0.86, 0.90, true)
      elseif kind == "pass" then
        GameTooltip:AddLine("Pass on this item.", 0.85, 0.88, 0.92, true)
      elseif card.roll and card.roll.bop then
        GameTooltip:AddLine("Bind on Pickup — Blizzard's confirmation popup will appear.", 1, 0.82, 0.25, true)
      end
      GameTooltip:Show()
    end
  end)
  btn:SetScript("OnLeave", function(self)
    if self.disabled then
      SetSolid(self.bg, unpack(DISABLED_BG))
    else
      SetSolid(self.bg, unpack(style.bg))
    end
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
      GameTooltip:Hide()
    end
  end)
  btn:SetScript("OnClick", function(self)
    if self.disabled or not card.roll then return end
    local roll = card.roll
    if roll.preview then
      DismissPreview(roll.rollID)
      return
    end
    roll.pendingChoice = kind
    if type(RollOnLoot) == "function" then
      pcall(RollOnLoot, roll.rollID, style.rollType)
    end
  end)
  return btn
end

local function SetButtonEnabled(btn, enabled, reasonCode)
  local style = btn.style
  btn.disabled = not enabled
  btn.disabledReason = not enabled and DisabledReasonText(reasonCode) or nil
  if btn.SetEnabled then pcall(btn.SetEnabled, btn, true) end -- keep mouseover tooltip active when disabled
  if enabled then
    btn:SetAlpha(1)
    if btn.icon.SetDesaturated then pcall(btn.icon.SetDesaturated, btn.icon, false) end
    SetSolid(btn.bg, unpack(style.bg))
    btn.setBorder(unpack(style.border))
    btn.label:SetTextColor(unpack(style.text))
  else
    btn:SetAlpha(0.35)
    if btn.icon.SetDesaturated then pcall(btn.icon.SetDesaturated, btn.icon, true) end
    SetSolid(btn.bg, unpack(DISABLED_BG))
    btn.setBorder(unpack(DISABLED_BORDER))
    btn.label:SetTextColor(unpack(DISABLED_TEXT))
  end
end

local function EnsureAnchor()
  if anchor then return anchor end
  anchor = CreateFrame("Frame", "ReadyToWorkLootRollAnchor", UIParent)
  anchor:SetFrameStrata("HIGH")
  local m = CardMetrics()
  anchor:SetSize(m.cardW, m.cardH)
  anchor:Hide()
  if Helper.MakeMovable then
    Helper.MakeMovable(anchor, "lootRoll", false, "CENTER", "CENTER", 0, -170)
  else
    anchor:SetPoint("CENTER", UIParent, "CENTER", 0, -170)
  end
  -- Cards cover the anchor and handle dragging; anchor itself never traps clicks.
  if anchor.EnableMouse then anchor:EnableMouse(false) end
  if anchor.EnableMouseWheel then anchor:EnableMouseWheel(false) end

  overflowBanner = CreateFrame("Frame", "ReadyToWorkLootRollOverflow", anchor)
  if overflowBanner.EnableMouse then overflowBanner:EnableMouse(false) end
  overflowBanner:SetHeight(24)
  overflowBanner.bg = overflowBanner:CreateTexture(nil, "BACKGROUND")
  overflowBanner.bg:SetAllPoints()
  SetSolid(overflowBanner.bg, 0.06, 0.08, 0.11, 0.96)
  overflowBanner.setBorder = MakeBorder(overflowBanner, 2)
  overflowBanner.setBorder(0.22, 0.84, 0.62, 0.95)
  overflowBanner.text = overflowBanner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  overflowBanner.text:SetPoint("CENTER")
  ApplyFont(overflowBanner.text, 13)
  overflowBanner.text:SetTextColor(1.0, 0.88, 0.34)
  overflowBanner:Hide()

  return anchor
end

local function ForwardDragStart()
  if not anchor then return end
  anchor.moving = true
  anchor:StartMoving()
end

local function ForwardDragStop()
  if not anchor or not anchor.moving then return end
  anchor.moving = nil
  anchor:StopMovingOrSizing()
  if Helper.Frames and Helper.Frames.Save and anchor.GetPoint then
    local point, _, relPoint, x, y = anchor:GetPoint(1)
    if point then Helper.Frames.Save("lootRoll", point, relPoint, x, y) end
  end
end

local function SetCardMouse(card, enabled)
  if not card then return end
  if card.EnableMouse then card:EnableMouse(enabled) end
  if card.iconBtn and card.iconBtn.EnableMouse then card.iconBtn:EnableMouse(enabled) end
  if card.needBtn and card.needBtn.EnableMouse then card.needBtn:EnableMouse(enabled) end
  if card.greedBtn and card.greedBtn.EnableMouse then card.greedBtn:EnableMouse(enabled) end
  if card.passBtn and card.passBtn.EnableMouse then card.passBtn:EnableMouse(enabled) end
end

local function GetCard(index)
  if cardPool[index] then return cardPool[index] end
  EnsureAnchor()
  local card = CreateFrame("Frame", "ReadyToWorkLootRollCard" .. index, anchor)
  card:EnableMouse(true)
  card:RegisterForDrag("LeftButton")
  card:SetScript("OnDragStart", ForwardDragStart)
  card:SetScript("OnDragStop", ForwardDragStop)

  if Helper.Widgets and Helper.Widgets.Shadow then
    Helper.Widgets.Shadow(card, 12, 0.55)
  end

  card.bg = card:CreateTexture(nil, "BACKGROUND")
  card.bg:SetAllPoints()
  SetSolid(card.bg, 0.04, 0.045, 0.055, 0.97)
  card.setBorder = MakeBorder(card, 3)

  card.queueBg = card:CreateTexture(nil, "ARTWORK")
  SetSolid(card.queueBg, 0.08, 0.09, 0.11, 0.96)
  card.queueLine = card:CreateTexture(nil, "ARTWORK")
  SetSolid(card.queueLine, 1, 1, 1, 0.12)

  card.queueBadge = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.queueBadge:SetJustifyH("LEFT")

  card.queuePos = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.queuePos:SetJustifyH("RIGHT")

  card.iconBtn = CreateFrame("Button", nil, card)
  card.iconBtn.setBorder = MakeBorder(card.iconBtn, 2)
  card.iconBtn.tex = card.iconBtn:CreateTexture(nil, "ARTWORK")
  card.iconBtn.tex:SetPoint("TOPLEFT", 2, -2)
  card.iconBtn.tex:SetPoint("BOTTOMRIGHT", -2, 2)
  card.iconBtn.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)

  card.countText = card.iconBtn:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  card.countText:SetPoint("BOTTOMRIGHT", -3, 3)
  ApplyFont(card.countText, 16)

  card.bopBg = card.iconBtn:CreateTexture(nil, "OVERLAY")
  SetSolid(card.bopBg, 0.04, 0.04, 0.06, 0.88)
  card.bopBg:SetPoint("TOPLEFT", 2, -2)
  card.bopBg:SetSize(30, 15)
  card.bopBg:Hide()

  card.bopBadge = card.iconBtn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.bopBadge:SetPoint("CENTER", card.bopBg, "CENTER", 0, 0)
  ApplyFont(card.bopBadge, 11)
  card.bopBadge:SetText("BoP")
  card.bopBadge:SetTextColor(1.0, 0.56, 0.22)
  card.bopBadge:Hide()

  card.iconBtn:SetScript("OnEnter", function(self) ShowCardTooltip(self, card.roll) end)
  card.iconBtn:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  card.iconBtn:SetScript("OnClick", function()
    if card.roll and not card.roll.preview and card.roll.link and type(HandleModifiedItemClick) == "function" then
      pcall(HandleModifiedItemClick, card.roll.link)
    end
  end)

  card.timerText = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.timerText:SetJustifyH("RIGHT")

  card.nameText = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.nameText:SetJustifyH("LEFT")
  card.nameText:SetJustifyV("TOP")
  if card.nameText.SetMaxLines then card.nameText:SetMaxLines(2) end

  card.subText = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  card.subText:SetJustifyH("LEFT")
  card.subText:SetTextColor(0.80, 0.84, 0.90)

  card.barBg = card:CreateTexture(nil, "ARTWORK")
  SetSolid(card.barBg, 0.14, 0.16, 0.20, 0.95)

  card.bar = CreateFrame("StatusBar", nil, card)
  card.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
  card.bar:SetStatusBarColor(0.20, 0.84, 0.58)
  card.bar:SetMinMaxValues(0, 60000)
  card.bar:SetValue(60000)

  card.needBtn = BuildActionButton(card, "need")
  card.greedBtn = BuildActionButton(card, "greed")
  card.passBtn = BuildActionButton(card, "pass")

  card.passDivider = card:CreateTexture(nil, "ARTWORK")
  SetSolid(card.passDivider, 1, 1, 1, 0.18)

  SetCardMouse(card, false)
  card:Hide()
  cardPool[index] = card
  return card
end

local function ApplyCardGeometry(card, m)
  card:SetSize(m.cardW, m.cardH)

  card.queueBg:ClearAllPoints()
  card.queueBg:SetPoint("TOPLEFT", 3, -3)
  card.queueBg:SetPoint("TOPRIGHT", -3, -3)
  card.queueBg:SetHeight(m.queueH + 3)

  card.queueLine:ClearAllPoints()
  card.queueLine:SetPoint("TOPLEFT", 3, -(m.queueH + 6))
  card.queueLine:SetPoint("TOPRIGHT", -3, -(m.queueH + 6))
  card.queueLine:SetHeight(1)

  card.queueBadge:ClearAllPoints()
  card.queueBadge:SetPoint("LEFT", card.queueBg, "LEFT", m.pad - 1, 0)
  ApplyFont(card.queueBadge, m.queueFont)

  card.queuePos:ClearAllPoints()
  card.queuePos:SetPoint("RIGHT", card.queueBg, "RIGHT", -(m.pad - 1), 0)
  ApplyFont(card.queuePos, math.max(9, m.queueFont - 1))

  local contentTop = -(m.pad + m.queueH + 3)
  local iconGap = m.pad <= 6 and 6 or 8

  card.iconBtn:ClearAllPoints()
  card.iconBtn:SetPoint("TOPLEFT", m.pad, contentTop)
  card.iconBtn:SetSize(m.iconSize, m.iconSize)

  card.timerText:ClearAllPoints()
  card.timerText:SetPoint("TOPRIGHT", -m.pad, contentTop)
  ApplyFont(card.timerText, m.timerFont)

  local timerSpace = (settings and settings.showTimerText == false) and 0 or math.max(30, math.floor(m.timerFont * 2.5))
  card.nameText:ClearAllPoints()
  card.nameText:SetPoint("TOPLEFT", card.iconBtn, "TOPRIGHT", iconGap, 0)
  card.nameText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -(m.pad + timerSpace), contentTop)
  if card.nameText.SetMaxLines then card.nameText:SetMaxLines(m.headerH <= 32 and 1 or 2) end
  ApplyFont(card.nameText, m.nameFont)

  card.subText:ClearAllPoints()
  card.subText:SetPoint("BOTTOMLEFT", card.iconBtn, "BOTTOMRIGHT", iconGap, 0)
  card.subText:SetPoint("BOTTOMRIGHT", card, "TOPRIGHT", -m.pad, contentTop - m.headerH)
  if card.subText.SetWordWrap then card.subText:SetWordWrap(false) end
  ApplyFont(card.subText, m.subFont)

  local barY = contentTop - m.headerH - 4
  card.barBg:ClearAllPoints()
  card.barBg:SetPoint("TOPLEFT", m.pad, barY)
  card.barBg:SetPoint("TOPRIGHT", -m.pad, barY)
  card.barBg:SetHeight(m.barH)

  card.bar:ClearAllPoints()
  card.bar:SetPoint("TOPLEFT", m.pad, barY)
  card.bar:SetPoint("TOPRIGHT", -m.pad, barY)
  card.bar:SetHeight(m.barH)

  local btnY = m.pad
  local topIn = m.btnH <= 36 and -3 or -5
  local botIn = m.btnH <= 36 and 2 or 4

  card.needBtn:ClearAllPoints()
  card.needBtn:SetPoint("BOTTOMLEFT", m.pad, btnY)
  card.needBtn:SetSize(m.btnW, m.btnH)
  card.needBtn.icon:ClearAllPoints(); card.needBtn.icon:SetPoint("TOP", 0, topIn)
  card.needBtn.icon:SetSize(m.btnIcon, m.btnIcon)
  card.needBtn.label:ClearAllPoints(); card.needBtn.label:SetPoint("BOTTOM", 0, botIn)
  ApplyFont(card.needBtn.label, m.btnFont)
  ApplyFont(card.needBtn.keyText, m.keyFont)

  card.greedBtn:ClearAllPoints()
  card.greedBtn:SetPoint("BOTTOMLEFT", card.needBtn, "BOTTOMRIGHT", m.ngGap, 0)
  card.greedBtn:SetSize(m.btnW, m.btnH)
  card.greedBtn.icon:ClearAllPoints(); card.greedBtn.icon:SetPoint("TOP", 0, topIn)
  card.greedBtn.icon:SetSize(m.btnIcon, m.btnIcon)
  card.greedBtn.label:ClearAllPoints(); card.greedBtn.label:SetPoint("BOTTOM", 0, botIn)
  ApplyFont(card.greedBtn.label, m.btnFont)
  ApplyFont(card.greedBtn.keyText, m.keyFont)

  card.passDivider:ClearAllPoints()
  card.passDivider:SetPoint("LEFT", card.greedBtn, "RIGHT", math.floor(m.passGap / 2), 0)
  card.passDivider:SetSize(2, math.max(12, m.btnH - 8))

  card.passBtn:ClearAllPoints()
  card.passBtn:SetPoint("BOTTOMRIGHT", -m.pad, btnY)
  card.passBtn:SetSize(m.btnW, m.btnH)
  card.passBtn.icon:ClearAllPoints(); card.passBtn.icon:SetPoint("TOP", 0, topIn)
  card.passBtn.icon:SetSize(m.btnIcon, m.btnIcon)
  card.passBtn.label:ClearAllPoints(); card.passBtn.label:SetPoint("BOTTOM", 0, botIn)
  ApplyFont(card.passBtn.label, m.btnFont)
  ApplyFont(card.passBtn.keyText, m.keyFont)
end

local function UpdateCardTimerVisual(card, leftMs, durationMs)
  if leftMs < 0 then leftMs = 0 end
  card.bar:SetMinMaxValues(0, math.max(1, durationMs))
  card.bar:SetValue(leftMs)
  local sec = math.ceil(leftMs / 1000)
  if sec ~= card.lastSec then
    card.lastSec = sec
    if settings and settings.showTimerText ~= false then
      card.timerText:SetText(FormatCountdown(sec))
      card.timerText:Show()
    else
      card.timerText:Hide()
    end
    if sec <= 7 then
      card.bar:SetStatusBarColor(0.98, 0.28, 0.30)
      card.timerText:SetTextColor(1.0, 0.38, 0.40)
    elseif sec <= 15 then
      card.bar:SetStatusBarColor(1.00, 0.72, 0.16)
      card.timerText:SetTextColor(1.0, 0.84, 0.32)
    else
      card.bar:SetStatusBarColor(0.20, 0.84, 0.58)
      card.timerText:SetTextColor(0.96, 0.97, 0.98)
    end
  end
end

local function UpdateButtonKeyBadge(btn, showKey, keyLabel)
  if showKey and type(keyLabel) == "string" and keyLabel ~= "" then
    btn.keyText:SetText(keyLabel)
    local tw = btn.keyText.GetStringWidth and btn.keyText:GetStringWidth() or (#keyLabel * 8)
    btn.keyBg:SetWidth(math.max(24, math.ceil(tw) + 10))
    btn.keyBg:Show()
    btn.keyText:Show()
  else
    btn.keyBg:Hide()
    btn.keyText:Hide()
  end
end

local function PopulateCard(card, roll, m, queueIndex, queueTotal)
  card.roll = roll
  card.queueIndex = queueIndex or 1
  card.lastSec = nil
  ApplyCardGeometry(card, m)

  local isNext = (card.queueIndex == 1)
  local bindsActive = settings and settings.keybinds ~= false
  if isNext then
    SetSolid(card.queueBg, 0.09, 0.30, 0.20, 0.98)
    SetSolid(card.queueLine, 0.22, 0.88, 0.58, 0.90)
    local hasBinds = bindsActive and LootRoll.HasAnyBind()
    local tag
    if m.cardW < 280 then
      tag = hasBinds and "#1 · NEXT (KEYS)" or "#1 · NEXT"
    else
      tag = hasBinds and "#1  ·  NEXT (KEYBINDS)" or "#1  ·  NEXT IN QUEUE"
    end
    card.queueBadge:SetText(tag)
    card.queueBadge:SetTextColor(1.0, 0.90, 0.36)
    card.queuePos:SetText(("1 of %d"):format(queueTotal or 1))
    card.queuePos:SetTextColor(0.86, 1.0, 0.92)
  else
    SetSolid(card.queueBg, 0.08, 0.09, 0.11, 0.96)
    SetSolid(card.queueLine, 1, 1, 1, 0.10)
    card.queueBadge:SetText(("#%d  ·  QUEUED"):format(card.queueIndex))
    card.queueBadge:SetTextColor(0.72, 0.76, 0.82)
    card.queuePos:SetText(("%d of %d"):format(card.queueIndex, queueTotal or card.queueIndex))
    card.queuePos:SetTextColor(0.60, 0.64, 0.70)
  end

  local r, g, b = QualityColor(roll.quality)
  card.setBorder(r, g, b, isNext and 1.0 or 0.82)
  card.iconBtn.setBorder(r, g, b, 1.0)
  card.iconBtn.tex:SetTexture(roll.texture or FALLBACK_ICON)

  if (roll.count or 1) > 1 then
    card.countText:SetText(tostring(roll.count))
    card.countText:Show()
  else
    card.countText:Hide()
  end
  card.bopBg:SetShown(roll.bop == true)
  card.bopBadge:SetShown(roll.bop == true)

  card.nameText:SetText(roll.name or "Unknown Item")
  card.nameText:SetTextColor(r, g, b)

  if roll.confirming then
    card.subText:SetText(roll.confirming)
    card.subText:SetTextColor(1.0, 0.84, 0.25)
  else
    card.subText:SetText(roll.subline or "")
    card.subText:SetTextColor(0.80, 0.84, 0.90)
  end

  SetButtonEnabled(card.needBtn, roll.canNeed == true, roll.reasonNeed)
  SetButtonEnabled(card.greedBtn, roll.canGreed == true, roll.reasonGreed)
  SetButtonEnabled(card.passBtn, true, 0)

  local showKeys = isNext and bindsActive
  local _, needKey = LootRoll.GetBind("need")
  local _, greedKey = LootRoll.GetBind("greed")
  local _, passKey = LootRoll.GetBind("pass")
  UpdateButtonKeyBadge(card.needBtn, showKeys, needKey)
  UpdateButtonKeyBadge(card.greedBtn, showKeys, greedKey)
  UpdateButtonKeyBadge(card.passBtn, showKeys, passKey)

  local leftMs
  if roll.preview then
    leftMs = math.max(0, (roll.endClock - Clock()) * 1000)
  else
    leftMs = ReadRollTimeLeftMs(roll.rollID)
    if leftMs == nil then
      leftMs = math.max(0, (roll.endClock - Clock()) * 1000)
    end
  end
  UpdateCardTimerVisual(card, leftMs, roll.durationMs or 60000)
end

local function OnAnchorUpdate()
  local queue, isPreview = CurrentQueue()
  if #queue == 0 then
    StopUpdates()
    return
  end
  local nowClock = Clock()
  local expiredAny = false
  for i = #queue, 1, -1 do
    local roll = queue[i]
    local leftMs
    if isPreview then
      leftMs = (roll.endClock - nowClock) * 1000
    else
      leftMs = ReadRollTimeLeftMs(roll.rollID)
      if leftMs == nil then
        if type(GetLootRollTimeLeft) == "function" and ReadRollItemInfo(roll.rollID) == nil then
          leftMs = 0
        else
          leftMs = (roll.endClock - nowClock) * 1000
        end
      end
    end
    if leftMs <= 0 then
      if not isPreview then
        hijacked[roll.rollID] = nil
        activeByID[roll.rollID] = nil
      end
      table.remove(queue, i)
      expiredAny = true
    end
  end
  if expiredAny then
    if isPreview then
      if SyncPreviewBar then SyncPreviewBar() end
    else
      SyncBlizzardContainer()
    end
    LayoutCards()
    return
  end
  local limit = math.min(#queue, MaxVisible())
  for i = 1, limit do
    local card = cardPool[i]
    local roll = queue[i]
    if card and roll and card:IsShown() then
      local leftMs
      if isPreview then
        leftMs = math.max(0, (roll.endClock - nowClock) * 1000)
      else
        leftMs = ReadRollTimeLeftMs(roll.rollID)
        if leftMs == nil then
          leftMs = math.max(0, (roll.endClock - nowClock) * 1000)
        end
      end
      UpdateCardTimerVisual(card, leftMs, roll.durationMs or 60000)
    end
  end
end

StopUpdates = function()
  if anchor then
    anchor:SetScript("OnUpdate", nil)
    if anchor.EnableMouse then anchor:EnableMouse(false) end
    if anchor.EnableMouseWheel then anchor:EnableMouseWheel(false) end
    anchor:Hide()
  end
  for i = 1, #cardPool do
    cardPool[i].roll = nil
    SetCardMouse(cardPool[i], false)
    cardPool[i]:Hide()
  end
  if overflowBanner then
    if overflowBanner.EnableMouse then overflowBanner:EnableMouse(false) end
    overflowBanner:Hide()
  end
end

LayoutCards = function()
  local queue = CurrentQueue()
  local m = CardMetrics()
  if anchor then anchor:SetSize(m.cardW, m.cardH) end
  if #queue == 0 then
    StopUpdates()
    return
  end
  EnsureAnchor()
  anchor:SetSize(m.cardW, m.cardH)
  if anchor.EnableMouse then anchor:EnableMouse(false) end
  if anchor.EnableMouseWheel then anchor:EnableMouseWheel(false) end
  local unlockHiding = Helper.Unlock
    and ((Helper.Unlock.Active and Helper.Unlock.Active()) or (Helper.Unlock.Previewing and Helper.Unlock.Previewing()))
  if not unlockHiding and anchor.SetAlpha then anchor:SetAlpha(1) end

  local limit = MaxVisible()
  local visible = math.min(#queue, limit)
  local grow = GrowDirection()

  for i = 1, visible do
    local card = GetCard(i)
    PopulateCard(card, queue[i], m, i, #queue)
    card:ClearAllPoints()
    if i == 1 then
      card:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
    elseif grow == "down" then
      card:SetPoint("TOPLEFT", cardPool[i - 1], "BOTTOMLEFT", 0, -CARD_GAP)
    else
      card:SetPoint("BOTTOMLEFT", cardPool[i - 1], "TOPLEFT", 0, CARD_GAP)
    end
    if card.SetAlpha then card:SetAlpha(1) end
    SetCardMouse(card, true)
    card:Show()
  end
  for i = visible + 1, #cardPool do
    cardPool[i].roll = nil
    SetCardMouse(cardPool[i], false)
    cardPool[i]:Hide()
  end

  local extra = #queue - visible
  if extra > 0 then
    overflowBanner:SetSize(m.cardW, m.s <= 36 and 20 or 24)
    ApplyFont(overflowBanner.text, math.max(10, m.queueFont + 1))
    overflowBanner.text:SetText(("+%d more %s waiting"):format(extra, extra == 1 and "item" or "items"))
    overflowBanner:ClearAllPoints()
    if grow == "down" then
      overflowBanner:SetPoint("TOPLEFT", cardPool[visible], "BOTTOMLEFT", 0, -CARD_GAP)
    else
      overflowBanner:SetPoint("BOTTOMLEFT", cardPool[visible], "TOPLEFT", 0, CARD_GAP)
    end
    overflowBanner:Show()
  else
    overflowBanner:Hide()
  end

  anchor:Show()
  anchor:SetScript("OnUpdate", OnAnchorUpdate)
end

-- Live roll lifecycle -------------------------------------------------------------------------------------

local function IngestRoll(rollID, eventRollTime)
  if not settings or not settings.enabled then return false end
  if not InPartyDungeon() then return false end
  if type(rollID) ~= "number" then return false end

  if LootRoll.IsPreviewing() then
    LootRoll.HidePreview(true)
  end

  EnsureBlizzardHooks()

  local info = ReadRollItemInfo(rollID)
  if not info then return false end
  local link = Read(GetLootRollItemLink, rollID)
  local durationMs = ReadRollDurationMs(rollID, eventRollTime)
  local leftMs = ReadRollTimeLeftMs(rollID) or durationMs

  local existing = activeByID[rollID]
  if existing then
    existing.texture = info.texture
    existing.name = info.name
    existing.count = info.count
    existing.quality = info.quality
    existing.bop = info.bop
    existing.canNeed = info.canNeed
    existing.canGreed = info.canGreed
    existing.reasonNeed = info.reasonNeed
    existing.reasonGreed = info.reasonGreed
    existing.link = link or existing.link
    existing.subline = ItemSubline(existing.link, existing.bop)
  else
    local roll = {
      rollID = rollID,
      texture = info.texture,
      name = info.name,
      count = info.count,
      quality = info.quality,
      bop = info.bop,
      canNeed = info.canNeed,
      canGreed = info.canGreed,
      reasonNeed = info.reasonNeed,
      reasonGreed = info.reasonGreed,
      link = link,
      itemID = ItemIDOf(link),
      subline = ItemSubline(link, info.bop),
      durationMs = durationMs,
      endClock = Clock() + (leftMs / 1000),
    }
    activeRolls[#activeRolls + 1] = roll
    activeByID[rollID] = roll
    RecordHistoryStart(roll)
  end

  hijacked[rollID] = true
  SuppressBlizzardFrames()
  LayoutCards()
  return true
end

local function FinishRoll(rollID)
  local roll = activeByID[rollID]
  hijacked[rollID] = nil
  if not roll then return end
  activeByID[rollID] = nil
  for i = #activeRolls, 1, -1 do
    if activeRolls[i].rollID == rollID then
      table.remove(activeRolls, i)
      break
    end
  end
  local entry = FindHistoryByRollID(rollID)
  if entry and not entry.myChoice then
    if roll.pendingChoice then
      UpsertPartyRoll(entry, PlayerName(), roll.pendingChoice, nil, true)
    else
      UpsertPartyRoll(entry, PlayerName(), "autopass", nil, true)
    end
  end
  LayoutCards()
  SyncBlizzardContainer()
  CoalesceSettingsRefresh()
end

local function FinishAllRolls()
  if #activeRolls == 0 then
    SyncBlizzardContainer()
    return
  end
  local ids = {}
  for i = 1, #activeRolls do ids[i] = activeRolls[i].rollID end
  for i = 1, #ids do FinishRoll(ids[i]) end
end

local function RecoverActiveRolls()
  if not settings or not settings.enabled then return end
  if not InPartyDungeon() then return end
  if type(GetActiveLootRollIDs) ~= "function" then return end
  local ok, list = pcall(GetActiveLootRollIDs)
  if not ok or type(list) ~= "table" then return end
  for _, rollID in ipairs(list) do
    local id = tonumber(Plain(rollID))
    if id then IngestRoll(id) end
  end
end

local function ReleaseAllToBlizzard()
  local snapshot = {}
  for i = 1, #activeRolls do
    snapshot[i] = activeRolls[i]
  end
  for k in pairs(hijacked) do hijacked[k] = nil end
  for k in pairs(activeByID) do activeByID[k] = nil end
  for i = #activeRolls, 1, -1 do activeRolls[i] = nil end
  containerSuppressed = false
  if GroupLootContainer and GroupLootContainer.EnableMouse and not IsProtectedInCombat(GroupLootContainer) then
    pcall(GroupLootContainer.EnableMouse, GroupLootContainer, true)
  end
  RestoreFallbackFrames()
  LayoutCards()
  if type(GroupLootFrame_OpenNewFrame) == "function" then
    for _, roll in ipairs(snapshot) do
      local leftMs = ReadRollTimeLeftMs(roll.rollID)
      if leftMs and leftMs > 0 then
        pcall(GroupLootFrame_OpenNewFrame, roll.rollID, roll.durationMs or leftMs)
      end
    end
  end
end

local function SyncDungeonState(recover)
  if not settings or not settings.enabled then return end
  local inDungeon, dungeonName, mapID = InPartyDungeon()
  if inDungeon then
    EnsureDungeonHistory(dungeonName, mapID)
    if recover then RecoverActiveRolls() end
  else
    local h = settings.history
    if type(h) == "table" and h.dungeon and h.outsideAt == nil then
      h.outsideAt = Now()
    end
  end
end

-- Public API ----------------------------------------------------------------------------------------------

function LootRoll.InDungeon()
  return InPartyDungeon()
end

function LootRoll.ActiveCount()
  return #activeRolls
end

function LootRoll.RollNext(kind)
  local style = BUTTON_STYLES[kind]
  if not style then return false end
  if not settings or settings.enabled ~= true or settings.keybinds == false then return false end
  local queue, isPreview = CurrentQueue()
  local roll = queue[1]
  if not roll then return false end

  if kind == "need" and roll.canNeed ~= true then
    local msg = "Need unavailable: " .. DisabledReasonText(roll.reasonNeed)
    if UIErrorsFrame and type(UIErrorsFrame.AddMessage) == "function" then
      pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, msg, 1, 0.25, 0.25)
    end
    if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST then
      pcall(PlaySound, SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST)
    end
    return false
  end
  if kind == "greed" and roll.canGreed ~= true then
    local msg = "Greed unavailable: " .. DisabledReasonText(roll.reasonGreed)
    if UIErrorsFrame and type(UIErrorsFrame.AddMessage) == "function" then
      pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, msg, 1, 0.25, 0.25)
    end
    if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST then
      pcall(PlaySound, SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST)
    end
    return false
  end

  if isPreview then
    DismissPreview(roll.rollID)
    return true
  end

  roll.pendingChoice = kind
  if type(RollOnLoot) == "function" then
    pcall(RollOnLoot, roll.rollID, style.rollType)
  end
  return true
end

function LootRoll.History()
  return EnsureHistoryTable() or { items = {}, runs = {} }
end

function LootRoll.Runs()
  local h = EnsureHistoryTable()
  return (h and type(h.runs) == "table") and h.runs or {}
end

function LootRoll.ClearHistory()
  if not settings then return end
  local inDungeon, dungeonName, mapID = InPartyDungeon()
  if inDungeon then
    settings.history = { dungeon = dungeonName, mapID = mapID, startedAt = Now(), items = {}, runs = {} }
  else
    settings.history = { items = {}, runs = {} }
  end
  CoalesceSettingsRefresh()
end

function LootRoll.ResetPosition()
  if Helper.Frames and Helper.Frames.Reset then
    Helper.Frames.Reset("lootRoll")
  end
end

local function FillPreviewSamples()
  local now = Clock()
  previewRolls = {
    {
      rollID = -1, preview = true,
      texture = "Interface\\Icons\\INV_Chest_Chain_07",
      name = "Tunic of Westfall",
      count = 1, quality = 3, bop = true,
      canNeed = true, canGreed = true, reasonNeed = 0, reasonGreed = 0,
      subline = "Leather  ·  Chest  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 60,
    },
    {
      rollID = -2, preview = true,
      texture = "Interface\\Icons\\INV_Sword_04",
      name = "Cruel Barb",
      count = 1, quality = 3, bop = true,
      canNeed = false, canGreed = true, reasonNeed = 1, reasonGreed = 0,
      subline = "Sword  ·  One-Hand  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 52,
    },
    {
      rollID = -3, preview = true,
      texture = "Interface\\Icons\\INV_Jewelry_Ring_03",
      name = "Lavishly Jeweled Ring",
      count = 1, quality = 3, bop = true,
      canNeed = true, canGreed = true, reasonNeed = 0, reasonGreed = 0,
      subline = "Finger  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 44,
    },
    {
      rollID = -4, preview = true,
      texture = "Interface\\Icons\\INV_Scroll_03",
      name = "Pattern: Deviate Scale Belt",
      count = 1, quality = 2, bop = false,
      canNeed = true, canGreed = true, reasonNeed = 0, reasonGreed = 0,
      subline = "Leatherworking",
      durationMs = 60000, endClock = now + 38,
    },
  }
end

local function SetPref(key, value, label)
  if not settings then return end
  if Helper.Store and type(Helper.Store.Set) == "function" then
    Helper.Store.Set("lootRoll", key, value, label)
  else
    settings[key] = value
  end
  LayoutCards()
end

local function MakePreviewButton(parent, text, style, w, h)
  local W = Helper.Widgets
  if W and W.Button then
    local b = W.Button(parent, text, style)
    b:SetSize(w, h)
    return b
  end
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  SetSolid(b.bg, style == "primary" and 0.12 or 0.14, style == "primary" and 0.44 or 0.16, style == "primary" and 0.32 or 0.20, 0.96)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("CENTER")
  b.label:SetText(text)
  return b
end

local function MakePreviewSlider(parent, labelText, low, high, step, onChange)
  local W = Helper.Widgets
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetHeight(42)

  local title = W and W.Font and W.Font(holder, "small") or holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  title:SetPoint("TOPLEFT", 0, 0)
  title:SetText(labelText)

  local valText = W and W.Font and W.Font(holder, "small") or holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  valText:SetPoint("TOPRIGHT", 0, 0)
  valText:SetJustifyH("RIGHT")

  local s = CreateFrame("Slider", nil, holder)
  s:SetPoint("BOTTOMLEFT", 0, 2)
  s:SetPoint("BOTTOMRIGHT", 0, 2)
  s:SetHeight(18)
  s:SetOrientation("HORIZONTAL")
  s:SetMinMaxValues(low, high)
  if s.SetValueStep then s:SetValueStep(step) end
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end

  local rail = s:CreateTexture(nil, "BACKGROUND")
  rail:SetPoint("LEFT", 6, 0); rail:SetPoint("RIGHT", -6, 0); rail:SetHeight(6)
  if W and W.Slice then
    W.Slice(rail, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(rail, .045, .049, .058, 1)
  else
    SetSolid(rail, 0.06, 0.07, 0.09, 1)
  end

  local thumb = s:CreateTexture(nil, "OVERLAY")
  if W and W.MEDIA then
    thumb:SetTexture(W.MEDIA .. "circle.png")
    W.SetColor(thumb, .96, .98, .99, 1)
  else
    SetSolid(thumb, 0.96, 0.98, 0.99, 1)
  end
  thumb:SetSize(14, 14)
  s:SetThumbTexture(thumb)

  local fill = s:CreateTexture(nil, "ARTWORK")
  if W and W.Slice then
    W.Slice(fill, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(fill, .16, .76, .52, 1)
  else
    SetSolid(fill, 0.16, 0.76, 0.52, 1)
  end
  fill:SetPoint("TOPLEFT", rail, "TOPLEFT")
  fill:SetPoint("BOTTOMLEFT", rail, "BOTTOMLEFT")
  fill:SetPoint("RIGHT", thumb, "CENTER")

  s:SetScript("OnValueChanged", function(_, raw)
    if syncingBar then return end
    local v = tonumber(raw)
    if not v then return end
    local snapped = math.max(low, math.min(high, low + math.floor(((v - low) / step) + 0.5) * step))
    onChange(snapped)
  end)

  holder.slider = s
  holder.valueText = valText
  return holder
end

SyncPreviewBar = function()
  if not previewBar then return end
  syncingBar = true
  local sz = ButtonSize()
  local mv = MaxVisible()
  local dir = GrowDirection()
  if math.abs((previewBar.sizeSlider.slider:GetValue() or 0) - sz) > 0.01 then
    previewBar.sizeSlider.slider:SetValue(sz)
  end
  previewBar.sizeSlider.valueText:SetText(("%dpx"):format(sz))
  if math.abs((previewBar.maxSlider.slider:GetValue() or 0) - mv) > 0.01 then
    previewBar.maxSlider.slider:SetValue(mv)
  end
  previewBar.maxSlider.valueText:SetText(tostring(mv))
  previewBar.growBtn.label:SetText(dir == "down" and "Stack: Down" or "Stack: Up")
  if #previewRolls == 0 then
    previewBar.hint:SetText("All 4 sample rolls finished — click Refill to test again or Done to return.")
  else
    previewBar.hint:SetText("Drag any roll card to move · Click buttons or press keybinds to test queue · Esc closes")
  end
  syncingBar = false
end

local function EnsurePreviewBar()
  if previewBar then return previewBar end
  local W = Helper.Widgets
  local bar = CreateFrame("Frame", "ReadyToWorkLootRollPreviewBar", UIParent)
  bar:SetFrameStrata("FULLSCREEN_DIALOG")
  bar:SetSize(580, 120)
  bar:SetPoint("TOP", UIParent, "TOP", 0, -28)
  bar:SetMovable(true)
  bar:SetClampedToScreen(true)
  bar:EnableMouse(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", function(self) self:StartMoving() end)
  bar:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

  if W and W.Shadow and W.Surface then
    W.Shadow(bar, 14, 0.52)
    W.Surface(bar, "lg", W.colors.window, W.colors.accentBorder, "BACKGROUND", -2)
  else
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    SetSolid(bar.bg, 0.055, 0.059, 0.068, 0.98)
    MakeBorder(bar, 2)(0.22, 0.84, 0.62, 0.85)
  end

  local title = W and W.Font and W.Font(bar, "heading") or bar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOPLEFT", 16, -15)
  title:SetText("Loot roll preview")

  local hint = W and W.Font and W.Font(bar, "dim") or bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  hint:SetPoint("TOPLEFT", bar, "TOPLEFT", 16, -44)
  hint:SetPoint("TOPRIGHT", bar, "TOPRIGHT", -16, -44)
  hint:SetJustifyH("LEFT")
  if hint.SetWordWrap then hint:SetWordWrap(false) end
  bar.hint = hint

  local doneBtn = MakePreviewButton(bar, "Done", "primary", 68, 26)
  doneBtn:SetPoint("TOPRIGHT", -14, -12)
  doneBtn:SetScript("OnClick", function() LootRoll.HidePreview() end)
  bar.doneBtn = doneBtn

  local resetBtn = MakePreviewButton(bar, "Reset pos", nil, 80, 26)
  resetBtn:SetPoint("RIGHT", doneBtn, "LEFT", -6, 0)
  resetBtn:SetScript("OnClick", function() LootRoll.ResetPosition() end)
  bar.resetBtn = resetBtn

  local refillBtn = MakePreviewButton(bar, "Refill", nil, 64, 26)
  refillBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
  refillBtn:SetScript("OnClick", function()
    FillPreviewSamples()
    LayoutCards()
    SyncPreviewBar()
  end)
  bar.refillBtn = refillBtn

  local growBtn = MakePreviewButton(bar, "Stack: Up", nil, 96, 26)
  growBtn:SetPoint("RIGHT", refillBtn, "LEFT", -6, 0)
  growBtn:SetScript("OnClick", function()
    local nextDir = GrowDirection() == "down" and "up" or "down"
    SetPref("growDirection", nextDir, "Stack direction")
    SyncPreviewBar()
  end)
  bar.growBtn = growBtn

  local sizeSlider = MakePreviewSlider(bar, "Roll button size", MIN_BTN_SIZE, MAX_BTN_SIZE, 4, function(val)
    if val ~= ButtonSize() then
      SetPref("buttonSize", val, "Roll button size")
    end
    if previewBar then previewBar.sizeSlider.valueText:SetText(("%dpx"):format(val)) end
  end)
  sizeSlider:SetPoint("BOTTOMLEFT", 16, 12)
  sizeSlider:SetWidth(264)
  bar.sizeSlider = sizeSlider

  local maxSlider = MakePreviewSlider(bar, "Visible roll cards", MIN_VISIBLE, MAX_VISIBLE, 1, function(val)
    if val ~= MaxVisible() then
      SetPref("maxVisible", val, "Visible roll cards")
    end
    if previewBar then previewBar.maxSlider.valueText:SetText(tostring(val)) end
  end)
  maxSlider:SetPoint("BOTTOMRIGHT", -16, 12)
  maxSlider:SetWidth(264)
  bar.maxSlider = maxSlider

  bar:Hide()
  bar:SetScript("OnHide", function()
    if not hidingPreviewBar and previewActive then
      LootRoll.HidePreview()
    end
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "ReadyToWorkLootRollPreviewBar")
  end
  previewBar = bar
  return bar
end

function LootRoll.IsPreviewing()
  return previewActive == true or #previewRolls > 0
end

function LootRoll.HidePreview(skipCallback)
  if not previewActive and #previewRolls == 0 then return end
  previewActive = false
  for i = #previewRolls, 1, -1 do previewRolls[i] = nil end
  if previewBar and previewBar:IsShown() then
    hidingPreviewBar = true
    previewBar:Hide()
    hidingPreviewBar = false
  end
  LayoutCards()
  local cb = previewStopCallback
  previewStopCallback = nil
  if not skipCallback and type(cb) == "function" then
    pcall(cb)
  end
  CoalesceSettingsRefresh()
end

function LootRoll.Preview(onStop)
  if #activeRolls > 0 then
    Helper.Print("Cannot preview while live dungeon rolls are open.")
    return false
  end
  previewActive = true
  previewStopCallback = type(onStop) == "function" and onStop or nil
  FillPreviewSamples()
  LayoutCards()
  EnsurePreviewBar()
  SyncPreviewBar()
  previewBar:Show()
  CoalesceSettingsRefresh()
  return true
end

function LootRoll.Apply(changed)
  if not settings then return end
  if settings.enabled ~= true then
    if not changed or changed.enabled then
      LootRoll.HidePreview(true)
      ReleaseAllToBlizzard()
      return
    end
    if previewActive then
      LayoutCards()
      SyncPreviewBar()
    end
    return
  end
  EnsureAnchor()
  SyncDungeonState(true)
  LayoutCards()
  if previewActive then SyncPreviewBar() end
end

-- Startup & events ----------------------------------------------------------------------------------------

Helper.Feature(function()
  settings = Helper.db.lootRoll
  if type(settings) ~= "table" then return end
  EnsureHistoryTable()
  EnsureAnchor()

  if type(hooksecurefunc) == "function" and type(RollOnLoot) == "function" then
    hooksecurefunc("RollOnLoot", function(rollID, rollType)
      if not settings or not settings.enabled then return end
      local roll = activeByID[rollID]
      if not roll then return end
      if rollType == 1 then roll.pendingChoice = "need"
      elseif rollType == 2 then roll.pendingChoice = "greed"
      elseif rollType == 0 then roll.pendingChoice = "pass" end
    end)
  end

  Helper.On("PLAYER_ENTERING_WORLD", function()
    SyncDungeonState(true)
  end)

  Helper.On("ZONE_CHANGED_NEW_AREA", function()
    SyncDungeonState(false)
  end)

  Helper.On("START_LOOT_ROLL", function(rollID, rollTime)
    IngestRoll(tonumber(Plain(rollID)), rollTime)
  end)

  Helper.On("CANCEL_LOOT_ROLL", function(rollID)
    FinishRoll(tonumber(Plain(rollID)))
  end)

  Helper.On("CANCEL_ALL_LOOT_ROLLS", function()
    FinishAllRolls()
  end)

  Helper.On("LOOT_ROLLS_COMPLETE", function()
    if settings and settings.enabled then SyncBlizzardContainer() end
  end)

  Helper.On("CONFIRM_LOOT_ROLL", function(rollID, rollType)
    if not settings or not settings.enabled then return end
    local roll = activeByID[tonumber(Plain(rollID))]
    if not roll then return end
    local rt = tonumber(Plain(rollType))
    roll.confirming = (rt == 1 and "Confirm BoP Need in popup...")
      or (rt == 2 and "Confirm BoP Greed in popup...")
      or "Confirm Bind on Pickup in popup..."
    LayoutCards()
  end)

  Helper.On("CHAT_MSG_LOOT", function(text)
    OnLootChat(text)
  end)

  Helper.On("CHAT_MSG_SYSTEM", function(text)
    if not settings or not settings.enabled then return end
    text = Plain(text)
    if type(text) ~= "string" then return end
    local p = Patterns()
    if p.reset and MatchPattern(p.reset, text) then
      local h = EnsureHistoryTable()
      if h and h.dungeon then h.resetPending = true end
    end
  end)

  Helper.On("LOOT_ITEM_ROLL_WON", function(itemLink, _, rollType, roll)
    if not settings or not settings.enabled then return end
    local link = Plain(itemLink)
    if type(link) ~= "string" then return end
    local entry = FindHistoryForChat(link, true)
    if not entry then return end
    local rt = tonumber(Plain(rollType))
    local choice = (rt == 1 and "need") or (rt == 2 and "greed") or entry.myChoice
    local rollNum = tonumber(Plain(roll))
    UpsertPartyRoll(entry, PlayerName(), choice, rollNum, true)
    entry.winner = PlayerName()
    entry.winnerIsMe = true
    if rollNum and rollNum > 0 then entry.winnerRoll = rollNum end
    if choice then entry.winnerChoice = choice end
    entry.resolved = true
    CoalesceSettingsRefresh()
  end)

  Helper.On("LOOT_HISTORY_UPDATE_DROP", function(encounterID, lootListKey)
    if not settings or not settings.enabled then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedInfoForDrop) == "function") then return end
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, Plain(encounterID), Plain(lootListKey))
    if ok and type(info) == "table" then MergeLootHistoryDrop(info) end
  end)

  Helper.On("LOOT_HISTORY_UPDATE_ENCOUNTER", function(encounterID)
    if not settings or not settings.enabled then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedDropsForEncounter) == "function") then return end
    local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, Plain(encounterID))
    if ok and type(drops) == "table" then
      for _, info in ipairs(drops) do MergeLootHistoryDrop(info) end
    end
  end)

  Helper.On("PLAYER_REGEN_ENABLED", function()
    if next(suppressedFallback) then RestoreFallbackFrames() end
    if containerSuppressed then SyncBlizzardContainer() end
  end)

  Helper.On("UPDATE_BINDINGS", function()
    if settings and settings.enabled then
      LayoutCards()
      CoalesceSettingsRefresh()
    end
  end)

  local function command(rest)
    local first, second = (rest or ""):match("^(%S*)%s*(.-)$")
    first = first:lower()
    if first == "test" or first == "preview" then
      if LootRoll.IsPreviewing() then
        LootRoll.HidePreview()
        Helper.Print("Loot roll preview hidden.")
      else
        if LootRoll.Preview() then
          Helper.Print("Showing sample dungeon loot rolls (click any button to test queue, drag to move).")
        end
      end
      return
    end
    if first == "size" then
      local n = tonumber(second)
      if not n then
        Helper.Print(("Roll button size: %dpx (24-96)."):format(ButtonSize()))
        return
      end
      settings.buttonSize = math.max(MIN_BTN_SIZE, math.min(MAX_BTN_SIZE, math.floor(n + 0.5)))
      LayoutCards()
      Helper.Print(("Roll button size set to %dpx."):format(settings.buttonSize))
      return
    end
    if first == "max" then
      local n = tonumber(second)
      if not n then
        Helper.Print(("Visible roll cards: %d (1-6)."):format(MaxVisible()))
        return
      end
      settings.maxVisible = math.max(MIN_VISIBLE, math.min(MAX_VISIBLE, math.floor(n + 0.5)))
      LayoutCards()
      Helper.Print(("Visible roll cards set to %d."):format(settings.maxVisible))
      return
    end
    if first == "grow" then
      local dir = (second or ""):lower()
      if dir == "up" or dir == "down" then
        settings.growDirection = dir
        LayoutCards()
        Helper.Print("Loot roll stack direction: " .. dir .. ".")
      else
        Helper.Print("Use /rtw rolls grow up or /rtw rolls grow down.")
      end
      return
    end
    if first == "timer" then
      if second == "on" then settings.showTimerText = true
      elseif second == "off" then settings.showTimerText = false
      else settings.showTimerText = (settings.showTimerText == false) end
      LayoutCards()
      Helper.Print("Large countdown text " .. (settings.showTimerText ~= false and "on." or "off."))
      return
    end
    if first == "keybinds" or first == "keys" then
      if second == "on" then settings.keybinds = true
      elseif second == "off" then settings.keybinds = false
      else settings.keybinds = (settings.keybinds == false) end
      LayoutCards()
      CoalesceSettingsRefresh()
      Helper.Print("Loot roll keybinds " .. (settings.keybinds ~= false and "on." or "off."))
      return
    end
    if first == "bind" then
      local kind, keyArg = (second or ""):match("^(%S*)%s*(.-)$")
      kind = kind:lower()
      if not BINDING_CMDS[kind] then
        Helper.Print("Use /rtw rolls bind <need|greed|pass> [<key>|clear].")
        return
      end
      if keyArg == "" then
        local _, pretty = LootRoll.GetBind(kind)
        Helper.Print(("Loot roll %s keybind: %s."):format(BINDING_TITLES[kind], pretty or "not bound"))
      elseif keyArg:lower() == "clear" or keyArg:lower() == "none" then
        if LootRoll.ClearBind(kind) then
          Helper.Print(("Cleared Loot roll %s keybind."):format(BINDING_TITLES[kind]))
        end
      else
        if LootRoll.SetBind(kind, keyArg) then
          local _, pretty = LootRoll.GetBind(kind)
          Helper.Print(("Loot roll %s bound to %s."):format(BINDING_TITLES[kind], pretty or keyArg:upper()))
        end
      end
      return
    end
    if first == "clear" then
      LootRoll.ClearHistory()
      Helper.Print("Dungeon roll history cleared.")
      return
    end
    if first == "reset" then
      LootRoll.ResetPosition()
      Helper.Print("Loot roll window position reset.")
      return
    end
    if first == "status" then
      local h = LootRoll.History()
      Helper.Print(("Loot rolls %s · %dpx buttons · up to %d shown · %s (%d recorded).")
        :format(settings.enabled and "on" or "off", ButtonSize(), MaxVisible(),
          h.dungeon or "no dungeon", #(h.items or {})))
      return
    end
    Helper.Toggle(settings, first, "Loot rolls")
    LootRoll.Apply()
  end

  Helper.commands.rolls = command
  Helper.commands.roll = command
  Helper.commands.lootroll = command
  Helper.commands.lootrolls = command
  Helper.help[#Helper.help + 1] =
    "/rtw rolls [on|off|test|size <24-96>|max <1-6>|grow up|down|timer|keybinds|bind|clear|reset] - dungeon loot roll window"

  if settings.enabled then
    SyncDungeonState(true)
  end
end)
