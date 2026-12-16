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

local _, Helper = ...

local Chat = {}
Helper.LootRollChat = Chat

local MAX_RECORDS = 80
local MAX_LINE_CACHE = 64
local LOOT_ABSORB_WINDOW_SEC = 8
local LATE_ROLL_WINDOW_SEC = 3
local LINK_PREFIX = "addon:ReadyToWork:roll:"

local CHOICE_META = {
  need       = { label = "Need",  color = "|cff5ee89c" },
  greed      = { label = "Greed", color = "|cfff7d060" },
  disenchant = { label = "DE",    color = "|cffc78aff" },
  transmog   = { label = "Tmog",  color = "|cfff48cba" },
  pass       = { label = "Pass",  color = "|cff9aa3ad" },
  autopass   = { label = "Pass",  color = "|cff9aa3ad" },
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
local lineDecisions = {}
local lineOrder = {}
local tooltipRecordID = nil
local tooltipOwner = nil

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
end

local function Read(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return Plain(v) end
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
-- Forever two-word character names like "Bal" vs "Bal Gore".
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

local function IsActive()
  return settings ~= nil and settings.enabled == true and settings.compactChat ~= false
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
    greedOther = MakePattern(LootFormat(_G.LOOT_ROLL_GREED)),
    passOther = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED)),
    passAuto = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO)),
    passAutoF = MakePattern(LootFormat(_G.LOOT_ROLL_PASSED_AUTO_FEMALE)),
    deOther = MakePattern(LootFormat(_G.LOOT_ROLL_DISENCHANT)),
    rolledNeed = MakePattern(LootFormat(_G.LOOT_ROLL_ROLLED_NEED)),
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
    { "NEED_OFF_SPEC", "need" },
    { "GREED", "greed" },
    { "DE", "disenchant" },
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
    end
  end
end

