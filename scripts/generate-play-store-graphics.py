# SPDX-License-Identifier: AGPL-3.0-only
"""Generates the Google Play store-listing graphics in docs/store/google-play/.

Everything is made from what the repository already has: the icon masters in design/icon/,
the colours and fonts in design/, and the app screenshots in docs/images/screenshots/.
Nothing the script writes is edited by hand; run it again after a master or a screenshot
changes. See docs/store/google-play/README.md.

Needs Python 3 with Pillow and resvg-py, for example in a throwaway virtual environment:

    python3 -m venv /tmp/play-venv && /tmp/play-venv/bin/pip install pillow resvg-py
    /tmp/play-venv/bin/python scripts/generate-play-store-graphics.py
"""

import io
import json
from pathlib import Path

import resvg_py
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
DESIGN = ROOT / "design"
SHOTS = ROOT / "docs/images/screenshots"
OUT = ROOT / "docs/store/google-play"

TOKENS = json.loads((DESIGN / "tokens.json").read_text())
DARK = TOKENS["color"]["dark"]

# Screenshots are padded, never scaled, onto a canvas of the darkest theme background. Play
# wants 16:9 or 9:16; the phone shots are taller than 9:16 and the tablet shots wider than
# 3:4, so a frame of that colour brings them to the ratio without touching the app's pixels.
# 1080 x 1920 is also the size Play recommends for phone screenshots.
PHONE = [
    ("phone-01-channels-voice-bar", "android-channels-voice-bar-dark"),
    ("phone-02-voice-view", "android-voice-view-always-on-dark"),
    ("phone-03-chat", "android-chat-dark"),
    ("phone-04-stream-in-channel", "android-streams-tile-dark"),
    ("phone-05-stream-full-screen", "android-streams-full-screen-dark"),
    ("phone-06-messages", "android-messages-dark"),
    ("phone-07-server-list", "android-server-list-dark"),
    ("phone-08-themes", "android-themes-dark"),
]
PHONE_CANVAS = (1080, 1920)

TABLET = [
    ("tablet-01-channels-chat", "android-tablet-channels-chat-landscape-dark"),
    ("tablet-02-stream", "android-tablet-stream-landscape-dark"),
    ("tablet-03-mini-window", "android-tablet-mini-window-dark"),
    ("tablet-04-channels-chat-portrait", "android-tablet-channels-chat-portrait-dark"),
]
TABLET_LANDSCAPE = (3072, 1728)


def render_svg(svg: str, size: int) -> Image.Image:
    png = resvg_py.svg_to_bytes(svg_string=svg, width=size, height=size)
    return Image.open(io.BytesIO(bytes(png))).convert("RGBA")


def font(path: str, size: int, **axes: int) -> ImageFont.FreeTypeFont:
    f = ImageFont.truetype(str(DESIGN / "fonts" / path), size)
    names = {b"Optical size": "opsz", b"Weight": "wght", b"Width": "wdth"}
    f.set_variation_by_axes([axes[names[a["name"]]] for a in f.get_variation_axes()])
    return f


def icon() -> None:
    # The same square tile as the iOS icon in scripts/generate-app-icons.sh: Play applies its
    # own mask, so the corners are not rounded here. Rendered straight from the vector master.
    svg = (DESIGN / "icon/mumcord-icon.svg").read_text().replace('rx="350"', 'rx="0"')
    render_svg(svg, 512).save(OUT / "icon-512.png", optimize=True)


def glow(size, centre, radius, colour) -> Image.Image:
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    x, y = centre
    ImageDraw.Draw(layer).ellipse((x - radius, y - radius, x + radius, y + radius), fill=colour)
    return layer.filter(ImageFilter.GaussianBlur(radius * 0.45))


def rgba(hex_colour: str, alpha: int | None = None) -> tuple[int, int, int, int]:
    h = hex_colour.lstrip("#")
    a = int(h[6:8], 16) if len(h) == 8 else 255
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a if alpha is None else alpha)


def feature_graphic() -> None:
    w, h = 1024, 500
    canvas = Image.new("RGBA", (w, h), rgba(DARK["bg-servers"]))
    # The backdrop glows of the app (glow-backdrop-1 and -2), stronger so they read at this size.
    canvas.alpha_composite(glow((w, h), (250, 120), 330, rgba(DARK["accent-stop-3"], 90)))
    canvas.alpha_composite(glow((w, h), (860, 440), 300, rgba(DARK["accent-stop-2"], 60)))

    tile = render_svg((DESIGN / "icon/mumcord-icon.svg").read_text(), 220)

    title = font(TOKENS["font"]["display"]["file"], 112, opsz=96, wdth=100, wght=800)
    line = font(TOKENS["font"]["body"]["file"], 34, wdth=100, wght=500)
    name, tagline = "Mumcord", "Voice chat for any Mumble server"

    draw = ImageDraw.Draw(canvas)
    tb = draw.textbbox((0, 0), name, font=title)
    lb = draw.textbbox((0, 0), tagline, font=line)
    gap, text_w = 56, max(tb[2], lb[2])
    group_w = tile.width + gap + text_w
    x0 = (w - group_w) // 2
    canvas.alpha_composite(tile, (x0, (h - tile.height) // 2))

    tx = x0 + tile.width + gap
    title_h, line_h, spacing = tb[3] - tb[1], lb[3] - lb[1], 26
    ty = (h - (title_h + spacing + line_h)) // 2
    draw.text((tx - tb[0], ty - tb[1]), name, font=title, fill=rgba(DARK["text"]))
    draw.text((tx - lb[0], ty + title_h + spacing - lb[1]), tagline, font=line,
              fill=rgba(DARK["text-secondary"]))

    # Play refuses an alpha channel in the feature graphic.
    canvas.convert("RGB").save(OUT / "feature-graphic.png", optimize=True)


def pad(source: str, target: str, size: tuple[int, int]) -> None:
    shot = Image.open(SHOTS / f"{source}.png").convert("RGB")
    if shot.width > size[0] or shot.height > size[1]:
        raise SystemExit(f"{source}: {shot.size} does not fit into {size}")
    canvas = Image.new("RGB", size, rgba(DARK["bg-servers"])[:3])
    canvas.paste(shot, ((size[0] - shot.width) // 2, (size[1] - shot.height) // 2))
    canvas.save(OUT / f"{target}.png", optimize=True)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for stale in OUT.glob("*.png"):
        stale.unlink()
    icon()
    feature_graphic()
    for target, source in PHONE:
        pad(source, target, PHONE_CANVAS)
    for target, source in TABLET:
        portrait = "portrait" in source
        pad(source, target, TABLET_LANDSCAPE[::-1] if portrait else TABLET_LANDSCAPE)


if __name__ == "__main__":
    main()
