// Dictation's trigger (docs/design/dictation.md): a modifier key alone — Fn (default), right ⌥, either ⌥, right ⌘ or
// right ⌃ — which Carbon hotkeys can't register, read from an event tap (flagsChanged, keyDown, mouse down); or a
// combination or an F-key (⌃Space, F5), which comes as a Carbon hot key's pressed / released. This is the pure part:
// events with timestamps in, start / stop / cancel out. No AppKit, no timers — the caller asks for a tick at
// `deadline` (hold's 250 ms, auto's 500 ms) — so every sequence is unit-testable (Tests/BlurtCoreTests/DictationTriggerTests).
//
//   auto mode (default) a short tap starts hands-free and the next clean press stops it; held alone past `autoHold`
//                       (500 ms) it is push-to-talk instead: it starts then, and letting go stops. Like Typeless.
//   tap mode            a clean tap starts, the next clean tap stops. Clean = the key went down and up within
//                       `tapMax` (400 ms) with no other key, modifier or click in between, and no other modifier
//                       held when it went down — so the key as a modifier (⌥-letter, ⌥V, Fn-←) never triggers.
//   hold mode           held alone for `holdMin` (250 ms) starts; letting go stops; another key or a click joining
//                       in cancels (the user is typing a shortcut, not talking).
//   all                 Esc cancels a dictation in progress; `arm` on a clean key-down (warm the models, open the mic
//                       early); `armedDown` says whether that press can still start (else the app closes the mic).
//   double tap          (`doubleTap`, on by default) two clean taps, the second going down within `doubleTapWindow`
//                       of the first one's release, say `.send`: the app presses Return. The window is 0.65 s
//                       (`sendWindow`, the founder 2026-11-21: a finger's double tap after a stop ran 0.64 s and started
//                       a take instead of sending; it was the double-click interval clamped to 0.3–0.5 s). For the send
//                       gesture only: ⇧ / ⌘ keep their own 350 ms. The first tap still does what it always did, at once (no waiting for a second one):
//                         • it started a dictation (idle, auto / tap mode) → the second one cancels it (`.cancel`,
//                           nothing kept) and sends: Return in the app in front;
//                         • it stopped one (hands-free) → the second one sends: the app presses Return once the
//                           paste has landed — "dictate, then send";
//                         • it did nothing (hold mode, a tap right after a take ended by itself, the first tap after
//                           push-to-talk) → the second one sends.
//                       Push-to-talk: letting go stops it, and a double tap right after sends (release, tap, tap: a
//                       tap within the window of the release does nothing by itself) — what the help text says.
//                       A near miss — the stop tap went down within `nearMissWindow` (0.8 s) of the start tap's
//                       release — sets `quickStop`: the app sends instead of saying "nothing heard" when nothing was.
//                       The second press opens no mic when it can only send; held instead, it is push-to-talk as usual.
//   pending             (`pending`: the app sets it while the last take is still being transcribed, polished or
//                       pasted) a press is a press as when idle: once the double-tap window of the stop tap has passed,
//                       a tap starts the next take at once (the app pastes in order); within it, it is the double tap's
//                       second one and sends after the paste. Esc then cancels the take on its way (`.cancel`).
//   bounces             a tap within the double-tap window of a send does nothing (a third tap of a quick double tap
//                       never starts a take); for 2 s after a take ended by itself (the 30-minute limit,
//                       `endedByItself`) the next tap does nothing either: it was meant as the stop.
//   misses              (`miss`) a clean press the mode doesn't use — hold mode let go before `holdMin`, tap mode held
//                       past `tapMax` — is reported, so the app can say how to start in that mode.
//   repeats             the key reported down again while it is down (two listeners, a repeat) is the same press; a
//                       Globe keyDown (kVK 179, which some keyboards send with the Fn change) is part of the Fn press.
//   style               (docs/design/dictation-styles.md §3.2) ⇧ double-tapped alone while dictating says
//                       `.style`: the app toggles Structured for this take (one ⇧, or two too far apart, is nothing).
//                       In push-to-talk too: a lone ⇧ is the one key that joins in without cancelling (⇧ with
//                       another key still cancels, as any shortcut does).
//                       A click on Blurt's own island (`.islandClick`: the app tells which clicks land there) is the
//                       same toggle and never cancels. ⇧ with the start press (Fn+⇧) is a modifier like any other:
//                       a shortcut, never a start (Fn+⇧+← selects to the line start).
//   translate           (docs/design/dictation-translate.md) ⌘ — either one — double-tapped alone while dictating
//                       says `.translate`: the app turns translation on or off for this take. Like ⇧, it joins
//                       push-to-talk without cancelling it; ⌘ with a key (⌘V) is a shortcut and cancels as before.
//                       `record.dictation.modifier_tap` puts both keys on a single tap instead (default: double).
//                       With right ⌘ as the dictation key only the left one counts.
//                       Input methods never use a lone ⌘, so it passes on to the app untouched. A click on the island's
//                       left half (`.islandTranslateClick`) is the same toggle.
//   combination         (`.press`) its own modifiers are part of the press, whatever order the fingers leave in: they
//                       never cancel push-to-talk or break a double tap. Between presses ⇧ and ⌘ still ask for their
//                       toggles, also when the combination has one of them.
import Carbon.HIToolbox
import Foundation

