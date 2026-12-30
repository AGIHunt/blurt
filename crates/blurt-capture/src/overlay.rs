//! Overlay windows (Tauri 2) drawn by `web/apps/overlays`: the region picker, the island (the top-centre pill of
//! v0.7 contract K7 with the claw-held cards under it) and the note bubble.
//!
//! Every overlay is transparent, undecorated, always on top, on all workspaces, out of the taskbar and
//! content-protected — Windows: `WDA_EXCLUDEFROMCAPTURE` (tao), so gdigrab / the recording never sees it; Linux X11
//! has no equivalent, so the host moves the island out of the recorded area ([`Island::place`]). The island never
//! takes focus (Windows `WS_EX_NOACTIVATE`, GTK `accept-focus = false`) except while its project switcher wants the
//! keyboard ([`Island::set_keyboard`]); the picker and the note bubble do.
//!
//! # What the host app provides
//! * the overlay pages at `<frontendDist>/overlays/*.html` (build `web/apps/overlays`; [`OverlayConfig::base`]);
//! * a capability that lets windows `blurt-overlay-*` use `core:default` (events), and the asset protocol
//!   (`app.security.assetProtocol.enable` with the stores in its scope) for card thumbnails;
//! * on macOS only (smoke tests): `macOSPrivateApi` for transparency.
//!
//! Call these from async commands or other threads, never the main thread: [`pick_region`] blocks until the user
//! chooses, and creating windows from a synchronous command deadlocks on Windows.
//!
//! # Events (the overlay host protocol; `web/apps/overlays/src/host.ts` has the same names)
//! | event | direction | payload |
//! |---|---|---|
//! | `blurt://island` | Rust → island | an island op (`state`, `cards`, `card`, `pull`, `toast`, `switcher`, `peek`, `level`) |
//! | `blurt://action` | overlay → Rust | `{label, action, …}` (island: record / snap / voice / pause / … / `card.assign` …) |
//! | `blurt://picked` | picker → Rust | `{label, rect: {x,y,w,h} \| null}` in the window's CSS px |
//! | `blurt://hit-rects` | island → Rust | `{label, rects: [{x,y,w,h}]}` where it takes the mouse |
//! | `blurt://note-done` | note → Rust | `{label, n, text \| null}`; a fresh snap's note: its whole outcome (note.ts `SnapDone`) |
//! | `blurt://note` | Rust → a snap's note | a note op (`shot`, `voice`, `level`, `speech`, `live`, `ended`, `words`, `commit`, `failed`) |
//! | `blurt://ready` | overlay → Rust | `{label, kind}` once it listens |
//!
//! Initial parameters (`lang`, `platform`, `n`, `src`, `text`, `last`) reach a page through an initialization script
//! (`window.__BLURT_OVERLAY_PARAMS__`), the same keys as the browser preview's query string.

use crate::region::{CssRect, Region};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::BTreeMap;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use tauri::{
    AppHandle, Emitter, EventId, Listener, Manager, Monitor, PhysicalPosition, PhysicalSize, Runtime, WebviewUrl,
    WebviewWindow, WebviewWindowBuilder, WindowEvent,
};

pub mod ev {
    pub const ISLAND: &str = "blurt://island";
    pub const ACTION: &str = "blurt://action";
    pub const PICKED: &str = "blurt://picked";
    pub const HIT_RECTS: &str = "blurt://hit-rects";
    pub const NOTE_DONE: &str = "blurt://note-done";
    pub const READY: &str = "blurt://ready";
    pub const NOTE: &str = "blurt://note";
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Picker,
    Island,
    Note,
    /// ⌥T's translation under the island (the Mac's ScreenTextCard): never takes the keys
    TextCard,
}

impl Kind {
    pub fn page(self) -> &'static str {
        match self {
            Kind::Picker => "picker.html",
            Kind::Island => "island.html",
            Kind::Note => "note.html",
            Kind::TextCard => "textcard.html",
        }
    }

    /// Window label (`blurt-overlay-*`: what the app's capability lists).
    pub fn label(self) -> &'static str {
        match self {
            Kind::Picker => "blurt-overlay-picker",
            Kind::Island => "blurt-overlay-island",
            Kind::Note => "blurt-overlay-note",
            Kind::TextCard => "blurt-overlay-textcard",
        }
    }

    fn takes_keys(self) -> bool {
        matches!(self, Kind::Picker | Kind::Note)
    }
}

#[derive(Debug, Clone)]
pub struct OverlayConfig {
    /// Path of the overlay pages inside the app's frontendDist (default `overlays/`).
    pub base: String,
    /// `en` / `zh-Hans`; default: the page follows the system language.
    pub lang: Option<String>,
    /// `win` / `gnome` token set; default: from the user agent.
    pub platform: Option<String>,
    /// Let screenshots see the overlays (tests only: content protection hides them from every capture on Windows
    /// and macOS). Default: `BLURT_OVERLAY_CAPTURABLE=1` in the environment.
    pub capturable: bool,
}

impl Default for OverlayConfig {
    fn default() -> Self {
        Self {
            base: "overlays/".into(),
            lang: None,
            platform: None,
            capturable: std::env::var("BLURT_OVERLAY_CAPTURABLE").as_deref() == Ok("1"),
        }
    }
}

/// A capture held by the claw under the island (K7: a snap with its note, or a voice note, not yet in a project).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Card {
    /// `n` in the batch's shots.jsonl
    pub n: u32,
    /// Loadable URL of the thumbnail (see [`file_src`]); empty for a voice note.
    pub src: String,
    #[serde(default)]
    pub text: Option<String>,
    /// Session-relative file (`shots/003.png`).
    #[serde(default)]
    pub file: Option<String>,
    /// `shot` | `voice`
    #[serde(default = "shot")]
    pub kind: String,
    /// The batch (session dir) it belongs to.
    #[serde(default)]
    pub session: Option<String>,
    /// A file card (something dropped on the island that isn't a picture, drag-drop.md §3): the file it refers to
    /// (absolute path; shots.jsonl `"ref"`). Its `file` is only its face — a thumbnail or icon with its name.
    #[serde(default, rename = "ref", skip_serializing_if = "Option::is_none")]
    pub reference: Option<String>,
    /// A text card (text or a link dropped on the island): a voice card's face with no recording behind it.
    #[serde(default, rename = "textCard", skip_serializing_if = "std::ops::Not::not")]
    pub text_card: bool,
    /// A file card whose file isn't where it was (moved, deleted, a drive unplugged): the card says "Original file not
    /// found" and hands nothing over. Deleting the card never touches the file either way.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub missing: bool,
    /// A spoken note without words: `waiting` (being heard now), `failed` (couldn't be), `none` (heard: no words in it). Absent:
    /// it has its words, or nothing was said.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub words: Option<String>,
}

