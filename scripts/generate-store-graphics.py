# SPDX-License-Identifier: AGPL-3.0-only
"""Generates the store-listing graphics for Google Play and the Apple App Store.

    docs/store/google-play/   app icon, feature graphic, phone and tablet screenshots
    docs/store/app-store/     iPhone 6.9" and iPad 13" screenshots

The look is the one of the Mumcord website (mumcord.app, repository Mumcord/mumcord-www): the deep
indigo page with its violet glow, the tilted gradient slab with grain behind the phones, the
drawn phone frame (src/components/Phone.astro there), the four-point sparkles, and headlines in
Archivo, expanded and black, in capitals, with one word on a peach sticker. The screenshots are
the app's own, unchanged: the Android set uses Android screenshots from docs/images/screenshots/,
the Apple set iOS screenshots recorded for it (docs/store/app-store/screenshots/). Nothing the script writes is edited by hand; run it
again after a screenshot, the icon master or a caption changes. See the READMEs next to the
images.

Needs Python 3 with Pillow, NumPy and resvg-py, for example in a throwaway virtual environment:

    python3 -m venv /tmp/store-venv
    /tmp/store-venv/bin/pip install pillow numpy resvg-py
    /tmp/store-venv/bin/python scripts/generate-store-graphics.py
"""

import io
import math
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import resvg_py
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SHOTS = ROOT / "docs/images/screenshots"
# The iOS screens of the App Store set, recorded for it on the store's own display sizes (iPhone
# 17 Pro Max, iPad Pro 13-inch) in English with the clock at 9:41; see docs/store/app-store/README.md.
APPLE_SHOTS = ROOT / "docs/store/app-store/screenshots"
ICON = ROOT / "design/icon/mumcord-icon.svg"
ARCHIVO = ROOT / "docs/store/fonts/archivo/Archivo[wdth,wght].ttf"
PLAY = ROOT / "docs/store/google-play"
APPLE = ROOT / "docs/store/app-store"

# Website palette (src/styles/global.css of mumcord-www).
BG = "#17113c"
TEXT = "#f6f0e8"
MUTED = "#b9b1d0"
PEACH = "#ffb08a"
PINK = "#ff8fb8"
LILAC = "#d4abff"
MINT = "#7ff2c9"
STICKER_TEXT = "#1a0f3d"
# The gradient wells of the website's phone page (mob-t1 … mob-t4), one per image in turn.
TONES = [("#ff6fae", "#7a3cff"), ("#ffb08a", "#ff5f6d"), ("#4ad6b0", "#2f6bff"), ("#ffe27a", "#ff8a5c")]
SPARK_COLOURS = [PEACH, MINT, PINK, LILAC]


@dataclass
class Shot:
    """One store screenshot: the app screenshot, a headline (lines of words; a word in [brackets]
    goes on the peach sticker) and a smaller line below it."""

    out: str
    source: str
    headline: list[str]
    subline: str


