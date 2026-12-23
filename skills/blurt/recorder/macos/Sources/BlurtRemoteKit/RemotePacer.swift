// The picture's datagrams, not all at once (docs/design/remote-realtime.md §11; pace.rs in crates/blurt-remote is the same). A keyframe is
// 150 KB and up, and so are a few frames asked for again; the narrowest place on the way (a router, a hotspot, the other end's socket) keeps
// a few dozen KB and drops the rest. Dropped, they're asked for again and go at once again: the picture stood still for good on a link with
// room to spare for it. So a burst goes out at once up to what a frame usually is, and the rest at twice the picture's rate. What's sent
// again goes ahead of what's new: the phone is waiting for it.
import Foundation

public struct RemotePacer {
    /// bytes that may go now; a piece may take it a little under nothing
    private var credit = 0.0
    private var at: Double?
    private var again: [Data] = [], new: [Data] = []
    /// taken from the front so far, so that taking one doesn't move the rest
    private var againAt = 0, newAt = 0

    public init() {}

    public var isEmpty: Bool { againAt == again.count && newAt == new.count }

    /// What may go at once: a frame and a half at 60 a second, so an ordinary frame never waits.
    private static func room(_ rate: Int) -> Double { max(32_000, Double(rate) / 8 / 40) }
    /// Bytes a second once that's used up.
    private static func speed(_ rate: Int) -> Double { Double(max(rate, 100_000) * 2) / 8 }

    public mutating func push(_ pieces: [Data]) { new += pieces }

    /// Sent again: ahead of what's new.
    public mutating func pushAgain(_ pieces: [Data]) { again += pieces }

    /// What may go now, in order. `rate`: the picture's bits a second.
    public mutating func take(now: Double, rate: Int) -> [Data] {
        let room = Self.room(rate)
        credit = at.map { min(room, credit + max(0, now - $0) * Self.speed(rate)) } ?? room
        at = now
        var out: [Data] = []
        while credit > 0, !isEmpty {
            let p: Data
            if againAt < again.count { p = again[againAt]; againAt += 1 } else { p = new[newAt]; newAt += 1 }
            credit -= Double(p.count)
            out.append(p)
        }
        if againAt == again.count { again = []; againAt = 0 }
        if newAt == new.count { new = []; newAt = 0 }
        return out
    }

    /// How long until the next may go; nil when nothing waits.
    public func wait(rate: Int) -> Double? {
        isEmpty ? nil : max(0, -credit / Self.speed(rate)) + 0.0005
    }

    /// How long until all of it has gone.
    public func left(rate: Int) -> Double {
        let bytes = again[againAt...].reduce(0) { $0 + $1.count } + new[newAt...].reduce(0) { $0 + $1.count }
        return bytes == 0 ? 0 : max(0, Double(bytes) - credit) / Self.speed(rate)
    }

    public mutating func clear() {
        again = []; new = []
        againAt = 0; newAt = 0
    }
}
