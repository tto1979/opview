#!/usr/bin/env python3
"""OpFont, the device's font, from TOP's openpilot (its map branch) into assets/fonts.

The same files but for their weight: all four say 400 (OS/2 usWeightClass). raylib doesn't look at it, Flutter picks a
family's file by it and would draw every weight with the same one.

  python3 scripts/update_font.py PATH/TO/openpilot        (needs fonttools)
"""
import shutil
import sys
from pathlib import Path

from fontTools.ttLib import TTFont

WEIGHTS = {"Regular": 400, "Medium": 500, "SemiBold": 600, "Bold": 700}
OUT = Path(__file__).resolve().parent.parent / "assets" / "fonts"


def main() -> None:
    fonts = Path(sys.argv[1]) / "openpilot" / "selfdrive" / "assets" / "fonts"
    for name, weight in WEIGHTS.items():
        file = f"OpFont-{name}.otf"
        font = TTFont(fonts / file, recalcBBoxes=False, recalcTimestamp=False)
        font["OS/2"].usWeightClass = weight
        if name == "Bold":
            font["OS/2"].fsSelection = font["OS/2"].fsSelection & ~(1 << 6) | 1 << 5  # bold, not regular
            font["head"].macStyle |= 1
        font.save(OUT / file)
        print(f"{file}: weight {weight}, {len(font.getBestCmap())} characters")
    shutil.copy(fonts / "OpFont-OFL.txt", OUT)


if __name__ == "__main__":
    main()
