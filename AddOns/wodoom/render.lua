-- WoDoom renderer: the game window, texture pools, the per-column BSP walk for walls, row quads for
-- floors and ceilings, sprites, screen patches, the status bar and the palette flash. The 3D view's
-- geometry (column count, size and position on screen) is local to this file and changes at runtime.

local ADDON, ns = ...
local level, assets = ns.level, ns.assets

local floor, ceil, sin, cos, sqrt, min, max, pi =
    math.floor, math.ceil, math.sin, math.cos, math.sqrt, math.min, math.max, math.pi

local C = ns.C
local SW, SH, FX, FY, FRAME_W, FRAME_H, FAR, NEAR = C.SW, C.SH, C.FX, C.FY, C.FRAME_W, C.FRAME_H, C.FAR, C.NEAR
local SBARHEIGHT = 32

-- The 3D view, in Doom screen pixels: VX, VY is its top-left corner, VW x VIEWH its size, CX, CY its centre
-- and SCALE the projection (half the width, for a 90 degree field of view). Screen size 10 is the whole
-- 320x168 above the status bar. DETAIL is the column count across the full width (160 low, 320 high);
-- COLS is how many of them a smaller view needs, so a column is always COLW = SW / DETAIL pixels wide.
local VX, VY, VW, VIEWH, CX, CY = 0, 0, 320, 168, 160, 84
local SCALE = 160
local DETAIL, COLS, COLW = 160, 160, 2
local screenSize = 10

local sectors, segs, ssectors, nodes = level.sectors, level.segs, level.ssectors, level.nodes
local ROOT = level.root
local texInfo, sprInfo, flatInfo = assets.tex, assets.spr, assets.flats
local flatIdx = ns.flatIdx
local Light, UI, P, G, actors = ns.Light, ns.UI, ns.P, ns.G, ns.actors
local sectorAt = ns.sectorAt
local WEAPONS = ns.Game.WEAPONS
-- Copied from G at the start of each frame: the hot loops read them as upvalues.
local viewz, gameTime = 0, 0

local ANIM_SEQ = { "NUKAGE1", "NUKAGE2", "NUKAGE3" }
local ANIM_POS = { NUKAGE1 = 0, NUKAGE2 = 1, NUKAGE3 = 2 }

local function currentFlat(name)
    local pos = ANIM_POS[name]
    if pos then return ANIM_SEQ[(pos + floor(gameTime * 35 / 8)) % 3 + 1] end
    return name
end

-- Renderer: per-column BSP ray traversal ---------------------------------------------------------
local view = CreateFrame("Frame", "WoDoomFrame", UIParent)
view:SetSize(FRAME_W, FRAME_H)
view:SetPoint("CENTER")
view:SetFrameStrata("DIALOG")
view:SetClampedToScreen(true)
view:SetClipsChildren(true)
view:EnableKeyboard(true)
view:EnableMouse(true)
view:Hide()
tinsert(UISpecialFrames, "WoDoomFrame")

local backdrop = view:CreateTexture(nil, "BACKGROUND")
backdrop:SetAllPoints()
backdrop:SetColorTexture(0, 0, 0, 1)

-- Texture pools keyed by art, so each strip texture keeps the same image forever.
local pools = {}
local function acquire(key, path, layer, sub, wrap)
    local p = pools[key]
    if not p then
        p = { n = 0, last = 0 }
        pools[key] = p
    end
    local n = p.n + 1
    p.n = n
    local t = p[n]
    if not t then
        t = view:CreateTexture(nil, layer, nil, sub)
        if path then t:SetTexture(path, wrap or "CLAMP", wrap or "CLAMP", "NEAREST") else t:SetColorTexture(1, 1, 1, 1) end
        t.on = true
        p[n] = t
    elseif not t.on then
        t.on = true
        t:Show()
    end
    return t
end

local function releaseUnused()
    for _, p in pairs(pools) do
        for i = p.n + 1, p.last do
            local t = p[i]
            if t.on then
                t.on = false
                t:Hide()
            end
        end
        p.last, p.n = p.n, 0
    end
end

