local _, Helper = ...

local REFRESH_DELAY = 0.10
local RETRY_DELAYS = { 0.2, 0.65 }
local ALIASES = { "target", "mouseover" }
local ICONS = {
  { key = "sword",  label = "Sword",  texture = "Interface\\Icons\\INV_Sword_04" },
  { key = "target", label = "Target", texture = "Interface\\Icons\\Ability_Hunter_SniperShot" },
  { key = "bag",    label = "Bag",    texture = "Interface\\Icons\\INV_Misc_Bag_10" },
  { key = "chest",  label = "Chest",  texture = "Interface\\Icons\\INV_Box_01" },
}
local iconsByKey = {}
for _, icon in ipairs(ICONS) do
  iconsByKey[icon.key] = icon
end
local PLACEMENTS = {
  left = { "RIGHT", "LEFT", -5, 0 },
  right = { "LEFT", "RIGHT", 5, 0 },
  above = { "BOTTOM", "TOP", 0, 5 },
}
local DUAL_GAP = 6
local DEFAULT_BADGE_COLOR = { 0.95, 0.95, 0.95 }
local settings, lineTypes, refreshTimer
local questByID, idByTitle, secretCandidates = {}, {}, {}
local questRevision=0
local reindex
local markers, unitsByPlate, spareMarkers, spareSecretMarkers, retries = {}, {}, {}, {}, {}
local LOG_SIZE, LOG_REPEAT = 30, 60
local NO_MATCH = "No enabled unfinished kill or loot objective of yours matches this mob."
local SWITCHED_OFF = "WoW links this mob to one of your quests, but its kind of objective is switched off."
local PARTY_UNSURE = "In a group the game doesn't say whether this quest mob is for your quest or a party member's, so it isn't marked."
local logged = {}               -- name|outcome -> when it may be logged again
local preview, previewTimer

local function IsSecret(value)
  if issecretvalue and issecretvalue(value) then
    return true
  end
  if canaccessvalue and not canaccessvalue(value) then
    return true
  end
  return false
end

