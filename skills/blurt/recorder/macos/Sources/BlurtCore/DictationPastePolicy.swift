// Where dictated text goes (docs/design/dictation.md §Insert), and which microphone dictation listens with. Pure, so
// the rules are unit-tested (DictationPastePolicyTests).
//
// Paste: like Typeless, ⌘V goes to the app in front whenever it is another app and no password is being typed — also
// when its focused element isn't an Accessibility text role (WeChat's input box isn't one, nor are many Electron and
// web editors). The old rule ("the focused element must belong to the front app and not be a button or a list")
// refused those and left the text on the clipboard. Refused only when:
//   • there is no app in front;
//   • Blurt itself is in front (its own text views get a paste: action instead; panels get nothing);
//   • secure event input is on (IsSecureEventInputEnabled: a password field anywhere), or the focus is a secure field;
//   • Accessibility isn't granted (a posted ⌘V wouldn't arrive).
// The app in front at paste time is the one that counts, also when it isn't the one the take started in (2026-10-31,
// the founder: people speak while in A meaning to type into B — "I'm in A now, I'll put it in B"; Typeless does the
// same). Until then a switched app got a copy and a ⚠ "Not typed: you switched apps". A double tap's queued Return
// goes after the paste there too (DictationSendPolicy.queued; 2026-10-31, the founder: by the double tap the user is in
// the new app and sees what was recognised), and ⌥C / ⌥T paste into the app in front by the same rule (ScreenTextPaste).
// The user's clipboard is put back after the paste either way.
import Foundation

/// When a posted ⌘V has landed, and when the user's clipboard may come back (v0.9 dogfood). The clipboard used to come
/// back on a fixed 0.6 s timer and a double tap's Return waited for that timer: a slow app (a busy Electron chat, a
/// Mac under memory pressure) could read the clipboard after it was put back and paste — then send — the user's old
/// clipboard, and every send waited 0.6 s more than it needed. Now, where the field can be read, the text in it says
/// when the paste landed: Return goes at once and the clipboard comes back a moment later; where it can't (WeChat,
/// Electron), Return keeps the old 0.6 s (keys reach the app in order: Return after ⌘V) and the clipboard waits 1.5 s.
/// Return never waits longer than those 0.6 s: a readable field that never shows the text exactly (a rich-text or
/// Electron field that turns quotes or emoji into its own, or trims a space) only delays the clipboard (review).
public enum DictationPasteLanding {
    /// how often the field is read while waiting
    public static let poll = 0.03
    /// a readable field that never shows the text (it reformats it, or the paste went elsewhere): give up waiting
    public static let confirmTimeout = 1.5
    /// after the text is seen: the clipboard comes back this much later
    public static let restoreMargin = 0.15
    /// an unreadable field: Return after this (as before) …
    public static let unconfirmedReturn = 0.6
    /// … and the clipboard back after this
    public static let unconfirmedRestore = 1.5

    /// When a double tap's Return goes, `seen` s after ⌘V the field showed the text (nil: not seen, or unreadable):
    /// then, or after `unconfirmedReturn` at the latest.
    public static func returnAfter(seen: Double?) -> Double { min(seen ?? .infinity, unconfirmedReturn) }
    /// When the user's clipboard comes back: `restoreMargin` after the text was seen, else `unconfirmedRestore`.
    public static func restoreAfter(seen: Double?) -> Double { seen.map { $0 + restoreMargin } ?? unconfirmedRestore }

    /// The field's text shows the inserted text where the cursor was (`before` with `selection` replaced by it), or
    /// at least it grew by it and has it — a field may tidy spacing around it.
    public static func landed(before: String, selection: NSRange, now: String, inserted: String) -> Bool {
        let b = before as NSString, n = now as NSString
        guard !inserted.isEmpty, now != before else { return false }
        let loc = min(max(0, selection.location), b.length), len = min(max(0, selection.length), b.length - loc)
        if now == b.replacingCharacters(in: NSRange(location: loc, length: len), with: inserted) { return true }
        let ins = inserted as NSString
        if loc + ins.length <= n.length, n.substring(with: NSRange(location: loc, length: ins.length)) == inserted { return true }
        return n.length >= b.length - len + ins.length && now.contains(inserted)
    }
}

