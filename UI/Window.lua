-- The settings window (/rtw settings, Shift-click or left-click the minimap button with the fan off).
--
-- Left: a search box, Home, and every page by group, each with its icon and an on/off dot. Home shows one
-- live status card per helper. A helper's page has a header (icon, name, one line about it, its switch and a
-- ... menu) and cards in a fixed order: Status, Behaviour, Appearance & position, Lists. Every entry comes
-- from the declarations in Core\Features.lua, so the window and the README use the same names in the same
-- order. Every change is an undoable settings edit (Core\Store.lua); the footer's Undo takes back the newest
-- the newest change wherever it was made. Moving or resizing the window is not an edit.

local _, Helper = ...
local W, Options, Store = Helper.Widgets, Helper.Options, Helper.Store

local window, scroll, content, heading, subheading, enabled, sidebar, ghost, headerIcon, headerLine, scrollbar
local headerBadge, scopeBadge, railDivider, footerBg, footerLine, updatesTab
local moreButton, moveFramesButton, showAllButton, closeButton, searchBox, confirmBar
local current, focused, searchText, lastDrawnPage = "home", false, "", nil
local minHeight = 540   -- raised to fit the rail when it holds more pages
local tabs, pools, used, cardExpanded, lootRunExpanded = {}, {}, {}, {}, {}
local WIDTH, GAP, RAIL = 760, 10, 214
local colX, colW = 0, 760
local y, X, CW = 0, 0, 760          -- the layout cursor, and the current card's inner left edge and width
local drag, draw, open, syncWindowUpdate
local undoButton, revertButton, editStatus, resize, sliderEdit
local inWindowEdit, bagDrawPending, pageDimmed = false, false, false
local bindState = {}
local questSampleIcons
local questionMark = "Interface\\Icons\\INV_Misc_Bag_10"
local CARD_TITLES = { status = "Status", behaviour = "Behavior", appearance = "Appearance & position", lists = "Lists" }
local CARD_ORDER = { "behaviour", "lists", "appearance" }

local function Spec() return Helper.features[current] end
local rtwIcon = W.MEDIA .. "icon_rtw.png"
local function iconPath(name)
  if not name then return questionMark end
  return name:find("\\", 1, true) and name or ("Interface\\Icons\\" .. name)
end
local function columnSize(count) return math.floor((CW - (count - 1) * GAP) / count) end
local function isFeatureActive(key, db)
  return db ~= nil and db.enabled == true and not (key == "minimapFan" and Helper.fanStandsDown)
end

local function MeasureTextWidth(fs, fallback)
  if fs then
    local w
    if type(fs.GetUnboundedStringWidth) == "function" then
      local ok, uw = pcall(fs.GetUnboundedStringWidth, fs)
      if ok and not (issecretvalue and issecretvalue(uw)) and type(uw) == "number" and uw > 0 then w = uw end
    end
    if not w and type(fs.GetStringWidth) == "function" then
      local ok, sw = pcall(fs.GetStringWidth, fs)
      if ok and not (issecretvalue and issecretvalue(sw)) and type(sw) == "number" and sw > 0 then w = sw end
    end
    if w then return w end
  end
  return fallback or 0
end

local function clearSearchFocus()
  if searchBox and type(searchBox.ClearFocus) == "function" then
    pcall(searchBox.ClearFocus, searchBox)
  end
end