local function Readable(value)
  if canaccessvalue then
    if not canaccessvalue(value) then
      return false
    end
    -- (a table can be readable itself and still hold hidden values: then it can't be indexed)
    if type(value) == "table" then
      if canaccesstable then
        return canaccesstable(value) == true
      end
      if issecrettable and issecrettable(value) then
        return false
      end
    end
    return true
  end
  if issecretvalue and issecretvalue(value) then
    return false
  end
  if type(value) == "table" and issecrettable and issecrettable(value) then
    return false
  end
  return true
end

local function IsPublicTable(value)
  return not IsSecret(value) and type(value) == "table"
    and not (issecrettable and issecrettable(value))
    and (not canaccesstable or canaccesstable(value) == true)
end

local function Public(value)
  if Readable(value) then
    return value
  end
end

local function Read(getter, ...)
  if type(getter) ~= "function" then
    return
  end
  local ok, value, second = pcall(getter, ...)
  if ok then
    return Public(value), Public(second)
  end
end

local function IsFiniteNumber(value)
  return Readable(value) and type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

local function Normalize(text)
  if not Readable(text) or type(text) ~= "string" then
    return
  end
  text = text:gsub("|H.-|h%[(.-)%]|h", "%1"):gsub("|H.-|h(.-)|h", "%1")
    :gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    :gsub("%s+", " "):match("^%s*(.-)%s*$")
  if text ~= "" then
    return text:lower()
  end
end

local function ObjectiveLabel(text)
  local label = Normalize(text)
  if not label then
    return
  end
  label = label:gsub("^•%s*", ""):gsub("^[-*]%s+", "")
  -- The quest log and the tooltip can put the counter on opposite ends, or in brackets.
  local have, need, body = label:match("^(%d+)%s*/%s*(%d+)%s+(.+)$")
  if not body then
    body, have, need = label:match("^(.-)%s*:%s*(%d+)%s*/%s*(%d+)$")
  end
  if not body then
    body, have, need = label:match("^(.-)%s*%((%d+)%s*/%s*(%d+)%)$")
  end
  if not body then
    body, have, need = label:match("^(.-)%s+(%d+)%s*/%s*(%d+)$")
  end
  return body or label, tonumber(have), tonumber(need)
end

local function IsUnfinished(have, need)
  return type(have) ~= "number" or type(need) ~= "number" or need <= 0 or have < need
end

local ScheduleRefresh
local function activeRowsReady() ScheduleRefresh(true) end

-- A fingerprint of what the index holds: the quest log updates many times a minute in a group, and a rebuild
-- that changed nothing needs no new look at every nameplate (each look builds a tooltip).
local indexSignature
local function Signature(byID)
  local parts = {}
  for id, labels in pairs(byID) do
    for label, entry in pairs(labels) do
      if entry then
        parts[#parts + 1] = id .. ":" .. label .. "=" .. tostring(entry.kind) .. ":" .. tostring(entry.remaining or 0)
      else
        parts[#parts + 1] = id .. ":" .. label .. "=false"
      end
    end
  end
  table.sort(parts)
  return table.concat(parts, ";")
end

-- Rebuilds the index of your unfinished objectives. Returns whether it changed.
local function IndexObjectives()
  local previousByID, previousTitles, previousCandidates = questByID, idByTitle, secretCandidates
  questByID, idByTitle, secretCandidates = {}, {}, {}
  local qdb = rawget(_G, "LibQuestieDB")
  local activeFn = type(qdb) == "table" and rawget(qdb, "ActiveQuests") or nil
  local active = type(activeFn) == "function" and activeFn(activeRowsReady) or nil
  for index = 1, active and #active or Read(C_QuestLog.GetNumQuestLogEntries) or 0 do
    local info = active and active[index] or Read(C_QuestLog.GetInfo, index)
    if type(info) == "table" and Public(info.isHeader) ~= true then
      local id, title = Public(info.questID), Normalize(info.title)
      local rawTitle = Public(info.title)
      if type(rawTitle) ~= "string" or rawTitle == "" then
        rawTitle = nil
      end
      if type(id) == "number" and id > 0 then
        if title then
          if idByTitle[title] == nil then idByTitle[title] = id
          elseif idByTitle[title] ~= id then idByTitle[title] = false end
        end
        if Read(C_QuestLog.IsComplete, id) == false then
          local objectives = Read(C_QuestLog.GetQuestObjectives, id)
          if type(objectives) == "table" then
            local labels = {}
            local candByText, candObjectives, maxRem = {}, {}, -1
            for _, objective in ipairs(objectives) do
              if Readable(objective) and type(objective) == "table" then
                local label, textHave, textNeed = ObjectiveLabel(objective.text)
                if label then
                  local kind = Public(objective.type)
                  local have, need = Public(objective.numFulfilled), Public(objective.numRequired)
                  if not IsFiniteNumber(have) or not IsFiniteNumber(need) then
                    have, need = textHave, textNeed
                  end
                  local unfinished = (kind == "monster" or kind == "item")
                    and Public(objective.finished) == false
                    and IsUnfinished(have, need)
                  local remaining = unfinished and IsFiniteNumber(have) and IsFiniteNumber(need)
                    and have >= 0 and need > have and (need - have) or nil
                  -- (two objectives with the same text: an unfinished one wins, a finished one never overwrites it)
                  if unfinished then
                    local existing = labels[label]
                    if not existing then
                      labels[label] = { kind = kind, remaining = remaining }
                    elseif remaining and (not existing.remaining or remaining > existing.remaining) then
                      existing.remaining = remaining
                    end
                    local rawText = Public(objective.text)
                    if type(rawText) == "string" and rawText ~= "" then
                      local candEntry = candByText[rawText]
                      if not candEntry then
                        local texts = { rawText }
                        if IsFiniteNumber(have) and IsFiniteNumber(need) and need > 0 then
                          local colonBody = rawText:match("^(.-)%s*:%s*%d+%s*/%s*%d+$")
                          if colonBody and colonBody ~= "" then
                            texts[2] = ("%d/%d %s"):format(have, need, colonBody)
                          else
                            local slashBody = rawText:match("^%d+%s*/%s*%d+%s+(.+)$")
                            if slashBody and slashBody ~= "" then
                              texts[2] = ("%s: %d/%d"):format(slashBody, have, need)
                            end
                          end
                        end
                        candEntry = {
                          texts = texts,
                          kind = kind,
                          remaining = remaining,
                          label = remaining and (remaining > 99 and "99+" or tostring(remaining)) or nil,
                        }
                        candByText[rawText] = candEntry
                        candObjectives[#candObjectives + 1] = candEntry
                      elseif remaining and (not candEntry.remaining or remaining > candEntry.remaining) then
                        candEntry.remaining = remaining
                        candEntry.label = remaining > 99 and "99+" or tostring(remaining)
                      end
                      if remaining and remaining > maxRem then
                        maxRem = remaining
                      end
                    end
                  elseif labels[label] == nil then
                    labels[label] = false
                  end
                end
              end
            end
            for _, entry in pairs(labels) do
              if entry then
                questByID[id] = labels
                break
              end
            end
            if #candObjectives > 0 then
              table.sort(candObjectives, function(a, b)
                return (a.remaining or -1) > (b.remaining or -1)
              end)
              secretCandidates[#secretCandidates + 1] = {
                id = id,
                idText = string.format("%d", id),
                rawTitle = rawTitle,
                objectives = candObjectives,
                maxRem = maxRem,
              }
            end
          end
        end
      end
    end
  end
  local signature = Signature(questByID)
  if signature == indexSignature and previousByID then
    questByID, idByTitle, secretCandidates = previousByID, previousTitles, previousCandidates
    return false
  end
  if #secretCandidates > 1 then
    table.sort(secretCandidates, function(a, b)
      if a.maxRem ~= b.maxRem then return a.maxRem > b.maxRem end
      return a.id < b.id
    end)
  end
  indexSignature = signature
  questRevision = questRevision + 1
  return true
end

local function NameKey(name)
  local normalized = Normalize(name)
  return normalized and normalized:gsub("%s*%-%s*", " ")
end

-- The tooltip says which quest objectives a mob counts for: a quest title line, then (in a group, under
-- each member who has the quest) its objective lines. Your own quest log says which of those you still
-- need, so whose progress a line shows doesn't matter: a mob that counts for an objective you haven't
-- finished is yours to kill or loot. (Matching the lines to your name failed inside dungeons, where
-- you're grouped and the game can hide names: no marker at all.) A quest that isn't in your log, or an
-- objective you've finished, isn't marked.
-- The kind of mark for quests of yours the tooltip names when it hides their objective lines: their
-- unfinished objectives decide. A quest with only loot left marks a loot source, only kills a kill target;
-- with both, a loot source (the mob is in the quest either way).
local function KindOfQuests(quests)
  local itemCount, itemRem, monsterCount, monsterRem = 0, nil, 0, nil
  local seen = {}
  for _, labels in ipairs(quests) do
    if not seen[labels] then
      seen[labels] = true
      for _, entry in pairs(labels) do
        if entry then
          if entry.kind == "item" then
            itemCount = itemCount + 1
            itemRem = itemCount == 1 and entry.remaining or nil
          elseif entry.kind == "monster" then
            monsterCount = monsterCount + 1
            monsterRem = monsterCount == 1 and entry.remaining or nil
          end
        end
      end
    end
  end
  local wantKill = monsterCount > 0 and settings.kills
  local wantLoot = itemCount > 0 and settings.loot
  if wantKill and wantLoot then
    return "both", monsterRem, itemRem
  end
  if wantLoot then
    return "item", itemRem
  end
  if wantKill then
    return "monster", monsterRem
  end
end

-- Every unfinished objective of yours, whatever its quest: for a quest line the game won't identify.
local function AllLabels()
  local all = {}
  for _, labels in pairs(questByID) do
    for label, entry in pairs(labels) do
      if entry then
        local existing = all[label]
        if not existing then
          all[label] = { kind = entry.kind, remaining = entry.remaining }
        elseif entry.remaining and (not existing.remaining or entry.remaining > existing.remaining) then
          existing.remaining = entry.remaining
        end
      end
    end
  end
  return all
end

-- Inside dungeons (Zul'Farrak, 2026-11-16) the game hides the mob's name, the quest line's ID and title,
-- and usually the objective text. What is left is that the tooltip HAS a quest line: the mob counts for a
-- quest. Then:
--   * a readable objective line is matched against all your unfinished objectives (exact);
--   * a quest line of yours the game named, with its objectives hidden, is decided by that quest;
--   * a quest line nobody can identify, with nothing readable under it, returns nil with QUEST_HIDDEN: the
--     game's own related-to-your-quest check decides, or failing that your log does (GuessKind).
-- A readable objective you have finished (20/20) still means not needed.
local QUEST_HIDDEN = "The game hides which quest this unit's tooltip lists."
local NON_NFC_MARKER = "e\204\129" -- decomposed e + combining acute accent (non-NFC)

local function CanMatchSecret()
  return type(Enum) == "table"
    and type(Enum.CollationStrength) == "table" and Enum.CollationStrength.Identical ~= nil
    and type(Enum.NormalizationForm) == "table" and Enum.NormalizationForm.Nfc ~= nil
    and type(C_Intl) == "table" and type(C_Intl.CompareStrings) == "function" and type(C_Intl.IsNormalized) == "function"
    and type(C_StringUtil) == "table" and type(C_StringUtil.TruncateWhenZero) == "function" and type(C_StringUtil.WrapString) == "function"
    and type(C_CurveUtil) == "table" and type(C_CurveUtil.EvaluateColorValueFromBoolean) == "function"
end

-- Equal text compares as 0 (empty NFC-normalized string); any mismatch retains NON_NFC_MARKER so
-- concatenated markers stay NFC if and only if every comparison matched. Results may be secret and
-- must never reach a Lua branch.
local function MismatchMarker(text, publicText)
  local comparison = C_Intl.CompareStrings(text, publicText, Enum.CollationStrength.Identical)
  if not IsSecret(comparison) and type(comparison) ~= "number" then
    error("Quest text comparison unavailable")
  end
  return C_StringUtil.WrapString(C_StringUtil.TruncateWhenZero(comparison), NON_NFC_MARKER, "")
end

local function DisplayFragment(gate, text)
  local token = C_StringUtil.TruncateWhenZero(gate)
  -- A matching "1" completes a glyph-free color code; an empty token suppresses the entire fragment.
  return C_StringUtil.WrapString(token, "|c0000000", "|r" .. text)
end

-- Matches secret QuestTitle + QuestObjective tooltip lines against only your unfinished public
-- quest-log objectives using Blizzard's secret-capable presentation helpers. Never inspects or
-- branches on any secret value in Lua.
local function MatchSecretTooltip(lines)
  local hasKillSlot, hasLootSlot = false, false
  local wantKills, wantLoot = settings.kills == true, settings.loot == true
  for _, cand in ipairs(secretCandidates) do
    for _, obj in ipairs(cand.objectives) do
      if obj.kind == "monster" and wantKills then
        hasKillSlot = true
      elseif obj.kind == "item" and wantLoot then
        hasLootSlot = true
      end
    end
  end
  if not hasKillSlot and not hasLootSlot then
    return false
  end

  local titleMarkers
  local objRows = {}
  local questPlayerType = lineTypes.QuestPlayer

  for _, line in ipairs(lines) do
    if not IsPublicTable(line) then
      titleMarkers = nil
    else
      local lineType = Public(line.type)
      if not lineType then
        titleMarkers = nil
      elseif lineType == lineTypes.QuestTitle then
        titleMarkers = nil
        local rawId, rawTitle = line.id, line.leftText
        if IsSecret(rawId) or (type(rawId) == "number" and rawId > 0) then
          local idText = string.format("%d", rawId)
          titleMarkers = {}
          for ci, cand in ipairs(secretCandidates) do
            titleMarkers[ci] = MismatchMarker(idText, cand.idText)
          end
        elseif IsSecret(rawTitle) or (type(rawTitle) == "string" and rawTitle ~= "") then
          titleMarkers = {}
          for ci, cand in ipairs(secretCandidates) do
            titleMarkers[ci] = cand.rawTitle and MismatchMarker(rawTitle, cand.rawTitle) or NON_NFC_MARKER
          end
        end
      elseif questPlayerType and lineType == questPlayerType then
        -- Party-member QuestPlayer rows sit between QuestTitle and QuestObjective; keep titleMarkers.
      elseif lineType == lineTypes.QuestObjective and titleMarkers then
        local rawText = line.leftText
        if IsSecret(rawText) or (type(rawText) == "string" and rawText ~= "") then
          objRows[#objRows + 1] = { titleMarkers = titleMarkers, rawText = rawText }
        end
      end
    end
  end

  if #objRows == 0 then
    return nil
  end

  local killAlpha, lootAlpha = 0, 0
  local killHasCount, lootHasCount = 0, 0
  local killPicked, lootPicked = "", ""
  local killCountText, lootCountText = "", ""

  -- Evaluate candidates in descending remaining-count order so the largest remaining count wins first.
  for ci, cand in ipairs(secretCandidates) do
    for _, obj in ipairs(cand.objectives) do
      if (obj.kind == "monster" and hasKillSlot) or (obj.kind == "item" and hasLootSlot) then
        for _, row in ipairs(objRows) do
          local tMark = row.titleMarkers[ci]
          for _, candText in ipairs(obj.texts) do
            local oMark = MismatchMarker(row.rawText, candText)
            local combined = tMark .. oMark
            local matched = C_Intl.IsNormalized(combined, Enum.NormalizationForm.Nfc)
            if obj.kind == "monster" then
              killAlpha = C_CurveUtil.EvaluateColorValueFromBoolean(matched, 1, killAlpha)
              if obj.label then
                local first = C_Intl.IsNormalized(killPicked .. combined, Enum.NormalizationForm.Nfc)
                local gate = C_CurveUtil.EvaluateColorValueFromBoolean(first, 1, 0)
                killHasCount = C_CurveUtil.EvaluateColorValueFromBoolean(first, 1, killHasCount)
                killCountText = killCountText .. DisplayFragment(gate, obj.label)
                killPicked = killPicked .. C_StringUtil.WrapString(C_StringUtil.TruncateWhenZero(gate), NON_NFC_MARKER, "")
              end
            else
              lootAlpha = C_CurveUtil.EvaluateColorValueFromBoolean(matched, 1, lootAlpha)
              if obj.label then
                local first = C_Intl.IsNormalized(lootPicked .. combined, Enum.NormalizationForm.Nfc)
                local gate = C_CurveUtil.EvaluateColorValueFromBoolean(first, 1, 0)
                lootHasCount = C_CurveUtil.EvaluateColorValueFromBoolean(first, 1, lootHasCount)
                lootCountText = lootCountText .. DisplayFragment(gate, obj.label)
                lootPicked = lootPicked .. C_StringUtil.WrapString(C_StringUtil.TruncateWhenZero(gate), NON_NFC_MARKER, "")
              end
            end
          end
        end
      end
    end
  end

  return {
    hasKillSlot = hasKillSlot,
    hasLootSlot = hasLootSlot,
    killAlpha = killAlpha,
    lootAlpha = lootAlpha,
    killHasCount = killHasCount,
    lootHasCount = lootHasCount,
    killCountText = killCountText,
    lootCountText = lootCountText,
  }
end

local function MatchTooltip(data)
  if type(data) ~= "table" then
    return nil, "WoW did not expose a readable unit tooltip."
  end
  local lines = Public(data.lines)
  if type(lines) ~= "table" then
    return nil, "WoW did not expose readable tooltip lines."
  end
  local labels, sawQuest, hidden, unnamedQuest, readableObjective
  local sawKill, killRemaining, sawLoot, lootRemaining
  local named = {}   -- quests of yours the tooltip names
  local shown = {}   -- what the tooltip showed, for the log when nothing matches
  for _, line in ipairs(lines) do
    local lineType = Readable(line) and type(line) == "table" and Public(line.type)
    if not lineType then
      labels = nil   -- (an unreadable line: what follows can't be tied to the quest above it)
      hidden = true
    elseif lineType == lineTypes.QuestTitle then
      sawQuest = true
      local id = Public(line.id)
      local title = Normalize(line.leftText)
      -- Prefer the authoritative quest ID. Use a unique title for older payloads.
      if not (type(id) == "number" and id > 0) then
        id = title and idByTitle[title] or nil
      end
      if id then
        labels = questByID[id]
        if labels then named[#named + 1] = labels end
        if #shown < 6 then
          shown[#shown + 1] = "quest " .. (title or ("#" .. tostring(id))) .. (labels and "" or " (nothing of it left to do)")
        end
      elseif title ~= nil and idByTitle[title] ~= false then
        -- Readable quest title that is not one of yours (e.g. a party member's quest).
        labels = nil
        if #shown < 6 then shown[#shown + 1] = "other quest " .. title end
      else
        -- The game won't say which quest: its objective lines are matched against all of yours.
        unnamedQuest = true
        labels = AllLabels()
        if #shown < 6 then shown[#shown + 1] = "a quest the game won't name" end
      end
    elseif lineType == lineTypes.QuestObjective and labels then
      local label = ObjectiveLabel(line.leftText)
      if not label then
        hidden = true   -- (inside dungeons the game hides this text from addons: "Troll Temper 14/20")
      else
        readableObjective = true
      end
      if #shown < 6 then
        shown[#shown + 1] = "objective " .. (label and ('"' .. label .. '"') or "hidden")
      end
      local entry = label and labels[label]
      local kind = entry and entry.kind
      local rem = entry and entry.remaining
      if kind == "monster" and settings.kills then
        sawKill = true
        if rem and (not killRemaining or rem > killRemaining) then killRemaining = rem end
      elseif kind == "item" and settings.loot then
        sawLoot = true
        if rem and (not lootRemaining or rem > lootRemaining) then lootRemaining = rem end
      end
    end
  end
  if sawKill and sawLoot then
    return "both", nil, nil, killRemaining, lootRemaining
  end
  if sawKill then
    return "monster", nil, nil, killRemaining
  end
  if sawLoot then
    return "item", nil, nil, lootRemaining
  end
  local detail = #shown > 0 and ("its tooltip showed: " .. table.concat(shown, ", ")) or nil
  if hidden or unnamedQuest then
    if (hidden or not readableObjective) and CanMatchSecret() then
      local ok, secretPayload = pcall(MatchSecretTooltip, lines)
      if ok and type(secretPayload) == "table" then
        return "secret", "secret", nil, secretPayload
      elseif ok and secretPayload == false then
        return false, NO_MATCH, detail
      end
    end
    -- A quest of yours the game named, with what it says under it hidden: that quest's own unfinished
    -- objectives decide.
    local kind, rem, rem2 = KindOfQuests(named)
    if kind then
      return kind, "hidden", nil, rem, rem2
    end
    -- A quest line nobody can identify and nothing readable under it: still a quest mob.
    if unnamedQuest and not readableObjective then
      return nil, QUEST_HIDDEN, detail
    end
    if unnamedQuest then
      return false, NO_MATCH, detail   -- (its objectives were readable: none of them is one you still need)
    end
    return nil, "WoW hid this unit's quest objective lines.", detail
  end
  if not sawQuest then
    return nil, "WoW did not expose quest objectives for this unit."
  end
  return false, NO_MATCH, detail
end

-- The game says the mob is a quest mob (C_QuestLog.UnitIsRelatedToActiveQuest, or a quest line it won't
-- name) but not which quest: a kill objective of yours whose text names the mob, else, from "you still have a
-- loot objective", a loot source. Returns the kind (or false) and why not.
-- That last guess can't tell your quests from your party's: in a group the game flags a party member's quest
-- mobs too, and they were marked as your loot (user, 2026-11-16: "showing loot for people in my party that are
-- on a quest, I am not on that quest"). In a group (`strict`) only the name match counts, unless
-- settings.partyGuesses is on.
-- Whether objective text `label` names the mob `name` as a whole word ("rat" is in "rats slain", not in
-- "pirates slain"; before 1.30 any part of a word matched).
local function NamesMob(label, name)
  local pattern = "%f[%w]" .. name:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  for _, ending in ipairs({ "", "s", "es" }) do
    if label:find(pattern .. ending .. "%f[^%w]") then
      return true
    end
  end
  return false
end

local function GuessKind(unit, strict)
  local name = NameKey(Read(UnitName, unit))
  local itemCount, itemRem, monsterCount, monsterRem = 0, nil, 0, nil
  local matchedName, matchedRem = false, nil
  for _, labels in pairs(questByID) do
    for label, entry in pairs(labels) do
      if entry then
        if entry.kind == "monster" then
          monsterCount = monsterCount + 1
          monsterRem = monsterCount == 1 and entry.remaining or nil
          if name and NamesMob(label, name) then
            matchedName = true
            if entry.remaining and (not matchedRem or entry.remaining > matchedRem) then
              matchedRem = entry.remaining
            end
          end
        elseif entry.kind == "item" then
          itemCount = itemCount + 1
          itemRem = itemCount == 1 and entry.remaining or nil
        end
      end
    end
  end
  if matchedName then
    return settings.kills and "monster" or false, SWITCHED_OFF, matchedRem
  end
  if strict then
    return false, PARTY_UNSURE
  end
  if itemCount > 0 then
    return settings.loot and "item" or false, SWITCHED_OFF, itemRem
  end
  return monsterCount > 0 and settings.kills and "monster" or false, SWITCHED_OFF, monsterRem
end

-- Guessing is only safe alone: in a group a quest mob may be a party member's.
local function MustBeSure()
  return not settings.partyGuesses and Read(IsInGroup) == true
end

local function SameUnit(unit, other)
  return Read(UnitIsUnit, unit, other) == true
end

local function MatchUnitTooltip(unit,data)
  data=data or Read(C_TooltipInfo.GetUnit,unit)
  local guid=type(data)=="table" and Public(data.guid)
  if guid then
    local current=Read(UnitGUID,unit)
    if current and current~=guid then return nil,"WoW is still updating the unit tooltip." end
  end
  return MatchTooltip(data)
end

local function NeededObjective(unit, tooltipData)
  if not next(questByID) then
    return false, "Your log has no unfinished kill or loot objectives."
  end
  local attack, dead, player = Read(UnitCanAttack, "player", unit), Read(UnitIsDeadOrGhost, unit), Read(UnitIsPlayer, unit)
  if attack == nil or dead == nil or player == nil then
    return nil, "WoW did not expose whether this unit is a living, attackable NPC."
  end
  if not attack or dead or player then
    return false, "The unit must be a living, attackable NPC."
  end

  -- The tooltip identifies the exact active quest and objective. The generic
  -- quest-unit flag is not required, since some quest loot sources lack it.
  local kind, reason, detail, remaining, extra = MatchUnitTooltip(unit, tooltipData)
  if kind then
    return kind, reason, nil, remaining, extra
  end
  for _, alias in ipairs(ALIASES) do
    if unit ~= alias and SameUnit(unit, alias) then
      local match, matchReason, matchDetail, matchRem, matchExtra = MatchUnitTooltip(alias)
      if match then
        return match, matchReason, matchDetail, matchRem, matchExtra
      end
    end
  end
  -- No quest in its tooltip (none there, or not loaded yet): the game's own word that it belongs to one
  -- of your quests. Only ever a yes; a no keeps the retries for a tooltip still loading.
  local related = C_QuestLog.UnitIsRelatedToActiveQuest and Read(C_QuestLog.UnitIsRelatedToActiveQuest, unit)
  if kind == nil and related == true then
    local guess, why, guessRem = GuessKind(unit, MustBeSure())
    if guess then
      return guess, "related", nil, guessRem
    end
    return false, why
  end
  -- The tooltip lists a quest, but the game hides which one and everything under it (inside dungeons):
  -- the mob is a quest mob, and your log says what you still need from quest mobs.
  if kind == nil and reason == QUEST_HIDDEN then
    local guess, why, guessRem = GuessKind(unit, MustBeSure())
    if guess then
      return guess, "listed", nil, guessRem
    end
    return false, why
  end
  if kind == false and reason == NO_MATCH then
    detail = (detail and (detail .. "; ") or "") .. "the game's own quest check says "
      .. (related == true and "yes" or related == false and "no" or "nothing readable")
  end
  return kind, reason, detail
end

local function IsNameplateUnit(unit)
  return Readable(unit) and type(unit) == "string" and unit:match("^nameplate%d+$")
end

local function PlateUnit(plate)
  if Readable(plate) and plate and not plate:IsForbidden() then
    local unit = Read(plate.GetUnit, plate) or Public(plate.namePlateUnitToken)
    if IsNameplateUnit(unit) then
      return unit
    end
  end
end

local function ColorTable(tbl, r, g, b)
  if type(tbl) == "table" and type(tbl.r) == "number" and type(tbl.g) == "number" and type(tbl.b) == "number" then
    return tbl.r, tbl.g, tbl.b
  end
  return r, g, b
end

local DIFFICULTY_TIERS = {
  [0] = { "TRIVIAL_DIFFICULTY_COLOR", 0.502, 0.502, 0.502 },
  [1] = { "EASY_DIFFICULTY_COLOR", 0.251, 0.753, 0.251 },
  [2] = { "FAIR_DIFFICULTY_COLOR", 1.000, 1.000, 0.000 },
  [3] = { "DIFFICULT_DIFFICULTY_COLOR", 1.000, 0.502, 0.251 },
  [4] = { "IMPOSSIBLE_DIFFICULTY_COLOR", 1.000, 0.125, 0.125 },
}

local function EffectiveLevel(unit)
  local effFn = _G.UnitEffectiveLevel
  if type(effFn) == "function" then
    local lvl = Read(effFn, unit)
    if type(lvl) == "number" then
      return lvl
    end
  end
  return Read(UnitLevel, unit)
end

local function DifficultyBucketColor(bucket)
  if type(bucket) ~= "number" then
    return nil
  end
  local spec = DIFFICULTY_TIERS[bucket]
  local enumTbl = type(Enum) == "table" and rawget(Enum, "RelativeContentDifficulty") or nil
  if type(enumTbl) == "table" then
    if bucket == rawget(enumTbl, "Trivial") then spec = DIFFICULTY_TIERS[0]
    elseif bucket == rawget(enumTbl, "Easy") then spec = DIFFICULTY_TIERS[1]
    elseif bucket == rawget(enumTbl, "Fair") then spec = DIFFICULTY_TIERS[2]
    elseif bucket == rawget(enumTbl, "Difficult") then spec = DIFFICULTY_TIERS[3]
    elseif bucket == rawget(enumTbl, "Impossible") then spec = DIFFICULTY_TIERS[4]
    end
  end
  if spec then
    return ColorTable(_G[spec[1]], spec[2], spec[3], spec[4])
  end
end

local function DifficultyColor(unit)
  if not unit then return nil end
  local level = EffectiveLevel(unit)
  if type(level) ~= "number" then return nil end
  if level <= 0 then
    return ColorTable(_G.IMPOSSIBLE_DIFFICULTY_COLOR, 1.000, 0.125, 0.125)
  end
  local getContentDiff = type(C_PlayerInfo) == "table" and rawget(C_PlayerInfo, "GetContentDifficultyCreatureForPlayer")
  if type(getContentDiff) == "function" then
    local r, g, b = DifficultyBucketColor(Read(getContentDiff, unit))
    if r then
      return r, g, b
    end
  end
  local playerLevel = EffectiveLevel("player")
  if type(playerLevel) ~= "number" or playerLevel <= 0 then
    return nil
  end
  local diff = level - playerLevel
  local getTrivial = type(C_QuestLog) == "table" and rawget(C_QuestLog, "GetTrivialRange")
  local trivial = (type(getTrivial) == "function" and Read(getTrivial))
    or (playerLevel <= 5 and 4 or playerLevel <= 39 and (math.floor(playerLevel / 10) + 5) or math.min(12, math.floor(playerLevel / 5) + 1))
  if diff < -trivial then
    return DifficultyBucketColor(0)
  elseif diff <= -3 then
    return DifficultyBucketColor(1)
  elseif diff <= 2 then
    return DifficultyBucketColor(2)
  elseif diff <= 4 then
    return DifficultyBucketColor(3)
  end
  return DifficultyBucketColor(4)
end

-- High-contrast remaining count pill layered on top of a marker or preview icon.
local function ClampChannel(value, fallback)
  if not IsFiniteNumber(value) then return fallback end
  if value < 0 then return 0 end
  if value > 1 then return 1 end
  return value
end

local function NormalizeBadgeFontSize(iconSize)
  local sz = (IsFiniteNumber(iconSize) and iconSize > 0) and iconSize or 22
  return math.max(9, math.min(16, math.floor(sz * 0.48 + 0.5)))
end

local function ApplyBadgeFont(frame, fontSize)
  if frame.countFontSize == fontSize or not frame.countText or type(frame.countText.SetFont) ~= "function" then
    return
  end
  local face = Read(frame.countText.GetFont, frame.countText)
  if type(face) ~= "string" or face == "" then
    face = "Fonts\\FRIZQT__.TTF"
  end
  local ok, applied = pcall(frame.countText.SetFont, frame.countText, face, fontSize, "OUTLINE")
  if (not ok or applied == false) and face ~= "Fonts\\FRIZQT__.TTF" then
    ok, applied = pcall(frame.countText.SetFont, frame.countText, "Fonts\\FRIZQT__.TTF", fontSize, "OUTLINE")
  end
  if ok and applied ~= false then
    frame.countFontSize = fontSize
  end
end

local function HideBadge(frame, clearText)
  if not frame then return end
  frame.count = nil
  frame.countColor = nil
  if frame.countBg then
    frame.countBg:Hide()
    frame.countBg:SetAlpha(1)
  end
  if frame.countBorder then
    frame.countBorder:Hide()
    frame.countBorder:SetAlpha(1)
  end
  if frame.countText then
    frame.countText:Hide()
    frame.countText:SetAlpha(1)
    if clearText and type(frame.countText.SetText) == "function" then
      pcall(frame.countText.SetText, frame.countText, "")
    end
  end
end

-- Computes a tightly bounded pill width for 1-3 ASCII count glyphs ("1".."99", "99+").
-- Rejects implausible/corrupted/uninitialized FontString widths (e.g. >200px on NamePlates)
-- so the pill never stretches wildly across the screen.
local function MeasureBadgePillSize(label, fontSize, fontString)
  local pillH = math.max(13, fontSize + 4)
  local len = #label
  local minTextW = len * fontSize * 0.58
  local estTextW = len * fontSize * 0.62
  local maxTextW = math.ceil(len * fontSize * 0.92) + 2
  local maxPillW = math.max(pillH, maxTextW + 6)

  local measuredW
  if fontString then
    local rawW
    if type(fontString.GetUnboundedStringWidth) == "function" then
      rawW = Read(fontString.GetUnboundedStringWidth, fontString)
    end
    if not (IsFiniteNumber(rawW) and rawW > 0 and rawW <= maxTextW) then
      if type(fontString.GetStringWidth) == "function" then
        rawW = Read(fontString.GetStringWidth, fontString)
      end
    end
    if IsFiniteNumber(rawW) and rawW > 0 and rawW <= maxTextW then
      measuredW = math.max(rawW, minTextW)
    end
  end
  local textW = measuredW or estTextW
  local pillW = math.max(pillH, math.min(maxPillW, math.ceil(textW) + 6))
  return pillW, pillH
end

local function AttachBadge(frame, anchor, parent)
  local host = parent or frame
  local W = Helper.Widgets
  frame.countBg = host:CreateTexture(nil, "OVERLAY", nil, 1)
  if W then
    W.Slice(frame.countBg, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(frame.countBg, 0.04, 0.05, 0.07, 0.94)
    frame.countBorder = host:CreateTexture(nil, "OVERLAY", nil, 2)
    W.Slice(frame.countBorder, "pill_border.png", 12, 6, 12, 6)
    W.SetColor(frame.countBorder, DEFAULT_BADGE_COLOR[1], DEFAULT_BADGE_COLOR[2], DEFAULT_BADGE_COLOR[3], 0.85)
    frame.countBorder:SetAllPoints(frame.countBg)
    frame.countBorder:Hide()
  else
    frame.countBg:SetColorTexture(0.04, 0.05, 0.07, 0.94)
  end
  frame.countBg:SetPoint("BOTTOMRIGHT", anchor or frame, "BOTTOMRIGHT", 4, -3)
  frame.countBg:Hide()

  frame.countText = host:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  if frame.countText.SetDrawLayer then frame.countText:SetDrawLayer("OVERLAY", 3) end
  frame.countText:SetPoint("CENTER", frame.countBg, "CENTER", 0, 0)
  frame.countText:SetJustifyH("CENTER")
  if frame.countText.SetWordWrap then pcall(frame.countText.SetWordWrap, frame.countText, false) end
  if frame.countText.SetMaxLines then pcall(frame.countText.SetMaxLines, frame.countText, 1) end
  frame.countText:SetTextColor(DEFAULT_BADGE_COLOR[1], DEFAULT_BADGE_COLOR[2], DEFAULT_BADGE_COLOR[3], 1)
  frame.countText:SetShadowOffset(1, -1)
  frame.countText:SetShadowColor(0, 0, 0, 0.95)
  frame.countText:Hide()
end

local function UpdateBadge(frame, count, iconSize, show, r, g, b)
  if not frame then return end
  local normalized = IsFiniteNumber(count) and math.floor(count + 0.5) or nil
  local visible = show ~= false and normalized ~= nil and normalized > 0
  if not visible then
    HideBadge(frame, false)
    return
  end
  if not frame.countBg or not frame.countText then return end
  local label = normalized > 99 and "99+" or tostring(normalized)
  local fontSize = NormalizeBadgeFontSize(iconSize)
  ApplyBadgeFont(frame, fontSize)
  r = ClampChannel(r, DEFAULT_BADGE_COLOR[1])
  g = ClampChannel(g, DEFAULT_BADGE_COLOR[2])
  b = ClampChannel(b, DEFAULT_BADGE_COLOR[3])
  local cc = frame.countColor
  local colorChanged = not cc or cc[1] ~= r or cc[2] ~= g or cc[3] ~= b
  if colorChanged then
    if not cc then
      frame.countColor = { r, g, b }
    else
      cc[1], cc[2], cc[3] = r, g, b
    end
    frame.countText:SetTextColor(r, g, b, 1)
    if frame.countBorder and Helper.Widgets then
      Helper.Widgets.SetColor(frame.countBorder, r, g, b, 0.85)
    end
  end
  if type(frame.countText.SetWidth) == "function" then
    pcall(frame.countText.SetWidth, frame.countText, 0)
  end
  frame.countText:SetText(label)
  local pillW, pillH = MeasureBadgePillSize(label, fontSize, frame.countText)
  frame.countBg:SetSize(pillW, pillH)
  frame.countBg:SetAlpha(1)
  frame.countBg:Show()
  if frame.countBorder then
    frame.countBorder:SetAlpha(1)
    frame.countBorder:Show()
  end
  frame.countText:SetAlpha(1)
  frame.countText:Show()
  frame.count = normalized
end

local function UpdateBadgeSecret(frame, hasCountAlpha, countText, iconSize, show, r, g, b)
  if not frame then return end
  if show == false then
    HideBadge(frame, false)
    return
  end
  if not frame.countBg or not frame.countText then return end
  local fontSize = NormalizeBadgeFontSize(iconSize)
  ApplyBadgeFont(frame, fontSize)
  r = ClampChannel(r, DEFAULT_BADGE_COLOR[1])
  g = ClampChannel(g, DEFAULT_BADGE_COLOR[2])
  b = ClampChannel(b, DEFAULT_BADGE_COLOR[3])
  local cc = frame.countColor
  if not cc or cc[1] ~= r or cc[2] ~= g or cc[3] ~= b then
    if not cc then
      frame.countColor = { r, g, b }
    else
      cc[1], cc[2], cc[3] = r, g, b
    end
    frame.countText:SetTextColor(r, g, b, 1)
    if frame.countBorder and Helper.Widgets then
      Helper.Widgets.SetColor(frame.countBorder, r, g, b, 0.85)
    end
  end
  if not IsSecret(hasCountAlpha) then
    hasCountAlpha = ClampChannel(hasCountAlpha, 0)
  end
  if not IsSecret(countText) and type(countText) ~= "string" then
    countText = ""
  end
  frame.count = nil
  frame.countText:SetText(countText)
  local pillH = math.max(13, fontSize + 4)
  -- Never call GetStringWidth() or # on secret text; size cleanly for 1-2 digits.
  local pillW = math.max(pillH, math.ceil(fontSize * 1.45) + 6)
  frame.countBg:SetSize(pillW, pillH)
  frame.countBg:SetAlpha(hasCountAlpha)
  frame.countBg:Show()
  if frame.countBorder then
    frame.countBorder:SetAlpha(hasCountAlpha)
    frame.countBorder:Show()
  end
  frame.countText:SetAlpha(hasCountAlpha)
  frame.countText:Show()
end

local function MarkerSize()
  local sz = settings and settings.size
  if not IsFiniteNumber(sz) or sz < 12 or sz > 40 then
    return 22
  end
  return math.floor(sz + 0.5)
end

local function NewMarker(parent)
  local marker = CreateFrame("Frame", nil, parent)
  local first = CreateFrame("Frame", nil, marker)
  first:SetPoint("LEFT", marker, "LEFT", 0, 0)
  marker.first = first
  marker.icon = first:CreateTexture(nil, "ARTWORK")
  marker.icon:SetAllPoints(first)
  AttachBadge(marker, marker.icon, first)
  local second = CreateFrame("Frame", nil, marker)
  second.icon = second:CreateTexture(nil, "ARTWORK")
  second.icon:SetAllPoints()
  AttachBadge(second, second.icon, second)
  second:Hide()
  marker.second = second
  return marker
end

local function SetMarkerArt(marker, kind, remaining, extraRemaining, r, g, b)
  local size = MarkerSize()
  if kind == "secret" then
    local payload = remaining
    if IsSecret(payload) or type(payload) ~= "table" then return end
    local dual = payload.hasKillSlot and payload.hasLootSlot
    local targetW = dual and (size * 2 + DUAL_GAP) or size
    if marker.width ~= targetW or marker.size ~= size then
      marker:SetSize(targetW, size)
      marker.width, marker.size = targetW, size
    end
    local firstIsLoot = not payload.hasKillSlot and payload.hasLootSlot
    local firstArt = iconsByKey[firstIsLoot and settings.lootIcon or settings.killIcon] or ICONS[1]
    if marker.art ~= firstArt then
      marker.icon:SetTexture(firstArt.texture)
      marker.icon:SetTexCoord(0, 1, 0, 1)
      marker.art = firstArt
    end
    if marker.iconSize ~= size then
      marker.first:SetSize(size, size)
      marker.icon:SetSize(size, size)
      marker.iconSize = size
    end
    marker.first:SetAlpha(firstIsLoot and payload.lootAlpha or payload.killAlpha)
    UpdateBadgeSecret(marker,
      firstIsLoot and payload.lootHasCount or payload.killHasCount,
      firstIsLoot and payload.lootCountText or payload.killCountText,
      size, settings.showCount ~= false, r, g, b)
    if dual then
      local second = marker.second
      local lootArt = iconsByKey[settings.lootIcon] or ICONS[3] or ICONS[1]
      if second.art ~= lootArt then
        second.icon:SetTexture(lootArt.texture)
        second.icon:SetTexCoord(0, 1, 0, 1)
        second.art = lootArt
      end
      if second.size ~= size then
        second:SetSize(size, size)
        second.size = size
      end
      if not second.anchored or second.gap ~= DUAL_GAP then
        second:ClearAllPoints()
        second:SetPoint("LEFT", marker.first, "RIGHT", DUAL_GAP, 0)
        second.anchored, second.gap = true, DUAL_GAP
      end
      second:SetAlpha(payload.lootAlpha)
      UpdateBadgeSecret(second, payload.lootHasCount, payload.lootCountText, size, settings.showCount ~= false, r, g, b)
      second:Show()
    else
      if marker.second then
        marker.second:Hide()
        HideBadge(marker.second, false)
      end
    end
    return
  end

  local dual = kind == "both"
  local targetW = dual and (size * 2 + DUAL_GAP) or size
  if marker.width ~= targetW or marker.size ~= size then
    marker:SetSize(targetW, size)
    marker.width, marker.size = targetW, size
  end
  local art = iconsByKey[kind == "item" and settings.lootIcon or settings.killIcon] or ICONS[1]
  if marker.art ~= art then
    marker.icon:SetTexture(art.texture)
    marker.icon:SetTexCoord(0, 1, 0, 1)
    marker.art = art
  end
  if marker.iconSize ~= size then
    marker.first:SetSize(size, size)
    marker.icon:SetSize(size, size)
    marker.iconSize = size
  end
  marker.first:SetAlpha(1)
  UpdateBadge(marker, remaining, size, settings.showCount ~= false, r, g, b)
  if dual then
    local second = marker.second
    local lootArt = iconsByKey[settings.lootIcon] or ICONS[3] or ICONS[1]
    if second.art ~= lootArt then
      second.icon:SetTexture(lootArt.texture)
      second.icon:SetTexCoord(0, 1, 0, 1)
      second.art = lootArt
    end
    if second.size ~= size then
      second:SetSize(size, size)
      second.size = size
    end
    if not second.anchored or second.gap ~= DUAL_GAP then
      second:ClearAllPoints()
      second:SetPoint("LEFT", marker.first, "RIGHT", DUAL_GAP, 0)
      second.anchored, second.gap = true, DUAL_GAP
    end
    second:SetAlpha(1)
    UpdateBadge(second, extraRemaining, size, settings.showCount ~= false, r, g, b)
    second:Show()
  else
    if marker.second then
      marker.second:Hide()
      HideBadge(marker.second, true)
    end
  end
end

local function PaintMarker(marker, anchor, kind, placement, remaining, extraRemaining, r, g, b)
  placement = placement or settings.placement
  local position = PLACEMENTS[placement]
  if not position then
    placement = "above"
    position = PLACEMENTS.above
  end
  if marker.anchor ~= anchor or marker.placement ~= placement then
    marker:ClearAllPoints()
    marker:SetPoint(position[1], anchor, position[2], position[3], position[4])
    marker.anchor, marker.placement = anchor, placement
  end
  SetMarkerArt(marker, kind, remaining, extraRemaining, r, g, b)
end

local function HideMarker(unit)
  local marker = markers[unit]
  if marker then
    unitsByPlate[marker:GetParent()] = nil
    marker:SetScript("OnUpdate",nil)
    marker:Hide()
    marker:ClearAllPoints()
    marker:SetParent(UIParent)
    local clearText = not marker.secretMode
    HideBadge(marker, clearText)
    marker.anchor, marker.count, marker.extraCount, marker.secretPayload = nil, nil, nil, nil
    if marker.first then
      marker.first:SetAlpha(1)
    end
    if marker.second then
      marker.second:SetAlpha(1)
      marker.second:Hide()
      HideBadge(marker.second, clearText)
    end
    markers[unit] = nil
    local pool = marker.secretMode and spareSecretMarkers or spareMarkers
    pool[#pool + 1] = marker
  end
end

-- Mouseover may also refer to a portrait or a unit frame. Only the world and
-- this creature's own plate count as hovering the creature.
local function WorldHover(plate)
  if Read(IsMouselooking) or Read(IsCursorVisible)==false then return false end
  local foci=Read(GetMouseFoci)
  if type(foci)~="table" then return false end
  local focus=foci[1]
  if not Readable(focus) then return false end
  if not focus or focus==WorldFrame or focus==UIParent then return true end
  while focus and not Read(focus.IsForbidden,focus) do
    if focus==plate then return true end
    focus=Read(focus.GetParent,focus)
  end
  return false
end

local function PlateBar(plate)
  local frame = plate and Public(plate.UnitFrame)
  local bars = frame and Public(frame.HealthBarsContainer)
  return bars and Public(bars.healthBar) or (frame and Public(frame.healthBar)) or bars
end

local function HealthBar(plate)
  if not plate or Read(plate.IsForbidden, plate) == true then return end
  local bar=PlateBar(plate)
  local frame=plate and Public(plate.UnitFrame)
  if frame and Read(frame.IsShowOnlyName,frame)==true then return end
  if bar and not Read(bar.IsForbidden,bar) and Read(bar.IsVisible,bar)==true and Read(bar.GetEffectiveAlpha,bar)~=0 then return bar end
  if (frame == nil or (type(frame.IsShown) == "function" and Read(frame.IsShown, frame) == false))
      and Read(plate.IsVisible, plate) == true and Read(plate.GetEffectiveAlpha, plate) ~= 0 then
    return plate
  end
end

local function NeedsPlateMarker(unit, plate)
  if not settings.enabled or not plate or PlateUnit(plate)~=unit or not Read(plate.IsVisible,plate) then return false end
  return (Read(UnitExists,"target") and SameUnit(unit,"target")) or (not settings.targetOnly and HealthBar(plate))
end

-- A distant world mouseover can have quest data without a nameplate. One mouse-transparent
-- frame follows the pointer only for that case. Quest matching stays off the animation path.
local cursorMarker, secretCursorMarker, hoverRequest
local function WantsCursor(plate)
  if not settings.enabled or settings.cursorHover==false or settings.targetOnly or
      not Read(UnitExists,"mouseover") or (Read(UnitExists,"target") and SameUnit("mouseover","target")) then return false end
  if plate and (not Read(plate.IsVisible,plate) or not SameUnit(PlateUnit(plate),"mouseover")) then plate=nil end
  return not HealthBar(plate) and WorldHover(plate)
end

local function HideOneCursorMarker(marker)
  if marker then
    marker:Hide()
    local clearText = not marker.secretMode
    HideBadge(marker, clearText)
    marker.guid, marker.plate, marker.extraCount = nil, nil, nil
    if marker.first then
      marker.first:SetAlpha(1)
    end
    if marker.second then
      marker.second:SetAlpha(1)
      marker.second:Hide()
      HideBadge(marker.second, clearText)
    end
  end
end

local function HideCursorMarker()
  HideOneCursorMarker(cursorMarker)
  HideOneCursorMarker(secretCursorMarker)
end

local function PositionAtCursor(marker)
  local x, y = Read(GetCursorPosition)
  local scale = Read(UIParent.GetEffectiveScale, UIParent)
  if not IsFiniteNumber(x) or not IsFiniteNumber(y) or not IsFiniteNumber(scale) or scale <= 0 then return false end
  x, y = x / scale, y / scale + 12
  if marker.x ~= x or marker.y ~= y then
    marker:ClearAllPoints()
    marker:SetPoint("BOTTOM", UIParent, "BOTTOMLEFT", x, y)
    marker.x, marker.y = x, y
  end
  return true
end

local function FollowCursor(marker,elapsed)
  marker.checkIn=marker.checkIn-elapsed
  if marker.checkIn<=0 then
    marker.checkIn=.05
    if not WantsCursor(marker.plate) or Read(UnitIsDeadOrGhost,"mouseover")~=false
        or (marker.guid and marker.guid~=Read(UnitGUID,"mouseover")) then
      HideCursorMarker()
      return
    end
  end
  if not PositionAtCursor(marker) then HideCursorMarker() end
end

local function ShowMarker(unit, plate, kind, remaining, extraRemaining)
  local wantSecret = kind == "secret"
  local marker = markers[unit]
  if not marker or marker:GetParent() ~= plate or (marker.secretMode == true) ~= wantSecret then
    HideMarker(unit)
    local pool = wantSecret and spareSecretMarkers or spareMarkers
    marker = table.remove(pool) or NewMarker(UIParent)
    marker.secretMode = wantSecret or nil
    marker:SetParent(plate)
    marker:EnableMouse(false)
    markers[unit], unitsByPlate[plate] = marker, unit
  end
  local frame = Public(plate.UnitFrame)
  local bar = HealthBar(plate)
  local level = Read((frame or plate).GetFrameLevel, frame or plate)
  if IsFiniteNumber(level) then marker:SetFrameLevel(level + 2) end
  local r, g, b = DifficultyColor(unit)
  PaintMarker(marker, bar or plate, kind, not bar and "above" or nil, remaining, extraRemaining, r, g, b)
  marker.kind, marker.guid, marker.revision, marker.extraCount = kind, Read(UnitGUID, unit), questRevision, extraRemaining
  marker.secretPayload = wantSecret and remaining or nil
  marker:Show()
end

-- What happened with quest mobs, for `/rtw questkills log`: the last LOG_SIZE outcomes, each mob's
-- same outcome at most once a minute. Plain mobs (no quest in their tooltip) aren't logged.
local function UnitLabel(unit)
  local name = Read(UnitName, unit)
  return type(name) == "string" and name ~= "" and name or nil
end

local lastLogBody, lastLogCount = nil, 0
local function Log(name, outcome)
  if settings.recordLog==false then return end
  local key = (name or "?") .. "|" .. outcome
  local now = GetTime()
  if (logged[key] or 0) > now then
    return
  end
  logged[key] = now + LOG_REPEAT
  if type(settings.log) ~= "table" then
    settings.log = {}
  end
  local zone = Read(GetRealZoneText)
  local inside = Read(IsInInstance)
  local stamp = type(date) == "function" and date("%m-%d %H:%M:%S") or ""
  local body = ("%s%s: %s - %s"):format(type(zone) == "string" and zone or "?",
    inside == true and " (instance)" or "", name or "a mob whose name the game hides here", outcome)
  -- The same line again: one line with a count (Blackrock Depths filled all 30 lines with one, once a minute).
  if body == lastLogBody and #settings.log > 0 then
    lastLogCount = lastLogCount + 1
    settings.log[#settings.log] = ("%s %s (%d times)"):format(stamp, body, lastLogCount)
    return
  end
  lastLogBody, lastLogCount = body, 1
  settings.log[#settings.log + 1] = stamp .. " " .. body
  while #settings.log > LOG_SIZE do
    table.remove(settings.log, 1)
  end
end

local function UpdateCursor(plate,data)
  if not WantsCursor(plate) then HideCursorMarker(); return false end
  local kind, _, _, remaining, extra = NeededObjective("mouseover", data)
  local guid=Read(UnitGUID,"mouseover")
  if not kind then
    local shownMarker = (secretCursorMarker and secretCursorMarker:IsShown() and secretCursorMarker) or cursorMarker
    local active = shownMarker and (
      (shownMarker.kind == "secret" and (settings.kills or settings.loot))
      or (shownMarker.kind == "both" and settings.kills and settings.loot)
      or (shownMarker.kind ~= "both" and shownMarker.kind ~= "secret" and settings[shownMarker.kind == "item" and "loot" or "kills"])
    )
    if kind~=nil or not guid or not active or shownMarker.guid~=guid or shownMarker.revision~=questRevision then
      HideCursorMarker()
    end
    return kind
  end
  local wantSecret = kind == "secret"
  local targetMarker
  if wantSecret then
    HideOneCursorMarker(cursorMarker)
    if not secretCursorMarker then
      secretCursorMarker = NewMarker(UIParent)
      secretCursorMarker.secretMode = true
      secretCursorMarker:EnableMouse(false)
      secretCursorMarker:SetFrameStrata("TOOLTIP")
      secretCursorMarker:SetClampedToScreen(true)
      secretCursorMarker:SetScript("OnUpdate", FollowCursor)
    end
    targetMarker = secretCursorMarker
  else
    HideOneCursorMarker(secretCursorMarker)
    if not cursorMarker then
      cursorMarker=NewMarker(UIParent)
      cursorMarker:EnableMouse(false)
      cursorMarker:SetFrameStrata("TOOLTIP")
      cursorMarker:SetClampedToScreen(true)
      cursorMarker:SetScript("OnUpdate",FollowCursor)
    end
    targetMarker = cursorMarker
  end
  local newlyMarked=not targetMarker:IsShown() or targetMarker.guid~=guid or targetMarker.kind~=kind
  targetMarker.kind,targetMarker.guid,targetMarker.plate,targetMarker.revision,targetMarker.extraCount=kind,guid,plate,questRevision,extra
  targetMarker.checkIn=0
  if PositionAtCursor(targetMarker) then
    local r, g, b = DifficultyColor("mouseover")
    SetMarkerArt(targetMarker, kind, remaining, extra, r, g, b)
    targetMarker:Show()
    if newlyMarked and settings.recordLog~=false then
      local what = kind == "secret" and "evaluated above cursor via secret-safe quest match"
        or (kind == "both" and "kill and loot icons shown above cursor"
        or (kind == "item" and "loot icon shown above cursor" or "kill icon shown above cursor"))
      Log(UnitLabel("mouseover"), what)
    end
  else
    HideCursorMarker()
  end
  return true
end

local function UpdateUnit(unit,plate,data)
  plate=plate or Read(C_NamePlate.GetNamePlateForUnit,unit,false)
  if not plate and markers[unit] then plate=markers[unit]:GetParent() end
  if not NeedsPlateMarker(unit,plate) then HideMarker(unit); return false end
  local previous=unitsByPlate[plate]
  if previous and previous ~= unit then HideMarker(previous) end
  local needed, reason, detail, remaining, extra = NeededObjective(unit, data)
  if needed then
    ShowMarker(unit, plate, needed, remaining, extra)
    if needed == "secret" then
      Log(UnitLabel(unit), "evaluated via secret-safe quest match (visible only if an unfinished objective of yours matches)")
    else
      local label = needed == "both" and "marked as a kill and loot objective"
        or (needed == "item" and "marked as a loot source" or "marked as a kill objective")
      Log(UnitLabel(unit), label
        .. (reason == "related" and " (the game links it to your quest; its tooltip named none)" or "")
        .. (reason == "hidden" and " (the game hid its objective lines; decided by the quest its tooltip names)" or "")
        .. (reason == "listed" and " (its tooltip lists a quest the game won't name; decided by your log)" or ""))
    end
    return true
  end
  if needed == false and (reason == NO_MATCH or reason == SWITCHED_OFF or reason == PARTY_UNSURE) then
    Log(UnitLabel(unit), "not marked: " .. reason .. (detail and (" (" .. detail .. ")") or ""))
  end
  local marker=markers[unit]
  if needed==nil and marker and marker:GetParent()==plate and marker.revision==questRevision
      and marker.guid and marker.guid==Read(UnitGUID,unit) then
    if marker.kind == "secret" then
      if type(marker.secretPayload) == "table" then
        ShowMarker(unit, plate, marker.kind, marker.secretPayload, marker.extraCount)
      else
        HideMarker(unit)
      end
    else
      ShowMarker(unit, plate, marker.kind, marker.count, marker.extraCount)
    end
  else HideMarker(unit) end
  return needed
end

-- Some builds resolve only numbered nameplate tokens through GetNamePlateForUnit.
-- UnitIsUnit also protects against a tooltip arriving as Blizzard recycles a frame.
local function FocusPlate(alias)
  local function match(plate)
    local unit=PlateUnit(plate)
    if unit and Read(plate.IsVisible,plate) and SameUnit(unit,alias) then return unit,plate end
  end
  local unit,plate=match(Read(C_NamePlate.GetNamePlateForUnit,alias,false))
  if unit then return unit,plate end
  local plates=Read(C_NamePlate.GetNamePlates)
  if type(plates)=="table" then
    for _,candidate in pairs(plates) do
      unit,plate=match(candidate)
      if unit then return unit,plate end
    end
  end
end

local function ClearMarkers()
  for unit in pairs(markers) do
    HideMarker(unit)
  end
  retries = {}
  hoverRequest=nil
  HideCursorMarker()
end

local lookAgain = false

local function RetryUnit(unit, attempt, request)
  local delay = RETRY_DELAYS[attempt]
  if not delay then
    retries[unit] = nil
    return
  end
  C_Timer.After(delay, function()
    if retries[unit] == request then
      if reindex then
        lookAgain = true
        retries[unit] = nil
      elseif UpdateUnit(unit) == nil then
        RetryUnit(unit, attempt + 1, request)
      else
        retries[unit] = nil
      end
    end
  end)
end

local watchedBars=setmetatable({}, {__mode="k"})
local CheckUnit,UpdateFocus
local function BarVisibilityChanged(bar)
  local plate=watchedBars[bar]
  local unit=PlateUnit(plate)
  if settings.enabled and unit then
    if reindex then
      lookAgain = true
    elseif SameUnit(unit,"mouseover") then UpdateFocus("mouseover") else CheckUnit(unit,plate) end
  end
end

CheckUnit=function(unit,plate,data)
  plate=plate or Read(C_NamePlate.GetNamePlateForUnit,unit,false)
  local bar=plate and PlateUnit(plate)==unit and PlateBar(plate)
  if bar and not Read(bar.IsForbidden,bar) and bar.HookScript then
    if not watchedBars[bar] then
      bar:HookScript("OnShow",BarVisibilityChanged)
      bar:HookScript("OnHide",BarVisibilityChanged)
    end
    watchedBars[bar]=plate
  end
  if UpdateUnit(unit,plate,data) == nil then
    if not retries[unit] then
      local request = {}
      retries[unit] = request
      RetryUnit(unit, 1, request)
    end
  else
    retries[unit] = nil
  end
end

local previousFocus={}
UpdateFocus=function(alias, data)
  local unit,plate
  if settings.enabled and reindex then
    lookAgain = true
  end
  if settings.enabled and not reindex and next(questByID) and Read(UnitExists,alias) then
    unit,plate=FocusPlate(alias)
  end
  local old=previousFocus[alias]
  previousFocus[alias]=unit
  if old and old~=unit then CheckUnit(old,markers[old] and markers[old]:GetParent()) end
  if unit then CheckUnit(unit,plate,data) end
  if alias=="mouseover" then
    if not reindex and next(questByID) then return UpdateCursor(plate,data) end
    HideCursorMarker()
  end
  return false
end

local function MouseoverChanged()
  local guid=Read(UnitGUID,"mouseover")
  local shownMarker = (secretCursorMarker and secretCursorMarker:IsShown() and secretCursorMarker) or cursorMarker
  if not guid or (shownMarker and shownMarker.guid~=guid) then HideCursorMarker() end
  local request={}
  hoverRequest=request
  local function check(attempt)
    if hoverRequest~=request then return end
    if UpdateFocus("mouseover")==nil and RETRY_DELAYS[attempt] then
      C_Timer.After(RETRY_DELAYS[attempt],function() check(attempt+1) end)
    end
  end
  check(1)
end

local function RefreshVisible()
  local plates=Read(C_NamePlate.GetNamePlates)
  for _,plate in pairs(type(plates)=="table" and plates or {}) do
    local unit=PlateUnit(plate)
    if unit then CheckUnit(unit,plate) end
  end
  UpdateFocus("target")
  UpdateFocus("mouseover")
end

-- `rebuild`: the quest log may have changed. Nameplates are looked at again only when your objectives did, or
-- something else asked (a group change).
ScheduleRefresh = function(rebuild, force)
  if not settings.enabled then
    reindex = true
    if refreshTimer then
      refreshTimer:Cancel()
      refreshTimer = nil
    end
    ClearMarkers()
    return
  end
  reindex = reindex or rebuild
  lookAgain = lookAgain or not rebuild or force == true
  if refreshTimer then
    return
  end
  refreshTimer = C_Timer.NewTimer(REFRESH_DELAY, function()
    refreshTimer = nil
    local changed = false
    if reindex then
      changed = IndexObjectives()
      reindex = false
    end
    if changed or lookAgain then
      lookAgain = false
      RefreshVisible()
    end
  end)
end

local PREVIEW_STRATA = "FULLSCREEN_DIALOG"

local function Preview()
  if not preview then
    local W = Helper.Widgets
    preview = CreateFrame("Frame", "ReadyToWorkQuestMarkerPreview", UIParent)
    preview:SetPoint("TOP", UIParent, "TOP", 0, -210)
    preview:SetFrameStrata(PREVIEW_STRATA)
    preview:SetToplevel(true)
    if W then
      preview:SetSize(360, 108)
      W.Shadow(preview, 14, .48)
      preview.bg, preview.border = W.Surface(preview, "lg", W.colors.window, W.colors.borderStrong)
      W.TopSheen(preview, .03)
      local title = W.Font(preview, "heading")
      title:SetPoint("TOP", 0, -10)
      title:SetJustifyH("CENTER")
      title:SetText("Quest marker preview")
      for index, label in ipairs({ "Kill target", "Loot target" }) do
        local plate = CreateFrame("Frame", nil, preview)
        plate:SetSize(88, 20)
        plate:SetPoint("CENTER", preview, "CENTER", index == 1 and -84 or 84, -18)
        W.Surface(plate, "md", { .58, .14, .14, 1 }, { .95, .36, .36, .55 })
        local name = W.Font(plate, "small")
        name:SetTextColor(unpack(W.colors.text))
        name:SetPoint("CENTER")
        name:SetJustifyH("CENTER")
        name:SetText(label)
        preview[index] = { plate = plate, marker = NewMarker(plate) }
      end
    else
      preview:SetSize(345, 100)
      local background = preview:CreateTexture(nil, "BACKGROUND")
      background:SetAllPoints()
      background:SetColorTexture(0.04, 0.04, 0.04, 0.94)
      local title = preview:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      title:SetPoint("TOP", 0, -7)
      title:SetText("Quest marker preview")
      for index, label in ipairs({ "Kill target", "Loot target" }) do
        local plate = CreateFrame("Frame", nil, preview)
        plate:SetSize(84, 17)
        plate:SetPoint("CENTER", preview, "CENTER", index == 1 and -82 or 82, -20)
        local bar = plate:CreateTexture(nil, "BACKGROUND")
        bar:SetAllPoints()
        bar:SetColorTexture(0.56, 0.11, 0.10)
        local name = plate:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        name:SetPoint("CENTER")
        name:SetText(label)
        preview[index] = { plate = plate, marker = NewMarker(plate) }
      end
    end
  end
  for index, sample in ipairs(preview) do
    PaintMarker(sample.marker, sample.plate, index == 1 and "monster" or "item", nil, index == 1 and 4 or 2)
    sample.marker:Show()
  end
  preview:SetFrameStrata(PREVIEW_STRATA)
  preview:Show()
  if preview.Raise then preview:Raise() end
  if previewTimer then previewTimer:Cancel() end
  previewTimer = C_Timer.NewTimer(6, function() preview:Hide() end)
end

local function HidePreview()
  if previewTimer then
    if previewTimer.Cancel then previewTimer:Cancel() end
    previewTimer = nil
  end
  if preview and preview:IsShown() then
    preview:Hide()
  end
end

local function CheckTarget()
  if not settings.enabled then
    Helper.Print("Quest markers are off.")
    return
  end
  if Read(UnitExists, "target") ~= true then
    Helper.Print("Target the mob you want to check.")
    return
  end
  if reindex then
    IndexObjectives()
    reindex = false
  end
  UpdateFocus("target")
  for unit, marker in pairs(markers) do
    if SameUnit(unit, "target") then
      Helper.Print(marker.kind == "secret" and "Using secret-safe quest matching in this instance (icon shows only if an unfinished objective of yours matches)."
        or (marker.kind == "both" and "Matched unfinished kill and loot objectives."
        or (marker.kind == "item" and "Matched an unfinished loot objective." or "Matched an unfinished kill objective.")))
      return
    end
  end
  local kind, reason = NeededObjective("target")
  Helper.Print(kind == "secret" and "Using secret-safe quest matching in this instance (icon shows only if an unfinished objective of yours matches)."
    or (kind and "Matched a quest objective. Forever currently exposes no visible nameplate anchor for the target." or reason))
end

Helper.Feature(function()
  lineTypes = Enum and Enum.TooltipDataLineType
  if not (lineTypes and lineTypes.QuestTitle and lineTypes.QuestObjective
      and C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo and C_QuestLog.IsComplete
      and C_QuestLog.GetQuestObjectives and C_TooltipInfo and C_TooltipInfo.GetUnit
      and C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlateForUnit) then
    return
  end
  settings = Helper.db.questKills
  local defaults = Helper.features.questKills.defaults
  if not iconsByKey[settings.killIcon] then settings.killIcon = defaults.killIcon end
  if not iconsByKey[settings.lootIcon] then settings.lootIcon = defaults.lootIcon end
  if not PLACEMENTS[settings.placement] then settings.placement = defaults.placement end
  if not IsFiniteNumber(settings.size) or settings.size < 12 or settings.size > 40 then settings.size = defaults.size end

  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit,function(tip,data)
      if tip~=GameTooltip or not settings.enabled or not Read(UnitExists,"mouseover") then return end
      if tip.IsForbidden and tip:IsForbidden() then return end
      if not IsPublicTable(data) then return end
      local _,unit=Read(tip.GetUnit,tip)
      local guid=Public(data.guid)
      local current=guid and Read(UnitGUID,"mouseover")
      if guid and current then
        if guid~=current then return end
      elseif unit~="mouseover" and (not unit or not SameUnit(unit,"mouseover")) then return end
      UpdateFocus("mouseover",data)
    end)
  end
  Helper.QuestMarkers = {
    icons = ICONS,
    refresh = ScheduleRefresh,
    preview = Preview,
    hidePreview = HidePreview,
    check = CheckTarget,
    attachBadge = AttachBadge,
    updateBadge = UpdateBadge,
    reset = function()
      for key, value in pairs(defaults) do
        if key ~= "enabled" then settings[key] = value end
      end
      ScheduleRefresh()
    end,
  }

  Helper.On("NAME_PLATE_UNIT_ADDED", function(unit)
    if not settings.enabled or reindex or not IsNameplateUnit(unit) then
      return
    end
    retries[unit] = nil
    CheckUnit(unit)
    -- The default unit frame can finish attaching its health bar after the event.
    C_Timer.After(0,function()
      if settings.enabled and not reindex then
        if SameUnit(unit,"mouseover") then UpdateFocus("mouseover") else CheckUnit(unit) end
      end
    end)
  end)
  Helper.On("NAME_PLATE_UNIT_REMOVED", function(unit)
    if IsNameplateUnit(unit) then
      retries[unit] = nil
      HideMarker(unit)
      if previousFocus.mouseover==unit then C_Timer.After(0,function() UpdateFocus("mouseover") end) end
    end
  end)
  Helper.OnUnit("UNIT_HEALTH", Helper.WORLD_UNITS, function(unit)
    if IsNameplateUnit(unit) and markers[unit] and Read(UnitIsDeadOrGhost, unit) ~= false then
      HideMarker(unit)
    end
  end)
  for _, event in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }) do
    Helper.On(event, function() ScheduleRefresh(true) end)
  end
  Helper.On("GROUP_ROSTER_UPDATE", function() ScheduleRefresh() end)   -- (joining or leaving a group changes what is sure)
  Helper.On("PLAYER_LEVEL_UP", function() ScheduleRefresh() end)
  -- An enemy's nameplate the game keeps from addons (forbidden): nothing can be drawn on it. Said once a
  -- zone in the log, so a dungeon without markers can be told apart from a quest that wasn't recognised.
  local forbiddenNoted
  Helper.On("FORBIDDEN_NAME_PLATE_UNIT_ADDED", function(unit)
    if forbiddenNoted or not settings.enabled or not next(questByID) or not Readable(unit) then
      return
    end
    if Read(UnitCanAttack, "player", unit) == true then
      forbiddenNoted = true
      Log(nil, "the game keeps enemy nameplates here from addons: markers can't be drawn on them")
    end
  end)
  Helper.On("PLAYER_REGEN_DISABLED", function() ScheduleRefresh() end)
  Helper.On("PLAYER_REGEN_ENABLED", function() ScheduleRefresh() end)
  Helper.On("PLAYER_ENTERING_WORLD", function()
    forbiddenNoted = nil
    logged, lastLogBody, lastLogCount = {}, nil, 0
    ClearMarkers()
    ScheduleRefresh(true, true)
  end)
  Helper.On("PLAYER_TARGET_CHANGED", function()
    UpdateFocus("target")
    UpdateFocus("mouseover")
  end)
  Helper.On("UPDATE_MOUSEOVER_UNIT", MouseoverChanged)

  Helper.commands.questkills = function(rest)
    if rest == "check" then
      CheckTarget()
    elseif rest == "preview" then
      Preview()
    elseif rest == "party on" or rest == "party off" then
      settings.partyGuesses = rest == "party on"
      Helper.Print(settings.partyGuesses
        and "In a group, quest mobs the game won't tie to a quest are marked too. Some may be for a party member's quest."
        or "In a group, only mobs that are sure to be for your own quests are marked.")
      ScheduleRefresh()
    elseif rest == "log" then
      local log = type(settings.log) == "table" and settings.log or {}
      Helper.Print(#log == 0 and "No quest mob has been logged yet." or "the last quest mobs seen:")
      for _, line in ipairs(log) do
        Helper.Print(line)
      end
    elseif Helper.Toggle(settings, rest, "Quest markers") then
      ScheduleRefresh(true, true)
    else
      if refreshTimer then
        refreshTimer:Cancel()
        refreshTimer = nil
      end
      ClearMarkers()
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw questkills on | off | preview | check | log - private quest mob markers"
  Helper.help[#Helper.help + 1] = "/rtw questkills party on | off - in a group, also mark mobs that may be for a party member's quest"
  ScheduleRefresh(true)
end)
