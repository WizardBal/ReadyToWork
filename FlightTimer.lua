-- Shows how long a flight path takes, counting down while you fly.
--
-- The game does not provide durations. ReadyToWork remembers completed flights
-- and uses them for later trips. Untimed routes use DungeonJournal, InFlight,
-- or distance-based estimates when available. Otherwise the timer counts up.

local _, Helper = ...

local Flight = {}
Helper.Flight = Flight

local TAKEOFF_WAIT = 20   -- seconds for a picked flight to leave the ground
local GOSSIP_TAKEOFF_WAIT = 5
local MIN_FLIGHT = 5      -- anything shorter is not a flight worth keeping
local MIN_PACE_FLIGHTS = 2
local FREQUENT_FLIER_NODE = 110300

local KNOWN_GOSSIP_FLIGHTS = {
  {
    faction = "Alliance",
    from = "Nighthaven",
    to = "Rut'theran Village",
    npcIDs = { [11767] = true, [11800] = true },
    npcName = "silvafilnaveth",
    textMatch = "ruttheran",
    zones = { nighthaven = true, moonglade = true },
  },
  {
    faction = "Horde",
    from = "Nighthaven",
    to = "Thunder Bluff",
    npcIDs = { [11798] = true },
    npcName = "bunthenplainswind",
    textMatch = "thunderbluff",
    zones = { nighthaven = true, moonglade = true },
  },
}

local settings
local display, watcher, previewTimer
local pending   -- picked on the flight map, not in the air yet
local flight    -- in the air
local joinedMidway   -- a flight already under way at login or /reload: its take-off time is unknown
local taxiMap, gossipState, gossipPending
local lastTickKey

-- A value addons may read; some values are hidden from them in places.
local function Plain(value)
  if type(issecretvalue) == "function" and issecretvalue(value) then
    return nil
  end
  return value
end

local function Call(func, ...)
  if type(func) ~= "function" then
    return nil
  end
  local ok, a, b = pcall(func, ...)
  if not ok then
    return nil
  end
  return Plain(a), Plain(b)
end

local function OnTaxi()
  local flying = Call(UnitOnTaxi, "player")
  if flying ~= nil then
    return flying == true or flying == 1
  end
end

local function NodeName(index)
  local name = Call(TaxiNodeName, index)
  return type(name) == "string" and name ~= "" and name or nil
end

local indexedNodes
local shortByID, fullByID, shortByExact, shortByLower = {}, {}, {}, {}

local function EnsureNodeIndex()
  local nodes = Helper.FlightTimes and Helper.FlightTimes.nodes
  if nodes == indexedNodes then
    return
  end
  indexedNodes = nodes
  shortByID, fullByID, shortByExact, shortByLower = {}, {}, {}, {}
  if type(nodes) ~= "table" then
    return
  end
  for id, entry in pairs(nodes) do
    if type(entry) == "table" then
      local full, short = entry[1], entry[2]
      if type(short) == "string" and short ~= "" then
        if type(id) == "number" then
          shortByID[id] = short
          if type(full) == "string" and full ~= "" then
            fullByID[id] = full
          end
        end
        if type(full) == "string" and full ~= "" then
          shortByExact[full] = short
          shortByLower[full:lower()] = short
        end
      end
    end
  end
end

local function IsEnglishLocale()
  local loc = Call(GetLocale)
  return loc == nil or loc == "enUS" or loc == "enGB"
end

