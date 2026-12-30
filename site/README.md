# blurt.work

The project homepage: static files, nothing to build on the server. `index.html` is Chinese, `en/index.html` English; both share
`style.css` and `main.js`.

## The idea

The keyboard for the agent era, as one real object: a small keyboard ("the pad") with only Blurt's keys, and Peep sitting on it. The page is a
camera moving over it. Every section is the inside of one key, in that key's colour, and scrolling flies out of one and into the next.

| Section | Inside | Colour | What a visitor can do there |
|---|---|---|---|
| `#hero` | the whole pad | sun `#ffd84d` | Press the keys (mouse, touch, Tab, or the letters on their own keyboard). The pad's screen is live HTML. Peep looks at the pointer |
| `#dictation` | fn | mint `#5fe3c4` | Watch a take get cleaned up, make it a list, change it by voice, translate it |
| `#snap` | A | white `#f5f7f4` | Really drag over a sample window: snap, copy text, translate; then drag the card into the chat |
| `#record` | R | coral `#ff5a3c` | Scroll through a 5-minute recording as it becomes 52 items, then see the items handed to an agent. The film is here |
| `#remote` | Peep | sky `#69b4e8` | Use the phone on the page as the trackpad, click Allow, hold Talk |
| `#privacy` | the pad's screen | night `#0a0d0d` | Turn Wi-Fi off and see what still works. The comparison is here too |
| `#get` | the whole pad again | sun | Download. fn goes down and Peep hops as it arrives; the keys work here too |

One look in light and dark mode: the colours are the sections.

## Changing the site

Both pages are written by `tools/site/build.py`. **Never hand-edit `index.html` or `en/index.html`.**

1. Copy and structure are in `build.py`, each line with both languages: `t("中文", "English")`. Change both. `d(...)` is the same, set in the
   display face. `style.css`, `main.js` and `llms.txt` are edited here directly.
2. `python3 tools/site/build.py` writes both pages. After changing a `d(...)` line, add `--fonts` (needs the full fonts, see `fonts()`), or new
   characters fall back to the system font.
3. When `style.css`, `main.js`, a font or an asset changes, bump `V` in `build.py`, and the `?v=` in `style.css` and `app-support.css`. `_headers`
   lets browsers keep these for a year without asking.
4. `site/check.sh` fails when the pages differ from what `build.py` writes.
5. New or reworded lines go through the copy judge first ([docs/design/copy.md](../docs/design/copy.md)).

```bash
python3 .claude/serve.py 4173 site                                    # preview at http://localhost:4173
npx wrangler pages deploy site --project-name blurt --branch main      # publish (Cloudflare Pages), from main
```

The production domain is `blurt.work`, bound to the existing Pages project `blurt` (`blurt-bvn.pages.dev`). Its Cloudflare nameservers are
`athena.ns.cloudflare.com` and `kai.ns.cloudflare.com`; the domain registration remains at Alibaba Cloud.

The `agihunt.info` zone has a Single Redirect named **Blurt official site to blurt.work**: match `(http.host eq "blurt.agihunt.info")`, redirect
with `concat("https://blurt.work", http.request.uri.path)`, status **301**, and preserve the query string. Keep the old DNS record and Pages
binding so old links and install commands keep working.

If a stale global API key overrides Wrangler OAuth, run the deployment command with `env -u CF_API_KEY -u CLOUDFLARE_API_KEY` prefixed. Use the
account `2f0c4283882da012b8a3283dcee20cc7`.

## The pad

Rendered in Blender (Cycles) from `blurt-media/site/v2/scene/`, outside this repo with the mascot's own model, which it imports. Change it there
and render again; never retouch the images.

