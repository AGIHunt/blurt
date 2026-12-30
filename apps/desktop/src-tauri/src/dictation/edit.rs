//! Voice edit (docs/design/voice-edit.md; the Mac's DictationEdit.swift): say what to change, and the text in the field
//! changes. This is what can be decided without a keyboard, a screen or the model: the key's rule, where the text is,
//! what the model's answer is worth, and whether the text is still what it was. The take, the island and the phone are
//! engine.rs's (engine/edit.rs); reading the field and pressing keys insert_win.rs's and insert_linux.rs's. Tests below.

use std::sync::atomic::{AtomicU64, Ordering::SeqCst};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde_json::Value;
use unicode_segmentation::UnicodeSegmentation;

use super::edit_target::{self as target, can_retype, find, slice, units, Found, Kind, Target};

// ------------------------------------------------------------------ what came since

/// Keys and clicks so far, the user's and the phone's. What a field that can't be read holds is only known while this
/// stands still: each record below keeps the count it was made at.
static TOUCHES: AtomicU64 = AtomicU64::new(0);
static LAST_CLICK: Mutex<Option<Instant>> = Mutex::new(None);
static CLICKS: AtomicU64 = AtomicU64::new(0);

/// Clicks so far (heard only while somebody wants them: `keys::watch_clicks`).
pub fn clicks() -> u64 {
    CLICKS.load(SeqCst)
}

pub fn touches() -> u64 {
    TOUCHES.load(SeqCst)
}

/// A key went down, or the phone typed or clicked.
pub fn touch() {
    TOUCHES.fetch_add(1, SeqCst);
}

/// A mouse button went down somewhere.
pub fn click() {
    *LAST_CLICK.lock().unwrap() = Some(Instant::now());
    CLICKS.fetch_add(1, SeqCst);
    touch();
}

/// The last thing that came was a click.
pub fn just_clicked() -> bool {
    LAST_CLICK.lock().unwrap().is_some_and(|t| t.elapsed() < Duration::from_millis(400))
}

/// The last click was on the island's own button: not one into the app in front. Linux only (Wayland doesn't say where a
/// click lands; Windows' mouse hook leaves the island's out itself).
pub fn forgive_click() {
    if LAST_CLICK.lock().unwrap().take().is_some_and(|t| t.elapsed() < Duration::from_millis(1500)) {
        TOUCHES.fetch_sub(1, SeqCst);
    }
}

// ------------------------------------------------------------------ the key