fn shot() -> String {
    "shot".into()
}

impl Card {
    pub fn from_shot(session: &Path, n: u32, file: &str, text: Option<String>) -> Self {
        Card {
            n,
            src: file_src(&session.join(file)),
            text,
            file: Some(file.to_string()),
            kind: shot(),
            session: Some(session.to_string_lossy().into_owned()),
            reference: None,
            text_card: false,
            missing: false,
            words: None,
        }
    }

    pub fn voice(session: &Path, n: u32, text: Option<String>) -> Self {
        Card {
            n,
            src: String::new(),
            text,
            file: None,
            kind: "voice".into(),
            session: Some(session.to_string_lossy().into_owned()),
            reference: None,
            text_card: false,
            missing: false,
            words: None,
        }
    }
}

/// Tauri's asset-protocol URL for a local file (what `convertFileSrc` returns in JS).
pub fn file_src(path: &Path) -> String {
    let enc: String = path
        .to_string_lossy()
        .bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'!' | b'~' | b'*' | b'\'' | b'(' | b')' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect();
    if cfg!(windows) {
        format!("http://asset.localhost/{enc}")
    } else {
        format!("asset://localhost/{enc}")
    }
}

fn monitor_region(m: &Monitor) -> Region {
    Region::new(m.position().x, m.position().y, m.size().width, m.size().height)
}

/// The monitor under the pointer (else the primary one).
pub fn monitor_at_cursor<R: Runtime>(app: &AppHandle<R>) -> Option<Monitor> {
    let monitors = app.available_monitors().ok()?;
    if let Ok(p) = app.cursor_position() {
        if let Some(m) = monitors.iter().find(|m| monitor_region(m).contains(p.x as i32, p.y as i32)) {
            return Some(m.clone());
        }
    }
    app.primary_monitor().ok().flatten().or_else(|| monitors.into_iter().next())
}

fn monitor_containing<R: Runtime>(app: &AppHandle<R>, r: &Region) -> Option<Monitor> {
    let (cx, cy) = (r.x + r.w as i32 / 2, r.y + r.h as i32 / 2);
    app.available_monitors()
        .ok()?
        .into_iter()
        .find(|m| monitor_region(m).contains(cx, cy))
        .or_else(|| monitor_at_cursor(app))
}

/// Opens (or replaces) one overlay window covering `at` (physical px), hidden until placed, then shown.
pub fn open<R: Runtime>(
    app: &AppHandle<R>,
    kind: Kind,
    cfg: &OverlayConfig,
    at: Region,
    params: BTreeMap<&str, String>,
) -> tauri::Result<WebviewWindow<R>> {
    open_label(app, kind, kind.label(), cfg, at, params)
}

/// `open` with a caller-chosen label (a second picker window for another monitor needs one of its own).
fn open_label<R: Runtime>(
    app: &AppHandle<R>,
    kind: Kind,
    label: &str,
    cfg: &OverlayConfig,
    at: Region,
    params: BTreeMap<&str, String>,
) -> tauri::Result<WebviewWindow<R>> {
    if let Some(old) = app.get_webview_window(label) {
        let _ = old.destroy();
    }
    let scale = monitor_containing(app, &at).map(|m| m.scale_factor()).unwrap_or(1.0);
    let mut p: BTreeMap<&str, String> = params;
    if let Some(l) = &cfg.lang {
        p.entry("lang").or_insert_with(|| l.clone());
    }
    if let Some(pl) = &cfg.platform {
        p.entry("platform").or_insert_with(|| pl.clone());
    }
    // a note offered after a drop (`passive=1`): shown beside its card without taking the keyboard — the app the user
    // dragged from keeps it; the page asks for the keys once the pointer comes onto the bubble (`take_keys`)
    let keys = kind.takes_keys() && p.get("passive").map(String::as_str) != Some("1");
    let init = format!("window.__BLURT_OVERLAY_PARAMS__ = {};", serde_json::to_string(&p).unwrap_or_default());
    let url = WebviewUrl::App(format!("{}{}", cfg.base, kind.page()).into());
    let w = WebviewWindowBuilder::new(app, label, url)
        .title("Blurt")
        .initialization_script(init)
        .transparent(true)
        .background_color(tauri::webview::Color(0, 0, 0, 0))
        .decorations(false)
        .shadow(false)
        .resizable(false)
        .skip_taskbar(true)
        .always_on_top(true)
        .visible_on_all_workspaces(true)
        // left out of captures — except before Windows 10 2004, where that makes it black in them (winver.rs)
        .content_protected(!cfg.capturable && !crate::winver::protection_blackens())
        .focusable(keys)
        .focused(keys)
        .position(at.x as f64 / scale, at.y as f64 / scale)
        .inner_size(at.w as f64 / scale, at.h as f64 / scale)
        .visible(false);
    // the island (as big as the work area) is never another app's drop target: Tauri's own drop handler would take
    // a file let go over a hanging card and do nothing with it. Drops from other apps come in through a small window
    // of their own over the island (the desktop app's island drop catcher, drag-drop.md §3); the app also switches
    // WebView2's external drops off for this window.
    let w = if kind == Kind::Island { w.disable_drag_drop_handler() } else { w };
    let w = w.build()?;
    w.set_position(PhysicalPosition::new(at.x, at.y))?;
    w.set_size(PhysicalSize::new(at.w, at.h))?;
    if keys {
        w.show()?;
        take_keys(&w);
    } else {
        show_quietly(&w)?;
    }
    Ok(w)
}

