-- Modern Obsidian loot roll cards (with an optional High-Contrast Accessibility skin toggle),
-- accidental-click guard, queued keybinds, BoP auto-confirm, Auto-Greed/Pass rules, and 10-run dungeon & raid roll history.
--
-- Off by default. When enabled, replaces Blizzard's GroupLootFrame popups everywhere (dungeons,
-- raids, open-world groups, battlegrounds) while keeping the 10-run roll history scoped strictly
-- to dungeons and raids. Leaves Blizzard's BoP StaticPopup confirmation intact and cleans up popups
-- and GroupLootContainer state safely across combat lockdown.

local _, Helper = ...

local LootRoll = {}
Helper.LootRoll = LootRoll
local C, Blizz, Prev, VoteUI, CardUI, RulesUI = {}, {}, {}, {}, {}, {}

local MIN_BTN_SIZE, MAX_BTN_SIZE = 24, 96
local MIN_VISIBLE, MAX_VISIBLE = 1, 6
C.CLICK_GRACE_SEC = 0.6
C.OUTSIDE_GRACE = 15 * 60
C.RAID_OUTSIDE_GRACE = 6 * 3600
local MIN_HISTORY_RUNS, MAX_HISTORY_RUNS_LIMIT, DEFAULT_HISTORY_RUNS = 5, 100, 10
C.MAX_HISTORY_ITEMS = 200
C.MAX_WORLD_HISTORY_ITEMS = 50
C.LATE_ROLL_WINDOW_SEC = 8
C.CARD_GAP = 10
local runSeq = 0
local entrySeq = 0

C.HEX_QUALITY = {
  ["ff9d9d9d"] = 0,
  ["ffffffff"] = 1,
  ["ff1eff00"] = 2,
  ["ff0070dd"] = 3,
  ["ffa335ee"] = 4,
  ["ffff8000"] = 5,
  ["ffe6cc80"] = 6,
  ["ff00ccff"] = 7,
}

C.ICON_NEED = "Interface\\Buttons\\UI-GroupLoot-Dice-Up"
C.ICON_GREED = "Interface\\Buttons\\UI-GroupLoot-Coin-Up"
C.ICON_PASS = "Interface\\Buttons\\UI-GroupLoot-Pass-Up"
C.FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

C.QUALITY_COLORS = {
  [0] = { 0.66, 0.68, 0.72 },
  [1] = { 0.96, 0.97, 0.98 },
  [2] = { 0.22, 0.91, 0.22 },
  [3] = { 0.24, 0.66, 1.00 },
  [4] = { 0.81, 0.47, 1.00 },
  [5] = { 1.00, 0.62, 0.14 },
}

C.BUTTON_STYLES = {
  need = {
    label = "Need",
    hcLabel = "NEED",
    atlas = "lootroll-toast-icon-need-up",
    icon = C.ICON_NEED,
    rollType = 1,
    -- Modern Obsidian palette
    modBg = { 0.08, 0.24, 0.17, 0.92 },
    modBgHover = { 0.12, 0.34, 0.24, 1.0 },
    modBorder = { 0.20, 0.82, 0.56, 0.62 },
    modText = { 0.88, 0.98, 0.93, 1.0 },
    -- High-Contrast Accessibility palette
    bg = { 0.06, 0.25, 0.13, 0.96 },
    bgHover = { 0.10, 0.36, 0.19, 1.0 },
    border = { 0.22, 0.92, 0.48, 1.0 },
    text = { 0.86, 1.00, 0.90, 1.0 },
  },
  greed = {
    label = "Greed",
    hcLabel = "GREED",
    atlas = "lootroll-toast-icon-greed-up",
    icon = C.ICON_GREED,
    rollType = 2,
    modBg = { 0.22, 0.17, 0.07, 0.92 },
    modBgHover = { 0.32, 0.25, 0.10, 1.0 },
    modBorder = { 0.95, 0.76, 0.26, 0.55 },
    modText = { 0.99, 0.94, 0.78, 1.0 },
    bg = { 0.27, 0.20, 0.05, 0.96 },
    bgHover = { 0.38, 0.29, 0.08, 1.0 },
    border = { 1.00, 0.82, 0.22, 1.0 },
    text = { 1.00, 0.95, 0.78, 1.0 },
  },
  pass = {
    label = "Pass",
    hcLabel = "PASS",
    atlas = "lootroll-toast-icon-pass-up",
    icon = C.ICON_PASS,
    rollType = 0,
    modBg = { 0.16, 0.09, 0.11, 0.90 },
    modBgHover = { 0.28, 0.12, 0.14, 1.0 },
    modBorder = { 0.90, 0.38, 0.42, 0.45 },
    modText = { 0.94, 0.80, 0.82, 1.0 },
    bg = { 0.28, 0.07, 0.08, 0.96 },
    bgHover = { 0.40, 0.11, 0.12, 1.0 },
    border = { 0.98, 0.34, 0.36, 1.0 },
    text = { 1.00, 0.86, 0.86, 1.0 },
  },
}

C.CHILD_BUTTON_KEYS = {
  "NeedButton", "GreedButton", "PassButton", "DisenchantButton", "TransmogButton",
  "IconFrame", "LootButtonContainer",
}

local APP_BIND_PREFIX = (Helper.APP and Helper.APP.bindingPrefix) or "READYTOWORK"
local APP_FRAME_PREFIX = (Helper.APP and Helper.APP.framePrefix) or "ReadyToWork"
local APP_SHORT_CMD = (Helper.APP and Helper.APP.shortCmd) or "/rtw"

C.BINDING_CMDS = {
  need = APP_BIND_PREFIX .. "_LOOT_NEED",
  greed = APP_BIND_PREFIX .. "_LOOT_GREED",
  pass = APP_BIND_PREFIX .. "_LOOT_PASS",
}

C.BINDING_TITLES = {
  need = "Need",
  greed = "Greed",
  pass = "Pass",
}

C.ROLL_TYPE_TO_CHOICE = {
  [0] = "pass",
  [1] = "need",
  [2] = "greed",
  [3] = "disenchant",
  [4] = "transmog",
}

local settings
local anchor, overflowBanner
local cardPool = {}
local activeRolls = {}     -- ordered list of live roll records
local activeByID = {}      -- [rollID] = record
local hijacked = {}        -- [rollID] = true for live rolls owned by RTW
local autoRolledIDs = {}   -- [rollID] = true for rolls auto-submitted on START_LOOT_ROLL
Prev.previewRolls = {}    -- ordered list of preview roll records
Prev.previewActive = false
Prev.previewBar = nil
Prev.previewStopCallback = nil
Prev.hidingPreviewBar = false
Prev.syncingBar = false
Blizz.hooksInstalled = false
Blizz.hookedBlizzFrames = {}
Blizz.hookedContainer = false
Blizz.containerSuppressed = false
Blizz.containerMouseDeferred = false
Blizz.suppressedFallback = {}
local refreshPending = false
local patterns
local frameLeftMs = {}
local expiredIDs = {}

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
  if Helper.PlayerFullName then
    local full = Plain(Helper.PlayerFullName())
    if type(full) == "string" and full ~= "" then return full end
  end
  local name = Read(UnitName, "player")
  if type(name) == "string" and name ~= "" then return name end
  return type(_G.YOU) == "string" and _G.YOU or "You"
end