local function TrimCheap(text)
  if text == "" then return "" end
  if text:byte(1) > 32 and text:byte(#text) > 32 then return text end
  return text:match("^%s*(.-)%s*$") or ""
end

local function StripZone(text)
  local comma = text:find(",", 1, true)
  if comma then
    local head = TrimCheap(text:sub(1, comma - 1))
    if head ~= "" then return head end
  end
  local fcomma = text:find("\239\188\140", 1, true)
  if fcomma then
    local head = TrimCheap(text:sub(1, fcomma - 1))
    if head ~= "" then return head end
  end
  return text
end

function Flight.ShortName(name, nodeID)
  name = Plain(name)
  nodeID = Plain(nodeID)
  local hasName = type(name) == "string" and name ~= ""
  if hasName then
    name = TrimCheap(name)
    hasName = name ~= ""
  end
  local id = type(nodeID) == "number" and nodeID or nil
  EnsureNodeIndex()
  if IsEnglishLocale() then
    if id and shortByID[id] then
      return shortByID[id]
    end
    if hasName then
      local exact = shortByExact[name]
      if exact then return exact end
      local lower = shortByLower[name:lower()]
      if lower then return lower end
      return StripZone(name)
    end
    return nil
  end
  if hasName then
    return StripZone(name)
  end
  if id and shortByID[id] then
    return shortByID[id]
  end
  return nil
end

local function FormatEndpoint(raw)
  EnsureNodeIndex()
  if type(raw) == "number" or (type(raw) == "string" and raw:match("^%d+$")) then
    local id = tonumber(raw)
    local short = id and shortByID[id]
    local full = id and fullByID[id]
    if short then
      return short, full or short
    end
    local fallback = "Node " .. tostring(raw)
    return fallback, fallback
  end
  if type(raw) == "string" and raw ~= "" then
    local short = Flight.ShortName(raw) or raw
    return short, raw
  end
  local text = tostring(raw or "")
  return text, text
end

local function FormatRouteKeyBody(body)
  local inner = body:match("^gossip:(.+)$") or body
  local fromRaw, toRaw = inner:match("^(.-)>(.+)$")
  if fromRaw and toRaw then
    local fs, ff = FormatEndpoint(fromRaw)
    local ts, tf = FormatEndpoint(toRaw)
    return fs .. " -> " .. ts, ff .. " -> " .. tf
  end
  return body:gsub(">", " -> "), nil
end

-- The flight map's names for where you are and for the picked destination.
local function RouteEndpoints(slot)
  local from, originSlot
  for index = 1, tonumber(Call(NumTaxiNodes)) or 0 do
    if Call(TaxiNodeGetType, index) == "CURRENT" then
      from, originSlot = NodeName(index), index
      break
    end
  end
  local destination = NodeName(slot)
  if taxiMap then
    local origin, target = taxiMap.current and taxiMap.slots[taxiMap.current], taxiMap.slots[slot]
    if not from and origin then from, originSlot = origin.name, taxiMap.current end
    if not destination and target then destination = target.name end
  end
  return from, destination, originSlot
end

local function TaxiMapID()
  local mapID = FlightMapFrame and Call(FlightMapFrame.GetMapID, FlightMapFrame)
  if type(mapID) ~= "number" or mapID <= 0 then
    mapID = Call(GetTaxiMapID)
  end
  if type(mapID) == "number" and mapID > 0 then
    return mapID
  end
end

local function TaxiNodes(mapID)
  if not (mapID and C_TaxiMap) then
    return
  end
  local nodes = Call(C_TaxiMap.GetAllTaxiNodes, mapID)
  if type(nodes) ~= "table" then
    return
  end
  return nodes
end

local function RouteNodeIDs(from, to, originSlot, destSlot)
  if not originSlot then
    return
  end
  local mapID = TaxiMapID()
  local originID, destID
  for _, node in ipairs(TaxiNodes(mapID) or {}) do
    local index, id = Plain(node.slotIndex), Plain(node.nodeID)
    if type(id) == "number" and id > 0 then
      if index == originSlot then originID = id end
      if index == destSlot then destID = id end
    end
  end
  -- TakeTaxiNode's post-hook can run after the flight map has closed.
  if not (originID and destID) and taxiMap and (not mapID or taxiMap.id == mapID) then
    local origin, destination = taxiMap.slots[originSlot], taxiMap.slots[destSlot]
    if origin and destination and from and to and from == origin.name and to == destination.name then
      return origin.id, destination.id
    end
  end
  return originID, destID
end

local function FlightSpeedFactor()
  local legacy = Constants and Constants.LegacyConsts
  local treeID = legacy and legacy.LEGACY_TREE_ADVENTURE_ID
  if not treeID or not C_Traits then
    return
  end
  local configID = Call(C_Traits.GetConfigIDByTreeID, treeID)
  local node = configID and Call(C_Traits.GetNodeInfo, configID, FREQUENT_FLIER_NODE)
  local rank = node and Plain(node.activeRank)
  if type(rank) == "number" then
    return rank > 0 and 1 / 1.2 or 1
  end
end

local function RouteDetails(from, to, originSlot, destSlot)
  local faction = Call(UnitFactionGroup, "player")
  local originID, destID = RouteNodeIDs(from, to, originSlot, destSlot)
  local key
  if faction and originID and destID then
    key = ("%s:%d>%d"):format(faction, originID, destID)
  elseif faction and from and to then
    key = faction .. ":" .. from .. ">" .. to
  end
  return { key = key, faction = faction, originID = originID, destID = destID, speed = FlightSpeedFactor() }
end

local function ImportedTime(route)
  if not (Helper.FlightTimes and route and route.faction) then
    return
  end
  if route.gossipKey and Helper.FlightTimes.gossip then
    local factionGossip = Helper.FlightTimes.gossip[route.faction]
    local seconds = factionGossip and factionGossip[route.gossipKey]
    if seconds then
      return seconds * (route.speed or 1)
    end
  end
  if not (route.originID and route.destID) then
    return
  end
  for _, source in ipairs({ Helper.FlightTimes.forever, Helper.FlightTimes.classic }) do
    local factionRoutes = source[route.faction]
    local destinations = factionRoutes and factionRoutes[route.originID]
    local seconds = destinations and destinations[route.destID]
    if seconds then
      return seconds * (route.speed or 1)
    end
  end
end

-- The length of the route drawn on the flight map, hop by hop, in map
-- units. nil when the client cannot say.
local function RouteLength(slot)
  local hops = tonumber(Call(GetNumRoutes, slot))
  if not hops or hops < 1 then
    return nil
  end
  local total = 0
  for hop = 1, hops do
    local fromX, fromY = Call(TaxiGetSrcX, slot, hop), Call(TaxiGetSrcY, slot, hop)
    local toX, toY = Call(TaxiGetDestX, slot, hop), Call(TaxiGetDestY, slot, hop)
    if type(fromX) ~= "number" or type(fromY) ~= "number" or type(toX) ~= "number" or type(toY) ~= "number" then
      return nil
    end
    total = total + math.sqrt((toX - fromX) ^ 2 + (toY - fromY) ^ 2)
  end
  return total > 0 and total or nil
end

-- The continent you are on: flight maps of different continents are drawn
-- to different scales, so each keeps its own pace.
local function Continent()
  if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo) then
    return 0
  end
  local mapID = Call(C_Map.GetBestMapForUnit, "player")
  local continentType = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
  for _ = 1, 10 do
    if type(mapID) ~= "number" or mapID == 0 then
      break
    end
    local info = Call(C_Map.GetMapInfo, mapID)
    if type(info) ~= "table" then
      break
    end
    if info.mapType == continentType then
      return mapID
    end
    mapID = info.parentMapID
  end
  return 0
end

local function NormalizeText(text)
  if type(text) ~= "string" then
    return ""
  end
  return text:lower():gsub("[^%a%d]+", "")
end

local function NpcCreatureID()
  local guid = Call(UnitGUID, "npc")
  if type(guid) ~= "string" then
    return nil
  end
  local id = guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
  return id and tonumber(id) or nil
end

local function CurrentOriginName()
  local sub = Call(GetSubZoneText)
  if type(sub) == "string" and sub ~= "" then
    return sub
  end
  local zone = Call(GetRealZoneText)
  if type(zone) == "string" and zone ~= "" then
    return zone
  end
end

local DEST_PATTERNS = {
  "fly to ([^%.%!%?]+)",
  "flight to ([^%.%!%?]+)",
  "take me to ([^%.%!%?]+)",
  "passage to ([^%.%!%?]+)",
  "send me to ([^%.%!%?]+)",
}