/// Shows a window that isn't to have the keyboard. tao shows with SW_SHOW, which activates even a WS_EX_NOACTIVATE
/// window while Blurt itself is in front: the island, opened at launch, took the keys from the main window (its first
/// run heard no dictation key, and Alt+Shift+A took a real snap). There is no way to ask tao for SW_SHOWNOACTIVATE (it
/// clears WS_VISIBLE before its own show, so showing the window first doesn't help): the window that was in front gets
/// the keys back at once.
#[cfg(windows)]
pub fn show_quietly<R: Runtime>(w: &WebviewWindow<R>) -> tauri::Result<()> {
    #[link(name = "user32")]
    extern "system" {
        fn GetForegroundWindow() -> *mut std::ffi::c_void;
        fn SetForegroundWindow(hwnd: *mut std::ffi::c_void) -> i32;
    }
    let me = w.clone();
    w.run_on_main_thread(move || {
        let Ok(hwnd) = me.hwnd() else { return };
        // SAFETY: both take or return a plain window handle; one that is gone by then is refused
        let before = unsafe { GetForegroundWindow() };
        let _ = me.show();
        if !before.is_null() && before != hwnd.0 && unsafe { GetForegroundWindow() } == hwnd.0 {
            unsafe { SetForegroundWindow(before) };
        }
    })
}

#[cfg(not(windows))]
pub fn show_quietly<R: Runtime>(w: &WebviewWindow<R>) -> tauri::Result<()> {
    w.show()
}

/// Windows: a plain SetForegroundWindow (tao's set_focus) is refused under the foreground lock when another app is in
/// front and the hotkey's grant has lapsed — the keys then go to the app behind. The host app registers how to force
/// it (AttachThreadInput, checked and retried); it gets the window's HWND and runs on its own thread.
static FOCUS_HOOK: std::sync::OnceLock<fn(isize)> = std::sync::OnceLock::new();

pub fn set_focus_hook(f: fn(isize)) {
    let _ = FOCUS_HOOK.set(f);
}

/// The keyboard goes back to the app that had it. X11 can't name a Wayland window, but when a window with the keys closes, GNOME
/// gives them to the last used one that takes them: an empty window has them for a moment. Only when the island has them: the
/// user may have clicked another app already. (Not by unmapping the island: that drops "above", "on every workspace" and "not
/// in the dock", and it blinks.)
#[cfg(target_os = "linux")]
fn give_keys_back<R: Runtime>(w: &WebviewWindow<R>) {
    let w2 = w.clone();
    let _ = w.run_on_main_thread(move || {
        use gtk::{glib, prelude::*};
        let Ok(gw) = w2.gtk_window() else { return };
        let Some(x) = gw.window().filter(|_| gw.is_active()).and_then(|g| g.downcast::<gdkx11::X11Window>().ok()) else { return };
        gw.set_accept_focus(false); // it isn't the last used one that takes them
        let t = gtk::Window::new(gtk::WindowType::Toplevel);
        t.set_title("Blurt");
        t.set_decorated(false);
        t.set_skip_taskbar_hint(true);
        t.set_skip_pager_hint(true);
        t.set_default_size(1, 1);
        t.set_opacity(0.0);
        t.connect_focus_in_event(|t, _| {
            let t = t.clone();
            glib::idle_add_local_once(move || t.close());
            glib::Propagation::Proceed
        });
        t.show();
        t.present_with_time(gdkx11::functions::x11_get_server_time(&x));
        // (GNOME gave it nothing: gone all the same)
        glib::timeout_add_local_once(Duration::from_millis(600), move || t.close());
    });
}

/// The window takes the keyboard: focus, then (Windows) the host's forcing until it really is in front. A window opened
/// without the keys (a passive note) becomes focusable first.
pub fn take_keys<R: Runtime>(w: &WebviewWindow<R>) {
    let _ = w.set_focusable(true);
    #[cfg(not(target_os = "linux"))]
    let _ = w.set_focus();
    // GNOME gives the keyboard only to a window that asks later than the user's last key or click. Tauri's own set_focus
    // names no time and is refused ("Blurt is ready"): the panel then named keys that went to the app behind it
    #[cfg(target_os = "linux")]
    {
        let w2 = w.clone();
        let _ = w.run_on_main_thread(move || {
            use gtk::prelude::*;
            let Ok(gw) = w2.gtk_window() else { return };
            match gw.window().and_then(|g| g.downcast::<gdkx11::X11Window>().ok()) {
                Some(x) => gw.present_with_time(gdkx11::functions::x11_get_server_time(&x)),
                None => gw.present(),
            }
        });
    }
    #[cfg(windows)]
    if let (Some(f), Ok(h)) = (FOCUS_HOOK.get().copied(), w.hwnd()) {
        let h = h.0 as isize;
        thread::spawn(move || f(h));
    }
}

fn label_of(payload: &Value) -> &str {
    payload.get("label").and_then(Value::as_str).unwrap_or("")
}

/// Listens to `event` from the overlay window `label` only.
pub fn listen_from<R: Runtime>(
    app: &AppHandle<R>,
    event: &'static str,
    label: impl Into<String>,
    f: impl Fn(Value) + Send + 'static,
) -> EventId {
    let label = label.into();
    app.listen_any(event, move |e| {
        if let Ok(v) = serde_json::from_str::<Value>(e.payload()) {
            if label_of(&v) == label {
                f(v);
            }
        }
    })
}

// ------------------------------------------------------------------------------------------------ picker

/// What the chosen area is for: the picker words its button after it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Purpose {
    Record,
    Screenshot,
    /// Copy Text from Screen (Alt+C)
    Text,
    /// translate the text on screen (Alt+T)
    Translate,
}

/// What the host app tells the picker (registered once, [`set_picker_hooks`]): the visible windows on the desktop, top
/// first, in physical px (a click picks one — the Mac's window snapping; Windows lists them), and whether a teaching
/// line still shows ("picker": the key legend, the first few pickers — the Mac's HintBudget).
pub struct PickerHooks {
    /// None: no window list here (Linux) — a click takes the whole screen
    pub windows: fn() -> Option<Vec<Region>>,
    pub hint: fn(&str) -> bool,
    /// the monitor (physical px) as it is before the picker opens, as an image file — the loupe magnifies it (the Mac's
    /// LoupeStills), somewhere the host's asset protocol serves; None: no loupe
    pub still: fn(Region) -> Option<std::path::PathBuf>,
    /// Esc reaches the picker even without the keyboard, or it has the keyboard anyway (false: a Wayland desktop where the
    /// user hasn't allowed it — the picker doesn't name it)
    pub esc: fn() -> bool,
}

static HOOKS: std::sync::OnceLock<PickerHooks> = std::sync::OnceLock::new();

