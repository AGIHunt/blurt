//! The shortcuts on Wayland: the desktop holds them for us (xdg-desktop-portal's GlobalShortcuts, GNOME 48+ and KDE).
//! GNOME asks the user once, "Add Keyboard Shortcuts", and what it answers is what works: the rows in Settings, Home's keys
//! and the key names in the island come from there, never from the config (docs/design/linux-port.md §The shortcuts).
//!
//! One task owns the session: a session binds once, so every change closes it and binds a new one (GNOME gives no key to two
//! sessions). What was accepted, and under which id, is in `ledger.rs`. Esc has a session and an app id of its own (`esc`).

use std::collections::{BTreeMap, BTreeSet};
use std::sync::atomic::{AtomicBool, Ordering::SeqCst};
use std::sync::{mpsc, Mutex, OnceLock};
use std::time::Duration;

use ashpd::desktop::global_shortcuts::{BindShortcutsOptions, GlobalShortcuts, ListShortcutsOptions, NewShortcut, Shortcut};
use ashpd::desktop::{CreateSessionOptions, ResponseError, Session};
use ashpd::WindowIdentifier;
use futures_util::StreamExt;
use tauri::{AppHandle, Manager};
use tokio::sync::mpsc::{unbounded_channel, UnboundedReceiver, UnboundedSender};

use super::ledger::{action_of, Ask, Ledger};
use super::{fire, from_config, parse, pretty_trigger, Combo, Hotkeys};
use crate::l10n;

/// The dictation key's name among the shortcuts: bound only where no keyboard can be read directly (keys_linux.rs).
pub const DICTATE: &str = "dictate";
const APP_ID: &str = "dev.blurt.desktop";

/// action → the keys GNOME has for it ("Alt+Shift+A"; "" where it has none). Not here: it isn't GNOME's.
static BOUND: Mutex<BTreeMap<String, String>> = Mutex::new(BTreeMap::new());
/// the actions the last bind was for (config and capabilities then)
static WANTED: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());
static LEDGER: Mutex<Option<Ledger>> = Mutex::new(None);
/// keys GNOME is asked about, or has said yes to, that the config doesn't have yet ([`change`])
static PENDING: Mutex<Vec<(String, Option<Combo>)>> = Mutex::new(vec![]);
static TX: OnceLock<UnboundedSender<Cmd>> = OnceLock::new();

