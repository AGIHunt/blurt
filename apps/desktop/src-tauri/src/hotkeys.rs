//! Global shortcuts: config `record.hotkeys` {"record": "opt+shift+R", "snap": "off", …}, the grammar of
//! `_common.parse_hotkey` / Hotkeys.swift (opt = Alt, cmd = the Windows / Super key here).
//!
//! Windows and X11 register through tauri-plugin-global-shortcut. On Wayland an app can't grab keys: we bind through
//! the xdg-desktop-portal GlobalShortcuts interface (GNOME 48+, KDE; hotkeys/portal.rs), and where there's no portal the
//! settings page guides the user to bind a system shortcut to `blurt blurt://record` (the deep link reaches this instance).
//!
//! Dictation's key, when it is a combination or an F-key (`record.dictation.key`, Windows), is registered and checked with
//! the actions' (`KEY`), and its cancel key is checked here too (`CANCEL`); the engine hears that one while a take listens.
//!
//! Conflicts shown in Settings (C7's HotkeyResult): two of our actions on the same keys (`duplicate`), a known system
//! shortcut (`system`), the OS refused it — usually another app holds it (`taken`).

use std::collections::HashMap;
use std::str::FromStr;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::Duration;

use serde_json::{json, Value};
use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_global_shortcut::{Code, GlobalShortcutExt, Modifiers, Shortcut};

use crate::settings;

#[cfg(any(target_os = "linux", test))]
mod ledger;
#[cfg(target_os = "linux")]
pub mod portal;

/// `_common.HOTKEY_ACTIONS` (K7 adds `voice` — a voice note — and `project` — the project switcher; `text` / `translate`
/// are Copy Text from Screen and its translation, the Mac's ⌥C / ⌥T). As on the Mac (1.0.7) there is no marker key — the
/// snap key snaps without pausing while recording; `menu` opens the window (a tray menu can't
/// be opened from a key), the Mac's "Open the Blurt window". docs/design/windows-parity/settings.md.
/// `reformat`: reformat the last dictation (Verbatim → Light → Structured, with Undo; the Mac's ⌥L, Alt+Shift+L here).
/// `pen` (recording.md §4.6): latches the recording pen on / off, the Mac's ⌥D — registered only while recording.
/// `edit`: say what to change in the selected text or before the cursor (docs/design/voice-edit.md): tapped, or held and let go.
pub const ACTIONS: [&str; 13] = ["record", "menu", "pause", "snap", "stop", "pen", "voice", "project", "cards", "text", "translate", "reformat", "edit"];
/// Registered whenever the app runs; the others only while recording (they'd steal keys from other apps otherwise).
pub const RESIDENT: [&str; 10] = ["record", "menu", "snap", "voice", "project", "cards", "text", "translate", "reformat", "edit"];

fn default_key(a: &str) -> &'static str {
    match a {
        "record" => "R",
        "menu" => "B",
        "pause" => "P",
        "snap" => "A",
        "marker" => "M",
        "pen" => "D",
        "voice" => "V",
        "project" => "O",
        "text" => "C",
        "translate" => "T",
        "cards" => "H",
        "reformat" => "L",
        "edit" => "E",
        _ => "S",
    }
}

/// Dictation's two keys among the actions: the one that starts it, the one that cancels (Settings → Dictation).
pub const KEY: &str = "dictation_key";
pub const CANCEL: &str = "dictation_cancel";

const MOD_ORDER: [&str; 4] = ["ctrl", "opt", "shift", "cmd"];

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Combo {
    pub mods: Vec<String>, // canonical order, subset of MOD_ORDER
    pub key: String,       // "R", "5", "F5", "Space", "Left", "-", …
}

impl Combo {
    pub fn spec(&self) -> String {
        let mut v = self.mods.clone();
        v.push(self.key.clone());
        v.join("+")
    }

    pub fn label(&self) -> String {
        if cfg!(target_os = "macos") {
            let g: String = self
                .mods
                .iter()
                .map(|m| match m.as_str() {
                    "ctrl" => "⌃",
                    "opt" => "⌥",
                    "shift" => "⇧",
                    _ => "⌘",
                })
                .collect();
            return g + &self.key;
        }
        let sup = if cfg!(windows) { "Win" } else { "Super" };
        let mut v: Vec<&str> = self
            .mods
            .iter()
            .map(|m| match m.as_str() {
                "ctrl" => "Ctrl",
                "opt" => "Alt",
                "shift" => "Shift",
                _ => sup,
            })
            .collect();
        v.push(&self.key);
        v.join("+")
    }

    /// XDG "shortcuts" spec trigger for the portal, e.g. "ALT+SHIFT+r".
    pub fn xdg_trigger(&self) -> String {
        let mut v: Vec<String> = self
            .mods
            .iter()
            .map(|m| match m.as_str() {
                "ctrl" => "CTRL",
                "opt" => "ALT",
                "shift" => "SHIFT",
                _ => "LOGO",
            }
            .to_string())
            .collect();
        v.push(match KEYSYMS.iter().find(|(k, _)| *k == self.key) {
            Some((_, sym)) => sym.to_string(),
            None if self.key.len() == 1 => self.key.to_lowercase(),
            None => self.key.clone(),
        });
        v.join("+")
    }