/// A key held this long before it comes up was held to talk.
pub const HOLD: f64 = 0.3;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Listening {
    No,
    Dictation,
    Edit,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyDo {
    Nothing,
    Start,
    Finish,
}

/// The edit key, here or on the phone: tap to start and tap to finish, or hold it and let go.
#[derive(Default)]
pub struct EditKey {
    down_at: Option<Instant>,
}

impl EditKey {
    /// `working`: an edit's answer is still on its way.
    pub fn down(&mut self, at: Instant, listening: Listening, working: bool) -> KeyDo {
        self.down_at = None;
        match listening {
            Listening::Edit => KeyDo::Finish,
            Listening::Dictation => KeyDo::Nothing, // it keeps its words
            Listening::No if working => KeyDo::Nothing,
            Listening::No => {
                self.down_at = Some(at);
                KeyDo::Start
            }
        }
    }

    pub fn up(&mut self, at: Instant, listening: Listening) -> KeyDo {
        match self.down_at.take() {
            Some(t) if listening == Listening::Edit && at.saturating_duration_since(t).as_secs_f64() >= HOLD => KeyDo::Finish,
            _ => KeyDo::Nothing,
        }
    }
}

// ------------------------------------------------------------------ the button beside a dictation's words

/// 修改 beside the words that just went in, by what `app.dictation_tips` counts: whoever has used the key three times knows it, and whoever
/// let the button pass twenty times in a row doesn't want it (a click on it starts that count again).
pub fn offers(key_used: i64, let_pass: i64) -> bool {
    key_used < 3 && let_pass < 20
}

// ------------------------------------------------------------------ Enter and Esc over a rewrite

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kept {
    /// the app's
    No,
    /// ours, and nothing more: a repeat, the release
    Yes,
    Apply,
    Discard,
}

/// Enter writes a rewrite that is shown and Esc drops it, for as long as nothing else is typed or clicked and the same window is in front:
/// the eye is on the preview, and an Enter that went to the chat behind it would send the old text. Only where a key can be kept from the
/// app (keys_win.rs): the hook asks this about every key.
#[derive(Default)]
pub struct PreviewKeys {
    /// the window in front, and `touches`, when they were taken
    held: Option<(isize, u64)>,
    /// a key whose press was ours, and when it was last heard of
    down: Option<(u32, u32)>,
}

impl PreviewKeys {
    const RETURN: u32 = 0x0D;
    const ESCAPE: u32 = 0x1B;
    /// a key held down repeats within a second; later it is a press of its own (its release went to the lock screen)
    const REPEAT_MS: u32 = 1200;

    pub const fn new() -> PreviewKeys {
        PreviewKeys { held: None, down: None }
    }

    pub fn hold(&mut self, front: isize, touches: u64) {
        self.held = Some((front, touches));
    }

    pub fn release(&mut self) {
        self.held = None;
    }

    pub fn holds(&self, front: isize, touches: u64) -> bool {
        self.held == Some((front, touches))
    }

    /// `alone`: no modifier is held. `at`: the event's time in ms.
    pub fn key(&mut self, code: u32, down: bool, alone: bool, at: u32, front: isize, touches: u64) -> Kept {
        if let Some((_, t)) = self.down.filter(|(c, _)| *c == code) {
            if !down {
                self.down = None;
                return Kept::Yes;
            }
            if at.wrapping_sub(t) < Self::REPEAT_MS {
                self.down = Some((code, at));
                return Kept::Yes;
            }
            self.down = None;
        }
        if !down || self.held.is_none() || matches!(code, 0x10..=0x12 | 0x14 | 0x5B | 0x5C | 0xA0..=0xA5) {
            return Kept::No;
        }
        // any other key ends it too: the user went on to something else
        let ours = self.holds(front, touches) && alone;
        self.held = None;
        let what = match code {
            Self::RETURN if ours => Kept::Apply,
            Self::ESCAPE if ours => Kept::Discard,
            _ => return Kept::No,
        };
        self.down = Some((code, at));
        what
    }
}

// ------------------------------------------------------------------ where the text is

/// What dictation put in last, for "the sentence I just said".
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Typed {
    pub text: String,
    /// what the dictations right before it put in, with nothing typed in between: "several takes, then one edit", also in a terminal
    pub earlier: String,
    /// the window it went into (`front_key`)
    pub front: String,
    /// `touches` when it went in
    pub touches: u64,
    /// it is known to be there, at the cursor: a paste that went nowhere must not cost what was typed before it
    pub landed: bool,
}

impl Typed {
    /// It went in right after `before`: the same window, and no key or click between the two.
    pub fn after(mut self, before: Option<&Typed>) -> Typed {
        if let Some(b) = before.filter(|b| self.landed && b.landed && b.front == self.front && b.touches == self.touches) {
            self.earlier = format!("{}{}", b.earlier, b.text);
        }
        self
    }

    /// Everything an edit in a place that can't be read may take back: the run of dictations while Backspace is safe over all of it, else
    /// the last one.
    pub fn reads(&self) -> String {
        let all = format!("{}{}", self.earlier, self.text);
        if can_retype(&all) { all } else { self.text.clone() }
    }

    /// It can be taken back: the same window in front, nothing typed or clicked since, and a listener that would know.
    pub fn usable(&self, front: &str, hears: bool) -> bool {
        hears && self.landed && self.front == front && self.touches == touches() && can_retype(&self.text)
    }
}

/// A terminal's screen shows `text`, however the terminal, or the box a program draws there, broke it over lines.
pub fn shows(screen: &str, text: &str) -> bool {
    let bare = |s: &str| s.chars().filter(|c| !c.is_whitespace() && !('\u{2500}'..='\u{259f}').contains(c)).collect::<String>();
    let t = bare(text);
    !t.is_empty() && bare(screen).contains(&t)
}

/// The focus, as the platform reads it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Focus {
    /// a text field, its text and its selection read (UTF-16 units)
    Field { text: String, sel_start: usize, sel_len: usize },
    /// something that may be a text field and can't be read (WeChat's box). `all`: copying everything in it is worth trying
    /// (not where there is text that can't be read whole: a long document)
    Hidden { all: bool },
    /// a password field, not a text field, or a focus this platform can't vouch for
    Closed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Place {
    /// a field that is read: its span is selected and pasted over
    Field,
    /// the last dictation, at the cursor: Backspace and paste
    Typed,
    /// the text is selected (by the user, or by Ctrl+A: `all`) in a field that can't be read
    Selected { all: bool },
}

/// How a selection is copied. Ctrl+C stops the program running in a terminal, so it is sent only to apps known not to be
/// one; Ctrl+Insert copies in the same text boxes and interrupts nothing.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Copy {
    CtrlC,
    CtrlInsert,
}

/// A key of ours, beyond dictation's paste and Return.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Press {
    Copy(Copy),
    SelectAll,
    Undo,
    /// the cursor to the end of what is selected
    Right,
    Back(usize),
}

