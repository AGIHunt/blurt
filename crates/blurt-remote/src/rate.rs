//! How much to send, from what the network lets through (RemoteRate in RemoteVideo.swift; docs/design/remote.md §What it costs).
//! The phone's request is the ceiling. Away from home it starts at half and climbs. Down fast when frames pile up on the way or
//! are lost in numbers, to a little under what's really getting through; one lost frame on Wi-Fi says nothing. Back up slowly,
//! and only while the picture uses what it has: so a rate that fell stayed where it fell for as long as the screen was read. A
//! still picture's resends (sharpen.rs) are the one thing sent then, so they find out: while there is room above the rate they go
//! half as fast again (`probe`, the encoder's rate with them), and if all of that arrives with no sign of trouble the rate goes to
//! nine tenths of the rate they really went at (`Probe`). If it doesn't, nothing is cut for a question, and none is asked again
//! for a while. Home Wi-Fi's round trip swings on its own, and what a stall holds back arrives a report later: so a queue is two long
//! round trips in a row with less arriving than went over three reports, or four in a row with the rate in use. A rate that fell climbs fast up to what arrived in the last minute, slowly past
//! it (remote-realtime.md §12). Each frame gets at least 30 kbit: with little to spend there are fewer frames.

#[derive(Clone, Debug)]
pub struct Rate {
    pub cap: i64,
    pub fps_cap: i64,
    pub bitrate: i64,
    pub fps: i64,
    calm: i64,
    best_rtt: f64,
    /// reports in a row with a round trip well over the best
    long_rtts: u32,
    wait: i64,
    trouble_at: i64,
    since_trouble: i64,
    recent: Vec<(i64, i64)>,
    /// the last three reports: bits a second sent and delivered
    ways: Vec<(i64, i64)>,
    /// what arrived in each calm report of the last minute, bits a second: the network carried that much
    arrived: Vec<i64>,
    /// reports since resends that went faster than the rate met trouble: none go faster again until `PATIENCE`
    since_probe: i64,
}

/// How fast a still picture's resends really went while they went faster than the rate (`Rate::probe`): their bytes over the time
/// each was given to get through. Short of the pace when resends were small or the encoder dropped some, never more than it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Probe {
    bytes: usize,
    time: f64,
}

impl Probe {
    /// A resend of this size went, and the next waits this long for it.
    pub fn sent(&mut self, bytes: usize, wait: f64) {
        self.bytes += bytes;
        self.time += wait;
    }

    /// Bits a second, once there is enough to say (0.3 s of it); None before. Taking it starts over.
    pub fn take(&mut self) -> Option<i64> {
        let p = std::mem::take(self);
        (p.time >= 0.3).then_some((p.bytes as f64 * 8.0 / p.time) as i64)
    }
}

const WINDOW: usize = 5;
const PATIENCE: i64 = 30;
/// reports for which what arrived says what the network carries
const MEMORY: usize = 60;
const BITS_PER_FRAME: i64 = 30_000;

impl Rate {
    pub fn new(bitrate: i64, fps: i64, away: bool) -> Rate {
        let b = if away { bitrate / 2 } else { bitrate };
        Rate {
            cap: bitrate,
            fps_cap: fps,
            bitrate: b,
            fps: Self::frames(b, fps),
            calm: 0,
            best_rtt: f64::INFINITY,
            long_rtts: 0,
            wait: 0,
            trouble_at: i64::MAX,
            since_trouble: 0,
            recent: vec![],
            ways: vec![],
            arrived: vec![],
            since_probe: PATIENCE + 1,
        }
    }

    pub fn floor(&self) -> i64 {
        self.cap.min(200_000)
    }

    fn frames(bitrate: i64, cap: i64) -> i64 {
        cap.min((bitrate / BITS_PER_FRAME).max(10))
    }

    /// As far up as it may go: the phone's ceiling, or a little under where trouble last began.
    fn ceiling(&self) -> i64 {
        self.cap.min(if self.trouble_at == i64::MAX { self.cap } else { self.trouble_at * 9 / 10 })
    }

    /// The rate a still picture's resends go at: the bitrate, or half as much again while there is room above it nothing has tried.
    pub fn probe(&self) -> i64 {
        if self.bitrate < self.ceiling() && self.since_probe > PATIENCE {
            self.ceiling().min(self.bitrate * 3 / 2)
        } else {
            self.bitrate
        }
    }