public struct DictationTrigger {
    /// record.dictation.key, as stored: "fn", "right_option", "either_option", "right_command", "right_control", or a
    /// combination ("ctrl+Space", "F5": KeyCombo.spec).
    public enum Key: Hashable, RawRepresentable {
        /// Fn / 🌐 (the default), right ⌥, or either ⌥ — left or right, whichever is tapped alone; right ⌘, right ⌃
        case fn, rightOption, eitherOption, rightCommand, rightControl
        /// an F-key alone, or a key with modifiers
        case combo(KeyCombo)

        /// The modifiers a picker lists, Fn first.
        public static let modifiers: [Key] = [.fn, .rightOption, .eitherOption, .rightCommand, .rightControl]

        public var rawValue: String {
            switch self {
            case .fn: return "fn"
            case .rightOption: return "right_option"
            case .eitherOption: return "either_option"
            case .rightCommand: return "right_command"
            case .rightControl: return "right_control"
            case .combo(let c): return c.spec
            }
        }
        public init?(rawValue: String) {
            if let k = Key.modifiers.first(where: { $0.rawValue == rawValue }) { self = k; return }
            guard let c = KeyCombo.parse(rawValue), !c.isEscape else { return nil }
            self = .combo(c)
        }
        public var combo: KeyCombo? { if case .combo(let c) = self { return c }; return nil }

        /// kVK_RightOption 61, kVK_Option (left) 58, kVK_Function 63, kVK_RightCommand 54, kVK_RightControl 62 (a
        /// combination: none, its modifiers are not the key)
        public var keyCodes: Set<Int> {
            switch self {
            case .rightOption: return [61]
            case .fn: return [63]
            case .eitherOption: return [58, 61]
            case .rightCommand: return [54]
            case .rightControl: return [62]
            case .combo: return []
            }
        }
        /// keyDowns that belong to the key's own press: the Globe key's (179) on keyboards that send one with Fn
        var ownKeyDowns: Set<Int> { self == .fn ? [179] : [] }
        /// A modifier of the combination, either side (with an F-key, Fn too: most keyboards need it to type one).
        func ownsModifier(_ code: Int) -> Bool {
            guard let c = combo else { return false }
            switch code {
            case 54, 55: return c.mods & cmdKey != 0
            case 56, 60: return c.mods & shiftKey != 0
            case 58, 61: return c.mods & optionKey != 0
            case 59, 62: return c.mods & controlKey != 0
            case 63: return c.isFunctionKey
            default: return false
            }
        }
        /// A modifier's flags: its own device bit (NX_DEVICE…KEYMASK; Fn: NX_SECONDARYFNMASK), the other side's, and the
        /// bit that says either is down (kCGEventFlagMask…).
        private static func bits(_ code: Int) -> (own: UInt64, other: UInt64, any: UInt64) {
            switch code {
            case 61: return (0x40, 0x20, 0x8_0000)
            case 58: return (0x20, 0x40, 0x8_0000)
            case 54: return (0x10, 0x08, 0x10_0000)
            case 55: return (0x08, 0x10, 0x10_0000)
            case 62: return (0x2000, 0x01, 0x4_0000)
            case 59: return (0x01, 0x2000, 0x4_0000)
            default: return (0x80_0000, 0, 0x80_0000)
            }
        }
        /// The key going down or up as a keyboard would say it, for a press that came from somewhere else (the iPhone
        /// remote): the same event, so the same tap, hold and double-tap rules apply.
        public func event(down: Bool, time: Double) -> Event {
            guard let code = keyCodes.sorted().first else { return .press(down: down, time: time) }
            let b = Key.bits(code)
            return .flags(keyCode: code, flags: down ? b.own | b.any : 0, time: time)
        }
        /// Whether `flags` say the key `code` went down. A real keyboard sets the device bit of the side pressed; an
        /// event another program posts (remote-control apps — UU Remote, ToDesk, Jump Desktop — that map a remote
        /// keyboard onto this Mac, issue #39) often carries only the device-independent bit (kCGEventFlagMaskAlternate):
        /// with neither side's bit set, that bit is the press.
        public static func isDown(_ code: Int, _ flags: UInt64) -> Bool {
            let b = bits(code)
            return flags & b.own != 0 || flags & b.other == 0 && flags & b.any != 0
        }
        /// Other modifiers that make a press of `code` "not alone": every other one, the same one's other side included.
        static func otherMods(_ code: Int) -> UInt64 {
            let b = bits(code)
            return (0x10_0000 | 0x4_0000 | 0x2_0000 | 0x8_0000 | 0x80_0000) & ~b.any | b.other
        }
    }
    /// auto (the default): a tap is hands-free, a hold is push-to-talk; tap: tap / tap; hold: push-to-talk only
    public enum Mode: String, CaseIterable { case auto, tap, hold }
    public enum Output: Equatable {
        case arm, start, stop, cancel
        /// a double tap: press Return in the app in front (after the paste, when a dictation just stopped)
        case send
        /// ⇧ double-tapped alone (or a click on the island) while dictating: toggle Structured for this take
        case style
        /// ⌘ double-tapped alone (or a click on the island's left half) while dictating: translation on or off (one tap
        /// when the setting says single)
        case translate
    }
    public enum Event: Equatable {
        /// a modifier changed (CGEvent flagsChanged): its keyCode and the flags after the change
        case flags(keyCode: Int, flags: UInt64, time: Double)
        /// the dictation key went down or up, when it is a combination (a Carbon hot key)
        case press(down: Bool, time: Double)
        case keyDown(keyCode: Int, time: Double)
        case mouseDown(time: Double)
        /// a click on Blurt's own island (the app checks where a mouse-down landed): never cancels push-to-talk
        case islandClick(time: Double)
        /// …on its left half (Peep's ear): the translate toggle
        case islandTranslateClick(time: Double)
        /// the caller's timer, at or after `deadline`
        case tick(time: Double)
    }