pub fn set_picker_hooks(h: PickerHooks) {
    let _ = HOOKS.set(h);
}

/// Lets the user choose the area on the monitor under the pointer (drag; click = the window under the pointer;
/// Esc cancels). Returns physical px of the desktop, even-sized; `None` when cancelled. Blocks: not on the main thread.
pub fn pick_region<R: Runtime>(app: &AppHandle<R>, cfg: &OverlayConfig, last: Option<Region>, purpose: Purpose) -> tauri::Result<Option<Region>> {
    Ok(pick_region_with(app, cfg, last, purpose, false)?.map(|(r, _)| r))
}

/// The CSS rect (px of a window at `origin` with `scale`) of a desktop region.
fn css_of(r: &Region, origin: (i32, i32), scale: f64) -> [f64; 4] {
    let f = |v: f64| (v * 10.0).round() / 10.0;
    [f((r.x - origin.0) as f64 / scale), f((r.y - origin.1) as f64 / scale), f(r.w as f64 / scale), f(r.h as f64 / scale)]
}

/// Linux: the picker's rects travel in the window's physical px (`units=phys`) and the page converts with its own
/// `devicePixelRatio`. On XWayland the scale GDK reports (`Monitor::scale_factor`, a whole number) and WebKit's
/// `devicePixelRatio` (the text scaling is in it) differ, so only the page can convert: a Rust scale shifts and grows
/// the picked area. Elsewhere the two agree and the rects are CSS px at the monitor's scale.
const PICKER_PHYS: bool = cfg!(target_os = "linux");

/// The scale of the rects the picker is sent and answers with, on a screen of `scale`.
fn picker_scale(scale: f64) -> f64 {
    if PICKER_PHYS {
        1.0
    } else {
        scale
    }
}

/// Where a monitor-wide overlay (the picker, a snap's stage) goes. GNOME keeps a normal X11 window inside the work
/// area: one asked for at the monitor's origin lands below the top bar and right of the dock (67, 32 on 26.04), and
/// its page, drawing from the monitor's origin, put the snap's frozen picture and the loupe that far off. So on Linux
/// these overlays cover the work area, and their coordinates start there; elsewhere the whole monitor.
fn cover(monitor: Region, work: Region) -> Region {
    if cfg!(target_os = "linux") && !work.is_empty() {
        work
    } else {
        monitor
    }
}

/// [`pick_region`]; `hold`: a snap — the picker's window stays up, frozen (only the dim), and is handed back, so the
/// screen never flickers before the note's stage covers it ([`snap_note`]); the caller destroys it.
pub fn pick_region_with<R: Runtime>(
    app: &AppHandle<R>,
    cfg: &OverlayConfig,
    last: Option<Region>,
    purpose: Purpose,
    hold: bool,
) -> tauri::Result<Option<(Region, Option<WebviewWindow<R>>)>> {
    // Under Wayland an XWayland client only sees the pointer while it is over an X11 surface: over a native Wayland
    // window `cursor_position()` is stale, so `monitor_at_cursor()` can pick the wrong screen (measured: fixed at
    // (2656,1514) on the left monitor while the pointer moved on the right primary). With more than one monitor open
    // one picker per monitor and let the user drag on whichever screen they are looking at. A single desktop-wide
    // window does not work: XWayland anchors it at the primary's work area, leaving the other screen uncovered.
    let monitors = app.available_monitors().unwrap_or_default();
    let multi = cfg!(target_os = "linux") && monitors.len() > 1;
    let screens = if multi { monitors } else { monitor_at_cursor(app).into_iter().collect() };
    // each window's place (the origin of its page's coordinates, see `cover`), its work area, its scale
    let spots: Vec<(Region, Region, f64)> = screens
        .iter()
        .map(|m| {
            let a = m.work_area();
            let work = Region::new(a.position.x, a.position.y, a.size.width, a.size.height);
            (cover(monitor_region(m), work), work, m.scale_factor())
        })
        .collect();
    let Some(&(first, ..)) = spots.first() else { return Ok(None) };
    let p = match purpose {
        Purpose::Record => "record",
        Purpose::Screenshot => "screenshot",
        Purpose::Text => "text",
        Purpose::Translate => "translate",
    };
    // The still is needed by the later grab (a picture without our picker in it), even when the loupe is skipped.
    let still = HOOKS.get().and_then(|h| (h.still)(first));
    // asked once: it counts the pickers it was shown on
    let legend = !matches!(purpose, Purpose::Text | Purpose::Translate) && HOOKS.get().is_some_and(|h| (h.hint)("picker"));

    let (tx, rx) = mpsc::channel::<Option<(usize, CssRect)>>();
    let mut listeners = Vec::new();
    let mut windows: Vec<WebviewWindow<R>> = Vec::new();
    for (i, (mr, work, scale)) in spots.iter().enumerate() {
        let s = picker_scale(*scale);
        let mut params = BTreeMap::new();
        params.insert("purpose", p.to_string());
        if PICKER_PHYS {
            params.insert("units", "phys".into());
        }
        if let Some(l) = last.and_then(|l| l.intersect(mr)) {
            params.insert("last", css_of(&l, (mr.x, mr.y), s).map(|v| format!("{v:.0}")).join(","));
        }
        params.insert("work", css_of(work, (mr.x, mr.y), s).map(|v| v.to_string()).join(","));
        if let Some(h) = HOOKS.get() {
            if !(h.esc)() {
                params.insert("esc", "0".into());
            }
            if !matches!(purpose, Purpose::Text | Purpose::Translate) {
                if let Some(list) = (h.windows)() {
                    let wins: Vec<[f64; 4]> = list.iter().filter_map(|w| w.intersect(mr)).map(|w| css_of(&w, (mr.x, mr.y), s)).collect();
                    params.insert("wins", serde_json::to_string(&wins).unwrap_or_else(|_| "[]".into()));
                }
                params.insert("legend", if legend { "1" } else { "0" }.into());
            }
            // one loupe bitmap is enough; on a multi-monitor pick skip it (a second full-screen picture)
            if !multi {
                if let Some(path) = &still {
                    params.insert("still", file_src(path));
                }
            }
        }
        let label = if i == 0 { Kind::Picker.label().to_string() } else { format!("{}-{}", Kind::Picker.label(), i) };
        let tx_i = tx.clone();
        listeners.push(listen_from(app, ev::PICKED, label.clone(), move |v| {
            let rect = serde_json::from_value(v["rect"].clone()).ok();
            let _ = tx_i.send(rect.map(|r| (i, r)));
        }));
        match open_label(app, Kind::Picker, &label, cfg, *mr, params) {
            Ok(w) => {
                let tx_w = tx.clone();
                w.on_window_event(move |e| {
                    if matches!(e, WindowEvent::Destroyed) {
                        let _ = tx_w.send(None);
                    }
                });
                windows.push(w);
            }
            Err(e) => {
                for id in listeners {
                    app.unlisten(id);
                }
                for w in windows {
                    let _ = w.destroy();
                }
                return Err(e);
            }
        }
    }
    let picked_msg = rx.recv().ok().flatten();
    for id in listeners {
        app.unlisten(id);
    }
    if let Some((i, rect)) = picked_msg {
        let (mr, _, scale) = spots[i];
        let s = picker_scale(windows[i].scale_factor().unwrap_or(scale));
        let origin = windows[i].inner_position().map(|p| (p.x, p.y)).unwrap_or((mr.x, mr.y));
        let picked = Region::from_css(rect, origin, s)
            .intersect(&mr)
            .map(Region::even)
            .filter(|r| !r.is_empty());
        if std::env::var_os("BLURT_DEBUG_KEYS").is_some() {
            eprintln!("picker: page {:?} → desktop {:?} (origin {:?})", rect, picked, origin);
        }
        if let Some(r) = picked {
            let keep = hold && !cfg.capturable;
            let mut kept = None;
            for (j, w) in windows.into_iter().enumerate() {
                if keep && j == i {
                    kept = Some(w);
                } else {
                    let _ = w.destroy();
                }
            }
            return Ok(Some((r, kept)));
        }
    }
    for w in windows {
        let _ = w.destroy();
    }
    Ok(None)
}

