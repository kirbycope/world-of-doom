-- WoDoom screens: the title, Doom's menus (main, episode, skill, options, message boxes, Read This!),
-- the intermission, the status-bar face and the heads-up font.

local ADDON, ns = ...
local assets = ns.assets

local floor, abs, min, max, pi = math.floor, math.abs, math.min, math.max, math.pi

local C = ns.C
local SW, TIC_RATE, TIC_TIME = C.SW, C.TIC_RATE, C.TIC_TIME

local sprInfo = assets.spr
local Light, UI, P, G, keys, Settings = ns.Light, ns.UI, ns.P, ns.G, ns.keys, ns.Settings
local play, setMessage = ns.play, ns.setMessage
local Game, R = ns.Game, ns.R
local SKILLS = Game.SKILLS
local drawPatch, hurtTex = R.drawPatch, R.hurtTex
local BAREXP = "DSBAREXP" -- the intermission's stat counters stop with the barrel explosion sound

-- Title, menus and intermission screens -----------------------------------------------------------
function UI.start(n)
    G.skill = n
    Game.reset()
    Game.countLevelTotals()
    UI.screen, UI.back, UI.stack = "game", "game", {}
end

function UI.beginInter()
    UI.kp = G.killsTotal > 0 and floor(G.kills * 100 / G.killsTotal) or 100
    UI.ip = G.itemsTotal > 0 and floor(G.itemsFound * 100 / G.itemsTotal) or 100
    UI.sp = G.secretsTotal > 0 and floor(G.secretsFound * 100 / G.secretsTotal) or 100
    UI.seconds = floor((G.exitTime or G.ticCount) / TIC_RATE)
    UI.cnt = { k = 0, i = 0, s = 0, time = 0, par = 0 }
    UI.phase, UI.pause, UI.t, UI.screen = 1, TIC_RATE, 0, "inter"
end

function UI.finishCounts()
    UI.cnt = { k = UI.kp, i = UI.ip, s = UI.sp, time = UI.seconds, par = UI.par }
    UI.phase = 5
    play(BAREXP)
end

-- Doom's WI_updateStats: count each stat up, pausing a second between them.
function UI.interTic()
    if UI.phase >= 5 then return end
    if UI.pause > 0 then
        UI.pause = UI.pause - 1
        return
    end
    local c, phase = UI.cnt, UI.phase
    if UI.t % 4 == 0 then play("DSPISTOL") end
    if phase == 1 then
        c.k = min(UI.kp, c.k + 2)
        if c.k >= UI.kp then UI.phase, UI.pause = 2, TIC_RATE; play(BAREXP) end
    elseif phase == 2 then
        c.i = min(UI.ip, c.i + 2)
        if c.i >= UI.ip then UI.phase, UI.pause = 3, TIC_RATE; play(BAREXP) end
    elseif phase == 3 then
        c.s = min(UI.sp, c.s + 2)
        if c.s >= UI.sp then UI.phase, UI.pause = 4, TIC_RATE; play(BAREXP) end
    else
        c.time, c.par = min(UI.seconds, c.time + 3), min(UI.par, c.par + 3)
        if c.time >= UI.seconds then
            c.par, UI.phase = UI.par, 5
            play(BAREXP)
        end
    end
end

-- Doom's menus (m_menu.c): screens stack, so Escape returns to the previous one.
UI.MAIN = { "M_NGAME", "M_OPTION", "M_LOADG", "M_SAVEG", "M_RDTHIS", "M_QUITG" }
UI.EPIS = { "M_EPI1", "M_EPI2", "M_EPI3" }
UI.OPTROWS = { 1, 2, 3, 4, 6, 8 } -- the selectable rows of the options menu; the others hold slider bars
UI.OPTNAMES = { "M_ENDGAM", "M_MESSG", "M_DETAIL", "M_SCRNSZ", false, "M_MSENS", false, "M_SVOL" }
-- Doom's sound menu: SFX volume and music volume, each with its slider on the row below.
UI.SOUNDROWS = { { cvar = "Sound_SFXVolume", patch = "M_SFXVOL", text = "SFX VOLUME" },
    { cvar = "Sound_MusicVolume", patch = "M_MUSVOL", text = "MUSIC VOLUME" } }

-- Doom's volumes run 0 to 15. An addon cannot set the volume of the sounds it plays, so the sound menu
-- moves WoW's own SFX and music volumes (the sliders in WoW's Sound options), which these sounds use.
function UI.volume(cvar)
    local v = GetCVar and tonumber(GetCVar(cvar))
    return v and max(0, min(15, floor(v * 15 + 0.5))) or 15
end

function UI.setVolume(cvar, n)
    n = max(0, min(15, n))
    if SetCVar then SetCVar(cvar, n / 15) end
    return n
