//! When to decode the piece still being said, for the words shown while talking (docs/design/dictation.md §Live text).
//! Port of the Mac's `BlurtCore/DictationLiveDecode.swift` (Swift tests mirrored below). Pure: a clock and sample
//! counts go in, decisions come out. The engine owns the audio, the warm server and the island.

use std::collections::{HashMap, HashSet};

use super::stitch;

/// One interim request: the open piece `piece`, samples `start..end` of the take.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Ticket {
    pub seq: usize,
    pub piece: usize,
    pub start: usize,
    pub end: usize,
}

/// What an interim request came back with.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Answer {
    /// the text; `seconds`: how long the decode took
    Text(f64),
    /// the server stopped it for a request that was waiting (a final piece)
    Interrupted,
    /// the server's model is slow and can't be interrupted: asked again later
    Unsupported,
    /// no server, a timeout, an error
    Failed,
}

/// Why interim decodes stopped (None: they run).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Off {
    Tier,
    Setting,
    Slow,
    Unsupported,
    Failed,
}

/// One piece as the live text knows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Piece {
    /// its final transcript (the overlap with the piece before already dropped)
    Final(String),
    /// the latest interim text for it; the bool: it began at a hard cut, overlapping the piece before
    Interim(String, bool),
    /// nothing yet
    None,
}

pub struct LiveDecode {
    pub sample_rate: f64,
    pub min_interval: f64,
    pub max_interval: f64,
    /// at most this much of the open piece (s): the segmenter cuts at 20 s anyway
    pub window: f64,
    /// the open piece needs this much audio (s) before its first interim
    pub min_audio: f64,
    /// and this much new audio (s) since the last one
    pub min_new: f64,
    /// a smoothed decode slower than this (s) stops interim decodes for the take, once `slow_after` were measured
    pub slow_cutoff: f64,
    pub slow_after: usize,
    /// this many failures in a row stop them (a server that went away)
    pub max_failures: usize,
    /// after the server said its model can't take interim requests, wait this long (s) before asking again
    pub refusal_backoff: f64,
    /// and stop for the take after this many refusals in a row
    pub max_refusals: usize,

    pub off: Option<Off>,
    pub in_flight: Option<Ticket>,
    /// final pieces queued or being transcribed
    pub finals_pending: usize,
    /// the decode time, smoothed (s)
    pub smoothed: Option<f64>,
    pub stopped: bool,

    seq: usize,
    last_sent: Option<f64>,
    last_issued: Option<Ticket>,
    finalized: HashSet<usize>,
    shown: HashMap<usize, usize>,
    failures: usize,
    refusals: usize,
    held_until: Option<f64>,
    measured: usize,
}

impl LiveDecode {
    pub fn new(sample_rate: f64, off: Option<Off>) -> Self {
        Self {
            sample_rate,
            min_interval: 0.8,
            max_interval: 2.2,
            window: 20.0,
            min_audio: 0.6,
            min_new: 0.3,
            slow_cutoff: 1.5,
            slow_after: 3,
            max_failures: 3,
            refusal_backoff: 4.0,
            max_refusals: 3,
            off,
            in_flight: None,
            finals_pending: 0,
            smoothed: None,
            stopped: false,
            seq: 0,
            last_sent: None,
            last_issued: None,
            finalized: HashSet::new(),
            shown: HashMap::new(),
            failures: 0,
            refusals: 0,
            held_until: None,
            measured: 0,
        }
    }

    /// transcribe.py `tier_for`: light / minimal (< 15 GB) get no interim decodes.
    pub fn tier_allows(ram_gb: f64) -> bool {
        ram_gb >= 15.0
    }

    /// Twice the smoothed decode time (the GPU idle at least half the time), within the interval bounds (s).
    pub fn interval(&self) -> f64 {
        self.max_interval.min(self.min_interval.max(2.0 * self.smoothed.unwrap_or(0.0)))
    }

