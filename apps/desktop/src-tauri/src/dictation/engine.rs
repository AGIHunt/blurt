//! Dictation on Windows (docs/design/dictation.md; the Mac's Dictation.swift + DictationTakes.swift): talk, and the
//! words are typed into whichever app has the focus. The rules are the Mac's BlurtCore ports (trigger.rs,
//! segmenter.rs, stitch.rs, paste_policy.rs, flow.rs, rehear.rs, apps.rs, context.rs); this acts on them.
//!
//!  • trigger: right Alt alone (or either Alt, right Ctrl, or a combination: hotkeys.rs), read by the low-level hook
//!    (keys_win.rs) and decided by trigger.rs — auto (a tap is hands-free, holding is push-to-talk), a double tap sends
//!    Return, Esc (or the key chosen for it) cancels, Shift double-tapped toggles Structured and Ctrl double-tapped
//!    Translate while it listens. The cancel key is Blurt's while a take listens (it never reaches the app in front); a key joining push-to-talk in its first second is a shortcut, cancelled quietly.
//!  • capture: the mic opens on the clean key-down (`Arm`), before the trigger decides, so the first syllable is kept;
//!    the warm speech server is started then too. The field around the cursor is read at the start (UI Automation,
//!    never a password field): polish gets it as context, the speech model the text before the cursor.
//!  • a hands-free take nobody stops (flow.rs `Runaway`): "Still listening" after 20 s without speech, its end after 3
//!    minutes without any, the clock counts down the last minute, and the 30-minute limit says so when it ends the take; the
//!    tap right after is its stop. A long take goes to the cloud model in parts while it is said (sections.rs).
//!  • text: segmenter.rs cuts the audio at pauses while the user talks and each finished piece is recognised as it
//!    completes, in order, by one worker; the pieces are heard again in windows of at most 20 s (rehear.rs) and the
//!    typed text comes from the windows. At key-up only the open window is left. A piece that failed sends the take
//!    down the safety path: the whole recording once more.
//!  • takes in flight: the stop frees the key at once; takes are typed in the order they were said. Still on its way
//!    3 s after the stop: "Still recognizing… Esc to cancel". Esc then stops it — never typed — with Undo on
//!    "Cancelled" for 5 s (its recording kept until then); Esc while it is polished types it as heard. The words are waited
//!    for, though never forever (`TakeDeadline`); polish is not: past the take's one limit (hurry.rs) what is there is typed.
//!  • recognition failed: the recording stays, a history row says why, and the island says it in the user's terms,
//!    with Retry (the whole recording heard again, then typed into the app in front).
//!  • insert (insert_win.rs, paste_policy.rs): clipboard → Ctrl+V into the app in front at paste time (also when the
//!    user switched apps meanwhile, as on the Mac since 2026-10-31) → the clipboard back once the field shows the text
//!    (UI Automation read back; 0.6 s / 1.5 s where it can't be read). One line says how it went (`DeliveredLine`):
//!    "Copied, not sent", "Pasted · Copy Again", the text kept with Copy when the focus isn't a field. Elevated windows
//!    (UIPI) get a copy; password fields nothing (held, with Copy).
//!  • saved info (saved.rs): a name said is typed as what is kept under it, put in last, on this computer; every text that
//!    goes to a service has the content taken out again.
//!  • after a take: the first takes' tips, and a notice when Typeless or Wispr Flow runs too (once a day per app, never
//!    over a listening take).
//!  • history: `$BLURT_HOME/dictation/history.jsonl` (the Mac's DictationEntry keys) and the take's wav in `audio/`.

mod edit;

use std::cell::Cell;
use std::collections::{HashMap, HashSet, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::atomic::Ordering::SeqCst;
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

use serde_json::{json, Value};
use tauri::{AppHandle, Manager};

use super::apps;
use super::context::Context;
use super::cue_eraser::{self, CueEraser};
use super::flow::{
    self, nothing_heard, toast_keys as keys, AsrFailure, Clash, ClashMoment, CopiedGuard, DeliveredLine, KeptText,
    Runaway, RunawayNotice, SendRule, SendVerdict, TakeDeadline, Tip,
};
use super::hurry::Hurry;
use super::insert::{self as ins, Front};
use super::keys::{self as keys_win, KeyEvent};
use super::machine::{Busy, Machine};
use super::mic::{self, Mic};
use super::paste_policy::{self, landing, send as send_policy, Decision, Situation};
use super::prefs::{Prefs, Style};
use super::rehear::{self, Planner, Window};
use super::saved;
use super::sections::{self, Laid, Section};
use super::segmenter::DictationSegmenter;
use super::server;
use super::stitch;
use super::trigger::{vk, ComboKey, DictationTrigger, Event, Key, Miss, Output};
use crate::{island, paths, settings, AppState};

pub use edit::{edit_key, phone_escape, preview_key};

const SR: usize = mic::SR as usize;
/// the take's audio kept from before the start was decided (the key-down's own pre-roll)
const PRE_ROLL: usize = SR / 2;
/// an Esc that isn't the cancel key (Ctrl+Esc chosen, Esc alone pressed): no VK has this code
const PLAIN_ESCAPE: u32 = 0x1_001B;
/// some other key, heard by Blurt's own window (`forward_key`)
pub const JOINED: u32 = 0x1_0000;

/// Which job a speech-server answer is for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Slot {
    Piece(usize),
    Window(usize),
    /// the whole recording: the safety path, Retry, Undo
    Whole,
}

enum Msg {
    Key(KeyEvent),
    /// the dictation key as Blurt's own window saw it (`forward_key`)
    Forwarded(u32, bool),
    /// the dictation key when it is a combination: its hotkey went down or up (`combo_key`)
    Combo(bool),
    /// the setup assistant's drawn dictation key (`drawn_key`)
    Drawn(bool),
    /// the setup assistant's keyboard went away while a take was listening (`page_left`)
    PageLeft,
    Frame(Vec<f32>),
    /// a job came back from the speech server: (take, slot, text or error code, ms)
    Heard(u64, Slot, Result<String, String>, u64),
    /// the field around the cursor, read at the take's start
    Context(u64, Option<Context>),
    /// the other dictation apps running now (Typeless, Wispr Flow)
    Clash(Vec<String>),
    /// an island button ("dictation.undo:…", "dictation.retry:…", "dictation.copy:…")
    Action(String),
    /// the paste worker is done with a take
    Delivered(Delivered),
    /// a speech model download finished (commands.rs)
    ModelArrived,
    /// …or failed
    ModelFailed,
    /// Alt+Shift+L: reformat the last take (hotkeys.rs → lib.rs `dispatch`)
    Reformat,
    /// Blurt on the phone (remote.rs): its talk key and its dictation commands
    Remote(Remote),
    /// the voice edit key (hotkeys.rs), down or up
    EditKey(bool),
    /// Enter (true) or Esc over a rewrite that is shown
    PreviewKey(bool),
    /// where a voice edit has got to (engine/edit.rs)
    Edit(edit::EditMsg),
}

// ---- Blurt on the phone (remote.rs; the Mac's Dictation.remoteKey / remoteToggleStyle / remoteSend) ----

/// What the phone asks of dictation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Remote {
    /// the talk key: this computer's dictation key, through the same trigger. `phone_mic`: a take it starts listens through
    /// the phone (mic.rs `Mic::phone`)
    Key { down: bool, phone_mic: bool },
    Cancel,
    Structured,
    Translate,
    /// a double tap's send: a take listening is dropped quietly, then Return
    Send,
    /// the phone left: a take listening through it stops (what was said is typed)
    Gone,
    /// the phone's voice edit key, as `Key`
    Edit { down: bool, phone_mic: bool },
    /// the phone went away with that key held
    EditGone,
    EditApply,
    EditDiscard,
    EditUndo,
}

pub fn remote_key(down: bool, phone_mic: bool) {
    remote_command(Remote::Key { down, phone_mic });
}

pub fn remote_command(r: Remote) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Remote(r));
    }
}
// ---- end Blurt on the phone

/// The speech model came in: the newest take that failed for want of it gets Retry (the Mac's `modelArrived`).
pub fn model_arrived() {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::ModelArrived);
    }
}

/// A spoken note was heard: there is a speech model (an earlier note may have said there is none).
pub(crate) fn note_heard() {
    *super::commands::READY.lock().unwrap() = Some(true);
}

/// A spoken note has no words (`why`: `recognise`'s reason; None: it was heard, and holds none): dictation's own lines, with Try
/// Again for this note (`card`: its {session, n}) — or where to get a speech model.
pub(crate) fn note_unheard(app: &AppHandle, key: &str, card: Value, why: Option<&str>) {
    let f = AsrFailure::from_code(why.or(Some("error")));
    if f == AsrFailure::NoModel {
        *super::commands::READY.lock().unwrap() = Some(false);
        return say_no_model(app, "dictation.toast.no_model.kept", 8000);
    }
    let line = f.line();
    let plain = line == super::flow::AsrLine::Failed;
    let msg = match why {
        None => "island.card.no_words",
        Some("gone") => "dictation.toast.retry_gone",
        // the card's own words, beside it: one failure, one name (the Mac's `failedToast`)
        Some(_) if plain => "island.card.transcribe_failed",
        Some(_) => line.key(),
    };
    let mut op = json!({"op": "toast", "kind": "dictation", "msg": msg, "key": key, "ms": 8000});
    if let Some(m) = keys::mark(if plain && why.is_some() { line.key() } else { msg }) {
        op["mark"] = json!(m);
    }
    if !line.retry_helps() {
        op["action"] = json!({"a": "dictation.settings", "label": "dictation.toast.asr_cloud_key.action"});
    } else if why != Some("gone") {
        op["action"] = json!({"a": "card.hear", "label": "dictation.toast.retry", "extra": card});
    }
    *LAST_TOAST.lock().unwrap() = Some((Instant::now(), 8000));
    island::send(app, op);
}

/// The speech model's download failed (no network, no uv …): the island says so, with Retry — "Download…" must never
/// just go quiet (dogfood 11-02: the island went idle and the next key-down offered the same Download… again).
pub fn model_failed() {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::ModelFailed);
    }
}

/// Reformat-last (Alt+Shift+L, the Mac's ⌥L): the take typed last, in the next style — Verbatim → Light → Structured.
pub fn reformat_last() {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Reformat);
    }
}

/// What the island shows (island.rs `state` reads it).
static ISLAND: Mutex<Option<Value>> = Mutex::new(None);
/// The dictation key's name ("Right Alt"), as the island shows it beside the take's clock.
static KEY_NAME: Mutex<String> = Mutex::new(String::new());
/// The engine's inbox, for `forward_key` and the island's buttons.
static INBOX: OnceLock<Sender<Msg>> = OnceLock::new();
/// Takes Esc stopped while their speech jobs were out: the worker skips their jobs and gives up on one in flight.
static DROPPED: Mutex<Vec<u64>> = Mutex::new(Vec::new());
/// The last few takes' texts, for the island's Copy buttons (id, text).
static TEXTS: Mutex<VecDeque<(String, String)>> = Mutex::new(VecDeque::new());
/// When the island's last dictation line went up and how long it stays (a tip never covers another line).
static LAST_TOAST: Mutex<Option<(Instant, u64)>> = Mutex::new(None);
/// The speech server is starting and loading its model (a CPU load is ~17 s): a take waiting now says so.
static ASR_LOADING: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// The warm speech server's arguments (every start: the prewarm at launch, a key-down, a take, a stream).
const ASR_ARGS: [&str; 4] = ["--preload", "--purpose", "dictation", "--no-download"];

/// The paste worker's line, shared with the engine (Esc, a double tap) and the island's state.
#[derive(Default)]
struct Line {
    /// handed to the paste worker, not started yet (oldest first)
    queued: VecDeque<String>,
    /// the take the worker has now, and whether it is being polished
    current: Option<String>,
    polishing: bool,
    /// it is on its way still: from the hand-over until its text goes in
    working: bool,
    /// Esc while it polishes: it goes in as heard
    skip_polish: bool,
    /// Esc while it is pasted: its queued Return is dropped
    send_cancelled: bool,
    /// a double tap after the take was handed over: Return once it is in
    send: HashSet<String>,
    /// queued takes Esc cancelled (the worker skips them) and those it skipped (Undo hears them again)
    cancelled: HashSet<String>,
    skipped: HashSet<String>,
}

impl Line {
    fn busy(&self) -> bool {
        !self.queued.is_empty() || self.current.is_some()
    }
}

fn line() -> &'static Mutex<Line> {
    static L: OnceLock<Mutex<Line>> = OnceLock::new();
    L.get_or_init(Default::default)
}

fn dropped(n: u64) -> bool {
    DROPPED.lock().unwrap().contains(&n)
}

fn drop_take(n: u64) {
    let mut d = DROPPED.lock().unwrap();
    d.push(n);
    let over = d.len().saturating_sub(64);
    d.drain(..over);
}

/// The dictation key went down / up while one of Blurt's own windows had the focus. The hook doesn't hear keys sent
/// to Blurt's own windows (seen on the VM: nothing reached it while the main window was in front, everything again
/// once another app was), so the window passes the key on (App.tsx); the engine drops it when the hook already
/// reported the same change (`key_down`).
pub fn forward_key(code: u32, down: bool) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Forwarded(code, down));
    }
}

/// The dictation key went down / up, when it is a combination (hotkeys.rs registers it; lib.rs hears it).
pub fn combo_key(down: bool) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Combo(down));
    }
}

/// The setup assistant's drawn key, pressed with the mouse: as the key itself (onboarding.rs).
pub fn drawn_key(down: bool) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Drawn(down));
    }
}

/// The setup assistant's keyboard went away while a take was listening (onboarding.rs): the take is cancelled, as Esc.
pub fn page_left() {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::PageLeft);
    }
}

/// An island button whose action starts with "dictation." (island.rs `on_action`).
pub fn island_action(action: &str) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::Action(action.to_string()));
    }
}

/// What the island shows: listening while a take listens, else the stage of the oldest take still on its way —
/// "Polishing…" while the paste worker polishes one.
pub fn island_state() -> Value {
    let mut st = ISLAND.lock().unwrap().clone().unwrap_or(Value::Null);
    if st.is_null() {
        let l = line().lock().unwrap();
        if l.working {
            st = json!({"phase": if l.polishing { "polishing" } else { "transcribing" }, "elapsed": 0, "at": 0});
        }
    }
    if !st.is_null() {
        st["key"] = json!(KEY_NAME.lock().unwrap().as_str());
    }
    st
}

/// What Undo and Retry need of a take.
#[derive(Clone, Debug)]
struct Meta {
    id: String,
    wall: chrono::DateTime<chrono::Local>,
    duration: f64,
    style: Style,
    translate: bool,
    front: Option<Front>,
}

struct Take {
    n: u64,
    id: String,
    started: Instant,
    wall: chrono::DateTime<chrono::Local>,
    front: Option<Front>,
    audio: mic::TakeAudio,
    /// the recording on the disk as it is said (a voice edit has none: it is in no history)
    file: Option<mic::WavFile>,
    seg: DictationSegmenter,
    /// sample ranges of the pieces sent so far, and where the next one starts (a hard cut overlaps)
    pieces: Vec<(usize, usize)>,
    /// the cut that ended piece i was hard: piece i + 1 repeats its last words (stitch::drop_overlap)
    hard: Vec<bool>,
    next_start: usize,
    /// the pieces' transcripts (None: not back yet — or the covered last piece, which only its window hears)
    texts: Vec<Option<String>>,
    covered_last: bool,
    planner: Planner,
    /// the windows heard again: None not back, Some(None) failed or empty, Some(Some(text))
    windows: Vec<(Window, Option<Option<String>>)>,
    /// every window that closed, those of one piece too: where a long take's part can end
    closed: Vec<Window>,
    /// a long take's parts on their way to the cloud model already
    sections: Vec<Section>,
    /// the whole recording heard: None not asked, Some(None) on its way
    whole: Option<Option<Result<String, String>>>,
    asr_ms: u64,
    failed: Option<String>,
    stopped_at: Option<Instant>,
    slow_said: bool,
    send: bool,
    /// the take's style (Shift toggles Structured), and what the app / category / default alone gives
    style: Style,
    base: Style,
    translate: bool,
    /// how often Shift / Ctrl switched it (what is remembered for its app once it is typed)
    style_toggles: u32,
    translate_toggles: u32,
    /// the selected speech model is a cloud service: no pieces, the whole take at key-up (each pass is billed)
    cloud: bool,
    /// the segmenter heard speech in it (a cloud take with none isn't sent)
    spoke: bool,
    /// the take's audio streams to the speech server while it is said (`speech_models::streams`, `stream_take`)
    stream: Option<Sender<StreamMsg>>,
    /// the loudest frame (mic.rs level) and how many frames: "No sound from <mic>"
    peak: f32,
    frames: usize,
    runaway: Runaway,
    context: Option<Context>,
    duration: f64,
    /// the computer as the key went down (the history's `machine`)
    machine: Option<Machine>,
    /// takes the start's peep back out of what the mic records (cue_eraser.rs): armed when `sound("start")` played
    cue: Option<CueEraser>,
    /// its words say what to change (engine/edit.rs): never typed, never in the history. Whether the phone asked
    edit: Option<bool>,
}

impl Take {
    fn meta(&self) -> Meta {
        Meta {
            id: self.id.clone(),
            wall: self.wall,
            duration: self.duration,
            style: self.style,
            translate: self.translate,
            front: self.front.clone(),
        }
    }

    fn wav(&self) -> PathBuf {
        audio_dir().join(format!("{}.wav", self.id))
    }

    fn add(&mut self, samples: &[f32]) {
        self.audio.add(samples);
        if let Some(f) = &self.file {
            f.append(samples);
            self.audio.forget();
        }
    }

    /// The whole recording on the disk: the file written as it was said, or — when the disk refused part of it, or there
    /// was none — written now.
    fn save(&mut self) -> std::io::Result<()> {
        if let Some(f) = self.file.take() {
            if f.finish().is_ok_and(|n| n == self.audio.len()) {
                return Ok(());
            }
        }
        let _ = std::fs::create_dir_all(audio_dir());
        mic::write_wav(&self.wav(), self.audio.held())
    }

    /// Something is still out: a piece (not the covered last one), a window, the whole recording.
    fn waiting(&self) -> bool {
        let n = self.texts.len();
        let pieces = self
            .texts
            .iter()
            .enumerate()
            .any(|(i, t)| t.is_none() && !(self.covered_last && i + 1 == n));
        pieces || self.windows.iter().any(|(_, r)| r.is_none()) || self.whole == Some(None)
    }

    /// The text heard so far for the live panel: the pieces' transcripts in order, up to the first not back.
    fn live(&self) -> String {
        let shown: Vec<String> = self.texts.iter().map_while(|x| x.clone()).collect();
        let pauses = self.seg.pauses();
        stitch::join_pieces(&shown, &pauses[..shown.len().min(pauses.len())])
    }

    /// The windows heard again with their answers (None: not back, or failed).
    fn answered(&self) -> Vec<(Window, Option<String>)> {
        self.windows.iter().map(|(w, r)| (w.clone(), r.clone().flatten())).collect()
    }

    fn pauses(&self) -> Vec<Option<f64>> {
        (0..self.texts.len()).map(|i| self.seg.pauses().get(i).copied().flatten()).collect()
    }

    /// The text before piece `first` that a window or a piece hears as context.
    fn prior(&self, first: usize) -> String {
        self.texts[..first.min(self.texts.len())].iter().flatten().cloned().collect::<Vec<_>>().join("")
    }

    /// What the speech model gets of the field (the Mac's transcribe `before`, `hint`, `app`).
    fn before(&self) -> AsrCtx {
        AsrCtx {
            before: self.context.as_ref().map(Context::asr_before).unwrap_or_default(),
            hint: self.context.as_ref().map(Context::hint).unwrap_or_default(),
            app: self.front.as_ref().map(display_name).unwrap_or_default(),
        }
    }
}

/// A take ready to type.
struct Done {
    id: String,
    wall: chrono::DateTime<chrono::Local>,
    front: Option<Front>,
    raw: String,
    /// a long take: its parts, and what was said after the last one
    sections: Vec<Section>,
    tail: String,
    /// when the text is typed whatever polish is at (None: no such limit)
    hurry: Option<Hurry>,
    machine: Option<Machine>,
    send: bool,
    style: Style,
    translate: bool,
    duration: f64,
    asr_ms: u64,
    /// keep the recording (record.dictation.keep_audio)
    keep_audio: bool,
    /// write the history line (record.dictation.retention_days not 0, "Don't keep")
    keep_history: bool,
    /// the cancel key's name ("Esc", "Ctrl+Esc")
    cancel_label: Option<String>,
    stopped_at: Instant,
    pieces: usize,
    windows: usize,
    wav: PathBuf,
    context: Option<Context>,
    style_toggles: u32,
    translate_toggles: u32,
    /// the speech model looped on a piece of it (cut by the server): never sent on a double tap
    looped: bool,
}

/// What became of a take the paste worker had.
#[derive(Default)]
struct Delivered {
    id: String,
    /// pasted | copied | held | none | cancelled
    result: String,
    sent: bool,
    send_asked: bool,
    exe: Option<String>,
    stopped_at: Option<Instant>,
    /// the app it started in (an executable's stem; its name for a line), and whether the text went into another one
    start_app: String,
    start_app_name: String,
    app_changed: bool,
    style: Option<Style>,
    style_toggles: u32,
    translate: bool,
    translate_toggles: u32,
    /// the speech model that heard it; cloud polish's own error ("auth": the key was refused)
    asr_model: Option<String>,
    polish_cloud_error: Option<String>,
    /// the island said something about this take already (a tip, a notice wait)
    had_line: bool,
    /// pasted, but the focus was read and isn't a text field (the desktop, Explorer's files): the words went nowhere —
    /// the island keeps them with Copy, and a double tap must not press Return there
    no_field: bool,
    /// what the take asked for actually happened: translated, made into a list (only that is remembered for the app)
    translated: bool,
    list: bool,
    /// what went in, for a voice edit (None: nothing did)
    typed: Option<super::edit::Typed>,
}

struct Engine {
    app: AppHandle,
    tx: Sender<Msg>,
    asr: Sender<Job>,
    paste: Sender<Done>,
    trigger: DictationTrigger,
    mic: Option<Mic>,
    pre: VecDeque<f32>,
    take: Option<Take>,
    /// stopped takes still being recognised, oldest first
    flight: VecDeque<Take>,
    next: u64,
    level_at: Instant,
    mic_name: String,
    /// the dictation key's state as last reported (hook or window): a forwarded repeat of it is dropped
    key_down: bool,
    /// clicks so far as the key went down: with right Ctrl one that joins makes the press a shortcut
    clicks_at_press: Option<u64>,
    /// the computer as the key went down, until its take starts; when the last take stopped; how busy it was lately
    machine: Option<Machine>,
    last_stop: Option<Instant>,
    busy: Busy,
    /// the last key that went down (Esc or another key: a cancel's reason)
    last_key: u32,
    /// takes stopped on their way by Esc, kept for Undo: (when, what Undo needs)
    cancelled: Vec<(Instant, Meta)>,
    /// takes whose recognition failed, kept for Retry (the last five)
    failed: VecDeque<Meta>,
    /// takes handed to the paste worker (what Undo needs if Esc stops them there)
    handed: VecDeque<Meta>,
    /// the last take was only copied (then) and whether a key went down since: a double tap holds its Return
    copied_at: Option<Instant>,
    /// …and it found no text field: the take whose words the island keeps (its Copy goes with "not sent")
    no_field_take: Option<String>,
    key_after_copy: bool,
    /// when and into which app the last take was typed: a double tap sends right after one
    last_paste: Option<(Instant, Option<String>)>,
    last_send_at: Option<Instant>,
    /// a tip waiting to be said: (tip, from when, the take's stop)
    tip: Option<(Tip, Instant, Instant)>,
    /// the other dictation apps' notice, held back while a take listens
    clash_after_take: Option<Vec<String>>,
    /// a tap hold mode doesn't use, said after the double-tap window
    miss_hold_at: Option<Instant>,
    /// record.dictation as last read, the config file's time then, and when it was last looked at
    prefs: Prefs,
    prefs_stamp: Option<std::time::SystemTime>,
    prefs_checked: Instant,
    /// the key or the mode changed while a take listened: the trigger is made again once it stops
    rebuild: bool,
    /// the take that failed for want of a speech model (Retry once one is in)
    no_model_take: Option<String>,
    /// each app's last take this launch (the "as last time" reminder's clock)
    last_take_in: HashMap<String, Instant>,
    /// Alt+Shift+L came while this take was on its way: it runs once that take is in (and goes with it otherwise)
    reformat_after: Option<String>,
    /// Blurt on the phone: the press in hand came from it, its take listens through it, the mic open is the phone's
    remote_press: bool,
    remote_mic: bool,
    mic_is_phone: bool,
    edits: edit::Edits,
}

