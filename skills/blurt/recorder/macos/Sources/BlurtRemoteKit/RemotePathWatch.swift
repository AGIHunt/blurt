// What ends the picture while taps and keys go on working (docs/design/remote-realtime.md §10), noticed: the same two as the Android app's
// LocalPath.kt and DecoderStall.kt. Time is passed in.
import Foundation

/// Whether the local network's UDP path is still there. The picture comes on it and nowhere else on a local session, while taps and keys go
/// in the TCP stream: when it goes away, everything works but the picture.
public struct RemoteLocalPath {
    public enum Step { case wait, ask, reopen }

    private var heardAt = 0.0, reopenAt = 0.0
    private var gap = first
    /// nothing came for `gone`: the stream carries the pointer until something does
    public var lost = false

    private static let ask = 1.5
    /// two or three questions unanswered, on a local network
    private static let gone = 4.0
    private static let first = 3.0, most = 30.0

    public init() {}

    public mutating func heard(now: Double) {
        heardAt = now
        gap = Self.first
    }

    /// Once a second. The computer sends the pointer's place twice a second while the picture is on, so it's asked only when quiet.
    public mutating func tick(now: Double) -> Step {
        let quiet = now - heardAt
        if quiet < Self.ask { return .wait }
        if quiet < Self.gone { return .ask }
        if lost, now < reopenAt { return .ask }
        lost = true
        reopenAt = now + gap
        gap = min(gap * 2, Self.most)
        return .reopen
    }
}

/// A decoder that takes frames in and gives no picture back, without an error. One may hold a few as a matter of course, so it's stuck only
/// with more than `held` in and nothing out for `long`. Started over each time; one that keeps at it is left longer.
public struct RemoteDecoderStall {
    private var count = 0, since = 0.0
    private var long = first

    private static let held = 6
    private static let first = 1.0, most = 16.0

    public init() {}

    /// a frame went to the decoder
    public mutating func went(now: Double) {
        if count == 0 { since = now }
        count += 1
    }

    /// a picture came out: whatever it holds, it works
    public mutating func came() {
        count = 0
        long = Self.first
    }

    /// a new decoder
    public mutating func clear() { count = 0 }

    public mutating func stuck(now: Double) -> Bool {
        guard count > Self.held, now - since >= long else { return false }
        long = min(long * 2, Self.most)
        return true
    }
}
