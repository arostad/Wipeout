#!/usr/bin/env python3
"""Regenerate the Wipeout icon pack from the approved SVG sources.

Requires: Python 3, Pillow, and rsvg-convert (librsvg).
  python3 icons/generate.py
"""
from __future__ import annotations

import re
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, PngImagePlugin

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent
SOURCE = ROOT / "source"
ICONSET = REPO / "icon" / "AppIcon.iconset"
COMPOSER = ROOT / "AppIcon.icon"
COMPOSER_ASSETS = COMPOSER / "Assets"

LIGHT_TOP = (0xFE, 0x50, 0x00)
LIGHT_BOTTOM = (0xD2, 0x3E, 0x00)
DARK_TOP = (0x30, 0x30, 0x33)
DARK_BOTTOM = (0x00, 0x00, 0x00)

# 16–64 px frames use the dedicated small-glyph SVGs.
SMALL_PX = {16, 32, 64}
ICONSET_SLOTS = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]


def die(message: str) -> None:
    print(f"error: {message}", file=sys.stderr)
    raise SystemExit(1)


def require_rsvg() -> str:
    path = shutil.which("rsvg-convert")
    if not path:
        die("rsvg-convert not found; install librsvg")
    return path


def save_png(image: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    info = PngImagePlugin.PngInfo()
    info.add(b"sRGB", b"\x00")
    image.save(path, pnginfo=info)


def render_svg(svg: Path, size: int) -> Image.Image:
    rsvg = require_rsvg()
    out = subprocess.check_output(
        [rsvg, "-w", str(size), "-h", str(size), "-f", "png", str(svg)]
    )
    from io import BytesIO

    return Image.open(BytesIO(out)).convert("RGBA")


def macos_squircle_mask(size: int) -> Image.Image:
    """Apple-style continuous-corner mask, full-bleed canvas, transparent corners."""
    scale = 4
    big = size * scale
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    # Matches the Big Sur / macOS 26 icon grid: ~22.37% corner radius.
    radius = int(round(big * 0.2237))
    draw.rounded_rectangle([0, 0, big - 1, big - 1], radius=radius, fill=255)
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def apply_squircle(image: Image.Image) -> Image.Image:
    rgba = image.convert("RGBA")
    mask = macos_squircle_mask(rgba.width)
    rgba.putalpha(mask)
    return rgba


# Apple's macOS icon grid: 1024 canvas, 824 body, 100 px margin, 185.4 radius.
DOCK_CANVAS = 1024
DOCK_BODY = 824
DOCK_INSET = (DOCK_CANVAS - DOCK_BODY) // 2
DOCK_RADIUS = 185.4


def macos_dock_body_mask(size: int = DOCK_BODY) -> Image.Image:
    """Rounded-rect mask for the 824 px icon body."""
    scale = 4
    big = size * scale
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    radius = DOCK_RADIUS * (size / DOCK_BODY) * scale
    draw.rounded_rectangle([0, 0, big - 1, big - 1], radius=radius, fill=255)
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def apply_macos_dock_grid(image: Image.Image) -> Image.Image:
    """Place artwork on Apple's Dock/Finder grid, with margin and drop shadow."""
    from PIL import ImageFilter

    body = image.convert("RGBA").resize((DOCK_BODY, DOCK_BODY), Image.Resampling.LANCZOS)
    mask = macos_dock_body_mask(DOCK_BODY)
    body.putalpha(mask)

    canvas = Image.new("RGBA", (DOCK_CANVAS, DOCK_CANVAS), (0, 0, 0, 0))

    def stamp_shadow(offset_y: int, blur: float, opacity: float) -> None:
        shadow = Image.new("RGBA", (DOCK_CANVAS, DOCK_CANVAS), (0, 0, 0, 0))
        blob = Image.new("RGBA", (DOCK_BODY, DOCK_BODY), (0, 0, 0, 255))
        blob.putalpha(mask.point(lambda alpha: int(round(alpha * opacity))))
        shadow.paste(blob, (DOCK_INSET, DOCK_INSET + offset_y), blob)
        canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(radius=blur)))

    # Contact edge, then the softer key shadow. Both stay inside the 100 px margin.
    stamp_shadow(offset_y=4, blur=6, opacity=0.28)
    stamp_shadow(offset_y=12, blur=16, opacity=0.30)
    canvas.paste(body, (DOCK_INSET, DOCK_INSET), body)
    return canvas


def svg_for(variant: str, size: int) -> Path:
    small = size in SMALL_PX or size <= 64
    name = f"Wipeout-{variant}{'-small' if small else ''}.svg"
    path = SOURCE / name
    if not path.is_file():
        die(f"missing source {path}")
    return path