fn cfg() -> Value {
    settings::read_config()
        .pointer("/record/dictation")
        .cloned()
        .unwrap_or(json!({}))
}

/// Only my voice (docs/design/voiceprint.md): the speech server leaves out what other people say.
fn only_my_voice() -> bool {
    cfg().get("only_my_voice").and_then(Value::as_bool).unwrap_or(false)
}

pub fn enabled() -> bool {
    cfg()
        .get("enabled")
        .and_then(Value::as_bool)
        .unwrap_or(true)
}

fn audio_dir() -> PathBuf {
    paths::blurt_home().join("dictation").join("audio")
}

/// The dictation key's name in a line ("Right Alt to finish").
fn key_label(k: Key) -> String {
    let zh = crate::l10n::lang() == "zh-Hans";
    match (k, zh) {
        (Key::RightAlt, false) => "Right Alt".into(),
        (Key::RightAlt, true) => "右 Alt".into(),
        (Key::RightCtrl, false) => "Right Ctrl".into(),
        (Key::RightCtrl, true) => "右 Ctrl".into(),
        (_, _) => "Alt".into(),
    }
}

/// A take's cue: the start's peep (`sounds`, on unless turned off), the stop's and the cancel's peck (`stop_sound`,
/// off unless turned on; the Mac's DictationSound) — `on` says which switch. Never while a recording runs (it would be
/// in it).
/// "Structured stays on in WeChat · double-tap Shift … to turn off" / "Structured is on in WeChat · …": the line for what was remembered
/// (`prefix` .structured / .translate / .both), with the keys that switch it.
fn remembered_line(prefix: &str, structured: bool, translated: bool) -> Option<(&'static str, &'static str)> {
    let saved = prefix.ends_with("saved");
    match (structured, translated) {
        (true, true) => Some((if saved { "dictation.remember.saved.both" } else { "dictation.remember.kept.both" }, "Shift / Ctrl")),
        (true, false) => Some((if saved { "dictation.remember.saved.structured" } else { "dictation.remember.kept.structured" }, "Shift")),
        (false, true) => Some((if saved { "dictation.remember.saved.translate" } else { "dictation.remember.kept.translate" }, "Ctrl")),
        _ => None,
    }
}

/// "Dictation needs a speech model" (`msg`: at a key-down, or ".kept" for a take that failed for want of it): while one
/// downloads, how far it is ("still downloading (412 MB / 950 MB) · Show"); else the button with what it costs
/// ("Download (230 MB)", the Mac's no_model.action_size) — or Settings… for a cloud model without its key.
pub(crate) fn say_no_model(app: &AppHandle, msg: &str, ms: u64) {
    let downloading = super::commands::downloading();
    if downloading {
        let p = *super::commands::PROGRESS.lock().unwrap();
        let (m, vars) = match p {
            _ if super::commands::INSTALLING.lock().unwrap().is_some() => ("dictation.toast.model_installing", json!({})),
            Some((d, t)) => ("dictation.toast.model_downloading", json!({"done": fmt_mb(d), "total": fmt_mb(t)})),
            None => ("dictation.toast.no_model.downloading", json!({})),
        };
        return say(app, m, vars, keys::MODEL, ms, Some(model_action(true)), false);
    }
    let (a, label) = model_action(false);
    let size = (a == "dictation.download")
        .then(|| super::commands::MODELS.lock().unwrap().as_ref().and_then(super::flow::speech_models::to_get))
        .flatten()
        .and_then(|(id, _)| model_size(&id));
    let mut op = json!({"op": "toast", "kind": "dictation", "msg": msg, "vars": {}, "key": keys::MODEL, "ms": ms, "mark": "warning",
                        "action": {"a": a, "label": label}});
    if let Some(sz) = size {
        op["action"]["label"] = json!("dictation.toast.no_model.action_size");
        op["action"]["vars"] = json!({"size": sz});
    }
    // no speech model at all (not one that failed a take): a cloud service is the other way, as on the Mac —
    // "Download (950 MB)" · "Use Cloud…", 10 s
    let none_here = super::commands::MODELS.lock().unwrap().as_ref().is_some_and(|v| {
        v["models"].as_array().is_some_and(|rows| !rows.iter().any(|r| r["installed"] == json!(true)))
    });
    if msg == "dictation.toast.no_model" && a == "dictation.download" && none_here {
        op["second"] = json!({"a": "dictation.cloud", "label": "dictation.toast.no_model.cloud"});
        op["ms"] = json!(ms.max(10_000));
    }
    *LAST_TOAST.lock().unwrap() = Some((Instant::now(), ms));
    island::send(app, op);
}

/// "230 MB", "1.2 GB".
fn fmt_mb(mb: f64) -> String {
    if mb >= 1000.0 {
        format!("{:.1} GB", mb / 1024.0)
    } else {
        format!("{} MB", mb.round() as i64)
    }
}

/// A speech model's download size ("230 MB"), from `dictation-models`' rows.
fn model_size(id: &str) -> Option<String> {
    let m = super::commands::MODELS.lock().unwrap();
    let rows = m.as_ref()?["models"].as_array()?.clone();
    rows.iter().find(|r| r["id"] == id).and_then(|r| r["size_mb"].as_f64()).filter(|s| *s > 0.0).map(fmt_mb)
}

/// The button on "Dictation needs a speech model": Show while it downloads, Settings… when the chosen model is a cloud
/// one without its key, else Download….
fn model_action(downloading: bool) -> (String, &'static str) {
    if downloading {
        ("dictation.models".into(), "dictation.toast.model_downloading.action")
    } else if super::commands::MODELS.lock().unwrap().as_ref().is_some_and(super::flow::speech_models::needs_key) {
        ("dictation.cloud".into(), "dictation.toast.asr_cloud_key.action")
    } else {
        ("dictation.download".into(), "dictation.toast.no_model.get")
    }
}

/// The reformat-last hotkey's label (Alt+Shift+L by default), None when it is off.
fn reformat_key() -> Option<String> {
    #[cfg(target_os = "linux")]
    if crate::hotkeys::is_wayland() {
        return crate::hotkeys::portal::label("reformat").filter(|l| !l.is_empty());
    }
    crate::hotkeys::from_config(&settings::read_config())
        .into_iter()
        .find(|(a, _)| *a == "reformat")
        .and_then(|(_, c)| c)
        .map(|c| c.label())
}

/// What the start cue's eraser did, once a take (the Mac's `note_voice_cue`).
fn log_cue(c: &CueEraser) {
    match c.result() {
        Some(r) => eprintln!(
            "dictation: start cue found at {} ms, match {:.2}, {:.0} → {:.0} dB, muted {}",
            r.offset * 1000 / SR,
            r.matched,
            r.before_db,
            r.after_db,
            r.muted
        ),
        None => eprintln!("dictation: start cue not in the take"),
    }
}

/// A bundled clip (`sounds/<name>.wav`): the installed resource, else the source tree's (a dev build).
fn sound_path(app: &AppHandle, name: &str) -> Option<PathBuf> {
    let p = app.path().resource_dir().ok()?.join("sounds").join(format!("{name}.wav"));
    if p.is_file() {
        return Some(p);
    }
    Some(PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("sounds").join(format!("{name}.wav")))
}

/// The start's peep as the mic's samples are (16 kHz mono), for CueEraser; None when the clip can't be read.
fn start_clip(app: &AppHandle) -> Option<&'static [f32]> {
    static CLIP: OnceLock<Option<Vec<f32>>> = OnceLock::new();
    CLIP.get_or_init(|| {
        let bytes = std::fs::read(sound_path(app, "start")?).ok()?;
        cue_eraser::clip_from_wav(&bytes, mic::SR)
    })
    .as_deref()
}

/// Plays a cue when its switch is on and nothing is being recorded. True when it was started (the start's: the take
/// then takes it back out of what the mic records).
fn sound(app: &AppHandle, name: &str, on: bool) -> bool {
    if !on || app.state::<AppState>().capture.recording() {
        return false;
    }
    let Some(p) = sound_path(app, name) else {
        return false;
    };
    play(p)
}

/// Linux: PipeWire's player (pipewire-bin, on every Ubuntu desktop), else PulseAudio's; never waited for.
#[cfg(target_os = "linux")]
fn play(p: PathBuf) -> bool {
    std::thread::spawn(move || {
        for player in ["pw-play", "paplay"] {
            if let Ok(mut c) = std::process::Command::new(player).arg(&p).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).spawn() {
                let _ = c.wait();
                return;
            }
        }
    });
    true
}

#[cfg(windows)]
fn play(p: PathBuf) -> bool {
    use windows::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_FILENAME, SND_NODEFAULT};
    let w: Vec<u16> = p
        .to_string_lossy()
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect();
    unsafe {
        PlaySoundW(
            windows::core::PCWSTR(w.as_ptr()),
            None,
            SND_ASYNC | SND_FILENAME | SND_NODEFAULT,
        )
        .as_bool()
    }
}

/// One line on the island (`msg` a catalog key, `vars` its values), about `key`: a newer line with the same key
/// replaces it. `passive`: not a reply to what the user just did (a reminder, a tip) — it never covers another line.
/// `action`: one button, sent back as an island action.
#[allow(clippy::too_many_arguments)]
/// "Recognizing… · Esc to cancel": with the key, or where there is none, with a button that does the same.
fn say_slow(app: &AppHandle, msg: &str, cancel: Option<String>) {
    match cancel {
        Some(c) => say(app, msg, json!({"cancel": c}), keys::SLOW, 60_000, None, false),
        None => {
            let label = if msg == "dictation.toast.slow.polish" { "dictation.toast.type_original" } else { "dictation.toast.cancel" };
            say(app, &format!("{msg}.no_cancel"), json!({}), keys::SLOW, 60_000, Some(("dictation.cancel".into(), label)), false);
        }
    }
}

fn say(app: &AppHandle, msg: &str, vars: Value, key: &str, ms: u64, action: Option<(String, &str)>, passive: bool) {
    let mut op = json!({"op": "toast", "kind": "dictation", "msg": msg, "vars": vars, "key": key, "ms": ms});
    if let Some(m) = keys::mark(msg) {
        op["mark"] = json!(m);
    }
    if let Some((a, label)) = action {
        op["action"] = json!({"a": a, "label": label});
    }
    if passive {
        op["passive"] = json!(true);
    }
    *LAST_TOAST.lock().unwrap() = Some((Instant::now(), ms));
    island::send(app, op);
}

/// `say` with a second line under the first (`more`, a catalog key: the island puts it after a line break).
fn say_more(app: &AppHandle, msg: &str, more: Option<&str>, key: &str, ms: u64, action: Option<(String, &str)>) {
    let mut op = json!({"op": "toast", "kind": "dictation", "msg": msg, "key": key, "ms": ms});
    if let Some(m) = keys::mark(msg) {
        op["mark"] = json!(m);
    }
    if let Some((a, label)) = action {
        op["action"] = json!({"a": a, "label": label});
    }
    if let Some(m) = more {
        op["more"] = json!(m);
    }
    *LAST_TOAST.lock().unwrap() = Some((Instant::now(), ms));
    island::send(app, op);
}

/// The first failed take of this run said where Retry is afterwards.
static RETRY_LATER_SAID: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// "Sent" (a double tap's Return went in): the ears' moment — keyboard on the left, ✓ and the word on the right for
/// 1.6 s (the Mac's island.dictationSent → earMoment(lead: .keyboard)), not a line.
fn say_sent(app: &AppHandle) {
    island::send(app, json!({"op": "toast", "kind": "dictation", "msg": "dictation.toast.sent", "key": keys::TAKE, "moment": "keyboard"}));
}

/// "Show text as you speak" (record.live_text, on).
fn live_words() -> bool {
    settings::read_config().pointer("/record/live_text").and_then(Value::as_bool).unwrap_or(true)
}

/// The island drops what it says under these keys (a new take, the end of listening, a take that landed).
fn drop_toasts(app: &AppHandle, ks: &[&str]) {
    island::send(app, json!({"op": "toast_drop", "keys": ks}));
}

fn toast_idle() -> bool {
    LAST_TOAST
        .lock()
        .unwrap()
        .is_none_or(|(at, ms)| at.elapsed() > Duration::from_millis(ms))
}

fn remember_text(id: &str, text: &str) {
    let mut t = TEXTS.lock().unwrap();
    t.retain(|(i, _)| i != id);
    t.push_back((id.to_string(), text.to_string()));
    while t.len() > 5 {
        t.pop_front();
    }
}

fn today() -> String {
    chrono::Local::now().format("%Y-%m-%d").to_string()
}

/// `what` was said today already (app.dictation_notices: the day each was last said).
fn said_today(what: &str) -> bool {
    settings::read_config().pointer(&format!("/app/dictation_notices/{what}")).and_then(Value::as_str)
        == Some(today().as_str())
}

fn mark_said(what: &str) {
    let mut said = settings::read_config()
        .pointer("/app/dictation_notices")
        .cloned()
        .filter(Value::is_object)
        .unwrap_or(json!({}));
    said[what] = json!(today());
    let _ = settings::merge(json!({"app": {"dictation_notices": said}}));
}

fn tips_shown() -> HashMap<String, i64> {
    settings::read_config()
        .pointer("/app/dictation_tips")
        .and_then(Value::as_object)
        .map(|o| o.iter().filter_map(|(k, v)| v.as_i64().map(|n| (k.clone(), n))).collect())
        .unwrap_or_default()
}

fn save_tips(t: &HashMap<String, i64>) {
    let _ = settings::merge(json!({"app": {"dictation_tips": t}}));
}

/// The user used it themselves: its tip isn't needed any more.
fn note_used(tip: Tip) {
    let mut t = tips_shown();
    if t.get(tip.as_str()).copied().unwrap_or(0) < tip.times() {
        t.insert(tip.as_str().into(), tip.times());
        save_tips(&t);
    }
}

/// Start listening for the key (once, at launch). Err: the hook was refused.
pub fn start(app: &AppHandle) -> Result<(), String> {
    let (tx, rx) = channel::<Msg>();
    let (ktx, krx) = channel::<KeyEvent>();
    keys_win::start(ktx)?;
    {
        let tx = tx.clone();
        std::thread::spawn(move || {
            while let Ok(k) = krx.recv() {
                if tx.send(Msg::Key(k)).is_err() {
                    break;
                }
            }
        });
    }
    let _ = INBOX.set(tx.clone());
    let asr = asr_worker(app.clone(), tx.clone());
    let paste = paste_worker(app.clone(), tx.clone());
    let prefs = prefs_here();
    let t = make_trigger(&prefs);
    tell_keys(&prefs);
    {
        let app = app.clone();
        mic::on_use(move || crate::mic_use_changed(&app));
    }
    let mut e = Engine {
        app: app.clone(),
        tx: tx.clone(),
        asr,
        paste,
        trigger: t,
        mic: None,
        pre: VecDeque::new(),
        take: None,
        flight: VecDeque::new(),
        next: 1,
        level_at: Instant::now(),
        mic_name: String::new(),
        key_down: false,
        clicks_at_press: None,
        machine: None,
        last_stop: None,
        busy: Busy::default(),
        last_key: 0,
        cancelled: vec![],
        failed: VecDeque::new(),
        handed: VecDeque::new(),
        copied_at: None,
        no_field_take: None,
        key_after_copy: false,
        last_paste: None,
        last_send_at: None,
        tip: None,
        clash_after_take: None,
        miss_hold_at: None,
        prefs,
        prefs_stamp: config_stamp(),
        prefs_checked: Instant::now(),
        rebuild: false,
        no_model_take: None,
        last_take_in: HashMap::new(),
        reformat_after: None,
        remote_press: false,
        remote_mic: false,
        mic_is_phone: false,
        edits: edit::Edits::default(),
    };
    e.edits.reload();
    {
        let runner = app.state::<AppState>().runner();
        std::thread::spawn(move || {
            super::commands::refresh_ready(&runner);
            prewarm(&runner);
        });
    }
    // the other dictation apps, a moment after launch (and at each take's start)
    {
        let tx = tx.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_secs(8));
            let _ = tx.send(Msg::Clash(apps::clash_apps(&ins::running_exes())));
        });
    }
    std::thread::Builder::new()
        .name("dictation".into())
        .spawn(move || e.run(rx))
        .map_err(|e| e.to_string())?;
    Ok(())
}

/// The speech model loaded at launch (the Mac warms its model at launch too): on the CPU a cold load is ~17 s, and the
/// first take after starting Blurt waited ~20 s for it (dogfood 11-02). Only when dictation is on, a local model is
/// here (ready) and chosen — a cloud model has nothing to load.
fn prewarm(runner: &crate::scripts::Runner) {
    if !enabled() || *super::commands::READY.lock().unwrap() != Some(true) || server::running(server::ASR) {
        return;
    }
    let cloud = super::commands::MODELS.lock().unwrap().as_ref().is_some_and(super::flow::speech_models::selected_cloud);
    if cloud {
        return;
    }
    ASR_LOADING.store(true, SeqCst);
    let t0 = Instant::now();
    if server::ensure(runner, server::ASR, "transcribe.py", &ASR_ARGS).is_ok() {
        let ok = server::wait_ready(server::ASR, Duration::from_secs(120));
        eprintln!("dictation: speech model prewarmed ({ok}) in {:.1} s", t0.elapsed().as_secs_f64());
    }
    ASR_LOADING.store(false, SeqCst);
}

/// The trigger as the settings say (key, mode, double-tap send, Shift / Ctrl single or double).
fn make_trigger(p: &Prefs) -> DictationTrigger {
    // GNOME's one shortcut comes as right Alt, whatever the settings say (keys_linux.rs)
    #[cfg(target_os = "linux")]
    let key = if keys_win::mode() == "portal" { Key::RightAlt } else { p.key };
    #[cfg(not(target_os = "linux"))]
    let key = p.key;
    let mut t = DictationTrigger::new(key, p.mode);
    t.double_tap_window = DictationTrigger::window(keys_win::double_tap_window());
    t.modifier_tap_shift = p.modifier_tap_shift;
    t.modifier_tap_command = p.modifier_tap_command;
    t.double_tap = p.double_tap_send;
    t
}

/// The settings as they apply here. Where the desktop gives the keys (Linux without /dev/input) the cancel key is the one it
/// has, Esc, whatever was chosen for another computer's keyboard.
fn prefs_here() -> Prefs {
    let mut p = Prefs::from_json(&cfg());
    #[cfg(target_os = "linux")]
    if !keys_win::evdev_available() {
        p.cancel_key = Default::default();
    }
    p
}

/// What the keyboard's own thread has to know: the cancel key, and which Alt is masked.
fn tell_keys(p: &Prefs) {
    keys_win::CANCEL.store(p.cancel_key.key.pack(), SeqCst);
    let alt = match p.key {
        Key::RightAlt => 0,
        Key::EitherAlt => 1,
        Key::RightCtrl | Key::Combo(_) => 2,
    };
    keys_win::ALT_KEY.store(alt, SeqCst);
}

/// The modifiers down now: Ctrl, Alt, Shift, Win.
fn held_now() -> [bool; 4] {
    [keys_win::held(0x11), keys_win::held(0x12), keys_win::held(0x10), keys_win::held(0x5B) || keys_win::held(0x5C)]
}

/// When the config file was last written (the settings reload when it changes).
fn config_stamp() -> Option<std::time::SystemTime> {
    std::fs::metadata(paths::config_file()).and_then(|m| m.modified()).ok()
}

