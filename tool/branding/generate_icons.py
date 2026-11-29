#!/usr/bin/env python3
"""Renders the ScrollVow mark into the iOS asset catalog.

The mark is a copper "W" under a short bar, drawn from the same geometry the
Flutter widget uses (lib/shared/widgets/sv_logo.dart), so the app icon, the
launch screen and the in-app logo cannot drift apart.

Run from the repository root (requires Pillow):

    python tool/branding/generate_icons.py

Palette: "Obsidian & Copper"
    obsidian  #101114   page background
    graphite  #1C1E23   raised surfaces, icon tile
    copper    #C98B63   accent, the mark
    bone      #EDE5DC   primary text
    ash       #96989F   secondary text
"""
from __future__ import annotations

import os

from PIL import Image, ImageDraw

GRAPHITE = (0x1C, 0x1E, 0x23, 255)
COPPER = (0xC9, 0x8B, 0x63, 255)

# Geometry in a unit square, y pointing down. Keep in sync with sv_logo.dart.
BAR = [(0.405, 0.285), (0.595, 0.285)]
W = [(0.245, 0.395), (0.372, 0.715), (0.500, 0.470), (0.628, 0.715), (0.755, 0.395)]
STROKE = 0.038

SUPERSAMPLE = 4
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def draw_polyline(draw: ImageDraw.ImageDraw, points, size: int, colour) -> None:
    scaled = [(x * size, y * size) for x, y in points]
    width = max(1, round(STROKE * size))
    draw.line(scaled, fill=colour, width=width, joint="curve")
    radius = width / 2
    for x, y in scaled:  # round caps and joins
        draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=colour)


def render(size: int, background) -> Image.Image:
    big = size * SUPERSAMPLE
    image = Image.new("RGBA", (big, big), background)
    draw = ImageDraw.Draw(image)
    draw_polyline(draw, BAR, big, COPPER)
    draw_polyline(draw, W, big, COPPER)
    return image.resize((size, size), Image.LANCZOS)


def save(image: Image.Image, relative_path: str, *, opaque: bool) -> None:
    path = os.path.join(ROOT, relative_path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if opaque:
        # App icons must not carry an alpha channel.
        image = image.convert("RGB")
    image.save(path, format="PNG", optimize=True)
    print(f"wrote {relative_path} ({image.size[0]}x{image.size[1]})")


def main() -> None:
    assets = "ios/Runner/Assets.xcassets"

    save(render(1024, GRAPHITE), f"{assets}/AppIcon.appiconset/AppIcon-1024.png", opaque=True)

    # The launch screen shows only the mark, on the storyboard's obsidian
    # background. 144pt square.
    for scale, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        save(render(144 * scale, (0, 0, 0, 0)), f"{assets}/LaunchImage.imageset/LaunchImage{suffix}.png", opaque=False)

    # README artwork.
    tile = Image.new("RGBA", (512, 512), (0, 0, 0, 0))
    mask = Image.new("L", (512 * SUPERSAMPLE, 512 * SUPERSAMPLE), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, 512 * SUPERSAMPLE - 1, 512 * SUPERSAMPLE - 1), radius=112 * SUPERSAMPLE, fill=255
    )
    tile.paste(render(512, GRAPHITE), (0, 0), mask.resize((512, 512), Image.LANCZOS))
    save(tile, "docs/assets/logo.png", opaque=False)


if __name__ == "__main__":
    main()