public enum DictationPastePolicy {
    public enum Decision: Equatable {
        /// ⌘V; `confirmed`: the focus is known to be a text field (else the island offers "Copy again")
        case paste(confirmed: Bool)
        /// Blurt is in front: its own text view (paste:), or nothing
        case own
        /// the text stays on the clipboard
        case copy(reason: String)
        /// nothing typed, nothing copied: the text waits in the history and on the island's Copy (a password field
        /// has the focus — text said there by accident shouldn't land on the clipboard, where clipboard managers
        /// keep it; v0.9 dogfood)
        case hold(reason: String)
    }

    public struct Situation: Equatable {
        public var hasFrontApp: Bool
        public var frontIsBlurt: Bool
        public var secureInput: Bool
        public var accessibility: Bool
        /// the focused element is a secure text field (AXSecureTextField role or subrole)
        public var focusSecure: Bool
        /// the focused element is a text field as far as Accessibility can tell (nil: no element could be read)
        public var focusIsText: Bool?
        /// the frontmost app is a terminal emulator whose whole window accepts pasted input even when Accessibility
        /// reports a non-text role (e.g. AXWindow in custom-rendered terminals such as Herdr, Ghostty, Alacritty, Kitty)
        public var frontIsTerminal: Bool

        public init(hasFrontApp: Bool, frontIsBlurt: Bool, secureInput: Bool, accessibility: Bool, focusSecure: Bool = false,
                    focusIsText: Bool? = nil, frontIsTerminal: Bool = false) {
            self.hasFrontApp = hasFrontApp; self.frontIsBlurt = frontIsBlurt; self.secureInput = secureInput
            self.accessibility = accessibility; self.focusSecure = focusSecure; self.focusIsText = focusIsText
            self.frontIsTerminal = frontIsTerminal
        }
    }

    public static func decide(_ s: Situation) -> Decision {
        guard s.hasFrontApp else { return .copy(reason: "no_front_app") }
        if s.frontIsBlurt { return .own }
        if s.secureInput || s.focusSecure { return .hold(reason: "secure_input") }
        guard s.accessibility else { return .copy(reason: "no_accessibility") }
        return .paste(confirmed: s.focusIsText == true)
    }

    /// True when Accessibility read a concrete non-text focus where ⌘V is likely to go nowhere (the desktop, a web
    /// page with nothing focused). Custom-rendered terminal apps often expose only `AXWindow` / `AXGroup` while
    /// accepting paste directly into the active terminal, so they are treated as unconfirmed rather than no-field.
    public static func isNoField(_ s: Situation) -> Bool {
        s.focusIsText == false && !s.frontIsTerminal
    }
}

/// ⌥C / ⌥T (docs/design/screen-text.md §Paste): whether the text read from the screen (or its translation) is also
/// ⌘V'd into the app in front. DictationPastePolicy decides, as for a dictation (WeChat's input box, Electron and web
/// editors that aren't an Accessibility text role get the paste), with one more refusal: a focus Accessibility reads
/// as something other than a text field (the desktop, a page with nothing focused) — dictation pastes there and keeps
/// the text on the island; the screen's text is on the clipboard already, so ⌘V into nothing would only beep. The app
/// in front when the text is ready is the one that counts, also when the user switched apps while it was read or
/// translated (2026-10-31, as a dictation's). The result stays on the clipboard whatever is decided (⌥C's design: a
/// copy the user made).
public enum ScreenTextPaste {
    public enum Decision: Equatable {
        /// ⌘V into the app in front
        case paste
        /// the clipboard only
        case copy(reason: String)
    }

    public static func decide(_ s: DictationPastePolicy.Situation) -> Decision {
        switch DictationPastePolicy.decide(s) {
        case .paste: return DictationPastePolicy.isNoField(s) ? .copy(reason: "no_field") : .paste
        case .own: return .copy(reason: "blurt_in_front")
        case .copy(let why), .hold(let why): return .copy(reason: why)
        }
    }

    /// What became of the result.
    public enum Outcome: String, Equatable {
        /// ⌘V went in and the field, read back, shows the text (DictationPasteLanding.landed)
        case pasted
        /// ⌘V went in but couldn't be confirmed: a field Accessibility can't read (WeChat), or one that didn't show
        /// the text within DictationPasteLanding.confirmTimeout — "Copied · ⌘V to paste", never a "Pasted" that may
        /// be untrue
        case unconfirmed
        /// no ⌘V (ScreenTextPaste.decide said copy)
        case copied
        /// ⌥T into a fixed language the text was in already: the original, copied as it is (never pasted)
        case alreadyInTarget = "already"
    }

