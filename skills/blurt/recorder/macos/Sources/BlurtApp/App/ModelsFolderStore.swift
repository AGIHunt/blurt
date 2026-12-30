// The app's side of the models folder (BlurtCore ModelsFolder): Settings → Storage's row, when a move may run, and a
// disk that isn't connected.
//   a move       not while a recording, a dictation, a model download or a job runs (one that starts meanwhile is waited
//                for before the switch); the model servers end at the switch, so the next one loads from the new place.
//   disk away    what is in the folder isn't installed for now: the scripts run what is here (macOS speech, another
//                model), a download is refused, and one line after the first dictation says so. Connected again (or the
//                app opened again), the models are back by themselves.
import AppKit
import BlurtCore

@MainActor
final class ModelsFolderStore: ObservableObject {
    static let shared = ModelsFolderStore()

    @Published private(set) var state = ModelsFolder.state()
    /// bytes copied of all, while a move runs
    @Published private(set) var moving: (done: Int64, total: Int64)?
    /// why the last move didn't happen
    @Published private(set) var error: String?
    private var stop: Flag?
    private var said = false

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var on = false
        func set() { lock.lock(); on = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return on }
    }
    nonisolated private static let queue = DispatchQueue(label: "blurt.models-folder", qos: .userInitiated)

    /// At launch: what a move cut short left is deleted, and disks are watched.
    func start() {
        tidy()
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { if ModelsFolderStore.shared.look() { ModelsFolderStore.shared.reload() } }
                // an old copy on a disk that wasn't connected, or the models' disk under another name
                MainActor.assumeIsolated { ModelsFolderStore.shared.tidy() }
            }
        }
        // ejecting the disk: the servers let go of its files, or macOS says the disk is in use
        nc.addObserver(forName: NSWorkspace.willUnmountNotification, object: nil, queue: .main) { n in
            MainActor.assumeIsolated {
                guard let v = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, let f = ModelsFolderStore.shared.state.folder,
                      ModelsFolder.inside(f, v), Self.dictating == false else { return }
                Self.endServers(timeout: 0.5)
            }
        }
    }

    private func tidy() {
        Self.queue.async {
            ModelsFolder.tidy()
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.look() { self.reload() } } }
        }
    }

    /// Whether the folder can be reached, read again. True: it changed.
    @discardableResult
    func look() -> Bool {
        let now = ModelsFolder.state()
        guard now != state else { return false }
        state = now
        said = false
        emit(["event": "models_folder", "state": now.isAway ? "away" : now == .standard ? "default" : "chosen"])
        return true
    }

    /// Everything that knows which models are here reads it again.
    private func reload() {
        Dictation.shared.refreshSpeechModels()
        Dictation.shared.refreshPolishModel()
        ScreenTextRefine.refreshInstalled()
        Task { await SpeechModel.shared.load() }
    }

    /// "“SSD” isn’t connected, so its models can’t be used": nil while the folder is there.
    var awayLine: String? {
        guard case let .away(_, disk) = state else { return nil }
        return disk.map { T("settings.storage.folder.away", $0) } ?? T("settings.storage.folder.missing")
    }

    /// The line after a dictation: once, until the disk has been back.
    func sayAwayOnce() -> Bool {
        guard !said, let text = awayLine else { return false }
        said = true
        emit(["event": "dictation_notice", "notice": "models_away"])
        sayAway(text)
        return true
    }

    func sayAway(_ text: String) {
        // the row's sentence, without its full stop: a line on the island has none
        var t = Island.Toast(text: text.trimmingCharacters(in: CharacterSet(charactersIn: ".。")), actionTitle: T("app.models.show_storage")) { ModelDownloads.showStorage() }
        t.icon = .warning
        t.seconds = 6
        t.key = Dictation.modelToastKey
        island.toast(t)
    }

    /// Why nothing can be downloaded now (nil: it can).
    var refusesDownload: String? { moving != nil ? T("settings.storage.folder.error.moving") : awayLine }

    // MARK: moving

    private static var dictating: Bool { VoiceInput.shared.active || Dictation.shared.busy || VoiceInput.notesWaiting > 0 }

    /// What a move waits for, in the row's words.
    private static var busy: String? {
        if (NSApp.delegate as? App)?.busy == true { return T("settings.storage.folder.error.recording") }
        if dictating { return T("settings.storage.folder.error.dictation") }
        if ModelDownloads.shared.active || ModelsFolder.downloading() { return T("settings.storage.folder.error.download") }
        if !JobStore.shared.active.isEmpty { return T("settings.storage.folder.error.job") }
        return nil
    }

    nonisolated private static func endServers(timeout: Double) {
        MemoryPressure.end(MemoryPressure.servers + [ScreenTextRefine.server], timeout: timeout)
    }

    /// Change…: the folder picker, which says how much moves.
    func pick(_ window: NSWindow?) {
        error = Self.busy
        guard error == nil, moving == nil else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        // what can't be read is said by the move itself
        let bytes = (try? ModelsFolder.plan(home: BlurtPaths.home)).flatMap { $0.hasModels ? $0.bytes : nil } ?? 0
        p.message = bytes == 0 ? T("settings.storage.folder.pick") : T("settings.storage.folder.pick_size", byteString(bytes))
        if bytes > 0 { p.prompt = T("settings.storage.folder.move") }
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            if r == .OK, let u = p.url { self?.move(to: u) }
        }
        if let w = window { p.beginSheetModal(for: w, completionHandler: done) } else { done(p.runModal()) }
    }

    func useDefault() { move(to: nil) }
    func cancel() { stop?.set() }

    private func move(to: URL?) {
        guard moving == nil else { return }
        look()
        error = Self.busy ?? ModelsFolder.refusal(home: BlurtPaths.home, to: to, others: ModelsFolder.others(env: agentEnvironment())).map { T("settings.storage.folder.error.\($0.rawValue)") }
        guard error == nil else { return }
        let flag = Flag(), t0 = Date()
        stop = flag
        moving = (0, 0)
        emit(["event": "models_folder_move", "op": "start", "default": to == nil])
        Self.queue.async {
            var last = Date.distantPast
            var failure: ModelsFolder.Failure?
            do {
                try ModelsFolder.move(home: BlurtPaths.home, to: to, progress: { done, total in
                    guard done == total || Date().timeIntervalSince(last) > 0.2 else { return }
                    last = Date()
                    DispatchQueue.main.async { MainActor.assumeIsolated { if self.moving != nil { self.moving = (done, total) } } }
                }, cancelled: { flag.isSet }, beforeSwitch: {
                    while !flag.isSet, DispatchQueue.main.sync(execute: { MainActor.assumeIsolated { Self.busy != nil } }) { usleep(300_000) }
                    if !flag.isSet { Self.endServers(timeout: 2) }
                })
            } catch { failure = error as? ModelsFolder.Failure ?? .copy("\(error)") }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.ended(failure, seconds: Date().timeIntervalSince(t0)) } }
        }
    }

    private func ended(_ f: ModelsFolder.Failure?, seconds: Double) {
        emit(["event": "models_folder_move", "op": f == nil ? "done" : "failed", "error": f.map { "\($0)" } ?? NSNull(), "seconds": seconds])
        moving = nil
        stop = nil
        switch f {
        case nil, .cancelled?: error = nil
        case .noSpace(let needed, let free)?: error = T("settings.storage.folder.error.no_space", byteString(needed), byteString(free))
        case .busy?: error = T("settings.storage.folder.error.moving")
        case .copy(let why)?: error = T("settings.storage.folder.error.copy", why)
        }
        look()
        reload()
    }
}
