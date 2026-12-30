//! The screen, to the phone: the platform-neutral half of RemoteScreen.swift (docs/design/remote.md §Screen, §What it costs). The
//! backend captures, crops, scales and encodes; this decides how much, cuts frames into datagrams, paces keyframes on a direct path,
//! holds back on the relay's stream, asks for a resend when the picture stops, and sends the pointer's place and shape.
//!
//!  • the pointer isn't in the video: its place goes 60 times a second when it moves and twice a second regardless (15 / every 5 s
//!    on the relay's stream, where nothing is lost); its shape when it changes. To a phone that numbers its pointer instructions the
//!    place comes with the newest number it includes (input.rs `Told`), and goes when that changes too.
//!  • the rate follows the phone's reports (`Rate`); idle (nobody touching the phone) it drops to 5 fps.
//!  • over the relay's stream a frame goes whole, and nothing more goes once more than 1.5 s of picture is on its way: keys go the
//!    same way and mustn't wait behind it. Nothing at all arriving for 6 s means those bytes went down a dead path: a keyframe.
//!  • a frame the way out can't take is dropped, and the picture can't go on without the frames before it: the next one sent is a
//!    keyframe (`Screen::keyframe`), asked for once the way clears.
//!  • a still picture: `Screen::refresh` until a resend comes out under 1.5 KB (at most 8), then nothing.
//!  • several displays (displays.rs): the one the pointer is on, followed with some hysteresis, or the one the phone pinned. A move
//!    to another is `Screen::set_display` when the backend can and the shapes match, else the stream starts again there; either way
//!    a new screenView (with the display's id) and a keyframe.
//!  • repairs (repair.rs, docs/design/remote-realtime.md), what the phone offered of what this host does, named in screenView: the
//!    last second of pieces kept and sent again when the phone names them (nack); a frame lost for good answered with the backend's
//!    recovery frame (ltr, only when its encoder makes one); parity pieces when the round trip is long and pieces go missing (fec).
//!
//! The sink runs on the backend's thread and never touches the backend (its `stop` may be waiting for that thread); the ticker does.
//!
//! `ScreenSession::stop` returns at once: the server calls it holding its own lock, the one every phone's connection needs, and the
//! backend's stop joins its capture thread, however long that takes. The backend's half runs on a thread of its own, and the next
//! picture on the same backend waits for it before it starts (`Stopping`): one backend, one screen, and a late stop mustn't end the new
//! one (docs/design/remote-realtime.md §A picture that stopped).

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::SeqCst};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use crate::channel::Chan;
use crate::displays::{self, Follow};
use crate::host::{DisplayInfo, EncodedFrame, FrameSink, ScreenConfig};
use crate::input::{Cmd, Shared, Told};
use crate::pace::Pacer;
use crate::packets::{cursor, pack_payload, Kind, VideoPacket};
use crate::rate::{Probe, Rate};
use crate::repair::{Answer, HostRepair};
use crate::sharpen::Sharpen;
use crate::wire::{Crop, ScreenReport, ScreenRequest, ToPhone};

/// Across streams, so a late piece of the last one can't pass for a frame of this one.
static FRAME_ID: AtomicU32 = AtomicU32::new(0);

/// The phone's request within reason: a number out of range mustn't trap anything.
pub fn clamp(r: &ScreenRequest) -> ScreenRequest {
    let mut r = r.clone();
    r.fps = r.fps.clamp(1, 120);
    r.width = r.width.clamp(64, 8192);
    r.height = r.height.clamp(64, 8192);
    r.bitrate = r.bitrate.clamp(100_000, 50_000_000);
    r.crop = r.crop.valid();
    r
}

/// The output size: the display's shape, as large as the phone asked for, even numbers.
pub fn fit(w: i64, h: i64, aspect: f64) -> (u32, u32) {
    let aspect = if aspect.is_finite() && aspect > 0.1 { aspect } else { 1.6 };
    let (w, h) = (w as f64, h as f64);
    let (ow, oh) = if w / h > aspect { (h * aspect, h) } else { (w, w / aspect) };
    (((ow as u32) / 2 * 2).max(64), ((oh as u32) / 2 * 2).max(64))
}

struct St {
    running: bool,
    rate: Rate,
    relayed: bool,
    idle: bool,
    started: Instant,
    // the way out
    sent_total: usize,
    received_total: usize,
    last_report_at: f64,
    report_bytes: usize,
    report_since: f64,
    busy_skips: i64,
    held_since: f64,
    paced_until: f64,
    /// datagrams waiting for their turn, and whether a task is sending them (`send`)
    pacer: Pacer,
    pacing: bool,
    was_whole: bool,
    // keyframes
    broken: bool,
    /// the backend was asked for a keyframe then and hasn't made one since
    key_owed: Option<f64>,
    restart: Restart,
    /// the last datagram of the last frame, and whether it has gone a second time (`tail`)
    last_piece: Option<(f64, Vec<u8>)>,
    last_key_at: f64,
    last_key_asked: f64,
    last_key_answered: f64,
    key_through: usize,
    // a still picture
    last_frame_at: f64,
    last_refresh_at: f64,
    /// a resend asked of the encoder and not back yet, and the quantiser ceiling it was asked under
    refresh_pending: Option<u8>,
    /// the still picture sent again, step by step, until it's sharp
    sharpen: Sharpen,
    /// this stream's encoder takes a quantiser ceiling (`Screen::caps_quantiser`)
    capped: bool,
    /// and takes another rate for nothing (`Screen::rate_change_is_cheap`): resends may go faster than the bitrate
    cheap_rate: bool,
    /// a still picture's resends that went faster than the rate since the phone's last report (rate.rs)
    probe: Probe,
    /// the rate the encoder is set to: the bitrate, or the faster pace of those resends while they go
    encoder_rate: i64,
    // the pointer: its place as last sent, and the phone's number that went with it
    last_cursor: Option<((f64, f64), Option<u32>)>,
    tick: u64,
    // measurements
    encoded: u32,
    bytes: usize,
    keyframes: u32,
    skipped: u32,
    refreshes: u32,
    stats_since: f64,
    // NACK, recovery frames, parity
    repair: HostRepair,
}