    public static let escape = 53
    /// kVK_Shift, kVK_RightShift
    public static let shiftCodes: Set<Int> = [56, 60]
    static let shiftMask: UInt64 = 0x2_0000
    /// a lone ⇧ held longer than this is not a toggle (a finger resting on it); a lone ⌘ the same
    public var shiftTapMax = 1.0
    /// kVK_RightCommand, kVK_Command
    public static let commandCodes: Set<Int> = [54, 55]

    /// How a modifier alone while dictating asks for its toggle (structured / translate): a double tap (the default)
    /// or a single tap (record.dictation.modifier_tap; per-key override modifier_tap_shift / modifier_tap_command).
    public enum ModifierTap: String, CaseIterable {
        case single, double
    }
    /// the second tap must go down within this long of the first one's (350 ms: macOS's double-click interval × 0.7,
    /// quick enough to feel instant, wide enough for a deliberate double tap)
    public var modifierDoubleTapWindow = DictationTrigger.shippedDoubleTapWindow
    /// after a toggle fires, this long before the same key can ask again (a held key's repeat, a nervous double tap)
    public var modifierCooldown = DictationTrigger.shippedModifierCooldown
    /// What Blurt ships with for both ⇧ (Structured) and ⌘ (Translate) — and for a voice note's ⇧ — a double tap 350 ms
    /// wide with a 500 ms cooldown. One gesture for both keys: one key on a tap and the other on a double tap is what
    /// confuses people. A lone tap was too easy to hit during a take. record.dictation.modifier_tap puts both back on
    /// "single" (modifier_tap_shift / modifier_tap_command override one key).
    public static let shippedModifierTap: ModifierTap = .double
    public static let shippedDoubleTapWindow = 0.35
    public static let shippedModifierCooldown = 0.5
    /// the mode for each key (the app sets these; the struct itself defaults both to .single, the old behaviour, so a
    /// bare trigger in a test means the pre-double-tap one)
    public var modifierTapShift: ModifierTap = .single
    public var modifierTapCommand: ModifierTap = .single

