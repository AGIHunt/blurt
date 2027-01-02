//! Capture on Windows / Linux (contract K7): recordings through `blurt_capture` (`record.py start --engine ffmpeg
//! --status-jsonl`), snaps and voice notes outside a recording through `tk_recorder.py shot` / `voice`. The island
//! shows all of it; nothing here opens a window by itself beyond the picker and the note bubble the user asked for.
//!
//! Where things go (K2): the current project's store, or the inbox store when the project is `auto`. A recording is
//! sorted as soon as it ends (a process job whose parent is the record job). A snap or a voice note taken while a
//! project is current flies into the island and is filed there at once (`captures.py file`: the note is the item, no
//! agent — the Mac's Snapper.file); in `auto` it hangs under the island as a card until the user drops it on a project
//! (filed the same way) or lets the AI organize them.
//!
//! Everything here runs off the main thread (blurt_capture: the picker blocks, and creating windows from the main
//! thread deadlocks on Windows).

use std::io::Write;
#[cfg(not(dict))]
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::ChildStdin;
#[cfg(not(dict))]
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use blurt_capture::overlay::{self, Card, OverlayConfig};
use blurt_capture::{CaptureHandle, CaptureOptions, CaptureState, Launcher, Mic, Region, StatusEvent};
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter, Manager};

use crate::jobs::JobWriter;
use crate::projects::{self, Registry};
#[cfg(dict)]
use crate::dictation::voice;
use crate::{agents, island, l10n, scripts, settings, AppState};

/// the snap flow: picker, frozen picture + pen + note bubble, card (the Mac's Snapper / InkStage / NoteBubble)
pub mod snap;
/// the recording's countdown and the frame round its area (the Mac's Chrome.swift)
mod chrome;
/// what the PC plays, as the take's second audio track (record.system_audio)
mod sysaudio;
/// Windows: the overlays that take the keys really get them (the foreground lock)
#[cfg(windows)]
mod focus;
#[cfg(target_os = "linux")]
pub mod portal_linux;
/// a recording on its way to being organized: the usual length, Change (the Mac's OrganizeProgress / Refile)
mod organize;

struct Take {
    session: PathBuf,
    project: Option<String>,
    job: Arc<JobWriter>,
    /// seconds recorded before the current stretch, and when the current stretch began
    elapsed: f64,
    since: Option<Instant>,
    paused: bool,
    shots: u32,
    /// the recorded area (Start Over records it again without the picker; the frame goes round it)
    region: Option<Region>,
    /// the 3-2-1 is on: not recording yet (the island waits for "started")
    countdown: bool,
    /// Save Video Only: kept, not organized (the Mac's Recorder.videoOnly)
    video_only: bool,
    /// Esc in the countdown before the recorder was up: it goes as soon as it can be told
    cancel: bool,
    /// Start now, the same way: it starts as soon as it can be told
    go: bool,
    /// Start Over: once this take is discarded, the same area again
    restart: bool,
    /// the pen is latched (its key / the ··· menu; the Mac's ⌥D): on while not paused
    pen: bool,
    #[cfg(windows)]
    system: Option<sysaudio::Loopback>,
    /// Wayland: the ScreenCast stream record.py reads — held, never read: dropping it with the take closes the session
    #[cfg(target_os = "linux")]
    #[allow(dead_code)]
    cast: Option<portal_linux::Cast>,
}

/// a `snap-region` still waiting for its status line: (n, file), or None if it failed
type SnapWait = std::sync::mpsc::Sender<Option<(u32, String)>>;

struct Voice {
    stdin: Option<ChildStdin>,
    started: Instant,
    hold: bool,
}

#[derive(Default)]
pub struct Capture {
    handle: Mutex<Option<Arc<Mutex<CaptureHandle>>>>,
    take: Mutex<Option<Take>>,
    voice: Mutex<Option<Voice>>,
    /// a picker or a note is open: a second press must not open another
    busy: Mutex<bool>,
    /// snaps of an area asked of record.py during a take (`snap-region`), oldest first: each gets the next `snap`
    /// status line — (n, file) — or None for a failed still
    snap_waits: Mutex<Vec<SnapWait>>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Control {
    Pause,
    Resume,
    Stop,
    Snap,
    Marker,
    Discard,
    /// Save Video Only: finish, keep the video, don't organize it
    VideoOnly,
    /// the countdown's Start now / a click on it
    Go,
}

impl Control {
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "pause" => Control::Pause,
            "resume" => Control::Resume,
            "stop" => Control::Stop,
            "snap" => Control::Snap,
            "marker" => Control::Marker,
            "discard" => Control::Discard,
            "videoonly" | "video_only" => Control::VideoOnly,
            "go" => Control::Go,
            _ => return None,
        })
    }
    fn verb(self) -> &'static str {
        match self {
            Control::Pause => "pause",
            Control::Resume => "resume",
            Control::Stop | Control::VideoOnly => "stop",
            Control::Snap => "snap",
            Control::Marker => "marker",
            Control::Discard => "discard",
            Control::Go => "go",
        }
    }
}

pub fn overlay_config() -> OverlayConfig {
    // every area picker: a click takes the window under the pointer, the key legend the first few times (snap.rs)
    overlay::set_picker_hooks(overlay::PickerHooks { windows: snap::visible_windows, hint: snap::hint_budget, still: snap::monitor_still, esc: || crate::hotkeys::esc_name().is_some() });
    #[cfg(windows)]
    overlay::set_focus_hook(focus::force);
    OverlayConfig {
        lang: Some(l10n::lang().into()),
        platform: Some(if cfg!(windows) { "win" } else { "gnome" }.into()),
        ..Default::default()
    }
}

fn last_region() -> Option<Region> {
    let v = settings::read_config();
    let r = v.pointer("/record/last_region_px")?.as_array()?;
    let n: Vec<i64> = r.iter().filter_map(Value::as_i64).collect();
    (n.len() == 4 && n[2] > 0 && n[3] > 0).then(|| Region::new(n[0] as i32, n[1] as i32, n[2] as u32, n[3] as u32))
}

fn mic_from_config() -> Mic {
    let v = settings::read_config();
    match v.pointer("/record/mic") {
        Some(Value::Bool(false)) => Mic::None,
        Some(Value::String(s)) if s == "off" || s == "none" => Mic::None,
        Some(Value::String(s)) if !s.is_empty() && s != "default" => Mic::Named(s.clone()),
        _ => Mic::Default,
    }
}

fn toast_error(app: &AppHandle, code: &str) {
    island::send(app, json!({"op": "toast", "kind": "error", "code": code}));
    let _ = app.emit("capture://status", json!({"ev": "error", "code": code, "msg": l10n::t(&format!("error.{code}"))}));
}

impl Capture {
    /// The folder of the take being recorded now (the recordings list leaves it out until it ends).
    pub fn recording_session(&self) -> Option<PathBuf> {
        self.take.lock().unwrap().as_ref().map(|t| t.session.clone())
    }

    /// For the island and the main window: {recording, paused, elapsed, shots, session, project, picking, voice}.
    pub fn state(&self) -> Value {
        let h = self.handle.lock().unwrap().clone();
        let st = h.as_ref().map(|h| h.lock().unwrap().state());
        let take = self.take.lock().unwrap();
        let elapsed = take.as_ref().map(|t| t.elapsed + t.since.map_or(0.0, |s| s.elapsed().as_secs_f64()));
        let end_on_pause = settings::read_config().pointer("/record/voice/end_on_pause").and_then(Value::as_bool).unwrap_or(false);
        // how it ends, for the island's hint: on release (held), at a pause, or by the key / Done
        let voice = self.voice.lock().unwrap().as_ref().map(|v| {
            let ends = if v.hold { "hold" } else if end_on_pause || !cfg!(windows) { "pause" } else { "key" };
            #[cfg(dict)]
            let structured = crate::dictation::voice::structured();
            #[cfg(not(dict))]
            let structured = false;
            // the note's cap (record.voice.max_seconds; Windows' voice.rs ends it there) and what is left of it
            let max = settings::read_config().pointer("/record/voice/max_seconds").and_then(Value::as_f64).unwrap_or(crate::dictation::voice_rules::MAX_SECONDS);
            let elapsed = v.started.elapsed().as_secs_f64();
            json!({"elapsed": elapsed, "hold": v.hold, "ends": ends, "structured": structured,
                   "limit": {"left": (max - elapsed).max(0.0), "max": max}})
        });
        json!({
            "recording": matches!(st, Some(CaptureState::Starting | CaptureState::Recording | CaptureState::Paused)),
            "paused": take.as_ref().is_some_and(|t| t.paused),
            "elapsed": elapsed,
            "shots": take.as_ref().map_or(0, |t| t.shots),
            "session": take.as_ref().map(|t| scripts::s(&t.session)),
            "project": take.as_ref().and_then(|t| t.project.clone()),
            "picking": *self.busy.lock().unwrap(),
            "voice": voice,
            // the 3-2-1 before a take: the take exists (Finish / Discard cancel it) but nothing is recorded yet
            "countdown": take.as_ref().is_some_and(|t| t.countdown),
            "pen": take.as_ref().is_some_and(|t| t.pen),
        })
    }

    pub fn recording(&self) -> bool {
        self.state()["recording"] == true
    }

    pub fn control(&self, c: Control) -> Result<(), String> {
        if c == Control::Go {
            if let Some(t) = self.take.lock().unwrap().as_mut() {
                t.go = t.countdown;
            }
        }
        let h = self.handle.lock().unwrap().clone().ok_or("not recording")?;
        if matches!(c, Control::Stop | Control::VideoOnly | Control::Discard) {
            if let Some(t) = self.take.lock().unwrap().as_mut() {
                t.video_only |= c == Control::VideoOnly;
                // what the PC played is complete before record.py reads it
                #[cfg(windows)]
                if let Some(l) = t.system.take() {
                    l.stop();
                }
            }
        }
        let r = h.lock().unwrap().send(c.verb());
        r.map_err(|e| e.to_string())
    }

    /// A still of `region` (desktop px) into the running take (record.py `snap-region`: its own numbering, the
    /// video time, events.jsonl): (n, "shots/NNN.png") once it is on disk, None after an error or 20 s.
    pub fn shoot_in_take(&self, region: Region, image: Option<&Path>) -> Option<(u32, String)> {
        let h = self.handle.lock().unwrap().clone()?;
        let (tx, rx) = std::sync::mpsc::channel();
        self.snap_waits.lock().unwrap().push(tx);
        let mut cmd = format!("snap-region:{},{},{},{}", region.x, region.y, region.w, region.h);
        // the picker's still cut to the area: record.py copies it in rather than grabbing the screen under the picker
        // (the .cmd file is split at whitespace: the path's spaces go %-encoded)
        if let Some(p) = image {
            cmd.push('|');
            cmd.push_str(&cmd_path(p));
        }
        if h.lock().unwrap().send(&cmd).is_err() {
            self.snap_waits.lock().unwrap().pop();
            return None;
        }
        rx.recv_timeout(Duration::from_secs(20)).ok().flatten()
    }

    /// A stroke the pen drew (rec.html `stroke`: shape, points 0–1 of the area, how long it took): into events.jsonl
    /// at its video time (record.py `stroke:`; the Mac's Recorder.log("stroke")).
    pub fn log_stroke(&self, stroke: &Value) {
        if let Some(h) = self.handle.lock().unwrap().clone() {
            let _ = h.lock().unwrap().send(&format!("stroke:{stroke}"));
        }
    }

    /// The take's session and project, for a snap during it (none during the countdown).
    fn take_for_snap(&self) -> Option<(PathBuf, Option<String>)> {
        self.take.lock().unwrap().as_ref().filter(|t| !t.countdown).map(|t| (t.session.clone(), t.project.clone()))
    }

