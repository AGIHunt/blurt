#!/usr/bin/env python3
"""Tells Bing, Yandex and the other IndexNow search engines (ChatGPT's search reads Bing's index) that blurt.work's pages changed.

    python3 tools/site/indexnow.py            # print what would be sent
    python3 tools/site/indexnow.py --send     # send it: only after a deploy, when the pages and the key file are live

The key is the name and the content of site/<32 hex digits>.txt: it proves that the sender runs the site, and is meant to be public.
"""
import json, re, sys, urllib.request
from pathlib import Path

SITE = Path(__file__).resolve().parents[2] / "site"
key = next(p.stem for p in SITE.glob("*.txt") if re.fullmatch(r"[0-9a-f]{32}", p.stem))
urls = re.findall(r"<loc>(.*?)</loc>", (SITE / "sitemap.xml").read_text())
body = {"host": "blurt.work", "key": key, "keyLocation": f"https://blurt.work/{key}.txt", "urlList": urls}
print(json.dumps(body, indent=1))
if "--send" in sys.argv:
    assert urllib.request.urlopen(body["keyLocation"]).read().decode().strip() == key, "the key file isn't live yet"
    r = urllib.request.Request("https://api.indexnow.org/indexnow", json.dumps(body).encode(), {"Content-Type": "application/json; charset=utf-8"})
    print(urllib.request.urlopen(r).status)
