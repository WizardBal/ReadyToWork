-- Shared LootFrame suppression & animation coordinator for FastLoot and AutoOpen.
--
-- Prevents the two modules from fighting over LootFrame:SetAlpha / EnableMouse, always restores
-- LootFrame to alpha 1 (never a captured 0 or mid-fade alpha), and stops Blizzard Forever's
-- ScrollingFlatPanelMixin HideAnim on LOOT_READY so a finishing close animation from a previous
-- loot session cannot fire OnHideAnimFinished -> HideUIPanel(LootFrame) -> CloseLoot() on a new
-- loot session (e.g. when bags are full).

local _, Helper = ...

local LootWindow = {}
Helper.LootWindow = LootWindow

local owners = {}
local hookedFrame, hookedShowAnim

local function Plain(value)
  if issecretvalue and issecretvalue(value) then return nil end
  return value
end

local function Read(func, ...)
  if type(func) ~= "function" then return nil end
  local ok, value = pcall(func, ...)
  if ok then return Plain(value) end
  return nil
end

local function IsEditMode(frame)
  if frame and frame.isInEditMode == true then return true end
  if EditModeManagerFrame and type(EditModeManagerFrame.IsEditModeActive) == "function" then
    return Read(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame) == true
  end
  return false
end

local function RawLootFrame()
  local lf = _G.LootFrame
  if not lf then return nil end
  if lf.IsForbidden and Read(lf.IsForbidden, lf) == true then return nil end
  return lf
end

local function UsableLootFrame()
  local lf = RawLootFrame()
  if not lf then return nil end
  if IsEditMode(lf) then return nil end
  return lf
end

local function StopAnim(anim)
  if type(anim) == "table" or type(anim) == "userdata" then
    if type(anim.Stop) == "function" then
      pcall(anim.Stop, anim)
    end
  end
end

local function EnsureHooks(lf)
  if not lf then return end
  if hookedFrame ~= lf and type(lf.HookScript) == "function" then
    local ok = pcall(lf.HookScript, lf, "OnShow", function(self)
      if next(owners) ~= nil and not (self.IsForbidden and Read(self.IsForbidden, self) == true) then
        if IsEditMode(self) then
          if type(self.SetAlpha) == "function" then pcall(self.SetAlpha, self, 1) end
          if type(self.EnableMouse) == "function" then pcall(self.EnableMouse, self, true) end
        else
          StopAnim(self.HideAnim)
          StopAnim(self.ShowAnim)
          if type(self.SetAlpha) == "function" then pcall(self.SetAlpha, self, 0) end
          if type(self.EnableMouse) == "function" then pcall(self.EnableMouse, self, false) end
        end
      end
    end)
    if ok then hookedFrame = lf end
  end
  local showAnim = lf.ShowAnim
  if showAnim and hookedShowAnim ~= showAnim and type(showAnim.HookScript) == "function" then
    local ok = pcall(showAnim.HookScript, showAnim, "OnPlay", function(anim)
      local frame = UsableLootFrame()
      if frame and next(owners) ~= nil then
        StopAnim(anim)
        if type(frame.SetAlpha) == "function" then pcall(frame.SetAlpha, frame, 0) end
        if type(frame.EnableMouse) == "function" then pcall(frame.EnableMouse, frame, false) end
      end
    end)
    if ok then hookedShowAnim = showAnim end
  end
end

-- Cancels Blizzard Forever's ScrollingFlatPanel HideAnim without firing OnFinished -> HideUIPanel -> CloseLoot().
function LootWindow.CancelHideAnim()
  local lf = UsableLootFrame()
  if not lf then return end
  StopAnim(lf.HideAnim)
end

function LootWindow.IsSuppressed(owner)
  if owner ~= nil then
    return owners[owner] == true
  end
  return next(owners) ~= nil
end

function LootWindow.Suppress(owner)
  local lf = UsableLootFrame()
  if not lf then return false end
  EnsureHooks(lf)
  owners[owner or "default"] = true
  StopAnim(lf.HideAnim)
  StopAnim(lf.ShowAnim)
  if type(lf.SetAlpha) == "function" then pcall(lf.SetAlpha, lf, 0) end
  if type(lf.EnableMouse) == "function" then pcall(lf.EnableMouse, lf, false) end
  return true
end

function LootWindow.Release(owner)
  local key = owner or "default"
  local hadOwner = owners[key] ~= nil
  owners[key] = nil
  if not hadOwner or next(owners) ~= nil then return end
  local lf = RawLootFrame()
  if not lf then return end
  if type(lf.SetAlpha) == "function" then pcall(lf.SetAlpha, lf, 1) end
  if type(lf.EnableMouse) == "function" then pcall(lf.EnableMouse, lf, true) end
end

-- Unconditionally reveals LootFrame (used when items remain, bags are full, BoP confirms, or loot is blocked).
function LootWindow.Reveal()
  for k in pairs(owners) do owners[k] = nil end
  local lf = RawLootFrame()
  if not lf then return end
  StopAnim(lf.HideAnim)
  StopAnim(lf.ShowAnim)
  if type(lf.SetAlpha) == "function" then pcall(lf.SetAlpha, lf, 1) end
  if type(lf.EnableMouse) == "function" then pcall(lf.EnableMouse, lf, true) end
end
