-- WoDoom core: constants, Doom's light model, the level's static preparation, BSP and collision queries,
-- the state the other files share, and sound. Loaded first; game.lua, render.lua, ui.lua and wodoom.lua
-- follow in the toc's order and reach everything here through `ns`.

local ADDON, ns = ...
local level, assets = ns.level, ns.assets

local floor, abs, sin, sqrt, min, max = math.floor, math.abs, math.sin, math.sqrt, math.min, math.max

-- Doom screen space is 320x200; FX/FY scale it to frame pixels (4:3). The 3D view's own size lives in
-- render.lua, since the screen size option changes it.
local C = {
    SW = 320, SH = 200, FX = 2, FY = 2.4,
    TIC_RATE = 35, TIC_TIME = 1 / 35,
    FAR = 30000, NEAR = 0.1,
    EYE = 41, RADIUS = 16, STEP_H = 24, BODY_H = 56,
    MAXMOVE = 30, STOPSPEED = 0x1000 / 65536, FRICTION = 0xe800 / 65536,
    BAM = 4294967296, USE_RANGE = 64,
}
C.FRAME_W, C.FRAME_H = C.SW * C.FX, C.SH * C.FY
ns.C = C
local FAR, STEP_H, BODY_H = C.FAR, C.STEP_H, C.BODY_H

-- Doom's lighting: a sector's light level and the distance pick one of 32 colormaps; assets.cmap holds each map's RGB gain.
local Light = { gain = assets.cmap, extra = 0, chunk = 0, maxRegions = 5000 }
Light.presets = {
    dos = { cols = 320, chunk = 16, regions = 10000 }, -- full resolution, light varying across floor rows
    fast = { cols = 160, chunk = 0, regions = 5000 },
    hi = { cols = 320, chunk = 0, regions = 5000 },
}
Light.presets.lo = Light.presets.fast

function Light.pick(level)
    if level < 0 then level = 0 elseif level > 31 then level = 31 end
    return Light.gain[level + 1]
end

function Light.lightnum(li, contrast)
    local n = floor(li / 16) + Light.extra + (contrast or 0)
    if n < 0 then return 0 elseif n > 15 then return 15 end
    return n
end

-- Walls and sprites: the colormap index follows the scale, 2560 / depth (R_StoreWallRange and R_DrawVisSprite).
function Light.scaled(li, depth, contrast)
    local index = min(floor(2560 / depth), 47)
    return Light.pick((15 - Light.lightnum(li, contrast)) * 4 - floor(index / 2))
end

-- Floors and ceilings: the colormap index follows the distance along the ray (R_MapPlane).
function Light.span(li, distance)
    local j = min(floor(distance / 16), 127)
    return Light.pick((15 - Light.lightnum(li)) * 4 - floor(floor(160 / (j + 1)) / 2))
end

-- The weapon sprite uses the farthest scale step of its sector's light.
function Light.weapon(li)
    return Light.pick((15 - Light.lightnum(li)) * 4 - 23)
end

local TEX = "Interface\\AddOns\\" .. ADDON .. "\\tex\\"
local SPR = "Interface\\AddOns\\" .. ADDON .. "\\spr\\"
local FLAT = "Interface\\AddOns\\" .. ADDON .. "\\flat\\"

local sectors, segs, ssectors, nodes, lines =
    level.sectors, level.segs, level.ssectors, level.nodes, level.lines
local ROOT = level.root
local texInfo, sprInfo, flatInfo, thingSprite = assets.tex, assets.spr, assets.flats, assets.thing

-- Static data preparation ----------------------------------------------------------------------
for _, s in ipairs(segs) do s.len2 = s.len * s.len end
for name, info in pairs(texInfo) do
    info.key, info.path = "W" .. name, TEX .. name .. ".tga"
end
for name, info in pairs(sprInfo) do
    info.skey, info.hkey, info.path = "S" .. name, "H" .. name, SPR .. name .. ".tga"
    info.umax, info.vmax = info.w / info.pw, info.h / info.ph
end
local flatIdx, nFlat = {}, 0
ns.flatIdx = flatIdx
for name, info in pairs(flatInfo) do
    nFlat = nFlat + 1
    flatIdx[name] = nFlat
    info.key, info.path = "P" .. name, FLAT .. name .. ".tga"
end