local Px, Py, Dx, Dy
local viewX, viewY
local top, bot, col, colDone
local zbuf = {}
local maskT = {} -- depth of a masked middle texture (a fence) in each column, for sprite layering
-- Per column, the open window (top/bottom) left after each portal, nearest first, for sprite clipping.
local MAXCLIP = 12
local clipN, clipT, clipTop, clipBot = {}, {}, {}, {}
-- Walls, floors and sprites are shaded by Light (defined near the top).
local function emitFlat(y0, y1, r, g, b)
    local Y0, Y1 = floor((VY + y0) * FY + 0.5), floor((VY + y1) * FY + 0.5)
    if Y1 <= Y0 then return end
    local t = acquire("F", nil, "ARTWORK", 0)
    t:SetPoint("TOPLEFT", (VX + col * COLW) * FX, -Y0)
    t:SetSize(COLW * FX, Y1 - Y0)
    t:SetVertexColor(r, g, b)
end

-- The sky: 256 texels per 90 degrees across, so one column shows 256 / COLS of them. Down the screen
-- Doom draws it at the full-screen scale whatever the view size (texturemid 100, step SW / VW per row).
local function emitSky(y0, y1)
    local Y0, Y1 = floor((VY + y0) * FY + 0.5), floor((VY + y1) * FY + 0.5)
    if Y1 <= Y0 then return end
    local info = texInfo.SKY1
    local t = acquire(info.key, info.path, "ARTWORK", 0, "REPEAT")
    local a = math.atan2 and math.atan2(Dy, Dx) or math.atan(Dy, Dx)
    local u0 = a / (2 * pi) * 4
    local step = SW / VW
    t:SetTexCoord(u0, u0 + 1 / COLS, (100 + (y0 - CY) * step) / 128, (100 + (y1 - CY) * step) / 128)
    t:SetPoint("TOPLEFT", (VX + col * COLW) * FX, -Y0)
    t:SetSize(COLW * FX, Y1 - Y0)
    t:SetVertexColor(1, 1, 1)
end

-- Floors and ceilings: each column marks the rows it shows of a plane (height, flat, light);
-- afterwards every row run becomes one quad whose texcoords follow the view rays.
local PLANE_CELLS = VIEWH * COLS
local rowPlane, planes, planeOf, nPlanes = {}, {}, {}, 0
for i = 1, PLANE_CELLS do rowPlane[i] = 0 end
local viewDirX, viewDirY, viewRX, viewRY = 1, 0, 0, -1
-- Recomputes the view from DETAIL and screenSize, like Doom's R_ExecuteSetViewSize.
local function layoutView()
    for i = 1, PLANE_CELLS do rowPlane[i] = nil end
    if screenSize >= 11 then
        VW, VIEWH = SW, SH
    else
        VW, VIEWH = screenSize * 32, floor(screenSize * 168 / 10 / 8) * 8
    end
    VX = (SW - VW) / 2
    VY = VW == SW and 0 or floor((SH - SBARHEIGHT - VIEWH) / 2)
    CX, CY, SCALE = VW / 2, VIEWH / 2, VW / 2
    COLW = SW / DETAIL
    COLS = floor(VW / COLW + 0.5)
    PLANE_CELLS = VIEWH * COLS
    for i = 1, PLANE_CELLS do rowPlane[i] = 0 end
end

local function setColumnCount(n)
    if n ~= 160 and n ~= 320 then return false end
    if n ~= DETAIL then
        DETAIL = n
        layoutView()
    end
    return true
end

-- Doom's screen size option: 3 to 9 shrink the view inside a tiled border, 10 fills the space above the
-- status bar, 11 drops the status bar too.
local function setViewSize(n)
    n = max(3, min(11, floor(tonumber(n) or 10)))
    if n ~= screenSize then
        screenSize = n
        layoutView()
    end
    return screenSize
end

function Light.apply(preset)
    Light.chunk, Light.maxRegions = preset.chunk, preset.regions
    setColumnCount(preset.cols)
end

local function markPlane(h, flat, light, y0, y1)
    local key = ((flatIdx[flat] or 0) * 8192 + floor(h + 0.5) + 4096) * 256 + light
    local id = planeOf[key]
    if not id then
        nPlanes = nPlanes + 1
        id = nPlanes
        planeOf[key] = id
        local p = planes[id]
        if not p then
            p = {}
            planes[id] = p
        end
        p.h, p.flat, p.li = h, flat, light
    end
    local r0 = floor(y0)
    if r0 < 0 then r0 = 0 end
    local r1 = ceil(y1) - 1
    if r1 > VIEWH - 1 then r1 = VIEWH - 1 end
    local idx = col + 1 + r0 * COLS
    for _ = r0, r1 do
        rowPlane[idx] = id
        idx = idx + COLS
    end