    pub fn to_shortcut(&self) -> Option<Shortcut> {
        let mut m = Modifiers::empty();
        for x in &self.mods {
            m |= match x.as_str() {
                "ctrl" => Modifiers::CONTROL,
                "opt" => Modifiers::ALT,
                "shift" => Modifiers::SHIFT,
                _ => Modifiers::SUPER,
            };
        }
        let k = self.key.as_str();
        let code = match k {
            _ if k.len() == 1 && k.as_bytes()[0].is_ascii_uppercase() => format!("Key{k}"),
            _ if k.len() == 1 && k.as_bytes()[0].is_ascii_digit() => format!("Digit{k}"),
            "Space" | "Tab" => k.to_string(),
            "Return" => "Enter".into(),
            "Left" | "Right" | "Up" | "Down" => format!("Arrow{k}"),
            "-" => "Minus".into(),
            "=" => "Equal".into(),
            "[" => "BracketLeft".into(),
            "]" => "BracketRight".into(),
            ";" => "Semicolon".into(),
            "'" => "Quote".into(),
            "," => "Comma".into(),
            "." => "Period".into(),
            "/" => "Slash".into(),
            "\\" => "Backslash".into(),
            "`" => "Backquote".into(),
            _ => k.to_string(), // F1…F20
        };
        let code = Code::from_str(&code).ok()?;
        Some(Shortcut::new(if m.is_empty() { None } else { Some(m) }, code))
    }
}

fn mod_alias(t: &str) -> Option<&'static str> {
    Some(match t {
        "ctrl" | "control" | "⌃" | "^" => "ctrl",
        "opt" | "option" | "alt" | "⌥" => "opt",
        "shift" | "⇧" => "shift",
        "cmd" | "command" | "⌘" | "win" | "super" | "meta" => "cmd",
        _ => return None,
    })
}

/// Keys whose name for the portal isn't ours: the keysym's (with "Space" or "/" GNOME says Disabled).
const KEYSYMS: [(&str, &str); 12] = [
    ("Space", "space"),
    ("-", "minus"),
    ("=", "equal"),
    ("[", "bracketleft"),
    ("]", "bracketright"),
    (";", "semicolon"),
    ("'", "apostrophe"),
    (",", "comma"),
    (".", "period"),
    ("/", "slash"),
    ("\\", "backslash"),
    ("`", "grave"),
];

fn key_name(tok: &str) -> Option<String> {
    let mut ch = tok.chars();
    if let (Some(c), None) = (ch.next(), ch.next()) {
        if c.is_ascii_alphanumeric() || "-=[];',./\\`".contains(c) {
            return Some(c.to_ascii_uppercase().to_string());
        }
        return None;
    }
    let low = tok.to_lowercase();
    let named = match low.as_str() {
        "space" | "spacebar" => Some("Space"),
        "tab" => Some("Tab"),
        "return" | "enter" => Some("Return"),
        "left" | "←" => Some("Left"),
        "right" | "→" => Some("Right"),
        "up" | "↑" => Some("Up"),
        "down" | "↓" => Some("Down"),
        _ => None,
    };
    if let Some(n) = named {
        return Some(n.into());
    }
    if let Some(n) = low.strip_prefix('f').and_then(|d| d.parse::<u8>().ok()) {
        if (1..=20).contains(&n) {
            return Some(format!("F{n}"));
        }
    }
    None
}

/// `_common.parse_hotkey`: None for off / empty / unparseable; needs ctrl/opt/cmd unless it's an F-key.
pub fn parse(spec: &str) -> Option<Combo> {
    let s = spec.trim();
    if ["off", "none", "disabled", "-", ""].contains(&s.to_lowercase().as_str()) {
        return None;
    }
    let mut mods: Vec<&str> = Vec::new();
    let mut rest = s;
    while let Some(c) = rest.chars().next() {
        if "⌃⌥⇧⌘^".contains(c) {
            mods.push(mod_alias(&c.to_string())?);
            rest = &rest[c.len_utf8()..];
        } else {
            break;
        }
    }
    let mut key: Option<String> = None;
    for tok in rest.replace(' ', "").split('+') {
        if tok.is_empty() {
            continue;
        }
        let low = tok.to_lowercase();
        let m = mod_alias(&low).filter(|_| tok.chars().count() > 1 || "⌃⌥⇧⌘".contains(tok));
        if let Some(m) = m {
            mods.push(m);
        } else if key.is_none() && key_name(tok).is_some() {
            key = key_name(tok);
        } else {
            return None;
        }
    }
    let key = key?;
    let strong = mods.iter().any(|m| *m != "shift");
    if !(strong || key.starts_with('F') && key.len() > 1) {
        return None;
    }
    Some(Combo { mods: MOD_ORDER.iter().filter(|m| mods.contains(m)).map(|m| m.to_string()).collect(), key })
}

/// action → combo (None = off), with the defaults (⌥⇧ + key, or $BLURT_HOTKEY_MODS) for missing / bad entries.
pub fn from_config(cfg: &Value) -> Vec<(&'static str, Option<Combo>)> {
    let user = cfg.pointer("/record/hotkeys").and_then(Value::as_object).cloned().unwrap_or_default();
    let env = std::env::var("BLURT_HOTKEY_MODS").unwrap_or_default();
    let want: Vec<&str> = env.split('+').filter_map(|t| mod_alias(t.trim().to_lowercase().as_str())).collect();
    let mut dmods: Vec<String> = MOD_ORDER.iter().filter(|m| want.contains(m)).map(|m| m.to_string()).collect();
    if dmods.is_empty() {
        dmods = vec!["opt".into(), "shift".into()];
    }
    ACTIONS
        .iter()
        .map(|a| {
            let v = user.get(*a);
            let off = v == Some(&Value::Bool(false))
                || v.and_then(Value::as_str).is_some_and(|s| ["off", "none", "disabled", "-", ""].contains(&s.trim().to_lowercase().as_str()));
            let c = if off {
                None
            } else if let Some(c) = v.and_then(Value::as_str).and_then(parse) {
                Some(c)
            } else {
                Some(Combo { mods: dmods.clone(), key: default_key(a).into() })
            };
            (*a, c)
        })
        .collect()
}