def extract_glyph_svg(src: Path, dest: Path, fill: str) -> None:
    text = src.read_text()
    match = re.search(
        r'<mask id="glyph".*?</mask>',
        text,
        flags=re.DOTALL,
    )
    if not match:
        die(f"no glyph mask in {src}")
    mask = match.group(0)
    dest.write_text(
        f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <!-- USB glyph extracted from {src.name}; geometry unchanged. -->
  <defs>
    {mask}
  </defs>
  <rect x="0" y="0" width="1024" height="1024" fill="{fill}" mask="url(#glyph)"/>
</svg>
'''
    )


def extract_background_svg(src: Path, dest: Path) -> None:
    text = src.read_text()
    gradient = re.search(
        r'<linearGradient id="bg".*?</linearGradient>',
        text,
        flags=re.DOTALL,
    )
    if not gradient:
        die(f"no background gradient in {src}")
    dest.write_text(
        f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <!-- Background extracted from {src.name}; gradient stops unchanged. -->
  <defs>
    {gradient.group(0)}
  </defs>
  <rect x="0" y="0" width="1024" height="1024" fill="url(#bg)"/>
</svg>
'''
    )


def write_composer_icon() -> None:
    COMPOSER_ASSETS.mkdir(parents=True, exist_ok=True)
    extract_background_svg(SOURCE / "Wipeout-light.svg", COMPOSER_ASSETS / "background-light.svg")
    extract_background_svg(SOURCE / "Wipeout-dark.svg", COMPOSER_ASSETS / "background-dark.svg")
    extract_glyph_svg(SOURCE / "Wipeout-light.svg", COMPOSER_ASSETS / "glyph-light.svg", "#FFFFFF")
    extract_glyph_svg(SOURCE / "Wipeout-dark.svg", COMPOSER_ASSETS / "glyph-dark.svg", "#FE5000")

    # First layer is topmost. Glass stays off so the approved flat artwork is unchanged.
    # Do not set a fixed image-name beside image-name-specializations: actool
    # treats the fixed name as the image for every appearance and drops the
    # dark and tinted variants.
    icon_json = """{
  "fill-specializations" : [
    {
      "value" : {
        "linear-gradient" : [
          "srgb:0.99608,0.31373,0.00000,1.00000",
          "srgb:0.82353,0.24314,0.00000,1.00000"
        ]
      }
    },
    {
      "appearance" : "dark",
      "value" : {
        "linear-gradient" : [
          "srgb:0.18824,0.18824,0.20000,1.00000",
          "srgb:0.00000,0.00000,0.00000,1.00000"
        ]
      }
    }
  ],
  "groups" : [
    {
      "layers" : [
        {
          "glass" : false,
          "hidden" : false,
          "image-name-specializations" : [
            {
              "value" : "glyph-light.svg"
            },
            {
              "appearance" : "dark",
              "value" : "glyph-dark.svg"
            },
            {
              "appearance" : "tinted",
              "value" : "glyph-light.svg"
            }
          ],
          "name" : "glyph"
        },
        {
          "glass" : false,
          "hidden" : false,
          "hidden-specializations" : [
            {
              "value" : false
            },
            {
              "appearance" : "tinted",
              "value" : true
            }
          ],
          "image-name-specializations" : [
            {
              "value" : "background-light.svg"
            },
            {
              "appearance" : "dark",
              "value" : "background-dark.svg"
            }
          ],
          "name" : "background"
        }
      ],
      "shadow" : {
        "kind" : "none",
        "opacity" : 0
      },
      "specular" : false,
      "translucency" : {
        "enabled" : false,
        "value" : 0
      }
    }
  ],
  "supported-platforms" : {
    "squares" : "shared"
  }
}
"""
    (COMPOSER / "icon.json").write_text(icon_json)


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    candidates = [
        "/usr/share/texmf/fonts/opentype/public/tex-gyre/texgyreheros-bold.otf"
        if bold
        else "/usr/share/texmf/fonts/opentype/public/tex-gyre/texgyreheros-regular.otf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"
        if bold
        else "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "/Library/Fonts/Helvetica.ttc",
    ]
    for path in candidates:
        if Path(path).is_file():
            return ImageFont.truetype(path, size=size)
    return ImageFont.load_default()


