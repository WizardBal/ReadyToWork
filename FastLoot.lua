-- Grabs all unlocked loot slots at once on LOOT_READY / LOOT_OPENED so auto-looting finishes in one
-- frame without the ~0.4s loot window animation delay or flash.
--
-- Never calls LootFrame:Hide() or CloseLoot() while requests are in flight (LootFrameMixin:OnHide()
-- closes the loot session on the server and would cancel items). Instead, coordinates through
-- Helper.LootWindow to cancel Blizzard Forever's ScrollingFlatPanel HideAnim on LOOT_READY (so a
-- finishing close animation from a previous loot cannot close a consecutive session) and checks bag
-- capacity before suppressing LootFrame so full bags never hide or close remaining loot.

local _, Helper = ...

local FastLoot = {}
Helper.FastLoot = FastLoot

local REVEAL_DELAY = 0.30
local OWNER_KEY = "fastLoot"

local settings
local sessionActive, blocked, sessionToken = false, false, 0
local attempted = {}
local localSuppressed, localHooked = false, false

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

local function IsEditMode(frame)
  if frame and frame.isInEditMode == true then return true end
  if EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive) == "function" then
    return Read(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame) == true
  end
  return false
end

local function StopAnim(anim)
  if (type(anim) == "table" or type(anim) == "userdata") and type(anim.Stop) == "function" then
    pcall(anim.Stop, anim)
  end
end

local function EnsureLocalLootHook()
  if localHooked or not (LootFrame and type(LootFrame.HookScript) == "function") then
    return
  end
  localHooked = true
  LootFrame:HookScript("OnShow", function(self)
    if localSuppressed and not blocked and not IsEditMode(self) then
      StopAnim(self.HideAnim)
      StopAnim(self.ShowAnim)
      self:SetAlpha(0)
      if type(self.EnableMouse) == "function" then
        pcall(self.EnableMouse, self, false)
      end
    end
  end)
end

local function CancelHideAnim()
  if Helper.LootWindow and Helper.LootWindow.CancelHideAnim then
    Helper.LootWindow.CancelHideAnim()
    return
  end
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) and not IsEditMode(LootFrame) then
    StopAnim(LootFrame.HideAnim)
  end
end

local function SuppressLootWindow()
  if not settings or settings.hideWindow == false or blocked then return end
  if Helper.LootWindow and Helper.LootWindow.Suppress then
    Helper.LootWindow.Suppress(OWNER_KEY)
    return
  end
  if IsEditMode(LootFrame) then return end
  EnsureLocalLootHook()
  localSuppressed = true
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    StopAnim(LootFrame.HideAnim)
    StopAnim(LootFrame.ShowAnim)
    LootFrame:SetAlpha(0)
    if type(LootFrame.EnableMouse) == "function" then
      pcall(LootFrame.EnableMouse, LootFrame, false)
    end
  end
end

local function ReleaseLootWindow()
  if Helper.LootWindow and Helper.LootWindow.Release then
    Helper.LootWindow.Release(OWNER_KEY)
    return
  end
  if not localSuppressed then return end
  localSuppressed = false
  if LootFrame and not (LootFrame.IsForbidden and LootFrame:IsForbidden()) then
    LootFrame:SetAlpha(1)
    if type(LootFrame.EnableMouse) == "function" then
      pcall(LootFrame.EnableMouse, LootFrame, true)
    end
  end
end

local function RevealLootWindow()
  if Helper.LootWindow and Helper.LootWindow.Reveal then
    Helper.LootWindow.Reveal()
    return
  end
  localSuppressed = false
  if LootFrame and not (LootFrame.IsForbidden and Read(LootFrame.IsForbidden, LootFrame) == true) then
    StopAnim(LootFrame.HideAnim)
    StopAnim(LootFrame.ShowAnim)
    if type(LootFrame.SetAlpha) == "function" then pcall(LootFrame.SetAlpha, LootFrame, 1) end
    if type(LootFrame.EnableMouse) == "function" then pcall(LootFrame.EnableMouse, LootFrame, true) end
  end