-- Exact name, "You", or cross-realm "Name-Realm" match; never matches space-separated surnames
-- like "Sir" against "Sir Cleavesalot".
local function IsMe(name)
  name = Plain(name)
  if type(name) ~= "string" or name == "" then return false end
  local me = PlayerName():lower()
  local lower = name:lower()
  local you = (type(_G.YOU) == "string" and _G.YOU or "You"):lower()
  if lower == me or lower == you then return true end
  if me:sub(1, #lower + 1) == lower .. "-" then return true end
  return lower:sub(1, #me + 1) == me .. "-"
end

local function ItemIDOf(link)
  link = Plain(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("[Hh]?item:(%d+)"))
end

local function QualityFromLink(link)
  link = Plain(link)
  if type(link) ~= "string" then return nil end
  local iq = link:match("|cnIQ(%d+):")
  if iq then return tonumber(iq) end
  local hex = link:match("|c(%x%x%x%x%x%x%x%x)")
  if hex then
    local q = C.HEX_QUALITY[hex:lower()]
    if q ~= nil then return q end
  end
  if C_Item and type(C_Item.GetItemInfo) == "function" then
    local ok, _, _, q = pcall(C_Item.GetItemInfo, link)
    if ok then
      q = tonumber(Plain(q))
      if q then return q end
    end
  end
  return nil
end

local function NextEntryUID()
  entrySeq = entrySeq + 1
  return tostring(Now()) .. ":" .. tostring(entrySeq)
end

local function QualityColor(quality)
  local c = C.QUALITY_COLORS[tonumber(quality) or 1]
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

local function FormatCountdown(sec)
  sec = math.max(0, math.floor(sec))
  if sec >= 60 then
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
  end
  return ("%ds"):format(sec)
end

local function InTrackedInstance()
  if type(IsInInstance) ~= "function" then return false end
  local ok, inInst, kind = pcall(IsInInstance)
  if not ok then return false end
  inInst, kind = Plain(inInst), Plain(kind)
  if inInst ~= true or (kind ~= "party" and kind ~= "raid") then return false end
  local name, mapID
  if type(GetInstanceInfo) == "function" then
    local okI, n, _, _, _, _, _, _, m = pcall(GetInstanceInfo)
    if okI then
      name = Plain(n)
      mapID = tonumber(Plain(m))
    end
  end
  if type(name) ~= "string" or name == "" then
    local rz = Read(GetRealZoneText)
    if type(rz) == "string" and rz ~= "" then name = rz end
  end
  local fallback = kind == "raid" and "Raid" or "Dungeon"
  return true, (type(name) == "string" and name ~= "") and name or fallback, mapID or 0, kind
end

local function ReadRollItemInfo(rollID)
  if type(GetLootRollItemInfo) ~= "function" then return nil end
  local ok, texture, name, count, quality, bop, canNeed, canGreed =
    pcall(GetLootRollItemInfo, rollID)
  if not ok then return nil end
  texture, name, count, quality, bop, canNeed, canGreed =
    Plain(texture), Plain(name), Plain(count), Plain(quality), Plain(bop),
    Plain(canNeed), Plain(canGreed)
  if name == nil and texture == nil then return nil end
  return {
    texture = texture or C.FALLBACK_ICON,
    name = (type(name) == "string" and name ~= "") and name or "Unknown Item",
    count = math.max(1, tonumber(count) or 1),
    quality = tonumber(quality) or 1,
    bop = bop == true or bop == 1,
    canNeed = canNeed == true or canNeed == 1,
    canGreed = canGreed == true or canGreed == 1,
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

function Blizz.IsEditMode(frame)
  if frame and frame.isInEditMode == true then return true end
  if EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive) == "function" then
    return Read(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame) == true
  end
  return false
end

function Blizz.IsProtectedInCombat(frame)
  if type(InCombatLockdown) ~= "function" or InCombatLockdown() ~= true then return false end
  if not frame or type(frame.IsProtected) ~= "function" then return false end
  return Read(frame.IsProtected, frame) == true
end

function Blizz.SetChildrenMouse(frame, enabled, savedMap)
  if not frame then return end
  local seen = {}
  local function walk(node, depth)
    if not node or seen[node] or depth > 4 then return end
    if type(node) ~= "table" and type(node) ~= "userdata" then return end
    seen[node] = true
    if node ~= frame then
      if node.IsForbidden and node:IsForbidden() then return end
      if not Blizz.IsProtectedInCombat(node) and node.EnableMouse then
        if not enabled then
          if savedMap and savedMap[node] == nil then
            local was = node.IsMouseEnabled and Read(node.IsMouseEnabled, node)
            savedMap[node] = (was ~= false)
          end
          pcall(node.EnableMouse, node, false)
        elseif not savedMap or savedMap[node] ~= false then
          pcall(node.EnableMouse, node, true)
        end
      end
    end
    for _, key in ipairs(C.CHILD_BUTTON_KEYS) do
      local child = type(node) == "table" and node[key] or nil
      if child then walk(child, depth + 1) end
    end
    if type(node.GetChildren) == "function" then
      local children = { pcall(node.GetChildren, node) }
      if children[1] then
        for i = 2, #children do
          walk(children[i], depth + 1)
        end
      end
    end
  end
  walk(frame, 0)
end

function Blizz.HasVisibleNonHijackedBlizzRoll()
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and not Blizz.suppressedFallback[frame] and frame.IsShown and Read(frame.IsShown, frame) == true then
      local rid = frame.rollID
      if rid ~= nil and not hijacked[rid] and (ReadRollTimeLeftMs(rid) or 0) > 0 then
        return true
      end
    end
  end
  return false
end

function Blizz.RestoreContainerMouse()
  if not GroupLootContainer then
    Blizz.containerMouseDeferred = false
    return
  end
  if GroupLootContainer.IsForbidden and GroupLootContainer:IsForbidden() then return end
  if Blizz.IsProtectedInCombat(GroupLootContainer) then
    Blizz.containerMouseDeferred = true
    return
  end
  Blizz.containerMouseDeferred = false
  if GroupLootContainer.EnableMouse then
    pcall(GroupLootContainer.EnableMouse, GroupLootContainer, true)
  end
end

function Blizz.SyncBlizzardContainer()
  if not GroupLootContainer then return end
  if Blizz.IsEditMode(GroupLootContainer) then return end
  if GroupLootContainer.IsForbidden and GroupLootContainer:IsForbidden() then return end
  if Blizz.HasVisibleNonHijackedBlizzRoll() or (not next(hijacked) and (not settings or settings.enabled ~= true)) then
    if Blizz.containerSuppressed or Blizz.containerMouseDeferred then
      Blizz.containerSuppressed = false
      Blizz.RestoreContainerMouse()
    end
    return
  end
  local shown = GroupLootContainer.IsShown and Read(GroupLootContainer.IsShown, GroupLootContainer) == true
  if next(hijacked) or Blizz.containerSuppressed or (shown and settings and settings.enabled) then
    Blizz.containerSuppressed = true
    Blizz.containerMouseDeferred = false
    if GroupLootContainer.EnableMouse and not Blizz.IsProtectedInCombat(GroupLootContainer) then
      pcall(GroupLootContainer.EnableMouse, GroupLootContainer, false)
    end
    if not (InCombatLockdown and InCombatLockdown()) and not Blizz.IsProtectedInCombat(GroupLootContainer) and GroupLootContainer.Hide then
      pcall(GroupLootContainer.Hide, GroupLootContainer)
    end
  end
end

function Blizz.RemoveFromBlizzContainer(frame)
  if InCombatLockdown and InCombatLockdown() then return end
  if Blizz.IsProtectedInCombat(GroupLootContainer) or Blizz.IsProtectedInCombat(frame) then return end
  if type(GroupLootContainer_RemoveFrame) == "function" and GroupLootContainer then
    pcall(GroupLootContainer_RemoveFrame, GroupLootContainer, frame)
  end
end

function Blizz.SuppressBlizzardFrame(frame)
  if not frame or Blizz.IsEditMode(frame) or Blizz.IsEditMode(GroupLootContainer) then return end
  if frame.IsForbidden and frame:IsForbidden() then return end
  if not Blizz.IsProtectedInCombat(frame) then
    if Blizz.suppressedFallback[frame] then
      local saved = Blizz.suppressedFallback[frame]
      Blizz.suppressedFallback[frame] = nil
      if frame.SetAlpha then pcall(frame.SetAlpha, frame, saved.alpha or 1) end
    end
    if frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
    Blizz.SetChildrenMouse(frame, false)
    Blizz.RemoveFromBlizzContainer(frame)
    if frame.Hide then pcall(frame.Hide, frame) end
  else
    local saved = Blizz.suppressedFallback[frame]
    if not saved then
      local cur = frame.GetAlpha and Read(frame.GetAlpha, frame)
      saved = { alpha = (type(cur) == "number" and cur > 0) and cur or 1, children = {} }
      Blizz.suppressedFallback[frame] = saved
    end
    if frame.SetAlpha then pcall(frame.SetAlpha, frame, 0) end
    if not Blizz.IsProtectedInCombat(frame) and frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
    Blizz.SetChildrenMouse(frame, false, saved.children)
  end
  Blizz.SyncBlizzardContainer()
end

function Blizz.SuppressBlizzardFrames()
  if not next(hijacked) then
    Blizz.SyncBlizzardContainer()
    return
  end
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and frame.rollID and hijacked[frame.rollID] then
      Blizz.SuppressBlizzardFrame(frame)
    end
  end
  Blizz.SyncBlizzardContainer()
end

function Blizz.RestoreFallbackFrames()
  for frame, saved in pairs(Blizz.suppressedFallback) do
    Blizz.suppressedFallback[frame] = nil
    if frame and not (frame.IsForbidden and frame:IsForbidden()) then
      if frame.SetAlpha then pcall(frame.SetAlpha, frame, saved.alpha or 1) end
      local rid = frame.rollID
      local stillHijacked = rid ~= nil and hijacked[rid] == true
      local stillActive = not stillHijacked and rid ~= nil and (ReadRollTimeLeftMs(rid) or 0) > 0
      if stillActive and frame.IsShown and Read(frame.IsShown, frame) == true then
        if not Blizz.IsProtectedInCombat(frame) and frame.EnableMouse then pcall(frame.EnableMouse, frame, true) end
        Blizz.SetChildrenMouse(frame, true, saved.children)
      else
        if not Blizz.IsProtectedInCombat(frame) and frame.EnableMouse then pcall(frame.EnableMouse, frame, false) end
        Blizz.SetChildrenMouse(frame, false)
        if not Blizz.IsProtectedInCombat(frame) then
          Blizz.RemoveFromBlizzContainer(frame)
          if frame.Hide then pcall(frame.Hide, frame) end
        end
      end
    end
  end
  Blizz.SyncBlizzardContainer()
end

function Blizz.EnsureBlizzardHooks()
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and not Blizz.hookedBlizzFrames[frame] and type(frame.HookScript) == "function" then
      Blizz.hookedBlizzFrames[frame] = true
      frame:HookScript("OnShow", function(self)
        if self.rollID and hijacked[self.rollID] then
          Blizz.SuppressBlizzardFrame(self)
        end
      end)
    end
  end
  if not Blizz.hookedContainer and GroupLootContainer and type(GroupLootContainer.HookScript) == "function" then
    Blizz.hookedContainer = true
    GroupLootContainer:HookScript("OnShow", function()
      if settings and settings.enabled then
        Blizz.SyncBlizzardContainer()
      end
    end)
  end
  if Blizz.hooksInstalled then return end
  Blizz.hooksInstalled = true
  if type(hooksecurefunc) == "function" then
    if type(GroupLootContainer_AddRoll) == "function" then
      hooksecurefunc("GroupLootContainer_AddRoll", function(rollID)
        if hijacked[rollID] then
          Blizz.SuppressBlizzardFrames()
        end
      end)
    end
    if type(GroupLootContainer_OpenNewFrame) == "function" then
      hooksecurefunc("GroupLootContainer_OpenNewFrame", function(rollID)
        if hijacked[rollID] then
          Blizz.SuppressBlizzardFrames()
        end
      end)
    end
    if type(GroupLootContainer_AddFrame) == "function" then
      hooksecurefunc("GroupLootContainer_AddFrame", function()
        if next(hijacked) or Blizz.containerSuppressed then
          Blizz.SuppressBlizzardFrames()
        end
      end)
    end
    if type(GroupLootContainer_Update) == "function" then
      hooksecurefunc("GroupLootContainer_Update", function()
        if next(hijacked) or Blizz.containerSuppressed then
          Blizz.SyncBlizzardContainer()
        end
      end)
    end
  end
end

-- History management (10 dungeon/raid runs + 50-roll World Loot history) ----------------------------------

local SHORT_ZONE_NAMES = {
  ["Eastern Plaguelands"] = "EPL",
  ["Western Plaguelands"] = "WPL",
  ["Stranglethorn Vale"] = "STV",
  ["Hillsbrad Foothills"] = "Hillsbrad",
  ["Alterac Mountains"] = "Alterac",
  ["Arathi Highlands"] = "Arathi",
  ["Blasted Lands"] = "Blasted Lands",
  ["Burning Steppes"] = "Steppes",
  ["Searing Gorge"] = "Searing Gorge",
  ["Swamp of Sorrows"] = "SoS",
  ["Deadwind Pass"] = "Deadwind",
  ["Redridge Mountains"] = "Redridge",
  ["Elwynn Forest"] = "Elwynn",
  ["Stonetalon Mountains"] = "Stonetalon",
  ["Thousand Needles"] = "1K Needles",
  ["Dustwallow Marsh"] = "Dustwallow",
  ["Un'Goro Crater"] = "Un'Goro",
  ["The Barrens"] = "Barrens",
  ["The Hinterlands"] = "Hinterlands",
  ["Silverpine Forest"] = "Silverpine",
  ["Tirisfal Glades"] = "Tirisfal",
  ["Blackrock Mountain"] = "BRM",
  ["Mount Hyjal"] = "Hyjal",
  ["Caverns of Time"] = "CoT",
  ["Alterac Valley"] = "AV",
  ["Warsong Gulch"] = "WSG",
  ["Arathi Basin"] = "AB",
  ["Stormwind City"] = "Stormwind",
  ["Thunder Bluff"] = "Thunder Bluff",
  ["Mulgore"] = "Mulgore",
  ["Durotar"] = "Durotar",
  ["Dun Morogh"] = "Dun Morogh",
  ["Loch Modan"] = "Loch Modan",
  ["Wetlands"] = "Wetlands",
  ["Duskwood"] = "Duskwood",
  ["Westfall"] = "Westfall",
  ["Badlands"] = "Badlands",
  ["Teldrassil"] = "Teldrassil",
  ["Darkshore"] = "Darkshore",
  ["Ashenvale"] = "Ashenvale",
  ["Felwood"] = "Felwood",
  ["Moonglade"] = "Moonglade",
  ["Winterspring"] = "Winterspring",
  ["Azshara"] = "Azshara",
  ["Desolace"] = "Desolace",
  ["Feralas"] = "Feralas",
  ["Tanaris"] = "Tanaris",
  ["Silithus"] = "Silithus",
}

local function ShortZoneName(rawZone)
  local z = Plain(rawZone)
  if type(z) ~= "string" then return nil end
  z = z:gsub("^%s+", ""):gsub("%s+$", "")
  if z == "" then return nil end
  return SHORT_ZONE_NAMES[z] or z
end

local function CurrentShortZone()
  local z = Read(GetRealZoneText)
  if type(z) ~= "string" or z == "" then
    z = Read(_G.GetZoneText)
  end
  return ShortZoneName(z)
end

local RecordActiveVote

local function NotifyDrawer(isNewDrop, entry)
  if Helper.LootRollDrawer and Helper.LootRollDrawer.OnLootEvent then
    Helper.LootRollDrawer.OnLootEvent(isNewDrop == true, entry)
  end
end

local function NotifyDrawerNeed(entry, who)
  if Helper.LootRollDrawer and Helper.LootRollDrawer.OnNeedAlert then
    Helper.LootRollDrawer.OnNeedAlert(entry, who)
  end
end

local function CoalesceSettingsRefresh()
  NotifyDrawer(false)
  if refreshPending then return end
  if not Helper.RefreshSettings then return end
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

local ClassUtil = {
  PACK_PREFIX = "RTW1:",
  MAX_PACKED_BYTES = 262144,
  MAX_DECODED_ITEMS = 2000,
  RUN_CACHE_MAX = 3,
  loggingOut = false,
  runCache = {},
  runCacheOrder = {},
}

function ClassUtil.SameItemsList(a, b)
  if a == b then return true end
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  local n = #a
  if n ~= #b then return false end
  if n == 0 then return true end
  local a1, b1, an, bn = a[1], b[1], a[n], b[n]
  if type(a1) ~= "table" or type(b1) ~= "table" or type(an) ~= "table" or type(bn) ~= "table" then
    return false
  end
  return a1.name == b1.name and a1.itemID == b1.itemID and an.name == bn.name and an.itemID == bn.itemID
end

function ClassUtil.CountItems(list)
  if type(list) ~= "table" then return 0, 0 end
  local total = #list
  local won = 0
  for i = 1, total do
    local item = list[i]
    if type(item) == "table" and item.winnerIsMe then
      won = won + 1
    end
  end
  return total, won
end

function ClassUtil.CanEncode()
  return type(C_EncodingUtil) == "table"
    and type(C_EncodingUtil.SerializeCBOR) == "function"
    and type(C_EncodingUtil.DeserializeCBOR) == "function"
    and type(C_EncodingUtil.CompressString) == "function"
    and type(C_EncodingUtil.DecompressString) == "function"
    and type(C_EncodingUtil.EncodeBase64) == "function"
    and type(C_EncodingUtil.DecodeBase64) == "function"
end

function ClassUtil.CompressionMethod()
  return (type(Enum) == "table" and type(Enum.CompressionMethod) == "table" and Enum.CompressionMethod.Deflate) or 0
end

function ClassUtil.CompressionLevel()
  return (type(Enum) == "table" and type(Enum.CompressionLevel) == "table" and Enum.CompressionLevel.Default) or 0
end

function ClassUtil.ClearRunCache()
  ClassUtil.runCache = {}
  ClassUtil.runCacheOrder = {}
end

function ClassUtil.DecodePacked(packedStr)
  local pfx = ClassUtil.PACK_PREFIX
  if type(packedStr) ~= "string" or #packedStr <= #pfx or #packedStr > ClassUtil.MAX_PACKED_BYTES then
    return nil
  end
  if packedStr:sub(1, #pfx) ~= pfx then return nil end

  local cached = ClassUtil.runCache[packedStr]
  if type(cached) == "table" then
    local order = ClassUtil.runCacheOrder
    for i = 1, #order do
      if order[i] == packedStr then
        if i < #order then
          table.remove(order, i)
          order[#order + 1] = packedStr
        end
        break
      end
    end
    return cached
  end

  if not ClassUtil.CanEncode() then return nil end
  local b64 = packedStr:sub(#pfx + 1)
  local okB64, comp = pcall(C_EncodingUtil.DecodeBase64, b64)
  comp = okB64 and Plain(comp) or nil
  if type(comp) ~= "string" or comp == "" then return nil end
  local okDec, cbor = pcall(C_EncodingUtil.DecompressString, comp, ClassUtil.CompressionMethod())
  cbor = okDec and Plain(cbor) or nil
  if type(cbor) ~= "string" or cbor == "" then return nil end
  local okCbor, decoded = pcall(C_EncodingUtil.DeserializeCBOR, cbor)
  if not okCbor or type(decoded) ~= "table" or (issecrettable and issecrettable(decoded)) then return nil end
  if #decoded > ClassUtil.MAX_DECODED_ITEMS then return nil end

  ClassUtil.runCache[packedStr] = decoded
  local order = ClassUtil.runCacheOrder
  order[#order + 1] = packedStr
  while #order > ClassUtil.RUN_CACHE_MAX do
    local oldest = table.remove(order, 1)
    if oldest then ClassUtil.runCache[oldest] = nil end
  end
  return decoded
end

function ClassUtil.PackRun(run)
  if type(run) ~= "table" or type(run.items) ~= "table" then return false end
  local total, won = ClassUtil.CountItems(run.items)
  run.itemCount = total
  run.wonCount = won
  if total == 0 or not ClassUtil.CanEncode() then return false end

  local okSer, cbor = pcall(C_EncodingUtil.SerializeCBOR, run.items, { ignoreSerializationErrors = true })
  cbor = okSer and Plain(cbor) or nil
  if type(cbor) ~= "string" or cbor == "" then return false end
  local okComp, comp = pcall(C_EncodingUtil.CompressString, cbor, ClassUtil.CompressionMethod(), ClassUtil.CompressionLevel())
  comp = okComp and Plain(comp) or nil
  if type(comp) ~= "string" or comp == "" then return false end
  local okB64, b64 = pcall(C_EncodingUtil.EncodeBase64, comp)
  b64 = okB64 and Plain(b64) or nil
  if type(b64) ~= "string" or b64 == "" then return false end
  local packed = ClassUtil.PACK_PREFIX .. b64
  if #packed > ClassUtil.MAX_PACKED_BYTES then return false end

  -- Mandatory round-trip verification before dropping plain run.items (zero data-loss guarantee).
  local okV1, vComp = pcall(C_EncodingUtil.DecodeBase64, b64)
  vComp = okV1 and Plain(vComp) or nil
  if type(vComp) ~= "string" or vComp == "" then return false end
  local okV2, vCbor = pcall(C_EncodingUtil.DecompressString, vComp, ClassUtil.CompressionMethod())
  vCbor = okV2 and Plain(vCbor) or nil
  if type(vCbor) ~= "string" or vCbor == "" then return false end
  local okV3, vItems = pcall(C_EncodingUtil.DeserializeCBOR, vCbor)
  if not okV3 or type(vItems) ~= "table" or #vItems ~= total then return false end
  if issecrettable and issecrettable(vItems) then return false end
  local vTotal, vWon = ClassUtil.CountItems(vItems)
  if vTotal ~= total or vWon ~= won then return false end
  for i = 1, total do
    local o, v = run.items[i], vItems[i]
    if type(o) == "table" then
      local oRolls = type(o.rolls) == "table" and #o.rolls or 0
      local vRolls = type(v) == "table" and type(v.rolls) == "table" and #v.rolls or 0
      if type(v) ~= "table" or v.name ~= o.name or v.itemID ~= o.itemID or v.winner ~= o.winner or vRolls ~= oRolls then
        return false
      end
    end
  end

  run.packed = packed
  run.items = nil
  return true
end

local sanitizedLists = setmetatable({}, { __mode = "k" })

local function EntryLhID(entry)
  local v = type(entry) == "table" and entry.lootHistoryID or nil
  return (type(v) == "number" and v > 0) and v or nil
end

local function DropKeyLhID(dropKey)
  if type(dropKey) ~= "string" then return nil end
  local n = tonumber(dropKey:match(":(%d+)$"))
  return (n and n > 0) and n or nil
end

local function ParseLootHistoryID(text)
  if type(text) ~= "string" then return nil end
  local n = tonumber(text:match("|HlootHistory:(%d+)|h"))
  return (n and n > 0) and n or nil
end

local function SanitizeHistoryList(list)
  if type(list) ~= "table" or sanitizedLists[list] then return list end
  local hasZero, hasCrossWire, hasOrphan, hasAuth = false, false, false, false
  for i = 1, #list do
    local e = list[i]
    if type(e) == "table" then
      local rawLh = e.lootHistoryID
      if type(rawLh) == "number" and rawLh <= 0 then
        hasZero = true
      end
      local eLh = (type(rawLh) == "number" and rawLh > 0) and rawLh or nil
      local dLh = DropKeyLhID(e.dropKey)
      if e.dropKey and dLh and dLh >= 100000 then
        hasAuth = true
        if eLh and eLh >= 100000 and eLh ~= dLh then
          hasCrossWire = true
        end
      elseif not e.rollID and not e.dropKey and eLh and eLh >= 100000 then
        hasOrphan = true
      end
    end
  end
  sanitizedLists[list] = true
  if not hasZero and not hasCrossWire and not (hasOrphan and hasAuth) then
    return list
  end

  local function closeInTime(a, b, maxSec)
    local limit = maxSec or 15
    local ca = a.resolvedClock or a.clockAt or 0
    local cb = b.resolvedClock or b.clockAt or 0
    if ca > 0 and cb > 0 and ((ca > 1000000000) == (cb > 1000000000)) then
      return math.abs(ca - cb) <= limit
    end
    local aa, ab = a.at or 0, b.at or 0
    if aa > 0 and ab > 0 then
      return math.abs(aa - ab) <= limit
    end
    return false
  end

  if hasZero then
    local zeroGhosts = {}
    for i = 1, #list do
      local e = list[i]
      if type(e) == "table" and type(e.lootHistoryID) == "number" and e.lootHistoryID <= 0 then
        e.lootHistoryID = nil
        if e.allPassed == true and e.resolved == true and not e.rollID and not e.dropKey
            and (type(e.rolls) ~= "table" or #e.rolls == 0) then
          zeroGhosts[e] = true
        end
      end
    end
    for i = #list, 1, -1 do
      local e = list[i]
      if zeroGhosts[e] then
        local dup = false
        for j = 1, #list do
          if j ~= i then
            local other = list[j]
            if type(other) == "table" and not zeroGhosts[other]
                and other.allPassed == true and other.resolved == true
                and other.itemID ~= nil and other.itemID == e.itemID
                and closeInTime(e, other, 15) then
              dup = true
              break
            end
          end
        end
        if dup then
          table.remove(list, i)
        end
      end
    end
  end

  if hasCrossWire or (hasOrphan and hasAuth) then
    local authByKey = {}
    for i = 1, #list do
      local e = list[i]
      if type(e) == "table" and e.dropKey then
        local dLh = DropKeyLhID(e.dropKey)
        local eLh = EntryLhID(e)
        if dLh and dLh >= 100000 then
          if eLh and eLh >= 100000 and eLh ~= dLh then
            e.lootHistoryID = dLh
          end
          if e.itemID then
            authByKey[tostring(e.itemID) .. ":" .. tostring(dLh)] = e
          end
        end
      end
    end

    local function findPlayerRoll(rolls, who)
      if type(rolls) ~= "table" or type(who) ~= "string" or who == "" then return nil end
      for k = 1, #rolls do
        local r = rolls[k]
        if type(r) == "table" and ClassUtil.SamePlayer(r.name, who) then
          return r
        end
      end
      return nil
    end

    for i = #list, 1, -1 do
      local e = list[i]
      if type(e) == "table" and not e.rollID and not e.dropKey and e.itemID then
        local eLh = EntryLhID(e)
        local auth = eLh and eLh >= 100000 and authByKey[tostring(e.itemID) .. ":" .. tostring(eLh)] or nil
        if auth and auth ~= e then
          local sameWin = auth.winner and e.winner and ClassUtil.SamePlayer(auth.winner, e.winner)
            and (not auth.winnerRoll or not e.winnerRoll or auth.winnerRoll == e.winnerRoll)
          if sameWin then
            if type(auth.winnerRoll) == "number" and auth.winnerRoll > 0 and type(e.rolls) == "table" and #e.rolls > 0 then
              local authWinR = findPlayerRoll(auth.rolls, auth.winner)
              local orphanWinR = findPlayerRoll(e.rolls, auth.winner)
              if orphanWinR and orphanWinR.roll == auth.winnerRoll
                  and (not authWinR or authWinR.roll ~= auth.winnerRoll) then
                -- Repair pre-v2.7.11 cross-wired numeric rolls on auth using the true orphan rolls.
                local repaired = {}
                local seen = {}
                for k = 1, #e.rolls do
                  local r = e.rolls[k]
                  if type(r) == "table" and type(r.name) == "string" then
                    repaired[#repaired + 1] = r
                    seen[r.name:lower()] = true
                  end
                end
                for k = 1, #(auth.rolls or {}) do
                  local r = auth.rolls[k]
                  if type(r) == "table" and type(r.name) == "string"
                      and not seen[r.name:lower()] and not (type(r.roll) == "number" and r.roll > 0) then
                    repaired[#repaired + 1] = r
                    seen[r.name:lower()] = true
                  end
                end
                auth.rolls = repaired
              end
            end
            table.remove(list, i)
          elseif e.resolved and not e.winnerRoll and type(e.winner) == "string" and e.winner ~= "" then
            -- Orphan LOOT_ITEM ghost whose lhID belongs to auth and whose winner won another drop of this item.
            local wonOther = false
            for j = 1, #list do
              local other = list[j]
              if type(other) == "table" and other ~= e and other.dropKey and other.itemID == e.itemID
                  and other.winner and ClassUtil.SamePlayer(other.winner, e.winner)
                  and closeInTime(e, other, 360) then
                wonOther = true
                break
              end
            end
            if wonOther then
              table.remove(list, i)
            end
          end
        end
      end
    end
  end
  return list
end

function ClassUtil.RunItems(run)
  if type(run) ~= "table" then return {} end
  if type(run.items) == "table" then return SanitizeHistoryList(run.items) end
  if run.id ~= nil and settings and type(settings.history) == "table"
      and settings.history.runId == run.id and type(settings.history.items) == "table" then
    return SanitizeHistoryList(settings.history.items)
  end
  if type(run.packed) == "string" and run.packed ~= "" then
    local decoded = ClassUtil.DecodePacked(run.packed)
    return decoded and SanitizeHistoryList(decoded) or {}
  end
  return {}
end

function ClassUtil.RunStats(run)
  if type(run) ~= "table" then return 0, 0 end
  if type(run.items) == "table" then
    return ClassUtil.CountItems(run.items)
  end
  if run.id ~= nil and settings and type(settings.history) == "table"
      and settings.history.runId == run.id and type(settings.history.items) == "table" then
    return ClassUtil.CountItems(settings.history.items)
  end
  if type(run.itemCount) == "number" then
    return run.itemCount, tonumber(run.wonCount) or 0
  end
  if type(run.packed) == "string" and run.packed ~= "" then
    local items = ClassUtil.RunItems(run)
    local total, won = ClassUtil.CountItems(items)
    run.itemCount = total
    run.wonCount = won
    return total, won
  end
  return 0, 0
end

function ClassUtil.PrepareForLogout()
  ClassUtil.loggingOut = true
  if not settings or type(settings.history) ~= "table" then return end
  local h = settings.history
  if type(h.runs) == "table" then
    if h.runId and type(h.runs[1]) == "table" and h.runs[1].id == h.runId and type(h.items) == "table" then
      local total, won = ClassUtil.CountItems(h.items)
      h.runs[1].itemCount = total
      h.runs[1].wonCount = won
      h.runs[1].packed = nil
      if ClassUtil.SameItemsList(h.runs[1].items, h.items) then
        h.runs[1].items = nil
      end
    end
    for i = 1, #h.runs do
      local run = h.runs[i]
      if type(run) == "table" and run.id ~= h.runId and type(run.items) == "table" then
        ClassUtil.PackRun(run)
      end
    end
  end

  local chars = Helper.saved and type(Helper.saved.chars) == "table" and Helper.saved.chars or nil
  if chars then
    for _, info in pairs(chars) do
      local ch = type(info) == "table" and type(info.lootRoll) == "table" and type(info.lootRoll.history) == "table"
        and info.lootRoll.history or nil
      if ch and ch ~= h and ch.runId and type(ch.items) == "table" and type(ch.runs) == "table" then
        local r1 = ch.runs[1]
        if type(r1) == "table" and r1.id == ch.runId and type(r1.items) == "table" and ClassUtil.SameItemsList(ch.items, r1.items) then
          local total, won = ClassUtil.CountItems(ch.items)
          r1.itemCount = total
          r1.wonCount = won
          r1.items = nil
        end
      end
    end
  end
end

local function NextRunID(h, started)
  local stored = (type(h) == "table" and tonumber(h.nextRunSeq)) or 0
  if stored > runSeq then runSeq = stored end
  runSeq = runSeq + 1
  if type(h) == "table" then h.nextRunSeq = runSeq end
  return tostring(started or Now()) .. "-" .. tostring(runSeq)
end

local function CurrentGroupMembers()
  local members, count = {}, 0
  local n = type(GetNumGroupMembers) == "function" and tonumber(Read(GetNumGroupMembers)) or 0
  if not n or n <= 1 then return members, 0 end
  local inRaid = type(IsInRaid) == "function" and Read(IsInRaid) == true
  local prefix = inRaid and "raid" or "party"
  local limit = inRaid and math.min(40, n) or math.min(4, n - 1)
  local me = PlayerName()
  local unknown = type(UNKNOWNOBJECT) == "string" and UNKNOWNOBJECT:lower() or "unknown"
  for i = 1, limit do
    local name = type(UnitName) == "function" and Read(UnitName, prefix .. i) or nil
    if type(name) == "string" and name ~= "" and (not me or not ClassUtil.SamePlayer(name, me)) then
      local key = name:lower()
      if key ~= "unknown" and key ~= unknown and not members[key] then
        members[key] = true
        count = count + 1
      end
    end
  end
  return members, count
end

local function GroupChangedSinceRun(prevMembers)
  if type(prevMembers) ~= "table" then return false end
  local prevCount = 0
  for _ in pairs(prevMembers) do prevCount = prevCount + 1 end
  local curMembers, curCount = CurrentGroupMembers()
  -- Never treat an empty/unhydrated roster snapshot during a loading screen as a brand-new group.
  if prevCount == 0 or curCount == 0 then return false end
  for key in pairs(curMembers) do
    if prevMembers[key] then return false end
  end
  return true
end

local lastRaidInfoReqAt = 0

local function RequestRaidLockoutRefresh(force)
  if type(RequestRaidInfo) ~= "function" then return end
  local clk = Clock()
  if not force and lastRaidInfoReqAt > 0 and (clk - lastRaidInfoReqAt) < 30 then return end
  lastRaidInfoReqAt = clk
  pcall(RequestRaidInfo)
end

local function CurrentRaidLockoutID(instanceName, mapID)
  if type(GetNumSavedInstances) ~= "function" or type(GetSavedInstanceInfo) ~= "function" then
    return nil
  end
  local n = tonumber(Read(GetNumSavedInstances)) or 0
  if n <= 0 then return nil end
  local targetMap = tonumber(mapID) or 0
  for i = 1, n do
    local ok, name, lockoutId, reset, _, locked, extended, _, isRaid, _, _, _, _, _, savedMapID =
      pcall(GetSavedInstanceInfo, i)
    if ok then
      name = Plain(name)
      lockoutId = Plain(lockoutId)
      reset = tonumber(Plain(reset)) or 0
      locked = Plain(locked) == true
      extended = Plain(extended) == true
      isRaid = Plain(isRaid) == true
      savedMapID = tonumber(Plain(savedMapID)) or 0
      if isRaid and (locked or extended) and reset > 0 and lockoutId ~= nil and tostring(lockoutId) ~= "0" then
        local mapMatch = (targetMap > 0 and savedMapID > 0 and savedMapID == targetMap)
        local nameMatch = (targetMap == 0 or savedMapID == 0) and type(name) == "string" and name == instanceName
        if mapMatch or nameMatch then
          return tostring(lockoutId)
        end
      end
    end
  end
  return nil
end

local function ExtractCreatureZoneUID(guid)
  guid = Plain(guid)
  if type(guid) ~= "string" or guid == "" then return nil, nil end
  local kind, mapStr, zoneUID = guid:match("^([^-]+)%-%d+%-%d+%-(%d+)%-(%d+)%-")
  if (kind == "Creature" or kind == "Vehicle") and zoneUID and zoneUID ~= "0" then
    return tonumber(mapStr), zoneUID
  end
  return nil, nil
end

local function EnsureHistoryTable()
  if not settings then return nil end
  if type(settings.history) ~= "table" then settings.history = {} end
  local h = settings.history
  if type(h.items) ~= "table" then h.items = {} end
  if type(h.runs) ~= "table" then h.runs = {} end
  if type(h.world) ~= "table" then h.world = {} end
  if type(h.dungeon) == "string" and h.dungeon ~= "" and not h.runId then
    h.runId = NextRunID(h, h.startedAt or Now())
  end
  if #h.runs == 0 and type(h.dungeon) == "string" and h.dungeon ~= "" and #h.items > 0 then
    local id = h.runId or NextRunID(h, h.startedAt or Now())
    h.runId = id
    h.runs[1] = {
      id = id,
      dungeon = h.dungeon,
      mapID = h.mapID or 0,
      startedAt = h.startedAt or Now(),
      items = h.items,
    }
  elseif h.runId and type(h.runs[1]) == "table" and h.runs[1].id == h.runId and not ClassUtil.loggingOut then
    -- SavedVariables serialization splits aliased tables on /reload: re-link active run (and self-heal if h.items was wiped).
    if #h.items == 0 then
      if type(h.runs[1].items) == "table" and #h.runs[1].items > 0 then
        h.items = h.runs[1].items
      elseif type(h.runs[1].packed) == "string" and h.runs[1].packed ~= "" then
        local decoded = ClassUtil.DecodePacked(h.runs[1].packed)
        if type(decoded) == "table" and #decoded > 0 then
          h.items = decoded
          h.runs[1].items = h.items
          h.runs[1].packed = nil
        end
      end
    else
      if h.runs[1].items ~= h.items then
        h.runs[1].items = h.items
      end
      h.runs[1].packed = nil
    end
  end
  SanitizeHistoryList(h.items)
  SanitizeHistoryList(h.world)
  for i = 1, #h.runs do
    local r = h.runs[i]
    if type(r) == "table" and type(r.items) == "table" then
      SanitizeHistoryList(r.items)
    end
  end
  return h
end

local function MaxHistoryRuns()
  local n = settings and tonumber(settings.maxHistoryRuns) or DEFAULT_HISTORY_RUNS
  if not n or n ~= n then n = DEFAULT_HISTORY_RUNS end
  return math.max(MIN_HISTORY_RUNS, math.min(MAX_HISTORY_RUNS_LIMIT, math.floor(n + 0.5)))
end

local function EnsureActiveRunArchived(h)
  if not h or #h.items == 0 then return end
  if type(h.runs) ~= "table" then h.runs = {} end
  if h.runId and h.runs[1] and h.runs[1].id == h.runId then
    h.runs[1].dungeon = h.dungeon or h.runs[1].dungeon
    h.runs[1].items = h.items
    if h.instKind then h.runs[1].instKind = h.instKind end
    if h.lockoutId then h.runs[1].lockoutId = h.lockoutId end
    return
  end
  local started = h.startedAt or Now()
  local id = h.runId or NextRunID(h, started)
  h.runId = id
  table.insert(h.runs, 1, {
    id = id,
    dungeon = h.dungeon or "Dungeon",
    mapID = h.mapID or 0,
    instKind = h.instKind,
    lockoutId = h.lockoutId,
    startedAt = started,
    items = h.items,
  })
  local cap = MaxHistoryRuns()
  while #h.runs > cap do
    table.remove(h.runs)
  end
  if type(h.runs[2]) == "table" and h.runs[2].id ~= h.runId and type(h.runs[2].items) == "table" then
    ClassUtil.PackRun(h.runs[2])
  end
end

local function ResetHistoryForInstance(instanceName, mapID, instKind, lockoutId)
  if not settings then return nil end
  local prev = EnsureHistoryTable()
  local runs = prev and type(prev.runs) == "table" and prev.runs or {}
  local world = prev and type(prev.world) == "table" and prev.world or {}
  if type(runs[1]) == "table" and type(runs[1].items) == "table" then
    ClassUtil.PackRun(runs[1])
  end
  local started = Now()
  local id = NextRunID(prev, started)
  local groupMembers = CurrentGroupMembers()
  settings.history = {
    runId = id,
    nextRunSeq = runSeq,
    dungeon = instanceName,
    mapID = mapID or 0,
    instKind = instKind,
    lockoutId = lockoutId,
    startedAt = started,
    groupMembers = groupMembers,
    zoneUID = nil,
    sawOutside = nil,
    items = {},
    runs = runs,
    world = world,
  }
  CoalesceSettingsRefresh()
  return settings.history
end

local function FindAndResumeRaidRun(h, instanceName, mapID, lockoutId)
  if not (h and lockoutId and type(h.runs) == "table") then return nil end
  local targetMap = tonumber(mapID) or 0
  for i = 1, #h.runs do
    local run = h.runs[i]
    if type(run) == "table" and run.lockoutId == lockoutId then
      local rMap = tonumber(run.mapID) or 0
      local mapMatch = (targetMap > 0 and rMap > 0 and rMap == targetMap)
      local nameMatch = (targetMap == 0 or rMap == 0) and run.dungeon == instanceName
      if mapMatch or nameMatch then
        if i > 1 and type(h.runs[1]) == "table" and type(h.runs[1].items) == "table" then
          ClassUtil.PackRun(h.runs[1])
        end
        local items = ClassUtil.RunItems(run)
        if type(items) ~= "table" then items = {} end
        run.items = items
        run.packed = nil
        if i > 1 then
          table.remove(h.runs, i)
          table.insert(h.runs, 1, run)
        end
        local curMembers, curCount = CurrentGroupMembers()
        settings.history = {
          runId = run.id,
          nextRunSeq = runSeq,
          dungeon = instanceName or run.dungeon,
          mapID = targetMap > 0 and targetMap or rMap,
          instKind = "raid",
          lockoutId = lockoutId,
          startedAt = run.startedAt or Now(),
          groupMembers = curCount > 0 and curMembers or {},
          zoneUID = nil,
          sawOutside = nil,
          items = items,
          runs = h.runs,
          world = h.world,
        }
        CoalesceSettingsRefresh()
        return settings.history
      end
    end
  end
  return nil
end

local function EnsureInstanceHistory(instanceName, mapID, instKind)
  local h = EnsureHistoryTable()
  if not h then return nil end
  local now = Now()
  local isRaid = instKind == "raid"
  local curLockoutId = isRaid and CurrentRaidLockoutID(instanceName, mapID) or nil
  local different = (h.dungeon == nil)
    or ((mapID or 0) > 0 and (h.mapID or 0) > 0 and h.mapID ~= mapID)
    or (((mapID or 0) == 0 or (h.mapID or 0) == 0) and h.dungeon ~= instanceName)

  if isRaid and different and curLockoutId then
    local resumed = FindAndResumeRaidRun(h, instanceName, mapID, curLockoutId)
    if resumed then return resumed end
  end

  local shouldReset
  if different then
    shouldReset = true
  elseif isRaid then
    if h.lockoutId and curLockoutId then
      -- Authoritative server raid lockout ID: identical ID is ALWAYS the same run; different ID is a new lockout.
      shouldReset = (h.lockoutId ~= curLockoutId)
    else
      local timedOut = h.outsideAt ~= nil and (now - h.outsideAt) > C.RAID_OUTSIDE_GRACE
      local groupChanged = h.outsideAt ~= nil and GroupChangedSinceRun(h.groupMembers)
      shouldReset = (h.resetPending == true and not curLockoutId) or timedOut or groupChanged
    end
  else
    local timedOut = h.outsideAt ~= nil and (now - h.outsideAt) > C.OUTSIDE_GRACE
    local groupChanged = h.outsideAt ~= nil and GroupChangedSinceRun(h.groupMembers)
    shouldReset = h.resetPending == true or timedOut or groupChanged
  end

  if shouldReset then
    return ResetHistoryForInstance(instanceName, mapID, instKind, curLockoutId)
  end

  if not isRaid and h.outsideAt ~= nil then
    h.sawOutside = true
  end
  h.dungeon = instanceName or h.dungeon
  if (mapID or 0) > 0 then h.mapID = mapID end
  if instKind then h.instKind = instKind end
  if curLockoutId then
    h.lockoutId = curLockoutId
    if type(h.runs) == "table" and type(h.runs[1]) == "table" and h.runs[1].id == h.runId then
      h.runs[1].lockoutId = curLockoutId
    end
  end
  if not h.runId then
    h.runId = NextRunID(h, h.startedAt or now)
  end
  local curMembers, curCount = CurrentGroupMembers()
  if curCount > 0 then
    h.groupMembers = curMembers
  end
  h.outsideAt = nil
  h.resetPending = nil
  return h
end

local function ObserveInstanceZoneUID(guid)
  if not settings or not settings.enabled then return end
  local inTracked, instanceName, mapID, instKind = InTrackedInstance()
  if not inTracked or instKind == "raid" then return end
  local gMapID, zoneUID = ExtractCreatureZoneUID(guid)
  if not zoneUID then return end
  if (mapID or 0) > 0 and gMapID and gMapID ~= mapID then return end
  local h = EnsureInstanceHistory(instanceName, mapID, instKind)
  if not h then return end
  if not h.zoneUID then
    h.zoneUID = zoneUID
    h.sawOutside = nil
    return
  end
  if h.zoneUID == zoneUID then
    h.sawOutside = nil
    return
  end
  if h.sawOutside == true then
    local nh = ResetHistoryForInstance(instanceName, mapID, instKind)
    if nh then nh.zoneUID = zoneUID end
    NotifyDrawer(false)
  end
end

local function RecordHistoryStart(roll)
  local inTracked, instanceName, mapID, instKind = InTrackedInstance()
  local now = Now()
  if not inTracked then
    local h = EnsureHistoryTable()
    if not h then return nil end
    local world = h.world
    for i = #world, 1, -1 do
      local existing = world[i]
      local sameItem = (not roll.itemID or not existing.itemID or existing.itemID == roll.itemID)
      local sameActiveRecovery = existing.resolved and sameItem
        and (existing.clockAt or 0) > 0 and math.abs(Clock() - existing.clockAt) <= 10
      if existing.rollID == roll.rollID and sameItem and (now - (existing.at or 0)) <= 120
          and (not existing.resolved or sameActiveRecovery) then
        existing.link = roll.link or existing.link
        existing.name = roll.name or existing.name
        existing.icon = roll.texture or existing.icon
        existing.quality = roll.quality or existing.quality
        existing.count = roll.count or existing.count
        existing.bop = roll.bop
        existing.zone = existing.zone or CurrentShortZone()
        return existing
      end
    end
    for i = #world, 1, -1 do
      local existing = world[i]
      local sameItem = (not roll.itemID or not existing.itemID or existing.itemID == roll.itemID)
      if existing.rollID == nil and sameItem and (now - (existing.at or 0)) <= 15
          and not existing.resolved and not existing.directLoot then
        existing.rollID = roll.rollID
        existing.link = roll.link or existing.link
        existing.name = roll.name or existing.name
        existing.icon = roll.texture or existing.icon
        existing.quality = roll.quality or existing.quality
        existing.count = roll.count or existing.count
        existing.bop = roll.bop
        existing.zone = existing.zone or CurrentShortZone()
        return existing
      end
    end
    local entry = {
      uid = NextEntryUID(),
      rollID = roll.rollID,
      itemID = roll.itemID or ItemIDOf(roll.link),
      link = roll.link,
      name = roll.name,
      icon = roll.texture,
      quality = roll.quality,
      count = roll.count,
      bop = roll.bop == true,
      at = now,
      clockAt = Clock(),
      isWorld = true,
      zone = CurrentShortZone(),
      rolls = {},
    }
    world[#world + 1] = entry
    while #world > C.MAX_WORLD_HISTORY_ITEMS do
      table.remove(world, 1)
    end
    CoalesceSettingsRefresh()
    return entry
  end
  local h = EnsureInstanceHistory(instanceName, mapID, instKind)
  if not h then return nil end
  for i = #h.items, 1, -1 do
    local existing = h.items[i]
    local sameItem = (not roll.itemID or not existing.itemID or existing.itemID == roll.itemID)
    local sameActiveRecovery = existing.resolved and sameItem
      and (existing.clockAt or 0) > 0 and math.abs(Clock() - existing.clockAt) <= 10
    if existing.rollID == roll.rollID and sameItem and (now - (existing.at or 0)) <= 120
        and (not existing.resolved or sameActiveRecovery) then
      existing.link = roll.link or existing.link
      existing.name = roll.name or existing.name
      existing.icon = roll.texture or existing.icon
      existing.quality = roll.quality or existing.quality
      existing.count = roll.count or existing.count
      existing.bop = roll.bop
      return existing
    end
  end
  for i = #h.items, 1, -1 do
    local existing = h.items[i]
    local sameItem = (not roll.itemID or not existing.itemID or existing.itemID == roll.itemID)
    local sameActiveRecovery = existing.resolved and sameItem
      and (existing.clockAt or 0) > 0 and math.abs(Clock() - existing.clockAt) <= 10
    if existing.rollID == nil and sameItem and (now - (existing.at or 0)) <= 15
        and (not existing.resolved or sameActiveRecovery) then
      existing.rollID = roll.rollID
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
    uid = NextEntryUID(),
    rollID = roll.rollID,
    itemID = roll.itemID or ItemIDOf(roll.link),
    link = roll.link,
    name = roll.name,
    icon = roll.texture,
    quality = roll.quality,
    count = roll.count,
    bop = roll.bop == true,
    at = now,
    clockAt = Clock(),
    rolls = {},
  }
  h.items[#h.items + 1] = entry
  while #h.items > C.MAX_HISTORY_ITEMS do
    table.remove(h.items, 1)
  end
  EnsureActiveRunArchived(h)
  CoalesceSettingsRefresh()
  return entry
end

local function RecordChatHistoryStart(link, lhID, opts)
  if type(link) ~= "string" or link == "" then return nil end
  local inTracked, instanceName, mapID, instKind = InTrackedInstance()
  local allowWorld = opts and opts.allowWorld == true
  if not inTracked and not allowWorld then return nil end
  local itemID = ItemIDOf(link)
  local name = link:match("%[(.-)%]")
  local icon
  local quality = QualityFromLink(link)
  if itemID and C_Item and type(C_Item.GetItemIconByID) == "function" then
    icon = Read(C_Item.GetItemIconByID, itemID)
  end
  if (not name or not icon or quality == nil) and C_Item and type(C_Item.GetItemInfo) == "function" then
    local ok, iName, _, iQual, _, _, _, _, _, _, iTex = pcall(C_Item.GetItemInfo, link)
    if ok then
      if not name then name = Plain(iName) end
      if quality == nil then quality = tonumber(Plain(iQual)) end
      if not icon then icon = Plain(iTex) end
    end
  end
  local now = Now()
  local clk = Clock()
  lhID = (type(lhID) == "number" and lhID > 0) and lhID or nil
  local entry = {
    uid = NextEntryUID(),
    lootHistoryID = lhID,
    dropKey = opts and opts.dropKey or nil,
    itemID = itemID,
    link = link,
    name = (type(name) == "string" and name ~= "") and name or (itemID and ("Item #" .. tostring(itemID)) or "Item"),
    icon = icon or C.FALLBACK_ICON,
    quality = quality or 1,
    count = (opts and tonumber(opts.count)) or 1,
    at = now,
    clockAt = clk,
    rolls = {},
  }
  if opts and opts.directLoot then
    entry.directLoot = true
    entry.winner = opts.winner
    entry.winnerIsMe = opts.winnerIsMe == true
    if opts.winnerClass then entry.winnerClass = opts.winnerClass end
    entry.winnerChoice = "loot"
    entry.resolved = true
    entry.resolvedClock = clk
  end
  if not inTracked then
    local h = EnsureHistoryTable()
    if not h then return nil end
    entry.isWorld = true
    entry.zone = CurrentShortZone()
    h.world[#h.world + 1] = entry
    while #h.world > C.MAX_WORLD_HISTORY_ITEMS do
      table.remove(h.world, 1)
    end
    CoalesceSettingsRefresh()
    return entry
  end
  local h = EnsureInstanceHistory(instanceName, mapID, instKind)
  if not h then return nil end
  h.items[#h.items + 1] = entry
  while #h.items > C.MAX_HISTORY_ITEMS do
    table.remove(h.items, 1)
  end
  EnsureActiveRunArchived(h)
  CoalesceSettingsRefresh()
  return entry
end

local function FindHistoryByRollID(rollID)
  local h = EnsureHistoryTable()
  if not h then return nil end
  local first, second = h.items, h.world
  if not InTrackedInstance() then
    first, second = h.world, h.items
  end
  for i = #first, 1, -1 do
    if first[i].rollID == rollID and not first[i].resolved then return first[i] end
  end
  for i = #second, 1, -1 do
    if second[i].rollID == rollID and not second[i].resolved then return second[i] end
  end
  for i = #first, 1, -1 do
    if first[i].rollID == rollID then return first[i] end
  end
  for i = #second, 1, -1 do
    if second[i].rollID == rollID then return second[i] end
  end
end

function ClassUtil.SamePlayer(a, b)
  a, b = Plain(a), Plain(b)
  if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
  local la, lb = a:lower(), b:lower()
  if la == lb then return true end
  if la:sub(1, #lb + 1) == lb .. "-" then return true end
  return lb:sub(1, #la + 1) == la .. "-"
end

function ClassUtil.DropKeyOf(enc, llk, info, fallbackIdx)
  local key = llk
  if key == nil and type(info) == "table" then
    key = Plain(info.lootListKey)
    if key == nil then key = Plain(info.lootListID) end
  end
  if key == nil then key = fallbackIdx end
  if enc == nil and key == nil then return nil end
  return tostring(enc or "") .. ":" .. tostring(key or "")
end

function ClassUtil.LootListIDOf(llk, info)
  local n = tonumber(Plain(llk))
  if n and n > 0 then return n end
  if type(info) == "table" then
    n = tonumber(Plain(info.lootListKey)) or tonumber(Plain(info.lootListID))
    if n and n > 0 then return n end
  end
  return nil
end

local function PlayerRollState(entry, playerName)
  if type(entry) ~= "table" or type(entry.rolls) ~= "table" or type(playerName) ~= "string" or playerName == "" then
    return false, false, nil
  end
  local targetIsMe = IsMe(playerName)
  for i = 1, #entry.rolls do
    local r = entry.rolls[i]
    if type(r) == "table" and ((targetIsMe and r.isMe) or ClassUtil.SamePlayer(r.name, playerName)) then
      return true, (type(r.roll) == "number" and r.roll > 0), r
    end
  end
  return false, false, nil
end

local function EntryWithinSec(entry, sec, now, clk)
  local ec = entry.resolvedClock or entry.clockAt or 0
  if ec > 0 and clk > 0 then
    return math.abs(clk - ec) <= sec
  end
  return math.abs(now - (entry.at or 0)) <= sec
end

local function FindHistoryInList(list, key, id, opts)
  if type(list) ~= "table" or #list == 0 then return nil end
  opts = type(opts) == "table" and opts or {}
  local preferUnresolved = opts.preferUnresolved
  local lootHistoryID = (type(opts.lootHistoryID) == "number" and opts.lootHistoryID > 0) and opts.lootHistoryID or nil
  local allowLootUpgrade = opts.allowLootUpgrade
  local isNumericRoll = opts.isNumericRoll == true
  local playerName = opts.playerName
  local dropKey = opts.dropKey
  local winnerName = opts.winnerName
  local winnerRoll = opts.winnerRoll
  local allPassed = opts.allPassed

  local function matches(entry)
    if key and entry.link and Helper.ItemLinkKey and Helper.ItemLinkKey(entry.link) == key then
      return true
    end
    return id ~= nil and entry.itemID == id
  end

  local function playerAlreadyRolled(entry)
    if not (isNumericRoll and playerName) then return false end
    local _, hasNum = PlayerRollState(entry, playerName)
    return hasNum
  end

  -- Pass 0: exact encounter dropKey match
  if dropKey then
    for i = #list, 1, -1 do
      local entry = list[i]
      if entry.dropKey == dropKey and matches(entry) then return entry end
    end
  end

  -- Pass 1a: exact lhID on an UNRESOLVED entry
  if lootHistoryID then
    for i = 1, #list do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      local idMatch = (eLh == lootHistoryID) or (not eLh and DropKeyLhID(entry.dropKey) == lootHistoryID)
      if not entry.resolved and idMatch and matches(entry)
          and (not dropKey or not entry.dropKey or entry.dropKey == dropKey) and not playerAlreadyRolled(entry) then
        if not opts.fromLootHistory and not eLh then entry.lootHistoryID = lootHistoryID end
        return entry
      end
    end
  end

  local now = Now()
  local clk = Clock()

  -- Pass 1b: exact lhID on a RECENTLY RESOLVED entry (runs BEFORE Pass 3 so late chat/C_LootHistory
  -- lines for resolved drop #1 can NEVER steal an unbound unresolved copy #2 of the same item!)
  if lootHistoryID then
    for i = #list, 1, -1 do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      local idMatch = (eLh == lootHistoryID) or (not eLh and DropKeyLhID(entry.dropKey) == lootHistoryID)
      if entry.resolved and not entry.directLoot and idMatch
          and matches(entry) and (not dropKey or not entry.dropKey or entry.dropKey == dropKey)
          and EntryWithinSec(entry, 360, now, clk) then
        if opts.isResolve or opts.fromLootHistory then
          local noConflict = (entry.resolvedByLootItem == true)
            or (allPassed and entry.allPassed)
            or (winnerName and ClassUtil.SamePlayer(entry.winner, winnerName)
              and (not winnerRoll or not entry.winnerRoll or entry.winnerRoll == winnerRoll))
            or (opts.fromLootHistory and not winnerName and not allPassed)
          if noConflict then
            if dropKey and not entry.dropKey then entry.dropKey = dropKey end
            if not opts.fromLootHistory and not eLh then entry.lootHistoryID = lootHistoryID end
            return entry
          end
        elseif isNumericRoll and playerName then
          local found, hasNum, existingRoll = PlayerRollState(entry, playerName)
          if (found and not hasNum)
              or (found and opts.rollNum and existingRoll and existingRoll.roll == opts.rollNum) then
            if not opts.fromLootHistory and not eLh then entry.lootHistoryID = lootHistoryID end
            return entry
          end
        elseif opts.isSelection and playerName then
          local found, hasNum, existingRoll = PlayerRollState(entry, playerName)
          if (not found)
              or (not hasNum and existingRoll and opts.choice and existingRoll.choice == opts.choice)
              or (hasNum and EntryWithinSec(entry, 1.0, now, clk) and existingRoll and opts.choice and existingRoll.choice == opts.choice) then
            if not opts.fromLootHistory and not eLh then entry.lootHistoryID = lootHistoryID end
            return entry
          end
        end
      end
    end
  end

  -- Pass 2: late numeric roll for a JUST-resolved entry where this player already selected without a number
  if isNumericRoll and playerName then
    if lootHistoryID then
      for i = #list, 1, -1 do
        local entry = list[i]
        if entry.resolved and not entry.directLoot and EntryLhID(entry) == lootHistoryID
            and matches(entry) and (not dropKey or not entry.dropKey)
            and EntryWithinSec(entry, C.LATE_ROLL_WINDOW_SEC, now, clk) then
          local found, hasNum = PlayerRollState(entry, playerName)
          if found and not hasNum then return entry end
        end
      end
    end
    for i = #list, 1, -1 do
      local entry = list[i]
      local boundLh = EntryLhID(entry) or DropKeyLhID(entry.dropKey)
      if entry.resolved and not entry.directLoot and matches(entry)
          and (not dropKey or not entry.dropKey)
          and (not lootHistoryID or not boundLh or boundLh == lootHistoryID)
          and EntryWithinSec(entry, C.LATE_ROLL_WINDOW_SEC, now, clk) then
        local found, hasNum = PlayerRollState(entry, playerName)
        if found and not hasNum then return entry end
      end
    end
  end

  -- Pass 3: oldest UNRESOLVED entry matching the item (handles shared/reused lhID across simultaneous drops)
  if preferUnresolved ~= false then
    for i = 1, #list do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      local boundLh = eLh or DropKeyLhID(entry.dropKey)
      if not entry.resolved and matches(entry) and (not dropKey or not entry.dropKey)
          and (not lootHistoryID or not boundLh or boundLh == lootHistoryID)
          and not playerAlreadyRolled(entry) then
        if lootHistoryID and not opts.fromLootHistory then entry.lootHistoryID = lootHistoryID end
        return entry
      end
    end
  end

  -- Pass 4: upgrade a fallback LOOT_ITEM resolution when the real win/encounter line arrives
  if allowLootUpgrade then
    for i = #list, 1, -1 do
      local entry = list[i]
      local boundLh = EntryLhID(entry) or DropKeyLhID(entry.dropKey)
      if entry.resolvedByLootItem == true and matches(entry) and (not dropKey or not entry.dropKey)
          and (not lootHistoryID or not boundLh or boundLh == lootHistoryID)
          and EntryWithinSec(entry, 15, now, clk) then
        if lootHistoryID and not opts.fromLootHistory and not EntryLhID(entry) then entry.lootHistoryID = lootHistoryID end
        return entry
      end
    end
  end

  -- Pass 5: encounter replay / C_LootHistory dropKey matching an already-resolved drop
  if dropKey then
    if winnerName or allPassed then
      for i = #list, 1, -1 do
        local entry = list[i]
        if entry.resolved and not entry.directLoot and not entry.dropKey and matches(entry) then
          if allPassed and entry.allPassed then
            entry.dropKey = dropKey
            return entry
          elseif winnerName and ClassUtil.SamePlayer(entry.winner, winnerName)
              and (not winnerRoll or not entry.winnerRoll or entry.winnerRoll == winnerRoll) then
            entry.dropKey = dropKey
            return entry
          end
        end
      end
      for i = #list, 1, -1 do
        local entry = list[i]
        if entry.resolved and not entry.directLoot and matches(entry)
            and EntryWithinSec(entry, 30, now, clk) then
          if allPassed and entry.allPassed then
            return entry
          elseif winnerName and ClassUtil.SamePlayer(entry.winner, winnerName)
              and (not winnerRoll or not entry.winnerRoll or entry.winnerRoll == winnerRoll) then
            return entry
          end
        end
      end
    else
      for i = #list, 1, -1 do
        local entry = list[i]
        if entry.resolved and not entry.directLoot and not entry.dropKey and matches(entry)
            and EntryWithinSec(entry, 30, now, clk) then
          entry.dropKey = dropKey
          return entry
        end
      end
    end
  end

  -- Pass 5b: post-resolution chat dedupe (runs after unresolved Pass 3 so simultaneous Orb #2 still claims Orb #2)
  if opts.isResolve then
    for i = #list, 1, -1 do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      if entry.resolved and not entry.directLoot and matches(entry)
          and (not lootHistoryID or not eLh or eLh == lootHistoryID)
          and EntryWithinSec(entry, 15, now, clk) then
        if (allPassed and entry.allPassed)
            or (winnerName and ClassUtil.SamePlayer(entry.winner, winnerName)
              and (not winnerRoll or not entry.winnerRoll or entry.winnerRoll == winnerRoll)) then
          if lootHistoryID and not eLh then entry.lootHistoryID = lootHistoryID end
          return entry
        end
      end
    end
  elseif opts.isSelection and playerName then
    for i = #list, 1, -1 do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      if entry.resolved and not entry.directLoot and matches(entry)
          and ((lootHistoryID and eLh == lootHistoryID)
            or (not eLh and entry.dropKey ~= nil))
          and EntryWithinSec(entry, 15, now, clk) then
        local found, _, existingRoll = PlayerRollState(entry, playerName)
        if (not found) or (existingRoll and opts.choice and existingRoll.choice == opts.choice) then
          if lootHistoryID and not eLh then entry.lootHistoryID = lootHistoryID end
          return entry
        end
      end
    end
  elseif isNumericRoll and playerName and opts.rollNum then
    for i = #list, 1, -1 do
      local entry = list[i]
      local eLh = EntryLhID(entry)
      if entry.resolved and not entry.directLoot and matches(entry)
          and ((lootHistoryID and eLh == lootHistoryID)
            or (not eLh and entry.dropKey ~= nil))
          and EntryWithinSec(entry, 15, now, clk) then
        local found, _, existingRoll = PlayerRollState(entry, playerName)
        if found and existingRoll and existingRoll.roll == opts.rollNum then
          if lootHistoryID and not eLh then entry.lootHistoryID = lootHistoryID end
          return entry
        end
      end
    end
  end

  -- Pass 6: late numeric roll fallback on a recent resolved entry without overwriting existing roll numbers
  if isNumericRoll then
    for i = #list, 1, -1 do
      local entry = list[i]
      local boundLh = EntryLhID(entry) or DropKeyLhID(entry.dropKey)
      if entry.resolved and not entry.directLoot and matches(entry)
          and (not dropKey or not entry.dropKey)
          and (not lootHistoryID or not boundLh or boundLh == lootHistoryID)
          and EntryWithinSec(entry, C.LATE_ROLL_WINDOW_SEC, now, clk)
          and not playerAlreadyRolled(entry) then
        return entry
      end
    end
  end
end

local function FindHistoryForChat(link, preferUnresolved, lootHistoryID, allowLootUpgrade)
  local h = EnsureHistoryTable()
  if not h or (#h.items == 0 and #h.world == 0) then return nil end
  local key = Helper.ItemLinkKey and Helper.ItemLinkKey(link) or nil
  local id = ItemIDOf(link)
  if not key and not id then return nil end
  local opts
  if type(preferUnresolved) == "table" then
    opts = preferUnresolved
  else
    opts = {
      preferUnresolved = preferUnresolved,
      lootHistoryID = lootHistoryID,
      allowLootUpgrade = allowLootUpgrade,
    }
  end
  local first, second = h.items, h.world
  if not InTrackedInstance() then
    first, second = h.world, h.items
  end
  return FindHistoryInList(first, key, id, opts)
    or FindHistoryInList(second, key, id, opts)
end

local function HasRecentRollWinMatch(h, link, winnerName)
  if not h or type(winnerName) ~= "string" or winnerName == "" then return false end
  local key = Helper.ItemLinkKey and Helper.ItemLinkKey(link) or nil
  local id = ItemIDOf(link)
  if not key and not id then return false end
  local now = Now()
  local clk = Clock()
  local function scan(list)
    if type(list) ~= "table" then return false end
    for i = #list, 1, -1 do
      local entry = list[i]
      if type(entry) == "table" and not entry.directLoot and not entry.lootLineMatched and entry.resolved then
        local matchItem = (key and entry.link and Helper.ItemLinkKey and Helper.ItemLinkKey(entry.link) == key)
          or (id ~= nil and entry.itemID == id)
        if matchItem and ClassUtil.SamePlayer(entry.winner, winnerName)
            and EntryWithinSec(entry, 25, now, clk) then
          entry.lootLineMatched = true
          return true
        end
      end
    end
    return false
  end
  return scan(h.items) or scan(h.world)
end

function ClassUtil.Unit(unit)
  if type(UnitClass) == "function" then
    local ok, _, cls = pcall(UnitClass, unit)
    cls = ok and Plain(cls) or nil
    if type(cls) == "string" and cls ~= "" then return cls:upper() end
  end
  if type(UnitClassBase) == "function" then
    local ok, cls = pcall(UnitClassBase, unit)
    cls = ok and Plain(cls) or nil
    if type(cls) == "string" and cls ~= "" then return cls:upper() end
  end
  return nil
end

function ClassUtil.Player()
  return ClassUtil.Unit("player")
end

function ClassUtil.FromRollInfo(r)
  if type(r) ~= "table" then return nil end
  local pc = Plain(r.playerClass)
  if type(pc) == "string" and pc ~= "" then return pc:upper() end
  local guid = Plain(r.playerGUID)
  if type(guid) == "string" and guid ~= "" and type(GetPlayerInfoByGUID) == "function" then
    local ok, _, engClass = pcall(GetPlayerInfoByGUID, guid)
    engClass = ok and Plain(engClass) or nil
    if type(engClass) == "string" and engClass ~= "" then return engClass:upper() end
  end
  return nil
end

function ClassUtil.Resolve(name, isMe, explicitClass)
  if type(explicitClass) == "string" and explicitClass ~= "" then return explicitClass:upper() end
  if isMe then return ClassUtil.Player() end
  if ClassUtil.LookupParty and type(name) == "string" and name ~= "" then
    return ClassUtil.LookupParty(name)
  end
  return nil
end

local function UpsertPartyRoll(entry, name, choice, rollNum, isSelf, explicitClass)
  if not entry then return end
  if type(entry.rolls) ~= "table" then entry.rolls = {} end
  local mine = isSelf == true or IsMe(name)
  local displayName = mine and PlayerName() or Plain(name)
  if type(displayName) ~= "string" or displayName == "" then return end
  local rec
  for _, existing in ipairs(entry.rolls) do
    if (mine and existing.isMe) or ClassUtil.SamePlayer(existing.name, displayName) then
      rec = existing
      break
    end
  end
  if not rec then
    rec = { name = displayName, isMe = mine }
    entry.rolls[#entry.rolls + 1] = rec
  end
  local cls = ClassUtil.Resolve(displayName, mine, explicitClass)
  if cls and not rec.classFile then
    rec.classFile = cls
    if Helper.LootRollChat and type(Helper.LootRollChat.RecordPlayerClass) == "function" then
      Helper.LootRollChat.RecordPlayerClass(displayName, cls)
    end
  end
  local lockedFinal = (entry.resolved == true and entry.resolvedByLootItem ~= true)
  local addingMissingRoll = (type(rollNum) == "number" and rollNum > 0)
    and not (type(rec.roll) == "number" and rec.roll > 0)
  if choice and not (lockedFinal and rec.choice and not addingMissingRoll) then
    rec.choice = choice
  end
  if type(rollNum) == "number" and rollNum > 0 then
    if not (lockedFinal and type(rec.roll) == "number" and rec.roll > 0) then
      rec.roll = rollNum
    end
  end
  if mine then
    rec.isMe = true
    local addingMyRoll = (type(rollNum) == "number" and rollNum > 0)
      and not (type(entry.myRoll) == "number" and entry.myRoll > 0)
    if choice and not (lockedFinal and entry.myChoice and not addingMyRoll) then
      entry.myChoice = choice
    end
    if type(rollNum) == "number" and rollNum > 0 then
      if not (lockedFinal and type(entry.myRoll) == "number" and entry.myRoll > 0) then
        entry.myRoll = rollNum
      end
    end
  end
  CoalesceSettingsRefresh()
end

-- Localized chat pattern parser ---------------------------------------------------------------------------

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
      :gsub("|cn[^:]+:([^|]*)|r", "%1")
      :gsub("|c%x%x%x%x%x%x%x%x([^|]*)|r", "%1")
    caps = { clean:match(p.pattern) }
  end
  if #caps == 0 then return nil end
  local args = {}
  for k, argIdx in ipairs(p.order) do
    local v = caps[k]
    if type(v) == "string" and not v:find("|Hitem:", 1, true) then
      v = v:gsub("|Hplayer:[^|]*|h%[?([^%]|]*)%]?|h", "%1")
        :gsub("|cn[^:]+:", "")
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

local function NormalizeChoiceWord(word)
  if type(word) ~= "string" or word == "" then return nil end
  local low = word:lower()
  if low:find("need", 1, true) or (type(_G.NEED) == "string" and low == _G.NEED:lower()) then
    return "need"
  end
  if low:find("greed", 1, true) or (type(_G.GREED) == "string" and low == _G.GREED:lower()) then
    return "greed"
  end
  if low:find("disenchant", 1, true) or (type(_G.ROLL_DISENCHANT) == "string" and low == _G.ROLL_DISENCHANT:lower()) then
    return "disenchant"
  end
  if low:find("transmog", 1, true) or (type(_G.TRANSMOG) == "string" and low == _G.TRANSMOG:lower()) then
    return "transmog"
  end
  if low:find("pass", 1, true) or (type(_G.PASS) == "string" and low == _G.PASS:lower()) then
    return "pass"
  end
end

local function MatchFallbackWon(text)
  local body = text:gsub("|HlootHistory:[^|]*|h.-|h:?%s*", "")
  body = body:gsub("|Hplayer:[^|]*|h%[?([^%]|]*)%]?|h", "%1")
  local who, choiceWord, rollStr, link = body:match("^(.+) %(([^%-]+)%- (%d+)[^%)]*%) [Ww]on: (.+)$")
  if who and link and link:find("|Hitem:", 1, true) then
    who = who:gsub("^%s+", ""):gsub("%s+$", "")
    local isMe = (who == "You") or IsMe(who)
    return link, tonumber(rollStr), isMe and PlayerName() or who, NormalizeChoiceWord(choiceWord), isMe
  end
  local who2, link2 = body:match("^(.+) [Ww]on: (.+)$")
  if who2 and link2 and link2:find("|Hitem:", 1, true) then
    who2 = who2:gsub("^%s+", ""):gsub("%s+$", "")
    local isMe = (who2 == "You") or IsMe(who2)
    return link2, nil, isMe and PlayerName() or who2, nil, isMe
  end
  return nil
end

local function Patterns()
  if patterns then return patterns end
  patterns = {
    needSelf = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_SELF)),
    needSelfOS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_SELF_OFF_SPEC)),
    greedSelf = MakePattern(LootFormat(_G.LOOT_ROLL_GREED_SELF)),
    passSelf = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_SELF)),
    passSelfAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_SELF_AUTO)),
    passAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO)),
    passAutoF = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO_FEMALE)),
    deSelf = MakePattern(LootFormat(_G.LOOT_ROLL_DISENCHANT_SELF)),
    deOther = MakePattern(LootFormat(_G.LOOT_ROLL_DISENCHANT)),
    needOther = MakePattern(LootFormat(_G.LOOT_ROLL_NEED)),
    needOtherOS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_OFF_SPEC)),
    needOtherMS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_MAIN_SPEC)),
    greedOther = MakePattern(LootFormat(_G.LOOT_ROLL_GREED)),
    passOther = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED)),
    rolledNeed = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED)),
    rolledNeedOS = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED_OFF_SPEC)),
    rolledNeedBonus = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED_ROLE_BONUS)),
    rolledGreed = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_GREED)),
    rolledDE = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_DE)),
    rolledTransmog = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_TRANSMOG)),
    lostRoll = MakePattern(LootFormat(_G.LOOT_ROLL_LOST_ROLL)),
    youWon = MakePattern(LootFormat(_G.LOOT_ROLL_YOU_WON)),
    won = MakePattern(LootFormat(_G.LOOT_ROLL_WON)),
    allPassed = MakePattern(LootFormat(_G.LOOT_ROLL_ALL_PASSED)),
    lootSelf = MakePattern(_G.LOOT_ITEM_SELF),
    lootSelfMulti = MakePattern(_G.LOOT_ITEM_SELF_MULTIPLE),
    lootOther = MakePattern(_G.LOOT_ITEM),
    lootOtherMulti = MakePattern(_G.LOOT_ITEM_MULTIPLE),
    reset = MakePattern(_G.INSTANCE_RESET_SUCCESS or "%s has been reset."),
    noSpam = {},
  }
  local noSpamKinds = {
    { "NEED", "need" },
    { "NEED_MAIN_SPEC", "need" },
    { "NEED_OFF_SPEC", "need" },
    { "NEED_ROLE_BONUS", "need" },
    { "GREED", "greed" },
    { "DE", "disenchant" },
    { "DISENCHANT", "disenchant" },
    { "TRANSMOG", "transmog" },
    { "TRANSMOGRIFICATION", "transmog" },
  }
  for _, pair in ipairs(noSpamKinds) do
    for _, who in ipairs({ "YOU_WON", "WON" }) do
      local pat = MakePattern(LootFormat(_G["LOOT_ROLL_" .. who .. "_NO_SPAM_" .. pair[1]]))
      if pat then
        patterns.noSpam[#patterns.noSpam + 1] = {
          p = pat,
          me = (who == "YOU_WON"),
          kind = pair[2],
        }
      end
    end
  end
  return patterns