local function ExtractDestination(text)
  if type(text) ~= "string" then
    return nil
  end
  local lower = text:lower()
  for _, pattern in ipairs(DEST_PATTERNS) do
    local _, finish, cap = lower:find(pattern)
    if cap then
      local dest = text:sub(finish - #cap + 1, finish):match("^%s*(.-)%s*$")
      if dest and #dest > 0 and #dest <= 48 then
        return dest
      end
    end
  end
end

local function ReadGossipOptions()
  local raw = C_GossipInfo and Call(C_GossipInfo.GetOptions)
  if type(raw) ~= "table" or #raw == 0 then
    local gf = _G.GossipFrame
    raw = gf and Plain(gf.gossipOptions)
  end
  if type(raw) ~= "table" then
    return nil
  end
  local options = {}
  for _, option in ipairs(raw) do
    if type(option) == "table" then
      options[#options + 1] = {
        orderIndex = Plain(option.orderIndex),
        gossipOptionID = Plain(option.gossipOptionID),
        name = Plain(option.name),
      }
    end
  end
  return #options > 0 and options or nil
end

local function CaptureGossip()
  gossipState = {
    npcID = NpcCreatureID(),
    npcName = Call(UnitName, "npc"),
    origin = CurrentOriginName(),
    zone = Call(GetRealZoneText),
    options = ReadGossipOptions(),
  }
  return gossipState
end

local function FindGossipOption(options, selector, byID)
  if type(options) ~= "table" or selector == nil then
    return nil
  end
  for _, opt in ipairs(options) do
    if byID and opt.gossipOptionID == selector then
      return opt
    elseif not byID and opt.orderIndex == selector then
      return opt
    end
  end
  if not byID and type(selector) == "number" then
    return options[selector]
  end
end

local function MatchKnownGossip(faction, state, option)
  if type(faction) ~= "string" or type(state) ~= "table" then
    return nil
  end
  local npcNorm = NormalizeText(state.npcName)
  local originNorm = NormalizeText(state.origin)
  local zoneNorm = NormalizeText(state.zone)
  local optNorm = option and NormalizeText(option.name) or ""
  for _, entry in ipairs(KNOWN_GOSSIP_FLIGHTS) do
    if entry.faction == faction and (
      (state.npcID and entry.npcIDs[state.npcID])
      or (npcNorm ~= "" and npcNorm == entry.npcName)
      or ((entry.zones[originNorm] or entry.zones[zoneNorm]) and optNorm ~= "" and optNorm:find(entry.textMatch, 1, true))
    ) then
      return entry
    end
  end
end

local function BuildGossipPending(selector, byID)
  local state = gossipState
  local opt = state and FindGossipOption(state.options, selector, byID)
  if not state or not opt then
    local fresh = CaptureGossip()
    local freshOpt = fresh and FindGossipOption(fresh.options, selector, byID)
    if not state or freshOpt then
      state, opt = fresh, freshOpt
    end
  end
  local faction = Call(UnitFactionGroup, "player")
  local known = MatchKnownGossip(faction, state, opt)
  local speed = FlightSpeedFactor()
  if known then
    local gossipKey = known.from .. ">" .. known.to
    return {
      from = known.from,
      to = known.to,
      at = GetTime(),
      continent = Continent(),
      gossip = true,
      direct = true,
      route = {
        key = faction .. ":gossip:" .. gossipKey,
        faction = faction,
        gossipKey = gossipKey,
        speed = speed,
      },
    }
  end
  local from = state and (state.origin or state.zone)
  local to = ExtractDestination(opt and opt.name)
  local optID = opt and (opt.gossipOptionID or opt.orderIndex) or selector
  local routeKey
  if faction and state and state.npcID and optID ~= nil then
    routeKey = ("%s:gossip:%d:%s"):format(faction, state.npcID, tostring(optID))
  elseif faction and from and to then
    routeKey = faction .. ":gossip:" .. from .. ">" .. to
  elseif faction and from and optID ~= nil then
    routeKey = ("%s:gossip:%s:%s"):format(faction, from, tostring(optID))
  end
  if not routeKey and not (from and to) then
    return nil
  end
  return {
    from = from,
    to = to,
    at = GetTime(),
    continent = Continent(),
    gossip = true,
    route = { key = routeKey, faction = faction, speed = speed },
  }
end

local function IsValidPositive(n)
  return type(n) == "number" and n == n and n > 0 and n < math.huge
end

-- Seconds the route is expected to take, and whether that is a timed fact
-- (true) or an estimate (false). nil when nothing is known.
function Flight.Expected(from, to, length, continent, route)
  local speed = (route and IsValidPositive(route.speed)) and route.speed or 1
  local baseline = route and route.key and settings.baseTimes[route.key]
  if IsValidPositive(baseline) then
    return baseline * speed, true
  end
  if route and route.key then
    local saved = settings.times[route.key]
    if IsValidPositive(saved) then
      return saved, true
    end
  end
  if not from or not to then
    return ImportedTime(route), false
  end
  -- Consult faction-specific bundled times BEFORE legacy un-factioned flat keys so Alliance/Horde
  -- neutral hubs (Booty Bay, Thorium Point, Light's Hope, Gadgetzan, Everlook, etc.) never poison each other.
  if route and route.key then
    local imported = ImportedTime(route)
    if IsValidPositive(imported) then
      return imported, false
    end
  end
  local key = from .. ">" .. to
  local known = settings.times[key]
  if IsValidPositive(known) then
    return known, not route
  end
  local journal = type(ForeverDungeonJournalDB) == "table" and ForeverDungeonJournalDB.flightTimes
  local theirs = type(journal) == "table" and journal[key]
  if IsValidPositive(theirs) then
    return theirs, not route
  end
  local imported = ImportedTime(route)
  if IsValidPositive(imported) then
    return imported, false
  end
  local pace = settings.pace[tostring(continent or 0)]
  if IsValidPositive(length) and type(pace) == "table" and (tonumber(pace.flights) or 0) >= MIN_PACE_FLIGHTS
      and IsValidPositive(pace.length) and IsValidPositive(pace.seconds) then
    return (length * pace.seconds / pace.length) * speed, false
  end
  return nil
end

-- Remembers a finished flight.
function Flight.Record(from, to, seconds, length, continent, route)
  local hasRouteKey = route and route.key
  if (not (from and to) and not hasRouteKey) or type(seconds) ~= "number" or seconds ~= seconds
      or not (seconds >= MIN_FLIGHT and seconds < math.huge) then
    return false
  end
  local speed = (route and IsValidPositive(route.speed)) and route.speed or 1
  if hasRouteKey then
    settings.times[route.key] = math.floor(seconds + 0.5)
    settings.baseTimes[route.key] = seconds / speed
  elseif from and to then
    settings.times[from .. ">" .. to] = math.floor(seconds + 0.5)
  end
  if IsValidPositive(length) then
    local key = tostring(continent or 0)
    local pace = settings.pace[key]
    if type(pace) ~= "table" then
      pace = { flights = 0, seconds = 0, length = 0 }
      settings.pace[key] = pace
    end
    pace.flights = (tonumber(pace.flights) or 0) + 1
    pace.seconds = (tonumber(pace.seconds) or 0) + (seconds / speed)
    pace.length = (tonumber(pace.length) or 0) + length
  end
  return true
end

function Flight.SpeedInfo()
  local factor = FlightSpeedFactor() or 1
  return factor, factor < 0.99
end

function Flight.DeleteRoute(key, silent)
  if not settings or type(key) ~= "string" or key == "" then return false end
  local deleted = false
  if settings.times and settings.times[key] ~= nil then
    settings.times[key] = nil
    deleted = true
  end
  if settings.baseTimes and settings.baseTimes[key] ~= nil then
    settings.baseTimes[key] = nil
    deleted = true
  end
  local flat = key:match("^[^:]+:gossip:(.+>.+)$") or key:match("^[^:]+:(.+>.+)$")
  if flat and settings.times and settings.times[flat] ~= nil then
    settings.times[flat] = nil
    deleted = true
  end
  if flat and settings.times then
    local a, b = flat:match("^(%d+)>(%d+)$")
    if a and b then
      local _, fullLabel = FormatRouteKeyBody(flat)
      local fa, fb
      if type(fullLabel) == "string" then
        fa, fb = fullLabel:match("^(.-) %-> (.+)$")
      end
      if fa and fb then
        local nameFlat = fa .. ">" .. fb
        if settings.times[nameFlat] ~= nil then
          settings.times[nameFlat] = nil
          deleted = true
        end
      end
    end
  end
  if deleted and not silent and Helper.RefreshSettings then Helper.RefreshSettings("Flight timer") end
  return deleted
end

function Flight.Routes()
  local factor, hasLegacy = Flight.SpeedInfo()
  local speedTag = hasLegacy and "+20% Legacy" or "Base"
  local learned, bundled = {}, {}
  local seenLearned, seenFull = {}, {}

  for key, baseSec in pairs(settings and settings.baseTimes or {}) do
    if IsValidPositive(baseSec) then
      seenLearned[key] = true
      local faction, body = key:match("^([^:]+):(.+)$")
      local label, fullLabel = FormatRouteKeyBody(body or key)
      seenFull[fullLabel] = true
      learned[#learned + 1] = {
        key = key,
        label = label,
        fullLabel = fullLabel,
        faction = faction or "Shared",
        seconds = math.floor(baseSec * factor + 0.5),
        baseSeconds = math.floor(baseSec + 0.5),
        speedTag = speedTag,
        source = "learned",
      }
    end
  end
  for key, sec in pairs(settings and settings.times or {}) do
    if not seenLearned[key] and IsValidPositive(sec) then
      local faction, body = key:match("^([^:]+):(.+)$")
      local label, fullLabel = FormatRouteKeyBody(body or key)
      local flatMatch = false
      if not faction then
        if seenFull[fullLabel] then
          flatMatch = true
        else
          for lk in pairs(seenLearned) do
            if lk:sub(-(#key + 1)) == ":" .. key then flatMatch = true; break end
          end
        end
      end
      if not flatMatch then
        learned[#learned + 1] = {
          key = key,
          label = label,
          fullLabel = fullLabel,
          faction = faction or "Shared",
          seconds = math.floor(sec + 0.5),
          baseSeconds = math.floor(sec + 0.5),
          speedTag = speedTag,
          source = "learned",
        }
      end
    end
  end

  local ft = Helper.FlightTimes
  if type(ft) == "table" then
    local seenBundled = {}
    for _, src in ipairs({ { ft.forever, "Forever" }, { ft.classic, "Classic" } }) do
      local tbl, tag = src[1], src[2]
      if type(tbl) == "table" then
        for faction, origins in pairs(tbl) do
          if type(origins) == "table" then
            for fromID, dests in pairs(origins) do
              if type(dests) == "table" then
                for toID, baseSec in pairs(dests) do
                  local bkey = ("%s:%s>%s"):format(tostring(faction), tostring(fromID), tostring(toID))
                  if not seenBundled[bkey] and type(baseSec) == "number" and baseSec > 0 then
                    seenBundled[bkey] = true
                    local fs, ff = FormatEndpoint(fromID)
                    local ts, tf = FormatEndpoint(toID)
                    bundled[#bundled + 1] = {
                      key = bkey,
                      label = fs .. " -> " .. ts,
                      fullLabel = ff .. " -> " .. tf,
                      faction = faction,
                      seconds = math.floor(baseSec * factor + 0.5),
                      baseSeconds = math.floor(baseSec + 0.5),
                      speedTag = tag .. " · " .. speedTag,
                      source = "bundled",
                    }
                  end
                end
              end
            end
          end
        end
      end
    end
    if type(ft.gossip) == "table" then
      for faction, routes in pairs(ft.gossip) do
        if type(routes) == "table" then
          for routeKey, baseSec in pairs(routes) do
            if type(baseSec) == "number" and baseSec > 0 then
              local label, fullLabel = FormatRouteKeyBody(routeKey)
              bundled[#bundled + 1] = {
                key = faction .. ":gossip:" .. routeKey,
                label = label,
                fullLabel = fullLabel,
                faction = faction,
                seconds = math.floor(baseSec * factor + 0.5),
                baseSeconds = math.floor(baseSec + 0.5),
                speedTag = "Gossip · " .. speedTag,
                source = "bundled",
              }
            end
          end
        end
      end
    end
  end

  local function sortRoutes(a, b)
    if a.faction ~= b.faction then return a.faction < b.faction end
    if a.label ~= b.label then return a.label < b.label end
    return a.key < b.key
  end
  table.sort(learned, sortRoutes)
  table.sort(bundled, sortRoutes)
  return learned, bundled
end

-- The timer on screen -------------------------------------------------------

local function BuildDisplay()
  local W = Helper.Widgets
  display = CreateFrame("Frame", "ReadyToWorkFlightTimer", UIParent)
  display:SetFrameStrata("MEDIUM")
  display:Hide()

  if W then
    display:SetSize(244, 68)
    W.Shadow(display, 12, .45)
    display.bg, display.border = W.Surface(display, "md", W.colors.window, W.colors.borderStrong)
    W.TopSheen(display, .03)

    display.Title = W.Font(display, "small")
    display.Title:SetTextColor(unpack(W.colors.label))
    display.Title:SetPoint("TOPLEFT", 10, -8)
    display.Title:SetPoint("TOPRIGHT", -10, -8)
    display.Title:SetJustifyH("CENTER")
    display.Title:SetWordWrap(false)

    display.Time = W.Font(display, "title")
    display.Time:SetPoint("TOP", display.Title, "BOTTOM", 0, -2)
    display.Time:SetJustifyH("CENTER")

    display.Total = W.Font(display, "micro")
    display.Total:SetTextColor(unpack(W.colors.dim))
    display.Total:SetPoint("BOTTOM", 0, 14)
    display.Total:SetJustifyH("CENTER")

    display.Bar = CreateFrame("StatusBar", nil, display)
    display.Bar:SetPoint("BOTTOMLEFT", 10, 6)
    display.Bar:SetPoint("BOTTOMRIGHT", -10, 6)
    display.Bar:SetHeight(5)
    local track = display.Bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    W.Slice(track, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(track, 1, 1, 1, .09)
    display.Bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    display.Bar:SetStatusBarColor(unpack(W.colors.accent))
    display.Bar:SetMinMaxValues(0, 1)
  else
    display:SetSize(228, 64)
    local background = display:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0, 0, 0, 0.6)

    display.Title = display:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    display.Title:SetPoint("TOPLEFT", 8, -6)
    display.Title:SetPoint("TOPRIGHT", -8, -6)
    display.Title:SetJustifyH("CENTER")
    display.Title:SetWordWrap(false)

    display.Time = display:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    display.Time:SetPoint("TOP", display.Title, "BOTTOM", 0, -3)

    display.Total = display:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    display.Total:SetPoint("BOTTOM",0,12)
    display.Bar = CreateFrame("StatusBar", nil, display)
    display.Bar:SetPoint("BOTTOMLEFT", 6, 5)
    display.Bar:SetPoint("BOTTOMRIGHT", -6, 5)
    display.Bar:SetHeight(5)
    display.Bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    display.Bar:SetStatusBarColor(0.47, 0.81, 1)
    display.Bar:SetMinMaxValues(0, 1)
  end

  display:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Flight timer")
    GameTooltip:AddLine("Drag to move · Alt-scroll to resize.", 1, 1, 1)
    if settings.partyButton ~= false then
      GameTooltip:AddLine("The chat button sends your flight ETA to party chat.", 1, 1, 1, true)
    end
    GameTooltip:Show()
  end)
  display:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  Helper.MakeMovable(display, "flight", false, "TOP", "TOP", 0, -150)
end

-- What the timer should read `elapsed` seconds into a flight.
-- Returns the title, the time text and how full the bar is (nil: no bar).
function Flight.Describe(current, elapsed)
  local dest = Flight.ShortName(current.to, current.route and current.route.destID)
  local title = current.stoppingEarly and "Stopping early"
    or (dest and ("To " .. dest) or "In flight")
  if not IsValidPositive(current.expected) then
    -- Nothing to count down from yet: show how long it has been.
    local learning = not current.partial and (current.to or (current.route and current.route.key))
    return title, Helper.Clock(elapsed), nil, learning and "learning route" or nil
  end
  local safeElapsed = (type(elapsed) == "number" and elapsed == elapsed) and math.max(0, elapsed) or 0
  local left = current.expected - safeElapsed
  local text
  if left < 0.5 then
    -- A timed route is about to land; an estimate has simply run out.
    text = current.exact and "landing" or "any moment"
  elseif current.exact then
    text = Helper.Clock(left)
  else
    text = "about " .. Helper.Clock(left)
  end
  return title, text, math.max(0, math.min(1, safeElapsed / current.expected)), nil
end

-- Telling the party ---------------------------------------------------------

-- A duration for chat, in words people read at a glance: 330 -> "5m 30s", 45 -> "45s", 300 -> "5m".
-- (Rounded the same way as the timer's 5:30, so both give the same number.)
function Flight.Duration(seconds)
  seconds = math.max(0, math.floor((seconds or 0) + 0.5))
  local minutes, rest = math.floor(seconds / 60), seconds % 60
  if minutes == 0 then
    return rest .. "s"
  elseif rest == 0 then
    return minutes .. "m"
  end
  return ("%dm %ds"):format(minutes, rest)
end

-- Lifetime flight time formatted as HH:MM:SS (e.g. 7118 -> "01:58:38").
function Flight.TotalClock(seconds)
  seconds = math.max(0, math.floor((seconds or 0) + 0.5))
  local hours = math.floor(seconds / 3600)
  local minutes = math.floor((seconds % 3600) / 60)
  local rest = seconds % 60
  return ("%02d:%02d:%02d"):format(hours, minutes, rest)
end

-- The line the ETA button sends `elapsed` seconds into a flight: the same numbers the timer shows,
-- and "about" when it shows them. A flight already under way when ReadyToWork loaded (`midway`) has no
-- known take-off time, so it gives no air time either.
function Flight.EtaMessage(current, elapsed)
  if current.stoppingEarly then
    return ("Stopping early: landing at the next stop (in the air %s)."):format(Flight.Duration(elapsed))
  end
  local dest = Flight.ShortName(current.to, current.route and current.route.destID)
  local where = dest and ("Flying to " .. dest) or "On a flight"
  if not current.expected then
    if current.midway then
      return where .. ": landing time unknown."
    end
    return ("%s: landing time unknown (in the air %s)."):format(where, Flight.Duration(elapsed))
  end
  local left = current.expected - elapsed
  if left < 0.5 then   -- (what the timer would show as 0:00)
    return where .. (current.exact and ": landing now." or ": should land any moment.")
  end
  return ("%s: landing in %s%s."):format(where, current.exact and "" or "about ", Flight.Duration(left))
end

local SAMPLE = { to = "Somewhere, Far Away", expected = 151, exact = true }   -- (what `test` shows)

-- The line to send now, or nil and why not.
local function EtaNow()
  if display.sample then
    return Flight.EtaMessage(SAMPLE, 0)
  end
  if not flight then
    return nil, "You're not on a flight."
  end
  return Flight.EtaMessage(flight, GetTime() - flight.startedAt)
end

local function SendEta()
  local message, why = EtaNow()
  if not message then
    Helper.Print(why)
    return
  end
  if display.sample then
    Helper.Print("Your party would see: " .. message)
    return
  end
  local chat = Helper.GroupChannel and Helper.GroupChannel()
  if not chat then
    Helper.Print("Join a party to send your ETA.")
    return
  end
  if C_ChatInfo and Call(C_ChatInfo.InChatMessagingLockdown) == true then
    Helper.Print("The game isn't letting addons send chat right now. Try again in a moment.")
    return
  end
  local send = C_ChatInfo and C_ChatInfo.SendChatMessage
  if type(send) ~= "function" or not pcall(send, message, chat) then
    Helper.Print("Couldn't send your ETA to party chat.")
  end
end

-- Shows the party button (unless switched off), dimmed with its reason when there is nobody to tell.
local function RefreshPartyButton()
  lastTickKey = nil
  if not display then return end
  if display.Total then display.Total:SetShown(settings.showTotal~=false) end
  local button = display.Party
  if not button then return end
  local shown = settings.partyButton ~= false
  button:SetShown(shown)
  if shown then
    button:SetEnabled(display.sample or (Helper.GroupChannel and Helper.GroupChannel() ~= nil))
  end
end

Flight.RefreshOptions=RefreshPartyButton

local function BuildPartyButton()
  local W = Helper.Widgets
  local button = CreateFrame("Button", nil, display)
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-Chat-Up")
  if W then
    button:SetSize(22, 22)
    button:SetPoint("RIGHT", display, "RIGHT", -8, -2)
    button.bg, button.border = W.Surface(button, "md", W.colors.surface, W.colors.border)
    W.Highlight(button, "md")
    icon:SetSize(14, 14)
    icon:SetPoint("CENTER")
  else
    button:SetSize(18, 18)
    -- (below the title, which can run the full width, beside the centred time, above the bar)
    button:SetPoint("RIGHT", display, "RIGHT", -6, -4)
    icon:SetAllPoints()
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  end
  button.icon = icon
  button:SetMotionScriptsWhileDisabled(true)
  button:SetScript("OnEnable", function(self) self.icon:SetDesaturated(false) self.icon:SetAlpha(1) end)
  button:SetScript("OnDisable", function(self) self.icon:SetDesaturated(true) self.icon:SetAlpha(0.5) end)
  button:SetScript("OnClick", SendEta)
  -- (The game's tooltip calls UpdateTooltip on its owner while hovered, so the line shown keeps up with
  -- the countdown: it is always the line a click sends.)
  function button:UpdateTooltip()
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:SetText("Send your ETA to party chat")
    local message, why = EtaNow()
    if not message then
      GameTooltip:AddLine(why or "", 1, 1, 1, true)
    elseif display.sample then
      GameTooltip:AddLine("Preview only: a click shows the line in your chat.", 1, 1, 1, true)
      GameTooltip:AddLine(message, 0.6, 0.85, 1, true)
    elseif not (Helper.GroupChannel and Helper.GroupChannel()) then
      GameTooltip:AddLine("Join a party to send your ETA.", 1, 1, 1, true)
    else
      GameTooltip:AddLine("Click to send:", 1, 1, 1)
      GameTooltip:AddLine(message, 0.6, 0.85, 1, true)
    end
    GameTooltip:AddLine("Hide this button: Flight timer options, or /rtw flight party off.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end
  button:SetScript("OnEnter", button.UpdateTooltip)
  button:SetScript("OnLeave", function(self)
    if GameTooltip:IsOwned(self) then
      GameTooltip:Hide()
    end
  end)
  display.Party = button
end

local function Refresh()
  local elapsed = GetTime() - flight.startedAt
  local sec = math.floor(elapsed)
  local tickKey = ("%d:%s:%s:%s:%s"):format(
    sec,
    tostring(flight.partial == true),
    tostring(flight.stoppingEarly == true),
    tostring(flight.expected or ""),
    tostring(flight.to or "")
  )
  local title, text, fill, note = Flight.Describe(flight, elapsed)
  if tickKey ~= lastTickKey then
    lastTickKey = tickKey
    display.Title:SetText(note and (title .. "  (" .. note .. ")") or title)
    display.Time:SetText(text)
    display.Total:SetText("Time spent flying: " .. Flight.TotalClock((settings.totalSeconds or 0) + elapsed))
    RefreshPartyButton()
    lastTickKey = tickKey
    if display.Party:IsShown() and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(display.Party) then
      display.Party:UpdateTooltip()   -- (also here, in step with the timer)
    end
  end
  display.Bar:SetShown(fill ~= nil)
  if fill then
    display.Bar:SetValue(fill)
  end
end

local function Land()
  local done = flight
  flight = nil
  lastTickKey = nil
  display:Hide()
  ReadyToWorkTravel.current=nil
  if done then settings.totalSeconds=(settings.totalSeconds or 0)+math.max(0,math.floor(GetTime()-done.startedAt)) end
  if done and not done.partial then
    Flight.Record(done.from, done.to, GetTime() - done.startedAt, done.length, done.continent, done.route)
  end
end

local function CancelPreviewTimer()
  if previewTimer then
    if previewTimer.Cancel then previewTimer:Cancel() end
    previewTimer = nil
  end
end

local function HidePreview()
  if flight then return end
  CancelPreviewTimer()
  if display and display.sample then
    display.sample = nil
    if display:IsShown() then display:Hide() end
  end
end

function Flight.IsPreviewing()
  return not flight and display ~= nil and display.sample == true and display:IsShown() == true
end

function Flight.HidePreview()
  HidePreview()
end

-- Watches for take-off and landing. Runs only while a flight is picked or
-- under way.
local function Watch(self, elapsed)
  self.wait = (self.wait or 0) - elapsed
  if self.wait > 0 then
    return
  end
  self.wait = 0.1

  local flying = OnTaxi()
  if flight then
    if flying == false then
      Land()
    elseif settings.enabled then
      display:Show()
      Refresh()
    elseif display and display:IsShown() then
      display:Hide()
    end
  elseif flying then
    flight = pending or { partial = true, midway = joinedMidway }
    pending = nil   -- (joinedMidway goes when the watcher stops, after this flight)
    lastTickKey = nil
    CancelPreviewTimer()
    display.sample = nil   -- (a real flight replaces the `test` preview)
    local now=GetServerTime()
    flight.startedAt=GetTime()-math.max(0,now-(flight.departed or now))
    flight.departed=flight.departed or now
    ReadyToWorkTravel.current=flight
    if not flight.partial then
      flight.expected, flight.exact = Flight.Expected(flight.from, flight.to, flight.length, flight.continent, flight.route)
    end
    if settings.enabled then
      display:Show()
      Refresh()
    else
      display:Hide()   -- (a `test` preview left up while the timer is off)
    end
  elseif pending and GetTime() - pending.at > TAKEOFF_WAIT then
    pending = nil -- never left the ground
  end

  if not flight and not pending then
    joinedMidway = nil
    self:Hide()
  end
end

Helper.Feature(function()
  settings = Helper.db.flight
  ReadyToWorkTravel=type(ReadyToWorkTravel)=="table" and ReadyToWorkTravel or {}
  BuildDisplay()
  BuildPartyButton()

  watcher = CreateFrame("Frame")
  watcher:Hide()
  watcher:SetScript("OnUpdate", Watch)

  local hooked = setmetatable({},{__mode="k"})
  local taxiNodeHooked = false
  local function hover(button)
    if not settings.enabled or settings.showRouteTime==false then return end
    if not GameTooltip or (GameTooltip.IsForbidden and GameTooltip:IsForbidden()) or not GameTooltip:IsShown() then return end
    if not button or (button.IsForbidden and button:IsForbidden()) then return end
    local slot = button.taxiNodeData and Plain(button.taxiNodeData.slotIndex) or Call(button.GetID,button)
    if not slot then return end
    local node = taxiMap and taxiMap.slots[slot]
    local reachable = Enum and Enum.FlightPathState and node and node.state == Enum.FlightPathState.Reachable
    if not reachable and Call(TaxiNodeGetType,slot) ~= "REACHABLE" then return end
    local from,to,origin=RouteEndpoints(slot)
    local routeLen = RouteLength(slot)
    if node then
      node.hops = tonumber(Call(GetNumRoutes, slot)) or node.hops
      node.length = routeLen or node.length
    end
    local seconds,exact=Flight.Expected(from,to,routeLen,Continent(),RouteDetails(from,to,origin,slot))
    GameTooltip:AddLine(seconds and ((exact and "Flight time: " or "Estimated flight: ")..Flight.Duration(seconds)) or "Flight time not recorded yet (learns on first flight)",0.65,0.85,1)
    GameTooltip:Show()
  end
  local function attachPins()
    if FlightMapFrame and FlightMapFrame.EnumeratePinsByTemplate then
      if FlightMapFrame.AcquirePin and not hooked[FlightMapFrame] then
        hooked[FlightMapFrame] = true
        local queued = false
        hooksecurefunc(FlightMapFrame, "AcquirePin", function(_, template)
          if template ~= "FlightMap_FlightPointPinTemplate" or queued then return end
          queued = true
          C_Timer.After(0, function() queued = false; attachPins() end)
        end)
      end
      for pin in FlightMapFrame:EnumeratePinsByTemplate("FlightMap_FlightPointPinTemplate") do
        if not hooked[pin] then pin:HookScript("OnEnter",hover); hooked[pin]=true end
      end
    end
    if TaxiNodeOnButtonEnter and not taxiNodeHooked then
      hooksecurefunc("TaxiNodeOnButtonEnter",hover); taxiNodeHooked = true
    end
  end
  Helper.On("TAXIMAP_OPENED", function()
    gossipPending = nil
    C_Timer.After(0,attachPins)
    local mapID, slots, current = TaxiMapID(), {}, nil
    for _, node in ipairs(TaxiNodes(mapID) or {}) do
      local slot, id, name = Plain(node.slotIndex), Plain(node.nodeID), Plain(node.name)
      if type(slot) == "number" and type(id) == "number" and id > 0 then
        local state = Plain(node.state)
        slots[slot] = { id = id, name = name, state = state }
        if Enum and Enum.FlightPathState and state == Enum.FlightPathState.Current then current = slot end
      end
    end
    taxiMap = { id = mapID, slots = slots, current = current }
  end)
  Helper.On("TAXIMAP_CLOSED", function() taxiMap = nil end)

  Helper.On("GOSSIP_SHOW", CaptureGossip)
  Helper.On("GOSSIP_OPTIONS_REFRESHED", CaptureGossip)
  Helper.On("GOSSIP_CLOSED", function() gossipState = nil end)

  local function OnGossipSelected(selector, byID)
    if flight or pending then return end
    local clean = Plain(selector)
    if clean == nil then return end
    gossipPending = BuildGossipPending(clean, byID)
  end
  if type(hooksecurefunc) == "function" and type(C_GossipInfo) == "table" then
    if type(C_GossipInfo.SelectOptionByIndex) == "function" then
      hooksecurefunc(C_GossipInfo, "SelectOptionByIndex", function(orderIndex)
        OnGossipSelected(orderIndex, false)
      end)
    end
    if type(C_GossipInfo.SelectOption) == "function" then
      hooksecurefunc(C_GossipInfo, "SelectOption", function(optionID)
        OnGossipSelected(optionID, true)
      end)
    end
  end

  -- Picking a destination on the flight map.
  if type(hooksecurefunc) == "function" and type(TakeTaxiNode) == "function" then
    hooksecurefunc("TakeTaxiNode", function(slot)
      local cachedNode = taxiMap and taxiMap.slots[slot]
      local nodeType = type(TaxiNodeGetType) == "function" and Plain(Call(TaxiNodeGetType, slot)) or nil
      if nodeType ~= nil and nodeType ~= "REACHABLE" then return end
      if cachedNode and cachedNode.state ~= nil and Enum and Enum.FlightPathState
          and Enum.FlightPathState.Reachable ~= nil and cachedNode.state ~= Enum.FlightPathState.Reachable then
        return
      end
      local cost = type(TaxiNodeCost) == "function" and tonumber(Plain(Call(TaxiNodeCost, slot))) or nil
      local money = type(GetMoney) == "function" and tonumber(Plain(Call(GetMoney))) or nil
      if cost and money and cost > money then return end
      gossipPending = nil
      local from, to, originSlot = RouteEndpoints(slot)
      local hops = tonumber(Call(GetNumRoutes, slot)) or (cachedNode and cachedNode.hops)
      local routeLen = RouteLength(slot) or (cachedNode and cachedNode.length)
      pending = {
        from = from, to = to, at = GetTime(), length = routeLen, continent = Continent(),
        direct = hops == 1,
        route = RouteDetails(from, to, originSlot, slot),
      }
      watcher.wait = 0
      watcher:Show()
    end)
  end
  local function MarkPartial(earlyStop)
    local current = flight or pending
    if not current then return end
    if earlyStop and current.direct then return end
    current.partial, current.to, current.expected = true, nil, nil
    if earlyStop then
      current.stoppingEarly = true
    end
    lastTickKey = nil
  end
  if type(hooksecurefunc) == "function" and type(TaxiRequestEarlyLanding) == "function" then
    hooksecurefunc("TaxiRequestEarlyLanding", function() MarkPartial(true) end)
  end
  Helper.On("PLAYER_DEAD", function() MarkPartial(false) end)

  -- A flight that was not picked on the flight map (a quest ride, or one
  -- already under way at login) is shown counting up and not remembered.
  local function Check()
    if not flight and not pending and OnTaxi() then
      if gossipPending and (GetTime() - gossipPending.at) <= GOSSIP_TAKEOFF_WAIT then
        pending = gossipPending
        gossipPending = nil
      end
      watcher.wait = 0
      watcher:Show()
    end
  end
  local function restoreFlight(settled)
    if flight or pending then return end
    local saved, flying = ReadyToWorkTravel.current, OnTaxi()
    if type(saved) == "table" and type(saved.departed) == "number" then
      local age = GetServerTime() - saved.departed
      if flying and age >= 0 and age < math.max(1800, (tonumber(saved.expected) or 0) + 600) then
        saved.at = GetTime()
        pending = saved
        watcher.wait = 0
        watcher:Show()
        return
      end
      if settled and flying == false then ReadyToWorkTravel.current = nil end
    end
    if flying then joinedMidway = true; Check() end
  end
  Helper.On("PLAYER_ENTERING_WORLD", function()
    if flight and OnTaxi() == false then
      MarkPartial(false)
      Land()
      return
    end
    restoreFlight(false)
    C_Timer.After(2, function() restoreFlight(true) end)
  end)
  Helper.On("PLAYER_CONTROL_LOST", function()
    Check()
    C_Timer.After(0.15, Check)
    C_Timer.After(1, Check)
  end)

  Helper.commands.flight = function(rest)
    rest = rest or ""
    local word = rest:match("^(%S*)")
    if word == "reset" then
      display.ResetPosition()
      Helper.Print("Flight timer moved back to its starting place.")
    elseif word == "test" then
      -- Shows the timer for a moment so it can be dragged into place.
      if not flight then
        CancelPreviewTimer()
        display.sample = true
        display.Total:SetText("Time spent flying: " .. Flight.TotalClock(settings.totalSeconds or 0))
        display.Title:SetText("To " .. (Flight.ShortName(SAMPLE.to) or SAMPLE.to))
        display.Time:SetText(Helper.Clock(SAMPLE.expected))
        display.Bar:Show()
        display.Bar:SetValue(0.4)
        RefreshPartyButton()
        display:Show()
        previewTimer = C_Timer.NewTimer(15, function()
          previewTimer = nil
          if not flight and display and display.sample then
            display.sample = nil
            display:Hide()   -- (the preview flag goes when a flight starts)
            if Helper.RefreshSettings then Helper.RefreshSettings("flight") end
          end
        end)
        Helper.Print("Flight timer shown for 15 seconds. Drag it where you want it.")
      end
    elseif word == "party" then
      local value = rest:match("^party%s+(%S+)")
      if value == "on" or value == "off" then
        settings.partyButton = value == "on"
      else
        settings.partyButton = settings.partyButton == false
      end
      RefreshPartyButton()
      Helper.Print("The flight timer's party button is " .. (settings.partyButton and "on." or "off."))
    elseif word == "forget" then
      settings.times, settings.baseTimes, settings.pace = {}, {}, {}
      Helper.Print("Forgot ReadyToWork's learned flight times.")
      if Helper.RefreshSettings then Helper.RefreshSettings("Flight timer") end
    else
      if not Helper.Toggle(settings, word, "The flight timer is") then
        CancelPreviewTimer()
        display.sample = nil
        if display:IsShown() then display:Hide() end
      end
    end
  end
  Helper.help[#Helper.help + 1] = "/rtw flight [on|off] - show a timer while on a flight path"
  Helper.help[#Helper.help + 1] = "/rtw flight test | reset | forget - show it for placing, put it back, forget learned times"
  Helper.help[#Helper.help + 1] = "/rtw flight party [on|off] - the timer's button that sends your ETA to party chat"
end)
