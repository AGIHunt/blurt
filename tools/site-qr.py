#!/usr/bin/env python3
"""Draw the phone app's download codes: site/assets/qr/{ios,android}.svg (the site, the READMEs) and the same files for
the Windows / Linux app, web/apps/desktop/src/settings/qr. The Mac app draws its own from the same addresses.

    python3 tools/site-qr.py        # needs opencv-python

The codes hold https://blurt.work/ios and /android, which site/_redirects sends to the App Store and the APK, so a
printed or saved code keeps working when a target changes. Each drawing is read back before it is written.
"""
from pathlib import Path

import cv2

ROOT = Path(__file__).resolve().parent.parent
OUT = [ROOT / "site/assets/qr", ROOT / "web/apps/desktop/src/settings/qr"]
QUIET = 4      # modules of white around the code, as the standard asks
INK = "#12171A"


def modules(url):
    params = cv2.QRCodeEncoder_Params()
    params.correction_level = cv2.QRCodeEncoder_CORRECT_LEVEL_M
    grid = cv2.QRCodeEncoder_create(params).encode(url) < 128
    rows, cols = grid.any(1).nonzero()[0], grid.any(0).nonzero()[0]
    return grid[rows[0]:rows[-1] + 1, cols[0]:cols[-1] + 1]


def svg(grid):
    n, size = len(grid), len(grid) + 2 * QUIET
    path = []
    for y in range(n):
        x = 0
        while x < n:
            run = x
            while run < n and grid[y][run]:
                run += 1
            if run > x:
                path.append(f"M{x + QUIET} {y + QUIET}h{run - x}v1h-{run - x}z")
            x = max(run, x + 1)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" width="{size * 8}" height="{size * 8}" '
            f'shape-rendering="crispEdges"><path fill="#fff" d="M0 0h{size}v{size}H0z"/><path fill="{INK}" d="{"".join(path)}"/></svg>\n')


def read(grid):
    image = cv2.copyMakeBorder((~grid).astype("uint8") * 255, *[QUIET] * 4, cv2.BORDER_CONSTANT, value=255)
    return cv2.QRCodeDetector().detectAndDecode(cv2.resize(image, None, fx=8, fy=8, interpolation=cv2.INTER_NEAREST))[0]


for name in ("ios", "android"):
    url = f"https://blurt.work/{name}"
    grid = modules(url)
    assert grid.shape[0] == grid.shape[1] and read(grid) == url, f"{name}: the code doesn't read back as {url}"
    for out in OUT:
        out.mkdir(parents=True, exist_ok=True)
        (out / f"{name}.svg").write_text(svg(grid))
    print(f"{name}.svg  {len(grid)}×{len(grid)}  {url}")
