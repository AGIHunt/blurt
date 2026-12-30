// The history's player (docs/design/dictation.md §History): the selected dictation's recording, on one row under the
// detail's header — Play / Pause (Space on the list), a bar to drag, the time, 1× / 1.5× (app.dictation_play_speed).
// What starts, stops and pauses it is BlurtCore's DictationPlayback; here AVAudioPlayer follows it. No recording, or
// its file is gone: no row.
import AppKit
import AVFoundation
import SwiftUI
import BlurtCore

@MainActor
final class DictationPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var state = DictationPlayback(speed: .init(stored: Config.shared[DictationPlayer.speedKey]))
    static let speedKey = "app.dictation_play_speed"
    private var audio: AVAudioPlayer?
    private var ticker: Timer?

    override init() {
        super.init()
        // on the main thread at once, not queued: silent before the microphone opens
        NotificationCenter.default.addObserver(forName: MicUse.changed, object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.micChanged() } }
            else { DispatchQueue.main.async { self?.micChanged() } }
        }
    }

    /// The dictation the detail shows (nil: none, or the page is hidden).
    func show(_ e: DictationEntry?) {
        let file = e.flatMap { x in x.audio.map { DictationHistory.shared.resolve($0) } }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        if let s = state.source, let f = file, s.id == e?.id, s.file == f.path { return }
        audio?.stop()
        audio = nil
        var source: DictationPlayback.Source?
        if let e, let f = file, let a = try? AVAudioPlayer(contentsOf: f), a.duration > 0 {
            a.enableRate = true
            a.delegate = self
            audio = a
            source = .init(id: e.id, file: f.path, duration: a.duration)
        }
        change { $0.show(source) }
    }

    func toggle() {
        if let s = state.source, !FileManager.default.fileExists(atPath: s.file) { return show(nil) }
        change { $0.mic(inUse: MicUse.active); $0.toggle() }
        emit(["event": "dictation_history", "action": state.playing ? "play" : "pause", "id": state.source?.id ?? NSNull()])
    }

    func drag(to t: Double) { change { $0.drag(to: t) } }
    func endDrag() { change { $0.endDrag() } }

    func nextSpeed() {
        change { $0.speed = $0.speed.next }
        Config.shared.set(Self.speedKey, state.speed == .normal ? nil : state.speed.rawValue)
    }

    private func micChanged() {
        let on = MicUse.active
        if on { audio?.stop() }
        change { $0.mic(inUse: on) }
    }

    /// The state's next value, and the sound made to follow it.
    private func change(_ f: (inout DictationPlayback) -> Void) {
        let was = state
        var s = state
        f(&s)
        guard s != was else { return }
        state = s
        guard let a = audio else { return ticking(false) }
        if was.audible, !s.audible { a.pause() }
        if s.position != was.position, !s.dragging { a.currentTime = s.position }
        a.rate = Float(s.speed.rawValue)
        if s.audible, !was.audible {
            a.currentTime = s.position
            if !a.play() { state.stop() }
        }
        ticking(state.audible)
    }

    private func ticking(_ on: Bool) {
        guard on != (ticker != nil) else { return }
        ticker?.invalidate()
        ticker = nil
        guard on else { return }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let a = self.audio, a.isPlaying else { return }
                self.state.tick(a.currentTime)      // the sound's own place: nothing to set back on it
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { if player === self.audio { self.change { $0.finished() } } }
    }

    // MARK: Space

    private var keys: Any?

    /// Space on the page plays or pauses, while the page shows. `table`: the page's list.
    func listenForSpace(_ on: Bool, window: @escaping () -> NSWindow?, table: @escaping () -> NSTableView?) {
        if let k = keys { NSEvent.removeMonitor(k); keys = nil }
        guard on else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard e.keyCode == 49, let self, let w = e.window, w === window(), w.attachedSheet == nil,
                  self.state.takesSpace(focus: Self.focus(w.firstResponder, table: table()),
                                        modifiers: !e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty)
            else { return e }
            if !e.isARepeat { self.toggle() }
            return nil
        }
    }

    static func focus(_ r: NSResponder?, table: NSTableView?) -> DictationPlayback.Focus {
        if let t = r as? NSTextView { return t.isEditable ? .typing : .page }
        return r == nil || r is NSWindow || r === table ? .page : .control
    }
}

/// The player's one row.
struct DictationPlayerRow: View {
    @ObservedObject var player: DictationPlayer

    var body: some View {
        let s = player.state
        if s.source != nil {
            HStack(spacing: 10) {
                PlayButton(playing: s.playing) { player.toggle() }
                    .disabled(s.micInUse)
                ScrubBar(position: s.position, duration: s.duration, drag: player.drag, end: player.endDrag)
                    .accessibilityRepresentation {
                        Slider(value: Binding(get: { s.position }, set: { player.drag(to: $0); player.endDrag() }), in: 0...s.duration) {
                            Text(T("main.dictation.play.position"))
                        }
                        .accessibilityValue(time(s))
                    }
                Text(time(s)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .accessibilityHidden(true)      // the bar says it
                SpeedButton(speed: s.speed) { player.nextSpeed() }
            }
            .frame(height: 28)
            .padding(.bottom, 14)
        }
    }

    /// "0:03 / 0:12", the length as the header has it.
    private func time(_ s: DictationPlayback) -> String {
        let total = s.duration.rounded()
        return Island.clock(min(s.position, total)) + " / " + Island.clock(total)
    }
}

private struct PlayButton: View {
    let playing: Bool
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 12))
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(hover && enabled ? 0.12 : 0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hover = $0 }
        .help(T(playing ? "main.dictation.pause.tip" : "main.dictation.play.tip"))
        .accessibilityLabel(T(playing ? "main.dictation.pause" : "main.dictation.play"))
    }
}

/// 1× / 1.5×: shows the speed in use; a click changes to the other.
private struct SpeedButton: View {
    let speed: DictationPlayback.Speed
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(speed.label).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(hover ? Color.primary : Color.secondary)
                .frame(width: 38, height: 22)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(hover ? 0.1 : 0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(T("main.dictation.play.speed"))
        .accessibilityLabel(T("main.dictation.play.speed"))
        .accessibilityValue(speed.label)
    }
}

/// Where it is, and a place to go to: a click or a drag anywhere on the row's height.
private struct ScrubBar: View {
    let position: Double
    let duration: Double
    let drag: (Double) -> Void
    let end: () -> Void
    private static let knob: CGFloat = 12

    var body: some View {
        GeometryReader { g in
            let room = max(1, g.size.width - Self.knob)
            let x = room * CGFloat(duration > 0 ? position / duration : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(nsColor: .quaternaryLabelColor)).frame(height: 4)
                Capsule().fill(Color.brandAccent).frame(width: x + Self.knob / 2, height: 4)
                Circle().fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                    .frame(width: Self.knob, height: Self.knob)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag(Double(($0.location.x - Self.knob / 2) / room) * duration) }
                .onEnded { _ in end() })
        }
    }
}