# Captions describe what the screenshot shows; most of the wording is the website's own.
PLAY_PHONE = [
    Shot("phone-01-channels", "android-channels-voice-bar-dark", ["A tap", "means [join]"],
         "Whoever's talking gets a ring"),
    Shot("phone-02-hold-to-talk", "android-voice-view-ptt-dark", ["Hold to", "[talk]"],
         "Voice activity and always on, too"),
    Shot("phone-03-chat", "android-chat-light", ["Channel", "[chat]"],
         "Replies, mentions, images and GIFs"),
    Shot("phone-04-streams", "android-streams-tile-dark", ["Watch", "[streams]"],
         "A live tile shows up under their name"),
    Shot("phone-05-full-screen", "android-streams-full-screen-dark", ["Goes full", "[screen]"],
         "Screen shares and cameras from your channel"),
    Shot("phone-06-messages", "android-messages-dark", ["Private", "[messages]"],
         "With message requests and blocking"),
    Shot("phone-07-servers", "android-server-list-dark", ["Any Mumble", "[server]"],
         "Nothing changes on the server"),
    Shot("phone-08-themes", "android-themes-light", ["Light, dark", "or [colourful]"],
         "A theme code from the desktop is one paste away"),
]
PLAY_TABLET = [
    Shot("tablet-01-two-columns", "android-tablet-channels-chat-landscape-dark", ["Two", "columns", "on a", "[tablet]"],
         "Channels on the left, chat on the right"),
    Shot("tablet-02-streams", "android-tablet-stream-landscape-dark", ["Watch", "while you", "[talk]"],
         "The stream with the channel chat below it"),
    Shot("tablet-03-mini-window", "android-tablet-mini-window-dark", ["Keep", "[watching]"],
         "A small window floats above chat and channels"),
]
APPLE_IPHONE = [
    Shot("iphone-01-channels", "ios-channels-voice-bar-dark", ["A tap", "means [join]"],
         "Whoever's talking gets a ring"),
    Shot("iphone-02-hold-to-talk", "ios-voice-view-ptt-dark", ["Hold to", "[talk]"],
         "Or let voice activity open the mic"),
    Shot("iphone-03-chat", "ios-chat-light", ["Channel", "[chat]"],
         "Replies, mentions, images and GIFs"),
    Shot("iphone-04-streams", "ios-streams-tile-dark", ["Watch", "[streams]"],
         "A live tile shows up under their name"),
    Shot("iphone-05-full-screen", "ios-streams-full-screen-dark", ["Goes full", "[screen]"],
         "Screen shares and cameras from your channel"),
    Shot("iphone-06-messages", "ios-messages-list-dark", ["Private", "[messages]"],
         "With message requests and blocking"),
    Shot("iphone-07-servers", "ios-server-list-dark", ["Any Mumble", "[server]"],
         "Nothing changes on the server"),
    Shot("iphone-08-themes", "ios-themes-light", ["Light, dark", "or [colourful]"],
         "A theme code from the desktop is one paste away"),
]
APPLE_IPAD = [
    Shot("ipad-01-two-columns", "ios-tablet-channels-chat-landscape-dark", ["Two columns on the [big screen]"],
         "Channels and the voice bar on the left, chat on the right"),
    Shot("ipad-02-streams", "ios-tablet-stream-landscape-dark", ["Watch while you [talk]"],
         "The stream on the right, the channel chat below it"),
    Shot("ipad-03-mini-window", "ios-tablet-mini-window-dark", ["Keep [watching]"],
         "A small window floats above chat and channels"),
    Shot("ipad-04-person", "ios-tablet-person-sheet-dark", ["Set their [volume]"],
         "Tap a person and set their volume just for you"),
]

PLAY_PHONE_SIZE = (1080, 1920)  # 9:16, the size Google recommends
PLAY_TABLET_SIZE = (2560, 1440)  # 16:9
IPHONE_SIZE = (1320, 2868)  # App Store Connect, 6.9-inch display
IPAD_SIZE = (2752, 2064)  # App Store Connect, 13-inch display, landscape


# ── small helpers ─────────────────────────────────────────────────────────────────────────────


def rgb(hex_colour: str) -> tuple[int, int, int]:
    h = hex_colour.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def font(size: float, weight: int, width: int = 100) -> ImageFont.FreeTypeFont:
    f = ImageFont.truetype(str(ARCHIVO), max(1, round(size)))
    f.set_variation_by_axes([weight, width])  # axis order of the file: wght, wdth
    return f


def rounded_mask(size: tuple[int, int], radius: float) -> Image.Image:
    """An anti-aliased rounded rectangle, drawn at four times the size."""
    s = 4
    big = Image.new("L", (size[0] * s, size[1] * s), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, size[0] * s - 1, size[1] * s - 1), radius * s, fill=255)
    return big.resize(size, Image.LANCZOS)


