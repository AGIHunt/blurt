//! The picture's datagrams, not all at once (docs/design/remote-realtime.md §11). A keyframe is 150 KB and up, and so are a few frames
//! asked for again; the narrowest place on the way (a router, a hotspot, the phone's own socket) keeps a few dozen KB and drops the rest.
//! Dropped, they're asked for again and go at once again: the picture stood still for good on a link with room to spare for it.
//!
//! So a burst goes out at once up to what a frame usually is, and the rest at twice the picture's rate. What's sent again goes ahead of
//! what's new: the phone is waiting for it. Pure: time is passed in.

use std::collections::VecDeque;

#[derive(Default)]
pub struct Pacer {
    /// bytes that may go now; a piece may take it a little under nothing
    credit: f64,
    at: Option<f64>,
    again: VecDeque<Vec<u8>>,
    new: VecDeque<Vec<u8>>,
}

impl Pacer {
    /// What may go at once: a frame and a half at 60 a second, so an ordinary frame never waits.
    fn room(rate: i64) -> f64 {
        (rate as f64 / 8.0 / 40.0).max(32_000.0)
    }

    /// Bytes a second once that's used up.
    fn speed(rate: i64) -> f64 {
        (rate.max(100_000) * 2) as f64 / 8.0
    }

    pub fn push(&mut self, pieces: impl IntoIterator<Item = Vec<u8>>) {
        self.new.extend(pieces);
    }

    /// Sent again: ahead of what's new.
    pub fn push_again(&mut self, pieces: impl IntoIterator<Item = Vec<u8>>) {
        self.again.extend(pieces);
    }

    /// What may go now, in order. `rate`: the picture's bits a second.
    pub fn take(&mut self, now: f64, rate: i64) -> Vec<Vec<u8>> {
        let room = Self::room(rate);
        self.credit = match self.at {
            Some(at) => (self.credit + (now - at).max(0.0) * Self::speed(rate)).min(room),
            None => room,
        };
        self.at = Some(now);
        let mut out = vec![];
        while self.credit > 0.0 {
            let Some(p) = self.again.pop_front().or_else(|| self.new.pop_front()) else { break };
            self.credit -= p.len() as f64;
            out.push(p);
        }
        out
    }

    /// How long until the next may go; None when nothing waits.
    pub fn wait(&self, rate: i64) -> Option<f64> {
        (!self.is_empty()).then(|| (-self.credit / Self::speed(rate)).max(0.0) + 0.000_5)
    }

    /// How long until all of it has gone.
    pub fn left(&self, rate: i64) -> f64 {
        let bytes: usize = self.again.iter().chain(&self.new).map(Vec::len).sum();
        if bytes == 0 { 0.0 } else { (bytes as f64 - self.credit).max(0.0) / Self::speed(rate) }
    }

    pub fn is_empty(&self) -> bool {
        self.again.is_empty() && self.new.is_empty()
    }

    pub fn clear(&mut self) {
        self.again.clear();
        self.new.clear();
    }
}

#[cfg(test)]
mod tests {
    use super::Pacer;

    const RATE: i64 = 12_000_000; // 3 MB a second once paced

    fn pieces(n: usize, tag: u8) -> Vec<Vec<u8>> {
        vec![vec![tag; 1000]; n]
    }

    #[test]
    fn an_ordinary_frame_never_waits() {
        let mut p = Pacer::default();
        for i in 0..120 {
            p.push(pieces(25, 1));
            assert_eq!(p.take(i as f64 / 60.0, RATE).len(), 25, "frame {i}");
            assert!(p.is_empty() && p.wait(RATE).is_none() && p.left(RATE) == 0.0);
        }
    }

    #[test]
    fn a_keyframe_goes_in_parts_at_twice_the_rate() {
        let mut p = Pacer::default();
        p.push(pieces(150, 1));
        let first = p.take(0.0, RATE).len();
        assert!((37..=38).contains(&first), "{first}");
        assert!((p.left(RATE) - 0.0375).abs() < 0.001, "{}", p.left(RATE));
        let (mut now, mut sent, mut most) = (0.0, first, 0);
        while let Some(w) = p.wait(RATE) {
            now += w;
            let n = p.take(now, RATE).len();
            assert!(n > 0, "the wait it named was enough");
            (sent, most) = (sent + n, most.max(n));
        }
        assert_eq!(sent, 150);
        assert!(most <= 3 && (0.03..0.05).contains(&now), "{most} at once, {now} s");
    }

    #[test]
    fn a_timer_that_wakes_late_sends_no_more_than_a_burst() {
        let mut p = Pacer::default();
        p.push(pieces(300, 1));
        p.take(0.0, RATE);
        assert!(p.take(1.0, RATE).len() <= 38);
    }

    #[test]
    fn what_is_sent_again_goes_first() {
        let mut p = Pacer::default();
        p.push(pieces(60, 1));
        p.take(0.0, RATE);
        p.push_again(pieces(2, 2));
        let next = p.take(0.002, RATE);
        assert_eq!(next.iter().map(|d| d[0]).take(2).collect::<Vec<_>>(), [2, 2]);
        p.clear();
        assert!(p.is_empty());
    }
}