    /// Another key: a press of the old one in progress is forgotten (its release isn't this key's).
    public var key: Key { didSet { if key != oldValue { state = .idle } } }
    public var mode: Mode
    public var tapMax = 0.4
    public var holdMin = 0.25
    /// auto mode: shorter than this is a tap (hands-free); held alone this long is push-to-talk
    public var autoHold = 0.5     // 0.3 until 2026-12-09: "press Fn, then talk" presses ran past it and ended at the release
    /// Two quick taps press Return (record.dictation.double_tap_send, on by default).
    public var doubleTap = true
    /// the second tap must go down within this long of the first one's release (`sendWindow`)
    public var doubleTapWindow = DictationTrigger.sendWindow
    /// a stop tap going down this soon after the start tap's release is a near miss of a double tap (`quickStop`)
    public var nearMissWindow = 0.8
    /// The last take is still on its way (transcribing, polishing, pasting; the app sets it): Esc cancels it. A press
    /// starts the next take as usual.
    public var pending = false
    /// A press the mode doesn't use, set when it comes up (nil: none): the app says how this mode starts.
    public enum Miss: Equatable {
        /// hold mode: let go before `holdMin` (a tap) — this mode is push-to-talk
        case tappedInHoldMode
        /// tap mode: held past `tapMax` — this mode starts with a tap
        case heldInTapMode
    }
    public private(set) var miss: Miss?
    /// The miss, once: read and cleared together, so the keys and clicks that follow don't report it again.
    public mutating func takeMiss() -> Miss? {
        defer { miss = nil }
        return miss
    }

    /// The double tap's window (the send gesture): a Fn tap with the little finger is slower than a click — real
    /// double taps after a stop ran 0.32–0.64 s — and two separate taps (stop, then the next take) are further apart
    /// than this. It no longer follows macOS's double-click interval (0.5 s by default: a 0.64 s double tap started a
    /// take instead of sending, dogfood 1.1.0).
    public static let sendWindow = 0.65

    private enum State: Equatable {
        case idle
        case down(at: Double, clean: Bool, code: Int)
        case holding
        case waitRelease          // push-to-talk cancelled while still held: ignore until the key comes up
    }
    private var state: State = .idle
    /// the key code that went down last (either-⌥: which side)
    private var holdingCode = 0
    /// What the last clean tap did (or that push-to-talk was let go), and when it came up: a tap soon after it is a
    /// double tap's second one (after a release: its first one).
    private enum TapDid { case started, stopped, released, nothing, sent }
    private var lastTap: (did: TapDid, up: Double)?
    /// The press now down is the second tap of a double tap (if it comes up quickly): what the first one did.
    private var second: TapDid?
    /// the press now down only ends a bounce (soon after a send, or after a take ended by itself): a tap of it does
    /// nothing
    private var pressQuiet = false
    /// …because a take had just ended by itself (its tap can still be a double tap's first one)
    private var pressAfterEnd = false
    /// a take ended by itself (`endedByItself`): a tap before this does nothing
    private var quietUntil: Double?
    /// when the tap that started the dictation in progress came up (hands-free): the near-miss window counts from it
    private var startTapUp: Double?
    /// ⇧ went down while dictating, alone so far: its release toggles the style
    private var shiftDownAt: Double?
    /// ⌘ went down while dictating, alone so far: its release toggles translation
    private var commandDownAt: Double?
    /// modifier double-tap state: which key tapped first and when, and when the cooldown after a fire ends
    private var modifierLastTap: (code: Int, t: Double)?
    private var modifierCooldownUntil: Double = 0
    /// Dictating, as far as the trigger knows (the app calls `reset` when it ends one itself).
    public private(set) var active = false
    /// The dictation in progress was started by holding the key (hold mode, or auto held past `autoHold`): it ends
    /// when the key comes up, so it has no "nothing said" timeout.
    public private(set) var pushToTalk = false
    /// The `.stop` just given came from a tap soon after the start tap (`nearMissWindow`): a double tap that was a
    /// little slow. The app sends Return instead when nothing was heard.
    public private(set) var quickStop = false

    public init(key: Key = .fn, mode: Mode = .auto) {
        self.key = key
        self.mode = mode
    }

    /// How long the key must be held alone to start push-to-talk (nil: tap mode has no hold).
    private var holdThreshold: Double? {
        switch mode {
        case .hold: return holdMin
        case .auto: return autoHold
        case .tap: return nil
        }
    }

    /// When hold / auto mode wants a `.tick` (the key has been down alone this long), nil otherwise. Tap mode wants
    /// one at `tapMax` too: a press held past it is said while the key is still down (`heldInTapMode`), so the user
    /// lets go before talking into a take that won't start.
    public var deadline: Double? {
        if let h = holdThreshold, case let .down(at, clean, _) = state, clean, !active { return at + h }
        if mode == .tap, !heldMissSaid, case let .down(at, clean, _) = state, clean, !active, !pressQuiet { return at + tapMax }
        return nil
    }
    /// this press's `heldInTapMode` was already reported while it was down (not again when it comes up)
    private var heldMissSaid = false