    /// Start Over (the Mac's stop(discard:restart:)): this take goes, and once it has, the same area is recorded again
    /// — no picker, the countdown as usual.
    pub fn restart(&self) -> Result<(), String> {
        if let Some(t) = self.take.lock().unwrap().as_mut() {
            t.restart = true;
        }
        self.control(Control::Discard)
    }

    /// Esc in the countdown: nothing is recorded. The strip goes with the key, not when record.py has heard it (up to a
    /// second later on Windows, with the count still running).
    pub fn cancel_countdown(&self, app: &AppHandle) -> Result<(), String> {
        match self.take.lock().unwrap().as_mut() {
            Some(t) if t.countdown => t.cancel = true,
            _ => return Ok(()),
        }
        chrome::countdown(app, None, 0, 0);
        if self.recording() {
            self.control(Control::Discard)?;
        }
        Ok(())
    }

    fn claim(&self) -> bool {
        let mut b = self.busy.lock().unwrap();
        if *b {
            return false;
        }
        *b = true;
        true
    }

    fn release(&self) {
        *self.busy.lock().unwrap() = false;
    }

    /// Picker → record. Blocks until the take has started or failed: call from a worker thread.
    pub fn start(&self, app: &AppHandle, session: Option<PathBuf>, region: Option<Region>, pick: bool) -> Result<String, String> {
        if self.recording() {
            return Err("already recording".into());
        }
        if !self.claim() {
            return Err("busy".into());
        }
        island::busy(app, true);
        let res = self.start_inner(app, session, region, pick);
        self.release();
        island::busy(app, false);
        island::refresh(app);
        res
    }

    fn start_inner(&self, app: &AppHandle, session: Option<PathBuf>, region: Option<Region>, pick: bool) -> Result<String, String> {
        let runner = app.state::<AppState>().runner();
        let record_py = runner.scripts.as_ref().map(|d| d.join("record.py")).filter(|p| p.is_file()).ok_or("scripts")?;
        let launcher = match &runner.uv {
            Some(uv) => Launcher::uv(uv, &record_py),
            None => Launcher::detect(&record_py).ok_or("uv")?,
        };
        let cfg = overlay_config();
        let region = if pick && region.is_none() {
            let _ = app.emit("capture://status", json!({"ev": "picking"}));
            let esc = crate::hotkeys::picker_esc(app);
            let picked = overlay::pick_region(app, &cfg, last_region(), overlay::Purpose::Record).map_err(|e| e.to_string());
            drop(esc);
            // a recording keeps no picture of its picker (only a snap and Copy Text cut theirs out of it): let it go
            let _ = crate::screen_text::grab::take_still();
            match picked? {
                Some(r) => {
                    let _ = settings::merge(json!({"record": {"last_region_px": [r.x, r.y, r.w, r.h]}}));
                    Some(r)
                }
                None => {
                    let _ = app.emit("capture://status", json!({"ev": "cancelled"}));
                    return Err("cancelled".into());
                }
            }
        } else {
            region
        };
        let reg = Registry::load();
        let (project, session) = match session {
            Some(s) => (reg.project_of_path(&s).filter(|p| p != "inbox"), s),
            None => projects::new_video_session(&reg),
        };
        std::fs::create_dir_all(&session).map_err(|e| format!("{}: {e}", session.display()))?;
        let _ = app.asset_protocol_scope().allow_directory(&session, true);
        let job = Arc::new(JobWriter::new("record", project.as_deref(), Some(&session), None, None, &["capture", "finalize"]));
        job.step("capture", "running", None);
        // the agents checked while it records (the Mac's warm AgentHub cache): the take's end says where it goes at once
        if settings::read_config().pointer("/record/process").and_then(Value::as_str) != Some("off") && agents::usable_cached().is_none() {
            let runner = app.state::<AppState>().runner();
            std::thread::spawn(move || {
                let _ = agents::detect(&runner);
            });
        }
        let mut opts = CaptureOptions::new(launcher, &session);
        opts.region = region;
        opts.mic = mic_from_config();
        opts.env = scripts::agent_environment().iter().map(|(k, v)| (k.into(), v.into())).collect();
        opts.env.push(("BLURT_JOB".into(), job.id.clone().into()));
        let rec_cfg = settings::read_config();
        // Settings → Recording: the 3-2-1 (none / 3 / 5 s) and what the PC plays as a second track
        opts.countdown = Some(rec_cfg.pointer("/record/countdown").and_then(Value::as_u64).unwrap_or(3).min(10) as u32);
        let system_audio = rec_cfg.pointer("/record/system_audio").and_then(Value::as_bool).unwrap_or(false);
        // started before record.py, so it covers the first frame (record.py cuts it to each segment)
        #[cfg(windows)]
        let system = system_audio
            .then(|| sysaudio::Loopback::start(&session).map_err(|e| eprintln!("blurt: system audio: {e}")).ok())
            .flatten();
        #[cfg(windows)]
        {
            opts.system_audio = system.is_some();
        }
        #[cfg(not(windows))]
        let _ = system_audio; // Linux: no loopback here yet (recording.md §8)
        // Wayland: the screen comes from the ScreenCast portal (its dialog the first time, over the island)
        #[cfg(target_os = "linux")]
        let cast = if crate::hotkeys::is_wayland() {
            let parent = crate::mainwin::x11_id_off_main(app, "blurt-overlay-island").or_else(|| crate::mainwin::x11_id_off_main(app, "main"));
            match portal_linux::screencast(parent) {
                Ok(c) => {
                    opts.env.extend(c.env().into_iter().map(|(k, v)| (k.into(), v.into())));
                    Some(c)
                }
                Err(e) => {
                    job.finish("failed", Some(("screencast", &e)));
                    return Err(if e == "denied" { "cancelled".into() } else { format!("screen sharing: {e}") });
                }
            }
        } else {
            None
        };
        chrome::listen_once(app);
        let sdir = scripts::s(&session);
        let (app_ev, app_done, sdir2) = (app.clone(), app.clone(), sdir.clone());
        // the take exists before the recorder does: its first status line ("started") must find it
        *self.take.lock().unwrap() = Some(Take {
            session: session.clone(),
            project,
            job: job.clone(),
            elapsed: 0.0,
            since: None,
            paused: false,
            shots: 0,
            region,
            countdown: opts.countdown.is_some_and(|n| n > 0),
            video_only: false,
            cancel: false,
            go: false,
            restart: false,
            pen: false,
            #[cfg(windows)]
            system,
            #[cfg(target_os = "linux")]
            cast,
        });
        // the 3-2-1 is up the moment the area is chosen (the Mac's is): record.py's own countdown lines, once it has
        // started (~1 s through uv), only move the number on (after the take: its Esc and Start now have to find it)
        if let Some(n) = opts.countdown.filter(|n| *n > 0) {
            chrome::countdown(app, region, u64::from(n), u64::from(n));
        }
        let handle = blurt_capture::record(&opts, move |e| on_status(&app_ev, e), move |res| finished(&app_done, &sdir2, res)).map_err(|e| {
            chrome::close_all(app);
            *self.take.lock().unwrap() = None;
            job.finish("failed", Some(("io", &e.to_string())));
            e.to_string()
        })?;
        *self.handle.lock().unwrap() = Some(handle);
        island::keep_clear_of(app, region);
        crate::on_recording(app, true);
        chrome::hold_escape(app); // (its shortcuts were just made again)
        if self.take.lock().unwrap().as_ref().is_some_and(|t| t.cancel) {
            let _ = self.control(Control::Discard);
        }
        let _ = app.emit("capture://status", json!({"ev": "started", "session": sdir}));
        Ok(sdir)
    }
}

/// One status line of the take: timing and counts for the island; the snap button's note.
fn on_status(app: &AppHandle, e: &StatusEvent) {
    let cap = &app.state::<AppState>().capture;
    rec_chrome(app, e);
    {
        let mut take = cap.take.lock().unwrap();
        if let Some(t) = take.as_mut() {
            match e {
                StatusEvent::Started { .. } | StatusEvent::Resumed { .. } => {
                    t.since = Some(Instant::now());
                    t.paused = false;
                    t.countdown = false;
                }
                StatusEvent::Paused { .. } => {
                    t.elapsed += t.since.take().map_or(0.0, |s| s.elapsed().as_secs_f64());
                    t.paused = true;
                }
                StatusEvent::Snap { n, file, .. } => {
                    t.shots += 1;
                    let mut w = cap.snap_waits.lock().unwrap();
                    if !w.is_empty() {
                        let _ = w.remove(0).send(Some((*n, file.clone())));
                    }
                }
                _ => {}
            }
        }
    }
    if let StatusEvent::Error { code: Some(c), .. } = e {
        let mut w = cap.snap_waits.lock().unwrap();
        if c == "snap" && !w.is_empty() {
            let _ = w.remove(0).send(None);
        }
    }
    match e {
        StatusEvent::Level { .. } => island::send(app, json!({"op": "status", "line": e.to_json()})),
        _ => {
            island::send(app, json!({"op": "status", "line": e.to_json()}));
            island::refresh(app);
        }
    }
}

/// The pen's key (Alt+Shift+D) and the ··· menu's Pen: latch the pen on or off for this take (the Mac's
/// Recorder.togglePen). While it is on, Esc turns it off (the recorded app can't be clicked meanwhile).
pub fn toggle_pen(app: &AppHandle) {
    set_pen(app, None);
}

/// `on`: None toggles. The pen draws only while the take rolls (never paused, never during the countdown).
pub fn set_pen(app: &AppHandle, on: Option<bool>) {
    let cap = &app.state::<AppState>().capture;
    let (region, live) = {
        let mut take = cap.take.lock().unwrap();
        let Some(t) = take.as_mut().filter(|t| !t.countdown) else { return };
        t.pen = on.unwrap_or(!t.pen);
        (t.region, t.pen && !t.paused)
    };
    crate::hotkeys::transient(app, "penesc", live.then_some("Escape"));
    chrome::ink(app, region, live);
    island::refresh(app);
}

/// What was asked of the countdown before the recorder was up to hear it (it clears its commands when it starts, about a
/// second after the area was chosen), to be said again while it still counts: Esc, else Start now.
fn unheard(n: u64, cancel: bool, go: bool) -> Option<Control> {
    match (n, cancel, go) {
        (0, ..) => None,
        (_, true, _) => Some(Control::Discard),
        (_, _, true) => Some(Control::Go),
        _ => None,
    }
}

/// The take's chrome follows its status lines (recording.md §3–4, §7): the countdown, the frame (dashed while paused),
/// the live caption's watcher once it rolls, the low-space line.
fn rec_chrome(app: &AppHandle, e: &StatusEvent) {
    let cap = &app.state::<AppState>().capture;
    let (region, session) = match cap.take.lock().unwrap().as_ref() {
        Some(t) => (t.region, t.session.clone()),
        None => return,
    };
    match e {
        StatusEvent::Other(v) if v["ev"] == "countdown" => {
            let n = v["n"].as_u64().unwrap_or(0);
            let asked = cap.take.lock().unwrap().as_ref().and_then(|t| unheard(n, t.cancel, t.go));
            if let Some(c) = asked {
                let _ = cap.control(c);
                return;
            }
            chrome::countdown(app, region, n, v["total"].as_u64().unwrap_or(n));
            if n > 0 {
                chrome::sound(app, "rec-tick");
            }
        }
        StatusEvent::Other(v) if v["ev"] == "low_space" => {
            let gb = v["free"].as_f64().unwrap_or(0.0) / 1e9;
            let free = if gb >= 1.0 { format!("{gb:.1} GB") } else { format!("{:.0} MB", gb * 1000.0) };
            island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.low_space", "vars": {"free": free},
                "key": "record-low-space", "ms": 6000, "mark": "warning"}));
        }
        StatusEvent::Started { .. } => {
            chrome::countdown(app, region, 0, 0);
            chrome::frame(app, region, false);
            watch_live(app, &session);
        }
        // paused: the frame dashed and the pen put down (it comes back on with the take)
        StatusEvent::Paused { .. } | StatusEvent::Resumed { .. } => {
            let paused = matches!(e, StatusEvent::Paused { .. });
            chrome::frame(app, region, paused);
            let pen = cap.take.lock().unwrap().as_ref().is_some_and(|t| t.pen);
            if pen {
                crate::hotkeys::transient(app, "penesc", (!paused).then_some("Escape"));
                chrome::ink(app, region, !paused);
            }
        }
        _ => {}
    }
}