    /// `pasted`: ⌘V was posted; `seen`: the field showed the text afterwards.
    public static func outcome(pasted: Bool, seen: Bool) -> Outcome {
        guard pasted else { return .copied }
        return seen ? .pasted : .unconfirmed
    }

    /// The card under the island with the whole text (ScreenTextCard), for ⌥C and ⌥T alike (2026-11-16, the founder:
    /// "if it went into a field, a card pinned under the notch is only in the way"): only when the text went nowhere
    /// but the clipboard. Pasted — confirmed or not — the text is where the user wanted it; the island's line says so.
    public static func showsCard(_ o: Outcome) -> Bool { o == .copied }

    /// The island's line (a Capture.strings key) for what happened to ⌥C's text or ⌥T's translation.
    public static func lineKey(_ o: Outcome, translate: Bool) -> String {
        switch o {
        case .pasted: return translate ? "capture.text.translation_pasted" : "capture.text.typed"
        case .unconfirmed: return "capture.text.copied_paste"
        case .copied: return translate ? "capture.text.translation_copied" : "capture.text.copied"
        case .alreadyInTarget: return "capture.text.already"
        }
    }
}

/// Whether a double tap of the dictation key may press Return (`record.dictation.double_tap_send`): only into another
/// app in front, never while secure input is on (a password field anywhere: Return would submit it), and only with
/// Accessibility (a posted key wouldn't arrive otherwise). Test builds never post it at all (DictationInsert.testMode).
public enum DictationSendPolicy {
    public enum Decision: Equatable { case press, skip(reason: String) }

    public static func decide(hasFrontApp: Bool, frontIsBlurt: Bool, secureInput: Bool, accessibility: Bool) -> Decision {
        guard hasFrontApp else { return .skip(reason: "no_front_app") }
        if frontIsBlurt { return .skip(reason: "blurt_in_front") }
        if secureInput { return .skip(reason: "secure_input") }
        guard accessibility else { return .skip(reason: "no_accessibility") }
        return .press
    }

    /// A double tap that came while its take was on its way: Return once the text is in — not when nothing was pasted
    /// (Return would send without it), not into a focus read as no text field (it would rename the selected file or
    /// follow a link). Also after a switch: the text went into the app in front and Return follows it there — by the
    /// double tap the user is in that app and sees what was recognised (2026-10-31, the founder). The checks of `decide`
    /// (secure input, Blurt in front …) still come when Return is pressed.
    public static func queued(pasted: Bool, noField: Bool) -> Decision {
        guard pasted else { return .skip(reason: "not_pasted") }
        if noField { return .skip(reason: "no_field") }
        return .press
    }
}

/// Which microphone dictation opens (`record.dictation.builtin_mic`). AirPods and other Bluetooth headsets switch to
/// their call profile (HFP) when their mic opens: ~1 s with no audio — the start of what was said is lost — and the
/// music in them drops to call quality while dictating. The Mac's own mic is ready at once, at the price of being
/// farther from the mouth (more room, less voice). Automatic (unset): the built-in mic when the default input is
/// Bluetooth; `true`: always the built-in one when there is one; `false`: always the default input.
public enum DictationMicChoice {
    public static func useBuiltIn(setting: Bool?, defaultIsBluetooth: Bool, builtInAvailable: Bool) -> Bool {
        guard builtInAvailable else { return false }
        return setting ?? defaultIsBluetooth
    }
}

/// Whether macOS's global `IsSecureEventInputEnabled()` reflects a real active password field rather than a stale
/// `loginwindow` lock left behind after Touch ID unlock (a known macOS bug where `kCGSSessionSecureInputPID` stays
/// pinned to `loginwindow` even while the desktop is unlocked and another app is frontmost).
/// Fail-safe: returns `true` whenever the holder is unknown, matches the frontmost app, is any non-`loginwindow`
/// process (e.g. `SecurityAgent`, 1Password, Terminal Secure Keyboard Entry), or the screen is locked.
public enum SecureInputPolicy {
    public static func isActive(enabled: Bool, holderPID: Int32?, holderBundle: String?, holderName: String?,
                                frontPID: Int32?, screenLocked: Bool) -> Bool {
        guard enabled else { return false }
        if screenLocked { return true }
        guard let hp = holderPID, hp > 0, let fp = frontPID, fp > 0 else { return true }
        if hp == fp { return true }
        let isLoginWindow = holderBundle == "com.apple.loginwindow"
            || holderName?.lowercased() == "loginwindow"
        return !isLoginWindow
    }
}