/// Dictation's keys that are a combination or an F-key, while dictation is on (a modifier alone, Esc: none of these).
pub fn dictation_slots(cfg: &Value) -> Vec<(&'static str, Combo)> {
    let d = cfg.pointer("/record/dictation").cloned().unwrap_or_default();
    if d["enabled"] == json!(false) {
        return vec![];
    }
    let combo = |k: &str| d[k].as_str().and_then(crate::dictation::prefs::dictation_combo).map(|(c, _)| c);
    let cancel = || d["cancel_key"].as_str().and_then(parse); // also where a combination can't be the dictation key
    [(KEY, combo("key")), (CANCEL, cancel())].into_iter().filter_map(|(s, c)| Some((s, c?))).collect()
}

/// Whoever has `c`, an action or one of dictation's keys, other than `except`.
fn owner(cfg: &Value, c: &Combo, except: &str) -> Option<&'static str> {
    let actions = from_config(cfg).into_iter().filter_map(|(a, x)| Some((a, x?)));
    actions.chain(dictation_slots(cfg)).find(|(a, x)| *a != except && x == c).map(|(a, _)| a)
}

/// What every app already uses these for: as dictation's key they would be gone from all of them (the Mac's
/// `KeyCombo.reserved`), by the name of its string (`capture.keys.std.…`).
pub fn common(c: &Combo) -> Option<&'static str> {
    if c.mods != ["ctrl"] {
        return None;
    }
    Some(match c.key.as_str() {
        "C" => "copy",
        "X" => "cut",
        "V" => "paste",
        "Z" => "undo",
        "Y" => "redo",
        "A" => "select_all",
        "S" => "save",
        "F" => "find",
        "N" => "new",
        "O" => "open",
        "P" => "print",
        "W" => "close",
        "T" => "new_tab",
        _ => return None,
    })
}

/// Shortcuts the OS (or the desktop) already uses; registering them would fail or break the system one.
pub fn system_conflict(c: &Combo) -> Option<&'static str> {
    let s = c.spec();
    let table: &[(&str, &str)] = if cfg!(windows) {
        &[
            ("shift+cmd+S", "Snipping Tool"),
            ("cmd+L", "Lock screen"),
            ("cmd+D", "Show desktop"),
            ("cmd+E", "File Explorer"),
            ("cmd+R", "Run"),
            ("cmd+V", "Clipboard history"),
            ("cmd+.", "Emoji panel"),
            ("cmd+G", "Game Bar"),
            ("opt+cmd+R", "Game Bar: record"),
            ("cmd+I", "Settings"),
            ("cmd+A", "Quick Settings"),
            ("cmd+N", "Notifications"),
            ("cmd+Tab", "Task View"),
            ("opt+Tab", "Switch windows"),
            ("opt+F4", "Close window"),
            ("ctrl+shift+Esc", "Task Manager"),
        ]
    } else if cfg!(target_os = "macos") {
        &[
            ("shift+cmd+3", "Screenshot"),
            ("shift+cmd+4", "Screenshot (area)"),
            ("shift+cmd+5", "Screenshot toolbar"),
            ("cmd+Space", "Spotlight"),
            ("cmd+Tab", "App switcher"),
        ]
    } else {
        &[
            ("opt+Tab", "Switch windows"),
            ("opt+F2", "Run command"),
            ("opt+F4", "Close window"),
            ("cmd+L", "Lock screen"),
            ("cmd+A", "Show apps"),
            ("cmd+V", "Notification list"),
            ("cmd+D", "Hide all windows"),
            ("cmd+Space", "Switch input source"),
            ("ctrl+opt+T", "Terminal"),
            ("ctrl+opt+Delete", "Log out"),
            ("ctrl+opt+shift+R", "GNOME screencast"),
            ("ctrl+opt+Left", "Workspace left"),
            ("ctrl+opt+Right", "Workspace right"),
        ]
    };
    table.iter().find(|(k, _)| *k == s).map(|(_, n)| *n)
}

pub fn is_wayland() -> bool {
    cfg!(target_os = "linux")
        && (std::env::var("XDG_SESSION_TYPE").is_ok_and(|v| v.eq_ignore_ascii_case("wayland")) || std::env::var_os("WAYLAND_DISPLAY").is_some())
}

#[derive(Default)]
pub struct Hotkeys {
    /// action → what we registered with the plugin
    registered: Mutex<HashMap<String, Shortcut>>,
    /// action → status row shown in Settings
    status: Mutex<HashMap<String, Value>>,
    /// "plugin" | "portal" | "portal-pending" | "manual" (Wayland without portal)
    pub mode: Mutex<String>,
    recording: Mutex<bool>,
    /// a shortcut field in Settings is recording keys: ours stand down so the keys reach it (the Mac's
    /// `Hotkeys.shared.suspended`, HotkeySettings.swift); the count tells a stale resume from the current one
    suspended: AtomicBool,
    suspend_gen: AtomicU64,
}

static MAIN: OnceLock<std::thread::ThreadId> = OnceLock::new();
/// The dictation key the GlobalShortcuts portal bound ("Menu", "Ctrl+Alt+Space"…) — Linux without `/dev/input`; None
/// elsewhere, or before the portal answered. Settings shows it in place of the right-Alt choice.
pub static DICTATE_LABEL: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);

