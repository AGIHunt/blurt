#!/usr/bin/env python3
"""Writes blurt.work: the home page (site/index.html in Chinese, site/en/index.html) from the copy and markup below, the topic pages
from topics.py, and what search engines and AI assistants read (sitemap.xml, 404.html, the structured data in every page).

    python3 tools/site/build.py            # write both pages
    python3 tools/site/build.py --check    # fail if the pages in site/ aren't what this writes
    python3 tools/site/build.py --fonts    # also rebuild the display font subsets (needs the full fonts, see fonts())
    python3 tools/site/build.py --stars 600   # bake a GitHub star count (default: keep the one in the page)

Every line of copy has both languages side by side: t("中文", "English"). Change both. d(...) is t(...) set in the display
face, so its characters go into the font subset: run --fonts after changing one. style.css and main.js are edited in site/
directly. Bump V whenever style.css, main.js, a font or an asset changes.
"""
import html, json, os, re, subprocess, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from phone import phone as phone_html
from topics import topics  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
SITE = Path(os.environ.get("BLURT_SITE") or ROOT / "site")
V = "2.0.0-10"
DMG = "https://github.com/AGIHunt/blurt/releases/latest/download/Blurt.dmg"
REL = "https://github.com/AGIHunt/blurt/releases"
GH = "https://github.com/AGIHunt/blurt"
IOS = "https://apps.apple.com/app/blurt-remote/id6837930182"
APK = "/android"
URL = "https://blurt.work/"
REV = "1.5.0"            # the app's latest release, and
DAY = "2026-12-26"       # the day the copy last changed: both go into the structured data and the sitemap
DISPLAY = set()          # characters set in the display face


def icon(name, cls="i"):
    s = (ROOT / f"assets/icons/{name}.svg").read_text()
    s = re.sub(r"<title>.*?</title>", "", s, flags=re.S)
    s = re.sub(r"\s*\n\s*", "", s)
    s = re.sub(r' data-group="[^"]*"', "", s)
    return s.replace("<svg ", f'<svg class="{cls}" aria-hidden="true" ', 1)