impl St {
    fn new(rate: Rate, relayed: bool) -> St {
        let encoder_rate = rate.bitrate;
        St {
            running: true,
            rate,
            relayed,
            idle: false,
            started: Instant::now(),
            sent_total: 0,
            received_total: 0,
            last_report_at: 0.0,
            report_bytes: 0,
            report_since: 0.0,
            busy_skips: 0,
            held_since: 0.0,
            paced_until: 0.0,
            pacer: Pacer::default(),
            pacing: false,
            was_whole: false,
            broken: false,
            key_owed: None,
            restart: Restart::default(),
            last_piece: None,
            last_key_at: 0.0,
            last_key_asked: 0.0,
            last_key_answered: 0.0,
            key_through: 0,
            last_frame_at: 0.0,
            last_refresh_at: 0.0,
            refresh_pending: None,
            sharpen: Sharpen::finished(),
            capped: false,
            cheap_rate: true,
            probe: Probe::default(),
            encoder_rate,
            last_cursor: None,
            tick: 0,
            encoded: 0,
            bytes: 0,
            keyframes: 0,
            skipped: 0,
            refreshes: 0,
            stats_since: 0.0,
            repair: HostRepair::default(),
        }
    }

    fn now(&self) -> f64 {
        self.started.elapsed().as_secs_f64()
    }

    fn fps(&self) -> u32 {
        (if self.idle { self.rate.fps.min(5) } else { self.rate.fps }) as u32
    }
}

/// When a backend that has stopped giving pictures is started again. A stream can end with the phone still connected: a GPU reset, an
/// encoder that stops answering. Input went on working and the picture stayed where it was until the phone connected again
/// (docs/design/remote-realtime.md §10).
#[derive(Debug, Default)]
struct Restart {
    /// in a row, without a picture between
    tries: u32,
    not_before: f64,
}

/// A keyframe asked of the backend and not made in this long: the backend is stuck. A keyframe always comes, still screen or not.
const KEY_LATE: f64 = 5.0;
/// Starts that fail in a row before the phone is told why.
const RESTARTS: u32 = 5;

impl Restart {
    fn due(&self, now: f64, ended: bool, key_owed: Option<f64>) -> bool {
        now >= self.not_before && (ended || key_owed.is_some_and(|at| now - at > KEY_LATE))
    }

    fn tried(&mut self, now: f64) {
        self.not_before = now + (0.5 * 2f64.powi(self.tries.min(6) as i32)).min(30.0);
        self.tries += 1;
    }

    fn picture(&mut self) {
        *self = Restart::default();
    }
}

/// A frame's last piece goes once more when nothing has followed it for this long. On a still screen nothing follows: lost on the way,
/// the phone can't know there was a frame, so it can't ask for it, and shows the picture before it until something moves.
const TAIL: f64 = 0.12;

/// The backend stops still under way, per backend (its address): a start waits for them.
struct Stopping {
    under_way: Mutex<Vec<usize>>,
    done: Condvar,
}

static STOPPING: Stopping = Stopping { under_way: Mutex::new(Vec::new()), done: Condvar::new() };

impl Stopping {
    fn key(b: &Shared) -> usize {
        Arc::as_ptr(b) as *const () as usize
    }

    fn begin(&self, key: usize) {
        self.under_way.lock().unwrap_or_else(|e| e.into_inner()).push(key);
    }

    fn end(&self, key: usize) {
        let mut v = self.under_way.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(i) = v.iter().position(|k| *k == key) {
            v.swap_remove(i);
        }
        self.done.notify_all();
    }

    fn wait(&self, key: usize) {
        let v = self.under_way.lock().unwrap_or_else(|e| e.into_inner());
        drop(self.done.wait_while(v, |v| v.contains(&key)).unwrap_or_else(|e| e.into_inner()));
    }
}

pub struct ScreenSession {
    st: Arc<Mutex<St>>,
    chan: Arc<Chan>,
    backend: Shared,
    input: std::sync::mpsc::Sender<Cmd>,
    told: Arc<Told>,
    stopped: Arc<AtomicBool>,
    log: Arc<dyn Fn(serde_json::Value) + Send + Sync>,
    view: Arc<View>,
}

/// Which display, and what's needed to move to another.
struct View {
    follow: Mutex<Follow>,
    /// the backend's displays, kept fresh by the server (empty: one display, the backend's own)
    displays: Arc<Mutex<Vec<DisplayInfo>>>,
    config: Mutex<ScreenConfig>,
    /// the phone's box for the picture
    asked: (i64, i64),
    sink: FrameSink,
    codec: Mutex<String>,
    switching: AtomicBool,
    rt: tokio::runtime::Handle,
    /// the repairs the phone offered (ScreenRequest.features)
    offered: Option<Vec<String>>,
}

/// Where the pointer is on the desktop: the backend's word for it, else worked out from the display shown.
fn pointer_desktop(i: &dyn crate::host::Input, shown: Option<&DisplayInfo>) -> Option<(f64, f64)> {
    i.pointer_desktop().or_else(|| Some(displays::desktop(shown?, i.pointer()?)))
}