/// GNOME's trigger description ("Press <Shift><Alt>c", "<Control><Alt>space", "Menu") as the app writes keys
/// ("Alt+Shift+C", "Ctrl+Alt+Space", "Menu"). "Press" is in the desktop's language, and in some it comes after the keys.
/// Anything it doesn't recognise stays as GNOME said it.
pub fn pretty_trigger(s: &str) -> String {
    let words = || s.split_whitespace();
    // the two keys of one shortcut ("Press <Alt>a or <Alt>b"): the first
    let Some(t) = words().find(|w| w.starts_with('<')).or_else(|| words().find(|w| is_key(w))).or_else(|| words().last()) else {
        return String::new();
    };
    let mut parts: Vec<String> = vec![];
    let mut rest = t;
    while let Some(r) = rest.strip_prefix('<') {
        let Some(end) = r.find('>') else { return s.trim().to_string() };
        parts.push(match r[..end].to_ascii_lowercase().as_str() {
            "shift" => "Shift".into(),
            "alt" | "mod1" => "Alt".into(),
            "control" | "ctrl" | "primary" => "Ctrl".into(),
            "super" | "meta" | "mod4" => "Super".into(),
            other => other.to_string(),
        });
        rest = &r[end + 1..];
    }
    let key = rest.trim();
    if key.is_empty() {
        return s.trim().to_string();
    }
    let mut cs = key.chars();
    let first = cs.next().unwrap();
    let ours = KEYSYMS.iter().find(|(_, sym)| *sym == key).map(|(k, _)| *k);
    parts.push(match key {
        "Escape" => "Esc".into(),
        _ if ours.is_some() => ours.unwrap_or_default().into(),
        _ if key.chars().count() == 1 => key.to_uppercase(),
        _ => first.to_uppercase().collect::<String>() + cs.as_str(),
    });
    let l = parts.join("+");
    // in the order the app writes them everywhere else (GNOME: Shift first)
    parse(&l).map_or(l, |c| c.label())
}

/// A key's name alone, as GTK writes it (not the word beside it in a sentence).
fn is_key(w: &str) -> bool {
    key_name(w).is_some() || ["Menu", "Escape", "Print", "Pause", "Insert", "Delete", "Home", "End", "Page_Up", "Page_Down", "Super_L", "Super_R"].contains(&w)
        || w.starts_with("XF86")
}

/// None while GNOME hasn't bound it, or bound it without a key.
pub fn dictate_label() -> Option<String> {
    DICTATE_LABEL.lock().unwrap().clone().filter(|l| !l.is_empty())
}

/// Called once from setup (which runs on the main thread).
pub fn mark_main_thread() {
    let _ = MAIN.set(std::thread::current().id());
}

fn on_main() -> bool {
    MAIN.get().is_none_or(|id| *id == std::thread::current().id())
}

/// Which action a pressed shortcut belongs to.
pub fn action_for(app: &AppHandle, sc: &Shortcut) -> Option<String> {
    let h = app.state::<Hotkeys>();
    let reg = h.registered.lock().unwrap();
    reg.iter().find(|(_, s)| s.id() == sc.id()).map(|(a, _)| a.clone())
}

/// (Re)register for the current config and recording state. Returns the status rows.
///
/// Deadlock-free by construction: it always runs on the main thread (a call from another thread is handed over and
/// waited for), so two applies never interleave and the plugin's register / unregister — which run their work on the
/// main thread — never wait on it; and no Hotkeys lock is held across a plugin call or the emit (listeners run inline
/// and read the rows: the tray, the island).
pub fn apply(app: &AppHandle, recording: Option<bool>) -> Vec<Value> {
    if !on_main() {
        let (tx, rx) = mpsc::channel();
        let h = app.clone();
        if app
            .run_on_main_thread(move || {
                let _ = tx.send(apply_here(&h, recording));
            })
            .is_ok()
        {
            if let Ok(rows) = rx.recv_timeout(Duration::from_secs(10)) {
                return rows;
            }
        }
        return rows(app);
    }
    apply_here(app, recording)
}