impl Engine {
    fn run(&mut self, rx: Receiver<Msg>) {
        loop {
            let wait = self
                .trigger
                .deadline()
                .map(|d| Duration::from_secs_f64((d - keys_win::now()).clamp(0.0, 5.0)))
                .unwrap_or(Duration::from_millis(250))
                .min(Duration::from_millis(250));
            match rx.recv_timeout(wait) {
                Ok(Msg::Key(k)) => {
                    if std::env::var_os("BLURT_DEBUG_KEYS").is_some() {
                        eprintln!("dictation: key {:#x} {} (enabled {})", k.code, if k.down { "down" } else { "up" }, enabled());
                    }
                    let time = k.tick_ms as f64 / 1000.0;
                    // a combination's own key isn't typing: no app gets it
                    let own = k.down && self.trigger.own_key(k.code);
                    if !own && self.edits.key(&k) {
                        self.undone_by_app();
                    }
                    // a voice note listening: its Esc, and its Shift for Structured
                    if super::voice::key(k.code, k.down, time) {
                        continue;
                    }
                    let ours = self.trigger.key.codes().contains(&k.code);
                    if ours {
                        self.key_down = k.down;
                        crate::onboarding::dictation_key(&self.app, k.down); // the Welcome's "press it" check
                    } else if k.down && !own {
                        self.last_key = k.code;
                        self.key_after_copy = true;
                        watch_key(k.code);
                    }
                    if !self.prefs.enabled || (ours && k.down && crate::onboarding::holds_dictation(&self.app)) {
                        continue;
                    }
                    // another cancel key was chosen: a plain Esc is any other key to the trigger, and the chosen one is Esc
                    // while there is a take to cancel
                    let cancels = k.down && self.prefs.cancel_key.matches(k.code, held_now());
                    let code = match k.code {
                        vk::ESCAPE if !cancels => PLAIN_ESCAPE,
                        _ if cancels && (self.trigger.active() || self.trigger.pending) => vk::ESCAPE,
                        c => c,
                    };
                    if k.down && (k.code == vk::ESCAPE || code == vk::ESCAPE) {
                        self.last_key = code;
                    }
                    let event = Event::Key {
                        code,
                        down: k.down,
                        time,
                    };
                    #[cfg(windows)]
                    let out = self.trigger.handle_with_modifiers(event, &k.modifiers);
                    #[cfg(not(windows))]
                    let out = self.trigger.handle(event);
                    self.apply(out);
                    self.missed();
                }
                // another key or a click came while right Ctrl was down in Blurt's own window: a shortcut there
                Ok(Msg::Forwarded(JOINED, _)) => {
                    if self.prefs.enabled && self.trigger.key_held() {
                        let out = self.trigger.handle(Event::Key { code: JOINED, down: true, time: keys_win::now() });
                        self.apply(out);
                    }
                }
                Ok(Msg::Forwarded(code, down)) => {
                    if down == self.key_down || !self.prefs.enabled || !self.trigger.key.codes().contains(&code) {
                        continue; // the hook had it (or not the dictation key)
                    }
                    self.key_down = down;
                    crate::onboarding::dictation_key(&self.app, down);
                    if down && crate::onboarding::holds_dictation(&self.app) {
                        continue;
                    }
                    let out = self.trigger.handle(Event::Key { code, down, time: keys_win::now() });
                    self.apply(out);
                }
                Ok(Msg::Drawn(down)) => {
                    let m = match self.trigger.key.codes().first() {
                        Some(&code) if self.trigger.key.combo().is_none() => Msg::Forwarded(code, down),
                        _ => Msg::Combo(down),
                    };
                    if let Some(tx) = INBOX.get() {
                        let _ = tx.send(m);
                    }
                }
                Ok(Msg::PageLeft) => {
                    if self.take.is_some() {
                        self.trigger.reset(false, false);
                        self.cancel(false);
                    }
                }
                Ok(Msg::Combo(down)) => {
                    if !self.prefs.enabled || self.trigger.key.combo().is_none() {
                        continue;
                    }
                    crate::onboarding::dictation_key(&self.app, down);
                    if down && crate::onboarding::holds_dictation(&self.app) {
                        continue;
                    }
                    let out = self.trigger.handle(Event::Press { down, time: keys_win::now() });
                    self.apply(out);
                    self.missed();
                }
                Ok(Msg::Frame(f)) => self.frame(f),
                Ok(Msg::Heard(n, slot, r, ms)) => self.heard(n, slot, r, ms),
                Ok(Msg::Context(n, c)) => {
                    if let Some(t) = self.take.as_mut().filter(|t| t.n == n) {
                        if let Some(s) = &t.stream {
                            let _ = s.send(StreamMsg::Header(c.as_ref().map(Context::asr_before).unwrap_or_default()));
                        }
                        t.context = c;
                    } else if let Some(t) = self.flight.iter_mut().find(|t| t.n == n) {
                        t.context = c;
                    }
                }
                Ok(Msg::Clash(apps)) => self.clash(apps),
                Ok(Msg::Action(a)) => self.action(&a),
                Ok(Msg::Delivered(d)) => self.delivered(d),
                Ok(Msg::ModelArrived) => {
                    if let Some(id) = self.no_model_take.take().filter(|id| self.failed.iter().any(|m| &m.id == id)) {
                        say(&self.app, "dictation.toast.model_ready", json!({}), keys::MODEL, 8000,
                            // the button says what it does now that the model is in: transcribe the kept recording
                            Some((format!("dictation.retry:{id}"), "dictation.toast.transcribe")), false);
                    }
                }
                Ok(Msg::ModelFailed) => say(&self.app, "dictation.toast.model_failed", json!({}), keys::MODEL, 8000,
                    Some(("dictation.download".to_string(), "dictation.toast.retry")), false),
                Ok(Msg::Reformat) => self.reformat_last(),
                Ok(Msg::Remote(r)) => self.remote(r),
                Ok(Msg::EditKey(down)) => self.edit_key(down, None),
                Ok(Msg::PreviewKey(apply)) => self.preview_answered(apply),
                Ok(Msg::Edit(m)) => self.edit_msg(m),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
            self.tick();
            // an armed press that became a shortcut: give the mic back
            if self.take.is_none() && !self.trigger.armed_down() && self.mic.is_some() {
                self.close_mic();
                self.machine = None;
            }
        }
    }

    /// What time does: the trigger's deadline, the 30-minute limit, a slow take, a take past its deadline, Undo's time
    /// running out, a tip coming up.
    /// The settings changed (Settings, the config file): read again — the key and how it starts apply at once (no
    /// relaunch), a take listening when its key changed stops as if the key came up (the Mac's
    /// `DictationFnClash.keyChangeEndsTake`), a change of mode waits for the take to stop.
    fn reload(&mut self) {
        if self.prefs_checked.elapsed() < Duration::from_millis(500) {
            return;
        }
        self.prefs_checked = Instant::now();
        let stamp = config_stamp();
        if stamp == self.prefs_stamp {
            return;
        }
        self.prefs_stamp = stamp;
        self.edits.reload();
        let new = prefs_here();
        if new == self.prefs {
            return;
        }
        let rebuild = new.trigger_changed(&self.prefs);
        let key_changed = new.key != self.prefs.key;
        // a combination is registered with the app's other shortcuts: they are worked out again
        if new.key_combo != self.prefs.key_combo || new.enabled != self.prefs.enabled {
            let app = self.app.clone();
            std::thread::spawn(move || crate::hotkeys::apply(&app, None));
        }
        self.prefs = new;
        tell_keys(&self.prefs);
        if rebuild {
            if self.take.is_some() && key_changed {
                self.trigger.reset(false, false);
                self.stop();
            }
            self.rebuild = true;
        }
        if !self.prefs.enabled && self.take.is_some() {
            self.cancel(true);
        }
    }

    fn tick(&mut self) {
        self.reload();
        self.busy.sample();
        self.watch_clicks();
        self.edit_tick();
        // right Ctrl with a click is a shortcut (selecting several), as with a key
        let held = self.trigger.key == Key::RightCtrl && self.trigger.key_held();
        match self.clicks_at_press.filter(|_| held) {
            Some(n) if n != super::edit::clicks() => {
                self.clicks_at_press = Some(super::edit::clicks());
                let out = self.trigger.handle(Event::MouseDown { time: keys_win::now() });
                self.apply(out);
            }
            None if held => self.clicks_at_press = Some(super::edit::clicks()),
            Some(_) => {}
            None => self.clicks_at_press = None,
        }
        if self.rebuild && self.take.is_none() && !self.trigger.armed_down() {
            self.rebuild = false;
            let pending = self.trigger.pending;
            self.trigger = make_trigger(&self.prefs);
            self.trigger.pending = pending;
            self.key_down = false;
        }
        let out = self.trigger.handle(Event::Tick { time: keys_win::now() });
        if !out.is_empty() {
            self.apply(out);
        }
        self.missed();
        if let Some(at) = self.miss_hold_at {
            if at.elapsed().as_secs_f64() >= self.trigger.double_tap_window + 0.15 {
                self.miss_hold_at = None;
                let sent_since = self.last_send_at.is_some_and(|s| s > at);
                if let Some(key) = self.key_in_line().filter(|_| !sent_since && self.take.is_none() && !said_today("miss_hold")) {
                    mark_said("miss_hold");
                    say(&self.app, "dictation.toast.hold_mode", json!({"key": key}), "dictation.miss", 4000, None, false);
                }
            }
        }
        if self.take.as_ref().is_some_and(|t| t.started.elapsed().as_secs_f64() >= Runaway::LIMIT) {
            // the limit, said in place of "still listening"; the next tap (meant as the stop) doesn't start a take
            say(&self.app, "dictation.toast.limit", json!({}), keys::LISTENING, (DictationTrigger::LIMIT_GRACE * 1000.0) as u64, None, false);
            self.trigger.ended_by_itself(keys_win::now());
            self.stop();
        }
        // the oldest take still on its way 3 s after its stop: say so, with the way out
        if let Some(t) = self.flight.front_mut() {
            if !t.slow_said && t.waiting() && t.stopped_at.is_some_and(|s| s.elapsed().as_secs_f64() >= flow::SLOW_AFTER) {
                t.slow_said = true;
                // the model is still loading (launch, or the server's first take after an idle hour): say that
                let msg = if ASR_LOADING.load(SeqCst) { "dictation.toast.slow.loading" } else { "dictation.toast.slow.asr" };
                say_slow(&self.app, msg, self.cancel_name());
            }
        }
        // a take never waits for its words forever: past its deadline it is too slow (the recording stays: Retry)
        let mut late = false;
        for t in self.flight.iter_mut() {
            let Some(s) = t.stopped_at else { continue };
            if t.waiting() && s.elapsed().as_secs_f64() >= TakeDeadline::seconds(t.duration) {
                for x in t.texts.iter_mut() {
                    x.get_or_insert_with(String::new);
                }
                for w in t.windows.iter_mut() {
                    w.1.get_or_insert(None);
                }
                if t.whole == Some(None) {
                    t.whole = Some(Some(Err("timeout".into())));
                }
                t.failed = Some("timeout".into());
                t.covered_last = false;
                drop_take(t.n);
                late = true;
            }
        }
        if late {
            self.finish_ready();
        }
        // Undo's time is over: the recordings of the takes Esc stopped go
        let gone: Vec<Meta> = {
            let (old, keep): (Vec<_>, Vec<_>) = std::mem::take(&mut self.cancelled)
                .into_iter()
                .partition(|(at, _)| at.elapsed().as_secs_f64() > flow::UNDO_SECONDS + 1.0);
            self.cancelled = keep;
            old.into_iter().map(|(_, m)| m).collect()
        };
        for m in gone {
            line().lock().unwrap().skipped.remove(&m.id);
            let _ = std::fs::remove_file(audio_dir().join(format!("{}.wav", m.id)));
        }
        // the tip after a take: a second later, never over another line, not after a send, not while listening
        if let Some((tip, at, stopped)) = self.tip {
            if Instant::now() >= at {
                self.tip = None;
                let sent_since = self.last_send_at.is_some_and(|s| s > stopped);
                let key = self.key_in_line();
                if toast_idle() && !sent_since && self.take.is_none() && !(tip == Tip::Send && key.is_none()) {
                    let mut shown = tips_shown();
                    *shown.entry(tip.as_str().into()).or_insert(0) += 1;
                    save_tips(&shown);
                    match tip {
                        Tip::Send => say(&self.app, "dictation.tip.send", json!({"key": key}), keys::TIP, 3000, None, true),
                        Tip::List => say(&self.app, "dictation.tip.list", json!({}), keys::TIP, 3000, None, true),
                        Tip::Reformat => {
                            if let Some(k) = reformat_key() {
                                say(&self.app, "dictation.tip.reformat", json!({"key": k}), keys::TIP, 3000, None, true)
                            }
                        }
                    }
                }
            }
        }
    }

    /// The dictation key's name ("Right Alt", "Ctrl+Space"). Linux without /dev/input: GNOME's shortcut, whatever the
    /// settings say; None while it has none.
    fn key_name(&self) -> Option<String> {
        #[cfg(target_os = "linux")]
        if keys_win::mode() == "portal" {
            return crate::hotkeys::dictate_label();
        }
        Some(match &self.prefs.key_combo {
            Some(c) => c.label(),
            None => key_label(self.trigger.key),
        })
    }

    /// The key that cancels, as the lines say it; None where the desktop has none for it (Linux: hotkeys/portal.rs `esc`):
    /// the lines have a Cancel button then.
    fn cancel_name(&self) -> Option<String> {
        #[cfg(target_os = "linux")]
        if keys_win::mode() == "portal" {
            return crate::hotkeys::portal::esc::name();
        }
        Some(self.prefs.cancel_key.label().to_string())
    }

    /// …inside a line: "按 Menu 结束", but "按右 Alt 结束" (the lines have the space after it).
    fn key_in_line(&self) -> Option<String> {
        let spaced = crate::l10n::lang() == "zh-Hans";
        self.key_name().map(|k| if spaced && k.starts_with(|c: char| c.is_ascii_alphanumeric()) { format!(" {k}") } else { k })
    }

    /// The computer as a take finds it, before the warm-up starts anything (machine.rs).
    fn read_machine(&mut self) {
        let mut m = Machine::now(&mut self.busy);
        m.idle_s = self.last_stop.map(|t| t.elapsed().as_secs());
        m.asr_warm = Some(server::running(server::ASR));
        if self.prefs.polish {
            m.polish_warm = Some(server::running(server::POLISH));
        }
        self.machine = Some(m);
    }

    /// A press this mode doesn't use: how it starts. Tap mode's held press is said at once, while the key is still
    /// down, so the user lets go before talking into nothing; hold mode's tap once a day, after the double-tap window
    /// (it may be a double tap's first tap).
    fn missed(&mut self) {
        match self.trigger.take_miss() {
            Some(Miss::HeldInTapMode) => {
                if let Some(key) = self.key_in_line() {
                    say(&self.app, "dictation.toast.tap_mode", json!({"key": key}), "dictation.miss", 4000, None, false)
                }
            }
            Some(Miss::TappedInHoldMode) => self.miss_hold_at = Some(Instant::now()),
            None => {}
        }
    }

    fn apply(&mut self, out: Vec<Output>) {
        // a voice edit listens: what it says is neither sent nor given a style
        let editing = self.take.as_ref().is_some_and(|t| t.edit.is_some());
        // a double tap's own cancel (it sends right after): quiet
        let sends = out.contains(&Output::Send) && !editing;
        for o in out {
            match o {
                Output::Arm => self.arm(),
                Output::Start => self.begin(),
                Output::Stop => self.stop(),
                Output::Cancel => self.cancel(sends),
                Output::Send | Output::Style | Output::Translate if editing => {}
                Output::Send => self.send(),
                Output::Style => {
                    if self.take.is_some() && super::cloud::payload("polish").is_none() {
                        // nothing can make a list (Windows has no local polish model): say what it takes instead of
                        // switching to a style that would come out as said (the Mac's sayStylesNeedModel)
                        say(&self.app, "dictation.style.needs_cloud", json!({}), keys::STYLE, 6000,
                            Some(("dictation.cloud".to_string(), "dictation.translate.toast.setup")), false);
                    } else if let Some(t) = &mut self.take {
                        t.style = t.style.toggled(t.base);
                        t.style_toggles += 1;
                        note_used(Tip::List);
                        let to = t.style;
                        self.style_hint(to);
                    }
                    self.show();
                }
                Output::Translate => {
                    if self.take.is_some()
                        && super::cloud::payload("translate").or_else(|| super::cloud::payload("polish")).is_none()
                    {
                        // no service translates: say so (with Set Up…) and leave it off — never typed raw and then
                        // remembered as "translate stays on" (dogfood 11-02)
                        say(&self.app, "dictation.translate.toast.unavailable", json!({}), keys::STYLE, 6000,
                            Some(("dictation.cloud".to_string(), "dictation.translate.toast.setup")), false);
                    } else if let Some(t) = &mut self.take {
                        t.translate = !t.translate;
                        t.translate_toggles += 1;
                        let on = t.translate;
                        self.translate_hint(on);
                    }
                    self.show();
                }
            }
        }
        self.sync_pending();
    }

    /// What Shift did, the first two times it made a take Structured (the Mac's DictationStyleToggleHint: the ear's
    /// list mark says it after that).
    fn style_hint(&self, to: Style) {
        let shown = cfg().get("style_hint_shown").and_then(Value::as_i64).unwrap_or(0);
        if shown >= 2 {
            return;
        }
        let press = modifier_press("Shift", self.prefs.modifier_tap_shift == super::trigger::ModifierTap::Double);
        if to == Style::Structured {
            let _ = super::commands::set_dictation("style_hint_shown", json!(shown + 1));
            say(&self.app, "dictation.style.toast.structured", json!({"style": style_name(Style::Structured), "press": press}), keys::STYLE, 3000, None, false);
        } else {
            say(&self.app, "dictation.style.toast.back", json!({"style": style_name(to)}), keys::STYLE, 3000, None, false);
        }
    }

    /// How the keys of remembered_line are pressed, as the settings say ("double-tap Shift").
    fn press_of(&self, keys: &str) -> String {
        let tap = if keys == "Ctrl" { self.prefs.modifier_tap_command } else { self.prefs.modifier_tap_shift };
        modifier_press(keys, tap == super::trigger::ModifierTap::Double)
    }

    /// What Ctrl did, the first two times it turned translate on (the Mac's DictationTranslateHint): which way it
    /// translates, and how to turn it off.
    fn translate_hint(&self, on: bool) {
        let shown = cfg().get("translate_hint_shown").and_then(Value::as_i64).unwrap_or(0);
        if shown >= 2 {
            return;
        }
        if !on {
            say(&self.app, "dictation.translate.toast.off", json!({}), keys::STYLE, 3000, None, false);
            return;
        }
        let _ = super::commands::set_dictation("translate_hint_shown", json!(shown + 1));
        let press = modifier_press("Ctrl", self.prefs.modifier_tap_command == super::trigger::ModifierTap::Double);
        let target = cfg().get("translate_target").and_then(Value::as_str).unwrap_or("auto").to_string();
        let into = target.split('|').next().unwrap_or("auto");
        if into == "auto" {
            // Auto: the user's own language ↔ the other one (screen_text::direction::Pair, the Mac's TranslateAutoPair);
            // without a pair, into the user's language
            let p = crate::screen_text::direction::pair();
            match &p.other {
                Some(o) => say(&self.app, "dictation.translate.toast.on.auto", json!({"a": language_name(&p.home), "b": language_name(o), "press": press}), keys::STYLE, 3000, None, false),
                None => say(&self.app, "dictation.translate.toast.on.into", json!({"lang": language_name(&p.home), "press": press}), keys::STYLE, 3000, None, false),
            }
        } else {
            say(&self.app, "dictation.translate.toast.on.into", json!({"lang": language_name(into), "press": press}), keys::STYLE, 3000, None, false);
        }
    }

    /// The trigger knows takes are on their way (a tap past the double-tap window starts the next one; Esc cancels).
    fn sync_pending(&mut self) {
        self.trigger.pending = !self.flight.is_empty() || line().lock().unwrap().busy() || self.edits.waits();
    }

    fn open_mic(&mut self) -> bool {
        if self.mic.is_some() {
            return true;
        }
        let (ftx, frx) = channel::<Vec<f32>>();
        // Blurt on the phone: a press from it that wants its microphone hears through the phone (none connected: this mic)
        let phone = if self.remote_press && self.remote_mic { Mic::phone(ftx.clone()) } else { None };
        self.mic_is_phone = phone.is_some();
        match phone.map(Ok).unwrap_or_else(|| Mic::open_named(ftx, self.prefs.mic.as_deref())) {
            Ok(m) => {
                self.mic_name = m.device.clone();
                self.mic = Some(m);
                let tx = self.tx.clone();
                std::thread::spawn(move || {
                    while let Ok(f) = frx.recv() {
                        if tx.send(Msg::Frame(f)).is_err() {
                            break;
                        }
                    }
                });
                true
            }
            Err(e) => {
                eprintln!("dictation: mic: {e}");
                false
            }
        }
    }

    fn close_mic(&mut self) {
        self.mic = None; // dropping the stream ends it (and the forwarder with it)
        self.mic_is_phone = false;
        self.pre.clear();
    }

    /// Blurt on the phone (remote.rs): the talk key goes through the trigger as this computer's own key would; the commands
    /// are the island's and the trigger's own moves.
    fn remote(&mut self, r: Remote) {
        match r {
            Remote::Key { down, phone_mic } => {
                if !self.prefs.enabled {
                    return;
                }
                if down {
                    self.remote_press = true;
                    self.remote_mic = phone_mic;
                }
                self.key_down = down;
                let out = self.trigger.handle(self.trigger.key.event(down, keys_win::now()));
                self.apply(out);
                self.missed();
                if !down {
                    self.remote_press = false;
                }
            }
            Remote::Cancel => {
                if self.take.is_some() || !self.flight.is_empty() || line().lock().unwrap().busy() || self.edits.waits() {
                    self.trigger.reset(false, false);
                    self.cancel(false);
                }
            }
            Remote::Structured if self.take.is_some() => self.apply(vec![Output::Style]),
            Remote::Translate if self.take.is_some() => self.apply(vec![Output::Translate]),
            Remote::Structured | Remote::Translate => {}
            Remote::Send if self.take.as_ref().is_some_and(|t| t.edit.is_some()) => {}
            Remote::Send => {
                if self.take.is_some() {
                    self.trigger.reset(false, false);
                    self.cancel(true);
                }
                self.send();
            }
            Remote::Edit { down, phone_mic } => self.edit_key(down, Some(phone_mic)),
            Remote::EditGone => self.phone_edit_gone(),
            Remote::EditApply => self.apply_edit(),
            Remote::EditDiscard => {
                self.discard_edit(None);
            }
            Remote::EditUndo => self.undo_edit(),
            Remote::Gone => {
                self.remote_press = false;
                if self.mic_is_phone {
                    self.phone_edit_gone(); // also one started with a tap: its microphone went
                    if self.take.is_some() {
                        self.trigger.reset(false, false);
                        self.stop();
                    }
                }
            }
        }
    }

    fn arm(&mut self) {
        self.open_mic();
        self.read_machine();
        let st = self.app.state::<AppState>();
        let runner = st.runner();
        let polish = self.prefs.polish;
        std::thread::spawn(move || {
            let _ = server::ensure(&runner, server::ASR, "transcribe.py", &ASR_ARGS);
            // and the server that asks the cloud model, while the user talks: after a break its start (~1–2 s) came out
            // of the wait after the stop
            if polish && super::cloud::payload("polish").is_some() {
                let _ = server::ensure(&runner, server::POLISH, "polish.py", &[]);
            }
        });
    }

    fn begin(&mut self) {
        self.begin_as(None);
    }

    /// `edit`: the take's words will say what to change (engine/edit.rs); whether the phone asked.
    fn begin_as(&mut self, edit: Option<bool>) {
        if *super::commands::READY.lock().unwrap() == Some(false) {
            say_no_model(&self.app, "dictation.toast.no_model", 6000);
            self.trigger.reset(false, true);
            self.close_mic();
            return;
        }
        if self.app.state::<AppState>().capture.recording() {
            say(&self.app, "dictation.toast.recording_busy", json!({}), keys::TAKE, 2400, None, false);
            self.trigger.reset(false, true);
            return;
        }
        if super::voice::active() {
            say(&self.app, "dictation.toast.voice_busy", json!({}), keys::TAKE, 2400, None, false);
            self.trigger.reset(false, true);
            self.close_mic();
            return;
        }
        if !self.open_mic() {
            mic_unavailable(&self.app);
            self.trigger.reset(false, true);
            return;
        }
        // (a take the key didn't arm: the voice edit's, the phone's)
        if self.machine.is_none() {
            self.read_machine();
        }
        let n = self.next;
        self.next += 1;
        let wall = chrono::Local::now();
        let mut seg = DictationSegmenter::new(SR as f64);
        let audio: Vec<f32> = self.pre.drain(..).collect();
        seg.feed(&audio);
        #[cfg(target_os = "linux")]
        ins::prepare();
        let front = ins::front();
        let exe = front.as_ref().map(|f| f.exe.clone());
        let stem = exe.as_deref().map(apps::stem).unwrap_or_default();
        // the style: the app in front decides the base now (with what was remembered for it); Shift (or the island)
        // can still make it Structured. Translate starts on in an app it was left on in.
        let base = self.prefs.styles.base_in(exe.as_deref(), is_terminal(exe.as_deref()));
        let translate_cfg = cfg().get("translate").cloned();
        let translate = edit.is_none() && !stem.is_empty() && super::prefs::remember::translates(translate_cfg.as_ref(), &stem);
        let (cloud, streams, model) = super::commands::MODELS.lock().unwrap().as_ref().map_or((false, false, None), |v| {
            (super::flow::speech_models::selected_cloud(v), super::flow::speech_models::streams(v, only_my_voice()), v["selected"].as_str().map(String::from))
        });
        // a take heard while it is said (`streams`): the pre-roll goes now, the field's text when it is read
        let stream = streams.then(|| {
            let (tx, rx) = channel::<StreamMsg>();
            let _ = tx.send(StreamMsg::Pcm(audio.clone())); // (`pre` is empty by now: a stream without it lost the first half second)
            stream_take(self.app.clone(), self.tx.clone(), n, rx, json!({"model_id": model, "language": cfg().get("language").and_then(Value::as_str).unwrap_or("auto"),
                "vocab": asr_vocab(), "app": front.as_ref().map(display_name).unwrap_or_default(), "purpose": "dictation"}));
            tx
        });
        let name = front.as_ref().map(display_name).unwrap_or_default();
        if edit.is_none() {
            self.remind_remembered(&stem, &name, base, translate);
        }
        let id = format!("d-{}-{:04x}", wall.format("%Y%m%d-%H%M%S"), (n as u32).wrapping_mul(2654435761) >> 16);
        let file = edit.is_none().then(|| {
            let _ = std::fs::create_dir_all(audio_dir());
            mic::WavFile::create(&audio_dir().join(format!("{id}.wav"))).ok()
        });
        let file = file.flatten();
        if let Some(f) = &file {
            f.append(&audio);
        }
        let mut take_audio = mic::TakeAudio::default();
        take_audio.add(&audio);
        self.take = Some(Take {
            n,
            id,
            started: Instant::now(),
            wall,
            front: front.clone(),
            audio: take_audio,
            file,
            seg,
            pieces: vec![],
            hard: vec![],
            next_start: 0,
            texts: vec![],
            covered_last: false,
            planner: Planner::new(self.prefs.rehear_window, SR as f64),
            windows: vec![],
            closed: vec![],
            sections: vec![],
            whole: None,
            asr_ms: 0,
            failed: None,
            stopped_at: None,
            slow_said: false,
            send: false,
            style: base,
            base,
            translate,
            style_toggles: 0,
            translate_toggles: 0,
            cloud,
            spoke: false,
            stream,
            peak: 0.0,
            frames: 0,
            runaway: Runaway::new(),
            context: None,
            duration: 0.0,
            machine: self.machine.take(),
            cue: start_clip(&self.app).map(|c| CueEraser::new(c.to_vec(), SR as f64)),
            edit,
        });
        // Esc is Blurt's while the take listens
        keys_win::ESC_DICTATION.store(true, SeqCst);
        keys_win::hold_escape(&self.app, "dictation", true);
        // a rewrite waiting for its answer goes with the line it is on
        self.discard_edit(None);
        // what the island said about the last take (nothing heard, copied, its tip, "still listening", "still
        // recognizing") is over — not a failed take's Retry or "Cancelled · Undo"
        drop_toasts(&self.app, &keys::DROPPED_AT_START);
        self.tip = None;
        // the field around the cursor, read while the user talks (UI Automation calls can take a moment)
        if self.prefs.context {
            let tx = self.tx.clone();
            let f = front.clone();
            std::thread::spawn(move || {
                let _ = tx.send(Msg::Context(n, read_context(f.as_ref())));
            });
        }
        // the other dictation apps: said once this take stops listening
        {
            let tx = self.tx.clone();
            std::thread::spawn(move || {
                let _ = tx.send(Msg::Clash(apps::clash_apps(&ins::running_exes())));
            });
        }
        // the start's peep comes with the first audio (the mic really listens: "talk now", not "key seen")
        self.show();
        self.watch_clicks();
        self.edit_listens(edit.is_some());
    }

    fn frame(&mut self, f: Vec<f32>) {
        let lvl = mic::level(&f);
        let push_to_talk = self.trigger.push_to_talk();
        let Some(t) = &mut self.take else {
            // armed: keep the last half second
            self.pre.extend(f);
            while self.pre.len() > PRE_ROLL {
                self.pre.pop_front();
            }
            return;
        };
        t.peak = t.peak.max(lvl);
        // on speakers the mic records the peep: what it hears next waits for it to be found and taken out
        if t.frames == 0 && sound(&self.app, "start", self.prefs.start_sound) {
            if let Some(c) = &mut t.cue {
                c.arm();
            }
        }
        t.frames += 1;
        // while the peep may still be coming in, the samples are held (≈ 0.85 s, once a take) and come out without
        // it; the island's level below is the raw frame's, at once
        let f = match &mut t.cue {
            Some(c) => {
                let held = c.is_holding();
                let f = c.process(f);
                if held && !c.is_holding() {
                    log_cue(c);
                }
                f
            }
            None => f,
        };
        self.heard_samples(&f);
        let Some(t) = &mut self.take else { return };
        // the runaway take: talking now is the last speech under half a second ago
        let elapsed = t.started.elapsed().as_secs_f64();
        let notice = t.runaway.feed(elapsed, t.seg.quiet_seconds() < 0.5, !push_to_talk);
        match notice {
            Some(RunawayNotice::StillListening) => {
                // (no key is bound: a phone started it, and shows it)
                if let Some(key) = self.key_in_line() {
                    match self.cancel_name() {
                        Some(c) => say(&self.app, "dictation.toast.still_listening", json!({"key": key, "cancel": c}), keys::LISTENING, 4000, None, true),
                        None => say(&self.app, "dictation.toast.still_listening.no_cancel", json!({"key": key}), keys::LISTENING, 4000, None, true),
                    }
                }
            }
            Some(RunawayNotice::EndsSoon) => {
                say(&self.app, "dictation.toast.ends_soon", json!({}), keys::LISTENING, 3000, None, true);
                self.show();
            }
            Some(RunawayNotice::QuietTooLong) => {
                self.trigger.ended_by_itself(keys_win::now());
                self.stop();
                say(&self.app, "dictation.toast.quiet_end", json!({}), keys::LISTENING, (DictationTrigger::LIMIT_GRACE * 1000.0) as u64, None, false);
                return;
            }
            None => {}
        }
        if self.level_at.elapsed() > Duration::from_millis(60) {
            self.level_at = Instant::now();
            island::send(&self.app, json!({"op": "level", "rms": lvl * 0.12}));
            crate::onboarding::level(&self.app, lvl);
            crate::remote::level(lvl); // Blurt on the phone: its talk bar's meter
        }
    }

    /// The take's samples (the mic's, the start's peep taken out): to the stream, the recording, the segmenter and its
    /// pieces. Nothing while the cue eraser holds them.
    fn heard_samples(&mut self, f: &[f32]) {
        let rehear = self.prefs.rehear;
        let Some(t) = &mut self.take else { return };
        if f.is_empty() {
            return;
        }
        if let Some(s) = &t.stream {
            let _ = s.send(StreamMsg::Pcm(f.to_vec()));
        }
        t.add(f);
        let cuts = t.seg.feed(f);
        t.spoke |= t.seg.piece_has_speech();
        let mut jobs: Vec<(Slot, usize, usize, usize)> = vec![];
        // a cloud model hears the whole take at key-up: no pieces (the segmenter still tells speech from quiet)
        for c in cuts.into_iter().filter(|_| !t.cloud) {
            let start = t.next_start.min(c.end);
            t.next_start = c.next_start;
            t.pieces.push((start, c.end));
            t.hard.push(c.hard);
            t.texts.push(None);
            let i = t.pieces.len() - 1;
            jobs.push((Slot::Piece(i), start, c.end, i));
            if rehear {
                for w in t.planner.piece(i, start, c.end, c.hard) {
                    t.closed.push(w.clone());
                    if w.len() > 1 {
                        let (s, e, first) = (w.start, w.end, w.first);
                        t.windows.push((w, None));
                        jobs.push((Slot::Window(t.windows.len() - 1), s, e, first));
                    }
                }
            }
        }
        let n = t.n;
        for (slot, s, e, first) in jobs {
            self.queue_job(n, slot, s, e, first);
        }
    }

    /// The take ends while the cue eraser still holds samples (a take shorter than ≈ 0.85 s): they go out now, the
    /// peep taken out if it is in them. `pieces`: to the segmenter and the speech worker too (a stop), else only into
    /// the recording (a cancel keeps it for the history).
    fn flush_cue(&mut self, pieces: bool) {
        let Some(t) = &mut self.take else { return };
        let Some(c) = t.cue.as_mut().filter(|c| c.is_holding()) else { return };
        let rest = c.flush();
        log_cue(c);
        if pieces {
            self.heard_samples(&rest);
        } else {
            t.add(&rest);
        }
    }

    /// A piece's or a window's audio to the speech worker. `first`: the first piece it covers (its context is the
    /// text before it).
    fn queue_job(&self, n: u64, slot: Slot, s: usize, e: usize, first: usize) {
        let t = self
            .take
            .as_ref()
            .filter(|t| t.n == n)
            .or_else(|| self.flight.iter().find(|t| t.n == n));
        let Some(t) = t else { return };
        let dir = audio_dir().join("pieces");
        let _ = std::fs::create_dir_all(&dir);
        let name = match slot {
            Slot::Piece(i) => format!("{}-{i}.wav", t.id),
            Slot::Window(k) => format!("{}-w{k}.wav", t.id),
            Slot::Whole => unreachable!(),
        };
        let wav = dir.join(name);
        let samples = t.audio.part(s, e);
        if mic::write_wav(&wav, samples).is_ok() {
            let _ = self.asr.send(Job {
                n,
                slot,
                wav,
                prior: t.prior(first),
                before: t.before(),
                temp: true,
            });
        }
    }

    fn stop(&mut self) {
        self.flush_cue(true);
        let Some(mut t) = self.take.take() else {
            return;
        };
        keys_win::ESC_DICTATION.store(false, SeqCst);
        if t.edit.is_some() {
            self.edit_foot(false);
        }
        t.stopped_at = Some(Instant::now());
        self.last_stop = t.stopped_at;
        t.duration = t.audio.len() as f64 / SR as f64;
        let (start, end) = (t.next_start, t.audio.len());
        let last_piece = end > start + SR / 5 && !t.cloud;
        // a cloud model: the whole recording, once, at key-up (with the field's text before the cursor)
        let whole = t.cloud && t.spoke;
        let streamed = t.stream.is_some();
        if whole || streamed {
            t.whole = Some(None);
        }
        // the stream's end: its answer comes as the take's whole
        if let Some(s) = t.stream.take() {
            let _ = s.send(if t.spoke { StreamMsg::End } else { StreamMsg::Drop });
            if !t.spoke {
                t.whole = None;
            }
        }
        if last_piece {
            t.pieces.push((start, end));
            t.hard.push(false);
            t.texts.push(None);
        }
        let mut jobs: Vec<(Slot, usize, usize, usize)> = vec![];
        let np = t.pieces.len();
        if self.prefs.rehear && np > 0 {
            // the open window (the pieces since the last one) is what is left: heard once, the last piece only there
            let (s, e) = t.pieces[np - 1];
            let w = t.planner.finish(np - 1, s, e);
            if w.len() > 1 {
                let (ws, we, first) = (w.start, w.end, w.first);
                t.windows.push((w, None));
                jobs.push((Slot::Window(t.windows.len() - 1), ws, we, first));
                t.covered_last = last_piece;
            }
        }
        if last_piece && !t.covered_last {
            jobs.push((Slot::Piece(np - 1), start, end, np - 1));
        }
        let n = t.n;
        let _ = t.save();
        if whole && !streamed {
            let _ = self.asr.send(Job { n, slot: Slot::Whole, wav: t.wav(), prior: String::new(), before: t.before(), temp: false });
        }
        self.flight.push_back(t);
        for (slot, s, e, first) in jobs {
            self.queue_job(n, slot, s, e, first);
        }
        self.close_mic();
        sound(&self.app, "stop", self.prefs.stop_sound);
        self.listening_ended();
        self.show();
        self.finish_ready();
    }

    /// The take stopped listening (stopped, cancelled, ended by itself): Shift's line goes, a notice held back is said.
    fn listening_ended(&mut self) {
        keys_win::ESC_DICTATION.store(false, SeqCst);
        drop_toasts(&self.app, &keys::DROPPED_WHEN_LISTENING_ENDS);
        if let Some(apps) = self.clash_after_take.take() {
            self.say_clash(&apps, true);
        }
    }

    /// Esc, a double tap's second tap: ends a take that is listening — or, when none listens, stops the takes still
    /// on their way (never typed, a queued Return dropped), with Undo. A listening take that heard speech keeps its
    /// recording in the history, with Retry, while the history keeps recordings (the Mac's
    /// `DictationHistory.keepsCancelled`, #54); otherwise nothing is kept. `quiet`: the double tap's own cancel (it
    /// sends right after), or a shortcut that joined push-to-talk in its first second.
    fn cancel(&mut self, quiet: bool) {
        self.flush_cue(false);
        if let Some(mut t) = self.take.take() {
            let esc = self.last_key == vk::ESCAPE;
            let quiet = quiet
                || t.edit.is_none() && DictationTrigger::joined_early(esc, true, t.started.elapsed().as_secs_f64(), t.pieces.len());
            // keep_audio is already off under "Don't keep" (retention 0: prefs.rs)
            if !quiet && t.spoke && self.prefs.keep_audio && t.edit.is_none() {
                t.duration = t.audio.len() as f64 / SR as f64;
                if t.save().is_ok() {
                    failed_history(&t, "cancelled");
                }
            }
            if let Some(f) = t.file.take() {
                f.discard();
            }
            drop_take(t.n);
            self.close_mic();
            self.listening_ended();
            island::send(&self.app, json!({"op": "live", "text": ""}));
            if !quiet {
                sound(&self.app, "cancel", self.prefs.stop_sound);
                say(&self.app, "dictation.toast.cancelled", json!({}), keys::CANCEL, 1200, None, false);
                if let Some(phone) = t.edit {
                    self.edit_unheard(&t, phone, true);
                }
            }
            self.show();
            return;
        }
        // an edit at work goes before the takes said after it
        if self.cancel_edit() {
            return;
        }
        let edits = self.flight.iter().any(|t| t.edit.is_some());
        let stopped = self.cancel_pending();
        if stopped.is_empty() && edits && !quiet {
            say(&self.app, "dictation.toast.cancelled", json!({}), keys::CANCEL, 1200, None, false);
        }
        if !stopped.is_empty() && !quiet {
            say(
                &self.app,
                "dictation.toast.cancelled",
                json!({}),
                keys::CANCEL,
                (flow::UNDO_SECONDS * 1000.0) as u64,
                Some((format!("dictation.undo:{}", stopped.join(",")), "dictation.toast.undo")),
                false,
            );
        }
        self.show();
    }

    /// The takes still on their way stop (never typed). One being polished goes in as heard instead; a paste already
    /// under way can't be taken back, but its queued Return is dropped. The stopped takes keep their recording for
    /// Undo's time. → the ids stopped.
    fn cancel_pending(&mut self) -> Vec<String> {
        let mut stopped = vec![];
        self.reformat_after = None;
        {
            let mut l = line().lock().unwrap();
            if l.current.is_some() {
                if l.polishing {
                    l.skip_polish = true;
                } else {
                    l.send_cancelled = true;
                }
            }
            let queued: Vec<String> = l.queued.iter().cloned().collect();
            for id in queued {
                l.cancelled.insert(id.clone());
                l.send.remove(&id);
                stopped.push(id);
            }
        }
        for id in &stopped {
            if let Some(m) = self.handed.iter().find(|m| &m.id == id).cloned() {
                self.cancelled.push((Instant::now(), m));
            }
        }
        for t in std::mem::take(&mut self.flight) {
            drop_take(t.n);
            // an instruction isn't kept for an Undo: said again in less time
            if let Some(phone) = t.edit {
                self.edit_unheard(&t, phone, true);
                continue;
            }
            stopped.push(t.id.clone());
            self.cancelled.push((Instant::now(), t.meta()));
        }
        drop_toasts(&self.app, &[keys::SLOW]);
        island::send(&self.app, json!({"op": "live", "text": ""}));
        stopped
    }

    /// A double tap: Return in the app in front ("send"). After the takes still on their way, once the last one has
    /// been pasted; otherwise now — only right after a take typed into the app still in front.
    fn send(&mut self) {
        if let Some(t) = self.flight.back_mut() {
            t.send = t.edit.is_none(); // Return goes in once its text is in
            return;
        }
        if self.edits.job.is_some() {
            return;
        }
        {
            let mut l = line().lock().unwrap();
            if let Some(id) = l.queued.back().cloned().or_else(|| l.current.clone()) {
                l.send.insert(id);
                return;
            }
        }
        // the last take is only on the clipboard and nothing was pressed since: Return would go where nothing was
        // pasted
        if let Some(c) = self.copied_at {
            if CopiedGuard::holds_return(Some(0.0), self.key_after_copy, c.elapsed().as_secs_f64()) {
                match &self.no_field_take {
                    // no field took the last take: Return would open the file selected in Explorer, or do nothing at
                    // all — not sent, with its Copy
                    Some(id) => say(&self.app, "dictation.toast.not_sent.no_field", json!({}), keys::TAKE, 6000,
                                    Some((format!("dictation.copy:{id}"), "dictation.toast.copy")), false),
                    None => say(&self.app, "dictation.toast.copied.not_sent", json!({}), keys::TAKE, 4000, None, false),
                }
                return;
            }
        }
        let now = ins::front();
        let last = self.last_paste.as_ref().map(|(_, exe)| (0.0, exe.as_deref()));
        let since = self.last_paste.as_ref().map_or(f64::INFINITY, |(at, _)| at.elapsed().as_secs_f64());
        if SendRule::decide(false, last, now.as_ref().map(|f| f.exe.as_str()), since) != SendVerdict::Send {
            return; // nothing dictated just before, in this app: no Return
        }
        let ours = now.as_ref().is_some_and(|f| f.pid == std::process::id());
        let blocked = now.as_ref().is_some_and(|f| !ours && ins::blocks_input(f.pid));
        let password = ins::focus_read(false).is_some_and(|f| f.password);
        match send_policy::decide(now.is_some(), ours, password, !blocked) {
            send_policy::Decision::Press => {
                ins::press_return();
                super::edit::touch(); // sent: what was dictated isn't at the cursor any more
                self.last_send_at = Some(Instant::now());
                note_used(Tip::Send);
                say_sent(&self.app);
            }
            send_policy::Decision::Skip { reason } => send_skipped(&self.app, Some(reason)),
        }
    }

    fn heard(&mut self, n: u64, slot: Slot, r: Result<String, String>, ms: u64) {
        if dropped(n) {
            return;
        }
        let listening = self.take.as_ref().is_some_and(|t| t.n == n);
        let t = if listening {
            self.take.as_mut()
        } else {
            self.flight.iter_mut().find(|t| t.n == n)
        };
        let Some(t) = t else { return };
        t.asr_ms += ms;
        match slot {
            Slot::Piece(i) => match r {
                Ok(s) => {
                    let s = after_hard_cut(&t.hard, &t.texts, i, s);
                    if let Some(x) = t.texts.get_mut(i) {
                        *x = Some(s);
                    }
                }
                Err(code) => {
                    if let Some(x) = t.texts.get_mut(i) {
                        *x = Some(String::new());
                    }
                    t.failed.get_or_insert(code);
                }
            },
            Slot::Window(k) => {
                let covers_last = t.covered_last && t.windows.get(k).is_some_and(|(w, _)| w.last + 1 == t.texts.len());
                let answer = match r {
                    Ok(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
                    Ok(_) => {
                        // nothing for heard speech: the pieces' transcripts stay (a covered piece: the safety path)
                        if covers_last {
                            t.failed.get_or_insert("empty_window".into());
                        }
                        None
                    }
                    Err(code) => {
                        if covers_last {
                            t.failed.get_or_insert(code);
                        }
                        None
                    }
                };
                if let Some(w) = t.windows.get_mut(k) {
                    w.1 = Some(answer);
                }
                if covers_last && t.windows[k].1 == Some(None) {
                    // the covered piece has no transcript of its own: the whole recording decides
                    t.covered_last = false;
                    if let Some(x) = t.texts.last_mut() {
                        x.get_or_insert_with(String::new);
                    }
                }
            }
            // the stream couldn't be opened (no server yet, a dropped connection): the whole recording, sent once
            Slot::Whole if r.as_ref().err().is_some_and(|c| c == "stream_failed") => {
                let job = Job { n, slot: Slot::Whole, wav: t.wav(), prior: String::new(), before: t.before(), temp: false };
                let _ = self.asr.send(job);
            }
            Slot::Whole => t.whole = Some(Some(r)),
        }
        if listening {
            let live = t.live();
            crate::remote::live(&live); // Blurt on the phone: the words so far
            // an edit's show also with the live words off: without them nothing would say what listens, or how it ends
            let shown = if t.edit.is_some() { !live.trim().is_empty() } else { live_words() };
            if shown {
                island::send(&self.app, json!({"op": "live", "text": live}));
            }
            self.section_if_due();
        }
        self.finish_ready();
    }

    /// Enough of a long take was said since its last part, and a sentence just ended: that part goes to the cloud model now
    /// (sections.rs). Only the windows heard again close one: their words are final.
    fn section_if_due(&mut self) {
        let Some(t) = self.take.as_mut().filter(|t| !t.cloud && t.edit.is_none() && t.failed.is_none() && t.style.polishes()) else { return };
        if !self.prefs.polish {
            return;
        }
        let from = t.sections.last().map_or(0, |s| s.last + 1);
        let mut end: Option<Window> = None;
        for w in t.closed.iter().filter(|w| w.first >= from) {
            let heard = match t.windows.iter().find(|(x, _)| x == w) {
                Some((_, answer)) => answer.is_some(),
                None => t.texts[w.first].is_some(),
            };
            if !heard {
                break;
            }
            end = Some(w.clone());
        }
        let Some(w) = end else { return };
        let seconds = (w.end - t.pieces[from].0) as f64 / SR as f64;
        if !sections::due(seconds, false) {
            return;
        }
        let Some(raw) = rehear::typed_in(&t.texts, &t.answered(), &t.pauses(), from..w.last + 1).filter(|r| !r.trim().is_empty()) else { return };
        if !sections::due(seconds, stitch::mid_sentence(&raw)) || super::cloud::payload("polish").is_none() {
            return;
        }
        let part = Section { last: w.last, raw: raw.clone(), answer: sections::Answer::default() };
        t.sections.push(part.clone());
        let (n, style, context, front) = (t.n, t.style, t.context.clone(), t.front.clone());
        let keep_context = self.prefs.context;
        let runner = self.app.state::<AppState>().runner();
        std::thread::spawn(move || {
            let gone = || dropped(n);
            let exe = front.as_ref().map(|f| f.exe.as_str());
            let t0 = Instant::now();
            let p = polish(&runner, &raw, &Ask {
                context: context.as_ref(),
                recent: recent(exe, keep_context),
                give_up: Some(&gone),
                ..Ask::new(exe, style)
            });
            eprintln!("dictation: a part of {:.0} s, {} characters: {} in {} ms", seconds, raw.chars().count(),
                      p.reason.as_deref().unwrap_or("ok"), t0.elapsed().as_millis());
            part.answer.set(p.polished.filter(|_| !p.fell_back).map(|text| Laid { text, model: p.model }));
        });
    }

    /// Hand the oldest stopped takes whose words are all in to the paste worker, in order — or say what went wrong.
    fn finish_ready(&mut self) {
        while let Some(t) = self.flight.front_mut() {
            // a voice edit and the takes around it are about the same text: one after the other
            if t.waiting() || self.edits.job.is_some() || edit::at_work() || (t.edit.is_some() && line().lock().unwrap().busy()) {
                break;
            }
            // a piece failed: the whole recording once more (not for an answer a second run would only repeat)
            if t.failed.is_some() && t.whole.is_none() && !AsrFailure::definite(t.failed.as_deref()) {
                t.whole = Some(None);
                let job = Job {
                    n: t.n,
                    slot: Slot::Whole,
                    wav: t.wav(),
                    prior: String::new(),
                    before: t.before(),
                    temp: false,
                };
                let _ = self.asr.send(job);
                break;
            }
            let t = self.flight.pop_front().unwrap();
            let outcome: Result<String, String> = match &t.whole {
                Some(Some(Ok(s))) => Ok(s.trim().to_string()),
                Some(Some(Err(code))) => Err(code.clone()),
                _ => match &t.failed {
                    Some(code) if AsrFailure::definite(Some(code)) => Err(code.clone()),
                    _ => {
                        Ok(rehear::typed(&t.texts, &t.answered(), &t.pauses())
                            .unwrap_or_else(|| t.texts.iter().flatten().cloned().collect::<Vec<_>>().join("")))
                    }
                },
            };
            match outcome {
                Err(code) => self.recognition_failed(&t, &code),
                Ok(raw) if raw.trim().is_empty() => {
                    if self.reformat_after.as_deref() == Some(t.id.as_str()) {
                        self.reformat_after = None;
                    }
                    // nothing heard: the mic it listened with, and its recording goes
                    let _ = std::fs::remove_file(t.wav());
                    island::send(&self.app, json!({"op": "live", "text": ""}));
                    let silent = nothing_heard::silent_mic(t.peak, t.frames);
                    let name = (!self.mic_name.is_empty()).then(|| self.mic_name.clone());
                    say(
                        &self.app,
                        nothing_heard::key(silent, name.is_some()),
                        json!({"mic": name.unwrap_or_default()}),
                        keys::TAKE,
                        4000,
                        Some(("dictation.mic".to_string(), "dictation.toast.nothing.change")),
                        false,
                    );
                    if let Some(phone) = t.edit {
                        self.edit_unheard(&t, phone, true);
                    }
                }
                Ok(raw) if t.edit.is_some() => self.run_edit(&t, raw),
                Ok(raw) => {
                    self.handed.push_back(t.meta());
                    while self.handed.len() > 8 {
                        self.handed.pop_front();
                    }
                    line().lock().unwrap().queued.push_back(t.id.clone());
                    // its parts, unless the whole recording was heard once more: then the words are others
                    let parts = if t.whole.is_none() { t.sections.clone() } else { vec![] };
                    let from = parts.last().map_or(0, |s| s.last + 1);
                    let tail = match from {
                        0 => raw.clone(),
                        _ => rehear::typed_in(&t.texts, &t.answered(), &t.pauses(), from..t.texts.len()).unwrap_or_default(),
                    };
                    // a translation has no shorter form to type: it keeps its own limits
                    let hurry = (self.prefs.type_by != Some(0.0) && !t.translate)
                        .then(|| Hurry::new(self.prefs.type_by, t.style == Style::Structured, true, t.duration, self.prefs.polish_timeout));
                    let _ = self.paste.send(Done {
                        id: t.id.clone(),
                        wall: t.wall,
                        front: t.front.clone(),
                        raw,
                        sections: parts,
                        tail,
                        hurry,
                        machine: t.machine.clone(),
                        send: t.send,
                        style: t.style,
                        translate: t.translate,
                        duration: t.duration,
                        keep_audio: self.prefs.keep_audio,
                        keep_history: self.prefs.keep_history,
                        cancel_label: self.cancel_name(),
                        asr_ms: t.asr_ms,
                        stopped_at: t.stopped_at.unwrap_or_else(Instant::now),
                        pieces: t.texts.len(),
                        windows: t.windows.iter().filter(|(_, r)| matches!(r, Some(Some(_)))).count(),
                        wav: t.wav(),
                        context: t.context.clone(),
                        style_toggles: t.style_toggles,
                        translate_toggles: t.translate_toggles,
                        looped: LOOPED.lock().unwrap().as_mut().is_some_and(|l| l.remove(&t.n)),
                    });
                }
            }
        }
        if self.flight.is_empty() && !line().lock().unwrap().busy() {
            drop_toasts(&self.app, &[keys::SLOW]);
        }
        self.sync_pending();
        self.show();
    }

    /// The speech model couldn't recognise the take: its recording stays, a history row says so, the island says
    /// what failed — with Retry (or Download… when there is no model).
    fn recognition_failed(&mut self, t: &Take, code: &str) {
        if self.reformat_after.as_deref() == Some(t.id.as_str()) {
            self.reformat_after = None;
        }
        let f = AsrFailure::from_code(Some(code));
        if let Some(phone) = t.edit {
            return self.edit_unheard(t, phone, false);
        }
        island::send(&self.app, json!({"op": "live", "text": ""}));
        failed_history(t, &f.code());
        super::history::changed(&self.app);
        self.failed.push_back(t.meta());
        while self.failed.len() > 5 {
            self.failed.pop_front();
        }
        if f == AsrFailure::NoModel {
            *super::commands::READY.lock().unwrap() = Some(false);
            // once the model is in, this take gets Retry (`model_arrived`)
            self.no_model_take = Some(t.id.clone());
            say_no_model(&self.app, "dictation.toast.no_model.kept", 8000);
            return;
        }
        let l = f.line();
        let action = if l.retry_helps() {
            (format!("dictation.retry:{}", t.id), "dictation.toast.retry")
        } else {
            ("dictation.settings".to_string(), "dictation.toast.asr_cloud_key.action")
        };
        // the first failure of a run says where Retry is once this line has gone (the tray's Retry last dictation,
        // Home's row): a second line under it
        let later = l.retry_helps() && super::history::CAN_RETRY && !RETRY_LATER_SAID.swap(true, SeqCst);
        say_more(&self.app, l.key(), later.then_some("dictation.toast.retry_later"), &keys::failed(&t.id), 8000, Some(action));
    }

    /// Hear a take's whole recording again (Retry, Undo) and type it like any take — into the app in front then.
    fn hear_again(&mut self, m: Meta) {
        let wav = audio_dir().join(format!("{}.wav", m.id));
        if !wav.is_file() {
            say(&self.app, "dictation.toast.retry_gone", json!({}), &keys::failed(&m.id), 3000, None, false);
            return;
        }
        let n = self.next;
        self.next += 1;
        let t = Take {
            n,
            id: m.id.clone(),
            started: Instant::now(),
            wall: m.wall,
            front: m.front.clone(),
            audio: mic::TakeAudio::default(),
            file: None,
            seg: DictationSegmenter::new(SR as f64),
            pieces: vec![],
            hard: vec![],
            next_start: 0,
            texts: vec![],
            covered_last: false,
            planner: Planner::new(self.prefs.rehear_window, SR as f64),
            windows: vec![],
            closed: vec![],
            sections: vec![],
            whole: Some(None),
            asr_ms: 0,
            failed: None,
            stopped_at: Some(Instant::now()),
            slow_said: false,
            send: false,
            style: m.style,
            base: m.style,
            translate: m.translate,
            style_toggles: 0,
            translate_toggles: 0,
            cloud: false,
            spoke: true,
            stream: None,
            peak: 1.0,
            frames: 0,
            runaway: Runaway::new(),
            context: None,
            duration: m.duration,
            machine: None,
            cue: None,
            edit: None,
        };
        let _ = self.asr.send(Job { n, slot: Slot::Whole, wav, prior: String::new(), before: AsrCtx::default(), temp: false });
        self.flight.push_back(t);
        self.sync_pending();
        self.show();
    }

    fn action(&mut self, a: &str) {
        let (verb, arg) = a.split_once(':').unwrap_or((a, ""));
        match verb {
            // "Cancelled · Undo": the takes Esc stopped go on as if it hadn't come
            "dictation.undo" => {
                drop_toasts(&self.app, &[keys::CANCEL]);
                for id in arg.split(',').filter(|s| !s.is_empty()) {
                    let Some(ix) = self.cancelled.iter().position(|(_, m)| m.id == id) else { continue };
                    let (_, m) = self.cancelled.remove(ix);
                    let resumed = {
                        let mut l = line().lock().unwrap();
                        // still waiting in the paste worker's line: it simply goes in
                        l.cancelled.remove(id) && !l.skipped.remove(id)
                    };
                    if !resumed {
                        line().lock().unwrap().skipped.remove(id);
                        self.hear_again(m);
                    }
                }
            }
            // Linux: Remote Desktop access. GNOME opens the dialog over the window given as its parent: the island,
            // always on top — Blurt can't bring its main window forward right after the user typed elsewhere (GNOME's
            // focus-stealing prevention only says "Blurt is ready"), and an unparented dialog lands behind the app
            #[cfg(target_os = "linux")]
            "dictation.allow_typing" => {
                let app = self.app.clone();
                std::thread::spawn(move || allow_typing(&app));
            }
            "dictation.retry" => {
                let k = keys::failed(arg);
                drop_toasts(&self.app, &[k.as_str()]);
                if let Some(ix) = self.failed.iter().position(|m| m.id == arg) {
                    let m = self.failed.remove(ix).unwrap();
                    self.hear_again(m);
                } else {
                    say(&self.app, "dictation.toast.retry_gone", json!({}), keys::TAKE, 3000, None, false);
                }
            }
            // Copy / Copy Again: the take's text on the clipboard
            "dictation.copy" => {
                let text = TEXTS.lock().unwrap().iter().find(|(i, _)| i == arg).map(|(_, t)| t.clone());
                if let Some(t) = text {
                    ins::set_text(&t);
                    say(&self.app, "dictation.toast.copied.done", json!({}), keys::TAKE, 2400, None, false);
                }
            }
            // Windows' microphone privacy page, or its Sound settings
            "dictation.open" => {
                use tauri_plugin_opener::OpenerExt;
                let url = if arg == "privacy" { "ms-settings:privacy-microphone" } else { "ms-settings:sound" };
                let _ = self.app.opener().open_url(url, None::<&str>);
            }
            // "Download…": what is missing, through the one downloader (commands.rs `model_download`)
            "dictation.download" => {
                // a cloud model chosen without its key: nothing to download — Settings → Speech services
                if super::commands::MODELS.lock().unwrap().as_ref().is_some_and(super::flow::speech_models::needs_key) {
                    return self.open_settings("speech/speech.services");
                }
                let get = super::commands::MODELS.lock().unwrap().as_ref().and_then(super::flow::speech_models::to_get);
                match get {
                    Some((id, choose)) => {
                        if choose {
                            let _ = super::commands::set_dictation("asr_model", json!(id));
                        }
                        let size = model_size(&id);
                        match super::commands::model_download(self.app.clone(), id) {
                            Ok(()) => {
                                let key = self.key_in_line();
                                let msg = match (&key, &size) {
                                    (None, _) => "dictation.toast.first_download",
                                    (_, Some(_)) => "dictation.toast.model_started.size",
                                    _ => "dictation.toast.model_started",
                                };
                                say(&self.app, msg, json!({"key": key.unwrap_or_default(), "size": size.unwrap_or_default()}), keys::MODEL, 5000,
                                    Some(("dictation.models".to_string(), "dictation.toast.model_downloading.action")), false)
                            }
                            // one is coming down already: how far it is
                            Err(_) if super::commands::downloading() => say_no_model(&self.app, "dictation.toast.no_model", 4000),
                            Err(e) => {
                                eprintln!("dictation: download didn't start: {e}");
                                say(&self.app, "dictation.toast.model_failed", json!({}), keys::MODEL, 8000,
                                    Some(("dictation.download".to_string(), "dictation.toast.retry")), false)
                            }
                        }
                    }
                    None => self.open_settings("speech/speech.models"),
                }
            }
            "dictation.models" => self.open_settings("speech/speech.models"),
            // reformat-last's Undo: back to the style it was typed in
            "dictation.reformat_undo" => {
                let original = LAST.lock().unwrap().as_ref().map(|l| l.original);
                if let Some(o) = original {
                    reformat(self.app.clone(), Some(o), true);
                }
            }
            // "Sounds like a list · Make a List"
            "dictation.make_list" => reformat(self.app.clone(), Some(Style::Structured), false),
            // "Format spoken lists in WeChat from now on? · Yes": the app's own style, marked learned
            "dictation.learn_style" => {
                if let Some((app_stem, st)) = arg.split_once('|') {
                    if let Some(style) = Style::from_config(st) {
                        let mut c = cfg().get("styles").cloned().filter(Value::is_object).unwrap_or(json!({}));
                        if !c["apps"].is_object() {
                            c["apps"] = json!({});
                        }
                        c["apps"][app_stem] = json!(style.as_str());
                        let mut learned: Vec<String> = c["learned"].as_array().map(|a| a.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_default();
                        if !learned.iter().any(|x| x == app_stem) {
                            learned.push(app_stem.to_string());
                        }
                        c["learned"] = json!(learned);
                        let _ = super::commands::set_dictation("styles", c);
                        say(&self.app, "dictation.style.learn.done", json!({}), keys::NOTICE, 3000, None, false);
                    }
                }
            }
            // "Learned “X” · Undo": the word goes again
            "dictation.forget" => {
                for t in arg.split('\n') {
                    let _ = super::commands::dictation_words_edit("remove".into(), t.to_string(), None);
                }
            }
            // "New word from your edit: X · Add to Words"
            "dictation.accept" => {
                let terms: Vec<String> = arg.split('\n').filter(|t| !t.is_empty()).map(String::from).collect();
                for t in &terms {
                    let _ = super::commands::dictation_words_edit("accept".into(), t.clone(), None);
                }
                say_learned(&self.app, &terms);
            }
            // a voice edit's buttons; and its rewrite, closed or replaced without an answer
            "dictation.edit_apply" | "dictation.edit_discard" | "dictation.edit_undo" | "dictation.edit_offer" | "dictation.edit_done"
            | "dictation.edit_cancel" => {
                #[cfg(target_os = "linux")]
                super::edit::forgive_click();
                match verb {
                    "dictation.edit_offer" => self.offer_taken(),
                    "dictation.edit_done" => self.finish_edit(),
                    "dictation.edit_cancel" => self.cancel_button(),
                    "dictation.edit_apply" => self.apply_edit(),
                    "dictation.edit_undo" => self.undo_edit(),
                    _ => {
                        self.discard_edit(None);
                    }
                }
            }
            // Cancel on the island's line, where no key does it
            "dictation.cancel" => {
                self.trigger.reset(false, false);
                self.cancel(false);
            }
            "dictation.edit_gone" => {
                self.discard_edit(Some(arg));
            }
            "dictation.edit_offer_gone" => self.edits.offered = None,
            "dictation.mic" => self.open_settings("dictation/mic"),
            "dictation.cloud" => self.open_settings("speech/speech.services"),
            "dictation.settings" => self.open_settings("speech/speech.services"),
            // "Typeless is also running · Settings…": where the dictation key is chosen
            "dictation.keys" => self.open_settings("dictation/dictation.key"),
            _ => {}
        }
    }

    /// Typeless or Wispr Flow running beside Blurt: both may react to the same key and the text can go in twice.
    fn clash(&mut self, running: Vec<String>) {
        if !self.prefs.enabled {
            return;
        }
        let apps = Clash::to_mention(&running, |a| said_today(&format!("fn_clash_{}", apps::stem(a))));
        match Clash::moment(&apps, self.take.is_some()) {
            ClashMoment::None => {}
            ClashMoment::AfterTake => self.clash_after_take = Some(apps),
            ClashMoment::Now => self.say_clash(&apps, false),
        }
    }

    fn say_clash(&self, apps: &[String], after_take: bool) {
        for a in apps {
            mark_said(&format!("fn_clash_{}", apps::stem(a)));
        }
        let sep = if crate::l10n::lang() == "zh-Hans" { "、" } else { ", " };
        say(
            &self.app,
            "dictation.toast.fn_clash",
            json!({"apps": apps.join(sep)}),
            keys::CLASH,
            8000,
            Some(("dictation.keys".to_string(), "dictation.translate.toast.setup")),
            after_take,
        );
    }

    /// The paste worker is done with a take.
    fn delivered(&mut self, d: Delivered) {
        self.handed.retain(|m| m.id != d.id);
        // Alt+Shift+L pressed while this take was on its way: it meant this one — only when it was typed
        // typed: pasted into a field (a paste that found no field went nowhere)
        let typed = d.result == "pasted" && !d.no_field;
        if self.reformat_after.as_deref() == Some(d.id.as_str()) {
            self.reformat_after = None;
            if typed {
                reformat(self.app.clone(), None, false);
            }
        }
        if d.result != "cancelled" {
            self.edits.dictated(d.typed.clone());
            if typed && !d.sent {
                self.offer_edit();
            }
            if typed {
                self.last_paste = Some((Instant::now(), d.exe.clone()));
            }
            // only on the clipboard, or kept on the island with no field to go into: a double tap holds its Return
            self.copied_at = (d.result == "copied" || d.no_field).then(Instant::now);
            self.no_field_take = d.no_field.then(|| d.id.clone());
            self.key_after_copy = false;
            if d.sent {
                self.last_send_at = Some(Instant::now());
                note_used(Tip::Send);
            }
            if typed {
                // the first takes' tips
                let mut tips = tips_shown();
                *tips.entry("takes".into()).or_insert(0) += 1;
                save_tips(&tips);
                let chat = apps::category(d.exe.as_deref()) == apps::Category::Chat;
                if !d.app_changed {
                    self.remember(&d);
                    // Shift / the island switched it: a signal for the app's style
                    if let (Some(st), true) = (d.style, d.style_toggles > 0) {
                        style_signal(&self.app, &d.start_app, &d.start_app_name, &d.id, st);
                    }
                }
                if !d.start_app.is_empty() {
                    self.last_take_in.insert(d.start_app.clone(), Instant::now());
                }
                // a notice once a day (a key refused, a weaker model ran), else one of the first takes' tips, else the
                // one cloud-polish reminder
                if !self.notice_after(&d) {
                    // Shift is heard only where the keyboard is read, not through GNOME's shortcuts
                    #[cfg(target_os = "linux")]
                    let tips = {
                        let mut t = tips;
                        if keys_win::mode() == "portal" {
                            t.insert(Tip::List.as_str().into(), Tip::List.times());
                        }
                        t
                    };
                    // the reformat tip only where the key is set
                    let tip = Tip::next(chat, self.trigger.double_tap, d.sent || d.send_asked, &tips)
                        .filter(|t| *t != Tip::Reformat || reformat_key().is_some());
                    match tip {
                        Some(tip) if !d.had_line => {
                            self.tip = Some((tip, Instant::now() + Duration::from_secs(1), d.stopped_at.unwrap_or_else(Instant::now)));
                        }
                        _ => self.remind_cloud(tips.get("takes").copied().unwrap_or(0), &d),
                    }
                }
            }
        }
        // a voice edit said after this take waited for it
        if self.flight.front().is_some_and(|t| t.edit.is_some()) {
            self.finish_ready();
        }
        if self.flight.is_empty() && !line().lock().unwrap().busy() {
            drop_toasts(&self.app, &[keys::SLOW]);
        }
        self.sync_pending();
        self.show();
    }

    /// Alt+Shift+L: not while a take listens (Shift is the style key then); while one is on its way it means that
    /// take, once it is in (the Mac's DictationReformatAfterPaste).
    fn reformat_last(&mut self) {
        if self.take.is_some() || self.edits.job.is_some() {
            return;
        }
        note_used(Tip::Reformat);
        let waiting = self.flight.back().map(|t| t.id.clone()).or_else(|| {
            let l = line().lock().unwrap();
            l.queued.back().cloned().or_else(|| l.current.clone())
        });
        match waiting {
            Some(id) => self.reformat_after = Some(id),
            None => reformat(self.app.clone(), None, false),
        }
    }

    /// Settings in the main window (SettingsView's `nav`): "pane" or "pane/row" (dictation/mic, speech/speech.models).
    fn open_settings(&self, link: &str) {
        use tauri::Emitter;
        crate::show_main(&self.app);
        let _ = self.app.emit("nav", json!({"view": "settings", "pane": link}));
    }

    /// After a typed take: what Shift / Ctrl switched stays on in the app it started in (the Mac's
    /// DictationRemembering, `learn_styles`, on); said the first three times.
    fn remember(&mut self, d: &Delivered) {
        let c = cfg();
        if d.start_app.is_empty() || c.get("learn_styles").and_then(Value::as_bool) == Some(false) {
            return;
        }
        let (mut structured, mut translated) = (false, false);
        // Structured switched on but no list came of it (no cloud model, the pass fell back): nothing to remember —
        // the app must not be left "structured" by a take that wasn't
        if let Some(style) = d.style.filter(|s| *s != Style::Structured || d.list) {
            if let Some(v) = super::prefs::remember::style(style, d.style_toggles, c.get("styles"), &d.start_app) {
                structured = v["apps"][&d.start_app] == "structured";
                let _ = super::commands::set_dictation("styles", v);
            }
        }
        // translate switched on and nothing was translated (no service, it failed): not remembered either
        let translate_ok = !d.translate || d.translated;
        if let Some(v) = translate_ok.then(|| super::prefs::remember::translate(d.translate, d.translate_toggles, c.get("translate"), &d.start_app)).flatten() {
            translated = d.translate;
            let _ = super::commands::set_dictation("translate", v);
        }
        let shown = c.get("remember_hint_shown").and_then(Value::as_i64).unwrap_or(0);
        let Some((msg, keys_)) = remembered_line("dictation.remember.saved", structured, translated) else { return };
        if shown >= 3 {
            return;
        }
        let _ = super::commands::set_dictation("remember_hint_shown", json!(shown + 1));
        say(&self.app, msg, json!({"app": d.start_app_name, "press": self.press_of(keys_)}), keys::NOTICE, 4000, None, false);
    }

    /// A take starts with something remembered and the app was quiet for an hour (or not used since launch): say so,
    /// while it listens — a translation left on in yesterday's chat must not go out unnoticed.
    fn remind_remembered(&mut self, app: &str, name: &str, base: Style, translate: bool) {
        if app.is_empty() || cfg().get("learn_styles").and_then(Value::as_bool) == Some(false) {
            return;
        }
        let since = self.last_take_in.get(app).map(|t| t.elapsed().as_secs_f64());
        if !super::prefs::remember::remind(since) {
            return;
        }
        let learned = cfg()
            .pointer("/styles/learned")
            .and_then(Value::as_array)
            .is_some_and(|a| a.iter().any(|x| x.as_str() == Some(app)));
        let structured = learned && base == Style::Structured;
        if !structured && !translate {
            return;
        }
        let Some((msg, keys_)) = remembered_line("dictation.remember.kept", structured, translate) else { return };
        self.last_take_in.insert(app.to_string(), Instant::now());
        say(&self.app, msg, json!({"app": name, "press": self.press_of(keys_)}), keys::STYLE, 4000, None, false);
    }

    /// The once-a-day notices after a typed take: cloud polish's key refused, a weaker speech model than the
    /// recommended one ran. → whether one was said.
    fn notice_after(&mut self, d: &Delivered) -> bool {
        if d.polish_cloud_error.as_deref() == Some("auth") && !said_today("polish_cloud_key") {
            mark_said("polish_cloud_key");
            say(&self.app, "dictation.toast.polish_cloud_key", json!({}), keys::NOTICE, 6000,
                Some(("dictation.cloud".to_string(), "dictation.translate.toast.setup")), true);
            return true;
        }
        // cloud polish unreachable (offline, a proxy refusing, out of quota): the words went in as said — once an hour,
        // so a whole afternoon offline isn't one line per take
        let offline = matches!(d.polish_cloud_error.as_deref(), Some("network" | "timeout" | "rate_limited" | "server"));
        if offline {
            static SAID: Mutex<Option<Instant>> = Mutex::new(None);
            let mut at = SAID.lock().unwrap();
            if at.is_none_or(|t| t.elapsed() > Duration::from_secs(3600)) {
                *at = Some(Instant::now());
                let msg = if d.polish_cloud_error.as_deref() == Some("rate_limited") { "dictation.toast.polish_quota" } else { "dictation.toast.polish_offline" };
                say(&self.app, msg, json!({}), keys::NOTICE, 6000,
                    Some(("dictation.cloud".to_string(), "dictation.translate.toast.setup")), true);
                return true;
            }
        }
        let weaker = super::commands::MODELS
            .lock()
            .unwrap()
            .as_ref()
            .is_some_and(|v| super::flow::speech_models::weaker_model_ran(v, d.asr_model.as_deref()));
        if weaker && !said_today("asr_fallback") {
            mark_said("asr_fallback");
            // the button says what it brings and what it costs ("Download (950 MB)"), as the no-model line's does
            // two statements: `model_size` takes the same lock, and in one the first is still held (no dictation ever again, 2026-12-11)
            let get = super::commands::MODELS.lock().unwrap().as_ref().and_then(super::flow::speech_models::to_get);
            let size = get.and_then(|(id, _)| model_size(&id));
            let mut op = json!({"op": "toast", "kind": "dictation", "msg": "dictation.toast.weaker_asr", "vars": {}, "key": keys::NOTICE, "ms": 6000,
                                "passive": true, "action": {"a": "dictation.download", "label": "dictation.toast.no_model.action"}});
            if let Some(m) = keys::mark("dictation.toast.weaker_asr") {
                op["mark"] = json!(m);
            }
            if let Some(sz) = size {
                op["action"]["label"] = json!("dictation.toast.no_model.action_size");
                op["action"]["vars"] = json!({"size": sz});
            }
            *LAST_TOAST.lock().unwrap() = Some((Instant::now(), 6000));
            island::send(&self.app, op);
            return true;
        }
        false
    }

    /// The cloud-polish reminder: once ever, after 10 typed takes, with no cloud service connected (Windows has no
    /// polish of its own: without one the words go in as heard).
    fn remind_cloud(&mut self, takes: i64, d: &Delivered) {
        let c = cfg();
        let shown = c.get("cloud_hint_shown").and_then(Value::as_bool) == Some(true) || c.get("cloud_hint").and_then(Value::as_bool) == Some(false);
        let cloud = super::cloud::payload("polish").is_some();
        let in_blurt = d.exe.as_deref().is_some_and(|e| apps::stem(e) == apps::stem(&std::env::current_exe().map(|p| p.to_string_lossy().to_string()).unwrap_or_default()));
        if !super::flow::CloudReminder::due(takes, shown, cloud, in_blurt, d.had_line, toast_idle() && self.take.is_none()) {
            return;
        }
        let _ = super::commands::set_dictation("cloud_hint_shown", json!(true));
        say(&self.app, "dictation.cloud.hint", json!({}), keys::NOTICE, (super::flow::CloudReminder::SECONDS * 1000.0) as u64,
            Some(("dictation.cloud".to_string(), "dictation.cloud.hint.setup")), true);
    }

    fn show(&self) {
        let st = if let Some(t) = &self.take {
            json!({"phase": "listening", "elapsed": t.started.elapsed().as_secs_f64(), "at": 0, "edit": t.edit.is_some(),
                   "style": if t.style == Style::Structured { "structured" } else { "light" }, "translate": t.translate,
                   "target": t.translate.then(|| flow::ear_target(cfg().get("translate_target").and_then(Value::as_str).unwrap_or("auto")))})
        } else if self.edits.job.is_some() {
            json!({"phase": "polishing", "elapsed": 0, "at": 0})
        } else if !self.flight.is_empty() {
            json!({"phase": "transcribing", "elapsed": 0, "at": 0})
        } else {
            Value::Null
        };
        *KEY_NAME.lock().unwrap() = self.key_name().unwrap_or_default();
        crate::onboarding::take(&self.app, self.take.is_some());
        *ISLAND.lock().unwrap() = Some(st);
        island::refresh(&self.app);
    }
}

/// The app in front, `exe`, is a terminal: by its program, or by its window.
fn is_terminal(exe: Option<&str>) -> bool {
    apps::is_terminal(exe) || ins::is_console()
}

/// The field around the cursor in the app in front (never a password field), and the window's title.
fn read_context(front: Option<&Front>) -> Option<Context> {
    let me = std::process::id();
    let f = front.filter(|f| f.pid != me)?;
    let focus = ins::focus_read(true)?;
    if focus.password || (focus.pid != 0 && focus.pid != f.pid) {
        return None;
    }
    let mut c = match focus.field {
        Some(fd) if fd.cursor_known => Context::around(&fd.text, fd.sel_start, fd.sel_len),
        // a value without a cursor to read: the text is taken as what comes before it
        Some(fd) => Context::around(&fd.text, usize::MAX, 0),
        None => Context::default(),
    };
    // a terminal's text goes on below the prompt, with nothing on it: the line the cursor is on is the last one with words
    if is_terminal(Some(&f.exe)) {
        c.before.truncate(c.before.trim_end_matches(['\r', '\n', ' ']).len());
    }
    c.title = ins::window_title(f.hwnd);
    c.app = Some(apps::stem(&f.exe));
    // saved info out of it, its name instead: the field's text goes to models, some of them a service's
    let items = saved::load();
    for s in [&mut c.before, &mut c.after, &mut c.selection] {
        *s = saved::mask(s, &items);
    }
    (!c.is_empty()).then_some(c)
}

/// The last dictations into the same app, for the cloud model: they name what the user is talking about. Only with "Use the
/// text around the cursor" on.
fn recent(exe: Option<&str>, context_on: bool) -> Vec<String> {
    let Some(exe) = exe.filter(|_| context_on) else { return vec![] };
    let items = saved::load();
    super::history::recent(exe).iter().map(|t| saved::mask(t, &items)).collect()
}

/// The microphone wouldn't open: "Microphone access not allowed · Open settings" when Windows' privacy switches say
/// no (the Mac's capture.voice.mic_denied), else "Microphone unavailable · Change mic…" — the same way out as the
/// silent-mic line (the mic may be unplugged or another app holds it; Settings → Dictation → Microphone picks another).
fn mic_unavailable(app: &AppHandle) {
    if crate::onboarding::onboarding_mic()["access"] == "denied" {
        say(app, "dictation.toast.mic_denied", json!({}), keys::TAKE, 6000, Some(("dictation.open:privacy".into(), "dictation.toast.mic_settings")), false);
    } else {
        say(app, "dictation.toast.mic", json!({}), keys::TAKE, 6000, Some(("dictation.mic".into(), "dictation.toast.nothing.change")), false);
    }
}

/// A double tap's Return didn't go in: why, so the user doesn't think the message went.
fn send_skipped(app: &AppHandle, why: Option<&str>) {
    let msg = match why {
        Some("no_accessibility") => "dictation.toast.not_sent.elevated",
        Some("secure_input") => "dictation.toast.not_sent.secure",
        Some("not_pasted") => "dictation.toast.not_sent.copied",
        Some("runaway") => "dictation.toast.not_sent.runaway",
        _ => "dictation.toast.not_sent",
    };
    say(app, msg, json!({}), keys::TAKE, 3000, None, false);
}

/// A piece after a hard cut (no pause found within the longest piece) starts with words the one before already has.
pub(super) fn after_hard_cut(hard: &[bool], texts: &[Option<String>], i: usize, s: String) -> String {
    match (i.checked_sub(1).and_then(|p| hard.get(p)), i.checked_sub(1).and_then(|p| texts.get(p))) {
        (Some(true), Some(Some(prev))) => stitch::drop_overlap(prev, &s),
        _ => s,
    }
}

/// What a take's stream thread gets.
enum StreamMsg {
    /// the field's text before the cursor: the stream's header goes now (or after 0.4 s without one)
    Header(String),
    Pcm(Vec<f32>),
    /// key-up: the answer
    End,
    /// key-up with nothing said: no answer wanted
    Drop,
}

/// A take streamed while it is said (`speech_models::streams`; server.rs `Stream`). Its answer comes back as the take's whole
/// recording (`Slot::Whole`); "stream_failed" when it couldn't be opened (the engine then sends the recording whole).
/// The engine dropping the channel (Esc) resets the connection: the session ends unanswered.
fn stream_take(app: AppHandle, back: Sender<Msg>, n: u64, rx: Receiver<StreamMsg>, mut header: Value) {
    std::thread::spawn(move || {
        let mut pending: Vec<f32> = vec![];
        let t0 = Instant::now();
        // the header waits a moment for the field's text (read at the start, in parallel)
        let mut ended: Option<bool> = None;
        loop {
            let left = Duration::from_millis(400).saturating_sub(t0.elapsed());
            match rx.recv_timeout(left) {
                Ok(StreamMsg::Header(b)) => {
                    if !b.is_empty() {
                        header["before"] = json!(b);
                    }
                    break;
                }
                Ok(StreamMsg::Pcm(x)) => pending.extend(x),
                Ok(StreamMsg::End) => {
                    ended = Some(true);
                    break;
                }
                Ok(StreamMsg::Drop) | Err(RecvTimeoutError::Disconnected) => return,
                Err(RecvTimeoutError::Timeout) => break,
            }
        }
        let runner = app.state::<AppState>().runner();
        let _ = server::ensure(&runner, server::ASR, "transcribe.py", &ASR_ARGS);
        let opened = server::wait_ready(server::ASR, Duration::from_secs(20)).then(|| server::Stream::open(server::ASR, &header)).flatten();
        let Some(mut st) = opened else {
            // drain until the end, then ask for the whole recording
            while ended.is_none() {
                match rx.recv() {
                    Ok(StreamMsg::End) => ended = Some(true),
                    Ok(StreamMsg::Drop) | Err(_) => return,
                    _ => {}
                }
            }
            let _ = back.send(Msg::Heard(n, Slot::Whole, Err("stream_failed".into()), 0));
            return;
        };
        let mut ok = st.send(&pending);
        let audio = pending.len() as f64 / SR as f64;
        let mut seconds = audio;
        while ended.is_none() {
            match rx.recv() {
                Ok(StreamMsg::Pcm(x)) => {
                    seconds += x.len() as f64 / SR as f64;
                    ok = ok && st.send(&x);
                }
                Ok(StreamMsg::End) => ended = Some(true),
                Ok(StreamMsg::Header(_)) => {}
                Ok(StreamMsg::Drop) | Err(_) => return st.cancel(),
            }
        }
        if !ok {
            let _ = back.send(Msg::Heard(n, Slot::Whole, Err("stream_failed".into()), 0));
            return;
        }
        let t_up = Instant::now();
        // as long as the whole recording gets: the service's own wait after key-up and its backlog are shorter
        let wait = Duration::from_secs_f64(AsrFailure::server_timeout(seconds));
        let r = match st.finish(wait, &|| dropped(n)) {
            Some(v) if v["ok"] == json!(true) => Ok(v["text"].as_str().unwrap_or("").trim().to_string()),
            // the choice changed since the take began: this model wants the recording whole
            Some(v) if v["code"] == json!("usage") => Err("stream_failed".into()),
            Some(v) => Err(v["code"].as_str().unwrap_or("error").to_string()),
            None if dropped(n) => Err("cancelled".into()),
            None => Err("timeout".into()),
        };
        let _ = back.send(Msg::Heard(n, Slot::Whole, r, t_up.elapsed().as_millis() as u64));
    });
}

/// The field as the speech model gets it: `before` the last 300 characters before the cursor (a model with
/// field_context_chars hears them), `hint` the window's title and the text around the cursor (only which of the user's
/// words appear in it is used: their order in the model's word list), `app` the app's name, named to the model before
/// the words (飞书 → 会话, not 绘画; Windows PowerShell → git, not get). The Mac sends the same three.
#[derive(Clone, Debug, Default)]
pub(super) struct AsrCtx {
    pub(super) before: String,
    pub(super) hint: String,
    pub(super) app: String,
}

/// Takes one of whose pieces came back from a cut repetition loop (`looped`), and the take the speech worker hears now.
static LOOPED: Mutex<Option<HashSet<u64>>> = Mutex::new(None);
thread_local! {
    static LOOPED_NOW: Cell<Option<u64>> = const { Cell::new(None) };
}

/// A job for the speech worker.
struct Job {
    n: u64,
    slot: Slot,
    wav: PathBuf,
    prior: String,
    before: AsrCtx,
    /// a piece's or a window's own file: removed once heard (the whole recording stays)
    temp: bool,
}

/// One worker: pieces and windows are recognised in the order they were said (one warm server, one at a time). A
/// take Esc stopped has its jobs skipped, and one in flight given up on.
fn asr_worker(app: AppHandle, back: Sender<Msg>) -> Sender<Job> {
    let (tx, rx) = channel::<Job>();
    std::thread::spawn(move || {
        while let Ok(j) = rx.recv() {
            let n = j.n;
            if dropped(n) {
                if j.temp {
                    let _ = std::fs::remove_file(&j.wav);
                }
                continue;
            }
            let t0 = Instant::now();
            let runner = app.state::<AppState>().runner();
            let give_up = move || dropped(n);
            LOOPED_NOW.with(|c| c.set(Some(n)));
            let mut r = recognise_with(&runner, &j.wav, &j.prior, Some("dictation"), &j.before, Some(&give_up));
            // a piece that failed is heard once more (by a new server when the old one hung) before the take gives up on
            // its pieces: an hour heard whole again takes minutes
            if j.temp && r.as_ref().err().is_some_and(|c| !AsrFailure::definite(Some(c))) && !dropped(n) {
                r = recognise_with(&runner, &j.wav, &j.prior, Some("dictation"), &j.before, Some(&give_up));
            }
            LOOPED_NOW.with(|c| c.set(None));
            if j.temp {
                let _ = std::fs::remove_file(&j.wav);
            }
            if back.send(Msg::Heard(n, j.slot, r, t0.elapsed().as_millis() as u64)).is_err() {
                break;
            }
        }
    });
    tx
}

/// Seconds of audio in one of our wavs (16-bit mono 16 kHz, mic.rs `write_wav`).
fn wav_seconds(wav: &Path) -> f64 {
    std::fs::metadata(wav).map_or(0.0, |m| m.len().saturating_sub(44) as f64 / (2.0 * SR as f64))
}

/// One piece through the warm server. `purpose` "dictation" (its model, Only my voice); None: the loaded model as is
/// (a voice note).
pub(super) fn recognise(
    runner: &crate::scripts::Runner,
    wav: &std::path::Path,
    prior: &str,
    purpose: Option<&str>,
) -> Result<String, String> {
    recognise_with(runner, wav, prior, purpose, &AsrCtx::default(), None)
}

/// A whole note, with the model as it is loaded.
pub fn recognise_note(runner: &crate::scripts::Runner, wav: &std::path::Path) -> Result<String, String> {
    recognise(runner, wav, "", None)
}

/// A note's piece or window: heard once more when it failed (by a new server when the old one hung), before the note
/// gives up on its pieces and has the whole recording heard.
pub(super) fn recognise_piece(runner: &crate::scripts::Runner, wav: &std::path::Path, prior: &str) -> Result<String, String> {
    recognise(runner, wav, prior, None).or_else(|code| {
        if AsrFailure::definite(Some(&code)) { Err(code) } else { recognise(runner, wav, prior, None) }
    })
}

/// `recognise` with the field's text before the cursor (`before`: a model with `field_context_chars` hears it; the
/// server neither logs it nor answers it back) and a way to give up while the answer is out (Esc).
pub(super) fn recognise_with(
    runner: &crate::scripts::Runner,
    wav: &std::path::Path,
    prior: &str,
    purpose: Option<&str>,
    field: &AsrCtx,
    give_up: Option<&dyn Fn() -> bool>,
) -> Result<String, String> {
    if !server::running(server::ASR) {
        // started for this take: its model loads first (a take waiting now says "Loading the speech model")
        ASR_LOADING.store(true, SeqCst);
        if let Err(e) = server::ensure(runner, server::ASR, "transcribe.py", &ASR_ARGS) {
            ASR_LOADING.store(false, SeqCst);
            return Err(e);
        }
    }
    // the server answers once its model is loaded (the preload comes before its first answer); a cold load can take
    // up to a minute on a slow disk
    let ready = server::wait_ready(server::ASR, Duration::from_secs(45));
    ASR_LOADING.store(false, SeqCst);
    if !ready {
        return Err("asr_slow".into());
    }
    let language = cfg()
        .get("language")
        .and_then(Value::as_str)
        .unwrap_or("auto")
        .to_string();
    let mut req = json!({"cmd": "note", "wav": wav.to_string_lossy(), "language": language,
                     "vocab": asr_vocab(), "no_download": true, "prior": prior});
    if let Some(p) = purpose {
        req["purpose"] = json!(p);
    }
    for (k, v) in [("before", &field.before), ("hint", &field.hint), ("app", &field.app)] {
        if !v.is_empty() {
            req[k] = json!(v);
        }
    }
    // a model load plus 1.5× the audio at most; a hung server is told well before (server.rs `hung`)
    let timeout = Duration::from_secs_f64(AsrFailure::server_timeout(wav_seconds(wav)));
    match server::call(server::ASR, &req, timeout, give_up) {
        Some(v) if v["ok"] == json!(true) => {
            // the speech model looped and the server cut it (transcribe.py FunAsrOnnx): words may be missing — the
            // take is typed, but a double tap never sends it
            if v["looped"] == json!(true) {
                if let Some(n) = LOOPED_NOW.with(|c| c.get()) {
                    LOOPED.lock().unwrap().get_or_insert_with(HashSet::new).insert(n);
                }
            }
            Ok(v["text"].as_str().unwrap_or("").trim().to_string())
        }
        Some(v) => Err(v["code"].as_str().unwrap_or("error").to_string()),
        None if give_up.is_some_and(|g| g()) => Err("cancelled".into()),
        None => Err("asr_slow".into()),
    }
}

/// One worker: takes are typed in the order they were said.
fn paste_worker(app: AppHandle, back: Sender<Msg>) -> Sender<Done> {
    let (tx, rx) = channel::<Done>();
    std::thread::spawn(move || {
        while let Ok(d) = rx.recv() {
            // "Polishing" only where something will: without a service the take is typed as it was heard (the key's store is
            // asked: not under the lock)
            let polishing = d.translate || polishes(d.style);
            {
                let mut l = line().lock().unwrap();
                l.queued.retain(|x| x != &d.id);
                if l.cancelled.remove(&d.id) {
                    // Esc stopped it while it waited: Undo hears it again
                    l.skipped.insert(d.id.clone());
                    drop(l);
                    let _ = back.send(Msg::Delivered(Delivered {
                        id: d.id.clone(),
                        result: "cancelled".into(),
                        stopped_at: Some(d.stopped_at),
                        ..Delivered::default()
                    }));
                    continue;
                }
                l.current = Some(d.id.clone());
                l.polishing = polishing;
                l.working = true;
                l.skip_polish = false;
                l.send_cancelled = false;
            }
            island::refresh(&app);
            let out = deliver(&app, d);
            {
                let mut l = line().lock().unwrap();
                l.current = None;
                l.polishing = false;
                l.working = false;
                l.send.remove(&out.id);
            }
            let _ = back.send(Msg::Delivered(out));
            island::refresh(&app);
        }
    });
    tx
}

/// Ctrl+V of `text` into the app in front, then — once the field shows it (`before`: the field read just before; None:
/// it can't be read) — `on_return` (a double tap's Return) and the user's clipboard back: Return at 0.6 s at the
/// latest, the clipboard 0.15 s after the text was seen, else after 1.5 s (`landing`). → when the text was seen.
fn paste_and_land(text: &str, before: Option<&ins::Field>, on_return: &mut dyn FnMut()) -> Option<f64> {
    let saved = ins::save();
    ins::set_text(text);
    let seq = ins::sequence();
    std::thread::sleep(Duration::from_millis(30));
    ins::paste_keys();
    let t0 = Instant::now();
    let mut seen: Option<f64> = None;
    let mut gave_up = before.is_none();
    let mut returned = false;
    loop {
        let t = t0.elapsed().as_secs_f64();
        if !gave_up && seen.is_none() {
            if let (Some(b), Some(now)) = (before, ins::field_text()) {
                if landing::landed(&b.text, b.sel_start, b.sel_len, &now, text) {
                    seen = Some(t0.elapsed().as_secs_f64());
                }
            }
            if seen.is_none() && t >= landing::CONFIRM_TIMEOUT {
                gave_up = true;
            }
        }
        let t = t0.elapsed().as_secs_f64();
        if !returned && (seen.is_some() || t >= landing::return_after(None)) {
            returned = true;
            on_return();
        }
        if returned && (seen.is_some() || gave_up) && t >= landing::restore_after(seen) {
            break;
        }
        if t > landing::CONFIRM_TIMEOUT + 1.0 {
            break;
        }
        std::thread::sleep(Duration::from_secs_f64(landing::POLL));
    }
    // the clipboard changed since (the user copied something): theirs stays
    if ins::sequence() == seq {
        ins::restore(&saved);
    }
    seen
}

/// A service polishes a take of this style (`polish` returns the words as they are otherwise).
fn polishes(style: Style) -> bool {
    style.polishes() && cfg().get("polish").and_then(Value::as_str) != Some("off") && super::cloud::payload("polish").is_some()
}

/// The take that was copied because GNOME hadn't allowed typing yet, and the app it was for (its pid; 0: not known).
#[cfg(target_os = "linux")]
static UNTYPED: std::sync::Mutex<Option<(String, u32)>> = std::sync::Mutex::new(None);

/// GNOME's Remote Desktop question, with what to do in it on the island while it is open: its switch is off, and Share does
/// nothing before it is on. Allowed: the take that waited goes in where it was meant to.
#[cfg(target_os = "linux")]
fn allow_typing(app: &AppHandle) {
    static OPEN: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    if OPEN.swap(true, SeqCst) {
        return;
    }
    let parent = crate::mainwin::x11_id_off_main(app, "blurt-overlay-island").or_else(|| crate::mainwin::x11_id_off_main(app, "main"));
    say(app, "dictation.toast.typing_how", json!({}), keys::TAKE, 120_000, None, false);
    let answer = ins::request_access(parent);
    OPEN.store(false, SeqCst);
    let again = || Some(("dictation.allow_typing".to_string(), "dictation.toast.allow_typing"));
    match answer {
        Ok(()) => {}
        Err(e) if e == "no_keyboard" => return say(app, "dictation.toast.typing_interaction_off", json!({}), keys::TAKE, 8000, again(), false),
        Err(_) => return say(app, "dictation.toast.typing_not_allowed", json!({}), keys::TAKE, 5000, None, false),
    }
    let Some((text, pid)) = UNTYPED.lock().unwrap().take() else {
        return say(app, "dictation.toast.typing_allowed", json!({}), keys::TAKE, 3000, None, false);
    };
    // the dialog goes, and the app it was over has the keyboard again
    let back = |pid: u32| ins::front().is_some_and(|f| f.pid == pid);
    let since = Instant::now();
    while pid != 0 && !back(pid) && since.elapsed() < Duration::from_secs(2) {
        std::thread::sleep(Duration::from_millis(50));
    }
    std::thread::sleep(Duration::from_millis(400));
    if pid != 0 && !back(pid) {
        // something else is in front now: the text stays on the clipboard
        return say(app, "dictation.toast.copied", json!({}), keys::TAKE, 4000, None, false);
    }
    drop_toasts(app, &[keys::TAKE]);
    let focus = ins::focus_read(true);
    if live_words() {
        island::send(app, json!({"op": "live", "text": text, "typed": true}));
        clear_words(app, false);
    }
    paste_and_land(&text, focus.as_ref().and_then(|f| f.field.as_ref()), &mut || {});
}

/// The words a take put under the island go after a moment. Only these: a take may have begun since.
fn clear_words(app: &AppHandle, held: bool) {
    let app = app.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(1500));
        island::send(&app, json!({"op": "live", "text": "", "typed": true, "held": held}));
    });
}

