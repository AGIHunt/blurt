//! The dictation key on Windows (TODO.md §Dictation, Windows): a low-level keyboard hook (`WH_KEYBOARD_LL`) on a
//! thread of its own with a message loop, read like the Mac's DictationKeys reads its event tap. The key is right
//! Alt (`VK_RMENU`) used alone, or either Alt (`record.dictation.key`, `DICTATION_KEY`). What the hook sees goes to the trigger (trigger.rs) as events stamped with their own
//! time (the hook's `time`, ms since boot), never the time we got round to them.
//!
//! * AltGr layouts send a fake left Ctrl (scan code 0x21D) before right Alt: ignored, so AltGr+key stays a shortcut.
//! * Alt pressed and let go alone opens the menu bar of the app in front, and the caret leaves the field the words are
//!   for. When the dictation key was used alone its release is swallowed and sent again behind the menu mask key (VK
//!   0xE8, unassigned — AutoHotkey's `#MenuMaskKey`), so the app sees "Alt + something" and keeps its menu shut. That
//!   is every key the setting names (trigger.rs `AltAlone`): with "either Alt", the left one too.
//! * Our own injected input (the mask, Ctrl+V, Return) is marked with `INJECT_TAG` and never read back.
//! * A second hook hears the mouse's buttons, only while a voice edit needs to know of a click (`watch_clicks`).
//! * Every other key is reported, never eaten: the trigger reads Esc, Shift and Ctrl inside a take. Esc alone is
//!   reported and kept from the app in front while a dictation listens or an edit is made (`ESC_DICTATION`) or in a
//!   voice note's first seconds (`ESC_TAKEN`). Enter and Esc over a rewrite that is shown are its buttons (`PREVIEW`).

use std::sync::mpsc::Sender;
use std::sync::OnceLock;

use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYBD_EVENT_FLAGS,
    KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, VIRTUAL_KEY, VK_LCONTROL, VK_RMENU,
};

use super::edit::{Kept, PreviewKeys};
use super::trigger::{vk, AltAlone, Key};
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, DispatchMessageW, GetAncestor, GetForegroundWindow, GetMessageW, GetWindowThreadProcessId, PostThreadMessageW,
    SetWindowsHookExW, TranslateMessage, UnhookWindowsHookEx, WindowFromPoint, GA_ROOT, HHOOK, KBDLLHOOKSTRUCT,
    LLKHF_INJECTED, MSG, MSLLHOOKSTRUCT, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_APP, WM_KEYDOWN, WM_KEYUP, WM_LBUTTONDOWN,
    WM_MBUTTONDOWN, WM_RBUTTONDOWN, WM_SYSKEYDOWN, WM_SYSKEYUP, WM_XBUTTONDOWN,
};

/// dwExtraInfo of every key Blurt sends itself
pub const INJECT_TAG: usize = 0x424C_5254; // "BLRT"
/// dwExtraInfo of every key Blurt on the phone presses (crates/blurt-remote, Windows backend): never the dictation trigger's,
/// as the Mac's own key listener leaves RemoteInput's events alone — a key from the phone isn't one "joined" into push-to-talk
const PHONE_TAG: usize = 0x4252_4D54; // "BRMT"
const VK_MASK: u16 = 0xE8;
const ALTGR_FAKE_CTRL_SCAN: u32 = 0x21D;

/// One key down or up as the hook saw it: the sided virtual-key code and the hook's tick (ms since boot). The trigger
/// (trigger.rs) reads every key: it tracks the modifiers itself and turns the tick into seconds (`event_time`).
#[derive(Clone, Copy, Debug)]
pub struct KeyEvent {
    pub code: u32,
    pub down: bool,
    pub tick_ms: u32,
    /// System-held modifiers before this event; zero entries mean released. Captured in the hook, not when the
    /// engine drains the queue, so a delayed event is never reconciled against a later keyboard state.
    pub modifiers: [u32; 8],
}