end

local function IsSuppressed()
  if Helper.LootWindow and Helper.LootWindow.IsSuppressed then
    return Helper.LootWindow.IsSuppressed(OWNER_KEY)
  end
  return localSuppressed
end

local function IsMasterLooter()
  local masterEnum = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter or 2
  local method
  if C_PartyInfo and type(C_PartyInfo.GetLootMethod) == "function" then
    method = Read(C_PartyInfo.GetLootMethod)
  elseif type(GetLootMethod) == "function" then
    method = Read(GetLootMethod)
  end
  return method == masterEnum or method == "master"
end

local LOOT_ERROR_GLOBALS = {
  "ERR_INV_FULL",
  "ERR_BAG_FULL",
  "ERR_ITEM_MAX_COUNT",
  "ERR_LOOT_CANT_LOOT_THAT",
  "ERR_LOOT_CANT_LOOT_THAT_NOW",
  "ERR_LOOT_LOCKED",
  "ERR_LOOT_ROLL_PENDING",
}

local function IsLootErrorText(text)
  if type(text) ~= "string" or text == "" then return false end
  for _, key in ipairs(LOOT_ERROR_GLOBALS) do
    local expected = _G and _G[key]
    if type(expected) == "string" and expected ~= "" and text == expected then
      return true
    end
  end
  return false
end

local function FamilyMatches(itemFamily, bagFamily)
  if type(itemFamily) ~= "number" or itemFamily <= 0 or type(bagFamily) ~= "number" or bagFamily <= 0 then
    return false
  end
  if bit and type(bit.band) == "function" then
    return bit.band(itemFamily, bagFamily) ~= 0
  end
  local a, b = math.floor(itemFamily), math.floor(bagFamily)
  while a > 0 and b > 0 do
    if (a % 2 == 1) and (b % 2 == 1) then return true end
    a, b = math.floor(a / 2), math.floor(b / 2)
  end
  return false
end

local function ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("item:(%d+)"))
end

local function ReadItemStackAndReagent(linkOrID)
  if not linkOrID then return nil, false end
  local getInfo = (C_Item and type(C_Item.GetItemInfo) == "function" and C_Item.GetItemInfo)
    or (type(GetItemInfo) == "function" and GetItemInfo)
  if not getInfo then return nil, false end
  local ok, _, _, _, _, _, _, _, maxStack, _, _, _, _, _, _, _, _, isCraftingReagent = pcall(getInfo, linkOrID)
  if not ok then return nil, false end
  maxStack = tonumber(Plain(maxStack))
  local isReagent = Plain(isCraftingReagent) == true
  return (maxStack and maxStack > 0) and maxStack or nil, isReagent
end

local function ReadItemMaxStack(linkOrID)
  local maxStack = ReadItemStackAndReagent(linkOrID)
  return maxStack
end

local function ReadItemFamily(linkOrID)
  if not linkOrID then return 0 end
  local getFam = (C_Item and type(C_Item.GetItemFamily) == "function" and C_Item.GetItemFamily)
    or (type(GetItemFamily) == "function" and GetItemFamily)
  if not getFam then return 0 end
  local fam = tonumber(Read(getFam, linkOrID))
  return (fam and fam > 0) and fam or 0
end

