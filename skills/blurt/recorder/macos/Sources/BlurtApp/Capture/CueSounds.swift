// Every short sound the app plays (the take's peep and pecks, the recording's end, the screenshot shutter) starts here,
// on one queue of its own, never on the main thread.
//
// 2026-12-12, the test VM (tools/vm-test.py): NSSound.play primes an audio queue, and priming waits on coreaudiod
// (AudioQueuePrime → HALC_ProxyObject::SetPropertyData → mach_msg) until the output device answers. With the VM's
// audio passed through to the host that answer never came, and the main thread waited with it: the whole app stopped
// the moment a voice note's start peep played. A real Mac waits the same way, for less long, whenever its output is
// slow to answer — Bluetooth headphones waking or connecting, an output switch, a busy coreaudiod — and every such
// wait was a frozen Fn press. Now only this queue waits. A late sound still plays — silence after a press says nothing
// started (DictationSound), so a late peep is better than none — unless it is `late` past what it answered: by then the
// user is talking or done, and a backlog of stale peeps would only confuse. One that took longer than `slow` to start
// is logged (`sound_slow`, CaptureLog), so a slow output on a user's Mac shows up in the system log. A start peep that
// begins after the take's cue search window (0.6 s) stays in the take (`note_voice_cue` found: false).
import AVFoundation
import Foundation

enum CueSounds {
    /// a sound that hasn't started this long after it was asked for no longer belongs to what the user did
    static let late: TimeInterval = 2
    /// starting took longer than this: logged
    static let slow: TimeInterval = 0.05

    private static let queue = DispatchQueue(label: "dev.blurt.recorder.sounds", qos: .userInitiated)
    /// touched only on `queue`; the players stay loaded, so a second play doesn't read the file again
    private static var players: [URL: AVAudioPlayer] = [:]
    /// tests only: what `queue` runs first on every play (a stalled output device, made up)
    static var testStall: TimeInterval = 0

    /// Loads it ahead of its first play (a cold player lags the first play by ~50 ms).
    static func load(_ url: URL) { queue.async { _ = player(url) } }

    /// Plays it from the start; the same sound still playing is cut, not doubled. Returns at once.
    static func play(_ url: URL, name: String) {
        let asked = Date()
        let stall = testStall
        queue.async {
            if stall > 0 { Thread.sleep(forTimeInterval: stall) }
            let waited = Date().timeIntervalSince(asked)
            guard waited < late else { return report(["event": "sound_late", "sound": name, "waited_ms": ms(waited)]) }
            guard let p = player(url) else { return }
            if p.isPlaying { p.stop() }
            p.currentTime = 0
            let t = Date()
            let ok = p.play()
            let took = Date().timeIntervalSince(t)
            if took > slow || !ok {
                report(["event": "sound_slow", "sound": name, "start_ms": ms(took), "waited_ms": ms(waited), "played": ok])
            }
        }
    }

    /// A sound of macOS's own (/System/Library/Sounds), by name.
    static func system(_ name: String) -> URL? {
        ["/System/Library/Sounds", "/Library/Sounds"].lazy.map { URL(fileURLWithPath: "\($0)/\(name).aiff") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Waits until every sound asked for so far has started or been dropped (tests).
    static func settle() { queue.sync {} }

    private static func player(_ url: URL) -> AVAudioPlayer? {
        if let p = players[url] { return p }
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return nil }
        p.prepareToPlay()
        players[url] = p
        return p
    }

    private static func ms(_ t: TimeInterval) -> Int { Int((t * 1000).rounded()) }
    private static func report(_ ev: [String: Any]) { DispatchQueue.main.async { emit(ev) } }
}
