-- Safe one-click "Train all" bar docked beneath Forever's ClassTrainerFrame (class & profession trainers):
--   * Shows exact trainable count & total copper cost, with a full hover preview before clicking.
--   * Never trains automatically on open — requires clicking Train all (or /rtw train all).
--   * Skips Pet Trainers (Enum.TrainerType.Pet / Pet Training Points) and brand-new primary professions
--     (GetTrainerServiceCost's `isProfession` confirmation dialog).
--   * Drives sequential BuyTrainerService calls cleanly across TRAINER_UPDATE so shifting indices and
--     newly unlocked prerequisite ranks train in one batch.

local _, Helper = ...

local Train = {}
Helper.TrainAll = Train

local STEP_DELAY = 0.15
local COMMAND_TIMEOUT = 2.5
local MAX_RETRIES = 2
local PREVIEW_LIMIT = 12

local settings
local open = false
local running = false
local stepping = false
local trained = 0
local trainedCost = 0
local startMoney = 0
local lastTick = 0
local pending = nil
local failedCounts = {}
local startedAsTradeskill = false

local driver = CreateFrame("Frame")
local trainerBar
local hookedTrainer = false
local UpdateUI, EnsureUI

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local function Read(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, value = pcall(func, ...)
  if ok then return Plain(value) end
end

local function ReadMulti(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, a, b, c, d, e, f = pcall(func, ...)
  if ok then
    return Plain(a), Plain(b), Plain(c), Plain(d), Plain(e), Plain(f)
  end
end

local function IsPetTrainer()
  local ct = _G.C_Trainer
  local tt = _G.Enum and _G.Enum.TrainerType
  if ct and type(ct.GetTrainerType) == "function" and tt and tt.Pet ~= nil then
    return Read(ct.GetTrainerType) == tt.Pet
  end
  return false
end

local function ServiceKey(name, subText)
  return tostring(name or "") .. "|" .. tostring(subText or "")
end

local function ServiceLabel(name, subText)
  name = tostring(name or "Unknown")
  if type(subText) == "string" and subText ~= "" then
    return name .. " (" .. subText .. ")"
  end
  return name
end

function Train.IsOpen()
  return open == true
end

local function SafeServiceCost(index)
  if type(GetTrainerServiceCost) ~= "function" then return nil, true end
  local ok, rawCost, rawIsProf = pcall(GetTrainerServiceCost, index)
  if not ok then return nil, true end
  if issecretvalue and (issecretvalue(rawCost) or issecretvalue(rawIsProf)) then return nil, true end
  local cost = Plain(rawCost)
  local isProf = Plain(rawIsProf)
  if type(cost) ~= "number" or cost ~= cost or cost < 0 or cost == math.huge then return nil, true end
  local profFlag = (isProf == true) or (type(isProf) == "number" and isProf > 0)
  return cost, profFlag
end

function Train.Scan()
  local availFilter
  if type(GetTrainerServiceTypeFilter) == "function" then
    availFilter = Read(GetTrainerServiceTypeFilter, "available")
  end
  local empty = {
    entries = {},
    affordable = 0,
    affordableCost = 0,
    total = 0,
    totalCost = 0,
    skippedGold = 0,
    skippedProfession = 0,
    isPet = IsPetTrainer(),
    availableFilterOff = (availFilter == false or availFilter == 0),
  }
  if not open or empty.isPet then return empty end

  local count = Read(GetNumTrainerServices) or 0
  local remaining = Read(GetMoney) or 0
  for i = 1, count do
    -- Forever ClassTrainerFrame contract:
    --   GetTrainerServiceInfo(i) -> serviceName, serviceType, texture, reqLevel, serviceSubText, category
    --   GetTrainerServiceCost(i) -> moneyCost, isProfession
    local name, serviceType, _, _, subText = ReadMulti(GetTrainerServiceInfo, i)
    if serviceType == "available" then
      local cost, isProfession = SafeServiceCost(i)
      if isProfession then
        empty.skippedProfession = empty.skippedProfession + 1
      elseif cost ~= nil then
        local canAfford = remaining >= cost
        empty.total = empty.total + 1
        empty.totalCost = empty.totalCost + cost
        if canAfford then
          remaining = remaining - cost
          empty.affordable = empty.affordable + 1
          empty.affordableCost = empty.affordableCost + cost
        else
          empty.skippedGold = empty.skippedGold + 1
        end
        empty.entries[#empty.entries + 1] = {
          index = i,
          name = name,
          subText = subText,
          label = ServiceLabel(name, subText),
          key = ServiceKey(name, subText),
          cost = cost,
          canAfford = canAfford,
        }
      end
    end
  end
  return empty
end

local function CountServiceAvailable(key)
  local count = Read(GetNumTrainerServices) or 0
  local n = 0
  for i = 1, count do
    local name, serviceType, _, _, subText = ReadMulti(GetTrainerServiceInfo, i)
    if serviceType == "available" and ServiceKey(name, subText) == key then
      n = n + 1
    end
  end
  return n
end

local function NextCandidate()
  local count = Read(GetNumTrainerServices) or 0
  local money = Read(GetMoney) or 0
  for i = 1, count do
    local name, serviceType, _, _, subText = ReadMulti(GetTrainerServiceInfo, i)
    if serviceType == "available" then
      local cost, isProfession = SafeServiceCost(i)
      local key = ServiceKey(name, subText)
      if not isProfession and cost ~= nil and cost <= money and (failedCounts[key] or 0) < MAX_RETRIES then
        return {
          index = i,
          name = name,
          subText = subText,
          label = ServiceLabel(name, subText),
          key = key,
          cost = cost,
        }
      end
    end
  end
end

local function Wipe(tbl)
  for k in pairs(tbl) do tbl[k] = nil end
end

function Train.Stop(cancelled)
  local wasRunning = running
  if not wasRunning then
    UpdateUI()
    return
  end
  if open and pending and CountServiceAvailable(pending.key) < (pending.countBefore or 1) then
    trained = trained + 1
    trainedCost = trainedCost + (pending.cost or 0)
  end
  running = false
  stepping = false
  driver:SetScript("OnUpdate", nil)
  pending = nil
  Wipe(failedCounts)
  local wasTrade = startedAsTradeskill
  startedAsTradeskill = false
  if wasRunning and trained > 0 and settings and settings.reportChat ~= false and not (Helper.ChatMuted and Helper.ChatMuted()) then
    local nowMoney = Read(GetMoney) or startMoney
    local spent = math.max(0, startMoney - nowMoney)
    if spent < trainedCost then spent = trainedCost end
    local isTrade = wasTrade or (Read(IsTradeskillTrainer) == true)
    local noun = isTrade and (trained == 1 and "recipe" or "recipes") or (trained == 1 and "spell" or "spells")
    local costSuffix = spent > 0 and (" for " .. Helper.Money(spent)) or ""
    Helper.Print(("Trained %d %s%s."):format(trained, noun, costSuffix))
  end
  if cancelled and wasRunning and trained == 0 then
    UpdateUI()
    return
  end
  UpdateUI()
  if Helper.RefreshSettings then Helper.RefreshSettings("Train all") end
end

local function StepBody()
  local now = GetTime()
  if pending then
    if CountServiceAvailable(pending.key) < (pending.countBefore or 1) then
      trained = trained + 1
      trainedCost = trainedCost + (pending.cost or 0)
      pending = nil
    elseif (now - pending.at) < COMMAND_TIMEOUT then
      return
    else
      failedCounts[pending.key] = (failedCounts[pending.key] or 0) + 1
      pending = nil
    end
  end

  local cand = NextCandidate()
  if not cand then
    Train.Stop(false)
    return
  end

  pending = {
    key = cand.key,
    label = cand.label,
    cost = cand.cost,
    countBefore = CountServiceAvailable(cand.key),
    at = now,
  }
  if type(BuyTrainerService) == "function" then
    local ok = pcall(BuyTrainerService, cand.index)
    if not ok then
      failedCounts[cand.key] = (failedCounts[cand.key] or 0) + 1
      pending = nil
    end
  else
    failedCounts[cand.key] = MAX_RETRIES
    pending = nil
  end
  UpdateUI()
end

local function Step()
  if stepping or not running then return end
  if not open or not (settings and settings.enabled) or IsPetTrainer() then
    Train.Stop(true)
    return
  end
  if _G.ClassTrainerFrame and _G.ClassTrainerFrame.IsShown and not _G.ClassTrainerFrame:IsShown() then
    Train.Stop(true)
    return
  end
  if InCombatLockdown and InCombatLockdown() then
    Train.Stop(true)
    return
  end
  stepping = true
  pcall(StepBody)
  stepping = false
end

function Train.Start()
  if running then
    Train.Stop(true)
    return false
  end
  if not open or not (settings and settings.enabled) or IsPetTrainer() then
    return false
  end
  if InCombatLockdown and InCombatLockdown() then
    Helper.Print("Finish combat before training.")
    return false
  end
  local scan = Train.Scan()
  if scan.affordable == 0 then
    return false
  end
  running = true
  trained = 0
  trainedCost = 0
  startMoney = Read(GetMoney) or 0
  startedAsTradeskill = Read(IsTradeskillTrainer) == true
  pending = nil
  Wipe(failedCounts)
  lastTick = GetTime()
  driver:SetScript("OnUpdate", function()
    if not running then return end
    local now = GetTime()
    if (now - lastTick) >= STEP_DELAY then
      lastTick = now
      Step()
    end
  end)
  Step()
  return true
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
  if not trainerBar and open then EnsureUI() end
  if not trainerBar then return end
  local frameShown = not _G.ClassTrainerFrame or not _G.ClassTrainerFrame.IsShown or _G.ClassTrainerFrame:IsShown()
  local isPet = IsPetTrainer()
  local showBar = open and settings and settings.enabled == true and frameShown and not isPet
  trainerBar:SetShown(showBar)
  if not showBar then return end

  local W = Helper.Widgets
  if running then
    trainerBar.status:SetText(("Training... (%d trained)"):format(trained))
    trainerBar.btn:SetText("Stop")
    if W and W.Style then W.Style(trainerBar.btn, "danger") end
    if trainerBar.btn.SetEnabled then trainerBar.btn:SetEnabled(true) end
    if trainerBar.btn.SetAlpha then trainerBar.btn:SetAlpha(1) end
    return
  end

  local scan = Train.Scan()
  if scan.availableFilterOff and scan.total == 0 then
    trainerBar.status:SetText("'Available' filter is off")
  elseif scan.total == 0 then
    trainerBar.status:SetText(scan.skippedProfession > 0 and "New professions must be trained manually" or "Nothing available to train")
  elseif scan.affordable == scan.total then
    trainerBar.status:SetText(("%d trainable · %s"):format(scan.affordable,
      scan.affordableCost > 0 and Helper.Money(scan.affordableCost) or "Free"))
  elseif scan.affordable > 0 then
    trainerBar.status:SetText(("%d of %d trainable · %s"):format(scan.affordable, scan.total,
      scan.affordableCost > 0 and Helper.Money(scan.affordableCost) or "Free"))
  else
    trainerBar.status:SetText(("Need %s for %d trainable"):format(Helper.Money(scan.totalCost), scan.total))
  end

  trainerBar.btn:SetText("Train all")
  if W and W.Style then W.Style(trainerBar.btn, "primary") end
  local canTrain = scan.affordable > 0
  if trainerBar.btn.SetEnabled then trainerBar.btn:SetEnabled(canTrain) end
  if trainerBar.btn.SetAlpha then trainerBar.btn:SetAlpha(canTrain and 1 or .45) end
end

EnsureUI = function()
  if not trainerBar and _G.ClassTrainerFrame then
    local host = _G.ClassTrainerFrame
    trainerBar = CreateFrame("Frame", "ReadyToWorkTrainerBar", host)
    trainerBar:SetPoint("TOPLEFT", host, "BOTTOMLEFT", 2, -4)
    trainerBar:SetPoint("TOPRIGHT", host, "BOTTOMRIGHT", -2, -4)
    trainerBar:SetHeight(34)
    local W = Helper.Widgets
    if W and W.Surface and W.Font then
      W.Shadow(trainerBar, 12, .45)
      trainerBar.bg, trainerBar.border = W.Surface(trainerBar, "md", W.colors.window, W.colors.borderStrong, "BACKGROUND", -2)
      trainerBar.status = W.Font(trainerBar, "small")
    else
      trainerBar.status = trainerBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    end
    trainerBar.status:SetPoint("LEFT", 12, 0)
    trainerBar.status:SetPoint("RIGHT", -108, 0)
    if trainerBar.status.SetJustifyH then trainerBar.status:SetJustifyH("LEFT") end
    if trainerBar.status.SetWordWrap then trainerBar.status:SetWordWrap(false) end

    trainerBar.btn = MakeBarButton(trainerBar, "ReadyToWorkTrainAllButton", "Train all", "primary")
    trainerBar.btn:SetSize(92, 24)
    trainerBar.btn:SetPoint("RIGHT", -6, 0)
    if trainerBar.btn.SetMotionScriptsWhileDisabled then trainerBar.btn:SetMotionScriptsWhileDisabled(true) end
    trainerBar.btn:SetScript("OnClick", function() Train.Start() end)
    trainerBar.btn:SetScript("OnEnter", function(self)
      if not _G.GameTooltip then return end
      _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      if running then
        _G.GameTooltip:SetText("Stop training", 1, 1, 1)
        _G.GameTooltip:AddLine("Stops after the current purchase finishes.", nil, nil, nil, true)
        _G.GameTooltip:Show()
        return
      end
      local scan = Train.Scan()
      _G.GameTooltip:SetText("Train all available", 1, 1, 1)
      local shown = 0
      for _, entry in ipairs(scan.entries) do
        if entry.canAfford then
          shown = shown + 1
          if shown <= PREVIEW_LIMIT then
            local price = entry.cost > 0 and Helper.Money(entry.cost) or "Free"
            _G.GameTooltip:AddDoubleLine(entry.label, price, 1, 1, 1, 1, 0.82, 0)
          end
        end
      end
      if scan.affordable > PREVIEW_LIMIT then
        _G.GameTooltip:AddLine(("...and %d more"):format(scan.affordable - PREVIEW_LIMIT), .75, .75, .75)
      end
      if scan.affordable > 0 then
        _G.GameTooltip:AddLine(("Total: %s"):format(scan.affordableCost > 0 and Helper.Money(scan.affordableCost) or "Free"), .25, .95, .65)
      elseif scan.availableFilterOff then
        _G.GameTooltip:AddLine("Turn on the trainer's Available filter to train all.", 1, .8, .3, true)
      elseif scan.skippedGold > 0 then
        _G.GameTooltip:AddLine(("Not enough gold for %d available skill%s."):format(scan.skippedGold, scan.skippedGold == 1 and "" or "s"), 1, .45, .45, true)
      else
        _G.GameTooltip:AddLine("Nothing trainable available right now.", .75, .75, .75, true)
      end
      if scan.skippedProfession > 0 then
        _G.GameTooltip:AddLine("New primary professions are skipped to protect your profession slots.", .75, .75, .75, true)
      end
      _G.GameTooltip:Show()
    end)
    trainerBar.btn:SetScript("OnLeave", function(self)
      if _G.GameTooltip and _G.GameTooltip.IsOwned and _G.GameTooltip:IsOwned(self) then _G.GameTooltip:Hide() end
    end)

    if not hookedTrainer and type(host.HookScript) == "function" then
      hookedTrainer = true
      pcall(host.HookScript, host, "OnShow", UpdateUI)
      pcall(host.HookScript, host, "OnHide", function()
        if running then Train.Stop(true) else UpdateUI() end
      end)
    end
  end
end

function Train.Apply()
  if not settings or not settings.enabled then
    Train.Stop(true)
  end
  UpdateUI()
end

Helper.Feature(function()
  settings = Helper.db.trainAll

  Helper.On("TRAINER_SHOW", function()
    open = true
    EnsureUI()
    UpdateUI()
    if Helper.RefreshSettings then Helper.RefreshSettings("Train all") end
  end)

  Helper.On("TRAINER_UPDATE", function()
    if open then
      if not trainerBar then EnsureUI() end
      if running then Step() else UpdateUI() end
    end
  end)

  Helper.On("ADDON_LOADED", function(addonName)
    if addonName == "Blizzard_TrainerUI" and open then
      EnsureUI()
      UpdateUI()
    end
  end)

  Helper.On("PLAYER_ENTERING_WORLD", function()
    open = false
    if running then Train.Stop(true) else UpdateUI() end
    if Helper.RefreshSettings then Helper.RefreshSettings("Train all") end
  end)

  Helper.On("PLAYER_MONEY", function()
    if open and not running then UpdateUI() end
  end)

  Helper.On("TRAINER_CLOSED", function()
    open = false
    if running then Train.Stop(true) else UpdateUI() end
    if Helper.RefreshSettings then Helper.RefreshSettings("Train all") end
  end)

  local function command(rest)
    local first, second = (rest or ""):match("^(%S*)%s*(.-)$")
    if first == "all" then
      if not open then Helper.Print("Open a trainer first."); return end
      Train.Start()
      return
    end
    if first == "chat" then
      if second == "on" then settings.reportChat = true
      elseif second == "off" then settings.reportChat = false
      else settings.reportChat = settings.reportChat == false end
      Helper.Print("Train all chat summary " .. (settings.reportChat ~= false and "on." or "off."))
      return
    end
    Helper.Toggle(settings, first, "Train all")
    Train.Apply()
  end

  Helper.commands.train = command
  Helper.commands.trainer = command
  Helper.help[#Helper.help + 1] = "/rtw train [on|off|all|chat] - one-click Train all bar for class & profession trainers"
end)
