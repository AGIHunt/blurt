//! The picture's repairs on a made-up network, with made-up time (docs/design/remote-realtime.md §11): the host's half (`HostRepair`,
//! `Rate`), the phone's (`Receiver`) and nothing between them but `Weather` and a delay. No clock, no threads: a seed always gives the
//! same run, hundreds of them take a second, and what goes wrong one time in eight on a real clock (tests/realtime.rs) shows every time.

use blurt_remote::pace::Pacer;
use blurt_remote::packets::VideoPacket;
use blurt_remote::phone::Weather;
use blurt_remote::rate::Rate;
use blurt_remote::repair::{Answer, Feedback, HostRepair, Output, Receiver, ALL};

const CAP: i64 = 12_000_000;

#[derive(Clone, Copy)]
struct Path {
    /// pieces lost, and how many in a row
    loss: f64,
    burst: f64,
    /// there and back, seconds
    rtt: f64,
    /// what the phone says is lost as often as the picture is
    both_ways: bool,
    ltr: bool,
    /// the phone wakes this often, ms: 4 as it asks, about 16 where the system's timer is that coarse
    wakes: f64,
    /// the narrowest place on the way: bits a second, and the bytes that may wait there; more than that is lost
    link: f64,
    queue: usize,
}

#[derive(Debug, Default)]
struct Run {
    /// frames shown each second
    each: Vec<usize>,
    longest_gap: f64,
    dropped: usize,
    given_up: usize,
    ignored: usize,
    overflowed: usize,
    rate: i64,
}

impl Run {
    fn fps(&self) -> f64 {
        self.each.iter().sum::<usize>() as f64 / self.each.len() as f64
    }
    fn worst_second(&self) -> usize {
        *self.each.iter().min().unwrap()
    }
}

/// A 60 Hz scroll at the rate the host has come to, for `seconds` after one to settle.
fn run(p: Path, seed: u64, seconds: usize) -> Run {
    let offered: Vec<String> = ALL.iter().map(|s| s.to_string()).collect();
    let mut host = HostRepair::negotiate(Some(&offered), p.ltr);
    let mut rate = Rate::new(CAP, 60, false);
    let mut phone = Receiver::new(true, p.ltr, 0.0);
    phone.rtt = p.rtt;
    let mut pacer = Pacer::default();
    let mut down = Weather::new(p.loss, p.burst, 0.0, 1.0, seed * 2 + 1);
    let mut up = Weather::new(if p.both_ways { p.loss } else { 0.0 }, 1.0, 0.0, 1.0, seed * 7 + 3);
    let (mut waiting, mut room, mut overflowed) = (std::collections::VecDeque::<VideoPacket>::new(), 0.0f64, 0usize);
    let mut queued = 0usize;
    let (mut to_phone, mut to_host) = (std::collections::VecDeque::new(), std::collections::VecDeque::new());
    let (mut want_key, mut want_recovery, mut key_at) = (true, false, -1.0f64);
    let mut acked: Vec<u64> = vec![];
    let (mut id, mut sent_bytes, mut got_bytes, mut shown_since, mut dropped_before) = (0u32, 0usize, 0usize, 0i64, 0usize);
    let mut out = Run { each: vec![0; seconds], ..Default::default() };
    let (mut last_shown, mut ignored_before, mut was_broken) = (1.0f64, 0, true);
    let mut dropped_at_start = 0;
    for ms in 0..(1 + seconds) * 1000 {
        let now = ms as f64 / 1000.0;
        if ms == 1000 {
            (ignored_before, dropped_at_start) = (host.ignored, phone.dropped);
        }
        // the host: a frame sixty times a second
        if ms * 60 / 1000 != (ms + 1) * 60 / 1000 {
            id += 1;
            let per = (rate.bitrate / 8 / rate.fps.clamp(1, 60)).max(1000) as usize;
            let (key, refresh) = (want_key || (want_recovery && acked.is_empty()), want_recovery && !want_key && !acked.is_empty());
            (want_key, want_recovery) = (false, false);
            if key {
                acked.clear();
                key_at = now;
            }
            let len = if key { per * 6 } else if refresh { per * 3 / 10 } else { per - 2000.min(per / 4) + (id as usize * 997) % 4000 };
            let reference = (id % 4 == 0).then_some(id as u64);
            let mut pieces = VideoPacket::split_flagged(&vec![id as u8; len], id, key, refresh && p.ltr, p.ltr && reference.is_some(), now, VideoPacket::PAYLOAD);
            let encoded: Vec<Vec<u8>> = pieces.iter().map(VideoPacket::encode).collect();
            pieces.extend(host.sent(id, reference, &pieces.clone(), &encoded, true, now));
            sent_bytes += len;
            pacer.push(pieces.iter().map(VideoPacket::encode));
        }
        while to_host.front().is_some_and(|(at, _): &(f64, Feedback)| at + p.rtt / 2.0 <= now) {
            let (_, f) = to_host.pop_front().unwrap();
            match host.feedback(&f.encode(), rate.bitrate, now) {
                Some(Answer::Resend(v)) => pacer.push_again(v),
                Some(Answer::Acknowledged(r)) => acked.extend(r),
                Some(Answer::Recover) => want_recovery = true,
                Some(Answer::Keyframe) if now - key_at > 0.7 => want_key = true,
                _ => {}
            }
        }
        for d in pacer.take(now, rate.bitrate) {
            let x = VideoPacket::decode(&d).unwrap();
            if queued + x.payload.len() > p.queue {
                overflowed += 1;
            } else {
                queued += x.payload.len();
                waiting.push_back(x);
            }
        }
        // the link lets through what it can this millisecond
        room = (room + p.link / 8000.0).min(p.link / 8000.0 + 1500.0);
        while waiting.front().is_some_and(|x| x.payload.len() as f64 <= room) {
            let x = waiting.pop_front().unwrap();
            queued -= x.payload.len();
            room -= x.payload.len() as f64;
            to_phone.push_back((now, x));
        }
        // the phone
        let mut said = vec![];
        let awake = (ms as f64 / p.wakes).floor() != ((ms + 1) as f64 / p.wakes).floor();
        while awake && to_phone.front().is_some_and(|(at, _): &(f64, VideoPacket)| at + p.rtt / 2.0 <= now) {
            let (_, piece) = to_phone.pop_front().unwrap();
            if down.passes(now).is_some() {
                got_bytes += piece.payload.len();
                said.extend(phone.add(piece, now));
            }
        }
        if awake {
            said.extend(phone.tick(now));
        }
        if phone.broken && !was_broken && ms >= 1000 {
            out.given_up += 1;
        }
        let mut i = 0;
        while i < said.len() {
            match said[i].clone() {
                Output::Frame(f) => {
                    shown_since += 1;
                    if ms >= 1000 {
                        out.each[ms / 1000 - 1] += 1;
                        out.longest_gap = out.longest_gap.max(now - last_shown);
                        last_shown = now;
                    }
                    said.extend(phone.decoded(&f, now));
                }
                Output::Feedback(f) => {
                    if up.passes(now).is_some() {
                        to_host.push_back((now, f));
                    }
                }
                // over the control connection: never lost
                Output::Keyframe => {
                    if now - key_at > 0.7 {
                        want_key = true;
                    }
                }
            }
            i += 1;
        }
        was_broken = phone.broken;
        if ms % 1000 == 999 {
            let lost = (phone.dropped - dropped_before) as i64;
            rate.update(shown_since, lost, 0, false, Some(p.rtt), sent_bytes as i64 * 8, got_bytes as i64 * 8);
            host.adapt(Some(p.rtt));
            (dropped_before, shown_since, sent_bytes, got_bytes) = (phone.dropped, 0, 0, 0);
        }
    }
    out.longest_gap = out.longest_gap.max((1 + seconds) as f64 - last_shown);
    out.dropped = phone.dropped - dropped_at_start;
    out.ignored = host.ignored - ignored_before;
    out.rate = rate.bitrate;
    out.overflowed = overflowed;
    out
}