fn apply_here(app: &AppHandle, recording: Option<bool>) -> Vec<Value> {
    let h = app.state::<Hotkeys>();
    if let Some(r) = recording {
        *h.recording.lock().unwrap() = r;
    }
    let rec = *h.recording.lock().unwrap();
    let cfg = settings::read_config();
    let combos = from_config(&cfg);
    // a capability that is off holds none of its keys (capabilities.rs): they go back to the other apps
    let disabled = crate::capabilities::disabled_hotkeys(&crate::capabilities::off(&cfg), rec);
    let gs = app.global_shortcut();
    // drop what we hold, then register again in action order (the first of two duplicates wins)
    let held: Vec<Shortcut> = h.registered.lock().unwrap().drain().map(|(_, s)| s).collect();
    for s in held {
        let _ = gs.unregister(s);
    }
    let suspended = h.suspended.load(Ordering::SeqCst);
    let wayland = is_wayland();
    if wayland {
        let mut m = h.mode.lock().unwrap();
        if m.is_empty() {
            *m = "portal-pending".into();
        }
        drop(m);
        #[cfg(target_os = "linux")]
        portal::follow(app);
    }
    if !wayland {
        *h.mode.lock().unwrap() = "plugin".into();
    }
    let mode = h.mode.lock().unwrap().clone();
    let mut seen: HashMap<String, &str> = HashMap::new();
    let mut rows = Vec::new();
    // the status lock is taken only to store the rows at the end: registering may wait on the main thread, and the
    // tray reads the rows there (hotkeys://changed → tray::menu → rows) — holding it across either deadlocks
    let mut fresh: Vec<(String, Value)> = Vec::new();
    for (a, c) in &combos {
        // the pen's key is a recording's only, and Wayland gives none for a while: no row, and no line that names it
        if wayland && *a == "pen" {
            continue;
        }
        let off = disabled.contains(a);
        let active = (RESIDENT.contains(a) || rec) && !off;
        let mut row = json!({"action": a, "active": active, "default": format!("opt+shift+{}", default_key(a))});
        let Some(c) = c else {
            row["result"] = json!("off");
            row["spec"] = json!("off");
            row["label"] = json!("");
            fresh.push((a.to_string(), row.clone()));
            rows.push(row);
            continue;
        };
        row["spec"] = json!(c.spec());
        row["label"] = json!(c.label());
        #[cfg(target_os = "linux")]
        if mode == "portal" && !off {
            // what works is what GNOME has, whatever the config says
            let l = portal::label(a);
            row["result"] = json!(if l.is_some() { "portal" } else { "unbound" });
            let l = l.unwrap_or_default();
            row["spec"] = json!(parse(&l).map_or_else(|| if l.is_empty() { "off".into() } else { l.clone() }, |c| c.spec()));
            row["label"] = json!(l);
            fresh.push((a.to_string(), row.clone()));
            rows.push(row);
            continue;
        }
        if off {
            // its capability is off: not registered, its keys kept for when it is back (never a duplicate of another)
            row["result"] = json!("disabled");
        } else if let Some(first) = seen.get(&c.spec()) {
            row["result"] = json!("duplicate");
            row["of"] = json!(first);
        } else if let Some(name) = system_conflict(c) {
            seen.insert(c.spec(), a);
            row["result"] = json!("system");
            row["name"] = json!(name);
        } else {
            seen.insert(c.spec(), a);
            if wayland {
                row["result"] = json!(if mode == "manual" { "manual" } else { "pending" });
                if mode == "manual" {
                    row["hint_url"] = json!(wayland_url(a));
                }
            } else if !active {
                row["result"] = json!("idle");
            } else if suspended {
                // standing down while a shortcut field records: shown as it was, registered again on resume
                let was = h.status.lock().unwrap().get(*a).and_then(|r| r["result"].as_str().map(str::to_owned));
                row["result"] = json!(was.filter(|r| r != "off" && r != "idle").unwrap_or_else(|| "ok".into()));
            } else {
                match c.to_shortcut() {
                    Some(sc) if gs.register(sc).is_ok() => {
                        h.registered.lock().unwrap().insert(a.to_string(), sc);
                        row["result"] = json!("ok");
                    }
                    Some(_) => row["result"] = json!("taken"),
                    None => row["result"] = json!("invalid"),
                }
            }
        }
        fresh.push((a.to_string(), row.clone()));
        rows.push(row);
    }
    // dictation's combination, by the actions' rules; the cancel key is only checked (the engine's hook hears it)
    for (slot, c) in dictation_slots(&cfg) {
        let mut row = json!({"action": slot, "spec": c.spec(), "label": c.label(), "result": "ok"});
        if let Some(first) = seen.get(&c.spec()) {
            row["result"] = json!("duplicate");
            row["of"] = json!(first);
        } else if let Some(name) = common(&c) {
            row["result"] = json!("common");
            row["name"] = json!(name);
        } else if let Some(name) = system_conflict(&c) {
            row["result"] = json!("system");
            row["name"] = json!(name);
        } else if slot == KEY && !wayland && !suspended {
            match c.to_shortcut() {
                Some(sc) if gs.register(sc).is_ok() => {
                    h.registered.lock().unwrap().insert(KEY.into(), sc);
                }
                _ => row["result"] = json!("taken"),
            }
        }
        seen.entry(c.spec()).or_insert(slot);
        fresh.push((slot.to_string(), row));
    }
    // every action gets its current row, "off" included (a cleared key must not keep showing its old one)
    *h.status.lock().unwrap() = fresh.into_iter().collect();
    let _ = app.emit("hotkeys://changed", json!(rows));
    rows
}

/// The key that cancels while Blurt has the screen (the countdown, the pen): Esc; None where the desktop gives none, and
/// then nothing says there is one.
pub fn esc_name() -> Option<String> {
    #[cfg(target_os = "linux")]
    if is_wayland() {
        return portal::esc::name();
    }
    Some("Esc".into())
}

/// Settings has something to say about Esc: it cancels, or GNOME can be asked for it.
pub fn esc_offered() -> bool {
    #[cfg(target_os = "linux")]
    if is_wayland() {
        return portal::esc::name().is_some() || portal::esc::offered();
    }
    true
}

/// Esc leaves the picker while this lives, also where GNOME left the keyboard with the app in front (Wayland; elsewhere the
/// picker has the keyboard).
pub struct PickerEsc(#[allow(dead_code)] AppHandle);

pub fn picker_esc(app: &AppHandle) -> PickerEsc {
    if is_wayland() {
        transient(app, "pickeresc", Some("Escape"));
    }
    PickerEsc(app.clone())
}

impl Drop for PickerEsc {
    fn drop(&mut self) {
        if is_wayland() {
            transient(&self.0, "pickeresc", None);
        }
    }
}

/// A key held for a moment, outside the user's shortcuts (the recording pen's Esc while it is latched, the countdown's):
/// registered under `action` (dispatched like any hotkey) until called again with None. A re-`apply` drops it.
pub fn transient(app: &AppHandle, action: &'static str, key: Option<&str>) {
    #[cfg(target_os = "linux")]
    if is_wayland() {
        return portal::esc::hold(app, action, key.is_some());
    }
    let h = app.state::<Hotkeys>();
    let gs = app.global_shortcut();
    // never hold `registered` across a plugin call: those wait on the main thread, whose hotkey handler reads it
    let old = h.registered.lock().unwrap().remove(action);
    if let Some(old) = old {
        let _ = gs.unregister(old);
    }
    if let Some(sc) = key.and_then(|k| Code::from_str(k).ok()).map(|c| Shortcut::new(None, c)) {
        if gs.register(sc).is_ok() {
            h.registered.lock().unwrap().insert(action.to_string(), sc);
        }
    }
}

/// A shortcut field in Settings starts (`on`) or stops recording keys. While it records, Blurt's own global hotkeys
/// stand down, so pressing the key another action holds reaches the field (and the "Swap with …?" question) instead
/// of firing it — the Mac's HotkeySettings. A field that never says it stopped (a crash, a reload) is resumed when
/// the main window loses the keyboard or after a minute.
pub fn suspend(app: &AppHandle, on: bool) {
    let h = app.state::<Hotkeys>();
    if h.suspended.swap(on, Ordering::SeqCst) == on {
        return;
    }
    let g = h.suspend_gen.fetch_add(1, Ordering::SeqCst) + 1;
    #[cfg(target_os = "linux")]
    if is_wayland() {
        portal::suspend(on);
    }
    apply(app, None);
    if on {
        let app = app.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_secs(60));
            if app.state::<Hotkeys>().suspend_gen.load(Ordering::SeqCst) == g {
                suspend(&app, false);
            }
        });
    }
}

