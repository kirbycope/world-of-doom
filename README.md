# WoDoom

DOOM E1M1 (Hangar) as a World of Warcraft addon. The level, textures, sprites and lighting come from the real shareware `doom1.wad`; the renderer and game logic are written from scratch in Lua.

## How it works

WoW addons can't run native code or draw pixels, so WoDoom lets the game's texture system do the drawing:

- **Walls and sprites:** for each screen column the addon walks Doom's BSP tree, then draws the visible wall pieces and monster sprites as thin textured strips (`SetTexCoord` picks the texture column).
- **Floors and ceilings:** each row of floor or ceiling becomes one quad whose eight texture coordinates follow the view rays, which gives perspective-correct textured flats.
- **Pooling:** textures are pooled per image, so there are roughly 350 to 700 visible textures per frame at the default 160 columns, and about 1,000 to 3,500 in `dos`. More than about 16,000 visible textures makes the whole UI disappear, so the addon stays far below that.
- **Game logic:** it runs on Doom's 35 Hz tic clock, separate from rendering.

## Install

Download `wodoom-<version>.zip` from the [latest release](https://github.com/kirbycope/world-of-doom/releases/latest) (or from [CurseForge](https://www.curseforge.com/projects/1730713)) and unzip it into `World of Warcraft\_retail_\Interface\AddOns\`, so the toc ends up at `AddOns\wodoom\wodoom.toc`, then `/reload` and type `/wodoom`.

From a clone, copy or link the `AddOns\wodoom` folder (the one containing `wodoom.toc`) into `World of Warcraft\_retail_\Interface\AddOns\`, so the path ends in `AddOns\wodoom`, then `/reload` and type `/wodoom`. Don't copy `tools\`: it is not part of the addon.

`wodoom.toc` lists interface 120107 (Retail 12.1.7), 120105 (12.1.5) and 16001 (WoW Forever), so the same zip works in both clients; for Forever, unzip it into `World of Warcraft\_forever_\Interface\AddOns\` instead. If the addon shows as out of date after a patch, check the client's number with `/dump select(4, GetBuildInfo())` and add it to the `## Interface` line, or enable "Load out of date AddOns".

## Commands

| Command | Effect |
|---|---|
| `/wodoom` | Show or hide the game window. |
| `/wodoom dos` | Closest to DOS Doom: 320 columns, and floor/ceiling light changes with distance across each row (about 3-4k textures per frame). |
| `/wodoom hi` | 320 columns, floors lit per row only. |
| `/wodoom fast` or `lo` | 160 columns (default, fastest). |
| `/wodoom sound on` / `off` | Doom sound effects. |
| `/wodoom music on` / `off` | Doom music. |

The minimap button is off until you turn it on: Options, AddOns, WoDoom, **Show minimap
button**. Left-click opens or closes the game, right-click opens that options page, and dragging moves it round
the edge of the map. The setting and the button's position are saved in `WoDoomDB`.
Its icon, like the one in the AddOns list, is the CurseForge avatar.

The preset, sound, music, messages, screen size and mouse sensitivity are saved in `WoDoomDB` (the addon's saved variables) as soon as they change, and restored at the next login.

Lighting follows Doom: each sector's light level and the distance pick one of the 32 `COLORMAP` brightness levels (converted from the WAD), horizontal and vertical walls get the +/-1 contrast step, and gunfire adds extra light. If a preset ever needs more visible textures than it allows (5,000, or 10,000 for `dos`), it falls back to 160 columns and prints a chat message.

## Controls

The addon opens on Doom's title screen. Any key opens the main menu (New Game, Options, Read This!, Quit Game; load and save show a notice). New Game leads to the episode menu (only Knee-Deep in the Dead exists in the shareware WAD) and then the skill menu. Use Up/Down (or W/S) to move the skull cursor, and Enter, Space or a click to choose. Esc goes back. In game, Esc opens the menu and pauses. Options has Messages, Graphic Detail (low is 160 columns, high is 320), Screen Size, Mouse Sensitivity and Sound Volume; Left and Right move a slider, and Enter raises it, as in Doom. Screen Size 3 to 9 shrinks the view inside a tiled border, 10 is the normal view and 11 is the full screen without the status bar. Sound Volume opens Doom's sound menu, whose SFX and Music sliders move WoW's own SFX and music volume settings (the ones in WoW's Sound options), because an addon cannot set the volume of the sounds it plays. After the exit switch you get the intermission screen: kills, items, secrets, time and par count up, and a key press returns to the title.

| Key | Action |
|---|---|
| W / S or Up / Down | Move forward / back |
| A / D | Strafe |
| Q / E or Left / Right | Turn |
| Mouse | Turn, while the cursor is over the game window (Mouse Sensitivity sets how far) |
| Shift | Run |
| Space or left click | Fire (hold to keep firing) |
| F | Use (doors, switches); respawns you when dead |
| 1 to 4 | Fist, pistol, shotgun, chaingun (once owned) |
| P | Pause |
| R | Restart after dying or finishing the level |
| Esc | Menu |

You start with the fist and pistol. The shotgun and chaingun are picked up in the level.

## What's implemented

- **Level:** all of E1M1's geometry, textures, animated nukage, scrolling walls, see-through masked textures (the iron gates in the barrel room) and distance and sector lighting, with the real sky.
- **Mechanics:** doors, walk-over triggers (floor lower and lifts), switches, the exit, sector light effects, nukage damage, secrets, pickups and an end-of-level kills, items and secrets summary.
- **Monsters:** zombieman, shotgun guy and imp, each with a state machine (reaction time, chase, attack, pain, death), 8 view rotations and animation frames. Imps throw fireballs, and gunfire wakes monsters in connected rooms.
- **Player:** Doom-style momentum and friction, wall sliding, 24-unit step-up, view bob and Doom's weapon bob (full-range sway while running).
- **Weapons:** each weapon runs Doom's state tables tic by tic: the pistol fires on tic 4 and repeats every 14 tics while held, the shotgun every 37, the fist every 22, the chaingun every 4 per shot. Muzzle flashes are fullbright and add extra light for a few tics, as in Doom.
- **Screen effects:** red palette flashes scaled by damage taken, yellow pickup flashes (the blend colors and strengths are derived from the WAD's `PLAYPAL`), Doom's HU-font messages (top left, 4 seconds), and Doom's death view: the camera sinks, the weapon drops and you turn toward your killer until you press F.
- **HUD:** the real status bar with health, ammo, armor, the face, the ARMS weapon grid and the ammo table.
- **Combat details:** zombiemen and shotgun guys drop a clip or shotgun when killed, monsters open the doors they bump into, deaf (ambush) monsters ignore gunfire, shots leave bullet puffs and blood, damage knocks you back, blue armor absorbs half the damage (green a third), and imp fireballs can set off barrels.
- **Doom's rules:** bullets do 5, 10 or 15 damage and the fist 2 to 20. The first pistol or chaingun shot is accurate and refired shots, like shotgun pellets, stray up to about 5.6 degrees. Monsters aim with Doom's wider error and decide to shoot with its missile-range rule. Switching weapons lowers and raises the gun, you auto-switch when out of ammo, pickup messages use Doom's wording, and the status face reacts to hits, weapon pickups and long firing.
- **Screens:** Doom's title picture, the main menu with skull cursor, episode, skill, options and sound menus, message boxes (quit, nightmare, shareware), the Read This! screen and the "Hangar / Finished" intermission with counting stats and par time.
- **View size:** Doom's screen sizes 3 to 11. Smaller views sit in the middle of a `FLOOR7_2` border framed by Doom's `BRDR` bevel, with the weapon scaled to match, and size 11 drops the status bar and lowers the weapon the way Doom's full screen does.
- **Sound and music:** Doom's own sound effects (converted to OGG) for weapons, monsters (sight, pain, death, attacks, idle growls), doors, lifts, switches, pickups, barrels, the menus and the intermission. World sounds use Doom's distance rule (full volume under 200 units, silent past 1200) and a left/centre/right pick, baked as volume x side variants because WoW can't pan or set volume per sound. The title, E1M1 and intermission tracks are Doom's MUS files rendered with a General MIDI soundfont, so they sound like Doom's MIDI, not the original synth. Both are played through WoW's SFX and Music channels, so the in-game volume sliders apply.
- **Skill levels:** the map's per-skill monster and item placement for all five levels, double ammo and half damage on "I'm too young to die", and faster, more aggressive monsters with faster fireballs on Nightmare.

## Limitations

- E1M1 only. Other maps need the converter run on them plus any new specials.
- Not reproduced: Doom's exact random-number table (the RNG is Lua's), the full monster pathing of `P_NewChaseDir`, automap and saved games. The view is 320 columns at best with the 90 degree projection scaled to 640x480; color is shaded per texture strip or floor chunk rather than per pixel from the 8-bit palette.
- WoW cannot capture the mouse, so mouse turning follows the cursor and stops when the cursor leaves the window or reaches the edge of the screen.
- Sprites are clipped per column against the openings of the two-sided lines in front of them (a ledge hides a zombieman's feet), using one depth for the whole sprite, as Doom does. Each column keeps the first 12 openings; in E1M1 no visible sprite is ever behind more.

## Regenerating the generated files

`data_level.lua`, `data_assets.lua` and the `tex/`, `flat/`, `spr/`, `snd/` and `music/` folders are generated from the WAD by `tools/wad2wow.py` (Python 3 with Pillow):

```powershell
python wodoom\tools\wad2wow.py path\to\doom1.wad --out wodoom\AddOns\wodoom
```

Pass `--out` explicitly to be safe; it defaults to `AddOns\wodoom` next to `tools\`. The script writes whatever it generates into that folder.

Sounds need `ffmpeg` (on PATH, in the WinGet install location, or `--ffmpeg <path>`). Music also needs `fluidsynth` and a General MIDI soundfont: unpack the FluidSynth Windows release into `tools\work\music\fluidsynth` and put `GeneralUser-GS.sf2` in `tools\work\music`, or pass `--fluidsynth` and `--soundfont`. Without them the converter skips that part and the addon stays silent. The generated `snd/` and `music/` folders are about 7 MB.

## Offline testing

Needs `pip install lupa pillow`. Run these from the repository root:

```powershell
python tools\test_logic.py
python tools\test_render.py
python tools\harness.py 1056 -3616 90 out.png W:60,E:20
```

CI runs both tests on every push and pull request (`.github/workflows/tests.yml`), and the release workflow runs them before it tags.

- `test_logic.py` runs the gameplay checks (combat, weapon timing, lighting, menus, sounds, doors, triggers, lifts, movement, saved settings, the option sliders, mouse turning, the AddOns list icon and the minimap button with its options checkbox) against a stubbed WoW API. The harness loads the Lua files the toc lists, in its order, then fires `ADDON_LOADED`.
- `test_render.py` draws a set of scenes (the start room in each preset, the barrel room's fence, the ledge zombiemen, screen sizes 8 and 11, the title, main, options and sound menus) and compares each with its PNG in `tools/golden/`. A frame passes when at most 0.5% of its pixels differ, which absorbs last-bit floating point differences between operating systems; a failure writes the frame and a diff image to `tools/golden/out/` (CI uploads them as the `render-diffs` artifact). After an intended change, `python tools\test_render.py --update <scene>` rewrites that golden; look at it before committing it.
- `harness.py <x> <y> <angle> <png> [sequence]` renders one frame to a PNG. The sequence is a list like `W:60` (hold a key for N tics), `USE`, `FIRE` or a plain tic count. Set `WODOOM_COLS=320` to render in hi-res, or `WODOOM_PRESET=dos` (or `hi`, `fast`) to use a preset.

## Files

| Path | Purpose |
|---|---|
| `AddOns/wodoom/` | The addon: the only folder to copy into WoW (about 15 MB, 7 MB zipped). |
| `AddOns/wodoom/wodoom.toc` | Lists the files below in load order, and the `WoDoomDB` saved variable. |
| `AddOns/wodoom/core.lua` | Constants, Doom's light model, level preparation, BSP and collision queries, shared state, saved settings, sound and music. |
| `AddOns/wodoom/game.lua` | Weapons, monsters, skills, doors, lifts, lights and triggers, combat, player movement and mouse turning, the 35 Hz tic loop. |
| `AddOns/wodoom/render.lua` | The window, texture pools, walls, floors and ceilings, sprites, view size and border, weapon, status bar, palette flash. |
| `AddOns/wodoom/ui.lua` | Title, menus (options and sound sliders included), intermission, status face, HU font. |
| `AddOns/wodoom/wodoom.lua` | The frame loop, keyboard and mouse input, `/wodoom`, applying saved settings, setting up the minimap button, and the hooks the offline tests use. |
| `AddOns/wodoom/data_level.lua`, `data_assets.lua` | Generated level and asset tables. |
| `AddOns/wodoom/tex/`, `flat/`, `spr/` | Generated wall textures, floor and ceiling flats, and sprites (`.tga`). |
| `AddOns/wodoom/snd/`, `music/` | Generated sound effects (with volume and side variants) and music (`.ogg`). |
| `AddOns/wodoom/minimap.lua` | The minimap button and its checkbox in Options, AddOns (the client's Settings API). Cross-Faction Translator, Flight Deck and IWIN carry the same code. |
| `AddOns/wodoom/media/` | `icon.tga` for the AddOns list and `minimap.tga` for the minimap button, drawn by `tools/make_icon.py` from the CurseForge avatar `tools/samus-helmet.svg`. |
| `tools/` | Converter, offline harness and tests. Its `work/` folder (the WAD, soundfont and FluidSynth, about 48 MB) is git-ignored. |
| `tools/golden/` | The render test's reference frames. |

## Releasing

`.github/workflows/release.yml` cuts a release whenever a pull request is merged into `main`, or by hand from the Actions tab (Release, Run workflow, with a patch, minor or major bump). It runs the tests, tags the next `v*` version (counting on from the first release, `wodoom-v1.0.0`) and runs [BigWigs' packager](https://github.com/BigWigsMods/packager), which writes the version into the toc in place of `@project-version@`, zips the addon, publishes a GitHub release with a changelog built from the commits, and uploads the same zip to CurseForge.

The addon sits two folders down, in `AddOns/wodoom/`, so `.pkgmeta` packages the repository as `wodoom` and moves that folder's files up to the top of it. The zip holds one `wodoom/` folder with the toc, the Lua, the generated assets, README and LICENSE, and leaves out `tools/` and the `.lnk` shortcut.

The CurseForge upload uses the project ID in `wodoom.toc` (`## X-Curse-Project-ID: 1730713`) and a CurseForge API token in the repository secret `CF_API_TOKEN` (`gh secret set CF_API_TOKEN -R kirbycope/world-of-doom`). Without the token the release still goes to GitHub and the CurseForge step is skipped.

The generated assets (`tex/`, `flat/`, `spr/`, `snd/`, `music/`, `data_*.lua`) must be committed, since CI has no WAD to build them from. Check the licensing note below before publishing.

## Credits and licensing

The Lua code, converter and tools are original work, MIT (see [LICENSE](LICENSE)). Doom's assets, the soundfont and the icon are credited in [CREDITS.md](CREDITS.md).
