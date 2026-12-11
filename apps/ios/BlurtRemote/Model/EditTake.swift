// Voice edit as this phone sees it (docs/design/voice-edit.md §The phone): which take is an edit and not a dictation, and what came of the last one.
// The computer only says that something listens, so what makes it an edit is that this phone's Edit key asked for it. No view and no clock of
// its own, so the tests can walk it.
import BlurtRemoteKit
import Foundation

/// The two keys that listen.
enum VoiceKey {
    case talk, edit
    func message(down: Bool) -> ToMac { self == .talk ? .dictationKey(down: down) : .editKey(down: down) }
}

struct EditTake: Equatable {
    enum Step { case idle, listening, working }
    /// what's said where the words were
    enum Said: Equatable {
        /// a dictation landed: its text, for the Edit button beside it
        case typed(String)
        /// `change`: what it was, “三点 → 四点”, where the computer says it
        case applied(Int, change: String? = nil)
        /// the whole new text, waiting for Apply or Discard
        case preview(String)
        case copied, undone, nothing
        /// why, as the computer says it
        case failed(String?)

        /// how long it stays; nil: until it's answered, or another take starts
        var seconds: Double? {
            switch self {
            case .preview: nil
            case .copied, .failed: 6        // a sentence to read
            case .typed, .applied: 8        // there's something to tap
            default: 4
            }
        }
    }

    private(set) var step = Step.idle
    private(set) var said: Said?
    /// Until when the Edit button stays, with or without words beside it: there's something at the cursor to change. Moving the cursor and
    /// selecting leave it, that's how one gets to the place; ↩ sends it off, and then it goes
    private(set) var near: Date?
    /// It was two minutes: in the way of who had nothing to change (3 of 4 asked)
    static let stays = 30.0
    /// nothing is said any more, and the button is there by itself
    var alone: Bool { near != nil && said == nil && step == .idle }

    /// the app in front at the computer, as last heard
    private var app: String?

    /// the Edit key went down here and no take has been heard of since. Good for `askedFor` after it came up: later, whatever starts to
    /// listen was started at the computer
    private var asked: Date?
    private var down = false
    /// Cancel or Discard from here: `nothing` is then no news
    private var quiet = false
    /// the computer said why, so `failed` has been explained
    private var noticed = false
    /// the edit's listening or making is over, and how it ended is still to come: a notice now is about it
    private var closing = false
    /// Discard or Undo went: the next `edited` answers that, and says nothing about a take begun since
    private var owed = false
    /// Apply was tapped: the next work is this edit being written
    private var applying = false
    /// the session went during an edit: the next one's first word tells whether it's still going on
    private var resuming = false

    static let askedFor = 5.0
    /// asked for, and not listening yet
    var waiting: Bool { asked != nil }

    /// The Edit key does something: not while a dictation listens, nor while the last edit is being made.
    func canPress(_ phase: RemoteDictationPhase) -> Bool {
        switch phase {
        case .unavailable: false
        case .listening: step == .listening
        default: step != .working
        }
    }

    mutating func pressed(_ on: Bool, at now: Date) {
        down = on
        if on, step == .idle { asked = now; noticed = false; quiet = false; closing = false }
        if !on, asked != nil { asked = now }
    }

    mutating func talkPressed() { asked = nil }

    mutating func phase(_ p: RemoteDictationPhase, at now: Date) {
        defer { resuming = false }
        switch p {
        case .listening:
            said = nil
            applying = false
            closing = false
            let ours = resuming || asked.map { down || now.timeIntervalSince($0) < Self.askedFor } ?? false
            asked = nil
            if ours { step = .listening; quiet = false; noticed = false } else { near = nil }
        case .transcribing, .polishing:
            if step == .listening || applying || resuming { step = .working }
            applying = false
            owed = false
        case .idle, .unavailable:
            if step != .idle { closing = true }
            step = .idle
        }
    }

    mutating func edited(_ o: RemoteEditOutcome, changes: Int, text: String?, at now: Date) {
        let command = owed
        owed = false
        defer { quiet = false; noticed = false; closing = false }
        if command {
            guard step == .idle, asked == nil else { return }
        } else {
            step = .idle
            asked = nil
            applying = false
        }
        near = now.addingTimeInterval(Self.stays)
        said = switch o {
        case .applied: .applied(max(1, changes), change: text.flatMap { t in
            let t = t.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        })
        case .preview: text.flatMap { $0.isEmpty ? nil : .preview($0) }
        case .copied: .copied
        case .undone: .undone
        // what a preview came to when it wasn't applied is no news either
        case .nothing: quiet || isPreview ? nil : .nothing
        case .failed: noticed ? said : .failed(nil)
        }
    }

    private var isPreview: Bool { if case .preview? = said { true } else { false } }

    mutating func typed(_ t: String, at now: Date) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard step == .idle, !isPreview, !t.isEmpty else { return }
        said = .typed(t)
        near = now.addingTimeInterval(Self.stays)
    }

    /// What was dictated isn't at the cursor any more. A new text still to be answered, and an edit under way, are the computer's to end.
    mutating func left() {
        near = nil
        if !isPreview { said = nil }
    }

    mutating func front(_ bundle: String) {
        if let app, app != bundle { left() }
        app = bundle
    }

    /// ↩, which sends in a chat and runs in a terminal. With ⇧ or ⌥ it's a new line.
    static func sends(_ m: ToMac, held: RemoteModifiers) -> Bool {
        func sends(_ c: RemoteChord) -> Bool { c.key == "Return" && c.mods.union(held).isDisjoint(with: [.shift, .option]) }
        return switch m {
        case let .key(c, down): down != false && sends(c)
        case let .run(steps): steps.contains { if case let .key(c) = $0 { sends(c) } else { false } }
        default: false
        }
    }

    /// Why an edit came to nothing, which is said as how every edit went is: a line that goes by itself. False: it's about something else.
    mutating func notice(_ t: String, at now: Date) -> Bool {
        let waits = asked.map { down || now.timeIntervalSince($0) < Self.askedFor } ?? false
        guard closing || owed || waits || step == .working else { return false }
        noticed = true
        said = .failed(t)
        return true
    }

    /// Apply, Discard or Undo was tapped, or Cancel during an edit.
    mutating func sent(_ c: RemoteBlurtCommand) {
        switch c {
        case .editApply: said = nil; applying = true; noticed = false
        case .editUndo: said = nil; owed = true; noticed = false
        case .editDiscard: said = nil; owed = true; quiet = true
        case .dictationCancel: if step != .idle { quiet = true }
        default: break
        }
    }

    /// With the picture on, what was done is on it: Undo is all that's left to offer, and for half as long.
    static func seconds(_ s: Said, picture: Bool) -> Double? { if picture, case .applied = s { 4 } else { s.seconds } }

    /// The picture was touched: what was said has been seen, and is in the way. A rewrite still waits for its answer.
    mutating func glanced() { if !isPreview { said = nil } }

    /// Long enough on the screen.
    mutating func over() { said = nil }
    mutating func goes(at now: Date) { if let n = near, n <= now { near = nil } }

    /// The session went, and with it what waited for an answer.
    mutating func lost() {
        resuming = resuming || step != .idle
        step = .idle
        said = nil
        near = nil
        app = nil
        applying = false
        owed = false
        noticed = false
        closing = false
        if !down { asked = nil }
    }
}