end

local function emitPlaneRun(id, r, c0, c1)
    local p = planes[id]
    local dyT, dyB = r - CY, r + 1 - CY
    if dyT * dyB <= 0 then return end
    local info = flatInfo[currentFlat(p.flat)]
    if not info or not info.path then return end
    local dz = viewz - p.h
    local tT, tB, tC = dz * SCALE / dyT, dz * SCALE / dyB, dz * SCALE / (r + 0.5 - CY)
    local Y0, Y1 = floor((VY + r) * FY + 0.5), floor((VY + r + 1) * FY + 0.5)
    -- dos preset: split the row so the light can change with distance across it.
    local chunk = Light.chunk > 0 and max(1, floor(Light.chunk / COLW)) or (c1 - c0 + 1)
    for a = c0, c1, chunk do
        local b = min(c1, a + chunk - 1)
        local xl, xr = (a * COLW - CX) / CX, ((b + 1) * COLW - CX) / CX
        local dxl, dyl = viewDirX + viewRX * xl, viewDirY + viewRY * xl
        local dxr, dyr = viewDirX + viewRX * xr, viewDirY + viewRY * xr
        local t = acquire(info.key, info.path, "ARTWORK", 0, "REPEAT")
        t:SetTexCoord((Px + dxl * tT) / 64, -(Py + dyl * tT) / 64, (Px + dxl * tB) / 64, -(Py + dyl * tB) / 64,
            (Px + dxr * tT) / 64, -(Py + dyr * tT) / 64, (Px + dxr * tB) / 64, -(Py + dyr * tB) / 64)
        t:SetPoint("TOPLEFT", (VX + a * COLW) * FX, -Y0)
        t:SetSize((b - a + 1) * COLW * FX, Y1 - Y0)
        local xc = ((a + b + 1) * COLW / 2 - CX) / CX
        local g = Light.span(p.li, tC * sqrt(1 + xc * xc))
        t:SetVertexColor(g[1], g[2], g[3])
    end
end

local function flushPlanes()
    for r = 0, VIEWH - 1 do
        local base = r * COLS
        local c = 0
        while c < COLS do
            local id = rowPlane[base + c + 1]
            if id == 0 then
                c = c + 1
            else
                local c1 = c
                while c1 + 1 < COLS and rowPlane[base + c1 + 2] == id do c1 = c1 + 1 end
                emitPlaneRun(id, r, c, c1)
                c = c1 + 1
            end
        end
    end
end

local function emitWall(y0, y1, name, colU, texTopZ, k, g, sub)
    local Y0, Y1 = floor((VY + y0) * FY + 0.5), floor((VY + y1) * FY + 0.5)
    if Y1 <= Y0 then return end
    local info = texInfo[name]
    if not info then
        emitFlat(y0, y1, 0.3 * g[1], 0.3 * g[2], 0.3 * g[3])
        return
    end
    local z0, z1 = viewz + (CY - y0) / k, viewz + (CY - y1) / k
    local u0 = (floor(colU) % info.w) / info.w
    local t = acquire(info.key, info.path, "ARTWORK", sub or 1, "REPEAT")
    t:SetTexCoord(u0, u0 + 1 / info.w, (texTopZ - z0) / info.h, (texTopZ - z1) / info.h)
    t:SetPoint("TOPLEFT", (VX + col * COLW) * FX, -Y0)
    t:SetSize(COLW * FX, Y1 - Y0)
    t:SetVertexColor(g[1], g[2], g[3])
end

local function texHeight(name)
    local info = texInfo[name]
    return info and info.h or 128
end