def facts(zh, url, title, desc, topic=None):
    """What a page is about, for search engines and AI assistants (schema.org). The same names and ids on every page, so they
    all describe one thing, and not the two other Blurts (AssemblyAI's dictation app, a package on PyPI)."""
    t = lambda a, b: a if zh else b
    lang = t("zh-CN", "en")
    org = {"@type": "Organization", "@id": URL + "#org", "name": "AGI Hunt", "url": "https://github.com/AGIHunt", "sameAs": ["https://github.com/AGIHunt"]}
    app = {"@type": "SoftwareApplication", "@id": URL + "#app", "name": "Blurt", "url": t(URL, URL + "en/"), "applicationCategory": "UtilitiesApplication",
           "operatingSystem": "macOS 13+, Windows 10+, Ubuntu 24.04+, Debian 13+", "softwareVersion": REV, "license": "https://opensource.org/license/mit", "isAccessibleForFree": True,
           "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}, "publisher": {"@id": URL + "#org"}, "image": URL + f"assets/og{t('', '-en')}.png",
           "description": t("适用于 Mac、Windows 和 Linux 的开源 App：语音输入、截图附说明、截图取字和翻译、录屏整理成事项，以及用手机控制电脑。语音默认在本机识别。",
                            "An open-source app for Mac, Windows and Linux: dictation, screenshots with a spoken note, copying and translating text from the screen, recordings turned into items, and controlling the computer from a phone. Speech is recognized on the computer by default."),
           "disambiguatingDescription": t("AGI Hunt 开发的 Blurt（blurt.work、github.com/AGIHunt/blurt），与 AssemblyAI 的 Blurt 和 PyPI 上的 blurt 软件包无关。",
                                          "Blurt by AGI Hunt (blurt.work, github.com/AGIHunt/blurt). Not related to AssemblyAI’s Blurt or the blurt package on PyPI."),
           "downloadUrl": [DMG, URL + "windows", URL + "linux"], "sameAs": [GH],
           "featureList": [x["title"] for x in topics(t, GH, IOS, APK)[:4]]}
    web = {"@type": "WebPage", "@id": url + "#page", "url": url, "name": title, "description": desc, "inLanguage": lang, "dateModified": DAY, "about": {"@id": URL + "#app"}, "isPartOf": {"@id": URL + "#site"}}
    phone = {"@type": "MobileApplication", "@id": URL + "#phone", "name": "Blurt Remote", "url": t(URL, URL + "en/") + "remote/", "applicationCategory": "UtilitiesApplication", "operatingSystem": "iOS 17+, iPadOS 17+, Android 8+",
             "description": t("在手机上查看和控制安装了 Blurt 的 Mac、Windows 或 Linux 电脑。", "See and control a Mac, Windows or Linux computer that runs Blurt, from a phone."), "downloadUrl": [IOS, URL + "android"], "sameAs": [IOS],
             "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"}, "publisher": {"@id": URL + "#org"}}
    out = [org, {"@type": "WebSite", "@id": URL + "#site", "name": "Blurt", "url": URL, "publisher": {"@id": URL + "#org"}, "inLanguage": ["zh-CN", "en"]}, app, web] + ([phone] if not topic or topic["slug"] == "remote" else [])
    if topic:
        plain = lambda x: html.unescape(re.sub(r"<[^>]+>", "", x))
        home = t(URL, URL + "en/")
        out.append({"@type": "BreadcrumbList", "itemListElement": [{"@type": "ListItem", "position": 1, "name": "Blurt", "item": home}, {"@type": "ListItem", "position": 2, "name": topic["name"], "item": url}]})
        qa = [q for _, k, b in topic["body"] if k == "qa" for q in b]
        out.append({"@type": "FAQPage", "@id": url + "#faq", "inLanguage": lang, "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": plain(x)}} for q, x in qa]})
    else:
        out.append({"@type": "VideoObject", "name": t("一分钟看懂 Blurt", "Blurt in one minute"), "description": desc, "thumbnailUrl": URL + "assets/film-poster.jpg", "contentUrl": URL + t("assets/promo.mp4", "assets/promo-en.mp4"), "uploadDate": "2026-12-25", "duration": "PT56S", "inLanguage": lang})
    return json.dumps({"@context": "https://schema.org", "@graph": out}, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")


def meta(zh, path, title, desc, P, color):
    """The head every page shares. path is the page's address without its language: "" or "dictation/"."""
    t = lambda a, b: a if zh else b
    v, url = f"?v={V}", URL + t("", "en/") + path
    return f"""<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>{title}</title>
<meta name="description" content="{desc}">
<meta name="theme-color" content="{color}">
<link rel="canonical" href="{url}">
<link rel="alternate" hreflang="zh-CN" href="{URL}{path}">
<link rel="alternate" hreflang="en" href="{URL}en/{path}">
<link rel="alternate" hreflang="x-default" href="{URL}en/{path}">
<link rel="alternate" type="text/plain" href="/llms.txt" title="llms.txt">
<meta property="og:type" content="website"><meta property="og:site_name" content="Blurt"><meta property="og:url" content="{url}">
<meta property="og:locale" content="{t('zh_CN', 'en_US')}"><meta property="og:locale:alternate" content="{t('en_US', 'zh_CN')}">
<meta property="og:title" content="{title}"><meta property="og:description" content="{desc}">
<meta property="og:image" content="{URL}assets/og{t('', '-en')}.png{v}">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="{P}assets/peep/favicon-32.png{v}" sizes="32x32"><link rel="icon" href="{P}assets/peep/favicon-192.png{v}" sizes="192x192">
<link rel="apple-touch-icon" href="{P}assets/apple-touch-icon.png{v}">"""


def download(t):
    """The main button: it names the visitor's own system (main.js, page.js); on a phone it carries the link to a computer."""
    return f"""<a class="btn" href="{DMG}" data-dl data-win="{t('下载 Windows 版', 'Download for Windows')}" data-linux="{t('下载 Linux 版', 'Download for Linux')}" data-phone="{t('把链接发送到电脑', 'Send the link to your computer')}" data-copied="{t('链接已拷贝。粘贴到微信的“文件传输助手”，再从电脑上打开。', 'Link copied. Paste it into a note or a message to yourself, and open it on your computer.')}" data-manual="{t('请在电脑上打开 blurt.work。', 'Open blurt.work on your computer.')}">{icon('download')}{icon('send', 'i ph')}<span>{t('下载 Mac 版', 'Download for Mac')}</span></a>"""


def only(t, sys, a, b):
    """Text for one system: mac, win, linux, phone (style.css shows the visitor's own). The space keeps the versions apart where nothing hides them."""
    return f'<span data-os="{sys}">{t(a, b)}</span> '


def needs(t):
    """What Blurt takes, on the visitor's own system (main.js puts os-win, os-linux or os-phone on <html>)."""
    on = lambda *x: only(t, *x)
    return f"""<p class="fine need">{on('mac', '免费，macOS 13 及以上。推荐的本机语音模型为 2.5 GB。', 'Free, macOS 13 or later. The recommended local speech model is 2.5 GB.')}{on('win', '免费，Windows 10 和 11。安装包尚未签名，SmartScreen 提示时，请点“更多信息 > 仍要运行”。', 'Free, Windows 10 and 11. The installer isn’t signed yet, so SmartScreen will warn you. Choose More info > Run anyway.')}{on('linux', '免费，Ubuntu 24.04、Debian 13 及以上，x64。', 'Free, Ubuntu 24.04, Debian 13 or later, x64.')}{on('phone', '免费，适用于 Mac、Windows 和 Linux。', 'Free, for Mac, Windows and Linux.')}</p>"""


def foot(t, home):
    """The links at the bottom of every page. home leads to the language's home page."""
    return f"""<nav class="wrap more-t" aria-label="{t('专题', 'Topics')}">{''.join(f'<a href="{home}{x["slug"]}/">{x["name"]}</a>' for x in topics(t, GH, IOS, APK))}</nav>
  <footer class="wrap foot">
    <p><b>Blurt</b> {REV} · MIT · <a href="https://github.com/AGIHunt">AGI Hunt</a><small>{t('与 AssemblyAI 的 Blurt 和 PyPI 上的 blurt 无关。', 'Not related to AssemblyAI’s Blurt or the blurt package on PyPI.')}</small></p>
    <p><a href="{GH}">GitHub</a><a href="{GH}/blob/main/docs/guide.md{t('#中文', '')}">{t('使用指南', 'User guide')}</a><a href="{GH}/blob/main/docs/{t('faq.zh-CN.md', 'faq.md')}">{t('常见问题', 'FAQ')}</a><a href="{GH}/blob/main/docs/{t('faq.zh-CN.md#隐私', 'faq.md#privacy')}">{t('隐私', 'Privacy')}</a><a href="/privacy/">{t('手机 App 隐私政策', 'Phone app privacy policy')}</a><a href="/support/">{t('支持', 'Support')}</a><a href="/llms.txt">llms.txt</a></p>
  </footer>"""


def topic_page(zh, x):
    """One topic page (topics.py): the question's answer first, inside the colour of its key, then the details on white."""
    t = lambda a, b: a if zh else b
    P, home, v = t("../", "../../"), "../", f"?v={V}"
    url = URL + t("", "en/") + x["slug"] + "/"
    title = x["title"] + " | Blurt"
    h1 = x["h1"][0 if zh else 1]
    for s in x["h1"] + (x["key"],): DISPLAY.update(re.sub(r"<[^>]+>", "", s))
    cell = lambda c: f"<td>{c}</td>"

    def table(b):
        head_, rows, note = (*b, "")[:3]
        return (f'<div class="scroll" tabindex="0" role="region" aria-label="{t("表格", "Table")}"><table class="keep"><thead><tr>' + "".join(f'<th scope="col">{c}</th>' if c else "<td></td>" for c in head_) + "</tr></thead><tbody>"
                + "".join(f'<tr><th scope="row">{r[0]}</th>{"".join(map(cell, r[1:]))}</tr>' for r in rows) + f'</tbody></table></div>{f"<p class=fine>{note}</p>" if note else ""}')

    at = {"agents": "record", "copy-text": "snap"}.get(x["slug"], x["slug"])         # the home page's section with the same thing to try
    key = '<span data-os="mac phone">fn</span><span data-os="win">Alt</span>' if x["key"] == "fn" else x["key"]      # Windows: the key's cap says Alt. Linux: the visitor picks one
    show = (f'<img class="shot-p" src="{P}assets/phone/remote-{t("zh", "en")}.webp{v}" width="620" height="1276" alt="{t("iPhone 上的 Blurt：上面是电脑屏幕，下面是按键", "Blurt on an iPhone: the computer’s screen above the keys")}">'
            if x["slug"] == "remote" else f'<div class="k3 huge {x["tone"]}" aria-hidden="true"><b class="d">{key}</b>{icon(x["icon"])}</div>')
    kinds = dict(steps=lambda b: "<ol>" + "".join(f"<li>{i}</li>" for i in b) + "</ol>", list=lambda b: "<ul>" + "".join(f"<li>{i}</li>" for i in b) + "</ul>",
                 text=lambda b: "".join(f"<p>{i}</p>" for i in b), table=table, qa=lambda b: "".join(f"<h3>{q}</h3><p>{a}</p>" for q, a in b))
    body = "".join(f'\n    <section><h2>{h}</h2><div>{kinds[k](b)}</div></section>' for h, k, b in x["body"])
    other = "../" + t("en/", "../") + x["slug"] + "/"
    return f"""<!doctype html>
<html lang="{t('zh-CN', 'en')}" class="topic {x['tone']}">
<head>
{meta(zh, x['slug'] + '/', title, x['desc'], P, TONE[x['tone']])}
<script type="application/ld+json">{facts(zh, url, title, x['desc'], x)}</script>
<link rel="preload" as="font" type="font/woff2" href="{P}fonts/archivo.woff2{v}" crossorigin>
<link rel="stylesheet" href="{P}style.css{v}">
</head>
<body>
<a class="skip" href="#text">{t('跳到正文', 'Skip to content')}</a>
<header class="top{' on-ink' if x['tone'] == 'ink' else ''}" id="top">
  <a class="brand" href="{home}"><img src="{P}assets/peep/logo.svg{v}" width="33" height="28" alt=""><b>Blurt</b></a>
  <nav aria-label="{t('网站', 'Site')}">
    <a class="hide-s" href="{GH}">GitHub</a>
    <a href="{other}" lang="{t('en', 'zh-CN')}" hreflang="{t('en', 'zh-CN')}">{t('EN', '中文')}</a>
  </nav>
</header>
<main id="text">
  <section class="sec {x['tone']} lead"><div class="wrap">
    <div>
      <h1 class="d">{h1}</h1>
      <p class="lede">{x['lede']}</p>
      <div class="cta">{download(t)}<a class="lnk" href="{home}#{at}">{t('在首页试用', 'Try it on the home page') if at != 'compare' else t('了解 Blurt', 'See all of Blurt')}</a></div>
      {needs(t)}
    </div>
    {show}
  </div></section>
  <article class="wrap doc">{body}
    <p class="fine">{t('更新于 2026 年 12 月 26 日，适用于 Blurt ', 'Updated December 26, 2026, for Blurt ')}{REV}{t('。', '.')}</p>
  </article>
  {foot(t, home)}
</main>
<script src="{P}page.js{v}" defer></script>
</body>
</html>
"""


TONE = dict(mint="#5FE3C4", coral="#FF5A3C", white="#F5F7F4", sky="#69B4E8", ink="#0A0D0D")


def lost():
    """404.html: Cloudflare Pages serves it, with status 404, for an address that doesn't exist (without it, every one is the home page)."""
    return f"""<!doctype html>
<html lang="en" class="topic sun">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover"><meta name="robots" content="noindex">
<title>Page not found · 找不到网页 | Blurt</title><meta name="theme-color" content="#FFD84D">
<link rel="icon" href="/assets/peep/favicon-32.png?v={V}"><link rel="stylesheet" href="/style.css?v={V}">
</head>
<body><main class="sec sun gone"><div class="wrap">
  <img src="/assets/peep/logo.svg?v={V}" width="130" height="112" alt="">
  <h1 class="d">Page not found</h1><p class="lede"><a href="/en/">Go to the Blurt home page</a></p>
  <p class="lede" lang="zh-CN">找不到网页。<a href="/">前往 Blurt 首页</a></p>
</div></main></body>
</html>
"""


def sitemap():
    paths = [""] + [x["slug"] + "/" for x in topics(lambda a, b: b, GH, IOS, APK)]
    alt = lambda p: "".join(f'<xhtml:link rel="alternate" hreflang="{h}" href="{URL}{l}{p}"/>' for h, l in (("zh-CN", ""), ("en", "en/"), ("x-default", "en/")))
    one = lambda p: "".join(f"  <url><loc>{URL}{l}{p}</loc><lastmod>{DAY}</lastmod>{alt(p)}</url>\n" for l in ("", "en/"))
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n' + "".join(map(one, paths))
            + "".join(f"  <url><loc>{URL}{p}</loc></url>\n" for p in ("support/", "privacy/")) + "</urlset>\n")


def page_js():
    """What a topic page needs of main.js: the download button and this computer's own key names, cut from main.js between its two marks."""
    m = (SITE / "main.js").read_text()
    part = m[m.index("/* page.js: from here */"):m.index("/* page.js: to here */")].split("\n", 1)[1]
    return ("""/* Written by tools/site/build.py from main.js. Don't edit it here. */
(() => {
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)], root = document.documentElement, zh = root.lang.startsWith('zh');
const SAY = { fn: [''] }, cap = { dataset: {} };
root.style.setProperty('--px', 1 / devicePixelRatio + 'px');
""" + part + "})();\n")