    /// Called as audio arrives: a request to send now, or None. `piece`: the open piece's index; `piece_start` /
    /// `audio_end`: its first sample and the take's last; `has_speech`: the segmenter heard speech in it.
    pub fn next(
        &mut self,
        now: f64,
        piece: usize,
        piece_start: usize,
        audio_end: usize,
        has_speech: bool,
    ) -> Option<Ticket> {
        if self.off.is_some() || self.stopped || self.in_flight.is_some() || self.finals_pending != 0 || !has_speech {
            return None;
        }
        if ((audio_end.saturating_sub(piece_start)) as f64) < self.min_audio * self.sample_rate {
            return None;
        }
        if self.last_sent.is_some_and(|t| now - t < self.interval()) {
            return None;
        }
        if self.held_until.is_some_and(|h| now < h) {
            return None;
        }
        if self.last_issued.is_some_and(|l| {
            l.piece == piece && ((audio_end.saturating_sub(l.end)) as f64) < self.min_new * self.sample_rate
        }) {
            return None;
        }
        self.seq += 1;
        let start = piece_start.max(audio_end.saturating_sub((self.window * self.sample_rate) as usize));
        let t = Ticket {
            seq: self.seq,
            piece,
            start,
            end: audio_end,
        };
        self.in_flight = Some(t);
        self.last_sent = Some(now);
        self.last_issued = Some(t);
        Some(t)
    }

    /// A final piece was queued (before its request goes out).
    pub fn final_queued(&mut self) {
        self.finals_pending += 1;
    }

    /// A final piece's transcript landed: its interim text is done with.
    pub fn final_done(&mut self, piece: usize) {
        self.finals_pending = self.finals_pending.saturating_sub(1);
        self.finalized.insert(piece);
        self.shown.remove(&piece);
    }

    /// The take stopped (key-up): nothing new is sent; an answer in flight still shows until its piece is final.
    pub fn stop(&mut self) {
        self.stopped = true;
    }

    /// An interim request's answer: true = show its text now; false = drop it (stale, interrupted, failed).
    pub fn done(&mut self, t: Ticket, a: Answer) -> bool {
        if self.in_flight.map(|x| x.seq) == Some(t.seq) {
            self.in_flight = None;
        }
        match a {
            Answer::Interrupted => return false,
            Answer::Unsupported => {
                self.refusals += 1;
                if self.refusals >= self.max_refusals {
                    self.off = Some(Off::Unsupported);
                } else {
                    self.held_until = Some(self.last_sent.unwrap_or(0.0) + self.refusal_backoff);
                }
                return false;
            }
            Answer::Failed => {
                self.failures += 1;
                if self.failures >= self.max_failures {
                    self.off = Some(Off::Failed);
                }
                return false;
            }
            Answer::Text(s) => {
                self.failures = 0;
                self.refusals = 0;
                self.held_until = None;
                self.measured += 1;
                self.smoothed = Some(match self.smoothed {
                    Some(x) => 0.6 * x + 0.4 * s,
                    None => s,
                });
                if self.smoothed.is_some_and(|m| m > self.slow_cutoff) && self.measured >= self.slow_after {
                    self.off = Some(Off::Slow);
                }
            }
        }
        // stale: the piece's final text is in, or a newer answer for it already shows
        if self.finalized.contains(&t.piece) {
            return false;
        }
        if self.shown.get(&t.piece).is_some_and(|s| *s >= t.seq) {
            return false;
        }
        self.shown.insert(t.piece, t.seq);
        true
    }