/// Polish, paste, the one line about it, the history.
fn deliver(app: &AppHandle, d: Done) -> Delivered {
    let runner = app.state::<AppState>().runner();
    // the take's one limit (hurry.rs): the words came in by now, polish gets what is left of it
    let until = d.hurry.map(|h| Instant::now() + Duration::from_secs_f64(h.left(d.stopped_at.elapsed().as_secs_f64(), 0.0)));
    // "Still polishing… Esc types it unpolished": 3 s after the stop — not when the limit types it just then
    let slow_at = d.stopped_at + Duration::from_secs_f64(flow::SLOW_AFTER);
    if until.is_none_or(|u| u > slow_at + Duration::from_secs(1)) {
        let (app2, id, cancel) = (app.clone(), d.id.clone(), d.cancel_label.clone());
        std::thread::spawn(move || {
            if let Some(w) = slow_at.checked_duration_since(Instant::now()) {
                std::thread::sleep(w);
            }
            let still = {
                let l = line().lock().unwrap();
                l.current.as_deref() == Some(id.as_str()) && l.polishing && !l.skip_polish
            };
            if still {
                say_slow(&app2, "dictation.toast.slow.polish", cancel);
            }
        });
    }
    let t_polish = Instant::now();
    // the app the text goes into: the one in front now (the user may have switched meanwhile)
    let now = ins::front();
    let exe = now.as_ref().map(|f| f.exe.clone()).or_else(|| d.front.as_ref().map(|f| f.exe.clone()));
    let skip = || line().lock().unwrap().skip_polish;
    let terminal = is_terminal(exe.as_deref());
    let ask = Ask {
        context: d.context.as_ref(),
        terminal,
        translate: d.translate,
        recent: recent(d.front.as_ref().map(|f| f.exe.as_str()), cfg().get("context").and_then(Value::as_bool) != Some(false)),
        until,
        give_up: Some(&skip),
        ..Ask::new(exe.as_deref(), d.style)
    };
    let mut p = if d.sections.is_empty() { polish(&runner, &d.raw, &ask) } else { polish_parts(&runner, &d, &ask) };
    translate(&runner, &mut p, &ask);
    {
        let mut l = line().lock().unwrap();
        l.polishing = false;
        l.working = false;
    }
    // saved info the take names, put in here: after everything a model or a service sees
    if !p.translated {
        p.text = fill_saved(&d.id, &p.text);
    }
    // a terminal's text is one line, an editor keeps its line breaks, a chat has no blank lines
    let (laid, layout) = super::layout::apply(&p.text, apps::category(exe.as_deref()), terminal, p.list);
    p.text = laid;
    let mut text = p.text.clone();
    let polish_ms = t_polish.elapsed().as_millis() as u64;

    // the paste
    let me = std::process::id();
    let now = ins::front();
    let ours = now.as_ref().is_some_and(|f| f.pid == me);
    let blocked = now.as_ref().is_some_and(|f| !ours && ins::blocks_input(f.pid));
    let focus = if ours { None } else { ins::focus_read(true) };
    let mut sit = Situation::new(now.is_some(), ours, false, !blocked);
    if let Some(f) = &focus {
        sit.focus_secure = f.password;
        sit.focus_is_text = f.editable;
    }
    let no_field = focus.as_ref().is_some_and(|f| f.editable == Some(false));
    let password = focus.as_ref().is_some_and(|f| f.password);
    let decision = paste_policy::decide(&sit);
    // nothing can be typed before GNOME allows it, whether or not the app in front could be told (Blurt's own window
    // too): that is the reason said
    #[cfg(target_os = "linux")]
    let decision = match decision {
        Decision::Copy { .. } | Decision::Own if !ins::has_access() => Decision::Copy { reason: "no_accessibility" },
        d => d,
    };
    // fitted into the field at the cursor (fit.rs: the words that repeat the field go, punctuation and spacing follow
    // the sentence); a field that can't be read gets the text as it is — nothing in the field is ever changed
    let field = focus.as_ref().and_then(|f| f.field.as_ref()).filter(|f| f.cursor_known);
    let mut fitted: Vec<&'static str> = layout.into_iter().collect();
    if let (Some(f), true, Decision::Paste { .. }) = (field, cfg().get("context").and_then(Value::as_bool) != Some(false), decision) {
        let c = Context::around(&f.text, f.sel_start, f.sel_len);
        // the field's sentence goes on before the cursor: a transcript heard in lower case keeps it (polish's model
        // already lowered a capital that only started a sentence)
        let cased = if !p.list && !p.translated && stitch::mid_sentence(&c.before) { stitch::keep_case(&d.raw, &text) } else { text.clone() };
        let (t, ch) = super::fit::fit_at_cursor(&cased, &c.before, &c.after, p.list);
        fitted.extend(ch);
        if cased != text {
            fitted.push("capital");
        }
        text = t;
    }
    remember_text(&d.id, &text);
    let asked = Cell::new(false);
    let sent = Cell::new(false);
    let skip_why: Cell<Option<&'static str>> = Cell::new(None);
    let wants_send = || {
        let l = line().lock().unwrap();
        !l.send_cancelled && (d.send || l.send.contains(&d.id))
    };
    // far more characters than anyone says in this time: the speech model looped (Fun-ASR-Nano did: 2,000+ characters
    // for 6 s). Typed, so nothing is lost, but never sent on a double tap — a chat must not receive it.
    let runaway = d.looped || flow::SpeechLoop::looped(d.raw.chars().count(), d.duration);
    let mut confirmed = true;
    let mut copy_reason: Option<&'static str> = None;
    // the island shows what is typed for a moment — what a double tap would now send (not with its ✓ where no field
    // takes it: the line that keeps the text says so instead)
    let typed = matches!(decision, Decision::Paste { .. } | Decision::Own);
    if !no_field && live_words() {
        island::send(app, json!({"op": "live", "text": text, "typed": typed, "held": !typed}));
    }
    // a computer's window of ours in front, connected: typed on that computer instead
    let remote = ours && crate::viewer::type_on_remote(&text);
    // for a voice edit: where this goes, and what was typed or clicked until now
    let (key, touches) = (ins::front_key(), super::edit::touches());
    let mut seen = None;
    let result: &str = if remote { "pasted" } else { match decision {
        Decision::Paste { confirmed: c } => {
            let mut on_return = || {
                if !wants_send() {
                    return;
                }
                asked.set(true);
                if runaway {
                    skip_why.set(Some("runaway"));
                    return;
                }
                match send_policy::queued(true, no_field) {
                    send_policy::Decision::Press => match send_policy::decide(true, false, password, !blocked) {
                        send_policy::Decision::Press => {
                            ins::press_return();
                            super::edit::touch(); // sent: it isn't at the cursor any more
                            sent.set(true);
                        }
                        send_policy::Decision::Skip { reason } => skip_why.set(Some(reason)),
                    },
                    send_policy::Decision::Skip { reason } => skip_why.set(Some(reason)),
                }
            };
            seen = paste_and_land(&text, focus.as_ref().and_then(|f| f.field.as_ref()), &mut on_return);
            // the field showing the text confirms it, whatever its role
            confirmed = c || seen.is_some();
            "pasted"
        }
        Decision::Own => {
            // one of Blurt's own windows (the Welcome's Try it box): its field gets the text; no Return there
            let mut none = || {
                if wants_send() {
                    asked.set(true);
                    skip_why.set(Some("blurt_in_front"));
                }
            };
            paste_and_land(&text, None, &mut none);
            "pasted"
        }
        Decision::Hold { .. } => {
            asked.set(wants_send());
            "held"
        }
        Decision::Copy { reason } => {
            ins::set_text(&text);
            copy_reason = Some(reason);
            asked.set(wants_send());
            "copied"
        }
    } };
    // Blurt on the phone: what the take typed, with 修改 beside it. Sent already: nothing is left there to change
    if !no_field && !sent.get() {
        crate::remote::typed(&text);
    }
    clear_words(app, !typed);

    // one line about how it went (never two that replace each other in one frame)
    let id = d.id.clone();
    let copy = || Some((format!("dictation.copy:{id}"), "dictation.toast.copy"));
    let line_ = DeliveredLine::line(result, asked.get() && !sent.get(), confirmed, no_field);
    match line_ {
        #[cfg(target_os = "linux")]
        DeliveredLine::Copied if copy_reason == Some("no_accessibility") => {
            // no Remote Desktop access yet: copied, and typed after all once GNOME's question is answered (`allow_typing`)
            *UNTYPED.lock().unwrap() = Some((text.clone(), now.as_ref().map_or(0, |f| f.pid)));
            // the first such take of a run asks at once: the user just tried to dictate, the dialog is expected
            static ASKED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
            match INBOX.get() {
                Some(tx) if !ASKED.swap(true, SeqCst) => {
                    let _ = tx.send(Msg::Action("dictation.allow_typing".into()));
                }
                _ => say(app, "dictation.toast.copied.no_typing", json!({}), keys::TAKE, 8000,
                    Some(("dictation.allow_typing".to_string(), "dictation.toast.allow_typing")), false),
            }
        }
        DeliveredLine::Copied if copy_reason == Some("no_accessibility") => {
            // UIPI: the window in front runs as administrator and Blurt doesn't
            say(app, "dictation.toast.copied.elevated", json!({}), keys::TAKE, 4000, None, false);
        }
        DeliveredLine::Copied | DeliveredLine::CopiedNotSent => {
            if let Some(k) = line_.copy_key() {
                say(app, k, json!({}), keys::TAKE, (line_.copy_seconds() * 1000.0) as u64, None, false);
            }
        }
        DeliveredLine::NotSent => send_skipped(app, skip_why.get()),
        DeliveredLine::Held => say(app, "dictation.toast.secure_held", json!({}), keys::TAKE, 6000, copy(), false),
        DeliveredLine::PastedUnsure => {
            say(app, "dictation.toast.pasted_unsure", json!({}), keys::TAKE, 3000, Some((format!("dictation.copy:{id}"), "dictation.toast.copy_again")), false)
        }
        // the focus isn't a text field: the island keeps the text (its start) with Copy until the next take
        DeliveredLine::NoField => say(
            app,
            "dictation.toast.no_field",
            json!({"text": KeptText::preview(&text)}),
            keys::TAKE,
            60_000,
            copy(),
            false,
        ),
        DeliveredLine::None => {
            if sent.get() {
                say_sent(app);
            } else if asked.get() && skip_why.get().is_some() {
                // typed, and a double tap asked for Return that didn't go (a looped take, a password field …): say so
                send_skipped(app, skip_why.get());
            } else if let Some(k) = d.translate.then_some(p.translate_error.as_deref()).flatten().map(translate_failed_key) {
                // Ctrl asked for a translation and it didn't happen: the words went in as said — say why
                let action = (k == "dictation.translate.toast.unavailable" || k == "dictation.translate.toast.key")
                    .then(|| ("dictation.cloud".to_string(), "dictation.translate.toast.setup"));
                say(app, k, json!({}), keys::TAKE, 5000, action, false);
            } else if d.style == Style::Structured && p.no_list {
                // Shift asked for a list and the structuring pass fell back: say so, or it looks as if Shift did nothing
                // — and when the cloud couldn't be reached, that is the reason (not the words)
                let msg = match p.cloud_error.as_deref() {
                    Some("network" | "timeout" | "server") => "dictation.toast.polish_offline",
                    Some("rate_limited") => "dictation.toast.polish_quota",
                    Some("auth") => "dictation.toast.polish_cloud_key",
                    _ => "dictation.toast.no_list",
                };
                // the same line and button as the once-an-hour cloud hint: a cloud failure always says where to fix it
                let fix = (msg != "dictation.toast.no_list").then(|| ("dictation.cloud".to_string(), "dictation.translate.toast.setup"));
                say(app, msg, json!({}), keys::TAKE, if msg == "dictation.toast.no_list" { 3000 } else { 5000 }, fix, false);
            }
        }
    }

    // what reformat-last needs, and the watch for the user's fixes (only where the field could be read)
    if result == "pasted" && !ours && line_ != DeliveredLine::NoField {
        if let Some(pid) = now.as_ref().map(|x| x.pid) {
            // a field that can't be read: reformat-last copies its versions instead of replacing
            set_last_paste(app, &d, &p, &text, pid, now.as_ref().map(|x| x.exe.clone()), terminal, field.map_or(0, |f| f.sel_start));
            // (a take with saved info in it isn't learned from: an address fixed by hand is no word for the list)
            let learns = cfg().get("learn").and_then(Value::as_bool) != Some(false) && saved::mask(&text, &saved::load()) == text;
            if let Some(f) = field.filter(|_| learns) {
                start_watch(app, pid, &text, f.sel_start);
            }
        }
    }
    let typed = now.as_ref().filter(|_| result == "pasted" && !no_field && !remote).map(|f| super::edit::Typed {
        text: text.clone(),
        earlier: String::new(),
        front: key,
        touches,
        landed: !ours && !sent.get() && edit::landed(f, seen.is_some(), &text),
    });
    let into = now.as_ref().or(d.front.as_ref());
    let total_ms = d.stopped_at.elapsed().as_millis() as u64;
    history(&d, &p, &text, into, result, total_ms, polish_ms, &fitted);
    // record.dictation.keep_audio off: the recording goes once the text is in (a failed take keeps its own for Retry)
    if !d.keep_audio {
        let _ = std::fs::remove_file(&d.wav);
    }
    super::history::changed(app);
    let start_exe = d.front.as_ref().map(|f| f.exe.clone()).unwrap_or_default();
    let now_exe = now.as_ref().map(|f| f.exe.clone());
    let had_line = !matches!(line_, DeliveredLine::None) || sent.get() || (d.translate && p.translate_error.is_some());
    Delivered {
        id: d.id.clone(),
        result: result.to_string(),
        sent: sent.get(),
        send_asked: asked.get(),
        stopped_at: Some(d.stopped_at),
        start_app: apps::stem(&start_exe),
        start_app_name: d.front.as_ref().map(display_name).unwrap_or_default(),
        app_changed: now_exe.as_deref().map(apps::stem) != Some(apps::stem(&start_exe)),
        exe: now_exe,
        style: Some(d.style),
        style_toggles: d.style_toggles,
        translate: d.translate,
        translate_toggles: d.translate_toggles,
        asr_model: current_asr_model(),
        polish_cloud_error: p.cloud_error.clone(),
        had_line,
        no_field: line_ == DeliveredLine::NoField,
        translated: p.translated,
        list: p.list,
        typed,
    }
}

