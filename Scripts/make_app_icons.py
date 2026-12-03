#!/usr/bin/env python3
"""Generate app-icon candidates for the Journey Store (and only that).

    $ python3 Scripts/make_app_icons.py            # docs/img/icon-candidate-*.png + a contact sheet

Five full-bleed 1024x1024 PNGs. No text in the artwork (an app icon must not carry a word), one
centred mark each, drawn at 2x and resampled so the edges are clean. A Solar2D book takes its icon
from `Icon-osx.icns` / `Icon-win32.ico`; `--install N` writes the chosen candidate there, into the
iOS asset catalogue and the Android mipmaps (adaptive background + a foreground cut from the mark).
"""

from __future__ import annotations

import sys

import argparse
import math
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

SIZE = 1024
SS = 2                     # supersample, then LANCZOS down
OUT = Path(__file__).resolve().parents[1] / "docs" / "img"

CREAM = (247, 243, 234, 255)
CREAM_DEEP = (231, 223, 208, 255)
CREAM_MID = (206, 197, 180, 255)
INK = (17, 21, 28, 255)
INDIGO = (43, 58, 103, 255)
INDIGO_LIGHT = (86, 112, 186, 255)
AMBER = (240, 165, 61, 255)
BLUE = (108, 156, 245, 255)
BLUE_DEEP = (52, 96, 208, 255)
PAPER = (252, 250, 245, 255)

FONTS = [
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/SFNS.ttf",
]


def gradient(size: int, stops: list[tuple[float, tuple[int, int, int, int]]]) -> Image.Image:
    """Vertical gradient from (offset 0..1, colour) stops, stretched over the square."""
    column = Image.new("RGBA", (1, size), stops[0][1])
    for y in range(size):
        t = y / max(1, size - 1)
        colour = stops[-1][1]
        for index in range(len(stops) - 1):
            a, ca = stops[index]
            b, cb = stops[index + 1]
            if a <= t <= b:
                k = (t - a) / max(1e-6, b - a)
                colour = tuple(int(ca[i] + (cb[i] - ca[i]) * k) for i in range(4))
                break
        column.putpixel((0, y), colour)
    return column.resize((size, size), Image.NEAREST)