pub struct Scene<'a> {
    pub terminal: bool,
    /// a code editor: nothing selected, it copies the whole line — that can't be told from a selection
    pub code: bool,
    /// a chat, mail or notes app: known, and not a terminal
    pub known: bool,
    /// keys can be pressed in the window in front
    pub keys: bool,
    pub focus: Focus,
    /// the last dictation when it is `usable`, when it went into this window, and whether there is one at all
    pub typed: Option<&'a Typed>,
    pub said: Option<&'a str>,
    pub dictated: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Where {
    At(Place, Target),
    /// copy what is selected; nothing is: everything, when `all` is in it
    Copy { how: Copy, all: Option<String> },
    /// a line of `dictation.edit.*`
    No(&'static str),
}

fn last_insertion(t: &Typed) -> Target {
    let text = t.reads();
    if text == t.text {
        return Target { kind: Kind::LastInsertion, text, ..Target::default() };
    }
    Target { kind: Kind::BeforeCursor, text, just_said: t.text.clone(), ..Target::default() }
}

/// The rules of docs/design/voice-edit.md §Fields that can't be read.
pub fn locate(s: &Scene) -> Where {
    let typed_or = |why: &'static str| match s.typed {
        Some(t) if s.keys => Where::At(Place::Typed, last_insertion(t)),
        _ => Where::No(why),
    };
    if s.terminal {
        return typed_or("terminal"); // a selection there is never read: "select it first" was no help
    }
    match &s.focus {
        Focus::Field { text, sel_start, sel_len } => match find(text, *sel_start, *sel_len, s.said) {
            Found::Target(t) => Where::At(Place::Field, t),
            Found::TooLong => Where::No("too_long"),
            // reads blank though words just went in (a terminal inside an editor): those words
            Found::Blank => typed_or("nothing_here"),
        },
        Focus::Hidden { all } if s.keys && !s.code => Where::Copy {
            how: if s.known { Copy::CtrlC } else { Copy::CtrlInsert },
            all: s.said.filter(|t| *all && s.known && !t.trim().is_empty()).map(str::to_string),
        },
        Focus::Hidden { .. } | Focus::Closed => typed_or("unsupported"),
    }
}

/// `Where::Copy`, answered: what was copied, and whether that was everything.
pub fn copied(got: Option<(String, bool)>, s: &Scene) -> Where {
    let Some((text, all)) = got.filter(|(t, _)| !t.trim().is_empty()) else {
        return match s.typed {
            Some(t) => Where::At(Place::Typed, last_insertion(t)),
            None => Where::No("unreadable"),
        };
    };
    if units(&text) > target::SELECTION_MAX {
        return Where::No("too_long");
    }
    let just_said = s.said.filter(|t| all && *t != text && text.ends_with(t)).unwrap_or_default().to_string();
    let kind = if all { Kind::BeforeCursor } else { Kind::Selection };
    Where::At(Place::Selected { all }, Target { kind, text, just_said, ..Target::default() })
}

/// Known at the key-down already: there is nothing here to change (said then, not after the user has spoken).
pub fn nothing_here(s: &Scene) -> bool {
    if s.typed.is_some() {
        return false;
    }
    match &s.focus {
        _ if s.terminal => !s.dictated,
        Focus::Field { text, sel_start, sel_len } => find(text, *sel_start, *sel_len, None) == Found::Blank,
        _ => false,
    }
}

// ------------------------------------------------------------------ the answer

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
    pub old: String,
    pub new: String,
}

/// What to write: `text` over `start..end` of the target (UTF-16 units).
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct Answer {
    pub rewrite: bool,
    pub start: usize,
    pub end: usize,
    pub text: String,
    /// the whole target afterwards
    pub result: String,
    pub changes: Vec<Change>,
    /// the first of them, cut to fit a line
    pub brief: Vec<Change>,
    pub remember: Vec<String>,
}

/// Why nothing was changed: the line (`dictation.edit.<why>`), and whether Settings → Speech services helps. `no_change` isn't
/// a failure.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Fail {
    pub why: &'static str,
    pub settings: bool,
}

pub fn fail(why: &'static str) -> Fail {
    Fail { why, settings: false }
}

/// One way to write a line break for the model ("\n"), whatever the field's own is: an Edit control's "\r\n" or a
/// RichEdit's "\r" would never be found again in an answer.
pub fn plain_lines(s: &str) -> String {
    s.replace("\r\n", "\n").replace('\r', "\n")
}

/// UTF-16 unit `at` of `plain_lines(raw)`, in `raw`.
fn raw_at(raw: &str, at: usize) -> usize {
    let (mut plain, mut i) = (0, 0);
    let mut cs = raw.chars().peekable();
    while plain < at {
        let Some(c) = cs.next() else { break };
        plain += c.len_utf16();
        i += c.len_utf16();
        if c == '\r' && cs.peek() == Some(&'\n') {
            cs.next();
            i += 1;
        }
    }
    i
}