def linear_gradient(size: tuple[int, int], css_deg: float, stops: list[tuple[float, str]]) -> Image.Image:
    """A CSS linear-gradient(css_deg, …) as an RGB image."""
    w, h = size
    a = math.radians(css_deg)
    dx, dy = math.sin(a), -math.cos(a)
    half = (abs(w * dx) + abs(h * dy)) / 2
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    t = (((xs - w / 2) * dx + (ys - h / 2) * dy) / (2 * half) + 0.5).clip(0, 1)
    pos = np.array([p for p, _ in stops], np.float32)
    out = np.zeros((h, w, 3), np.float32)
    for c in range(3):
        out[..., c] = np.interp(t, pos, np.array([rgb(col)[c] for _, col in stops], np.float32))
    return Image.fromarray(out.round().astype(np.uint8), "RGB")


def soft_glow(size: tuple[int, int], centre: tuple[float, float], radii: tuple[float, float],
              colour: str, alpha: float) -> Image.Image:
    """A radial glow like the website's radial-gradient(… at x y, colour, transparent 65%)."""
    w, h = size
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    d = np.sqrt(((xs - centre[0]) / radii[0]) ** 2 + ((ys - centre[1]) / radii[1]) ** 2)
    a = (1 - d / 0.65).clip(0, 1) ** 1.6 * alpha * 255
    layer = Image.new("RGBA", size, rgb(colour) + (0,))
    layer.putalpha(Image.fromarray(a.astype(np.uint8), "L"))
    return layer


_grain_cache: dict[int, Image.Image] = {}


def grain(tile: int) -> Image.Image:
    """The website's grain texture (public/grain.svg there: fractal noise), as an RGB tile."""
    if tile not in _grain_cache:
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{tile}" height="{tile}">'
               '<filter id="n" x="0" y="0" width="100%" height="100%">'
               '<feTurbulence type="fractalNoise" baseFrequency=".85" numOctaves="2" stitchTiles="stitch"/>'
               '<feColorMatrix values="0 0 0 0 .5 0 0 0 0 .5 0 0 0 0 .5 0 0 0 1.1 -.15"/></filter>'
               '<rect width="100%" height="100%" filter="url(#n)"/></svg>')
        img = Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=svg)))).convert("RGBA")
        flat = Image.new("RGB", img.size, (128, 128, 128))
        flat.paste(img, mask=img.getchannel("A"))
        _grain_cache[tile] = flat
    return _grain_cache[tile]


def with_grain(img: Image.Image, opacity: float = 0.55) -> Image.Image:
    """Grain laid over an image in overlay mode, as `.grain::after` does on the website."""
    tile = grain(220)
    noise = Image.new("RGB", img.size)
    for x in range(0, img.width, tile.width):
        for y in range(0, img.height, tile.height):
            noise.paste(tile, (x, y))
    base = img.convert("RGB")
    return Image.blend(base, ImageChops.overlay(base, noise), opacity)