impl ScreenSession {
    /// Starts the backend's stream (blocking: a portal may ask first; run it off the server's tasks). Err: the sentence for
    /// ToPhone.screenFailed.
    #[allow(clippy::too_many_arguments)]
    pub fn start(
        r: &ScreenRequest,
        chan: Arc<Chan>,
        backend: Shared,
        input: std::sync::mpsc::Sender<Cmd>,
        rt: tokio::runtime::Handle,
        log: Arc<dyn Fn(serde_json::Value) + Send + Sync>,
        all: Arc<Mutex<Vec<DisplayInfo>>>,
        told: Arc<Told>,
    ) -> Result<ScreenSession, String> {
        let r = clamp(r);
        // the last picture on this backend has stopped, all of it, before this one touches it
        STOPPING.wait(Stopping::key(&backend));
        // a dialog the user answers (Wayland's portal) is waited on without the backend's lock: input goes on meanwhile
        let wait = backend.lock().unwrap().screen().and_then(|s| s.prepare());
        if let Some(wait) = wait {
            wait()?;
        }
        let relayed = chan.relay;
        // away for the ceiling: a relay, the go-between's direct path, or an overlay network (Tailscale, ZeroTier)
        let rate = Rate::new(r.bitrate, r.fps, chan.away());
        // the display: the one pinned, else the one under the pointer; its shape is the picture's
        let (aspect, display, pinned) = {
            let mut b = backend.lock().unwrap();
            let list = b.displays();
            *all.lock().unwrap() = list.clone();
            let p = b.input().pointer_desktop();
            let first = displays::first(&list, r.display.as_deref(), p);
            let shape = first.as_deref().and_then(|id| displays::find(&list, id)).map(|d| d.width / d.height.max(1.0));
            // pinned only to a display that's there (one gone since the phone chose it: follow)
            let pinned = r.display.clone().filter(|id| displays::find(&list, id).is_some());
            (shape.unwrap_or_else(|| b.display_aspect()), first, pinned)
        };
        // a viewer's window is the most the picture needs (RemoteScreenRequest.box)
        let (bw, bh) = r.boxed();
        let (width, height) = fit(bw, bh, aspect);
        let st = Arc::new(Mutex::new(St::new(rate, relayed)));
        let (bitrate, fps) = {
            let s = st.lock().unwrap();
            (s.rate.bitrate as u32, s.rate.fps as u32)
        };
        let config = ScreenConfig {
            width,
            height,
            bitrate,
            fps,
            codecs: r.codecs.clone().unwrap_or_else(|| vec!["hevc".into()]),
            crop: r.crop.to_host(),
            display: display.clone(),
            capture_fps: ScreenConfig::capture_for(fps),
            repairs: HostRepair::repairs_offered(r.features.as_deref()),
        };
        let sink: FrameSink = {
            let (st, chan, rt, log) = (st.clone(), chan.clone(), rt.clone(), log.clone());
            Arc::new(move |f: EncodedFrame| frame(&st, &chan, &rt, &log, f))
        };
        let info = {
            let mut b = backend.lock().unwrap();
            let Some(screen) = b.screen() else {
                return Err(NO_SCREEN.into());
            };
            let info = screen.start(&config, sink.clone())?;
            // what the phone offered, of what this host does: nack and fec always, ltr when this encoder makes recovery frames
            let (capped, cheap) = (screen.caps_quantiser(), screen.rate_change_is_cheap());
            let mut s = st.lock().unwrap();
            s.repair = HostRepair::negotiate(r.features.as_deref(), screen.supports_recovery());
            s.capped = capped;
            s.cheap_rate = cheap;
            drop(s);
            info
        };
        let features = st.lock().unwrap().repair.names();
        chan.send(&ToPhone::ScreenView {
            width: info.width,
            height: info.height,
            codec: Some(info.codec.clone()),
            display: display.clone(),
            features: features.clone(),
        });
        log(serde_json::json!({"event": "remote_screen", "state": "on", "width": width, "height": height, "bitrate": bitrate,
                               "fps": fps, "codec": info.codec, "relay": relayed, "display": display, "features": features}));
        let view = Arc::new(View {
            follow: Mutex::new(Follow::new(pinned, display)),
            displays: all,
            config: Mutex::new(config),
            asked: r.boxed(),
            sink,
            codec: Mutex::new(info.codec),
            switching: AtomicBool::new(false),
            rt: rt.clone(),
            offered: r.features.clone(),
        });
        let s = ScreenSession { st, chan, backend, input, told, stopped: Arc::new(AtomicBool::new(false)), log, view };
        s.ticker(&rt, if relayed { 15 } else { 60 });
        Ok(s)
    }

    /// The handle the ticker and a display switch work with.
    fn parts(&self) -> Parts {
        Parts {
            st: self.st.clone(),
            chan: self.chan.clone(),
            backend: self.backend.clone(),
            input: self.input.clone(),
            told: self.told.clone(),
            stopped: self.stopped.clone(),
            log: self.log.clone(),
            view: self.view.clone(),
        }
    }

    /// The phone pinned a display (Some), or wants the one the pointer is on again (None). A pinned display comes with the pointer in
    /// its middle.
    pub fn pin(&self, id: Option<String>) {
        let p = self.parts();
        let known = id.as_deref().is_some_and(|i| displays::find(&p.view.displays.lock().unwrap(), i).is_some());
        let mut f = p.view.follow.lock().unwrap();
        match id {
            Some(id) if known => {
                f.pinned = Some(id.clone());
                if f.shown.as_deref() == Some(id.as_str()) {
                    drop(f);
                    let _ = p.input.send(Cmd::MoveTo(0.5, 0.5));
                } else {
                    drop(f);
                    p.switch(id, true);
                }
            }
            Some(_) => {} // not one of ours (gone already): nothing changes
            None => f.pinned = None,
        }
    }

    /// The server's fresh list of displays: if the one shown went, back to following on the one under the pointer; if it was turned, its
    /// picture again in the new shape.
    pub fn displays_changed(&self) {
        let p = self.parts();
        let list = p.view.displays.lock().unwrap().clone();
        let to = {
            let pointer = {
                let mut b = p.backend.lock().unwrap();
                b.input().pointer_desktop()
            };
            let picture = {
                let c = p.view.config.lock().unwrap();
                c.width as f64 / c.height.max(1) as f64
            };
            p.view.follow.lock().unwrap().displays_changed(&list, pointer, picture)
        };
        if let Some(id) = to {
            p.switch(id, false);
        }
    }

    /// The display being shown now (its id), for the server's log and tests.
    pub fn shown(&self) -> Option<String> {
        self.view.follow.lock().unwrap().shown.clone()
    }

    fn ticker(&self, rt: &tokio::runtime::Handle, hz: u64) {
        let p = self.parts();
        rt.spawn(async move {
            let mut t = tokio::time::interval(Duration::from_micros(1_000_000 / hz));
            t.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            let mut last_shape: Option<Vec<u8>> = None;
            loop {
                t.tick().await;
                if p.stopped.load(SeqCst) || p.chan.is_closed() {
                    return;
                }
                if let Some(id) = tick(&p, hz, &mut last_shape) {
                    p.switch(id, false);
                }
            }
        });
    }

