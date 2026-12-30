//! Voice edit in the engine (docs/design/voice-edit.md; the Mac's DictationEdit.swift): Alt+Shift+E, or the phone's key. Its take
//! listens like any other (`begin_as`), and its words are the instruction: never typed, never in the history. What can be decided
//! without a machine is ../edit.rs; this reads the field, asks (polish.py `edit`), writes and says how it went.
//!
//! Reading, asking and writing run on a thread of their own, one edit at a time (`Edits::job`); the engine's thread keeps the
//! state. Takes said after an edit wait for it, and it waits for the ones before it: the text is the same one for all of them.

use std::sync::atomic::AtomicBool;
use std::sync::Arc;

use blurt_remote::wire::EditOutcome;

use super::*;
use crate::dictation::edit::{
    self as rules, fail, Copy, Edit, EditKey, Fail, Focus, KeyDo, Listening, Place, Press, Scene, Typed, Where,
};
use crate::dictation::edit_target::{just_said, Kind, Target};

/// polish.py's limit for both its tries, and how long its answer is waited for
const ASK: f64 = 10.0;
const ASK_WAIT: Duration = Duration::from_secs(12);

/// What `app.dictation_tips` counts for the button beside a dictation's words (edit.rs `offers`; the Mac's names), and how long it is up
const KEY_USED: &str = "edit_key";
const LET_PASS: &str = "edit_offered";
const OFFER_MS: u64 = 6000;

fn count_tip(k: &str, n: i64) {
    let mut t = tips_shown();
    if t.insert(k.into(), n) != Some(n) {
        save_tips(&t);
    }
}

/// A field that still reads as before after this long didn't take the text.
const TAKES: Duration = Duration::from_millis(600);

/// Held while an edit's thread has the field: from reading it until what it selected to read is let go of, and while its text goes
/// in, until the user's clipboard is back (the line about it comes sooner). Nothing else is typed meanwhile.
static AT_WORK: Mutex<()> = Mutex::new(());

/// One edit under way.
pub(super) struct Job {
    id: String,
    phone: bool,
    /// Esc: its answer isn't wanted any more
    cancelled: AtomicBool,
    /// its keys are going out: too late to cancel
    writing: AtomicBool,
}

pub(super) enum EditMsg {
    /// the take with this number listens, and there is nothing in the field to change
    NothingHere(u64, &'static str),
    /// the answer, with where it goes
    Made(Arc<Job>, Result<Box<Edit>, Fail>),
    /// it is in the field (an Undo: out of it), or why not
    Wrote { job: Arc<Job>, edit: Box<Edit>, result: Result<(), &'static str>, undo: bool },
    /// the clipboard is the user's again
    Settled,
}

#[derive(Default)]
pub(super) struct Edits {
    key: EditKey,
    pub(super) job: Option<Arc<Job>>,
    /// a rewrite waiting for Apply
    preview: Option<Edit>,
    /// which of its lines is up (one replaced by the same without its keys isn't a Discard), and whether Enter and Esc answer it
    shown: u32,
    keys: bool,
    /// the button beside a dictation's words is up: `touches` then
    pub(super) offered: Option<u64>,
    /// the last one written: its Undo
    last: Option<Edit>,
    /// what dictation put in last
    typed: Option<Typed>,
    /// the edit key itself isn't typing: its code, and Ctrl, Alt, Shift, Win
    shortcut: Option<(u32, [bool; 4])>,
}

/// The edit key went down or up (hotkeys.rs: the plugin's press and release, the portal's).
pub fn edit_key(down: bool) {
    if let Some(tx) = INBOX.get() {
        let _ = tx.send(Msg::EditKey(down));
    }
}

/// Enter or Esc over a rewrite that is shown (keys_win.rs). false: nobody is there to take it.
pub fn preview_key(apply: bool) -> bool {
    INBOX.get().is_some_and(|tx| tx.send(Msg::PreviewKey(apply)).is_ok())
}

/// The phone's Esc, before it goes to the app in front: it would interrupt the program there, and the take would go on. True: it was
/// Blurt's, as this computer's own would have been (the keyboard's listener leaves the phone's keys out).
pub fn phone_escape(ctrl: bool, shift: bool) -> bool {
    if crate::dictation::voice::key(vk::ESCAPE, true, keys_win::now()) {
        return true;
    }
    if !ctrl && !shift && keys_win::preview_held() {
        keys_win::release_preview();
        return preview_key(false);
    }
    let cancels = ComboKey::unpack(keys_win::CANCEL.load(SeqCst)).cancels(vk::ESCAPE, [ctrl, false, shift, false]);
    if cancels {
        // a take on its way stops too, and that Esc goes on to the app as well
        remote_command(Remote::Cancel);
    }
    cancels && keys_win::ESC_DICTATION.load(SeqCst)
}

/// The phone that asked hears how it went, and why when it didn't.
fn ended(outcome: EditOutcome, phone: bool, changes: usize, text: Option<String>, why: Option<&str>) {
    if !phone {
        return;
    }
    if let Some(w) = why {
        crate::remote::notice(&crate::l10n::t(&format!("dictation.edit.{w}")));
    }
    crate::remote::edited(outcome, changes as i64, text);
}

/// “三点 → 四点 · 3 changes · Undo”: what was changed, not only how much — a wrong one is seen without looking for it. `undo`: the app's own
/// undo takes it back too (None: there is no Undo).
fn say_changes(app: &AppHandle, a: &rules::Answer, undo: Option<bool>) {
    let mut op = json!({"op": "toast", "kind": "dictation", "msg": "dictation.edit.applied", "key": keys::TAKE, "ms": 8000, "mark": rules::mark("changes")});
    if let Some(c) = a.named() {
        op["change"] = json!({"old": c.old, "new": c.new, "n": a.count()});
    }
    if let Some(by_paste) = undo {
        op["action"] = json!({"a": "dictation.edit_undo", "label": "dictation.toast.undo", "key": by_paste.then_some("Ctrl+Z")});
    }
    *LAST_TOAST.lock().unwrap() = Some((Instant::now(), 5000));
    island::send(app, op);
}

fn edit_line(app: &AppHandle, why: &str, ms: u64, action: Option<(String, &str)>) {
    say(app, &format!("dictation.edit.{why}"), json!({}), keys::TAKE, ms, action, false);
}

/// An edit's thread isn't done with the field, or the clipboard isn't the user's yet.
pub(super) fn at_work() -> bool {
    matches!(AT_WORK.try_lock(), Err(std::sync::TryLockError::WouldBlock))
}

/// A panic on an edit's thread must not leave the engine waiting for it: every later take would wait too.
fn safely<T>(f: impl FnOnce() -> T) -> Option<T> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)).ok()
}

