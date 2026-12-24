#!/usr/bin/env python3
"""The first run's keyboard: the website's six keys with blank faces, each key half way and all the way down, and where
every face is in the picture. Twice the same pictures: HEIC for the Mac app
(skills/blurt/recorder/macos/Sources/BlurtApp/Resources/Keyboard) and WebP for Windows and Linux
(web/apps/desktop/src/keyboard). The letters are drawn by the app (KeyboardPage.swift, KeyboardStep.tsx), in the user's
language and with the user's own shortcuts.

The model is the website's, in the private media repository (blurt-media/site/v2/scene/pad.py; Peep stands on it). To
render again, after Peep or the keys change:

  python3 keyboard.py job DIR > DIR/job.json
  blender -b -P blurt-media/site/v2/scene/pad.py -- DIR/job.json      about 20 minutes; the scene's legends/ folder empty
  uv run --with pillow python keyboard.py pack DIR                     writes both folders (macOS: sips makes the HEIC)

Same size, same names: nothing else changes.
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
DEST = ROOT / "skills/blurt/recorder/macos/Sources/BlurtApp/Resources/Keyboard"
WEB = ROOT / "web/apps/desktop/src/keyboard"
SIZE = (2400, 1500)
CAM = {"pos": [-6.7554, -14.4774, 18.8869], "target": [0.15, 0.0, 0.5], "lens": 50, "shift": [-0.19, 0.055]}
LEFT = 0.33                 # the picture is empty left of this: cut off
KEYS = {                    # each key's part of the picture, with room for its shadow: x0, y0, x1, y1 of the whole
    "fn": (0.473046, 0.503747, 0.882912, 0.926593), "A": (0.431338, 0.497940, 0.606046, 0.774660),
    "V": (0.544608, 0.439313, 0.715646, 0.707727), "C": (0.652521, 0.383407, 0.822663, 0.644020),
    "T": (0.753483, 0.330027, 0.924613, 0.583307), "R": (0.807063, 0.444853, 0.988687, 0.714040)}
DOWN = (40, 100)            # per cent of the way
TRAVEL = 0.42 / 0.92        # pad.py: how far a key goes down, of its height


def job(out: Path) -> dict:
    tasks = [{"cam": CAM, "size": SIZE, "samples": 128, "out": str(out / "still.png"), "info": str(out / "still.json")}]
    tasks += [{"cam": CAM, "size": SIZE, "samples": 80, "press": {k: d / 100}, "crop": box, "out": str(out / f"{k}-{d}.png")}
              for k, box in KEYS.items() for d in DOWN]
    return {"tasks": tasks}


def pack(src: Path) -> None:
    from PIL import Image, ImageChops, ImageFilter
    still = Image.open(src / "still.png").convert("RGBA")
    info = json.loads((src / "still.json").read_text())
    w, h = still.size
    x0 = int(LEFT * w)

    def save(im, name):
        im.save(WEB / f"{name}.webp", quality=88, alpha_quality=90, method=6)
        with tempfile.TemporaryDirectory() as t:
            png = Path(t) / "i.png"
            im.save(png)
            subprocess.run(["sips", "-s", "format", "heic", "-s", "formatOptions", "82", str(png), "--out", str(DEST / f"{name}.heic")],
                           check=True, capture_output=True)

    # the shadow alone: its faint outskirts off, and what is left faded out before the picture ends, so it never stops in
    # a line (the board itself comes within 41 px of the picture's edge and keeps all of its own)
    board = still.crop((x0, 0, w, h))
    a = board.getchannel("A")
    solid = a.point(lambda p: 255 if p > 250 else 0)
    n = 90
    edge = Image.new("L", board.size, 0)
    edge.paste(255, (n, n, board.width - n, board.height - n))
    edge = edge.filter(ImageFilter.BoxBlur(n - 1))
    shadow = ImageChops.multiply(a.point(lambda p: max(0, p - 22) * 255 // 233), edge)
    board.putalpha(ImageChops.lighter(shadow, ImageChops.multiply(a, solid.filter(ImageFilter.MaxFilter(3)))))
    save(board, "keyboard")

    def quad(points):
        return [[round(x - x0, 1), round(y, 1)] for x, y in points]

    keys = {}
    for k, box in KEYS.items():
        at = (int(box[0] * w), int(box[1] * h))
        parts = {}
        for d in DOWN:
            c = Image.open(src / f"{k}-{d}.png").convert("RGBA")
            under = still.crop((*at, at[0] + c.width, at[1] + c.height))
            # only what the press changes, with a soft edge
            diff = ImageChops.difference(c.convert("RGB"), under.convert("RGB")).convert("L")
            mask = diff.point(lambda p: 255 if p > 9 else 0).filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.GaussianBlur(3))
            c.putalpha(ImageChops.multiply(mask, under.getchannel("A").point(lambda p: 255 if p > 250 else 0)))
            parts[d] = c
        boxes = [p.getbbox() for p in parts.values()]
        bb = (min(b[0] for b in boxes), min(b[1] for b in boxes), max(b[2] for b in boxes), max(b[3] for b in boxes))
        for d, c in parts.items():
            save(c.crop(bb), f"key-{k}-{d}")
        top, base = info["keys"][k]["top"], info["keys"][k]["base"]
        keys[k] = {"top": quad(top), "pressed": quad([[a + TRAVEL * (c - a), b + TRAVEL * (d - b)] for (a, b), (c, d) in zip(top, base)]),
                   "box": [at[0] + bb[0] - x0, at[1] + bb[1], bb[2] - bb[0], bb[3] - bb[1]]}
    for to in (DEST, WEB):
        (to / "keyboard.json").write_text(json.dumps({"size": [w - x0, h], "screen": quad(info["screen"]), "keys": keys}, separators=(",", ":")) + "\n")
        print(f"{sum(f.stat().st_size for f in to.iterdir()) // 1024} KB in {to.relative_to(ROOT)}")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("job", "pack"):
        sys.exit(__doc__)
    d = Path(sys.argv[2]).resolve()
    if sys.argv[1] == "job":
        print(json.dumps(job(d), indent=1))
    else:
        DEST.mkdir(parents=True, exist_ok=True)
        WEB.mkdir(parents=True, exist_ok=True)
        pack(d)