    pub fn set_crop(&self, c: Crop) {
        // a stream started again (another display, a backend that ended) begins at the part in view now
        self.view.config.lock().unwrap().crop = c.valid().to_host();
        if let Some(s) = self.backend.lock().unwrap().screen() {
            s.set_crop(c.valid().to_host());
        }
    }

    /// The pointer to this place on the screen being shown: the view moved away from it.
    pub fn pointer_to(&self, x: f32, y: f32) {
        if x.is_finite() && y.is_finite() {
            let _ = self.input.send(Cmd::MoveTo(x.clamp(0.0, 1.0) as f64, y.clamp(0.0, 1.0) as f64));
        }
    }

    /// What arrived at the phone: the rate follows it.
    pub fn report(&self, asked: &ScreenReport) {
        let frames = asked.frames.clamp(0, 10_000);
        let lost = asked.lost.clamp(0, frames);
        let received = asked.received.clamp(0, 1 << 50) as usize;
        let rtt = asked.rtt.map(|r| if r.is_finite() { r.clamp(0.0, 60.0) } else { 0.0 });
        let change = {
            let mut s = self.st.lock().unwrap();
            let now = s.now();
            let seconds = (now - s.report_since).max(0.1);
            let sent = (s.report_bytes as f64 * 8.0 / seconds) as i64;
            let delivered = (received.saturating_sub(s.received_total) as f64 * 8.0 / seconds) as i64;
            if received > s.received_total {
                s.held_since = 0.0;
            }
            s.received_total = received;
            s.last_report_at = now;
            let in_one = s.relayed && !self.chan.has_datagrams();
            // a keyframe is a lump, not a queue
            let backed_up = in_one
                && now - s.last_key_at > 2.0
                && s.sent_total.saturating_sub(received) > 64_000usize.max(s.rate.bitrate as usize / 8 * 3 / 4);
            let busy = s.busy_skips;
            let probed = s.probe.take();
            let changed = s.rate.update_probed(frames, lost, busy, backed_up, rtt, sent, delivered, probed);
            if changed {
                s.encoder_rate = s.rate.bitrate;
            }
            if let Some((group, loss)) = s.repair.adapt(rtt) {
                (self.log)(serde_json::json!({"event": "remote_screen_repair", "fec_group": group, "loss": (loss * 1000.0).round() / 1000.0,
                                             "rtt": rtt.unwrap_or(-1.0)}));
            }
            s.busy_skips = 0;
            s.report_bytes = 0;
            s.report_since = now;
            changed.then(|| (s.rate.bitrate as u32, s.fps(), lost, sent))
        };
        if let Some((bitrate, fps, lost, sent)) = change {
            if let Some(sc) = self.backend.lock().unwrap().screen() {
                sc.set_rate(bitrate, fps);
            }
            (self.log)(serde_json::json!({"event": "remote_screen_rate", "bitrate": bitrate, "fps": fps, "lost": lost, "sent": sent}));
        }
    }

    /// Nobody's touching the phone: a long job scrolling by doesn't need every frame.
    pub fn pace(&self, idle: bool) {
        let (bitrate, fps) = {
            let mut s = self.st.lock().unwrap();
            if s.idle == idle {
                return;
            }
            s.idle = idle;
            (s.rate.bitrate as u32, s.fps())
        };
        if let Some(sc) = self.backend.lock().unwrap().screen() {
            sc.set_rate(bitrate, fps);
        }
    }

    /// The phone asks four times a second until one lands: one on its way needs a moment to arrive, or they'd pile up.
    pub fn keyframe(&self) {
        {
            let mut s = self.st.lock().unwrap();
            let now = s.now();
            let in_one = s.relayed && !self.chan.has_datagrams();
            // the one asked for is still arriving, and on a thin link another would only bury it
            if in_one && s.received_total < s.key_through && now - s.last_key_at < 6.0 {
                return;
            }
            if now < s.paced_until || now - s.last_key_answered <= 0.7 {
                return;
            }
            s.last_key_answered = now;
            s.last_key_asked = now;
            s.key_owed.get_or_insert(now);
            s.sharpen.again();
        }
        if let Some(sc) = self.backend.lock().unwrap().screen() {
            sc.keyframe();
        }
    }

    /// The phone's word on the picture (Kind::VideoFeedback): pieces sent again at once, references the encoder may use now, or a
    /// recovery frame (a keyframe without ltr).
    pub fn feedback(&self, d: &[u8]) {
        let answer = {
            let mut s = self.st.lock().unwrap();
            if !s.running {
                return;
            }
            let (now, rate) = (s.now(), s.rate.bitrate);
            s.repair.feedback(d, rate, now)
        };
        match answer {
            Some(Answer::Resend(pieces)) => {
                let mut s = self.st.lock().unwrap();
                if s.relayed && !self.chan.has_datagrams() {
                    return; // the stream loses nothing: asked for before the path changed
                }
                s.pacer.push_again(pieces);
                send(&self.st, &mut s, &self.chan, &self.view.rt);
            }
            Some(Answer::Acknowledged(refs)) => {
                if let Some(sc) = self.backend.lock().unwrap().screen() {
                    sc.acknowledged(&refs);
                }
            }
            Some(Answer::Recover) => {
                self.st.lock().unwrap().sharpen.again();
                if let Some(sc) = self.backend.lock().unwrap().screen() {
                    sc.recovery_frame();
                }
            }
            Some(Answer::Keyframe) => self.keyframe(),
            None => {}
        }
    }

    /// The repairs this stream uses (screenView.features), for tests and the log.
    pub fn features(&self) -> Option<Vec<String>> {
        self.st.lock().unwrap().repair.names()
    }

