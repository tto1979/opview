#!/usr/bin/env python3
"""The cars' illustrations (drawn by Muse, 1600 x 1000 JPEGs, one for each car openpilot knows) into assets/cars, and which
one each car has into lib/top/ui/car_pictures.dart.

The archive has images/<CAR>.jpg, named as in opendbc, and index.csv with the group of cars that share a picture. Here
each picture is kept once, as wide as a phone needs.

  python3 scripts/update_car_pictures.py PATH/TO/openpilot-car-illustrations.zip        (needs pillow)
"""
import csv
import io
import re
import sys
import zipfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "cars"
CODE = ROOT / "lib" / "top" / "ui" / "car_pictures.dart"
SIZE = (1080, 675)  # 16:10, the width of a phone's screen in pixels
QUALITY = 80


def main() -> None:
    with zipfile.ZipFile(sys.argv[1]) as archive:
        rows = list(csv.DictReader(io.TextIOWrapper(archive.open("index.csv"), "utf-8-sig")))
        cars = {row["fingerprint"]: row["group"] for row in rows}
        files = {Path(name).stem for name in archive.namelist() if name.startswith("images/") and name.endswith(".jpg")}
        if files != set(cars) or len(rows) != len(cars):
            sys.exit(f"index.csv and images/ don't have the same cars: {sorted(files ^ set(cars))}")
        if wrong := [name for name in [*cars, *cars.values()] if not re.fullmatch(r"[A-Z0-9_]+", name)]:
            sys.exit(f"not a car's name: {wrong}")

        pictures: dict[str, bytes] = {}
        for car, group in cars.items():
            data = archive.read(f"images/{car}.jpg")
            if pictures.setdefault(group, data) != data:
                sys.exit(f"{car} has another picture than the rest of {group}")

    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.webp"):
        old.unlink()
    for group, data in sorted(pictures.items()):
        picture = Image.open(io.BytesIO(data)).convert("RGB")
        if picture.width * SIZE[1] != picture.height * SIZE[0]:
            sys.exit(f"{group} isn't 16:10: {picture.size}")
        picture.resize(SIZE, Image.Resampling.LANCZOS).save(OUT / f"{group.lower()}.webp", quality=QUALITY, method=6)

    CODE.write_text("\n".join([
        "// which picture in assets/cars each car has, by its name in opendbc. Made by scripts/update_car_pictures.py: not to be edited here",
        "",
        "const carPictures = <String, String>{",
        *(f"  '{car}': '{group.lower()}'," for car, group in sorted(cars.items())),
        "};",
        "",
    ]))
    size = sum(file.stat().st_size for file in OUT.glob("*.webp"))
    print(f"{len(cars)} cars, {len(pictures)} pictures, {size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