def sparkle(canvas: Image.Image, centre: tuple[float, float], w: float, colour: str, turn: float = 0) -> None:
    """The website's four-point sparkle (.spark in play.css)."""
    pts = [(50, 0), (61, 39), (100, 50), (61, 61), (50, 100), (39, 61), (0, 50), (39, 39)]
    s = 4
    size = math.ceil(w * 1.5) * s
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    off = (size - w * s) / 2
    ImageDraw.Draw(layer).polygon([(off + x / 100 * w * s, off + y / 100 * w * s) for x, y in pts],
                                  fill=rgb(colour) + (255,))
    layer = layer.rotate(turn, resample=Image.BICUBIC).resize((size // s, size // s), Image.LANCZOS)
    canvas.alpha_composite(layer, (round(centre[0] - layer.width / 2), round(centre[1] - layer.height / 2)))


def page_background(size: tuple[int, int]) -> Image.Image:
    """The website's page: deep indigo with a violet glow from the top right."""
    w, h = size
    canvas = Image.new("RGBA", size, rgb(BG) + (255,))
    scale = max(w, h)
    canvas.alpha_composite(soft_glow(size, (w * 0.8, -0.08 * scale), (scale * 0.9, scale * 0.55), "#3a2aa6", 0.7))
    canvas.alpha_composite(soft_glow(size, (w * 0.05, h * 1.02), (scale * 0.6, scale * 0.4), "#3a2aa6", 0.35))
    return canvas


def slab(canvas: Image.Image, box: tuple[float, float, float, float], tone: tuple[str, str], turn: float) -> None:
    """The tilted gradient slab with grain and a soft shadow that sits behind the devices."""
    x0, y0, x1, y1 = box
    w, h = round(x1 - x0), round(y1 - y0)
    radius = min(w, h) * 0.09
    face = with_grain(linear_gradient((w, h), 140, [(0, tone[0]), (1, tone[1])])).convert("RGBA")
    face.putalpha(rounded_mask((w, h), radius))
    pad = round(max(w, h) * 0.25)
    layer = Image.new("RGBA", (w + 2 * pad, h + 2 * pad), (0, 0, 0, 0))
    shadow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
    spread = round(min(w, h) * 0.04)
    mask = rounded_mask((w - 2 * spread, h - 2 * spread), radius)
    shadow.paste((0, 0, 0, 180), (pad + spread, pad + spread + round(h * 0.05), pad + w - spread,
                                  pad + spread + round(h * 0.05) + mask.height), mask)
    shadow = shadow.filter(ImageFilter.GaussianBlur(min(w, h) * 0.06))
    layer.alpha_composite(shadow)
    layer.alpha_composite(face, (pad, pad))
    layer = layer.rotate(turn, resample=Image.BICUBIC, expand=False)
    canvas.alpha_composite(layer, (round(x0 - pad), round(y0 - pad)))


# ── the device frame (Phone.astro on the website) ──────────────────────────────────────────────


def device(shot: Image.Image, frame_w: int, kind: str) -> tuple[Image.Image, tuple[int, int]]:
    """The screenshot in a drawn frame. Returns the frame with its shadow and the offset of the
    frame inside that image. kind is "android", "ios" or "tablet"."""
    if kind == "tablet":
        pad, radius, screen_radius = 0.023, 0.048, 0.026
    else:
        pad, radius, screen_radius = 0.032, 0.155, 0.124
    bezel = round(frame_w * pad)
    screen_w = frame_w - 2 * bezel
    screen_h = round(screen_w * shot.height / shot.width)
    frame_h = screen_h + 2 * bezel
    size = (frame_w, frame_h)

    body = linear_gradient(size, 150, [(0, "#453d8c"), (0.2, "#0b0826"), (0.8, "#0b0826"), (1, "#2b2466")]).convert("RGBA")
    # the thin light edge inside the frame (inset 0 0 0 1px white at 12 %)
    edge = max(1, round(frame_w / 700))
    ring = Image.new("RGBA", size, (255, 255, 255, 31))
    inner = rounded_mask((frame_w - 2 * edge, frame_h - 2 * edge), frame_w * radius - edge)
    hole = Image.new("L", size, 0)
    hole.paste(inner, (edge, edge))
    ring.putalpha(ImageChops.subtract(rounded_mask(size, frame_w * radius), hole))
    body.alpha_composite(ring)

    screen = shot.convert("RGB").resize((screen_w, screen_h), Image.LANCZOS).convert("RGBA")
    # a little light on the glass (linear-gradient(118deg, white 9 % → 0 at 30 %))
    sheen = linear_gradient((screen_w, screen_h), 118, [(0, "#ffffff"), (0.3, "#000000"), (1, "#000000")]).convert("L")
    sheen = sheen.point(lambda v: round(v * 0.09))
    glass = Image.new("RGBA", (screen_w, screen_h), (255, 255, 255, 0))
    glass.putalpha(sheen)
    screen.alpha_composite(glass)
    body.paste(screen, (bezel, bezel), rounded_mask((screen_w, screen_h), frame_w * screen_radius))

    draw = ImageDraw.Draw(body)
    if kind == "android":
        # the punch-hole camera, over the empty top of the app's screenshots
        d, top = frame_w * 0.044, frame_w * 0.068
        cx = frame_w / 2
        draw.ellipse((cx - d / 2, top, cx + d / 2, top + d), fill=rgb("#17123f"))
        r = d / 2 - frame_w * 0.006
        draw.ellipse((cx - r, top + d / 2 - r, cx + r, top + d / 2 + r), fill=rgb("#05031a"))
    elif kind == "tablet":
        d = frame_w * 0.007
        draw.ellipse((frame_w / 2 - d / 2, frame_w * 0.008, frame_w / 2 + d / 2, frame_w * 0.008 + d), fill=rgb("#2b2466"))
    body.putalpha(rounded_mask(size, frame_w * radius))

    # side buttons (Android only; the iPhone frame stays a plain rounded rectangle)
    side = round(frame_w * 0.012) if kind == "android" else 0
    margin = round(frame_w * 0.3)
    out = Image.new("RGBA", (frame_w + 2 * margin, frame_h + 2 * margin), (0, 0, 0, 0))
    # soft shadow: 0 15cqw 26cqw -11cqw rgb(4 2 24 / .85) and 0 4cqw 9cqw -3cqw rgb(4 2 24 / .5)
    deep = (0.06, 0.26, 0.11, 0.85) if kind == "tablet" else (0.15, 0.26, 0.11, 0.85)
    near = (0.015, 0.035, 0.01, 0.5) if kind == "tablet" else (0.04, 0.09, 0.03, 0.5)
    for y, blur, spread, alpha in (deep, near):
        s = round(frame_w * spread)
        sh = Image.new("RGBA", out.size, (4, 2, 24, 0))
        m = Image.new("L", out.size, 0)
        m.paste(rounded_mask((frame_w - 2 * s, frame_h - 2 * s), frame_w * radius),
                (margin + s, margin + s + round(frame_w * y)))
        sh.putalpha(m.point(lambda v: round(v * alpha)).filter(ImageFilter.GaussianBlur(frame_w * blur / 2)))
        out.alpha_composite(sh)
    if side:
        btn = rgb("#2b2466") + (255,)
        bd = ImageDraw.Draw(out)
        x = margin + frame_w - side // 3
        for top_frac, len_frac in ((0.30, 0.08), (0.30 - 0.24 * frame_w / frame_h, 0.08)):
            y0 = margin + frame_h * top_frac
            bd.rounded_rectangle((x, y0, x + side, y0 + frame_h * len_frac), side / 2, fill=btn)
    out.alpha_composite(body, (margin, margin))
    return out, (margin, margin)


def place_device(canvas: Image.Image, shot: Image.Image, frame_w: int, kind: str, x: float, y: float,
                 turn: float = 0) -> tuple[int, int]:
    """Puts the device with its top left corner at (x, y). Returns the frame's size."""
    img, (mx, my) = device(shot, frame_w, kind)
    frame_h = img.height - 2 * my
    if turn:
        img = img.rotate(turn, resample=Image.BICUBIC, expand=False)
    canvas.alpha_composite(img, (round(x - mx), round(y - my)))
    return frame_w, frame_h


def frame_height(shot: Image.Image, frame_w: int, kind: str) -> int:
    pad = 0.023 if kind == "tablet" else 0.032
    bezel = round(frame_w * pad)
    return round((frame_w - 2 * bezel) * shot.height / shot.width) + 2 * bezel


def frame_width_for_height(shot: Image.Image, height: float, kind: str) -> int:
    w = int(height * shot.width / shot.height)
    while frame_height(shot, w, kind) > height:
        w -= 1
    return w


# ── headlines ──────────────────────────────────────────────────────────────────────────────────


def headline_line(text: str, size: float) -> Image.Image:
    """One line of the headline; a word in [brackets] goes on the peach sticker, as the website's
    hero title does with <em>."""
    f = font(size, 900, 125)
    parts: list[tuple[str, bool]] = []
    rest = text
    while "[" in rest:
        before, _, tail = rest.partition("[")
        word, _, rest = tail.partition("]")
        if before:
            parts.append((before, False))
        parts.append((word, True))
    if rest:
        parts.append((rest, False))

    pieces: list[Image.Image] = []
    ascent, descent = f.getmetrics()
    line_h = ascent + descent
    for chunk, em in parts:
        chunk = chunk.upper()
        if not em:
            l, _, r, _ = f.getbbox(chunk)
            img = Image.new("RGBA", (round(r - min(l, 0)), line_h), (0, 0, 0, 0))
            ImageDraw.Draw(img).text((-min(l, 0), 0), chunk, font=f, fill=rgb(TEXT))
            pieces.append(img)
            continue
        # .mob-hero h1 em: padding .02em .16em .07em, radius .14em, peach, -2.5deg, pink hard shadow .07em
        l, t, r, b = f.getbbox(chunk)
        px, pt, pb, rad, sh = size * 0.16, size * 0.02 + (t - size * 0.08), size * 0.07, size * 0.14, size * 0.07
        bw, bh = round(r - l + 2 * px), round(b - t + pt + pb + size * 0.1)
        pad = round(size * 0.25)
        img = Image.new("RGBA", (bw + 2 * pad, bh + 2 * pad), (0, 0, 0, 0))
        d = ImageDraw.Draw(img)
        d.rounded_rectangle((pad + sh, pad + sh, pad + sh + bw, pad + sh + bh), rad, fill=rgb(PINK))
        d.rounded_rectangle((pad, pad, pad + bw, pad + bh), rad, fill=rgb(PEACH))
        d.text((pad + px - l, pad + (bh - (b - t)) / 2 - t), chunk, font=f, fill=rgb(STICKER_TEXT))
        img = img.rotate(2.5, resample=Image.BICUBIC, expand=True)
        # crop to the line's height, keeping the sticker centred on the text
        top = (img.height - line_h) // 2
        pieces.append(img.crop((0, top - round(size * 0.06), img.width, top + line_h + round(size * 0.12))))
    gap = 0
    w = sum(p.width for p in pieces) + gap * (len(pieces) - 1)
    h = max(p.height for p in pieces)
    line = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    x = 0
    for p in pieces:
        line.alpha_composite(p, (x, (h - p.height) // 2))
        x += p.width + gap
    return line


def headline(lines: list[str], size: float, max_w: float) -> tuple[list[Image.Image], float]:
    """The headline lines, shrunk until the widest fits max_w."""
    while True:
        imgs = [headline_line(text, size) for text in lines]
        if max(i.width for i in imgs) <= max_w or size < 20:
            return imgs, size
        size *= 0.95


def draw_text_block(canvas: Image.Image, shot: Shot, x: float, y: float, size: float, max_w: float,
                    align: str) -> float:
    """Headline and subline from (x, y); align "center" means x is the centre. Returns the bottom."""
    lines, size = headline(shot.headline, size, max_w)
    # a little more than the website's 0.98, so the tilted sticker clears the line above
    step = size * 1.1
    for i, img in enumerate(lines):
        lx = x - img.width / 2 if align == "center" else x
        ly = y + i * step + (step - img.height) / 2
        canvas.alpha_composite(img, (round(lx), round(ly)))
    bottom = y + len(lines) * step
    sub_size = size * 0.4
    f = font(sub_size, 500, 100)
    words, rows, row = shot.subline.split(), [], ""
    for word in words:
        test = f"{row} {word}".strip()
        if f.getlength(test) > max_w and row:
            rows.append(row)
            row = word
        else:
            row = test
    rows.append(row)
    draw = ImageDraw.Draw(canvas)
    ty = bottom + size * 0.42
    for r in rows:
        tw = f.getlength(r)
        draw.text((x - tw / 2 if align == "center" else x, ty), r, font=f, fill=rgb(MUTED))
        ty += sub_size * 1.35
    return ty


# ── the compositions ───────────────────────────────────────────────────────────────────────────


def screenshot(name: str) -> Image.Image:
    """An app screenshot by file name without \".png\": the iOS ones of the App Store recording,
    the Android ones from docs/images/screenshots."""
    return Image.open((APPLE_SHOTS if name.startswith("ios-") else SHOTS) / f"{name}.png")


def phone_image(shot: Shot, index: int, size: tuple[int, int], kind: str) -> Image.Image:
    """Headline on top, the phone below it on a tilted slab."""
    w, h = size
    u = w / 1080
    canvas = page_background(size)
    src = screenshot(shot.source)
    text_bottom = draw_text_block(Image.new("RGBA", size), shot, w / 2, 0, 104 * u, w * 0.86, "center")
    top = 96 * u
    phone_top = top + text_bottom + 58 * u
    bottom_margin = 72 * u
    frame_w = min(round(w * 0.8), frame_width_for_height(src, h - phone_top - bottom_margin, kind))
    frame_h = frame_height(src, frame_w, kind)
    fx = (w - frame_w) / 2

    turn = -4 if index % 2 == 0 else 4
    slab(canvas, (fx - frame_w * 0.2, phone_top + frame_h * 0.1, fx + frame_w * 1.2, phone_top + frame_h * 0.9),
         TONES[index % len(TONES)], turn)
    sparks = [((0.07, 0.36), 34), ((0.93, 0.52), 26), ((0.1, 0.86), 22), ((0.9, 0.93), 30)]
    for i, ((sx, sy), sw) in enumerate(sparks):
        sparkle(canvas, (w * sx, phone_top + (h - phone_top) * (sy - 0.3) / 0.7), sw * u,
                SPARK_COLOURS[(i + index) % len(SPARK_COLOURS)], turn=15 * i)
    place_device(canvas, src, frame_w, kind, fx, phone_top)
    draw_text_block(canvas, shot, w / 2, top, 104 * u, w * 0.86, "center")
    return canvas


def tablet_image(shot: Shot, index: int, size: tuple[int, int], layout: str, group: list[Shot]) -> Image.Image:
    """layout "side": headline on the left, the tablet on the right (16:9).
    layout "top": headline on top, the tablet below it (4:3).
    The headline has the same size in every image of the group."""
    w, h = size
    canvas = page_background(size)
    src = screenshot(shot.source)
    tone = TONES[index % len(TONES)]
    turn = -3 if index % 2 == 0 else 3
    if layout == "side":
        u = h / 1080
        margin = 96 * u
        frame_w = frame_width_for_height(src, h - 2.6 * margin, "tablet")
        frame_h = frame_height(src, frame_w, "tablet")
        fx, fy = w - margin - frame_w, (h - frame_h) / 2
        text_w = fx - 2 * margin
        slab(canvas, (fx - frame_w * 0.06, fy + frame_h * 0.1, fx + frame_w * 1.1, fy + frame_h * 0.92), tone, turn)
        head = min(headline(s.headline, 120 * u, text_w)[1] for s in group)
        probe = draw_text_block(Image.new("RGBA", size), shot, margin, 0, head, text_w, "left")
        draw_text_block(canvas, shot, margin, (h - probe) / 2, head, text_w, "left")
        for i, ((sx, sy), sw) in enumerate([((0.05, 0.12), 34), ((0.3, 0.9), 26), ((0.97, 0.08), 28)]):
            sparkle(canvas, (w * sx, h * sy), sw * u, SPARK_COLOURS[(i + index) % len(SPARK_COLOURS)], turn=20 * i)
    else:
        u = w / 2048
        top = 120 * u
        head = min(headline(s.headline, 112 * u, w * 0.86)[1] for s in group)
        text_bottom = draw_text_block(Image.new("RGBA", size), shot, w / 2, 0, head, w * 0.86, "center")
        fy = top + text_bottom + 70 * u
        frame_w = min(round(w * 0.82), frame_width_for_height(src, h - fy - 90 * u, "tablet"))
        frame_h = frame_height(src, frame_w, "tablet")
        fx = (w - frame_w) / 2
        slab(canvas, (fx - frame_w * 0.07, fy + frame_h * 0.12, fx + frame_w * 1.07, fy + frame_h * 0.9), tone, turn)
        draw_text_block(canvas, shot, w / 2, top, head, w * 0.86, "center")
        for i, ((sx, sy), sw) in enumerate([((0.035, 0.3), 34), ((0.965, 0.26), 26), ((0.04, 0.9), 28)]):
            sparkle(canvas, (w * sx, h * sy), sw * u, SPARK_COLOURS[(i + index) % len(SPARK_COLOURS)], turn=20 * i)
    place_device(canvas, src, frame_w, "tablet", fx, fy)
    return canvas


def feature_graphic() -> Image.Image:
    """1024 x 500, like the website's Open Graph image: the icon and name, a big headline, and a
    phone on the slab on the right, cut off at the bottom."""
    w, h = 1024, 500
    canvas = page_background((w, h))
    slab(canvas, (612, 70, 1000, 560), TONES[0], -6)
    shot = Image.open(SHOTS / "android-channels-voice-bar-dark.png")
    place_device(canvas, shot, 268, "android", 690, 64, turn=-5)
    sparkle(canvas, (640, 92), 26, MINT, 10)
    sparkle(canvas, (968, 300), 20, PEACH, 30)
    sparkle(canvas, (585, 430), 16, PINK)

    x = 88
    icon_svg = ICON.read_text()
    icon = Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=icon_svg, width=64, height=64)))).convert("RGBA")
    canvas.alpha_composite(icon, (x, 92))
    draw = ImageDraw.Draw(canvas)
    name = font(40, 800, 100)
    nb = name.getbbox("Mumcord")
    draw.text((x + 80, 92 + 32 - (nb[1] + nb[3]) / 2), "Mumcord", font=name, fill=rgb(TEXT))

    title = font(50, 900, 125)
    y = 190
    for text, colour in (("VOICE CHAT FOR", TEXT), ("ANY MUMBLE", PEACH), ("SERVER", PEACH)):
        b = title.getbbox(text)
        draw.text((x - b[0], y - b[1]), text, font=title, fill=rgb(colour))
        y += 52
    body = font(21, 500, 100)
    draw.text((x, y + 22), "Free and open source, for phones and tablets", font=body, fill=rgb(MUTED))
    return canvas