    /// What the panel shows: the finished pieces' transcripts joined as the transcript is (`committed`), then the
    /// interim texts after them (`pending`, provisional). Mechanical only (the Mac's `compose`).
    pub fn compose(pieces: &[Piece], pauses: &[Option<f64>]) -> (String, String) {
        let mut texts: Vec<String> = Vec::with_capacity(pieces.len());
        let mut finished = 0;
        let mut leading = true;
        for p in pieces {
            match p {
                Piece::Final(t) => {
                    texts.push(t.clone());
                    if leading {
                        finished += 1;
                    }
                }
                Piece::Interim(t, hard) => {
                    leading = false;
                    let before = texts.iter().rev().find(|s| !s.is_empty()).cloned().unwrap_or_default();
                    texts.push(if *hard && !before.is_empty() {
                        stitch::drop_overlap(&before, t)
                    } else {
                        t.clone()
                    });
                }
                Piece::None => {
                    leading = false;
                    texts.push(String::new());
                }
            }
        }
        let committed = stitch::join_pieces(&texts[..finished.min(texts.len())], pauses);
        let full = stitch::join_pieces(&texts, pauses);
        // the seam after the committed text may differ once more follows (its mark): the common part is committed
        let mut b = 0;
        for (a, c) in committed.chars().zip(full.chars()) {
            if a != c {
                break;
            }
            b += a.len_utf8();
        }
        (full[..b].to_string(), open_ended(&full[b..]))
    }
}

/// Build the panel's pieces from a take: the finished pieces' transcripts, the latest interim of a piece whose final
/// isn't in, and — one past them — the interim of the piece still being said (the Mac's `DictationStream.publish`).
/// That last one is the whole point of live text: `Ticket.piece == texts.len()` while the take listens.
pub fn compose_live(
    texts: &[Option<String>],
    interims: &HashMap<usize, (usize, String)>,
    hard: &[bool],
    pauses: &[Option<f64>],
) -> (String, String) {
    let mut pieces: Vec<Piece> = Vec::with_capacity(texts.len() + 1);
    for (i, text) in texts.iter().enumerate() {
        pieces.push(match text {
            Some(t) => Piece::Final(t.clone()),
            None => match interims.get(&i) {
                Some((_, t)) => Piece::Interim(t.clone(), hard.get(i).copied().unwrap_or(false)),
                None => Piece::None,
            },
        });
    }
    // the open piece has no slot in `texts` yet; the cut that started it is the last one recorded
    if let Some((_, t)) = interims.get(&texts.len()) {
        pieces.push(Piece::Interim(t.clone(), hard.last().copied().unwrap_or(false)));
    }
    LiveDecode::compose(&pieces, pauses)
}

/// The piece still being said, as shown: without the one sentence-final mark the speech model gives every fragment.
/// Display only: what is typed keeps its punctuation.
pub fn open_ended(pending: &str) -> String {
    let t = pending.trim_end_matches(char::is_whitespace);
    match t.chars().next_back() {
        Some(c) if "。．.？?！!".contains(c) && !t.ends_with("...") => {
            let cut = t.len() - c.len_utf8();
            t[..cut].to_string()
        }
        _ => pending.to_string(),
    }
}

#[cfg(test)]
mod tests {
    //! Mirrors `DictationLiveDecodeTests.swift`: when the open piece is decoded, that an interim decode never
    //! delays a final piece, and that stale interim answers are dropped.
    use super::*;

    const SR: f64 = 16_000.0;
    fn s(seconds: f64) -> usize {
        (seconds * SR) as usize
    }

    #[test]
    fn one_at_a_time_and_never_while_a_final_is_pending() {
        let mut d = LiveDecode::new(SR, None);
        let t = d.next(1.0, 0, 0, s(1.0), true);
        assert!(t.is_some());
        // in flight: nothing more, however long it takes
        assert!(d.next(5.0, 0, 0, s(5.0), true).is_none());
        assert!(d.done(t.unwrap(), Answer::Text(0.3)));
        // a final piece queued (the cut) → no interim until it is transcribed
        d.final_queued();
        assert!(d.next(6.0, 1, s(5.0), s(6.0), true).is_none());
        assert!(d.next(9.0, 1, s(5.0), s(9.0), true).is_none());
        d.final_done(0);
        assert!(d.next(9.0, 1, s(5.0), s(9.0), true).is_some());
    }

