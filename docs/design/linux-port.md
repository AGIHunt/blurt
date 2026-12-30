# Linux: Blurt on Ubuntu 26.04 GNOME (Wayland) — design and first build (2026-11-05)

Issue #34 asks for Ubuntu 26.04. The Tauri app already builds for Linux, but dictation, voice notes and Copy Text are
`#[cfg(windows)]`, and recording uses `x11grab`. Ubuntu 25.10 dropped the GNOME Xorg session, so 26.04 is Wayland
only: no global key hook, no `SendInput`, no foreground-window API, no window positioning, and `x11grab` sees only
XWayland windows. This doc measures each replacement on a real 26.04 GNOME desktop and picks one; §Built says what
the first build changed and what it was tested on.

## Answers

- **Dictation key: the GlobalShortcuts portal by default, evdev as an opt-in for right Alt alone.** The portal gives
  press *and* release for normal keys and combos, so tap / hold / double-tap work. It can't bind a modifier alone:
  `Alt_R` fires once on press, never releases, and then breaks the app's other shortcuts. Right Alt alone needs
  `/dev/input` (the `input` group), which is a system-wide key reader, so it stays an explicit choice.
- **Typing the text: the RemoteDesktop portal.** Its keyboard sends Ctrl+V (Ctrl+Shift+V in terminals); the text goes
  on XWayland's clipboard (built that way — the portal's Clipboard interface was the plan, §Built says why not). One system dialog, then a restore token: no dialog again. CJK
  works. Typing characters as keysyms drops everything non-Latin-1, so it's not used.
- **Which app a take goes into: AT-SPI.** Focus events give the app, pid, role (`terminal`, `text`,
  `password text`) and the text before the caret, on Wayland. Firefox / Chromium / Electron only join when
  accessibility is on at their launch, so Blurt turns `org.a11y.Status.IsEnabled` on, as Orca does.
- **Mic: cpal as it is.** ALSA's `default` goes to PipeWire through `pipewire-alsa`. No code change beyond the cfg.
- **Recording: ScreenCast portal → PipeWire → `gst-launch-1.0 pipewiresrc` → raw frames → ffmpeg.** ffmpeg 8.0 on
  26.04 has no PipeWire input. One dialog, then a restore token.
- **Snaps and Copy Text: the Screenshot portal.** Its permission dialog only shows while Blurt is the focused app, so
  onboarding asks for it with Blurt's window in front. After that, 0.33 s per shot from the background.
- **Overlays (island, cards, picker, note): run the app under XWayland** (`GDK_BACKEND=x11`). Native Wayland
  centres the island and ignores keep-above. Under XWayland it sits where we put it, stays on top and takes no focus,
  which is what `blurt-capture`'s overlay code already assumes on Linux. The picker (2026-12-07) sends its rects in
  window **physical** px and lets the page convert with `devicePixelRatio`: on GNOME 48 XWayland `Monitor::scale_factor`
  reports 2 while WebKit's `devicePixelRatio` is 1.7, so converting in Rust (the old way) put the picked area ~18 %
  further right/down and OCR read text below the selection. On more than one monitor each one gets a
  picker window and the first drag wins (no loupe there: one picture is taken, for the pick itself): an XWayland client gets no pointer motion over native Wayland
  windows, so `cursor_position()` goes stale (measured: fixed at `(2656,1514)` on the left monitor while the pointer
  was being moved on the right primary) and the picker used to open on the wrong screen. A single desktop-wide window
  does not work either — XWayland anchors it at the primary's work area, leaving the other monitor uncovered. Windows
  keeps the monitor's scale and one picker, on the monitor under the pointer.
- **OCR and speech: unchanged.** RapidOCR (`screen_ocr.py`) and sherpa-onnx are the same Python code as on Windows.
  Polish is cloud-only, as on Windows; the key goes in the Secret Service instead of Credential Manager.

## Test rig

GCP `ordo-platform`, asia-southeast1-b, n2-standard-8 (8 vCPU Cascade Lake, 32 GB), image
`ubuntu-2604-resolute-amd64-v20261104a` (26.04.1, kernel 7.0), `--enable-display-device`, `ubuntu-desktop-minimal`.
GDM auto-logs in a test user into a real GNOME 50.1 Wayland session on the virtual display (1920×1080, llvmpipe).
Versions: mutter 50.1, xdg-desktop-portal 1.21.1, xdg-desktop-portal-gnome 50.0, PipeWire 1.6.2, WirePlumber 0.5.13,
WebKitGTK 2.52.6, ffmpeg 8.0.1, IBus 1.5.34.

Driving it: a uinput keyboard and a uinput tablet act as the user's hands (they go through libinput like real
devices); a test-only Shell extension sets `unsafe_mode` so `org.gnome.Shell.Screenshot` and `Eval` work over SSH.
Portal probes are small Python/Gio scripts that register the host app id `dev.blurt.desktop` through
`org.freedesktop.host.portal.Registry` (the dialogs then say "Blurt"). Scripts: the session notes folder, `rig/`.

Portal versions on 26.04: GlobalShortcuts 1, RemoteDesktop 2 (device types 7), Clipboard 1, ScreenCast 5,
Screenshot 2, InputCapture 1. mutter has **no** `ext_data_control` / `wlr_data_control`, so `wl-copy` style
clipboard tools don't work in the background. On GNOME 48 (Debian 13, xdg-desktop-portal-gnome 48.0) a
successful `BindShortcuts` answers with code 2 — the backend leaves its `response` variable unset — while
the accelerators are grabbed and the shortcut list is in the payload. `hotkeys.rs::portal::start` treats 2
as a successful bind when `ListShortcuts` returns shortcuts, then goes on to receive `Activated`; otherwise
every global shortcut is silently dead.

