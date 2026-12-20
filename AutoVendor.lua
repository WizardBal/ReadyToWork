-- Vendors: when a vendor opens, repair (if it can), then sell grey items through the merchant's bulk action
-- and the white or green items you chose one stack at a time. Hold Shift while opening the vendor to skip both once.
-- The vendor window gets a Sell items button (hover it to see what will be sold), a drop target for
-- choosing white or green items, and a Buy back button that takes back what ReadyToWork sold this visit.
--
-- Every gold figure comes from the game: a sale counts once the items have left your bags (and, one stack at
-- a time, once the vendor's buyback list shows them), a repair once the game's repair cost has dropped, a
-- buyback once its row has left the buyback list.

local ADDON, Helper = ...

local Vendor = {}
Helper.Vendor = Vendor

local TICK = 0.2
local PER_TICK = 6
local START_DELAY = 0.1
local SETTLE = 3
local MAX_SECONDS = 90
local CLICK_MAX = 40
local LOG_SIZE = 30
local CONFIRM_DELAY = 1        -- seconds before a repair or buyback is checked once more
local PREVIEW_LINES = 12

local open = false
local generation, startup = 0, 0
local session, vendorBar, button, buybackButton, dropButton
local bulkBlocked = false
local itemInfoRetries = 0
local addedThisVisit = {}
local uncertainStacks, uncertainLinks = {}, {}
local lastSale              -- what ReadyToWork sold at this vendor visit: { visit, rows = { [key] = row }, order }
local repairCheck, repairBlocked
local buybackCheck

-- A remembered item is kept by its plain name (an item link can change format between game versions).
local function PlainName(label)
  if type(label) ~= "string" then return label end
  return label:match("|h%[(.-)%]|h") or label
end
Vendor.PlainName = PlainName

-- A remembered item for display: its item link when the game has the item loaded, else its saved name.
function Vendor.Label(id)
  local name = Helper.db.vendor.included[id]
  local getInfo = C_Item and C_Item.GetItemInfo
  if getInfo then
    local ok, _, link = pcall(getInfo, id)
    if ok and type(link) == "string" and not (issecretvalue and issecretvalue(link)) then return link end
  end
  return type(name) == "string" and name or ("Item #" .. id)
end

-- Daily summary counters so Status & Home cards stay accurate without keeping a log UI.
local function TodayBucket(settings)
  local day = type(date) == "function" and date("%Y-%m-%d") or "today"
  if type(settings.today) ~= "table" or settings.today.day ~= day then
    settings.today = { day = day, items = 0, copper = 0, repaired = 0 }
  end
  return settings.today
end

function Vendor.TodayTotals(settings)
  if type(settings) ~= "table" then return 0, 0, 0 end
  local today = type(date) == "function" and date("%Y-%m-%d") or "today"
  if type(settings.today) == "table" and settings.today.day == today then
    return settings.today.items or 0, settings.today.copper or 0, settings.today.repaired or 0
  end
  local items, copper, repaired = 0, 0, 0
  for _, entry in ipairs(settings.log or {}) do
    if type(entry) == "table" and entry.t and type(date) == "function" and date("%Y-%m-%d", entry.t) == today then
      if entry.items then items, copper = items + entry.items, copper + (entry.copper or 0) end
      if entry.repair then repaired = repaired + entry.repair end
    end
  end
  return items, copper, repaired
end

-- History entries are plain data, formatted when shown: { t = time, items, copper, manual, note }, or
-- { t, note } for a line about something else.
local function Log(entry)
  local settings = Helper.db and Helper.db.vendor
  if not settings or settings.recordLog==false then return end
  if type(settings.log) ~= "table" then
    settings.log = {}
  end
  if type(entry) ~= "table" then entry = { note = tostring(entry) } end
  entry.t = type(time) == "function" and time() or nil
  settings.log[#settings.log + 1] = entry
  while #settings.log > LOG_SIZE do
    table.remove(settings.log, 1)
  end
end

-- One history entry as a line of text.
function Vendor.LogLine(entry)
  if type(entry) ~= "table" then
    return tostring(entry)
  end
  local stamp = entry.t and type(date) == "function" and date("%m-%d %H:%M:%S", entry.t) or ""
  if entry.repair then
    return ("%s Repaired  ·  %s%s"):format(stamp, Helper.Money(entry.repair), entry.guild and "  ·  guild funds" or "")
  end
  if entry.boughtBack then
    return ("%s Bought back  ·  %d item%s  ·  %s"):format(stamp, entry.boughtBack, entry.boughtBack == 1 and "" or "s",
      Helper.Money(entry.copper or 0))
  end
  if entry.items then
    local text = ("%s sale  ·  %d item%s  ·  %s"):format(entry.manual and "Manual" or "Automatic",
      entry.items, entry.items == 1 and "" or "s", Helper.Money(entry.copper or 0))
    if entry.note then text = text .. "  ·  " .. entry.note end
    return stamp .. " " .. text
  end
  return stamp .. " " .. tostring(entry.note or "")
end

-- A pending item price is requested by SellPrice and may resolve before
-- the merchant batch runs again.
local COMMON = Enum and Enum.ItemQuality and Enum.ItemQuality.Common or 1
local UNCOMMON = Enum and Enum.ItemQuality and Enum.ItemQuality.Uncommon or 2

local function saleableChoice(info, bag, slot)
  if not info or (info.quality ~= COMMON and info.quality ~= UNCOMMON) or info.hasNoValue or not info.itemID then return false end
  local quest = C_Container.GetContainerItemQuestInfo and C_Container.GetContainerItemQuestInfo(bag, slot)
  return type(quest) == "table" and quest.isQuestItem == false and quest.questID == nil
end

local function eligible(info, bag, slot)
  if not info or info.hasNoValue or info.isLocked then return false end
  if info.quality == Helper.POOR then return true end
  return info.itemID and Helper.db.vendor.included[info.itemID] and saleableChoice(info, bag, slot)
end

-- White or green items you could choose: those in your bags (as links) and those already chosen.
function Vendor.WhiteItems()
  local choices={}
  for id in pairs(Helper.db.vendor.included) do choices[id]=Vendor.Label(id) end
  for _,bag in ipairs(Helper.Bags()) do
    for slot=1,C_Container.GetContainerNumSlots(bag) or 0 do
      local info=C_Container.GetContainerItemInfo(bag,slot)
      if saleableChoice(info, bag, slot) and info.hyperlink then choices[info.itemID] = info.hyperlink end
    end
  end
  return choices
end
Vendor.SaleableItems = Vendor.WhiteItems
function Vendor.SetIncluded(id, label)
  local included = Helper.db.vendor.included
  if label and not included[id] and open then addedThisVisit[id] = true end
  included[id] = label and (PlainName(label) or ("Item #" .. id)) or nil
  Vendor.UpdateButton()
  if Vendor.RefreshItemsManager then Vendor.RefreshItemsManager() end
  if Helper.RefreshSettings then Helper.RefreshSettings("Vendors") end
end

function Vendor.HoldRestoredItems(previous)
  if open then
    for id in pairs(Helper.db.vendor.included) do if not previous[id] then addedThisVisit[id]=true end end
  end
end
function Vendor.DropBagItem()
  local id, _, bag, slot = Helper.CursorBagItem()
  if not id then return false end
  -- A full stack can leave its slot empty while held. Return it first, then
  -- check the original slot before remembering its ID.
  ClearCursor()
  local waitedForPrice = false
  local function confirm(retried)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if not info or info.itemID ~= id then
      if not retried then C_Timer.After(0, function() confirm(true) end)
      else Helper.Print("The item could not be verified in its original bag slot.") end
      return
    end
    local okChoice = saleableChoice(info, bag, slot) and info.hyperlink
    local price = okChoice and Helper.SellPrice(info.hyperlink)
    if okChoice and price == nil and not waitedForPrice and Item and Item.CreateFromItemID then
      waitedForPrice = true
      Item:CreateFromItemID(id):ContinueOnItemLoad(function() confirm(true) end)
      return
    end
    if not okChoice or (price or 0) <= 0 then
      Helper.Print("Choose a white or green item with a vendor price that is clear of quest requirements.")
      return
    end
    local included = Helper.db.vendor.included
    if included[id] then
      if not (open and Vendor.SellItemNow(id)) then
        Helper.Print(info.hyperlink .. " is already on your vendor list.")
      end
    else
      local function add()
        Vendor.SetIncluded(id,info.hyperlink)
        Helper.Print(info.hyperlink .. " added to your vendor list.")
      end
      if Helper.ApplyEditorAction then Helper.ApplyEditorAction("vendor","Add vendor item",add) else add() end
      if open then Vendor.SellItemNow(id) end
    end
  end
  confirm(false)
  return true
end

function Vendor.ToggleBagSlot(bag, slot)
  if type(bag) ~= "number" or type(slot) ~= "number" then return false end
  if not (C_Container and C_Container.GetContainerItemInfo) then return false end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  local id = info and not (issecretvalue and issecretvalue(info.itemID)) and info.itemID or nil
  if type(id) ~= "number" or id <= 0 then return false end
  local included = Helper.db and Helper.db.vendor and Helper.db.vendor.included
  if included and included[id] then
    local function remove()
      Vendor.SetIncluded(id, nil)
    end
    if Helper.Store and type(Helper.Store.Edit) == "function" then
      Helper.Store.Edit("vendor", "Remove vendor item", remove)
    elseif Helper.ApplyEditorAction then
      Helper.ApplyEditorAction("vendor", "Remove vendor item", remove)
    else
      remove()
    end
    return true
  end
  local waited = false
  local function confirmAdd()
    local cur = C_Container.GetContainerItemInfo(bag, slot)
    if not cur or cur.itemID ~= id then return false end
    local okChoice = saleableChoice(cur, bag, slot) and cur.hyperlink
    local price = okChoice and Helper.SellPrice(cur.hyperlink)
    if okChoice and price == nil and not waited and Item and Item.CreateFromItemID then
      waited = true
      Item:CreateFromItemID(id):ContinueOnItemLoad(function() confirmAdd() end)
      return true
    end
    if not okChoice or (price or 0) <= 0 then
      Helper.Print("Choose a white or green item with a vendor price that is clear of quest requirements.")
      return false
    end
    local function add()
      Vendor.SetIncluded(id, cur.hyperlink)
      Helper.Print(cur.hyperlink .. " added to your vendor list.")
    end
    if Helper.Store and type(Helper.Store.Edit) == "function" then
      Helper.Store.Edit("vendor", "Add vendor item", add)
    elseif Helper.ApplyEditorAction then
      Helper.ApplyEditorAction("vendor", "Add vendor item", add)
    else
      add()
    end
    if open then Vendor.SellItemNow(id) end
    return true
  end
  return confirmAdd()
end

-- Alt-clicking a bag item while at an open vendor adds it (if not yet remembered) and sells it right away.
function Vendor.AltClickAtVendor(bag, slot)
  if type(bag) ~= "number" or type(slot) ~= "number" then return false end
  if not (C_Container and C_Container.GetContainerItemInfo) then return false end
  local info = C_Container.GetContainerItemInfo(bag, slot)
  local id = info and not (issecretvalue and issecretvalue(info.itemID)) and info.itemID or nil
  if type(id) ~= "number" or id <= 0 then return false end
  local waited = false
  local function confirmAndSell()
    local cur = C_Container.GetContainerItemInfo(bag, slot)
    if not cur or cur.itemID ~= id then return false end
    local okChoice = saleableChoice(cur, bag, slot) and cur.hyperlink
    local price = okChoice and Helper.SellPrice(cur.hyperlink)
    if okChoice and price == nil and not waited and Item and Item.CreateFromItemID then
      waited = true
      Item:CreateFromItemID(id):ContinueOnItemLoad(function() confirmAndSell() end)
      return true
    end
    if not okChoice or (price or 0) <= 0 then
      Helper.Print("Choose a white or green item with a vendor price that is clear of quest requirements.")
      return false
    end
    local included = Helper.db and Helper.db.vendor and Helper.db.vendor.included
    if not (included and included[id]) then
      local function add()
        Vendor.SetIncluded(id, cur.hyperlink)
        Helper.Print(cur.hyperlink .. " added to your vendor list.")
      end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("vendor", "Add vendor item", add)
      elseif Helper.ApplyEditorAction then
        Helper.ApplyEditorAction("vendor", "Add vendor item", add)
      else
        add()
      end
      if open then Vendor.SellItemNow(id) end
    else
      if not (open and Vendor.SellItemNow(id)) then
        Helper.Print(cur.hyperlink .. " is already on your vendor list.")
      end
    end
    return true
  end
  return confirmAndSell()
end

local function IsJunkExcludedBag(bag)
  if bag == 0 then
    if C_Container and type(C_Container.GetBackpackSellJunkDisabled) == "function" then
      local ok, disabled = pcall(C_Container.GetBackpackSellJunkDisabled)
      if ok and not (issecretvalue and issecretvalue(disabled)) and disabled == true then return true end
    end
    return false
  end
  if C_Container and type(C_Container.GetBagSlotFlag) == "function" then
    local flag = (Enum and Enum.BagSlotFlags and Enum.BagSlotFlags.ExcludeJunkSell) or 64
    local ok, set = pcall(C_Container.GetBagSlotFlag, bag, flag)
    if ok and not (issecretvalue and issecretvalue(set)) and set == true then return true end
  end
  return false
end

function Vendor.FindJunk(skipNew)
  local junk, loading = {}, false
  for _, bag in ipairs(Helper.Bags()) do
    local skipGreys = IsJunkExcludedBag(bag)
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if eligible(info, bag, slot)
          and not (skipGreys and info.quality == Helper.POOR)
          and not (skipNew and addedThisVisit[info.itemID]) then
        local key = Helper.ItemLinkKey(info.hyperlink)
        if key then
          local price = Helper.SellPrice(info.hyperlink)
          if price and price > 0 then
            junk[#junk + 1] = {
              bag = bag, slot = slot, itemID = info.itemID, count = info.stackCount, link = info.hyperlink,
              price = price, key = key, grey = info.quality == Helper.POOR, guid = Helper.BagItemGUID(bag, slot),
            }
          elseif price == nil then
            loading = true
          end
        end
      end
    end
  end
  return junk, loading
end

-- What a sale would sell now, one row per item, most valuable first: { key, link, count, value, grey }, the total
-- value, the number of items, and whether some prices are still loading.
function Vendor.Preview()
  local junk, loading = Vendor.FindJunk()
  local rows, byKey, total, count = {}, {}, 0, 0
  for _, item in ipairs(junk) do
    local row = byKey[item.key]
    if not row then
      row = { key = item.key, itemID = item.itemID, link = item.link, count = 0, value = 0, grey = item.grey }
      byKey[item.key], rows[#rows + 1] = row, row
    end
    row.count, row.value = row.count + item.count, row.value + item.count * item.price
    total, count = total + item.count * item.price, count + item.count
  end
  table.sort(rows, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.key < b.key
  end)
  return rows, total, count, loading
end

-- Remembers what ReadyToWork sold at this visit, for Buy back.
local function NoteSold(key, link, count, price)
  if not key or count <= 0 then return end
  if not lastSale or lastSale.visit ~= generation then lastSale = { visit = generation, rows = {}, order = {} } end
  local row = lastSale.rows[key]
  if not row then
    row = { key = key, link = link, count = 0, price = price }
    lastSale.rows[key] = row
    lastSale.order[#lastSale.order + 1] = key
  end
  row.count = row.count + count
end

-- Buyback is small, and looking for a new matching row avoids depending on
-- whether this client appends or prepends it.
local function BuybackCounts(item)
  local counts = {}
  for index = 1, GetNumBuybackItems() do
    if Helper.ItemLinkKey(GetBuybackItemLink(index)) == item.key then
      local _, _, cost, quantity = GetBuybackItemInfo(index)
      if type(quantity) == "number" and quantity > 0 and cost == quantity * item.price then
        counts[quantity] = (counts[quantity] or 0) + 1
      end
    end
  end
  return counts
end

-- Repairs ---------------------------------------------------------------------------------------------------

-- Who pays for a repair of `cost`: "guild" (when chosen and the guild bank lets you withdraw enough), "self",
-- or nil when neither can.
local function RepairFunds(cost)
  local settings = Helper.db.vendor
  if settings.repairGuild and type(CanGuildBankRepair) == "function" and CanGuildBankRepair() then
    local amount = type(GetGuildBankWithdrawMoney) == "function" and GetGuildBankWithdrawMoney() or 0
    local bank = type(GetGuildBankMoney) == "function" and GetGuildBankMoney() or 0
    -- (-1: a guild leader, who may take the whole bank)
    if amount == -1 then amount = bank else amount = math.min(amount or 0, bank or 0) end
    if amount >= cost then return "guild" end
  end
  if GetMoney() >= cost then return "self" end
end

-- What still needs repairing here: the game's cost, or 0. nil when this vendor can't repair.
local function RepairCost()
  if type(CanMerchantRepair) ~= "function" or type(GetRepairAllCost) ~= "function" or not CanMerchantRepair() then return nil end
  local cost, canRepair = GetRepairAllCost()
  return canRepair and type(cost) == "number" and cost or 0
end

-- A repair counts once the game's repair cost has dropped: the drop is what was paid.
local function ConfirmRepair(final)
  local check = repairCheck
  if not check or check.visit ~= generation then return end
  local left = RepairCost() or check.cost
  if left >= check.cost then
    if final then
      repairCheck = nil
      Log({ note = "repair not confirmed" })
      Helper.Print("The repair couldn't be confirmed: check your gear's durability.")
    end
    return
  end
  repairCheck = nil
  local settings = Helper.db.vendor
  local spent = check.cost - left
  local bucket = TodayBucket(settings)
  bucket.repaired = (bucket.repaired or 0) + spent
  if check.guild then
    settings.repairGuildSpent = (settings.repairGuildSpent or 0) + spent
  else
    settings.repairSpent = (settings.repairSpent or 0) + spent
  end
  Log({ repair = spent, guild = check.guild or nil })
  if settings.reportChat ~= false and settings.reportRepairs ~= false and not (Helper.ChatMuted and Helper.ChatMuted()) then
    local first = not settings.repairedOnce
    settings.repairedOnce = true
    Helper.Print(("Repaired %s for %s%s.%s"):format(left > 0 and "some items" or "all items", Helper.Money(spent),
      check.guild and " from guild funds" or "", first and " (/rtw vendor repair off stops automatic repairs.)" or ""))
  end
  if Helper.RefreshSettings then Helper.RefreshSettings("Vendors") end
end

-- Repairs everything at the open vendor. `byClick`: asked for, so every outcome is said.
function Vendor.Repair(byClick)
  if not open then
    if byClick then Helper.Print("Open a vendor first.") end
    return false
  end
  local cost = RepairCost()
  if not cost then
    if byClick then Helper.Print("This vendor can't repair.") end
    return false
  end
  if cost <= 0 then
    if byClick then Helper.Print("Nothing needs repairing.") end
    return false
  end
  if repairBlocked and not byClick then return false end
  local funds = RepairFunds(cost)
  if not funds then
    if byClick or (Helper.db.vendor.reportChat ~= false and not (Helper.ChatMuted and Helper.ChatMuted())) then
      Helper.Print(("Repairs cost %s, more than you have, so nothing was repaired."):format(Helper.Money(cost)))
    end
    return false
  end
  repairCheck = { cost = cost, guild = funds == "guild", visit = generation }
  local ok = pcall(RepairAllItems, funds == "guild" or nil)
  if not ok then
    repairCheck = nil
    Helper.Print("The game didn't let ReadyToWork repair. Use the vendor's repair button.")
    return false
  end
  ConfirmRepair(false)
  local check = repairCheck
  if check then C_Timer.After(CONFIRM_DELAY, function() if repairCheck == check then ConfirmRepair(true) end end) end
  return true
end

-- Buying back -----------------------------------------------------------------------------------------------

-- The buyback rows that hold what ReadyToWork sold at this visit: { index, key, link, quantity, cost }.
function Vendor.BuybackRows()
  local rows = {}
  if not open or not lastSale or lastSale.visit ~= generation or type(GetNumBuybackItems) ~= "function" then return rows end
  local remaining = {}
  for key, row in pairs(lastSale.rows) do remaining[key] = row.count end
  for index = GetNumBuybackItems(), 1, -1 do
    local link = GetBuybackItemLink(index)
    local key = Helper.ItemLinkKey(link)
    local _, _, cost, quantity = GetBuybackItemInfo(index)
    local want = key and remaining[key]
    if want and type(quantity) == "number" and quantity > 0 and quantity <= want and type(cost) == "number" then
      remaining[key] = want - quantity
      rows[#rows + 1] = { index = index, key = key, link = link, quantity = quantity, cost = cost }
    end
  end
  return rows
end

local function BuybackSignature(index)
  local _, _, cost, quantity = GetBuybackItemInfo(index)
  return (Helper.ItemLinkKey(GetBuybackItemLink(index)) or "?") .. "|" .. tostring(quantity) .. "|" .. tostring(cost)
end

-- A buyback counts once its row has left the vendor's buyback list.
local function ConfirmBuyback()
  local check = buybackCheck
  if not check then return end
  buybackCheck = nil
  if not open or check.visit ~= generation then return end
  local still = {}
  for index = 1, GetNumBuybackItems() do
    local signature = BuybackSignature(index)
    still[signature] = (still[signature] or 0) + 1
  end
  local gone = {}
  for sig, beforeCount in pairs(check.before or {}) do
    local diff = beforeCount - (still[sig] or 0)
    if diff > 0 then gone[sig] = diff end
  end
  local items, copper = 0, 0
  for _, row in ipairs(check.rows) do
    local signature = row.key .. "|" .. tostring(row.quantity) .. "|" .. tostring(row.cost)
    if (gone[signature] or 0) > 0 then
      gone[signature] = gone[signature] - 1
      items, copper = items + row.quantity, copper + row.cost
      local sold = lastSale and lastSale.rows[row.key]
      if sold then sold.count = math.max(0, sold.count - row.quantity) end
    end
  end
  local settings = Helper.db.vendor
  if items > 0 then
    settings.lifetime = math.max(0, (settings.lifetime or 0) - copper)
    local bucket = TodayBucket(settings)
    bucket.items = math.max(0, (bucket.items or 0) - items)
    bucket.copper = math.max(0, (bucket.copper or 0) - copper)
    Log({ boughtBack = items, copper = copper })
    Helper.Print(("Bought back %d item%s for %s."):format(items, items == 1 and "" or "s", Helper.Money(copper)))
  else
    Helper.Print("The game didn't give anything back. The vendor's Buyback tab still has it.")
  end
  Vendor.UpdateButton()
  if Helper.RefreshSettings then Helper.RefreshSettings("Vendors") end
end

-- Buys back everything ReadyToWork sold at this visit (only rows that match what it sold).
function Vendor.BuyBack()
  if not open then Helper.Print("Open a vendor first."); return false end
  if session then Helper.Print("Wait for the sale to finish."); return false end
  if buybackCheck then return false end
  local rows = Vendor.BuybackRows()
  if #rows == 0 then Helper.Print("Nothing ReadyToWork sold at this visit is on the buyback list."); return false end
  if Helper.FreeSlots and Helper.FreeSlots() == 0 then
    Helper.Print("Free at least one bag slot before buying back items.")
    return false
  end
  local total = 0
  for _, row in ipairs(rows) do total = total + row.cost end
  if GetMoney() < total then
    Helper.Print(("Buying it all back costs %s, more than you have."):format(Helper.Money(total)))
    return false
  end
  local before = {}
  for index = 1, GetNumBuybackItems() do
    local signature = BuybackSignature(index)
    before[signature] = (before[signature] or 0) + 1
  end
  buybackCheck = { visit = generation, rows = rows, before = before }
  -- (from the highest index down, so each buyback leaves the lower indexes where they were)
  for _, row in ipairs(rows) do
    if not pcall(BuybackItem, row.index) then break end
  end
  C_Timer.After(CONFIRM_DELAY, ConfirmBuyback)
  return true
end

local function LayoutButtons()
  if not vendorBar then return end
  local showSell = button and button:IsShown()
  local showBuyback = buybackButton and buybackButton:IsShown()
  local anchor = vendorBar
  local anchorPoint = "LEFT"
  if showSell then
    button:ClearAllPoints()
    button:SetSize(showBuyback and 98 or 116, 26)
    button:SetPoint("LEFT", anchor, anchorPoint, 6, 0)
    anchor, anchorPoint = button, "RIGHT"
  end
  if showBuyback then
    buybackButton:ClearAllPoints()
    buybackButton:SetSize(showSell and 94 or 112, 26)
    buybackButton:SetPoint("LEFT", anchor, anchorPoint, 6, 0)
    anchor, anchorPoint = buybackButton, "RIGHT"
  end
  if dropButton then
    dropButton:ClearAllPoints()
    dropButton:SetHeight(26)
    dropButton:SetPoint("LEFT", anchor, anchorPoint, 6, 0)
    dropButton:SetPoint("RIGHT", vendorBar, "RIGHT", -6, 0)
    if showSell and showBuyback then
      dropButton:SetText("+ Auto-vendor")
    elseif showSell or showBuyback then
      dropButton:SetText("Drop to auto-vendor")
    else
      dropButton:SetText("Drop white/green item to auto-vendor")
    end
  end
end

-- The vendor window's own buttons. Sell items shows whenever a vendor is open, there are items to sell and
-- nothing is selling them: after Shift, with the feature off, or when the game refused. Buy back shows after
-- ReadyToWork sold something at this visit that is still on the buyback list.
function Vendor.UpdateButton()
  if not button then
    return
  end
  local count = open and not session and #Vendor.FindJunk() or 0
  if count > 0 then
    button:SetText(("Sell items (%d)"):format(count))
    button:Show()
  else
    button:Hide()
  end
  if buybackButton then
    local rows = open and not session and Vendor.BuybackRows() or {}
    buybackButton:SetShown(#rows > 0)
  end
  LayoutButtons()
end

-- The Sell items tooltip: what a click would sell, most valuable first.
local function ShowPreview(owner)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:SetText("Sell items")
  local rows, total, count, loading = Vendor.Preview()
  for index, row in ipairs(rows) do
    if index > PREVIEW_LINES then
      GameTooltip:AddLine(("and %d more"):format(#rows - PREVIEW_LINES), .8, .8, .8)
      break
    end
    GameTooltip:AddDoubleLine(("%s x%d"):format(row.link or row.key, row.count), Helper.Money(row.value), 1, 1, 1, 1, 1, 1)
  end
  if count > 0 then
    GameTooltip:AddDoubleLine(("%d item%s"):format(count, count == 1 and "" or "s"), Helper.Money(total), .5, .9, .6, .5, .9, .6)
  end
  if loading then GameTooltip:AddLine("Some prices are still loading.", .8, .8, .8) end
  GameTooltip:AddLine("Paid gray items, and white or green items you chose. Hold Shift while opening a vendor to skip the automatic sale.", .6, .6, .6, true)
  GameTooltip:Show()
end
Vendor.ShowPreview = ShowPreview

local function MakeMerchantButton(name, text, style)
  local W = Helper.Widgets
  if W then
    local b = CreateFrame("Button", name, vendorBar)
    b.bg, b.border = W.Surface(b, "md", W.colors.surface, W.colors.border)
    W.Highlight(b, "md")
    b.label = W.Font(b, "small")
    b.label:SetPoint("CENTER")
    b.label:SetJustifyH("CENTER")
    b.label:SetText(text)
    W.Style(b, style)
    b.SetText = function(self, label) self.label:SetText(label) end
    b.GetText = function(self) return self.label:GetText() end
    return b
  end
  local b = CreateFrame("Button", name, vendorBar, "UIPanelButtonTemplate")
  b:SetText(text)
  return b
end

local function BuildButton()
  if button or not MerchantFrame then
    return
  end
  local W = Helper.Widgets
  vendorBar = CreateFrame("Frame", "ReadyToWorkVendorBar", MerchantFrame)
  vendorBar:SetPoint("TOPLEFT", MerchantFrame, "BOTTOMLEFT", 2, -36)
  vendorBar:SetPoint("TOPRIGHT", MerchantFrame, "BOTTOMRIGHT", -2, -36)
  vendorBar:SetHeight(36)
  if W then
    W.Shadow(vendorBar, 12, .45)
    W.Surface(vendorBar, "md", W.colors.window, W.colors.borderStrong, "BACKGROUND", -2)
  end

  button = MakeMerchantButton("ReadyToWorkSellGreysButton", "Sell items", "primary")
  button:SetScript("OnClick", function()
    Vendor.SellNow()
  end)
  button:SetScript("OnEnter", ShowPreview)
  button:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  button:Hide()

  buybackButton = MakeMerchantButton("ReadyToWorkBuybackButton", "Buy back sale", nil)
  buybackButton:SetScript("OnClick", function() Vendor.BuyBack() end)
  buybackButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Buy back sale")
    local total = 0
    for _, row in ipairs(Vendor.BuybackRows()) do
      GameTooltip:AddDoubleLine(("%s x%d"):format(row.link or row.key, row.quantity), Helper.Money(row.cost), 1, 1, 1, 1, 1, 1)
      total = total + row.cost
    end
    GameTooltip:AddDoubleLine("Costs", Helper.Money(total), .5, .9, .6, .5, .9, .6)
    GameTooltip:AddLine("Buys back what ReadyToWork sold at this visit, for what the vendor paid.", .6, .6, .6, true)
    GameTooltip:Show()
  end)
  buybackButton:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  buybackButton:Hide()

  dropButton = MakeMerchantButton("ReadyToWorkVendorDrop", "Drop white/green item to auto-vendor", nil)
  if W then
    W.SetColor(dropButton.bg, unpack(W.colors.input))
    W.SetColor(dropButton.border, unpack(W.colors.accentBorder))
    dropButton.label:SetTextColor(unpack(W.colors.text))
    dropButton.icon = W.Icon(dropButton, "Interface\\Icons\\INV_Misc_Bag_10", 16)
    dropButton.icon:SetPoint("LEFT", 8, 0)
    dropButton.label:ClearAllPoints()
    dropButton.label:SetPoint("LEFT", 28, 0)
    dropButton.label:SetPoint("RIGHT", -8, 0)
    if dropButton.label.SetWordWrap then dropButton.label:SetWordWrap(false) end
  end
  if dropButton.RegisterForClicks then dropButton:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  dropButton:SetScript("OnReceiveDrag", Vendor.DropBagItem)
  dropButton:SetScript("OnClick", function(_, mouseButton)
    if mouseButton == "RightButton" then
      if Vendor.OpenItemsManager then Vendor.OpenItemsManager() end
    elseif GetCursorInfo() == "item" then
      Vendor.DropBagItem()
    end
  end)
  dropButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText("Add to auto-vendor")
    GameTooltip:AddLine("Drop or Alt-click a white or green item from your bags to remember it and sell it now.", 1, 1, 1, true)
    GameTooltip:AddLine("Right-click to open the searchable Auto-vendor Items Manager.", .7, .85, 1, true)
    GameTooltip:Show()
  end)
  dropButton:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)

  LayoutButtons()
end

local function Reconcile()
  local attempt = session and session.pending
  if not attempt or attempt.issuing or not open or attempt.generation ~= generation then return end
  local item = attempt.item
  local remaining, sameStack = Helper.CountBagItem(item.itemID, item.guid)
  local removed = attempt.bagCount - remaining
  if removed <= 0 or removed > item.count or (item.guid and item.count - sameStack ~= removed) then return end
  if not item.guid then
    local slot = C_Container.GetContainerItemInfo(item.bag, item.slot)
    local atSlot = slot and Helper.ItemLinkKey(slot.hyperlink) == item.key and slot.stackCount or 0
    if atSlot ~= item.count - removed then return end
  end
  local after = BuybackCounts(item)
  if (after[removed] or 0) <= (attempt.buyback[removed] or 0) and
      not (attempt.full and GetMoney()-attempt.money == removed*item.price) then return end
  session.items = session.items + removed
  session.value = session.value + item.price * removed
  session.pending = nil
  NoteSold(item.key, item.link, removed, item.price)
end

local function bagCounts()
  local counts = {}
  for _, bag in ipairs(Helper.Bags()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID then counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1) end
    end
  end
  return counts
end

local function bulkProgress()
  local batch = session and session.bulk
  if not batch then return end
  local removed, value = 0, 0
  local counts = bagCounts()
  for id,item in pairs(batch.items) do
    local count = math.min(item.count, math.max(0, item.before - (counts[id] or 0)))
    removed, value = removed+count, value+count*item.price
    if count > (item.noted or 0) then
      NoteSold(item.key, item.link, count - (item.noted or 0), item.price)
      item.noted = count
    end
  end
  -- (the greys leaving your bags while the vendor is open is the sale: comparing money too broke as soon as
  -- you bought or repaired in the same seconds, and automatic selling then stopped for the session)
  if value > batch.credited then
    session.value = session.value + value-batch.credited
    session.items = session.items + removed-batch.counted
    batch.credited,batch.counted=value,removed
  end
  if removed == batch.total and batch.counted == removed then session.bulk=nil end
end
local function nativeSale(junk, fromTicker)
  if bulkBlocked or not (C_MerchantFrame and C_MerchantFrame.SellAllJunkItems and C_MerchantFrame.IsSellAllJunkEnabled
      and C_MerchantFrame.IsSellAllJunkEnabled()) or GetCursorInfo() then return false end
  local batch={items={},money=GetMoney(),at=GetTime(),total=0,credited=0,counted=0,fromTicker=fromTicker or false}
  local counts = bagCounts()
  for _,item in ipairs(junk) do
    if item.grey then
      local row=batch.items[item.itemID] or {before=counts[item.itemID] or 0,price=item.price,count=0,key=item.key,link=item.link}
      row.count=row.count+item.count
      batch.items[item.itemID]=row
      batch.total=batch.total+item.count
    end
  end
  if batch.total==0 then return false end
  session.bulk=batch
  local ok=pcall(C_MerchantFrame.SellAllJunkItems)
  if not ok then
    batch.blocked = true
    bulkBlocked = true
  end
  return true
end
local function Finish(reason)
  local done = session
  if not done then return end
  bulkProgress()
  Reconcile()
  session = nil
  done.ticker:Cancel()
  local pending = done.pending
  if pending and not pending.blocked then
    local item = pending.item
    if item.guid then
      uncertainStacks[item.guid] = true
      uncertainLinks[item.key] = uncertainLinks[item.key] or "known stack"
    else
      uncertainLinks[item.key] = "unknown stack"
    end
  end

  if done.items>0 or reason~="done" then
    Log({ items = done.items, copper = done.value, manual = done.byClick or nil,
      note = reason ~= "done" and reason or nil })
  end
  if done.items > 0 then
    local vdb = Helper.db.vendor
    local bucket = TodayBucket(vdb)
    bucket.items = (bucket.items or 0) + done.items
    bucket.copper = (bucket.copper or 0) + done.value
    vdb.lifetime = (vdb.lifetime or 0) + done.value
    local reportSales = vdb.reportChat ~= nil and vdb.reportChat == true or (vdb.reportChat == nil and vdb.reportSales == true)
    if reportSales and not (Helper.ChatMuted and Helper.ChatMuted()) then
      Helper.Print(("Sold %d item%s for %s."):format(done.items, done.items == 1 and "" or "s", Helper.Money(done.value)))
    end
  end
  if pending then
    if pending.blocked and (not done.byClick or pending.fromTicker) then
      Vendor.clickOnly = true
      Helper.Print("The game blocked automatic selling. Use the Sell items button under the vendor window.")
    else
      Helper.Print("Could not confirm the last item sale. Check your bags or the vendor's buyback list.")
    end
  end
  Vendor.UpdateButton()
  if Helper.RefreshSettings then Helper.RefreshSettings("Vendors") end
end

local function MaySubmit()
  return session and open and session.generation == generation and not session.cancelled
    and (session.byClick or Helper.db.vendor.enabled)
end

local function Hand(item, now, fromTicker)
  if not MaySubmit() or session.pending or GetCursorInfo() ~= nil then return false end
  local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
  if not eligible(info,item.bag,item.slot)
      or info.itemID ~= item.itemID or info.stackCount ~= item.count
      or Helper.ItemLinkKey(info.hyperlink) ~= item.key
      or (item.guid and Helper.BagItemGUID(item.bag, item.slot) ~= item.guid) then return false end

  local attempt = {
    item = item, at = now, generation = generation, issuing = true, fromTicker = fromTicker or false,
    bagCount = Helper.CountBagItem(item.itemID), buyback = BuybackCounts(item), money = GetMoney(), full = GetNumBuybackItems() >= (BUYBACK_ITEMS_PER_PAGE or 12),
  }
  if not MaySubmit() then return false end
  session.pending = attempt
  local ok = pcall(Helper.UseItem, item.bag, item.slot)
  attempt.issuing = false
  attempt.blocked = attempt.blocked or not ok
  Reconcile()
  return true
end

local function Step()
  if not session then return end
  Reconcile()
  local now = GetTime()
  if session.bulk then
    bulkProgress()
    if session.bulk then
      if not session.bulk.blocked and now-session.bulk.at < SETTLE then return end
      if session.bulk.blocked then
        bulkBlocked = true
        if not session.byClick or session.bulk.fromTicker then
          Vendor.clickOnly = true
          Helper.Print("The game blocked automatic selling. Use Sell items at the merchant.")
          Finish("bulk sale blocked")
          return
        end
        -- Manual click fallback: bulk sale was blocked, clear bulk and proceed one stack at a time.
        session.bulk = nil
      end
      -- Not all confirmed yet: what is left (greys the bulk sale missed, and the white items you chose) is
      -- sold one stack at a time below. (Before 1.30 the whites were skipped for the visit.)
      session.bulk = nil
      if session.byClick and Vendor.clickOnly then
        Finish("done")
        return
      end
    end
  end
  local pending = session.pending
  if pending then
    if pending.blocked or now - pending.at >= SETTLE then
      Finish(pending.blocked and "blocked" or "unconfirmed")
    end
    return
  end
  if not MaySubmit() or (session.byClick and Vendor.clickOnly) then
    Finish(session.cancelled and "disabled" or "done")
    return
  end
  if now - session.startedAt >= MAX_SECONDS then Finish("timeout"); return end

  local junk, loading = Vendor.FindJunk((not session.byClick) and not session.allowIDs)
  if session.onlyItemID then
    local filtered = {}
    for _, item in ipairs(junk) do
      if item.itemID == session.onlyItemID then filtered[#filtered + 1] = item end
    end
    junk, loading = filtered, false
  elseif session.onlyAllowIDs and session.allowIDs then
    local filtered = {}
    for _, item in ipairs(junk) do
      if session.allowIDs[item.itemID] then filtered[#filtered + 1] = item end
    end
    junk = filtered
  elseif session.allowIDs and not session.byClick then
    local filtered = {}
    for _, item in ipairs(junk) do
      if not addedThisVisit[item.itemID] or session.allowIDs[item.itemID] then
        filtered[#filtered + 1] = item
      end
    end
    junk = filtered
  end
  if not session.triedBulk then
    if loading and now - session.startedAt < SETTLE then return end
    session.triedBulk = true
    if not loading and nativeSale(junk, true) then return end
  end
  local handed = 0
  for _, item in ipairs(junk) do
    local uncertainLink = uncertainLinks[item.key]
    local previouslySubmitted = uncertainStacks[item.guid] or uncertainLink == "unknown stack"
      or (not item.guid and uncertainLink ~= nil)
    if not previouslySubmitted and Hand(item, now, true) then
      handed = handed + 1
      if not session or session.pending or handed >= PER_TICK then return end
    end
  end
  if handed == 0 and not (loading and now - session.startedAt < SETTLE) then Finish("done") end
end

local function Begin(byClick)
  if not (Helper.UseItem and GetNumBuybackItems and GetBuybackItemInfo and GetBuybackItemLink and GetCursorInfo) then
    return false
  end
  session = { byClick = byClick, startedAt = GetTime(), generation = generation, items = 0, value = 0 }
  session.ticker = C_Timer.NewTicker(TICK, Step)
  Vendor.UpdateButton()
  return true
end

function Vendor.Start()
  if session or not open or not Helper.db.vendor.enabled or Vendor.clickOnly then return end
  local junk, loading = Vendor.FindJunk(true)
  if (#junk > 0 or loading) and Begin(false) then
    Step()
  else Vendor.UpdateButton() end
end

function Vendor.SellNow()
  if not open then Helper.Print("Open a vendor first."); return end
  if session then return end
  startup = startup + 1
  if GetCursorInfo and GetCursorInfo() ~= nil then Helper.Print("Empty your cursor before selling items."); return end
  local junk, loading = Vendor.FindJunk()
  if #junk == 0 then Helper.Print("No sale items with a known price are ready."); return end
  if not Begin(true) then Helper.Print("Item sales are unavailable at this vendor."); return end
  if not loading then
    session.triedBulk = true
    if nativeSale(junk, false) then
      if session.bulk and session.bulk.blocked then
        session.bulk = nil
      else
        bulkProgress()
        if session.bulk then return end
        junk = Vendor.FindJunk()
      end
    end
  end
  local now = GetTime()
  for index, item in ipairs(junk) do
    if index > CLICK_MAX then break end
    Hand(item, now, false)
    -- Once an async stack is in flight, Step() handles the remaining stacks
    -- unless clickOnly requires another hardware click.
    if not session or session.pending then break end
  end
  Step()
end

-- Sells all eligible stacks of one newly added/dropped item immediately at the open vendor.
function Vendor.SellItemNow(itemID)
  if not open or type(itemID) ~= "number" or itemID <= 0 then return false end
  if session then
    session.allowIDs = session.allowIDs or {}
    session.allowIDs[itemID] = true
    if session.onlyItemID and session.onlyItemID ~= itemID then
      session.allowIDs[session.onlyItemID] = true
      session.onlyItemID = nil
      session.onlyAllowIDs = true
    end
    return true
  end
  if GetCursorInfo and GetCursorInfo() ~= nil then return false end
  local allJunk = Vendor.FindJunk(false)
  local targets = {}
  for _, item in ipairs(allJunk) do
    if item.itemID == itemID then targets[#targets + 1] = item end
  end
  if #targets == 0 then return false end
  if not Begin(true) then return false end
  session.onlyItemID = itemID
  session.triedBulk = true
  local now = GetTime()
  for index, item in ipairs(targets) do
    if index > CLICK_MAX then break end
    Hand(item, now, false)
    if not session or session.pending then break end
  end
  Step()
  return true
end

-- Pop-out Auto-vendor Items Manager (O(1) 10-row pagination, Search, Filters, Bag picker & Sale preview) ----------

local ITEMS_MANAGER_STRATA = "FULLSCREEN_DIALOG"
local ITEMS_PAGE_SIZE = 10
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local itemsWin
local itemsFilter = "all"     -- "all" | "white" | "green" | "bags"
local itemsLogFilter = "all"  -- "all" | "sales" | "repairs" | "buybacks"
local itemsMode = "list"      -- "list" | "bags" | "preview" | "log"
local itemsSearch = ""
local itemsPage = 1
local itemsConfirmClear = false
local itemsCurrentMatches = {}

local function SafePlain(v)
  if v == nil then return nil end
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function IsProtectedInCombat(frame)
  return InCombatLockdown and InCombatLockdown()
    and frame and type(frame.IsProtected) == "function" and frame:IsProtected()
end

local function SetSolid(tex, r, g, b, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  else
    tex:SetTexture("Interface\\Buttons\\WHITE8x8")
    tex:SetVertexColor(r, g, b, a or 1)
  end
end

local function MakeBorder(frame, px)
  local n = px or 1
  local top = frame:CreateTexture(nil, "BORDER")
  top:SetPoint("TOPLEFT", 0, 0); top:SetPoint("TOPRIGHT", 0, 0); top:SetHeight(n)
  local bot = frame:CreateTexture(nil, "BORDER")
  bot:SetPoint("BOTTOMLEFT", 0, 0); bot:SetPoint("BOTTOMRIGHT", 0, 0); bot:SetHeight(n)
  local left = frame:CreateTexture(nil, "BORDER")
  left:SetPoint("TOPLEFT", 0, 0); left:SetPoint("BOTTOMLEFT", 0, 0); left:SetWidth(n)
  local right = frame:CreateTexture(nil, "BORDER")
  right:SetPoint("TOPRIGHT", 0, 0); right:SetPoint("BOTTOMRIGHT", 0, 0); right:SetWidth(n)
  return function(r, g, b, a)
    SetSolid(top, r, g, b, a)
    SetSolid(bot, r, g, b, a)
    SetSolid(left, r, g, b, a)
    SetSolid(right, r, g, b, a)
  end
end

local function StyleMgrButton(btn, active, danger)
  local W = Helper.Widgets
  if W and W.Style then
    W.Style(btn, danger and "danger" or (active and "primary" or nil))
    return
  end
  if btn.bg then
    if danger then
      SetSolid(btn.bg, 0.34, 0.10, 0.12, 0.96)
    elseif active then
      SetSolid(btn.bg, 0.10, 0.32, 0.24, 0.96)
    else
      SetSolid(btn.bg, 0.12, 0.14, 0.18, 0.96)
    end
  end
end

local function MakeMgrButton(parent, text, style, w, h)
  local W = Helper.Widgets
  local btn
  if W and W.Button then
    btn = W.Button(parent, text, style)
  else
    btn = CreateFrame("Button", nil, parent)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints()
    SetSolid(btn.bg, 0.12, 0.14, 0.18, 0.96)
    btn.setBorder = MakeBorder(btn, 1)
    btn.setBorder(1, 1, 1, 0.18)
    btn.label = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    btn.label:SetPoint("CENTER")
    btn.label:SetText(text or "")
  end
  btn:SetSize(w, h)
  return btn
end

local function ItemIcon(id)
  if C_Item and type(C_Item.GetItemIconByID) == "function" then
    local ok, icon = pcall(C_Item.GetItemIconByID, id)
    icon = ok and SafePlain(icon) or nil
    if icon then return icon end
  end
  return FALLBACK_ICON
end

local function ItemQuality(id, bagEntry)
  if bagEntry and bagEntry.quality ~= nil then return bagEntry.quality end
  if C_Item and type(C_Item.GetItemQualityByID) == "function" then
    local ok, q = pcall(C_Item.GetItemQualityByID, id)
    q = ok and SafePlain(q) or nil
    if type(q) == "number" then return q end
  end
  local getInfo = C_Item and C_Item.GetItemInfo
  if type(getInfo) == "function" then
    local ok, _, _, q = pcall(getInfo, id)
    q = ok and SafePlain(q) or nil
    if type(q) == "number" then return q end
  end
  return nil
end

local function ItemUnitPrice(id, label, bagEntry)
  if bagEntry and type(bagEntry.price) == "number" and bagEntry.price > 0 then
    return bagEntry.price
  end
  if Helper.SellPrice then
    local p = SafePlain(Helper.SellPrice(label or id))
    if type(p) == "number" and p > 0 then return p end
  end
  return nil
end

local function BagItemSnapshot()
  local included = (Helper.db and Helper.db.vendor and Helper.db.vendor.included) or {}
  local inBags, choicesByID, bagChoices = {}, {}, {}
  local bags = Helper.Bags and Helper.Bags() or {}
  for _, bag in ipairs(bags) do
    local numSlots = (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) or 0
    for slot = 1, numSlots do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      local id = type(info) == "table" and SafePlain(info.itemID) or nil
      local link = type(info) == "table" and SafePlain(info.hyperlink) or nil
      local quality = type(info) == "table" and SafePlain(info.quality) or nil
      local stack = type(info) == "table" and (SafePlain(info.stackCount) or 1) or 1
      local icon = type(info) == "table" and SafePlain(info.iconFileID) or nil
      if id and quality ~= nil and saleableChoice(info, bag, slot) then
        if id then
          local price = Helper.SellPrice and SafePlain(Helper.SellPrice(link or id)) or nil
          if price == nil or price > 0 then
            local entry = inBags[id]
            if not entry then
              entry = {
                link = link,
                quality = quality,
                icon = icon or ItemIcon(id),
                price = (type(price) == "number" and price > 0) and price or nil,
                count = stack,
              }
              inBags[id] = entry
            else
              entry.count = entry.count + stack
              if not entry.link and link then entry.link = link end
              if not entry.price and type(price) == "number" and price > 0 then entry.price = price end
            end
            if not included[id] and not choicesByID[id] then
              local display = link or Vendor.Label(id)
              local plain = PlainName(display) or ("Item #" .. tostring(id))
              local rec = {
                itemID = id,
                name = plain,
                label = display,
                sort = plain:lower(),
                quality = quality,
                icon = entry.icon or FALLBACK_ICON,
                price = entry.price,
                count = stack,
                inBags = true,
              }
              choicesByID[id] = rec
              bagChoices[#bagChoices + 1] = rec
            elseif choicesByID[id] then
              choicesByID[id].count = entry.count
              if not choicesByID[id].price and entry.price then choicesByID[id].price = entry.price end
            end
          end
        end
      end
    end
  end
  table.sort(bagChoices, function(a, b)
    if a.sort ~= b.sort then return a.sort < b.sort end
    return a.itemID < b.itemID
  end)
  return inBags, bagChoices
end

local function BuildIncludedItems(inBags)
  local included = (Helper.db and Helper.db.vendor and Helper.db.vendor.included) or {}
  local list = {}
  for id, savedName in pairs(included) do
    local bagEntry = inBags and inBags[id] or nil
    local label = (bagEntry and bagEntry.link) or Vendor.Label(id)
    local plain = PlainName(label) or (type(savedName) == "string" and savedName) or ("Item #" .. tostring(id))
    local quality = ItemQuality(id, bagEntry)
    local icon = (bagEntry and bagEntry.icon) or ItemIcon(id)
    local price = ItemUnitPrice(id, label, bagEntry)
    list[#list + 1] = {
      itemID = id,
      name = plain,
      label = label,
      sort = plain:lower(),
      quality = quality,
      icon = icon,
      price = price,
      inBags = bagEntry ~= nil,
      bagCount = bagEntry and bagEntry.count or 0,
    }
  end
  table.sort(list, function(a, b)
    if a.sort ~= b.sort then return a.sort < b.sort end
    return a.itemID < b.itemID
  end)
  return list
end

function Vendor.IncludedItems()
  local inBags = BagItemSnapshot()
  return BuildIncludedItems(inBags)
end

local function MatchesSearch(name, label, itemID, needle)
  if needle == "" then return true end
  if tostring(itemID or ""):find(needle, 1, true) then return true end
  local plain = (type(label) == "string" and (label:match("|h%[(.-)%]|h") or label)) or name or ""
  if plain:lower():find(needle, 1, true) then return true end
  if type(name) == "string" and name:lower():find(needle, 1, true) then return true end
  return false
end

local function BuildPreviewEntries()
  local rows, total, count, loading = Vendor.Preview()
  local list = {}
  for i = 1, #rows do
    local r = rows[i]
    local display = r.link or r.key or ("Item #" .. tostring(r.itemID or i))
    local plain = PlainName(display) or tostring(display)
    list[#list + 1] = {
      itemID = r.itemID,
      name = plain,
      label = display,
      sort = plain:lower(),
      icon = r.itemID and ItemIcon(r.itemID) or FALLBACK_ICON,
      count = r.count,
      value = r.value,
      grey = r.grey == true,
      isPreview = true,
    }
  end
  return list, total, count, loading
end

local function BuildLogEntries()
  local log = (Helper.db and Helper.db.vendor and type(Helper.db.vendor.log) == "table") and Helper.db.vendor.log or {}
  local list = {}
  local salesCount, repairsCount, buybacksCount = 0, 0, 0
  for i = #log, 1, -1 do
    local entry = log[i]
    local kind = "other"
    local icon = "Interface\\Icons\\INV_Misc_Note_01"
    local amount = ""
    if type(entry) == "table" then
      if entry.repair then
        kind = "repairs"
        repairsCount = repairsCount + 1
        icon = "Interface\\Icons\\Trade_BlackSmithing"
        amount = Helper.Money(entry.repair) .. (entry.guild and " (Guild)" or "")
      elseif entry.boughtBack then
        kind = "buybacks"
        buybacksCount = buybacksCount + 1
        icon = "Interface\\Icons\\INV_Misc_Bag_08"
        amount = Helper.Money(entry.copper or 0)
      elseif entry.items then
        kind = "sales"
        salesCount = salesCount + 1
        icon = "Interface\\Icons\\INV_Misc_Coin_01"
        amount = Helper.Money(entry.copper or 0)
      end
    end
    local text = Vendor.LogLine(entry)
    list[#list + 1] = {
      isLog = true,
      logKind = kind,
      name = text,
      label = text,
      icon = icon,
      metaText = amount,
    }
  end
  return list, salesCount, repairsCount, buybacksCount
end

local function RefreshItemsManagerUI()
  if not (itemsWin and itemsWin:IsShown()) then return end
  local inBags, bagChoices = BagItemSnapshot()
  local allItems = BuildIncludedItems(inBags)
  local totalCount, whiteCount, greenCount, inBagsCount = #allItems, 0, 0, 0
  for i = 1, totalCount do
    local rec = allItems[i]
    if rec.quality == COMMON then whiteCount = whiteCount + 1
    elseif rec.quality == UNCOMMON then greenCount = greenCount + 1 end
    if rec.inBags then inBagsCount = inBagsCount + 1 end
  end

  local logEntries, salesCount, repairsCount, buybacksCount
  if itemsMode == "log" then
    logEntries, salesCount, repairsCount, buybacksCount = BuildLogEntries()
    itemsWin.subtitle:SetText(("Vendor activity log  ·  %d entries (%d sales  ·  %d repairs  ·  %d buybacks)"):format(
      #logEntries, salesCount, repairsCount, buybacksCount))
    itemsWin.allPill.label:SetText(("All (%d)"):format(#logEntries))
    itemsWin.whitePill.label:SetText(("Sales (%d)"):format(salesCount))
    itemsWin.greenPill.label:SetText(("Repairs (%d)"):format(repairsCount))
    itemsWin.inBagsPill.label:SetText(("Buybacks (%d)"):format(buybacksCount))
    StyleMgrButton(itemsWin.allPill, itemsLogFilter == "all", false)
    StyleMgrButton(itemsWin.whitePill, itemsLogFilter == "sales", false)
    StyleMgrButton(itemsWin.greenPill, itemsLogFilter == "repairs", false)
    StyleMgrButton(itemsWin.inBagsPill, itemsLogFilter == "buybacks", false)
  else
    itemsWin.subtitle:SetText(("Per-character  ·  %d saved (%d white  ·  %d green  ·  %d in bags)"):format(
      totalCount, whiteCount, greenCount, inBagsCount))
    itemsWin.allPill.label:SetText(("All (%d)"):format(totalCount))
    itemsWin.whitePill.label:SetText(("White (%d)"):format(whiteCount))
    itemsWin.greenPill.label:SetText(("Green (%d)"):format(greenCount))
    itemsWin.inBagsPill.label:SetText(("In bags (%d)"):format(inBagsCount))
    StyleMgrButton(itemsWin.allPill, itemsMode == "list" and itemsFilter == "all", false)
    StyleMgrButton(itemsWin.whitePill, itemsMode == "list" and itemsFilter == "white", false)
    StyleMgrButton(itemsWin.greenPill, itemsMode == "list" and itemsFilter == "green", false)
    StyleMgrButton(itemsWin.inBagsPill, itemsMode == "list" and itemsFilter == "bags", false)
  end

  itemsWin.pickBagsBtn.label:SetText(itemsMode == "bags" and "Back to list" or "+ From bags")
  itemsWin.previewBtn.label:SetText(itemsMode == "preview" and "Back to list" or "Ready to sell")
  if itemsWin.logBtn then
    itemsWin.logBtn.label:SetText(itemsMode == "log" and "Back to list" or "Vendor log")
    StyleMgrButton(itemsWin.logBtn, itemsMode == "log", false)
  end
  StyleMgrButton(itemsWin.pickBagsBtn, itemsMode == "bags", false)
  StyleMgrButton(itemsWin.previewBtn, itemsMode == "preview", false)

  local needle = (itemsSearch or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
  local source, previewTotal, previewCount, previewLoading
  if itemsMode == "bags" then
    source = bagChoices
  elseif itemsMode == "preview" then
    source, previewTotal, previewCount, previewLoading = BuildPreviewEntries()
  elseif itemsMode == "log" then
    source = logEntries
  else
    source = allItems
  end

  local matches = {}
  for i = 1, #source do
    local rec = source[i]
    local filterOk
    if itemsMode == "log" then
      filterOk = (itemsLogFilter == "all") or (rec.logKind == itemsLogFilter)
    else
      filterOk = (itemsMode ~= "list")
        or (itemsFilter == "all")
        or (itemsFilter == "white" and rec.quality == COMMON)
        or (itemsFilter == "green" and rec.quality == UNCOMMON)
        or (itemsFilter == "bags" and rec.inBags == true)
    end
    if filterOk and MatchesSearch(rec.name, rec.label, rec.itemID, needle) then
      matches[#matches + 1] = rec
    end
  end
  itemsCurrentMatches = matches

  local totalPages = math.max(1, math.ceil(#matches / ITEMS_PAGE_SIZE))
  if itemsPage > totalPages then itemsPage = totalPages end
  if itemsPage < 1 then itemsPage = 1 end

  local startIdx = (itemsPage - 1) * ITEMS_PAGE_SIZE + 1
  for i = 1, ITEMS_PAGE_SIZE do
    local row = itemsWin.rows[i]
    local rec = matches[startIdx + i - 1]
    if rec then
      row.record = rec
      row.icon:SetTexture(rec.icon or FALLBACK_ICON)
      row.name:SetText(rec.label or rec.name)
      if itemsMode == "log" then
        row.addBtn:Hide()
        row.removeBtn:Hide()
        row.tag:Hide()
        row.meta:SetText(rec.metaText or "")
        if row.meta.SetTextColor then row.meta:SetTextColor(0.82, 0.86, 0.90, 1) end
      elseif itemsMode == "bags" then
        row.removeBtn:Hide()
        row.tag:Hide()
        row.addBtn:Show()
        if rec.price then
          row.meta:SetText(rec.count and rec.count > 1
            and ("x%d  ·  %s"):format(rec.count, Helper.Money(rec.price))
            or Helper.Money(rec.price))
        else
          row.meta:SetText(rec.count and rec.count > 1 and ("x%d"):format(rec.count) or "")
        end
        if row.meta.SetTextColor then row.meta:SetTextColor(0.84, 0.86, 0.90, 1) end
      elseif itemsMode == "preview" then
        row.addBtn:Hide()
        if rec.grey then
          row.removeBtn:Hide()
          row.tag:Show()
        else
          row.tag:Hide()
          row.removeBtn:Show()
        end
        row.meta:SetText(("x%d  ·  %s"):format(rec.count or 1, Helper.Money(rec.value or 0)))
        if row.meta.SetTextColor then row.meta:SetTextColor(0.55, 0.92, 0.66, 1) end
      else
        row.addBtn:Hide()
        row.tag:Hide()
        row.removeBtn:Show()
        if rec.inBags and rec.price then
          row.meta:SetText(rec.bagCount and rec.bagCount > 1
            and ("%s  ·  x%d"):format(Helper.Money(rec.price), rec.bagCount)
            or (Helper.Money(rec.price) .. "  ·  In bags"))
          if row.meta.SetTextColor then row.meta:SetTextColor(0.55, 0.92, 0.66, 1) end
        elseif rec.price then
          row.meta:SetText(Helper.Money(rec.price))
          if row.meta.SetTextColor then row.meta:SetTextColor(0.82, 0.84, 0.88, 1) end
        elseif rec.inBags then
          row.meta:SetText(rec.bagCount and rec.bagCount > 1 and ("In bags (x%d)"):format(rec.bagCount) or "In bags")
          if row.meta.SetTextColor then row.meta:SetTextColor(0.55, 0.92, 0.66, 1) end
        else
          row.meta:SetText("")
        end
      end
      row:Show()
    else
      row.record = nil
      row:Hide()
    end
  end

  if #matches == 0 then
    if itemsMode == "bags" then
      itemsWin.emptyText:SetText("No other saleable white or green items found in your bags.")
    elseif itemsMode == "preview" then
      itemsWin.emptyText:SetText(needle ~= ""
        and "No saleable items match your search."
        or "Nothing in your bags is ready to sell right now.")
    elseif itemsMode == "log" then
      itemsWin.emptyText:SetText(needle ~= ""
        and "No vendor log entries match your search."
        or "No vendor activity recorded yet.")
    elseif totalCount == 0 then
      itemsWin.emptyText:SetText("No remembered white or green items yet. Drop an item above or click + From bags to pick from your bags.")
    else
      itemsWin.emptyText:SetText("No remembered items match your current search or filter.")
    end
    itemsWin.emptyText:Show()
  else
    itemsWin.emptyText:Hide()
  end

  local showClear = (itemsMode == "list" or itemsMode == "log")
  local canClear = showClear and (#matches > 0)
  itemsWin.clearBtn:SetShown(showClear)
  if itemsWin.clearBtn.SetEnabled then itemsWin.clearBtn:SetEnabled(canClear) end
  itemsWin.clearBtn:SetAlpha(canClear and 1 or 0.42)
  if itemsConfirmClear and canClear then
    itemsWin.clearBtn.label:SetText("Confirm clear?")
    StyleMgrButton(itemsWin.clearBtn, false, true)
  else
    itemsConfirmClear = false
    if itemsMode == "log" then
      itemsWin.clearBtn.label:SetText("Clear log")
    else
      local filtered = (itemsFilter ~= "all") or (needle ~= "")
      itemsWin.clearBtn.label:SetText(filtered and ("Clear shown (%d)"):format(#matches) or "Clear all")
    end
    StyleMgrButton(itemsWin.clearBtn, false, false)
  end

  if itemsMode == "preview" then
    if (previewCount or 0) > 0 then
      itemsWin.previewSummary:SetText(("Total: %s (%d item%s)%s"):format(
        Helper.Money(previewTotal or 0),
        previewCount,
        previewCount == 1 and "" or "s",
        previewLoading and "  ·  loading..." or ""))
    else
      itemsWin.previewSummary:SetText(previewLoading and "Loading item prices..." or "Nothing ready to sell")
    end
    itemsWin.previewSummary:Show()
  else
    itemsWin.previewSummary:Hide()
  end

  itemsWin.pageText:SetText(("Page %d / %d"):format(itemsPage, totalPages))
  local hasPrev = itemsPage > 1
  local hasNext = itemsPage < totalPages
  if itemsWin.prevBtn.SetEnabled then itemsWin.prevBtn:SetEnabled(hasPrev) end
  if itemsWin.nextBtn.SetEnabled then itemsWin.nextBtn:SetEnabled(hasNext) end
  itemsWin.prevBtn:SetAlpha(hasPrev and 1 or 0.42)
  itemsWin.nextBtn:SetAlpha(hasNext and 1 or 0.42)
end

local function EnsureItemsManager()
  if itemsWin then return itemsWin end
  if type(CreateFrame) ~= "function" then return nil end
  local W = Helper.Widgets
  local win = CreateFrame("Frame", "ReadyToWorkVendorItemsWindow", UIParent)
  win:SetSize(600, 560)
  win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  win:SetFrameStrata(ITEMS_MANAGER_STRATA)
  win:SetToplevel(true)
  win:SetFrameLevel(20)
  win:EnableMouse(true)
  if win.EnableMouseWheel then win:EnableMouseWheel(true) end
  win:SetScript("OnMouseWheel", function(_, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local step = (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true) and 5 or 1
    local totalPages = math.max(1, math.ceil(#itemsCurrentMatches / ITEMS_PAGE_SIZE))
    local nextPage = delta < 0 and math.min(totalPages, itemsPage + step) or math.max(1, itemsPage - step)
    if nextPage ~= itemsPage then
      itemsPage = nextPage
      itemsConfirmClear = false
      RefreshItemsManagerUI()
    end
  end)
  win:SetMovable(true)
  win:SetClampedToScreen(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", function(self)
    if IsProtectedInCombat(self) then return end
    self.moving = true
    self:StartMoving()
  end)
  win:SetScript("OnDragStop", function(self)
    if not self.moving then return end
    self.moving = nil
    if not IsProtectedInCombat(self) then self:StopMovingOrSizing() end
  end)
  win:SetScript("OnHide", function(self)
    if self.moving then
      self.moving = nil
      if not IsProtectedInCombat(self) then self:StopMovingOrSizing() end
    end
    itemsConfirmClear = false
    local explicit = self._explicitClose
    self._explicitClose = nil
    local closedAt = type(GetTime) == "function" and GetTime() or 0
    if not explicit and (itemsSearch or "") ~= "" then
      local keepOver = self._openedOverSettings
      itemsSearch = ""
      itemsPage = 1
      if win.searchBox and win.searchBox.SetText then win.searchBox:SetText("") end
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = _G.ReadyToWorkSettingsWindow
          if keepOver and sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
            if Helper.OpenSettings then Helper.OpenSettings() end
          end
          self._openedOverSettings = keepOver
          self:Show()
          if self.Raise then self:Raise() end
          RefreshItemsManagerUI()
        end)
      end
      return
    end
    if self._openedOverSettings then
      self._openedOverSettings = nil
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = _G.ReadyToWorkSettingsWindow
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
    SetSolid(bg, 0.05, 0.06, 0.08, 0.98)
    MakeBorder(win, 1)(1, 1, 1, 0.18)
  end

  if W and W.IconBadge then
    local badge = W.IconBadge(win, "Interface\\Icons\\INV_Misc_Coin_01", 20, 32)
    badge:SetPoint("TOPLEFT", 16, -12)
  else
    local icon = win:CreateTexture(nil, "ARTWORK")
    icon:SetSize(32, 32)
    icon:SetPoint("TOPLEFT", 16, -12)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
  end

  local closeBtn = MakeMgrButton(win, "X", nil, 26, 26)
  closeBtn:SetPoint("TOPRIGHT", -14, -14)
  closeBtn:SetScript("OnClick", function() win._explicitClose = true; win:Hide() end)
  win.closeBtn = closeBtn

  win.title = (W and W.Font) and W.Font(win, "brand") or win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  win.title:SetPoint("TOPLEFT", 56, -12)
  win.title:SetPoint("TOPRIGHT", -50, -12)
  win.title:SetHeight(18)
  win.title:SetJustifyH("LEFT")
  if win.title.SetWordWrap then win.title:SetWordWrap(false) end
  win.title:SetText("Auto-vendor items")

  win.subtitle = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.subtitle:SetPoint("TOPLEFT", 56, -32)
  win.subtitle:SetPoint("TOPRIGHT", -50, -32)
  win.subtitle:SetHeight(14)
  win.subtitle:SetJustifyH("LEFT")
  if win.subtitle.SetWordWrap then win.subtitle:SetWordWrap(false) end

  local hdrLine = win:CreateTexture(nil, "ARTWORK")
  SetSolid(hdrLine, 1, 1, 1, 0.08)
  hdrLine:SetPoint("TOPLEFT", 16, -54)
  hdrLine:SetPoint("TOPRIGHT", -16, -54)
  hdrLine:SetHeight(1)

  -- Row 1: Search box + All / White / Green / In bags (or Sales / Repairs / Buybacks in log mode)
  local function cycleVendorPill(_, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local order = itemsMode == "log" and { "all", "sales", "repairs", "buybacks" } or { "all", "white", "green", "bags" }
    local cur = itemsMode == "log" and itemsLogFilter or itemsFilter
    local idx = 1
    for i = 1, #order do if order[i] == cur then idx = i; break end end
    local nextIdx = math.max(1, math.min(#order, idx + (delta < 0 and 1 or -1)))
    if nextIdx ~= idx then
      if itemsMode == "log" then itemsLogFilter = order[nextIdx]
      else itemsMode = "list"; itemsFilter = order[nextIdx] end
      itemsPage = 1; itemsConfirmClear = false
      RefreshItemsManagerUI()
    end
  end

  win.inBagsPill = MakeMgrButton(win, "In bags (0)", nil, 86, 28)
  win.inBagsPill:SetPoint("TOPRIGHT", -16, -64)
  win.inBagsPill:SetScript("OnClick", function()
    if itemsMode == "log" then itemsLogFilter = "buybacks" else itemsMode = "list"; itemsFilter = "bags" end
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  win.greenPill = MakeMgrButton(win, "Green (0)", nil, 82, 28)
  win.greenPill:SetPoint("TOPRIGHT", win.inBagsPill, "TOPLEFT", -6, 0)
  win.greenPill:SetScript("OnClick", function()
    if itemsMode == "log" then itemsLogFilter = "repairs" else itemsMode = "list"; itemsFilter = "green" end
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  win.whitePill = MakeMgrButton(win, "White (0)", nil, 82, 28)
  win.whitePill:SetPoint("TOPRIGHT", win.greenPill, "TOPLEFT", -6, 0)
  win.whitePill:SetScript("OnClick", function()
    if itemsMode == "log" then itemsLogFilter = "sales" else itemsMode = "list"; itemsFilter = "white" end
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  win.allPill = MakeMgrButton(win, "All (0)", nil, 72, 28)
  win.allPill:SetPoint("TOPRIGHT", win.whitePill, "TOPLEFT", -6, 0)
  win.allPill:SetScript("OnClick", function()
    if itemsMode == "log" then itemsLogFilter = "all" else itemsMode = "list"; itemsFilter = "all" end
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  for _, pill in ipairs({ win.allPill, win.whitePill, win.greenPill, win.inBagsPill }) do
    if pill.EnableMouseWheel then pill:EnableMouseWheel(true) end
    pill:SetScript("OnMouseWheel", cycleVendorPill)
  end

  local searchBox
  if W and W.Input then
    searchBox = W.Input(win, "ReadyToWorkVendorItemsSearch", "Search by name or item ID...")
  else
    searchBox = CreateFrame("EditBox", "ReadyToWorkVendorItemsSearch", win)
    if searchBox.SetAutoFocus then searchBox:SetAutoFocus(false) end
    local sbg = searchBox:CreateTexture(nil, "BACKGROUND")
    sbg:SetAllPoints()
    SetSolid(sbg, 0.08, 0.09, 0.11, 0.96)
  end
  searchBox:SetPoint("TOPLEFT", 16, -64)
  searchBox:SetPoint("TOPRIGHT", win.allPill, "TOPLEFT", -8, 0)
  searchBox:SetHeight(28)
  local onSearchChange = function(self)
    itemsSearch = (self.GetText and self:GetText()) or ""
    itemsPage = 1
    itemsConfirmClear = false
    RefreshItemsManagerUI()
  end
  if searchBox.HookScript then
    searchBox:HookScript("OnTextChanged", onSearchChange)
  else
    searchBox:SetScript("OnTextChanged", onSearchChange)
  end
  searchBox.onClear = function()
    itemsSearch = ""
    itemsPage = 1
    itemsConfirmClear = false
    RefreshItemsManagerUI()
  end
  win.searchBox = searchBox

  -- Row 2: Add, Preview & Log strip (Drop target + From bags + Ready to sell + Vendor log)
  win.logBtn = MakeMgrButton(win, "Vendor log", nil, 86, 28)
  win.logBtn:SetPoint("TOPRIGHT", -16, -100)
  win.logBtn:SetScript("OnClick", function()
    itemsMode = itemsMode == "log" and "list" or "log"
    itemsLogFilter = "all"; itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  win.previewBtn = MakeMgrButton(win, "Ready to sell", nil, 108, 28)
  win.previewBtn:SetPoint("TOPRIGHT", win.logBtn, "TOPLEFT", -6, 0)
  win.previewBtn:SetScript("OnClick", function()
    itemsMode = itemsMode == "preview" and "list" or "preview"
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
  end)

  win.pickBagsBtn = MakeMgrButton(win, "+ From bags", nil, 98, 28)
  win.pickBagsBtn:SetPoint("TOPRIGHT", win.previewBtn, "TOPLEFT", -6, 0)
  win.pickBagsBtn:SetScript("OnClick", function()
    itemsMode = itemsMode == "bags" and "list" or "bags"
    itemsPage = 1; itemsConfirmClear = false
    RefreshItemsManagerUI()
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
    SetSolid(dbg, 0.07, 0.08, 0.10, 0.96)
    MakeBorder(drop, 1)(0.20, 0.80, 0.56, 0.55)
  end
  drop.label = (W and W.Font) and W.Font(drop, "dim") or drop:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  drop.label:SetPoint("LEFT", 10, 0)
  drop.label:SetPoint("RIGHT", -10, 0)
  drop.label:SetHeight(16)
  drop.label:SetJustifyH("LEFT")
  if drop.label.SetWordWrap then drop.label:SetWordWrap(false) end
  drop.label:SetText("Drop a white/green item here — or Alt-click in bags")
  drop:SetScript("OnReceiveDrag", function()
    if Vendor.DropBagItem() then RefreshItemsManagerUI() end
  end)
  drop:SetScript("OnClick", function()
    if GetCursorInfo and GetCursorInfo() == "item" and Vendor.DropBagItem() then
      RefreshItemsManagerUI()
    end
  end)
  win.dropZone = drop

  -- Main list: strictly 10 pre-allocated pooled rows (O(1) widgets for any number of items)
  win.rows = {}
  for i = 1, ITEMS_PAGE_SIZE do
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
      if (mouseBtn == "RightButton" or pureAlt) and rec.itemID and not rec.isLog then
        itemsConfirmClear = false
        if itemsMode == "bags" then
          local run = function() Vendor.SetIncluded(rec.itemID, rec.label or rec.name) end
          if Helper.Store and type(Helper.Store.Edit) == "function" then
            Helper.Store.Edit("vendor", "Add vendor item", run)
          else
            run()
          end
          if open then Vendor.SellItemNow(rec.itemID) end
          RefreshItemsManagerUI()
        elseif itemsMode == "list" or (itemsMode == "preview" and not rec.grey) then
          local run = function() Vendor.SetIncluded(rec.itemID, nil) end
          if Helper.Store and type(Helper.Store.Edit) == "function" then
            Helper.Store.Edit("vendor", "Remove vendor item", run)
          else
            run()
          end
          RefreshItemsManagerUI()
        end
      end
    end)

    local div = row:CreateTexture(nil, "BACKGROUND")
    SetSolid(div, 1, 1, 1, 0.065)
    div:SetPoint("BOTTOMLEFT", 0, 0)
    div:SetPoint("BOTTOMRIGHT", 0, 0)
    div:SetHeight(1)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(22, 22)
    row.icon:SetPoint("LEFT", 4, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.removeBtn = MakeMgrButton(row, "Remove", nil, 74, 26)
    row.removeBtn:SetPoint("RIGHT", 0, 0)
    row.removeBtn:SetScript("OnClick", function()
      local rec = row.record
      if not (rec and rec.itemID) then return end
      itemsConfirmClear = false
      local run = function() Vendor.SetIncluded(rec.itemID, nil) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("vendor", "Remove vendor item", run)
      else
        run()
      end
      RefreshItemsManagerUI()
    end)

    row.addBtn = MakeMgrButton(row, "+ Add", nil, 74, 26)
    row.addBtn:SetPoint("RIGHT", 0, 0)
    if row.addBtn.label and row.addBtn.label.SetTextColor then
      row.addBtn.label:SetTextColor(0.36, 0.90, 0.60, 1)
    end
    row.addBtn:SetScript("OnClick", function()
      local rec = row.record
      if not (rec and rec.itemID) then return end
      itemsConfirmClear = false
      local run = function() Vendor.SetIncluded(rec.itemID, rec.label or rec.name) end
      if Helper.Store and type(Helper.Store.Edit) == "function" then
        Helper.Store.Edit("vendor", "Add vendor item", run)
      else
        run()
      end
      if open then Vendor.SellItemNow(rec.itemID) end
      RefreshItemsManagerUI()
    end)
    row.addBtn:Hide()

    row.tag = (W and W.Font) and W.Font(row, "dim") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.tag:SetPoint("RIGHT", -8, 0)
    row.tag:SetSize(66, 18)
    row.tag:SetJustifyH("RIGHT")
    row.tag:SetText("Gray")
    row.tag:Hide()

    row.meta = (W and W.Font) and W.Font(row, "small") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.meta:SetPoint("RIGHT", -84, 0)
    row.meta:SetSize(128, 18)
    row.meta:SetJustifyH("RIGHT")
    if row.meta.SetWordWrap then row.meta:SetWordWrap(false) end

    row.name = (W and W.Font) and W.Font(row, "body") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.name:SetPoint("LEFT", 34, 0)
    row.name:SetPoint("RIGHT", -220, 0)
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
      elseif rec.itemID and type(GameTooltip.SetItemByID) == "function" then
        shown = pcall(GameTooltip.SetItemByID, GameTooltip, rec.itemID)
      end
      if not shown then GameTooltip:SetText(rec.name or ("Item #" .. tostring(rec.itemID or "")), 1, 1, 1) end
      if rec.isLog then
        GameTooltip:Show()
        return
      end
      GameTooltip:AddLine(" ")
      if rec.isPreview then
        GameTooltip:AddDoubleLine(rec.grey and "Auto-sold as gray junk" or "Remembered auto-vendor item",
          Helper.Money(rec.value or 0), 0.55, 0.92, 0.66, 1, 1, 1)
      elseif itemsMode == "bags" then
        GameTooltip:AddLine("Click + Add to remember this item for automatic vendor sales.", 0.55, 0.92, 0.66, true)
      else
        if rec.price then
          GameTooltip:AddDoubleLine("Vendor sell price", Helper.Money(rec.price), 0.80, 0.84, 0.90, 1, 1, 1)
        end
        GameTooltip:AddLine(rec.inBags and "Currently in your bags — will sell automatically at vendors."
          or "Remembered for automatic sale at vendors.", 0.55, 0.92, 0.66, true)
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

  -- Footer: 2-click Clear all / Preview total + Pagination (< Prev | Page X / Y | Next >)
  local ftrLine = win:CreateTexture(nil, "ARTWORK")
  SetSolid(ftrLine, 1, 1, 1, 0.08)
  ftrLine:SetPoint("TOPLEFT", 16, -508)
  ftrLine:SetPoint("TOPRIGHT", -16, -508)
  ftrLine:SetHeight(1)

  win.clearBtn = MakeMgrButton(win, "Clear all", nil, 128, 26)
  win.clearBtn:SetPoint("BOTTOMLEFT", 16, 14)
  win.clearBtn:SetScript("OnClick", function()
    if (itemsMode ~= "list" and itemsMode ~= "log") or #itemsCurrentMatches == 0 then return end
    if not itemsConfirmClear then
      itemsConfirmClear = true
      RefreshItemsManagerUI()
      return
    end
    itemsConfirmClear = false
    if itemsMode == "log" then
      if Helper.db and Helper.db.vendor then Helper.db.vendor.log = {} end
      RefreshItemsManagerUI()
      return
    end
    local toDelete = {}
    for i = 1, #itemsCurrentMatches do toDelete[i] = itemsCurrentMatches[i].itemID end
    local clearFn = function()
      local included = Helper.db and Helper.db.vendor and Helper.db.vendor.included
      if not included then return end
      for i = 1, #toDelete do included[toDelete[i]] = nil end
      Vendor.UpdateButton()
      if Helper.RefreshSettings then Helper.RefreshSettings("Vendors") end
    end
    if Helper.Store and type(Helper.Store.Edit) == "function" then
      Helper.Store.Edit("vendor", "Clear vendor items", clearFn)
    else
      clearFn()
    end
    RefreshItemsManagerUI()
  end)

  win.previewSummary = (W and W.Font) and W.Font(win, "small") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  win.previewSummary:SetPoint("BOTTOMLEFT", 16, 18)
  win.previewSummary:SetSize(300, 18)
  win.previewSummary:SetJustifyH("LEFT")
  if win.previewSummary.SetWordWrap then win.previewSummary:SetWordWrap(false) end
  if win.previewSummary.SetTextColor then win.previewSummary:SetTextColor(0.55, 0.92, 0.66, 1) end
  win.previewSummary:Hide()

  win.nextBtn = MakeMgrButton(win, "Next >", nil, 68, 26)
  win.nextBtn:SetPoint("BOTTOMRIGHT", -16, 14)
  win.nextBtn:SetScript("OnClick", function()
    itemsConfirmClear = false
    itemsPage = itemsPage + 1
    RefreshItemsManagerUI()
  end)

  win.pageBtn = CreateFrame("Button", nil, win)
  win.pageBtn:SetPoint("RIGHT", win.nextBtn, "LEFT", -8, 0)
  win.pageBtn:SetSize(88, 26)
  if win.pageBtn.RegisterForClicks then win.pageBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  win.pageBtn:SetScript("OnClick", function(_, mouseBtn)
    if mouseBtn == "RightButton" and itemsPage ~= 1 then
      itemsConfirmClear = false
      itemsPage = 1
      RefreshItemsManagerUI()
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

  win.prevBtn = MakeMgrButton(win, "< Prev", nil, 68, 26)
  win.prevBtn:SetPoint("RIGHT", win.pageBtn, "LEFT", -8, 0)
  win.prevBtn:SetScript("OnClick", function()
    itemsConfirmClear = false
    itemsPage = math.max(1, itemsPage - 1)
    RefreshItemsManagerUI()
  end)

  win:Hide()
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, "ReadyToWorkVendorItemsWindow")
  end
  itemsWin = win
  return win
end

function Vendor.IsSelling()
  return session ~= nil
end

function Vendor.OpenItemsManager(mode)
  local win = EnsureItemsManager()
  if not win then return nil end
  if Helper.Store and Helper.Store.EnsureVisit then Helper.Store.EnsureVisit() end
  if Helper.Manager and Helper.Manager.CloseAll then
    Helper.Manager.CloseAll("ReadyToWorkVendorItemsWindow")
  end
  local sw = _G.ReadyToWorkSettingsWindow
  win._openedOverSettings = (sw and sw:IsShown()) == true
  local nextMode = (mode == "bags" or mode == "preview" or mode == "log") and mode or "list"
  if nextMode ~= itemsMode then
    itemsPage = 1
    itemsSearch = ""
    if win.searchBox and win.searchBox.SetText then win.searchBox:SetText("") end
  end
  itemsMode = nextMode
  itemsLogFilter = "all"
  itemsConfirmClear = false
  win:SetFrameStrata(ITEMS_MANAGER_STRATA)
  win:Show()
  if win.Raise then win:Raise() end
  RefreshItemsManagerUI()
  return win
end

function Vendor.CloseItemsManager()
  if itemsWin and itemsWin:IsShown() then
    itemsWin._explicitClose = true
    itemsWin:Hide()
  end
end

function Vendor.RefreshItemsManager()
  RefreshItemsManagerUI()
end

Helper.Feature(function()
  local settings = Helper.db.vendor

  Helper.On("MERCHANT_SHOW", function()
    open = false
    if session then Finish("closed") end
    generation, startup = generation + 1, startup + 1
    addedThisVisit = {}
    -- (unconfirmed stacks are a single visit's question: a new vendor visit starts with a clean slate)
    uncertainStacks, uncertainLinks = {}, {}
    open = true
    repairCheck, buybackCheck = nil, nil
    itemInfoRetries = 0
    BuildButton()
    local skip = IsShiftKeyDown()
    local repair = settings.repair and not skip
    if (settings.enabled and not skip and not Vendor.clickOnly) or repair then
      local request = startup
      C_Timer.After(START_DELAY, function()
        if request ~= startup then return end
        -- (repairs first: a sale is confirmed by the bags, so the two don't get in each other's way)
        if repair then Vendor.Repair(false) end
        if settings.enabled and not skip and not Vendor.clickOnly then
          if repairCheck and C_Timer and C_Timer.After then
            C_Timer.After(0.25, function()
              if request == startup and open then Vendor.Start() end
            end)
          else
            Vendor.Start()
          end
        else
          Vendor.UpdateButton()
        end
      end)
    else
      Vendor.UpdateButton()
    end
  end)
  Helper.On("UPDATE_INVENTORY_DURABILITY", function() ConfirmRepair(false) end)
  Helper.On("MERCHANT_CLOSED", function()
    startup = startup + 1
    Finish("closed")
    open = false
    repairCheck, buybackCheck = nil, nil
    Vendor.UpdateButton()
  end)
  local function Observe()
    itemInfoRetries = 0
    Reconcile()
    if open and not session then Vendor.UpdateButton() end
    if itemsWin and itemsWin:IsShown() then RefreshItemsManagerUI() end
  end
  Helper.On("BAG_UPDATE_DELAYED", Observe)
  Helper.On("MERCHANT_UPDATE", Observe)
  local refreshPending
  Helper.On("GET_ITEM_INFO_RECEIVED", function(_, success)
    if success == false then return end
    local mgrShown = itemsWin and itemsWin:IsShown()
    if not open and not mgrShown then return end
    if open and itemInfoRetries >= 12 then return end
    if not refreshPending then
      refreshPending = true
      if open then itemInfoRetries = itemInfoRetries + 1 end
      C_Timer.After(0.15, function()
        refreshPending = nil
        if open then
          Reconcile()
          if not session then Vendor.UpdateButton() end
          if itemsWin and itemsWin:IsShown() then RefreshItemsManagerUI() end
        elseif itemsWin and itemsWin:IsShown() then
          RefreshItemsManagerUI()
        end
      end)
    end
  end)

  local function Blocked(addon, action)
    if addon == ADDON and type(action) == "string" and action:find("RepairAllItems", 1, true) then
      -- (asked again only by a click: the game wants its own repair button used)
      repairCheck, repairBlocked = nil, true
      Log("the game blocked " .. action)
      Helper.Print("The game wants its own repair button used: automatic repairs are paused until you log in again.")
    end
    if addon == ADDON and session and session.bulk and type(action) == "string" and action:find("SellAllJunkItems", 1, true) then
      session.bulk.blocked = true
      bulkBlocked = true
    end
    if addon == ADDON and session and session.pending
        and type(action) == "string" and action:find("UseContainerItem", 1, true) then
      session.pending.blocked = true
      Log("the game blocked " .. action)
    end
  end
  Helper.On("ADDON_ACTION_FORBIDDEN", Blocked)
  Helper.On("ADDON_ACTION_BLOCKED", Blocked)

  Helper.commands.vendor = function(word)
    local sub, rest = (word or ""):match("^(%S*)%s*(.-)$")
    if word == "total" then
      Helper.Print("Lifetime vendor earnings: " .. Helper.Money(settings.lifetime) .. "; repairs: "
        .. Helper.Money(settings.repairSpent or 0) .. (settings.repairGuildSpent and settings.repairGuildSpent > 0
          and (" (and " .. Helper.Money(settings.repairGuildSpent) .. " from guild funds)") or ""))
    elseif word == "now" then
      Vendor.SellNow()
    elseif word == "manage" or word == "items" or word == "list" then
      Vendor.OpenItemsManager()
    elseif word == "log" then
      local log = type(settings.log) == "table" and settings.log or {}
      if #log == 0 then
        print("|cff79cfffReadyToWork:|r No vendor log entries yet.")
      else
        print("|cff79cfffReadyToWork:|r Recent vendor activity:")
        for _, entry in ipairs(log) do
          print("  " .. Vendor.LogLine(entry))
        end
      end
      if Helper.ShowVendorHistory then Helper.ShowVendorHistory() end
    elseif word == "buyback" then
      Vendor.BuyBack()
    elseif sub == "chat" then
      settings.reportChat = rest == "on" or (rest ~= "off" and not settings.reportChat)
      Helper.Print(settings.reportChat and "Vendor chat reports are on." or "Vendor chat reports are off.")
    elseif sub == "repair" then
      local option, state = rest:match("^(%S*)%s*(.-)$")
      if rest == "now" then
        Vendor.Repair(true)
      elseif option == "guild" then
        settings.repairGuild = state == "on" or (state ~= "off" and not settings.repairGuild)
        Helper.Print(settings.repairGuild and "Repairs use guild funds when the guild bank allows it." or "Repairs use your own gold.")
      else
        settings.repair = rest == "on" or (rest ~= "off" and not settings.repair)
        Helper.Print(settings.repair and "Repairing at vendors is on." or "Repairing at vendors is off.")
      end
    elseif sub == "" or sub == "on" or sub == "off" then
      if not Helper.Toggle(settings, word, "Selling gray items at vendors is") then
        startup = startup + 1
        if session and not session.byClick then
          session.cancelled = true
          Step()
        end
        Vendor.UpdateButton()
      end
    else
      Helper.Print("Usage: /rtw vendor [on|off|now|manage|log|total|buyback|repair]")
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw vendor [on|off|now|manage|log|total|buyback] - sell junk and included items when a vendor opens (hold Shift to skip once)"
  Helper.help[#Helper.help + 1] = "/rtw vendor repair [on|off|now|guild on|guild off] - repair at vendors"
end)
