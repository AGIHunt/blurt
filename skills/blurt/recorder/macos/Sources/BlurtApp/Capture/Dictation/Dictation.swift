// Dictation (听写, docs/design/dictation.md): talk, and the words are typed into whichever app has the focus —
// separate from the voice note (⌥V files into Blurt; the two never share a key).
//
//  • trigger: Fn (default; or right ⌥, or either ⌥) alone, read by an event tap (DictationKeys) and decided by
//    BlurtCore's DictationTrigger — auto (default: a tap is hands-free, holding is push-to-talk), tap / tap, or hold
//    to talk. Esc cancels — while listening, and while the text is still on its way (it is then never pasted). With Fn
//    and Accessibility, the tap is an active filter that keeps the Fn press from macOS.
//    A double tap presses Return (record.dictation.double_tap_send, on; the window is macOS's double-click interval,
//    0.3–0.5 s): idle, it cancels the dictation its first tap started and sends; right after a dictation stopped
//    (a tap, or letting go of push-to-talk and then a double tap), Return goes in once the paste has landed. So there
//    are two ways to send: tap to stop → check the words → double-tap; or double-tap instead of the stop tap. A tap
//    while the last take is still being transcribed, polished or pasted starts the next take once the double-tap
//    window has passed (the trigger is told `pending`); the takes are pasted in the order they were said
//    (DictationTakes.swift). A slightly slow double tap (the stop tap within 0.8 s of the start, nothing heard) sends
//    instead of saying "nothing heard". A start the app refuses (a recording has the mic, the mic failed, no speech
//    model) resets the trigger but keeps the tap, so a second one sends.
//  • no speech model (`transcribe.py dictation-models`, read through DictationModels at launch, after every download
//    and whenever Settings reloads it): the key doesn't listen; the island says so (with the size), and its button
//    starts the download in the app's one download manager (`Dictation.getSpeechModel` → ModelDownloads; "Show" opens
//    its progress). A dictation never downloads a model itself (`--no-download`, `no_download`). When
//    `dictation-models` couldn't run at all (the speech tools aren't set up: an offline first run), the key doesn't
//    listen either: "Dictation isn't set up yet · Set Up…" (the assistant's models step; `notSetUp`).
//  • a hands-free take nobody stops: "still listening" after 20 s without speech, the end after 3 minutes without any, the
//    ear counts down the last minute, and the 30-minute limit says so when it ends the take (BlurtCore's DictationRunaway); the tap right after is its stop.
//  • the key needs Accessibility (the Fn filter, or the monitor) or Input Monitoring (the listen-only tap). Until it
//    is heard (BlurtCore's DictationAccess decides): the menu-bar menu's top row says "Turn On Dictation…", the
//    island reminds about once a day (launch, the voice-note key, Settings), and both start the permission guide
//    (Onboarding/PermissionGuide.swift); a poll picks the grant up without a restart. macOS is never asked at launch.
//    Test builds never install a tap or ask macOS: BLURT_TEST_DICTATION_TAP=ok|failed (or `dictation tap …`)
//    simulates the answer.
//  • capture: NoteVoice (the voice note's mic → wav path; BLURT_TEST_MIC_WAV / BLURT_NOTE_WAV in tests), no silence
//    stop — you end it. The mic opens on the clean key-down (`arm`; MicEngine prepared it at launch), before the
//    trigger decides, and closes again if the press becomes a shortcut; the island says "listening" once audio
//    arrives. The models are warmed on key-down (offline-first spawns, WarmSpawn): `transcribe.py serve --preload
//    --purpose dictation` and, with polish on, `polish.py serve --preload`; the speech model also a few seconds after
//    launch (`prewarm`: dictation on, key heard, ≥ 16 GB, model installed) and as soon as the download manager brings
//    dictation's model in. The servers end with Blurt (`--parent`) and after 10 idle minutes, which is what gives their
//    memory back. One that doesn't answer and doesn't work (WarmServer.health: no CPU) is replaced at the key-down,
//    whoever started it; a request to one is given up on as soon as it hangs (DictationASRFailure.hung), and a take
//    still on its way 3 s after the stop says so ("Still recognizing… Esc to cancel"). A key press never downloads anything: the servers and the CLI run with BLURT_NO_DOWNLOAD /
//    --no-download, and without a recogniser to run on (`speechModels.ready`: the selected model and the VAD) the key
//    starts nothing — the island says the model is still downloading (Show) or offers to download it through the
//    app's one download manager (App/ModelDownloads.swift; `noSpeechModel`, DictationTakes.swift).
//  • nothing heard: the island names the mic it listened with and offers Change Mic… ("No sound from AirPods" when
//    its level never left the floor: BlurtCore NothingHeard).
//  • two running Blurts: the first that hears the key keeps it (HotkeyCenter.dictationOwner — an instance publishes
//    the key only while its listener is in, so a deaf one never holds it); the other one listens once
//    it quits.
//  • text: DictationStream cuts the audio at pauses while the user talks and transcribes + polishes each piece as it
//    completes (the warm servers; a model still loading gets record.dictation.load_budget_ms, never counted against
//    polish_timeout_ms); at key-up only the last piece is left. Any fall-back = that piece's raw text.
//    The words show under the island while the user talks (LiveTranscript, record.live_text, on;
//    DictationStream.onLive): the finished pieces' transcripts, then — quieter, provisional — the piece still being
//    said, decoded about once a second by the warm speech server as an interim request that never delays a final
//    piece (BlurtCore's DictationLiveDecode; record.dictation.live_partial, unset = on from 16 GB). Out of the way of
//    the caret (read once at the start). After the stop it shows the text actually typed (polished, structured) for
//    about 1.5 s — what a double tap would now send — then goes.
//  • insert: DictationInsert (pasteboard → ⌘V into the app in front, DictationPastePolicy → pasteboard back) — only
//    into the app the take started in; when the user moved on, the text is copied ("Copied — paste with ⌘V").
//    History: DictationHistory (history.jsonl, with asr / polish / load / total ms). A take whose speech recognition
//    failed keeps its audio and a history row, and the island says what failed, with Retry.
//  • words (DictationVocabulary, vocabulary.json): sent with every request as hints, never rewrites — the speech
//    model is biased toward them where it can be (transcribe.py), polish gets them as spelling hints with
//    the text around the cursor (DictationContext, read at the start, never stored). After the text goes in, the
//    field is watched for a minute (DictationWatch) and the user's own fixes become words (DictationLearn).
//  • off while a screen recording runs (it owns the mic) and while a voice note listens.
// Config record.dictation: enabled (true), key fn|right_option|either_option|right_command|right_control or a combination
// ("ctrl+Space", "F5"; unset = fn), mode auto|tap|hold (unset =
// auto), fn_capture (true: keep Fn from macOS's own 🌐 action), polish off|light, polish_model,
// polish_timeout_ms, load_budget_ms (12000), streaming (true), rehear (true: §Hearing again), precapture (true), builtin_mic (automatic), sounds
// (true: DictationSound), cancel_key (esc | ctrl_esc | shift_esc or a combination: DictationCancelKey), retention_days (30), keep_audio (true), asr_model (automatic), context (true), learn (true),
// double_tap_send (true), live_partial (automatic: on from 16 GB). Test hooks:
// DictationTestHooks.swift (`dictation …` on the test channel).
import AppKit
import BlurtCore
import BlurtRemoteKit
import Carbon.HIToolbox

final class Dictation {
    static let shared = Dictation()

    enum Phase: String { case idle, listening, transcribing, polishing }
    /// What the island shows: listening while a take listens, else the stage of the oldest take still on its way.
    private(set) var phase: Phase = .idle {
        didSet {
            if phase != oldValue {
                island.dictationChanged()
                RemoteServer.shared.dictationChanged(remotePhase)
            }
        }
    }
    private(set) var levels: [Float] = []
    var lastResult: [String: Any]?
    var busy: Bool { phase != .idle }

    var trigger = DictationTrigger()
    private let keys = DictationKeys()
    private var voice: NoteVoice?
    private var wav: URL?
    /// a take is listening (the mic is this take's)
    private(set) var listening = false {
        // ⇧'s style line ("Structured · ⇧ to go back") is over once the take stops listening: ⇧ does nothing then;
        // a Fn-clash notice held back while it listened is said now
        didSet {
            guard oldValue && !listening else { return }
            DictationToastKeys.droppedWhenListeningEnds.forEach { island.dropToasts(key: $0) }
            if fnClashPending { fnClashPending = false; fnClashNotice(via: "after_take") }
        }
    }
    /// the Fn-clash notice waits for the take listening now to end (`fnClashNotice`)
    private var fnClashPending = false
    private(set) var entryID = ""
    private var startedAt = Date()
    private var heardSpeech = false
    /// the speech model wrote words for this take while it was said (the live text): it is heard, never "nothing heard"
    /// (BlurtCore DictationHeard)
    private var heardWords = false
    /// the hands-free take nobody stops (BlurtCore's DictationRunaway)
    private var runaway = DictationRunaway()

    // the takes that stopped and are on their way to the cursor (DictationTakes.swift)
    var takes: [String: DictationTake] = [:]
    var queue = DictationPasteQueue<String>()
    /// ⌥L came while a take was on its way: run once that take is in (BlurtCore's DictationReformatAfterPaste)
    var reformatAfterPaste = DictationReformatAfterPaste<String>()
    /// takes whose speech recognition failed, kept (with their audio) for Retry — the last few
    var failedTakes: [String: DictationTake] = [:]
    /// takes stopped on their way by Esc, kept (with their audio) while "Cancelled" offers Undo
    var cancelledTakes: [String: DictationTake] = [:]
    /// when Return was last pressed (a hint about a missed press doesn't come after a send)
    var lastSendAt: CFTimeInterval = 0
    /// When the last take was left on the clipboard instead of typed (nil: it was typed), and whether a key was pressed
    /// since: a double tap holds its Return meanwhile (DictationCopiedGuard).
    var copiedAt: CFTimeInterval?
    var keyAfterCopy = false
    /// Settings' model list (DictationModels) → `speechModels`; the history being cleared or edited
    var observers: [Any] = []
    /// `transcribe.py dictation-models`: can a take run with nothing downloaded (the selected model and the VAD), what
    /// is missing, the recommended and configured models (nil: not known yet — the key then listens as before)
    var speechModels: DictationSpeechModels?
    /// tests (`dictation front NAME`): the app in front as far as the paste check knows (the pad is always the field)
    var testFront = "test-pad"

    /// The stage changed, a take started or stopped, or one is in or gone: the island's phase and the trigger's
    /// `pending` follow.
    func updatePhase() {
        let first = queue.ids.first { $0 != queue.delivering }.flatMap { takes[$0]?.stage }
        phase = listening ? .listening : editWork != nil ? .polishing : first ?? .idle
        trigger.pending = !queue.isEmpty || inserting
    }
    /// pieces transcribed and polished while the user talks (DictationStream)
    private var stream: DictationStream?
    /// the mic was opened on the key-down (`arm`), before the trigger decided: kept by `start`, closed when the press
    /// turns out to be something else
    private var precaptured = false
    /// the mic is open for a press that hasn't started yet (its audio file must not be deleted under it)
    var precapturing: Bool { precaptured }
    /// the Mac as the key went down, and when the last take stopped (readMachine)
    private var machine: DictationMachine?
    private var lastTakeAt: Date?
    /// when the key went down (the mic's start latency is measured from here)
    private var armedAt: CFTimeInterval = 0
    /// audio is arriving: the island says "listening" only from here
    private(set) var micLive = false
    /// the listening aura shows from here (DictationGlow: after the double-tap window for a tap-started take)
    private(set) var glowFrom: CFTimeInterval = 0
    var glowOn: Bool { phase == .listening && micLive && CACurrentMediaTime() >= glowFrom }
    /// tests: the "microphone" (a wav) — `dictation wav PATH`, else BLURT_TEST_MIC_WAV / BLURT_NOTE_WAV
    var testWav: String?
    /// tests: stop the next dictation at this point of the wav, as a key-up would (`dictation stop-after S`): a release
    /// timed to the audio, which a command sent from outside can't be — counted in audio fed, not by a timer (a
    /// background test app's timers are coalesced: a wall-clock stop came 0.2–1.8 s late, later when the app was idle)
    var testStopAfter: Double?
    private var front: NSRunningApplication?
    /// what "the same app" is compared by at paste time: the front app's pid at the key-down (tests: `testFront`)
    private var frontKey = ""
    private var holdTimer: Timer?
    private var escRegistered = false
    var polishServer: Process?
    /// whether `polishServer` is starting, up or on its way out (main thread)
    var polishSlot = WarmServerSlot()
    /// `polish.py models` said a model is installed and selected (refreshed at launch and by Settings)
    private(set) var polishModel: String?
    private var generation = 0
    /// this take's live transcript (LiveTranscript's session)
    private var liveSession = 0
    /// the words of a press that hasn't started yet (shown once it does)
    private var heldLive: (committed: String, pending: String)?
    /// the text around the cursor when this dictation started (polish's hints; never stored unless debugging)
    private var context: DictationContext?
    /// a double tap came for a take still on its way (DictationTake.sendAfterPaste): Return once it has been pasted
    /// (the island's ears say "sending" meanwhile)
    var sendQueued: Bool { takes.values.contains { $0.sendAfterPaste } }
    /// the paste is under way (⌘V posted, the clipboard not back yet)
    var inserting = false { didSet { updatePhase() } }

    /// The app in front now, as the paste check compares it with the take's start.
    var currentFrontKey: String {
        DictationInsert.testMode ? testFront : NSWorkspace.shared.frontmostApplication.map { "\($0.processIdentifier)" } ?? ""
    }

    // the style of this take (DictationStyles.swift; docs/design/dictation-styles.md)
    /// the router's decision so far: the app's style at the key-down, then ⇧ / the island
    var styleDecision: DictationStyleRouter.Decision?
    /// ⇧ / the island this take (the last choice wins), and how often it was switched
    var explicitStyle: (style: DictationStyle, source: DictationStyleSource)?
    var styleToggles = 0
    /// this take translated (⌘ / the island's left half / the app's setting: DictationTranslating.swift)
    var translating = TranslateState()
    /// the bundle id the take goes into (the app in front at the key-down)
    var styleBundle: String?
    /// tests (`dictation style app BUNDLE`): the app a take counts as going into (the pad is always the field)
    var testStyleBundle: String?
    // voice edit (DictationEdit.swift; docs/design/voice-edit.md)
    /// the take in hand is an instruction for an edit, not text; and it came from the phone's key
    private(set) var editTake = false
    private(set) var editFromPhone = false
    private var startingEdit = false
    var editListening: Bool { listening && editTake }
    var editDownAt: CFTimeInterval?
    /// the edit being made, the rewrite waiting for Apply, the last one written (its Undo)
    var editWork: DictationEdit?
    var editPreview: DictationEdit?
    var lastEdit: DictationEdit?
    /// a rewrite's preview has ↩ and Esc (holdPreviewKeys), and when ↩ was last taken
    var previewKeys: NSObjectProtocol?
    var previewReturnAt: CFTimeInterval = -1
    /// what dictation typed last
    var lastTyped: DictationTyped?
    var hearsKeys: Bool { keys.installed }
    /// what reformat-last works on: the last paste, its versions and where it went
    var lastPaste: DictationLastPaste?
    /// the style the island's ear shows while listening (nil: light, the quiet default)
    var listeningStyle: DictationStyle? {
        guard phase == .listening, let s = styleDecision?.style else { return nil }
        // no model to structure with: the ear doesn't show a list it can't make (stylesNeedModel)
        return s.structures && stylesNeedModel ? nil : s
    }