    #[test]
    fn two_finals_queued_both_have_to_land() {
        let mut d = LiveDecode::new(SR, None);
        d.final_queued();
        d.final_queued();
        d.final_done(0);
        assert!(d.next(10.0, 2, s(8.0), s(10.0), true).is_none());
        d.final_done(1);
        assert!(d.next(10.0, 2, s(8.0), s(10.0), true).is_some());
    }

    #[test]
    fn waits_for_audio_speech_and_the_interval() {
        let mut d = LiveDecode::new(SR, None);
        assert!(d.next(0.4, 0, 0, s(0.4), true).is_none()); // too little
        assert!(d.next(2.0, 0, 0, s(2.0), false).is_none()); // no speech
        let t = d.next(2.0, 0, 0, s(2.0), true).unwrap();
        assert!(d.done(t, Answer::Text(0.2)));
        assert_eq!(d.interval(), 0.8); // 2 × 0.2 s, at least 0.8 s
        assert!(d.next(2.5, 0, 0, s(2.5), true).is_none());
        assert!(d.next(2.85, 0, 0, s(2.85), true).is_some());
    }

    #[test]
    fn nothing_new_no_request() {
        let mut d = LiveDecode::new(SR, None);
        let t = d.next(2.0, 0, 0, s(2.0), true).unwrap();
        assert!(d.done(t, Answer::Text(0.1)));
        // the clock moved on but the audio didn't (a stalled mic): nothing to decode again
        assert!(d.next(4.0, 0, 0, s(2.1), true).is_none());
        assert!(d.next(4.0, 0, 0, s(2.4), true).is_some());
    }

    #[test]
    fn the_window_is_capped() {
        let mut d = LiveDecode::new(SR, None);
        let t = d.next(31.0, 0, 0, s(30.0), true).unwrap();
        assert_eq!(t.end - t.start, s(20.0));
        assert_eq!(t.end, s(30.0));
    }

    #[test]
    fn adaptive_to_the_decode_time() {
        let mut d = LiveDecode::new(SR, None);
        let mut now = 1.0;
        for _ in 0..6 {
            let t = d.next(now, 0, 0, s(now), true).unwrap();
            assert!(d.done(t, Answer::Text(0.55)));
            now += 2.0;
        }
        assert!((d.interval() - 1.1).abs() < 0.01);
        assert_eq!(d.off, None);
        // a long window of mixed speech: decodes of 0.9 s → every 1.8 s, still on
        for _ in 0..6 {
            let t = d.next(now, 0, 0, s(now), true).unwrap();
            assert!(d.done(t, Answer::Text(0.9)));
            now += 2.5;
        }
        assert_eq!(d.off, None);
        assert!((d.interval() - 1.8).abs() < 0.05);
        // a slow machine: decodes of 2.5 s → off for the take
        for _ in 0..6 {
            let Some(t) = d.next(now, 0, 0, s(now), true) else { break };
            assert!(d.done(t, Answer::Text(2.5)));
            now += 3.0;
        }
        assert_eq!(d.off, Some(Off::Slow));
        assert_eq!(d.interval(), 2.2);
        assert!(d.next(now + 5.0, 0, 0, s(now + 5.0), true).is_none());
    }

    #[test]
    fn one_cold_decode_does_not_turn_it_off() {
        // the first interim of a session waits for the model to warm up; the next are fast
        let mut d = LiveDecode::new(SR, None);
        let mut now = 1.5;
        for secs in [1.4, 0.3, 0.3, 0.35] {
            let t = d.next(now, 0, 0, s(now), true).unwrap();
            assert!(d.done(t, Answer::Text(secs)));
            now += 2.3;
        }
        assert_eq!(d.off, None);
    }