local function BagIndices()
  if Helper.Bags then return Helper.Bags() end
  local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
  local out = {}
  for bag = 0, last do out[#out + 1] = bag end
  return out
end

function FastLoot.GameAutoLootOn()
  if C_CVar and type(C_CVar.GetCVarBool) == "function" then
    return Read(C_CVar.GetCVarBool, "autoLootDefault") == true
  end
  if type(GetCVar) == "function" then
    return Read(GetCVar, "autoLootDefault") == "1"
  end
  return false
end

function FastLoot.ShouldAutoLoot(eventAutoLoot)
  local modified = type(IsModifiedClick) == "function" and Read(IsModifiedClick, "AUTOLOOTTOGGLE") == true
  if settings and settings.always then
    return not modified
  end
  if type(eventAutoLoot) == "boolean" then
    return eventAutoLoot
  end
  return FastLoot.GameAutoLootOn() ~= modified
end

local function ReadSlotDetails(slot)
  if type(LootSlotHasItem) == "function" and Read(LootSlotHasItem, slot) == false then
    return nil
  end
  if type(GetLootSlotInfo) ~= "function" then
    return nil
  end
  local ok, texture, item, quantity, currencyID, _, locked, _, _, _, isCoin = pcall(GetLootSlotInfo, slot)
  if not ok then return nil end
  texture, item, quantity, currencyID, locked, isCoin =
    Plain(texture), Plain(item), Plain(quantity), Plain(currencyID), Plain(locked), Plain(isCoin)
  local has = texture ~= nil or item ~= nil or currencyID ~= nil or isCoin == true
  if not has then return nil end

  local slotType
  if type(GetLootSlotType) == "function" then
    slotType = Read(GetLootSlotType, slot)
  end
  local typeMoney = Enum and Enum.LootSlotType and Enum.LootSlotType.Money or 2
  local typeCurrency = Enum and Enum.LootSlotType and Enum.LootSlotType.Currency or 3
  local freeLoot = (isCoin == true) or (currencyID ~= nil)
    or (slotType == typeMoney) or (slotType == typeCurrency)
    or (slotType == nil and tonumber(quantity) == 0)

  return {
    slot = slot,
    locked = locked == true,
    freeLoot = freeLoot,
    quantity = math.max(1, tonumber(quantity) or 1),
    link = not freeLoot and Read(GetLootSlotLink, slot) or nil,
  }
end

local function RemainingSlots()
  local count = 0
  for slot = 1, Read(GetNumLootItems) or 0 do
    if ReadSlotDetails(slot) ~= nil then
      count = count + 1
    end
  end
  return count
end

-- Evaluates unlocked loot slots against current bag capacity (free general slots, specialty bag
-- families, and partial existing stacks). Returns (planBySlot, anyBlocked).
local function PlanLootSlots(count)
  local plan = {}
  local itemOrder = {}
  local anyBlocked = false

  for slot = count, 1, -1 do
    if not attempted[slot] then
      local detail = ReadSlotDetails(slot)
      if detail then
        if detail.locked then
          anyBlocked = true
          plan[slot] = false
        elseif detail.freeLoot then
          plan[slot] = true
        else
          plan[slot] = true
          itemOrder[#itemOrder + 1] = detail
        end
      end
    end
  end

  if #itemOrder == 0 then
    return plan, anyBlocked
  end
  if not (C_Container and type(C_Container.GetContainerNumFreeSlots) == "function") then
    return plan, anyBlocked
  end

  local reagentBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5
  local generalFree = 0
  local reagentFree = 0
  local specialBags = {}
  local bagList = BagIndices()
  for _, bag in ipairs(bagList) do
    local ok, freeCount, family = pcall(C_Container.GetContainerNumFreeSlots, bag)
    if ok then
      freeCount = tonumber(Plain(freeCount)) or 0
      family = tonumber(Plain(family)) or 0
      if freeCount > 0 then
        if bag == reagentBag then
          reagentFree = reagentFree + freeCount
        elseif family == 0 then
          generalFree = generalFree + freeCount
        else
          specialBags[#specialBags + 1] = { family = family, free = freeCount }
        end
      end
    end
  end

  local partialStacks = {}
  local bagsScanned = false
  local function EnsurePartialStacks()
    if bagsScanned then return partialStacks end
    bagsScanned = true
    if not (C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo) then
      return partialStacks
    end
    for _, bag in ipairs(bagList) do
      local numSlots = tonumber(Read(C_Container.GetContainerNumSlots, bag)) or 0
      for s = 1, numSlots do
        local info = Read(C_Container.GetContainerItemInfo, bag, s)
        if type(info) == "table" and not Plain(info.isLocked) then
          local id = tonumber(Plain(info.itemID))
          local stack = tonumber(Plain(info.stackCount)) or 1
          if id then
            local maxStack = ReadItemMaxStack(Plain(info.hyperlink) or id)
            if maxStack and maxStack > stack then
              partialStacks[id] = (partialStacks[id] or 0) + (maxStack - stack)
            end
          end
        end
      end
    end
    return partialStacks
  end

  for _, detail in ipairs(itemOrder) do
    local link = detail.link
    local itemID = ItemIDFromLink(link)
    local maxStack, isCraftingReagent = ReadItemStackAndReagent(link or itemID)
    local itemFamily = ReadItemFamily(link or itemID)
    local qty = detail.quantity
    local rem = qty

    local usedPartial = 0
    if itemID and maxStack and maxStack > 1 then
      local needScan = (generalFree < #itemOrder) or (qty > maxStack)
      if needScan then
        local room = EnsurePartialStacks()[itemID] or 0
        if room > 0 then
          usedPartial = math.min(rem, room)
          rem = rem - usedPartial
        end
      end
    end

    if rem == 0 then
      partialStacks[itemID] = partialStacks[itemID] - usedPartial
      plan[detail.slot] = true
    else
      local slotsNeeded
      if maxStack and maxStack > 1 then
        slotsNeeded = math.ceil(rem / maxStack)
      elseif maxStack == nil and generalFree == 0 then
        -- Uncached item with 0 general slots: check specialty bags; if none match, don't assume it fits.
        slotsNeeded = 1
      else
        slotsNeeded = 1
      end

      local availSpecial = 0
      if itemFamily > 0 then
        for _, sb in ipairs(specialBags) do
          if sb.free > 0 and FamilyMatches(itemFamily, sb.family) then
            availSpecial = availSpecial + sb.free
          end
        end
      end
      local availReagent = isCraftingReagent and reagentFree or 0

      if availSpecial + availReagent + generalFree >= slotsNeeded then
        if usedPartial > 0 then
          partialStacks[itemID] = partialStacks[itemID] - usedPartial
        end
        local leftToAlloc = slotsNeeded
        if itemFamily > 0 then
          for _, sb in ipairs(specialBags) do
            if leftToAlloc == 0 then break end
            if sb.free > 0 and FamilyMatches(itemFamily, sb.family) then
              local take = math.min(sb.free, leftToAlloc)
              sb.free = sb.free - take
              leftToAlloc = leftToAlloc - take
            end
          end
        end
        if leftToAlloc > 0 and isCraftingReagent and reagentFree > 0 then
          local take = math.min(reagentFree, leftToAlloc)
          reagentFree = reagentFree - take
          leftToAlloc = leftToAlloc - take
        end
        if leftToAlloc > 0 then
          generalFree = generalFree - leftToAlloc
        end
        if itemID and maxStack and maxStack > 1 then
          local leftoverRoom = (slotsNeeded * maxStack) - rem
          if leftoverRoom > 0 then
            partialStacks[itemID] = (partialStacks[itemID] or 0) + leftoverRoom
          end
        end
        plan[detail.slot] = true
      else
        plan[detail.slot] = false
        anyBlocked = true
      end
    end
  end

  return plan, anyBlocked
end

local sessionAutoLoot = false
local sessionDeclined = false

local function Sweep(eventAutoLoot)
  if not settings or not settings.enabled then
    ReleaseLootWindow()
    return
  end
  CancelHideAnim()
  if Helper.Opener and Helper.Opener.IsOpening and Helper.Opener.IsOpening() then
    return
  end
  if IsMasterLooter() then
    blocked = true
    RevealLootWindow()
    return
  end
  if sessionDeclined then
    ReleaseLootWindow()
    return
  end
  if not FastLoot.ShouldAutoLoot(eventAutoLoot) then
    sessionDeclined = true
    ReleaseLootWindow()
    return
  end
  sessionAutoLoot = true
  local count = Read(GetNumLootItems) or 0
  if count <= 0 then return end
  if not sessionActive then
    sessionActive = true
    blocked = false
    for k in pairs(attempted) do attempted[k] = nil end
    sessionToken = sessionToken + 1
  end
  local token = sessionToken
  local plan, planBlocked = PlanLootSlots(count)
  if planBlocked then
    blocked = true
    RevealLootWindow()
  elseif settings.hideWindow ~= false then
    SuppressLootWindow()
  end

  for slot = count, 1, -1 do
    if plan[slot] == true and not attempted[slot] then
      attempted[slot] = true
      pcall(LootSlot, slot)
    end
  end

  if not sessionActive or sessionToken ~= token then return end
  if blocked then
    RevealLootWindow()
  elseif settings.hideWindow ~= false then
    SuppressLootWindow()
    if C_Timer and type(C_Timer.After) == "function" then
      C_Timer.After(REVEAL_DELAY, function()
        if sessionActive and sessionToken == token and IsSuppressed() and RemainingSlots() > 0 then
          blocked = true
          RevealLootWindow()
        end
      end)
    end
  end
end

function FastLoot.Apply()
  if not settings or not settings.enabled or settings.hideWindow == false then
    ReleaseLootWindow()
  end
end

Helper.Feature(function()
  settings = Helper.db.fastLoot
  if not (GetNumLootItems and GetLootSlotInfo and LootSlot) then return end

  Helper.On("LOOT_READY", function(autoLoot)
    if settings and settings.enabled then CancelHideAnim() end
    Sweep(autoLoot)
  end)

  Helper.On("LOOT_OPENED", function(autoLoot)
    if settings and settings.enabled then CancelHideAnim() end
    if sessionActive and blocked then
      RevealLootWindow()
      return
    end
    Sweep(autoLoot)
  end)

  Helper.On("LOOT_SLOT_CHANGED", function(slot)
    local idx = tonumber(Plain(slot))
    if idx then attempted[idx] = nil end
    if sessionActive and not blocked and settings and settings.enabled then
      Sweep(sessionAutoLoot or nil)
    end
  end)

  Helper.On("LOOT_BIND_CONFIRM", function()
    if sessionActive then
      blocked = true
      RevealLootWindow()
    end
  end)

  Helper.On("UI_ERROR_MESSAGE", function(_, message)
    local text = Plain(message)
    if sessionActive and IsLootErrorText(text) then
      blocked = true
      RevealLootWindow()
    end
  end)

  local function ResetSession()
    sessionActive = false
    sessionAutoLoot = false
    sessionDeclined = false
    blocked = false
    for k in pairs(attempted) do attempted[k] = nil end
    sessionToken = sessionToken + 1
    ReleaseLootWindow()
  end

  Helper.On("LOOT_CLOSED", ResetSession)
  Helper.On("PLAYER_ENTERING_WORLD", ResetSession)

  local function command(rest)
    local first, second = (rest or ""):match("^(%S*)%s*(.-)$")
    if first == "hide" then
      if second == "on" then settings.hideWindow = true
      elseif second == "off" then settings.hideWindow = false
      else settings.hideWindow = not settings.hideWindow end
      FastLoot.Apply()
      Helper.Print("Fast loot window hiding " .. (settings.hideWindow ~= false and "on." or "off."))
      return
    end
    if first == "always" then
      if second == "on" then settings.always = true
      elseif second == "off" then settings.always = false
      else settings.always = not settings.always end
      Helper.Print("Fast loot when WoW Auto Loot is off: " .. (settings.always and "on." or "off."))
      return
    end
    if first == "" or first == "on" or first == "off" then
      Helper.Toggle(settings, first, "Fast loot")
      FastLoot.Apply()
    else
      Helper.Print("Usage: /rtw loot [on|off|hide|always]")
    end
  end

  Helper.commands.loot = command
  Helper.commands.fastloot = command
  Helper.commands.speedloot = command
  Helper.help[#Helper.help + 1] =
    "/rtw loot [on|off|hide|always] - grab all loot slots at once without waiting on the loot window"
end)