    pub fn stop(&self) {
        if self.stopped.swap(true, SeqCst) {
            return;
        }
        {
            let mut s = self.st.lock().unwrap();
            s.running = false;
            // what the last stats line didn't cover
            let now = s.now();
            if s.encoded > 0 {
                stats(&mut s, now, &self.log);
            }
        }
        // the backend's half off the caller's thread (see the top of this file); the next start waits for it
        let (backend, log) = (self.backend.clone(), self.log.clone());
        let key = Stopping::key(&backend);
        STOPPING.begin(key);
        let finish = move || finish_stop(&backend, key, &log);
        if let Err(e) = std::thread::Builder::new().name("blurt-screen-stop".into()).spawn(finish) {
            // no thread to be had: stop here rather than not at all
            (self.log)(serde_json::json!({"event": "remote_screen", "state": "stop_inline", "why": e.to_string()}));
            finish_stop(&self.backend, key, &self.log);
        }
    }
}

/// The backend's half of a stop: the lock only to tell the capture to end, its threads waited for without it; then the next start may go.
fn finish_stop(backend: &Shared, key: usize, log: &Arc<dyn Fn(serde_json::Value) + Send + Sync>) {
    let wait = backend.lock().unwrap_or_else(|e| e.into_inner()).screen().and_then(|sc| sc.begin_stop());
    if let Some(wait) = wait {
        wait();
    }
    STOPPING.end(key);
    log(serde_json::json!({"event": "remote_screen", "state": "off"}));
}

impl Drop for ScreenSession {
    fn drop(&mut self) {
        self.stop();
    }
}

pub const NO_SCREEN: &str = "This computer can't show its screen on the phone yet.";

/// Ahead of the phone by more than a moment's worth: nothing more goes until it catches up. If its reports stop, so does this.
fn holding_back(s: &mut St, chan: &Chan) -> bool {
    let now = s.now();
    let in_one = s.relayed && !chan.has_datagrams();
    if !in_one || s.sent_total.saturating_sub(s.received_total) <= 48_000usize.max(s.rate.bitrate as usize / 8 * 3 / 2) {
        s.held_since = 0.0;
        return false;
    }
    if s.held_since == 0.0 {
        s.held_since = now;
    }
    if now - s.held_since > 6.0 {
        // nothing arrived at all: those bytes went down a dead path; start over from a keyframe
        s.held_since = 0.0;
        s.sent_total = s.received_total;
        s.broken = true;
        return false;
    }
    now - s.last_report_at < 3.0
}

/// What may go now goes, and a task sends the rest in its turn (pace.rs). Under the lock its caller holds: taking it again here hung
/// the backend's thread for good, and with it every phone's connection waiting on this stream.
fn send(st: &Arc<Mutex<St>>, s: &mut St, chan: &Arc<Chan>, rt: &tokio::runtime::Handle) {
    let wait = send_due(s, chan);
    if s.pacing {
        return;
    }
    let Some(mut wait) = wait else { return };
    s.pacing = true;
    let (chan, st) = (chan.clone(), st.clone());
    rt.spawn(async move {
        loop {
            tokio::time::sleep(Duration::from_secs_f64(wait)).await;
            let mut s = st.lock().unwrap();
            if !s.running || chan.is_closed() {
                s.pacer.clear();
            }
            match send_due(&mut s, &chan) {
                Some(w) => wait = w,
                None => {
                    s.pacing = false;
                    return;
                }
            }
        }
    });
}

/// How long until the next may go; None: nothing waits.
fn send_due(s: &mut St, chan: &Chan) -> Option<f64> {
    let (now, rate) = (s.now(), s.rate.bitrate);
    for p in s.pacer.take(now, rate) {
        chan.send_datagram(Kind::Video, &p);
    }
    s.paced_until = now + s.pacer.left(rate);
    s.pacer.wait(rate)
}

/// One encoded frame from the backend's thread.
fn frame(st: &Arc<Mutex<St>>, chan: &Arc<Chan>, rt: &tokio::runtime::Handle, log: &Arc<dyn Fn(serde_json::Value) + Send + Sync>, f: EncodedFrame) {
    let mut s = st.lock().unwrap();
    if !s.running {
        return;
    }
    let now = s.now();
    if f.keyframe {
        s.key_owed = None;
    }
    s.restart.picture();
    // a resend's own frame says nothing new about the screen; anything else is the screen's own, and sharpening starts over
    // if it is the picture really changing, not a caret or a spinner (sharpen.rs `moved`)
    let sharpened = s.refresh_pending.take();
    if sharpened.is_none() {
        let (bitrate, fps) = (s.rate.bitrate, s.rate.fps);
        s.sharpen.moved(f.picture.len(), bitrate, fps);
        s.last_frame_at = now;
    }
    if s.broken && !f.keyframe {
        s.skipped += 1;
        return;
    }
    if chan.stream_busy() || holding_back(&mut s, chan) {
        s.busy_skips += 1;
        s.skipped += 1;
        s.broken = true; // what comes next can't be decoded without this one
        return;
    }
    s.broken = false;
    let id = FRAME_ID.fetch_add(1, SeqCst).wrapping_add(1);
    let crop = Crop::from_host(f.crop);
    let body = pack_payload(crop, if f.keyframe { &f.parameter_sets } else { &[] }, &f.picture);
    // in the relay's stream a frame goes whole: each message counts against the free plan
    let whole = s.relayed && !chan.has_datagrams();
    if whole != s.was_whole {
        // a change of path: what went the other way says nothing about this one
        s.was_whole = whole;
        s.pacer.clear();
        s.sent_total = s.received_total;
    }
    let size = if whole { body.len().max(1) } else { VideoPacket::PAYLOAD };
    let (ltr, refresh) = (s.repair.ltr, f.refresh && !f.keyframe);
    let mut pieces =
        VideoPacket::split_flagged(&body, id, f.keyframe, refresh && ltr, ltr && f.reference.is_some(), f.captured, size);
    // kept for sending again (before sealing: the same bytes go again), and parity right behind the frame's own pieces
    let encoded: Vec<Vec<u8>> = pieces.iter().map(VideoPacket::encode).collect();
    // (the stream loses nothing, and a phone that can't ask for the rest gains nothing from it)
    s.last_piece = if whole || !s.repair.nack { None } else { encoded.last().map(|p| (now, p.clone())) };
    let parity = s.repair.sent(id, f.reference, &pieces, &encoded, !whole, now);
    pieces.extend(parity);
    if whole {
        for p in &pieces {
            chan.send_datagram(Kind::Video, &p.encode());
        }
    } else {
        s.pacer.push(pieces.iter().map(VideoPacket::encode));
        send(st, &mut s, chan, rt);
    }
    if let Some(cap) = sharpened {
        let (bitrate, pace) = (s.rate.bitrate, if s.cheap_rate { s.rate.probe() } else { s.rate.bitrate });
        let wait = s.sharpen.sent(cap, body.len(), bitrate, pace, now);
        if pace > bitrate && wait > 0.0 {
            s.probe.sent(body.len(), wait);
        }
    }
    s.encoded += 1;
    s.bytes += body.len();
    s.report_bytes += body.len();
    if whole {
        s.sent_total += body.len();
    }
    if f.keyframe {
        s.last_key_at = now;
        s.key_through = s.sent_total;
        s.keyframes += 1;
    } else if refresh {
        s.refreshes += 1;
    }
    if now - s.stats_since >= 2.0 {
        stats(&mut s, now, log);
    }
}