impl Edits {
    /// The edit key as the settings say (read again when they change).
    pub(super) fn reload(&mut self) {
        self.shortcut = crate::hotkeys::from_config(&settings::read_config())
            .into_iter()
            .find(|(a, _)| *a == "edit")
            .and_then(|(_, c)| c)
            .and_then(|c| Some((keys_win::code_of(&c.key)?, ["ctrl", "opt", "shift", "cmd"].map(|m| c.mods.iter().any(|x| x == m)))));
    }

    /// A key went down: what a field that can't be read holds is no longer known. Not for Esc, a modifier (the dictation key is
    /// one) or the edit key itself, which change nothing there. True: it was Ctrl+Z.
    pub(super) fn key(&self, k: &KeyEvent) -> bool {
        let modifier = matches!(k.code, 0x10..=0x12 | 0x14 | 0x5B | 0x5C | 0xA0..=0xA5);
        // Linux: a button on a keyboard's own device (evdev BTN_*) is counted as a click already (keys_linux.rs)
        let button = cfg!(target_os = "linux") && (0x200..0x260).contains(&k.code);
        if !k.down || modifier || button || k.code == vk::ESCAPE {
            return false;
        }
        #[cfg(windows)]
        let held = [[vk::LCONTROL, vk::RCONTROL], [vk::LMENU, vk::RMENU], [vk::LSHIFT, vk::RSHIFT], [vk::LWIN, vk::RWIN]]
            .map(|side| side.iter().any(|c| k.modifiers.contains(c)));
        #[cfg(not(windows))]
        let held = [keys_win::held(0x11), keys_win::held(0x12), keys_win::held(0x10), keys_win::held(0x5B) || keys_win::held(0x5C)];
        if self.shortcut != Some((k.code, held)) {
            rules::touch();
        }
        k.code == 'Z' as u32 && held == [true, false, false, false]
    }

    /// Esc has something to stop here: an edit at work. (Over a rewrite that is shown, the keyboard's hook takes it: keys_win.rs.)
    pub(super) fn waits(&self) -> bool {
        self.job.is_some()
    }

    fn take_preview(&mut self) -> Option<Edit> {
        self.keys = false;
        keys_win::release_preview();
        self.preview.take()
    }

    /// Something could still be taken back at the cursor: a click must be heard.
    fn wants_clicks(&self) -> bool {
        let now = rules::touches();
        self.job.is_some()
            || self.keys
            || self.offered.is_some()
            || self.typed.as_ref().is_some_and(|t| t.landed && t.touches == now)
            || self.preview.iter().chain(&self.last).any(|e| e.place != Place::Field && e.touches == now)
    }

    /// A take was typed, or couldn't be (None): what "the sentence I just said" is from now on.
    pub(super) fn dictated(&mut self, typed: Option<Typed>) {
        self.typed = typed.map(|t| t.after(self.typed.as_ref()));
        self.last = None;
    }
}

/// Dictation's paste is really at the cursor of the app in front. A voice edit takes it back with Backspace where it can't read the
/// field: one that went nowhere would cost the user what was there before it.
pub(super) fn landed(front: &Front, seen: bool, text: &str) -> bool {
    if apps::is_terminal(Some(&front.exe)) || ins::is_console() {
        return ins::screen_text().map_or_else(|| ins::terminal_pastes(&front.exe), |s| rules::shows(&s, text));
    }
    // Linux: a terminal inside an editor takes Ctrl+Shift+V, and an app without accessibility may not be the one in front
    seen || cfg!(windows) || (apps::category(Some(&front.exe)) != apps::Category::Code && ins::focus_live())
}

impl Engine {
    // ---------------------------------------------------------------- the key

