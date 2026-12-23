-- Zero-loss Mailbox helper:
--   * Collects gold even with full bags (Blizzard's Open All refuses at 0 free slots).
--   * Collects item attachments while honoring a configurable free-bag-slot reserve, skipping CoD,
--     GM mail, and failed/Unique items cleanly.
--   * Adds an Alts & Recent recipient dropdown beside SendMailNameEditBox.
--   * NEVER calls DeleteInboxItem, ReturnInboxItem, GetInboxText, or SendMail.

local _, Helper = ...

local Mail = {}
Helper.Mailbox = Mail

local MAX_ATTACHMENTS = 16
local STEP_DELAY = 0.15
local COMMAND_TIMEOUT = 2.5
local MONEY_SETTLE_DELAY = 1.5
local MAX_RECENT = 10

local settings
local open = false
local running = nil          -- "gold" | "all" | nil
local mailIndex, attachIndex = 1, MAX_ATTACHMENTS
local lastInboxCount, waitUntil = 0, 0
local failedItems, failedSlots = {}, {}
local startMoney, itemsTaken = 0, 0
local startInboxGold, moneyBeforeLastTake, settleMoneyUntil = 0, 0, nil
local tookMoney, moneyUpdatedSinceLastTake, lastMoneyTakeFailed = false, false, false
local pendingTake, stoppedForSpace, disabledBlizzBtn = nil, false, false
local settledStaleMoneyKey = nil
local lastAttemptedRecipient = nil

local driver = CreateFrame("Frame")
local mailBar, altButton
local hookedSendMail, hookedFrames = false, {}
local UpdateUI

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local function Read(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, value = pcall(func, ...)
  if ok then return Plain(value) end
end

local function FreeSlots()
  return Helper.FreeSlots and Helper.FreeSlots() or 0
end

local function Wipe(t)
  for k in pairs(t) do t[k] = nil end
end

local function HasAttachment(index, slot)
  if type(HasInboxItem) == "function" and Read(HasInboxItem, index, slot) == false then
    return false
  end
  if type(GetInboxItem) ~= "function" then
    return false
  end
  local ok, name, itemID, _, count, _, _, isCurrency = pcall(GetInboxItem, index, slot)
  if not ok then return false end
  name, itemID, count, isCurrency = Plain(name), Plain(itemID), Plain(count), Plain(isCurrency)
  if name == nil and itemID == nil then
    return false
  end
  return true, tonumber(itemID), tonumber(count) or 1, isCurrency == true
end

function Mail.Summary()
  local summary = {
    gold = 0, items = 0, stacks = 0, mails = 0,
    codSkipped = 0, gmSkipped = 0, hasCurrency = false,
  }
  local total = Read(GetInboxNumItems) or 0
  for index = 1, total do
    if type(GetInboxHeaderInfo) == "function" then
      local ok, _, _, _, _, rawMoney, rawCod, _, rawItemCount, _, _, _, _, rawIsGM = pcall(GetInboxHeaderInfo, index)
      local secretCod = issecretvalue and issecretvalue(rawCod)
      local secretGM = issecretvalue and issecretvalue(rawIsGM)
      local money, cod, itemCount, isGM = Plain(rawMoney), Plain(rawCod), Plain(rawItemCount), Plain(rawIsGM)
      if ok then
        if secretGM or isGM == true then
          summary.gmSkipped = summary.gmSkipped + 1
        elseif secretCod or (cod ~= nil and (type(cod) ~= "number" or cod > 0)) then
          summary.codSkipped = summary.codSkipped + 1
        else
          local m = math.max(0, tonumber(money) or 0)
          local c = math.max(0, tonumber(itemCount) or 0)
          if m > 0 or c > 0 then
            summary.mails = summary.mails + 1
          end
          summary.gold = summary.gold + m
          if c > 0 then
            for slot = 1, MAX_ATTACHMENTS do
              local has, _, qty, isCur = HasAttachment(index, slot)
              if has then
                summary.stacks = summary.stacks + 1
                summary.items = summary.items + (qty or 1)
                if isCur then summary.hasCurrency = true end
              end
            end
          end
        end
      end
    end
  end
  return summary
end

function Mail.IsOpen()
  return open == true
end

function Mail.IsRunning()
  return running
end

local function PendingHeaderCleared(take)
  local nowCount = Read(GetInboxNumItems) or 0
  if nowCount < (take.inboxCount or 0) then return true end
  if take.kind == "money" then
    if type(GetInboxHeaderInfo) == "function" then
      local ok, _, _, _, _, money = pcall(GetInboxHeaderInfo, take.mailIndex)
      if ok then
        local curCopper = math.max(0, tonumber(Plain(money)) or 0)
        local stillHasMoney = curCopper > 0
          or (C_Mail and type(C_Mail.HasInboxMoney) == "function" and Read(C_Mail.HasInboxMoney, take.mailIndex) == true)
        if ((take.copper or 0) > 0 and curCopper < take.copper) or not stillHasMoney then
          return true
        end
      end
    end
    return false
  end
  if take.kind == "item" then
    local has, curID = HasAttachment(take.mailIndex, take.slot)
    return not has or (take.itemID and curID ~= take.itemID)
  end
  return true
end

local function PendingState(take, now)
  if take.failed then return "failed" end
  if take.succeeded then
    if PendingHeaderCleared(take) or (now - (take.at or now)) >= STEP_DELAY then
      return "done", take.kind == "money" and (take.copper or 0) or (take.count or 1)
    end
    return "wait"
  end
  if C_Mail and type(C_Mail.IsCommandPending) == "function" and Read(C_Mail.IsCommandPending) == true then
    if (now - (take.at or now)) < COMMAND_TIMEOUT then return "wait" end
    return "failed"
  end
  local nowCount = Read(GetInboxNumItems) or 0
  if take.kind == "money" then
    if nowCount < take.inboxCount then
      return "done", take.copper or 0
    end
    if type(GetInboxHeaderInfo) == "function" then
      local ok, _, _, _, _, money = pcall(GetInboxHeaderInfo, take.mailIndex)
      if ok then
        local curCopper = math.max(0, tonumber(Plain(money)) or 0)
        local stillHasMoney = curCopper > 0
          or (C_Mail and type(C_Mail.HasInboxMoney) == "function" and Read(C_Mail.HasInboxMoney, take.mailIndex) == true)
        if (take.copper or 0) > 0 and curCopper < take.copper then
          return "done", take.copper - curCopper
        end
        if not stillHasMoney then
          return "done", take.copper or 0
        end
      end
    end
    if (now - (take.at or now)) < COMMAND_TIMEOUT then return "wait" end
    return "failed"
  end
  if take.kind == "item" then
    if nowCount < take.inboxCount then
      return "done", take.count or 1
    end
    local has, curID = HasAttachment(take.mailIndex, take.slot)
    if not has or (take.itemID and curID ~= take.itemID) then
      return "done", take.count or 1
    end
    if (now - (take.at or now)) < COMMAND_TIMEOUT then return "wait" end
    return "failed"
  end
  return "done", 0
end

local function SettlePending(now, force)
  if not pendingTake then return true end
  local state, amount = PendingState(pendingTake, now)
  if state == "wait" and not force then return false end
  local done = pendingTake
  pendingTake = nil
  if state == "done" then
    if done.kind == "item" then
      itemsTaken = itemsTaken + (amount or 1)
    elseif done.succeeded and done.kind == "money" and not PendingHeaderCleared(done) then
      settledStaleMoneyKey = done.slotKey
    end
  else
    if done.kind == "money" then
      lastMoneyTakeFailed = true
    end
    if done.slotKey then
      failedSlots[done.slotKey] = true
    end
  end
  return true
end

local function CurrentPlayerNameAndRealm()
  local name = Helper.PlayerFullName and Helper.PlayerFullName() or Read(UnitName, "player")
  local realm = Read(GetRealmName)
  return name, realm
end

local function FormatAltTarget(info, myRealm)
  if not info or type(info.name) ~= "string" or info.name == "" then return nil end
  if type(info.realm) == "string" and info.realm ~= "" and type(myRealm) == "string" and myRealm ~= "" and info.realm ~= myRealm then
    return info.name .. "-" .. info.realm:gsub("%s+", ""), true
  end
  return info.name, false
end

local function ColorName(name, classFile)
  local colors = _G.RAID_CLASS_COLORS
  local c = type(colors) == "table" and classFile and colors[classFile]
  if c and type(c.colorStr) == "string" then
    return "|c" .. c.colorStr .. name .. "|r"
  end
  return name
end

function Mail.Recipients()
  local myName, myRealm = CurrentPlayerNameAndRealm()
  local alts, recent = {}, {}
  local seen = {}
  if type(myName) == "string" and myName ~= "" then
    seen[myName:lower()] = true
    if type(myRealm) == "string" and myRealm ~= "" then
      seen[(myName .. "-" .. myRealm:gsub("%s+", "")):lower()] = true
    end
  end
  local myFaction = Read(UnitFactionGroup, "player")
  for _, info in ipairs(Helper.Characters and Helper.Characters.List() or {}) do
    local sameFaction = (type(myFaction) ~= "string" or myFaction == "" or type(info.faction) ~= "string" or info.faction == "" or info.faction == myFaction)
    local target, crossRealm = nil, false
    if sameFaction then
      target, crossRealm = FormatAltTarget(info, myRealm)
    end
    if target and not seen[target:lower()] then
      seen[target:lower()] = true
      if not crossRealm and info.name then seen[info.name:lower()] = true end
      local detail = {}
      if type(info.level) == "number" and info.level > 0 then detail[#detail + 1] = tostring(info.level) end
      if type(info.className) == "string" and info.className ~= "" then detail[#detail + 1] = info.className end
      if crossRealm and type(info.realm) == "string" and info.realm ~= "" then detail[#detail + 1] = info.realm end
      local label = ColorName(target, info.class)
      if #detail > 0 then
        label = label .. "  |cff999999(" .. table.concat(detail, " ") .. ")|r"
      end
      alts[#alts + 1] = { target = target, label = label, crossRealm = crossRealm }
    end
  end
  for _, name in ipairs(settings and settings.recent or {}) do
    if type(name) == "string" and name ~= "" and not seen[name:lower()] then
      seen[name:lower()] = true
      recent[#recent + 1] = name
    end
  end
  return alts, recent
end

function Mail.FillRecipient(target)
  if type(target) ~= "string" or target == "" then return false end
  local box = _G.SendMailNameEditBox
  if not box or type(box.SetText) ~= "function" then return false end
  box:SetText(target)
  if type(_G.SendMailFrame_CanSend) == "function" then
    pcall(_G.SendMailFrame_CanSend)
  end
  local subj = _G.SendMailSubjectEditBox
  if subj and type(subj.GetText) == "function" and (subj:GetText() or "") == "" and type(subj.SetFocus) == "function" then
    subj:SetFocus()
  end
  return true
end

local function RecordRecent(target)
  if not settings then return end
  local clean = type(target) == "string" and target:match("^%s*(.-)%s*$") or ""
  if clean == "" then return end
  local myName, myRealm = CurrentPlayerNameAndRealm()
  local lower = clean:lower()
  if type(myName) == "string" and lower == myName:lower() then return end
  if type(myName) == "string" and type(myRealm) == "string" and myRealm ~= "" then
    if lower == (myName .. "-" .. myRealm:gsub("%s+", "")):lower() then return end
  end
  if type(settings.recent) ~= "table" then settings.recent = {} end
  local list = settings.recent
  for i = #list, 1, -1 do
    if type(list[i]) ~= "string" or list[i]:lower() == lower then
      table.remove(list, i)
    end
  end
  table.insert(list, 1, clean)
  while #list > MAX_RECENT do
    table.remove(list)
  end
end

function Mail.RemoveRecent(target)
  if not settings or type(settings.recent) ~= "table" or type(target) ~= "string" then
    return false
  end
  local lower = target:match("^%s*(.-)%s*$"):lower()
  if lower == "" then return false end
  local removed = false
  for i = #settings.recent, 1, -1 do
    local entry = settings.recent[i]
    if type(entry) ~= "string" or entry:lower() == lower then
      table.remove(settings.recent, i)
      removed = true
    end
  end
  if removed then UpdateUI() end
  return removed
end

function Mail.Favorites()
  local out = {}
  for _, name in ipairs(type(settings and settings.favorites) == "table" and settings.favorites or {}) do
    if type(name) == "string" and name ~= "" then out[#out + 1] = name end
  end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

function Mail.IsFavorite(target)
  if not (settings and type(settings.favorites) == "table" and type(target) == "string") then return false end
  local lower = target:match("^%s*(.-)%s*$"):lower()
  if lower == "" then return false end
  for _, name in ipairs(settings.favorites) do
    if type(name) == "string" and name:lower() == lower then return true end
  end
  return false
end

function Mail.AddFavorite(target)
  if not settings or type(target) ~= "string" then return false end
  local clean = target:match("^%s*(.-)%s*$") or ""
  if clean == "" then return false end
  local lower = clean:lower()
  local function apply()
    if type(settings.favorites) ~= "table" then settings.favorites = {} end
    for _, existing in ipairs(settings.favorites) do
      if type(existing) == "string" and existing:lower() == lower then return end
    end
    settings.favorites[#settings.favorites + 1] = clean
  end
  if Helper.Store and Helper.Store.Edit then
    Helper.Store.Edit("mailbox", "Add favorite recipient", apply)
  else
    apply()
  end
  UpdateUI()
  if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
  return true
end

function Mail.RemoveFavorite(target)
  if not (settings and type(settings.favorites) == "table" and type(target) == "string") then return false end
  local lower = target:match("^%s*(.-)%s*$"):lower()
  if lower == "" then return false end
  local removed = false
  local function apply()
    for i = #settings.favorites, 1, -1 do
      local entry = settings.favorites[i]
      if type(entry) ~= "string" or entry:lower() == lower then
        table.remove(settings.favorites, i)
        removed = true
      end
    end
  end
  if Helper.Store and Helper.Store.Edit then
    Helper.Store.Edit("mailbox", "Remove favorite recipient", apply)
  else
    apply()
  end
  if removed then
    UpdateUI()
    if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
  end
  return removed
end

local function MakeBarButton(parent, name, text, style)
  local W = Helper.Widgets
  if W and W.Surface and W.Highlight and W.Font and W.Style then
    local b = CreateFrame("Button", name, parent)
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
  local b = CreateFrame("Button", name, parent, "UIPanelButtonTemplate")
  b:SetText(text)
  return b
end

UpdateUI = function()
  local enabled = settings and settings.enabled == true
  if mailBar then
    local inboxShown = not _G.InboxFrame or not _G.InboxFrame.IsShown or _G.InboxFrame:IsShown()
    local showBar = open and enabled and inboxShown
    mailBar:SetShown(showBar)
    if showBar then
      if running then
        mailBar.status:SetText(running == "gold" and "Collecting gold..." or "Collecting mail...")
        mailBar.allBtn:SetText(running == "all" and "Stop" or "Collect all")
        mailBar.goldBtn:SetText(running == "gold" and "Stop" or "Gold only")
        if mailBar.allBtn.SetEnabled then mailBar.allBtn:SetEnabled(running == "all") end
        if mailBar.goldBtn.SetEnabled then mailBar.goldBtn:SetEnabled(running == "gold") end
      else
        local sum = Mail.Summary()
        local statusParts = {}
        if sum.gold > 0 then statusParts[#statusParts + 1] = Helper.Money(sum.gold) end
        if sum.stacks > 0 then
          statusParts[#statusParts + 1] = ("%d %s"):format(sum.stacks, sum.stacks == 1 and "stack" or "stacks")
        end
        local line
        if #statusParts > 0 then
          line = "Inbox: " .. table.concat(statusParts, " · ")
        elseif sum.codSkipped > 0 or sum.gmSkipped > 0 then
          line = "Only CoD/GM mail waiting"
        else
          line = "No gold or items waiting"
        end
        if sum.codSkipped > 0 and #statusParts > 0 then
          line = line .. (" (%d CoD skipped)"):format(sum.codSkipped)
        end
        mailBar.status:SetText(line)
        mailBar.allBtn:SetText("Collect all")
        mailBar.goldBtn:SetText("Gold only")
        local canAll = sum.gold > 0 or sum.stacks > 0
        local canGold = sum.gold > 0
        if mailBar.allBtn.SetEnabled then mailBar.allBtn:SetEnabled(canAll) end
        if mailBar.goldBtn.SetEnabled then mailBar.goldBtn:SetEnabled(canGold) end
        if mailBar.allBtn.SetAlpha then mailBar.allBtn:SetAlpha(canAll and 1 or .45) end
        if mailBar.goldBtn.SetAlpha then mailBar.goldBtn:SetAlpha(canGold and 1 or .45) end
      end
      if running then
        if mailBar.allBtn.SetAlpha then mailBar.allBtn:SetAlpha(running == "all" and 1 or .45) end
        if mailBar.goldBtn.SetAlpha then mailBar.goldBtn:SetAlpha(running == "gold" and 1 or .45) end
      end
    end
  end
  if altButton then
    local sendShown = _G.SendMailFrame and _G.SendMailFrame.IsShown and _G.SendMailFrame:IsShown()
    altButton:SetShown(open and enabled and settings.altPicker ~= false and sendShown == true)
  end
end

local function OpenRecipientMenu(anchor)
  if type(InCombatLockdown) == "function" and InCombatLockdown() then return end
  local alts, recent = Mail.Recipients()
  if _G.MenuUtil and _G.MenuUtil.CreateContextMenu then
    _G.MenuUtil.CreateContextMenu(anchor, function(_, root)
      local favs = Mail.Favorites()
      if #favs == 0 and #alts == 0 and #recent == 0 then
        root:CreateTitle("No alts or recent recipients yet")
        if Mail.OpenManager then
          if root.CreateDivider then root:CreateDivider() end
          root:CreateButton("Manage recipients...", function() Mail.OpenManager() end)
        end
        return
      end
      if #favs > 0 then
        root:CreateTitle("Favorites")
        for _, name in ipairs(favs) do
          local target = name
          root:CreateButton(target, function() Mail.FillRecipient(target) end)
        end
      end
      if #alts > 0 then
        if #favs > 0 and root.CreateDivider then root:CreateDivider() end
        root:CreateTitle("Characters")
        for _, entry in ipairs(alts) do
          local target = entry.target
          root:CreateButton(entry.label, function() Mail.FillRecipient(target) end)
        end
      end
      if #recent > 0 then
        if (#favs > 0 or #alts > 0) and root.CreateDivider then root:CreateDivider() end
        root:CreateTitle("Recent")
        for _, name in ipairs(recent) do
          local target = name
          root:CreateButton(target, function() Mail.FillRecipient(target) end)
        end
        if root.CreateDivider then root:CreateDivider() end
        root:CreateButton("Clear recent", function()
          local clear = function()
            if settings then settings.recent = {} end
          end
          if Helper.Store and Helper.Store.Edit then
            Helper.Store.Edit("mailbox", "Clear recent recipients", clear)
          else
            clear()
          end
          UpdateUI()
          if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
        end)
      end
      if Mail.OpenManager then
        if root.CreateDivider then root:CreateDivider() end
        root:CreateButton("Manage recipients...", function() Mail.OpenManager() end)
      end
    end)
    return
  end
  local first = alts[1] and alts[1].target or recent[1]
  if first then Mail.FillRecipient(first) end
end

local function HookFrameVisibility(target)
  if not target or hookedFrames[target] or type(target.HookScript) ~= "function" then return end
  hookedFrames[target] = true
  pcall(target.HookScript, target, "OnShow", UpdateUI)
  pcall(target.HookScript, target, "OnHide", UpdateUI)
end

local function EnsureUI()
  if not mailBar and _G.MailFrame then
    local host = _G.InboxFrame or _G.MailFrame
    mailBar = CreateFrame("Frame", "ReadyToWorkMailBar", host)
    mailBar:SetPoint("TOPLEFT", _G.MailFrame, "BOTTOMLEFT", 2, -36)
    mailBar:SetPoint("TOPRIGHT", _G.MailFrame, "BOTTOMRIGHT", -2, -36)
    mailBar:SetHeight(34)
    local W = Helper.Widgets
    if W and W.Surface and W.Font then
      W.Shadow(mailBar, 12, .45)
      mailBar.bg, mailBar.border = W.Surface(mailBar, "md", W.colors.window, W.colors.borderStrong, "BACKGROUND", -2)
      mailBar.status = W.Font(mailBar, "small")
    else
      mailBar.status = mailBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    end
    mailBar.status:SetPoint("LEFT", 12, 0)
    mailBar.status:SetPoint("RIGHT", -180, 0)
    if mailBar.status.SetJustifyH then mailBar.status:SetJustifyH("LEFT") end
    if mailBar.status.SetWordWrap then mailBar.status:SetWordWrap(false) end

    mailBar.allBtn = MakeBarButton(mailBar, "ReadyToWorkMailCollectAllButton", "Collect all", "primary")
    mailBar.allBtn:SetSize(84, 24)
    mailBar.allBtn:SetPoint("RIGHT", -6, 0)
    if mailBar.allBtn.SetMotionScriptsWhileDisabled then mailBar.allBtn:SetMotionScriptsWhileDisabled(true) end
    mailBar.allBtn:SetScript("OnClick", function() Mail.Collect("all") end)
    mailBar.allBtn:SetScript("OnEnter", function(self)
      if not _G.GameTooltip then return end
      _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      _G.GameTooltip:SetText("Collect all mail", 1, 1, 1)
      _G.GameTooltip:AddLine("Takes all gold (even when bags are full) and item attachments until bags hit your free-slot reserve. Skips CoD and GM mail and never deletes letters.", nil, nil, nil, true)
      _G.GameTooltip:Show()
    end)
    mailBar.allBtn:SetScript("OnLeave", function(self)
      if _G.GameTooltip and _G.GameTooltip.IsOwned and _G.GameTooltip:IsOwned(self) then _G.GameTooltip:Hide() end
    end)

    mailBar.goldBtn = MakeBarButton(mailBar, "ReadyToWorkMailCollectGoldButton", "Gold only", nil)
    mailBar.goldBtn:SetSize(78, 24)
    mailBar.goldBtn:SetPoint("RIGHT", mailBar.allBtn, "LEFT", -6, 0)
    if mailBar.goldBtn.SetMotionScriptsWhileDisabled then mailBar.goldBtn:SetMotionScriptsWhileDisabled(true) end
    mailBar.goldBtn:SetScript("OnClick", function() Mail.Collect("gold") end)
    mailBar.goldBtn:SetScript("OnEnter", function(self)
      if not _G.GameTooltip then return end
      _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      _G.GameTooltip:SetText("Collect gold only", 1, 1, 1)
      _G.GameTooltip:AddLine("Collects gold from all non-CoD mails without taking item attachments. Works even with 0 free bag slots.", nil, nil, nil, true)
      _G.GameTooltip:Show()
    end)
    mailBar.goldBtn:SetScript("OnLeave", function(self)
      if _G.GameTooltip and _G.GameTooltip.IsOwned and _G.GameTooltip:IsOwned(self) then _G.GameTooltip:Hide() end
    end)

    HookFrameVisibility(_G.InboxFrame)
    if _G.InboxFrame and type(_G.InboxFrame.HookScript) == "function" then
      pcall(_G.InboxFrame.HookScript, _G.InboxFrame, "OnHide", function()
        if running then Mail.Stop(true) end
      end)
    end
  end

  if not altButton and _G.SendMailFrame and _G.SendMailNameEditBox then
    local W = Helper.Widgets
    local restFill = { .10, .38, .28, .92 }
    local restBorder = { .24, .90, .66, .85 }
    local hoverFill = { .14, .48, .35, 1 }
    local hoverBorder = { .34, .96, .74, 1 }
    altButton = CreateFrame("Button", "ReadyToWorkMailRecipientButton", _G.SendMailFrame)
    altButton:SetSize(22, 20)
    altButton:SetPoint("LEFT", _G.SendMailNameEditBox, "RIGHT", 1, 1)
    if W and W.Surface and W.Highlight and W.Glyph then
      altButton.bg, altButton.border = W.Surface(altButton, "md", restFill, restBorder)
      W.Highlight(altButton, "md")
      altButton.glyph = W.Glyph(altButton, "icon_chevron.png", 12, { .94, 1, .97, 1 })
      altButton.glyph:SetPoint("CENTER")
    end
    altButton:SetScript("OnClick", function(self) OpenRecipientMenu(self) end)
    altButton:SetScript("OnEnter", function(self)
      if W and W.SetColor and self.bg and self.border then
        W.SetColor(self.bg, unpack(hoverFill))
        W.SetColor(self.border, unpack(hoverBorder))
      end
      if not _G.GameTooltip then return end
      _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      _G.GameTooltip:SetText("Alts & recent recipients", 1, 1, 1)
      _G.GameTooltip:AddLine("Click to pick one of your characters or a recent mail recipient.", nil, nil, nil, true)
      _G.GameTooltip:Show()
    end)
    altButton:SetScript("OnLeave", function(self)
      if W and W.SetColor and self.bg and self.border then
        W.SetColor(self.bg, unpack(restFill))
        W.SetColor(self.border, unpack(restBorder))
      end
      if _G.GameTooltip and _G.GameTooltip.IsOwned and _G.GameTooltip:IsOwned(self) then _G.GameTooltip:Hide() end
    end)
    HookFrameVisibility(_G.SendMailFrame)
  end
end

local function BlizzardOpenAllButton()
  local inbox = _G.InboxFrame
  local btn = type(inbox) == "table" and inbox.OpenAllMail
  if type(btn) == "table" then return btn end
  if type(_G.OpenAllMail) == "table" then return _G.OpenAllMail end
end

local function IsBlizzardOpeningAll(blizzBtn)
  if not blizzBtn then return false end
  if blizzBtn.timeUntilNextRetrieval ~= nil then return true end
  if type(blizzBtn.IsEventRegistered) == "function"
      and Read(blizzBtn.IsEventRegistered, blizzBtn, "MAIL_OPEN_ALL_CANCELED") == true then
    return true
  end
  local openingText = _G.OPEN_ALL_MAIL_BUTTON_OPENING
  if type(openingText) == "string" and openingText ~= ""
      and type(blizzBtn.GetText) == "function"
      and Read(blizzBtn.GetText, blizzBtn) == openingText then
    return true
  end
  return false
end

function Mail.Stop(cancelled)
  if not running then return end
  SettlePending(Read(GetTime) or 0, true)
  local finishedMode = running
  local spacePaused = stoppedForSpace
  running = nil
  pendingTake = nil
  settledStaleMoneyKey = nil
  stoppedForSpace = false
  driver:SetScript("OnUpdate", nil)
  if C_Mail and type(C_Mail.SetOpeningAll) == "function" then
    pcall(C_Mail.SetOpeningAll, false)
  end
  if disabledBlizzBtn then
    disabledBlizzBtn = false
    local blizzBtn = BlizzardOpenAllButton()
    if blizzBtn and type(blizzBtn.Enable) == "function" then
      pcall(blizzBtn.Enable, blizzBtn)
    end
    if type(_G.InboxFrame_Update) == "function" then
      pcall(_G.InboxFrame_Update)
    end
  end
  local curMoney = Read(GetMoney) or startMoney
  local reportedGold = math.max(0, curMoney - startMoney)
  local reportedItems = itemsTaken
  startInboxGold, moneyBeforeLastTake, settleMoneyUntil, itemsTaken = 0, 0, nil, 0
  tookMoney, moneyUpdatedSinceLastTake, lastMoneyTakeFailed = false, false, false
  if settings and settings.reportChat ~= false and not (Helper.ChatMuted and Helper.ChatMuted()) then
    local parts = {}
    if reportedGold > 0 then parts[#parts + 1] = Helper.Money(reportedGold) end
    if reportedItems > 0 then
      parts[#parts + 1] = ("%d %s"):format(reportedItems, reportedItems == 1 and "item" or "items")
    end
    local suffix = ""
    if finishedMode == "all" and spacePaused then
      local keep = settings.keepFree or 0
      suffix = keep > 0
        and (" (kept %d free bag %s — remaining items left in inbox)"):format(keep, keep == 1 and "slot" or "slots")
        or " (bags full — remaining items left in inbox)"
    end
    if #parts > 0 then
      Helper.Print("Collected " .. table.concat(parts, " and ") .. suffix .. ".")
    elseif spacePaused and not cancelled then
      Helper.Print("Not enough free bag slots to collect mail attachments.")
    end
  end
  UpdateUI()
  if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
end

local function Step()
  if not running or not open or not (settings and settings.enabled) then
    Mail.Stop(true)
    return
  end
  local now = Read(GetTime) or 0
  if now < waitUntil then return end
  if pendingTake and not SettlePending(now, false) then
    waitUntil = now + 0.05
    return
  end
  local total = Read(GetInboxNumItems) or 0
  if total ~= lastInboxCount then
    lastInboxCount = total
    mailIndex = 1
    attachIndex = MAX_ATTACHMENTS
    settledStaleMoneyKey = nil
  end
  while mailIndex <= total do
    local ok, _, _, sender, subject, rawMoney, rawCod, rawDaysLeft, itemCount, _, _, _, _, rawIsGM = pcall(GetInboxHeaderInfo, mailIndex)
    local secretCod = issecretvalue and issecretvalue(rawCod)
    local secretGM = issecretvalue and issecretvalue(rawIsGM)
    local money, cod, daysLeft, isGM
    sender, subject, money, cod, daysLeft, itemCount, isGM = Plain(sender), Plain(subject), Plain(rawMoney), Plain(rawCod), Plain(rawDaysLeft), Plain(itemCount), Plain(rawIsGM)
    local mailSig = ("%s\0%s\0%s\0%s\0%d"):format(
      tostring(sender or ""), tostring(subject or ""), tostring(tonumber(money) or 0),
      tostring(daysLeft or ""), mailIndex)
    if not ok or secretGM or isGM == true or secretCod or (cod ~= nil and (type(cod) ~= "number" or cod > 0)) then
      mailIndex = mailIndex + 1
      attachIndex = MAX_ATTACHMENTS
    else
      local copper = tonumber(money) or 0
      local hasMoney = copper > 0
        or (C_Mail and type(C_Mail.HasInboxMoney) == "function" and Read(C_Mail.HasInboxMoney, mailIndex) == true)
      local moneyKey = mailSig .. ":money"
      if hasMoney and moneyKey ~= settledStaleMoneyKey and not failedSlots[moneyKey] and type(TakeInboxMoney) == "function" then
        settleMoneyUntil = nil
        tookMoney = true
        moneyUpdatedSinceLastTake = false
        lastMoneyTakeFailed = false
        moneyBeforeLastTake = Read(GetMoney) or startMoney
        pendingTake = {
          kind = "money", mailIndex = mailIndex, slotKey = moneyKey,
          copper = copper, inboxCount = total, at = now,
        }
        waitUntil = now + STEP_DELAY
        pcall(TakeInboxMoney, mailIndex)
        UpdateUI()
        return
      end
      if running == "all" and (tonumber(itemCount) or 0) > 0 and type(TakeInboxItem) == "function" then
        while attachIndex >= 1 do
          local slot = attachIndex
          attachIndex = attachIndex - 1
          local slotKey = mailSig .. ":" .. slot
          if not failedSlots[slotKey] then
            local has, itemID, qty, isCur = HasAttachment(mailIndex, slot)
            if has and not (not isCur and itemID and failedItems[itemID]) then
              local keep = tonumber(settings.keepFree) or 0
              if keep ~= keep or keep < 0 then keep = 0 end
              if isCur or FreeSlots() > keep then
                settleMoneyUntil = nil
                pendingTake = {
                  kind = "item", mailIndex = mailIndex, slot = slot, slotKey = slotKey,
                  itemID = itemID, count = qty or 1, inboxCount = total, at = now,
                }
                waitUntil = now + STEP_DELAY
                pcall(TakeInboxItem, mailIndex, slot)
                UpdateUI()
                return
              else
                stoppedForSpace = true
              end
            end
          end
        end
      end
      mailIndex = mailIndex + 1
      attachIndex = MAX_ATTACHMENTS
    end
  end
  local endSummary = Mail.Summary()
  local expectedDelta = math.max(0, startInboxGold - endSummary.gold)
  local curMoney = Read(GetMoney) or startMoney
  local walletDelta = math.max(0, curMoney - startMoney)
  local waitingForMoney = tookMoney and not lastMoneyTakeFailed and (
    (expectedDelta > 0 and walletDelta < expectedDelta)
    or (not moneyUpdatedSinceLastTake and curMoney <= moneyBeforeLastTake)
  )
  if waitingForMoney then
    if not settleMoneyUntil then
      settleMoneyUntil = now + MONEY_SETTLE_DELAY
    end
    if now < settleMoneyUntil then
      waitUntil = now + 0.05
      return
    end
  end
  Mail.Stop(false)
end

function Mail.Collect(mode)
  mode = mode == "gold" and "gold" or "all"
  if running then
    Mail.Stop(true)
    return false
  end
  if not open or not (settings and settings.enabled) then
    return false
  end
  if C_Mail and type(C_Mail.IsCommandPending) == "function" and Read(C_Mail.IsCommandPending) == true then
    return false
  end
  local blizzBtn = BlizzardOpenAllButton()
  if IsBlizzardOpeningAll(blizzBtn) then
    return false
  end
  local sum = Mail.Summary()
  if mode == "gold" and sum.gold <= 0 then return false end
  if mode == "all" and sum.gold <= 0 and sum.stacks <= 0 then return false end
  local keep = tonumber(settings.keepFree) or 0
  if keep ~= keep or keep < 0 then keep = 0 end
  if mode == "all" and sum.gold <= 0 and not sum.hasCurrency and FreeSlots() <= keep then
    Helper.Print(keep > 0
      and ("Free more than %d bag %s first, or lower Keep free bag slots."):format(keep, keep == 1 and "slot" or "slots")
      or "Free at least one bag slot first.")
    return false
  end
  if blizzBtn and type(blizzBtn.IsEnabled) == "function" and blizzBtn:IsEnabled() and type(blizzBtn.Disable) == "function" then
    pcall(blizzBtn.Disable, blizzBtn)
    disabledBlizzBtn = true
  end
  if C_Mail and type(C_Mail.SetOpeningAll) == "function" then
    pcall(C_Mail.SetOpeningAll, true)
  end
  running = mode
  mailIndex = 1
  attachIndex = MAX_ATTACHMENTS
  lastInboxCount = Read(GetInboxNumItems) or 0
  waitUntil = 0
  Wipe(failedItems)
  Wipe(failedSlots)
  startMoney = Read(GetMoney) or 0
  startInboxGold = sum.gold
  moneyBeforeLastTake = startMoney
  settleMoneyUntil, itemsTaken = nil, 0
  tookMoney, moneyUpdatedSinceLastTake, lastMoneyTakeFailed = false, false, false
  pendingTake = nil
  settledStaleMoneyKey = nil
  stoppedForSpace = false
  driver:SetScript("OnUpdate", function() Step() end)
  Step()
  return true
end

function Mail.Apply()
  if not settings or not settings.enabled then
    Mail.Stop(true)
  end
  UpdateUI()
end

Helper.Feature(function()
  settings = Helper.db.mailbox
  if type(settings.keepFree) ~= "number" or settings.keepFree ~= settings.keepFree
      or settings.keepFree < 0 or settings.keepFree == math.huge then
    settings.keepFree = 0
  else
    settings.keepFree = math.min(10, math.floor(settings.keepFree))
  end
  if type(settings.recent) ~= "table" then settings.recent = {} end

  if not hookedSendMail and type(_G.SendMail) == "function" and type(hooksecurefunc) == "function" then
    hookedSendMail = true
    hooksecurefunc("SendMail", function(recipient)
      local clean = Plain(recipient)
      if type(clean) == "string" and clean ~= "" then
        lastAttemptedRecipient = clean
      end
    end)
  end

  Helper.On("MAIL_SHOW", function()
    open = true
    EnsureUI()
    UpdateUI()
    if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
  end)

  Helper.On("MAIL_SUCCESS", function()
    if pendingTake then
      pendingTake.succeeded = true
      if running and PendingHeaderCleared(pendingTake) then
        waitUntil = 0
        Step()
      end
    end
  end)

  Helper.On("MAIL_INBOX_UPDATE", function()
    if open then UpdateUI() end
    if running and pendingTake and pendingTake.succeeded and PendingHeaderCleared(pendingTake) then
      waitUntil = 0
      Step()
    end
  end)

  Helper.On("PLAYER_MONEY", function()
    if running then
      moneyUpdatedSinceLastTake = true
      if settleMoneyUntil then
        waitUntil = 0
        Step()
      end
    end
  end)

  Helper.On("BAG_UPDATE_DELAYED", function()
    if open then UpdateUI() end
  end)

  Helper.On("MAIL_FAILED", function(itemID)
    local id = tonumber(Plain(itemID))
    if id then failedItems[id] = true end
    if pendingTake then pendingTake.failed = true end
    if not running and id == nil then lastAttemptedRecipient = nil end
  end)

  Helper.On("MAIL_OPEN_ALL_CANCELED", function()
    Mail.Stop(true)
  end)

  Helper.On("MAIL_SEND_SUCCESS", function()
    if lastAttemptedRecipient then
      RecordRecent(lastAttemptedRecipient)
      lastAttemptedRecipient = nil
      if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
    end
  end)

  local function CloseMailbox()
    lastAttemptedRecipient = nil
    open = false
    Mail.Stop(true)
    UpdateUI()
    if Helper.RefreshSettings then Helper.RefreshSettings("Mailbox") end
  end

  Helper.On("MAIL_CLOSED", CloseMailbox)
  Helper.On("PLAYER_ENTERING_WORLD", CloseMailbox)

  local function command(rest)
    local first, second = (rest or ""):match("^(%S*)%s*(.-)$")
    if first == "all" then
      if not open then Helper.Print("Open your mailbox first."); return end
      Mail.Collect("all")
      return
    end
    if first == "gold" then
      if not open then Helper.Print("Open your mailbox first."); return end
      Mail.Collect("gold")
      return
    end
    if first == "free" then
      local n = tonumber(second)
      if n and n >= 0 and n <= 10 then
        settings.keepFree = math.floor(n)
        Helper.Print("Mailbox will keep at least " .. settings.keepFree .. " free bag slot(s).")
      else
        Helper.Print("Usage: /rtw mail free <0-10>")
      end
      return
    end
    if first == "alts" then
      if second == "on" then settings.altPicker = true
      elseif second == "off" then settings.altPicker = false
      else settings.altPicker = settings.altPicker == false end
      UpdateUI()
      Helper.Print("Send Mail alt & recent picker " .. (settings.altPicker ~= false and "on." or "off."))
      return
    end
    if first == "chat" then
      if second == "on" then settings.reportChat = true
      elseif second == "off" then settings.reportChat = false
      else settings.reportChat = settings.reportChat == false end
      Helper.Print("Mailbox chat summary " .. (settings.reportChat ~= false and "on." or "off."))
      return
    end
    if first == "clearrecent" then
      settings.recent = {}
      UpdateUI()
      Helper.Print("Cleared recent mail recipients.")
      return
    end
    Helper.Toggle(settings, first, "Mailbox")
    Mail.Apply()
  end

  Helper.commands.mail = command
  Helper.commands.mailbox = command
  Helper.help[#Helper.help + 1] =
    "/rtw mail [on|off|all|gold|free <0-10>|alts|chat] - safe mail gold/item collector and Send Mail alt picker"
end)