pub fn suspended(app: &AppHandle) -> bool {
    app.state::<Hotkeys>().suspended.load(Ordering::SeqCst)
}

/// Every key back to its default in one write (Settings' Restore Defaults; the Mac's `restoreDefaults()`): set one
/// at a time, a swapped pair refuses each other's default as a duplicate.
pub fn reset(app: &AppHandle) -> Result<Vec<Value>, String> {
    #[cfg(target_os = "linux")]
    if with_portal(app) {
        let defaults = from_config(&json!({}));
        let off = crate::capabilities::disabled_hotkeys(&crate::capabilities::off_now(), false);
        let moved: Vec<(String, Option<Combo>)> = defaults
            .into_iter()
            .filter(|(a, c)| *a != "pen" && !off.contains(a) && portal::label(a).as_deref().and_then(parse) != *c)
            .map(|(a, c)| (a.to_string(), c))
            .collect();
        let mut saved = Ok(());
        if !moved.is_empty() && portal::change(moved, || saved = forget_keys()) != portal::Answer::Bound {
            return Ok(rows(app));
        }
        saved?;
    }
    forget_keys()?;
    Ok(apply(app, None))
}

fn forget_keys() -> Result<(), String> {
    if settings::read_config().pointer("/record/hotkeys").is_some() {
        settings::merge(json!({"record": {"hotkeys": null}}))?;
    }
    Ok(())
}

/// Dictation's two keys as they stand: {"key", "cancel"}, null where it isn't a combination (Settings → Dictation says a
/// clash written into the config by hand under its row).
pub fn dictation_rows(app: &AppHandle) -> Value {
    let h = app.state::<Hotkeys>();
    let st = h.status.lock().unwrap();
    json!({"key": st.get(KEY), "cancel": st.get(CANCEL)})
}

pub fn rows(app: &AppHandle) -> Vec<Value> {
    let h = app.state::<Hotkeys>();
    let st = h.status.lock().unwrap();
    ACTIONS.iter().filter_map(|a| st.get(*a).cloned()).collect()
}

/// shortcut_set(action, combo) → HotkeyResult. A combo that is a duplicate / system / taken isn't saved (nor, for
/// dictation, one every app uses: "common"). `action`: one of ACTIONS, or dictation's `KEY` / `CANCEL` ("off" there: back to its default, dictation is never left without a key).
pub fn set(app: &AppHandle, action: &str, combo: &str) -> Value {
    let dictation = match action {
        KEY => Some("key"),
        CANCEL => Some("cancel_key"),
        _ => None,
    };
    if dictation.is_none() && !ACTIONS.contains(&action) {
        return json!({"result": "invalid", "error": format!("unknown action {action}")});
    }
    let off = ["off", "none", "disabled", "-", ""].contains(&combo.trim().to_lowercase().as_str());
    let parsed = if off { None } else { parse(combo) };
    if !off && parsed.is_none() {
        return json!({"result": "invalid", "error": "needs Ctrl, Alt or Win/Super plus a key (F-keys may stand alone)"});
    }
    #[cfg(target_os = "linux")]
    if with_portal(app) && !off && action != CANCEL {
        return set_with_portal(app, action, parsed.unwrap());
    }
    if let Some(c) = &parsed {
        let cfg = settings::read_config();
        if let Some(a) = owner(&cfg, c, action) {
            return json!({"result": "duplicate", "action": a, "spec": c.spec(), "label": c.label()});
        }
        if let Some(name) = dictation.and_then(|_| common(c)) {
            return json!({"result": "common", "name": name, "spec": c.spec(), "label": c.label()});
        }
        if let Some(name) = system_conflict(c) {
            return json!({"result": "system", "name": name, "spec": c.spec(), "label": c.label()});
        }
        // probe: can we register it? (skip when it's what we already hold for this action; the cancel key never is)
        if !is_wayland() && action != CANCEL {
            let gs = app.global_shortcut();
            let held = app.state::<Hotkeys>().registered.lock().unwrap().get(action).copied();
            if let Some(sc) = c.to_shortcut() {
                if held.map(|h| h.id()) != Some(sc.id()) {
                    if gs.register(sc).is_err() {
                        return json!({"result": "taken", "spec": c.spec(), "label": c.label()});
                    }
                    let _ = gs.unregister(sc);
                }
            }
        }
    }
    let spec = parsed.as_ref().map_or("off".to_string(), Combo::spec);
    if let Some(k) = dictation {
        if let Err(e) = crate::dictation::commands::set_dictation(k, parsed.as_ref().map_or(Value::Null, |c| json!(c.spec()))) {
            return json!({"result": "invalid", "error": e});
        }
        apply(app, None);
        return json!({"result": "ok", "spec": spec, "label": parsed.as_ref().map(Combo::label).unwrap_or_default()});
    }
    // record.hotkeys is replaced as a whole by the merge rule: carry the other actions over
    let mut hk = settings::read_config().pointer("/record/hotkeys").and_then(Value::as_object).cloned().unwrap_or_default();
    hk.insert(action.to_string(), json!(spec));
    if let Err(e) = settings::merge(json!({"record": {"hotkeys": hk}})) {
        return json!({"result": "invalid", "error": e});
    }
    let rows = apply(app, None);
    let row = rows.into_iter().find(|r| r["action"] == action).unwrap_or(json!({}));
    let mut out = json!({"result": "ok", "spec": spec, "label": parsed.as_ref().map(Combo::label).unwrap_or_default()});
    if is_wayland() && *app.state::<Hotkeys>().mode.lock().unwrap() == "manual" {
        out["hint_url"] = json!(wayland_url(action));
    }
    out["row"] = row;
    out
}