## The dictation key

| Way | Right Alt alone | Combo / single key | Press + release | Other keys (Esc, Shift, Ctrl) | Setup |
|---|---|---|---|---|---|
| GlobalShortcuts portal | ✗ fires once, no release, then the app's other shortcuts stop | ✓ | ✓ press, repeats every 30 ms after 0.5 s, release | only keys bound as shortcuts | one dialog, remembered |
| evdev `/dev/input` | ✓ | ✓ | ✓ < 1 ms | ✓ every key | user in `input` group + log out/in |
| IBus engine | – | – | – | only while Blurt is the active input method | replaces the user's IME |

Portal, measured (F9, Shift+Alt+R, Menu, Escape bound by `dev.blurt.desktop`): `Activated` arrives at the press,
then again every 30 ms while held (auto-repeat, must be deduplicated), `Deactivated` at the release; event time vs the
key's own time within 2 ms. The first `BindShortcuts` shows GNOME's "Add Keyboard Shortcuts" dialog listing every
shortcut with its key (the user can change them there; later in Blurt's Settings, §The shortcuts); later sessions bind in
9–150 ms with no dialog. Alt+Space never reaches the portal: it's GNOME's window menu.

evdev, measured: without the `input` group the user can't open any keyboard; with it, every key of every keyboard,
read < 1 ms after the kernel's timestamp. Devices come and go (USB, Bluetooth, our own uinput rig), so the reader has
to watch for new ones. It only reads — the key still reaches the app in front. **A lone right-Alt tap opens Firefox's
menu bar** (checked), the same problem Windows had; the fix is the same idea: when the key is used alone, send a
harmless key through the RemoteDesktop session while Alt is still down so the app sees "Alt + something". With
"either Alt" as the dictation key the left Alt gets the same (`ALT_KEY`; it was the right one only, on Windows too:
docs/design/windows-parity/dictation.md). Since 2026-12-11 right Ctrl can be the key too, and any key or combination the
cancel key (which, like Esc, also reaches the app). A combination can't start dictation here: evdev can't keep it from the
app in front, so Settings has no Custom… for it. In portal mode the key is GNOME's, as before.

**Decision.**
- Default: a portal shortcut, tap or hold, through the same `DictationTrigger` as the Mac/Windows. Suggested key:
  **Menu** on keyboards that have one (a single key next to right Alt, press/release measured), else Ctrl+Alt+Space;
  the user can pick another in GNOME's dialog. Everything inside a take that needs other keys (double-tap ⇧ / ⌃ to
  switch style, Esc to cancel) comes from evdev when it's on; in portal mode Esc is a second, short-lived portal
  session bound only to Escape for the length of a take (built 2026-12-27, §The shortcuts), and the
  double-tap modifiers are not available — the island's buttons do the same, and nothing on screen offers Shift.
- Opt-in "Use right Alt alone": Settings explains that it lets Blurt read the keyboard, runs
  `pkexec usermod -aG input $USER`, and asks for a log out/in. Then evdev drives the trigger exactly like
  `keys_win.rs` does (sided key codes mapped to the VK codes `trigger.rs` already speaks).
- `DictationTriggerTests` stay the spec; the Linux key sources only produce `Event::Key` / `Event::Tick`.

## The shortcuts (2026-12-27)

Up to 1.5.0 Blurt named its shortcuts to GNOME once per launch and took the config's keys for GNOME's. So Home listed keys
after a Cancel, a key changed in Settings changed nothing in GNOME, and Esc was never bound. What GNOME 50 does (read in
xdg-desktop-portal-gnome and gnome-control-center, then measured on the VM):

| | |
|---|---|
| When it asks | only when a shortcut **id** is new to it. An id it knows keeps its keys and its name, whatever is proposed |
| Its list | exactly the ids of the last bind: one left out is forgotten, and asked about again when it comes back |
| Cancel | response 2 and no shortcuts, for all of them, the known ones too; binding the old ids again is silent (16–35 ms) |
| The dialog's place | over the window given as `parent_window`; without one, behind the window in front |
| The keys it reports | a sentence in the user's language ("Press \<Alt\>\<Shift\>a") |
| Keys proposed | keysym names: `space`, `slash`. "Space" and "/" come up as Disabled |
| Changing them later | GNOME Settings › Apps › Blurt doesn't list them, though the dialog says it does |
| Escape | binds; create + bind 13 ms, close 1 ms |

**Decision.**
- `~/.blurt/portal/shortcuts.json` (`hotkeys/ledger.rs`) holds what GNOME accepted, what the user refused and the id each
  action goes by. A key changed in Settings is offered under a new id (`snap`, then `snap-2`), so GNOME asks and its own
  binding changes. After a Cancel the old ids are bound again, and Settings keeps the old key.
- Every screen shows the keys GNOME reports, never the config's. None yet: Home and Settings say "Keyboard shortcuts aren't
  added yet" with Add…. A refusal is remembered: the next launch doesn't ask by itself.
- A swap, and Restore Defaults, are one question. No swap is offered for a key Blurt can't propose (Menu, Print). A removed key or a feature turned off needs none.
- A key GNOME has said yes to counts as wanted until the config has it (`PENDING`). Without that the config was read in
  between, the shortcut looked unwanted and GNOME forgot it (seen once on the VM).
- **Esc is asked about by itself**, under a second app id (`dev.blurt.desktop.cancel`, a hidden desktop file in the .deb, on its
  own D-Bus connection): in the main list it would be Blurt's all day, and no other app would get it. It is bound only while
  something can be cancelled: a dictation, a voice note, the countdown, the pen, a picker, the text card under the pointer. The
  question comes once, after the others (also on the first start after an update), and the other keys work while it is open. Refused: no line names Esc, the slow lines have a Cancel button, and
  the right button leaves the area picker.
