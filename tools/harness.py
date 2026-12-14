#!/usr/bin/env python3
"""Offline harness: runs the addon in Lua 5.1 against a stub WoW API and rasterizes one frame to PNG.

Usage: python harness.py <x> <y> <angle_deg> <out.png> [sequence]
Sequence is comma separated: N (idle frames), KEY:N (hold a key for N frames), USE, FIRE.
"""
import os
import sys
from pathlib import Path

from lupa import lua51
from PIL import Image

ADDON_DIR = Path(__file__).resolve().parent.parent / "AddOns" / "wodoom"

STUB = r"""
local noop = function() end
local textures = {}
__tex = textures
local Methods = {}
local function newObject()
    return setmetatable({ shown = true, scripts = {} }, {
        __index = function(t, k)
            local v = Methods[k]
            if v ~= nil then return v end
            if type(k) == "string" and k:match("^[A-Z]") then return noop end
        end,
    })
end
function Methods:SetPoint(point, ...)
    local a, b, c, d = ...
    if type(a) == "table" then self.x, self.y = c or 0, d or 0 else self.x, self.y = a or 0, b or 0 end
end
function Methods:SetSize(w, h) self.w, self.h = w, h end
function Methods:SetWidth(w) self.w = w end
function Methods:SetHeight(h) self.h = h end
function Methods:SetTexture(path, hw) self.path, self.wrap, self.color = path, hw, nil end
function Methods:SetColorTexture(r, g, b, a) self.color, self.path = { r, g, b, a or 1 }, nil end
function Methods:SetTexCoord(...) self.tc = { ... } end
function Methods:SetVertexColor(r, g, b) self.vtx = { r, g, b } end
function Methods:SetAlpha(a) self.alpha = a end
function Methods:SetAllPoints() self.full = true end
function Methods:Show() self.shown = true end
function Methods:Hide() self.shown = false end
function Methods:SetShown(s) self.shown = s end
function Methods:IsShown() return self.shown end
function Methods:SetScript(name, fn) self.scripts[name] = fn end
function Methods:GetScript(name) return self.scripts[name] end
__frames = {}
function Methods:RegisterEvent(event) self.events = self.events or {}; self.events[event] = true end
function __fire(event, ...)
    for _, f in ipairs(__frames) do
        if f.events and f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end
function Methods:CreateTexture(name, layer, template, sub)
    local t = newObject()
    t.layer, t.sub, t.order = layer or "ARTWORK", sub or 0, #textures + 1
    textures[#textures + 1] = t
    return t
end
function Methods:CreateFontString() return newObject() end

function CreateFrame()
    local f = newObject()
    __frames[#__frames + 1] = f
    return f
end
UIParent = newObject()
UISpecialFrames = {}
SlashCmdList = {}
tinsert = table.insert
-- Lua 5.1's math.random is the C library's rand(), which gives a different sequence for the same
-- seed on Windows, macOS and Linux, so a seeded test passed on one and failed on another. This
-- Park-Miller generator keeps math.random's interface and draws the same numbers everywhere
-- (16807 * (2^31 - 1) stays below 2^53, so the arithmetic is exact in a double).
do
    local state = 1
    function math.randomseed(s)
        s = math.floor(tonumber(s) or 0) % 2147483647
        state = s == 0 and 1 or s
    end
    function math.random(m, n)
        state = (state * 16807) % 2147483647
        local r = (state - 1) / 2147483646
        if m == nil then return r end
        if n == nil then m, n = 1, m end
        return m + math.floor(r * (n - m + 1))
    end
end
random = math.random
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
function PlaySoundFile() end
-- A 140 pixel minimap centred at (1000, 700), the tooltip, and the parts of the Settings API the
-- minimap button's options page uses, recorded in __settings.
function Methods:GetWidth() return self.w end
function Methods:GetHeight() return self.h end
Minimap = newObject()
Minimap.w, Minimap.h = 140, 140
function Minimap:GetCenter() return 1000, 700 end
function Minimap:GetEffectiveScale() return 1 end
GameTooltip = newObject()
__cursor = { 1000, 700 }
function GetCursorPosition() return __cursor[1], __cursor[2] end
__settings = { categories = {}, checkboxes = {} }
Settings = {
    VarType = { Boolean = "boolean", String = "string", Number = "number" },
    RegisterVerticalLayoutCategory = function(name)
        return { name = name, GetID = function() return name end }, {}
    end,
    RegisterProxySetting = function(cat, variable, varType, name, default, get, set)
        return { variable = variable, name = name, default = default,
            GetValue = function() return get() end, SetValue = function(_, v) set(v) end }
    end,
    CreateCheckbox = function(cat, setting) table.insert(__settings.checkboxes, setting) end,
    RegisterAddOnCategory = function(cat) table.insert(__settings.categories, cat) end,
    OpenToCategory = function(id) __settings.opened = id end,
}
function PlayMusic(path) __music = path end
function StopMusic() __music = nil end
"""