local function drawHit(s, t, u)
    local F = sectors[s.f]
    local B = s.b > 0 and sectors[s.b] or nil
    local k = SCALE / t
    local zc, zf = F.ce, F.fl
    local yc, yf = CY - (zc - viewz) * k, CY - (zf - viewz) * k
    local g = Light.scaled(F.li, t, s.dy == 0 and -1 or (s.dx == 0 and 1 or 0)) -- Doom's fake contrast
    local colU = s.xo + s.off + u * s.len + (s.sc and gameTime * 35 or 0)

    if yc > top then
        local y1 = min(yc, bot)
        if F.ct == "F_SKY1" then emitSky(top, y1) else markPlane(zc, F.ct, F.li, top, y1) end
    end
    if yf < bot then markPlane(zf, F.ft, F.li, max(yf, top), bot) end

    if not B then
        if s.mi then
            local topZ = (s.pb and (zf + texHeight(s.mi)) or zc) + s.yo
            emitWall(max(top, yc), min(bot, yf), s.mi, colU, topZ, k, g)
        end
        zbuf[col] = t
        colDone = true
        return
    end

    local zcb, zfb = B.ce, B.fl
    if F.ct == "F_SKY1" and B.ct == "F_SKY1" then zcb = zc end
    local ycb, yfb = CY - (zcb - viewz) * k, CY - (zfb - viewz) * k

    if zcb < zc and s.up then
        local topZ = (s.pt and zc or (zcb + texHeight(s.up))) + s.yo
        emitWall(max(top, yc), min(bot, ycb), s.up, colU, topZ, k, g)
    end
    if zfb > zf and s.lo then
        local topZ = (s.pb and zc or zfb) + s.yo
        emitWall(max(top, yfb), min(bot, yf), s.lo, colU, topZ, k, g)
    end
    if s.mi and texInfo[s.mi] then
        -- A masked texture (grate or fence) is drawn once, inside the opening, over a transparent background.
        local texH = texHeight(s.mi)
        local openTop, openBot = min(zc, zcb), max(zf, zfb)
        local topZ = (s.pb and (openBot + texH) or openTop) + s.yo
        local yTop, yBot = CY - (min(topZ, openTop) - viewz) * k, CY - (max(topZ - texH, openBot) - viewz) * k
        emitWall(max(top, yTop), min(bot, yBot), s.mi, colU, topZ, k, g, 3)
        maskT[col] = min(maskT[col] or FAR, t)
    end

    local nt, nb = max(yc, ycb), min(yf, yfb)
    if nt > top then top = nt end
    if nb < bot then bot = nb end
    local n = clipN[col]
    if n < MAXCLIP then
        n = n + 1
        clipN[col] = n
        local idx = col * MAXCLIP + n
        clipT[idx], clipTop[idx], clipBot[idx] = t, top, bot
    end    if top >= bot then
        zbuf[col] = t
        colDone = true
    end
end

local function processSub(id, t0, t1)
    local ss = ssectors[id]
    local best, bestT, bestU
    for k = ss.first, ss.first + ss.n - 1 do
        local s = segs[k]
        local denom = s.dx * Dy - s.dy * Dx
        if denom > 1e-9 then
            local t = -(s.dx * (Py - s.y1) - s.dy * (Px - s.x1)) / denom
            if t >= t0 - 0.01 and t <= t1 + 0.01 and t > NEAR and (not bestT or t < bestT) then
                local hx, hy = Px + t * Dx - s.x1, Py + t * Dy - s.y1
                local u = (hx * s.dx + hy * s.dy) / s.len2
                if u >= -0.001 and u <= 1.001 then
                    best, bestT, bestU = s, t, u
                end
            end
        end
    end
    if best then drawHit(best, bestT, bestU < 0 and 0 or (bestU > 1 and 1 or bestU)) end
end

local function traverse(n, t0, t1)
    if colDone then return end
    if n < 0 then return processSub(-n, t0, t1) end
    local node = nodes[n]
    local c0 = node.dx * (Py - node.y) - node.dy * (Px - node.x)
    local cd = node.dx * Dy - node.dy * Dx
    local sa = (c0 + cd * t0) < 0 and 0 or 1
    local sb = (c0 + cd * t1) < 0 and 0 or 1
    if sa == sb then
        return traverse(sa == 0 and node.r or node.l, t0, t1)
    end
    local t = -c0 / cd
    if t < t0 then t = t0 elseif t > t1 then t = t1 end
    local first, second
    if sa == 0 then first, second = node.r, node.l else first, second = node.l, node.r end
    traverse(first, t0, t)
    traverse(second, t, t1)
end