    /// `phone`: the key is the phone's, and whether its take listens through the phone.
    pub(super) fn edit_key(&mut self, down: bool, phone: Option<bool>) {
        let listening = match &self.take {
            None => Listening::No,
            Some(t) if t.edit.is_some() => Listening::Edit,
            Some(_) => Listening::Dictation,
        };
        let now = Instant::now();
        let todo = if down {
            let working = self.edits.job.is_some() || self.flight.iter().any(|t| t.edit.is_some());
            self.edits.key.down(now, listening, working)
        } else {
            self.edits.key.up(now, listening)
        };
        match todo {
            KeyDo::Nothing => {}
            KeyDo::Start => {
                self.start_edit(phone);
                if phone.is_none() && self.edit_take() {
                    let used = tips_shown().get(KEY_USED).copied().unwrap_or(0);
                    count_tip(KEY_USED, (used + 1).min(3)); // three times: the button is for who doesn't know the key
                }
            }
            KeyDo::Finish => self.finish_edit(),
        }
    }

    /// The take that listens is an edit's.
    fn edit_take(&self) -> bool {
        self.take.as_ref().is_some_and(|t| t.edit.is_some())
    }

    /// The key again, or Done.
    pub(super) fn finish_edit(&mut self) {
        if self.edit_take() {
            self.edits.key = EditKey::default();
            self.trigger.reset(false, false);
            self.stop();
        }
    }

    /// Cancel under the live words, as Esc.
    pub(super) fn cancel_button(&mut self) {
        if self.edit_take() || self.edits.job.is_some() || self.flight.iter().any(|t| t.edit.is_some()) {
            self.trigger.reset(false, false);
            self.cancel(false);
        }
    }

    // ---------------------------------------------------------------- what the island shows of it

    /// A take starts to listen: an edit says that it is one, how it ends and how it is dropped; a dictation has none of that, nor the
    /// button beside the last one's words.
    pub(super) fn edit_listens(&mut self, edit: bool) {
        if self.edits.offered.take().is_some() && !edit {
            island::send(&self.app, json!({"op": "live", "text": "", "typed": true, "now": true}));
        }
        if edit {
            island::send(&self.app, json!({"op": "live", "text": "", "hint": "dictation.edit.say"}));
            self.edit_foot(true);
        } else {
            island::send(&self.app, json!({"op": "live_foot", "foot": null}));
        }
    }

    /// The row under the live words; while the answer is on its way “Editing” and only Cancel.
    pub(super) fn edit_foot(&self, listening: bool) {
        let done = listening.then(|| json!({"key": self.edit_key_label()}));
        island::send(&self.app, json!({"op": "live_foot", "foot": {"cancel": self.cancel_name(), "done": done}}));
    }

    fn edit_key_label(&self) -> Option<String> {
        let rows = crate::hotkeys::rows(&self.app);
        let l = rows.iter().find(|r| r["action"] == "edit")?["label"].as_str()?;
        (!l.is_empty()).then(|| l.to_string())
    }

    /// A dictation went in: 修改 beside its words, where the eye is and nobody has to know a key for it.
    pub(super) fn offer_edit(&mut self) {
        let tips = tips_shown();
        let n = |k: &str| tips.get(k).copied().unwrap_or(0);
        let busy = self.take.is_some() || !self.flight.is_empty() || line().lock().unwrap().busy();
        let Some(t) = self.edits.typed.as_ref().filter(|t| t.landed && !busy) else { return };
        if !rules::offers(n(KEY_USED), n(LET_PASS)) || !live_words() || crate::dictation::cloud::edit_payload().is_none() || t.touches != rules::touches() {
            return;
        }
        island::send(&self.app, json!({"op": "live", "text": t.text, "typed": true, "offer": {"key": self.edit_key_label(), "ms": OFFER_MS}}));
        self.edits.offered = Some(t.touches);
        count_tip(LET_PASS, n(LET_PASS) + 1);
    }

    /// The button was clicked: an edit starts as by a tap of the key (a click isn't held).
    pub(super) fn offer_taken(&mut self) {
        self.edits.offered = None;
        let busy = self.take.is_some() || self.edits.job.is_some() || self.flight.iter().any(|t| t.edit.is_some());
        if busy {
            return;
        }
        self.start_edit(None);
        if self.edit_take() {
            count_tip(LET_PASS, 0);
        } else {
            island::send(&self.app, json!({"op": "live", "text": "", "typed": true, "now": true}));
        }
    }

    /// What the user did since: typed, clicked elsewhere, brought another window to the front.
    pub(super) fn edit_tick(&mut self) {
        let busy = self.edits.job.as_ref().is_some_and(|j| !j.writing.load(SeqCst)) || self.flight.iter().any(|t| t.edit.is_some());
        keys_win::ESC_DICTATION.store(self.take.is_some() || busy, SeqCst);
        // the lines say Esc until the words are in ("Recognizing… · Esc to cancel")
        keys_win::hold_escape(&self.app, "dictation", self.take.is_some() || busy || !self.flight.is_empty() || line().lock().unwrap().busy());
        if self.edits.offered.is_some_and(|t| t != rules::touches()) {
            self.edits.offered = None;
            // Linux can't tell a click on the button from one elsewhere: the page can
            island::send(&self.app, json!({"op": "live", "text": "", "typed": true, "now": !rules::just_clicked()}));
        }
        if self.edits.keys && !keys_win::preview_held() {
            // Enter and Esc are the app's again, and the buttons stop naming them
            self.edits.keys = false;
            keys_win::release_preview();
            self.show_preview();
        }
    }