/// The stats line: frames, bits, keyframes and the repairs since the last one.
fn stats(s: &mut St, now: f64, log: &Arc<dyn Fn(serde_json::Value) + Send + Sync>) {
    {
        let secs = (now - s.stats_since).max(0.001);
        let mut line = serde_json::json!({"event": "remote_screen_host", "fps": (s.encoded as f64 / secs) as u32,
            "kbps": (s.bytes as f64 * 8.0 / secs / 1000.0) as u64, "keyframes": s.keyframes, "skipped": s.skipped,
            "refreshes": s.refreshes});
        if let (Some(o), serde_json::Value::Object(r)) = (line.as_object_mut(), s.repair.take()) {
            o.extend(r);
        }
        log(line);
        s.refreshes = 0;
        s.encoded = 0;
        s.bytes = 0;
        s.keyframes = 0;
        s.skipped = 0;
        s.stats_since = now;
    }
}

/// A screen session's shared parts.
#[derive(Clone)]
struct Parts {
    st: Arc<Mutex<St>>,
    chan: Arc<Chan>,
    backend: Shared,
    input: std::sync::mpsc::Sender<Cmd>,
    told: Arc<Told>,
    stopped: Arc<AtomicBool>,
    log: Arc<dyn Fn(serde_json::Value) + Send + Sync>,
    view: Arc<View>,
}

impl Parts {
    /// Show display `id`: in place if the backend can and the shape is the same, else the stream again on it. Then screenView with
    /// the display, and a keyframe. `center`: the pointer to its middle (a display the phone pinned).
    fn switch(&self, id: String, center: bool) {
        if self.view.switching.swap(true, SeqCst) {
            return;
        }
        let p = self.clone();
        self.view.rt.spawn_blocking(move || {
            let r = p.switch_now(&id, center);
            p.view.switching.store(false, SeqCst);
            if let Err(why) = r {
                (p.log)(serde_json::json!({"event": "remote_screen", "state": "switch_failed", "why": why}));
                p.chan.send(&ToPhone::ScreenFailed(why));
                p.stopped.store(true, SeqCst);
                p.st.lock().unwrap().running = false;
            }
        });
    }

    /// The backend's stream stopped and started with this config. None: the session was stopped meanwhile.
    fn start_stream(&self, config: &ScreenConfig) -> Result<Option<crate::host::ScreenInfo>, String> {
        // the old stream's threads are waited for without the lock, as in `stop`
        let wait = self.backend.lock().unwrap().screen().and_then(|sc| sc.begin_stop());
        if let Some(wait) = wait {
            wait();
        }
        let mut b = self.backend.lock().unwrap();
        // stopped meanwhile: its stop has already been and gone, and a stream started now would run for nobody
        if self.stopped.load(SeqCst) {
            return Ok(None);
        }
        let Some(sc) = b.screen() else { return Err(NO_SCREEN.into()) };
        let info = sc.start(config, self.view.sink.clone())?;
        // another encoder: its references and what it can do are its own
        let (capped, cheap) = (sc.caps_quantiser(), sc.rate_change_is_cheap());
        let mut s = self.st.lock().unwrap();
        s.repair = HostRepair::negotiate(self.view.offered.as_deref(), sc.supports_recovery());
        s.capped = capped;
        s.cheap_rate = cheap;
        Ok(Some(info))
    }

    /// The backend's stream ended by itself or is stuck (`Restart`): the same display again, at the part in view. Nothing is said to the
    /// phone until it has failed a few times in a row; it keeps the last picture meanwhile.
    fn restart(&self, why: &'static str) {
        if self.view.switching.swap(true, SeqCst) {
            return;
        }
        let tries = {
            let mut s = self.st.lock().unwrap();
            let now = s.now();
            s.restart.tried(now);
            // what comes next is a keyframe, and only that
            s.broken = true;
            s.key_owed = Some(now);
            s.last_key_asked = now;
            s.refresh_pending = None;
            s.last_piece = None;
            s.pacer.clear();
            s.sharpen.again();
            s.sent_total = s.received_total;
            s.restart.tries
        };
        (self.log)(serde_json::json!({"event": "remote_screen", "state": "restart", "why": why, "try": tries}));
        let p = self.clone();
        self.view.rt.spawn_blocking(move || {
            let r = p.restart_now();
            p.view.switching.store(false, SeqCst);
            let Err(why) = r else { return };
            (p.log)(serde_json::json!({"event": "remote_screen", "state": "restart_failed", "why": why, "try": tries}));
            let mut s = p.st.lock().unwrap();
            if tries < RESTARTS {
                // nothing runs now: again as soon as the wait is over
                s.key_owed = Some(f64::NEG_INFINITY);
                return;
            }
            s.running = false;
            drop(s);
            p.stopped.store(true, SeqCst);
            p.chan.send(&ToPhone::ScreenFailed(why));
        });
    }