    #[test]
    fn tiers_and_unsupported_and_failures() {
        assert!(!LiveDecode::tier_allows(8.0));
        assert!(!LiveDecode::tier_allows(14.9));
        assert!(LiveDecode::tier_allows(16.0));
        let mut off = LiveDecode::new(SR, Some(Off::Tier));
        assert!(off.next(5.0, 0, 0, s(5.0), true).is_none());

        // one refusal never turns live words off: wait refusalBackoff, ask again, 3 in a row stop it for the take
        let mut u = LiveDecode::new(SR, None);
        let t = u.next(2.0, 0, 0, s(2.0), true).unwrap();
        assert!(!u.done(t, Answer::Unsupported));
        assert_eq!(u.off, None);
        assert!(u.next(4.0, 0, 0, s(4.0), true).is_none()); // backing off
        let t2 = u.next(6.1, 0, 0, s(6.1), true).unwrap();
        assert!(u.done(t2, Answer::Text(0.1))); // it answers now
        for k in 0..3 {
            let now = 9.0 + k as f64 * 5.0;
            let r = u.next(now, 0, 0, s(now), true).unwrap();
            assert!(!u.done(r, Answer::Unsupported));
            assert_eq!(u.off, if k == 2 { Some(Off::Unsupported) } else { None });
        }

        let mut f = LiveDecode::new(SR, None);
        let a = f.next(2.0, 0, 0, s(2.0), true).unwrap();
        assert!(!f.done(a, Answer::Failed));
        assert_eq!(f.off, None); // one failure: try again
        let b = f.next(4.0, 0, 0, s(4.0), true).unwrap();
        assert!(!f.done(b, Answer::Failed));
        assert_eq!(f.off, None);
        let c = f.next(6.0, 0, 0, s(6.0), true).unwrap();
        assert!(!f.done(c, Answer::Failed));
        assert_eq!(f.off, Some(Off::Failed)); // three in a row: the server went away
    }

    #[test]
    fn interrupted_is_dropped_but_not_a_failure() {
        let mut d = LiveDecode::new(SR, None);
        for i in 0..4 {
            let now = 2.0 + 2.0 * i as f64;
            let t = d.next(now, 0, 0, s(now), true).unwrap();
            assert!(!d.done(t, Answer::Interrupted));
        }
        assert_eq!(d.off, None);
        assert_eq!(d.in_flight, None);
    }

    #[test]
    fn stale_answers_are_dropped() {
        let mut d = LiveDecode::new(SR, None);
        // the piece was cut and its final transcript landed while its interim was in flight
        let t = d.next(4.0, 0, 0, s(4.0), true).unwrap();
        d.final_queued();
        d.final_done(0);
        assert!(!d.done(t, Answer::Text(0.3)));
        // an older answer coming in after a newer one for the same piece
        let a = d.next(6.0, 1, s(4.5), s(6.0), true).unwrap();
        assert!(!d.done(a, Answer::Failed));
        let b = d.next(8.0, 1, s(4.5), s(8.0), true).unwrap();
        assert!(d.done(b, Answer::Text(0.3)));
        assert!(!d.done(a, Answer::Text(0.3)));
        // the piece was cut, its final not in yet: its interim still shows (provisional until the final lands)
        let c = d.next(10.0, 1, s(4.5), s(10.0), true).unwrap();
        d.final_queued();
        assert!(d.done(c, Answer::Text(0.3)));
    }

    #[test]
    fn stop_sends_nothing_more_but_lets_the_last_answer_show() {
        let mut d = LiveDecode::new(SR, None);
        let t = d.next(3.0, 0, 0, s(3.0), true).unwrap();
        d.stop();
        d.final_queued(); // the last piece, at key-up
        assert!(d.done(t, Answer::Text(0.3)));
        assert!(d.next(9.0, 1, s(3.0), s(9.0), true).is_none());
        d.final_done(0);
        assert!(d.next(9.0, 1, s(3.0), s(9.0), true).is_none());
    }

