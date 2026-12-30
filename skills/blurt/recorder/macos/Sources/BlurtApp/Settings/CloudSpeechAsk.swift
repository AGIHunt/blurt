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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.waiting = false
            self?.ask()
        }
    }

    private func ask() {
        guard Dictation.enabled, let id = Dictation.shared.speechModels?.cloudAsk, !asked.contains(id) else { return }
        guard !ModelSetup.shared.shown, !AgentSetupProgress.shared.active, NSApp.modalWindow == nil,
              !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return soon() }
        let who = Self.service(id)
        let a = NSAlert()
        a.messageText = M("models.speech.none.title", who)
        a.informativeText = M("models.speech.none.message", who)
        // it may come up while the user types: Return doesn't answer it
        a.addButton(withTitle: M("models.speech.none.use")).keyEquivalent = ""
        a.addButton(withTitle: M("models.speech.ask.later")).keyEquivalent = "\u{1b}"
        // tests: BLURT_TEST_SPEECH_ASK=use|later answers it
        let env = ProcessInfo.processInfo.environment
        let test = env["BLURT_TEST_COMMANDS"] == "1" ? env["BLURT_TEST_SPEECH_ASK"] : nil
        if test == nil { activateApp() }
        let yes = test.map { $0 == "use" } ?? (a.runModal() == .alertFirstButtonReturn)
        mark(id)
        emit(["event": "speech_cloud", "action": "asked", "model": id, "use": yes])
        if yes { Self.use(id) }
    }

    static func service(_ id: String) -> String {
        switch id {
        case CloudSpeech.dashScopeModel: return CloudStore.presetName("dashscope")
        case VolcengineSpeech.modelID: return CloudStore.presetName(VolcengineSpeech.preset)
        default: return CloudSpeech.openAIService
        }
    }

    /// Every job on it — recordings, voice notes and dictation —, as the Speech recognition row sets it.
    static func use(_ id: String) {
        Dictation.set("asr_model", id)
        Config.shared.set("asr.models", Dictionary(uniqueKeysWithValues: ASRPurpose.allCases.map { ($0.rawValue, id) }))
        Config.shared.set("asr.auto", false)
        emit(["event": "speech_model_use", "model": id])
        Task { await SpeechModel.shared.load(); await DictationModels.shared.load() }
    }
}