    /// The app's own Ctrl+Z took the edit back: the line's Undo has nothing left to do.
    pub(super) fn undone_by_app(&mut self) {
        if self.edits.job.is_some() || self.edits.last.as_ref().is_none_or(|e| e.place == Place::Typed || e.front != ins::front_key()) {
            return;
        }
        self.edits.last = None;
        self.edits.typed = None;
        drop_toasts(&self.app, &[keys::TAKE]);
    }

    /// The phone went away: half an instruction isn't one. (A dictation keeps what was said: the words are right as far as they go.)
    pub(super) fn phone_edit_gone(&mut self) {
        if self.take.as_ref().is_some_and(|t| t.edit == Some(true)) {
            self.edits.key = EditKey::default();
            self.trigger.reset(false, false);
            self.cancel(true);
            self.clear_words();
            ins::let_go();
        }
    }

    fn start_edit(&mut self, phone: Option<bool>) {
        let from_phone = phone.is_some();
        if !self.prefs.enabled {
            self.edits.key = EditKey::default();
            return ended(EditOutcome::Failed, from_phone, 0, None, None);
        }
        if crate::dictation::cloud::edit_payload().is_none() {
            self.edits.key = EditKey::default();
            edit_line(&self.app, "needs_cloud", 6000, Some(("dictation.cloud".into(), "dictation.cloud.hint.setup")));
            return ended(EditOutcome::Failed, from_phone, 0, None, Some("needs_cloud"));
        }
        // another instruction on the same text: the rewrite waiting goes, what it selected stays selected
        if let Some(e) = self.edits.take_preview() {
            drop_toasts(&self.app, &[keys::TAKE]);
            // (the phone's own key took its preview down already)
            ended(EditOutcome::Nothing, e.phone && !from_phone, 0, None, None);
        }
        if from_phone && self.take.is_none() {
            self.close_mic(); // this computer's, opened by a key that is down here
        }
        self.remote_press = from_phone;
        self.remote_mic = phone == Some(true);
        self.trigger.reset(true, false);
        self.begin_as(Some(from_phone));
        self.remote_press = false;
        let Some(t) = &self.take else {
            self.edits.key = EditKey::default(); // said already
            return ended(EditOutcome::Failed, from_phone, 0, None, None);
        };
        // the server that asks the service, also where polish is off or has no model here
        {
            let runner = self.app.state::<AppState>().runner();
            std::thread::spawn(move || {
                let _ = server::ensure(&runner, server::ASR, "transcribe.py", &ASR_ARGS);
                let _ = server::ensure(&runner, server::POLISH, "polish.py", &[]);
            });
        }
        // an empty field is said at once, not after the user has spoken an instruction for it (unless words are on their way there)
        if !self.flight.is_empty() || line().lock().unwrap().busy() {
            return;
        }
        let (tx, n, typed) = (self.tx.clone(), t.n, self.edits.typed.clone());
        std::thread::spawn(move || {
            let Ok(l) = look(typed.as_ref()) else { return };
            let scene = l.scene(typed.as_ref());
            if rules::nothing_here(&scene) {
                let _ = tx.send(Msg::Edit(EditMsg::NothingHere(n, if scene.terminal { "terminal" } else { "nothing_here" })));
            }
        });
    }

    pub(super) fn edit_msg(&mut self, m: EditMsg) {
        match m {
            EditMsg::NothingHere(n, why) => {
                let Some(phone) = self.take.as_ref().filter(|t| t.n == n).and_then(|t| t.edit) else { return };
                self.trigger.reset(false, false);
                self.cancel(true);
                ins::let_go();
                edit_line(&self.app, why, 5000, None);
                ended(EditOutcome::Failed, phone, 0, None, Some(why));
            }
            EditMsg::Made(job, r) => {
                if !self.is_job(&job) {
                    // Esc came as the answer did; the takes said after it waited for the field
                    if let Ok(e) = r {
                        deselect(&e);
                    }
                    return self.finish_ready();
                }
                match r {
                    Err(f) => {
                        self.job_over();
                        self.edit_failed(f, job.phone);
                    }
                    Ok(e) if e.answer.rewrite => {
                        self.job_over();
                        if e.place == (Place::Selected { all: true }) && !self.flight.is_empty() {
                            // what was said meanwhile would be typed over everything this selected
                            deselect(&e);
                            self.wrote(*e, Err("refused"));
                        } else {
                            self.preview(*e);
                        }
                    }
                    Ok(e) => self.write_edit(job, *e, false),
                }
                self.finish_ready();
            }
            EditMsg::Wrote { job, edit, result, undo } => {
                if self.is_job(&job) {
                    self.job_over();
                }
                if undo {
                    self.undone(*edit, result);
                } else {
                    self.wrote(*edit, result);
                }
                self.show();
            }
            EditMsg::Settled => self.finish_ready(),
        }
    }

    /// The instruction leaves the island; a take said since has its own words there.
    fn clear_words(&self) {
        if self.take.is_none() && self.flight.is_empty() {
            island::send(&self.app, json!({"op": "live", "text": ""}));
        }
    }

    fn is_job(&self, job: &Arc<Job>) -> bool {
        self.edits.job.as_ref().is_some_and(|j| Arc::ptr_eq(j, job))
    }

