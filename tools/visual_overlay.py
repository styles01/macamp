#!/usr/bin/env python3
"""Blend a 1x MacAMP capture with the matching Winamp 2.91 reference crop."""
from PIL import Image, ImageChops, ImageEnhance
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
REF = ROOT / "references" / "base-2.91-screenshot.png"
OUT = ROOT / "docs" / "element-compare"
OUT.mkdir(parents=True, exist_ok=True)

PANELS = {
    "main": (0, 0, 275, 116),
    "eq": (0, 116, 275, 232),
    "pl": (0, 232, 275, 348),
}

def load_capture(path):
    im = Image.open(path).convert("RGB")
    return im

def save_overlay(name, cap_path):
    ref = Image.open(REF).convert("RGB").crop(PANELS[name])
    cap = load_capture(cap_path).resize((275, 116), Image.Resampling.LANCZOS)
    blend = Image.blend(ref, cap, 0.5)
    diff = ImageChops.difference(ref, cap)
    diff = ImageEnhance.Contrast(diff).enhance(2.0)
    blend.save(OUT / f"overlay-{name}.png")
    diff.save(OUT / f"diff-{name}.png")
    # side-by-side reference | current
    side = Image.new("RGB", (550, 116), (0, 0, 0))
    side.paste(ref, (0, 0)); side.paste(cap, (275, 0))
    side.save(OUT / f"side-{name}.png")
    print(OUT / f"overlay-{name}.png")

if __name__ == "__main__":
    for arg in sys.argv[1:]:
        name, path = arg.split("=", 1)
        save_overlay(name, path)
