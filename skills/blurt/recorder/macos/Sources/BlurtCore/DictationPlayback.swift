// Playing a dictation's recording in the history (docs/design/dictation.md §History): what plays, where, and what stops
// it. Pure — the app's DictationPlayer makes AVAudioPlayer follow `audible`, `position` and `speed`. Unit-tested
// (DictationPlaybackTests).
//
//   • one recording at a time: the selected dictation's. Another one selected, the page or its window gone: it stops,
//     and the next one starts at its beginning. Nothing starts by itself.
//   • a microphone in use (a dictation, a voice note, a recording) pauses it at once and keeps it from starting, so the
//     recording is never heard by the mic. It doesn't go on by itself afterwards; the place is kept.
//   • while the bar is dragged it is silent, and goes on from where it is let go when it was playing.
import Foundation

public struct DictationPlayback: Equatable {
    public enum Speed: Double, CaseIterable {
        case normal = 1, fast = 1.5
        public var next: Speed { self == .normal ? .fast : .normal }
        /// the stored value (a number; anything else is 1×)
        public init(stored: Any?) { self = (stored as? NSNumber).flatMap { Speed(rawValue: $0.doubleValue) } ?? .normal }
        /// "1×", "1.5×": the same in every language
        public var label: String { self == .normal ? "1×" : "1.5×" }
    }

    /// What can be played: the dictation and its recording.
    public struct Source: Equatable {
        public var id: String
        public var file: String
        public var duration: Double
        public init(id: String, file: String, duration: Double) { self.id = id; self.file = file; self.duration = duration }
    }

    public private(set) var source: Source?
    /// the button shows Pause: it plays, or will again when the bar is let go
    public private(set) var playing = false
    public private(set) var position = 0.0
    public private(set) var dragging = false
    public private(set) var micInUse = false
    public var speed: Speed

    public init(speed: Speed = .normal) { self.speed = speed }

    /// Sound comes out now.
    public var audible: Bool { playing && !dragging }
    public var duration: Double { source?.duration ?? 0 }
    public var canPlay: Bool { source != nil && !micInUse }

    /// The dictation the page shows (nil: none, several, or one without a recording). The same one again — the list was
    /// read again while it plays — changes nothing.
    public mutating func show(_ s: Source?) {
        guard s != source else { return }
        source = s
        stop()
    }

    /// The button, or Space.
    public mutating func toggle() {
        if playing { playing = false; return }
        guard canPlay else { return }
        if position >= duration - 0.05 { position = 0 }         // at its end: from the beginning
        playing = true
    }

    /// The page or the window is gone: silent, and back at the beginning.
    public mutating func stop() {
        playing = false
        dragging = false
        position = 0
    }

    /// It played to its end: ready to be played again.
    public mutating func finished() { if !dragging { stop() } }

    /// Where the sound is now (while it plays; not under the pointer while the bar is dragged).
    public mutating func tick(_ t: Double) { if audible { position = clamp(t) } }

    public mutating func drag(to t: Double) {
        guard source != nil else { return }
        dragging = true
        position = clamp(t)
    }

    public mutating func endDrag() {
        guard dragging else { return }
        dragging = false
        if playing, position >= duration { stop() }             // let go at the end: it is over
    }

    /// The microphone came into use, or is free again.
    public mutating func mic(inUse: Bool) {
        micInUse = inUse
        if inUse { playing = false }
    }

    private func clamp(_ t: Double) -> Double { min(max(0, t), duration) }

    /// What has the keyboard when Space is pressed on the page.
    public enum Focus: Equatable {
        /// the list, or nothing in particular (the window; text that can be selected, not typed in)
        case page
        /// a text field, the correction's editor
        case typing
        /// another control, which Space presses
        case control
    }

    /// Space plays or pauses the selected dictation: alone (no modifier), never while typing, and only when there is
    /// something to play.
    public func takesSpace(focus: Focus, modifiers: Bool) -> Bool { source != nil && focus == .page && !modifiers }
}
