-- Adds the skill a herb, ore vein, locked chest, fishing pool or corpse needs to its tooltip, beside yours,
-- colored like a recipe: red can't, orange / yellow / green skill-up chance, grey no more skill-ups.
--
-- Where the numbers come from (GatherData.lua, built by Tools/gatherdata.py): the open Classic server database (CMaNGOS
-- classic-db) joined to the game's own Lock table. The rules are that server's:
--   gathering skill-ups (Player::UpdateGatherSkill): orange below need+25, yellow below +50, green below
--     +100, grey from +100; something that needs 1 counts as needing 5 there;
--   corpses (Spell::EffectSkinning): level under 10 needs 1, under 20 needs (level-10)*10, else level*5;
--   fishing (GameObject fishing): zone skill from skill_fishing_base_level (subzone first, then zone);
--     below it nothing is caught, and a catch is sure from zone skill + 95.
-- Your skill comes from C_SkillInfo (rank, plus bonuses as modifier). Tooltip text and units can be secret
-- values: then nothing is added.

local _, Helper = ...

local Gather = {}
Helper.Gather = Gather

local SKILL_IDS = { herb = 182, mine = 186, skin = 393, fish = 356, lock = 633, eng = 202 }
local SKILL_NAMES = { herb = "Herbalism", mine = "Mining", skin = "Skinning", fish = "Fishing", lock = "Lockpicking",
  eng = "Engineering" }
local STATUS_ORDER = { "herb", "mine", "skin", "fish", "lock", "eng" }
local COLORS = {
  red = { 1, .13, .13 }, orange = { 1, .5, .25 }, yellow = { 1, 1, 0 }, green = { .25, .75, .25 }, grey = { .55, .55, .55 },
}
-- The game's corpse lines (GlobalStrings) -> the skill they stand for.
local CORPSE_LINES = {
  { "UNIT_SKINNABLE_LEATHER", "skin" }, { "UNIT_SKINNABLE_HERB", "herb" },
  { "UNIT_SKINNABLE_ROCK", "mine" }, { "UNIT_SKINNABLE_BOLTS", "eng" },
}
-- Skinnable Classic/Forever worldboss (rank 3 -> "Level ?? ... (Boss)", UnitLevel == -1)
-- creatures whose true server level is below 63 (verified against CMaNGOS + QuestieDB Forever
-- 1.60.1 + ForeverDungeonJournal): The Beast in UBRS (NPC 10430) is level 62 (Skinning 310).
local BOSS_LEVEL_BY_NAME = {
  ["The Beast"] = 62,
  ["Die Bestie"] = 62,
  ["La Bête"] = 62,
  ["La Bestia"] = 62,
  ["A Fera"] = 62,
}
local SKINNABLE_BOSS_NAMES = {
  ["the beast"] = true, ["die bestie"] = true, ["la bête"] = true, ["la bestia"] = true, ["a fera"] = true,
  ["chillhowl"] = true, ["khalith the dreadspinner"] = true, ["elder tangleclaw"] = true,
  ["old gloomlurker"] = true, ["bandalar"] = true, ["the wild king"] = true,
  ["sylvestris dusksong"] = true, ["onyxia"] = true, ["magmadar"] = true,
}
local SKINNABLE_NAME_KEYWORDS = { "yeti", "wendigo", "worgen", "silithid", "nerubian" }

local settings
local skillCache = {}
local cachedZone, cachedSub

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

local function IsSecret(value)
  if issecretvalue and issecretvalue(value) then return true end
  if canaccessvalue and not canaccessvalue(value) then return true end
  return false
end

local function Plain(value)
  if Readable(value) then return value end
end

