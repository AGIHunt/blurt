// Whether a warm model server (WarmServer) is started, waited for or replaced at the key-down, and whether it stays when
// macOS reports memory pressure. Pure rules (WarmServerTests); VoiceInput, Dictation and MemoryPressure act on them.
//
// The speech server was down for at least 85 s on 2026-12-18 23:21 (the history's asr_warm, two takes typed from macOS's
// recogniser) though a start takes 1–4 s: the app takes a process of its own that still runs without a run file for one
// that is starting, and waited for it at every key-down. Such a process can also be one that was told to exit, or one
// deadlocked in Python's teardown (WarmServer, v0.9 dogfood), and then nothing started a new server.
import Foundation

public struct WarmServerSlot {
    public enum Step: Equatable {
        /// no process of ours: start one
        case start
        /// ours is starting (its run file comes in a moment): wait for it
        case wait
        /// ours runs but is no server any more, or never became one: end it and start a fresh one
        case replace
    }

    /// How long a process may run without its run file before it is given up on: a start writes it after 0.4–1.4 s, a
    /// restart that adds a package after a few seconds more.
    public static let patience = 20.0

    /// the server was told to exit: its process has nothing left to write
    public private(set) var leaving = false
    /// since when the server is known to be down (a start, or the first key-down that found it gone)
    public private(set) var downSince: Date?

    public init() {}

    /// A fresh process was started.
    public mutating func started(now: Date = Date()) { leaving = false; downSince = now }
    /// The server answered "exit".
    public mutating func toldToExit(now: Date = Date()) { leaving = true; downSince = now }
    /// The run file names a live server.
    public mutating func up() { leaving = false; downSince = nil }

    /// The server isn't up at a key-down. `processRunning`: the process this app started for it still runs.
    public mutating func missing(processRunning: Bool, now: Date = Date()) -> Step {
        let since = downSince ?? now
        downSince = since
        guard processRunning else { return .start }
        return leaving || now.timeIntervalSince(since) >= WarmServerSlot.patience ? .replace : .wait
    }
}

/// macOS's memory-pressure event and the warm servers: a warning on a Mac with room keeps them. The rule was made for a
/// 24 GB Mac with 17 GB of swap; on a 128 GB one macOS warns while it can still hand out 40–52 % of the memory, and the
/// 2–3 GB given back cost the next take its model (23 of 29 cold starts in nine days found it so, 2026-12-20).
public enum WarmServerRoom {
    /// The same room the servers themselves stay for (_common.py ROOM_LEVEL, "pro").
    public static let gigabytes = 30.0, level = 25

    public static func keeps(critical: Bool, gigabytes gb: Double, level now: Int?) -> Bool {
        !critical && gb >= gigabytes && (now ?? 0) >= level
    }

    /// Whether a server's reply to `{"cmd": "exit", "reason": "memory_pressure"}` means it actually ended
    /// (`ended: false` when no local model weights were loaded, e.g. cloud-only polish / speech).
    public static func ended(_ reply: [String: Any]?) -> Bool {
        guard let r = reply, r["ok"] as? Bool == true else { return false }
        return (r["ended"] as? Bool) ?? true
    }
}