    /// The key is down alone and nothing has started yet: what `.arm` said may still become a `.start`. The app opens
    /// the microphone on `.arm` (so the first words aren't lost while the trigger waits for the key to come up) and
    /// closes it again as soon as this turns false without a start — the press became a shortcut (Fn-←, ⌥A), a click
    /// joined in, or it was let go too early or too late.
    public var armedDown: Bool {
        if case let .down(_, clean, _) = state { return clean && !active && !pressQuiet }
        return false
    }

    /// The key is down alone so far, whatever its release will do: another key now makes it a shortcut.
    public var undecided: Bool { if case .down(_, true, _) = state { return true }; return false }

    /// The dictation ended or was started some other way (a menu, the island, a time limit), or the app couldn't
    /// start the one the trigger asked for. `keepTap`: the tap that asked is still the first of a double tap (a start
    /// refused because a recording has the mic still lets the second tap send — Return needs no mic).
    public mutating func reset(active a: Bool, keepTap: Bool = false) {
        active = a
        pushToTalk = false
        shiftDownAt = nil
        commandDownAt = nil
        modifierLastTap = nil
        modifierCooldownUntil = 0
        quickStop = false
        startTapUp = nil
        if !keepTap { lastTap = nil }
        second = nil
        quietUntil = nil
        if !a { settle() }
    }

    /// The take ended by itself (the time limit) at `t`: the user's next tap, while the island still says so, was
    /// meant as its stop — it does nothing instead of starting a new take (v0.9 dogfood: a tap 2–4 s later started one
    /// under "dictation ended", listening ears and that line at once).
    public mutating func endedByItself(at t: Double) {
        reset(active: false)
        quietUntil = t + DictationTrigger.limitGrace
    }

    /// How long after the time limit a tap is the late stop: as long as the island's line about it shows.
    public static let limitGrace = 4.0

    /// A cancel that is a shortcut, not a cancelled dictation: another key (not Esc) or a click joined push-to-talk
    /// within its first second, before any piece of it was cut for transcription — said quietly (no "Cancelled").
    public static func joinedEarly(esc: Bool, listening: Bool, elapsed: Double, finalPieces: Int) -> Bool {
        !esc && listening && elapsed < 1.0 && finalPieces == 0
    }

    /// Not dictating any more: a key still held is waited out (its release must not start or stop anything).
    private mutating func settle() {
        if state == .holding { state = .waitRelease } else if case .down = state { state = .idle }
    }

    public mutating func handle(_ e: Event) -> [Output] {
        switch e {
        case let .flags(code, _, _) where key.ownsModifier(code):
            return ownModifier(e, code)
        case let .press(down, t):
            return down ? keyDown(DictationTrigger.comboCode, alone: true, t) : keyUp(t)
        case let .flags(code, flags, t):
            if DictationTrigger.shiftCodes.contains(code) {
                return shiftChanged(down: flags & DictationTrigger.shiftMask != 0, t)
            }
            if DictationTrigger.commandCodes.contains(code), !key.keyCodes.contains(code), active, state == .holding || state == .idle {
                return commandChanged(down: Key.isDown(code, flags), t)
            }
            if key.keyCodes.contains(code) {
                // either-⌥: the other side going down or up while one is held is another key, not this one
                if case let .down(_, _, held) = state, held != code { return otherInput(t) }
                if state == .holding, holdingCode != code { return otherInput(t) }
                return Key.isDown(code, flags) ? keyDown(code, alone: flags & Key.otherMods(code) == 0, t) : keyUp(t)
            }
            return otherInput(t)
        case let .keyDown(code, t):
            if code == DictationTrigger.escape && active {
                active = false
                pushToTalk = false
                lastTap = nil
                startTapUp = nil
                settle()
                return [.cancel]
            }
            // the take on its way (transcribing, polishing, pasting): Esc throws it away
            if code == DictationTrigger.escape && pending && state == .idle { lastTap = nil; return [.cancel] }
            // the Globe key's own keyDown while it is down (or just coming up) is the same press, not a shortcut
            if key.ownKeyDowns.contains(code) { return [] }
            // the combination's key held down repeats: the same press
            if let c = key.combo, c.code == code, state != .idle { return [] }
            return otherInput(t)
        case let .mouseDown(t):
            return otherInput(t)
        case .islandClick:
            return active ? [.style] : []
        case .islandTranslateClick:
            return active ? [.translate] : []
        case let .tick(t):
            return tick(t)
        }
    }

    /// the press of a combination, in `State.down`
    private static let comboCode = -1

