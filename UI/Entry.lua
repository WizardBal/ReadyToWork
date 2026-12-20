-- Ways in from Blizzard's own interface: an entry in the game's Options > AddOns list, and key bindings
-- (Options > Keybindings > ReadyToWork, declared in Bindings.xml) for the settings window, unlock mode
-- and the three Talk & quests switches.

local _, Helper = ...
local W = Helper.Widgets

BINDING_HEADER_READYTOWORK = "ReadyToWork"
BINDING_NAME_READYTOWORK_SETTINGS = "Open the settings window"
BINDING_NAME_READYTOWORK_UNLOCK = "Unlock frames (move, resize, reset)"
BINDING_NAME_READYTOWORK_TALK_SKIP = "Switch Skip talk on or off"
BINDING_NAME_READYTOWORK_TALK_ACCEPT = "Switch Accept (quests) on or off"
BINDING_NAME_READYTOWORK_TALK_TURNIN = "Switch Turn in (quests) on or off"
BINDING_NAME_READYTOWORK_LOOT_NEED = "Loot roll: Need (item #1 in queue)"
BINDING_NAME_READYTOWORK_LOOT_GREED = "Loot roll: Greed (item #1 in queue)"
BINDING_NAME_READYTOWORK_LOOT_PASS = "Loot roll: Pass (item #1 in queue)"

-- Called by Bindings.xml.
function ReadyToWork_Binding(which)
  if not Helper.db then return end
  if which == "settings" then
    if Helper.OpenSettings then Helper.OpenSettings() end
  elseif which == "unlock" then
    if Helper.commands and Helper.commands.unlock then Helper.commands.unlock() end
  elseif type(which) == "string" and which:match("^talk ") and Helper.Talk and Helper.Talk.Flip then
    Helper.Talk.Flip(which:sub(6))
  elseif type(which) == "string" and which:match("^loot ") and Helper.LootRoll and Helper.LootRoll.RollNext then
    Helper.LootRoll.RollNext(which:sub(6))
  end
end

local category

-- Opens the game's key bindings (ReadyToWork's are under ReadyToWork).
function Helper.OpenKeyBindings()
  if InCombatLockdown and InCombatLockdown() then
    Helper.Print("Leave combat first to open Blizzard Keybindings (Game Menu > Options > Keybindings > ReadyToWork).")
    return
  end
  local id = Settings and Settings.KEYBINDINGS_CATEGORY_ID
  if id and Settings.OpenToCategory then
    local ok = pcall(Settings.OpenToCategory, id)
    if ok then return end
  end
  Helper.Print("Key bindings: Game Menu > Options > Keybindings > ReadyToWork.")
end

local function BuildPanel()
  local panel = CreateFrame("Frame")
  panel:Hide()
  local icon = W.Icon(panel, W.MEDIA .. "icon_rtw.png", 36)
  icon:SetPoint("TOPLEFT", 16, -16)
  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 12, -2)
  title:SetText("ReadyToWork " .. Helper.version)
  local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("TOPLEFT", icon, "BOTTOMLEFT", 0, -14)
  text:SetWidth(560)
  text:SetJustifyH("LEFT")
  text:SetText("ReadyToWork has its own settings window, with every helper's options, a search box and one Undo for every change. Open it here, with /rtw settings, by right-clicking ReadyToWork's minimap button, or from the Settings button beside the open fan.")
  -- (Blizzard's options panel is closed first, out of combat only, so ReadyToWork's window isn't hidden behind it)
  local function CloseOptions()
    if SettingsPanel and SettingsPanel.Close and not (InCombatLockdown and InCombatLockdown()) then
      pcall(SettingsPanel.Close, SettingsPanel)
    end
  end
  local buttons = {
    { "Open ReadyToWork settings", function() CloseOptions(); if Helper.OpenSettings then Helper.OpenSettings("home") end end },
    { "Unlock frames", function() CloseOptions(); if Helper.commands and Helper.commands.unlock then Helper.commands.unlock() end end },
    { "Key bindings", function() Helper.OpenKeyBindings() end },
  }
  local previous
  for _, info in ipairs(buttons) do
    local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    b:SetSize(200, 26)
    if previous then b:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -8) else b:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -18) end
    b:SetText(info[1])
    b:SetScript("OnClick", info[2])
    previous = b
  end
  return panel
end

Helper.Feature(function()
  if category then return end
  if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
  local ok, made = pcall(function()
    local registered = Settings.RegisterCanvasLayoutCategory(BuildPanel(), "ReadyToWork")
    Settings.RegisterAddOnCategory(registered)
    return registered
  end)
  if ok then category = made end
end)

-- Opens ReadyToWork's entry in the game's options, if it has one.
function Helper.OpenBlizzardEntry()
  if InCombatLockdown and InCombatLockdown() then
    Helper.Print("Leave combat first to open Blizzard Options.")
    return
  end
  if category and category.GetID and Settings.OpenToCategory then
    pcall(Settings.OpenToCategory, category:GetID())
  end
end