- The rpm and the AppImage have no such desktop file, so there Esc isn't offered.
- The picker names F, L and ? only when it has the keyboard. GNOME often leaves that with the app in front.
- The pen has no key: it is a recording's only, and a bind for one recording would ask each time.

GNOME's own limits, not worked around: closing Blurt while GNOME's screenshot question is open hangs xdg-desktop-portal until it is
restarted or the user logs out, and no shortcut works in the meantime; the dialog can't be told which row changed.

## Putting the text in

| Way | gedit | Ptyxis (terminal) | CJK | Focus taken | Setup |
|---|---|---|---|---|---|
| RemoteDesktop: Clipboard + Ctrl+V keycodes | ✓ | ✓ with Ctrl+Shift+V | ✓ | no | one dialog, restore token |
| RemoteDesktop: keysyms | Latin-1 only (`abc-é-中文` → `abc--`) | – | ✗ | no | same |
| Native Wayland GTK clipboard (unfocused) | ✗ silently ignored | – | – | – | – |
| XWayland GTK clipboard (unfocused) + any Ctrl+V | ✓ | – | – | no | needs a key sender too |
| AT-SPI `EditableText.InsertText` | GTK text views only | ✗ (terminal isn't editable) | ✓ | no | none |
| uinput (ydotool) Ctrl+V | ✓ | ✓ | (clipboard still needed) | no | `input` group |

RemoteDesktop, measured: `CreateSession` 3 ms, `SelectDevices` 1–4 ms, `Start` 8 ms with a restore token (first time:
the dialog), `SetSelection` 1 ms, Ctrl+V 2.5 ms; the target app pulls the text through `SelectionTransfer` right after
the keys. Plain Ctrl+V in Ptyxis pastes nothing (bash reads it as quoted-insert); Ctrl+Shift+V works. Each `Start`
returns a new single-use token; we keep the latest.

GNOME's dialog is titled only "Remote Desktop", has **"Allow Remote Interaction" off by default** and "Allow Clipboard
Access" on, and a "Remember This Selection" box. If the user clicks Share without turning interaction on, `devices` is
0 — onboarding must check and explain. While a session is open GNOME shows an orange "remote" chip in the top bar; it
goes away when the session closes.

**Decision.** Open a RemoteDesktop session at the take's key-down (8 ms with the token), close it after the paste. The
orange chip then shows while Blurt is listening, like a recording light, and never sits there idle. Text goes in
through the clipboard (saved first and put back afterwards, the way Windows does), then Ctrl+V, or Ctrl+Shift+V when
the take's app is a terminal. (Planned through the portal's Clipboard; built on XWayland's — §Built.)

## Which app the take goes into

The Mac and Windows only paste into the app the take started in, read the field before the caret for polish, and hold
the text in password fields. On Wayland only AT-SPI gives any of this to an app. Measured, from focus events
(`object:state-changed:focused`), 10–20 ms after Alt+Tab:

| App | AT-SPI says |
|---|---|
| Ptyxis | app `ptyxis`, pid, role `terminal`, Text with the screen before the caret, not editable |
| GNOME Text Editor | role `text`, editable, EditableText + Text, caret, text before it |
| zenity `--password` | role `password text` |
| Firefox (default) | nothing |
| Firefox after `org.a11y.Status.IsEnabled = true` and a restart | app `firefox_firefox`, pid |

**Decision.** Blurt sets `IsEnabled` at first run (apps started later expose themselves; Chromium/Electron get a bit
slower with accessibility on — to measure with VS Code in the build round) and keeps a focus listener running. The take
records the focused app/pid/role at key-down; delivery compares with the focus at paste time. When nothing is known
(an app without accessibility), it pastes with Ctrl+V and doesn't claim to know the app. Terminals by role
`terminal`, or by app name for ones that don't speak AT-SPI (kitty, Alacritty, WezTerm, Ghostty: table in `apps.rs`).

## Mic

cpal 0.16 sees one host (ALSA) with devices `default` and `pipewire`; `default` goes to PipeWire's default source.
Measured with a virtual source playing speech: first samples 32 ms after `play()`, 4.01 s of audio for 4 s, 44.1 kHz
stereo float (the existing resampler takes it to 16 kHz mono). The device to use is chosen in GNOME Settings → Sound,
so Blurt shows that name (from PipeWire) and doesn't offer its own picker. ALSA prints "Unknown PCM pulse/jack/oss"
on stderr while enumerating — cosmetic, silenced with `snd_lib_error_set_handler`. GNOME has no mic permission for
host apps (only Flatpak), so there is nothing to ask.

## Recording

ScreenCast (monitor, cursor embedded, `persist_mode` 2): the first `Start` shows "Blurt wants to share your screen"
with the monitor list and "Remember this selection"; with the token, `Start` takes 17 ms, no dialog. Then
`OpenPipeWireRemote` gives a fd; `gst-launch-1.0 pipewiresrc fd=… path=<node> ! videoconvert ! videorate !
video/x-raw,format=I420,framerate=30/1 ! fdsink` pipes raw frames to ffmpeg (`-f rawvideo`, libx264 veryfast).
Measured 1080p: 293 frames in 9.77 s at a steady 30 fps; ffmpeg ~1.1 cores, gst-launch ~0.1 core. The first frame
arrives ~0.9 s after start, so the countdown has to cover it and the A/V clock starts at the first frame, not at
`Start`. GNOME shows its screen-share chip while recording, and it is in the video (top-right corner).

Overlays can't be hidden from the capture on Linux (no `WDA_EXCLUDEFROMCAPTURE`); `region.rs` already keeps the bar
outside the recorded area on Linux. A region is a crop of the monitor stream.

**Decision.** The app does the portal (ashpd `screencast`) and hands the fd and node to `record.py` (`--pw-fd`,
`--pw-node`); `record.py` runs gst-launch → ffmpeg instead of `x11grab` when it gets them. gst-launch and the PipeWire
plugin come with the Ubuntu desktop (to confirm on the fresh VM); the .deb depends on them and on `ffmpeg`.

## Snaps and Copy Text

Screenshot portal, `interactive=false`: the first call fails with "Only the focused app is allowed to show a system
access dialog" unless Blurt is the focused app; once allowed (stored in the permission store under `screenshot`), each
shot takes 0.33 s and returns a PNG in `~/Pictures` (Blurt moves it into the session and deletes the original). The
picker then works on that still, as on Windows. Copy Text uses the same still and the existing RapidOCR path.

## Overlays

A GTK window with the island's settings (undecorated, keep-above, no focus, skip taskbar) moved to (780, 40):

| Backend | Where it ended up | Keep above |
|---|---|---|
| Wayland | (813, 526) — centred by mutter | no |
| XWayland | (780, 40) | yes, and no focus taken |

**The island and the keyboard (2026-12-27).** The Cards panel, the project switcher and a snap's note need the keyboard while
another app has it. Three things GNOME does differently, all in overlay.rs and hotkeys/portal.rs:

- **Taking it.** mutter gives a window the keyboard only when it asks with a time newer than the user's last action. Tauri's
  `set_focus` sends none, so the panel opened deaf (Esc and the arrows went to the app underneath). `take_keys` presents the
  window with the X server's time.
- **Not while the shortcut is held.** A window that takes the keyboard with the shortcut's key still down sees it pressed and never
  let go: the switcher filled with "ooooo…". It waits for the portal's Deactivated (`portal::held`, 3 s at most).
- **Giving it back.** X11 can't name a Wayland window, and when the island just refuses the keyboard nobody has it: the next words
  typed are lost. When a window that has the keyboard closes, mutter hands it to the last used one, so an empty window takes it
  for a moment and closes (`give_keys_back`). Tried first: unmapping the island (it came back without "above" and "not in the
  dock", and a click on Blurt's dock icon raised it instead of the main window), and `XSetInputFocus(None)` (mutter keeps the
  focus empty).

**No island at rest (founder, 2026-11-05).** On the Mac the island fills the notch, space the screen doesn't use
anyway. Ubuntu has no notch: the top-centre spot is GNOME's clock and the top bar, so a resting island covers them.
On Linux (and, to decide separately, Windows) the island shows only while something is happening: listening,
recording, a voice note, cards just captured. Then it goes away. What it shows at rest (project, jobs, sessions that
need you, the review count) lives in the tray menu and the main window.

**Windows too, and a switch (2026-11-11).** A Windows user kept clicking the cards' count ("□ 2") and the top edge's
6 px hot strip while reaching for a maximized browser's tabs. Windows and Linux now share one setting, General →
"Show the island at the top when idle" (`app.island_idle`, the Mac's key; island.rs `shows_at_rest`), off by default
there (the Mac keeps it on: its top is the menu bar). Off: the cards' count and Peep thinking over an organize stay
out of the ears; the top strip takes no clicks and the pointer at the top edge brings nothing out (overlay.rs
`set_peek`, island.ts `quietAtRest`). Live things still show: recording, dictation, a voice note, a card flying in,
a done moment, a toast. Hanging cards: the tray's Show cards, the cards key and the main window's notice. On: as
before.

**Decision.** `GDK_BACKEND=x11` for the whole app on GNOME Wayland, set before GTK starts (lib.rs, next to the
DMA-BUF workaround). The island appears only for activity now, but that pill and the cards still need a fixed
position and keep-above, which only XWayland gives. Portals, AT-SPI and PipeWire don't care which backend the window uses. Risk to check: XWayland
windows are blurry at fractional scaling (125 %/150 %) unless mutter's `xwayland-native-scaling` is on.

**Drag and drop (2026-11-15, docs/design/drag-drop.md §5).** The island page is shared, so Ctrl-click / Shift-click
selection, the pick numbers (1, 2, 3), the one copy 0.6 s after the last pick and the minute the selection outlives
the cards going up work here as on Windows. A card still can't be dragged out of the island on Linux (XWayland, no
global pointer; no drag-out at all), and the island takes no drops from other apps (Windows has a drop catcher over the
notch, `island_drop_win.rs`; on Linux the island page is built for it — the drawer's Hang row, file and text cards — but
nothing catches the drag: XWayland gives no global pointer to tell a drag is coming, XDND to an input region is next). The main
window (WebKitGTK, same React code as Windows) now takes any files, not just pictures: pictures become frames, other
files are referenced by path (copied when they sit in /tmp or /var/tmp), text after the details; on an item's row
they are added to it (with Undo), on the "Drop for a new item" band, the list or a sidebar project they open New
Item. A page gets no file paths, so Linux reads them from the drop's `text/uri-list` (`file://` URIs, matched to the
files by name) and asks Rust which are folders (`drop_paths`); a picture without a path is read as bytes, any other
file without one is left out and the toast says so. Folders dropped on the sidebar now go the same way, so they may
open as projects on Linux too (before, only Windows could). None of this has run on Ubuntu yet: whether WebKitGTK
exposes `text/uri-list` for a drop from Files is the first thing to check.