/// While the take runs (the Mac's RecordingWatch, once a second): the newest line of live/transcript.jsonl goes under
/// the island as the live caption (record.live_caption, default on) — a line closed while paused waits for the resume.
fn watch_live(app: &AppHandle, session: &Path) {
    let (app, session) = (app.clone(), session.to_path_buf());
    std::thread::spawn(move || {
        let file = session.join("live").join("transcript.jsonl");
        let (mut offset, mut pending, mut last) = (0usize, None::<String>, String::new());
        loop {
            std::thread::sleep(Duration::from_secs(1));
            let (paused, same) = match app.state::<AppState>().capture.take.lock().unwrap().as_ref() {
                Some(t) => (t.paused, t.session == session),
                None => (false, false),
            };
            if !same {
                break;
            }
            let raw = std::fs::read(&file).unwrap_or_default();
            if raw.len() < offset {
                offset = 0; // rewritten from scratch
            }
            if let Some(end) = raw[offset..].iter().rposition(|&b| b == b'\n') {
                let chunk = String::from_utf8_lossy(&raw[offset..offset + end + 1]).into_owned();
                offset += end + 1;
                if let Some(t) = chunk.lines().filter_map(|l| serde_json::from_str::<Value>(l).ok()).filter_map(|v| v["text"].as_str().map(str::to_owned)).next_back() {
                    pending = Some(t);
                }
            }
            let on = settings::read_config().pointer("/record/live_caption").and_then(Value::as_bool).unwrap_or(true);
            if !on || paused {
                continue;
            }
            if let Some(t) = pending.take().map(|t| t.trim().to_string()).filter(|t| !t.is_empty() && *t != last) {
                island::send(&app, json!({"op": "caption", "text": t}));
                last = t;
            }
        }
    });
}

/// A saved take that wasn't plain sailing, said once after its own line (the Mac's App.sayRecovered; recording.md
/// §6.6): it ended before Finish ("The recorded display was disconnected — the first 3:12 is kept"), or the grabber
/// was started again and a few seconds are missing. record.py put both in meta.json.
fn say_recovered(app: &AppHandle, session: &Path, duration: f64) {
    let Some(m) = std::fs::read(session.join("meta.json")).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()) else { return };
    let (msg, vars) = if let Some(r) = m.pointer("/ended_early/reason").and_then(Value::as_str) {
        let r = if ["display_gone", "interrupted", "disk_full"].contains(&r) { r } else { "stopped" };
        (format!("rec.partial.{r}"), json!({"length": clock(duration)}))
    } else if m["recovered"].as_array().is_some_and(|a| !a.is_empty()) {
        let lost = m["lost_seconds"].as_f64().unwrap_or(0.0).ceil().max(1.0) as u64;
        ("rec.recovered_lost".to_string(), json!({"n": lost.to_string()}))
    } else {
        return;
    };
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": msg, "vars": vars, "key": "record-recovered", "ms": 8000, "mark": "warning"}));
}

/// `0:42` / `1:02:05`, as the island writes a take's length.
fn clock(secs: f64) -> String {
    let s = secs.max(0.0).round() as u64;
    if s >= 3600 {
        format!("{}:{:02}:{:02}", s / 3600, s / 60 % 60, s % 60)
    } else {
        format!("{}:{:02}", s / 60, s % 60)
    }
}

/// Save Video Only (the Mac's savedVideoOnly): meta.json says so (housekeeping and the skill can tell), the video is
/// selected in File Explorer to send to someone, and the island says so with the way back to it.
fn saved_video_only(app: &AppHandle, session: &Path, duration: f64) {
    let meta = session.join("meta.json");
    let mut m: Value = std::fs::read(&meta).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_else(|| json!({}));
    m["video_only"] = json!(true);
    let _ = std::fs::write(&meta, serde_json::to_string_pretty(&m).unwrap_or_default());
    reveal_video(session);
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.video_only_saved", "vars": {"length": clock(duration)},
        "key": "record-saved", "ms": 8000, "mark": "check", "action": show_button(&scripts::s(session))}));
}

/// The take's video selected in File Explorer (Linux: its folder opened).
pub fn reveal_video(session: &Path) {
    let video = session.join("recording.mp4");
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let arg = format!("/select,{}", crate::paths::normalize(&video).display());
        let _ = std::process::Command::new("explorer").raw_arg(arg).spawn();
    }
    #[cfg(not(windows))]
    {
        let _ = video;
        let _ = std::process::Command::new("xdg-open").arg(session).spawn();
    }
}

/// The button that shows a take's video: File Explorer (Windows), Files (Linux).
fn show_button(session: &str) -> Value {
    let label = if cfg!(windows) { "rec.show_in_explorer" } else { "rec.show_in_files" };
    json!({"a": format!("rec.reveal:{session}"), "label": label})
}

/// "Organizing into X" (how long that usually takes here, and that the items appear there) with Change, and the way
/// to the video (Refile.offerRecording, §6.2). Its mark: the project's folder (where it goes), never a done check on
/// something that just began.
fn say_organizing(app: &AppHandle, session: &str, project: Option<&str>, duration: f64) {
    let name = organize::name(project);
    let (msg, vars) = match organize::usual(duration) {
        Some(u) => ("rec.organizing_usual", json!({"project": name, "minutes": organize::minutes(u).to_string()})),
        None => ("rec.organizing", json!({"project": name})),
    };
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": msg, "vars": vars,
        "key": format!("refile.{session}"), "ms": 8000, "project": project.unwrap_or("inbox"),
        "action": {"a": format!("rec.change:{session}"), "label": "rec.change"}, "second": show_button(session)}));
}

/// Saved, and nothing can organise it in the background: what to do about it (the Mac's Refile.savedNotOrganized).
fn say_saved_no_agent(app: &AppHandle, session: &str) {
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.saved_no_agent", "key": format!("refile.{session}"),
        "ms": 12000, "mark": "warning", "action": {"a": "rec.setup_agent", "label": "rec.set_up_agent"},
        "second": {"a": "rec.copy_request", "label": "rec.copy_request"}, "third": show_button(session)}));
}

/// "Recording saved · 0:42" with the way to the video (Keep the Video Only; or organising couldn't start).
fn say_saved(app: &AppHandle, session: &str, duration: f64, mark: &str) {
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.saved", "vars": {"length": clock(duration)},
        "key": format!("refile.{session}"), "ms": 8000, "mark": mark, "action": show_button(session)}));
}

/// `blurt://record` / `blurt://snap` from a link while Blurt isn't in front: the island asks first, one click to go
/// ahead (the Mac's confirmFromURL: "A link wants to start a screen recording · Start Recording").
pub fn confirm_from_url(app: &AppHandle, what: &str) {
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": format!("rec.url.ask_{what}"), "key": "url-confirm",
        "ms": 10000, "mark": "warning", "action": {"a": format!("rec.url:{what}"), "label": format!("rec.url.{what}")}}));
}

/// The island's buttons on a take's lines: `rec.reveal:<session>` (Show in File Explorer), `rec.again:x,y,w,h`
/// (Record Again: the same area, no picker), `rec.url:record|snap` (a link's go-ahead).
pub fn rec_action(app: &AppHandle, action: &str) {
    if let Some(what) = action.strip_prefix("rec.url:") {
        match what {
            "record" if !app.state::<AppState>().capture.recording() => toggle(app),
            "snap" => snap(app),
            _ => {}
        }
    } else if let Some((from, uids)) = action.strip_prefix("rec.refile:").and_then(|r| r.split_once('|')) {
        offer_refile(app, from, uids);
    } else if let Some(s) = action.strip_prefix("rec.change:") {
        organize::offer_change(app, Path::new(s));
    } else if let Some((to, s)) = action.strip_prefix("rec.move:").and_then(|r| r.split_once('|')) {
        match s.strip_prefix("items:").and_then(|t| t.split_once('|')) {
            Some((from, uids)) => refile_items(app, from, uids, to),
            None => organize::refile(app, Path::new(s), to),
        }
    } else if let Some(s) = action.strip_prefix("rec.reveal:") {
        reveal_video(Path::new(s));
    } else if action == "rec.setup_agent" {
        crate::show_main(app);
        let _ = app.emit("nav", json!({"view": "settings", "pane": "agents"}));
    } else if action == "rec.copy_request" {
        // what to say in an agent app with the skill (WorkBuddy, Cursor…): it organises the recordings left
        use tauri_plugin_clipboard_manager::ClipboardExt;
        let _ = app.clipboard().write_text(l10n::t("rec.request"));
        island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.request_copied", "key": "request-copied", "mark": "check"}));
    } else if let Some(r) = action.strip_prefix("rec.again:") {
        let n: Vec<i64> = r.split(',').filter_map(|x| x.parse().ok()).collect();
        let region = (n.len() == 4 && n[2] > 0 && n[3] > 0).then(|| Region::new(n[0] as i32, n[1] as i32, n[2] as u32, n[3] as u32));
        let app = app.clone();
        std::thread::spawn(move || {
            if let Err(e) = app.state::<AppState>().capture.start(&app, None, region, region.is_none()) {
                if e != "cancelled" {
                    toast_error(&app, "unknown");
                }
            }
        });
    }
}

