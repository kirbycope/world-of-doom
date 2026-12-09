#!/usr/bin/env python3
"""Golden-image checks for the renderer.

Each scene sets up the offline harness, draws one frame and compares it with tools/golden/<scene>.png.
A frame passes when at most TOLERANCE of its pixels differ by more than THRESHOLD in any channel, which
absorbs the odd column that a last-bit difference in sin/cos rounds the other way on another OS, and
still fails on any real change to walls, flats, sprites, lighting, the HUD or the menus.

    python tools/test_render.py            # compare every scene
    python tools/test_render.py --update   # rewrite the goldens after an intended change
    python tools/test_render.py fence      # only the named scenes

A failing scene writes its frame and a diff image to tools/golden/out/ (git-ignored).
"""
import math
import sys
from pathlib import Path

from PIL import Image, ImageChops

sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness  # noqa: E402

GOLDEN = Path(__file__).resolve().parent / "golden"
OUT = GOLDEN / "out"
THRESHOLD = 16
TOLERANCE = 0.005


def game(x, y, degrees, seq="0", cols=None, preset=None, saved=None, setup=None):
    def build():
        lua, ns = harness.load_addon(saved)
        lua.execute("math.randomseed(1)")
        ns["ui"]["start"](3)
        P = ns["state"]["P"]
        P["x"], P["y"] = x, y
        P["momx"], P["momy"] = 0, 0
        ns["setAngle"](math.radians(degrees))
        if preset:
            lua.eval('SlashCmdList["WODOOM"]')(preset)
        if cols:
            ns["setColumns"](cols)
        if setup:
            setup(lua, ns)
        harness.play_sequence(ns, seq)
        return harness.render_frame(lua, ns)
    return build


def screen(*keys, saved=None):
    """A menu screen reached by pressing keys from the title."""
    def build():
        lua, ns = harness.load_addon(saved)
        for key in keys:
            ns["ui"]["key"](ns["view"], key)
        return harness.render_frame(lua, ns)
    return build


def park_monsters(lua, ns):
    """Freezes every monster where it stands so a scene only depends on the view."""
    lua.execute("for _, a in ipairs(ns.state.actors) do if a.mon then a.awake, a.ambush = false, true end end")


SCENES = {
    # The README's example: walk out of the start room and turn toward the computer wall.
    "start": game(1056, -3616, 90, "W:60,E:20"),
    "start_hi": game(1056, -3616, 90, "W:60,E:20", cols=320),
    "start_dos": game(1056, -3616, 90, "W:60,E:20", preset="dos"),
    # The barrel room's iron gates: a masked middle texture over the room behind it.
    "fence": game(3040, -4256, 180),
    # Zombiemen on the raised ledge in the computer room: the ledge's front edge hides their feet, which
    # is the sprite pass clipping against the window a two-sided line leaves open.
    "ledge_monsters": game(1905, -2303, 13, setup=park_monsters),
    # Smaller view windows inside the tiled border, and the full screen without the status bar.
    "screen_size_8": game(1056, -3616, 90, "W:60,E:20", saved="WoDoomDB = { screenSize = 8 }"),
    "screen_size_11": game(1056, -3616, 90, "W:60,E:20", saved="WoDoomDB = { screenSize = 11 }"),
    "title": screen(),
    "main_menu": screen("ENTER"),
    "options": screen("ENTER", "DOWN", "ENTER"),
    "sound_menu": screen("ENTER", "DOWN", "ENTER", "UP", "ENTER"),
}


def compare(name, image):
    golden = GOLDEN / (name + ".png")
    if not golden.exists():
        return "no golden image (run with --update)"
    want = Image.open(golden).convert("RGB")
    if want.size != image.size:
        return "size %s, golden %s" % (image.size, want.size)
    diff = ImageChops.difference(want, image)
    channels = diff.split()
    worst = ImageChops.lighter(ImageChops.lighter(channels[0], channels[1]), channels[2])
    changed = sum(worst.point(lambda v: 255 if v > THRESHOLD else 0).histogram()[255:])
    fraction = changed / (image.size[0] * image.size[1])
    if fraction > TOLERANCE:
        OUT.mkdir(parents=True, exist_ok=True)
        image.save(OUT / (name + ".png"))
        worst.point(lambda v: 255 if v > THRESHOLD else 0).save(OUT / (name + ".diff.png"))
        return "%.2f%% of pixels changed (limit %.2f%%); see %s" % (fraction * 100, TOLERANCE * 100, OUT)
    return None


def main(argv):
    update = "--update" in argv
    names = [a for a in argv if not a.startswith("--")] or list(SCENES)
    unknown = [n for n in names if n not in SCENES]
    if unknown:
        raise SystemExit("unknown scene: " + ", ".join(unknown))
    failures = []
    for name in names:
        image = SCENES[name]()
        if update:
            GOLDEN.mkdir(exist_ok=True)
            image.save(GOLDEN / (name + ".png"), optimize=True)
            print("wrote", name)
            continue
        problem = compare(name, image)
        print(("FAIL " if problem else "ok   ") + name + (": " + problem if problem else ""))
        if problem:
            failures.append(name)
    if failures:
        raise SystemExit("%d of %d scenes differ from their golden images" % (len(failures), len(names)))
    if not update:
        print("OK: %d scenes match their golden images" % len(names))


if __name__ == "__main__":
    main(sys.argv[1:])