    fn job_over(&mut self) {
        self.edits.job = None;
        self.clear_words();
        ins::let_go();
        self.sync_pending();
        self.show();
    }

    // ---------------------------------------------------------------- the words are in

    /// The take's words say what to change: find the text, ask.
    pub(super) fn run_edit(&mut self, t: &Take, instruction: String) {
        let _ = std::fs::remove_file(t.wav());
        let job = Arc::new(Job {
            id: t.id.clone(),
            phone: t.edit == Some(true),
            cancelled: AtomicBool::new(false),
            writing: AtomicBool::new(false),
        });
        self.edits.job = Some(job.clone());
        self.sync_pending();
        self.show();
        island::send(&self.app, json!({"op": "live", "text": instruction, "held": true}));
        let (app, tx, typed) = (self.app.clone(), self.tx.clone(), self.edits.typed.clone());
        std::thread::spawn(move || {
            let at = AT_WORK.lock().unwrap_or_else(|p| p.into_inner());
            let r = safely(|| make(&app, &job, &instruction, typed)).unwrap_or(Err(fail("failed")));
            drop(at);
            let _ = tx.send(Msg::Edit(EditMsg::Made(job, r.map(Box::new))));
        });
    }

    /// Its recognition failed, or nothing was heard in it (`nothing`: that line is said already). Not kept: an instruction is said
    /// again in less time than a Retry is found.
    pub(super) fn edit_unheard(&mut self, t: &Take, phone: bool, nothing: bool) {
        let _ = std::fs::remove_file(t.wav());
        self.clear_words();
        ins::let_go();
        if nothing {
            return ended(EditOutcome::Nothing, phone, 0, None, None);
        }
        edit_line(&self.app, "failed", 5000, None);
        ended(EditOutcome::Failed, phone, 0, None, Some("failed"));
    }

    fn edit_failed(&mut self, f: Fail, phone: bool) {
        eprintln!("dictation: voice edit: {}", f.why);
        let action = f.settings.then(|| ("dictation.cloud".to_string(), "dictation.cloud.hint.setup"));
        edit_line(&self.app, f.why, 5000, action);
        match f.why {
            "no_change" => ended(EditOutcome::Nothing, phone, 0, None, None),
            why => ended(EditOutcome::Failed, phone, 0, None, Some(why)),
        }
    }

    /// Esc while the answer is on its way. false: there was none to stop.
    pub(super) fn cancel_edit(&mut self) -> bool {
        let Some(job) = self.edits.job.clone().filter(|j| !j.writing.load(SeqCst)) else { return false };
        job.cancelled.store(true, SeqCst); // its thread puts the cursor back
        self.job_over();
        say(&self.app, "dictation.toast.cancelled", json!({}), keys::TAKE, 1200, None, false);
        ended(EditOutcome::Nothing, job.phone, 0, None, None);
        self.finish_ready();
        true
    }

    // ---------------------------------------------------------------- a rewrite is shown first

    fn preview(&mut self, e: Edit) {
        ended(EditOutcome::Preview, e.phone, e.answer.count(), Some(e.answer.result.clone()), None);
        // not when the phone asked (its own buttons do it), nor where nothing would tell that the user went on to something else
        self.edits.keys = !e.phone && ins::hears_keys() && e.untouched(&ins::front_key()) && keys_win::hold_preview(e.touches);
        self.edits.preview = Some(e);
        self.show_preview();
        self.sync_pending();
    }

    fn show_preview(&mut self) {
        let Some(e) = &self.edits.preview else { return };
        self.edits.shown += 1;
        let keys_named = self.edits.keys;
        let r = &e.answer.result;
        let quote = if r.chars().count() > 400 { r.chars().take(400).collect::<String>() + "…" } else { r.clone() };
        // up until it is answered: no time of its own (`sticky`); closed or replaced, the island says so (`gone`)
        *LAST_TOAST.lock().unwrap() = Some((Instant::now(), 600_000));
        island::send(&self.app, json!({"op": "toast", "kind": "dictation", "msg": "dictation.edit.preview", "key": keys::TAKE, "sticky": true,
            "mark": rules::mark("preview"), "quote": quote, "gone": format!("dictation.edit_gone:{}", self.edits.shown),
            "action": {"a": "dictation.edit_apply", "label": "dictation.edit.apply", "key": keys_named.then_some("Enter")},
            "second": {"a": "dictation.edit_discard", "label": "dictation.edit.discard", "key": keys_named.then_some("Esc")}}));
    }

    /// Enter or Esc, kept from the app in front.
    pub(super) fn preview_answered(&mut self, apply: bool) {
        if apply {
            self.apply_edit();
        } else {
            self.discard_edit(None);
        }
    }

    /// Nothing else is on its way to the same text.
    fn idle(&self) -> bool {
        self.edits.job.is_none() && self.take.is_none() && !line().lock().unwrap().busy()
    }

    pub(super) fn apply_edit(&mut self) {
        let idle = self.idle();
        let Some(e) = self.edits.take_preview() else { return };
        drop_toasts(&self.app, &[keys::TAKE]);
        if !idle {
            return self.wrote(e, Err("refused")); // other words are on their way there: copied
        }
        let job = self.write_job(&e);
        self.write_edit(job, e, false);
    }

