-- Opt-in (OFF by default) 4-Edge Dockable Auto-Columnar Loot History Drawer.
--
-- Features:
--   - Docks cleanly to any screen edge (left, right, top, bottom) with a FIXED-PIXEL handle/header bar
--     that NEVER shifts or resizes when tucking or expanding.
--   - Right-click the handle/header bar to flip sides, change expand direction, toggle Auto-expand / Pin,
--     pick width/column density (360px 1-col / 420px 2-col / 540px 3-col), Unlock & move, Reset, or Hide.
--   - 5 filter pills with live counts (All, Won, Need, Greed, Pass) + Run switcher (Live + 10 saved runs).
--   - Left-click ANYWHERE on a drop card to expand/collapse its Auto-Columnar roll breakdown (1-3 cols);
--     Shift+Left-click links item in chat; Hover shows the shared Columnar Hover Tooltip; Right-click
--     opens quickdrop Auto-Greed / Auto-Pass menu (NO "+ Auto" clutter on cards).
--   - Zero OnUpdate scripts; zero frames allocated while OFF by default.

local ADDON, Helper = ...

local Drawer = {}
Helper.LootRollDrawer = Drawer

local HANDLE_W, HANDLE_H = 40, 116
local BAR_H = 38
local MIN_WIDTH, MAX_WIDTH, DEFAULT_WIDTH = 340, 580, 420
local CHROME_H = 124
local MIN_DRAWER_H, MAX_DRAWER_H = 204, 468
local CARD_BASE_H = 50
local CARD_GAP = 6
local MAX_POOL_CARDS = 8
local TOAST_MAX = 3
local TOAST_HOLD_SEC = 5.0
local TOAST_NEED_HOLD_SEC = 7.0
local TOAST_FADE_SEC = 0.6
local TOAST_REST_ALPHA = 0.80
local TOAST_HOVER_ALPHA = 0.96
local TOAST_W = 292
local TOAST_H = 48
local TOAST_GAP = 5
local DETAIL_ROW_H = 16
local DETAIL_HDR_H = 16
local PASS_SUMMARY_THRESHOLD = 6
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local DICE_ICON = "Interface\\Icons\\INV_Misc_Dice_01"
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"
local APP_FRAME_PREFIX = (Helper.APP and Helper.APP.framePrefix) or "ReadyToWork"
local APP_SHORT_CMD = (Helper.APP and Helper.APP.shortCmd) or "/rtw"

local EDGE_DEFAULTS = {
  left   = { "LEFT",   "LEFT",    12,   0 },
  right  = { "RIGHT",  "RIGHT",  -12,   0 },
  top    = { "TOP",    "TOP",      0, -18 },
  bottom = { "BOTTOM", "BOTTOM",   0, 110 },
}

local EDGE_FLIP = {
  left = "right",
  right = "left",
  top = "bottom",
  bottom = "top",
}

local FILTERS = {
  { key = "all",   label = "All",   rgb = { 0.37, 0.91, 0.61 }, borderCol = { 0.37, 0.91, 0.61, 0.85 } },
  { key = "won",   label = "Won",   rgb = { 0.37, 0.91, 0.61 }, borderCol = { 0.37, 0.91, 0.61, 0.85 } },
  { key = "need",  label = "Need",  rgb = { 0.37, 0.91, 0.61 }, borderCol = { 0.37, 0.91, 0.61, 0.85 } },
  { key = "greed", label = "Greed", rgb = { 0.97, 0.82, 0.38 }, borderCol = { 0.97, 0.82, 0.38, 0.85 } },
  { key = "pass",  label = "Pass",  rgb = { 0.60, 0.64, 0.68 }, borderCol = { 0.60, 0.64, 0.68, 0.85 } },
}

local COL_BORDER_DIM = { 1, 1, 1, 0.16 }
local COL_BORDER_SUBTLE = { 1, 1, 1, 0.10 }
local COL_BORDER_PIN_OFF = { 1, 1, 1, 0.14 }
local COL_BORDER_ACCENT = { 0.22, 0.88, 0.62, 0.95 }
local COL_BORDER_PIN_ON = { 0.22, 0.88, 0.62, 0.85 }
local COL_BORDER_WIN = { 0.22, 0.88, 0.62, 0.48 }
local COL_BORDER_EXP = { 0.30, 0.46, 0.64, 0.65 }
local COL_PILL_ON_BG = { 0.10, 0.36, 0.27, 0.55 }
local COL_PILL_OFF_BG = { 0.08, 0.09, 0.11, 0.80 }
local COL_RULE_GREED_BG = { 0.22, 0.18, 0.06, 0.90 }
local COL_RULE_GREED_BD = { 0.97, 0.82, 0.38, 0.55 }
local COL_RULE_PASS_BG = { 0.28, 0.09, 0.11, 0.90 }
local COL_RULE_PASS_BD = { 0.95, 0.44, 0.46, 0.55 }
local COL_CARD_BG_FALLBACK = { 0.094, 0.101, 0.118, 0.98 }
local COL_CARD_HOVER_FALLBACK = { 0.13, 0.14, 0.17, 1 }
local COL_TOAST_BG = { 0.055, 0.062, 0.076, 0.82 }
local COL_TOAST_BORDER = { 1, 1, 1, 0.16 }
local COL_TOAST_WIN_ACCENT = { 0.22, 0.88, 0.62, 0.95 }
local COL_TOAST_NEED_ACCENT = { 0.36, 0.72, 1.00, 0.88 }
local COL_TOAST_GREED_ACCENT = { 0.97, 0.82, 0.38, 0.88 }
local COL_TOAST_PASS_ACCENT = { 0.56, 0.60, 0.68, 0.65 }
local COL_TOAST_NEED_ALERT_ACCENT = { 1.00, 0.44, 0.18, 0.98 }
local COL_TOAST_NEED_ALERT_BORDER = { 1.00, 0.46, 0.20, 0.78 }
local COL_TOAST_NEED_PILL_BG = { 0.34, 0.11, 0.06, 0.94 }
local COL_TOAST_NEED_PILL_BD = { 1.00, 0.46, 0.20, 0.80 }

local CARD_HINTS = {
  { "|cff7d8ca0Click|r |cff66c8ffExpand|r", "|cff7d8ca0R-Click|r |cff66c8ffRule|r" },
  { "|cff7d8ca0Shift|r |cff66c8ffLink|r",   "|cff7d8ca0Icon|r |cff66c8ffItem|r" },
}
local CARD_HINTS_COMPACT = {
  { "|cff7d8ca0Shift|r |cff66c8ffLink|r",   "|cff7d8ca0R-Click|r |cff66c8ffRule|r" },
  { "|cff7d8ca0Icon|r |cff66c8ffItem|r",    " " },
}
local TOAST_HINTS = {
  { "|cff7d8ca0Click|r |cff66c8ffWindow|r", "|cff7d8ca0R-Click|r |cff66c8ffRule|r" },
  { "|cff7d8ca0M-Click|r |cff66c8ffHide|r", "|cff7d8ca0Shift|r |cff66c8ffLink|r" },
}

local settings
local anchor, sideHandle, edgeBar, drawer, toastStack
local hdr, runBtn, pinBtn, tuckBtn, filterBar, searchBar, searchEdit, searchClear, listArea, emptyFS, footer, statusFS, hintFS
local filterButtons = {}
local cardPool = {}
local toastPool = {}
local ghostToasts = {}
local toastHoverCount = 0
local activeMenuOwnerIsToast = false
local toastPreviewActive = false
local toastSeq = 0
local pendingToastRec = nil
local activeMenu
local tucked = true
local activeFilter = "all"
local searchQuery = ""
local syncingSearch = false
local selectedRun = "live"
local scrollOffset = 0
local unreadCount = 0
local expandedKeys = {}
local demoRecords = nil
local refreshPending = false
local chatSubscribed = false
local dragMoved = false
local lastGeomEdge, lastGeomWidth
local scratchCounts = { all = 0, won = 0, need = 0, greed = 0, pass = 0 }
local scratchFiltered = {}
local displayCache = {}
local ViewCache = {
  dataDirty = true,
  filterDirty = true,
  all = {},
  totalAll = 0,
  totalWon = 0,
  totalNeed = 0,
  filtered = scratchFiltered,
  fCount = 0,
  needle = "",
  counts = scratchCounts,
  srcRun = nil,
  srcRunId = nil,
  srcInInst = nil,
  srcHist = nil,
  srcHistLen = 0,
  srcHistLast = nil,
  srcRecent = nil,
  srcRecentLen = 0,
  srcRecentLast = nil,
  buildCount = 0,
  displayCacheCount = 0,
  lastStatusFirst = nil,
  lastStatusLast = nil,
  lastStatusCount = nil,
  lastStatusRendered = nil,
  lastStatusNeedle = nil,
  lastStatusTotal = nil,
}
local ClearGhostToasts, RenderGhostToasts, PushGhostToast, AnchorToastStack
local EnsureUI, RenderAll, RenderVisibleCards, EnsureKeyInView, RebuildViewCache, RenderChrome, InvalidateData, InvalidateFilter, IsSourceStale
local AutoTuck = {
  DELAY = 2.5,
  POLL = 0.5,
  timer = nil,
  gen = 0,
  awaySince = nil,
  clickRegistered = false,
}
local Slide = {
  OPEN_SEC = 0.18,
  CLOSE_SEC = 0.16,
  DIST = 44,
  driver = nil,
  active = false,
  dir = 0,
  progress = 0,
}

-- Secret-safe & Forever-safe helpers ----------------------------------------------------------------------

local function Readable(v)
  if canaccessvalue then
    if not canaccessvalue(v) then return false end
    if type(v) == "table" then
      if issecrettable and issecrettable(v) then return false end
      if canaccesstable then return canaccesstable(v) == true end
    end
    return true
  end
  if issecretvalue and issecretvalue(v) then return false end
  if type(v) == "table" and issecrettable and issecrettable(v) then return false end
  return true
end

local function Plain(v)
  if Readable(v) then return v end
end

