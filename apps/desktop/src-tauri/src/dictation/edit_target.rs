//! Voice edit (docs/design/voice-edit.md): which text a spoken instruction is about, and what stays true of it once the
//! answer is written (the Mac's BlurtCore `DictationEditTarget`). Positions are UTF-16 units, as UI Automation's text, the
//! engine's AT-SPI reads (converted there) and the answer of polish.py's `edit` count them. Pure: tests below.

use unicode_segmentation::{GraphemeCursor, UnicodeSegmentation};

/// what is sent of the text before the cursor, and of a selection (voice_edit.py TARGET_MAX)
pub const BEFORE_MAX: usize = 2000;
pub const SELECTION_MAX: usize = 6000;
const CONTEXT_MAX: usize = 300;
/// A terminal's last dictation is taken back with Backspace, one press a character: no longer than this, and on one line (a
/// paste over several lines is one "[Pasted text]" block in Claude Code and Codex).
pub const TYPED_MAX: usize = 400;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Kind {
    Selection,
    #[default]
    BeforeCursor,
    LastInsertion,
}

impl Kind {
    /// polish.py's `kind`
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Selection => "selection",
            Kind::BeforeCursor => "beforeCursor",
            Kind::LastInsertion => "lastInsertion",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct Target {
    pub kind: Kind,
    /// where it starts in the field (a target from the clipboard or a terminal starts at 0)
    pub start: usize,
    pub text: String,
    pub before: String,
    pub after: String,
    /// the last dictation, when the target ends with it and is more than it
    pub just_said: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Found {
    Target(Target),
    Blank,
    TooLong,
}

pub fn units(s: &str) -> usize {
    s.encode_utf16().count()
}

/// How many of a field's own characters `n` units of its text are: `read(count)` is how many units that many characters hold. Started from
/// `n` and moved by what is missing; None: no count gives `n` (inside an emoji).
#[cfg(any(windows, test))]
pub fn settle(n: usize, read: impl Fn(i32) -> Option<usize>) -> Option<i32> {
    let mut count = n as i32;
    for _ in 0..12 {
        let got = read(count)?;
        if got == n {
            return Some(count);
        }
        count = (count + n as i32 - got as i32).max(0);
    }
    None
}

/// The byte where UTF-16 unit `i` of `s` starts; inside a surrogate pair, where its character starts.
fn byte_at(s: &str, i: usize) -> usize {
    let mut u = 0;
    for (b, c) in s.char_indices() {
        if u + c.len_utf16() > i {
            return b;
        }
        u += c.len_utf16();
    }
    s.len()
}

/// `s[start..end]` in UTF-16 units; None past its end or inside a surrogate pair.
pub fn slice(s: &str, start: usize, end: usize) -> Option<&str> {
    if start > end || end > units(s) {
        return None;
    }
    let (a, b) = (byte_at(s, start), byte_at(s, end));
    (units(&s[..a]) == start && units(&s[a..b]) == end - start).then(|| &s[a..b])
}

/// The last place at or before byte `b` that isn't inside a character as a person sees one.
fn boundary(s: &str, b: usize) -> usize {
    if b == 0 || b >= s.len() {
        return b.min(s.len());
    }
    let mut c = GraphemeCursor::new(b, s.len(), true);
    if c.is_boundary(s, 0).unwrap_or(true) {
        return b;
    }
    c.prev_boundary(s, 0).ok().flatten().unwrap_or(0)
}

fn head(s: &str, at: usize) -> String {
    let from = byte_at(s, units(&s[..at]).saturating_sub(CONTEXT_MAX));
    s[boundary(s, from)..at].to_string()
}

fn tail(s: &str, at: usize) -> String {
    let to = byte_at(s, units(&s[..at]) + CONTEXT_MAX);
    s[at..boundary(s, to).max(at)].to_string()
}

fn newline(c: char) -> bool {
    matches!(c, '\n' | '\r' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}')
}

fn blank(s: &str) -> bool {
    s.trim().is_empty()
}

/// The selection, else the text before the cursor; with the cursor inside a line, not right after the last dictation, the
/// rest of that line too.
pub fn find(text: &str, sel_start: usize, sel_len: usize, last_typed: Option<&str>) -> Found {
    let (lo, hi) = (byte_at(text, sel_start), byte_at(text, sel_start.saturating_add(sel_len)));
    if hi > lo {
        let t = &text[lo..hi];
        if blank(t) {
            return Found::Blank;
        }
        if units(t) > SELECTION_MAX {
            return Found::TooLong;
        }
        return Found::Target(Target {
            kind: Kind::Selection,
            start: units(&text[..lo]),
            text: t.to_string(),
            before: head(text, lo),
            after: tail(text, hi),
            just_said: String::new(),
        });
    }
    let said = last_typed.filter(|s| !blank(s));
    let resting = said.is_some_and(|s| text[..lo].ends_with(s));
    let mut end = lo;
    if !resting {
        let line = text[lo..].find(newline).map_or(text.len(), |i| lo + i);
        if units(&text[lo..line]) <= BEFORE_MAX {
            end = line;
        }
    }
    let start = boundary(text, byte_at(text, units(&text[..lo]).saturating_sub(BEFORE_MAX)));
    let t = &text[start..end];
    if blank(t) {
        return Found::Blank;
    }
    Found::Target(Target {
        kind: Kind::BeforeCursor,
        start: units(&text[..start]),
        text: t.to_string(),
        before: head(text, start),
        after: tail(text, end),
        just_said: said.filter(|s| resting && *s != t).unwrap_or_default().to_string(),
    })
}

/// The last dictation after an edit of a target that ended with it: what it reads now; None once the change (starting at
/// `start` of the target) reached outside it.
pub fn just_said(t: &Target, start: usize, result: &str) -> Option<String> {
    let said = if t.kind == Kind::LastInsertion { &t.text } else { &t.just_said };
    if said.is_empty() {
        return None;
    }
    let from = units(&t.text).checked_sub(units(said))?;
    if start < from || units(result) <= from {
        return None;
    }
    slice(result, from, units(result)).map(str::to_string)
}

/// Taking `text` back by Backspace is safe: one line, not long, and every character one press whoever counts them (an emoji
/// made of several isn't).
pub fn can_retype(text: &str) -> bool {
    let mut n = 0;
    for g in text.graphemes(true) {
        n += 1;
        if n > TYPED_MAX || g.chars().count() != 1 || g.contains(newline) {
            return false;
        }
    }
    n > 0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(text: &str, start: usize, len: usize, last: Option<&str>) -> Target {
        match find(text, start, len, last) {
            Found::Target(t) => t,
            f => panic!("{f:?}"),
        }
    }

    #[test]
    fn a_fields_own_count_settles() {
        // Edge, 2026-12-11: units of text for each count, with an emoji at 10, a bullet at 22 and at 29
        let page = |c: i32| Some((c + (c >= 11) as i32 - (c >= 22) as i32 - (c >= 29) as i32).min(45) as usize);
        for n in (0..=45).filter(|n| *n != 11) {
            assert_eq!(settle(n, page).and_then(page), Some(n), "{n}");
        }
        assert_eq!(settle(11, page), None);
        assert_eq!(settle(3, |_| None), None);
    }

    #[test]
    fn the_selection_wins() {
        let t = target("one two three", 4, 3, Some("one two three"));
        assert_eq!((t.kind, t.start, t.text.as_str()), (Kind::Selection, 4, "two"));
        assert_eq!((t.before.as_str(), t.after.as_str(), t.just_said.as_str()), ("one ", " three", ""));
    }

    #[test]
    fn before_the_cursor_with_the_last_dictation_marked() {
        let t = target("Hi Tom. See you at three.\nBye", 25, 0, Some("See you at three."));
        assert_eq!((t.kind, t.start, t.text.as_str()), (Kind::BeforeCursor, 0, "Hi Tom. See you at three."));
        assert_eq!((t.just_said.as_str(), t.after.as_str()), ("See you at three.", "\nBye"));
        // all of it is the last dictation: nothing to mark
        assert_eq!(target("你好", 2, 0, Some("你好")).just_said, "");
    }

    #[test]
    fn the_rest_of_a_line_the_cursor_is_inside() {
        assert_eq!(target("first line\nsecond line\nthird", 17, 0, None).text, "first line\nsecond line");
        assert_eq!(target("first line\r\nsecond line\r\nthird", 18, 0, None).text, "first line\r\nsecond line");
        // right after the last dictation the line stops there
        assert_eq!(target("said this and more", 9, 0, Some("said this")).text, "said this");
        assert_eq!(target("typed at the very start", 0, 0, None).text, "typed at the very start");
    }

    #[test]
    fn blank_and_too_long() {
        assert_eq!(find(" \n ", 2, 0, None), Found::Blank);
        assert_eq!(find("", 9, 4, None), Found::Blank);
        let long = "a".repeat(6001);
        assert_eq!(find(&long, 0, 6001, None), Found::TooLong);
        let t = target(&long, 6001, 0, None);
        assert_eq!((t.start, units(&t.text)), (4001, 2000));
    }

    #[test]
    fn a_character_is_never_cut() {
        let s = format!("x{}", "\u{1F425}".repeat(1200));
        let t = target(&s, units(&s), 0, None);
        assert_eq!(slice(&s, t.start, units(&s)), Some(t.text.as_str()));
        assert!(t.text.chars().all(|c| c == '\u{1F425}'));
        assert!(t.before.ends_with('\u{1F425}'));
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}".repeat(400); // 8 units each: the cut falls inside one
        let t = target(&family, units(&family), 0, None);
        assert!(t.text.starts_with('\u{1F468}') && units(&t.text).is_multiple_of(8));
        assert_eq!(slice("a\u{1F425}b", 2, 3), None, "half a character");
        assert_eq!(slice("a\u{1F425}b", 1, 3), Some("\u{1F425}"));
        assert_eq!(slice("ab", 1, 3), None);
    }

    #[test]
    fn the_last_dictation_is_followed_through_an_edit() {
        let t = target("Hi Tom. See you at three.", 25, 0, Some("See you at three."));
        assert_eq!(just_said(&t, 19, "Hi Tom. See you at four.").as_deref(), Some("See you at four."));
        assert_eq!(just_said(&t, 3, "Hi Ann. See you at three."), None, "the change was before it");
        let typed = Target { kind: Kind::LastInsertion, text: "你好".into(), ..Target::default() };
        assert_eq!(just_said(&typed, 0, "您好").as_deref(), Some("您好"));
        assert_eq!(just_said(&typed, 0, ""), None);
    }

    #[test]
    fn what_backspace_can_take_back() {
        assert!(can_retype("把阿灵改成阿玲。"));
        assert!(!can_retype("two\nlines"));
        assert!(!can_retype("a \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"));
        assert!(can_retype(&"a".repeat(400)));
        assert!(!can_retype(&"a".repeat(401)));
        assert!(!can_retype(""));
    }
}