def icon_512() -> Image.Image:
    # The same square tile as the iOS icon in scripts/generate-app-icons.sh: Play applies its
    # own mask, so the corners are not rounded here. Rendered straight from the vector master.
    svg = ICON.read_text().replace('rx="350"', 'rx="0"')
    return Image.open(io.BytesIO(bytes(resvg_py.svg_to_bytes(svg_string=svg, width=512, height=512)))).convert("RGBA")


def save_flat(img: Image.Image, path: Path) -> None:
    """Both stores refuse an alpha channel in screenshots and the feature graphic."""
    img.convert("RGB").save(path, optimize=True)


def main() -> None:
    for folder in (PLAY, APPLE):
        folder.mkdir(parents=True, exist_ok=True)
        for stale in folder.glob("*.png"):
            stale.unlink()

    icon_512().save(PLAY / "icon-512.png", optimize=True)
    save_flat(feature_graphic(), PLAY / "feature-graphic.png")
    for i, s in enumerate(PLAY_PHONE):
        save_flat(phone_image(s, i, PLAY_PHONE_SIZE, "android"), PLAY / f"{s.out}.png")
    for i, s in enumerate(PLAY_TABLET):
        save_flat(tablet_image(s, i, PLAY_TABLET_SIZE, "side", PLAY_TABLET), PLAY / f"{s.out}.png")
    for i, s in enumerate(APPLE_IPHONE):
        save_flat(phone_image(s, i, IPHONE_SIZE, "ios"), APPLE / f"{s.out}.png")
    for i, s in enumerate(APPLE_IPAD):
        save_flat(tablet_image(s, i, IPAD_SIZE, "top", APPLE_IPAD), APPLE / f"{s.out}.png")


if __name__ == "__main__":
    main()