    /// One of the combination's own modifiers changed: part of its press, so it never spoils one, cancels push-to-talk
    /// or comes between two taps. While a take listens hands-free, ⇧ and ⌘ between presses are the toggles they always are.
    private mutating func ownModifier(_ e: Event, _ code: Int) -> [Output] {
        guard case let .flags(_, flags, t) = e, state == .idle else { return [] }
        let tap = lastTap, up = startTapUp
        defer { lastTap = tap; startTapUp = up }
        if DictationTrigger.shiftCodes.contains(code) { return shiftChanged(down: flags & DictationTrigger.shiftMask != 0, t) }
        if DictationTrigger.commandCodes.contains(code), active { return commandChanged(down: Key.isDown(code, flags), t) }
        return otherInput(t)
    }

    private mutating func keyDown(_ code: Int, alone: Bool, _ t: Double) -> [Output] {
        if state == .holding || state == .waitRelease { return [] }        // a repeat of what we know
        if case let .down(_, _, held) = state, held == code { return [] }   // the same press reported again
        state = .down(at: t, clean: alone, code: code)
        heldMissSaid = false
        holdingCode = code
        second = nil
        shiftDownAt = nil                   // the key joined a ⇧ that was down: no toggle when ⇧ comes up
        commandDownAt = nil                 // … nor a ⌘
        modifierLastTap = nil
        miss = nil
        let bounce = lastTap.map { $0.did == .sent && t - $0.up <= doubleTapWindow } ?? false
        let afterEnd = quietUntil.map { t < $0 } ?? false
        quietUntil = nil
        pressQuiet = alone && !active && (bounce || afterEnd)
        pressAfterEnd = pressQuiet && afterEnd
        if doubleTap, alone, !pressQuiet, let l = lastTap, t - l.up <= doubleTapWindow { second = l.did }
        lastTap = nil
        // a second tap can only send (or cancel the dictation the first one started): no mic for it; nor for a press
        // that only ends a bounce
        if second != nil || pressQuiet { return [] }
        return alone && !active ? [.arm] : []
    }

    /// How long a press may last and still be a tap.
    private var tapLimit: Double {
        switch mode {
        case .tap: return tapMax
        case .auto: return autoHold
        case .hold: return holdMin
        }
    }

    private mutating func keyUp(_ t: Double) -> [Output] {
        let was = state
        state = .idle
        let first = second
        second = nil
        let quiet = pressQuiet, afterEnd = pressAfterEnd
        pressQuiet = false
        pressAfterEnd = false
        quickStop = false
        // the second tap of a double tap: send (cancelling the dictation the first one started)
        if let f = first, case let .down(at, clean, _) = was, clean, t - at <= tapLimit {
            if f == .started && active {
                active = false
                pushToTalk = false
                startTapUp = nil
                lastTap = (.sent, t)
                return [.cancel, .send]
            }
            // push-to-talk was just let go: this is the double tap's first tap
            if f == .released { lastTap = (.nothing, t); return [] }
            lastTap = (.sent, t)
            return [.send]
        }
        // a tap soon after a send, or right after a take ended by itself: nothing (after the end it can still be a
        // double tap's first one)
        if quiet, case let .down(at, clean, _) = was, clean, t - at <= tapLimit {
            if afterEnd { lastTap = (.nothing, t) }
            return []
        }
        switch (mode, was) {
        case let (.tap, .down(at, clean, _)):
            guard clean, t - at <= tapMax else {
                if clean, !active, !heldMissSaid { miss = .heldInTapMode }
                return []
            }
            active.toggle()
            lastTap = (active ? .started : .stopped, t)
            if active { startTapUp = t } else { stopped(at: at) }
            return [active ? .start : .stop]
        case let (.auto, .down(at, clean, _)):
            guard clean else { return [] }
            if active {                     // hands-free: the next clean press stops it, however long
                active = false
                pushToTalk = false
                lastTap = (.stopped, t)
                if t - at <= tapLimit { stopped(at: at) } else { startTapUp = nil; shiftDownAt = nil }
                return [.stop]
            }
            guard t - at < autoHold else { return [] }      // held past the threshold with no tick: never started
            active = true
            pushToTalk = false
            startTapUp = t
            lastTap = (.started, t)
            return [.start]
        case (.hold, .holding), (.auto, .holding):
            active = false
            pushToTalk = false
            shiftDownAt = nil
            startTapUp = nil
            lastTap = (.released, t)
            return [.stop]
        case let (.hold, .down(at, clean, _)):
            // let go before 250 ms: nothing said — but it can be the first tap of a double tap
            if clean, t - at < holdMin { lastTap = (.nothing, t); miss = .tappedInHoldMode }
            return []
        default:            // a dirty tap, a release we wait out
            return []
        }
    }