def glow(size: int, centre: tuple[float, float], radius: float, colour) -> Image.Image:
    """A soft radial highlight, composited over a flat or gradient base."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx, cy = centre
    steps = 48
    for i in range(steps, 0, -1):
        k = i / steps
        r = radius * k
        alpha = int(colour[3] * (1 - k) ** 1.6)
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(colour[0], colour[1], colour[2], alpha))
    return layer


def shadow(size: int, mask: Image.Image, offset: tuple[int, int], blur: float, alpha: int) -> Image.Image:
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    tint = Image.new("RGBA", (size, size), (0, 0, 0, alpha))
    layer.paste(tint, offset, mask)
    return layer.filter(ImageFilter.GaussianBlur(blur))


def layer(size: int) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    image = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    return image, ImageDraw.Draw(image)


def rounded(size: int, box, radius: int, fill) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    image, draw = layer(size)
    draw.rounded_rectangle(box, radius=radius, fill=fill)
    return image, draw


def paste_rotated(base: Image.Image, art: Image.Image, degrees: float, centre: tuple[int, int]) -> None:
    rotated = art.rotate(degrees, resample=Image.BICUBIC, expand=False)
    base.alpha_composite(rotated, (centre[0] - art.width // 2, centre[1] - art.height // 2))


# --------------------------------------------------------------------------- candidates


def candidate_1(size: int) -> Image.Image:
    """The archive: a fanned stack of journey cards, the front one a report with a play mark."""
    base = gradient(size, [(0.0, (250, 247, 240, 255)), (1.0, CREAM_DEEP)])
    base.alpha_composite(glow(size, (size * 0.28, size * 0.18), size * 0.75,
                              (255, 255, 255, 120)))
    unit = size / 1024
    cx, cy = size // 2, size // 2

    def card(w: int, h: int, fill, radius: int) -> Image.Image:
        art, draw = layer(size)
        draw.rounded_rectangle([cx - w // 2, cy - h // 2, cx + w // 2, cy + h // 2],
                               radius=radius, fill=fill)
        return art

    # two cards fanned out behind, then the front one: the fanned edges are what make it a stack
    for degrees, dx, fill, w, h in (
            (-15, -84, (206, 194, 173, 255), int(492 * unit), int(384 * unit)),
            (15, 84, (224, 214, 196, 255), int(492 * unit), int(384 * unit))):
        art = card(w, h, fill, int(42 * unit))
        rotated = art.rotate(degrees, resample=Image.BICUBIC, center=(cx, cy))
        base.alpha_composite(shadow(size, rotated.split()[3],
                                    (int(dx * unit), int(20 * unit)), float(22 * unit), 50))
        base.alpha_composite(rotated, (int(dx * unit), 0))

    front = card(int(536 * unit), int(414 * unit), INDIGO, int(44 * unit))
    base.alpha_composite(shadow(size, front.split()[3], (0, int(24 * unit)),
                                float(28 * unit), 95))
    base.alpha_composite(front)

    ink = ImageDraw.Draw(base)
    # a play mark on a lighter plate, plus two short rules: the movie and the report
    px, py = cx - int(84 * unit), cy
    plate = int(86 * unit)
    ink.rounded_rectangle([px - plate, py - plate, px + plate, py + plate],
                          radius=int(32 * unit), fill=INDIGO_LIGHT)
    tri = int(46 * unit)
    ink.polygon([(px - tri // 2, py - tri), (px - tri // 2, py + tri), (px + tri, py)], fill=PAPER)
    rule_x = cx + int(48 * unit)
    for i, width in enumerate((188, 132)):
        y = cy - int(86 * unit) + i * int(56 * unit)
        ink.rounded_rectangle([rule_x, y, rule_x + int(width * unit), y + int(20 * unit)],
                              radius=int(10 * unit), fill=(255, 255, 255, 205))
    for i, width in enumerate((188, 150)):
        y = cy + int(34 * unit) + i * int(36 * unit)
        ink.rounded_rectangle([rule_x, y, rule_x + int(width * unit), y + int(14 * unit)],
                              radius=int(7 * unit), fill=(255, 255, 255, 120))
    return base


def candidate_2(size: int) -> Image.Image:
    """The journey: a route ring with a start dot and an arrow head on the tangent."""
    base = gradient(size, [(0.0, (24, 29, 39, 255)), (1.0, (10, 13, 19, 255))])
    base.alpha_composite(glow(size, (size * 0.5, size * 0.34), size * 0.72,
                              (90, 130, 230, 90)))
    unit = size / 1024
    cx, cy = size // 2, size // 2
    radius = int(300 * unit)
    width = int(64 * unit)
    ink = ImageDraw.Draw(base)
    # the whole route faintly, then the travelled part bright
    ink.ellipse([cx - radius, cy - radius, cx + radius, cy + radius],
                outline=(37, 46, 68, 255), width=width)
    arc = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(arc).arc([cx - radius, cy - radius, cx + radius, cy + radius],
                            start=135, end=315, fill=INDIGO_LIGHT, width=width)
    base.alpha_composite(arc)
    # a start dot at 135° and an arrow head on the tangent at 315°
    def point(angle_deg: float, r: float) -> tuple[float, float]:
        a = math.radians(angle_deg)
        return cx + r * math.cos(a), cy + r * math.sin(a)

    start = point(135, radius)
    dot = int(44 * unit)
    ink.ellipse([start[0] - dot, start[1] - dot, start[0] + dot, start[1] + dot], fill=AMBER)
    inner = int(17 * unit)
    ink.ellipse([start[0] - inner, start[1] - inner, start[0] + inner, start[1] + inner], fill=INK)

    tip = point(315, radius)
    a = math.radians(315)
    # direction of travel for a clockwise arc
    tx, ty = -math.sin(a), math.cos(a)
    nx, ny = math.cos(a), math.sin(a)
    long_ = int(78 * unit)
    half = int(44 * unit)
    ink.polygon([
        (tip[0] + tx * long_, tip[1] + ty * long_),
        (tip[0] - tx * half + nx * half, tip[1] - ty * half + ny * half),
        (tip[0] - tx * half - nx * half, tip[1] - ty * half - ny * half),
    ], fill=PAPER)
    return base


def two_surfaces_mark(size: int) -> Image.Image:
    """The mark of candidate 3 alone, on transparent: a report page and a blue play disc."""
    unit = size / 1024
    cx, cy = size // 2, size // 2
    page_w, page_h = int(430 * unit), int(560 * unit)
    page_x = cx - int(250 * unit)
    art = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    page = rounded(size, [page_x, cy - page_h // 2, page_x + page_w, cy + page_h // 2],
                   int(46 * unit), PAPER)[0]
    art.alpha_composite(page)
    ink = ImageDraw.Draw(art)
    for i, width in enumerate((250, 190, 220)):
        y = cy - int(150 * unit) + i * int(62 * unit)
        ink.rounded_rectangle([page_x + int(68 * unit), y,
                               page_x + int(68 * unit) + int(width * unit), y + int(22 * unit)],
                              radius=int(11 * unit), fill=(210, 201, 184, 255))
    disc_r = int(250 * unit)
    disc_c = (cx + int(200 * unit), cy + int(60 * unit))
    disc = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    circle = Image.new("L", (size, size), 0)
    ImageDraw.Draw(circle).ellipse([disc_c[0] - disc_r, disc_c[1] - disc_r,
                                    disc_c[0] + disc_r, disc_c[1] + disc_r], fill=255)
    blue = gradient(size, [(0.0, BLUE), (1.0, BLUE_DEEP)])
    disc.paste(blue, (0, 0), circle)
    art.alpha_composite(disc)
    tri = int(92 * unit)
    ink.polygon([(disc_c[0] - tri // 2, disc_c[1] - tri),
                 (disc_c[0] - tri // 2, disc_c[1] + tri),
                 (disc_c[0] + tri, disc_c[1])], fill=PAPER)
    return art


def candidate_3(size: int) -> Image.Image:
    """Two surfaces: the report (a page) and the recording (a blue play disc)."""
    base = gradient(size, [(0.0, (246, 174, 74, 255)), (1.0, (222, 92, 48, 255))])
    base.alpha_composite(glow(size, (size * 0.32, size * 0.2), size * 0.7,
                              (255, 235, 190, 120)))
    unit = size / 1024
    mark = two_surfaces_mark(size)
    base.alpha_composite(shadow(size, mark.split()[3], (int(16 * unit), int(24 * unit)),
                                float(30 * unit), 90))
    base.alpha_composite(mark)
    return base


def candidate_4(size: int) -> Image.Image:
    """A compass: the journal, not the store shelf."""
    base = gradient(size, [(0.0, (250, 247, 241, 255)), (1.0, (233, 225, 210, 255))])
    base.alpha_composite(glow(size, (size * 0.3, size * 0.18), size * 0.7,
                              (255, 255, 255, 130)))
    unit = size / 1024
    cx, cy = size // 2, size // 2
    radius = int(330 * unit)
    outer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    od = ImageDraw.Draw(outer)
    od.ellipse([cx - radius, cy - radius, cx + radius, cy + radius], fill=INK)
    base.alpha_composite(shadow(size, outer.split()[3], (int(10 * unit), int(18 * unit)),
                                float(26 * unit), 70))
    base.alpha_composite(outer)
    inner = ImageDraw.Draw(base)
    inner.ellipse([cx - int(250 * unit), cy - int(250 * unit),
                   cx + int(250 * unit), cy + int(250 * unit)], fill=CREAM)
    needle = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    nd = ImageDraw.Draw(needle)
    half = int(196 * unit)
    thin = int(58 * unit)
    nd.polygon([(cx, cy - half), (cx + thin, cy), (cx, cy + half), (cx - thin, cy)], fill=INDIGO)
    nd.polygon([(cx, cy - half), (cx + thin, cy), (cx - thin, cy)], fill=AMBER)
    base.alpha_composite(needle.rotate(38, resample=Image.BICUBIC, center=(cx, cy)))
    inner = ImageDraw.Draw(base)
    hub = int(40 * unit)
    inner.ellipse([cx - hub, cy - hub, cx + hub, cy + hub], fill=INK)
    inner.ellipse([cx - int(14 * unit), cy - int(14 * unit),
                   cx + int(14 * unit), cy + int(14 * unit)], fill=CREAM)
    return base


def candidate_5(size: int) -> Image.Image:
    """The cloud series: a dotted route to a paper plane."""
    base = gradient(size, [(0.0, (86, 130, 226, 255)), (1.0, (28, 60, 148, 255))])
    base.alpha_composite(glow(size, (size * 0.72, size * 0.2), size * 0.7,
                              (200, 225, 255, 110)))
    unit = size / 1024
    cx, cy = size // 2, size // 2
    ink = ImageDraw.Draw(base)
    # the route: three fading dots climbing to the plane
    points = [(cx - int(300 * unit), cy + int(230 * unit)),
              (cx - int(150 * unit), cy + int(120 * unit)),
              (cx + int(10 * unit), cy + int(80 * unit)),
              (cx + int(150 * unit), cy - int(30 * unit))]
    for index, point in enumerate(points):
        r = int((34 - index * 5) * unit)
        alpha = 255 - index * 30
        ink.ellipse([point[0] - r, point[1] - r, point[0] + r, point[1] + r],
                    fill=(255, 255, 255, alpha))
    # a paper plane, nose up-right
    plane = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    pd = ImageDraw.Draw(plane)
    ox, oy = cx + int(160 * unit), cy - int(140 * unit)
    pd.polygon([(ox + int(130 * unit), oy - int(104 * unit)),
                (ox - int(166 * unit), oy + int(18 * unit)),
                (ox - int(18 * unit), oy + int(36 * unit))], fill=PAPER)
    pd.polygon([(ox + int(130 * unit), oy - int(104 * unit)),
                (ox - int(18 * unit), oy + int(36 * unit)),
                (ox + int(26 * unit), oy + int(148 * unit))], fill=(226, 233, 246, 255))
    base.alpha_composite(shadow(size, plane.split()[3], (int(10 * unit), int(18 * unit)),
                                float(26 * unit), 80))
    base.alpha_composite(plane)
    return base


CANDIDATES = [
    ("archive stack", candidate_1),
    ("route ring", candidate_2),
    ("two surfaces", candidate_3),
    ("compass", candidate_4),
    ("paper plane", candidate_5),
]


def font(size: int) -> ImageFont.ImageFont:
    for path in FONTS:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            continue
    return ImageFont.load_default()


def contact_sheet(icons: list[Image.Image], labels: list[str]) -> Image.Image:
    cell, pad, caption, small_row = 300, 26, 44, 92
    width = pad + len(icons) * (cell + pad)
    height = pad + cell + caption + small_row + pad
    sheet = Image.new("RGBA", (width, height), (248, 246, 241, 255))
    small = font(20)
    draw = ImageDraw.Draw(sheet)
    for index, icon in enumerate(icons):
        x = pad + index * (cell + pad)
        thumb = icon.resize((cell, cell), Image.LANCZOS)
        mask = Image.new("L", (cell * 4, cell * 4), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, cell * 4 - 1, cell * 4 - 1], radius=cell, fill=255)
        mask = mask.resize((cell, cell), Image.LANCZOS)
        sheet.paste(thumb, (x, pad), mask)
        label = f"{index + 1} · {labels[index]}"
        draw.text((x, pad + cell + 10), label, font=small, fill=(40, 42, 48, 255))
        # the same icon at home-screen size: an icon that only works at 1024 is not an icon
        mini = 72
        thumb_mini = icon.resize((mini, mini), Image.LANCZOS)
        mask_mini = Image.new("L", (mini * 4, mini * 4), 0)
        ImageDraw.Draw(mask_mini).rounded_rectangle([0, 0, mini * 4 - 1, mini * 4 - 1],
                                                    radius=mini, fill=255)
        mask_mini = mask_mini.resize((mini, mini), Image.LANCZOS)
        sheet.paste(thumb_mini, (x, pad + cell + caption + 4), mask_mini)
    return sheet


# --------------------------------------------------------------------------- install

ROOT = Path(__file__).resolve().parents[1]
SOLAR2D = ROOT / "Solar2D"
ICONSET = SOLAR2D / "Images.xcassets" / "AppIcon.appiconset"
ANDROID_RES = SOLAR2D / "AndroidResources" / "res"
ANDROID_BACKGROUND = "#EE8B3E"      # the orange the chosen icon bleeds into
ANDROID_FOREGROUND = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
ANDROID_LEGACY = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
ICNS_SIZES = [("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32),
              ("icon_32x32@2x.png", 64), ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
              ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
              ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)]


def flat(icon: Image.Image, size: int) -> Image.Image:
    """iOS/Windows icons carry no alpha channel; resample before dropping it."""
    return icon.resize((size, size), Image.LANCZOS).convert("RGB")


def adaptive_foreground(mark: Image.Image, canvas: int, scale: float = 0.60) -> Image.Image:
    """The mark alone on transparent, inside Android's 66% safe zone."""
    box = mark.getbbox()
    trimmed = mark.crop(box)
    target = int(canvas * scale)
    ratio = min(target / trimmed.width, target / trimmed.height)
    resized = trimmed.resize((max(1, int(trimmed.width * ratio)),
                              max(1, int(trimmed.height * ratio))), Image.LANCZOS)
    out = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    out.alpha_composite(resized, ((canvas - resized.width) // 2, (canvas - resized.height) // 2))
    return out


def install(number: int, dry_run: bool) -> int:
    label, builder = CANDIDATES[number - 1]
    icon = builder(SIZE * SS).resize((SIZE, SIZE), Image.LANCZOS)
    print(f"installing candidate {number} ({label})")
    if dry_run:
        return 0

    # macOS .icns
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "Journey.iconset"
        iconset.mkdir()
        for name, size in ICNS_SIZES:
            flat(icon, size).save(iconset / name)
        proc = subprocess.run(["iconutil", "-c", "icns", str(iconset),
                               "-o", str(SOLAR2D / "Icon-osx.icns")], capture_output=True, text=True)
        if proc.returncode != 0:
            print(f"iconutil failed: {proc.stderr}", file=sys.stderr)
            return 1

    # Windows .ico
    magick = shutil.which("magick") or shutil.which("convert")
    if not magick:
        print("install: ImageMagick is needed for the .ico", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory() as tmp:
        flat(icon, 1024).save(Path(tmp) / "icon.png")
        proc = subprocess.run([magick, str(Path(tmp) / "icon.png"), "-alpha", "off",
                               "-define", "icon:auto-resize=256,128,64,48,32,16",
                               str(SOLAR2D / "Icon-win32.ico")],
                              capture_output=True, text=True)
        if proc.returncode != 0:
            print(f"magick failed: {proc.stderr}", file=sys.stderr)
            return 1

    # iOS asset catalogue: every existing Icon-<px>.png is re-rendered at its own size
    if ICONSET.is_dir():
        for path in sorted(ICONSET.glob("Icon-*.png")):
            try:
                size = int(path.stem.split("-")[1])
            except (IndexError, ValueError):
                continue
            flat(icon, size).save(path)

    # Android: legacy launcher + an adaptive foreground cut from the mark
    mark = two_surfaces_mark(SIZE * SS).resize((SIZE, SIZE), Image.LANCZOS)
    for density, size in ANDROID_LEGACY.items():
        target = ANDROID_RES / f"mipmap-{density}" / "ic_launcher.png"
        if target.parent.is_dir():
            flat(icon, size).save(target)
    for density, size in ANDROID_FOREGROUND.items():
        target = ANDROID_RES / f"mipmap-{density}" / "ic_launcher_foreground.png"
        if target.parent.is_dir():
            adaptive_foreground(mark, size).save(target)
    values = ANDROID_RES / "values" / "values.xml"
    if values.is_file():
        body = values.read_text()
        import re
        body = re.sub(r'(<color name="ic_launcher_background">)[^<]*(</color>)',
                      r'\g<1>' + ANDROID_BACKGROUND + r'\g<2>', body)
        values.write_text(body)

    print("  Solar2D/Icon-osx.icns")
    print("  Solar2D/Icon-win32.ico")
    print(f"  {ICONSET.relative_to(ROOT)} (Icon-*.png)")
    print(f"  {ANDROID_RES.relative_to(ROOT)}/mipmap-*/ic_launcher{{,_foreground}}.png")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--install", type=int, choices=range(1, len(CANDIDATES) + 1),
                        metavar="N", help="write candidate N into the Solar2D book (icns/ico/iOS/Android)")
    parser.add_argument("--dry-run", action="store_true", help="with --install: say it, write nothing")
    options = parser.parse_args(argv)

    OUT.mkdir(parents=True, exist_ok=True)
    icons = []
    for index, (label, builder) in enumerate(CANDIDATES, start=1):
        big = builder(SIZE * SS)
        icon = big.resize((SIZE, SIZE), Image.LANCZOS).convert("RGBA")
        path = OUT / f"icon-candidate-{index}.png"
        icon.save(path)
        icons.append(icon)
        print(f"{path.relative_to(OUT.parents[1])}  ({label})")
    sheet = contact_sheet(icons, [label for label, _ in CANDIDATES])
    sheet_path = OUT / "icon-candidates.png"
    sheet.save(sheet_path)
    print(f"{sheet_path.relative_to(OUT.parents[1])}  (contact sheet, {sheet.width}x{sheet.height})")
    if options.install:
        return install(options.install, options.dry_run)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
