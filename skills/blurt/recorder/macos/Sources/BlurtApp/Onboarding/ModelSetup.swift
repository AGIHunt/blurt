// The setup assistant's models step (Onboarding.swift, docs/design/desktop-app.md §2.2): one Download for this Mac's
// recogniser alone (the founder, 2026-11-21: only the recogniser, ~2.5 GB, comes down during setup; the polish model
// is offered later on Home with its own size, HomePage.betterModels) — with its size before anything starts (the free
// space on this Mac in its tooltip, and on its line when it is short), then one progress bar (Stop ends it). The
// downloads themselves are the app's one download manager (App/ModelDownloads.swift): they run one after another,
// carry on when the assistant closes (a line says so; the menu-bar menu and Settings → Speech show the progress), and
// pick up again after a quit or a crash. When the set
// didn't come down, SenseVoice Small alone is offered. A list that couldn't be read (`listRead` false) is the same
// state as speech tools that didn't install (BlurtCore SpeechSetup .blocked): one sentence and one Try Again on the
// step — never a set with a model quietly left out, never two errors. Read again each time the assistant opens.
//   reads      `transcribe.py dictation-models`, `polish.py models`, `transcribe.py models` (SpeechModel)
//   downloads  ModelDownloads, nothing pinned: dictation and polish stay automatic (the recommended model runs once it
//              is installed); voice notes are re-picked with `transcribe.py auto --apply`.
//   dictation  `dictationReady`: the recogniser is in — the Try-it step works from then on, even while the polish and
//              voice-note models are still coming.
//   start now  `startNow` (docs/design/first-minute-speech.md): macOS 26's own recogniser speaks the user's language,
//              so dictation works with nothing downloaded — the step says so, offers the one cloud key, and the set
//              becomes the optional local upgrade (Download is no longer the footer's primary). `system` is where
//              macOS's language files stand (asked for here, in the background: AppleSpeech.prepare).
//   unasked   nothing (the founder, 2026-11-21; dogfood: Next on the first step started 5.9 GB with no size and no
//              free-space check). v1.0.8–1.1.0 started the recogniser and the polish model at install (startAtInstall);
//              the step now offers the recogniser with its size and the free space, and the download manager refuses a
//              download that doesn't fit (ModelDownloads: what is left + 2 GB).
import AppKit
import BlurtCore
import Combine

@MainActor
final class ModelSetup: ObservableObject {
    static let shared = ModelSetup()

    @Published private(set) var parts: [ModelBundle.Part] = []
    @Published private(set) var loading = false
    @Published private(set) var loaded = false
    /// the last read could read every list (false: the speech tools couldn't run — SpeechSetup .blocked)
    @Published private(set) var listRead = true
    /// the user asked for the small model alone
    private var only = false
    /// the user settled for the small model (it came down): the step is done, the full set stays on offer
    var settled: Bool { only && !downloading && SpeechModel.shared.model(ModelBundle.fallbackID)?.installed == true }
    /// the assistant is showing (else the download manager's toasts say how the models went)
    var shown = false
    /// Free space where the models go (MB; nil: not read yet, or unreadable): said beside the size before Download.
    @Published private(set) var freeMB: Double?
    /// macOS's language files for its recogniser. nil: not asked yet, or macOS is still looking; downloading: a request is
    /// running; supported: it ended without them (it failed), so "Downloading" is never said of nothing.
    @Published private(set) var system: AppleSpeech.Assets?
    /// Dictation works with nothing downloaded: macOS's recogniser, in a language the user speaks.
    var startNow: Bool { pretended != nil || AppleSpeech.available && AppleSpeech.locale() != nil && system != .unsupported }
    /// …and its files are here: the Try-it step works now.
    var systemReady: Bool { startNow && (pretended.map { $0 == .ready } ?? (system == .installed)) }
    /// tests: macOS's recogniser at this point, on a Mac that has none (a virtual one)
    @Published var pretended: SystemFiles?
    private var sub: AnyCancellable?