// ------------------------------------------------------------------------------------------------ island

/// The island window: the monitor's whole work area (it was the top 600 px: the Cards panel and its big preview —
/// centred on the screen — need the rest, as the Mac's panel spans the screen: HangingCards.panelH). Click-through
/// except over what is drawn. At least this tall (logical px) on a very small screen.
pub const ISLAND_H: f64 = 600.0;
/// K7: on a screen without a notch the pill hides when idle; the pointer resting 250 ms in the top-middle 320×8 zone
/// brings it out.
const PEEK: (f64, f64, Duration) = (320.0, 8.0, Duration::from_millis(250));
/// Ops the page needs again after a reload (sent on `ready`).
const STICKY: [&str; 2] = ["state", "cards"];

pub struct Island<R: Runtime> {
    app: AppHandle<R>,
    window: WebviewWindow<R>,
    sticky: Arc<Mutex<BTreeMap<String, Value>>>,
    listeners: Mutex<Vec<EventId>>,
    alive: Arc<AtomicBool>,
    at: Arc<Mutex<(Region, f64)>>,
    /// kept at a place of its own (Linux, out of a recorded area): not re-placed with the screen
    pinned: Arc<AtomicBool>,
    /// the top-middle hot zone brings the island out (set_peek)
    peek: Arc<AtomicBool>,
}

fn island_rect(m: Option<&Monitor>) -> (Region, f64) {
    m.map(|m| {
        let a = m.work_area();
        let s = m.scale_factor();
        (Region::new(a.position.x, a.position.y, a.size.width, a.size.height.max((ISLAND_H * s).round() as u32)), s)
    })
    .unwrap_or((Region::new(0, 0, 1920, ISLAND_H as u32), 1.0))
}

pub fn island<R: Runtime>(app: &AppHandle<R>, cfg: &OverlayConfig) -> tauri::Result<Arc<Island<R>>> {
    let (at, scale) = island_rect(monitor_at_cursor(app).as_ref());
    let rects: Arc<Mutex<Vec<CssRect>>> = Arc::default();
    let sticky: Arc<Mutex<BTreeMap<String, Value>>> = Arc::default();
    let label = Kind::Island.label();
    let mut listeners = Vec::new();
    let r2 = rects.clone();
    // nothing on the island (no open body, toast, take, voice note, dictation, menu or panel): it may move screens
    let idle = Arc::new(AtomicBool::new(true));
    let i2 = idle.clone();
    listeners.push(listen_from(app, ev::HIT_RECTS, label, move |v| {
        if let Ok(r) = serde_json::from_value::<Vec<CssRect>>(v["rects"].clone()) {
            *r2.lock().unwrap() = r;
        }
        i2.store(v["idle"].as_bool().unwrap_or(false), Ordering::SeqCst);
    }));
    let (app2, s2) = (app.clone(), sticky.clone());
    listeners.push(listen_from(app, ev::READY, label, move |_| {
        for op in s2.lock().unwrap().values() {
            let _ = app2.emit_to(label, ev::ISLAND, op.clone());
        }
    }));
    let window = open(app, Kind::Island, cfg, at, BTreeMap::new())?;
    // Linux: tao's click-through is an input shape too, applied later on its own loop — it would undo ours
    #[cfg(not(target_os = "linux"))]
    let _ = window.set_ignore_cursor_events(true);
    #[cfg(target_os = "linux")]
    input_shape(&window, &[]);
    let alive = Arc::new(AtomicBool::new(true));
    let a2 = alive.clone();
    window.on_window_event(move |e| {
        if matches!(e, WindowEvent::Destroyed) {
            a2.store(false, Ordering::SeqCst);
        }
    });
    let at = Arc::new(Mutex::new((at, scale)));
    let pinned = Arc::new(AtomicBool::new(false));
    let peek = Arc::new(AtomicBool::new(true));
    spawn_hit_tester(app.clone(), window.clone(), rects, alive.clone(), at.clone(), Follow {
        idle,
        pinned: pinned.clone(),
        peek: peek.clone(),
        #[cfg(target_os = "linux")]
        pointer: {
            let a = app.clone();
            Pointer::follow(&window, move |x, y| {
                let _ = a.emit_to(Kind::Island.label(), ev::ISLAND, json!({"op": "hover", "x": x, "y": y, "out": false}));
            })
        },
    });
    Ok(Arc::new(Island { app: app.clone(), window, sticky, listeners: Mutex::new(listeners), alive, at, pinned, peek }))
}

