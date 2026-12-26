#!/usr/bin/env python3
"""Blur money and personal figures in Hmunmawi docs / README screenshots.

This is the single source of truth for those public PNGs. Re-run it against
the raw captures whenever a screenshot is replaced.

Method
------
The blur primitive is the one used by the maker's website's
``scripts/showcase-assets.py`` (promo radius, not the radius-14 static path)::

    region = im.crop(box).filter(ImageFilter.GaussianBlur(28))
    im.paste(region, box[:2])

Coordinate rule (precise per-figure mapping)
--------------------------------------------
Every box is in *file pixels* of the raw capture: ``(x0, y0, x1, y1)``,
passed straight to ``Image.crop``.

Do **not** measure boxes from a scaled overview, a Read-tool grid overlay,
or crowded x-tick labels on a wide shrink. Those systematically shift X
and leave figures unblurred.

Ground truth, in order:

1. Identify WHAT and the Y range from a 1:1 labeled horizontal band.
2. Take 2x nearest-neighbour tiles (~700 px wide) with file-px X/Y rulers
   drawn on the tile.
3. Map one box per figure (or a tight strip when several figures sit on
   one line). Leave non-sensitive chrome sharp (for example crash-free
   99.89 percent, Health 100.0 percent, day-rate text that is not a
   proceeds amount).
4. After blurring, visually inspect 2x after-row crops of the *blurred
   file*. Widen leftover slivers; tighten if a neighbouring label was eaten.
   GaussianBlur(28) is clipped to the box, so a box that includes the
   first letters of a label will smear those letters.

Usage
-----
    python3 scripts/blur_screenshots.py --raw-dir DIR --out-dir DIR
    python3 scripts/blur_screenshots.py --test

``--raw-dir`` is a folder containing ``raw/`` (README captures) and
``guide-raw/`` (GUIDE.md captures), as produced during a 1.7.15 photo
pass. ``--out-dir`` is usually the repo root (files are written under
``docs/images/...``).
"""
from __future__ import annotations

import argparse
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageFilter

RADIUS = 28  # promo / screenshot radius from showcase-assets.py


def blur_box(im: Image.Image, box: tuple[int, int, int, int], radius: int = RADIUS) -> None:
    """Blur one axis-aligned figure in place. *box* is file-px (x0, y0, x1, y1)."""
    x0, y0, x1, y1 = (int(v) for v in box)
    if x1 <= x0 or y1 <= y0:
        raise ValueError(f"empty box: {box}")
    if x0 < 0 or y0 < 0 or x1 > im.width or y1 > im.height:
        raise ValueError(f"box {box} outside {im.width}x{im.height}")
    region = im.crop((x0, y0, x1, y1)).filter(ImageFilter.GaussianBlur(radius))
    im.paste(region, (x0, y0))


# ---------------------------------------------------------------------------
# Per-image specs. Boxes are authored from 2x ruler tiles, then leftover-fixed
# against after-blur crops of the blurred file. Comments name the figure.
# ---------------------------------------------------------------------------

# Sticky Apps header ("12 reviews waiting for your reply") — number only.
REVIEWS_12 = (258, 340, 298, 372)

# Apps sticky header: the card listing unreleased apps (icons, names, status).
UNRELEASED_ROWS = (198, 448, 2611, 601)

