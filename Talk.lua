-- Talk & quests: separate switches for NPC dialogue/quests, party shares, and soulbound quest items.
--   Skip talk  picks an NPC's only chat option (the speech-bubble icon), page after page, while nothing on
--              the page waits on you: no quest to take and no finished quest to hand in.
--   Accept     takes the quests an NPC or world object offers (party-shared quests have their own switch).
--   Turn in    hands in finished quests and takes the reward when there is no choice to make.
-- A strip of three buttons on the dialogue and quest windows flips them; so do Settings,
-- key bindings and /rtw talk. Holding Shift while you start talking pauses all three until that
-- conversation ends.
--
-- Never done for you, because the game asks first or it costs something: choosing between rewards, a quest
-- that costs gold to hand in, a PvP-flag quest, non-soulbound quest-starting items, shared party quests
-- unless Auto-accept shared party quests is turned on, and any option that isn't a plain chat line (vendor,
-- trainer, flight master, innkeeper, bank) or that reads like unlearning, resetting, binding or teleporting.
-- Gold confirmations the game pops up are never answered. At most MAX_STEPS automatic steps happen per
-- conversation, and the same page is never answered twice, so an NPC that loops can't keep it busy.
--
-- From Blizzard's own code (build 70938): GossipFrameShared.lua selects with SelectOptionByIndex(orderIndex)
-- and itself picks a lone option flagged selectOptionWhenOnlyOption; the Mainline QuestFrame.lua accepts with
-- AcknowledgeAutoAcceptQuest() when QuestGetAutoAccept(), else AcceptQuest(); asks before PvP quests
-- (QuestFlagsPVP) and quests with GetQuestMoneyToGet() > 0; and hands in with GetQuestReward(choice), choice 0
-- when there is none. The chat icon is file 132053 (interface/gossipframe/gossipgossipicon.blp).

local ADDON, Helper = ...

local Talk = {}
Helper.Talk = Talk

local CHAT_ICON = 132053
local MAX_STEPS = 15
local END_DELAY = 1.5   -- a conversation has ended when no dialogue or quest window comes back within this
local REPLACE_UNIT_DELAY = 0.05 -- lets ShowUIPanel eviction OnHide finish before acting on a newly clicked NPC
local ITEM_START_DELAY = 0.25
local ITEM_RESUME_DELAY = 0.15
local ITEM_USE_TIMEOUT = 2.0
local DETAIL_LOAD_TIMEOUT = 2.0
local AUTO_DETAIL_WINDOW = 1.0
local WARBOUND_BINDS = { [7] = true, [8] = true, [9] = true }
local DENY = { "unlearn", "reset", "home", "bind", "teleport", "duel", "buy", "purchase", "cost" }
local SWITCHES = {
  { key = "skip", word = "skip", label = "Skip talk",
    tip = "Picks an NPC's only chat line for you, page after page, while nothing on the page waits on you." },
  { key = "accept", word = "accept", label = "Accept",
    tip = "Takes the quests an NPC or world object offers. Party-shared quests have their own switch in Talk & quests settings." },
  { key = "turnIn", word = "turnin", label = "Turn in",
    tip = "Hands in finished quests, and takes the reward when there is no choice to make." },
}
local BY_WORD = {}
for _, switch in ipairs(SWITCHES) do BY_WORD[switch.word] = switch end

local settings
local steps, paused, seen, tried = 0, false, {}, {}
local seenTrivial, pendingDetail, detailToken, autoDetail = {}, nil, 0, nil
local activeNPC, questActed, replaceToken = nil, false, 0
local last          -- the last conversation event, to act on at once when a switch is turned on mid-talk
local strip
local endToken = 0
local seenBagQuests, bagSnapshotted = {}, false
local itemQueue, itemTried, itemBusy = {}, {}, {}
local pendingItem, itemTimerToken = nil, 0
local itemBlocked, itemBlockedSaid, lastAcceptItems = false, false, nil
local rewardBadges = {}
local pendingRewardItems = {}
local failedRewardItems = {}
local displayHooked, showRewardsHooked = false, false

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  if canaccessvalue and not canaccessvalue(value) then return nil end
  return value
end

local function Accessible(tbl)
  return type(tbl) == "table" and (not issecretvalue or not issecretvalue(tbl))
    and (not canaccesstable or canaccesstable(tbl))
end

