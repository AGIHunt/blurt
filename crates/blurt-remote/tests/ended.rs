//! A backend whose stream ends by itself, or stops answering, with the phone still connected (a GPU reset, a stuck encoder on Windows:
//! clicks went on working, the picture stayed, and only connecting again brought it back). Through the real server and the Rust test
//! phone: the stream is started again at the part in view and the phone gets a keyframe, without connecting again. And a frame lost on a
//! screen that then stays still is shown all the same.

use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::SeqCst};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use blurt_remote::host::{
    Backend, Button, Crop, CursorShape, DisplayInfo, EncodedFrame, FrameSink, Input, Screen, ScreenConfig, ScreenInfo, ScrollPhase, SystemMove,
};
use blurt_remote::phone::{pair, Event, Phone};
use blurt_remote::store::FileKeyStore;
use blurt_remote::wire::{ScreenRequest, ToMac, ToPhone};
use blurt_remote::{App, Host, HostConfig};

#[derive(Clone, Default)]
struct World {
    starts: Arc<AtomicU32>,
    /// the crop each start was given
    crops: Arc<Mutex<Vec<Crop>>>,
    ended: Arc<AtomicBool>,
    /// alive to look at, and gives nothing whatever is asked
    stuck: Arc<AtomicBool>,
    /// starts that fail from now on
    failing: Arc<AtomicBool>,
    sink: Arc<Mutex<Option<FrameSink>>>,
}

impl World {
    fn frame(&self, keyframe: bool) {
        if self.ended.load(SeqCst) || self.stuck.load(SeqCst) {
            return;
        }
        let sink = self.sink.lock().unwrap().clone();
        if let Some(s) = sink {
            s(EncodedFrame {
                picture: vec![7; 900],
                keyframe,
                parameter_sets: if keyframe { vec![vec![0x67, 1], vec![0x68, 2]] } else { vec![] },
                crop: Crop { x: 0.0, y: 0.0, w: 1.0, h: 1.0 },
                captured: 0.0,
                refresh: false,
                reference: None,
            });
        }
    }
}

struct In;

impl Input for In {
    fn can_control(&self) -> bool {
        true
    }
    fn key(&mut self, _: &str, _: u8, _: Option<bool>) {}
    fn set_held(&mut self, _: u8) {}
    fn text(&mut self, _: &str) {}
    fn button(&mut self, _: Button, _: bool, _: u32) {}
    fn move_by(&mut self, _: f64, _: f64) {}
    fn move_to(&mut self, _: f64, _: f64) {}
    fn scroll(&mut self, _: f64, _: f64, _: ScrollPhase) {}
    fn system(&mut self, _: SystemMove) {}
    fn release_all(&mut self) {}
    fn pointer(&self) -> Option<(f64, f64)> {
        None
    }
    fn cursor_shape(&mut self) -> Option<CursorShape> {
        None
    }
}

struct Scr(World);

impl Screen for Scr {
    fn start(&mut self, c: &ScreenConfig, sink: FrameSink) -> Result<ScreenInfo, String> {
        self.0.starts.fetch_add(1, SeqCst);
        self.0.crops.lock().unwrap().push(c.crop);
        if self.0.failing.load(SeqCst) {
            return Err("This PC has no video encoder for the phone's formats.".into());
        }
        *self.0.sink.lock().unwrap() = Some(sink);
        self.0.ended.store(false, SeqCst);
        self.0.stuck.store(false, SeqCst);
        let w = self.0.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(50));
            w.frame(true);
        });
        Ok(ScreenInfo { width: 1600.0, height: 1000.0, codec: "h264".into() })
    }
    fn set_crop(&mut self, _: Crop) {}
    fn set_rate(&mut self, _: u32, _: u32) {}
    fn keyframe(&mut self) {
        let w = self.0.clone();
        std::thread::spawn(move || w.frame(true));
    }
    fn refresh(&mut self) {}
    fn ended(&self) -> bool {
        self.0.ended.load(SeqCst)
    }
    fn stop(&mut self) {
        *self.0.sink.lock().unwrap() = None;
    }
}

struct Back(In, Scr);

impl Backend for Back {
    fn input(&mut self) -> &mut dyn Input {
        &mut self.0
    }
    fn screen(&mut self) -> Option<&mut dyn Screen> {
        Some(&mut self.1)
    }
    fn platform(&self) -> &'static str {
        "windows"
    }
    fn display_aspect(&self) -> f64 {
        1.6
    }
    fn now(&self) -> f64 {
        0.0
    }
    fn keep_awake(&mut self, _: bool, _: bool) {}
    fn displays(&self) -> Vec<DisplayInfo> {
        Vec::new()
    }
}

struct NoApp;
impl App for NoApp {}

fn ask() -> ToMac {
    ToMac::Screen(Some(ScreenRequest {
        target: "display".into(),
        crop: blurt_remote::wire::Crop::WHOLE,
        width: 1600,
        height: 1000,
        bitrate: 4_000_000,
        fps: 30,
        codecs: Some(vec!["h264".into()]),
        display: None,
        features: Some(vec!["nack".into()]),
        window: None,
    }))
}

