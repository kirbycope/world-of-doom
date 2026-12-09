-- WoDoom game logic: weapons, monsters, skills, map mechanics (doors, lifts, lights, triggers), combat,
-- player movement and the 35 Hz tic loop. Reads the level and shared state from core.lua through `ns`.

local ADDON, ns = ...
local level, assets = ns.level, ns.assets

local floor, abs, sin, cos, sqrt, min, max, pi =
    math.floor, math.abs, math.sin, math.cos, math.sqrt, math.min, math.max, math.pi

local C = ns.C
local TIC_TIME, EYE, RADIUS, STEP_H, BODY_H = C.TIC_TIME, C.EYE, C.RADIUS, C.STEP_H, C.BODY_H
local MAXMOVE, STOPSPEED, FRICTION, BAM, USE_RANGE = C.MAXMOVE, C.STOPSPEED, C.FRICTION, C.BAM, C.USE_RANGE

local sectors, segs, lines = level.sectors, level.segs, level.lines
local texInfo, sprInfo, thingSprite = assets.tex, assets.spr, assets.thing
local Light, UI, P, G, keys, solids, actors, Snd = ns.Light, ns.UI, ns.P, ns.G, ns.keys, ns.solids, ns.actors, ns.Snd
local play, setMessage = ns.play, ns.setMessage
local sectorAt, distToSeg2, canMove, blockedBySolid = ns.sectorAt, ns.distToSeg2, ns.canMove, ns.blockedBySolid
local rayWall, hasLOS = ns.rayWall, ns.hasLOS

-- At the default sensitivity one frame pixel of mouse motion turns 0.35 degrees, so a sweep across the
-- 640-pixel window turns about 225.
local MOUSE_MICKEYS = 8

-- Mouse motion since the last tic (frame pixels, positive to the right); the next tic turns by it.
local function mouseMove(dx)
    if UI.screen == "game" and not UI.paused and not G.over then P.mousex = P.mousex + dx end
end

-- State only the game logic touches.
local doors, floorMovers, lightEffects = {}, {}, {}
local doorTarget, secretSeen = {}, {}
local floorZ, faceT, nukeT, updateAccumulator = 0, 0, 0, 0

-- Game state --------------------------------------------------------------------------------------
-- Weapon animation states from Doom's info.c: { sprite, tics, action, flash }. The ready pose is `idle`.
-- Flash sequences are { sprite, tics, extra light } steps; the light drops back to 0 when one ends.
local WEAPONS = {
    { name = "FIST", idle = "PUNGA0", melee = true, sound = "DSPUNCH",
      attack = { { "PUNGA0", 5 }, { "PUNGB0", 4 }, { "PUNGC0", 4, "fire" }, { "PUNGD0", 5 }, { "PUNGC0", 4 },
          { "PUNGB0", 5, "refire" } } },
    { name = "PISTOL", idle = "PISGA0", pellets = 1, ammo = "bullets", sound = "DSPISTOL",
      attack = { { "PISGA0", 4 }, { "PISGB0", 6, "fire" }, { "PISGC0", 4 }, { "PISGB0", 5, "refire" } },
      flash = { { { "PISFA0", 7, 1 } } } },
    { name = "SHOTGUN", idle = "SHTGA0", pellets = 7, ammo = "shells", sound = "DSSHOTGN",
      attack = { { "SHTGA0", 3 }, { "SHTGA0", 7, "fire" }, { "SHTGB0", 5 }, { "SHTGC0", 5 }, { "SHTGD0", 4 },
          { "SHTGC0", 5 }, { "SHTGB0", 5 }, { "SHTGA0", 3 }, { "SHTGA0", 7, "refire" } },
      flash = { { { "SHTFA0", 4, 1 }, { "SHTFB0", 3, 2 } } } },
    { name = "CHAINGUN", idle = "CHGGA0", pellets = 1, ammo = "bullets", sound = "DSPISTOL",
      attack = { { "CHGGA0", 4, "fire", 1 }, { "CHGGB0", 4, "fire", 2 }, { "CHGGB0", 0, "refire" } },
      flash = { { { "CHGFA0", 5, 1 } }, { { "CHGFB0", 5, 2 } } } },
}

local MONSTERS = {
    [3004] = { prefix = "POSS", hp = 20, speed = 8, chaseTics = 4, painChance = 200, reaction = 8, drop = 2007,
        snd = { sight = { "DSPOSIT1", "DSPOSIT2", "DSPOSIT3" }, pain = "DSPOPAIN", active = "DSPOSACT",
            die = { "DSPODTH1", "DSPODTH2", "DSPODTH3" } },
        attack = { { "E", 10 }, { "F", 8 }, { "E", 8 } }, death = { "H", "I", "J", "K", "L" } },
    [9] = { prefix = "SPOS", hp = 30, speed = 8, chaseTics = 3, painChance = 170, reaction = 8, drop = 2001,
        snd = { sight = "DSSGTSIT", pain = "DSPOPAIN", active = "DSPOSACT", die = "DSSGTDTH" },
        attack = { { "E", 10 }, { "F", 10 }, { "E", 10 } }, death = { "H", "I", "J", "K", "L" } },
    [3001] = { prefix = "TROO", hp = 60, speed = 8, chaseTics = 3, painChance = 200, reaction = 8, melee = true,
        snd = { sight = { "DSBGSIT1", "DSBGSIT2" }, pain = "DSPOPAIN", active = "DSBGACT",
            die = { "DSBGDTH1", "DSBGDTH2" } },
        attack = { { "E", 8 }, { "F", 8 }, { "G", 6 } }, death = { "I", "J", "K", "L", "M" } },
}
local SOLID_RADIUS = { [2035] = 10, [2028] = 16, [48] = 16, [35] = 16 }
local SKIP_TYPES = { [1] = true, [2] = true, [3] = true, [4] = true, [11] = true }

-- Skill levels: thing-flag bit, ammo pickup multiplier, damage taken, and nightmare's faster monsters.
local SKILLS = {
    { lump = "M_JKILL", bit = 1, ammo = 2, hurt = 0.5 },
    { lump = "M_ROUGH", bit = 1, ammo = 1, hurt = 1 },
    { lump = "M_HURT", bit = 2, ammo = 1, hurt = 1 },
    { lump = "M_ULTRA", bit = 4, ammo = 1, hurt = 1 },
    { lump = "M_NMARE", bit = 4, ammo = 2, hurt = 1, fast = true },
}
function SKILLS.monster(m)
    if not SKILLS[G.skill].fast then return m end
    local fast = {}
    for k, v in pairs(m) do fast[k] = v end
    fast.reaction, fast.chaseTics, fast.attack = 0, max(1, floor(m.chaseTics / 2)), {}
    for i, step in ipairs(m.attack) do fast.attack[i] = { step[1], max(1, floor(step[2] / 2)) } end
    return fast
