-- Opens clams and other containers in the bags (the game's "Right Click to Open" items: a bag slot's
-- hasLoot), one at a time, and takes what's inside when the game's own auto loot is off.
--
-- It waits while opening could do something else with the item: in combat, while casting, with an
-- item on the cursor, while dead, and while any vendor, bank, mailbox, auction house, trade or other
-- interaction window or a loot window is open (using a bag item there sells it, banks it or mails it).
-- Locked lockboxes, items on the never-open list and items that don't open are left alone; an item
-- that fails to open is skipped until the next login. If the game refuses an automatic open, "Open
-- now" (menu, or /rtw open now) opens one per click.

local ADDON, Helper = ...

local Open = {}
Helper.Opener = Open

local START_DELAY = 0.12    -- seconds after the bags settle before looking
local LOOT_RESUME_DELAY = 0.02 -- fast open right after a corpse/fishing loot window closes
local NEXT_DELAY = 0.03     -- ... between one container and the next
local SETTLE_DELAY = 0.03   -- ... fallback settle delay if bag slot hasn't updated on LOOT_CLOSED
local REVEAL_TIMEOUT = 0.40 -- failsafe to reveal LootFrame if items remain unlootable
local SUPPRESS_GUARD = 0.50 -- restore LootFrame quickly if UseContainerItem opens no loot window
local TIMEOUT = 2.5         -- a container that hasn't opened by then is skipped this session
local MAX_TRANSIENT_RETRIES = 3

-- Clams by item ID (classic and later); the English "Clam" in the name covers others
local CLAMS = {
  [5523] = true, [5524] = true, [7973] = true, [15874] = true,     -- Small Barnacled, Thick-shelled, Big-mouth, Soft-shelled
  [24476] = true, [36781] = true, [44700] = true, [45909] = true, [52340] = true,
}
local WHICH = { clams = "Clams only", common = "White and gray containers", all = "Any container" }

local settings
local busy = {}           -- what's pausing it: interaction types, "trade", "loot"
local pending             -- the container just opened: { key, bag, slot, itemID, link, at, count }
local failed = {}         -- key -> true: tried this session, didn't open
local failedMeta = {}     -- key -> { itemID, link, name }
local transientRetries = {} -- key -> count: cast/busy aborts (capped so stuck items never loop)
local lastCastSentAt, abortingLoot = nil, false
local batch = {}          -- link -> count opened since the last chat line
local scheduleToken, scheduledAt = 0, nil
local blocked, blockedSaid = false, false
local pausedForSpace, drainingAll = false, false
local localSuppressed, localLootHooked = false, false
local OWNER_KEY = "autoOpen"
local bagBar, hookedBagFrames = nil, {}
local UpdateBagBar

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local function Read(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, value = pcall(func, ...)
  if ok then return Plain(value) end
  return nil
end

local function IsClam(info)
  if CLAMS[info.itemID] then return true end
  local name = Plain(info.itemName)
  return type(name) == "string" and name:find("Clam", 1, true) ~= nil
end

-- A lockbox still locked: its tooltip says so (LOCKED). A picked one opens like any other.
local function StillLocked(bag, slot)
  local data = C_TooltipInfo and Read(C_TooltipInfo.GetBagItem, bag, slot)
  local lines = type(data) == "table" and Plain(data.lines)
  local locked = _G.LOCKED or "Locked"
  if type(lines) ~= "table" then return false end
  for _, line in ipairs(lines) do
    if type(line) == "table" and Plain(line.leftText) == locked then return true end
  end
  return false
end

local function KeyOf(bag, slot, itemID)
  return Helper.BagItemGUID(bag, slot) or (itemID .. ":" .. bag .. ":" .. slot)
end

-- A lockbox found locked isn't read again for LOCKED_RECHECK seconds (reading means building its tooltip, and
-- the bags are looked through at every bag update: a locked box was read again each time).
local LOCKED_RECHECK = 30
local lockedUntil = {}   -- key -> time
local function Locked(bag, slot, itemID)
  local key = KeyOf(bag, slot, itemID)
  local now = GetTime()
  if (lockedUntil[key] or 0) > now then
    return true
  end
  if StillLocked(bag, slot) then
    lockedUntil[key] = now + LOCKED_RECHECK
    return true
  end
  lockedUntil[key] = nil
  return false
end

-- Whether a bag slot holds a container this should open
local function Wanted(bag, slot, info)
  if not info or Plain(info.hasLoot) ~= true or info.isLocked or not info.itemID then return false end
  if settings.skip[info.itemID] then return false end
  if settings.which == "clams" then
    if not IsClam(info) then return false end
  elseif settings.which ~= "all" then
    if (info.quality or 99) > (Enum and Enum.ItemQuality and Enum.ItemQuality.Common or 1) then return false end
  end
  return not Locked(bag, slot, info.itemID)
end