async fn on(dir: &std::path::Path, w: &World) -> (Host, Phone) {
    let h = Host::start(
        HostConfig { dir: dir.into(), name: "Ended".into(), version: "1.4.1".into(), test_answer: Some(true), port: 0, go_between: Some(String::new()), public_relay: None },
        Box::new(Back(In, Scr(w.clone()))),
        Box::new(FileKeyStore::new(dir.join("keys.json"))),
        Box::new(NoApp),
    );
    h.show_pairing(true);
    let (link, port) = loop {
        let s = h.status();
        if let Some(p) = s.pairing {
            break (p.url, s.port);
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    };
    let at: SocketAddr = format!("127.0.0.1:{port}").parse().unwrap();
    let (mut phone, _, _, info) = pair(&link, at).await.expect("paired");
    phone.open_udp(info.udp_port, info.udp_session).await.unwrap();
    phone.wait(Duration::from_secs(3), |m| matches!(m, ToPhone::UdpOk).then_some(())).await.expect("udpOK");
    phone.send(&ask()).await;
    assert!(view(&mut phone, Duration::from_secs(3)).await, "the first picture");
    tokio::time::sleep(Duration::from_millis(300)).await;
    (h, phone)
}

async fn view(phone: &mut Phone, t: Duration) -> bool {
    phone.wait(t, |m| matches!(m, ToPhone::ScreenView { .. }).then_some(())).await.is_some()
}

fn dir() -> std::path::PathBuf {
    std::env::temp_dir().join(format!("blurt-remote-ended-{}", blurt_remote::crypto::new_id()))
}

#[tokio::test(flavor = "multi_thread")]
async fn a_stream_that_ended_is_started_again_where_it_was() {
    let (d, w) = (dir(), World::default());
    let (h, mut phone) = on(&d, &w).await;
    let zoomed = blurt_remote::wire::Crop { x: 0.25, y: 0.25, w: 0.5, h: 0.5 };
    phone.send(&ToMac::ScreenCrop(zoomed)).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    w.ended.store(true, SeqCst);
    assert!(view(&mut phone, Duration::from_secs(3)).await, "the picture never came back");
    assert_eq!(w.starts.load(SeqCst), 2);
    let c = w.crops.lock().unwrap()[1];
    assert_eq!((c.x, c.w), (0.25, 0.5), "at the part in view");
    tokio::time::sleep(Duration::from_secs(1)).await;
    assert_eq!(w.starts.load(SeqCst), 2, "and left alone once it runs");
    h.stop();
    let _ = std::fs::remove_dir_all(d);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_keyframe_that_never_comes_starts_it_again() {
    let (d, w) = (dir(), World::default());
    let (h, mut phone) = on(&d, &w).await;
    w.stuck.store(true, SeqCst);
    // a phone with a frame missing asks four times a second until a keyframe lands
    let (t0, mut back) = (std::time::Instant::now(), None);
    while back.is_none() && t0.elapsed() < Duration::from_secs(9) {
        phone.send(&ToMac::RequestKeyframe).await;
        if view(&mut phone, Duration::from_millis(250)).await {
            back = Some(t0.elapsed());
        }
    }
    let back = back.expect("the picture never came back");
    assert!(back > Duration::from_secs(4), "a slow keyframe isn't a stuck backend: {back:?}");
    h.stop();
    let _ = std::fs::remove_dir_all(d);
}

#[tokio::test(flavor = "multi_thread")]
async fn one_that_wont_start_again_is_said() {
    let (d, w) = (dir(), World::default());
    let (h, mut phone) = on(&d, &w).await;
    w.failing.store(true, SeqCst);
    w.ended.store(true, SeqCst);
    let why = phone.wait(Duration::from_secs(15), |m| if let ToPhone::ScreenFailed(t) = m { Some(t.clone()) } else { None }).await;
    assert_eq!(why.as_deref(), Some("This PC has no video encoder for the phone's formats."));
    assert_eq!(w.starts.load(SeqCst), 1 + 5);
    h.stop();
    let _ = std::fs::remove_dir_all(d);
}

/// The video datagrams that come within `t`.
async fn pieces(phone: &mut Phone, t: Duration) -> Vec<Vec<u8>> {
    let end = tokio::time::Instant::now() + t;
    let mut got = vec![];
    while let Some(e) = phone.next(end.saturating_duration_since(tokio::time::Instant::now())).await {
        if let Event::Video(p) = e {
            got.push(p);
        }
    }
    got
}

/// On a still screen nothing follows the last frame: if its one datagram is lost, the phone never learns there was a frame. So it goes
/// twice, and only twice.
#[tokio::test(flavor = "multi_thread")]
async fn the_last_frame_before_a_still_screen_goes_twice() {
    let (d, w) = (dir(), World::default());
    let (h, mut phone) = on(&d, &w).await;
    let _ = pieces(&mut phone, Duration::from_millis(500)).await;
    w.frame(false);
    let got = pieces(&mut phone, Duration::from_secs(1)).await;
    assert_eq!(got.len(), 2);
    assert_eq!(got[0], got[1]);
    // frames that follow each other need no second copy, but the last
    for _ in 0..5 {
        w.frame(false);
        tokio::time::sleep(Duration::from_millis(30)).await;
    }
    let got = pieces(&mut phone, Duration::from_secs(1)).await;
    assert_eq!(got.len(), 6);
    h.stop();
    let _ = std::fs::remove_dir_all(d);
}