end

local function reset()
    for _, s in ipairs(sectors) do s.fl, s.ce, s.li = s.fl0, s.ce0, s.li0 end
    for _, s in ipairs(segs) do s.mi, s.up, s.lo = s.mi0, s.up0, s.lo0 end
    for _, L in ipairs(lines) do L.activated = nil end
    wipe(actors); wipe(doors); wipe(floorMovers); wipe(lightEffects); wipe(secretSeen); wipe(solids); wipe(doorTarget)
    for _, th in ipairs(level.things) do
        if th.t == 1 then
            P.x, P.y, P.ang = th.x, th.y, th.a * pi / 180
        elseif not SKIP_TYPES[th.t] and floor((th.f or 7) / SKILLS[G.skill].bit) % 2 == 1 then
            local a = { t = th.t, x = th.x, y = th.y, sprite = thingSprite[th.t], a = th.a * pi / 180 }
            local m = MONSTERS[th.t]
            m = m and SKILLS.monster(m)
            if m then
                a.mon, a.hp, a.cd, a.look = m, m.hp, 0, 0
                a.ambush = floor((th.f or 0) / 8) % 2 == 1
                a.frame, a.facing, a.walkT = "A", a.a, 0
                a.state, a.reactionT, a.moveCount = "idle", m.reaction, 0
            elseif SOLID_RADIUS[th.t] then
                a.r = SOLID_RADIUS[th.t]
                solids[#solids + 1] = a
                if th.t == 2035 then a.barrel, a.hp, a.frame, a.animT = true, 20, "A", 0 end
            end
            a.z = sectors[sectorAt(th.x, th.y)].fl
            if a.sprite then actors[#actors + 1] = a end
        end
    end
    P.hp, P.armor, P.bullets, P.shells, P.weapon, G.kills, G.over = 100, 0, 50, 0, 2, 0, nil
    P.armorType = 0
    P.wy, P.wsx, P.wsy, P.wstate, P.wi, P.fseq, P.pending = 0, 1, 32, "ready", nil, nil, nil
    P.refire, P.faceCount, P.attackDown, P.bonus, P.attX, P.attY = 0, 0, 0, 0, nil, nil
    UI.paused = false
    Light.extra = 0
    G.itemsFound, G.secretsFound, G.exitT, G.exitTime = 0, 0, 0, nil
    P.owned = { true, true }
    G.gameTime, G.ticCount = 0, 0
    updateAccumulator = 0
    G.hurt, nukeT, G.msgT, faceT = 0, 0, 0, 0
    P.momx, P.momy, P.turnheld, P.mousex = 0, 0, 0, 0
    P.viewheight, P.deltaviewheight, P.bob, P.viewbob = EYE, 0, 0, 0
    P.angle = floor((P.ang % (2 * pi)) * BAM / (2 * pi))
    floorZ = sectors[sectorAt(P.x, P.y)].fl
    P.floorZ = floorZ
    G.viewz = floorZ + EYE
    for i, s in ipairs(sectors) do
        local minLight, maxLight, hasNeighbor = 255, 0, false
        for _, L in ipairs(lines) do
            if L.bs > 0 and (L.fs == i or L.bs == i) then
                local other = L.fs == i and L.bs or L.fs
                minLight = min(minLight, sectors[other].li0)
                maxLight = max(maxLight, sectors[other].li0)
                hasNeighbor = true
            end
        end
        if not hasNeighbor then minLight, maxLight = s.li0, s.li0 end
        local sp = s.sp
        if sp == 1 or sp == 2 or sp == 3 or sp == 4 or sp == 8 or sp == 12 or sp == 13 or sp == 17 then
            local e = { sec = i, min = minLight, max = s.li0, timer = 1, bright = true, dir = -1 }
            if sp == 1 then e.timer = random(1, 64)
            elseif sp == 2 or sp == 13 then e.timer = sp == 13 and 1 or random(1, 15)
            elseif sp == 3 or sp == 4 or sp == 12 then e.timer = sp == 12 and 1 or random(1, 35)
            elseif sp == 8 then e.min, e.max, e.timer = minLight, maxLight, 1
            elseif sp == 17 then e.timer, e.bright = 4, false end
            if sp == 17 then s.li = max(0, e.max - 16) end
            lightEffects[#lightEffects + 1] = e
        end
    end
end

-- Gameplay ------------------------------------------------------------------------------------------
-- Map mechanics live in one table to stay under Lua 5.1's limit of 200 locals.
local Mech = {}
Mech.centers = {}

-- World sounds for a sector come from the middle of its bounding box.
function Mech.sound(name, sec)
    local c = Mech.centers[sec]
    if not c then
        local x0, x1, y0, y1 = 1e9, -1e9, 1e9, -1e9
        for _, L in ipairs(lines) do
            if L.fs == sec or L.bs == sec then
                x0, x1, y0, y1 = min(x0, L.minx), max(x1, L.maxx), min(y0, L.miny), max(y1, L.maxy)
            end
        end
        c = { (x0 + x1) / 2, (y0 + y1) / 2 }
        Mech.centers[sec] = c
    end
    play(name, c[1], c[2])
end

function Mech.doorOpenHeight(sec)
    if doorTarget[sec] then return doorTarget[sec] end
    local low = 99999
    for _, L in ipairs(lines) do
        if L.bs > 0 and (L.fs == sec or L.bs == sec) then
            local other = L.fs == sec and L.bs or L.fs
            low = min(low, sectors[other].ce)
        end
    end
    doorTarget[sec] = low - 4
    return doorTarget[sec]
end

function Mech.openDoor(sec)
    for _, d in ipairs(doors) do
        if d.sec == sec then
            if d.state == "close" then d.state = "open"; Mech.sound("DSDOROPN", sec) end
            return
        end
    end
    doors[#doors + 1] = { sec = sec, state = "open", timer = 0 }
    Mech.sound("DSDOROPN", sec)
end

-- Monsters open ordinary doors (special 1) they bump into, like P_UseSpecialLine.
function Mech.monsterUse(a, x, y)
    for _, L in ipairs(lines) do
        if L.sp == 1 and floor(L.fl / 32) % 2 == 0
            and x > L.minx - 28 and x < L.maxx + 28 and y > L.miny - 28 and y < L.maxy + 28
            and distToSeg2(x, y, L.x1, L.y1, L.x2, L.y2) < 28 * 28
            and (L.x2 - L.x1) * (a.y - L.y1) - (L.y2 - L.y1) * (a.x - L.x1) < 0 then
            Mech.openDoor(L.bs)
            return true
        end
    end
    return false
end

function Mech.doorOccupied(sec)
    if sectorAt(P.x, P.y) == sec then return true end
    for _, a in ipairs(actors) do
        if a.mon and a.hp > 0 and sectorAt(a.x, a.y) == sec then return true end
    end
    return false
end

function Mech.updateDoors()
    for i = #doors, 1, -1 do
        local d = doors[i]
        local s = sectors[d.sec]
        if d.state == "open" then
            local target = Mech.doorOpenHeight(d.sec)
            s.ce = min(target, s.ce + 2)
            if s.ce >= target then d.state, d.timer = "wait", 150 end
        elseif d.state == "wait" then
            d.timer = d.timer - 1
            if d.timer <= 0 then d.state = "close"; Mech.sound("DSDORCLS", d.sec) end
        else
            local nextCe = max(s.ce0, s.ce - 2)
            if nextCe - s.fl < BODY_H and Mech.doorOccupied(d.sec) then
                d.state = "open"
                Mech.sound("DSDOROPN", d.sec)
            else
                s.ce = nextCe
            end
            if d.state == "close" and s.ce <= s.ce0 then
                table.remove(doors, i)
            end
        end
    end
end

function Mech.surroundingFloor(sec, highest)
    local current = sectors[sec].fl
    local result = highest and -99999 or current
    for _, L in ipairs(lines) do
        if L.bs > 0 and (L.fs == sec or L.bs == sec) then
            local other = L.fs == sec and L.bs or L.fs
            local height = sectors[other].fl
            if height < current then
                if highest then result = max(result, height) else result = min(result, height) end
            end
        end
    end
    return result
end

function Mech.activeFloorMover(sec)
    for _, mover in ipairs(floorMovers) do
        if mover.sec == sec then return true end
    end
    return false
end

function Mech.startFloorMotion(L)
    for i, s in ipairs(sectors) do
        if s.tg == L.tg and not Mech.activeFloorMover(i) then
            local neighbor = Mech.surroundingFloor(i, L.sp == 36)
            local target = L.sp == 36 and min(s.fl, neighbor + 8) or neighbor
            if target < s.fl then
                floorMovers[#floorMovers + 1] = {
                    sec = i, low = target, top = s.fl, state = "lower", timer = 0,
                }
                Mech.sound("DSPSTART", i)
            end
        end
    end
end

function Mech.floorMoveBlocked(sec, nextFloor)
    local s = sectors[sec]
    if nextFloor + BODY_H > s.ce then
        if sectorAt(P.x, P.y) == sec then return true end
        for _, a in ipairs(actors) do
            if a.mon and a.hp > 0 and sectorAt(a.x, a.y) == sec then return true end
        end
    end
    return false
end

function Mech.updateFloorMovers()
    for i = #floorMovers, 1, -1 do
        local mover = floorMovers[i]
        local s = sectors[mover.sec]
        if mover.state == "lower" then
            s.fl = max(mover.low, s.fl - 4)
            if G.ticCount % 8 == 0 then Mech.sound("DSSTNMOV", mover.sec) end
            if s.fl <= mover.low then
                mover.state, mover.timer = "wait", 105
                Mech.sound("DSPSTOP", mover.sec)
            end
        elseif mover.state == "wait" then
            mover.timer = mover.timer - 1
            if mover.timer <= 0 then
                mover.state = "raise"
                Mech.sound("DSPSTART", mover.sec)
            end
        else
            local nextFloor = min(mover.top, s.fl + 4)
            if Mech.floorMoveBlocked(mover.sec, nextFloor) then
                mover.state = "lower"
            else
                s.fl = nextFloor
                if G.ticCount % 8 == 0 then Mech.sound("DSSTNMOV", mover.sec) end
                if s.fl >= mover.top then
                    table.remove(floorMovers, i)
                    Mech.sound("DSPSTOP", mover.sec)
                end
            end
        end
    end
    floorZ, P.floorZ = sectors[sectorAt(P.x, P.y)].fl, sectors[sectorAt(P.x, P.y)].fl
    G.viewz = floorZ + P.viewheight + P.viewbob
    for _, a in ipairs(actors) do
        if not a.projectile then a.z = sectors[sectorAt(a.x, a.y)].fl end
    end
end

function Mech.updateLightEffects()
    for _, e in ipairs(lightEffects) do
        local s = sectors[e.sec]
        local sp = s.sp
        if sp == 8 then
            s.li = s.li + e.dir * 8
            if s.li <= e.min then s.li, e.dir = e.min, 1
            elseif s.li >= e.max then s.li, e.dir = e.max, -1 end
        else
            e.timer = e.timer - 1
            if e.timer <= 0 then
                if sp == 1 then
                    e.bright = not e.bright
                    s.li, e.timer = e.bright and e.max or e.min, random(1, 64)
                elseif sp == 17 then
                    e.bright = not e.bright
                    s.li, e.timer = e.bright and e.max or max(0, e.max - 16), 4
                else
                    e.bright = not e.bright
                    s.li = e.bright and e.max or e.min
                    e.timer = e.bright and 5 or ((sp == 2 or sp == 13) and 15 or 35)
                end
            end
        end
    end
end

local function P_CrossSpecialLine(oldX, oldY, newX, newY)
    for _, L in ipairs(lines) do
        if L.sp == 36 or L.sp == 88 then
            local side0 = (L.x2 - L.x1) * (oldY - L.y1) - (L.y2 - L.y1) * (oldX - L.x1)
            local side1 = (L.x2 - L.x1) * (newY - L.y1) - (L.y2 - L.y1) * (newX - L.x1)
            if side0 < 0 and side1 >= 0 then
                local t = side0 / (side0 - side1)
                local hx, hy = oldX + (newX - oldX) * t, oldY + (newY - oldY) * t
                local dx, dy = L.x2 - L.x1, L.y2 - L.y1
                local u = ((hx - L.x1) * dx + (hy - L.y1) * dy) / (dx * dx + dy * dy)
                if u >= 0 and u <= 1 and (L.sp ~= 36 or not L.activated) then
                    if L.sp == 36 then L.activated = true end
                    Mech.startFloorMotion(L)
                end
            end
        end
    end
end

local function useLine()
    local dx, dy = cos(P.ang), sin(P.ang)
    local best, bestT, bestIndex
    for i, L in ipairs(lines) do
        if L.sp ~= 0 then
            local ex, ey = L.x2 - L.x1, L.y2 - L.y1
            local denom = dx * ey - dy * ex
            if abs(denom) > 1e-9 then
                local ax, ay = L.x1 - P.x, L.y1 - P.y
                local t = (ax * ey - ay * ex) / denom
                local s = (ax * dy - ay * dx) / denom
                if t > 0 and t < USE_RANGE and s >= 0 and s <= 1 and (not bestT or t < bestT) then
                    best, bestT, bestIndex = L, t, i
                end
            end
        end
    end
    if not best then return end
    local frontSide = (best.x2 - best.x1) * (P.y - best.y1) - (best.y2 - best.y1) * (P.x - best.x1) < 0
    if not frontSide then return end
    if best.sp == 1 or best.sp == 31 then
        Mech.openDoor(best.bs)
    elseif best.sp == 11 then
        for _, s in ipairs(segs) do
            if s.ld == bestIndex then
                for _, key in ipairs({ "mi", "up", "lo" }) do
                    local name = s[key]
                    if name and name:sub(1, 3) == "SW1" then
                        local alternate = "SW2" .. name:sub(4)
                        if texInfo[alternate] then s[key] = alternate end
                    end
                end
            end
        end
        G.over, G.exitT, G.exitTime = "exit", 70, G.ticCount
        play("DSSWTCHX")
    end
end

-- Bullet puffs, blood and monster drops live in one table to stay under Lua 5.1's 200 locals.
local Fx = {
    puff = { frames = { "PUFFA0", "PUFFB0", "PUFFC0", "PUFFD0" }, tics = 4, bright = true },
    blood = { frames = { "BLUDC0", "BLUDB0", "BLUDA0" }, tics = 8 },
}

function Fx.spawn(kind, x, y, z)
    local sec = sectors[sectorAt(x, y)]
    local fx = Fx[kind]
    local info = sprInfo[fx.frames[1]]
    z = max(sec.fl + 4, min(sec.ce - 4, z))
    actors[#actors + 1] = { fx = fx, x = x, y = y, hz = z, fxT = 0, sprite = fx.frames[1],
        z = info and z - info.to + info.h / 2 or z }
end

function Fx.update(a)
    a.fxT = a.fxT + 1
    local i = floor(a.fxT / a.fx.tics) + 1
    if i > #a.fx.frames then
        a.gone = true
        return
    end
    a.sprite = a.fx.frames[i]
    local info = sprInfo[a.sprite]
    if info then a.z = a.hz - info.to + info.h / 2 end
end

function Fx.drop(a)
    local sprite = a.mon.drop and thingSprite[a.mon.drop]
    if sprite then
        actors[#actors + 1] = { t = a.mon.drop, x = a.x, y = a.y, z = a.z, sprite = sprite, dropped = true }
    end
end

-- sx, sy: where the attack came from, for Doom's knockback (damage / 8 map units per tic).
local function damagePlayer(n, sx, sy)
    if G.over then return end
    n = floor(n * SKILLS[G.skill].hurt)
    if sx and (sx ~= P.x or sy ~= P.y) then
        local away = math.atan2 and math.atan2(P.y - sy, P.x - sx) or math.atan(P.y - sy, P.x - sx)
        P.momx, P.momy = P.momx + cos(away) * n / 8, P.momy + sin(away) * n / 8
    end
    if P.armor > 0 then
        local saved = floor(n / (P.armorType == 2 and 2 or 3))
        if saved >= P.armor then saved, P.armorType = P.armor, 0 end
        P.armor, n = P.armor - saved, n - saved
    end
    UI.faceHit(n, sx, sy)
    if sx then P.attX, P.attY = sx, sy end
    P.hp = P.hp - n
    G.hurt = min(100, G.hurt + n) -- Doom's damagecount: the red palette fades as it counts down
    if P.hp <= 0 then
        P.hp, G.over = 0, "dead"
        play("DSPLDETH")
    else
        play("DSPLPAIN")
    end
end

local function hitMonster(a, n)
    local wasAwake = a.awake
    a.hp, a.hit, a.awake = a.hp - n, 3, true
    if not wasAwake and a.hp > 0 then a.state, a.reactionT, a.justWoke = "chase", a.mon.reaction, true end
    if a.hp <= 0 then
        G.kills = G.kills + 1
        a.state, a.deathT, a.frame = "death", 0, a.mon.death[1]
        a.attackT, a.attackIndex = nil, nil
        Snd.mon(a, "die")
        Fx.drop(a)
    elseif random(256) <= a.mon.painChance then
        a.state, a.painT = "pain", 3
        a.attackT, a.attackIndex = nil, nil
        Snd.mon(a, "pain")
    end
end

-- Barrel code lives in one table: the main chunk is near Lua 5.1's limit of 200 locals.
local Barrel = { sound = "DSBAREXP" }

function Barrel.damage(a, n)
    if not a.barrel or a.exploding then return end
    a.hp = a.hp - n
    if a.hp <= 0 then
        a.exploding, a.explodeT, a.frame = true, 0, "A"
        for i = #solids, 1, -1 do
            if solids[i] == a then table.remove(solids, i) end
        end
    end
end

-- Doom P_RadiusAttack: box distance minus the target radius, line of sight required.
function Barrel.radiusAttack(x, y, damage)
    for _, t in ipairs(actors) do
        if (t.mon and t.hp > 0) or (t.barrel and not t.exploding) then
            local dist = max(max(abs(t.x - x), abs(t.y - y)) - (t.mon and 20 or 10), 0)
            local dmg = floor(damage - dist)
            if dmg > 0 and hasLOS(x, y, t.x, t.y) then
                if t.mon then hitMonster(t, dmg) else Barrel.damage(t, dmg) end
            end
        end
    end
    local dmg = floor(damage - max(max(abs(P.x - x), abs(P.y - y)) - RADIUS, 0))
    if dmg > 0 and hasLOS(x, y, P.x, P.y) then damagePlayer(dmg, x, y) end
end

function Barrel.update(a)
    if a.exploding then
        a.explodeT = a.explodeT + 1
        local t = a.explodeT
        a.frame = t < 5 and "A" or t < 10 and "B" or t < 15 and "C" or t < 25 and "D" or "E"
        if t == 5 then play(Barrel.sound, a.x, a.y) end
        if t == 15 then Barrel.radiusAttack(a.x, a.y, 128) end
        if t >= 35 then a.gone = true end
    else
        a.animT = a.animT + 1
        a.frame = floor(a.animT / 6) % 2 == 0 and "A" or "B"
    end
end

local function firePellet(spread, range, damage)
    local a = P.ang + spread
    local dx, dy = cos(a), sin(a)
    local wallT = min(range, rayWall(P.x, P.y, dx, dy))
    local best, bestT
    for _, m in ipairs(actors) do
        if m.mon and m.hp > 0 or m.barrel and not m.exploding then
            local rx, ry = m.x - P.x, m.y - P.y
            local along = rx * dx + ry * dy
            local lateral = abs(rx * dy - ry * dx)
            if along > 0 and along < wallT and lateral < (m.barrel and 12 or 20) and (not bestT or along < bestT) then
                best, bestT = m, along
            end
        end
    end
    if best then
        local hx, hy = P.x + dx * bestT, P.y + dy * bestT
        if best.mon then
            Fx.spawn("blood", hx, hy, G.viewz)
            hitMonster(best, damage)
        else
            Fx.spawn("puff", hx - dx * 4, hy - dy * 4, G.viewz)
            Barrel.damage(best, damage)
        end
    elseif wallT < range then
        Fx.spawn("puff", P.x + dx * (wallT - 4), P.y + dy * (wallT - 4), G.viewz)
    end
    return best ~= nil
end

local function alertNoise()
    local start = sectorAt(P.x, P.y)
    local queue, seen = { { start, 0 } }, { [start] = { true, false } }
    local head = 1
    while head <= #queue do
        local item = queue[head]
        local sec, blocked = item[1], item[2]
        head = head + 1
        for _, L in ipairs(lines) do
            if L.bs > 0 and (L.fs == sec or L.bs == sec) then
                local other = L.fs == sec and L.bs or L.fs
                local F, B = sectors[L.fs], sectors[L.bs]
                local open = min(F.ce, B.ce) - max(F.fl, B.fl)
                local crosses = floor(L.fl / 64) % 2 == 1
                local nextBlocked = blocked or crosses
                if open >= BODY_H and (not crosses or not blocked) then
                    seen[other] = seen[other] or {}
                    local slot = nextBlocked and 2 or 1
                    if not seen[other][slot] then
                        seen[other][slot] = true
                        queue[#queue + 1] = { other, nextBlocked }
                    end
                end
            end
        end
    end
    for _, a in ipairs(actors) do
        if a.mon and not a.awake and not a.ambush and a.hp > 0 and seen[sectorAt(a.x, a.y)] then
            a.awake, a.state, a.reactionT, a.justWoke = true, "chase", a.mon.reaction, true
            Snd.mon(a, "sight")
        end
    end
end

local function spawnFireball(a)
    local dx, dy = P.x - a.x, P.y - a.y
    local d = sqrt(dx * dx + dy * dy)
    if d < 1 then return end
    play("DSFIRSHT", a.x, a.y)
    actors[#actors + 1] = {
        projectile = true, x = a.x, y = a.y, z = a.z + 32,
        vx = dx / d, vy = dy / d, speed = SKILLS[G.skill].fast and 20 or 10, sprite = "BAL1A0", flightT = 0,
    }
end

-- Attack button for tests and the mouse: starts an attack when the weapon is ready (see WEAPONS.update).
local function fire()
    if G.over or P.wstate ~= "ready" or P.pending then return end
    WEAPONS.fireWeapon()
end

local PICKUPS = {
    [2007] = function(d) if P.bullets >= 200 then return false end P.bullets = min(200, P.bullets + (d and 5 or 10) * SKILLS[G.skill].ammo) return "Picked up a clip." end,
    [2048] = function() if P.bullets >= 200 then return false end P.bullets = min(200, P.bullets + 50 * SKILLS[G.skill].ammo) return "Picked up a box of bullets." end,
    [2008] = function() if P.shells >= 50 then return false end P.shells = min(50, P.shells + 4 * SKILLS[G.skill].ammo) return "Picked up 4 shotgun shells." end,
    [2049] = function() if P.shells >= 50 then return false end P.shells = min(50, P.shells + 20 * SKILLS[G.skill].ammo) return "Picked up a box of shotgun shells." end,
    [2011] = function() if P.hp >= 100 then return false end P.hp = min(100, P.hp + 10) return "Picked up a stimpack." end,
    [2012] = function()
        if P.hp >= 100 then return false end
        local needy = P.hp < 25
        P.hp = min(100, P.hp + 25)
        return needy and "Picked up a medikit that you REALLY need!" or "Picked up a medikit."
    end,
    [2014] = function() if P.hp >= 200 then return false end P.hp = min(200, P.hp + 1) return "Picked up a health bonus." end,
    [2015] = function() if P.armor >= 200 then return false end P.armor = min(200, P.armor + 1) if P.armorType == 0 then P.armorType = 1 end return "Picked up an armor bonus." end,
    [2018] = function() if P.armor >= 100 then return false end P.armor, P.armorType = 100, 1 return "Picked up the armor." end,
    [2019] = function() if P.armor >= 200 then return false end P.armor, P.armorType = 200, 2 return "Picked up the MegaArmor!" end,
    [2001] = function(d) P.owned[3] = true P.shells = min(50, P.shells + (d and 4 or 8) * SKILLS[G.skill].ammo) P.pending, P.faceKind, P.faceCount = 3, "grin", 70 return "You got the shotgun!" end,
    [2002] = function(d) P.owned[4] = true P.bullets = min(200, P.bullets + (d and 10 or 20) * SKILLS[G.skill].ammo) P.pending, P.faceKind, P.faceCount = 4, "grin", 70 return "You got the chaingun!" end,
}

local WALK_FRAMES = { "A", "B", "C", "D" }

local MOVE_DIRS = {
    { 1, 0 }, { 0.7071, 0.7071 }, { 0, 1 }, { -0.7071, 0.7071 },
    { -1, 0 }, { -0.7071, -0.7071 }, { 0, -1 }, { 0.7071, -0.7071 },
}

local function beginMonsterAttack(a)
    a.state, a.attackElapsed, a.attackIndex, a.attackFired = "attack", 0, 1, false
    a.frame = a.mon.attack[1][1]
end

local function monsterHitscan(a, pellets)
    local dx, dy = P.x - a.x, P.y - a.y
    local d = sqrt(dx * dx + dy * dy)
    if d < 1 then return end
    local aim = math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)
    for _ = 1, pellets do
        -- A_PosAttack/A_SPosAttack: random angle error up to about 22 degrees.
        local angle = aim + (random(0, 255) - random(0, 255)) * (2 * pi / 4096)
        local ux, uy = cos(angle), sin(angle)
        local along = dx * ux + dy * uy
        local lateral = abs(dx * uy - dy * ux)
        if along > 0 and along < rayWall(a.x, a.y, ux, uy) and lateral < RADIUS then
            damagePlayer(3 * random(1, 5), a.x, a.y)
        end
    end
    play(pellets > 1 and "DSSHOTGN" or "DSPISTOL", a.x, a.y)
end

local function explodeProjectile(a)
    a.state, a.explodeT, a.sprite = "explode", 0, "BAL1C0"
    play("DSFIRXPL", a.x, a.y)
end

local function updateProjectiles()
    for _, a in ipairs(actors) do
        if a.projectile and not a.gone then
            if a.state == "explode" then
                a.explodeT = a.explodeT + 1
                if a.explodeT >= 18 then
                    a.gone = true
                else
                    a.sprite = "BAL1" .. (a.explodeT < 6 and "C0" or (a.explodeT < 12 and "D0" or "E0"))
                end
            else
                local oldX, oldY = a.x, a.y
                local dx, dy = a.vx * a.speed, a.vy * a.speed
                local wallT = rayWall(oldX, oldY, a.vx, a.vy)
                local along = (P.x - oldX) * a.vx + (P.y - oldY) * a.vy
                local lateral = abs((P.x - oldX) * a.vy - (P.y - oldY) * a.vx)
                local playerHit = along >= 0 and along <= a.speed and along < wallT and lateral <= 22
                local barrel, barrelAlong
                for _, b in ipairs(actors) do
                    if b.barrel and not b.exploding then
                        local bAlong = (b.x - oldX) * a.vx + (b.y - oldY) * a.vy
                        local bLateral = abs((b.x - oldX) * a.vy - (b.y - oldY) * a.vx)
                        if bAlong >= 0 and bAlong <= a.speed and bAlong < wallT and bLateral <= 16
                            and (not barrelAlong or bAlong < barrelAlong) then
                            barrel, barrelAlong = b, bAlong
                        end
                    end
                end
                if barrel and (not playerHit or barrelAlong < along) then
                    a.x, a.y = oldX + a.vx * barrelAlong, oldY + a.vy * barrelAlong
                    Barrel.damage(barrel, 3 * random(1, 8))
                    explodeProjectile(a)
                elseif playerHit then
                    a.x, a.y = oldX + a.vx * along, oldY + a.vy * along
                    damagePlayer(3 * random(1, 8), a.x, a.y)
                    explodeProjectile(a)
                elseif wallT <= a.speed then
                    a.x, a.y = oldX + a.vx * wallT, oldY + a.vy * wallT
                    explodeProjectile(a)
                else
                    a.x, a.y = oldX + dx, oldY + dy
                    a.flightT = a.flightT + 1
                    a.sprite = a.flightT % 2 == 0 and "BAL1A0" or "BAL1B0"
                end
            end
        end
    end
end

local function updateMonsterAttack(a)
    a.attackElapsed = a.attackElapsed + 1
    local elapsed, index = a.attackElapsed, 1
    while index <= #a.mon.attack and elapsed >= a.mon.attack[index][2] do
        elapsed = elapsed - a.mon.attack[index][2]
        index = index + 1
    end
    if index > #a.mon.attack then
        a.state, a.attackElapsed, a.attackIndex = "chase", nil, nil
        a.cd = 0
        return
    end
    a.attackIndex, a.frame = index, a.mon.attack[index][1]
    if index == 2 and not a.attackFired then
        a.attackFired = true
        local dx, dy = P.x - a.x, P.y - a.y
        local d = sqrt(dx * dx + dy * dy)
        if a.t == 3001 then
            if d <= 64 then
                play("DSCLAW", a.x, a.y)
                if hasLOS(a.x, a.y, P.x, P.y) then damagePlayer(3 * random(1, 8), a.x, a.y) end
            else
                spawnFireball(a)
            end
        else
            monsterHitscan(a, a.t == 9 and 3 or 1)
        end
    end
end

local function canMonsterStep(a, x, y, floorNow)
    local px, py = P.x - x, P.y - y
    if px * px + py * py < (20 + RADIUS) * (20 + RADIUS) then return false end
    return canMove(x, y, floorNow, 20) and not blockedBySolid(x, y, 20, a)
end

local function moveMonster(a, dx, dy, d)
    local desired = floor((math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)) / (pi / 4) + 0.5) % 8 + 1
    if a.moveCount <= 0 or random(256) == 1 then
        a.moveDir, a.moveCount = desired, random(0, 15)
    end
    local dir = MOVE_DIRS[a.moveDir]
    local floorNow = sectors[sectorAt(a.x, a.y)].fl
    local nx, ny = a.x + dir[1] * a.mon.speed, a.y + dir[2] * a.mon.speed
    if not canMonsterStep(a, nx, ny, floorNow) then
        Mech.monsterUse(a, nx, ny)
        local moved = false
        for offset = 1, 7 do
            local candidate = (desired + offset - 1) % 8 + 1
            local v = MOVE_DIRS[candidate]
            nx, ny = a.x + v[1] * a.mon.speed, a.y + v[2] * a.mon.speed
            if canMonsterStep(a, nx, ny, floorNow) then
                a.moveDir, moved = candidate, true
                break
            end
        end
        if not moved then a.moveCount = 0 return false end
    end
    a.x, a.y = nx, ny
    a.z = sectors[sectorAt(a.x, a.y)].fl
    a.moveCount = a.moveCount - 1
    a.walkT = a.walkT + 1
    a.frame = WALK_FRAMES[a.walkT % #WALK_FRAMES + 1]
    return true
end

local function updateActors()
    for _, a in ipairs(actors) do
        if a.hit and a.hit > 0 then a.hit = a.hit - 1 end
        if a.barrel then
            Barrel.update(a)
        elseif a.fx then
            Fx.update(a)
        elseif a.mon then
            local justWoke = a.justWoke
            a.justWoke = nil
            if a.state == "death" then
                a.deathT = a.deathT + 1
                a.frame = a.mon.death[min(#a.mon.death, floor(a.deathT / 5) + 1)]
            elseif a.state == "pain" then
                a.frame, a.painT = a.mon.prefix == "TROO" and "H" or "G", a.painT - 1
                if a.painT <= 0 then a.state = "chase" end
            elseif a.state == "attack" then
                updateMonsterAttack(a)
            elseif a.hp > 0 then
                local dx, dy = P.x - a.x, P.y - a.y
                local d = sqrt(dx * dx + dy * dy)
                local los = d < 2000 and hasLOS(a.x, a.y, P.x, P.y)
                if not a.awake then
                    a.look = a.look + 1
                    local facing = math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)
                    local delta = abs((facing - a.facing + pi) % (2 * pi) - pi)
                    if a.look >= 4 then
                        a.look = 0
                        if los and (d <= 128 or delta <= pi / 2) then
                            a.awake, a.state, a.reactionT = true, "chase", a.mon.reaction
                            justWoke = true
                            Snd.mon(a, "sight")
                        end
                    end
                end
                if a.awake and a.state == "chase" then
                    if a.cd > 0 then a.cd = a.cd - 1 end
                    a.chaseT = (a.chaseT or 0) - 1
                    local step = a.chaseT <= 0 -- A_Chase runs once per walk state, not every tic
                    if step then a.chaseT = a.mon.chaseTics end
                    if step and random(0, 255) < 3 then Snd.mon(a, "active") end
                    if step and a.reactionT > 0 and not justWoke then a.reactionT = a.reactionT - 1 end
                    local facing = math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)
                    if d > 0 then a.facing = facing end
                    local melee = a.mon.melee and d <= 60
                    if step and los and melee then
                        beginMonsterAttack(a)
                    elseif step and a.reactionT <= 0 and los and (a.moveCount <= 0 or SKILLS[G.skill].fast) then
                        -- P_CheckMissileRange: far targets are attacked less often, and monsters without a melee attack shoot from nearer.
                        local dist = min(d - 64 - (a.mon.melee and 0 or 128), 200)
                        if random(0, 255) >= dist then beginMonsterAttack(a) end
                    end
                    if a.state == "chase" and step then
                        if d > 0 then moveMonster(a, dx, dy, d) else a.frame = "A" end
                    end
                end
            end
        elseif not a.projectile and not a.gone and not a.r then
            local dx, dy = P.x - a.x, P.y - a.y
            if dx * dx + dy * dy < 900 then
                local pick = PICKUPS[a.t]
                if pick then
                    local what = pick(a.dropped)
                    if what then
                        a.gone = true
                        if not a.dropped then G.itemsFound = G.itemsFound + 1 end
                        setMessage(what)
                        play((a.t == 2001 or a.t == 2002) and "DSWPNUP" or "DSITEMUP")
                        P.bonus = P.bonus + 6 -- BONUSADD: the yellow pickup flash
                    end
                end
            end
        end
    end
    for i = #actors, 1, -1 do
        if actors[i].fx and actors[i].gone then table.remove(actors, i) end
    end
    local sec = sectors[sectorAt(P.x, P.y)]
    if sec.sp == 7 or sec.sp == 5 or sec.sp == 16 or sec.sp == 4 then
        nukeT = nukeT + 1
        if nukeT >= 32 then
            nukeT = 0
            damagePlayer(sec.sp == 7 and 5 or (sec.sp == 5 and 10 or 20))
        end
    else
        nukeT = 0
    end
end

local function updateSecrets()
    local sec = sectorAt(P.x, P.y)
    if sectors[sec].sp == 9 and not secretSeen[sec] then
        secretSeen[sec] = true
        G.secretsFound = G.secretsFound + 1
        setMessage("A secret is revealed!")
    end
end

local function updatePlayer()
    local running = keys.SHIFT or keys.LSHIFT
    local turn = ((keys.LEFT or keys.Q) and 1 or 0) - ((keys.RIGHT or keys.E) and 1 or 0)
    if turn ~= 0 then
        P.turnheld = P.turnheld + 1
        local angleturn = P.turnheld <= 6 and 640 or 1280
        if running then angleturn = angleturn * 2 end
        P.ang = P.ang + turn * angleturn * (2 * pi / 65536)
    else
        P.turnheld = 0
    end
    -- G_BuildTiccmd's mouse turn: angleturn -= mousex * 8, where mousex is the motion scaled by
    -- (sensitivity + 5) / 10. WoW reports cursor motion in frame pixels, counted here as MOUSE_MICKEYS each.
    if P.mousex ~= 0 then
        P.ang = P.ang - P.mousex * MOUSE_MICKEYS * (G.mouse + 5) / 10 * 8 * (2 * pi / 65536)
        P.mousex = 0
    end
    P.ang = P.ang % (2 * pi)
    P.angle = floor(P.ang * BAM / (2 * pi)) % BAM

    local fwd = ((keys.W or keys.UP) and 1 or 0) - ((keys.S or keys.DOWN) and 1 or 0)
    local str = (keys.D and 1 or 0) - (keys.A and 1 or 0)
    local moveScale = running and 2 or 1
    local forwardmove = fwd * 25 * moveScale
    local sidemove = str * (running and 40 or 24)
    local thrust = 2048 / 65536
    local dirx, diry = cos(P.ang), sin(P.ang)
    local sideX, sideY = cos(P.ang - pi / 2), sin(P.ang - pi / 2)
    P.momx = P.momx + (forwardmove * dirx + sidemove * sideX) * thrust
    P.momy = P.momy + (forwardmove * diry + sidemove * sideY) * thrust
    P.momx, P.momy = max(-MAXMOVE, min(MAXMOVE, P.momx)), max(-MAXMOVE, min(MAXMOVE, P.momy))

    local function canOccupy(x, y, fromFloor)
        local nextFloor = sectors[sectorAt(x, y)].fl
        if nextFloor - fromFloor > STEP_H then return false, nextFloor end
        if not canMove(x, y, fromFloor, RADIUS) or blockedBySolid(x, y, RADIUS, P) then
            return false, nextFloor
        end
        return true, nextFloor
    end

    local currentFloor = sectors[sectorAt(P.x, P.y)].fl
    floorZ, P.floorZ = currentFloor, currentFloor
    local steps = max(abs(P.momx), abs(P.momy)) > MAXMOVE / 2 and 2 or 1
    local dx, dy = P.momx / steps, P.momy / steps
    for _ = 1, steps do
        local moved, nextFloor = canOccupy(P.x + dx, P.y + dy, floorZ)
        if moved then
            P.x, P.y = P.x + dx, P.y + dy
        else
            local movedX, floorX = canOccupy(P.x + dx, P.y, floorZ)
            if movedX then P.x = P.x + dx else P.momx = 0 end
            local movedY, floorY = canOccupy(P.x, P.y + dy, floorZ)
            if movedY then P.y = P.y + dy else P.momy = 0 end
            nextFloor = movedY and floorY or (movedX and floorX or floorZ)
        end
        if nextFloor > floorZ then
            P.viewheight = max(20, P.viewheight - (nextFloor - floorZ))
            P.deltaviewheight = max(1, (EYE - P.viewheight) / 4)
        end
        floorZ, P.floorZ = sectors[sectorAt(P.x, P.y)].fl, sectors[sectorAt(P.x, P.y)].fl
    end
    if fwd == 0 and str == 0 and P.momx * P.momx + P.momy * P.momy < STOPSPEED * STOPSPEED then
        P.momx, P.momy = 0, 0
    else
        P.momx, P.momy = P.momx * FRICTION, P.momy * FRICTION
    end
    if P.viewheight < EYE then
        P.deltaviewheight = max(1, (EYE - P.viewheight) / 4)
        P.viewheight = min(EYE, P.viewheight + P.deltaviewheight)
    else
        P.viewheight, P.deltaviewheight = EYE, 0
    end
    P.bob = min(16, (P.momx * P.momx + P.momy * P.momy) / 4) -- MAXBOB is 16 units
    P.viewbob = sin(G.ticCount * (2 * pi / 20)) * P.bob / 2
    G.viewz = floorZ + P.viewheight + P.viewbob
end

-- Weapon sprite logic like Doom's p_pspr.c: states with tic counts and actions, run once per tic.
function WEAPONS.ammoOk()
    local w = WEAPONS[P.weapon]
    if not w.ammo or (w.ammo == "bullets" and P.bullets or P.shells) > 0 then return true end
    -- Out of ammo: switch to the best weapon that still has some.
    if P.owned[4] and P.bullets > 0 then P.pending = 4
    elseif P.owned[3] and P.shells > 0 then P.pending = 3
    elseif P.bullets > 0 then P.pending = 2
    else P.pending = 1 end
    if P.pending == P.weapon then P.pending = nil end
    return false
end

function WEAPONS.fireWeapon()
    if WEAPONS.ammoOk() then
        alertNoise()
        WEAPONS.enter(1)
    end
end

-- A_FirePistol, A_FireShotgun, A_FireCGun and A_Punch.
function WEAPONS.shoot(w, shot)
    local scatter = (2 * pi / 16384)
    if w.melee then
        if firePellet((random(0, 255) - random(0, 255)) * scatter, 64, 2 * random(1, 10)) then play(w.sound) end
        return
    end
    if (w.ammo == "bullets" and P.bullets or P.shells) <= 0 then return end
    play(w.sound)
    if w.ammo == "bullets" then P.bullets = P.bullets - 1 else P.shells = P.shells - 1 end
    local seq = w.flash[shot or 1]
    P.fseq, P.fi, P.ftics, Light.extra = seq, 1, seq[1][2], seq[1][3]
    for _ = 1, w.pellets do
        -- P_GunShot: shotgun pellets and refired shots stray up to about 5.6 degrees.
        local spread = 0
        if w.pellets > 1 or P.refire > 0 then spread = (random(0, 255) - random(0, 255)) * scatter end
        firePellet(spread, 2048, 5 * random(1, 3))
    end
end

-- Enters attack state i and runs its action; zero-tic states fall through in the same tic.
function WEAPONS.enter(i)
    local w = WEAPONS[P.weapon]
    P.wstate = "attack"
    while true do
        local st = w.attack[i]
        if not st then
            P.wstate, P.wi = "ready", nil
            WEAPONS.ready()
            return
        end
        P.wi, P.wtics = i, st[2]
        local restart = false
        if st[3] == "fire" then
            WEAPONS.shoot(w, st[4])
        elseif st[3] == "refire" then -- A_ReFire
            if keys.SPACE and not P.pending and P.hp > 0 then
                P.refire = P.refire + 1
                if WEAPONS.ammoOk() then
                    alertNoise()
                    restart = true
                end
            else
                P.refire = 0
                WEAPONS.ammoOk()
            end
        end
        if restart then i = 1
        elseif P.wtics > 0 then return
        else i = i + 1 end
    end
end

-- A_WeaponReady: start lowering for a pending switch or death, fire on the attack button, else bob.
function WEAPONS.ready()
    if P.pending == P.weapon then P.pending = nil end
    if P.pending or P.hp <= 0 then
        P.wstate = "lower"
        WEAPONS.lower()
        return
    end
    if keys.SPACE and not G.over then
        WEAPONS.fireWeapon()
        if P.wstate == "attack" then return end
    end
    local th = (G.ticCount % 64) * (2 * pi / 64)
    P.wsx = 1 + P.bob * cos(th)
    P.wsy = 32 + P.bob * sin(th % pi)
    P.wy = P.wsy - 32
end

-- A_Lower and A_Raise move the weapon 6 pixels per tic between y 32 and 128.
function WEAPONS.lower()
    P.wsy = P.wsy + 6
    if P.wsy < 128 then
        P.wy = P.wsy - 32
        return
    end
    P.wsy, P.wy = 128, 96
    if P.hp <= 0 then return end
    P.weapon, P.pending = P.pending or P.weapon, nil
    P.wstate = "raise"
    WEAPONS.raise()
end

function WEAPONS.raise()
    P.wsy = P.wsy - 6
    if P.wsy > 32 then
        P.wy = P.wsy - 32
        return
    end
    P.wsy, P.wy, P.wstate = 32, 0, "ready"
    WEAPONS.ready()
end

function WEAPONS.update()
    if P.wstate == "attack" then
        P.wtics = P.wtics - 1
        if P.wtics <= 0 then WEAPONS.enter(P.wi + 1) end
    elseif P.wstate == "ready" then
        WEAPONS.ready()
    elseif P.wstate == "lower" then
        WEAPONS.lower()
    else
        WEAPONS.raise()
    end
    if P.fseq then -- the muzzle flash sprite and its extra light
        P.ftics = P.ftics - 1
        if P.ftics <= 0 then
            P.fi = P.fi + 1
            local st = P.fseq[P.fi]
            if st then
                P.ftics, Light.extra = st[2], st[3]
            else
                P.fseq, Light.extra = nil, 0
            end
        end
    end
end

local function tick()
    G.ticCount = G.ticCount + 1
    G.gameTime = G.ticCount * TIC_TIME
    G.hurt = max(0, G.hurt - 1)
    P.bonus = max(0, P.bonus - 1)
    G.msgT = max(0, G.msgT - 1)
    faceT = faceT - 1
    if faceT <= 0 then faceT, G.faceFrame = 17, random(0, 2) end
    UI.faceTick()
    Mech.updateDoors()
    Mech.updateLightEffects()
    Mech.updateFloorMovers()
    if G.over then
        if G.over == "exit" then
            G.exitT = G.exitT - 1
            if G.exitT <= 0 then G.over = "complete" end
        end
        if G.over == "dead" then UI.deathTic() end
        return
    end
    local oldX, oldY = P.x, P.y
    updatePlayer()
    WEAPONS.update()
    P_CrossSpecialLine(oldX, oldY, P.x, P.y)
    updateSecrets()
    updateProjectiles()
    updateActors()
end

local function update(dt)
    if UI.paused then return end
    updateAccumulator = updateAccumulator + max(0, dt or 0)
    local count = 0
    while updateAccumulator >= TIC_TIME and count < 5 do
        updateAccumulator = updateAccumulator - TIC_TIME
        tick()
        count = count + 1
    end
end

-- P_DeathThink: the view sinks to the floor, the weapon drops, and the player turns toward the killer.
function UI.deathTic()
    WEAPONS.update()
    P.viewheight = max(6, P.viewheight - 1)
    G.viewz = floorZ + P.viewheight
    if P.attX then
        local want = math.atan2 and math.atan2(P.attY - P.y, P.attX - P.x) or math.atan(P.attY - P.y, P.attX - P.x)
        local diff = (want - P.ang + pi) % (2 * pi) - pi
        local step = 5 * pi / 180
        P.ang = abs(diff) < step and want or P.ang + (diff > 0 and step or -step)
        P.ang = P.ang % (2 * pi)
        P.angle = floor(P.ang * BAM / (2 * pi)) % BAM
    end
end

reset()

local function countLevelTotals()
    G.killsTotal, G.itemsTotal, G.secretsTotal = 0, 0, 0
    for _, a in ipairs(actors) do
        if a.mon then G.killsTotal = G.killsTotal + 1
        elseif PICKUPS[a.t] then G.itemsTotal = G.itemsTotal + 1 end
    end
    for _, s in ipairs(sectors) do
        if s.sp == 9 then G.secretsTotal = G.secretsTotal + 1 end
    end
end

countLevelTotals()

ns.Game = { reset = reset, countLevelTotals = countLevelTotals, update = update, tick = tick, useLine = useLine,
    fire = fire, damagePlayer = damagePlayer, mouseMove = mouseMove, crossSpecialLine = P_CrossSpecialLine, Fx = Fx,
    WEAPONS = WEAPONS, SKILLS = SKILLS }