    /// A hands-free dictation stopped by a tap that went down at `at`: a near miss of a double tap when that was soon
    /// after the start tap came up.
    private mutating func stopped(at: Double) {
        shiftDownAt = nil
        if let up = startTapUp, at - up <= nearMissWindow, doubleTap { quickStop = true }
        startTapUp = nil
    }

    /// Another key, modifier or click: a tap in progress is no longer clean; push-to-talk is cancelled. Nor is the
    /// next tap the second of a double tap (or a near miss of one).
    private mutating func otherInput(_ t: Double) -> [Output] {
        lastTap = nil
        startTapUp = nil
        shiftDownAt = nil                   // ⇧ with another key: a shortcut (or a capital), not the style toggle
        commandDownAt = nil                 // ⌘ with another key (⌘V): a shortcut, not the translate toggle
        modifierLastTap = nil
        switch state {
        case let .down(at, _, code):
            if holdThreshold != nil, let out = holdIfDue(at: at, t) { return out + otherInput(t) }   // held long enough: started, and now joined
            state = .down(at: at, clean: false, code: code)
            return []
        case .holding:
            state = .waitRelease
            active = false
            pushToTalk = false
            return [.cancel]
        default:
            return []
        }
    }

    private mutating func tick(_ t: Double) -> [Output] {
        if mode == .tap, !heldMissSaid, !pressQuiet, case let .down(at, clean, _) = state, clean, !active, t - at > tapMax {
            heldMissSaid = true
            miss = .heldInTapMode
            return []
        }
        guard holdThreshold != nil, case let .down(at, clean, _) = state, clean, !active else { return [] }
        return holdIfDue(at: at, t) ?? []
    }

    /// Hold / auto mode: the key has been down alone for the threshold by `t` → push-to-talk starts (the other
    /// input, if any, came later).
    private mutating func holdIfDue(at: Double, _ t: Double) -> [Output]? {
        guard let h = holdThreshold, case let .down(_, clean, _) = state, clean, !active, t - at >= h else { return nil }
        state = .holding
        pressQuiet = false
        active = true
        pushToTalk = true
        second = nil
        return [.start]
    }

    /// ⇧ went down or up. While dictating, alone (`modifierChanged`): the style toggle (push-to-talk is not cancelled
    /// by it). Otherwise ⇧ is any other modifier.
    private mutating func shiftChanged(down: Bool, _ t: Double) -> [Output] {
        if active, state == .holding || state == .idle {
            return modifierChanged(code: 56, down: down, t, output: .style, tapMode: modifierTapShift)
        }
        if state == .waitRelease { return [] }
        return otherInput(t)
    }

    /// ⌘ went down or up while dictating (hands-free or push-to-talk): alone and let go within `shiftTapMax`, the
    /// translate toggle. A key while it is down makes it a shortcut (`otherInput`).
    private mutating func commandChanged(down: Bool, _ t: Double) -> [Output] {
        if active, state == .holding || state == .idle {
            return modifierChanged(code: 55, down: down, t, output: .translate, tapMode: modifierTapCommand)
        }
        if state == .waitRelease { return [] }
        return otherInput(t)
    }

    /// The shared logic for ⇧ and ⌘ while dictating — and for a voice note's ⇧ (`LoneShift` mirrors it): a single tap
    /// (its release fires) or a double tap within `modifierDoubleTapWindow` (the second press fires), with a
    /// `modifierCooldown` after a fire. The press time is kept either way so a ⇧⌘ chord reads as neither (a chord
    /// clears the tap in progress rather than being counted as its first tap).
    private mutating func modifierChanged(code: Int, down: Bool, _ t: Double, output: Output, tapMode: ModifierTap) -> [Output] {
        if down {
            lastTap = nil
            startTapUp = nil
            // chord with the other modifier already down: neither toggle
            let otherDown = code == 56 ? commandDownAt != nil : shiftDownAt != nil
            if code == 56 { commandDownAt = nil } else { shiftDownAt = nil }
            if otherDown {
                modifierLastTap = nil
                return []
            }
            if code == 56 { shiftDownAt = t } else { commandDownAt = t }
            switch tapMode {
            case .single:
                modifierLastTap = nil
            case .double:
                if t < modifierCooldownUntil { modifierLastTap = nil; return [] }
                if let l = modifierLastTap, l.code == code, t - l.t <= modifierDoubleTapWindow {
                    // the second tap's down: fire now (its release will come soon; no need to wait for it)
                    modifierLastTap = nil
                    modifierCooldownUntil = t + modifierCooldown
                    return [output]
                }
                modifierLastTap = (code, t)
            }
            return []
        }
        // up
        defer { if code == 56 { shiftDownAt = nil } else { commandDownAt = nil } }
        guard tapMode == .single, let d = (code == 56 ? shiftDownAt : commandDownAt), t - d <= shiftTapMax else { return [] }
        return [output]
    }
}