SPECS: dict[str, dict] = {
    # README: menu-bar panel (wide menubar crop, ticker trimmed).
    "menubar-popover": {
        "src": "raw/menubar-region-wide.png",
        "dest": "docs/images/menubar-popover.png",
        "crop": (0, 0, 1000, 1245),
        "boxes": [
            (180, 365, 820, 415),   # header amounts / greeting figures
            (175, 875, 820, 945),   # NUMBERS: 17, 162, 6, 23
            (170, 1015, 820, 1110), # lower panel figures
        ],
        # crop is applied *after* blur; boxes are in uncropped source pixels.
        "blur_before_crop": True,
    },
    # Unreferenced legacy filename; same panel, numbers only, no menu-bar chrome.
    "popover": {
        "src": "raw/panel-only.png",
        "dest": "docs/images/popover.png",
        "boxes": [
            (125, 875, 200, 930),  # 17
            (270, 875, 375, 930),  # 162
            (430, 875, 495, 930),  # 6
            (555, 875, 675, 932),  # 23 (includes leftover 3)
        ],
    },
    "real-today": {
        "src": "raw/today.png",
        "dest": "docs/images/real-today.png",
        "boxes": [
            (890, 338, 1630, 400),     # greeting totals
            (1520, 632, 2200, 688),    # mid figures
            (760, 1228, 1220, 1288),   # mid figures
            (200, 1490, 380, 1570),    # left money stack
            (200, 1570, 960, 1970),    # money chart
            (980, 1570, 1780, 1970),   # reach / mid chart
            (1780, 1735, 2580, 1970),  # right chart
        ],
    },
    "today-live": {
        "src": "raw/today.png",
        "dest": "docs/images/today-live.png",
        "alias_of": "real-today",
    },
    "real-apps": {
        "src": "raw/apps.png",
        "dest": "docs/images/real-apps.png",
        "boxes": [
            REVIEWS_12,                # 12 reviews (sticky)
            (2472, 698, 2615, 742),    # star + 4.5
            (2490, 738, 2528, 770),    # 38 (leave "ratings")
            (205, 820, 400, 940),      # downloads
            (780, 820, 990, 940),      # paying
            (1965, 820, 2320, 940),    # conversion
            (195, 980, 400, 1110),     # new subscribers
            (790, 980, 1740, 1175),    # MRR + trend
            (1965, 980, 2340, 1110),   # installs
            (500, 1315, 1574, 1378),   # proceeds row 1
            (500, 1408, 1506, 1468),   # proceeds row 2
            (725, 1748, 786, 1795),    # 102 (leave "sessions")
        ],
    },
    "apps-live": {
        "src": "raw/apps.png",
        "dest": "docs/images/apps-live.png",
        "alias_of": "real-apps",
    },
    "real-automations": {
        "src": "guide-raw/auto-top.png",
        "dest": "docs/images/real-automations.png",
        "boxes": [
            (1160, 1136, 1372, 1184),  # Sample Tours row 1
            (1160, 1220, 1372, 1268),  # Sample Tours row 2
            (1160, 1306, 1372, 1354),  # Sample Tours row 3
            (318, 1730, 528, 1774),    # Sample Tours site
        ],
    },
    "auto-day": {
        "src": "guide-raw/auto-top.png",
        "dest": "docs/images/guide/auto-day.png",
        "alias_of": "real-automations",
    },
    "auto-week": {
        "src": "guide-raw/auto-week.png",
        "dest": "docs/images/guide/auto-week.png",
        "boxes": [
            (595, 505, 845, 555),      # Tue Kayla Short
            (1575, 505, 1845, 555),    # Fri Kayla Short
            (1260, 635, 1515, 685),    # Thu Sample Tours
            (225, 932, 500, 978),      # Mon Sample Tours weekly
            (250, 1286, 440, 1336),    # a name
        ],
    },
    "today-money": {
        "src": "guide-raw/today-money.png",
        "dest": "docs/images/guide/today-money.png",
        "boxes": [
            (270, 400, 460, 470),
            (1265, 400, 1440, 470),
            (2325, 400, 2490, 470),
            (1170, 508, 1290, 552),
            (2210, 508, 2360, 552),
            (2305, 665, 2600, 745),
            (340, 668, 510, 738),
            (1415, 670, 1525, 735),    # 10 (payout)
            (1310, 780, 1450, 830),
            (520, 785, 710, 825),      # leftover (53
            (190, 1060, 580, 1190),
            (800, 1060, 1140, 1190),
            (1980, 1060, 2380, 1190),
            (430, 1255, 700, 1298),    # leftover ₹2 / last payout
            (1310, 1255, 1978, 1298),
            (520, 1638, 1320, 1680),
            (280, 1678, 420, 1712),
            (450, 1705, 1650, 1838),   # $0 / $1,000 used / AI line
        ],
    },
    "today-whatsnew": {
        "src": "guide-raw/today-whatsnew.png",
        "dest": "docs/images/guide/today-whatsnew.png",
        "boxes": [
            (1855, 1674, 2590, 1742),  # status of unreleased apps
            (760, 975, 1080, 1045),    # sale €2.99 / ₹301
            (195, 1230, 275, 1280),    # 17
            (200, 1288, 600, 1390),    # ₹4,006
            (1010, 1288, 1400, 1390),  # 15,153
            (200, 1405, 980, 1575),    # money chart
            (1010, 1405, 1810, 1575),  # reach chart
            (300, 1705, 450, 1745),    # ₹3,799
            (770, 1705, 890, 1745),    # ₹207
        ],
    },
    "today-ai": {
        "src": "guide-raw/today-ai.png",
        "dest": "docs/images/guide/today-ai.png",
        "boxes": [
            (560, 318, 860, 365),      # $40
            (280, 358, 420, 400),      # next $40
            (600, 395, 1340, 432),     # $0 / $36 / $40 plan / Sample Tours
            (480, 425, 800, 468),      # Hmunmawi AI $0 / $2
            (500, 470, 700, 512),      # $1,000 used
            (580, 1655, 760, 1695),    # ₹3,359
            (1040, 1748, 1520, 1788),  # 3,947 / 4,809 / 2,402
            (850, 1770, 1250, 1815),   # 155, 162, 130
            (1040, 1810, 1400, 1850),  # 34, 41, 13
            (280, 1845, 480, 1880),    # Sample Tours
            (1000, 1845, 1680, 1885),  # 2,936 / 2,393 / 2,382
        ],
    },
    "log": {
        "src": "guide-raw/log.png",
        "dest": "docs/images/guide/log.png",
        "boxes": [
            (430, 688, 710, 735),      # @kaylareed.fitlife row 1
            (430, 805, 710, 850),      # row 2
            (420, 918, 655, 960),      # (Kayla Reed) row 1
            (400, 1040, 655, 1088),    # (Kayla Reed) row 2
            (1455, 855, 1850, 905),    # verification code
            (1455, 935, 1880, 990),    # verification link
        ],
    },
    "apps-release": {
        "src": "guide-raw/apps-release.png",
        "dest": "docs/images/guide/apps-release.png",
        "boxes": [
            UNRELEASED_ROWS,
            (512, 1326, 640, 1364),     # downloads a day, before/after
            (512, 1406, 640, 1444),     # downloads a day, before/after
            REVIEWS_12,                # 12 reviews (sticky)
            (2472, 698, 2615, 742),    # star + 4.5
            (2490, 738, 2528, 770),    # 38 (leave "ratings")
            (200, 850, 340, 930),      # 38 downloads
            (790, 850, 930, 930),      # 12 paying
            (1960, 848, 2220, 935),    # 13.1%
            (200, 1010, 340, 1085),    # 22
            (780, 1010, 1140, 1088),   # ₹9,141
            (1005, 1080, 1205, 1114),  # trend ₹6,921–₹10,366
            (1400, 1010, 1600, 1085),  # 1.3K
            (1960, 1010, 2180, 1085),  # 3.4K
            (825, 1320, 1160, 1375),   # proceeds ₹219.77→₹417.84
            (825, 1400, 1160, 1455),   # proceeds ₹225.43→₹192.30
            (725, 1748, 786, 1795),    # 102 (leave "sessions")
        ],
    },
    "apps-quality": {
        "src": "guide-raw/apps-quality.png",
        "dest": "docs/images/guide/apps-quality.png",
        "boxes": [
            UNRELEASED_ROWS,
            (512, 840, 640, 878),       # downloads a day, before/after
            (512, 920, 640, 958),       # downloads a day, before/after
            REVIEWS_12,
            (825, 845, 1160, 890),     # proceeds 1
            (825, 915, 1160, 965),     # proceeds 2
            (725, 1272, 786, 1318),    # 102
            (180, 1805, 420, 1885),    # 984 (clipped at window bottom)
            (200, 1855, 650, 1915),    # FREE4EVER / 1,000
        ],
    },
    "apps-growth": {
        "src": "guide-raw/apps-growth.png",
        "dest": "docs/images/guide/apps-growth.png",
        "boxes": [
            UNRELEASED_ROWS,
            REVIEWS_12,
            (380, 1472, 430, 1502),    # 21 product-page visitors
            (725, 1472, 760, 1502),    # 6 App Store taps
            (250, 1588, 360, 1650),    # 41
            (700, 1588, 810, 1650),    # 15
            (1180, 1588, 1260, 1650),  # 6 downloads
            (1160, 1648, 1320, 1700),  # of 80
            (1650, 1588, 1780, 1650),  # 81
            (2140, 1580, 2460, 1655),  # ≈₹6,646
            (200, 1855, 285, 1900),    # 34 users
        ],
    },
    "apps-paying": {
        "src": "guide-raw/apps-paying.png",
        "dest": "docs/images/guide/apps-paying.png",
        "boxes": [
            UNRELEASED_ROWS,
            REVIEWS_12,
            (222, 652, 250, 688),      # 9 weekly
            (370, 652, 400, 688),      # 3 yearly
            (515, 652, 554, 688),      # 82 lifetime
            (200, 850, 370, 925),      # 27%
            (450, 920, 660, 965),      # 144 of 532
            (1000, 850, 1150, 925),    # 8%
            (1180, 920, 1400, 965),    # 43 of 508
            (1800, 850, 1960, 925),    # 4%
            (1980, 915, 2260, 965),    # day 28 · 15 of 357
            (875, 1148, 1028, 1182),   # 17 of 26 (header)
            (200, 1210, 360, 1285),    # 24
            (430, 1285, 505, 1328),    # 17 in first week
            (680, 1285, 735, 1328),    # 26 started
            (1000, 1210, 1120, 1285),  # 2 failed
            (1402, 1280, 1452, 1328),  # recovered 2, 0 lost
            (1965, 1280, 2022, 1328),  # refunded out of 92
            (205, 1510, 236, 1554),    # 1 yearly started
            (380, 1390, 485, 1440),    # 36%
            (200, 1435, 330, 1480),    # 73 started
            (500, 1435, 655, 1480),    # 25 of 69
            (720, 1390, 835, 1440),    # 22%
            (900, 1435, 1055, 1480),   # 15 of 67
            (1080, 1390, 1190, 1440),  # 14%
            (1280, 1435, 1410, 1480),  # 8 of 57
            (1420, 1390, 1525, 1440),  # 6%
            (1600, 1435, 1750, 1480),  # 3 of 48
            (200, 1688, 530, 1770),    # 17,418
            (980, 1688, 1290, 1770),   # 1,909
            (1220, 1760, 1290, 1810),  # 11% (leave "page")
            (1760, 1688, 2050, 1770),  # 263
            (1980, 1760, 2100, 1810),  # 14%
        ],
    },
    "apps-discovery": {
        "src": "guide-raw/apps-discovery.png",
        "dest": "docs/images/guide/apps-discovery.png",
        "boxes": [
            UNRELEASED_ROWS,
            REVIEWS_12,
            (150, 630, 2000, 710),     # leftover weekly counts from previous section
            (200, 888, 530, 970),      # 17,418
            (980, 888, 1290, 970),     # 1,909
            (1220, 960, 1290, 1010),   # 11%
            (1760, 888, 2050, 970),    # 263
            (1980, 960, 2120, 1010),   # 14%
            (298, 1135, 700, 1200),    # US counts
            (850, 1135, 1250, 1205),   # Germany
            (1480, 1135, 2000, 1185),  # Japan
            (2100, 1135, 2580, 1185),  # UK
            (455, 1240, 575, 1288),    # 358
            (700, 1245, 790, 1288),    # 42
            (630, 1368, 705, 1420),    # 157
            (710, 1368, 785, 1420),    # 61%
            (1240, 1365, 1310, 1425),  # 47
            (1310, 1365, 1380, 1425),  # 18%
            (1775, 1365, 1865, 1425),  # 41
            (1865, 1365, 1970, 1425),  # 16%
            (2420, 1365, 2490, 1425),  # 13
            (2500, 1365, 2580, 1425),  # 5%
            (200, 1565, 245, 1610),    # 9 active
        ],
    },
    "offer-codes": {
        "src": "guide-raw/offer-codes-full.png",
        "dest": "docs/images/guide/offer-codes.png",
        "blur_before_crop": True,
        "crop": (150, 770, 2640, 1235),  # tight card, no window chrome
        "boxes": [
            (200, 888, 410, 965),      # 984
            (200, 968, 500, 1015),     # FREE4EVER left of 1,000 (leave "expire")
            (200, 1030, 360, 1080),    # OFF60
            (350, 1030, 600, 1080),    # 0 of 10,000
            (500, 1135, 720, 1175),    # 1 win-back weekly
            (500, 1172, 720, 1212),    # 1 win-back yearly
        ],
    },
}

