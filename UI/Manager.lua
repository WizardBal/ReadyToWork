-- Shared O(1) pooled, searchable, paginated FULLSCREEN_DIALOG manager window shell for ReadyToWork.
-- Used by all ReadyToWork manager screens (Quick destroy, Spell ranks, Loot roll history, Bar profiles,
-- Auto-open, Minimap buttons, Mailbox recipients, Character copy, Flight routes, What's new & Diagnostics).
--
-- Design invariants:
--   * Strictly 10 pre-allocated pooled rows (O(1) widgets regardless of dataset size).
--   * Zero idle OnUpdate (OnUpdate is never attached).
--   * Closed-window Refresh() early-returns immediately (0.00ms / 0.00KB idle work).
--   * Single-axis non-overlapping 2D anchors validated across all bar modes & row button counts.
--   * FULLSCREEN_DIALOG strata + SetToplevel(true) + Raise() + combat-safe drag/OnHide cleanup.
--   * UISpecialFrames registration with same-frame Escape return-to-Settings.

local _, Helper = ...

local Manager = {}
Helper.Manager = Manager

local MANAGER_STRATA = "FULLSCREEN_DIALOG"
local PAGE_SIZE = 10
local FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local instances = {}

local function Plain(v)
  if v == nil then return nil end
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local function IsProtectedInCombat(frame)
  return InCombatLockdown and InCombatLockdown()
    and frame and type(frame.IsProtected) == "function" and frame:IsProtected()
end

local function SetSolid(tex, r, g, b, a)
  if tex.SetColorTexture then
    tex:SetColorTexture(r, g, b, a or 1)
  else
    tex:SetTexture("Interface\\Buttons\\WHITE8x8")
    tex:SetVertexColor(r, g, b, a or 1)
  end
end

local function MakeBorder(frame, px)
  local n = px or 1
  local top = frame:CreateTexture(nil, "BORDER")
  top:SetPoint("TOPLEFT", 0, 0); top:SetPoint("TOPRIGHT", 0, 0); top:SetHeight(n)
  local bot = frame:CreateTexture(nil, "BORDER")
  bot:SetPoint("BOTTOMLEFT", 0, 0); bot:SetPoint("BOTTOMRIGHT", 0, 0); bot:SetHeight(n)
  local left = frame:CreateTexture(nil, "BORDER")
  left:SetPoint("TOPLEFT", 0, 0); left:SetPoint("BOTTOMLEFT", 0, 0); left:SetWidth(n)
  local right = frame:CreateTexture(nil, "BORDER")
  right:SetPoint("TOPRIGHT", 0, 0); right:SetPoint("BOTTOMRIGHT", 0, 0); right:SetWidth(n)
  return function(r, g, b, a)
    SetSolid(top, r, g, b, a)
    SetSolid(bot, r, g, b, a)
    SetSolid(left, r, g, b, a)
    SetSolid(right, r, g, b, a)
  end
end

local function StyleButton(btn, active, danger)
  local W = Helper.Widgets
  if W and W.Style then
    W.Style(btn, danger and "danger" or (active and "primary" or nil))
    return
  end
  if btn.bg then
    if danger then
      SetSolid(btn.bg, 0.48, 0.14, 0.16, 0.96)
    elseif active then
      SetSolid(btn.bg, 0.12, 0.44, 0.32, 0.96)
    else
      SetSolid(btn.bg, 0.13, 0.15, 0.19, 0.96)
    end
  end
end

local function MakeButton(parent, text, style, w, h)
  local W = Helper.Widgets
  if W and W.Button then
    local b = W.Button(parent, text, style)
    b:SetSize(w, h)
    if b.label and b.label.SetWordWrap then b.label:SetWordWrap(false) end
    return b
  end
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w, h)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  SetSolid(b.bg, 0.13, 0.15, 0.19, 0.96)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("LEFT", 4, 0)
  b.label:SetPoint("RIGHT", -4, 0)
  b.label:SetJustifyH("CENTER")
  if b.label.SetWordWrap then b.label:SetWordWrap(false) end
  b.label:SetText(text)
  return b
end

local function SetButtonDropdown(btn, isDropdown)
  if not btn then return end
  if isDropdown then
    if not btn.chevron then
      local W = Helper.Widgets
      if W and W.Glyph then
        btn.chevron = W.Glyph(btn, "icon_chevron.png", 9, W.colors.dim)
      else
        btn.chevron = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        btn.chevron:SetText("v")
      end
      if btn.chevron.SetRotation then
        pcall(btn.chevron.SetRotation, btn.chevron, -math.pi * 0.5)
      end
      btn.chevron:SetPoint("RIGHT", btn, "RIGHT", -7, 0)
    end
    btn.chevron:Show()
    if btn.label then
      btn.label:ClearAllPoints()
      btn.label:SetPoint("LEFT", btn, "LEFT", 10, 0)
      btn.label:SetPoint("RIGHT", btn.chevron, "LEFT", -4, 0)
      btn.label:SetJustifyH("LEFT")
    end
  else
    if btn.chevron then btn.chevron:Hide() end
    if btn.label then
      btn.label:ClearAllPoints()
      btn.label:SetPoint("LEFT", btn, "LEFT", 4, 0)
      btn.label:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
      btn.label:SetJustifyH("CENTER")
    end
  end
end

-- Shared combat-safe Obsidian dropdown popup (strictly 12 pooled rows, O(1) widgets, 0 idle OnUpdate) ----

local DD_MAX_ROWS = 12
local DD_ROW_H = 24
local DD_HEADER_H = 22
local DD_FOOTER_H = 18
local DD_PAD = 6

local ddFrame, ddCatcher, ddAnchor, ddOpts
local ddItems = {}
local ddOffset = 0

function Manager.CloseDropdown()
  ddAnchor = nil
  ddOpts = nil
  if ddFrame and ddFrame:IsShown() then ddFrame:Hide() end
  if ddCatcher and ddCatcher:IsShown() then ddCatcher:Hide() end
end

function Manager.ActiveDropdown()
  return (ddFrame and ddFrame:IsShown()) and ddFrame or nil
end

