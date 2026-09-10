#!/usr/bin/env python3
"""Fetch CC0 3D icons from 3dicons.co, tint them to the ExamSaver palette and
write Flutter resolution variants into flutter_app/assets/icons/.

The upstream renders are 400px WebP on an opaque white background. We take the
"clay" variant — a neutral grey model with the lighting already baked in — and
push its luminance through a brand colour ramp. Tinting a neutral render keeps
the original shading intact, which recolouring the pre-coloured "color" variant
would not: that one is already deep blue, so a hue shift muddies its midtones.

Usage:
    python3 scripts/build_3d_icons.py            # build every icon in ICONS
    python3 scripts/build_3d_icons.py notebook   # build just one

Requires Pillow (pip install Pillow).
"""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

CDN = ("https://bvconuycpdvgzbvbkijl.supabase.co/storage/v1/object/public"
       "/sizes/{id}/dynamic/400/clay.webp")

REPO = Path(__file__).resolve().parent.parent
OUT = REPO / "flutter_app" / "assets" / "icons"
CACHE = REPO / ".cache" / "3dicons"

# The clay renders occupy a narrow, bright slice of the luminance range —
# measured across the set, roughly p5=0.58 / p50=0.82 / p95=0.90. Feeding that
# into a ramp spanning 0..1 leaves every model bunched at the light end and the
# result reads as washed-out periwinkle rather than brand indigo. So stretch
# this fixed window to full range first. Fixed rather than per-icon: a window
# computed per icon would tint each one to a slightly different depth.
NORMALIZE = (0.55, 0.93)

# Luminance ramp, dark end first, against post-stretch values. Derived from
# AppColors: primaryDark #1A1D6E, primary #2D3186, primaryLight #4B50C8. The
# 0.71 stop is where the stretched median lands, so the body of the model reads
# as primary. The stop below primaryDark gives occluded faces somewhere to go,
# and the top stop preserves the specular highlight — clamping it to
# primaryLight flattens the model into a silhouette.
RAMP = [
    (0.00, (0x12, 0x14, 0x3F)),
    (0.30, (0x1A, 0x1D, 0x6E)),
    (0.71, (0x2D, 0x31, 0x86)),
    (0.88, (0x4B, 0x50, 0xC8)),
    (1.00, (0xC9, 0xCB, 0xF2)),
]

# Mint alternative (accent #00E5CC), for icons that read as reward or progress.
RAMP_ACCENT = [
    (0.00, (0x00, 0x3D, 0x38)),
    (0.30, (0x00, 0x8C, 0x7E)),
    (0.71, (0x00, 0xC4, 0xB0)),
    (0.88, (0x00, 0xE5, 0xCC)),
    (1.00, (0xC4, 0xFA, 0xF3)),
]

# Pearl alternative, for icons that sit ON a brand surface rather than on the
# app background — the indigo gradient cards, mainly. The primary ramp tints a
# model to roughly the same indigo as that gradient, so an icon built with it
# vanishes into the card; this inverts the relationship and reads as a white
# ceramic object lit from above. The dark stop stays well clear of #2D3186 so
# the model's own shadowed faces cannot merge with the surface behind them.
RAMP_LIGHT = [
    (0.00, (0x6E, 0x74, 0xD8)),
    (0.30, (0xA8, 0xAD, 0xEA)),
    (0.71, (0xE4, 0xE6, 0xFA)),
    (0.88, (0xF4, 0xF5, 0xFD)),
    (1.00, (0xFF, 0xFF, 0xFF)),
]

# Upstream ids, from the named-id set on 3dicons.co, each with the ramp it is
# tinted through. Pick the ramp by where the icon is PLACED, not by what it
# depicts: RAMP for the app background and white cards, RAMP_LIGHT for the
# indigo gradient, RAMP_ACCENT for a model that should read as reward.
#
# An icon needed on two different surfaces gets two entries under different
# names — the tint is baked into the asset, so one file cannot serve both.
ICONS = {
    "notebook": ("628100-notebook", RAMP),
    "file-text": ("65d841-file-text", RAMP),
    "pencil": ("66b0f8-pencil", RAMP),
    "bulb": ("ddbd61-bulb", RAMP),
    "trophy": ("49654f-trophy", RAMP),
    "target": ("49b6f4-target", RAMP),
    "clock": ("8ef1fa-clock", RAMP),
    "bookmark": ("8c0c80-bookmark", RAMP),
    # On the Quick Quiz gradient, hence the pearl ramp.
    "flash-light": ("637858-flash", RAMP_LIGHT),
}

# Logical size the icon is laid out at, so 1x/2x/3x fall out of one number.
BASE_PX = 96
SCALES = {"": 1.0, "2.0x": 2.0, "3.0x": 3.0}