| File there | What it does |
|---|---|
| `pad.py` | The model, lights and camera. One key pitch is 2.0 units |
| `flights.py` | The camera's path through each flight, desktop (16:10) and phone (13:25) |
| `hero.py` | The hero and ending stills and their live parts: each key on its way down (`--mids`), Peep's gaze (7 × 4), talking, hopping |
| `legends.py` | The letters printed on the keys (Archivo and the app's icons) |
| `stills.py` | The film's poster and the social cards |
| `caps.py` | Blank keycaps, six colours, up and pressed, for every key on the page itself |
| `things.py` | The case every computer and phone on the page is made of, light and dark, and the two products of the sample shop |
| `walls.py` | The wallpapers of the two sample computers: the same keyboard in one colour, blue for the Mac, yellow with Peep for the PC |
| `small.py SITE_DIR` | Writes `assets/peep`: the logo, the browser icons and the notch's two frames |
| `all.sh desktop` / `mobile` / `page` | Renders one screen shape, about 15 minutes on an M5 Max, or the page's keycaps and computers |
| `pack.py desktop SITE_DIR` | Writes `assets/pad/d` (or `m`): WebP frames and `meta.json`, the projected corners the live parts sit on |
| `pack_caps.py SITE_DIR` | Writes `assets/caps`, `assets/things`, `assets/desk` and the ending's hop. Run it after `pack.py`, which rewrites `meta.json` without the hop |

- **Peep's beak** (2026-12-24, after the founder found the old one crude and too big): one small round cone cut by a fine line, `'bead'` in `peep.py`;
  `PEEP_BEAK` picks another. Two designers and two visitors compared five shapes without knowing which was which. A sculpted, more lifelike beak
  and a coral mouth lost: the coral competes with the R key, which means "press here", and shows as a flickering dot while Peep talks. The mouth
  opens half as far as before. It hinges at the face, so its corners stay closed, and what shows between the halves is its own dark, never red. With this beak a shut eye lies flush with the head and the smiling eyes have round ends.
  Pictures under 60 px use `'bead-s'`, the same beak half as large again.
- **Shadows and slices.** A key's or a case's shadow takes longer to reach full width than its corner slice is long, so a nine-slice cut a step into it: a line
  at the right, a notch below. `settle()` in `pack_caps.py` brings the shadow in within the corner and fades what still changes, so the middle
  slices only repeat.
- **The glass on the pad** reflects light, so text on it needs shade. `.tint` darkens it with `color-burn`: the glass goes black and a white key
  standing in front of it stays white. A plain dark layer greyed the tops of the keys.
- `#cam` is one fixed canvas behind the whole page. With JavaScript every section is transparent (`html.cam`): the camera shows a flight, and
  between flights it is painted the section's flat colour (`paint()` in `main.js`). So no frame ever shows an edge between two sections. Each
  flight starts and ends on a surface that fills the frame, tinted into that colour. Without JavaScript, or with Reduce Motion, the sections
  have their own backgrounds.
- A flight takes about two thirds of a screen of scrolling (`.gap`). What is on screen fades before it starts and the next heading fades in as it
  lands (`edges()`), so there is no empty screen and no text over keys. Keep the flights short: every reviewer of the first version tired of
  them by the third.
- `measure()` clears every fade before it lists the sections again, and `tick()` works the fades out after the camera has moved. Otherwise a jump, or a
  phone's address bar coming and going, leaves a section unseen (both happened, 2026-12-25).
- The tint into the next colour comes only in the last sixth of a flight, or the yellow turns muddy. The heading waits until the colour fills the
  window, so no text ever sits on a key.
- When the whole pad is in view it fits the window (`pose()`), so the words have room at any shape from a square to 21:9. Check 1366 × 640: that is
  what a Windows laptop leaves the page.
- A pressed key moves through rendered depths (up, 35%, 70%, down). Fading straight from up to down showed two letters at once.
- The last picture (`end.webp`, as sharp as the hero) moves up with the page, and the download keys follow it.
- The screen's text is HTML placed on the rendered glass with a `matrix3d` from `meta.json`, so it is translated, not rendered.
- A flight's frames load when it is within two screens of view, coarse first (every 8th, then 4th…), so a fast scroll always has a picture.
- Narrower than 9:10, the phone set is used. With Reduce Motion the flights are left out and the page is still.

## The keys on the page

`assets/peep/logo.svg` is a copy of the app's `assets/brand/peep/peep-vector.svg`: change it there, then copy it.

Every key on the page is a rendered cap (`assets/caps/<colour>-<up|dn>.webp`) stretched as a nine-slice `border-image`, so buttons, shortcuts,
the Wi-Fi switch, the comparison's Blurt column and the download cards are the pad's own plastic. In CSS, `--k` is the size of one texture pixel
and `--f` the cap's face colour under it. Pressed swaps the picture and moves the label down.

Hairlines show where slices meet unless every edge is on a whole screen pixel that is also a whole 64th of a CSS pixel, the finest step browsers
keep: steps of 2 px at 150%, 4 px at 125%. `px()` in `main.js` sets that step (`--px`), the CSS rounds the slices to it, and `--x0 … --y1` move the
edges of each key onto it. The top slice gives way first when a key is lower than its slices, or the browser shrinks all four off the grid.
That grid only helps where the page knows the scale. Under a pinch, an odd zoom or a preview pane it doesn't, and the slices show hairlines. So once the page is
quiet, `fuse()` draws each key into one picture of its own size, up and pressed, and `.one` puts it in the slices' place (2026-12-25; no slower to scroll).
The cases (`.dev`) keep their slices: their lines are too faint to see, and pictures that size would cost too much memory.

## The computers, the phone and the tray

Rule: **interface sits on glass, or is moulded in the pad's plastic; nothing is a flat card or a pasted screenshot.** The first version of this page had
real screenshots and web cards beside the renders, and the founder and every reviewer saw two products.

- `.dev` is a rendered slab (`things.py`) stretched as a nine-slice, `.inky` in the dark plastic; `--c` is the size of one of its pixels. `.scrn` is
  the black glass in it, `.dsp` a small display that says what to do next, `.chin` the row under the screen with the display and the keys.
- `#snap`: a computer whose own keys start the three demos. The shop sells what the pad could sit beside (rendered lamp and mug). The coupon line shows
  the bug by itself: applied, −$0.00.
- `.reel`: 52 items are 52 keys, coloured by kind. On computers each title is printed on its key; on narrow screens the key carries the kind's icon
  and the display above reads out the one you tap. Two visitors saw the colours and could not say what they meant, so a legend under the keys names
  the four kinds with their counts. Keys sit in wells, and only the ones already pressed in answer to the pointer.
- `#couch`: the phone (`tools/site/phone.py`) is live HTML in the app's own layout and names for a Windows PC (`Deck.pc` in `apps/ios`). Change it when
  the app's keys change, then run `python3 tools/site/phone_shot.py` for the `remote/` page.
- Two shadows only: the rendered one outside, soft and short inside a screen.

## Per system

`on(sys, zh, en)` in `build.py` writes a line for one system only (`data-os`), shown by the `os-*` class `main.js` puts on `<html>`. Use it where
the sentence differs (permissions, SmartScreen, the model's size). Where only key names differ, `swap()` renames them. The sample windows also take that system's own title bar.

## The phone in the Remote Control section

It shows the computer's screen by default, as the app does: `screen` in `build.py` is written twice, on the desk and inside the phone
(`.see .mini`), so both always show the same thing. The picture zooms in until the terminal fills the phone (`--z`), as `ViewPort` in the iOS app
does. What's under the finger is what's clicked. The phone's screen key (`data-eye`) and the link in the text put the picture away; then the glass
is a trackpad (`.tp`).

## Topic pages, search engines and AI assistants

People who don't know Blurt search for what it does. Each topic page (`tools/site/topics.py`: `dictation/`, `agents/`, `copy-text/`, `remote/`, `compare/`,
and the same under `en/`) answers one such question: the answer in the first paragraph, then steps, a table of facts and the common questions.
They need no JavaScript; `page.js` only names the visitor's system, and `build.py` cuts it out of `main.js` so the two can't drift apart.

- **One product, one name.** AssemblyAI also has an open-source dictation app called Blurt, and PyPI has a `blurt` package; search results mix the
  three up (checked 2026-12-24). Every page's structured data (`facts()` in `build.py`) has the same `@id`, the repository, the App Store page and a
  `disambiguatingDescription`. `llms.txt` says it in words. Write "Blurt by AGI Hunt" or link blurt.work wherever a third party describes the app.
- **Structured data:** Organization, WebSite, SoftwareApplication, VideoObject on the home page; FAQPage and BreadcrumbList on the topic pages. A question
  in the data is always visible on the page.
- **`sitemap.xml`, `404.html` and `page.js` are written by `build.py`.** Without a `404.html` Cloudflare Pages answers every wrong address with the home page
  and status 200; that was so until this version, `robots.txt` and `sitemap.xml` included.
- **The first paragraph names the app** ("Blurt is a free, open-source app for Mac, Windows and Linux") before any shortcut: a search visitor or an
  assistant may read nothing else. Keys are written for every system there, since search engines see the Mac's.
- **With each release** change `REV` and `DAY` in `build.py`, and check the other apps' facts in `topics.py` again (each has its source beside it).
- **After a deploy** run `python3 tools/site/indexnow.py --send`: it tells Bing and the other IndexNow engines which pages changed.

## Safari on the iPhone

It draws the page's flat colour behind its address bar, so `html` has the section's colour (`--bg`) and the camera fades into it at the bottom.
Playwright's WebKit does not draw perspective, so the text on the pad's screen looks misplaced there. Check it in the iOS Simulator.

## Type

Archivo for everything Latin, with its weight and width axes: in the dictation section each word's weight and width shows how loud it was.
Chinese display lines are Noto Sans SC (weight axis), body text is the system font. Commands, paths and times are IBM Plex Mono. The first two
are subset variable fonts (OFL).

## Assets

- `assets/pad/`: the pad (above).
- `assets/promo.mp4` (Chinese page) and `assets/promo-en.mp4` (English page): the film (v4, 2026-12-25), 56 s, H.264 1080p with faststart, about
  9 MB each, loaded on click. Music and on-screen words, no narration, so nothing is lost with the sound off. `assets/film-poster.jpg` has no words
  and is the poster of both; the READMEs use `assets/film-poster.jpg` at the top of the repo, the same picture with a play key (`tools/site/film_poster.py`). Source:
  `~/workspace/launch-film/projects/blurt-pad`, outside this repo (its README says how to change it).
- `assets/phone/remote-{en,zh}.webp`, on the `remote/` page: a picture of the home page's phone, written by `python3 tools/site/phone_shot.py`.
- `assets/qr/{ios,android}.svg`: the download codes, also used by the repo's READMEs, drawn by `python3 tools/site-qr.py`. They hold
  `blurt.work/ios` and `blurt.work/android`; `_redirects` sends those to the App Store and to one release's APK. **With each release, move
  `/android`, `/windows` and `/linux` to the new files and deploy.** `tools/site/build.py`'s download buttons use the last two.
- The picture on the OR-21 item is the order from the sample shop in `#snap`, the same HTML, so it follows the page's language. `assets/av/`: the two people in the sample chat.
- `assets/og.png`, `assets/og-en.png`: social cards, 1200 × 630. `assets/peep/`: the header logo, favicons and `n-still.webp` for the notch.

## Install path

The primary action is the DMG (`releases/latest/download/Blurt.dmg`; attach both `Blurt-$VERSION.dmg` and `Blurt.dmg` to every release). The
second path, for agents, is `install.sh`: `curl -fsSL https://blurt.work/install.sh | sh` installs the same app and opens it. Windows and Linux
download through `/windows` and `/linux`. The main button names the visitor's own system; on a phone it copies or shares the link. On Windows
and Linux the page also names that system's own keys (`swap()` in `main.js`), and the line under the button says what the system needs.

## Copy

Numbers are measured or sourced (docs/positioning/facts.md), and competitors' numbers name who measured them. The 52 items are one real 5-minute
recording's count; their titles here are made up. No version history, no before/after.

`llms.txt` is the fact sheet for AI agents (linked from both pages' `<head>` and footer). Only put in it what the README or the design docs back
up, and update it with the pages.