end

local function OnLootChat(text)
  if not settings or not settings.enabled then return end
  local h = EnsureHistoryTable()
  local inTracked, _, _, instKind = InTrackedInstance()
  local inRaid = type(IsInRaid) == "function" and Read(IsInRaid) == true
  if not inTracked and not inRaid and (not h or (#h.items == 0 and #h.world == 0)) and #activeRolls == 0 then
    return
  end
  text = Plain(text)
  if type(text) ~= "string" or text == "" then return end
  local p = Patterns()
  local lhID = ParseLootHistoryID(text)

  local function findOrStart(link, opts)
    if not link then return nil end
    local entry = FindHistoryForChat(link, opts)
    if not entry and inTracked then
      entry = RecordChatHistoryStart(link, lhID)
    end
    return entry
  end

  for _, ns in ipairs(p.noSpam) do
    local a = MatchPattern(ns.p, text)
    if a then
      local link, num, name = ExtractRollArgs(a)
      if ns.me or not name then name = PlayerName() end
      local winName = (ns.me or IsMe(name)) and PlayerName() or name
      local entry = findOrStart(link, {
        preferUnresolved = true,
        lootHistoryID = lhID,
        allowLootUpgrade = true,
        isResolve = true,
        winnerName = winName,
        winnerRoll = num,
      })
      if entry then
        local wasResolved = (entry.resolved == true and entry.resolvedByLootItem ~= true)
        UpsertPartyRoll(entry, name, ns.kind, num, ns.me)
        entry.winner = winName
        entry.winnerIsMe = ns.me or IsMe(name)
        entry.winnerClass = entry.winnerClass or ClassUtil.Resolve(entry.winner, entry.winnerIsMe)
        if num then entry.winnerRoll = num end
        entry.winnerChoice = ns.kind
        entry.resolved = true
        entry.resolvedClock = entry.resolvedClock or Clock()
        entry.resolvedByLootItem = nil
        NotifyDrawer(not wasResolved, entry)
        CoalesceSettingsRefresh()
      end
      return
    end
  end

  local a = MatchPattern(p.youWon, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, {
      preferUnresolved = true,
      lootHistoryID = lhID,
      allowLootUpgrade = true,
      isResolve = true,
      winnerName = PlayerName(),
    })
    if entry then
      local wasResolved = (entry.resolved == true and entry.resolvedByLootItem ~= true)
      entry.winner = PlayerName()
      entry.winnerIsMe = true
      entry.winnerClass = entry.winnerClass or ClassUtil.Player()
      entry.winnerRoll = entry.myRoll or entry.winnerRoll
      entry.winnerChoice = entry.myChoice or entry.winnerChoice
      entry.resolved = true
      entry.resolvedClock = entry.resolvedClock or Clock()
      entry.resolvedByLootItem = nil
      NotifyDrawer(not wasResolved, entry)
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.won, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local winName = name and (IsMe(name) and PlayerName() or name) or nil
    local entry = findOrStart(link, {
      preferUnresolved = true,
      lootHistoryID = lhID,
      allowLootUpgrade = true,
      isResolve = true,
      winnerName = winName,
    })
    if entry and name then
      local wasResolved = (entry.resolved == true and entry.resolvedByLootItem ~= true)
      entry.winner = winName
      entry.winnerIsMe = IsMe(name)
      for _, r in ipairs(entry.rolls or {}) do
        if ClassUtil.SamePlayer(r.name, entry.winner) then
          if r.roll then entry.winnerRoll = r.roll end
          if r.choice then entry.winnerChoice = r.choice end
          if r.classFile and not entry.winnerClass then entry.winnerClass = r.classFile end
          break
        end
      end
      entry.winnerClass = entry.winnerClass or ClassUtil.Resolve(entry.winner, entry.winnerIsMe)
      entry.resolved = true
      entry.resolvedClock = entry.resolvedClock or Clock()
      entry.resolvedByLootItem = nil
      NotifyDrawer(not wasResolved, entry)
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.allPassed, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, {
      preferUnresolved = true,
      lootHistoryID = lhID,
      isResolve = true,
      allPassed = true,
    })
    if entry then
      local wasResolved = (entry.resolved == true and entry.resolvedByLootItem ~= true)
      entry.allPassed = true
      entry.resolved = true
      entry.resolvedClock = entry.resolvedClock or Clock()
      NotifyDrawer(not wasResolved, entry)
      CoalesceSettingsRefresh()
    end
    return
  end

  a = MatchPattern(p.rolledNeed, text) or MatchPattern(p.rolledNeedOS, text) or MatchPattern(p.rolledNeedBonus, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isNumericRoll = true, playerName = name, rollNum = num })
    if entry and name then
      UpsertPartyRoll(entry, name, "need", num)
      if entry.resolved then
        if entry.winner and ClassUtil.SamePlayer(entry.winner, name) then
          if num and num > 0 and not entry.winnerRoll then entry.winnerRoll = num end
          if not entry.winnerChoice then entry.winnerChoice = "need" end
        end
        NotifyDrawer(false, entry)
      end
    end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "need", num)
    end
    return
  end

  a = MatchPattern(p.rolledGreed, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isNumericRoll = true, playerName = name, rollNum = num })
    if entry and name then
      UpsertPartyRoll(entry, name, "greed", num)
      if entry.resolved then
        if entry.winner and ClassUtil.SamePlayer(entry.winner, name) then
          if num and num > 0 and not entry.winnerRoll then entry.winnerRoll = num end
          if not entry.winnerChoice then entry.winnerChoice = "greed" end
        end
        NotifyDrawer(false, entry)
      end
    end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "greed", num)
    end
    return
  end

  a = MatchPattern(p.rolledDE, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isNumericRoll = true, playerName = name, rollNum = num })
    if entry and name then
      UpsertPartyRoll(entry, name, "disenchant", num)
      if entry.resolved then
        if entry.winner and ClassUtil.SamePlayer(entry.winner, name) then
          if num and num > 0 and not entry.winnerRoll then entry.winnerRoll = num end
          if not entry.winnerChoice then entry.winnerChoice = "disenchant" end
        end
        NotifyDrawer(false, entry)
      end
    end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "disenchant", num)
    end
    return
  end

  a = MatchPattern(p.rolledTransmog, text)
  if a then
    local link, num, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isNumericRoll = true, playerName = name, rollNum = num })
    if entry and name then
      UpsertPartyRoll(entry, name, "transmog", num)
      if entry.resolved then
        if entry.winner and ClassUtil.SamePlayer(entry.winner, name) then
          if num and num > 0 and not entry.winnerRoll then entry.winnerRoll = num end
          if not entry.winnerChoice then entry.winnerChoice = "transmog" end
        end
        NotifyDrawer(false, entry)
      end
    end
    return
  end

  a = MatchPattern(p.lostRoll, text)
  if a then
    local link, num, choiceWord = ExtractRollArgs(a)
    if link then
      local kind = NormalizeChoiceWord(choiceWord) or "greed"
      local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isNumericRoll = true, playerName = PlayerName(), rollNum = num })
      if entry then
        UpsertPartyRoll(entry, PlayerName(), kind, num, true)
        if entry.resolved then NotifyDrawer(false, entry) end
      end
    end
    return
  end

  a = MatchPattern(p.needSelf, text) or MatchPattern(p.needSelfOS, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = PlayerName(), choice = "need" })
    if entry then UpsertPartyRoll(entry, PlayerName(), "need", nil, true) end
    return
  end

  a = MatchPattern(p.greedSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = PlayerName(), choice = "greed" })
    if entry then UpsertPartyRoll(entry, PlayerName(), "greed", nil, true) end
    return
  end

  a = MatchPattern(p.passSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = PlayerName(), choice = "pass" })
    if entry then UpsertPartyRoll(entry, PlayerName(), "pass", nil, true) end
    return
  end

  a = MatchPattern(p.passSelfAuto, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = PlayerName(), choice = "autopass" })
    if entry then UpsertPartyRoll(entry, PlayerName(), "autopass", nil, true) end
    return
  end

  a = MatchPattern(p.deSelf, text)
  if a then
    local link = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = PlayerName(), choice = "disenchant" })
    if entry then UpsertPartyRoll(entry, PlayerName(), "disenchant", nil, true) end
    return
  end

  a = MatchPattern(p.passAuto, text) or MatchPattern(p.passAutoF, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local who = (not name or IsMe(name)) and PlayerName() or name
    local ch = (not name or IsMe(name)) and "autopass" or "pass"
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = who, choice = ch })
    if entry then
      if not name or IsMe(name) then
        UpsertPartyRoll(entry, PlayerName(), "autopass", nil, true)
      else
        UpsertPartyRoll(entry, name, "pass")
      end
    end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "pass")
    end
    return
  end

  a = MatchPattern(p.needOther, text) or MatchPattern(p.needOtherOS, text) or MatchPattern(p.needOtherMS, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = name, choice = "need" })
    if entry and name then
      UpsertPartyRoll(entry, name, "need")
    end
    if link and name and not IsMe(name) then
      if RecordActiveVote then RecordActiveVote(entry, link, lhID, name, "need") end
      if entry then NotifyDrawerNeed(entry, name) end
    end
    return
  end

  a = MatchPattern(p.greedOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = name, choice = "greed" })
    if entry and name then UpsertPartyRoll(entry, name, "greed") end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "greed")
    end
    return
  end

  a = MatchPattern(p.deOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = name, choice = "disenchant" })
    if entry and name then UpsertPartyRoll(entry, name, "disenchant") end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "disenchant")
    end
    return
  end

  a = MatchPattern(p.passOther, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    local entry = findOrStart(link, { preferUnresolved = true, lootHistoryID = lhID, isSelection = true, playerName = name, choice = "pass" })
    if entry and name then UpsertPartyRoll(entry, name, "pass") end
    if link and name and not IsMe(name) and RecordActiveVote then
      RecordActiveVote(entry, link, lhID, name, "pass")
    end
    return
  end

  if text:find("|HlootHistory:", 1, true) and text:find("|Hitem:", 1, true) then
    local fLink, fNum, fWho, fChoice, fIsMe = MatchFallbackWon(text)
    if fLink and fWho then
      local entry = findOrStart(fLink, {
        preferUnresolved = true,
        lootHistoryID = lhID,
        allowLootUpgrade = true,
        isResolve = true,
        winnerName = fWho,
        winnerRoll = fNum,
      })
      if entry then
        local wasResolved = (entry.resolved == true and entry.resolvedByLootItem ~= true)
        if fChoice or fNum then
          UpsertPartyRoll(entry, fWho, fChoice, fNum, fIsMe)
        end
        entry.winner = fWho
        entry.winnerIsMe = fIsMe == true
        entry.winnerClass = entry.winnerClass or ClassUtil.Resolve(entry.winner, entry.winnerIsMe)
        if fNum and fNum > 0 then entry.winnerRoll = fNum end
        if fChoice then entry.winnerChoice = fChoice end
        entry.resolved = true
        entry.resolvedClock = entry.resolvedClock or Clock()
        entry.resolvedByLootItem = nil
        NotifyDrawer(not wasResolved, entry)
        CoalesceSettingsRefresh()
      end
      return
    end
  end

  -- Fallback:
  --   (a) Resolve an unresolved recent roll (already submitted by us) via direct "X receives loot: [Item]."
  --   (b) Record Rare/Epic/Legendary raid direct/Master Loot drops (and outdoor World Boss Epics in a raid)
  --       so Master Looter raids populate run history and the Loot Window without suppressing raid chat.
  local lootArgs = MatchPattern(p.lootSelfMulti, text) or MatchPattern(p.lootSelf, text)
  local lootIsSelf = lootArgs ~= nil
  if not lootArgs then
    lootArgs = MatchPattern(p.lootOtherMulti, text) or MatchPattern(p.lootOther, text)
  end
  if lootArgs then
    local link, qty, who = ExtractRollArgs(lootArgs)
    if link and (lootIsSelf or (type(who) == "string" and who ~= "")) then
      local winnerName = lootIsSelf and PlayerName() or (IsMe(who) and PlayerName() or who)
      local mine = lootIsSelf or IsMe(who)
      if HasRecentRollWinMatch(h, link, winnerName) then
        return
      end
      local entry = LootRoll.FindUnresolvedEntryForItem and LootRoll.FindUnresolvedEntryForItem(link, winnerName)
      if entry then
        entry.winner = winnerName
        entry.winnerIsMe = mine
        for _, r in ipairs(entry.rolls or {}) do
          if type(r.name) == "string" and r.name:lower() == winnerName:lower() then
            if r.roll then entry.winnerRoll = r.roll end
            if r.choice then entry.winnerChoice = r.choice end
            if r.classFile and not entry.winnerClass then entry.winnerClass = r.classFile end
            break
          end
        end
        entry.winnerClass = entry.winnerClass or ClassUtil.Resolve(winnerName, mine)
        if mine then
          entry.winnerRoll = entry.myRoll or entry.winnerRoll
          entry.winnerChoice = entry.myChoice or entry.winnerChoice
        end
        entry.resolved = true
        entry.resolvedClock = Clock()
        entry.resolvedByLootItem = true
        NotifyDrawer(true, entry)
        CoalesceSettingsRefresh()
        return
      end
      local quality = QualityFromLink(link) or 0
      local isRaidDirect = (inTracked and instKind == "raid" and quality >= 3)
      local isWorldBossDirect = (not inTracked and inRaid and quality >= 4)
      if isRaidDirect or isWorldBossDirect then
        local directEntry = RecordChatHistoryStart(link, nil, {
          directLoot = true,
          winner = winnerName,
          winnerIsMe = mine,
          winnerClass = ClassUtil.Resolve(winnerName, mine),
          count = qty or 1,
          allowWorld = isWorldBossDirect,
        })
        if directEntry then
          NotifyDrawer(true, directEntry)
        end
      end
    end
  end
end

local function MergeLootHistoryDrop(info, dropKey, lhID, updateOnly)
  if type(info) ~= "table" then return end
  local link = Plain(info.itemHyperlink)
  if type(link) ~= "string" or link == "" then return end
  lhID = ClassUtil.LootListIDOf(lhID, info)
  local infoAllPassed = Plain(info.allPassed) == true
  local winnerInfo = type(info.winner) == "table" and info.winner or nil
  if not winnerInfo and type(info.rollInfos) == "table" then
    for i = 1, #info.rollInfos do
      local r = info.rollInfos[i]
      if type(r) == "table" and Plain(r.isWinner) == true then
        winnerInfo = r
        break
      end
    end
  end
  local infoWName, infoWRoll
  if type(winnerInfo) == "table" then
    local wSelf = Plain(winnerInfo.isSelf) == true
    infoWName = wSelf and PlayerName() or Plain(winnerInfo.playerName)
    infoWRoll = tonumber(Plain(winnerInfo.roll))
  end
  local entry = FindHistoryForChat(link, {
    preferUnresolved = true,
    allowLootUpgrade = true,
    dropKey = dropKey,
    lootHistoryID = lhID,
    fromLootHistory = true,
    isResolve = (infoAllPassed or infoWName ~= nil),
    winnerName = infoWName,
    winnerRoll = infoWRoll,
    allPassed = infoAllPassed,
  })
  if not entry and not updateOnly and InTrackedInstance()
      and (infoAllPassed or type(winnerInfo) == "table" or (type(info.rollInfos) == "table" and #info.rollInfos > 0)) then
    entry = RecordChatHistoryStart(link, nil, { dropKey = dropKey })
  end
  if not entry and #activeRolls == 0 then return end
  if entry and dropKey and not entry.dropKey then
    entry.dropKey = dropKey
  end
  local wasResolved = entry and (entry.resolved == true and entry.resolvedByLootItem ~= true) or false
  local rollsChanged = false
  local S = Enum and Enum.EncounterLootDropRollState or {}
  local function mapState(st)
    if st == (S.NeedMainSpec or 0) or st == (S.NeedOffSpec or 1) then return "need" end
    if st == (S.Transmog or 2) then return "transmog" end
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
        local rClass = ClassUtil.FromRollInfo(r)
        if entry and name and (choice or rollVal) then
          UpsertPartyRoll(entry, name, choice, rollVal, isSelf, rClass)
          rollsChanged = true
        end
        if not isSelf and name and choice and RecordActiveVote then
          RecordActiveVote(entry, link, lhID, name, choice, rollVal, rClass)
        end
      end
    end
  end
  if not entry then return end
  if infoAllPassed then
    entry.allPassed = true
    entry.resolved = true
    entry.resolvedClock = entry.resolvedClock or Clock()
    entry.resolvedByLootItem = nil
  elseif type(winnerInfo) == "table" then
    local wSelf = Plain(winnerInfo.isSelf) == true
    local wName = wSelf and PlayerName() or Plain(winnerInfo.playerName)
    if type(wName) == "string" and wName ~= "" then
      entry.winner = wName
      entry.winnerIsMe = wSelf or IsMe(wName)
      entry.winnerClass = entry.winnerClass or ClassUtil.Resolve(wName, entry.winnerIsMe, ClassUtil.FromRollInfo(winnerInfo))
      local wRoll = tonumber(Plain(winnerInfo.roll))
      if wRoll and wRoll > 0 then entry.winnerRoll = wRoll end
      local wChoice = mapState(Plain(winnerInfo.state))
      if wChoice then entry.winnerChoice = wChoice end
      entry.resolved = true
      entry.resolvedClock = entry.resolvedClock or Clock()
      entry.resolvedByLootItem = nil
    end
  end
  if entry.resolved and not wasResolved then
    NotifyDrawer(true, entry)
  elseif entry.resolved and rollsChanged then
    NotifyDrawer(false, entry)
  end
  CoalesceSettingsRefresh()
end

function LootRoll.SyncUnresolvedFromLootHistory()
  if not settings or not settings.enabled then return false end
  if not C_LootHistory then return false end
  local h = EnsureHistoryTable()
  if not h then return false end
  local hasUnresolved = false
  local items = h.items
  if type(items) == "table" then
    for i = 1, #items do
      if type(items[i]) == "table" and not items[i].resolved then
        hasUnresolved = true
        break
      end
    end
  end
  if not hasUnresolved and type(h.world) == "table" then
    for i = 1, #h.world do
      if type(h.world[i]) == "table" and not h.world[i].resolved then
        hasUnresolved = true
        break
      end
    end
  end
  if not hasUnresolved then return false end

  local synced = false
  local seenEnc = {}
  local encOrder = {}
  local function addEnc(encID)
    if type(encID) == "number" and not seenEnc[encID] then
      seenEnc[encID] = true
      encOrder[#encOrder + 1] = encID
    end
  end
  addEnc(0)
  if type(C_LootHistory.GetAllEncounterInfos) == "function" then
    local ok, infos = pcall(C_LootHistory.GetAllEncounterInfos)
    if ok and type(infos) == "table" then
      for i = #infos, math.max(1, #infos - 4), -1 do
        local ei = infos[i]
        local eid = type(ei) == "table" and tonumber(Plain(ei.encounterID)) or nil
        if eid then addEnc(eid) end
      end
    end
  end

  if type(C_LootHistory.GetSortedInfoForDrop) == "function" and type(items) == "table" then
    for i = 1, #items do
      local entry = items[i]
      local eLh = EntryLhID(entry)
      if type(entry) == "table" and not entry.resolved and eLh then
        for j = 1, #encOrder do
          local enc = encOrder[j]
          local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, enc, eLh)
          if ok and type(info) == "table" then
            local dropKey = ClassUtil.DropKeyOf(enc, eLh, info)
            MergeLootHistoryDrop(info, dropKey, eLh, true)
            synced = true
            if entry.resolved then break end
          end
        end
      end
    end
  end

  if type(C_LootHistory.GetSortedDropsForEncounter) == "function" then
    for j = 1, #encOrder do
      local enc = encOrder[j]
      local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, enc)
      if ok and type(drops) == "table" then
        for idx = 1, #drops do
          local info = drops[idx]
          if type(info) == "table" then
            local dropKey = ClassUtil.DropKeyOf(enc, nil, info, idx)
            local lhID = ClassUtil.LootListIDOf(nil, info)
            MergeLootHistoryDrop(info, dropKey, lhID, true)
            synced = true
          end
        end
      end
    end
  end
  return synced
end

-- Dual-skin UI (Modern Obsidian default + High-Contrast Accessibility) ------------------------------------

VoteUI.VOTE_STYLES = {
  empty = {
    modBg = { 0.075, 0.082, 0.096, 0.65 },
    modBorder = { 1, 1, 1, 0.06 },
    modText = { 0.44, 0.48, 0.56, 0.72 },
    bg = { 0.06, 0.07, 0.09, 0.90 },
    border = { 1, 1, 1, 0.16 },
    text = { 0.54, 0.58, 0.66, 0.90 },
  },
  need = {
    modBg = { 0.36, 0.12, 0.05, 0.96 },
    modBorder = { 1.00, 0.48, 0.18, 0.95 },
    modText = { 1.00, 0.88, 0.78, 1.0 },
    bg = { 0.44, 0.12, 0.04, 0.98 },
    border = { 1.00, 0.56, 0.20, 1.0 },
    text = { 1.00, 0.92, 0.82, 1.0 },
  },
  greed = {
    modBg = { 0.22, 0.17, 0.06, 0.92 },
    modBorder = { 0.96, 0.78, 0.28, 0.68 },
    modText = { 0.99, 0.92, 0.72, 1.0 },
    bg = { 0.28, 0.21, 0.05, 0.96 },
    border = { 1.00, 0.82, 0.24, 0.95 },
    text = { 1.00, 0.95, 0.78, 1.0 },
  },
  pass = {
    modBg = { 0.14, 0.12, 0.16, 0.88 },
    modBorder = { 0.76, 0.56, 0.62, 0.48 },
    modText = { 0.84, 0.78, 0.82, 1.0 },
    bg = { 0.22, 0.12, 0.14, 0.95 },
    border = { 0.92, 0.52, 0.56, 0.85 },
    text = { 0.94, 0.84, 0.86, 1.0 },
  },
}

VoteUI.CLASS_HEX_FALLBACK = {
  WARRIOR = "c69b6d", PALADIN = "f48cba", HUNTER = "aad372", ROGUE = "fff468",
  PRIEST = "ffffff", DEATHKNIGHT = "c41e3a", SHAMAN = "0070dd", MAGE = "3fc7eb",
  WARLOCK = "8788ee", MONK = "00ff98", DRUID = "ff7c0a", DEMONHUNTER = "a330c9",
  EVOKER = "33937f",
}

local LayoutCards, StopUpdates, SyncPreviewBar, FinishRoll, SetPref
local CardMetrics, RefreshCardVotes, ShowLiveVotesTooltip, ShowActionButtonTooltip

function VoteUI.NormalizeVoteChoice(choice)
  if choice == "autopass" then return "pass" end
  if choice == "need" or choice == "greed" or choice == "pass" or choice == "disenchant" then
    return choice
  end
  return nil
end

ClassUtil.LookupParty = function(name)
  if type(name) ~= "string" or name == "" then return nil end
  if Helper.LootRollChat and type(Helper.LootRollChat.LookupClass) == "function" then
    local ok, cls = pcall(Helper.LootRollChat.LookupClass, name, false)
    if ok and type(cls) == "string" and cls ~= "" then return cls end
  end
  local target = name:lower()
  local shortTarget = target:match("^([^%-]+)%-") or target
  local function matchesPair(a, b)
    a, b = Plain(a), Plain(b)
    if type(a) ~= "string" or a == "" then return false end
    local lowA = a:lower()
    if lowA == target or lowA == shortTarget then return true end
    if type(b) == "string" and b ~= "" then
      local spaceLow = (a .. " " .. b):lower()
      local dashLow = (a .. "-" .. b):lower()
      if spaceLow == target or spaceLow == shortTarget or dashLow == target then return true end
    end
    return false
  end
  local function checkUnit(unit)
    local matched = false
    if Helper.UnitDisplayName then
      local ok, disp = pcall(Helper.UnitDisplayName, unit)
      if ok and type(disp) == "string" and disp ~= "" then
        local low = disp:lower()
        if low == target or low == shortTarget then matched = true end
      end
    end
    if not matched and type(UnitFullName) == "function" then
      local ok, a, b = pcall(UnitFullName, unit)
      if ok and matchesPair(a, b) then matched = true end
    end
    if not matched and type(UnitName) == "function" then
      local ok, a, b = pcall(UnitName, unit)
      if ok and matchesPair(a, b) then matched = true end
    end
    if matched then
      return ClassUtil.Unit(unit)
    end
    return nil
  end
  if type(IsInRaid) == "function" and Read(IsInRaid) == true then
    local n = type(GetNumGroupMembers) == "function" and (tonumber(Read(GetNumGroupMembers)) or 40) or 40
    for i = 1, math.min(40, math.max(0, n)) do
      local cls = checkUnit("raid" .. i)
      if cls then return cls end
    end
  else
    for i = 1, 4 do
      local cls = checkUnit("party" .. i)
      if cls then return cls end
    end
  end
  if type(GetRaidRosterInfo) == "function" and type(GetNumGroupMembers) == "function" then
    local n = tonumber(Read(GetNumGroupMembers)) or 0
    for i = 1, math.min(40, math.max(0, n)) do
      local ok, rName, _, _, _, _, rFile = pcall(GetRaidRosterInfo, i)
      if ok then
        rName, rFile = Plain(rName), Plain(rFile)
        if type(rName) == "string" and rName ~= "" and type(rFile) == "string" and rFile ~= "" then
          local low = rName:lower()
          local short = low:match("^([^%-]+)%-") or low
          if low == target or short == shortTarget then
            return rFile:upper()
          end
        end
      end
    end
  end
  return nil
end

function VoteUI.EnsureRollVotes(roll)
  if type(roll.votes) == "table" and type(roll.votes.byPlayer) == "table" and type(roll.votes.order) == "table" then
    return roll.votes
  end
  local store = { byPlayer = {}, order = {} }
  if type(roll.votes) == "table" then
    for i = 1, #roll.votes do
      local v = roll.votes[i]
      if type(v) == "table" and type(v.name) == "string" and v.name ~= "" then
        local ch = VoteUI.NormalizeVoteChoice(v.choice)
        if ch then
          local low = v.name:lower()
          local rec = { name = v.name, choice = ch, roll = tonumber(v.roll), classFile = v.classFile }
          if not store.byPlayer[low] then
            store.byPlayer[low] = rec
            store.order[#store.order + 1] = rec
          end
        end
      end
    end
  end
  roll.votes = store
  return store
end

function VoteUI.CollectRollVotes(roll)
  local out = { need = {}, greed = {}, pass = {}, disenchant = {}, total = 0 }
  if type(roll) ~= "table" or type(roll.votes) ~= "table" then return out end
  local store = VoteUI.EnsureRollVotes(roll)
  for i = 1, #store.order do
    local v = store.order[i]
    local ch = v and VoteUI.NormalizeVoteChoice(v.choice) or nil
    if ch and not IsMe(v.name) then
      local bucket = out[ch]
      if bucket then
        bucket[#bucket + 1] = v
        out.total = out.total + 1
      end
    end
  end
  return out
end

function VoteUI.ColorVoterName(voter, label)
  local text = label or (voter and voter.name) or "?"
  local cls = voter and voter.classFile
  if type(cls) == "string" and cls ~= "" then
    local cc = type(RAID_CLASS_COLORS) == "table" and RAID_CLASS_COLORS[cls] or nil
    if cc and cc.r and cc.g and cc.b then
      return ("|cff%02x%02x%02x%s|r"):format(
        math.floor(cc.r * 255 + 0.5),
        math.floor(cc.g * 255 + 0.5),
        math.floor(cc.b * 255 + 0.5),
        text)
    end
    local hex = VoteUI.CLASS_HEX_FALLBACK[cls]
    if hex then return ("|cff%s%s|r"):format(hex, text) end
  end
  return "|cffe8eef5" .. text .. "|r"
end

function VoteUI.ShortVoterName(name, maxChars)
  if type(name) ~= "string" or name == "" then return "?" end
  if #name <= maxChars then return name end
  local first = name:match("^(%S+)") or name
  if #first <= maxChars then return first end
  return first:sub(1, maxChars)
end

function VoteUI.FormatVotePillText(kind, list, pillW)
  local count = type(list) == "table" and #list or 0
  if count == 0 then return "0" end
  if (pillW or 0) < 84 then
    return kind == "need" and ("! " .. count) or tostring(count)
  end
  local maxChars = pillW >= 112 and 11 or 8
  local first = VoteUI.ColorVoterName(list[1], VoteUI.ShortVoterName(list[1].name, maxChars))
  local prefix
  if kind == "need" then
    prefix = ("|cffff944d! %d|r"):format(count)
  elseif kind == "greed" then
    prefix = ("|cfff7d060%d|r"):format(count)
  else
    prefix = ("|cffc6b8c4%d|r"):format(count)
  end
  if count == 1 then
    return ("%s · %s"):format(prefix, first)
  end
  return ("%s · %s +%d"):format(prefix, first, count - 1)
end

function VoteUI.RefreshOwnedRollTooltip(card)
  if not (card and card.roll and GameTooltip and type(GameTooltip.IsOwned) == "function") then return end
  local checks = {
    { f = card.needVote, kind = "need", vote = true },
    { f = card.greedVote, kind = "greed", vote = true },
    { f = card.passVote, kind = "pass", vote = true },
    { f = card.needBtn, kind = "need", vote = false },
    { f = card.greedBtn, kind = "greed", vote = false },
    { f = card.passBtn, kind = "pass", vote = false },
  }
  for i = 1, #checks do
    local item = checks[i]
    if item.f and Read(GameTooltip.IsOwned, GameTooltip, item.f) == true then
      if item.vote and ShowLiveVotesTooltip then
        ShowLiveVotesTooltip(item.f, card.roll, item.kind)
      elseif not item.vote and ShowActionButtonTooltip then
        ShowActionButtonTooltip(item.f, card, item.kind)
      end
      return
    end
  end
end

function VoteUI.FindActiveRollForVote(rid, link, lhID, fallbackID)
  local key = (link and Helper.ItemLinkKey) and Helper.ItemLinkKey(link) or nil
  local id = ItemIDOf(link) or fallbackID
  if rid ~= nil then
    for i = 1, #activeRolls do
      local r = activeRolls[i]
      if r and not r.autoHidden and r.rollID == rid then return r end
    end
  end
  if lhID ~= nil then
    for i = 1, #activeRolls do
      local r = activeRolls[i]
      if r and not r.autoHidden and r.lhID == lhID then return r end
    end
  end
  if key ~= nil then
    for i = 1, #activeRolls do
      local r = activeRolls[i]
      if r and not r.autoHidden and r.lhID == nil and r.link and Helper.ItemLinkKey
          and Helper.ItemLinkKey(r.link) == key then
        if lhID then r.lhID = lhID end
        return r
      end
    end
  end
  if id ~= nil then
    for i = 1, #activeRolls do
      local r = activeRolls[i]
      if r and not r.autoHidden and r.lhID == nil and r.itemID == id then
        if lhID then r.lhID = lhID end
        return r
      end
    end
  end
  for i = 1, #activeRolls do
    local r = activeRolls[i]
    if r and not r.autoHidden then
      if (key ~= nil and r.link and Helper.ItemLinkKey and Helper.ItemLinkKey(r.link) == key)
          or (id ~= nil and r.itemID == id) then
        return r
      end
    end
  end
  return nil
end

RecordActiveVote = function(entry, link, lhID, name, choice, rollNum, classFile)
  if type(name) ~= "string" or name == "" or IsMe(name) then return false end
  local normChoice = VoteUI.NormalizeVoteChoice(choice)
  if not normChoice then return false end
  local rid = entry and entry.rollID or nil
  local fallbackID = entry and entry.itemID or nil
  local roll = VoteUI.FindActiveRollForVote(rid, link, lhID, fallbackID)
  if not roll then return false end

  local store = VoteUI.EnsureRollVotes(roll)
  local lower = name:lower()
  local cls = (type(classFile) == "string" and classFile ~= "") and classFile or ClassUtil.LookupParty(name)
  local num = (type(rollNum) == "number" and rollNum > 0) and rollNum or nil
  local existing = store.byPlayer[lower]
  local changed = false
  if existing then
    if existing.choice ~= normChoice then
      existing.choice = normChoice
      changed = true
    end
    if num and existing.roll ~= num then
      existing.roll = num
      changed = true
    end
    if cls and existing.classFile ~= cls then
      existing.classFile = cls
      changed = true
    end
  else
    local rec = { name = name, choice = normChoice, roll = num, classFile = cls }
    store.byPlayer[lower] = rec
    store.order[#store.order + 1] = rec
    changed = true
  end

  if changed and RefreshCardVotes and CardMetrics then
    local m = CardMetrics()
    for i = 1, #cardPool do
      local card = cardPool[i]
      if card and card:IsShown() and card.roll == roll then
        RefreshCardVotes(card, roll, m)
        VoteUI.RefreshOwnedRollTooltip(card)
        break
      end
    end
  end
  return changed
end

function LootRoll.RecordLiveVote(link, rollID, lhID, name, choice, rollNum, classFile)
  local entry = rollID ~= nil and { rollID = rollID } or nil
  return RecordActiveVote(entry, link, lhID, name, choice, rollNum, classFile)
end

local function IsHighContrast()
  return settings ~= nil and settings.highContrast == true
end

local function AutoConfirmOn()
  return not settings or settings.autoConfirm ~= false
end

local function ShouldReportChat()
  if settings and settings.reportChat == false then return false end
  if Helper.ChatMuted and Helper.ChatMuted() then return false end
  return true
end

local function HideConfirmPopups(rollID)
  if type(StaticPopup_Hide) ~= "function" then return end
  pcall(StaticPopup_Hide, "CONFIRM_LOOT_ROLL", rollID)
  pcall(StaticPopup_Hide, "CONFIRM_DISENCHANT_ROLL", rollID)
end

local function EnsureAutoRules()
  if not settings then return nil end
  if type(settings.autoRules) ~= "table" then settings.autoRules = {} end
  return settings.autoRules
end

local function NormalizeRuleAction(action)
  if action == "greed" or action == "pass" then return action end
  return nil
end

local function PlainItemName(nameOrLink, itemID)
  local s = Plain(nameOrLink)
  if type(s) == "string" and s ~= "" then
    local bracketed = s:match("|h%[(.-)%]|h")
    if bracketed and bracketed ~= "" then return bracketed end
    return s
  end
  if itemID then
    local getInfo = (C_Item and type(C_Item.GetItemInfo) == "function" and C_Item.GetItemInfo)
      or (type(GetItemInfo) == "function" and GetItemInfo)
    if getInfo then
      local ok, name = pcall(getInfo, itemID)
      name = ok and Plain(name) or nil
      if type(name) == "string" and name ~= "" then return name end
    end
  end
  return itemID and ("Item #" .. tostring(itemID)) or "Item"
end

function LootRoll.GetAutoRule(itemIDOrLink)
  local rules = EnsureAutoRules()
  if not rules then return nil, nil end
  local id = type(itemIDOrLink) == "number" and itemIDOrLink or ItemIDOf(itemIDOrLink) or tonumber(itemIDOrLink)
  if not id then return nil, nil end
  local entry = rules[id]
  if type(entry) == "string" then
    return NormalizeRuleAction(entry), nil
  end
  if type(entry) == "table" then
    local action = NormalizeRuleAction(entry.action)
    if action then return action, entry.name end
  end
  return nil, nil
end

function LootRoll.SetAutoRule(itemID, action, nameOrLink)
  local rules = EnsureAutoRules()
  if not rules then return false end
  local id = type(itemID) == "number" and itemID or ItemIDOf(itemID) or tonumber(itemID)
  if type(id) ~= "number" or id ~= id or id <= 0 or id == math.huge or id % 1 ~= 0 then return false end
  if action == nil then
    rules[id] = nil
    LayoutCards()
    CoalesceSettingsRefresh()
    if LootRoll.RefreshRulesManager then LootRoll.RefreshRulesManager() end
    return true
  end
  local normalized = NormalizeRuleAction(action)
  if not normalized then return false end
  local prev = rules[id]
  local prevName = type(prev) == "table" and prev.name or nil
  local name = PlainItemName(nameOrLink or prevName, id)
  rules[id] = { action = normalized, name = name }
  LayoutCards()
  CoalesceSettingsRefresh()
  if LootRoll.RefreshRulesManager then LootRoll.RefreshRulesManager() end
  return true
end

function LootRoll.RuleLabel(itemID)
  local id = tonumber(itemID)
  if not id then return "Item" end
  local getInfo = (C_Item and type(C_Item.GetItemInfo) == "function" and C_Item.GetItemInfo)
    or (type(GetItemInfo) == "function" and GetItemInfo)
  if getInfo then
    local ok, _, link = pcall(getInfo, id)
    link = ok and Plain(link) or nil
    if type(link) == "string" and link ~= "" then return link end
  end
  local _, savedName = LootRoll.GetAutoRule(id)
  if type(savedName) == "string" and savedName ~= "" then return savedName end
  return "Item #" .. tostring(id)
end

function LootRoll.AutoRules()
  local rules = EnsureAutoRules()
  local list = {}
  if not rules then return list end
  for id, entry in pairs(rules) do
    local numID = tonumber(id)
    local action = type(entry) == "table" and NormalizeRuleAction(entry.action) or NormalizeRuleAction(entry)
    if numID and action then
      local label = LootRoll.RuleLabel(numID)
      local sortName = (label:match("|h%[(.-)%]|h") or label):lower()
      local icon = (C_Item and type(C_Item.GetItemIconByID) == "function" and Read(C_Item.GetItemIconByID, numID))
        or C.FALLBACK_ICON
      list[#list + 1] = {
        itemID = numID,
        action = action,
        name = (type(entry) == "table" and entry.name) or label,
        label = label,
        sort = sortName,
        icon = icon,
      }
    end
  end
  table.sort(list, function(a, b)
    if a.sort ~= b.sort then return a.sort < b.sort end
    return a.itemID < b.itemID
  end)
  return list
end

function LootRoll.DropBagItem(defaultAction)
  if not (Helper.CursorBagItem and settings) then return false end
  local id, link = Helper.CursorBagItem()
  if not id then return false end
  local action = NormalizeRuleAction(defaultAction) or "greed"
  if not (InCombatLockdown and InCombatLockdown()) and type(ClearCursor) == "function" then
    pcall(ClearCursor)
  end
  local label = link or LootRoll.RuleLabel(id)
  local apply = function() LootRoll.SetAutoRule(id, action, label) end
  if Helper.Store and type(Helper.Store.Edit) == "function" then
    Helper.Store.Edit("lootRoll", "Add auto-roll rule", apply)
  else
    apply()
  end
  Helper.Print(("Loot rolls: Always %s saved for %s."):format(action == "pass" and "Pass" or "Greed", label))
  return true
end

function LootRoll.BagItems()
  local found = {}
  if not (C_Container and type(C_Container.GetContainerNumSlots) == "function"
      and type(C_Container.GetContainerItemInfo) == "function") then
    return found
  end
  local bags = Helper.Bags and Helper.Bags() or { 0, 1, 2, 3, 4 }
  for _, bag in ipairs(bags) do
    local slots = tonumber(Read(C_Container.GetContainerNumSlots, bag)) or 0
    for slot = 1, slots do
      local info = Read(C_Container.GetContainerItemInfo, bag, slot)
      if type(info) == "table" then
        local id = tonumber(Plain(info.itemID))
        local link = Plain(info.hyperlink)
        if id and link and not LootRoll.GetAutoRule(id) then
          found[id] = link
        end
      end
    end
  end
  return found
end

function LootRoll.HistoryItems()
  local seen, out = {}, {}
  local runs = LootRoll.Runs()
  for _, run in ipairs(runs) do
    for _, item in ipairs(ClassUtil.RunItems(run)) do
      if type(item) == "table" then
        local id = tonumber(item.itemID) or ItemIDOf(item.link)
        if id and not seen[id] and not LootRoll.GetAutoRule(id) then
          seen[id] = true
          out[#out + 1] = {
            itemID = id,
            link = item.link or item.name or ("Item #" .. tostring(id)),
            name = item.name or ("Item #" .. tostring(id)),
            icon = item.icon or C.FALLBACK_ICON,
          }
        end
      end
    end
  end
  table.sort(out, function(a, b)
    local al = (a.link:match("|h%[(.-)%]|h") or a.name):lower()
    local bl = (b.link:match("|h%[(.-)%]|h") or b.name):lower()
    if al ~= bl then return al < bl end
    return a.itemID < b.itemID
  end)
  return out
end

local function ClickGraceOn()
  return not settings or settings.clickGrace ~= false
end

local function IsInClickGrace(roll)
  if not ClickGraceOn() or not roll or roll.preview then return false end
  return type(roll.spawnClock) == "number" and (Clock() - roll.spawnClock) < C.CLICK_GRACE_SEC
end

local function ButtonSize()
  local s = settings and tonumber(settings.buttonSize) or 48
  if not s or s ~= s then s = 48 end
  return math.max(MIN_BTN_SIZE, math.min(MAX_BTN_SIZE, math.floor(s + 0.5)))
end

local function MaxVisible()
  local n = settings and tonumber(settings.maxVisible) or 3
  if not n or n ~= n then n = 3 end
  return math.max(MIN_VISIBLE, math.min(MAX_VISIBLE, math.floor(n + 0.5)))
end

local function GrowDirection()
  return (settings and settings.growDirection == "down") and "down" or "up"
end

local function MaxBoundKeyWidth(keyFont)
  if settings and settings.keybinds == false then return 0 end
  if not LootRoll.GetBind then return 0 end
  local best = 0
  for _, kind in ipairs({ "need", "greed", "pass" }) do
    local _, pretty = LootRoll.GetBind(kind)
    if type(pretty) == "string" and pretty ~= "" then
      local est = math.min(56, math.max(22, math.ceil(#pretty * (keyFont * 0.60)) + 10))
      if est > best then best = est end
    end
  end
  return best
end

CardMetrics = function()
  local s = ButtonSize()
  local hc = IsHighContrast()
  local leftCount = 2

  if not hc then
    local t = (s - MIN_BTN_SIZE) / (MAX_BTN_SIZE - MIN_BTN_SIZE)
    local pad = math.floor(11 + t * 4 + 0.5)
    local queueH = math.floor(24 + t * 6 + 0.5)
    local iconSize = math.floor(38 + t * 18 + 0.5)
    local nameFont = math.floor(12 + t * 4 + 0.5)
    local subFont = math.floor(10 + t * 3 + 0.5)
    local timerFont = math.floor(12 + t * 4 + 0.5)
    local queueFont = math.floor(10 + t * 2 + 0.5)
    local btnFont = math.floor(11 + t * 3 + 0.5)
    local keyFont = math.floor(9 + t * 2 + 0.5)
    local keyH = math.max(14, keyFont + 5)
    local voteH = math.floor(18 + t * 4 + 0.5)
    local voteFont = math.floor(9 + t * 2 + 0.5)
    local nameMaxLines = 2
    local nameH = nameFont * nameMaxLines + 4
    local subH = subFont + 4
    local headerH = math.max(iconSize + 2, math.max(nameH, timerFont + 6) + subH + 4)
    local barH = math.floor(6 + t * 3 + 0.5)
    local btnH = math.floor(30 + t * 22 + 0.5)
    local btnIcon = math.min(btnH - 10, math.floor(16 + t * 12 + 0.5))
    local minLabelW = math.max(36, math.ceil(btnFont * 3.1))
    local keyReserve = MaxBoundKeyWidth(keyFont)
    local keyMinBtnW = keyReserve > 0 and (8 + btnIcon + 5 + minLabelW + 5 + keyReserve + 5) or 0
    local btnW = math.max(math.floor(94 + t * 30 + 0.5), keyMinBtnW)
    local passW = math.max(math.floor(86 + t * 24 + 0.5), keyMinBtnW)
    local btnGap = math.floor(24 + t * 12 + 0.5)
    local ngGap = btnGap
    local passGap = btnGap
    local rowW = leftCount * btnW + leftCount * btnGap + passW
    local minCardW = math.floor(372 + t * 72 + 0.5)
    local cardW = math.max(minCardW, pad * 2 + rowW)
    local cardH = pad + queueH + 5 + headerH + 8 + barH + 7 + voteH + 6 + btnH + pad
    local contrastW = math.floor(78 + t * 14 + 0.5)
    local contrastH = math.max(18, queueH - 6)
    local autoW = math.floor(54 + t * 12 + 0.5)
    return {
      hc = false, s = s, pad = pad, ngGap = ngGap, passGap = passGap,
      btnW = btnW, passW = passW, btnH = btnH, btnIcon = btnIcon, iconSize = iconSize,
      minLabelW = minLabelW,
      queueH = queueH, headerH = headerH, barH = barH,
      voteH = voteH, voteFont = voteFont,
      nameH = nameH, subH = subH, nameMaxLines = nameMaxLines,
      cardW = cardW, cardH = cardH,
      contrastW = contrastW, contrastH = contrastH,
      autoW = autoW, autoH = contrastH,
      queueFont = queueFont, nameFont = nameFont, subFont = subFont,
      timerFont = timerFont, btnFont = btnFont, keyFont = keyFont, keyH = keyH,
    }
  end

  -- High-Contrast Accessibility layout: full 24-96px scaling, bold vertical buttons, zero overlap.
  local pad = math.max(6, math.floor(4 + s * 0.12))
  local btnGap = math.max(18, math.floor(10 + s * 0.24))
  local ngGap = btnGap
  local passGap = btnGap
  local btnW = math.floor(48 + s * 0.84)
  local passW = btnW
  local btnIcon = math.max(14, math.floor(s * 0.58))
  local btnFont = math.max(10, math.floor(7 + s * 0.11))
  local keyFont = math.max(9, math.floor(6 + s * 0.09))
  local keyH = math.max(14, keyFont + 4)
  local voteH = math.max(18, math.floor(15 + s * 0.08))
  local voteFont = math.max(9, math.floor(7 + s * 0.07))
  local labelH = btnFont + 4
  local btnH = math.max(44, 5 + keyH + btnIcon + 4 + labelH + 4)
  local iconSize = math.max(24, math.floor(s * 0.72))
  local queueH = math.max(24, math.floor(16 + s * 0.16))
  local nameFont = math.max(11, math.floor(8 + s * 0.13))
  local subFont = math.max(9, math.floor(7 + s * 0.10))
  local timerFont = math.max(12, math.floor(8 + s * 0.15))
  local queueFont = math.max(10, math.floor(8 + s * 0.08))
  local nameMaxLines = s <= 32 and 1 or 2
  local nameH = nameFont * nameMaxLines + 4
  local subH = subFont + 4
  local headerH = math.max(iconSize, math.max(nameH, timerFont + 6) + subH + 4)
  local barH = math.max(6, math.floor(4 + s * 0.09))
  local rowW = leftCount * btnW + leftCount * btnGap + passW
  local minCardW = 344
  local cardW = math.max(minCardW, pad * 2 + rowW)
  local cardH = pad + queueH + 3 + headerH + 6 + barH + 5 + voteH + 5 + btnH + pad
  local contrastW = math.max(68, math.floor(62 + s * 0.22))
  local contrastH = math.max(18, queueH - 6)
  local autoW = math.max(50, math.floor(46 + s * 0.16))
  return {
    hc = true, s = s, pad = pad, ngGap = ngGap, passGap = passGap,
    btnW = btnW, passW = passW, btnH = btnH, btnIcon = btnIcon, iconSize = iconSize,
    minLabelW = 32,
    queueH = queueH, headerH = headerH, barH = barH,
    voteH = voteH, voteFont = voteFont,
    nameH = nameH, subH = subH, nameMaxLines = nameMaxLines,
    cardW = cardW, cardH = cardH,
    contrastW = contrastW, contrastH = contrastH,
    autoW = autoW, autoH = contrastH,
    queueFont = queueFont, nameFont = nameFont, subFont = subFont,
    timerFont = timerFont, btnFont = btnFont, keyFont = keyFont, keyH = keyH,
  }
end

function CardUI.ApplyFont(fs, size, outline)
  if not fs or not fs.SetFont then return end
  local font = (type(STANDARD_TEXT_FONT) == "string" and STANDARD_TEXT_FONT) or "Fonts\\FRIZQT__.TTF"
  pcall(fs.SetFont, fs, font, size, outline and "OUTLINE" or "")
end

function CardUI.SetSolid(tex, r, g, b, a)
  if not tex then return end
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  elseif tex.SetVertexColor then
    tex:SetVertexColor(r, g, b, a or 1)
  end
end

function CardUI.ApplyActionIcon(tex, style)
  if not (tex and style) then return end
  if style.atlas and type(tex.SetAtlas) == "function" then
    local ok = pcall(tex.SetAtlas, tex, style.atlas, false)
    if ok then
      if tex.GetAtlas then
        local got = Read(tex.GetAtlas, tex)
        if got ~= nil and got ~= "" then return end
      else
        return
      end
    end
  end
  tex:SetTexture(style.icon)
end

function CardUI.MakeBorder(frame, thickness)
  local edges = {}
  for _, side in ipairs({ "top", "bottom", "left", "right" }) do
    local t = frame:CreateTexture(nil, "BORDER")
    CardUI.SetSolid(t, 1, 1, 1, 1)
    edges[side] = t
  end
  edges.top:SetPoint("TOPLEFT", 0, 0); edges.top:SetPoint("TOPRIGHT", 0, 0); edges.top:SetHeight(thickness)
  edges.bottom:SetPoint("BOTTOMLEFT", 0, 0); edges.bottom:SetPoint("BOTTOMRIGHT", 0, 0); edges.bottom:SetHeight(thickness)
  edges.left:SetPoint("TOPLEFT", 0, 0); edges.left:SetPoint("BOTTOMLEFT", 0, 0); edges.left:SetWidth(thickness)
  edges.right:SetPoint("TOPRIGHT", 0, 0); edges.right:SetPoint("BOTTOMRIGHT", 0, 0); edges.right:SetWidth(thickness)
  local function setColor(r, g, b, a)
    for _, t in pairs(edges) do CardUI.SetSolid(t, r, g, b, a or 1) end
  end
  local function setShown(shown)
    for _, t in pairs(edges) do t:SetShown(shown) end
  end
  return setColor, setShown
end

local function CurrentQueue()
  if #Prev.previewRolls > 0 then return Prev.previewRolls, true end
  return activeRolls, false
end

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
  return C.BINDING_CMDS[kind]
end

function LootRoll.GetBind(kind)
  local cmd = C.BINDING_CMDS[kind]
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
  local cmd = C.BINDING_CMDS[kind]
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
  local oldK1, oldK2
  if type(GetBindingKey) == "function" then
    local ok, k1, k2 = pcall(GetBindingKey, cmd)
    if ok then
      oldK1 = (type(k1) == "string" and k1 ~= "") and k1 or nil
      oldK2 = (type(k2) == "string" and k2 ~= "") and k2 or nil
      if oldK1 then pcall(SetBinding, oldK1) end
      if oldK2 then pcall(SetBinding, oldK2) end
    end
  end
  local okSet, bound = pcall(SetBinding, combo, cmd)
  if not okSet or bound == false then
    if oldK1 then pcall(SetBinding, oldK1, cmd) end
    if oldK2 then pcall(SetBinding, oldK2, cmd) end
    return false
  end
  SaveCurrentBindings()
  if type(prevAction) == "string" and prevAction ~= "" and prevAction ~= cmd then
    Helper.Print(("Bound %s to Loot roll: %s (replaced %s).")
      :format(FormatKey(combo) or combo, C.BINDING_TITLES[kind] or kind, prevAction))
  end
  LayoutCards()
  CoalesceSettingsRefresh()
  return true
end

function LootRoll.ClearBind(kind)
  local cmd = C.BINDING_CMDS[kind]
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

function Prev.DismissPreview(rollID)
  for i = #Prev.previewRolls, 1, -1 do
    if Prev.previewRolls[i].rollID == rollID then
      table.remove(Prev.previewRolls, i)
      break
    end
  end
  LayoutCards()
  if SyncPreviewBar then SyncPreviewBar() end
end

function CardUI.ShowCardTooltip(owner, roll)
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

function CardUI.PaintActionButton(btn, hovered)
  local style = btn.style
  local hc = IsHighContrast()
  local W = Helper.Widgets
  local bgColor, borderColor, textColor
  if hc then
    bgColor = hovered and style.bgHover or style.bg
    borderColor = style.border
    textColor = style.text
  else
    bgColor = hovered and style.modBgHover or style.modBg
    borderColor = style.modBorder
    textColor = style.modText
  end
  if not hc and btn.modBg and W and W.SetColor then
    btn.modBg:Show()
    btn.modBorder:Show()
    btn.bg:Hide()
    btn.setBorderShown(false)
    W.SetColor(btn.modBg, bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
    W.SetColor(btn.modBorder, borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1)
  else
    if btn.modBg then btn.modBg:Hide() end
    if btn.modBorder then btn.modBorder:Hide() end
    btn.bg:Show()
    btn.setBorderShown(true)
    CardUI.SetSolid(btn.bg, bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
    btn.setBorder(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1)
  end
  btn.label:SetTextColor(textColor[1], textColor[2], textColor[3], textColor[4] or 1)
end

function CardUI.SyncButtonAlpha(btn, roll)
  if IsInClickGrace(roll) then
    btn:SetAlpha(0.55)
  else
    btn:SetAlpha(1)
  end
end

function CardUI.FormatVoterListInline(list)
  local parts = {}
  for i = 1, #list do
    local v = list[i]
    local colored = VoteUI.ColorVoterName(v, v.name)
    if type(v.roll) == "number" and v.roll > 0 then
      parts[i] = ("%s (%d)"):format(colored, v.roll)
    else
      parts[i] = colored
    end
  end
  return table.concat(parts, ", ")
end

ShowLiveVotesTooltip = function(owner, roll)
  if not (GameTooltip and owner and roll) then return end
  GameTooltip:SetOwner(owner, "ANCHOR_TOP")
  local r, g, b = QualityColor(roll.quality)
  GameTooltip:SetText(roll.name or "Party rolls", r, g, b)
  local counts = VoteUI.CollectRollVotes(roll)
  if counts.total == 0 then
    GameTooltip:AddLine("No teammates have rolled yet.", 0.66, 0.72, 0.80, true)
  else
    local groups = {
      { key = "need", label = "Need", col = { 1.00, 0.56, 0.24 } },
      { key = "greed", label = "Greed", col = { 0.98, 0.82, 0.34 } },
      { key = "disenchant", label = "Disenchant", col = { 0.78, 0.56, 1.00 } },
      { key = "pass", label = "Pass", col = { 0.70, 0.74, 0.80 } },
    }
    for i = 1, #groups do
      local grp = groups[i]
      local list = counts[grp.key]
      if list and #list > 0 then
        GameTooltip:AddLine(("%s (%d): %s"):format(grp.label, #list, CardUI.FormatVoterListInline(list)),
          grp.col[1], grp.col[2], grp.col[3], true)
      end
    end
  end
  if not roll.preview and type(GetNumGroupMembers) == "function" then
    local groupSize = tonumber(Read(GetNumGroupMembers)) or 0
    if groupSize > 1 then
      local waitingOthers = math.max(0, groupSize - 1 - counts.total)
      if waitingOthers == 0 then
        GameTooltip:AddLine("Waiting on: You only (all teammates rolled)", 0.42, 0.88, 0.68, true)
      else
        GameTooltip:AddLine(("Waiting on: You + %d more"):format(waitingOthers), 0.64, 0.70, 0.78, true)
      end
    end
  end
  GameTooltip:Show()
end

function CardUI.PaintVotePill(pill, kind, list, pillW, hc)
  if not pill then return end
  local count = type(list) == "table" and #list or 0
  local style = count > 0 and VoteUI.VOTE_STYLES[kind] or VoteUI.VOTE_STYLES.empty
  local W = Helper.Widgets
  local bgColor = hc and style.bg or style.modBg
  local borderColor = hc and style.border or style.modBorder
  local textColor = hc and style.text or style.modText
  if not hc and pill.modBg and W and W.SetColor then
    pill.modBg:Show()
    pill.modBorder:Show()
    pill.bg:Hide()
    pill.setBorderShown(false)
    W.SetColor(pill.modBg, bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
    W.SetColor(pill.modBorder, borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1)
  else
    if pill.modBg then pill.modBg:Hide() end
    if pill.modBorder then pill.modBorder:Hide() end
    pill.bg:Show()
    pill.setBorderShown(true)
    CardUI.SetSolid(pill.bg, bgColor[1], bgColor[2], bgColor[3], bgColor[4] or 1)
    pill.setBorder(borderColor[1], borderColor[2], borderColor[3], borderColor[4] or 1)
  end
  pill.text:SetTextColor(textColor[1], textColor[2], textColor[3], textColor[4] or 1)
  pill.text:SetText(VoteUI.FormatVotePillText(kind, list, pillW))
end

function CardUI.BuildVotePill(card, kind)
  local W = Helper.Widgets
  local pill = CreateFrame("Frame", nil, card)
  pill.kind = kind
  pill.bg = pill:CreateTexture(nil, "BACKGROUND")
  pill.bg:SetAllPoints()
  CardUI.SetSolid(pill.bg, unpack(VoteUI.VOTE_STYLES.empty.bg))
  pill.setBorder, pill.setBorderShown = CardUI.MakeBorder(pill, 1)
  pill.setBorder(unpack(VoteUI.VOTE_STYLES.empty.border))

  if W and W.Surface then
    pill.modBg, pill.modBorder = W.Surface(pill, "pill", VoteUI.VOTE_STYLES.empty.modBg, VoteUI.VOTE_STYLES.empty.modBorder)
    pill.modBg:Hide()
    pill.modBorder:Hide()
  end

  pill.text = pill:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pill.text:SetPoint("TOPLEFT", 5, 0)
  pill.text:SetPoint("BOTTOMRIGHT", -5, 0)
  pill.text:SetJustifyH("CENTER")
  pill.text:SetJustifyV("MIDDLE")
  if pill.text.SetWordWrap then pill.text:SetWordWrap(false) end
  pill.text:SetText("0")

  pill:EnableMouse(true)
  pill:SetScript("OnEnter", function(self)
    ShowLiveVotesTooltip(self, card.roll)
  end)
  pill:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
      GameTooltip:Hide()
    end
  end)
  return pill
end

ShowActionButtonTooltip = function(btn, card, kind)
  if not (GameTooltip and btn and card) then return end
  local style = btn.style
  GameTooltip:SetOwner(btn, "ANCHOR_TOP")
  local title = style.label
  if card.queueIndex == 1 and settings and settings.keybinds ~= false then
    local _, pretty = LootRoll.GetBind(kind)
    if pretty then title = title .. "  [" .. pretty .. "]" end
  end
  GameTooltip:SetText(title, style.border[1], style.border[2], style.border[3])
  if card.roll and card.roll.preview then
    GameTooltip:AddLine("Preview only — dismisses this sample card.", 0.82, 0.86, 0.90, true)
  elseif card.roll and IsInClickGrace(card.roll) then
    GameTooltip:AddLine("Accidental-click guard active briefly...", 1, 0.84, 0.32, true)
  elseif kind == "pass" then
    GameTooltip:AddLine("Pass on this item.", 0.85, 0.88, 0.92, true)
  elseif card.roll and card.roll.bop then
    if AutoConfirmOn() then
      GameTooltip:AddLine("Bind on Pickup — auto-confirmed immediately.", 0.36, 0.94, 0.68, true)
    else
      GameTooltip:AddLine("Bind on Pickup — Blizzard's confirmation popup will appear.", 1, 0.82, 0.25, true)
    end
  end
  if card.roll then
    local counts = VoteUI.CollectRollVotes(card.roll)
    local list = counts[kind]
    if list and #list > 0 then
      local col = (kind == "need" and { 1.00, 0.56, 0.24 })
        or (kind == "greed" and { 0.98, 0.82, 0.34 })
        or { 0.70, 0.74, 0.80 }
      GameTooltip:AddLine(("%s (%d): %s"):format(style.label, #list, CardUI.FormatVoterListInline(list)),
        col[1], col[2], col[3], true)
    end
  end
  GameTooltip:Show()
end

function CardUI.BuildActionButton(card, kind)
  local style = C.BUTTON_STYLES[kind]
  local W = Helper.Widgets
  local btn = CreateFrame("Button", nil, card)
  btn.kind = kind
  btn.style = style
  btn.bg = btn:CreateTexture(nil, "BACKGROUND")
  btn.bg:SetAllPoints()
  CardUI.SetSolid(btn.bg, unpack(style.bg))
  btn.setBorder, btn.setBorderShown = CardUI.MakeBorder(btn, 2)
  btn.setBorder(unpack(style.border))

  if W and W.Surface then
    btn.modBg, btn.modBorder = W.Surface(btn, "md", style.modBg, style.modBorder)
    btn.modBg:Hide()
    btn.modBorder:Hide()
  end

  btn.icon = btn:CreateTexture(nil, "ARTWORK")
  CardUI.ApplyActionIcon(btn.icon, style)
  btn.icon:SetPoint("TOP", 0, -5)

  btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  btn.label:SetPoint("BOTTOM", 0, 4)
  btn.label:SetText(style.label)
  btn.label:SetTextColor(unpack(style.text))

  btn.keyBg = btn:CreateTexture(nil, "ARTWORK", nil, 2)
  CardUI.SetSolid(btn.keyBg, 0.03, 0.04, 0.06, 0.88)
  btn.keyBg:SetPoint("TOPRIGHT", -3, -3)
  btn.keyBg:SetSize(24, 15)
  btn.keyBg:Hide()

  btn.keyText = btn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  btn.keyText:SetPoint("LEFT", btn.keyBg, "LEFT", 2, 0)
  btn.keyText:SetPoint("RIGHT", btn.keyBg, "RIGHT", -2, 0)
  btn.keyText:SetHeight(15)
  btn.keyText:SetJustifyH("CENTER")
  if btn.keyText.SetWordWrap then btn.keyText:SetWordWrap(false) end
  btn.keyText:SetTextColor(1.0, 0.92, 0.42)
  btn.keyText:Hide()

  btn:SetScript("OnEnter", function(self)
    CardUI.PaintActionButton(self, true)
    ShowActionButtonTooltip(self, card, kind)
  end)
  btn:SetScript("OnLeave", function(self)
    CardUI.PaintActionButton(self, false)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
      GameTooltip:Hide()
    end
  end)
  btn:SetScript("OnClick", function()
    if not card.roll then return end
    local roll = card.roll
    if IsInClickGrace(roll) then return end
    if roll.preview then
      Prev.DismissPreview(roll.rollID)
      return
    end
    if kind == "pass" then
      roll.confirming = nil
      roll.awaitingConfirm = nil
      roll.confirmPopupSeen = nil
      HideConfirmPopups(roll.rollID)
    end
    roll.pendingChoice = kind
    if type(RollOnLoot) == "function" then
      pcall(RollOnLoot, roll.rollID, style.rollType)
    end
  end)
  return btn
end

-- ReadyToWork never disables or blocks manual Need/Greed/Pass rolls; WoW itself owns roll eligibility.
function CardUI.ResetActionButton(btn, roll)
  btn.disabled = false
  btn.disabledReason = nil
  if btn.SetEnabled then pcall(btn.SetEnabled, btn, true) end
  if btn.icon.SetDesaturated then pcall(btn.icon.SetDesaturated, btn.icon, false) end
  CardUI.PaintActionButton(btn, false)
  CardUI.SyncButtonAlpha(btn, roll)
end

local function EnsureAnchor()
  if anchor then return anchor end
  anchor = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollAnchor", UIParent)
  anchor:SetFrameStrata("HIGH")
  local m = CardMetrics(false)
  anchor:SetSize(m.cardW, m.cardH)
  anchor:Hide()
  if Helper.MakeMovable then
    Helper.MakeMovable(anchor, "lootRoll", false, "CENTER", "CENTER", 0, -170)
  else
    anchor:SetPoint("CENTER", UIParent, "CENTER", 0, -170)
  end
  if anchor.EnableMouse then anchor:EnableMouse(false) end
  if anchor.EnableMouseWheel then anchor:EnableMouseWheel(false) end

  overflowBanner = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollOverflow", anchor)
  if overflowBanner.EnableMouse then overflowBanner:EnableMouse(false) end
  overflowBanner:SetHeight(24)
  local W = Helper.Widgets
  if W and W.Surface then
    overflowBanner.modBg, overflowBanner.modBorder = W.Surface(overflowBanner, "md", W.colors.window, W.colors.accentBorder)
  end
  overflowBanner.bg = overflowBanner:CreateTexture(nil, "BACKGROUND")
  overflowBanner.bg:SetAllPoints()
  CardUI.SetSolid(overflowBanner.bg, 0.06, 0.08, 0.11, 0.96)
  overflowBanner.setBorder, overflowBanner.setBorderShown = CardUI.MakeBorder(overflowBanner, 2)
  overflowBanner.setBorder(0.22, 0.84, 0.62, 0.95)
  overflowBanner.text = overflowBanner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  overflowBanner.text:SetPoint("CENTER")
  CardUI.ApplyFont(overflowBanner.text, 12, false)
  overflowBanner.text:SetTextColor(1.0, 0.88, 0.34)
  overflowBanner:Hide()

  return anchor
end

function CardUI.ForwardDragStart(card)
  if not anchor then return end
  if Helper.Frames and Helper.Frames.CanChange and not Helper.Frames.CanChange("lootRoll") then return end
  if Blizz.IsProtectedInCombat(anchor) then return end
  anchor.moving = true
  anchor.dragCard = card
  anchor:StartMoving()
end

function CardUI.ForwardDragStop(savePos, card)
  if not anchor or not anchor.moving then return end
  if card ~= nil and anchor.dragCard ~= nil and anchor.dragCard ~= card then return end
  anchor.moving = nil
  anchor.dragCard = nil
  if not Blizz.IsProtectedInCombat(anchor) then
    anchor:StopMovingOrSizing()
  end
  if savePos ~= false and Helper.Frames and Helper.Frames.Save and anchor.GetPoint then
    local point, _, relPoint, x, y = anchor:GetPoint(1)
    if point then Helper.Frames.Save("lootRoll", point, relPoint, x, y) end
  end
end

function CardUI.SetCardMouse(card, enabled)
  if not card then return end
  if card.EnableMouse then card:EnableMouse(enabled) end
  if card.autoBtn and card.autoBtn.EnableMouse then card.autoBtn:EnableMouse(enabled) end
  if card.contrastBtn and card.contrastBtn.EnableMouse then card.contrastBtn:EnableMouse(enabled) end
  if card.iconBtn and card.iconBtn.EnableMouse then card.iconBtn:EnableMouse(enabled) end
  if card.needBtn and card.needBtn.EnableMouse then card.needBtn:EnableMouse(enabled) end
  if card.greedBtn and card.greedBtn.EnableMouse then card.greedBtn:EnableMouse(enabled) end
  if card.passBtn and card.passBtn.EnableMouse then card.passBtn:EnableMouse(enabled) end
  if card.needVote and card.needVote.EnableMouse then card.needVote:EnableMouse(enabled) end
  if card.greedVote and card.greedVote.EnableMouse then card.greedVote:EnableMouse(enabled) end
  if card.passVote and card.passVote.EnableMouse then card.passVote:EnableMouse(enabled) end
end

function CardUI.PaintAutoButton(abtn, rule, hc)
  if not abtn then return end
  local W = Helper.Widgets
  local label = rule == "greed" and "Auto:G" or (rule == "pass" and "Auto:P" or "Auto")
  abtn.label:SetText(label)
  if abtn.bg and W and W.SetColor and abtn.border then
    if rule == "greed" then
      W.SetColor(abtn.bg, 0.28, 0.21, 0.06, 0.94)
      W.SetColor(abtn.border, 0.98, 0.78, 0.24, hc and 1.0 or 0.78)
      abtn.label:SetTextColor(1.0, 0.94, 0.72, 1)
    elseif rule == "pass" then
      W.SetColor(abtn.bg, 0.26, 0.09, 0.11, 0.94)
      W.SetColor(abtn.border, 0.96, 0.36, 0.40, hc and 1.0 or 0.72)
      abtn.label:SetTextColor(1.0, 0.84, 0.84, 1)
    elseif hc then
      W.SetColor(abtn.bg, 0.10, 0.13, 0.18, 0.94)
      W.SetColor(abtn.border, 0.76, 0.82, 0.90, 0.85)
      abtn.label:SetTextColor(0.92, 0.96, 1.0, 1)
    else
      W.SetColor(abtn.bg, W.colors.surface)
      W.SetColor(abtn.border, W.colors.borderStrong)
      abtn.label:SetTextColor(unpack(W.colors.label))
    end
  elseif abtn.bg then
    if rule == "greed" then
      CardUI.SetSolid(abtn.bg, 0.28, 0.21, 0.06, 0.94)
      if abtn.setBorder then abtn.setBorder(0.98, 0.78, 0.24, 0.9) end
      abtn.label:SetTextColor(1.0, 0.94, 0.72, 1)
    elseif rule == "pass" then
      CardUI.SetSolid(abtn.bg, 0.26, 0.09, 0.11, 0.94)
      if abtn.setBorder then abtn.setBorder(0.96, 0.36, 0.40, 0.9) end
      abtn.label:SetTextColor(1.0, 0.84, 0.84, 1)
    else
      CardUI.SetSolid(abtn.bg, 0.12, 0.14, 0.17, 0.95)
      if abtn.setBorder then abtn.setBorder(1, 1, 1, 0.22) end
      abtn.label:SetTextColor(0.86, 0.90, 0.96, 1)
    end
  end
end

function CardUI.GetCard(index)
  if cardPool[index] then return cardPool[index] end
  EnsureAnchor()
  local W = Helper.Widgets
  local card = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollCard" .. index, anchor)
  card:EnableMouse(true)
  card:RegisterForDrag("LeftButton")
  card:SetScript("OnDragStart", function(self) CardUI.ForwardDragStart(self) end)
  card:SetScript("OnDragStop", function(self) CardUI.ForwardDragStop(true, self) end)
  card:SetScript("OnHide", function(self) CardUI.ForwardDragStop(false, self) end)
  if card.EnableMouseWheel then card:EnableMouseWheel(true) end
  card:SetScript("OnMouseWheel", function(_, delta)
    if type(IsAltKeyDown) == "function" and IsAltKeyDown() and Helper.Frames and Helper.Frames.SetScale then
      if not Helper.Frames.CanChange or Helper.Frames.CanChange("lootRoll") then
        Helper.Frames.SetScale("lootRoll", Helper.Frames.Scale("lootRoll") + delta * 0.05)
      end
    end
  end)

  if W and W.Shadow then
    W.Shadow(card, 14, 0.55)
  end

  if W and W.Surface then
    card.modBg, card.modBorder = W.Surface(card, "lg", W.colors.window, W.colors.borderStrong, "BACKGROUND", -1)
    if W.TopSheen then card.sheen = W.TopSheen(card, 0.03) end
  end

  card.bg = card:CreateTexture(nil, "BACKGROUND")
  card.bg:SetAllPoints()
  CardUI.SetSolid(card.bg, 0.03, 0.035, 0.045, 0.98)
  card.setBorder, card.setBorderShown = CardUI.MakeBorder(card, 3)

  card.accentStripe = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.accentStripe, 0.24, 0.66, 1.00, 0.95)

  card.queueBg = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.queueBg, 0.08, 0.09, 0.11, 0.96)
  card.queueLine = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.queueLine, 1, 1, 1, 0.08)

  card.queueBadge = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.queueBadge:SetJustifyH("LEFT")

  card.queuePos = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.queuePos:SetJustifyH("RIGHT")

  -- In-window Accessibility High-Contrast toggle button right inside the roll card header.
  local cbtn = CreateFrame("Button", nil, card)
  if W and W.Surface then
    cbtn.bg, cbtn.border = W.Surface(cbtn, "pill", W.colors.surface, W.colors.border)
    W.Highlight(cbtn, "pill")
  else
    cbtn.bg = cbtn:CreateTexture(nil, "BACKGROUND")
    cbtn.bg:SetAllPoints()
    CardUI.SetSolid(cbtn.bg, 0.12, 0.14, 0.17, 0.95)
    cbtn.setBorder = CardUI.MakeBorder(cbtn, 1)
    cbtn.setBorder(1, 1, 1, 0.18)
  end
  cbtn.label = cbtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  cbtn.label:SetPoint("CENTER")
  cbtn.label:SetJustifyH("CENTER")
  cbtn:SetScript("OnClick", function()
    SetPref("highContrast", not IsHighContrast(), "High-contrast mode")
    if SyncPreviewBar then SyncPreviewBar() end
  end)
  cbtn:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    if IsHighContrast() then
      GameTooltip:SetText("Switch to Modern style", 1, 1, 1)
      GameTooltip:AddLine("Returns the loot roll cards to the clean Modern Obsidian look.", 0.85, 0.88, 0.92, true)
    else
      GameTooltip:SetText("High-Contrast mode (Accessibility)", 1, 1, 1)
      GameTooltip:AddLine("Switches to oversized high-contrast accessibility styling with bold borders.", 0.85, 0.88, 0.92, true)
    end
    GameTooltip:Show()
  end)
  cbtn:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  card.contrastBtn = cbtn

  -- In-window modifier-guarded Auto-Greed / Auto-Pass rule button (Shift-click = Greed, Alt-click = Pass).
  local abtn = CreateFrame("Button", nil, card)
  if W and W.Surface then
    abtn.bg, abtn.border = W.Surface(abtn, "pill", W.colors.surface, W.colors.border)
    W.Highlight(abtn, "pill")
  else
    abtn.bg = abtn:CreateTexture(nil, "BACKGROUND")
    abtn.bg:SetAllPoints()
    CardUI.SetSolid(abtn.bg, 0.12, 0.14, 0.17, 0.95)
    abtn.setBorder = CardUI.MakeBorder(abtn, 1)
    abtn.setBorder(1, 1, 1, 0.18)
  end
  abtn.label = abtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  abtn.label:SetPoint("CENTER")
  abtn.label:SetJustifyH("CENTER")
  abtn:SetScript("OnClick", function()
    local roll = card.roll
    if not roll then return end
    local shift = type(IsShiftKeyDown) == "function" and Read(IsShiftKeyDown) == true
    local alt = type(IsAltKeyDown) == "function" and Read(IsAltKeyDown) == true
    if (shift and alt) or (not shift and not alt) then
      Helper.Print("Hold Shift-click on Auto for Always Greed, or Alt-click for Always Pass.")
      return
    end
    local want = shift and "greed" or "pass"
    if roll.preview then
      if roll.previewRule == want then roll.previewRule = nil else roll.previewRule = want end
      LayoutCards()
      Helper.Print("Preview: Shift-click Auto toggles Always Greed; Alt-click toggles Always Pass.")
      return
    end
    local id = roll.itemID or ItemIDOf(roll.link)
    if not id then
      Helper.Print("Could not determine item ID for this drop.")
      return
    end
    local currentRule = LootRoll.GetAutoRule(id)
    local itemLabel = roll.link or roll.name or ("Item #" .. tostring(id))
    if currentRule == want then
      local remove = function() LootRoll.SetAutoRule(id, nil) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("lootRoll", "Remove auto-roll rule", remove)
      else
        remove()
      end
      Helper.Print(("Removed auto-roll rule for %s."):format(itemLabel))
      return
    end
    local save = function() LootRoll.SetAutoRule(id, want, itemLabel) end
    if Helper.Store and type(Helper.Store.Edit) == "function" then
      Helper.Store.Edit("lootRoll", want == "greed" and "Always Greed item" or "Always Pass item", save)
    else
      save()
    end
    Helper.Print(("Always %s saved for %s."):format(want == "greed" and "Greed" or "Pass", itemLabel))
    if want == "greed" then
      if roll.canGreed == true then
        roll.pendingChoice = "greed"
        if type(RollOnLoot) == "function" then pcall(RollOnLoot, roll.rollID, 2) end
      else
        Helper.Print("Rule saved; Greed is unavailable on this drop.")
      end
    else
      roll.confirming = nil
      roll.awaitingConfirm = nil
      roll.confirmPopupSeen = nil
      HideConfirmPopups(roll.rollID)
      roll.pendingChoice = "pass"
      if type(RollOnLoot) == "function" then pcall(RollOnLoot, roll.rollID, 0) end
    end
  end)
  abtn:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    local roll = card.roll
    local rule = roll and (roll.preview and roll.previewRule or (roll.itemID and LootRoll.GetAutoRule(roll.itemID))) or nil
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Auto-roll rule", 1, 1, 1)
    if rule == "greed" then
      GameTooltip:AddLine("Current rule: Always Greed", 1.0, 0.84, 0.28, true)
    elseif rule == "pass" then
      GameTooltip:AddLine("Current rule: Always Pass", 0.98, 0.44, 0.46, true)
    end
    GameTooltip:AddLine("Shift-click: Toggle Always Greed (and roll Greed now)", 0.92, 0.95, 0.98, true)
    GameTooltip:AddLine("Alt-click: Toggle Always Pass (and roll Pass now)", 0.92, 0.95, 0.98, true)
    GameTooltip:AddLine("Plain click does nothing (prevents accidental rules).", 0.66, 0.72, 0.80, true)
    GameTooltip:Show()
  end)
  abtn:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  card.autoBtn = abtn

  card.iconBtn = CreateFrame("Button", nil, card)
  card.iconBtn.setBorder, card.iconBtn.setBorderShown = CardUI.MakeBorder(card.iconBtn, 2)
  card.iconBtn.tex = card.iconBtn:CreateTexture(nil, "ARTWORK")
  card.iconBtn.tex:SetPoint("TOPLEFT", 2, -2)
  card.iconBtn.tex:SetPoint("BOTTOMRIGHT", -2, 2)
  card.iconBtn.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)

  card.countText = card.iconBtn:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
  card.countText:SetPoint("BOTTOMRIGHT", -3, 3)
  CardUI.ApplyFont(card.countText, 14, true)

  card.bopBg = card.iconBtn:CreateTexture(nil, "ARTWORK", nil, 2)
  CardUI.SetSolid(card.bopBg, 0.04, 0.04, 0.06, 0.90)
  card.bopBg:SetPoint("TOPLEFT", 2, -2)
  card.bopBg:SetSize(24, 13)
  card.bopBg:Hide()

  card.bopBadge = card.iconBtn:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  card.bopBadge:SetPoint("CENTER", card.bopBg, "CENTER", 0, 0)
  CardUI.ApplyFont(card.bopBadge, 9, true)
  card.bopBadge:SetText("BoP")
  card.bopBadge:SetTextColor(1.0, 0.58, 0.24)
  card.bopBadge:Hide()

  card.iconBtn:SetScript("OnEnter", function(self) CardUI.ShowCardTooltip(self, card.roll) end)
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
  card.subText:SetJustifyV("BOTTOM")
  card.subText:SetTextColor(0.68, 0.72, 0.80)

  card.barBg = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.barBg, 0.07, 0.08, 0.10, 0.95)

  card.bar = CreateFrame("StatusBar", nil, card)
  card.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
  card.bar:SetStatusBarColor(0.20, 0.84, 0.58)
  card.bar:SetMinMaxValues(0, 60000)
  card.bar:SetValue(60000)

  card.needVote = CardUI.BuildVotePill(card, "need")
  card.greedVote = CardUI.BuildVotePill(card, "greed")
  card.passVote = CardUI.BuildVotePill(card, "pass")

  card.needBtn = CardUI.BuildActionButton(card, "need")
  card.greedBtn = CardUI.BuildActionButton(card, "greed")
  card.passBtn = CardUI.BuildActionButton(card, "pass")

  card.needGreedDivider = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.needGreedDivider, 1, 1, 1, 0.24)
  card.passDivider = card:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(card.passDivider, 1, 1, 1, 0.24)

  CardUI.SetCardMouse(card, false)
  card:Hide()
  cardPool[index] = card
  return card
end

function CardUI.LayoutActionButtonInternals(btn, m, showKey, keyLabel)
  local hc = m.hc
  local style = btn.style
  local bw = (btn.kind == "pass") and m.passW or m.btnW

  local hasKey = showKey and type(keyLabel) == "string" and keyLabel ~= ""
  local keyW = 0
  local leftPad = 8
  local textLeft = leftPad + m.btnIcon + 5
  local minLabelW = m.minLabelW or 36
  if hasKey then
    CardUI.ApplyFont(btn.keyText, m.keyFont, hc)
    btn.keyText:SetText(keyLabel)
    local maxKeyMeasure = math.max(16, math.ceil(#keyLabel * (m.keyFont or 11) * 1.1) + 4)
    local tw
    if type(btn.keyText.GetUnboundedStringWidth) == "function" then
      local ok, uw = pcall(btn.keyText.GetUnboundedStringWidth, btn.keyText)
      if ok and not (issecretvalue and issecretvalue(uw)) and (not canaccessvalue or canaccessvalue(uw))
          and type(uw) == "number" and uw == uw and uw > 0 and uw <= maxKeyMeasure then
        tw = uw
      end
    end
    if not tw and type(btn.keyText.GetStringWidth) == "function" then
      local ok, sw = pcall(btn.keyText.GetStringWidth, btn.keyText)
      if ok and not (issecretvalue and issecretvalue(sw)) and (not canaccessvalue or canaccessvalue(sw))
          and type(sw) == "number" and sw == sw and sw > 0 and sw <= maxKeyMeasure then
        tw = sw
      end
    end
    tw = tw or (#keyLabel * 7)
    local maxKeyW
    if hc then
      maxKeyW = math.max(20, bw - 6)
    else
      maxKeyW = math.max(18, bw - textLeft - minLabelW - 10)
    end
    keyW = math.min(maxKeyW, math.max(20, math.ceil(tw) + 8))
    btn.keyBg:ClearAllPoints()
    btn.keyBg:SetSize(keyW, m.keyH)
    if hc then
      btn.keyBg:SetPoint("TOPRIGHT", -3, -3)
    else
      btn.keyBg:SetPoint("RIGHT", -5, 0)
    end
    btn.keyText:ClearAllPoints()
    btn.keyText:SetPoint("LEFT", btn.keyBg, "LEFT", 2, 0)
    btn.keyText:SetPoint("RIGHT", btn.keyBg, "RIGHT", -2, 0)
    btn.keyText:SetHeight(m.keyH)
    btn.keyText:SetJustifyH("CENTER")
    if btn.keyText.SetWordWrap then btn.keyText:SetWordWrap(false) end
    btn.keyBg:Show()
    btn.keyText:Show()
  else
    btn.keyBg:Hide()
    btn.keyText:Hide()
  end

  btn.icon:ClearAllPoints()
  btn.icon:SetSize(m.btnIcon, m.btnIcon)
  btn.label:ClearAllPoints()
  CardUI.ApplyFont(btn.label, m.btnFont, hc)

  if hc then
    btn.label:SetText(style.hcLabel)
    btn.label:SetJustifyH("CENTER")
    local labelH = m.btnFont + 4
    local iconTop
    if hasKey then
      iconTop = -(m.keyH + 5)
    else
      iconTop = -math.max(4, math.floor((m.btnH - labelH - 4 - m.btnIcon) * 0.5))
    end
    btn.icon:SetPoint("TOP", 0, iconTop)
    btn.label:SetPoint("BOTTOMLEFT", 4, 4)
    btn.label:SetPoint("BOTTOMRIGHT", -4, 4)
    btn.label:SetHeight(labelH)
  else
    btn.label:SetText(style.label)
    btn.label:SetJustifyH("LEFT")
    if btn.label.SetWordWrap then btn.label:SetWordWrap(false) end
    local iconGap = 5
    local textRight = hasKey and -(keyW + 9) or -6
    local availRight = bw + textRight
    local maxLabelMeasure = math.max(24, math.ceil(#style.label * (m.btnFont or 11) * 1.1) + 4)
    local rawW
    if type(btn.label.GetUnboundedStringWidth) == "function" then
      local ok, uw = pcall(btn.label.GetUnboundedStringWidth, btn.label)
      if ok and not (issecretvalue and issecretvalue(uw)) and (not canaccessvalue or canaccessvalue(uw))
          and type(uw) == "number" and uw == uw and uw > 0 and uw <= maxLabelMeasure then
        rawW = uw
      end
    end
    if not rawW and type(btn.label.GetStringWidth) == "function" then
      local ok, sw = pcall(btn.label.GetStringWidth, btn.label)
      if ok and not (issecretvalue and issecretvalue(sw)) and (not canaccessvalue or canaccessvalue(sw))
          and type(sw) == "number" and sw == sw and sw > 0 and sw <= maxLabelMeasure then
        rawW = sw
      end
    end
    rawW = rawW or (#style.label * m.btnFont * 0.55)
    local maxTextW = math.max(minLabelW, availRight - leftPad - m.btnIcon - iconGap)
    local labelVisualW = math.min(maxTextW, math.max(24, math.ceil(rawW)))
    local contentW = m.btnIcon + iconGap + labelVisualW
    local zoneW = hasKey and (bw - keyW - 9) or bw
    local startX = math.max(leftPad, math.floor((zoneW - contentW) / 2))
    local maxStartX = availRight - m.btnIcon - iconGap - minLabelW
    if startX > maxStartX then startX = math.max(leftPad, maxStartX) end
    btn.icon:SetPoint("LEFT", startX, 0)
    btn.label:SetPoint("LEFT", startX + m.btnIcon + iconGap, 0)
    btn.label:SetPoint("RIGHT", textRight, 0)
    btn.label:SetHeight(m.btnFont + 4)
  end
end

function CardUI.ApplyCardAccent(card, isNext, r, g, b, hasNeeders, hc)
  local W = Helper.Widgets
  if not hc and card.modBg and W and W.SetColor then
    if hasNeeders then
      W.SetColor(card.modBorder, 1.00, 0.48, 0.18, 0.72)
      CardUI.SetSolid(card.accentStripe, 1.00, 0.48, 0.18, 0.98)
    else
      if isNext then
        W.SetColor(card.modBorder, r, g, b, 0.55)
      else
        W.SetColor(card.modBorder, 1, 1, 1, 0.14)
      end
      CardUI.SetSolid(card.accentStripe, r, g, b, isNext and 0.95 or 0.55)
    end
  else
    if hasNeeders then
      card.setBorder(1.00, 0.48, 0.18, 1.0)
    else
      card.setBorder(r, g, b, isNext and 1.0 or 0.82)
    end
  end
end

RefreshCardVotes = function(card, roll, m)
  if not (card and roll) then return end
  m = m or CardMetrics()
  local hc = m.hc
  local counts = VoteUI.CollectRollVotes(roll)
  CardUI.PaintVotePill(card.needVote, "need", counts.need, m.btnW, hc)
  CardUI.PaintVotePill(card.greedVote, "greed", counts.greed, m.btnW, hc)
  CardUI.PaintVotePill(card.passVote, "pass", counts.pass, m.passW, hc)
  local r, g, b = QualityColor(roll.quality)
  CardUI.ApplyCardAccent(card, card.queueIndex == 1, r, g, b, #counts.need > 0, hc)
end

function CardUI.ApplyCardGeometry(card, m, isNext, r, g, b)
  local hc = m.hc
  local W = Helper.Widgets
  card:SetSize(m.cardW, m.cardH)

  if not hc and card.modBg and W and W.SetColor then
    card.modBg:Show()
    card.modBorder:Show()
    if card.sheen then card.sheen:Show() end
    card.bg:Hide()
    card.setBorderShown(false)
    W.SetColor(card.modBg, W.colors.window[1], W.colors.window[2], W.colors.window[3], 0.97)
    if isNext then
      W.SetColor(card.modBorder, r, g, b, 0.55)
    else
      W.SetColor(card.modBorder, 1, 1, 1, 0.14)
    end
    card.accentStripe:ClearAllPoints()
    card.accentStripe:SetPoint("TOPLEFT", 2, -6)
    card.accentStripe:SetPoint("BOTTOMLEFT", 2, 6)
    card.accentStripe:SetWidth(3)
    CardUI.SetSolid(card.accentStripe, r, g, b, isNext and 0.95 or 0.55)
    card.accentStripe:Show()
  else
    if card.modBg then card.modBg:Hide() end
    if card.modBorder then card.modBorder:Hide() end
    if card.sheen then card.sheen:Hide() end
    card.accentStripe:Hide()
    card.bg:Show()
    card.setBorderShown(true)
    CardUI.SetSolid(card.bg, 0.03, 0.035, 0.045, 0.98)
    card.setBorder(r, g, b, isNext and 1.0 or 0.82)
  end

  local inset = hc and 3 or 6
  card.queueBg:ClearAllPoints()
  card.queueBg:SetPoint("TOPLEFT", inset, -3)
  card.queueBg:SetPoint("TOPRIGHT", -inset, -3)
  card.queueBg:SetHeight(m.queueH + 2)

  card.queueLine:ClearAllPoints()
  card.queueLine:SetPoint("TOPLEFT", inset, -(m.queueH + 5))
  card.queueLine:SetPoint("TOPRIGHT", -inset, -(m.queueH + 5))
  card.queueLine:SetHeight(1)

  card.contrastBtn:ClearAllPoints()
  card.contrastBtn:SetPoint("RIGHT", card.queueBg, "RIGHT", -math.max(4, m.pad - inset), 0)
  card.contrastBtn:SetSize(m.contrastW, m.contrastH)
  CardUI.ApplyFont(card.contrastBtn.label, math.max(9, m.queueFont - 1), hc)
  card.contrastBtn.label:SetText(hc and "Modern" or "Contrast")
  if card.contrastBtn.bg and W and W.SetColor and card.contrastBtn.border then
    if hc then
      W.SetColor(card.contrastBtn.bg, 0.14, 0.44, 0.32, 0.92)
      W.SetColor(card.contrastBtn.border, 0.28, 0.92, 0.68, 0.95)
      card.contrastBtn.label:SetTextColor(0.92, 1.0, 0.96, 1)
    else
      W.SetColor(card.contrastBtn.bg, W.colors.surface)
      W.SetColor(card.contrastBtn.border, W.colors.borderStrong)
      card.contrastBtn.label:SetTextColor(unpack(W.colors.label))
    end
  end

  card.autoBtn:ClearAllPoints()
  card.autoBtn:SetPoint("RIGHT", card.contrastBtn, "LEFT", -6, 0)
  card.autoBtn:SetSize(m.autoW, m.autoH)
  CardUI.ApplyFont(card.autoBtn.label, math.max(9, m.queueFont - 1), hc)

  card.queuePos:ClearAllPoints()
  card.queuePos:SetPoint("RIGHT", card.autoBtn, "LEFT", -6, 0)
  card.queuePos:SetSize(42, m.queueH - 4)
  CardUI.ApplyFont(card.queuePos, math.max(9, m.queueFont - 1), hc)

  card.queueBadge:ClearAllPoints()
  card.queueBadge:SetPoint("LEFT", card.queueBg, "LEFT", math.max(6, m.pad - inset + 2), 0)
  card.queueBadge:SetPoint("RIGHT", card.queuePos, "LEFT", -6, 0)
  card.queueBadge:SetHeight(m.queueH - 4)
  if card.queueBadge.SetWordWrap then card.queueBadge:SetWordWrap(false) end
  CardUI.ApplyFont(card.queueBadge, m.queueFont, hc)

  local contentTop = -(m.pad + m.queueH + (hc and 3 or 5))
  local iconGap = hc and (m.pad <= 6 and 6 or 8) or 10

  card.iconBtn:ClearAllPoints()
  card.iconBtn:SetPoint("TOPLEFT", m.pad, contentTop)
  card.iconBtn:SetSize(m.iconSize, m.iconSize)

  -- Keep BoP badge strictly inside iconBtn at all sizes 24..96px.
  local bopW = math.min(m.iconSize - 4, math.max(18, math.floor(m.iconSize * 0.60)))
  local bopH = math.min(math.floor(m.iconSize * 0.44), 15)
  card.bopBg:ClearAllPoints()
  card.bopBg:SetPoint("TOPLEFT", 2, -2)
  card.bopBg:SetSize(bopW, bopH)
  CardUI.ApplyFont(card.bopBadge, math.max(8, math.min(11, bopH - 3)), true)
  CardUI.ApplyFont(card.countText, math.max(10, math.min(16, math.floor(m.iconSize * 0.34))), true)

  local showTimer = not settings or settings.showTimerText ~= false
  local timerW = showTimer and math.max(36, math.floor(m.timerFont * 2.8)) or 0
  card.timerText:ClearAllPoints()
  card.timerText:SetPoint("TOPRIGHT", -m.pad, contentTop)
  card.timerText:SetSize(math.max(1, timerW), m.timerFont + 6)
  CardUI.ApplyFont(card.timerText, m.timerFont, hc)

  local textRightInset = m.pad + (showTimer and (timerW + 6) or 0)
  card.nameText:ClearAllPoints()
  card.nameText:SetPoint("TOPLEFT", card.iconBtn, "TOPRIGHT", iconGap, 0)
  card.nameText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -textRightInset, contentTop)
  card.nameText:SetHeight(m.nameH)
  if card.nameText.SetMaxLines then card.nameText:SetMaxLines(m.nameMaxLines) end
  CardUI.ApplyFont(card.nameText, m.nameFont, hc)

  -- Matched bottom anchors strictly below nameText (headerH >= nameH + subH + 4).
  local subBottomY = contentTop - m.headerH
  card.subText:ClearAllPoints()
  card.subText:SetPoint("BOTTOMLEFT", card, "TOPLEFT", m.pad + m.iconSize + iconGap, subBottomY)
  card.subText:SetPoint("BOTTOMRIGHT", card, "TOPRIGHT", -m.pad, subBottomY)
  card.subText:SetHeight(m.subH)
  if card.subText.SetWordWrap then card.subText:SetWordWrap(false) end
  CardUI.ApplyFont(card.subText, m.subFont, hc)

  local barY = contentTop - m.headerH - (hc and 6 or 8)
  card.barBg:ClearAllPoints()
  card.barBg:SetPoint("TOPLEFT", m.pad, barY)
  card.barBg:SetPoint("TOPRIGHT", -m.pad, barY)
  card.barBg:SetHeight(m.barH)

  card.bar:ClearAllPoints()
  card.bar:SetPoint("TOPLEFT", m.pad, barY)
  card.bar:SetPoint("TOPRIGHT", -m.pad, barY)
  card.bar:SetHeight(m.barH)

  local leftCount = 2
  local totalBtnsW = leftCount * m.btnW + m.passW
  local innerW = m.cardW - m.pad * 2
  local gap = math.max(m.ngGap, math.floor((innerW - totalBtnsW) / leftCount))
  local divW = hc and 2 or 1
  local divH = math.max(16, m.btnH - 8)
  local divAlpha = hc and 0.36 or 0.24

  local voteY = barY - m.barH - (hc and 5 or 7)
  card.needVote:ClearAllPoints()
  card.needVote:SetPoint("TOPLEFT", m.pad, voteY)
  card.needVote:SetSize(m.btnW, m.voteH)
  CardUI.ApplyFont(card.needVote.text, m.voteFont, hc)

  card.greedVote:ClearAllPoints()
  card.greedVote:SetPoint("TOPLEFT", card.needVote, "TOPRIGHT", gap, 0)
  card.greedVote:SetSize(m.btnW, m.voteH)
  CardUI.ApplyFont(card.greedVote.text, m.voteFont, hc)

  card.passVote:ClearAllPoints()
  card.passVote:SetPoint("TOPRIGHT", -m.pad, voteY)
  card.passVote:SetSize(m.passW, m.voteH)
  CardUI.ApplyFont(card.passVote.text, m.voteFont, hc)

  local btnY = m.pad
  card.needBtn:ClearAllPoints()
  card.needBtn:SetPoint("BOTTOMLEFT", m.pad, btnY)
  card.needBtn:SetSize(m.btnW, m.btnH)

  card.greedBtn:ClearAllPoints()
  card.greedBtn:SetPoint("BOTTOMLEFT", card.needBtn, "BOTTOMRIGHT", gap, 0)
  card.greedBtn:SetSize(m.btnW, m.btnH)

  card.needGreedDivider:ClearAllPoints()
  card.needGreedDivider:SetPoint("LEFT", card.needBtn, "RIGHT", math.floor((gap - divW) / 2), 0)
  card.needGreedDivider:SetSize(divW, divH)
  CardUI.SetSolid(card.needGreedDivider, 1, 1, 1, divAlpha)
  card.needGreedDivider:Show()

  local leftEnd = m.pad + m.btnW * 2 + gap
  card.passBtn:ClearAllPoints()
  card.passBtn:SetPoint("BOTTOMRIGHT", -m.pad, btnY)
  card.passBtn:SetSize(m.passW, m.btnH)

  local passLeft = m.cardW - m.pad - m.passW
  local passGapActual = math.max(m.passGap, passLeft - leftEnd)
  card.passDivider:ClearAllPoints()
  card.passDivider:SetPoint("LEFT", card.greedBtn, "RIGHT", math.floor((passGapActual - divW) / 2), 0)
  card.passDivider:SetSize(divW, divH)
  CardUI.SetSolid(card.passDivider, 1, 1, 1, divAlpha)
  card.passDivider:Show()
end

function CardUI.UpdateCardTimerVisual(card, leftMs, durationMs)
  if leftMs < 0 then leftMs = 0 end
  local maxDur = math.max(1, durationMs or 60000)
  if card.lastDurationMs ~= maxDur then
    card.lastDurationMs = maxDur
    card.bar:SetMinMaxValues(0, maxDur)
  end
  if card.lastBarVal == nil or leftMs == 0 or math.abs(card.lastBarVal - leftMs) >= 16 then
    card.lastBarVal = leftMs
    card.bar:SetValue(leftMs)
  end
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
      card.bar:SetStatusBarColor(0.96, 0.30, 0.34)
      card.timerText:SetTextColor(1.0, 0.42, 0.44)
    elseif sec <= 15 then
      card.bar:SetStatusBarColor(0.98, 0.72, 0.18)
      card.timerText:SetTextColor(1.0, 0.84, 0.34)
    else
      card.bar:SetStatusBarColor(0.18, 0.80, 0.58)
      card.timerText:SetTextColor(0.92, 0.95, 0.98)
    end
  end
end

function CardUI.PopulateCard(card, roll, m, queueIndex, queueTotal)
  card.roll = roll
  card.queueIndex = queueIndex or 1
  card.lastSec = nil
  card.lastDurationMs = nil
  card.lastBarVal = nil
  card.graceLocked = IsInClickGrace(roll)

  local isNext = (card.queueIndex == 1)
  local r, g, b = QualityColor(roll.quality)
  CardUI.ApplyCardGeometry(card, m, isNext, r, g, b)

  local hc = m.hc
  local activeRule = roll.preview and roll.previewRule or (roll.itemID and LootRoll.GetAutoRule(roll.itemID)) or nil
  CardUI.PaintAutoButton(card.autoBtn, activeRule, hc)
  local bindsActive = settings and settings.keybinds ~= false
  if isNext then
    if hc then
      CardUI.SetSolid(card.queueBg, 0.09, 0.30, 0.20, 0.98)
      CardUI.SetSolid(card.queueLine, 0.22, 0.88, 0.58, 0.90)
    else
      CardUI.SetSolid(card.queueBg, 0.08, 0.16, 0.13, 0.70)
      CardUI.SetSolid(card.queueLine, 0.20, 0.82, 0.58, 0.35)
    end
    local hasBinds = bindsActive and LootRoll.HasAnyBind()
    local tag
    if m.cardW < 340 then
      tag = hasBinds and "#1 · NEXT (KEYS)" or "#1 · NEXT"
    else
      tag = hasBinds and "#1  ·  NEXT (KEYBINDS)" or "#1  ·  NEXT IN QUEUE"
    end
    card.queueBadge:SetText(tag)
    if hc then
      card.queueBadge:SetTextColor(1.0, 0.90, 0.36)
      card.queuePos:SetTextColor(0.86, 1.0, 0.92)
    else
      card.queueBadge:SetTextColor(0.32, 0.92, 0.68)
      card.queuePos:SetTextColor(0.76, 0.86, 0.82)
    end
    card.queuePos:SetText(("1 of %d"):format(queueTotal or 1))
  else
    if hc then
      CardUI.SetSolid(card.queueBg, 0.08, 0.09, 0.11, 0.96)
      CardUI.SetSolid(card.queueLine, 1, 1, 1, 0.12)
    else
      CardUI.SetSolid(card.queueBg, 0.08, 0.088, 0.105, 0.65)
      CardUI.SetSolid(card.queueLine, 1, 1, 1, 0.065)
    end
    card.queueBadge:SetText(("#%d  ·  QUEUED"):format(card.queueIndex))
    card.queueBadge:SetTextColor(0.68, 0.72, 0.78)
    card.queuePos:SetText(("%d of %d"):format(card.queueIndex, queueTotal or card.queueIndex))
    card.queuePos:SetTextColor(0.56, 0.60, 0.68)
  end

  card.iconBtn.setBorder(r, g, b, hc and 1.0 or 0.78)
  card.iconBtn.tex:SetTexture(roll.texture or C.FALLBACK_ICON)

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
    card.subText:SetTextColor(hc and 0.82 or 0.66, hc and 0.86 or 0.71, hc and 0.92 or 0.78)
  end

  RefreshCardVotes(card, roll, m)

  local showKeys = isNext and bindsActive
  local _, needKey = LootRoll.GetBind("need")
  local _, greedKey = LootRoll.GetBind("greed")
  local _, passKey = LootRoll.GetBind("pass")

  CardUI.LayoutActionButtonInternals(card.needBtn, m, showKeys, needKey)
  CardUI.LayoutActionButtonInternals(card.greedBtn, m, showKeys, greedKey)
  CardUI.LayoutActionButtonInternals(card.passBtn, m, showKeys, passKey)

  CardUI.ResetActionButton(card.needBtn, roll)
  CardUI.ResetActionButton(card.greedBtn, roll)
  CardUI.ResetActionButton(card.passBtn, roll)

  local leftMs
  if roll.preview then
    leftMs = math.max(0, (roll.endClock - Clock()) * 1000)
  else
    leftMs = ReadRollTimeLeftMs(roll.rollID)
    if leftMs == nil then
      leftMs = math.max(0, (roll.endClock - Clock()) * 1000)
    end
  end
  CardUI.UpdateCardTimerVisual(card, leftMs, roll.durationMs or 60000)
end

function CardUI.SyncCardButtonsGrace(card, roll)
  CardUI.SyncButtonAlpha(card.needBtn, roll)
  CardUI.SyncButtonAlpha(card.greedBtn, roll)
  CardUI.SyncButtonAlpha(card.passBtn, roll)
end

local function IsConfirmPopupVisible(rollID)
  local findVis = _G and _G.StaticPopup_FindVisible
  if type(findVis) == "function" then
    return Read(findVis, "CONFIRM_LOOT_ROLL", rollID) ~= nil
      or Read(findVis, "CONFIRM_DISENCHANT_ROLL", rollID) ~= nil
  end
  if type(StaticPopup_Visible) == "function" then
    local name1 = Read(StaticPopup_Visible, "CONFIRM_LOOT_ROLL")
    local name2 = Read(StaticPopup_Visible, "CONFIRM_DISENCHANT_ROLL")
    local dlgName = name1 or name2
    if not dlgName then return false end
    local dlg = _G and _G[dlgName]
    if type(dlg) == "table" and dlg.data ~= nil and rollID ~= nil then
      return dlg.data == rollID
    end
    return true
  end
  return false
end

local function HasConfirmPopupCheck()
  return (_G and type(_G.StaticPopup_FindVisible) == "function")
    or type(StaticPopup_Visible) == "function"
end

local function OnAnchorUpdate()
  local queue, isPreview = CurrentQueue()
  local total = #queue
  if total == 0 then
    StopUpdates()
    return
  end
  local nowClock = Clock()
  local expCount = 0
  for i = 1, total do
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
    frameLeftMs[i] = leftMs
    if leftMs <= 0 then
      expCount = expCount + 1
      expiredIDs[expCount] = roll.rollID
    end
  end
  if expCount > 0 then
    if isPreview then
      for i = total, 1, -1 do
        if (frameLeftMs[i] or 0) <= 0 then
          table.remove(queue, i)
        end
      end
      if SyncPreviewBar then SyncPreviewBar() end
      LayoutCards()
    else
      -- Route live roll expiry through FinishRoll so history, BoP popups, and container stay clean.
      for i = 1, expCount do
        FinishRoll(expiredIDs[i])
      end
    end
    return
  end

  local limit = math.min(total, MaxVisible())
  local hasStaticVisible = HasConfirmPopupCheck()
  for i = 1, limit do
    local card = cardPool[i]
    local roll = queue[i]
    if card and roll and card:IsShown() then
      CardUI.UpdateCardTimerVisual(card, frameLeftMs[i] or 0, roll.durationMs or 60000)
      if card.graceLocked and not IsInClickGrace(roll) then
        card.graceLocked = false
        CardUI.SyncCardButtonsGrace(card, roll)
      end
      -- Detect cancelled BoP confirmation popup without tainting StaticPopupDialogs.
      if roll.awaitingConfirm and hasStaticVisible then
        local vis = IsConfirmPopupVisible(roll.rollID)
        if vis then
          roll.confirmPopupSeen = true
        elseif roll.confirmPopupSeen then
          roll.awaitingConfirm = nil
          roll.confirmPopupSeen = nil
          roll.confirming = nil
          roll.pendingChoice = nil
          card.subText:SetText(roll.subline or "")
          local hc = IsHighContrast()
          card.subText:SetTextColor(hc and 0.82 or 0.66, hc and 0.86 or 0.71, hc and 0.92 or 0.78)
        end
      end
    end
  end
end

StopUpdates = function()
  if anchor then
    CardUI.ForwardDragStop(false)
    anchor:SetScript("OnUpdate", nil)
    if anchor.EnableMouse then anchor:EnableMouse(false) end
    if anchor.EnableMouseWheel then anchor:EnableMouseWheel(false) end
    anchor:Hide()
  end
  for i = 1, #cardPool do
    cardPool[i].roll = nil
    CardUI.SetCardMouse(cardPool[i], false)
    cardPool[i]:Hide()
  end
  if overflowBanner then
    if overflowBanner.EnableMouse then overflowBanner:EnableMouse(false) end
    overflowBanner:Hide()
  end
end

LayoutCards = function()
  local queue = CurrentQueue()
  local limit = MaxVisible()
  local visible = math.min(#queue, limit)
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

  local grow = GrowDirection()
  for i = 1, visible do
    local card = CardUI.GetCard(i)
    CardUI.PopulateCard(card, queue[i], m, i, #queue)
    card:ClearAllPoints()
    if i == 1 then
      card:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", 0, 0)
    elseif grow == "down" then
      card:SetPoint("TOPLEFT", cardPool[i - 1], "BOTTOMLEFT", 0, -C.CARD_GAP)
    else
      card:SetPoint("BOTTOMLEFT", cardPool[i - 1], "TOPLEFT", 0, C.CARD_GAP)
    end
    if card.SetAlpha then card:SetAlpha(1) end
    CardUI.SetCardMouse(card, true)
    card:Show()
  end
  for i = visible + 1, #cardPool do
    cardPool[i].roll = nil
    CardUI.SetCardMouse(cardPool[i], false)
    cardPool[i]:Hide()
  end

  local extra = #queue - visible
  if extra > 0 then
    overflowBanner:SetSize(m.cardW, m.hc and (m.s <= 36 and 22 or 26) or 26)
    if not m.hc and overflowBanner.modBg then
      overflowBanner.modBg:Show()
      overflowBanner.modBorder:Show()
      overflowBanner.bg:Hide()
      overflowBanner.setBorderShown(false)
    else
      if overflowBanner.modBg then overflowBanner.modBg:Hide() end
      if overflowBanner.modBorder then overflowBanner.modBorder:Hide() end
      overflowBanner.bg:Show()
      overflowBanner.setBorderShown(true)
    end
    CardUI.ApplyFont(overflowBanner.text, math.max(10, m.queueFont + 1), m.hc)
    overflowBanner.text:SetText(("+%d more %s waiting"):format(extra, extra == 1 and "item" or "items"))
    overflowBanner:ClearAllPoints()
    if grow == "down" then
      overflowBanner:SetPoint("TOPLEFT", cardPool[visible], "BOTTOMLEFT", 0, -C.CARD_GAP)
    else
      overflowBanner:SetPoint("BOTTOMLEFT", cardPool[visible], "TOPLEFT", 0, C.CARD_GAP)
    end
    overflowBanner:Show()
  else
    overflowBanner:Hide()
  end

  anchor:Show()
  anchor:SetScript("OnUpdate", OnAnchorUpdate)
end

-- Live roll lifecycle (works everywhere; history tracks dungeons & raids only) ----------------------------

local function IngestRoll(rollID, eventRollTime)
  if not settings or not settings.enabled then return false end
  if type(rollID) ~= "number" then return false end

  if LootRoll.IsPreviewing() then
    LootRoll.HidePreview(true)
  end

  Blizz.EnsureBlizzardHooks()

  local info = ReadRollItemInfo(rollID)
  if not info then return false end
  local link = Read(GetLootRollItemLink, rollID)
  local itemID = ItemIDOf(link)
  local durationMs = ReadRollDurationMs(rollID, eventRollTime)
  local leftMs = ReadRollTimeLeftMs(rollID) or durationMs

  local existing = activeByID[rollID]
  local skippedAutoGreed = false
  if not existing and not autoRolledIDs[rollID] and itemID then
    local rule = LootRoll.GetAutoRule(itemID)
    if rule == "pass" or (rule == "greed" and info.canGreed == true) then
      local roll = {
        rollID = rollID,
        texture = info.texture,
        name = info.name,
        count = info.count,
        quality = info.quality,
        bop = info.bop,
        canNeed = info.canNeed,
        canGreed = info.canGreed,
        link = link,
        itemID = itemID,
        subline = ItemSubline(link, info.bop),
        durationMs = durationMs,
        spawnClock = Clock(),
        endClock = Clock() + (leftMs / 1000),
        autoRolled = rule,
        autoHidden = true,
        pendingChoice = rule,
      }
      activeByID[rollID] = roll
      hijacked[rollID] = true
      autoRolledIDs[rollID] = true
      local entry = RecordHistoryStart(roll)
      if entry then entry.autoRolled = rule end
      Blizz.SuppressBlizzardFrames()
      if type(RollOnLoot) == "function" then
        pcall(RollOnLoot, rollID, rule == "greed" and 2 or 0)
      end
      if ShouldReportChat() then
        Helper.Print(("Loot rolls: Auto-%s %s."):format(
          rule == "greed" and "Greeded" or "Passed",
          link or info.name or ("Item #" .. tostring(itemID))))
      end
      return true
    elseif rule == "greed" then
      skippedAutoGreed = true
    end
  end

  if existing then
    existing.texture = info.texture
    existing.name = info.name
    existing.count = info.count
    existing.quality = info.quality
    existing.bop = info.bop
    existing.canNeed = info.canNeed
    existing.canGreed = info.canGreed
    existing.link = link or existing.link
    existing.subline = ItemSubline(existing.link, existing.bop)
  else
    local baseSub = ItemSubline(link, info.bop)
    local subline = skippedAutoGreed
      and ((baseSub ~= "" and (baseSub .. "  ·  ") or "") .. "Auto-Greed skipped (Greed unavailable)")
      or baseSub
    local roll = {
      rollID = rollID,
      texture = info.texture,
      name = info.name,
      count = info.count,
      quality = info.quality,
      bop = info.bop,
      canNeed = info.canNeed,
      canGreed = info.canGreed,
      link = link,
      itemID = itemID,
      subline = subline,
      durationMs = durationMs,
      spawnClock = Clock(),
      endClock = Clock() + (leftMs / 1000),
    }
    activeRolls[#activeRolls + 1] = roll
    activeByID[rollID] = roll
    local entry = RecordHistoryStart(roll)
    if entry and type(entry.rolls) == "table" and #entry.rolls > 0 then
      local store = VoteUI.EnsureRollVotes(roll)
      for i = 1, #entry.rolls do
        local er = entry.rolls[i]
        if type(er) == "table" and not er.isMe and type(er.name) == "string" and er.name ~= "" and not IsMe(er.name) then
          local ch = VoteUI.NormalizeVoteChoice(er.choice)
          if ch then
            local low = er.name:lower()
            if not store.byPlayer[low] then
              local vr = { name = er.name, choice = ch, roll = tonumber(er.roll), classFile = ClassUtil.LookupParty(er.name) }
              store.byPlayer[low] = vr
              store.order[#store.order + 1] = vr
            end
          end
        end
      end
    end
  end

  hijacked[rollID] = true
  Blizz.SuppressBlizzardFrames()
  LayoutCards()
  return true
end

FinishRoll = function(rollID)
  local roll = activeByID[rollID]
  hijacked[rollID] = nil
  autoRolledIDs[rollID] = nil
  if rollID ~= nil then
    HideConfirmPopups(rollID)
  end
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
    if roll.pendingChoice and not roll.awaitingConfirm then
      UpsertPartyRoll(entry, PlayerName(), roll.pendingChoice, nil, true)
    else
      UpsertPartyRoll(entry, PlayerName(), "autopass", nil, true)
    end
  end
  LayoutCards()
  Blizz.SyncBlizzardContainer()
  CoalesceSettingsRefresh()
end

local function FinishAllRolls()
  local seen, ids = {}, {}
  for i = 1, #activeRolls do
    local id = activeRolls[i].rollID
    if id ~= nil and not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
  end
  for id in pairs(activeByID) do
    if not seen[id] then
      seen[id] = true
      ids[#ids + 1] = id
    end
  end
  if #ids == 0 then
    Blizz.SyncBlizzardContainer()
    return
  end
  for i = 1, #ids do FinishRoll(ids[i]) end
end

local function RecoverActiveRolls()
  if not settings or not settings.enabled then return end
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
  for k in pairs(autoRolledIDs) do autoRolledIDs[k] = nil end
  for k in pairs(activeByID) do activeByID[k] = nil end
  for i = #activeRolls, 1, -1 do activeRolls[i] = nil end
  Blizz.containerSuppressed = false
  Blizz.RestoreContainerMouse()
  Blizz.RestoreFallbackFrames()
  local maxFrames = tonumber(NUM_GROUP_LOOT_FRAMES) or 4
  for i = 1, maxFrames do
    local frame = _G["GroupLootFrame" .. i]
    if frame and not (frame.IsForbidden and frame:IsForbidden()) and not Blizz.IsProtectedInCombat(frame) then
      if frame.SetAlpha then pcall(frame.SetAlpha, frame, 1) end
      if frame.EnableMouse then pcall(frame.EnableMouse, frame, true) end
      Blizz.SetChildrenMouse(frame, true)
    end
  end
  LayoutCards()
  local reopenFn = (type(GroupLootContainer_AddRoll) == "function" and GroupLootContainer_AddRoll)
    or (type(GroupLootContainer_OpenNewFrame) == "function" and GroupLootContainer_OpenNewFrame)
  if reopenFn then
    for _, roll in ipairs(snapshot) do
      local leftMs = ReadRollTimeLeftMs(roll.rollID)
      if leftMs and leftMs > 0 then
        pcall(reopenFn, roll.rollID, roll.durationMs or leftMs)
      end
    end
  end
end

local function SyncInstanceState(recover)
  if not settings or not settings.enabled then return end
  local inTracked, instanceName, mapID, instKind = InTrackedInstance()
  if inTracked then
    if instKind == "raid" then RequestRaidLockoutRefresh(false) end
    EnsureInstanceHistory(instanceName, mapID, instKind)
  else
    local h = settings.history
    if type(h) == "table" and h.dungeon and h.outsideAt == nil then
      h.outsideAt = Now()
    end
  end
  NotifyDrawer(false)
  if recover then RecoverActiveRolls() end
end

-- Public API ----------------------------------------------------------------------------------------------

function LootRoll.InDungeon()
  return InTrackedInstance()
end

function LootRoll.ActiveCount()
  return #activeRolls
end

local lastKeyRollAt = 0
local lastKeyRollID = nil

function LootRoll.RollNext(kind)
  local style = C.BUTTON_STYLES[kind]
  if not style then return false end
  if not settings or settings.enabled ~= true or settings.keybinds == false then return false end
  local queue, isPreview = CurrentQueue()
  local roll = queue[1]
  if not roll then return false end

  if isPreview then
    Prev.DismissPreview(roll.rollID)
    return true
  end

  if IsInClickGrace(roll) then
    return false
  end

  local now = Clock()
  local dt = now - lastKeyRollAt
  if ClickGraceOn() and lastKeyRollID ~= nil and roll.rollID ~= lastKeyRollID
      and dt >= 0 and dt < C.CLICK_GRACE_SEC then
    return false
  end
  lastKeyRollAt = now
  lastKeyRollID = roll.rollID

  if kind == "pass" then
    roll.confirming = nil
    roll.awaitingConfirm = nil
    roll.confirmPopupSeen = nil
    HideConfirmPopups(roll.rollID)
  end
  roll.pendingChoice = kind
  if type(RollOnLoot) == "function" then
    pcall(RollOnLoot, roll.rollID, style.rollType)
  end
  return true
end

LootRoll.ShortZoneName = ShortZoneName

function LootRoll.FindEntryByRollID(rollID)
  if type(rollID) ~= "number" then return nil end
  return FindHistoryByRollID(rollID)
end

function LootRoll.HasPendingVisibleRoll(itemID, rollID)
  for i = 1, #activeRolls do
    local r = activeRolls[i]
    if r and not r.autoHidden then
      if (rollID ~= nil and r.rollID == rollID) or (itemID ~= nil and r.itemID == itemID) then
        return true
      end
    end
  end
  return false
end

function LootRoll.FindUnresolvedEntryForItem(link, winnerName)
  local entry = FindHistoryForChat(link, true)
  if not entry or entry.resolved then return nil end
  if (Now() - (entry.at or 0)) > 360 then return nil end
  if LootRoll.HasPendingVisibleRoll(entry.itemID, entry.rollID) then return nil end
  if type(winnerName) == "string" and winnerName ~= "" then
    local found, hasNum, existingRoll = PlayerRollState(entry, winnerName)
    if found and not hasNum and existingRoll and (existingRoll.choice == "pass" or existingRoll.choice == "autopass") then
      return nil
    end
  end
  return entry
end

function LootRoll.History()
  return EnsureHistoryTable() or { items = {}, runs = {}, world = {} }
end

function LootRoll.ActiveRunID()
  local inTracked, instanceName, mapID = InTrackedInstance()
  if not inTracked then return nil end
  local h = EnsureInstanceHistory(instanceName, mapID)
  if not h then return nil end
  return h.runId, h.startedAt
end

function LootRoll.StartNewRun()
  if not settings then return nil end
  local inTracked, instanceName, mapID, instKind = InTrackedInstance()
  if not inTracked then return nil end
  local lockoutId = instKind == "raid" and CurrentRaidLockoutID(instanceName, mapID) or nil
  local h = ResetHistoryForInstance(instanceName, mapID, instKind, lockoutId)
  NotifyDrawer(false)
  return h and h.runId or nil
end

function LootRoll.Runs()
  local h = EnsureHistoryTable()
  return (h and type(h.runs) == "table") and h.runs or {}
end

LootRoll.MaxHistoryRuns = MaxHistoryRuns
LootRoll.RunItems = ClassUtil.RunItems
LootRoll.RunStats = ClassUtil.RunStats

function LootRoll.WorldHistory()
  local h = EnsureHistoryTable()
  return (h and type(h.world) == "table") and h.world or {}
end

function LootRoll.ClearHistory()
  if not settings then return end
  local prev = settings.history
  ClassUtil.ClearRunCache()
  local inTracked, instanceName, mapID = InTrackedInstance()
  if inTracked then
    local started = Now()
    local id = NextRunID(prev, started)
    settings.history = {
      runId = id,
      nextRunSeq = runSeq,
      dungeon = instanceName,
      mapID = mapID,
      startedAt = started,
      groupMembers = CurrentGroupMembers(),
      items = {},
      runs = {},
      world = {},
    }
  else
    settings.history = { nextRunSeq = runSeq, items = {}, runs = {}, world = {} }
  end
  CoalesceSettingsRefresh()
end

function LootRoll.ResetPosition()
  if Helper.Frames and Helper.Frames.Reset then
    Helper.Frames.Reset("lootRoll")
  end
end

function Prev.FillPreviewSamples()
  local now = Clock()
  Prev.previewRolls = {
    {
      rollID = -1, preview = true,
      texture = "Interface\\Icons\\INV_Chest_Chain_07",
      name = "Tunic of Westfall",
      count = 1, quality = 3, bop = true,
      canNeed = true, canGreed = true,
      subline = "Leather  ·  Chest  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 60,
      votes = {
        { name = "Sir Cleavesalot", choice = "need", classFile = "WARRIOR" },
        { name = "Bubble Hearth", choice = "greed", classFile = "PALADIN" },
        { name = "Sheep Happens", choice = "greed", classFile = "MAGE" },
        { name = "Vanish Onpull", choice = "pass", classFile = "ROGUE" },
      },
    },
    {
      rollID = -2, preview = true,
      texture = "Interface\\Icons\\INV_Sword_04",
      name = "Cruel Barb",
      count = 1, quality = 3, bop = true,
      canNeed = true, canGreed = true,
      subline = "Sword  ·  One-Hand  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 52,
      votes = {
        { name = "Heal Ordeal", choice = "greed", classFile = "PRIEST" },
        { name = "Taunt Missington", choice = "greed", classFile = "WARRIOR" },
        { name = "Holy Moly", choice = "greed", classFile = "PRIEST" },
        { name = "Charge Nwipe", choice = "pass", classFile = "WARRIOR" },
      },
    },
    {
      rollID = -3, preview = true,
      texture = "Interface\\Icons\\INV_Jewelry_Ring_03",
      name = "Lavishly Jeweled Ring",
      count = 1, quality = 3, bop = true,
      canNeed = true, canGreed = true,
      subline = "Finger  ·  Bind on Pickup",
      durationMs = 60000, endClock = now + 44,
    },
    {
      rollID = -4, preview = true,
      texture = "Interface\\Icons\\INV_Scroll_03",
      name = "Pattern: Deviate Scale Belt",
      count = 1, quality = 2, bop = false,
      canNeed = true, canGreed = true,
      subline = "Leatherworking",
      durationMs = 60000, endClock = now + 38,
      votes = {
        { name = "Bubble Hearth", choice = "greed", classFile = "PALADIN" },
        { name = "Sir Cleavesalot", choice = "pass", classFile = "WARRIOR" },
        { name = "Vanish Onpull", choice = "pass", classFile = "ROGUE" },
      },
    },
  }
end

SetPref = function(key, value, label)
  if not settings then return end
  if Helper.Store and type(Helper.Store.Set) == "function" then
    local opts = (key == "buttonSize" or key == "maxVisible") and { coalesceKey = "lootRoll:" .. key } or nil
    Helper.Store.Set("lootRoll", key, value, label, opts)
  else
    settings[key] = value
  end
  LayoutCards()
end

function Prev.MakePreviewButton(parent, text, style, w, h)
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
  CardUI.SetSolid(b.bg, style == "primary" and 0.12 or 0.14, style == "primary" and 0.44 or 0.16, style == "primary" and 0.32 or 0.20, 0.96)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("CENTER")
  b.label:SetText(text)
  return b
end

function Prev.MakePreviewSlider(parent, labelText, low, high, step, onChange, defaultVal)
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
  if s.EnableMouseWheel then s:EnableMouseWheel(true) end

  local rail = s:CreateTexture(nil, "BACKGROUND")
  rail:SetPoint("LEFT", 6, 0); rail:SetPoint("RIGHT", -6, 0); rail:SetHeight(6)
  if W and W.Slice then
    W.Slice(rail, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(rail, .045, .049, .058, 1)
  else
    CardUI.SetSolid(rail, 0.06, 0.07, 0.09, 1)
  end

  local thumb = s:CreateTexture(nil, "OVERLAY")
  if W and W.MEDIA then
    thumb:SetTexture(W.MEDIA .. "circle.png")
    W.SetColor(thumb, .96, .98, .99, 1)
  else
    CardUI.SetSolid(thumb, 0.96, 0.98, 0.99, 1)
  end
  thumb:SetSize(14, 14)
  s:SetThumbTexture(thumb)

  local fill = s:CreateTexture(nil, "ARTWORK")
  if W and W.Slice then
    W.Slice(fill, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(fill, .16, .76, .52, 1)
  else
    CardUI.SetSolid(fill, 0.16, 0.76, 0.52, 1)
  end
  fill:SetPoint("LEFT", rail, "LEFT")
  fill:SetPoint("RIGHT", thumb, "CENTER")
  fill:SetHeight(6)

  local function applyPreviewVal(raw)
    local v = tonumber(raw)
    if not v then return end
    local snapped = math.max(low, math.min(high, low + math.floor(((v - low) / step) + 0.5) * step))
    s:SetValue(snapped)
    onChange(snapped)
  end

  s:SetScript("OnValueChanged", function(_, raw)
    if Prev.syncingBar then return end
    local v = tonumber(raw)
    if not v then return end
    local snapped = math.max(low, math.min(high, low + math.floor(((v - low) / step) + 0.5) * step))
    onChange(snapped)
  end)
  s:SetScript("OnMouseWheel", function(self, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local cur = tonumber(self:GetValue()) or low
    applyPreviewVal(cur + (delta > 0 and step or -step))
  end)
  s:SetScript("OnMouseUp", function(_, key)
    if key == "RightButton" and defaultVal ~= nil then
      applyPreviewVal(defaultVal)
    end
  end)

  holder.slider = s
  holder.valueText = valText
  return holder
end

SyncPreviewBar = function()
  if not Prev.previewBar then return end
  Prev.syncingBar = true
  local sz = ButtonSize()
  local mv = MaxVisible()
  local dir = GrowDirection()
  local hc = IsHighContrast()
  if math.abs((Prev.previewBar.sizeSlider.slider:GetValue() or 0) - sz) > 0.01 then
    Prev.previewBar.sizeSlider.slider:SetValue(sz)
  end
  Prev.previewBar.sizeSlider.valueText:SetText(("%dpx"):format(sz))
  if math.abs((Prev.previewBar.maxSlider.slider:GetValue() or 0) - mv) > 0.01 then
    Prev.previewBar.maxSlider.slider:SetValue(mv)
  end
  Prev.previewBar.maxSlider.valueText:SetText(tostring(mv))
  Prev.previewBar.growBtn.label:SetText(dir == "down" and "Stack: Down" or "Stack: Up")
  if Prev.previewBar.contrastBtn then
    Prev.previewBar.contrastBtn.label:SetText(hc and "Style: High Contrast" or "Style: Modern")
    if Helper.Widgets and Helper.Widgets.Style then
      Helper.Widgets.Style(Prev.previewBar.contrastBtn, hc and "info" or nil)
    end
  end
  if #Prev.previewRolls == 0 then
    Prev.previewBar.hint:SetText("All 4 sample rolls finished — click Refill to test again or Done to return.")
  else
    Prev.previewBar.hint:SetText("Drag any roll card to move · Toggle Modern / High Contrast live · Esc closes")
  end
  Prev.syncingBar = false
end

function Prev.EnsurePreviewBar()
  if Prev.previewBar then return Prev.previewBar end
  local W = Helper.Widgets
  local bar = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollPreviewBar", UIParent)
  bar:SetFrameStrata("FULLSCREEN_DIALOG")
  bar:SetSize(640, 122)
  bar:SetPoint("TOP", UIParent, "TOP", 0, -28)
  bar:SetMovable(true)
  bar:SetClampedToScreen(true)
  bar:EnableMouse(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", function(self)
    self.moving = true
    self:StartMoving()
  end)
  bar:SetScript("OnDragStop", function(self)
    if self.moving then
      self.moving = nil
      self:StopMovingOrSizing()
    end
  end)

  if W and W.Shadow and W.Surface then
    W.Shadow(bar, 14, 0.52)
    W.Surface(bar, "lg", W.colors.window, W.colors.accentBorder, "BACKGROUND", -2)
  else
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    CardUI.SetSolid(bar.bg, 0.055, 0.059, 0.068, 0.98)
    CardUI.MakeBorder(bar, 2)(0.22, 0.84, 0.62, 0.85)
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

  local doneBtn = Prev.MakePreviewButton(bar, "Done", "primary", 64, 26)
  doneBtn:SetPoint("TOPRIGHT", -14, -12)
  doneBtn:SetScript("OnClick", function() LootRoll.HidePreview() end)
  bar.doneBtn = doneBtn

  local resetBtn = Prev.MakePreviewButton(bar, "Reset pos", nil, 76, 26)
  resetBtn:SetPoint("RIGHT", doneBtn, "LEFT", -6, 0)
  resetBtn:SetScript("OnClick", function() LootRoll.ResetPosition() end)
  bar.resetBtn = resetBtn

  local refillBtn = Prev.MakePreviewButton(bar, "Refill", nil, 56, 26)
  refillBtn:SetPoint("RIGHT", resetBtn, "LEFT", -6, 0)
  refillBtn:SetScript("OnClick", function()
    Prev.FillPreviewSamples()
    LayoutCards()
    SyncPreviewBar()
  end)
  bar.refillBtn = refillBtn

  local growBtn = Prev.MakePreviewButton(bar, "Stack: Up", nil, 88, 26)
  growBtn:SetPoint("RIGHT", refillBtn, "LEFT", -6, 0)
  growBtn:SetScript("OnClick", function()
    local nextDir = GrowDirection() == "down" and "up" or "down"
    SetPref("growDirection", nextDir, "Stack direction")
    SyncPreviewBar()
  end)
  bar.growBtn = growBtn

  local contrastBtn = Prev.MakePreviewButton(bar, "Style: Modern", nil, 134, 26)
  contrastBtn:SetPoint("RIGHT", growBtn, "LEFT", -6, 0)
  contrastBtn:SetScript("OnClick", function()
    SetPref("highContrast", not IsHighContrast(), "High-contrast mode")
    SyncPreviewBar()
  end)
  bar.contrastBtn = contrastBtn

  local sizeSlider = Prev.MakePreviewSlider(bar, "Roll button size", MIN_BTN_SIZE, MAX_BTN_SIZE, 4, function(val)
    if val ~= ButtonSize() then
      SetPref("buttonSize", val, "Roll button size")
    end
    if Prev.previewBar then Prev.previewBar.sizeSlider.valueText:SetText(("%dpx"):format(val)) end
  end, 48)
  sizeSlider:SetPoint("BOTTOMLEFT", 16, 12)
  sizeSlider:SetWidth(292)
  bar.sizeSlider = sizeSlider

  local maxSlider = Prev.MakePreviewSlider(bar, "Visible roll cards", MIN_VISIBLE, MAX_VISIBLE, 1, function(val)
    if val ~= MaxVisible() then
      SetPref("maxVisible", val, "Visible roll cards")
    end
    if Prev.previewBar then Prev.previewBar.maxSlider.valueText:SetText(tostring(val)) end
  end, 3)
  maxSlider:SetPoint("BOTTOMRIGHT", -16, 12)
  maxSlider:SetWidth(292)
  bar.maxSlider = maxSlider

  bar:Hide()
  bar:SetScript("OnHide", function(self)
    if self.moving then
      self.moving = nil
      self:StopMovingOrSizing()
    end
    if not Prev.hidingPreviewBar and Prev.previewActive then
      LootRoll.HidePreview()
    end
  end)
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, APP_FRAME_PREFIX .. "LootRollPreviewBar")
  end
  Prev.previewBar = bar
  return bar
end

function LootRoll.IsPreviewing()
  return Prev.previewActive == true or #Prev.previewRolls > 0
end

function LootRoll.HidePreview(skipCallback)
  if not Prev.previewActive and #Prev.previewRolls == 0 then return end
  Prev.previewActive = false
  for i = #Prev.previewRolls, 1, -1 do Prev.previewRolls[i] = nil end
  if Prev.previewBar and Prev.previewBar:IsShown() then
    Prev.hidingPreviewBar = true
    Prev.previewBar:Hide()
    Prev.hidingPreviewBar = false
  end
  LayoutCards()
  local cb = Prev.previewStopCallback
  Prev.previewStopCallback = nil
  if not skipCallback and type(cb) == "function" then
    pcall(cb)
  end
  CoalesceSettingsRefresh()
end

function LootRoll.Preview(onStop)
  if #activeRolls > 0 then
    Helper.Print("Cannot preview while live loot rolls are open.")
    return false
  end
  Prev.previewActive = true
  Prev.previewStopCallback = type(onStop) == "function" and onStop or nil
  Prev.FillPreviewSamples()
  LayoutCards()
  Prev.EnsurePreviewBar()
  SyncPreviewBar()
  Prev.previewBar:Show()
  CoalesceSettingsRefresh()
  return true
end

-- Pop-out Auto-roll Rules Manager (O(1) 10-row pagination, Search, Filters, Bag/History pickers) ----------

RulesUI.RULES_PAGE_SIZE = 10
RulesUI.rulesWin = nil
RulesUI.rulesFilter = "all"     -- "all" | "greed" | "pass"
RulesUI.rulesSearch = ""
RulesUI.rulesPage = 1
RulesUI.rulesPicker = nil       -- nil | "bags" | "history"
RulesUI.rulesConfirmClear = false
RulesUI.rulesCurrentMatches = {}

function RulesUI.StyleMgrButton(btn, active, danger)
  local W = Helper.Widgets
  if W and W.Style then
    W.Style(btn, danger and "danger" or (active and "primary" or nil))
    return
  end
  if btn.bg then
    if danger then
      CardUI.SetSolid(btn.bg, 0.34, 0.10, 0.12, 0.96)
    elseif active then
      CardUI.SetSolid(btn.bg, 0.10, 0.32, 0.24, 0.96)
    else
      CardUI.SetSolid(btn.bg, 0.12, 0.14, 0.18, 0.96)
    end
  end
end

function RulesUI.MakeMgrButton(parent, text, style, w, h)
  local W = Helper.Widgets
  local btn
  if W and W.Button then
    btn = W.Button(parent, text, style)
  else
    btn = CreateFrame("Button", nil, parent)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    CardUI.SetSolid(btn.bg, 0.12, 0.14, 0.18, 0.96)
    btn.setBorder = CardUI.MakeBorder(btn, 1)
    btn.setBorder(1, 1, 1, 0.18)
    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text or "")
  end
  btn:SetSize(w, h)
  return btn
end

function RulesUI.MatchesSearch(name, label, itemID, needle)
  if needle == "" then return true end
  if tostring(itemID or ""):find(needle, 1, true) then return true end
  local plain = (type(label) == "string" and (label:match("|h%[(.-)%]|h") or label)) or name or ""
  if plain:lower():find(needle, 1, true) then return true end
  if type(name) == "string" and name:lower():find(needle, 1, true) then return true end
  return false
end

function RulesUI.BuildPickerEntries(kind)
  local list = {}
  if kind == "bags" then
    for id, link in pairs(LootRoll.BagItems()) do
      local plain = link:match("|h%[(.-)%]|h") or link
      local icon = (C_Item and type(C_Item.GetItemIconByID) == "function" and Read(C_Item.GetItemIconByID, id))
        or C.FALLBACK_ICON
      list[#list + 1] = { itemID = id, name = plain, label = link, sort = plain:lower(), icon = icon }
    end
    table.sort(list, function(a, b)
      if a.sort ~= b.sort then return a.sort < b.sort end
      return a.itemID < b.itemID
    end)
  elseif kind == "history" then
    for _, item in ipairs(LootRoll.HistoryItems()) do
      local plain = item.link:match("|h%[(.-)%]|h") or item.name or ("Item #" .. tostring(item.itemID))
      list[#list + 1] = {
        itemID = item.itemID,
        name = plain,
        label = item.link,
        sort = plain:lower(),
        icon = item.icon or C.FALLBACK_ICON,
      }
    end
  end
  return list
end

function RulesUI.RefreshRulesManagerUI()
  if not (RulesUI.rulesWin and RulesUI.rulesWin:IsShown()) then return end
  local allRules = LootRoll.AutoRules()
  local totalCount, greedCount, passCount = #allRules, 0, 0
  for i = 1, totalCount do
    if allRules[i].action == "greed" then greedCount = greedCount + 1
    elseif allRules[i].action == "pass" then passCount = passCount + 1 end
  end

  RulesUI.rulesWin.subtitle:SetText(("Per-character  ·  %d saved (%d Greed  ·  %d Pass)"):format(
    totalCount, greedCount, passCount))

  RulesUI.rulesWin.allPill.label:SetText(("All (%d)"):format(totalCount))
  RulesUI.rulesWin.greedPill.label:SetText(("Greed (%d)"):format(greedCount))
  RulesUI.rulesWin.passPill.label:SetText(("Pass (%d)"):format(passCount))
  RulesUI.StyleMgrButton(RulesUI.rulesWin.allPill, RulesUI.rulesPicker == nil and RulesUI.rulesFilter == "all", false)
  RulesUI.StyleMgrButton(RulesUI.rulesWin.greedPill, RulesUI.rulesPicker == nil and RulesUI.rulesFilter == "greed", false)
  RulesUI.StyleMgrButton(RulesUI.rulesWin.passPill, RulesUI.rulesPicker == nil and RulesUI.rulesFilter == "pass", false)

  RulesUI.rulesWin.pickBagsBtn.label:SetText(RulesUI.rulesPicker == "bags" and "Back to rules" or "+ From bags")
  RulesUI.rulesWin.pickHistBtn.label:SetText(RulesUI.rulesPicker == "history" and "Back to rules" or "+ From history")
  RulesUI.StyleMgrButton(RulesUI.rulesWin.pickBagsBtn, RulesUI.rulesPicker == "bags", false)
  RulesUI.StyleMgrButton(RulesUI.rulesWin.pickHistBtn, RulesUI.rulesPicker == "history", false)

  local needle = (RulesUI.rulesSearch or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  local source = RulesUI.rulesPicker and RulesUI.BuildPickerEntries(RulesUI.rulesPicker) or allRules
  local matches = {}
  for i = 1, #source do
    local rec = source[i]
    local filterOk = (RulesUI.rulesPicker ~= nil) or (RulesUI.rulesFilter == "all") or (rec.action == RulesUI.rulesFilter)
    if filterOk and RulesUI.MatchesSearch(rec.name, rec.label, rec.itemID, needle) then
      matches[#matches + 1] = rec
    end
  end
  RulesUI.rulesCurrentMatches = matches

  local totalPages = math.max(1, math.ceil(#matches / RulesUI.RULES_PAGE_SIZE))
  if RulesUI.rulesPage > totalPages then RulesUI.rulesPage = totalPages end
  if RulesUI.rulesPage < 1 then RulesUI.rulesPage = 1 end

  local startIdx = (RulesUI.rulesPage - 1) * RulesUI.RULES_PAGE_SIZE + 1
  local inPicker = RulesUI.rulesPicker ~= nil
  for i = 1, RulesUI.RULES_PAGE_SIZE do
    local row = RulesUI.rulesWin.rows[i]
    local rec = matches[startIdx + i - 1]
    if rec then
      row.record = rec
      row.icon:SetTexture(rec.icon or C.FALLBACK_ICON)
      row.name:SetText(rec.label or rec.name)
      if inPicker then
        row.modeBtn:Hide()
        row.removeBtn:Hide()
        row.addGreedBtn:Show()
        row.addPassBtn:Show()
      else
        row.addGreedBtn:Hide()
        row.addPassBtn:Hide()
        row.modeBtn:Show()
        row.removeBtn:Show()
        local isGreed = rec.action == "greed"
        row.modeBtn.label:SetText(isGreed and "Greed" or "Pass")
        if row.modeBtn.label.SetTextColor then
          if isGreed then
            row.modeBtn.label:SetTextColor(1.0, 0.86, 0.34, 1)
          else
            row.modeBtn.label:SetTextColor(0.98, 0.48, 0.50, 1)
          end
        end
      end
      row:Show()
    else
      row.record = nil
      row:Hide()
    end
  end

  if #matches == 0 then
    if inPicker then
      RulesUI.rulesWin.emptyText:SetText(RulesUI.rulesPicker == "bags"
        and "No unconfigured items found in your bags."
        or "No unconfigured items found in your recent roll history.")
    elseif totalCount == 0 then
      RulesUI.rulesWin.emptyText:SetText("No auto-roll rules yet. Shift-click Auto (Greed) or Alt-click Auto (Pass) on any roll card, drop an item above, or pick from bags/history.")
    else
      RulesUI.rulesWin.emptyText:SetText("No rules match your current search or filter.")
    end
    RulesUI.rulesWin.emptyText:Show()
  else
    RulesUI.rulesWin.emptyText:Hide()
  end

  local canClear = (not inPicker) and (#matches > 0)
  RulesUI.rulesWin.clearBtn:SetShown(not inPicker)
  if RulesUI.rulesWin.clearBtn.SetEnabled then RulesUI.rulesWin.clearBtn:SetEnabled(canClear) end
  RulesUI.rulesWin.clearBtn:SetAlpha(canClear and 1 or 0.42)
  if RulesUI.rulesConfirmClear and canClear then
    RulesUI.rulesWin.clearBtn.label:SetText("Confirm clear?")
    RulesUI.StyleMgrButton(RulesUI.rulesWin.clearBtn, false, true)
  else
    RulesUI.rulesConfirmClear = false
    local filtered = (RulesUI.rulesFilter ~= "all") or (needle ~= "")
    RulesUI.rulesWin.clearBtn.label:SetText(filtered and ("Clear shown (%d)"):format(#matches) or "Clear all")
    RulesUI.StyleMgrButton(RulesUI.rulesWin.clearBtn, false, false)
  end

  RulesUI.rulesWin.pageText:SetText(("Page %d / %d"):format(RulesUI.rulesPage, totalPages))
  local hasPrev = RulesUI.rulesPage > 1
  local hasNext = RulesUI.rulesPage < totalPages
  if RulesUI.rulesWin.prevBtn.SetEnabled then RulesUI.rulesWin.prevBtn:SetEnabled(hasPrev) end
  if RulesUI.rulesWin.nextBtn.SetEnabled then RulesUI.rulesWin.nextBtn:SetEnabled(hasNext) end
  RulesUI.rulesWin.prevBtn:SetAlpha(hasPrev and 1 or 0.42)
  RulesUI.rulesWin.nextBtn:SetAlpha(hasNext and 1 or 0.42)
end

RulesUI.RULES_MANAGER_STRATA = "FULLSCREEN_DIALOG"

function RulesUI.EnsureRulesManager()
  if RulesUI.rulesWin then return RulesUI.rulesWin end
  local W = Helper.Widgets
  local win = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollRulesWindow", UIParent)
  win:SetSize(560, 560)
  win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  win:SetFrameStrata(RulesUI.RULES_MANAGER_STRATA)
  win:SetToplevel(true)
  win:SetFrameLevel(20)
  win:EnableMouse(true)
  if win.EnableMouseWheel then win:EnableMouseWheel(true) end
  win:SetScript("OnMouseWheel", function(_, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local step = (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true) and 5 or 1
    local totalPages = math.max(1, math.ceil(#RulesUI.rulesCurrentMatches / RulesUI.RULES_PAGE_SIZE))
    local nextPage = delta < 0 and math.min(totalPages, RulesUI.rulesPage + step) or math.max(1, RulesUI.rulesPage - step)
    if nextPage ~= RulesUI.rulesPage then
      RulesUI.rulesPage = nextPage
      RulesUI.rulesConfirmClear = false
      RulesUI.RefreshRulesManagerUI()
    end
  end)
  win:SetMovable(true)
  win:SetClampedToScreen(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", function(self)
    if Blizz.IsProtectedInCombat(self) then return end
    self.moving = true
    self:StartMoving()
  end)
  win:SetScript("OnDragStop", function(self)
    if not self.moving then return end
    self.moving = nil
    if not Blizz.IsProtectedInCombat(self) then self:StopMovingOrSizing() end
  end)
  win:SetScript("OnHide", function(self)
    if self.moving then
      self.moving = nil
      if not Blizz.IsProtectedInCombat(self) then self:StopMovingOrSizing() end
    end
    RulesUI.rulesConfirmClear = false
    local explicit = self._explicitClose
    self._explicitClose = nil
    local closedAt = Clock()
    if not explicit and (RulesUI.rulesSearch or "") ~= "" then
      local keepOver = self._openedOverSettings
      RulesUI.rulesSearch = ""
      RulesUI.rulesPage = 1
      if win.searchBox and win.searchBox.SetText then win.searchBox:SetText("") end
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = (type(getfenv) == "function" and getfenv(1) or _G)[APP_FRAME_PREFIX .. "SettingsWindow"]
          if keepOver and sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
            if Helper.OpenSettings then Helper.OpenSettings() end
          end
          self._openedOverSettings = keepOver
          self:Show()
          if self.Raise then self:Raise() end
          RulesUI.RefreshRulesManagerUI()
        end)
      end
      return
    end
    if self._openedOverSettings then
      self._openedOverSettings = nil
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = (type(getfenv) == "function" and getfenv(1) or _G)[APP_FRAME_PREFIX .. "SettingsWindow"]
          if sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
            if Helper.OpenSettings then Helper.OpenSettings() end
          end
        end)
      end
    end
  end)

  if W and W.Shadow then W.Shadow(win, 18, 0.58) end
  if W and W.Surface then
    W.Surface(win, "lg", W.colors.window, W.colors.borderStrong, "BACKGROUND", -1)
    if W.TopSheen then W.TopSheen(win, 0.03) end
  else
    local bg = win:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    CardUI.SetSolid(bg, 0.05, 0.06, 0.08, 0.98)
    CardUI.MakeBorder(win, 1)(1, 1, 1, 0.18)
  end

  if W and W.IconBadge then
    local badge = W.IconBadge(win, "Interface\\Icons\\INV_Misc_Dice_01", 20, 32)
    badge:SetPoint("TOPLEFT", 16, -12)
  else
    local icon = win:CreateTexture(nil, "ARTWORK")
    icon:SetSize(32, 32)
    icon:SetPoint("TOPLEFT", 16, -12)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Dice_01")
  end

  local closeBtn = RulesUI.MakeMgrButton(win, "X", nil, 26, 26)
  closeBtn:SetPoint("TOPRIGHT", -14, -14)
  closeBtn:SetScript("OnClick", function() win._explicitClose = true; win:Hide() end)
  win.closeBtn = closeBtn

  win.title = (W and W.Font) and W.Font(win, "h1") or win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  win.title:SetPoint("TOPLEFT", 56, -12)
  win.title:SetPoint("TOPRIGHT", -50, -12)
  win.title:SetHeight(18)
  win.title:SetJustifyH("LEFT")
  if win.title.SetWordWrap then win.title:SetWordWrap(false) end
  win.title:SetText("Auto-roll rules")

  win.subtitle = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.subtitle:SetPoint("TOPLEFT", 56, -32)
  win.subtitle:SetPoint("TOPRIGHT", -50, -32)
  win.subtitle:SetHeight(14)
  win.subtitle:SetJustifyH("LEFT")
  if win.subtitle.SetWordWrap then win.subtitle:SetWordWrap(false) end

  local hdrLine = win:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(hdrLine, 1, 1, 1, 0.08)
  hdrLine:SetPoint("TOPLEFT", 16, -54)
  hdrLine:SetPoint("TOPRIGHT", -16, -54)
  hdrLine:SetHeight(1)

  -- Row 1: Search box + All / Greed / Pass filter pills
  local function cycleRulesPill(_, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local order = { "all", "greed", "pass" }
    local idx = 1
    for i = 1, #order do if order[i] == RulesUI.rulesFilter then idx = i; break end end
    local nextIdx = math.max(1, math.min(#order, idx + (delta < 0 and 1 or -1)))
    if nextIdx ~= idx or RulesUI.rulesPicker ~= nil then
      RulesUI.rulesPicker = nil
      RulesUI.rulesFilter = order[nextIdx]
      RulesUI.rulesPage = 1
      RulesUI.rulesConfirmClear = false
      RulesUI.RefreshRulesManagerUI()
    end
  end

  win.passPill = RulesUI.MakeMgrButton(win, "Pass (0)", nil, 78, 28)
  win.passPill:SetPoint("TOPRIGHT", -16, -64)
  win.passPill:SetScript("OnClick", function()
    RulesUI.rulesPicker = nil; RulesUI.rulesFilter = "pass"; RulesUI.rulesPage = 1; RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end)

  win.greedPill = RulesUI.MakeMgrButton(win, "Greed (0)", nil, 84, 28)
  win.greedPill:SetPoint("TOPRIGHT", win.passPill, "TOPLEFT", -6, 0)
  win.greedPill:SetScript("OnClick", function()
    RulesUI.rulesPicker = nil; RulesUI.rulesFilter = "greed"; RulesUI.rulesPage = 1; RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end)

  win.allPill = RulesUI.MakeMgrButton(win, "All (0)", nil, 74, 28)
  win.allPill:SetPoint("TOPRIGHT", win.greedPill, "TOPLEFT", -6, 0)
  win.allPill:SetScript("OnClick", function()
    RulesUI.rulesPicker = nil; RulesUI.rulesFilter = "all"; RulesUI.rulesPage = 1; RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end)

  for _, pill in ipairs({ win.allPill, win.greedPill, win.passPill }) do
    if pill.EnableMouseWheel then pill:EnableMouseWheel(true) end
    pill:SetScript("OnMouseWheel", cycleRulesPill)
  end

  local searchBox
  if W and W.Input then
    searchBox = W.Input(win, APP_FRAME_PREFIX .. "LootRollRulesSearch", "Search by name or item ID...")
  else
    searchBox = CreateFrame("EditBox", APP_FRAME_PREFIX .. "LootRollRulesSearch", win)
    if searchBox.SetAutoFocus then searchBox:SetAutoFocus(false) end
    local sbg = searchBox:CreateTexture(nil, "BACKGROUND")
    sbg:SetAllPoints()
    CardUI.SetSolid(sbg, 0.08, 0.09, 0.11, 0.96)
  end
  searchBox:SetPoint("TOPLEFT", 16, -64)
  searchBox:SetPoint("TOPRIGHT", win.allPill, "TOPLEFT", -8, 0)
  searchBox:SetHeight(28)
  local onSearchChange = function(self)
    RulesUI.rulesSearch = (self.GetText and self:GetText()) or ""
    RulesUI.rulesPage = 1
    RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end
  if searchBox.HookScript then
    searchBox:HookScript("OnTextChanged", onSearchChange)
  else
    searchBox:SetScript("OnTextChanged", onSearchChange)
  end
  searchBox.onClear = function()
    RulesUI.rulesSearch = ""
    RulesUI.rulesPage = 1
    RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end
  win.searchBox = searchBox

  -- Row 2: Add strip (Drop target + From bags + From history)
  win.pickHistBtn = RulesUI.MakeMgrButton(win, "+ From history", nil, 116, 28)
  win.pickHistBtn:SetPoint("TOPRIGHT", -16, -100)
  win.pickHistBtn:SetScript("OnClick", function()
    if RulesUI.rulesPicker == "history" then RulesUI.rulesPicker = nil else RulesUI.rulesPicker = "history" end
    RulesUI.rulesPage = 1; RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end)

  win.pickBagsBtn = RulesUI.MakeMgrButton(win, "+ From bags", nil, 104, 28)
  win.pickBagsBtn:SetPoint("TOPRIGHT", win.pickHistBtn, "TOPLEFT", -6, 0)
  win.pickBagsBtn:SetScript("OnClick", function()
    if RulesUI.rulesPicker == "bags" then RulesUI.rulesPicker = nil else RulesUI.rulesPicker = "bags" end
    RulesUI.rulesPage = 1; RulesUI.rulesConfirmClear = false
    RulesUI.RefreshRulesManagerUI()
  end)

  local drop = CreateFrame("Button", nil, win)
  drop:SetPoint("TOPLEFT", 16, -100)
  drop:SetPoint("TOPRIGHT", win.pickBagsBtn, "TOPLEFT", -8, 0)
  drop:SetHeight(28)
  if W and W.Surface then
    W.Surface(drop, "md", { 0.068, 0.074, 0.088, 1 }, W.colors.accentBorder)
    if W.Highlight then W.Highlight(drop, "md") end
  else
    local dbg = drop:CreateTexture(nil, "BACKGROUND")
    dbg:SetAllPoints()
    CardUI.SetSolid(dbg, 0.07, 0.08, 0.10, 0.96)
    CardUI.MakeBorder(drop, 1)(0.20, 0.80, 0.56, 0.55)
  end
  drop.label = (W and W.Font) and W.Font(drop, "dim") or drop:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  drop.label:SetPoint("LEFT", 10, 0)
  drop.label:SetPoint("RIGHT", -10, 0)
  drop.label:SetHeight(16)
  drop.label:SetJustifyH("LEFT")
  if drop.label.SetWordWrap then drop.label:SetWordWrap(false) end
  drop.label:SetText("Drop a bag item here — or Alt-click items in bags")
  drop:SetScript("OnReceiveDrag", function(self)
    self._lastDropAt = Clock()
    LootRoll.DropBagItem("greed")
  end)
  drop:SetScript("OnClick", function(self)
    if self._lastDropAt and (Clock() - self._lastDropAt) < 0.15 then return end
    if GetCursorInfo and GetCursorInfo() == "item" then
      self._lastDropAt = Clock()
      LootRoll.DropBagItem("greed")
    end
  end)
  win.dropZone = drop

  -- Main list: strictly 10 pre-allocated pooled rows (O(1) widgets for any number of rules!)
  win.rows = {}
  for i = 1, RulesUI.RULES_PAGE_SIZE do
    local row = CreateFrame("Button", nil, win)
    if row.RegisterForClicks then row:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    local rowTop = -136 - (i - 1) * 36
    row:SetPoint("TOPLEFT", 16, rowTop)
    row:SetPoint("TOPRIGHT", -16, rowTop)
    row:SetHeight(36)
    row:EnableMouse(true)
    row:SetScript("OnClick", function(self, mouseBtn)
      local rec = self.record
      if not rec then return end
      local pureAlt = mouseBtn == "LeftButton"
        and (type(IsAltKeyDown) == "function" and IsAltKeyDown() == true)
        and not (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true)
        and not (type(IsControlKeyDown) == "function" and IsControlKeyDown() == true)
      if mouseBtn == "LeftButton" and not pureAlt and Helper.Manager and Helper.Manager.HandleModifiedRowClick
          and Helper.Manager.HandleModifiedRowClick(rec) then
        return
      end
      if (mouseBtn == "RightButton" or pureAlt) and rec.itemID then
        RulesUI.rulesConfirmClear = false
        local nextAction = (RulesUI.rulesPicker ~= nil) and "greed" or (rec.action == "greed" and "pass" or "greed")
        local label = (RulesUI.rulesPicker ~= nil) and "Always Greed item" or "Toggle auto-roll rule"
        local run = function() LootRoll.SetAutoRule(rec.itemID, nextAction, rec.label or rec.name) end
        if Helper.Store and type(Helper.Store.Edit) == "function" then
          Helper.Store.Edit("lootRoll", label, run)
        else
          run()
        end
        RulesUI.RefreshRulesManagerUI()
      end
    end)

    local div = row:CreateTexture(nil, "BACKGROUND")
    CardUI.SetSolid(div, 1, 1, 1, 0.065)
    div:SetPoint("BOTTOMLEFT", 0, 0)
    div:SetPoint("BOTTOMRIGHT", 0, 0)
    div:SetHeight(1)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 4, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.removeBtn = RulesUI.MakeMgrButton(row, "Remove", nil, 68, 26)
    row.removeBtn:SetPoint("RIGHT", 0, 0)
    row.removeBtn:SetScript("OnClick", function()
      local rec = row.record
      if not rec then return end
      RulesUI.rulesConfirmClear = false
      local run = function() LootRoll.SetAutoRule(rec.itemID, nil) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("lootRoll", "Remove auto-roll rule", run)
      else
        run()
      end
      RulesUI.RefreshRulesManagerUI()
    end)

    row.modeBtn = RulesUI.MakeMgrButton(row, "Greed", nil, 74, 26)
    row.modeBtn:SetPoint("RIGHT", row.removeBtn, "LEFT", -6, 0)
    row.modeBtn:SetScript("OnClick", function()
      local rec = row.record
      if not rec then return end
      RulesUI.rulesConfirmClear = false
      local nextAction = rec.action == "greed" and "pass" or "greed"
      local run = function() LootRoll.SetAutoRule(rec.itemID, nextAction, rec.label or rec.name) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("lootRoll", "Toggle auto-roll rule", run)
      else
        run()
      end
      RulesUI.RefreshRulesManagerUI()
    end)

    row.addPassBtn = RulesUI.MakeMgrButton(row, "+ Pass", nil, 68, 26)
    row.addPassBtn:SetPoint("RIGHT", 0, 0)
    if row.addPassBtn.label and row.addPassBtn.label.SetTextColor then
      row.addPassBtn.label:SetTextColor(0.98, 0.48, 0.50, 1)
    end
    row.addPassBtn:SetScript("OnClick", function()
      local rec = row.record
      if not rec then return end
      local run = function() LootRoll.SetAutoRule(rec.itemID, "pass", rec.label or rec.name) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("lootRoll", "Always Pass item", run)
      else
        run()
      end
      RulesUI.RefreshRulesManagerUI()
    end)
    row.addPassBtn:Hide()

    row.addGreedBtn = RulesUI.MakeMgrButton(row, "+ Greed", nil, 74, 26)
    row.addGreedBtn:SetPoint("RIGHT", row.addPassBtn, "LEFT", -6, 0)
    if row.addGreedBtn.label and row.addGreedBtn.label.SetTextColor then
      row.addGreedBtn.label:SetTextColor(1.0, 0.86, 0.34, 1)
    end
    row.addGreedBtn:SetScript("OnClick", function()
      local rec = row.record
      if not rec then return end
      local run = function() LootRoll.SetAutoRule(rec.itemID, "greed", rec.label or rec.name) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("lootRoll", "Always Greed item", run)
      else
        run()
      end
      RulesUI.RefreshRulesManagerUI()
    end)
    row.addGreedBtn:Hide()

    row.name = (W and W.Font) and W.Font(row, "body") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.name:SetPoint("LEFT", 34, 0)
    row.name:SetPoint("RIGHT", -156, 0)
    row.name:SetHeight(18)
    row.name:SetJustifyH("LEFT")
    if row.name.SetWordWrap then row.name:SetWordWrap(false) end

    row:SetScript("OnEnter", function(self)
      local rec = self.record
      if not (GameTooltip and rec) then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local shown = false
      if type(rec.label) == "string" and rec.label:find("|Hitem:", 1, true) and type(GameTooltip.SetHyperlink) == "function" then
        shown = pcall(GameTooltip.SetHyperlink, GameTooltip, rec.label)
      elseif type(GameTooltip.SetItemByID) == "function" then
        shown = pcall(GameTooltip.SetItemByID, GameTooltip, rec.itemID)
      end
      if not shown then GameTooltip:SetText(rec.name or ("Item #" .. tostring(rec.itemID)), 1, 1, 1) end
      if rec.action then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(rec.action == "greed" and "Auto-roll rule: Always Greed" or "Auto-roll rule: Always Pass",
          rec.action == "greed" and 1.0 or 0.96, rec.action == "greed" and 0.84 or 0.42, rec.action == "greed" and 0.28 or 0.44)
      end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function(self)
      if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)

    row:Hide()
    win.rows[i] = row
  end

  win.emptyText = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.emptyText:SetPoint("TOPLEFT", 32, -260)
  win.emptyText:SetPoint("TOPRIGHT", -32, -260)
  win.emptyText:SetHeight(48)
  win.emptyText:SetJustifyH("CENTER")
  if win.emptyText.SetWordWrap then win.emptyText:SetWordWrap(true) end
  win.emptyText:Hide()

  -- Footer: 2-click Clear all + Pagination (< Prev | Page X / Y | Next >)
  local ftrLine = win:CreateTexture(nil, "ARTWORK")
  CardUI.SetSolid(ftrLine, 1, 1, 1, 0.08)
  ftrLine:SetPoint("TOPLEFT", 16, -508)
  ftrLine:SetPoint("TOPRIGHT", -16, -508)
  ftrLine:SetHeight(1)

  win.clearBtn = RulesUI.MakeMgrButton(win, "Clear all", nil, 120, 26)
  win.clearBtn:SetPoint("BOTTOMLEFT", 16, 14)
  win.clearBtn:SetScript("OnClick", function()
    if RulesUI.rulesPicker ~= nil or #RulesUI.rulesCurrentMatches == 0 then return end
    if not RulesUI.rulesConfirmClear then
      RulesUI.rulesConfirmClear = true
      RulesUI.RefreshRulesManagerUI()
      return
    end
    RulesUI.rulesConfirmClear = false
    local toDelete = {}
    for i = 1, #RulesUI.rulesCurrentMatches do toDelete[i] = RulesUI.rulesCurrentMatches[i].itemID end
    local clearFn = function()
      local rules = EnsureAutoRules()
      if not rules then return end
      for i = 1, #toDelete do rules[toDelete[i]] = nil end
      LayoutCards()
      CoalesceSettingsRefresh()
    end
    if Helper.Store and type(Helper.Store.Edit) == "function" then
      Helper.Store.Edit("lootRoll", "Clear auto-roll rules", clearFn)
    else
      clearFn()
    end
    RulesUI.RefreshRulesManagerUI()
  end)

  win.nextBtn = RulesUI.MakeMgrButton(win, "Next >", nil, 68, 26)
  win.nextBtn:SetPoint("BOTTOMRIGHT", -16, 14)
  win.nextBtn:SetScript("OnClick", function()
    RulesUI.rulesConfirmClear = false
    RulesUI.rulesPage = RulesUI.rulesPage + 1
    RulesUI.RefreshRulesManagerUI()
  end)

  win.pageBtn = CreateFrame("Button", nil, win)
  win.pageBtn:SetPoint("RIGHT", win.nextBtn, "LEFT", -8, 0)
  win.pageBtn:SetSize(88, 26)
  if win.pageBtn.RegisterForClicks then win.pageBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  win.pageBtn:SetScript("OnClick", function(_, mouseBtn)
    if mouseBtn == "RightButton" and RulesUI.rulesPage ~= 1 then
      RulesUI.rulesConfirmClear = false
      RulesUI.rulesPage = 1
      RulesUI.RefreshRulesManagerUI()
    end
  end)
  win.pageBtn:SetScript("OnEnter", function(self)
    if not GameTooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Page navigation", 1, 1, 1)
    GameTooltip:AddLine("Mouse wheel: flip pages · Shift-wheel: jump 5 pages · Right-click: jump to Page 1.", .78, .84, .90, true)
    GameTooltip:Show()
  end)
  win.pageBtn:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)

  win.pageText = (W and W.Font) and W.Font(win.pageBtn, "small") or win.pageBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.pageText:SetPoint("LEFT", 0, 0)
  win.pageText:SetPoint("RIGHT", 0, 0)
  win.pageText:SetHeight(20)
  win.pageText:SetJustifyH("CENTER")

  win.prevBtn = RulesUI.MakeMgrButton(win, "< Prev", nil, 68, 26)
  win.prevBtn:SetPoint("RIGHT", win.pageBtn, "LEFT", -8, 0)
  win.prevBtn:SetScript("OnClick", function()
    RulesUI.rulesConfirmClear = false
    RulesUI.rulesPage = math.max(1, RulesUI.rulesPage - 1)
    RulesUI.RefreshRulesManagerUI()
  end)

  win:Hide()
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, APP_FRAME_PREFIX .. "LootRollRulesWindow")
  end
  RulesUI.rulesWin = win
  return win
end

function LootRoll.OpenRulesManager(tab)
  local win = RulesUI.EnsureRulesManager()
  if not win then return nil end
  if Helper.Store and Helper.Store.EnsureVisit then Helper.Store.EnsureVisit() end
  if Helper.Manager and Helper.Manager.CloseAll then
    Helper.Manager.CloseAll(APP_FRAME_PREFIX .. "LootRollRulesWindow")
  end
  local sw = (type(getfenv) == "function" and getfenv(1) or _G)[APP_FRAME_PREFIX .. "SettingsWindow"]
  win._openedOverSettings = (sw and sw:IsShown()) == true
  RulesUI.rulesPicker = nil
  if tab == "all" or tab == "greed" or tab == "pass" then
    RulesUI.rulesFilter = tab
    RulesUI.rulesPage = 1
  end
  RulesUI.rulesConfirmClear = false
  win:SetFrameStrata(RulesUI.RULES_MANAGER_STRATA)
  win:Show()
  if win.Raise then win:Raise() end
  RulesUI.RefreshRulesManagerUI()
  return win
end

function LootRoll.AltClickBagSlot(bag, slot)
  if type(bag) ~= "number" or type(slot) ~= "number" then return false end
  if not (C_Container and C_Container.GetContainerItemInfo) then return false end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  if type(info) ~= "table" then return false end
  local id = Plain(info.itemID)
  if type(id) ~= "number" or id <= 0 then return false end
  local link = Plain(info.hyperlink) or Plain(info.itemName) or ("Item #" .. tostring(id))
  local cur = LootRoll.GetAutoRule and LootRoll.GetAutoRule(id) or nil
  local nxt = (cur == nil and "greed") or (cur == "greed" and "pass") or nil
  local lbl = (nxt == "greed" and "Always Greed item") or (nxt == "pass" and "Always Pass item") or "Remove auto-roll rule"
  local run = function() LootRoll.SetAutoRule(id, nxt, link) end
  if Helper.Store and type(Helper.Store.Edit) == "function" then
    Helper.Store.Edit("lootRoll", lbl, run)
  else
    run()
  end
  RulesUI.RefreshRulesManagerUI()
  return true
end

function LootRoll.CloseRulesManager()
  if RulesUI.rulesWin and RulesUI.rulesWin:IsShown() then
    RulesUI.rulesWin._explicitClose = true
    RulesUI.rulesWin:Hide()
  end
end

function LootRoll.RefreshRulesManager()
  RulesUI.RefreshRulesManagerUI()
end

function LootRoll.Apply(changed)
  if not settings then return end
  if RulesUI.rulesWin and RulesUI.rulesWin:IsShown() then RulesUI.RefreshRulesManagerUI() end
  if settings.enabled ~= true then
    if not changed or changed.enabled then
      LootRoll.HidePreview(true)
      ReleaseAllToBlizzard()
      return
    end
    if Prev.previewActive then
      LayoutCards()
      SyncPreviewBar()
    end
    return
  end
  EnsureAnchor()
  SyncInstanceState(true)
  LayoutCards()
  if Prev.previewActive then SyncPreviewBar() end
end

-- Startup & events ----------------------------------------------------------------------------------------

Helper.Feature(function()
  if Helper.FeatureStandsDown and Helper.FeatureStandsDown("lootRoll") then
    local stoodDown = function()
      Helper.Print("RollVault is loaded, so ReadyToWork's built-in Loot rolls stands down. Use /rv or /rollvault.")
    end
    Helper.commands.rolls = stoodDown
    Helper.commands.roll = stoodDown
    Helper.commands.lootroll = stoodDown
    Helper.commands.lootrolls = stoodDown
    return
  end
  settings = Helper.db.lootRoll
  if type(settings) ~= "table" then return end
  ClassUtil.loggingOut = false
  EnsureHistoryTable()
  EnsureAnchor()

  if type(hooksecurefunc) == "function" then
    if type(RollOnLoot) == "function" then
      hooksecurefunc("RollOnLoot", function(rollID, rollType)
        if not settings or not settings.enabled then return end
        local roll = activeByID[rollID]
        if not roll then return end
        local choice = C.ROLL_TYPE_TO_CHOICE[rollType]
        if choice then roll.pendingChoice = choice end
      end)
    end
    if type(ConfirmLootRoll) == "function" then
      hooksecurefunc("ConfirmLootRoll", function(rollID, rollType)
        if not settings or not settings.enabled then return end
        local roll = activeByID[rollID]
        if not roll then return end
        local choice = C.ROLL_TYPE_TO_CHOICE[rollType]
        if choice then roll.pendingChoice = choice end
        roll.awaitingConfirm = nil
        roll.confirmPopupSeen = nil
        roll.confirming = nil
      end)
    end
  end

  local function PruneExpiredRolls()
    local expired = {}
    for id, roll in pairs(activeByID) do
      local left = ReadRollTimeLeftMs(id)
      if left == 0 or (left == nil and roll.autoHidden and Clock() > (roll.endClock or 0) + 5) then
        expired[#expired + 1] = id
      end
    end
    for i = 1, #expired do FinishRoll(expired[i]) end
    for id in pairs(hijacked) do
      if not activeByID[id] and (ReadRollTimeLeftMs(id) or 0) <= 0 then
        hijacked[id] = nil
      end
    end
    Blizz.SyncBlizzardContainer()
  end

  Helper.On("PLAYER_ENTERING_WORLD", function()
    PruneExpiredRolls()
    SyncInstanceState(true)
  end)

  local itemInfoPending = false
  Helper.On("GET_ITEM_INFO_RECEIVED", function(_, success)
    if success == false then return end
    local needCards = #activeRolls > 0
    local needMgr = RulesUI.rulesWin and RulesUI.rulesWin:IsShown()
    if not needCards and not needMgr then return end
    if itemInfoPending then return end
    itemInfoPending = true
    local function refresh()
      itemInfoPending = false
      if #activeRolls > 0 then
        for i = 1, #activeRolls do
          local r = activeRolls[i]
          if r.link and (not r.subline or r.subline == "" or r.subline == "Bind on Pickup") then
            r.subline = ItemSubline(r.link, r.bop)
          end
        end
        LayoutCards()
      end
      if RulesUI.rulesWin and RulesUI.rulesWin:IsShown() then RulesUI.RefreshRulesManagerUI() end
    end
    if C_Timer and type(C_Timer.After) == "function" then
      C_Timer.After(0.15, refresh)
    else
      refresh()
    end
  end)

  Helper.On("ZONE_CHANGED_NEW_AREA", function()
    SyncInstanceState(false)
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
    if settings and settings.enabled then
      Blizz.SyncBlizzardContainer()
      LootRoll.SyncUnresolvedFromLootHistory()
    end
  end)

  local function HandleConfirmRollEvent(rollID, rollType)
    if not settings or not settings.enabled then return end
    local id = tonumber(Plain(rollID))
    local rt = tonumber(Plain(rollType))
    if not id then return end
    local roll = activeByID[id]
    if AutoConfirmOn() and rt then
      if roll then
        local choice = C.ROLL_TYPE_TO_CHOICE[rt]
        if choice then roll.pendingChoice = choice end
        roll.awaitingConfirm = nil
        roll.confirmPopupSeen = nil
        roll.confirming = nil
      end
      if type(ConfirmLootRoll) == "function" then
        pcall(ConfirmLootRoll, id, rt)
      end
      HideConfirmPopups(id)
      if C_Timer and type(C_Timer.After) == "function" then
        C_Timer.After(0, function()
          HideConfirmPopups(id)
        end)
      end
      return
    end
    if not roll then return end
    if roll.autoHidden then
      roll.autoHidden = nil
      activeRolls[#activeRolls + 1] = roll
    end
    -- Clear pendingChoice until ConfirmLootRoll runs so a cancelled popup logs "autopass" on expiry.
    roll.pendingChoice = nil
    roll.awaitingConfirm = true
    roll.confirmPopupSeen = IsConfirmPopupVisible(roll.rollID)
    roll.confirming = (rt == 1 and "Confirm BoP Need in popup...")
      or (rt == 2 and "Confirm BoP Greed in popup...")
      or (rt == 3 and "Confirm Disenchant in popup...")
      or "Confirm Bind on Pickup in popup..."
    LayoutCards()
  end

  Helper.On("CONFIRM_LOOT_ROLL", HandleConfirmRollEvent)
  Helper.On("CONFIRM_DISENCHANT_ROLL", HandleConfirmRollEvent)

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

  if type(hooksecurefunc) == "function" and type(rawget(_G, "ResetInstances")) == "function" then
    hooksecurefunc("ResetInstances", function()
      if settings and settings.enabled then
        local h = EnsureHistoryTable()
        if h and h.dungeon then h.resetPending = true end
      end
    end)
  end

  Helper.On("PLAYER_TARGET_CHANGED", function()
    if type(UnitGUID) == "function" then
      if type(UnitPlayerControlled) == "function" and Read(UnitPlayerControlled, "target") == true then return end
      ObserveInstanceZoneUID(Read(UnitGUID, "target"))
    end
  end)

  Helper.On("UPDATE_INSTANCE_INFO", function()
    if not settings or not settings.enabled then return end
    local inTracked, instanceName, mapID, instKind = InTrackedInstance()
    if inTracked and instKind == "raid" then
      EnsureInstanceHistory(instanceName, mapID, instKind)
      NotifyDrawer(false)
    end
  end)

  Helper.On("ENCOUNTER_END", function(_, _, _, _, success)
    if not settings or not settings.enabled then return end
    if Plain(success) == 1 then
      local inTracked, _, _, instKind = InTrackedInstance()
      if inTracked and instKind == "raid" then
        RequestRaidLockoutRefresh(true)
      end
    end
  end)

  Helper.On("LOOT_OPENED", function()
    local getSrc = rawget(_G, "GetLootSourceInfo")
    if type(getSrc) == "function" then
      local ok, src = pcall(getSrc, 1)
      if ok then ObserveInstanceZoneUID(src) end
    end
  end)

  Helper.On("LOOT_ITEM_ROLL_WON", function(itemLink, _, rollType, roll)
    if not settings or not settings.enabled then return end
    local link = Plain(itemLink)
    if type(link) ~= "string" then return end
    local entry = FindHistoryForChat(link, true)
    if not entry then return end
    local rt = tonumber(Plain(rollType))
    local choice = C.ROLL_TYPE_TO_CHOICE[rt] or entry.myChoice
    local rollNum = tonumber(Plain(roll))
    UpsertPartyRoll(entry, PlayerName(), choice, rollNum, true)
    entry.winner = PlayerName()
    entry.winnerIsMe = true
    if rollNum and rollNum > 0 then entry.winnerRoll = rollNum end
    if choice then entry.winnerChoice = choice end
    entry.resolved = true
    entry.resolvedClock = Clock()
    NotifyDrawer(true, entry)
    CoalesceSettingsRefresh()
  end)

  Helper.On("LOOT_HISTORY_UPDATE_DROP", function(encounterID, lootListKey)
    if not settings or not settings.enabled then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedInfoForDrop) == "function") then return end
    local enc = Plain(encounterID)
    local llk = Plain(lootListKey)
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, enc, llk)
    if ok and type(info) == "table" then
      local dropKey = ClassUtil.DropKeyOf(enc, llk, info)
      local lhID = ClassUtil.LootListIDOf(llk, info)
      MergeLootHistoryDrop(info, dropKey, lhID)
    end
  end)

  Helper.On("LOOT_HISTORY_UPDATE_ENCOUNTER", function(encounterID)
    if not settings or not settings.enabled then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedDropsForEncounter) == "function") then return end
    local enc = Plain(encounterID)
    local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, enc)
    if ok and type(drops) == "table" then
      for idx, info in ipairs(drops) do
        local dropKey = ClassUtil.DropKeyOf(enc, nil, info, idx)
        local lhID = ClassUtil.LootListIDOf(nil, info)
        MergeLootHistoryDrop(info, dropKey, lhID)
      end
    end
  end)

  Helper.On("PLAYER_REGEN_ENABLED", function()
    if next(Blizz.suppressedFallback) then Blizz.RestoreFallbackFrames() end
    if Blizz.containerMouseDeferred and not Blizz.containerSuppressed then
      Blizz.RestoreContainerMouse()
    elseif Blizz.containerSuppressed then
      Blizz.SyncBlizzardContainer()
    end
  end)

  Helper.On("UPDATE_BINDINGS", function()
    if settings and settings.enabled then
      LayoutCards()
      CoalesceSettingsRefresh()
    end
  end)

  Helper.On("PLAYER_LOGOUT", function()
    ClassUtil.PrepareForLogout()
  end)

  local function command(rest, typed)
    local first, second = (rest or ""):match("^(%S*)%s*(.-)$")
    local _, typedSecond = (typed or rest or ""):match("^(%S*)%s*(.-)$")
    first = first:lower()
    if first == "test" or first == "preview" then
      if LootRoll.IsPreviewing() then
        LootRoll.HidePreview()
        Helper.Print("Loot roll preview hidden.")
      else
        if LootRoll.Preview() then
          Helper.Print("Showing sample loot rolls (click any button to test queue, drag to move).")
        end
      end
      return
    end
    if first == "contrast" or first == "hc" or first == "highcontrast" then
      if second == "on" then settings.highContrast = true
      elseif second == "off" then settings.highContrast = false
      else settings.highContrast = not IsHighContrast() end
      LayoutCards()
      if Prev.previewActive then SyncPreviewBar() end
      CoalesceSettingsRefresh()
      Helper.Print("Loot rolls style: " .. (IsHighContrast() and "High-Contrast (Accessibility)." or "Modern Obsidian."))
      return
    end
    if first == "confirm" or first == "autoconfirm" then
      if second == "on" then settings.autoConfirm = true
      elseif second == "off" then settings.autoConfirm = false
      else settings.autoConfirm = not AutoConfirmOn() end
      LayoutCards()
      Helper.Print("Auto-confirm Bind on Pickup rolls " .. (AutoConfirmOn() and "on." or "off."))
      return
    end
    if first == "chat" then
      if second == "on" then settings.reportChat = true
      elseif second == "off" then settings.reportChat = false
      else settings.reportChat = (settings.reportChat == false) end
      Helper.Print("Loot roll auto-roll chat reports " .. (settings.reportChat ~= false and "on." or "off."))
      return
    end
    if first == "compact" then
      local sub = (second or ""):lower()
      if sub == "test" or sub == "preview" then
        if Helper.LootRollChat and Helper.LootRollChat.PrintSample then
          Helper.LootRollChat.PrintSample()
        end
        return
      end
      if sub == "on" then settings.compactChat = true
      elseif sub == "off" then settings.compactChat = false
      else settings.compactChat = (settings.compactChat == false) end
      Helper.Print("Compact loot rolls in chat " .. (settings.compactChat ~= false and "on." or "off."))
      return
    end
    if first == "compactscope" then
      local sub = (second or ""):lower()
      if sub == "general" or sub == "all" then
        settings.compactChatScope = sub
        Helper.Print("Compact loot rolls chat scope: " .. (sub == "all" and "all tabs." or "General tab only."))
      else
        Helper.Print("Use /rtw rolls compactscope general or /rtw rolls compactscope all.")
      end
      return
    end
    if first == "compactloot" then
      local sub = (second or ""):lower()
      if sub == "on" then settings.compactChatHideLooted = true
      elseif sub == "off" then settings.compactChatHideLooted = false
      else settings.compactChatHideLooted = (settings.compactChatHideLooted == false) end
      Helper.Print("Hide duplicate loot line after win " .. (settings.compactChatHideLooted ~= false and "on." or "off."))
      return
    end
    if first == "window" or first == "drawer" then
      local D = Helper.LootRollDrawer
      if not D then
        Helper.Print("Loot window module is not loaded.")
        return
      end
      local sub, arg3 = (second or ""):match("^(%S*)%s*(.-)$")
      sub = (sub or ""):lower()
      if sub == "on" then
        settings.enabled = true
        settings.historyDrawer = true
        D.Apply({ historyDrawer = true })
        D.SetTucked(false)
        Helper.Print("Loot window on. Right-click its handle to flip sides or change expand direction.")
      elseif sub == "off" then
        settings.historyDrawer = false
        D.Apply({ historyDrawer = true })
        Helper.Print("Loot window off.")
      elseif sub == "toggle" or sub == "" then
        if settings.historyDrawer ~= true or settings.enabled ~= true then
          settings.enabled = true
          settings.historyDrawer = true
          D.Apply({ historyDrawer = true })
          D.SetTucked(false)
        else
          D.Toggle()
        end
      elseif sub == "left" or sub == "right" or sub == "top" or sub == "bottom" then
        settings.enabled = true
        settings.historyDrawer = true
        D.Apply({ historyDrawer = true })
        D.SetEdge(sub)
        Helper.Print("Loot window docked to " .. sub .. " edge.")
      elseif sub == "flip" then
        settings.enabled = true
        settings.historyDrawer = true
        D.Apply({ historyDrawer = true })
        D.FlipEdge()
        Helper.Print("Loot window flipped to " .. D.GetEdge() .. " edge.")
      elseif sub == "toast" then
        settings.enabled = true
        settings.historyDrawer = true
        D.TestGhostToast()
        Helper.Print("Showing sample ghost loot roll notifications (hover to pause & inspect, click to open Loot window).")
      elseif sub == "mode" then
        local m = (arg3 or ""):lower()
        if m == "toast" or m == "expand" or m == "badge" then
          D.SetOnLootMode(m)
          Helper.Print("Loot window on-loot mode set to: " .. (m == "toast" and "Ghost toast." or (m == "expand" and "Full window." or "Badge only.")))
        else
          Helper.Print(("Loot window on-loot mode: %s. Use /rtw rolls window mode <toast|expand|badge>."):format(D.GetOnLootMode()))
        end
      elseif sub == "auto" then
        local nextMode = D.GetOnLootMode() == "expand" and "toast" or "expand"
        D.SetOnLootMode(nextMode)
        Helper.Print("Loot window on-loot mode set to: " .. (nextMode == "expand" and "Full window." or "Ghost toast."))
      elseif sub == "pin" then
        D.SetPinned(settings.drawerPinned ~= true)
        Helper.Print("Loot window pin " .. (settings.drawerPinned == true and "on." or "off."))
      elseif sub == "width" then
        local n = tonumber(arg3)
        if not n then
          Helper.Print(("Loot window width: %dpx (340-580)."):format(D.GetWidth()))
        else
          D.SetWidth(n)
          Helper.Print(("Loot window width set to %dpx."):format(D.GetWidth()))
        end
      elseif sub == "reset" then
        D.ResetPosition()
        Helper.Print("Loot window position reset.")
      elseif sub == "test" or sub == "preview" then
        settings.enabled = true
        settings.historyDrawer = true
        D.AddDemoData()
        Helper.Print("Showing sample Loot window. Left-click any card to expand, right-click card for Auto-Greed/Pass, right-click handle to flip sides.")
      else
        Helper.Print("Use /rtw rolls window [on|off|toggle|left|right|top|bottom|flip|toast|mode <toast|expand|badge>|pin|width <340-580>|reset|test].")
      end
      return
    end
    if first == "greed" or first == "pass" or first == "clearrule" then
      local rawArg = (typedSecond and typedSecond ~= "") and typedSecond or second
      local id = ItemIDOf(rawArg) or tonumber(second)
      if not id then
        Helper.Print(("Use /rtw rolls %s <itemID or item link>."):format(first))
        return
      end
      if first == "clearrule" then
        LootRoll.SetAutoRule(id, nil)
        Helper.Print(("Removed auto-roll rule for %s."):format(LootRoll.RuleLabel(id)))
      else
        local infoName
        if C_Item and type(C_Item.GetItemInfo) == "function" then
          local ok, n = pcall(C_Item.GetItemInfo, id)
          if ok then infoName = Plain(n) end
        end
        LootRoll.SetAutoRule(id, first, infoName or rawArg)
        Helper.Print(("Always %s saved for %s."):format(first == "greed" and "Greed" or "Pass", LootRoll.RuleLabel(id)))
      end
      return
    end
    if first == "manage" then
      LootRoll.OpenRulesManager()
      return
    end
    if first == "rules" then
      local list = LootRoll.AutoRules()
      if #list == 0 then
        Helper.Print("No auto-roll rules saved for this character. Use /rtw rolls manage to add items.")
      else
        local shown = math.min(#list, 15)
        Helper.Print(("Auto-roll rules (%d):"):format(#list))
        for i = 1, shown do
          local r = list[i]
          Helper.Print(("  [%s] %s"):format(r.action == "greed" and "Greed" or "Pass", r.label))
        end
        if #list > shown then
          Helper.Print(("  ...and %d more. Use /rtw rolls manage to browse and search all rules."):format(#list - shown))
        end
      end
      return
    end
    if first == "grace" then
      if second == "on" then settings.clickGrace = true
      elseif second == "off" then settings.clickGrace = false
      else settings.clickGrace = not ClickGraceOn() end
      LayoutCards()
      Helper.Print("Accidental-click guard (0.6s) " .. (ClickGraceOn() and "on." or "off."))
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
      if Prev.previewActive then SyncPreviewBar() end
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
      if Prev.previewActive then SyncPreviewBar() end
      Helper.Print(("Visible roll cards set to %d."):format(settings.maxVisible))
      return
    end
    if first == "grow" then
      local dir = (second or ""):lower()
      if dir == "up" or dir == "down" then
        settings.growDirection = dir
        LayoutCards()
        if Prev.previewActive then SyncPreviewBar() end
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
      Helper.Print("Countdown text " .. (settings.showTimerText ~= false and "on." or "off."))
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
      if not C.BINDING_CMDS[kind] then
        Helper.Print("Use /rtw rolls bind <need|greed|pass> [<key>|clear].")
        return
      end
      if keyArg == "" then
        local _, pretty = LootRoll.GetBind(kind)
        Helper.Print(("Loot roll %s keybind: %s."):format(C.BINDING_TITLES[kind], pretty or "not bound"))
      elseif keyArg:lower() == "clear" or keyArg:lower() == "none" then
        if LootRoll.ClearBind(kind) then
          Helper.Print(("Cleared Loot roll %s keybind."):format(C.BINDING_TITLES[kind]))
        end
      else
        if LootRoll.SetBind(kind, keyArg) then
          local _, pretty = LootRoll.GetBind(kind)
          Helper.Print(("Loot roll %s bound to %s."):format(C.BINDING_TITLES[kind], pretty or keyArg:upper()))
        end
      end
      return
    end
    if first == "history" then
      local n = tonumber(second)
      if not n then
        Helper.Print(("Saved dungeon & raid runs limit: %d (%d-%d)."):format(MaxHistoryRuns(), MIN_HISTORY_RUNS, MAX_HISTORY_RUNS_LIMIT))
        return
      end
      local clamped = math.max(MIN_HISTORY_RUNS, math.min(MAX_HISTORY_RUNS_LIMIT, math.floor(n + 0.5)))
      settings.maxHistoryRuns = clamped
      CoalesceSettingsRefresh()
      Helper.Print(("Saved dungeon & raid runs limit set to %d (older runs trim automatically as new runs are recorded)."):format(clamped))
      return
    end
    if first == "clear" then
      LootRoll.ClearHistory()
      Helper.Print("Dungeon & raid roll history cleared.")
      return
    end
    if first == "reset" then
      LootRoll.ResetPosition()
      Helper.Print("Loot roll window position reset.")
      return
    end
    if first == "status" then
      local h = LootRoll.History()
      Helper.Print(("Loot rolls %s · %s · %dpx · up to %d shown · %s (%d recorded).")
        :format(settings.enabled and "on" or "off",
          IsHighContrast() and "High-Contrast" or "Modern",
          ButtonSize(), MaxVisible(),
          h.dungeon or "no dungeon/raid", #(h.items or {})))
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
    APP_SHORT_CMD .. " rolls [on|off|test|manage|confirm|chat|compact [on|off|test]|window|greed|pass|clearrule|rules|contrast|grace|size <24-96>|max <1-6>|grow up|down|timer|keybinds|bind|history <5-100>|clear|reset] - loot roll window"

  ClassUtil.loggingOut = false
  EnsureHistoryTable()
  if settings.enabled then
    SyncInstanceState(true)
  end
end)