fn finished(app: &AppHandle, session: &str, res: Result<StatusEvent, blurt_capture::CaptureError>) {
    let st = app.state::<AppState>();
    *st.capture.handle.lock().unwrap() = None;
    let take = st.capture.take.lock().unwrap().take();
    chrome::close_all(app);
    crate::hotkeys::transient(app, "penesc", None);
    #[cfg(windows)]
    let take = take.map(|mut t| {
        if let Some(l) = t.system.take() {
            l.stop();
        }
        t
    });
    crate::on_recording(app, false);
    island::keep_clear_of(app, None);
    let mut v = match &res {
        Ok(e) => e.to_json(),
        Err(e) => json!({"ev": "error", "msg": e.to_string()}),
    };
    v["session"] = json!(session);
    let _ = app.emit("capture://status", &v);
    if let Some(t) = &take {
        t.job.step("capture", "done", None);
        match v["ev"].as_str() {
            Some("stopped") => {
                t.job.step("finalize", "done", None);
                t.job.finish("done", None);
            }
            Some("discarded") => {
                t.job.finish("cancelled", None);
                // record.py cleared the folder made for it; only an empty one is removed
                let _ = std::fs::remove_dir(&t.session);
            }
            _ => t.job.finish("failed", Some(("io", v["msg"].as_str().unwrap_or("recording failed")))),
        }
    }
    crate::watcher::update(app, &[PathBuf::from(session)]);
    let duration = v["duration"].as_f64().unwrap_or(0.0);
    st.capture.snap_waits.lock().unwrap().clear();
    // the take's snaps hung on their threads while it ran; they go with the recording now (snap-and-note.md §11)
    island::refresh_cards(app);
    island::refresh(app);
    match v["ev"].as_str() {
        Some("stopped") => {
            // the take's end in the ears (the Mac's RecordingDone: ✓ and its length); an island without it ignores it
            island::send(app, json!({"op": "rec_done", "length": clock(duration)}));
            chrome::sound(app, "rec-done");
            say_recovered(app, Path::new(session), duration);
            let organize = settings::read_config().pointer("/record/process").and_then(Value::as_str) != Some("off");
            if take.as_ref().is_some_and(|t| t.video_only) {
                saved_video_only(app, Path::new(session), duration);
            } else if organize {
                // K7: a recording is organised as soon as it ends, item by item into projects when it was taken in auto.
                // The island says so at once: "Organizing into X · Change" when an agent was usable a moment ago (the
                // detect cache), else "Organizing…" until the check is done — then where it goes, or that it was saved
                // and isn't organised, with what to do (Set Up an Agent…, Copy Phrase, Show in File Explorer).
                let parent = take.as_ref().map(|t| t.job.id.clone());
                let project = take.as_ref().and_then(|t| t.project.clone());
                let known = agents::usable_cached() == Some(true);
                if known {
                    say_organizing(app, session, project.as_deref(), duration);
                } else {
                    island::send(app, json!({"op": "toast", "kind": "capture", "msg": "rec.preparing", "key": format!("refile.{session}"),
                        "ms": 30000, "mark": "spinner"}));
                }
                let (app2, s, p) = (app.clone(), session.to_string(), project.clone());
                agents::process_take(app, Path::new(session), project, parent, move |r| match r {
                    Ok(_) if !known => say_organizing(&app2, &s, p.as_deref(), duration),
                    Ok(_) => {}
                    Err(code) if code == "no_agent" => say_saved_no_agent(&app2, &s),
                    Err(e) => {
                        eprintln!("blurt: organize {s}: {e}");
                        say_saved(&app2, &s, duration, "warning");
                    }
                });
            } else {
                // Settings → After a recording: Keep the video only
                say_saved(app, session, duration, "check");
            }
        }
        Some("discarded") => {
            // Start Over: the same area again, the countdown as usual
            if let Some(t) = take.as_ref().filter(|t| t.restart) {
                let (app, region) = (app.clone(), t.region);
                std::thread::spawn(move || {
                    if let Err(e) = app.state::<AppState>().capture.start(&app, None, region, region.is_none()) {
                        if e != "cancelled" {
                            toast_error(&app, "unknown");
                        }
                    }
                });
            }
        }
        _ => {
            // nothing was kept: say why, and offer the same area again (the Mac's failedTake alert, on the island)
            let msg = if v["code"] == "no_frames" { "rec.failed.no_frames" } else { "rec.failed.unknown" };
            let again = take.as_ref().and_then(|t| t.region).map_or_else(|| "record".to_string(), |r| format!("rec.again:{},{},{},{}", r.x, r.y, r.w, r.h));
            island::send(app, json!({"op": "toast", "kind": "capture", "msg": msg,
                "key": "record-failed", "ms": 10000, "mark": "warning", "action": {"a": again, "label": "rec.again"}}));
        }
    }
}

/// Tray, record hotkey, island button, blurt://record (spawns: never blocks the caller).
pub fn toggle(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let st = app.state::<AppState>();
        let res = if st.capture.recording() {
            st.capture.control(Control::Stop).map(|_| String::new())
        } else {
            st.capture.start(&app, None, None, true)
        };
        if let Err(e) = res {
            if e != "cancelled" {
                toast_error(&app, if ["scripts", "uv", "busy"].contains(&e.as_str()) { &e } else { "unknown" });
                eprintln!("blurt: record: {e}");
            }
        }
    });
}

/// Wait for a take to end (quit).
pub fn stop_and_wait(app: &AppHandle, timeout: Duration) {
    let st = app.state::<AppState>();
    let h = st.capture.handle.lock().unwrap().clone();
    if let Some(h) = h {
        let _ = h.lock().unwrap().stop_and_wait(timeout);
    }
}

fn append_line(session: &Path, line: &Value) {
    if let Ok(mut f) = std::fs::OpenOptions::new().append(true).create(true).open(session.join("shots.jsonl")) {
        let _ = writeln!(f, "{line}");
    }
}

/// Just under the island, centred: where the note bubble opens.
fn island_anchor(app: &AppHandle) -> Region {
    let r = island::rect(app).unwrap_or(Region::new(0, 0, 1920, 600));
    Region::new(r.x + r.w as i32 / 2 - 1, r.y + 64, 2, 2)
}

// ------------------------------------------------------------------ snaps

/// The snap hotkey: during a recording just a frame (no pause, no note); otherwise pick an area and snap it.
pub fn snap(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let cap = &app.state::<AppState>().capture;
        if cap.recording() {
            snap_in_take(&app);
        } else {
            snap_area(&app);
        }
    });
}

/// The island's snap button: exactly the snap hotkey (the Mac's Island.snapWithNote) — during a take the snap flow
/// into it, the recording going on.
pub fn snap_with_note(app: &AppHandle) {
    snap(app);
}

/// A path as one word of record.py's .cmd file: `%`, whitespace and `|` %-encoded (record.py unquotes it).
fn cmd_path(p: &Path) -> String {
    let mut out = String::new();
    for c in p.to_string_lossy().chars() {
        if c == '%' || c == '|' || c.is_whitespace() {
            let mut b = [0u8; 4];
            for byte in c.encode_utf8(&mut b).bytes() {
                out.push_str(&format!("%{byte:02X}"));
            }
        } else {
            out.push(c);
        }
    }
    out
}

/// During a take (the Mac's ⌥A while recording; snap-and-note.md §11, recording.md §5.8): the snap flow — pick an
/// area, its note, its card on the thread — with the still taken by record.py into the take (its number, the video
/// time, events.jsonl). Nothing during the countdown.
fn snap_in_take(app: &AppHandle) {
    let cap = &app.state::<AppState>().capture;
    let Some((session, project)) = cap.take_for_snap() else { return };
    let a = app.clone();
    let shoot = Box::new(move |r: Region, image: Option<PathBuf>| a.state::<AppState>().capture.shoot_in_take(r, image.as_deref()));
    snap::run_in_take(app, snap::TakeSnap { session, project, shoot });
}

/// Outside a recording: the Mac's snap flow (capture/snap.rs) — pick, the picture frozen in place with the pen and the
/// note bubble beside it, listening; a card (or filed) when the note is done.
fn snap_area(app: &AppHandle) {
    snap::run(app);
}

/// "Edit Note…" on a card: the full note bubble (snap.rs). Blocks: a worker thread.
pub fn edit_note(app: &AppHandle, session: &Path, n: u32, under: Option<Region>, passive: bool) {
    snap::edit_note(app, session, n, under, passive);
}

/// The island's Undo on "Snap discarded".
pub fn snap_undo(app: &AppHandle) {
    snap::undo(app);
}

/// A snap or a voice note is on disk: into the island and filed (project current) or onto a card (auto).
pub(crate) fn captured(app: &AppHandle, session: &Path, project: Option<String>, card: Card) {
    let n = u64::from(card.n);
    match project {
        Some(p) => {
            island::send(app, json!({"op": "card", "card": card, "pull": true}));
            file_now(app, session, vec![n], &p, None);
        }
        None => {
            island::send(app, json!({"op": "card", "card": card, "pull": false}));
            island::refresh_cards(app);
        }
    }
}

/// Captures with a project become its items at once (the Mac's Snapper.file / Captures.write): `captures.py file` —
/// the note is the item, no agent, no tokens — as a process job all the same (the main window lists it), then one
/// quiet line, "Filed to X · KEY-12 · Change". `by`: an assignment to write first ("user": a card dropped on a
/// project; "capture": the note's chip); None when the capture's own line already says where it goes. A project
/// whose folder is gone takes nothing: they stay cards, and the island offers Locate… (the Mac's keepAsCards).
/// Runs on its own thread.
pub(crate) fn file_now(app: &AppHandle, session: &Path, ns: Vec<u64>, project: &str, by: Option<&'static str>) {
    if ns.is_empty() {
        return;
    }
    let (app, session, project) = (app.clone(), session.to_path_buf(), project.to_string());
    std::thread::spawn(move || {
        let reg = Registry::load();
        let entry = (project != "inbox").then(|| reg.project(&project).cloned()).flatten();
        let name = organize::name(Some(&project));
        if entry.as_ref().is_some_and(|p| !p["path"].as_str().is_some_and(|x| Path::new(x).is_dir())) {
            return kept_as_cards(&app, &session, &ns, &project, &name);
        }
        // one being heard goes there with its words (`hear`), not before them as a nameless item
        let ns: Vec<u64> = {
            let h = HEARING.lock().unwrap();
            let (wait, now): (Vec<u64>, Vec<u64>) = ns.iter().partition(|n| h.iter().any(|(s, x)| *s == session && x == *n));
            wait.into_iter().for_each(|n| drop(keep_card(&session, n, Some(project.clone()))));
            now
        };
        if ns.is_empty() {
            return island::refresh_cards(&app);
        }
        if let Some(by) = by {
            for n in &ns {
                append_line(&session, &json!({"n": n, "project": project, "assigned_by": by}));
            }
        }
        let job = JobWriter::new("process", (project != "inbox").then_some(project.as_str()), Some(&session), None, None, &["prepare", "write"]);
        job.mark_filed();
        job.set_captures(&ns);
        job.step("prepare", "done", None);
        job.step("write", "running", None);
        let runner = app.state::<AppState>().runner();
        let mut args = vec!["file".to_string(), scripts::s(&session), "--captures".into()];
        args.extend(ns.iter().map(u64::to_string));
        args.extend(["--project".into(), project.clone(), "--lang".into(), if l10n::lang().starts_with("zh") { "zh" } else { "en" }.into()]);
        match runner.run("captures.py", &args, None, Duration::from_secs(120)) {
            Ok(r) => {
                let made: Vec<&Value> = r["items"].as_array().map(|a| a.iter().collect()).unwrap_or_default();
                let uids: Vec<String> = made.iter().filter_map(|i| i["uid"].as_str().map(str::to_owned)).collect();
                job.set_items(&uids);
                job.step("write", "done", None);
                job.finish("done", None);
                crate::items::bump();
                island::refresh_cards(&app);
                island::refresh(&app);
                let Some(first) = made.first() else { return };
                let ids = format!("{}{}", first["id"].as_str().unwrap_or(""), if uids.len() > 1 { format!(" +{}", uids.len() - 1) } else { String::new() });
                island::send(&app, json!({"op": "toast", "kind": "capture", "msg": "snap.filed", "vars": {"project": name, "ids": ids},
                    "key": format!("filed.{}", scripts::s(&session)), "ms": 6000, "mark": "check", "project": project,
                    "action": {"a": format!("rec.refile:{project}|{}", uids.join(",")), "label": "rec.change"}}));
            }
            Err(e) => {
                eprintln!("blurt: captures.py file: {e}");
                job.finish("failed", Some(("io", &e.to_string())));
                if e.to_string().contains("[folder_missing]") {
                    return kept_as_cards(&app, &session, &ns, &project, &name);
                }
                // nothing was written: they hang as cards, and the island says so
                for n in &ns {
                    append_line(&session, &json!({"n": n, "project": null, "assigned_by": null}));
                }
                island::refresh_cards(&app);
                island::send(&app, json!({"op": "toast", "kind": "capture", "msg": "snap.file_failed", "ms": 6000, "mark": "warning"}));
            }
        }
    });
}

/// Their project's folder is gone: they stay (or become) Unassigned cards, "“X” folder not found · Card kept ·
/// Locate…" (the Mac's MissingFolder.warn).
fn kept_as_cards(app: &AppHandle, session: &Path, ns: &[u64], project: &str, name: &str) {
    for n in ns {
        append_line(session, &json!({"n": n, "project": null, "assigned_by": null}));
    }
    island::refresh_cards(app);
    island::send(app, json!({"op": "toast", "kind": "capture", "msg": "island.missing.card_kept", "vars": {"name": name},
        "key": "missing-folder", "ms": 8000, "mark": "warning",
        "action": {"a": "project.locate", "label": "island.locate", "extra": {"id": project}}}));
}