-- Runs `action` as an undoable edit of `owner` (this page's feature by default).
local function edit(label, action, owner, profiles)
  local key = owner or (Spec() and current) or "general"
  local spec = Helper.features[key]
  local watchProfiles = profiles or (spec and spec.watchProfiles == true)
  local oldOutput = Helper.EditorOutput
  Helper.EditorOutput = function() end
  inWindowEdit = true
  local ok, a, b = pcall(Store.Edit, key, label, action, { profiles = watchProfiles })
  inWindowEdit = false
  Helper.EditorOutput = oldOutput
  if not ok then error(a, 0) end
  return a, b
end

local function toggleFeature(key)
  local s = key and Helper.features[key]
  local db = s and Helper.db[s.key]
  if not (s and db and s.defaults and s.defaults.enabled ~= nil) then return end
  local command = s.command and Helper.commands[s.command]
  if key == "minimapFan" and Helper.fanStandsDown then
    if command then
      edit(s.title, function() command("on") end, s.key)
      draw()
    end
    return
  end
  local nextOn = db.enabled ~= true
  edit(s.title .. (nextOn and " on" or " off"), function()
    if command then
      command(nextOn and "on" or "off")
    else
      db.enabled = nextOn
      if s.apply then s.apply({ enabled = true }, db, nil) end
    end
  end, s.key)
  draw()
end

local function startMoveFrames(onlyKey)
  if not (Helper.Unlock and Helper.Unlock.Start) then
    if Helper.commands.unlock then Helper.commands.unlock() end
    return
  end
  local returnPage, returnFocused = current, focused
  local savedExpanded = cardExpanded
  local restoreOpen = window and window:IsShown()
  local ok = Helper.Unlock.Start(onlyKey, restoreOpen and function()
    cardExpanded = savedExpanded
    open(returnPage, returnFocused, true)
  end or nil)
  if ok and restoreOpen then
    window:Hide()
  end
end
Helper.OpenMoveFrames = function(onlyKey) startMoveFrames(onlyKey) end

local function startLootRollPreview()
  if not (Helper.LootRoll and Helper.LootRoll.Preview) then
    if Helper.commands.rolls then Helper.commands.rolls("test") end
    return
  end
  local returnPage, returnFocused = current, focused
  local savedExpanded = cardExpanded
  local restoreOpen = window and window:IsShown()
  local ok = Helper.LootRoll.Preview(restoreOpen and function()
    cardExpanded = savedExpanded
    open(returnPage, returnFocused, true)
  end or nil)
  if ok and restoreOpen then
    window:Hide()
  end
end
Helper.OpenLootRollPreview = startLootRollPreview

local function footer()
  if not editStatus then return end
  local count, label, feature, since = Store.Count()
  undoButton:SetEnabled(count > 0); undoButton:SetAlpha(count > 0 and 1 or .42)
  W.Style(undoButton, count > 0 and "primary" or nil)
  revertButton:SetEnabled(since > 0); revertButton:SetAlpha(since > 0 and 1 or .42)
  local spec = feature and Helper.features[feature]
  editStatus:SetText(since > 0 and ("%d change%s this visit  ·  last: %s%s"):format(since, since == 1 and "" or "s", label or "?",
    spec and spec.title and (" (" .. spec.title .. ")") or "") or (count > 0 and ("Last change: " .. (label or "?")) or ""))
end

-- Pooled widgets ------------------------------------------------------------------------------------------

local function widget(kind, factory, x, offset, w, h)
  local index = (used[kind] or 0) + 1
  used[kind] = index
  local pool = pools[kind]
  if not pool then pool = {}; pools[kind] = pool end
  local part = pool[index]
  if not part then part = factory(kind); pool[index] = part end
  part:ClearAllPoints()
  part:SetPoint("TOPLEFT", content, "TOPLEFT", x, -offset)
  part:SetSize(w, h)
  part:SetAlpha(pageDimmed and .65 or 1)
  part:Show()
  return part
end

local function tint(button, selected)
  if button.isRailTab then
    if selected then
      W.SetColor(button.bg, .120, .140, .175, 1)
      if button.border then W.SetColor(button.border, 1, 1, 1, .11) end
      if button.name then button.name:SetTextColor(unpack(W.colors.text)) end
    else
      W.SetColor(button.bg, 1, 1, 1, 0)
      if button.border then W.SetColor(button.border, 1, 1, 1, 0) end
      if button.name then button.name:SetTextColor(unpack(W.colors.label)) end
    end
  elseif button.choiceCard then
    if selected then
      W.SetColor(button.bg, unpack(W.colors.accentBg))
      if button.border then W.SetColor(button.border, unpack(W.colors.accentBorder)) end
    else
      W.SetColor(button.bg, unpack(W.colors.surface))
      if button.border then W.SetColor(button.border, unpack(W.colors.border)) end
    end
  else
    local fill = button.restFill or W.colors.surface
    local edge = button.restBorder or W.colors.border
    if selected then
      W.SetColor(button.bg, unpack(W.colors.accentBg))
      if button.border then W.SetColor(button.border, unpack(W.colors.accentBorder)) end
    else
      W.SetColor(button.bg, fill[1], fill[2], fill[3], fill[4] or 1)
      if button.border then W.SetColor(button.border, edge[1], edge[2], edge[3], edge[4] or 1) end
    end
  end
  if button.accent then button.accent:SetShown(selected == true) end
  button.selected = selected
end

local function button()
  local frame = CreateFrame("Button", nil, content)
  frame.bg, frame.border = W.Surface(frame, "md", W.colors.surface, W.colors.border)
  W.Highlight(frame, "md")
  frame.label = W.Font(frame, "small")
  frame.label:SetPoint("LEFT", 12, 0)
  frame.label:SetPoint("RIGHT", -10, 0)
  frame:SetScript("OnClick", function(self) if self.action then self.action() end end)
  frame:SetScript("OnEnter", function(self)
    if self.tooltip then
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      self.tooltip(GameTooltip)
      GameTooltip:Show()
    end
  end)
  frame:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
  return frame
end

local function subtitle(label)
  local part = widget("title", function()
    local row = CreateFrame("Frame", nil, content)
    row.label = W.Font(row, "small")
    row.label:SetTextColor(unpack(W.colors.label))
    row.label:SetPoint("LEFT")
    local c = W.colors.divider
    local line = W.Solid(row, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
    line:SetPoint("LEFT", row.label, "RIGHT", 12, 0); line:SetPoint("RIGHT"); line:SetHeight(1)
    return row
  end, X, y + 2, CW, 22)
  part.label:SetText(label)
  y = y + 28
end

local PREVIEW_LIMIT = 5

local function plainSortKey(text)
  if type(text) ~= "string" then return "" end
  local plain
  if Helper.Manager and Helper.Manager.StripFormatting then
    plain = Helper.Manager.StripFormatting(text)
  else
    plain = text:match("|h%[(.-)%]|h") or text
    plain = plain:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
    plain = plain:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    plain = plain:match("^%s*(.-)%s*$") or ""
  end
  return plain:lower()
end

local function note(label, style)
  local part = widget(style == "status" and "statusLine" or "note", function(kind)
    return W.Font(content, kind == "statusLine" and "body" or "dim")
  end, X, y, CW, 0)
  if part.SetWordWrap then part:SetWordWrap(true) end
  if part.SetNonSpaceWrap then part:SetNonSpaceWrap(false) end
  if part.SetJustifyV then part:SetJustifyV("TOP") end
  part:SetWidth(CW)
  part:SetHeight(0)
  part:SetText(label)
  local height = math.max(18, math.ceil((part:GetStringHeight() or 16) + 4))
  part:SetHeight(height)
  y = y + height + 6
end

local function truncationNote(total, noun, openFn, limit)
  local cap = limit or PREVIEW_LIMIT
  local countPart = (type(noun) == "string" and noun ~= "") and ("%d %s"):format(total, noun) or tostring(total)
  local msg = ("Showing %d of %s — click to search, filter, and browse all."):format(cap, countPart)
  if type(openFn) ~= "function" then
    note(msg)
    return
  end
  local part = widget("moreNote", function()
    local b = CreateFrame("Button", nil, content)
    b.bg, b.border = W.Surface(b, "md", { 1, 1, 1, 0 }, { 1, 1, 1, 0 })
    W.Highlight(b, "md")
    b.label = W.Font(b, "dim")
    b.label:SetPoint("TOPLEFT", 6, -4)
    b.label:SetPoint("TOPRIGHT", -6, -4)
    if b.label.SetWordWrap then b.label:SetWordWrap(true) end
    if b.label.SetNonSpaceWrap then b.label:SetNonSpaceWrap(false) end
    if b.label.SetJustifyH then b.label:SetJustifyH("LEFT") end
    if b.label.SetJustifyV then b.label:SetJustifyV("TOP") end
    b:SetScript("OnClick", function(self) if self.openFn then self.openFn() end end)
    b:SetScript("OnEnter", function(self)
      self.label:SetTextColor(unpack(W.colors.on))
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("Open searchable manager", 1, 1, 1)
      GameTooltip:AddLine("Click to search, filter, and browse all entries.", nil, nil, nil, true)
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
      self.label:SetTextColor(unpack(W.colors.label))
      if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    return b
  end, X, y, CW, 24)
  part.openFn = openFn
  part.label:SetText(msg)
  part.label:SetTextColor(unpack(W.colors.label))
  local textH = math.max(16, math.ceil(part.label:GetStringHeight() or 16))
  part.label:SetHeight(textH)
  local height = math.max(24, textH + 8)
  part:SetHeight(height)
  y = y + height + 6
end

-- A card: an elevated rounded panel with a header title, optional collapse chevron/summary badge, and hairline separator.
local function CardStart(title, opts)
  local collapsible = opts and opts.collapsible == true
  local expanded = not collapsible or opts.expanded == true
  local bg = widget("card", function()
    local card = CreateFrame("Frame", nil, content)
    card:SetFrameLevel(content:GetFrameLevel())
    card:EnableMouse(false)
    card.bg, card.border = W.Surface(card, "md", W.colors.card, W.colors.border)
    W.TopSheen(card, .025)
    card.chevron = W.Glyph(card, "icon_chevron.png", 11, W.colors.dim)
    card.chevron:SetPoint("TOPLEFT", 14, -14)
    card.title = W.Font(card, "heading")
    card.title:SetPoint("TOPLEFT", 16, -13)
    card.title:SetHeight(16)
    if card.title.SetWordWrap then card.title:SetWordWrap(false) end
    card.badge = W.Font(card, "dim")
    card.badge:SetPoint("TOPRIGHT", -16, -13)
    card.badge:SetHeight(16)
    card.badge:SetJustifyH("RIGHT")
    if card.badge.SetWordWrap then card.badge:SetWordWrap(false) end
    card.headerBtn = CreateFrame("Button", nil, card)
    card.headerBtn:SetPoint("TOPLEFT", 0, 0)
    card.headerBtn:SetPoint("TOPRIGHT", 0, 0)
    card.headerBtn:SetHeight(38)
    card.headerBtn:SetFrameLevel(card:GetFrameLevel() + 1)
    W.Highlight(card.headerBtn, "md")
    local c = W.colors.divider
    card.divider = W.Solid(card, "BORDER", c[1], c[2], c[3], c[4] or .065)
    card.divider:SetPoint("TOPLEFT", 16, -36)
    card.divider:SetPoint("TOPRIGHT", -16, -36)
    card.divider:SetHeight(1)
    return card
  end, colX, y, colW, expanded and 48 or 38)
  bg.title:ClearAllPoints()
  bg.title:SetPoint("TOPLEFT", bg, "TOPLEFT", collapsible and 32 or 16, -13)
  bg.title:SetText(title)
  bg.chevron:SetShown(collapsible)
  if collapsible and bg.chevron.SetRotation then
    bg.chevron:SetRotation(expanded and 0 or (math.pi / 2))
  end
  local badgeText = opts and opts.badge
  local hasBadge = type(badgeText) == "string" and badgeText ~= ""
  bg.badge:SetText(badgeText or "")
  if hasBadge then
    local badgeW = math.min(math.max(60, math.floor(colW * 0.52)), math.ceil(MeasureTextWidth(bg.badge, #badgeText * 6.5)) + 6)
    bg.badge:SetWidth(badgeW)
    bg.badge:Show()
    bg.title:SetPoint("TOPRIGHT", bg.badge, "TOPLEFT", -8, 0)
  else
    bg.badge:Hide()
    bg.title:SetPoint("TOPRIGHT", bg, "TOPRIGHT", -16, -13)
  end
  bg.divider:SetShown(expanded)
  bg.collapsed = not expanded
  bg.headerBtn:SetShown(collapsible)
  bg.headerBtn:SetScript("OnClick", collapsible and opts.onToggle or nil)
  local card = { bg = bg, titleText = title, top = y, collapsed = not expanded, actions = {}, headerActions = {} }
  y = y + (expanded and 46 or 38)
  X, CW = colX + 16, colW - 32
  return card
end

local function renderActionButtons(actions, rowY, height, rightEdge, compact, minLeft)
  local h = height or 26
  local edge = rightEdge or (X + CW)
  local right = edge
  local curY = rowY
  local rows = 1
  local onRow = 0
  for i = #actions, 1, -1 do
    local a = actions[i]
    local b = widget("action", function()
      local btn = W.Button(content, "")
      btn:SetScript("OnClick", function(self)
        if not self.run then return end
        if self.style == "danger" and not (self.confirmUntil and GetTime() <= self.confirmUntil) then
          self.confirmUntil = GetTime() + 4
          local token = (self.confirmToken or 0) + 1
          self.confirmToken = token
          self.label:SetText("Click again?")
          if C_Timer and C_Timer.After then
            C_Timer.After(4, function()
              if self.confirmToken == token then
                self.confirmUntil = nil
                self.label:SetText(self.text or "")
              end
            end)
          end
          return
        end
        self.confirmUntil = nil
        self.confirmToken = (self.confirmToken or 0) + 1
        self.run()
      end)
      btn:SetScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(self.text, 1, 1, 1)
        GameTooltip:AddLine(self.tip, nil, nil, nil, true)
        if self.style == "danger" then GameTooltip:AddLine("Asks for a second click.", .8, .8, .8, true) end
        GameTooltip:Show()
      end)
      btn:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
      return btn
    end, 0, curY, 10, h)
    b.text, b.tip, b.run, b.confirmUntil = a.label, a.tip, a.run, nil
    b.confirmToken = (b.confirmToken or 0) + 1
    b.label:SetText(a.label)
    W.Style(b, a.danger and "danger" or (a.active and "primary" or nil))
    local minW = compact and 64 or 78
    local pad = compact and 20 or 28
    local width = math.max(minW, math.min(230, math.ceil(MeasureTextWidth(b.label, #(a.label or "") * 7)) + pad))
    if minLeft and onRow > 0 and (right - width) < minLeft then
      curY = curY + h + 6
      right = edge
      rows = rows + 1
      onRow = 0
    end
    right = right - width
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", content, "TOPLEFT", right, -curY); b:SetSize(width, h)
    b:SetFrameLevel(content:GetFrameLevel() + 2)
    right = right - 8
    onRow = onRow + 1
    b:SetEnabled(a.enabled ~= false); b:SetAlpha((a.enabled == false and .42 or 1) * (pageDimmed and .65 or 1))
  end
  return rows
end

-- A row of action buttons, right-aligned (wraps cleanly inside narrow columns). A dangerous one asks for a second click.
local function actionRow(actions)
  local rows = renderActionButtons(actions, y, 26, X + CW, false, X)
  y = y + rows * 32
end

local function CardFinish(card)
  if card.collapsed then
    card.bg:SetHeight(38)
    y = card.top + 48
    X, CW = colX, colW
    return
  end
  if #card.headerActions > 0 then
    card.bg.badge:Hide()
    renderActionButtons(card.headerActions, card.top + 7, 22, colX + colW - 16, true)
  end
  if #card.actions > 0 then
    y = y + 4
    actionRow(card.actions)
  end
  y = y + 8
  card.bg:SetHeight(y - card.top)
  y = y + 12
  X, CW = colX, colW
end

local BANNER_TONES = {
  warn = { bg = { .28, .20, .07, .65 }, border = { .95, .74, .30, .48 }, text = { .98, .88, .66, 1 } },
  accent = { bg = W.colors.accentBg, border = W.colors.accentBorder, text = W.colors.text },
  muted = { bg = { .11, .12, .14, .82 }, border = W.colors.borderStrong, text = W.colors.label },
}

local function drawBanner(tone, text, action)
  local style = BANNER_TONES[tone] or BANNER_TONES.muted
  local rightInset = action and -178 or -14
  local banner = widget("banner", function()
    local f = CreateFrame("Frame", nil, content)
    f:SetFrameLevel(content:GetFrameLevel() + 1)
    f.bg, f.border = W.Surface(f, "md", style.bg, style.border)
    f.text = W.Font(f, "small")
    f.text:SetPoint("LEFT", 14, 0)
    if f.text.SetWordWrap then f.text:SetWordWrap(true) end
    return f
  end, 0, y, WIDTH, 40)
  banner.text:ClearAllPoints()
  banner.text:SetPoint("LEFT", 14, 0)
  banner.text:SetPoint("RIGHT", rightInset, 0)
  banner.text:SetTextColor(unpack(style.text))
  banner.text:SetWidth(WIDTH - 14 + rightInset)
  banner.text:SetHeight(0)
  banner.text:SetText(text or "")
  W.SetColor(banner.bg, unpack(style.bg))
  W.SetColor(banner.border, unpack(style.border))
  local h = math.max(38, math.ceil((banner.text:GetStringHeight() or 16) + 18))
  banner:SetHeight(h)
  if action then
    renderActionButtons({ action }, y + math.floor((h - 24) / 2), 24, WIDTH - 10, true)
  end
  y = y + h + 10
end

local function branchFactory()
  local f = CreateFrame("Frame", nil, content)
  f:EnableMouse(false)
  f.v = W.Solid(f, "ARTWORK", 1, 1, 1, .45)
  f.h = W.Solid(f, "ARTWORK", 1, 1, 1, .45)
  return f
end

local function optionFactory()
  local b = button()
  if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
  if b.label.SetWordWrap then b.label:SetWordWrap(false) end
  b.setSwitch, b.rail, b.knob, b.switchBorder = W.Switch(b)
  b.rail:SetPoint("RIGHT", -10, 0)
  b.state = W.Font(b, "micro")
  b.state:SetPoint("RIGHT", b.rail, "LEFT", -8, 0)
  b.radio = W.Glyph(b, "circle_ring.png", 15, W.colors.muted)
  b.radio:SetPoint("RIGHT", -10, 0)
  b.dot = W.Glyph(b, "circle.png", 7, W.colors.on)
  b.dot:SetPoint("CENTER", b.radio, "CENTER")
  return b
end

local function placeTile(row, tileX, tileY, tileW, tileH)
  local part = widget("option", optionFactory, tileX, tileY, tileW, tileH or 34)
  part.branch = nil
  local checked = row.check and row.check()
  local radio = row.kind == "radio"
  local toggle = row.check ~= nil and not radio
  local isDisabled = row.disabled == true
  local showRadioState = radio and checked == true and tileW >= 165
  local rightInset = toggle and -78 or (radio and (showRadioState and -84 or -32) or -12)
  part.label:ClearAllPoints()
  part.label:SetPoint("LEFT", part, "LEFT", 12, 0)
  part.label:SetPoint("RIGHT", part, "RIGHT", rightInset, 0)
  part.label:SetText(row.label)
  part.rail:SetShown(toggle); part.knob:SetShown(toggle)
  if part.switchBorder then part.switchBorder:SetShown(toggle) end
  part.radio:SetShown(radio)
  part.dot:SetShown(radio and checked == true)
  part.state:SetShown(toggle or showRadioState)
  if radio then
    W.SetColor(part.radio, unpack(checked and W.colors.on or W.colors.muted))
    part.state:ClearAllPoints()
    part.state:SetPoint("RIGHT", part.radio, "LEFT", -8, 0)
    part.state:SetText(showRadioState and "Selected" or "")
    part.state:SetTextColor(unpack(checked and W.colors.on or W.colors.muted))
  elseif toggle then
    part.setSwitch(checked)
    part.state:ClearAllPoints()
    part.state:SetPoint("RIGHT", part.rail, "LEFT", -8, 0)
    part.state:SetText(checked and "On" or "Off")
    part.state:SetTextColor(unpack(checked and W.colors.on or W.colors.muted))
  else
    part.state:SetText("")
  end
  part.isAction = (not radio and not toggle)
  part.restFill = { .115, .124, .145, .72 }
  part.restBorder = { 1, 1, 1, .065 }
  if row.check then
    part.label:SetTextColor(unpack(isDisabled and W.colors.dim or W.colors.text))
  else
    part.label:SetTextColor(unpack(isDisabled and W.colors.dim or W.colors.link))
  end
  part:SetEnabled(not isDisabled)
  part:SetAlpha((isDisabled and .45 or 1) * (pageDimmed and .65 or 1))
  part.tooltip = row.tooltip or function(tip) tip:SetText(row.label) end
  part.action = not isDisabled and function() if row.action then row.action(); draw() end end or nil
  tint(part, radio and checked == true)
  return part
end

-- Tiles: toggles and radio choices in one, two, or more columns.
-- Consecutive `sub = true` rows stack vertically under their parent toggle with an L-shaped bend connector.
local SUB_INDENT, STEM_X = 22, 10

local function tiles(rows, columns, tileH)
  tileH = tileH or 34
  local rowStep = tileH + 6
  local halfTile = math.floor(tileH / 2)
  local groups = {}
  for _, row in ipairs(rows) do
    if row.sub == true and #groups > 0 then
      local g = groups[#groups]
      g.children[#g.children + 1] = row
    else
      groups[#groups + 1] = { row = row, children = {} }
    end
  end
  if not columns then
    if CW < 460 then columns = 1
    else columns = (#groups == 1) and 1 or 2 end
  end
  local width = columnSize(columns)
  local bandY = y
  for bandStart = 1, #groups, columns do
    local bandHeight = rowStep
    for col = 0, columns - 1 do
      local g = groups[bandStart + col]
      if g then
        local tileX = X + col * (width + GAP)
        placeTile(g.row, tileX, bandY, width, tileH)
        local usedH = rowStep
        for ci, childRow in ipairs(g.children) do
          local childTop = bandY + ci * rowStep
          local childPart = placeTile(childRow, tileX + SUB_INDENT, childTop, width - SUB_INDENT, tileH)
          local stemTop = (ci == 1) and (bandY + tileH) or (bandY + (ci - 1) * rowStep + halfTile)
          local stemH = (childTop + halfTile + 1) - stemTop
          local branch = widget("subBranch", branchFactory, tileX, stemTop, SUB_INDENT, stemH)
          branch.v:ClearAllPoints()
          branch.v:SetPoint("TOPLEFT", branch, "TOPLEFT", STEM_X, 0)
          branch.v:SetSize(2, stemH)
          branch.h:ClearAllPoints()
          branch.h:SetPoint("BOTTOMLEFT", branch, "BOTTOMLEFT", STEM_X, 0)
          branch.h:SetSize(SUB_INDENT - STEM_X, 2)
          local cr, cg, cb, ca
          if childRow.disabled == true then
            cr, cg, cb, ca = .56, .62, .70, .45
          else
            local checked = childRow.check and childRow.check()
            cr, cg, cb = W.colors.on[1], W.colors.on[2], W.colors.on[3]
            ca = checked and .60 or .42
          end
          W.SetColor(branch.v, cr, cg, cb, ca)
          W.SetColor(branch.h, cr, cg, cb, ca)
          childPart.branch = branch
          usedH = (ci + 1) * rowStep
        end
        if usedH > bandHeight then bandHeight = usedH end
      end
    end
    bandY = bandY + bandHeight
  end
  y = bandY + (#groups > 0 and 4 or 0)
end

local function tipFor(label, text)
  if not text then return nil end
  return function(tip)
    tip:SetText(label, 1, 1, 1)
    tip:AddLine(text, nil, nil, nil, true)
  end
end

local function handleModifiedLink(id, rawText, isSpell)
  local mod = (type(IsModifiedClick) == "function" and IsModifiedClick() == true)
    or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true)
    or (type(IsControlKeyDown) == "function" and IsControlKeyDown() == true)
  if not mod or type(HandleModifiedItemClick) ~= "function" then return false end
  local link
  if type(rawText) == "string" and rawText:find("|H", 1, true) then
    link = rawText
  elseif isSpell and type(id) == "number" and C_Spell and type(C_Spell.GetSpellLink) == "function" then
    local ok, l = pcall(C_Spell.GetSpellLink, id)
    if ok and type(l) == "string" and l ~= "" then link = l end
  elseif not isSpell and type(id) == "number" and C_Item and type(C_Item.GetItemInfo) == "function" then
    local ok, _, l = pcall(C_Item.GetItemInfo, id)
    if ok and type(l) == "string" and l ~= "" then link = l end
  end
  if link then
    pcall(HandleModifiedItemClick, link)
    return true
  end
  return false
end

local function range(title, low, high, initial, change, owner, tip, isEnabled, step, defaultVal)
  step = (type(step) == "number" and step > 0) and step or 1
  local function snap(val)
    local n = tonumber(val) or low
    local snapped = low + math.floor((n - low) / step + 0.5) * step
    return math.max(low, math.min(high, snapped))
  end
  local slider = widget("slider", function()
    local s = CreateFrame("Slider", nil, content)
    if s.SetMotionScriptsWhileDisabled then s:SetMotionScriptsWhileDisabled(true) end
    s:SetOrientation("HORIZONTAL")
    local rail = s:CreateTexture(nil, "BACKGROUND")
    rail:SetPoint("LEFT", 7, 0); rail:SetPoint("RIGHT", -7, 0); rail:SetHeight(6)
    W.Slice(rail, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(rail, .045, .049, .058, 1)

    local railBorder = s:CreateTexture(nil, "BORDER")
    railBorder:SetAllPoints(rail)
    W.Slice(railBorder, "pill_border.png", 12, 6, 12, 6)
    W.SetColor(railBorder, 1, 1, 1, .08)

    local thumb = s:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(W.MEDIA .. "circle.png")
    thumb:SetSize(14, 14)
    W.SetColor(thumb, .96, .98, .99, 1)
    s:SetThumbTexture(thumb)

    local fill = s:CreateTexture(nil, "ARTWORK")
    W.Slice(fill, "pill_fill.png", 12, 6, 12, 6)
    W.SetColor(fill, .16, .76, .52, 1)
    fill:SetPoint("LEFT", rail, "LEFT")
    fill:SetPoint("RIGHT", thumb, "CENTER")
    fill:SetHeight(6)
    s.fill = fill

    s.label = W.Font(s, "body")
    s.label:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 6)

    local function snapForSlider(self, raw)
      local st = self.step or 1
      local mn = self.minVal or 0
      local mx = self.maxVal or raw
      return math.max(mn, math.min(mx, mn + math.floor(((tonumber(raw) or mn) - mn) / st + 0.5) * st))
    end

    local function onValueChanged(self, value)
      value = snapForSlider(self, value)
      self.number:SetText(tostring(value))
      if not self.change or value == self.lastValue then return end
      self.lastValue = value
      if sliderEdit then
        local oldOutput = Helper.EditorOutput
        Helper.EditorOutput = function() end
        local ok, problem = pcall(self.change, value)
        Helper.EditorOutput = oldOutput
        if not ok then error(problem, 0) end
      else
        edit(self.label:GetText(), function() self.change(value) end, self.owner)
      end
    end

    local function applyValue(self, raw)
      if self.IsEnabled and not self:IsEnabled() then return end
      local target = snapForSlider(self, raw)
      if target == self.lastValue then return end
      self:SetValue(target)
      onValueChanged(self, target)
      draw()
    end

    s.valuePill = CreateFrame("Button", nil, s)
    s.valuePill:SetSize(44, 20)
    s.valuePill:SetPoint("BOTTOMRIGHT", s, "TOPRIGHT", 0, 4)
    if s.valuePill.RegisterForClicks then s.valuePill:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    if s.valuePill.EnableMouseWheel then s.valuePill:EnableMouseWheel(true) end
    s.valuePill.bg, s.valuePill.border = W.Surface(s.valuePill, "pill", W.colors.surface, W.colors.border)
    W.Highlight(s.valuePill, "pill")
    s.number = W.Font(s.valuePill, "small")
    s.number:SetPoint("CENTER")
    s.number:SetJustifyH("CENTER")
    s.number:SetTextColor(unpack(W.colors.text))
    s.valuePill:SetScript("OnMouseWheel", function(_, delta)
      if type(delta) ~= "number" or delta == 0 then return end
      local st = s.step or 1
      applyValue(s, (s.lastValue or s.minVal or 0) + (delta > 0 and st or -st))
    end)
    s.valuePill:SetScript("OnClick", function(_, mouseBtn)
      if mouseBtn == "RightButton" and s.defaultVal ~= nil then
        applyValue(s, s.defaultVal)
      end
    end)
    s.valuePill:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText(s.label:GetText() or "Slider", 1, 1, 1)
      GameTooltip:AddLine("Scroll wheel here to step by " .. tostring(s.step or 1) .. ".", .82, .88, .94, true)
      if s.defaultVal ~= nil then
        GameTooltip:AddLine("Right-click to reset to default (" .. tostring(snapForSlider(s, s.defaultVal)) .. ").", .56, .88, .72, true)
      end
      GameTooltip:Show()
    end)
    s.valuePill:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)

    s:SetValueStep(1); s:SetObeyStepOnDrag(true)
    s:HookScript("OnMouseDown", function(self, key)
      if key == "LeftButton" and (not self.IsEnabled or self:IsEnabled()) then
        sliderEdit = Store.Begin(self.owner, self.label:GetText())
      end
    end)
    s:HookScript("OnMouseUp", function(self, key)
      if key == "RightButton" then
        if self.defaultVal ~= nil then applyValue(self, self.defaultVal) end
        return
      end
      if key and key ~= "LeftButton" then return end
      if sliderEdit then
        inWindowEdit = true
        local ok, err = pcall(Store.Finish, sliderEdit)
        inWindowEdit = false
        sliderEdit = nil
        if not ok then error(err, 0) end
      end
      if not self.IsEnabled or self:IsEnabled() then draw() end
    end)
    s:SetScript("OnEnter", function(self)
      if not self.tip and self.defaultVal == nil then return end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText(self.label:GetText(), 1, 1, 1)
      if self.tip then GameTooltip:AddLine(self.tip, nil, nil, nil, true) end
      if self.defaultVal ~= nil then
        GameTooltip:AddLine("Scroll the value pill to step · Right-click to reset default (" .. tostring(snapForSlider(self, self.defaultVal)) .. ").", .64, .74, .82, true)
      end
      GameTooltip:Show()
    end)
    s:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
    -- (the page is drawn again when the slider is let go: drawing it at every step rebuilt the whole page)
    s:SetScript("OnValueChanged", onValueChanged)
    return s
  end, X, y + 26, CW, 22)
  slider.change = nil
  slider.owner = owner or current
  slider.tip = tip or Helper.Tip(title)
  slider.step, slider.minVal, slider.maxVal = step, low, high
  slider.defaultVal = type(defaultVal) == "number" and defaultVal or nil
  if slider.SetValueStep then slider:SetValueStep(step) end
  slider:SetMinMaxValues(low, high)
  local snappedInitial = snap(initial)
  slider:SetValue(snappedInitial)
  slider.lastValue = snappedInitial
  slider.label:SetText(title); slider.number:SetText(tostring(slider.lastValue))
  local active = isEnabled ~= false
  slider:SetEnabled(active)
  slider:SetAlpha((active and 1 or .42) * (pageDimmed and .65 or 1))
  slider.change = change
  y = y + 58
end

-- The settings window's stand-in for a root builder so a `build` option can show its entries here as tiles.
local Node = {}
Node.__index = Node
local function node(label, action, check, kind)
  return setmetatable({ label = label, action = action, check = check, kind = kind }, Node)
end
function Node:add(child) self[#self + 1] = child; return child end
function Node:CreateButton(label, action) return self:add(node(label, action)) end
function Node:CreateCheckbox(label, check, action) return self:add(node(label, action, check, "check")) end
function Node:CreateRadio(label, check, action) return self:add(node(label, action, check, "radio")) end
function Node:CreateTitle(label) return self:add(node(label, nil, nil, "title")) end
function Node:CreateDivider() end
function Node:SetTooltip(callback) self.tooltip = callback end
function Node:AddInitializer() end

local function inline(root, owner)
  local pending = {}
  local function flush()
    if #pending > 0 then tiles(pending); pending = {} end
  end
  for _, row in ipairs(root) do
    if row.openManager then
      flush()
      truncationNote(row.total, row.noun, row.openManager, row.limit)
    else
      local action = row.action
      if action then
        row.action = function() edit(row.label, action, owner) end
      end
      if row.kind == "title" then flush(); subtitle(row.label)
      elseif #row > 0 then flush(); subtitle(row.label); inline(row, owner)
      elseif not action then flush(); note(row.label)
      else pending[#pending + 1] = row end
    end
  end
  flush()
end

-- Custom editors ------------------------------------------------------------------------------------------

local editors = {}

local directionAxes = { left = { -1, 0 }, up = { 0, 1 }, down = { 0, -1 }, right = { 1, 0 } }
local directionLabels = { auto = "Auto", left = "Left", right = "Right", up = "Up", down = "Down" }
local function directionEditor(spec, option, ctx)
  subtitle(option.label)
  local width = columnSize(5)
  for i, key in ipairs({ "left", "up", "auto", "down", "right" }) do
    local part = widget("direction", function()
      local control = button()
      control.label:ClearAllPoints(); control.label:SetPoint("BOTTOM", 0, 7)
      control.label:SetJustifyH("CENTER")
      control.origin = W.Glyph(control, "circle.png", 8, { .96, .78, .44, 1 })
      control.steps = {}
      for n = 1, 4 do
        control.steps[n] = W.Glyph(control, "circle.png", 5, { .65, .86, .92, .9 })
      end
      control.choiceCard = true
      return control
    end, X + (i - 1) * (width + GAP), y, width, 60)
    local axis = directionAxes[key]
    local dx, dy = axis and axis[1] or 0, axis and axis[2] or 0
    part.origin:ClearAllPoints(); part.origin:SetPoint("CENTER", part, "CENTER", -dx * 8, 8 - dy * 8)
    for n, dot in ipairs(part.steps) do
      dot:ClearAllPoints()
      if axis then dot:SetPoint("CENTER", part.origin, "CENTER", dx * n * 6, dy * n * 6); dot:SetShown(n <= 3)
      else
        local ray = directionAxes[({ "left", "up", "down", "right" })[n]]
        dot:SetPoint("CENTER", part.origin, "CENTER", ray[1] * 7, ray[2] * 7); dot:Show()
      end
    end
    part.label:SetText(directionLabels[key]); tint(part, (Options.Get(spec, option, ctx) or "auto") == key)
    part.tooltip = tipFor(option.label, option.tip)
    part.action = function()
      edit(option.label, function() Options.Set(spec, option, key, ctx) end, Options.Owner(spec, option)); draw()
    end
  end
  y = y + 68
end

-- Minimap fan: layout cards, icons per page, and the button order canvas.
local sampleIcons = { "INV_Misc_Map_01", "INV_Misc_Spyglass_03", "INV_Sword_04", "INV_Misc_Book_09", "INV_Misc_Gem_Sapphire_02", "INV_Misc_Bag_10" }
local styles = { { "fan", "Fan" }, { "grid", "Grid" }, { "line", "Line" } }
local orderCanvas, drawnView, drawnPage, drawnRevision, refreshFaces
local launcherTexture = rtwIcon

local function stopDrag()
  if drag and drag.target then drag.target.dropBorder:Hide() end
  drag = nil
  if ghost then ghost:Hide() end
  if syncWindowUpdate then syncWindowUpdate() end
end

local function dragTarget()
  if not orderCanvas or not scroll:IsMouseOver() then return end
  for _, control in ipairs(orderCanvas.dots) do
    if control:IsShown() and control.entry and control:IsMouseOver() then return control end
  end
  for _, control in ipairs(orderCanvas.pages) do
    if control:IsShown() and control.targetKey and control:IsMouseOver() then return control end
  end
end

local function cardFactory()
  local card = button()
  card.label:ClearAllPoints(); card.label:SetPoint("BOTTOM", 0, 8)
  card.label:SetJustifyH("CENTER")
  card.choiceCard = true
  card.dots = {}
  card.origin = CreateFrame("Frame", nil, card)
  return card
end

local function orderIcon(canvas)
  local b = CreateFrame("Button", nil, canvas)
  b:SetHighlightTexture("Interface\\Buttons\\UI-ActionButton-Border", "ADD")
  W.DropBorder(b)
  b:RegisterForDrag("LeftButton")
  b:SetScript("OnEnter", function(self)
    if drag or not self.entry then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.entry.label)
    GameTooltip:AddLine("Slot " .. self.index, .8, .85, .88)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
  b:SetScript("OnDragStart", function(self)
    if not self.entry then return end
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    drag = { key = self.entry.key, source = self }
    Helper.FanArt.Draw(ghost.icon, self.entry.art, self.entry.icon, self.entry.label)
    ghost.label:SetText(self.entry.label); ghost:Show()
    if syncWindowUpdate then syncWindowUpdate() end
  end)
  b:SetScript("OnDragStop", function()
    if not drag then return end
    local key, target = drag.key, dragTarget()
    stopDrag()
    local to = target and (target.targetKey or target.entry.key)
    if to and key ~= to then
      edit("Button order", function() Helper.PlaceFanButton(key, to) end, "minimapFan")
      if target and target.page then Helper.SetFanPage(target.page) end
    end
    draw()
  end)
  return b
end

local function canvasFactory()
  local canvas = cardFactory()
  canvas:EnableMouse(false)
  canvas.choiceCard = false
  canvas.restFill = { .068, .074, .088, 1 }
  canvas.restBorder = W.colors.border
  tint(canvas, false)
  canvas.pages = {}
  for i, label in ipairs({ "Previous", "Next" }) do
    local b = W.Button(canvas, label)
    b:SetSize(74, 24)
    if i == 1 then b:SetPoint("BOTTOMLEFT", 8, 5) else b:SetPoint("BOTTOMRIGHT", -8, 5) end
    W.DropBorder(b)
    b:SetScript("OnClick", function(self)
      if self.targetKey then Helper.SetFanPage(self.page); draw() end
    end)
    canvas.pages[i] = b
  end
  return canvas
end

-- Include the bag in the bounds even when the live layout had to slide its slots away from a screen edge.
-- Both axes use the same drawing scale.
local function diagram(view, style, count)
  local pts, ox, oy, l, r, b, t = Helper.FanLayout.LayoutInView(count, view, style)
  local hx, hy = view.x - ox, view.y - oy
  return { points = pts, x = hx, y = hy, left = math.min(l, hx - 16), right = math.max(r, hx + 16),
    bottom = math.min(b, hy - 16), top = math.max(t, hy + 16) }
end

local function plot(card, layout, entries, first)
  local count = layout and #layout.points or 0
  for i = count + 1, #card.dots do card.dots[i].entry = nil; card.dots[i]:Hide() end
  card.origin:SetShown(layout ~= nil)
  if not layout then return end
  local width, height = card:GetWidth(), card:GetHeight()
  local scale = math.min(1, (width - 20) / (layout.right - layout.left), (height - 38) / (layout.top - layout.bottom))
  local cx = (width - (layout.left + layout.right) * scale) / 2
  local cy = (height + 20 - (layout.bottom + layout.top) * scale) / 2
  local function placeIcon(frame, x, y2)
    frame:SetSize(32 * scale, 32 * scale)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", card, "BOTTOMLEFT", cx + x * scale, cy + y2 * scale)
  end
  placeIcon(card.origin, layout.x, layout.y)
  for i, pt in ipairs(layout.points) do
    local dotIcon = card.dots[i]
    if not dotIcon then
      dotIcon = card.pages and orderIcon(card) or CreateFrame("Frame", nil, card)
      card.dots[i] = dotIcon
    end
    dotIcon.index = first + i - 1
    dotIcon.entry = entries[dotIcon.index]
    if card.pages then dotIcon:EnableMouse(dotIcon.entry ~= nil) end
    placeIcon(dotIcon, pt[1], pt[2]); dotIcon:Show()
  end
end

editors.fanEditor = function(_, _, _, ownerCard)
  local db = Helper.db.minimapFan
  local entries = Helper.FanButtons(true)
  local view, requested, revision, launcher = Helper.FanView()
  drawnView, drawnPage, drawnRevision = view, requested, revision
  local page, pages, first, count = Helper.FanLayout.PageRange(#entries, db.pageSize, requested)
  local examples = count == 0 and math.min(db.pageSize, #sampleIcons) or count
  local width = columnSize(3)
  local layouts, cards = {}, {}
  if not ownerCard or ownerCard.titleText ~= "Fan layout" then subtitle("Fan layout") end
  for i, choice in ipairs(styles) do
    local style = choice[1]
    layouts[style] = view and diagram(view, style, examples)
    local card = widget("style", cardFactory, X + (i - 1) * (width + GAP), y, width, 90)
    card.label:SetText(choice[2]); tint(card, style == db.style)
    plot(card, layouts[style], entries, first)
    card.tooltip = tipFor(choice[2], "Open the fan in a " .. choice[2]:lower() .. ".")
    card.action = function() edit("Fan layout", function() db.style = style; Helper.RefreshFan() end, "minimapFan"); draw() end
    cards[i] = card
  end
  y = y + 102
  range("Icons per page", 1, 24, db.pageSize, function(value)
    db.pageSize = value; Helper.RefreshFan()
  end, "minimapFan", "How many buttons the fan shows at once. More buttons go on further pages.", true, 1, 15)
  subtitle("Button order")
  if view and count > 0 then
    note(pages > 1 and "Drag onto an icon to reorder, or onto Previous or Next to move between pages."
      or "Drag an icon onto another to move it to that slot.")
  end
  local layout = layouts[db.style] or layouts.fan
  local height = (colW < WIDTH) and 230 or 160
  if layout then
    -- Long vertical layouts can scroll with the page. Keep their drag targets usable.
    local scale = math.min(1, (CW - 20) / (layout.right - layout.left))
    height = math.max(height, math.ceil((layout.top - layout.bottom) * scale) + 38)
  end
  local canvas = widget("preview", canvasFactory, X, y, CW, height)
  orderCanvas = canvas
  plot(canvas, layout, entries, first)
  local caption
  if Helper.fanStandsDown then caption = "The separate MinimapFan addon is using the fan"
  elseif not view then caption = "Waiting for the minimap button"
  elseif count == 0 then caption = "Sample icons · No buttons collected"
  elseif pages > 1 then caption = ("Page %d of %d  ·  Slots %d–%d of %d"):format(page, pages, first, first + count - 1, #entries)
  else caption = ("%d %s"):format(count, count == 1 and "button" or "buttons") end
  canvas.label:SetText(caption)
  for i, b in ipairs(canvas.pages) do
    local dest = i == 1 and entries[first - 1] or nil
    if i == 2 then dest = entries[first + count] end
    b.page = page + (i == 1 and -1 or 1)
    b.targetKey = dest and dest.key
    b:SetEnabled(dest ~= nil); b:SetAlpha(dest and 1 or .42); b:SetShown(view ~= nil and pages > 1)
  end
  cards[#cards + 1] = canvas
  local bagArt
  refreshFaces = function(force)
    if not view then return end
    local current2 = Helper.FanArt.Capture(launcher)
    if force or not Helper.FanArt.Same(bagArt, current2) then
      bagArt = current2
      for _, card in ipairs(cards) do Helper.FanArt.Draw(card.origin, bagArt, launcherTexture) end
    end
    for i = 1, examples do
      local entry = entries[first + i - 1]
      local art = entry and Helper.FanArt.Capture(entry.button)
      if force or (entry and not Helper.FanArt.Same(entry.art, art)) then
        if entry then entry.art = art end
        for _, card in ipairs(cards) do
          if entry then Helper.FanArt.Draw(card.dots[i], art, entry.icon, entry.label)
          else Helper.FanArt.Draw(card.dots[i], nil, "Interface\\Icons\\" .. sampleIcons[i]) end
        end
      end
    end
  end
  refreshFaces(true)
  y = y + height + 8
end

-- Every button the fan found: ticked ones go in the fan, unticked ones stay on the minimap.
editors.fanButtons = function(_, option, _, card)
  local openMgr = function()
    if Helper.OpenMinimapManager then Helper.OpenMinimapManager()
    elseif Helper.Managers and Helper.Managers.OpenMinimapButtons then Helper.Managers.OpenMinimapButtons() end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage all...",
      tip = "Open the searchable Minimap Buttons Manager.",
      run = openMgr,
    }
  end
  if not card or card.titleText ~= option.label then subtitle(option.label) end
  local list = Helper.FanEntries and Helper.FanEntries() or {}
  if #list == 0 then note("No minimap buttons found yet.") return end
  local rows = {}
  local shown = math.min(#list, PREVIEW_LIMIT)
  for idx = 1, shown do
    local entry = list[idx]
    local key, ignored = entry.key, entry.ignored
    rows[#rows + 1] = { label = entry.label, kind = "check", check = function() return not ignored end,
      tooltip = tipFor(entry.label, ignored and "On the minimap. Tick it to put it in the fan." or ("In the fan (" .. key .. "). Untick it to leave it on the minimap.")),
      action = function() edit(entry.label, function() Helper.SetFanIgnored(key, not ignored) end, "minimapFan") end }
  end
  tiles(rows, CW < 460 and 1 or nil, CW < 460 and 32 or 34)
  if #list > PREVIEW_LIMIT then
    truncationNote(#list, "minimap buttons", openMgr)
  end
end

editors.mailRecipients = function(_, option, _, card)
  local db = Helper.db.mailbox
  local openMgr = function(tab)
    if Helper.Mailbox and Helper.Mailbox.OpenManager then Helper.Mailbox.OpenManager(tab)
    elseif Helper.Managers and Helper.Managers.OpenMailbox then Helper.Managers.OpenMailbox(tab) end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage all...",
      tip = "Open the searchable Mailbox Recipients & Favorites Manager.",
      run = function() openMgr() end,
    }
  end
  if not card or card.titleText ~= option.label then subtitle(option.label) end
  local alts, recent
  if Helper.Mailbox and Helper.Mailbox.Recipients then
    alts, recent = Helper.Mailbox.Recipients()
  else
    alts, recent = {}, db and db.recent or {}
  end
  local favorites = (Helper.Mailbox and Helper.Mailbox.Favorites and Helper.Mailbox.Favorites()) or {}
  if #favorites > 0 then
    subtitle(("Favorites (%d)"):format(#favorites))
    local shownFav = math.min(#favorites, PREVIEW_LIMIT)
    for idx = 1, shownFav do
      local favName = favorites[idx]
      local row = widget("mailFav", function()
        local part = CreateFrame("Frame", nil, content)
        local c = W.colors.divider
        local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
        line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
        part.name = W.Font(part, "body")
        part.name:SetPoint("LEFT", 4, 0); part.name:SetPoint("RIGHT", -84, 0)
        if part.name.SetWordWrap then part.name:SetWordWrap(false) end
        part.remove = W.Button(part, "Unstar"); part.remove:SetSize(74, 24); part.remove:SetPoint("RIGHT")
        return part
      end, X, y, CW, 32)
      row.name:SetText(favName)
      row.remove:SetScript("OnClick", function()
        if Helper.Mailbox and Helper.Mailbox.RemoveFavorite then Helper.Mailbox.RemoveFavorite(favName) end
        draw()
      end)
      y = y + 32
    end
    if #favorites > PREVIEW_LIMIT then
      truncationNote(#favorites, "favorites", function() openMgr("fav") end)
    end
    y = y + 6
  end
  subtitle(("Recent recipients (%d)"):format(#recent))
  if #recent == 0 then
    note("No recent recipients saved. Anyone you mail (other than your own alts) appears here.")
  else
    local shownRecent = math.min(#recent, PREVIEW_LIMIT)
    for idx = 1, shownRecent do
      local target = recent[idx]
      local row = widget("mailRecipient", function()
        local part = CreateFrame("Frame", nil, content)
        local c = W.colors.divider
        local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
        line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
        part.name = W.Font(part, "body")
        part.name:SetPoint("LEFT", 4, 0); part.name:SetPoint("RIGHT", -84, 0)
        if part.name.SetWordWrap then part.name:SetWordWrap(false) end
        part.remove = W.Button(part, "Remove"); part.remove:SetSize(74, 24); part.remove:SetPoint("RIGHT")
        return part
      end, X, y, CW, 34)
      row.name:SetText(target)
      row.remove:SetScript("OnClick", function()
        edit("Remove recent recipient", function()
          if Helper.Mailbox and Helper.Mailbox.RemoveRecent then
            Helper.Mailbox.RemoveRecent(target)
          elseif type(db and db.recent) == "table" then
            local lower = target:lower()
            for i = #db.recent, 1, -1 do
              if type(db.recent[i]) ~= "string" or db.recent[i]:lower() == lower then
                table.remove(db.recent, i)
              end
            end
          end
        end, "mailbox")
        draw()
      end)
      y = y + 34
    end
    if #recent > PREVIEW_LIMIT then
      truncationNote(#recent, "recent recipients", function() openMgr("recent") end)
    end
  end
  y = y + 6
  subtitle(("Account alts (%d)"):format(#alts))
  if #alts == 0 then
    note("Log in on another character on this account to add them to the Send Mail picker.")
  else
    local shownAlts = math.min(#alts, PREVIEW_LIMIT)
    for idx = 1, shownAlts do
      local alt = alts[idx]
      local row = widget("mailAlt", function()
        local part = CreateFrame("Frame", nil, content)
        local c = W.colors.divider
        local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
        line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
        part.name = W.Font(part, "small")
        part.name:SetPoint("LEFT", 4, 0); part.name:SetPoint("RIGHT", -8, 0)
        if part.name.SetWordWrap then part.name:SetWordWrap(false) end
        return part
      end, X, y, CW, 26)
      row.name:SetText(type(alt) == "table" and (alt.label or alt.target or "") or tostring(alt))
      y = y + 26
    end
    if #alts > PREVIEW_LIMIT then
      truncationNote(#alts, "account alts", function() openMgr("alts") end)
    end
    y = y + 4
    note("Account characters are detected automatically and always stay in the Send Mail picker.")
  end
end

editors.vendorItems = function(_, option, _, card)
  local db = Helper.db.vendor
  local openMgr = function()
    if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager() end
  end
  if not card or card.titleText ~= option.label then subtitle(option.label) end
  local drop = widget("drop", function()
    local zone = button()
    zone.restFill = { .068, .074, .088, 1 }
    zone.restBorder = W.colors.accentBorder
    local badge = W.IconBadge(zone, "Interface\\Icons\\INV_Misc_Bag_10", 26, 38)
    badge:SetPoint("LEFT", 12, 0)
    zone.label:ClearAllPoints(); zone.label:SetPoint("LEFT", 60, 8); zone.label:SetPoint("RIGHT", -12, 8)
    zone.label:SetTextColor(unpack(W.colors.text))
    zone.label:SetText("Drop an item here")
    local hint = W.Font(zone, "dim"); hint:SetPoint("LEFT", 60, -9); hint:SetPoint("RIGHT", -12, -9)
    if hint.SetWordWrap then hint:SetWordWrap(true) end
    hint:SetText("Drag a saleable white or green item from your bags to remember it.")
    zone:SetScript("OnReceiveDrag", function() Helper.Vendor.DropBagItem() end)
    zone:SetScript("OnClick", function() if GetCursorInfo() == "item" then Helper.Vendor.DropBagItem() end end)
    return zone
  end, X, y, CW, 60)
  tint(drop, false)
  y = y + 68
  local items = {}
  for id, name in pairs(db.included) do
    local label = Helper.Vendor.Label and Helper.Vendor.Label(id) or (type(name) == "string" and name or ("Item #" .. id))
    items[#items + 1] = { id = id, name = label, sort = plainSortKey(label) }
  end
  table.sort(items, function(a, b) if a.sort ~= b.sort then return a.sort < b.sort end return a.id < b.id end)
  local listHeader = widget("vendorListHeader", function()
    local bar = CreateFrame("Frame", nil, content)
    bar.title = W.Font(bar, "body"); bar.title:SetPoint("LEFT")
    bar.pick = W.Button(bar, "Manage all..."); bar.pick:SetSize(118, 26); bar.pick:SetPoint("RIGHT")
    bar.pick:SetScript("OnClick", function()
      if Helper.Vendor and Helper.Vendor.OpenItemsManager then Helper.Vendor.OpenItemsManager() end
    end)
    return bar
  end, X, y, CW, 28)
  listHeader.title:SetText(("Remembered items (%d)"):format(#items))
  listHeader.pick.label:SetText("Manage all...")
  y = y + 34
  local shown = math.min(#items, PREVIEW_LIMIT)
  for idx = 1, shown do
    local item = items[idx]
    local row = widget("vendorItem", function()
      local part = CreateFrame("Button", nil, content)
      if part.RegisterForClicks then part:RegisterForClicks("LeftButtonUp") end
      local c = W.colors.divider
      local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
      line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
      part.icon = W.Icon(part, questionMark, 22); part.icon:SetPoint("LEFT", 4, 0)
      part.name = W.Font(part, "body"); part.name:SetPoint("LEFT", 36, 0); part.name:SetPoint("RIGHT", -84, 0)
      part.remove = W.Button(part, "Remove"); part.remove:SetSize(74, 26); part.remove:SetPoint("RIGHT")
      part:SetScript("OnClick", function(self) handleModifiedLink(self._linkID, self._linkText, false) end)
      return part
    end, X, y, CW, 36)
    row._linkID, row._linkText = item.id, item.name
    row.icon:SetTexture((C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item.id)) or questionMark)
    row.name:SetText(item.name)
    row.remove:SetScript("OnClick", function() edit("Remove vendor item", function() Helper.Vendor.SetIncluded(item.id, nil) end, "vendor"); draw() end)
    y = y + 36
  end
  if #items == 0 then
    note("No white or green items chosen for automatic sale.")
  elseif #items > PREVIEW_LIMIT then
    truncationNote(#items, nil, openMgr)
  end
end

local spellPickerOpen = false
editors.keptSpells = function(_, option, _, card)
  local db = Helper.db.maxSpells
  local openMgr = function(tab)
    if Helper.MaxSpells and Helper.MaxSpells.OpenManager then Helper.MaxSpells.OpenManager(tab)
    elseif Helper.Managers and Helper.Managers.OpenSpellRanks then Helper.Managers.OpenSpellRanks(tab) end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage all...",
      tip = "Open the searchable Spell Ranks Manager.",
      run = function() openMgr() end,
    }
  end
  subtitle(option.label)
  local drop = widget("spellDrop", function()
    local zone = button()
    zone.restFill = { .068, .074, .088, 1 }
    zone.restBorder = W.colors.accentBorder
    local badge = W.IconBadge(zone, "Interface\\Icons\\INV_Misc_Book_03", 26, 38)
    badge:SetPoint("LEFT", 12, 0)
    zone.label:ClearAllPoints(); zone.label:SetPoint("LEFT", 60, 8); zone.label:SetPoint("RIGHT", -12, 8)
    zone.label:SetTextColor(unpack(W.colors.text))
    zone.label:SetText("Drop a spell here")
    local hint = W.Font(zone, "dim"); hint:SetPoint("LEFT", 60, -9); hint:SetPoint("RIGHT", -12, -9)
    if hint.SetWordWrap then hint:SetWordWrap(true) end
    hint:SetText("Drag a ranked spell from your spellbook or action bar to keep it at that rank.")
    local function acceptCursorSpell()
      local ms = Helper.MaxSpells
      if not (ms and ms.CursorSpell) then return end
      local id, label = ms.CursorSpell()
      if not id then return end
      if not (InCombatLockdown and InCombatLockdown()) then pcall(ClearCursor) end
      edit("Keep lower rank", function() ms.SetKept(id, true, label) end, "maxSpells")
      draw()
    end
    zone:SetScript("OnReceiveDrag", acceptCursorSpell)
    zone:SetScript("OnClick", function() if GetCursorInfo and GetCursorInfo() == "spell" then acceptCursorSpell() end end)
    return zone
  end, X, y, CW, 60)
  tint(drop, false)
  y = y + 68
  local entries = {}
  for id, stored in pairs(type(db.keepRanks) == "table" and db.keepRanks or {}) do
    local label = Helper.MaxSpells and Helper.MaxSpells.Label and Helper.MaxSpells.Label(id)
      or (type(stored) == "string" and stored or ("Spell #" .. id))
    entries[#entries + 1] = { id = id, label = label, sort = plainSortKey(label) }
  end
  table.sort(entries, function(a, b) if a.sort ~= b.sort then return a.sort < b.sort end return a.id < b.id end)
  local listHeader = widget("spellListHeader", function()
    local bar = CreateFrame("Frame", nil, content)
    bar.title = W.Font(bar, "body"); bar.title:SetPoint("LEFT")
    bar.pick = W.Button(bar, ""); bar.pick:SetSize(166, 26); bar.pick:SetPoint("RIGHT")
    bar.pick:SetScript("OnClick", function() spellPickerOpen = not spellPickerOpen; draw() end)
    return bar
  end, X, y, CW, 28)
  listHeader.title:SetText(("Kept lower ranks (%d)"):format(#entries))
  listHeader.pick.label:SetText(spellPickerOpen and "Hide spellbook choices" or "Choose from spellbook...")
  y = y + 34
  local shown = math.min(#entries, PREVIEW_LIMIT)
  for idx = 1, shown do
    local entry = entries[idx]
    local row = widget("keptSpell", function()
      local part = CreateFrame("Button", nil, content)
      if part.RegisterForClicks then part:RegisterForClicks("LeftButtonUp") end
      local c = W.colors.divider
      local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
      line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
      part.icon = W.Icon(part, questionMark, 22); part.icon:SetPoint("LEFT", 4, 0)
      part.name = W.Font(part, "body"); part.name:SetPoint("LEFT", 36, 0); part.name:SetPoint("RIGHT", -84, 0)
      part.remove = W.Button(part, "Remove"); part.remove:SetSize(74, 26); part.remove:SetPoint("RIGHT")
      part:SetScript("OnClick", function(self) handleModifiedLink(self._linkID, self._linkText, true) end)
      return part
    end, X, y, CW, 36)
    row._linkID, row._linkText = entry.id, entry.label
    row.icon:SetTexture((Helper.MaxSpells and Helper.MaxSpells.Icon and Helper.MaxSpells.Icon(entry.id)) or questionMark)
    row.name:SetText(entry.label)
    row.remove:SetScript("OnClick", function()
      edit("Remove kept spell", function()
        if Helper.MaxSpells and Helper.MaxSpells.SetKept then Helper.MaxSpells.SetKept(entry.id, false)
        elseif type(db.keepRanks) == "table" then db.keepRanks[entry.id] = nil end
      end, "maxSpells")
      draw()
    end)
    y = y + 36
  end
  if #entries == 0 then
    note("No individually kept lower-rank spells.")
  elseif #entries > PREVIEW_LIMIT then
    truncationNote(#entries, nil, function() openMgr("pinned") end)
  end
  if spellPickerOpen then
    local rawChoices = Helper.MaxSpells and Helper.MaxSpells.LowerRankChoices and Helper.MaxSpells.LowerRankChoices() or {}
    local choices = {}
    local shownChoices = math.min(#rawChoices, PREVIEW_LIMIT)
    for idx = 1, shownChoices do
      local choice = rawChoices[idx]
      local id, label = choice.id, choice.label
      local text = choice.onBar and (label .. "  (on bar)") or label
      choices[#choices + 1] = node(text, function()
        edit("Keep lower rank", function()
          if Helper.MaxSpells and Helper.MaxSpells.SetKept then Helper.MaxSpells.SetKept(id, true, label) end
        end, "maxSpells")
      end)
    end
    if #rawChoices == 0 then
      note("No other lower-rank spells available in your spellbook.")
    else
      tiles(choices)
      if #rawChoices > PREVIEW_LIMIT then
        truncationNote(#rawChoices, "spellbook choices", function() openMgr("all") end)
      end
    end
  end
end

editors.protection = function(_, option, _, card)
  local db = Helper.db.destroy
  local openMgr = function(tab)
    if Helper.Destroy and Helper.Destroy.OpenManager then Helper.Destroy.OpenManager(tab)
    elseif Helper.Managers and Helper.Managers.OpenQuickDestroy then Helper.Managers.OpenQuickDestroy(tab) end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage all...",
      tip = "Open the searchable Quick Destroy Lists Manager.",
      run = function() openMgr() end,
    }
  end
  subtitle(option.label)
  local list = db.keep or {}
  local item = Helper.Destroy.CurrentItem and Helper.Destroy.CurrentItem()
  local zone = widget("protectDrop", function()
    local b = button()
    b.restFill = { .068, .074, .088, 1 }
    b.restBorder = W.colors.accentBorder
    b:SetScript("OnReceiveDrag", function()
      local id, link = Helper.CursorBagItem()
      if not id then return end
      ClearCursor()
      edit("Protect item", function() Helper.Destroy.Keep(id, link) end, "destroy")
      draw()
    end)
    b:SetScript("OnClick", function(self)
      if GetCursorInfo and GetCursorInfo() == "item" then self:GetScript("OnReceiveDrag")(self) end
    end)
    b.label:SetTextColor(unpack(W.colors.text))
    b.label:SetText("Drag a bag item here to protect it")
    return b
  end, X, y, CW, 36)
  tint(zone, false); y = y + 42
  if item and item.itemID then
    tiles({ node("Protect " .. (item.link or ("item #" .. item.itemID)), function()
      edit("Protect item", function() Helper.Destroy.Keep(item.itemID, item.link) end, "destroy")
    end) }, 1)
  end
  local entries = {}
  for id, value in pairs(list) do
    local name = type(value) == "string" and value or C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    local label = name or ("Item #" .. id)
    entries[#entries + 1] = { id = id, name = label, sort = plainSortKey(label) }
  end
  table.sort(entries, function(a, b) if a.sort ~= b.sort then return a.sort < b.sort end return a.id < b.id end)
  if #entries == 0 then note("No protected items.") end
  local shown = math.min(#entries, PREVIEW_LIMIT)
  for idx = 1, shown do
    local entry = entries[idx]
    local row = widget("keptItem", function()
      local f = CreateFrame("Button", nil, content)
      if f.RegisterForClicks then f:RegisterForClicks("LeftButtonUp") end
      local c = W.colors.divider
      local line = W.Solid(f, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
      line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
      f.art = W.Icon(f, questionMark, 22); f.art:SetPoint("LEFT", 4, 0)
      f.name = W.Font(f, "body"); f.name:SetPoint("LEFT", f.art, "RIGHT", 10, 0); f.name:SetPoint("RIGHT", -150, 0)
      f.remove = W.Button(f, "Remove protection"); f.remove:SetSize(136, 26); f.remove:SetPoint("RIGHT")
      f:SetScript("OnClick", function(self) handleModifiedLink(self._linkID, self._linkText, false) end)
      return f
    end, X, y, CW, 36)
    row._linkID, row._linkText = entry.id, entry.name
    row.name:SetText(entry.name)
    row.art:SetTexture(C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(entry.id) or questionMark)
    row.remove:SetScript("OnClick", function()
      edit("Remove protection", function() db.keep[entry.id] = nil; Helper.Destroy.Refresh() end, "destroy")
      draw()
    end)
    y = y + 36
  end
  if #entries > PREVIEW_LIMIT then
    truncationNote(#entries, "protected items", function() openMgr("keep") end)
  end
  y = y + 4
  note("Protected items stay in your bags. Removing protection lets eligible items appear again.")
end

editors.profiles = function(_, option, ctx, card)
  local bars, ui = Helper.BarLayouts, Helper.BarUI
  local spec = ctx.spec
  local openMgr = function()
    if Helper.BarLayouts and Helper.BarLayouts.OpenManager then Helper.BarLayouts.OpenManager()
    elseif Helper.Managers and Helper.Managers.OpenBarProfiles then Helper.Managers.OpenBarProfiles() end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage all...",
      tip = "Open the searchable Bar Profiles Manager.",
      run = openMgr,
    }
  end
  if not card or card.titleText ~= option.label then subtitle(option.label) end
  if not spec then note("Can't tell which spec is active."); return end
  local own, other = bars.Profiles(spec)
  if #own + #other == 0 then note("Save your current bars to create a profile."); return end
  local ordered = {}
  for _, group in ipairs({ own, other }) do
    for _, entry in ipairs(group) do
      if entry.active == true then ordered[#ordered + 1] = entry end
    end
  end
  for _, group in ipairs({ own, other }) do
    for _, entry in ipairs(group) do
      if entry.active ~= true then ordered[#ordered + 1] = entry end
    end
  end
  local shown = math.min(#ordered, PREVIEW_LIMIT)
  for idx = 1, shown do
    local entry = ordered[idx]
    local part = widget("profile", function()
      local row = CreateFrame("Frame", nil, content)
      local c = W.colors.divider
      local line = W.Solid(row, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
      line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
      row.check = W.Glyph(row, "icon_check.png", 15, W.colors.on)
      row.check:SetPoint("LEFT", 4, 0)
      row.label = W.Font(row, "body"); row.label:SetPoint("LEFT", 26, 0)
      row.label:SetPoint("RIGHT", row, "RIGHT", -190, 0); row.label:SetWordWrap(false)
      row.actions = {}
      for i, title in ipairs({ "Load", "Rename", "Delete" }) do
        local btn = W.Button(row, title, i == 3 and "danger" or nil)
        btn:SetSize(58, 26); btn:SetPoint("RIGHT", -2 - (3 - i) * 62, 0)
        row.actions[i] = btn
      end
      return row
    end, X, y, CW, 40)
    local name = entry.name
    part.check:SetShown(entry.active == true)
    if entry.spec ~= spec then name = name .. "  (" .. bars.SpecName(entry.spec) .. ")" end
    part.label:SetText(name)
    part.label:SetTextColor(unpack(entry.active and W.colors.text or W.colors.label))
    part.actions[1]:SetScript("OnClick", function() bars.Load(entry.key, spec); draw() end)
    part.actions[2]:SetScript("OnClick", function() ui.AskRename(entry.name) end)
    part.actions[3]:SetScript("OnClick", function() ui.AskDelete(entry.name) end)
    y = y + 40
  end
  if #ordered > PREVIEW_LIMIT then
    truncationNote(#ordered, "profiles", openMgr)
  end
end

local function markerExample()
  local panel = CreateFrame("Frame", nil, content)
  panel.bg, panel.border = W.Surface(panel, "md", { .068, .074, .088, 1 }, W.colors.border)
  panel.bar = panel:CreateTexture(nil, "ARTWORK")
  W.Slice(panel.bar, "pill_fill.png", 12, 6, 12, 6)
  W.SetColor(panel.bar, .58, .18, .20, 1)
  panel.bar:SetSize(128, 18); panel.bar:SetPoint("CENTER", 0, -12)
  panel.name = W.Font(panel, "small"); panel.name:SetPoint("CENTER", panel.bar)
  panel.name:SetTextColor(1, 1, 1, 1)
  panel.icon = panel:CreateTexture(nil, "ARTWORK")
  if Helper.QuestMarkers and Helper.QuestMarkers.attachBadge then
    Helper.QuestMarkers.attachBadge(panel, panel.icon)
  end
  return panel
end

editors.questSamples = function()
  local db = Helper.db.questKills
  questSampleIcons = {}
  local width = columnSize(2)
  for i, kind in ipairs({ "kill", "loot" }) do
    local panel = widget("markerSample", markerExample, X + (i - 1) * (width + GAP), y, width, 92)
    panel.name:SetText(kind == "kill" and "Kill objective" or "Loot source")
    local art = questionMark
    for _, candidate in ipairs(Helper.QuestMarkers and Helper.QuestMarkers.icons or {}) do
      if candidate.key == db[kind .. "Icon"] then art = candidate.texture; break end
    end
    panel.icon:SetTexture(art)
    local size = db.size or 22
    local barW = (db.placement == "left" or db.placement == "right")
      and math.min(128, math.max(48, width - 2 * (size + 10)))
      or math.min(128, math.max(48, width - 20))
    panel.bar:SetWidth(barW)
    panel.icon:ClearAllPoints()
    if db.placement == "above" then panel.icon:SetPoint("BOTTOM", panel.bar, "TOP", 0, 3)
    elseif db.placement == "right" then panel.icon:SetPoint("LEFT", panel.bar, "RIGHT", 5, 0)
    else panel.icon:SetPoint("RIGHT", panel.bar, "LEFT", -5, 0) end
    panel.icon:SetSize(size, size)
    local sampleCount = i == 1 and 4 or 2
    if Helper.QuestMarkers and Helper.QuestMarkers.updateBadge then
      if not panel.countBg and Helper.QuestMarkers.attachBadge then
        Helper.QuestMarkers.attachBadge(panel, panel.icon)
      end
      Helper.QuestMarkers.updateBadge(panel, sampleCount, size, db.showCount ~= false)
    end
    questSampleIcons[i] = { icon = panel.icon, panel = panel, width = width, sampleCount = sampleCount }
  end
  y = y + 100
end

editors.characterCopy = function(_, _, _, card)
  local openMgr = function()
    if Helper.Characters and Helper.Characters.OpenManager then Helper.Characters.OpenManager()
    elseif Helper.Managers and Helper.Managers.OpenCharacters then Helper.Managers.OpenCharacters() end
  end
  if card then
    card.headerActions[#card.headerActions + 1] = {
      label = "Manage characters...",
      tip = "Open the searchable Characters Copy & Cleanup Manager.",
      run = openMgr,
    }
  end
  if card and #card.actions > 0 then
    y = y + 4
    actionRow(card.actions)
    card.actions = {}
    y = y + 6
  end
  subtitle("Character settings")
  note("Auto-sell & auto-repair, Loot rolls, Quick destroy, Auto-open, Spell ranks, and Talk & quests are saved per character. Flight timer, Fast loot, Mailbox, Quest markers, Gather tooltips, Minimap buttons, and frame positions are shared account-wide.")
  local others = Helper.Characters and Helper.Characters.List() or {}
  if #others == 0 then
    note("Log in on another character to copy per-character settings and item lists between characters.")
    return
  end
  local rows = {}
  local shown = math.min(#others, PREVIEW_LIMIT)
  for idx = 1, shown do
    local info = others[idx]
    local charKey = info.key
    rows[#rows + 1] = {
      label = "Copy from " .. info.label,
      tooltip = tipFor("Copy from " .. info.label, "Copies Auto-sell & auto-repair, Loot rolls, Quick destroy, Auto-open, Spell ranks, and Talk & quests settings and item lists from this character. Undo takes it back."),
      action = function()
        if Helper.Characters then
          inWindowEdit = true
          local ok, err = pcall(Helper.Characters.CopyAll, charKey)
          inWindowEdit = false
          if not ok then error(err, 0) end
        end
      end,
    }
  end
  tiles(rows, #rows == 1 and 1 or 2)
  if #others > PREVIEW_LIMIT then
    truncationNote(#others, "characters", openMgr)
  end
end

function bindState.stop()
  local cap = bindState.capture
  if cap and cap.frame then
    local f = cap.frame
    if f.SetScript then
      pcall(f.SetScript, f, "OnKeyDown", nil)
      pcall(f.SetScript, f, "OnKeyUp", nil)
      pcall(f.SetScript, f, "OnMouseDown", nil)
    end
    if f.EnableKeyboard then pcall(f.EnableKeyboard, f, false) end
    if f.SetPropagateKeyboardInput then
      if not (type(InCombatLockdown) == "function" and InCombatLockdown() == true) then
        pcall(f.SetPropagateKeyboardInput, f, true)
      else
        bindState.restoreProp = bindState.restoreProp or {}
        bindState.restoreProp[f] = true
      end
    end
  end
  bindState.capture = nil
end

local MODIFIER_KEYS = {
  LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true,
  LALT = true, RALT = true, LMETA = true, RMETA = true,
}

local BIND_SLOTS = {
  { kind = "need", title = "Need (#1)", cmd = "READYTOWORK_LOOT_NEED", border = { 0.22, 0.92, 0.48, 0.72 }, labelColor = { 0.72, 1.0, 0.80, 1 } },
  { kind = "greed", title = "Greed (#1)", cmd = "READYTOWORK_LOOT_GREED", border = { 1.00, 0.82, 0.22, 0.72 }, labelColor = { 1.0, 0.92, 0.65, 1 } },
  { kind = "pass", title = "Pass (#1)", cmd = "READYTOWORK_LOOT_PASS", border = { 0.98, 0.34, 0.36, 0.72 }, labelColor = { 1.0, 0.76, 0.76, 1 } },
}

local function buildBindCombo(key)
  local converted = key
  if type(_G.GetConvertedKeyOrButton) == "function" then
    local ok, res = pcall(_G.GetConvertedKeyOrButton, key)
    if ok and type(res) == "string" and res ~= "" then converted = res end
  elseif key == "MiddleButton" then
    converted = "BUTTON3"
  end
  local parts = {}
  if type(IsControlKeyDown) == "function" and IsControlKeyDown() then parts[#parts + 1] = "CTRL" end
  if type(IsShiftKeyDown) == "function" and IsShiftKeyDown() then parts[#parts + 1] = "SHIFT" end
  if type(IsAltKeyDown) == "function" and IsAltKeyDown() then parts[#parts + 1] = "ALT" end
  parts[#parts + 1] = converted:upper()
  return table.concat(parts, "-")
end

local function readLootBind(slot)
  if Helper.LootRoll and Helper.LootRoll.GetBind then
    return Helper.LootRoll.GetBind(slot.kind)
  end
  if type(GetBindingKey) == "function" then
    local ok, k = pcall(GetBindingKey, slot.cmd)
    if ok and type(k) == "string" and k ~= "" then return k, k end
  end
  return nil, nil
end

editors.lootRollBinds = function(_, option)
  subtitle(option.label)
  local tileW = columnSize(3)
  local tileH = 54
  for idx, slot in ipairs(BIND_SLOTS) do
    local x = X + (idx - 1) * (tileW + GAP)
    local tile = widget("lootRollBindTile", function()
      local b = CreateFrame("Button", nil, content)
      b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      b.bg, b.border = W.Surface(b, "md", W.colors.surface, W.colors.border)
      W.Highlight(b, "md")
      b.title = W.Font(b, "small")
      b.title:SetPoint("TOPLEFT", 4, -9)
      b.title:SetPoint("TOPRIGHT", -4, -9)
      b.title:SetHeight(14)
      b.title:SetJustifyH("CENTER")
      if b.title.SetWordWrap then b.title:SetWordWrap(false) end
      b.key = W.Font(b, "body")
      b.key:SetPoint("BOTTOMLEFT", 4, 9)
      b.key:SetPoint("BOTTOMRIGHT", -4, 9)
      b.key:SetHeight(16)
      b.key:SetJustifyH("CENTER")
      if b.key.SetWordWrap then b.key:SetWordWrap(false) end
      b:SetScript("OnHide", function(self)
        if bindState.capture and bindState.capture.frame == self then
          bindState.stop()
        else
          self:SetScript("OnKeyDown", nil)
          self:SetScript("OnKeyUp", nil)
          self:SetScript("OnMouseDown", nil)
          if self.EnableKeyboard then pcall(self.EnableKeyboard, self, false) end
        end
      end)
      return b
    end, x, y, tileW, tileH)

    local kind = slot.kind
    local capturingThis = bindState.capture ~= nil and bindState.capture.kind == kind
    local _, pretty = readLootBind(slot)
    tile.title:SetText(slot.title)
    tile.title:SetTextColor(unpack(slot.labelColor))

    local inCombat = type(InCombatLockdown) == "function" and InCombatLockdown() == true
    if capturingThis and inCombat then
      bindState.stop()
      capturingThis = false
    end
    if capturingThis then
      bindState.capture.frame = tile
      tile.key:SetText("Press a key...")
      tile.key:SetTextColor(1.0, 0.86, 0.25)
      if tile.border then W.SetColor(tile.border, 1.0, 0.86, 0.25, 0.95) end
      tile:SetScript("OnKeyDown", function(_, key)
        local cap = bindState.capture
        if not cap or cap.kind ~= kind or type(key) ~= "string" then return end
        if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
          bindState.stop(); draw(); return
        end
        if key == "ESCAPE" then
          bindState.stop()
          draw()
          return
        end
        if key == "BACKSPACE" or key == "DELETE" then
          bindState.stop()
          if Helper.LootRoll and Helper.LootRoll.ClearBind then Helper.LootRoll.ClearBind(kind) end
          draw()
          return
        end
        if MODIFIER_KEYS[key] then return end
        cap.pending = { combo = buildBindCombo(key), key = key }
      end)
      tile:SetScript("OnKeyUp", function(_, key)
        local cap = bindState.capture
        if not cap or cap.kind ~= kind or not cap.pending then return end
        if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
          bindState.stop(); draw(); return
        end
        if key ~= cap.pending.key then return end
        local combo = cap.pending.combo
        bindState.stop()
        if Helper.LootRoll and Helper.LootRoll.SetBind then Helper.LootRoll.SetBind(kind, combo) end
        draw()
      end)
      tile:SetScript("OnMouseDown", function(_, mouse)
        local cap = bindState.capture
        if not cap or cap.kind ~= kind then return end
        if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
          bindState.stop(); draw(); return
        end
        if mouse == "MiddleButton" or mouse == "Button4" or mouse == "Button5" then
          local combo = buildBindCombo(mouse)
          bindState.stop()
          if Helper.LootRoll and Helper.LootRoll.SetBind then Helper.LootRoll.SetBind(kind, combo) end
          draw()
        end
      end)
      if tile.EnableKeyboard then pcall(tile.EnableKeyboard, tile, true) end
      if tile.SetPropagateKeyboardInput then
        pcall(tile.SetPropagateKeyboardInput, tile, false)
        tile._propDisabled = true
      end
    else
      -- Detach keyboard scripts BEFORE EnableKeyboard(false): in WoW, setting a non-nil OnKeyDown/OnKeyUp
      -- implicitly enables keyboard capture with PropagateKeyboardInput=false and locks out WASD/Space.
      tile:SetScript("OnKeyDown", nil)
      tile:SetScript("OnKeyUp", nil)
      tile:SetScript("OnMouseDown", nil)
      if tile.EnableKeyboard then pcall(tile.EnableKeyboard, tile, false) end
      if tile._propDisabled and tile.SetPropagateKeyboardInput and not inCombat then
        pcall(tile.SetPropagateKeyboardInput, tile, true)
        tile._propDisabled = nil
      end
      if pretty then
        tile.key:SetText(pretty)
        tile.key:SetTextColor(unpack(W.colors.text))
        if tile.border then W.SetColor(tile.border, unpack(slot.border)) end
      else
        tile.key:SetText("Not bound")
        tile.key:SetTextColor(unpack(W.colors.dim))
        if tile.border then W.SetColor(tile.border, unpack(W.colors.border)) end
      end
    end

    tile:SetScript("OnClick", function(self, mouse)
      if type(InCombatLockdown) == "function" and InCombatLockdown() == true then
        Helper.Print("Cannot change keybinds during combat.")
        return
      end
      clearSearchFocus()
      if mouse == "RightButton" then
        bindState.stop()
        if Helper.LootRoll and Helper.LootRoll.ClearBind then Helper.LootRoll.ClearBind(kind) end
        draw()
        return
      end
      if bindState.capture and bindState.capture.kind == kind then
        bindState.stop()
        draw()
        return
      end
      bindState.stop()
      bindState.capture = { kind = kind, frame = self, pending = nil }
      draw()
    end)

    W.Tooltip(tile, slot.title, "Left-click and press a key (or modifier + key) to bind item #1 in the roll queue. Right-click to clear. Esc cancels.", "ANCHOR_TOP")
  end
  y = y + tileH + 8

  local bar = widget("lootRollBindFooter", function()
    local f = CreateFrame("Frame", nil, content)
    f.hint = W.Font(f, "dim")
    f.hint:SetPoint("LEFT", 0, 0); f.hint:SetPoint("RIGHT", -152, 0)
    f.hint:SetJustifyH("LEFT")
    if f.hint.SetWordWrap then f.hint:SetWordWrap(false) end
    f.openBtn = W.Button(f, "Blizzard keybindings")
    f.openBtn:SetSize(144, 24); f.openBtn:SetPoint("RIGHT", 0, 0)
    f.openBtn:SetScript("OnClick", function()
      bindState.stop()
      if Helper.OpenKeyBindings then Helper.OpenKeyBindings() end
    end)
    return f
  end, X, y, CW, 28)
  bar.hint:SetText("Click to bind · Right-click to clear")
  y = y + 32
end

local CHOICE_LABELS = {
  need = { "NEED", 0.24, 0.92, 0.50 },
  greed = { "GREED", 1.00, 0.82, 0.25 },
  pass = { "PASS", 0.96, 0.42, 0.44 },
  autopass = { "AUTO-PASS", 0.62, 0.66, 0.72 },
}

local function formatPartyRolls(rolls)
  if type(rolls) ~= "table" or #rolls == 0 then return "" end
  local parts = {}
  for _, r in ipairs(rolls) do
    if type(r) == "table" and type(r.name) == "string" and r.name ~= "" then
      local tag = (r.choice == "need" and "Need") or (r.choice == "greed" and "Greed")
        or (r.choice == "pass" and "Pass") or (r.choice == "autopass" and "Auto-pass") or "Rolled"
      local label = r.isMe and "You" or r.name
      if type(r.roll) == "number" and r.roll > 0 then
        parts[#parts + 1] = ("%s: %s (%d)"):format(label, tag, r.roll)
      else
        parts[#parts + 1] = ("%s: %s"):format(label, tag)
      end
    end
  end
  return table.concat(parts, "  ·  ")
end

editors.lootRollRules = function()
  local db = Helper.db and Helper.db.lootRoll
  local raw = type(db and db.autoRules) == "table" and db.autoRules or {}
  local openMgr = function()
    if Helper.LootRoll and Helper.LootRoll.OpenRulesManager then Helper.LootRoll.OpenRulesManager() end
  end
  local rules = {}
  for id, entry in pairs(raw) do
    local act = type(entry) == "table" and entry.action or (type(entry) == "string" and entry or nil)
    if act == "greed" or act == "pass" then
      local label = (type(entry) == "table" and (entry.link or entry.name))
        or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id))
        or ("Item #" .. tostring(id))
      rules[#rules + 1] = { id = id, action = act, name = label, sort = plainSortKey(label) }
    end
  end
  table.sort(rules, function(a, b) if a.sort ~= b.sort then return a.sort < b.sort end return a.id < b.id end)
  local listHeader = widget("lootRollRulesHeader", function()
    local bar = CreateFrame("Frame", nil, content)
    bar.title = W.Font(bar, "body"); bar.title:SetPoint("LEFT")
    bar.pick = W.Button(bar, "Manage all..."); bar.pick:SetSize(118, 26); bar.pick:SetPoint("RIGHT")
    bar.pick:SetScript("OnClick", function()
      if Helper.LootRoll and Helper.LootRoll.OpenRulesManager then Helper.LootRoll.OpenRulesManager() end
    end)
    return bar
  end, X, y, CW, 28)
  listHeader.title:SetText(("Auto-roll rules (%d)"):format(#rules))
  listHeader.pick.label:SetText("Manage all...")
  y = y + 34
  local shown = math.min(#rules, PREVIEW_LIMIT)
  for idx = 1, shown do
    local rule = rules[idx]
    local row = widget("lootRollRule", function()
      local part = CreateFrame("Button", nil, content)
      if part.RegisterForClicks then part:RegisterForClicks("LeftButtonUp") end
      local c = W.colors.divider
      local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
      line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
      part.icon = W.Icon(part, questionMark, 22); part.icon:SetPoint("LEFT", 4, 0)
      part.name = W.Font(part, "body"); part.name:SetPoint("LEFT", 34, 0); part.name:SetPoint("RIGHT", -142, 0)
      if part.name.SetWordWrap then part.name:SetWordWrap(false) end
      part.mode = W.Button(part, "Greed"); part.mode:SetSize(60, 26); part.mode:SetPoint("RIGHT", -74, 0)
      part.remove = W.Button(part, "Remove"); part.remove:SetSize(68, 26); part.remove:SetPoint("RIGHT", 0, 0)
      part:SetScript("OnClick", function(self) handleModifiedLink(self._linkID, self._linkText, false) end)
      return part
    end, X, y, CW, 36)
    row._linkID, row._linkText = rule.id, rule.name
    row.icon:SetTexture((C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(rule.id)) or questionMark)
    row.name:SetText(rule.name)
    row.mode.label:SetText(rule.action == "pass" and "Pass" or "Greed")
    W.Style(row.mode, rule.action == "pass" and "danger" or "primary")
    row.mode:SetScript("OnClick", function()
      local nextAct = rule.action == "pass" and "greed" or "pass"
      edit("Toggle auto-roll rule", function()
        if Helper.LootRoll and Helper.LootRoll.SetAutoRule then
          Helper.LootRoll.SetAutoRule(rule.id, nextAct, rule.name)
        elseif type(db and db.autoRules) == "table" then
          db.autoRules[rule.id] = { action = nextAct, name = rule.name }
        end
      end, "lootRoll")
      if Helper.LootRoll and Helper.LootRoll.RefreshRulesManager then Helper.LootRoll.RefreshRulesManager() end
      draw()
    end)
    row.remove:SetScript("OnClick", function()
      edit("Remove auto-roll rule", function()
        if Helper.LootRoll and Helper.LootRoll.SetAutoRule then
          Helper.LootRoll.SetAutoRule(rule.id, nil)
        elseif type(db and db.autoRules) == "table" then
          db.autoRules[rule.id] = nil
        end
      end, "lootRoll")
      if Helper.LootRoll and Helper.LootRoll.RefreshRulesManager then Helper.LootRoll.RefreshRulesManager() end
      draw()
    end)
    y = y + 36
  end
  if #rules == 0 then
    note("No Auto-Greed or Auto-Pass item rules saved yet.")
  elseif #rules > PREVIEW_LIMIT then
    truncationNote(#rules, nil, openMgr)
  end
  y = y + 8
end

editors.lootRollHistory = function(_, option, _, card)
  if not card or card.titleText ~= option.label then subtitle(option.label) end
  local history = (Helper.LootRoll and Helper.LootRoll.History and Helper.LootRoll.History())
    or (Helper.db and Helper.db.lootRoll and Helper.db.lootRoll.history)
    or {}
  local runs = (Helper.LootRoll and Helper.LootRoll.Runs and Helper.LootRoll.Runs())
    or (type(history.runs) == "table" and history.runs)
    or {}
  if #runs == 0 and type(history.items) == "table" and #history.items > 0 then
    runs = { {
      id = history.runId or "current",
      dungeon = history.dungeon or "Dungeon",
      startedAt = history.startedAt,
      items = history.items,
    } }
  end
  local dungeon = type(history.dungeon) == "string" and history.dungeon ~= "" and history.dungeon or nil
  local totalItems = 0
  for _, run in ipairs(runs) do
    if type(run) == "table" and type(run.items) == "table" then
      totalItems = totalItems + #run.items
    end
  end

  local header = widget("lootRollHistoryHeader", function()
    local bar = CreateFrame("Frame", nil, content)
    bar.title = W.Font(bar, "body"); bar.title:SetPoint("LEFT"); bar.title:SetPoint("RIGHT", -118, 0)
    if bar.title.SetWordWrap then bar.title:SetWordWrap(false) end
    bar.clear = W.Button(bar, "Clear history"); bar.clear:SetSize(110, 26); bar.clear:SetPoint("RIGHT")
    return bar
  end, X, y, CW, 28)
  if #runs > 0 then
    header.title:SetText(("%d of 10 %s  ·  %d %s"):format(
      #runs, #runs == 1 and "run" or "runs",
      totalItems, totalItems == 1 and "roll" or "rolls"))
  elseif dungeon then
    header.title:SetText(("%s  ·  0 items rolled"):format(dungeon))
  else
    header.title:SetText("No dungeon or raid rolls recorded yet")
  end
  local worldItems = type(history.world) == "table" and history.world or {}
  local canClear = #runs > 0 or dungeon ~= nil or #worldItems > 0
  header.clear:SetEnabled(canClear)
  header.clear:SetAlpha(canClear and 1 or 0.42)
  header.clear:SetScript("OnClick", function()
    lootRunExpanded = {}
    if Helper.LootRoll and Helper.LootRoll.ClearHistory then
      Helper.LootRoll.ClearHistory()
    elseif Helper.db and Helper.db.lootRoll then
      Helper.db.lootRoll.history = { items = {}, runs = {}, world = {} }
    end
    draw()
  end)
  y = y + 34

  if #runs == 0 then
    note("Rolls from your last 10 dungeons and raids appear here, newest to oldest. Open-world rolls still use the window without cluttering history.")
    return
  end

  for runIdx, run in ipairs(runs) do
    local runItems = type(run.items) == "table" and run.items or {}
    local runWon = 0
    for _, item in ipairs(runItems) do
      if type(item) == "table" and item.winnerIsMe then runWon = runWon + 1 end
    end
    local runKey = run.id or (tostring(runIdx) .. ":" .. tostring(run.dungeon or ""))
    local expanded = lootRunExpanded[runKey]
    if expanded == nil then expanded = (runIdx == 1) end

    local runHdr = widget("lootRollRunHeader", function()
      local btn = CreateFrame("Button", nil, content)
      btn.bg, btn.border = W.Surface(btn, "md", W.colors.surface, W.colors.border)
      W.Highlight(btn, "md")
      btn.chevron = W.Glyph(btn, "icon_chevron.png", 10, W.colors.dim)
      btn.chevron:SetPoint("LEFT", 10, 0)
      btn.name = W.Font(btn, "small")
      btn.name:SetPoint("LEFT", 26, 0)
      btn.name:SetJustifyH("LEFT")
      if btn.name.SetWordWrap then btn.name:SetWordWrap(false) end
      btn.badge = W.Font(btn, "micro")
      btn.badge:SetPoint("RIGHT", -10, 0)
      btn.badge:SetJustifyH("RIGHT")
      btn.badge:SetTextColor(unpack(W.colors.dim))
      return btn
    end, X, y, CW, 32)

    if runHdr.chevron.SetRotation then
      runHdr.chevron:SetRotation(expanded and 0 or (math.pi / 2))
    end
    local stamp = (type(date) == "function" and type(run.startedAt) == "number") and date("%b %d %H:%M", run.startedAt) or nil
    local runLabel = run.dungeon or "Dungeon"
    if stamp then runLabel = runLabel .. "  |cff808a98" .. stamp .. "|r" end
    runHdr.name:SetText(runLabel)
    runHdr.name:SetTextColor(unpack(expanded and W.colors.text or W.colors.label))
    local badgeStr = runWon > 0
      and ("%d %s · %d won"):format(#runItems, #runItems == 1 and "roll" or "rolls", runWon)
      or ("%d %s"):format(#runItems, #runItems == 1 and "roll" or "rolls")
    runHdr.badge:SetText(badgeStr)
    local badgeW = math.max(54, math.ceil((runHdr.badge.GetStringWidth and runHdr.badge:GetStringWidth() or (#badgeStr * 6)) + 16))
    runHdr.name:ClearAllPoints()
    runHdr.name:SetPoint("LEFT", 26, 0)
    runHdr.name:SetPoint("RIGHT", -(badgeW + 8), 0)
    runHdr:SetScript("OnClick", function()
      lootRunExpanded[runKey] = not expanded
      draw()
    end)
    y = y + 36

    if expanded then
      local shownItems = math.min(#runItems, PREVIEW_LIMIT)
      for idx = 1, shownItems do
        local i = #runItems - idx + 1
        local item = runItems[i]
        local summary = formatPartyRolls(item.rolls)
        local rowH = summary ~= "" and 54 or 40
        local row = widget("lootRollHistoryRow", function()
          local part = CreateFrame("Button", nil, content)
          if part.RegisterForClicks then part:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
          local c = W.colors.divider
          local line = W.Solid(part, "BACKGROUND", c[1], c[2], c[3], c[4] or .065)
          line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
          part.icon = W.Icon(part, questionMark, 26); part.icon:SetPoint("LEFT", 4, 0)
          part.name = W.Font(part, "body")
          part.name:SetJustifyH("LEFT")
          if part.name.SetWordWrap then part.name:SetWordWrap(false) end
          part.choice = W.Font(part, "small")
          part.choice:SetJustifyH("RIGHT")
          part.outcome = W.Font(part, "small")
          part.outcome:SetJustifyH("RIGHT")
          part.rolls = W.Font(part, "dim")
          part.rolls:SetJustifyH("LEFT")
          if part.rolls.SetWordWrap then part.rolls:SetWordWrap(false) end
          part:SetScript("OnEnter", function(self)
            local rec = self.record
            if not (GameTooltip and rec) then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local shown = false
            if type(rec.link) == "string" and type(GameTooltip.SetHyperlink) == "function" then
              shown = pcall(GameTooltip.SetHyperlink, GameTooltip, rec.link)
            end
            if not shown then
              GameTooltip:SetText(rec.name or "Item", 1, 1, 1)
            end
            if type(rec.rolls) == "table" and #rec.rolls > 0 then
              GameTooltip:AddLine(" ")
              GameTooltip:AddLine("Party rolls:", 0.22, 0.84, 0.62)
              for _, r in ipairs(rec.rolls) do
                if type(r) == "table" and type(r.name) == "string" then
                  local tag = (r.choice == "need" and "Need") or (r.choice == "greed" and "Greed")
                    or (r.choice == "pass" and "Pass") or (r.choice == "autopass" and "Auto-pass") or "Rolled"
                  local who = r.isMe and "You" or r.name
                  local right = (type(r.roll) == "number" and r.roll > 0) and ("%s (%d)"):format(tag, r.roll) or tag
                  GameTooltip:AddDoubleLine(who, right, 0.92, 0.94, 0.96, 1, 0.88, 0.45)
                end
              end
            end
            if rec.itemID and Helper.LootRoll and Helper.LootRoll.GetAutoRule then
              local curRule = Helper.LootRoll.GetAutoRule(rec.itemID)
              GameTooltip:AddLine(" ")
              if curRule == "greed" then
                GameTooltip:AddLine("Auto-roll rule: Always Greed", 1.0, 0.84, 0.28)
              elseif curRule == "pass" then
                GameTooltip:AddLine("Auto-roll rule: Always Pass", 0.96, 0.42, 0.44)
              end
              GameTooltip:AddLine("Right-click: cycle Auto-Greed / Auto-Pass rule", 0.66, 0.72, 0.80)
            end
            GameTooltip:Show()
          end)
          part:SetScript("OnLeave", function(self)
            if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
          end)
          part:SetScript("OnClick", function(self, mouse)
            local rec = self.record
            if not rec then return end
            if mouse == "RightButton" and rec.itemID and Helper.LootRoll and Helper.LootRoll.SetAutoRule then
              local curRule = Helper.LootRoll.GetAutoRule and Helper.LootRoll.GetAutoRule(rec.itemID) or nil
              local nextRule = (curRule == nil and "greed") or (curRule == "greed" and "pass") or nil
              edit("Cycle auto-roll rule", function()
                Helper.LootRoll.SetAutoRule(rec.itemID, nextRule, rec.link or rec.name)
              end, "lootRoll")
              if Helper.LootRoll.RefreshRulesManager then Helper.LootRoll.RefreshRulesManager() end
              draw()
              return
            end
            if type(rec.link) == "string" and type(HandleModifiedItemClick) == "function" then
              pcall(HandleModifiedItemClick, rec.link)
            end
          end)
          return part
        end, X + 6, y, CW - 6, rowH)

        row.record = item
        local tex = item.icon or (item.itemID and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item.itemID)) or questionMark
        row.icon:SetTexture(tex)

        local displayName = item.link or item.name or ("Item #" .. tostring(item.itemID or "?"))
        if (item.count or 1) > 1 then displayName = displayName .. " x" .. tostring(item.count) end
        if item.bop then displayName = displayName .. "  |cffff8533[BoP]|r" end

        row.name:ClearAllPoints()
        row.choice:ClearAllPoints()
        row.outcome:ClearAllPoints()
        row.rolls:ClearAllPoints()
        if summary ~= "" then
          row.name:SetPoint("TOPLEFT", 38, -7); row.name:SetPoint("TOPRIGHT", -155, -7)
          row.rolls:SetPoint("BOTTOMLEFT", 38, 7); row.rolls:SetPoint("BOTTOMRIGHT", -155, 7)
          row.rolls:SetText(summary); row.rolls:Show()
        else
          row.name:SetPoint("LEFT", 38, 0); row.name:SetPoint("RIGHT", -155, 0)
          row.rolls:Hide()
        end
        row.name:SetText(displayName)

        row.choice:SetPoint("TOPRIGHT", -4, -7)
        row.choice:SetSize(145, 16)
        if row.choice.SetWordWrap then row.choice:SetWordWrap(false) end
        local ci = item.myChoice and CHOICE_LABELS[item.myChoice]
        if ci then
          local label = ci[1]
          if item.autoRolled == "greed" and item.myChoice == "greed" then
            label = "AUTO-GREED"
          elseif item.autoRolled == "pass" and item.myChoice == "pass" then
            label = "AUTO-PASS"
          end
          if type(item.myRoll) == "number" and item.myRoll > 0 then
            label = ("%s (%d)"):format(label, item.myRoll)
          end
          row.choice:SetText(label)
          row.choice:SetTextColor(ci[2], ci[3], ci[4])
        else
          row.choice:SetText("ROLLING")
          row.choice:SetTextColor(1.0, 0.82, 0.28)
        end

        row.outcome:SetPoint("BOTTOMRIGHT", -4, 7)
        row.outcome:SetSize(145, 16)
        if row.outcome.SetWordWrap then row.outcome:SetWordWrap(false) end
        if item.allPassed then
          row.outcome:SetText("All passed")
          row.outcome:SetTextColor(0.55, 0.59, 0.66)
        elseif item.winner then
          local who = item.winnerIsMe and "You" or item.winner
          local text = (type(item.winnerRoll) == "number" and item.winnerRoll > 0)
            and ("Won: %s (%d)"):format(who, item.winnerRoll)
            or ("Won: %s"):format(who)
          row.outcome:SetText(text)
          if item.winnerIsMe then
            row.outcome:SetTextColor(0.22, 0.86, 0.60)
          else
            row.outcome:SetTextColor(0.86, 0.89, 0.94)
          end
        else
          row.outcome:SetText("Pending...")
          row.outcome:SetTextColor(0.55, 0.59, 0.66)
        end
        y = y + rowH
      end
      if #runItems > PREVIEW_LIMIT then
        truncationNote(#runItems, "rolls in this run", function()
          if Helper.LootRoll and Helper.LootRoll.OpenHistoryManager then Helper.LootRoll.OpenHistoryManager()
          elseif Helper.Managers and Helper.Managers.OpenLootHistory then Helper.Managers.OpenLootHistory() end
        end)
      end
      y = y + 6
    end
  end
end

-- Options --------------------------------------------------------------------------------------------------

-- Draws the options of `spec` that belong on `cardName` (or all of `list`, for search results). Actions are
-- collected into the card's action row.
local function optionTip(label, option, isDisabled)
  local req = isDisabled and option.requires and ("Requires %s."):format(option.requires) or nil
  if not option.tip and not req then return nil end
  return function(tip)
    tip:SetText(label, 1, 1, 1)
    if option.tip then tip:AddLine(option.tip, nil, nil, nil, true) end
    if req then tip:AddLine(req, .75, .75, .75, true) end
  end
end

local function renderOptions(spec, list, ctx, card, cardName)
  local pending = {}
  local function flush()
    if #pending > 0 then tiles(pending); pending = {} end
  end
  for _, option in ipairs(list) do
    if (not cardName or Options.Card(option) == cardName) and Options.Shown(spec, option, ctx) then
      local owner = Options.Owner(spec, option)
      local label = Options.Label(spec, option, ctx)
      local kind = option.type
      if kind == "toggle" then
        local disabled = not Options.Enabled(spec, option, ctx)
        pending[#pending + 1] = { label = label, kind = "check", sub = option.sub == true, disabled = disabled,
          tooltip = optionTip(label, option, disabled),
          check = function() return Options.Get(spec, option, ctx) == true end,
          action = function() edit(label, function() Options.Set(spec, option, Options.Get(spec, option, ctx) ~= true, ctx) end, owner) end }
      else
        flush()
        if kind == "choice" and option.style == "direction" then
          directionEditor(spec, option, ctx)
        elseif kind == "choice" then
          subtitle(label)
          local disabled = not Options.Enabled(spec, option, ctx)
          local rows = {}
          for _, choice in ipairs(Options.Choices(spec, option, ctx)) do
            local value = choice[1]
            rows[#rows + 1] = { label = choice[2], kind = "radio", disabled = disabled, tooltip = optionTip(label, option, disabled),
              check = function() return Options.Get(spec, option, ctx) == value end,
              action = function() edit(label, function() Options.Set(spec, option, value, ctx) end, owner) end }
          end
          tiles(rows, option.columns or (CW < 460 and 1 or (#rows >= 3 and #rows ~= 4 and 3 or 2)))
        elseif kind == "slider" then
          local value = tonumber(Options.Get(spec, option, ctx)) or option.min
          local isEnabled = Options.Enabled(spec, option, ctx)
          local tip = option.tip or Helper.Tip(label)
          if not isEnabled and option.requires then
            local req = ("Requires %s."):format(option.requires)
            tip = tip and (tip .. " " .. req) or req
          end
          range(label, option.min, option.max, value, function(n)
            Options.Set(spec, option, n, ctx)
            if spec.key == "questKills" and option.key == "size" and questSampleIcons then
              local qdb = Helper.db.questKills
              local showCount = qdb.showCount ~= false
              for _, sample in ipairs(questSampleIcons) do
                if sample.panel and sample.panel.bar and sample.width then
                  local bw = (qdb.placement == "left" or qdb.placement == "right")
                    and math.min(128, math.max(48, sample.width - 2 * (n + 10)))
                    or math.min(128, math.max(48, sample.width - 20))
                  sample.panel.bar:SetWidth(bw)
                end
                sample.icon:SetSize(n, n)
                if Helper.QuestMarkers and Helper.QuestMarkers.updateBadge and sample.panel then
                  Helper.QuestMarkers.updateBadge(sample.panel, sample.sampleCount, n, showCount)
                end
              end
            end
          end, owner, tip, isEnabled, option.step, spec.defaults and option.key and spec.defaults[option.key])
        elseif kind == "action" then
          local bucket = option.header and card.headerActions or card.actions
          bucket[#bucket + 1] = { label = label, tip = option.tip, danger = option.danger,
            enabled = Options.Enabled(spec, option, ctx),
            run = function()
              if option.noEdit then
                Options.Run(spec, option, ctx)
              else
                edit(label, function() Options.Run(spec, option, ctx) end, owner)
                draw()
              end
            end }
        elseif kind == "build" then
          local root = node()
          root.settingsWindow = true
          option.build(root, Options.DB(spec, option), Options.Command(spec, option), ctx, Options.Kit())
          inline(root, owner)
        elseif kind == "custom" then
          if editors[option.render] then editors[option.render](spec, option, ctx, card) end
        elseif kind == "note" then
          note(option.text)
        end
      end
    end
  end
  flush()
end

local function hasCard(spec, ctx, cardName)
  local db = Helper.db[spec.key]
  for _, option in ipairs(spec.options) do
    if Options.Card(option) == cardName and Options.Shown(spec, option, ctx) then return true end
  end
  if cardName == "appearance" and spec.frames ~= nil then
    if not spec.frameWhen then return true end
    local ok, shown = pcall(spec.frameWhen, db, ctx)
    return ok and shown == true
  end
  return false
end

local function isCardExpanded(spec, ctx, cardName)
  if cardName == "behaviour" then return true end
  local stateKey = spec.key .. ":" .. cardName
  if cardExpanded[stateKey] ~= nil then return cardExpanded[stateKey] end
  local rule = spec.openCards and spec.openCards[cardName]
  if type(rule) == "function" then
    local ok, openState = pcall(rule, Helper.db[spec.key], ctx)
    return ok and openState == true
  elseif type(rule) == "boolean" then
    return rule
  end
  return cardName ~= "appearance"
end

local CHIP_TONES = {
  accent = W.colors.on,
  warn = { .96, .76, .34, 1 },
  dim = W.colors.dim,
}

local function statChips(spec, db, ctx, raw)
  if raw == nil then
    local ok, computed = pcall(spec.statusChips, db, ctx)
    if not ok then return end
    raw = computed
  end
  if type(raw) ~= "table" then return end
  local chips = raw.chips or raw
  local noteText = raw.note
  local action = type(raw.action) == "table" and raw.action or nil
  local toggleSpec = type(raw.toggle) == "table" and raw.toggle or nil
  local hasRightControls = action ~= nil or toggleSpec ~= nil
  local gap = 8
  local chipX, rowY = 0, y
  local hasStripRow = false
  if #chips > 0 then
    hasStripRow = true
    local pills = {}
    local minChipW = (toggleSpec and action) and 74 or (hasRightControls and 92 or 112)
    local chipPad = (toggleSpec and action) and 18 or 26
    local equalW = (not hasRightControls and #chips <= 4) and math.floor((CW - (#chips - 1) * gap) / #chips) or nil
    local equalFits = equalW ~= nil
    for i, entry in ipairs(chips) do
      local pill = widget("statChip", function()
        local frame = CreateFrame("Frame", nil, content)
        frame:EnableMouse(false)
        frame.bg, frame.border = W.Surface(frame, "md", { .064, .070, .084, 1 }, W.colors.border)
        frame.k = W.Font(frame, "micro")
        frame.k:SetPoint("TOPLEFT", 10, -7)
        frame.k:SetPoint("TOPRIGHT", -8, -7)
        if frame.k.SetWordWrap then frame.k:SetWordWrap(false) end
        frame.k:SetTextColor(unpack(W.colors.dim))
        frame.v = W.Font(frame, "body")
        frame.v:SetPoint("TOPLEFT", 10, -21)
        frame.v:SetPoint("TOPRIGHT", -8, -21)
        if frame.v.SetWordWrap then frame.v:SetWordWrap(false) end
        return frame
      end, X, y, 120, 44)
      local kText = tostring(entry.label or "")
      local vText = tostring(entry.value or "")
      pill.k:SetText(kText)
      pill.v:SetText(vText)
      pill.v:SetTextColor(unpack(CHIP_TONES[entry.tone] or W.colors.text))
      local kW = MeasureTextWidth(pill.k, #kText * 6)
      local vW = MeasureTextWidth(pill.v, #vText * 7)
      local need = math.max(minChipW, math.ceil(math.max(kW, vW)) + chipPad)
      if equalW and need > equalW then equalFits = false end
      pills[i] = { frame = pill, width = math.min(CW, need) }
    end
    if equalFits and equalW then
      for i, item in ipairs(pills) do
        item.frame:ClearAllPoints()
        item.frame:SetPoint("TOPLEFT", content, "TOPLEFT", X + (i - 1) * (equalW + gap), -y)
        item.frame:SetSize(equalW, 44)
      end
      chipX = #pills * (equalW + gap)
      rowY = y
      y = y + 50
    else
      chipX, rowY = 0, y
      for _, item in ipairs(pills) do
        local w = item.width
        if chipX > 0 and chipX + w > CW then
          chipX = 0
          rowY = rowY + 50
        end
        item.frame:ClearAllPoints()
        item.frame:SetPoint("TOPLEFT", content, "TOPLEFT", X + chipX, -rowY)
        item.frame:SetSize(w, 44)
        chipX = chipX + w + gap
      end
      y = rowY + 50
    end
  end
  if hasRightControls then
    local togBtn, togW = nil, 0
    if toggleSpec then
      togBtn = widget("statToggle", function()
        local b = CreateFrame("Button", nil, content)
        b.bg, b.border = W.Surface(b, "md", { .075, .084, .100, 1 }, W.colors.border)
        W.Highlight(b, "md")
        b.k = W.Font(b, "micro")
        b.k:SetPoint("TOPLEFT", 10, -7)
        b.k:SetPoint("TOPRIGHT", -48, -7)
        b.k:SetHeight(12)
        b.k:SetJustifyH("LEFT")
        if b.k.SetWordWrap then b.k:SetWordWrap(false) end
        b.k:SetTextColor(unpack(W.colors.dim))
        b.state = W.Font(b, "small")
        b.state:SetPoint("TOPLEFT", 10, -22)
        b.state:SetPoint("TOPRIGHT", -48, -22)
        b.state:SetHeight(16)
        b.state:SetJustifyH("LEFT")
        if b.state.SetWordWrap then b.state:SetWordWrap(false) end
        b.setSwitch, b.rail, b.knob, b.switchBorder = W.Switch(b)
        b.rail:SetPoint("RIGHT", -10, 0)
        b:SetScript("OnClick", function(self) if self.run then self.run() end end)
        b:SetScript("OnEnter", function(self)
          if not self.tip then return end
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          GameTooltip:SetText(self.text, 1, 1, 1)
          GameTooltip:AddLine(self.tip, nil, nil, nil, true)
          GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
        return b
      end, X, rowY, 136, 44)
      local togKey = toggleSpec.key
      local togLabel = tostring(toggleSpec.label or "")
      local checked = togKey and (db[togKey] == true) or (toggleSpec.get and toggleSpec.get(db) == true) or false
      togBtn.text = togLabel
      togBtn.tip = toggleSpec.tip
      togBtn.k:SetText(togLabel)
      togBtn.state:SetText(checked and "On" or "Off")
      togBtn.state:SetTextColor(unpack(checked and W.colors.on or W.colors.muted))
      togBtn.setSwitch(checked)
      if checked then
        W.SetColor(togBtn.bg, unpack(W.colors.accentBg))
        if togBtn.border then W.SetColor(togBtn.border, unpack(W.colors.accentBorder)) end
      else
        W.SetColor(togBtn.bg, .075, .084, .100, 1)
        if togBtn.border then W.SetColor(togBtn.border, unpack(W.colors.border)) end
      end
      togBtn:SetFrameLevel(content:GetFrameLevel() + 2)
      togBtn.run = function()
        edit(togLabel, function()
          if togKey then
            db[togKey] = (db[togKey] ~= true)
            if spec.apply then spec.apply({ [togKey] = true }) end
          elseif toggleSpec.set then
            toggleSpec.set(db, not checked)
          end
        end, spec.key)
        draw()
      end
      local togTextW = MeasureTextWidth(togBtn.k, #togLabel * 6)
      togW = math.max(134, math.min(176, math.ceil(togTextW) + 62))
    end

    local actBtn, actW = nil, 0
    if action then
      actBtn = widget("statAction", function()
        local b = W.Button(content, "", "primary")
        b:SetScript("OnClick", function(self) if self.run then self.run() end end)
        b:SetScript("OnEnter", function(self)
          if not self.tip then return end
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          GameTooltip:SetText(self.text, 1, 1, 1)
          GameTooltip:AddLine(self.tip, nil, nil, nil, true)
          GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
        return b
      end, X, rowY, 160, 44)
      actBtn.text = tostring(action.label or "")
      actBtn.tip = action.tip
      actBtn.run = action.run
      actBtn.label:SetText(actBtn.text)
      W.Style(actBtn, action.style or "primary")
      actBtn:SetFrameLevel(content:GetFrameLevel() + 2)
      actBtn:SetEnabled(action.enabled ~= false)
      actBtn:SetAlpha(action.enabled == false and .42 or 1)
      local labelW = MeasureTextWidth(actBtn.label, #actBtn.text * 6.5)
      local minActW = math.max(140, math.ceil(labelW) + 24)
      actW = toggleSpec and math.min(184, minActW) or math.max(148, minActW)
    end

    local totalCtrlW = togW + ((togBtn and actBtn) and gap or 0) + actW
    local ctrlY = rowY
    local startX
    if hasStripRow and chipX > 0 and chipX + totalCtrlW <= CW then
      local avail = CW - chipX
      if actBtn and not togBtn then
        actW = math.min(avail, math.max(actW, math.min(230, avail)))
        totalCtrlW = actW
      end
      startX = X + CW - totalCtrlW
    else
      if hasStripRow and chipX > 0 then ctrlY = rowY + 50 end
      if togBtn and actBtn then
        local maxPair = CW
        if togW + gap + actW > maxPair then
          togW = math.max(118, math.floor((maxPair - gap) * 0.44))
          actW = math.max(120, maxPair - gap - togW)
        end
        startX = X
      elseif actBtn then
        actW = math.min(CW, math.max(actW, 180))
        startX = X
      else
        togW = math.min(CW, togW)
        startX = X
      end
    end

    local cx = startX
    if togBtn then
      togBtn:ClearAllPoints()
      togBtn:SetPoint("TOPLEFT", content, "TOPLEFT", cx, -ctrlY)
      togBtn:SetSize(togW, 44)
      cx = cx + togW + gap
    end
    if actBtn then
      actBtn:ClearAllPoints()
      actBtn:SetPoint("TOPLEFT", content, "TOPLEFT", cx, -ctrlY)
      actBtn:SetSize(actW, 44)
    end
    y = ctrlY + 50
  end
  if type(noteText) == "string" and noteText ~= "" then
    note(noteText)
  end
end

-- Pages ---------------------------------------------------------------------------------------------------

local function leftEdge() return focused and 18 or (RAIL + 18) end

local function placeHeaderButtons()
  if not window then return end
  local rightAnchor = (enabled and enabled:IsShown() and enabled)
    or (moreButton and moreButton:IsShown() and moreButton)
    or closeButton
  if showAllButton then
    showAllButton:ClearAllPoints()
    if rightAnchor then showAllButton:SetPoint("RIGHT", rightAnchor, "LEFT", -6, 0) end
  end
  local showMove = moveFramesButton ~= nil and current ~= "updates" and searchText == ""
  if not moveFramesButton then return end
  moveFramesButton:SetShown(showMove)
  if not showMove then return end

  local left = leftEdge()
  local panelW = WIDTH + 42
  local btnW = (moveFramesButton.GetWidth and moveFramesButton:GetWidth()) or 116
  local titleW = (heading and heading.GetStringWidth and heading:GetStringWidth()) or 0
  if titleW <= 0 then titleW = math.max(48, #((heading and heading:GetText()) or "") * 9) end
  local scopeW = (scopeBadge and scopeBadge:IsShown()) and (10 + ((scopeBadge.GetWidth and scopeBadge:GetWidth()) or 84)) or 0
  local rightW = 38
  if enabled and enabled:IsShown() then
    rightW = rightW + 30 + 110
  elseif moreButton and moreButton:IsShown() then
    rightW = rightW + 30
  end
  if showAllButton and showAllButton:IsShown() then
    rightW = rightW + 80
  end

  local minLeft = left + 50 + titleW + scopeW + 12
  local maxRight = left + panelW - rightW - 10
  if (maxRight - minLeft) < btnW and scopeBadge and scopeBadge:IsShown() then
    scopeBadge:Hide()
    minLeft = left + 50 + titleW + 12
  end
  if (maxRight - minLeft) < btnW then
    moveFramesButton:Hide()
    return
  end
  local idealLeft = left + math.floor((panelW - btnW) / 2)
  local upperLeft = maxRight - btnW
  local x = math.max(minLeft, math.min(idealLeft, upperLeft))
  moveFramesButton:ClearAllPoints()
  moveFramesButton:SetPoint("TOPLEFT", window, "TOPLEFT", math.floor(x + 0.5), -13)
end

local function setHeader(iconName, title, description, scope)
  headerIcon:SetTexture(iconPath(iconName))
  heading:SetText(title)
  if scope == "perChar" then
    scopeBadge.text:SetText("Per-character")
    scopeBadge.text:SetTextColor(.74, .88, 1, 1)
    W.SetColor(scopeBadge.bg, .12, .22, .36, .65)
    W.SetColor(scopeBadge.border, .35, .62, .95, .45)
    scopeBadge.tipTitle = "Per-character setting"
    scopeBadge.tipBody = "Saved separately for this character."
    scopeBadge:SetWidth(math.max(78, math.ceil(MeasureTextWidth(scopeBadge.text, 72) + 18)))
    scopeBadge:Show()
  elseif scope == "account" then
    scopeBadge.text:SetText("Account-wide")
    scopeBadge.text:SetTextColor(.76, .95, .86, 1)
    W.SetColor(scopeBadge.bg, unpack(W.colors.accentBg))
    W.SetColor(scopeBadge.border, unpack(W.colors.accentBorder))
    scopeBadge.tipTitle = "Account-wide setting"
    scopeBadge.tipBody = "Shared across all characters on your account."
    scopeBadge:SetWidth(math.max(78, math.ceil(MeasureTextWidth(scopeBadge.text, 72) + 18)))
    scopeBadge:Show()
  else
    scopeBadge:Hide()
  end
  placeHeaderButtons()
  subheading:ClearAllPoints()
  subheading:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
  subheading:SetWidth(math.max(120, WIDTH - 26))
  subheading:SetText(description or "")
end

local function findBannerAction(spec, db, ctx, alert)
  if alert.action then return alert.action end
  if not alert.actionOption then return nil end
  for _, option in ipairs(spec.options) do
    if option.type == "action" and (option.label == alert.actionOption or option.name == alert.actionOption)
        and Options.Shown(spec, option, ctx) then
      local label = Options.Label(spec, option, ctx)
      local owner = Options.Owner(spec, option)
      return {
        label = label,
        tip = option.tip,
        danger = option.danger,
        active = true,
        enabled = Options.Enabled(spec, option, ctx),
        run = function() edit(label, function() Options.Run(spec, option, ctx) end, owner); draw() end,
      }
    end
  end
end

local function drawFeature(spec)
  local db = Helper.db[spec.key]
  local ctx = Options.Context(spec, true)
  local command = spec.command and Helper.commands[spec.command]
  local switchable = db and db.enabled ~= nil and command ~= nil and spec.defaults and spec.defaults.enabled ~= nil
  enabled:SetShown(switchable)
  local active = true
  if switchable then
    active = isFeatureActive(spec.key, db)
    enabled.label:SetText(active and "Enabled" or "Disabled")
    enabled.setSwitch(active)
    if active then
      W.SetColor(enabled.bg, unpack(W.colors.accentBg))
      W.SetColor(enabled.border, unpack(W.colors.accentBorder))
      enabled.label:SetTextColor(unpack(W.colors.on))
    else
      W.SetColor(enabled.bg, unpack(W.colors.surface))
      W.SetColor(enabled.border, unpack(W.colors.border))
      enabled.label:SetTextColor(unpack(W.colors.dim))
    end
  end
  moreButton:SetShown(spec.prefs[1] ~= nil)
  local scope = spec.key ~= "general" and (spec.perChar and "perChar" or "account") or nil
  setHeader(spec.icon, spec.title, spec.description, scope)
  if not command and spec.defaults and spec.defaults.enabled ~= nil then
    note("This helper is unavailable on this client.")
    return
  end
  if switchable and not active then
    pageDimmed = true
  end
  if spec.alert then
    local ok, alert = pcall(spec.alert, db, ctx)
    if ok and type(alert) == "table" and type(alert.text) == "string" and alert.text ~= "" then
      drawBanner(alert.tone or "warn", alert.text, findBannerAction(spec, db, ctx, alert))
    end
  end
  if spec.strip then
    local ok, raw = pcall(spec.strip, db, ctx)
    if ok and type(raw) == "table" and (#(raw.chips or raw) > 0 or type(raw.action) == "table") then
      statChips(spec, db, ctx, raw)
      y = y + 4
    end
  end
  if spec.singleCard then
    local card = CardStart(spec.cardTitle or spec.title)
    renderOptions(spec, spec.options, ctx, card)
    CardFinish(card)
    pageDimmed = false
    return
  end
  local function drawCard(cardName)
    if not hasCard(spec, ctx, cardName) then return end
    local title = (spec.cardTitles and spec.cardTitles[cardName]) or CARD_TITLES[cardName]
    local collapsible = (cardName == "appearance" or cardName == "lists")
    local expanded = isCardExpanded(spec, ctx, cardName)
    local badge
    if collapsible and spec.cardSummary and type(spec.cardSummary[cardName]) == "function" then
      local ok, text = pcall(spec.cardSummary[cardName], db, ctx)
      if ok and type(text) == "string" then badge = text end
    end
    local card = CardStart(title, collapsible and {
      collapsible = true,
      expanded = expanded,
      badge = badge,
      onToggle = function()
        cardExpanded[spec.key .. ":" .. cardName] = not expanded
        draw()
      end,
    } or nil)
    if expanded then
      renderOptions(spec, spec.options, ctx, card, cardName)
      if cardName == "appearance" and spec.frames and (not spec.frameWhen or spec.frameWhen(db, ctx)) then
        local keys = {}
        for key in pairs(spec.frames) do
          if not spec.frameFilter or spec.frameFilter(key, db, ctx) then
            keys[#keys + 1] = key
          end
        end
        table.sort(keys, function(a, b)
          if a == spec.position then return true end
          if b == spec.position then return false end
          return a < b
        end)
        for _, key in ipairs(keys) do
          local frameTitle = spec.frames[key]
          card.actions[#card.actions + 1] = { label = "Move " .. frameTitle:lower(),
            tip = "Outlines the " .. frameTitle:lower() .. " so you can drag it, resize it with the mouse wheel, or right-click to reset it.",
            run = function() startMoveFrames(key) end }
        end
      end
    end
    CardFinish(card)
  end

  local cols = spec.columns
  local useTwoCol = false
  if WIDTH >= 700 and type(cols) == "table" and type(cols.left) == "table" and type(cols.right) == "table" then
    local hasLeft, hasRight = false, false
    for _, name in ipairs(cols.left) do if hasCard(spec, ctx, name) then hasLeft = true; break end end
    for _, name in ipairs(cols.right) do if hasCard(spec, ctx, name) then hasRight = true; break end end
    useTwoCol = hasLeft and hasRight
  end

  if useTwoCol then
    local colGap = 12
    local leftW = math.floor(WIDTH * (cols.split or 0.48))
    local rightW = WIDTH - leftW - colGap
    local topY = y
    local placed = {}

    colX, colW = 0, leftW
    X, CW = colX, colW
    y = topY
    for _, cardName in ipairs(cols.left) do
      placed[cardName] = true
      drawCard(cardName)
    end
    local leftBottom = y

    colX, colW = leftW + colGap, rightW
    X, CW = colX, colW
    y = topY
    for _, cardName in ipairs(cols.right) do
      placed[cardName] = true
      drawCard(cardName)
    end
    local rightBottom = y

    colX, colW = 0, WIDTH
    X, CW = 0, WIDTH
    y = math.max(leftBottom, rightBottom)
    for _, cardName in ipairs(spec.cardOrder or CARD_ORDER) do
      if not placed[cardName] then drawCard(cardName) end
    end
  else
    for _, cardName in ipairs(spec.cardOrder or CARD_ORDER) do
      drawCard(cardName)
    end
  end
  pageDimmed = false
end

local function drawHome()
  local on, total = 0, 0
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.section and spec.defaults and spec.defaults.enabled ~= nil then
      total = total + 1
      if Helper.db[key].enabled and not (key == "minimapFan" and Helper.fanStandsDown) then on = on + 1 end
    end
  end
  enabled:Hide(); moreButton:Hide()
  setHeader(rtwIcon, "ReadyToWork", ("Version %s  ·  %d of %d helpers active"):format(Helper.version, on, total))
  local columns = WIDTH >= 640 and 3 or 2
  local width = math.floor((WIDTH - (columns - 1) * GAP) / columns)
  local index = 0
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.section and key ~= "general" then
      local col = index % columns
      local top = y + math.floor(index / columns) * 108
      local cardFrame = widget("homeCard", function()
        local b = CreateFrame("Button", nil, content)
        b.bg, b.border = W.Surface(b, "md", W.colors.card, W.colors.border)
        W.Highlight(b, "md")
        b.iconBox, b.icon = W.IconBadge(b, questionMark, 24, 34)
        b.iconBox:SetPoint("TOPLEFT", 12, -12)
        b.title = W.Font(b, "heading")
        b.title:SetPoint("LEFT", b.iconBox, "RIGHT", 10, 0)
        b.title:SetPoint("RIGHT", b, "RIGHT", -52, 0)
        if b.title.SetWordWrap then b.title:SetWordWrap(false) end

        local toggle = CreateFrame("Button", nil, b)
        toggle:SetSize(40, 24)
        toggle:SetPoint("TOPRIGHT", -8, -17)
        toggle:SetFrameLevel(b:GetFrameLevel() + 2)
        toggle.setSwitch, toggle.rail, toggle.knob = W.Switch(toggle)
        toggle.rail:SetPoint("CENTER")
        W.Highlight(toggle, "pill")
        toggle:SetScript("OnClick", function(self)
          toggleFeature(self.key)
        end)
        W.Tooltip(toggle, function()
          local s = toggle.key and Helper.features[toggle.key]
          return s and s.title or ""
        end, function()
          local s = toggle.key and Helper.features[toggle.key]
          local db = s and Helper.db[s.key]
          local isOn = db and db.enabled == true and not (toggle.key == "minimapFan" and Helper.fanStandsDown)
          return ("Click to turn %s %s."):format(s and s.title or "this helper", isOn and "off" or "on")
        end, "ANCHOR_TOP")
        b.toggle = toggle
        b.setSwitch = toggle.setSwitch

        b.lines = {}
        for n = 1, 2 do
          local line = W.Font(b, n == 1 and "small" or "dim")
          local ly = -54 - (n - 1) * 18
          line:SetPoint("TOPLEFT", 12, ly); line:SetPoint("TOPRIGHT", -12, ly)
          if line.SetWordWrap then line:SetWordWrap(false) end
          b.lines[n] = line
        end
        b:SetScript("OnClick", function(self) Helper.OpenSettings(self.key) end)
        return b
      end, col * (width + GAP), top, width, 98)
      cardFrame.key = key
      cardFrame.toggle.key = key
      cardFrame.icon:SetTexture(iconPath(spec.icon))
      cardFrame.title:SetText(spec.title)
      local db = Helper.db[key]
      local switchable = spec.defaults and spec.defaults.enabled ~= nil
      local isOn = switchable and db.enabled == true and not (key == "minimapFan" and Helper.fanStandsDown)
      cardFrame.title:ClearAllPoints()
      cardFrame.title:SetPoint("LEFT", cardFrame.iconBox, "RIGHT", 10, 0)
      cardFrame.title:SetPoint("RIGHT", cardFrame, "RIGHT", switchable and -52 or -12, 0)
      cardFrame.toggle:SetShown(switchable)
      if switchable then cardFrame.toggle.setSwitch(isOn) end
      cardFrame.iconBox:SetAlpha((not switchable or isOn) and 1 or .52)
      cardFrame.title:SetTextColor(unpack((not switchable or isOn) and W.colors.heading or W.colors.dim))
      local lines = {}
      if spec.status then
        local ok, result = pcall(spec.status, db, Options.Context(spec, true))
        if ok and type(result) == "table" then lines = result end
      end
      if switchable and not isOn then lines = { "Off", lines[1] } end
      for n = 1, 2 do cardFrame.lines[n]:SetText(lines[n] or "") end
      index = index + 1
    end
  end
  y = y + math.ceil(index / columns) * 108 + 8
  note("Search above the page list to find any setting. Click any card for its settings or use its switch to toggle it.")
end

local function drawUpdates()
  if Helper.Intro and Helper.Intro.MarkSeen then Helper.Intro.MarkSeen() end
  enabled:Hide(); moreButton:Hide()
  setHeader(rtwIcon, "What's new", "Recent ReadyToWork updates and fixes")
  local changelog = Helper.Intro and Helper.Intro.Changelog or {}
  if #changelog == 0 then
    note("No release notes available.")
    return
  end
  local shownReleases = math.min(#changelog, PREVIEW_LIMIT)
  for i = 1, shownReleases do
    local entry = changelog[i]
    local title = "Version " .. tostring(entry.version or "") .. (entry.newModule and "  ·  New module" or "")
    local card = CardStart(title)
    if i == 1 then
      card.headerActions[#card.headerActions + 1] = {
        label = "Search all releases",
        tip = "Open the searchable, paginated release notes archive.",
        run = function()
          if Helper.Managers and Helper.Managers.OpenUpdates then Helper.Managers.OpenUpdates() end
        end,
      }
      card.headerActions[#card.headerActions + 1] = {
        label = "Introduction",
        tip = "Open the ReadyToWork overview window.",
        run = function() if Helper.ShowIntro then Helper.ShowIntro() end end,
      }
    end
    for _, line in ipairs(entry.notes or {}) do
      note("•  " .. line)
    end
    CardFinish(card)
  end
  if #changelog > PREVIEW_LIMIT then
    truncationNote(#changelog, "releases", function()
      if Helper.Managers and Helper.Managers.OpenUpdates then Helper.Managers.OpenUpdates() end
    end)
  end
end

local function drawSearch()
  enabled:Hide(); moreButton:Hide()
  setHeader("INV_Misc_Spyglass_02", "Search", ('Settings matching "%s"'):format(searchText))
  local results = Options.Search(searchText)
  if #results == 0 then note("No settings match. Try a shorter word."); return end
  for _, result in ipairs(results) do
    local spec = result.spec
    local unavailable = spec.command and not Helper.commands[spec.command]
    local card = CardStart(spec.title)
    if unavailable then
      note(spec.title .. " is currently unavailable.")
    else
      local ctx = Options.Context(spec, true)
      local plain, deep = {}, {}
      for _, option in ipairs(result.options) do
        if option.type == "custom" or option.type == "build" or not Options.Shown(spec, option, ctx) then
          deep[#deep + 1] = option
        else
          plain[#plain + 1] = option
        end
      end
      renderOptions(spec, plain, ctx, card)
      for _, option in ipairs(deep) do
        local optLabel = option.label or option.name or "Option"
        if not Options.Shown(spec, option, ctx) and option.requires then
          note(("%s: on the %s page (requires %s)."):format(optLabel, spec.title, option.requires))
        else
          note(("%s: on the %s page."):format(optLabel, spec.title))
        end
      end
    end
    card.actions[#card.actions + 1] = { label = "Open " .. spec.title, run = function() Helper.OpenSettings(spec.key) end }
    CardFinish(card)
  end
end

local function updateRail()
  for key, tab in pairs(tabs) do
    tint(tab, key == current and searchText == "")
    if tab.setDot then
      tab.setDot(isFeatureActive(key, Helper.db[key]))
    end
  end
  if updatesTab then
    tint(updatesTab, current == "updates" and searchText == "")
    if updatesTab.setUnread then
      updatesTab.setUnread(Helper.Intro and Helper.Intro.HasUnread and Helper.Intro.HasUnread() == true)
    end
  end
end

draw = function()
  bagDrawPending = false
  pageDimmed = false
  if not window or not window:IsShown() or drag then return end
  local activePage = searchText ~= "" and "search" or current
  if lastDrawnPage == "flight" and activePage ~= "flight" and Helper.Flight and Helper.Flight.HidePreview then
    Helper.Flight.HidePreview()
  end
  if lastDrawnPage == "questKills" and activePage ~= "questKills" and Helper.QuestMarkers and Helper.QuestMarkers.hidePreview then
    Helper.QuestMarkers.hidePreview()
  end
  if lastDrawnPage == "lootRoll" and activePage ~= "lootRoll" then
    bindState.stop()
    if Helper.LootRoll and Helper.LootRoll.HidePreview then Helper.LootRoll.HidePreview(true) end
  end
  lastDrawnPage = activePage
  orderCanvas, refreshFaces, questSampleIcons = nil, nil, nil
  used = {}; y = 4
  colX, colW = 0, WIDTH
  X, CW = 0, WIDTH
  if not (confirmBar:IsShown() and confirmBar.key == current and searchText == "") then
    confirmBar:Hide()
  end
  local spec = Spec()
  if searchText ~= "" then drawSearch()
  elseif current == "updates" then drawUpdates()
  elseif spec and spec.section then drawFeature(spec)
  else current = "home"; drawHome() end
  updateRail()
  showAllButton:SetShown(focused)
  placeHeaderButtons()
  footer()
  for kind, pool in pairs(pools) do
    for i = (used[kind] or 0) + 1, #pool do pool[i]:Hide() end
  end
  content:SetHeight(math.max(1, y))
  if syncWindowUpdate then syncWindowUpdate() end
end

-- Window --------------------------------------------------------------------------------------------------

local function updateDrag(elapsed)
  local x, rawY = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  ghost:ClearAllPoints(); ghost:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale + 12, rawY / scale + 10)
  local target = dragTarget()
  if target ~= drag.target then
    if drag.target then drag.target.dropBorder:Hide() end
    if target and target ~= drag.source then target.dropBorder:Show() end
    drag.target = target
  end
  if scroll:IsMouseOver() then
    local pointer = rawY / scroll:GetEffectiveScale()
    local direction = pointer > scroll:GetTop() - 24 and -1 or pointer < scroll:GetBottom() + 24 and 1 or 0
    if direction ~= 0 then
      scroll:SetVerticalScroll(math.max(0, math.min(scroll:GetVerticalScrollRange(), scroll:GetVerticalScroll() + direction * elapsed * 270)))
    end
  end
end

local function updateResize()
  local x, rawY = GetCursorPosition()
  local r = resize
  if not r or not x or not rawY or not r.moved and x == r.x and rawY == r.y then return end
  local width = math.floor(math.max(r.minW, math.min(r.maxW, r.width + (x - r.x) / r.scale)) + .5)
  local height = math.floor(math.max(r.minH, math.min(r.maxH, r.height + (r.y - rawY) / r.scale)) + .5)
  if width == window:GetWidth() and height == window:GetHeight() then return end
  if not r.moved then
    window:ClearAllPoints()
    window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", r.left, r.top)
    r.moved = true
  end
  window:SetSize(width, height)
  WIDTH = width - leftEdge() - 42
  content:SetWidth(WIDTH)
  draw()
end

local function finishResize()
  if not resize then return end
  updateResize()
  local r = resize
  resize = nil
  if syncWindowUpdate then syncWindowUpdate() end
  if not r.moved then return end
  if window:GetWidth() == r.width and window:GetHeight() == r.height then
    window:ClearAllPoints(); window:SetPoint(unpack(r.point))
    return
  end
  local saved = Helper.db.settingsWindow
  saved.contentWidth, saved.height = WIDTH, window:GetHeight()
  local point, _, relative, x, yy = window:GetPoint()
  if point then saved.position = { point, relative, x, yy } end
  footer()
end

local function railEntry(key, title, iconName, navY, hasDot, height)
  height = height or 28
  local tab = CreateFrame("Button", nil, sidebar)
  tab.isRailTab = true
  tab.bg, tab.border = W.Surface(tab, "md", { 1, 1, 1, 0 }, { 1, 1, 1, 0 })
  tab:SetSize(RAIL - 16, height); tab:SetPoint("TOPLEFT", 8, -navY)
  tab.accent = tab:CreateTexture(nil, "ARTWORK")
  W.Slice(tab.accent, "pill_fill.png", 12, 6, 12, 6)
  W.SetColor(tab.accent, unpack(W.colors.accent))
  tab.accent:SetSize(3, 14); tab.accent:SetPoint("LEFT", 3, 0)
  W.Highlight(tab, "md")
  local art = W.Icon(tab, iconPath(iconName), 18); art:SetPoint("LEFT", 12, 0)
  local name = W.Font(tab, "small"); name:SetPoint("LEFT", tab, "LEFT", 38, 0)
  name:SetPoint("RIGHT", tab, "RIGHT", hasDot and -24 or -10, 0)
  if name.SetWordWrap then name:SetWordWrap(false) end
  name:SetText(title)
  tab.name = name
  if hasDot then
    local setDot, dot = W.Dot(tab)
    dot:SetPoint("RIGHT", -10, 0)
    tab.setDot = setDot
    if tab.RegisterForClicks then tab:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    W.Tooltip(tab, title, "Left-click to open settings · Right-click to turn on or off.", "ANCHOR_RIGHT")
  end
  tab:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" and hasDot then
      toggleFeature(key)
      return
    end
    stopDrag()
    clearSearchFocus()
    if searchBox and searchBox:GetText() ~= "" then searchBox:SetText(""); searchText = "" end
    current = key; scroll:SetVerticalScroll(0); draw()
  end)
  tabs[key] = tab
  return tab
end

local fanTimer, artTimer = 0, 0
local function onWindowUpdate(_, elapsed)
  if resize then
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then finishResize() else updateResize() end
    return
  end
  if drag then updateDrag(elapsed); return end
  if orderCanvas then
    fanTimer, artTimer = fanTimer + elapsed, artTimer + elapsed
    if fanTimer >= .12 then
      fanTimer = 0
      local view, page, revision = Helper.FanView()
      if view ~= drawnView or page ~= drawnPage or revision ~= drawnRevision then draw(); artTimer = 0
      elseif artTimer >= 2 then artTimer = 0; refreshFaces() end
    end
    return
  end
  syncWindowUpdate()
end

syncWindowUpdate = function()
  if not window then return end
  if window:IsShown() and (resize ~= nil or drag ~= nil or orderCanvas ~= nil) then
    window:SetScript("OnUpdate", onWindowUpdate)
  else
    window:SetScript("OnUpdate", nil)
  end
end

local function build()
  window = CreateFrame("Frame", "ReadyToWorkSettingsWindow", UIParent)
  window:SetPoint("CENTER"); window:SetFrameStrata("DIALOG")
  if window.SetToplevel then window:SetToplevel(true) end
  window:SetClampedToScreen(true); window:EnableMouse(true); window:SetMovable(true)
  window:RegisterForDrag("LeftButton")
  window:SetResizable(true)
  window:SetScript("OnMouseDown", function()
    clearSearchFocus()
  end)
  window:SetScript("OnDragStart", function(self)
    if resize then return end
    clearSearchFocus()
    self.moving = true
    self:StartMoving()
  end)
  window:SetScript("OnDragStop", function(self)
    if not self.moving then return end
    self.moving = nil
    self:StopMovingOrSizing()
    local point, _, relative, x, yy = self:GetPoint()
    if point then Helper.db.settingsWindow.position = { point, relative, x, yy } end
  end)
  W.Shadow(window, 18, .55)
  W.Surface(window, "lg", W.colors.window, W.colors.borderStrong, "BACKGROUND", -2)

  -- Resize grip is created as the first Button child of window.
  local grip = CreateFrame("Button", nil, window)
  grip:SetSize(18, 18); grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip.glyph = W.Glyph(grip, "icon_grip.png", 16, W.colors.muted)
  grip.glyph:SetPoint("CENTER")
  grip:SetScript("OnEnter", function(self) W.SetColor(self.glyph, unpack(W.colors.label)) end)
  grip:SetScript("OnLeave", function(self) W.SetColor(self.glyph, unpack(W.colors.muted)) end)
  grip:SetScript("OnMouseDown", function(_, key)
    if key ~= "LeftButton" then return end
    local scale = window:GetEffectiveScale()
    local parentScale = UIParent:GetEffectiveScale()
    local left, top = window:GetLeft(), window:GetTop()
    local x, rawY = GetCursorPosition()
    if not left or not top or not x or not rawY or scale <= 0 then return end
    local minW, minH, maxW, maxH = window:GetResizeBounds()
    local right = (UIParent:GetRight() or UIParent:GetWidth()) * parentScale / scale
    local bottom = (UIParent:GetBottom() or 0) * parentScale / scale
    resize = { x = x, y = rawY, scale = scale, width = window:GetWidth(), height = window:GetHeight(),
      left = left - (UIParent:GetLeft() or 0) * parentScale / scale, top = top - bottom, point = { window:GetPoint() },
      minW = minW, minH = minH, maxW = math.max(minW, math.min(maxW, right - left)), maxH = math.max(minH, math.min(maxH, top - bottom)) }
    if syncWindowUpdate then syncWindowUpdate() end
  end)
  grip:SetScript("OnMouseUp", function(_, key) if key == "LeftButton" then finishResize() end end)
  table.insert(UISpecialFrames, window:GetName())

  -- Left rail: brand, search, Home, pages by group.
  sidebar = CreateFrame("Frame", nil, window)
  sidebar:SetPoint("TOPLEFT", 1, -1); sidebar:SetPoint("BOTTOMLEFT", 1, 1); sidebar:SetWidth(RAIL)
  sidebar.bg = W.Surface(sidebar, "lg", W.colors.rail, { 1, 1, 1, 0 }, "BACKGROUND", -1)
  local railSquare = W.Solid(sidebar, "BACKGROUND", W.colors.rail[1], W.colors.rail[2], W.colors.rail[3], 1)
  railSquare:SetPoint("TOPRIGHT"); railSquare:SetPoint("BOTTOMRIGHT"); railSquare:SetWidth(14)
  local cDiv = W.colors.divider
  railDivider = W.Solid(sidebar, "BORDER", cDiv[1], cDiv[2], cDiv[3], cDiv[4] or .065)
  railDivider:SetPoint("TOPRIGHT", 0, -1); railDivider:SetPoint("BOTTOMRIGHT", 0, 1); railDivider:SetWidth(1)

  local brandBadge = W.IconBadge(sidebar, rtwIcon, 18, 26)
  brandBadge:SetPoint("TOPLEFT", 14, -14)
  local brand = W.Font(sidebar, "brand")
  brand:SetPoint("LEFT", brandBadge, "RIGHT", 8, 0); brand:SetText("ReadyToWork")
  local ver = W.Font(sidebar, "micro")
  ver:SetPoint("LEFT", brand, "RIGHT", 6, -1)
  ver:SetText("v" .. (Helper.version or ""))

  local box = W.Input(sidebar, "ReadyToWorkSettingsSearch", "Search settings...")
  searchBox = box
  box:SetSize(RAIL - 28, 28); box:SetPoint("TOPLEFT", 14, -52)
  box:HookScript("OnTextChanged", function(self)
    local text = self:GetText() or ""
    if text ~= searchText then searchText = text; scroll:SetVerticalScroll(0); draw() end
  end)
  W.Tooltip(box, "Search", "Type part of a setting's name or description: the results can be changed right there.")
  W.Rule(sidebar, "TOPLEFT", 14, -90, RAIL - 28)

  tabs = {}
  local navY = 98
  railEntry("home", "Home", rtwIcon, navY, false, 30); navY = navY + 32
  local generalSpec = Helper.features.general
  if generalSpec and generalSpec.section then
    railEntry("general", generalSpec.title, generalSpec.icon, navY, false, 28); navY = navY + 34
  end
  local lastGroup
  for _, key in ipairs(Helper.featureOrder) do
    local spec = Helper.features[key]
    if spec.section and key ~= "general" then
      if spec.group and spec.group ~= lastGroup then
        lastGroup = spec.group
        local group = W.Font(sidebar, "micro")
        group:SetPoint("TOPLEFT", 14, -navY - 5); group:SetText(spec.group:upper()); navY = navY + 22
      end
      railEntry(key, spec.title, spec.icon, navY, spec.defaults and spec.defaults.enabled ~= nil, 28)
      navY = navY + 30
    end
  end

  local updatesLine = W.Solid(sidebar, "BORDER", cDiv[1], cDiv[2], cDiv[3], cDiv[4] or .065)
  updatesLine:SetPoint("BOTTOMLEFT", 14, 40); updatesLine:SetPoint("BOTTOMRIGHT", -14, 40); updatesLine:SetHeight(1)
  updatesTab = CreateFrame("Button", nil, sidebar)
  updatesTab.isRailTab = true
  updatesTab.bg, updatesTab.border = W.Surface(updatesTab, "md", { 1, 1, 1, 0 }, { 1, 1, 1, 0 })
  updatesTab:SetSize(RAIL - 16, 26); updatesTab:SetPoint("BOTTOMLEFT", 8, 7)
  updatesTab.accent = updatesTab:CreateTexture(nil, "ARTWORK")
  W.Slice(updatesTab.accent, "pill_fill.png", 12, 6, 12, 6)
  W.SetColor(updatesTab.accent, unpack(W.colors.accent))
  updatesTab.accent:SetSize(3, 14); updatesTab.accent:SetPoint("LEFT", 3, 0)
  W.Highlight(updatesTab, "md")
  local uText = W.Font(updatesTab, "dim")
  uText:SetPoint("LEFT", 12, 0); uText:SetPoint("RIGHT", -22, 0)
  if uText.SetWordWrap then uText:SetWordWrap(false) end
  uText:SetText("What's new  ·  v" .. (Helper.version or ""))
  updatesTab.name = uText
  local setDot, unreadDot, unreadGlow = W.Dot(updatesTab)
  unreadDot:SetPoint("RIGHT", -10, 0)
  local function setUnread(unread)
    if unread then
      setDot(true)
      unreadDot:Show()
    else
      unreadDot:Hide()
      unreadGlow:Hide()
    end
  end
  setUnread(false)
  updatesTab.setUnread = setUnread
  updatesTab:SetScript("OnClick", function()
    stopDrag()
    clearSearchFocus()
    if searchBox and searchBox:GetText() ~= "" then searchBox:SetText(""); searchText = "" end
    current = "updates"; scroll:SetVerticalScroll(0); draw()
  end)
  W.Tooltip(updatesTab, "What's new", "View recent ReadyToWork updates and release notes.", "ANCHOR_RIGHT")

  minHeight = math.max(560, navY + 58)

  -- Header.
  local close = W.Button(window, "", "ghost")
  closeButton = close
  close:SetSize(24, 24); close:SetPoint("TOPRIGHT", -14, -14)
  close.glyph = W.Glyph(close, "icon_close.png", 12, W.colors.dim)
  close.glyph:SetPoint("CENTER")
  close:SetScript("OnEnter", function(self) W.SetColor(self.glyph, unpack(W.colors.text)) end)
  close:SetScript("OnLeave", function(self) W.SetColor(self.glyph, unpack(W.colors.dim)) end)
  close:SetScript("OnClick", function() window:Hide() end)

  headerBadge, headerIcon = W.IconBadge(window, questionMark, 26, 38)
  heading = W.Font(window, "title")
  heading:SetPoint("TOPLEFT", headerBadge, "TOPRIGHT", 12, -1)
  scopeBadge = CreateFrame("Frame", nil, window)
  scopeBadge:SetSize(84, 18)
  scopeBadge:SetPoint("LEFT", heading, "RIGHT", 10, 0)
  scopeBadge.bg, scopeBadge.border = W.Surface(scopeBadge, "pill", W.colors.surface, W.colors.border)
  scopeBadge.text = W.Font(scopeBadge, "micro")
  scopeBadge.text:SetPoint("CENTER")
  scopeBadge.text:SetJustifyH("CENTER")
  W.Tooltip(scopeBadge, function() return scopeBadge.tipTitle or "" end, function() return scopeBadge.tipBody end, "ANCHOR_BOTTOM")
  scopeBadge:Hide()
  subheading = W.Font(window, "dim")
  subheading:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
  subheading:SetWidth(math.max(120, WIDTH - 26))
  if subheading.SetWordWrap then subheading:SetWordWrap(false) end
  headerLine = W.Solid(window, "BORDER", cDiv[1], cDiv[2], cDiv[3], cDiv[4] or .065)
  headerLine:SetHeight(1)

  moreButton = W.Button(window, "")
  moreButton:SetSize(24, 24); moreButton:SetPoint("RIGHT", close, "LEFT", -6, 0)
  moreButton.glyph = W.Glyph(moreButton, "icon_more.png", 14, W.colors.label)
  moreButton.glyph:SetPoint("CENTER")
  W.Tooltip(moreButton, "More", "Restore defaults, copy from another character, or undo this page's changes.", "ANCHOR_BOTTOM")
  moreButton:SetScript("OnClick", function(self)
    local spec = Spec()
    if not spec then return end
    local function confirm() confirmBar.key = spec.key; confirmBar.text:SetText(("Put every %s setting back to its default? Lists, profiles and positions are kept."):format(spec.title)); confirmBar:Show() end
    if not (MenuUtil and MenuUtil.CreateContextMenu) then confirm(); return end
    MenuUtil.CreateContextMenu(self, function(_, root)
      root:CreateButton("Restore defaults...", confirm)
      if spec.perChar and Helper.Characters then
        local others = Helper.Characters.List()
        if #others > 0 then
          local sub = root:CreateButton("Copy from character")
          for _, charInfo in ipairs(others) do
            sub:CreateButton(charInfo.label, function()
              Helper.Characters.CopyFeature(charInfo.key, spec.key)
              draw()
            end)
          end
        end
      end
      local count = Store.Info(spec.key)
      if count > 0 then
        root:CreateButton("Undo this page's last change", function() Store.Undo(spec.key); draw() end)
      end
      local _, _, since = Store.Info(spec.key)
      if since > 0 then
        root:CreateButton("Undo this page's changes since opening", function() Store.Undo(spec.key, true); draw() end)
      end
    end)
  end)

  enabled = CreateFrame("Button", nil, window)
  enabled.bg, enabled.border = W.Surface(enabled, "pill", W.colors.surface, W.colors.border)
  W.Highlight(enabled, "pill")
  enabled:SetSize(104, 24); enabled:SetPoint("RIGHT", moreButton, "LEFT", -6, 0)
  enabled.label = W.Font(enabled, "small")
  enabled.setSwitch, enabled.rail = W.Switch(enabled)
  enabled.rail:SetPoint("RIGHT", -6, 0)
  enabled.label:SetPoint("RIGHT", enabled.rail, "LEFT", -8, 0)
  enabled:SetScript("OnClick", function()
    toggleFeature(current)
  end)

  moveFramesButton = W.Button(window, "Move frames", "primary")
  moveFramesButton:SetSize(116, 22)
  moveFramesButton:SetScript("OnClick", function() startMoveFrames(nil) end)
  moveFramesButton:SetScript("OnEnter", function(self)
    W.SetColor(self.bg, .15, .54, .39, .88)
    if self.border then W.SetColor(self.border, .32, .96, .70, .90) end
    if Helper.Unlock and Helper.Unlock.ShowPreviewTooltip then
      Helper.Unlock.ShowPreviewTooltip(self, "ANCHOR_BOTTOM")
    elseif Helper.Unlock and Helper.Unlock.Preview then
      Helper.Unlock.Preview(true)
    else
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:SetText("Move frames", 1, 1, 1)
      GameTooltip:AddLine("Click to drag, scroll to resize, or right-click ReadyToWork frames to reset them.", nil, nil, nil, true)
      GameTooltip:Show()
    end
  end)
  moveFramesButton:SetScript("OnLeave", function(self)
    W.Style(self, "primary")
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    if Helper.Unlock and Helper.Unlock.Preview then Helper.Unlock.Preview(false) end
  end)

  showAllButton = W.Button(window, "Show all")
  showAllButton:SetSize(74, 24); showAllButton:SetPoint("RIGHT", enabled, "LEFT", -6, 0)
  showAllButton:SetScript("OnClick", function() Helper.OpenSettings(current) end)
  W.Tooltip(showAllButton, "Show all", "Opens the whole settings window, with every page.", "ANCHOR_BOTTOM")

  confirmBar = CreateFrame("Frame", nil, window)
  confirmBar:SetHeight(36); confirmBar:SetFrameLevel(window:GetFrameLevel() + 20)
  confirmBar:EnableMouse(true)
  confirmBar.bg, confirmBar.border = W.Surface(confirmBar, "md", W.colors.dangerBg, W.colors.dangerBorder)
  confirmBar.text = W.Font(confirmBar, "small")
  confirmBar.text:SetPoint("LEFT", 12, 0); confirmBar.text:SetPoint("RIGHT", -174, 0)
  if confirmBar.text.SetWordWrap then confirmBar.text:SetWordWrap(true) end
  local yes = W.Button(confirmBar, "Restore", "danger"); yes:SetSize(74, 24); yes:SetPoint("RIGHT", -86, 0)
  local no = W.Button(confirmBar, "Cancel"); no:SetSize(74, 24); no:SetPoint("RIGHT", -8, 0)
  yes:SetScript("OnClick", function()
    local key = confirmBar.key
    confirmBar:Hide()
    if key then
      local old = Helper.EditorOutput
      Helper.EditorOutput = function() end
      local ok2, problem = pcall(Store.Reset, key)
      Helper.EditorOutput = old
      if not ok2 then Helper.Print(tostring(problem)) end
    end
    draw()
  end)
  no:SetScript("OnClick", function() confirmBar:Hide() end)
  confirmBar:Hide()

  -- Page area.
  scroll = CreateFrame("ScrollFrame", nil, window)
  content = CreateFrame("Frame", nil, scroll)
  content:SetSize(WIDTH, 1); scroll:SetScrollChild(content)
  scrollbar = CreateFrame("Slider", nil, window)
  scrollbar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, 0); scrollbar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 0)
  scrollbar:SetWidth(10); scrollbar:SetOrientation("VERTICAL")
  local track = W.Solid(scrollbar, "BACKGROUND", 1, 1, 1, .04)
  track:SetPoint("TOP"); track:SetPoint("BOTTOM"); track:SetWidth(2)
  local thumb = scrollbar:CreateTexture(nil, "ARTWORK")
  W.Slice(thumb, "pill_fill.png", 12, 6, 12, 6)
  W.SetColor(thumb, .45, .50, .58, .65)
  thumb:SetSize(6, 32); scrollbar:SetThumbTexture(thumb)
  scrollbar:SetMinMaxValues(0, 1); scrollbar:Hide()
  scrollbar:SetScript("OnValueChanged", function(_, v) scroll:SetVerticalScroll(v) end)
  scroll:SetScript("OnScrollRangeChanged", function(self, _, maximum)
    maximum = math.max(0, maximum or 0)
    scrollbar:SetMinMaxValues(0, maximum); scrollbar:SetShown(maximum > 1)
    self:SetVerticalScroll(math.min(self:GetVerticalScroll(), maximum))
  end)
  scroll:SetScript("OnVerticalScroll", function(_, v)
    if scrollbar:GetValue() ~= v then scrollbar:SetValue(v) end
  end)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    self:SetVerticalScroll(math.max(0, math.min(self:GetVerticalScrollRange(), self:GetVerticalScroll() - delta * 36)))
  end)

  -- Footer dock: one Undo for every change, wherever it was made.
  footerBg = CreateFrame("Frame", nil, window)
  footerBg:SetHeight(44); footerBg:SetFrameLevel(window:GetFrameLevel())
  W.Surface(footerBg, "lg", W.colors.footer, { 1, 1, 1, 0 }, "BACKGROUND", -1)
  local footerTop = W.Solid(footerBg, "BACKGROUND", W.colors.footer[1], W.colors.footer[2], W.colors.footer[3], 1)
  footerTop:SetPoint("TOPLEFT"); footerTop:SetPoint("TOPRIGHT"); footerTop:SetHeight(14)
  footerBg.leftSquare = W.Solid(footerBg, "BACKGROUND", W.colors.footer[1], W.colors.footer[2], W.colors.footer[3], 1)
  footerBg.leftSquare:SetPoint("BOTTOMLEFT"); footerBg.leftSquare:SetSize(14, 14)
  footerLine = W.Solid(footerBg, "BORDER", cDiv[1], cDiv[2], cDiv[3], cDiv[4] or .065)
  footerLine:SetPoint("TOPLEFT"); footerLine:SetPoint("TOPRIGHT"); footerLine:SetHeight(1)

  local footerLevel = window:GetFrameLevel() + 2
  undoButton = W.Button(window, "Undo", "primary")
  undoButton:SetSize(72, 26); undoButton:SetFrameLevel(footerLevel)
  if undoButton.RegisterForClicks then undoButton:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
  undoButton:SetScript("OnClick", function(self, mouseBtn)
    if mouseBtn == "RightButton" then
      local count, _, _, since = Store.Count()
      if count > 0 and MenuUtil and MenuUtil.CreateContextMenu and Store.Recent then
        MenuUtil.CreateContextMenu(self, function(_, root)
          root:CreateTitle("Undo one change")
          for _, item in ipairs(Store.Recent(8)) do
            local sp = Helper.features[item.feature]
            local line = ("%s  (%s)"):format(item.label or "Change", sp and sp.title or tostring(item.feature or ""))
            root:CreateButton(line, function()
              Store.UndoAt(item.index)
              draw()
            end)
          end
          if since > 0 then
            root:CreateDivider()
            root:CreateButton("Revert entire visit", function()
              Store.Undo(nil, true)
              draw()
            end)
          end
        end)
      end
      return
    end
    local ok2, problem = pcall(Store.Undo)
    draw()
    if not ok2 then error(problem, 0) end
  end)
  W.Tooltip(undoButton, "Undo", function()
    local count, label, feature = Store.Count()
    if count == 0 then return "Nothing to undo since you logged in." end
    local spec = Helper.features[feature]
    return ("Left-click: undo newest change (%s · %s).\nRight-click: pick a specific recent change to undo."):format(label or "?", spec and spec.title or feature)
  end, "ANCHOR_TOP")
  revertButton = W.Button(window, "Revert visit")
  revertButton:SetSize(88, 26); revertButton:SetPoint("LEFT", undoButton, "RIGHT", 6, 0); revertButton:SetFrameLevel(footerLevel)
  revertButton:SetScript("OnClick", function()
    local ok2, problem = pcall(Store.Undo, nil, true)
    draw()
    if not ok2 then error(problem, 0) end
  end)
  W.Tooltip(revertButton, "Revert visit", "Takes back every settings change since you opened this window, on every page.", "ANCHOR_TOP")
  local save = W.Button(window, "Reload UI")
  save:SetPoint("BOTTOMRIGHT", -26, 9); save:SetSize(78, 26); save:SetFrameLevel(footerLevel)
  save:SetScript("OnClick", function() C_UI.Reload() end)
  W.Tooltip(save, "Reload UI", "Reloading saves settings to disk and clears this session's undo history.", "ANCHOR_TOP")
  editStatus = W.Font(footerBg, "dim")
  editStatus:SetPoint("LEFT", revertButton, "RIGHT", 10, 0); editStatus:SetPoint("RIGHT", save, "LEFT", -10, 0)
  editStatus:SetWordWrap(false)

  ghost = CreateFrame("Frame", nil, UIParent)
  ghost:SetFrameStrata("TOOLTIP"); ghost:SetSize(190, 36); ghost:EnableMouse(false)
  W.Shadow(ghost, 10, .45)
  ghost.bg, ghost.border = W.Surface(ghost, "md", W.colors.cardHover, W.colors.accentBorder)
  ghost.icon = CreateFrame("Frame", nil, ghost); ghost.icon:SetSize(24, 24); ghost.icon:SetPoint("LEFT", 6, 0)
  ghost.label = W.Font(ghost, "body"); ghost.label:SetPoint("LEFT", ghost.icon, "RIGHT", 8, 0); ghost.label:SetPoint("RIGHT", -6, 0); ghost:Hide()

  window:SetScript("OnHide", function(self)
    self._closedAt = type(GetTime) == "function" and GetTime() or 0
    if self.moving then
      self.moving = nil
      self:StopMovingOrSizing()
    end
    bindState.stop()
    clearSearchFocus()
    if Helper.Unlock and Helper.Unlock.Preview then Helper.Unlock.Preview(false) end
    if Helper.Flight and Helper.Flight.HidePreview then Helper.Flight.HidePreview() end
    if Helper.QuestMarkers and Helper.QuestMarkers.hidePreview then Helper.QuestMarkers.hidePreview() end
    lastDrawnPage = nil
    bagDrawPending = false
    cardExpanded = {}
    lootRunExpanded = {}
    finishResize(); stopDrag()
    if sliderEdit then Store.Finish(sliderEdit); sliderEdit = nil end
    orderCanvas, refreshFaces = nil, nil
    confirmBar:Hide()
    syncWindowUpdate()
  end)
  for _, event in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "UPDATE_BINDINGS", "ACTIVE_TALENT_GROUP_CHANGED", "BAG_UPDATE_DELAYED", "MERCHANT_SHOW",
      "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "TRAINER_SHOW", "TRAINER_UPDATE",
      "TRAINER_CLOSED", "GET_ITEM_INFO_RECEIVED" }) do
    pcall(window.RegisterEvent, window, event)
  end
  local lootItemDrawPending = false
  local function lootHistoryHasItem(id)
    local h = Helper.db and Helper.db.lootRoll and Helper.db.lootRoll.history
    if type(h) ~= "table" then return false end
    for _, item in ipairs(h.items or {}) do
      if type(item) == "table" and (item.itemID == id or item.id == id) then return true end
    end
    for _, run in ipairs(h.runs or {}) do
      if type(run) == "table" then
        for _, item in ipairs(run.items or {}) do
          if type(item) == "table" and (item.itemID == id or item.id == id) then return true end
        end
      end
    end
    return false
  end
  window:SetScript("OnEvent", function(self, event, itemID, success)
    if event == "PLAYER_REGEN_ENABLED" and bindState.restoreProp then
      local map = bindState.restoreProp
      bindState.restoreProp = nil
      for f in pairs(map) do
        if f and f.SetPropagateKeyboardInput then pcall(f.SetPropagateKeyboardInput, f, true) end
        if f then f._propDisabled = nil end
      end
    end
    if event == "PLAYER_REGEN_DISABLED" and bindState.capture then
      bindState.stop()
      if self:IsShown() then draw() end
      return
    end
    if not self:IsShown() then return end
    local key = current
    if event == "PLAYER_REGEN_ENABLED" or (event == "ACTIVE_TALENT_GROUP_CHANGED" and (key == "barProfiles" or key == "home")) then draw()
    elseif event == "UPDATE_BINDINGS" and key == "lootRoll" then draw()
    elseif (event == "MERCHANT_SHOW" or event == "MERCHANT_CLOSED") and (key == "vendor" or key == "home") then draw()
    elseif (event == "MAIL_SHOW" or event == "MAIL_CLOSED" or event == "MAIL_INBOX_UPDATE") and (key == "mailbox" or key == "home") then draw()
    elseif (event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" or event == "TRAINER_CLOSED") and (key == "trainAll" or key == "home") then draw()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
      if (issecretvalue and (issecretvalue(itemID) or issecretvalue(success))) or not success then return end
      if key == "destroy" and Helper.db.destroy and ((Helper.db.destroy.keep and Helper.db.destroy.keep[itemID] == true) or (Helper.db.destroy.included and Helper.db.destroy.included[itemID])) then
        draw()
      elseif key == "vendor" and Helper.db.vendor and Helper.db.vendor.included and Helper.db.vendor.included[itemID] then
        draw()
      elseif key == "lootRoll" and lootHistoryHasItem(itemID) and not lootItemDrawPending then
        lootItemDrawPending = true
        C_Timer.After(0.2, function()
          lootItemDrawPending = false
          if window and window:IsShown() and current == "lootRoll" then draw() end
        end)
      end
    elseif event == "BAG_UPDATE_DELAYED" and (key == "open" or key == "destroy" or key == "home") then
      if not bagDrawPending then
        bagDrawPending = true
        C_Timer.After(0.25, function()
          if bagDrawPending then
            bagDrawPending = false
            if window and window:IsShown() then draw() end
          end
        end)
      end
    end
  end)
  window:Hide()
end

local function layout()
  local left = leftEdge()
  sidebar:SetShown(not focused)
  footerBg:ClearAllPoints()
  if focused then footerBg:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", 1, 1)
  else footerBg:SetPoint("BOTTOMLEFT", sidebar, "BOTTOMRIGHT", 0, 0) end
  if footerBg.leftSquare then footerBg.leftSquare:SetShown(not focused) end
  footerBg:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -1, 1)
  undoButton:ClearAllPoints(); undoButton:SetPoint("BOTTOMLEFT", left, 9)
  headerBadge:ClearAllPoints(); headerBadge:SetPoint("TOPLEFT", left, -15)
  headerLine:ClearAllPoints(); headerLine:SetPoint("TOPLEFT", left, -68); headerLine:SetPoint("TOPRIGHT", window, "TOPRIGHT", -18, -68)
  confirmBar:ClearAllPoints(); confirmBar:SetPoint("TOPLEFT", left, -72); confirmBar:SetPoint("TOPRIGHT", window, "TOPRIGHT", -18, -72)
  scroll:ClearAllPoints(); scroll:SetPoint("TOPLEFT", left, -78); scroll:SetPoint("BOTTOMRIGHT", -38, 48)
  if subheading then subheading:SetWidth(math.max(120, WIDTH - 26)) end
  placeHeaderButtons()
end

open = function(name, oneFeature, keepVisit)
  local spec = Helper.FeatureByName(name)
  if name == "updates" or name == "changelog" then current = "updates"
  elseif spec and spec.section then current = spec.key
  elseif name == "home" then current = "home" end
  if not window then build() end
  finishResize(); stopDrag()
  if not window:IsShown() and not keepVisit then Store.StartVisit() end
  focused = oneFeature == true and spec ~= nil
  clearSearchFocus()
  if searchBox and searchBox:GetText() ~= "" then searchBox:SetText(""); searchText = "" end
  local left = leftEdge()
  Helper.db.settingsWindow = Helper.db.settingsWindow or {}
  local saved = Helper.db.settingsWindow
  WIDTH = math.max(560, math.min(1040, tonumber(saved.contentWidth) or 760))
  local height = math.max(minHeight, math.min(920, tonumber(saved.height) or math.max(700, minHeight)))
  local width = left + WIDTH + 42
  local uiW = math.max(200, tonumber(UIParent:GetWidth()) or 1280)
  local uiH = math.max(200, tonumber(UIParent:GetHeight()) or 720)
  local scale = math.max(0.5, math.min(1, (uiW - 12) / (left + 560 + 42), (uiH - 12) / minHeight))
  width = math.min(width, (uiW - 12) / scale)
  height = math.min(height, (uiH - 12) / scale)
  WIDTH = width - left - 42
  window:SetScale(scale)
  window:SetResizeBounds(left + 560 + 42, minHeight, math.min(left + 1040 + 42, (uiW - 12) / scale), math.min(920, (uiH - 12) / scale))
  window:SetSize(width, height)
  content:SetWidth(WIDTH)
  window:ClearAllPoints()
  if type(saved.position) == "table" and type(saved.position[1]) == "string" then
    window:SetPoint(saved.position[1], UIParent, saved.position[2], saved.position[3], saved.position[4])
  else
    window:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
  layout()
  window:Show()
  if window.Raise then window:Raise() end
  scroll:SetVerticalScroll(0); draw()
end

-- Opens the settings window: on the page `name` names (a title, an older title, a key or a command word), or
-- where it was last.
function Helper.OpenSettings(name) open(name, false) end
-- Opens one page on its own, without the page list (from a helper's own button); "Show all" adds the list.
function Helper.OpenFeatureSettings(name) open(name, true) end
function Helper.ActiveSettingsPage()
  if window and window:IsShown() and searchText == "" then return current end
  return nil
end
function Helper.ShowVendorHistory()
  if Helper.Vendor and Helper.Vendor.OpenItemsManager then
    Helper.Vendor.OpenItemsManager("log")
  else
    open("vendor", false)
  end
end
function Helper.RefreshSettings(name)
  local spec = Helper.FeatureByName(name)
  if window and window:IsShown() and spec and (spec.key == current or current == "home") then draw() end
  if Helper.Manager and Helper.Manager.RefreshAll then Helper.Manager.RefreshAll() end
end

-- A change made anywhere else shows at once: the footer always, the page when it is the one on show.
Store.OnChange(function(feature)
  if not window or not window:IsShown() then return end
  footer()
  if not inWindowEdit then
    local spec = Helper.features[feature]
    if feature == current or current == "home" or searchText ~= "" or (spec and not spec.section) then draw() end
  end
end)

Helper.commands.settings = function(rest) Helper.OpenSettings(rest ~= "" and rest or nil) end
Helper.help[#Helper.help + 1] = "/rtw settings [page] - open the settings window"