local function spriteEntry(a)
    if a.barrel then return (a.exploding and "BEXP" or "BAR1") .. a.frame .. "0", false end
    if not a.mon then return a.sprite end
    local typeFrames = assets.frames[a.mon.prefix]
    local frames = typeFrames and typeFrames[a.frame or "A"]
    if not frames then return a.sprite, false end
    local dx, dy = viewX - a.x, viewY - a.y
    local toViewer = math.atan2 and math.atan2(dy, dx) or math.atan(dy, dx)
    local rot = floor(((toViewer - (a.facing or a.a) + pi / 8) / (pi / 4))) % 8 + 1
    local entry = frames[rot] or frames[0] or frames[1]
    if entry then return entry.lump, entry.flip end
    return a.sprite, false
end

local function drawSprites(dirx, diry)
    local rightx, righty = diry, -dirx
    local list = {}
    for _, a in ipairs(actors) do
        local name, flip
        if a.gone then
            name = nil
        elseif a.mon then
            name, flip = spriteEntry(a)
        else
            name = spriteEntry(a)
        end
        if name and sprInfo[name] then
            local rx, ry = a.x - viewX, a.y - viewY
            local ty = rx * dirx + ry * diry
            if ty > 4 then
                a.sname, a.sflip, a.tx, a.ty = name, flip, rx * rightx + ry * righty, ty
                list[#list + 1] = a
            end
        end
    end
    table.sort(list, function(p, q) return p.ty > q.ty end)

    for _, a in ipairs(list) do
        local info = sprInfo[a.sname]
        local ty, k = a.ty, SCALE / a.ty
        local lo = a.sflip and info.w - info.lo or info.lo
        local x1 = CX + (a.tx - lo) * k
        local width = info.w * k
        local y1 = CY - (a.z + info.to - viewz) * k
        local height = info.h * k
        local Y0, Y1 = floor((VY + y1) * FY + 0.5), floor((VY + y1 + height) * FY + 0.5)
        if Y1 > Y0 then
            local bright = a.exploding or a.projectile or (a.fx and a.fx.bright and a.fxT < a.fx.tics)
            local g = bright and Light.gain[1] or Light.scaled(sectors[sectorAt(a.x, a.y)].li, ty)
            for c = max(0, floor(x1 / COLW)), min(COLS - 1, floor((x1 + width - 0.001) / COLW)) do
                if ty < zbuf[c] then
                    local u0 = max(0, (c * COLW - x1) / width)
                    local u1 = min(1, ((c + 1) * COLW - x1) / width)
                    if u1 > u0 then
                        local ctop, cbot = 0, VIEWH
                        local base = c * MAXCLIP
                        for j = 1, clipN[c] do
                            if clipT[base + j] >= ty then break end
                            ctop, cbot = clipTop[base + j], clipBot[base + j]
                        end
                        local ya, yb = max(y1, ctop), min(y1 + height, cbot)
                        local Ya, Yb = floor((VY + ya) * FY + 0.5), floor((VY + yb) * FY + 0.5)
                        if Yb > Ya then
                            local t = acquire(info.skey, info.path, "ARTWORK", maskT[c] and ty < maskT[c] and 4 or 2)
                            local uStart, uEnd = u0 * info.umax, u1 * info.umax
                            if a.sflip then uStart, uEnd = (1 - u0) * info.umax, (1 - u1) * info.umax end
                            t:SetTexCoord(uStart, uEnd, (ya - y1) / height * info.vmax, (yb - y1) / height * info.vmax)
                            t:SetPoint("TOPLEFT", (VX + c * COLW) * FX, -Ya)
                            t:SetSize(COLW * FX, Yb - Ya)
                            t:SetVertexColor(g[1], g[2], g[3])
                        end
                    end
                end
            end
        end
    end
end

-- Draws a patch at Doom screen coordinates (320x200 space); gain tints it with a colormap and scale
-- shrinks it (the weapon in a smaller view).
local function drawPatch(name, x, y, layer, sub, gain, scale)
    local info = sprInfo[name]
    if not info then return end
    local t = acquire(info.hkey, info.path, layer, sub)
    t:SetTexCoord(0, info.umax, 0, info.vmax)
    t:SetPoint("TOPLEFT", floor(x * FX + 0.5), -floor(y * FY + 0.5))
    scale = scale or 1
    t:SetSize(info.w * FX * scale, info.h * FY * scale)
    if gain then t:SetVertexColor(gain[1], gain[2], gain[3]) else t:SetVertexColor(1, 1, 1) end
end

local function drawNumber(value, rightX, y)
    local s = tostring(value)
    local x = rightX - 14 * #s
    for i = 1, #s do
        drawPatch("STTNUM" .. s:sub(i, i), x + 14 * (i - 1), y, "OVERLAY", 2)
    end
end

local function drawHud()
    if screenSize >= 11 then return end
    drawPatch("STBAR", 0, 168, "OVERLAY", 1)
    local w = WEAPONS[P.weapon]
    if w.ammo then drawNumber(w.ammo == "bullets" and P.bullets or P.shells, 44, 171) end
    drawNumber(max(0, P.hp), 90, 171)
    drawPatch("STTPRCNT", 90, 171, "OVERLAY", 2)
    drawNumber(P.armor, 221, 171)
    drawPatch("STTPRCNT", 221, 171, "OVERLAY", 2)
    drawPatch(UI.face(), 143, 168, "OVERLAY", 2)
    drawPatch("STARMS", 104, 168, "OVERLAY", 2)
    for i = 0, 5 do
        local slot = i + 2
        drawPatch((P.owned[slot] and "STYSNUM" or "STGNUM") .. slot, 111 + (i % 3) * 12, 172 + floor(i / 3) * 10,
            "OVERLAY", 3)
    end
    local ammo = { { P.bullets, 200 }, { P.shells, 50 }, { 0, 50 }, { 0, 300 } }
    for i, row in ipairs(ammo) do
        UI.small(row[1], 288, 173 + (i - 1) * 6)
        UI.small(row[2], 314, 173 + (i - 1) * 6)
    end
end

-- R_DrawPSprite: the weapon is scaled with the view (VW / SW) and hangs from its centre, so the full
-- screen without a status bar shows it 16 pixels lower.
local function drawWeapon()
    local w = WEAPONS[P.weapon]
    local name = P.wstate == "attack" and w.attack[P.wi][1] or w.idle
    local flash = P.fseq and P.fseq[P.fi][1]
    local lit = Light.weapon(sectors[sectorAt(P.x, P.y)].li)
    local s = VW / SW
    for i, n in ipairs({ name, flash }) do
        local info = sprInfo[n]
        if info then
            local x = VX + CX + (P.wsx - 160 - info.lo) * s
            local y = VY + CY - (100.5 - (P.wsy - info.to)) * s
            drawPatch(n, x, y, "OVERLAY", 0, i == 2 and Light.gain[1] or lit, s)
        end
    end
end

-- R_FillBackScreen: around a smaller view, the screen above the status bar is tiled with FLOOR7_2 and
-- the view is framed with the BRDR bevel patches.
local function drawBorder()
    local info = flatInfo.FLOOR7_2
    if screenSize >= 10 or not info then return end
    local function tile(x0, y0, x1, y1)
        if x1 <= x0 or y1 <= y0 then return end
        local X0, Y0 = floor(x0 * FX + 0.5), floor(y0 * FY + 0.5)
        local t = acquire("B" .. info.key, info.path, "OVERLAY", 1, "REPEAT")
        t:SetTexCoord(x0 / 64, x1 / 64, y0 / 64, y1 / 64)
        t:SetPoint("TOPLEFT", X0, -Y0)
        t:SetSize(floor(x1 * FX + 0.5) - X0, floor(y1 * FY + 0.5) - Y0)
        t:SetVertexColor(1, 1, 1)
    end
    tile(0, 0, SW, VY)
    tile(0, VY + VIEWH, SW, SH - SBARHEIGHT)
    tile(0, VY, VX, VY + VIEWH)
    tile(VX + VW, VY, SW, VY + VIEWH)
    -- The bevel: BRDR_T, _B, _L and _R repeat every 8 pixels along the view's edges (whose lengths are
    -- multiples of 8, so each edge is one texture), with a BRDR corner patch at each corner.
    local function patch(name, x, y, along, horizontal)
        local p = sprInfo[name]
        if not p then return end
        x, y = x - p.lo, y - p.to
        local w, h = horizontal and along or p.w, horizontal and p.h or along
        local X0, Y0 = floor(x * FX + 0.5), floor(y * FY + 0.5)
        local t = acquire("E" .. name, p.path, "OVERLAY", 2, "REPEAT")
        t:SetTexCoord(0, horizontal and w / p.pw or p.umax, 0, horizontal and p.vmax or h / p.ph)
        t:SetPoint("TOPLEFT", X0, -Y0)
        t:SetSize(floor((x + w) * FX + 0.5) - X0, floor((y + h) * FY + 0.5) - Y0)
        t:SetVertexColor(1, 1, 1)
    end
    patch("BRDR_T", VX, VY - 8, VW, true)
    patch("BRDR_B", VX, VY + VIEWH, VW, true)
    patch("BRDR_L", VX - 8, VY, VIEWH, false)
    patch("BRDR_R", VX + VW, VY, VIEWH, false)
    patch("BRDR_TL", VX - 8, VY - 8, 3, true)
    patch("BRDR_TR", VX + VW, VY - 8, 3, true)
    patch("BRDR_BL", VX - 8, VY + VIEWH, 3, true)
    patch("BRDR_BR", VX + VW, VY + VIEWH, 3, true)