    /// `line`: only when that one is up (it went by itself).
    pub(super) fn discard_edit(&mut self, line: Option<&str>) -> bool {
        if line.is_some_and(|n| n != self.edits.shown.to_string()) {
            return false;
        }
        let Some(e) = self.edits.take_preview() else { return false };
        *LAST_TOAST.lock().unwrap() = None;
        drop_toasts(&self.app, &[keys::TAKE]);
        let phone = e.phone;
        std::thread::spawn(move || deselect(&e));
        ended(EditOutcome::Nothing, phone, 0, None, None);
        self.sync_pending();
        true
    }

    // ---------------------------------------------------------------- writing

    fn write_job(&self, e: &Edit) -> Arc<Job> {
        Arc::new(Job { id: e.id.clone(), phone: e.phone, cancelled: AtomicBool::new(false), writing: AtomicBool::new(true) })
    }

    fn write_edit(&mut self, job: Arc<Job>, e: Edit, undo: bool) {
        job.writing.store(true, SeqCst);
        self.edits.job = Some(job.clone());
        self.sync_pending();
        self.show();
        let (tx, typed) = (self.tx.clone(), self.edits.typed.clone());
        std::thread::spawn(move || {
            let at = AT_WORK.lock().unwrap_or_else(|p| p.into_inner());
            let told = Cell::new(false);
            let tell = |edit: Edit, result| {
                if !told.replace(true) {
                    let _ = tx.send(Msg::Edit(EditMsg::Wrote { job: job.clone(), edit: Box::new(edit), result, undo }));
                }
            };
            let mut e = e;
            let seen = e.clone();
            let r = safely(|| put(&mut e, typed.as_ref(), undo, &mut || tell(seen.clone(), Ok(())))).unwrap_or(Err("failed"));
            tell(e, r);
            drop(at);
            let _ = tx.send(Msg::Edit(EditMsg::Settled));
        });
    }

    fn wrote(&mut self, e: Edit, r: Result<(), &'static str>) {
        let phone = e.phone;
        self.sync_pending();
        match r {
            // the place can't be written: the user still gets what they asked for
            Err("refused") => {
                ins::set_text(&e.answer.result);
                edit_line(&self.app, "copied", 5000, None);
                ended(EditOutcome::Copied, phone, 0, None, None);
            }
            Err(why) => self.edit_failed(fail(why), phone),
            Ok(()) => {
                *LAST.lock().unwrap() = None; // reformat's versions are of the words before the edit
                // at the cursor: everything the edit took back and typed again, so Undo finds it
                let now = match e.place {
                    Place::Typed => Some(e.answer.result.clone()).filter(|t| !t.is_empty()),
                    _ => just_said(&e.target, e.answer.start, &e.answer.result),
                };
                self.follow(&e, now);
                // taking a paste over a selection back is the app's own undo: only where Blurt would know of a key since
                let undo = (!matches!(e.place, Place::Selected { .. }) || ins::hears_keys()).then_some(e.place != Place::Typed);
                say_changes(&self.app, &e.answer, undo);
                ended(EditOutcome::Applied, phone, e.answer.count(), e.answer.swapped(), None);
                learn(&self.app, e.answer.fixes());
                self.edits.last = undo.is_some().then_some(e);
            }
        }
    }

    /// What was dictated last reads this now.
    fn follow(&mut self, e: &Edit, text: Option<String>) {
        self.edits.typed = text.map(|text| Typed {
            text,
            earlier: String::new(),
            front: e.front.clone(),
            touches: e.touches,
            // after a change inside a field the cursor is where the change was, not after the last dictation
            landed: e.place != Place::Field,
        });
    }

    pub(super) fn undo_edit(&mut self) {
        if !self.idle() {
            return;
        }
        let Some(e) = self.edits.last.take() else { return };
        drop_toasts(&self.app, &[keys::TAKE]);
        let job = self.write_job(&e);
        self.write_edit(job, e, true);
    }

    fn undone(&mut self, e: Edit, r: Result<(), &'static str>) {
        if r.is_err() {
            edit_line(&self.app, "undo_changed", 5000, None);
            return ended(EditOutcome::Failed, e.phone, 0, None, Some("undo_changed"));
        }
        match e.target.kind {
            _ if e.place == Place::Typed => self.follow(&e, Some(e.target.text.clone())),
            Kind::LastInsertion => self.follow(&e, Some(e.target.text.clone())),
            _ if !e.target.just_said.is_empty() => self.follow(&e, Some(e.target.just_said.clone())),
            _ => {}
        }
        edit_line(&self.app, "undone", 2400, None);
        ended(EditOutcome::Undone, e.phone, 0, None, None);
    }

    /// Clicks are heard only while something needs to know of one.
    pub(super) fn watch_clicks(&self) {
        let dictating = self.take.is_some() || !self.flight.is_empty() || line().lock().unwrap().busy();
        let shortcut = self.trigger.key == Key::RightCtrl && self.trigger.key_held(); // Ctrl-click
        keys_win::watch_clicks(dictating || shortcut || self.edits.wants_clicks());
    }
}

// ------------------------------------------------------------------ the app in front

/// What is in front, read once.
struct Look {
    front: Front,
    key: String,
    terminal: bool,
    keys: bool,
    hears: bool,
    focus: Focus,
    touches: u64,
}