    /// One report's worth, with no resends having gone faster than the rate.
    #[allow(clippy::too_many_arguments)]
    pub fn update(&mut self, frames: i64, lost: i64, busy: i64, backed_up: bool, rtt: Option<f64>, sent: i64, delivered: i64) -> bool {
        self.update_probed(frames, lost, busy, backed_up, rtt, sent, delivered, None)
    }

    /// One report's worth. `busy`: frames skipped because the way out was full. `backed_up`: more on its way than should be.
    /// `sent`, `delivered`: bits a second out of here and into the phone. `probed`: since the last report a still picture's resends
    /// went faster than the rate, at this many bits a second while they went (`Probe`). True if anything changed.
    #[allow(clippy::too_many_arguments)]
    pub fn update_probed(
        &mut self, frames: i64, lost: i64, busy: i64, backed_up: bool, rtt: Option<f64>, sent: i64, delivered: i64, probed: Option<i64>,
    ) -> bool {
        let before = (self.bitrate, self.fps);
        if let Some(r) = rtt.filter(|r| *r > 0.0) {
            self.best_rtt = self.best_rtt.min(r);
        }
        self.recent.push((frames, lost));
        if self.recent.len() > WINDOW {
            self.recent.remove(0);
        }
        let seen: i64 = self.recent.iter().map(|r| r.0).sum();
        let missing: i64 = self.recent.iter().map(|r| r.1).sum();
        // a round trip well over the best counts only once it lasts (a hotspot or a relay swings by a few hundred ms on its own;
        // taking each swing for a queue brought the picture to the floor with nothing lost), at the second when less arrived than went
        // over three reports (what a stall held back in one comes in the next). With everything arriving, a queue that stands still
        // takes four, and only with half the rate in use: less than that doesn't fill a network that carried the rate. With an eighth
        // of it or less going there is nothing to judge by, and nothing a cut would relieve: a phone whose radio sleeps between two
        // frames answers late, and Wi-Fi that stands still for a third of a second loses whatever few frames were on their way
        let longer = rtt.is_some_and(|r| r > self.best_rtt * 3.0 + 0.1);
        self.long_rtts = if longer { self.long_rtts + 1 } else { 0 };
        self.ways.push((sent, delivered));
        if self.ways.len() > 3 {
            self.ways.remove(0);
        }
        let went: i64 = self.ways.iter().map(|w| w.0).sum();
        let came: i64 = self.ways.iter().map(|w| w.1).sum();
        let enough = went / self.ways.len() as i64 >= self.floor().max(self.bitrate / 8);
        let short = delivered * 10 < sent * 9 && came * 10 < went * 9 && enough;
        let lasting = self.long_rtts >= 2 && (short || (self.long_rtts >= 4 && sent >= self.bitrate / 2));
        // a question nothing is cut for: any doubt is a no
        let doubtful = probed.is_some() && longer && (self.long_rtts >= 2 || delivered * 10 < sent * 9);
        let queued = lasting || doubtful;
        let lossy = missing >= 2 && missing * 20 >= seen + missing;
        self.since_trouble += 1;
        if self.since_trouble > PATIENCE {
            self.trouble_at = i64::MAX;
        }
        if self.wait > 0 {
            self.wait -= 1;
        }
        if self.since_probe <= PATIENCE {
            self.since_probe += 1;
        }
        if busy >= 3 || backed_up || lossy || queued {
            self.calm = 0;
            if lossy {
                self.recent.clear(); // each loss is answered once
            }
            if probed.is_some() {
                // more than the rate was sent to see if it would arrive, and this is the answer: the rate stays, and nothing asks
                // again soon
                self.since_probe = 0;
            } else if self.wait == 0 && (enough || busy >= 3 || backed_up) && (delivered == 0 || self.bitrate * 100 > delivered * 85) {
                // (already under what's arriving: what's queued is draining)
                self.trouble_at = self.bitrate;
                self.since_trouble = 0;
                let mut next = self.bitrate * 7 / 10;
                if delivered > 0 {
                    next = next.min((delivered * 85 / 100).max(self.bitrate / 2));
                }
                self.bitrate = self.floor().max(next);
                self.wait = 2;
            }
        } else if !longer {
            // (a swing, or a queue not yet known for one: no cut, and no climb)
            self.calm += 1;
            let ceiling = self.ceiling();
            self.arrived.push(sent.min(delivered));
            if self.arrived.len() > MEMORY {
                self.arrived.remove(0);
            }
            let carried = ceiling.min(self.arrived.iter().copied().max().unwrap_or(0));
            if let Some(p) = probed.filter(|p| p * 9 / 10 > self.bitrate && self.bitrate < ceiling && delivered * 10 >= sent * 9) {
                // faster than the rate, all of it arrived, nothing queued: the network carries that much
                self.calm = 0;
                self.bitrate = ceiling.min(p * 9 / 10);
            } else if self.bitrate < carried && sent * 10 >= self.bitrate * 6 {
                // this much got through a moment ago
                self.calm = 0;
                self.bitrate = carried.min(self.bitrate * 2);
            } else if self.calm >= 3 && self.bitrate < ceiling && sent * 10 >= self.bitrate * 6 {
                self.calm = 0;
                self.bitrate = ceiling.min(self.bitrate * 5 / 4);
            }
        }
        self.fps = Self::frames(self.bitrate, self.fps_cap);
        before != (self.bitrate, self.fps)
    }
}