LAYERS = {"BACKGROUND": 0, "BORDER": 1, "ARTWORK": 2, "OVERLAY": 3, "HIGHLIGHT": 4}
_images = {}


def load_image(path):
    parts = path.replace("/", "\\").split("\\")
    key = "/".join(parts[-2:])
    if key not in _images:
        img = Image.open(ADDON_DIR / parts[-2] / parts[-1]).convert("RGBA")
        _images[key] = (img.load(), img.size)
    return _images[key]


def rasterize(textures, width=640, height=480):
    canvas = Image.new("RGB", (width, height), (0, 0, 0))
    out = canvas.load()
    items = []
    for i in range(1, len(textures) + 1):
        t = textures[i]
        if not t["shown"]:
            continue
        items.append((LAYERS.get(t["layer"], 2), t["sub"], i, t))
    items.sort(key=lambda it: it[:3])
    for _l, _s, _i, t in items:
        w, h = t["w"], t["h"]
        if t["full"]:
            w, h, x0, y0 = width, height, 0, 0
        elif w is None or h is None:
            continue
        else:
            x0, y0 = round(t["x"] or 0), round(-(t["y"] or 0))
        w, h = int(round(w)), int(round(h))
        vr, vg, vb = (t["vtx"][1], t["vtx"][2], t["vtx"][3]) if t["vtx"] else (1, 1, 1)
        alpha = t["alpha"] if t["alpha"] is not None else 1
        if t["color"]:
            c = t["color"]
            col = (c[1] * vr, c[2] * vg, c[3] * vb)
            a = c[4] * alpha
            for y in range(max(0, y0), min(height, y0 + h)):
                for x in range(max(0, x0), min(width, x0 + w)):
                    r0, g0, b0 = out[x, y]
                    out[x, y] = (int(r0 * (1 - a) + col[0] * 255 * a), int(g0 * (1 - a) + col[1] * 255 * a),
                                 int(b0 * (1 - a) + col[2] * 255 * a))
        elif t["path"]:
            px, (iw, ih) = load_image(t["path"])
            tc = t["tc"]
            if tc and len(tc) == 8:
                # ULx, ULy, LLx, LLy, URx, URy, LRx, LRy: bilinear across the quad.
                ulx, uly, llx, lly, urx, ury, lrx, lry = (tc[k] for k in range(1, 9))
                quad = True
            else:
                u0, u1, v0, v1 = (tc[1], tc[2], tc[3], tc[4]) if tc else (0, 1, 0, 1)
                quad = False
            repeat = t["wrap"] == "REPEAT"
            for j in range(max(0, y0), min(height, y0 + h)):
                fy = ((j - y0) + 0.5) / h
                v = v0 + (v1 - v0) * fy if not quad else 0
                if repeat and not quad:
                    v %= 1.0
                sy = min(ih - 1, max(0, int(v * ih)))
                for i in range(max(0, x0), min(width, x0 + w)):
                    fx = ((i - x0) + 0.5) / w
                    if quad:
                        tx0, ty0 = ulx + (urx - ulx) * fx, uly + (ury - uly) * fx
                        tx1, ty1 = llx + (lrx - llx) * fx, lly + (lry - lly) * fx
                        u, v = tx0 + (tx1 - tx0) * fy, ty0 + (ty1 - ty0) * fy
                        if repeat:
                            u %= 1.0
                            v %= 1.0
                        sy = min(ih - 1, max(0, int(v * ih)))
                    else:
                        u = u0 + (u1 - u0) * fx
                        if repeat:
                            u %= 1.0
                    sx = min(iw - 1, max(0, int(u * iw)))
                    r, g, b, a = px[sx, sy]
                    if a == 0:
                        continue
                    aa = a / 255 * alpha
                    r0, g0, b0 = out[i, j]
                    out[i, j] = (int(r0 * (1 - aa) + r * vr * aa), int(g0 * (1 - aa) + g * vg * aa),
                                 int(b0 * (1 - aa) + b * vb * aa))
    return canvas