**Drag and drop, second round (2026-11-15 night).** What was missing on Linux, what is built now, and what isn't possible:

- *Drags into the island.* Windows has a catcher window that appears when another app's drag nears the notch; it
  needs the global pointer and button state, which an XWayland client doesn't get (the pointer reaches an X client only
  over its own windows; Wayland gives no app a global pointer at all, and no portal announces "a drag is under way").
  What is possible: the island's own window is an XDND target wherever its input region is — mutter honours the X
  input shape for an XWayland window, and bridges Wayland sources (Files, GNOME apps, Firefox, Chrome on Wayland) to
  XDND targets. So the island page takes the drop itself (island.ts "Linux"; Tauri's drop handler is off for the
  island, so WebKitGTK delivers HTML5 drag events): over the notch, the hot strip at the top and hanging cards that are
  down, it plays the catcher's part (enter → drawer after 250 ms → row lit → drop), widens its input region to the
  island + drawer + 24 px while the drag is on, reads paths from `text/uri-list`, pictures without a path as bytes, text
  otherwise, and Rust hangs or files them (`ext.drop` → `drop_in::hang`). Limits: with "show the island at rest" off
  there is no hot strip, so there is nothing to drop on until something shows; no system thumbnails (a file card's face
  is the plain sheet, the page writes the name on its band); gif / webp / heic stay file cards (no decoder here).