# Alias specs share boxes with another spec (same raw, same figures).
for _name, _spec in list(SPECS.items()):
    alias = _spec.get("alias_of")
    if alias:
        _spec["boxes"] = SPECS[alias]["boxes"]
        _spec["crop"] = SPECS[alias].get("crop")
        _spec["blur_before_crop"] = SPECS[alias].get("blur_before_crop", False)


def render_one(spec: dict, raw_dir: Path) -> Image.Image:
    src = raw_dir / spec["src"]
    if not src.is_file():
        raise FileNotFoundError(src)
    im = Image.open(src).convert("RGBA")
    crop = spec.get("crop")
    before = spec.get("blur_before_crop", False)
    if crop and not before:
        im = im.crop(crop)
    for box in spec["boxes"]:
        blur_box(im, box)
    if crop and before:
        im = im.crop(crop)
    return im


def build(raw_dir: Path, out_dir: Path, only: list[str] | None = None) -> list[Path]:
    written: list[Path] = []
    names = only or list(SPECS)
    for name in names:
        if name not in SPECS:
            raise SystemExit(f"unknown image {name!r}")
        spec = SPECS[name]
        im = render_one(spec, raw_dir)
        dest = out_dir / spec["dest"]
        dest.parent.mkdir(parents=True, exist_ok=True)
        im.save(dest)
        print(f"{spec['dest']}  {im.width}x{im.height}  {dest.stat().st_size // 1024} KB  ({len(spec['boxes'])} boxes)")
        written.append(dest)
    return written