end

local function render()
    viewz, gameTime = G.viewz, G.gameTime
    viewX, viewY = P.x, P.y
    Px, Py = P.x, P.y
    local dirx, diry = cos(P.ang), sin(P.ang)
    local rightx, righty = diry, -dirx
    viewDirX, viewDirY, viewRX, viewRY = dirx, diry, rightx, righty
    for i = 1, PLANE_CELLS do rowPlane[i] = 0 end
    wipe(planeOf)
    nPlanes = 0
    for i = 0, COLS - 1 do
        col = i
        local camX = (i * COLW + COLW * 0.5 - CX) / CX
        Dx, Dy = dirx + rightx * camX, diry + righty * camX
        top, bot, colDone = 0, VIEWH, false
        zbuf[i] = FAR
        clipN[i] = 0
        maskT[i] = nil
        traverse(ROOT, 0, FAR)
    end
    flushPlanes()
    drawSprites(dirx, diry)
    drawWeapon()
    drawBorder()
    drawHud()
    if G.msgT > 0 and (UI.showMessages or G.msgText == "Messages OFF") then UI.hu(G.msgText, 0, 0) end
    if UI.paused and sprInfo.M_PAUSE then drawPatch("M_PAUSE", (SW - sprInfo.M_PAUSE.w) / 2, 4, "OVERLAY", 3) end
    if UI.screen ~= "game" then UI.drawMenu() end
    releaseUnused()
    local shown = 0
    for _, p in pairs(pools) do shown = shown + p.last end
    if DETAIL == 320 and shown + 2 > Light.maxRegions then
        setColumnCount(160)
        Light.chunk, Light.maxRegions = 0, 5000
        if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("WoDoom: high-resolution view exceeded the texture limit; switched to 160 columns.") end
        render()
        return
    end