- *Cards dragged out of the island.* Built: when the page hands a card over (`card.dragout`, the same point as on
  Windows), Rust clears the island's input region at once (else the island, under the pointer everywhere during an
  inside drag, is the target the drag finds) and starts a GTK drag from the island's window with the button still
  held (`blurt_capture::linux_dnd`, `gtk_drag_begin_with_coordinates`, no event: the press's implicit X grab is ours,
  so GTK's grab is granted). It offers `text/uri-list` (the files) and text (`'path' note`, one line); the target
  picks. GTK doesn't say which app the target is, so there are no per-app payloads as on the Mac and Windows: after a
  drop in another app the notes go on the clipboard (`record.drag_copy_note`), the cards are taken (one Undo); dropped
  on Blurt's main window (its GDK toplevel), that window files them (`cards_dragging`). Not possible: a "copy drag"
  with Alt (GTK DnD gives the source no modifier state at the drop).
- *Main window, Ctrl+V:* arboard over XWayland's clipboard (`file_list` = text/uri-list, image, text, HTML). arboard
  can't ask whether RTF is there, so "text + HTML + a picture" together counts as a document's copy (its text).
- *Passive note after a single drop:* the same code as Windows (a note window with accept-focus off until the
  pointer comes onto it).

Checked here: `linux_dnd.rs` and the arboard calls compile for `x86_64-unknown-linux-gnu` in a scratch crate (fake
pkg-config, `--ignore-rust-version`); the desktop crate itself still can't be checked for Linux on this Mac —
libspa-sys (PipeWire, through blurt-remote) runs bindgen on PipeWire's headers. The island's Linux drop ran in the
browser mock (`island.html?platform=gnome`) twice in a row with synthetic DragEvents. To check on Ubuntu 26.04: drag a
PDF and a picture from Files onto the notch / hot strip (drawer opens, Hang / a project row work, a second drag right
after works); Firefox / Chrome image drag (bytes, no path); a card dragged into Files (copied), into Ptyxis / GNOME
Terminal (paths typed), into Chrome's upload box, into Blurt's main window (filed, not duplicated); Esc during a card
drag (it comes back); Ctrl+V in the main window with files copied in Files, a screenshot, a LibreOffice copy; the
passive note doesn't take the keyboard.

## Notes without words (2026-12-27, Windows too)

**The fault.** A voice note made before a speech model was there stayed on "Transcribing…" for good. Reproduced on a fresh 26.04 VM
with 1.5.0 on the first try: the recording was kept, its line said `said: null`, the job was "done" with `transcribe: skipped`, the
island said nothing, and the card (only made once hearing is over) had one text for "no words": "Transcribing…". Home said "No
note" for the same card. Nothing heard it again, not even once the model was in.

**Now** (the Mac's CardNote rules; capture.rs `voice_filed`, `hear`, `hear_left`, `wordless`):

- **A card says which it is:** "Transcribing…" only while it is being heard, "Couldn't transcribe", or "No words recognized", on the
  cards, the Cards panel, Home and the Cards page. A snap's spoken note too.
- **The island says why, once:** "Speech model not installed · recording kept · Download", or the reason with Try Again.
- **It is heard again:** by Retry on the card, and by itself at launch and when a speech model arrives.
- **A note on its way into a project stays a card** until it has words, said or typed (`intended_project` in shots.jsonl, the Mac's
  field), then goes into the project. One moved to a project while it is being heard waits the same way. A picture whose note turns
  out to hold nothing goes as a picture.
- **What the user did stands:** words typed in Edit Note stay beside the ones heard later (`snap::merged`), and saving Edit Note never
  empties words that came in meanwhile.
- **Dictation comes first.** The speech server answers one request at a time, so a note over 30 s is heard piece by piece
  (`voice::hear_whole`, cut at pauses as dictation is), and no piece starts while someone is talking.
- **An open Cards panel is redrawn** when a card changes; the chosen tile stays the same card (`CardsPanelRules.follow`).

| On the VM (Ubuntu 26.04, Fun-ASR-Nano CPU, a WAV into a virtual microphone) | |
|---|---|
| The note stuck in 1.5.0, first launch of the new build | "明天下午三点开会。", with no step |
| Three notes without a model (one a snap's), then Download from the island | words in all three once the model was in |
| 3 s of noise | "No words recognized", Try Again |
| A note for a project without a model, then with it | a card, then item SHO-2 in the project |
| A 30 s and a 3 min note (9 and 54 times the same sentence), heard at launch | all 9 and 54; the 30 s one 15 s after launch, model load included |
| The 3 min note moved to a project while it was being heard | still a card, then one item, with its words |
| Words typed on a note that couldn't be heard | the note goes on to its project |

![A voice note without a speech model: 1.5.0 and now](linux-port/1227-10-note.png)

**Which captures are cards.** `batch.json` in a batch used to close all of it. captures.py writes that file when *one* card is
filed into a project, so filing one hid every other card of the batch (nine cards became none on the VM; the files stayed). Now a
batch is closed only when an agent organized it (`projects::is_organized`: an items file, `agent_at` or `processing`); otherwise each capture is
judged by itself (no project, not handed to an agent, not in `local`). The projects' own batches are read too, as on the Mac:
a note waiting for its words lives there.

Every refresh of the cards asks for every batch, and each filed snap leaves one behind, so a batch's lines are kept in memory until
shots.jsonl or batch.json changes (`unfiled`).

**Left as is:** an agent run on one card still closes its whole batch; after a note is stopped, the island's clock runs on until the
words are in (seconds while the model loads); with the pointer on GNOME's desktop (its icons window), the first click in a Cards panel
opened by its shortcut goes to the desktop and closes the panel. 1.5.0 does it too; over an app's window it doesn't happen.

**Dictation into Blurt's own window** was listed as "WebKitWebProcess": the focused field belongs to WebKitGTK's page process.
`insert_linux.rs` `app_of` goes up to the app that started it. Without Remote Desktop access such a take also said ✓ with nothing
typed; it asks for the access now, as for any other app.

## Capabilities (v1.0.23, 2026-11-16)

The five switches of docs/design/capabilities.md hold on Linux as on Windows (`src-tauri/src/capabilities.rs`, the same
config.json keys). Linux-specific: a capability turned off gives its keys back to GNOME at once, and turned on again GNOME asks about
them (§The shortcuts). The tray now also shows Copy text / Translate text from screen and the dictation rows on Linux (they were gated
on Windows only). Home's Screen Text row says when GNOME hasn't allowed screenshots yet, with Allow…. Not run on the
26.04 VM yet: the switches, the tray and the Phone page were checked in the browser with the mock only.

## Onboarding on Linux

Five system dialogs, each asked where it makes sense, with one line of ours before it:
1. Add Keyboard Shortcuts (first run, over Blurt’s window as soon as it is up): the dictation key and the
   record / snap / voice keys; then the same dialog for Esc alone.
2. Remote Desktop (first run): "turn on Allow Remote Interaction — Blurt only uses it to press paste". Checked.
3. Screenshot (first run, Blurt's window in front).
4. Share Screen (first recording).
Plus the optional right-Alt step (input group, log out/in).

## Built (2026-11-05, branch feat/linux-port)

What changed from the plan once it ran:

- **Clipboard: XWayland's, not the portal's.** The app runs under XWayland anyway, and an X client sets the clipboard
  without focus (measured above). The portal's `RequestClipboard` failed with "Invalid state" in the app; dropping it
  leaves the RemoteDesktop session for the keys only, and GNOME's dialog loses its clipboard switch.
- **The Remote Desktop dialog has to be parented — to the island.** Started from a take, GNOME opened it *behind*
  the app in front (no focus, no parent) and the take waited on it unseen. Blurt can't bring its own window forward
  either: right after the user typed elsewhere, GNOME's focus-stealing prevention only shows "Blurt is ready". Given
  the island (an always-on-top X11 window) as its parent (`x11:<xid>`), the dialog comes up in front. So a take never
  waits on it: until access is given the text is copied ("Copied · paste with Ctrl+V. Let Blurt type it for you:
  [Allow typing]"), and the first such take of a run asks at once, over the island; the dialog shows only "Allow
  Remote Interaction". The Share Screen dialog is parented to the island the same way.
  *Since 2026-12-27:* the switch is off by default, so clicking Share alone gave nothing and the reason shown was "no text field". The
  island now says what to turn on while the dialog is up. When access is given the waiting text is typed at once, so the
  first dictation isn't left on the clipboard. The token is kept only when the keyboard was allowed (one without it was
  reused silently and never asked again).
- **Nothing says that the pointer left the island.** XWayland reports it coming and moving, and nothing when it goes on to a
  Wayland window: no leave event, and the last position stays (checked with xev). The page took it for still there and an
  empty pill stayed. `overlay.rs Pointer` asks mutter's IdleMonitor: when the user did something after the last movement seen here, the
  pointer has gone (within about 0.9 s). The text card uses the same: it never left, and kept Esc from the app in front.
- **The working directory is `~/.blurt`.** uv reads the directory it runs in (a project's `.venv`, a pyproject);
  started from a terminal inside some project, or a folder it can't read, every script failed.
- **The portals find the app by a desktop file named after its id.** The .deb ships a hidden
  `dev.blurt.desktop.desktop` next to `Blurt.desktop` (and `dev.blurt.desktop.cancel.desktop` for Esc, §The shortcuts).
- **The island takes clicks through an X input shape.** Under XWayland an X client learns the pointer's position
  only while it is over one of its windows, so the polling click-through (Windows) never saw the pointer coming. The
  island's drawn rects become its input shape instead (`overlay.rs input_shape`); tao's own click-through must not be
  called on Linux (it replaces the shape, and on a window not yet shown it panics — `chrome.rs` hit that).
- **WebKitGTK drops a click whose element was redrawn** between press and release (WebView2 sends it to the common
  ancestor). The island treats a press and release on the same action as the click.
- **The portal repeats Activated every 30 ms while a key is held**, and on a separate stream from Deactivated: a
  repeat can arrive after the release. Repeats are dropped, and an Activated not newer than the last release is
  stale. (Before, holding Shift+Alt+R would have started and stopped a recording many times.)
- **Recording:** one gst-launch per take; record.py relays its raw frames to each segment's ffmpeg (stdin) and keeps
  the latest for snaps — a PipeWire remote serves one client, so a resume can't open a second gst on it.
- **`libportaudio2` isn't on a stock 26.04 desktop** (record.py's mic): the .deb depends on it, with ffmpeg, python3
  (uv's wheel is unpacked with `python3 -m zipfile`; GNU tar can't read zip), gstreamer1.0-tools / -pipewire and
  pipewire-bin (pw-play for the sounds).
- **The Linux build of `main` didn't compile:** tauri-plugin-deep-link 2.6.2 against rust-ini 0.21.3 (Linux-only
  code). 2.6.3 fixes it.

Tested on the VM (GNOME 50.1 Wayland, a virtual mic playing a recorded take, uinput keyboard/tablet as the user):

| Case | Result |
|---|---|
| Dictation key (Menu, portal) held, speech, released → gedit | typed "这个feature下周上线。" (Fun-ASR-Nano, local) |
| Same into Ptyxis | `echo 这个feature下周上线。` typed with Ctrl+Shift+V and ran |
| First take before access | copied, Ctrl+V pasted it; "Allow typing" → dialog over Blurt → next take types |
| Voice note (Shift+Alt+V, again to stop) | card filed, said "这个feature下周上线。" |
| Recording (Shift+Alt+R, drag 1200×800, Shift+Alt+S) | 11.3 s video at the area, 11.1 s audio, A/V offset −0.16 s, transcript right |
| Rust tests | 244 pass (`cargo test --lib`; `tests/session.rs` doesn't compile on main either) |
| .deb on a fresh 26.04 desktop VM | `apt install ./Blurt_1.0.12_amd64.deb` 22 s (pulled ffmpeg, libportaudio2; the rest is on the desktop); Welcome; uv + Python fetched on first run; SenseVoice for the first minutes; first take copied + dialog over the island; allowed; next take typed into gedit |

**Which Linux (2026-11-09): Ubuntu 24.04 or later, Debian 13 or later** (Fedora 40 or later for the rpm). The packages are
built on ubuntu-24.04 (desktop.yml), because Blurt Remote's PipeWire crates don't build against 22.04's PipeWire 0.3.48. So
they need glibc 2.39: the deb depends on `libc6 (>= 2.39)` and the rpm on `libc.so.6(GLIBC_2.39)(64bit)`. The AppImage needs
the same, unchecked. Details in [remote-linux.md](remote-linux.md) §Which Linux.

Packages: `Blurt_1.0.12_amd64.deb` 8.1 MB, `Blurt_1.0.12_amd64.AppImage` 94 MB (built on the VM with the Tauri CLI;
the AppImage wasn't run — it has no system desktop file, so the portal dialogs won't name Blurt).

Code: `dictation/keys_linux.rs` (evdev + portal), `dictation/insert_linux.rs` (RemoteDesktop keys, X11 clipboard,
AT-SPI), `dictation/secret_linux.rs` (Secret Service), `capture/portal_linux.rs` (ScreenCast), record.py
`PipeWireFeed`; engine / voice / snap_voice / mic behind `cfg(dict)` (Windows or Linux, build.rs).

## Not done or not measured yet

- **Snaps through the Screenshot portal (2026-11-11, run on a 26.04.1 GNOME 50.1 VM):**
  - **The picture is taken before the picker opens.** Every area picker on Linux first takes a picture of the whole
    desktop through the portal. That is `snap::monitor_still` → `grab_linux::picker_still`, the hook Windows and the
    Mac already use for the loupe. It has to come first because GNOME can't leave Blurt's overlays out of a
    screenshot, so a picture taken after the pick would contain the frozen picker or the snap's stage.
  - **The area is cut from that picture.** A snap's area (`grab_linux::cut`) goes to `tk_recorder.py shot --image`,
    which numbers it and writes its line. Copy Text's area (`grab_linux::grab`) comes from the same picture, so it
    needs no second portal call.
  - **When GNOME refuses,** a snap falls back to x11grab, and Copy Text says "needs screenshot access" without asking
    a second time.
  - **The picker and the stage now cover GNOME's work area** (`overlay::cover`). GNOME keeps undecorated X11 windows
    below the top bar and right of the dock, so the stage, asked for at (0, 0), landed at (67, 32). Its frozen
    picture was drawn that far from where it was taken.
  - **On the VM:**
    - The first Shift+Alt+A brought up "Allow Blurt to Take Screenshots?".
    - A snap of gedit, a native Wayland window, has gedit's pixels. With x11grab it came out black.
    - The stage shows the picture exactly where it was taken, at 100% and at 125% (fractional scaling with
      `xwayland-native-scaling`).
    - At 125% the saved picture is the dragged area in physical pixels (552×83). The region stored is in X pixels,
      1.6× those.
    - The picture before the picker took 0.8–1.1 s in the debug build: portal plus PNG decoding.
  - **Left as is:**
    - If GNOME's question goes unanswered for 2 minutes, Blurt stops waiting and opens the picker without a picture.
      GNOME's dialog stays up until answered.
    - In the debug build the stage's page took about 2 s to draw over the frozen picker.
- **Copy Text from Screen (2026-11-11, built and run on a 26.04.1 GNOME 50.1 VM):** `screen_text/grab_linux.rs` takes
  the whole desktop through the Screenshot portal (non-interactive, parented to the island), removes the portal's PNG
  (none left in ~/Pictures/Screenshots), and cuts the picked area out (scaled by the picture's size over the monitors'
  box: `grab::crop`, unit-tested with a 2x picture and a monitor left of 0); RapidOCR (`screen_ocr.py`) reads it, with
  no fall-back reader (the first use installs it: ~40 s); the rest of the flow (rules, paste, translation card) is
  shared with Windows. On the VM the first ⌥C brought GNOME's "Allow Blurt to Take Screenshots?" up over the picked
  area; after Allow the three gedit lines came back and were on the clipboard (not typed: Remote Desktop access wasn't
  given yet); a later ⌥C took ~3 s from letting go to the text, the reader cold. If GNOME refuses to ask (the design
  VM did while Blurt wasn't focused), the island says "Copy Text needs screenshot access · Allow…", which opens
  Settings → Copy Text from Screen → Screenshot access (`screen_text_allow`, the main window as the parent). Seen on
  the run: the reader (PP-OCRv4, 2×) on gedit's monospace dropped the final 。, read CSV as csv and "Claude Code" as
  "Claude e Code" — the reader's, as on Windows, not the grab's. Fixed the same day: the reader is PP-OCRv6 tiny at 1×
  (windows-models.md §Copy Text's reader), which reads those lines right but for "claude". Checked again on 11-11 with the new reader:
  - **100%:** gedit's three lines came back right except "claude".
  - **125% fractional scaling:** the area was cut right and all three lines were exact.
  - **Translation card:** tested against a stand-in OpenAI-compatible service on the VM, since no real key goes on a
    test machine. "Translation copied" showed, the card appeared under the island, and Esc with the pointer on the
    card closed it.
- **One name for the dictation key everywhere (2026-12-26, for 1.5.0).** Without the `input` group the key is GNOME's
  shortcut (Menu, Ctrl+Alt+Space, whatever the user picked in GNOME's question), but the first run, the island's right end,
  Home, the Dictation page and the notices took it from Blurt's settings: "Press Right Alt to dictate", and right Alt then did
  nothing. Now all of them go by where the key comes from: `app_status` and `onboarding_get` say the source and the label GNOME
  bound (`hotkeys::dictate_label`), the pages ask through `dictkey.ts boundKeyName`, the engine through `key_name`.
  - GNOME binds after the launch, or never. Until it has, no line names a key: the first run says "Dictation / Types what you
    say at the cursor.", the drawn key has only its name on it, Home leaves the key out of its row, the island has none at its
    end, and a notice that is about the key alone isn't shown. The pages read it again on `hotkeys://changed`.
  - The drawn key prints a combination whole ("Ctrl+Alt+Space", made smaller to fit). In the first run it follows GNOME's own
    press and release; right Alt in Blurt's window neither moves it nor starts a take (`dictation_key_forward`).
  - No shortcuts portal at all (hotkeys mode `manual`): no letters on the drawn keys, no "hold Alt+Shift and press a letter",
    no "This shortcut works in any app". Home shows those names dimmed. A click on a key still runs or explains it.
  - The same while GNOME's "Add Keyboard Shortcuts" isn't answered (`portal-pending`). That question used to open behind the
    first run's window. 1.5.0 held the window back until the answer; run on the VM (2026-12-27), the question then lay behind
    whatever else was open, with only a "… is ready" notification. Now the window opens first and is named as the question's parent, so
    GNOME puts it on top of it (§The shortcuts).
  - "Blurt stays in the tray when you close this window" is Windows' line alone: GNOME without the AppIndicator extension has
    no tray.
  Seen wrong on Ubuntu 26.04 (GNOME, portal, no `input` group, 2026-12-26: the first run and the island said Right Alt, GNOME
  had Menu). The fix is checked in the browser with the mock (`?platform=gnome&gnomekey=Ctrl%2BAlt%2BSpace`, `&gnomekey=`,
  `&hotkeys=manual`, `&hotkeys=pending`), not yet there.
- **Settings on the VM:** the Dictation pane shows GNOME's key ("Menu", the portal's label read again when Settings
  opens or the shortcuts change — app_status was read once at launch, before the user answered GNOME's dialog), and
  the portal's "Press <Shift><Alt>c" reads "Shift+Alt+C" everywhere (`hotkeys::pretty_trigger`). GNOME's own list of
  Blurt's shortcuts named Copy Text, Translate, Reformat and Cards "Pen" (`describe`'s fall-back): named now.
- **Settings (2026-11-11):** the Dictation pane and the Models page's dictation / polish / translate rows now show on
  Linux — they went by `platform === 'win'`; now by `app_status.features` (`dictation`: `cfg(dict)`, `screen_text`:
  Windows). With the portal key (`dictation_keys: "portal"`) the key row shows GNOME's shortcut (`dictation_key`, the
  label the portal bound) and where to change it, and the Esc / Shift / Ctrl rows are hidden (the portal gives no other
  keys). Key storage reads "the system keyring" (strings' `.linux` variants). Checked in the browser mock only; the
  Linux-only branch of `app_status` (`evdev_available`) was not compiled here.
- Evdev mode end to end in the app (measured standalone; the app was tested in portal mode), the right-Alt opt-in step
  in Settings, Esc during a take in portal mode.
- Onboarding: the Remote Desktop / Screenshot steps in the Welcome (today: "Allow typing" on the first take).
- In portal mode two lines still name keys the portal doesn't give: Esc in "Still listening … Esc to cancel" and in the
  help beside Start and stop.
- The island's toast button by mouse under XWayland: hovering the toast can open the island before the click lands
  (seen with the test rig's pointer; "Allow typing" is also asked by itself, so dictation doesn't depend on it).
- No resting island (founder, above): not changed yet.
- VS Code / Chromium with accessibility on, fractional scaling under XWayland, a real microphone, AltGr layouts, KDE.