/// "Change" on "Filed to X": the island's project picker; the items go where the user picks (`items:<from>|<uids>`).
fn offer_refile(app: &AppHandle, from: &str, uids: &str) {
    island::send(app, json!({"op": "pick", "title": "snap.file_to", "current": if from == "inbox" { Value::Null } else { json!(from) },
        "token": format!("items:{from}|{uids}")}));
}

/// Filed items to another project (items.py move, only those still where they were filed), then "Moved to Y · Undo".
fn refile_items(app: &AppHandle, from: &str, uids: &str, to: &str) {
    if from == to || uids.is_empty() {
        return;
    }
    let (app, from, uids, to) = (app.clone(), from.to_string(), uids.to_string(), to.to_string());
    std::thread::spawn(move || {
        let mut args = vec!["move".to_string()];
        args.extend(uids.split(',').filter(|u| !u.is_empty()).map(str::to_owned));
        args.extend(["--project".into(), to.clone(), "--from".into(), from.clone()]);
        if app.state::<AppState>().runner().run("items.py", &args, None, Duration::from_secs(60)).is_err() {
            island::send(&app, json!({"op": "toast", "kind": "capture", "msg": "rec.move_failed", "ms": 6000, "mark": "warning"}));
            return;
        }
        crate::items::bump();
        island::send(&app, json!({"op": "toast", "kind": "capture", "msg": "rec.moved", "vars": {"project": organize::name(Some(&to))},
            "key": "refile.items", "ms": 6000, "mark": "check", "project": to,
            "action": {"a": format!("rec.move:{from}|items:{to}|{uids}"), "label": "island.undo"}}));
        island::refresh(&app);
    });
}

// ------------------------------------------------------------------ voice notes

/// The voice hotkey pressed: start (or stop a running one). `hold` = push-to-talk, ends on release. Windows: Blurt's own
/// microphone and the warm speech server, with the words while you talk (dictation/voice.rs).
#[cfg(dict)]
pub fn voice_start(app: &AppHandle, hold: bool) {
    use crate::dictation::voice::End;
    use crate::dictation::voice_rules;
    let cap = &app.state::<AppState>().capture;
    if cap.recording() {
        toast_error(app, "voice.recording");
        return;
    }
    if cap.voice.lock().unwrap().is_some() {
        voice_stop(app, false);
        return;
    }
    if voice::dictation_busy() {
        island::send(app, json!({"op": "toast", "kind": "dictation", "msg": "voice.dictation_busy"}));
        return;
    }
    let reg = Registry::load();
    let (project, session) = projects::shots_session(&reg);
    *cap.voice.lock().unwrap() = Some(Voice { stdin: None, started: Instant::now(), hold });
    let job = Arc::new(JobWriter::new("voice", project.as_deref(), Some(&session), None, None, &["listen", "transcribe", "file"]));
    job.step("listen", "running", None);
    island::refresh(app);
    let app = app.clone();
    std::thread::spawn(move || {
        let end = voice::run(&app, &session, project.as_deref(), hold);
        *app.state::<AppState>().capture.voice.lock().unwrap() = None;
        match end {
            End::Filed(n, _file, heard, raw) => {
                job.step("listen", "done", None);
                job.set_captures(&[u64::from(n)]);
                voice_filed(&app, &session, project, n, heard, raw, Some(job.as_ref()), false);
            }
            End::Parked { n, file, parked, unsure, structured } => {
                // "Voice note discarded · Undo" / "No sound detected · Keep": the wav waits under another name
                job.finish("cancelled", None);
                let token = format!("{n}-{}", std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis()));
                let secs = if unsure { voice_rules::UNSURE_SECONDS } else { voice_rules::UNDO_SECONDS };
                PARKED.lock().unwrap().push((token.clone(), session.clone(), project.clone(), n, file, parked.clone(), structured));
                island::send(&app, json!({"op": "toast", "kind": "dictation", "key": "voice.discarded",
                    "msg": if unsure { "voice.nothing_short" } else { "voice.discarded" }, "ms": (secs * 1000.0) as u64,
                    "action": {"a": format!("voice.undo:{token}"), "label": if unsure { "voice.keep" } else { "dictation.toast.undo" }}}));
                std::thread::spawn(move || {
                    std::thread::sleep(Duration::from_secs_f64(secs + 1.0));
                    let mut p = PARKED.lock().unwrap();
                    if let Some(ix) = p.iter().position(|x| x.0 == token) {
                        p.remove(ix);
                        let _ = std::fs::remove_file(&parked);
                    }
                });
            }
            End::Cancelled => {
                job.finish("cancelled", None);
            }
            End::Nothing { check_mic } => {
                job.finish("cancelled", None);
                island::send(&app, json!({"op": "toast", "kind": "dictation", "msg": if check_mic { "voice.nothing" } else { "voice.nothing_short" }, "ms": 5000}));
            }
            End::NoMic => {
                job.finish("failed", Some(("mic", "voice note failed")));
                toast_error(&app, "voice.mic");
            }
        }
        island::refresh(&app);
    });
}

/// Discarded voice notes waiting for their Undo / Keep: (token, session, project, n, "shots/NNN.wav", the parked wav,
/// Structured).
#[cfg(dict)]
type ParkedNote = (String, PathBuf, Option<String>, u32, String, PathBuf, bool);
#[cfg(dict)]
static PARKED: Mutex<Vec<ParkedNote>> = Mutex::new(Vec::new());

/// A voice note was heard, or couldn't be: its line(s) in shots.jsonl (the words, "" when it holds none; with Structured, the
/// transcript as heard beside them, `said_raw`), the card, and why there are no words (`quiet`: only on the card).
#[cfg(dict)]
#[allow(clippy::too_many_arguments)]
fn voice_filed(app: &AppHandle, session: &Path, project: Option<String>, n: u32, heard: voice::Heard, raw: Option<String>, job: Option<&JobWriter>, quiet: bool) {
    if let Ok(t) = &heard {
        crate::dictation::engine::note_heard();
        let mut line = json!({"n": n, "said": t});
        if let Some(r) = &raw {
            line["said_raw"] = json!(r);
        }
        append_line(session, &line);
    }
    let why = heard.as_ref().err().cloned();
    let said = heard.ok().filter(|t| !t.is_empty());
    if let Some(job) = job {
        job.step("transcribe", if said.is_some() { "done" } else { "skipped" }, None);
        job.finish("done", None);
    }
    let wordless = said.is_none();
    let mut card = Card::voice(session, n, said);
    if !wordless {
        return captured(app, session, project, card);
    }
    card.words = Some(if why.is_some() { "failed" } else { "none" }.into());
    let project = keep_card(session, u64::from(n), project);
    captured(app, session, project, card);
    if !quiet {
        say_unheard(app, session, u64::from(n), why.as_deref());
    }
}

/// A capture whose spoken note has no words yet doesn't go into its project as an untitled item: it stays a card, and goes on
/// (`intended_project`) once its words are here (the Mac's `cardKeepingProject`). → where it goes now.
pub(crate) fn keep_card(session: &Path, n: u64, project: Option<String>) -> Option<String> {
    if let Some(p) = project {
        append_line(session, &json!({"n": n, "project": null, "assigned_by": null, "intended_project": p}));
    }
    None
}

/// The island says why a note has no words (`why`; None: it was heard, and holds none), with Try Again, or the model's download.
#[cfg(dict)]
pub(crate) fn say_unheard(app: &AppHandle, session: &Path, n: u64, why: Option<&str>) {
    crate::dictation::engine::note_unheard(app, &words_key(session, n), json!({"session": scripts::s(session), "n": n}), why);
}
#[cfg(not(dict))]
pub(crate) fn say_unheard(_app: &AppHandle, _session: &Path, _n: u64, _why: Option<&str>) {}

/// (one line per capture: two notes that failed each keep their Try Again)
#[cfg(dict)]
fn words_key(session: &Path, n: u64) -> String {
    format!("words:{}#{n}", session.display())
}

/// Notes being heard again now: their cards say so.
static HEARING: Mutex<Vec<(PathBuf, u64)>> = Mutex::new(Vec::new());

/// Captures whose Edit Note is open: nothing is filed under it.
static EDITING: Mutex<Vec<(PathBuf, u64)>> = Mutex::new(Vec::new());

/// Held while a capture's Edit Note is open.
pub(crate) struct Editing(PathBuf, u64);

impl Editing {
    pub(crate) fn start(session: &Path, n: u64) -> Editing {
        EDITING.lock().unwrap().push((session.to_path_buf(), n));
        Editing(session.to_path_buf(), n)
    }
}

impl Drop for Editing {
    fn drop(&mut self) {
        let mut e = EDITING.lock().unwrap();
        if let Some(i) = e.iter().position(|(s, n)| *s == self.0 && *n == self.1) {
            e.remove(i);
        }
    }
}

/// A kept card (`keep_card`) goes on to its project once it has what it waited for: words, or typed ones.
pub(crate) fn goes_on(app: &AppHandle, session: &Path, n: u64) {
    if EDITING.lock().unwrap().iter().any(|(s, x)| s == session && *x == n) {
        return; // (once it closes: snap.rs `edit_note`)
    }
    if let Some(p) = goes_to(session, n) {
        file_now(app, session, vec![n], &p, Some("capture"));
    }
}

/// Where a capture goes on to now: it hangs, was on its way somewhere, and isn't a note without words.
fn goes_to(session: &Path, n: u64) -> Option<String> {
    let m = lines_of(session).remove(&n)?;
    let card = cards_of(session).into_iter().find(|c| u64::from(c.n) == n).filter(|_| !projects::is_organized(session))?;
    let p = m.get("intended_project").and_then(Value::as_str)?;
    (card.text.is_some() || card.words.is_none()).then(|| p.to_string())
}

/// What a note heard again leaves in the capture's line: its words; a screenshot's note that holds none, or whose recording is
/// gone, is no note any more (the Mac's too); nothing when it couldn't be heard.
#[cfg_attr(not(dict), allow(dead_code))]
fn after_hearing(voice_note: bool, heard: &Result<String, String>) -> Option<Value> {
    match heard {
        Ok(t) if t.is_empty() && !voice_note => Some(json!({"voice": null})),
        Err(e) if e == "gone" && !voice_note => Some(json!({"voice": null})),
        Ok(t) => Some(json!({"said": t})),
        Err(_) => None,
    }
}

/// A screenshot's spoken note, polished as a dictation is once its card is there (a second or so): its words become the
/// tidied ones, the transcript stays beside them (`said_raw`). Filed meanwhile, it goes there with these (`file_now`).
#[cfg(dict)]
pub(crate) fn polish_said(app: &AppHandle, session: &Path, n: u64, raw: &str) {
    if !crate::dictation::engine::polishes_notes() {
        return;
    }
    let key = (session.to_path_buf(), n);
    HEARING.lock().unwrap().push(key.clone());
    let better = crate::dictation::engine::polish_note(&app.state::<AppState>().runner(), raw);
    let editing = EDITING.lock().unwrap().contains(&key);
    if let Some(l) = better.filter(|_| !editing).and_then(|t| said_again(&lines_of(session).remove(&n)?, raw, &t)) {
        append_line(session, &l);
    }
    HEARING.lock().unwrap().retain(|k| *k != key);
    goes_on(app, session, n);
    island::refresh_cards(app);
}
#[cfg(not(dict))]
pub(crate) fn polish_said(_app: &AppHandle, _session: &Path, _n: u64, _raw: &str) {}

/// The line that puts a note's tidied words in place of the heard ones; None when the user changed or deleted it meanwhile.
#[cfg_attr(not(dict), allow(dead_code))]
fn said_again(m: &serde_json::Map<String, Value>, raw: &str, better: &str) -> Option<Value> {
    let same = m.get("said").and_then(Value::as_str) == Some(raw) && m.get("deleted") != Some(&Value::Bool(true));
    same.then(|| json!({"n": m.get("n"), "said": better, "said_raw": raw}))
}