/// The island's input region: its drawn rects (CSS px = GDK's logical px), the rest of the window passes clicks on.
/// An X input shape on the toplevel, which mutter honours for XWayland windows.
#[cfg(target_os = "linux")]
fn input_shape<R: Runtime>(w: &WebviewWindow<R>, rects: &[CssRect]) {
    let (w2, rects) = (w.clone(), rects.to_vec());
    let _ = w.run_on_main_thread(move || {
        use gtk::prelude::*;
        let Ok(gw) = w2.gtk_window() else { return };
        let region = gtk::cairo::Region::create();
        for r in &rects {
            let rect = gtk::cairo::RectangleInt::new(r.x.floor() as i32, r.y.floor() as i32, r.w.ceil() as i32 + 1, r.h.ceil() as i32 + 1);
            let _ = region.union_rectangle(&rect);
        }
        gw.input_shape_combine_region(Some(&region));
    });
}

/// The pointer over the island. XWayland says that it came and how it moves, and nothing when it leaves for a Wayland window
/// (the position it reports stays where it was): the page thought it was still there, and an empty pill stayed for it. So
/// GNOME's idle clock is asked: something was moved or typed since the last movement seen here — the pointer is elsewhere, or
/// the user is.
#[cfg(target_os = "linux")]
#[derive(Default)]
struct Pointer {
    /// the last movement over the island; None: it isn't there
    seen: Mutex<Option<Instant>>,
}

#[cfg(target_os = "linux")]
impl Pointer {
    /// Movement this much later than the last seen here isn't here (the clock's and the events' own lag).
    const LAG: Duration = Duration::from_millis(400);

    /// `back`: it moved over the window again after it was said to be gone (the page may have had it inside all along).
    fn follow<R: Runtime>(w: &WebviewWindow<R>, back: impl Fn(f64, f64) + Clone + Send + 'static) -> Arc<Pointer> {
        use gtk::prelude::*;
        fn each(widget: &gtk::Widget, back: &(impl Fn(f64, f64) + Clone + Send + 'static), p: &Arc<Pointer>) {
            widget.add_events(gtk::gdk::EventMask::POINTER_MOTION_MASK | gtk::gdk::EventMask::ENTER_NOTIFY_MASK);
            let (b, p2) = (back.clone(), p.clone());
            widget.connect_motion_notify_event(move |_, e| {
                if p2.seen.lock().unwrap().replace(Instant::now()).is_none() {
                    let (x, y) = e.position();
                    b(x, y);
                }
                gtk::glib::Propagation::Proceed
            });
            // the island came up under a pointer at rest
            let p2 = p.clone();
            widget.connect_enter_notify_event(move |_, _| {
                *p2.seen.lock().unwrap() = Some(Instant::now());
                gtk::glib::Propagation::Proceed
            });
            if let Some(c) = widget.downcast_ref::<gtk::Container>() {
                c.children().iter().for_each(|x| each(x, back, p));
            }
        }
        let p = Arc::new(Pointer::default());
        let (w2, p2) = (w.clone(), p.clone());
        let _ = w.run_on_main_thread(move || {
            if let Ok(gw) = w2.gtk_window() {
                each(gw.upcast_ref(), &back, &p2);
            }
        });
        p
    }

    /// It was here and isn't any more (said once).
    fn left(&self) -> bool {
        let Some(seen) = *self.seen.lock().unwrap() else { return false };
        let since = seen.elapsed();
        if since < Self::LAG {
            return false;
        }
        let Some(idle) = idle_time() else { return false };
        if idle + Self::LAG > since {
            return false;
        }
        self.seen.lock().unwrap().take();
        true
    }
}

/// Says each time the pointer has left `w` (nothing else does on Linux, [`Pointer`]), as long as the window is there.
#[cfg(target_os = "linux")]
pub fn on_pointer_left<R: Runtime>(w: &WebviewWindow<R>, left: impl Fn() + Send + 'static) {
    let p = Pointer::follow(w, |_, _| ());
    let (app, label) = (w.app_handle().clone(), w.label().to_string());
    thread::spawn(move || {
        while app.get_webview_window(&label).is_some() {
            thread::sleep(Duration::from_millis(500));
            if p.left() {
                left();
            }
        }
    });
}

/// How long nothing was moved or typed (mutter's idle monitor; None on another desktop).
#[cfg(target_os = "linux")]
fn idle_time() -> Option<Duration> {
    use gtk::gio;
    let bus = gio::bus_get_sync(gio::BusType::Session, gio::Cancellable::NONE).ok()?;
    let r = bus
        .call_sync(
            Some("org.gnome.Mutter.IdleMonitor"),
            "/org/gnome/Mutter/IdleMonitor/Core",
            "org.gnome.Mutter.IdleMonitor",
            "GetIdletime",
            None,
            None,
            gio::DBusCallFlags::NONE,
            500,
            gio::Cancellable::NONE,
        )
        .ok()?;
    r.child_value(0).get::<u64>().map(Duration::from_millis)
}

struct Follow {
    idle: Arc<AtomicBool>,
    pinned: Arc<AtomicBool>,
    peek: Arc<AtomicBool>,
    #[cfg(target_os = "linux")]
    pointer: Arc<Pointer>,
}

/// Where the island window should be now: on its screen as that screen is now (a resolution, scaling or work-area
/// change, an RDP reconnect at another size), or — while nothing shows on it — on the screen with the pointer (K7:
/// the island shows where you are; Island.swift poll).
fn island_target<R: Runtime>(app: &AppHandle<R>, cur: &(Region, f64), idle: bool) -> (Region, f64) {
    if idle {
        island_rect(monitor_at_cursor(app).as_ref())
    } else {
        island_rect(monitor_containing(app, &cur.0).as_ref())
    }
}

/// ~30 Hz: take the mouse only over the drawn rects; a pointer resting in the top-middle zone reveals the island.
/// Once a second: the window follows its screen (island_target).
fn spawn_hit_tester<R: Runtime>(
    app: AppHandle<R>,
    w: WebviewWindow<R>,
    rects: Arc<Mutex<Vec<CssRect>>>,
    alive: Arc<AtomicBool>,
    at: Arc<Mutex<(Region, f64)>>,
    follow: Follow,
) {
    thread::spawn(move || {
        let mut ignoring = true;
        let mut peek_since: Option<Instant> = None;
        let mut tick: u32 = 0;
        #[cfg(target_os = "linux")]
        let mut shaped: Vec<CssRect> = vec![];
        while alive.load(Ordering::SeqCst) {
            thread::sleep(Duration::from_millis(33));
            tick = tick.wrapping_add(1);
            // Linux (XWayland): the pointer's position reaches an X client only while it is over one of its windows, so
            // a click-through island never sees it coming; the window takes clicks where its rects are instead
            #[cfg(target_os = "linux")]
            {
                let now = rects.lock().unwrap().clone();
                if now != shaped {
                    input_shape(&w, &now);
                    shaped = now;
                }
                if tick % 15 == 0 && follow.pointer.left() {
                    let _ = app.emit_to(Kind::Island.label(), ev::ISLAND, json!({"op": "hover", "x": -1, "y": -1, "out": true}));
                }
            }
            if tick % 30 == 0 && !follow.pinned.load(Ordering::SeqCst) {
                let cur = *at.lock().unwrap();
                let want = island_target(&app, &cur, follow.idle.load(Ordering::SeqCst));
                if want != cur {
                    *at.lock().unwrap() = want;
                    // position first: arriving on a screen of another scale resizes the window, then the size lands
                    let _ = w.set_position(PhysicalPosition::new(want.0.x, want.0.y));
                    let _ = w.set_size(PhysicalSize::new(want.0.w, want.0.h));
                }
            }
            if cfg!(target_os = "linux") {
                continue;
            }
            let Ok(p) = app.cursor_position() else { continue };
            let (region, scale) = *at.lock().unwrap();
            let origin = w.inner_position().map(|o| (o.x, o.y)).unwrap_or((region.x, region.y));
            let s = w.scale_factor().unwrap_or(scale);
            let (cx, cy) = ((p.x - origin.0 as f64) / s, (p.y - origin.1 as f64) / s);
            let over = rects.lock().unwrap().iter().any(|r| cx >= r.x && cx < r.x + r.w && cy >= r.y && cy < r.y + r.h);
            if over == ignoring {
                ignoring = !over;
                let _ = w.set_ignore_cursor_events(ignoring);
                // the page's mouseenter / mouseleave don't come when the window turns click-through (or back) under a
                // pointer that has stopped moving: say it from here too
                let _ = app.emit_to(Kind::Island.label(), ev::ISLAND, json!({"op": "hover", "x": cx, "y": cy, "out": !over}));
            }
            let mid = region.w as f64 / s / 2.0;
            let in_peek = follow.peek.load(Ordering::SeqCst) && (cx - mid).abs() < PEEK.0 / 2.0 && (0.0..PEEK.1).contains(&cy);
            match (in_peek, peek_since) {
                (true, None) => peek_since = Some(Instant::now()),
                (true, Some(t)) if t.elapsed() >= PEEK.2 => {
                    let _ = app.emit_to(Kind::Island.label(), ev::ISLAND, json!({"op": "peek"}));
                    peek_since = Some(Instant::now() + Duration::from_secs(3600)); // once per visit
                }
                (false, _) => peek_since = None,
                _ => {}
            }
        }
    });
}

impl<R: Runtime> Island<R> {
    pub fn window(&self) -> &WebviewWindow<R> {
        &self.window
    }