fn changes(v: &Value) -> Vec<Change> {
    let s = |c: &Value, k: &str| c[k].as_str().unwrap_or("").to_string();
    v.as_array().into_iter().flatten().map(|c| Change { old: s(c, "old"), new: s(c, "new") }).collect()
}

/// polish.py's `edit` answer about `target` (sent as `plain_lines`), checked: a span that isn't in the target, or a result
/// that isn't the target with that span replaced, is never written.
pub fn answer(r: Option<&Value>, target: &str) -> Result<Answer, Fail> {
    let r = r.ok_or(fail("no_answer"))?;
    if r["ok"] != Value::Bool(true) {
        return Err(match r["code"].as_str() {
            Some("cloud_network") => fail("offline"),
            Some("cloud_timeout") => fail("no_answer"),
            Some("cloud_auth" | "cloud_config") => Fail { why: "key", settings: true },
            Some("cloud_rate_limited") => Fail { why: "quota", settings: true },
            _ => fail("failed"),
        });
    }
    let kind = r["kind"].as_str().unwrap_or("none");
    if kind == "none" {
        return Err(fail(match r["reason"].as_str() {
            Some("no_change") => "no_change",
            Some("not_found") => "not_found",
            Some("too_long") => "too_long",
            _ => "failed",
        }));
    }
    let read = || -> Option<Answer> {
        let plain = plain_lines(target);
        let (a, b) = (usize::try_from(r["start"].as_u64()?).ok()?, usize::try_from(r["end"].as_u64()?).ok()?);
        let text = r["text"].as_str()?;
        let whole = |t: &str, a: usize, b: usize, new: &str| Some(format!("{}{new}{}", slice(t, 0, a)?, slice(t, b, units(t))?));
        slice(&plain, a, b)?;
        if whole(&plain, a, b, text)? != r["result"].as_str()? {
            return None;
        }
        // back in the field's own line breaks; "\r\n" pastes as one into a field that keeps "\r"
        let text = if target.contains('\r') { plain_lines(text).replace('\n', "\r\n") } else { text.to_string() };
        let (start, end) = (raw_at(target, a), raw_at(target, b));
        Some(Answer {
            rewrite: kind == "rewrite",
            start,
            end,
            result: whole(target, start, end, &text)?,
            text,
            changes: changes(&r["changes"]),
            brief: changes(&r["brief"]),
            remember: r["remember"].as_array().into_iter().flatten().filter_map(|w| w.as_str().map(String::from)).collect(),
        })
    };
    read().ok_or(fail("failed"))
}

impl Answer {
    /// The names the instruction spelled out, each with what it replaced: learned as the user's own fix is.
    pub fn fixes(&self) -> Vec<(String, String)> {
        self.remember
            .iter()
            .filter_map(|term| {
                let c = self.changes.iter().find(|c| c.new.contains(term.as_str()))?;
                (!c.old.is_empty()).then(|| (c.old.clone(), term.clone()))
            })
            .collect()
    }

    /// "3 changes"
    pub fn count(&self) -> usize {
        self.changes.len().max(1)
    }

    /// The change the line names. None: there is none to name (a rewrite): “Applied”.
    pub fn named(&self) -> Option<&Change> {
        self.brief.first().filter(|_| !self.rewrite)
    }

    /// “三点 → 四点” for the phone, when that is all that changed: a word in place of another needs no language of its own (the phone may
    /// speak another).
    pub fn swapped(&self) -> Option<String> {
        let c = self.named().filter(|c| self.count() == 1 && !c.old.is_empty() && !c.new.is_empty())?;
        Some(format!("{} → {}", c.old, c.new))
    }
}

// ------------------------------------------------------------------ one edit, from its target to Undo

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Edit {
    pub id: String,
    pub phone: bool,
    /// the window it is in
    pub front: String,
    pub place: Place,
    pub target: Target,
    pub answer: Answer,
    /// `touches` when this edit last saw the text (fields that can't be read)
    pub touches: u64,
    /// what the field shows in the span once it is written (a field may keep its own line breaks)
    pub shown: String,
}

impl Edit {
    pub fn old(&self) -> &str {
        slice(&self.target.text, self.answer.start, self.answer.end).unwrap_or("")
    }

    /// the span's place in the field
    pub fn start(&self) -> usize {
        self.target.start + self.answer.start
    }

    pub fn untouched(&self, front: &str) -> bool {
        self.touches == touches() && self.front == front
    }

    /// Before the write: the whole target is still where it was.
    pub fn stands(&self, now: &str) -> bool {
        holds(now, self.target.start, &self.target.text)
    }
}