/// A long take: its parts as the service laid them out while it was said — as heard where one was refused or isn't back
/// in time — then what came after them.
fn polish_parts(runner: &crate::scripts::Runner, d: &Done, ask: &Ask) -> Polished {
    let until = ask.until.unwrap_or_else(|| Instant::now() + Duration::from_secs(30));
    let (mut head, mut model, mut laid) = (String::new(), None, false);
    for s in &d.sections {
        let skipped = ask.give_up.is_some_and(|g| g());
        match s.answer.wait(if skipped { Instant::now() } else { until }) {
            Some(a) => {
                laid = true;
                model = model.or(a.model);
                head = sections::after(&head, &a.text);
            }
            None => head = sections::after(&head, &s.raw),
        }
    }
    let mut p = polish(runner, &d.tail, ask);
    p.text = sections::after(&head, p.text.trim());
    if laid {
        // not polished only when nothing was
        p.fell_back = false;
        p.model = model.or(p.model);
    }
    if laid || p.polished.is_some() {
        p.polished = Some(p.text.clone());
    }
    p.list = ask.style.structures() && stitch::list_lines(&p.text) >= 2;
    p
}

/// What is kept under the names in a finished text, in their place (saved.rs) — where the cloud model says the sentence
/// wants it and doesn't only talk about it; a name alone needs no model. Most takes name nothing and pass at once. No
/// service, or no answer in time: the words stay.
fn fill_saved(id: &str, text: &str) -> String {
    let items = saved::load();
    let hits = saved::hits(text, &items);
    if hits.is_empty() {
        return text.to_string();
    }
    if saved::alone(text, &hits) {
        return saved::filled(text, &hits, &[true]);
    }
    let Some(cloud) = super::cloud::payload("polish").filter(|_| server::running(server::POLISH)) else { return text.to_string() };
    let t0 = Instant::now();
    let asked: Vec<Value> = hits.iter().map(|h| json!({"before": h.before, "name": h.said, "after": h.after})).collect();
    let r = server::call(server::POLISH, &json!({"cmd": "saved", "items": asked, "cloud": cloud}), Duration::from_secs(2), None);
    let yes: Vec<bool> = r
        .filter(|v| v["ok"] == json!(true))
        .and_then(|v| Some(v["insert"].as_array()?.iter().map(|x| x == &json!(true)).collect()))
        .unwrap_or_default();
    eprintln!("dictation: {id}: {} saved names, {} filled, {} ms", hits.len(), yes.iter().filter(|y| **y).count(), t0.elapsed().as_millis());
    saved::filled(text, &hits, &yes)
}