local function RenderDropdown()
  if not (ddFrame and ddFrame:IsShown()) then return end
  local total = #ddItems
  local vis = math.min(DD_MAX_ROWS, total)
  local maxOff = math.max(0, total - vis)
  if ddOffset > maxOff then ddOffset = maxOff end
  if ddOffset < 0 then ddOffset = 0 end

  local hasTitle = ddOpts and type(ddOpts.title) == "string" and ddOpts.title ~= ""
  local hasScroll = total > DD_MAX_ROWS
  local topY = DD_PAD + (hasTitle and DD_HEADER_H or 0)
  local h = topY + vis * DD_ROW_H + (hasScroll and DD_FOOTER_H or 0) + DD_PAD
  local w = (ddOpts and tonumber(ddOpts.width)) or 256
  ddFrame:SetSize(w, math.max(36, h))

  if hasTitle then
    ddFrame.title:SetText(ddOpts.title)
    ddFrame.title:Show()
    ddFrame.titleLine:Show()
  else
    ddFrame.title:Hide()
    ddFrame.titleLine:Hide()
  end

  for i = 1, DD_MAX_ROWS do
    local row = ddFrame.rows[i]
    local item = (i <= vis) and ddItems[ddOffset + i] or nil
    if item then
      row.item = item
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", DD_PAD, -(topY + (i - 1) * DD_ROW_H))
      row:SetPoint("TOPRIGHT", -DD_PAD, -(topY + (i - 1) * DD_ROW_H))
      row:SetHeight(DD_ROW_H)
      if item.divider then
        row.div:Show()
        row.check:Hide()
        row.label:Hide()
        row.meta:Hide()
        row.hl:Hide()
        if row.EnableMouse then row:EnableMouse(false) end
      else
        row.div:Hide()
        if row.EnableMouse then row:EnableMouse(true) end
        row.check:SetShown(item.selected == true)
        local metaText = type(item.meta) == "string" and item.meta or ""
        local metaW = metaText ~= "" and math.min(130, math.max(54, #metaText * 6 + 8)) or 0
        if metaW > 0 then
          row.meta:ClearAllPoints()
          row.meta:SetPoint("RIGHT", -8, 0)
          row.meta:SetWidth(metaW)
          row.meta:SetText(metaText)
          row.meta:Show()
        else
          row.meta:SetText("")
          row.meta:Hide()
        end
        row.label:ClearAllPoints()
        row.label:SetPoint("LEFT", 24, 0)
        row.label:SetPoint("RIGHT", metaW > 0 and -(metaW + 12) or -8, 0)
        row.label:SetText(item.label or "")
        if item.color and row.label.SetTextColor then
          row.label:SetTextColor(item.color[1], item.color[2], item.color[3], item.color[4] or 1)
        elseif item.selected and row.label.SetTextColor then
          row.label:SetTextColor(0.32, 0.92, 0.68, 1)
        elseif row.label.SetTextColor then
          row.label:SetTextColor(0.92, 0.94, 0.97, 1)
        end
        row.hl:SetShown(item.selected == true)
        if item.selected then
          SetSolid(row.hl, 0.14, 0.36, 0.28, 0.42)
        end
        row.label:Show()
      end
      row:Show()
    else
      row.item = nil
      row:Hide()
    end
  end

  if hasScroll then
    ddFrame.footer:SetText(("Showing %d-%d of %d (scroll)"):format(ddOffset + 1, math.min(total, ddOffset + vis), total))
    ddFrame.footer:Show()
  else
    ddFrame.footer:Hide()
  end
end

local function EnsureDropdown()
  if ddFrame then return ddFrame end
  if type(CreateFrame) ~= "function" then return nil end
  local W = Helper.Widgets
  local prefix = (Helper.APP and Helper.APP.framePrefix) or "ReadyToWork"

  ddCatcher = CreateFrame("Button", prefix .. "ManagerDropdownCatcher", UIParent)
  ddCatcher:SetAllPoints(UIParent)
  ddCatcher:SetFrameStrata(MANAGER_STRATA)
  ddCatcher:SetFrameLevel(59)
  ddCatcher:EnableMouse(true)
  ddCatcher:SetScript("OnClick", function() Manager.CloseDropdown() end)
  ddCatcher:Hide()

  ddFrame = CreateFrame("Frame", prefix .. "ManagerDropdown", UIParent)
  ddFrame:SetFrameStrata(MANAGER_STRATA)
  ddFrame:SetFrameLevel(60)
  ddFrame:SetToplevel(true)
  ddFrame:SetClampedToScreen(true)
  ddFrame:EnableMouse(true)
  if ddFrame.EnableMouseWheel then ddFrame:EnableMouseWheel(true) end
  ddFrame:SetScript("OnMouseWheel", function(_, delta)
    if type(delta) ~= "number" or delta == 0 then return end
    local step = (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true) and 5 or 2
    ddOffset = ddOffset + (delta < 0 and step or -step)
    RenderDropdown()
  end)

  if W and W.Shadow then W.Shadow(ddFrame, 14, 0.62) end
  if W and W.Surface then
    W.Surface(ddFrame, "md", W.colors.window, W.colors.borderStrong, "BACKGROUND", -1)
  else
    local bg = ddFrame:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    SetSolid(bg, 0.055, 0.06, 0.075, 0.98)
    MakeBorder(ddFrame, 1)(1, 1, 1, 0.16)
  end

  ddFrame.title = (W and W.Font) and W.Font(ddFrame, "dim") or ddFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  ddFrame.title:SetPoint("TOPLEFT", 12, -DD_PAD)
  ddFrame.title:SetPoint("TOPRIGHT", -12, -DD_PAD)
  ddFrame.title:SetHeight(DD_HEADER_H - 4)
  ddFrame.title:SetJustifyH("LEFT")
  if ddFrame.title.SetWordWrap then ddFrame.title:SetWordWrap(false) end

  ddFrame.titleLine = ddFrame:CreateTexture(nil, "ARTWORK")
  SetSolid(ddFrame.titleLine, 1, 1, 1, 0.08)
  ddFrame.titleLine:SetPoint("TOPLEFT", 8, -(DD_PAD + DD_HEADER_H - 2))
  ddFrame.titleLine:SetPoint("TOPRIGHT", -8, -(DD_PAD + DD_HEADER_H - 2))
  ddFrame.titleLine:SetHeight(1)

  ddFrame.footer = (W and W.Font) and W.Font(ddFrame, "micro") or ddFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  ddFrame.footer:SetPoint("BOTTOMLEFT", 10, DD_PAD)
  ddFrame.footer:SetPoint("BOTTOMRIGHT", -10, DD_PAD)
  ddFrame.footer:SetHeight(DD_FOOTER_H - 2)
  ddFrame.footer:SetJustifyH("CENTER")
  if ddFrame.footer.SetWordWrap then ddFrame.footer:SetWordWrap(false) end

  ddFrame.rows = {}
  for i = 1, DD_MAX_ROWS do
    local row = CreateFrame("Button", nil, ddFrame)
    row:SetHeight(DD_ROW_H)
    row.hl = row:CreateTexture(nil, "BACKGROUND")
    row.hl:SetAllPoints()
    SetSolid(row.hl, 0.18, 0.20, 0.25, 0.72)
    row.hl:Hide()

    row.div = row:CreateTexture(nil, "ARTWORK")
    SetSolid(row.div, 1, 1, 1, 0.08)
    row.div:SetPoint("LEFT", 6, 0)
    row.div:SetPoint("RIGHT", -6, 0)
    row.div:SetHeight(1)
    row.div:Hide()

    if W and W.Glyph then
      row.check = W.Glyph(row, "icon_check.png", 11, { 0.32, 0.92, 0.68, 1 })
    else
      row.check = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
      row.check:SetText("*")
    end
    row.check:SetPoint("LEFT", 8, 0)
    row.check:Hide()

    row.meta = (W and W.Font) and W.Font(row, "dim") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.meta:SetHeight(16)
    row.meta:SetJustifyH("RIGHT")
    if row.meta.SetWordWrap then row.meta:SetWordWrap(false) end

    row.label = (W and W.Font) and W.Font(row, "small") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetHeight(18)
    row.label:SetJustifyH("LEFT")
    if row.label.SetWordWrap then row.label:SetWordWrap(false) end

    row:SetScript("OnEnter", function(self)
      if not (self.item and not self.item.divider) then return end
      SetSolid(self.hl, 0.18, 0.21, 0.27, 0.85)
      self.hl:Show()
    end)
    row:SetScript("OnLeave", function(self)
      if not (self.item and not self.item.divider) then return end
      if self.item.selected then
        SetSolid(self.hl, 0.14, 0.36, 0.28, 0.42)
        self.hl:Show()
      else
        self.hl:Hide()
      end
    end)
    row:SetScript("OnClick", function(self)
      local item = self.item
      if not (item and not item.divider) then return end
      local after = ddOpts and ddOpts.onAfterSelect
      Manager.CloseDropdown()
      if type(item.onSelect) == "function" then
        pcall(item.onSelect)
      end
      if type(after) == "function" then
        pcall(after)
      end
    end)
    row:Hide()
    ddFrame.rows[i] = row
  end

  ddFrame:Hide()
  return ddFrame
end

function Manager.OpenDropdown(anchorBtn, opts)
  if not (anchorBtn and type(opts) == "table" and type(opts.items) == "table" and #opts.items > 0) then
    Manager.CloseDropdown()
    return nil
  end
  if ddFrame and ddFrame:IsShown() and ddAnchor == anchorBtn then
    Manager.CloseDropdown()
    return nil
  end
  local frame = EnsureDropdown()
  if not frame then return nil end

  ddAnchor = anchorBtn
  ddOpts = opts
  ddItems = opts.items
  ddOffset = 0

  -- Scroll initially to keep selected item in view when list is long
  for i, item in ipairs(ddItems) do
    if item.selected and i > DD_MAX_ROWS then
      ddOffset = math.max(0, i - 3)
      break
    end
  end

  frame:ClearAllPoints()
  if opts.anchor == "TOP" then
    frame:SetPoint("BOTTOMRIGHT", anchorBtn, "TOPRIGHT", 0, 4)
  else
    frame:SetPoint("TOPRIGHT", anchorBtn, "BOTTOMRIGHT", 0, -4)
  end
  ddCatcher:Show()
  frame:Show()
  if frame.Raise then frame:Raise() end
  RenderDropdown()
  return frame
end

local function RegisterSpecial(name)
  if type(name) ~= "string" or name == "" or type(UISpecialFrames) ~= "table" then return end
  for _, existing in ipairs(UISpecialFrames) do
    if existing == name then return end
  end
  table.insert(UISpecialFrames, name)
end

function Manager.StripFormatting(text)
  if issecretvalue and issecretvalue(text) then return "" end
  if type(text) ~= "string" then return "" end
  local plain = text:match("|h%[(.-)%]|h") or text
  plain = plain:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|r", "")
  plain = plain:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
  return plain:match("^%s*(.-)%s*$") or ""
end

function Manager.MatchesSearch(rec, needle)
  if not needle or needle == "" then return true end
  if type(rec) ~= "table" then return false end
  if type(rec.search) == "string" and rec.search:find(needle, 1, true) then return true end
  if rec.id ~= nil and tostring(rec.id):lower():find(needle, 1, true) then return true end
  if rec.itemID ~= nil and tostring(rec.itemID):find(needle, 1, true) then return true end
  if type(rec.name) == "string" and Manager.StripFormatting(rec.name):lower():find(needle, 1, true) then return true end
  if type(rec.label) == "string" and Manager.StripFormatting(rec.label):lower():find(needle, 1, true) then return true end
  if type(rec.meta) == "string" and Manager.StripFormatting(rec.meta):lower():find(needle, 1, true) then return true end
  return false
end

function Manager.RefreshAll()
  for _, mgr in ipairs(instances) do
    if mgr.win and mgr.win:IsShown() then
      mgr:Refresh()
    end
  end
end

function Manager.HandleModifiedRowClick(rec)
  if type(rec) ~= "table" then return false end
  local shift = type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true
  local ctrl = type(IsControlKeyDown) == "function" and IsControlKeyDown() == true
  if (not shift and not ctrl) or type(HandleModifiedItemClick) ~= "function" then return false end
  local link
  if type(rec.link) == "string" and rec.link:find("|H", 1, true) then
    link = rec.link
  elseif type(rec.label) == "string" and rec.label:find("|H", 1, true) then
    link = rec.label
  elseif type(rec.name) == "string" and rec.name:find("|H", 1, true) then
    link = rec.name
  elseif rec.isSpell and type(rec.id) == "number" and C_Spell and type(C_Spell.GetSpellLink) == "function" then
    local ok, l = pcall(C_Spell.GetSpellLink, rec.id)
    if ok and Plain(l) and type(l) == "string" and l ~= "" then link = l end
  elseif not rec.isSpell and type(rec.itemID or rec.id) == "number" and C_Item and type(C_Item.GetItemInfo) == "function" then
    local ok, _, l = pcall(C_Item.GetItemInfo, rec.itemID or rec.id)
    if ok and Plain(l) and type(l) == "string" and l ~= "" then link = l end
  end
  if link then
    pcall(HandleModifiedItemClick, link)
    return true
  end
  return false
end

function Manager.CloseAll(exceptName)
  Manager.CloseDropdown()
  for _, mgr in ipairs(instances) do
    if mgr.win and mgr.win:IsShown() and mgr.config.frameName ~= exceptName then
      mgr.win._explicitClose = true
      mgr.win:Hide()
    end
  end
  local prefix = (Helper.APP and Helper.APP.framePrefix) or "ReadyToWork"
  for _, name in ipairs({ prefix .. "VendorItemsWindow", prefix .. "LootRollRulesWindow" }) do
    if name ~= exceptName then
      local f = _G[name]
      if f and f.IsShown and f:IsShown() and f.Hide then
        f._explicitClose = true
        f:Hide()
      end
    end
  end
end

function Manager.Create(config)
  assert(type(config) == "table" and type(config.frameName) == "string", "Manager.Create requires config.frameName")

  local filters = config.filters or { { key = "all", label = "All", width = 76 } }
  local mgr = {
    config = config,
    filter = config.defaultFilter or filters[1].key,
    search = "",
    page = 1,
    confirmClear = false,
    currentMatches = {},
    state = {},
    win = nil,
  }

  local function EnsureFrame()
    if mgr.win then return mgr.win end
    if type(CreateFrame) ~= "function" then return nil end
    local W = Helper.Widgets
    local winW = config.width or 620
    local hasRow2 = config.barMode ~= nil
    local winH = config.height or (hasRow2 and 568 or 532)

    local win = CreateFrame("Frame", config.frameName, UIParent)
    win:SetSize(winW, winH)
    win:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    win:SetFrameStrata(MANAGER_STRATA)
    win:SetToplevel(true)
    win:SetFrameLevel(20)
    win:EnableMouse(true)
    if win.EnableMouseWheel then win:EnableMouseWheel(true) end
    win:SetScript("OnMouseWheel", function(_, delta)
      if type(delta) ~= "number" or delta == 0 then return end
      local step = (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true) and 5 or 1
      local totalPages = math.max(1, math.ceil(#mgr.currentMatches / PAGE_SIZE))
      local nextPage = delta < 0 and math.min(totalPages, mgr.page + step) or math.max(1, mgr.page - step)
      if nextPage ~= mgr.page then
        mgr.page = nextPage
        mgr.confirmClear = false
        mgr:Refresh()
      end
    end)
    win:SetMovable(true)
    win:SetClampedToScreen(true)
    win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", function(self)
      if IsProtectedInCombat(self) then return end
      self.moving = true
      self:StartMoving()
    end)
    win:SetScript("OnDragStop", function(self)
      if not self.moving then return end
      self.moving = nil
      if not IsProtectedInCombat(self) then self:StopMovingOrSizing() end
    end)
    win:SetScript("OnHide", function(self)
      Manager.CloseDropdown()
      if self.moving then
        self.moving = nil
        if not IsProtectedInCombat(self) then self:StopMovingOrSizing() end
      end
      mgr.confirmClear = false
      local explicit = self._explicitClose
      self._explicitClose = nil
      local closedAt = type(GetTime) == "function" and GetTime() or 0
      if not explicit and (mgr.search or "") ~= "" then
        local keepOver = self._openedOverSettings
        mgr.search = ""
        mgr.page = 1
        if win.searchBox and win.searchBox.SetText then win.searchBox:SetText("") end
        if C_Timer and C_Timer.After then
          C_Timer.After(0, function()
            local sw = (type(getfenv) == "function" and getfenv(1) or _G)[((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "SettingsWindow"]
            if keepOver and sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
              if Helper.ReopenSettings then Helper.ReopenSettings()
              elseif Helper.OpenSettings then Helper.OpenSettings() end
            end
            self._openedOverSettings = keepOver
            self:Show()
            if self.Raise then self:Raise() end
            mgr:Refresh()
          end)
        end
        return
      end
      if config.onHide then pcall(config.onHide, mgr) end
      if self._openedOverSettings then
        self._openedOverSettings = nil
        if C_Timer and C_Timer.After then
          C_Timer.After(0, function()
            local sw = (type(getfenv) == "function" and getfenv(1) or _G)[((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "SettingsWindow"]
            if sw and not sw:IsShown() and sw._closedAt and math.abs(sw._closedAt - closedAt) < 0.05 then
              if Helper.ReopenSettings then Helper.ReopenSettings()
              elseif Helper.OpenSettings then Helper.OpenSettings() end
            end
          end)
        end
      end
    end)

    if W and W.Shadow then W.Shadow(win, 18, 0.58) end
    if W and W.Surface then
      W.Surface(win, "lg", W.colors.window, W.colors.borderStrong, "BACKGROUND", -1)
      if W.TopSheen then W.TopSheen(win, 0.03) end
    else
      local bg = win:CreateTexture(nil, "BACKGROUND")
      bg:SetAllPoints()
      SetSolid(bg, 0.05, 0.06, 0.08, 0.98)
      MakeBorder(win, 1)(1, 1, 1, 0.18)
    end

    local iconTex = config.icon or FALLBACK_ICON
    if not iconTex:find("\\", 1, true) then iconTex = "Interface\\Icons\\" .. iconTex end
    if W and W.IconBadge then
      local badge = W.IconBadge(win, iconTex, 20, 32)
      badge:SetPoint("TOPLEFT", 16, -12)
    else
      local icon = win:CreateTexture(nil, "ARTWORK")
      icon:SetSize(32, 32)
      icon:SetPoint("TOPLEFT", 16, -12)
      icon:SetTexture(iconTex)
    end

    local closeBtn = MakeButton(win, "X", nil, 26, 26)
    closeBtn:SetPoint("TOPRIGHT", -14, -14)
    closeBtn:SetScript("OnClick", function() win._explicitClose = true; win:Hide() end)
    win.closeBtn = closeBtn

    win.title = (W and W.Font) and W.Font(win, "brand") or win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    win.title:SetPoint("TOPLEFT", 56, -12)
    win.title:SetPoint("TOPRIGHT", -50, -12)
    win.title:SetHeight(18)
    win.title:SetJustifyH("LEFT")
    if win.title.SetWordWrap then win.title:SetWordWrap(false) end
    win.title:SetText(config.title or "Manager")

    win.subtitle = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    win.subtitle:SetPoint("TOPLEFT", 56, -32)
    win.subtitle:SetPoint("TOPRIGHT", -50, -32)
    win.subtitle:SetHeight(14)
    win.subtitle:SetJustifyH("LEFT")
    if win.subtitle.SetWordWrap then win.subtitle:SetWordWrap(false) end

    local hdrLine = win:CreateTexture(nil, "ARTWORK")
    SetSolid(hdrLine, 1, 1, 1, 0.08)
    hdrLine:SetPoint("TOPLEFT", 16, -54)
    hdrLine:SetPoint("TOPRIGHT", -16, -54)
    hdrLine:SetHeight(1)

    -- Row 1: Right-aligned filter pills + left-aligned Search EditBox
    win.pills = {}
    win.pillByKey = {}
    local prevPill
    for i = #filters, 1, -1 do
      local f = filters[i]
      local pill = MakeButton(win, f.label, nil, f.width or 84, 28)
      if not prevPill then
        pill:SetPoint("TOPRIGHT", -16, -64)
      else
        pill:SetPoint("TOPRIGHT", prevPill, "TOPLEFT", -6, 0)
      end
      pill.filterKey = f.key
      pill.baseLabel = f.label
      pill:SetScript("OnClick", function()
        if win.searchBox and win.searchBox.ClearFocus then win.searchBox:ClearFocus() end
        if win.addInput and win.addInput.ClearFocus then win.addInput:ClearFocus() end
        mgr.filter = f.key
        mgr.page = 1
        mgr.confirmClear = false
        if config.onFilterChanged then pcall(config.onFilterChanged, mgr, f.key) end
        mgr:Refresh()
      end)
      if pill.EnableMouseWheel then pill:EnableMouseWheel(true) end
      pill:SetScript("OnMouseWheel", function(_, delta)
        if type(delta) ~= "number" or delta ~= delta or delta == 0 or #filters <= 1 then return end
        local curIdx = 1
        for k = 1, #filters do
          if filters[k].key == mgr.filter then curIdx = k; break end
        end
        local nextIdx = math.max(1, math.min(#filters, curIdx + (delta < 0 and 1 or -1)))
        if nextIdx ~= curIdx then
          local nextKey = filters[nextIdx].key
          mgr.filter = nextKey
          mgr.page = 1
          mgr.confirmClear = false
          if config.onFilterChanged then pcall(config.onFilterChanged, mgr, nextKey) end
          mgr:Refresh()
        end
      end)
      win.pills[i] = pill
      win.pillByKey[f.key] = pill
      prevPill = pill
    end

    local searchName = config.frameName .. "Search"
    local searchBox
    if W and W.Input then
      searchBox = W.Input(win, searchName, config.searchPlaceholder or "Search...")
    else
      searchBox = CreateFrame("EditBox", searchName, win)
      if searchBox.SetAutoFocus then searchBox:SetAutoFocus(false) end
      local sbg = searchBox:CreateTexture(nil, "BACKGROUND")
      sbg:SetAllPoints()
      SetSolid(sbg, 0.08, 0.09, 0.11, 0.96)
    end
    searchBox:SetPoint("TOPLEFT", 16, -64)
    if prevPill then
      searchBox:SetPoint("TOPRIGHT", prevPill, "TOPLEFT", -8, 0)
    else
      searchBox:SetPoint("TOPRIGHT", -16, -64)
    end
    searchBox:SetHeight(28)
    local onSearchChange = function(self)
      mgr.search = Plain(self.GetText and self:GetText()) or ""
      mgr.page = 1
      mgr.confirmClear = false
      mgr:Refresh()
    end
    if searchBox.HookScript then
      searchBox:HookScript("OnTextChanged", onSearchChange)
    else
      searchBox:SetScript("OnTextChanged", onSearchChange)
    end
    searchBox.onClear = function()
      mgr.search = ""
      mgr.page = 1
      mgr.confirmClear = false
      mgr:Refresh()
    end
    win.searchBox = searchBox

    -- Optional Row 2: Drop zone, Quick-add input, Action strip, or Toggle pills
    win.barButtons = {}
    win.barButtonByKey = {}
    win.toggles = {}
    if hasRow2 then
      local barBtns = config.barButtons or {}
      local prevBarBtn
      for i = #barBtns, 1, -1 do
        local spec = barBtns[i]
        local b = MakeButton(win, spec.label, nil, spec.width or 106, 28)
        if spec.dropdown == true or type(spec.getMenu) == "function" then
          SetButtonDropdown(b, true)
        end
        if not prevBarBtn then
          b:SetPoint("TOPRIGHT", -16, -100)
        else
          b:SetPoint("TOPRIGHT", prevBarBtn, "TOPLEFT", -6, 0)
        end
        b.spec = spec
        b:SetScript("OnClick", function()
          mgr.confirmClear = false
          if type(spec.getMenu) == "function" then
            local menuOpts = spec.getMenu(mgr, b)
            if type(menuOpts) == "table" then
              menuOpts.onAfterSelect = function() mgr:Refresh() end
              Manager.OpenDropdown(b, menuOpts)
            end
            return
          end
          if spec.onClick then spec.onClick(mgr, b) end
          mgr:Refresh()
        end)
        win.barButtons[i] = b
        if spec.key then win.barButtonByKey[spec.key] = b end
        prevBarBtn = b
      end

      if config.barMode == "drop" then
        local drop = CreateFrame("Button", nil, win)
        drop:SetPoint("TOPLEFT", 16, -100)
        if prevBarBtn then
          drop:SetPoint("TOPRIGHT", prevBarBtn, "TOPLEFT", -8, 0)
        else
          drop:SetPoint("TOPRIGHT", -16, -100)
        end
        drop:SetHeight(28)
        if W and W.Surface then
          W.Surface(drop, "md", { 0.068, 0.074, 0.088, 1 }, W.colors.accentBorder)
          if W.Highlight then W.Highlight(drop, "md") end
        else
          local dbg = drop:CreateTexture(nil, "BACKGROUND")
          dbg:SetAllPoints()
          SetSolid(dbg, 0.07, 0.08, 0.10, 0.96)
          MakeBorder(drop, 1)(0.20, 0.80, 0.56, 0.55)
        end
        drop.label = (W and W.Font) and W.Font(drop, "dim") or drop:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        drop.label:SetPoint("LEFT", 10, 0)
        drop.label:SetPoint("RIGHT", -10, 0)
        drop.label:SetHeight(16)
        drop.label:SetJustifyH("LEFT")
        if drop.label.SetWordWrap then drop.label:SetWordWrap(false) end
        drop.label:SetText(config.dropHint or "Drop an item here")
        local function handleDrop()
          mgr.confirmClear = false
          if config.onDrop and config.onDrop(mgr) then
            mgr:Refresh()
          end
        end
        drop:SetScript("OnReceiveDrag", handleDrop)
        drop:SetScript("OnClick", handleDrop)
        win.dropZone = drop
      elseif config.barMode == "input" then
        local addBtn = MakeButton(win, config.addLabel or "+ Add", "primary", config.addWidth or 92, 28)
        if prevBarBtn then
          addBtn:SetPoint("TOPRIGHT", prevBarBtn, "TOPLEFT", -6, 0)
        else
          addBtn:SetPoint("TOPRIGHT", -16, -100)
        end
        win.addBtn = addBtn

        local addName = config.frameName .. "AddInput"
        local addInput
        if W and W.Input then
          addInput = W.Input(win, addName, config.addPlaceholder or "Enter name...")
        else
          addInput = CreateFrame("EditBox", addName, win)
          if addInput.SetAutoFocus then addInput:SetAutoFocus(false) end
          local abg = addInput:CreateTexture(nil, "BACKGROUND")
          abg:SetAllPoints()
          SetSolid(abg, 0.08, 0.09, 0.11, 0.96)
        end
        addInput:SetPoint("TOPLEFT", 16, -100)
        addInput:SetPoint("TOPRIGHT", addBtn, "TOPLEFT", -8, 0)
        addInput:SetHeight(28)
        addInput.clearOnEscape = false
        local function submitAdd()
          mgr.confirmClear = false
          local text = Plain(addInput.GetText and addInput:GetText()) or ""
          if config.onAdd and config.onAdd(mgr, text) then
            if addInput.SetText then addInput:SetText("") end
            if addInput.ClearFocus then addInput:ClearFocus() end
            mgr:Refresh()
          end
        end
        addBtn:SetScript("OnClick", submitAdd)
        if addInput.HookScript then
          addInput:HookScript("OnEnterPressed", submitAdd)
        else
          addInput:SetScript("OnEnterPressed", submitAdd)
        end
        win.addInput = addInput
      elseif config.barMode == "toggles" then
        local toggleSpecs = config.toggles or {}
        local xOff = 16
        for i, tspec in ipairs(toggleSpecs) do
          local tw = tspec.width or 78
          local tb = MakeButton(win, tspec.label, nil, tw, 28)
          tb:SetPoint("TOPLEFT", xOff, -100)
          tb.toggleKey = tspec.key
          tb:SetScript("OnClick", function()
            mgr.confirmClear = false
            if config.onToggle then config.onToggle(mgr, tspec.key) end
            mgr:Refresh()
          end)
          win.toggles[i] = tb
          xOff = xOff + tw + 6
        end
      elseif config.barMode == "actions" then
        local info = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        info:SetPoint("TOPLEFT", 16, -106)
        if prevBarBtn then
          info:SetPoint("TOPRIGHT", prevBarBtn, "TOPLEFT", -8, -6)
        else
          info:SetPoint("TOPRIGHT", -16, -106)
        end
        info:SetHeight(16)
        info:SetJustifyH("LEFT")
        if info.SetWordWrap then info:SetWordWrap(false) end
        info:SetText(config.barHint or "")
        win.barInfo = info
      end
    end

    -- Pooled 10-row viewport (strictly O(1) widgets)
    local showIcon = config.showIcon ~= false
    local listStartY = hasRow2 and -136 or -100
    win.rows = {}
    for i = 1, PAGE_SIZE do
      local row = CreateFrame("Button", nil, win)
      if row.RegisterForClicks then row:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
      local rowTop = listStartY - (i - 1) * 36
      row:SetPoint("TOPLEFT", 16, rowTop)
      row:SetPoint("TOPRIGHT", -16, rowTop)
      row:SetHeight(36)
      row:EnableMouse(true)

      local div = row:CreateTexture(nil, "BACKGROUND")
      SetSolid(div, 1, 1, 1, 0.065)
      div:SetPoint("BOTTOMLEFT", 0, 0)
      div:SetPoint("BOTTOMRIGHT", 0, 0)
      div:SetHeight(1)

      if showIcon then
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(22, 22)
        row.icon:SetPoint("LEFT", 4, 0)
        row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
      end

      row.btns = {}
      for bIdx = 1, 4 do
        local btn = MakeButton(row, "", nil, 68, 26)
        btn:SetScript("OnClick", function()
          local rec = row.record
          local act = btn.actionSpec
          if not (rec and act) then return end
          mgr.confirmClear = false
          if type(act.getMenu) == "function" then
            local menuOpts = act.getMenu(rec, btn, mgr)
            if type(menuOpts) == "table" then
              menuOpts.onAfterSelect = function() mgr:Refresh() end
              Manager.OpenDropdown(btn, menuOpts)
            end
            return
          end
          if not act.onClick then return end
          act.onClick(rec, mgr)
          mgr:Refresh()
        end)
        btn:Hide()
        row.btns[bIdx] = btn
      end

      row.meta = (W and W.Font) and W.Font(row, "dim") or row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      row.meta:SetHeight(16)
      row.meta:SetJustifyH("RIGHT")
      if row.meta.SetWordWrap then row.meta:SetWordWrap(false) end

      row.name = (W and W.Font) and W.Font(row, "body") or row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      row.name:SetHeight(18)
      row.name:SetJustifyH("LEFT")
      if row.name.SetWordWrap then row.name:SetWordWrap(false) end

      row:SetScript("OnClick", function(self, mouseBtn)
        local rec = self.record
        if not rec then return end
        local pureAlt = mouseBtn == "LeftButton"
          and (type(IsAltKeyDown) == "function" and IsAltKeyDown() == true)
          and not (type(IsShiftKeyDown) == "function" and IsShiftKeyDown() == true)
          and not (type(IsControlKeyDown) == "function" and IsControlKeyDown() == true)
        if mouseBtn == "LeftButton" and not pureAlt and Manager.HandleModifiedRowClick(rec) then
          return
        end
        if mouseBtn == "RightButton" or pureAlt then
          if config.onRowRightClick then
            mgr.confirmClear = false
            config.onRowRightClick(rec, mgr)
            mgr:Refresh()
          elseif type(rec.actions) == "table" and rec.actions[1] and rec.actions[1].enabled ~= false
              and not rec.actions[1].danger and type(rec.actions[1].onClick) == "function" then
            mgr.confirmClear = false
            rec.actions[1].onClick(rec, mgr)
            mgr:Refresh()
          end
        elseif mouseBtn == "LeftButton" and config.onRowClick then
          mgr.confirmClear = false
          config.onRowClick(rec, mgr)
          mgr:Refresh()
        end
      end)
      row:SetScript("OnEnter", function(self)
        local rec = self.record
        if not (GameTooltip and rec and config.onTooltip) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        pcall(config.onTooltip, GameTooltip, rec, mgr)
        GameTooltip:Show()
      end)
      row:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then
          GameTooltip:Hide()
        end
      end)

      row:Hide()
      win.rows[i] = row
    end

    win.emptyText = (W and W.Font) and W.Font(win, "dim") or win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    win.emptyText:SetPoint("TOPLEFT", 28, listStartY - 120)
    win.emptyText:SetPoint("TOPRIGHT", -28, listStartY - 120)
    win.emptyText:SetHeight(48)
    win.emptyText:SetJustifyH("CENTER")
    if win.emptyText.SetWordWrap then win.emptyText:SetWordWrap(true) end
    win.emptyText:Hide()

    -- Footer: divider + optional Clear / secondary button + pagination + Done
    local ftrLine = win:CreateTexture(nil, "ARTWORK")
    SetSolid(ftrLine, 1, 1, 1, 0.08)
    ftrLine:SetPoint("BOTTOMLEFT", 16, 52)
    ftrLine:SetPoint("BOTTOMRIGHT", -16, 52)
    ftrLine:SetHeight(1)

    local leftEdge = 16
    if config.onClear then
      win.clearBtn = MakeButton(win, config.clearLabel or "Clear all", nil, 122, 28)
      win.clearBtn:SetPoint("BOTTOMLEFT", leftEdge, 14)
      win.clearBtn:SetScript("OnClick", function()
        if #mgr.currentMatches == 0 then return end
        if not mgr.confirmClear then
          mgr.confirmClear = true
          mgr:Refresh()
          return
        end
        mgr.confirmClear = false
        config.onClear(mgr, mgr.currentMatches)
        mgr.page = 1
        mgr:Refresh()
      end)
      leftEdge = leftEdge + 128
    end

    if config.footerButton then
      local fspec = config.footerButton
      local fb = MakeButton(win, fspec.label, nil, fspec.width or 106, 28)
      fb:SetPoint("BOTTOMLEFT", leftEdge, 14)
      fb:SetScript("OnClick", function()
        mgr.confirmClear = false
        if fspec.onClick then fspec.onClick(mgr) end
        mgr:Refresh()
      end)
      win.footerBtn = fb
    end

    win.doneBtn = MakeButton(win, "Done", "primary", 72, 28)
    win.doneBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    win.doneBtn:SetScript("OnClick", function() win._explicitClose = true; win:Hide() end)

    win.nextBtn = MakeButton(win, "Next >", nil, 58, 28)
    win.nextBtn:SetPoint("RIGHT", win.doneBtn, "LEFT", -10, 0)
    win.nextBtn:SetScript("OnClick", function()
      mgr.page = mgr.page + 1
      mgr.confirmClear = false
      mgr:Refresh()
    end)

    win.pageBtn = CreateFrame("Button", nil, win)
    win.pageBtn:SetSize(78, 28)
    win.pageBtn:SetPoint("RIGHT", win.nextBtn, "LEFT", -4, 0)
    if win.pageBtn.RegisterForClicks then win.pageBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    win.pageBtn:SetScript("OnClick", function(self, mouseBtn)
      if mouseBtn == "RightButton" then
        Manager.CloseDropdown()
        if mgr.page ~= 1 then
          mgr.page = 1
          mgr.confirmClear = false
          mgr:Refresh()
        end
        return
      end
      local totalPages = math.max(1, math.ceil(#mgr.currentMatches / PAGE_SIZE))
      if totalPages <= 1 then return end
      local items = {}
      for p = 1, totalPages do
        local first = (p - 1) * PAGE_SIZE + 1
        local last = math.min(#mgr.currentMatches, p * PAGE_SIZE)
        local pageNum = p
        items[#items + 1] = {
          label = ("Page %d"):format(pageNum),
          meta = ("%d-%d"):format(first, last),
          selected = mgr.page == pageNum,
          onSelect = function()
            mgr.page = pageNum
            mgr.confirmClear = false
          end,
        }
      end
      Manager.OpenDropdown(self, {
        title = ("Jump to page (%d total)"):format(totalPages),
        width = 186,
        anchor = "TOP",
        items = items,
        onAfterSelect = function() mgr:Refresh() end,
      })
    end)
    win.pageBtn:SetScript("OnEnter", function(self)
      if not GameTooltip then return end
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      GameTooltip:SetText("Page navigation", 1, 1, 1)
      GameTooltip:AddLine("Click: jump to any page · Mouse wheel: flip pages · Shift-wheel: jump 5 · Right-click: Page 1.", .78, .84, .90, true)
      GameTooltip:Show()
    end)
    win.pageBtn:SetScript("OnLeave", function(self)
      if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)

    win.pageText = (W and W.Font) and W.Font(win.pageBtn, "small") or win.pageBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    win.pageText:SetPoint("LEFT", 0, 0)
    win.pageText:SetPoint("RIGHT", 0, 0)
    win.pageText:SetHeight(20)
    win.pageText:SetJustifyH("CENTER")
    if win.pageText.SetWordWrap then win.pageText:SetWordWrap(false) end

    win.prevBtn = MakeButton(win, "< Prev", nil, 58, 28)
    win.prevBtn:SetPoint("RIGHT", win.pageBtn, "LEFT", -4, 0)
    win.prevBtn:SetScript("OnClick", function()
      mgr.page = math.max(1, mgr.page - 1)
      mgr.confirmClear = false
      mgr:Refresh()
    end)

    RegisterSpecial(config.frameName)
    win:Hide()
    mgr.win = win
    return win
  end

  function mgr:Refresh()
    if not (self.win and self.win:IsShown()) then return end
    local win = self.win
    local data = config.getData(self) or {}

    if data.title then win.title:SetText(data.title) end
    win.subtitle:SetText(data.subtitle or "")

    local counts = data.counts or {}
    for _, pill in ipairs(win.pills) do
      local c = counts[pill.filterKey]
      if type(c) == "number" then
        pill.label:SetText(("%s (%d)"):format(pill.baseLabel, c))
      else
        pill.label:SetText(pill.baseLabel)
      end
      StyleButton(pill, self.filter == pill.filterKey, false)
    end

    for _, b in ipairs(win.barButtons) do
      local spec = b.spec
      if spec.labelFn then b.label:SetText(spec.labelFn(self, data)) end
      local active = spec.isActive and spec.isActive(self, data) or false
      StyleButton(b, active, false)
    end
    for _, tb in ipairs(win.toggles) do
      local on = config.isToggleOn and config.isToggleOn(self, tb.toggleKey) or false
      StyleButton(tb, on, false)
    end
    if win.barInfo and data.barInfo then
      win.barInfo:SetText(data.barInfo)
    end
    if win.dropZone and data.dropHint then
      win.dropZone.label:SetText(data.dropHint)
    end

    local needle = (self.search or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
    local source = data.items or {}
    local matches = {}
    for i = 1, #source do
      local rec = source[i]
      local searchOK
      if config.matchesSearch then
        searchOK = config.matchesSearch(rec, needle, self) == true
      else
        searchOK = Manager.MatchesSearch(rec, needle)
      end
      local ok = (not config.matchesFilter or config.matchesFilter(rec, self.filter, self)) and searchOK
      if ok then
        matches[#matches + 1] = rec
      end
    end
    self.currentMatches = matches

    local totalPages = math.max(1, math.ceil(#matches / PAGE_SIZE))
    if self.page > totalPages then self.page = totalPages end
    if self.page < 1 then self.page = 1 end

    local startIdx = (self.page - 1) * PAGE_SIZE + 1
    local showIcon = config.showIcon ~= false
    local defaultMetaW = config.metaWidth or 124
    for i = 1, PAGE_SIZE do
      local row = win.rows[i]
      local rec = matches[startIdx + i - 1]
      if rec then
        row.record = rec
        if showIcon and row.icon then
          local ic = rec.icon or FALLBACK_ICON
          if type(ic) == "string" and not ic:find("\\", 1, true) then ic = "Interface\\Icons\\" .. ic end
          row.icon:SetTexture(ic)
        end

        local actions = rec.actions or {}
        local rightOff = 0
        for bIdx = 1, 4 do
          local btn = row.btns[bIdx]
          local act = actions[#actions - bIdx + 1]
          if act then
            local bw = act.width or 68
            btn.actionSpec = act
            btn:SetSize(bw, 26)
            btn:ClearAllPoints()
            btn:SetPoint("RIGHT", -rightOff, 0)
            SetButtonDropdown(btn, act.dropdown == true or type(act.getMenu) == "function")
            btn.label:SetText(act.label or "")
            StyleButton(btn, act.primary == true, act.danger == true)
            if btn.SetEnabled then btn:SetEnabled(act.enabled ~= false) end
            btn:SetAlpha(act.enabled == false and 0.42 or 1)
            btn:Show()
            rightOff = rightOff + bw + 6
          else
            btn.actionSpec = nil
            btn:Hide()
          end
        end

        local metaText = rec.meta or ""
        local metaW = (metaText ~= "") and (rec.metaWidth or defaultMetaW) or 0
        row.meta:ClearAllPoints()
        if metaW > 0 then
          row.meta:SetWidth(metaW)
          row.meta:SetPoint("RIGHT", -rightOff - 4, 0)
          row.meta:SetText(metaText)
          if rec.metaColor and row.meta.SetTextColor then
            row.meta:SetTextColor(rec.metaColor[1], rec.metaColor[2], rec.metaColor[3], rec.metaColor[4] or 1)
          elseif row.meta.SetTextColor then
            row.meta:SetTextColor(0.76, 0.80, 0.86, 1)
          end
          row.meta:Show()
        else
          row.meta:SetText("")
          row.meta:Hide()
        end

        local nameLeft = showIcon and 34 or 6
        local nameRight = -(rightOff + (metaW > 0 and (metaW + 12) or 6))
        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", nameLeft, 0)
        row.name:SetPoint("RIGHT", nameRight, 0)
        row.name:SetText(rec.label or rec.name or "")
        row:Show()
      else
        row.record = nil
        row:Hide()
      end
    end

    if #matches == 0 then
      win.emptyText:SetText(data.emptyText or (needle ~= "" and "No entries match your search." or "Nothing to display."))
      win.emptyText:Show()
    else
      win.emptyText:Hide()
    end

    if win.clearBtn then
      local showClear = data.showClear ~= false
      local canClear = showClear and (data.canClear ~= false) and (#matches > 0)
      win.clearBtn:SetShown(showClear)
      if win.clearBtn.SetEnabled then win.clearBtn:SetEnabled(canClear) end
      win.clearBtn:SetAlpha(canClear and 1 or 0.42)
      if self.confirmClear and canClear then
        win.clearBtn.label:SetText("Confirm clear?")
        StyleButton(win.clearBtn, false, true)
      else
        self.confirmClear = false
        local filtered = (self.filter ~= (config.defaultFilter or filters[1].key)) or (needle ~= "")
        local lbl = data.clearLabel or (filtered and ("Clear shown (%d)"):format(#matches) or (config.clearLabel or "Clear all"))
        win.clearBtn.label:SetText(lbl)
        StyleButton(win.clearBtn, false, false)
      end
    end

    if win.footerBtn and config.footerButton then
      local showF = data.showFooterBtn ~= false
      local enF = data.footerEnabled ~= false
      win.footerBtn:SetShown(showF)
      if data.footerLabel then win.footerBtn.label:SetText(data.footerLabel) end
      if win.footerBtn.SetEnabled then win.footerBtn:SetEnabled(enF) end
      win.footerBtn:SetAlpha(enF and 1 or 0.42)
      StyleButton(win.footerBtn, false, false)
    end

    win.pageText:SetText(("Page %d / %d"):format(self.page, totalPages))
    local hasPrev = self.page > 1
    local hasNext = self.page < totalPages
    if win.prevBtn.SetEnabled then win.prevBtn:SetEnabled(hasPrev) end
    if win.nextBtn.SetEnabled then win.nextBtn:SetEnabled(hasNext) end
    win.prevBtn:SetAlpha(hasPrev and 1 or 0.42)
    win.nextBtn:SetAlpha(hasNext and 1 or 0.42)
  end

  function mgr:Open(initialFilter, initialSearch)
    local win = EnsureFrame()
    if not win then return nil end
    if Helper.Store and Helper.Store.EnsureVisit then Helper.Store.EnsureVisit() end
    Manager.CloseAll(config.frameName)
    if initialFilter ~= nil and win.pillByKey[initialFilter] then
      self.filter = initialFilter
    end
    if type(initialSearch) == "string" then
      self.search = initialSearch
      if win.searchBox and win.searchBox.SetText then win.searchBox:SetText(initialSearch) end
    elseif initialSearch == nil and self.search ~= "" then
      self.search = ""
      if win.searchBox and win.searchBox.SetText then win.searchBox:SetText("") end
    end
    self.page = 1
    self.confirmClear = false
    if config.onOpen then pcall(config.onOpen, self) end
    local sw = (type(getfenv) == "function" and getfenv(1) or _G)[((Helper.APP and Helper.APP.framePrefix) or "ReadyToWork") .. "SettingsWindow"]
    win._openedOverSettings = (sw and sw.IsShown and sw:IsShown()) == true
    win:SetFrameStrata(MANAGER_STRATA)
    win:Show()
    if win.Raise then win:Raise() end
    self:Refresh()
    return win
  end

  function mgr:Close()
    if self.win and self.win:IsShown() then
      self.win._explicitClose = true
      self.win:Hide()
    end
  end

  function mgr:SetFilter(key)
    self.filter = key
    self.page = 1
    self.confirmClear = false
    self:Refresh()
  end

  function mgr:SetSearch(text)
    self.search = tostring(text or "")
    if self.win and self.win.searchBox and self.win.searchBox.SetText then
      self.win.searchBox:SetText(self.search)
    end
    self.page = 1
    self.confirmClear = false
    self:Refresh()
  end

  function mgr:SetPage(p)
    self.page = math.max(1, tonumber(p) or 1)
    self.confirmClear = false
    self:Refresh()
  end

  function mgr:IsShown()
    return self.win ~= nil and self.win:IsShown() == true
  end

  function mgr:GetFrame()
    return self.win
  end

  instances[#instances + 1] = mgr
  return mgr
end