    init() {
        // the manager's progress is this step's progress
        sub = ModelDownloads.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.managerChanged() } }
        }
    }

    private var dl: ModelDownloads { ModelDownloads.shared }
    private var ids: Set<String> { Set(parts.map(\.id)) }

    var pending: [ModelBundle.Part] { ModelBundle.pending(parts.map { p in var p = p; p.installed = p.installed || finished.contains(p.id); return p }) }
    var totalMB: Double { ModelBundle.totalMB(parts) }
    /// What a stopped or cut-short download left on disk for the models still to come (MB, by id): the next download
    /// continues it, so the step says what is left, not the whole size again. Read with the list (ModelCatalog.keptBytes).
    @Published private(set) var kept: [String: Double] = [:]
    /// Already on disk of what is still to come, never more than a model's size (a model whose files are in but that
    /// still misses its detector counts as nearly whole).
    var keptMB: Double {
        downloading ? 0 : pending.reduce(0) { $0 + min(kept[$1.id] ?? 0, $1.sizeMB) }
    }
    /// What Download still has to fetch.
    var leftMB: Double { max(totalMB - keptMB, 0) }
    /// The tool that already has all of what is still to come: its copies are used, nothing is downloaded.
    var copySource: String? {
        guard let s = pending.first?.found, pending.allSatisfy({ $0.found == s }) else { return nil }
        return s
    }
    /// Some of it is on disk from before: "Resume (5.2 GB left)", "707 MB of 5.9 GB downloaded".
    var resumable: Bool { copySource == nil && keptMB >= 1 && leftMB >= 1 }
    /// this step's models that are in the manager's batch, in order
    var running: [ModelBundle.Part] { dl.queue.jobs.filter { ids.contains($0.id) }.map(\.part) }
    var finished: Set<String> { Set(dl.queue.finished).intersection(ids) }
    var current: String? { dl.current.flatMap { ids.contains($0) ? $0 : nil } }
    var line: (done: Double, total: Double)? { current == nil ? nil : dl.line }
    /// one of this step's models is downloading or waiting its turn
    var downloading: Bool { dl.queue.pending.contains { ids.contains($0.id) } }
    var failed: Bool { parts.contains { dl.failed[$0.id] != nil } }
    var ready: Bool { loaded && !parts.isEmpty && pending.isEmpty }
    var progress: (done: Double, total: Double) { ModelBundle.progress(running, finished: finished, current: current, line: line) }
    /// SenseVoice Small, when it is still missing
    var fallback: ModelBundle.Part? {
        SpeechModel.shared.model(ModelBundle.fallbackID).flatMap { $0.installed ? nil : part($0, .note) }
    }

    /// The recogniser dictation runs on is in (installed, or came down in this batch): Try it works now.
    var dictationReady: Bool {
        // macOS's recogniser, unless the app's own answer says dictation can't run yet (it picked a model still missing a file)
        if systemReady, DictationModels.shared.dictationReady != false { return true }
        guard let d = parts.first(where: { $0.kind == .dictation }) else { return listReady }
        return d.installed || finished.contains(d.id) || listReady
    }
    /// The model list says dictation can run. It counts macOS's recogniser as there without looking for the language's
    /// files, so with that one picked the files decide: a first try would fail without them.
    private var listReady: Bool {
        let d = DictationModels.shared
        guard d.dictationReady == true else { return false }
        return d.asr?.selected != AppleSpeech.modelID || system == .installed || AppleSpeech.ready()
    }
    /// The recogniser is the one coming down now (or waiting): its own bar on the Try-it step.
    var dictationProgress: (done: Double, total: Double)? {
        guard let d = parts.first(where: { $0.kind == .dictation }), !dictationReady, dl.queue.contains(d.id) else { return nil }
        return dl.progress(d.id) ?? (0, d.sizeMB)
    }
    /// What is still coming besides the recogniser (MB), once the recogniser is in.
    var restMB: Double { dl.queue.pending.filter { ids.contains($0.id) && $0.kind != .dictation }.reduce(0) { $0 + $1.sizeMB } }

    private func managerChanged() { objectWillChange.send() }

    // MARK: what this Mac gets

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        prepareSystem()
        async let d = try? SkillCLI.shared.read("transcribe.py", ["dictation-models"], timeout: 180)
        async let p = try? SkillCLI.shared.read("polish.py", ["models"], timeout: 120)
        await SpeechModel.shared.load()
        let asr = (await d)?.decode(DictationASRState.self)
        let polish = (await p)?.decode(PolishState.self)
        let speech = SpeechModel.shared
        let dictation = asr.flatMap { s in s.models.first { $0.id == s.recommended } }.map {
            ModelBundle.Part(id: $0.id, kind: .dictation, name: $0.name ?? $0.id, sizeMB: $0.sizeMB, installed: $0.installed, found: $0.found?.source)
        }
        let pm = polish.flatMap { s in s.models.first { $0.id == s.recommended } }.map {
            ModelBundle.Part(id: $0.id, kind: .polish, name: $0.name, sizeMB: $0.sizeMB, installed: $0.installed, found: $0.found?.source)
        }
        let note = speech.recommended(.note).map { part($0, .note) }
        // a list that couldn't be read: no set ("Couldn't read the models" + Try Again), never a set without that model
        // no local polish model for this Mac (8 GB: polish_models.json defaults) is a set without one, not an unread list
        let plan = ModelBundle.plan(dictation: dictation, polish: pm,
                                    polishRuns: polish.map { $0.supported && $0.recommended != nil }, note: note)
        // while the set downloads, keep the rows it started with (a read mid-download changes nothing that matters).
        // The recogniser alone: the polish and voice-note models are offered later, each with its size
        if !(downloading && plan == nil) { parts = plan?.filter { $0.kind == .dictation } ?? [] }
        listRead = plan != nil || downloading
        loaded = true
        let ids = pending.map(\.id), models = BlurtPaths.home.appendingPathComponent("models"), hub = Self.hfCache
        kept = await Task.detached(priority: .utility) {
            Dictionary(ids.map { ($0, Double(ModelCatalog.keptBytes($0, models: models, hfCache: hub)) / 1_048_576) }) { a, _ in a }
        }.value
        freeMB = await Task.detached(priority: .utility) { ModelDownloads.freeBytes().map { Double($0) / 1_048_576 } }.value
        emit(["event": "onboarding_models", "read": ["dictation": asr != nil, "polish": polish != nil, "note": note != nil],
              "parts": parts.map { ["id": $0.id, "kind": $0.kind.rawValue, "size_mb": $0.sizeMB,
                                                                   "installed": $0.installed] },
              "total_mb": totalMB])
    }

    /// Hugging Face's cache, as the scripts find it.
    nonisolated static var hfCache: URL { ModelsFolder.hub(env: agentEnvironment()) }

    /// Looks whether macOS's files are already here, and asks for nothing (the first run's first step): with them the
    /// keyboard page hears from the start.
    func lookSystem() {
        guard AppleSpeech.available, system != .installed, let l = AppleSpeech.locale() else { return }
        Task { if await AppleSpeech.assets(l) == .installed { prepareSystem() } }
    }

    /// macOS's language files asked for (nothing to fetch when they are here); dictation re-reads its model then.
    func prepareSystem() {
        guard AppleSpeech.available, system != .installed, system != .downloading else { return }
        askSystem()
    }

    private var asks = 0
    private func askSystem() {
        system = nil
        asks += 1
        let ask = asks
        AppleSpeech.prepare(via: "onboarding") { [weak self] a in
            guard let self = self, self.asks == ask else { return }
            self.asks += 1
            self.system = a
            Dictation.shared.refreshSpeechModels()
        }
        // files already on the disk take a blink: only a real fetch is called one
        guard let l = AppleSpeech.locale() else { return }
        Task {
            let a = await AppleSpeech.assets(l)
            try? await Task.sleep(nanoseconds: 500_000_000)
            if a == .supported || a == .downloading, asks == ask { system = .downloading }
        }
    }

    /// Where macOS's files stand, in what can be said of them (`online`: NetworkWatch's answer).
    enum SystemFiles: String { case checking, downloading, offline, failed, ready }
    func systemFiles(online: Bool?) -> SystemFiles {
        if let p = pretended { return p }
        switch system {
        case .installed?: return .ready
        case _ where online == false: return .offline
        case nil: return .checking
        case .supported?: return .failed
        default: return .downloading
        }
    }

    /// The languages macOS's recogniser can listen for that this user speaks (Settings' list), the one it listens for
    /// now first; English always offered.
    var systemLanguages: [String] {
        let now = AppleSpeech.code(AppleSpeech.locale())
        let all = [now].compactMap { $0 } + SpeechModel.shared.languages + ["en"]
        return Array(NSOrderedSet(array: all.filter { AppleSpeech.locales[$0] != nil })) as? [String] ?? []
    }

    /// The language dictation listens for, picked on this step: "Automatic" stays unpinned (Settings → Speech →
    /// Recognition language), another one is pinned there; macOS's files for it are asked for now.
    func chooseLanguage(_ code: String) {
        SpeechModel.shared.setLanguage(code == AppleSpeech.code(AppleSpeech.automatic) ? "auto" : code)
        emit(["event": "onboarding_language", "language": code])
        askSystem()
    }

    private func part(_ m: ASRModel, _ kind: ModelBundle.Kind) -> ModelBundle.Part {
        ModelBundle.Part(id: m.id, kind: kind, name: m.title, sizeMB: m.sizeMB, installed: m.installed, found: m.found?.source)
    }

    // MARK: download

    /// The recogniser (or `only` these), through the download manager — which first checks it fits on the disk.
    func start(only: [ModelBundle.Part]? = nil) {
        let todo = only ?? pending
        guard !todo.isEmpty else { return }
        self.only = only != nil
        emit(["event": "onboarding_models", "op": "start", "models": todo.map(\.id), "total_mb": todo.reduce(0) { $0 + $1.sizeMB }])
        dl.download(todo.map { ModelDownloadQueue.Job(id: $0.id, kind: $0.kind, name: $0.name, sizeMB: $0.sizeMB, found: $0.found) }, via: "onboarding")
    }

    /// The progress bar's Stop: the downloads end (what came down is kept), the set stays on offer.
    func cancel() {
        guard downloading else { return }
        emit(["event": "onboarding_models", "op": "stop", "model": current ?? NSNull()])
        dl.stop()
    }

    /// The assistant closed while the set downloads: one line says it carries on, and where to see it.
    func closedWhileDownloading() {
        guard downloading, !App.terminating else { return }      // a quit stops the downloads: nothing carries on
        // the first run's batch said so as it started (ModelDownloads.announceStart): nothing more until it is in
        guard ModelDownloadNotice.saysCarryOn(startSaid: dl.startSaid) else { return }
        let left = modelSize(dl.remainingMB)       // what came down of the running model isn't counted again
        var t = Island.Toast(text: T("app.models.background", left), actionTitle: T("app.models.show")) { ModelDownloads.showProgress() }
        t.seconds = 6
        island.toast(t)
    }
}