/// Try Again on a note without words (its card's menu, the island's line, Home and the Cards page).
#[cfg(dict)]
pub fn hear_again(app: &AppHandle, session: &Path, n: u64) {
    let (app, session) = (app.clone(), session.to_path_buf());
    std::thread::spawn(move || hear(&app, &session, n, false));
}
#[cfg(not(dict))]
pub fn hear_again(_app: &AppHandle, _session: &Path, _n: u64) {}

/// Notes left without words — Blurt quit first, the speech model wasn't there — are heard now, one after another: at launch, and
/// when a speech model came in. Quietly: their cards show it.
#[cfg(dict)]
pub fn hear_left(app: &AppHandle) {
    let left = |c: &Card| c.words.as_deref() == Some("failed");
    for (s, n) in card_batches().iter().flat_map(|s| cards_of(s).into_iter().filter(left).map(|c| (s.clone(), u64::from(c.n))).collect::<Vec<_>>()) {
        if !hear(app, &s, n, true) {
            return;
        }
    }
}

/// A note's recording heard again: its words into its line and its card, and the capture on to where it was going. False when
/// trying another one now would end the same way (no speech model, a refused key).
#[cfg(dict)]
fn hear(app: &AppHandle, session: &Path, n: u64, quiet: bool) -> bool {
    let line = |n: u64| lines_of(session).remove(&n).unwrap_or_default();
    let key = (session.to_path_buf(), n);
    let m = line(n);
    let Some(voice) = m.get("voice").and_then(Value::as_str).filter(|_| wordless(&m, false).is_some()) else { return true };
    {
        let mut h = HEARING.lock().unwrap();
        if h.contains(&key) {
            return true;
        }
        h.push(key.clone());
    }
    island::send(app, json!({"op": "toast_drop", "keys": [words_key(session, n)]}));
    island::refresh_cards(app);
    let wav = session.join(voice);
    let heard = if wav.is_file() {
        voice::hear_whole(&app.state::<AppState>().runner(), &wav).map(|t| t.trim().to_string())
    } else {
        Err("gone".into())
    };
    if heard.is_ok() {
        crate::dictation::engine::note_heard();
    }
    // (deleted, or given its words meanwhile: what the user did stands)
    let now = line(n);
    let over = now.get("deleted") == Some(&Value::Bool(true)) || wordless(&now, false).is_none();
    let voice_note = now.get("type").and_then(Value::as_str) == Some("voice");
    let left = (!over).then(|| after_hearing(voice_note, &heard)).flatten();
    if let Some(mut l) = left.clone() {
        if l.get("voice").is_some() {
            let _ = std::fs::remove_file(&wav);
        }
        l["n"] = json!(n);
        append_line(session, &l);
        // a screenshot's note is polished (a voice note is, when it was Structured)
        if let Some(raw) = l["said"].as_str().filter(|s| !s.is_empty() && !voice_note) {
            let better = crate::dictation::engine::polish_note(&app.state::<AppState>().runner(), raw);
            if let Some(l) = better.and_then(|t| said_again(&line(n), raw, &t)) {
                append_line(session, &l);
            }
        }
    }
    // (its line first: a drop on a project meanwhile waits for it, `file_now`)
    HEARING.lock().unwrap().retain(|k| *k != key);
    if over {
        island::refresh_cards(app);
        return true;
    }
    if left.is_some() {
        goes_on(app, session, n);
    }
    island::refresh_cards(app);
    // (a screenshot's note that holds no words is gone: nothing to try again, and its card has no line about it)
    let kept = voice_note || heard.is_err();
    if !quiet && kept && !heard.as_ref().is_ok_and(|t| !t.is_empty()) {
        say_unheard(app, session, n, heard.as_ref().err().map(String::as_str));
    }
    !crate::dictation::flow::AsrFailure::definite(heard.err().as_deref())
}

/// At launch: spoken notes a crash cut off (recording.rs `cut_off`) come back as cards with their words — a voice note
/// where it was going, a screenshot's as a voice note of its own in Unassigned, unless nothing was said in it.
#[cfg(dict)]
pub fn recover_notes(app: &AppHandle, launched: std::time::SystemTime) {
    use crate::dictation::recording;
    let runner = app.state::<AppState>().runner();
    for c in recording::cut_off(&voice::live_dir(), launched) {
        let heard = crate::dictation::engine::recognise_note(&runner, &c.wav);
        let line = c.wav.with_extension("json");
        let snap = c.about["kind"] == json!("snap");
        if snap && heard.as_ref().is_ok_and(|t| t.trim().is_empty()) {
            let _ = std::fs::remove_file(&c.wav);
            let _ = std::fs::remove_file(&line);
            continue;
        }
        // its batch (a new one's folder may not be there yet), unless an agent has taken it up since or its store is gone
        let own = c.about["session"].as_str().map(PathBuf::from).filter(|s| {
            projects::is_open_batch(s) || !s.exists() && s.ancestors().nth(2).is_some_and(Path::is_dir)
        });
        let project = own.as_ref().and_then(|_| c.about["project"].as_str()).map(str::to_owned);
        let session = own.unwrap_or_else(projects::inbox_shots_session);
        let n = voice::next_n(&session);
        let file = format!("shots/{n:03}.wav");
        if recording::move_file(&c.wav, &session.join(&file)).is_err() {
            continue; // the next launch tries again
        }
        let _ = std::fs::remove_file(&line);
        voice::write_line(&session, n, &file, c.seconds, project.as_deref(), c.ended);
        voice_filed(app, &session, project, n, heard.map(|t| t.trim().to_string()), None, None, true);
        island::refresh(app);
    }
}

/// "Voice note discarded · Undo" / "No sound detected · Keep" clicked (island action `voice.undo:<token>`): the note
/// is filed after all, heard whole.
#[cfg(dict)]
pub fn voice_undo(app: &AppHandle, action: &str) {
    let token = action.strip_prefix("voice.undo:").unwrap_or("");
    let found = {
        let mut p = PARKED.lock().unwrap();
        p.iter().position(|x| x.0 == token).map(|ix| p.remove(ix))
    };
    let Some((_, session, project, n, file, parked, structured)) = found else { return };
    let app = app.clone();
    std::thread::spawn(move || {
        if let Some((heard, raw)) = crate::dictation::voice::unpark(&app, &session, n, &file, &parked, structured, project.as_deref()) {
            voice_filed(&app, &session, project, n, heard, raw, None, false);
        }
        island::refresh(&app);
    });
}

/// The voice hotkey pressed: start (or stop a running one). `hold` = push-to-talk, ends on release.
#[cfg(not(dict))]
pub fn voice_start(app: &AppHandle, hold: bool) {
    let cap = &app.state::<AppState>().capture;
    if cap.recording() {
        toast_error(app, "voice.recording");
        return;
    }
    if cap.voice.lock().unwrap().is_some() {
        voice_stop(app, false);
        return;
    }
    let runner = app.state::<AppState>().runner();
    let reg = Registry::load();
    let (project, session) = projects::shots_session(&reg);
    let cfg = settings::read_config();
    let silence = cfg.pointer("/record/voice/silence_ms").and_then(Value::as_u64).unwrap_or(1500);
    let mut args = vec!["voice".to_string(), scripts::s(&session), "--silence-ms".into(), silence.to_string(), "--max".into(), "120".into()];
    if hold {
        args.push("--hold".into());
    }
    if let Some(p) = &project {
        args.extend(["--project".into(), p.clone()]);
    }
    let Ok(argv) = runner.argv("tk_recorder.py", &args) else {
        toast_error(app, "scripts");
        return;
    };
    let mut c = scripts::command(&argv);
    c.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null());
    let mut child = match c.spawn() {
        Ok(ch) => ch,
        Err(_) => {
            toast_error(app, "voice.mic");
            return;
        }
    };
    *cap.voice.lock().unwrap() = Some(Voice { stdin: child.stdin.take(), started: Instant::now(), hold });
    let job = Arc::new(JobWriter::new("voice", project.as_deref(), Some(&session), None, None, &["listen", "transcribe", "file"]));
    job.step("listen", "running", None);
    island::refresh(app);
    let stdout = child.stdout.take();
    let app = app.clone();
    std::thread::spawn(move || {
        let mut done: Option<Value> = None;
        let mut failed: Option<String> = None;
        for line in stdout.map(BufReader::new).into_iter().flat_map(|r| r.lines().map_while(Result::ok)) {
            let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
            match v["ev"].as_str() {
                Some("level") => island::send(&app, json!({"op": "level", "rms": v["rms"]})),
                Some("done") => done = Some(v),
                Some("error") => failed = v["code"].as_str().map(str::to_owned),
                _ => {}
            }
        }
        let _ = child.wait();
        *app.state::<AppState>().capture.voice.lock().unwrap() = None;
        let Some(d) = done else {
            match failed {
                Some(code) => {
                    job.finish("failed", Some((&code, "voice note failed")));
                    toast_error(&app, "voice.mic");
                }
                None => job.finish("cancelled", None),
            }
            island::refresh(&app);
            return;
        };
        job.step("listen", "done", None);
        job.step("transcribe", "running", None);
        let n = d["n"].as_u64().unwrap_or(0);
        job.set_captures(&[n]);
        let wav = session.join(d["file"].as_str().unwrap_or(""));
        let runner = app.state::<AppState>().runner();
        let said = runner
            .run("transcribe.py", &["note".into(), scripts::s(&wav), "--language".into(), "auto".into()], None, Duration::from_secs(120))
            .ok()
            .and_then(|r| r["text"].as_str().map(str::to_owned))
            .filter(|t| !t.trim().is_empty());
        if let Some(t) = &said {
            append_line(&session, &json!({"n": n, "said": t}));
        }
        job.step("transcribe", if said.is_some() { "done" } else { "skipped" }, None);
        job.finish("done", None);
        captured(&app, &session, project, Card::voice(&session, n as u32, said));
        island::refresh(&app);
    });
}

/// Release of the push-to-talk key, the island's stop / Esc (cancel).
pub fn voice_stop(app: &AppHandle, cancel: bool) {
    let st = app.state::<AppState>();
    let mut v = st.capture.voice.lock().unwrap();
    #[cfg(dict)]
    if v.as_ref().is_some_and(|v| v.stdin.is_none()) {
        drop(v);
        crate::dictation::voice::stop(cancel);
        return;
    }
    if let Some(stdin) = v.as_mut().and_then(|v| v.stdin.as_mut()) {
        let _ = stdin.write_all(if cancel { b"cancel\n" } else { b"stop\n" });
        let _ = stdin.flush();
    }
}

/// The push-to-talk key went up: ends a held note (a quick press keeps listening until silence).
pub fn voice_released(app: &AppHandle) {
    let held = app.state::<AppState>().capture.voice.lock().unwrap().as_ref().is_some_and(|v| v.hold || v.started.elapsed() >= Duration::from_millis(350));
    if held {
        voice_stop(app, false);
    }
}

// ------------------------------------------------------------------ cards (K7)

/// Captures waiting under the island: in the inbox store's open shots batches, lines with no project, not deleted —
/// and a snap taken while a project was current whose note sent it to Unassigned (its line in that project's batch says
/// project null; the Mac's cards hang from any store's batch, Snapper.cardBatches).
pub fn load_cards() -> Vec<Card> {
    card_batches().iter().flat_map(|s| cards_of(s)).collect()
}

