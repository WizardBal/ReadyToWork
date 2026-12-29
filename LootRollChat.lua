-- Compacts multi-line group loot roll spam in chat into one clean summary line
-- (winner's roll vs yours) with a clickable [+ N rolls] / [- Hide] link that
-- expands and collapses everyone's rolls in place inside Blizzard's chat frame,
-- plus an instant hover-tooltip preview.
--
-- Built for WoW Forever 1.60.1 (Interface 16001):
--   - CHAT_MSG_LOOT is non-secret even during combat/instances.
--   - ChatFrameUtil.AddMessageEventFilter runs securely without tainting ChatFrame1.
--   - Local |Haddon:ReadyToWork:roll:<id>|h links dispatch natively via EventRegistry
--     ("SetItemRef" on click, "ChatFrame.OnHyperlinkEnter"/"Leave" on hover).
--   - ScrollingMessageFrame:TransformMessages updates the line in place, preserving
--     chat timestamps and skipping secret chat messages in historyBuffer.

local ADDON, Helper = ...

local Chat = {}
Helper.LootRollChat = Chat

local MAX_RECORDS = 80
local MAX_LINE_CACHE = 64
local LOOT_ABSORB_WINDOW_SEC = 25
local LATE_ROLL_WINDOW_SEC = 8
local LINK_PREFIX = (Helper.APP and Helper.APP.linkPrefix) or "addon:ReadyToWork:roll:"
local SEP_COLOR = "|cff7f8794"
local NUM_COLOR = "|cfff3f5f8"
local WIN_NUM_COLOR = "|cffffe27a"
local MUTED_COLOR = "|cff9aa3ad"
local LINK_COLOR = "|cff66c8ff"
local WIN_ICON = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:11:11:0:0|t"
local WIN_ICON_WIDTH = 14
local SELF_ICON = "|TInterface\\AddOns\\" .. ADDON .. "\\Media\\circle.png:7:7:0:0:32:32:0:32:0:32:94:232:156|t"
local SELF_ICON_WIDTH = 10
local SPACER_TEX = "Interface\\AddOns\\" .. ADDON .. "\\Media\\spacer.png"
local PASS_SUMMARY_THRESHOLD = 6
local TOOLTIP_RAID_THRESHOLD = 6
local TOOLTIP_MAX_RAID_ACTIVE = 40
local DEFAULT_CHAT_WIDTH = 560

-- Four readable shades per class so multiple rollers of the same class stay visually distinct.
local CLASS_SHADES = {
  WARRIOR     = { "|cffc69b6d", "|cffdfb88c", "|cffb08252", "|cffeed0aa" },
  PALADIN     = { "|cfff48cba", "|cffffb4d6", "|cffda6b9d", "|cffffd0e6" },
  HUNTER      = { "|cffaad372", "|cff7fc454", "|cffc6e694", "|cff63b042" },
  ROGUE       = { "|cfffff468", "|cffe2cc3b", "|cfffff99e", "|cffd4b92c" },
  PRIEST      = { "|cffffffff", "|cffcfd8e6", "|cffe4ecf7", "|cffb2c0d4" },
  SHAMAN      = { "|cff3393ff", "|cff6bb5ff", "|cff1f78e5", "|cff99ccff" },
  MAGE        = { "|cff3fc7eb", "|cff7cd9f5", "|cff21a8cf", "|cffaae7fa" },
  WARLOCK     = { "|cff9482c9", "|cffb3a1e6", "|cff7b67b5", "|cffccc0f5" },
  DRUID       = { "|cffff7c0a", "|cffffa048", "|cffe06400", "|cffffbc78" },
  DEATHKNIGHT = { "|cffc41e3a", "|cffe0485e", "|cffa6162e", "|cffff7386" },
  MONK        = { "|cff00ff98", "|cff5effbd", "|cff00d67f", "|cff99ffd6" },
  DEMONHUNTER = { "|cffa330c9", "|cffc25ee6", "|cff8922ab", "|cffd98ff5" },
  EVOKER      = { "|cff33937f", "|cff52b8a2", "|cff237564", "|cff7ad4c1" },
}

-- Neutral slate/silver shades used ONLY when a player's real class is genuinely unavailable
-- (e.g., pre-fix saved history, secret values, or a player who left before lookup).
-- Never mimics another WoW class color (no pink/green/blue/yellow/purple/orange).
local FALLBACK_COLORS = {
  "|cffc8d2de", "|cffb2bfcf", "|cffdce4ee", "|cff9fb0c4",
}

local CHOICE_META = {
  need       = { label = "Need",   color = "|cff5ee89c" },
  greed      = { label = "Greed",  color = "|cfff7d060" },
  disenchant = { label = "DE",     color = "|cffc78aff" },
  transmog   = { label = "Tmog",   color = "|cfff48cba" },
  pass       = { label = "Pass",   color = "|cff9aa3ad" },
  autopass   = { label = "Pass",   color = "|cff9aa3ad" },
  loot       = { label = "Looted", color = "|cff7cc4ff" },
}

local EXPAND_GROUPS = {
  { key = "need",       label = "Need",  color = "|cff5ee89c" },
  { key = "greed",      label = "Greed", color = "|cfff7d060" },
  { key = "disenchant", label = "DE",    color = "|cffc78aff" },
  { key = "transmog",   label = "Tmog",  color = "|cfff48cba" },
  { key = "pass",       label = "Pass",  color = "|cff9aa3ad" },
}

local ROLL_TYPE_TO_CHOICE = {
  [0] = "pass",
  [1] = "need",
  [2] = "greed",
  [3] = "disenchant",
  [4] = "transmog",
}

local settings
local patterns
local filterRegistered = false
local callbacksRegistered = false
local nextSeq = 0
local records = {}
local recordsByID = {}
local recordsByLhID = {}
local recordsByRollID = {}
local recordsByDropKey = {}
local lineDecisions = {}
local lineOrder = {}
local zeroLineCache = {}
local rosterClasses = {}
local measureFrame = nil
local measureFS = nil
local tooltipRecordID = nil
local tooltipOwner = nil
local listeners = {}

local function NotifyListeners(rec, kind, extra)
  for i = 1, #listeners do
    pcall(listeners[i], rec, kind, extra)
  end
end

-- Secret-safe & Forever-safe helpers ----------------------------------------------------------------------

local function Readable(value)
  if canaccessvalue then
    if not canaccessvalue(value) then return false end
    if type(value) == "table" then
      if issecrettable and issecrettable(value) then return false end
      if canaccesstable then return canaccesstable(value) == true end
    end
    return true
  end
  if issecretvalue and issecretvalue(value) then return false end
  if type(value) == "table" and issecrettable and issecrettable(value) then return false end
  return true
end

local function Plain(value)
  if Readable(value) then return value end
  return nil
end

local function Read(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return Plain(v) end
  return nil
end

local function Clock()
  return type(GetTime) == "function" and (Plain(GetTime()) or 0) or 0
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

-- Exact match, "You", or cross-realm "Name-Realm" match; never space-prefix matches
-- Forever two-word character names like "Sir" vs "Sir Cleavesalot".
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

local function SamePlayer(a, b)
  a, b = Plain(a), Plain(b)
  if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
  local la, lb = a:lower(), b:lower()
  if la == lb then return true end
  if la:sub(1, #lb + 1) == lb .. "-" then return true end
  return lb:sub(1, #la + 1) == la .. "-"
end

local function ItemIDOf(link)
  link = Plain(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("[Hh]?item:(%d+)"))
end

local function ItemKeyOf(link)
  link = Plain(link)
  if type(link) ~= "string" or link == "" then return nil end
  if Helper.ItemLinkKey then
    local k = Helper.ItemLinkKey(link)
    if type(k) == "string" and k ~= "" then return k end
  end
  local id = ItemIDOf(link)
  return id and ("item:" .. tostring(id)) or nil
end

local function ItemDisplayName(link)
  link = Plain(link)
  if type(link) == "string" then
    local inner = link:match("|h%[(.-)%]|h")
    if inner and inner ~= "" then return inner end
    if link ~= "" then return link end
  end
  return "Item"
end

local function GeneralFrame()
  return _G.ChatFrame1 or _G.DEFAULT_CHAT_FRAME
end

local function IsDrawerRedirecting()
  return settings ~= nil and settings.enabled == true and settings.historyDrawer == true
end

local function IsActive()
  return settings ~= nil and settings.enabled == true
    and (settings.compactChat ~= false or settings.historyDrawer == true)
end

local function ShouldCompactFrame(chatFrame)
  if not chatFrame then return false end
  if settings and settings.compactChatScope == "all" then return true end
  local general = GeneralFrame()
  if general and chatFrame == general then return true end
  if (type(chatFrame) == "table" or type(chatFrame) == "userdata") and type(chatFrame.GetID) == "function" then
    local id = Read(chatFrame.GetID, chatFrame)
    if id == 1 then return true end
  end
  return false
end

-- Localized GlobalString pattern compiler -----------------------------------------------------------------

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

local function Patterns()
  if patterns then return patterns end
  patterns = {
    started = MakePattern(LootFormat(_G.LOOT_ROLL_STARTED)),
    needSelf = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_SELF)),
    needSelfOS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_SELF_OFF_SPEC)),
    greedSelf = MakePattern(LootFormat(_G.LOOT_ROLL_GREED_SELF)),
    passSelf = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_SELF)),
    passSelfAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_SELF_AUTO)),
    deSelf = MakePattern(LootFormat(_G.LOOT_ROLL_DISENCHANT_SELF)),
    needOther = MakePattern(LootFormat(_G.LOOT_ROLL_NEED)),
    needOtherOS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_OFF_SPEC)),
    needOtherMS = MakePattern(LootFormat(_G.LOOT_ROLL_NEED_MAIN_SPEC)),
    greedOther = MakePattern(LootFormat(_G.LOOT_ROLL_GREED)),
    passOther = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED)),
    passAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO)),
    passAutoF = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO_FEMALE)),
    deOther = MakePattern(LootFormat(_G.LOOT_ROLL_DISENCHANT)),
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

-- Session roll record store -------------------------------------------------------------------------------

local function PruneRecords()
  while #records > MAX_RECORDS do
    local old = table.remove(records, 1)
    if old then
      recordsByID[old.id] = nil
      if old.lhID and recordsByLhID[old.lhID] == old then
        recordsByLhID[old.lhID] = nil
      end
      if old.rollID and recordsByRollID[old.rollID] == old then
        recordsByRollID[old.rollID] = nil
      end
      if old.dropKey and recordsByDropKey[old.dropKey] == old then
        recordsByDropKey[old.dropKey] = nil
      end
    end
  end
end

local function InTrackedInstance()
  if Helper.LootRoll and type(Helper.LootRoll.InDungeon) == "function" then
    local ok, res = pcall(Helper.LootRoll.InDungeon)
    if ok then return res == true end
  end
  if type(IsInInstance) == "function" then
    local ok, inInst, instType = pcall(IsInInstance)
    if ok and Plain(inInst) == true then
      local t = Plain(instType)
      return t == "party" or t == "raid"
    end
  end
  return false
end

local function CurrentActiveRunID()
  if Helper.LootRoll and type(Helper.LootRoll.ActiveRunID) == "function" then
    local ok, runId = pcall(Helper.LootRoll.ActiveRunID)
    if ok and type(runId) == "string" and runId ~= "" then
      return runId
    end
  end
  return nil