/// Ported from RemoteRateTests.swift.
#[cfg(test)]
mod tests {
    use super::{Probe, Rate};

    #[test]
    fn at_home_it_starts_at_the_top() {
        let r = Rate::new(12_000_000, 60, false);
        assert_eq!(r.bitrate, 12_000_000);
        assert_eq!(r.fps, 60);
    }

    #[test]
    fn away_it_starts_at_half_and_climbs_when_the_picture_uses_it() {
        let mut r = Rate::new(4_000_000, 30, true);
        assert_eq!(r.bitrate, 2_000_000);
        for _ in 0..30 {
            let b = r.bitrate;
            r.update(30, 0, 0, false, Some(0.05), b, 0);
        }
        assert_eq!(r.bitrate, 4_000_000);
    }

    #[test]
    fn a_still_screen_proves_nothing() {
        let mut r = Rate::new(4_000_000, 30, true);
        for _ in 0..30 {
            assert!(!r.update(0, 0, 0, false, Some(0.05), 0, 0));
        }
        assert_eq!(r.bitrate, 2_000_000);
    }

    #[test]
    fn a_thin_pipe_brings_it_down_to_what_gets_through() {
        let mut r = Rate::new(4_000_000, 30, false);
        for _ in 0..12 {
            let b = r.bitrate;
            r.update(8, 0, 5, true, Some(0.05), b, 480_000);
        }
        assert!(r.bitrate <= 480_000);
        assert!(r.bitrate >= r.floor());
        assert!(r.fps < 20, "fewer frames, each of them sharper");
    }

    #[test]
    fn one_late_frame_is_no_reason_to_give_up() {
        let mut r = Rate::new(4_000_000, 30, false);
        assert!(!r.update(30, 1, 1, false, Some(0.05), 3_000_000, 0));
    }

    #[test]
    fn real_loss_and_a_growing_round_trip_both_count() {
        let mut a = Rate::new(4_000_000, 30, false);
        assert!(a.update(20, 3, 0, false, Some(0.05), 3_000_000, 0));
        let mut b = Rate::new(4_000_000, 30, false);
        b.update(30, 0, 0, false, Some(0.05), 3_000_000, 0);
        assert!(!b.update(30, 0, 0, false, Some(0.6), 3_000_000, 0), "one long round trip is a swing");
        assert!(b.update(30, 0, 0, false, Some(0.6), 3_000_000, 0), "two in a row are a queue");
        // less arriving than went: a stall looks the same for one report, not for two
        let mut c = Rate::new(4_000_000, 30, false);
        c.update(30, 0, 0, false, Some(0.05), 3_000_000, 0);
        assert!(!c.update(30, 0, 0, false, Some(0.6), 3_000_000, 2_000_000));
        assert!(c.update(30, 0, 0, false, Some(0.6), 3_000_000, 2_000_000));
    }

    #[test]
    fn a_swing_on_a_screen_being_read_is_no_queue() {
        // the founder's iPad on home Wi-Fi, 2026-12-28: a few hundred kbps in use, nothing lost, 12 Mbps brought to 200 kbps
        let mut r = Rate::new(12_000_000, 120, false);
        for i in 0..240 {
            let swing = i % 4 >= 2;
            r.update(5, 0, 0, false, Some(if swing { 0.22 } else { 0.008 }), 250_000, if i % 4 == 2 { 180_000 } else { 260_000 });
        }
        assert_eq!((r.bitrate, r.fps), (12_000_000, 120));
    }