local function Call(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, a, b = pcall(func, ...)
  if ok then return Plain(a), Plain(b) end
end

local function Text(line)
  local text = Readable(line) and type(line) == "table" and Plain(line.leftText)
  return type(text) == "string" and text or nil
end

local function CleanText(text)
  if type(text) ~= "string" then return nil end
  local clean = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
  return clean:match("^%s*(.-)%s*$")
end

local cachedCorpseFmt, cachedCorpsePat
local function CorpseTitlePattern()
  local fmt = _G and Plain(_G.CORPSE_TOOLTIP)
  if fmt == cachedCorpseFmt and cachedCorpsePat then return cachedCorpsePat end
  cachedCorpseFmt = fmt
  if type(fmt) == "string" and fmt ~= "" then
    local pat = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    pat = pat:gsub("%%%%%d*%%?%$?s", "(.+)", 1)
    if pat:find("(.+)", 1, true) then
      cachedCorpsePat = "^" .. pat .. "$"
      return cachedCorpsePat
    end
  end
  cachedCorpsePat = "^[Cc]orpse of%s+(.+)$"
  return cachedCorpsePat
end

local function CleanCorpseTitle(text)
  local clean = CleanText(text)
  if not clean or clean == "" then return nil end
  local inner = clean:match(CorpseTitlePattern()) or clean:match("^[Cc]orpse of%s+(.+)$")
  return inner and inner:match("^%s*(.-)%s*$") or clean
end

local function IsRedRGB(r, g, b)
  return type(r) == "number" and type(g) == "number" and type(b) == "number"
    and r >= 0.8 and g <= 0.35 and b <= 0.35
end

local function GatherBandFromRGB(r, g, b)
  if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then return nil end
  if IsRedRGB(r, g, b) then return "red" end
  if r >= 0.85 and g >= 0.40 and g <= 0.65 and b <= 0.35 then return "orange" end
  if r >= 0.85 and g >= 0.92 and b <= 0.25 then return "yellow" end -- excludes gold (1, 0.82, 0)
  if r <= 0.40 and g >= 0.60 and b <= 0.40 then return "green" end
  return nil
end

local function LineRGB(line)
  if not (Readable(line) and type(line) == "table") then return nil end
  local col = Plain(line.leftColor)
  if type(col) ~= "table" then return nil end
  if type(col.GetRGB) == "function" then
    local ok, cr, cg, cb = pcall(col.GetRGB, col)
    if ok then
      local r, g, b = Plain(cr), Plain(cg), Plain(cb)
      if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
    end
  else
    local r, g, b = Plain(col.r), Plain(col.g), Plain(col.b)
    if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
  end
end

local function IsRedLine(line, rawText)
  local r, g, b = LineRGB(line)
  if IsRedRGB(r, g, b) then return true end
  if type(rawText) == "string" then
    if rawText:find("^%s*|cnRED_FONT_COLOR:") then return true end
    local rh, gh, bh = rawText:match("^%s*|c%x%x(%x%x)(%x%x)(%x%x)")
    if rh and gh and bh then
      local cr, cg, cb = tonumber(rh, 16), tonumber(gh, 16), tonumber(bh, 16)
      if cr and cg and cb and IsRedRGB(cr / 255, cg / 255, cb / 255) then return true end
    end
  end
  return false
end

local function HasSecretUnitName(lines)
  if type(lines) ~= "table" then return false end
  local first = lines[1]
  return Readable(first) and type(first) == "table" and IsSecret(first.leftText)
end

local cachedLevelFmt, cachedLevelPat
local function LevelPattern()
  local fmt = _G and Plain(_G.TOOLTIP_UNIT_LEVEL)
  if fmt == cachedLevelFmt and cachedLevelPat then return cachedLevelPat end
  cachedLevelFmt = fmt
  if type(fmt) == "string" and fmt ~= "" then
    local pat = fmt:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    local hasNum = pat:find("%%%%%d*%%?%$?d") ~= nil
    if hasNum then
      pat = pat:gsub("%%%%%d*%%?%$?d", "(%%d+)", 1):gsub("%%%%%d*%%?%$?s", ".-")
    else
      pat = pat:gsub("%%%%%d*%%?%$?s", "(%%d+)", 1):gsub("%%%%%d*%%?%$?s", ".-")
    end
    if pat:find("(%d+)", 1, true) then
      cachedLevelPat = pat
      return pat
    end
  end
  cachedLevelPat = "[Ll]evel%s+(%d+)"
  return cachedLevelPat
end

local function TooltipLevel(lines)
  if type(lines) ~= "table" then return nil end
  local unitLevelType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.UnitLevel
  if unitLevelType ~= nil then
    for _, line in ipairs(lines) do
      if Readable(line) and type(line) == "table" and Plain(line.type) == unitLevelType then
        local clean = CleanText(Text(line))
        if clean then
          local lvl = clean:match("(%d+)")
          if lvl then return tonumber(lvl) end
        end
      end
    end
  end
  local pat = LevelPattern()
  for _, line in ipairs(lines) do
    local clean = CleanText(Text(line))
    if clean then
      local lvl = clean:match(pat) or clean:match("[Ll]evel%s+(%d+)")
      if lvl then return tonumber(lvl) end
    end
  end
end

local function InspectCorpseLines(lines)
  if type(lines) ~= "table" then return false, false, nil end
  local titleName = lines[1] and CleanCorpseTitle(Text(lines[1])) or nil
  local hasBossTag, hasSkullText = false, false
  local bossWord = _G and Plain(_G.BOSS)
  local bossToken = type(bossWord) == "string" and bossWord ~= "" and ("(" .. CleanText(bossWord) .. ")") or nil
  local unitLevelType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.UnitLevel
  local skullPat = LevelPattern():gsub("%%(%d%+%)", "%%?%%?")
  for _, line in ipairs(lines) do
    local clean = CleanText(Text(line))
    if clean and clean ~= "" then
      if not hasBossTag then
        if clean:find("%(%s*[Bb][Oo][Ss][Ss]%s*%)") or (bossToken and clean:find(bossToken, 1, true)) then
          hasBossTag = true
        end
      end
      if not hasSkullText then
        local isLevelLine = unitLevelType ~= nil and Readable(line) and type(line) == "table"
          and Plain(line.type) == unitLevelType
        if (isLevelLine and clean:find("??", 1, true))
          or clean:find("[Ll]evel%s+%?%?")
          or (skullPat ~= LevelPattern() and clean:find(skullPat)) then
          hasSkullText = true
        end
      end
    end
  end
  return hasBossTag, hasSkullText, titleName
end

local function MatchesCorpsePair(clean, pair)
  if not clean or clean == "" then return false end
  local wanted = _G and Plain(_G[pair[1]])
  if type(wanted) == "string" and clean == CleanText(wanted) then return true end
  local reqFmt = _G and Plain(_G.ITEM_REQ_SKILL)
  local sname = SKILL_NAMES[pair[2]]
  if sname then
    if clean == ("Requires " .. sname) then return true end
    if type(reqFmt) == "string" and reqFmt:find("%%s") then
      local ok, formatted = pcall(string.format, reqFmt, sname)
      if ok and type(formatted) == "string" and clean == CleanText(formatted) then return true end
    end
  end
  return false
end

local function HasCorpseSkillLine(lines)
  if type(lines) ~= "table" then return false end
  for _, line in ipairs(lines) do
    local clean = CleanText(Text(line))
    if clean and clean ~= "" then
      for _, pair in ipairs(CORPSE_LINES) do
        if MatchesCorpsePair(clean, pair) then
          return true
        end
      end
    end
  end
  return false
end

local ReadTooltipLineColor
local function DetectSecretCorpseGather(lines, tooltip)
  if not HasSecretUnitName(lines) then return nil end
  local lineTypes = Enum and Enum.TooltipDataLineType
  local unitLevelType = lineTypes and lineTypes.UnitLevel or 47
  local unitDeadType = lineTypes and lineTypes.UnitDead or 49
  local hasDeadLine = false
  for _, line in ipairs(lines) do
    if Readable(line) and type(line) == "table" and Plain(line.type) == unitDeadType then
      hasDeadLine = true
      break
    end
  end
  local anchorType = hasDeadLine and unitDeadType or unitLevelType
  local seenAnchor = false
  for i, line in ipairs(lines) do
    local lineOk = Readable(line) and type(line) == "table"
    local ltype = lineOk and Plain(line.type) or nil
    if ltype == anchorType then
      seenAnchor = true
    elseif seenAnchor and lineOk and IsSecret(line.leftText)
      and (ltype == 0 or ltype == 41 or ltype == 42 or ltype == 43) then
      local r, g, b = LineRGB(line)
      if not r and tooltip and ReadTooltipLineColor then
        local lineIdx = Plain(line.lineIndex)
        r, g, b = ReadTooltipLineColor(tooltip, type(lineIdx) == "number" and lineIdx > 0 and lineIdx or i)
      end
      local band = GatherBandFromRGB(r, g, b)
      if band then
        return band
      end
    end
  end
  return nil
end

local NON_SKINNABLE_TYPES = {
  "elemental", "mechanical", "undead", "demon", "totem", "aberration", "giant",
}

local function IsExcludedCreatureType(val)
  if type(val) ~= "string" or val == "" then return false end
  local low = val:lower()
  for _, bad in ipairs(NON_SKINNABLE_TYPES) do
    if low:find("%f[%a]" .. bad .. "%f[^%a]") then return true end
  end
  return false
end

local function IsSkinnableCreatureFallback(lines, extra)
  if not (settings and settings.mode == "custom" and settings.corpses == true) then return false end
  if not (type(extra) == "table" and extra.isDeadNpc == true) then return false end
  if Gather.Skill("skin") ~= nil then return false end
  if HasSecretUnitName(lines) then return false end
  if IsExcludedCreatureType(extra.creatureType) then return false end
  local beastWord = _G and Plain(_G.CREATURE_TYPE_BEAST)
  local dragonWord = _G and Plain(_G.CREATURE_TYPE_DRAGONKIN)
  local function isSkinType(val)
    if type(val) ~= "string" or val == "" then return false end
    local low = val:lower()
    if low:find("%f[%a]beast%f[^%a]") or low:find("%f[%a]dragonkin%f[^%a]") then return true end
    if type(beastWord) == "string" and beastWord ~= "" and low:find(beastWord:lower(), 1, true) then return true end
    if type(dragonWord) == "string" and dragonWord ~= "" and low:find(dragonWord:lower(), 1, true) then return true end
    return false
  end
  if isSkinType(extra.creatureType) then return true end
  for _, line in ipairs(lines) do
    local clean = CleanText(Text(line))
    if clean then
      if IsExcludedCreatureType(clean) then return false end
      if isSkinType(clean) then return true end
    end
  end
  local name = extra.unitName or (lines[1] and CleanCorpseTitle(Text(lines[1]))) or nil
  if type(name) == "string" and name ~= "" then
    local low = name:lower()
    if SKINNABLE_BOSS_NAMES[low] then return true end
    for _, kw in ipairs(SKINNABLE_NAME_KEYWORDS) do
      if low:find(kw, 1, true) then return true end
    end
  end
  return false
end

local function ReadSkillLive(id, kind)
  local info = C_SkillInfo
  if not (id and info) then return false, nil end
  local found
  local secretSeen = false
  local queriedByID = false
  if info.GetSkillLineInfoByID then
    local ok, attributes = pcall(info.GetSkillLineInfoByID, id)
    if ok then
      queriedByID = true
      if not Readable(attributes) then
        secretSeen = true
      elseif type(attributes) == "table" then
        found = attributes
      end
    end
  end
  if not found and not secretSeen and not queriedByID and info.GetNumSkillLines and info.GetSkillLineInfo then
    local countOk, count = pcall(info.GetNumSkillLines)
    if countOk then
      if not Readable(count) then
        secretSeen = true
      elseif type(count) == "number" then
        for i = 1, count do
          local lineOk, attributes = pcall(info.GetSkillLineInfo, i)
          if lineOk then
            if not Readable(attributes) then
              secretSeen = true
              break
            elseif type(attributes) == "table" and Plain(attributes.skillID) == id then
              found = attributes
              break
            end
          end
        end
      end
    end
  end
  if secretSeen then return true, nil end
  if not found then return false, nil end
  local rawRank = found.rank
  if not Readable(rawRank) then return true, nil end
  if type(rawRank) ~= "number" or rawRank <= 0 then return false, nil end
  local modifier = Plain(found.modifier)
  local tempPoints = Plain(found.tempPoints)
  local bonus = (type(modifier) == "number" and modifier or 0) + (type(tempPoints) == "number" and tempPoints or 0)
  local name = Plain(found.name)
  local entry = skillCache[kind]
  if type(entry) ~= "table" then entry = {} end
  entry.rank = rawRank
  entry.bonus = bonus
  entry.name = type(name) == "string" and name ~= "" and name or SKILL_NAMES[kind]
  return false, entry
end

-- Your skill: rank, bonus, name. nil when you haven't learned it.
function Gather.Skill(kind)
  local id = SKILL_IDS[kind]
  if not id then return nil end
  local secretSeen, live = ReadSkillLive(id, kind)
  if not secretSeen then
    skillCache[kind] = live
    if not live then return nil end
    return live.rank, live.bonus, live.name
  end
  local cached = skillCache[kind]
  if cached then
    return cached.rank, cached.bonus, cached.name
  end
end

local function RefreshSkillCache()
  for kind in pairs(SKILL_IDS) do
    Gather.Skill(kind)
  end
end

local function RefreshZoneCache()
  local zone = GetRealZoneText and Call(GetRealZoneText) or nil
  if type(zone) == "string" and zone ~= "" then
    cachedZone = zone
    local sub = GetSubZoneText and Call(GetSubZoneText) or nil
    cachedSub = type(sub) == "string" and sub or ""
  end
end

-- How a gathering need looks for a given skill: "red" | "orange" | "yellow" | "green" | "grey".
function Gather.Color(rank, bonus, need)
  if not rank or rank + (bonus or 0) < need then return "red" end
  local base = need <= 1 and 5 or need
  if rank >= base + 100 then return "grey" end
  if rank >= base + 50 then return "green" end
  if rank >= base + 25 then return "yellow" end
  return "orange"
end

-- The skill a corpse of this level needs, nil for an unknown (??) level.
function Gather.CorpseNeed(level)
  if type(level) ~= "number" or level <= 0 then return nil end
  if level < 10 then return 1 end
  if level < 20 then return (level - 10) * 10 end
  return level * 5
end

local function You(rank, bonus)
  if not rank then return "not learned" end
  return bonus and bonus ~= 0 and ("you %d (%+d)"):format(rank, bonus) or ("you %d"):format(rank)
end

-- One tooltip line for a gathering need: a number, or a list (objects of one name with different locks).
function Gather.Line(kind, need, rank, bonus, name)
  if rank == nil then rank, bonus, name = Gather.Skill(kind) end
  name = name or SKILL_NAMES[kind]
  local low, high = need, need
  if type(need) == "table" then low, high = need[1], need[#need] end
  local color
  if low == high then
    color = Gather.Color(rank, bonus, low)
  else
    local have = rank and rank + (bonus or 0)
    color = (not have or have < low) and "red" or have < high and "orange" or Gather.Color(rank, bonus, high)
  end
  local needText = low == high and tostring(low) or ("%d-%d"):format(low, high)
  local text = ("%s %s · %s"):format(name, needText, You(rank, bonus))
  if low ~= high then text = text .. " (depends on the lock)" end
  return text, color
end

local function ZoneFishingNeed(data, zone, sub)
  if type(zone) == "string" and zone ~= "" then
    local need = type(sub) == "string" and sub ~= "" and data.fishSubzones[zone .. "\t" .. sub] or nil
    if need ~= nil then return need end
    need = data.fishZones[zone]
    if need ~= nil then return need end
  end
  if C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo then
    local mapID = Call(C_Map.GetBestMapForUnit, "player")
    local hops = 0
    while type(mapID) == "number" and mapID > 0 and hops < 4 do
      hops = hops + 1
      local info = Call(C_Map.GetMapInfo, mapID)
      if type(info) ~= "table" then break end
      local mapName = Plain(info.name)
      if type(mapName) == "string" and mapName ~= "" then
        local need = data.fishZones[mapName]
        if need ~= nil then return need end
      end
      local parentID = Plain(info.parentMapID)
      if type(parentID) ~= "number" or parentID <= 0 or parentID == mapID then break end
      mapID = parentID
    end
  end
end

-- The fishing line for the zone you're in, nil when the zone's skill isn't known.
function Gather.FishingLine(rank, bonus, name)
  local data = Helper.GatherData
  local liveZone = GetRealZoneText and Call(GetRealZoneText) or nil
  local liveSub = GetSubZoneText and Call(GetSubZoneText) or nil
  local zone, sub
  if type(liveZone) == "string" then
    zone = liveZone
    sub = type(liveSub) == "string" and liveSub or ""
    if zone ~= "" then
      cachedZone, cachedSub = zone, sub
    end
  else
    zone, sub = cachedZone, cachedSub
  end
  local need = ZoneFishingNeed(data, zone, sub)
  if need == nil then return nil end
  if rank == nil then rank, bonus, name = Gather.Skill("fish") end
  name = name or SKILL_NAMES.fish
  local have = rank and rank + (bonus or 0)
  local sure = need + 95
  local sureTarget = math.max(sure, 1)
  local color = (not have or have < need) and "red" or have < sure and "yellow" or "green"
  if color == "yellow" and not (settings and settings.showAll == true) then
    return ("Sure catch at %d · %s"):format(sureTarget, You(rank, bonus)), color
  end
  local needText = need <= 1 and ("any %s"):format(name) or ("%s %d"):format(name, need)
  return ("%s here · %s · sure catch at %d"):format(needText, You(rank, bonus), sureTarget), color
end

local function Add(tooltip, text, color)
  if not text or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
  local rgb = COLORS[color] or COLORS.grey
  tooltip:AddLine(text, rgb[1], rgb[2], rgb[3])
end

-- A game object's entry ID from its GUID (GameObject-0-server-instance-zone-ID-spawn), when the tooltip has one.
local function ObjectID(guid)
  guid = Plain(guid)
  if type(guid) ~= "string" then return nil end
  local id = select(6, strsplit("-", guid))
  return guid:match("^GameObject") and tonumber(id) or nil
end

local function KindAllowed(settingKey, skillKind)
  if not settings then return false end
  if settings.mode == "auto" then
    local rank, bonus, name = Gather.Skill(skillKind)
    return rank ~= nil, rank, bonus, name
  end
  return settings[settingKey] == true
end

local function FilterLine(text, color, isFishing)
  if not text then return nil end
  if not (settings and settings.showAll == true) then
    if isFishing then
      if color ~= "red" and color ~= "yellow" then return nil end
    elseif color ~= "red" then
      return nil
    end
  end
  return text, color
end

-- The line a world object's tooltip gets, by its name (and ID, for chests).
function Gather.ObjectLine(name, guid)
  local data = Helper.GatherData
  if type(name) ~= "string" or not data then return nil end
  if data.herbs[name] then
    local ok, rank, bonus, sname = KindAllowed("herbs", "herb")
    if ok then return FilterLine(Gather.Line("herb", data.herbs[name], rank, bonus, sname)) end
    return nil
  end
  if data.mine[name] then
    local ok, rank, bonus, sname = KindAllowed("ore", "mine")
    if ok then return FilterLine(Gather.Line("mine", data.mine[name], rank, bonus, sname)) end
    return nil
  end
  local id = ObjectID(guid)
  local lockNeed = (id and data.lockIDs[id]) or data.lock[name]
  if lockNeed then
    local ok, rank, bonus, sname = KindAllowed("chests", "lock")
    if ok then return FilterLine(Gather.Line("lock", lockNeed, rank, bonus, sname)) end
    return nil
  end
  if data.pools[name] then
    local ok, rank, bonus, sname = KindAllowed("fishing", "fish")
    if ok then
      local text, color = Gather.FishingLine(rank, bonus, sname)
      return FilterLine(text, color, true)
    end
    return nil
  end
end

local function ResolveCorpseNeed(lines, level, extra)
  local resolvedLevel = (type(level) == "number" and level > 0) and level or TooltipLevel(lines)
  local hasBossTag, hasSkullText, titleName = InspectCorpseLines(lines)
  local isSkull = (level == -1) or hasSkullText or (type(extra) == "table" and extra.isSkull == true)
  local playerLevel = type(extra) == "table" and type(extra.playerLevel) == "number" and extra.playerLevel or nil
  local maxCap = type(extra) == "table" and type(extra.maxPlayerLevel) == "number" and extra.maxPlayerLevel > 0
    and extra.maxPlayerLevel or 60
  local isBoss = (type(extra) == "table" and extra.isBoss == true)
    or hasBossTag
    or (titleName ~= nil and BOSS_LEVEL_BY_NAME[titleName] ~= nil)
    or (isSkull and playerLevel ~= nil and playerLevel >= maxCap)
  if not resolvedLevel and isBoss then
    resolvedLevel = (titleName and BOSS_LEVEL_BY_NAME[titleName])
      or ((playerLevel and playerLevel > maxCap) and (playerLevel + 3) or (maxCap + 3))
  end
  return Gather.CorpseNeed(resolvedLevel), isSkull, playerLevel
end

local function FormatCorpseResult(kind, lines, level, extra, isRedHint, rank, bonus, name)
  local need, isSkull, playerLevel = ResolveCorpseNeed(lines, level, extra)
  if need then
    return FilterLine(Gather.Line(kind, need, rank, bonus, name))
  end
  if isSkull and playerLevel and playerLevel > 0 then
    local minNeed = Gather.CorpseNeed(playerLevel + 10)
    if minNeed then
      if rank == nil then rank, bonus, name = Gather.Skill(kind) end
      local sname = name or SKILL_NAMES[kind]
      local isRed = isRedHint or not rank or (rank + (bonus or 0) < minNeed)
      local color = isRed and "red" or Gather.Color(rank, bonus, minNeed)
      return FilterLine(("%s %d+ · %s"):format(sname, minNeed, You(rank, bonus)), color)
    end
  end
  if rank == nil then rank, bonus, name = Gather.Skill(kind) end
  local unkColor = isRedHint and "red" or "grey"
  return FilterLine(("%s: level unknown · %s"):format(name or SKILL_NAMES[kind], You(rank, bonus)), unkColor)
end

local SECRET_CORPSE_KINDS = { "skin", "mine", "herb", "eng" }

local function FormatSecretCorpseLine(lines, level, extra, observedBand)
  local learned = {}
  for _, kind in ipairs(SECRET_CORPSE_KINDS) do
    local rank, bonus, name = Gather.Skill(kind)
    if rank then
      learned[#learned + 1] = { kind = kind, rank = rank, bonus = bonus, name = name or SKILL_NAMES[kind] }
    end
  end
  if #learned == 0 then return nil end
  local need, isSkull, playerLevel = ResolveCorpseNeed(lines, level, extra)
  local matched = learned
  if #learned > 1 and need then
    local byBand = {}
    for _, entry in ipairs(learned) do
      if Gather.Color(entry.rank, entry.bonus, need) == observedBand then
        byBand[#byBand + 1] = entry
      end
    end
    if #byBand > 0 then matched = byBand end
  end
  if #matched == 1 then
    local entry = matched[1]
    return FormatCorpseResult(entry.kind, lines, level, extra, observedBand == "red", entry.rank, entry.bonus, entry.name)
  end
  local parts = {}
  for _, entry in ipairs(matched) do
    local val = entry.bonus and entry.bonus ~= 0 and ("%d (%+d)"):format(entry.rank, entry.bonus) or tostring(entry.rank)
    parts[#parts + 1] = entry.name .. " " .. val
  end
  local skillSummary = table.concat(parts, " / ")
  if need then
    return FilterLine(("Gather %d · %s"):format(need, skillSummary), observedBand)
  end
  if isSkull and playerLevel and playerLevel > 0 then
    local minNeed = Gather.CorpseNeed(playerLevel + 10)
    if minNeed then
      return FilterLine(("Gather %d+ · %s"):format(minNeed, skillSummary), observedBand)
    end
  end
  return FilterLine(("Gather: level unknown · %s"):format(skillSummary), observedBand)
end

-- The line a corpse's tooltip gets: the game says "Skinnable" (or "Requires Herbalism", ...), not how much.
function Gather.CorpseLine(lines, level, extra)
  if not settings or type(lines) ~= "table" then return nil end
  local auto = settings.mode == "auto"
  if not auto and not settings.corpses then return nil end
  for _, line in ipairs(lines) do
    local rawText = Text(line)
    local cleanText = rawText and CleanText(rawText) or nil
    if cleanText and cleanText ~= "" then
      for _, pair in ipairs(CORPSE_LINES) do
        if MatchesCorpsePair(cleanText, pair) then
          local rank, bonus, name
          if auto then
            rank, bonus, name = Gather.Skill(pair[2])
            if not rank then return nil end
          end
          return FormatCorpseResult(pair[2], lines, level, extra, IsRedLine(line, rawText), rank, bonus, name)
        end
      end
    end
  end
  if type(extra) == "table" and extra.isDeadNpc == true then
    local observedBand = DetectSecretCorpseGather(lines, extra.tooltip)
    if observedBand then
      return FormatSecretCorpseLine(lines, level, extra, observedBand)
    end
    if IsSkinnableCreatureFallback(lines, extra) then
      return FormatCorpseResult("skin", lines, level, extra, true, nil, nil, nil)
    end
  end
end

-- Status lines for the home page and the Status card.
function Gather.Status()
  local known = {}
  for _, kind in ipairs(STATUS_ORDER) do
    local rank, bonus, name = Gather.Skill(kind)
    if rank then known[#known + 1] = ("%s %d%s"):format(name, rank, bonus ~= 0 and (" (%+d)"):format(bonus) or "") end
  end
  local skillLine = #known > 0 and ("Your skills: " .. table.concat(known, " · ")) or "No gathering skill learned yet"
  local showAll = settings and settings.showAll == true
  if settings and settings.mode == "auto" then
    return { skillLine, showAll and "Tooltips: auto (trained skills only)" or "Tooltips: auto (trained skills, red only)" }
  end
  local shown = {}
  for _, pair in ipairs({ { "herbs", "herbs" }, { "ore", "ore" }, { "corpses", "corpses" }, { "chests", "chests" }, { "fishing", "fishing" } }) do
    if settings and settings[pair[1]] then shown[#shown + 1] = pair[2] end
  end
  if #shown == 0 then
    return { skillLine, "Every kind is switched off" }
  end
  return { skillLine, "Tooltips: " .. table.concat(shown, ", ") .. (showAll and "" or " (red only)") }
end

function Gather.StatusChips()
  local isAuto = settings and settings.mode == "auto"
  local showAll = settings and settings.showAll == true
  local chips = {
    {
      label = "Mode",
      value = isAuto and "Auto (trained)" or "Custom",
      tone = isAuto and "accent" or nil,
    },
    {
      label = "Showing",
      value = showAll and "All levels" or "Red only",
      tone = showAll and nil or "accent",
    },
  }
  local knownCount = 0
  for _, kind in ipairs(STATUS_ORDER) do
    local rank, bonus, name = Gather.Skill(kind)
    if rank then
      knownCount = knownCount + 1
      chips[#chips + 1] = {
        label = name,
        value = bonus ~= 0 and ("%d (%+d)"):format(rank, bonus) or tostring(rank),
        tone = "accent",
      }
    end
  end
  if knownCount == 0 then
    chips[#chips + 1] = { label = "Gathering skills", value = "None learned yet", tone = "dim" }
  end
  return chips
end

local WORDS = { herbs = "Herbs", ore = "Ore", corpses = "Corpses", chests = "Locked chests", fishing = "Fishing pools" }

local function TooltipPrefix(tooltip)
  local prefix = tooltip and tooltip.GetName and Call(tooltip.GetName, tooltip)
  if type(prefix) == "string" and prefix ~= "" then return prefix end
  if tooltip == GameTooltip then return "GameTooltip" end
end

local function TooltipLineCount(tooltip)
  local n = tooltip and tooltip.NumLines and Call(tooltip.NumLines, tooltip)
  return type(n) == "number" and n > 0 and math.min(n, 40) or 6
end

local function TooltipLeftRegion(tooltip, prefix, index)
  if type(index) ~= "number" or index <= 0 then return nil end
  local region = prefix and _G and _G[prefix .. "TextLeft" .. index] or nil
  if not region and tooltip and type(tooltip.GetLeftLine) == "function" then
    region = Call(tooltip.GetLeftLine, tooltip, index)
  end
  return region
end

ReadTooltipLineColor = function(tooltip, index)
  local region = TooltipLeftRegion(tooltip, TooltipPrefix(tooltip), index)
  if region and region.GetTextColor then
    local ok, cr, cg, cb = pcall(region.GetTextColor, region)
    if ok then
      local r, g, b = Plain(cr), Plain(cg), Plain(cb)
      if type(r) == "number" and type(g) == "number" and type(b) == "number" then
        return r, g, b
      end
    end
  end
end

local function ReadTooltipLines(tooltip)
  local prefix = TooltipPrefix(tooltip)
  if not prefix and not (tooltip and type(tooltip.GetLeftLine) == "function") then return nil end
  local out = {}
  for i = 1, TooltipLineCount(tooltip) do
    local region = TooltipLeftRegion(tooltip, prefix, i)
    if region and region.GetText then
      local text = Call(region.GetText, region)
      if type(text) == "string" and text ~= "" then
        local r, g, b
        if region.GetTextColor then
          local ok, cr, cg, cb = pcall(region.GetTextColor, region)
          if ok then r, g, b = Plain(cr), Plain(cg), Plain(cb) end
        end
        out[#out + 1] = {
          leftText = text,
          leftColor = (type(r) == "number" and type(g) == "number" and type(b) == "number")
            and { r = r, g = g, b = b } or nil,
        }
      end
    end
  end
  return #out > 0 and out or nil
end

local function HasLine(tooltip, wanted)
  local prefix = TooltipPrefix(tooltip)
  if type(wanted) ~= "string" then return false end
  if not prefix and not (tooltip and type(tooltip.GetLeftLine) == "function") then return false end
  for i = 1, TooltipLineCount(tooltip) do
    local region = TooltipLeftRegion(tooltip, prefix, i)
    if region and region.GetText and Call(region.GetText, region) == wanted then
      return true
    end
  end
  return false
end

Helper.Feature(function()
  settings = Helper.db.gather
  RefreshSkillCache()
  RefreshZoneCache()
  Helper.On("PLAYER_ENTERING_WORLD", function()
    RefreshSkillCache()
    RefreshZoneCache()
  end)
  for _, event in ipairs({ "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL" }) do
    Helper.On(event, RefreshSkillCache)
  end
  if Helper.OnUnit then
    Helper.OnUnit("UNIT_INVENTORY_CHANGED", { "player" }, RefreshSkillCache)
  end
  for _, event in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA" }) do
    Helper.On(event, RefreshZoneCache)
  end

  local function ProcessCorpse(tooltip, data)
    if tooltip ~= GameTooltip or not settings or not settings.enabled
      or (settings.mode ~= "auto" and not settings.corpses) then
      return false
    end
    if tooltip.IsForbidden and tooltip:IsForbidden() then return false end
    local dataOk = Readable(data) and type(data) == "table"
    local dataLines = dataOk and Plain(data.lines) or nil
    local domLines
    local lines = dataLines
    local secretUnitLines = HasSecretUnitName(lines)
    local hasReadableSkillLine = type(lines) == "table" and HasCorpseSkillLine(lines) or false
    if type(lines) ~= "table" or not hasReadableSkillLine then
      domLines = ReadTooltipLines(tooltip)
      if type(domLines) == "table" and (type(lines) ~= "table" or HasCorpseSkillLine(domLines)) then
        lines = domLines
        secretUnitLines = HasSecretUnitName(lines)
        hasReadableSkillLine = HasCorpseSkillLine(lines)
      end
    end
    if type(lines) ~= "table" then return false end
    local customNonSkinner = settings.mode == "custom" and settings.corpses == true and Gather.Skill("skin") == nil
    if not hasReadableSkillLine and not secretUnitLines and not customNonSkinner then
      return false
    end

    local guid = dataOk and Plain(data.guid) or nil
    local unit = type(guid) == "string" and UnitTokenFromGUID and Call(UnitTokenFromGUID, guid) or nil
    local provenUnit = unit ~= nil
    if not unit and tooltip.GetUnit then
      local _, tipUnit = Call(tooltip.GetUnit, tooltip)
      if type(tipUnit) == "string" and tipUnit ~= "" and (not UnitExists or Call(UnitExists, tipUnit) ~= false) then
        local candGuid = UnitGUID and Call(UnitGUID, tipUnit)
        if not (type(guid) == "string" and type(candGuid) == "string" and guid ~= candGuid) then
          unit = tipUnit
          provenUnit = true
        end
      end
    end
    if not unit and UnitExists and Call(UnitExists, "mouseover") then
      local candGuid = UnitGUID and Call(UnitGUID, "mouseover")
      if type(guid) == "string" and type(candGuid) == "string" then
        if guid == candGuid then
          unit = "mouseover"
          provenUnit = true
        end
      else
        local tipName = lines[1] and CleanCorpseTitle(Text(lines[1])) or nil
        local moName = UnitName and Call(UnitName, "mouseover")
        if not (type(tipName) == "string" and tipName ~= "" and type(moName) == "string" and moName ~= ""
          and tipName ~= moName) then
          unit = "mouseover"
        end
      end
    end
    local rawDead = unit and UnitIsDead and Call(UnitIsDead, unit)
    local isCorpseUnit = unit and UnitIsCorpse and Call(UnitIsCorpse, unit)
    if rawDead == false and isCorpseUnit ~= true then
      if provenUnit then return false end
      unit = nil
    end

    local isDeadNpc = unit ~= nil and (rawDead == true or isCorpseUnit == true)
      and not (UnitIsPlayer and Call(UnitIsPlayer, unit) == true)
      and not (UnitPlayerControlled and Call(UnitPlayerControlled, unit) == true)
      and not (UnitReaction and (tonumber(Call(UnitReaction, "player", unit)) or 0) >= 5)

    local rawLevel = unit and UnitLevel and Call(UnitLevel, unit)
    if (type(rawLevel) ~= "number" or rawLevel <= 0) and unit and UnitEffectiveLevel then
      local eff = Call(UnitEffectiveLevel, unit)
      if type(eff) == "number" and eff > 0 then rawLevel = eff end
    end
    local level = (type(rawLevel) == "number" and rawLevel > 0) and rawLevel or TooltipLevel(lines)
    if not level and not secretUnitLines then
      if domLines == nil then domLines = ReadTooltipLines(tooltip) end
      if type(domLines) == "table" and domLines ~= lines then
        level = TooltipLevel(domLines)
      end
    end
    if not level and type(rawLevel) == "number" then level = rawLevel end

    -- If data.lines lacked leftColor on the corpse skill line, backfill from rendered FontStrings.
    if hasReadableSkillLine and lines == dataLines and (not level or level <= 0) then
      if domLines == nil then domLines = ReadTooltipLines(tooltip) end
      if type(domLines) == "table" and HasCorpseSkillLine(domLines) then
        lines = domLines
      end
    end

    local classif = unit and UnitClassification and Call(UnitClassification, unit)
    local isBoss = (classif == "worldboss")
      or (unit ~= nil and UnitIsBossMob ~= nil and Call(UnitIsBossMob, unit) == true)
    local playerLevel = UnitLevel and Call(UnitLevel, "player")
    local maxPlayerLevel = GetMaxPlayerLevel and Call(GetMaxPlayerLevel)
    local creatureType = unit and UnitCreatureType and Call(UnitCreatureType, unit)
    local unitName = unit and UnitName and Call(UnitName, unit)
    local text, color = Gather.CorpseLine(lines, level, {
      isBoss = isBoss,
      isSkull = rawLevel == -1,
      playerLevel = playerLevel,
      maxPlayerLevel = maxPlayerLevel,
      isDeadNpc = isDeadNpc,
      creatureType = creatureType,
      unitName = unitName,
      tooltip = tooltip,
    })
    if text and not HasLine(tooltip, text) then
      Add(tooltip, text, color)
      return true
    end
    return false
  end

  local function ProcessWorldObject(tooltip, data)
    if tooltip ~= GameTooltip or not settings or not settings.enabled then return end
    if tooltip.IsForbidden and tooltip:IsForbidden() then return end
    local dataOk = Readable(data) and type(data) == "table"
    local lines = dataOk and Plain(data.lines) or nil
    local guid = dataOk and Plain(data.guid) or nil
    local name = type(lines) == "table" and Text(lines[1]) or nil
    if not name and _G and _G.GameTooltipTextLeft1 and _G.GameTooltipTextLeft1.GetText then
      name = Call(_G.GameTooltipTextLeft1.GetText, _G.GameTooltipTextLeft1)
    end
    if type(name) == "string" and name ~= "" then
      local text, color = Gather.ObjectLine(name, guid)
      if not text then
        local cleanName = CleanText(name)
        if cleanName and cleanName ~= name and cleanName ~= "" then
          text, color = Gather.ObjectLine(cleanName, guid)
        end
      end
      if text then
        if not HasLine(tooltip, text) then
          Add(tooltip, text, color)
        end
        return
      end
    end
    ProcessCorpse(tooltip, data)
  end

  local hasAllTypesHook = false
  if Helper.GatherData and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
    local types = Enum.TooltipDataType
    -- On Forever 1.60.1.71139 (16001):
    --   - Combat marks hovered 3D world-object tooltip text (lines[1].leftText) as a secret string
    --     (issecretvalue == true, canaccessvalue == false), so Readable/Plain returns nil until combat ends.
    --   - Minimap mouseover tooltips (Enum.TooltipDataType.MinimapMouseover = 21, C_TooltipInfo.GetMinimapMouseover)
    --     mark lines[i].leftText, lines[i].leftColor and GameTooltipTextLeft1:GetText() as secret even out of
    --     combat and expose no object ID or GUID (only type, dataInstanceID, lines[i].type = 0), so addons
    --     cannot identify hovered minimap nodes on this build.
    if types.Object ~= nil then
      TooltipDataProcessor.AddTooltipPostCall(types.Object, ProcessWorldObject)
    end
    if types.Unit ~= nil then
      TooltipDataProcessor.AddTooltipPostCall(types.Unit, ProcessCorpse)
    end
    if types.Corpse ~= nil then
      TooltipDataProcessor.AddTooltipPostCall(types.Corpse, ProcessCorpse)
    end
    if TooltipDataProcessor.AllTypes ~= nil then
      hasAllTypesHook = true
      local nonWorld = {}
      for _, key in ipairs({
        "Item", "Spell", "Unit", "Corpse", "Currency", "BattlePet", "UnitAura", "AzeriteEssence",
        "CompanionPet", "Mount", "PetAction", "Achievement", "EnhancedConduit",
        "EquipmentSet", "InstanceLock", "PvPBrawl", "RecipeRankInfo", "Totem", "Toy",
        "CorruptionCleanser", "MinimapMouseover", "Flyout", "Quest", "QuestPartyProgress",
        "Macro", "Debug", "Outfit",
      }) do
        if types[key] ~= nil then nonWorld[types[key]] = true end
      end
      TooltipDataProcessor.AddTooltipPostCall(TooltipDataProcessor.AllTypes, function(tooltip, data)
        if tooltip ~= GameTooltip or not settings or not settings.enabled then return end
        if tooltip.IsForbidden and tooltip:IsForbidden() then return end
        if data ~= nil and not Readable(data) then return end
        local dataOk = type(data) == "table"
        if dataOk and not Readable(data.type) then return end
        local dtype = dataOk and Plain(data.type) or nil
        if dtype ~= nil and (nonWorld[dtype] or dtype == types.Object) then return end
        if tooltip.GetItem and Call(tooltip.GetItem, tooltip) ~= nil then return end
        if tooltip.GetSpell and Call(tooltip.GetSpell, tooltip) ~= nil then return end
        if tooltip.GetUnit and Call(tooltip.GetUnit, tooltip) ~= nil then return end
        ProcessWorldObject(tooltip, data)
      end)
    end
  end

  if not hasAllTypesHook and Helper.GatherData and GameTooltip and GameTooltip.HookScript then
    local inShow = false
    GameTooltip:HookScript("OnShow", function(tooltip)
      if inShow or tooltip ~= GameTooltip or not settings or not settings.enabled then return end
      if tooltip.IsForbidden and tooltip:IsForbidden() then return end
      if tooltip.GetItem and Call(tooltip.GetItem, tooltip) ~= nil then return end
      if tooltip.GetSpell and Call(tooltip.GetSpell, tooltip) ~= nil then return end
      local left1 = _G and _G.GameTooltipTextLeft1
      local name = left1 and left1.GetText and Call(left1.GetText, left1) or nil
      if type(name) == "string" and name ~= "" and not (tooltip.GetUnit and Call(tooltip.GetUnit, tooltip) ~= nil) then
        local text, color = Gather.ObjectLine(name, nil)
        if text and not HasLine(tooltip, text) then
          inShow = true
          Add(tooltip, text, color)
          if tooltip.Show then pcall(tooltip.Show, tooltip) end
          inShow = false
          return
        end
      end
      inShow = true
      if ProcessCorpse(tooltip, nil) and tooltip.Show then pcall(tooltip.Show, tooltip) end
      inShow = false
    end)
  end

  Helper.commands.gather = function(rest)
    local word, arg = rest:match("^(%S*)%s*(.-)$")
    if word == "auto" or word == "custom" then
      settings.mode = word
      Helper.Print(word == "auto"
        and "Gather tooltips: Auto (trained skills only)."
        or "Gather tooltips: Custom selection (using the individual switches).")
    elseif word == "mode" and (arg == "auto" or arg == "custom") then
      settings.mode = arg
      Helper.Print(arg == "auto"
        and "Gather tooltips: Auto (trained skills only)."
        or "Gather tooltips: Custom selection (using the individual switches).")
    elseif word == "all" and (arg == "on" or arg == "off" or arg == "") then
      if arg == "" then settings.showAll = settings.showAll ~= true
      else settings.showAll = arg == "on" end
      Helper.Print(settings.showAll
        and "Gather tooltips: showing all skill levels (red, orange, yellow, green, gray)."
        or "Gather tooltips: Red only (plus sure-catch target on fishable pools).")
    elseif word == "red" and (arg == "on" or arg == "off" or arg == "") then
      if arg == "" then settings.showAll = settings.showAll ~= true
      else settings.showAll = arg == "off" end
      Helper.Print(settings.showAll
        and "Gather tooltips: showing all skill levels (red, orange, yellow, green, gray)."
        or "Gather tooltips: Red only (plus sure-catch target on fishable pools).")
    elseif WORDS[word] and (arg == "on" or arg == "off") then
      settings[word] = arg == "on"
      local suffix = settings.mode == "auto"
        and " (Auto mode is active — switch to Custom selection to use manual switches.)" or ""
      Helper.Print(("%s: skill on their tooltips %s.%s"):format(WORDS[word], arg, suffix))
    elseif word == "probe" then
      local function DescribeVal(val)
        if IsSecret(val) then return "<secret>" end
        if val == nil then return "nil" end
        if type(val) == "string" then return ('"%s"'):format(val) end
        return tostring(val)
      end
      local function DescribeCall(fn, ...)
        if type(fn) ~= "function" then return "n/a" end
        local ok, v = pcall(fn, ...)
        if not ok then return "<err>" end
        return DescribeVal(v)
      end
      local function DescribeRGB(r, g, b, rawObj)
        if rawObj ~= nil and IsSecret(rawObj) then return "<secret>" end
        if IsSecret(r) or IsSecret(g) or IsSecret(b) then return "<secret>" end
        if type(r) == "number" and type(g) == "number" and type(b) == "number" then
          return ("%.2f,%.2f,%.2f"):format(r, g, b)
        end
        return "nil"
      end
      Helper.Print(("Gather probe mouseover: exists=%s dead=%s corpse=%s lvl=%s eff=%s class=%s boss=%s name=%s type=%s"):format(
        DescribeCall(UnitExists, "mouseover"),
        DescribeCall(UnitIsDead, "mouseover"),
        DescribeCall(UnitIsCorpse, "mouseover"),
        DescribeCall(UnitLevel, "mouseover"),
        DescribeCall(UnitEffectiveLevel, "mouseover"),
        DescribeCall(UnitClassification, "mouseover"),
        DescribeCall(UnitIsBossMob, "mouseover"),
        DescribeCall(UnitName, "mouseover"),
        DescribeCall(UnitCreatureType, "mouseover")))
      local rawData
      if C_TooltipInfo and type(C_TooltipInfo.GetWorldCursor) == "function" then
        local ok, d = pcall(C_TooltipInfo.GetWorldCursor)
        if ok and d ~= nil then rawData = d end
      end
      if rawData == nil and GameTooltip and type(GameTooltip.GetPrimaryTooltipData) == "function" then
        local ok, d = pcall(GameTooltip.GetPrimaryTooltipData, GameTooltip)
        if ok and d ~= nil then rawData = d end
      end
      if rawData == nil then
        Helper.Print("Gather probe tooltip: no world-cursor or primary tooltip data (hover a corpse first).")
      elseif not Readable(rawData) or type(rawData) ~= "table" then
        Helper.Print("Gather probe tooltip: data=" .. DescribeVal(rawData))
      else
        local dlines = Plain(rawData.lines)
        local n = type(dlines) == "table" and #dlines or 0
        Helper.Print(("Gather probe tooltip: type=%s lines=%d"):format(DescribeVal(rawData.type), n))
        if type(dlines) == "table" then
          local prefix = TooltipPrefix(GameTooltip)
          for i, line in ipairs(dlines) do
            if not Readable(line) or type(line) ~= "table" then
              Helper.Print(("  [%d] %s"):format(i, DescribeVal(line)))
            else
              local lcol = line.leftColor
              local lrgb = "nil"
              if lcol ~= nil then
                if IsSecret(lcol) then
                  lrgb = "<secret>"
                elseif type(lcol) == "table" then
                  if type(lcol.GetRGB) == "function" then
                    local cok, cr, cg, cb = pcall(lcol.GetRGB, lcol)
                    lrgb = cok and DescribeRGB(cr, cg, cb) or "<err>"
                  else
                    lrgb = DescribeRGB(lcol.r, lcol.g, lcol.b)
                  end
                end
              end
              local idx = Plain(line.lineIndex)
              local fsIdx = type(idx) == "number" and idx > 0 and idx or i
              local region = TooltipLeftRegion(GameTooltip, prefix, fsIdx)
              local frgb = "nil"
              if region and region.GetTextColor then
                local fok, fr, fg, fb = pcall(region.GetTextColor, region)
                frgb = fok and DescribeRGB(fr, fg, fb) or "<err>"
              end
              Helper.Print(("  [%d] type=%s idx=%s text=%s leftColor=%s fsColor=%s"):format(
                i, DescribeVal(line.type), DescribeVal(line.lineIndex), DescribeVal(line.leftText), lrgb, frgb))
            end
          end
        end
      end
    elseif word == "on" or word == "off" or word == "" then
      Helper.Toggle(settings, word, "Gathering skill on tooltips")
    else
      Helper.Print("/rtw gather [on | off | auto | custom | all [on | off] | red [on | off] | herbs on | off | ore on | off | corpses on | off | chests on | off | fishing on | off | probe]")
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw gather [on | off] - the skill herbs, ore, chests, fishing pools and corpses need, on their tooltips"
end)