/// A batch's captures that no project, agent or bin has taken: shots.jsonl folded, less what batch.json says was filed one by
/// one (`local`, "C-003"). Kept in memory until either file changes: every refresh of the cards asks for every batch, and each
/// snap filed into a project leaves one behind.
fn unfiled(session: &Path) -> Arc<Vec<(u64, serde_json::Map<String, Value>)>> {
    type Stamp = [Option<(std::time::SystemTime, u64)>; 2];
    type Known = std::collections::HashMap<PathBuf, (Stamp, Arc<Vec<(u64, serde_json::Map<String, Value>)>>)>;
    static KNOWN: Mutex<Option<Known>> = Mutex::new(None);
    let stamp = ["shots.jsonl", "batch.json"].map(|f| std::fs::metadata(session.join(f)).ok().and_then(|m| Some((m.modified().ok()?, m.len()))));
    if let Some((at, v)) = KNOWN.lock().unwrap().get_or_insert_default().get(session) {
        if *at == stamp {
            return v.clone();
        }
    }
    let batch = if stamp[1].is_some() { settings::read_json(&session.join("batch.json")).unwrap_or_default() } else { Value::Null };
    let filed = |n: u64| batch["local"].get(format!("C-{n:03}").as_str()).is_some();
    let none = |m: &serde_json::Map<String, Value>, k: &str| m.get(k).is_none_or(Value::is_null);
    let v: Arc<Vec<_>> = Arc::new(
        lines_of(session)
            .into_iter()
            // (no project, and not handed to an agent on the Mac: "ai")
            .filter(|(n, m)| m.get("deleted") != Some(&Value::Bool(true)) && none(m, "project") && none(m, "assigned_by") && !filed(*n))
            .collect(),
    );
    KNOWN.lock().unwrap().get_or_insert_default().insert(session.to_path_buf(), (stamp, v.clone()));
    v
}

/// The shots batches that can hold cards, oldest first: Unassigned's, and the projects' (a note that has no words yet stays a
/// card there, `keep_card`; the Mac's `Snapper.restore` looks there too).
fn card_batches() -> Vec<PathBuf> {
    shots_batches(&Registry::load().stores()).into_iter().filter(|p| !unfiled(p).is_empty() && !projects::is_organized(p)).collect()
}

/// `stores`' shots batches, oldest first.
fn shots_batches(stores: &[PathBuf]) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = stores
        .iter()
        .flat_map(|s| std::fs::read_dir(s.join("sessions")).into_iter().flatten())
        .filter_map(Result::ok)
        .filter(|e| e.file_name().to_string_lossy().ends_with("-shots") && e.file_type().is_ok_and(|t| !t.is_file()))
        .map(|e| e.path())
        .collect();
    v.sort_by(|a, b| a.file_name().cmp(&b.file_name()));
    v
}

/// One batch's unfiled captures (shots.jsonl: later lines for the same n win, field by field).
pub fn cards_of(session: &Path) -> Vec<Card> {
    card_lines(session).into_iter().filter(|l| l.taken.is_none()).map(|l| l.card).collect()
}

/// A card with when it was captured (`wall`) and when it was dragged out into another app (`taken`; None: it hangs),
/// both epoch seconds.
pub struct CardLine {
    pub card: Card,
    pub taken: Option<f64>,
    pub wall: Option<f64>,
}

impl CardLine {
    /// The card for the island: its fields, `wall` and (in History) `taken`.
    pub fn to_json(&self) -> Value {
        let mut v = serde_json::to_value(&self.card).unwrap_or_default();
        v["wall"] = json!(self.wall);
        if let Some(t) = self.taken {
            v["taken"] = json!(t);
        }
        v
    }
}

/// The cards hanging now (load_cards), as the island shows them: with when each was captured.
pub fn load_card_values() -> Vec<Value> {
    card_batches().iter().flat_map(|s| card_lines(s)).filter(|l| l.taken.is_none()).map(|l| l.to_json()).collect()
}

/// One batch's unfiled, undeleted captures with when each was dragged out into another app (`taken`, epoch seconds;
/// None: it hangs) — the Mac's Recently Taken; captures.py skips a taken one too.
pub fn card_lines(session: &Path) -> Vec<CardLine> {
    let hearing: Vec<u64> = HEARING.lock().unwrap().iter().filter(|(s, _)| s == session).map(|(_, n)| *n).collect();
    unfiled(session)
        .iter()
        .map(|(n, m)| (*n, m))
        // a snap whose note is still open is no card yet (it flies in when the note is done)
        .filter(|(n, _)| !snap::noting(session, *n))
        .map(|(n, m)| {
            // the typed words, then the said ones (the Mac's CardNote.merged; captures.py's item has both)
            let text = snap::merged(m.get("text").and_then(Value::as_str), m.get("said").and_then(Value::as_str));
            let voice_only = m.get("type").and_then(Value::as_str) == Some("voice");
            let mut card = match (voice_only, m.get("marked").and_then(Value::as_str).or(m.get("file").and_then(Value::as_str))) {
                (false, Some(f)) => Card::from_shot(session, n as u32, f, text),
                _ => Card::voice(session, n as u32, text),
            };
            // dropped on the island (drag-drop.md §3): a file card refers to its file ("ref"), a text card is a voice
            // card with no recording (captures.py reads both the same way)
            card.reference = m.get("ref").and_then(Value::as_str).filter(|r| !r.is_empty()).map(str::to_owned);
            // its file moved or deleted (no bookmark to find it again, as the Mac has): said on the card
            card.missing = card.reference.as_deref().is_some_and(|r| !Path::new(r).exists());
            card.words = wordless(m, hearing.contains(&n)).map(str::to_owned);
            card.text_card = voice_only && m.get("voice").and_then(Value::as_str).is_none_or(|v| v.is_empty());
            CardLine { card, taken: m.get("taken").and_then(Value::as_f64), wall: m.get("wall").and_then(Value::as_f64) }
        })
        .collect()
}

/// A batch's captures: shots.jsonl folded (later lines for the same n win, field by field).
fn lines_of(session: &Path) -> std::collections::BTreeMap<u64, serde_json::Map<String, Value>> {
    let raw = std::fs::read_to_string(session.join("shots.jsonl")).unwrap_or_default();
    let mut by_n: std::collections::BTreeMap<u64, serde_json::Map<String, Value>> = Default::default();
    for line in raw.lines() {
        let Ok(Value::Object(m)) = serde_json::from_str::<Value>(line) else { continue };
        let Some(n) = m.get("n").and_then(Value::as_u64) else { continue };
        let e = by_n.entry(n).or_default();
        for (k, v) in m {
            e.insert(k, v);
        }
    }
    by_n
}

/// Why a spoken note has no words (overlay::Card `words`): being heard now, heard and there are none (`said` is ""), or it
/// couldn't be heard (`said` is null, with a recording). None: they are here, or nothing was said.
fn wordless(m: &serde_json::Map<String, Value>, hearing: bool) -> Option<&'static str> {
    let has = |k: &str| m.get(k).and_then(Value::as_str).is_some_and(|s| !s.trim().is_empty());
    if !has("voice") || has("said") {
        return None;
    }
    Some(if hearing { "waiting" } else if m.get("said").is_some_and(Value::is_string) { "none" } else { "failed" })
}

/// The Cards panel's History (the Mac's CardsSegment.used): cards dragged out or pasted into another app in the last
/// 7 days, newest use first, each with `taken` (epoch seconds) and `wall` (when it was captured).
pub fn load_history() -> Vec<Value> {
    let now = chrono::Utc::now().timestamp_millis() as f64 / 1000.0;
    let mut out: Vec<(f64, Value)> = shots_batches(&Registry::load().stores())
        .iter()
        .flat_map(|s| card_lines(s))
        .filter_map(|l| l.taken.filter(|t| now - t < 7.0 * 86_400.0).map(|t| (t, l.to_json())))
        .collect();
    out.sort_by(|a, b| b.0.total_cmp(&a.0));
    out.into_iter().map(|(_, v)| v).collect()
}

/// A card is thrown away (K7: `{"n", "deleted": true}`). Its files stay: the island offers Undo for a few seconds.
pub fn remove_card(session: &Path, n: u64) {
    append_line(session, &json!({"n": n, "deleted": true}));
}

/// Undo of a delete: the card hangs again.
pub fn restore_card(session: &Path, n: u64) {
    append_line(session, &json!({"n": n, "deleted": false}));
}

/// A card dragged into another app has been used: it leaves its thread (the Mac's Snapper.takeOut, `{"n", "taken":
/// wall}`) — not deleted, its files stay.
pub fn take_card(session: &Path, n: u64) {
    let wall = chrono::Utc::now().timestamp_millis() as f64 / 1000.0;
    append_line(session, &json!({"n": n, "taken": wall}));
}

/// Put Back (Undo of a drag-out): on its thread again.
pub fn put_back_card(session: &Path, n: u64) {
    append_line(session, &json!({"n": n, "taken": null}));
}

/// The next free `n` of a shots batch (tk_recorder.py next_shot_n): past every shots.jsonl line and every file in shots/.
fn next_shot_n(session: &Path) -> u64 {
    let raw = std::fs::read_to_string(session.join("shots.jsonl")).unwrap_or_default();
    let lines = raw.lines().filter_map(|l| serde_json::from_str::<Value>(l).ok()?["n"].as_u64());
    let files = std::fs::read_dir(session.join("shots")).into_iter().flatten().filter_map(Result::ok).filter_map(|e| {
        let name = e.file_name().to_string_lossy().into_owned();
        name.chars().take_while(char::is_ascii_digit).collect::<String>().parse::<u64>().ok()
    });
    lines.chain(files).max().unwrap_or(0) + 1
}

/// A screenshot the system took (Settings → General → Cards, record.collect_system_shots): copied into the shots batch
/// as the next capture — a card, or filed into `project` as a snap would be. The file itself stays where it was.
pub fn import_system_shot(session: &Path, project: Option<&str>, src: &Path) -> Option<Card> {
    import_picture(session, project, src, "system")
}

/// A picture file copied in as a card (its own format kept: png / jpg): `source` says where it came from ("system":
/// the system's screenshot folder; "drop": dropped on the island).
pub fn import_picture(session: &Path, project: Option<&str>, src: &Path, source: &str) -> Option<Card> {
    let ext = src.extension()?.to_string_lossy().to_lowercase();
    std::fs::create_dir_all(session.join("shots")).ok()?;
    let n = next_shot_n(session);
    let file = format!("shots/{n:03}.{ext}");
    std::fs::copy(src, session.join(&file)).ok()?;
    Some(picture_line(session, project, n, &file, source, None))
}

/// A picture as PNG bytes (decoded from another format, or image data a drag carried) written in as a card.
pub fn add_png_card(session: &Path, png: &[u8], source: &str) -> Option<Card> {
    std::fs::create_dir_all(session.join("shots")).ok()?;
    let n = next_shot_n(session);
    let file = format!("shots/{n:03}.png");
    std::fs::write(session.join(&file), png).ok()?;
    Some(picture_line(session, None, n, &file, source, None))
}

/// A file card (drag-drop.md §3): `face` (PNG: the file's thumbnail or icon) is only how it looks; the card refers
/// to the file (shots.jsonl "ref", as the Mac writes it; captures.py makes it the item's attachment). `temporary`: the
/// file sits where it won't stay (a chat app's cache, %TEMP%): a copy goes to `<session>/files/<NNN>/` first (the
/// Mac's batch layout) and the card refers to that. The original is never moved, written or deleted.
pub fn add_file_card(session: &Path, face: &[u8], file: &Path, temporary: bool) -> Option<Card> {
    std::fs::create_dir_all(session.join("shots")).ok()?;
    let n = next_shot_n(session);
    let reference = if temporary {
        let dir = session.join("files").join(format!("{n:03}"));
        let dst = dir.join(file.file_name()?);
        std::fs::create_dir_all(&dir).and_then(|_| std::fs::copy(file, &dst)).ok().map(|_| dst).unwrap_or_else(|| file.to_path_buf())
    } else {
        file.to_path_buf()
    };
    let face_file = format!("shots/{n:03}.png");
    std::fs::write(session.join(&face_file), face).ok()?;
    Some(picture_line(session, None, n, &face_file, "drop", Some(&reference.to_string_lossy())))
}