    #[test]
    fn a_radio_asleep_between_two_frames_is_no_queue() {
        // the first try of that fix, on the iPad itself: cut at 90, 18 and 0 kbps sent, the answers late and nothing in yet
        let mut r = Rate::new(12_000_000, 120, false);
        for i in 0..200 {
            r.update(1, 0, 0, false, Some(if i % 9 == 0 { 0.008 } else { 0.3 }), [90_000, 17_600, 0][i % 3], [0, 60_000, 0][i % 3]);
        }
        assert_eq!((r.bitrate, r.fps), (12_000_000, 120));
    }

    #[test]
    fn frames_lost_to_a_stall_while_little_goes_cut_nothing() {
        // the iPad again, half an hour in: 60 frames lost at 223 kbps sent, 2.3 Mbps halved, and halved again
        let mut r = Rate::new(12_000_000, 120, false);
        for i in 0..200 {
            let stall = i % 10 == 9;
            r.update(if stall { 70 } else { 10 }, if stall { 60 } else { 0 }, 0, false, Some(0.055), 223_000, 448_000);
        }
        assert_eq!(r.bitrate, 12_000_000);
        // the same with the rate in use is loss as ever
        assert!(r.update(70, 60, 0, false, Some(0.055), 9_000_000, 5_000_000));
    }

    #[test]
    fn what_a_stall_held_back_is_no_shortfall() {
        let mut r = Rate::new(12_000_000, 120, false);
        for i in 0..120 {
            let (rtt, got) = match i % 4 {
                2 => (0.2, 8_200_000),
                3 => (0.008, 11_800_000),
                _ => (0.008, 10_000_000),
            };
            r.update(60, 0, 0, false, Some(rtt), 10_000_000, got);
        }
        assert_eq!(r.bitrate, 12_000_000);
    }

    #[test]
    fn a_network_that_cant_carry_even_a_little_still_brings_it_down() {
        let mut r = Rate::new(12_000_000, 120, false);
        r.update(5, 0, 0, false, Some(0.008), 2_000_000, 2_000_000);
        for _ in 0..30 {
            let went = r.bitrate.min(2_000_000);
            r.update(5, 0, 0, false, Some(0.6), went, went.min(300_000));
        }
        assert!(r.bitrate <= 400_000, "{}", r.bitrate);
    }

    #[test]
    fn it_climbs_fast_to_what_got_through_a_moment_ago() {
        let mut r = Rate::new(12_000_000, 120, false);
        for _ in 0..5 {
            r.update(60, 0, 0, false, Some(0.008), 10_000_000, 10_000_000);
        }
        for _ in 0..8 {
            let b = r.bitrate;
            r.update(30, 5, 0, false, Some(0.008), b, b);
        }
        let fell = r.bitrate;
        assert!(fell < 8_000_000, "{fell}");
        let top = r.ceiling();
        for _ in 0..4 {
            let b = r.bitrate;
            r.update(60, 0, 0, false, Some(0.008), b, b);
        }
        assert_eq!(r.bitrate, top.min(10_000_000), "a few seconds, not a minute; still no further than under where trouble began");
    }

    #[test]
    fn it_doesnt_climb_straight_back_into_trouble() {
        let mut r = Rate::new(4_000_000, 30, false);
        r.update(8, 0, 5, true, Some(0.05), 1_000_000, 1_000_000);
        assert_eq!(r.bitrate, 2_000_000);
        for _ in 0..20 {
            let b = r.bitrate;
            r.update(30, 0, 0, false, Some(0.05), b, 0);
        }
        assert!(r.bitrate <= 3_600_000);
        for _ in 0..40 {
            let b = r.bitrate;
            r.update(30, 0, 0, false, Some(0.05), b, 0);
        }
        assert_eq!(r.bitrate, 4_000_000, "and tries again in a while");
    }

    #[test]
    fn never_below_the_floor() {
        let mut r = Rate::new(1_000_000, 15, false);
        for _ in 0..40 {
            r.update(1, 1, 9, false, None, 0, 1000);
        }
        assert_eq!(r.bitrate, 200_000);
        assert_eq!(r.fps, 10);
    }