    /// A 60 s take on a simulated warm server (serial, as transcribe.py serve is); a final never waits more than one
    /// step, and no interim is sent while a final is pending.
    #[test]
    fn an_interim_decode_never_delays_a_final_one() {
        #[derive(Clone, Copy)]
        enum Job {
            Final { piece: usize, queued: f64 },
            Interim(Ticket),
        }
        // the same deterministic generator as Swift's SeededRandom
        let mut state = 7u64.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1;
        let mut rng = || {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (state % 1_000_000) as f64 / 1_000_000.0
        };
        let step = 0.02;
        let tick = 0.05;
        for _ in 0..20 {
            let mut d = LiveDecode::new(SR, None);
            let mut busy: Option<(Job, f64)> = None;
            let mut waiting: Vec<(usize, f64)> = vec![]; // final requests at the server's door
            let mut final_started: Vec<f64> = vec![];
            let mut answers: Vec<(Ticket, Answer, f64)> = vec![];
            let mut piece = 0usize;
            let mut piece_start = 0usize;
            let mut next_cut = 3.0 + rng() * 9.0;
            let mut t = 0.0;
            while t < 60.0 {
                t += tick;
                let audio_end = s(t);
                if let Some((job, until)) = busy {
                    match job {
                        Job::Interim(tk) if !waiting.is_empty() => {
                            let stop_at = until.min(t - tick + step);
                            answers.push((tk, Answer::Interrupted, stop_at));
                            busy = None;
                        }
                        Job::Interim(tk) if until <= t => {
                            answers.push((tk, Answer::Text(0.35), until));
                            busy = None;
                        }
                        Job::Final { piece: p, .. } if until <= t => {
                            d.final_done(p);
                            busy = None;
                        }
                        _ => {}
                    }
                }
                for (tk, a, _) in answers.drain(..) {
                    d.done(tk, a);
                }
                if busy.is_none() && !waiting.is_empty() {
                    let (p, q) = waiting.remove(0);
                    final_started.push(t - q);
                    busy = Some((Job::Final { piece: p, queued: q }, t + 0.25));
                }
                if t >= next_cut {
                    d.final_queued();
                    waiting.push((piece, t));
                    piece += 1;
                    piece_start = audio_end;
                    next_cut = t + 3.0 + rng() * 17.0;
                    if busy.is_none() {
                        let (p, q) = waiting.remove(0);
                        final_started.push(t - q);
                        busy = Some((Job::Final { piece: p, queued: q }, t + 0.25));
                    }
                }
                if let Some(tk) = d.next(t, piece, piece_start, audio_end, true) {
                    assert_eq!(d.finals_pending, 0);
                    assert!(waiting.is_empty());
                    assert!(busy.is_none(), "an interim is only sent to an idle server");
                    let secs = 0.1 + 0.02 * (tk.end - tk.start) as f64 / SR;
                    busy = Some((Job::Interim(tk), t + secs));
                }
            }
            assert!(!final_started.is_empty());
            assert!(final_started.iter().copied().fold(0.0f64, f64::max) <= tick + step + 1e-9);
        }
    }

    // MARK: what the panel shows

    #[test]
    fn compose_committed_then_pending() {
        let (c, p) = LiveDecode::compose(
            &[
                Piece::Final("我们先看一下这个问题。".into()),
                Piece::Interim("然后再决定怎么改".into(), false),
            ],
            &[Some(0.6)],
        );
        assert_eq!(c, "我们先看一下这个问题");
        assert_eq!(p, "然后再决定怎么改");
        let (c2, p2) = LiveDecode::compose(
            &[
                Piece::Final("Fix the login page.".into()),
                Piece::Interim("then ship it".into(), false),
            ],
            &[Some(1.5)],
        );
        assert_eq!(c2.clone() + &p2, "Fix the login page. then ship it");
        assert_eq!(c2, "Fix the login page.");
    }

