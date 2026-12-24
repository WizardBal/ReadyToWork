-- Movable frames. Every frame ReadyToWork puts on screen registers here through Helper.MakeMovable: its saved
-- place and size (ReadyToWorkDB.positions[key] = { point, relativePoint, x, y, scale }), Alt-drag or plain
-- drag, a reset, and the list unlock mode (UI\Unlock.lua) outlines. Protected frames are placed only out of
-- combat.

local _, Helper = ...
local Frames = {}
Helper.Frames = Frames

local registered, order = {}, {}
local deferred, listeners = {}, {}
local scaleAnchors, storeHooked = {}, false

local function CopyPos(t)
  if type(t) ~= "table" then return nil end
  return { t[1], t[2], t[3], t[4], t[5] }
end

local function EnsureStoreHook()
  if storeHooked or not (Helper.Store and Helper.Store.OnChange) then return end
  storeHooked = true
  Helper.Store.OnChange(function(_, how)
    if how == "undo" then
      scaleAnchors = {}
    end
  end)
end

local MIN_SCALE, MAX_SCALE = 0.5, 2
local OWN_HINTS = { destroy = true, barProfiles = true, lootRollDrawer = true }

local function InCombat()
  return type(InCombatLockdown) == "function" and InCombatLockdown()
end

local function Protected(target)
  if type(target.IsProtected) ~= "function" then return false end
  local ok, protected = pcall(target.IsProtected, target)
  return ok and protected == true
end

-- The feature that owns a frame's saved place, so moving it is an undoable edit of that feature.
local function Owner(key)
  for _, name in ipairs(Helper.featureOrder) do
    local spec = Helper.features[name]
    if spec.position == key or (spec.frames and spec.frames[key]) then return name, spec end
  end
end

local VALID_POINTS = {
  TOPLEFT = true, TOP = true, TOPRIGHT = true,
  LEFT = true, CENTER = true, RIGHT = true,
  BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true,
}

local function Finite(v)
  return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function ValidSavedPos(saved)
  return type(saved) == "table"
    and VALID_POINTS[saved[1]] == true
    and VALID_POINTS[saved[2]] == true
    and Finite(saved[3]) and Finite(saved[4])
end

local deferredStop = {}

local function FrameLabel(key, spec)
  if spec and type(spec.frames) == "table" and type(spec.frames[key]) == "string" and spec.frames[key] ~= "" then
    return spec.frames[key]
  end
  return (spec and spec.title) or key
end

local function Place(key)
  local entry = registered[key]
  if not entry then return end
  local target = entry.frame
  if InCombat() and Protected(target) then deferred[key] = true; return end
  local saved = Helper.db and type(Helper.db.positions) == "table" and Helper.db.positions[key]
  local default = entry.default
  target:ClearAllPoints()
  if ValidSavedPos(saved) then
    target:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
  else
    target:SetPoint(default[1], UIParent, default[2], default[3], default[4])
  end
  local scale = Frames.Scale(key)
  if target.SetScale then target:SetScale(scale) end
  if listeners[key] then
    for _, fn in ipairs(listeners[key]) do
      pcall(fn)
    end
  end
end

-- Offset from a frame's anchor point to its center, in that frame's own units.
function Frames.CenterOffset(point, w, h)
  w, h = w or 0, h or 0
  local dx = (point == "LEFT" or point == "TOPLEFT" or point == "BOTTOMLEFT") and (w / 2)
    or (point == "RIGHT" or point == "TOPRIGHT" or point == "BOTTOMRIGHT") and (-w / 2) or 0
  local dy = (point == "BOTTOM" or point == "BOTTOMLEFT" or point == "BOTTOMRIGHT") and (h / 2)
    or (point == "TOP" or point == "TOPLEFT" or point == "TOPRIGHT") and (-h / 2) or 0
  return dx, dy
end