    #[test]
    fn a_still_pictures_resends_find_the_room_above_a_rate_that_fell() {
        let mut r = Rate::new(8_000_000, 30, true);
        assert_eq!((r.bitrate, r.probe()), (4_000_000, 6_000_000), "away it starts at half: the first still picture asks for more");
        assert!(r.update_probed(6, 0, 0, false, Some(0.05), 2_900_000, 2_800_000, Some(5_800_000)));
        assert_eq!(r.bitrate, 5_220_000, "nine tenths of how fast they went");
        // resends that went no faster than the rate say nothing new; nor does what didn't all arrive
        let mut slow = Rate::new(8_000_000, 30, true);
        assert!(!slow.update_probed(6, 0, 0, false, Some(0.05), 2_000_000, 2_000_000, Some(4_200_000)));
        let mut short = Rate::new(8_000_000, 30, true);
        assert!(!short.update_probed(6, 0, 0, false, Some(0.05), 2_900_000, 2_000_000, Some(5_800_000)));
        // never past the phone's ceiling
        let mut near = Rate::new(5_000_000, 30, true);
        for p in [3_750_000, 5_000_000, 9_000_000] {
            near.update_probed(6, 0, 0, false, Some(0.05), 3_000_000, 3_000_000, Some(p));
        }
        assert_eq!((near.bitrate, near.probe()), (5_000_000, 5_000_000), "at the ceiling there is nothing to ask");
    }

    #[test]
    fn a_question_answered_no_costs_nothing_and_isnt_asked_again_soon() {
        let mut r = Rate::new(8_000_000, 30, true);
        r.update(6, 0, 0, false, Some(0.05), 0, 0);
        assert!(!r.update_probed(6, 0, 0, false, Some(0.4), 3_000_000, 2_100_000, Some(5_800_000)), "no cut for asking");
        assert_eq!((r.bitrate, r.probe()), (4_000_000, 4_000_000), "and the next still picture goes at the rate");
        let mut plain = Rate::new(8_000_000, 30, true);
        plain.update(6, 0, 0, false, Some(0.05), 0, 0);
        for _ in 0..3 {
            assert!(!plain.update(6, 0, 0, false, Some(0.4), 4_000_000, 4_000_000), "with all of it arriving, a swing");
        }
        assert!(plain.update(6, 0, 0, false, Some(0.4), 4_000_000, 4_000_000), "trouble without a question is still trouble");
        for _ in 0..31 {
            r.update(0, 0, 0, false, Some(0.05), 0, 0);
        }
        assert_eq!(r.probe(), 6_000_000, "after a while it may ask again");
    }

    #[test]
    fn resends_say_how_fast_they_really_went() {
        let mut p = Probe::default();
        assert_eq!(p.take(), None);
        p.sent(50_000, 0.1);
        assert_eq!(p.take(), None, "a tenth of a second says nothing");
        for _ in 0..4 {
            p.sent(75_000, 0.1);
        }
        assert_eq!(p.take(), Some(6_000_000));
        assert_eq!(p.take(), None, "taken");
    }

    #[test]
    fn over_an_hour_of_reading_the_rate_settles_just_under_what_the_network_carries() {
        let carries = 3_000_000;
        let mut r = Rate::new(8_000_000, 30, true);
        r.update(6, 0, 0, false, Some(0.05), 0, 0);
        for _ in 0..12 {
            let b = r.bitrate;
            r.update(6, 0, 5, false, Some(0.05), b, 400_000);
        }
        let fell = r.bitrate;
        assert!(fell < 600_000);
        let (mut lowest, mut back) = (fell, 0);
        for still in 1..=180 {
            for _ in 0..2 {
                let pace = r.probe();
                let went = pace * 9 / 10;
                let probed = (pace > r.bitrate).then_some(went);
                r.update_probed(5, 0, 0, false, Some(if went > carries { 0.5 } else { 0.05 }), went, went.min(carries), probed);
                lowest = lowest.min(r.bitrate);
            }
            for _ in 0..4 {
                r.update(0, 0, 0, false, Some(0.05), 0, 0);
            }
            if back == 0 && r.bitrate > carries * 7 / 10 {
                back = still;
            }
        }
        assert_eq!(lowest, fell, "asking never costs");
        // (resends go at nine tenths of their pace here, so all of them arrive up to a rate a ninth over the 3 Mbps; motion brings it down)
        assert!(r.bitrate > carries * 7 / 10 && r.bitrate <= carries * 12 / 10, "{}", r.bitrate);
        assert!(back > 0 && back < 30, "back within some minutes of reading, not never: {back}");
    }
}