def page(zh, stars):
    P = "" if zh else "../"
    v = f"?v={V}"
    t = lambda a, b: a if zh else b

    def d(a, b=None):
        DISPLAY.update(re.sub(r"<[^>]+>", "", a)); DISPLAY.update(re.sub(r"<[^>]+>", "", b or a))
        return a if zh or b is None else b

    def cap(label, cls="", extra=""):
        """A keycap in the pad's shape."""
        DISPLAY.update(label)
        return f'<kbd class="cap {cls}"{extra}><span>{label}</span></kbd>'

    peep = lambda cls="": f'<i class="pp {cls}" aria-hidden="true"></i>'
    on = lambda *x: only(t, *x)

    # ------------------------------------------------------------------------------------------------ the pad's screen
    say = dict(
        idle=("", t("按一个键试试", "Press a key")),
        fn=(t("听写", "Dictation"), t("看一下为什么换了国家以后，优惠券就没了。", "Find out why the coupon drops when I change country.")),
        A=(t("截图", "Snap"), t("框选，再说出哪里不对", "Drag, then say what’s wrong")),
        V=(t("语音备注", "Voice Note"), t("说一段话，存成卡片", "Talk, and it’s saved as a card")),
        C=(t("截图取字", "Copy Text"), t("拷贝无法选中的文字", "Copy text you can’t select")),
        T=(t("截图翻译", "Translate"), t("框选即可翻译", "Drag to translate")),
        R=(t("录屏", "Record"), t("边录屏边说，整理成事项", "Talk while you record. Your agent lists the items.")),
        peep=("", t("叽！", "Peep!")),
        glass=("", t("在本机运行", "Runs on your computer")),
        end=("", t("开始说话吧", "Start talking")),
    )

    dl = download(t)

    need = needs(t)

    # ------------------------------------------------------------------------------------------------ header
    head = f"""
<header class="top" id="top">
  <a class="brand" href="#top"><img src="{P}assets/peep/logo.svg{v}" width="33" height="28" alt=""><b>Blurt</b></a>
  <nav aria-label="{t('网站', 'Site')}">
    <a class="hide-s" href="#compare">{t('对比', 'Compare')}</a>
    <a class="hide-s" href="{GH}">GitHub<span class="stars" data-stars>{stars}</span></a>
    <a href="{t('en/', '../')}" lang="{t('en', 'zh-CN')}" hreflang="{t('en', 'zh-CN')}">{t('EN', '中文')}</a>
    <a class="btn sm" href="#get">{t('下载', 'Download')}</a>
  </nav>
</header>"""

    # ------------------------------------------------------------------------------------------------ hero
    keys = [("fn", t("听写", "Dictation")), ("A", t("截图", "Snap")), ("V", t("语音备注", "Voice Note")),
            ("C", t("截图取字", "Copy Text from Screen")), ("T", t("截图翻译", "Translate Text from Screen")), ("R", t("录屏", "Record"))]
    title = d("<span>Agent</span> <span>时代的</span> <span>输入法</span>", "<span>The</span> <span>keyboard</span> <span>for the</span> <span>agent era.</span>")
    pads = f"""<div class="pad-keys" role="group" aria-label="{t('Blurt 的按键', 'Blurt’s keys')}">
      {''.join(f'<button type="button" data-key="{k}" aria-label="{n}"></button>' for k, n in keys)}
      <button type="button" data-key="peep" aria-label="Peep"></button>
    </div>"""
    hero = f"""
<section class="fly hero" data-fly="fn" id="hero" aria-labelledby="h-hero">
  <div class="hero-in">
    <div class="hero-copy">
      <h1 id="h-hero" class="d">{title}</h1>
      <p class="lede"><b>{t('一款适用于 Mac、Windows 和 Linux 的 App。', 'An app for Mac, Windows and Linux.')}</b> {t('用语音、截图和录屏，告诉 Agent 你想要什么。<span class="nw">本地运行，免费开源。</span>', 'Tell your agents what you want by voice, screenshot or screen recording. Runs locally. Free and open source.')}</p>
      <div class="cta">
        {dl}
        <a class="lnk" href="#film" data-play>{icon('play-fill')}{t('观看视频', 'Watch the video')}</a>
      </div>
      {need}
    </div>
    {pads}
    <noscript><picture><source media="(max-aspect-ratio:9/10)" srcset="{P}assets/pad/m/hero.webp{v}"><img class="hero-still" src="{P}assets/pad/d/hero.webp{v}" alt=""></picture></noscript>
  </div>
</section>"""

    # ------------------------------------------------------------------------------------------------ dictation
    # words: (text, loudness 0-1, kind) kind: "" stays, "x" is dropped when the take is cleaned up
    # x: a filler, falls when the take is cleaned up; y: what was corrected, falls when it becomes a list; (a, b): a turns into b
    W_en = [("Um,", .15, "x"), (("book", "Book"), .75, ""), ("the", .3, ""), ("flight", .8, ""), ("for", .3, ""), ("Monday,", .7, "y"), ("I", .3, "y"), ("mean,", .35, "y"),
            ("Tuesday", 1, ""), ("morning,", .6, ""), ("uh,", .12, "x"), ("and", .35, ""), ("tell", .6, ""), ("Maya.", .85, "")]
    W_zh = [("嗯，", .1, "x"), ("订", .6, ""), ("周一，", .7, "y"), ("不对，", .5, "y"), ("周二", 1, ""), ("上午", .7, ""), ("的", .3, ""), ("机票，", .8, ""),
            ("那个，", .12, "x"), ("然后", .4, ""), ("跟 ", .3, ""), ("Maya ", .85, ""), ("说一声。", .6, "")]
    words = "".join(f'<span class="w{" " + k if k else ""}" style="--l:{l}"{f' data-c="{w[1]}"' if isinstance(w, tuple) else ""}>{d(w[0] if isinstance(w, tuple) else w)}</span>{"" if zh else " "}' for w, l, k in (W_zh if zh else W_en))
    clean = t("订周一，不对，周二上午的机票，然后跟 Maya 说一声。", "Book the flight for Monday, I mean, Tuesday morning, and tell Maya.")
    lanes = [("Blurt", .39, "0.39"), ("Aqua Voice", .45, "≈0.45"), ("Wispr Flow", 1.5, "≈1.5"), ("Typeless", 3.0, "≈3.0")]
    unit = t("秒", "s")
    race = "".join(f'<li class="lane{" me" if i == 0 else ""}" style="--s:{s};--w:{s / 3 * 100:.1f}%"><b>{n}</b><span class="track"><i></i></span><em>{lab} {unit}</em></li>'
                   for i, (n, s, lab) in enumerate(lanes))
    DISPLAY.update("订周二上午下午的机票跟和说一声")          # the demo's list, written by main.js in the display face
    dictation = f"""
<section class="sec mint" id="dictation" aria-labelledby="h-dict">
  <div class="wrap">
    <div class="open">
      <h2 id="h-dict" class="d">{d('说话，<br>就能打字', 'Talk instead<br>of typing.')}</h2>
      <p class="lede">{on('mac', '在任意 App 中按一下 fn 开始说话，再按一下，文字就会输入到光标处。结束时双击 fn，会同时发送。', 'Tap fn in any app, talk, then tap again. Your words are typed at the cursor. To send them too, double-tap fn when you finish.')}{on('phone', '在电脑上按一下 fn 开始说话，再按一下，文字就会输入到光标处。Windows 上的按键是右 Alt。', 'On your computer, tap fn, talk, then tap again. Your words are typed at the cursor. On Windows, the key is Right Alt.')}{on('win', '在任意 App 中按一下右 Alt 开始说话，再按一下，文字就会输入到光标处。结束时双击右 Alt，会同时发送。', 'Tap Right Alt in any app, talk, then tap again. Your words are typed at the cursor. To send them too, double-tap Right Alt when you finish.')}{on('linux', '在任意 App 中按一下听写键开始说话，再按一下，文字就会输入到光标处。听写键在首次使用时由你选择。', 'Tap your dictation key in any app, talk, then tap again. Your words are typed at the cursor. You pick the key the first time you use Blurt.')}</p>
    </div>
    <div class="say" id="say" data-edit='{html.escape(json.dumps(dict(say=t("改成下午，跟 Leo 也说一声", "Make it the afternoon, and tell Leo too"), list=t([[["订周二"], ["上午", "下午"], ["的机票"]], [["跟 Maya"], ["", " 和 Leo"], [" 说一声"]]], [[["Book the flight for Tuesday "], ["morning", "afternoon"]], [["Tell Maya"], ["", " and Leo"]]])), ensure_ascii=False))}' data-src="{t('今晚的会改到明天上午十点。', 'Tonight’s meeting moves to ten tomorrow morning.')}" data-tr="{t('Tonight’s meeting has moved to ten tomorrow morning.', 'La reunión de esta noche pasa a mañana a las diez de la mañana.')}">
      <p class="sr">{clean}</p>
      <div class="big d" aria-hidden="true" data-raw>{words}</div>
      <div class="big d alt" aria-hidden="true" data-alt lang="{t('en', 'es')}"></div>
      <div class="say-bar">
        <button type="button" class="kb" data-do="say">{cap('fn', 'mint')}<span>{t('重播', 'Replay')}</span></button>
        <button type="button" class="kb" data-do="list">{cap('⇧')}{cap('⇧')}<span>{t('排成清单', 'Make a list')}</span></button>
        <button type="button" class="kb" data-do="edit">{cap('⌥')}{t('', cap('⇧', 'mk'))}{cap('E')}<span>{t('语音修改', 'Edit by voice')}</span></button>
        <button type="button" class="kb" data-do="tr">{cap('⌘')}{cap('⌘')}<span>{t('翻译', 'Translate')}</span></button>
      </div>
      <p class="cap-line" data-cap
         data-editcap="{t('按 ⌥E，说出要改的地方，刚才的文字就会改好。需要云端模型。', 'Press ⌥⇧E and say what to change in the text. This needs a cloud model.')}"
         data-say="{t('说话时，文字会实时显示。', 'Your words appear as you talk.')}"
         data-clean="{t('语气词会被去掉，标点会自动加上。', 'Filler words are removed and punctuation is added.')}"
         data-clean-pc="{t('语气词会被去掉，标点会自动加上。需要先添加云端模型。', 'Filler words are removed and punctuation is added. This needs a cloud model.')}"
         data-listcap-linux="{t('说话时可以把文字排成清单。改口时，只保留改后的内容。需要先添加云端模型。', 'You can turn what you say into a list while you talk. If you correct yourself, only the correction is kept. This needs a cloud model.')}"
         data-trcap-linux="{t('说话时可以切换到翻译，文字会变成另一种语言。需要先添加云端模型。', 'You can switch to translation while you talk. This needs a cloud model.')}"
         data-listcap-pc="{t('说话时双击 ⇧，文字会排成清单。改口时，只保留改后的内容。需要先添加云端模型。', 'Double-tap ⇧ while you talk to get a list. If you correct yourself, only the correction is kept. This needs a cloud model.')}"
         data-trcap-pc="{t('说话时双击 ⌘，文字会翻译成另一种语言。需要先添加云端模型。', 'Double-tap ⌘ while you talk to translate. This needs a cloud model.')}"
         data-listcap="{t('说话时双击 ⇧，文字会排成清单。改口时，只保留改后的内容。', 'Double-tap ⇧ while you talk to get a list. If you correct yourself, only the correction is kept.')}"
         data-trcap="{t('说话时双击 ⌘，文字会翻译成另一种语言。', 'Double-tap ⌘ while you talk to translate.')}">{t('语气词会被去掉，标点会自动加上。', 'Filler words are removed and punctuation is added.')}</p>
      {on('mac', '在 8 GB 内存或 Intel 芯片的 Mac 上，这些功能需要云端模型。', 'On Macs with 8 GB of memory or an Intel chip, these need a cloud model.').replace('<span', '<span class="fine"', 1)}
    </div>
  </div>
  <div class="wrap race" id="speed">
    <h3 class="d num"><span data-clock>0.39</span><small>{d('秒', 's')}</small></h3>
    <div>
      <p class="lede">{t('说话 1 分钟，停下后 0.39 秒完成。', 'Talk for a minute. The text is ready 0.39 s after you stop.')}</p>
      <ol class="lanes">{race}</ol>
      <p class="fine">{t('Blurt：Apple M5 Max 上的本机语音模型，使用合成语音，3 次的中位数。3 到 60 秒的听写为 0.29–0.54 秒，其他电脑可能更慢。Aqua Voice：其官方数据。Wispr Flow 和 Typeless：来自竞争厂商 ', 'Blurt: local speech model on an Apple M5 Max, synthetic speech, median of 3 runs. Dictations of 3 to 60 s take 0.29–0.54 s. Other computers may be slower. Aqua Voice: its own figure. Wispr Flow and Typeless: ')}<a href="https://voicedash.ai/wispr-flow-vs-typeless/">VoiceDash</a>{t('。各家测试条件不同，仅供参考。', ', a competing vendor. The tests weren’t run the same way, so take them as a guide.')}{on('win linux', '在一台 8 核 AMD Zen 4 的 Windows 主机上，本机识别约 0.4–1.1 秒。较旧的处理器更慢。', ' On one Windows machine with an 8-core AMD Zen 4 CPU, local recognition took about 0.4–1.1 s. Older processors are slower.')}</p>
    </div>
  </div>
  <dl class="wrap facts">
    <div><dt class="d">{d('免费，不限字数', 'Free, no word limit')}</dt><dd>{t('语音模型下载后，识别时无需联网，也无需账号。', 'Once the speech model is downloaded, recognition needs no internet and no account.')}{on('win linux', '云端模型由服务商收费。', ' Cloud models are billed by their provider.')}</dd></div>
    <div><dt class="d">{d('只识别你的声音', 'Only your voice')}</dt><dd>{t('打开“只识别我的声音”，旁边的人说的话就不会被输入。', 'Turn on “Only my voice”, and what people nearby say isn’t typed.')}</dd></div>
    <div><dt class="d">{d('写对名字', 'Names spelled right')}</dt><dd>{t('把人名和术语加入词库，识别更准。', 'Add names and terms to Blurt’s Words list for better accuracy.')}</dd></div>
    <div><dt class="d">{d('快速输入常用信息', 'Enter saved info by voice')}</dt><dd>{t('把邮箱、地址等存为常用信息。听写时说出“公司地址”，就会输入完整地址。', 'Save an email address or street address in Saved info. Say “office address”, and the full address is typed.')}</dd></div>
  </dl>
  <p class="wrap go"><a class="lnk" href="dictation/">{t('语音输入的要求和常见问题', 'Dictation: requirements and questions')}{icon('chevron-right')}</a></p>
</section>"""

    # ------------------------------------------------------------------------------------------------ snap / copy / translate
    total = f"""<div class="shop-r" data-target>
              <p><span>{t('小计', 'Subtotal')}</span><b>$113.00</b></p><p><span>{t('运费（加拿大）', 'Shipping to Canada')}</span><b>$15.40</b></p>
              <div class="cp"><p class="ok"><span>SAVE10<em>{t('已生效', 'Applied')}</em></span><b>−$0.00</b></p><p class="sum"><span>{t('合计', 'Total')}</span><b>$128.40</b></p></div>
              <p class="pay">{t('立即付款', 'Pay now')}</p>
            </div>"""
    shop = f"""
          <div class="shop">
            <div class="shop-top"><b><i></i>Orbit</b><span>{t('商店', 'Shop')}</span><span>{t('帮助', 'Help')}</span></div>
            <div class="shop-l">
              <p class="h4">{t('确认订单', 'Review your order')}</p>
              <p class="it"><img src="{P}assets/things/lamp.webp{v}" width="320" height="320" alt=""><span>{t('蘑菇台灯', 'Dome Lamp')}<small>{t('珊瑚红', 'Coral')}</small></span><b>$89.00</b></p>
              <p class="it"><img src="{P}assets/things/mug.webp{v}" width="320" height="320" alt=""><span>{t('陶瓷马克杯', 'Stoneware Mug')}<small>{t('薄荷绿 · 2 只', 'Mint · Qty 2')}</small></span><b>$24.00</b></p>
              <p class="ship"><span><small>{t('寄往', 'Ship to')}</small>{t('加拿大', 'Canada')}</span>{icon('chevron-down')}</p>
            </div>
            {total}
          </div>"""
    err = ["TypeError: Cannot read properties of", "  undefined (reading 'discount')", "    at recalcTotals (cart/reducer.ts:88:31)", "    at setCountry (cart/actions.ts:42:10)"]
    chat = f"""
          <div class="chat-l">
            <p class="who"><i class="av" style="background:#68b8ec">L</i><b>Leo</b><small>16:20</small></p>
            <p>{t('结算页报错了，我截了张图：', 'Checkout is throwing this. Screenshot:')}</p>
            <div class="term" data-target><i>orbit-web</i>{''.join(f'<span>{html.escape(x)}</span>' for x in err)}</div>
            <p class="who"><i class="av" style="background:#f4cb45">M</i><b>Maya</b><small>16:22</small></p>
            <p>{t('图里的字没法选中……', 'I can’t select the text in it…')}</p>
          </div>"""
    ja = ["返品は、商品の到着から14日以内に", "お申し込みください。未使用で、", "箱に入っている商品に限ります。"]
    doc = f"""
          <div class="ja" lang="ja">
            <p class="shop-top"><b><i></i>Orbit</b><span>ショップ</span><span>ヘルプ</span></p>
            <p class="h4">返品について</p>
            <div class="ja-b" data-target>{''.join(f'<span>{x}</span>' for x in ja)}</div>
            <p class="dim">この記事は役に立ちましたか？</p>
          </div>"""
    err_txt = "\n".join(err)
    tr_txt = t("请在收到商品后 14 天内申请退货。仅限未使用且装在包装盒中的商品。", "Please request a return within 14 days of delivery. Items must be unused and in their box.")
    snap = f"""
<section class="sec white" id="snap" aria-labelledby="h-snap">
  <div class="wrap">
    <div class="open">
      <h2 id="h-snap" class="d">{d('截图，<br>说话，<br>拖动', 'Snap.<br>Talk.<br>Drag.')}</h2>
      <p class="lede">{t('框选屏幕，说出哪里不对。截图和你说的话会放进同一张卡片，拖进 Claude Code、Slack 或其他聊天窗口即可。', 'Select part of the screen and say what’s wrong. The screenshot and your words go on one card. Drag it into Claude Code, Slack or any chat.')}</p>
    </div>
    <div class="dev mac"><div class="scrn">
    <div class="play" id="play" data-m="A"
         data-note="{t('换成加拿大以后，合计没有扣除优惠。', 'The total ignores the coupon after I switch to Canada.')}"
         data-copy="{html.escape(err_txt)}" data-trans="{html.escape(tr_txt)}"
         data-hint-a="{t('在示例商店上框选', 'Drag over the sample shop')}" data-hint-c="{t('框选图里的报错', 'Drag over the error in the picture')}" data-hint-t="{t('框选这段日文', 'Drag over the Japanese text')}"
         data-chip-a="cart/reducer.ts" data-chip-c="cart/reducer.ts"
         data-hint-card="{t('把卡片拖进 Claude', 'Drag the card into Claude')}" data-hint-done="{t('再试一次，或换一个按键', 'Try again, or pick another key')}"
         data-ans-a="{t('折扣在切换国家后没有重新计算，原因在 cart/reducer.ts 第 88 行。正在修改。', 'The discount isn’t recalculated when the country changes. It’s in cart/reducer.ts, line 88. Fixing it now.')}"
         data-ans-c="{t('这里读取了不存在的 discount。我来加上判断。', 'discount is undefined here. I’ll add a check.')}"
         data-ans-t="{t('好的，我按这个规则检查退货流程。', 'Thanks. I’ll check the returns flow against this.')}">
      <div class="notch"><i class="pp"></i><span class="lv"><i></i><i></i><i></i><i></i></span></div>
      <div class="win left"><div class="bar"><i></i><i></i><i></i><span data-title data-a="localhost:3000/checkout" data-c="Slack" data-t="localhost:3000/help">localhost:3000/checkout</span></div>
        <div class="scr"><div class="pane" data-pane="A">{shop}</div><div class="pane" data-pane="C">{chat}</div><div class="pane" data-pane="T">{doc}</div></div></div>
      <div class="win right"><div class="bar"><i></i><i></i><i></i><span>Claude</span></div>
        <div class="talk"><div class="log" data-log><div class="u" data-past>{t('接着做结算页。先跑一下测试。', 'Back to checkout. Run the tests first.')}</div><div class="a" data-past>{t('22 项测试通过，可以继续了。', 'All 22 tests pass. Ready when you are.')}</div></div><div class="box" data-box><div data-in data-ph="{t('回复 Claude…', 'Reply to Claude…')}"></div><b>{icon('arrow-left')}</b></div></div></div>
      <div class="rect" data-rect></div>
      <div class="note" data-note-el><p></p><span>{cap('⏎')}{t('完成', 'Done')}</span></div>
      <div class="card" data-card><div class="clip"><div></div></div><p></p></div>
      <div class="hand" data-hand aria-hidden="true"></div>
    </div>
    </div>
    <div class="chin modes" role="tablist" aria-label="{t('按键', 'Keys')}">
      <button type="button" role="tab" class="kb" data-mode="A" aria-selected="true">{cap('⌥')}{cap('A')}<span>{t('截图', 'Snap')}</span></button>
      <button type="button" role="tab" class="kb" data-mode="C" aria-selected="false">{cap('⌥')}{cap('C')}<span>{t('截图取字', 'Copy text')}</span></button>
      <button type="button" role="tab" class="kb" data-mode="T" aria-selected="false">{cap('⌥')}{cap('T')}<span>{t('截图翻译', 'Translate')}</span></button>
      <p class="dsp" data-hint aria-live="polite">{t('在示例商店上框选', 'Drag over the sample shop')}</p>
    </div>
    </div>
    <dl class="facts keys">
      <div><dt>{cap('⌥')}{cap('A')}<span>{t('截图', 'Snap')}</span></dt><dd>{t('说话时也可以在图上画。卡片也可以拖进终端。', 'Draw on the snap while you talk. You can drag the card into a terminal too.')}</dd></div>
      <div><dt>{cap('⌥')}{cap('V')}<span>{t('语音备注', 'Voice Note')}</span></dt><dd>{t('不需要截图时，直接说。停下来想一想也不会中断，最长 1 小时。', 'When you don’t need a screenshot, just talk. Pauses are fine, up to 1 hour.')}</dd></div>
      <div><dt>{cap('⌥')}{cap('C')}<span>{t('截图取字', 'Copy Text from Screen')}</span></dt><dd>{t('约 0.2 秒完成，保留列表、表格和代码缩进。', 'Takes about 0.2 s. Lists, tables and code indentation stay as they were.')}</dd></div>
      <div><dt>{cap('⌥')}{cap('T')}<span>{t('截图翻译', 'Translate Text from Screen')}</span></dt><dd>{t('框选即可翻译。译文会自动拷贝，光标在输入框中时直接粘贴。', 'Drag over the text. The translation is copied, and pasted if your cursor is in a text field.')}{on('win linux', '需要先添加云端模型。', ' This needs a cloud model.')}</dd></div>
    </dl>
  </div>
</section>"""

    # ------------------------------------------------------------------------------------------------ record
    I, D, N, K = "i", "d", "n", "k"      # issue, idea, note, task
    items = [
        (I, "加拿大订单未扣除优惠", "Coupon ignored in Canada"), (I, "输入优惠码时失去焦点", "Promo field loses focus"), (D, "记住上次的收货国家", "Remember the last country"),
        (I, "未填地址就显示税费", "Tax shows before an address"), (I, "小屏上付款按钮被挡住", "Pay now hidden on small screens"), (K, "问 Leo 邮件里的标志", "Ask Leo about the logo"),
        (D, "在合计旁显示节省金额", "Show the saving by the total"), (I, "返回后购物车清空", "Cart empties after Back"), (I, "运费四舍五入有误", "Shipping rounds wrong"),
        (N, "加载时没有占位图", "No placeholder while loading"), (D, "支持再次购买", "Offer to buy again"), (I, "邮编不接受空格", "Postal code rejects spaces"),
        (K, "更新退货说明", "Update the returns text"), (I, "深色模式下看不清边框", "Borders vanish in dark mode"), (D, "地址自动补全", "Autocomplete the address"),
        (I, "数量改为 0 不会移除", "Quantity 0 keeps the item"), (N, "错误提示太靠下", "Errors sit too low"), (I, "刷新后优惠码消失", "Coupon gone after refresh"),
        (D, "显示预计送达日期", "Show the delivery date"), (K, "核对加元汇率", "Check the CAD rate"), (I, "Safari 里图片变形", "Images stretch in Safari"),
        (N, "标题换行不好看", "Heading wraps badly"), (I, "按 Tab 会跳过国家", "Tab skips the country"), (D, "支持在购物车里改颜色", "Change color in the cart"),
        (I, "付款按钮可重复点按", "Pay now can be clicked twice"), (K, "补上空购物车页面", "Add an empty cart page"), (I, "电话格式报错", "Phone format fails"),
        (D, "合并两次运费提示", "Merge the two shipping notes"), (N, "帮助链接颜色太浅", "Help link too pale"), (I, "登录后回到首页", "Sign-in returns to Home"),
        (I, "税费少算一项", "One item missing from tax"), (D, "保存多个地址", "Save more than one address"), (K, "告诉 Maya 改文案", "Tell Maya about the copy"),
        (I, "滚动时页头闪烁", "Header flickers on scroll"), (N, "图标大小不一", "Icons differ in size"), (I, "撤销后数量不对", "Wrong quantity after Undo"),
        (D, "礼品包装选项", "Add gift wrapping"), (I, "超长名称超出卡片", "Long names overflow"), (K, "检查邮件模板", "Check the email template"),
        (I, "货币符号重复", "Currency sign twice"), (N, "动画略慢", "Animation a bit slow"), (D, "支持键盘操作", "Add keyboard control"),
        (I, "搜索结果排序无效", "Sort order ignored"), (I, "手机上无法滚动", "Can’t scroll on phones"), (K, "重写付款失败提示", "Rewrite the failure message"),
        (D, "分享购物车", "Share the cart"), (I, "库存为 0 仍可下单", "Can order at 0 stock"), (N, "按钮文字不统一", "Button labels differ"),
        (I, "时间显示为 UTC", "Times shown in UTC"), (D, "记住付款方式", "Remember the card"), (I, "确认邮件发送两次", "Confirmation sent twice"), (K, "补充测试", "Add tests"),
    ]
    assert len(items) == 52
    kind = dict(i=t("问题", "Issue"), d=t("想法", "Idea"), n=t("笔记", "Note"), k=t("待办", "Task"))
    look = dict(i=("white", "bug"), d=("sun", "lightbulb"), n=("sky", "pencil"), k=("mint", "checkbox"))
    kinds = dict(i=t("问题", "Issues"), d=t("想法", "Ideas"), n=t("笔记", "Notes"), k=t("待办", "Tasks"))
    legend = "".join(f'<span class="t-{k}">{kinds[k]}<b>{sum(x[0] == k for x in items)}</b></span>' for k in "idnk")
    wall = "".join(f'<li class="tk t-{k}" data-t="{html.escape(t(a, b))}" data-k="{kind[k]}"><span class="cap {look[k][0]}">{icon(look[k][1])}<b>{t(a, b)}</b></span></li>\n' for i, (k, a, b) in enumerate(items))
    st = [t("要做", "To do"), t("已交给 Agent", "Handed off"), t("进行中", "In progress"), t("待验证", "To verify")]      # the app's own words (Common.strings, state.*)
    did = {0: (3, t("切换国家时重新计算合计", "Recalculates the total when the country changes")), 1: (3, t("输入时不再重建输入框", "Keeps the field while you type")), 2: (2, ""), 3: (1, ""), 7: (1, "")}
    todo = "".join(f'<li data-to="{n}"><small>OR-{21 + i}</small><b>{t(items[i][1], items[i][2])}</b><em data-st="{n}">{st[n]}</em>{f"<p>{x}</p>" if x else ""}</li>' for i, (n, x) in did.items())
    record = f"""
<section class="sec coral" id="record" aria-labelledby="h-rec">
  <div class="wrap open">
    <h2 id="h-rec" class="d">{d('边录屏边说，<br>Agent 整理成事项', 'Record while you<br>talk. Your agent<br>lists the items.')}</h2>
    <p class="lede">{t('按 ⌥R 开始录屏，照常使用你的产品，看到问题就说出来。整理由你自己的 Agent 完成，如 Claude Code 或 Codex。', 'Press ⌥R to record the screen, use your product as usual, and say what you see. Your own agent, such as Claude Code or Codex, does the rest.')}</p>
  </div>
  <div class="reel" id="reel">
    <div class="reel-in">
      <div class="reel-top"><p class="d count"><span data-n>52</span></p><div><p class="lede">{t('条事项，来自一段 5 分钟的录屏', 'items from one <span class="nw">5-minute</span> recording')}</p><p class="fine">{t('标题为示例。事项数量因录屏而异，另一段 5 分钟的录屏整理出 12 条。', 'Example titles. The number varies: another <span class="nw">5-minute</span> recording gave 12.')}</p></div></div>
      <div class="tape" aria-hidden="true"><canvas data-wave></canvas><i data-head></i><em data-time>5:00</em></div>
      <div class="dev tray"><p class="dsp" data-lcd aria-hidden="true"><time>0:06</time><b>{t('加拿大订单未扣除优惠', 'Coupon ignored in Canada')}</b><em>{kind['i']}</em></p>
      <ul class="wall" aria-label="{t('整理出的事项', 'Items')}">{wall}</ul><p class="legend">{legend}<em>{t('轻点按键可查看标题', 'Tap a key to see its title')}</em></p></div>
      <article class="ticket dev" id="ticket">
        <header><small>OR-21</small><i>{kind['i']}</i><time>0:06</time></header>
        <h3>{t('加拿大订单未扣除优惠', 'Coupon ignored in Canada')}</h3>
        <blockquote>{t('“国家选加拿大之后，合计没有扣除优惠。”', '“The total ignores the coupon when I pick Canada.”')}</blockquote>
        <ol><li>{t('使用 SAVE10，合计 $117.10', 'Apply SAVE10: Total $117.10')}</li><li>{t('把国家改为加拿大', 'Change the country to Canada')}</li><li>{t('仍显示“已生效”，合计变成 $128.40', 'Still says Applied, but Total is $128.40')}</li></ol>
        <p class="ref">{icon('code')}web/src/cart/reducer.ts:88</p>
        <div class="shot" aria-hidden="true"><div><p class="shop-top"><b><i></i>Orbit</b></p>{total.replace(' data-target', '')}</div></div>
      </article>
    </div>
  </div>
  <div class="wrap pass" id="hand">
    <div>
      <h3 class="d">{d('把事项<br>交给 Agent', 'Hand the items to your agent.')}</h3>
      <button type="button" class="kb big-k" data-hand-go aria-label="⌘↩ {t('拷贝指令给 Agent', 'Copy Instruction for Agent')}">{cap('⌘')}{cap('↩')}</button>
      <p class="lede">{t('按 ⌘↩ 把事项拷贝成一条指令，粘贴给 Claude Code、Cursor 等 Agent。在“设置 > Agent”中连接后，Agent 会更新每条事项的状态，写明改了什么，由你确认完成。', 'Press ⌘↩ to copy the items as one instruction, and paste it into your agent. Connect the agent in Settings > Agents and it updates each item and says what it changed. You mark it done.')}</p>
    </div>
    <div class="dev list"><div class="scrn"><ul class="todo" data-st='{html.escape(json.dumps(st, ensure_ascii=False))}' aria-label="{t('示例：事项的状态', 'Example: item states')}">{todo}</ul></div></div>
    <p class="fine">{t('按 API 价格计算，整理一段录屏约消耗 2 到 3 美元的 Agent 用量。Blurt 不收费。也可以选择“导出事项…”，把概要、事项和截图打包成 ZIP 发给同事。', 'Organizing one recording uses about $2 to $3 of your agent’s tokens, at API prices. Blurt itself is free. To send items to a teammate, choose Export Items… for a ZIP with a summary, every item and the screenshots.')}</p>
  </div>
  <p class="wrap go"><a class="lnk" href="agents/">{t('截图和录屏的用法和常见问题', 'Screenshots and recordings: how they work, and questions')}{icon('chevron-right')}</a></p>
  <div class="wrap film" id="film">
    <a class="film-b" href="{P}assets/{t('promo.mp4', 'promo-en.mp4')}" data-film="{P}assets/{t('promo.mp4', 'promo-en.mp4')}{v}" aria-label="{t('播放介绍视频', 'Play the video')}">
      <img src="{P}assets/film-poster.jpg{v}" width="1920" height="1080" alt="" loading="lazy" decoding="async">
      <span class="k3">{icon('play-fill')}{t('一分钟看懂 Blurt', 'Blurt in one minute')}</span>
    </a>
  </div>
</section>"""

    # ------------------------------------------------------------------------------------------------ remote
    # the computer's screen: on the desk, and again on the phone, which shows it by default as the app does
    screen = f"""<div class="win wt"><div class="bar"><span>{icon('terminal')}orbit-web — claude</span><u></u><u></u><u></u></div>
          <div class="tty">
            <p class="hi">✻ Claude Code</p>
            <p>&gt; {t('修好 OR-21', 'Fix OR-21')}</p>
            <p class="dim">● Update(cart/reducer.ts)</p>
            <p class="dim">&nbsp; case &#39;country&#39;:</p>
            <p class="del">- total = subtotal + shipping</p>
            <p class="add">+ total = discounted + shipping</p>
            <div class="ask" data-ask><p>{t('要允许这处修改吗？', 'Allow this edit?')}</p><b data-yes>{t('允许', 'Allow')}</b><b data-no>{t('不允许', 'Don’t Allow')}</b></div>
            <p class="okl" data-ok>● {t('已修改，22 项测试通过。', 'Done. 22 tests passed.')}</p>
            <p class="pr">&gt; <span data-type data-text="{t('顺便把 OR-22 也修了', 'Fix OR-22 as well')}"></span><u></u></p>
          </div></div>
        <div class="task" aria-hidden="true"><i class="wn"><u></u><u></u><u></u><u></u></i><i>{icon('search')}</i><i class="fo">{icon('folder')}</i><i class="gl">{icon('globe')}</i><i class="te">{icon('terminal')}</i><i class="pe"></i><span>{icon('waveform')}<b>10:24</b></span></div>
        <svg class="ptr" data-ptr viewBox="0 0 24 24" aria-hidden="true"><path d="M5 3v16.2l4.3-4 2.7 6 3-1.3-2.7-5.9H18z" fill="#111" stroke="#fff" stroke-width="1.4" stroke-linejoin="round"/></svg>"""
    phone = phone_html(t, icon, screen)
    remote = f"""
<section class="sec sky" id="remote" aria-labelledby="h-rem">
  <div class="wrap">
    <div class="couch" id="couch">
      <div class="dev mon"><div class="scrn"><div class="pc" data-pc>
        {screen}
      </div></div><div class="chin"><p class="dsp" data-rhint data-a="{t('在图中手机的画面上轻点“允许”', 'On the phone in the picture, tap Allow')}" data-m="{t('在手机的画面上点按“允许”', 'On the phone’s screen, click Allow')}" data-pa="{t('滑动，把指针移到“允许”，然后轻点', 'Swipe to move the pointer to Allow, then tap')}" data-pm="{t('把鼠标移到手机上，让指针指向“允许”，然后点按', 'Move your mouse over the phone to point at Allow, then click')}" data-b="{t('按住图中的“说话”键，输入一句示例', 'Hold Talk in the picture to type an example')}" data-w="{t('请先点“允许”，再按住“说话”', 'Tap Allow first, then hold Talk')}" data-n="{t('没有修改。再试一次，点“允许”', 'Nothing was changed. Try again and choose Allow')}" data-c="{t('完成', 'Done')}"><span>{t('在图中手机的画面上轻点“允许”', 'On the phone in the picture, tap Allow')}</span><button type="button" data-again hidden>{t('再试一次', 'Try again')}</button></p></div></div>
      {phone}
      <div class="rem">
        <h2 id="h-rem" class="d">{d('用手机<br>控制电脑', 'Control your<br>computer from<br>your phone.')}</h2>
        <p class="lede">{t('手机上直接显示电脑屏幕。Agent 需要确认时，在手机上点“允许”，不必回到桌前。', 'See the computer’s screen on your phone. When your agent needs an OK, tap Allow. You don’t have to go back to your desk.')} <button type="button" class="lnk" data-eye2 data-back="{t('在手机上显示电脑屏幕', 'Show the screen on the phone')}">{t('也可以当触控板用', 'Or use the phone as a trackpad')}</button></p>
      </div>
    </div>
    <p class="long">{t('iPhone、iPad 和安卓手机都能控制 Mac、Windows 和 Linux 电脑。不在同一网络也可以连接，端到端加密。文字、图片和文件可以双向传送。Mac 锁屏时，在手机上输入密码即可解锁。', 'Control Mac, Windows and Linux computers from an iPhone, iPad or Android phone. It works across networks and is end-to-end encrypted. Text, images and files go both ways. If your Mac is locked, type its password on the phone.')}</p>
    <p class="go"><a class="lnk" href="remote/">{t('连接方式和常见问题', 'How it connects, and questions')}{icon('chevron-right')}</a></p>
    <div class="pair">
      <ol class="steps">
        <li>{t('在电脑和手机上安装 Blurt。', 'Install Blurt on the computer and the phone.')}</li>
        <li>{t('在电脑上打开“远程控制 > 添加设备…”，用手机扫描二维码。', 'On the computer, open Remote Control > Add Device… and scan the QR code with the phone.')}</li>
        <li>{t('手机和电脑显示的数字相同时，先在手机上点“配对”，再在电脑上点“允许”。', 'If both show the same digits, tap Pair on the phone, then click Allow on the computer.')}</li>
      </ol>
      <a class="key" href="{IOS}"><img src="{P}assets/qr/ios.svg{v}" width="112" height="112" alt="" loading="lazy"><b class="d">{t('iPhone 和 iPad', 'iPhone, iPad')}</b><span>{t('App Store，未在中国大陆上架，可使用其他地区的 Apple 账户', 'App Store')}</span></a>
      <a class="key" href="{APK}"><img src="{P}assets/qr/android.svg{v}" width="112" height="112" alt="" loading="lazy"><b class="d">Android</b><span>{t('下载 APK', 'Download the APK')}</span></a>
    </div>
  </div>
</section>"""

    # ------------------------------------------------------------------------------------------------ privacy, film, compare
    li = lambda xs: "".join(f"<li>{x}</li>" for x in xs)
    rows = [
        (t("语音识别", "Speech recognition"), t("本机或云端", "Local or cloud"), t("云端", "Cloud"), t("云端", "Cloud"), t("本机或云端", "Local or cloud"), t("云端", "Cloud")),
        (t("价格", "Price"), t("免费，不限字数", "Free, no word limit"), t("免费版每周限额，Pro 每月 12 美元起", "Free with a weekly limit, Pro from $12/mo"), t("免费版每周限额，Pro 每月 12 美元起", "Free with a weekly limit, Pro from $12/mo"),
         t("本机模型免费，Pro 每月 8.49 美元", "Free with local models, Pro $8.49/mo"), t("2,000 词免费，Pro 每月 10 美元起", "2,000 words free, Pro from $10/mo")),
        (t("说完后的等待时间", "Wait after you stop talking"), t("0.29–0.54 秒（M5 Max）", "0.29–0.54 s (M5 Max)"), t("≈3.0 秒", "≈3.0 s"), t("≈1.5 秒", "≈1.5 s"), t("未公布", "Not published"), t("≈0.45 秒", "≈0.45 s")),
        (t("截图并附说明", "Screenshot with a note"), "✓", "–", "–", t("✓ Mac", "✓ Mac"), "✓"),
        (t("录屏整理成事项", "Turns screen recordings into issues and to-dos"), "✓", "–", "–", "–", "–"),
        (t("用手机控制电脑", "Phone controls the computer"), "✓", "–", "–", "–", "–"),
        (t("在手机上听写", "Dictation on the phone"), t("仅用作电脑的麦克风", "Only as the computer’s mic"), "✓", "✓", "✓", "✓"),
        (t("开源", "Open source"), "✓", "–", "–", "–", "–"),
    ]
    table = "".join("<tr><th scope=\"row\">{}</th>{}</tr>".format(r[0], "".join(f'<td{" class=me" if i == 0 else ""}>{c}</td>' for i, c in enumerate(r[1:]))) for r in rows)
    ink = f"""
<section class="sec ink" id="privacy" aria-labelledby="h-priv">
  <div class="wrap">
    <div class="open">
      <h2 id="h-priv" class="d">{d('无需账号，<br>数据保存在<br>你的电脑上', 'No account.<br>Your data lives<br>on your computer.')}</h2>
      <div class="wifi-w"><button type="button" class="wifi" role="switch" aria-checked="true" aria-label="Wi-Fi" data-wifi hidden><i><b>{icon('globe')}<span class="d">Wi-Fi</span></b></i></button>
      <p class="wifi-say" data-wifi-say aria-live="polite" data-on="{t('关闭 Wi-Fi，看看哪些功能仍可使用。', 'Turn Wi-Fi off to see what still works.')}" data-off="{t('没有网络时，亮着的功能仍可使用。', 'With no internet, everything still lit keeps working.')}" hidden></p></div>
    </div>
    <div class="two" data-net>
      <div class="loc"><h3>{t('默认在你的电脑上', 'On your computer, by default')}</h3><ul class="rules">{li([
          t('语音识别', 'Speech recognition'),
          t('截图、语音备注和录屏', 'Snaps, voice notes and recordings'),
          t('截图取字', 'Copying text from the screen'),
          t('听写历史，保留 30 天', 'Dictation history, kept for 30 days')])}</ul></div>
      <div class="net"><h3>{t('仅在这些情况下联网', 'When Blurt goes online')}</h3><ul class="rules">{li([
          t('下载模型和检查更新', 'Downloading models and checking for updates'),
          t('使用你添加的云端模型', 'Cloud models you add yourself'),
          t('整理录屏：文字稿和几张截图会发给你的 Agent', 'Organizing a recording: the transcript and a few screenshots go to your agent'),
          t('发送反馈：仅限你选中的听写', 'Send Feedback: only the dictations you select'),
          t('跨网络的远程控制，端到端加密', 'Remote Control across networks, end-to-end encrypted')])}</ul></div>
    </div>
    <p class="fine">{t('听写历史的保留时间可以更改，也可以不保留录音。所有联网情况见', 'You can change how long history is kept, or stop keeping the audio. Everything that goes online is listed in the ')}<a href="{GH}/blob/main/docs/{t('faq.zh-CN.md#隐私', 'faq.md#privacy')}">{t('常见问题', 'FAQ')}</a>{t('。', '.')}</p>
  </div>
  <div class="wrap cmp" id="compare">
    <h2 class="d s">{d('与其他听写 App 对比', 'How Blurt compares')}</h2>
    <div class="scroll" tabindex="0" role="region" aria-label="{t('对比表', 'Comparison table')}"><table>
      <thead><tr><td></td><th scope="col" class="me">Blurt</th><th scope="col">Typeless</th><th scope="col">Wispr Flow</th><th scope="col">Superwhisper</th><th scope="col">Aqua Voice</th></tr></thead>
      <tbody>{table}</tbody></table></div>
    <p class="fine">{t('信息来自各家官网，核对于 2026 年 12 月。“–”表示官网未提及。等待时间的来源见', 'From each maker’s website, checked December 2026. A dash means it isn’t mentioned there. For the waiting times, see ')}<a href="#speed">{t('上文', 'above')}</a>{t('。', '.')}</p>
    <p class="go"><a class="lnk" href="compare/">{t('更多对比，包括开源 App', 'More apps, open-source ones too')}{icon('chevron-right')}</a></p>
  </div>
</section>"""

    # ------------------------------------------------------------------------------------------------ download
    cmd = "curl -fsSL https://blurt.work/install.sh | sh"
    spec = lambda a, b: f"<div><dt>{a}</dt><dd>{b}</dd></div>"
    kSys, kAsr, kPol, kKey, kIns = t("系统", "System"), t("语音识别", "Speech recognition"), t("文字润色", "Text polishing"), t("听写键", "Dictation key"), t("安装", "Installing")
    cpu, cloud = t("在 CPU 上运行，模型约 1 GB。也可以使用云端模型。", "Runs on the CPU with a model of about 1 GB. Cloud models work too."), t("去掉语气词、排成清单和翻译需要云端模型和你的 API Key。", "Removing filler words, making lists and translating need a cloud model and your API key.")
    systems = [
        ("Mac", [(kSys, t("macOS 13 及以上。本机模型需要 Apple 芯片。", "macOS 13 or later. Local models need Apple silicon.")),
                 (kAsr, t("推荐的本机模型为 2.5 GB。8 GB 内存或基本款 M1、M2 的 Mac 使用更小的模型。", "The recommended local model is 2.5 GB. Macs with 8 GB of memory or a base M1 or M2 use a smaller one.")),
                 (kPol, t("本机模型为 3.4 GB，需要 16 GB 及以上内存。其他 Mac 去掉语气词、排成清单和翻译需要云端模型。", "The local model is 3.4 GB and needs 16 GB of memory or more. On other Macs, removing filler words, making lists and translating need a cloud model.")),
                 (kKey, t("fn，可以在“听写 > 设置”中更改。", "fn. You can change it in Dictation > Settings.")),
                 (t("权限", "Permissions"), t("麦克风、辅助功能和输入监控。截图和录屏需要屏幕录制权限。", "Microphone, Accessibility and Input Monitoring. Snaps and recordings need Screen Recording."))]),
        ("Windows", [(kSys, t("Windows 10（1903 及以上）和 11，x64。", "Windows 10 (1903 or later) and 11, x64.")), (kAsr, cpu), (kPol, cloud),
                 (kKey, t("右 Alt，单独按下时才会开始听写，不影响用 AltGr 输入字符。其他快捷键为 Alt+Shift 加字母。都可以更改。", "Right Alt on its own, so AltGr still types its characters. The other shortcuts are Alt+Shift and a letter. You can change them all.")),
                 (kIns, t("无需管理员权限。安装包尚未签名，SmartScreen 提示时，请点“更多信息 > 仍要运行”。", "No administrator rights needed. The installer isn’t signed yet, so SmartScreen will warn you. Choose More info > Run anyway."))]),
        ("Linux", [(kSys, t("Ubuntu 24.04、Debian 13 及以上，x64。在 Ubuntu 的 GNOME（Wayland）上测试过，KDE 未测试。", "Ubuntu 24.04, Debian 13 or later, x64. Tested on Ubuntu with GNOME on Wayland. KDE hasn’t been tested.")), (kAsr, cpu), (kPol, cloud),
                 (kKey, t("首次使用时由你选择。其他快捷键为 Alt+Shift 加字母。", "You pick it the first time. The other shortcuts are Alt+Shift and a letter.")),
                 (kIns, t('下载按钮提供 .deb。AppImage 在 <a href="https://github.com/AGIHunt/blurt/releases">GitHub Releases</a> 上。', 'The download button gets the .deb. The AppImage is on <a href="https://github.com/AGIHunt/blurt/releases">GitHub Releases</a>.'))]),
    ]
    for n, _ in systems: d(n)
    get = f"""
<section class="fly last" data-fly="end" aria-labelledby="h-get">
  <span class="at" id="get"></span>
  <div class="hero-in">
    <div class="hero-copy">
      <h2 id="h-get" class="d">{d('与 Agent 对话，<br>就用 Blurt', 'Talk to your<br>agents with<br>Blurt.')}</h2>
      <div class="cta">
        {dl}
        <a class="lnk" href="#more">{t('所有平台', 'All platforms')}</a>
      </div>
      {need}
      <div class="cmd"><code>{cmd}</code><button type="button" data-copy="{cmd}" data-done="{t('已拷贝', 'Copied')}">{t('拷贝', 'Copy')}</button></div>
      <p class="fine cmd-say">{t('也可以在终端运行这行命令，或交给你的 Agent 运行。', 'Or run this in Terminal, or give it to your agent.')}</p>
    </div>
    {pads}
  </div>
</section>
<section class="sec sun tail" id="more">
  <div class="wrap plats">
    <a class="key" href="{DMG}"><b class="d">Mac</b><span>{t('macOS 13 及以上', 'macOS 13 or later')}</span>{icon('download')}</a>
    <a class="key" href="/windows"><b class="d">Windows</b><span>{t('Windows 10 和 11', 'Windows 10 and 11')}</span>{icon('download')}</a>
    <a class="key" href="/linux"><b class="d">Linux</b><span>{t('Ubuntu 24.04、Debian 13 及以上', 'Ubuntu 24.04, Debian 13 or later')}</span>{icon('download')}</a>
    <a class="key sky" href="{IOS}"><b class="d">{t('iPhone 和 iPad', 'iPhone, iPad')}</b><span>{t('远程控制电脑', 'Controls your computer')}</span>{icon('phone')}</a>
    <a class="key sky" href="{APK}"><b class="d">Android</b><span>{t('远程控制电脑', 'Controls your computer')}</span>{icon('phone')}</a>
  </div>
  <details class="wrap specs"><summary><span class="d">{d('系统要求和模型', 'Requirements and models')}</span>{icon('chevron-down')}</summary><dl>
    {''.join(f'<div class="sys"><h3 class="d">{n}</h3>' + ''.join(spec(*x) for x in rows_) + '</div>' for n, rows_ in systems)}
    {spec(t('语言', 'Languages'), t('听写测试过中文、英文和中英混说。语音模型共支持约 30 种语言，其他语言的准确度未测。', 'Dictation was tested in Chinese, English and a mix of the two. The speech models support about 30 languages; accuracy in the others hasn’t been measured.'))}
    {spec(t('支持的 Agent', 'Agents'), t('Claude Code、Codex、Cursor、Gemini CLI、Kimi Code、OpenCode、WorkBuddy 等。', 'Claude Code, Codex, Cursor, Gemini CLI, Kimi Code, OpenCode, WorkBuddy and others.'))}
  </dl></details>
  {foot(t, '')}
</section>"""

    fly = lambda n: f'\n<div class="fly gap" data-fly="{n}" aria-hidden="true"></div>'
    dock = [("#hero", "", t("顶部", "Top"), "sun"), ("#dictation", "fn", t("听写", "Dictation"), "mint"), ("#snap", "A", t("截图", "Snap"), ""), ("#record", "R", t("录屏", "Record"), "coral"),
            ("#remote", "", t("远程控制", "Remote Control"), "sky"), ("#privacy", "", t("隐私", "Privacy"), "ink"), ("#compare", "", t("对比", "Compare"), "ink"), ("#get", "", t("下载", "Download"), "sun")]
    dk = {"#compare": icon("list"), "#hero": icon("home"), "#remote": icon("phone"), "#privacy": icon("drive"), "#get": icon("download")}
    dock_h = f'<nav class="dock off" aria-label="{t("章节", "Sections")}">' + "".join(
        f'<a href="{h}" class="{c}" aria-label="{n}">{f"<b>{l}</b>" if l else dk[h]}{icon("waveform") if l == "fn" else ""}<span>{n}</span></a>' for h, l, n, c in dock) + "</nav>"

    title_t = t("Blurt：Agent 时代的输入法，开源语音输入、截图和录屏", "Blurt: the keyboard for the agent era | Open-source dictation")
    desc = t("Blurt 是适用于 Mac、Windows 和 Linux 的开源 App。用语音、截图和录屏，告诉 Claude Code、Codex 等 Agent 你想要什么。本地运行，免费。", "Blurt is an open-source app for Mac, Windows and Linux. Tell Claude Code, Codex and your other agents what you want by voice, screenshot or screen recording. Runs locally. Free.")
    url = t("https://blurt.work/", "https://blurt.work/en/")
    return f"""<!doctype html>
<html lang="{t('zh-CN', 'en')}">
<head>
{meta(zh, '', title_t, desc, P, '#FFD84D')}
<script type="application/ld+json">{facts(zh, url, title_t, desc)}</script>
<link rel="preload" as="image" href="{P}assets/pad/d/hero.webp{v}" media="(min-aspect-ratio: 9/10)" fetchpriority="high">
<link rel="preload" as="image" href="{P}assets/pad/m/hero.webp{v}" media="(max-aspect-ratio: 9/10)" fetchpriority="high">
<link rel="preload" as="font" type="font/woff2" href="{P}fonts/archivo.woff2{v}" crossorigin>{f'''
<link rel="preload" as="font" type="font/woff2" href="{P}fonts/notosc.woff2{v}" crossorigin>''' if zh else ''}
<link rel="stylesheet" href="{P}style.css{v}">
<script>document.documentElement.classList.add('js')</script>
</head>
<body data-base="{P}" data-v="{v}">
<a class="skip" href="#dictation">{t('跳到正文', 'Skip to content')}</a>
<div id="cam" aria-hidden="true"><canvas></canvas><div class="lcd tint"><div></div></div><div class="lcd"><div><b></b><span></span><i class="lv"><i></i><i></i><i></i><i></i><i></i></i></div></div></div>
<script type="application/json" id="lcd-text">{json.dumps(say, ensure_ascii=False, separators=(',', ':'))}</script>
{head}
<main>{hero}{dictation}{fly('a')}{snap}{fly('r')}{record}{fly('peep')}{remote}{fly('glass')}{ink}{get}
</main>
{dock_h}
<script src="{P}main.js{v}" defer onerror="document.documentElement.classList.remove('js')"></script>
</body>
</html>
"""