/// An app's name in a line ("Structured stays on in Notepad"): Windows' own name for it (insert_win `app_name`), else
/// its executable without ".exe".
fn display_name(f: &Front) -> String {
    ins::app_name(f).unwrap_or_else(|| f.exe.trim_end_matches(".exe").trim_end_matches(".EXE").to_string())
}

/// The line for a translation asked for and not made (polish.py's reason): no service, the key refused, out of quota,
/// offline — else "Couldn't translate".
fn translate_failed_key(reason: &str) -> &'static str {
    match reason.trim_start_matches("cloud_") {
        "unavailable" => "dictation.translate.toast.unavailable",
        "auth" => "dictation.translate.toast.key",
        "rate_limited" | "quota" => "dictation.translate.toast.quota",
        "network" | "timeout" | "offline" => "dictation.translate.toast.offline",
        _ => "dictation.translate.toast.failed",
    }
}

/// The model the warm speech server has loaded (the history's `asr_model`, the weaker-model notice).
fn current_asr_model() -> Option<String> {
    server::call(server::ASR, &json!({"cmd": "ping"}), Duration::from_millis(500), None)
        .and_then(|v| v.get("model").and_then(Value::as_str).map(String::from))
}

// ------------------------------------------------------------------ reformat-last (Alt+Shift+L)