def fetch(icon_id: str) -> Image.Image:
    """Download a clay render, caching it so reruns do not hit the CDN."""
    CACHE.mkdir(parents=True, exist_ok=True)
    cached = CACHE / f"{icon_id}.webp"
    if not cached.exists():
        import urllib.request
        url = CDN.format(id=icon_id)
        print(f"  fetching {url}")
        with urllib.request.urlopen(url, timeout=30) as r:
            if r.status != 200:
                raise RuntimeError(f"{icon_id}: HTTP {r.status}")
            cached.write_bytes(r.read())
    return Image.open(cached).convert("RGB")


def build_alpha(img: Image.Image) -> Image.Image:
    """Key out the white backdrop, keeping light pixels inside the model.

    A plain white-threshold would punch holes through the clay's own highlights,
    which are also near-white. Flooding inward from the corners instead only
    clears background that is actually connected to the edge.
    """
    w, h = img.size
    # Work on a 1px white border so a model touching the edge cannot trap the
    # fill in a corner and leave the rest of the backdrop opaque.
    padded = Image.new("RGB", (w + 2, h + 2), (255, 255, 255))
    padded.paste(img, (1, 1))

    mask = padded.copy()
    # Fill with magenta: a colour the greyscale clay render cannot contain, so
    # the filled region is unambiguous when we test for it below.
    ImageDraw.floodfill(mask, (0, 0), (255, 0, 255), thresh=40)

    px = mask.load()
    alpha = Image.new("L", (w + 2, h + 2), 255)
    ap = alpha.load()
    for y in range(h + 2):
        for x in range(w + 2):
            if px[x, y] == (255, 0, 255):
                ap[x, y] = 0

    alpha = alpha.crop((1, 1, w + 1, h + 1))
    # Feather by a hair: the flood stops on the render's anti-aliased rim, which
    # would otherwise read as a hard white fringe against a tinted surface.
    return alpha.filter(ImageFilter.GaussianBlur(0.6))


def tint(img: Image.Image, ramp) -> Image.Image:
    """Map the clay render's luminance onto the brand ramp."""
    lo, hi = NORMALIZE
    lut_r, lut_g, lut_b = [], [], []
    for i in range(256):
        t = min(1.0, max(0.0, (i / 255.0 - lo) / (hi - lo)))
        for j in range(len(ramp) - 1):
            t0, c0 = ramp[j]
            t1, c1 = ramp[j + 1]
            if t0 <= t <= t1:
                f = (t - t0) / (t1 - t0) if t1 > t0 else 0.0
                lut_r.append(round(c0[0] + (c1[0] - c0[0]) * f))
                lut_g.append(round(c0[1] + (c1[1] - c0[1]) * f))
                lut_b.append(round(c0[2] + (c1[2] - c0[2]) * f))
                break
        else:  # t sits above the final stop
            lut_r.append(ramp[-1][1][0])
            lut_g.append(ramp[-1][1][1])
            lut_b.append(ramp[-1][1][2])

    grey = img.convert("L")
    # NORMALIZE stretches by ~2.6x, which multiplies the source WebP's
    # quantisation steps by the same factor and contours the smooth models —
    # the bulb's sphere shows it first. A dither breaks the steps up, but it is
    # applied pre-stretch so it gets amplified by that same 2.6x: sigma much
    # above 1 stops reading as smoothing and starts reading as film grain.
    noise = Image.effect_noise(grey.size, 0.8)
    grey = ImageChops.add(grey, noise, 1.0, -128)

    return Image.merge("RGB", (grey.point(lut_r),
                               grey.point(lut_g),
                               grey.point(lut_b)))


def build(name: str, icon_id: str, ramp) -> None:
    print(f"{name} ({icon_id})")
    src = fetch(icon_id)
    rgba = tint(src, ramp)
    rgba.putalpha(build_alpha(src))

    for suffix, scale in SCALES.items():
        size = int(BASE_PX * scale)
        target = OUT / suffix if suffix else OUT
        target.mkdir(parents=True, exist_ok=True)
        path = target / f"{name}.webp"
        # LANCZOS on the 400px master rather than stepping down through the
        # smaller variants, so 1x does not inherit 2x's resampling losses.
        rgba.resize((size, size), Image.LANCZOS).save(
            path, "WEBP", quality=90, method=6)
        print(f"  {path.relative_to(REPO)}  {size}px  {path.stat().st_size:,}B")


def main() -> int:
    wanted = sys.argv[1:] or list(ICONS)
    unknown = [n for n in wanted if n not in ICONS]
    if unknown:
        print(f"unknown icon(s): {', '.join(unknown)}", file=sys.stderr)
        print(f"available: {', '.join(ICONS)}", file=sys.stderr)
        return 1
    for name in wanted:
        build(name, *ICONS[name])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
