# Brand: Peep

Peep is Blurt's character and mark: a soft 3D clay chick — a gradient sphere (green → mint → sky), two glossy black eyes
with one highlight each, a small dark slate beak: one cone with a fine line for the mouth (new on 2026-12-25). The brand book (`blurt-media/brand-book/index.html`) defines it:
the character, the four rendering families, the colours, every scene and every state.

## The one source

Peep is a Blender model, `blurt-media/logo/peep/peep.py`. Its renders are packaged in
`blurt-media/logo/peep/release/` (`MANIFEST.md` lists every file; the package is complete when its first line says
`Status: COMPLETE`). **Nothing in this repo draws Peep.** `import_peep.py` copies and converts the package:

```
python3 assets/brand/import_peep.py               # from ~/workspace/blurt-media/logo/peep/release
python3 assets/brand/import_peep.py --src DIR     # another package with the same layout
python3 assets/brand/import_peep.py --list        # what it writes
python3 assets/brand/import_peep.py --only icons    # only the app icon (TILE in the script: the dark tile)
python3 assets/brand/import_peep.py --only windows  # only the Windows / Linux outputs (web Peep, Tauri icons, tray)
python3 assets/brand/import_peep.py --only phones   # only the iPhone's and the Android app's icon
```

It needs Pillow, and Xcode's `actool` for the macOS 26 icon (it runs `assets/color/build.py --car`). Run it again
whenever the package changes, then rebuild the review page (`cd web && pnpm --filter @blurt/review build`).

## What it writes

| Output | From | Used by |
|---|---|---|
| `skills/blurt/recorder/macos/Sources/BlurtApp/Resources/Peep/<set>-<state>.webp` | `app/<set>/<state>/NNNN.png` | the mascot (`Icons/Mascot.swift`): sprite sheets, 10 columns; `dark` (from `app/dark-s`, the larger beak: the island) has every state, `dark-l` (from `app/dark`) idle, hello, done, thinking, `paper` idle, hello, done; idle at 15 fps, the rest 30 |
| `…/Resources/Peep/glyph-<state>.png`, `glyph-<state>@1x.png` | `app/glyph/<state>/NNNN@2x/@1x.png` | the menu bar (`App/MenuGlyph.swift`): template frames as strips |
| `…/Resources/Peep/peep.json` | measured from the frames; `app/frames.json` | sheet geometry, fps, each talking frame's beak opening (the level → frame map), the blink's frames |
| `skills/blurt/assets/AppIcon.icns` | `app/icon/dark/Peep-dark.icns` | Blurt.app `CFBundleIconFile` (macOS 13–15; `record.py`) |
| `assets/brand/AppIcon.icon` | `app/icon-layers/` (the larger beak) + the tile colours in `MANIFEST.md` | macOS 26 icon, the dark tile in both appearances → `Assets.car` (`CFBundleIconName`) |
| `skills/blurt/assets/icon.png`, `icon-16.png`, `icon-32.png` | `app/icon/dark/` | the review server's `/icon.png`, fallbacks |
| `skills/blurt/assets/peep-done.webp`, `peep-done-dark.webp`, `favicon.png` | the done clip's happy eye; `web/favicon-32.png` | served next to the review page (its Done screen, its favicon) |
| `…/Resources/Keyboard/` (not by `import_peep.py`: `assets/brand/keyboard/keyboard.py`) | `blurt-media/site/v2/scene/pad.py`, the website's keyboard with blank keys; Peep stands on it, so render it again when Peep changes | the first run (`Onboarding/KeyboardPage.swift`) |
| `assets/brand/app-icon-paper.png`, `app-icon-dark.png` | `app/icon/*/icon_1024.png` | reference |
| `assets/brand/peep/*.svg` | `app/vector`, `app/flat`, `app/glyph` | the vector, flat, mono and glyph drawings |
| `assets/peep-readme.png`, `peep-readme-dark.png`, `assets/logo.png` | `readme/peep-logo[-dark].png`, the side still | the README header (`<picture>`, GitHub light and dark) |
| `web/packages/review/src/assets/peep-vector.svg`, `peep-thinking.png` | `app/vector/peep-vector.svg` (numbers rounded), the thinking glyph frames | the review page's top bar and organising pill (inlined: the page has a 400 KB budget) |
| `web/packages/ui/src/assets/app-icon.png` | the dark tile at 160 | reference (the Tauri empty states show Peep alone now, as the Mac's) |
| `web/packages/icons/peep/<tier>-<state>.webp`, `peep.json` (`--only windows`) | `app/dark-s/`, `app/dark/` | Windows / Linux: `@blurt/icons/mascot` (`mascotHtml`, `<Mascot>`; a shared 30 fps ticker, the still frame with reduced motion). Cut like the Mac's sheets, per tier: `xs` (32 px square) and `s` (64) for the island — idle, listening, talking (the beak with the level), thinking, done, error; `l` (192) for the app window — idle, hello, done. Each app imports its own tier (`@blurt/icons/peep-s`, `peep-l`) |
| `apps/desktop/src-tauri/icons/icon.ico`, `icon.png`, `32x32` `64x64` `128x128` `128x128@2x.png`, `icon.icns`; `crates/blurt-capture/demo/icons/` (`--only windows`) | `app/icon/dark/` | the Tauri app's icon (bundle, the window's title bar, the taskbar): the dark tile; the .ico holds 16 (flat), 24 and 32 (the vector), 48, 64 and 256 (clay) |
| `apps/desktop/src-tauri/icons/tray-black.png`, `tray-white.png` (`--only windows`) | `app/marks/tray-*.png`, centred on a 64 px square | the Tauri tray (`lib.rs`): white on dark panels, black on light ones and as the macOS template |
| `apps/ios/…/AppIcon.appiconset/icon.png`, `apps/android/…/res/mipmap-*/ic_launcher*.png` (`--only phones`) | `app/icon/dark/` on black | the phone apps' icon |

## Rules the app keeps

- The rendering family by size: clay from 56 device px up, the vector 24–56, the flat mark 16–24, the template glyph
  in the menu bar only.
- Two beaks: the larger one (`app/dark-s`, `out/small` in the model's folder) wherever Peep is under 60 px, the plain one
  elsewhere (`docs/design/system.md` §6).
- One eye size, one highlight per eye; the beak is slate, a step lighter on black, never white; no front view; no
  gradient behind Peep's gradient.
- Menu-bar frames are template images (black + alpha) with their ink at least half a point inside the 18 pt box in
  every frame (`PeepTests`).
- States: idle, hello, listening, talking, thinking, done, error (`docs/design/system.md` §6.1).

## Not done here

- The web plays the dark sets on light surfaces too (the Mac does so for every clip its paper set lacks). A `paper` tier
  in `WEB_TIERS` would let the window match the Mac's paper lighting.
- The site and the film keep their own copies (`blurt-media/site`, `blurt-media/film`).

## Legacy

The chicks Peep replaced (the 1A round chick's strips, the 4A line chick's `chick.swift` and `build.py`, its SVGs and
the earlier logos) were removed on 2026-11-09, together with the old chick's line glyphs in `assets/icons/`
(`chicken`, `blurt`, `egg`, `egg-fill`, `hatch`, `hatched`, `peck`). Git history keeps them: they were in
`assets/brand/legacy/` up to `b86575ac`.

Peep's own sources (`blurt-media/logo`, `blurt-media/brand-book`) are backed up in the private Hugging Face dataset
`Xunjun/blurt-peep-brand`.