    fn restart_now(&self) -> Result<(), String> {
        let mut config = self.view.config.lock().unwrap().clone();
        {
            let s = self.st.lock().unwrap();
            config.bitrate = s.rate.bitrate as u32;
            config.fps = s.fps();
        }
        let Some(info) = self.start_stream(&config)? else { return Ok(()) };
        *self.view.codec.lock().unwrap() = info.codec.clone();
        let features = self.st.lock().unwrap().repair.names();
        self.chan.send(&ToPhone::ScreenView { width: info.width, height: info.height, codec: Some(info.codec), display: config.display, features });
        Ok(())
    }

    fn switch_now(&self, id: &str, center: bool) -> Result<(), String> {
        if self.stopped.load(SeqCst) {
            return Ok(());
        }
        let Some(d) = displays::find(&self.view.displays.lock().unwrap(), id).cloned() else { return Ok(()) };
        let mut config = self.view.config.lock().unwrap().clone();
        let (bitrate, fps) = {
            let s = self.st.lock().unwrap();
            (s.rate.bitrate as u32, s.fps())
        };
        let (w, h) = fit(self.view.asked.0, self.view.asked.1, d.width / d.height.max(1.0));
        let same_shape = (w, h) == (config.width, config.height);
        config.display = Some(d.id.clone());
        config.width = w;
        config.height = h;
        config.bitrate = bitrate;
        config.fps = fps;
        {
            // before the new stream's first frame can come: nothing more of the old display, and the new one from its keyframe
            let mut s = self.st.lock().unwrap();
            s.broken = true;
            s.sharpen.again();
            s.last_cursor = None;
            s.sent_total = s.received_total;
        }
        let info = {
            let mut b = self.backend.lock().unwrap();
            let Some(sc) = b.screen() else { return Err(NO_SCREEN.into()) };
            if same_shape && sc.set_display(Some(&d.id)) {
                sc.keyframe();
                crate::host::ScreenInfo { width: d.width, height: d.height, codec: self.view.codec.lock().unwrap().clone() }
            } else {
                drop(b);
                let Some(info) = self.start_stream(&config)? else { return Ok(()) };
                info
            }
        };
        let features = self.st.lock().unwrap().repair.names();
        *self.view.config.lock().unwrap() = config;
        *self.view.codec.lock().unwrap() = info.codec.clone();
        self.view.follow.lock().unwrap().shown = Some(d.id.clone());
        self.chan.send(&ToPhone::ScreenView { width: info.width, height: info.height, codec: Some(info.codec), display: Some(d.id.clone()), features });
        if center {
            let _ = self.input.send(Cmd::MoveTo(0.5, 0.5));
        }
        (self.log)(serde_json::json!({"event": "remote_screen", "state": "display", "display": d.id, "width": w, "height": h}));
        Ok(())
    }
}

/// What the ticker asks of the backend this tick.
#[derive(Default)]
struct Asks {
    keyframe: bool,
    /// the still picture again, under this quantiser ceiling
    sharpen: Option<u8>,
    /// the encoder's rate: the faster pace of resends that also ask what the network carries, or the bitrate back after them
    rate: Option<(u32, u32)>,
    shape: bool,
}

/// One tick: the keyframe or resend the stream needs, the pointer's place and shape. Some(id): the pointer has moved to that display.
fn tick(p: &Parts, hz: u64, last_shape: &mut Option<Vec<u8>>) -> Option<String> {
    let (st, chan, backend) = (&p.st, &p.chan, &p.backend);
    let mut asks = Asks::default();
    let (cursor_every, shape_now) = {
        let mut s = st.lock().unwrap();
        if !s.running {
            return None;
        }
        s.tick += 1;
        let now = s.now();
        if s.last_piece.as_ref().is_some_and(|(at, _)| now - at.max(s.paced_until) > TAIL) {
            if let Some((_, p)) = s.last_piece.take() {
                if chan.has_datagrams() {
                    chan.send_datagram(Kind::Video, &p);
                }
            }
        }
        let in_one = s.relayed && !chan.has_datagrams();
        let held = chan.stream_busy() || holding_back(&mut s, chan);
        // a frame was dropped (or a path died): a keyframe, once the way is clear
        if s.broken && !held && now - s.last_key_asked > 0.7 && now >= s.paced_until {
            s.last_key_asked = now;
            s.key_owed.get_or_insert(now);
            asks.keyframe = true;
        }
        // the picture has stopped: the same frame again, a step sharper each time (sharpen.rs)
        if !asks.keyframe && !s.sharpen.done && !held && !s.broken && s.encoded_any() && now - s.last_frame_at > 0.2 && now >= s.paced_until {
            let capped = s.capped;
            if let Some(cap) = s.sharpen.next(now, capped) {
                s.last_refresh_at = now;
                s.refresh_pending = Some(cap);
                asks.sharpen = Some(cap);
            }
        }
        // a resend that also asks what the network carries goes at that pace, and the encoder's rate control would hold it to the
        // bitrate otherwise; once the picture moves again (or sharpening is done) the encoder is at the bitrate again
        let want = if s.sharpen.under_way() && s.cheap_rate { s.rate.probe() } else { s.rate.bitrate };
        if want != s.encoder_rate {
            s.encoder_rate = want;
            asks.rate = Some((want as u32, s.fps()));
        }
        let every = if in_one { hz * 5 } else { (hz / 2).max(1) };
        (every, s.tick.is_multiple_of((hz / 4).max(1)))
    };
    asks.shape = shape_now;
    let mut stuck = None;
    let (pointer, seq, shape) = {
        let mut b = backend.lock().unwrap();
        if let Some(sc) = b.screen() {
            if !p.view.switching.load(SeqCst) && !p.stopped.load(SeqCst) {
                let ended = sc.ended();
                let s = st.lock().unwrap();
                if s.restart.due(s.now(), ended, s.key_owed) {
                    stuck = Some(if ended { "ended" } else { "no keyframe" });
                }
            }
            if let Some((bitrate, fps)) = asks.rate {
                sc.set_rate(bitrate, fps);
            }
            if asks.keyframe {
                sc.keyframe();
            } else if let Some(cap) = asks.sharpen {
                if cap < crate::sharpen::NO_CEILING {
                    sc.sharpen(cap);
                } else {
                    sc.refresh();
                }
            }
        }
        // the phone's number first, the place after: the place read is never older than the moves the number says it includes
        let seq = p.told.number(Instant::now());
        let i = b.input();
        // several displays: the pointer on the desktop, 0…1 of the one shown from that, and where it is going
        let all = p.view.displays.lock().unwrap();
        let shown_id = p.view.follow.lock().unwrap().shown.clone();
        let shown = shown_id.as_deref().and_then(|id| displays::find(&all, id));
        let desk = if all.is_empty() { None } else { pointer_desktop(i, shown) };
        let to = match desk {
            Some(d) if !p.view.switching.load(SeqCst) => p.view.follow.lock().unwrap().pointer(&all, d, st.lock().unwrap().now()),
            _ => None,
        };
        let n = match (desk, shown) {
            (Some(d), Some(s)) if i.pointer_desktop().is_some() => Some(displays::normalised(s, d)),
            _ => i.pointer(),
        };
        drop(all);
        (n.map(|n| (n, to)), seq, if asks.shape { i.cursor_shape() } else { None })
    };
    let to = pointer.as_ref().and_then(|(_, to)| to.clone());
    if let Some(why) = stuck {
        p.restart(why);
    }
    let mut s = st.lock().unwrap();
    if let Some((p, _)) = pointer {
        // a move that didn't move it (against the screen's edge) is still said to be made: the phone is waiting for its number
        if s.last_cursor != Some((p, seq)) || s.tick.is_multiple_of(cursor_every) {
            s.last_cursor = Some((p, seq));
            chan.send_datagram(Kind::Cursor, &cursor(p.0 as f32, p.1 as f32, seq));
        }
    }
    drop(s);
    if let Some(c) = shape {
        if last_shape.as_ref() != Some(&c.png) {
            *last_shape = Some(c.png.clone());
            chan.send(&ToPhone::CursorShape { png: c.png, hot_x: c.hot_x, hot_y: c.hot_y, width: c.width, height: c.height });
        }
    }
    to
}