extension DictationTrigger {
    /// A compact script of events for tests and the app's test hook (`dictation keys …`), one token per event,
    /// times in ms: "ropt-down@0 ropt-up@120", "fn-down@0 tick@500 fn-up@900", "ropt-down@0 key:9@50 ropt-up@90",
    /// "click@40", "island@40" (a click on Blurt's island), "island-translate@40" (on its left half), "esc@500",
    /// "shift-down@0 shift-up@10". Modifier tokens: ropt, lopt, fn, shift, rshift, cmd, rcmd, ctrl, rctrl; hot-down / hot-up is the
    /// combination chosen as the key; propt / plopt are
    /// ⌥ as a remote-control app posts it (no left / right device bit).
    public static func parse(_ script: String, holding: Set<String> = []) -> [Event] {
        var held = holding
        let bits: [String: (code: Int, mask: UInt64)] = [
            "rctrl": (62, 0x4_0000 | 0x2000), "ropt": (61, 0x80000 | 0x40), "lopt": (58, 0x80000 | 0x20), "fn": (63, 0x80_0000),
            // ⌥ as a remote-control app posts it: the device-independent bit only, no side
            "propt": (61, 0x80000), "plopt": (58, 0x80000),
            "shift": (56, 0x2_0000), "rshift": (60, 0x2_0000), "cmd": (55, 0x10_0000 | 0x08), "rcmd": (54, 0x10_0000 | 0x10),
            "ctrl": (59, 0x4_0000 | 0x01),
        ]
        func flags() -> UInt64 { held.reduce(0) { $0 | (bits[$1]?.mask ?? 0) } }
        var out: [Event] = []
        for tok in script.split(separator: " ") {
            let parts = tok.split(separator: "@")
            guard parts.count == 2, let ms = Double(parts[1]) else { continue }
            let t = ms / 1000, name = String(parts[0])
            if name == "tick" { out.append(.tick(time: t)) } else if name == "click" { out.append(.mouseDown(time: t)) }
            else if name == "island" { out.append(.islandClick(time: t)) }
            else if name == "island-translate" { out.append(.islandTranslateClick(time: t)) }
            else if name == "esc" { out.append(.keyDown(keyCode: escape, time: t)) }
            else if name == "hot-down" || name == "hot-up" { out.append(.press(down: name == "hot-down", time: t)) }
            else if name.hasPrefix("key:"), let c = Int(name.dropFirst(4)) { out.append(.keyDown(keyCode: c, time: t)) }
            else {
                let mp = name.split(separator: "-").map(String.init)
                guard mp.count == 2, let b = bits[mp[0]] else { continue }
                if mp[1] == "down" { held.insert(mp[0]) } else { held.remove(mp[0]) }
                out.append(.flags(keyCode: b.code, flags: flags(), time: t))
            }
        }
        return out
    }

    /// When a keyboard event happened, on CACurrentMediaTime's clock (`now`), from its CGEventTimestamp `raw`: the
    /// trigger's windows are a few hundred ms, and the main thread can get to an event late (the mic opening on the
    /// key-down), so the event's own time counts, not when it was handled. CGEventTimestamp is documented in
    /// nanoseconds but is mach_absolute_time ticks on Apple Silicon (`ticksToNs` = 125/3 there): whichever reading lies
    /// within the last two seconds is it; neither (a synthetic event's 0) → `now`.
    public static func eventTime(raw: UInt64, now: Double, ticksToNs: Double) -> Double {
        guard raw > 0 else { return now }
        for s in [Double(raw) / 1e9, Double(raw) * ticksToNs / 1e9] where s <= now + 0.05 && now - s < 2 { return s }
        return now
    }

    /// The same for a time already in seconds on that clock (NSEvent.timestamp): used when it is plausible.
    public static func eventTime(seconds: Double, now: Double) -> Double {
        seconds > 0 && seconds <= now + 0.05 && now - seconds < 2 ? seconds : now
    }

    /// Runs a script; the outputs in order (ticks are delivered only where the script has them).
    public mutating func run(_ script: String) -> [Output] {
        DictationTrigger.parse(script).flatMap { handle($0) }
    }
}