/// How a modifier is pressed to switch ("double-tap Shift" / "双击 Shift"), as the settings say.
fn modifier_press(key: &str, double: bool) -> String {
    let zh = crate::l10n::lang() == "zh-Hans";
    match (double, zh) {
        (true, true) => format!("双击 {key}"),
        (false, true) => format!("按 {key}"),
        (true, false) => format!("double-tap {key}"),
        (false, false) => format!("press {key}"),
    }
}

/// A translate target in a line, in the app's language (as the Mac's Dictation.languageName; English is always
/// "English" in the pair, as Settings writes it).
fn language_name(code: &str) -> String {
    let zh = crate::l10n::lang() == "zh-Hans";
    let (z, e) = match code {
        "zh" | "zh-Hans" | "zh-CN" => ("中文", "Chinese"),
        "zh-Hant" | "zh-TW" => ("繁體中文", "Traditional Chinese"),
        "en" => ("English", "English"),
        "ja" => ("日语", "Japanese"),
        "ko" => ("韩语", "Korean"),
        "fr" => ("法语", "French"),
        "de" => ("德语", "German"),
        "es" => ("西班牙语", "Spanish"),
        "pt" => ("葡萄牙语", "Portuguese"),
        "ru" => ("俄语", "Russian"),
        "it" => ("意大利语", "Italian"),
        "vi" => ("越南语", "Vietnamese"),
        other => return other.to_string(),
    };
    (if zh { z } else { e }).to_string()
}

/// A style's name in a line (the Mac's Dictation.styleName).
fn style_name(s: Style) -> &'static str {
    let zh = crate::l10n::lang() == "zh-Hans";
    match (s, zh) {
        (Style::Verbatim, false) => "Verbatim",
        (Style::Light, false) => "Light",
        (Style::Structured, false) => "Structured",
        (Style::Auto, false) => "Auto",
        (Style::Verbatim, true) => "原话",
        (Style::Light, true) => "轻度润色",
        (Style::Structured, true) => "结构化",
        (Style::Auto, true) => "自动",
    }
}

/// The last typed take, for reformat-last (the Mac's DictationLastPaste): its versions, where it went, how to find it
/// again in the field (the text on either side of it).
#[derive(Clone, Debug)]
struct LastPaste {
    id: String,
    /// the app it went into (an executable's stem) and its name for a line
    app: String,
    name: String,
    at: Instant,
    pid: u32,
    exe: Option<String>,
    terminal: bool,
    raw: String,
    light: Option<String>,
    structured: Option<String>,
    structured_tried: bool,
    original: Style,
    current: Style,
    typed: String,
    current_version: String,
    prefix: String,
    suffix: String,
    location: usize,
}

static LAST: Mutex<Option<LastPaste>> = Mutex::new(None);

impl LastPaste {
    /// The take in this style, laid out for its app.
    fn version(&self, s: Style) -> Option<String> {
        let t = match s {
            Style::Verbatim => Some(&self.raw),
            Style::Light => self.light.as_ref(),
            Style::Structured | Style::Auto => self.structured.as_ref(),
        }?;
        let list = s.structures() && stitch::list_lines(t) >= 2;
        Some(super::layout::apply(t, apps::category(self.exe.as_deref()), self.terminal, list).0)
    }

    fn ask(&self, style: Style) -> Ask<'_> {
        Ask { terminal: self.terminal, ..Ask::new(self.exe.as_deref(), style) }
    }

    /// The text around it now, to find it again untouched.
    fn anchor(&mut self) {
        if let Some(t) = ins::field_text() {
            if let Some((p, s, at)) = super::learn::anchors(&t, &self.typed, self.location) {
                self.prefix = p;
                self.suffix = s;
                self.location = at;
            }
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn set_last_paste(app: &AppHandle, d: &Done, p: &Polished, typed: &str, pid: u32, exe: Option<String>, terminal: bool, location: usize) {
    // a translated take has no versions in its own language to cycle through
    if p.translated {
        *LAST.lock().unwrap() = None;
        return;
    }
    let original = if d.style == Style::Auto { if p.list { Style::Structured } else { Style::Light } } else { d.style };
    let light = if d.style.structures() && p.polished.is_some() && p.list { None } else if p.polished.is_some() || p.fell_back { Some(p.text.clone()) } else { None };
    let exe_name = exe.clone().unwrap_or_default();
    let mut lp = LastPaste {
        id: d.id.clone(),
        app: apps::stem(&exe_name),
        name: ins::front().filter(|f| f.pid == pid).map(|f| display_name(&f)).unwrap_or_else(|| exe_name.trim_end_matches(".exe").trim_end_matches(".EXE").to_string()),
        at: Instant::now(),
        pid,
        exe,
        terminal,
        raw: d.raw.clone(),
        light: if original == Style::Verbatim { None } else { light },
        structured: if original == Style::Structured { Some(p.text.clone()) } else { None },
        structured_tried: d.style.structures(),
        original,
        current: original,
        typed: typed.to_string(),
        current_version: p.text.clone(),
        prefix: String::new(),
        suffix: String::new(),
        location,
    };
    lp.anchor();
    // (Auto looked for a list already)
    let chip = original == Style::Light && !d.style.structures() && cfg().get("suggest_lists").and_then(Value::as_bool) != Some(false)
        && stitch::may_hold_list(lp.light.as_deref().unwrap_or(&lp.raw));
    let (id, src, exe) = (lp.id.clone(), lp.light.clone().unwrap_or_else(|| lp.raw.clone()), lp.exe.clone());
    *LAST.lock().unwrap() = Some(lp);
    if chip {
        list_chip(app, id, src, exe, terminal);
    }
}

/// "Sounds like a list · Make a List" (the Mac's ≡ chip): a take typed as prose that may hold a list gets the
/// structuring pass after the paste — the dictation never waits for it — and, when the model made a list, one click (or
/// the reformat key) makes it one. Shown, it counts as "left as prose" for the app's style unless the user takes it.
fn list_chip(app: &AppHandle, id: String, src: String, exe: Option<String>, terminal: bool) {
    let app = app.clone();
    std::thread::spawn(move || {
        let runner = app.state::<AppState>().runner();
        let r = polish(&runner, &src, &Ask { heard: false, terminal, ..Ask::new(exe.as_deref(), Style::Structured) });
        if r.fell_back || r.polished.is_none() || stitch::list_lines(&r.text) < 2 {
            return;
        }
        let (app_stem, name) = {
            let mut g = LAST.lock().unwrap();
            let Some(lp) = g.as_mut().filter(|l| l.id == id && l.current == Style::Light) else { return };
            lp.structured = Some(r.text.clone());
            lp.structured_tried = true;
            (lp.app.clone(), lp.name.clone())
        };
        if super::voice::active() || ISLAND.lock().unwrap().as_ref().is_some_and(|v| v["phase"] == "listening") {
            return;
        }
        let (msg, vars) = match reformat_key() {
            Some(k) => ("dictation.style.chip.key", json!({"key": k})),
            None => ("dictation.style.chip", json!({})),
        };
        say(&app, msg, vars, keys::TAKE, 6000, Some(("dictation.make_list".into(), "dictation.style.chip.action")), false);
        style_signal(&app, &app_stem, &name, &id, Style::Light);
    });
}

fn signals_path() -> PathBuf {
    paths::blurt_home().join("dictation").join("style_signals.json")
}

/// One take's signal for its app's style (style_learn.rs); then, when the app's signals agree and it wasn't asked,
/// the question once ("Format spoken lists in WeChat from now on?", 12 s, unanswered = no).
fn style_signal(app: &AppHandle, app_stem: &str, name: &str, id: &str, style: Style) {
    let c = cfg();
    if app_stem.is_empty() || c.get("learn_styles").and_then(Value::as_bool) == Some(false) {
        return;
    }
    let mut store: Value = std::fs::read_to_string(signals_path()).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(json!({}));
    super::style_learn::record(&mut store, app_stem, id, style);
    let _ = std::fs::write(signals_path(), store.to_string());
    let current = Prefs::from_json(&c).styles.base(Some(app_stem));
    let asked: Vec<String> = c["style_asked"].as_array().map(|a| a.iter().filter_map(|x| x.as_str().map(String::from)).collect()).unwrap_or_default();
    let Some(target) = super::style_learn::suggest(&super::style_learn::signals(&store, app_stem), current, &asked, app_stem) else { return };
    let mut asked = asked;
    asked.push(super::style_learn::ask_key(app_stem, target));
    let _ = super::commands::set_dictation("style_asked", json!(asked));
    say(app, &format!("dictation.style.learn.{}", target.as_str()), json!({"app": name}), keys::NOTICE, 12_000,
        Some((format!("dictation.learn_style:{app_stem}|{}", target.as_str()), "dictation.style.learn.yes")), false);
}

/// Reformat-last (Alt+Shift+L): the take typed last in the next style that reads differently — Verbatim → Light →
/// Structured — replaced in the field while it is there untouched (within 5 minutes), else copied. `to`: a given
/// style (Undo: back to the original). Off the engine's thread (polish may run for a version not made yet).
fn reformat(app: AppHandle, to: Option<Style>, undo: bool) {
    std::thread::spawn(move || {
        let Some(mut lp) = LAST.lock().unwrap().clone() else {
            say(&app, "dictation.style.reformat.nothing", json!({}), keys::TAKE, 2400, None, false);
            return;
        };
        let runner = app.state::<AppState>().runner();
        // the versions not made yet: polish (Light), the structuring pass (Structured), off the dictation's path
        if lp.light.is_none() && !lp.raw.is_empty() {
            let r = polish(&runner, &lp.raw, &lp.ask(Style::Light));
            if !r.fell_back && r.polished.is_some() {
                lp.light = Some(r.text);
            }
        }
        if lp.structured.is_none() && !lp.structured_tried {
            lp.structured_tried = true;
            let src = lp.light.clone().unwrap_or_else(|| lp.raw.clone());
            let r = polish(&runner, &src, &Ask { heard: false, ..lp.ask(Style::Structured) });
            if !r.fell_back && r.polished.is_some() {
                lp.structured = Some(r.text);
            }
        }
        let order = match to {
            Some(s) => vec![s],
            None => vec![lp.current.next(), lp.current.next().next()],
        };
        let Some((style, text)) = order
            .into_iter()
            .find_map(|s| lp.version(s).filter(|t| *t != lp.current_version).map(|t| (s, t)))
        else {
            if to.is_none() {
                say(&app, "dictation.style.reformat.same", json!({}), keys::TAKE, 2400, None, false);
            }
            *LAST.lock().unwrap() = Some(lp);
            return;
        };
        let outcome = replace_last(&mut lp, &text);
        let replaced = matches!(outcome, Replace::Done);
        let mut text = text;
        let mut msg_override: Option<&'static str> = None;
        match outcome {
            Replace::Done => {}
            Replace::Copy => {
                ins::set_text(&text);
            }
            Replace::Unreadable => {
                ins::set_text(&text);
                msg_override = Some("dictation.style.copied.original");
            }
            // the user's edited text in the new style, by the same passes the take's own versions got (Light:
            // polish; Structured: the structuring pass; Verbatim: as it stands) — copied, the field left alone
            Replace::Edited(edited) => {
                let mut out = edited.clone();
                if style != Style::Verbatim {
                    let r = polish(&runner, &edited, &Ask { heard: false, ..lp.ask(style) });
                    if !r.fell_back && r.polished.is_some() {
                        out = r.text;
                    }
                }
                ins::set_text(&out);
                text = out;
                msg_override = Some("dictation.style.copied.edited");
            }
        }
        lp.current = style;
        lp.current_version = text;
        let name = style_name(style);
        let (msg, action) = match (undo, replaced) {
            (true, true) => ("dictation.style.undone", None),
            (false, true) => ("dictation.style.reformatted", Some(("dictation.reformat_undo".to_string(), "dictation.toast.undo"))),
            (_, false) => (msg_override.unwrap_or("dictation.style.copied"), None),
        };
        // what the user chose (a reformat kept, or undone: the style it had) is a signal for the app's style
        style_signal(&app, &lp.app, &lp.name, &lp.id, style);
        say(&app, msg, json!({"style": name, "key": style.as_str()}), keys::TAKE, if replaced && !undo { 5000 } else { 2400 }, action, false);
        let watch = replaced && cfg().get("learn").and_then(Value::as_bool) != Some(false);
        let (pid, typed, loc) = (lp.pid, lp.typed.clone(), lp.location);
        *LAST.lock().unwrap() = Some(lp);
        if watch {
            start_watch(&app, pid, &typed, loc);
        }
    });
}

/// What became of a reformat in the field.
enum Replace {
    /// the new version is in the field
    Done,
    /// too late, another app in front, a field that can't be read or selected: copied
    Copy,
    /// the user changed the text: what the field says there now (re-styled and copied, never overwritten)
    Edited(String),
    /// changed, and what it is now can't be told apart: the take's own version copied
    Unreadable,
}

/// Replace the last take's text in the field where it still is untouched: select it (UI Automation) and paste the
/// new version over it, fitted to the text around it.
fn replace_last(lp: &mut LastPaste, text: &str) -> Replace {
    if lp.at.elapsed().as_secs_f64() > super::learn::REFORMAT_WINDOW {
        return Replace::Copy;
    }
    let Some(f) = ins::focus_read(true).filter(|f| f.pid == lp.pid && !f.password) else { return Replace::Copy };
    let Some(field) = f.field else { return Replace::Copy };
    let Some((start, len)) = super::learn::span(&field.text, &lp.typed, &lp.prefix, &lp.suffix, lp.location) else {
        // the user changed it: never overwritten — what they see now is what gets re-styled and copied (v0.9 dogfood:
        // their 方案→计划 fix was missing from the copy)
        let max = lp.typed.encode_utf16().count() * 3 + 200;
        return match super::learn::locate(&field.text, &lp.prefix, &lp.suffix, lp.location, max) {
            Some(e) if !e.trim().is_empty() => Replace::Edited(e),
            _ => Replace::Unreadable,
        };
    };
    if !ins::select_range(start, len, &lp.typed) {
        return Replace::Copy;
    }
    let c = Context::around(&field.text, start, len);
    let list = stitch::list_lines(text) >= 2;
    let (fitted, _) = super::fit::fit_at_cursor(text, &c.before, &c.after, list);
    // the watch of the old text ends without learning: the text is being replaced
    WATCH_SKIP.store(WATCH_GEN.load(SeqCst), SeqCst);
    WATCH_GEN.fetch_add(1, SeqCst);
    let before = ins::Field { text: field.text.clone(), sel_start: start, sel_len: len, cursor_known: true };
    paste_and_land(&fitted, Some(&before), &mut || {});
    lp.typed = fitted;
    lp.location = start;
    lp.at = Instant::now();
    lp.anchor();
    Replace::Done
}

// ------------------------------------------------------------------ learning from the user's fixes

/// The watch running now: a newer one (the next take, a reformat) ends it.
static WATCH_GEN: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
/// A watch ended by a reformat: it learns nothing (its text was replaced, not fixed).
static WATCH_SKIP: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(u64::MAX);

/// The keys' way to the watch running now: whether each may send the text (learn.rs `submits`), never which it was.
static WATCH_KEYS: std::sync::Mutex<Option<Sender<bool>>> = std::sync::Mutex::new(None);

/// A key went down in an app.
fn watch_key(code: u32) {
    let mut w = WATCH_KEYS.lock().unwrap();
    if w.as_ref().is_some_and(|tx| tx.send(super::learn::submits(code, held_now())).is_err()) {
        *w = None; // that watch is over
    }
}

/// Watch the field the take went into for a minute (learn.rs): once it ends, the user's fixes become words.
fn start_watch(app: &AppHandle, pid: u32, typed: &str, location: usize) {
    let gen = WATCH_GEN.fetch_add(1, SeqCst) + 1;
    let (app, typed) = (app.clone(), typed.to_string());
    let (tx, keys) = channel::<bool>();
    *WATCH_KEYS.lock().unwrap() = Some(tx);
    std::thread::spawn(move || {
        use super::learn;
        let Some(text) = ins::focus_read(true).filter(|f| f.pid == pid).and_then(|f| f.field).map(|f| f.text) else { return };
        let Some((prefix, suffix, near)) = learn::anchors(&text, &typed, location) else { return };
        let mut w = learn::EditWatch::new(&typed);
        let max = typed.encode_utf16().count() * 3 + 200;
        let t0 = Instant::now();
        // the next take, a reformat: what the user did so far is learned now (a reformat's replacement learns nothing)
        let mut learn_it = true;
        let mut took = 0.0; // the last read
        let mut again = false; // Enter was just read: look once more when the app has had time to send
        loop {
            // the next look: at its time, or a moment after a key; at once after Enter
            let wait = if std::mem::take(&mut again) { learn::SENT_SETTLE } else { learn::EVERY };
            if let Ok(mut submit) = keys.recv_timeout(Duration::from_secs_f64(wait)) {
                w.key(submit);
                let until = Instant::now() + Duration::from_secs_f64(learn::KEY_SETTLE.max(4.0 * took));
                while !submit {
                    let Ok(s) = keys.recv_timeout(until.saturating_duration_since(Instant::now())) else { break };
                    submit = s;
                    w.key(submit);
                }
                again = submit;
            }
            if WATCH_GEN.load(SeqCst) != gen {
                learn_it = WATCH_SKIP.load(SeqCst) != gen;
                break;
            }
            if t0.elapsed().as_secs_f64() >= learn::SECONDS {
                break;
            }
            let reading = Instant::now();
            let Some(now) = ins::focus_read(true).filter(|f| f.pid == pid).and_then(|f| f.field).map(|f| f.text) else { break };
            took = reading.elapsed().as_secs_f64();
            match learn::locate(&now, &prefix, &suffix, near, max) {
                Some(span) if w.saw(&span) => {}
                _ => break,
            }
        }
        // nothing of the document stays: only the typed text and its edited form go to the learner
        let Some((typed, edited)) = w.end().filter(|_| learn_it) else { return };
        // the list it was typed as was taken apart in the field: a signal for Light in its app
        if super::style_learn::reverted(&typed, &edited) {
            let who = LAST.lock().unwrap().as_ref().filter(|l| l.typed == typed).map(|l| (l.app.clone(), l.name.clone(), l.id.clone()));
            if let Some((a, n, id)) = who {
                style_signal(&app, &a, &n, &id, Style::Light);
            }
        }
        let runner = app.state::<AppState>().runner();
        let mut args: Vec<String> = ["learn", "--raw", &typed, "--corrected", &edited, "--suggest"].iter().map(|s| s.to_string()).collect();
        args.extend(["--names".to_string(), confirmed_names(&runner, &typed, &edited).to_string()]);
        let Ok(v) = runner.run("dictation_vocab.py", &args, None, Duration::from_secs(30)) else { return };
        let mut suggested: Vec<String> = Vec::new();
        for fx in v["fixes"].as_array().cloned().unwrap_or_default() {
            let Some(term) = fx["term"].as_str().or(fx["fixed"].as_str()) else { continue };
            if fx["result"] == "learned" {
                say_learned(&app, &[term.to_string()]);
            } else if fx["result"] == "suggested" && !suggested.iter().any(|t| t == term) {
                suggested.push(term.to_string());
            }
        }
        // every time an edit names a word Words doesn't have yet: Add to Words (the Mac's toastSuggested; user report
        // 2026-11-26: the first fix said nothing). Left alone it stays a suggestion; the same fix again adds it.
        if !suggested.is_empty() {
            say_suggested(&app, &suggested, false);
        }
    });
}

/// Which fixes in an edit put a name right, and the whole name: {fixed text: {"heard", "fixed"}} for `dictation_vocab.py learn
/// --names`, which adds only those. The cloud model polish uses reads each fix in its sentence (polish.py `names`): the
/// fixes are cut out by character, and most are pieces of ordinary text (派几 → 派子). Asked only when an edit would add a
/// word; no service or no answer: none (dictation.md §Auto-learn; the Mac's Dictation.confirmNames does the same).
fn confirmed_names(runner: &crate::scripts::Runner, typed: &str, edited: &str) -> Value {
    let none = json!({});
    let args: Vec<String> = ["fixes", "--raw", typed, "--corrected", edited].iter().map(|s| s.to_string()).collect();
    let Ok(v) = runner.run("dictation_vocab.py", &args, None, Duration::from_secs(30)) else { return none };
    let fresh: Vec<(String, String)> = v["fixes"]
        .as_array()
        .map(|a| a.iter().filter(|f| f["new"] == json!(true)))
        .into_iter()
        .flatten()
        .filter_map(|f| Some((f["heard"].as_str()?.to_string(), f["fixed"].as_str()?.to_string())))
        .collect();
    if fresh.is_empty() {
        return none;
    }
    let Some(cloud) = super::cloud::payload("polish").filter(|_| server::running(server::POLISH)) else { return none };
    let chars: Vec<char> = edited.chars().collect();
    let items: Vec<Value> = fresh
        .iter()
        .map(|(heard, fixed)| {
            let at = edited.find(fixed.as_str()).map(|b| edited[..b].chars().count());
            let (before, after) = at.map_or((String::new(), String::new()), |i| {
                let end = i + fixed.chars().count();
                (chars[i.saturating_sub(50)..i].iter().collect(), chars[end..(end + 50).min(chars.len())].iter().collect())
            });
            json!({"heard": heard, "fixed": fixed, "before": before, "after": after})
        })
        .collect();
    let t0 = Instant::now();
    let r = server::call(server::POLISH, &json!({"cmd": "names", "items": items, "cloud": cloud}), Duration::from_secs(8), None);
    let answer = r.filter(|v| v["ok"] == json!(true)).and_then(|v| v["names"].as_array().cloned());
    let names: serde_json::Map<String, Value> = fresh
        .iter()
        .zip(answer.iter().flatten())
        .filter(|(_, n)| n.is_object())
        .map(|((_, fixed), n)| (fixed.clone(), n.clone()))
        .collect();
    eprintln!("dictation: learn: {} new, {} names, answered {}, {} ms", fresh.len(), names.len(), answer.is_some(), t0.elapsed().as_millis());
    Value::Object(names)
}

/// Between words in one line: 「A、B」 / "A, B".
fn words_sep() -> &'static str {
    if crate::l10n::lang() == "zh-Hans" { "、" } else { ", " }
}

/// "Added “X” to Words · Undo" (several: one line, one Undo).
fn say_learned(app: &AppHandle, terms: &[String]) {
    say(app, "dictation.toast.learned", json!({"term": terms.join(words_sep())}), "dictation.learned", 4000,
        Some((format!("dictation.forget:{}", terms.join("\n")), "dictation.toast.undo")), true);
}

/// "New word from your edit: X · Add to Words".
fn say_suggested(app: &AppHandle, terms: &[String], passive: bool) {
    say(app, "dictation.toast.suggested", json!({"term": terms.join(words_sep())}), "dictation.learned", 8000,
        Some((format!("dictation.accept:{}", terms.join("\n")), "dictation.toast.add_word")), passive);
}

/// What polish made of a take.
pub(super) struct Polished {
    pub(super) text: String,
    pub(super) polished: Option<String>,
    pub(super) model: Option<String>,
    pub(super) fell_back: bool,
    pub(super) reason: Option<String>,
    pub(super) ms: u64,
    pub(super) variant: Option<&'static str>,
    pub(super) context_used: bool,
    /// the text is a list (Structured / Auto)
    pub(super) list: bool,
    /// Structured was asked for and its pass gave nothing: Light's text, or the words as heard
    pub(super) no_list: bool,
    /// the text is a translation (reformat-last leaves it alone: its versions are the words as said)
    pub(super) translated: bool,
    /// cloud polish's own error, without its "cloud_" prefix ("auth": the key was refused; network, timeout,
    /// rate_limited …)
    pub(super) cloud_error: Option<String>,
    /// a translation asked for and not made: why ("unavailable": no service; the cloud's code; "refused_…")
    pub(super) translate_error: Option<String>,
}

fn vocab() -> Value {
    // only active terms are used (a suggestion, a removed or rejected term isn't; dictation_vocab.py reads it the same)
    let p = paths::blurt_home().join("dictation").join("vocabulary.json");
    let v: Value = std::fs::read_to_string(p)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or(json!({}));
    let mut terms = super::words::active(&v);
    // saved info: the models are told its names (so they are heard and spelled right), never what is kept under them
    terms.extend(saved::load().iter().map(|i| json!({"term": i.name, "source": "saved"})));
    json!(terms)
}

/// The words for the speech model: the file's as the server reads it, or with saved info's names.
fn asr_vocab() -> Value {
    if saved::load().is_empty() {
        json!(true)
    } else {
        vocab()
    }
}

/// What polish is asked for a text.
pub(super) struct Ask<'a> {
    /// the app it goes into (its executable), and whether that is a terminal
    app: Option<&'a str>,
    terminal: bool,
    style: Style,
    /// the text is as the speech model wrote it: the layout's request does Light's work too
    heard: bool,
    context: Option<&'a Context>,
    /// the last dictations into the same app (`recent`)
    recent: Vec<String>,
    translate: bool,
    /// polish is given up then, and what is there is typed (hurry.rs); not a translation
    until: Option<Instant>,
    /// Esc while it polishes: the text goes in as heard
    give_up: Option<&'a dyn Fn() -> bool>,
}