    var elapsed: Double { phase == .listening ? voice?.elapsed ?? Date().timeIntervalSince(startedAt) : 0 }
    /// The right ear's clock while listening: the time so far, in the last minute the time left ("−0:29") before the limit.
    var earClock: String {
        let clock = DictationRunaway.clock(elapsed: elapsed).text
        // translated: the target before the clock ("EN 0:02"), beside the translate glyph
        guard listeningTranslate else { return clock }
        return DictationTranslateHint.earTarget(Dictation.translateConfig.target) + " " + clock
    }
    /// The clock counts down to the limit (the last minute): the island draws it in attention amber.
    var earCountdown: Bool { DictationRunaway.clock(elapsed: elapsed).countdown }

    // MARK: settings (record.dictation.*)

    static var settings: [String: Any] { recordConfig()["dictation"] as? [String: Any] ?? [:] }
    static func set(_ key: String, _ value: Any?) { Config.shared.set("record.dictation.\(key)", value) }
    static var enabled: Bool { settings["enabled"] as? Bool ?? true }
    /// Fn unless the user picked another key (≤ 0.8 stored nothing for right ⌥, the old default: they get Fn now)
    static var key: DictationTrigger.Key { DictationTrigger.Key(rawValue: settings["key"] as? String ?? "") ?? .fn }
    static var mode: DictationTrigger.Mode { DictationTrigger.Mode(rawValue: settings["mode"] as? String ?? "") ?? .auto }
    /// With Fn: an active tap keeps the Fn press from macOS's own 🌐 action (needs Accessibility)
    static var fnCapture: Bool { settings["fn_capture"] as? Bool ?? true }
    static var polishOn: Bool { (settings["polish"] as? String ?? "light") != "off" }
    static var polishTimeout: Double { polishTimeoutSet ?? 3 }
    /// the Polish time limit, when it was set (Dictation > Settings): it also holds for a cloud answer and for the whole wait
    static var polishTimeoutSet: Double? { (settings["polish_timeout_ms"] as? NSNumber).map { max(0.5, $0.doubleValue / 1000) } }
    /// how long a cold model (server start + load) may take: never counted against polish_timeout_ms
    /// Structured's one pass over the whole take (record.dictation.structure_timeout_ms; the generation alone)
    static var structureTimeout: Double {
        (settings["structure_timeout_ms"] as? NSNumber).map { max(1, $0.doubleValue / 1000) } ?? max(10, polishTimeout)
    }
    /// the text is typed this long after the stop, with what is there by then (DictationHurry); 0: no such limit
    static var typeBy: Double? { (settings["type_by_ms"] as? NSNumber).map { $0.doubleValue / 1000 } }
    static var loadBudget: Double { max(1, (settings["load_budget_ms"] as? Double ?? 12000) / 1000) }
    /// transcribe and polish while talking (DictationStream); off = everything after key-up, the old way
    static var streaming: Bool { settings["streaming"] as? Bool ?? true }
    /// hear the pieces again in windows while talking (docs/design/dictation.md §Hearing again)
    static var rehear: Bool { settings["rehear"] as? Bool ?? true }
    /// the window's length: record.dictation.rehear_window_s when set, else the selected speech model's
    /// (asr_models.json rehear_window_s: Qwen3-ASR 1.7B 30 s, 0.6B 20 s), else 10 s
    static var rehearWindow: Double {
        max(4, settings["rehear_window_s"] as? Double ?? ModelCatalog.rehearWindow(shared.speechModels?.selected))
    }
    /// optional local secondary speech model (record.dictation.second_asr_model) for dual-ASR comparison
    static var secondAsrModel: String? {
        guard let raw = settings["second_asr_model"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !["off", "none", "auto"].contains(trimmed.lowercased()) else { return nil }
        return trimmed
    }
    /// optional tertiary/cloud speech model (record.dictation.third_asr_model) for 3-way parallel voting
    static var thirdAsrModel: String? {
        guard let raw = settings["third_asr_model"] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !["off", "none", "auto"].contains(trimmed.lowercased()) else { return nil }
        return trimmed
    }
    /// the live text also shows the piece still being said (interim decodes about once a second): unset = by the
    /// machine (not on the light / minimal tiers, < 16 GB), true / false
    static var livePartial: Bool {
        settings["live_partial"] as? Bool
            ?? DictationLiveDecode.tierAllows(ramGB: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824)
    }
    /// open the mic on the key-down, before the trigger has decided (the first words aren't lost)
    static var precapture: Bool { settings["precapture"] as? Bool ?? true }
    /// the Mac's own mic for dictation: unset = automatic (when the default input is Bluetooth), true / false
    static var builtInMicSetting: Bool? { settings["builtin_mic"] as? Bool }

    /// The key that cancels a take (record.dictation.cancel_key), Esc by default.
    static var cancelKey: DictationCancelKey { (settings["cancel_key"] as? String).flatMap(DictationCancelKey.init) ?? .esc }
    /// An Esc that isn't the cancel key (⌃Esc chosen, Esc alone pressed): a key like any other to the trigger.
    static let plainEscape = -DictationTrigger.escape
    /// A key known only by its count (DictationKeys.joinedUnheard).
    static let unheardKey = -1
    static var retentionDays: Int { settings["retention_days"] as? Int ?? 30 }
    /// on unless turned off (v1.0.3: the recordings are what a feedback report sends, docs/design/feedback.md)
    static var keepAudio: Bool { settings["keep_audio"] as? Bool ?? true }
    /// the Dictation Lab: keep the audio of this many more dictations (collecting cases from real use)
    static var labKeepNext: Int { (settings["lab_keep_next"] as? NSNumber)?.intValue ?? 0 }
    /// only the user's voice is typed (issue #26, docs/design/voiceprint.md). Settings turns it on only once a voice is
    /// enrolled (VoiceprintModel). The speech server (transcribe.py, per request from this same config) silences
    /// another speaker's cuts before the recogniser hears them; DictationStream reuses each piece's verdict for
    /// whatever else hears that audio. Voice notes and recordings are never gated: they are meant to keep everyone.
    static var onlyMyVoice: Bool { settings["only_my_voice"] as? Bool ?? false }
    /// read the text around the cursor for polish (Accessibility, read-only)
    static var contextOn: Bool { settings["context"] as? Bool ?? true }
    /// watch the field after typing and learn the user's fixes
    static var learnOn: Bool { settings["learn"] as? Bool ?? true }
    /// a double tap of the key presses Return ("send"; after a dictation, once it is pasted)
    static var doubleTapSend: Bool { settings["double_tap_send"] as? Bool ?? true }
    /// log every event the trigger gets (`dictation_keytrace`; debugging a real keyboard)
    static var keyTrace: Bool { settings["key_trace"] as? Bool ?? false }
    /// per-category / per-app styles (unset = light everywhere, with the category's variant)
    static var styleConfig: DictationStyleConfig { DictationStyleConfig(json: settings["styles"] as? [String: Any]) }
    static func setStyleConfig(_ c: DictationStyleConfig) { set("styles", c.json) }
    /// after a take that sounds like a list but was typed as prose, the island offers to make it one
    static var suggestLists: Bool { settings["suggest_lists"] as? Bool ?? true }
    /// suggest an app's style from how the user switches there (never switches by itself)
    static var learnStyles: Bool { settings["learn_styles"] as? Bool ?? true }

    // MARK: modifier tap (structured / translate)

    /// How ⇧ alone while dictating asks for Structured, ⌘ alone for Translate: a double tap (the default) or a single
    /// tap (record.dictation.modifier_tap; per-key modifier_tap_shift / modifier_tap_command override it).
    /// A lone modifier was too easy to hit by accident. ⇧ still reaches the app in front while dictating, so the
    /// input method's own ⇧ (Chinese / English, full / half width) keeps working; a double ⇧ switches it twice, back
    /// where it was. Set either key back to "single" to keep the old feel.
    static var modifierTap: DictationTrigger.ModifierTap {
        (settings["modifier_tap"] as? String).flatMap(DictationTrigger.ModifierTap.init) ?? DictationTrigger.shippedModifierTap
    }
    static var modifierTapShift: DictationTrigger.ModifierTap {
        (settings["modifier_tap_shift"] as? String).flatMap(DictationTrigger.ModifierTap.init) ?? modifierTap
    }
    static var modifierTapCommand: DictationTrigger.ModifierTap {
        (settings["modifier_tap_command"] as? String).flatMap(DictationTrigger.ModifierTap.init) ?? modifierTap
    }
    /// the double-tap window (record.dictation.modifier_double_tap_window_s, unset = 0.35 s)
    static var modifierDoubleTapWindow: Double { (settings["modifier_double_tap_window_s"] as? NSNumber)?.doubleValue ?? 0.35 }
    /// the cooldown after a fire (record.dictation.modifier_cooldown_s, unset = 0.5 s)
    static var modifierCooldown: Double { (settings["modifier_cooldown_s"] as? NSNumber)?.doubleValue ?? 0.5 }

    // MARK: launch / settings changed

    /// At launch (the menu-bar app): history retention, the key tap; if the key can't be heard, ask macOS (once per
    /// version) and say so on the island (about once a day). The menu-bar menu's top row stays until it works.
    func install() {
        keys.onEvent = { [weak self] e in self?.handle(e) }
        keys.onChange = { [weak self] in self?.listenerChanged() }
        Hotkeys.shared.onDictationKey = { [weak self] down, t in self?.comboKey(down: down, time: t) }
        DictationSound.preload()
        pruneHistory("launch")
        watchRetention()
        // ≤ 0.7: a once-ever flag that silenced the reminder for good after one unseen toast
        if Config.shared["app.dictation_prompted"] != nil { Config.shared.set("app.dictation_prompted", nil) }
        apply()
        refreshPolishModel()
        refreshSpeechModels()
        watchModelChanges()
        seedVocabulary()
        watchHistoryClear()
        watchFnApps()
        DictationWatch.shared.onLearned = { term in Dictation.toastLearned(term) }
        DictationWatch.shared.onSuggested = { terms in Dictation.toastSuggested(terms) }
        // a fix to an ordinary word (a contraction, an inflection the word list lacks) is grammar, not a term
        DictationLearn.spelledRight = { w in
            var count = 0
            return NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false,
                                                       inSpellDocumentWithTag: 0, wordCount: &count).location == NSNotFound
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.launchCheck() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.prewarm("launch") }
        // the mic's engine, set up but not started: the key-down only has to start it
        if Dictation.enabled { MicEngine.shared.prepare(builtIn: Dictation.useBuiltInMic) }
    }

    /// The speech model loaded a few seconds after launch (and when the key starts being heard), so the first
    /// dictation doesn't wait ~6 s for it (newc008). Only when dictation is on and its key is heard, the Mac has 16 GB
    /// or more, and the dictation model is installed (`transcribe.py dictation-models`: nothing is ever downloaded
    /// for this), and macOS hasn't reported memory pressure in the last 10 minutes (MemoryPressure). At utility
    /// priority; the server ends again after 10 idle minutes, with Blurt, and when memory runs short.
    func prewarm(_ why: String) {
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        let skip: String? = !Dictation.enabled ? "off" : !tapInstalled ? "key_not_heard" : gb < 15 ? "memory" :
            WarmSpawn.testNoServers ? "test" : phase != .idle ? "busy" : MemoryPressure.shared.recent ? "memory_pressure" : nil
        if let s = skip { return emit(["event": "dictation_prewarm", "why": why, "skipped": s]) }
        refreshSpeechModels { [weak self] in
            guard let self = self, let m = self.speechModels, m.ready, Dictation.enabled else {
                return emit(["event": "dictation_prewarm", "why": why, "skipped": "not_installed",
                             "model": self?.speechModels?.selected ?? NSNull()])
            }
            // macOS's own recogniser: nothing of ours to load (the system keeps its own warm)
            guard m.selected != AppleSpeech.modelID else {
                return emit(["event": "dictation_prewarm", "why": why, "skipped": "builtin", "model": m.selected])
            }
            VoiceInput.warmSpeechModel(dictation: true)
            // both models stay from here on where there is room (_common.py room_idle): polish is up before the first take too
            if gb >= 30, Dictation.polishOn { self.warmPolish() }
            emit(["event": "dictation_prewarm", "why": why, "model": m.selected])
        }
    }

    /// `transcribe.py dictation-models` → `speechModels`: read once, through DictationModels (Settings' rows, the
    /// download manager's sizes and the key all go by the same answer; `then` on the main thread).
    func refreshSpeechModels(then: (() -> Void)? = nil) {
        MainActor.assumeIsolated {
            Task { @MainActor in
                await DictationModels.shared.load()
                if let a = DictationModels.shared.asr { self.setSpeechModels(a.dictionary); then?(); return }
                // the list can't be read (no speech tools yet: a first run before uv): macOS's recogniser, once its
                // language's files are here (docs/design/first-minute-speech.md)
                AppleSpeech.prepare(via: "no_tools") { a in
                    if a == .installed, self.speechModels == nil { self.setSpeechModels(AppleSpeech.dictationModels) }
                    then?()
                }
            }
        }
    }

    /// The dictation-models answer (the CLI's, or Settings' when it reloads it). A take that failed for lack of a
    /// model, when a model is there now: the island offers Retry for it.
    func setSpeechModels(_ r: [String: Any]) {
        guard let m = DictationSpeechModels(r) else { return }
        let was = speechModels
        speechModels = m
        if was?.ready != m.ready || was?.missing != m.missing {
            emit(["event": "dictation_models", "selected": m.selected, "ready": m.ready, "installed": m.selectedInstalled,
                  "missing": m.missing, "recommended": m.recommended])
        }
        if was?.ready == false, m.ready { modelArrived() }
        MainActor.assumeIsolated { CloudSpeechAsk.shared.soon() }
        // dictation runs on macOS's recogniser: its language's files asked for (once; nothing when they are here)
        // (a cloud service too: macOS's recogniser gives its live text)
        if m.selected == AppleSpeech.modelID || m.selectedCloud || Dictation.selectedHasNoLiveText, was?.selected != m.selected {
            AppleSpeech.prepare(via: "dictation")
        } else {
            AppleSpeech.look()
        }
    }

    /// The speech models that answered a live-text request with `interim_unsupported` (record.dictation.no_interim):
    /// their live text comes from macOS's recogniser (AppleSpeech.forLiveText).
    static var selectedHasNoLiveText: Bool {
        guard let s = shared.speechModels?.selected else { return false }
        return (settings["no_interim"] as? [String] ?? []).contains(s)
    }

    /// The selected model can't give live text: remembered, and macOS's recogniser readied for it. True when the live
    /// text can go on from macOS's recogniser now (the stream then keeps asking instead of turning it off).
    func noLiveText() -> Bool {
        guard let s = speechModels?.selected, s != AppleSpeech.modelID else { return false }
        var ids = Dictation.settings["no_interim"] as? [String] ?? []
        if !ids.contains(s) {
            ids.append(s)
            Dictation.set("no_interim", ids)
            emit(["event": "dictation_interim_source", "model": s, "source": "apple_speech", "ready": AppleSpeech.ready()])
            AppleSpeech.prepare(via: "live_text")
        }
        return AppleSpeech.ready()
    }

    /// Dictation listens with the Mac's own mic (DictationMicChoice: automatic = when the default input is Bluetooth).
    static var useBuiltInMic: Bool {
        if DictationInsert.testMode { return false }
        return DictationMicChoice.useBuiltIn(setting: builtInMicSetting, defaultIsBluetooth: AudioDevices.defaultInputIsBluetooth,
                                             builtInAvailable: AudioDevices.builtInInput() != nil)
    }

    /// The words every user obviously says: the agents, Blurt itself, each project's name and key (source "project",
    /// once; a removed one stays removed). At launch and when Settings → Dictation opens.
    func seedVocabulary() {
        let ps = ProjectStore.shared.projects.map { (name: $0.name, key: $0.key) }
        DispatchQueue.global(qos: .utility).async {
            let added = DictationVocabulary.shared.seed(projects: ps)
            if !added.isEmpty { emit(["event": "dictation_vocab_seed", "added": added]) }
        }
    }