def addon_files():
    """The Lua files the toc loads, in its order, so the tests load exactly what WoW loads."""
    toc = (ADDON_DIR / "wodoom.toc").read_text(encoding="utf-8-sig")
    return [line.strip() for line in toc.splitlines() if line.strip().endswith(".lua") and not line.startswith("#")]


def load_addon(saved=None):
    """A fresh Lua state with the stub API and the addon loaded; returns (lua, ns).

    `saved` is Lua source for the SavedVariables table (for example "WoDoomDB = { music = false }"),
    applied the way WoW does: after the files load, then ADDON_LOADED fires."""
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    lua.execute(STUB)
    lua.execute("ns = {}")
    ns = lua.eval("ns")
    run = lua.eval("function(path, ns) local f = assert(loadfile(path)); f('wodoom', ns) end")
    for name in addon_files():
        run(str(ADDON_DIR / name), ns)
    if saved:
        lua.execute(saved)
    lua.execute("__fire('ADDON_LOADED', 'wodoom')")
    return lua, ns


def play_sequence(ns, seq):
    keys = ns["state"]["keys"]
    for part in seq.split(","):
        if part in ("USE", "FIRE"):
            ns["useLine" if part == "USE" else "fire"]()
        elif ":" in part:
            key, count = part.split(":")
            keys[key] = True
            for _ in range(int(count)):
                ns["update"](1 / 30)
            keys[key] = None
        else:
            for _ in range(int(part)):
                ns["update"](1 / 30)


def render_frame(lua, ns):
    """Draws the current screen (the game, or a menu over the title or the paused game) and rasterizes it."""
    if ns["ui"]["screen"] == "game":
        ns["render"]()
    else:
        ns["ui"]["draw"]()
    return rasterize(lua.eval("__tex"))


def main():
    x, y, angle, out = float(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
    seq = sys.argv[5] if len(sys.argv) > 5 else "0"
    lua, ns = load_addon()
    state = ns["state"]
    state["P"]["x"], state["P"]["y"] = x, y
    ns["setAngle"](angle * 3.14159265358979 / 180)
    columns = os.environ.get("WODOOM_COLS")
    if columns is not None:
        if columns not in ("160", "320"):
            raise ValueError("WODOOM_COLS must be 160 or 320")
        ns["setColumns"](int(columns))
    preset = os.environ.get("WODOOM_PRESET")
    if preset:
        lua.eval('SlashCmdList["WODOOM"]')(preset)
    play_sequence(ns, seq)
    print("player at %.0f,%.0f" % (state["P"]["x"], state["P"]["y"]))
    ns["render"]()
    textures = lua.eval("__tex")
    n = len(textures)
    shown = sum(1 for i in range(1, n + 1) if textures[i]["shown"])
    print("columns %d; textures created %d, shown %d" % (ns["getColumns"](), n, shown))
    rasterize(textures).save(out)
    print("wrote", out)


if __name__ == "__main__":
    main()
