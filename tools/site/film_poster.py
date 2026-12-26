"""assets/film-poster.jpg, the READMEs' picture of the film: the site's poster (site/assets/film-poster.jpg) with a white play key on it.

  python3 tools/site/film_poster.py http://localhost:4186/      # where site/ is being served
"""
import io
import pathlib
import sys

from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parents[2]
JS = """() => {
  const f = document.querySelector('.film-b'), k = f.querySelector('.k3'), v = k.querySelector('svg');
  [...k.childNodes].forEach(n => n.nodeType === 3 && n.remove());
  f.style.cssText = 'position:fixed;inset:0;width:1440px;height:810px;border-radius:0;z-index:99999;margin:0;box-shadow:none';
  f.querySelector('img').loading = 'eager'; document.body.append(f);
  k.style.cssText = 'position:absolute;left:120px;top:120px;bottom:auto;width:200px;height:190px;box-sizing:border-box;padding:0 0 46px;display:grid;place-items:center;--k:.8px;--f:#f1f3ef;--up:url(assets/caps/white-up.webp)';
  v.style.cssText = 'width:84px;height:84px;margin:0';
}"""
with sync_playwright() as p:
    b = p.chromium.launch()
    g = b.new_page(viewport=dict(width=1440, height=900), device_scale_factor=2, reduced_motion="reduce")
    g.goto(sys.argv[1])
    g.wait_for_timeout(600)
    g.evaluate(JS)
    g.wait_for_timeout(200)
    g.evaluate("document.querySelector('.film-b .k3').classList.remove('one', 'pre')")
    g.wait_for_timeout(150)
    shot = g.screenshot(clip=dict(x=0, y=0, width=1440, height=810))
    b.close()
Image.open(io.BytesIO(shot)).convert("RGB").resize((1600, 900), Image.LANCZOS).save(ROOT / "assets/film-poster.jpg", quality=88, optimize=True, progressive=True)