struct Hook {
    tx: Sender<KeyEvent>,
}

static HOOK: OnceLock<Hook> = OnceLock::new();
/// a dictation key is down and nothing else was pressed with it (its release is then masked)
static ALONE: std::sync::Mutex<AltAlone> = std::sync::Mutex::new(AltAlone { alone: None, held: [false; 2] });
/// The dictation key is either Alt (record.dictation.key), not right Alt only: the left one is then masked too.
pub static EITHER_ALT: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// Esc is Blurt's (a voice note's first seconds, voice.rs): it is reported but never reaches the app in front
pub static ESC_TAKEN: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// Esc is Blurt's while a dictation listens (the Mac's Esc hotkey, held from the start to the stop): it cancels the
/// take and never reaches the app in front. Once the take stops it goes back to the app, as on the Mac — Esc then
/// still cancels the take on its way, with Undo, because it was likely meant for the app. (A voice edit on its way keeps it: the
/// island's Cancel says Esc.)
pub static ESC_DICTATION: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
/// The cancel key's modifier (record.dictation.cancel_key): 0 Esc alone, 1 Ctrl+Esc, 2 Shift+Esc — only that Esc is
/// kept from the app while a dictation listens.
pub static CANCEL_MODS: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(0);

/// The key is down now, as the system says (GetAsyncKeyState; VK_CONTROL 0x11 / VK_SHIFT 0x10 for either side).
pub fn held(vk: i32) -> bool {
    unsafe { (windows::Win32::UI::Input::KeyboardAndMouse::GetAsyncKeyState(vk) as u16 & 0x8000) != 0 }
}

fn modifiers_before_event() -> [u32; 8] {
    // WH_KEYBOARD_LL runs before Windows updates this key's asynchronous state. The trigger reconciles the
    // snapshot first, then applies the event itself. No allocation or extra messages on the hook thread.
    [vk::LWIN, vk::RWIN, vk::LSHIFT, vk::RSHIFT, vk::LCONTROL, vk::RCONTROL, vk::LMENU, vk::RMENU]
        .map(|code| if held(code as i32) { code } else { 0 })
}

fn cancel_esc_now() -> bool {
    match CANCEL_MODS.load(std::sync::atomic::Ordering::SeqCst) {
        1 => held(0x11),
        2 => held(0x10),
        _ => true,
    }
}
const VK_ESC: u32 = 0x1B;

/// Install the hook on its own thread; events arrive on `tx` until the app ends. Err when Windows refused the hook.
pub fn start(tx: Sender<KeyEvent>) -> Result<(), String> {
    if HOOK.set(Hook { tx }).is_err() {
        return Ok(());
    }
    let (ready_tx, ready_rx) = std::sync::mpsc::channel::<Result<(), String>>();
    std::thread::Builder::new()
        .name("dictation-keys".into())
        .spawn(move || unsafe {
            match SetWindowsHookExW(WH_KEYBOARD_LL, Some(hook_proc), None, 0) {
                Ok(_) => {
                    let _ = ready_tx.send(Ok(()));
                }
                Err(e) => {
                    let _ = ready_tx.send(Err(e.to_string()));
                    return;
                }
            }
            THREAD.store(GetCurrentThreadId(), std::sync::atomic::Ordering::SeqCst);
            let mut mouse: Option<HHOOK> = None;
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                if msg.hwnd.0.is_null() && msg.message == WM_WATCH_CLICKS {
                    match (msg.wParam.0 != 0, mouse.take()) {
                        (true, None) => mouse = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_proc), None, 0).ok(),
                        (true, on) => mouse = on,
                        (false, Some(h)) => {
                            let _ = UnhookWindowsHookEx(h);
                        }
                        (false, None) => {}
                    }
                    CLICKS.store(mouse.is_some(), std::sync::atomic::Ordering::SeqCst);
                    continue;
                }
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        })
        .map_err(|e| e.to_string())?;
    ready_rx
        .recv()
        .unwrap_or_else(|_| Err("hook thread ended".into()))
}