def _synthetic_test() -> None:
    """Always-on unit test: the primitive blurs inside the box and only there."""
    im = Image.new("RGB", (200, 80), (20, 20, 20))
    for x in range(20, 80):
        for y in range(20, 50):
            im.putpixel((x, y), (240, 240, 240))
    # a control figure that must stay sharp
    for x in range(120, 180):
        for y in range(20, 50):
            im.putpixel((x, y), (240, 240, 240))
    box = (18, 18, 82, 52)
    blur_box(im, box, radius=8)
    # inside the box, the white block is no longer uniform white
    region = [im.getpixel((x, y)) for x in range(25, 75) for y in range(25, 45)]
    if all(p == (240, 240, 240) for p in region):
        raise AssertionError("blur did not change pixels inside the box")
    # control figure untouched
    control = [im.getpixel((x, y)) for x in range(125, 175) for y in range(25, 45)]
    if any(p != (240, 240, 240) for p in control):
        raise AssertionError("blur leaked outside its box")
    # out-of-bounds must raise
    try:
        blur_box(im, (0, 0, 999, 10))
    except ValueError:
        pass
    else:
        raise AssertionError("out-of-bounds box was accepted")
    print("test: synthetic blur primitive OK")


def _spec_tests(raw_dir: Path | None) -> None:
    _synthetic_test()
    # every box is well-formed; when raws exist, also check they fit the file
    for name, spec in SPECS.items():
        boxes = spec["boxes"]
        if not boxes:
            raise AssertionError(f"{name} has no boxes")
        for box in boxes:
            x0, y0, x1, y1 = box
            if x1 <= x0 or y1 <= y0:
                raise AssertionError(f"{name} empty box {box}")
        if raw_dir is None:
            continue
        src = raw_dir / spec["src"]
        if not src.is_file():
            print(f"test: skip in-bounds for {name} (no {src})")
            continue
        im = Image.open(src)
        crop = spec.get("crop") if not spec.get("blur_before_crop", False) else None
        w, h = (crop[2] - crop[0], crop[3] - crop[1]) if crop else im.size
        # boxes for blur_before_crop are in source pixels
        bw, bh = im.size if spec.get("blur_before_crop", False) or not spec.get("crop") else (w, h)
        if spec.get("blur_before_crop", False) or not spec.get("crop"):
            bw, bh = im.size
        else:
            bw, bh = w, h
        for box in boxes:
            x0, y0, x1, y1 = box
            if x0 < 0 or y0 < 0 or x1 > bw or y1 > bh:
                raise AssertionError(f"{name} box {box} outside {bw}x{bh}")
        print(f"test: {name}  {len(boxes)} boxes in bounds of {bw}x{bh}")
    print("test: all specs OK")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--raw-dir", type=Path, help="Folder containing raw/ and guide-raw/")
    p.add_argument("--out-dir", type=Path, help="Repo root (writes docs/images/...)")
    p.add_argument("--only", nargs="*", help="Build only these spec names")
    p.add_argument("--test", action="store_true", help="Run unit + in-bounds tests")
    args = p.parse_args()
    if args.test:
        _spec_tests(args.raw_dir)
        return 0
    if not args.raw_dir or not args.out_dir:
        p.error("--raw-dir and --out-dir are required unless --test")
    build(args.raw_dir, args.out_dir, args.only)
    return 0


if __name__ == "__main__":
    sys.exit(main())