    /// "Added “Claude” to Words · Undo" — a fix became a word (the same fix seen twice, or Add on the line below).
    static func toastLearned(_ term: String) { toastLearned([term]) }

    static func toastLearned(_ terms: [String]) {
        let list = terms.joined(separator: Loc.t("main.dictation.correct.sep", table: "Main"))
        island.toast(Loc.t("dictation.toast.learned", table: "Dictation", list), key: "dictation.learned", icon: .check,
                     actionTitle: Loc.t("dictation.toast.undo", table: "Dictation"), action: {
            for t in terms { DictationVocabulary.shared.forget(t) }
            emit(["event": "dictation_vocab_undo", "terms": terms])
        })
        emit(["event": "dictation_learned_toast", "terms": terms])
    }

    /// "New word from your edit: Claude · Add to Words" — every time an edit names a word Words doesn't have yet
    /// (confirmNames). Left
    /// alone, it stays a suggestion (the Words tab lists it), and the same fix a second time adds it by itself.
    static func toastSuggested(_ terms: [String]) {
        let list = terms.joined(separator: Loc.t("main.dictation.correct.sep", table: "Main"))
        island.toast(Loc.t("dictation.toast.suggested", table: "Dictation", list), key: "dictation.learned", seconds: 8,
                     actionTitle: Loc.t("main.dictation.correct.add", table: "Main"), action: {
            for t in terms { DictationVocabulary.shared.accept(t) }
            emit(["event": "dictation_vocab_accept", "terms": terms, "via": "island"])
            toastLearned(terms)
        })
        emit(["event": "dictation_suggested_toast", "terms": terms])
    }

    // MARK: retention

    /// The history's retention (record.dictation.retention_days: entries, their recordings and cursor context) and the
    /// recordings no entry keeps — off the main thread, never while a take listens or is on its way. A take cut short
    /// by a quit comes back as "interrupted", with Retry (DictationHistory.recoverInterrupted).
    func pruneHistory(_ why: String) {
        guard phase == .idle, queue.isEmpty else { return }
        retentionDay = DictationCloud.dayString(Date())
        let days = Dictation.retentionDays
        DispatchQueue.global(qos: .utility).async {
            let n = DictationHistory.shared.prune(days: days)
            DispatchQueue.main.async {
                emit(["event": "dictation_prune", "why": why, "removed": n])
                DictationHistoryWindow.shared.reloadIfOpen()
            }
        }
    }

    private var retentionDay = ""

