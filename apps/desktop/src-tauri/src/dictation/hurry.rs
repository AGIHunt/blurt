//! How long the text may keep the user waiting after the stop (docs/design/dictation.md §The slowest takes; the Mac's
//! BlurtCore `DictationHurry`). Each step had a limit of its own (the polish server's start 20 s, polish 4 s and more,
//! the structuring pass twice that) and nothing limited the sum. This is the limit of the whole: what is there by then
//! is typed. The Mac has a second recogniser to step in for a late speech model; here there is none, so the words are
//! waited for as before (flow.rs `TakeDeadline` ends that). Pure: the cases are the Mac's, tests/fixtures/dictation_hurry.json.

/// The limits of one take (seconds).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Hurry {
    /// the words are in, polish isn't: typed this long after the stop, with what polish finished
    pub type_at: f64,
    /// the least the words get to be polished, however late they came (longer with the Polish time limit raised)
    pub grace: f64,
}

impl Hurry {
    /// `limit`: `record.dictation.type_by_ms` (None: the default). `list_asked`: the user asked for Structured by hand —
    /// the layout is what they wait for. `cloud`: polish is a request to a service, over the whole take at once, and
    /// grows with it. `polish`: the Polish time limit set in Settings (None: not set), which this never cuts short (#181).
    pub fn new(limit: Option<f64>, list_asked: bool, cloud: bool, seconds: f64, polish: Option<f64>) -> Hurry {
        let mut t = limit.unwrap_or(3.0);
        if list_asked {
            t += 1.5;
        }
        if cloud {
            // ~4 characters a second of speech, ~4 ms a character
            t += ((seconds - 50.0).max(0.0) * 4.0 * 0.004).min(1.5);
        }
        match polish {
            // counted from the words, as the request's own limit is
            Some(p) if p > t => Hurry { type_at: p, grace: p + 0.5 },
            _ => Hurry { type_at: t, grace: t.min(1.0) },
        }
    }

    /// The text is typed now: `since_stop`, and `words_in` seconds since the last of the words came.
    pub fn due(&self, since_stop: f64, words_in: f64) -> bool {
        since_stop >= self.type_at && words_in >= self.grace
    }

    /// How much longer polish may take, from now (0: it is time).
    pub fn left(&self, since_stop: f64, words_in: f64) -> f64 {
        (self.type_at - since_stop).max(self.grace - words_in).max(0.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn fixture() -> Value {
        let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../tests/fixtures/dictation_hurry.json");
        serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap()
    }

    #[test]
    fn the_limits_are_the_macs() {
        for c in fixture()["limits"].as_array().unwrap() {
            let h = Hurry::new(c["limit"].as_f64(), c["list_asked"] == true, c["cloud"] == true, c["seconds"].as_f64().unwrap(), c["polish"].as_f64());
            assert!((h.type_at - c["type"].as_f64().unwrap()).abs() < 1e-9, "{}: {}", c["case"], h.type_at);
        }
    }

    #[test]
    fn what_is_there_is_typed_in_time() {
        for c in fixture()["waits"].as_array().unwrap() {
            let h = Hurry::new(c["limit"].as_f64(), false, false, 10.0, c["polish"].as_f64());
            let Some(words) = c["words_in"].as_f64() else { continue }; // no words: the engine isn't asking yet
            let t = c["t"].as_f64().unwrap();
            assert_eq!(h.due(t, words), c["want"] == "type", "{}", c["case"]);
            assert_eq!(h.left(t, words) == 0.0, h.due(t, words), "{}", c["case"]);
        }
    }
}