enum Cmd {
    Bind { ask: Ask, keys: Vec<(String, Option<Combo>)>, reply: Option<mpsc::Sender<Answer>> },
    /// a shortcut field records: the keys must reach it
    Suspend(bool),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Answer {
    Bound,
    /// the user said Cancel
    Refused,
    /// no portal, or it failed
    Failed,
}

// ------------------------------------------------------------------ the record

fn ledger_path() -> std::path::PathBuf {
    crate::paths::blurt_home().join("portal").join("shortcuts.json")
}

fn ledger() -> Ledger {
    LEDGER
        .lock()
        .unwrap()
        .get_or_insert_with(|| std::fs::read_to_string(ledger_path()).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default())
        .clone()
}

fn keep(l: Ledger) {
    let p = ledger_path();
    if let Some(d) = p.parent() {
        let _ = std::fs::create_dir_all(d);
    }
    if let Ok(s) = serde_json::to_string_pretty(&l) {
        let _ = std::fs::write(&p, s);
    }
    *LEDGER.lock().unwrap() = Some(l);
}

// ------------------------------------------------------------------ what the rest of the app reads

/// The keys GNOME has for `action`: None: the shortcut isn't added; "": it is, without a key.
pub fn label(action: &str) -> Option<String> {
    BOUND.lock().unwrap().get(action).cloned()
}

/// Who has these keys now, other than `except`.
pub fn holder(c: &Combo, except: &str) -> Option<String> {
    BOUND.lock().unwrap().iter().find(|(a, l)| *a != except && parse(l).as_ref() == Some(c)).map(|(a, _)| a.clone())
}

/// Tells the portals which app this is (a host app has no Flatpak id): before any other portal call on the
/// connection, or the dialogs can't name Blurt and GNOME's shortcuts have no app to file under. Once per process.
pub async fn register_host_app() {
    static DONE: tokio::sync::OnceCell<()> = tokio::sync::OnceCell::const_new();
    DONE.get_or_init(|| async {
        if let Ok(id) = ashpd::AppID::try_from(APP_ID) {
            if let Err(e) = ashpd::register_host_app(id).await {
                eprintln!("blurt: portal registry: {e}");
            }
        }
    })
    .await;
}

// ------------------------------------------------------------------ what it is told

/// The shortcuts wanted now: the config's, less a turned-off capability's (its keys go back to the other apps) and the
/// pen's (it is a recording's only, and Wayland has no key for a while but Esc).
fn wanted() -> Vec<(String, Option<Combo>)> {
    let cfg = crate::settings::read_config();
    let off = crate::capabilities::off(&cfg);
    let disabled = crate::capabilities::disabled_hotkeys(&off, false);
    let mut v: Vec<(String, Option<Combo>)> = from_config(&cfg)
        .into_iter()
        .filter(|(a, c)| *a != "pen" && c.is_some() && !disabled.contains(a))
        .map(|(a, c)| (a.to_string(), c))
        .collect();
    #[cfg(dict)]
    if !crate::dictation::keys::evdev_available() && !off.contains(&crate::capabilities::Capability::Dictation) {
        v.push((DICTATE.into(), None));
    }
    overlay(v, &PENDING.lock().unwrap())
}

/// The config's shortcuts with the ones on their way into it: without them, what follows GNOME's yes (`follow`) saw a
/// removed shortcut's new key as not wanted, and GNOME forgot it again.
fn overlay(mut v: Vec<(String, Option<Combo>)>, pending: &[(String, Option<Combo>)]) -> Vec<(String, Option<Combo>)> {
    for (a, c) in pending {
        match v.iter_mut().find(|(x, _)| x == a) {
            Some(w) => w.1 = c.clone(),
            None => v.push((a.clone(), c.clone())),
        }
    }
    v
}

/// Called whenever the config, a capability or a recording changed (hotkeys.rs `apply_here`): the first call starts the
/// task, later ones only do something when other shortcuts are wanted than before.
pub fn follow(app: &AppHandle) {
    let Some(tx) = TX.get() else {
        let (tx, rx) = unbounded_channel();
        if TX.set(tx).is_err() {
            return;
        }
        *WANTED.lock().unwrap() = wanted().into_iter().map(|(a, _)| a).collect();
        tauri::async_runtime::spawn(run(app.clone(), rx));
        return;
    };
    // (the setup assistant turns features on and off: one question at its end, not one a click)
    if crate::onboarding::needed() {
        return;
    }
    let now: BTreeSet<String> = wanted().into_iter().map(|(a, _)| a).collect();
    let ask = {
        let mut was = WANTED.lock().unwrap();
        if *was == now {
            return;
        }
        // turned on: GNOME forgot its keys, so it asks about them now
        let new: Vec<String> = now.difference(&was).cloned().collect();
        *was = now;
        if new.is_empty() { Ask::Nothing } else { Ask::These(new) }
    };
    let _ = tx.send(Cmd::Bind { ask, keys: vec![], reply: None });
}

pub fn suspend(on: bool) {
    if let Some(tx) = TX.get() {
        let _ = tx.send(Cmd::Suspend(on));
    }
}

/// Asks GNOME for these keys and waits for the user's answer (its dialog is over Blurt's window); on a yes `save` puts them
/// into the config. Never on the main thread.
pub fn change(keys: Vec<(String, Option<Combo>)>, save: impl FnOnce()) -> Answer {
    *PENDING.lock().unwrap() = keys.clone();
    let answer = ask_for(keys);
    if answer == Answer::Bound {
        save();
    }
    PENDING.lock().unwrap().clear();
    answer
}

fn ask_for(keys: Vec<(String, Option<Combo>)>) -> Answer {
    let ask = if keys.is_empty() { Ask::All } else { Ask::These(keys.iter().map(|(a, _)| a.clone()).collect()) };
    let (tx, rx) = mpsc::channel();
    let Some(t) = TX.get() else { return Answer::Failed };
    // (a command waits here on one of the runtime's own threads, where the task just woken would wait behind it for ever)
    tokio::task::block_in_place(|| match t.send(Cmd::Bind { ask, keys, reply: Some(tx) }) {
        Ok(()) => rx.recv().unwrap_or(Answer::Failed),
        Err(_) => Answer::Failed,
    })
}

// ------------------------------------------------------------------ the task

/// GNOME's dialog comes over this window: without one it opens behind the window in front (focus-stealing prevention).
/// Blurt's own when it shows, else the island (always on top).
async fn parent(app: &AppHandle) -> Option<WindowIdentifier> {
    let shown = app.get_webview_window("main").is_some_and(|w| w.is_visible().unwrap_or(false) && !w.is_minimized().unwrap_or(false));
    let label = if shown { "main" } else { "blurt-overlay-island" };
    let app = app.clone();
    let xid = tokio::task::spawn_blocking(move || crate::mainwin::x11_id_off_main(&app, label)).await.ok()??;
    Some(WindowIdentifier::from_xid(xid as std::os::raw::c_ulong))
}

/// Blurt's window is up within a few seconds, or this is a start that shows none (at login; a first run always shows it).
async fn window_comes(app: &AppHandle, first: bool) -> bool {
    for _ in 0..if first { 100 } else { 30 } {
        if app.get_webview_window("main").is_some_and(|w| w.is_visible().unwrap_or(false)) {
            return true;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    false
}

fn labels(shortcuts: &[Shortcut]) -> Vec<(String, String)> {
    shortcuts.iter().map(|s| (s.id().to_string(), pretty_trigger(s.trigger_description()))).collect()
}

/// Ok(None): the user said Cancel.
async fn bind_once(
    gs: &GlobalShortcuts,
    new: &[NewShortcut],
    parent: Option<&WindowIdentifier>,
) -> Result<Option<(Session<GlobalShortcuts>, Vec<(String, String)>)>, ashpd::Error> {
    let session = gs.create_session(CreateSessionOptions::default()).await?;
    let request = gs.bind_shortcuts(&session, new, parent, BindShortcutsOptions::default()).await?;
    let got = match request.response() {
        Ok(bound) => labels(bound.shortcuts()),
        Err(ashpd::Error::Response(ResponseError::Cancelled)) => vec![],
        // xdg-desktop-portal-gnome 48.0 leaves `response` uninitialized on a successful bind, so GNOME answers 2
        // ("other") with the shortcuts in the payload. ashpd discards the payload on any code but 0 — reading it back is
        // the only way to tell that bind worked and to show its keys. Treating 2 as fatal here made every global shortcut
        // (Copy, Translate, …) silently do nothing on GNOME 48. Cancel is a 2 as well, with nothing to read.
        Err(ashpd::Error::Response(ResponseError::Other)) => {
            labels(gs.list_shortcuts(&session, ListShortcutsOptions::default()).await?.response()?.shortcuts())
        }
        Err(e) => return Err(e),
    };
    if got.is_empty() {
        let _ = session.close().await;
        return Ok(None);
    }
    Ok(Some((session, got)))
}

struct Keeper {
    app: AppHandle,
    gs: GlobalShortcuts,
    session: Option<Session<GlobalShortcuts>>,
    /// the shortcuts of the last answer are given back while a field records
    suspended: bool,
}

impl Keeper {
    async fn close(&mut self) {
        if let Some(s) = self.session.take() {
            let _ = s.close().await;
        }
        HELD.lock().unwrap().clear();
        // held to talk: its release won't come any more
        #[cfg(dict)]
        crate::dictation::keys::portal_key(false);
    }

    async fn bind(&mut self, ask: Ask, keys: &[(String, Option<Combo>)]) -> Answer {
        self.close().await;
        self.suspended = false;
        let was = ledger();
        let mut led = was.clone();
        let want = overlay(wanted(), keys);
        for (a, _) in keys {
            led.renew(a);
        }
        *WANTED.lock().unwrap() = want.iter().map(|(a, _)| a.clone()).collect();
        let names: Vec<&str> = want.iter().map(|(a, _)| a.as_str()).collect();
        let asked = led.request(&names, &ask);
        if asked.is_empty() {
            self.holds(vec![]);
            return Answer::Refused;
        }
        let new: Vec<NewShortcut> = want
            .iter()
            .filter(|(a, _)| asked.contains(&a.as_str()))
            .map(|(a, c)| {
                let trigger = c.as_ref().map(Combo::xdg_trigger).or_else(|| default_trigger(a));
                NewShortcut::new(led.id(a), name(a)).preferred_trigger(trigger.as_deref())
            })
            .collect();
        let over = parent(&self.app).await;
        trace(&format!("over a window: {}, {} asked", over.is_some(), new.len()));
        match bind_once(&self.gs, &new, over.as_ref()).await {
            Ok(Some((session, got))) => {
                self.session = Some(session);
                led.bound(got.iter().map(|(id, _)| id.as_str()));
                led.esc = ledger().esc;
                keep(led);
                self.holds(got);
                Answer::Bound
            }
            Ok(None) => {
                let mut back = Ledger::denied(&was, &asked);
                back.esc = ledger().esc;
                keep(back);
                // what there was before is held again: GNOME knows it, and doesn't ask
                if ask != Ask::Nothing {
                    Box::pin(self.bind(Ask::Nothing, &[])).await;
                } else {
                    // it had forgotten them (its settings were reset)
                    self.holds(vec![]);
                }
                Answer::Refused
            }
            Err(e) => {
                eprintln!("blurt: global shortcuts portal: {e}");
                self.holds(vec![]);
                Answer::Failed
            }
        }
    }

    fn holds(&self, got: Vec<(String, String)>) {
        *BOUND.lock().unwrap() = got.into_iter().map(|(id, l)| (action_of(&id).to_string(), l)).collect();
        self.tell("portal");
    }

    /// The rows are worked out again (hotkeys.rs), and everyone who shows a key hears of it.
    fn tell(&self, mode: &str) {
        *self.app.state::<Hotkeys>().mode.lock().unwrap() = mode.into();
        *super::DICTATE_LABEL.lock().unwrap() = label(DICTATE);
        let app = self.app.clone();
        std::thread::spawn(move || super::apply(&app, None));
    }
}

/// The steps, in the log of a run with BLURT_DEBUG_KEYS.
fn trace(step: &str) {
    if std::env::var_os("BLURT_DEBUG_KEYS").is_some() {
        eprintln!("shortcuts: {step}");
    }
}

async fn run(app: AppHandle, mut rx: UnboundedReceiver<Cmd>) {
    trace("start");
    register_host_app().await;
    trace("registered");
    let first = crate::onboarding::needed();
    let up = async {
        let gs = GlobalShortcuts::new().await?;
        let (on, off, moved) = (gs.receive_activated().await?, gs.receive_deactivated().await?, gs.receive_shortcuts_changed().await?);
        Ok::<_, ashpd::Error>((gs, on, off, moved))
    };
    let (gs, on, off, moved) = match up.await {
        Ok(x) => x,
        Err(e) => {
            eprintln!("blurt: global shortcuts portal: {e}");
            *app.state::<Hotkeys>().mode.lock().unwrap() = "manual".into();
            let a = app.clone();
            std::thread::spawn(move || super::apply(&a, None));
            // nobody waits for an answer that can't come
            while let Some(c) = rx.recv().await {
                if let Cmd::Bind { reply: Some(r), .. } = c {
                    let _ = r.send(Answer::Failed);
                }
            }
            return;
        }
    };
    let (mut on, mut off, mut moved) = (Box::pin(on), Box::pin(off), Box::pin(moved));
    let mut k = Keeper { app: app.clone(), gs, session: None, suspended: false };
    // nothing known yet (a first start, or the first with this file): everything is named, GNOME asks if it must. Later a
    // start without a window asks nothing, the question would come over whatever is being done
    let known = ledger_path().is_file();
    // the question comes over the window: asked before there is one, GNOME put it behind the app in front
    let seen = window_comes(&app, first).await;
    let ask = if seen || !known { Ask::Launch } else { Ask::Nothing };
    trace(&format!("bind: {ask:?}"));
    let answer = k.bind(ask, &[]).await;
    trace(&format!("answer: {answer:?}"));
    if answer == Answer::Failed {
        k.tell("manual");
    }
    // Esc's own question, once: on a first start, and on the first with this version for whoever has the others already
    if seen && answer == Answer::Bound && ledger().esc.is_none() {
        ask_esc_beside(&app);
    }
    let a = app.clone();
    std::thread::spawn(move || super::apply(&a, None));
    loop {
        tokio::select! {
            Some(c) = rx.recv() => match c {
                Cmd::Bind { ask, keys, reply } => {
                    let r = k.bind(ask.clone(), &keys).await;
                    // the user is at it: Esc is asked about in the same go
                    if ask == Ask::All && r == Answer::Bound {
                        ask_esc_beside(&app);
                    }
                    if let Some(t) = reply {
                        let _ = t.send(r);
                    }
                }
                Cmd::Suspend(true) => {
                    k.suspended = true;
                    k.close().await;
                }
                Cmd::Suspend(false) => {
                    if k.suspended {
                        k.bind(Ask::Nothing, &[]).await;
                    }
                }
            },
            Some(ev) = on.next() => activated(&app, ev.shortcut_id(), ev.timestamp()),
            Some(ev) = off.next() => released(ev.shortcut_id(), ev.timestamp()),
            // set another way in GNOME meanwhile
            Some(ev) = moved.next() => {
                let got = labels(ev.shortcuts());
                let now: BTreeMap<String, String> = got.iter().map(|(id, l)| (action_of(id).to_string(), l.clone())).collect();
                if k.session.is_some() && !got.is_empty() && *BOUND.lock().unwrap() != now {
                    k.holds(got);
                }
            }
            else => break,
        }
    }
}

// ------------------------------------------------------------------ a key pressed

/// shortcuts down now (the portal's auto-repeat sends Activated again and again while one is held)
static HELD: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());
/// each shortcut's last release, on the portal's clock
static RELEASED: Mutex<BTreeMap<String, Duration>> = Mutex::new(BTreeMap::new());

fn activated(app: &AppHandle, id: &str, at: Duration) {
    let a = action_of(id).to_string();
    // the two signals come on separate streams: a repeat sent just before the release can arrive after it — anything
    // not newer than the last release of that key is stale
    if RELEASED.lock().unwrap().get(&a).is_some_and(|t| at <= *t) {
        return;
    }
    if a == DICTATE {
        #[cfg(dict)]
        crate::dictation::keys::portal_key(true);
        return;
    }
    // held: the portal repeats Activated every 30 ms; one press is one action
    if !HELD.lock().unwrap().insert(a.clone()) {
        return;
    }
    let app2 = app.clone();
    let _ = app.run_on_main_thread(move || fire(&app2, &a));
}

/// One of the shortcuts is still held down. GNOME swallows its release: a window of Blurt's that takes the keyboard now sees the
/// key go down and never up, and types it on and on.
pub fn held() -> bool {
    !HELD.lock().unwrap().is_empty()
}

fn released(id: &str, at: Duration) {
    let a = action_of(id).to_string();
    HELD.lock().unwrap().remove(&a);
    #[cfg(dict)]
    if a == DICTATE {
        crate::dictation::keys::portal_key(false);
    } else if a == "edit" {
        // held to talk: letting go ends it
        crate::dictation::engine::edit_key(false);
    }
    RELEASED.lock().unwrap().insert(a, at);
}

// ------------------------------------------------------------------ names

fn default_trigger(action: &str) -> Option<String> {
    #[cfg(dict)]
    if action == DICTATE {
        return Some(crate::dictation::keys::portal_trigger().into());
    }
    let _ = action;
    None
}

/// What GNOME's dialog and its Settings call a shortcut, in the app's language. GNOME keeps the name it was accepted with.
fn name(action: &str) -> String {
    let key = format!("portal.{action}");
    let s = l10n::t(&key);
    // an action added later without a name here: its id, never another action's name
    if s == key { action.to_string() } else { s }
}

// ------------------------------------------------------------------ Esc

/// Esc for a while: a dictation, the countdown, the pen. A shortcut GNOME accepted is Blurt's for as long as its session is
/// open, and an app's list is all or nothing — so Esc is a second app's (`dev.blurt.desktop.cancel`, a hidden .desktop file),
/// on a connection of its own: opened when Esc means Cancel, closed right after (13 ms to open, measured 2026-12-27).
pub mod esc {
    use super::*;

    const APP_ID: &str = "dev.blurt.desktop.cancel";
    const ID: &str = "cancel";

    /// who has it now, the last one first
    static HOLDERS: Mutex<Vec<&'static str>> = Mutex::new(vec![]);
    static TX: OnceLock<UnboundedSender<Msg>> = OnceLock::new();
    static APP: OnceLock<AppHandle> = OnceLock::new();
    /// the last try failed (the portal restarted, …): nothing names Esc until one works again
    static FAILED: AtomicBool = AtomicBool::new(false);

    enum Msg {
        Hold(bool),
        Ask(Option<WindowIdentifier>, tokio::sync::oneshot::Sender<()>),
    }

    /// The key that cancels, as the lines name it; None: there is none, and nothing says there is.
    pub fn name() -> Option<String> {
        #[cfg(dict)]
        if crate::dictation::keys::mode() == "evdev" {
            return Some("Esc".into());
        }
        ledger().esc.filter(|l| !l.is_empty() && !FAILED.load(SeqCst))
    }

    /// GNOME can be asked: Blurt is installed as the package that has this app id's desktop file (the .deb).
    pub fn offered() -> bool {
        ["/usr/share", "/usr/local/share"].iter().any(|d| std::path::Path::new(d).join(format!("applications/{APP_ID}.desktop")).is_file())
    }

    /// `who` needs it, or not any more: a hotkey action (`countdownesc`, `penesc`, `pickeresc`, `textcardesc`), or "dictation" / "note".
    pub fn hold(app: &AppHandle, who: &'static str, on: bool) {
        let some = {
            let mut h = HOLDERS.lock().unwrap();
            if h.contains(&who) == on {
                return;
            }
            h.retain(|x| *x != who);
            if on {
                h.push(who);
            }
            !h.is_empty()
        };
        let _ = APP.set(app.clone());
        #[cfg(dict)]
        if crate::dictation::keys::mode() == "evdev" {
            return; // read off the keyboard: `pressed`
        }
        // (also after a failure: it is tried again each time it is needed)
        if ledger().esc.is_some_and(|l| !l.is_empty()) {
            let _ = sender(app).send(Msg::Hold(some));
        }
    }

    /// Esc was pressed (evdev: the dictation hears it by itself).
    pub fn pressed(reads: bool) {
        let Some(who) = HOLDERS.lock().unwrap().last().copied() else { return };
        let Some(app) = APP.get() else { return };
        if who == "dictation" || who == "note" {
            #[cfg(dict)]
            if !reads {
                crate::dictation::keys::portal_escape();
            }
            return;
        }
        let a = app.clone();
        let _ = app.run_on_main_thread(move || fire(&a, who));
    }

    /// GNOME's question about Esc, unless it was answered.
    pub async fn ask(app: &AppHandle, over: Option<WindowIdentifier>) {
        let (tx, rx) = tokio::sync::oneshot::channel();
        if sender(app).send(Msg::Ask(over, tx)).is_ok() {
            let _ = rx.await;
        }
    }

    fn sender(app: &AppHandle) -> &'static UnboundedSender<Msg> {
        TX.get_or_init(|| {
            let (tx, mut rx) = unbounded_channel();
            let _ = APP.set(app.clone());
            tauri::async_runtime::spawn(async move {
                // it failed: from the start again, the next time Esc is needed
                while let Some(m) = rx.recv().await {
                    if let Err(e) = run(m, &mut rx).await {
                        FAILED.store(true, SeqCst);
                        eprintln!("blurt: Esc through the portal: {e}");
                    }
                }
            });
            tx
        })
    }

    fn learned(l: String) {
        let mut led = ledger();
        if led.esc.as_ref() != Some(&l) {
            led.esc = Some(l);
            keep(led);
        }
    }

    async fn run(first: Msg, rx: &mut UnboundedReceiver<Msg>) -> Result<(), ashpd::Error> {
        let mut first = Some(first);
        let conn = zbus::Connection::session().await?;
        if let Ok(id) = ashpd::AppID::try_from(APP_ID) {
            ashpd::register_host_app_with_connection(conn.clone(), id).await?;
        }
        let gs = GlobalShortcuts::with_connection(conn).await?;
        let mut on = Box::pin(gs.receive_activated().await?);
        let mut session: Option<Session<GlobalShortcuts>> = None;
        let one = || [NewShortcut::new(ID, super::name(ID)).preferred_trigger("Escape")];
        loop {
            tokio::select! {
                Some(m) = async { match first.take() { Some(m) => Some(m), None => rx.recv().await } } => match m {
                    Msg::Hold(true) if session.is_none() => match bind_once(&gs, &one(), None).await? {
                        Some((s, got)) => {
                            FAILED.store(false, SeqCst);
                            learned(got.into_iter().next().map(|(_, l)| l).unwrap_or_default());
                            session = Some(s);
                        }
                        None => learned(String::new()),
                    },
                    Msg::Hold(true) => {}
                    Msg::Hold(false) => {
                        if let Some(s) = session.take() {
                            let _ = s.close().await;
                        }
                    }
                    Msg::Ask(over, done) => {
                        if session.is_none() {
                            match bind_once(&gs, &one(), over.as_ref()).await? {
                                Some((s, got)) => {
                                    FAILED.store(false, SeqCst);
                                    learned(got.into_iter().next().map(|(_, l)| l).unwrap_or_default());
                                    let _ = s.close().await;
                                }
                                None => learned(String::new()),
                            }
                        }
                        let _ = done.send(());
                    }
                },
                Some(_) = on.next() => pressed(false),
                else => return Ok(()),
            }
        }
    }
}

/// Esc's question, once the others are answered: where a keyboard can be read it needs none, and an app that isn't
/// installed as a package has no name to ask under.
async fn ask_esc(app: &AppHandle) {
    #[cfg(dict)]
    if crate::dictation::keys::evdev_available() {
        return;
    }
    if esc::name().is_some() || BOUND.lock().unwrap().is_empty() || !esc::offered() {
        return;
    }
    esc::ask(app, parent(app).await).await;
    // the lines and Settings that name it
    let _ = tauri::Emitter::emit(app, "hotkeys://changed", serde_json::json!(super::rows(app)));
}

/// …while the others work already: waited for in their task, no key was heard until it was answered, and then all at once.
fn ask_esc_beside(app: &AppHandle) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move { ask_esc(&app).await });
}

/// Add… in Settings and on Home: every shortcut that is missing, or only Esc. → whether they are there now. Never on the
/// main thread.
pub fn add(app: &AppHandle, esc_only: bool) -> bool {
    if esc_only {
        let (tx, rx) = mpsc::channel();
        let app = app.clone();
        tokio::task::block_in_place(|| {
            tauri::async_runtime::spawn(async move {
                ask_esc(&app).await;
                let _ = tx.send(());
            });
            let _ = rx.recv();
        });
        return esc::name().is_some();
    }
    change(vec![], || ()) == Answer::Bound
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_on_its_way_into_the_config_is_wanted() {
        let c = |s: &str| parse(s);
        // snap has no key in the config yet: GNOME has just said yes to one
        let v = overlay(vec![("record".into(), c("alt+shift+R"))], &[("snap".into(), c("alt+shift+K"))]);
        assert_eq!(v.iter().map(|(a, _)| a.as_str()).collect::<Vec<_>>(), ["record", "snap"]);
        // a changed one: the new key, once
        let v = overlay(vec![("snap".into(), c("alt+shift+A"))], &[("snap".into(), c("alt+shift+K"))]);
        assert_eq!(v, [("snap".to_string(), c("alt+shift+K"))]);
    }
}