/// GNOME (or KDE) holds the shortcuts and answers for them.
#[cfg(target_os = "linux")]
fn with_portal(app: &AppHandle) -> bool {
    is_wayland() && *app.state::<Hotkeys>().mode.lock().unwrap() == "portal"
}

/// A key set while GNOME holds the shortcuts: it is asked, its dialog over Blurt's window, and what it answers is kept
/// ("declined": the user said Cancel there, the old key is still the one that works).
#[cfg(target_os = "linux")]
fn set_with_portal(app: &AppHandle, action: &str, c: Combo) -> Value {
    let a = if action == KEY { portal::DICTATE } else { action };
    if let Some(name) = system_conflict(&c) {
        return json!({"result": "system", "name": name, "spec": c.spec(), "label": c.label()});
    }
    if let Some(name) = common(&c).filter(|_| action == KEY) {
        return json!({"result": "common", "name": name, "spec": c.spec(), "label": c.label()});
    }
    if let Some(o) = portal::holder(&c, a) {
        let o = if o == portal::DICTATE { KEY.to_string() } else { o };
        // "action" offers a swap, "of" only says who has it: Menu and the like can't be handed over
        let who = if given_by_gnome(a) { "of" } else { "action" };
        return json!({"result": "duplicate", who: o, "spec": c.spec(), "label": c.label()});
    }
    // (GNOME's dialog lets the user take other keys than these)
    let now = || {
        let label = portal::label(a).unwrap_or_default();
        (parse(&label).unwrap_or_else(|| c.clone()).spec(), label)
    };
    if portal::label(a).as_deref().and_then(parse).as_ref() == Some(&c) {
        keep_keys(&[(action, c.spec())]);
    } else {
        match portal::change(vec![(a.to_string(), Some(c.clone()))], || keep_keys(&[(action, now().0)])) {
            portal::Answer::Bound => {}
            portal::Answer::Refused => return json!({"result": "declined", "spec": c.spec(), "label": c.label()}),
            portal::Answer::Failed => return json!({"result": "taken", "spec": c.spec(), "label": c.label()}),
        }
    }
    let (spec, label) = now();
    apply(app, None);
    json!({"result": "ok", "spec": spec, "label": label})
}

/// It has a key Blurt can't propose for another action (Menu, Print, …: picked in GNOME's dialog, or suggested as is).
#[cfg(target_os = "linux")]
fn given_by_gnome(action: &str) -> bool {
    portal::label(action).is_some_and(|l| !l.is_empty() && parse(&l).is_none())
}

/// Swap with the action that has `combo`: both keys in one question.
#[cfg(target_os = "linux")]
pub fn swap(app: &AppHandle, action: &str, combo: &str, other: &str) -> Value {
    let Some(c) = parse(combo).filter(|_| with_portal(app)) else { return json!({"result": "invalid"}) };
    let id = |a: &str| if a == KEY { portal::DICTATE.to_string() } else { a.to_string() };
    if given_by_gnome(&id(action)) {
        return json!({"result": "invalid"});
    }
    let mine = portal::label(&id(action)).as_deref().and_then(parse);
    let save = || keep_keys(&[(action, c.spec()), (other, mine.clone().map_or("off".into(), |m| m.spec()))]);
    match portal::change(vec![(id(action), Some(c.clone())), (id(other), mine.clone())], save) {
        portal::Answer::Bound => {
            apply(app, None);
            json!({"result": "ok"})
        }
        _ => json!({"result": "declined"}),
    }
}

/// The keys into the config, so they are proposed again if GNOME ever forgets them (dictation's is GNOME's alone).
#[cfg(target_os = "linux")]
fn keep_keys(keys: &[(&str, String)]) {
    let mut hk = settings::read_config().pointer("/record/hotkeys").and_then(Value::as_object).cloned().unwrap_or_default();
    for (a, s) in keys.iter().filter(|(a, _)| *a != KEY) {
        hk.insert(a.to_string(), json!(s));
    }
    if let Err(e) = settings::merge(json!({"record": {"hotkeys": hk}})) {
        eprintln!("blurt: shortcuts: {e}");
    }
}

/// Wayland without the portal: the deep link a system shortcut can run instead (`blurt <url>`); the settings page
/// words the hint in the UI language.
pub fn wayland_url(action: &str) -> &'static str {
    match action {
        "menu" => "blurt://open",
        "snap" => "blurt://snap",
        "pause" => "blurt://pause",
        "stop" => "blurt://stop",
        "marker" => "blurt://marker",
        "voice" => "blurt://voice",
        "project" => "blurt://project",
        "edit" => "blurt://edit",
        _ => "blurt://record",
    }
}