unsafe extern "system" fn hook_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 {
        let k = &*(lparam.0 as *const KBDLLHOOKSTRUCT);
        let injected = (k.flags.0 & LLKHF_INJECTED.0) != 0;
        if !(injected && (k.dwExtraInfo == INJECT_TAG || k.dwExtraInfo == PHONE_TAG))
            && !(k.vkCode == VK_LCONTROL.0 as u32 && k.scanCode == ALTGR_FAKE_CTRL_SCAN)
        {
            let msg = wparam.0 as u32;
            let down = msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN;
            let up = msg == WM_KEYUP || msg == WM_SYSKEYUP;
            if down || up {
                use std::sync::atomic::Ordering::SeqCst;
                if preview_key(k, down) {
                    return LRESULT(1);
                }
                let key = if EITHER_ALT.load(SeqCst) { Key::EitherAlt } else { Key::RightAlt };
                let lone_release = ALONE.lock().map(|mut a| a.key(key, k.vkCode, down)).unwrap_or(false);
                if let Some(h) = HOOK.get() {
                    let _ = h.tx.send(KeyEvent {
                        code: k.vkCode,
                        down,
                        tick_ms: k.time,
                        modifiers: modifiers_before_event(),
                    });
                }
                if lone_release {
                    // swallow this release and send mask + release again, so no menu bar opens (right Alt is an extended
                    // key, left Alt is not)
                    send_keys(&[
                        (VK_MASK, false, false),
                        (VK_MASK, true, false),
                        (k.vkCode as u16, true, k.vkCode == VK_RMENU.0 as u32),
                    ]);
                    return LRESULT(1);
                }
                if k.vkCode == VK_ESC && (ESC_TAKEN.load(SeqCst) || (ESC_DICTATION.load(SeqCst) && cancel_esc_now())) {
                    return LRESULT(1);
                }
            }
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}

/// Enter and Esc while a voice edit's rewrite is shown (edit.rs `PreviewKeys`).
static PREVIEW: std::sync::Mutex<PreviewKeys> = std::sync::Mutex::new(PreviewKeys::new());

fn front_window() -> isize {
    unsafe { GetForegroundWindow() }.0 as isize
}

/// Enter applies and Esc discards from now on, until something else is typed or clicked or another window comes to the front.
/// `touches`: when the window in front and its text were last known to be the edit's.
pub fn hold_preview(touches: u64) -> bool {
    PREVIEW.lock().map(|mut p| p.hold(front_window(), touches)).is_ok()
}

pub fn preview_held() -> bool {
    PREVIEW.lock().is_ok_and(|p| p.holds(front_window(), super::edit::touches()))
}

pub fn release_preview() {
    if let Ok(mut p) = PREVIEW.lock() {
        p.release();
    }
}

/// The key is the preview's: it doesn't reach the app, nor the trigger.
fn preview_key(k: &KBDLLHOOKSTRUCT, down: bool) -> bool {
    let alone = || ![0x10, 0x11, 0x12, vk::LWIN as i32, vk::RWIN as i32].into_iter().any(held);
    let Ok(mut p) = PREVIEW.lock() else { return false };
    match p.key(k.vkCode, down, alone(), k.time, front_window(), super::edit::touches()) {
        Kept::No => false,
        Kept::Yes => true,
        Kept::Apply => super::engine::preview_key(true),
        Kept::Discard => super::engine::preview_key(false),
    }
}

/// The hook's thread, for `watch_clicks`, and whether clicks are heard now.
static THREAD: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
static CLICKS: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
const WM_WATCH_CLICKS: u32 = WM_APP + 1;

/// Hear the mouse's buttons too, or stop: only while a voice edit could take back what is at the cursor (a click moves it). A
/// mouse hook sees every move of the pointer, so it isn't left standing.
pub fn watch_clicks(on: bool) {
    static ASKED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    use std::sync::atomic::Ordering::SeqCst;
    let thread = THREAD.load(SeqCst);
    if thread == 0 || ASKED.swap(on, SeqCst) == on {
        return;
    }
    if unsafe { PostThreadMessageW(thread, WM_WATCH_CLICKS, WPARAM(on as usize), LPARAM(0)) }.is_err() {
        ASKED.store(!on, SeqCst);
    }
}

pub fn hears_clicks() -> bool {
    CLICKS.load(std::sync::atomic::Ordering::SeqCst)
}

unsafe extern "system" fn mouse_proc(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code >= 0 && matches!(wparam.0 as u32, WM_LBUTTONDOWN | WM_RBUTTONDOWN | WM_MBUTTONDOWN | WM_XBUTTONDOWN) {
        let m = &*(lparam.0 as *const MSLLHOOKSTRUCT);
        // a button on the island isn't a click into the app (the window under it is the web view's: its root is ours)
        let mut pid = 0u32;
        GetWindowThreadProcessId(GetAncestor(WindowFromPoint(m.pt), GA_ROOT), Some(&mut pid));
        if pid != std::process::id() {
            super::edit::click();
        }
    }
    CallNextHookEx(None, code, wparam, lparam)
}

/// A shortcut's key (hotkeys.rs) as the hook reports it.
pub fn code_of(key: &str) -> Option<u32> {
    let one = |c: char| match c {
        'A'..='Z' | '0'..='9' => Some(c as u32),
        ';' => Some(0xBA),
        '=' => Some(0xBB),
        ',' => Some(0xBC),
        '-' => Some(0xBD),
        '.' => Some(0xBE),
        '/' => Some(0xBF),
        '`' => Some(0xC0),
        '[' => Some(0xDB),
        '\\' => Some(0xDC),
        ']' => Some(0xDD),
        '\'' => Some(0xDE),
        _ => None,
    };
    match key {
        "Space" => Some(0x20),
        "Tab" => Some(0x09),
        "Return" => Some(0x0D),
        "Left" => Some(0x25),
        "Up" => Some(0x26),
        "Right" => Some(0x27),
        "Down" => Some(0x28),
        _ if key.chars().count() == 1 => one(key.chars().next()?),
        _ => key.strip_prefix('F')?.parse::<u32>().ok().filter(|n| (1..=24).contains(n)).map(|n| 0x6F + n),
    }
}

/// Send (vk, key_up, extended) presses, tagged so the hook skips them.
pub fn send_keys(keys: &[(u16, bool, bool)]) -> bool {
    let inputs: Vec<INPUT> = keys
        .iter()
        .map(|&(vk, up, ext)| {
            let mut flags = KEYBD_EVENT_FLAGS(0);
            if up {
                flags |= KEYEVENTF_KEYUP;
            }
            if ext {
                flags |= KEYEVENTF_EXTENDEDKEY;
            }
            INPUT {
                r#type: INPUT_KEYBOARD,
                Anonymous: INPUT_0 {
                    ki: KEYBDINPUT {
                        wVk: VIRTUAL_KEY(vk),
                        wScan: 0,
                        dwFlags: flags,
                        time: 0,
                        dwExtraInfo: INJECT_TAG,
                    },
                },
            }
        })
        .collect();
    let n = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
    n as usize == inputs.len()
}

/// The double-tap window: the system's double-click time, 0.3–0.5 s (as on the Mac).
pub fn double_tap_window() -> f64 {
    let ms = unsafe { windows::Win32::UI::Input::KeyboardAndMouse::GetDoubleClickTime() };
    (ms as f64 / 1000.0).clamp(0.3, 0.5)
}

/// Seconds since boot, the hook's clock (for events the app makes itself, e.g. a timer).
pub fn now() -> f64 {
    // GetTickCount, not ...64: the hook's `time` is the same 32-bit clock
    unsafe { windows::Win32::System::SystemInformation::GetTickCount() as f64 / 1000.0 }
}