local function CreateRecord(link, lhID, rollID)
  nextSeq = nextSeq + 1
  local rec = {
    id = nextSeq,
    lhID = lhID,
    rollID = rollID,
    itemID = ItemIDOf(link),
    itemKey = ItemKeyOf(link),
    link = link,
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
  PruneRecords()
  return rec
end

local function LinkMatchesRecord(rec, key, id)
  if key and rec.itemKey and rec.itemKey == key then return true end
  return id ~= nil and rec.itemID == id
end

local function FindRecord(link, lhID, mode)
  local key = ItemKeyOf(link)
  local id = ItemIDOf(link)
  if mode == "lootAbsorb" then
    if not key and not id then return nil end
    local now = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      if rec.resolved and not rec.allPassed and not rec.lootLineAbsorbed
        and rec.resolvedAt and (now - rec.resolvedAt) <= LOOT_ABSORB_WINDOW_SEC
        and LinkMatchesRecord(rec, key, id) then
        return rec
      end
    end
    return nil
  end
  if lhID and recordsByLhID[lhID] then
    local rec = recordsByLhID[lhID]
    if link and (not rec.link or rec.link == "") then
      rec.link = link
      rec.itemID = rec.itemID or id
      rec.itemKey = rec.itemKey or key
    end
    return rec
  end
  if not key and not id then return nil end
  for i = 1, #records do
    local rec = records[i]
    if not rec.resolved and LinkMatchesRecord(rec, key, id) and (not lhID or not rec.lhID) then
      if lhID then
        rec.lhID = lhID
        recordsByLhID[lhID] = rec
      end
      if link and (not rec.link or rec.link == "") then rec.link = link end
      return rec
    end
  end
  if mode == "recent" then
    local now = Clock()
    for i = #records, 1, -1 do
      local rec = records[i]
      if rec.resolved and rec.resolvedAt and (now - rec.resolvedAt) <= LATE_ROLL_WINDOW_SEC
        and LinkMatchesRecord(rec, key, id) and (not lhID or not rec.lhID or rec.lhID == lhID) then
        if lhID and not rec.lhID then
          rec.lhID = lhID
          recordsByLhID[lhID] = rec
        end
        return rec
      end
    end
  end
  return nil
end

local function GetOrCreateRecord(link, lhID, allowRecent)
  local rec = FindRecord(link, lhID, allowRecent and "recent" or "unresolved")
  if rec then return rec end
  return CreateRecord(link, lhID, nil)
end

local function UpsertRoll(rec, name, choice, rollNum, isSelf)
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
  if choice then entry.choice = choice end
  if type(rollNum) == "number" and rollNum > 0 then entry.roll = rollNum end
  if mine then
    entry.isMe = true
    if choice then rec.myChoice = choice end
    if type(rollNum) == "number" and rollNum > 0 then rec.myRoll = rollNum end
  end
end

local function SyncWinnerFromRolls(rec)
  if not rec or not rec.winner then return end
  for i = 1, #rec.rolls do
    local r = rec.rolls[i]
    if SamePlayer(r.name, rec.winner) or (rec.winnerIsMe and r.isMe) then
      if r.roll and not rec.winnerRoll then rec.winnerRoll = r.roll end
      if r.choice and not rec.winnerChoice then rec.winnerChoice = r.choice end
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

local function FormatParen(choice, rollNum)
  local tag = ChoiceTag(choice)
  if tag and type(rollNum) == "number" and rollNum > 0 then
    return (" (%s %d)"):format(tag, rollNum)
  elseif tag then
    return (" (%s)"):format(tag)
  elseif type(rollNum) == "number" and rollNum > 0 then
    return (" (%d)"):format(rollNum)
  end
  return ""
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

function Chat.FormatMessage(rec, expanded)
  if type(rec) ~= "table" then return "" end
  local itemText = (type(rec.link) == "string" and rec.link ~= "") and rec.link or ItemDisplayName(rec.link)
  local rollCount = CountParticipants(rec)
  local canExpand = HasExpandableDetails(rec, rollCount)
  local isExpanded = expanded == true and canExpand

  local header
  if rec.allPassed and rollCount == 0 then
    header = ("%s · |cff9aa3adAll passed|r"):format(itemText)
  elseif rec.winnerIsMe then
    local paren = FormatParen(rec.winnerChoice or rec.myChoice, rec.winnerRoll or rec.myRoll)
    header = ("%s · |cff5ee89cYou won|r%s"):format(itemText, paren)
  else
    local winnerName = (type(rec.winner) == "string" and rec.winner ~= "") and rec.winner or "Unknown"
    local paren = FormatParen(rec.winnerChoice, rec.winnerRoll)
    local myPart = ""
    if rec.myChoice or (type(rec.myRoll) == "number" and rec.myRoll > 0) then
      local myTag = ChoiceTag(rec.myChoice)
      if myTag and type(rec.myRoll) == "number" and rec.myRoll > 0 then
        myPart = (" · You: %s %d"):format(myTag, rec.myRoll)
      elseif myTag then
        myPart = (" · You: %s"):format(myTag)
      elseif type(rec.myRoll) == "number" and rec.myRoll > 0 then
        myPart = (" · You: %d"):format(rec.myRoll)
      end
    end
    header = ("%s · Won: |cffffffff%s|r%s%s"):format(itemText, winnerName, paren, myPart)
  end

  if canExpand then
    local badge
    if isExpanded then
      badge = "- Hide"
    elseif rollCount >= 2 then
      badge = ("+ %d rolls"):format(rollCount)
    else
      badge = "+ Details"
    end
    header = header .. ("  |cff66c8ff|H%s%d|h[%s]|h|r"):format(LINK_PREFIX, rec.id, badge)
  end

  if not isExpanded then
    return header
  end

  local buckets = BuildGroupedRolls(rec)
  local lines = { header }
  for i = 1, #EXPAND_GROUPS do
    local g = EXPAND_GROUPS[i]
    local list = buckets[g.key]
    if list and #list > 0 then
      local parts = {}
      for j = 1, #list do
        local r = list[j]
        local who = r.isMe and "You" or (r.name or "?")
        local isWin = (rec.winnerIsMe and r.isMe) or (rec.winner and SamePlayer(r.name, rec.winner))
        local itemStr
        if g.key ~= "pass" and type(r.roll) == "number" and r.roll > 0 then
          itemStr = ("%s (%d)"):format(who, r.roll)
        else
          itemStr = who
        end
        if isWin then
          itemStr = "|cffffffff" .. itemStr .. "|r"
        end
        parts[#parts + 1] = itemStr
      end
      lines[#lines + 1] = ("  %s%s:|r %s"):format(g.color, g.label, table.concat(parts, ", "))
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
  local newBody = Chat.FormatMessage(rec, finalExpanded)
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
end

-- Hover tooltip preview -----------------------------------------------------------------------------------

local function ShowHoverTooltip(rec, chatFrame)
  if not (rec and GameTooltip and type(GameTooltip.SetOwner) == "function") then return end
  local owner = chatFrame or GeneralFrame() or UIParent
  tooltipRecordID = rec.id
  tooltipOwner = owner
  pcall(GameTooltip.SetOwner, GameTooltip, owner, "ANCHOR_CURSOR")
  if type(GameTooltip.ClearLines) == "function" then
    pcall(GameTooltip.ClearLines, GameTooltip)
  end
  local title = ItemDisplayName(rec.link)
  pcall(GameTooltip.SetText, GameTooltip, title, 1, 1, 1)
  local rollCount = CountParticipants(rec)
  if rec.allPassed and rollCount == 0 then
    pcall(GameTooltip.AddLine, GameTooltip, "All passed", 0.60, 0.64, 0.68)
  elseif rec.winnerIsMe then
    pcall(GameTooltip.AddLine, GameTooltip, "You won" .. FormatParen(rec.winnerChoice or rec.myChoice, rec.winnerRoll or rec.myRoll), 0.37, 0.91, 0.61)
  elseif rec.winner then
    pcall(GameTooltip.AddLine, GameTooltip, "Winner: " .. rec.winner .. FormatParen(rec.winnerChoice, rec.winnerRoll), 1, 0.85, 0.35)
  end
  local buckets = BuildGroupedRolls(rec)
  for i = 1, #EXPAND_GROUPS do
    local g = EXPAND_GROUPS[i]
    local list = buckets[g.key]
    if list and #list > 0 then
      local parts = {}
      for j = 1, #list do
        local r = list[j]
        local who = r.isMe and "You" or (r.name or "?")
        if g.key ~= "pass" and type(r.roll) == "number" and r.roll > 0 then
          parts[#parts + 1] = ("%s (%d)"):format(who, r.roll)
        else
          parts[#parts + 1] = who
        end
      end
      pcall(GameTooltip.AddLine, GameTooltip, ("%s%s:|r %s"):format(g.color, g.label, table.concat(parts, ", ")), 0.88, 0.90, 0.94, true)
    end
  end
  local expanded = chatFrame and rec.expandedFrames[chatFrame] == true
  pcall(GameTooltip.AddLine, GameTooltip, expanded and "Click to collapse in chat" or "Click to expand in chat", 0.40, 0.78, 1.0)
  if type(GameTooltip.Show) == "function" then
    pcall(GameTooltip.Show, GameTooltip)
  end
end

local function HideHoverTooltip()
  if not tooltipRecordID then return end
  local owner = tooltipOwner
  tooltipRecordID = nil
  tooltipOwner = nil
  if GameTooltip and type(GameTooltip.Hide) == "function" then
    if not owner or type(GameTooltip.IsOwned) ~= "function" or Read(GameTooltip.IsOwned, GameTooltip, owner) == true then
      pcall(GameTooltip.Hide, GameTooltip)
    end
  end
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

local function IngestChatMessage(text, lineID)
  if type(lineID) == "number" and lineID > 0 and lineDecisions[lineID] ~= nil then
    return lineDecisions[lineID]
  end

  local p = Patterns()
  local lhID = tonumber(text:match("|HlootHistory:(%d+)|h"))
  local decision = { action = "pass" }

  local function finish(act, rec)
    decision = { action = act, rec = rec }
    CacheLineDecision(lineID, decision)
    return decision
  end

  -- 1. Resolution: no-spam winner lines
  for i = 1, #p.noSpam do
    local ns = p.noSpam[i]
    local a = MatchPattern(ns.p, text)
    if a then
      local link, num, name = ExtractRollArgs(a)
      if link then
        if ns.me or not name then name = PlayerName() end
        local rec = GetOrCreateRecord(link, lhID, false)
        UpsertRoll(rec, name, ns.kind, num, ns.me)
        rec.winner = ns.me and PlayerName() or name
        rec.winnerIsMe = ns.me or IsMe(name)
        if num then rec.winnerRoll = num end
        rec.winnerChoice = ns.kind
        rec.resolved = true
        rec.resolvedAt = Clock()
        return finish("replace", rec)
      end
    end
  end

  -- 2. Resolution: You won
  local a = MatchPattern(p.youWon, text)
  if a then
    local link = ExtractRollArgs(a)
    if link then
      local rec = GetOrCreateRecord(link, lhID, false)
      rec.winner = PlayerName()
      rec.winnerIsMe = true
      rec.winnerRoll = rec.myRoll or rec.winnerRoll
      rec.winnerChoice = rec.myChoice or rec.winnerChoice
      SyncWinnerFromRolls(rec)
      rec.resolved = true
      rec.resolvedAt = Clock()
      return finish("replace", rec)
    end
  end

  -- 3. Resolution: Other player won
  a = MatchPattern(p.won, text)
  if a then
    local link, _, name = ExtractRollArgs(a)
    if link and name then
      local rec = GetOrCreateRecord(link, lhID, false)
      rec.winner = IsMe(name) and PlayerName() or name
      rec.winnerIsMe = IsMe(name)
      SyncWinnerFromRolls(rec)
      rec.resolved = true
      rec.resolvedAt = Clock()
      return finish("replace", rec)
    end
  end

  -- 4. Resolution: Everyone passed
  a = MatchPattern(p.allPassed, text)
  if a then
    local link = ExtractRollArgs(a)
    if link then
      local rec = GetOrCreateRecord(link, lhID, false)
      rec.allPassed = true
      rec.resolved = true
      rec.resolvedAt = Clock()
      return finish("replace", rec)
    end
  end

  -- 5. Numeric roll results (suppress; update already-printed line if arriving late!)
  local function handleRolled(kind, args)
    local link, num, name = ExtractRollArgs(args)
    if not link or not name then return nil end
    local rec = GetOrCreateRecord(link, lhID, true)
    UpsertRoll(rec, name, kind, num)
    if rec.resolved then
      SyncWinnerFromRolls(rec)
      UpdateRenderedFrames(rec)
    end
    return finish("suppress", rec)
  end

  a = MatchPattern(p.rolledNeed, text) or MatchPattern(p.rolledNeedBonus, text)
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
      local rec = GetOrCreateRecord(link, lhID, true)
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
    local rec = GetOrCreateRecord(link, lhID, false)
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
      local rec = GetOrCreateRecord(link, lhID, false)
      if not name or IsMe(name) then
        UpsertRoll(rec, PlayerName(), "autopass", nil, true)
      else
        UpsertRoll(rec, name, "pass")
      end
      return finish("suppress", rec)
    end
  end

  local function handleOtherSelection(kind, args)
    local link, _, name = ExtractRollArgs(args)
    if not link or not name then return nil end
    local rec = GetOrCreateRecord(link, lhID, false)
    UpsertRoll(rec, name, kind)
    return finish("suppress", rec)
  end

  a = MatchPattern(p.needOther, text)
  if a then return handleOtherSelection("need", a) or finish("pass") end

  a = MatchPattern(p.greedOther, text)
  if a then return handleOtherSelection("greed", a) or finish("pass") end

  a = MatchPattern(p.deOther, text)
  if a then return handleOtherSelection("disenchant", a) or finish("pass") end

  a = MatchPattern(p.passOther, text)
  if a then return handleOtherSelection("pass", a) or finish("pass") end

  -- 8. LOOT_ROLL_STARTED ("|HlootHistory:%d|h[Loot]|h: %s") — MUST require |HlootHistory: and |Hitem:
  --    so stripping the prefix never matches non-roll chat lines.
  if lhID and text:find("|Hitem:", 1, true) and p.started then
    a = MatchPattern(p.started, text)
    if a then
      local link = ExtractRollArgs(a)
      if link then
        local rec = GetOrCreateRecord(link, lhID, false)
        return finish("suppress", rec)
      end
    end
  end

  -- 9. Immediate duplicate "You receive loot: [Item]" / "Winner receives loot: [Item]." after a won roll
  if settings and settings.compactChatHideLooted ~= false then
    a = MatchPattern(p.lootSelfMulti, text) or MatchPattern(p.lootSelf, text)
    if a then
      local link = ExtractRollArgs(a)
      local rec = link and FindRecord(link, nil, "lootAbsorb")
      if rec and rec.winnerIsMe then
        rec.lootLineAbsorbed = true
        return finish("suppress", rec)
      end
    else
      a = MatchPattern(p.lootOtherMulti, text) or MatchPattern(p.lootOther, text)
      if a then
        local link, _, who = ExtractRollArgs(a)
        local rec = link and who and FindRecord(link, nil, "lootAbsorb")
        if rec and rec.winner and SamePlayer(who, rec.winner) then
          rec.lootLineAbsorbed = true
          return finish("suppress", rec)
        end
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
    local rec = decision.rec
    local text = Chat.FormatMessage(rec, false)
    rec.renderedByFrame[chatFrame] = text
    rec.expandedFrames[chatFrame] = false
    rec.lastText = text
    return false, text, a2, a3, a4, a5, a6, a7, a8, a9, a10, lineID, ...
  end
  return false
end

-- Live sample helper (/rtw rolls compact test) ------------------------------------------------------------

function Chat.PrintSample(targetFrame)
  local frame = targetFrame or GeneralFrame()
  if not (frame and type(frame.AddMessage) == "function") then return false end
  local info = (type(_G.ChatTypeInfo) == "table" and _G.ChatTypeInfo.LOOT) or { r = 0, g = 0.67, b = 0 }

  local rec1 = CreateRecord("|cff0070dd|Hitem:5191::::::::60:::::::|h[Cruel Barb]|h|r", nil, nil)
  UpsertRoll(rec1, "Tank Guy", "need", 87, false)
  UpsertRoll(rec1, PlayerName(), "need", 42, true)
  UpsertRoll(rec1, "Healer Pal", "greed", 91, false)
  UpsertRoll(rec1, "Mage Buddy", "greed", 18, false)
  UpsertRoll(rec1, "Rogue Guy", "pass", nil, false)
  rec1.winner = "Tank Guy"
  rec1.winnerIsMe = false
  rec1.winnerChoice = "need"
  rec1.winnerRoll = 87
  rec1.resolved = true
  rec1.resolvedAt = Clock()

  local text1 = Chat.FormatMessage(rec1, false)
  rec1.renderedByFrame[frame] = text1
  rec1.expandedFrames[frame] = false
  rec1.lastText = text1
  frame:AddMessage(text1, info.r, info.g, info.b, info.id)

  local rec2 = CreateRecord("|cff1eff00|Hitem:4794::::::::60:::::::|h[Green Bracers]|h|r", nil, nil)
  UpsertRoll(rec2, PlayerName(), "pass", nil, true)
  UpsertRoll(rec2, "Tank Guy", "pass", nil, false)
  UpsertRoll(rec2, "Healer Pal", "pass", nil, false)
  rec2.allPassed = true
  rec2.resolved = true
  rec2.resolvedAt = Clock()

  local text2 = Chat.FormatMessage(rec2, false)
  rec2.renderedByFrame[frame] = text2
  rec2.expandedFrames[frame] = false
  rec2.lastText = text2
  frame:AddMessage(text2, info.r, info.g, info.b, info.id)
  return true, rec1, rec2
end

function Chat.ResetForTests()
  nextSeq = 0
  records = {}
  recordsByID = {}
  recordsByLhID = {}
  recordsByRollID = {}
  lineDecisions = {}
  lineOrder = {}
  tooltipRecordID = nil
  tooltipOwner = nil
  patterns = nil
end

-- Startup & event wiring ----------------------------------------------------------------------------------

Helper.Feature(function()
  settings = Helper.db and Helper.db.lootRoll or nil
  if type(settings) ~= "table" then return end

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

  Helper.On("START_LOOT_ROLL", function(rollID)
    if not IsActive() then return end
    local id = tonumber(Plain(rollID))
    if not id or recordsByRollID[id] then return end
    local link = type(GetLootRollItemLink) == "function" and Read(GetLootRollItemLink, id) or nil
    if type(link) == "string" and link ~= "" then
      CreateRecord(link, nil, id)
    end
  end)

  Helper.On("LOOT_ITEM_ROLL_WON", function(itemLink, _, rollType, roll)
    if not IsActive() then return end
    local link = Plain(itemLink)
    if type(link) ~= "string" or link == "" then return end
    local rec = FindRecord(link, nil, "recent")
    if not rec then return end
    local rt = tonumber(Plain(rollType))
    local choice = ROLL_TYPE_TO_CHOICE[rt] or rec.myChoice
    local rollNum = tonumber(Plain(roll))
    UpsertRoll(rec, PlayerName(), choice, rollNum, true)
    rec.winner = PlayerName()
    rec.winnerIsMe = true
    if rollNum and rollNum > 0 then rec.winnerRoll = rollNum end
    if choice then rec.winnerChoice = choice end
    if rec.resolved then
      UpdateRenderedFrames(rec)
    end
  end)

  Helper.On("LOOT_HISTORY_UPDATE_DROP", function(encounterID, lootListKey)
    if not IsActive() then return end
    if not (C_LootHistory and type(C_LootHistory.GetSortedInfoForDrop) == "function") then return end
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, Plain(encounterID), Plain(lootListKey))
    if not (ok and type(info) == "table") then return end
    local link = Plain(info.itemHyperlink)
    if type(link) ~= "string" or link == "" then return end
    local rec = FindRecord(link, nil, "recent")
    if not rec then return end
    local S = Enum and Enum.EncounterLootDropRollState or {}
    local function mapState(st)
      if st == (S.NeedMainSpec or 0) or st == (S.NeedOffSpec or 1) then return "need" end
      if st == (S.Greed or 3) then return "greed" end
      if st == (S.Pass or 5) then return "pass" end
    end
    if type(info.rollInfos) == "table" then
      for i = 1, #info.rollInfos do
        local r = info.rollInfos[i]
        if type(r) == "table" then
          local choice = mapState(Plain(r.state))
          local rollVal = tonumber(Plain(r.roll))
          local isSelf = Plain(r.isSelf) == true
          local who = isSelf and PlayerName() or Plain(r.playerName)
          if who and (choice or rollVal) then
            UpsertRoll(rec, who, choice, rollVal, isSelf)
          end
        end
      end
    end
    if rec.resolved then
      SyncWinnerFromRolls(rec)
      UpdateRenderedFrames(rec)
    end
  end)
end)