end

local function SameRun(rec, activeRunId)
  if not activeRunId or not rec or not rec.runId then return true end
  return rec.runId == activeRunId
end

local function ParseLootHistoryID(text)
  if type(text) ~= "string" then return nil end
  local n = tonumber(text:match("|HlootHistory:(%d+)|h"))
  return (n and n > 0) and n or nil
end

local function ExtractLootListID(llk, info)
  local n = tonumber(Plain(llk))
  if n and n > 0 then return n end
  if type(info) == "table" then
    n = tonumber(Plain(info.lootListKey)) or tonumber(Plain(info.lootListID))
    if n and n > 0 then return n end
  end
  return nil
end

local function RecLhID(rec)
  local v = type(rec) == "table" and rec.lhID or nil
  return (type(v) == "number" and v > 0) and v or nil
end

local function DropKeyLhID(dropKey)
  if type(dropKey) ~= "string" then return nil end
  local n = tonumber(dropKey:match(":(%d+)$"))
  return (n and n > 0) and n or nil
end

local function CreateRecord(link, lhID, rollID, dropKey)
  nextSeq = nextSeq + 1
  lhID = (type(lhID) == "number" and lhID > 0) and lhID or nil
  local inDungeon = InTrackedInstance()
  local runId = inDungeon and CurrentActiveRunID() or nil
  local zone = nil
  if not inDungeon then
    local rawZone = Read(GetRealZoneText)
    if type(rawZone) ~= "string" or rawZone == "" then
      rawZone = Read(_G.GetZoneText)
    end
    if Helper.LootRoll and type(Helper.LootRoll.ShortZoneName) == "function" then
      zone = Helper.LootRoll.ShortZoneName(rawZone)
    elseif type(rawZone) == "string" and rawZone ~= "" then
      zone = rawZone
    end
  end
  local rec = {
    id = nextSeq,
    runId = runId,
    lhID = lhID,
    rollID = rollID,
    dropKey = dropKey,
    itemID = ItemIDOf(link),
    itemKey = ItemKeyOf(link),
    link = link,
    inDungeon = inDungeon,
    isWorld = not inDungeon,
    zone = zone,
    rolls = {},
    myChoice = nil,
    myRoll = nil,
    winner = nil,
    winnerIsMe = nil,
    winnerChoice = nil,
    winnerRoll = nil,
    allPassed = false,
    resolved = false,
    resolvedAt = nil,
    lootLineAbsorbed = false,
    expandedFrames = {},
    renderedByFrame = {},
    lastText = nil,
    createdAt = Clock(),
  }
  records[#records + 1] = rec
  recordsByID[rec.id] = rec
  if lhID then recordsByLhID[lhID] = rec end
  if rollID then recordsByRollID[rollID] = rec end
  if dropKey then recordsByDropKey[dropKey] = rec end
  PruneRecords()
  return rec
end

local function LinkMatchesRecord(rec, key, id)
  if key and rec.itemKey and rec.itemKey == key then return true end
  return id ~= nil and rec.itemID == id
end

local function PlayerRollState(rec, playerName)
  if type(rec) ~= "table" or type(rec.rolls) ~= "table" or type(playerName) ~= "string" or playerName == "" then
    return false, false, nil
  end
  local targetIsMe = IsMe(playerName)
  for i = 1, #rec.rolls do
    local r = rec.rolls[i]
    if type(r) == "table" and ((targetIsMe and r.isMe) or SamePlayer(r.name, playerName)) then
      return true, (type(r.roll) == "number" and r.roll > 0), r
    end
  end
  return false, false, nil
end

local function HasPendingVisibleRoll(itemID, rollID)
  if Helper.LootRoll and type(Helper.LootRoll.HasPendingVisibleRoll) == "function" then
    local ok, pending = pcall(Helper.LootRoll.HasPendingVisibleRoll, itemID, rollID)
    if ok then return pending == true end
  end
  return false
end

local function FindRecord(link, lhID, mode, playerName, dropKey, extra)
  local key = ItemKeyOf(link)
  local id = ItemIDOf(link)
  lhID = (type(lhID) == "number" and lhID > 0) and lhID or nil
  extra = type(extra) == "table" and extra or nil
  if mode == "lootAbsorb" then
    if not key and not id then return nil end
    local now = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      if rec.resolved and not rec.allPassed and not rec.lootLineAbsorbed
        and rec.resolvedAt and (now - rec.resolvedAt) <= LOOT_ABSORB_WINDOW_SEC
        and LinkMatchesRecord(rec, key, id) then
        local winnerOk = (not playerName)
          or (IsMe(playerName) and rec.winnerIsMe)
          or (rec.winner and SamePlayer(playerName, rec.winner))
        if winnerOk then
          return rec
        end
      end
    end
    return nil
  end
  if mode == "pendingLootResolve" then
    if not key and not id then return nil end
    local now = Clock()
    for i = 1, #records do
      local rec = records[i]
      if not rec.resolved and LinkMatchesRecord(rec, key, id)
        and (now - (rec.createdAt or 0)) <= 360
        and not HasPendingVisibleRoll(rec.itemID, rec.rollID) then
        local passSkip = false
        if type(playerName) == "string" and playerName ~= "" then
          local found, hasNum, existingRoll = PlayerRollState(rec, playerName)
          if found and not hasNum and existingRoll and (existingRoll.choice == "pass" or existingRoll.choice == "autopass") then
            passSkip = true
          end
        end
        if not passSkip then return rec end
      end
    end
    return nil
  end

  local function fillLink(rec)
    if link and (not rec.link or rec.link == "") then
      rec.link = link
      rec.itemID = rec.itemID or id
      rec.itemKey = rec.itemKey or key
    end
    return rec
  end

  local function playerAlreadyRolled(rec)
    if not (mode == "recent" and playerName) then return false end
    local _, hasNum = PlayerRollState(rec, playerName)
    return hasNum
  end

  local activeRunId = InTrackedInstance() and CurrentActiveRunID() or nil

  -- Pass 0: exact encounter dropKey match
  if dropKey and recordsByDropKey[dropKey] then
    local rec = recordsByDropKey[dropKey]
    if SameRun(rec, activeRunId) and ((not key and not id) or LinkMatchesRecord(rec, key, id)) then
      return fillLink(rec)
    end
  end

  -- Pass 1a: exact lhID on an UNRESOLVED record (never blindly return a resolved Orb #1 when Orb #2 is active)
  if lhID then
    for i = 1, #records do
      local rec = records[i]
      local rLh = RecLhID(rec)
      local idMatch = (rLh == lhID) or (not rLh and DropKeyLhID(rec.dropKey) == lhID)
      if SameRun(rec, activeRunId) and not rec.resolved and idMatch
          and ((not key and not id) or LinkMatchesRecord(rec, key, id))
          and (not dropKey or not rec.dropKey or rec.dropKey == dropKey) and not playerAlreadyRolled(rec) then
        if not (extra and extra.fromLootHistory) and not rLh then
          rec.lhID = lhID
          recordsByLhID[lhID] = rec
        end
        return fillLink(rec)
      end
    end
  end

  -- Pass 1b: exact lhID on a RECENTLY RESOLVED record (runs BEFORE Pass 3 so late lines for resolved
  -- drop #1 can NEVER steal an unbound unresolved copy #2 of the same item!)
  if lhID then
    local now1b = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      local rLh = RecLhID(rec)
      local idMatch = (rLh == lhID) or (not rLh and DropKeyLhID(rec.dropKey) == lhID)
      if SameRun(rec, activeRunId) and rec.resolved and idMatch
          and rec.resolvedAt and (now1b - rec.resolvedAt) <= 360
          and ((not key and not id) or LinkMatchesRecord(rec, key, id))
          and (not dropKey or not rec.dropKey or rec.dropKey == dropKey) then
        if mode == "resolve" or (extra and extra.fromLootHistory) then
          local noConflict = (rec.resolvedByLootItem == true)
            or (extra and extra.allPassed and rec.allPassed)
            or (extra and extra.winnerName and rec.winner and SamePlayer(rec.winner, extra.winnerName)
              and (not extra.winnerRoll or not rec.winnerRoll or rec.winnerRoll == extra.winnerRoll))
            or (extra and extra.fromLootHistory and not extra.winnerName and not extra.allPassed)
          if noConflict then
            if dropKey and not rec.dropKey then
              rec.dropKey = dropKey
              recordsByDropKey[dropKey] = rec
            end
            if not (extra and extra.fromLootHistory) and not rLh then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        elseif mode == "recent" and playerName then
          local found, hasNum, existingRoll = PlayerRollState(rec, playerName)
          if (found and not hasNum)
              or (found and extra and extra.rollNum and existingRoll and existingRoll.roll == extra.rollNum) then
            if not (extra and extra.fromLootHistory) and not rLh then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        elseif extra and extra.isSelection and playerName then
          local found, hasNum, existingRoll = PlayerRollState(rec, playerName)
          if (not found)
              or (not hasNum and existingRoll and extra.choice and existingRoll.choice == extra.choice)
              or (hasNum and (now1b - rec.resolvedAt) <= 1.0 and existingRoll and extra.choice and existingRoll.choice == extra.choice) then
            if not (extra and extra.fromLootHistory) and not rLh then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        end
      end
    end
  end

  -- Pass 2: late numeric roll for a JUST-resolved record where this player already selected without a roll number
  if mode == "recent" and playerName and (key or id) then
    local now = Clock()
    if lhID then
      for i = #records, 1, -1 do
        local rec = records[i]
        if SameRun(rec, activeRunId) and rec.resolved and RecLhID(rec) == lhID and rec.resolvedAt and (now - rec.resolvedAt) <= LATE_ROLL_WINDOW_SEC
            and LinkMatchesRecord(rec, key, id) and (not dropKey or not rec.dropKey) then
          local found, hasNum = PlayerRollState(rec, playerName)
          if found and not hasNum then return fillLink(rec) end
        end
      end
    end
    for i = #records, 1, -1 do
      local rec = records[i]
      local boundLh = RecLhID(rec) or DropKeyLhID(rec.dropKey)
      if SameRun(rec, activeRunId) and rec.resolved and rec.resolvedAt and (now - rec.resolvedAt) <= LATE_ROLL_WINDOW_SEC
          and LinkMatchesRecord(rec, key, id) and (not dropKey or not rec.dropKey)
          and (not lhID or not boundLh or boundLh == lhID) then
        local found, hasNum = PlayerRollState(rec, playerName)
        if found and not hasNum then return fillLink(rec) end
      end
    end
  end

  if not key and not id then return nil end

  -- Pass 3: oldest UNRESOLVED record matching the item (rebinds reused lhID from resolved Orb #1 -> unresolved Orb #2)
  for i = 1, #records do
    local rec = records[i]
    local rLh = RecLhID(rec)
    local boundLh = rLh or DropKeyLhID(rec.dropKey)
    if SameRun(rec, activeRunId) and not rec.resolved and LinkMatchesRecord(rec, key, id) and (not dropKey or not rec.dropKey)
        and (not lhID or not boundLh or boundLh == lhID) and not playerAlreadyRolled(rec) then
      if lhID and not (extra and extra.fromLootHistory) then
        rec.lhID = lhID
        recordsByLhID[lhID] = rec
      end
      return fillLink(rec)
    end
  end

  -- Pass 4: upgrade fallback LOOT_ITEM resolution when real win line arrives
  if mode == "resolve" then
    local now = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      local rLh = RecLhID(rec)
      local boundLh = rLh or DropKeyLhID(rec.dropKey)
      if SameRun(rec, activeRunId) and rec.resolvedByLootItem == true and rec.resolvedAt and (now - rec.resolvedAt) <= 10
          and LinkMatchesRecord(rec, key, id) and (not dropKey or not rec.dropKey)
          and (not lhID or not boundLh or boundLh == lhID) then
        if lhID and not (extra and extra.fromLootHistory) and not rLh then
          rec.lhID = lhID
          recordsByLhID[lhID] = rec
        end
        return fillLink(rec)
      end
    end
    -- Pass 4b: post-resolution dedupe (e.g., C_LootHistory or duplicate win line already finalized this drop)
    if extra and (extra.winnerName or extra.allPassed) then
      for i = #records, 1, -1 do
        local rec = records[i]
        local rLh = RecLhID(rec)
        local lhOk = (not lhID or not rLh or rLh == lhID)
          or (extra.fromLootHistory and dropKey ~= nil and not rec.dropKey)
        local timeOk = (extra.fromLootHistory and dropKey ~= nil and not rec.dropKey)
          or (rec.resolvedAt and (now - rec.resolvedAt) <= 15)
        if SameRun(rec, activeRunId) and rec.resolved and timeOk
            and LinkMatchesRecord(rec, key, id) and lhOk then
          local sameOutcome = (extra.allPassed and rec.allPassed)
            or (extra.winnerName and rec.winner and SamePlayer(rec.winner, extra.winnerName)
              and (not extra.winnerRoll or not rec.winnerRoll or rec.winnerRoll == extra.winnerRoll))
          if sameOutcome then
            if lhID and not rLh and not (extra.fromLootHistory and dropKey ~= nil and rec.resolved) then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        end
      end
    end
  end

  -- Pass 4c: late/replayed selection or identical numeric roll after C_LootHistory / won already finalized this drop
  if extra and playerName then
    local now = Clock()
    if extra.isSelection then
      for i = #records, 1, -1 do
        local rec = records[i]
        local rLh = RecLhID(rec)
        if SameRun(rec, activeRunId) and rec.resolved and rec.resolvedAt and (now - rec.resolvedAt) <= 15
            and LinkMatchesRecord(rec, key, id)
            and ((lhID and rLh == lhID) or (not rLh and rec.dropKey ~= nil)) then
          local found, _, existingRoll = PlayerRollState(rec, playerName)
          if (not found) or (existingRoll and extra.choice and existingRoll.choice == extra.choice) then
            if lhID and not rLh then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        end
      end
    elseif mode == "recent" and extra.rollNum then
      for i = #records, 1, -1 do
        local rec = records[i]
        local rLh = RecLhID(rec)
        if SameRun(rec, activeRunId) and rec.resolved and rec.resolvedAt and (now - rec.resolvedAt) <= 15
            and LinkMatchesRecord(rec, key, id)
            and ((lhID and rLh == lhID) or (not rLh and rec.dropKey ~= nil)) then
          local found, _, existingRoll = PlayerRollState(rec, playerName)
          if found and existingRoll and existingRoll.roll == extra.rollNum then
            if lhID and not rLh then
              rec.lhID = lhID
              recordsByLhID[lhID] = rec
            end
            return fillLink(rec)
          end
        end
      end
    end
  end

  -- Pass 5: late numeric roll fallback on recent resolved record without overwriting existing roll numbers
  if mode == "recent" then
    local now = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      local boundLh = RecLhID(rec) or DropKeyLhID(rec.dropKey)
      if SameRun(rec, activeRunId) and rec.resolved and rec.resolvedAt and (now - rec.resolvedAt) <= LATE_ROLL_WINDOW_SEC
          and LinkMatchesRecord(rec, key, id) and (not dropKey or not rec.dropKey)
          and (not lhID or not boundLh or boundLh == lhID)
          and not playerAlreadyRolled(rec) then
        if lhID and not RecLhID(rec) then
          rec.lhID = lhID
          recordsByLhID[lhID] = rec
        end
        return fillLink(rec)
      end
    end
  end
  return nil
end

local function GetOrCreateRecord(link, lhID, allowRecent, playerName, extra)
  local mode = (type(allowRecent) == "string" and allowRecent) or (allowRecent and "recent" or "unresolved")
  local rec = FindRecord(link, lhID, mode, playerName, nil, extra)
  if rec then return rec end
  return CreateRecord(link, lhID, nil)
end

local function NormalizeClassFile(cls)
  cls = Plain(cls)
  if type(cls) ~= "string" or cls == "" then return nil end
  local upper = cls:upper()
  return CLASS_SHADES[upper] and upper or nil
end

local function UnitClassFile(unit)
  if type(UnitClass) == "function" then
    local ok, _, classFile = pcall(UnitClass, unit)
    if ok then
      local norm = NormalizeClassFile(classFile)
      if norm then return norm end
    end
  end
  if type(UnitClassBase) == "function" then
    local ok, classFile = pcall(UnitClassBase, unit)
    if ok then
      local norm = NormalizeClassFile(classFile)
      if norm then return norm end
    end
  end
  return nil
end

local function ClassFromRollInfo(r)
  if type(r) ~= "table" then return nil end
  local cls = NormalizeClassFile(r.playerClass)
  if cls then return cls end
  local guid = Plain(r.playerGUID)
  if type(guid) == "string" and guid ~= "" and type(GetPlayerInfoByGUID) == "function" then
    local ok, _, engClass = pcall(GetPlayerInfoByGUID, guid)
    if ok then
      cls = NormalizeClassFile(engClass)
      if cls then return cls end
    end
  end
  return nil
end

local function StoreNameClass(rawName, classFile)
  local norm = NormalizeClassFile(classFile)
  rawName = Plain(rawName)
  if not norm or type(rawName) ~= "string" or rawName == "" then return end
  local lower = rawName:lower()
  rosterClasses[lower] = norm
  local short = lower:match("^([^%-]+)%-")
  if short and short ~= "" then
    rosterClasses[short] = norm
  end
end

local function IndexNamePair(first, second, classFile)
  first, second = Plain(first), Plain(second)
  if type(first) ~= "string" or first == "" then return end
  if first:find(" ", 1, true) then
    StoreNameClass(first, classFile)
    if type(second) == "string" and second ~= "" then
      StoreNameClass(first .. "-" .. second, classFile)
    end
  elseif type(second) == "string" and second ~= "" then
    -- Forever 1.60.1 returns (firstName, surname) from UnitFullName/UnitName for two-word names;
    -- index both "first last" (space) and "first-last" (hyphen) without stomping bare single-word keys.
    rosterClasses[(first .. " " .. second):lower()] = classFile
    rosterClasses[(first .. "-" .. second):lower()] = classFile
  else
    StoreNameClass(first, classFile)
  end
end

local function RecordUnitClass(unit)
  local classFile = UnitClassFile(unit)
  if not classFile then return end
  if Helper.UnitDisplayName then
    local ok, disp = pcall(Helper.UnitDisplayName, unit)
    if ok and type(disp) == "string" and disp ~= "" then
      StoreNameClass(disp, classFile)
    end
  end
  if type(UnitFullName) == "function" then
    local ok, n, r = pcall(UnitFullName, unit)
    if ok then IndexNamePair(n, r, classFile) end
  end
  if type(UnitName) == "function" then
    local ok, n, r = pcall(UnitName, unit)
    if ok then IndexNamePair(n, r, classFile) end
  end
  if type(GetUnitName) == "function" then
    local ok, uName = pcall(GetUnitName, unit, true)
    uName = ok and Plain(uName) or nil
    if type(uName) == "string" and uName ~= "" then
      local clean = uName:gsub("%s*%([^%)]+%)$", "")
      if clean:find(" ", 1, true) then
        StoreNameClass(clean, classFile)
      end
    end
  end
end

local function RefreshRosterClasses()
  RecordUnitClass("player")
  if type(IsInRaid) == "function" and Read(IsInRaid) == true then
    local n = type(GetNumGroupMembers) == "function" and (tonumber(Read(GetNumGroupMembers)) or 40) or 40
    for i = 1, math.min(40, math.max(0, n)) do
      RecordUnitClass("raid" .. i)
    end
  else
    for i = 1, 4 do
      RecordUnitClass("party" .. i)
    end
  end
  if type(GetRaidRosterInfo) == "function" and type(GetNumGroupMembers) == "function" then
    local count = tonumber(Read(GetNumGroupMembers)) or 0
    for i = 1, math.min(40, math.max(0, count)) do
      local ok, rName, _, _, _, _, rFile = pcall(GetRaidRosterInfo, i)
      if ok then
        local norm = NormalizeClassFile(rFile)
        rName = Plain(rName)
        if norm and type(rName) == "string" and rName ~= "" then
          StoreNameClass(rName, norm)
        end
      end
    end
  end
end

function Chat.RecordPlayerClass(name, classFile)
  StoreNameClass(name, classFile)
end

local function LookupClass(name, isSelf)
  if isSelf then
    local mine = UnitClassFile("player")
    if mine then return mine end
  end
  if type(name) ~= "string" or name == "" then return nil end
  local lower = name:lower()
  local cls = rosterClasses[lower]
  if cls then return cls end
  local short = lower:match("^([^%-]+)%-")
  if short and rosterClasses[short] then return rosterClasses[short] end
  RefreshRosterClasses()
  cls = rosterClasses[lower]
  if not cls and short then cls = rosterClasses[short] end
  return cls
end

local function UpsertRoll(rec, name, choice, rollNum, isSelf, explicitClass)
  if not rec then return end
  local mine = isSelf == true or IsMe(name)
  local displayName = mine and PlayerName() or Plain(name)
  if type(displayName) ~= "string" or displayName == "" then return end
  local targetKey = displayName:lower()
  local entry
  for i = 1, #rec.rolls do
    local existing = rec.rolls[i]
    if type(existing.name) == "string" and existing.name:lower() == targetKey then
      entry = existing
      break
    end
  end
  if not entry then
    entry = { name = displayName, isMe = mine }
    rec.rolls[#rec.rolls + 1] = entry
  end
  if explicitClass then
    entry.classFile = explicitClass
  elseif not entry.classFile then
    entry.classFile = LookupClass(displayName, mine)
  end
  local lockedFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
  local addingMissingRoll = (type(rollNum) == "number" and rollNum > 0)
    and not (type(entry.roll) == "number" and entry.roll > 0)
  if choice and not (lockedFinal and entry.choice and not addingMissingRoll) then
    entry.choice = choice
  end
  if type(rollNum) == "number" and rollNum > 0 then
    if not (lockedFinal and type(entry.roll) == "number" and entry.roll > 0) then
      entry.roll = rollNum
    end
  end
  if mine then
    entry.isMe = true
    local addingMyRoll = (type(rollNum) == "number" and rollNum > 0)
      and not (type(rec.myRoll) == "number" and rec.myRoll > 0)
    if choice and not (lockedFinal and rec.myChoice and not addingMyRoll) then
      rec.myChoice = choice
    end
    if type(rollNum) == "number" and rollNum > 0 then
      if not (lockedFinal and type(rec.myRoll) == "number" and rec.myRoll > 0) then
        rec.myRoll = rollNum
      end
    end
  end
end

local function SyncWinnerFromRolls(rec)
  if not rec or not rec.winner then return end
  for i = 1, #rec.rolls do
    local r = rec.rolls[i]
    if SamePlayer(r.name, rec.winner) or (rec.winnerIsMe and r.isMe) then
      if r.roll and not rec.winnerRoll then rec.winnerRoll = r.roll end
      if r.choice and not rec.winnerChoice then rec.winnerChoice = r.choice end
      if r.classFile and not rec.winnerClass then rec.winnerClass = r.classFile end
      break
    end
  end
end

-- Formatting (collapsed 1-line summary & expanded multi-line breakdown) -----------------------------------

local function CountParticipants(rec)
  local rollCount, passCount = 0, 0
  for i = 1, #rec.rolls do
    local r = rec.rolls[i]
    local isPass = (r.choice == "pass" or r.choice == "autopass") and not (type(r.roll) == "number" and r.roll > 0)
    if isPass then
      passCount = passCount + 1
    else
      rollCount = rollCount + 1
    end
  end
  return rollCount, passCount
end

local function ChoiceTag(choice)
  local meta = choice and CHOICE_META[choice]
  if not meta then return nil end
  return meta.color .. meta.label .. "|r"
end

local function FormatParen(choice, rollNum, isWinner)
  local tag = ChoiceTag(choice)
  local nCol = isWinner and WIN_NUM_COLOR or NUM_COLOR
  if tag and type(rollNum) == "number" and rollNum > 0 then
    return (" %s(|r%s %s%d|r%s)|r"):format(SEP_COLOR, tag, nCol, rollNum, SEP_COLOR)
  elseif tag then
    return (" %s(|r%s%s)|r"):format(SEP_COLOR, tag, SEP_COLOR)
  elseif type(rollNum) == "number" and rollNum > 0 then
    return (" %s(|r%s%d|r%s)|r"):format(SEP_COLOR, nCol, rollNum, SEP_COLOR)
  end
  return ""
end

local function Spacer(px)
  local w = math.floor((px or 0) + 0.5)
  if w <= 0 then return "" end
  return ("|T%s:1:%d|t"):format(SPACER_TEX, w)
end

local function ChatFrameWidth(chatFrame)
  if chatFrame and type(chatFrame.GetWidth) == "function" then
    local w = tonumber(Read(chatFrame.GetWidth, chatFrame))
    if w and w > 100 then return w end
  end
  return DEFAULT_CHAT_WIDTH
end

local function SyncMeasureFont(chatFrame)
  if not measureFS and not measureFrame and type(CreateFrame) == "function" then
    local ok, f = pcall(CreateFrame, "Frame", nil, UIParent)
    if ok and f then
      if type(f.Hide) == "function" then pcall(f.Hide, f) end
      measureFrame = f
      if type(f.CreateFontString) == "function" then
        local okFS, fs = pcall(f.CreateFontString, f, nil, "ARTWORK")
        if okFS and fs then measureFS = fs end
      end
    end
  end
  if measureFS and chatFrame and type(chatFrame.GetFont) == "function" and type(measureFS.SetFont) == "function" then
    local ok, font, size, flags = pcall(chatFrame.GetFont, chatFrame)
    if ok and type(Plain(font)) == "string" and type(Plain(size)) == "number" then
      pcall(measureFS.SetFont, measureFS, Plain(font), Plain(size), Plain(flags) or "")
    end
  end
  return measureFS
end

local function MeasureTextPx(plainStr, chatFrame)
  if type(plainStr) ~= "string" or plainStr == "" then return 0 end
  local maxW = math.max(48, math.ceil(#plainStr * 22) + 16)
  local fs = SyncMeasureFont(chatFrame)
  if fs and type(fs.SetText) == "function" then
    local ok = pcall(fs.SetText, fs, plainStr)
    if ok then
      local w
      if type(fs.GetUnboundedStringWidth) == "function" then
        w = tonumber(Read(fs.GetUnboundedStringWidth, fs))
        if not (w and w == w and w > 0 and w < math.huge and w <= maxW) then w = nil end
      end
      if not w and type(fs.GetStringWidth) == "function" then
        w = tonumber(Read(fs.GetStringWidth, fs))
        if not (w and w == w and w > 0 and w < math.huge and w <= maxW) then w = nil end
      end
      if w then return w end
    end
  end
  return #plainStr * 6.8
end

local function NameHashIndex(key, count)
  local h = 0
  for i = 1, #key do
    h = (h * 31 + key:byte(i)) % 2147483647
  end
  return (h % count) + 1
end

local function AssignRollColors(rec, buckets)
  local colorByKey = {}
  local seenClass = {}
  local usedFallback = {}

  local function assignOne(name, classFile, isSelf)
    if type(name) ~= "string" or name == "" then return end
    local key = name:lower()
    if colorByKey[key] then
      if isSelf then colorByKey.__me__ = colorByKey[key] end
      return
    end
    local cls = classFile or LookupClass(name, isSelf)
    local shades = cls and CLASS_SHADES[cls] or nil
    local col
    if shades then
      local count = (seenClass[cls] or 0) + 1
      seenClass[cls] = count
      col = shades[((count - 1) % #shades) + 1]
    else
      local idx = NameHashIndex(key, #FALLBACK_COLORS)
      local tries = 0
      while usedFallback[idx] and tries < #FALLBACK_COLORS do
        idx = (idx % #FALLBACK_COLORS) + 1
        tries = tries + 1
      end
      usedFallback[idx] = true
      col = FALLBACK_COLORS[idx]
    end
    colorByKey[key] = col
    if isSelf then colorByKey.__me__ = col end
  end

  for i = 1, #EXPAND_GROUPS do
    local list = buckets[EXPAND_GROUPS[i].key]
    if list then
      for j = 1, #list do
        local r = list[j]
        assignOne(r.name, r.classFile, r.isMe)
      end
    end
  end
  if type(rec.winner) == "string" and rec.winner ~= "" then
    assignOne(rec.winner, rec.winnerClass, rec.winnerIsMe == true)
  end
  if rec.myChoice or (type(rec.myRoll) == "number" and rec.myRoll > 0) then
    assignOne(PlayerName(), nil, true)
  end
  return colorByKey
end

local function ColorForRoll(colorByKey, name, isSelf)
  if isSelf and colorByKey.__me__ then return colorByKey.__me__ end
  if type(name) == "string" and name ~= "" then
    local c = colorByKey[name:lower()]
    if c then return c end
  end
  return "|cffffffff"
end

local function HasExpandableDetails(rec, rollCount)
  if rec.allPassed and rollCount == 0 then return false end
  return #rec.rolls > 1
end

local function BuildGroupedRolls(rec)
  local buckets = {}
  for i = 1, #EXPAND_GROUPS do
    buckets[EXPAND_GROUPS[i].key] = {}
  end
  for i = 1, #rec.rolls do
    local r = rec.rolls[i]
    local gkey = r.choice
    if gkey == "autopass" or not buckets[gkey] then
      gkey = (type(r.roll) == "number" and r.roll > 0) and "greed" or "pass"
    end
    buckets[gkey][#buckets[gkey] + 1] = r
  end
  for _, list in pairs(buckets) do
    table.sort(list, function(a, b)
      local ra, rb = tonumber(a.roll) or 0, tonumber(b.roll) or 0
      if ra ~= rb then return ra > rb end
      return (a.name or ""):lower() < (b.name or ""):lower()
    end)
  end
  return buckets
end

local function RollBadge(isWin, isMe)
  if isWin then return " " .. WIN_ICON, WIN_ICON_WIDTH end
  if isMe then return " " .. SELF_ICON, SELF_ICON_WIDTH end
  return "", 0
end

function Chat.FormatMessage(rec, expanded, chatFrame)
  if type(rec) ~= "table" then return "" end
  local itemText = (type(rec.link) == "string" and rec.link ~= "") and rec.link or ItemDisplayName(rec.link)
  local rollCount = CountParticipants(rec)
  local canExpand = HasExpandableDetails(rec, rollCount)
  local isExpanded = expanded == true and canExpand
  local buckets = BuildGroupedRolls(rec)
  local colorByKey = AssignRollColors(rec, buckets)

  local header
  if rec.allPassed and rollCount == 0 then
    header = ("%s %s·|r %sAll passed|r"):format(itemText, SEP_COLOR, MUTED_COLOR)
  elseif rec.winnerIsMe then
    local paren = FormatParen(rec.winnerChoice or rec.myChoice, rec.winnerRoll or rec.myRoll, true)
    header = ("%s %s·|r |cff5ee89cYou won|r%s"):format(itemText, SEP_COLOR, paren)
  else
    local winnerName = (type(rec.winner) == "string" and rec.winner ~= "") and rec.winner or "Unknown"
    local winnerCol = ColorForRoll(colorByKey, winnerName, false)
    local paren = FormatParen(rec.winnerChoice, rec.winnerRoll, true)
    local myPart = ""
    if rec.myChoice or (type(rec.myRoll) == "number" and rec.myRoll > 0) then
      local myCol = ColorForRoll(colorByKey, PlayerName(), true)
      local myTag = ChoiceTag(rec.myChoice)
      local hasRoll = type(rec.myRoll) == "number" and rec.myRoll > 0
      if (rec.myChoice == "pass" or rec.myChoice == "autopass") and not hasRoll then
        myPart = (" %s·|r %sYou|r %sPass|r"):format(SEP_COLOR, myCol, MUTED_COLOR)
      elseif hasRoll and rec.myChoice and rec.myChoice == rec.winnerChoice then
        myPart = (" %s·|r %sYou|r %s%d|r"):format(SEP_COLOR, myCol, NUM_COLOR, rec.myRoll)
      elseif myTag and hasRoll then
        myPart = (" %s·|r %sYou|r %s %s%d|r"):format(SEP_COLOR, myCol, myTag, NUM_COLOR, rec.myRoll)
      elseif myTag then
        myPart = (" %s·|r %sYou|r %s"):format(SEP_COLOR, myCol, myTag)
      elseif hasRoll then
        myPart = (" %s·|r %sYou|r %s%d|r"):format(SEP_COLOR, myCol, NUM_COLOR, rec.myRoll)
      end
    end
    header = ("%s %s·|r %s%s|r%s%s"):format(itemText, SEP_COLOR, winnerCol, winnerName, paren, myPart)
  end

  if canExpand then
    local badge
    if isExpanded then
      badge = "[Hide]"
    elseif rollCount >= 2 then
      badge = ("[+%d]"):format(rollCount)
    else
      badge = "[+Details]"
    end
    header = header .. (" %s|H%s%d|h%s|h|r"):format(LINK_COLOR, LINK_PREFIX, rec.id, badge)
  end

  if not isExpanded then
    return header
  end

  local avail = math.max(220, ChatFrameWidth(chatFrame) - 44)
  local numColW = math.ceil(MeasureTextPx("100", chatFrame))
  local gutter = 14
  local lines = { header }

  for i = 1, #EXPAND_GROUPS do
    local g = EXPAND_GROUPS[i]
    local list = buckets[g.key]
    if list and #list > 0 then
      if g.key == "pass" and #list > PASS_SUMMARY_THRESHOLD then
        lines[#lines + 1] = ("  %s%s|r %s(%d):|r %s%d players passed|r"):format(
          g.color, g.label, SEP_COLOR, #list, MUTED_COLOR, #list)
      else
        lines[#lines + 1] = ("  %s%s|r %s(%d):|r"):format(g.color, g.label, SEP_COLOR, #list)
        local cells = {}
        local maxW = 0
        for j = 1, #list do
          local r = list[j]
          local who = r.isMe and "You" or (r.name or "?")
          local isWin = (rec.winnerIsMe and r.isMe) or (rec.winner and SamePlayer(r.name, rec.winner))
          local nameCol = ColorForRoll(colorByKey, r.name, r.isMe)
          local textStr, cellW
          if g.key ~= "pass" and type(r.roll) == "number" and r.roll > 0 then
            local numText = tostring(r.roll)
            local numW = MeasureTextPx(numText, chatFrame)
            local numPad = math.max(0, numColW - numW)
            local nCol = isWin and WIN_NUM_COLOR or NUM_COLOR
            local badge, badgeW = RollBadge(isWin, r.isMe)
            textStr = ("%s%s%s|r%s%s%s|r%s"):format(
              Spacer(numPad), nCol, numText, Spacer(6), nameCol, who, badge)
            cellW = numColW + 6 + MeasureTextPx(who, chatFrame) + badgeW
          else
            local badge, badgeW = RollBadge(false, r.isMe)
            textStr = ("%s%s|r%s"):format(nameCol, who, badge)
            cellW = MeasureTextPx(who, chatFrame) + badgeW
          end
          if cellW > maxW then maxW = cellW end
          cells[j] = { text = textStr, w = cellW }
        end

        local colW = math.ceil(maxW) + 12
        local cols = math.max(1, math.min(3, math.floor((avail + gutter) / (colW + gutter))))
        cols = math.min(cols, #cells)

        for rowStart = 1, #cells, cols do
          local rowParts = { Spacer(18) }
          for c = 0, cols - 1 do
            local idx = rowStart + c
            local cell = cells[idx]
            if not cell then break end
            rowParts[#rowParts + 1] = cell.text
            if c < cols - 1 and idx < #cells then
              local pad = math.max(10, (colW - cell.w) + gutter)
              rowParts[#rowParts + 1] = Spacer(pad)
            end
          end
          lines[#lines + 1] = table.concat(rowParts)
        end
      end
    end
  end
  return table.concat(lines, "\n")
end

-- In-place ScrollingMessageFrame transformation -----------------------------------------------------------

local function ApplyRecordToFrame(rec, chatFrame, wantExpanded)
  if not (rec and chatFrame) then return false end
  if type(chatFrame.TransformMessages) ~= "function" then return false end
  local rollCount = CountParticipants(rec)
  local canExpand = HasExpandableDetails(rec, rollCount)
  local finalExpanded = wantExpanded == true and canExpand
  local newBody = Chat.FormatMessage(rec, finalExpanded, chatFrame)
  local oldBody = rec.renderedByFrame[chatFrame] or rec.lastText
  local marker = "|H" .. LINK_PREFIX .. tostring(rec.id) .. "|h"
  local matched = false

  local function predicate(message)
    if not Readable(message) or type(message) ~= "string" then return false end
    if message:find(marker, 1, true) ~= nil then return true end
    if type(oldBody) == "string" and oldBody ~= "" and message:find(oldBody, 1, true) ~= nil then
      return true
    end
    return false
  end

  local function transform(message, r, g, b, ...)
    matched = true
    local prefix = ""
    if Readable(message) and type(message) == "string" then
      local s
      if type(oldBody) == "string" and oldBody ~= "" then
        s = message:find(oldBody, 1, true)
      end
      if not s and type(rec.link) == "string" and rec.link ~= "" then
        s = message:find(rec.link, 1, true)
      end
      if s and s > 1 then
        prefix = message:sub(1, s - 1)
      end
    end
    return prefix .. newBody, r, g, b, ...
  end

  pcall(chatFrame.TransformMessages, chatFrame, predicate, transform)
  if matched then
    rec.expandedFrames[chatFrame] = finalExpanded
    rec.renderedByFrame[chatFrame] = newBody
    rec.lastText = newBody
  end
  return matched
end

local function UpdateRenderedFrames(rec)
  if not rec then return end
  local frames = {}
  for frame in pairs(rec.renderedByFrame) do
    frames[#frames + 1] = frame
  end
  for i = 1, #frames do
    local frame = frames[i]
    ApplyRecordToFrame(rec, frame, rec.expandedFrames[frame] == true)
  end
  NotifyListeners(rec, "updated")
end

-- Hover tooltip preview (shared by chat hyperlink hover & LootRollDrawer cards) ---------------------------

local QUALITY_FALLBACK_RGB = {
  [0] = { 0.62, 0.62, 0.62 },
  [1] = { 1.00, 1.00, 1.00 },
  [2] = { 0.12, 1.00, 0.00 },
  [3] = { 0.00, 0.44, 0.87 },
  [4] = { 0.64, 0.21, 0.93 },
  [5] = { 1.00, 0.50, 0.00 },
}

local function ItemQualityRGB(link, quality)
  if type(link) == "string" then
    local rh, gh, bh = link:match("|c%x%x(%x%x)(%x%x)(%x%x)")
    if rh and gh and bh then
      local r, g, b = tonumber(rh, 16), tonumber(gh, 16), tonumber(bh, 16)
      if r and g and b then return r / 255, g / 255, b / 255 end
    end
    if quality == nil then
      quality = tonumber(link:match("|cnIQ(%d+):"))
    end
  end
  if type(quality) == "number" then
    if type(ITEM_QUALITY_COLORS) == "table" and type(ITEM_QUALITY_COLORS[quality]) == "table" then
      local c = ITEM_QUALITY_COLORS[quality]
      if c.r and c.g and c.b then return c.r, c.g, c.b end
    end
    local fb = QUALITY_FALLBACK_RGB[quality]
    if fb then return fb[1], fb[2], fb[3] end
  end
  return 1, 1, 1
end

local function AddTooltipRow(leftText, rightText, lr, lg, lb, rr, rg, rb)
  if GameTooltip and type(GameTooltip.AddDoubleLine) == "function" then
    pcall(GameTooltip.AddDoubleLine, GameTooltip, leftText, rightText, lr or 1, lg or 1, lb or 1, rr or 1, rg or 1, rb or 1)
  elseif GameTooltip and type(GameTooltip.AddLine) == "function" then
    pcall(GameTooltip.AddLine, GameTooltip, leftText .. "  " .. rightText, lr or 1, lg or 1, lb or 1)
  end
end

function Chat.PopulateHoverTooltip(rec, owner, anchor, footerText)
  if not (rec and GameTooltip and type(GameTooltip.SetOwner) == "function") then return end
  owner = owner or GeneralFrame() or UIParent
  tooltipOwner = owner
  pcall(GameTooltip.SetOwner, GameTooltip, owner, anchor or "ANCHOR_CURSOR")
  if type(GameTooltip.ClearLines) == "function" then
    pcall(GameTooltip.ClearLines, GameTooltip)
  end
  local title = (type(rec.link) == "string" and rec.link ~= "") and ItemDisplayName(rec.link) or (rec.name or "Item")
  local tr, tg, tb = ItemQualityRGB(rec.link, rec.quality)
  pcall(GameTooltip.SetText, GameTooltip, title, tr, tg, tb)
  if rec.isWorld and type(rec.zone) == "string" and rec.zone ~= "" then
    pcall(GameTooltip.AddLine, GameTooltip, "World Loot · " .. rec.zone, 0.56, 0.62, 0.70)
  end

  local buckets = BuildGroupedRolls(rec)
  local colorByKey = AssignRollColors(rec, buckets)
  local activeTotal = 0
  for i = 1, #EXPAND_GROUPS do
    local g = EXPAND_GROUPS[i]
    if g.key ~= "pass" and buckets[g.key] then
      activeTotal = activeTotal + #buckets[g.key]
    end
  end

  if rec.allPassed and activeTotal == 0 then
    pcall(GameTooltip.AddLine, GameTooltip, "All passed", 0.60, 0.64, 0.68)
  elseif activeTotal == 0 then
    if rec.winnerIsMe then
      pcall(GameTooltip.AddLine, GameTooltip,
        "|cff5ee89cYou won|r" .. FormatParen(rec.winnerChoice or rec.myChoice, rec.winnerRoll or rec.myRoll, true),
        0.88, 0.90, 0.94)
    elseif rec.winner then
      local wCol = ColorForRoll(colorByKey, rec.winner, false)
      pcall(GameTooltip.AddLine, GameTooltip,
        ("%s%s|r%s"):format(wCol, rec.winner, FormatParen(rec.winnerChoice, rec.winnerRoll, true)),
        0.88, 0.90, 0.94)
    end
  end

  local passList = buckets.pass
  if activeTotal > TOOLTIP_RAID_THRESHOLD then
    -- Paired 2-column columnar raid hover layout (matches inline chat & drawer)
    local function formatRaidCell(r, isPass)
      local who = r.isMe and "You" or (r.name or "?")
      local nameCol = ColorForRoll(colorByKey, r.name, r.isMe)
      if isPass then
        local badge = RollBadge(false, r.isMe)
        return ("%s%s|r%s"):format(nameCol, who, badge)
      end
      local isWin = (rec.winnerIsMe and r.isMe) or (rec.winner and SamePlayer(r.name, rec.winner))
      local badge = RollBadge(isWin, r.isMe)
      if type(r.roll) == "number" and r.roll > 0 then
        return ("%s%d|r  %s%s|r%s"):format(isWin and WIN_NUM_COLOR or NUM_COLOR, r.roll, nameCol, who, badge)
      end
      return ("%s%s|r%s"):format(nameCol, who, badge)
    end

    local shown = 0
    for i = 1, #EXPAND_GROUPS do
      local g = EXPAND_GROUPS[i]
      local list = buckets[g.key]
      if g.key ~= "pass" and list and #list > 0 then
        if shown >= TOOLTIP_MAX_RAID_ACTIVE then break end
        pcall(GameTooltip.AddLine, GameTooltip, ("%s%s|r %s(%d)|r"):format(g.color, g.label, SEP_COLOR, #list), 0.90, 0.92, 0.96)
        for j = 1, #list, 2 do
          if shown >= TOOLTIP_MAX_RAID_ACTIVE then break end
          local leftCell = formatRaidCell(list[j], false)
          shown = shown + 1
          local rightCell = " "
          if list[j + 1] and shown < TOOLTIP_MAX_RAID_ACTIVE then
            rightCell = formatRaidCell(list[j + 1], false)
            shown = shown + 1
          end
          AddTooltipRow(leftCell, rightCell)
        end
      end
    end

    if activeTotal > shown then
      pcall(GameTooltip.AddLine, GameTooltip, ("+ %d more rolls"):format(activeTotal - shown), 0.60, 0.64, 0.68)
    end

    if passList and #passList > 0 then
      if #passList > PASS_SUMMARY_THRESHOLD then
        AddTooltipRow(
          ("%sPass|r %s(%d)|r"):format(MUTED_COLOR, SEP_COLOR, #passList),
          MUTED_COLOR .. tostring(#passList) .. " players passed|r"
        )
      else
        pcall(GameTooltip.AddLine, GameTooltip, ("%sPass|r %s(%d)|r"):format(MUTED_COLOR, SEP_COLOR, #passList), 0.60, 0.64, 0.68)
        for j = 1, #passList, 2 do
          local leftCell = formatRaidCell(passList[j], true)
          local rightCell = passList[j + 1] and formatRaidCell(passList[j + 1], true) or " "
          AddTooltipRow(leftCell, rightCell)
        end
      end
    end
  else
    -- Standard 5-man / small roll layout: Player Name (LEFT) | Choice Roll (RIGHT)
    for i = 1, #EXPAND_GROUPS do
      local g = EXPAND_GROUPS[i]
      local list = buckets[g.key]
      if g.key ~= "pass" and list and #list > 0 then
        for j = 1, #list do
          local r = list[j]
          local who = r.isMe and "You" or (r.name or "?")
          local isWin = (rec.winnerIsMe and r.isMe) or (rec.winner and SamePlayer(r.name, rec.winner))
          local nameCol = ColorForRoll(colorByKey, r.name, r.isMe)
          local badge = RollBadge(isWin, r.isMe)
          local left = ("%s%s|r%s"):format(nameCol, who, badge)
          local right
          if type(r.roll) == "number" and r.roll > 0 then
            right = ("%s%s|r  %s%d|r"):format(g.color, g.label, isWin and WIN_NUM_COLOR or NUM_COLOR, r.roll)
          else
            right = ("%s%s|r"):format(g.color, g.label)
          end
          AddTooltipRow(left, right)
        end
      end
    end

    if passList and #passList > 0 then
      if #passList > PASS_SUMMARY_THRESHOLD then
        AddTooltipRow(MUTED_COLOR .. "Pass|r", MUTED_COLOR .. tostring(#passList) .. " players passed|r")
      else
        for j = 1, #passList do
          local r = passList[j]
          local who = r.isMe and "You" or (r.name or "?")
          local nameCol = ColorForRoll(colorByKey, r.name, r.isMe)
          local badge = RollBadge(false, r.isMe)
          AddTooltipRow(("%s%s|r%s"):format(nameCol, who, badge), MUTED_COLOR .. "Pass|r")
        end
      end
    end
  end

  if type(footerText) == "table" then
    for i = 1, #footerText do
      local row = footerText[i]
      if type(row) == "table" and row[1] then
        AddTooltipRow(row[1], row[2] or " ", 0.56, 0.64, 0.74, 0.56, 0.64, 0.74)
      elseif type(row) == "string" and row ~= "" then
        pcall(GameTooltip.AddLine, GameTooltip, row, 0.40, 0.78, 1.0, true)
      end
    end
  elseif type(footerText) == "string" and footerText ~= "" then
    pcall(GameTooltip.AddLine, GameTooltip, footerText, 0.40, 0.78, 1.0, true)
  end
  if type(GameTooltip.Show) == "function" then
    pcall(GameTooltip.Show, GameTooltip)
  end
end

function Chat.HideHoverTooltip(owner)
  local checkOwner = owner or tooltipOwner
  if not owner or owner == tooltipOwner then
    tooltipRecordID = nil
    tooltipOwner = nil
  end
  if GameTooltip and type(GameTooltip.Hide) == "function" then
    if not checkOwner or type(GameTooltip.IsOwned) ~= "function" or Read(GameTooltip.IsOwned, GameTooltip, checkOwner) == true then
      pcall(GameTooltip.Hide, GameTooltip)
    end
  end
end

local function ShowHoverTooltip(rec, chatFrame)
  if not rec then return end
  local owner = chatFrame or GeneralFrame() or UIParent
  tooltipRecordID = rec.id
  local expanded = chatFrame and rec.expandedFrames[chatFrame] == true
  Chat.PopulateHoverTooltip(rec, owner, "ANCHOR_CURSOR", expanded and "Click to collapse in chat" or "Click to expand in chat")
end

local function HideHoverTooltip()
  if not tooltipRecordID then return end
  Chat.HideHoverTooltip(tooltipOwner)
end

Chat.BuildGroupedRolls = BuildGroupedRolls
Chat.AssignRollColors = AssignRollColors
Chat.ColorForRoll = ColorForRoll
Chat.ItemQualityRGB = ItemQualityRGB
Chat.ItemDisplayName = ItemDisplayName
Chat.LookupClass = LookupClass
Chat.CountParticipants = CountParticipants
Chat.HasExpandableDetails = HasExpandableDetails
Chat.SamePlayer = SamePlayer
Chat.FormatParen = FormatParen
Chat.ChoiceTag = ChoiceTag
Chat.Constants = {
  EXPAND_GROUPS = EXPAND_GROUPS,
  CHOICE_META = CHOICE_META,
  WIN_ICON = WIN_ICON,
  SELF_ICON = SELF_ICON,
  WIN_NUM_COLOR = WIN_NUM_COLOR,
  NUM_COLOR = NUM_COLOR,
  MUTED_COLOR = MUTED_COLOR,
  SEP_COLOR = SEP_COLOR,
  PASS_SUMMARY_THRESHOLD = PASS_SUMMARY_THRESHOLD,
}

function Chat.RecentRecords()
  return records
end

function Chat.AddListener(fn)
  if type(fn) ~= "function" then return end
  for i = 1, #listeners do
    if listeners[i] == fn then return end
  end
  listeners[#listeners + 1] = fn
end

function Chat.Toggle(id, chatFrame)
  local rec = recordsByID[tonumber(id)]
  if not rec then return false end
  local frame = chatFrame or GeneralFrame()
  if not frame then return false end
  local wantExpanded = rec.expandedFrames[frame] ~= true
  local ok = ApplyRecordToFrame(rec, frame, wantExpanded)
  if ok and tooltipRecordID == rec.id then
    ShowHoverTooltip(rec, frame)
  end
  return ok
end

function Chat.GetRecord(id)
  return recordsByID[tonumber(id)]
end

-- CHAT_MSG_LOOT ingestion & filtering ---------------------------------------------------------------------

local function CacheLineDecision(lineID, decision)
  if type(lineID) ~= "number" or lineID <= 0 then return end
  if lineDecisions[lineID] == nil then
    lineOrder[#lineOrder + 1] = lineID
    while #lineOrder > MAX_LINE_CACHE do
      local oldID = table.remove(lineOrder, 1)
      lineDecisions[oldID] = nil
    end
  end
  lineDecisions[lineID] = decision
end

-- Strict bare-link check for LOOT_ROLL_STARTED: strips only |HlootHistory:...|h prefix and requires
-- the entire remaining message to be a single item hyperlink with zero extra words so unrecognized
-- winner/roll lines are NEVER silently swallowed by a ^(.+)$ pattern.
local function ExtractBareItemLink(text)
  local body = text:gsub("|HlootHistory:[^|]*|h.-|h:?%s*", "")
  body = body:gsub("^%s+", ""):gsub("%s+$", "")
  if body:match("^|cn[^:]+:|Hitem:[^|]+|h%[[^%]]+%]|h|r$")
      or body:match("^|c%x%x%x%x%x%x%x%x|Hitem:[^|]+|h%[[^%]]+%]|h|r$")
      or body:match("^|Hitem:[^|]+|h%[[^%]]+%]|h$") then
    return body
  end
  return nil
end

-- Defensive fallback for |HlootHistory: winner lines if a Forever hotfix adds a new NO_SPAM variant.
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

local function ForwardLiveVote(link, rollID, lhID, name, choice, rollNum)
  if not (Helper.LootRoll and type(Helper.LootRoll.RecordLiveVote) == "function") then return end
  if type(name) ~= "string" or name == "" or IsMe(name) then return end
  pcall(Helper.LootRoll.RecordLiveVote, link, rollID, lhID, Plain(name) or name, choice, rollNum, LookupClass(name, false))
end

local function IngestChatMessage(text, lineID)
  local hasLineID = type(lineID) == "number" and lineID > 0
  if hasLineID and lineDecisions[lineID] ~= nil then
    return lineDecisions[lineID]
  end
  local nowClock = Clock()
  if not hasLineID then
    for i = #zeroLineCache, 1, -1 do
      local entry = zeroLineCache[i]
      if entry and entry.text == text and (nowClock - entry.at) <= 0.5 then
        return entry.decision
      end
    end
  end

  local p = Patterns()
  local lhID = ParseLootHistoryID(text)
  local hasLhTag = text:find("|HlootHistory:", 1, true) ~= nil
  local decision = { action = "pass" }

  local function finish(act, rec)
    decision = { action = act, rec = rec }
    if hasLineID then
      CacheLineDecision(lineID, decision)
    else
      zeroLineCache[#zeroLineCache + 1] = { text = text, at = nowClock, decision = decision }
      while #zeroLineCache > MAX_LINE_CACHE do
        table.remove(zeroLineCache, 1)
      end
    end
    if act == "replace" and rec then
      NotifyListeners(rec, "resolved")
    end
    return decision
  end

  local function finishResolved(rec, wasFinal)
    local upgraded = (rec.resolvedByLootItem == true)
    rec.resolvedByLootItem = nil
    rec.resolved = true
    rec.resolvedAt = rec.resolvedAt or Clock()
    if wasFinal then
      UpdateRenderedFrames(rec)
      return finish("suppress", rec)
    end
    if upgraded then
      UpdateRenderedFrames(rec)
      NotifyListeners(rec, "resolved")
      if next(rec.renderedByFrame) ~= nil then
        return finish("suppress", rec)
      end
    end
    return finish("replace", rec)
  end

  -- 1. Resolution: no-spam winner lines
  for i = 1, #p.noSpam do
    local ns = p.noSpam[i]
    local a = MatchPattern(ns.p, text)
    if a then
      local link, num, name = ExtractRollArgs(a)
      if link then
        if ns.me or not name then name = PlayerName() end
        local winName = (ns.me or IsMe(name)) and PlayerName() or name
        local rec = GetOrCreateRecord(link, lhID, "resolve", nil, { winnerName = winName, winnerRoll = num })
        local wasFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
        UpsertRoll(rec, name, ns.kind, num, ns.me)
        rec.winner = winName
        rec.winnerIsMe = ns.me or IsMe(name)
        if num then rec.winnerRoll = num end
        rec.winnerChoice = ns.kind
        return finishResolved(rec, wasFinal)
      end
    end
  end

  -- 2. Resolution: You won
  local a = MatchPattern(p.youWon, text)
  if a then
    local link = ExtractRollArgs(a)
    if link then
      local rec = GetOrCreateRecord(link, lhID, "resolve", nil, { winnerName = PlayerName() })
      local wasFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
      rec.winner = PlayerName()
      rec.winnerIsMe = true
      rec.winnerRoll = rec.myRoll or rec.winnerRoll
      rec.winnerChoice = rec.myChoice or rec.winnerChoice
      SyncWinnerFromRolls(rec)
      return finishResolved(rec, wasFinal)
    end
  end

  -- 3. Resolution: Other player won
  a = MatchPattern(p.won, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    if link and name then
      local winName = IsMe(name) and PlayerName() or name
      local rec = GetOrCreateRecord(link, lhID, "resolve", nil, { winnerName = winName })
      local wasFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
      rec.winner = winName
      rec.winnerIsMe = IsMe(name)
      SyncWinnerFromRolls(rec)
      return finishResolved(rec, wasFinal)
    end
  end

  -- 4. Resolution: Everyone passed
  a = MatchPattern(p.allPassed, text)
  if a then
    local link = ExtractRollArgs(a)
    if link then
      local rec = GetOrCreateRecord(link, lhID, "resolve", nil, { allPassed = true })
      local wasFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
      rec.allPassed = true
      return finishResolved(rec, wasFinal)
    end
  end

  -- 5. Numeric roll results (suppress; update already-printed line if arriving late!)
  local function handleRolled(kind, args)
    local link, num, name = ExtractRollArgs(args)
    if not link or not name then return nil end
    local rec = GetOrCreateRecord(link, lhID, true, name, { rollNum = num })
    UpsertRoll(rec, name, kind, num)
    if not IsMe(name) then
      ForwardLiveVote(link, rec.rollID, lhID, name, kind, num)
    end
    if rec.resolved then
      SyncWinnerFromRolls(rec)
      UpdateRenderedFrames(rec)
    end
    return finish("suppress", rec)
  end

  a = MatchPattern(p.rolledNeed, text) or MatchPattern(p.rolledNeedOS, text) or MatchPattern(p.rolledNeedBonus, text)
  if a then return handleRolled("need", a) or finish("pass") end

  a = MatchPattern(p.rolledGreed, text)
  if a then return handleRolled("greed", a) or finish("pass") end

  a = MatchPattern(p.rolledDE, text)
  if a then return handleRolled("disenchant", a) or finish("pass") end

  a = MatchPattern(p.rolledTransmog, text)
  if a then return handleRolled("transmog", a) or finish("pass") end

  -- 6. LOOT_ROLL_LOST_ROLL ("You have rolled Need - 42 for: [Item]")
  a = MatchPattern(p.lostRoll, text)
  if a then
    local link, num, choiceWord = ExtractRollArgs(a)
    if link then
      local kind = NormalizeChoiceWord(choiceWord) or "greed"
      local rec = GetOrCreateRecord(link, lhID, true, PlayerName())
      UpsertRoll(rec, PlayerName(), kind, num, true)
      if rec.resolved then
        SyncWinnerFromRolls(rec)
        UpdateRenderedFrames(rec)
      end
      return finish("suppress", rec)
    end
  end

  -- 7. Selection lines (suppress)
  local function handleSelfSelection(kind, args)
    local link = ExtractRollArgs(args)
    if not link then return nil end
    local rec = GetOrCreateRecord(link, lhID, false, PlayerName(), { isSelection = true, choice = kind })
    UpsertRoll(rec, PlayerName(), kind, nil, true)
    return finish("suppress", rec)
  end

  a = MatchPattern(p.needSelf, text) or MatchPattern(p.needSelfOS, text)
  if a then return handleSelfSelection("need", a) or finish("pass") end

  a = MatchPattern(p.greedSelf, text)
  if a then return handleSelfSelection("greed", a) or finish("pass") end

  a = MatchPattern(p.passSelf, text)
  if a then return handleSelfSelection("pass", a) or finish("pass") end

  a = MatchPattern(p.passSelfAuto, text)
  if a then return handleSelfSelection("autopass", a) or finish("pass") end

  a = MatchPattern(p.deSelf, text)
  if a then return handleSelfSelection("disenchant", a) or finish("pass") end

  a = MatchPattern(p.passAuto, text) or MatchPattern(p.passAutoF, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    if link then
      local who = (not name or IsMe(name)) and PlayerName() or name
      local ch = (not name or IsMe(name)) and "autopass" or "pass"
      local rec = GetOrCreateRecord(link, lhID, false, who, { isSelection = true, choice = ch })
      if not name or IsMe(name) then
        UpsertRoll(rec, PlayerName(), "autopass", nil, true)
      else
        UpsertRoll(rec, name, "pass")
        ForwardLiveVote(link, rec.rollID, lhID, name, "pass")
      end
      return finish("suppress", rec)
    end
  end

  local function handleOtherSelection(kind, args)
    local link, _, name = ExtractRollArgs(args)
    if not link or not name then return nil end
    local rec = GetOrCreateRecord(link, lhID, false, name, { isSelection = true, choice = kind })
    UpsertRoll(rec, name, kind)
    if not IsMe(name) then
      ForwardLiveVote(link, rec.rollID, lhID, name, kind)
    end
    if kind == "need" and not IsMe(name) and not rec.resolved then
      NotifyListeners(rec, "need", Plain(name) or name)
    end
    return finish("suppress", rec)
  end

  a = MatchPattern(p.needOther, text) or MatchPattern(p.needOtherOS, text) or MatchPattern(p.needOtherMS, text)
  if a then return handleOtherSelection("need", a) or finish("pass") end

  a = MatchPattern(p.greedOther, text)
  if a then return handleOtherSelection("greed", a) or finish("pass") end

  a = MatchPattern(p.deOther, text)
  if a then return handleOtherSelection("disenchant", a) or finish("pass") end

  a = MatchPattern(p.passOther, text)
  if a then return handleOtherSelection("pass", a) or finish("pass") end

  -- 8. Defensive |HlootHistory: fallback winner matcher + strict bare-link LOOT_ROLL_STARTED check
  if hasLhTag and text:find("|Hitem:", 1, true) then
    local fLink, fNum, fWho, fChoice, fIsMe = MatchFallbackWon(text)
    if fLink and fWho then
      local rec = GetOrCreateRecord(fLink, lhID, "resolve", nil, { winnerName = fWho, winnerRoll = fNum })
      local wasFinal = (rec.resolved == true and rec.resolvedByLootItem ~= true)
      if fChoice or fNum then
        UpsertRoll(rec, fWho, fChoice, fNum, fIsMe)
      end
      rec.winner = fWho
      rec.winnerIsMe = fIsMe == true
      if fNum then rec.winnerRoll = fNum end
      if fChoice then rec.winnerChoice = fChoice end
      SyncWinnerFromRolls(rec)
      return finishResolved(rec, wasFinal)
    end
    local bareLink = ExtractBareItemLink(text)
    if bareLink then
      local rec = GetOrCreateRecord(bareLink, lhID, false)
      return finish("suppress", rec)
    end
  end

  -- 9. "You receive loot: [Item]" / "Winner receives loot: [Item]."
  --    (a) Suppress immediate duplicate after an already-resolved roll when compactChatHideLooted is on.
  --    (b) Fallback-resolve an unresolved pending roll (already rolled/auto-greeded by player) so
  --        silent-won / Auto-Greed drops still record the winner and trigger the Ghost Peek Toast!
  local lootArgs = MatchPattern(p.lootSelfMulti, text) or MatchPattern(p.lootSelf, text)
  local lootIsSelf = lootArgs ~= nil
  if not lootArgs then
    lootArgs = MatchPattern(p.lootOtherMulti, text) or MatchPattern(p.lootOther, text)
  end
  if lootArgs then
    local link, _, who = ExtractRollArgs(lootArgs)
    if link and (lootIsSelf or (type(who) == "string" and who ~= "")) then
      local winnerName = lootIsSelf and PlayerName() or (IsMe(who) and PlayerName() or who)
      local absorbed = FindRecord(link, nil, "lootAbsorb", winnerName)
      if absorbed then
        absorbed.lootLineAbsorbed = true
        if settings and settings.compactChatHideLooted ~= false then
          return finish("suppress", absorbed)
        end
        return finish("pass", absorbed)
      end
      local pending = FindRecord(link, nil, "pendingLootResolve", winnerName)
      if not pending and Helper.LootRoll and type(Helper.LootRoll.FindUnresolvedEntryForItem) == "function" then
        local ok, entry = pcall(Helper.LootRoll.FindUnresolvedEntryForItem, link, winnerName)
        if ok and type(entry) == "table" then
          pending = CreateRecord(entry.link or link, entry.lootHistoryID, entry.rollID)
          if type(entry.rolls) == "table" then
            for i = 1, #entry.rolls do
              local r = entry.rolls[i]
              if type(r) == "table" and r.name then
                UpsertRoll(pending, r.name, r.choice, r.roll, r.isMe == true)
              end
            end
          end
        end
      end
      if pending then
        pending.winner = winnerName
        pending.winnerIsMe = lootIsSelf or IsMe(who)
        SyncWinnerFromRolls(pending)
        pending.resolved = true
        pending.resolvedAt = Clock()
        pending.resolvedByLootItem = true
        pending.lootLineAbsorbed = true
        return finish("replace", pending)
      end
    end
  end

  return finish("pass")
end

local function OnLootChatFilter(chatFrame, _, msg, a2, a3, a4, a5, a6, a7, a8, a9, a10, lineID, ...)
  if not IsActive() then return false end
  local plainMsg = Plain(msg)
  if type(plainMsg) ~= "string" or plainMsg == "" then return false end
  local plainLineID = Plain(lineID)
  local decision = IngestChatMessage(plainMsg, plainLineID)
  if not ShouldCompactFrame(chatFrame) then
    return false
  end
  if decision.action == "suppress" then
    return true
  end
  if decision.action == "replace" and decision.rec then
    if IsDrawerRedirecting() then
      return true
    end
    local rec = decision.rec
    local text = Chat.FormatMessage(rec, false, chatFrame)
    rec.renderedByFrame[chatFrame] = text
    rec.expandedFrames[chatFrame] = false
    rec.lastText = text
    return false, text, a2, a3, a4, a5, a6, a7, a8, a9, a10, lineID, ...
  end
  return false
end

-- Live sample helper (/rtw rolls compact test) ------------------------------------------------------------

function Chat.PrintSample(targetFrame)
  if IsDrawerRedirecting() then
    if Helper.Print then
      local cmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
    Helper.Print(("Loot window is on, so loot rolls are hidden from chat. Use %s rolls window test to preview the window, or %s rolls window off to use compact rolls in chat."):format(cmd, cmd))
    end
    return false
  end
  local frame = targetFrame or GeneralFrame()
  if not (frame and type(frame.AddMessage) == "function") then return false end
  local info = (type(_G.ChatTypeInfo) == "table" and _G.ChatTypeInfo.LOOT) or { r = 0, g = 0.67, b = 0 }

  local rec1 = CreateRecord("|cff0070dd|Hitem:5191::::::::60:::::::|h[Cruel Barb]|h|r", nil, nil)
  UpsertRoll(rec1, "Sir Cleavesalot", "need", 87, false, "WARRIOR")
  UpsertRoll(rec1, PlayerName(), "need", 42, true)
  UpsertRoll(rec1, "Bubble Hearth", "greed", 91, false, "PALADIN")
  UpsertRoll(rec1, "Sheep Happens", "greed", 18, false, "MAGE")
  UpsertRoll(rec1, "Vanish Onpull", "pass", nil, false, "ROGUE")
  rec1.winner = "Sir Cleavesalot"
  rec1.winnerIsMe = false
  rec1.winnerChoice = "need"
  rec1.winnerRoll = 87
  rec1.resolved = true
  rec1.resolvedAt = Clock()

  local text1 = Chat.FormatMessage(rec1, false, frame)
  rec1.renderedByFrame[frame] = text1
  rec1.expandedFrames[frame] = false
  rec1.lastText = text1
  frame:AddMessage(text1, info.r, info.g, info.b, info.id)

  local rec2 = CreateRecord("|cff1eff00|Hitem:4794::::::::60:::::::|h[Green Bracers]|h|r", nil, nil)
  UpsertRoll(rec2, PlayerName(), "pass", nil, true)
  UpsertRoll(rec2, "Sir Cleavesalot", "pass", nil, false, "WARRIOR")
  UpsertRoll(rec2, "Bubble Hearth", "pass", nil, false, "PALADIN")
  rec2.allPassed = true
  rec2.resolved = true
  rec2.resolvedAt = Clock()

  local text2 = Chat.FormatMessage(rec2, false, frame)
  rec2.renderedByFrame[frame] = text2
  rec2.expandedFrames[frame] = false
  rec2.lastText = text2
  frame:AddMessage(text2, info.r, info.g, info.b, info.id)
  NotifyListeners(rec1, "sample")
  NotifyListeners(rec2, "sample")
  return true, rec1, rec2
end

function Chat.ResetForTests()
  nextSeq = 0
  records = {}
  recordsByID = {}
  recordsByLhID = {}
  recordsByRollID = {}
  recordsByDropKey = {}
  lineDecisions = {}
  lineOrder = {}
  zeroLineCache = {}
  rosterClasses = {}
  tooltipRecordID = nil
  tooltipOwner = nil
  patterns = nil
end

-- Startup & event wiring ----------------------------------------------------------------------------------

Helper.Feature(function()
  if Helper.FeatureStandsDown and Helper.FeatureStandsDown("lootRoll") then return end
  settings = Helper.db and Helper.db.lootRoll or nil
  if type(settings) ~= "table" then return end

  RefreshRosterClasses()
  for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "GROUP_ROSTER_UPDATE" }) do
    Helper.On(ev, RefreshRosterClasses)
  end

  if not filterRegistered then
    if ChatFrameUtil and type(ChatFrameUtil.AddMessageEventFilter) == "function" then
      filterRegistered = true
      ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_LOOT", OnLootChatFilter)
    elseif type(ChatFrame_AddMessageEventFilter) == "function" then
      filterRegistered = true
      ChatFrame_AddMessageEventFilter("CHAT_MSG_LOOT", OnLootChatFilter)
    end
  end

  if not callbacksRegistered and EventRegistry and type(EventRegistry.RegisterCallback) == "function" then
    callbacksRegistered = true
    EventRegistry:RegisterCallback("SetItemRef", function(_, link, _, _, chatFrame)
      local plainLink = Plain(link)
      if type(plainLink) ~= "string" then return end
      local idStr = plainLink:match("^" .. LINK_PREFIX .. "(%d+)$")
      if idStr then
        Chat.Toggle(tonumber(idStr), chatFrame)
      end
    end, Chat)

    EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkEnter", function(_, chatFrame, link)
      local plainLink = Plain(link)
      if type(plainLink) ~= "string" then return end
      local idStr = plainLink:match("^" .. LINK_PREFIX .. "(%d+)$")
      if idStr then
        local rec = recordsByID[tonumber(idStr)]
        if rec then ShowHoverTooltip(rec, chatFrame) end
      end
    end, Chat)

    EventRegistry:RegisterCallback("ChatFrame.OnHyperlinkLeave", function()
      HideHoverTooltip()
    end, Chat)
  end

  Helper.On("ZONE_CHANGED_NEW_AREA", function()
    recordsByRollID = {}
    RefreshRosterClasses()
  end)

  Helper.On("START_LOOT_ROLL", function(rollID)
    if not IsActive() then return end
    local id = tonumber(Plain(rollID))
    if not id then return end
    local link = type(GetLootRollItemLink) == "function" and Read(GetLootRollItemLink, id) or nil
    if (type(link) ~= "string" or link == "") and Helper.LootRoll and type(Helper.LootRoll.FindEntryByRollID) == "function" then
      local ok, entry = pcall(Helper.LootRoll.FindEntryByRollID, id)
      if ok and type(entry) == "table" and type(entry.link) == "string" and entry.link ~= "" then
        link = entry.link
      end
    end
    local existing = recordsByRollID[id]
    if existing and not existing.resolved then
      if type(link) ~= "string" or link == "" or LinkMatchesRecord(existing, ItemKeyOf(link), ItemIDOf(link)) then
        return
      end
    end
    if type(link) == "string" and link ~= "" then
      local lk, lid = ItemKeyOf(link), ItemIDOf(link)
      local activeRunId = InTrackedInstance() and CurrentActiveRunID() or nil
      local nowClk = Clock()
      for i = #records, 1, -1 do
        local rec = records[i]
        if rec and rec.rollID == nil and not rec.resolved
            and (nowClk - (rec.createdAt or 0)) <= 15 and LinkMatchesRecord(rec, lk, lid) then
          if SameRun(rec, activeRunId) then
            rec.rollID = id
            recordsByRollID[id] = rec
            return
          end
        end
      end
      CreateRecord(link, nil, id)
    end
  end)

  Helper.On("LOOT_ITEM_ROLL_WON", function(itemLink, _, rollType, roll)
    if not IsActive() then return end
    local link = Plain(itemLink)
    if type(link) ~= "string" or link == "" then return end
    local rec = FindRecord(link, nil, "resolve") or FindRecord(link, nil, "recent")
    if not rec then return end
    local wasResolved = (rec.resolved == true and rec.resolvedByLootItem ~= true)
    local rt = tonumber(Plain(rollType))
    local choice = ROLL_TYPE_TO_CHOICE[rt] or rec.myChoice
    local rollNum = tonumber(Plain(roll))
    UpsertRoll(rec, PlayerName(), choice, rollNum, true)
    rec.winner = PlayerName()
    rec.winnerIsMe = true
    if rollNum and rollNum > 0 then rec.winnerRoll = rollNum end
    if choice then rec.winnerChoice = choice end
    rec.resolved = true
    rec.resolvedByLootItem = nil
    if not rec.resolvedAt then rec.resolvedAt = Clock() end
    if wasResolved then
      UpdateRenderedFrames(rec)
    else
      UpdateRenderedFrames(rec)
      NotifyListeners(rec, "resolved")
    end
  end)

  local function ProcessLootHistoryDrop(enc, llk, info, fallbackIdx)
    if type(info) ~= "table" then return end
    local link = Plain(info.itemHyperlink)
    if type(link) ~= "string" or link == "" then return end
    local keyPart = llk
    if keyPart == nil then
      keyPart = Plain(info.lootListKey)
      if keyPart == nil then keyPart = Plain(info.lootListID) end
    end
    if keyPart == nil then keyPart = fallbackIdx end
    local dropKey = (enc ~= nil or keyPart ~= nil)
      and (tostring(enc or "") .. ":" .. tostring(keyPart or "")) or nil
    local lhID = ExtractLootListID(llk, info)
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
    local extra = {
      winnerName = infoWName,
      winnerRoll = infoWRoll,
      allPassed = infoAllPassed,
      fromLootHistory = true,
    }
    local rec = FindRecord(link, lhID, "resolve", nil, dropKey, extra)
    if rec and dropKey and not rec.dropKey then
      rec.dropKey = dropKey
      recordsByDropKey[dropKey] = rec
    end
    local S = Enum and Enum.EncounterLootDropRollState or {}
    local function mapState(st)
      if st == (S.NeedMainSpec or 0) or st == (S.NeedOffSpec or 1) then return "need" end
      if st == (S.Transmog or 2) then return "transmog" end
      if st == (S.Greed or 3) then return "greed" end
      if st == (S.Pass or 5) then return "pass" end
    end
    if not rec then
      if type(info.rollInfos) == "table" then
        for i = 1, #info.rollInfos do
          local r = info.rollInfos[i]
          if type(r) == "table" and Plain(r.isSelf) ~= true then
            local choice = mapState(Plain(r.state))
            local rollVal = tonumber(Plain(r.roll))
            local who = Plain(r.playerName)
            if who and choice then
              ForwardLiveVote(link, nil, lhID, who, choice, rollVal)
            end
          end
        end
      end
      return
    end
    local wasResolved = (rec.resolved == true and rec.resolvedByLootItem ~= true)
    if type(info.rollInfos) == "table" then
      for i = 1, #info.rollInfos do
        local r = info.rollInfos[i]
        if type(r) == "table" then
          local choice = mapState(Plain(r.state))
          local rollVal = tonumber(Plain(r.roll))
          local isSelf = Plain(r.isSelf) == true
          local who = isSelf and PlayerName() or Plain(r.playerName)
          local rCls = ClassFromRollInfo(r)
          if rCls and who then StoreNameClass(who, rCls) end
          if who and (choice or rollVal) then
            UpsertRoll(rec, who, choice, rollVal, isSelf, rCls)
            if not isSelf and choice then
              ForwardLiveVote(link, rec.rollID, lhID, who, choice, rollVal)
            end
          end
        end
      end
    end
    if infoAllPassed then
      rec.allPassed = true
      rec.resolved = true
      rec.resolvedByLootItem = nil
      if not rec.resolvedAt then rec.resolvedAt = Clock() end
    elseif type(winnerInfo) == "table" then
      local wSelf = Plain(winnerInfo.isSelf) == true
      local wName = wSelf and PlayerName() or Plain(winnerInfo.playerName)
      if type(wName) == "string" and wName ~= "" then
        rec.winner = wName
        rec.winnerIsMe = wSelf or IsMe(wName)
        local wCls = ClassFromRollInfo(winnerInfo)
        if wCls then
          StoreNameClass(wName, wCls)
          rec.winnerClass = wCls
        elseif not rec.winnerClass then
          rec.winnerClass = LookupClass(wName, rec.winnerIsMe)
        end
        local wRoll = tonumber(Plain(winnerInfo.roll))
        if wRoll and wRoll > 0 then rec.winnerRoll = wRoll end
        local wChoice = mapState(Plain(winnerInfo.state))
        if wChoice then rec.winnerChoice = wChoice end
        rec.resolved = true
        rec.resolvedByLootItem = nil
        if not rec.resolvedAt then rec.resolvedAt = Clock() end
      end
    end
    if rec.resolved then
      SyncWinnerFromRolls(rec)
      UpdateRenderedFrames(rec)
      if not wasResolved then
        NotifyListeners(rec, "resolved")
      end
    end
  end

  Helper.On("LOOT_HISTORY_UPDATE_DROP", function(encounterID, lootListKey)
    if not IsActive() then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedInfoForDrop) == "function") then return end
    local enc = Plain(encounterID)
    local llk = Plain(lootListKey)
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, enc, llk)
    if ok and type(info) == "table" then
      ProcessLootHistoryDrop(enc, llk, info)
    end
  end)

  Helper.On("LOOT_HISTORY_UPDATE_ENCOUNTER", function(encounterID)
    if not IsActive() then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedDropsForEncounter) == "function") then return end
    local enc = Plain(encounterID)
    local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, enc)
    if ok and type(drops) == "table" then
      for idx = 1, #drops do
        ProcessLootHistoryDrop(enc, nil, drops[idx], idx)
      end
    end
  end)
end)