-- Every container in the bags this would open, whatever's pausing it: { bag, slot, itemID, link, key }
function Open.List()
  local list = {}
  for _, bag in ipairs(Helper.Bags()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if Wanted(bag, slot, info) then
        local key = KeyOf(bag, slot, info.itemID)
        if not failed[key] then
          list[#list + 1] = { bag = bag, slot = slot, itemID = info.itemID, link = info.hyperlink,
            key = key, count = info.stackCount or 1 }
        end
      end
    end
  end
  return list
end

-- Every container in the bags, wanted or not (for the never-open menu): itemID -> link
function Open.Openable()
  local found = {}
  for _, bag in ipairs(Helper.Bags()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and Plain(info.hasLoot) == true and info.itemID then found[info.itemID] = info.hyperlink end
    end
  end
  return found
end

-- (not the reagent bag: what a container holds mostly can't go there)
local function FreeSlots()
  return Helper.FreeSlots()
end

-- A window noted as open that the game says is closed (its closing event missed): forgotten
local function ForgetClosedWindows()
  local manager = C_PlayerInteractionManager
  for kind in pairs(busy) do
    if type(kind) == "number" and manager and manager.IsInteractingWithNpcOfType
        and Read(manager.IsInteractingWithNpcOfType, kind) == false then
      busy[kind] = nil
    end
  end
  if busy.loot and (Read(GetNumLootItems) or 0) == 0 and not (LootFrame and LootFrame:IsShown()) then busy.loot = nil end
  if busy.trade and not (TradeFrame and TradeFrame:IsShown()) then busy.trade = nil end
end

local BLOCKING_FRAMES = {
  "MerchantFrame", "MailFrame", "BankFrame", "GuildBankFrame", "AuctionHouseFrame",
  "TradeFrame", "LootFrame", "GossipFrame", "QuestFrame", "ClassTrainerFrame",
}

local function AnyBlockingFrameShown()
  for _, name in ipairs(BLOCKING_FRAMES) do
    local f = _G[name]
    if f and type(f.IsShown) == "function" and Read(f.IsShown, f) == true then
      return true
    end
  end
  return false
end

local function IsCasting()
  for _, fn in ipairs({ UnitCastingInfo, UnitChannelInfo }) do
    if type(fn) == "function" then
      local ok, name = pcall(fn, "player")
      if ok and ((issecretvalue and issecretvalue(name)) or name ~= nil) then
        return true
      end
    end
  end
  return false
end

local function IsCastingOrStarting()
  if IsCasting() then return true end
  if lastCastSentAt and (GetTime() - lastCastSentAt) < 0.35 then return true end
  return false
end

-- nil when it may open now, else why not
local function Paused(ignoreKeepFree)
  if InCombatLockdown() or Read(UnitAffectingCombat, "player") == true then return "you're in combat" end
  ForgetClosedWindows()
  if next(busy) or AnyBlockingFrameShown() then return "a window is open" end
  if Helper.Talk and Helper.Talk.IsBusy and Helper.Talk.IsBusy() then return "a quest item is opening" end
  if Read(UnitIsDeadOrGhost, "player") == true then return "you're dead" end
  if GetCursorInfo and GetCursorInfo() ~= nil then return "there's an item on your cursor" end
  if IsCastingOrStarting() then return "you're casting" end
  if not ignoreKeepFree and FreeSlots() < (settings.keepFree or 0) then return "your bags are full" end
end

local function BagHost()
  local combined = _G.ContainerFrameCombinedBags
  if combined and combined.IsShown and combined:IsShown() then return combined end
  local limit = _G.NUM_CONTAINER_FRAMES or 13
  local best, bestTop
  for i = 1, limit do
    local frame = _G["ContainerFrame" .. i]
    if frame and frame.IsShown and frame:IsShown() then
      local top = frame.GetTop and Read(frame.GetTop, frame)
      if type(top) == "number" then
        if not bestTop or top > bestTop then
          best, bestTop = frame, top
        end
      elseif not best then
        best = frame
      end
    end
  end
  return best
end

local function HookBagFrames()
  local frames = {}
  if _G.ContainerFrameCombinedBags then frames[#frames + 1] = _G.ContainerFrameCombinedBags end
  local limit = _G.NUM_CONTAINER_FRAMES or 13
  for i = 1, limit do
    local frame = _G["ContainerFrame" .. i]
    if frame then frames[#frames + 1] = frame end
  end
  for _, frame in ipairs(frames) do
    if not hookedBagFrames[frame] and frame.HookScript then
      hookedBagFrames[frame] = true
      pcall(frame.HookScript, frame, "OnShow", function() UpdateBagBar() end)
      pcall(frame.HookScript, frame, "OnHide", function() UpdateBagBar() end)
    end
  end
end

local function BuildBagBar()
  if bagBar then return bagBar end
  local bar = CreateFrame("Frame", "ReadyToWorkOpenBagBar", _G.UIParent)
  bar:SetHeight(34)
  bar:SetFrameStrata("HIGH")
  bar:SetClampedToScreen(true)

  local W = Helper.Widgets
  if W and W.Surface and W.Font and W.Button then
    W.Shadow(bar, 10, .45)
    bar.bg, bar.border = W.Surface(bar, "md", W.colors.window, W.colors.accentBorder)
    bar.icon = W.Icon(bar, "Interface\\Icons\\INV_Box_01", 18)
    bar.icon:SetPoint("LEFT", 10, 0)
    bar.text = W.Font(bar, "small")
    bar.text:SetPoint("LEFT", 34, 0)
    bar.text:SetPoint("RIGHT", -94, 0)
    if bar.text.SetWordWrap then bar.text:SetWordWrap(false) end
    bar.text:SetTextColor(unpack(W.colors.text))
    bar.button = W.Button(bar, "Open all", "primary")
  else
    bar.icon = bar:CreateTexture(nil, "ARTWORK")
    bar.icon:SetTexture("Interface\\Icons\\INV_Box_01")
    bar.icon:SetSize(18, 18)
    bar.icon:SetPoint("LEFT", 10, 0)
    bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.text:SetPoint("LEFT", 34, 0)
    bar.text:SetPoint("RIGHT", -94, 0)
    bar.button = CreateFrame("Button", nil, bar)
    bar.button.label = bar.button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.button.label:SetPoint("CENTER")
    bar.button.label:SetText("Open all")
  end

  bar.button:SetSize(78, 24)
  bar.button:SetPoint("RIGHT", -6, 0)
  if bar.button.SetMotionScriptsWhileDisabled then bar.button:SetMotionScriptsWhileDisabled(true) end
  bar.button:SetScript("OnClick", function() Open.OpenAll() end)
  bar.button:SetScript("OnEnter", function(self)
    if not _G.GameTooltip then return end
    _G.GameTooltip:SetOwner(self, "ANCHOR_TOP")
    _G.GameTooltip:SetText("Open all containers", 1, 1, 1)
    if bar.blocker then
      _G.GameTooltip:AddLine("Can't open now: " .. bar.blocker .. ".", 1, .6, .4, true)
    else
      _G.GameTooltip:AddLine("Unpauses and opens all waiting containers in your bags.", nil, nil, nil, true)
    end
    _G.GameTooltip:Show()
  end)
  bar.button:SetScript("OnLeave", function(self)
    if _G.GameTooltip and _G.GameTooltip.IsOwned and _G.GameTooltip:IsOwned(self) then _G.GameTooltip:Hide() end
  end)

  bar:Hide()
  bagBar = bar
  return bar
end

UpdateBagBar = function()
  if not settings then return end
  if not settings.enabled or not pausedForSpace then
    if bagBar then bagBar:Hide() end
    return
  end
  HookBagFrames()
  local waiting = #Open.List()
  if waiting == 0 then
    pausedForSpace = false
    drainingAll = false
    if bagBar then bagBar:Hide() end
    return
  end
  local host = BagHost()
  if not host then
    if bagBar then bagBar:Hide() end
    return
  end
  local bar = BuildBagBar()
  local hw = host.GetWidth and Read(host.GetWidth, host) or nil
  if type(hw) ~= "number" or hw ~= hw or hw <= 0 or hw == math.huge then hw = 280 end
  local width = math.max(248, math.floor(hw + 0.5))
  bar:SetWidth(width)
  bar:ClearAllPoints()
  bar:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", 0, 4)
  if host.GetFrameLevel and bar.SetFrameLevel then
    bar:SetFrameLevel(math.max(10, (host:GetFrameLevel() or 0) + 5))
  end
  bar.text:SetText(("Containers paused · %d waiting"):format(waiting))
  local blocker = Paused(true)
  if not blocker and FreeSlots() == 0 then blocker = "free a bag slot first" end
  bar.blocker = blocker
  if bar.button.SetEnabled then bar.button:SetEnabled(blocker == nil) end
  if bar.button.SetAlpha then bar.button:SetAlpha(blocker and .45 or 1) end
  bar:Show()
end

local function SayBatch()
  if not next(batch) then return end
  if settings.chat and not (Helper.ChatMuted and Helper.ChatMuted()) then
    local parts = {}
    for link, count in pairs(batch) do
      parts[#parts + 1] = count > 1 and (link .. " x" .. count) or link
    end
    table.sort(parts)
    Helper.Print("Opened " .. table.concat(parts, ", ") .. ".")
  end
  batch = {}
end

local SPACE_LOOT_ERROR_GLOBALS = {
  "ERR_INV_FULL",
  "ERR_BAG_FULL",
}
local TRANSIENT_LOOT_ERROR_GLOBALS = {
  "ERR_LOOT_CANT_LOOT_THAT_NOW",
  "ERR_LOOT_LOCKED",
}
local OTHER_LOOT_ERROR_GLOBALS = {
  "ERR_ITEM_MAX_COUNT",
  "ERR_LOOT_CANT_LOOT_THAT",
  "ERR_LOOT_ROLL_PENDING",
}

local function MatchesErrorList(text, list)
  for _, key in ipairs(list) do
    local expected = _G and _G[key]
    if type(expected) == "string" and expected ~= "" and text == expected then
      return true
    end
  end
  return false
end

local function ClassifyLootError(text)
  if type(text) ~= "string" or text == "" then return nil end
  if MatchesErrorList(text, TRANSIENT_LOOT_ERROR_GLOBALS) then return "transient" end
  if MatchesErrorList(text, SPACE_LOOT_ERROR_GLOBALS) then return "space" end
  if MatchesErrorList(text, OTHER_LOOT_ERROR_GLOBALS) then return "other" end
  return nil
end

local function StopAnim(anim)
  if (type(anim) == "table" or type(anim) == "userdata") and type(anim.Stop) == "function" then
    pcall(anim.Stop, anim)
  end
end

local function EnsureLocalLootHook()
  if localLootHooked or not LootFrame or (LootFrame.IsForbidden and LootFrame:IsForbidden()) or not LootFrame.HookScript then
    return
  end
  localLootHooked = true
  LootFrame:HookScript("OnShow", function(self)
    if localSuppressed then
      StopAnim(self.HideAnim)
      StopAnim(self.ShowAnim)
      self:SetAlpha(0)
      pcall(self.EnableMouse, self, false)
    end
  end)
end

local function CancelHideAnim()
  if Helper.LootWindow and Helper.LootWindow.CancelHideAnim then
    Helper.LootWindow.CancelHideAnim()
    return
  end
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    StopAnim(LootFrame.HideAnim)
  end
end

local function SuppressLootWindow()
  if Helper.LootWindow and Helper.LootWindow.Suppress then
    Helper.LootWindow.Suppress(OWNER_KEY)
    return
  end
  EnsureLocalLootHook()
  localSuppressed = true
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    StopAnim(LootFrame.HideAnim)
    StopAnim(LootFrame.ShowAnim)
    LootFrame:SetAlpha(0)
    pcall(LootFrame.EnableMouse, LootFrame, false)
  end
end

local function RestoreLootWindow()
  if Helper.LootWindow and Helper.LootWindow.Release then
    Helper.LootWindow.Release(OWNER_KEY)
    return
  end
  if not localSuppressed then return end
  localSuppressed = false
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    LootFrame:SetAlpha(1)
    pcall(LootFrame.EnableMouse, LootFrame, true)
  end
end

local function RevealLootWindow()
  if Helper.LootWindow and Helper.LootWindow.Reveal then
    Helper.LootWindow.Reveal()
    return
  end
  localSuppressed = false
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    StopAnim(LootFrame.HideAnim)
    StopAnim(LootFrame.ShowAnim)
    LootFrame:SetAlpha(1)
    pcall(LootFrame.EnableMouse, LootFrame, true)
  end
end

local function IsSuppressed()
  if Helper.LootWindow and Helper.LootWindow.IsSuppressed then
    return Helper.LootWindow.IsSuppressed(OWNER_KEY)
  end
  return localSuppressed
end

local function RemainingLootSlots()
  local count = 0
  for slot = 1, Read(GetNumLootItems) or 0 do
    if LootSlotHasItem == nil or Read(LootSlotHasItem, slot) ~= false then
      count = count + 1
    end
  end
  return count
end

local function IsPendingContainerLoot()
  if not pending or pending.notOurLoot then return false end
  if pending.itemLoot then return true end
  if type(GetLootSourceInfo) == "function" then
    local total = math.max(1, Read(GetNumLootItems) or 0)
    local sawItem, sawAny = false, false
    for slot = 1, total do
      local results = { pcall(GetLootSourceInfo, slot) }
      if results[1] then
        -- GetLootSourceInfo returns pairs: (guid1, count1, guid2, count2, ...)
        for idx = 2, #results, 2 do
          local raw = results[idx]
          if issecretvalue and issecretvalue(raw) then
            return false
          end
          local src = Plain(raw)
          if type(src) == "string" and src ~= "" then
            sawAny = true
            if src:find("^Creature%-") or src:find("^GameObject%-") then return false end
            if src == pending.key or src:find("^Item%-") then sawItem = true end
          end
        end
      end
    end
    if sawItem then return true end
    if sawAny then return false end
  end
  return (GetTime() - (pending.at or 0)) <= 1.2
end

local function DrainLoot()
  if IsCastingOrStarting() then return end
  for slot = (Read(GetNumLootItems) or 0), 1, -1 do
    if LootSlotHasItem == nil or Read(LootSlotHasItem, slot) ~= false then
      pcall(LootSlot, slot)
    end
  end
  if pending and pending.itemLoot and not pending.spaceStall
      and RemainingLootSlots() == 0 and type(CloseLoot) == "function" then
    pcall(CloseLoot)
  end
end

local Next

local function Schedule(delay)
  if not settings.enabled or blocked then return end
  if pausedForSpace and not drainingAll then return end
  local wait = delay or START_DELAY
  local due = GetTime() + wait
  if scheduledAt and scheduledAt <= due then return end
  scheduleToken = scheduleToken + 1
  scheduledAt = due
  local token = scheduleToken
  C_Timer.After(wait, function()
    if scheduleToken ~= token then return end
    scheduledAt = nil
    Next()
  end)
end

local function DismissGhostLootFrame()
  if busy.loot or (Read(GetNumLootItems) or 0) > 0 then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if LootFrame and type(LootFrame.IsShown) == "function" and Read(LootFrame.IsShown, LootFrame) == true then
    if type(HideUIPanel) == "function" then
      pcall(HideUIPanel, LootFrame)
    elseif type(LootFrame.Hide) == "function" then
      pcall(LootFrame.Hide, LootFrame)
    end
  end
end

local function AbortPendingForCast(allowCapFail)
  if not (pending and not pending.notOurLoot) then return false end
  local attempt = pending
  local count = transientRetries[attempt.key] or 0
  if allowCapFail and not IsCastingOrStarting() then
    count = count + 1
    transientRetries[attempt.key] = count
  end
  local ourOpenLoot = busy.loot and attempt.itemLoot == true
  pending = nil
  RestoreLootWindow()
  if ourOpenLoot then
    abortingLoot = true
    if type(CloseLoot) == "function" then pcall(CloseLoot) end
    busy.loot = nil
    if C_Timer and type(C_Timer.After) == "function" then
      C_Timer.After(0, function() abortingLoot = false end)
      C_Timer.After(0.02, DismissGhostLootFrame)
    else
      abortingLoot = false
    end
  end
  if allowCapFail and not IsCastingOrStarting() and count >= MAX_TRANSIENT_RETRIES then
    failed[attempt.key] = true
    failedMeta[attempt.key] = { itemID = attempt.itemID, link = attempt.link }
  end
  UpdateBagBar()
  if not IsCastingOrStarting() then
    Schedule(NEXT_DELAY)
  end
  return true
end

local function Settle(success)
  RestoreLootWindow()
  local done = pending
  pending = nil
  if not done then return end
  if success then
    transientRetries[done.key] = nil
    batch[done.link or "a container"] = (batch[done.link or "a container"] or 0) + 1
    UpdateBagBar()
    Schedule(NEXT_DELAY)
    if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
    return
  end
  local spaceFull = done.spaceStall or FreeSlots() == 0 or (not drainingAll and FreeSlots() < (settings.keepFree or 0))
  if spaceFull then
    pausedForSpace = true
    drainingAll = false
    SayBatch()
    UpdateBagBar()
    if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
    return
  end
  failed[done.key] = true
  failedMeta[done.key] = { itemID = done.itemID, link = done.link }
  UpdateBagBar()
  Schedule(NEXT_DELAY)
end

-- Opens the next container. `byClick`: from the player's explicit click (Open all / slash), allowed when the game
-- refused automatic opening, and saying why when it can't. `ignoreKeepFree`: draining all containers.
local function OpenNext(byClick, ignoreKeepFree)
  if pending then return false end
  local ignoreFree = ignoreKeepFree == true or drainingAll
  local why = Paused(ignoreFree)
  if not why and ignoreFree and FreeSlots() == 0 then
    why = "your bags are full"
  end
  if why then
    if byClick then Helper.Print("Can't open containers now: " .. why .. ".") end
    if why == "your bags are full" and #Open.List() > 0 then
      pausedForSpace = true
    end
    drainingAll = false
    if not next(busy) then SayBatch() end
    UpdateBagBar()
    if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
    return false
  end
  local item = Open.List()[1]
  if not item then
    drainingAll = false
    pausedForSpace = false
    if byClick then Helper.Print("Nothing to open.") end
    SayBatch()
    UpdateBagBar()
    if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
    return false
  end
  -- (looked at a moment ago: still the same item, still a container, in that slot)
  local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
  if not Wanted(item.bag, item.slot, info) or info.itemID ~= item.itemID then
    Schedule(NEXT_DELAY)
    return false
  end
  local attempt = { key = item.key, bag = item.bag, slot = item.slot, itemID = item.itemID, link = item.link,
    at = GetTime(), count = info.stackCount or 1 }
  pending = attempt
  SuppressLootWindow()
  local wasBlocked = blocked
  local ok = pcall(C_Container.UseContainerItem, item.bag, item.slot)
  if not ok then
    RestoreLootWindow()
    Settle(false)
    return false
  end
  if not wasBlocked and blocked then
    return false
  end
  C_Timer.After(SUPPRESS_GUARD, function()
    if pending == attempt and not busy.loot and IsSuppressed() then
      RestoreLootWindow()
    end
  end)
  C_Timer.After(TIMEOUT, function()
    -- (its loot window still up: LOOT_CLOSED settles it)
    if pending == attempt and not busy.loot then
      if attempt.deferCastAbort then
        pending = nil
        RestoreLootWindow()
        return
      end
      -- (gone from its slot without a loot window: some containers hand their contents straight over)
      local now = C_Container.GetContainerItemInfo(attempt.bag, attempt.slot)
      local opened = not now or now.itemID ~= attempt.itemID or (now.stackCount or 1) < attempt.count
      Settle(opened)
    end
  end)
  return true
end

function Next()
  if not settings.enabled or blocked then return end
  if pausedForSpace and not drainingAll then
    UpdateBagBar()
    return
  end
  OpenNext(false, drainingAll)
end

-- /rtw open now: one container, on the player's click
function Open.Now()
  if OpenNext(true) and blocked then
    Helper.Print("Opened one. Type /rtw open now again for the next.")
  end
end

function Open.IsPausedForSpace()
  return pausedForSpace == true
end

function Open.IsOpening()
  return (pending ~= nil and not pending.notOurLoot) or abortingLoot == true
end

function Open.WaitingCount()
  return #Open.List()
end

function Open.BagBar()
  return bagBar
end

Open.UpdateBagBar = function() UpdateBagBar() end

function Open.OpenAll()
  if not settings or pending then return false end
  local blocker = Paused(true)
  if blocker then
    Helper.Print("Can't open containers now: " .. blocker .. ".")
    UpdateBagBar()
    return false
  end
  if FreeSlots() == 0 then
    Helper.Print("Free at least one bag slot first.")
    UpdateBagBar()
    return false
  end
  pausedForSpace = false
  blocked = false
  drainingAll = true
  UpdateBagBar()
  local started = OpenNext(true, true)
  if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
  return started
end

function Open.SetSkip(itemID, link, skip)
  if skip and type(link) ~= "string" then
    -- (a link typed in /rtw comes in lowercased: the game's own, by its ID)
    local getInfo = C_Item and C_Item.GetItemInfo
    local ok, _, known = false, nil, nil
    if getInfo then ok, _, known = pcall(getInfo, itemID) end
    link = ok and Plain(known) or nil
  end
  settings.skip[itemID] = skip and (link or true) or nil
  if not skip then
    for key in pairs(failed) do failed[key] = nil; failedMeta[key] = nil end   -- (and anything held back this session gets another try)
    for key in pairs(transientRetries) do transientRetries[key] = nil end
    Schedule()
  end
  UpdateBagBar()
end

function Open.FailedItems()
  local list = {}
  for key in pairs(failed) do
    local meta = failedMeta[key] or {}
    local link = meta.link
    local name = (type(link) == "string" and (link:match("|h%[(.-)%]|h") or link)) or ("Item #" .. tostring(meta.itemID or key))
    list[#list + 1] = { key = key, itemID = meta.itemID, link = link, name = name }
  end
  table.sort(list, function(a, b)
    if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
    return tostring(a.key) < tostring(b.key)
  end)
  return list
end

function Open.ClearFailed(key)
  local cleared = 0
  if key ~= nil then
    if failed[key] then
      failed[key] = nil
      failedMeta[key] = nil
      cleared = 1
    end
    transientRetries[key] = nil
  else
    for k in pairs(failed) do
      failed[k] = nil
      failedMeta[k] = nil
      cleared = cleared + 1
    end
    for k in pairs(transientRetries) do transientRetries[k] = nil end
  end
  if cleared > 0 then
    Schedule()
    UpdateBagBar()
    if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
  end
  return cleared
end

Open.Refresh=Schedule
function Open.Which() return settings.which end
function Open.WhichLabels() return WHICH end

local function ItemFromText(text)
  local id = tonumber(text:match("item:(%d+)") or text:match("^(%d+)$"))
  return id, text:match("|H.-|h") and text or nil   -- (/rtw lowercases what's typed: then nil, and the ID decides)
end

Helper.Feature(function()
  settings = Helper.db.open
  if not WHICH[settings.which] then settings.which = "common" end
  if type(settings.keepFree) ~= "number" then settings.keepFree = 1 end
  if not (C_Container and C_Container.UseContainerItem and C_Container.GetContainerItemInfo) then return end

  Helper.On("BAG_UPDATE_DELAYED", function()
    if pending and not busy.loot then
      local now = C_Container.GetContainerItemInfo(pending.bag, pending.slot)
      if not now or now.itemID ~= pending.itemID or (now.stackCount or 1) < pending.count then Settle(true) end
    end
    if pausedForSpace then
      if #Open.List() == 0 then
        pausedForSpace = false
        drainingAll = false
      end
      UpdateBagBar()
      if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
    else
      Schedule()
    end
  end)
  Helper.On("LOOT_READY", function(autoLoot)
    busy.loot = true
    if pending then CancelHideAnim() end
    if pending and IsPendingContainerLoot() then
      if IsCastingOrStarting() then
        pending.deferCastAbort = true
        return
      end
      pending.autoLoot = autoLoot == true
      DrainLoot()
    else
      if pending then pending.notOurLoot = true end
      RestoreLootWindow()
    end
  end)
  Helper.On("LOOT_OPENED", function(autoLoot, isFromItem)
    busy.loot = true
    if not isFromItem then
      if pending then
        pending.notOurLoot = true
        pending.itemLoot = false
        pending.deferCastAbort = nil
      end
      RestoreLootWindow()
      return
    end
    if pending then
      CancelHideAnim()
      pending.notOurLoot = false
      pending.itemLoot = true
      pending.autoLoot = autoLoot == true
      if pending.deferCastAbort or IsCastingOrStarting() then
        AbortPendingForCast(false)
        return
      end
      DrainLoot()
      if RemainingLootSlots() > 0 then
        if FreeSlots() == 0 then pending.spaceStall = true end
        local attempt = pending
        C_Timer.After(REVEAL_TIMEOUT, function()
          if pending == attempt and busy.loot and RemainingLootSlots() > 0 then
            if IsCastingOrStarting() then
              AbortPendingForCast(false)
              return
            end
            if FreeSlots() == 0 then attempt.spaceStall = true end
            RevealLootWindow()
          end
        end)
      end
    end
  end)
  Helper.On("LOOT_SLOT_CLEARED", function()
    if pending and pending.itemLoot and not pending.spaceStall then
      if RemainingLootSlots() == 0 and type(CloseLoot) == "function" then
        pcall(CloseLoot)
      end
    end
  end)
  Helper.On("LOOT_BIND_CONFIRM", function()
    if pending and not pending.notOurLoot then
      RevealLootWindow()
    end
  end)
  Helper.On("UI_ERROR_MESSAGE", function(_, message)
    if pending and not pending.notOurLoot and busy.loot then
      local kind = ClassifyLootError(Plain(message))
      if kind == "transient" then
        if IsCastingOrStarting() or (transientRetries[pending.key] or 0) < MAX_TRANSIENT_RETRIES then
          AbortPendingForCast(true)
        else
          RevealLootWindow()
        end
      elseif kind == "space" then
        pending.spaceStall = true
        if IsCastingOrStarting() then
          if pending.itemLoot and type(CloseLoot) == "function" then pcall(CloseLoot) end
          RestoreLootWindow()
          pausedForSpace = true
          drainingAll = false
          pending = nil
          SayBatch()
          UpdateBagBar()
          if Helper.RefreshSettings then Helper.RefreshSettings("Containers") end
        else
          RevealLootWindow()
        end
      elseif kind == "other" then
        if IsCastingOrStarting() then
          if pending.itemLoot and type(CloseLoot) == "function" then pcall(CloseLoot) end
          Settle(false)
        else
          RevealLootWindow()
        end
      end
    end
  end)
  Helper.On("LOOT_CLOSED", function()
    abortingLoot = false
    RestoreLootWindow()
    busy.loot = nil
    if pending and pending.itemLoot then
      local attempt = pending
      local now = C_Container.GetContainerItemInfo(attempt.bag, attempt.slot)
      if not now or now.itemID ~= attempt.itemID or (now.stackCount or 1) < attempt.count then
        Settle(true)
        return
      end
      C_Timer.After(SETTLE_DELAY, function()
        if pending ~= attempt then return end
        local info = C_Container.GetContainerItemInfo(attempt.bag, attempt.slot)
        Settle(not info or info.itemID ~= attempt.itemID or (info.stackCount or 1) < attempt.count)
      end)
    else
      if pending and pending.notOurLoot then
        pending = nil
      end
      Schedule(LOOT_RESUME_DELAY)
    end
  end)
  Helper.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
    busy[kind or "window"] = true
    UpdateBagBar()
  end)
  Helper.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
    busy[kind or "window"] = nil
    UpdateBagBar()
    Schedule()
  end)
  Helper.On("TRADE_SHOW", function()
    busy.trade = true
    UpdateBagBar()
  end)
  Helper.On("TRADE_CLOSED", function()
    busy.trade = nil
    UpdateBagBar()
    Schedule()
  end)
  Helper.On("PLAYER_REGEN_DISABLED", function() UpdateBagBar() end)
  Helper.On("PLAYER_REGEN_ENABLED", function()
    UpdateBagBar()
    Schedule()
  end)
  Helper.On("PLAYER_UNGHOST", function()
    UpdateBagBar()
    Schedule()
  end)
  -- (your casts & channels only: Fishing is a channel, so listen to both START/STOP and CHANNEL_START/STOP)
  local function IsPlayerUnit(unit)
    return unit == nil or (not (issecretvalue and issecretvalue(unit)) and unit == "player")
  end
  local castResumePending = false
  local function OnPlayerCastStart(unit)
    if not IsPlayerUnit(unit) then return end
    lastCastSentAt = GetTime()
    if pending and not pending.notOurLoot then
      if busy.loot and pending.itemLoot == true then
        AbortPendingForCast(false)
      else
        pending.deferCastAbort = true
        RestoreLootWindow()
      end
    end
  end
  local function OnPlayerCastEnd(unit)
    if not IsPlayerUnit(unit) then return end
    lastCastSentAt = nil
    if not settings or not settings.enabled or blocked or (pausedForSpace and not drainingAll) then
      return
    end
    if castResumePending then return end
    castResumePending = true
    C_Timer.After(0.02, function()
      castResumePending = false
      if not IsCasting() then Schedule(LOOT_RESUME_DELAY) end
    end)
  end
  Helper.OnUnit("UNIT_SPELLCAST_SENT", { "player" }, OnPlayerCastStart)
  Helper.OnUnit("UNIT_SPELLCAST_START", { "player" }, OnPlayerCastStart)
  Helper.OnUnit("UNIT_SPELLCAST_CHANNEL_START", { "player" }, OnPlayerCastStart)
  Helper.OnUnit("UNIT_SPELLCAST_STOP", { "player" }, OnPlayerCastEnd)
  Helper.OnUnit("UNIT_SPELLCAST_CHANNEL_STOP", { "player" }, OnPlayerCastEnd)
  Helper.OnUnit("UNIT_SPELLCAST_FAILED", { "player" }, OnPlayerCastEnd)
  Helper.OnUnit("UNIT_SPELLCAST_FAILED_QUIET", { "player" }, OnPlayerCastEnd)
  Helper.OnUnit("UNIT_SPELLCAST_INTERRUPTED", { "player" }, OnPlayerCastEnd)
  Helper.On("PLAYER_ENTERING_WORLD", function()
    RestoreLootWindow()
    pending = nil
    lastCastSentAt, abortingLoot = nil, false
    for kind in pairs(busy) do busy[kind] = nil end   -- (a window can't stay open over a loading screen)
    for k in pairs(transientRetries) do transientRetries[k] = nil end
    blocked = false   -- (a place where the game wanted a click: somewhere new may not)
    UpdateBagBar()
    Schedule(2)
  end)
  -- the game refusing an automatic open: Open all / /rtw open now takes over
  local function Blocked(addon, action)
    if addon == ADDON and pending and type(action) == "string" and action:find("UseContainerItem", 1, true) then
      RestoreLootWindow()
      blocked = true
      pending = nil
      if not blockedSaid then
        blockedSaid = true
        Helper.Print("The game wants a click to open containers here. Type /rtw open now.")
      end
    end
  end
  Helper.On("ADDON_ACTION_BLOCKED", Blocked)
  Helper.On("ADDON_ACTION_FORBIDDEN", Blocked)

  HookBagFrames()
  if type(hooksecurefunc) == "function" then
    for _, fnName in ipairs({ "OpenAllBags", "ToggleAllBags", "ToggleBackpack", "OpenBackpack" }) do
      if type(_G[fnName]) == "function" then
        pcall(hooksecurefunc, fnName, function() UpdateBagBar() end)
      end
    end
  end

  Helper.commands.open = function(rest)
    local word, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    if word == "now" then
      Open.Now()
    elseif word == "openall" or word == "resume" then
      Open.OpenAll()
    elseif WHICH[word] then
      settings.which = word
      Helper.Print("Containers to open: " .. WHICH[word] .. ".")
      Schedule()
    elseif word == "free" and tonumber(arg) then
      local keep = tonumber(arg)
      if keep == keep and keep ~= math.huge and keep ~= -math.huge then
        settings.keepFree = math.max(0, math.min(10, math.floor(keep)))
        if pausedForSpace and FreeSlots() >= settings.keepFree then
          pausedForSpace = false
        end
        Helper.Print(("Containers open while %d or more bag slots are free."):format(settings.keepFree))
        UpdateBagBar()
        Schedule()
      else
        Helper.Print("Usage: /rtw open free <0-10>")
      end
    elseif word == "chat" and (arg == "on" or arg == "off") then
      settings.chat = arg == "on"
      Helper.Print("Chat lines for opened containers " .. (settings.chat and "on." or "off."))
    elseif (word == "skip" or word == "unskip") and arg ~= "" then
      local id, link = ItemFromText(arg)
      if not id then Helper.Print("Give an item link (shift-click it) or an item ID.") return end
      Open.SetSkip(id, link or settings.skip[id], word == "skip")
      Helper.Print((link or ("item " .. id)) .. (word == "skip" and " won't be opened." or " will be opened again."))
    elseif word == "list" then
      local any = false
      for id, link in pairs(settings.skip) do
        any = true
        print("  never open: " .. (type(link) == "string" and link or ("item " .. id)))
      end
      if not any then Helper.Print("The never-open list is empty.") end
    elseif word == "on" or word == "off" or word == "" then
      if Helper.Toggle(settings, word, "Opening containers") then
        blocked = false
        pausedForSpace = false
        drainingAll = false
        UpdateBagBar()
        Schedule()
      else
        pausedForSpace = false
        drainingAll = false
        RestoreLootWindow()
        SayBatch()
        UpdateBagBar()
      end
    else
      Helper.Print("/rtw open [on|off|now|clams|common|all|free <n>|chat on|off|skip <item>|unskip <item>|list]")
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw open [on|off|now] - open clams and other containers in your bags"
  Helper.help[#Helper.help + 1] = "/rtw open clams | common | all, free <n>, chat on|off, skip|unskip <item>, list"
  Schedule(2)
end)