    pub fn alive(&self) -> bool {
        self.alive.load(Ordering::SeqCst)
    }

    /// Sends one op to the page; `state` and `cards` are also kept for a page that (re)loads later.
    pub fn send(&self, op: Value) {
        if let Some(name) = op.get("op").and_then(Value::as_str).filter(|n| STICKY.contains(n)) {
            self.sticky.lock().unwrap().insert(name.to_string(), op.clone());
        }
        let _ = self.app.emit_to(Kind::Island.label(), ev::ISLAND, op);
    }

    /// Island actions: `{action, …}` as the page sent them (the label is checked already).
    pub fn on_action(&self, f: impl Fn(Value) + Send + 'static) {
        let id = listen_from(&self.app, ev::ACTION, Kind::Island.label(), f);
        self.listeners.lock().unwrap().push(id);
    }

    /// The project switcher takes the keyboard (↑↓ ↩ Esc, typing filters); otherwise the island never takes focus.
    pub fn set_keyboard(&self, on: bool) {
        let _ = self.window.set_focusable(on);
        if on {
            #[cfg(not(target_os = "linux"))] // Linux: the input shape already takes the switcher's clicks
            let _ = self.window.set_ignore_cursor_events(false);
            take_keys(&self.window);
        }
        #[cfg(target_os = "linux")]
        if !on {
            give_keys_back(&self.window);
        }
    }

    /// Move to the monitor under the pointer when it is another one (K7: the island shows where you are).
    pub fn follow_cursor(&self) {
        let (at, scale) = island_rect(monitor_at_cursor(&self.app).as_ref());
        let mut cur = self.at.lock().unwrap();
        if *cur != (at, scale) {
            *cur = (at, scale);
            let _ = self.window.set_position(PhysicalPosition::new(at.x, at.y));
            let _ = self.window.set_size(PhysicalSize::new(at.w, at.h));
        }
    }

    /// Put the window's top edge at `y` (physical px) on its monitor — Linux keeps it out of a recorded area this
    /// way, as X11 has no capture exclusion. `None` = back at the top of the work area.
    pub fn place(&self, y: Option<i32>) {
        let (mut at, scale) = island_rect(monitor_at_cursor(&self.app).as_ref());
        if let Some(y) = y {
            at.y = y;
        }
        self.pinned.store(y.is_some(), Ordering::SeqCst);
        *self.at.lock().unwrap() = (at, scale);
        let _ = self.window.set_position(PhysicalPosition::new(at.x, at.y));
        let _ = self.window.set_size(PhysicalSize::new(at.w, at.h));
    }

    /// Whether a pointer resting at the top edge's middle brings the island out. Off when the island stays hidden at
    /// rest: there the top edge is the apps' own (a browser's tabs), not a menu bar as on the Mac.
    pub fn set_peek(&self, on: bool) {
        self.peek.store(on, Ordering::SeqCst);
    }

    /// The island's area on the desktop (physical px).
    pub fn rect(&self) -> Region {
        self.at.lock().unwrap().0
    }