/// One network, many seeds: the mean frames a second and the share of seconds under 30.
fn many(name: &str, p: Path) -> (f64, f64) {
    let seeds = std::env::var("BLURT_SIM_SEEDS").ok().and_then(|s| s.parse().ok()).unwrap_or(12);
    let runs: Vec<Run> = (0..seeds).map(|s| run(p, s, 10)).collect();
    let mean = |f: &dyn Fn(&Run) -> f64| runs.iter().map(f).sum::<f64>() / runs.len() as f64;
    let slow = runs.iter().flat_map(|r| &r.each).filter(|n| **n < 30).count() as f64 / (runs.len() * 10) as f64;
    let mut gaps: Vec<f64> = runs.iter().map(|r| r.longest_gap * 1000.0).collect();
    gaps.sort_by(f64::total_cmp);
    println!("{name:<40} {:5.1} fps, seconds under 30 fps {:4.1} %, worst second {}, longest gap p50/max {:.0}/{:.0} ms, given up {:.2}/s, dropped {:.1}/s, \
              resends ignored {:.0}/s, overflowed {:.0}/s, rate after {:.1} Mbps",
        mean(&Run::fps), slow * 100.0, runs.iter().map(Run::worst_second).min().unwrap(), gaps[gaps.len() / 2], gaps[gaps.len() - 1],
        mean(&|r| r.given_up as f64) / 10.0, mean(&|r| r.dropped as f64) / 10.0, mean(&|r| r.ignored as f64) / 10.0,
        mean(&|r| r.overflowed as f64) / 10.0, mean(&|r| r.rate as f64) / 1e6);
    (mean(&Run::fps), slow)
}

/// 3 % lost in bursts of three, at home, away and far away, on a way with room for everything and on one that keeps 64 KB (a home
/// router, a hotspot, Windows' socket) and drops the rest. Before pace.rs the narrow one stood still: 0.1 to 5 frames a second at a
/// round trip of 4 ms. `BLURT_SIM_SEEDS=100 cargo test --release --test repair_sim -- --nocapture` prints the doc's table.
#[test]
fn lost_pieces_never_stop_the_picture() {
    let networks = [("no limit", 1e9, usize::MAX), ("64 KB", 400e6, 64_000), ("20 Mbps, 64 KB", 20e6, 64_000)];
    let all: Vec<(bool, f64, &str, f64, usize, f64)> = [true, false]
        .iter()
        .flat_map(|ltr| [4.0, 60.0, 100.0].into_iter().map(move |ms| (*ltr, ms)))
        .flat_map(|(ltr, ms)| networks.into_iter().map(move |(what, link, queue)| (ltr, ms, what, link, queue, 4.0)))
        // a phone whose timer wakes it every 16 ms
        .chain([(true, 60.0, "20 Mbps, 64 KB, slow timer", 20e6, 64_000, 15.6)])
        .collect();
    std::thread::scope(|s| {
        for (ltr, ms, what, link, queue, wakes) in all {
            s.spawn(move || {
                let name = format!("{} {ms} ms, {what}", if ltr { "ltr" } else { "key" });
                let (fps, slow) = many(&name, Path { loss: 0.03, burst: 3.0, rtt: ms / 1000.0, both_ways: true, ltr, wakes, link, queue });
                assert!(fps > 57.0 && slow <= 0.02, "{name}: {fps:.1} fps, {:.1} % of the seconds under 30", slow * 100.0);
            });
        }
    });
}