/// Err: not a place to look at.
fn look(typed: Option<&Typed>) -> Result<Look, Fail> {
    // a computer's window: its text is on that computer, and so is its edit key
    if crate::viewer::remote_in_front() {
        return Err(fail("unsupported"));
    }
    let touches = rules::touches();
    let front = ins::front().ok_or(fail("unsupported"))?;
    let ours = front.pid == std::process::id();
    let terminal = apps::is_terminal(Some(&front.exe)) || ins::is_console();
    let l = Look {
        key: ins::front_key(),
        terminal,
        keys: !ours && !ins::blocks_input(front.pid),
        hears: ins::hears_keys(),
        // a terminal's text is its whole screen: nothing to find in it
        focus: if terminal { Focus::Closed } else { ins::edit_focus_read() },
        touches,
        front,
    };
    if std::env::var_os("BLURT_DEBUG_KEYS").is_some() {
        let focus = match &l.focus {
            Focus::Field { text, sel_start, sel_len } => format!("field of {} at {sel_start}+{sel_len}", text.len()),
            f => format!("{f:?}"),
        };
        eprintln!("dictation: voice edit in {} (terminal {terminal}, keys {}, hears {}): {focus}; last dictation usable {:?}",
                  l.front.exe, l.keys, l.hears, typed.map(|t| t.usable(&l.key, l.hears)));
    }
    Ok(l)
}

impl Look {
    fn scene<'a>(&self, typed: Option<&'a Typed>) -> Scene<'a> {
        let exe = Some(self.front.exe.as_str());
        Scene {
            terminal: self.terminal,
            code: apps::category(exe) == apps::Category::Code,
            known: matches!(apps::category(exe), apps::Category::Chat | apps::Category::Mail | apps::Category::Notes),
            keys: self.keys,
            focus: self.focus.clone(),
            typed: typed.filter(|t| t.usable(&self.key, self.hears)),
            said: typed.filter(|t| t.front == self.key).map(|t| t.text.as_str()),
            dictated: typed.is_some(),
        }
    }
}

/// The selection, else everything in the field when it holds `all` (the last dictation; else it may be a list of files or a page).
/// The user's clipboard comes back.
fn copy_out(how: Copy, all: Option<&str>) -> Option<(String, bool)> {
    let saved = ins::save();
    let whole = || {
        let said = rules::plain_lines(all?);
        ins::press(Press::SelectAll);
        std::thread::sleep(Duration::from_millis(80));
        if let Some(t) = ins::copied(how).filter(|t| rules::plain_lines(t).contains(&said)) {
            return Some((t, true));
        }
        ins::press(Press::Right); // the cursor where it was: at the end of what was typed
        None
    };
    let got = ins::copied(how).map(|t| (t, false)).or_else(whole);
    ins::restore(&saved);
    got
}

/// Find the text, ask, check the answer.
fn make(app: &AppHandle, job: &Job, instruction: &str, typed: Option<Typed>) -> Result<Edit, Fail> {
    let look = look(typed.as_ref())?;
    let scene = look.scene(typed.as_ref());
    let mut at = rules::locate(&scene);
    if let Where::Copy { how, all } = &at {
        at = rules::copied(copy_out(*how, all.as_deref()), &scene);
    }
    let (place, target) = match at {
        Where::At(p, t) => (p, t),
        Where::No(why) => return Err(fail(why)),
        Where::Copy { .. } => return Err(fail("unreadable")),
    };
    let answer = ask(app, job, &target, instruction);
    let mut e = Edit {
        id: job.id.clone(),
        phone: job.phone,
        front: look.key.clone(),
        place,
        target,
        answer: rules::Answer::default(),
        touches: look.touches,
        shown: String::new(),
    };
    match answer {
        Ok(a) if !job.cancelled.load(SeqCst) => {
            e.shown = a.text.clone();
            e.answer = a;
            Ok(e)
        }
        r => {
            deselect(&e);
            Err(r.err().unwrap_or(fail("failed")))
        }
    }
}

fn ask(app: &AppHandle, job: &Job, t: &Target, instruction: &str) -> Result<rules::Answer, Fail> {
    let Some(cloud) = crate::dictation::cloud::edit_payload() else {
        return Err(Fail { why: "needs_cloud", settings: true });
    };
    let runner = app.state::<AppState>().runner();
    let gone = || job.cancelled.load(SeqCst);
    if server::ensure(&runner, server::POLISH, "polish.py", &[]).is_err() || !server::wait_ready(server::POLISH, Duration::from_secs(20)) {
        return Err(fail("failed"));
    }
    if gone() {
        return Err(fail("failed"));
    }
    let plain = |s: &str| rules::plain_lines(s);
    // (the text to change goes as it is; what stands around it without the saved info in it)
    let items = saved::load();
    let around = |s: &str| saved::mask(&plain(s), &items);
    let req = json!({"cmd": "edit", "target": plain(&t.text), "kind": t.kind.as_str(), "instruction": instruction, "before": around(&t.before),
                     "after": around(&t.after), "just_said": plain(&t.just_said), "vocab": vocab(), "cloud": cloud, "timeout": ASK});
    let t0 = Instant::now();
    let r = server::call(server::POLISH, &req, ASK_WAIT, Some(&gone));
    let get = |k: &str| r.as_ref().and_then(|v| v[k].as_str()).unwrap_or("-").to_string();
    eprintln!("dictation: voice edit asked ({}, {} units): {} {} {} in {} ms", t.kind.as_str(), crate::dictation::edit_target::units(&t.text),
              get("kind"), get("reason"), get("code"), t0.elapsed().as_millis());
    rules::answer(r.as_ref(), &t.text)
}