end
UI.TEXT = {
    shareware = "THIS IS THE SHAREWARE VERSION OF DOOM.\n\nYOU NEED TO ORDER THE ENTIRE TRILOGY.\n\nPRESS A KEY.",
    nightmare = "ARE YOU SURE? THIS SKILL LEVEL\nISN'T EVEN REMOTELY FAIR.\n\nPRESS Y OR N.",
    quit = "ARE YOU SURE YOU WANT TO\nQUIT THIS GREAT GAME?\n\n(PRESS Y TO QUIT)",
    endgame = "ARE YOU SURE YOU WANT TO END THE GAME?\n\nPRESS Y OR N.",
    save = "SAVING AND LOADING GAMES IS\nNOT AVAILABLE IN THIS VERSION.\n\nPRESS A KEY.",
}

function UI.go(screen, item)
    UI.stack[#UI.stack + 1] = { UI.screen, UI.item }
    UI.screen, UI.item = screen, item or 1
end

function UI.pop()
    local prev = table.remove(UI.stack)
    if prev then
        UI.screen, UI.item = prev[1], prev[2]
    else
        UI.screen, UI.item = UI.back == "game" and "game" or "title", 1
    end
end

-- A message box; `yes` runs when Y is pressed, and without it any key just closes the box.
function UI.ask(text, yes)
    UI.boxText, UI.boxYes = text, yes
    UI.go("msg")
end

function UI.choose(window, key)
    local s, item = UI.screen, UI.item
    local ok = key ~= "LEFT" and key ~= "RIGHT"
    local delta = key == "LEFT" and -1 or 1 -- like Doom, Enter and Right raise a slider and Left lowers it
    play((s == "options" or s == "sound") and "DSSTNMOV" or "DSPISTOL")
    if s == "menu" and ok then
        if item == 1 then UI.go("episode", 1)
        elseif item == 2 then UI.go("options", 1)
        elseif item == 5 then UI.go("help")
        elseif item == 6 then UI.ask(UI.TEXT.quit, function(w) w:Hide() end)
        else UI.ask(UI.TEXT.save) end
    elseif s == "episode" and ok then
        if item == 1 then UI.go("skill", 3) else UI.ask(UI.TEXT.shareware) end
    elseif s == "skill" and ok then
        if item == 5 then UI.ask(UI.TEXT.nightmare, function() UI.start(5) end) else UI.start(item) end
    elseif s == "options" then
        local row = UI.OPTROWS[item]
        if row == 1 and ok then
            if UI.back == "game" then
                UI.ask(UI.TEXT.endgame, function() UI.back, UI.screen, UI.stack = "title", "title", {} end)
            end
        elseif row == 2 then
            UI.showMessages = not UI.showMessages
            Settings.set("messages", UI.showMessages)
            setMessage(UI.showMessages and "Messages ON" or "Messages OFF")
        elseif row == 3 then
            local preset = R.getColumns() == 320 and "fast" or "hi"
            Light.apply(Light.presets[preset])
            Settings.set("preset", preset)
        elseif row == 4 then
            Settings.set("screenSize", R.setViewSize(R.getViewSize() + delta))
        elseif row == 6 then
            G.mouse = max(0, min(9, G.mouse + delta))
            Settings.set("mouse", G.mouse)
        elseif row == 8 and ok then
            UI.go("sound", 1)
        end
    elseif s == "sound" then
        local cvar = UI.SOUNDROWS[item].cvar
        UI.setVolume(cvar, UI.volume(cvar) + delta)
    end
end

function UI.key(window, key)
    local s = UI.screen
    local up, down = key == "UP" or key == "W", key == "DOWN" or key == "S"
    if s == "title" then
        if key == "ESCAPE" then window:Hide() else UI.go("menu", 1); play("DSSWTCHN") end
    elseif s == "inter" then
        if UI.phase < 5 then UI.finishCounts() else UI.screen, UI.back, UI.t = "title", "title", 0 end
    elseif s == "msg" then
        local yes = UI.boxYes
        if not yes or key == "Y" or key == "N" or key == "ESCAPE" or key == "SPACE" then
            UI.pop()
            play("DSSWTCHX")
            if yes and key == "Y" then yes(window) end
        end
    elseif s == "help" then
        UI.pop()
        play("DSSWTCHX")
    else
        local count = ({ menu = #UI.MAIN, episode = #UI.EPIS, skill = #SKILLS, options = #UI.OPTROWS,
            sound = #UI.SOUNDROWS })[s]
        if key == "ESCAPE" or key == "BACKSPACE" then
            UI.pop()
            play("DSSWTCHX")
        elseif up then
            UI.item = (UI.item - 2) % count + 1
            play("DSPSTOP")
        elseif down then
            UI.item = UI.item % count + 1
            play("DSPSTOP")
        elseif key == "ENTER" or key == "NUMPADENTER" or key == "SPACE" or key == "LEFT" or key == "RIGHT" then
            UI.choose(window, key)
        end
    end
end

-- Right-aligned number in Doom's intermission font; returns the left edge.
function UI.num(value, x, y, digits)
    local s = tostring(floor(value))
    if digits and #s < digits then s = string.rep("0", digits - #s) .. s end
    local w = sprInfo.WINUM0.w
    for i = #s, 1, -1 do
        x = x - w
        drawPatch("WINUM" .. s:sub(i, i), x, y, "OVERLAY", 1)
    end
    return x
end

-- Doom's status-bar face: a special face after a hit, weapon pickup or long firing, else a random glance.
function UI.faceHit(n, sx, sy)
    if G.over then return end
    if n > 20 then
        P.faceKind, P.faceCount = "ouch", 35
    elseif sx then
        local toward = math.atan2 and math.atan2(sy - P.y, sx - P.x) or math.atan(sy - P.y, sx - P.x)
        local diff = (toward - P.ang + pi) % (2 * pi) - pi
        if abs(diff) < pi / 4 then P.faceKind = "rampage" elseif diff > 0 then P.faceKind = "turnL" else P.faceKind = "turnR" end
        P.faceCount = 35
    else
        P.faceKind, P.faceCount = "rampage", 1
    end
end

function UI.faceTick()
    if P.faceCount > 0 then P.faceCount = P.faceCount - 1 end
    P.attackDown = (keys.SPACE and not G.over) and P.attackDown + 1 or 0
end

function UI.face()
    if P.hp <= 0 then return "STFDEAD0" end
    local pl = floor((100 - min(P.hp, 100)) * 5 / 101)
    local kind = P.faceCount > 0 and P.faceKind or (P.attackDown >= 70 and "rampage") or nil
    if kind == "ouch" then return "STFOUCH" .. pl end
    if kind == "rampage" then return "STFKILL" .. pl end
    if kind == "grin" then return "STFEVL" .. pl end
    if kind == "turnL" then return "STFTL" .. pl .. "0" end
    if kind == "turnR" then return "STFTR" .. pl .. "0" end
    return "STFST" .. pl .. G.faceFrame
end

-- Doom's heads-up font (STCFN033-095): uppercase only, patch widths as advance, 4 pixels for anything else.
function UI.hu(text, x, y, sub)
    text = text:upper()
    for i = 1, #text do
        local b = text:byte(i)
        local name = b >= 33 and b <= 95 and string.format("STCFN%03d", b)
        local info = name and sprInfo[name]
        if info then
            if x + info.w > SW then return end
            drawPatch(name, x, y, "OVERLAY", sub or 3)
            x = x + info.w
        else
            x = x + 4
        end
    end
end

function UI.huWidth(text)
    local w = 0
    for i = 1, #text do
        local b = text:byte(i)
        local info = b >= 33 and b <= 95 and sprInfo[string.format("STCFN%03d", b)]
        w = w + (info and info.w or 4)
    end
    return w
end

function UI.thermo(x, y, width, dot)
    drawPatch("M_THERML", x, y, "OVERLAY", 5)
    for i = 1, width do drawPatch("M_THERMM", x + 8 * i, y, "OVERLAY", 5) end
    drawPatch("M_THERMR", x + 8 * (width + 1), y, "OVERLAY", 5)
    drawPatch("M_THERMO", x + 8 + dot * 8, y, "OVERLAY", 6)
end

-- Menu screens drawn over the title picture or the paused game (sublevels 5 and 6 sit above the HUD).
function UI.drawMenu()
    local s = UI.screen
    local skull = floor(UI.t / 8) % 2 == 0 and "M_SKULL1" or "M_SKULL2"
    if s == "menu" then
        drawPatch("M_DOOM", 94, 2, "OVERLAY", 5)
        for i, name in ipairs(UI.MAIN) do drawPatch(name, 97, 64 + 16 * (i - 1), "OVERLAY", 5) end
        drawPatch(skull, 65, 59 + 16 * (UI.item - 1), "OVERLAY", 6)
    elseif s == "episode" then
        drawPatch("M_EPISOD", 54, 38, "OVERLAY", 5)
        for i, name in ipairs(UI.EPIS) do drawPatch(name, 48, 63 + 16 * (i - 1), "OVERLAY", 5) end
        drawPatch(skull, 16, 58 + 16 * (UI.item - 1), "OVERLAY", 6)
    elseif s == "skill" then
        drawPatch("M_NEWG", 96, 14, "OVERLAY", 5)
        drawPatch("M_SKILL", 54, 38, "OVERLAY", 5)
        for i, sk in ipairs(SKILLS) do drawPatch(sk.lump, 48, 63 + 16 * (i - 1), "OVERLAY", 5) end
        drawPatch(skull, 16, 58 + 16 * (UI.item - 1), "OVERLAY", 6)
    elseif s == "options" then
        drawPatch("M_OPTTTL", 108, 15, "OVERLAY", 5)
        for row, name in ipairs(UI.OPTNAMES) do
            if name then drawPatch(name, 60, 37 + 16 * (row - 1), "OVERLAY", 5) end
        end
        drawPatch(UI.showMessages and "M_MSGON" or "M_MSGOFF", 180, 53, "OVERLAY", 5)
        drawPatch(R.getColumns() == 320 and "M_GDHIGH" or "M_GDLOW", 235, 69, "OVERLAY", 5)
        UI.thermo(60, 101, 9, R.getViewSize() - 3)
        UI.thermo(60, 133, 10, G.mouse)
        drawPatch(skull, 28, 32 + 16 * (UI.OPTROWS[UI.item] - 1), "OVERLAY", 6)
    elseif s == "sound" then
        -- m_menu.c's SoundDef: items from (80, 64), each slider one line below its label.
        drawPatch("M_SVOL", 60, 38, "OVERLAY", 5)
        for i, row in ipairs(UI.SOUNDROWS) do
            local y = 64 + 32 * (i - 1)
            -- Converted WADs from before the sound menu existed lack the label patches; the HU font stands in.
            if sprInfo[row.patch] then drawPatch(row.patch, 80, y, "OVERLAY", 5) else UI.hu(row.text, 80, y + 4, 5) end
            UI.thermo(80, y + 16, 16, UI.volume(row.cvar))
        end
        drawPatch(skull, 48, 59 + 32 * (UI.item - 1), "OVERLAY", 6)
    elseif s == "help" then
        drawPatch("HELP1", 0, 0, "OVERLAY", 5)
    elseif s == "msg" then
        local lines = {}
        for line in (UI.boxText .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
        local y = 100 - floor(7 * #lines / 2)
        for i, line in ipairs(lines) do
            UI.hu(line, (SW - UI.huWidth(line)) / 2, y + 12 * (i - 1), 6)
        end
    end
end

-- Small yellow number (status bar ammo table), right-aligned.
function UI.small(value, x, y)
    local s = tostring(floor(value))
    for i = #s, 1, -1 do
        x = x - 4
        drawPatch("STYSNUM" .. s:sub(i, i), x, y, "OVERLAY", 3)
    end
end

function UI.percent(value, x, y)
    drawPatch("WIPCNT", x, y, "OVERLAY", 1)
    UI.num(value, x, y)
end

function UI.time(seconds, x, y)
    local left = UI.num(seconds % 60, x, y, 2) - sprInfo.WICOLON.w
    drawPatch("WICOLON", left, y, "OVERLAY", 1)
    UI.num(floor(seconds / 60), left, y, 2)
end

function UI.draw()
    hurtTex:SetAlpha(0)
    if UI.screen == "inter" then
        local c, lh = UI.cnt, 3 * sprInfo.WINUM0.h / 2
        drawPatch("WIMAP0", 0, 0, "OVERLAY", 0)
        drawPatch("WILV00", (SW - sprInfo.WILV00.w) / 2, 2, "OVERLAY", 1)
        drawPatch("WIF", (SW - sprInfo.WIF.w) / 2, 2 + 5 * sprInfo.WILV00.h / 4, "OVERLAY", 1)
        drawPatch("WIOSTK", 50, 50, "OVERLAY", 1)
        UI.percent(c.k, SW - 50, 50)
        drawPatch("WIOSTI", 50, 50 + lh, "OVERLAY", 1)
        UI.percent(c.i, SW - 50, 50 + lh)
        drawPatch("WISCRT2", 50, 50 + 2 * lh, "OVERLAY", 1)
        UI.percent(c.s, SW - 50, 50 + 2 * lh)
        drawPatch("WITIME", 16, 168, "OVERLAY", 1)
        UI.time(c.time, SW / 2 - 16, 168)
        drawPatch("WIPAR", SW / 2 + 16, 168, "OVERLAY", 1)
        UI.time(c.par, SW - 16, 168)
    elseif UI.back == "game" then
        R.render() -- the paused game, with the menu drawn on top by render()
        return
    else
        drawPatch("TITLEPIC", 0, 0, "OVERLAY", 0)
        UI.drawMenu()
    end
    R.releaseUnused()
end

function UI.update(dt)
    UI.acc = UI.acc + max(0, dt or 0)
    local count = 0
    while UI.acc >= TIC_TIME and count < 5 do
        UI.acc, count = UI.acc - TIC_TIME, count + 1
        UI.t = UI.t + 1
        if UI.screen == "inter" then UI.interTic() end
    end
    UI.draw()
end