impl<'a> Ask<'a> {
    pub(super) fn new(app: Option<&'a str>, style: Style) -> Ask<'a> {
        let terminal = apps::is_terminal(app);
        Ask { app, terminal, style, heard: true, context: None, recent: vec![], translate: false, until: None, give_up: None }
    }

    fn variant(&self) -> Option<&'static str> {
        if self.terminal {
            Some("terminal")
        } else {
            apps::polish_variant(self.app)
        }
    }

    fn skipped(&self) -> bool {
        self.give_up.is_some_and(|g| g())
    }

    /// Seconds left before the text is typed (None: no limit).
    fn left(&self) -> Option<f64> {
        self.until.map(|u| u.saturating_duration_since(Instant::now()).as_secs_f64())
    }
}

impl Polished {
    fn plain(text: &str, variant: Option<&'static str>) -> Polished {
        Polished {
            text: text.to_string(),
            polished: None,
            model: None,
            fell_back: false,
            reason: None,
            ms: 0,
            variant,
            context_used: false,
            list: false,
            no_list: false,
            translated: false,
            cloud_error: None,
            translate_error: None,
        }
    }
}

/// A text heard, polished as a take is (the Dictation page's Retry: history.rs). `app`: the exe it went into.
pub(super) fn polish_heard(runner: &crate::scripts::Runner, raw: &str, app: Option<&str>, style: Style) -> Polished {
    let mut p = polish(runner, raw, &Ask::new(app, style));
    p.text = fill_saved("retry", &p.text);
    p.text = super::layout::apply(&p.text, apps::category(app), apps::is_terminal(app), p.list).0;
    p
}

/// The structuring pass over a voice note's words (voice.rs): the note keeps its transcript beside it.
pub(super) fn structure_note(runner: &crate::scripts::Runner, said: &str) -> Polished {
    polish(runner, said, &Ask { heard: false, ..Ask::new(None, Style::Structured) })
}

/// A screenshot's spoken note is tidied as a dictation is: with a service connected, polish on, and a default style that
/// isn't Verbatim (a kind of app's own style isn't a note's: it goes into none).
pub fn polishes_notes() -> bool {
    polishes(super::prefs::Styles::from_json(cfg().get("styles")).fallback.unwrap_or(super::prefs::Styles::DEFAULT))
}

/// A screenshot's spoken note, tidied (Light: a note of a sentence or two has no layout). None: as it was heard — nothing
/// polishes, nothing changed, or the service didn't answer.
pub fn polish_note(runner: &crate::scripts::Runner, said: &str) -> Option<String> {
    if !polishes_notes() {
        return None;
    }
    let p = polish(runner, said, &Ask::new(None, Style::Light));
    let (text, raw) = super::voice_rules::structure_keep(said, Some(&p.text).filter(|_| !p.fell_back).map(String::as_str));
    raw.map(|_| text)
}

/// The polish server, up by the time a note's words are in.
pub fn warm_note_polish(runner: &crate::scripts::Runner) {
    if polishes_notes() {
        let _ = server::ensure(runner, server::POLISH, "polish.py", &[]);
    }
}

/// The polish server, up and answering within the time there is. Err: why not.
fn polish_server(runner: &crate::scripts::Runner, ask: &Ask) -> Result<(), &'static str> {
    let ok = server::ensure(runner, server::POLISH, "polish.py", &[]).is_ok()
        && server::wait_ready(server::POLISH, Duration::from_secs_f64(ask.left().unwrap_or(20.0).min(20.0)));
    match ok {
        true => Ok(()),
        false if ask.left() == Some(0.0) => Err("late"),
        false => Err("unavailable"),
    }
}

/// Polish in the cloud, through the warm polish server — only with a cloud service connected: Windows and Linux have no
/// local polish model (docs/design/windows-models.md), so without one every style types the words as heard. Auto and
/// Structured are one request that does Light's work and the layout; a refused one falls to Light's request. Polish gets
/// the app's variant (terminal, chat), the field around the cursor and the last dictations there. Any failure, and the
/// take's limit, types the recogniser's text.
fn polish(runner: &crate::scripts::Runner, raw: &str, ask: &Ask) -> Polished {
    let variant = ask.variant();
    let mut out = Polished::plain(raw, variant);
    // Verbatim types what the speech model wrote (record.dictation.polish off is Verbatim everywhere)
    if raw.trim().is_empty() || !polishes(ask.style) {
        return out;
    }
    let Some(cloud) = super::cloud::payload("polish") else { return out };
    let t0 = Instant::now();
    if let Err(why) = polish_server(runner, ask) {
        return Polished { fell_back: true, reason: Some(why.into()), no_list: ask.style == Style::Structured, ms: t0.elapsed().as_millis() as u64, ..out };
    }
    // what is kept under a name never leaves this computer, also when the text has it already (a reformat)
    let items = saved::load();
    let sent = saved::mask(raw, &items);
    let back = |t: &str| saved::unmask(t, raw, &items);
    // Settings → Dictation's Polish time limit (record.dictation.polish_timeout_ms, the Mac's key) replaces the 4 s base
    let base = cfg().get("polish_timeout_ms").and_then(Value::as_f64).map_or(4.0, |ms| (ms / 1000.0).max(0.5));
    let budget = base + 0.006 * raw.chars().count() as f64;
    let mut ctx = ask.context.map_or(json!({}), Context::polish_json);
    ctx["app"] = json!(ask.app.map(apps::stem));
    if !ask.recent.is_empty() {
        ctx["recent"] = json!(ask.recent);
    }
    out.context_used = ask.context.is_some_and(|c| !c.is_empty());
    // one request: its answer, or why there is none
    let send = |mut req: Value, limit: f64| -> Result<Value, String> {
        let left = ask.left().unwrap_or(f64::INFINITY);
        if left <= 0.0 {
            return Err("late".into());
        }
        req["timeout"] = json!(limit.min(left));
        req["vocab"] = vocab();
        req["cloud"] = cloud.clone();
        // no local model to fall back on: the cloud's failure is the reason (polish.py `local_fallback`)
        req["local_fallback"] = json!(false);
        match server::call(server::POLISH, &req, Duration::from_secs_f64((limit + 3.0).min(left)), ask.give_up) {
            Some(v) if v["ok"] == json!(true) && !v["text"].as_str().unwrap_or("").trim().is_empty() => Ok(v),
            Some(v) => Err(v["code"].as_str().or(v["reason"].as_str()).unwrap_or("error").to_string()),
            None if ask.skipped() => Err("skipped".into()),
            None if ask.left() == Some(0.0) => Err("late".into()),
            None => Err("timeout".into()),
        }
    };
    /// What an answer says of itself; whether its text can be used.
    fn take(out: &mut Polished, r: &Result<Value, String>) -> bool {
        let reason = match r {
            Ok(v) => {
                out.model = v["model"].as_str().map(String::from);
                out.fell_back = v["fell_back"] == json!(true);
                v["reason"].as_str().map(String::from)
            }
            Err(why) => {
                out.fell_back = true;
                Some(why.clone())
            }
        };
        // the cloud's own failure ("cloud_network" as the reason of a pass that fell back; a request that got no answer)
        out.cloud_error = r
            .as_ref()
            .ok()
            .and_then(|v| v["cloud_error"].as_str())
            .or(reason.as_deref().filter(|r| out.fell_back && (r.starts_with("cloud_") || *r == "timeout")))
            .map(|e| e.trim_start_matches("cloud_").to_string());
        out.reason = reason;
        !out.fell_back
    }
    let mut done = false;
    let mut again = true;
    if ask.style.structures() {
        let auto = ask.style == Style::Auto;
        let mut req = json!({"cmd": "structure", "text": sent, "light": ask.heard});
        if ask.heard || auto {
            req["context"] = ctx.clone();
            if let Some(v) = variant {
                req["variant"] = json!(v);
            }
        }
        if auto {
            req["layout"] = json!("auto"); // the service decides the layout
        }
        let r = send(req, budget * 2.0);
        if take(&mut out, &r) {
            let text = back(r.as_ref().ok().and_then(|v| v["text"].as_str()).unwrap_or(raw));
            // Auto's words and layout are one answer: typed as it is, only not called a list when it is a doubtful one
            out.list = ask.style.pick(&text, Some(&text)).1;
            out.polished = Some(text.clone());
            out.text = text;
            done = true;
        } else {
            out.no_list = !auto;
            // its guard refused what came back: Light's request. The service itself failed: so would the next one
            again = ask.heard && out.cloud_error.is_none() && !matches!(out.reason.as_deref(), Some("late" | "skipped"));
        }
    }
    if !done && again {
        let light = |v: Option<&str>| {
            let mut req = json!({"cmd": "polish", "text": sent, "context": ctx});
            if let Some(v) = v {
                req["variant"] = json!(v);
            }
            send(req, budget)
        };
        let mut r = light(variant);
        // in a terminal it wasn't a command after all, or not one made of what was said: tidied as a sentence
        if r.as_ref().is_ok_and(|v| v["fell_back"] == json!(true) && v["reason"].as_str().is_some_and(|x| x.starts_with("terminal_"))) {
            r = light(None);
        }
        if take(&mut out, &r) {
            let text = back(r.as_ref().ok().and_then(|v| v["text"].as_str()).unwrap_or(raw));
            out.polished = Some(text.clone());
            out.text = text;
        }
    }
    out.ms = t0.elapsed().as_millis() as u64;
    out
}

/// The text in the other language, when Ctrl asked for it.
fn translate(runner: &crate::scripts::Runner, p: &mut Polished, ask: &Ask) {
    if !ask.translate || ask.skipped() {
        return;
    }
    let Some(c) = super::cloud::payload("translate").or_else(|| super::cloud::payload("polish")) else {
        // no service to do it (Ctrl-Ctrl is refused then, but a remembered "translate" can start a take): typed as said,
        // and the island says why
        p.translate_error = Some("unavailable".into());
        return;
    };
    if polish_server(runner, ask).is_err() {
        p.translate_error = Some("failed".into());
        return;
    }
    let t0 = Instant::now();
    // the setting ("auto", "en" …; an older build's "zh-Hans" or "X|Y": its first part), and the direction from what
    // was said (screen_text::direction, the same rules as Alt+Shift+T's and the Mac's): Auto = your language → the
    // other one, any other language → yours, not sure → the pair's request; a fixed X said in X is typed as said
    let setting = cfg().get("translate_target").and_then(Value::as_str).unwrap_or("auto").split('|').next().unwrap_or("auto").to_string();
    let setting = if setting == "zh-Hans" { "zh".to_string() } else { setting };
    use crate::screen_text::direction;
    let direction::Plan::Send(target) = direction::plan(&setting, &direction::language(&p.text), &direction::pair()) else { return };
    // `check`: polish.py's guard looks at the answer and says why it fell back (the Mac's request)
    let sent = saved::mask(&p.text, &saved::load());
    let req = json!({"cmd": "translate", "text": sent, "target": target, "cloud": c, "spoken": true, "vocab": vocab(), "check": true});
    match server::call(server::POLISH, &req, Duration::from_secs(20), ask.give_up) {
        Some(v) if v["ok"] == json!(true) && v["fell_back"] != json!(true) => {
            if let Some(t) = v["text"].as_str().filter(|t| !t.trim().is_empty()) {
                p.translated = t != p.text;
                p.text = t.to_string();
            }
        }
        Some(v) => {
            let why = v["cloud_error"].as_str().or(v["reason"].as_str()).or(v["code"].as_str()).unwrap_or("error");
            p.translate_error = Some(why.trim_start_matches("cloud_").to_string());
        }
        None if ask.skipped() => {}
        None => p.translate_error = Some("timeout".into()),
    }
    p.ms += t0.elapsed().as_millis() as u64;
}

#[allow(clippy::too_many_arguments)]
fn history(d: &Done, p: &Polished, text: &str, app: Option<&Front>, insert: &str, total_ms: u64, polish_ms: u64, fitted: &[&str]) {
    if !d.keep_history {
        return; // "Don't keep" (retention_days 0): the text went where it was typed, and nowhere else
    }
    let dir = paths::blurt_home().join("dictation");
    let _ = std::fs::create_dir_all(&dir);
    let model = server::call(
        server::ASR,
        &json!({"cmd": "ping"}),
        Duration::from_millis(500),
        None,
    );
    let said = |k: &str| model.as_ref().and_then(|v| v.get(k).and_then(Value::as_str).map(String::from));
    let row = json!({
        "id": d.id, "t": d.wall.to_rfc3339_opts(chrono::SecondsFormat::Secs, false),
        "app": app.map(|f| f.exe.trim_end_matches(".exe").to_string()), "bundle": app.map(|f| f.exe.clone()),
        "app_name": app.and_then(ins::app_name), "exe_path": app.and_then(ins::exe_full_path),
        "duration": (d.duration * 100.0).round() / 100.0, "raw": d.raw, "polished": p.polished, "text": text,
        "model": p.model, "fell_back": p.fell_back, "reason": p.reason, "insert": insert,
        "audio": if d.keep_audio { json!(format!("audio/{}", d.wav.file_name().and_then(|n| n.to_str()).unwrap_or(""))) } else { Value::Null },
        "asr_model": said("model"), "asr_service_model": said("service_model"), "asr_ms": d.asr_ms, "polish_ms": polish_ms, "total_ms": total_ms, "segments": d.pieces,
        "windows": d.windows, "style": d.style.as_str(), "send": d.send,
        "variant": p.variant, "context_used": p.context_used,
        "fitted": if fitted.is_empty() { Value::Null } else { json!(fitted) },
    });
    let mut row = row;
    if let Some(m) = d.machine.as_ref().map(Machine::json).filter(|m| !m.is_null()) {
        row["machine"] = m; // the computer as the key went down: what the timings alone can't explain
    }
    if !d.sections.is_empty() {
        row["sections"] = json!(d.sections.len());
    }
    if d.looped {
        row["looped"] = json!(true); // a repetition loop was cut out of it (the Dictation Lab, feedback reports)
    }
    super::history::append_line(&row);
}

/// A take whose recognition failed (the Mac's "asr_failed:<code>" entry): no text, its recording kept, Retry on the
/// island and on the Dictation page (history.rs).
fn failed_history(t: &Take, code: &str) {
    let app = t.front.as_ref();
    super::history::append_line(&json!({
        "id": t.id, "t": t.wall.to_rfc3339_opts(chrono::SecondsFormat::Secs, false),
        "app": app.map(|f| f.exe.trim_end_matches(".exe").to_string()), "bundle": app.map(|f| f.exe.clone()),
        "app_name": app.and_then(ins::app_name),
        "duration": (t.duration * 100.0).round() / 100.0, "raw": "", "polished": null, "text": "", "model": null,
        "fell_back": false, "reason": format!("asr_failed:{code}"), "insert": "none",
        "audio": format!("audio/{}.wav", t.id), "asr_ms": t.asr_ms,
        "style": t.style.as_str(),
    }));
}