/// Everything was selected for an edit that isn't written: the cursor goes back, unless the user has moved on.
fn deselect(e: &Edit) {
    if e.place == (Place::Selected { all: true }) {
        if e.untouched(&ins::front_key()) && ins::hears_keys() {
            ins::press(Press::Right);
        }
        ins::let_go();
    }
}

/// `e`'s new text in place of the old (`undo`: the other way round). "changed": the text isn't what it was, nothing was written;
/// "refused": it can't be written there. `in_` is called once it must be in, where the clipboard takes longer to come back.
fn put(e: &mut Edit, typed: Option<&Typed>, undo: bool, in_: &mut dyn FnMut()) -> Result<(), &'static str> {
    let front = ins::front().ok_or("changed")?;
    let key = ins::front_key();
    if key != e.front {
        return Err("changed");
    }
    let (old, new) = if undo { (e.shown.clone(), e.old().to_string()) } else { (e.old().to_string(), e.answer.text.clone()) };
    let (tail, whole) = if undo { (&e.answer.result, &e.target.text) } else { (&e.target.text, &e.answer.result) };
    let keys = !ins::blocks_input(front.pid);
    match e.place {
        Place::Field => {
            let Focus::Field { text: now, .. } = ins::edit_focus_read() else { return Err("changed") };
            let start = e.start();
            if !(if undo { rules::holds(&now, start, &old) } else { e.stands(&now) }) {
                return Err("changed");
            }
            let len = crate::dictation::edit_target::units(&old);
            if !keys || !ins::select_span(&now, start, len) {
                return Err("refused");
            }
            stop_watch();
            let t0 = Instant::now();
            if new.is_empty() {
                ins::press(Press::Back(1));
            } else {
                let before = ins::Field { text: now.clone(), sel_start: start, sel_len: len, cursor_known: true };
                paste_and_land(&new, Some(&before), &mut || {});
            }
            loop {
                std::thread::sleep(Duration::from_millis(50));
                let Focus::Field { text: after, .. } = ins::edit_focus_read() else { return Ok(()) };
                match rules::shown(&now, &after, start, len) {
                    Some(s) if s == old && old != new => {
                        if t0.elapsed() >= TAKES {
                            return Err("refused"); // it took nothing
                        }
                    }
                    s => {
                        if let Some(s) = s.filter(|_| !undo) {
                            e.shown = s;
                        }
                        return Ok(());
                    }
                }
            }
        }
        Place::Typed => {
            if !typed.is_some_and(|t| t.usable(&key, ins::hears_keys()) && (t.reads() == *tail || t.text == *tail)) {
                return Err("changed");
            }
            let Some((back, typing)) = rules::retype(tail, whole).filter(|_| keys) else { return Err("refused") };
            stop_watch();
            if back > 0 {
                ins::press(Press::Back(back));
                std::thread::sleep(Duration::from_millis(60));
            }
            if !typing.is_empty() {
                paste_and_land(&typing, None, in_);
            }
            Ok(())
        }
        Place::Selected { .. } => {
            let heard = ins::hears_keys();
            if heard && !e.untouched(&key) {
                return Err("changed");
            }
            if undo {
                // the paste was one step of the app's own undo
                return if heard && ins::press(Press::Undo) { Ok(()) } else { Err("changed") };
            }
            // nobody would have heard a key since: what is selected must still be that text
            if !heard {
                let known = matches!(apps::category(Some(&front.exe)), apps::Category::Chat | apps::Category::Mail | apps::Category::Notes);
                let how = if known { Copy::CtrlC } else { Copy::CtrlInsert };
                if copy_out(how, None).is_none_or(|(t, _)| t != e.target.text) {
                    return Err("changed");
                }
            }
            stop_watch();
            if whole.is_empty() {
                ins::press(Press::Back(1));
            } else {
                paste_and_land(whole, None, in_);
            }
            Ok(())
        }
    }
}

/// The watch for the user's own fixes ends without learning: the text is being replaced.
fn stop_watch() {
    WATCH_SKIP.store(WATCH_GEN.load(SeqCst), SeqCst);
    WATCH_GEN.fetch_add(1, SeqCst);
}

/// Names the instruction spelled out: learned as the user's own fix in the field is, and said after the line with Undo.
fn learn(app: &AppHandle, fixes: Vec<(String, String)>) {
    if fixes.is_empty() || cfg().get("learn").and_then(Value::as_bool) == Some(false) {
        return;
    }
    use crate::dictation::words::Learned;
    let got = crate::dictation::commands::learn_words(&fixes);
    let of = |k: Learned| got.iter().filter(|(_, l)| *l == k).map(|(t, _)| t.clone()).collect::<Vec<_>>();
    let (learned, suggested) = (of(Learned::Learned), of(Learned::Suggested));
    if !learned.is_empty() {
        say_learned(app, &learned);
    }
    if !suggested.is_empty() {
        say_suggested(app, &suggested, true);
    }
}
