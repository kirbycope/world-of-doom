-- A minimap button and its "Show minimap button" checkbox in Options > AddOns. The button starts
-- hidden and appears once the box is ticked. Left-click runs the addon's own action, right-click
-- opens the options page and dragging moves the button round the edge of the map.
--
-- Cross-Faction Translator, Flight Deck, WoDoom and IWIN carry the same code; only the table given to Setup differs:
--   title     the options page's name and the tooltip's first line
--   variable  a unique ID for the checkbox's setting
--   frame     the button's global name
--   icon      texture path
--   saved     function returning the saved table { show = boolean, angle = degrees }
--   onClick   left-click action
--   leftClick what left-click does, for the tooltip and the checkbox's tooltip
--   tooltip   optional function(GameTooltip) adding lines under the title
--   dimmed    optional function: true greys the icon

local _, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

-- The same border, background and highlight as the client's own round minimap buttons.
local BORDER = "Interface\\Minimap\\MiniMap-TrackingBorder"
local BACKGROUND = "Interface\\Minimap\\UI-Minimap-Background"
local HIGHLIGHT = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"
-- How far outside the map's edge the button's centre sits, in pixels.
local OFFSET = 5

local config, button, category

-- Where the button sits for an angle in degrees, counted anticlockwise from the right. On a square
-- map (an addon defines GetMinimapShape for that) the circle is stretched to the corners and clamped.
function MinimapButton.Offset(angle, width, height)
    local rad = math.rad(angle)
    local x, y = math.cos(rad), math.sin(rad)
    local w, h = width / 2 + OFFSET, height / 2 + OFFSET
    local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
    if shape == "ROUND" then
        return x * w, y * h
    end
    local diagW, diagH = math.sqrt(2) * w, math.sqrt(2) * h
    return math.max(-w, math.min(x * diagW, w)), math.max(-h, math.min(y * diagH, h))
end

-- The angle from the map's centre to the cursor.
function MinimapButton.CursorAngle()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    -- math.atan2 in WoW's Lua 5.1; Lua 5.4 (Flight Deck's browser demo) has the two-argument math.atan.
    return math.deg((math.atan2 or math.atan)(cy / scale - my, cx / scale - mx)) % 360
end

local function place()
    local x, y = MinimapButton.Offset(config.saved().angle, Minimap:GetWidth(), Minimap:GetHeight())
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function onEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(config.title)
    if config.tooltip then config.tooltip(GameTooltip) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Left-click: " .. config.leftClick, 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Right-click: options", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Drag: move the button", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function onClick(self, mouseButton)
    if mouseButton == "RightButton" then
        MinimapButton.OpenOptions()
        return
    end
    config.onClick()
    MinimapButton.Update()
    if GameTooltip:IsOwned(self) then onEnter(self) end
end

local function create()
    button = CreateFrame("Button", config.frame, Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture(HIGHLIGHT)

    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(BACKGROUND)
    background:SetSize(24, 24)
    background:SetPoint("CENTER")

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(config.icon)
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER")
    button.icon = icon

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture(BORDER)
    border:SetSize(50, 50)
    border:SetPoint("TOPLEFT")

    button:SetScript("OnEnter", onEnter)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    button:SetScript("OnClick", onClick)
    button:SetScript("OnMouseDown", function() icon:SetPoint("CENTER", 1, -1) end)
    button:SetScript("OnMouseUp", function() icon:SetPoint("CENTER") end)
    button:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", function()
            config.saved().angle = MinimapButton.CursorAngle()
            place()
        end)
    end)
    button:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        icon:SetPoint("CENTER")
    end)
end

-- Shows or hides the button to match the saved setting. The button is made the first time it shows.
function MinimapButton.Update()
    if not config then return end
    if not config.saved().show then
        if button then button:Hide() end
        return
    end
    if not button then create() end
    place()
    button.icon:SetDesaturated(config.dimmed and config.dimmed() or false)
    button:Show()
end

local function registerOptions()
    if category or not (Settings and Settings.RegisterVerticalLayoutCategory) then return end
    category = Settings.RegisterVerticalLayoutCategory(config.title)
    local setting = Settings.RegisterProxySetting(category, config.variable,
        Settings.VarType.Boolean, "Show minimap button", false,
        function() return config.saved().show end,
        function(value)
            config.saved().show = value
            MinimapButton.Update()
        end)
    Settings.CreateCheckbox(category, setting, "A button on the edge of the minimap. Left-click: "
        .. config.leftClick .. ". Right-click opens these options. Drag it to move it.")
    Settings.RegisterAddOnCategory(category)
end

-- Call once the saved variables are loaded (ADDON_LOADED).
function MinimapButton.Setup(cfg)
    config = cfg
    registerOptions()
    MinimapButton.Update()
end

function MinimapButton.OpenOptions()
    if category then Settings.OpenToCategory(category:GetID()) end
end

function MinimapButton.Frame()
    return button
end