    #[test]
    fn compose_drops_the_hard_cut_overlap() {
        let (c, p) = LiveDecode::compose(
            &[
                Piece::Final("先把登录页面的按钮改好".into()),
                Piece::Interim("按钮改好然后发布".into(), true),
            ],
            &[Some(0.0)],
        );
        assert_eq!(c, "先把登录页面的按钮改好");
        assert_eq!(p, "然后发布");
    }

    #[test]
    fn compose_with_a_piece_still_coming() {
        let (c, p) = LiveDecode::compose(
            &[
                Piece::Final("第一段。".into()),
                Piece::None,
                Piece::Interim("第三段".into(), false),
            ],
            &[Some(0.5), Some(0.5)],
        );
        assert_eq!(c, "第一段");
        assert_eq!(p, "第三段");
        let (c2, p2) = LiveDecode::compose(
            &[Piece::Final("one".into()), Piece::Final("two".into())],
            &[Some(0.6)],
        );
        assert_eq!((c2.as_str(), p2.as_str()), ("one two", ""));
        let (c3, p3) = LiveDecode::compose(&[Piece::Interim("hello there".into(), false)], &[]);
        assert_eq!((c3.as_str(), p3.as_str()), ("", "hello there"));
    }

    #[test]
    fn the_words_still_being_said_stay_open() {
        assert_eq!(
            LiveDecode::compose(&[Piece::Interim("我现在。".into(), false)], &[]).1,
            "我现在"
        );
        assert_eq!(
            LiveDecode::compose(
                &[
                    Piece::Final("Fix it.".into()),
                    Piece::Interim("nothing on?".into(), false),
                ],
                &[Some(0.5)],
            )
            .1,
            " nothing on"
        );
        assert_eq!(
            LiveDecode::compose(
                &[Piece::Final("第一段。".into()), Piece::Final("第二段。".into())],
                &[Some(1.5)],
            )
            .0,
            "第一段。第二段。"
        );
        assert_eq!(open_ended("wait..."), "wait...");
        assert_eq!(open_ended("好的。 "), "好的");
        assert_eq!(open_ended("还在说"), "还在说");
    }

    /// The ticket for the piece still being said is `texts.len()` — one past the finished pieces. Without this,
    /// continuous speech shows nothing until the segment is cut (the integration bug this mirrors).
    #[test]
    fn the_open_piece_interim_is_shown() {
        let texts = vec![Some("第一段。".to_string())];
        let pauses = [Some(0.6)];
        let hard = [false];
        let mut interims = HashMap::new();
        interims.insert(1, (1, "正在说的第二段".to_string()));
        let (c, p) = compose_live(&texts, &interims, &hard, &pauses);
        assert_eq!(c, "第一段");
        assert_eq!(p, "正在说的第二段");
        // nothing for the open piece yet: no provisional words
        assert_eq!(compose_live(&texts, &HashMap::new(), &hard, &pauses).1, "");
        // an interim whose final is in is ignored (the finished text wins)
        let mut stale = HashMap::new();
        stale.insert(0, (0, "旧的临时文字".to_string()));
        assert_eq!(compose_live(&texts, &stale, &hard, &pauses).1, "");
    }

    /// The open piece began at a hard cut: its interim loses the words the piece before already heard, using the
    /// last recorded cut's hard flag (`DictationStream.publish`'s `pieceHard`).
    #[test]
    fn the_open_piece_interim_drops_the_hard_cut_overlap() {
        let texts = vec![Some("先把按钮改好".to_string())];
        let mut interims = HashMap::new();
        interims.insert(1, (1, "按钮改好然后发布".to_string()));
        let (c, p) = compose_live(&texts, &interims, &[true], &[Some(0.0)]);
        assert_eq!(c, "先把按钮改好");
        assert_eq!(p, "然后发布");
    }
}