pub fn fire(app: &AppHandle, action: &str) {
    if crate::onboarding::takes(app, action) {
        return; // the setup assistant's keyboard is in front: it says what the key does
    }
    crate::dispatch(app, action);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn spec(s: &str) -> Option<String> {
        parse(s).map(|c| c.spec())
    }

    #[test]
    fn grammar_matches_common_py() {
        assert_eq!(spec("opt+shift+R").as_deref(), Some("opt+shift+R"));
        assert_eq!(spec("⌥⇧R").as_deref(), Some("opt+shift+R"));
        assert_eq!(spec("Alt+Shift+r").as_deref(), Some("opt+shift+R"));
        assert_eq!(spec("shift+ctrl+F5").as_deref(), Some("ctrl+shift+F5"));
        assert_eq!(spec("F9").as_deref(), Some("F9"));
        assert_eq!(spec("Win+Space").as_deref(), Some("cmd+Space"));
        assert_eq!(spec("shift+R"), None); // shift alone steals typing
        assert_eq!(spec("R"), None);
        assert_eq!(spec("off"), None);
        assert_eq!(spec("alt+R+T"), None);
        assert_eq!(spec("alt+F21"), None);
    }

    #[test]
    fn gnome_triggers_read_as_keys() {
        assert_eq!(super::pretty_trigger("Press <Shift><Alt>c"), "Alt+Shift+C");
        assert_eq!(super::pretty_trigger("按 <Shift><Alt>c"), "Alt+Shift+C");
        assert_eq!(super::pretty_trigger("<Shift><Alt>c drücken"), "Alt+Shift+C");
        assert_eq!(super::pretty_trigger("Menu drücken"), "Menu");
        assert_eq!(super::pretty_trigger("Press <Alt>a or <Alt>b"), "Alt+A");
        assert_eq!(super::pretty_trigger("Press Escape"), "Esc");
        assert_eq!(super::pretty_trigger(""), "");
        assert_eq!(super::pretty_trigger("<Control><Alt>space"), "Ctrl+Alt+Space");
        assert_eq!(super::pretty_trigger("Press <Control><Alt>slash"), "Ctrl+Alt+/");
        assert_eq!(super::pretty_trigger("Menu"), "Menu");
        assert_eq!(super::pretty_trigger("Press <Primary>t"), "Ctrl+T");
        assert_eq!(super::pretty_trigger("<odd"), "<odd");
    }

    #[test]
    fn the_dictation_key_has_no_name_until_gnome_bound_one() {
        assert_eq!(super::dictate_label(), None);
        *super::DICTATE_LABEL.lock().unwrap() = Some(super::pretty_trigger("<Control><Alt>space"));
        assert_eq!(super::dictate_label().as_deref(), Some("Ctrl+Alt+Space"));
        *super::DICTATE_LABEL.lock().unwrap() = Some(super::pretty_trigger("")); // bound without a key
        assert_eq!(super::dictate_label(), None);
        *super::DICTATE_LABEL.lock().unwrap() = None;
    }

    #[test]
    fn labels_and_shortcuts() {
        let c = parse("ctrl+alt+shift+Left").unwrap();
        assert!(c.to_shortcut().is_some());
        assert!(parse("alt+shift+-").unwrap().to_shortcut().is_some());
        assert!(parse("alt+F12").unwrap().to_shortcut().is_some());
        assert_eq!(parse("alt+shift+R").unwrap().xdg_trigger(), "ALT+SHIFT+r");
        assert_eq!(parse("ctrl+alt+space").unwrap().xdg_trigger(), "CTRL+ALT+space");
        assert_eq!(parse("alt+shift+/").unwrap().xdg_trigger(), "ALT+SHIFT+slash");
        assert_eq!(parse("ctrl+F9").unwrap().xdg_trigger(), "CTRL+F9");
        if !cfg!(target_os = "macos") {
            assert_eq!(parse("opt+shift+R").unwrap().label(), "Alt+Shift+R");
        }
    }

    #[test]
    fn config_defaults_and_off() {
        let cfg = json!({"record": {"hotkeys": {"snap": "off", "pause": "ctrl+alt+P", "stop": "garbage"}}});
        let m: HashMap<_, _> = from_config(&cfg).into_iter().collect();
        assert_eq!(m["record"].as_ref().unwrap().spec(), "opt+shift+R");
        assert!(m["snap"].is_none());
        assert_eq!(m["pause"].as_ref().unwrap().spec(), "ctrl+opt+P");
        assert_eq!(m["stop"].as_ref().unwrap().spec(), "opt+shift+S");
    }

    #[test]
    fn dictations_keys_are_among_the_actions() {
        let cfg = json!({"record": {"dictation": {"key": "ctrl+Space", "cancel_key": "F6"}, "hotkeys": {"snap": "opt+A"}}});
        let c = |s: &str| parse(s).unwrap();
        assert_eq!(owner(&cfg, &c("opt+A"), CANCEL), Some("snap"));
        assert_eq!(owner(&cfg, &c("F6"), "snap"), Some(CANCEL));
        assert_eq!(owner(&cfg, &c("F6"), CANCEL), None);
        #[cfg(not(target_os = "linux"))]
        assert_eq!(owner(&cfg, &c("ctrl+Space"), "voice"), Some(KEY));
        // off: they are nobody's; a modifier alone and Esc never are
        let off = json!({"record": {"dictation": {"enabled": false, "key": "ctrl+Space", "cancel_key": "F6"}}});
        assert!(dictation_slots(&off).is_empty());
        assert!(dictation_slots(&json!({"record": {"dictation": {"key": "right_control", "cancel_key": "ctrl_esc"}}})).is_empty());
    }

    #[test]
    fn what_every_app_uses_is_not_dictations() {
        assert_eq!(common(&parse("ctrl+C").unwrap()), Some("copy"));
        assert_eq!(common(&parse("ctrl+shift+C").unwrap()), None);
        assert_eq!(common(&parse("ctrl+Space").unwrap()), None);
        assert_eq!(common(&parse("F5").unwrap()), None);
    }
}