impl St {
    fn encoded_any(&self) -> bool {
        self.last_frame_at > 0.0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_output_keeps_the_displays_shape() {
        assert_eq!(fit(2000, 2000, 16.0 / 9.0), (2000, 1124));
        assert_eq!(fit(1280, 400, 1.6), (640, 400));
        assert_eq!(fit(1281, 801, 1.6), (1280, 800));
        assert_eq!(fit(64, 64, f64::NAN).0 % 2, 0);
    }

    #[test]
    fn a_stuck_backend_is_started_again_less_and_less_often() {
        let mut r = Restart::default();
        assert!(!r.due(10.0, false, None), "nothing asked, nothing ended");
        assert!(!r.due(10.0, false, Some(8.0)), "a keyframe may take a moment");
        assert!(r.due(10.0, false, Some(4.0)) && r.due(10.0, true, None));
        let mut now = 10.0;
        let mut waits = vec![];
        for _ in 0..8 {
            r.tried(now);
            waits.push(r.not_before - now);
            assert!(!r.due(now + 0.1, true, None));
            now = r.not_before;
            assert!(r.due(now, true, None));
        }
        assert_eq!(waits[..4], [0.5, 1.0, 2.0, 4.0]);
        assert_eq!(waits[7], 30.0);
        r.picture();
        assert!(r.due(now, true, None), "a picture came: the next time is at once again");
    }

    #[test]
    fn requests_are_clamped() {
        let r = clamp(&ScreenRequest {
            target: "display".into(),
            crop: Crop { x: 2.0, y: 0.0, w: 0.5, h: 0.5 },
            width: 1 << 40,
            height: -5,
            bitrate: 0,
            fps: 1000,
            codecs: None,
            display: None,
            features: None,
            window: None,
        });
        assert_eq!((r.width, r.height, r.bitrate, r.fps), (8192, 64, 100_000, 120));
        assert_eq!(r.crop.x, 0.5);
    }

    /// A frame bigger than what may go at once is paced (pace.rs), its first part at once. That first part took the frame's lock again on the same thread: the backend's thread hung for good, and the
    /// server with it (seen on blurt-win2, a 1280×720 keyframe after the move).
    #[test]
    fn a_big_frame_on_the_direct_path_goes_out() {
        let rt = tokio::runtime::Builder::new_multi_thread().worker_threads(1).enable_all().build().unwrap();
        let udp = Arc::new(rt.block_on(tokio::net::UdpSocket::bind("127.0.0.1:0")).unwrap());
        let (chan, _out) = Chan::new(1, true, false, udp, rt.handle().clone());
        chan.use_flow("127.0.0.1:9".parse().unwrap());
        let st = Arc::new(Mutex::new(St::new(Rate::new(2_000_000, 30, true), true)));
        let log: Arc<dyn Fn(serde_json::Value) + Send + Sync> = Arc::new(|_| {});
        let (done, finished) = std::sync::mpsc::channel();
        let (st2, rt2) = (st.clone(), rt.handle().clone());
        std::thread::spawn(move || {
            let f = EncodedFrame {
                picture: vec![0x55; 40 * VideoPacket::PAYLOAD],
                keyframe: true,
                parameter_sets: vec![vec![0x67, 1], vec![0x68, 2]],
                crop: Crop::WHOLE.to_host(),
                captured: 0.0,
                refresh: false,
                reference: None,
            };
            frame(&st2, &chan, &rt2, &log, f);
            let _ = done.send(());
        });
        assert!(finished.recv_timeout(Duration::from_secs(5)).is_ok(), "the frame never went: its lock taken twice");
        let s = st.lock().unwrap();
        assert_eq!(s.encoded, 1);
        // it went the paced way: the rest after the first part
        assert!(s.paced_until > 0.0);
        drop(s);
        let gone = (0..200).any(|_| {
            std::thread::sleep(Duration::from_millis(10));
            let s = st.lock().unwrap();
            s.pacer.is_empty() && !s.pacing
        });
        assert!(gone, "all of it goes, and the task that sends it ends");
    }
}