    /// Linux: the window takes no pointer at all, now (not at the hit tester's next tick): a card's system drag is
    /// about to start, and the island — under the pointer everywhere while a card was dragged inside it — must not be
    /// the window that drag finds to drop on. The page's next rects bring the input region back.
    #[cfg(target_os = "linux")]
    pub fn passthrough(&self) {
        input_shape(&self.window, &[]);
    }
}

impl<R: Runtime> Drop for Island<R> {
    fn drop(&mut self) {
        for id in self.listeners.lock().unwrap().drain(..) {
            self.app.unlisten(id);
        }
        self.alive.store(false, Ordering::SeqCst);
        let _ = self.window.destroy();
    }
}

// ------------------------------------------------------------------------------------------------ note

/// A fresh snap's note (the Mac's InkStage + NoteBubble in place): one window over the monitor holding `sel` (physical
/// px), its page `note.html?mode=snap` — the picture frozen at `sel`, the pen on it, the bubble docked beside it. The
/// window takes the keys. `params`: n, src, place, projects, voice, hint, first, g (see note.ts); `sel` and `work` are
/// added here in the window's CSS px. Talk to it with [`ev::NOTE`] (`emit_to(Kind::Note.label(), …)`) and
/// [`listen_from`] (`ev::NOTE_DONE`, `ev::ACTION`, `ev::READY`).
pub fn snap_note<R: Runtime>(
    app: &AppHandle<R>,
    cfg: &OverlayConfig,
    sel: Region,
    mut params: BTreeMap<&'static str, String>,
) -> tauri::Result<WebviewWindow<R>> {
    let mon = monitor_containing(app, &sel);
    let (mon_r, scale) = mon.as_ref().map(|m| (monitor_region(m), m.scale_factor())).unwrap_or((sel, 1.0));
    let work = mon
        .as_ref()
        .map(|m| {
            let a = m.work_area();
            Region::new(a.position.x, a.position.y, a.size.width, a.size.height)
        })
        .unwrap_or(mon_r);
    // the stage lies where the picker did (`cover`): its frozen picture is drawn where it was taken
    let mr = cover(mon_r, work);
    params.insert("mode", "snap".into());
    params.insert("sel", css_of(&sel, (mr.x, mr.y), scale).map(|v| v.to_string()).join(","));
    params.insert("work", css_of(&work, (mr.x, mr.y), scale).map(|v| v.to_string()).join(","));
    open(app, Kind::Note, cfg, mr, params)
}


const NOTE_SIZE: (f64, f64) = (440.0, 360.0);

/// The note bubble for a capture, centred under `near` or under the island. `on_done` gets the text, or `None` when
/// skipped / closed.
pub fn note<R: Runtime>(
    app: &AppHandle<R>,
    cfg: &OverlayConfig,
    card: &Card,
    near: Option<Region>,
    on_done: impl FnOnce(Option<String>) + Send + 'static,
) -> tauri::Result<WebviewWindow<R>> {
    let mon = monitor_at_cursor(app);
    let (mr, scale) = mon.as_ref().map(|m| (monitor_region(m), m.scale_factor())).unwrap_or((Region::new(0, 0, 1920, 1080), 1.0));
    let size = ((NOTE_SIZE.0 * scale).round() as u32, (NOTE_SIZE.1 * scale).round() as u32);
    let anchor = near.unwrap_or(Region::new(mr.x + mr.w as i32 / 2 - 1, mr.y + (56.0 * scale) as i32, 2, 2));
    let (x, y) = anchor.place_outside(size, &mr, 0);
    let mut params = BTreeMap::new();
    params.insert("n", card.n.to_string());
    params.insert("src", card.src.clone());
    if let Some(t) = &card.text {
        params.insert("text", t.clone());
    }
    let done = Arc::new(Mutex::new(Some(on_done)));
    let (d1, d2) = (done.clone(), done);
    let app2 = app.clone();
    let id = Arc::new(Mutex::new(None::<EventId>));
    let id2 = id.clone();
    *id.lock().unwrap() = Some(listen_from(app, ev::NOTE_DONE, Kind::Note.label(), move |v| {
        if let Some(f) = d1.lock().unwrap().take() {
            f(v["text"].as_str().map(str::to_string));
        }
        if let Some(w) = app2.get_webview_window(Kind::Note.label()) {
            let _ = w.destroy();
        }
    }));
    let w = open(app, Kind::Note, cfg, Region::new(x, y, size.0, size.1), params)?;
    let app3 = app.clone();
    w.on_window_event(move |e| {
        if matches!(e, WindowEvent::Destroyed) {
            if let Some(f) = d2.lock().unwrap().take() {
                f(None);
            }
            if let Some(i) = id2.lock().unwrap().take() {
                app3.unlisten(i);
            }
        }
    });
    Ok(w)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asset_urls_like_convert_file_src() {
        let u = file_src(Path::new("/home/a b/s/shots/001.png"));
        let want = "%2Fhome%2Fa%20b%2Fs%2Fshots%2F001.png";
        assert!(u.ends_with(want), "{u}");
    }

    #[test]
    fn picker_rects_there_and_back() {
        // GNOME at 175 % with smaller text (PR 155): GDK says 2, the page draws at 1.7
        let (origin, dpr) = ((2928, 50), 1.7);
        let area = Region::new(3098, 220, 774, 132);
        let [x, y, w, h] = css_of(&area, origin, 1.0);
        let page = CssRect { x: x / dpr, y: y / dpr, w: w / dpr, h: h / dpr };
        let back = CssRect { x: page.x * dpr, y: page.y * dpr, w: page.w * dpr, h: page.h * dpr };
        assert_eq!(Region::from_css(back, origin, 1.0), area);
        assert_ne!(Region::from_css(page, origin, 2.0), area);
        assert_eq!(picker_scale(1.5), if cfg!(target_os = "linux") { 1.0 } else { 1.5 });
    }

    #[test]
    fn labels_are_blurt_overlay_star() {
        for k in [Kind::Picker, Kind::Island, Kind::Note, Kind::TextCard] {
            assert!(k.label().starts_with("blurt-overlay-"));
        }
    }

    #[test]
    fn cards() {
        let c = Card::from_shot(Path::new("/s"), 3, "shots/003.png", Some("hi".into()));
        assert_eq!((c.kind.as_str(), c.session.as_deref()), ("shot", Some("/s")));
        let v: Card = serde_json::from_value(json!({"n": 1, "src": ""})).unwrap();
        assert_eq!(v.kind, "shot");
        assert_eq!(Card::voice(Path::new("/s"), 4, None).kind, "voice");
    }
}