def fonts():
    """Subsets of Archivo (weight and width axes) and Noto Sans SC (weight axis), both OFL. The full variable fonts are in
    blurt-media/site/v2/fonts-src (or $BLURT_FONTS): Archivo-var.ttf and NotoSansSC-var.ttf."""
    from fontTools import subset
    from fontTools.ttLib import TTFont
    from fontTools.varLib import instancer
    src = Path(os.environ.get("BLURT_FONTS", Path.home() / "workspace/blurt-media/site/v2/fonts-src"))
    latin = "".join(map(chr, range(0x20, 0x7f))) + "–—‘’“”…·×≈→©é✓ñáíóú"
    han = "".join(sorted(c for c in DISPLAY if ord(c) > 0x2e7f)) + "，。、！？：；“”‘’（）…"
    for name, out, text, lim in (("Archivo-var.ttf", "archivo", latin, dict(wght=(400, 900), wdth=(75, 125))), ("NotoSansSC-var.ttf", "notosc", han, dict(wght=(300, 900)))):
        f = TTFont(src / name)
        o = subset.Options(); o.flavor = "woff2"; o.layout_features = ["kern", "liga", "calt", "ccmp", "locl", "mark", "tnum", "palt"] if out == "archivo" else ["ccmp", "locl", "kern"]
        o.notdef_outline = True; o.hinting = False; o.name_IDs = [1, 2, 13, 14]
        s = subset.Subsetter(o); s.populate(text=text); s.subset(f)
        f = instancer.instantiateVariableFont(f, lim)
        f.flavor = "woff2"; f.save(SITE / f"fonts/{out}.woff2")
        print(out, len(text), "characters,", (SITE / f"fonts/{out}.woff2").stat().st_size // 1024, "KB")


def main():
    a = sys.argv[1:]
    old = (SITE / "index.html").read_text() if (SITE / "index.html").exists() else ""
    m = re.search(r"data-stars>(\d+)<", old) or re.search(r">(\d{3,5})</", old)
    stars = a[a.index("--stars") + 1] if "--stars" in a else (m.group(1) if m else "569")
    out = {"index.html": page(True, stars), "en/index.html": page(False, stars), "404.html": lost(), "sitemap.xml": sitemap(), "page.js": page_js()}
    for zh in (True, False):
        for x in topics(lambda a, b: a if zh else b, GH, IOS, APK): out[("" if zh else "en/") + x["slug"] + "/index.html"] = topic_page(zh, x)
    if "--check" in a:
        bad = [p for p, s in out.items() if not (SITE / p).exists() or (SITE / p).read_text() != s]
        for p in bad: print(f"site/{p} differs from what tools/site/build.py writes. Change build.py, then run it.")
        sys.exit(1 if bad else 0)
    if "--fonts" in a: fonts()
    for p, s in out.items(): (SITE / p).parent.mkdir(parents=True, exist_ok=True); (SITE / p).write_text(s); print("site/" + p, len(s) // 1024, "KB")


if __name__ == "__main__":
    main()
