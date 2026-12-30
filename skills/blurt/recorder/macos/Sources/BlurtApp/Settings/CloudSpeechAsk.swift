// Asked once: nothing on this Mac can recognise speech, and a cloud service that can has its key. Until 1.5.2 automatic
// used it without a word; now a recording goes to a company only after a yes (docs/design/dictation.md §Cloud recognition).
// A no leaves the Dictation page's line with its Download, and Settings → Models & API to change it.
import AppKit
import BlurtCore

@MainActor
final class CloudSpeechAsk {
    static let shared = CloudSpeechAsk()
    private var waiting = false

    /// The services asked about before (record.dictation.cloud_asked).
    private var asked: [String] { Dictation.settings["cloud_asked"] as? [String] ?? [] }
    func mark(_ id: String) { if !asked.contains(id) { Dictation.set("cloud_asked", asked + [id]) } }

    /// A moment later, when nothing else is being asked: the setup assistant, an agent's setup and an open sheet have their
    /// own question about the same key.
    func soon() {
        guard !waiting else { return }
        waiting = true
        // a timer, not a block on the main queue: the queue stands still for as long as an alert is open inside one
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.waiting = false
                self?.ask()
            }
        }
    }

    /// What there is to ask: a cloud service for the jobs nothing here can do (dictation only while it is on), else OpenAI
    /// in the place of a connection without its key (CloudSpeech.displaced).
    private var question: (mark: String, id: String, jobs: [String])? {
        if let m = Dictation.shared.speechModels, let id = m.cloudAsk, !asked.contains(id) {
            let jobs = m.cloudAskJobs.filter { $0 != "dictation" || Dictation.enabled }
            if !jobs.isEmpty { return (id, id, jobs) }
        }
        guard CloudSpeech.displaced, !asked.contains(Self.movedMark) else { return nil }
        // nothing on this Mac hears either: the jobs without a model go with it, in the same question
        let models = Config.shared["asr.models"] as? [String: Any] ?? [:]
        let rest = noModel ? ASRPurpose.allCases.map(\.rawValue).filter { models[$0] == nil } : []
        return (Self.movedMark, CloudSpeech.openAIModel, rest)
    }
    private var noModel: Bool { Dictation.shared.speechModels?.ready == false }
    private static let movedMark = CloudSpeech.openAIModel + ">openai"

    private func ask() {
        guard let (tag, id, jobs) = question else { return }
        let moved = tag == Self.movedMark
        // not over a dictation or a recording: it takes the keyboard
        guard Dictation.shared.phase == .idle, appDelegate?.rec == nil, !ModelSetup.shared.shown, !AgentSetupProgress.shared.active, NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return soon() }
        let who = moved ? CloudSpeech.serviceName(CloudSpeech.replacement ?? "") : Self.service(id)
        let a = NSAlert()
        // dictation has a model on this Mac, or may have: not "no speech model on this Mac"
        let local = Dictation.shared.speechModels.map { $0.ready && !$0.selectedCloud } ?? false
        a.messageText = M(moved && jobs.isEmpty ? "models.speech.ask.title" : moved || jobs.contains("dictation") ? "models.speech.none.title" : "models.speech.rest.title", who)
        a.informativeText = M(moved && jobs.isEmpty || local ? "models.speech.ask.message" : "models.speech.none.message", who)
        // it may come up while the user types: Return doesn't answer it
        a.addButton(withTitle: M("models.speech.none.use")).keyEquivalent = ""
        a.addButton(withTitle: M("models.speech.ask.later")).keyEquivalent = "\u{1b}"
        // tests: BLURT_TEST_SPEECH_ASK=use|later answers it
        let env = ProcessInfo.processInfo.environment
        let test = env["BLURT_TEST_COMMANDS"] == "1" ? env["BLURT_TEST_SPEECH_ASK"] : nil
        if test == nil { activateApp() }
        let yes = test.map { $0 == "use" } ?? (a.runModal() == .alertFirstButtonReturn)
        mark(tag)
        if !jobs.isEmpty { mark(id) }
        emit(["event": "speech_cloud", "action": "asked", "model": id, "use": yes, "moved": moved])
        guard yes else { return }
        let to = moved ? CloudSpeech.useReplacement() : id
        if !jobs.isEmpty { Self.use(to, for: jobs) }
    }

    static func service(_ id: String) -> String {
        switch id {
        case CloudSpeech.dashScopeModel: return CloudStore.presetName("dashscope")
        case VolcengineSpeech.modelID: return CloudStore.presetName(VolcengineSpeech.preset)
        default: return CloudSpeech.service(of: id) ?? CloudSpeech.openAIService
        }
    }

    /// These jobs on it ("dictation" and ASRPurpose's; without them every one, as the Speech recognition row sets it). A
    /// job someone chose a model for keeps it.
    static func use(_ id: String, for jobs: [String]? = nil) {
        let jobs = jobs ?? ["dictation"] + ASRPurpose.allCases.map(\.rawValue)
        if jobs.contains("dictation") { Dictation.set("asr_model", id) }
        var models = Config.shared["asr.models"] as? [String: Any] ?? [:]
        for p in ASRPurpose.allCases where jobs.contains(p.rawValue) { models[p.rawValue] = id }
        if !models.isEmpty { Config.shared.set("asr.models", models) }
        if ASRPurpose.allCases.allSatisfy({ models[$0.rawValue] is String }) { Config.shared.set("asr.auto", false) }
        emit(["event": "speech_model_use", "model": id])
        Task { await SpeechModel.shared.load(); await DictationModels.shared.load() }
    }
}
