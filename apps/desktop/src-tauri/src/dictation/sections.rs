//! A long take's parts (the Mac's `DictationStream.Section`): every `SECONDS` of it, at the next sentence end, what was
//! said since the last part goes to the cloud model while the rest is still being said, so at the stop only what came
//! after the last part is left. A part the service refused, or that isn't back in time, goes in as heard. A part ends
//! where a window of the second hearing does (rehear.rs): its words are final then. Pure but for the wait; tests below.

use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

pub const SECONDS: f64 = 150.0;

/// Enough was said since the last part, and a sentence just ended — or it goes on and on.
pub fn due(seconds: f64, mid_sentence: bool) -> bool {
    seconds >= SECONDS && (!mid_sentence || seconds >= 1.5 * SECONDS)
}

/// The service's text for a part, when it is back.
#[derive(Clone, Default)]
pub struct Answer(Arc<(Mutex<Option<Option<Laid>>>, Condvar)>);

/// What came back for a part.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Laid {
    pub text: String,
    pub model: Option<String>,
}

impl Answer {
    /// None: refused.
    pub fn set(&self, a: Option<Laid>) {
        *self.0 .0.lock().unwrap() = Some(a);
        self.0 .1.notify_all();
    }

    /// Waits for it until `until`; None: refused, or not back yet.
    pub fn wait(&self, until: Instant) -> Option<Laid> {
        let g = self.0 .0.lock().unwrap();
        let left = until.saturating_duration_since(Instant::now()).max(Duration::from_millis(1));
        self.0 .1.wait_timeout_while(g, left, |a| a.is_none()).unwrap().0.clone().flatten()
    }
}

/// One part: the pieces up to `last`, their words as heard.
#[derive(Clone)]
pub struct Section {
    pub last: usize,
    pub raw: String,
    pub answer: Answer,
}

/// The parts in order, then what came after them: paragraphs of their own.
pub fn after(head: &str, rest: &str) -> String {
    match (head.is_empty(), rest.is_empty()) {
        (true, _) => rest.to_string(),
        (_, true) => head.to_string(),
        _ => format!("{head}\n\n{rest}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_part_ends_with_a_sentence() {
        assert!(!due(149.0, false));
        assert!(due(150.0, false));
        assert!(!due(180.0, true));
        assert!(due(225.0, true)); // no sentence end for long: there all the same
    }

    #[test]
    fn a_part_is_waited_for_until_the_limit() {
        let a = Answer::default();
        assert_eq!(a.wait(Instant::now()), None);
        let b = a.clone();
        let laid = Laid { text: "x".into(), model: None };
        let l = laid.clone();
        let t = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(20));
            b.set(Some(l));
        });
        assert_eq!(a.wait(Instant::now() + Duration::from_secs(5)), Some(laid));
        t.join().unwrap();
        let refused = Answer::default();
        refused.set(None);
        assert_eq!(refused.wait(Instant::now() + Duration::from_secs(5)), None);
    }

    #[test]
    fn the_parts_are_paragraphs() {
        assert_eq!(after("", "b"), "b");
        assert_eq!(after("a", ""), "a");
        assert_eq!(after("a", "b"), "a\n\nb");
    }
}
