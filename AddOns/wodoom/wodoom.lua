-- WoDoom: DOOM E1M1 rendered from real WAD data (BSP, textures, sprites) as textured column strips.
-- This file wires the window's scripts (the frame loop and input) and the /wodoom command, and exposes
-- the internals the offline tests drive. core.lua, game.lua, render.lua and ui.lua hold the rest.

local ADDON, ns = ...

local floor, pi = math.floor, math.pi
local BAM = ns.C.BAM

local Light, UI, P, G, keys, actors, Snd, Settings =
    ns.Light, ns.UI, ns.P, ns.G, ns.keys, ns.actors, ns.Snd, ns.Settings
local play = ns.play
local Game, R = ns.Game, ns.R
local view, render, updateText = R.view, R.render, R.updateText
local update, reset, useLine, WEAPONS = Game.update, Game.reset, Game.useLine, Game.WEAPONS

-- Mouse turning: the cursor's sideways motion while it is over the window, in frame pixels.
-- GetCursorDelta gives the motion since the last frame; without it, the change in GetCursorPosition.
local Mouse = {}

function Mouse.read()
    local dx
    if GetCursorDelta then
        dx = GetCursorDelta()
    elseif GetCursorPosition then
        local x = GetCursorPosition()
        dx = Mouse.lastX and x - Mouse.lastX or 0
        Mouse.lastX = x
    end
    if dx and dx ~= 0 and view:IsMouseOver() then Game.mouseMove(dx / (view:GetEffectiveScale() or 1)) end
end

view:SetScript("OnUpdate", function(_, elapsed)
    Snd.sync()
    if UI.screen ~= "game" then
        UI.update(elapsed)
        return
    end
    Mouse.read()
    update(elapsed)
    if G.over == "complete" then
        UI.beginInter()
        return
    end
    render()
    updateText()
end)

view:SetScript("OnKeyDown", function(self, key)
    self:SetPropagateKeyboardInput(false)
    if UI.screen ~= "game" then
        UI.key(self, key)
    elseif key == "ESCAPE" then
        wipe(keys)
        UI.stack, UI.screen, UI.item, UI.back = {}, "menu", 1, "game" -- Doom's menu pauses the game
        play("DSSWTCHN")
    elseif key == "R" and G.over then
        reset()
    elseif key == "P" then
        UI.paused = not UI.paused
    elseif key == "F" and G.over == "dead" then
        reset() -- like Doom, Use respawns you
    elseif key == "F" then
        useLine()
    elseif tonumber(key) and WEAPONS[tonumber(key)] and P.owned[tonumber(key)] then
        if tonumber(key) ~= P.weapon then P.pending = tonumber(key) end
    else
        keys[key] = true
    end
end)
view:SetScript("OnKeyUp", function(_, key) keys[key] = nil end)
view:SetScript("OnMouseDown", function()
    if UI.screen == "game" then keys.SPACE = true else UI.key(view, "ENTER") end
end)
view:SetScript("OnMouseUp", function() keys.SPACE = nil end)
view:SetScript("OnShow", function()
    wipe(keys)
    Mouse.lastX = nil
end)
view:SetScript("OnHide", function()
    wipe(keys)
    Snd.stop()
end)

-- The offline tests (tools/test_logic.py, tools/test_render.py) drive the addon through these.
ns.ui, ns.getSkill, ns.damagePlayer, ns.fx = UI, function() return G.skill end, Game.damagePlayer, Game.Fx

ns.view, ns.update, ns.tick, ns.render, ns.state = view, update, Game.tick, render, { P = P, keys = keys, actors = actors }
ns.state.getHP = function() return P.hp end
ns.state.getAmmo = function() return P.bullets, P.shells, P.armor end
ns.state.getWeapon = function() return P.weapon end
ns.state.getStats = function()
    return { kills = G.kills, killsTotal = G.killsTotal, items = G.itemsFound, itemsTotal = G.itemsTotal,
        secrets = G.secretsFound, secretsTotal = G.secretsTotal, elapsed = G.exitTime or G.ticCount, over = G.over }
end
ns.state.getMessage = function() return G.msgText end
ns.useLine, ns.fire = useLine, Game.fire
ns.crossSpecialLine = Game.crossSpecialLine
function ns.setAngle(a)
    P.ang = a % (2 * pi)
    P.angle = floor(P.ang * BAM / (2 * pi)) % BAM
end
function ns.setColumns(n)
    if not R.setColumnCount(n) then return false end
    render()
    return R.getColumns()
end
ns.getColumns = R.getColumns

SLASH_WODOOM1 = "/wodoom"
SlashCmdList["WODOOM"] = function(msg)
    local mode = (msg or ""):lower():match("^%s*(.-)%s*$")
    local preset = Light.presets[mode]
    if mode == "sound on" or mode == "sound off" then
        Snd.enabled = mode == "sound on"
        Settings.set("sound", Snd.enabled)
    elseif mode == "music on" or mode == "music off" then
        Snd.musicOn = mode == "music on"
        Settings.set("music", Snd.musicOn)
        Snd.sync()
    elseif preset then
        Light.apply(preset)
        ns.setColumns(preset.cols)
        Settings.set("preset", mode == "lo" and "fast" or mode)
    else
        view:SetShown(not view:IsShown())
    end
end

-- Saved settings: WoW restores WoDoomDB before ADDON_LOADED, so they are applied then.
function ns.applySettings()
    Light.apply(Light.presets[Settings.get("preset")])
    Snd.enabled, Snd.musicOn, UI.showMessages = Settings.get("sound"), Settings.get("music"), Settings.get("messages")
    R.setViewSize(Settings.get("screenSize"))
    G.mouse = Settings.get("mouse")
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, _, name)
    if name ~= ADDON then return end
    self:UnregisterEvent("ADDON_LOADED")
    ns.applySettings()
    if type(WoDoomDB) ~= "table" then WoDoomDB = {} end
    if type(WoDoomDB.minimap) ~= "table" then WoDoomDB.minimap = { show = false, angle = 250 } end
    ns.MinimapButton.Setup({
        title = "WoDoom",
        variable = "WODOOM_MINIMAP_BUTTON",
        frame = "WoDoomMinimapButton",
        icon = "Interface\\AddOns\\" .. ADDON .. "\\media\\minimap",
        saved = function() return WoDoomDB.minimap end,
        onClick = function() view:SetShown(not view:IsShown()) end,
        leftClick = "open or close the game",
    })
end)