def make_social_preview(icon: Image.Image) -> Image.Image:
    width, height = 1280, 640
    canvas = Image.new("RGB", (width, height), LIGHT_TOP)
    # Soft vertical fade matching the approved light icon.
    px = canvas.load()
    for y in range(height):
        t = 0 if y < height / 2 else (y - height / 2) / (height / 2)
        color = tuple(
            int(LIGHT_TOP[i] + (LIGHT_BOTTOM[i] - LIGHT_TOP[i]) * t) for i in range(3)
        )
        for x in range(width):
            px[x, y] = color

    mark = apply_squircle(icon.resize((360, 360), Image.Resampling.LANCZOS))
    title_font = font(96, bold=True)
    draw = ImageDraw.Draw(canvas)
    title = "Wipeout"
    bbox = draw.textbbox((0, 0), title, font=title_font)
    text_w = bbox[2] - bbox[0]
    text_h = bbox[3] - bbox[1]
    gap = 48
    group_w = mark.width + gap + text_w
    group_h = max(mark.height, text_h)
    left = (width - group_w) // 2
    top = (height - group_h) // 2
    if left < 80 or top < 80 or left + group_w > width - 80 or top + group_h > height - 80:
        die("social preview group is closer than 80 px to an edge")
    canvas.paste(mark, (left, top + (group_h - mark.height) // 2), mark)
    text_x = left + mark.width + gap
    text_y = top + (group_h - text_h) // 2 - bbox[1]
    draw.text((text_x, text_y), title, font=title_font, fill=(255, 255, 255))
    return canvas


def main() -> None:
    require_rsvg()
    for name in (
        "Wipeout-light.svg",
        "Wipeout-light-small.svg",
        "Wipeout-dark.svg",
        "Wipeout-dark-small.svg",
        "Wipeout-profile-light.svg",
        "Wipeout-profile-dark.svg",
    ):
        if not (SOURCE / name).is_file():
            die(f"missing {SOURCE / name}")

    ICONSET.mkdir(parents=True, exist_ok=True)
    (ROOT / "profile").mkdir(parents=True, exist_ok=True)

    light_1024 = render_svg(SOURCE / "Wipeout-light.svg", 1024)
    dark_1024 = render_svg(SOURCE / "Wipeout-dark.svg", 1024)
    light_2048 = render_svg(SOURCE / "Wipeout-light.svg", 2048)
    dark_2048 = render_svg(SOURCE / "Wipeout-dark.svg", 2048)

    save_png(light_1024.convert("RGB"), ROOT / "Wipeout-light-1024.png")
    save_png(dark_1024.convert("RGB"), ROOT / "Wipeout-dark-1024.png")
    save_png(light_2048.convert("RGB"), ROOT / "Wipeout-light-2048.png")
    save_png(dark_2048.convert("RGB"), ROOT / "Wipeout-dark-2048.png")

    light_squircle = apply_squircle(light_1024)
    dark_squircle = apply_squircle(dark_1024)
    save_png(light_squircle, ROOT / "Wipeout-light-1024-squircle.png")
    save_png(dark_squircle, ROOT / "Wipeout-dark-1024-squircle.png")
    save_png(light_squircle, REPO / "icon" / "app.png")

    for filename, size in ICONSET_SLOTS:
        frame = render_svg(svg_for("light", size), size)
        # Older macOS draws the classic .icns itself, so each frame keeps
        # transparent pixels outside the squircle.
        save_png(apply_squircle(frame), ICONSET / filename)

    # Runtime images: full-bleed for the system mask, squircle for in-app,
    # and Apple-grid plates for the Dock / Finder override.
    runtime = REPO / "icon" / "runtime"
    runtime.mkdir(parents=True, exist_ok=True)
    save_png(light_1024.convert("RGB"), runtime / "AppIcon-light.png")
    save_png(dark_1024.convert("RGB"), runtime / "AppIcon-dark.png")
    save_png(light_squircle, runtime / "AppIcon-light-squircle.png")
    save_png(dark_squircle, runtime / "AppIcon-dark-squircle.png")
    save_png(apply_macos_dock_grid(light_1024), runtime / "AppIcon-light-dock.png")
    save_png(apply_macos_dock_grid(dark_1024), runtime / "AppIcon-dark-dock.png")

    save_png(
        render_svg(SOURCE / "Wipeout-profile-light.svg", 2048).convert("RGB"),
        ROOT / "profile" / "Wipeout-profile-light-2048.png",
    )
    save_png(
        render_svg(SOURCE / "Wipeout-profile-dark.svg", 2048).convert("RGB"),
        ROOT / "profile" / "Wipeout-profile-dark-2048.png",
    )

    save_png(make_social_preview(light_1024), ROOT / "social-preview.png")
    write_composer_icon()
    print("generated Wipeout icon pack")


if __name__ == "__main__":
    main()
