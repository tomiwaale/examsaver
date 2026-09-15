#!/usr/bin/env python3
"""Subset the shipped UI fonts down to the scripts ExamSaver actually renders.

Inter ships ~2,800 glyphs per face covering Vietnamese, full Cyrillic and a
long tail of symbols. The app is English-only (no localisation delegates), so
all of that is download weight a student pays for and never sees. Subsetting
each face to the ranges below takes a ~320KB TTF to ~55KB.

The ranges are deliberately wider than "the characters in lib/": users upload
their own study documents, so text we never wrote still has to render. Greek
is in because science notes use it; Cyrillic and the maths/arrow blocks are
cheap and spare us a tofu report later.

Run after upgrading Inter:
    pip install fonttools brotli
    python3 scripts/subset_fonts.py
"""

import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SRC = REPO / "flutter_app" / "assets" / "fonts"

# Keep in sync with the comment above. Each entry is a Unicode block we are
# willing to pay for.
UNICODES = ",".join([
    "U+0000-00FF",   # Basic Latin + Latin-1 (accented names, ±, ×, ÷, °)
    "U+0100-017F",   # Latin Extended-A
    "U+0180-024F",   # Latin Extended-B
    "U+0370-03FF",   # Greek — α, β, Δ, π, Σ in science notes
    "U+0400-04FF",   # Cyrillic
    "U+2000-206F",   # General punctuation — – — • … ′ ″
    "U+20A0-20BF",   # Currency — ₦ (Naira) lives here
    "U+2100-214F",   # Letterlike — ™ № ℃
    "U+2150-218F",   # Number forms — ½ ¼ ¾
    "U+2190-21FF",   # Arrows — →
    "U+2200-22FF",   # Maths operators — ∞ ≤ ≥ ≠ √ ∑
    "U+2300-23FF",   # Misc technical
    "U+2500-257F",   # Box drawing — ─
    "U+25A0-25FF",   # Geometric shapes — ●
    "U+2600-26FF",   # Misc symbols
    "U+2700-27BF",   # Dingbats — ✓ ✗
    "U+FB00-FB06",   # f-ligatures
])

# Every face declared in pubspec.yaml under the Inter families.
FACES = [
    "Inter-Light",
    "Inter-Regular",
    "Inter-Medium",
    "Inter-SemiBold",
    "Inter-Bold",
    "InterDisplay-Bold",
    "InterDisplay-ExtraBold",
    "InterDisplay-Black",
]


def main() -> int:
    if len(sys.argv) > 1:
        src_dir = Path(sys.argv[1])
    else:
        src_dir = SRC
        print("No source directory given; subsetting the fonts in place.")

    total_before = total_after = 0
    for face in FACES:
        target = SRC / f"{face}.ttf"
        source = src_dir / f"{face}.ttf"
        if not source.exists():
            print(f"!! missing {source}", file=sys.stderr)
            return 1

        before = source.stat().st_size
        subprocess.run(
            [
                sys.executable, "-m", "fontTools.subset", str(source),
                f"--unicodes={UNICODES}",
                # tabular figures (FontFeature.tabularFigures) and Inter's
                # contextual alternates are applied at render time, so the
                # GSUB/GPOS features have to survive the subset.
                "--layout-features=*",
                "--no-hinting",
                f"--output-file={target}",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        after = target.stat().st_size
        total_before += before
        total_after += after
        print(f"  {face:26} {before/1024:8.1f}KB -> {after/1024:7.1f}KB")

    print(f"\n  {'total':26} {total_before/1024:8.1f}KB -> {total_after/1024:7.1f}KB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
