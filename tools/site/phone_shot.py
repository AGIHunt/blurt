#!/usr/bin/env python3
"""Writes site/assets/phone/remote-{zh,en}.webp: the phone from the home page's Remote Control section, for the remote/ topic page.
Run it after that phone changes. Needs Playwright with Chromium, and Pillow.

    python3 tools/site/phone_shot.py
"""
import functools, http.server, io, threading
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright

SITE = Path(__file__).resolve().parents[2] / "site"


class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass


s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Quiet, directory=str(SITE)))
threading.Thread(target=s.serve_forever, daemon=True).start()
with sync_playwright() as p:
    b = p.chromium.launch()
    for lang, path in (("zh", ""), ("en", "en/")):
        g = b.new_page(viewport=dict(width=1440, height=900), device_scale_factor=2, reduced_motion="reduce")
        g.goto(f"http://127.0.0.1:{s.server_port}/{path}")
        g.add_style_tag(content="body *{visibility:hidden}#phone,#phone *{visibility:visible}html,body,#cam,section{background:none!important}")
        g.evaluate("document.querySelector('#phone').scrollIntoView({block:'center'})")
        g.wait_for_timeout(1200)
        i = Image.open(io.BytesIO(g.locator("#phone").screenshot(omit_background=True)))
        i.resize((620, round(620 * i.height / i.width)), Image.LANCZOS).save(SITE / f"assets/phone/remote-{lang}.webp", quality=88, method=6)
        print(lang, i.size, i.getpixel((2, 2)))
    b.close()