local function Read(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, v = pcall(fn, ...)
  if ok then return Plain(v) end
end

local function NormalizeEdge(e)
  if type(e) == "string" then
    local low = e:lower()
    if EDGE_DEFAULTS[low] then return low end
  end
  return "left"
end

local function ClampWidth(w)
  local n = tonumber(w)
  if not n or n ~= n then return DEFAULT_WIDTH end
  return math.max(MIN_WIDTH, math.min(MAX_WIDTH, math.floor(n + 0.5)))
end

local function ColumnsForWidth(w)
  if w >= 500 then return 3 end
  if w >= 380 then return 2 end
  return 1
end

local function TooltipAnchorForEdge(edge)
  if edge == "left" then return "ANCHOR_RIGHT" end
  if edge == "right" then return "ANCHOR_LEFT" end
  if edge == "top" then return "ANCHOR_BOTTOM" end
  return "ANCHOR_TOP"
end

local function ItemIDFromLink(link)
  if type(link) ~= "string" then return nil end
  return tonumber(link:match("item:(%d+)"))
end

local function ResolveIcon(rec)
  if type(rec.icon) == "number" or (type(rec.icon) == "string" and rec.icon ~= "") then
    return rec.icon
  end
  local id = rec.itemID or ItemIDFromLink(rec.link)
  if id and C_Item then
    if type(C_Item.GetItemIconByID) == "function" then
      local tex = Read(C_Item.GetItemIconByID, id)
      if tex then
        rec.icon = tex
        return tex
      end
    end
    if type(C_Item.GetItemInfoInstant) == "function" then
      local ok, _, _, _, _, icon = pcall(C_Item.GetItemInfoInstant, id)
      icon = ok and Plain(icon) or nil
      if icon then
        rec.icon = icon
        return icon
      end
    end
  end
  return DEFAULT_ICON
end

local function InsertChatLink(link)
  if type(link) ~= "string" or link == "" then return false end
  if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then
    local ok, inserted = pcall(ChatFrameUtil.InsertLink, link)
    if ok and inserted then return true end
  end
  if type(_G.ChatEdit_InsertLink) == "function" then
    local ok, inserted = pcall(_G.ChatEdit_InsertLink, link)
    if ok and inserted then return true end
  end
  if type(HandleModifiedItemClick) == "function" then
    pcall(HandleModifiedItemClick, link)
    return true
  end
  return false
end

local function ApplySurface(frame, radius, fill, border)
  local W = Helper.Widgets
  if W and W.Surface then
    return W.Surface(frame, radius, fill, border)
  end
  local bg = frame:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints()
  if bg.SetColorTexture then bg:SetColorTexture(fill[1], fill[2], fill[3], fill[4] or 1) end
  return bg, nil
end

local function MakeFont(parent, style)
  local W = Helper.Widgets
  if W and W.Font then
    return W.Font(parent, style)
  end
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  return fs
end

local function MakeGlyph(parent, file, size, color)
  local W = Helper.Widgets
  if W and W.Glyph then
    return W.Glyph(parent, file, size, color)
  end
  local tex = parent:CreateTexture(nil, "ARTWORK")
  tex:SetTexture(MEDIA .. file)
  tex:SetSize(size, size)
  if color and tex.SetVertexColor then
    tex:SetVertexColor(color[1], color[2], color[3], color[4] or 1)
  end
  return tex
end

local function SetTexColor(tex, rgba)
  if not (tex and rgba) then return end
  if tex._rtwCol == rgba then return end
  tex._rtwCol = rgba
  local W = Helper.Widgets
  if W and W.SetColor then
    W.SetColor(tex, rgba[1], rgba[2], rgba[3], rgba[4] or 1)
  elseif tex.SetVertexColor then
    tex:SetVertexColor(rgba[1], rgba[2], rgba[3], rgba[4] or 1)
  end
end

local function EnsureMenuUtil()
  if type(InCombatLockdown) == "function" and InCombatLockdown() then return false end
  if not MenuUtil and C_AddOns and type(C_AddOns.LoadAddOn) == "function" then
    pcall(C_AddOns.LoadAddOn, "Blizzard_Menu")
  end
  return MenuUtil and type(MenuUtil.CreateContextMenu) == "function"
end

local function NormalizeOnLootMode(mode)
  if mode == "toast" or mode == "expand" or mode == "badge" then
    return mode
  end
  return nil
end

local function GetOnLootMode()
  if settings then
    local explicit = NormalizeOnLootMode(settings.drawerOnLoot)
    if explicit then return explicit end
    if settings.drawerAutoExpand == false then return "badge" end
  end
  return "toast"
end

local function CloseActiveMenu()
  if activeMenu and type(activeMenu.Close) == "function" then
    pcall(activeMenu.Close, activeMenu)
  end
  activeMenu = nil
  activeMenuOwnerIsToast = false
end

local function ClearSearchFocus()
  if searchEdit and type(searchEdit.ClearFocus) == "function" then
    pcall(searchEdit.ClearFocus, searchEdit)
  end
end

local function IsFrameMouseOver(f)
  return f ~= nil and f.IsShown and f:IsShown() == true and f.IsMouseOver and Read(f.IsMouseOver, f) == true
end

function AutoTuck.SetClickAway(active)
  local want = (active == true) and drawer ~= nil
  if want == AutoTuck.clickRegistered then return end
  AutoTuck.clickRegistered = want
  if not drawer then return end
  if want then
    if type(drawer.RegisterEvent) == "function" then
      pcall(drawer.RegisterEvent, drawer, "GLOBAL_MOUSE_DOWN")
    end
  else
    if type(drawer.UnregisterEvent) == "function" then
      pcall(drawer.UnregisterEvent, drawer, "GLOBAL_MOUSE_DOWN")
    end
  end
end

function AutoTuck.OnGlobalMouseDown()
  if tucked or not drawer or not drawer:IsShown() then
    AutoTuck.SetClickAway(false)
    return
  end
  if settings and settings.drawerPinned == true then
    AutoTuck.SetClickAway(false)
    return
  end
  if activeMenu ~= nil then return end
  if anchor and (anchor.moving == true or anchor._dragging == true) then return end
  if Helper.Unlock and ((type(Helper.Unlock.Active) == "function" and Helper.Unlock.Active() == true)
      or (type(Helper.Unlock.Previewing) == "function" and Helper.Unlock.Previewing() == true)) then
    return
  end
  if Helper.Frames and type(Helper.Frames.IsUnlocked) == "function" and Helper.Frames.IsUnlocked() == true then
    return
  end
  if IsFrameMouseOver(drawer) or IsFrameMouseOver(sideHandle) or IsFrameMouseOver(edgeBar) or IsFrameMouseOver(anchor) then
    return
  end
  Drawer.SetTucked(true)
end

function AutoTuck.Cancel()
  AutoTuck.SetClickAway(false)
  AutoTuck.gen = AutoTuck.gen + 1
  AutoTuck.awaySince = nil
  if AutoTuck.timer and type(AutoTuck.timer.Cancel) == "function" then
    pcall(AutoTuck.timer.Cancel, AutoTuck.timer)
  end
  AutoTuck.timer = nil
end

function AutoTuck.IsBlocked()
  if tucked or not drawer or not drawer:IsShown() then return true end
  if settings and settings.drawerPinned == true then return true end
  if activeMenu ~= nil then return true end
  if searchEdit and type(searchEdit.HasFocus) == "function" and Read(searchEdit.HasFocus, searchEdit) == true then
    return true
  end
  if anchor and (anchor.moving == true or anchor._dragging == true) then return true end
  if Helper.Unlock and ((type(Helper.Unlock.Active) == "function" and Helper.Unlock.Active() == true)
      or (type(Helper.Unlock.Previewing) == "function" and Helper.Unlock.Previewing() == true)) then
    return true
  end
  if Helper.Frames and type(Helper.Frames.IsUnlocked) == "function" and Helper.Frames.IsUnlocked() == true then
    return true
  end
  if IsFrameMouseOver(drawer) or IsFrameMouseOver(sideHandle) or IsFrameMouseOver(edgeBar) then
    return true
  end
  return false
end

function AutoTuck.Arm(resetAway)
  if tucked or not drawer or not drawer:IsShown() or (settings and settings.drawerPinned == true) then
    AutoTuck.Cancel()
    return
  end
  AutoTuck.SetClickAway(true)
  if resetAway then
    AutoTuck.awaySince = nil
  end
  if AutoTuck.timer and type(AutoTuck.timer.Cancel) == "function" then
    pcall(AutoTuck.timer.Cancel, AutoTuck.timer)
  end
  AutoTuck.timer = nil
  AutoTuck.gen = AutoTuck.gen + 1
  local gen = AutoTuck.gen

  local delay
  if AutoTuck.IsBlocked() then
    AutoTuck.awaySince = nil
    delay = AutoTuck.POLL
  else
    if not AutoTuck.awaySince then
      AutoTuck.awaySince = (type(GetTime) == "function" and GetTime()) or 0
    end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    local rem = AutoTuck.DELAY - (now - AutoTuck.awaySince)
    if rem <= 0.05 then
      AutoTuck.Cancel()
      Drawer.SetTucked(true)
      return
    end
    delay = math.max(0.1, rem)
  end

  local cb = function()
    if gen ~= AutoTuck.gen then return end
    AutoTuck.timer = nil
    AutoTuck.Arm(false)
  end
  if C_Timer and type(C_Timer.NewTimer) == "function" then
    AutoTuck.timer = C_Timer.NewTimer(delay, cb)
  elseif C_Timer and type(C_Timer.After) == "function" then
    AutoTuck.timer = { _after = true }
    C_Timer.After(delay, cb)
  end
end

function Slide.Apply(p)
  if not (anchor and drawer) then return end
  local clamped = math.max(0, math.min(1, tonumber(p) or 1))
  local eased
  if Slide.dir < 0 then
    eased = clamped * clamped * (3 - 2 * clamped)
  else
    local inv = 1 - clamped
    eased = 1 - inv * inv * inv
  end
  local shift = math.floor((1 - eased) * Slide.DIST + 0.5)
  local edge = Drawer.GetEdge()
  drawer:ClearAllPoints()
  if edge == "left" then
    drawer:SetPoint("LEFT", anchor, "RIGHT", 6 - shift, 0)
  elseif edge == "right" then
    drawer:SetPoint("RIGHT", anchor, "LEFT", -6 + shift, 0)
  elseif edge == "top" then
    drawer:SetPoint("TOP", anchor, "BOTTOM", 0, -6 + shift)
  else
    drawer:SetPoint("BOTTOM", anchor, "TOP", 0, 6 - shift)
  end
  if drawer.SetAlpha then
    drawer:SetAlpha(math.max(0, math.min(1, eased)))
  end
end

function Slide.EnsureDriver()
  if Slide.driver or not anchor then return Slide.driver end
  local f = CreateFrame("Frame", nil, anchor)
  f:Hide()
  Slide.driver = f
  return f
end

function Slide.Stop(snapOpen)
  Slide.active = false
  Slide.dir = 0
  Slide.pendingExpand = nil
  Slide.progress = snapOpen and 1 or 0
  if Slide.driver then
    Slide.driver:SetScript("OnUpdate", nil)
    Slide.driver:Hide()
  end
  if drawer then
    if drawer.SetClampedToScreen then drawer:SetClampedToScreen(true) end
    if snapOpen then
      if drawer.EnableMouse then drawer:EnableMouse(true) end
      Slide.Apply(1)
      drawer:Show()
    else
      Slide.Apply(1)
      if drawer.SetAlpha then drawer:SetAlpha(1) end
      drawer:Hide()
      if drawer.EnableMouse then drawer:EnableMouse(true) end
    end
  end
end

function Slide.OnUpdate(_, elapsed)
  if not Slide.active or not drawer then
    Slide.Stop(not tucked)
    return
  end
  local dt = math.min(0.25, math.max(0, tonumber(elapsed) or 0))
  local dur = (Slide.dir > 0) and Slide.OPEN_SEC or Slide.CLOSE_SEC
  Slide.progress = Slide.progress + (Slide.dir * dt / dur)
  if Slide.dir > 0 and Slide.progress >= 1 then
    Slide.Stop(true)
  elseif Slide.dir < 0 and Slide.progress <= 0 then
    Slide.Stop(false)
  else
    Slide.Apply(Slide.progress)
  end
end

function Slide.HideOwnedTooltip()
  if not (GameTooltip and type(GameTooltip.Hide) == "function" and type(GameTooltip.IsOwned) == "function") then
    return
  end
  if pinBtn and Read(GameTooltip.IsOwned, GameTooltip, pinBtn) == true then
    pcall(GameTooltip.Hide, GameTooltip)
    return
  end
  for i = 1, #cardPool do
    local c = cardPool[i]
    if c and (Read(GameTooltip.IsOwned, GameTooltip, c) == true
        or (c.iconBorder and Read(GameTooltip.IsOwned, GameTooltip, c.iconBorder) == true)) then
      pcall(GameTooltip.Hide, GameTooltip)
      return
    end
  end
end

function Slide.Play(opening)
  if not (anchor and drawer) then return end
  local drv = Slide.EnsureDriver()
  if opening then
    if not Slide.active then Slide.progress = 0 end
    Slide.dir = 1
    Slide.active = true
    if drawer.SetClampedToScreen then drawer:SetClampedToScreen(false) end
    if drawer.EnableMouse then drawer:EnableMouse(true) end
    drawer:Show()
    Slide.Apply(Slide.progress)
  else
    if not drawer:IsShown() then
      Slide.Stop(false)
      return
    end
    Slide.HideOwnedTooltip()
    if not Slide.active then Slide.progress = 1 end
    Slide.dir = -1
    Slide.active = true
    if drawer.SetClampedToScreen then drawer:SetClampedToScreen(false) end
    if drawer.EnableMouse then drawer:EnableMouse(false) end
    Slide.Apply(Slide.progress)
  end
  if drv then
    drv:SetScript("OnUpdate", Slide.OnUpdate)
    drv:Show()
  end
end

-- Record normalization, merging & filtering ---------------------------------------------------------------

local function NormalizeRecord(raw, keyPrefix, idx)
  if type(raw) ~= "table" then return nil end
  local Chat = Helper.LootRollChat
  local link = Plain(raw.link)
  local itemID = tonumber(Plain(raw.itemID)) or ItemIDFromLink(link)
  local name = Plain(raw.name)
  if (type(name) ~= "string" or name == "") and Chat and Chat.ItemDisplayName and link then
    name = Chat.ItemDisplayName(link)
  end
  name = (type(name) == "string" and name ~= "") and name or (itemID and ("Item #" .. tostring(itemID)) or "Item")

  local rolls = {}
  if type(raw.rolls) == "table" then
    for i = 1, #raw.rolls do
      local r = raw.rolls[i]
      if type(r) == "table" and type(Plain(r.name)) == "string" then
        rolls[#rolls + 1] = {
          name = Plain(r.name),
          choice = Plain(r.choice),
          roll = tonumber(Plain(r.roll)),
          isMe = Plain(r.isMe) == true,
          classFile = Plain(r.classFile),
        }
      end
    end
  end

  local uid = Plain(raw.uid)
  local dropKey = Plain(raw.dropKey)
  local key = raw.key
    or (uid and ("uid:" .. tostring(uid)))
    or (raw.id and ("chat:" .. tostring(raw.id)))
    or (keyPrefix .. ":" .. tostring(idx) .. ":" .. tostring(raw.rollID or itemID or name))

  local winner = Plain(raw.winner)
  local allPassed = Plain(raw.allPassed) == true
  local directLoot = raw.directLoot == true
  local resolved = (raw.resolved == true) or directLoot or allPassed or (type(winner) == "string" and winner ~= "")
  local clockAt = tonumber(Plain(raw.clockAt)) or tonumber(Plain(raw.resolvedAt)) or tonumber(Plain(raw.createdAt)) or 0
  local resolvedClock = tonumber(Plain(raw.resolvedClock)) or tonumber(Plain(raw.resolvedAt)) or 0

  local rawLh = tonumber(Plain(raw.lhID)) or tonumber(Plain(raw.lootHistoryID))
  local lhID = (rawLh and rawLh > 0) and rawLh or nil

  return {
    key = key,
    uid = uid,
    id = raw.id,
    rollID = raw.rollID,
    lhID = lhID,
    dropKey = dropKey,
    itemID = itemID,
    link = link,
    name = name,
    icon = Plain(raw.icon) or Plain(raw.texture),
    quality = tonumber(Plain(raw.quality)),
    count = tonumber(Plain(raw.count)),
    rolls = rolls,
    winner = winner,
    winnerIsMe = Plain(raw.winnerIsMe) == true,
    winnerClass = Plain(raw.winnerClass),
    winnerChoice = Plain(raw.winnerChoice),
    winnerRoll = tonumber(Plain(raw.winnerRoll)),
    myChoice = Plain(raw.myChoice),
    myRoll = tonumber(Plain(raw.myRoll)),
    allPassed = allPassed,
    directLoot = directLoot,
    resolved = resolved,
    isWorld = Plain(raw.isWorld) == true,
    inDungeon = raw.inDungeon == true,
    zone = Plain(raw.zone),
    clockAt = clockAt,
    resolvedClock = resolvedClock,
    at = tonumber(Plain(raw.resolvedAt)) or tonumber(Plain(raw.at)) or clockAt,
  }
end

local function CountNumericRolls(list)
  local n, sum, classN = 0, 0, 0
  for i = 1, #(list or {}) do
    local r = list[i]
    local rv = r.roll
    if type(rv) == "number" and rv > 0 then
      n = n + 1
      sum = sum + rv
    end
    if type(r.classFile) == "string" and r.classFile ~= "" then
      classN = classN + 1
    end
  end
  return n, sum, classN
end

local function SamePlayerCI(a, b)
  if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
  local la, lb = a:lower(), b:lower()
  if la == lb then return true end
  if la:sub(1, #lb + 1) == lb .. "-" then return true end
  return lb:sub(1, #la + 1) == la .. "-"
end

local function OutcomesConflict(a, b)
  if not (a.resolved and b.resolved) then return false end
  if a.allPassed ~= b.allPassed then return true end
  if a.directLoot ~= b.directLoot then return true end
  if a.winner and b.winner and not SamePlayerCI(a.winner, b.winner) then return true end
  if a.winnerRoll and b.winnerRoll and a.winnerRoll ~= b.winnerRoll then return true end
  if a.myRoll and b.myRoll and a.myRoll ~= b.myRoll then return true end
  return false
end

local function SameScaleDiff(t1, t2)
  if (t1 or 0) <= 0 or (t2 or 0) <= 0 then return nil end
  if (t1 > 1000000000) ~= (t2 > 1000000000) then return nil end
  return math.abs(t1 - t2)
end

local function SameDrop(a, b)
  if a.itemID and b.itemID and a.itemID ~= b.itemID then return false end
  if OutcomesConflict(a, b) then return false end

  if a.uid and b.uid and a.uid == b.uid then return true end

  -- Authoritative server dropKey (encounterID:lootListKey) takes priority over local client rollID.
  if a.dropKey and b.dropKey then
    return a.dropKey == b.dropKey
  end

  local useRes = (a.resolvedClock or 0) > 0 and (b.resolvedClock or 0) > 0
  local ca = useRes and a.resolvedClock or (a.clockAt or 0)
  local cb = useRes and b.resolvedClock or (b.clockAt or 0)
  local cd = SameScaleDiff(ca, cb)
  local ad = SameScaleDiff(a.at, b.at)

  -- Authoritative server lootHistoryID (lhID) takes priority over local client rollID.
  if a.lhID and b.lhID then
    if a.lhID ~= b.lhID then return false end
    local dt = cd or ad
    if dt ~= nil then return dt <= 360 end
    return true
  end

  if a.rollID and b.rollID and a.rollID ~= b.rollID then
    if a.uid and b.uid then return false end
    if a.resolved and b.resolved and not a.directLoot and not b.directLoot then
      local sameWin = (a.allPassed and b.allPassed)
        or (a.winner and b.winner and SamePlayerCI(a.winner, b.winner)
          and a.winnerRoll and b.winnerRoll and a.winnerRoll == b.winnerRoll
          and (not a.winnerChoice or not b.winnerChoice or a.winnerChoice == b.winnerChoice))
      local dt = cd or ad
      if sameWin and dt ~= nil and dt <= 15 then return true end
    end
    return false
  end

  if a.uid and b.uid and a.uid ~= b.uid then
    if not (a.resolved and b.resolved) or a.directLoot or b.directLoot then return false end
    if a.myChoice and b.myChoice and a.myChoice ~= b.myChoice then return false end
    local sameWin = (a.allPassed and b.allPassed)
      or (a.winner and b.winner and SamePlayerCI(a.winner, b.winner)
        and (not a.winnerChoice or not b.winnerChoice or a.winnerChoice == b.winnerChoice)
        and (not a.winnerRoll or not b.winnerRoll or a.winnerRoll == b.winnerRoll))
    if not sameWin then return false end
    local dt = cd or ad
    return dt ~= nil and dt <= 15
  end

  if a.rollID and b.rollID and a.rollID == b.rollID then
    local rcd = SameScaleDiff(a.clockAt, b.clockAt)
    if rcd ~= nil then return rcd <= 360 end
    if ad ~= nil then return ad <= 360 end
    return true
  end

  local winSec = useRes and 30 or 360

  if a.itemID and b.itemID and a.itemID == b.itemID then
    if a.resolved and b.resolved and a.allPassed == b.allPassed
        and ((a.allPassed and b.allPassed)
          or (a.winner and b.winner and SamePlayerCI(a.winner, b.winner)
            and (not a.winnerChoice or not b.winnerChoice or a.winnerChoice == b.winnerChoice)
            and (not a.winnerRoll or not b.winnerRoll or a.winnerRoll == b.winnerRoll))) then
      if cd ~= nil then return cd <= winSec end
      if ad ~= nil then return ad <= winSec end
      return false
    end
    if (not a.resolved) or (not b.resolved) then
      if cd ~= nil then return cd <= 360 end
      if ad ~= nil then return ad <= 360 end
    end
  end
  return false
end

local function MergeDrop(dst, src)
  local promoted = src.resolved and not dst.resolved
  if not dst.uid and src.uid then dst.uid = src.uid end
  if not dst.id and src.id then dst.id = src.id end
  if not dst.rollID and src.rollID then dst.rollID = src.rollID end
  if not dst.lhID and src.lhID then dst.lhID = src.lhID end
  if not dst.dropKey and src.dropKey then dst.dropKey = src.dropKey end
  if (dst.clockAt or 0) == 0 and (src.clockAt or 0) > 0 then dst.clockAt = src.clockAt end
  if (dst.resolvedClock or 0) == 0 and (src.resolvedClock or 0) > 0 then dst.resolvedClock = src.resolvedClock end
  if not dst.link and src.link then dst.link = src.link end
  if not dst.icon and src.icon then dst.icon = src.icon end
  if not dst.quality and src.quality then dst.quality = src.quality end
  if not dst.count and src.count then dst.count = src.count end
  if src.directLoot then dst.directLoot = true end
  if promoted then dst.resolved = true end
  if (promoted or not dst.winner) and src.winner then dst.winner = src.winner end
  if (promoted or not dst.winnerClass) and src.winnerClass then dst.winnerClass = src.winnerClass end
  if src.winnerIsMe then dst.winnerIsMe = true end
  if (promoted or not dst.winnerChoice) and src.winnerChoice then dst.winnerChoice = src.winnerChoice end
  if (promoted or not dst.winnerRoll) and src.winnerRoll then dst.winnerRoll = src.winnerRoll end
  if not dst.myChoice and src.myChoice then dst.myChoice = src.myChoice end
  if not dst.myRoll and src.myRoll then dst.myRoll = src.myRoll end
  if not dst.zone and src.zone then dst.zone = src.zone end
  if src.isWorld then dst.isWorld = true end
  if src.inDungeon then dst.inDungeon = true end
  if src.allPassed and not dst.winner then dst.allPassed = true end
  local srcNums = CountNumericRolls(src.rolls)
  local dstNums = CountNumericRolls(dst.rolls)
  local prevRolls = dst.rolls
  local otherRolls = src.rolls
  if (promoted and #(src.rolls or {}) > 0) or srcNums > dstNums or (srcNums == dstNums and #src.rolls > #dst.rolls) then
    dst.rolls = src.rolls
    otherRolls = prevRolls
  end
  if type(dst.rolls) == "table" and type(otherRolls) == "table" and #otherRolls > 0 then
    local classByName = {}
    for i = 1, #otherRolls do
      local o = otherRolls[i]
      if type(o) == "table" and type(o.name) == "string" and type(o.classFile) == "string" and o.classFile ~= "" then
        classByName[o.name:lower()] = o.classFile
      end
    end
    for i = 1, #dst.rolls do
      local r = dst.rolls[i]
      if type(r) == "table" and type(r.name) == "string" and (not r.classFile or r.classFile == "") then
        local c = classByName[r.name:lower()]
        if c then r.classFile = c end
      end
    end
  end
end

local function IsInTrackedInstance()
  if Helper.LootRoll and type(Helper.LootRoll.InDungeon) == "function" then
    local ok, res = pcall(Helper.LootRoll.InDungeon)
    if ok then return res == true end
  end
  if type(IsInInstance) == "function" then
    local ok, inInst, instType = pcall(IsInInstance)
    if ok and Plain(inInst) == true then
      local t = Plain(instType)
      return t == "party" or t == "raid"
    end
  end
  return false
end

local function SortMergedRecords(list)
  if #list <= 1 then return list end
  for i = 1, #list do list[i]._ord = i end
  table.sort(list, function(a, b)
    local ca, cb = a.clockAt or 0, b.clockAt or 0
    if ca > 0 and cb > 0 and ca ~= cb then
      return ca > cb
    end
    local aa, ab = a.at or 0, b.at or 0
    if aa > 0 and ab > 0 and aa ~= ab then
      return aa > ab
    end
    return (a._ord or 0) < (b._ord or 0)
  end)
  for i = 1, #list do list[i]._ord = nil end
  return list
end

local function InsertOrMerge(merged, rec)
  for k = 1, #merged do
    if SameDrop(merged[k], rec) then
      MergeDrop(merged[k], rec)
      return merged[k]
    end
  end
  merged[#merged + 1] = rec
  return rec
end

local function BuildWorldRecords()
  local merged = {}
  local Chat = Helper.LootRollChat
  if Chat and type(Chat.RecentRecords) == "function" then
    local recent = Chat.RecentRecords()
    if type(recent) == "table" then
      for i = #recent, 1, -1 do
        local raw = recent[i]
        if raw and raw.inDungeon ~= true and (raw.resolved or #(raw.rolls or {}) > 0) then
          local rec = NormalizeRecord(raw, "chat", i)
          if rec then
            rec.isWorld = true
            InsertOrMerge(merged, rec)
          end
        end
      end
    end
  end

  local worldList = Helper.LootRoll and type(Helper.LootRoll.WorldHistory) == "function" and Helper.LootRoll.WorldHistory() or nil
  if type(worldList) == "table" then
    for i = #worldList, 1, -1 do
      local rec = NormalizeRecord(worldList[i], "world", i)
      if rec then
        rec.isWorld = true
        InsertOrMerge(merged, rec)
      end
    end
  end

  return SortMergedRecords(merged)
end

local function BuildRunRecords()
  if selectedRun == "demo" and type(demoRecords) == "table" then
    return demoRecords
  end

  if selectedRun == "world" then
    return BuildWorldRecords()
  end

  if selectedRun ~= "live" and Helper.LootRoll and type(Helper.LootRoll.Runs) == "function" then
    local runs = Helper.LootRoll.Runs()
    for i = 1, #runs do
      local run = runs[i]
      if run and run.id == selectedRun then
        local runItems = (Helper.LootRoll.RunItems and Helper.LootRoll.RunItems(run)) or run.items
        if type(runItems) == "table" then
          local out = {}
          for j = #runItems, 1, -1 do
            local rec = NormalizeRecord(runItems[j], "run:" .. tostring(run.id), j)
            if rec then InsertOrMerge(out, rec) end
          end
          return out
        end
      end
    end
    selectedRun = "live"
  end

  if not IsInTrackedInstance() then
    return BuildWorldRecords()
  end

  local merged = {}
  local activeRunId = nil
  if Helper.LootRoll and type(Helper.LootRoll.History) == "function" then
    local hist = Helper.LootRoll.History()
    activeRunId = hist and hist.runId or nil
    if hist and type(hist.items) == "table" then
      for i = #hist.items, 1, -1 do
        local rec = NormalizeRecord(hist.items[i], "hist", i)
        if rec then InsertOrMerge(merged, rec) end
      end
    end
  end

  local Chat = Helper.LootRollChat
  if Chat and type(Chat.RecentRecords) == "function" then
    local recent = Chat.RecentRecords()
    if type(recent) == "table" then
      for i = #recent, 1, -1 do
        local raw = recent[i]
        if raw and raw.inDungeon ~= false and (raw.resolved or #(raw.rolls or {}) > 0)
            and (not activeRunId or not raw.runId or raw.runId == activeRunId) then
          local rec = NormalizeRecord(raw, "chat", i)
          if rec then InsertOrMerge(merged, rec) end
        end
      end
    end
  end

  return SortMergedRecords(merged)
end

local function MatchesFilter(rec, filter)
  if filter == "all" then return true end
  if filter == "won" then return rec.winnerIsMe == true end
  if filter == "need" then
    if rec.myChoice == "need" or rec.winnerChoice == "need" then return true end
    for i = 1, #rec.rolls do
      if rec.rolls[i].choice == "need" then return true end
    end
    return false
  end
  if filter == "greed" then
    if rec.myChoice == "greed" or rec.winnerChoice == "greed" then return true end
    for i = 1, #rec.rolls do
      if rec.rolls[i].choice == "greed" then return true end
    end
    return false
  end
  if filter == "pass" then
    if rec.allPassed or rec.myChoice == "pass" or rec.myChoice == "autopass" then return true end
    for i = 1, #rec.rolls do
      local ch = rec.rolls[i].choice
      if ch == "pass" or ch == "autopass" then return true end
    end
    return false
  end
  return true
end

local function MatchesSearch(rec, needle)
  if type(needle) ~= "string" or needle == "" then return true end
  if type(rec.name) == "string" and rec.name:lower():find(needle, 1, true) then return true end
  if type(rec.winner) == "string" and rec.winner:lower():find(needle, 1, true) then return true end
  if rec.winnerIsMe and ("you"):find(needle, 1, true) then return true end
  if type(rec.zone) == "string" and rec.zone:lower():find(needle, 1, true) then return true end
  if rec.itemID and tostring(rec.itemID):find(needle, 1, true) then return true end
  if rec.directLoot and ("looted"):find(needle, 1, true) then return true end
  if rec.allPassed and ("all passed"):find(needle, 1, true) then return true end
  if type(rec.link) == "string" then
    local plain = rec.link:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]+:", ""):gsub("|H[^|]+|h", ""):gsub("|h", ""):gsub("|r", "")
    if plain:lower():find(needle, 1, true) then return true end
  end
  for i = 1, #(rec.rolls or {}) do
    local r = rec.rolls[i]
    if r then
      if r.isMe and ("you"):find(needle, 1, true) then return true end
      if type(r.name) == "string" and r.name:lower():find(needle, 1, true) then return true end
    end
  end
  return false
end

local function ActiveRunTitle(totalCount)
  if selectedRun == "demo" then
    return ("Preview (%d)"):format(totalCount)
  end
  if selectedRun == "world" then
    return ("World Loot (%d)"):format(totalCount)
  end
  if selectedRun ~= "live" and Helper.LootRoll and type(Helper.LootRoll.Runs) == "function" then
    local runs = Helper.LootRoll.Runs()
    for i = 1, #runs do
      if runs[i] and runs[i].id == selectedRun then
        return ("%s (%d)"):format(runs[i].dungeon or "Run", totalCount)
      end
    end
  end
  if IsInTrackedInstance() then
    local hist = Helper.LootRoll and type(Helper.LootRoll.History) == "function" and Helper.LootRoll.History() or nil
    if hist and type(hist.dungeon) == "string" and hist.dungeon ~= "" then
      return ("%s · Live (%d)"):format(hist.dungeon, totalCount)
    end
    return ("Live Session (%d)"):format(totalCount)
  end
  return ("World Loot · Live (%d)"):format(totalCount)
end

-- Context Menus (Handle/Bar dock menu, Run switcher menu, Card Auto-rule menu) ----------------------------

local function OpenHandleMenu(owner)
  if not EnsureMenuUtil() then return end
  CloseActiveMenu()
  local curEdge = Drawer.GetEdge()
  local curWidth = ClampWidth(settings and settings.drawerWidth)
  activeMenu = MenuUtil.CreateContextMenu(owner or anchor or UIParent, function(_, root)
    if root.AddMenuReleasedCallback then
      root:AddMenuReleasedCallback(function(released)
        if released == activeMenu then
          activeMenu = nil
          if not tucked then AutoTuck.Arm(true) end
        end
      end)
    end
    if root.SetMinimumWidth then root:SetMinimumWidth(210) end
    root:CreateTitle("Loot Window")

    local edgeChoices = {
      { "left",   "Left edge (expand right)" },
      { "right",  "Right edge (expand left)" },
      { "top",    "Top edge (expand down)" },
      { "bottom", "Bottom edge (expand up)" },
    }
    for i = 1, #edgeChoices do
      local eKey, eLbl = edgeChoices[i][1], edgeChoices[i][2]
      root:CreateRadio(eLbl, function() return curEdge == eKey end, function()
        Drawer.SetEdge(eKey)
      end)
    end
    root:CreateButton("Flip side", function()
      Drawer.FlipEdge()
    end)

    root:CreateDivider()
    local curMode = GetOnLootMode()
    local modeChoices = {
      { "toast",  "On loot: Ghost toast" },
      { "expand", "On loot: Full window" },
      { "badge",  "On loot: Badge only" },
    }
    for i = 1, #modeChoices do
      local mKey, mLbl = modeChoices[i][1], modeChoices[i][2]
      root:CreateRadio(mLbl, function() return curMode == mKey end, function()
        Drawer.SetOnLootMode(mKey)
      end)
    end
    root:CreateButton("Preview ghost toast", function()
      Drawer.TestGhostToast()
    end)
    root:CreateCheckbox("Pin open", function()
      return settings and settings.drawerPinned == true
    end, function()
      Drawer.SetPinned(not (settings and settings.drawerPinned == true))
    end)

    root:CreateDivider()
    local widthChoices = {
      { 360, "Compact (360px · 1 col)" },
      { 420, "Standard (420px · 2 cols)" },
      { 540, "Wide (540px · 3 cols)" },
    }
    for i = 1, #widthChoices do
      local wVal, wLbl = widthChoices[i][1], widthChoices[i][2]
      root:CreateRadio(wLbl, function() return curWidth == wVal end, function()
        Drawer.SetWidth(wVal)
      end)
    end

    root:CreateDivider()
    if IsInTrackedInstance() and Helper.LootRoll and type(Helper.LootRoll.StartNewRun) == "function" then
      root:CreateButton("Start new run", function()
        Helper.LootRoll.StartNewRun()
        demoRecords = nil
        Drawer.SelectRun("live")
      end)
    end
    root:CreateButton("Browse full history...", function()
      if Helper.LootRoll and Helper.LootRoll.OpenHistoryManager then
        Helper.LootRoll.OpenHistoryManager()
      elseif Helper.Managers and Helper.Managers.OpenLootHistory then
        Helper.Managers.OpenLootHistory()
      end
    end)
    root:CreateButton("Unlock & move", function()
      if Helper.Unlock and Helper.Unlock.Start then
        Helper.Unlock.Start("lootRollDrawer")
      end
    end)
    root:CreateButton("Reset position", function()
      Drawer.ResetPosition()
    end)
    root:CreateButton("Hide window", function()
      if settings then
        if Helper.Store and Helper.Store.Edit then
          Helper.Store.Edit("lootRoll", "Hide loot window", function()
            settings.historyDrawer = false
          end)
        else
          settings.historyDrawer = false
        end
      end
      Drawer.Apply({ historyDrawer = true })
    end)
  end)
end

local function OpenRunMenu(owner)
  if not EnsureMenuUtil() then return end
  CloseActiveMenu()
  activeMenu = MenuUtil.CreateContextMenu(owner or runBtn or UIParent, function(_, root)
    if root.AddMenuReleasedCallback then
      root:AddMenuReleasedCallback(function(released)
        if released == activeMenu then
          activeMenu = nil
          if not tucked then AutoTuck.Arm(true) end
        end
      end)
    end
    if root.SetMinimumWidth then root:SetMinimumWidth(200) end
    root:CreateTitle("Select Run")
    root:CreateRadio("Live Session", function() return selectedRun == "live" end, function()
      demoRecords = nil
      Drawer.SelectRun("live")
    end)
    local worldCount = #BuildWorldRecords()
    root:CreateRadio(("World Loot (%d)"):format(worldCount), function() return selectedRun == "world" end, function()
      demoRecords = nil
      Drawer.SelectRun("world")
    end)
    if demoRecords then
      root:CreateRadio("Preview Samples", function() return selectedRun == "demo" end, function()
        Drawer.SelectRun("demo")
      end)
    end
    local runs = Helper.LootRoll and type(Helper.LootRoll.Runs) == "function" and Helper.LootRoll.Runs() or {}
    if #runs > 0 then
      local hasScroll = type(root.SetScrollMode) == "function"
      if #runs > 12 and hasScroll then
        pcall(root.SetScrollMode, root, 360)
      end
      local nameCounts = {}
      for i = 1, #runs do
        local r = runs[i]
        if r and r.dungeon then
          nameCounts[r.dungeon] = (nameCounts[r.dungeon] or 0) + 1
        end
      end
      root:CreateDivider()
      local limit = hasScroll and #runs or math.min(#runs, 20)
      for i = 1, limit do
        local run = runs[i]
        if run and run.id then
          local dName = run.dungeon or "Run"
          local runCount = (Helper.LootRoll and Helper.LootRoll.RunStats and select(1, Helper.LootRoll.RunStats(run)))
            or (type(run.items) == "table" and #run.items or tonumber(run.itemCount) or 0)
          local label = ("%s (%d)"):format(dName, runCount)
          if (nameCounts[dName] or 0) > 1 and type(run.startedAt) == "number" and type(date) == "function" then
            label = label .. " · " .. date("%b %d %H:%M", run.startedAt)
          end
          local rid = run.id
          root:CreateRadio(label, function() return selectedRun == rid end, function()
            Drawer.SelectRun(rid)
          end)
        end
      end
    end
    root:CreateDivider()
    if IsInTrackedInstance() and Helper.LootRoll and type(Helper.LootRoll.StartNewRun) == "function" then
      root:CreateButton("Start new run", function()
        Helper.LootRoll.StartNewRun()
        demoRecords = nil
        Drawer.SelectRun("live")
      end)
    end
    root:CreateButton("Browse full history...", function()
      if Helper.LootRoll and Helper.LootRoll.OpenHistoryManager then
        Helper.LootRoll.OpenHistoryManager()
      elseif Helper.Managers and Helper.Managers.OpenLootHistory then
        Helper.Managers.OpenLootHistory()
      end
    end)
    if demoRecords then
      root:CreateButton("Exit preview", function()
        Drawer.ClearDemoData()
      end)
    end
  end)
end

local function OpenCardMenu(owner, rec, fromToast)
  if not (rec and EnsureMenuUtil()) then return end
  CloseActiveMenu()
  activeMenuOwnerIsToast = (fromToast == true)
  local curRule = (rec.itemID and Helper.LootRoll and Helper.LootRoll.GetAutoRule)
    and Helper.LootRoll.GetAutoRule(rec.itemID) or nil
  activeMenu = MenuUtil.CreateContextMenu(owner or drawer or UIParent, function(_, root)
    if root.AddMenuReleasedCallback then
      root:AddMenuReleasedCallback(function(released)
        if released == activeMenu then
          activeMenu = nil
          activeMenuOwnerIsToast = false
          if not tucked then AutoTuck.Arm(true) end
        end
      end)
    end
    if root.SetMinimumWidth then root:SetMinimumWidth(190) end
    root:CreateTitle(rec.name or "Item")
    if rec.itemID and Helper.LootRoll and Helper.LootRoll.SetAutoRule then
      root:CreateRadio("Auto-Greed this item", function() return curRule == "greed" end, function()
        Helper.LootRoll.SetAutoRule(rec.itemID, "greed", rec.link or rec.name)
        Drawer.Refresh()
      end)
      root:CreateRadio("Auto-Pass this item", function() return curRule == "pass" end, function()
        Helper.LootRoll.SetAutoRule(rec.itemID, "pass", rec.link or rec.name)
        Drawer.Refresh()
      end)
      if curRule then
        root:CreateButton("Clear auto-rule", function()
          Helper.LootRoll.SetAutoRule(rec.itemID, nil)
          Drawer.Refresh()
        end)
      end
      root:CreateDivider()
    end
    if type(rec.link) == "string" and rec.link ~= "" then
      root:CreateButton("Link item in chat", function()
        InsertChatLink(rec.link)
      end)
    end
    if owner and owner.canExpand then
      local isExp = expandedKeys[rec.key] == true
      root:CreateButton(isExp and "Collapse rolls" or "Expand rolls", function()
        local willExpand = not isExp
        expandedKeys[rec.key] = willExpand and true or nil
        if ViewCache.dataDirty or ViewCache.filterDirty or IsSourceStale() then
          RebuildViewCache()
          RenderChrome()
        end
        if willExpand then
          EnsureKeyInView(rec.key)
        end
        RenderVisibleCards()
      end)
    end
  end)
end

-- Card pooling & Auto-Columnar breakdown rendering --------------------------------------------------------

local function EnsureDetailHeader(box, idx)
  box.headerPool = box.headerPool or {}
  local fs = box.headerPool[idx]
  if not fs then
    fs = MakeFont(box, "micro")
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    box.headerPool[idx] = fs
  end
  return fs
end

local function EnsureDetailCell(box, idx)
  box.cellPool = box.cellPool or {}
  local fs = box.cellPool[idx]
  if not fs then
    fs = MakeFont(box, "micro")
    fs:SetJustifyH("LEFT")
    if fs.SetWordWrap then fs:SetWordWrap(false) end
    box.cellPool[idx] = fs
  end
  return fs
end

local function LayoutDetailBreakdown(card, rec, innerDetailW, maxDetailH, buckets, colorByKey)
  local box = card.detailBox
  local Chat = Helper.LootRollChat
  if not (box and Chat and Chat.BuildGroupedRolls and Chat.AssignRollColors) then
    return 0
  end
  local C = Chat.Constants
  buckets = buckets or Chat.BuildGroupedRolls(rec)
  colorByKey = colorByKey or Chat.AssignRollColors(rec, buckets)
  local maxCols = ColumnsForWidth(ClampWidth(settings and settings.drawerWidth))
  local colGap = 8

  local hdrIdx, cellIdx = 0, 0
  local ry = 6
  local truncated = 0
  local bodyLimit = math.max(32, maxDetailH - 22)

  for i = 1, #C.EXPAND_GROUPS do
    local g = C.EXPAND_GROUPS[i]
    local list = buckets[g.key]
    if list and #list > 0 then
      if g.key == "pass" and #list > PASS_SUMMARY_THRESHOLD then
        if ry + DETAIL_HDR_H <= bodyLimit then
          hdrIdx = hdrIdx + 1
          local fs = EnsureDetailHeader(box, hdrIdx)
          fs:ClearAllPoints()
          fs:SetPoint("TOPLEFT", box, "TOPLEFT", 4, -ry)
          fs:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -ry)
          fs:SetHeight(15)
          fs:SetText(("%s%s|r %s(%d):|r %s%d players passed|r"):format(
            g.color, g.label, C.SEP_COLOR, #list, C.MUTED_COLOR, #list))
          fs:Show()
          ry = ry + DETAIL_HDR_H + 2
        else
          truncated = truncated + #list
        end
      else
        if ry + DETAIL_HDR_H + DETAIL_ROW_H > bodyLimit then
          truncated = truncated + #list
        else
          hdrIdx = hdrIdx + 1
          local hfs = EnsureDetailHeader(box, hdrIdx)
          hfs:ClearAllPoints()
          hfs:SetPoint("TOPLEFT", box, "TOPLEFT", 4, -ry)
          hfs:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -ry)
          hfs:SetHeight(15)
          hfs:SetText(("%s%s|r %s(%d):|r"):format(g.color, g.label, C.SEP_COLOR, #list))
          hfs:Show()
          ry = ry + DETAIL_HDR_H

          local cols = math.max(1, math.min(maxCols, #list))
          local colW = math.max(60, math.floor((innerDetailW - 8 - (cols - 1) * colGap) / cols))
          for rowStart = 1, #list, cols do
            if ry + DETAIL_ROW_H > bodyLimit then
              truncated = truncated + (#list - rowStart + 1)
              break
            end
            for c = 0, cols - 1 do
              local r = list[rowStart + c]
              if not r then break end
              cellIdx = cellIdx + 1
              local cfs = EnsureDetailCell(box, cellIdx)
              local who = r.isMe and "You" or (r.name or "?")
              local nameCol = Chat.ColorForRoll(colorByKey, r.name, r.isMe)
              local text
              if g.key ~= "pass" and type(r.roll) == "number" and r.roll > 0 then
                local isWin = (rec.winnerIsMe and r.isMe) or (rec.winner and Chat.SamePlayer(r.name, rec.winner))
                local nCol = isWin and C.WIN_NUM_COLOR or C.NUM_COLOR
                local badge = isWin and (" " .. C.WIN_ICON) or ((r.isMe and C.SELF_ICON) and (" " .. C.SELF_ICON) or "")
                text = ("%s%2d|r  %s%s|r%s"):format(nCol, r.roll, nameCol, who, badge)
              else
                local badge = (r.isMe and C.SELF_ICON) and (" " .. C.SELF_ICON) or ""
                text = ("%s%s|r%s"):format(nameCol, who, badge)
              end
              cfs:ClearAllPoints()
              cfs:SetPoint("TOPLEFT", box, "TOPLEFT", 4 + c * (colW + colGap), -ry)
              cfs:SetSize(colW, 15)
              cfs:SetText(text)
              cfs:Show()
            end
            ry = ry + DETAIL_ROW_H
          end
          ry = ry + 4
        end
      end
    end
  end

  if truncated > 0 and ry + 15 <= maxDetailH - 4 then
    hdrIdx = hdrIdx + 1
    local tfs = EnsureDetailHeader(box, hdrIdx)
    tfs:ClearAllPoints()
    tfs:SetPoint("TOPLEFT", box, "TOPLEFT", 4, -ry)
    tfs:SetPoint("TOPRIGHT", box, "TOPRIGHT", -4, -ry)
    tfs:SetHeight(15)
    tfs:SetText(("%s+ %d more rolls (hover for full tooltip)|r"):format(C.MUTED_COLOR, truncated))
    tfs:Show()
    ry = ry + 16
  end

  for i = hdrIdx + 1, #(box.headerPool or {}) do
    box.headerPool[i]:Hide()
  end
  for i = cellIdx + 1, #(box.cellPool or {}) do
    box.cellPool[i]:Hide()
  end

  box._visibleHeaders = hdrIdx
  box._visibleCells = cellIdx
  box._activeCols = maxCols
  return math.min(maxDetailH, math.max(22, ry + 4))
end

local function OtherNeeders(rec)
  local out, seen = {}, {}
  if type(rec) ~= "table" then return out end
  local rolls = rec.rolls
  if type(rolls) == "table" then
    for i = 1, #rolls do
      local r = rolls[i]
      if type(r) == "table" and r.choice == "need" and r.isMe ~= true and type(r.name) == "string" and r.name ~= "" then
        local low = r.name:lower()
        if not seen[low] then
          seen[low] = true
          out[#out + 1] = r.name
        end
      end
    end
  end
  if not rec.winnerIsMe and rec.winnerChoice == "need" and type(rec.winner) == "string" and rec.winner ~= "" then
    local low = rec.winner:lower()
    if not seen[low] then
      seen[low] = true
      out[#out + 1] = rec.winner
    end
  end
  return out
end

local function CountOtherNeeders(rec)
  if type(rec) ~= "table" then return 0 end
  local count = 0
  local rolls = rec.rolls
  if type(rolls) == "table" then
    for i = 1, #rolls do
      local r = rolls[i]
      if type(r) == "table" and r.choice == "need" and r.isMe ~= true and type(r.name) == "string" and r.name ~= "" then
        count = count + 1
      end
    end
  end
  if count == 0 and not rec.winnerIsMe and rec.winnerChoice == "need" and type(rec.winner) == "string" and rec.winner ~= "" then
    count = 1
  end
  return count
end

local function IsNeedAlertRec(rec)
  if type(rec) ~= "table" or rec.winnerIsMe == true then return false end
  if rec.winnerChoice == "need" or rec.needAlert == true then return true end
  return CountOtherNeeders(rec) > 0
end

local function FormatCardSubline(rec, buckets, colorByKey)
  local Chat = Helper.LootRollChat
  local hasZone = rec.isWorld and type(rec.zone) == "string" and rec.zone ~= ""
  local needers = OtherNeeders(rec)
  local isDirect = rec.directLoot == true or (rec.winnerChoice == "loot" and #(rec.rolls or {}) == 0)
  if not Chat then
    local base
    if isDirect then
      base = rec.winnerIsMe and "You received" or ((rec.winner or "Player") .. " (Looted)")
    else
      base = rec.allPassed and "All passed"
        or (rec.winnerIsMe and "You won")
        or (not rec.resolved and (#needers > 0 and ("Need: " .. needers[1]) or "Rolling..."))
        or (rec.winner or "Rolling...")
    end
    return hasZone and (base .. " · " .. rec.zone) or base
  end
  local C = Chat.Constants
  local zoneTail = hasZone and (" %s·|r %s%s|r"):format(C.SEP_COLOR, C.MUTED_COLOR, rec.zone) or ""
  buckets = buckets or Chat.BuildGroupedRolls(rec)
  colorByKey = colorByKey or Chat.AssignRollColors(rec, buckets)
  if isDirect then
    if rec.winnerIsMe then
      return "|cff5ee89cYou received|r" .. zoneTail
    end
    local winnerName = rec.winner or "Player"
    local wCol = Chat.ColorForRoll(colorByKey, winnerName, false)
    return ("%s%s|r %s(|r|cff7cc4ffLooted|r%s)|r%s"):format(wCol, winnerName, C.SEP_COLOR, C.SEP_COLOR, zoneTail)
  end
  local rollCount = Chat.CountParticipants(rec)
  if rec.allPassed and rollCount == 0 then
    return C.MUTED_COLOR .. "All passed|r" .. zoneTail
  elseif rec.winnerIsMe then
    return "|cff5ee89cYou won|r" .. Chat.FormatParen(rec.winnerChoice or rec.myChoice, rec.winnerRoll or rec.myRoll, true) .. zoneTail
  end
  local myPart = ""
  if rec.myChoice or (type(rec.myRoll) == "number" and rec.myRoll > 0) then
    local myCol = Chat.ColorForRoll(colorByKey, "You", true)
    local hasRoll = type(rec.myRoll) == "number" and rec.myRoll > 0
    if (rec.myChoice == "pass" or rec.myChoice == "autopass") and not hasRoll then
      myPart = (" %s·|r %sYou|r %sPass|r"):format(C.SEP_COLOR, myCol, C.MUTED_COLOR)
    elseif hasRoll and rec.myChoice and rec.myChoice == rec.winnerChoice then
      myPart = (" %s·|r %sYou|r %s%d|r"):format(C.SEP_COLOR, myCol, C.NUM_COLOR, rec.myRoll)
    else
      local tag = Chat.ChoiceTag(rec.myChoice)
      if tag and hasRoll then
        myPart = (" %s·|r %sYou|r %s %s%d|r"):format(C.SEP_COLOR, myCol, tag, C.NUM_COLOR, rec.myRoll)
      elseif tag then
        myPart = (" %s·|r %sYou|r %s"):format(C.SEP_COLOR, myCol, tag)
      elseif hasRoll then
        myPart = (" %s·|r %sYou|r %s%d|r"):format(C.SEP_COLOR, myCol, C.NUM_COLOR, rec.myRoll)
      end
    end
  end
  if not rec.resolved or type(rec.winner) ~= "string" or rec.winner == "" then
    if #needers > 0 then
      local nCol = Chat.ColorForRoll(colorByKey, needers[1], false)
      local whoTxt = (#needers == 1)
        and ("%s%s|r"):format(nCol, needers[1])
        or ("%s%s|r %s+%d|r"):format(nCol, needers[1], C.MUTED_COLOR, #needers - 1)
      return ("|cffff8844Need:|r %s%s%s"):format(whoTxt, myPart, zoneTail)
    end
    return ("|cff88a2bcRolling...|r%s%s"):format(myPart, zoneTail)
  end
  local winnerName = rec.winner
  local wCol = Chat.ColorForRoll(colorByKey, winnerName, false)
  local paren = Chat.FormatParen(rec.winnerChoice, rec.winnerRoll, true)
  return ("%s%s|r%s%s%s"):format(wCol, winnerName, paren, myPart, zoneTail)
end

local function GetDisplayData(rec)
  local key = rec.key
  local n = #rec.rolls
  local numN, rollSum, classN = CountNumericRolls(rec.rolls)
  local needN = CountOtherNeeders(rec)
  local cached = key and displayCache[key] or nil
  if cached and cached.n == n and cached.numN == numN and cached.rollSum == rollSum
      and cached.classN == classN and cached.winnerClass == rec.winnerClass
      and cached.needN == needN and cached.winner == rec.winner and cached.wRoll == rec.winnerRoll
      and cached.wChoice == rec.winnerChoice and cached.directLoot == rec.directLoot
      and cached.myChoice == rec.myChoice and cached.myRoll == rec.myRoll
      and cached.allPassed == rec.allPassed and cached.resolved == rec.resolved and cached.zone == rec.zone then
    return cached.buckets, cached.colorByKey, cached.subline
  end
  local Chat = Helper.LootRollChat
  local buckets, colorByKey
  if Chat and Chat.BuildGroupedRolls and Chat.AssignRollColors then
    buckets = Chat.BuildGroupedRolls(rec)
    colorByKey = Chat.AssignRollColors(rec, buckets)
  end
  local subline = FormatCardSubline(rec, buckets, colorByKey)
  if key then
    if displayCache[key] == nil then
      if ViewCache.displayCacheCount >= 300 then
        displayCache = {}
        ViewCache.displayCacheCount = 0
      end
      ViewCache.displayCacheCount = ViewCache.displayCacheCount + 1
    end
    displayCache[key] = {
      n = n,
      numN = numN,
      rollSum = rollSum,
      classN = classN,
      winnerClass = rec.winnerClass,
      needN = needN,
      winner = rec.winner,
      wRoll = rec.winnerRoll,
      wChoice = rec.winnerChoice,
      directLoot = rec.directLoot,
      myChoice = rec.myChoice,
      myRoll = rec.myRoll,
      allPassed = rec.allPassed,
      resolved = rec.resolved,
      zone = rec.zone,
      buckets = buckets,
      colorByKey = colorByKey,
      subline = subline,
    }
  end
  return buckets, colorByKey, subline
end

local function ShowItemTooltip(owner, rec, tipAnchor)
  if not (owner and rec and GameTooltip and type(GameTooltip.SetOwner) == "function") then return end
  pcall(GameTooltip.SetOwner, GameTooltip, owner, tipAnchor or "ANCHOR_RIGHT")
  if type(GameTooltip.ClearLines) == "function" then
    pcall(GameTooltip.ClearLines, GameTooltip)
  end
  local loaded = false
  local payload
  if type(rec.link) == "string" and rec.link ~= "" then
    payload = rec.link:match("|H(item:[^|]+)|h") or (rec.link:find("item:%d+", 1) and rec.link) or nil
  end
  if payload and type(GameTooltip.SetHyperlink) == "function" then
    local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, payload)
    if ok then
      local n = type(GameTooltip.NumLines) == "function" and (tonumber(Read(GameTooltip.NumLines, GameTooltip)) or 0) or 1
      loaded = n > 0
    end
  end
  if not loaded and type(rec.itemID) == "number" and rec.itemID > 0 and type(GameTooltip.SetItemByID) == "function" then
    local ok = pcall(GameTooltip.SetItemByID, GameTooltip, rec.itemID)
    if ok then
      local n = type(GameTooltip.NumLines) == "function" and (tonumber(Read(GameTooltip.NumLines, GameTooltip)) or 0) or 1
      loaded = n > 0
    end
  end
  if not loaded then
    local qr, qg, qb = 1, 1, 1
    if Helper.LootRollChat and Helper.LootRollChat.ItemQualityRGB then
      qr, qg, qb = Helper.LootRollChat.ItemQualityRGB(rec.link, rec.quality)
    end
    pcall(GameTooltip.SetText, GameTooltip, rec.name or "Item", qr, qg, qb)
  end
  if type(GameTooltip.Show) == "function" then
    pcall(GameTooltip.Show, GameTooltip)
  end
end

local function HideItemTooltip(owner)
  if not (owner and GameTooltip and type(GameTooltip.Hide) == "function") then return end
  if type(GameTooltip.IsOwned) ~= "function" or Read(GameTooltip.IsOwned, GameTooltip, owner) == true then
    pcall(GameTooltip.Hide, GameTooltip)
  end
end

local function EnsureCard(idx)
  local card = cardPool[idx]
  if card then return card end
  local W = Helper.Widgets
  card = CreateFrame("Button", nil, listArea)
  card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  card:EnableMouse(true)
  local bgCol = (W and W.colors.card) or { 0.094, 0.101, 0.118, 0.98 }
  local bdCol = (W and W.colors.border) or { 1, 1, 1, 0.10 }
  card.bg, card.border = ApplySurface(card, "md", bgCol, bdCol)

  card.iconBorder = CreateFrame("Button", nil, card)
  card.iconBorder:SetSize(32, 32)
  card.iconBorder:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -9)
  card.iconBorder:SetFrameLevel((card:GetFrameLevel() or 0) + 1)
  card.iconBorder:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  card.iconBorder:EnableMouse(true)
  card.iconBorder.bg = card.iconBorder:CreateTexture(nil, "BACKGROUND")
  card.iconBorder.bg:SetAllPoints()
  if card.iconBorder.bg.SetColorTexture then card.iconBorder.bg:SetColorTexture(0.22, 0.26, 0.32, 1) end

  card.iconTex = card.iconBorder:CreateTexture(nil, "ARTWORK")
  card.iconTex:SetSize(30, 30)
  card.iconTex:SetPoint("CENTER", card.iconBorder, "CENTER", 0, 0)
  if card.iconTex.SetTexCoord then card.iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

  card.iconBorder:SetScript("OnEnter", function(self)
    local W2 = Helper.Widgets
    SetTexColor(card.bg, (W2 and W2.colors.cardHover) or COL_CARD_HOVER_FALLBACK)
    ShowItemTooltip(self, card.rec, TooltipAnchorForEdge(Drawer.GetEdge()))
  end)
  card.iconBorder:SetScript("OnLeave", function(self)
    local W2 = Helper.Widgets
    SetTexColor(card.bg, (W2 and W2.colors.card) or COL_CARD_BG_FALLBACK)
    HideItemTooltip(self)
  end)
  card.iconBorder:SetScript("OnClick", function(_, button)
    local fn = card:GetScript("OnClick")
    if fn then fn(card, button) end
  end)

  card.chevTex = MakeGlyph(card, "icon_chevron.png", 10, { 0.40, 0.78, 1.0, 0.9 })
  card.chevTex:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -19)

  card.rulePill = CreateFrame("Frame", nil, card)
  card.rulePill:SetSize(66, 16)
  card.rulePill:SetPoint("TOPRIGHT", card, "TOPRIGHT", -24, -8)
  card.rulePill.bg, card.rulePill.border = ApplySurface(card.rulePill, "pill", { 0.22, 0.18, 0.06, 0.90 }, { 0.97, 0.82, 0.38, 0.55 })
  card.rulePill.text = MakeFont(card.rulePill, "micro")
  card.rulePill.text:SetPoint("CENTER", card.rulePill, "CENTER", 0, 0)
  card.rulePill.text:SetSize(62, 12)
  card.rulePill.text:SetJustifyH("CENTER")
  card.rulePill:Hide()

  card.nameFS = MakeFont(card, "body")
  card.nameFS:SetPoint("TOPLEFT", card, "TOPLEFT", 48, -8)
  card.nameFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", -24, -8)
  card.nameFS:SetHeight(16)
  card.nameFS:SetJustifyH("LEFT")
  if card.nameFS.SetWordWrap then card.nameFS:SetWordWrap(false) end

  card.subFS = MakeFont(card, "small")
  card.subFS:SetPoint("TOPLEFT", card, "TOPLEFT", 48, -27)
  card.subFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", -24, -27)
  card.subFS:SetHeight(15)
  card.subFS:SetJustifyH("LEFT")
  if card.subFS.SetWordWrap then card.subFS:SetWordWrap(false) end

  card.detailBox = CreateFrame("Frame", nil, card)
  card.detailBox:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -CARD_BASE_H)
  card.detailBox:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -CARD_BASE_H)
  card.detailBox:SetHeight(24)
  card.detailBox.divider = card.detailBox:CreateTexture(nil, "ARTWORK")
  card.detailBox.divider:SetPoint("TOPLEFT", card.detailBox, "TOPLEFT", 0, 0)
  card.detailBox.divider:SetPoint("TOPRIGHT", card.detailBox, "TOPRIGHT", 0, 0)
  card.detailBox.divider:SetHeight(1)
  if card.detailBox.divider.SetColorTexture then card.detailBox.divider:SetColorTexture(1, 1, 1, 0.08) end
  card.detailBox:Hide()

  card:SetScript("OnClick", function(self, button)
    ClearSearchFocus()
    local rec = self.rec
    if not rec then return end
    if button == "RightButton" then
      OpenCardMenu(self, rec)
      return
    end
    if type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and type(rec.link) == "string" and rec.link ~= "" then
      InsertChatLink(rec.link)
      return
    end
    if self.canExpand then
      local willExpand = (expandedKeys[rec.key] ~= true)
      expandedKeys[rec.key] = willExpand and true or nil
      if ViewCache.dataDirty or ViewCache.filterDirty or IsSourceStale() then
        RebuildViewCache()
        RenderChrome()
      end
      if willExpand then
        EnsureKeyInView(rec.key)
      end
      RenderVisibleCards()
    end
  end)

  card:SetScript("OnEnter", function(self)
    local W2 = Helper.Widgets
    SetTexColor(self.bg, (W2 and W2.colors.cardHover) or COL_CARD_HOVER_FALLBACK)
    if self.rec and Helper.LootRollChat and Helper.LootRollChat.PopulateHoverTooltip then
      Helper.LootRollChat.PopulateHoverTooltip(
        self.rec,
        self,
        TooltipAnchorForEdge(Drawer.GetEdge()),
        self.canExpand and CARD_HINTS or CARD_HINTS_COMPACT
      )
    end
  end)

  card:SetScript("OnLeave", function(self)
    local W2 = Helper.Widgets
    SetTexColor(self.bg, (W2 and W2.colors.card) or COL_CARD_BG_FALLBACK)
    if Helper.LootRollChat and Helper.LootRollChat.HideHoverTooltip then
      Helper.LootRollChat.HideHoverTooltip(self)
    end
  end)

  card:Hide()
  cardPool[idx] = card
  return card
end

-- Layout & Rendering --------------------------------------------------------------------------------------

local function ApplyHandleVisuals(totalCount, wonCount, needCount)
  if not anchor then return end
  local edge = Drawer.GetEdge()
  local hasUnread = tucked and unreadCount > 0
  local accentBorder = hasUnread and COL_BORDER_ACCENT or COL_BORDER_DIM

  if edge == "left" or edge == "right" then
    sideHandle:Show()
    edgeBar:Hide()
    if sideHandle._stripEdge ~= edge then
      sideHandle._stripEdge = edge
      sideHandle.edgeStrip:ClearAllPoints()
      if edge == "left" then
        sideHandle.edgeStrip:SetPoint("TOPLEFT", sideHandle, "TOPLEFT", 0, -6)
        sideHandle.edgeStrip:SetPoint("BOTTOMLEFT", sideHandle, "BOTTOMLEFT", 0, 6)
      else
        sideHandle.edgeStrip:SetPoint("TOPRIGHT", sideHandle, "TOPRIGHT", 0, -6)
        sideHandle.edgeStrip:SetPoint("BOTTOMRIGHT", sideHandle, "BOTTOMRIGHT", 0, 6)
      end
      sideHandle.edgeStrip:SetWidth(3)
    end
    SetTexColor(sideHandle.border, accentBorder)
    sideHandle.countFS:SetText(tostring(totalCount))
    if hasUnread then
      sideHandle.subFS:SetText("NEW")
      sideHandle.subFS:SetTextColor(0.37, 0.91, 0.61, 1)
    else
      sideHandle.subFS:SetText(totalCount == 1 and "drop" or "drops")
      sideHandle.subFS:SetTextColor(0.60, 0.64, 0.68, 1)
    end
    if sideHandle.chevTex.SetRotation then
      local pointRight = (edge == "left" and tucked) or (edge == "right" and not tucked)
      sideHandle.chevTex:SetRotation(pointRight and (math.pi / 2) or (-math.pi / 2))
    end
  else
    sideHandle:Hide()
    edgeBar:Show()
    if edgeBar._stripEdge ~= edge then
      edgeBar._stripEdge = edge
      edgeBar.edgeStrip:ClearAllPoints()
      if edge == "top" then
        edgeBar.edgeStrip:SetPoint("TOPLEFT", edgeBar, "TOPLEFT", 8, 0)
        edgeBar.edgeStrip:SetPoint("TOPRIGHT", edgeBar, "TOPRIGHT", -8, 0)
      else
        edgeBar.edgeStrip:SetPoint("BOTTOMLEFT", edgeBar, "BOTTOMLEFT", 8, 0)
        edgeBar.edgeStrip:SetPoint("BOTTOMRIGHT", edgeBar, "BOTTOMRIGHT", -8, 0)
      end
      edgeBar.edgeStrip:SetHeight(2)
    end
    SetTexColor(edgeBar.border, accentBorder)
    if hasUnread then
      edgeBar.summaryFS:SetText(("%d NEW · %d drops · %d won"):format(unreadCount, totalCount, wonCount))
      edgeBar.summaryFS:SetTextColor(0.37, 0.91, 0.61, 1)
    else
      edgeBar.summaryFS:SetText(("%d %s · %d won · %d Need"):format(
        totalCount, totalCount == 1 and "drop" or "drops", wonCount, needCount))
      edgeBar.summaryFS:SetTextColor(0.72, 0.76, 0.82, 1)
    end
    edgeBar.chevLbl:SetText(tucked and "Expand" or "Hide")
    if edgeBar.chevTex.SetRotation then
      local pointDown = (edge == "top" and tucked) or (edge == "bottom" and not tucked)
      edgeBar.chevTex:SetRotation(pointDown and 0 or math.pi)
    end
  end
end

local function ApplyEdgeGeometry()
  if not (anchor and drawer) then return end
  local edge = Drawer.GetEdge()
  local w = ClampWidth(settings and settings.drawerWidth)

  -- Fixed anchor footprint (NEVER changes between tucked and expanded -> ZERO jump!)
  if edge == "left" or edge == "right" then
    anchor:SetSize(HANDLE_W, HANDLE_H)
  else
    anchor:SetSize(w, BAR_H)
  end

  if edge == lastGeomEdge and w == lastGeomWidth then return end
  lastGeomEdge = edge
  lastGeomWidth = w

  Slide.Apply(Slide.active and Slide.progress or 1)
  if AnchorToastStack then AnchorToastStack(edge) end

  local innerW = w - 20
  local pillW = math.floor((innerW - 16) / 5)
  for i = 1, #filterButtons do
    local b = filterButtons[i]
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", filterBar, "TOPLEFT", (i - 1) * (pillW + 4), 0)
    b:SetSize(pillW, 22)
  end

  if tuckBtn and tuckBtn.chevTex and tuckBtn.chevTex.SetRotation then
    local rot
    if edge == "left" then rot = -math.pi / 2
    elseif edge == "right" then rot = math.pi / 2
    elseif edge == "top" then rot = math.pi
    else rot = 0 end
    tuckBtn.chevTex:SetRotation(rot)
  end
end

InvalidateData = function()
  ViewCache.dataDirty = true
  ViewCache.filterDirty = true
end

InvalidateFilter = function()
  ViewCache.filterDirty = true
end

local function SnapshotSource()
  local runKey = selectedRun
  local runId = nil
  local inInst = nil
  local srcHist, srcHistLen, srcHistLast = nil, 0, nil
  local srcRecent, srcRecentLen, srcRecentLast = nil, 0, nil
  if runKey == "demo" then
    srcHist = demoRecords
    if type(srcHist) == "table" then
      srcHistLen = #srcHist
      srcHistLast = srcHist[srcHistLen]
    end
  elseif runKey == "world" then
    if Helper.LootRoll and type(Helper.LootRoll.WorldHistory) == "function" then
      srcHist = Helper.LootRoll.WorldHistory()
      if type(srcHist) == "table" then
        srcHistLen = #srcHist
        srcHistLast = srcHist[srcHistLen]
      end
    end
    local Chat = Helper.LootRollChat
    if Chat and type(Chat.RecentRecords) == "function" then
      srcRecent = Chat.RecentRecords()
      if type(srcRecent) == "table" then
        srcRecentLen = #srcRecent
        srcRecentLast = srcRecent[srcRecentLen]
      end
    end
  elseif runKey == "live" then
    inInst = IsInTrackedInstance()
    if inInst then
      if Helper.LootRoll and type(Helper.LootRoll.History) == "function" then
        local hist = Helper.LootRoll.History()
        runId = hist and hist.runId or nil
        srcHist = hist and hist.items or nil
        if type(srcHist) == "table" then
          srcHistLen = #srcHist
          srcHistLast = srcHist[srcHistLen]
        end
      end
    else
      if Helper.LootRoll and type(Helper.LootRoll.WorldHistory) == "function" then
        srcHist = Helper.LootRoll.WorldHistory()
        if type(srcHist) == "table" then
          srcHistLen = #srcHist
          srcHistLast = srcHist[srcHistLen]
        end
      end
    end
    local Chat = Helper.LootRollChat
    if Chat and type(Chat.RecentRecords) == "function" then
      srcRecent = Chat.RecentRecords()
      if type(srcRecent) == "table" then
        srcRecentLen = #srcRecent
        srcRecentLast = srcRecent[srcRecentLen]
      end
    end
  elseif Helper.LootRoll and type(Helper.LootRoll.Runs) == "function" then
    local runs = Helper.LootRoll.Runs()
    for i = 1, #runs do
      local run = runs[i]
      if run and run.id == runKey then
        if type(run.items) == "table" then
          srcHist = run.items
          srcHistLen = #run.items
          srcHistLast = run.items[srcHistLen]
        else
          srcHist = run.packed
          srcHistLen = tonumber(run.itemCount) or 0
          srcHistLast = run.id
        end
        break
      end
    end
  end
  return runKey, runId, inInst, srcHist, srcHistLen, srcHistLast, srcRecent, srcRecentLen, srcRecentLast
end

IsSourceStale = function()
  if ViewCache.dataDirty then return true end
  local runKey, runId, inInst, srcHist, srcHistLen, srcHistLast, srcRecent, srcRecentLen, srcRecentLast = SnapshotSource()
  return runKey ~= ViewCache.srcRun
    or runId ~= ViewCache.srcRunId
    or inInst ~= ViewCache.srcInInst
    or srcHist ~= ViewCache.srcHist
    or srcHistLen ~= ViewCache.srcHistLen
    or srcHistLast ~= ViewCache.srcHistLast
    or srcRecent ~= ViewCache.srcRecent
    or srcRecentLen ~= ViewCache.srcRecentLen
    or srcRecentLast ~= ViewCache.srcRecentLast
end

RebuildViewCache = function()
  if ViewCache.dataDirty or IsSourceStale() then
    local nextRunKey, nextRunId = SnapshotSource()
    if nextRunKey == "live" and ViewCache.srcRunId ~= nil and nextRunId ~= nil and nextRunId ~= ViewCache.srcRunId then
      unreadCount = 0
      scrollOffset = 0
      expandedKeys = {}
    end
    local all = BuildRunRecords()
    ViewCache.buildCount = ViewCache.buildCount + 1
    ViewCache.all = all
    local totalAll, totalWon, totalNeed = #all, 0, 0
    for i = 1, totalAll do
      local rec = all[i]
      if MatchesFilter(rec, "won") then totalWon = totalWon + 1 end
      if MatchesFilter(rec, "need") then totalNeed = totalNeed + 1 end
    end
    ViewCache.totalAll = totalAll
    ViewCache.totalWon = totalWon
    ViewCache.totalNeed = totalNeed
    ViewCache.srcRun, ViewCache.srcRunId, ViewCache.srcInInst, ViewCache.srcHist, ViewCache.srcHistLen, ViewCache.srcHistLast,
      ViewCache.srcRecent, ViewCache.srcRecentLen, ViewCache.srcRecentLast = SnapshotSource()
    ViewCache.dataDirty = false
    ViewCache.filterDirty = true
  end

  if ViewCache.filterDirty then
    local all = ViewCache.all
    local totalAll = ViewCache.totalAll
    local needle = type(searchQuery) == "string" and searchQuery:gsub("^%s+", ""):gsub("%s+$", ""):lower() or ""
    ViewCache.needle = needle
    local counts = scratchCounts
    counts.all, counts.won, counts.need, counts.greed, counts.pass = 0, 0, 0, 0, 0
    local filtered = scratchFiltered
    local fCount = 0
    for i = 1, totalAll do
      local rec = all[i]
      if MatchesSearch(rec, needle) then
        counts.all = counts.all + 1
        if MatchesFilter(rec, "won") then counts.won = counts.won + 1 end
        if MatchesFilter(rec, "need") then counts.need = counts.need + 1 end
        if MatchesFilter(rec, "greed") then counts.greed = counts.greed + 1 end
        if MatchesFilter(rec, "pass") then counts.pass = counts.pass + 1 end
        if MatchesFilter(rec, activeFilter) then
          fCount = fCount + 1
          filtered[fCount] = rec
        end
      end
    end
    for i = fCount + 1, #filtered do filtered[i] = nil end
    ViewCache.fCount = fCount
    ViewCache.filterDirty = false
  end
end

RenderChrome = function()
  ApplyEdgeGeometry()
  ApplyHandleVisuals(ViewCache.totalAll, ViewCache.totalWon, ViewCache.totalNeed)
  if tucked then return end

  runBtn.label:SetText(ActiveRunTitle(ViewCache.totalAll))
  local isPinned = settings and settings.drawerPinned == true
  pinBtn.label:SetText(isPinned and "Pinned" or "Pin")
  SetTexColor(pinBtn.border, isPinned and COL_BORDER_PIN_ON or COL_BORDER_PIN_OFF)
  pinBtn.label:SetTextColor(isPinned and 0.37 or 0.72, isPinned and 0.91 or 0.76, isPinned and 0.61 or 0.82, 1)

  local counts = ViewCache.counts
  for i = 1, #FILTERS do
    local f = FILTERS[i]
    local b = filterButtons[i]
    local on = (activeFilter == f.key)
    b.label:SetText(("%s %d"):format(f.label, counts[f.key] or 0))
    SetTexColor(b.bg, on and COL_PILL_ON_BG or COL_PILL_OFF_BG)
    SetTexColor(b.border, on and f.borderCol or COL_BORDER_SUBTLE)
    b.label:SetTextColor(on and f.rgb[1] or 0.66, on and f.rgb[2] or 0.70, on and f.rgb[3] or 0.76, 1)
  end
end

local function EstimateExpandedCardH(rec, maxListH)
  if not rec then return CARD_BASE_H end
  local Chat = Helper.LootRollChat
  local maxDetailH = math.max(60, maxListH - CARD_BASE_H - 4)
  if not (Chat and Chat.Constants and Chat.Constants.EXPAND_GROUPS) then
    return CARD_BASE_H + 64
  end
  local buckets = GetDisplayData(rec)
  if type(buckets) ~= "table" then
    return CARD_BASE_H + 64
  end
  local maxCols = ColumnsForWidth(ClampWidth(settings and settings.drawerWidth))
  local ry = 6
  local bodyLimit = math.max(32, maxDetailH - 22)
  local truncated = 0
  local groups = Chat.Constants.EXPAND_GROUPS
  for i = 1, #groups do
    local g = groups[i]
    local list = buckets[g.key]
    if list and #list > 0 then
      if g.key == "pass" and #list > PASS_SUMMARY_THRESHOLD then
        if ry + DETAIL_HDR_H <= bodyLimit then
          ry = ry + DETAIL_HDR_H + 2
        else
          truncated = truncated + #list
        end
      else
        if ry + DETAIL_HDR_H + DETAIL_ROW_H > bodyLimit then
          truncated = truncated + #list
        else
          ry = ry + DETAIL_HDR_H
          local cols = math.max(1, math.min(maxCols, #list))
          local rows = math.ceil(#list / cols)
          local fitRows = math.floor((bodyLimit - ry) / DETAIL_ROW_H)
          if fitRows < rows then
            truncated = truncated + (#list - fitRows * cols)
            ry = ry + math.max(0, fitRows) * DETAIL_ROW_H
          else
            ry = ry + rows * DETAIL_ROW_H
          end
          ry = ry + 4
        end
      end
    end
  end
  if truncated > 0 and ry + 15 <= maxDetailH - 4 then
    ry = ry + 16
  end
  local detailH = math.min(maxDetailH, math.max(22, ry + 4))
  return CARD_BASE_H + detailH
end

local function ComputeMaxScroll(filtered, fCount, maxListH)
  if fCount <= 1 then return 0 end
  if next(expandedKeys) == nil then
    local pageSize = math.min(MAX_POOL_CARDS, math.max(1, math.floor((maxListH + CARD_GAP) / (CARD_BASE_H + CARD_GAP))))
    return math.max(0, fCount - pageSize)
  end
  local usedH = 0
  local fit = 0
  for i = fCount, 1, -1 do
    local rec = filtered[i]
    local h = (rec and expandedKeys[rec.key] == true) and EstimateExpandedCardH(rec, maxListH) or CARD_BASE_H
    local nextH = (fit == 0) and h or (usedH + CARD_GAP + h)
    if fit > 0 and (fit >= MAX_POOL_CARDS or nextH > maxListH) then
      break
    end
    usedH = nextH
    fit = fit + 1
  end
  return math.max(0, fCount - math.max(1, fit))
end

EnsureKeyInView = function(key)
  if not key then return end
  local filtered = ViewCache.filtered
  local fCount = ViewCache.fCount
  local targetIdx
  for i = 1, fCount do
    if filtered[i] and filtered[i].key == key then
      targetIdx = i
      break
    end
  end
  if not targetIdx then return end
  if targetIdx <= scrollOffset then
    scrollOffset = targetIdx - 1
    return
  end
  local maxListH = MAX_DRAWER_H - CHROME_H
  while scrollOffset + 1 < targetIdx do
    local usedH = 0
    local slots = 0
    for i = scrollOffset + 1, targetIdx do
      local rec = filtered[i]
      local h = (rec and expandedKeys[rec.key] == true) and EstimateExpandedCardH(rec, maxListH) or CARD_BASE_H
      usedH = (slots == 0) and h or (usedH + CARD_GAP + h)
      slots = slots + 1
    end
    if slots <= MAX_POOL_CARDS and usedH <= maxListH then
      break
    end
    scrollOffset = scrollOffset + 1
  end
end

RenderVisibleCards = function()
  if not (anchor and drawer) then return end
  if tucked then
    if not (Slide.active and Slide.dir < 0) then
      drawer:Hide()
    end
    return
  end

  local w = ClampWidth(settings and settings.drawerWidth)
  local innerW = w - 20
  local filtered = ViewCache.filtered
  local fCount = ViewCache.fCount
  local totalAll = ViewCache.totalAll
  local needle = ViewCache.needle

  local maxListH = MAX_DRAWER_H - CHROME_H
  local maxScroll = ComputeMaxScroll(filtered, fCount, maxListH)
  if scrollOffset > maxScroll then scrollOffset = maxScroll end
  if scrollOffset < 0 then scrollOffset = 0 end
  local yOff = 0
  local rendered = 0
  local Chat = Helper.LootRollChat
  local tipActive = GameTooltip ~= nil and type(GameTooltip.IsShown) == "function"
    and type(GameTooltip.IsOwned) == "function" and Read(GameTooltip.IsShown, GameTooltip) == true

  if fCount == 0 then
    for i = 1, #cardPool do
      local c = cardPool[i]
      if c:IsShown() then
        if tipActive then
          if Read(GameTooltip.IsOwned, GameTooltip, c) == true and Chat and Chat.HideHoverTooltip then
            Chat.HideHoverTooltip(c)
          elseif c.iconBorder and Read(GameTooltip.IsOwned, GameTooltip, c.iconBorder) == true then
            HideItemTooltip(c.iconBorder)
          end
        end
        c:Hide()
      end
      c.rec = nil
    end
    if needle ~= "" then
      local shownQ = #searchQuery > 28 and (searchQuery:sub(1, 27) .. "...") or searchQuery
      emptyFS:SetText(('No drops match "%s".'):format(shownQ))
      statusFS:SetText("Esc or X to clear search")
    elseif totalAll == 0 then
      emptyFS:SetText("No loot drops recorded yet. Use " .. APP_SHORT_CMD .. " rolls window test to preview.")
      statusFS:SetText("Right-click any drop for Auto-rule")
    else
      emptyFS:SetText("No drops match this filter.")
      statusFS:SetText("Right-click any drop for Auto-rule")
    end
    ViewCache.lastStatusFirst = nil
    emptyFS:Show()
    if drawer._w ~= w or drawer._h ~= MIN_DRAWER_H then
      drawer._w, drawer._h = w, MIN_DRAWER_H
      drawer:SetSize(w, MIN_DRAWER_H)
    end
    if not Slide.active then
      if drawer.EnableMouse then drawer:EnableMouse(true) end
      if drawer.SetAlpha then drawer:SetAlpha(1) end
    end
    if not drawer:IsShown() then drawer:Show() end
    return
  end

  if emptyFS:IsShown() then emptyFS:Hide() end
  for slot = 1, MAX_POOL_CARDS do
    local rec = filtered[scrollOffset + slot]
    if not rec then break end
    local card = EnsureCard(slot)
    local prevRec = card.rec
    card.rec = rec
    local rollCount = Chat and Chat.CountParticipants and Chat.CountParticipants(rec) or #rec.rolls
    local canExpand
    if rec.directLoot and #rec.rolls == 0 then
      canExpand = false
    elseif Chat and Chat.HasExpandableDetails then
      canExpand = Chat.HasExpandableDetails(rec, rollCount)
    else
      canExpand = (not rec.allPassed) and (#rec.rolls > 1)
    end
    card.canExpand = canExpand
    local isExp = canExpand and (expandedKeys[rec.key] == true)

    local buckets, colorByKey, subline = GetDisplayData(rec)

    local detailH = 0
    if isExp then
      local remainForDetail = math.max(60, maxListH - yOff - CARD_BASE_H - 4)
      if slot > 1 and (yOff + CARD_BASE_H + 60) > maxListH then
        break
      end
      detailH = LayoutDetailBreakdown(card, rec, innerW - 16, remainForDetail, buckets, colorByKey)
      card.detailBox:SetHeight(detailH)
      card.detailBox:Show()
    else
      if card.detailBox:IsShown() then card.detailBox:Hide() end
    end

    local cardH = CARD_BASE_H + detailH
    if slot > 1 and (yOff + cardH) > maxListH then
      if card.detailBox:IsShown() then card.detailBox:Hide() end
      break
    end

    if card._yOff ~= yOff then
      card._yOff = yOff
      card:ClearAllPoints()
      card:SetPoint("TOPLEFT", listArea, "TOPLEFT", 0, -yOff)
      card:SetPoint("TOPRIGHT", listArea, "TOPRIGHT", 0, -yOff)
    end
    if card._h ~= cardH then
      card._h = cardH
      card:SetHeight(cardH)
    end

    local qr, qg, qb = rec._qr, rec._qg, rec._qb
    if not qr then
      qr, qg, qb = 1, 1, 1
      if Chat and Chat.ItemQualityRGB then
        qr, qg, qb = Chat.ItemQualityRGB(rec.link, rec.quality)
      end
      rec._qr, rec._qg, rec._qb = qr, qg, qb
    end
    if card._qr ~= qr or card._qg ~= qg or card._qb ~= qb then
      card._qr, card._qg, card._qb = qr, qg, qb
      if card.iconBorder.bg.SetColorTexture then
        card.iconBorder.bg:SetColorTexture(qr, qg, qb, 0.85)
      end
      card.nameFS:SetTextColor(qr, qg, qb, 1)
    end
    local iconTex = ResolveIcon(rec)
    if card._iconTex ~= iconTex then
      card._iconTex = iconTex
      card.iconTex:SetTexture(iconTex)
    end

    local rule = (rec.itemID and Helper.LootRoll and Helper.LootRoll.GetAutoRule)
      and Helper.LootRoll.GetAutoRule(rec.itemID) or nil
    if card._rule ~= rule then
      card._rule = rule
      if rule == "greed" or rule == "pass" then
        card.rulePill:Show()
        if rule == "greed" then
          card.rulePill.text:SetText("Auto-Greed")
          card.rulePill.text:SetTextColor(0.97, 0.82, 0.38, 1)
          SetTexColor(card.rulePill.bg, COL_RULE_GREED_BG)
          SetTexColor(card.rulePill.border, COL_RULE_GREED_BD)
        else
          card.rulePill.text:SetText("Auto-Pass")
          card.rulePill.text:SetTextColor(0.95, 0.44, 0.46, 1)
          SetTexColor(card.rulePill.bg, COL_RULE_PASS_BG)
          SetTexColor(card.rulePill.border, COL_RULE_PASS_BD)
        end
      else
        card.rulePill:Hide()
      end
    end

    local rightPad = (rule == "greed" or rule == "pass") and 96 or 24
    if card._nameRightPad ~= rightPad then
      card._nameRightPad = rightPad
      card.nameFS:ClearAllPoints()
      card.nameFS:SetPoint("TOPLEFT", card, "TOPLEFT", 48, -8)
      card.nameFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", -rightPad, -8)
      card.nameFS:SetHeight(16)
    end
    local nameTxt = rec.name or "Item"
    if card._nameText ~= nameTxt then
      card._nameText = nameTxt
      card.nameFS:SetText(nameTxt)
    end

    if card._subText ~= subline then
      card._subText = subline
      card.subFS:SetText(subline)
    end

    local chevState = canExpand and (isExp and 2 or 1) or 0
    if card._chevState ~= chevState then
      card._chevState = chevState
      if canExpand then
        card.chevTex:Show()
        if card.chevTex.SetRotation then
          card.chevTex:SetRotation(isExp and 0 or (math.pi / 2))
        end
      else
        card.chevTex:Hide()
      end
    end

    local borderCol = rec.winnerIsMe and COL_BORDER_WIN
      or (isExp and COL_BORDER_EXP or COL_BORDER_SUBTLE)
    SetTexColor(card.border, borderCol)

    if not card:IsShown() then card:Show() end

    if tipActive and prevRec ~= rec then
      if Read(GameTooltip.IsOwned, GameTooltip, card) == true and Chat and Chat.PopulateHoverTooltip then
        Chat.PopulateHoverTooltip(rec, card, TooltipAnchorForEdge(Drawer.GetEdge()),
          canExpand and CARD_HINTS or CARD_HINTS_COMPACT)
      elseif card.iconBorder and Read(GameTooltip.IsOwned, GameTooltip, card.iconBorder) == true then
        ShowItemTooltip(card.iconBorder, rec, TooltipAnchorForEdge(Drawer.GetEdge()))
      end
    end

    rendered = rendered + 1
    yOff = yOff + cardH + CARD_GAP
  end

  for i = rendered + 1, #cardPool do
    local c = cardPool[i]
    if c:IsShown() then
      if tipActive then
        if Read(GameTooltip.IsOwned, GameTooltip, c) == true and Chat and Chat.HideHoverTooltip then
          Chat.HideHoverTooltip(c)
        elseif c.iconBorder and Read(GameTooltip.IsOwned, GameTooltip, c.iconBorder) == true then
          HideItemTooltip(c.iconBorder)
        end
      end
      c:Hide()
    end
    c.rec = nil
  end

  local contentH = math.max(60, yOff - (rendered > 0 and CARD_GAP or 0))
  local drawerH = math.max(MIN_DRAWER_H, math.min(MAX_DRAWER_H, contentH + CHROME_H))
  if drawer._w ~= w or drawer._h ~= drawerH then
    drawer._w, drawer._h = w, drawerH
    drawer:SetSize(w, drawerH)
  end

  local firstIdx = scrollOffset + 1
  local lastIdx = math.min(fCount, scrollOffset + rendered)
  if ViewCache.lastStatusFirst ~= firstIdx or ViewCache.lastStatusLast ~= lastIdx
      or ViewCache.lastStatusCount ~= fCount or ViewCache.lastStatusRendered ~= rendered
      or ViewCache.lastStatusNeedle ~= needle or ViewCache.lastStatusTotal ~= totalAll then
    ViewCache.lastStatusFirst = firstIdx
    ViewCache.lastStatusLast = lastIdx
    ViewCache.lastStatusCount = fCount
    ViewCache.lastStatusRendered = rendered
    ViewCache.lastStatusNeedle = needle
    ViewCache.lastStatusTotal = totalAll
    if needle ~= "" then
      if fCount > rendered then
        statusFS:SetText(("Showing %d-%d of %d matching search"):format(firstIdx, lastIdx, fCount))
      else
        statusFS:SetText(("Showing %d of %d matching search"):format(rendered, fCount))
      end
    elseif fCount > rendered then
      statusFS:SetText(("Showing %d-%d of %d · wheel to scroll"):format(firstIdx, lastIdx, fCount))
    else
      statusFS:SetText(("Showing %d of %d · right-click card for Auto-rule"):format(rendered, fCount))
    end
  end

  if not Slide.active then
    if drawer.EnableMouse then drawer:EnableMouse(true) end
    if drawer.SetAlpha then drawer:SetAlpha(1) end
  end
  if not drawer:IsShown() then drawer:Show() end
end

RenderAll = function()
  if not (anchor and drawer) then return end
  RebuildViewCache()
  RenderChrome()
  RenderVisibleCards()
end

-- Lazy UI Construction ------------------------------------------------------------------------------------

local function WireHandleScripts(btn)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:EnableMouse(true)

  btn:SetScript("OnDragStart", function()
    if not (Helper.Frames and Helper.Frames.CanChange and Helper.Frames.CanChange("lootRollDrawer")) then return end
    if type(IsAltKeyDown) == "function" and IsAltKeyDown() then
      dragMoved = true
      anchor.moving = true
      anchor:StartMoving()
    end
  end)

  btn:SetScript("OnDragStop", function()
    if anchor and anchor.moving then
      anchor.moving = nil
      anchor.suppressNextClick = true
      anchor:StopMovingOrSizing()
      local point, _, relPoint, x, y = anchor:GetPoint(1)
      if point and Helper.Frames and Helper.Frames.Save then
        Helper.Frames.Save("lootRollDrawer", point, relPoint, x, y)
      end
    end
  end)

  btn:SetScript("OnHide", function()
    if anchor and anchor.moving then
      anchor.moving = nil
      pcall(anchor.StopMovingOrSizing, anchor)
    end
  end)

  btn:SetScript("OnClick", function(self, button)
    ClearSearchFocus()
    if anchor and anchor.suppressNextClick then
      anchor.suppressNextClick = nil
      dragMoved = false
      return
    end
    if button == "RightButton" then
      OpenHandleMenu(self)
      return
    end
    if button == "LeftButton" then
      Drawer.Toggle()
    end
  end)

  btn:SetScript("OnEnter", function(self)
    SetTexColor(self.border, COL_BORDER_PIN_ON)
    if GameTooltip and type(GameTooltip.SetOwner) == "function" then
      pcall(GameTooltip.SetOwner, GameTooltip, self, TooltipAnchorForEdge(Drawer.GetEdge()))
      pcall(GameTooltip.SetText, GameTooltip, "Loot Window", 1, 1, 1)
      pcall(GameTooltip.AddLine, GameTooltip, "Left-click: expand or tuck window", 0.78, 0.84, 0.90)
      pcall(GameTooltip.AddLine, GameTooltip, "Right-click: flip side, dock edge & options", 0.40, 0.78, 1.0)
      pcall(GameTooltip.AddLine, GameTooltip, "Alt-drag: move handle", 0.60, 0.64, 0.68)
      pcall(GameTooltip.Show, GameTooltip)
    end
  end)

  btn:SetScript("OnLeave", function(self)
    local hasUnread = tucked and unreadCount > 0
    SetTexColor(self.border, hasUnread and COL_BORDER_ACCENT or COL_BORDER_DIM)
    if GameTooltip and type(GameTooltip.Hide) == "function" then
      if type(GameTooltip.IsOwned) ~= "function" or Read(GameTooltip.IsOwned, GameTooltip, self) == true then
        pcall(GameTooltip.Hide, GameTooltip)
      end
    end
    if not tucked and not AutoTuck.IsBlocked() then
      AutoTuck.Arm(true)
    end
  end)
end

EnsureUI = function()
  if anchor then return anchor end
  local W = Helper.Widgets
  local edge = Drawer.GetEdge()
  local w = ClampWidth(settings and settings.drawerWidth)
  local def = EDGE_DEFAULTS[edge]

  anchor = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootDrawer", UIParent)
  anchor:SetFrameStrata("MEDIUM")
  anchor:SetClampedToScreen(true)
  anchor:SetSize((edge == "left" or edge == "right") and HANDLE_W or w, (edge == "left" or edge == "right") and HANDLE_H or BAR_H)

  if Helper.MakeMovable then
    Helper.MakeMovable(anchor, "lootRollDrawer", true, def[1], def[2], def[3], def[4])
  else
    anchor:SetPoint(def[1], UIParent, def[2], def[3], def[4])
  end

  local winBg = (W and W.colors.window) or { 0.055, 0.059, 0.068, 0.98 }
  local hdrBg = (W and W.colors.header) or { 0.075, 0.080, 0.094, 0.98 }
  local borderCol = (W and W.colors.borderStrong) or { 1, 1, 1, 0.16 }

  -- Vertical side handle (for Left / Right edges)
  sideHandle = CreateFrame("Button", nil, anchor)
  sideHandle:SetAllPoints(anchor)
  if W and W.Shadow then W.Shadow(sideHandle, 10, 0.40) end
  sideHandle.bg, sideHandle.border = ApplySurface(sideHandle, "md", hdrBg, borderCol)

  sideHandle.edgeStrip = sideHandle:CreateTexture(nil, "ARTWORK")
  sideHandle.edgeStrip:SetPoint("TOPLEFT", sideHandle, "TOPLEFT", 0, -6)
  sideHandle.edgeStrip:SetPoint("BOTTOMLEFT", sideHandle, "BOTTOMLEFT", 0, 6)
  sideHandle.edgeStrip:SetWidth(3)
  if sideHandle.edgeStrip.SetColorTexture then sideHandle.edgeStrip:SetColorTexture(0.20, 0.84, 0.58, 0.90) end

  sideHandle.iconTex = sideHandle:CreateTexture(nil, "ARTWORK")
  sideHandle.iconTex:SetSize(20, 20)
  sideHandle.iconTex:SetPoint("TOP", sideHandle, "TOP", 0, -10)
  sideHandle.iconTex:SetTexture(DICE_ICON)
  if sideHandle.iconTex.SetTexCoord then sideHandle.iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

  sideHandle.countFS = MakeFont(sideHandle, "heading")
  sideHandle.countFS:SetSize(36, 16)
  sideHandle.countFS:SetPoint("TOP", sideHandle.iconTex, "BOTTOM", 0, -6)
  sideHandle.countFS:SetJustifyH("CENTER")
  sideHandle.countFS:SetText("0")

  sideHandle.subFS = MakeFont(sideHandle, "micro")
  sideHandle.subFS:SetSize(36, 12)
  sideHandle.subFS:SetPoint("TOP", sideHandle.countFS, "BOTTOM", 0, -2)
  sideHandle.subFS:SetJustifyH("CENTER")
  sideHandle.subFS:SetText("drops")

  sideHandle.chevTex = MakeGlyph(sideHandle, "icon_chevron.png", 12, { 0.40, 0.78, 1.0, 1 })
  sideHandle.chevTex:SetPoint("BOTTOM", sideHandle, "BOTTOM", 0, 12)
  WireHandleScripts(sideHandle)

  -- Horizontal header bar (for Top / Bottom edges)
  edgeBar = CreateFrame("Button", nil, anchor)
  edgeBar:SetAllPoints(anchor)
  if W and W.Shadow then W.Shadow(edgeBar, 10, 0.40) end
  edgeBar.bg, edgeBar.border = ApplySurface(edgeBar, "md", hdrBg, borderCol)

  edgeBar.edgeStrip = edgeBar:CreateTexture(nil, "ARTWORK")
  edgeBar.edgeStrip:SetPoint("TOPLEFT", edgeBar, "TOPLEFT", 8, 0)
  edgeBar.edgeStrip:SetPoint("TOPRIGHT", edgeBar, "TOPRIGHT", -8, 0)
  edgeBar.edgeStrip:SetHeight(2)
  if edgeBar.edgeStrip.SetColorTexture then edgeBar.edgeStrip:SetColorTexture(0.20, 0.84, 0.58, 0.90) end

  edgeBar.iconTex = edgeBar:CreateTexture(nil, "ARTWORK")
  edgeBar.iconTex:SetSize(18, 18)
  edgeBar.iconTex:SetPoint("LEFT", edgeBar, "LEFT", 10, 0)
  edgeBar.iconTex:SetTexture(DICE_ICON)
  if edgeBar.iconTex.SetTexCoord then edgeBar.iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

  edgeBar.titleFS = MakeFont(edgeBar, "body")
  edgeBar.titleFS:SetSize(84, 16)
  edgeBar.titleFS:SetPoint("LEFT", edgeBar.iconTex, "RIGHT", 8, 0)
  edgeBar.titleFS:SetJustifyH("LEFT")
  edgeBar.titleFS:SetText("Loot Window")

  edgeBar.chevTex = MakeGlyph(edgeBar, "icon_chevron.png", 12, { 0.40, 0.78, 1.0, 1 })
  edgeBar.chevTex:SetPoint("RIGHT", edgeBar, "RIGHT", -10, 0)

  edgeBar.chevLbl = MakeFont(edgeBar, "small")
  edgeBar.chevLbl:SetSize(48, 16)
  edgeBar.chevLbl:SetPoint("RIGHT", edgeBar.chevTex, "LEFT", -4, 0)
  edgeBar.chevLbl:SetJustifyH("RIGHT")
  edgeBar.chevLbl:SetText("Expand")

  edgeBar.summaryFS = MakeFont(edgeBar, "small")
  edgeBar.summaryFS:SetHeight(16)
  edgeBar.summaryFS:SetPoint("LEFT", edgeBar.titleFS, "RIGHT", 6, 0)
  edgeBar.summaryFS:SetPoint("RIGHT", edgeBar.chevLbl, "LEFT", -8, 0)
  edgeBar.summaryFS:SetJustifyH("LEFT")
  if edgeBar.summaryFS.SetWordWrap then edgeBar.summaryFS:SetWordWrap(false) end
  WireHandleScripts(edgeBar)

  -- Expandable drawer panel (anchored outward from fixed anchor; sits behind edge handle/bar while sliding)
  drawer = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootDrawerPanel", anchor)
  drawer:SetFrameStrata("MEDIUM")
  drawer:SetClampedToScreen(true)
  drawer:EnableMouse(true)
  local baseLvl = (anchor.GetFrameLevel and anchor:GetFrameLevel()) or 1
  if drawer.SetFrameLevel then drawer:SetFrameLevel(baseLvl + 2) end
  if sideHandle.SetFrameLevel then sideHandle:SetFrameLevel(baseLvl + 6) end
  if edgeBar.SetFrameLevel then edgeBar:SetFrameLevel(baseLvl + 6) end
  drawer:SetSize(w, MIN_DRAWER_H)
  if W and W.Shadow then W.Shadow(drawer, 14, 0.48) end
  drawer.bg, drawer.border = ApplySurface(drawer, "lg", winBg, borderCol)
  drawer:SetScript("OnHide", function()
    ClearSearchFocus()
    AutoTuck.Cancel()
    if Slide.active then Slide.Stop(false) end
  end)
  drawer:SetScript("OnEvent", function(_, event)
    if event == "GLOBAL_MOUSE_DOWN" then
      AutoTuck.OnGlobalMouseDown()
    end
  end)
  drawer:SetScript("OnEnter", function()
    AutoTuck.awaySince = nil
  end)
  drawer:SetScript("OnLeave", function()
    if not tucked and not AutoTuck.IsBlocked() then
      AutoTuck.Arm(true)
    end
  end)

  -- Header inside drawer
  hdr = CreateFrame("Frame", nil, drawer)
  hdr:SetPoint("TOPLEFT", drawer, "TOPLEFT", 0, 0)
  hdr:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", 0, 0)
  hdr:SetHeight(34)
  hdr:EnableMouse(true)
  hdr:SetScript("OnMouseUp", function(self, button)
    if button == "RightButton" then OpenHandleMenu(self) end
  end)

  tuckBtn = CreateFrame("Button", nil, hdr)
  tuckBtn:SetSize(22, 22)
  tuckBtn:SetPoint("RIGHT", hdr, "RIGHT", -8, 0)
  tuckBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  tuckBtn.bg, tuckBtn.border = ApplySurface(tuckBtn, "pill", { 0.11, 0.13, 0.16, 0.95 }, { 1, 1, 1, 0.14 })
  tuckBtn.chevTex = MakeGlyph(tuckBtn, "icon_chevron.png", 10, { 0.40, 0.78, 1.0, 1 })
  tuckBtn.chevTex:SetPoint("CENTER", tuckBtn, "CENTER", 0, 0)
  tuckBtn:SetScript("OnClick", function(self, button)
    ClearSearchFocus()
    if button == "RightButton" then
      OpenHandleMenu(self)
    else
      Drawer.SetTucked(true)
    end
  end)

  pinBtn = CreateFrame("Button", nil, hdr)
  pinBtn:SetSize(44, 22)
  pinBtn:SetPoint("RIGHT", tuckBtn, "LEFT", -4, 0)
  pinBtn:RegisterForClicks("LeftButtonUp")
  pinBtn.bg, pinBtn.border = ApplySurface(pinBtn, "pill", { 0.11, 0.13, 0.16, 0.95 }, { 1, 1, 1, 0.14 })
  pinBtn.label = MakeFont(pinBtn, "micro")
  pinBtn.label:SetPoint("CENTER", pinBtn, "CENTER", 0, 0)
  pinBtn.label:SetSize(40, 14)
  pinBtn.label:SetJustifyH("CENTER")
  pinBtn.label:SetText("Pin")
  pinBtn:SetScript("OnClick", function()
    ClearSearchFocus()
    Drawer.SetPinned(not (settings and settings.drawerPinned == true))
  end)
  pinBtn:SetScript("OnEnter", function(self)
    if not (GameTooltip and type(GameTooltip.SetOwner) == "function") then return end
    local isPinned = settings and settings.drawerPinned == true
    pcall(GameTooltip.SetOwner, GameTooltip, self, TooltipAnchorForEdge(Drawer.GetEdge()))
    pcall(GameTooltip.SetText, GameTooltip, isPinned and "Pinned open" or "Pin open", 1, 1, 1)
    pcall(GameTooltip.AddLine, GameTooltip, isPinned
      and "Click to unpin so the Loot Window closes on click-away or 2.5s after your pointer leaves."
      or "Keep the Loot Window open. When unpinned, it closes on click-away or 2.5s after your pointer leaves.",
      0.78, 0.84, 0.90, true)
    pcall(GameTooltip.Show, GameTooltip)
  end)
  pinBtn:SetScript("OnLeave", function(self)
    if GameTooltip and type(GameTooltip.Hide) == "function" then
      if type(GameTooltip.IsOwned) ~= "function" or Read(GameTooltip.IsOwned, GameTooltip, self) == true then
        pcall(GameTooltip.Hide, GameTooltip)
      end
    end
  end)

  runBtn = CreateFrame("Button", nil, hdr)
  runBtn:SetHeight(24)
  runBtn:SetPoint("LEFT", hdr, "LEFT", 10, 0)
  runBtn:SetPoint("RIGHT", pinBtn, "LEFT", -6, 0)
  runBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  runBtn.bg, runBtn.border = ApplySurface(runBtn, "pill", { 0.08, 0.09, 0.12, 0.90 }, { 1, 1, 1, 0.10 })
  runBtn.chevTex = MakeGlyph(runBtn, "icon_chevron.png", 9, { 0.66, 0.72, 0.80, 1 })
  runBtn.chevTex:SetPoint("RIGHT", runBtn, "RIGHT", -6, 0)
  runBtn.label = MakeFont(runBtn, "small")
  runBtn.label:SetHeight(16)
  runBtn.label:SetPoint("LEFT", runBtn, "LEFT", 8, 0)
  runBtn.label:SetPoint("RIGHT", runBtn.chevTex, "LEFT", -4, 0)
  runBtn.label:SetJustifyH("LEFT")
  if runBtn.label.SetWordWrap then runBtn.label:SetWordWrap(false) end
  runBtn:SetScript("OnClick", function(self, button)
    ClearSearchFocus()
    if button == "RightButton" then
      OpenHandleMenu(self)
    else
      OpenRunMenu(self)
    end
  end)

  -- Filter pill bar (All, Won, Need, Greed, Pass)
  filterBar = CreateFrame("Frame", nil, drawer)
  filterBar:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -38)
  filterBar:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -10, -38)
  filterBar:SetHeight(24)

  filterButtons = {}
  for i = 1, #FILTERS do
    local f = FILTERS[i]
    local b = CreateFrame("Button", nil, filterBar)
    b.filterKey = f.key
    b:RegisterForClicks("LeftButtonUp")
    b.bg, b.border = ApplySurface(b, "pill", { 0.08, 0.09, 0.11, 0.80 }, { 1, 1, 1, 0.10 })
    b.label = MakeFont(b, "micro")
    b.label:SetAllPoints(b)
    b.label:SetJustifyH("CENTER")
    b.label:SetText(f.label)
    b:SetScript("OnClick", function()
      ClearSearchFocus()
      Drawer.SetFilter(f.key)
    end)
    filterButtons[i] = b
  end

  -- Live search bar (strictly SetAutoFocus(false), zero idle OnUpdate)
  searchBar = CreateFrame("Frame", nil, drawer)
  searchBar:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -66)
  searchBar:SetPoint("TOPRIGHT", drawer, "TOPRIGHT", -10, -66)
  searchBar:SetHeight(24)
  local inputBg = (W and W.colors.input) or { 0.045, 0.049, 0.058, 0.96 }
  searchBar.bg, searchBar.border = ApplySurface(searchBar, "md", inputBg, COL_BORDER_SUBTLE)
  searchBar.icon = MakeGlyph(searchBar, "icon_search.png", 12, { 0.58, 0.62, 0.68, 0.90 })
  searchBar.icon:SetPoint("LEFT", searchBar, "LEFT", 8, 0)

  searchClear = CreateFrame("Button", nil, searchBar)
  searchClear:SetSize(18, 18)
  searchClear:SetPoint("RIGHT", searchBar, "RIGHT", -4, 0)
  searchClear:RegisterForClicks("LeftButtonUp")
  searchClear:EnableMouse(true)
  searchClear.glyph = MakeGlyph(searchClear, "icon_close.png", 10, { 0.62, 0.68, 0.76, 0.95 })
  searchClear.glyph:SetPoint("CENTER", searchClear, "CENTER", 0, 0)
  searchClear:Hide()
  searchClear:SetScript("OnClick", function()
    Drawer.SetSearch("")
    ClearSearchFocus()
  end)

  searchEdit = CreateFrame("EditBox", APP_FRAME_PREFIX .. "LootWindowSearch", searchBar)
  if searchEdit.SetAutoFocus then searchEdit:SetAutoFocus(false) end
  if searchEdit.SetFontObject then searchEdit:SetFontObject("GameFontHighlightSmall") end
  if searchEdit.GetFont and searchEdit.SetFont then
    local face, _, flags = searchEdit:GetFont()
    if face then pcall(searchEdit.SetFont, searchEdit, face, 11, flags or "") end
  end
  if searchEdit.SetTextColor then searchEdit:SetTextColor(0.92, 0.94, 0.97, 1) end
  searchEdit:SetPoint("TOPLEFT", searchBar, "TOPLEFT", 26, 0)
  searchEdit:SetPoint("BOTTOMRIGHT", searchBar, "BOTTOMRIGHT", -24, 0)

  searchEdit.placeholder = MakeFont(searchBar, "micro")
  searchEdit.placeholder:SetHeight(14)
  searchEdit.placeholder:SetPoint("LEFT", searchBar, "LEFT", 26, 0)
  searchEdit.placeholder:SetPoint("RIGHT", searchBar, "RIGHT", -24, 0)
  searchEdit.placeholder:SetJustifyH("LEFT")
  searchEdit.placeholder:SetTextColor(0.50, 0.54, 0.60, 1)
  if searchEdit.placeholder.SetWordWrap then searchEdit.placeholder:SetWordWrap(false) end
  searchEdit.placeholder:SetText("Search item, player, zone...")

  searchEdit:SetScript("OnEditFocusGained", function()
    SetTexColor(searchBar.border, COL_BORDER_PIN_ON)
    AutoTuck.awaySince = nil
  end)
  searchEdit:SetScript("OnEditFocusLost", function()
    SetTexColor(searchBar.border, COL_BORDER_SUBTLE)
    if not tucked then AutoTuck.Arm(true) end
  end)
  searchEdit:SetScript("OnTextChanged", function(self)
    if syncingSearch then return end
    local text = Plain(self:GetText())
    searchQuery = type(text) == "string" and text or ""
    local empty = (searchQuery == "")
    if searchEdit.placeholder then searchEdit.placeholder:SetShown(empty) end
    if searchClear then searchClear:SetShown(not empty) end
    scrollOffset = 0
    InvalidateFilter()
    RenderAll()
  end)
  searchEdit:SetScript("OnEscapePressed", function(self)
    if searchQuery ~= "" then
      Drawer.SetSearch("")
    end
    if self.ClearFocus then self:ClearFocus() end
  end)
  searchEdit:SetScript("OnEnterPressed", function(self)
    if self.ClearFocus then self:ClearFocus() end
  end)

  -- Scrollable cards area
  listArea = CreateFrame("Frame", nil, drawer)
  listArea:SetPoint("TOPLEFT", drawer, "TOPLEFT", 10, -96)
  listArea:SetPoint("BOTTOMRIGHT", drawer, "BOTTOMRIGHT", -10, 26)
  listArea:EnableMouseWheel(true)
  listArea:SetScript("OnMouseWheel", function(_, delta)
    local d = tonumber(delta)
    if not d or d ~= d or d == 0 then return end
    if ViewCache.dataDirty or ViewCache.filterDirty or IsSourceStale() then
      RebuildViewCache()
      RenderChrome()
    end
    local maxScroll = ComputeMaxScroll(ViewCache.filtered, ViewCache.fCount, MAX_DRAWER_H - CHROME_H)
    local nextOff = math.max(0, math.min(maxScroll, scrollOffset - (d > 0 and 1 or -1)))
    if nextOff == scrollOffset then return end
    scrollOffset = nextOff
    RenderVisibleCards()
  end)

  emptyFS = MakeFont(listArea, "small")
  emptyFS:SetPoint("CENTER", listArea, "CENTER", 0, 0)
  emptyFS:SetSize(280, 28)
  emptyFS:SetJustifyH("CENTER")
  emptyFS:SetTextColor(0.58, 0.62, 0.68, 1)
  emptyFS:Hide()

  -- Footer bar
  footer = CreateFrame("Frame", nil, drawer)
  footer:SetPoint("BOTTOMLEFT", drawer, "BOTTOMLEFT", 10, 4)
  footer:SetPoint("BOTTOMRIGHT", drawer, "BOTTOMRIGHT", -10, 4)
  footer:SetHeight(18)

  hintFS = MakeFont(footer, "micro")
  hintFS:SetSize(90, 14)
  hintFS:SetPoint("RIGHT", footer, "RIGHT", 0, 0)
  hintFS:SetJustifyH("RIGHT")
  hintFS:SetTextColor(0.50, 0.56, 0.64, 1)
  hintFS:SetText("Right-click tab")

  statusFS = MakeFont(footer, "micro")
  statusFS:SetHeight(14)
  statusFS:SetPoint("LEFT", footer, "LEFT", 0, 0)
  statusFS:SetPoint("RIGHT", hintFS, "LEFT", -6, 0)
  statusFS:SetJustifyH("LEFT")
  statusFS:SetTextColor(0.58, 0.62, 0.68, 1)
  if statusFS.SetWordWrap then statusFS:SetWordWrap(false) end

  drawer:Hide()
  anchor:Hide()
  return anchor
end

-- Ghost Peek Toast notifications (translucent, hover-to-pause, auto-fade, zero idle OnUpdate) ------------

AnchorToastStack = function(edge)
  if not (toastStack and anchor) then return end
  toastStack:ClearAllPoints()
  if edge == "left" then
    toastStack:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
  elseif edge == "right" then
    toastStack:SetPoint("RIGHT", anchor, "LEFT", -6, 0)
  elseif edge == "top" then
    toastStack:SetPoint("TOP", anchor, "BOTTOM", 0, -6)
  else
    toastStack:SetPoint("BOTTOM", anchor, "TOP", 0, 6)
  end
end

local function EnsureToastUI()
  if toastStack then return toastStack end
  EnsureUI()
  toastStack = CreateFrame("Frame", APP_FRAME_PREFIX .. "LootRollToastStack", anchor)
  toastStack:SetFrameStrata("MEDIUM")
  toastStack:SetFrameLevel(anchor:GetFrameLevel() + 1)
  toastStack:EnableMouse(false)
  toastStack:SetSize(TOAST_W, TOAST_H)
  AnchorToastStack(Drawer.GetEdge())
  toastStack:Hide()
  return toastStack
end

local function AccentColorForRec(rec)
  if rec.winnerIsMe then return COL_TOAST_WIN_ACCENT end
  if rec.allPassed then return COL_TOAST_PASS_ACCENT end
  if rec.winnerChoice == "greed" then return COL_TOAST_GREED_ACCENT end
  return COL_TOAST_NEED_ACCENT
end

local function EnsureToastCard(idx)
  local card = toastPool[idx]
  if card then return card end
  EnsureToastUI()
  card = CreateFrame("Button", nil, toastStack)
  card:SetSize(TOAST_W, TOAST_H)
  card:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
  card:EnableMouse(true)
  card.bg, card.border = ApplySurface(card, "md", COL_TOAST_BG, COL_TOAST_BORDER)

  card.accentBar = card:CreateTexture(nil, "ARTWORK")
  card.accentBar:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -5)
  card.accentBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 1, 5)
  card.accentBar:SetWidth(3)
  if card.accentBar.SetColorTexture then
    card.accentBar:SetColorTexture(0.22, 0.88, 0.62, 0.95)
  end

  card.iconBorder = CreateFrame("Button", nil, card)
  card.iconBorder:SetSize(30, 30)
  card.iconBorder:SetPoint("LEFT", card, "LEFT", 9, 0)
  card.iconBorder:SetFrameLevel((card:GetFrameLevel() or 0) + 1)
  card.iconBorder:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
  card.iconBorder:EnableMouse(true)
  card.iconBorder.bg = card.iconBorder:CreateTexture(nil, "BACKGROUND")
  card.iconBorder.bg:SetAllPoints()
  if card.iconBorder.bg.SetColorTexture then card.iconBorder.bg:SetColorTexture(0.24, 0.66, 1.0, 0.85) end

  card.iconTex = card.iconBorder:CreateTexture(nil, "ARTWORK")
  card.iconTex:SetSize(26, 26)
  card.iconTex:SetPoint("CENTER", card.iconBorder, "CENTER", 0, 0)
  if card.iconTex.SetTexCoord then card.iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end

  card.iconBorder:SetScript("OnEnter", function(self)
    if not self._hovered then
      self._hovered = true
      toastHoverCount = toastHoverCount + 1
    end
    card:SetAlpha(TOAST_HOVER_ALPHA)
    local entry = card._toastEntry
    local hold = (entry and entry.holdSec) or TOAST_HOLD_SEC
    if entry and entry.elapsed > hold then
      entry.elapsed = hold
    end
    ShowItemTooltip(self, card.rec, TooltipAnchorForEdge(Drawer.GetEdge()))
  end)
  card.iconBorder:SetScript("OnLeave", function(self)
    if self._hovered then
      self._hovered = nil
      toastHoverCount = math.max(0, toastHoverCount - 1)
    end
    if not card._hovered then
      card:SetAlpha(TOAST_REST_ALPHA)
    end
    HideItemTooltip(self)
  end)
  card.iconBorder:SetScript("OnHide", function(self)
    if self._hovered then
      self._hovered = nil
      toastHoverCount = math.max(0, toastHoverCount - 1)
    end
  end)
  card.iconBorder:SetScript("OnClick", function(_, button)
    local fn = card:GetScript("OnClick")
    if fn then fn(card, button) end
  end)

  card.nameFS = MakeFont(card, "small")
  card.nameFS:SetPoint("TOPLEFT", card, "TOPLEFT", 46, -7)
  card.nameFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -7)
  card.nameFS:SetHeight(15)
  card.nameFS:SetJustifyH("LEFT")
  if card.nameFS.SetWordWrap then card.nameFS:SetWordWrap(false) end

  card.needPill = CreateFrame("Frame", nil, card)
  card.needPill:SetSize(54, 15)
  card.needPill:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -7)
  card.needPill.bg, card.needPill.border = ApplySurface(card.needPill, "pill", COL_TOAST_NEED_PILL_BG, COL_TOAST_NEED_PILL_BD)
  card.needPill.text = MakeFont(card.needPill, "micro")
  card.needPill.text:SetAllPoints(card.needPill)
  card.needPill.text:SetJustifyH("CENTER")
  card.needPill.text:SetTextColor(1.0, 0.59, 0.35, 1)
  card.needPill.text:SetText("NEED")
  card.needPill:Hide()

  card.subFS = MakeFont(card, "micro")
  card.subFS:SetPoint("TOPLEFT", card, "TOPLEFT", 46, -24)
  card.subFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -24)
  card.subFS:SetHeight(14)
  card.subFS:SetJustifyH("LEFT")
  if card.subFS.SetWordWrap then card.subFS:SetWordWrap(false) end

  card.fadeBar = card:CreateTexture(nil, "ARTWORK")
  card.fadeBar:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 6, 2)
  card.fadeBar:SetSize(TOAST_W - 12, 2)
  if card.fadeBar.SetColorTexture then
    card.fadeBar:SetColorTexture(0.22, 0.88, 0.62, 0.72)
  end

  card:SetScript("OnEnter", function(self)
    if not self._hovered then
      self._hovered = true
      toastHoverCount = toastHoverCount + 1
    end
    self:SetAlpha(TOAST_HOVER_ALPHA)
    local entry = self._toastEntry
    local hold = (entry and entry.holdSec) or TOAST_HOLD_SEC
    if entry and entry.elapsed > hold then
      entry.elapsed = hold
    end
    if self.rec and Helper.LootRollChat and Helper.LootRollChat.PopulateHoverTooltip then
      Helper.LootRollChat.PopulateHoverTooltip(
        self.rec,
        self,
        TooltipAnchorForEdge(Drawer.GetEdge()),
        TOAST_HINTS
      )
    end
  end)

  card:SetScript("OnLeave", function(self)
    if self._hovered then
      self._hovered = nil
      toastHoverCount = math.max(0, toastHoverCount - 1)
    end
    self:SetAlpha(TOAST_REST_ALPHA)
    if Helper.LootRollChat and Helper.LootRollChat.HideHoverTooltip then
      Helper.LootRollChat.HideHoverTooltip(self)
    end
  end)

  card:SetScript("OnHide", function(self)
    if self._hovered then
      self._hovered = nil
      toastHoverCount = math.max(0, toastHoverCount - 1)
    end
  end)

  card:SetScript("OnClick", function(self, button)
    ClearSearchFocus()
    local rec = self.rec
    if not rec then return end
    if button == "MiddleButton" then
      if self._hovered then
        self._hovered = nil
        toastHoverCount = math.max(0, toastHoverCount - 1)
      end
      if self.iconBorder and self.iconBorder._hovered then
        self.iconBorder._hovered = nil
        toastHoverCount = math.max(0, toastHoverCount - 1)
      end
      if Helper.LootRollChat and Helper.LootRollChat.HideHoverTooltip then
        Helper.LootRollChat.HideHoverTooltip(self)
      end
      if self.iconBorder then HideItemTooltip(self.iconBorder) end
      for i = #ghostToasts, 1, -1 do
        if ghostToasts[i] == self._toastEntry then
          table.remove(ghostToasts, i)
          break
        end
      end
      if #ghostToasts == 0 then
        ClearGhostToasts()
      else
        RenderGhostToasts()
      end
      return
    end
    if button == "RightButton" then
      OpenCardMenu(self, rec, true)
      return
    end
    if button == "LeftButton" then
      if type(IsShiftKeyDown) == "function" and IsShiftKeyDown() and type(rec.link) == "string" and rec.link ~= "" then
        InsertChatLink(rec.link)
        return
      end
      local Chat = Helper.LootRollChat
      local canExp
      if Chat and Chat.CountParticipants and Chat.HasExpandableDetails then
        canExp = Chat.HasExpandableDetails(rec, Chat.CountParticipants(rec)) == true
      else
        canExp = (not rec.allPassed) and (#(rec.rolls or {}) > 1)
      end
      ClearGhostToasts()
      activeFilter = "all"
      scrollOffset = 0
      if canExp then
        expandedKeys[rec.key] = true
        local all = BuildRunRecords()
        for i = 1, #all do
          if SameDrop(all[i], rec) then
            expandedKeys[all[i].key] = true
            break
          end
        end
      end
      Drawer.SetTucked(false)
    end
  end)

  card:Hide()
  toastPool[idx] = card
  return card
end

ClearGhostToasts = function()
  for i = #ghostToasts, 1, -1 do ghostToasts[i] = nil end
  toastHoverCount = 0
  toastPreviewActive = false
  if activeMenuOwnerIsToast then CloseActiveMenu() end
  for i = 1, #toastPool do
    if Helper.LootRollChat and Helper.LootRollChat.HideHoverTooltip then
      Helper.LootRollChat.HideHoverTooltip(toastPool[i])
    end
    if toastPool[i].iconBorder then
      HideItemTooltip(toastPool[i].iconBorder)
      toastPool[i].iconBorder._hovered = nil
    end
    toastPool[i].rec = nil
    toastPool[i]._toastEntry = nil
    toastPool[i]._hovered = nil
    toastPool[i]:Hide()
  end
  if toastStack then
    toastStack:SetScript("OnUpdate", nil)
    toastStack:Hide()
  end
  if anchor and not Drawer.IsEnabled() and not demoRecords then
    anchor:Hide()
  end
end

local function OnToastUpdate(_, dt)
  if not tucked or (not Drawer.IsEnabled() and not toastPreviewActive) or #ghostToasts == 0 then
    ClearGhostToasts()
    return
  end
  local step = math.min(0.1, math.max(0, tonumber(dt) or 0))
  local paused = (toastHoverCount > 0) or (activeMenu ~= nil and activeMenuOwnerIsToast)
  if paused then
    for i = 1, #ghostToasts do
      local card = toastPool[i]
      if card and card:IsShown() then
        card:SetAlpha(card._hovered and TOAST_HOVER_ALPHA or TOAST_REST_ALPHA)
      end
    end
    return
  end
  local removed = false
  local maxBarW = TOAST_W - 12
  for i = #ghostToasts, 1, -1 do
    local entry = ghostToasts[i]
    local hold = entry.holdSec or TOAST_HOLD_SEC
    entry.elapsed = entry.elapsed + step
    if entry.elapsed >= (hold + TOAST_FADE_SEC) then
      table.remove(ghostToasts, i)
      removed = true
    else
      local card = toastPool[i]
      if card and card:IsShown() then
        if entry.elapsed <= hold then
          card:SetAlpha(TOAST_REST_ALPHA)
          local frac = 1 - (entry.elapsed / hold)
          local bw = math.max(1, math.floor(maxBarW * frac + 0.5))
          card.fadeBar:SetWidth(bw)
          card.fadeBar:Show()
        else
          local fadeFrac = 1 - ((entry.elapsed - hold) / TOAST_FADE_SEC)
          card:SetAlpha(math.max(0, TOAST_REST_ALPHA * fadeFrac))
          card.fadeBar:Hide()
        end
      end
    end
  end
  if removed then
    if #ghostToasts == 0 then
      ClearGhostToasts()
    else
      RenderGhostToasts()
    end
  end
end

RenderGhostToasts = function()
  local count = #ghostToasts
  if count == 0 then
    ClearGhostToasts()
    return
  end
  EnsureToastUI()
  local edge = Drawer.GetEdge()
  local stackH = count * TOAST_H + (count - 1) * TOAST_GAP
  toastStack:SetSize(TOAST_W, stackH)
  AnchorToastStack(edge)

  local Chat = Helper.LootRollChat
  local maxBarW = TOAST_W - 12
  for i = 1, count do
    local entry = ghostToasts[i]
    local rec = entry.rec
    local card = EnsureToastCard(i)
    card.rec = rec
    card._toastEntry = entry

    card:ClearAllPoints()
    if edge == "bottom" then
      card:SetPoint("BOTTOMLEFT", toastStack, "BOTTOMLEFT", 0, (i - 1) * (TOAST_H + TOAST_GAP))
    else
      card:SetPoint("TOPLEFT", toastStack, "TOPLEFT", 0, -((i - 1) * (TOAST_H + TOAST_GAP)))
    end

    local qr, qg, qb = 1, 1, 1
    if Chat and Chat.ItemQualityRGB then
      qr, qg, qb = Chat.ItemQualityRGB(rec.link, rec.quality)
    end
    if card.iconBorder.bg.SetColorTexture then
      card.iconBorder.bg:SetColorTexture(qr, qg, qb, 0.85)
    end
    card.iconTex:SetTexture(ResolveIcon(rec))
    card.nameFS:SetText(rec.name or "Item")
    card.nameFS:SetTextColor(qr, qg, qb, 1)

    local _, _, subline = GetDisplayData(rec)
    card.subFS:SetText(subline or "")

    local isNeed = IsNeedAlertRec(rec)
    local needers = isNeed and OtherNeeders(rec) or nil
    local hold = isNeed and TOAST_NEED_HOLD_SEC or TOAST_HOLD_SEC
    entry.holdSec = hold

    local nameRight = isNeed and -66 or -10
    if card._nameRight ~= nameRight then
      card._nameRight = nameRight
      card.nameFS:ClearAllPoints()
      card.nameFS:SetPoint("TOPLEFT", card, "TOPLEFT", 46, -7)
      card.nameFS:SetPoint("TOPRIGHT", card, "TOPRIGHT", nameRight, -7)
      card.nameFS:SetHeight(15)
    end
    if isNeed then
      card.needPill.text:SetText((needers and #needers > 1) and ("NEED x" .. #needers) or "NEED")
      card.needPill:Show()
    else
      card.needPill:Hide()
    end

    local acc = isNeed and COL_TOAST_NEED_ALERT_ACCENT or AccentColorForRec(rec)
    if card.accentBar.SetColorTexture then
      card.accentBar:SetColorTexture(acc[1], acc[2], acc[3], acc[4] or 1)
    end
    if card.fadeBar.SetColorTexture then
      card.fadeBar:SetColorTexture(acc[1], acc[2], acc[3], isNeed and 0.80 or 0.65)
    end
    local bdCol = isNeed and COL_TOAST_NEED_ALERT_BORDER or (rec.winnerIsMe and COL_BORDER_WIN or COL_TOAST_BORDER)
    SetTexColor(card.border, bdCol)

    if entry.elapsed <= hold then
      local frac = 1 - (entry.elapsed / hold)
      card.fadeBar:SetWidth(math.max(1, math.floor(maxBarW * frac + 0.5)))
      card.fadeBar:Show()
      card:SetAlpha(card._hovered and TOAST_HOVER_ALPHA or TOAST_REST_ALPHA)
    else
      local fadeFrac = 1 - ((entry.elapsed - hold) / TOAST_FADE_SEC)
      card.fadeBar:Hide()
      card:SetAlpha(card._hovered and TOAST_HOVER_ALPHA or math.max(0, TOAST_REST_ALPHA * fadeFrac))
    end
    card:Show()
  end

  for i = count + 1, #toastPool do
    toastPool[i].rec = nil
    toastPool[i]._toastEntry = nil
    toastPool[i]._hovered = nil
    toastPool[i]:Hide()
  end

  toastStack:Show()
  toastStack:SetScript("OnUpdate", OnToastUpdate)
end

PushGhostToast = function(rawRec, forceShow)
  if type(rawRec) ~= "table" then return false end
  if not forceShow then
    if not Drawer.IsEnabled() or not tucked or GetOnLootMode() ~= "toast" then return false end
  end
  EnsureUI()
  EnsureToastUI()
  anchor:Show()
  toastSeq = toastSeq + 1
  local norm = NormalizeRecord(rawRec, "toast", toastSeq)
  if not norm then return false end

  local existingIdx
  for i = 1, #ghostToasts do
    local ex = ghostToasts[i]
    local noIdConflict = not (ex.rec.rollID and norm.rollID and ex.rec.rollID ~= norm.rollID)
      and not (ex.rec.uid and norm.uid and ex.rec.uid ~= norm.uid)
      and not (ex.rec.dropKey and norm.dropKey and ex.rec.dropKey ~= norm.dropKey)
      and not (ex.rec.lhID and norm.lhID and ex.rec.lhID ~= norm.lhID)
    local sameItem = ex.rec.itemID and norm.itemID and ex.rec.itemID == norm.itemID
    local upgradeUnresolved = sameItem and noIdConflict and (not ex.rec.resolved) and norm.resolved
    local sameMomentDup = sameItem and noIdConflict and ex.elapsed <= 3.0 and not OutcomesConflict(ex.rec, norm)
      and ex.rec.resolved and norm.resolved
      and ((ex.rec.allPassed and norm.allPassed)
        or (ex.rec.winner and norm.winner and SamePlayerCI(ex.rec.winner, norm.winner)
          and (not ex.rec.winnerRoll or not norm.winnerRoll or ex.rec.winnerRoll == norm.winnerRoll)))
    if SameDrop(ex.rec, norm) or upgradeUnresolved or sameMomentDup then
      existingIdx = i
      break
    end
  end

  if existingIdx then
    local ex = table.remove(ghostToasts, existingIdx)
    MergeDrop(ex.rec, norm)
    if norm.zone and not ex.rec.zone then ex.rec.zone = norm.zone end
    if norm.isWorld then ex.rec.isWorld = true end
    if norm.resolved then ex.rec.needAlert = nil end
    displayCache[ex.rec.key] = nil
    ex.elapsed = 0
    ex.holdSec = IsNeedAlertRec(ex.rec) and TOAST_NEED_HOLD_SEC or TOAST_HOLD_SEC
    table.insert(ghostToasts, 1, ex)
  else
    table.insert(ghostToasts, 1, {
      rec = norm,
      elapsed = 0,
      holdSec = IsNeedAlertRec(norm) and TOAST_NEED_HOLD_SEC or TOAST_HOLD_SEC,
    })
    while #ghostToasts > TOAST_MAX do
      table.remove(ghostToasts)
    end
  end

  RenderGhostToasts()
  return true
end

-- Public API ----------------------------------------------------------------------------------------------

function Drawer.IsEnabled()
  return settings ~= nil and settings.enabled == true and settings.historyDrawer == true
end

function Drawer.IsTucked()
  return tucked == true
end

function Drawer.GetEdge()
  return NormalizeEdge(settings and settings.drawerEdge)
end

function Drawer.GetWidth()
  return ClampWidth(settings and settings.drawerWidth)
end

function Drawer.SetTucked(wantTucked, instant)
  local prevTucked = tucked
  local nextTucked = wantTucked == true
  tucked = nextTucked
  if tucked then
    ClearSearchFocus()
    AutoTuck.Cancel()
  else
    unreadCount = 0
    ClearGhostToasts()
    if Helper.LootRoll and type(Helper.LootRoll.SyncUnresolvedFromLootHistory) == "function" then
      Helper.LootRoll.SyncUnresolvedFromLootHistory()
    end
    InvalidateData()
  end
  if Drawer.IsEnabled() or demoRecords then
    EnsureUI()
    anchor:Show()
    if not instant and prevTucked ~= tucked then
      if not tucked then
        RenderAll()
        Slide.Play(true)
        AutoTuck.Arm(true)
      else
        Slide.Play(false)
        RenderAll()
      end
    else
      Slide.Stop(not tucked)
      RenderAll()
      if not tucked then
        AutoTuck.Arm(true)
      end
    end
  end
end

function Drawer.Toggle()
  if not Drawer.IsEnabled() and not demoRecords then return end
  Drawer.SetTucked(not tucked)
end

function Drawer.SetEdge(edge, keepPos)
  local norm = NormalizeEdge(edge)
  if settings then settings.drawerEdge = norm end
  local def = EDGE_DEFAULTS[norm]
  if Helper.Frames and Helper.Frames.SetDefault then
    Helper.Frames.SetDefault("lootRollDrawer", def[1], def[2], def[3], def[4])
  end
  if not keepPos and Helper.db and type(Helper.db.positions) == "table" then
    Helper.db.positions.lootRollDrawer = nil
  end
  if anchor then
    Slide.Stop(not tucked)
    ApplyEdgeGeometry()
    if Helper.RestorePlacement then
      Helper.RestorePlacement("lootRollDrawer")
    else
      anchor:ClearAllPoints()
      anchor:SetPoint(def[1], UIParent, def[2], def[3], def[4])
    end
    RenderAll()
    if #ghostToasts > 0 then RenderGhostToasts() end
  end
  if Helper.RefreshSettings then Helper.RefreshSettings("lootRoll") end
end

function Drawer.FlipEdge()
  local cur = Drawer.GetEdge()
  Drawer.SetEdge(EDGE_FLIP[cur] or "right")
end

function Drawer.SetWidth(w)
  local clamped = ClampWidth(w)
  if settings then settings.drawerWidth = clamped end
  if anchor then
    RenderAll()
  end
  if Helper.RefreshSettings then Helper.RefreshSettings("lootRoll") end
end

function Drawer.SetFilter(filterKey)
  for i = 1, #FILTERS do
    if FILTERS[i].key == filterKey then
      activeFilter = filterKey
      scrollOffset = 0
      InvalidateFilter()
      if anchor then RenderAll() end
      return true
    end
  end
  return false
end

function Drawer.SetSearch(text)
  local nextQ = type(text) == "string" and text or ""
  searchQuery = nextQ
  scrollOffset = 0
  InvalidateFilter()
  if searchEdit then
    syncingSearch = true
    if type(searchEdit.SetText) == "function" then
      pcall(searchEdit.SetText, searchEdit, nextQ)
    end
    syncingSearch = false
    local empty = (nextQ == "")
    if searchEdit.placeholder then searchEdit.placeholder:SetShown(empty) end
    if searchClear then searchClear:SetShown(not empty) end
  end
  if anchor then RenderAll() end
  return searchQuery
end

function Drawer.GetSearch()
  return searchQuery
end

function Drawer.SelectRun(runKey)
  selectedRun = runKey or "live"
  scrollOffset = 0
  displayCache = {}
  ViewCache.displayCacheCount = 0
  InvalidateData()
  if anchor then RenderAll() end
end

function Drawer.GetOnLootMode()
  return GetOnLootMode()
end

function Drawer.SetOnLootMode(mode)
  local norm = NormalizeOnLootMode(mode) or "toast"
  if settings then
    settings.drawerOnLoot = norm
    settings.drawerAutoExpand = (norm == "expand")
  end
  if norm ~= "toast" then
    ClearGhostToasts()
  end
  if Helper.RefreshSettings then Helper.RefreshSettings("lootRoll") end
end

function Drawer.SetAutoExpand(on)
  if type(on) == "string" then
    Drawer.SetOnLootMode(on)
  elseif on == false then
    Drawer.SetOnLootMode("badge")
  else
    Drawer.SetOnLootMode("expand")
  end
end

function Drawer.SetPinned(on)
  if settings then settings.drawerPinned = (on == true) end
  if on == true then
    AutoTuck.Cancel()
  elseif not tucked then
    AutoTuck.Arm(true)
  end
  if anchor then RenderAll() end
  if Helper.RefreshSettings then Helper.RefreshSettings("lootRoll") end
end

function Drawer.ResetPosition()
  local def = EDGE_DEFAULTS[Drawer.GetEdge()]
  if Helper.Frames and Helper.Frames.SetDefault then
    Helper.Frames.SetDefault("lootRollDrawer", def[1], def[2], def[3], def[4])
  end
  if Helper.Frames and Helper.Frames.Reset then
    Helper.Frames.Reset("lootRollDrawer")
  end
  if anchor then RenderAll() end
end

function Drawer.Refresh()
  if not (Drawer.IsEnabled() or demoRecords) then return end
  if not anchor then EnsureUI() end
  InvalidateData()
  anchor:Show()
  RenderAll()
end

function Drawer.OnLootEvent(isNewDrop, rawRec)
  if not Drawer.IsEnabled() then return end
  displayCache = {}
  ViewCache.displayCacheCount = 0
  InvalidateData()
  if not isNewDrop and #ghostToasts > 0 and type(rawRec) == "table" then
    local norm = NormalizeRecord(rawRec, "toast", toastSeq + 1)
    if norm then
      for i = 1, #ghostToasts do
        local ex = ghostToasts[i]
        if SameDrop(ex.rec, norm) then
          MergeDrop(ex.rec, norm)
          displayCache[ex.rec.key] = nil
          RenderGhostToasts()
          break
        end
      end
    end
  end
  if isNewDrop then
    if demoRecords then
      demoRecords = nil
      if selectedRun == "demo" then selectedRun = "live" end
    end
    scrollOffset = 0
    if tucked then
      local mode = GetOnLootMode()
      if mode == "expand" then
        tucked = false
        unreadCount = 0
        Slide.pendingExpand = true
        ClearGhostToasts()
      elseif mode == "toast" then
        unreadCount = unreadCount + 1
        if type(rawRec) == "table" then
          PushGhostToast(rawRec)
        else
          pendingToastRec = true
        end
      else
        unreadCount = unreadCount + 1
      end
    end
  end
  if refreshPending then return end
  refreshPending = true
  local function flush()
    refreshPending = false
    local wantFallbackToast = pendingToastRec
    local wantExpandSlide = Slide.pendingExpand
    pendingToastRec = nil
    Slide.pendingExpand = nil
    if Drawer.IsEnabled() then
      EnsureUI()
      anchor:Show()
      RenderAll()
      if wantExpandSlide and not tucked then
        Slide.Play(true)
        AutoTuck.Arm(true)
      end
      if wantFallbackToast and tucked and GetOnLootMode() == "toast" then
        local latest = BuildRunRecords()[1]
        if latest then PushGhostToast(latest) end
      end
    end
  end
  if C_Timer and type(C_Timer.After) == "function" then
    C_Timer.After(0, flush)
  else
    flush()
  end
end

function Drawer.OnNeedAlert(rawRec, neederName)
  if not Drawer.IsEnabled() or type(rawRec) ~= "table" then return end
  if type(neederName) == "string" and Helper.LootRollChat and Helper.LootRollChat.SamePlayer then
    local me = (Helper.PlayerFullName and Plain(Helper.PlayerFullName())) or Read(UnitName, "player")
    if me and Helper.LootRollChat.SamePlayer(neederName, me) then return end
  end
  displayCache = {}
  ViewCache.displayCacheCount = 0
  InvalidateData()
  local itemID = rawRec.itemID or (type(rawRec.link) == "string" and tonumber(rawRec.link:match("item:(%d+)")))
  local cardOpen = Helper.LootRoll and type(Helper.LootRoll.HasPendingVisibleRoll) == "function"
    and Helper.LootRoll.HasPendingVisibleRoll(itemID, rawRec.rollID) == true
  if tucked then
    if not cardOpen and GetOnLootMode() == "toast" then
      PushGhostToast(rawRec)
    end
  else
    Drawer.OnLootEvent(false)
  end
end

function Drawer.PushGhostToast(rec)
  return PushGhostToast(rec, false)
end

function Drawer.DismissGhostToasts()
  ClearGhostToasts()
end

function Drawer.TestGhostToast()
  if Drawer.SetTucked then
    Drawer.SetTucked(true, true)
  else
    tucked = true
  end
  EnsureUI()
  if Helper.Frames and Helper.Frames.SetMovableActive and Drawer.IsEnabled() then
    Helper.Frames.SetMovableActive("lootRollDrawer", true)
  end
  ClearGhostToasts()
  toastPreviewActive = true
  anchor:Show()
  RenderAll()
  local player = (Helper.PlayerFullName and Plain(Helper.PlayerFullName()))
    or Read(UnitName, "player") or "You"
  PushGhostToast({
    key = "toastdemo:cruel_barb",
    itemID = 5191,
    link = "|cff0070dd|Hitem:5191::::::::60:::::::|h[Cruel Barb]|h|r",
    name = "Cruel Barb",
    icon = "Interface\\Icons\\INV_Sword_04",
    quality = 3,
    winner = "Sir Cleavesalot",
    winnerIsMe = false,
    winnerChoice = "need",
    winnerRoll = 87,
    myChoice = "need",
    myRoll = 42,
    resolved = true,
    rolls = {
      { name = "Sir Cleavesalot", choice = "need", roll = 87, classFile = "WARRIOR" },
      { name = player, choice = "need", roll = 42, isMe = true },
      { name = "Bubble Hearth", choice = "greed", roll = 91, classFile = "PALADIN" },
    },
  }, true)
  PushGhostToast({
    key = "toastdemo:elven_ring",
    itemID = 18500,
    link = "|cff0070dd|Hitem:18500::::::::60:::::::|h[Tarnished Elven Ring]|h|r",
    name = "Tarnished Elven Ring",
    icon = "Interface\\Icons\\INV_Jewelry_Ring_03",
    quality = 3,
    winner = player,
    winnerIsMe = true,
    winnerChoice = "need",
    winnerRoll = 94,
    myChoice = "need",
    myRoll = 94,
    resolved = true,
    rolls = {
      { name = player, choice = "need", roll = 94, isMe = true },
      { name = "Feign Naptime", choice = "need", roll = 68, classFile = "HUNTER" },
      { name = "Heal Ordeal", choice = "greed", roll = 55, classFile = "PRIEST" },
    },
  }, true)
  return #ghostToasts
end

function Drawer.Apply(changed)
  if not settings then return end
  if not Drawer.IsEnabled() then
    tucked = true
    Slide.Stop(false)
    AutoTuck.Cancel()
    ClearSearchFocus()
    ClearGhostToasts()
    CloseActiveMenu()
    if anchor then
      drawer:Hide()
      anchor:Hide()
    end
    if Helper.Frames and Helper.Frames.SetMovableActive then
      Helper.Frames.SetMovableActive("lootRollDrawer", false)
    end
    return
  end

  EnsureUI()
  if Helper.Frames and Helper.Frames.SetMovableActive then
    Helper.Frames.SetMovableActive("lootRollDrawer", true)
  end
  if changed and changed.drawerEdge then
    Drawer.SetEdge(settings.drawerEdge)
    return
  end
  InvalidateData()
  anchor:Show()
  RenderAll()
end

function Drawer.AddDemoData()
  local player = (Helper.PlayerFullName and Plain(Helper.PlayerFullName()))
    or Read(UnitName, "player") or "You"

  local function mkRaidRolls(needList, greedCount, passCount)
    local list = {}
    for i = 1, #needList do list[#list + 1] = needList[i] end
    local classes = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
    for i = 1, greedCount do
      list[#list + 1] = {
        name = ("Goblin %02d"):format(i),
        choice = "greed",
        roll = math.max(1, 95 - i * 4),
        classFile = classes[((i - 1) % #classes) + 1],
      }
    end
    for i = 1, passCount do
      list[#list + 1] = {
        name = ("Snoozer %02d"):format(i),
        choice = "pass",
        classFile = classes[((i + 2) % #classes) + 1],
      }
    end
    return list
  end

  demoRecords = {
    {
      key = "demo:cruel_barb",
      itemID = 5191,
      link = "|cff0070dd|Hitem:5191::::::::60:::::::|h[Cruel Barb]|h|r",
      name = "Cruel Barb",
      icon = "Interface\\Icons\\INV_Sword_04",
      quality = 3,
      winner = "Sir Cleavesalot",
      winnerIsMe = false,
      winnerChoice = "need",
      winnerRoll = 87,
      myChoice = "need",
      myRoll = 42,
      resolved = true,
      rolls = {
        { name = "Sir Cleavesalot", choice = "need", roll = 87, classFile = "WARRIOR" },
        { name = player, choice = "need", roll = 42, isMe = true },
        { name = "Bubble Hearth", choice = "greed", roll = 91, classFile = "PALADIN" },
        { name = "Sheep Happens", choice = "greed", roll = 18, classFile = "MAGE" },
        { name = "Vanish Onpull", choice = "pass", classFile = "ROGUE" },
      },
    },
    {
      key = "demo:elven_ring",
      itemID = 18500,
      link = "|cff0070dd|Hitem:18500::::::::60:::::::|h[Tarnished Elven Ring]|h|r",
      name = "Tarnished Elven Ring",
      icon = "Interface\\Icons\\INV_Jewelry_Ring_03",
      quality = 3,
      winner = player,
      winnerIsMe = true,
      winnerChoice = "need",
      winnerRoll = 94,
      myChoice = "need",
      myRoll = 94,
      resolved = true,
      rolls = {
        { name = player, choice = "need", roll = 94, isMe = true },
        { name = "Feign Naptime", choice = "need", roll = 68, classFile = "HUNTER" },
        { name = "Heal Ordeal", choice = "greed", roll = 55, classFile = "PRIEST" },
        { name = "Stabby McGee", choice = "pass", classFile = "ROGUE" },
      },
    },
    {
      key = "demo:green_bracers",
      itemID = 4794,
      link = "|cff1eff00|Hitem:4794::::::::60:::::::|h[Green Bracers]|h|r",
      name = "Green Bracers",
      icon = "Interface\\Icons\\INV_Bracer_07",
      quality = 2,
      allPassed = true,
      myChoice = "pass",
      resolved = true,
      rolls = {
        { name = player, choice = "pass", isMe = true },
        { name = "Sir Cleavesalot", choice = "pass", classFile = "WARRIOR" },
        { name = "Bubble Hearth", choice = "pass", classFile = "PALADIN" },
      },
    },
    {
      key = "demo:volatile_robe",
      itemID = 19145,
      link = "|cffa335ee|Hitem:19145::::::::60:::::::|h[Robe of Volatile Power]|h|r",
      name = "Robe of Volatile Power",
      icon = "Interface\\Icons\\INV_Chest_Cloth_18",
      quality = 4,
      winner = "Conjure Muffins",
      winnerIsMe = false,
      winnerChoice = "need",
      winnerRoll = 96,
      myChoice = "greed",
      myRoll = 54,
      resolved = true,
      rolls = mkRaidRolls({
        { name = "Conjure Muffins", choice = "need", roll = 96, classFile = "MAGE" },
        { name = "Blink Offcliff", choice = "need", roll = 84, classFile = "MAGE" },
        { name = "Dots Fired", choice = "need", roll = 77, classFile = "WARLOCK" },
        { name = "Wand Spec", choice = "need", roll = 61, classFile = "PRIEST" },
        { name = "Tap Todie", choice = "need", roll = 48, classFile = "WARLOCK" },
        { name = "Fade Tofloor", choice = "need", roll = 39, classFile = "PRIEST" },
        { name = "Pyro Oopsie", choice = "need", roll = 22, classFile = "MAGE" },
        { name = player, choice = "greed", roll = 54, isMe = true },
      }, 5, 7),
    },
    {
      key = "demo:nelth_tear",
      itemID = 19379,
      link = "|cffa335ee|Hitem:19379::::::::60:::::::|h[Neltharion's Tear]|h|r",
      name = "Neltharion's Tear",
      icon = "Interface\\Icons\\INV_Stone_15",
      quality = 4,
      winner = "Oom Again",
      winnerIsMe = false,
      winnerChoice = "need",
      winnerRoll = 99,
      myChoice = "need",
      myRoll = 71,
      resolved = true,
      rolls = mkRaidRolls({
        { name = "Oom Again", choice = "need", roll = 99, classFile = "MAGE" },
        { name = "Soulstone Whoops", choice = "need", roll = 88, classFile = "WARLOCK" },
        { name = "Frostbolt McGee", choice = "need", roll = 83, classFile = "MAGE" },
        { name = player, choice = "need", roll = 71, isMe = true },
        { name = "Imp Possible", choice = "need", roll = 65, classFile = "WARLOCK" },
        { name = "Arcane Slap", choice = "need", roll = 52, classFile = "MAGE" },
        { name = "Fear Intoextra", choice = "need", roll = 41, classFile = "WARLOCK" },
        { name = "Portal Tofloor", choice = "need", roll = 19, classFile = "MAGE" },
      }, 12, 20),
    },
  }

  selectedRun = "demo"
  activeFilter = "all"
  scrollOffset = 0
  tucked = false
  unreadCount = 0
  displayCache = {}
  ViewCache.displayCacheCount = 0
  InvalidateData()
  EnsureUI()
  if Helper.Frames and Helper.Frames.SetMovableActive then
    Helper.Frames.SetMovableActive("lootRollDrawer", true)
  end
  anchor:Show()
  Slide.Stop(true)
  RenderAll()
  AutoTuck.Arm(true)
  return demoRecords
end

function Drawer.ClearDemoData()
  AutoTuck.Cancel()
  demoRecords = nil
  displayCache = {}
  ViewCache.displayCacheCount = 0
  InvalidateData()
  if selectedRun == "demo" then selectedRun = "live" end
  scrollOffset = 0
  if Drawer.IsEnabled() and anchor then
    Slide.Stop(not tucked)
    RenderAll()
    if not tucked then
      AutoTuck.Arm(true)
    end
  else
    tucked = true
    Slide.Stop(false)
    if anchor then
      drawer:Hide()
      anchor:Hide()
    end
  end
end

function Drawer.GetFrames()
  return {
    anchor = anchor,
    sideHandle = sideHandle,
    edgeBar = edgeBar,
    drawer = drawer,
    slideDriver = Slide.driver,
    toastStack = toastStack,
    toasts = toastPool,
    header = hdr,
    runBtn = runBtn,
    pinBtn = pinBtn,
    tuckBtn = tuckBtn,
    filterBar = filterBar,
    filterButtons = filterButtons,
    searchBar = searchBar,
    searchEdit = searchEdit,
    searchClear = searchClear,
    listArea = listArea,
    cards = cardPool,
    footer = footer,
    statusFS = statusFS,
    hintFS = hintFS,
    emptyFS = emptyFS,
  }
end

function Drawer.GetState()
  return {
    tucked = tucked,
    edge = Drawer.GetEdge(),
    width = Drawer.GetWidth(),
    onLootMode = GetOnLootMode(),
    filter = activeFilter,
    search = searchQuery,
    run = selectedRun,
    scrollOffset = scrollOffset,
    unreadCount = unreadCount,
    ghostToastCount = #ghostToasts,
    toastOnUpdateActive = (toastStack ~= nil and toastStack:GetScript("OnUpdate") ~= nil),
    autoTuckPending = (AutoTuck.timer ~= nil),
    slideActive = Slide.active,
    slideProgress = Slide.progress,
    dragMoved = dragMoved,
    buildCount = ViewCache.buildCount,
    displayCacheCount = ViewCache.displayCacheCount,
  }
end

function Drawer.ResetForTests()
  Slide.Stop(false)
  AutoTuck.Cancel()
  ClearSearchFocus()
  ClearGhostToasts()
  CloseActiveMenu()
  tucked = true
  activeFilter = "all"
  searchQuery = ""
  if searchEdit then
    syncingSearch = true
    if type(searchEdit.SetText) == "function" then pcall(searchEdit.SetText, searchEdit, "") end
    syncingSearch = false
    if searchEdit.placeholder then searchEdit.placeholder:Show() end
    if searchClear then searchClear:Hide() end
  end
  selectedRun = "live"
  scrollOffset = 0
  unreadCount = 0
  pendingToastRec = nil
  expandedKeys = {}
  demoRecords = nil
  refreshPending = false
  dragMoved = false
  lastGeomEdge = nil
  lastGeomWidth = nil
  displayCache = {}
  ViewCache.displayCacheCount = 0
  ViewCache.dataDirty = true
  ViewCache.filterDirty = true
  ViewCache.all = {}
  ViewCache.totalAll = 0
  ViewCache.totalWon = 0
  ViewCache.totalNeed = 0
  ViewCache.fCount = 0
  ViewCache.needle = ""
  ViewCache.srcRun = nil
  ViewCache.srcInInst = nil
  ViewCache.srcHist = nil
  ViewCache.srcHistLen = 0
  ViewCache.srcHistLast = nil
  ViewCache.srcRecent = nil
  ViewCache.srcRecentLen = 0
  ViewCache.srcRecentLast = nil
  ViewCache.buildCount = 0
  ViewCache.lastStatusFirst = nil
  ViewCache.lastStatusLast = nil
  ViewCache.lastStatusCount = nil
  ViewCache.lastStatusRendered = nil
  ViewCache.lastStatusNeedle = nil
  ViewCache.lastStatusTotal = nil
  for i = 1, #cardPool do
    local c = cardPool[i]
    c._h, c._iconTex, c._qr, c._qg, c._qb = nil, nil, nil, nil, nil
    c._rule, c._nameText, c._subText, c._chevState = nil, nil, nil, nil
  end
  if drawer then
    drawer._w, drawer._h = nil, nil
  end
  if anchor then
    drawer:Hide()
    anchor:Hide()
  end
end

-- Startup wiring ------------------------------------------------------------------------------------------

local zoneSubscribed = false

Helper.Feature(function()
  if Helper.FeatureStandsDown and Helper.FeatureStandsDown("lootRoll") then return end
  settings = Helper.db and Helper.db.lootRoll or nil
  if type(settings) ~= "table" then return end

  if not chatSubscribed and Helper.LootRollChat and Helper.LootRollChat.AddListener then
    chatSubscribed = true
    Helper.LootRollChat.AddListener(function(rec, kind, extra)
      if kind == "need" then
        Drawer.OnNeedAlert(rec, extra)
        return
      end
      if kind == "updated" and #ghostToasts > 0 and type(rec) == "table" then
        local norm = NormalizeRecord(rec, "toast", toastSeq + 1)
        if norm then
          for i = 1, #ghostToasts do
            local ex = ghostToasts[i]
            if SameDrop(ex.rec, norm) then
              MergeDrop(ex.rec, norm)
              displayCache[ex.rec.key] = nil
              RenderGhostToasts()
              break
            end
          end
        end
      end
      Drawer.OnLootEvent(kind == "resolved" or kind == "sample", rec)
    end)
  end

  if not zoneSubscribed and Helper.On then
    zoneSubscribed = true
    local function onZoneChange()
      displayCache = {}
  ViewCache.displayCacheCount = 0
      InvalidateData()
      if Drawer.IsEnabled() then Drawer.Refresh() end
    end
    Helper.On("ZONE_CHANGED_NEW_AREA", onZoneChange)
    Helper.On("PLAYER_ENTERING_WORLD", onZoneChange)
  end

  if Drawer.IsEnabled() then
    Drawer.Apply()
  end
end)
