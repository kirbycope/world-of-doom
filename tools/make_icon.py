"""Draw WoDoom's icons from its CurseForge avatar, Delapouite's "Samus helmet".

The icon (tools/samus-helmet.svg, CC BY 3.0, https://game-icons.net/1x1/delapouite/samus-helmet.html)
is drawn white on a dark square as AddOns/wodoom/media/icon.tga, which the toc names as its
IconTexture, and white on transparent as AddOns/wodoom/media/minimap.tga, the minimap
button. Rendered by rsvg-convert (Homebrew librsvg) at 4x and downsampled with Pillow to 64x64
uncompressed 32-bit TGAs. Run with the GitHub-root venv's Python:

    ../.venv/bin/python3 tools/make_icon.py
"""

import io
import re
import subprocess
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "tools" / "samus-helmet.svg"
MEDIA = ROOT / "AddOns" / "wodoom" / "media"
SIZE = 64
SCALE = 4
INSET = 48  # viewBox units of dark margin round the helmet
MINIMAP_INSET = 24  # the minimap icon has no background, so less margin


def svg(background, inset):
    # game-icons.net SVGs are a black square and then the white shape; keep the shape only.
    shape = re.findall(r'<path fill="#fff" d="([^"]+)"', SOURCE.read_text())[0]
    scale = (512 - 2 * inset) / 512
    bg = '<rect width="512" height="512" fill="url(#bg)"/>' if background else ""
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><defs>'
        '<radialGradient id="bg" cx="50%" cy="40%" r="75%">'
        '<stop offset="0" stop-color="#3b3024"/><stop offset="1" stop-color="#0c0a08"/>'
        '</radialGradient></defs>' + bg +
        f'<path transform="translate({inset} {inset}) scale({scale})" fill="#fff" d="{shape}"/></svg>'
    )


def render(source, out):
    png = subprocess.run(
        ["rsvg-convert", "-w", str(SIZE * SCALE), "-h", str(SIZE * SCALE), "-f", "png"],
        input=source.encode(), capture_output=True, check=True,
    ).stdout
    icon = Image.open(io.BytesIO(png)).convert("RGBA").resize((SIZE, SIZE), Image.LANCZOS)
    icon.save(out, compression=None)
    print(out.relative_to(ROOT), icon.size)


def main():
    MEDIA.mkdir(parents=True, exist_ok=True)
    render(svg(True, INSET), MEDIA / "icon.tga")
    render(svg(False, MINIMAP_INSET), MEDIA / "minimap.tga")


if __name__ == "__main__":
    main()