end

-- UI overlays -----------------------------------------------------------------------------------------
local hurtTex = view:CreateTexture(nil, "OVERLAY", nil, 4)
hurtTex:SetPoint("TOPLEFT")
hurtTex:SetSize(FRAME_W, FRAME_H)
hurtTex:SetColorTexture(1, 0, 0, 1)
hurtTex:SetAlpha(0)

-- Doom's ST_doPaletteStuff: red palettes 2-8 by damage taken, yellow 10-12 after a pickup.
function UI.flash()
    local p = 0
    if G.hurt > 0 then p = 1 + min(7, floor((G.hurt + 7) / 8))
    elseif P.bonus > 0 then p = 9 + min(3, floor((P.bonus + 7) / 8)) end
    return assets.palfx[p]
end

local function updateText()
    local fx = UI.flash()
    if fx then
        hurtTex:SetColorTexture(fx[1], fx[2], fx[3], 1)
        hurtTex:SetAlpha(fx[4])
    else
        hurtTex:SetAlpha(0)
    end
end

ns.R = { view = view, render = render, drawPatch = drawPatch, releaseUnused = releaseUnused, hurtTex = hurtTex,
    updateText = updateText, setColumnCount = setColumnCount, getColumns = function() return DETAIL end,
    setViewSize = setViewSize, getViewSize = function() return screenSize end }
