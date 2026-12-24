-- Bar profiles: named action bar layouts ("Raid healing", "Group healing"), as many as you like, for each
-- character. A profile holds what was in every action slot (1-180: all bars, stance and stealth pages, the
-- extra bars) and remembers which spec it was saved in. Loading one puts it on the spec you are in.
-- The swap button and its fan are in BarSwap.lua; the menu row in Minimap.lua.
--
-- Keeping specs apart:
--   * Only the active spec's bars can be read or changed (the game swaps the bars with the spec), so a save
--     reads, and a load changes, the active spec only. Profiles from the other spec are listed apart, and
--     chat names both specs when one is loaded.
--   * Menu entries, fan tiles and the name box carry the spec they were made for: used after a spec switch,
--     they are refused, never applied to the other spec.
--   * Nothing is saved or loaded while the bars are still arriving: for 3 quiet seconds (at most 15) after
--     logging in or switching spec, while casting (a spec switch is a cast), or on a vehicle bar; loading
--     also waits for the end of combat and an empty cursor.
--   * A load re-checks the active spec, combat and the cursor before every slot and stops if any changed.
-- Updating ("adjust things for this current profile, update it, and move on"):
--   * Only the profile loaded on the spec you are in, whichever spec it was saved in; you can't pick another
--     one (1.19.0's "update" could overwrite any profile from either spec: "I don't see the point in that").
--     1.21.0 also refused a profile saved in the other spec, so the option never appeared for it ("Did you
--     hardcode this shit to only do one fucking spec?").
--   * Offered only once you have changed the bars since that profile was loaded, saved or updated on this
--     spec. Each spec keeps the bars as they were then (`base`). Comparing with the profile itself instead
--     counted every button a load couldn't place (a talent spell of the other spec, an item no longer carried)
--     as a change, right after loading.
--   * Writes only the slots you changed: the rest of the profile stays as saved. Where the profile has a button
--     that wasn't on these bars when the record was made (this spec couldn't place it: the other spec's
--     talents, an item not carried, a mount; or it was changed from the other spec since), you can't see what
--     you would replace: emptying that slot (dragging off what a load left there) is never written, and putting
--     a button there makes the update ask first, naming both. (The first review lost TestHeal's Water Shield
--     when the stray Chain Heal a load left in its slot was dragged off; the third lost a button moved into such
--     a slot when it was left out instead.) Emptied slots alone are offered as "why can't it take your
--     changes?", never silently missing.
--   * Records from builds before 1.21.1 have no `base`, and updating a profile also loaded on the other spec
--     gives that spec a copy of the profile instead: a guess, counting only slots that can't be leftovers. A
--     guess becomes a real record the first time it is read. An undo back to a profile with no record counts
--     from the bars it puts back.
--   * The game reports slot changes at once, inside PlaceAction: during a load or undo they are ReadyToWork's
--     own, and the undo keeps a copy of the record, not the record itself (the third review: load, then undo,
--     made up a change).
--   * A crash right after a load leaves the record of the profile loaded before (SavedVariables are written
--     only at /reload or logout). When the bars hold none of the loaded profile's own buttons where it and
--     another profile differ, and some of the other's, an update asks first.
--   * Not while something is on the cursor (a button being dragged reads as an empty slot).
--   * The profile keeps the spec it was saved in. No earlier copy is kept. Renaming, and deleting (asked
--     first), are the only other changes.
-- Undoing:
--   * Every load first keeps the bars as they were, per spec: "Undo the last load" (again: redo).
--   * A load only changes slots it could also put back: mounts, pets, items you no longer carry, spells this
--     spec doesn't know and anything else ReadyToWork can't place are left where they are.
-- Spells are put back by spell ID, or the highest rank you know of the same spell; macros by name (the game
-- names a macro button's spell, not the macro); items only while you have them.
local _, Helper = ...

local SETTLE_SECONDS, SETTLE_LIMIT = 3, 15
local ZONE_SETTLE_SECONDS, WIPE_DEBOUNCE = 1.2, 0.35
local RESCAN_WINDOW, LEARNED_WINDOW = 5, 10
local APPLY_BATCH = 5
local PROBLEMS_SHOWN = 6
local NAME_LIMIT = 32
local T                                   -- Helper.BarTools (MaxSpells.lua)
local settings                            -- Helper.db.barProfiles
local unsettledSince, unsettledUntil, settleTimer, settleScheduledAt -- bars loading after login or a spec switch
local activeSettleSeconds = SETTLE_SECONDS
local settleToken = 0
local SyncAutoUpdate, SyncPendingSlots, NoteUnlearnedSavedSpells, HasPendingWork, Character, CancelAutoWork, pendingTimer, pendingUpdate
local RestoreWipedSlots, HasWipeWork, TalentPoints
local lastSpent, respecArmed, respecSession = {}, nil, nil
local talentRescanUntil, talentRescanPending = nil, {}
local supersededCheckPending = {}
local justLearned, seenUnlearned = {}, {}
local applying = false   -- a load or undo is changing the slots (see Apply)
local activeLoad
local wipeState = {
  preZone = nil,            -- { spec, key, slots, spent, at } captured on PLAYER_LEAVING_WORLD
  zoneEdited = {},          -- [slot] = true edited by player while unsettled after zoning
  userEmptied = {},         -- [spec] = { [slot] = true } explicitly dragged off by player
  suspects = {},            -- [spec] = { [slot] = true } emptied by non-user ACTIONBAR_SLOT_CHANGED
  fullScan = {},            -- [spec] = true
  pending = {},             -- [spec] = true deferred wipe check (combat/cursor/cast/applying)
  combatAnnounced = {},     -- [spec] = true
  failed = {},              -- [failKey] = true
  timer = nil,
  job = nil,
  queuedLoad = nil,         -- { key, name, spec, onComplete } clicked in combat
}

local function WipeGuardOn()
  return settings ~= nil and settings.enabled == true and settings.wipeGuard ~= false
end

local function ClearFailedWipeSlots()
  for k in pairs(wipeState.failed) do wipeState.failed[k] = nil end
end

local function ClearUserEmptied(spec)
  if spec then
    wipeState.userEmptied[spec] = nil
  else
    wipeState.userEmptied = {}
  end
end

local function SlotOccupied(slot)
  local has = C_ActionBar and C_ActionBar.HasAction or HasAction
  if type(has) ~= "function" then
    return true
  end
  local ok, occupied = pcall(has, slot)
  if not ok or T.Secret(occupied) then
    return true
  end
  return occupied == true
end

local function CancelWipeTimer()
  if wipeState.timer and type(wipeState.timer.Cancel) == "function" then
    wipeState.timer:Cancel()
  end
  wipeState.timer = nil
end

local function CancelWipeJob()
  local job = wipeState.job
  if not job then return end
  job.cancelled = true
  wipeState.job = nil
  if not activeLoad and applying then
    applying = false
    T.EndOurs()
  end
end

local function ClearWipeTracking(spec)
  CancelWipeTimer()
  CancelWipeJob()
  if spec then
    wipeState.suspects[spec] = nil
    wipeState.fullScan[spec] = nil
    wipeState.pending[spec] = nil
    wipeState.combatAnnounced[spec] = nil
    if wipeState.preZone and wipeState.preZone.spec == spec then
      wipeState.preZone = nil
    end
  else
    wipeState.suspects = {}
    wipeState.fullScan = {}
    wipeState.pending = {}
    wipeState.combatAnnounced = {}
    wipeState.preZone = nil
    wipeState.zoneEdited = {}
  end
end

local function RespecArmedFor(spec)
  if not respecArmed then return false end
  if not spec or respecArmed.spec ~= spec or GetTime() > respecArmed.untilAt then
    respecArmed = nil
    return false
  end
  return true
end

local Bars = {}
Helper.BarLayouts = Bars
Bars.NAME_LIMIT = NAME_LIMIT

local function Say(text)
  Helper.Print(text)
end

local function Report(text)
  if settings and settings.reportChat and not (Helper.ChatMuted and Helper.ChatMuted()) then
    Helper.Print(text)
  end
end

local function SpecName(spec)
  return "Spec " .. tostring(spec)
end
Bars.SpecName = SpecName

local function When(at)
  return type(at) == "number" and date("%d %b %H:%M", at) or "?"
end

-- Tells the swap button (BarSwap.lua) that profiles or the active one changed.
local function Changed()
  if Bars.onChange then
    Bars.onChange()
  end
end

-- The active spec group (1 or 2), or nil when the game won't say. A client without spec groups has one.
function Bars.ActiveSpec()
  local info = C_SpecializationInfo
  if not info or type(info.GetActiveSpecGroup) ~= "function" then
    return 1
  end
  local ok, group = pcall(info.GetActiveSpecGroup)
  if ok and T.Number(group) and group >= 1 and group % 1 == 0 then
    return group
  end
end

local function Unsettling()
  return unsettledSince ~= nil and GetTime() < unsettledUntil
end

local function CancelSettleTimer()
  if settleTimer and type(settleTimer.Cancel) == "function" then
    settleTimer:Cancel()
  end
  settleTimer, settleScheduledAt = nil, nil
  settleToken = settleToken + 1
end

local function ShouldScheduleSettleSync()
  if not settings or not settings.enabled then return false end
  if pendingUpdate ~= nil then return true end
  if HasPendingWork and HasPendingWork() then return true end
  if WipeGuardOn() and (wipeState.preZone ~= nil or (HasWipeWork and HasWipeWork())) then return true end
  local spec = Bars.ActiveSpec()
  local character = spec and Character and Character(false)
  return character ~= nil and character.active[spec] ~= nil
end

local function Unsettle(wantSync, settleDuration)
  local now = GetTime()
  -- (a wait that ran out unchecked starts afresh: keeping its old start skipped the wait after a later switch)
  if not Unsettling() then
    unsettledSince = now
    activeSettleSeconds = SETTLE_SECONDS
  end
  if type(settleDuration) == "number" and settleDuration > 0 then
    activeSettleSeconds = settleDuration
  end
  local newUntil = math.min(now + activeSettleSeconds, unsettledSince + SETTLE_LIMIT)
  unsettledUntil = newUntil
  if wantSync == false then
    CancelSettleTimer()
    return
  end
  local needSync = (wantSync == true and ShouldScheduleSettleSync())
    or (wantSync == nil and (settleTimer ~= nil or pendingUpdate ~= nil
      or (HasPendingWork and HasPendingWork()) or (HasWipeWork and HasWipeWork())))
  if not needSync then
    return
  end
  if settleTimer and settleScheduledAt and newUntil <= settleScheduledAt + 0.05 then
    return
  end
  CancelSettleTimer()
  local token = settleToken
  settleScheduledAt = newUntil
  local delay = math.max(0.05, newUntil - now + 0.2)
  local function finish()
    if token ~= settleToken then return end
    settleTimer, settleScheduledAt = nil, nil
    if SyncPendingSlots then SyncPendingSlots(nil, true) end
    if RestoreWipedSlots then RestoreWipedSlots(nil) end
    if NoteUnlearnedSavedSpells then NoteUnlearnedSavedSpells(Bars.ActiveSpec()) end
    if SyncAutoUpdate then SyncAutoUpdate(true) end
  end
  if C_Timer and type(C_Timer.NewTimer) == "function" then
    settleTimer = C_Timer.NewTimer(delay, finish)
  elseif C_Timer and type(C_Timer.After) == "function" then
    settleTimer = true
    C_Timer.After(delay, finish)
  end
end

local function Settled()
  if unsettledSince and GetTime() >= unsettledUntil then
    unsettledSince = nil
  end
  if unsettledSince then
    return false
  end
  local info = C_SpecializationInfo
  if info and type(info.IsInitialized) == "function" then
    local ok, ready = pcall(info.IsInitialized)
    if ok and not T.Secret(ready) and ready == false then
      return false
    end
  end
  return true
end

local function Casting()
  for _, read in ipairs({ UnitCastingInfo, UnitChannelInfo }) do
    if type(read) == "function" then
      local ok, name = pcall(read, "player")
      if ok and (T.Secret(name) or name ~= nil) then
        return true
      end
    end
  end
  return false
end

local function CursorKind()
  local ok, kind, a = pcall(GetCursorInfo)
  if not ok or T.Secret(kind) or T.Secret(a) then
    return "unknown"
  end
  return kind, a
end

-- Why the bars can't be read now (nil when they can).
local function ReadBlocker()
  if applying then
    return "a bar profile is still loading"
  end
  if not Settled() then
    return "your bars are still loading after logging in or switching spec; try again in a few seconds"
  end
  if Casting() then
    return "wait until your cast finishes"
  end
  if T.TemporaryBar() then
    return "leave the vehicle or special bar first"
  end
end

-- Why the bars can't be changed now (nil when they can).
local function ChangeBlocker()
  if T.Locked() then
    return "bars can only be changed out of combat"
  end
  local why = ReadBlocker()
  if why then
    return why
  end
  if CursorKind() ~= nil then
    return "put down what is on your cursor first"
  end
end

-- Reading slots -------------------------------------------------------------------------------------------

local function MacroName(slot)
  local getText = C_ActionBar and C_ActionBar.GetActionText
  if type(getText) ~= "function" then
    return nil
  end
  local ok, text = pcall(getText, slot)
  if ok and T.Text(text) then
    return text
  end
end

local function macroAt(index)
  if not T.Number(index) or index<=0 then return end
  local ok,name,_,body=pcall(GetMacroInfo,index)
  if ok and T.Text(name) and type(body)=="string" and not T.Secret(body) then
    return {kind="macro",name=name,body=body,scope=index>(MAX_ACCOUNT_MACROS or 120) and "character" or "account"}
  end
end
-- Every macro, read once per frame (a profile comparison asks about each macro slot; reading 150 macros for
-- each one made thousands of calls per update).
local macroCache, macroCacheAt = nil, nil
local function Macros()
  local now = type(GetTime) == "function" and GetTime() or nil
  if macroCache and now and macroCacheAt == now then
    return macroCache
  end
  macroCache, macroCacheAt = {}, now
  for index = 1, (MAX_ACCOUNT_MACROS or 120) + (MAX_CHARACTER_MACROS or 30) do
    local m = macroAt(index)
    if m then
      m.index = index
      macroCache[#macroCache + 1] = m
    end
  end
  return macroCache
end

local function NormalizeMacroBody(body)
  if type(body) ~= "string" then return nil end
  return body:gsub("\r\n", "\n"):gsub("%s+$", "")
end

-- The macro a saved button means: by name (and account or character scope, when saved). The text only tells
-- apart macros that share a name, so editing a macro's text keeps it in every profile. nil when no macro has
-- the name, or several do and none has the saved text.
local function resolveMacro(want)
  local named, exact = 0, nil
  local only
  local wantBody = NormalizeMacroBody(want.body)
  for _, m in ipairs(Macros()) do
    if m.name == want.name and (not want.scope or want.scope == m.scope) then
      named = named + 1
      only = m.index
      if wantBody and wantBody == NormalizeMacroBody(m.body) and not exact then
        exact = m.index
      end
    end
  end
  if exact then
    return exact
  end
  return named == 1 and only or nil
end
local itemNameCache = {}
local failedUnownedItems = {}
local failedPendingSpells = {}
local function ClearFailedPendingSpells()
  for k in pairs(failedPendingSpells) do failedPendingSpells[k] = nil end
end
local function ItemName(id)
  if itemNameCache[id] then
    return itemNameCache[id]
  end
  if C_Item and type(C_Item.IsItemDataCachedByID) == "function" and type(C_Item.GetItemNameByID) == "function" then
    local ok, cached = pcall(C_Item.IsItemDataCachedByID, id)
    if ok and not T.Secret(cached) and cached == true then
      local nameOK, name = pcall(C_Item.GetItemNameByID, id)
      if nameOK and T.Text(name) then
        itemNameCache[id] = name
        return name
      end
    end
  end
end

local ItemUtil = {
  EQUIP_SLOTS = { 13, 14, 16, 17, 18, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15, 19 },
}

function ItemUtil.IsCached(id)
  if not T.Number(id) or id <= 0 then return false end
  if C_Item and type(C_Item.IsItemDataCachedByID) == "function" then
    local ok, cached = pcall(C_Item.IsItemDataCachedByID, id)
    if ok and not T.Secret(cached) then
      return cached == true
    end
  end
  return true
end

function ItemUtil.RequestLoad(id)
  if not T.Number(id) or id <= 0 then return end
  if C_Item and type(C_Item.RequestLoadItemDataByID) == "function" then
    pcall(C_Item.RequestLoadItemDataByID, id)
  end
end

function ItemUtil.FindEquippedSlot(id)
  if not T.Number(id) or id <= 0 or type(GetInventoryItemID) ~= "function" then return nil end
  for i = 1, #ItemUtil.EQUIP_SLOTS do
    local invSlot = ItemUtil.EQUIP_SLOTS[i]
    local ok, equippedID = pcall(GetInventoryItemID, "player", invSlot)
    if ok and not T.Secret(equippedID) and equippedID == id then
      return invSlot
    end
  end
  return nil
end

function ItemUtil.FindBagSlot(id)
  if not T.Number(id) or id <= 0 or not C_Container then return nil, nil end
  if type(C_Container.GetContainerNumSlots) ~= "function"
      or type(C_Container.GetContainerItemID) ~= "function" then
    return nil, nil
  end
  local maxBag = tonumber(NUM_BAG_SLOTS) or 4
  for bag = 0, maxBag do
    local slotsOK, numSlots = pcall(C_Container.GetContainerNumSlots, bag)
    if slotsOK and T.Number(numSlots) and numSlots > 0 then
      for bagSlot = 1, numSlots do
        local idOK, itemID = pcall(C_Container.GetContainerItemID, bag, bagSlot)
        if idOK and not T.Secret(itemID) and itemID == id then
          return bag, bagSlot
        end
      end
    end
  end
  return nil, nil
end

function ItemUtil.IsOwned(id)
  if not T.Number(id) or id <= 0 then return false end
  if C_Item and type(C_Item.GetItemCount) == "function" then
    local ok, count = pcall(C_Item.GetItemCount, id, true, false, true)
    if ok and T.Number(count) and count > 0 then return true end
  end
  if C_Item and type(C_Item.IsEquippedItem) == "function" then
    local ok, worn = pcall(C_Item.IsEquippedItem, id)
    if ok and not T.Secret(worn) and worn == true then return true end
  end
  if ItemUtil.FindEquippedSlot(id) ~= nil then return true end
  local bag = ItemUtil.FindBagSlot(id)
  return bag ~= nil
end

function ItemUtil.CanPickupNow(id)
  if not T.Number(id) or id <= 0 then return false end
  if ItemUtil.IsOwned(id) then return true end
  return C_Item ~= nil and type(C_Item.PickupItem) == "function" and ItemUtil.IsCached(id)
end

function ItemUtil.Pickup(id)
  if not T.Number(id) or id <= 0 then
    return nil, "the game didn't pick it up"
  end
  if not ItemUtil.IsCached(id) then
    ItemUtil.RequestLoad(id)
  end
  local function checkCursor()
    local kind, cursorID = CursorKind()
    if kind == "item" and cursorID == id then
      return true
    end
    if kind ~= nil then
      pcall(ClearCursor)
    end
    return false
  end
  if C_Item and type(C_Item.PickupItem) == "function" and pcall(C_Item.PickupItem, id) then
    if checkCursor() then
      return { kind = "item", id = id }
    end
  end
  local invSlot = ItemUtil.FindEquippedSlot(id)
  if invSlot and type(PickupInventoryItem) == "function" then
    local locked = false
    if type(IsInventoryItemLocked) == "function" then
      local lockOK, isLocked = pcall(IsInventoryItemLocked, invSlot)
      if lockOK and not T.Secret(isLocked) and isLocked == true then
        locked = true
      end
    end
    if not locked and pcall(PickupInventoryItem, invSlot) and checkCursor() then
      return { kind = "item", id = id }
    end
  end
  local bag, bagSlot = ItemUtil.FindBagSlot(id)
  if bag ~= nil and bagSlot ~= nil then
    local pickupBag = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
    if type(pickupBag) == "function" and pcall(pickupBag, bag, bagSlot) and checkCursor() then
      return { kind = "item", id = id }
    end
  end
  if not ItemUtil.IsCached(id) then
    return nil, "item data is still loading (will place once ready)"
  end
  if not ItemUtil.IsOwned(id) then
    return nil, "not in your bags or bank (will place once available)"
  end
  return nil, "the game didn't pick it up"
end

local function EquipmentSetName(entry)
  if type(entry) ~= "table" then return nil end
  if entry.kind == "equipmentset" then
    return T.Text(entry.name) and entry.name or (T.Text(entry.id) and entry.id or nil)
  elseif entry.kind == "other" and entry.type == "equipmentset" then
    return T.Text(entry.id) and entry.id or nil
  end
end

local function ResolveEquipmentSet(name)
  if not T.Text(name) then return nil end
  if C_EquipmentSet and type(C_EquipmentSet.GetEquipmentSetID) == "function" then
    local ok, setID = pcall(C_EquipmentSet.GetEquipmentSetID, name)
    if ok and T.Number(setID) and setID >= 0 then
      return setID
    end
  end
end

-- What a slot holds: nil when empty, or { kind = "spell" | "macro" | "item" | "equipmentset" | "other" | "unknown", ... }.
function Bars.ReadSlot(slot)
  local ok, kind, id, subType = pcall(GetActionInfo, slot)
  if not ok or T.Secret(kind) or T.Secret(id) or T.Secret(subType) then
    return { kind = "unknown" }
  end
  if kind == nil then
    local has = C_ActionBar and C_ActionBar.HasAction or HasAction
    if type(has) == "function" then
      local hasOK, occupied = pcall(has, slot)
      if not hasOK or T.Secret(occupied) or occupied == true then
        return { kind = "unknown" }
      end
    end
    return nil
  end
  if kind == "spell" and subType ~= "pet" and T.Number(id) and id > 0 then
    local spell = T.Spell(id)
    return { kind = "spell", id = id, name = spell and spell.name, rank = spell and spell.rank }
  elseif kind == "macro" then
    local name = MacroName(slot)
    if subType == nil then
      local record = macroAt(id)
      if record and (not name or record.name == name) then return record end
    end
    if name then return macroAt(resolveMacro({ name = name })) or { kind = "unknown" } end
    return { kind = "unknown" }
  elseif kind == "item" and T.Number(id) and id > 0 then
    return { kind = "item", id = id, name = ItemName(id) }
  elseif kind == "equipmentset" then
    local name
    if T.Text(id) then
      name = id
    elseif T.Number(id) and id >= 0 and C_EquipmentSet and type(C_EquipmentSet.GetEquipmentSetInfo) == "function" then
      local infoOK, setName = pcall(C_EquipmentSet.GetEquipmentSetInfo, id)
      if infoOK and T.Text(setName) then
        name = setName
      end
    end
    if name then
      return { kind = "equipmentset", name = name }
    end
  end
  local label = subType == "pet" and "pet ability" or tostring(kind)
  -- (a companion pet's ID is its GUID, a string)
  return { kind = "other", type = label, id = (T.Number(id) or T.Text(id)) and id or nil }
end

-- A layout of `slots`, saved now in `spec`.
local function NewLayout(spec, slots)
  local counts = { spell = 0, macro = 0, item = 0, equipmentset = 0, other = 0, unknown = 0 }
  for _, entry in pairs(slots) do
    counts[entry.kind] = (counts[entry.kind] or 0) + 1
  end
  local _, class = UnitClass("player")
  return { at = time(), spec = spec, class = class, slots = slots, counts = counts }
end

-- Every slot of the active spec's bars.
local function Snapshot(spec)
  local slots = {}
  for slot = 1, T.SLOT_LIMIT do
    slots[slot] = Bars.ReadSlot(slot)
  end
  return NewLayout(spec, slots)
end

local function Label(entry)
  if not entry then
    return "an empty slot"
  elseif entry.kind == "spell" then
    return (entry.name or ("spell " .. entry.id)) .. (entry.rank and (" (Rank " .. entry.rank .. ")") or "")
  elseif entry.kind == "macro" then
    return "macro " .. entry.name
  elseif entry.kind == "item" then
    return entry.name or ("item " .. entry.id)
  elseif EquipmentSetName(entry) then
    return "equipment set " .. EquipmentSetName(entry)
  elseif entry.kind == "other" then
    return "a " .. entry.type .. " button"
  end
  return "a button the game didn't show"
end

local function LayoutMaxRanks(slots)
  if type(slots) ~= "table" or not (T.KeepLowerMultiOn and T.KeepLowerMultiOn()) then return nil end
  local maxRanks = {}
  for _, entry in pairs(slots) do
    if type(entry) == "table" and entry.kind == "spell" and entry.name and entry.rank and entry.rank > (maxRanks[entry.name] or 0) then
      maxRanks[entry.name] = entry.rank
    end
  end
  return maxRanks
end

local function KeepLower(entry, maxRanks)
  if not entry or entry.kind ~= "spell" then return false end
  if T.IsRankKept and T.IsRankKept(entry.id) then return true end
  if maxRanks and entry.name and entry.rank and maxRanks[entry.name] and entry.rank < maxRanks[entry.name] then
    return true
  end
  return false
end

local function WantSpellName(want)
  if type(want) ~= "table" or want.kind ~= "spell" then return nil end
  if T.Text(want.name) then return want.name end
  local info = T.Spell and T.Spell(want.id)
  return info and T.Text(info.name) and info.name or nil
end

-- Whether `have` already is what `want` asks for.
local function Matches(want, have, wantMaxRanks)
  if want == nil or have == nil then
    return want == have
  end
  local wantSet, haveSet = EquipmentSetName(want), EquipmentSetName(have)
  if wantSet or haveSet then
    return wantSet ~= nil and wantSet == haveSet
  end
  if want.kind ~= have.kind then
    return false
  end
  if want.kind == "spell" then
    if have.id == want.id then
      return true
    end
    if T.KnownOverride and (T.KnownOverride(want.id) == have.id or T.KnownOverride(have.id) == want.id) then
      return true
    end
    if KeepLower(want, wantMaxRanks) then
      return false
    end
    local wantName = WantSpellName(want)
    local haveName = WantSpellName(have)
    -- A higher rank of the same spell, as rank upgrades leave it, while they are on.
    if T.UpgradesOn() and wantName ~= nil and haveName == wantName and (have.rank or 0) > (want.rank or 0) then
      return true
    end
    -- A spell whose saved ID was replaced/superseded (e.g. Cooking Apprentice -> Expert,
    -- or Blizzard auto-replacing physical ranks like Rip R4 -> R5), even when rank upgrades are off.
    local haveKnown = T.Known(have.id) or (T.KnownWithOverrides and T.KnownWithOverrides(have.id))
    if wantName ~= nil and haveName == wantName and not T.Known(want.id) and haveKnown
        and (have.rank or 0) >= (want.rank or 0) then
      return true
    end
    return false
  elseif want.kind == "macro" then
    if have.name ~= want.name or (want.scope and have.scope and have.scope ~= want.scope) then
      return false
    end
    -- (an edited macro is still the same button; with two macros of that name only the saved text tells)
    local wantBody = NormalizeMacroBody(want.body)
    return (wantBody ~= nil and NormalizeMacroBody(have.body) == wantBody) or resolveMacro({ name = want.name, scope = want.scope }) ~= nil
  elseif want.kind == "item" then
    return have.id == want.id
  elseif want.kind == "other" then
    -- (profiles saved before 1.30 kept no ID for companion pets: any of the same kind matches those)
    return have.type == want.type and (want.id == nil or have.id == want.id)
  end
  return false
end

local function Placeable(entry)
  return entry == nil or entry.kind == "spell" or entry.kind == "macro" or entry.kind == "item"
    or EquipmentSetName(entry) ~= nil
end

local function Unreadable(entry)
  return entry ~= nil and entry.kind == "unknown"
end

-- The spell ID a load puts on the bars for `want`: with rank upgrades on, the highest rank you know of it (a
-- profile saved before you trained a rank put the old rank back, and nothing upgraded it until the next login);
-- otherwise the saved rank, or an active override / the highest you know when that one is gone. nil when you know none.
local function LoadSpellID(want, maxRanks)
  local name = WantSpellName(want)
  local triedHighest = false
  if T.UpgradesOn() and name and not KeepLower(want, maxRanks) then
    triedHighest = true
    local best = T.HighestKnown(name)
    if best then
      return best.id
    end
  end
  if T.Known(want.id) then
    return want.id
  end
  local overrideID = T.KnownOverride and T.KnownOverride(want.id)
  if overrideID then
    return overrideID
  end
  if T.KnownWithOverrides and T.KnownWithOverrides(want.id) then
    local isPassive = C_Spell and type(C_Spell.IsSpellPassive) == "function"
    if not isPassive then
      return want.id
    end
    local ok, passive = pcall(C_Spell.IsSpellPassive, want.id)
    if not (ok and not T.Secret(passive) and (passive == true or passive == 1)) then
      return want.id
    end
  end
  if not triedHighest and name then
    local best = T.HighestKnown(name)
    if best then
      return best.id
    end
  end
  return nil
end

-- Whether a load could put `want` on a bar now (as PickUp checks, without picking anything up).
local function CanLoad(want)
  if want.kind == "spell" then
    return LoadSpellID(want) ~= nil
  elseif want.kind == "macro" then
    return resolveMacro(want) ~= nil
  elseif want.kind == "item" then
    return ItemUtil.CanPickupNow(want.id)
  elseif EquipmentSetName(want) then
    return ResolveEquipmentSet(EquipmentSetName(want)) ~= nil
  end
  return false
end

-- Whether a slot holding `entry` could be set back to it (empty, or a spell, macro or item you have now). A load
-- never covers or clears a button that couldn't be put back: an undo would lose it (a used-up potion, a spell
-- this spec doesn't know).
local function Restorable(entry)
  return entry == nil or (Placeable(entry) and CanLoad(entry))
end

-- Unlearned spells and uncarried/banked items left behind by a respec or spec change are dead buttons; a
-- profile load may replace or clear them (their real home stays in the saved profile). Mounts/pets ("other"),
-- missing macros and unreadable slots stay protected.
local function Replaceable(entry)
  return Restorable(entry) or (type(entry) == "table" and (entry.kind == "spell" or entry.kind == "item"))
end

-- Changing slots ------------------------------------------------------------------------------------------

-- Puts `want` on the (empty) cursor. Returns what is now on it, or nil and why not.
local function PickUp(want, maxRanks)
  if want.kind == "spell" then
    local id = LoadSpellID(want, maxRanks)
    if not id then
      return nil, "not learned"
    end
    if type(T.PickupSpell) == "function" then
      local picked, kind, cursorID = T.PickupSpell(id)
      if not picked or kind ~= "spell"
          or (cursorID ~= id and not (T.KnownOverride and T.KnownOverride(id) == cursorID)) then
        return nil, "the game didn't pick it up"
      end
      return { kind = "spell", id = cursorID }
    end
    local pickup = C_Spell and C_Spell.PickupSpell or PickupSpell
    local kind, cursorID
    if type(pickup) == "function" and pcall(pickup, id) then
      kind, cursorID = T.Cursor()
    end
    if kind ~= "spell" or cursorID ~= id then
      return nil, "the game didn't pick it up"
    end
    return { kind = "spell", id = id }
  elseif want.kind == "macro" then
    local index = resolveMacro(want)
    if not index then
      return nil, "macro missing, changed, or ambiguous"
    end
    if not pcall(PickupMacro, index) or CursorKind() ~= "macro" then
      return nil, "the game didn't pick it up"
    end
    return macroAt(index)
  elseif want.kind == "item" then
    return ItemUtil.Pickup(want.id)
  elseif EquipmentSetName(want) then
    local name = EquipmentSetName(want)
    local setID = ResolveEquipmentSet(name)
    if not setID then
      return nil, "equipment set not found"
    end
    local pickup = C_EquipmentSet and C_EquipmentSet.PickupEquipmentSet
    local kind, cursorID
    if type(pickup) == "function" and pcall(pickup, setID) then
      kind, cursorID = CursorKind()
    end
    if kind ~= "equipmentset" or (cursorID ~= name and cursorID ~= setID) then
      return nil, "the game didn't pick it up"
    end
    return { kind = "equipmentset", name = name }
  end
  return nil, ((Helper.APP and Helper.APP.title) or "ReadyToWork") .. " can't place these"
end

local function DropCursor()
  if CursorKind() ~= nil then
    pcall(ClearCursor)
  end
end

-- `want` into `slot`; whatever was there is dropped (it was kept for undo first). Returns whether it worked,
-- why not, and whether the slot was touched at all (nothing is, when `want` couldn't be picked up).
local function Put(slot, want, maxRanks)
  if T.IsTotemSlot(slot) then
    -- The totem bar takes only spells, through SetMultiCastSpell (see TotemSlots in MaxSpells.lua): PlaceAction
    -- there showed the button until the next zone, then the game put the old one back.
    if want.kind ~= "spell" then
      return false, "the totem bar takes only totems", false
    end
    local id = LoadSpellID(want, maxRanks)
    if not id then
      return false, "not learned", false
    end
    if type(SetMultiCastSpell) ~= "function" or not pcall(SetMultiCastSpell, slot, id) then
      return false, "the totem bar didn't take it", false
    end
    local now = Bars.ReadSlot(slot)
    if now and now.kind == "spell" and now.id == id then
      return true, nil, true, now
    end
    return false, "the totem bar didn't confirm it", true, now
  end
  local held, why = PickUp(want, maxRanks)
  if not held then
    DropCursor()
    return false, why, false
  end
  pcall(PlaceAction, slot)
  DropCursor()
  local now = Bars.ReadSlot(slot)
  if now and now.kind == held.kind and
      (((held.kind == "macro" or held.kind == "equipmentset") and Matches(held, now))
        or (held.kind ~= "macro" and held.kind ~= "equipmentset"
          and (now.id == held.id or (held.kind == "spell" and T.KnownOverride
            and (T.KnownOverride(held.id) == now.id or T.KnownOverride(now.id) == held.id))))) then
    return true, nil, true, now
  end
  return false, "the game didn't accept it", true, now
end

local function Clear(slot)
  pcall(PickupAction, slot)
  DropCursor()
  local now = Bars.ReadSlot(slot)
  return now == nil, now
end

-- Saved data ----------------------------------------------------------------------------------------------

local function PlayerDisplayName()
  if Helper.PlayerFullName then
    local full = Helper.PlayerFullName()
    if T and T.Text(full) then return full end
  end
  local name = UnitName("player")
  if T and T.Text(name) then return name end
  return nil
end

local function CharacterKey()
  local ok, guid = pcall(UnitGUID, "player")
  if ok and T.Text(guid) then
    return guid
  end
  local name, realm = PlayerDisplayName(), GetRealmName()
  if T.Text(name) then
    return name .. "-" .. (T.Text(realm) and realm or "?")
  end
end

-- This character's data: { name, profiles = { [key] = { name, layout } }, active = { [spec] = key },
-- specs = { [spec] = { undo, undoActive, undoBase, base } } }. nil when there is none yet (and `create` is false).
-- base = { key, slots }: the bars as they were when profile `key` was last loaded, saved or updated on that spec.
Bars.CharacterKey=CharacterKey
Character = function(create)
  local key = CharacterKey()
  if not key then
    return nil
  end
  local store = Helper.db.bars
  local character = store[key]
  if type(character) ~= "table" then
    if not create then
      return nil
    end
    character = {}
    store[key] = character
  end
  character.name = PlayerDisplayName() or character.name
  character.profiles = character.profiles or {}
  character.active = character.active or {}
  character.specs = character.specs or {}
  return character
end

local function SpecState(character, spec)
  character.specs[spec] = character.specs[spec] or {}
  return character.specs[spec]
end

local function AutoUpdateOn(state)
  return not state or state.autoUpdate ~= false
end

-- "Undo the last load", per character and spec, for this session only: { layout = the bars before the load,
-- active = the profile loaded before, base = its record, edited = { [slot] = true } }. `edited` holds the slots
-- you changed since the load; an undo leaves those as you made them. (Before 1.30 the undo was saved and never
-- expired: an undo days later wiped every bar edit made since.)
local undos = {}
local function UndoFor(spec, create)
  local key = CharacterKey()
  if not key or not spec then
    return nil
  end
  local byChar = undos[key]
  if not byChar then
    if not create then
      return nil
    end
    byChar = {}
    undos[key] = byChar
  end
  return byChar[spec]
end
local function SetUndo(spec, undo)
  local key = CharacterKey()
  if not key or not spec then
    return
  end
  undos[key] = undos[key] or {}
  undos[key][spec] = undo
end
local function EachUndo(fn)
  local byChar = undos[CharacterKey() or ""]
  for _, undo in pairs(byChar or {}) do
    fn(undo)
  end
end

local function CopySlots(slots)
  local copy = {}
  for slot, entry in pairs(slots) do
    copy[slot] = entry
  end
  return copy
end

local function CopyRecord(base)
  if type(base) ~= "table" or type(base.slots) ~= "table" then
    return nil
  end
  return { key = base.key, slots = CopySlots(base.slots), guess = base.guess }
end

local function SetBase(character, spec, base)
  SpecState(character, spec).base = base
end

local function SetPending(character, spec, key, slots)
  local state = SpecState(character, spec)
  if key and type(slots) == "table" and next(slots) ~= nil then
    local copy = {}
    for slot, on in pairs(slots) do
      if on then copy[slot] = true end
    end
    state.pending = next(copy) ~= nil and { key = key, slots = copy } or nil
  else
    state.pending = nil
  end
end

-- Marks profile `key` as loaded on the active spec `spec`, as the bars are now (nil: nothing loaded there).
-- The record (`base`) keeps the bars as they were then: the changes an update writes are counted from it, and
-- a slot where the profile's button differs from it held a button the profile doesn't have (this spec couldn't
-- place the profile's), so an update never writes over the profile's button there.
local function MarkLoaded(character, spec, key, slotsOverride)
  character.active[spec] = key
  SetPending(character, spec, nil, nil)
  SetBase(character, spec, key and character.profiles[key] and {
    key = key,
    slots = slotsOverride and CopySlots(slotsOverride) or Snapshot(spec).slots,
  } or nil)
end

-- A name as it is kept: no colour codes, no spaces at the ends, at most NAME_LIMIT letters.
local function CleanName(name)
  if type(name) ~= "string" then
    return nil, "a profile needs a name"
  end
  name = name:gsub("|", "")
  name = name:gsub("%s+", " ")
  name = name:match("^%s*(.-)%s*$")
  if name == "" then
    return nil, "a profile needs a name"
  end
  if #name > NAME_LIMIT then
    return nil, ("a name can be at most %d letters"):format(NAME_LIMIT)
  end
  return name
end

local function Key(name)
  return name:lower()
end

local function Find(character, rawName)
  local name = CleanName(rawName)
  return name and character and character.profiles[Key(name)] or nil
end

local function Describe(layout)
  local c = layout.counts or {}
  local text = ("%d spells, %d macros, %d items"):format(c.spell or 0, c.macro or 0, c.item or 0)
  if (c.equipmentset or 0) > 0 then
    text = text .. (", %d equipment %s"):format(c.equipmentset, c.equipmentset == 1 and "set" or "sets")
  end
  return text
end

-- BalHelper 1.18 kept one save (and the one before it) per spec: they become profiles named after the spec.
-- 1.19.0's "update" kept the version it replaced: that becomes a profile of its own, "Name (earlier)".
-- A name no profile has: `stem` cut so `suffix` fits, then numbered ("Heal (earlier)", "Heal (earlier) 2").
-- (cutting the whole name instead made a 32-letter name's copy the name itself, and dropped the copy)
local function FreeName(character, stem, suffix)
  for number = 1, 99 do
    local tail = suffix .. (number > 1 and (" " .. number) or "")
    local name = CleanName(stem:sub(1, NAME_LIMIT - #tail) .. tail)
    if name and not character.profiles[Key(name)] then
      return name
    end
  end
end

local function MigrateEquipmentSets(holder)
  if type(holder) ~= "table" or type(holder.slots) ~= "table" then return end
  local counts = type(holder.counts) == "table" and holder.counts or nil
  for slot, entry in pairs(holder.slots) do
    if type(entry) == "table" and entry.kind == "other" and entry.type == "equipmentset" and T.Text(entry.id) then
      holder.slots[slot] = { kind = "equipmentset", name = entry.id }
      if counts then
        counts.other = math.max(0, (counts.other or 0) - 1)
        counts.equipmentset = (counts.equipmentset or 0) + 1
      end
    end
  end
end

local function Migrate()
  for _, character in pairs(Helper.db.bars) do
    if type(character) == "table" and type(character.profiles) == "table" then
      local earlier = {}
      for _, profile in pairs(character.profiles) do
        if type(profile) == "table" then
          MigrateEquipmentSets(profile.layout)
          MigrateEquipmentSets(profile.previous)
          if type(profile.previous) == "table" then
            earlier[#earlier + 1] = profile
          end
        end
      end
      for _, profile in ipairs(earlier) do
        local name = FreeName(character, profile.name, " (earlier)")
        if name then
          character.profiles[Key(name)] = { name = name, layout = profile.previous }
        end
        profile.previous = nil
      end
    end
    if type(character) == "table" and type(character.specs) == "table" then
      character.profiles = character.profiles or {}
      for spec, record in pairs(character.specs) do
        if type(record) == "table" then
          MigrateEquipmentSets(record.base)
          MigrateEquipmentSets(record.saved)
          MigrateEquipmentSets(record.previous)
          -- (saved undos are removed by Core\Migrate.lua; these conversions need the spec names, so they run here)
          for _, field in ipairs({ "saved", "previous" }) do
            local layout = record[field]
            if type(layout) == "table" then
              local name = SpecName(spec) .. (field == "previous" and " (earlier)" or "")
              if not character.profiles[Key(name)] then
                character.profiles[Key(name)] = { name = name, layout = layout }
              end
              record[field] = nil
            end
          end
        end
      end
    end
  end
end

-- The active spec, if it is still the one a menu entry, fan tile or name box was made for.
local function SpecFor(forSpec, nothing)
  local spec = Bars.ActiveSpec()
  if not spec then
    Say("Can't tell which spec is active; " .. nothing .. ".")
    return nil
  end
  if forSpec and forSpec ~= spec then
    Say(("%s isn't active any more (you are in %s); %s."):format(SpecName(forSpec), SpecName(spec), nothing))
    return nil
  end
  return spec
end

-- Loading -------------------------------------------------------------------------------------------------

local function CancelActiveLoad(superseded)
  if not activeLoad then return nil end
  local prev = activeLoad
  prev.cancelled = true
  activeLoad = nil
  if applying then
    applying = false
    T.EndOurs()
  end
  if not superseded and prev.touched and type(prev.onCancel) == "function" then
    pcall(prev.onCancel)
  end
  return prev
end

-- Puts `layout` onto the active spec, which must be `spec`. Returns true when it ran to the end (or began a
-- frame-paced batch load), and whether it touched any slot (a load stopped partway leaves a mix of two layouts).
local function Apply(character, layout, spec, title, trackPending, onDone)
  local preWhy
  if T.Locked() then
    preWhy = "bars can only be changed out of combat"
  elseif not Settled() then
    preWhy = "your bars are still loading after logging in or switching spec; try again in a few seconds"
  elseif Casting() then
    preWhy = "wait until your cast finishes"
  elseif T.TemporaryBar() then
    preWhy = "leave the vehicle or special bar first"
  elseif CursorKind() ~= nil then
    preWhy = "put down what is on your cursor first"
  end
  if preWhy then
    Say(("%s: nothing changed, %s."):format(title, preWhy))
    return false
  end
  local _, class = UnitClass("player")
  if layout.class and class and layout.class ~= class then
    Say(title .. ": that layout is from another class; nothing changed.")
    return false
  end
  CancelWipeTimer()
  CancelWipeJob()
  CancelAutoWork()
  local supersededPrev = CancelActiveLoad(true)
  local prevTouched = supersededPrev ~= nil and supersededPrev.touched == true
  local why = ChangeBlocker()
  if why then
    if prevTouched and type(supersededPrev.onCancel) == "function" then
      pcall(supersededPrev.onCancel)
    end
    Say(("%s: nothing changed, %s."):format(title, why))
    return false
  end
  local current = Snapshot(spec)
  local layoutMax = LayoutMaxRanks(layout.slots)
  local steps, problems, pendingSlots, right = {}, {}, {}, 0
  for slot = 1, T.SLOT_LIMIT do
    local want, have = layout.slots[slot], current.slots[slot]
    local wantSpellID = (want and want.kind == "spell") and LoadSpellID(want, layoutMax) or nil
    local liveSpellMatch = false
    if want and want.kind == "spell" and have and have.kind == "spell" then
      if Matches(want, have, layoutMax) then
        liveSpellMatch = true
      else
        local wantName, haveName = WantSpellName(want), WantSpellName(have)
        if wantName ~= nil and haveName == wantName and (have.rank or 0) >= (want.rank or 0) then
          liveSpellMatch = true
        end
      end
    end
    local wantUnlearnedSpell = trackPending and want ~= nil and want.kind == "spell" and wantSpellID == nil
    local sameWantID = not wantSpellID or (have and (have.id == wantSpellID
      or (T.KnownOverride and (T.KnownOverride(wantSpellID) == have.id or T.KnownOverride(have.id) == wantSpellID))))
    if want and want.kind == "item" and not ItemUtil.IsCached(want.id) then
      ItemUtil.RequestLoad(want.id)
    end
    if want and want.kind == "unknown" then
      -- not readable when saved: left as it is
    elseif want == nil and T.IsTotemSlot(slot) then
      -- (an empty totem bar slot in the profile: the totem bar is never emptied, see Put)
    elseif (wantSpellID == nil and liveSpellMatch)
        or (not wantUnlearnedSpell and Matches(want, have, layoutMax) and sameWantID) then
      -- (the right spell on a lower rank than a load gives, with rank upgrades on, is put on the higher rank)
      if want then right = right + 1 end
    elseif not Placeable(want) then
      problems[#problems + 1] = ("%s (slot %d): %s can't place these"):format(Label(want), slot, (Helper.APP and Helper.APP.title) or "ReadyToWork")
    elseif not Replaceable(have) then
      -- (named as the profile's button that wasn't loaded, and what is in its way)
      problems[#problems + 1] = ("%s (slot %d): %s is there and couldn't be put back"):format(
        want and Label(want) or "an empty slot", slot, Label(have))
    elseif wantUnlearnedSpell then
      pendingSlots[slot] = true
      if have ~= nil and not T.IsTotemSlot(slot) then
        steps[#steps + 1] = { slot = slot, want = nil }
      end
      problems[#problems + 1] = ("%s (slot %d): not learned yet (will place when learned)"):format(Label(want), slot)
    else
      steps[#steps + 1] = { slot = slot, want = want }
    end
  end

  local placed, cleared, stopped, touched = 0, 0, nil, false
  local afterSlots = CopySlots(current.slots)
  local nextIndex = 1
  local state = SpecState(character, spec)
  -- (a copy: the record in use must not be the undo's too)
  local undoLayout = (prevTouched and supersededPrev.undoLayout) or current
  local undoActive = prevTouched and supersededPrev.undoActive or character.active[spec]
  local undoBase = prevTouched and supersededPrev.undoBase or CopyRecord(state.base)
  -- The game reports each slot change at once, inside PlaceAction and PickupAction: while the load runs, those
  -- are ReadyToWork's own changes, not "your button is back" (SlotChanged), and the record still belongs to the
  -- profile loaded before.
  local job = { cancelled = false, finished = false, touched = prevTouched,
    undoLayout = undoLayout, undoActive = undoActive, undoBase = undoBase }
  job.onCancel = function()
    SetUndo(spec, { layout = undoLayout, active = undoActive, base = undoBase, edited = {} })
    character.active[spec] = nil
    state.base = nil
    state.pending = nil
    Changed()
  end
  activeLoad = job
  applying = true
  T.BeginOurs()

  local function finish()
    if job.finished then return end
    job.finished = true
    if activeLoad == job then activeLoad = nil end
    applying = false
    T.EndOurs()
    local anyTouched = touched or prevTouched
    if job.cancelled then
      return false, anyTouched
    end
    -- "Undo the last load": the bars, the profile loaded, and its record, from before this load. Only when a slot
    -- was touched: a load that changed nothing must not replace the way back to the one before.
    if anyTouched then
      SetUndo(spec, { layout = undoLayout, active = undoActive, base = undoBase, edited = {} })
    end

    local summary = ("%s: %d placed, %d cleared, %d already right."):format(title, placed, cleared, right)
    if stopped then
      summary = summary .. " Stopped early: " .. stopped .. "."
    end
    if anyTouched then
      summary = summary .. " Undo: " .. ((Helper.APP and Helper.APP.shortCmd) or "/rtw") .. " bars undo."
    end
    local speak = stopped and Say or Report
    speak(summary)
    if #problems > 0 then
      local shown = {}
      for index = 1, math.min(#problems, PROBLEMS_SHOWN) do
        shown[index] = problems[index]
      end
      speak("Not loaded: " .. table.concat(shown, "; ") ..
        (#problems > PROBLEMS_SHOWN and ("; and " .. (#problems - PROBLEMS_SHOWN) .. " more") or "") .. ".")
    end
    local done = stopped == nil
    local pend = trackPending and next(pendingSlots) ~= nil and pendingSlots or nil
    if onDone then
      onDone(done, anyTouched, pend, afterSlots)
    end
    return done, anyTouched, pend, afterSlots
  end

  local function runBatch()
    if job.cancelled or activeLoad ~= job then return end
    local cursorOps, yielded = 0, false
    local ok, err = pcall(function()
      while nextIndex <= #steps do
        if T.Locked() then stopped = "combat started" break end
        if Bars.ActiveSpec() ~= spec then stopped = "your spec changed" break end
        if CursorKind() ~= nil then stopped = "something was left on your cursor" break end
        if T.TemporaryBar() then stopped = "a special bar appeared" break end
        if cursorOps >= APPLY_BATCH and C_Timer and type(C_Timer.After) == "function" then
          yielded = true
          break
        end
        local step = steps[nextIndex]
        nextIndex = nextIndex + 1
        if step.want == nil then
          touched = true
          job.touched = true
          cursorOps = cursorOps + 1
          local clearedOK, nowSlot = Clear(step.slot)
          afterSlots[step.slot] = nowSlot
          if clearedOK then
            cleared = cleared + 1
          else
            problems[#problems + 1] = ("slot %d: couldn't clear it"):format(step.slot)
          end
        else
          if not T.IsTotemSlot(step.slot) then
            cursorOps = cursorOps + 1
          end
          local done, reason, changed, nowSlot = Put(step.slot, step.want, layoutMax)
          touched = touched or changed
          if touched then job.touched = true end
          if changed then
            afterSlots[step.slot] = nowSlot
          end
          if done then
            placed = placed + 1
          else
            if trackPending and (step.want.kind == "item" or step.want.kind == "spell") then
              pendingSlots[step.slot] = true
            end
            problems[#problems + 1] = ("%s (slot %d): %s"):format(Label(step.want), step.slot, reason)
          end
        end
      end
    end)
    if not ok then
      if activeLoad == job then activeLoad = nil end
      job.finished = true
      applying = false
      T.EndOurs()
      error(err, 0)
    end
    if yielded and stopped == nil and nextIndex <= #steps then
      C_Timer.After(0, runBatch)
      return true, touched, nil, nil, true
    end
    return finish()
  end

  return runBatch()
end

-- After Apply on `spec`: done, it is loaded as the bars are now; stopped partway, the bars are a mix of two
-- layouts and no profile is marked loaded (so an update can't write the mix into either).
local function AfterApply(character, spec, done, touched, key, pendingSlots, afterSlots)
  if done then
    MarkLoaded(character, spec, key, afterSlots)
    SetPending(character, spec, key, pendingSlots)
  elseif touched then
    character.active[spec] = nil
    SetBase(character, spec, nil)
    SetPending(character, spec, nil, nil)
  end
end

-- Profile operations (also used by the menu, the fan and the name box) ------------------------------------
-- Each returns true when it did what it says, or false and a reason for the name box.

local function Missing(rawName)
  local text = ('there is no profile named "%s"'):format(tostring(CleanName(rawName) or rawName or ""))
  Say(text:sub(1, 1):upper() .. text:sub(2) .. ".")
  return false, text
end

function Bars.SaveNew(rawName, forSpec)
  local name, bad = CleanName(rawName)
  if not name then
    Say("Not saved: " .. bad .. ".")
    return false, bad
  end
  local spec = SpecFor(forSpec, "nothing saved")
  if not spec then
    return false, "your spec changed"
  end
  local why = ReadBlocker()
  if not why and CursorKind() ~= nil then
    why = "put down what is on your cursor first"
  end
  if why then
    Say("Not saved: " .. why .. ".")
    return false, why
  end
  local character = Character(true)
  if not character then
    Say("Can't tell which character this is; nothing saved.")
    return false, "can't tell which character this is"
  end
  if character.profiles[Key(name)] then
    local text = ('a profile named "%s" already exists'):format(character.profiles[Key(name)].name)
    Say("Not saved: " .. text .. ". Pick another name; delete the old one when you no longer want it.")
    return false, text
  end
  wipeState.queuedLoad = nil
  ClearWipeTracking(spec)
  ClearUserEmptied(spec)
  CancelAutoWork()
  local layout = Snapshot(spec)
  character.profiles[Key(name)] = { name = name, layout = layout }
  MarkLoaded(character, spec, Key(name), layout.slots)
  Report(('Saved your %s bars as "%s": %s.'):format(SpecName(spec), name, Describe(layout)))
  Changed()
  return true
end

function Bars.QueuedLoad(spec)
  local q = wipeState.queuedLoad
  if q and (not spec or q.spec == spec) then
    return q.name
  end
end

function Bars.Load(rawName, forSpec, onComplete)
  ClearFailedPendingSpells()
  ClearFailedWipeSlots()
  local character = Character(false)
  local profile = Find(character, rawName)
  if not profile then
    return Missing(rawName)
  end
  local spec = SpecFor(forSpec, "nothing changed")
  if not spec then
    return false, "your spec changed"
  end
  local layout = profile.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" or not T.Number(layout.spec) then
    Say(('"%s" is damaged; nothing changed.'):format(profile.name))
    return false
  end
  local _, class = UnitClass("player")
  if layout.class and class and layout.class ~= class then
    local from = layout.spec ~= spec and (" (saved in %s)"):format(SpecName(layout.spec)) or ""
    Say(('Loaded "%s"%s onto %s: that layout is from another class; nothing changed.'):format(
      profile.name, from, SpecName(spec)))
    return false
  end
  if T.Locked() then
    wipeState.queuedLoad = { key = Key(profile.name), name = profile.name, spec = spec, onComplete = onComplete }
    Report(('Queued "%s" for %s: will load as soon as combat ends.'):format(profile.name, SpecName(spec)))
    return false
  end
  wipeState.queuedLoad = nil
  ClearWipeTracking(spec)
  ClearUserEmptied(spec)
  local from = layout.spec ~= spec and (" (saved in %s)"):format(SpecName(layout.spec)) or ""
  local done, _, _, _, async = Apply(character, layout, spec,
    ('Loaded "%s"%s onto %s'):format(profile.name, from, SpecName(spec)), true,
    function(ok, touched, pendingSlots, afterSlots)
      AfterApply(character, spec, ok, touched, Key(profile.name), pendingSlots, afterSlots)
      Changed()
      if onComplete then onComplete(ok) end
    end)
  return done or async == true
end

local function SameRecord(base, key)
  return type(base) == "table" and base.key == key and type(base.slots) == "table"
end

-- What the changes on `spec` are counted from: its record for this profile, or else (no record: written by a
-- build before 1.21.1, or the other spec updated it) a guess. A guess counts a slot only when what is there now
-- could be put back and the button it is counted from could be placed: anything else may be left over from
-- before the load. The first time a guess is read it becomes a real record (see Changes).
local function Record(character, spec, key, layout)
  local state = character.specs[spec]
  if state and SameRecord(state.base, key) then
    return state.base
  end
  return { key = key, slots = layout.slots, guess = true }
end

-- A slot showing the profile's own button where the record has something else (you put it back, or a used-up
-- item came back): from now on it is that button the slot is counted from.
local function Refreshes(record, layout, slot, now, layoutMax, recordMax)
  local want = layout.slots[slot]
  return record.slots ~= layout.slots and want ~= nil and Matches(want, now, layoutMax)
    and not Matches(want, record.slots[slot], recordMax or layoutMax)
end

local function Refresh(record, layout, slot, now, layoutMax, recordMax)
  if Refreshes(record, layout, slot, now, layoutMax, recordMax) then
    record.slots[slot] = now
  end
end

local function SlotDiffers(want, was, now, layoutMax, recordMax)
  return not (Unreadable(now) or Unreadable(was) or Matches(want, now, layoutMax) or Matches(was, now, recordMax))
end

-- The profile loaded on `spec` and the slots you changed since its record (`changed[slot] = now or false`),
-- plus `count` and the current `bars` snapshot. nil when nothing is loaded or the bars can't be read now.
-- Only reads, unless `commit` (an update, or your own edit).
local function Changes(character, spec, commit, onlySlots)
  -- (only the active spec's bars can be read: asked about the other spec, there is no answer)
  if not character or not spec or spec ~= Bars.ActiveSpec() or ReadBlocker() then
    return nil
  end
  local key = character.active[spec]
  local profile = key and character.profiles[key]
  local layout = profile and profile.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" then
    return nil
  end
  local record = Record(character, spec, key, layout)
  local layoutMax = LayoutMaxRanks(layout.slots)
  local recordMax = LayoutMaxRanks(record.slots)
  local bars = {}
  local changed, count = {}, 0
  local scoped = type(onlySlots) == "table"
  local function checkSlot(slot)
    local now, want = Bars.ReadSlot(slot), layout.slots[slot]
    bars[slot] = now
    local was = record.slots[slot]
    if Refreshes(record, layout, slot, now, layoutMax, recordMax) then
      was = now
      if commit then
        record.slots[slot] = now
      end
    end
    local differs = SlotDiffers(want, was, now, layoutMax, recordMax)
    if differs and record.guess then
      differs = Restorable(now) and (was == nil or CanLoad(was))
    end
    if differs and (not scoped or onlySlots[slot]) then
      changed[slot] = now or false
      count = count + 1
    end
  end
  if scoped and not record.guess then
    for slot, on in pairs(onlySlots) do
      if on and T.Number(slot) and slot >= 1 and slot <= T.SLOT_LIMIT then
        checkSlot(slot)
      end
    end
  else
    for slot = 1, T.SLOT_LIMIT do
      checkSlot(slot)
    end
  end
  if record.guess and commit then
    -- From now on a real record: a slot counted as changed stays counted from what it was counted from, every
    -- other slot is taken as it is (so a mount or a used-up item you move later counts too).
    local slots = {}
    for slot = 1, T.SLOT_LIMIT do
      if changed[slot] ~= nil then
        slots[slot] = record.slots[slot]
      else
        slots[slot] = bars[slot]
      end
    end
    SetBase(character, spec, { key = key, slots = slots })
  end
  return profile, changed, count, bars
end

-- Puts the slots you changed into the profile loaded on this spec. `forName` is an optional expected profile name.
-- `onlySlots` (optional table `{ [slot] = true }`) scopes auto-updates to verified edited/upgraded slots only.
function Bars.UpdateActive(forSpec, forName, onlySlots)
  local spec = SpecFor(forSpec, "nothing updated")
  if not spec then
    return false, "your spec changed"
  end
  local character = Character(false)
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  local text
  if not profile then
    text = ("no profile is loaded on %s"):format(SpecName(spec))
    Say("Not updated: " .. text .. ". Save your bars as a new profile instead.")
    return false, text
  end
  if forName ~= nil and Key(CleanName(forName) or "") ~= key then
    text = ('only "%s", the profile loaded on %s, can be updated'):format(profile.name, SpecName(spec))
    Say("Not updated: " .. text .. ". Load the other one first.")
    return false, text
  end
  local layout = profile.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" then
    text = ('"%s" is damaged'):format(profile.name)
    Say("Not updated: " .. text .. ". Save these bars as a new profile instead.")
    return false, text
  end
  local why = ReadBlocker() or (CursorKind() ~= nil and "put down what is on your cursor first") or nil
  if why then
    Say("Not updated: " .. why .. ".")
    return false, why
  end
  CancelAutoWork()
  local scoped = type(onlySlots) == "table"
  local _, changed, count = Changes(character, spec, true, onlySlots)
  local total = count or 0
  if total == 0 then
    text = ('you haven\'t changed your bars since "%s" was loaded'):format(profile.name)
    if not scoped then
      Say("Nothing to update: " .. text .. ".")
    end
    return false, text
  end
  -- Another spec with this profile loaded and no record of its own counts from the profile: before it changes,
  -- give that spec a copy of it, or this update would look like changes there (and reverse it).
  for otherSpec, otherKey in pairs(character.active) do
    if otherSpec ~= spec and otherKey == key and not SameRecord(SpecState(character, otherSpec).base, key) then
      SpecState(character, otherSpec).base = { key = key, slots = CopySlots(layout.slots), guess = true }
    end
  end
  local slots = CopySlots(layout.slots)
  for slot, now in pairs(changed) do
    slots[slot] = now or nil
  end
  local oldState = character.specs[spec]
  local oldPending = type(oldState) == "table" and type(oldState.pending) == "table"
    and oldState.pending.key == key and oldState.pending.slots or nil
  local remainingPending
  if type(oldPending) == "table" then
    local updatedMax = LayoutMaxRanks(slots)
    for slot, on in pairs(oldPending) do
      if on and changed[slot] == nil then
        local entry = slots[slot]
        if entry and (entry.kind == "spell" or entry.kind == "item")
            and not Matches(entry, Bars.ReadSlot(slot), updatedMax) then
          remainingPending = remainingPending or {}
          remainingPending[slot] = true
        end
      end
    end
  end
  -- (no copy of the old layout: 1.19.0's kept one, and Migrate turns any it finds into an "(earlier)" profile.
  -- The profile stays the spec's it was saved in: updated from the other spec, it still holds its own talents.)
  profile.layout = NewLayout(T.Number(layout.spec) and layout.spec or spec, slots)
  if scoped and oldState and SameRecord(oldState.base, key) then
    local baseSlots = CopySlots(oldState.base.slots)
    local emptied = wipeState.userEmptied[spec]
    for slot, now in pairs(changed) do
      baseSlots[slot] = now or nil
      if emptied then emptied[slot] = nil end
    end
    MarkLoaded(character, spec, key, baseSlots)
  else
    ClearUserEmptied(spec)
    MarkLoaded(character, spec, key)
  end
  if remainingPending then
    SetPending(character, spec, key, remainingPending)
  end
  Report(('Updated "%s" with your changes to %d slot%s. It now has %s.'):format(profile.name, total,
    total == 1 and "" or "s", Describe(profile.layout)))
  Changed()
  return true
end

-- On every bar change but ReadyToWork's own (a load or undo running): a slot now showing the loaded profile's own
-- button is counted from it from now on.
-- Auto-update listens only to changes you make. You make them with something on the cursor (dragging a button
-- off, out of the spellbook or onto a slot) or with the totem flyout (SetMultiCastSpell). The game refreshes every
-- slot itself when you log in, /reload, zone or land from a flight, with neither: those are now ignored without a
-- single slot being read (the user, 2026-11-21: "make it behave like a normal one instead of making all these
-- checks"). A drop can be reported just after the cursor empties, so changes count for EDIT_GRACE seconds more.
local EDIT_GRACE = 1
local holding, editUntil = false, nil
local waitingForEmptyCursor = false
local function NoteCursor()
  -- (ReadyToWork's own pickups, by a load or by Spell ranks, are never yours: see BarTools.Ours)
  if applying or T.Ours() then
    holding = false
    return
  end
  if CursorKind() ~= nil then
    holding = true
  elseif holding then
    holding, editUntil = false, GetTime() + EDIT_GRACE
  end
end
local function YourEdit()
  if applying or T.Ours() then
    return false
  end
  return holding or CursorKind() ~= nil or (editUntil ~= nil and GetTime() <= editUntil)
end

local autoTimer
local function scheduleAutoUpdate()
  if autoTimer then autoTimer:Cancel() end
  autoTimer = C_Timer.NewTimer(1.5, function()
    autoTimer = nil
    local job = pendingUpdate
    if not job then return end
    if applying or not Helper.db.barProfiles.enabled or not AutoUpdateOn(job.state) or Bars.ActiveSpec() ~= job.spec
        or RespecArmedFor(job.spec) or job.character.active[job.spec] ~= job.key then
      pendingUpdate = nil
      return
    end
    -- A drag or cast can finish after the debounce timer: a drag resumes on the cursor event, a cast on its stop
    -- event. The bars settling after login or a spec switch sends no event, so that wait checks again.
    if CursorKind() then return end
    if ReadBlocker() then
      if not Settled() then scheduleAutoUpdate() end
      return
    end
    pendingUpdate = nil
    local profile = job.character.profiles[job.key]
    local layout = profile and profile.layout
    if type(layout) ~= "table" or type(layout.slots) ~= "table" then return end
    if not SameRecord(job.state.base, job.key) then
      Changes(job.character, job.spec, true, job.slots)
    end
    local base = job.state.base
    if not SameRecord(base, job.key) then return end
    local layoutMax = LayoutMaxRanks(layout.slots)
    local recordMax = LayoutMaxRanks(base.slots)
    local dirtySlots
    for slot in pairs(job.slots) do
      if SlotDiffers(layout.slots[slot], base.slots[slot], Bars.ReadSlot(slot), layoutMax, recordMax) then
        dirtySlots = dirtySlots or {}
        dirtySlots[slot] = true
      end
    end
    if dirtySlots then
      Bars.UpdateActive(job.spec, job.name, dirtySlots)
    end
  end)
end

SyncAutoUpdate = function()
  if not settings or not settings.enabled or applying or T.Ours() then return end
  local job = pendingUpdate
  if type(job) ~= "table" or type(job.slots) ~= "table" or next(job.slots) == nil then
    return
  end
  local spec = Bars.ActiveSpec()
  if not spec or spec ~= job.spec or RespecArmedFor(spec) then
    CancelAutoWork()
    return
  end
  local character = Character(false)
  local key = character and character.active[spec]
  if not character or character ~= job.character or not key or key ~= job.key then
    CancelAutoWork()
    return
  end
  local state = character.specs[spec]
  if not AutoUpdateOn(state) then
    CancelAutoWork()
    return
  end
  if CursorKind() ~= nil or ReadBlocker() then return end
  local slots = job.slots
  CancelAutoWork()
  local profile = character.profiles[key]
  if profile then
    Bars.UpdateActive(spec, profile.name, slots)
  end
end

function Bars.NoteAutoPlace(slot)
  if not settings or not settings.enabled or not T or not T.Number(slot) or slot < 1 or slot > T.SLOT_LIMIT then return end
  local spec = Bars.ActiveSpec()
  if RespecArmedFor(spec) then return end
  local character = spec and Character(false)
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  if not (profile and type(profile.layout) == "table" and type(profile.layout.slots) == "table") then return end
  local state = SpecState(character, spec)
  if not AutoUpdateOn(state) then return end
  if not pendingUpdate or pendingUpdate.state ~= state or pendingUpdate.key ~= key then
    pendingUpdate = { character = character, state = state, key = key, spec = spec, name = profile.name, slots = {} }
  end
  pendingUpdate.slots[slot] = true
  scheduleAutoUpdate()
end

local function SlotChanged(slot)
  if applying or T.Ours() then
    return
  end
  local spec = Bars.ActiveSpec()
  if not YourEdit() then
    if not Unsettling() and WipeGuardOn() and spec and not RespecArmedFor(spec) then
      if slot == 0 then
        wipeState.fullScan[spec] = true
        if RestoreWipedSlots then
          if wipeState.timer then wipeState.timer:Cancel(); wipeState.timer = nil end
          if C_Timer and type(C_Timer.NewTimer) == "function" then
            wipeState.timer = C_Timer.NewTimer(WIPE_DEBOUNCE, function()
              wipeState.timer = nil
              RestoreWipedSlots(spec)
            end)
          else
            RestoreWipedSlots(spec)
          end
        end
      elseif T.Number(slot) and slot >= 1 and slot <= T.SLOT_LIMIT and not SlotOccupied(slot) then
        local emptied = wipeState.userEmptied[spec]
        if not (emptied and emptied[slot]) then
          local character = Character(false)
          local key = character and character.active[spec]
          local state = character and character.specs[spec]
          if key and state and SameRecord(state.base, key) and state.base.slots[slot] ~= nil then
            wipeState.suspects[spec] = wipeState.suspects[spec] or {}
            wipeState.suspects[spec][slot] = true
            if wipeState.timer then wipeState.timer:Cancel(); wipeState.timer = nil end
            if C_Timer and type(C_Timer.NewTimer) == "function" then
              wipeState.timer = C_Timer.NewTimer(WIPE_DEBOUNCE, function()
                wipeState.timer = nil
                RestoreWipedSlots(spec)
              end)
            else
              RestoreWipedSlots(spec)
            end
          end
        end
      end
    end
    return
  end
  if RespecArmedFor(spec) then return end
  if T.Number(slot) and slot >= 1 and slot <= T.SLOT_LIMIT then
    if Unsettling() then
      wipeState.zoneEdited[slot] = true
    end
    if spec then
      if wipeState.suspects[spec] then
        wipeState.suspects[spec][slot] = nil
      end
      if not SlotOccupied(slot) then
        wipeState.userEmptied[spec] = wipeState.userEmptied[spec] or {}
        wipeState.userEmptied[spec][slot] = true
      elseif wipeState.userEmptied[spec] then
        wipeState.userEmptied[spec][slot] = nil
      end
    end
  end
  local character = spec and T.Number(slot) and slot >= 1 and slot <= T.SLOT_LIMIT and Character(false)
  -- (an undo of the last load leaves the slots you changed since as you made them)
  local undo = character and UndoFor(spec)
  if undo then
    undo.edited[slot] = true
  end
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  local state = character and character.specs[spec]
  if not (profile and type(profile.layout) == "table" and type(profile.layout.slots) == "table") then
    return
  end
  if not ReadBlocker() then
    -- A record still guessed (see Record) becomes a real one at your first edit, so the edit can be counted.
    if not (state and SameRecord(state.base, key)) then
      Changes(character, spec, true)
      state = character.specs[spec]
    end
    if state and SameRecord(state.base, key) then
      local now = Bars.ReadSlot(slot)
      local layoutMax = LayoutMaxRanks(profile.layout.slots)
      local recordMax = LayoutMaxRanks(state.base.slots)
      Refresh(state.base, profile.layout, slot, now, layoutMax, recordMax)
      -- Travel can refresh slots without changing the buttons saved in them.
      if AutoUpdateOn(state) and Helper.db.barProfiles.enabled and
          SlotDiffers(profile.layout.slots[slot], state.base.slots[slot], now, layoutMax, recordMax) then
        if not pendingUpdate or pendingUpdate.state ~= state or pendingUpdate.key ~= key then
          pendingUpdate = {character=character, state=state, key=key, spec=spec, name=profile.name, slots={}}
        end
        pendingUpdate.slots[slot] = true
        scheduleAutoUpdate()
      end
    end
  elseif AutoUpdateOn(state) and Helper.db.barProfiles.enabled then
    state = SpecState(character, spec)
    if not pendingUpdate or pendingUpdate.state ~= state or pendingUpdate.key ~= key then
      pendingUpdate = {character=character, state=state, key=key, spec=spec, name=profile.name, slots={}}
    end
    pendingUpdate.slots[slot] = true
    scheduleAutoUpdate()
  end
end

function Bars.Undo(forSpec)
  local spec = SpecFor(forSpec, "nothing changed")
  if not spec then
    return false
  end
  local character = Character(false)
  local saved = character and UndoFor(spec)
  if not saved or type(saved.layout) ~= "table" then
    Say(("%s has no load to undo this session."):format(SpecName(spec)))
    return false
  end
  if saved.layout.spec ~= spec then
    Say(("That undo is marked as %s's, not %s's; nothing changed."):format(SpecName(saved.layout.spec), SpecName(spec)))
    return false
  end
  -- Slots you changed since the load stay as you made them (an undo puts back only what the load changed).
  local undo, keptCount = { spec = saved.layout.spec, class = saved.layout.class, slots = {} }, 0
  for slot = 1, T.SLOT_LIMIT do
    if saved.edited[slot] then
      undo.slots[slot] = { kind = "unknown" }
      keptCount = keptCount + 1
    else
      undo.slots[slot] = saved.layout.slots[slot]
    end
  end
  local returnTo, returnBase = saved.active, saved.base
  wipeState.queuedLoad = nil
  ClearWipeTracking(spec)
  ClearUserEmptied(spec)
  local started, _, _, _, async = Apply(character, undo, spec, ("Undid the last load on %s"):format(SpecName(spec)), nil,
    function(done, touched, _, afterSlots)
      if keptCount > 0 then
        Report(("Kept %d slot%s you changed since that load."):format(keptCount, keptCount == 1 and "" or "s"))
      end
      if done then
        -- The profile loaded before, with its record from then: changes made to it before that load still count.
        -- A slot the undo couldn't set back is as the undo left it: not a change of yours, and (differing from the
        -- record) the profile's own button there is never written over.
        character.active[spec] = returnTo
        local profile = returnTo and character.profiles[returnTo]
        local base
        if profile and type(profile.layout) == "table" and type(profile.layout.slots) == "table" then
          -- (no record kept for it, from a build before 1.21.1: the bars as they were before that load, exactly what
          -- the undo puts back. Guessing from the profile instead counted an update made on the other spec since as
          -- changes here, and offered to reverse it.)
          local from = SameRecord(returnBase, returnTo) and returnBase or { slots = undo.slots }
          base = { key = returnTo, slots = {}, guess = from.guess }
          for slot, entry in pairs(from.slots) do
            base.slots[slot] = entry
          end
          local now = afterSlots or Snapshot(spec).slots
          local undoMax = LayoutMaxRanks(undo.slots)
          for slot = 1, T.SLOT_LIMIT do
            if not Matches(undo.slots[slot], now[slot], undoMax) then
              base.slots[slot] = now[slot]
            end
          end
        end
        SetBase(character, spec, base)
        SetPending(character, spec, nil, nil)
      else
        AfterApply(character, spec, done, touched, nil, nil, afterSlots)
      end
      Changed()
    end)
  return started or async == true
end

local function PurgeProfileRefs(character, key)
  for spec, active in pairs(character.active) do
    if active == key then character.active[spec] = nil end
  end
  for _, state in pairs(character.specs) do
    if type(state.base) == "table" and state.base.key == key then state.base = nil end
    if type(state.pending) == "table" and state.pending.key == key then state.pending = nil end
  end
  EachUndo(function(undo)
    if undo.active == key then undo.active = nil end
    if type(undo.base) == "table" and undo.base.key == key then undo.base = nil end
  end)
end

function Bars.Copy(sourceName, newName)
  local character = Character(false)
  local source = Find(character, sourceName)
  if not source then
    return Missing(sourceName)
  end
  local layout = source.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" then
    Say(('"%s" is damaged; nothing copied.'):format(source.name))
    return false, "that profile is damaged"
  end
  local name, bad = CleanName(newName)
  if not name then
    Say("Not copied: " .. bad .. ".")
    return false, bad
  end
  local newKey = Key(name)
  if character.profiles[newKey] then
    local text = ('a profile named "%s" already exists'):format(character.profiles[newKey].name)
    Say("Not copied: " .. text .. ".")
    return false, text
  end
  local spec = T.Number(layout.spec) and layout.spec or Bars.ActiveSpec() or 1
  local copied = NewLayout(spec, CopySlots(layout.slots))
  if layout.class then
    copied.class = layout.class
  end
  character.profiles[newKey] = { name = name, layout = copied }
  Report(('Copied "%s" to "%s".'):format(source.name, name))
  Changed()
  return true
end

function Bars.Rename(oldName, newName)
  local character = Character(false)
  local profile = Find(character, oldName)
  if not profile then
    return Missing(oldName)
  end
  local name, bad = CleanName(newName)
  if not name then
    Say("Not renamed: " .. bad .. ".")
    return false, bad
  end
  local oldKey, newKey = Key(profile.name), Key(name)
  if newKey ~= oldKey and character.profiles[newKey] then
    local text = ('a profile named "%s" already exists'):format(character.profiles[newKey].name)
    Say("Not renamed: " .. text .. ".")
    return false, text
  end
  local oldDisplay = profile.name
  character.profiles[oldKey] = nil
  profile.name = name
  character.profiles[newKey] = profile
  for spec, key in pairs(character.active) do
    if key == oldKey then character.active[spec] = newKey end
  end
  if type(pendingUpdate) == "table" and pendingUpdate.key == oldKey then
    pendingUpdate.key = newKey
  end
  for _, state in pairs(character.specs) do
    if type(state.base) == "table" and state.base.key == oldKey then state.base.key = newKey end
    if type(state.pending) == "table" and state.pending.key == oldKey then state.pending.key = newKey end
  end
  EachUndo(function(undo)
    if undo.active == oldKey then undo.active = newKey end
    if type(undo.base) == "table" and undo.base.key == oldKey then undo.base.key = newKey end
  end)
  local clearedRespec = false
  if respecSession and respecSession.newKey == oldKey then
    respecSession = nil
    clearedRespec = true
  end
  Report(('Renamed "%s" to "%s".'):format(oldDisplay, name))
  Changed()
  if clearedRespec and Bars.onRespecUpdate then Bars.onRespecUpdate() end
  return true
end

function Bars.Delete(rawName)
  local character = Character(false)
  local profile = Find(character, rawName)
  if not profile then
    return Missing(rawName)
  end
  local key = Key(profile.name)
  if wipeState.queuedLoad and wipeState.queuedLoad.key == key then
    wipeState.queuedLoad = nil
  end
  if type(pendingUpdate) == "table" and pendingUpdate.key == key then
    CancelAutoWork()
  end
  character.profiles[key] = nil
  PurgeProfileRefs(character, key)
  local clearedRespec = false
  if respecSession and respecSession.newKey == key then
    respecSession = nil
    clearedRespec = true
  end
  Report(('Deleted the profile "%s". Your bars are as they were.'):format(profile.name))
  Changed()
  if clearedRespec and Bars.onRespecUpdate then Bars.onRespecUpdate() end
  return true
end

-- Deferred placement for unlearned spells after a load ------------------------------------------------------

local function PendingSlotsList(character, spec)
  if not character or not spec then return nil end
  local key = character.active[spec]
  local profile = key and character.profiles[key]
  local layout = profile and profile.layout
  local state = character.specs[spec]
  local pending = state and state.pending
  if type(layout) ~= "table" or type(layout.slots) ~= "table"
      or type(pending) ~= "table" or type(pending.slots) ~= "table" or pending.key ~= key then
    return nil
  end
  local ordered = {}
  for slot, on in pairs(pending.slots) do
    if on and T.Number(slot) then
      local entry = layout.slots[slot]
      if type(entry) == "table" and (entry.kind == "spell" or entry.kind == "item") then
        ordered[#ordered + 1] = slot
      end
    end
  end
  table.sort(ordered)
  return ordered, profile, layout, state, pending, key
end

local function UnlearnedKey(spec, key, slot)
  return tostring(spec) .. ":" .. tostring(key) .. ":" .. tostring(slot)
end

local function TalentRescanActive(spec)
  return spec ~= nil
    and (talentRescanPending[spec] == true or (talentRescanUntil ~= nil and GetTime() <= talentRescanUntil))
end

local function NoteJustLearned(spellID)
  if not (T and T.Number(spellID) and spellID > 0) then return end
  local untilAt = GetTime() + LEARNED_WINDOW
  justLearned[spellID] = untilAt
  local info = T.Spell and T.Spell(spellID)
  if info and T.Text(info.name) then
    justLearned[info.name] = untilAt
  end
end

local function WasRecentlyLearned(want, learnedID)
  local now = GetTime()
  for _, key in ipairs({ learnedID, want and want.id, want and want.name }) do
    local ts = key ~= nil and justLearned[key]
    if ts then
      if now <= ts then return true end
      justLearned[key] = nil
    end
  end
  return false
end

NoteUnlearnedSavedSpells = function(spec)
  if not settings or not settings.enabled or not spec or spec ~= Bars.ActiveSpec() then return end
  local character = Character(false)
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  local layout = profile and profile.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" then return end
  local layoutMax = LayoutMaxRanks(layout.slots)
  for slot = 1, T.SLOT_LIMIT do
    local want = layout.slots[slot]
    if want and want.kind == "spell" and LoadSpellID(want, layoutMax) == nil then
      seenUnlearned[UnlearnedKey(spec, key, slot)] = true
    end
  end
end

HasPendingWork = function(spec)
  if not settings or not settings.enabled then return false end
  spec = spec or Bars.ActiveSpec()
  local character = spec and Character(false)
  local ordered = PendingSlotsList(character, spec)
  if ordered ~= nil and #ordered > 0 then return true end
  if (TalentRescanActive(spec) or supersededCheckPending[spec] == true) and character then
    local key = character.active[spec]
    local profile = key and character.profiles[key]
    return type(profile) == "table" and type(profile.layout) == "table" and type(profile.layout.slots) == "table"
  end
  return false
end

SyncPendingSlots = function(forSpec, checkSuperseded)
  local targetSpec = forSpec or Bars.ActiveSpec()
  if checkSuperseded == true and settings and settings.enabled and targetSpec and not RespecArmedFor(targetSpec) then
    supersededCheckPending[targetSpec] = true
  end
  if pendingTimer and (forSpec == nil or forSpec == Bars.ActiveSpec()) then
    pendingTimer:Cancel()
    pendingTimer = nil
  end
  if not settings or not settings.enabled or applying
      or T.Locked() or CursorKind() ~= nil or ReadBlocker() then
    if settings and settings.enabled and not applying and CursorKind() ~= nil and HasPendingWork(targetSpec) then
      waitingForEmptyCursor = true
    end
    return 0
  end
  waitingForEmptyCursor = false
  local spec = targetSpec
  if not spec or spec ~= Bars.ActiveSpec() then return 0 end
  local character = Character(false)
  local state = character and character.specs[spec]
  local key = character and character.active[spec]
  local pending = state and state.pending
  local doRescan = TalentRescanActive(spec) and not RespecArmedFor(spec)
  local doSuperseded = (supersededCheckPending[spec] == true) and not RespecArmedFor(spec)
  if type(pending) ~= "table" or type(pending.slots) ~= "table" then
    pending = nil
  elseif key ~= pending.key then
    state.pending = nil
    pending = nil
  end
  if not pending and not doRescan and not doSuperseded then return 0 end
  local profile = key and character.profiles[key]
  local layout = profile and profile.layout
  if type(layout) ~= "table" or type(layout.slots) ~= "table" then
    if state then state.pending = nil end
    if doRescan then talentRescanPending[spec] = nil end
    if doSuperseded then supersededCheckPending[spec] = nil end
    return 0
  end

  local slotsToCheck, pendingSet = {}, {}
  if pending then
    for slot, on in pairs(pending.slots) do
      if on and T.Number(slot) then
        slotsToCheck[#slotsToCheck + 1] = slot
        pendingSet[slot] = true
      else
        pending.slots[slot] = nil
      end
    end
    table.sort(slotsToCheck)
  end
  if #slotsToCheck == 0 and not doRescan and not doSuperseded then
    if state then state.pending = nil end
    return 0
  end

  local layoutMax = LayoutMaxRanks(layout.slots)
  local hasBase = SameRecord(state and state.base, key)
  local recordMax = hasBase and LayoutMaxRanks(state.base.slots) or nil
  local placed, interrupted = {}, false

  local function PutGuarded(slot, want, maxRanks)
    applying = true
    T.BeginOurs()
    local callOK, done, reason, changed, nowSlot = pcall(Put, slot, want, maxRanks)
    applying = false
    T.EndOurs()
    if not callOK then
      error(done, 0)
    end
    return done, reason, changed, nowSlot
  end

  for _, slot in ipairs(slotsToCheck) do
    if T.Locked() or Bars.ActiveSpec() ~= spec or CursorKind() ~= nil then
      interrupted = true
      break
    end
    local want = layout.slots[slot]
    if not want or (want.kind ~= "spell" and want.kind ~= "item") then
      pending.slots[slot] = nil
    elseif want.kind == "item" then
      local now = Bars.ReadSlot(slot)
      if Matches(want, now, layoutMax) then
        if hasBase then state.base.slots[slot] = now end
        pending.slots[slot] = nil
      elseif not failedUnownedItems[want.id] and ItemUtil.CanPickupNow(want.id) then
        local was = hasBase and state.base.slots[slot] or nil
        local untouched = now == nil or Matches(was, now, recordMax)
          or (now.kind == "item" and not ItemUtil.IsOwned(now.id))
        if untouched and Replaceable(now) then
          local done, _, _, nowSlot = PutGuarded(slot, want, layoutMax)
          if done then
            if hasBase then state.base.slots[slot] = nowSlot or Bars.ReadSlot(slot) end
            pending.slots[slot] = nil
            placed[#placed + 1] = ("%s (slot %d)"):format(Label(want), slot)
          elseif not ItemUtil.IsOwned(want.id) then
            failedUnownedItems[want.id] = true
          end
        elseif not untouched then
          pending.slots[slot] = nil
        end
      end
    else
      local learnedID = LoadSpellID(want, layoutMax)
      if learnedID ~= nil then
        local uKey = UnlearnedKey(spec, key, slot)
        local now = Bars.ReadSlot(slot)
        local sameLearnedID = now and (now.id == learnedID
          or (T.KnownOverride and (T.KnownOverride(learnedID) == now.id or T.KnownOverride(now.id) == learnedID)))
        if Matches(want, now, layoutMax) and sameLearnedID then
          if hasBase then state.base.slots[slot] = now end
          pending.slots[slot] = nil
          seenUnlearned[uKey] = nil
        else
          local was = hasBase and state.base.slots[slot] or nil
          local untouched = now == nil or Matches(was, now, recordMax)
            or (now.kind == "spell" and not CanLoad(now))
          local failKey = uKey .. ":" .. tostring(learnedID)
          if untouched and Replaceable(now) and not failedPendingSpells[failKey] then
            local done, _, _, nowSlot = PutGuarded(slot, want, layoutMax)
            if done then
              if hasBase then state.base.slots[slot] = nowSlot or Bars.ReadSlot(slot) end
              pending.slots[slot] = nil
              seenUnlearned[uKey] = nil
              failedPendingSpells[failKey] = nil
              placed[#placed + 1] = ("%s (slot %d)"):format(Label(want), slot)
            else
              failedPendingSpells[failKey] = true
            end
          elseif not untouched then
            pending.slots[slot] = nil
          end
        end
      end
    end
  end

  if doRescan and not interrupted then
    for slot = 1, T.SLOT_LIMIT do
      if T.Locked() or Bars.ActiveSpec() ~= spec or CursorKind() ~= nil then
        interrupted = true
        break
      end
      if not pendingSet[slot] then
        local want = layout.slots[slot]
        if want and want.kind == "spell" then
          local learnedID = LoadSpellID(want, layoutMax)
          local uKey = UnlearnedKey(spec, key, slot)
          if learnedID == nil then
            seenUnlearned[uKey] = true
          else
            local now = Bars.ReadSlot(slot)
            local sameLearnedID = now and (now.id == learnedID
              or (T.KnownOverride and (T.KnownOverride(learnedID) == now.id or T.KnownOverride(now.id) == learnedID)))
            if Matches(want, now, layoutMax) and sameLearnedID then
              seenUnlearned[uKey] = nil
            else
              local emptyOrDead = (now == nil) or (now.kind == "spell" and not CanLoad(now))
              if emptyOrDead and Replaceable(now) then
                local was = hasBase and state.base.slots[slot] or nil
                local qualifies = (now ~= nil) or (not Matches(want, was, layoutMax))
                  or WasRecentlyLearned(want, learnedID) or (seenUnlearned[uKey] == true)
                local failKey = uKey .. ":" .. tostring(learnedID)
                if qualifies and not failedPendingSpells[failKey] then
                  local done, _, _, nowSlot = PutGuarded(slot, want, layoutMax)
                  if done then
                    if hasBase then state.base.slots[slot] = nowSlot or Bars.ReadSlot(slot) end
                    seenUnlearned[uKey] = nil
                    failedPendingSpells[failKey] = nil
                    placed[#placed + 1] = ("%s (slot %d)"):format(Label(want), slot)
                  else
                    failedPendingSpells[failKey] = true
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  if doSuperseded and not interrupted then
    local canAutoUpdate = AutoUpdateOn(state)
    for slot = 1, T.SLOT_LIMIT do
      if T.Locked() or Bars.ActiveSpec() ~= spec or CursorKind() ~= nil then
        interrupted = true
        break
      end
      if not pendingSet[slot] then
        local want = layout.slots[slot]
        if want and want.kind == "spell" and T.Number(want.id) then
          local now = Bars.ReadSlot(slot)
          local emptyOrDead = (now == nil) or (now.kind == "spell" and not CanLoad(now))
          if emptyOrDead and Replaceable(now) then
            local was = hasBase and state.base.slots[slot] or nil
            local wasHadSpell = (not hasBase) or (was ~= nil and was.kind == "spell"
              and (was.id == want.id or Matches(want, was, layoutMax)
                or (WantSpellName(want) ~= nil and WantSpellName(want) == WantSpellName(was))))
            if wasHadSpell then
              local oldID = (was and T.Number(was.id)) and was.id or want.id
              local oldKnown = T.Known(oldID) or (T.KnownWithOverrides and T.KnownWithOverrides(oldID))
              if not oldKnown then
                local learnedID = LoadSpellID(want, layoutMax)
                local uKey = UnlearnedKey(spec, key, slot)
                local failKey = uKey .. ":" .. tostring(learnedID)
                if learnedID ~= nil and learnedID ~= oldID and not failedPendingSpells[failKey] then
                  local done, _, _, nowSlot = PutGuarded(slot, want, layoutMax)
                  if done then
                    local placedSlot = nowSlot or Bars.ReadSlot(slot)
                    if hasBase then state.base.slots[slot] = placedSlot end
                    if canAutoUpdate and placedSlot then
                      layout.slots[slot] = placedSlot
                    end
                    seenUnlearned[uKey] = nil
                    failedPendingSpells[failKey] = nil
                    placed[#placed + 1] = ("%s (slot %d)"):format(Label(placedSlot or want), slot)
                  else
                    failedPendingSpells[failKey] = true
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  if pending and next(pending.slots) == nil and state then
    state.pending = nil
  end
  if doRescan and not interrupted then
    talentRescanPending[spec] = nil
  end
  if doSuperseded and not interrupted then
    supersededCheckPending[spec] = nil
  end
  if #placed > 0 then
    Report(('Restored %s for "%s".'):format(table.concat(placed, ", "), profile.name))
    Changed()
  end
  return #placed
end

local function SchedulePendingSync()
  if not HasPendingWork() then return end
  if pendingTimer then
    pendingTimer:Cancel()
    pendingTimer = nil
  end
  if C_Timer and type(C_Timer.NewTimer) == "function" then
    pendingTimer = C_Timer.NewTimer(0.25, function()
      pendingTimer = nil
      SyncPendingSlots()
    end)
  elseif C_Timer and type(C_Timer.After) == "function" then
    C_Timer.After(0.25, function()
      SyncPendingSlots()
    end)
  else
    SyncPendingSlots()
  end
end

-- Action bar wipe guard: restores slots suddenly cleared by loading screens, spec swaps, or shapeshift bugs -

local function WipeFailKey(spec, slot, want)
  return tostring(spec) .. ":" .. tostring(slot) .. ":" .. tostring(want.kind) .. ":" .. tostring(want.id or want.name or "")
end

local function CanRestoreWipedEntry(want, maxRanks)
  if type(want) ~= "table" or not Placeable(want) then
    return false
  end
  if want.kind == "spell" then
    return LoadSpellID(want, maxRanks) ~= nil
  elseif want.kind == "item" then
    return not failedUnownedItems[want.id] and ItemUtil.CanPickupNow(want.id)
  elseif want.kind == "macro" then
    return resolveMacro(want) ~= nil
  elseif EquipmentSetName(want) then
    return ResolveEquipmentSet(EquipmentSetName(want)) ~= nil
  end
  return false
end

HasWipeWork = function(forSpec)
  if not WipeGuardOn() then return false end
  local spec = forSpec or Bars.ActiveSpec()
  if not spec then return false end
  if wipeState.pending[spec] == true or wipeState.fullScan[spec] == true then return true end
  local sus = wipeState.suspects[spec]
  if type(sus) == "table" and next(sus) ~= nil then return true end
  return wipeState.preZone ~= nil and wipeState.preZone.spec == spec
end

local function ScheduleWipeCheck(forSpec)
  if not WipeGuardOn() then return end
  CancelWipeTimer()
  local spec = forSpec or Bars.ActiveSpec()
  if not spec then return end
  if C_Timer and type(C_Timer.NewTimer) == "function" then
    wipeState.timer = C_Timer.NewTimer(WIPE_DEBOUNCE, function()
      wipeState.timer = nil
      RestoreWipedSlots(spec)
    end)
  else
    RestoreWipedSlots(spec)
  end
end

local function CollectWipedSteps(spec)
  local currentSpent = TalentPoints and TalentPoints(spec) or nil
  local pz = wipeState.preZone
  if pz and pz.spec == spec and pz.spent ~= nil and currentSpent ~= nil and currentSpent < pz.spent then
    wipeState.preZone = nil
    return {}
  end
  if lastSpent[spec] ~= nil and currentSpent ~= nil and currentSpent < lastSpent[spec] then
    return {}
  end

  local steps, stepBySlot = {}, {}
  local emptied = wipeState.userEmptied[spec]
  local suspects = wipeState.suspects[spec]

  -- Layer 1: Exact diff against the live pre-loading-screen snapshot (even 1 missing slot or unsaved button).
  if pz and pz.spec == spec and type(pz.slots) == "table" then
    local preMax = LayoutMaxRanks(pz.slots)
    for slot = 1, T.SLOT_LIMIT do
      local want = pz.slots[slot]
      if want ~= nil and not wipeState.zoneEdited[slot] and not (emptied and emptied[slot])
          and Bars.ReadSlot(slot) == nil and CanRestoreWipedEntry(want, preMax)
          and not wipeState.failed[WipeFailKey(spec, slot, want)] then
        local step = { slot = slot, want = want, maxRanks = preMax }
        steps[#steps + 1] = step
        stepBySlot[slot] = step
      end
    end
  end

  -- Layer 2 & 3: Active profile + state.base multi-slot / bar-page wipe detector (and explicit non-user clears).
  local character = Character(false)
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  local layout = profile and profile.layout
  local state = character and character.specs[spec]
  local hasBase = SameRecord(state and state.base, key)
  if profile and type(layout) == "table" and type(layout.slots) == "table" and hasBase then
    local layoutMax = LayoutMaxRanks(layout.slots)
    local profileCandidates, pageCounts = {}, {}
    local basePopulated, addedForeign = 0, 0
    for slot = 1, T.SLOT_LIMIT do
      local want = layout.slots[slot]
      local was = state.base.slots[slot]
      local now = Bars.ReadSlot(slot)
      if want ~= nil and was ~= nil and Matches(want, was, layoutMax) then
        basePopulated = basePopulated + 1
        if now == nil and not stepBySlot[slot] and not wipeState.zoneEdited[slot]
            and not (emptied and emptied[slot]) and CanRestoreWipedEntry(want, layoutMax)
            and not wipeState.failed[WipeFailKey(spec, slot, want)] then
          profileCandidates[#profileCandidates + 1] = { slot = slot, want = want, maxRanks = layoutMax }
          local page = math.floor((slot - 1) / 12) + 1
          pageCounts[page] = (pageCounts[page] or 0) + 1
        end
      elseif now ~= nil and was == nil and want == nil then
        addedForeign = addedForeign + 1
      end
    end
    if addedForeign == 0 and #profileCandidates > 0 then
      local pageWipe = false
      for _, count in pairs(pageCounts) do
        if count >= 2 then pageWipe = true; break end
      end
      local multiWipe = #profileCandidates >= 3
        or (#profileCandidates >= 2 and basePopulated >= 3 and (#profileCandidates / basePopulated) >= 0.4)
      if pageWipe or multiWipe then
        for _, cand in ipairs(profileCandidates) do
          steps[#steps + 1] = cand
          stepBySlot[cand.slot] = cand
        end
      elseif type(suspects) == "table" then
        for _, cand in ipairs(profileCandidates) do
          if suspects[cand.slot] then
            steps[#steps + 1] = cand
            stepBySlot[cand.slot] = cand
          end
        end
      end
    end
  end

  if #steps > 1 then
    table.sort(steps, function(a, b) return a.slot < b.slot end)
  end
  return steps, profile, state, key
end

RestoreWipedSlots = function(forSpec)
  CancelWipeTimer()
  if not WipeGuardOn() then
    ClearWipeTracking(forSpec)
    return 0
  end
  local spec = forSpec or Bars.ActiveSpec()
  if not spec or spec ~= Bars.ActiveSpec() then return 0 end
  if RespecArmedFor(spec) then
    ClearWipeTracking(spec)
    return 0
  end
  if applying or activeLoad or wipeState.job then
    wipeState.pending[spec] = true
    return 0
  end
  if YourEdit() or CursorKind() ~= nil then
    wipeState.pending[spec] = true
    if CursorKind() ~= nil then
      waitingForEmptyCursor = true
    end
    return 0
  end
  if ReadBlocker() then
    wipeState.pending[spec] = true
    return 0
  end

  local steps, profile, state, key = CollectWipedSteps(spec)
  if #steps == 0 then
    if wipeState.preZone and wipeState.preZone.spec == spec then
      wipeState.preZone = nil
    end
    wipeState.zoneEdited = {}
    wipeState.pending[spec] = nil
    wipeState.suspects[spec] = nil
    wipeState.fullScan[spec] = nil
    wipeState.combatAnnounced[spec] = nil
    return 0
  end

  if T.Locked() then
    wipeState.pending[spec] = true
    if not wipeState.combatAnnounced[spec] then
      wipeState.combatAnnounced[spec] = true
      Report(("Detected %d wiped action bar slot%s; will restore %s as soon as combat ends."):format(
        #steps, #steps == 1 and "" or "s", #steps == 1 and "it" or "them"))
    end
    return 0
  end

  local hasBase = SameRecord(state and state.base, key)
  local nextIndex, restored, interrupted = 1, 0, false
  local job = { cancelled = false, finished = false, spec = spec }
  wipeState.job = job
  applying = true
  T.BeginOurs()

  local function finishWipe()
    if job.finished then return restored end
    job.finished = true
    if wipeState.job == job then wipeState.job = nil end
    if not activeLoad and applying then
      applying = false
      T.EndOurs()
    end
    if job.cancelled then
      return restored
    end
    if interrupted then
      wipeState.pending[spec] = true
      if CursorKind() ~= nil then
        waitingForEmptyCursor = true
      end
    else
      if wipeState.preZone and wipeState.preZone.spec == spec then
        wipeState.preZone = nil
      end
      wipeState.zoneEdited = {}
      wipeState.pending[spec] = nil
      wipeState.suspects[spec] = nil
      wipeState.fullScan[spec] = nil
      wipeState.combatAnnounced[spec] = nil
    end
    if restored > 0 then
      if profile then
        Report(('Restored %d wiped action bar slot%s from "%s".'):format(
          restored, restored == 1 and "" or "s", profile.name))
      else
        Report(('Restored %d action bar slot%s wiped during the loading screen.'):format(
          restored, restored == 1 and "" or "s"))
      end
      Changed()
    end
    return restored
  end

  local function runWipeBatch()
    if job.cancelled or wipeState.job ~= job then return restored end
    local ops, yielded = 0, false
    local ok, err = pcall(function()
      while nextIndex <= #steps do
        if T.Locked() or Bars.ActiveSpec() ~= spec or CursorKind() ~= nil or T.TemporaryBar() then
          interrupted = true
          break
        end
        if ops >= APPLY_BATCH and C_Timer and type(C_Timer.After) == "function" then
          yielded = true
          break
        end
        local step = steps[nextIndex]
        nextIndex = nextIndex + 1
        if Bars.ReadSlot(step.slot) == nil then
          if not T.IsTotemSlot(step.slot) then
            ops = ops + 1
          end
          local done, _, _, nowSlot = Put(step.slot, step.want, step.maxRanks)
          if done then
            restored = restored + 1
            if hasBase then
              state.base.slots[step.slot] = nowSlot or Bars.ReadSlot(step.slot)
            end
          else
            wipeState.failed[WipeFailKey(spec, step.slot, step.want)] = true
            if step.want.kind == "item" and not ItemUtil.IsOwned(step.want.id) then
              failedUnownedItems[step.want.id] = true
            end
          end
        end
      end
    end)
    if not ok then
      if wipeState.job == job then wipeState.job = nil end
      job.finished = true
      if not activeLoad and applying then
        applying = false
        T.EndOurs()
      end
      error(err, 0)
    end
    if yielded and not interrupted and nextIndex <= #steps then
      C_Timer.After(0, runWipeBatch)
      return restored
    end
    return finishWipe()
  end

  return runWipeBatch()
end

local function ArmTalentRescan(forSpec)
  if not settings or not settings.enabled then return end
  local spec = forSpec or Bars.ActiveSpec()
  if not spec or RespecArmedFor(spec) or Unsettling() then return end
  talentRescanUntil = GetTime() + RESCAN_WINDOW
  talentRescanPending[spec] = true
  SchedulePendingSync()
end

function Bars.PendingSpells(forSpec)
  local spec = forSpec or Bars.ActiveSpec()
  local character = spec and Character(false)
  local ordered, _, layout = PendingSlotsList(character, spec)
  if not ordered then return {} end
  local list = {}
  for _, slot in ipairs(ordered) do
    local entry = layout.slots[slot]
    if entry and entry.kind == "spell" then
      list[#list + 1] = { slot = slot, label = Label(entry), entry = entry }
    end
  end
  return list
end

function Bars.HasPendingSpell(spellID, spellName)
  if not settings or not settings.enabled then return false end
  local spec = Bars.ActiveSpec()
  local waiting = Bars.PendingSpells(spec)
  for _, item in ipairs(waiting) do
    local entry = item.entry
    if entry and ((spellID ~= nil and entry.id == spellID) or (spellName ~= nil and entry.name == spellName)) then
      return true
    end
  end
  if settings and settings.enabled and spec and TalentRescanActive(spec) and not ReadBlocker() then
    local character = Character(false)
    local key = character and character.active[spec]
    local profile = key and character.profiles[key]
    local layout = profile and profile.layout
    if type(layout) == "table" and type(layout.slots) == "table" then
      for slot, entry in pairs(layout.slots) do
        if T.Number(slot) and type(entry) == "table" and entry.kind == "spell"
            and ((spellID ~= nil and entry.id == spellID) or (spellName ~= nil and entry.name == spellName)) then
          local now = Bars.ReadSlot(slot)
          if now == nil or (now.kind == "spell" and not CanLoad(now)) then
            return true
          end
        end
      end
    end
  end
  return false
end

-- Respec & talent-reset protection -------------------------------------------------------------------------

TalentPoints = function(spec)
  local traits = C_Traits
  local specInfo = C_SpecializationInfo
  if type(traits) == "table" and type(traits.GetConfigInfo) == "function"
      and type(traits.GetTreeCurrencyInfo) == "function" then
    local configID
    if type(specInfo) == "table" and type(specInfo.GetCombatConfigIDForSpecGroup) == "function" and spec then
      local ok, id = pcall(specInfo.GetCombatConfigIDForSpecGroup, spec)
      if ok and T.Number(id) then configID = id end
    end
    local classTalents = rawget(_G, "C_ClassTalents")
    if not configID and type(classTalents) == "table" and type(classTalents.GetActiveConfigID) == "function" then
      local ok, id = pcall(classTalents.GetActiveConfigID)
      if ok and T.Number(id) then configID = id end
    end
    if configID then
      local okC, cfg = pcall(traits.GetConfigInfo, configID)
      if okC and type(cfg) == "table" and type(cfg.treeIDs) == "table" then
        local spent, unspent, any = 0, 0, false
        for _, treeID in ipairs(cfg.treeIDs) do
          if T.Number(treeID) then
            local okT, list = pcall(traits.GetTreeCurrencyInfo, configID, treeID, true)
            if okT and type(list) == "table" then
              for _, info in ipairs(list) do
                if type(info) == "table" then
                  if T.Number(info.spent) then spent = spent + info.spent; any = true end
                  if T.Number(info.quantity) then unspent = unspent + info.quantity; any = true end
                end
              end
            end
          end
        end
        if any then return spent, unspent end
      end
    end
  end

  local spent, unspent, anySpent = 0, nil, false
  local getNumTabs = rawget(_G, "GetNumTalentTabs")
  local getTabInfo = rawget(_G, "GetTalentTabInfo")
  if type(specInfo) == "table" and type(specInfo.GetSpecializationInfo) == "function" then
    local tabCount = 3
    if type(getNumTabs) == "function" then
      local okN, n = pcall(getNumTabs)
      if okN and T.Number(n) and n > 0 then tabCount = n end
    end
    for i = 1, tabCount do
      local okS, _, _, _, _, _, _, pts = pcall(specInfo.GetSpecializationInfo, i, false, false, nil, nil, spec)
      if okS and T.Number(pts) then
        spent = spent + pts
        anySpent = true
      end
    end
  elseif type(getNumTabs) == "function" and type(getTabInfo) == "function" then
    local okN, n = pcall(getNumTabs)
    if okN and T.Number(n) and n > 0 then
      for i = 1, n do
        local okT, a, _, pts3, _, pts5 = pcall(getTabInfo, i, false, false, spec)
        if okT then
          local pts = type(a) == "number" and pts5 or pts3
          if T.Number(pts) then
            spent = spent + pts
            anySpent = true
          end
        end
      end
    end
  end

  local getUnspent = rawget(_G, "UnitCharacterPoints")
  if type(getUnspent) == "function" then
    local okU, pts = pcall(getUnspent, "player")
    if okU and T.Number(pts) then unspent = pts end
  end
  if anySpent then
    return spent, unspent
  end
  return nil, unspent
end

CancelAutoWork = function()
  if autoTimer then
    autoTimer:Cancel()
    autoTimer = nil
  end
  pendingUpdate = nil
end

local function ArmRespec()
  local spec = Bars.ActiveSpec()
  local character = spec and Character(false)
  local key = character and character.active[spec]
  local profile = key and character.profiles[key]
  if not (settings and settings.enabled and profile) then return end
  CancelAutoWork()
  local spent = TalentPoints(spec)
  respecArmed = {
    spec = spec,
    prevKey = key,
    prevName = profile.name,
    prevSpent = spent or lastSpent[spec],
    untilAt = GetTime() + 5,
  }
end

local function HandleRespec(spec, reason, prevNameOverride, prevKeyOverride)
  respecArmed = nil
  CancelAutoWork()
  if not settings or not settings.enabled or not spec then return end
  local character = Character(false)
  local oldKey = prevKeyOverride or (character and character.active[spec])
  local oldProfile = oldKey and character.profiles[oldKey]
  if not oldProfile then return end
  if respecSession and respecSession.spec == spec and oldKey == respecSession.newKey
      and character.profiles[oldKey] then
    if Bars.onRespec then Bars.onRespec(respecSession) end
    return
  end
  local newName = FreeName(character, "Respec", "")
  if not newName then return end
  local newKey = Key(newName)
  character.profiles[newKey] = { name = newName, layout = Snapshot(spec) }
  MarkLoaded(character, spec, newKey)
  respecSession = {
    spec = spec,
    oldKey = oldKey,
    oldName = prevNameOverride or oldProfile.name,
    newKey = newKey,
    newName = newName,
    reason = reason or "respec",
  }
  if reason == "reset" then
    Say(('Server talent reset: "%s" saved safely. Now auto-updating new profile "%s" — load a saved profile or rename it when done.')
      :format(respecSession.oldName, newName))
  else
    Say(('Talents reset: "%s" saved safely. Now auto-updating new profile "%s" — load a saved profile or rename it when done.')
      :format(respecSession.oldName, newName))
  end
  Changed()
  if Bars.onRespec then Bars.onRespec(respecSession) end
end

local function OnTalentChange()
  ClearFailedPendingSpells()
  local spec = Bars.ActiveSpec()
  if not spec then return end
  local spent = TalentPoints(spec)
  local prevSpent = lastSpent[spec]
  local wiped = false
  if RespecArmedFor(spec) then
    local confirmed = (spent == nil)
      or (spent == 0 and (respecArmed.prevSpent == nil or respecArmed.prevSpent > 0))
      or (respecArmed.prevSpent ~= nil and spent < respecArmed.prevSpent)
    if confirmed then
      wiped = true
      HandleRespec(spec, "respec", respecArmed.prevName, respecArmed.prevKey)
    end
  elseif Settled() and not Unsettling() and spent == 0 and (lastSpent[spec] or 0) >= 5 then
    wiped = true
    HandleRespec(spec, "respec")
  end
  if spent ~= nil then lastSpent[spec] = spent end
  if wiped then
    talentRescanUntil = nil
    talentRescanPending[spec] = nil
    if NoteUnlearnedSavedSpells then NoteUnlearnedSavedSpells(spec) end
  elseif Settled() and not Unsettling() and not RespecArmedFor(spec) then
    if NoteUnlearnedSavedSpells then NoteUnlearnedSavedSpells(spec) end
    if spent == nil or spent > 0 or (prevSpent ~= nil and spent > prevSpent) then
      talentRescanUntil = GetTime() + RESCAN_WINDOW
      talentRescanPending[spec] = true
    end
  end
  SyncPendingSlots(spec)
  if HasPendingWork(spec) then SchedulePendingSync() end
  if respecSession and Bars.onRespecUpdate then Bars.onRespecUpdate() end
end

function Bars.RespecState()
  if not respecSession then return nil end
  local spent, unspent = TalentPoints(respecSession.spec)
  return respecSession, spent, unspent
end

function Bars.ClearRespec()
  respecSession = nil
  if Bars.onRespecUpdate then Bars.onRespecUpdate() end
end

function Bars.FinishRespecLoad(targetKey, forSpec)
  local scratchKey = respecSession and respecSession.newKey or nil
  local scratchSpec = respecSession and respecSession.spec or nil
  return Bars.Load(targetKey, forSpec, function(ok)
    if not ok then return end
    local loadedSpec = forSpec or Bars.ActiveSpec()
    local cleaned = CleanName(targetKey) or targetKey
    local targetLookup = type(cleaned) == "string" and Key(cleaned) or nil
    local character = Character(false)
    if character and scratchKey and scratchKey ~= targetLookup and scratchSpec == loadedSpec then
      character.profiles[scratchKey] = nil
      PurgeProfileRefs(character, scratchKey)
    end
    respecSession = nil
    Changed()
    local waiting = Bars.PendingSpells(loadedSpec)
    if #waiting > 0 then
      local shown = {}
      for index = 1, math.min(#waiting, PROBLEMS_SHOWN) do
        shown[index] = waiting[index].label
      end
      local profileName = Bars.ActiveName(loadedSpec) or tostring(targetKey)
      Say(('Loaded "%s": waiting on %d unlearned spell%s (%s%s) — they will be placed automatically once you learn them.')
        :format(profileName, #waiting, #waiting == 1 and "" or "s", table.concat(shown, ", "),
          #waiting > PROBLEMS_SHOWN and (", and " .. (#waiting - PROBLEMS_SHOWN) .. " more") or ""))
    end
    if Bars.onRespecUpdate then Bars.onRespecUpdate() end
  end)
end

function Bars.FinishRespecRename(newName)
  if not respecSession then
    return false, "there is no pending respec profile"
  end
  local targetSpec, scratchName = respecSession.spec, respecSession.newName
  if Bars.ActiveChanged(targetSpec) and not ReadBlocker() and CursorKind() == nil then
    Bars.UpdateActive(targetSpec, scratchName)
  end
  local ok, err = Bars.Rename(scratchName, newName)
  if ok then
    respecSession = nil
    if Bars.onRespecUpdate then Bars.onRespecUpdate() end
  end
  return ok, err
end

-- Reading for the menu and the fan ------------------------------------------------------------------------

-- This character's profiles: those saved in `spec`, then the others; each sorted by name.
-- Entries: { key, name, spec, at, active }.
function Bars.Profiles(spec)
  local character = Character(false)
  local own, other = {}, {}
  for key, profile in pairs(character and character.profiles or {}) do
    local layout = type(profile.layout) == "table" and profile.layout or {}
    local entry = { key = key, name = profile.name, spec = layout.spec, at = layout.at,
      active = character.active[spec] == key }
    if entry.spec == spec then
      own[#own + 1] = entry
    else
      other[#other + 1] = entry
    end
  end
  local function ByName(a, b) return a.key < b.key end
  table.sort(own, ByName)
  table.sort(other, ByName)
  return own, other
end

-- The profile loaded or saved last on `spec` (its display name), or nil.
function Bars.AutoUpdate(value)
  local spec = Bars.ActiveSpec()
  if not spec then return false end
  if value == nil then
    local char = Character(false)
    return AutoUpdateOn(char and char.specs[spec])
  end
  local char = Character(true)
  if not char then return false end
  local state = SpecState(char, spec)
  state.autoUpdate = value == true
  if not state.autoUpdate then
    CancelAutoWork()
  elseif Settled() and not ReadBlocker() and CursorKind() == nil then
      SyncAutoUpdate()
    elseif not Settled() then
      Unsettle(true)
    elseif C_Timer and type(C_Timer.After) == "function" then
      CancelSettleTimer()
      local token = settleToken
      C_Timer.After(SETTLE_SECONDS + 0.2, function()
        if token == settleToken then SyncAutoUpdate() end
      end)
    end
  Changed()
  return state.autoUpdate == true
end

function Bars.ActiveName(spec)
  local character = Character(false)
  local key = character and spec and character.active[spec]
  local profile = key and character.profiles[key]
  return profile and profile.name or nil
end

-- The name of the profile loaded on `spec` when you have changed the bars since it was loaded, saved or
-- updated there (whichever spec it was saved in), and how many slots; nil otherwise.
function Bars.Updatable(spec)
  local profile, _, count = Changes(Character(false), spec)
  if profile and count > 0 then
    return profile.name, count, 0
  end
end

function Bars.ActiveChanged(spec)
  local _, count = Bars.Updatable(spec)
  return (count or 0) > 0
end

-- The display name of a profile, or nil when there is none by that name.
function Bars.Exists(rawName)
  local profile = Find(Character(false), rawName)
  return profile and profile.name or nil
end

function Bars.HasUndo(spec)
  return UndoFor(spec) ~= nil
end

function Bars.List()
  local spec = Bars.ActiveSpec()
  local own, other = Bars.Profiles(spec)
  Say(("Bar profiles (you are in %s):"):format(spec and SpecName(spec) or "an unknown spec"))
  if #own + #other == 0 then
    Say("  none yet. Save one with " .. ((Helper.APP and Helper.APP.shortCmd) or "/rtw") .. " bars save Name, or in Settings > Bar profiles.")
    return
  end
  for _, entry in ipairs(own) do
    Say(("  %s%s, saved %s"):format(entry.name, entry.active and " (loaded)" or "", When(entry.at)))
  end
  for _, entry in ipairs(other) do
    Say(("  %s%s, saved %s in %s"):format(entry.name, entry.active and " (loaded)" or "", When(entry.at),
      SpecName(entry.spec)))
  end
end

-- /rtw bars ---------------------------------------------------------------------------------------------------

local function Command(rest, typed)
  typed = typed or rest or ""
  local word, argument = typed:match("^%s*(%S*)%s*(.-)%s*$")
  word = word:lower()
  local UI = Helper.BarUI
  if word == "on" or word == "off" then
    Helper.Toggle(settings, word, "Bar profiles")
    Changed()
  elseif not settings.enabled and word ~= "list" and word ~= "" and word ~= "chat" and word ~= "button" then
    Say("Bar profiles are off: " .. ((Helper.APP and Helper.APP.shortCmd) or "/rtw") .. " bars on, or the " .. ((Helper.APP and Helper.APP.title) or "ReadyToWork") .. " menu.")
  elseif word == "save" then
    if argument == "" and UI then
      UI.AskSaveNew()
    else
      Bars.SaveNew(argument)
    end
  elseif word == "update" then
    Bars.UpdateActive(nil, argument ~= "" and argument or nil)
  elseif word == "revert" then
    Say("There is no revert: an update keeps no earlier copy. To keep a version, save it as a new profile before you update.")
  elseif word == "load" then
    Bars.Load(argument)
  elseif word == "restore" then
    -- (1.18's command) the profile loaded last on this spec, again
    local spec = Bars.ActiveSpec()
    local name = Bars.ActiveName(spec)
    if name then
      Bars.Load(name)
    else
      Say("No profile is loaded on this spec yet: /rtw bars load Name.")
    end
  elseif word == "copy" then
    local old, new = argument:match("^(.-)%s*=%s*(.-)$")
    if old and new and new ~= "" then
      Bars.Copy(old, new)
    elseif argument ~= "" and UI and UI.AskCopy then
      UI.AskCopy(argument)
    else
      Say("/rtw bars copy Source name = New name")
    end
  elseif word == "rename" then
    local old, new = argument:match("^(.-)%s*=%s*(.-)$")
    if old and new and new ~= "" then
      Bars.Rename(old, new)
    elseif argument ~= "" and UI then
      UI.AskRename(argument)
    else
      Say("/rtw bars rename Old name = New name")
    end
  elseif word == "delete" then
    if UI then
      UI.AskDelete(argument)
    end
  elseif word == "undo" then
    Bars.Undo()
  elseif word == "button" then
    local what = argument:lower()
    if what == "reset" then
      if UI then UI.ResetButton() end
    else
      settings.button = what == "on" or (what ~= "off" and not settings.button)
      Say("The bar profile swap button is " .. (settings.button and "shown (Alt-drag to move it)." or "hidden."))
      Changed()
    end
  elseif word == "chat" then
    local what = argument:lower()
    settings.reportChat = what == "on" or (what ~= "off" and not settings.reportChat)
    Say(settings.reportChat and "Bar profile chat reports are on." or "Bar profile chat reports are off.")
  elseif word == "guard" then
    local what = argument:lower()
    settings.wipeGuard = what == "on" or (what ~= "off" and settings.wipeGuard == false)
    if not settings.wipeGuard then
      ClearWipeTracking(nil)
    end
    Say(settings.wipeGuard and "Bar wipe auto-restore is on." or "Bar wipe auto-restore is off.")
    Changed()
  else
    local cmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
    Bars.List()
    Say("  " .. cmd .. " bars save Name | load Name | update | copy Old = New | rename Old = New | delete Name | undo")
    Say("  " .. cmd .. " bars button on | off | reset | guard on | off | chat on | off | on | off")
  end
end

Helper.Feature(function()
  if Helper.FeatureStandsDown and Helper.FeatureStandsDown("barProfiles") then
    Helper.commands.bars = function()
      Helper.Print("BarVault is loaded, so ReadyToWork's built-in Bar profiles stands down. Use /bv or /barvault.")
    end
    return
  end
  T = Helper.BarTools
  settings = Helper.db.barProfiles
  if not T then
    return
  end
  Migrate()
  Unsettle(true)
  local initSpec = Bars.ActiveSpec()
  if initSpec then
    local sp = TalentPoints(initSpec)
    if sp ~= nil then lastSpent[initSpec] = sp end
  end
  Helper.On("PLAYER_LEAVING_WORLD", function()
    if WipeGuardOn() and not applying and not activeLoad and not wipeState.job
        and Settled() and not T.TemporaryBar() then
      local s = Bars.ActiveSpec()
      if s and (wipeState.preZone == nil or wipeState.preZone.spec ~= s)
          and not wipeState.pending[s] and not RespecArmedFor(s) then
        local slots = {}
        for slot = 1, T.SLOT_LIMIT do
          if SlotOccupied(slot) then
            slots[slot] = Bars.ReadSlot(slot)
          end
        end
        if next(slots) ~= nil then
          local character = Character(false)
          wipeState.preZone = {
            spec = s,
            key = character and character.active[s] or nil,
            slots = slots,
            spent = TalentPoints(s),
            at = GetTime(),
          }
        end
      end
    end
    wipeState.queuedLoad = nil
    CancelActiveLoad(false)
    CancelWipeTimer()
    CancelWipeJob()
    CancelAutoWork()
    if pendingTimer then
      pendingTimer:Cancel()
      pendingTimer = nil
    end
    Unsettle(false)
  end)
  Helper.On("PLAYER_ENTERING_WORLD", function(isInitialLogin, isReloadingUi)
    ClearFailedPendingSpells()
    ClearFailedWipeSlots()
    wipeState.zoneEdited = {}
    wipeState.combatAnnounced = {}
    local s = Bars.ActiveSpec()
    if wipeState.preZone and s and wipeState.preZone.spec ~= s then
      wipeState.preZone = nil
    end
    local isZoneTransfer = (isInitialLogin ~= true) and (isReloadingUi ~= true)
    local wantSync = (isInitialLogin == true) or (isReloadingUi == true)
      or (WipeGuardOn() and (wipeState.preZone ~= nil or ShouldScheduleSettleSync()))
      or pendingUpdate ~= nil or HasPendingWork()
    Unsettle(wantSync, isZoneTransfer and ZONE_SETTLE_SECONDS or SETTLE_SECONDS)
    if s then
      local sp = TalentPoints(s)
      if sp ~= nil then lastSpent[s] = sp end
    end
  end)
  Helper.On("ACTIVE_TALENT_GROUP_CHANGED", function()
    CancelAutoWork()
    wipeState.queuedLoad = nil
    ClearFailedWipeSlots()
    ClearWipeTracking(nil)
    if respecArmed and respecArmed.spec ~= Bars.ActiveSpec() then
      respecArmed = nil
    end
    talentRescanUntil = nil
    talentRescanPending = {}
    supersededCheckPending = {}
    ClearFailedPendingSpells()
    justLearned = {}
    Unsettle(true, SETTLE_SECONDS)
    local s = Bars.ActiveSpec()
    if s then
      local sp = TalentPoints(s)
      if sp ~= nil then lastSpent[s] = sp end
    end
    Changed()
    if Bars.onRespecUpdate then Bars.onRespecUpdate() end
  end)
  if type(hooksecurefunc) == "function" then
    if type(_G.ConfirmTalentWipe) == "function" then
      hooksecurefunc("ConfirmTalentWipe", ArmRespec)
    end
    if type(rawget(_G, "LearnPreviewTalents")) == "function" then
      hooksecurefunc("LearnPreviewTalents", function() ArmTalentRescan() end)
    end
    if type(C_Traits) == "table" and type(C_Traits.CommitConfig) == "function" then
      hooksecurefunc(C_Traits, "CommitConfig", function() ArmTalentRescan() end)
    end
    local classTalents = rawget(_G, "C_ClassTalents")
    if type(classTalents) == "table" and type(classTalents.CommitConfig) == "function" then
      hooksecurefunc(classTalents, "CommitConfig", function() ArmTalentRescan() end)
    end
  end
  Helper.On("CONFIRM_TALENT_WIPE", function()
    local s = Bars.ActiveSpec()
    if s then
      local sp = TalentPoints(s)
      if sp ~= nil then lastSpent[s] = sp end
    end
  end)
  Helper.On("TALENTS_INVOLUNTARILY_RESET", function(isPetTalents)
    if T.Secret(isPetTalents) or isPetTalents == true or isPetTalents == 1 then return end
    wipeState.queuedLoad = nil
    ClearWipeTracking(nil)
    CancelActiveLoad(false)
    local s = Bars.ActiveSpec()
    if s then HandleRespec(s, "reset") end
  end)
  Helper.On("PLAYER_TALENT_UPDATE", OnTalentChange)
  Helper.On("TRAIT_CONFIG_UPDATED", OnTalentChange)
  Helper.On("CHARACTER_POINTS_CHANGED", OnTalentChange)
  Helper.On("SPELLS_CHANGED", function()
    ClearFailedPendingSpells()
    ClearFailedWipeSlots()
    SchedulePendingSync()
  end)
  Helper.On("SKILL_LINES_CHANGED", function() SchedulePendingSync() end)
  Helper.On("LEARNED_SPELL_IN_SKILL_LINE", function(spellID, _, guildPerk)
    ClearFailedPendingSpells()
    if not T.Secret(guildPerk) and guildPerk ~= true and guildPerk ~= 1 then
      local spec = Bars.ActiveSpec()
      if spec and not Unsettling() and not RespecArmedFor(spec) then
        NoteJustLearned(spellID)
        talentRescanUntil = GetTime() + RESCAN_WINDOW
        talentRescanPending[spec] = true
      end
    end
    SchedulePendingSync()
  end)
  Helper.On("PLAYER_REGEN_ENABLED", function()
    local q = wipeState.queuedLoad
    if q and settings and settings.enabled and q.spec == Bars.ActiveSpec() and not T.Locked() then
      wipeState.queuedLoad = nil
      Bars.Load(q.key, q.spec, q.onComplete)
      SyncPendingSlots()
      return
    end
    SyncPendingSlots()
    if HasWipeWork() then
      RestoreWipedSlots(nil)
    end
  end)
  Helper.On("GET_ITEM_INFO_RECEIVED", function(_, success)
    if not T.Secret(success) and success ~= false and HasPendingWork() then
      SchedulePendingSync()
    end
  end)
  Helper.On("PLAYER_EQUIPMENT_CHANGED", function()
    for id in pairs(failedUnownedItems) do failedUnownedItems[id] = nil end
    if HasPendingWork() then
      SchedulePendingSync()
    end
  end)
  Helper.On("PLAYER_EQUIPMENT_CHANGED", ClearFailedWipeSlots)
  Helper.On("BAG_UPDATE_DELAYED", function()
    for id in pairs(failedUnownedItems) do failedUnownedItems[id] = nil end
    ClearFailedWipeSlots()
    if HasPendingWork() then
      SchedulePendingSync()
    end
  end)
  Helper.On("UPDATE_SHAPESHIFT_FORM", function()
    if not WipeGuardOn() or applying or YourEdit() or not Settled() then return end
    local spec = Bars.ActiveSpec()
    if not spec or RespecArmedFor(spec) then return end
    local character = Character(false)
    local key = character and character.active[spec]
    local state = character and character.specs[spec]
    if not (key and state and SameRecord(state.base, key)) then return end
    local emptied = wipeState.userEmptied[spec]
    local missing, firstPage, secondPage = 0, nil, nil
    for slot, entry in pairs(state.base.slots) do
      if entry ~= nil and not (emptied and emptied[slot]) and not SlotOccupied(slot) then
        missing = missing + 1
        local page = math.floor((slot - 1) / 12) + 1
        local samePage = (page == firstPage) or (page == secondPage)
        if missing == 1 then
          firstPage = page
        elseif missing == 2 then
          secondPage = page
        end
        if missing >= 3 or samePage then
          wipeState.fullScan[spec] = true
          if T.Locked() then
            RestoreWipedSlots(spec)
          else
            ScheduleWipeCheck(spec)
          end
          return
        end
      end
    end
  end)
  Helper.On("ACTIONBAR_SLOT_CHANGED", function(slot)
    -- while the bars are arriving, each change pushes the quiet time back (up to the limit)
    if Unsettling() then
      Unsettle()
    end
    SlotChanged(slot)
  end)
  Helper.On("CURSOR_CHANGED", function()
    local wasHolding = holding
    NoteCursor()
    if (wasHolding or waitingForEmptyCursor) and not CursorKind() then
      waitingForEmptyCursor = false
      SyncPendingSlots()
      if HasWipeWork() then
        RestoreWipedSlots(nil)
      end
      if pendingUpdate then
        if applying then CancelAutoWork() else scheduleAutoUpdate() end
      end
    end
  end)
  -- (the totem flyout's choice, see YourEdit; ReadyToWork's own loads and rank upgrades aren't yours). The game
  -- may report the slot change inside SetMultiCastSpell, before this hook runs, so the slot is counted here too.
  if type(hooksecurefunc) == "function" and type(SetMultiCastSpell) == "function" then
    hooksecurefunc("SetMultiCastSpell", function(slot)
      if not applying and not T.Ours() then
        editUntil = GetTime() + EDIT_GRACE
        SlotChanged(slot)
      end
    end)
  end
  for _, event in ipairs({"UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_STOP"}) do
    -- (your casts only: other units' cast events can carry a hidden unit)
    Helper.OnUnit(event, { "player" }, function()
      SyncPendingSlots()
      if HasWipeWork() then
        RestoreWipedSlots(nil)
      end
      if pendingUpdate then
        if applying then CancelAutoWork() else scheduleAutoUpdate() end
      end
    end)
  end
  Helper.commands.bars = Command
  Helper.help[#Helper.help + 1] = ((Helper.APP and Helper.APP.shortCmd) or "/rtw") .. " bars [save | load | update | rename | delete | undo | list] Name - named action bar profiles"
end)
