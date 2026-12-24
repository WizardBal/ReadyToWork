-- Unlock mode (/rtw unlock, General > Unlock frames, a feature page's Move button, or its key binding):
-- every ReadyToWork frame on screen gets a labelled outline, shown even while the frame itself is hidden.
-- Drag an outline to move its frame, turn the mouse wheel over it to resize it, right-click it to put it
-- back. Done, Escape, or /rtw unlock again ends it. Alt-drag keeps working on the frames themselves at any
-- time.

local _, Helper = ...
local W, Frames = Helper.Widgets, Helper.Frames
local Unlock = {}
Helper.Unlock = Unlock

local bar, active, previewing, only, stopCallback
local overlays, hiddenTargets = {}, {}
local REST_BG = { .05, .22, .16, .45 }
local REST_BORDER = { .22, .88, .62, .92 }
local HOVER_BG = { .08, .32, .23, .55 }
local HOVER_BORDER = { .42, 1, .76, 1 }

local function SetOverlayHighlight(overlay, hovered)
  local bg = hovered and HOVER_BG or REST_BG
  local border = hovered and HOVER_BORDER or REST_BORDER
  if overlay.bg then W.SetColor(overlay.bg, unpack(bg)) end
  if overlay.border then W.SetColor(overlay.border, unpack(border)) end
end

local function RestoreTarget(name)
  local rec = hiddenTargets[name]
  if not rec then return end
  hiddenTargets[name] = nil
  if rec.frame and rec.frame.SetAlpha then rec.frame:SetAlpha(rec.alpha or 1) end
end

local function RestoreAllTargets()
  for name in pairs(hiddenTargets) do
    RestoreTarget(name)
  end
end

local function HideTarget(name, target)
  local rec = hiddenTargets[name]
  if rec and rec.frame ~= target then
    RestoreTarget(name)
    rec = nil
  end
  if not target or not target.SetAlpha then return end
  if not rec then
    local cur = target.GetAlpha and target:GetAlpha()
    hiddenTargets[name] = {
      frame = target,
      alpha = (type(cur) == "number" and cur > 0) and cur or 1,
    }
  end
  target:SetAlpha(0)
  if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(target) then GameTooltip:Hide() end
end

-- Where a frame is, in its own scale: its saved place or its first place.
local function Anchor(entry)
  local saved = Helper.db.positions[entry.key]
  if type(saved) == "table" and saved[1] then return saved[1], saved[2], saved[3], saved[4] end
  local d = entry.default
  return d[1], d[2], d[3], d[4]
end

local function ParentPoint(relativePoint, pw, ph)
  local px = (relativePoint == "LEFT" or relativePoint == "TOPLEFT" or relativePoint == "BOTTOMLEFT") and 0
    or (relativePoint == "RIGHT" or relativePoint == "TOPRIGHT" or relativePoint == "BOTTOMRIGHT") and pw
    or (pw * 0.5)
  local py = (relativePoint == "BOTTOM" or relativePoint == "BOTTOMLEFT" or relativePoint == "BOTTOMRIGHT") and 0
    or (relativePoint == "TOP" or relativePoint == "TOPLEFT" or relativePoint == "TOPRIGHT") and ph
    or (ph * 0.5)
  return px, py
end

local function SafeTextWidth(fs, fallbackText)
  local str = type(fallbackText) == "string" and fallbackText or ""
  local maxW = math.max(40, math.ceil(#str * 12) + 8)
  local w
  if fs and type(fs.GetUnboundedStringWidth) == "function" then
    local ok, uw = pcall(fs.GetUnboundedStringWidth, fs)
    if ok and not (issecretvalue and issecretvalue(uw)) and (not canaccessvalue or canaccessvalue(uw))
        and type(uw) == "number" and uw == uw and uw > 0 and uw <= maxW then
      w = uw
    end
  end
  if not w and fs and type(fs.GetStringWidth) == "function" then
    local ok, sw = pcall(fs.GetStringWidth, fs)
    if ok and not (issecretvalue and issecretvalue(sw)) and (not canaccessvalue or canaccessvalue(sw))
        and type(sw) == "number" and sw == sw and sw > 0 and sw <= maxW then
      w = sw
    end
  end
  return w or (#str * 6.5)
end

local function Place(overlay)
  local entry = overlay.entry
  local target = entry.frame
  local point, relativePoint, x, y = Anchor(entry)
  local scale = Frames.Scale(entry.key)
  local tw = target.GetWidth and target:GetWidth() or 60
  local th = target.GetHeight and target:GetHeight() or 24
  local tdx, tdy = Frames.CenterOffset(point, tw, th)
  local vw = math.max(1, math.floor(tw * scale + 0.5))
  local vh = math.max(1, math.floor(th * scale + 0.5))
  local ow, oh = math.max(24, vw), math.max(24, vh)
  local ox, oy = (x + tdx) * scale, (y + tdy) * scale
  overlay:SetScale(1)
  overlay:ClearAllPoints()
  overlay:SetPoint("CENTER", UIParent, relativePoint, ox, oy)
  overlay:SetSize(ow, oh)
  overlay.label:SetText(entry.title)
  local sizeText = ("%d%%"):format(math.floor(scale * 100 + 0.5))
  overlay.size:SetText(sizeText)

  local labelW = SafeTextWidth(overlay.label, entry.title)
  local fitsInside = ow >= math.max(110, labelW + 16) and oh >= 34
  if fitsInside then
    if overlay.labelTag then overlay.labelTag:Hide() end
    overlay.label:ClearAllPoints()
    overlay.label:SetJustifyH("CENTER")
    overlay.label:SetPoint("CENTER", overlay.textFrame, "CENTER", 0, 6)
    overlay.size:ClearAllPoints()
    overlay.size:SetJustifyH("CENTER")
    overlay.size:SetPoint("TOP", overlay.label, "BOTTOM", 0, -2)
  else
    local tag = overlay.labelTag
    if tag then
      local sizeW = SafeTextWidth(overlay.size, sizeText)
      local tagW = math.max(64, math.min(260, math.ceil(labelW + sizeW + 22)))
      tag:SetSize(tagW, 18)
      local pw = UIParent and UIParent.GetWidth and UIParent:GetWidth() or 0
      local ph = UIParent and UIParent.GetHeight and UIParent:GetHeight() or 0
      local cx, cy
      if overlay.GetCenter then cx, cy = overlay:GetCenter() end
      local topY = overlay.GetTop and overlay:GetTop() or nil
      if (not cx or not cy) and pw > 0 and ph > 0 then
        local px, py = ParentPoint(relativePoint, pw, ph)
        cx, cy = px + ox, py + oy
      end
      if not topY and cy then topY = cy + oh * 0.5 end
      local tagX, placeBelow = 0, false
      if pw > 0 and ph > 0 and cx and topY then
        local halfTag = tagW * 0.5
        local minCx, maxCx = 6 + halfTag, pw - 6 - halfTag
        local clampedCx = minCx <= maxCx and math.max(minCx, math.min(maxCx, cx)) or (pw * 0.5)
        tagX = clampedCx - cx
        placeBelow = (topY + 26) > ph
      end
      tag:ClearAllPoints()
      if placeBelow then
        tag:SetPoint("TOP", overlay, "BOTTOM", tagX, -4)
      else
        tag:SetPoint("BOTTOM", overlay, "TOP", tagX, 4)
      end
      tag:Show()
      overlay.label:ClearAllPoints()
      overlay.label:SetJustifyH("LEFT")
      overlay.label:SetPoint("LEFT", tag, "LEFT", 8, 0)
      overlay.size:ClearAllPoints()
      overlay.size:SetJustifyH("RIGHT")
      overlay.size:SetPoint("RIGHT", tag, "RIGHT", -8, 0)
    else
      overlay.size:ClearAllPoints()
      overlay.size:SetJustifyH("CENTER")
      overlay.size:SetPoint("CENTER", overlay.textFrame, "CENTER", 0, 0)
    end
  end
end

local function Build(entry)
  local overlay = CreateFrame("Frame", nil, UIParent)
  overlay.entry = entry
  overlay:SetFrameStrata("FULLSCREEN_DIALOG")
  overlay:SetMovable(true)
  overlay:SetClampedToScreen(true)
  overlay:EnableMouse(true)
  overlay:EnableMouseWheel(true)
  overlay:RegisterForDrag("LeftButton")
  overlay.bg, overlay.border = W.Surface(overlay, "md", REST_BG, REST_BORDER)
  local lvl = overlay.GetFrameLevel and overlay:GetFrameLevel()
  overlay.labelTag = CreateFrame("Frame", nil, overlay)
  overlay.labelTag:EnableMouse(false)
  if overlay.labelTag.SetClampedToScreen then overlay.labelTag:SetClampedToScreen(true) end
  if type(lvl) == "number" and overlay.labelTag.SetFrameLevel then overlay.labelTag:SetFrameLevel(lvl + 1) end
  W.Surface(overlay.labelTag, "pill", { .055, .062, .076, .94 }, { .22, .88, .62, .75 })
  overlay.labelTag:Hide()
  local textFrame = CreateFrame("Frame", nil, overlay)
  overlay.textFrame = textFrame
  textFrame:SetAllPoints()
  textFrame:EnableMouse(false)
  if type(lvl) == "number" and textFrame.SetFrameLevel then textFrame:SetFrameLevel(lvl + 2) end
  overlay.label = W.Font(textFrame, "small")
  overlay.label:SetPoint("CENTER", 0, 6)
  overlay.label:SetJustifyH("CENTER")
  overlay.label:SetTextColor(unpack(W.colors.text))
  overlay.label:SetText(entry.title)
  overlay.size = W.Font(textFrame, "micro")
  overlay.size:SetPoint("TOP", overlay.label, "BOTTOM", 0, -2)
  overlay.size:SetJustifyH("CENTER")
  overlay.size:SetTextColor(.35, .96, .70, 1)
  overlay:SetScript("OnDragStart", function(self)
    if not Frames.CanChange(entry.key) then
      Helper.Print(entry.title .. " can be moved after combat.")
      return
    end
    self.moving = true
    self:StartMoving()
  end)
  overlay:SetScript("OnDragStop", function(self)
    if not self.moving then return end
    self.moving = nil
    self:StopMovingOrSizing()
    if not Frames.CanChange(entry.key) then
      Place(self)
      return
    end
    local point, _, relativePoint, ox, oy = self:GetPoint(1)
    if not point then return end
    local scale = Frames.Scale(entry.key)
    local odx, ody = Frames.CenterOffset(point, self.GetWidth and self:GetWidth() or 0, self.GetHeight and self:GetHeight() or 0)
    Frames.Save(entry.key, "CENTER", relativePoint, (ox + odx) / scale, (oy + ody) / scale)
    Helper.RestorePlacement(entry.key)
    Place(self)
  end)
  overlay:SetScript("OnMouseWheel", function(self, delta)
    if not Frames.CanChange(entry.key) then return end
    Frames.SetScale(entry.key, Frames.Scale(entry.key) + delta * 0.05)
    Place(self)
  end)
  overlay:SetScript("OnMouseUp", function(self, mouse)
    if mouse == "RightButton" and Frames.CanChange(entry.key) then
      Frames.Reset(entry.key)
      Place(self)
    end
  end)
  overlay:SetScript("OnEnter", function(self) SetOverlayHighlight(self, true) end)
  overlay:SetScript("OnLeave", function(self) SetOverlayHighlight(self, false) end)
  overlay:SetScript("OnHide", function(self)
    if self.moving then
      self.moving = nil
      self:StopMovingOrSizing()
    end
    SetOverlayHighlight(self, false)
  end)
  overlays[entry.key] = overlay
  return overlay
end

local function BuildBar()
  local unlockBarName = ((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "UnlockBar"
  bar = CreateFrame("Frame", unlockBarName, UIParent)
  bar:SetFrameStrata("FULLSCREEN_DIALOG")
  bar:SetSize(620, 42)
  bar:SetPoint("TOP", UIParent, "TOP", 0, -90)
  W.Shadow(bar, 14, .50)
  W.Surface(bar, "lg", W.colors.window, W.colors.accentBorder, "BACKGROUND", -2)
  bar.text = W.Font(bar, "small")
  bar.text:SetPoint("LEFT", 16, 0)
  bar.text:SetPoint("RIGHT", -168, 0)
  local done = W.Button(bar, "Done", "primary")
  done:SetSize(68, 26); done:SetPoint("RIGHT", -10, 0)
  done:SetScript("OnClick", function() Unlock.Stop() end)
  local reset = W.Button(bar, "Reset all", "danger")
  reset:SetSize(74, 26); reset:SetPoint("RIGHT", done, "LEFT", -6, 0)
  bar.resetBtn = reset
  local function ClearResetConfirm()
    reset.confirmUntil = nil
    reset.confirmToken = (reset.confirmToken or 0) + 1
    reset.label:SetText("Reset all")
  end
  bar.clearResetConfirm = ClearResetConfirm
  reset:SetScript("OnClick", function(self)
    if not (self.confirmUntil and GetTime() <= self.confirmUntil) then
      self.confirmUntil = GetTime() + 4
      local token = (self.confirmToken or 0) + 1
      self.confirmToken = token
      self.label:SetText("Sure?")
      if C_Timer and C_Timer.After then
        C_Timer.After(4, function()
          if self.confirmToken == token then ClearResetConfirm() end
        end)
      end
      return
    end
    ClearResetConfirm()
    for key in pairs(overlays) do
      if overlays[key]:IsShown() and Frames.CanChange(key) then Frames.Reset(key); Place(overlays[key]) end
    end
  end)
  -- Escape ends unlock mode (defer return-to-Settings so CloseSpecialWindows doesn't re-hide it in the same loop).
  bar:SetScript("OnHide", function()
    ClearResetConfirm()
    if active then Unlock.Stop(true) end
  end)
  if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, unlockBarName) end
  bar:Hide()
end

function Unlock.MovableTitles()
  local titles = {}
  for _, entry in pairs(Frames.Movable()) do
    if type(entry.title) == "string" and entry.title ~= "" then
      titles[#titles + 1] = entry.title
    end
  end
  table.sort(titles)
  return titles
end

function Unlock.Preview(show)
  if show then
    if active then return false, 0 end
    previewing = true
    local count = 0
    local movable = Frames.Movable()
    for name, entry in pairs(movable) do
      local overlay = overlays[name] or Build(entry)
      overlay.entry = entry
      SetOverlayHighlight(overlay, false)
      Place(overlay)
      overlay:EnableMouse(false)
      overlay:EnableMouseWheel(false)
      HideTarget(name, entry.frame)
      overlay:Show()
      count = count + 1
    end
    for name, overlay in pairs(overlays) do
      if not movable[name] then overlay:Hide() end
    end
    for name in pairs(hiddenTargets) do
      if not movable[name] then RestoreTarget(name) end
    end
    if count == 0 then
      previewing = false
      RestoreAllTargets()
    end
    return count > 0, count
  end
  if not previewing then return false, 0 end
  previewing = false
  if not active then
    for _, overlay in pairs(overlays) do
      if overlay.EnableMouse then overlay:EnableMouse(false) end
      if overlay.EnableMouseWheel then overlay:EnableMouseWheel(false) end
      overlay:Hide()
    end
    RestoreAllTargets()
  end
  return false, 0
end

function Unlock.Previewing()
  return previewing == true
end

function Unlock.ShowPreviewTooltip(owner, anchor)
  local ok, count = Unlock.Preview(true)
  local titles = Unlock.MovableTitles()
  GameTooltip:SetOwner(owner, anchor or "ANCHOR_BOTTOM")
  GameTooltip:SetText("Move frames", 1, 1, 1)
  if ok and count > 0 and #titles > 0 then
    GameTooltip:AddLine(("Previewing %d frame location%s on screen:"):format(#titles, #titles == 1 and "" or "s"), .22, .88, .62, true)
    for _, title in ipairs(titles) do
      GameTooltip:AddLine("  • " .. title, .92, .94, .98, true)
    end
    GameTooltip:AddLine("Click to drag, scroll to resize, or right-click any frame to reset it.", .78, .82, .88, true)
  else
    local appTitle = (Helper.APP and Helper.APP.title) or "ReadyToWork"
    GameTooltip:AddLine(("No %s movable frames are built yet. Turn on a helper with a movable frame first."):format(appTitle), nil, nil, nil, true)
  end
  GameTooltip:Show()
end

-- Starts unlock mode, for every frame or (with `key`) just that one.
function Unlock.Start(key, onStop)
  if not bar then BuildBar() end
  previewing = false
  only = key
  active = true
  local movables = Frames.Movable()
  for name, ov in pairs(overlays) do
    if not movables[name] then
      ov:Hide()
      RestoreTarget(name)
    end
  end
  local count = 0
  for name, entry in pairs(movables) do
    local overlay = overlays[name] or Build(entry)
    overlay.entry = entry
    if not key or key == name then
      SetOverlayHighlight(overlay, false)
      overlay:EnableMouse(true)
      overlay:EnableMouseWheel(true)
      Place(overlay)
      HideTarget(name, entry.frame)
      overlay:Show()
      count = count + 1
    else
      overlay:Hide()
      RestoreTarget(name)
    end
  end
  if count == 0 then
    active = false
    stopCallback = nil
    RestoreAllTargets()
    if bar then bar:Hide() end
    local appTitle = (Helper.APP and Helper.APP.title) or "ReadyToWork"
    Helper.Print(key and "That frame hasn't been made yet: switch its helper on first." or ("No %s frames to move yet."):format(appTitle))
    return false
  end
  stopCallback = type(onStop) == "function" and onStop or nil
  bar.text:SetText(key and ("Moving %s: drag to move · mouse wheel resizes · right-click resets"):format(Frames.Movable()[key].title:lower())
    or "Edit Mode: drag outlines to move · mouse wheel resizes · right-click resets")
  if bar.clearResetConfirm then bar.clearResetConfirm() end
  bar:Show()
  return true
end

function Unlock.Stop(fromEscape)
  active = false
  previewing = false
  for _, overlay in pairs(overlays) do
    if overlay.EnableMouse then overlay:EnableMouse(false) end
    if overlay.EnableMouseWheel then overlay:EnableMouseWheel(false) end
    overlay:Hide()
  end
  RestoreAllTargets()
  if bar and bar.clearResetConfirm then bar.clearResetConfirm() end
  if bar and bar:IsShown() then bar:Hide() end
  local cb = stopCallback
  stopCallback = nil
  if cb then
    if fromEscape and C_Timer and C_Timer.After then
      C_Timer.After(0, function() pcall(cb) end)
    else
      pcall(cb)
    end
  end
end

function Unlock.Active()
  return active == true, only
end

Helper.commands.unlock = function()
  if active then Unlock.Stop() else Unlock.Start() end
end
do
  local shortCmd = (Helper.APP and Helper.APP.shortCmd) or "/rtw"
  local appTitle = (Helper.APP and Helper.APP.title) or "ReadyToWork"
  Helper.help[#Helper.help + 1] = shortCmd .. " unlock - move, resize or reset " .. appTitle .. "'s frames"
end
