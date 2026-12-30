// The warm model servers (transcribe.py / polish.py serve) hand their memory back when macOS runs short. They hold
// 1–4 GB each between takes so the next dictation starts at once; on a Mac that is already compressing and swapping
// that warmth costs more than it saves (a 24 GB Mac with 17 GB of swap stuttered everywhere, the notch included). On a
// warning or critical pressure event each idle server is asked to "exit" — ending the process is what returns MLX's
// memory — and the next key-down starts it again. A take in progress keeps its servers, and so does a warning on a Mac
// with room (BlurtCore WarmServerRoom); the check runs again on the next event.
import BlurtCore
import Foundation

final class MemoryPressure {
    static let shared = MemoryPressure()
    private var source: DispatchSourceMemoryPressure?
    static let servers = ["polish-serve", "asr-serve"]
    private let lock = NSLock()
    private var last: Date?

    /// macOS said memory was short in the last 10 minutes: no warming ahead of need (the launch prewarm skips).
    var recent: Bool { lock.lock(); defer { lock.unlock() }; return last.map { Date().timeIntervalSince($0) < 600 } ?? false }

    func start() {
        guard source == nil else { return }
        let s = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        s.setEventHandler { [weak self, weak s] in
            guard let ev = s?.data else { return }
            let critical = ev.contains(.critical)
            let level = DictationMachine.now().memory
            if WarmServerRoom.keeps(critical: critical, gigabytes: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824, level: level) {
                return emit(["event": "memory_pressure", "level": "warning", "ended": [], "kept": "room", "memory": level ?? NSNull()])
            }
            self?.lock.lock(); self?.last = Date(); self?.lock.unlock()
            self?.relieve(critical: critical)
        }
        s.resume()
        source = s
    }

    /// Ends the servers no take is using. Returns their names.
    @discardableResult
    func relieve(critical: Bool) -> [String] {
        let busy = VoiceInput.onMain { VoiceInput.shared.active || Dictation.shared.busy } || VoiceInput.notesWaiting > 0
        guard !busy else {
            emit(["event": "memory_pressure", "level": critical ? "critical" : "warning", "ended": [], "kept": "take"])
            return []
        }
        let ended = Self.end(Self.servers)
        emit(["event": "memory_pressure", "level": critical ? "critical" : "warning", "ended": ended])
        return ended
    }

    /// Asks these servers to end (the models folder moves or its disk is ejected: ModelsFolderStore, too).
    @discardableResult
    static func end(_ servers: [String], timeout: Double = 2) -> [String] {
        let ended = servers.filter {
            WarmServer.running($0) && WarmServerRoom.ended(WarmServer.call($0, ["cmd": "exit", "reason": "memory_pressure"], timeout: timeout))
        }
        // a process that takes its time to go is not one that is starting: the next key-down starts a fresh one
        VoiceInput.onMain {
            if ended.contains("asr-serve") { VoiceInput.slot.toldToExit() }
            if ended.contains("polish-serve") { Dictation.shared.polishSlot.toldToExit() }
        }
        return ended
    }
}
