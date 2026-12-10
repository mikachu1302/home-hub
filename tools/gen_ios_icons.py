#!/usr/bin/env python3
"""Draws the iPhone app icons from the same geometry as the Android launcher icons (tools/gen_launcher_icons.py):
a lowercase "h" in CRT pixels in the palette's "alive" colour, a cursor block in its action colour, on its background.

    ios/HomeHub/Assets.xcassets/AppIcon.appiconset            the default (neon) icon
    ios/HomeHub/Assets.xcassets/icon_<palette>.appiconset     one alternate icon per other palette
    ios/HomeHub/Assets.xcassets/preview_<palette>.imageset    the small previews Settings > App icon shows
    ios/HomeHub/Assets.xcassets/LaunchBackground.colorset     the launch screen's colour (neon's background)
    ios/alternate-icons.txt + ios/project.yml                 the alternate icon names

iOS shows its own alert on every icon change, so the user picks the icon; it does not follow the palette (AGENTS.md).
Needs Pillow. Run from anywhere after changing a palette: python3 tools/gen_ios_icons.py"""
import json
import pathlib
import re
import shutil
import sys

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gen_launcher_icons as android  # noqa: E402  (the shared geometry and palette parsing)

ROOT = pathlib.Path(__file__).resolve().parent.parent
ASSETS = ROOT / "ios/HomeHub/Assets.xcassets"
DEFAULT = "neon"


def hex_rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def draw(p, size):
    """The icon at size x size pixels: the Android foreground's 108-unit canvas, scaled about its centre."""
    scale = size / 108 * android.SCALE * 1.18  # iOS shows the whole square: the art may be a little larger
    cx = cy = size / 2

    def box(c, r):
        x0, y0 = android.ORIGIN
        x, y = x0 + c * android.UNIT, y0 + r * android.UNIT + android.SHIFT_Y
        return [cx + (x - 54) * scale, cy + (y - 54) * scale, cx + (x + android.PIXEL - 54) * scale, cy + (y + android.PIXEL - 54) * scale]

    cells = android.STEM + android.SHOULDER + android.LEG
    stripes = p.get("stripes")
    colored = []
    for c, r in cells:
        color = stripes[min(len(stripes) - 1, r * len(stripes) // 9)] if stripes else "#" + p["primary"]
        colored.append((box(c, r), hex_rgb(color)))
    colored.append((box(*android.CURSOR), hex_rgb("#" + p["action"])))

    img = Image.new("RGB", (size, size), hex_rgb(p["bg"]))
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    for rect, color in colored:
        pad = 1.2 * scale
        g.rectangle([rect[0] - pad, rect[1] - pad, rect[2] + pad, rect[3] + pad], fill=color + (90,))
    img.paste(glow.filter(ImageFilter.GaussianBlur(2.5 * scale)), (0, 0), glow.filter(ImageFilter.GaussianBlur(2.5 * scale)))
    d = ImageDraw.Draw(img)
    for rect, color in colored:
        d.rectangle(rect, fill=color)
    return img


def iconset(folder, filename):
    return {"images": [{"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
            "info": {"author": "xcode", "version": 1}}


def main():
    text = android.THEME.read_text()
    palettes = [dict(zip(("id", "name", "bg", "surface", "border", "text", "dim", "primary", "action", "soft", "warn"), m))
                for m in android.PALETTE.findall(text)]
    for p in palettes:
        block = text[text.index(f'Palette(\n        "{p["id"]}"'):]
        block = block[: block.index("\n    )")]
        line = next((ln for ln in block.splitlines() if "stripes = listOf(" in ln), None)
        p["stripes"] = ["#" + h for h in re.findall(r"c\(0x(\w+)\)", line)] if line else None

    for f in ASSETS.glob("icon_*.appiconset"):
        shutil.rmtree(f)
    for f in ASSETS.glob("preview_*.imageset"):
        shutil.rmtree(f)
    ASSETS.mkdir(parents=True, exist_ok=True)
    (ASSETS / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    alternates = []
    for p in palettes:
        name = "AppIcon" if p["id"] == DEFAULT else "icon_" + p["id"]
        folder = ASSETS / f"{name}.appiconset"
        folder.mkdir(parents=True, exist_ok=True)
        draw(p, 1024).save(folder / f"{name}.png")
        (folder / "Contents.json").write_text(json.dumps(iconset(folder, f"{name}.png"), indent=2) + "\n")
        if name != "AppIcon":
            alternates.append(name)
        preview = ASSETS / f"preview_{p['id']}.imageset"
        preview.mkdir(parents=True, exist_ok=True)
        draw(p, 180).save(preview / "preview.png")
        (preview / "Contents.json").write_text(json.dumps(
            {"images": [{"filename": "preview.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    neon = next(p for p in palettes if p["id"] == DEFAULT)
    r, g, b = hex_rgb(neon["bg"])
    launch = ASSETS / "LaunchBackground.colorset"
    launch.mkdir(parents=True, exist_ok=True)
    (launch / "Contents.json").write_text(json.dumps({
        "colors": [{"color": {"color-space": "srgb", "components": {"red": f"{r / 255:.3f}", "green": f"{g / 255:.3f}", "blue": f"{b / 255:.3f}", "alpha": "1.000"}},
                    "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    (ROOT / "ios/alternate-icons.txt").write_text(" ".join(alternates) + "\n")
    project = ROOT / "ios/project.yml"
    yml = project.read_text()
    yml = re.sub(r'HOMEHUB_ALTERNATE_ICONS: ".*"', f'HOMEHUB_ALTERNATE_ICONS: "{" ".join(alternates)}"', yml)
    project.write_text(yml)
    print(f"{len(palettes)} icons, {len(alternates)} alternates")


if __name__ == "__main__":
    main()