/// `text` is at UTF-16 unit `start` of `now`.
pub fn holds(now: &str, start: usize, text: &str) -> bool {
    slice(now, start, start + units(text)) == Some(text)
}

/// What a span of `was` units at `start` reads now, the rest of the field being what it was. None: the rest changed too.
pub fn shown(before: &str, now: &str, start: usize, was: usize) -> Option<String> {
    let tail = slice(before, start + was, units(before))?;
    if slice(now, 0, start)? != slice(before, 0, start)? || !now.ends_with(tail) {
        return None;
    }
    slice(now, start, units(now).checked_sub(units(tail))?).map(str::to_string)
}

/// The last dictation made into `new`: how many characters go, and what is typed after them — only from the first character
/// that changes, the rest stays as it is on the line. None: not here — a line break pasted into a terminal may run what is
/// before it.
pub fn retype(old: &str, new: &str) -> Option<(usize, String)> {
    if !can_retype(old) {
        return None;
    }
    let keep: usize = old.graphemes(true).zip(new.graphemes(true)).take_while(|(a, b)| a == b).map(|(a, _)| a.len()).sum();
    let typing = &new[keep..];
    (!typing.contains(['\n', '\r'])).then(|| (old[keep..].chars().count(), typing.to_string()))
}

/// The line's leading mark.
pub fn mark(why: &str) -> Option<&'static str> {
    match why {
        "changes" | "undone" => Some("check"),
        "copied" => Some("copy"),
        "no_change" | "preview" => Some("pencil"),
        _ => Some("warning"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn scene(focus: Focus) -> Scene<'static> {
        Scene { terminal: false, code: false, known: false, keys: true, focus, typed: None, said: None, dictated: false }
    }
    fn typed(text: &str) -> Typed {
        Typed { text: text.into(), earlier: String::new(), front: "1:0".into(), touches: 0, landed: true }
    }
    fn field(text: &str) -> Focus {
        Focus::Field { text: text.into(), sel_start: units(text), sel_len: 0 }
    }

    #[test]
    fn tapped_or_held() {
        let t = Instant::now();
        let ms = |n| t + Duration::from_millis(n);
        let mut k = EditKey::default();
        // a tap starts, its release means nothing, the next tap finishes
        assert_eq!(k.down(ms(0), Listening::No, false), KeyDo::Start);
        assert_eq!(k.up(ms(120), Listening::Edit), KeyDo::Nothing);
        assert_eq!(k.down(ms(3000), Listening::Edit, false), KeyDo::Finish);
        assert_eq!(k.up(ms(3500), Listening::No), KeyDo::Nothing);
        // held: letting go finishes
        assert_eq!(k.down(ms(5000), Listening::No, false), KeyDo::Start);
        assert_eq!(k.up(ms(5300), Listening::Edit), KeyDo::Finish);
        // a dictation listening keeps its words, held or not; an edit on its way isn't joined by another
        assert_eq!(k.down(ms(7000), Listening::Dictation, false), KeyDo::Nothing);
        assert_eq!(k.up(ms(9000), Listening::Dictation), KeyDo::Nothing);
        assert_eq!(k.down(ms(9500), Listening::No, true), KeyDo::Nothing);
        // the take it started ended meanwhile (Esc): its release ends nothing else
        assert_eq!(k.down(ms(10_000), Listening::No, false), KeyDo::Start);
        assert_eq!(k.up(ms(12_000), Listening::Dictation), KeyDo::Nothing);
    }

    #[test]
    fn a_readable_field() {
        let Where::At(Place::Field, t) = locate(&Scene { said: Some("See you."), ..scene(field("Hi Tom. See you.")) }) else { panic!() };
        assert_eq!((t.text.as_str(), t.just_said.as_str()), ("Hi Tom. See you.", "See you."));
        assert_eq!(locate(&scene(field(" \n"))), Where::No("nothing_here"));
        // a terminal inside an editor reads blank though words just went in
        let t = typed("git status");
        let s = Scene { typed: Some(&t), said: Some("git status"), dictated: true, ..scene(field("")) };
        assert!(matches!(locate(&s), Where::At(Place::Typed, t) if t.text == "git status" && t.kind == Kind::LastInsertion));
        let long = Focus::Field { text: "a".repeat(6001), sel_start: 0, sel_len: 6001 };
        assert_eq!(locate(&scene(long)), Where::No("too_long"));
    }

    #[test]
    fn a_terminal_never_gets_a_copy() {
        for focus in [field("$ ls"), Focus::Hidden { all: true }, Focus::Closed] {
            let t = Scene { terminal: true, ..scene(focus.clone()) };
            assert_eq!(locate(&t), Where::No("terminal"));
            assert!(nothing_here(&t));
            let t = Scene { terminal: true, dictated: true, said: Some("ls"), ..scene(focus.clone()) };
            assert_eq!(locate(&t), Where::No("terminal"), "something was typed since");
            assert!(!nothing_here(&t));
            let ls = typed("ls");
            let t = Scene { terminal: true, dictated: true, typed: Some(&ls), ..scene(focus) };
            assert!(matches!(locate(&t), Where::At(Place::Typed, _)));
        }
    }

    #[test]
    fn fields_that_cant_be_read() {
        let hidden = || scene(Focus::Hidden { all: true });
        // a chat app: Ctrl+C, then everything when the last dictation may be in it
        let s = Scene { known: true, said: Some("你好"), ..hidden() };
        assert_eq!(locate(&s), Where::Copy { how: Copy::CtrlC, all: Some("你好".into()) });
        // an unknown app may be a terminal: never Ctrl+C, never Ctrl+A
        assert_eq!(locate(&Scene { said: Some("你好"), ..hidden() }), Where::Copy { how: Copy::CtrlInsert, all: None });
        // a long document: only what the user selected
        let s = Scene { known: true, said: Some("你好"), ..scene(Focus::Hidden { all: false }) };
        assert_eq!(locate(&s), Where::Copy { how: Copy::CtrlC, all: None });
        // a code editor copies the whole line with nothing selected
        assert_eq!(locate(&Scene { code: true, ..hidden() }), Where::No("unsupported"));
        assert_eq!(locate(&Scene { keys: false, ..hidden() }), Where::No("unsupported"));
        assert_eq!(locate(&scene(Focus::Closed)), Where::No("unsupported"));
        assert!(!nothing_here(&hidden()));
        assert!(nothing_here(&scene(field(""))));
    }

    #[test]
    fn what_was_copied() {
        let s = Scene { said: Some("明天见。"), ..scene(Focus::Hidden { all: true }) };
        assert!(matches!(copied(Some(("选中的".into(), false)), &s), Where::At(Place::Selected { all: false }, t)
            if t.kind == Kind::Selection && t.just_said.is_empty()));
        assert!(matches!(copied(Some(("你好。明天见。".into(), true)), &s), Where::At(Place::Selected { all: true }, t)
            if t.kind == Kind::BeforeCursor && t.just_said == "明天见。"));
        assert_eq!(copied(Some(("a".repeat(6001), false)), &s), Where::No("too_long"));
        assert_eq!(copied(None, &s), Where::No("unreadable"));
        let t = typed("明天见。");
        let s = Scene { typed: Some(&t), ..s };
        assert!(matches!(copied(None, &s), Where::At(Place::Typed, _)));
    }

    #[test]
    fn an_answer_that_fits() {
        let r = json!({"ok": true, "kind": "replace", "start": 2, "end": 4, "text": "阿玲", "result": "我是阿玲。",
                       "changes": [{"old": "阿灵", "new": "阿玲"}], "remember": ["阿玲", "别的"]});
        let a = answer(Some(&r), "我是阿灵。").unwrap();
        assert_eq!((a.start, a.end, a.text.as_str(), a.count()), (2, 4, "阿玲", 1));
        assert_eq!(a.fixes(), vec![("阿灵".to_string(), "阿玲".to_string())]);
        // positions count UTF-16: an emoji is two
        let r = json!({"ok": true, "kind": "replace", "start": 2, "end": 3, "text": "b", "result": "\u{1F425}b"});
        assert_eq!(answer(Some(&r), "\u{1F425}a").unwrap().start, 2);
    }

    #[test]
    fn an_answer_that_doesnt_fit_is_never_written() {
        let ok = json!({"ok": true, "kind": "replace", "start": 0, "end": 1, "text": "b", "result": "b"});
        assert!(answer(Some(&ok), "a").is_ok());
        for (k, v) in [("end", json!(2)), ("start", json!(1)), ("start", json!(-1)), ("result", json!("c")), ("text", Value::Null), ("kind", json!("none"))] {
            let mut r = ok.clone();
            r[k] = v;
            assert_eq!(answer(Some(&r), "a"), Err(fail("failed")), "{r}");
        }
        // half an emoji
        let r = json!({"ok": true, "kind": "replace", "start": 1, "end": 2, "text": "b", "result": "b"});
        assert_eq!(answer(Some(&r), "\u{1F425}"), Err(fail("failed")));
    }

    #[test]
    fn the_fields_own_line_breaks() {
        // sent as "one\ntwo\nthree"
        let r = json!({"ok": true, "kind": "replace", "start": 4, "end": 7, "text": "2\n2", "result": "one\n2\n2\nthree"});
        let a = answer(Some(&r), "one\r\ntwo\r\nthree").unwrap();
        assert_eq!((a.start, a.end, a.text.as_str()), (5, 8, "2\r\n2"));
        assert_eq!(a.result, "one\r\n2\r\n2\r\nthree");
        let a = answer(Some(&r), "one\rtwo\rthree").unwrap();
        assert_eq!((a.start, a.end), (4, 7));
        assert_eq!(answer(Some(&r), "one\ntwo\nthree").unwrap().text, "2\n2");
    }

    #[test]
    fn why_it_failed() {
        let f = |v: Value| answer(Some(&v), "a").unwrap_err();
        assert_eq!(answer(None, "a"), Err(fail("no_answer")));
        assert_eq!(f(json!({"ok": false, "code": "cloud_network"})).why, "offline");
        assert_eq!(f(json!({"ok": false, "code": "cloud_timeout"})).why, "no_answer");
        assert_eq!(f(json!({"ok": false, "code": "cloud_auth"})), Fail { why: "key", settings: true });
        assert_eq!(f(json!({"ok": false, "code": "cloud_config"})).why, "key");
        assert_eq!(f(json!({"ok": false, "code": "cloud_rate_limited"})), Fail { why: "quota", settings: true });
        assert_eq!(f(json!({"ok": false, "code": "cloud_server"})).why, "failed");
        for (r, why) in [("no_change", "no_change"), ("not_found", "not_found"), ("too_long", "too_long"), ("overlapping", "failed")] {
            assert_eq!(f(json!({"ok": true, "kind": "none", "reason": r})).why, why);
        }
    }

    fn edit(text: &str, start: usize, end: usize, new: &str) -> Edit {
        Edit {
            id: "d-1".into(),
            phone: false,
            front: "1:0".into(),
            place: Place::Field,
            target: Target { text: text.into(), start: 3, ..Target::default() },
            answer: Answer { start, end, text: new.into(), ..Answer::default() },
            touches: touches(),
            shown: new.into(),
        }
    }

    #[test]
    fn only_over_the_text_it_was_made_for() {
        let e = edit("我是阿灵。", 2, 4, "阿玲");
        assert_eq!((e.old(), e.start()), ("阿灵", 5));
        assert!(e.stands("喂，，我是阿灵。"));
        assert!(!e.stands("喂，我是阿灵。"), "moved");
        assert!(!e.stands("喂，，我是阿玲。"));
        assert!(!e.stands(""));
        assert!(holds("喂，，我是阿玲。", 5, "阿玲"));
    }

    #[test]
    fn what_a_field_made_of_it() {
        assert_eq!(shown("a old z", "a new\r\nline z", 2, 3).as_deref(), Some("new\r\nline"));
        assert_eq!(shown("a old z", "a  z", 2, 3).as_deref(), Some(""));
        assert_eq!(shown("a old z", "b new z", 2, 3), None);
        assert_eq!(shown("a old z", "a new y", 2, 3), None);
        assert_eq!(shown("aba", "a", 1, 1), None, "the tail isn't the head");
    }

    #[test]
    fn taken_back_from_the_first_change() {
        assert_eq!(retype("git comit now", "git commit now"), Some((6, "mit now".into())));
        assert_eq!(retype("你好阿灵", "你好阿玲"), Some((1, "玲".into())));
        assert_eq!(retype("same", "same"), Some((0, String::new())));
        assert_eq!(retype("gone", ""), Some((4, String::new())));
        assert_eq!(retype("ls", "ls\nrm x"), None, "a line break may run it");
        assert_eq!(retype("two\nlines", "one"), None);
    }

    #[test]
    fn a_terminals_screen() {
        assert!(shows("$ git commit -m fix", "git commit"));
        assert!(shows("│ > 把第二段改 │\n│   短一点。  │", "把第二段改短一点。"));
        assert!(!shows("$ ", "git commit"));
        assert!(!shows("anything", " "));
    }

    /// Dictated one after another into a terminal, then one edit: all of it is what the instruction is about.
    #[test]
    fn several_dictations_in_a_row() {
        let a = typed("明天三点开会。");
        let b = typed("地点在三楼。").after(Some(&a));
        let c = typed("带上电脑。").after(Some(&b));
        assert_eq!(c.reads(), "明天三点开会。地点在三楼。带上电脑。");
        let s = Scene { terminal: true, dictated: true, typed: Some(&c), ..scene(Focus::Closed) };
        assert!(matches!(locate(&s), Where::At(Place::Typed, t)
            if t.kind == Kind::BeforeCursor && t.text == c.reads() && t.just_said == "带上电脑。"));
        let s = Scene { typed: Some(&a), ..s };
        assert!(matches!(locate(&s), Where::At(Place::Typed, t) if t.kind == Kind::LastInsertion && t.text == a.text));
        // a key or a click between them, another window, a paste that may have gone nowhere: only the last one
        for before in [Typed { touches: 9, ..a.clone() }, Typed { front: "2:0".into(), ..a.clone() }, Typed { landed: false, ..a.clone() }] {
            assert_eq!(typed("地点在三楼。").after(Some(&before)).reads(), "地点在三楼。");
        }
        // more than Backspace should take back: only the last one
        let long = typed(&"长".repeat(400));
        let end = typed(&"句".repeat(300)).after(Some(&long));
        assert_eq!(end.reads(), end.text);
    }

    #[test]
    fn a_key_or_a_click_ends_what_was_known() {
        let t = Typed { touches: touches(), ..typed("你好") };
        assert!(t.usable("1:0", true));
        assert!(!t.usable("2:0", true), "another window");
        assert!(!t.usable("1:0", false), "nobody listens");
        assert!(!Typed { landed: false, ..t.clone() }.usable("1:0", true), "the paste may have gone nowhere");
        click();
        assert!(!t.usable("1:0", true));
        forgive_click();
        assert!(t.usable("1:0", true), "it was the island's own button");
        forgive_click();
        assert!(t.usable("1:0", true), "once");
        touch();
        assert!(!t.usable("1:0", true));
    }

    #[test]
    fn the_line_names_the_change() {
        let a = |kind: &str, changes: Value, brief: Value| {
            answer(Some(&json!({"ok": true, "kind": kind, "start": 0, "end": 2, "text": "四点", "result": "四点", "changes": changes, "brief": brief})), "三点").unwrap()
        };
        let one = json!([{"old": "三点", "new": "四点"}]);
        let x = a("replace", one.clone(), one.clone());
        assert_eq!(x.named(), Some(&Change { old: "三点".into(), new: "四点".into() }));
        assert_eq!(x.swapped().as_deref(), Some("三点 → 四点"));
        // several: named, but the phone gets the count alone
        let two = json!([{"old": "三点", "new": "四点"}, {"old": "a", "new": "b"}]);
        let x = a("replace", two.clone(), two);
        assert!(x.named().is_some() && x.swapped().is_none() && x.count() == 2);
        // added or removed: the line says it in the app's language, the phone may speak another
        let added = json!([{"old": "", "new": "四点"}]);
        let x = a("replace", added.clone(), added);
        assert!(x.named().is_some() && x.swapped().is_none());
        // a rewrite, and an answer without it
        assert!(a("rewrite", one.clone(), one.clone()).named().is_none());
        assert!(a("replace", one, Value::Null).named().is_none());
    }

    #[test]
    fn the_button_is_for_who_may_want_it() {
        assert!(offers(0, 0) && offers(2, 19));
        assert!(!offers(3, 0) && !offers(0, 20));
    }

    #[test]
    fn enter_and_esc_over_a_rewrite() {
        const ENTER: u32 = 0x0D;
        const ESC: u32 = 0x1B;
        let held = || {
            let mut p = PreviewKeys::new();
            p.hold(7, 3);
            p
        };
        // nothing held: the app's
        assert_eq!(PreviewKeys::new().key(ENTER, true, true, 0, 7, 3), Kept::No);
        // Enter once, with its repeats and its release; the next one is the app's again
        let mut p = held();
        assert_eq!(p.key(ENTER, false, true, 0, 7, 3), Kept::No, "let go of now, pressed before");
        assert_eq!(p.key(ENTER, true, true, 10, 7, 3), Kept::Apply);
        assert_eq!(p.key(ENTER, true, true, 520, 7, 3), Kept::Yes);
        assert_eq!(p.key(ENTER, false, true, 560, 7, 3), Kept::Yes);
        assert_eq!(p.key(ENTER, true, true, 900, 7, 3), Kept::No);
        assert_eq!(held().key(ESC, true, true, 10, 7, 3), Kept::Discard);
        // a release that never came doesn't cost the next press
        let mut p = held();
        assert_eq!(p.key(ENTER, true, true, 10, 7, 3), Kept::Apply);
        assert_eq!(p.key(ENTER, true, true, 5000, 7, 3), Kept::No);
        // another window, something clicked, Shift+Enter: the app's, and so is everything after
        for (front, touches, alone) in [(8, 3, true), (7, 4, true), (7, 3, false)] {
            let mut p = held();
            assert_eq!(p.key(ENTER, true, alone, 10, front, touches), Kept::No);
            assert_eq!(p.key(ENTER, true, true, 5000, 7, 3), Kept::No);
        }
        // another key ends it; a modifier doesn't yet
        let mut p = held();
        assert_eq!(p.key(0x41, true, true, 10, 7, 3), Kept::No);
        assert!(!p.holds(7, 3));
        let mut p = held();
        assert_eq!(p.key(0xA0, true, true, 10, 7, 3), Kept::No);
        assert_eq!(p.key(ENTER, true, true, 20, 7, 3), Kept::Apply);
    }
}