    /// A menu-bar app runs for weeks (a Mac sleeps rather than restarts): the retention is kept on waking and once a
    /// day, not only at launch.
    private func watchRetention() {
        let o = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                                  queue: .main) { [weak self] _ in
            self?.pruneHistory("wake")
            // a night asleep: the models wake with the Mac, not with the first take
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.prewarm("wake") }
        }
        observers.append(o)
        let t = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            guard let self = self, DictationCloud.dayString(Date()) != self.retentionDay else { return }
            self.pruneHistory("day")
        }
        t.tolerance = 600
        RunLoop.main.add(t, forMode: .common)
        observers.append(t)
    }

    // MARK: quitting

    /// How long a quit waits for the takes on their way to be typed.
    static let quitBudget: Double = 3

    /// Blurt is quitting (AppDelegate.applicationShouldTerminate): a take still listening is ended as a key-up would
    /// (not thrown away), the takes on their way get `quitBudget` to be typed, and any still unfinished then goes into
    /// the history as interrupted with its recording — the page offers Retry, nothing said is lost. A cancelled take
    /// waiting for its Undo goes (it was cancelled).
    func prepareForQuit(_ done: @escaping () -> Void) {
        dropPrecapture()
        if listening { finish(ended: false) }
        for t in cancelledTakes.values { try? FileManager.default.removeItem(at: t.wav) }
        cancelledTakes = [:]
        let deadline = CACurrentMediaTime() + Dictation.quitBudget
        func wait() {
            guard !takes.isEmpty, CACurrentMediaTime() < deadline else {
                for t in takes.values where FileManager.default.fileExists(atPath: t.wav.path) {
                    t.stream.cancel()
                    let bundle = t.bundle ?? t.front?.bundleIdentifier
                    DictationHistory.shared.append(DictationEntry(
                        id: t.id, time: t.started, app: AppNames.name(for: bundle, running: t.front), bundle: bundle,
                        duration: t.duration, raw: "", polished: nil, text: "", model: nil, fellBack: false,
                        reason: DictationHistory.interruptedReason, insert: "none", audio: "audio/\(t.wav.lastPathComponent)"))
                    emit(["event": "dictation_interrupted", "id": t.id, "stage": "\(t.stage)"])
                }
                emit(["event": "dictation_quit_ready", "left": takes.count])
                takes = [:]
                return done()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { wait() }
        }
        wait()
    }

    /// The setup assistant (first launch) walks the permissions itself: no toast on top of it.
    private var assistantShows: Bool { Onboarding.needed && ProcessInfo.processInfo.environment["BLURT_NO_ONBOARDING"] == nil }

    /// At launch macOS is never asked (DictationAccess.asksAtLaunch): only the island's reminder, whose button starts
    /// the permission guide; a guide cut short by a relaunch (Screen Recording) carries on.
    private func launchCheck() {
        MainActor.assumeIsolated { PermissionGuide.shared.resumeIfNeeded() }
        if !assistantShows { nudge("launch") }
    }

    /// Posted after every `apply` (a setting changed): what shows the key or the mode follows (the setup assistant).
    static let settingsChanged = Notification.Name("dev.blurt.dictation.settings.changed")

    /// What apply() reads of record.dictation, as it last read it (nil before install): reloadIfChanged tells an edit
    /// made outside Settings from it. The rest of record.dictation is read when a take needs it.
    private var applied: NSDictionary?
    private static var applySettings: NSDictionary {
        let s = settings
        return ["enabled", "key", "cancel_key", "mode", "double_tap_send", "retention_days", "fn_capture", "modifier_tap", "modifier_tap_shift", "modifier_tap_command",
                "modifier_double_tap_window_s", "modifier_cooldown_s"].reduce(into: [String: Any]()) { $0[$1] = s[$1] } as NSDictionary
    }

    /// BA-49: record.dictation's key, mode or switch changed outside Settings (~/.blurt/config.json by hand or by an
    /// agent): apply() now, not at the next launch. True when it had. Cheap (Config caches by the file's signature): the
    /// resident app calls it on activation and every 2 s; Settings applies its own changes, so they never count.
    @discardableResult
    func reloadIfChanged() -> Bool {
        guard applied != nil, Dictation.applySettings != applied else { return false }
        emit(["event": "dictation_settings_reloaded"])
        apply()
        return true
    }

    /// Re-reads the settings: the tap on or off, the key and the mode.
    func apply() {
        DictationFrontApp.watch()
        applied = Dictation.applySettings
        DictationHistory.shared.keepNothing = Dictation.retentionDays == 0
        let keyBefore = trigger.key
        trigger.key = Dictation.key
        trigger.mode = Dictation.mode
        trigger.doubleTap = Dictation.doubleTapSend
        trigger.doubleTapWindow = DictationTrigger.sendWindow
        trigger.modifierTapShift = Dictation.modifierTapShift
        trigger.modifierTapCommand = Dictation.modifierTapCommand
        trigger.modifierDoubleTapWindow = Dictation.modifierDoubleTapWindow
        trigger.modifierCooldown = Dictation.modifierCooldown
        keys.watchedKeyCodes = trigger.key.keyCodes
        keys.ownCombo = trigger.key.combo
        keys.countsKeys = trigger.key == .rightCommand || trigger.key == .rightControl
        keys.wantsFilter = Dictation.enabled && trigger.key == .fn && Dictation.fnCapture
        // another running Blurt (a release next to a dev build) already listens to this key: it keeps it — two
        // listeners would both type — and this one takes over when that one quits (App.otherInstancesChanged)
        let hk = Hotkeys.shared
        hk.testBuild = DictationInsert.testMode
        deferredTo = Dictation.enabled && hk.resident ? hk.dictationOwner(trigger.key.rawValue) : nil
        hk.setDictation(key: Dictation.enabled ? trigger.key.combo : nil, held: deferredTo == nil,
                        cancel: Dictation.enabled ? Dictation.cancelKey.combo : nil)
        if Dictation.enabled && deferredTo == nil {
            // DictationKeys polls (and listens for Blurt being activated) until the key is heard everywhere; test
            // builds only simulate macOS, and only when a test says something about it
            keys.start()
            hk.dictationKey = tapInstalled ? trigger.key.rawValue : nil     // published only while it is heard
        } else {
            keys.stop()
            hk.dictationKey = nil
            // a take still listening ends here as if its key came up (what was said goes in); the takes already on
            // their way finish and paste — they belong to the app they started in, whoever has the key now (v0.9
            // dogfood: another Blurt quitting threw a finished take away, its audio deleted under the CLI)
            if listening { trigger.reset(active: false); stop() }
        }
        // the key changed while a take listens (Settings, the Fn-clash notice's "Use Right Option"): the key it started
        // with no longer stops it, so it ends here as if that key came up — what was said goes in (v0.9 review: a Fn
        // take left listening with no key to stop it)
        if DictationFnClash.keyChangeEndsTake(listening: listening, from: keyBefore, to: trigger.key) {
            emit(["event": "dictation_key_changed_mid_take", "id": entryID, "from": keyBefore.rawValue, "to": trigger.key.rawValue])
            trigger.reset(active: false)
            stop()
        }
        lastAccess = access
        NotificationCenter.default.post(name: Dictation.settingsChanged, object: nil)
        emit(["event": "dictation_keys", "enabled": Dictation.enabled, "tap": tapInstalled, "listener": keys.kind.rawValue,
              "key": trigger.key.rawValue, "filter": keys.filtering,
              "mode": trigger.mode.rawValue, "double_tap": trigger.doubleTap, "double_tap_window": trigger.doubleTapWindow, "input_monitoring": DictationKeys.inputMonitoring, "accessibility": DictationKeys.accessibility,
              "test_mode": DictationInsert.testMode, "deferred_to": deferredTo.map { Int($0) } ?? NSNull()])
    }

    /// The key is heard in other apps: a tap made with Input Monitoring, or the Accessibility monitor — a combination's
    /// Carbon hot key needs neither.
    var tapInstalled: Bool { trigger.key.combo == nil ? keys.installed : Hotkeys.shared.dictationState.worksInMenu }
    var listenerKind: DictationListenerKind { keys.kind }
    var tapGeneration: Int { keys.tapGeneration }
    /// The Fn filter runs (macOS's own Fn action is kept out), and how many Fn changes it kept.
    var fnFiltering: Bool { keys.filtering }
    var fnSwallowed: Int { keys.swallowed }
    /// When the key was last heard while another app was in front (Settings → Dictation; only the user can do this).
    var lastKeyFromOtherApp: Date? { keys.lastOtherApp }
    private var lastAccess: DictationAccess?

    // tests (DictationTestHooks): the listener's paths without macOS
    func testRefreshListener(_ via: String) { keys.refresh(via: via) }
    func testFilterDecision(_ code: Int) -> Bool { keys.testFilterDecision(keyCode: code) }
    /// The permission guide saw Accessibility or Input Monitoring change: the listener now, not at its next poll.
    func refreshListener(via: String) {
        guard Dictation.enabled else { return }
        keys.refresh(via: via)
    }
    func testTapDisabled() { keys.tapDisabled("timeout") }
    func testHeard(keyCode: Int, otherApp: Bool) {
        let down: UInt64 = keyCode == 61 ? 0x80040 : keyCode == 58 ? 0x80020 : keyCode == 63 ? 0x800000 : 0
        keys.flags(keyCode, down, otherApp: otherApp)
        keys.flags(keyCode, 0x100, otherApp: otherApp)
    }

    /// The listener changed (a poll, Blurt activated, a tap made again): say once that dictation works now.
    private func listenerChanged() {
        // the key is heard now: unless another Blurt already hears it (then that one keeps it, this one stops
        // listening), publish it; not heard any more: unpublish, so another instance that can hear it takes over
        let hk = Hotkeys.shared
        if Dictation.enabled, hk.resident, deferredTo == nil {
            let heard = tapInstalled ? trigger.key.rawValue : nil
            if heard != nil, hk.dictationKey == nil, hk.dictationOwner(trigger.key.rawValue) != nil { return checkOwner(via: "heard") }
            hk.dictationKey = heard
        }
        let now = access
        if let before = lastAccess, DictationAccess.confirm(before: before, after: now) { confirmOn() }
        lastAccess = now
    }

    /// What the cues go by: on, and is the key heard (the tap, not a permission check).
    var access: DictationAccess { DictationAccess(enabled: Dictation.enabled, tapInstalled: tapInstalled, deferred: deferredTo != nil) }
    /// On but deaf: the menu row, Settings → Dictation's warning, the island's reminder. Not while another Blurt has
    /// the key (nothing to set up here — the launch reminder included).
    var needsSetup: Bool { access.needsSetup }
    /// The pid of the other running Blurt that listens to the dictation key instead of this one.
    private(set) var deferredTo: pid_t?

    /// Another Blurt started or quit: listen again if the key is free now (or leave it, if one has it).
    func checkOwner(via why: String) {
        guard Dictation.enabled else { return }
        let before = deferredTo
        let owner = Hotkeys.shared.dictationOwner(trigger.key.rawValue)
        guard owner != before else {
            // a combination the other one had for something else may be held here now (HotkeyCenter.apply)
            if before == nil, trigger.key.combo != nil { Hotkeys.shared.dictationKey = tapInstalled ? trigger.key.rawValue : nil }
            return
        }
        apply()
        emit(["event": "dictation_owner", "via": why, "deferred_to": deferredTo.map { Int($0) } ?? NSNull(),
              "before": before.map { Int($0) } ?? NSNull()])
    }

    /// "Dictation is on: tap right Option to talk" — once, when the key starts being heard.
    private func confirmOn() {
        Config.shared.set("app.dictation_nudged_at", nil)
        var t = Island.Toast(text: Loc.t("dictation.toast.on.\(Dictation.mode.rawValue)", table: "Dictation",
                                         Dictation.keyShort), actionTitle: nil, action: nil)
        t.seconds = 5
        island.toast(t)
        emit(["event": "dictation_on"])
        prewarm("key_on")
    }

    // MARK: the key can't be heard (DictationAccess decides; these act)

    static var appVersion: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "")+\(i?["CFBundleVersion"] as? String ?? "")"
    }

    /// CGRequestListenEventAccess(): macOS's own prompt the first time, and Blurt listed under Input Monitoring. Remembers
    /// the version that asked (launch asks once per version). Test builds never call it: an event says they would have.
    @discardableResult
    static func requestListenAccess(via: String) -> Bool {
        Config.shared.set("app.dictation_asked_version", appVersion)
        emit(["event": "dictation_access_request", "via": via, "test_mode": DictationInsert.testMode])
        if DictationInsert.testMode { return false }
        return CGRequestListenEventAccess()
    }

    /// System Settings → Privacy & Security → Input Monitoring (a test build only says it would open it).
    static func openSystemPane() {
        emit(["event": "dictation_open_pane", "pane": "Privacy_ListenEvent"])
        if !DictationInsert.testMode {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        }
    }

    /// "Turn On Dictation…" (the menu row, the island's button, Settings → Dictation, the Dictation page): Settings →
    /// Dictation, then the permission guide's dictation walk — Blurt registered in each list, the exact pane, the
    /// helper panel next to System Settings, and back here with a check mark when it works.
    func openSetup(from source: String = "dictation") {
        AppEnvironment.settings?.show(pane: "dictation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            MainActor.assumeIsolated {
                PermissionGuide.shared.start(.dictation, source: PermissionGuide.Source(rawValue: source) ?? .dictation)
            }
        }
    }

    /// The island's reminder while the key can't be heard — at launch, when the voice-note key is pressed, when
    /// Settings opens — about once a day (BLURT_TEST_DICTATION_NUDGE_SECONDS in test builds).
    func nudge(_ reason: String) {
        let last = (Config.shared["app.dictation_nudged_at"] as? Double).map { Date(timeIntervalSince1970: $0) }
        let test = DictationInsert.testMode ? Double(ProcessInfo.processInfo.environment["BLURT_TEST_DICTATION_NUDGE_SECONDS"] ?? "") : nil
        guard access.nudge(lastNudge: last, now: Date(), every: test ?? DictationAccess.nudgeInterval) else { return }
        Config.shared.set("app.dictation_nudged_at", Date().timeIntervalSince1970)
        emit(["event": "dictation_nudge", "reason": reason])
        var t = Island.Toast(text: Loc.t("dictation.toast.needs_permission", table: "Dictation", Dictation.keyShort),
                             actionTitle: Loc.t("dictation.toast.set_up", table: "Dictation"), action: { Dictation.shared.openSetup(from: "island") })
        t.seconds = 8               // the island's line is quiet and brief by default; this one must be read
        t.icon = .warning           // it needs the user (system.md §Toasts): the amber ⚠, not the quiet chick
        if reason == "launch" { LaunchMessages.shared.post(.permission, t) } else { island.toast(t) }    // one message at launch
    }

    /// Typeless or Wispr Flow running while Fn is the key (DictationFnClash): both react to Fn and the text can go in
    /// twice. Said on the island when it matters — a Fn take starts (`take`), or one of them launches — once a day per
    /// app, with "Use Right Option" (the key changes now) and Settings. Never over a take that is listening: it is said
    /// once that take ends, after what the island says about it (a passive line) — a click on "Use Right Option" while
    /// the Fn take listened left it with no key to stop it.
    func fnClashNotice(via: String) {
        guard Dictation.enabled, deferredTo == nil else { return }
        let apps = DictationFnClash.toMention(key: trigger.key, running: SystemAccess.fnClashApps,
                                             saidToday: { Dictation.saidToday("fn_clash_\($0)") })
        switch DictationFnClash.moment(apps: apps, listening: listening) {
        case .none: return
        case .afterTake: fnClashPending = true; return
        case .now: break
        }
        for a in apps { _ = Dictation.onceADay("fn_clash_\(a)") }
        emit(["event": "dictation_fn_clash", "apps": apps, "via": via])
        var t = Island.Toast(text: Loc.t("dictation.toast.fn_clash", table: "Dictation", apps.joined(separator: T("settings.perm.list_sep"))),
                             actionTitle: Loc.t("dictation.toast.fn_clash.switch", table: "Dictation"), action: {
            Dictation.set("key", DictationTrigger.Key.rightOption.rawValue)
            Dictation.shared.apply()
            emit(["event": "dictation_setting", "key": "key", "value": "right_option", "via": "fn_clash"])
        })
        t.secondTitle = Loc.t("dictation.toast.fn_clash.settings", table: "Dictation")
        t.second = { AppEnvironment.settings?.show(pane: "dictation") }
        t.seconds = 8
        t.key = DictationToastKeys.fnClash
        t.passive = via == "after_take"     // behind the take's own line ("Sent", "Copied, not sent")
        island.toast(t)
    }

    /// One of the Fn apps launched while Blurt listens to Fn.
    private func watchFnApps() {
        let o = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil,
                                                                  queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let b = app.bundleIdentifier, SystemAccess.fnApps[b] != nil else { return }
            self?.fnClashNotice(via: "launch")
        }
        observers.append(o)
    }

    /// The key's name for a picker or a field ("Right Option", "Fn", "Either Option Key").
    static var keyName: String { keyName(key) }
    static func keyName(_ k: DictationTrigger.Key) -> String {
        switch k {
        case .rightOption: return Loc.t("dictation.key.right_option", table: "Dictation")
        case .fn: return Loc.t("dictation.key.fn", table: "Dictation")
        case .eitherOption: return Loc.t("dictation.key.either_option", table: "Dictation")
        case .rightCommand: return Loc.t("dictation.key.right_command", table: "Dictation")
        case .rightControl: return Loc.t("dictation.key.right_control", table: "Dictation")
        case .combo(let c): return c.label
        }
    }
    /// The key as keycaps: one, or a combination's ("⌃", "Space").
    static var keyCaps: [String] { key == .fn ? ["fn"] : key.combo.map(Keycaps.keys) ?? [keyName] }
    /// The key as one small cap (the island's ear): what is printed on it.
    static var keyCap: String {
        switch key {
        case .fn: return "fn"
        case .rightOption, .eitherOption: return "⌥"
        case .rightCommand: return "⌘"
        case .rightControl: return "⌃"
        case .combo(let c): return Keycaps.keys(c).last ?? ""
        }
    }
    /// The key's short name, for the island's one line ("tap right Option to talk", "单按右 Option 开始说话").
    static var keyShort: String { keyShort(key) }
    static func keyShort(_ k: DictationTrigger.Key) -> String {
        switch k {
        case .rightOption: return Loc.t("dictation.key.right_option.short", table: "Dictation")
        case .fn: return Loc.t("dictation.key.fn.short", table: "Dictation")
        case .eitherOption: return Loc.t("dictation.key.either_option.short", table: "Dictation")
        case .rightCommand: return Loc.t("dictation.key.right_command.short", table: "Dictation")
        case .rightControl: return Loc.t("dictation.key.right_control.short", table: "Dictation")
        case .combo(let c): return Loc.t("dictation.key.custom.short", table: "Dictation", c.label)
        }
    }
    /// The key's name inside a sentence ("Press the right Option key alone", "单独按一下右 Option 键").
    static var keyInline: String { keyInline(key) }
    static func keyInline(_ k: DictationTrigger.Key) -> String {
        switch k {
        case .rightOption: return Loc.t("dictation.key.right_option.inline", table: "Dictation")
        case .fn: return Loc.t("dictation.key.fn.inline", table: "Dictation")
        case .eitherOption: return Loc.t("dictation.key.either_option.inline", table: "Dictation")
        case .rightCommand: return Loc.t("dictation.key.right_command.inline", table: "Dictation")
        case .rightControl: return Loc.t("dictation.key.right_control.inline", table: "Dictation")
        case .combo(let c): return Loc.t("dictation.key.custom.inline", table: "Dictation", c.label)
        }
    }

    /// Which polish model would run (installed + selected) — `polish.py models`, off the main thread.
    func refreshPolishModel(then: (() -> Void)? = nil) {
        Task.detached(priority: .utility) {
            let r = try? await ScriptRunner.shared.json("polish.py", ["models"], timeout: 60)
            let m = r?["selected"] as? String
            await MainActor.run {
                self.polishModel = m
                then?()
            }
        }
    }

    // MARK: events (the tap, or the test hook)

    /// The Dictation Lab while it is in front: the key records a lab take there instead of typing into an app.
    weak var lab: DictationLabSink?

    /// The lab stopped its take itself (its Stop button): the key's next press starts again.
    func labReset() { trigger.reset(active: false) }

    /// The combination's press or release (HotkeyCenter: a Carbon hot key, so no app gets the key and no permission is
    /// needed).
    private func comboKey(down: Bool, time: Double) {
        if down, NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() { keys.heard(trigger.key.combo?.code ?? 0) }
        handle(trigger.key.event(down: down, time: DictationTrigger.eventTime(seconds: time, now: CACurrentMediaTime())))
    }

    func handle(_ event: DictationTrigger.Event) {
        // a voice note listening: a lone ⇧ is its Structured toggle (VoiceInput.keyEvent; BlurtCore LoneShift)
        if VoiceInput.shared.active { VoiceInput.shared.keyEvent(event) }
        // a recorder field listens for new keys: what is held for them is not the dictation key
        guard Dictation.enabled, listening || ShortcutField.active == nil else { return }
        keyMoved(event)
        var event = event
        if case let .keyDown(code, t) = event {
            let cancels = Dictation.cancelKey.matches(code: code, flags: NSEvent.modifierFlags)
            if code == DictationTrigger.escape, !cancels { event = .keyDown(keyCode: Dictation.plainEscape, time: t) }
            // another key chosen for it: Esc to the trigger, while there is a take to cancel
            if cancels, trigger.active || trigger.pending { event = .keyDown(keyCode: DictationTrigger.escape, time: t) }
        }
        // one Esc, one cancel: the system hotkey (escFromHotkey) may have taken this same press already
        if case let .keyDown(code, _) = event, code == DictationTrigger.escape {
            if CACurrentMediaTime() - escAt < Dictation.escTwin { return }
            escAt = CACurrentMediaTime()
        }
        if case let .keyDown(code, _) = event, code != DictationTrigger.escape {
            keyAfterCopy = true
            let mods = NSEvent.modifierFlags
            if code == kVK_ANSI_Z, mods.intersection([.command, .shift]) == .command { undoneByApp() }
            // ↩ over a rewrite's preview is Blurt's (holdPreviewKeys): nothing reached the field
            let ours = code == kVK_Return && (previewKeys != nil || CACurrentMediaTime() - previewReturnAt < 0.3)
            if !ours, DictationWatch.shared.watching {
                DictationWatch.shared.keyDown(keyCode: code, command: mods.contains(.command), shift: mods.contains(.shift),
                                              option: mods.contains(.option), control: mods.contains(.control))
            }
            if !ours, HotkeyCenter.shared.binding(.edit)?.code != code || mods.intersection([.option, .control, .command]).isEmpty { touched() }
        }
        if case .mouseDown = event, !island.frameOnScreen.contains(NSEvent.mouseLocation), !LiveTranscript.shared.overButtons { touched() }
        var e = event
        // a click on Blurt's own island while dictating is the style chip, not "a click joined in" (it never cancels
        // push-to-talk; the island itself ignores it then): its left half (Peep's ear) translates, the rest Structured
        if case let .mouseDown(t) = e, trigger.active, phase == .listening, island.frameOnScreen.contains(NSEvent.mouseLocation) {
            e = NSEvent.mouseLocation.x < island.frameOnScreen.midX ? .islandTranslateClick(time: t) : .islandClick(time: t)
        }
        // right ⌘ with a key this listener didn't get (DictationKeys.joinedUnheard): a shortcut like any other
        if trigger.undecided, keys.joinedUnheard() { _ = trigger.handle(.keyDown(keyCode: Dictation.unheardKey, time: CACurrentMediaTime())) }
        if let l = lab, phase == .idle, voice == nil, MainActor.assumeIsolated({ l.wantsKey }) {
            for out in trigger.handle(e) {
                switch out {
                case .start: MainActor.assumeIsolated { l.keyStart() }
                case .stop: MainActor.assumeIsolated { l.keyStop() }
                case .cancel: MainActor.assumeIsolated { l.keyCancel() }
                case .arm: warm()
                case .send, .style, .translate: break
                }
            }
            scheduleHoldTick()
            return
        }
        let wasIsland: Bool = { if case .islandClick = e { return true }; return false }()
        let wasIslandTranslate: Bool = { if case .islandTranslateClick = e { return true }; return false }()
        let outs = trigger.handle(e)
        if Dictation.keyTrace { trace(e, outs) }
        for out in outs {
            switch out {
            case .arm: arm()
            case .start: start()
            case .stop: stop()
            // another key joining push-to-talk right away (Fn+← is Home) is a shortcut, not a cancelled dictation:
            // no "Cancelled" for it (v0.9 dogfood: grey words flashed, then the line)
            case .cancel: cancel(quietly: outs.contains(.send) || joinedEarly(e))
            case .send: send()
            case .style: toggleStyle(via: wasIsland ? .island : .shift)
            case .translate: toggleTranslate(via: wasIslandTranslate ? "island" : "command")
            }
        }
        // the press became a shortcut (Fn-←, ⌥A), a click joined in, or it was let go too early / too late: the mic
        // opened on the key-down closes again, and nothing is kept
        if precaptured, !listening, !trigger.armedDown { dropPrecapture() }
        // a press this mode doesn't use (a tap in hold mode, a long press in tap mode): say how it starts
        if let m = trigger.takeMiss() { missedPress(m) }
        scheduleHoldTick()
    }

    /// The dictation key went down or up, whatever comes of it: the drawn key of the first run goes with it (userInfo
    /// "down"), and the Shortcuts page washes its row.
    static let keyDidMove = Notification.Name("dev.blurt.dictation-key-moved")
    private var keyIsDown = false
    private func keyMoved(_ e: DictationTrigger.Event) {
        let down: Bool
        switch e {
        case let .flags(code, raw, _):
            guard trigger.key.keyCodes.contains(code) else { return }
            down = DictationTrigger.Key.isDown(code, raw)
        case let .press(d, _): down = d
        default: return
        }
        guard down != keyIsDown else { return }
        keyIsDown = down
        if down { HotkeySettings.shared.pressed(.dictationKey) }
        NotificationCenter.default.post(name: Dictation.keyDidMove, object: nil, userInfo: ["down": down])
    }

    /// A key (not Esc) or a click ended push-to-talk within its first second, before any of it was transcribed: the
    /// press was a shortcut (DictationTrigger.joinedEarly).
    private func joinedEarly(_ e: DictationTrigger.Event) -> Bool {
        let esc: Bool = { if case let .keyDown(c, _) = e { return c == DictationTrigger.escape }; return false }()
        return DictationTrigger.joinedEarly(esc: esc, listening: listening, elapsed: elapsed, finalPieces: stream?.segments ?? 0)
    }

    private var lastTraced: Double?
    /// record.dictation.key_trace (off; a debugging switch): each event the trigger got, as the keyboard sent it, and
    /// what it said — to check a real double tap on the user's own keyboard. Only the dictation key's own changes carry
    /// their flags; any other key is "key" (no key code: this is not a key log).
    private func trace(_ e: DictationTrigger.Event, _ outs: [DictationTrigger.Output]) {
        var o: [String: Any] = ["event": "dictation_keytrace", "out": outs.map { "\($0)" }, "pending": trigger.pending,
                                "active": trigger.active, "phase": phase.rawValue]
        let t: Double
        switch e {
        case let .flags(c, f, at):
            t = at
            if trigger.key.keyCodes.contains(c) { o["type"] = "dictation_key"; o["flags"] = String(f, radix: 16) } else { o["type"] = "modifier" }
        case let .press(_, at): t = at; o["type"] = "dictation_key"
        case let .keyDown(c, at): t = at; o["type"] = c == DictationTrigger.escape ? "esc" : c == 179 ? "globe" : "key"
        case let .mouseDown(at): t = at; o["type"] = "click"
        case let .islandClick(at): t = at; o["type"] = "island"
        case let .islandTranslateClick(at): t = at; o["type"] = "island_translate"
        case let .tick(at): t = at; o["type"] = "tick"
        }
        if let l = lastTraced { o["dt_ms"] = Int((t - l) * 1000) }
        lastTraced = t
        emit(o)
    }

    private func scheduleHoldTick() {
        holdTimer?.invalidate()
        guard let d = trigger.deadline else { return }
        let wait = max(0, d - CACurrentMediaTime())
        holdTimer = Timer.scheduledTimer(withTimeInterval: wait + 0.005, repeats: false) { [weak self] _ in
            self?.handle(.tick(time: CACurrentMediaTime()))
        }
    }

    /// Key went down alone: open the mic now (what is said while the trigger waits for the key to come up is kept),
    /// and get the models loaded while the user starts talking.
    private func arm() {
        armedAt = CACurrentMediaTime()
        // the text around the cursor in an Electron app needs its Accessibility tree on (DictationField)
        if Dictation.contextOn { DictationField.wakeWebAccessibility(NSWorkspace.shared.frontmostApplication) }
        // no speech model (or no speech tools to run one): nothing to listen for (the start says so) — and nothing
        // to warm, nothing downloaded
        guard !speechModelMissing, !speechToolsMissing, !firstRunExplains else { return }
        readMachine()
        warm()
        guard Dictation.precapture, !listening, voice == nil, canListen(toast: false) else { return }
        precaptured = true
        beginCapture()
    }

    /// The Mac as this take finds it, before the warm-up starts anything (DictationMachine: the history keeps it).
    private func readMachine() {
        var m = DictationMachine.now()
        m.idle = lastTakeAt.map { Int(Date().timeIntervalSince($0)) }
        m.asrWarm = WarmServer.running("asr-serve")
        if Dictation.polishOn { m.polishWarm = WarmServer.running("polish-serve") }
        machine = m
    }

    /// The speech model dictation would use isn't on this Mac (known only once `dictation-models` has answered).
    var speechModelMissing: Bool { speechModels.map { !$0.ready } ?? false }

    /// `dictation-models` ran and couldn't answer, and never has this run: the speech tools aren't set up (an offline
    /// first run). Nothing could be recognised — the start refuses with "isn't set up yet · Set Up…" (notSetUp)
    /// instead of listening and failing without a reason.
    var speechToolsMissing: Bool {
        speechModels == nil && MainActor.assumeIsolated { DictationModels.shared.asrUnreadable }
    }

    /// Key went down alone: get the models loaded while the user starts talking. A server that isn't running is
    /// started offline first (no package index lookup: `uv run` checking PyPI after its cache expired took 13 s here,
    /// which is how a cold polish server missed a 19 s dictation); online only if that fails.
    func warm() {
        guard !speechModelMissing, !speechToolsMissing else { return }
        if speechModels?.selected != AppleSpeech.modelID { VoiceInput.warmSpeechModel(dictation: true) }
        guard Dictation.polishOn || startingEdit else { return }
        warmPolish()
    }

    /// A snap's spoken note is tidied as a dictation is: polish on, with something to do it, and a default style that isn't
    /// Verbatim (a kind of app's own style isn't a note's: it goes into none).
    var polishesNotes: Bool {
        Dictation.polishOn && (polishModel != nil || DictationCloud.ready) && (Dictation.styleConfig.fallback ?? DictationStyleConfig.smartDefault).polishes
    }

    /// The polish server up (or a stuck one replaced) with its model loaded — dictation's key-down, and a voice note
    /// switched to Structured (its words go through the same structuring pass). Nothing without a polish model.
    func warmPolish() {
        // the server runs cloud polish too: with no local model it is the cloud's alone (polish.py never downloads one)
        guard polishModel != nil || DictationCloud.ready || startingEdit else { return }     // (an edit asks its own service)
        let terminal = DictationAppCategory.isTerminal(bundle: DictationInsert.testMode ? testStyleBundle : NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        if WarmServer.running("polish-serve") {
            polishSlot.up()
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                // the polish server's run file can name a stuck process too (VoiceInput.replaceIfStuck): replaced
                let pid = WarmServer.pid("polish-serve")
                let h = WarmServer.health("polish-serve", script: "polish.py")
                switch h {
                case .answers, .working:
                    // a terminal has a prompt of its own: its fixed part is read now, not after the stop
                    _ = WarmServer.call("polish-serve", terminal ? ["cmd": "load", "variant": "terminal"] : ["cmd": "load"], timeout: 30)
                case .gone, .notAServer, .stuck:
                    self?.replacePolishServer(h, pid: pid)
                }
            }
        } else {
            switch polishSlot.missing(processRunning: polishServer?.isRunning == true) {
            case .wait: return
            case .replace: if let s = polishServer { WarmSpawn.end(s, server: "polish-serve") }
            case .start: break
            }
            polishSlot.started()
            polishServer = WarmSpawn.start("polish.py", ["serve", "--preload"], server: "polish-serve")
        }
    }

    /// A polish server that is gone or stuck (`h`, from WarmServer.health) is replaced: a stuck one ended (its `uv` too
    /// when it is ours), a stale file forgotten, and a fresh server preloaded. At key-down (warmPolish) and as soon as a
    /// take's polish finds it stuck (Dictation.polishWait). Blocking (WarmServer.end): off the main thread.
    func replacePolishServer(_ h: WarmServer.Health, pid: Int32?) {
        var result = "forgot"
        var oursStuck = false
        if case .stuck = h, let p = pid {
            // our `uv` only when the stuck process is its child (VoiceInput.replaceIfStuck); read on main
            let ours = VoiceInput.onMain { self.polishServer?.isRunning == true ? self.polishServer?.processIdentifier : nil }
            oursStuck = ours.map { VoiceInput.descends(p, from: $0) } ?? false
            if oursStuck, let u = ours { WarmSpawn.retire(u) }
            result = WarmServer.end("polish-serve", pid: p) ? "ended" : "not_ended"
        } else {
            WarmServer.forget("polish-serve", pid: pid)
        }
        emit(["event": "polish_server_replaced", "health": "\(h)", "pid": pid ?? NSNull(), "result": result, "ours": oursStuck])
        DispatchQueue.main.async {
            if oursStuck, let s = self.polishServer, s.isRunning { kill(s.processIdentifier, SIGKILL) }
            // a server of ours still starting stays (it writes the run file in a moment)
            guard oursStuck || self.polishServer?.isRunning != true else { return }
            guard self.polishModel != nil || DictationCloud.editPayload() != nil else { return }
            self.polishServer = WarmSpawn.start("polish.py", ["serve", "--preload"], server: "polish-serve")
        }
    }

    // MARK: the iPhone remote

    /// The phone's talk key: this Mac's dictation key, with the same rules (tap, hold, double tap), by the same trigger.
    /// The take listens with the phone's mic if the phone asked for that.
    func remoteKey(down: Bool) {
        if down { remotePress = true }
        handle(Dictation.key.event(down: down, time: CACurrentMediaTime()))
        if !down { remotePress = false }
    }
    /// the press in hand came from the phone: a take it starts listens through the phone
    private var remotePress = false
    /// the take in hand listens through this phone's microphone (its name; "" unknown): "nothing heard" names it, not the Mac's
    private var phoneMic: String?
    var remotePhase: RemoteDictationPhase {
        // the permissions `needsSetup` is about are for hearing the Mac's own key: a press from the phone needs none of them
        if !Dictation.enabled { return .unavailable }
        return RemoteDictationPhase(rawValue: phase.rawValue) ?? .idle
    }
    func remoteToggleStyle() { if listening { toggleStyle(via: .island) } }
    func remoteToggleTranslate() { if listening { toggleTranslate(via: "remote") } }
    func remoteSend() { if listening { cancel(quietly: true) }; send(after: "remote") }

    // MARK: start / stop / cancel

    /// Also the menu's "Start Dictation" (and the test hook): the same as a tap.
    func toggle() {
        if listening { trigger.reset(active: false); stop() } else {
            armedAt = CACurrentMediaTime()
            readMachine()
            warm(); trigger.reset(active: true); start()
        }
    }

    /// A take whose words say what to change (DictationEdit.swift). false: it couldn't start (said already).
    func startEdit(phone: Bool) -> Bool {
        dropPrecapture()
        startingEdit = true
        remotePress = phone
        armedAt = CACurrentMediaTime()
        warm(); trigger.reset(active: true); start()
        remotePress = false
        startingEdit = false
        guard listening else { return false }
        editFromPhone = phone
        LiveTranscript.shared.setFoot(editFoot(listening: true), session: liveSession)
        LiveTranscript.shared.update("", pending: Loc.t("dictation.edit.say", table: "Dictation"), session: liveSession)
        return true
    }

    /// Not while recording (it owns the mic) or while a voice note listens. (Without a speech model the key-down and the
    /// start already refused: `speechModelMissing`.)
    private var firstRunExplains: Bool { MainActor.assumeIsolated { KeyboardModel.holdsDictation } }

    private func canListen(toast: Bool) -> Bool {
        if (NSApp.delegate as? App)?.rec != nil {
            if toast { island.toast(Loc.t("dictation.toast.recording_busy", table: "Dictation"), key: Dictation.toastKey) }
            return false
        }
        if VoiceInput.shared.active || NoteBubble.shared.isListening {     // a voice note, or a snap's spoken note
            if toast { island.toast(Loc.t("dictation.toast.voice_busy", table: "Dictation"), key: Dictation.toastKey) }
            return false
        }
        return true
    }

    /// The mic (or the test wav) → the wav file and the stream. On the key-down (pre-capture) or at the start.
    private func beginCapture() {
        editTake = startingEdit
        front = DictationFrontApp.current          // never a background agent (UserNotificationCenter): DictationFrontApp
        frontKey = currentFrontKey
        runaway = DictationRunaway()
        startedAt = Date()
        entryID = DictationHistory.newID(startedAt)
        let url = DictationHistory.shared.audioDir.appendingPathComponent("\(entryID).wav")
        let v = NoteVoice(url: url)
        let env = ProcessInfo.processInfo.environment
        v.inject = testWav ?? env["BLURT_TEST_MIC_WAV"] ?? env["BLURT_NOTE_WAV"]
        if remotePress, RemoteMicFeed.shared.pressed { v.phoneFeed = RemoteMicFeed.shared }
        phoneMic = v.phoneFeed == nil ? nil : (RemoteServer.shared.phoneName ?? "")
        // tests: the wav is the world's sound since the key went down — what the "mic" missed while starting is lost
        if DictationInsert.testMode, env["BLURT_TEST_MIC_CLOCK"] == "keydown" { v.injectClock = armedAt }
        v.builtInMic = Dictation.useBuiltInMic
        v.silenceToEnd = .infinity                   // you end it, not a pause
        v.noSpeechTimeout = .infinity                // set at the start (push-to-talk has none)
        v.maxLength = DictationRunaway.limit
        v.onLevel = { [weak self] l in
            guard let self = self else { return }
            self.levels.append(l)
            if self.levels.count > 120 { self.levels.removeFirst(self.levels.count - 120) }
            RemoteServer.shared.level(l)
        }
        v.onSpeech = { [weak self] in self?.heardSpeech = true }
        v.onFirstAudio = { [weak self] in self?.micStarted(v) }
        v.onEnd = { [weak self] e in
            guard let self = self, self.voice === v else { return }
            if !self.listening { self.trigger.reset(active: false); return self.dropPrecapture() }
            if e == .maxed {
                // the limit: said, and the user's next tap (meant as the stop) doesn't start a new take
                self.trigger.endedByItself(at: CACurrentMediaTime())
                self.toast("dictation.toast.limit", key: Dictation.listeningToastKey, seconds: DictationTrigger.limitGrace, icon: .mic)      // in place of "still listening"
                emit(["event": "dictation_limit", "id": self.entryID, "seconds": DictationRunaway.limit])
            } else {
                self.trigger.reset(active: false)
            }
            if e == .noSpeech { self.discard(quietly: false) } else { self.finish(ended: true) }
        }
        // the style: the app in front decides the base now (verbatim skips polish for the whole take); ⇧ or the
        // island can still make it Structured — the structuring pass runs once at key-up, on the stitched text
        beginStyle(bundle: DictationInsert.testMode ? testStyleBundle ?? front?.bundleIdentifier : front?.bundleIdentifier)
        beginTranslate(bundle: styleBundle)
        if editTake { translating = TranslateState() }
        let base = styleDecision?.base ?? .light
        var opt = DictationStream.Options()
        opt.language = Config.shared["asr.language"] as? String ?? "auto"
        opt.streaming = Dictation.streaming
        opt.rehear = Dictation.rehear && !AppleSpeech.cloudSelected     // a cloud service bills every pass
        opt.rehearWindow = Dictation.rehearWindow
        opt.polishTimeout = Dictation.polishTimeout
        opt.structureTimeout = Dictation.structureTimeout
        opt.loadBudget = Dictation.loadBudget
        opt.vocab = DictationVocabulary.shared.payload()
        // saved info: the models are told its names (so they are heard and spelled right), never what is kept under them
        opt.vocab += DictationSavedInfoStore.shared.load().map { ["term": $0.name, "source": "saved"] }
        // the user's cloud model polishes when it is set up (the local one is its fall-back); without a local model
        // it is the only one
        opt.cloud = DictationCloud.payload()
        opt.polish = Dictation.polishOn && (polishModel != nil || opt.cloud != nil) && base.polishes && !editTake     // an instruction is taken as it was heard
        if opt.cloud != nil, Dictation.contextOn {
            opt.recent = DictationCloud.recent(bundle: DictationInsert.testMode ? testStyleBundle ?? front?.bundleIdentifier : front?.bundleIdentifier)
        }
        // macOS's recogniser beside the chosen one (docs/design/dictation.md §Second transcript, §Cloud recognition):
        // cloud polish gets its transcript of the same audio as "Also heard"; a cloud recogniser gets the whole take at
        // key-up while macOS's gives the live text — or, where macOS's can't run, the take isn't cut at all
        let appleBeside = !AppleSpeech.forDictation && AppleSpeech.ready()
        if AppleSpeech.cloudSelected {
            // a recogniser that hears the take while it is said (Volcengine): the samples stream to it from the first
            // one, with or without macOS's live text beside it (DictationStream §streamCloud)
            opt.streamCloud = speechModels?.selected == VolcengineSpeech.modelID
            opt.contextComing = Dictation.contextOn
            let live = opt.streaming && appleBeside
            opt.wholeAtKeyUp = live || opt.streamCloud
            if !live { opt.streaming = false }
        }
        let localSecond = Dictation.secondAsrModel.flatMap { mid in
            !AppleSpeech.cloudSelected && mid != speechModels?.selected ? mid : nil
        }
        let cloudThird = Dictation.thirdAsrModel.flatMap { mid in
            !AppleSpeech.cloudSelected && mid != speechModels?.selected && mid != localSecond ? mid : nil
        }
        opt.localSecond = localSecond
        opt.cloudThird = cloudThird
        opt.second = opt.polish && opt.cloud != nil && (localSecond != nil || cloudThird != nil || appleBeside)
        opt.voiceGate = Dictation.onlyMyVoice
        // (only my voice: macOS's recogniser can't leave the others out)
        opt.standby = appleBeside && !AppleSpeech.cloudSelected && !opt.voiceGate
        if localSecond == nil, cloudThird == nil, opt.polish, opt.cloud != nil, !AppleSpeech.forDictation, !appleBeside, AppleSpeech.available {
            AppleSpeech.prepare(via: "second")      // its language's files: the next take has the second transcript
        }
        opt.variant = styleDecision?.category == .chat ? "chat" : DictationAppCategory.isTerminal(bundle: styleBundle) ? "terminal" : nil
        opt.interim = Dictation.livePartial && LiveTranscript.enabled
        let s = DictationStream(id: entryID, dir: DictationHistory.shared.audioDir, wholeWav: url, options: opt)
        let stopAt = DictationInsert.testMode ? testStopAfter : nil
        testStopAfter = nil
        v.onSamples = { [weak s, weak v, weak self] x in
            s?.append(x)
            if let self = self, let v = v, self.voice === v, self.listening { self.watchRunaway(v) }
            // tests: the release at that point of the audio, after this buffer (as a key-up would)
            if let t = stopAt, let v = v, v.elapsed >= t {
                DispatchQueue.main.async {
                    guard let self = self, self.voice === v, self.listening else { return }
                    self.trigger.reset(active: false)
                    self.stop()
                }
            }
        }
        // the words while talking: the pieces' transcripts as they come in, the piece still being said after them
        let live = LiveTranscript.shared.begin(.dictation)
        liveSession = live
        heldLive = nil
        // nothing shows while the press hasn't become a dictation yet (a shortcut such as Fn+←, a hold in tap-only
        // mode): its words would flash and vanish (v0.9 dogfood); they show as soon as it starts
        s.onLive = { [weak self] committed, pending in
            guard let self = self, self.liveSession == live else { return }
            RemoteServer.shared.live(committed: committed, pending: pending)
            if !self.heardWords, !(committed + pending).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.heardWords = true
                // words on the panel: a hands-free take no longer ends as "no speech" while the endpointer hears none
                self.voice?.noSpeechTimeout = DictationHeard.noSpeechTimeout(pushToTalk: self.trigger.pushToTalk, words: true)
            }
            if self.listening { LiveTranscript.shared.update(committed, pending: pending, session: live) } else { self.heldLive = (committed, pending) }
        }
        voice = v
        stream = s
        wav = url
        levels = []
        micLive = false
        heardSpeech = false
        heardWords = false
        generation += 1
        let g = generation
        v.start { [weak self] ok in
            guard let self = self, self.voice === v, g == self.generation else { return }
            if !ok {
                self.trigger.reset(active: false, keepTap: true)     // a second tap still sends: Return needs no mic
                self.discard(quietly: true)
                NoteVoice.toastUnavailable()
            }
        }
    }

    /// The first audio arrived: the island switches to "listening" (the user can talk now), and Peep peeps.
    private func micStarted(_ v: NoteVoice) {
        guard voice === v else { return }
        micLive = true
        let ms = Int((CACurrentMediaTime() - armedAt) * 1000)
        emit(["event": "dictation_mic_live", "id": entryID, "from_key_ms": ms, "from_open_ms": Int((v.firstAudioAfter ?? 0) * 1000),
              "precaptured": precaptured, "builtin_mic": v.builtInMic, "phone_mic": v.phoneFeed != nil])
        if listening {
            island.dictationChanged()
            if DictationSound.start.play() { v.cueStarted() }
        }
    }

    /// A pre-capture the trigger didn't turn into a dictation: closed, nothing kept.
    private func dropPrecapture() {
        guard precaptured, !listening else { return }
        precaptured = false
        voice?.stop(keep: false)
        voice = nil
        stream?.cancel()
        stream = nil
        micLive = false
        LiveTranscript.shared.end(session: liveSession)
        emit(["event": "dictation_precapture_dropped"])
    }

    /// Where the text goes in, so the live transcript can stay off it (read once, off the main thread; the test pad
    /// on it).
    private func readCaret() {
        guard LiveTranscript.enabled else { return }
        let live = liveSession
        if DictationInsert.testMode { return LiveTranscript.shared.setAvoid(DictationField.focused()?.caretRect(), session: live) }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = DictationField.focused()?.caretRect()
            DispatchQueue.main.async { LiveTranscript.shared.setAvoid(r, session: live) }
        }
    }

    private func start() {
        island.foldForActivity()        // its ears (Peep talking, the clock) show, not an open island over them
        // one take listens at a time (takes still on their way don't stop the next one from starting)
        guard !listening else {
            trigger.reset(active: false, keepTap: true)
            emit(["event": "dictation_start_refused", "phase": phase.rawValue])
            return
        }
        // the first run's keyboard, before anything here can recognise speech: the key only moves
        guard !firstRunExplains else {
            trigger.reset(active: false, keepTap: true)
            dropPrecapture()
            emit(["event": "dictation_start_refused", "why": "first_run"])
            return
        }
        // no speech model: say so (with the way to get one) instead of listening to words that can't be recognised
        guard !speechModelMissing else {
            trigger.reset(active: false, keepTap: true)
            dropPrecapture()
            emit(["event": "dictation_start_refused", "why": "no_model", "model": speechModels?.selected ?? NSNull()])
            return noSpeechModel()
        }
        // the speech tools couldn't even list the models (offline first run): say so and how to set them up
        guard !speechToolsMissing else {
            trigger.reset(active: false, keepTap: true)
            dropPrecapture()
            emit(["event": "dictation_start_refused", "why": "not_set_up"])
            return notSetUp(from: "key")
        }
        guard canListen(toast: true) else {
            trigger.reset(active: false, keepTap: true)      // a second tap still sends: Return needs no mic
            dropPrecapture()
            return
        }
        let adopted = precaptured && voice != nil
        precaptured = false
        if !adopted { beginCapture() }
        // push-to-talk ends when the key comes up; a take with words already shown, when the user stops it
        voice?.noSpeechTimeout = DictationHeard.noSpeechTimeout(pushToTalk: trigger.pushToTalk, words: heardWords)
        listening = true
        if let h = heldLive { LiveTranscript.shared.update(h.committed, pending: h.pending, session: liveSession) }
        heldLive = nil
        // a tap-started take may be a double tap's first tap (a send): the listening aura waits out the window, so a
        // send never flashes it
        glowFrom = CACurrentMediaTime() + DictationGlow.delay(pushToTalk: trigger.pushToTalk,
                                                             doubleTapSend: Dictation.doubleTapSend && trigger.doubleTap,
                                                             window: trigger.doubleTapWindow)
        updatePhase()
        captureContext()
        readCaret()
        // Esc also as a system hotkey, whatever the listener (escFromHotkey) — never in a test build (a scripted take
        // would take the real user's Esc in every app; scripts reach Esc through `dictation keys`), unless
        // BLURT_TEST_REAL_HOTKEYS=1
        dropPreview(phoneKnows: false)      // it holds Esc itself
        if !escRegistered, !DictationInsert.testMode || ProcessInfo.processInfo.environment["BLURT_TEST_REAL_HOTKEYS"] == "1" {
            escRegistered = registerHotkey(.dictationEsc, key: Dictation.cancelKey.combo.code, mods: Dictation.cancelKey.combo.mods) == noErr
            if !escRegistered { emit(["event": "dictation_esc_hotkey_failed"]) }
        }
        if IsSecureEventInputEnabled() { emit(["event": "dictation_secure_input", "id": entryID, "listener": keys.installed]) }
        // what the island said about the last take (its Undo, the list chip, "nothing heard", its tip, the 30-minute
        // limit, "still recognizing") is over — not a failed take's Retry or "Cancelled · Undo" (their own keys: BlurtCore
        // IslandToasts.swift). A line left up said the opposite of the listening ears under it (v0.9 dogfood).
        DictationToastKeys.droppedAtStart.forEach { island.dropToasts(key: $0) }
        remindRemembered()          // Structured / Translate still on here from last time: said after an hour's quiet
        if trigger.key == .fn { fnClashNotice(via: "take") }
        emit(["event": "dictation_start", "id": entryID, "app": front?.localizedName ?? "", "bundle": front?.bundleIdentifier ?? "",
              "key": trigger.key.rawValue, "mode": trigger.mode.rawValue, "push_to_talk": trigger.pushToTalk,
              "precaptured": adopted, "mic_live": micLive, "pending": queue.count, "style": styleDecision?.style.rawValue ?? "light",
              "style_source": styleDecision?.source.rawValue ?? "default", "category": styleDecision?.category.rawValue ?? "other"])
        if micLive, DictationSound.start.play() { voice?.cueStarted() }
    }

    /// The text around the cursor, read while the user talks (Accessibility calls can take a moment). Test builds read
    /// the test pad on the main thread; nothing else of this app is read. With polish off too: the speech model hears
    /// the text before the cursor (§Field context).
    private func captureContext() {
        context = nil
        guard Dictation.contextOn else { return }
        let g = generation
        let done = { (c: DictationContext?) in
            guard g == self.generation else { return }
            let c = c?.masked
            self.context = c
            self.stream?.setContext(c)          // the pieces polished from now on see it
            emit(["event": "dictation_context", "id": self.entryID, "found": c != nil, "before": c?.before.count ?? 0,
                  "after": c?.after.count ?? 0, "title": !(c?.title.isEmpty ?? true)])
        }
        if DictationInsert.testMode { return done(DictationContext.capture()) }
        DispatchQueue.global(qos: .userInitiated).async {
            let c = DictationContext.capture()
            DispatchQueue.main.async { done(c) }
        }
    }

    private func stop() {
        guard listening else {
            trigger.reset(active: false, keepTap: true)     // in step with the app: nothing is listening
            return
        }
        // a double tap a little too slow for the window: the first tap started, the second stopped within 0.8 s and
        // nothing was said — the user meant Return, not "nothing heard" (timing only; no words are read)
        if trigger.quickStop, !heardSpeech, Dictation.doubleTapSend {
            emit(["event": "dictation_cancel", "id": entryID, "phase": phase.rawValue, "why": "near_miss_double_tap"])
            discard(quietly: true)
            send(after: "near_miss")
            return
        }
        finish(ended: false)
    }

    /// Esc, a double tap's second tap, the menu: ends a take that is listening — or, when none listens, throws away
    /// the takes still on their way (never pasted, a queued Return dropped). A paste already under way (the 0.6 s of
    /// ⌘V) can't be taken back. A listening take that heard speech keeps its recording in the history, with Retry,
    /// while the history keeps recordings (`DictationHistory.keepsCancelled`); otherwise nothing is kept.
    /// `quietly`: the double tap's own cancel (it sends right after); otherwise the island says "Cancelled".
    func cancel(quietly: Bool = false) {
        guard listening else {
            dropPrecapture()
            if cancelEdit() { return }
            let stopped = cancelPending()
            if !stopped.isEmpty, !quietly { toastCancelled(stopped) }
            return
        }
        trigger.reset(active: false)
        var kept = false
        // one Esc still discards what was said, but for `undoSeconds` Undo brings it back: the take as it would have
        // been, typed where the user is (the founder, 2026-11-21). Its recording waits that long — then goes, unless
        // the history keeps it (with Retry)
        var undo: DictationTake?
        if heardSpeech, !quietly, !editTake, let v = voice, let url = wav, let s = stream {
            let duration = v.elapsed
            v.stop(keep: true)
            voice = nil         // discard() below ends the rest: the live text — not this recording, nor its stream
            stream = nil
            s.cancel()
            let t = take(duration: duration, wav: url, stream: s, keyUp: CACurrentMediaTime(), switches: nil)
            t.cancelled = true
            cancelledTakes[t.id] = t
            undo = t
            if DictationHistory.keepsCancelled(heardSpeech: heardSpeech, quietly: quietly, keepAudio: Dictation.keepAudio,
                                               retentionDays: Dictation.retentionDays) {
                appendAwaitingRetry(id: entryID, started: startedAt, front: front, bundle: styleBundle, duration: duration,
                                    reason: DictationHistory.cancelledReason, wav: url)
                kept = true
            }
            let keep = kept
            DispatchQueue.main.asyncAfter(deadline: .now() + Dictation.undoSeconds + 1) { [weak self] in
                guard let self = self, self.cancelledTakes[t.id] === t else { return }
                self.cancelledTakes[t.id] = nil
                if !keep { try? FileManager.default.removeItem(at: url) }
            }
        }
        emit(["event": "dictation_cancel", "id": entryID, "phase": phase.rawValue, "kept": kept, "undo": undo != nil])
        discard(quietly: true)
        if editTake, !quietly { editEnded(.nothing, phone: editFromPhone) }
        if !quietly { DictationSound.cancel.play() }
        if let t = undo { toastCancelled([t.id]) } else if !quietly {
            toast("dictation.toast.cancelled", key: Dictation.cancelToastKey, seconds: 1.2)
        }
    }

    /// A double tap: Return in the app in front ("send"). After the takes still on their way, once the last one has
    /// been pasted (the clipboard is back by then, so the paste has landed); otherwise now. The dictation the double
    /// tap's first tap started was cancelled just before (nothing pasted, nothing in the history).
    private func send(after: String = "tap") {
        if let id = queue.last, let t = takes[id] {
            t.sendAfterPaste = true
            emit(["event": "dictation_send", "result": "queued", "phase": phase.rawValue, "id": id])
            return
        }
        // the last take is only on the clipboard (another app in front, no field …) and nothing was pressed since:
        // Return would go where nothing was pasted
        if DictationCopiedGuard.holdsReturn(copiedAt: copiedAt, keyAfter: keyAfterCopy, now: CACurrentMediaTime()) {
            sendAttempts += 1
            emit(["event": "dictation_send", "result": "skipped", "why": "copied", "after": after])
            toast("dictation.toast.copied.not_sent", key: Dictation.toastKey, seconds: 4)
            return
        }
        // Return is a dictation's send: not with nothing dictated just before, in this app (DictationSendRule)
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard DictationInsert.testMode || DictationSendRule.decide(pending: false, lastPaste: DictationInsert.lastPasted, front: front,
                                                                   now: CACurrentMediaTime()) == .send else {
            sendAttempts += 1           // the setup's Try-it step counts the gesture, Return or not
            emit(["event": "dictation_send", "result": "skipped", "why": "no_take", "after": after])
            return
        }
        pressReturn(after: after)
    }

    /// How many times a double tap asked for Return (pressed or not — Blurt's own window never gets one): the setup
    /// assistant's Try-it step watches it to see the send gesture was tried.
    private(set) var sendAttempts = 0

    func pressReturn(after: String) {
        sendAttempts += 1
        let r = DictationInsert.pressReturn()
        touched()                       // sent: what was dictated isn't at the cursor any more
        emit(["event": "dictation_send", "result": r.result, "why": r.why ?? NSNull(), "after": after])
        if r.pressed {
            noteUsed(.send)
            island.dictationSent()          // "Sent" with the ok check, in the ear (the island doesn't grow for one word)
        } else {
            sendSkipped(r.why)
        }
    }

    /// Esc as a system hotkey (Carbon), held while a dictation listens or is on its way — beside the key listener, not
    /// only without it: with secure input on somewhere (Terminal's Secure Keyboard Entry, a password manager, a password
    /// field) the listener still hears Fn (a modifier) but no other key, so Esc did nothing on some Macs (v1.0.2
    /// report) — a hotkey still fires then. The same press reaching both counts once (`escTwin`).
    static let escTwin: CFTimeInterval = 0.4
    private var escAt: CFTimeInterval = 0

    func escFromHotkey() {
        let now = CACurrentMediaTime()
        guard now - escAt >= Dictation.escTwin else { return }
        escAt = now
        emit(["event": "dictation_esc", "via": "hotkey", "listener": keys.installed, "secure_input": IsSecureEventInputEnabled()])
        cancel()
    }

    private func releaseEsc() {
        if escRegistered { unregisterHotkey(.dictationEsc); escRegistered = false }
    }

    private func discard(quietly: Bool) {
        voice?.stop(keep: false)
        voice = nil
        stream?.cancel()
        stream = nil
        micLive = false
        precaptured = false
        releaseEsc()
        listening = false
        LiveTranscript.shared.end(session: liveSession)
        updatePhase()
        if !quietly {
            toastNothing()
            if editTake { editEnded(.nothing, phone: editFromPhone) }
        }
    }

    /// The silence watch while a take listens: a reminder after 20 s without speech, the end after 3 minutes
    /// without any, the countdown in the last minute.
    private func watchRunaway(_ v: NoteVoice) {
        // talking now: the last stretch of speech is under half a second ago (`speaking` alone stays on through pauses)
        guard let n = runaway.feed(elapsed: v.elapsed, speaking: v.quietSeconds < 0.5, handsFree: !trigger.pushToTalk) else { return }
        switch n {
        case .stillListening:
            emit(["event": "dictation_runaway", "notice": "still_listening", "id": entryID, "elapsed": Int(v.elapsed)])
            // a reply to the take in progress, not a tip: shown while it listens (a passive line waits until it ends,
            // and these two only matter while it listens — dogfood 1.1.0: neither ever showed)
            toast("dictation.toast.still_listening", Dictation.keyShort, Dictation.cancelKey.label, key: Dictation.listeningToastKey,
                  seconds: 4, icon: .mic)
        case .endsSoon:
            emit(["event": "dictation_runaway", "notice": "ends_soon", "id": entryID, "elapsed": Int(v.elapsed)])
            island.dictationChanged()
            // one quiet line with the clock turning to the attention colour: the limit is coming
            toast("dictation.toast.ends_soon", key: Dictation.listeningToastKey, seconds: 3, icon: .mic)
        case .quietTooLong:
            emit(["event": "dictation_runaway", "notice": "quiet_too_long", "id": entryID, "elapsed": Int(v.elapsed)])
            trigger.endedByItself(at: CACurrentMediaTime())
            stop()
            toast("dictation.toast.quiet_end", key: Dictation.listeningToastKey, seconds: DictationTrigger.limitGrace, icon: .mic)
        }
    }

    /// One quiet line on the island from this table (`name`), about `key` (Island.toast: a newer one with the same key
    /// replaces it at once). `passive`: not a reply to what the user just did (a reminder, a tip) — it waits behind
    /// replies. Every toast stays at least ToastQueue.minSeconds, whatever `seconds` asks. `icon`: its mark — dictation's
    /// own glyph (the keyboard) unless the line is done (✓) or needs the user (⚠).
    func toast(_ name: String, _ args: CVarArg..., key: String?, seconds: Double = 2.4, icon: BlurtIcon = .keyboard,
               passive: Bool = false) {
        let fmt = Loc.string(name, table: "Dictation")
        var t = Island.Toast(text: args.isEmpty ? fmt : String(format: fmt, locale: Loc.locale, arguments: args),
                             actionTitle: nil, action: nil)
        t.seconds = seconds
        t.icon = icon
        t.key = key
        t.passive = passive
        island.toast(t)
    }

    /// "Didn't catch anything (AirPods) · Change Mic…" / "No sound from AirPods" (BlurtCore NothingHeard): the mic it
    /// listened with, and the way to another — Settings → Dictation's microphone.
    func toastNothing(levels: [Float]? = nil, mic: String?? = nil) {
        let levels = levels ?? self.levels
        let why = NothingHeard.why(levels: levels)
        let name = mic ?? micName
        emit(["event": "dictation_nothing", "why": why.rawValue, "mic": name ?? NSNull(),
              "peak": Double(levels.max() ?? 0)])
        // about the last take (Dictation.toastKey): the next take's start drops it
        island.toast(Loc.t(NothingHeard.key(why, hasName: name != nil), table: "Dictation", name ?? ""), key: Dictation.toastKey,
                     icon: .warning, actionTitle: Loc.t("dictation.toast.nothing.change", table: "Dictation")) {
            AppEnvironment.settings?.show(pane: "dictation/mic")
        }
    }

    /// The microphone dictation listens with: the phone's (the take listens through it), the Mac's own (when it uses
    /// it) or the default input; a test build's stand-in wav by its file name. nil = not known.
    var micName: String? {
        if let p = phoneMic { return p.isEmpty ? nil : p }
        if DictationInsert.testMode {
            let env = ProcessInfo.processInfo.environment
            return (testWav ?? env["BLURT_TEST_MIC_WAV"] ?? env["BLURT_NOTE_WAV"]).map { URL(fileURLWithPath: $0).lastPathComponent }
        }
        let useBuiltInMic = Dictation.useBuiltInMic
        let id = useBuiltInMic ? AudioDevices.builtInInput() : AudioDevices.defaultInput
        return id.flatMap { d in AudioDevices.inputs().first { $0.id == d }?.name }
    }

    // MARK: the words

    /// The take stops listening: it joins the takes on their way (DictationTakes.swift), and the key is free for the
    /// next one at once.
    private func finish(ended: Bool) {
        guard let v = voice, let url = wav, let s = stream else { return }
        let keyUp = CACurrentMediaTime()
        let duration = v.elapsed
        // quiet speech the endpointer missed still goes to the speech model, and always when it already wrote words
        // for it (BlurtCore DictationHeard)
        let heard = DictationHeard.worthHearing(heardSpeech: heardSpeech, words: heardWords, seconds: duration,
                                                soundSeconds: v.soundSeconds)
        if heard, !heardSpeech {
            emit(["event": "dictation_quiet_take", "id": entryID, "seconds": (duration * 100).rounded() / 100,
                  "sound": (v.soundSeconds * 100).rounded() / 100, "peak_db": Double((v.peakDB * 10).rounded() / 10),
                  "words": heardWords])
        }
        if !ended { v.stop(keep: heard) }
        DictationSound.stop.play()      // after the mic closed: the peck isn't in the take
        voice = nil
        stream = nil
        micLive = false
        listening = false
        releaseEsc()
        guard heard else {
            s.cancel()
            try? FileManager.default.removeItem(at: url)
            LiveTranscript.shared.end(session: liveSession)
            updatePhase()
            if editTake { editEnded(.nothing, phone: editFromPhone) }
            return toastNothing()
        }
        let take = self.take(duration: duration, wav: url, stream: s, keyUp: keyUp,
                             switches: switchesAtStop())    // a ⇧ / ⌘ switch stays on in this app once typed (DictationRemembering)
        emit(["event": "dictation_stop", "id": take.id, "duration": (duration * 100).rounded() / 100, "segments": s.segments,
              "pending": queue.count])
        enqueue(take)
    }

    /// The take that is listening now, as it goes on its way once stopped (or waits for Esc's Undo).
    private func take(duration: Double, wav url: URL, stream s: DictationStream, keyUp: CFTimeInterval,
                      switches: DictationSwitches?) -> DictationTake {
        let polish = Dictation.polishOn && (polishModel != nil || DictationCloud.ready)
        // Structured / Auto (the style as the take ends: ⇧ and the island may have changed it): one structuring pass
        // Auto in a chat: lines at most, never a list — the local pass only finds lists, so it has nothing to do there
        let idle = styleDecision?.style == .auto && styleDecision?.category == .chat && !DictationCloud.ready
        let structure = !editTake && (styleDecision?.style == .structured || styleDecision?.style == .auto) && polish && !idle
        let take = DictationTake(id: entryID, front: front, frontKey: frontKey, started: startedAt, duration: duration,
                                 wav: url, context: context, polishTried: polish, keyUp: keyUp,      // the speech model's too
                                 style: styleDecision, explicit: explicitStyle, toggles: styleToggles,
                                 bundle: styleBundle, liveSession: liveSession, stream: s, structure: structure)
        take.levels = levels
        take.machine = machine
        machine = nil
        lastTakeAt = Date()
        take.mic = micName
        take.switches = switches
        take.edit = editTake
        take.editFromPhone = editFromPhone
        take.translate = editTake ? nil : translateJob(style: styleDecision?.style ?? .light)
        return take
    }

    /// The warm server (no process start; waiting up to `budget` for one starting), else `transcribe.py note
    /// --no-server` (it loads the model itself). Dictation's model (record.dictation.asr_model, else the recommended
    /// one when installed), biased toward the words, with `prior` (the text so far) as context; the answer's `text` is
    /// what the model wrote (`asr_text`, when present, the same). Blocking: off the main thread.
    /// `hint`: the target window's title and the text around the cursor (DictationContext.hint) — words seen there go
    /// to the model first (docs/design/dictation.md §Code-switching). `app`: the front app's name, named to the model
    /// before the words (what two words that sound the same are likely about: 飞书 → 会话, not 绘画). `before`: the
    /// field's last 300 characters before the cursor (DictationContext.asrBefore; only with the context setting on,
    /// never from a password field) — a model whose catalogue entry has field_context_chars hears it as context
    /// (docs/design/dictation.md §Field context); the server neither logs it nor answers it back.
    /// Always an answer: `ok` true with the text, or false with `code` (model_missing, timeout, …) and `error` — a
    /// failure is never mistaken for silence. Nothing is ever downloaded for a dictation (`no_download`,
    /// `--no-download`). The server gets `DictationASRFailure.serverTimeout` for this much audio, not a flat minute;
    /// a server that doesn't answer in that time is given up on (ended when it is ours) and the CLI is used — which
    /// no longer asks that same server first (`--no-server`).
    /// `voiceprint`: false = the audio was judged already (a window of judged pieces: only my voice doesn't judge it
    /// again); nil = the setting decides.
    /// `draft`: what this audio was already heard as (a window's pieces): the decode is faster, its words the same.
    static func transcribe(_ wav: URL, vocab: [[String: Any]], language: String, prior: String, budget: Double,
                           hint: String = "", app: String = "", before: String = "", audioSeconds: Double,
                           voiceprint: Bool? = nil, draft: String = "") -> [String: Any] {
        if AppleSpeech.forDictation { return AppleSpeech.transcribe(wav, language: language, vocab: vocab, purpose: "dictation") }
        var req: [String: Any] = ["cmd": "note", "wav": wav.path, "language": language, "purpose": "dictation", "vocab": vocab,
                                  "no_download": true]
        if let v = voiceprint { req["voiceprint"] = v }
        if !prior.isEmpty { req["prior"] = prior }
        if !hint.isEmpty { req["hint"] = hint }
        if !app.isEmpty { req["app"] = app }
        if !before.isEmpty { req["before"] = before }
        if !draft.isEmpty { req["draft"] = draft }
        // tests: BLURT_TEST_ASR_DELAY=<s> makes every final recognition that slow
        if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1",
           let d = ProcessInfo.processInfo.environment["BLURT_TEST_ASR_DELAY"].flatMap(Double.init) { Thread.sleep(forTimeInterval: d) }
        let until = Date().addingTimeInterval(budget)
        while !WarmServer.running("asr-serve") && Date() < until && VoiceInput.serverStarting { usleep(50_000) }
        var restarted = false, replaced = false
        while WarmServer.running("asr-serve"), !serverGivenUp {
            let t0 = Date()
            // a model still loading (the server's run file says so) gets the time a cold load takes on top
            let limit = DictationASRFailure.serverTimeout(audioSeconds: audioSeconds,
                                                          loading: WarmServer.loading("asr-serve"))
            // a hang is told by the server's behaviour: no answer and no CPU (DictationASRFailure.hung), not the limit;
            // never while its model loads (a load waiting on the disk shows no CPU): the CPU is watched from its end
            let pid = WarmServer.pid("asr-serve")
            var watch = pid.map { CPUWatch(pid: $0) }
            let (answer, hung) = WarmServer.call("asr-serve", req, timeout: limit) { waited in
                if WarmServer.loading("asr-serve") { watch = pid.map { CPUWatch(pid: $0) }; return false }
                return watch.map { DictationASRFailure.hung(waited: waited, cpuIdle: $0.idle()) } ?? false
            }
            if let r = answer {
                if r["ok"] as? Bool == true { return r }
                // no model, a cloud key refused, local-only on: the CLI would only say the same
                if DictationASRFailure.definite(r["code"] as? String) { return r }
                // it restarts to add the package this model needs (transcribe.py NeedsRestart): the new one, not a
                // cold CLI run per piece, once
                if r["code"] as? String == "restarting", !restarted {
                    restarted = true
                    // the new server's own run file (another port), not the old one's still being taken away
                    let old = WarmServer.record("asr-serve")?.port
                    let back = Date().addingTimeInterval(limit)
                    func up() -> Bool { WarmServer.running("asr-serve") && WarmServer.record("asr-serve")?.port != old }
                    while !up() && Date() < back { usleep(100_000) }
                    emit(["event": "dictation_asr_server", "state": "restarted", "back": up()])
                    continue
                }
            } else if hung || Date().timeIntervalSince(t0) >= limit - 0.5 {
                giveUpOnServer(hung: hung, waited: Date().timeIntervalSince(t0))
                // a hung server is replaced by a fresh one that loads the model now: this request waits for it rather
                // than loading the same model in the CLI beside it (two cold loads at once), once
                if hung, !replaced {
                    replaced = true
                    let back = Date().addingTimeInterval(10)
                    func up() -> Bool { WarmServer.running("asr-serve") && WarmServer.pid("asr-serve") != pid }
                    while !up() && Date() < back && VoiceInput.serverStarting { usleep(100_000) }
                    emit(["event": "dictation_asr_server", "state": "replaced", "back": up()])
                    if up() { continue }
                }
            }
            break
        }
        let sem = DispatchSemaphore(value: 0)
        var out: [String: Any] = ["ok": false, "code": "error"]
        Task.detached {
            do {
                out = try await ScriptRunner.shared.json("transcribe.py", ["note", wav.path, "--language", language, "--dictation",
                                                                           "--vocab", "--no-server", "--no-download"], timeout: 120)
            } catch ScriptError.failed(_, let stdout, _) {
                let line = String(decoding: stdout, as: UTF8.self).split(separator: "\n").last { $0.hasPrefix("{") }
                let o = line.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                out = ["ok": false, "code": o?["code"] as? String ?? "error", "error": o?["error"] as? String ?? ""]
            } catch ScriptError.timeout {
                out = ["ok": false, "code": "timeout"]
            } catch {
                out = ["ok": false, "code": "error", "error": "\(error)"]
            }
            sem.signal()
        }
        sem.wait()
        return out
    }

    /// A speech server that stopped answering (hung, stopped): its requests go to the CLI for a minute — that server,
    /// by its pid: a fresh one (the next key-down starts it) is used as soon as it is up. The one Blurt started is
    /// ended, except while a voice note is waiting on it (it may only be busy with that note: the note's own timeout
    /// and CLI fallback cover a real hang).
    private static let serverLock = NSLock()
    private static var serverGivenUpAt: Date?
    private static var serverGivenUpPid: Int32?
    static var serverGivenUp: Bool {
        serverLock.lock(); defer { serverLock.unlock() }
        guard let at = serverGivenUpAt, Date().timeIntervalSince(at) < 60 else { return false }
        return DictationServerGiveUp.stillGivenUp(givenUp: serverGivenUpPid, now: WarmServer.pid("asr-serve"))
    }
    /// `hung`: its CPU stood still while the request waited — a stuck server, replaced whoever started it (a voice note
    /// waiting on it is stuck too). Else it was only past the time limit: ours is ended unless a voice note uses it.
    /// `ended` says whether a process really went. Blocking: off the main thread.
    private static func giveUpOnServer(hung: Bool, waited: Double) {
        serverLock.lock()
        serverGivenUpAt = Date()
        serverGivenUpPid = WarmServer.pid("asr-serve")
        serverLock.unlock()
        var ended = false
        if hung {
            ended = VoiceInput.endUnresponsiveServer(hung: true)
        } else if VoiceInput.notesWaiting == 0 {
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { ended = VoiceInput.endUnresponsiveServer(); sem.signal() }
            _ = sem.wait(timeout: .now() + 2)
        }
        emit(["event": "dictation_asr_server", "state": "given_up", "pid": serverGivenUpPid ?? NSNull(), "hung": hung,
              "waited_ms": Int(waited * 1000), "ended": ended])
    }

    /// Local secondary speech recognition (dual-ASR): asks the warm speech server's second engine without ever
    /// starting a cold CLI or downloading a model. Forwards primary's detected `language`, `hint`, `app`, and `primary`
    /// text so Whisper skips redundant language detection and biases the relevant vocabulary terms. Blocking: off main.
    static func transcribeSecond(_ wav: URL, model: String, vocab: [[String: Any]], language: String,
                                 audioSeconds: Double, hint: String = "", app: String = "",
                                 before: String = "", primary: String = "") -> [String: Any] {
        let until = Date().addingTimeInterval(2.0)
        while !WarmServer.running("asr-serve") && Date() < until && VoiceInput.serverStarting { usleep(50_000) }
        guard WarmServer.running("asr-serve"), !serverGivenUp else { return ["ok": false, "code": "no_server"] }
        var req: [String: Any] = ["cmd": "second", "wav": wav.path, "model_id": model,
                                  "language": language, "vocab": vocab, "no_download": true]
        if !hint.isEmpty { req["hint"] = hint }
        if !app.isEmpty { req["app"] = app }
        if !before.isEmpty { req["before"] = before }
        if !primary.isEmpty { req["primary"] = primary }
        let limit = max(6.0, min(20.0, audioSeconds * 0.5 + 5.0))
        return WarmServer.call("asr-serve", req, timeout: limit) ?? ["ok": false, "code": "timeout"]
    }

    /// An interim request for the live text: the warm server only (no process start, no CLI — a missing server is
    /// "no_server", tried again later), `interim` so the server stops it as soon as a final piece (or anything) waits.
    /// Blocking: off the main thread.
    static func transcribeInterim(_ wav: URL, vocab: [[String: Any]], language: String, prior: String,
                                  hint: String, app: String = "", before: String = "") -> [String: Any]? {
        if AppleSpeech.forLiveText { return AppleSpeech.transcribe(wav, language: language, vocab: vocab, purpose: "dictation_interim") }
        guard WarmServer.running("asr-serve") else { return ["ok": false, "code": "no_server"] }
        var req: [String: Any] = ["cmd": "note", "wav": wav.path, "language": language, "purpose": "dictation",
                                  "vocab": vocab, "interim": true, "no_download": true]
        if !prior.isEmpty { req["prior"] = prior }
        if !hint.isEmpty { req["hint"] = hint }
        if !app.isEmpty { req["app"] = app }
        if !before.isEmpty { req["before"] = before }
        return WarmServer.call("asr-serve", req, timeout: 15)
    }

    /// Only my voice for a piece macOS's recogniser will hear: the speech server's verdict (`speaker`: match, dropped,
    /// drop [[s, e]]), nil when it can't judge (no server, no voice enrolled, no model) — the piece is heard as it is.
    /// Blocking: off the main thread.
    static func voiceVerdict(_ wav: URL) -> [String: Any]? {
        guard WarmServer.running("asr-serve"),
              let r = WarmServer.call("asr-serve", ["cmd": "vp_gate", "wav": wav.path], timeout: 5) else { return nil }
        return r["speaker"] as? [String: Any]
    }

    /// The warm polish server. A model still coming up (the server starting, the weights loading) gets `loadBudget`
    /// — that time never counts against `timeout`, which the server applies to the generation alone once the model is
    /// loaded. nil = no polish (raw text, not a fall-back). Blocking: off the main thread.
    static func polish(_ raw: String, timeout: Double, loadBudget: Double, vocab: [[String: Any]], context: [String: Any]?,
                       variant: String? = nil, cloud: [String: Any]? = nil) -> [String: Any]? {
        // nothing to tidy: polish.py would answer "short" without its model — no wait for a server or a load
        // (a terminal's "Git status." is a command to write properly: polish.py looks at it however short)
        if variant != "terminal", DictationStitch.nothingToPolish(raw) {
            var r: [String: Any] = ["ok": true, "raw": raw, "text": raw, "fell_back": false, "reason": "short", "ms": 0, "load_ms": 0]
            // …but one that continues the field's sentence ("I think ▮" + "Fine.") asks a model already loaded whether
            // its capital is only a sentence start's (polish.py `case`: answered at once, never a load)
            let so = (context?["dictated"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? context?["before"] as? String ?? ""
            if let ctx = context, DictationStitch.midSentence(so),
               WarmServer.running("polish-serve"),
               let c = WarmServer.call("polish-serve", ["cmd": "case", "text": raw, "context": ctx, "vocab": vocab], timeout: 0.6),
               c["ok"] as? Bool == true, let t = c["text"] as? String, !t.isEmpty {
                r["text"] = t
                if let info = c["case"] { r["case"] = info }
            }
            return r
        }
        let t0 = Date()
        // tests: BLURT_TEST_POLISH_DELAY=<s> makes polish that slow (a busy GPU), to see "Still polishing… Type Now"
        if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1",
           let d = ProcessInfo.processInfo.environment["BLURT_TEST_POLISH_DELAY"].flatMap(Double.init) { Thread.sleep(forTimeInterval: d) }
        let until = t0.addingTimeInterval(loadBudget)
        while !WarmServer.running("polish-serve") && Date() < until { usleep(50_000) }
        guard WarmServer.running("polish-serve") else {
            return ["ok": true, "text": raw, "fell_back": true, "reason": "unavailable", "load_ms": Int(Date().timeIntervalSince(t0) * 1000)]
        }
        let waited = Int(Date().timeIntervalSince(t0) * 1000)
        var req: [String: Any] = ["cmd": "polish", "text": raw, "timeout": timeout, "vocab": vocab, "context": context ?? NSNull()]
        if let v = variant { req["variant"] = v }       // "chat": sentence-final particles stay (dictation-styles.md §3.1)
        // the user's cloud model (DictationCloud), the local one when it fails: its time comes on top
        if let c = cloud { req["cloud"] = c }
        let extra = cloud == nil ? 0 : DictationCloud.requestBudget(chars: raw.count)
        guard let limit = polishWait(timeout: timeout, loadBudget: loadBudget, extra: extra, cmd: "polish"),
              var r = polishCall(req, limit: limit, cmd: "polish") else {
            return ["ok": true, "text": raw, "fell_back": true, "reason": "timeout", "load_ms": waited]
        }
        guard r["ok"] as? Bool == true else { return nil }
        r["load_ms"] = (r["load_ms"] as? Int ?? 0) + waited
        return r
    }

    /// The warm polish server's structuring pass (Structured): the whole take, its self-corrections resolved and what
    /// was enumerated laid out — or nil (no server: Light's text is typed). Blocking: off the main thread.
    static func structure(_ text: String, timeout: Double, loadBudget: Double, vocab: [[String: Any]],
                          cloud: [String: Any]? = nil, localFallback: Bool = true, light: Bool = false,
                          context: [String: Any]? = nil, variant: String? = nil, layout: String? = nil) -> [String: Any]? {
        if DictationStitch.nothingToPolish(text) {
            return ["ok": true, "raw": text, "text": text, "fell_back": false, "reason": "short", "list": false, "ms": 0]
        }
        let until = Date().addingTimeInterval(loadBudget)
        while !WarmServer.running("polish-serve") && Date() < until { usleep(50_000) }
        guard WarmServer.running("polish-serve") else { return nil }
        var req: [String: Any] = ["cmd": "structure", "text": text, "timeout": timeout, "vocab": vocab]
        if let c = cloud { req["cloud"] = c }
        if !localFallback { req["local_fallback"] = false }
        if light { req["light"] = true }      // the take's end skipped Light: this call does its job too
        if let c = context { req["context"] = c }
        if let v = variant { req["variant"] = v }
        if let l = layout { req["layout"] = l }       // "auto": the cloud model decides the layout
        let extra = cloud == nil ? 0 : timeout + DictationCloud.requestBudget(chars: text.count)
        guard let limit = polishWait(timeout: timeout, loadBudget: loadBudget, extra: extra, cmd: "structure"),
              let r = polishCall(req, limit: limit, cmd: "structure"), r["ok"] as? Bool == true else { return nil }
        return r
    }

    /// For each saved name in a finished text: does the sentence want what is kept under it there? (polish.py `saved`: the
    /// model on this Mac, else the cloud's; it gets the sentence and the name.) false without an answer in time.
    /// Blocking: off the main thread.
    static func wantsSaved(_ hits: [DictationSavedInfo.Hit], cloud: [String: Any]?) -> [Bool] {
        let no = hits.map { _ in false }
        guard WarmServer.running("polish-serve") else { return no }
        var req: [String: Any] = ["cmd": "saved", "items": hits.map { ["before": $0.before, "name": $0.said, "after": $0.after] }]
        if let c = cloud { req["cloud"] = c }
        guard let r = WarmServer.call("polish-serve", req, timeout: 2), r["ok"] as? Bool == true,
              let a = r["insert"] as? [Bool], a.count == hits.count else { return no }
        return a
    }

    /// Which of the user's fixes put a name right, and the whole name (DictationVocabulary.learn(_:names:) keeps only those):
    /// the cloud model polish uses reads each in its sentence (polish.py `names`). The fixes are cut out by character, so
    /// most are pieces of ordinary text (派几 → 派子), and the 2B model on this Mac can't tell (dictation.md §Auto-learn).
    /// Asked only for a word that isn't in use yet; with polish on this Mac, or no answer, there are none. `then`: main thread.
    static func confirmNames(_ fixes: [DictationLearn.Fix], in edited: String, then: @escaping ([Int: DictationLearn.Fix]) -> Void) {
        let asked = fixes.indices.filter { !DictationVocabulary.shared.isActive(fixes[$0].fixed) }
        guard !asked.isEmpty, let cloud = DictationCloud.payload() else { return then([:]) }
        let ns = edited as NSString
        let items: [[String: String]] = asked.map { i in
            let r = ns.range(of: fixes[i].fixed)
            guard r.location != NSNotFound else { return ["heard": fixes[i].heard, "fixed": fixes[i].fixed] }
            let from = max(0, r.location - 50), end = NSMaxRange(r)
            return ["heard": fixes[i].heard, "fixed": fixes[i].fixed,
                    "before": ns.substring(with: NSRange(location: from, length: r.location - from)),
                    "after": ns.substring(with: NSRange(location: end, length: min(50, ns.length - end)))]
        }
        DispatchQueue.global(qos: .utility).async {
            let t0 = CACurrentMediaTime()
            let r = WarmServer.call("polish-serve", ["cmd": "names", "items": items, "cloud": cloud], timeout: 8)
            let answer = r?["ok"] as? Bool == true ? r?["names"] as? [Any] : nil
            var names: [Int: DictationLearn.Fix] = [:]
            for (i, a) in zip(asked, answer ?? []) {
                guard let o = a as? [String: String], let h = o["heard"], let f = o["fixed"] else { continue }
                names[i] = DictationLearn.Fix(heard: h, fixed: f, kind: fixes[i].kind)
            }
            let ms = Int((CACurrentMediaTime() - t0) * 1000)
            DispatchQueue.main.async {
                emit(["event": "dictation_names", "asked": asked.count, "names": names.count, "answered": answer != nil, "ms": ms])
                then(names)
            }
        }
    }

    /// How long a request to the polish server may wait (PolishWait): a ping — answered at once, also while the model
    /// preloads — says whether its model is loaded; with no answer its health decides. The Polish time limit holds once
    /// the model is loaded; a stuck server is not asked and is replaced now, not at the next key-down. nil: don't ask.
    /// Blocking: off the main thread.
    private static func polishWait(timeout: Double, loadBudget: Double, extra: Double, cmd: String) -> Double? {
        let pid = WarmServer.pid("polish-serve")
        let ping = WarmServer.call("polish-serve", ["cmd": "ping"], timeout: 0.3)
        let loaded = ping?["ok"] as? Bool == true ? ping?["loaded"] as? Bool ?? false : nil
        let h = loaded == nil ? WarmServer.health("polish-serve", script: "polish.py") : nil
        switch PolishWait.decide(loaded: loaded, health: h, timeout: timeout, loadBudget: loadBudget, extra: extra) {
        case .wait(let s):
            return s
        case .giveUp:
            emit(["event": "polish_wait", "cmd": cmd, "state": "given_up", "health": h.map { "\($0)" } ?? NSNull(), "pid": pid ?? NSNull()])
            DispatchQueue.global(qos: .utility).async { shared.replacePolishServer(h ?? .gone, pid: pid) }
            return nil
        }
    }

    /// The request, waiting `limit` s at most. No answer: a server stuck since the ping is replaced (looked at off this
    /// thread, so the text goes in now).
    private static func polishCall(_ req: [String: Any], limit: Double, cmd: String) -> [String: Any]? {
        let pid = WarmServer.pid("polish-serve")
        let t0 = Date()
        if let r = WarmServer.call("polish-serve", req, timeout: limit) { return r }
        let waited = Int(Date().timeIntervalSince(t0) * 1000)
        DispatchQueue.global(qos: .utility).async {
            let h = WarmServer.health("polish-serve", script: "polish.py")
            emit(["event": "polish_wait", "cmd": cmd, "state": "no_answer", "limit_ms": Int(limit * 1000), "waited_ms": waited,
                  "health": "\(h)", "pid": pid ?? NSNull()])
            if case .stuck = h, WarmServer.pid("polish-serve") == pid { shared.replacePolishServer(h, pid: pid) }
        }
        return nil
    }
}

/// Starting a warm model server (transcribe.py / polish.py serve): offline first — `uv run` resolves the script's
/// packages, and once its index cache has expired it asks PyPI again (13 s here on the first try, 2.5 s cached), which
/// made a cold server miss a whole dictation. With UV_OFFLINE=1 the cached packages are used as they are; only when
/// that fails (nothing cached yet: the first use ever) does it start again online.
/// Every server started here gets `--parent <this app>`: it ends when Blurt quits (or crashes), after answering a
/// request in flight, and it ends by itself after 10 idle minutes — so the models' memory (~5 GB for both) goes back.
enum WarmSpawn {
    /// Tests (test commands only): BLURT_TEST_NO_SERVERS=1 starts no warm server — nothing listens on a local port;
    /// the requests go through the CLI (which loads its model itself).
    static let testNoServers: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["BLURT_TEST_COMMANDS"] == "1" && env["BLURT_TEST_NO_SERVERS"] == "1"
    }()

    /// `uv` processes of servers ended on purpose (WarmServer.end, endUnresponsiveServer): their exit is no failure.
    private static let retiredLock = NSLock()
    private static var retiredPids = Set<Int32>()
    static func retire(_ pid: Int32) { retiredLock.lock(); retiredPids.insert(pid); retiredLock.unlock() }
    static func retired(_ pid: Int32) -> Bool { retiredLock.lock(); defer { retiredLock.unlock() }; return retiredPids.contains(pid) }

    /// Ends a process of ours that is no server any more (WarmServerSlot: told to exit, or no run file for too long): `uv`
    /// and the Python under it, which a kill of `uv` alone would leave behind. SIGKILL: a stuck teardown takes no SIGTERM.
    static func end(_ p: Process, server: String) {
        guard p.isRunning else { return }
        let top = p.processIdentifier
        retire(top)
        var all = [top], i = 0
        while i < all.count, all.count < 16 {
            var kids = [pid_t](repeating: 0, count: 16)
            let n = proc_listchildpids(all[i], &kids, Int32(kids.count * MemoryLayout<pid_t>.size))
            if n > 0 { all += kids.prefix(min(Int(n), kids.count)).filter { $0 > 1 && !all.contains($0) } }
            i += 1
        }
        for pid in all.reversed() { kill(pid, SIGKILL) }
        emit(["event": "warm_server_replaced", "server": server, "pids": all.map(Int.init)])
    }

    static func start(_ script: String, _ args: [String], server: String) -> Process? {
        if testNoServers {
            emit(["event": "warm_spawn_skipped", "script": script, "server": server])
            return nil
        }
        let args = args.first == "serve" && !args.contains("--parent") ? args + ["--parent", "\(getpid())"] : args
        // BLURT_NO_DOWNLOAD: a server started by a key press never downloads a model (the download manager does that,
        // when the user asks); a request for a missing model is answered "model_missing"
        let p = try? ScriptRunner.shared.spawn(script, args, env: ["UV_OFFLINE": "1", "BLURT_NO_DOWNLOAD": "1"]) { _ in }
        p?.terminationHandler = { proc in
            // an offline start that failed (nothing cached yet) goes online once; a server ended on purpose (a stuck
            // one replaced) is not started again here — the replacement is
            guard !retired(proc.processIdentifier), proc.terminationReason == .exit, proc.terminationStatus != 0,
                  !WarmServer.running(server) else { return }
            emit(["event": "warm_spawn_online", "script": script, "status": Int(proc.terminationStatus)])
            DispatchQueue.main.async { _ = try? ScriptRunner.shared.spawn(script, args, env: ["BLURT_NO_DOWNLOAD": "1"]) { _ in } }
        }
        return p
    }
}
