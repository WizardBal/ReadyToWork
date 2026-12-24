-- Bar profiles on screen (the profiles themselves are in BarLayouts.lua):
--   * ReadyToWork's own small box for naming a profile (save, rename) and confirming a delete. It is not one of
--     Blizzard's shared popups, which can be blocked for the game's own use after an addon shows one.
--   * The swap button, shown only if you switch it on: click it and your profiles fan out, the ones saved in
--     the spec you are in first, then your other spec's; click one to load it, right-click one to copy, rename
--     or delete it, or click the last tile to save your bars as a new profile. Once you change the bars after
--     loading a profile, a tile above that one puts your changes into it (the profile loaded on this spec only,
--     whichever spec it was saved in). Alt-drag moves it; right-click opens bar profile settings. Like the destroy button's
--     fan, it folds away once the mouse has left it for 2 seconds. Each fan remembers the spec it was opened
--     in: after a spec switch it closes, and a tile can't load onto the other spec.
local _, Helper = ...

local TILE_WIDTH, TILE_HEIGHT, TILE_GAP = 204, 28, 5
local OPEN_TIME, STAGGER = 0.16, 0.025   -- how the fan spreads out (as the destroy button's)
local AWAY_SECONDS = 2                   -- the fan folds when the mouse has left it this long
local MAX_TILES = 16                     -- the rest are in the menu
local RESPEC_MAX_PROFILES = 6
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local CHECK = "|TInterface\\Buttons\\UI-CheckBox-Check:14:14|t"

local UI = {}
Helper.BarUI = UI
local Bars, settings
local box, respecCard
local button, fan, tiles = nil, nil, {}
local tileMenu
local RefreshRespecCard
local fanOpen, openedAt, awaySince, fanSettled, fanSpec, shownTiles = false, 0, nil, true, nil, 0

local function Capital(text)
  return text:sub(1, 1):upper() .. text:sub(2)
end

-- The name box ------------------------------------------------------------------------------------------------

local function Accept()
  if not box.accept then
    box:Hide()
    return
  end
  local input=box.Input:IsShown() and box.Input:GetText() or nil
  local ok,problem
  if Helper.ApplyEditorAction then
    ok,problem=Helper.ApplyEditorAction("barProfiles",box.OK:GetText().." profile",function() return box.accept(input) end,true)
  else ok,problem=box.accept(input) end
  if ok then
    box:Hide()
    if Helper.RefreshSettings then Helper.RefreshSettings("Bar profiles") end
  else
    box.Error:SetText(problem and (Capital(problem) .. ".") or "")
  end
end

local DIALOG_STRATA = "FULLSCREEN_DIALOG"

local function BuildBox()
  local W = Helper.Widgets
  local framePrefix = (Helper.APP and Helper.APP.framePrefix) or "ReadyToWork"
  local boxName = framePrefix .. "BarProfileBox"
  if W then
    box = CreateFrame("Frame", boxName, UIParent)
    box:SetSize(376, 144)
    box:SetFrameStrata(DIALOG_STRATA)
    box:SetToplevel(true)
    Helper.MakeMovable(box, "barProfileBox", false, "TOP", "TOP", 0, -170)
    W.Shadow(box, 16, .52)
    box.bg, box.border = W.Surface(box, "lg", W.colors.window, W.colors.borderStrong)
    W.TopSheen(box, .03)
    box.Title = W.Font(box, "heading")
    box.Title:SetPoint("TOP", 0, -16)
    box.Title:SetWidth(340)
    box.Title:SetJustifyH("CENTER")
    box.Input = W.Input(box, nil, "Profile name...")
    if box.Input.searchIcon then box.Input.searchIcon:Hide() end
    box.Input:SetTextInsets(10, 24, 0, 0)
    if box.Input.hint then
      box.Input.hint:ClearAllPoints()
      box.Input.hint:SetPoint("LEFT", 10, 0)
      box.Input.hint:SetPoint("RIGHT", -10, 0)
    end
    box.Input:SetSize(284, 28)
    box.Input:SetPoint("TOP", box.Title, "BOTTOM", 0, -12)
    box.Input:SetMaxLetters(Bars.NAME_LIMIT)
    box.Input:SetScript("OnEnterPressed", Accept)
    box.Input:SetScript("OnEscapePressed", function() box:Hide() end)
    box.Input:HookScript("OnTextChanged", function() box.Error:SetText("") end)
    box.Input.onClear = function() box.Error:SetText("") end
    box.Error = W.Font(box, "small")
    box.Error:SetTextColor(unpack(W.colors.danger))
    box.Error:SetPoint("BOTTOM", 0, 46)
    box.Error:SetWidth(340)
    box.Error:SetJustifyH("CENTER")
    box.OK = W.Button(box, "OK", "primary")
    box.OK:SetSize(124, 26)
    box.OK:SetPoint("BOTTOMRIGHT", box, "BOTTOM", -6, 14)
    box.OK.SetText = function(self, t) self.label:SetText(t) end
    box.OK.GetText = function(self) return self.label:GetText() end
    box.OK:SetScript("OnClick", Accept)
    box.Cancel = W.Button(box, CANCEL or "Cancel")
    box.Cancel:SetSize(124, 26)
    box.Cancel:SetPoint("BOTTOMLEFT", box, "BOTTOM", 6, 14)
    box.Cancel:SetScript("OnClick", function() box:Hide() end)
  else
    box = CreateFrame("Frame", boxName, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    box:SetSize(360, 132)
    box:SetFrameStrata(DIALOG_STRATA)
    box:SetToplevel(true)
    Helper.MakeMovable(box, "barProfileBox", false, "TOP", "TOP", 0, -170)
    if box.SetBackdrop then
      box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 14, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
      box:SetBackdropColor(0.05, 0.05, 0.08, 0.95)
    end
    box.Title = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    box.Title:SetPoint("TOP", 0, -14)
    box.Title:SetWidth(330)
    box.Input = CreateFrame("EditBox", nil, box, "InputBoxTemplate")
    box.Input:SetSize(260, 20)
    box.Input:SetPoint("TOP", box.Title, "BOTTOM", 0, -10)
    box.Input:SetAutoFocus(false)
    box.Input:SetMaxLetters(Bars.NAME_LIMIT)
    box.Input:SetScript("OnEnterPressed", Accept)
    box.Input:SetScript("OnEscapePressed", function() box:Hide() end)
    box.Input:SetScript("OnTextChanged", function() box.Error:SetText("") end)
    box.Error = box:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
    box.Error:SetPoint("BOTTOM", 0, 40)
    box.Error:SetWidth(330)
    box.OK = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    box.OK:SetSize(120, 22)
    box.OK:SetPoint("BOTTOMRIGHT", box, "BOTTOM", -6, 12)
    box.OK:SetScript("OnClick", Accept)
    box.Cancel = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
    box.Cancel:SetSize(120, 22)
    box.Cancel:SetPoint("BOTTOMLEFT", box, "BOTTOM", 6, 12)
    box.Cancel:SetText(CANCEL or "Cancel")
    box.Cancel:SetScript("OnClick", function() box:Hide() end)
  end
  local onBoxHide = function(self)
    if self.moving then
      self.moving = nil
      pcall(self.StopMovingOrSizing, self)
    end
    box.accept = nil
    box.Input:ClearFocus()
    if self._openedOverSettings then
      self._openedOverSettings = nil
      local closedAt = type(GetTime) == "function" and GetTime() or 0
      if C_Timer and C_Timer.After then
        C_Timer.After(0, function()
          local sw = (type(getfenv) == "function" and getfenv(1) or _G)[((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "SettingsWindow"]
          if sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
            if Helper.OpenSettings then Helper.OpenSettings() end
          end
        end)
      end
    end
  end
  if box.HookScript then
    box:HookScript("OnHide", onBoxHide)
  else
    box:SetScript("OnHide", onBoxHide)
  end
  box:Hide()
  if type(UISpecialFrames) == "table" then
    table.insert(UISpecialFrames, boxName)   -- Escape closes it
  end
end

-- `default` text shows the name field (nil: a yes/no question). `accept(name)` returns true, or false and why.
local function Ask(title, okText, default, accept)
  if not box then
    BuildBox()
  end
  local W = Helper.Widgets
  box.Title:SetText(title)
  -- (a long question, as an update's, makes the box taller rather than running under its buttons)
  local height = box.Title.GetStringHeight and box.Title:GetStringHeight()
  if W and box.OK.bg then
    box:SetHeight(math.max(144, (type(height) == "number" and height or 0) + (default and 128 or 96)))
    W.Style(box.OK, okText == "Delete" and "danger" or "primary")
  else
    box:SetHeight(math.max(132, (type(height) == "number" and height or 0) + (default and 118 or 88)))
  end
  box.OK:SetText(okText)
  box.Error:SetText("")
  box.accept = accept
  local sw = (type(getfenv) == "function" and getfenv(1) or _G)[((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "SettingsWindow"]
  box._openedOverSettings = (sw and sw:IsShown()) == true
  box:SetFrameStrata(DIALOG_STRATA)
  box:Show()
  box:Raise()
  if default then
    box.Input:Show()
    box.Input:SetText(default)
    box.Input:SetFocus()
    box.Input:HighlightText()
  else
    box.Input:Hide()
  end
end

function UI.IsAsking()
  return box ~= nil and box:IsShown()
end

-- Save the bars of the spec you are in now (the box remembers it) as a new profile.
function UI.AskSaveNew()
  local spec = Bars.ActiveSpec()
  if not spec then
    Helper.Print("Can't tell which spec is active; nothing saved.")
    return
  end
  local own, other = Bars.Profiles(spec)
  local number = #own + #other + 1
  while Bars.Exists("Profile " .. number) do
    number = number + 1
  end
  Ask(("Save your %s action bars as a new profile, named:"):format(Bars.SpecName(spec)), "Save", "Profile " .. number,
    function(name) return Bars.SaveNew(name, spec) end)
end

function UI.AskRename(name)
  local current = Bars.Exists(name)
  if not current then
    Helper.Print(('There is no profile named "%s".'):format(tostring(name)))
    return
  end
  Ask(('Rename the profile "%s" to:'):format(current), "Rename", current,
    function(new) return Bars.Rename(current, new) end)
end

function UI.AskCopy(name)
  local current = Bars.Exists(name)
  if not current then
    Helper.Print(('There is no profile named "%s".'):format(tostring(name)))
    return
  end
  local defaultName
  for number = 1, 99 do
    local tail = " (copy)" .. (number > 1 and (" " .. number) or "")
    local candidate = current:sub(1, Bars.NAME_LIMIT - #tail) .. tail
    if not Bars.Exists(candidate) then
      defaultName = candidate
      break
    end
  end
  Ask(('Save a copy of "%s" as:'):format(current), "Copy", defaultName or current,
    function(new) return Bars.Copy(current, new) end)
end

function UI.AskDelete(name)
  local current = Bars.Exists(name)
  if not current then
    Helper.Print(name == "" and (((Helper.APP and Helper.APP.shortCmd) or "/rtw") .. " bars delete Name") or ('There is no profile named "%s".'):format(tostring(name)))
    return
  end
  Ask(('Delete the profile "%s"? Your bars stay as they are; only the saved profile goes.'):format(current), "Delete",
    nil, function() return Bars.Delete(current) end)
end

-- The swap button and its fan ---------------------------------------------------------------------------------

local function ButtonScale()
  local s = button and button.GetScale and button:GetScale()
  if type(s) == "number" and s > 0 then return s end
  return Helper.Frames and Helper.Frames.Scale and Helper.Frames.Scale("barProfiles") or 1
end

local function CenterInParent(frame)
  if not (frame and frame.GetCenter) then return end
  local x, y = frame:GetCenter()
  if not (x and y) then return end
  local fs = frame.GetEffectiveScale and frame:GetEffectiveScale()
  local ps = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()
  if type(fs) == "number" and fs > 0 and type(ps) == "number" and ps > 0 then
    local ratio = fs / ps
    return x * ratio, y * ratio
  end
  local scale = frame.GetScale and frame:GetScale()
  scale = type(scale) == "number" and scale > 0 and scale or 1
  return x * scale, y * scale
end

local function SyncFanScale()
  if fan and fan.SetScale then
    fan:SetScale(ButtonScale())
  end
end

-- Tiles stack up from a button in the lower half of the screen, down from one in the upper half.
local function Direction()
  local _, y = CenterInParent(button)
  local height = UIParent:GetHeight()
  if y and height and y > height / 2 then
    return -1
  end
  return 1
end

local function TooltipAnchor(owner, horizontalFan)
  local x, y = CenterInParent(owner)
  local w, h = UIParent and UIParent.GetWidth and UIParent:GetWidth(), UIParent and UIParent.GetHeight and UIParent:GetHeight()
  if horizontalFan then
    return (y and h and y > h / 2) and "ANCHOR_BOTTOM" or "ANCHOR_TOP"
  end
  return (x and w and x < w / 2) and "ANCHOR_RIGHT" or "ANCHOR_LEFT"
end

local function ShowTileTooltip(tile)
  local entry = tile.entry
  if not entry then
    return
  end
  local horiz = settings.direction == "left" or settings.direction == "right"
  GameTooltip:SetOwner(tile, TooltipAnchor(tile, horiz))
  if entry.more then
    GameTooltip:SetText("More profiles")
    GameTooltip:AddLine(("Click: show page %d of %d."):format(entry.page % entry.pages + 1, entry.pages), 1, 1, 1, true)
  elseif entry.save then
    GameTooltip:SetText("New profile")
    GameTooltip:AddLine(("Click: name and save your %s bars as they are now."):format(Bars.SpecName(fanSpec)), 1, 1, 1, true)
  elseif entry.update then
    GameTooltip:SetText(('Update "%s"'):format(entry.name))
    GameTooltip:AddLine(("Click: put the %d slot%s you changed since loading it into the profile."):format(entry.count or 0,
      entry.count == 1 and "" or "s"), 1, 1, 1, true)
    GameTooltip:AddLine("The rest of the profile stays as saved. Only the profile loaded on this spec can be updated.",
      0.6, 0.6, 0.6, true)
  else
    GameTooltip:SetText(entry.name)
    GameTooltip:AddLine(("Saved %s in %s."):format(entry.at and date("%d %b %H:%M", entry.at) or "?",
      Bars.SpecName(entry.spec)), 1, 1, 1)
    GameTooltip:AddLine(("Click: load it onto %s."):format(Bars.SpecName(fanSpec)), 0.4, 1, 0.4, true)
    if entry.spec ~= fanSpec then
      GameTooltip:AddLine("It was saved in your other spec.", 1, 0.82, 0, true)
    end
    GameTooltip:AddLine("Right-click: copy, rename, or delete.", 0.6, 0.6, 0.6)
  end
  GameTooltip:Show()
end

local function OpenTileMenu(profileName)
  if type(InCombatLockdown) == "function" and InCombatLockdown() then
    return
  end
  if not MenuUtil and C_AddOns and C_AddOns.LoadAddOn then
    pcall(C_AddOns.LoadAddOn, "Blizzard_Menu")
  end
  if not (MenuUtil and MenuUtil.CreateContextMenu) then
    return
  end
  tileMenu = MenuUtil.CreateContextMenu(fan or UIParent, function(_, root)
    if root.AddMenuReleasedCallback then
      root:AddMenuReleasedCallback(function(released)
        if released == tileMenu then tileMenu = nil end
      end)
    end
    if root.SetMinimumWidth then root:SetMinimumWidth(160) end
    root:CreateButton("Create a copy", function()
      UI.CloseFan()
      UI.AskCopy(profileName)
    end)
    root:CreateButton("Rename", function()
      UI.CloseFan()
      UI.AskRename(profileName)
    end)
    root:CreateButton("Delete", function()
      UI.CloseFan()
      UI.AskDelete(profileName)
    end)
  end)
end

local fanPage                         -- the fan's page when there are more profiles than tiles
local FillFan, PlaceTiles

local function TileFor(index)
  local tile = tiles[index]
  if tile then
    return tile
  end
  local W = Helper.Widgets
  tile = CreateFrame("Button", nil, fan)
  tile:SetSize(TILE_WIDTH, TILE_HEIGHT)
  tile:SetFrameStrata("DIALOG")
  if W then
    W.Shadow(tile, 8, .36)
    tile.bg, tile.border = W.Surface(tile, "md", W.colors.window, W.colors.borderStrong)
    W.Highlight(tile, "md")
    tile.Edge = tile:CreateTexture(nil, "ARTWORK")
    tile.Edge:SetPoint("TOPLEFT", 4, -5)
    tile.Edge:SetPoint("BOTTOMLEFT", 4, 5)
    tile.Edge:SetWidth(3)
    tile.Text = W.Font(tile, "body")
    tile.Text:SetPoint("LEFT", 12, 0)
    tile.Text:SetPoint("RIGHT", -8, 0)
    tile.Text:SetJustifyH("LEFT")
    tile.Text:SetWordWrap(false)
  else
    local background = tile:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints()
    background:SetColorTexture(0.05, 0.06, 0.1, 0.92)
    tile.Edge = tile:CreateTexture(nil, "BORDER")
    tile.Edge:SetPoint("TOPLEFT")
    tile.Edge:SetPoint("BOTTOMLEFT")
    tile.Edge:SetWidth(3)
    tile.Text = tile:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    tile.Text:SetPoint("LEFT", 9, 0)
    tile.Text:SetPoint("RIGHT", -6, 0)
    tile.Text:SetJustifyH("LEFT")
    tile.Text:SetWordWrap(false)
    local highlight = tile:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(0.3, 0.55, 1, 0.25)
  end
  tile:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  tile:SetScript("OnClick", function(self, mouse)
    local entry, spec = self.entry, fanSpec
    if not entry then
      return
    end
    if mouse == "RightButton" then
      if not entry.more and not entry.save and not entry.update then
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
          GameTooltip:Hide()
        end
        OpenTileMenu(entry.name)
      end
      return
    end
    if entry.more then
      -- (the next page, without closing the fan)
      fanPage = entry.page % entry.pages + 1
      FillFan()
      PlaceTiles(math.huge)
      fanSettled = true
      return
    end
    UI.CloseFan()
    if entry.save then
      UI.AskSaveNew()
    elseif entry.update then
      Bars.UpdateActive(spec, entry.name)
    else
      Bars.Load(entry.key, spec)
    end
  end)
  tile:SetScript("OnEnter", ShowTileTooltip)
  tile:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  tiles[index] = tile
  return tile
end

FillFan = function()
  fanSpec = Bars.ActiveSpec()
  if not fanSpec then
    for index = 1, #tiles do
      if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(tiles[index]) then GameTooltip:Hide() end
      tiles[index].entry = nil
      tiles[index]:Hide()
    end
    shownTiles = 0
    fanSettled = true
    return
  end
  local own, other = Bars.Profiles(fanSpec)
  local entries = {}
  for _, entry in ipairs(own) do entries[#entries + 1] = entry end
  for _, entry in ipairs(other) do entries[#entries + 1] = entry end
  local updatable, count = nil, nil
  if fanSpec then
    updatable, count = Bars.Updatable(fanSpec)
  end
  if count == 0 then
    updatable = nil   -- (only changes it keeps as saved: the tooltip and the menu say why)
  end
  -- More profiles than tiles: pages, with a "More" tile (before 1.30 the extra profiles were silently left out,
  -- the loaded one among them). The fan opens on the page holding the loaded profile.
  local actions = updatable and 2 or 1
  local room = MAX_TILES - actions
  if #entries > room then
    local perPage = room - 1
    local pages = math.ceil(#entries / perPage)
    if not fanPage then
      fanPage = 1
      for index, entry in ipairs(entries) do
        if entry.active then fanPage = math.ceil(index / perPage) end
      end
    end
    fanPage = math.max(1, math.min(fanPage, pages))
    local first = (fanPage - 1) * perPage + 1
    local shown = {}
    for index = first, math.min(#entries, first + perPage - 1) do
      shown[#shown + 1] = entries[index]
    end
    entries = shown
    entries[#entries + 1] = { more = true, page = fanPage, pages = pages }
  end
  if updatable then
    entries[#entries + 1] = { update = true, name = updatable, count = count }
  end
  entries[#entries + 1] = { save = true }
  for index, entry in ipairs(entries) do
    local tile = TileFor(index)
    tile.entry = entry
    if entry.more then
      tile.Text:SetText(("|cffc0c0c0More profiles (page %d of %d)|r"):format(entry.page, entry.pages))
      tile.Edge:SetColorTexture(0.7, 0.7, 0.7, 0.9)
    elseif entry.save then
      tile.Text:SetText("|cff80c0ff+ Save as new profile|r")
      tile.Edge:SetColorTexture(0.3, 0.55, 1, 0.9)
    elseif entry.update then
      tile.Text:SetText(('|cffffd200Update "%s" with your changes|r'):format(entry.name))
      tile.Edge:SetColorTexture(1, 0.82, 0, 0.9)
    else
      local text = (entry.active and (CHECK .. " ") or "") .. entry.name
      if entry.spec ~= fanSpec then
        text = text .. "  |cff999999(" .. Bars.SpecName(entry.spec) .. ")|r"
      end
      tile.Text:SetText(text)
      if entry.spec == fanSpec then
        tile.Edge:SetColorTexture(0.25, 0.8, 0.35, 0.9)
      else
        tile.Edge:SetColorTexture(0.55, 0.55, 0.55, 0.9)
      end
    end
    tile:Show()
  end
  for index = #entries + 1, #tiles do
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(tiles[index]) then GameTooltip:Hide() end
    tiles[index].entry = nil
    tiles[index]:Hide()
  end
  shownTiles = #entries
  fanSettled = false
end

-- Puts each tile where it belongs `elapsed` seconds into opening.
PlaceTiles = function(elapsed)
  local direction = Direction()
  local moving = false
  for index = 1, shownTiles do
    local tile = tiles[index]
    local progress = math.max(0, math.min(1, (elapsed - (index - 1) * STAGGER) / OPEN_TIME))
    if progress < 1 then
      moving = true
    end
    local eased = 1 - (1 - progress) ^ 3
    local offset = (button:GetHeight() / 2 + 6 + TILE_HEIGHT / 2 + (index - 1) * (TILE_HEIGHT + TILE_GAP)) * eased
    tile:ClearAllPoints()
    local dir=settings.direction
    if dir=="left" or dir=="right" then
      local dx=(button:GetWidth()/2+6+TILE_WIDTH/2)*eased
      local dy=((index-1)*(TILE_HEIGHT+TILE_GAP))*eased*direction
      tile:SetPoint("CENTER",button,"CENTER",dir=="left" and -dx or dx,dy)
    else
      tile:SetPoint("CENTER",button,"CENTER",0,(dir=="up" and 1 or dir=="down" and -1 or direction)*offset)
    end
    tile:SetAlpha(eased)
  end
  return moving
end

function UI.CloseFan()
  if not fanOpen then
    return
  end
  fanOpen = false
  if tileMenu then
    local openMenu = tileMenu
    tileMenu = nil
    if type(openMenu) == "table" and type(openMenu.Close) == "function" then
      pcall(openMenu.Close, openMenu)
    elseif Menu and Menu.GetManager then
      local manager = Menu.GetManager()
      if manager and type(manager.CloseMenu) == "function" then
        pcall(manager.CloseMenu, manager, openMenu)
      end
    end
  end
  fan:Hide()
  for _, tile in ipairs(tiles) do
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(tile) then
      GameTooltip:Hide()
    end
    tile.entry = nil
    tile:Hide()
  end
end

function UI.OpenFan()
  if fanOpen or not button or not button:IsShown() then
    return
  end
  if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(button) then
    GameTooltip:Hide()
  end
  SyncFanScale()
  fanOpen = true
  openedAt, awaySince = GetTime(), nil
  fanPage = nil
  FillFan()
  PlaceTiles(0)
  fan:Show()
end

function UI.IsFanOpen()
  return fanOpen
end

-- Spreads the tiles out, then watches for the mouse to leave.
local function FanUpdate()
  local fs = fan and fan.GetScale and fan:GetScale()
  if type(fs) == "number" and math.abs(fs - ButtonScale()) > 1e-4 then
    SyncFanScale()
    fanSettled = false
  end
  local now = GetTime()
  if not fanSettled then
    fanSettled = not PlaceTiles(now - openedAt)
  end
  local over = button:IsMouseOver()
  for index = 1, shownTiles do
    over = over or tiles[index]:IsMouseOver()
  end
  if tileMenu then
    local manager = Menu and Menu.GetManager and Menu.GetManager()
    if not manager or not manager.GetOpenMenu or manager:GetOpenMenu() == tileMenu then
      over = true
    else
      tileMenu = nil
    end
  end
  if over then
    awaySince = nil
  else
    awaySince = awaySince or now
    if now - awaySince > AWAY_SECONDS then
      UI.CloseFan()
    end
  end
end

local function ShowButtonTooltip(self)
  if fanOpen then
    return
  end
  local spec = Bars.ActiveSpec()
  local name = spec and Bars.ActiveName(spec)
  GameTooltip:SetOwner(self, TooltipAnchor(self, false))
  GameTooltip:SetText("Bar profiles")
  if name then
    GameTooltip:AddLine(("On %s: %s"):format(Bars.SpecName(spec), name), 1, 1, 1, true)
    local _, count = Bars.Updatable(spec)
    if count and count > 0 then
      GameTooltip:AddLine(("You have changed %d slot%s since: the fan can update it."):format(count,
        count == 1 and "" or "s"), 1, 0.82, 0, true)
    end
    local pending = Bars.PendingSpells and Bars.PendingSpells(spec)
    if pending and #pending > 0 then
      local shown = {}
      for index = 1, math.min(#pending, 4) do
        shown[index] = pending[index].label
      end
      local suffix = #pending > 4 and (", +" .. (#pending - 4) .. " more") or ""
      GameTooltip:AddLine(("Waiting to place once learned: %s%s."):format(table.concat(shown, ", "), suffix),
        0.45, 0.85, 1, true)
    end
  elseif spec then
    GameTooltip:AddLine(("No profile loaded on %s yet."):format(Bars.SpecName(spec)), 1, 1, 1, true)
  end
  GameTooltip:AddLine("Click: choose a profile to load.", 1, 1, 1)
  GameTooltip:AddLine("Right-click: bar profile settings.", 0.6, 0.6, 0.6)
  GameTooltip:AddLine("Alt-drag: move · Alt-scroll: resize.", 0.6, 0.6, 0.6)
  GameTooltip:Show()
end

local function BuildButton()
  if button then return end
  local W = Helper.Widgets
  button = CreateFrame("Button", ((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "BarProfilesButton", UIParent)
  button:SetFrameStrata("MEDIUM")
  button:Hide()
  if W then
    button:SetSize(40, 40)
    W.Shadow(button, 10, .42)
    button.bg, button.border = W.Surface(button, "md", W.colors.window, { .32, .62, .96, .58 })
    button.Icon = W.Icon(button, ICON, 30)
    button.Icon:SetPoint("CENTER")
    button.Name = W.Font(button, "small")
    button.Name:SetTextColor(unpack(W.colors.text))
    button.Name:SetPoint("TOP", button, "BOTTOM", 0, -5)
    button.Name:SetWidth(150)
    button.Name:SetJustifyH("CENTER")
    button.Name:SetWordWrap(false)
    W.Highlight(button, "md")
  else
    button:SetSize(36, 36)
    local border = button:CreateTexture(nil, "BACKGROUND")
    border:SetPoint("TOPLEFT", -2, 2)
    border:SetPoint("BOTTOMRIGHT", 2, -2)
    border:SetColorTexture(0.2, 0.45, 0.9, 0.9)
    button.Icon = button:CreateTexture(nil, "ARTWORK")
    button.Icon:SetAllPoints()
    button.Icon:SetTexture(ICON)
    button.Icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    button.Name = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    button.Name:SetPoint("TOP", button, "BOTTOM", 0, -4)
    button.Name:SetWidth(140)
    button.Name:SetWordWrap(false)
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1, 1, 1, 0.18)
  end
  button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  button:SetScript("OnClick", function(_, mouse)
    if IsAltKeyDown() then
      return -- Alt is for dragging
    end
    if mouse == "RightButton" then
      if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(button) then
        GameTooltip:Hide()
      end
      UI.CloseFan()
      Helper.OpenFeatureSettings("Bar profiles")
    elseif fanOpen then
      UI.CloseFan()
    else
      UI.OpenFan()
    end
  end)
  button:SetScript("OnEnter", ShowButtonTooltip)
  button:SetScript("OnLeave", function(self)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
  end)
  Helper.MakeMovable(button, "barProfiles", true, "BOTTOM", "BOTTOM", 355, 155)

  fan = CreateFrame("Frame", nil, UIParent)
  fan:Hide()
  fan:SetScript("OnUpdate", FanUpdate)
  SyncFanScale()
  if Helper.Frames and Helper.Frames.OnPlace then
    Helper.Frames.OnPlace("barProfiles", function()
      SyncFanScale()
      if fanOpen then
        PlaceTiles(GetTime() - openedAt)
      end
    end)
  end
end

-- Unobtrusive respec card: appears when a talent wipe or server reset auto-creates a new profile ----------

local function MakeCardButton(parent, width, height, text, style)
  local W = Helper.Widgets
  local btn
  if W then
    btn = W.Button(parent, text or "", style)
    btn:SetSize(width, height)
    btn.SetText = function(self, t) self.label:SetText(t) end
    btn.GetText = function(self) return self.label:GetText() end
    btn.label:ClearAllPoints()
    btn.label:SetPoint("LEFT", 8, 0)
    btn.label:SetPoint("RIGHT", -8, 0)
    btn.label:SetJustifyH("CENTER")
    if btn.label.SetWordWrap then btn.label:SetWordWrap(false) end
  else
    btn = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    btn:SetSize(width, height)
    if text then btn:SetText(text) end
  end
  return btn
end

local function BuildRespecCard()
  if respecCard then return end
  local W = Helper.Widgets
  local card = CreateFrame("Frame", ((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "BarRespecCard", UIParent,
    (not W and BackdropTemplateMixin) and "BackdropTemplate" or nil)
  card:SetSize(304, 150)
  card:SetFrameStrata("DIALOG")
  card:SetToplevel(true)
  card:SetMovable(true)
  card:SetClampedToScreen(true)
  card:EnableMouse(true)
  card:RegisterForDrag("LeftButton")
  card:SetScript("OnDragStart", function(self)
    self.moving = true
    self:StartMoving()
  end)
  card:SetScript("OnDragStop", function(self)
    if self.moving then
      self.moving = nil
      self:StopMovingOrSizing()
    end
  end)
  card:SetScript("OnHide", function(self)
    if self.moving then
      self.moving = nil
      pcall(self.StopMovingOrSizing, self)
    end
  end)
  card:SetPoint("TOP", UIParent, "TOP", 0, -96)

  card.Close = CreateFrame("Button", nil, card)
  card.Close:SetSize(20, 20)
  card.Close:SetPoint("TOPRIGHT", -10, -10)
  card.Close:SetScript("OnClick", function()
    Bars.ClearRespec()
    card:Hide()
  end)

  if W then
    W.Shadow(card, 14, .48)
    card.bg, card.border = W.Surface(card, "lg", W.colors.window, W.colors.accentBorder)
    W.TopSheen(card, .03)
    local setDot, dot = W.Dot(card)
    dot:SetPoint("TOPLEFT", 14, -15)
    setDot(true)
    local closeGlyph = W.Glyph(card.Close, "icon_close.png", 10, W.colors.dim)
    closeGlyph:SetPoint("CENTER")
    card.Title = W.Font(card, "heading")
    card.Title:SetPoint("LEFT", dot, "RIGHT", 6, 0)
    card.Title:SetPoint("RIGHT", card.Close, "LEFT", -6, 0)
    card.Subtitle = W.Font(card, "small")
    card.Subtitle:SetPoint("TOPLEFT", 14, -34)
    card.Subtitle:SetWidth(276)
    if card.Subtitle.SetWordWrap then card.Subtitle:SetWordWrap(true) end
    card.Hint = W.Font(card, "dim")
    card.Hint:SetWidth(276)
    if card.Hint.SetWordWrap then card.Hint:SetWordWrap(true) end
  else
    if card.SetBackdrop then
      card:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 14, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
      card:SetBackdropColor(0.05, 0.05, 0.08, 0.95)
    end
    local closeText = card.Close:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    closeText:SetPoint("CENTER")
    closeText:SetText("x")
    card.Title = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    card.Title:SetPoint("TOPLEFT", 14, -12)
    card.Title:SetPoint("TOPRIGHT", card.Close, "TOPLEFT", -6, -2)
    card.Subtitle = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    card.Subtitle:SetPoint("TOPLEFT", 14, -32)
    card.Subtitle:SetWidth(276)
    card.Hint = card:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    card.Hint:SetWidth(276)
  end

  card.ProfileButtons = {}
  for i = 1, RESPEC_MAX_PROFILES do
    local pbtn = MakeCardButton(card, 134, 24, "", nil)
    pbtn:Hide()
    pbtn:SetScript("OnClick", function(self)
      if self.profileKey and self.targetSpec then
        Bars.FinishRespecLoad(self.profileKey, self.targetSpec)
      end
    end)
    card.ProfileButtons[i] = pbtn
  end

  card.NewBtn = MakeCardButton(card, 276, 26, "+ Name new profile", "primary")
  card.NewBtn:SetScript("OnClick", function()
    local session = Bars.RespecState()
    if not session then
      card:Hide()
      return
    end
    Ask(('Name your new profile (replaces "%s"):'):format(session.newName), "Save", "",
      function(name) return Bars.FinishRespecRename(name) end)
  end)

  card:Hide()
  respecCard = card
end

RefreshRespecCard = function()
  local session, unspent
  if Bars.RespecState then
    local respecSession, _, left = Bars.RespecState()
    session, unspent = respecSession, left
  end
  if not session or not settings or not settings.enabled or Bars.ActiveSpec() ~= session.spec then
    if respecCard then respecCard:Hide() end
    return
  end
  BuildRespecCard()
  local card = respecCard
  card.Title:SetText(session.reason == "reset" and "Server talent reset" or "Talents reset")
  card.Subtitle:SetText(('"%s" saved safely · auto-updating "%s"'):format(session.oldName, session.newName))
  if type(unspent) == "number" and unspent > 0 then
    card.Hint:SetText(("Spend your talents (%d left), then load a saved profile or click + to name this one."):format(unspent))
  else
    card.Hint:SetText("Pick a saved profile to load, or click + to name this new profile.")
  end

  local subH = card.Subtitle.GetStringHeight and card.Subtitle:GetStringHeight() or 14
  if subH < 12 then subH = 14 end
  local hintY = -(34 + subH + 6)
  card.Hint:ClearAllPoints()
  card.Hint:SetPoint("TOPLEFT", 14, hintY)
  local hintH = card.Hint.GetStringHeight and card.Hint:GetStringHeight() or 24
  if hintH < 12 then hintH = 24 end
  local topY = -hintY + hintH + 10

  local own, other = Bars.Profiles(session.spec)
  local choices = {}
  for _, list in ipairs({ own, other }) do
    for _, entry in ipairs(list) do
      if entry.key ~= session.newKey then
        choices[#choices + 1] = entry
      end
    end
  end

  local shown = math.min(#choices, RESPEC_MAX_PROFILES)
  for i = 1, RESPEC_MAX_PROFILES do
    local pbtn = card.ProfileButtons[i]
    local entry = i <= shown and choices[i] or nil
    if entry then
      pbtn.profileKey = entry.key
      pbtn.targetSpec = session.spec
      pbtn:SetText(entry.name)
      local col = (i - 1) % 2
      local row = math.floor((i - 1) / 2)
      pbtn:ClearAllPoints()
      pbtn:SetPoint("TOPLEFT", 14 + col * 142, -(topY + row * 30))
      pbtn:Show()
    else
      pbtn.profileKey = nil
      pbtn.targetSpec = nil
      pbtn:Hide()
    end
  end

  local rows = math.ceil(shown / 2)
  local newY = topY + (rows > 0 and (rows * 30 + 6) or 2)
  local hidden = #choices - shown
  local moreNote = rawget(card, "MoreNote")
  if not moreNote then
    local W = Helper.Widgets
    moreNote = (W and W.Font) and W.Font(card, "dim") or card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    moreNote:SetWidth(280)
    moreNote:SetJustifyH("LEFT")
    card.MoreNote = moreNote
  end
  if hidden > 0 then
    moreNote:ClearAllPoints()
    moreNote:SetPoint("TOPLEFT", 14, -newY)
    moreNote:SetText(("and %d more — click Manage all below"):format(hidden))
    moreNote:Show()
    newY = newY + 18
  else
    moreNote:Hide()
  end
  local manageBtn = rawget(card, "ManageBtn")
  if not manageBtn then
    manageBtn = MakeCardButton(card, 92, 26, "Manage all", nil)
    manageBtn:SetScript("OnClick", function()
      if Bars.OpenManager then
        Bars.OpenManager()
      elseif Helper.OpenSettings then
        Helper.OpenSettings("barProfiles")
      end
    end)
    card.ManageBtn = manageBtn
  end
  card.NewBtn:SetSize(176, 26)
  card.NewBtn:ClearAllPoints()
  card.NewBtn:SetPoint("TOPLEFT", 14, -newY)
  manageBtn:ClearAllPoints()
  manageBtn:SetPoint("TOPLEFT", 198, -newY)
  manageBtn:Show()
  card:SetHeight(newY + 40)
  card:Show()
  card:Raise()
end

-- Shows or hides the button and names the profile loaded on this spec. A fan opened in another spec closes.
function UI.Refresh()
  if not button then
    return
  end
  if respecCard or (Bars.RespecState and Bars.RespecState()) then
    RefreshRespecCard()
  end
  local show = settings.enabled and settings.button
  button:SetShown(show)
  SyncFanScale()
  if not show then
    UI.CloseFan()
    return
  end
  local spec = Bars.ActiveSpec()
  button.Name:SetText(spec and Bars.ActiveName(spec) or "Bar profiles")
  if fanOpen and spec ~= fanSpec then
    UI.CloseFan()
  elseif fanOpen then
    FillFan()
    PlaceTiles(GetTime() - openedAt)
  end
  if not settings.buttonHint then
    -- Said once, the first time the button appears.
    settings.buttonHint = true
    if settings.reportChat and not (Helper.ChatMuted and Helper.ChatMuted()) then
      Helper.Print("Click the blue book button to switch bar profiles. Right-click it for bar profile settings, Alt-drag to move it.")
    end
  end
end

function UI.ResetButton()
  if button then
    button.ResetPosition()
    Helper.Print("The bar profile swap button is back in its first place.")
  end
end

Helper.Feature(function()
  if Helper.FeatureStandsDown and Helper.FeatureStandsDown("barProfiles") then
    return
  end
  Bars, settings = Helper.BarLayouts, Helper.db.barProfiles
  if not Helper.BarTools or not Bars then
    return
  end
  BuildButton()
  Bars.onChange = function()
    UI.Refresh()
    if Helper.RefreshSettings then Helper.RefreshSettings("Bar profiles") end
  end
  Bars.onRespec = RefreshRespecCard
  Bars.onRespecUpdate = RefreshRespecCard
  Helper.On("PLAYER_ENTERING_WORLD", function(initialLogin, reloadingUI)
    if initialLogin or reloadingUI then UI.Refresh() end
  end)
  UI.Refresh()
end)