local ssSector = {}
for i, ss in ipairs(ssectors) do ssSector[i] = segs[ss.first].f end
for _, s in ipairs(sectors) do s.fl0, s.ce0, s.li0 = s.fl, s.ce, s.li end
for _, s in ipairs(segs) do s.mi0, s.up0, s.lo0 = s.mi, s.up, s.lo end
for _, L in ipairs(lines) do
    L.minx, L.maxx = min(L.x1, L.x2), max(L.x1, L.x2)
    L.miny, L.maxy = min(L.y1, L.y2), max(L.y1, L.y2)
end

-- BSP queries -------------------------------------------------------------------------------------
local function subsectorAt(x, y)
    local n = ROOT
    while n > 0 do
        local node = nodes[n]
        if node.dx * (y - node.y) - node.dy * (x - node.x) < 0 then n = node.r else n = node.l end
    end
    return -n
end

local function sectorAt(x, y)
    return ssSector[subsectorAt(x, y)]
end

-- Collision and line queries -------------------------------------------------------------------------
local function distToSeg2(px, py, x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and ((px - x1) * dx + (py - y1) * dy) / l2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local ex, ey = x1 + t * dx - px, y1 + t * dy - py
    return ex * ex + ey * ey
end

local function lineBlocksMove(L, curFloor)
    if L.bs == 0 or L.fl % 2 == 1 then return true end
    local F, B = sectors[L.fs], sectors[L.bs]
    local open = min(F.ce, B.ce) - max(F.fl, B.fl)
    return open < BODY_H or max(F.fl, B.fl) - curFloor > STEP_H
end

-- Things that block movement (barrels, pillars) and every thing in the level, monsters included.
local solids, actors = {}, {}

local function canMove(x, y, curFloor, r)
    local r2 = r * r
    for i = 1, #lines do
        local L = lines[i]
        if x > L.minx - r and x < L.maxx + r and y > L.miny - r and y < L.maxy + r
            and distToSeg2(x, y, L.x1, L.y1, L.x2, L.y2) < r2 and lineBlocksMove(L, curFloor) then
            return false
        end
    end
    return true
end

local function blockedBySolid(x, y, r, self)
    for i = 1, #solids do
        local s = solids[i]
        if s ~= self and not s.gone then
            local dx, dy = s.x - x, s.y - y
            local rr = s.r + r
            if dx * dx + dy * dy < rr * rr then return true end
        end
    end
    for _, a in ipairs(actors) do
        if a ~= self and a.mon and a.hp > 0 then
            local dx, dy = a.x - x, a.y - y
            local rr = 20 + r
            if dx * dx + dy * dy < rr * rr then return true end
        end
    end
    return false
end

-- First blocking wall along a unit ray (closed doors and one-sided lines).
local function rayWall(px, py, dx, dy)
    local best = FAR
    for i = 1, #lines do
        local L = lines[i]
        local blocks = L.bs == 0
        if not blocks then
            local F, B = sectors[L.fs], sectors[L.bs]
            blocks = min(F.ce, B.ce) - max(F.fl, B.fl) <= 0
        end
        if blocks then
            local ex, ey = L.x2 - L.x1, L.y2 - L.y1
            local denom = dx * ey - dy * ex
            if abs(denom) > 1e-9 then
                local ax, ay = L.x1 - px, L.y1 - py
                local t = (ax * ey - ay * ex) / denom
                local s = (ax * dy - ay * dx) / denom
                if t > 0 and t < best and s >= 0 and s <= 1 then best = t end
            end
        end
    end
    return best
end

local function hasLOS(x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local d = sqrt(dx * dx + dy * dy)
    if d < 1 then return true end
    return rayWall(x1, y1, dx / d, dy / d) >= d
end

-- Shared state ------------------------------------------------------------------------------------
-- Title, skill menu and intermission state; its functions are in ui.lua.
local UI = { screen = "title", item = 3, t = 0, acc = 0, phase = 5, pause = 0, cnt = {}, kp = 0, ip = 0, sp = 0,
    seconds = 0, par = 30, back = "title", stack = {}, showMessages = true }

local P = { x = 0, y = 0, momx = 0, momy = 0, angle = 0, turnheld = 0,
    viewheight = C.EYE, deltaviewheight = 0, floorZ = 0, bob = 0, viewbob = 0,
    wy = 0, wsx = 1, wsy = 32, wstate = "ready", refire = 0, faceCount = 0, attackDown = 0, mousex = 0 }

-- The player's own numbers (hp, armor, ammo, weapon, owned, ang) live on P too; game.lua's reset() fills them.
-- G holds the level and session state the files share: the tic clock, the skill, the view height, the
-- message line, the mouse sensitivity (0 to 9), kill/item/secret counts and `over` (nil while playing, then "dead", "exit" or "complete").
local G = { skill = 3, mouse = 5, ticCount = 0, gameTime = 0, viewz = 0, hurt = 0, faceFrame = 0, msgT = 0, msgText = "",
    kills = 0, itemsFound = 0, itemsTotal = 0, killsTotal = 0, secretsFound = 0, secretsTotal = 0, exitT = 0 }
local keys = {}

-- Doom's sound effects as OGG files (assets.snd). Sounds from a place in the world pick a volume and a
-- left/centre/right variant the way S_AdjustSoundParams does: full below 200 units, silent past 1200.
local Snd = { files = assets.snd or {}, last = {}, enabled = true, dir = "Interface\\AddOns\\" .. ADDON .. "\\snd\\" }

local function play(name, x, y)
    local kind = Snd.files[name]
    if not kind or not Snd.enabled then return end
    if UI.screen == "game" then
        if Snd.last[name] == G.ticCount then return end
        Snd.last[name] = G.ticCount
    end
    local file = name
    if x and kind == 2 then
        local dx, dy = x - P.x, y - P.y
        local dist = sqrt(dx * dx + dy * dy)
        if dist > 1200 then return end
        local side = sin((math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)) - P.ang)
        file = name .. "_" .. (dist < 450 and "a" or (dist < 800 and "b" or "c"))
            .. (side > 0.35 and "L" or (side < -0.35 and "R" or "C"))
    end
    PlaySoundFile(Snd.dir .. file .. ".ogg", "SFX")
end

Snd.play = play

-- Music: PlayMusic loops the file until StopMusic. The track follows the screen (title, level, intermission).
Snd.music, Snd.musicOn, Snd.musicDir = assets.music or {}, true, "Interface\\AddOns\\" .. ADDON .. "\\music\\"

function Snd.stop()
    Snd.current = nil
    if StopMusic then StopMusic() end
end

function Snd.sync()
    local want = UI.screen == "inter" and "D_INTER" or (UI.back == "game" and "D_E1M1" or "D_INTRO")
    if not Snd.musicOn then want = nil end
    if want == Snd.current then return end
    Snd.stop()
    if want and Snd.music[want] and PlayMusic then
        PlayMusic(Snd.musicDir .. want .. ".ogg")
        Snd.current = want
    end
end

-- A monster's sounds: sight, pain, die or active; a list means pick one at random.
function Snd.mon(a, kind)
    local s = a.mon.snd and a.mon.snd[kind]
    if type(s) == "table" then s = s[random(#s)] end
    if s then play(s, a.x, a.y) end
end

local function setMessage(text)
    G.msgText, G.msgT = text, 140 -- HU_MSGTIMEOUT: four seconds
end

-- Settings kept between sessions in the saved variable WoDoomDB (## SavedVariables in the toc). WoW
-- restores it before ADDON_LOADED, when wodoom.lua applies it; every change is written back at once, so
-- nothing depends on a logout event. Values that do not fit a setting fall back to its default.
local Settings = {
    defaults = { preset = "fast", sound = true, music = true, messages = true, screenSize = 10, mouse = 5 },
    valid = {
        preset = function(v) return Light.presets[v] ~= nil end,
        screenSize = function(v) return type(v) == "number" and v >= 3 and v <= 11 and v % 1 == 0 end,
        mouse = function(v) return type(v) == "number" and v >= 0 and v <= 9 and v % 1 == 0 end,
    },
}

function Settings.get(key)
    local db = type(WoDoomDB) == "table" and WoDoomDB or nil
    local v = db and db[key]
    local default = Settings.defaults[key]
    if v == nil or type(v) ~= type(default) or (Settings.valid[key] and not Settings.valid[key](v)) then
        return default
    end
    return v
end

function Settings.set(key, value)
    if type(WoDoomDB) ~= "table" then WoDoomDB = {} end
    WoDoomDB[key] = value
end

ns.Settings = Settings
ns.Light, ns.UI, ns.P, ns.G, ns.keys, ns.solids, ns.actors, ns.Snd = Light, UI, P, G, keys, solids, actors, Snd
ns.play, ns.setMessage = play, setMessage
ns.subsectorAt, ns.sectorAt, ns.distToSeg2, ns.canMove, ns.blockedBySolid = subsectorAt, sectorAt, distToSeg2, canMove, blockedBySolid
ns.rayWall, ns.hasLOS = rayWall, hasLOS