/// A text card: text or a link dropped on the island, a voice card with no recording (the Mac's addText).
pub fn add_text_card(session: &Path, text: &str) -> Option<Card> {
    std::fs::create_dir_all(session).ok()?;
    let n = next_shot_n(session);
    let wall = chrono::Utc::now().timestamp_millis() as f64 / 1000.0;
    append_line(session, &json!({"n": n, "file": null, "marked": null, "t": null, "wall": wall, "region": [], "voice": null,
                                  "text": text, "strokes": [], "type": "voice", "source": "drop", "project": null}));
    let mut c = Card::voice(session, n as u32, Some(text.to_string()));
    c.text_card = true;
    Some(c)
}

fn picture_line(session: &Path, project: Option<&str>, n: u64, file: &str, source: &str, reference: Option<&str>) -> Card {
    let wall = chrono::Utc::now().timestamp_millis() as f64 / 1000.0;
    let mut line = json!({"n": n, "file": file, "marked": null, "t": null, "wall": wall, "region": [], "voice": null,
                          "text": null, "strokes": [], "type": "shot", "source": source, "project": project});
    if project.is_some() {
        line["assigned_by"] = json!("capture");
    }
    if let Some(r) = reference {
        line["ref"] = json!(r);
    }
    append_line(session, &line);
    let mut c = Card::from_shot(session, n as u32, file, None);
    c.reference = reference.map(str::to_owned);
    c
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_snap_image_path_is_one_word_of_the_cmd_file() {
        let p = Path::new("C:\\Users\\Ann Lee\\.blurt\\run\\snap 100%|1.png");
        let w = cmd_path(p);
        assert_eq!(w, "C:\\Users\\Ann%20Lee\\.blurt\\run\\snap%20100%25%7C1.png");
        assert_eq!(w.split_whitespace().count(), 1);
        assert_eq!(cmd_path(Path::new("/home/me/.blurt/run/截图.png")), "/home/me/.blurt/run/截图.png");
    }

    #[test]
    fn what_the_countdown_was_asked_before_the_recorder_was_up_is_said_again() {
        assert_eq!(unheard(3, false, false), None);
        assert_eq!(unheard(3, false, true), Some(Control::Go));
        assert_eq!(unheard(3, true, true), Some(Control::Discard)); // Esc after Start now: nothing is recorded
        assert_eq!(unheard(0, true, true), None); // it is over: the recorder heard it
    }

    #[test]
    fn a_note_without_words_says_why() {
        let d = tempfile::tempdir().unwrap();
        let s = d.path();
        append_line(s, &json!({"n": 1, "type": "voice", "file": null, "voice": "shots/001.wav", "said": null, "project": "p1", "assigned_by": "capture"}));
        assert!(cards_of(s).is_empty(), "on its way into its project");
        assert_eq!(keep_card(s, 1, Some("p1".into())), None);
        append_line(s, &json!({"n": 2, "type": "voice", "file": null, "voice": "shots/002.wav", "said": null, "project": null}));
        append_line(s, &json!({"n": 2, "said": ""}));
        append_line(s, &json!({"n": 3, "type": "voice", "file": null, "voice": "shots/003.wav", "said": "加个搜索", "project": null}));
        append_line(s, &json!({"n": 4, "file": "shots/004.png", "voice": "shots/004.wav", "said": null, "text": "typed", "project": null}));
        append_line(s, &json!({"n": 5, "file": "shots/005.png", "project": null}));
        append_line(s, &json!({"n": 6, "type": "voice", "file": null, "text": "dropped on the island", "project": null}));
        let words = || cards_of(s).into_iter().map(|c| c.words).collect::<Vec<_>>();
        let w = |x: &str| Some(x.to_string());
        assert_eq!(words(), [w("failed"), w("none"), None, w("failed"), None, None], "a card, not a nameless item in its project");
        assert_eq!(lines_of(s)[&1]["intended_project"], "p1", "…where it goes once it has its words");
        HEARING.lock().unwrap().push((s.to_path_buf(), 1));
        assert_eq!(words()[0], w("waiting"));
        HEARING.lock().unwrap().retain(|k| k.0 != s);
        append_line(s, &json!({"n": 1, "said": "改一下标题"}));
        assert_eq!((words()[0].clone(), cards_of(s)[0].text.as_deref()), (None, Some("改一下标题")));
    }

    #[test]
    fn a_kept_card_goes_on_once_it_has_words() {
        let d = tempfile::tempdir().unwrap();
        let s = d.path();
        let to = |n| goes_to(s, n);
        for (n, kind) in [(1, "voice"), (2, "shot"), (3, "voice"), (4, "shot")] {
            append_line(s, &json!({"n": n, "type": kind, "file": (kind == "shot").then_some("shots/x.png"), "voice": "shots/x.wav", "said": null, "project": "p1", "assigned_by": "capture"}));
            assert_eq!(to(n), None, "filed: not a card");
            keep_card(s, n, Some("p1".into()));
            assert_eq!(to(n), None, "still without words");
        }
        let heard = |n: u64, voice: bool, r: Result<&str, &str>| {
            let mut l = after_hearing(voice, &r.map(String::from).map_err(String::from)).unwrap_or(json!({}));
            l["n"] = json!(n);
            append_line(s, &l);
        };
        heard(1, true, Ok("改一下标题"));
        heard(2, false, Ok("")); // a picture whose note held nothing goes as a picture
        heard(3, true, Ok(""));
        heard(4, false, Err("asr_slow"));
        assert_eq!([to(1), to(2), to(3), to(4)], [Some("p1".into()), Some("p1".into()), None, None]);
        append_line(s, &json!({"n": 3, "text": "typed in Edit Note"}));
        assert_eq!(to(3), Some("p1".into()));
        append_line(s, &json!({"n": 4, "text": "typed", "said": "said"}));
        assert_eq!(cards_of(s)[3].text.as_deref(), Some("typed\nsaid"), "both, as its item has them");
        // an agent organized the batch meanwhile: it has the capture already
        std::fs::write(s.join("batch.json"), json!({"agent_at": "2026-12-27T10:00:00+08:00"}).to_string()).unwrap();
        assert_eq!(to(1), None);
    }

    #[test]
    fn filing_one_card_leaves_the_others_hanging() {
        let d = tempfile::tempdir().unwrap();
        let store = |name: &str, day: &str| {
            let s = d.path().join(name).join("sessions").join(format!("{day}-shots"));
            std::fs::create_dir_all(&s).unwrap();
            (d.path().join(name), s)
        };
        let ((inbox, a), (shop, b)) = (store("inbox", "20261227-100000"), store("shop", "20261226-090000"));
        std::fs::create_dir_all(inbox.join("sessions/20261227-110000")).unwrap(); // a recording: no batch
        for n in 1..=3 {
            append_line(&a, &json!({"n": n, "file": format!("shots/{n:03}.png"), "project": null}));
        }
        // captures.py file: the card's line, and its item in batch.json
        std::fs::write(a.join("batch.json"), json!({"local": {"C-002": "01X"}, "processing": false, "agent_at": null}).to_string()).unwrap();
        append_line(&b, &json!({"n": 1, "type": "voice", "voice": "shots/001.wav", "said": null, "project": null, "assigned_by": null, "intended_project": "p1"}));
        append_line(&b, &json!({"n": 2, "file": "shots/002.png", "project": null, "assigned_by": "ai"}));
        assert_eq!(shots_batches(&[inbox, shop]), [b.clone(), a.clone()], "Unassigned's and the projects', oldest first");
        let ns = |s: &Path| cards_of(s).iter().map(|c| c.n).collect::<Vec<_>>();
        assert_eq!((ns(&a), ns(&b)), (vec![1, 3], vec![1]));
        assert!(!projects::is_organized(&a) && !projects::is_organized(&b));
        // an agent's run took the batch
        std::fs::write(a.join("batch.json"), json!({"local": {}, "processing": false, "agent_at": "2026-12-27T10:00:00+08:00"}).to_string()).unwrap();
        std::fs::write(b.join("items.json"), "{}").unwrap();
        assert!(projects::is_organized(&a) && projects::is_organized(&b));
    }

    #[test]
    fn a_notes_polished_words_never_replace_what_the_user_changed() {
        let m = |v: Value| v.as_object().cloned().unwrap();
        let (raw, better) = ("呃这个按钮太浅了", "这个按钮太浅了。");
        assert_eq!(said_again(&m(json!({"n": 3, "said": raw})), raw, better), Some(json!({"n": 3, "said": better, "said_raw": raw})));
        assert_eq!(said_again(&m(json!({"n": 3, "said": "改成主色"})), raw, better), None);
        assert_eq!(said_again(&m(json!({"n": 3, "said": null})), raw, better), None);
        assert_eq!(said_again(&m(json!({"n": 3, "said": raw, "deleted": true})), raw, better), None);
    }

    #[test]
    fn cards_from_shots_jsonl() {
        let d = tempfile::tempdir().unwrap();
        let s = d.path();
        let lines = [
            json!({"n": 1, "file": "shots/001.png", "type": "shot", "project": null}),
            json!({"n": 2, "type": "voice", "file": null, "voice": "shots/002.wav", "project": null}),
            json!({"n": 2, "said": "加个搜索"}),
            json!({"n": 3, "file": "shots/003.png", "project": "p1", "assigned_by": "capture"}),
            json!({"n": 4, "file": "shots/004.png", "project": null}),
            json!({"n": 4, "deleted": true}),
            json!({"n": 1, "project": "p2", "assigned_by": "user"}),
            json!({"n": 5, "file": "shots/005.png"}),
        ];
        std::fs::write(s.join("shots.jsonl"), lines.iter().map(|l| l.to_string() + "\n").collect::<String>()).unwrap();
        let c = cards_of(s);
        let ns: Vec<u32> = c.iter().map(|c| c.n).collect();
        assert_eq!(ns, [2, 5]);
        assert_eq!((c[0].kind.as_str(), c[0].text.as_deref()), ("voice", Some("加个搜索")));
        assert_eq!(c[1].kind, "shot");
        remove_card(s, 5);
        assert_eq!(cards_of(s).len(), 1);
        restore_card(s, 5);
        assert_eq!(cards_of(s).len(), 2, "Undo hangs it again");
        take_card(s, 5);
        assert_eq!(cards_of(s).len(), 1, "dragged out: off its thread");
        assert!(card_lines(s).iter().any(|l| l.card.n == 5 && l.taken.is_some()), "…and in History");
        put_back_card(s, 5);
        assert_eq!(cards_of(s).len(), 2, "put back");
        let shot = d.path().join("Screenshot 2026-11-02 101500.png");
        std::fs::write(&shot, b"png").unwrap();
        let c = import_system_shot(s, None, &shot).unwrap();
        assert_eq!((c.n, c.file.as_deref()), (6, Some("shots/006.png")), "after every n so far");
        assert!(s.join("shots/006.png").is_file() && shot.is_file(), "copied, the original stays");
        assert_eq!(cards_of(s).len(), 3, "a card");
        // a snap whose note is still open is no card yet: it flies in when the note is done
        snap::set_noting(Some((s, 6)));
        assert_eq!(cards_of(s).len(), 2, "still being noted");
        snap::set_noting(None);
        assert_eq!(cards_of(s).len(), 3, "done: a card");
        // before the shot's n is known: anything written from the next free n on is the open note's
        snap::noting_from(s, 7);
        append_line(s, &json!({"n": 7, "file": "shots/007.png", "project": null}));
        assert_eq!(cards_of(s).len(), 3, "a shot still being taken is no card");
        snap::set_noting(None);
    }
}