function Frames.OnPlace(key, fn)
  if type(key) ~= "string" or type(fn) ~= "function" then return end
  listeners[key] = listeners[key] or {}
  listeners[key][#listeners[key] + 1] = fn
end

Helper.positionSetters = setmetatable({}, { __index = function(_, key) return registered[key] and function() Place(key) end end })

function Helper.RestorePlacement(key)
  Place(key)
end

Helper.On("PLAYER_REGEN_ENABLED", function()
  for key in pairs(deferredStop) do
    deferredStop[key] = nil
    local entry = registered[key]
    if entry and entry.frame and entry.frame.StopMovingOrSizing then
      pcall(entry.frame.StopMovingOrSizing, entry.frame)
    end
  end
  for key in pairs(deferred) do
    deferred[key] = nil
    Place(key)
  end
end)

-- Saves a frame's place (and size), as an undoable edit when a feature owns it.
function Frames.Save(key, point, relativePoint, x, y, scale)
  if not Helper.db then return end
  if not VALID_POINTS[point] or not VALID_POINTS[relativePoint] or not Finite(x) or not Finite(y) then return end
  if scale ~= nil and not Finite(scale) then return end
  if type(Helper.db.positions) ~= "table" then Helper.db.positions = {} end
  scaleAnchors[key] = nil
  local function save()
    local old = Helper.db.positions[key]
    local sc = scale
    if sc == nil and type(old) == "table" and Finite(old[5]) then sc = old[5] end
    Helper.db.positions[key] = { point, relativePoint, x, y, (sc and sc ~= 1) and sc or nil }
  end
  local owner, spec = Owner(key)
  if owner and Helper.Store then
    Helper.Store.Edit(owner, "Move " .. FrameLabel(key, spec), save)
  else
    save()
  end
end

-- Puts a frame back in its first place and size.
function Frames.Reset(key)
  if not Helper.db then return end
  if type(Helper.db.positions) ~= "table" then Helper.db.positions = {} end
  scaleAnchors[key] = nil
  local function reset() Helper.db.positions[key] = nil end
  local owner, spec = Owner(key)
  if owner and Helper.Store then
    Helper.Store.Edit(owner, "Reset " .. FrameLabel(key, spec) .. " position", reset)
  else
    reset()
  end
  Place(key)
end

-- Sets a frame's size, 0.5 to 2 times its normal size, keeping its visual center fixed.
-- Consecutive wheel-scroll ticks on the same frame coalesce into a single before -> after Undo entry
-- and compute coordinates from the pre-scroll anchor so returning to the starting scale has zero drift.
function Frames.SetScale(key, scale)
  local entry = registered[key]
  if not entry or not Helper.db then return end
  if not Finite(scale) then return end
  if type(Helper.db.positions) ~= "table" then Helper.db.positions = {} end
  EnsureStoreHook()
  local oldScale = Frames.Scale(key)
  scale = math.floor(math.max(MIN_SCALE, math.min(MAX_SCALE, scale)) * 20 + 0.5) / 20
  if scale == oldScale then return end
  local saved = Helper.db.positions[key]
  local anchor = scaleAnchors[key]
  if not (anchor and anchor.lastSaved ~= nil and anchor.lastSaved == saved) then
    local point, relativePoint, x, y
    if ValidSavedPos(saved) then
      point, relativePoint, x, y = saved[1], saved[2], saved[3], saved[4]
    else
      point, relativePoint, x, y = entry.default[1], entry.default[2], entry.default[3], entry.default[4]
    end
    if not Finite(x) or not Finite(y) then return end
    anchor = {
      saved = ValidSavedPos(saved) and CopyPos(saved) or nil,
      point = point,
      relativePoint = relativePoint,
      x = x,
      y = y,
      scale = oldScale,
    }
  end
  local nextSaved
  if scale == anchor.scale then
    nextSaved = CopyPos(anchor.saved)
  else
    local okW, rw = pcall(function() return entry.frame.GetWidth and entry.frame:GetWidth() end)
    local okH, rh = pcall(function() return entry.frame.GetHeight and entry.frame:GetHeight() end)
    local w = (okW and not (issecretvalue and issecretvalue(rw)) and Finite(rw)) and rw or 0
    local h = (okH and not (issecretvalue and issecretvalue(rh)) and Finite(rh)) and rh or 0
    local dx, dy = Frames.CenterOffset(anchor.point, w, h)
    local ratio = anchor.scale / scale
    local nx = (anchor.x + dx) * ratio - dx
    local ny = (anchor.y + dy) * ratio - dy
    nextSaved = { anchor.point, anchor.relativePoint, nx, ny, scale ~= 1 and scale or nil }
  end
  if nextSaved ~= nil then
    scaleAnchors[key] = anchor
  else
    scaleAnchors[key] = nil
  end
  local function save()
    Helper.db.positions[key] = nextSaved
    anchor.lastSaved = nextSaved
  end
  local owner, spec = Owner(key)
  if owner and Helper.Store then
    Helper.Store.Edit(owner, "Resize " .. FrameLabel(key, spec), save, { coalesceKey = "resize:" .. key })
  else
    save()
  end
  Place(key)
end

function Frames.Scale(key)
  local saved = Helper.db and type(Helper.db.positions) == "table" and Helper.db.positions[key]
  local raw = type(saved) == "table" and tonumber(saved[5]) or nil
  if not raw or raw ~= raw or raw == math.huge or raw == -math.huge then return 1 end
  return math.max(MIN_SCALE, math.min(MAX_SCALE, raw))
end

-- The frames unlock mode can move: [key] = entry ({ frame, title, default, needsAlt }).
function Frames.Movable()
  local list = {}
  for _, key in ipairs(order) do
    local entry = registered[key]
    if entry.title and entry.active ~= false then list[key] = entry end
  end
  return list
end

function Frames.SetDefault(key, point, relativePoint, x, y)
  local entry = registered[key]
  if not entry then return end
  entry.default = { point, relativePoint, x, y }
  scaleAnchors[key] = nil
end

function Frames.SetMovableActive(key, active)
  local entry = registered[key]
  if not entry then return end
  entry.active = (active ~= false)
end

function Frames.Order()
  return order
end

function Frames.Get(key)
  return registered[key]
end

-- Whether a frame can be moved or resized now (secure ones wait for the end of combat).
function Frames.CanChange(key)
  local entry = registered[key]
  return entry ~= nil and not (InCombat() and Protected(entry.frame))
end

local function SyncWheel(entry)
  if not entry or not entry.title or not entry.frame or not entry.frame.EnableMouseWheel then return end
  if not Frames.CanChange(entry.key) then return end
  local over = entry.hovered == true
  if not over and entry.frame.IsMouseOver then
    local ok, hit = pcall(entry.frame.IsMouseOver, entry.frame)
    over = ok and not (issecretvalue and issecretvalue(hit)) and hit == true
  end
  local shown = not entry.frame.IsShown or entry.frame:IsShown() == true
  local alt = type(IsAltKeyDown) == "function" and IsAltKeyDown() == true
  entry.frame:EnableMouseWheel(over and shown and alt)
end

Helper.On("MODIFIER_STATE_CHANGED", function()
  for _, key in ipairs(order) do
    SyncWheel(registered[key])
  end
end)

-- Makes a frame draggable and remembers where it was left. With `needsAlt` it only moves while Alt is held,
-- for frames that also take clicks. `...` is its first place: point, relativePoint, x, y.
-- Frames with a title in a feature's `frames` (or `options.title`) show in unlock mode and resize on Alt-scroll.
function Helper.MakeMovable(target, key, needsAlt, ...)
  local title
  for _, name in ipairs(Helper.featureOrder) do
    local frames = Helper.features[name].frames
    if frames and frames[key] then title = frames[key] end
  end
  if not registered[key] then order[#order + 1] = key end
  local entry = { frame = target, title = title, default = { ... }, needsAlt = needsAlt, key = key }
  registered[key] = entry
  target:SetMovable(true)
  target:SetClampedToScreen(true)
  target:EnableMouse(true)
  target:RegisterForDrag("LeftButton")
  target:SetScript("OnDragStart", function(self)
    if not Frames.CanChange(key) then return end
    if not needsAlt or IsAltKeyDown() then
      self.moving = true
      self:StartMoving()
    end
  end)
  target:SetScript("OnDragStop", function(self)
    if self.moving then
      self.moving = nil
      if not (InCombat() and Protected(self)) then
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint(1)
        if point then Frames.Save(key, point, relativePoint, x, y) end
      else
        deferredStop[key] = true
        deferred[key] = true
      end
    end
  end)
  target.ResetPosition = function() Frames.Reset(key) end
  target._rtwMovableEntry = entry
  if title and target.EnableMouseWheel then target:EnableMouseWheel(false) end
  local hook = target.HookScript or target.SetScript
  if not target._rtwMovableHooked then
    target._rtwMovableHooked = true
    if hook then
      hook(target, "OnHide", function(self)
        local cur = self._rtwMovableEntry
        if cur then cur.hovered = false end
        if self.moving then
          self.moving = nil
          if not (InCombat() and Protected(self)) then
            pcall(self.StopMovingOrSizing, self)
          else
            if cur then deferredStop[cur.key] = true; deferred[cur.key] = true end
          end
        end
        if cur and cur.title then SyncWheel(cur) end
      end)
    end
    if title and hook then
      hook(target, "OnEnter", function(self)
        local cur = self._rtwMovableEntry
        if cur then cur.hovered = true; SyncWheel(cur) end
      end)
      hook(target, "OnLeave", function(self)
        local cur = self._rtwMovableEntry
        if cur then cur.hovered = false; SyncWheel(cur) end
      end)
      hook(target, "OnMouseWheel", function(self, delta)
        local cur = self._rtwMovableEntry
        if not cur or not cur.title then return end
        if type(delta) ~= "number" or delta ~= delta or delta == 0 then return end
        if type(IsAltKeyDown) ~= "function" or not IsAltKeyDown() then return end
        if not Frames.CanChange(cur.key) then return end
        Frames.SetScale(cur.key, Frames.Scale(cur.key) + delta * 0.05)
      end)
    end
    -- (the destroy button and the swap button say how to move them in their own first-use tips)
    if title and not OWN_HINTS[key] and target.HookScript then
      target:HookScript("OnShow", function(self)
        local cur = self._rtwMovableEntry
        if not cur or not cur.title or OWN_HINTS[cur.key] then return end
        local shortCmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
        local appTitle = (Helper.APP and Helper.APP.title) or "ReadyToWork"
        Frames.Hint(cur.key, ("%s: %s to move it, Alt-scroll to resize it. %s unlock moves, resizes or resets any %s frame.")
          :format(cur.title, cur.needsAlt and "Alt-drag" or "drag", shortCmd, appTitle))
      end)
    end
  end
  Place(key)
end

-- Puts every registered frame back where it started.
function Helper.ResetPositions()
  for _, key in ipairs(order) do
    if registered[key].title then Frames.Reset(key) end
  end
end

-- A one-line chat hint the first time a frame appears, saying how to move it.
function Frames.Hint(key, text)
  local general = Helper.db and Helper.db.general
  if not general or type(general.hints) ~= "table" or general.hints[key] then return end
  general.hints[key] = true
  Helper.Print(text)
end
