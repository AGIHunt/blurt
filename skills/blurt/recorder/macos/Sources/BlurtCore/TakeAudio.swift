// A take's samples by their place in the take (docs/design/dictation.md §An hour): an hour is 230 MB as floats, and once a
// piece and its window went to the recogniser nothing asks for it again — the whole take is in its wav. Same rule in
// Rust: apps/desktop/src-tauri/src/dictation/mic.rs `TakeAudio`.
import Foundation

public struct TakeAudio {
    /// s: what `forget` leaves in memory at least
    public static let kept = 120.0

    private var gone = 0
    private var x: [Float] = []
    private let rate: Double

    public init(sampleRate: Double) { rate = sampleRate }

    /// How long the take is, what left memory included.
    public var count: Int { gone + x.count }
    public var isEmpty: Bool { count == 0 }
    /// What is in memory: all of it, until `forget`.
    public var held: [Float] { x }

    public mutating func append(_ samples: [Float]) { x += samples }

    /// The samples from `start` to `end` of the take, as far as they are there.
    public func part(_ start: Int, _ end: Int) -> [Float] {
        func at(_ i: Int) -> Int { min(max(0, i - gone), x.count) }
        return Array(x[at(start)..<max(at(start), at(end))])
    }

    /// What is older than `kept` seconds and before `needed` (the first sample something may still ask for) goes. Twice
    /// that is held before anything moves, so it costs nothing.
    public mutating func forget(before needed: Int) {
        let keep = Int(TakeAudio.kept * rate)
        guard x.count >= 2 * keep else { return }
        let n = min(x.count - keep, needed - gone)
        guard n > 0 else { return }
        x.removeFirst(n)
        gone += n
    }
}