local function Call(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h = pcall(func, ...)
  if ok then return a, b, c, d, e, f, g, h end
end

local function IsPanelShown(frame)
  return Accessible(frame) and not (frame.IsForbidden and Call(frame.IsForbidden, frame))
    and Call(frame.IsShown, frame) == true
end

local function UnitDisplayName(unit)
  if Helper.UnitDisplayName then
    local full = Plain(Helper.UnitDisplayName(unit))
    if type(full) == "string" and full ~= "" then return full end
  end
  local name = Plain(Call(_G.UnitName, unit))
  return type(name) == "string" and name ~= "" and name or nil
end

local function CloseFinishedPanel(frame, closeFn)
  if type(closeFn) == "function" then Call(closeFn) end
  if IsPanelShown(frame) and type(_G.HideUIPanel) == "function" then
    Call(_G.HideUIPanel, frame)
  end
  if IsPanelShown(frame) and type(frame.Hide) == "function" then
    Call(frame.Hide, frame)
  end
end

local function Say(text)
  if settings.chat and not (Helper.ChatMuted and Helper.ChatMuted()) then Helper.Print(text) end
end

-- Whether automation may act now. Shift at any point of a conversation pauses it until the conversation ends.
local function Ready()
  if not settings.enabled then return false end
  if IsShiftKeyDown and IsShiftKeyDown() then paused = true end
  return not paused and steps < MAX_STEPS
end

local function Step()
  steps = steps + 1
end

local function Ended()
  steps, paused, seen, tried, seenTrivial, pendingDetail, autoDetail, last = 0, false, {}, {}, {}, nil, nil, nil
  activeNPC, questActed = nil, false
  replaceToken = replaceToken + 1
end

-- A window closed: the conversation is over unless another window follows soon (handing in a quest from a
-- dialogue closes one and opens the other, and the dialogue comes back afterwards).
local function MaybeEnded()
  endToken = endToken + 1
  local token = endToken
  C_Timer.After(END_DELAY, function()
    if token == endToken and not (GossipFrame and GossipFrame:IsShown()) and not (QuestFrame and QuestFrame:IsShown()) then
      Ended()
    end
  end)
end

local function Shown(host)
  endToken = endToken + 1
end

local function Wanted(trivial, ignored)
  return not Plain(ignored) and (settings.acceptGrey or not Plain(trivial))
end

local function MarkTrivial(questID, title)
  if type(questID) == "number" and questID > 0 then
    seenTrivial[questID] = true
  end
  if type(title) == "string" and title ~= "" then
    seenTrivial["title:" .. title] = true
  end
end

local function DetailQuestTrivial(questID, forceLoaded, title)
  if type(questID) == "number" and questID > 0 and seenTrivial[questID] == true then
    return true
  end
  if type(title) == "string" and title ~= "" and seenTrivial["title:" .. title] == true then
    return true
  end
  if type(questID) ~= "number" or questID <= 0 then return false end
  local isTrivialFn = type(C_QuestLog) == "table" and rawget(C_QuestLog, "IsQuestTrivial") or nil
  local getDiffFn = type(C_PlayerInfo) == "table" and rawget(C_PlayerInfo, "GetContentDifficultyQuestForPlayer") or nil
  if type(isTrivialFn) ~= "function" and type(getDiffFn) ~= "function" then
    return false
  end
  local haveDataFn = _G.HaveQuestData
  local loaded = forceLoaded == true or type(haveDataFn) ~= "function" or Plain(Call(haveDataFn, questID)) == true
  if not loaded then
    if type(isTrivialFn) == "function" and Plain(Call(isTrivialFn, questID)) == true then
      return true
    end
    return nil
  end
  if type(isTrivialFn) == "function" then
    local trivial = Plain(Call(isTrivialFn, questID))
    if type(trivial) == "boolean" then return trivial end
  end
  if type(getDiffFn) == "function" then
    local diff = Plain(Call(getDiffFn, questID))
    if type(diff) == "number" then
      local enumTbl = type(Enum) == "table" and rawget(Enum, "RelativeContentDifficulty") or nil
      local trivialVal = type(enumTbl) == "table" and rawget(enumTbl, "Trivial") or 0
      return diff == trivialVal
    end
  end
  return false
end

local function ListQuestTrivial(flag, questID, greetIndex, title)
  if Plain(flag) == true then return true end
  if greetIndex and type(_G.IsAvailableQuestTrivial) == "function"
      and Plain(Call(_G.IsAvailableQuestTrivial, greetIndex)) == true then
    return true
  end
  if DetailQuestTrivial(questID, false, title) == true then
    return true
  end
  return false
end

local function CurrentNPC(preferredUnit)
  local first = preferredUnit == "npc" and "npc" or "questnpc"
  local second = first == "npc" and "questnpc" or "npc"
  for _, unit in ipairs({ first, second }) do
    local guid = Plain(Call(_G.UnitGUID, unit))
    if type(guid) == "string" and guid ~= "" then
      return "guid:" .. guid
    end
    if Plain(Call(_G.UnitExists, unit)) == true then
      local name = UnitDisplayName(unit)
      if type(name) == "string" and name ~= "" then
        return "name:" .. name
      end
    end
  end
  return nil
end

local function SyncConversationNPC(preferredUnit)
  local cur = CurrentNPC(preferredUnit)
  local switched = (activeNPC ~= nil and cur ~= nil and cur ~= activeNPC)
  if switched then
    steps, paused, seen, tried, pendingDetail, autoDetail, questActed = 0, false, {}, {}, nil, nil, false
    activeNPC = cur
  elseif activeNPC == nil and cur ~= nil then
    activeNPC = cur
  end
  return switched, cur
end

local function MarkAutoDetail(source, questID, title, preferredUnit)
  autoDetail = {
    source = source,
    questID = type(questID) == "number" and questID > 0 and questID or nil,
    title = type(title) == "string" and title ~= "" and title or nil,
    npcKey = CurrentNPC(preferredUnit or "questnpc"),
    at = Call(GetTime) or 0,
  }
end

local function IsFreshAutoDetail(marker, questID, title)
  if not marker then return false end
  local now = Call(GetTime) or 0
  local at = marker.at or 0
  if now < at or (now - at) > AUTO_DETAIL_WINDOW then return false end
  local currentNPC = CurrentNPC("questnpc")
  if marker.npcKey and currentNPC then
    return marker.npcKey == currentNPC
  end
  -- Both GUID and unit name are unavailable/secret: only allow explicit quest/title match from a list click.
  if marker.questID and type(questID) == "number" and questID > 0 and marker.questID == questID then
    return true
  end
  if marker.title and type(title) == "string" and title ~= "" and marker.title == title then
    return true
  end
  return false
end

local function DeclineAutoGrey(questID, title)
  MarkTrivial(questID, title)
  if type(questID) == "number" and questID > 0 then
    tried[questID] = true
  end
  if type(title) == "string" and title ~= "" then
    tried["avail:" .. title] = true
  end
  if Call(QuestGetAutoAccept) then return end
  last = nil
  Step()
  if type(_G.DeclineQuest) == "function" then
    Call(_G.DeclineQuest)
  elseif type(_G.CloseQuest) == "function" then
    Call(_G.CloseQuest)
  end
end

-- Dialogue windows -------------------------------------------------------------------------------------------

local function ChatOption(option)
  if type(option) ~= "table" then return false end
  local status = Plain(option.status)
  if status ~= nil and status ~= 0 then return false end
  if Plain(option.icon) ~= CHAT_ICON then return false end
  local name = Plain(option.name)
  if type(name) ~= "string" then return false end
  local lower = name:lower()
  for _, word in ipairs(DENY) do
    if lower:find(word, 1, true) then return false end
  end
  return true
end

-- The one option Skip talk may pick, or nil.
function Talk.SkipChoice()
  local G = C_GossipInfo
  if not G then return nil end
  if (Plain(Call(G.GetNumAvailableQuests)) or 0) > 0 then return nil end
  for _, quest in ipairs(Call(G.GetActiveQuests) or {}) do
    if Plain(quest.isComplete) then return nil end
  end
  local options, usable = Call(G.GetOptions) or {}, {}
  for _, option in ipairs(options) do
    local status = Plain(option.status)
    if status == nil or status == 0 then usable[#usable + 1] = option end
  end
  if #usable ~= 1 or not ChatOption(usable[1]) then return nil end
  return usable[1]
end

local function OnGossip()
  last = OnGossip
  pendingDetail = nil
  autoDetail = nil
  if not Ready() then return end
  local G = C_GossipInfo
  if not G then return end
  local pickID, pickTitle
  if settings.accept then
    for _, quest in ipairs(Call(G.GetAvailableQuests) or {}) do
      local id = Plain(quest.questID)
      if id then
        local title = Plain(quest.title)
        local trivial = ListQuestTrivial(quest.isTrivial, id, nil, title)
        if trivial then
          MarkTrivial(id, title)
        end
        if not pickID and Wanted(trivial, quest.isIgnored) and not tried[id] then
          pickID, pickTitle = id, title
        end
      end
    end
  end
  if settings.turnIn then
    for _, quest in ipairs(Call(G.GetActiveQuests) or {}) do
      local id = Plain(quest.questID)
      if id and Plain(quest.isComplete) and not Plain(quest.isIgnored) and not tried[id] then
        tried[id] = true; Step(); G.SelectActiveQuest(id); return
      end
    end
  end
  if pickID then
    tried[pickID] = true
    MarkAutoDetail("list", pickID, pickTitle, "npc")
    Step()
    G.SelectAvailableQuest(pickID)
    return
  end
  if settings.skip then
    local option = Talk.SkipChoice()
    if option then
      local page = tostring(Plain(Call(G.GetText)) or "") .. "\1" .. tostring(Plain(option.name))
      if not seen[page] then
        seen[page] = true
        Step()
        G.SelectOptionByIndex(Plain(option.orderIndex) or 0)
        return
      end
    end
  end
  if questActed then
    for _, option in ipairs(Call(G.GetOptions) or {}) do
      local status = Plain(option.status)
      if status == nil or status == 0 then return end
    end
    for _, quest in ipairs(Call(G.GetActiveQuests) or {}) do
      if Plain(quest.isComplete) == true and not Plain(quest.isIgnored) then return end
    end
    for _, quest in ipairs(Call(G.GetAvailableQuests) or {}) do
      if not Plain(quest.isIgnored) then
        if not settings.accept then return end
        local id = Plain(quest.questID)
        local title = Plain(quest.title)
        local trivial = ListQuestTrivial(quest.isTrivial, id, nil, title)
        if Wanted(trivial, quest.isIgnored) then return end
      end
    end
    questActed = false
    CloseFinishedPanel(_G.GossipFrame, G.CloseGossip)
  end
end

-- Quest windows ------------------------------------------------------------------------------------------------

local function OnGreeting()
  last = OnGreeting
  pendingDetail = nil
  autoDetail = nil
  if not Ready() then return end
  local pickIndex, pickID, pickQID, pickTitle
  if settings.accept then
    for i = 1, Call(GetNumAvailableQuests) or 0 do
      local trivial, _, _, _, questID = Call(GetAvailableQuestInfo, i)
      local qid = Plain(questID)
      local title = Plain(Call(_G.GetAvailableTitle, i))
      local isTrivial = ListQuestTrivial(trivial, qid, i, title)
      if isTrivial then
        MarkTrivial(qid, title)
      end
      if not pickIndex then
        local id = qid or (type(title) == "string" and title ~= "" and ("avail:" .. title)) or ("available" .. i)
        if Wanted(isTrivial) and not tried[id] then
          pickIndex, pickID, pickQID, pickTitle = i, id, qid, title
        end
      end
    end
  end
  if settings.turnIn then
    for i = 1, Call(GetNumActiveQuests) or 0 do
      local activeTitle, complete = Call(GetActiveTitle, i)
      activeTitle = Plain(activeTitle)
      local qid = Plain(Call(GetActiveQuestID, i))
      local id = qid or (type(activeTitle) == "string" and activeTitle ~= "" and ("active:" .. activeTitle)) or ("active" .. i)
      if Plain(complete) and not tried[id] then
        tried[id] = true; Step(); SelectActiveQuest(i); return
      end
    end
  end
  if pickIndex then
    tried[pickID] = true
    MarkAutoDetail("list", pickQID, pickTitle, "questnpc")
    Step()
    SelectAvailableQuest(pickIndex)
    return
  end
  if questActed then
    for i = 1, Call(GetNumActiveQuests) or 0 do
      local _, complete = Call(GetActiveTitle, i)
      if Plain(complete) == true then return end
    end
    for i = 1, Call(GetNumAvailableQuests) or 0 do
      if not settings.accept then return end
      local trivial, _, _, _, questID = Call(GetAvailableQuestInfo, i)
      local qid = Plain(questID)
      local title = Plain(Call(_G.GetAvailableTitle, i))
      local isTrivial = ListQuestTrivial(trivial, qid, i, title)
      if Wanted(isTrivial) then return end
    end
    questActed = false
    CloseFinishedPanel(_G.QuestFrame, _G.CloseQuest)
  end
end

local function Title()
  local title = Plain(Call(GetTitleText))
  return type(title) == "string" and title ~= "" and title or "the quest"
end

-- Soulbound quest items ------------------------------------------------------------------------------------------

local BLOCKING_FRAMES = {
  "QuestFrame", "GossipFrame", "MerchantFrame", "MailFrame",
  "TradeFrame", "AuctionHouseFrame", "LootFrame", "BankFrame",
  "ClassTrainerFrame", "GuildBankFrame",
}

local ScheduleItemQueue, ProcessItemQueue

local function Bags()
  if Helper.Bags then return Helper.Bags() end
  local lastBag = _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or _G.NUM_BAG_SLOTS or 4
  local list = {}
  for bag = 0, lastBag do
    list[#list + 1] = bag
  end
  return list
end

local function ItemBindType(itemID)
  local getItemInfo = (type(C_Item) == "table" and rawget(C_Item, "GetItemInfo")) or _G.GetItemInfo
  if type(getItemInfo) ~= "function" then return nil end
  local function fourteenth(ok, ...)
    if ok then return Plain((select(14, ...))) end
  end
  return fourteenth(pcall(getItemInfo, itemID))
end

local function IsSoulboundSlot(bag, slot, info)
  if not Accessible(info) or Plain(info.hasLoot) == true or Plain(info.isLocked) == true then
    return false
  end
  local itemID = Plain(info.itemID)
  if type(itemID) ~= "number" or itemID <= 0 or Plain(info.isBound) ~= true then
    return false
  end
  local locMaker = type(_G.ItemLocation) == "table" and rawget(_G.ItemLocation, "CreateFromBagAndSlot")
  if type(locMaker) == "function" and type(C_Item) == "table" then
    local loc = Call(locMaker, _G.ItemLocation, bag, slot)
    if Accessible(loc) then
      local isBoundFn = rawget(C_Item, "IsBound")
      if type(isBoundFn) == "function" and Plain(Call(isBoundFn, loc)) == false then
        return false
      end
      local isWueFn = rawget(C_Item, "IsBoundToAccountUntilEquip")
      if type(isWueFn) == "function" and Plain(Call(isWueFn, loc)) == true then
        return false
      end
    end
  end
  if type(C_Item) == "table" then
    local isBtaFn = rawget(C_Item, "IsItemBindToAccount")
    if type(isBtaFn) == "function" and Plain(Call(isBtaFn, itemID)) == true then
      return false
    end
    local isBtaueFn = rawget(C_Item, "IsItemBindToAccountUntilEquip")
    if type(isBtaueFn) == "function" and Plain(Call(isBtaueFn, itemID)) == true then
      return false
    end
  end
  local bindType = ItemBindType(itemID)
  if type(bindType) == "number" and WARBOUND_BINDS[bindType] then
    return false
  end
  return true
end

local function RawSlotQuest(bag, slot)
  if type(C_Container) ~= "table" or type(C_Container.GetContainerItemQuestInfo) ~= "function" then
    return nil
  end
  local qinfo = Call(C_Container.GetContainerItemQuestInfo, bag, slot)
  if not Accessible(qinfo) then return nil end
  local qID = Plain(qinfo.questID)
  if type(qID) == "number" and qID > 0 then
    return qID, Plain(qinfo.isActive) == true
  end
end

local function SlotQuestID(bag, slot)
  local qID, isActive = RawSlotQuest(bag, slot)
  if not qID or isActive then return nil end
  if type(C_QuestLog) == "table" then
    local isOn = rawget(C_QuestLog, "IsOnQuest")
    if type(isOn) == "function" and Plain(Call(isOn, qID)) == true then return nil end
    local isDone = rawget(C_QuestLog, "IsQuestFlaggedCompleted")
    if type(isDone) == "function" and Plain(Call(isDone, qID)) == true then return nil end
  end
  return qID
end

local function SlotKey(bag, slot, itemID, questID)
  local guid = Helper.BagItemGUID and Helper.BagItemGUID(bag, slot)
  if type(guid) == "string" and guid ~= "" then
    return "guid:" .. guid
  end
  return tostring(itemID) .. ":" .. tostring(questID)
end

local function FindBagQuestItem(questID, itemID)
  if type(C_Container) ~= "table" or type(C_Container.GetContainerNumSlots) ~= "function"
      or type(C_Container.GetContainerItemInfo) ~= "function" then
    return nil
  end
  for _, bag in ipairs(Bags()) do
    local slots = Plain(Call(C_Container.GetContainerNumSlots, bag)) or 0
    for slot = 1, slots do
      local info = Call(C_Container.GetContainerItemInfo, bag, slot)
      local slotItemID = Accessible(info) and Plain(info.itemID)
      if type(slotItemID) == "number" and slotItemID > 0 then
        local rawQ = RawSlotQuest(bag, slot)
        local matchItem = itemID and slotItemID == itemID and (not rawQ or not questID or rawQ == questID)
        local matchQuest = not itemID and questID and rawQ == questID
        if matchItem or matchQuest then
          return bag, slot, info, IsSoulboundSlot(bag, slot, info), rawQ or questID
        end
      end
    end
  end
end

local function SnapshotBagQuests()
  seenBagQuests = {}
  if type(C_Container) ~= "table" or type(C_Container.GetContainerNumSlots) ~= "function"
      or type(C_Container.GetContainerItemInfo) ~= "function" then
    return
  end
  local totalSlots = 0
  for _, bag in ipairs(Bags()) do
    local slots = Plain(Call(C_Container.GetContainerNumSlots, bag)) or 0
    totalSlots = totalSlots + slots
    for slot = 1, slots do
      local info = Call(C_Container.GetContainerItemInfo, bag, slot)
      local itemID = Accessible(info) and Plain(info.itemID)
      if type(itemID) == "number" and itemID > 0 then
        local qID = RawSlotQuest(bag, slot)
        if qID then
          seenBagQuests[SlotKey(bag, slot, itemID, qID)] = true
        end
      end
    end
  end
  if totalSlots > 0 then
    bagSnapshotted = true
  end
end

local function ClearItemWork()
  itemQueue = {}
  pendingItem = nil
  itemTimerToken = itemTimerToken + 1
end

local function SyncAcceptItemsState()
  local active = settings and settings.enabled == true and settings.acceptItems == true
  if active == lastAcceptItems then return end
  lastAcceptItems = active
  ClearItemWork()
  if active then
    SnapshotBagQuests()
  end
end

local function ForgetClosedItemWindows()
  local manager = type(C_PlayerInteractionManager) == "table" and C_PlayerInteractionManager or nil
  for kind in pairs(itemBusy) do
    if type(kind) == "number" and manager and type(manager.IsInteractingWithNpcOfType) == "function"
        and Plain(Call(manager.IsInteractingWithNpcOfType, kind)) == false then
      itemBusy[kind] = nil
    end
  end
  if itemBusy.loot and not IsPanelShown(_G.LootFrame) and (Plain(Call(GetNumLootItems)) or 0) == 0 then
    itemBusy.loot = nil
  end
  if itemBusy.trade and not IsPanelShown(_G.TradeFrame) then
    itemBusy.trade = nil
  end
end

local function IsCasting()
  for _, fn in ipairs({ _G.UnitCastingInfo, _G.UnitChannelInfo }) do
    if type(fn) == "function" then
      local ok, val = pcall(fn, "player")
      if ok then
        if issecretvalue and issecretvalue(val) then return true end
        if val ~= nil then return true end
      end
    end
  end
  return false
end

local function ItemPaused(allowQuestFrame)
  if not settings or not settings.enabled or not settings.acceptItems or itemBlocked then return true end
  if Call(IsShiftKeyDown) == true then return true end
  if Call(_G.InCombatLockdown) == true or Plain(Call(UnitAffectingCombat, "player")) == true then return true end
  if Plain(Call(UnitIsDeadOrGhost, "player")) == true then return true end
  if Call(GetCursorInfo) ~= nil then return true end
  if IsCasting() then return true end
  if Helper.Opener and Helper.Opener.IsOpening and Helper.Opener.IsOpening() then return true end
  ForgetClosedItemWindows()
  if next(itemBusy) then return true end
  for _, name in ipairs(BLOCKING_FRAMES) do
    if not (allowQuestFrame and name == "QuestFrame") and IsPanelShown(_G[name]) then return true end
  end
  return false
end

function Talk.IsBusy()
  return pendingItem ~= nil
end

local function SlotMatchesEntry(bag, slot, entry)
  local info = Call(C_Container.GetContainerItemInfo, bag, slot)
  if not Accessible(info) or Plain(info.itemID) ~= entry.itemID then return nil end
  local qID = SlotQuestID(bag, slot)
  if not qID or (entry.questID and qID ~= entry.questID) then return nil end
  if not IsSoulboundSlot(bag, slot, info) then return nil end
  local key = SlotKey(bag, slot, info.itemID, qID)
  if key ~= entry.key or itemTried[key] then return nil end
  return info, qID, key
end

local function FindQueuedSlot(entry)
  local info, qID, key = SlotMatchesEntry(entry.bag, entry.slot, entry)
  if info then return entry.bag, entry.slot, info, qID, key end
  for _, bag in ipairs(Bags()) do
    local slots = Plain(Call(C_Container.GetContainerNumSlots, bag)) or 0
    for slot = 1, slots do
      info, qID, key = SlotMatchesEntry(bag, slot, entry)
      if info then return bag, slot, info, qID, key end
    end
  end
end

function ScheduleItemQueue(delay)
  if not settings or not settings.enabled or not settings.acceptItems or itemBlocked then return end
  if #itemQueue == 0 or pendingItem then return end
  itemTimerToken = itemTimerToken + 1
  local token = itemTimerToken
  C_Timer.After(delay or ITEM_START_DELAY, function()
    if token ~= itemTimerToken then return end
    ProcessItemQueue()
  end)
end

function ProcessItemQueue()
  if pendingItem or ItemPaused() then return end
  if type(C_Container) ~= "table" or type(C_Container.UseContainerItem) ~= "function" then return end
  while #itemQueue > 0 do
    local entry = table.remove(itemQueue, 1)
    local bag, slot, info, qID, key = FindQueuedSlot(entry)
    if bag then
      itemTried[key] = true
      seenBagQuests[key] = true
      local attempt = {
        key = key,
        bag = bag,
        slot = slot,
        itemID = info.itemID,
        questID = qID,
        link = Plain(info.hyperlink) or entry.link,
        isSoulbound = true,
        at = Call(GetTime) or 0,
      }
      pendingItem = attempt
      local ok = pcall(C_Container.UseContainerItem, bag, slot)
      if not ok then
        if pendingItem == attempt then pendingItem = nil end
        ScheduleItemQueue(ITEM_RESUME_DELAY)
        return
      end
      if pendingItem == attempt then
        C_Timer.After(ITEM_USE_TIMEOUT, function()
          if pendingItem == attempt then
            pendingItem = nil
            ScheduleItemQueue(ITEM_RESUME_DELAY)
          end
        end)
      end
      return
    end
  end
end

local function EnqueueItem(entry)
  for _, existing in ipairs(itemQueue) do
    if existing.key == entry.key then return end
  end
  itemQueue[#itemQueue + 1] = entry
end

local function ScanLootedQuestItems()
  if not settings or not settings.enabled or not settings.acceptItems or itemBlocked then return end
  if type(C_Container) ~= "table" or type(C_Container.GetContainerNumSlots) ~= "function"
      or type(C_Container.GetContainerItemInfo) ~= "function" then
    return
  end
  if not bagSnapshotted then
    SnapshotBagQuests()
    return
  end
  local present = {}
  local foundNew = false
  for _, bag in ipairs(Bags()) do
    local slots = Plain(Call(C_Container.GetContainerNumSlots, bag)) or 0
    for slot = 1, slots do
      local info = Call(C_Container.GetContainerItemInfo, bag, slot)
      local itemID = Accessible(info) and Plain(info.itemID)
      if type(itemID) == "number" and itemID > 0 then
        local rawQ = RawSlotQuest(bag, slot)
        if rawQ then
          local key = SlotKey(bag, slot, itemID, rawQ)
          present[key] = true
          if not seenBagQuests[key] and not itemTried[key] and IsSoulboundSlot(bag, slot, info) then
            local qID = SlotQuestID(bag, slot)
            if qID then
              seenBagQuests[key] = true
              EnqueueItem({
                key = key,
                bag = bag,
                slot = slot,
                itemID = itemID,
                questID = qID,
                link = Plain(info.hyperlink),
              })
              foundNew = true
            end
          end
        end
      end
    end
  end
  for key in pairs(seenBagQuests) do
    if not present[key] then seenBagQuests[key] = nil end
  end
  for key in pairs(itemTried) do
    if not present[key] then itemTried[key] = nil end
  end
  if foundNew and not ItemPaused() then
    ScheduleItemQueue(ITEM_START_DELAY)
  end
end

local function OnActionBlocked(addon, action)
  if addon == ADDON and pendingItem and type(action) == "string" and action:find("UseContainerItem", 1, true) then
    pendingItem = nil
    itemBlocked = true
    itemQueue = {}
    if not itemBlockedSaid then
      itemBlockedSaid = true
      Helper.Print("The game wants a click to start a quest item here; right-click it in your bags to auto-accept.")
    end
  end
end

local function IsPlayerUnit(unit)
  if Plain(Call(_G.UnitIsPlayer, unit)) == true then return true end
  if Plain(Call(_G.UnitInParty, unit)) == true then return true end
  local inRaid = Plain(Call(_G.UnitInRaid, unit))
  if inRaid == true or (type(inRaid) == "number" and inRaid > 0) then return true end
  local guid = Plain(Call(_G.UnitGUID, unit))
  return type(guid) == "string" and guid:sub(1, 7) == "Player-"
end

local function GroupMemberNamed(name)
  if type(name) ~= "string" or name == "" then return false end
  local inRaid = Plain(Call(_G.IsInRaid)) == true
  local inGroup = inRaid or Plain(Call(_G.IsInGroup)) == true
  if not inGroup then return false end
  local count = inRaid and Plain(Call(_G.GetNumGroupMembers)) or Plain(Call(_G.GetNumSubgroupMembers))
  if type(count) ~= "number" or count <= 0 then count = inRaid and 40 or 4 end
  local prefix = inRaid and "raid" or "party"
  local shortTarget = name:match("^([^%-]+)") or name
  for i = 1, count do
    local unit = prefix .. i
    local rawSame = Call(_G.UnitIsUnit, unit, "player")
    local isSelf = (issecretvalue and issecretvalue(rawSame)) or rawSame == true
    if not isSelf then
      local member = UnitDisplayName(unit)
      if type(member) == "string" and member ~= "" then
        local shortMember = member:match("^([^%-]+)") or member
        if member == name or shortMember == shortTarget then
          return true
        end
      end
    end
  end
  return false
end

local function SharedQuestGiver()
  local validName = UnitDisplayName("questnpc")
  if IsPlayerUnit("questnpc") then
    return true, validName
  end
  if Plain(Call(_G.UnitExists, "questnpc")) == true and Plain(Call(_G.UnitIsPlayer, "questnpc")) == false then
    return false, nil
  end
  if issecretvalue and (Plain(Call(_G.IsInGroup)) == true or Plain(Call(_G.IsInRaid)) == true) then
    local rawGuid = Call(_G.UnitGUID, "questnpc")
    local rawName = Call(_G.UnitName, "questnpc")
    if issecretvalue(rawGuid) or issecretvalue(rawName) then
      return true, nil
    end
  end
  if Plain(Call(_G.UnitExists, "questnpc")) == true then
    return false, nil
  end
  if GroupMemberNamed(validName) then
    return true, validName
  end
  return false, nil
end

local function AcceptDetailQuest(fromLink, fromPopup, questID, sharedBy, fromNPC)
  if Call(QuestFlagsPVP) then
    Say(("%s flags you for PvP: accept it yourself if you want it."):format(Title()))
    return false
  end
  local title = Title()
  last = nil
  if fromNPC then
    questActed = true
    MarkAutoDetail("accept", nil, nil, "questnpc")
  end
  Step()
  if Call(QuestGetAutoAccept) then
    AcknowledgeAutoAcceptQuest()
  else
    AcceptQuest()
  end
  if fromPopup and type(questID) == "number" and questID > 0 and type(_G.RemoveAutoQuestPopUp) == "function" then
    Call(_G.RemoveAutoQuestPopUp, questID)
  end
  if type(fromLink) == "string" and fromLink ~= "" then
    Say(("Accepted %s (from %s)."):format(title, fromLink))
  elseif type(sharedBy) == "string" and sharedBy ~= "" then
    Say(("Accepted %s (shared by %s)."):format(title, sharedBy))
  else
    Say("Accepted " .. title .. ".")
  end
  return true
end

local function OnDetail(startItemID)
  startItemID = Plain(startItemID)
  last = function() OnDetail(startItemID) end
  pendingDetail = nil
  local currentAuto = autoDetail
  autoDetail = nil
  local questID = Plain(Call(_G.GetQuestID))
  if startItemID and startItemID ~= 0 then
    if settings.enabled and settings.acceptItems and not (paused or Call(IsShiftKeyDown) == true) then
      local bag, slot, info, isSoulbound = FindBagQuestItem(questID, startItemID)
      if bag and isSoulbound and type(questID) == "number" and questID > 0
          and type(_G.ShowQuestOffer) == "function" then
        local link = Accessible(info) and Plain(info.hyperlink) or nil
        local key = Accessible(info) and SlotKey(bag, slot, info.itemID, questID) or nil
        if key then
          seenBagQuests[key] = true
          itemTried[key] = true
        end
        local offer = {
          key = key,
          bag = bag,
          slot = slot,
          itemID = startItemID,
          questID = questID,
          link = link,
          isSoulbound = true,
          fromPopup = true,
          at = Call(GetTime) or 0,
        }
        pendingItem = offer
        C_Timer.After(0, function()
          if pendingItem == offer and settings.enabled and settings.acceptItems
              and not (paused or Call(IsShiftKeyDown) == true) and not ItemPaused(true) then
            Call(_G.ShowQuestOffer, questID)
            C_Timer.After(ITEM_USE_TIMEOUT, function()
              if pendingItem == offer then
                pendingItem = nil
                ScheduleItemQueue(ITEM_RESUME_DELAY)
              end
            end)
          elseif pendingItem == offer then
            pendingItem = nil
          end
        end)
      end
    end
    return
  end

  if pendingItem then
    local now = Call(GetTime) or 0
    local fresh = (now - (pendingItem.at or 0)) <= ITEM_USE_TIMEOUT
    local matches = not questID or not pendingItem.questID or questID == pendingItem.questID
    if fresh and matches then
      local current = pendingItem
      pendingItem = nil
      if settings.enabled and settings.acceptItems and not (paused or Call(IsShiftKeyDown) == true)
          and steps < MAX_STEPS then
        if current.isSoulbound == false then return end
        AcceptDetailQuest(current.link, current.fromPopup, questID or current.questID)
        ScheduleItemQueue(ITEM_RESUME_DELAY)
      end
      return
    elseif not fresh then
      pendingItem = nil
    end
  end

  local isShared, sharer = SharedQuestGiver()
  if isShared then
    if not settings.acceptShared or not Ready() then return end
    if Call(QuestGetAutoAccept) and Call(QuestIsFromAreaTrigger) then return end
    AcceptDetailQuest(nil, false, questID, sharer)
    return
  end

  if not Plain(Call(_G.UnitExists, "questnpc")) and type(questID) == "number" and questID > 0 then
    local bag, _, _, isSoulbound = FindBagQuestItem(questID)
    if bag then
      if not isSoulbound then return end
      if settings.enabled and (settings.accept or settings.acceptItems) and Ready() then
        AcceptDetailQuest(nil, false, questID)
      end
      return
    end
  end

  if not settings.accept or not Ready() then return end
  if Call(QuestGetAutoAccept) and Call(QuestIsFromAreaTrigger) then return end -- ditto
  local title = Plain(Call(GetTitleText))
  local fromAuto = IsFreshAutoDetail(currentAuto, questID, title)
  if not settings.acceptGrey then
    local trivial = DetailQuestTrivial(questID, false, title)
    if trivial == true then
      MarkTrivial(questID, title)
      if fromAuto then
        DeclineAutoGrey(questID, title)
      end
      return
    end
    if trivial == nil then
      local reqFn = type(C_QuestLog) == "table" and rawget(C_QuestLog, "RequestLoadQuestByID") or nil
      if type(reqFn) == "function" then
        detailToken = detailToken + 1
        local pending = { questID = questID, title = title, auto = fromAuto, token = detailToken }
        pendingDetail = pending
        Call(reqFn, questID)
        if pendingDetail == pending then
          local tok = pending.token
          C_Timer.After(DETAIL_LOAD_TIMEOUT, function()
            if pendingDetail and pendingDetail.token == tok then
              pendingDetail = nil
            end
          end)
        end
      end
      return
    end
  end
  AcceptDetailQuest(nil, false, questID, nil, true)
end

local function OnQuestDataLoadResult(loadedID, success)
  if not pendingDetail then return end
  local qid = Plain(loadedID)
  if type(qid) ~= "number" or qid ~= pendingDetail.questID then return end
  local pending = pendingDetail
  pendingDetail = nil
  if Plain(success) ~= true then return end
  if not settings.accept or not Ready() then return end
  if _G.QuestFrame and not IsPanelShown(_G.QuestFrame) then return end
  if Plain(Call(_G.GetQuestID)) ~= qid then return end
  if Call(QuestGetAutoAccept) and Call(QuestIsFromAreaTrigger) then return end
  if not settings.acceptGrey then
    local trivial = DetailQuestTrivial(qid, true, pending.title)
    if trivial ~= false then
      if trivial == true then
        MarkTrivial(qid, pending.title)
        if pending.auto then
          DeclineAutoGrey(qid, pending.title)
        end
      end
      return
    end
  end
  AcceptDetailQuest(nil, false, qid, nil, true)
end

local function QuestLogFull()
  if Plain(Call(_G.StaticPopup_Visible, "QUEST_ACCEPT_LOG_FULL")) then
    return true
  end
  if type(C_QuestLog) == "table" then
    local getNum = rawget(C_QuestLog, "GetNumQuestLogEntries")
    local getMax = rawget(C_QuestLog, "GetMaxNumQuestsCanAccept")
    if type(getNum) == "function" and type(getMax) == "function" then
      local _, numQuests = Call(getNum)
      local maxQuests = Plain(Call(getMax))
      numQuests = Plain(numQuests)
      if type(numQuests) == "number" and type(maxQuests) == "number" and maxQuests > 0 and numQuests >= maxQuests then
        return true
      end
    end
  end
  return false
end

local function OnAcceptConfirm(senderName, questTitle)
  if not settings.enabled or not settings.acceptShared or paused or Call(IsShiftKeyDown) == true
      or steps >= MAX_STEPS then
    return
  end
  if QuestLogFull() then return end
  if IsPanelShown(_G.QuestFrame) and Call(QuestFlagsPVP) then
    Say(("%s flags you for PvP: accept it yourself if you want it."):format(Plain(questTitle) or "That quest"))
    return
  end
  Step()
  MaybeEnded()
  Call(_G.ConfirmAcceptQuest)
  Call(_G.StaticPopup_Hide, "QUEST_ACCEPT")
  C_Timer.After(0, function() Call(_G.StaticPopup_Hide, "QUEST_ACCEPT") end)
  local sender = Plain(senderName)
  local rawTitle = Plain(questTitle)
  local title = type(rawTitle) == "string" and rawTitle ~= "" and rawTitle or "a shared quest"
  if type(sender) == "string" and sender ~= "" then
    Say(("Accepted %s (shared by %s)."):format(title, sender))
  else
    Say("Accepted " .. title .. ".")
  end
end

local function Costs()
  local money = Plain(Call(GetQuestMoneyToGet))
  if type(money) == "number" and money > 0 then
    Say(("%s costs %s to hand in: do it yourself if you want to."):format(Title(), Helper.Money and Helper.Money(money) or tostring(money)))
    return true
  end
end

local function OnProgress()
  last = OnProgress
  pendingDetail = nil
  autoDetail = nil
  if not settings.turnIn or not Ready() then return end
  if Plain(Call(IsQuestCompletable)) ~= true or Costs() then return end
  Step()
  CompleteQuest()
end

local function OnComplete()
  last = OnComplete
  pendingDetail = nil
  autoDetail = nil
  if not settings.turnIn or not Ready() or Costs() then return end
  local rawChoices = Call(GetNumQuestChoices)
  if rawChoices == nil or (issecretvalue and issecretvalue(rawChoices)) then return end
  local choices = tonumber(Plain(rawChoices))
  if not choices then return end
  if choices > 1 then
    Say(("Choose your reward for %s."):format(Title()))
    return
  end
  local title = Title()
  questActed = true
  MarkAutoDetail("turnin", nil, nil, "questnpc")
  Step()
  GetQuestReward(choices == 1 and 1 or 0)
  last = nil
  Say("Turned in " .. title .. ".")
end

-- Quest reward vendor-price badges ------------------------------------------------------------------------------

local function CompactMoney(copper)
  if type(copper) ~= "number" or copper <= 0 then return nil end
  copper = math.floor(copper)
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  if g > 0 then
    return s > 0 and ("%dg %ds"):format(g, s) or ("%dg"):format(g)
  end
  if s > 0 then
    return (s < 10 and c > 0) and ("%ds %dc"):format(s, c) or ("%ds"):format(s)
  end
  return ("%dc"):format(c)
end

local function CoinTexture(copper)
  if copper >= 10000 then return "Interface\\MoneyFrame\\UI-GoldIcon" end
  if copper >= 100 then return "Interface\\MoneyFrame\\UI-SilverIcon" end
  return "Interface\\MoneyFrame\\UI-CopperIcon"
end

local function ItemSellPrice(query)
  if not query then return nil end
  local getItemInfo = (type(C_Item) == "table" and rawget(C_Item, "GetItemInfo")) or _G.GetItemInfo
  if type(getItemInfo) ~= "function" then return nil end
  local function extract(ok, ...)
    if not ok then return nil end
    if Plain((select(1, ...))) == nil then return nil end
    local price = Plain((select(11, ...)))
    return type(price) == "number" and price or 0
  end
  return extract(pcall(getItemInfo, query))
end

local function ChoiceItemInfo(choiceIndex, isQuestLog)
  local numItems, itemID, link
  if isQuestLog then
    if type(_G.GetQuestLogChoiceInfo) == "function" then
      local _, _, count, _, _, id = Call(_G.GetQuestLogChoiceInfo, choiceIndex)
      numItems, itemID = count, id
    end
    if type(_G.GetQuestLogItemLink) == "function" then
      link = Call(_G.GetQuestLogItemLink, "choice", choiceIndex)
    end
  else
    if type(_G.GetQuestItemInfo) == "function" then
      local _, _, count, _, _, id = Call(_G.GetQuestItemInfo, "choice", choiceIndex)
      numItems, itemID = count, id
    end
    if type(_G.GetQuestItemLink) == "function" then
      link = Call(_G.GetQuestItemLink, "choice", choiceIndex)
    end
  end
  numItems = Plain(numItems)
  itemID = Plain(itemID)
  link = Plain(link)
  if (type(itemID) ~= "number" or itemID <= 0) and type(link) == "string" then
    itemID = tonumber(link:match("item:(%d+)"))
  end
  local count = type(numItems) == "number" and numItems > 0 and numItems or 1
  return itemID, link, count
end

local function SolidTexture(parent, layer, r, g, b, a)
  local W = Helper.Widgets
  if W and W.Solid then return W.Solid(parent, layer, r, g, b, a) end
  local tex = parent:CreateTexture(nil, layer)
  if tex and tex.SetColorTexture then tex:SetColorTexture(r, g, b, a) end
  return tex
end

local function AddBorder(parent, layer, thickness, r, g, b, a, target)
  local function edge(p1, p2, x1, y1, x2, y2, dimMethod)
    local tex = SolidTexture(parent, layer, r, g, b, a)
    if target then
      tex:SetPoint(p1, target, p1, x1, y1)
      tex:SetPoint(p2, target, p2, x2, y2)
    else
      tex:SetPoint(p1)
      tex:SetPoint(p2)
    end
    tex[dimMethod](tex, thickness)
  end
  local pad = target and 1 or 0
  edge("TOPLEFT", "TOPRIGHT", -pad, pad, pad, pad, "SetHeight")
  edge("BOTTOMLEFT", "BOTTOMRIGHT", -pad, -pad, pad, -pad, "SetHeight")
  edge("TOPLEFT", "BOTTOMLEFT", -pad, pad, -pad, -pad, "SetWidth")
  edge("TOPRIGHT", "BOTTOMRIGHT", pad, pad, pad, -pad, "SetWidth")
end

local function EnsureRewardBadge(button)
  local existing = rewardBadges[button]
  if existing then return existing end
  local W = Helper.Widgets
  local badge = CreateFrame("Frame", nil, button)
  badge:SetAllPoints(button)
  badge:EnableMouse(false)
  local level = Call(button.GetFrameLevel, button)
  badge:SetFrameLevel((type(level) == "number" and level or 1) + 6)

  local anchor = Accessible(button.Icon) and button.Icon or button
  AddBorder(badge, "OVERLAY", 1.5, .96, .78, .22, .92, anchor)

  local pill = CreateFrame("Frame", nil, badge)
  pill:EnableMouse(false)
  pill:SetPoint("TOPLEFT", anchor, "TOPLEFT", -1, 1)
  pill:SetHeight(14)
  local pillLevel = Call(badge.GetFrameLevel, badge)
  pill:SetFrameLevel((type(pillLevel) == "number" and pillLevel or 1) + 1)
  local bg = SolidTexture(pill, "BACKGROUND", .06, .07, .09, .92)
  bg:SetAllPoints()
  AddBorder(pill, "BORDER", 1, .95, .78, .22, .88)

  local coin = pill:CreateTexture(nil, "ARTWORK")
  coin:SetSize(10, 10)
  coin:SetPoint("LEFT", pill, "LEFT", 3, 0)

  local label = W and W.Font and W.Font(pill, "micro") or pill:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  if label.SetFont and _G.STANDARD_TEXT_FONT then label:SetFont(_G.STANDARD_TEXT_FONT, 10, "OUTLINE") end
  label:SetPoint("LEFT", coin, "RIGHT", 2, 0)
  label:SetTextColor(1, .88, .32)

  function badge:ShowPrice(copper)
    local text = CompactMoney(copper)
    if not text then self:Hide(); return end
    coin:SetTexture(CoinTexture(copper))
    label:SetText(text)
    self.copper = copper
    self.text = text
    local maxTextW = math.max(16, math.ceil(#text * 10) + 4)
    local w = Plain(Call(label.GetUnboundedStringWidth, label))
    if not (type(w) == "number" and w == w and w > 0 and w <= maxTextW) then
      w = Plain(Call(label.GetStringWidth, label))
    end
    if not (type(w) == "number" and w == w and w > 0 and w <= maxTextW) then
      w = #text * 6
    end
    pill:SetWidth(math.max(28, math.min(96, math.ceil(w) + 18)))
    self:Show()
  end

  badge:Hide()
  rewardBadges[button] = badge
  return badge
end

local function HideRewardBadges(onlyFrame)
  for _, badge in pairs(rewardBadges) do
    if not onlyFrame or badge.ownerFrame == onlyFrame then
      badge:Hide()
    end
  end
  if not onlyFrame then
    pendingRewardItems = {}
  end
end

local function IsRewardsVisible(rewardsFrame)
  if not IsPanelShown(rewardsFrame) then return false end
  if rewardsFrame.IsVisible and Plain(Call(rewardsFrame.IsVisible, rewardsFrame)) == false then
    return false
  end
  local isQuestLog = Accessible(_G.QuestInfoFrame) and Plain(_G.QuestInfoFrame.questLog) == true
  if rewardsFrame == _G.QuestInfoRewardsFrame and not isQuestLog
      and Accessible(_G.QuestFrame) and not IsPanelShown(_G.QuestFrame) then
    return false
  end
  return true
end

local function RefreshRewardBadges(targetFrame, fromDisplay)
  local rewardsFrame = targetFrame
    or (Accessible(_G.QuestInfoFrame) and Plain(_G.QuestInfoFrame.rewardsFrame))
    or _G.QuestInfoRewardsFrame
  if not settings or not settings.enabled or not settings.rewardValue then
    HideRewardBadges()
    return
  end
  local ready = Accessible(rewardsFrame)
    and (fromDisplay and IsPanelShown(rewardsFrame) or IsRewardsVisible(rewardsFrame))
  if not ready then
    HideRewardBadges(rewardsFrame)
    return
  end
  HideRewardBadges(rewardsFrame)
  local buttons = rewardsFrame.RewardButtons
  if not Accessible(buttons) then return end

  local entries = {}
  for _, button in ipairs(buttons) do
    local ot = Accessible(button) and Plain(button.objectType) or nil
    if Accessible(button) and Call(button.IsShown, button) == true
        and Plain(button.type) == "choice" and (ot == nil or ot == "item") then
      local choiceIndex = Plain(Call(button.GetID, button))
      if type(choiceIndex) == "number" and choiceIndex > 0 then
        entries[#entries + 1] = { button = button, index = choiceIndex }
      end
    end
  end
  if #entries < 2 then return end

  local isQuestLog = (rewardsFrame == _G.MapQuestInfoRewardsFrame)
    or (Accessible(_G.QuestInfoFrame) and Plain(_G.QuestInfoFrame.questLog) == true)
  local missing = false
  local best = 0
  for _, entry in ipairs(entries) do
    local itemID, link, count = ChoiceItemInfo(entry.index, isQuestLog)
    local unitPrice = ItemSellPrice(itemID or link)
    if unitPrice == nil then
      missing = true
      if itemID and not failedRewardItems[itemID] then
        pendingRewardItems[itemID] = true
        if type(C_Item) == "table" and type(rawget(C_Item, "RequestLoadItemDataByID")) == "function" then
          Call(C_Item.RequestLoadItemDataByID, itemID)
        end
      end
    else
      local total = unitPrice * count
      entry.copper = total
      if total > best then best = total end
    end
  end
  if missing or best <= 0 then return end

  for _, entry in ipairs(entries) do
    if entry.copper == best then
      local badge = EnsureRewardBadge(entry.button)
      badge.ownerFrame = rewardsFrame
      badge:ShowPrice(best)
    end
  end
end

Talk.CompactMoney = CompactMoney
Talk.RefreshRewardBadges = RefreshRewardBadges
function Talk.RewardBadge(button) return rewardBadges[button] end

-- The buttons ----------------------------------------------------------------------------------------------------

-- Flips one switch (a button, key binding or menu entry) as an undoable settings edit.
function Talk.Flip(word)
  local switch = BY_WORD[word]
  if not switch or not Helper.commands.talk then return end
  local value = not settings[switch.key]
  local run = function() Helper.commands.talk(switch.word .. (value and " on" or " off")) end
  if Helper.Store then Helper.Store.Edit("talk", switch.label .. (value and " on" or " off"), run) else run() end
end

local function Paint()
  if not strip then return end
  for _, button in ipairs(strip.buttons) do
    local on = settings.enabled and settings[button.switch.key]
    button.setDot(on)
    button.label:SetText(button.switch.label)
    local W = Helper.Widgets
    local setFill = W and W.SetColor or function(t, r, g, b, a) t:SetColorTexture(r, g, b, a) end
    -- On: a filled green button with white text; off: dim. Readable without hovering.
    if on then
      setFill(button.bg, .10, .48, .24, .95)
      if button.border and W and W.SetColor then W.SetColor(button.border, .24, .82, .48, .65) end
      button.label:SetTextColor(1, 1, 1)
    else
      setFill(button.bg, .13, .19, .23, .75)
      if button.border and W and W.SetColor then W.SetColor(button.border, 1, 1, 1, .085) end
      button.label:SetTextColor(.62, .66, .70)
    end
  end
end

-- The tooltip goes beside the strip, never over it. The strip sits above a window near the top of the
-- screen, so a tooltip anchored above it is pushed back down over the buttons by the screen edge.
local function ShowTip(button)
  local switch, on = button.switch, settings.enabled and settings[button.switch.key]
  GameTooltip:SetOwner(button, "ANCHOR_NONE")
  GameTooltip:SetText(switch.label .. (on and ": on" or ": off"), 1, 1, 1)
  GameTooltip:AddLine(switch.tip, nil, nil, nil, true)
  GameTooltip:AddLine("Click to turn it " .. (on and "off" or "on")
    .. ". Hold Shift while you start talking to an NPC to do it all yourself that time.", .8, .8, .8, true)
  GameTooltip:AddLine("Move or hide these buttons on the Talk & quests page.", .6, .6, .6, true)
  GameTooltip:Show()
  GameTooltip:ClearAllPoints()
  local right, screen, width = strip:GetRight(), UIParent:GetRight(), GameTooltip:GetWidth()
  local fits = true
  if right and screen and width then
    fits = right * strip:GetEffectiveScale() + 6 + width * GameTooltip:GetEffectiveScale()
      <= screen * UIParent:GetEffectiveScale()
  end
  if fits then
    GameTooltip:SetPoint("TOPLEFT", strip, "TOPRIGHT", 6, 0)
  else
    GameTooltip:SetPoint("TOPRIGHT", strip, "TOPLEFT", -6, 0)
  end
end

local function Place(host)
  if not strip or not host then return end
  strip:SetParent(host)
  strip:ClearAllPoints()
  if settings.buttons == "bottom" then
    strip:SetPoint("TOPRIGHT", host, "BOTTOMRIGHT", -4, -2)
  else
    strip:SetPoint("BOTTOMRIGHT", host, "TOPRIGHT", -4, 2)
  end
  strip:SetFrameStrata("HIGH")
  strip:SetShown(settings.enabled and settings.buttons ~= "hidden")
  Paint()
end

local function Build()
  local W = Helper.Widgets
  if strip or not W then return strip end
  strip = CreateFrame("Frame", "ReadyToWorkTalkButtons", UIParent)
  strip:SetSize(3 * 86 + 8, 24)
  strip.buttons = {}
  for i, switch in ipairs(SWITCHES) do
    local button = W.Button(strip, switch.label)
    button.switch = switch
    button:SetSize(84, 22)
    button:SetPoint("RIGHT", strip, "RIGHT", -(3 - i) * 86, 0)
    button.label:ClearAllPoints(); button.label:SetPoint("CENTER", 5, 0)
    local setDot, dot = W.Dot(button)
    dot:SetPoint("RIGHT", button.label, "LEFT", -5, 0)
    button.setDot = setDot
    button:SetScript("OnClick", function(self)
      Talk.Flip(switch.word)
      if GameTooltip:IsOwned(self) then ShowTip(self) end
    end)
    button:SetScript("OnEnter", ShowTip)
    button:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
    strip.buttons[i] = button
  end
  return strip
end

local function Hosted(host)
  Shown(host)
  if not host or not settings.enabled then return end
  Build()
  Place(host)
end

local function DispatchNPCEvent(host, preferredUnit, runFn)
  local oppositeShown = (host == _G.QuestFrame and IsPanelShown(_G.GossipFrame))
    or (host == _G.GossipFrame and IsPanelShown(_G.QuestFrame))
  local switched = SyncConversationNPC(preferredUnit)
  if Call(IsShiftKeyDown) == true then paused = true end
  local replacing = (type(C_PlayerInteractionManager) == "table"
    and type(C_PlayerInteractionManager.IsReplacingUnit) == "function"
    and Plain(Call(C_PlayerInteractionManager.IsReplacingUnit)) == true)
    or (switched and oppositeShown)
  Hosted(host)
  replaceToken = replaceToken + 1
  if replacing and type(C_Timer) == "table" and type(C_Timer.After) == "function" then
    local tok = replaceToken
    C_Timer.After(REPLACE_UNIT_DELAY, function()
      if tok ~= replaceToken then return end
      if host and not IsPanelShown(host) then return end
      SyncConversationNPC(preferredUnit)
      Hosted(host)
      runFn()
    end)
  else
    runFn()
  end
end

function Talk.Refresh()
  SyncAcceptItemsState()
  RefreshRewardBadges()
  local host = (GossipFrame and GossipFrame:IsShown() and GossipFrame) or (QuestFrame and QuestFrame:IsShown() and QuestFrame)
  if not strip and settings and settings.enabled and host then
    Build()
  end
  if not strip then return end
  if host then Place(host) else strip:Hide() end
end

-- Status lines for the home page and the Status card.
function Talk.Status()
  local parts = {}
  for _, switch in ipairs(SWITCHES) do
    parts[#parts + 1] = switch.label .. ": " .. (settings[switch.key] and "on" or "off")
  end
  local lines = { table.concat(parts, " · ") }
  if settings.acceptItems then
    lines[#lines + 1] = "Soulbound quest items: on"
  end
  if settings.acceptShared then
    lines[#lines + 1] = "Shared party quests: on"
  end
  return lines
end

function Talk.StatusChips()
  local chips = {}
  for _, switch in ipairs(SWITCHES) do
    local on = settings and settings[switch.key] == true
    chips[#chips + 1] = { label = switch.label, value = on and "On" or "Off", tone = on and "accent" or "dim" }
  end
  local itemsOn = settings and settings.acceptItems == true
  chips[#chips + 1] = {
    label = "Quest items",
    value = itemsOn and "Soulbound" or "Off",
    tone = itemsOn and "accent" or "dim",
  }
  local sharedOn = settings and settings.acceptShared == true
  chips[#chips + 1] = {
    label = "Party shares",
    value = sharedOn and "On" or "Off",
    tone = sharedOn and "accent" or "dim",
  }
  return chips
end

Talk.MAX_STEPS = MAX_STEPS

Helper.Feature(function()
  settings = Helper.db.talk
  if settings.buttons ~= "top" and settings.buttons ~= "bottom" and settings.buttons ~= "hidden" then settings.buttons = "top" end
  lastAcceptItems = settings.enabled == true and settings.acceptItems == true
  SnapshotBagQuests()

  Helper.On("GOSSIP_SHOW", function()
    DispatchNPCEvent(GossipFrame, "npc", OnGossip)
  end)
  Helper.On("GOSSIP_CLOSED", function(continuing)
    if Plain(continuing) ~= true then MaybeEnded() end
    Talk.Refresh()
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("QUEST_GREETING", function()
    DispatchNPCEvent(QuestFrame, "questnpc", OnGreeting)
  end)
  Helper.On("QUEST_DETAIL", function(startItemID)
    for k in pairs(failedRewardItems) do failedRewardItems[k] = nil end
    local cleanStart = Plain(startItemID)
    DispatchNPCEvent(QuestFrame, "questnpc", function()
      OnDetail(cleanStart)
      RefreshRewardBadges()
    end)
  end)
  Helper.On("QUEST_PROGRESS", function()
    DispatchNPCEvent(QuestFrame, "questnpc", OnProgress)
  end)
  Helper.On("QUEST_COMPLETE", function()
    for k in pairs(failedRewardItems) do failedRewardItems[k] = nil end
    DispatchNPCEvent(QuestFrame, "questnpc", function()
      OnComplete()
      RefreshRewardBadges()
    end)
  end)
  Helper.On("QUEST_ACCEPT_CONFIRM", function(senderName, questTitle) OnAcceptConfirm(senderName, questTitle) end)
  Helper.On("QUEST_DATA_LOAD_RESULT", function(questID, success) OnQuestDataLoadResult(questID, success) end)
  Helper.On("QUEST_FINISHED", function()
    pendingDetail = nil
    for k in pairs(failedRewardItems) do failedRewardItems[k] = nil end
    HideRewardBadges()
    MaybeEnded()
    Talk.Refresh()
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  local function OnRewardItemLoaded(rawID, success)
    local itemID = Plain(rawID)
    if type(itemID) == "number" and pendingRewardItems[itemID] then
      pendingRewardItems[itemID] = nil
      if Plain(success) == false then
        failedRewardItems[itemID] = true
        return
      end
      RefreshRewardBadges()
    end
  end
  Helper.On("GET_ITEM_INFO_RECEIVED", OnRewardItemLoaded)
  Helper.On("ITEM_DATA_LOAD_RESULT", OnRewardItemLoaded)
  if type(hooksecurefunc) == "function" then
    if not displayHooked and type(_G.QuestInfo_Display) == "function" then
      displayHooked = true
      hooksecurefunc("QuestInfo_Display", function() RefreshRewardBadges(nil, true) end)
    end
    if not showRewardsHooked and type(_G.QuestInfo_ShowRewards) == "function" then
      showRewardsHooked = true
      hooksecurefunc("QuestInfo_ShowRewards", function() RefreshRewardBadges(nil, true) end)
    end
  end
  Helper.On("BAG_UPDATE_DELAYED", function()
    ScanLootedQuestItems()
  end)
  Helper.On("LOOT_OPENED", function()
    itemBusy.loot = true
  end)
  Helper.On("LOOT_CLOSED", function()
    itemBusy.loot = nil
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
    local clean = Plain(kind)
    itemBusy[clean or "window"] = true
  end)
  Helper.On("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
    local clean = Plain(kind)
    itemBusy[clean or "window"] = nil
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("TRADE_SHOW", function()
    itemBusy.trade = true
  end)
  Helper.On("TRADE_CLOSED", function()
    itemBusy.trade = nil
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("PLAYER_REGEN_ENABLED", function()
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("PLAYER_UNGHOST", function()
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("MODIFIER_STATE_CHANGED", function()
    if Call(IsShiftKeyDown) ~= true then
      ScheduleItemQueue(ITEM_RESUME_DELAY)
    end
  end)
  Helper.OnUnit("UNIT_SPELLCAST_STOP", { "player" }, function()
    ScheduleItemQueue(ITEM_RESUME_DELAY)
  end)
  Helper.On("PLAYER_ENTERING_WORLD", function()
    for kind in pairs(itemBusy) do itemBusy[kind] = nil end
    pendingItem = nil
    if not bagSnapshotted then
      SnapshotBagQuests()
    end
    ScheduleItemQueue(2)
  end)
  Helper.On("ADDON_ACTION_BLOCKED", OnActionBlocked)
  Helper.On("ADDON_ACTION_FORBIDDEN", OnActionBlocked)

  Helper.commands.talk = function(rest)
    local word, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    local switch = BY_WORD[word]
    if switch then
      local value
      if arg == "on" then value = true elseif arg == "off" then value = false else value = not settings[switch.key] end
      settings[switch.key] = value
      Helper.Print(("%s %s."):format(switch.label, value and "on" or "off"))
      Paint()
      if value and settings.enabled and last and (IsPanelShown(_G.GossipFrame) or IsPanelShown(_G.QuestFrame)) then
        last()
      end
    elseif word == "shared" and (arg == "" or arg == "on" or arg == "off") then
      local value
      if arg == "on" then value = true elseif arg == "off" then value = false else value = not settings.acceptShared end
      settings.acceptShared = value
      Helper.Print("Auto-accepting shared party quests " .. (value and "on." or "off."))
      if value and settings.enabled and QuestFrame and QuestFrame:IsShown() and SharedQuestGiver() and last then
        last()
      end
    elseif word == "items" and (arg == "" or arg == "on" or arg == "off") then
      local value
      if arg == "on" then value = true elseif arg == "off" then value = false else value = not settings.acceptItems end
      settings.acceptItems = value
      SyncAcceptItemsState()
      Helper.Print("Auto-accepting soulbound quest items " .. (value and "on." or "off."))
    elseif word == "reward" and (arg == "" or arg == "on" or arg == "off") then
      local value
      if arg == "on" then value = true elseif arg == "off" then value = false else value = not settings.rewardValue end
      settings.rewardValue = value
      RefreshRewardBadges()
      Helper.Print("Highlighting the highest vendor-price quest reward " .. (value and "on." or "off."))
    elseif word == "grey" and (arg == "on" or arg == "off") then
      settings.acceptGrey = arg == "on"
      Helper.Print("Accepting grey (low-level) quests " .. arg .. ".")
      if settings.acceptGrey and settings.enabled and settings.accept
          and (IsPanelShown(GossipFrame) or IsPanelShown(QuestFrame)) and last then
        last()
      end
    elseif word == "chat" and (arg == "on" or arg == "off") then
      settings.chat = arg == "on"
      Helper.Print("Chat lines for accepted and handed-in quests " .. arg .. ".")
    elseif word == "buttons" and (arg == "top" or arg == "bottom" or arg == "hidden") then
      settings.buttons = arg
      Helper.Print(arg == "hidden" and "The Skip talk, Accept and Turn in buttons are hidden; Settings, key bindings and /rtw talk still switch them."
        or ("The Skip talk, Accept and Turn in buttons sit %s the dialogue window."):format(arg == "top" and "above" or "below"))
      Talk.Refresh()
    elseif word == "on" or word == "off" or word == "" then
      Helper.Toggle(settings, word, "Talk & quests")
      Talk.Refresh()
    else
      Helper.Print("/rtw talk [on|off|skip|accept|turnin|shared [on|off]|items [on|off]|reward [on|off]|grey on|off|chat on|off|buttons top|bottom|hidden]")
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw talk skip | accept | turnin | shared | items - skip chat, accept NPC/shared/item quests, or turn in"
end)
