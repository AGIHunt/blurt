// The note bubble under a fresh shot: "Say it or type…", the words as they are heard, and where it will go.
//
//  • listens right away (the user usually starts talking as they let go of the mouse) and never ends the note by
//    itself (the founder, 2026-10-31 — it replaces BA-53's 3 s / 5 s pause end and its countdown ring on Done): the
//    user commits it. The mic stops after 20 s with nothing said (the bubble stays, typed only) and at 120 s. Audio →
//    shots/NNN.wav (16 kHz mono). The keys are BlurtCore NoteKeys (state × key → action):
//      ↩ / Done — commit: typed text, or the grey words as they are (their recording kept, the card gets its words from
//        the stream), or nothing — with a project it is filed all the same ("Goes to …"); in Auto it hangs as a card.
//      ⇧↩ — a new line (⌃↩ / ⌥↩ too); over the grey words it takes them first.
//      Tab — takes the grey words: they go into the field in label colour, listening stops, the caret at their end,
//        the keyboard has the note. Voice does not go on after Tab (Tab → keyboard mode): the live text is one
//        revised string (VoiceNoteStream's committed + pending pieces, re-heard in windows), not pieces that could be
//        appended after typed text cleanly. The stream's final words replace the taken ones while they are untouched,
//        so the card says what the bubble shows; committed before they land, or after an edit, the field is the note.
//        With no words to take, Tab opens the place list (the chip) as before.
//      typing — goes on from the words heard: the first key takes them into the field and lands after them, the mic
//        stops (NoteKeys goesOnFromWords) — so does whatever else puts text in or works on it: ⌘V, the Edit menu, the
//        emoji panel, a service (NoteFieldEditor); ⌘Z doesn't. All of them deleted: they are not wanted (`erased`), the
//        note is empty and their recording goes. Said but not on the screen yet: they go in before what is typed when
//        they come. Before anything was said it makes a typed note. Only committed text counts as typing (NoteTyping:
//        not an IME composition).
//      Esc (NoteEsc) — typed text first; then the shot is discarded: Trash, "Discarded · Undo" for 5 s.
//    "Silence" is relative to the room (BlurtCore NoteEndpointer: an adaptive noise floor); drawing on the picture
//    pushes the no-speech stop out (NoteEndpointer.activity).
//  • the words while they are said (v0.9): the voice note's live text (VoiceNoteStream, interim decodes about once a
//    second) in the field's place, secondary, the part still being said quieter. The footer's status slot says the
//    keys for them ("Tab accept · type to replace"); before anything is said it shows the running time. The stream
//    goes to Snapper, so the card has its words as it lands, not "Transcribing…". ↩ shows "Saved" for a moment (the
//    check in BrandColor.ok, the line secondary).
//  • it closes only on ↩, Done, Esc, ⌥A (the next snap), a click outside the frozen picture, or `resignSeconds` after
//    the user went to another app (the mic stops and what was said is kept: it never floats, or listens, over every
//    app). A stroke still being drawn when it closes is kept.
//  • a ⌥V voice note listening already: this bubble is typed only (no second listener), and the voice note's Esc
//    hotkey is the bubble's while it is open (VoiceInput.yieldEsc).
//  • the microphone gone mid-note (NoteVoice's watchdog, the engine's configuration change): it ends with what it has;
//    gone before anything was said, the bubble stays, typed only: "Mic disconnected · type a note". A mic that
//    doesn't start logs note_voice_start_failed with the reason (NoteVoice.failReason).
//  • in place (v0.9-next): a fresh snap's picture stays frozen where it was taken and the pen is on it (InkStage); the
//    bubble docks beside it (BlurtCore BubbleDock: never over it, flipped near the screen's edges, the selection's
//    display), its caret pointing at it. A plain drag draws, ⇧ a box, ⌥ an ellipse, holding still snaps a rough shape
//    clean, ⌘Z (or the undo arrow by the chip, shown while the pointer is over the bubble) takes the last stroke
//    back (InkView.swift). v1.0.23: the tool strip under the picture (InkStage / InkTools.swift) — arrow, text, mosaic,
//    colours; ⌘P ⌘R ⌘O ⌘L ⌘T ⌘M choose a tool from here (bare letters type the note), ⇧⌘Z redoes a mark; a text box
//    being typed has the keys. ⌘↩ (NoteKeys): saved, copied, done — no card (Snapper.copyAndDone; the footer and
//    the strip's copy button say it). Done (⏎, the "Done ↩" button, a click outside): the
//    marked picture flies from the selection to the notch and becomes the card. The ink is burnt into
//    shots/NNN.marked.png (what a copy or a drag hands out); shots/NNN.png stays unmarked, the strokes stay editable.
//  • r2 of the overlays redesign: one composer for a fresh snap and Edit Note (`layout`): the words on top (15 pt), the
//    glyph column before them (the live level, the check, the keyboard, mic.slash; Edit Note's play / mic button); one
//    footer in fixed slots — the place chip, the hover tools (stroke undo, the bin / Record Again), the status slot
//    pinned against the primary (state: the running time, "Saved"; the keys only for the grey words: "Tab accept ·
//    type to replace"), "Done ↩" / "Save ↩". Other keys are on buttons and in tooltips; the first snaps learn Esc
//    from the stage's pill (InkStage).
//  • the place chip (ProjectChip.swift): a click, or Tab from the field (when there are no grey words to take), lists
//    the recent projects in the bubble; typing filters, ↩ picks — this capture goes there instead (Snapper.retarget),
//    the island's project stays.
//  • the type chip (KindChip.swift, the founder 2026-10-31), next to the place chip — in a recording's note too: what
//    this snap is, optional (unset: "Type", undecided — the organizing run decides). A click opens its list in the
//    bubble; ⌘1–⌘4 set 问题 / 想法 / 笔记 / 待办 and ⌘0 clears it, from anywhere in the bubble (NoteKeys; the panel takes
//    those keys before the main menu's ⌘1–⌘4). The keys are shown once, in the list. Saved with the note (shots.jsonl
//    "kind"): Esc on an edit or a recording's note leaves the type as it was.
//  • Recording & Items off (BlurtCore Capabilities: `filing` false): neither chip. A project and a type are an item's;
//    without items a snap is a card with a note — the footer is the hover tools, the status and Done ↩, Tab only takes
//    the grey words and ⌘0–⌘4 do nothing (NoteKeys.State.filing). A type a card already had is kept as it was.
//  • ⌥A while it is open saves the note and takes the next shot. Listening starts the warm speech server
//    (VoiceInput.warmSpeechModel), so the note's words come back in well under a second, not a cold model load.
//  • every open has a generation: a close still fading out never orders out (or takes the focus from) a bubble opened
//    after it — Edit Note on another card, a snap right after a saved note (v0.9: it vanished while still open).
// "Edit Note…" on a card (mode .edit) opens the same panel with the whole note as editable text — typed, then said —
// and the unmarked picture enlarged with its strokes, editable with the same pen (and ⌘Z) —
// so words heard wrong can be fixed (BlurtCore NoteEdit: an edited spoken note replaces its words). A voice card
// has no picture: the bubble is text only. The mic re-records: the new take goes to shots/NNN.retake.wav
// (VoiceRetake) and replaces the original only when it is kept (Save ↩, or Tab, which ends the re-record); Esc, or no
// speech, leaves the original untouched. It records until then: no pause ends it either.
// While it records, the field holds only what was typed (the take brings new words); a take not kept puts the words
// said back, and they stay. A kept take's words are fresh: words still coming for the old take are dropped
// (Snapper.voiceReplaced). Retakes left behind by a quit are swept when the cards come back (Snapper.restore).
// The same panel, text-only, is the note popover for snaps taken while recording (the island's snap button,
// the recording pauses while it is open).
//
// Tests: BLURT_NOTE_WAV=<file.wav> feeds that file through the same path instead of the microphone; test commands
// notetype / noteclear / notekey / noteheard / notewords / noteink / notestall / notestate drive and read it (SnapApp).

import AppKit
import BlurtCore
import BlurtObjC
import AudioToolbox
import AVFoundation
import Carbon.HIToolbox
import CoreAudio

// MARK: - Voice note: microphone (or an injected wav) → VAD → wav file

final class NoteVoice {
    /// micLost: the microphone stopped delivering mid-note (a headset gone, the input switched: macOS stops the engine)
    enum End { case silence, noSpeech, maxed, micLost }
    static let rate: Double = 16000
    let url: URL
    var onLevel: ((Float) -> Void)?
    var onSpeech: (() -> Void)?
    var onEnd: ((End) -> Void)?
    /// every buffer of 16 kHz mono samples, as it is written (dictation streams them to the speech model)
    var onSamples: (([Float]) -> Void)?
    /// the first audio arrived: the microphone really listens now (dictation shows "listening" only from here)
    var onFirstAudio: (() -> Void)?
    var speaking: Bool { vad.speaking }
    /// how long nobody has talked (dictation's "still listening" reminder)
    var quietSeconds: Double { vad.quietSeconds }
    private(set) var running = false { didSet { if running != oldValue { MicUse.voiceChanged(self) } } }
    /// seconds from start() to the first buffer (nil until then)
    private(set) var firstAudioAfter: Double?
    private var engine: AVAudioEngine?
    private var file: AVAudioFile?
    private var injectTimer: Timer?
    private var started = Date()
    private var startedAt: CFTimeInterval = 0
    /// speech start / the pause that ends it (BlurtCore: an adaptive noise floor, so a room louder than the mic's
    /// first moments still counts as quiet)
    private var vad = NoteEndpointer(sampleRate: NoteVoice.rate)
    /// takes the start cue back out of what is recorded (BlurtCore CueEraser): armed by `cueStarted()`
    private var cueEraser = DictationSound.startClip.map { CueEraser(cue: $0, sampleRate: NoteVoice.rate) }
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: NoteVoice.rate, channels: 1, interleaved: false)!
    var noSpeechTimeout: Double {
        get { vad.noSpeechTimeout }
        set { vad.noSpeechTimeout = newValue }
    }
    var silenceToEnd: Double {
        get { vad.silenceToEnd }
        set { vad.silenceToEnd = newValue }
    }
    var maxLength: Double {
        get { vad.maxLength }
        set { vad.maxLength = newValue }
    }
    /// how much of it was talking (seconds)
    var speechSeconds: Double { vad.speechSeconds }
    /// the loudest frame so far (dBFS): a take that is digital silence stays near −120 (BlurtCore VoiceKeep)
    var peakDB: Float { vad.peakDB }
    /// how long a sound was held above the room: a fan or a hum alone holds none (BlurtCore VoiceKeep)
    var soundSeconds: Double { vad.soundSeconds }
    /// the user is still at it without talking (drawing on the picture): the pause / no-speech end waits `grace` more
    func activity(grace: Double) { vad.activity(grace: grace) }
    /// when the last buffer arrived (CACurrentMediaTime), for the watchdog
    private var lastBufferAt: CFTimeInterval?
    private var firstAudioAt: CFTimeInterval?
    private var watchdog: Timer?
    private var configObserver: NSObjectProtocol?
    /// the engine stopped under us (config change): it is never given back as the spare
    private var engineLost = false
    /// The iPhone remote's microphone instead of this Mac's (Remote/RemoteServer.swift): samples are pushed in.
    var phoneFeed: RemoteMicFeed?
    /// A wav to play through instead of the microphone (tests); nil = $BLURT_NOTE_WAV, else the mic.
    var inject: String?
    /// Tests: the injected wav stands for the world's sound since this moment (the key-down): audio that played
    /// before the feed started is skipped, as a real mic would have missed it. nil = the wav from its start.
    var injectClock: CFTimeInterval?
    /// Tests: how long the simulated microphone takes to deliver its first buffer (BLURT_TEST_MIC_START_MS; a
    /// Bluetooth headset switching to its call profile takes ~1 s).
    static var testStartDelay: Double { Double(ProcessInfo.processInfo.environment["BLURT_TEST_MIC_START_MS"] ?? "").map { $0 / 1000 } ?? 0 }
    /// dictation: prefer the Mac's own microphone (DictationMicChoice decides; MicEngine sets the device)
    var builtInMic = false
    /// a specific input device (the Dictation Lab's microphone picker); nil = the default (or the built-in one)
    var device: AudioDeviceID?

    init(url: URL) { self.url = url }

    /// Tests (test commands only): BLURT_TEST_MIC_DENIED=1 — or BLURT_TEST_MICROPHONE=denied, the variable onboarding's
    /// permission rows read (SystemAccess.testMic) — acts as if microphone access had been turned off: one variable
    /// simulates the denial everywhere (dogfood 1.1.0: with only the second set, dictation listened anyway).
    static let testDenied: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["BLURT_TEST_COMMANDS"] == "1" && (env["BLURT_TEST_MIC_DENIED"] == "1" || env["BLURT_TEST_MICROPHONE"] == "denied")
    }()

    /// Microphone access was turned off for Blurt (System Settings → Privacy & Security → Microphone).
    static var denied: Bool {
        testDenied || [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    /// "The microphone isn't available" in the island — with a way to System Settings when access was turned off.
    static func toastUnavailable() {
        guard denied else {
            return island.toast(Loc.t("capture.voice.no_mic", table: "Capture"), actionTitle: nil, action: nil)
        }
        island.toast(Loc.t("capture.voice.mic_denied", table: "Capture"), key: nil, icon: .warning,
                     actionTitle: Loc.t("capture.voice.mic_settings", table: "Capture")) {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(u) }
        }
    }

    var elapsed: Double { vad.heard }
    /// why `start` answered false (logged as note_voice_start_failed / voice_start_failed)
    private(set) var failReason: String?

    func start(_ ready: @escaping (Bool) -> Void) {
        StoreFolders.make(url.deletingLastPathComponent())       // never below a project folder that is gone
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: NoteVoice.rate, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        file = try? AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        started = Date()
        startedAt = CACurrentMediaTime()
        if NoteVoice.testDenied { failReason = "test_denied"; ready(false); return }
        if let feed = phoneFeed {
            running = true
            feed.onGone = { [weak self] in self?.finish(.micLost) }
            feed.attach { [weak self] x in self?.feedSamples(x) }
            ready(true)
            // a phone that never sends anything: nothing else would end this take
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                if let self, self.running, self.firstAudioAfter == nil { self.finish(.micLost) }
            }
            return
        }
        // tests: BLURT_TEST_MIC_WAV (the documented hook, as voice notes and dictation read it) or BLURT_NOTE_WAV; a test
        // run with neither never opens the real microphone (a dogfood run recorded the room into a card) — it says the
        // no-mic state instead
        let env = ProcessInfo.processInfo.environment
        if let wav = inject ?? env["BLURT_TEST_MIC_WAV"] ?? env["BLURT_NOTE_WAV"] {
            running = true                  // the feed checks it as it begins
            running = startInjected(URL(fileURLWithPath: wav))
            if !running { failReason = "inject_unreadable" }
            ready(running)
            return
        }
        if env["BLURT_TEST_COMMANDS"] == "1" {
            emit(["event": "note_mic_blocked_in_test"])
            failReason = "test_no_wav"
            ready(false)
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: startMic(ready)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { ok in
                DispatchQueue.main.async { if ok { self.startMic(ready) } else { self.failReason = "denied"; ready(false) } }
            }
        default: failReason = "not_allowed"; ready(false)
        }
    }

    /// The prepared engine (MicEngine: made at launch, input node ready, not started — no mic in use until here),
    /// started off the main thread: a Bluetooth headset can take a second to switch profiles, and the key presses
    /// and the island must not wait for it.
    private func startMic(_ ready: @escaping (Bool) -> Void) {
        running = true          // buffers may arrive before ready() runs
        let builtIn = builtInMic
        let device = self.device
        MicEngine.shared.queue.async { [weak self] in
            guard let self = self else { return }
            var e = device.map { MicEngine.shared.make(device: $0) } ?? MicEngine.shared.take(builtIn: builtIn)
            var why = self.tap(e)
            if why != nil {
                // a stale engine (the input changed since it was prepared): once more with a new one
                MicEngine.shared.discard(e)
                e = device.map { MicEngine.shared.make(device: $0) } ?? MicEngine.shared.fresh(builtIn: builtIn)
                why = self.tap(e)
            }
            if let why = why {
                MicEngine.shared.discard(e)
                return DispatchQueue.main.async { self.running = false; self.failReason = why; ready(false) }
            }
            let input = e.inputNode
            do { try e.start() } catch {
                input.removeTap(onBus: 0)
                MicEngine.shared.giveBack(e, builtIn: builtIn)
                let why = "engine_start: \((error as NSError).domain) \((error as NSError).code)"
                return DispatchQueue.main.async { self.running = false; self.failReason = why; ready(false) }
            }
            DispatchQueue.main.async {
                guard self.running else {          // stopped while it was starting
                    MicEngine.shared.queue.async { input.removeTap(onBus: 0); e.stop(); MicEngine.shared.giveBack(e, builtIn: builtIn) }
                    return
                }
                self.engine = e
                self.observeConfig(e)
                ready(true)
            }
        }
    }

    /// How many times this take restarted its engine after a configuration change.
    private var restarts = 0

    /// The engine's configuration changed under a running take, and macOS stopped it. Most often this is the engine
    /// settling on the device it was switched to (the built-in mic picked while AirPods are the default: the node
    /// cached the old device's rate, and the first start reconciles it). In that case the same engine is tapped again
    /// in the format it reports now and restarted, and the take goes on. After two restarts, or when the tap or the
    /// start fails (the device really went away: AirPods out of the ear, a headset unplugged), the take ends with
    /// what it has rather than listening to nothing.
    private func observeConfig(_ e: AVAudioEngine) {
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e,
                                                                queue: .main) { [weak self] _ in
            guard let self = self, self.running, self.engine === e else { return }
            guard self.restarts < 2 else { self.engineLost = true; return self.lost("config_change") }
            self.restarts += 1
            let n = self.restarts
            MicEngine.shared.queue.async { [weak self] in
                guard let self = self else { return }
                e.inputNode.removeTap(onBus: 0)
                e.stop()
                var why = self.tap(e)
                if why == nil {
                    do { try e.start() } catch { e.inputNode.removeTap(onBus: 0); why = "engine_start: \((error as NSError).code)" }
                }
                let hw = e.inputNode.inputFormat(forBus: 0).sampleRate
                DispatchQueue.main.async {
                    emit(["event": "mic_restart", "n": n, "ok": why == nil, "why": why ?? NSNull(), "hw_rate": hw])
                    guard self.running, self.engine === e else { return }
                    if why != nil { self.engineLost = true; self.lost("config_change") }
                }
            }
        }
    }

    /// On MicEngine's queue: the tap on the engine's input, converting to `fmt`. nil when it is in; otherwise why not.
    /// The tap takes the input hardware's own rate: after the device under a prepared engine changed (the built-in
    /// mic picked while AirPods are the default, a headset switching profiles) the node can still report the old
    /// device's rate, and a tap in that rate makes AVFoundation raise — caught here (BlurtTry), never a crash.
    private func tap(_ e: AVAudioEngine) -> String? {
        let input = e.inputNode
        let out = input.outputFormat(forBus: 0)
        let hw = input.inputFormat(forBus: 0)
        var inFmt = out
        if hw.sampleRate > 0, hw.sampleRate != out.sampleRate {
            emit(["event": "mic_format_mismatch", "node_rate": out.sampleRate, "hw_rate": hw.sampleRate,
                  "channels": Int(out.channelCount)])
            guard let f = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hw.sampleRate,
                                        channels: max(1, out.channelCount), interleaved: false) else { return "no_input_format" }
            inFmt = f
        }
        guard inFmt.sampleRate > 0, inFmt.channelCount > 0, let conv = AVAudioConverter(from: inFmt, to: fmt) else {
            return "no_input_format"
        }
        // A converter that keeps fewer channels than the device has (MiniFuse: two ins and its loopback pair) maps
        // them all to -1 — the take hears silence and no error says so. Take the first channels instead.
        if let fix = MicChannelMap.silenceFix(device: Int(inFmt.channelCount), kept: Int(fmt.channelCount),
                                              map: conv.channelMap.map({ $0.intValue })) {
            conv.channelMap = fix.map { NSNumber(value: $0) }
        }
        let rate = inFmt.sampleRate
        var err: NSError?
        let ok = BlurtTry({
            input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(rate / 20), format: inFmt) { [weak self] buf, _ in
                guard let self = self else { return }
                let cap = AVAudioFrameCount(Double(buf.frameLength) * NoteVoice.rate / rate) + 32
                guard let out = AVAudioPCMBuffer(pcmFormat: self.fmt, frameCapacity: cap) else { return }
                var fed = false
                conv.convert(to: out, error: nil) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return buf
                }
                DispatchQueue.main.async { self.feed(out) }
            }
        }, &err)
        guard ok else {
            let reason = err?.userInfo["reason"] as? String ?? "exception"
            emit(["event": "mic_tap_refused", "reason": reason, "node_rate": out.sampleRate, "hw_rate": hw.sampleRate])
            return "tap_refused"
        }
        return nil
    }

    private func startInjected(_ src: URL) -> Bool {
        guard let f = try? AVAudioFile(forReading: src), let conv = AVAudioConverter(from: f.processingFormat, to: fmt),
              let all = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { return false }
        try? f.read(into: all)
        let cap = AVAudioFrameCount(Double(all.frameLength) * NoteVoice.rate / f.processingFormat.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return false }
        var fed = false
        conv.convert(to: out, error: nil) { _, st in
            if fed { st.pointee = .endOfStream; return nil }
            fed = true; st.pointee = .haveData; return all
        }
        var pos: AVAudioFrameCount = 0
        let chunk = AVAudioFrameCount(NoteVoice.rate / 10)
        let begin = { [weak self] in
            guard let self = self, self.running else { return }
            // the world kept talking since the key went down: what played before the "mic" came up is not heard
            if let clock = self.injectClock {
                pos = AVAudioFrameCount(max(0, (CACurrentMediaTime() - clock) * NoteVoice.rate))
            }
            self.injectTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self, let b = AVAudioPCMBuffer(pcmFormat: self.fmt, frameCapacity: chunk) else { return }
                b.frameLength = chunk
                let dst = b.floatChannelData![0]
                let src = out.floatChannelData![0]
                for i in 0..<Int(chunk) { dst[i] = pos + AVAudioFrameCount(i) < out.frameLength ? src[Int(pos) + i] : 0 }
                pos += chunk
                self.feed(b)
            }
            self.injectTimer?.fire()
        }
        let delay = NoteVoice.testStartDelay
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: begin) } else { begin() }
        return true
    }

    private func feedSamples(_ x: [Float]) {
        guard running, let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(x.count)) else { return }
        b.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        feed(b)
    }

    private func feed(_ b: AVAudioPCMBuffer) {
        guard running || injectTimer != nil, b.frameLength > 0 else { return }
        let now = CACurrentMediaTime()
        lastBufferAt = now
        if firstAudioAfter == nil {
            firstAudioAfter = now - startedAt
            firstAudioAt = now
            onFirstAudio?()
            startWatchdog()
        }
        let raw = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
        let db = NoteEndpointer.level(raw)
        onLevel?(max(0, min(1, (db + 55) / 45)))      // the island's level at once, cue or not
        // while the start cue may still be coming in, the samples wait (≈ 0.85 s, once a take) and come out without it
        let samples = cueEraser?.process(raw) ?? raw
        if samples.isEmpty { return }
        if cueArmed { logCue() }
        pass(samples, raw.count == samples.count && cueEraser?.result == nil ? b : nil)
        for e in vad.feed(samples) {
            switch e {
            case .speechStarted: onSpeech?()
            case .ended(let end):
                emit(["event": "note_voice_end", "end": "\(end)", "heard": (vad.heard * 100).rounded() / 100,
                      "speech": (vad.speechSeconds * 100).rounded() / 100, "floor_db": Double((vad.floorDB * 10).rounded() / 10)])
                finish(end == .silence ? .silence : end == .noSpeech ? .noSpeech : .maxed)
            }
        }
    }

    /// To the file and the listeners (dictation's stream): `b` when the samples are that buffer's own.
    private func pass(_ samples: [Float], _ b: AVAudioPCMBuffer?) {
        if let b = b { try? file?.write(from: b) } else if let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(samples.count)) {
            out.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { out.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            try? file?.write(from: out)
        }
        onSamples?(samples)
    }

    /// The start cue began playing (DictationSound.start): what the mic records next is held until the cue is found in
    /// it and taken out (BlurtCore CueEraser), or the search window passed without it (headphones).
    func cueStarted() {
        guard running, cueEraser?.isHolding == false, cueEraser?.result == nil else { return }
        cueEraser?.armed()
        cueArmed = cueEraser != nil
    }

    /// Samples still held for the cue go out before the take closes (a take shorter than the search window).
    private func flushCue() {
        guard var e = cueEraser, e.isHolding else { return }
        let rest = e.flush()
        cueEraser = e
        if !rest.isEmpty { pass(rest, nil); _ = vad.feed(rest) }
        logCue()
    }

    private var cueArmed = false, cueLogged = false
    private func logCue() {
        guard cueArmed, !cueLogged, let e = cueEraser, !e.isHolding else { return }
        cueLogged = true
        var ev: [String: Any] = ["event": "note_voice_cue", "found": e.result != nil]
        if let r = e.result {
            ev["at_ms"] = Int(Double(r.offset) / NoteVoice.rate * 1000); ev["match"] = (Double(r.match) * 100).rounded() / 100
            ev["before_db"] = Int(r.beforeDB.rounded()); ev["after_db"] = Int(r.afterDB.rounded()); ev["muted"] = r.muted
        }
        emit(ev)
    }

    private func finish(_ e: End) {
        guard running else { return }
        stop(keep: e != .noSpeech)
        onEnd?(e)
    }

    /// No buffer for `MicWatchdog.timeout` once audio had started (BlurtCore MicWatchdog): the microphone is gone.
    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, self.running else { return }
            if MicWatchdog.stalled(now: CACurrentMediaTime(), firstAudio: self.firstAudioAt, lastBuffer: self.lastBufferAt) {
                self.lost("stalled")
            }
        }
    }

    private func lost(_ why: String) {
        guard running else { return }
        emit(["event": "note_voice_end", "end": "micLost", "why": why, "heard": (vad.heard * 100).rounded() / 100,
              "speech": (vad.speechSeconds * 100).rounded() / 100])
        finish(.micLost)
    }

    /// Tests (test commands only): the simulated microphone stops delivering, as a headset that went away does.
    func testStall() { injectTimer?.invalidate(); injectTimer = nil; running = true }

    /// keep: false deletes the wav (no speech / skipped).
    func stop(keep: Bool) {
        flushCue()
        running = false
        phoneFeed?.detach()
        phoneFeed = nil
        injectTimer?.invalidate()
        injectTimer = nil
        watchdog?.invalidate()
        watchdog = nil
        if let o = configObserver { NotificationCenter.default.removeObserver(o); configObserver = nil }
        if let e = engine {
            engine = nil
            let builtIn = builtInMic
            let reuse = !engineLost
            MicEngine.shared.queue.async {
                e.inputNode.removeTap(onBus: 0)
                e.stop()
                if reuse { MicEngine.shared.giveBack(e, builtIn: builtIn) } else { MicEngine.shared.discard(e) }   // never the spare
            }
        }
        file = nil
        if !keep { try? FileManager.default.removeItem(at: url) }
    }
}

/// The microphone's AVAudioEngine, made once (at launch, when microphone access is already granted) and reused: the
/// engine and its input node (the HAL unit, the device's format) are set up and `prepare()`d, but never started until
/// someone listens — macOS shows the mic as in use only while it runs. That takes the engine set-up (tens of ms, more
/// on the first use) off the moment the dictation key goes down. Dictation can ask for the Mac's built-in mic
/// (DictationMicChoice): the input unit's device is switched before it starts. Test builds never touch it.
final class MicEngine {
    static let shared = MicEngine()
    /// starts and stops happen here, never on the main thread
    let queue = DispatchQueue(label: "blurt.mic", qos: .userInteractive)
    private var spare: AVAudioEngine?
    private var spareBuiltIn = false
    private var observer: NSObjectProtocol?

    /// At launch and after each use: a spare engine, ready but not running.
    func prepare(builtIn: Bool) {
        guard !DictationInsert.testMode, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        queue.async {
            guard self.spare == nil || self.spareBuiltIn != builtIn else { return }
            self.spare = self.make(builtIn: builtIn)
            self.spareBuiltIn = builtIn
        }
    }

    /// On `queue`: the spare engine when it fits, else a new one.
    func take(builtIn: Bool) -> AVAudioEngine {
        if let e = spare, spareBuiltIn == builtIn { spare = nil; return e }
        spare = nil
        return make(builtIn: builtIn)
    }

    /// On `queue`: a new engine, never the spare (the spare turned out stale).
    func fresh(builtIn: Bool) -> AVAudioEngine {
        if spareBuiltIn == builtIn { spare = nil }
        return make(builtIn: builtIn)
    }

    /// On `queue`: a stopped engine goes back to being the spare (the next dictation reuses it).
    func giveBack(_ e: AVAudioEngine, builtIn: Bool) {
        // an engine made for a picked device (the Dictation Lab) is never the spare
        if custom.remove(ObjectIdentifier(e)) != nil { return }
        guard spare == nil, !DictationInsert.testMode else { return }
        e.prepare()
        spare = e
        spareBuiltIn = builtIn
    }

    private var custom = Set<ObjectIdentifier>()

    /// On `queue`: an engine macOS stopped under a note (the input device changed): dropped, never reused.
    func discard(_ e: AVAudioEngine) {
        custom.remove(ObjectIdentifier(e))
        if spare === e { spare = nil }
    }

    /// On `queue`: an engine on this input device (the Dictation Lab's microphone picker), made for one take.
    func make(device: AudioDeviceID) -> AVAudioEngine {
        let e = AVAudioEngine()
        if let unit = e.inputNode.audioUnit {
            var id = device
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                                 UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        _ = e.inputNode.outputFormat(forBus: 0)
        e.prepare()
        custom.insert(ObjectIdentifier(e))
        return e
    }

    private func make(builtIn: Bool) -> AVAudioEngine {
        let e = AVAudioEngine()
        if builtIn, let dev = AudioDevices.builtInInput(), let unit = e.inputNode.audioUnit {
            var id = dev
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                                 UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        _ = e.inputNode.outputFormat(forBus: 0)
        e.prepare()
        if observer == nil {
            // the default input changed (headphones plugged in, AirPods connected): the spare is stale
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { [weak self] n in
                guard let self = self else { return }
                // only the engine's identity crosses to the queue, never the notification: an engine being torn down posts
                // this too, and a notification carried past that dealloc released a freed engine on the queue (1.0.17
                // crash, EXC_BAD_ACCESS on blurt.mic, 2026-11-12)
                guard let changed = (n.object as AnyObject?).map(ObjectIdentifier.init) else { return }
                self.queue.async { if let s = self.spare, ObjectIdentifier(s) == changed { self.spare = nil } }
            }
        }
        return e
    }
}

/// The audio devices dictation cares about (CoreAudio, read-only: nothing here opens a device).
enum AudioDevices {
    private static func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ empty: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var v = empty
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static var defaultInput: AudioDeviceID? {
        prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, AudioDeviceID(0)).flatMap { $0 == 0 ? nil : $0 }
    }

    static func transport(_ d: AudioDeviceID) -> UInt32? { prop(d, kAudioDevicePropertyTransportType, UInt32(0)) }

    static func isBluetooth(_ d: AudioDeviceID) -> Bool {
        guard let t = transport(d) else { return false }
        return t == kAudioDeviceTransportTypeBluetooth || t == kAudioDeviceTransportTypeBluetoothLE
    }

    /// The default input is a Bluetooth headset (AirPods & co.).
    static var defaultInputIsBluetooth: Bool { defaultInput.map(isBluetooth) ?? false }

    /// Every input device and its name (the Dictation Lab's microphone picker). Read-only: nothing is opened.
    static func inputs() -> [(id: AudioDeviceID, name: String)] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput,
                                               mElement: kAudioObjectPropertyElementMain)
            var s: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr, s > 0 else { return nil }
            var na = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                                mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var ns = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &na, 0, nil, &ns, &name) == noErr, let n = name?.takeRetainedValue() else { return nil }
            return (id, n as String)
        }
    }

    /// The Mac's own microphone, if it has one (a Mac mini or Studio doesn't).
    static func builtInInput() -> AudioDeviceID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return nil }
        return ids.first { id in
            guard transport(id) == kAudioDeviceTransportTypeBuiltIn else { return false }
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput,
                                               mElement: kAudioObjectPropertyElementMain)
            var s: UInt32 = 0
            return AudioObjectGetPropertyDataSize(id, &a, 0, nil, &s) == noErr && s > 0
        }
    }
}

// MARK: - Small views

/// The bubble's listening mark (r2): three short bars in brand ink in the glyph column — a live level, as the Dynamic
/// Island keeps a waveform while its mic is open. Quiet, they breathe low (so "listening" never looks like "ready", a
/// still mic glyph); with the voice they rise, the middle one most, falling slower than they rise. Reduce Motion: they
/// stand still at rest and step with the voice. (v0.9 drew five ink dots — read as a password mask; r1 filled a mic glyph
/// from its foot — at silence it looked like the mic that is merely ready.)
final class MicLevel: NSView {
    /// 0…1, as the microphone hears it; shown a little smoothed (it falls slower than it rises)
    var level: Float = 0 { didSet { shown = max(CGFloat(level), shown * 0.82); needsDisplay = true } }
    private var shown: CGFloat = 0
    /// each tick (20 Hz): the level falls back, and the bars breathe while it is quiet
    func decay() {
        if shown > 0.01 { shown *= 0.86 }
        if !isHidden { needsDisplay = true }
    }
    override func draw(_ dirty: NSRect) {
        // (tall enough at rest to read as bars, never as "…")
        let w: CGFloat = 2.5, gap: CGFloat = 2.5, maxH: CGFloat = 15
        let x0 = (bounds.width - (3 * w + 2 * gap)) / 2
        let t = CACurrentMediaTime()
        BrandColor.ink.setFill()
        for i in 0..<3 {
            let weight: CGFloat = i == 1 ? 1 : 0.7
            // at rest: a slow breath, each bar a little after the one before (none with Reduce Motion)
            let breath = reduceMotion ? 0.5 : 0.5 + 0.5 * sin(t * 3.2 - Double(i) * 0.9)
            let rest = (i == 1 ? 8 : 5) + CGFloat(breath) * (i == 1 ? 2.5 : 1.5)
            let voice = (reduceMotion ? (shown > 0.15 ? 1 : 0) : min(1, shown * 1.25)) * weight
            let h = max(rest, 5 + (maxH - 5) * voice)
            let r = NSRect(x: x0 + CGFloat(i) * (w + gap), y: (bounds.height - h) / 2, width: w, height: h)
            NSBezierPath(roundedRect: r, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }
}

final class SymbolButton: NSButton {
    var onClick: (() -> Void)?
    convenience init(_ symbol: String, tip: String, size: CGFloat = 26, _ click: @escaping () -> Void) {
        self.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        contentTintColor = .secondaryLabelColor
        toolTip = tip
        onClick = click
        target = self
        action = #selector(fire)
    }
    @objc func fire() { onClick?() }
    /// the glyph's colour while the pointer is on it (the bin: red), a faint wash behind it either way
    var hoverTint: NSColor?
    private var restTint: NSColor?
    private var over = false { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        over = true
        if let h = hoverTint { restTint = contentTintColor; contentTintColor = h }
    }
    override func mouseExited(with event: NSEvent) {
        over = false
        if hoverTint != nil, let r = restTint { contentTintColor = r }
    }
    override func draw(_ dirty: NSRect) {
        if over || isHighlighted {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.12 : 0.07).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        super.draw(dirty)
    }
}

/// Key-able, but doesn't activate the app: typing works, the app the user was in stays in front.
final class NotePanel: NSPanel {
    var onKey: ((NSEvent) -> Bool)?
    /// the note's field types in an editor of its own (NoteFieldEditor), the project filter in the panel's
    weak var noteField: NSTextField?
    let noteEditor = NoteFieldEditor.make()
    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        if let f = noteField, object as AnyObject? === f { return noteEditor }
        return super.fieldEditor(createFlag, for: object)
    }
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, onKey?(e) == true { return }
        super.sendEvent(e)
    }
    /// ⌘A ⌘C ⌘X ⌘V are the menu's, but the bubble sees them first: the words heard become the field's text before the
    /// menu's command acts on it (NoteBubble.key).
    /// ⌘-digits are the bubble's (the type) before the main menu's ⌘1–⌘4 (Go to Inbox…, the main window's).
    /// ⌘Z is the bubble's before the Edit menu's Undo (NoteKeys.takesCommandZBeforeTheMenu). Key equivalents
    /// are routed before sendEvent, so a ⌘Z left to the menu undoes typing in the field editor and never reaches
    /// the stroke undo below. (Why a typing undo once never returned: controlTextDidChange.)
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.type == .keyDown, NoteBubble.claimsBeforeTheMenu(e), onKey?(e) == true { return true }
        return PanelEditKeys.act(e, in: self) || super.performKeyEquivalent(with: e)
    }
}

/// ⌘X ⌘C ⌘V ⌘A ⌘Z in the text of a panel that types without activating the app. The Edit menu can't be left to answer them:
/// opened at login, Blurt has no menu bar until its window first opens (becomeRegular), and while another app is in front
/// NSApp finds no target for a menu's action. So they go to the panel's own text, as the menu would send them.
enum PanelEditKeys {
    static func act(_ e: NSEvent, in w: NSWindow) -> Bool {
        guard e.type == .keyDown, w.isKeyWindow, w.firstResponder is NSTextView else { return false }
        let shift = e.modifierFlags.contains(.shift)
        guard e.modifierFlags.intersection([.command, .option, .control]) == .command, let c = e.charactersIgnoringModifiers?.lowercased() else { return false }
        let act: Selector
        switch (c, shift) {
        case ("x", false): act = #selector(NSText.cut(_:))
        case ("c", false): act = #selector(NSText.copy(_:))
        case ("v", false): act = #selector(NSText.paste(_:))
        case ("a", false): act = #selector(NSText.selectAll(_:))
        case ("z", false): act = Selector(("undo:"))
        case ("z", true): act = Selector(("redo:"))
        default: return false
        }
        return w.firstResponder?.tryToPerform(act, with: nil) ?? false
    }
}

/// The bubble's background: a rounded card with a caret pointing at the shot it belongs to — up or down at a card,
/// left or right at a frozen selection it docks beside (none when it sits inside one that fills the screen).
final class BubbleBackground: NSView {
    enum Caret { case up, down, left, right, none }
    var caret: Caret = .up { didSet { needsDisplay = true } }
    /// where along its side the caret points (x for up / down, y from the top for left / right)
    var caretAt: CGFloat = 40 { didSet { needsDisplay = true } }
    var caretUp: Bool { caret == .up }
    /// a fresh snap's note: joined to the picture on this side, and which of the corners there lie on the picture's line
    /// (square; one that reaches past the picture is round)
    var join: NoteJoin.Side? { didSet { if join != oldValue { needsDisplay = true } } }
    var squares: (left: Bool, right: Bool) = (false, false) { didSet { if squares != oldValue { needsDisplay = true } } }

    /// The joined card's outline, on the middle of its 2 pt line.
    private func joinedShape() -> NSBezierPath {
        let b = bounds.insetBy(dx: NoteJoin.band / 2, dy: NoteJoin.band / 2), r: CGFloat = 16
        let up = join == .below, down = join == .above              // (flipped: minY is the upper edge)
        let tl = up && squares.left ? 0 : r, tr = up && squares.right ? 0 : r, bl = down && squares.left ? 0 : r, br = down && squares.right ? 0 : r
        let p = NSBezierPath()
        p.move(to: NSPoint(x: b.minX + tl, y: b.minY))
        p.line(to: NSPoint(x: b.maxX - tr, y: b.minY))
        if tr > 0 { p.appendArc(from: NSPoint(x: b.maxX, y: b.minY), to: NSPoint(x: b.maxX, y: b.maxY), radius: tr) }
        p.line(to: NSPoint(x: b.maxX, y: b.maxY - br))
        if br > 0 { p.appendArc(from: NSPoint(x: b.maxX, y: b.maxY), to: NSPoint(x: b.minX, y: b.maxY), radius: br) }
        p.line(to: NSPoint(x: b.minX + bl, y: b.maxY))
        if bl > 0 { p.appendArc(from: NSPoint(x: b.minX, y: b.maxY), to: NSPoint(x: b.minX, y: b.minY), radius: bl) }
        p.line(to: NSPoint(x: b.minX, y: b.minY + tl))
        if tl > 0 { p.appendArc(from: NSPoint(x: b.minX, y: b.minY), to: NSPoint(x: b.maxX, y: b.minY), radius: tl) }
        p.close()
        return p
    }
    static let caret: CGFloat = 9
    override var isFlipped: Bool { true }

    /// The card's insets for its caret (top, left, bottom, right).
    var insets: NSEdgeInsets {
        let c = BubbleBackground.caret
        switch caret {
        case .up: return NSEdgeInsets(top: c, left: 0, bottom: 0, right: 0)
        case .down: return NSEdgeInsets(top: 0, left: 0, bottom: c, right: 0)
        case .left: return NSEdgeInsets(top: 0, left: c, bottom: 0, right: 0)
        case .right: return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: c)
        case .none: return NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        }
    }

    /// One outline: the card and its caret traced as one path (r1: the caret was a triangle appended to the card, so
    /// the card's own edge ran across the caret's base — a drawn-on notch in light mode).
    func shape() -> NSBezierPath {
        let c = BubbleBackground.caret, i = insets, r: CGFloat = 14, half = c + 2
        let b = NSRect(x: 0.5 + i.left, y: 0.5 + i.top, width: bounds.width - 1 - i.left - i.right,
                       height: bounds.height - 1 - i.top - i.bottom)
        let x = min(max(caretAt, b.minX + r + half), b.maxX - r - half)
        let y = min(max(caretAt, b.minY + r + half), b.maxY - r - half)
        let p = NSBezierPath()
        // (flipped: y grows down) the top edge left to right, the right edge down, the bottom right to left, the left up
        p.move(to: NSPoint(x: b.minX + r, y: b.minY))
        if caret == .up {
            p.line(to: NSPoint(x: x - half, y: b.minY)); p.line(to: NSPoint(x: x, y: b.minY - c)); p.line(to: NSPoint(x: x + half, y: b.minY))
        }
        p.appendArc(from: NSPoint(x: b.maxX, y: b.minY), to: NSPoint(x: b.maxX, y: b.maxY), radius: r)
        if caret == .right {
            p.line(to: NSPoint(x: b.maxX, y: y - half)); p.line(to: NSPoint(x: b.maxX + c, y: y)); p.line(to: NSPoint(x: b.maxX, y: y + half))
        }
        p.appendArc(from: NSPoint(x: b.maxX, y: b.maxY), to: NSPoint(x: b.minX, y: b.maxY), radius: r)
        if caret == .down {
            p.line(to: NSPoint(x: x + half, y: b.maxY)); p.line(to: NSPoint(x: x, y: b.maxY + c)); p.line(to: NSPoint(x: x - half, y: b.maxY))
        }
        p.appendArc(from: NSPoint(x: b.minX, y: b.maxY), to: NSPoint(x: b.minX, y: b.minY), radius: r)
        if caret == .left {
            p.line(to: NSPoint(x: b.minX, y: y + half)); p.line(to: NSPoint(x: b.minX - c, y: y)); p.line(to: NSPoint(x: b.minX, y: y - half))
        }
        p.appendArc(from: NSPoint(x: b.minX, y: b.minY), to: NSPoint(x: b.maxX, y: b.minY), radius: r)
        p.close()
        p.lineJoinStyle = .round
        return p
    }

    /// The pointer is over the card: its quiet actions show (the bin, the stroke undo).
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    /// The card and its caret only: the window's own shadow (NotePanel.hasShadow) follows that shape. (v0.9: a shadow
    /// drawn here was cut off at the window's edge — a grey rectangle behind the rounded card.) Dark: the raised
    /// surface, #2C2C2C as rendered (sRGB, opaque — r1's calibrated 0.19 came out #3F3F3F, a grey HUD on a dimmed
    /// screen), with a white 14 % hairline; light: near-white, a black 12 % hairline and the window's shadow.
    static let darkSurface = NSColor(srgbRed: 44 / 255, green: 44 / 255, blue: 44 / 255, alpha: 1)
    static let lightSurface = NSColor(srgbRed: 0.995, green: 0.995, blue: 0.995, alpha: 1)
    /// The capture panels' one surface (the note bubble, the Cards panel and its preview): opaque, so a titled
    /// panel's background never picks up the wallpaper's tint beside the bubble's neutral grey in dark mode.
    static let surface = NSColor(name: "captureSurface") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkSurface : lightSurface
    }
    override func draw(_ dirty: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let p = join != nil ? joinedShape() : shape()
        (dark ? BubbleBackground.darkSurface : BubbleBackground.lightSurface).setFill()
        p.fill()
        if join != nil {
            // one thing with the picture: its line goes on round the words
            BrandColor.Island.selection.setStroke()
            p.lineWidth = NoteJoin.band
            p.stroke()
            if window?.hasShadow == true { DispatchQueue.main.async { [weak self] in self?.window?.invalidateShadow() } }
            return
        }
        (dark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 0, alpha: 0.12)).setStroke()
        p.lineWidth = 1
        p.stroke()
        // the shape changed (size, caret): the window's shadow is worked out again from what was drawn
        DispatchQueue.main.async { [weak self] in self?.window?.invalidateShadow() }
    }
}

// MARK: - The bubble

final class NoteBubble: NSObject, NSTextFieldDelegate {
    static let shared = NoteBubble()
    enum Mode { case listen, edit, recording }

    private(set) var shot: Shot?
    private(set) var mode: Mode = .listen
    private var panel: NotePanel?
    private var bg = BubbleBackground()
    private var canvas = InkCanvas(frame: .zero)
    private var field = NSTextField()
    private var status = NSTextField(labelWithString: "")
    private var bars = MicLevel(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    /// the pointer is over the bubble: the quiet actions (the bin, the stroke undo) show
    private var hovering = false
    /// the first few bubbles also name their keys in the footer (Esc), as the pen hint does (InkHint)
    private var firstTimes = false
    private var icon = NSImageView()
    private var undoBtn: SymbolButton!
    private var micBtn: SymbolButton!
    private var playBtn: SymbolButton!
    private var prevBtn: SymbolButton!
    private var nextBtn: SymbolButton!
    private var keepBtn: SymbolButton!
    private var discardBtn: SymbolButton!
    private var penHint = NSTextField(labelWithString: "")
    /// in place: the frozen selection it docks beside (global AppKit points); the pen is on InkStage's canvas then
    private var dock: NSRect?
    private var dockSide: NoteJoin.Side?
    private var staged: Bool { dock != nil }
    /// the pen this note draws with: the frozen picture's (in place), else the enlarged one in the bubble (Edit Note)
    private var ink: InkCanvas { staged ? InkStage.shared.canvas : canvas }
    /// ⌘Z takes back a stroke (the last thing done was drawing), not typing
    private var inkUndoFirst = false
    /// the bubble holds the cards down (not in place: the card isn't there yet)
    private var heldCards = false
    /// "Goes to X" (a fresh shot): where it goes, switched in place
    private var chip: ProjectChip!
    private let pick = ProjectPickView(frame: .zero)
    private var picking = false
    /// "Type": what this snap is (BlurtCore NoteKind), and its list
    private var kindChip: KindChip!
    private let kindPick = KindPickView(frame: .zero)
    private var pickingKind = false
    /// the type chosen in this bubble (nil: not set) — the shot takes it when the note is saved
    private var chosenKind: NoteKind?
    /// in place: the one primary, "Done"
    private var doneBtn: BrandButton!
    private var voice: NoteVoice?
    /// the words while they are said (VoiceNoteStream, the ⌥V voice note's live text): shown in the field's place
    private var stream: VoiceNoteStream?
    private var heard = (committed: "", pending: "")
    /// committed text in the field (BlurtCore NoteTyping: not an IME composition, not just spaces)
    private var typed = false
    private var speechStarted = false
    /// the recording stopped and is kept (the mic ended by itself after speech, typing set it aside, Tab took it)
    private var voiceKept = false
    /// the voice part is over: the mic stopped (or never started, or typing before speech made it a typed note)
    private var voiceDone = false
    /// the final words of the kept recording are still coming (Snapper.fetchWords)
    private var waitingWords = false
    /// Tab took the words heard: the field holds them (black) and the keyboard has the note — no grey words any more
    private var accepted = false
    /// The words heard were taken into the field and all of them deleted there: they are not wanted. They don't show
    /// again, words still coming are dropped, and their recording goes when the note closes.
    private var erased = false
    /// final words that came while an input method was composing in the field
    private var lateWords: String??
    /// the words taken with Tab, as they are in the field: an edit of them replaces them (NoteEdit); nil = none (yet)
    private var wordsInField: String?
    /// …exactly as they were put in the field (the final words take their place while the field still starts with them)
    private var takenRaw: String?
    /// the mic stops after this long with nothing said (the bubble stays, typed only)…
    static let noSpeechStop = 20.0
    /// …and after this long in all (nothing ends the note on a pause: the user commits it — NoteKeys)
    static let maxListen = 120.0
    /// drawing on the picture keeps the mic open this long past the stroke (the no-speech stop waits for the pen)
    static let inkGrace = 1.5
    /// a ⌥V voice note has the microphone: this bubble takes typing only (no second listener)
    private var voiceBusy = false
    /// the microphone went before anything was said: typed only now ("Mic disconnected · type a note")
    private var micGone = false
    /// every open has its own number: a close still fading out never hides the bubble opened after it
    private var generation = 0
    private var closeWork: DispatchWorkItem?
    private var resignWork: DispatchWorkItem?
    private var keyObservers: [NSObjectProtocol] = []
    /// the user went to another app with the bubble open and not listening: it saves this long after
    static let resignSeconds: Double = 3
    private var ticker: Timer?
    private var showWork: DispatchWorkItem?
    private var original: (text: String?, voice: String?, said: String?, strokes: [[[Double]]])?
    /// where this bubble's recording goes: shots/NNN.wav (a fresh shot), shots/NNN.retake.wav (a re-record in an edit)
    private var takeRel: String?
    /// edit: a re-record was kept (it replaces the original on save, and is deleted on Esc)
    private var retakeKept = false
    private var retakeSeconds: Double = 0
    /// edit: the field still shows the words said (false once a re-record left only the typed part in it)
    private var fieldHoldsSaid = true
    /// the "Drag to circle" hint has faded for this bubble
    private var penHintGone = false
    private var player: AVAudioPlayer?
    /// recording mode: which shots can be switched between, and what to do on close (resume).
    var recordingShots: [Shot] = []
    var onClose: (() -> Void)?
    /// a recording's note session is open: whether closing it resumes the take (IslandRecording, RecordingNotes)
    var recordingResume: Bool?
    var anchor: (() -> NSRect?)?

    var isOpen: Bool { shot != nil }
    /// Its microphone is on (dictation waits for it).
    var isListening: Bool { voice?.running == true }

    var canvasScreenRect: NSRect? {
        if staged, InkStage.shared.isOpen { return InkStage.shared.selection }
        guard let p = panel, p.isVisible else { return nil }
        return p.convertToScreen(canvas.convert(canvas.bounds, to: nil))
    }

    // MARK: open

    /// `inPlace`: the frozen selection of a fresh snap (InkStage is open on it): the bubble docks beside it.
    /// v1.0.23 — a note offered after something was dropped on the island (`passive`): the bubble opens without
    /// taking the keyboard (the user is often still typing in the app they dragged from); it takes it once the pointer
    /// comes onto it or it is clicked. Never touched: it folds away after `passiveSeconds`; typed into: it stays until
    /// ↩ / a click elsewhere, like any note.
    private(set) var passive = false
    static let passiveSeconds: Double = 6

    func begin(_ s: Shot, mode m: Mode, anchor a: (() -> NSRect?)? = nil, inPlace: NSRect? = nil, passive p: Bool = false) {
        if isOpen { commit() }
        passive = p
        generation += 1
        // a close of the bubble before this one may still be fading out: it never hides this one
        closeWork?.cancel()
        closeWork = nil
        resignWork?.cancel()
        shot = s
        mode = m
        anchor = a ?? { hanging.screenRect(of: s) ?? island.frameOnScreen }
        typed = false
        speechStarted = false
        voiceKept = false
        takeRel = nil
        retakeKept = false
        retakeSeconds = 0
        fieldHoldsSaid = true
        wordsInField = nil
        takenRaw = nil
        accepted = false
        erased = false
        lateWords = nil
        voiceDone = false
        waitingWords = false
        heard = ("", "")
        voiceBusy = false
        micGone = false
        // Edit Note's pen line and the list's keys, the first few notes only (InkHint)
        let hintsShown = recordConfig()["ink_hint_shown"] as? Int ?? 0
        firstTimes = InkHint.shows(alreadyShown: hintsShown)
        penHintGone = !firstTimes
        if firstTimes { setRecordConfig("ink_hint_shown", hintsShown + 1) }
        hovering = false
        penHint.alphaValue = 1
        inkUndoFirst = false
        copyOut = false
        picking = false
        pickingKind = false
        editPicked = false
        editProject = nil
        lastSecond = -1
        dock = m == .listen && InkStage.shared.shot === s ? inPlace : nil
        dockSide = nil
        original = (s.text, s.voice, s.said, s.strokes)
        build()
        if staged {
            let st = InkStage.shared
            st.canvas.onChange = { [weak self] in self?.inkChanged() }
            st.canvas.onStrokeBegan = { [weak self] in self?.strokeBegan() }
            st.canvas.onStrokeMoved = { [weak self] in self?.voice?.activity(grace: NoteBubble.inkGrace) }
            st.canvas.onStrokeEnded = { [weak self] in self?.strokeEnded() }
            st.canvas.onTextEnded = { [weak self] in self?.textEnded() }
            st.onCopy = { [weak self] in self?.copyAndFinish() }          // the strip's copy button: ⌘↩
            st.onUndo = { [weak self] in self?.undoInk() }
            st.onClickOutside = { [weak self] in self?.commit() }        // a click outside the picture: done
        }
        load(s)
        VoiceInput.shared.yieldEsc(true)        // Esc is this bubble's while it is open
        if m == .listen { startListening() }
        heldCards = m != .recording && !staged
        if heldCards { hanging.hold(true) }
        // let the card land on its thread first, then unfold the bubble under it (in place: beside the picture now)
        let delay = m == .listen && !staged && !reduceMotion ? 0.55 : 0.0
        let work = DispatchWorkItem { [weak self] in self?.present() }
        showWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func build() {
        guard panel == nil else { return }
        let p = NotePanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.nonactivatingPanel, .borderless],
                          backing: .buffered, defer: false)
        p.isFloatingPanel = true          // (before the level: it resets the level to .floating)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true                // the system's shadow, following the card and its caret (BubbleBackground)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.sharingType = chromeSharing
        p.isMovableByWindowBackground = false
        p.onKey = { [weak self] e in self?.key(e) ?? false }
        let root = bg
        p.contentView = root
        canvas.onChange = { [weak self] in self?.inkChanged() }
        canvas.onStrokeBegan = { [weak self] in self?.strokeBegan() }
        canvas.onStrokeMoved = { [weak self] in self?.voice?.activity(grace: NoteBubble.inkGrace) }
        canvas.onStrokeEnded = { [weak self] in self?.strokeEnded() }
        canvas.onTextEnded = { [weak self] in self?.textEnded() }
        root.addSubview(canvas)
        // the pen hint on the enlarged picture (Edit Note): the stage's one hint component (§3.1: 12 pt regular,
        // white 65 % on black 42 %, r 11), never a second style
        penHint.font = .systemFont(ofSize: 12, weight: .regular)
        penHint.textColor = NSColor(white: 1, alpha: 0.65)
        penHint.wantsLayer = true
        penHint.drawsBackground = true
        penHint.backgroundColor = NSColor(white: 0.06, alpha: 0.42)
        penHint.layer?.cornerRadius = 11
        penHint.alignment = .center
        root.addSubview(penHint)
        undoBtn = SymbolButton("arrow.uturn.backward", tip: Loc.t("capture.note.undo", table: "Capture"), size: 24) { [weak self] in self?.undoInk() }
        root.addSubview(undoBtn)
        chip = ProjectChip { [weak self] in self?.togglePick() }
        root.addSubview(chip)
        pick.isHidden = true
        pick.onPick = { [weak self] p in self?.picked(p) }
        pick.onCancel = { [weak self] in self?.closePick() }
        pick.onFilterChange = { [weak self] in self?.layout() }
        root.addSubview(pick)
        kindChip = KindChip { [weak self] in self?.toggleKinds() }
        root.addSubview(kindChip)
        kindPick.isHidden = true
        kindPick.onPick = { [weak self] k in self?.setKind(k, via: "list") }
        root.addSubview(kindPick)
        // the one primary, with its key on it ("Done ↩", Edit Note's "Save ↩"): no line saying the same
        doneBtn = BrandButton(title: Loc.t("capture.note.done", table: "Capture"), target: self, action: #selector(doneClicked))
        doneBtn.fontSize = 12
        doneBtn.hPad = 10
        doneBtn.keyHint = "↩"
        root.addSubview(doneBtn)
        root.onHover = { [weak self] on in self?.hover(on) }
        icon.imageScaling = .scaleProportionallyDown
        root.addSubview(icon)
        root.addSubview(bars)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NoteBubble.fontSize)      // the words are the strongest thing in it
        field.delegate = self
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.usesSingleLineMode = false
        p.noteField = field
        p.noteEditor.willAct = { [weak self] s in self?.wordsFirst(s) ?? false }
        root.addSubview(field)
        // the footer's quiet line: what the bubble is doing now, never a sentence about the buttons
        status.font = .systemFont(ofSize: 11, weight: .regular)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        root.addSubview(status)
        micBtn = SymbolButton("mic", tip: Loc.t("capture.note.rerecord", table: "Capture"), size: 24) { [weak self] in self?.rerecord() }
        playBtn = SymbolButton("play", tip: Loc.t("capture.note.play", table: "Capture"), size: 24) { [weak self] in self?.play() }
        prevBtn = SymbolButton("chevron.left", tip: Loc.t("capture.note.prev", table: "Capture"), size: 24) { [weak self] in self?.step(-1) }
        nextBtn = SymbolButton("chevron.right", tip: Loc.t("capture.note.next", table: "Capture"), size: 24) { [weak self] in self?.step(1) }
        keepBtn = SymbolButton("checkmark.circle.fill", tip: Loc.t("capture.note.keep_tip", table: "Capture")) { [weak self] in self?.commit() }
        keepBtn.contentTintColor = BrandColor.ink           // the bubble's primary: brand ink (light / dark / contrast)
        // the bin: a hover tool by the chip (its tooltip names Esc, which does it too, with Undo)
        discardBtn = SymbolButton("trash", tip: Loc.t("capture.note.discard_tip", table: "Capture"), size: 24) { [weak self] in self?.cancel() }
        discardBtn.hoverTint = .systemRed
        [micBtn, playBtn, prevBtn, nextBtn, keepBtn, discardBtn].forEach { root.addSubview($0!) }
        // the user went to another app: a bubble that isn't listening any more saves a moment later (a popover's
        // click-outside), so it never floats over every app waiting for ⏎
        keyObservers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
                self?.resignedKey()
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: p, queue: .main) { [weak self] _ in
                self?.resignWork?.cancel()
            },
        ]
        panel = p
    }

    private func load(_ s: Shot) {
        // in place the picture and its pen are on the stage; the bubble is the words
        canvas.image = s.kind == .voice || staged ? nil : s.image()
        canvas.marks = staged ? [] : s.marks
        canvas.pictureScale = s.scale
        canvas.pick = .pen
        canvas.editable = mode != .recording && s.kind != .voice && !staged
        // the enlarged picture draws the line as wide as the snap's own (scaled to the preview)
        if !staged, s.kind == .shot {
            let regionW = s.region.count == 4 && s.region[2] > 0 ? CGFloat(s.region[2]) : CGFloat(s.pixelSize.width) / max(1, s.scale)
            let pv = previewSize()
            canvas.lineWidth = max(2, inkWidth(for: s.regionRect.flatMap { InkStage.screen(for: toNS($0)) }) * pv.width / max(1, regionW))
        }
        // an edit shows the whole note — what was said too — so the words can be fixed (NoteEdit)
        field.stringValue = mode == .listen ? "" : mode == .edit ? NoteEdit.field(typed: s.text, said: s.said) : (s.text ?? "")
        chosenKind = s.itemKind
        kindChip.set(chosenKind)
        layout()
        refreshStatus()
    }

    /// A voice card has no picture: the bubble is its words alone (in place, the picture is the frozen one beside it).
    private var showsPicture: Bool { shot?.kind != .voice && !staged }

    private func previewSize() -> NSSize {
        let px = shot?.pixelSize ?? CGSize(width: 1600, height: 1000)
        let maxW: CGFloat = mode == .recording ? 340 : 540, maxH: CGFloat = mode == .recording ? 210 : 320
        let aspect = max(0.2, min(5, px.width / max(1, px.height)))
        var w = maxW, h = w / aspect
        if h > maxH { h = maxH; w = h * aspect }
        return NSSize(width: max(140, w.rounded()), height: max(90, h.rounded()))
    }

    /// The bubble's grid (the main window's Move popover's): 12 pt to a 16 pt glyph column — how the note is taken
    /// (the live level, the saved check, mic.slash, the keyboard; in Edit Note the play or the mic button), the chip's
    /// place, the list's folders — then 8 pt to the text column — the note, the chip's name, the list's names.
    /// r2: one composer for a fresh snap and Edit Note, with one footer grammar in fixed slots, left to right:
    ///   the place chip · the hover tools (the stroke undo, the bin / Record Again — only under the pointer) · the status
    ///   slot (right-aligned against the primary: state — "0:04", "Saved" — and the keys only for the grey words) · the one
    ///   primary with its key on it ("Done ↩", "Save ↩"). The bin sits by the chip, never by the primary.
    static let inset: CGFloat = 12
    /// joined to a picture the note has more room at its sides
    static let joinedInset: CGFloat = 18
    private var pad: CGFloat { staged ? NoteBubble.joinedInset : NoteBubble.inset }
    static let footH: CGFloat = 26
    /// a long project name widens the bubble while its list is open, up to this (then its middle is cut, the tooltip
    /// has it whole)
    static let maxInner: CGFloat = 440
    static let fontSize: CGFloat = 15
    /// the words joined to a picture: the strongest thing under it
    static let joinedFont = NSFont.systemFont(ofSize: 17, weight: .medium)

    /// The footer's hover tools now, in order: the stroke undo (with ink), then the bin (a fresh snap) or Record Again
    /// (Edit Note, when the note has a voice — without one the mic is the glyph column's button).
    private var hoverTools: [SymbolButton] {
        var t: [SymbolButton] = []
        if !ink.marks.isEmpty, mode != .recording { t.append(undoBtn) }
        if mode == .listen { t.append(discardBtn) }
        if mode == .edit, hasVoice, voice?.running != true { t.append(micBtn) }
        return t
    }

    /// Edit Note: the note has a voice to play (a kept re-record, else the original)
    private var hasVoice: Bool { playURL.map { FileManager.default.fileExists(atPath: $0.path) } == true }

    /// The place chip and the type chip belong to Recording & Items (projects and item types): gone with it.
    private var filing: Bool { Capability.projectsShown }

    private func layout() {
        // the switch went off with a list open: the lists go with their chips
        if !filing, picking || pickingKind { picking = false; pickingKind = false }
        let pic = showsPicture
        let pv = pic ? previewSize() : .zero
        let m = pad
        let c = BubbleBackground.caret
        if staged != (bg.join != nil) { bg.join = staged ? .below : nil }
        if staged { bg.caret = .none }
        if !staged { panel?.hasShadow = true }      // (in place: positionDocked — joined to the picture, its line is the edge)
        let words = staged ? NoteBubble.joinedFont : .systemFont(ofSize: NoteBubble.fontSize)
        if field.font != words { field.font = words }
        let ins = bg.insets
        let composer = mode != .recording
        var inner = max(mode == .recording ? 340 : staged ? 384 : 400, pv.width + m * 2)
        // a fresh snap's footer holds the chip, the bin, the keys for the grey words and Done ↩ on one line — sized for
        // them from the start, so the bubble never widens as the words come
        if mode == .listen { inner = max(inner, min(NoteBubble.maxInner, footerWidth())) }
        if picking { inner = max(inner, min(NoteBubble.maxInner, pick.wantWidth)) }
        if pickingKind { inner = max(inner, min(NoteBubble.maxInner, kindPick.wantWidth)) }
        if let sel = dock { inner = NoteJoin.width(least: inner, selection: sel, screen: InkStage.shared.visibleFrame) }
        let width = inner + ins.left + ins.right
        let x0 = ins.left, top = ins.top
        let glyphX = x0 + m, textX = x0 + m + 24, right = x0 + inner - m
        // (the field's cell draws its text 2 pt in: the text starts on the text column)
        let fieldW = right - textX + 2
        let fieldH = fieldHeight(fieldW - 4, max: pic ? 90 : 220)
        laidField = (fieldW - 4, pic ? 90 : 220, fieldH)
        let footH = NoteBubble.footH
        let pickH = picking ? pick.height : pickingKind ? kindPick.height : 0
        // (a caret up or down takes its height; one at the side, its width — the card keeps the same inner size)
        let height = (ins.top + ins.bottom > 0 ? c : 0) + m + (pic ? pv.height + 10 : 0) + fieldH + 6 + footH
            + (picking || pickingKind ? 4 + pickH : 0) + m - 2
        panel?.setContentSize(NSSize(width: width, height: height))
        bg.frame = NSRect(x: 0, y: 0, width: width, height: height)
        canvas.isHidden = !pic
        canvas.frame = NSRect(x: x0 + (inner - pv.width) / 2, y: top + m, width: pv.width, height: pv.height)
        penHint.stringValue = mode == .recording ? "" : "   " + Loc.t("capture.note.pen_hint", table: "Capture") + "   "
        penHint.sizeToFit()
        penHint.frame = NSRect(x: canvas.frame.minX + 8, y: canvas.frame.maxY - 30, width: penHint.frame.width, height: 22)
        penHint.isHidden = !pic || mode == .recording || !canvas.marks.isEmpty || penHintGone
        // row 1: the glyph column (how the note is being taken) and the words
        let rowY = pic ? canvas.frame.maxY + 10 : top + m
        let lineMid = rowY + ceil((field.font ?? .systemFont(ofSize: NoteBubble.fontSize)).boundingRectForFont.height) / 2 + 1
        icon.frame = NSRect(x: glyphX, y: lineMid - 8, width: 16, height: 16)
        bars.frame = icon.frame
        field.frame = NSRect(x: textX - 2, y: rowY, width: fieldW, height: fieldH)
        for b in [nextBtn, prevBtn, micBtn, playBtn, keepBtn, discardBtn, undoBtn] { b?.isHidden = true }
        // Edit Note: the glyph column is a button — play the voice it has, else record one (brand ink, the bubble's mic)
        if mode == .edit, voice?.running != true {
            let b: SymbolButton = hasVoice ? playBtn : micBtn
            b.isHidden = false
            b.contentTintColor = BrandColor.ink
            b.toolTip = Loc.t(hasVoice ? "capture.note.play" : "capture.note.record", table: "Capture")
            b.frame.origin = NSPoint(x: glyphX + 8 - 12, y: lineMid - 12)
        }
        // the footer
        let footY = rowY + fieldH + 6
        let midY = footY + footH / 2
        doneBtn.isHidden = !composer
        chip.isHidden = !composer || !filing
        kindChip.isHidden = !filing
        var leftEnd = textX, rightEnd = right
        if composer {
            doneBtn.title = Loc.t(mode == .edit ? "capture.note.save" : "capture.note.done", table: "Capture")
            // the footer's whole line first (its slot may have room for the keys only)
            doneBtn.toolTip = (mode == .listen && !statusLine.full.isEmpty ? statusLine.full + "\n" : "")
                + Loc.t(mode == .edit ? "capture.note.save_tip" : "capture.note.done_tip", table: "Capture")
            // while the list is open its ↩ is the action: the primary steps back (system.md: neutral fill, no gradient)
            doneBtn.isEnabled = !picking && !pickingKind
            doneBtn.alphaValue = 1
            let sz = doneBtn.intrinsicContentSize
            doneBtn.frame = NSRect(x: right - sz.width, y: midY - sz.height / 2, width: sz.width, height: sz.height)
            rightEnd = doneBtn.frame.minX - 10
            if filing {
                // the place leads the footer — its glyph on the glyph column, its name on the text column
                chip.set(place, maxWidth: min(200, inner * 0.56))
                chip.open = picking
                chip.frame.origin = NSPoint(x: glyphX - ProjectChip.lead, y: midY - ProjectChip.height / 2)
                leftEnd = chip.frame.maxX + 2
                // the type, beside the place
                kindChip.set(chosenKind)
                kindChip.open = pickingKind
                kindChip.frame.origin = NSPoint(x: leftEnd, y: midY - ProjectChip.height / 2)
                leftEnd = kindChip.frame.maxX + 4
            } else {
                // no chips: the hover tools lead, their glyphs on the glyph column (a 24 pt button round a 16 pt glyph)
                leftEnd = glyphX - 4
            }
            // the hover tools, after the chips (never over an open list)
            if hovering && !picking && !pickingKind {
                for t in hoverTools {
                    t.isHidden = false
                    t.contentTintColor = .secondaryLabelColor
                    if t === micBtn { t.toolTip = Loc.t("capture.note.rerecord", table: "Capture") }
                    t.frame.origin = NSPoint(x: leftEnd, y: midY - 12)
                    leftEnd += 24 + 2
                }
            }
            leftEnd += 6
        } else {
            // the note popover while recording: the type chip leads (no place: the snap goes with the recording), then
            // its own line (the shot counter, the keys), the arrows at the right
            kindChip.set(chosenKind)
            kindChip.open = pickingKind
            kindChip.frame.origin = NSPoint(x: glyphX - ProjectChip.lead, y: midY - ProjectChip.height / 2)
            leftEnd = filing ? kindChip.frame.maxX + 6 : glyphX
            var bx = right
            if recordingShots.count > 1 {
                nextBtn.isHidden = false; nextBtn.frame.origin = NSPoint(x: bx - 24, y: midY - 12); bx -= 26
                prevBtn.isHidden = false; prevBtn.frame.origin = NSPoint(x: bx - 24, y: midY - 12); bx -= 26
            }
            rightEnd = bx - 6
        }
        // the status slot: pinned against the primary (right-aligned), so it never moves with the chip's name
        status.alignment = composer ? .right : .left
        let sh = ceil(status.attributedStringValue.size().height)
        status.frame = NSRect(x: leftEnd, y: midY - max(15, sh) / 2, width: max(0, rightEnd - leftEnd), height: max(15, sh))
        // a line that doesn't fit beside the hover tools says its keys alone, and only steps aside (never cut mid-word)
        // when even they don't fit
        fitStatus()
        pick.isHidden = !picking
        if picking {
            pick.frame = NSRect(x: glyphX - NoteBubble.inset, y: footY + footH + 4, width: inner - 2 * (m - NoteBubble.inset), height: pick.height)
            pick.layoutRows()
            pick.needsDisplay = true
        }
        kindPick.isHidden = !pickingKind
        if pickingKind {
            kindPick.frame = NSRect(x: glyphX - NoteBubble.inset, y: footY + footH + 4, width: inner - 2 * (m - NoteBubble.inset), height: kindPick.height)
            kindPick.layoutRows()
            kindPick.needsDisplay = true
        }
        position()
    }

    /// The inner width a fresh snap's footer needs: the chip (at most 200 pt), the type chip, the bin, the keys line,
    /// Done ↩.
    private func footerWidth() -> CGFloat {
        let m = pad
        // without the chips: the bin, the keys line, Done ↩
        guard filing else {
            let keys = NoteBubble.footerKeysWidth(copy: canCopyOut)
            return m + 26 + 6 + keys + 10 + doneBtn.intrinsicContentSize.width + m
        }
        chip.set(place, maxWidth: 200)
        // (sized for the widest kind name, so choosing one never widens the bubble)
        let kind = ([nil] + NoteKind.allCases.map { Optional($0) }).map { ProjectChip.width($0.map(KindChip.name) ?? kindChip.label) }.max() ?? 0
        let keys = NoteBubble.footerKeysWidth(copy: canCopyOut)
        return m + (chip.frame.width - ProjectChip.lead) + 2 + kind + 4 + 26 + 6 + keys + 10 + doneBtn.intrinsicContentSize.width + m
    }

    /// The status slot's widest line: the keys for the grey words, or (a snap of its own) ↩ / ⌘↩.
    static func footerKeysWidth(copy: Bool) -> CGFloat {
        let w = { (k: String) in ceil(NoteBubble.keyLine(Loc.t(k, table: "Capture")).size().width) + 4 }
        return copy ? w("capture.note.st_copy") : w("capture.note.st_copy_short")
    }

    private func fieldHeight(_ w: CGFloat, max cap: CGFloat) -> CGFloat {
        // the live words take the placeholder's place, so they size the field as typed text does.
        // measure a prefix: the field is at most a few lines (cap), and laying out an unbounded string here
        // runs on the main thread under the frozen picture
        var s = field.stringValue.isEmpty ? (field.placeholderAttributedString?.string ?? field.placeholderString ?? "x") : field.stringValue
        if s.count > NoteBubble.measuredChars { s = String(s.prefix(NoteBubble.measuredChars)) }
        let r = (s as NSString).boundingRect(with: NSSize(width: w, height: 400), options: [.usesLineFragmentOrigin],
                                             attributes: [.font: field.font!])
        return min(cap, max(20, ceil(r.height) + 2))
    }

    /// enough lines to hit the field's cap; past this, measuring the rest only stalls the main thread
    static let measuredChars = 2_000

    private func position() {
        guard let p = panel else { return }
        if let sel = dock { return positionDocked(p, beside: sel) }
        let size = p.frame.size
        let a = anchor?() ?? NSRect(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y, width: 1, height: 1)
        let screen = (NSScreen.screens.first(where: { $0.frame.intersects(a) }) ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        var up = true
        var o = NSPoint(x: a.midX - size.width / 2, y: a.minY - 6 - size.height)
        if o.y < screen.minY + 8 { up = false; o.y = a.maxY + 6 }
        o.x = max(screen.minX + 8, min(o.x, screen.maxX - size.width - 8))
        o.y = max(screen.minY + 8, min(o.y, screen.maxY - size.height))
        let want: BubbleBackground.Caret = up ? .up : .down
        if bg.caret != want { bg.caret = want; DispatchQueue.main.async { self.layout() } }
        bg.caretAt = a.midX - o.x
        p.setFrameOrigin(o)
    }

    /// In place: joined to the frozen picture, on its screen (BlurtCore NoteJoin), as wide as it.
    private func positionDocked(_ p: NSPanel, beside sel: NSRect) {
        // (room kept for two more lines, so the note doesn't change sides while the user talks)
        let d = NoteJoin.place(note: p.frame.size, selection: sel, screen: InkStage.shared.visibleFrame, reserve: 44, held: dockSide)
        if dockSide != d.side { dockSide = d.side; emit(["event": "note_dock", "side": d.side.rawValue, "n": shot?.n ?? 0]) }
        bg.join = d.side
        let line = sel.insetBy(dx: -NoteJoin.band - 0.5, dy: 0)
        let joined = d.side != .inside && NoteJoin.joins(width: p.frame.width, selection: sel)
        bg.squares = (joined && line.minX <= d.origin.x, joined && d.origin.x + p.frame.width <= line.maxX)
        // by itself — over the picture, or beside one narrower than it — it needs a shadow: white on white was its line alone
        if p.hasShadow == joined { p.hasShadow = !joined }
        p.setFrameOrigin(d.origin)
        InkStage.shared.placeStrip(avoiding: p.frame)       // the tool strip never under the note
    }

    private func present() {
        guard let p = panel, isOpen else { return }
        position()
        let reduce = reduceMotion
        if !p.isVisible {
            p.alphaValue = 0
            p.orderFrontRegardless()
            if !reduce, let l = bg.layer ?? { bg.wantsLayer = true; return bg.layer }() {
                l.anchorPoint = .zero
                let s = CASpringAnimation(keyPath: "transform.scale")
                s.fromValue = 0.92; s.toValue = 1
                s.mass = 0.8; s.stiffness = 320; s.damping = 22
                s.duration = s.settlingDuration
                l.add(s, forKey: "unfold")
            }
        }
        // always back to full: a bubble reopened while the last one was still fading out (v0.9: Edit Note on another
        // card, or a snap right after a saved note, came up at the fade's alpha and was then ordered out by it)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = reduce ? 0.15 : 0.18
            p.animator().alphaValue = 1
        }
        // the panel is non-activating: it takes the typing without activating Blurt, so Blurt's main window never
        // jumps above the app the user just snapped; close() still hands focus back
        if mode == .recording { snapper.rememberFrontApp() }
        if !NoteBubble.testNoKey, !passive { p.makeKey() }
        if passive {
            let g = generation
            DispatchQueue.main.asyncAfter(deadline: .now() + NoteBubble.passiveSeconds) { [weak self] in
                guard let self = self, self.generation == g, self.passive, self.isOpen else { return }
                self.close(save: true, flash: false)       // never touched: nothing to keep but the card as it was
            }
        }
        focusField()
        // the panel is reused for every note, and its undo stack is the field editor's. A ⌘Z the bubble
        // doesn't take (text, not a stroke) is the Edit menu's Undo of whatever is still on that stack.
        // Drop the previous note's typing: one leftover undo, replayed under the frozen picture, never returned.
        (field.currentEditor() as? NSTextView)?.undoManager?.removeAllActions()     // (not the window's: another one)
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.tick() }
        fadePenHint(for: shot, after: NoteBubble.penHintSeconds)
    }

    /// The keyboard goes to the note's field, the caret at its end.
    private func focusField() {
        panel?.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        setCaret()
    }

    /// The words heard are drawn in the field's place, the caret before the first of them: it doesn't show until they are
    /// the field's own (the first key takes them).
    private func setCaret() {
        (field.currentEditor() as? NSTextView)?.insertionPointColor = keyState.wordsShowing && wordsOnScreen ? .clear : BrandColor.ink
    }

    /// The pen hint says it once, then gets off the picture (it sits over what is being circled): after a moment, or
    /// as soon as the user talks or draws.
    static let penHintSeconds: Double = 2.5
    private func fadePenHint(for s: Shot?, after delay: Double) {
        guard let s = s, !penHint.isHidden, !penHintGone else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.shot === s, !self.penHintGone else { return }
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = reduceMotion ? 0 : 0.3
                self.penHint.animator().alphaValue = 0
            }, completionHandler: {
                guard self.shot === s else { return }
                self.penHintGone = true
                self.penHint.isHidden = true
            })
        }
    }

    // MARK: listening

    private func startListening() {
        guard let s = shot, let dir = s.batch?.dir else { return }
        guard Dictation.shared.phase != .listening else { return refreshStatus() }    // dictation has the mic: type instead
        // a ⌥V voice note is listening: it already hears what is said — this note is typed (one listener at a time)
        if VoiceInput.shared.active, mode == .listen {
            voiceBusy = true
            emit(["event": "note_voice_busy", "n": s.n])
            return refreshStatus()
        }
        // a re-record never writes over the note it replaces: it goes next to it until it is kept (VoiceRetake)
        let rel = mode == .edit ? VoiceRetake.path(for: canonicalVoice(s)) : canonicalVoice(s)
        takeRel = rel
        let v = NoteVoice(url: dir.appendingPathComponent(rel))
        // no pause ends it: the user commits the note (↩, Tab, Done — NoteKeys). The mic stops after 20 s with nothing
        // said (drawing pushes that out) and at 120 s; the bubble stays either way.
        v.silenceToEnd = .infinity
        v.noSpeechTimeout = NoteBubble.noSpeechStop
        v.maxLength = NoteBubble.maxListen
        // a fresh shot's words while they are said (the voice note's live text), in the field's place
        let st = mode == .listen && VoiceInput.shared.streams ? VoiceNoteStream(id: "note-\(ShotBatch.name(s.n))-\(Int(Date().timeIntervalSince1970))",
                                                   interim: VoiceInput.liveWords) : nil
        st?.onLive = { [weak self] committed, pending in
            guard let self = self, self.stream === st, !self.erased else { return }
            self.heard = (committed, pending)
            self.refreshStatus()
            self.layout()
        }
        if let st = st { v.onSamples = { [weak st] x in st?.append(x) } }
        stream = st
        v.onLevel = { [weak self] l in self?.bars.level = l }
        v.onSpeech = { [weak self] in
            self?.speechStarted = true
            // the words will be polished: its model up by then (only now: most snaps are never spoken over)
            if Dictation.shared.polishesNotes { Dictation.shared.warmPolish() }
            self?.fadePenHint(for: self?.shot, after: 0)
            self?.refreshStatus()
        }
        v.onEnd = { [weak self] e in
            guard let self = self, self.voice === v else { return }
            self.voice = nil
            if e == .micLost && !self.speechStarted {
                // nothing was said: the bubble stays and says so — the note can still be typed
                self.retakeFell()
                self.dropStream()
                self.micGone = true
                self.voiceDone = true
                emit(["event": "note_mic_gone", "n": self.shot?.n ?? 0])
                self.refreshStatus()
                return
            }
            if e == .noSpeech {
                self.retakeFell()
                self.dropStream()
            } else {
                // the mic ended by itself after speech (120 s, the mic gone): what was said is kept and is still the
                // user's to commit — the grey words stay (a fresh snap), the re-record is kept (Edit Note)
                self.keepTake(v)
                if e == .micLost { VoiceInput.say(.micLost) }
            }
            self.voiceDone = true
            self.refreshStatus()
            self.layout()                                // (Edit Note: the play / mic button back in the glyph column)
        }
        voice = v
        VoiceInput.warmSpeechModel()            // its words come from the warm server, not a cold model load
        v.start { [weak self] ok in
            guard let self = self, self.voice === v else { return }
            guard !ok else { return }
            emit(["event": "note_voice_start_failed", "n": s.n, "why": v.failReason ?? "unknown", "mode": "\(self.mode)"])
            self.voice = nil; self.dropStream(); self.retakeFell(); self.refreshStatus()
            // macOS blocks the mic for Blurt: said once a run, with the way to turn it on (the note only said "Mic
            // unavailable", with no cause and no way to fix it)
            if NoteVoice.denied, !NoteBubble.saidMicDenied {
                NoteBubble.saidMicDenied = true
                NoteVoice.toastUnavailable()
            }
        }
        refreshStatus()
    }

    /// The recording stopped and is kept (the mic ended by itself after speech, Tab, typing over the words): a fresh
    /// shot's take becomes its voice, its final words coming (Snapper); Edit Note's re-record will replace the original
    /// when the edit is saved.
    private func keepTake(_ v: NoteVoice) {
        voiceKept = true
        if mode == .edit {
            retakeKept = true
            retakeSeconds = v.elapsed
        } else if let rel = takeRel {
            shot?.voice = rel
            shot?.said = nil                    // its words to come
            wordsComing()
        }
    }

    /// Stops listening now (Tab, typing over the words): what was said is kept; with nothing said, nothing is.
    private func stopListening(via: String) {
        guard let v = voice else { return }
        voice = nil
        // (the live words can come before the endpointer calls it speech: words seen are words said)
        let keep = speechStarted || !(heard.committed + heard.pending).isEmpty
        emit(["event": "note_voice_stop", "n": shot?.n ?? 0, "via": via, "kept": keep,
              "speech": (v.speechSeconds * 100).rounded() / 100])
        v.stop(keep: keep)
        voiceDone = true
        if keep { keepTake(v) } else { retakeFell(); dropStream() }
    }

    /// A fresh shot's recording stopped and is kept: its final words (the stream's last piece, else the whole wav).
    private func wordsComing() {
        guard let s = shot, mode == .listen else { return }
        if let st = stream { snapper.attach(st, to: s) }
        stream = nil
        waitingWords = true
        let g = generation
        snapper.fetchWords(s) { [weak self] said in
            guard let self = self, self.generation == g, self.shot === s else { return }
            self.wordsIn(said)
        }
    }

    /// The final words of what was said are in. Not taken: they are the grey words now. Taken with Tab: while the field
    /// still starts with the live words as they were put in, the final words take their place (what was typed after
    /// them stays, the caret with it), so the card says what the bubble shows; once the words themselves were edited,
    /// the field is the note (NoteEdit). Taken before any words were heard: they go in before what was typed since.
    private func wordsIn(_ said: String?) {
        // an input method is composing in the field: writing into it would break the composition off (textChanged brings
        // them once it is done)
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { lateWords = .some(said); return }
        waitingWords = false
        guard !erased else { return }
        guard let w = CardNote.clean(said) else {
            // no words in it after all (or they couldn't be had): nothing grey to keep unless the live words were seen
            if (heard.committed + heard.pending).isEmpty && !accepted { voiceKept = false }
            refreshStatus()
            return
        }
        emit(["event": "note_words_in", "n": shot?.n ?? 0, "chars": w.count, "taken": accepted])
        heard = (w, "")
        if accepted { putWords(w) }
        refreshStatus()
        layout()
    }

    /// The words heard into the field (black): in place of the live ones taken earlier, else in front of what was typed
    /// before they came. What was typed, and the caret in it, stay as they are (NoteWords); once the words taken were
    /// edited, the field is the note and nothing is put in.
    private func putWords(_ w: String) {
        let at = field.currentEditor()?.selectedRange ?? NSRange(location: (field.stringValue as NSString).length, length: 0)
        guard let r = NoteWords.settle(w, over: takenRaw, field: field.stringValue, selection: at) else { return }
        field.stringValue = r.text
        takenRaw = w
        wordsInField = CardNote.clean(w) ?? w
        field.currentEditor()?.selectedRange = r.selection
        typed = NoteTyping.typed(r.text, marked: nil) && CardNote.clean(r.text) != wordsInField
    }

    private func dropStream() {
        stream?.cancel()
        stream = nil
        heard = ("", "")
    }

    private func strokeBegan() {
        voice?.activity(grace: NoteBubble.inkGrace)
        fadePenHint(for: shot, after: 0)
    }

    private func strokeEnded() {
        inkUndoFirst = true
        inkRedoFirst = false
        voice?.activity(grace: NoteBubble.inkGrace)
    }

    private func resignedKey() {
        guard isOpen, mode != .recording else { return }
        // a text box on the frozen picture took the keys: the user is still here (they come back when it ends)
        if staged, InkStage.shared.canvas.isEditingText { return }
        emit(["event": "note_resign", "n": shot?.n ?? 0, "app_active": NSApp.isActive])
        // tests on a shared machine: another app coming forward isn't the tester leaving the bubble
        guard !NoteBubble.testIgnoresResign else { return }
        scheduleResignSave(after: NoteBubble.resignSeconds)
    }

    /// The user went to another app: the bubble saves a moment later — listening or not (the mic stops, what was said
    /// is kept), so it never floats, or listens, over every app.
    private func scheduleResignSave(after delay: Double) {
        resignWork?.cancel()
        let g = generation
        let w = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == g, self.isOpen, self.panel?.isKeyWindow != true else { return }
            emit(["event": "note_resign_commit", "n": self.shot?.n ?? 0, "listening": self.voice?.running == true])
            self.commit()
        }
        resignWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func rerecord() {
        guard mode == .edit else { return }
        guard Dictation.shared.phase != .listening else { return refreshStatus() }    // dictation has the mic
        voice?.stop(keep: false)                // a retake in progress: only it goes
        voice = nil
        if retakeKept, let u = retakeURL { VoiceRetake.discard(u) }
        retakeKept = false
        // the words said will be the new take's: the field keeps what was typed (unless it was changed)
        if let o = original, CardNote.clean(field.stringValue) == CardNote.clean(NoteEdit.field(typed: o.text, said: o.said)) {
            field.stringValue = o.text ?? ""
            fieldHoldsSaid = false
            layout()
        }
        typed = !field.stringValue.isEmpty
        speechStarted = false
        voiceDone = false
        let keepTyped = typed
        startListening()
        typed = keepTyped
        refreshStatus()
        layout()                                // the glyph column's button gives way to the level
    }

    /// A re-record ended without a take (no speech, the mic didn't start): the words said stay, so the field shows
    /// them again — unless the user changed what was typed meanwhile.
    private func retakeFell() {
        guard mode == .edit, !fieldHoldsSaid, !retakeKept, let o = original,
              CardNote.clean(field.stringValue) == CardNote.clean(o.text) else { return }
        let had = field.stringValue, at = field.currentEditor()?.selectedRange
        field.stringValue = NoteEdit.field(typed: o.text, said: o.said)
        // (what was said comes after what was typed: the caret stays where it was in that; with nothing typed, at the end)
        let end = NSRange(location: (field.stringValue as NSString).length, length: 0)
        field.currentEditor()?.selectedRange = !had.isEmpty && field.stringValue.hasPrefix(had) ? at ?? end : end
        fieldHoldsSaid = true
        layout()
    }

    private func plainPlaceholder(_ s: String) {
        // only a change is set: setting one in an empty field starts its editing again, and ⇧⌘Z has nothing to bring back
        guard plainShown != s else { return }
        plainShown = s
        field.placeholderAttributedString = nil
        field.placeholderString = s
    }
    /// the plain prompt the field has (nil: the live words, or none yet)
    private var plainShown: String?

    /// The live words in the field's place (secondary, the part still being said quieter), or the prompt.
    private func livePlaceholder(_ prompt: String) {
        plainShown = nil
        let f = field.font ?? .systemFont(ofSize: 14)
        guard !(heard.committed + heard.pending).isEmpty else {
            field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.font: f, .foregroundColor: NSColor.placeholderTextColor])
            return
        }
        // the words are the note: in the text's own ink, only the piece still being said quieter (in the placeholder's
        // grey they read as a hint about what to type — a tester asked where their words were)
        let a = NSMutableAttributedString(string: heard.committed, attributes: [.font: f, .foregroundColor: NSColor.labelColor])
        a.append(NSAttributedString(string: heard.pending, attributes: [.font: f, .foregroundColor: NSColor.secondaryLabelColor]))
        field.placeholderAttributedString = a
    }

    /// What the bubble says now (r2). The glyph column says how the note is taken: the live level while it listens, a
    /// waveform once the mic stopped with words said (they wait for ↩ or Tab), the keyboard once the keyboard has the
    /// note (typed, or the words taken with Tab), mic.slash when it can't or doesn't listen (Edit Note: its play or mic
    /// button, the level while it records again). The placeholder says what to do — or, in grey, the words heard.
    /// The status slot holds state — the running time while it listens, "Saved" — and the keys only for the grey words
    /// ("Tab accept · type to replace": they are the one thing the keyboard does differently there). Other keys live on
    /// buttons and in tooltips (Done ↩, the bin's Esc, the undo's ⌘Z); the first few snaps teach Esc on the stage's pill
    /// (InkStage), and the list's keys under the list.
    private var lastSecond = -1
    private func refreshStatus() {
        let listening = voice?.running == true
        bars.isHidden = !listening
        var sym: String?
        var tint: NSColor = .tertiaryLabelColor
        switch mode {
        case .listen:
            if listening { sym = nil }
            else if accepted || typed { sym = "keyboard" }  // the keyboard has the note: the column never goes empty
            else if voiceKept { sym = "waveform" }           // said, the mic stopped: the words wait for ↩ or Tab
            else { sym = "mic.slash" }                       // it can't, or doesn't any more, listen
        case .edit:
            sym = nil                                        // (its play / mic button)
        case .recording:
            sym = "note.text"; tint = .secondaryLabelColor
        }
        icon.isHidden = listening || sym == nil
        icon.image = sym.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .regular)) }
        icon.contentTintColor = tint
        var line = ""
        let t = voice?.elapsed ?? 0
        lastSecond = listening ? Int(t) : -1
        switch mode {
        case .listen:
            chip?.set(place, maxWidth: min(200, (panel?.frame.width ?? 352) * 0.56))
            if accepted {
                // (the words taken with Tab, still to come: nothing to prompt for meanwhile)
                plainPlaceholder(wordsInField == nil && waitingWords ? "" : Loc.t("capture.note.placeholder_optional", table: "Capture"))
            } else if listening || voiceKept {
                livePlaceholder(Loc.t("capture.note.listening", table: "Capture"))
            } else if voiceBusy {
                plainPlaceholder(Loc.t("capture.note.ph_voice_busy", table: "Capture"))
            } else if micGone {
                plainPlaceholder(Loc.t("capture.note.ph_mic_gone", table: "Capture"))
            } else if !voiceDone {
                // it never listened: macOS's switch for Blurt is off, or the mic didn't start
                plainPlaceholder(Loc.t(NoteVoice.denied ? "capture.note.ph_mic_off" : "capture.note.ph_no_mic", table: "Capture"))
            } else {
                plainPlaceholder(Loc.t("capture.note.placeholder_optional", table: "Capture"))
            }
            if picking || pickingKind {
                line = ""
            } else if listening {
                line = fmt(t)
            } else if canCopyOut {
                line = Loc.t("capture.note.st_copy", table: "Capture")         // "↩ Save as card · ⌘↩ Copy and finish"
            }
        case .edit:
            chip?.set(place, maxWidth: min(200, (panel?.frame.width ?? 400) * 0.56))
            plainPlaceholder(Loc.t("capture.note.placeholder", table: "Capture"))
            // a re-record: the running time; once something was said, Tab ends it (kept) — Save ↩ keeps it too
            line = picking || pickingKind || !listening ? "" : Loc.t(speechStarted ? "capture.note.st_rerecord_tab" : "capture.note.st_rerecord",
                                                      table: "Capture", fmt(t))
        case .recording:
            let i = recordingShots.firstIndex(where: { $0 === shot }).map { $0 + 1 } ?? 1
            plainPlaceholder(Loc.t("capture.note.placeholder_shot", table: "Capture"))
            // the shot counter first: on a narrow bubble the hint's tail is what gets cut, not "2/2"
            line = (recordingShots.count > 1 ? "\(i)/\(recordingShots.count)  ·  " : "") + Loc.t("capture.note.paused", table: "Capture")
        }
        setCaret()
        // (the slot is pinned against the primary: right-aligned, set on the string itself — an attributed value
        // carries its own paragraph style, the field's `alignment` alone doesn't hold)
        statusLine = (line, NoteBubble.shortLine(line), mode == .recording ? .left : .right)
        status.attributedStringValue = NoteBubble.keyLine(line, alignment: statusLine.alignment)
        if status.frame.width > 0 { fitStatus() }
        // the prompt sizes the field too: a note opened over the last one's words kept their second line
        if panel != nil, let f = laidField, fieldHeight(f.width, max: f.cap) != f.height {
            laidField = nil
            DispatchQueue.main.async { [weak self] in if self?.panel != nil { self?.layout() } }
        }
    }

    /// The field as `layout` sized it.
    private var laidField: (width: CGFloat, cap: CGFloat, height: CGFloat)?

    /// The mic-off line went up once this run (the placeholder says it every time).
    static var saidMicDenied = false

    /// The footer's line as set (refreshStatus), with its keys-only form for a narrow slot.
    private var statusLine: (full: String, short: String?, alignment: NSTextAlignment) = ("", nil, .right)

    /// The line in the slot it has: whole, else its keys alone ("Tab accept", "↩ Save · ⌘↩ Copy") — the default
    /// bubble's slot between the type chip and Done was narrower than either line, so the keys never showed — else
    /// hidden.
    private func fitStatus() {
        let room = status.frame.width
        let fits = { (a: NSAttributedString) in ceil(a.size().width) + 4 <= room }
        let full = NoteBubble.keyLine(statusLine.full, alignment: statusLine.alignment)
        if fits(full) || statusLine.full.isEmpty {
            status.attributedStringValue = full
            status.isHidden = !fits(full)
            return
        }
        if let s = statusLine.short {
            let short = NoteBubble.keyLine(s, alignment: statusLine.alignment)
            if fits(short) { status.attributedStringValue = short; status.isHidden = false; return }
        }
        status.isHidden = true
    }

    /// The keys-only form of a footer line (nil: it has none).
    static func shortLine(_ line: String) -> String? {
        let pairs = [("capture.note.st_copy", "capture.note.st_copy_short")]
        return pairs.first { Loc.t($0.0, table: "Capture") == line }.map { Loc.t($0.1, table: "Capture") }
    }

    /// The footer line, the way macOS menus set their keys: the keys (⏎ ↩ ⌘Z ↑↓ Esc …) in medium, the words regular,
    /// both secondary (a key hint is text that must be read: never tertiary), times in tabular figures.
    static func keyLine(_ s: String, alignment: NSTextAlignment = .natural) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let ps = NSMutableParagraphStyle()
        ps.alignment = alignment
        ps.lineBreakMode = .byTruncatingTail
        let a = NSMutableAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: ps])
        let keys = ["⌘Z", "⌘↩", "↑↓", "⏎", "↩", "Esc", "Tab", "⇧", "⌥", "⌘←", "⌘→"]
        let ns = s as NSString
        for k in keys {
            var r = ns.range(of: k)
            while r.location != NSNotFound {
                a.addAttribute(.font, value: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), range: r)
                let from = r.location + r.length
                r = ns.range(of: k, range: NSRange(location: from, length: ns.length - from))
            }
        }
        return a
    }

    private func fmt(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    /// Where this snap goes, by the name its list uses (one name for one choice): the project, or Unassigned — the
    /// list's row and the chip's tooltip say what that means (it stays as a card until a project is picked). The
    /// current project's folder is gone (MissingFolder): its name and "folder not found" (it stays a card meanwhile).
    private var place: ProjectChip.Place {
        guard let pid = placeID, let p = ProjectStore.shared.project(id: pid) else {
            if let m = ProjectStore.shared.missingCurrent { return .missing(m.name) }
            return .unassigned
        }
        return .project(p)
    }

    /// Where it goes: the capture's project — in Edit Note, the place picked in its list (it moves on Save).
    private var placeID: String? { mode == .edit && editPicked ? editProject : shot?.project }
    /// Edit Note: a place was picked in the chip's list (nil = Unassigned); applied when the edit is saved
    private var editPicked = false
    private var editProject: String?

    /// The pointer came onto the bubble or left it: the hover tools fade in or out (0.12 s).
    private func hover(_ on: Bool) {
        guard hovering != on, isOpen else { return }
        hovering = on
        if on, passive, let p = panel {
            // the pointer came onto a note offered after a drop: now it takes the typing (and gives it back on close)
            passive = false
            snapper.rememberFrontApp()
            if !NoteBubble.testNoKey { p.makeKey() }
            focusField()
        }
        let quiet = hoverTools
        if on { quiet.forEach { $0.alphaValue = 0 } }
        layout()
        NSAnimationContext.runAnimationGroup { c in
            c.duration = reduceMotion ? 0 : 0.12
            quiet.forEach { $0.animator().alphaValue = 1 }
        }
    }

    private func tick() {
        bars.decay()
        if let v = voice, v.running, Int(v.elapsed) != lastSecond { refreshStatus() }      // the running time
        // the pen held still on the picture is still drawing: the no-speech stop waits for it
        if ink.isDrawing { voice?.activity(grace: NoteBubble.inkGrace) }
        // follow the card if the cards re-lay out (another capture arrived, a neighbour was removed); docked, it stays
        if let p = panel, p.isVisible, mode != .recording, !staged { position() }
    }

    // MARK: input — the keys are BlurtCore NoteKeys (state × key → action)

    /// The bubble's state as NoteKeys reads it.
    private var keyState: NoteKeys.State {
        let listening = voice?.running == true
        let heardAny = !(heard.committed + heard.pending).isEmpty
        var v: NoteKeys.Voice = .none
        switch mode {
        case .listen where !accepted:
            if listening { v = speechStarted || heardAny ? .words : .listening } else if voiceKept { v = .words }
        case .edit where listening:
            v = speechStarted ? .words : .listening
        default:
            break
        }
        // the words taken with Tab, untouched, are not typing
        let typedPart = (accepted || wordsInField != nil) && !typed ? "" : field.stringValue
        return NoteKeys.State(mode: mode == .listen ? .fresh : mode == .edit ? .edit : .recording, voice: v, typed: typedPart,
                              composing: (field.currentEditor() as? NSTextView)?.hasMarkedText() == true, picking: picking,
                              pickingKind: pickingKind, filing: filing, canCopy: canCopyOut,
                              hasText: !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, wordsSeen: wordsOnScreen)
    }

    /// The words said so far (some of them) stand in the empty field's place.
    private var wordsOnScreen: Bool { mode == .listen && !accepted && !(heard.committed + heard.pending).isEmpty && field.stringValue.isEmpty }

    /// Something is about to put text into the field, or to work on what is there: the words heard become its text first,
    /// as Tab takes them, so it lands after them. True when they just did.
    private func wordsFirst(_ s: NoteKeys.Stroke) -> Bool {
        guard isOpen, keyState.takesWords(before: s) else { return false }
        takeWords(via: "typing")
        return true
    }

    /// Does what NoteKeys decided; false when the key isn't the bubble's (it goes on to the field, the IME, the list).
    @discardableResult
    private func perform(_ a: NoteKeys.Action, key k: NoteKeys.Key) -> Bool {
        guard isOpen, a != .pass else { return false }
        emit(["event": "note_key", "n": shot?.n ?? 0, "key": "\(k)", "action": "\(a)"])
        switch a {
        case .pass, .ignore: break
        case .commit: commit()
        case .copyAndFinish: copyAndFinish()
        case .newLine: lineBreak()
        case .takeWords(let newLine):
            takeWords()
            if newLine { lineBreak() }
        case .openPlaces: openPick()
        case .closePlaces: closePick()
        case .clearText: clearText()
        case .close: cancel()
        case .typedNote: stopListening(via: "typing")
        case .joinWords: takeWords(via: "typing")
        case .setKind(let kind): setKind(kind, via: "key")
        case .moveKind(let d): kindPick.select(kindPick.selected + d)
        case .pickKind: kindPick.pick()
        case .closeKinds: closeKinds()
        }
        return true
    }

    /// the bubble follows an undone change once the undo is over (one turn of the run loop)
    private var afterUndo = false

    /// Nothing is set on the field while its own ⌘Z / ⇧⌘Z runs: a placeholder set in a field the undo just emptied starts its
    /// editing again, which drops the undo steps and forgets that one is running. AppKit then puts each step's opposite back on
    /// the pile it is taking from, and that ⌘Z never ends (2026-11-15, 2026-12-10: docs/design/snap-and-live.md).
    func controlTextDidChange(_ n: Notification) {
        if let um = (field.currentEditor() as? NSTextView)?.undoManager, um.isUndoing || um.isRedoing {
            guard !afterUndo else { return }
            afterUndo = true
            let g = generation
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.afterUndo = false
                if self.isOpen, self.generation == g { self.textChanged() }
            }
            return
        }
        textChanged()
    }

    private func textChanged() {
        let marked = (field.currentEditor() as? NSTextView).flatMap { $0.hasMarkedText() ? $0.markedRange() : nil }
        if marked == nil, let said = lateWords { lateWords = nil; wordsIn(said) }
        let committed = NoteTyping.committed(field.stringValue, marked: marked)
        var now = NoteTyping.typed(field.stringValue, marked: marked)
        // the words taken with Tab, in the field: only a change to them is typing (an edit of the words)
        if let w = wordsInField, CardNote.clean(committed) == w { now = false }
        // before anything was said, typing makes a typed note; text that got in beside words heard (an input method that
        // began before they were said) has them put in before it
        // (one still composing after what it committed: decided when it is done)
        if now, !typed, !accepted, marked != nil { now = false }
        if now && !typed { perform(NoteKeys.action(.typing, keyState), key: .typing) }
        // typing goes on into the note: the type list steps away
        if pickingKind, marked == nil { closeKinds() }
        // the words heard, all deleted: the note is empty and stays so (showing them again put back what the user had
        // just taken out)
        if accepted, wordsInField != nil, marked == nil, committed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            erased = true
            heard = ("", "")
            wordsInField = nil
            takenRaw = nil
            waitingWords = false
            emit(["event": "note_words_erased", "n": shot?.n ?? 0])
        }
        if field.stringValue != (wordsInField ?? "") { inkUndoFirst = false; inkRedoFirst = false }
        typed = now
        refreshStatus()
        layout()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        // (the keys the panel didn't take first — an IME passing one on, ⌃↩ / ⌥↩ — and the scripted checks' keys)
        let k: NoteKeys.Key
        switch sel {
        case #selector(NSResponder.insertNewline(_:)): k = .returnKey
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): k = .shiftReturn
        case #selector(NSResponder.insertTab(_:)): k = .tab
        case #selector(NSResponder.cancelOperation(_:)): k = .escape
        default: return false
        }
        return perform(NoteKeys.action(k, keyState), key: k)
    }

    private func key(_ e: NSEvent) -> Bool {
        // a text box on the picture (Edit Note's) has the keys while it is typed in: its ↩ / Esc end it
        if ink.isEditingText { return false }
        // ↩ ⇧↩ ⌘↩ Tab Esc: NoteKeys (an IME composition and the open place list keep their own)
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        // ⌘ and a tool's letter (BlurtCore InkPick; bare letters always type the note)
        if let t = NoteBubble.toolKey(e), ink.editable, !picking, (ink.window as? NSPanel)?.isVisible == true {
            ink.pick = t
            return true
        }
        var k: NoteKeys.Key?
        switch Int(e.keyCode) {
        case kVK_Escape: k = .escape
        case kVK_Return, kVK_ANSI_KeypadEnter: k = mods.isEmpty ? .returnKey : mods == .shift ? .shiftReturn : mods == .command ? .commandReturn : nil
        case kVK_Tab: k = mods.isEmpty ? .tab : nil
        case kVK_UpArrow: k = mods.isEmpty ? .up : nil
        case kVK_DownArrow: k = mods.isEmpty ? .down : nil
        default: if let d = NoteBubble.commandDigit(e) { k = .command(d) }
        }
        if let k = k, NoteKeys.action(k, keyState) != .pass { return perform(NoteKeys.action(k, keyState), key: k) }
        if picking { return false }
        // the words heard look like the note, so the keyboard goes on from them: a key that types or edits takes them
        // first, as Tab — before the input method or the menu has it. (⌘Z never: it takes back a stroke, and the mic stays on.)
        _ = wordsFirst(NoteBubble.stroke(e))
        // ⌘Z: the last stroke goes when drawing was the last thing done (or there is no text to undo)
        if e.modifierFlags.contains(.command), !e.modifierFlags.contains(.shift), e.charactersIgnoringModifiers == "z",
           !ink.marks.isEmpty, inkUndoFirst || field.stringValue.isEmpty {
            undoInk(); return true
        }
        // ⇧⌘Z: the mark undone last comes back, while undoing marks was the last thing done (else the menu's Redo)
        if mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "z", ink.canRedo,
           inkRedoFirst || field.stringValue.isEmpty {
            if ink.redo() { inkUndoFirst = true; layout() }
            return true
        }
        if mode == .recording, e.modifierFlags.contains(.command) {
            if e.keyCode == UInt16(kVK_LeftArrow) { step(-1); return true }
            if e.keyCode == UInt16(kVK_RightArrow) { step(1); return true }
        }
        return false
    }

    /// Tab over the grey words: they go into the field (label colour, the caret at their end), listening stops and the
    /// keyboard has the note — the stream's final words replace them while they are untouched (wordsIn). Edit Note: the
    /// re-record ends, kept (its words replace the note's on Save).
    private func takeWords(via: String = "tab") {
        let live = CardNote.clean(heard.committed + heard.pending)
        if mode == .listen { accepted = true }
        stopListening(via: via)
        // (the final words may be in already)
        if mode == .listen, takenRaw == nil, let w = live { putWords(w) }
        emit(["event": "note_take_words", "n": shot?.n ?? 0, "chars": live?.count ?? 0, "waiting": waitingWords])
        refreshStatus()
        layout()
    }

    /// A line break at the caret (the field is multi-line).
    private func lineBreak() {
        guard let tv = field.currentEditor() as? NSTextView else { return }
        tv.insertText("\n", replacementRange: tv.selectedRange())
    }

    /// Esc's first step (BlurtCore NoteEsc): the typed text goes — the words taken with Tab stay, and over grey words
    /// they show again — and the bubble stays; the next Esc discards the shot, with Undo.
    private func clearText() {
        field.stringValue = takenRaw ?? ""
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
        typed = false
        emit(["event": "note_esc", "n": shot?.n ?? 0, "action": "clear_text"])
        refreshStatus()
        layout()
    }

    private func inkChanged() {
        refreshStatus()                         // (⌘Z is named once there is ink)
        layout()
    }

    private func undoInk() {
        guard ink.undo() else { return }
        inkRedoFirst = true
        if ink.marks.isEmpty { inkUndoFirst = false }
        layout()
    }
    /// ⇧⌘Z redoes a mark: the last ⌘Z took one back (and nothing was typed since)
    private var inkRedoFirst = false

    /// A text box on the picture ended: the note's field has the keys again.
    private func textEnded() {
        guard isOpen else { return }
        if staged { InkStage.shared.textEnded() }
        if let p = panel, !NoteBubble.testNoKey, !passive { p.makeKey() }
        focusField()
    }

    /// ⌘ and a tool's letter, nothing else held (BlurtCore InkPick.forCommandKey).
    static func toolKey(_ e: NSEvent) -> InkPick? {
        guard e.type == .keyDown else { return nil }
        let f = e.modifierFlags
        return InkPick.forCommandKey(e.charactersIgnoringModifiers, command: f.contains(.command), shift: f.contains(.shift),
                                     option: f.contains(.option), control: f.contains(.control))
    }

    // MARK: the chip: where it goes

    @objc private func doneClicked() { commit() }

    private func togglePick() { picking ? closePick() : openPick() }

    private func openPick() {
        guard filing, mode != .recording, let s = shot, !picking else { return }
        if pickingKind { closeKinds() }
        picking = true
        pick.current = placeID
        pick.showsKeys = firstTimes             // its keys, the first few times (as the pen hint)
        pick.filter.stringValue = ""
        pick.reload()
        pick.select(pick.currentIndex)          // the cursor opens on where it goes now: the wash and the check agree
        refreshStatus()
        layout()
        // the list unfolds from the chip (0.15 s): it comes from what was clicked
        if !reduceMotion {
            pick.alphaValue = 0
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.15; pick.animator().alphaValue = 1 }
        }
        panel?.makeFirstResponder(pick.filter)
        (pick.filter.currentEditor() as? NSTextView)?.insertionPointColor = BrandColor.ink
        emit(["event": "note_chip", "open": true, "n": s.n, "rows": pick.rows.map { $0?.id ?? "inbox" }])
    }

    private func closePick() {
        guard picking else { return }
        picking = false
        refreshStatus()
        layout()
        focusField()
        emit(["event": "note_chip", "open": false, "n": shot?.n ?? 0])
    }

    // MARK: the type chip: what it is

    /// What a key press does to the note's text (BlurtCore NoteKeys.stroke).
    static func stroke(_ e: NSEvent) -> NoteKeys.Stroke {
        NoteKeys.stroke(e.charactersIgnoringModifiers, command: e.modifierFlags.contains(.command), control: e.modifierFlags.contains(.control))
    }

    /// ⌘-digit, ⌘Z, or a ⌘ key that works on text: the panel answers these in performKeyEquivalent, before the main menu.
    static func claimsBeforeTheMenu(_ e: NSEvent) -> Bool {
        if commandDigit(e) != nil { return true }
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods.contains(.command), stroke(e) != .other { return true }
        // the markup's ⌘-letters, ⌘↩ (copy and done), ⇧⌘Z (a mark's redo): the bubble's first — it hands back what isn't
        // its own (no picture to mark, no mark to redo), and the menu has them then
        if toolKey(e) != nil { return true }
        if mods == .command, e.keyCode == UInt16(kVK_Return) || e.keyCode == UInt16(kVK_ANSI_KeypadEnter) { return true }
        if mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "z" { return true }
        return NoteKeys.takesCommandZBeforeTheMenu(shift: mods.contains(.shift),
                                                    charactersIgnoringModifiers: e.charactersIgnoringModifiers)
            && mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control)
    }

    /// ⌘ and a digit, the top row or the keypad, nothing else held: the digit (0–9); nil for any other key.
    static func commandDigit(_ e: NSEvent) -> Int? {
        guard e.type == .keyDown, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return nil }
        let top = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        let pad = [kVK_ANSI_Keypad0, kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4, kVK_ANSI_Keypad5,
                   kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]
        return top.firstIndex(of: Int(e.keyCode)) ?? pad.firstIndex(of: Int(e.keyCode))
    }

    private func toggleKinds() { pickingKind ? closeKinds() : openKinds() }

    /// The type list under the footer; the note's field keeps the keyboard (↑↓ ↩ Esc come here through NoteKeys).
    private func openKinds() {
        guard filing, let s = shot, !pickingKind else { return }
        if picking { closePick() }
        pickingKind = true
        kindPick.current = chosenKind
        kindPick.reload()
        kindPick.select(kindPick.currentIndex)  // the cursor opens on the type it has now ("Not set" when none)
        refreshStatus()
        layout()
        if !reduceMotion {
            kindPick.alphaValue = 0
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.15; kindPick.animator().alphaValue = 1 }
        }
        emit(["event": "note_kind_list", "open": true, "n": s.n])
    }

    private func closeKinds() {
        guard pickingKind else { return }
        pickingKind = false
        refreshStatus()
        layout()
        emit(["event": "note_kind_list", "open": false, "n": shot?.n ?? 0])
    }

    /// ⌘1–⌘4 / ⌘0, or a row of the list: the chip says it at once; the shot takes it when the note is saved.
    private func setKind(_ k: NoteKind?, via: String) {
        guard filing, let s = shot else { return }
        chosenKind = k
        kindChip.set(k)
        if pickingKind { closeKinds() }
        emit(["event": "note_kind", "n": s.n, "kind": k?.rawValue ?? NSNull(), "via": via])
        layout()
    }

    private func picked(_ p: Project?) {
        guard let s = shot else { return }
        // Edit Note: the card moves when the edit is saved (Esc leaves it where it was)
        if mode == .edit {
            editPicked = true
            editProject = p?.id
            emit(["event": "note_pick_edit", "n": s.n, "project": p?.id ?? NSNull()])
            closePick()
            return refreshStatus()
        }
        // a project whose folder can't be found takes nothing: the capture stays a card (what the island's line says,
        // with Locate…) — in place, said once the note settles (the island can't show it under the note)
        if let p = p, !p.exists {
            if s.project != nil { snapper.retarget(s, to: nil) }
            closePick()
            if staged { snapper.warnWhenSettled(s, missing: p) } else { MissingFolder.warn(p) }
            emit(["event": "note_pick_missing", "n": s.n, "project": p.id, "deferred": staged])
            return refreshStatus()
        }
        if s.project != p?.id { snapper.retarget(s, to: p?.id) }
        closePick()
        refreshStatus()
    }

    private func step(_ d: Int) {
        guard mode == .recording, let s = shot, let i = recordingShots.firstIndex(where: { $0 === s }) else { return }
        saveText(s)
        let j = (i + d + recordingShots.count) % recordingShots.count
        shot = recordingShots[j]
        load(recordingShots[j])
    }

    /// shots/NNN.wav — where a capture's voice note lives (a kept re-record ends up there too).
    private func canonicalVoice(_ s: Shot) -> String { s.voice ?? "shots/\(ShotBatch.name(s.n)).wav" }
    /// this edit's re-record (shots/NNN.retake.wav)
    private var retakeURL: URL? {
        guard mode == .edit, let s = shot, let rel = takeRel else { return nil }
        return s.batch?.dir.appendingPathComponent(rel)
    }
    /// What the play button plays: a kept re-record (what saving keeps), else the note as it is.
    private var playURL: URL? { retakeKept ? retakeURL : shot?.voiceURL }

    private func play() {
        guard let u = playURL else { return }
        player = try? AVAudioPlayer(contentsOf: u)
        player?.play()
    }

    // MARK: tests (BLURT_TEST_COMMANDS: SnapApp's "notetype" / "notekey" / "noteheard" / "noteink" / "notestall" / "notestate")

    /// BLURT_TEST_NOTE_KEEP_KEY=1 (test commands only): losing the key doesn't save the bubble.
    static let testIgnoresResign: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["BLURT_TEST_COMMANDS"] == "1" && env["BLURT_TEST_NOTE_KEEP_KEY"] == "1"
    }()

    /// BLURT_TEST_NOTE_NO_KEY=1 (test commands only): the bubble never takes the keyboard — scripted checks on a Mac
    /// someone is using never catch their typing (the test commands type and press keys through the panel itself).
    static let testNoKey: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["BLURT_TEST_COMMANDS"] == "1" && env["BLURT_TEST_NOTE_NO_KEY"] == "1"
    }()

    /// Typing into the field, as the field editor would.
    func testType(_ text: String) {
        guard isOpen else { return }
        if let ed = field.currentEditor() as? NSTextView { ed.insertText(text, replacementRange: ed.selectedRange()) } else { field.stringValue += text }
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    /// Emptying the field (⌘A ⌫), as the field editor would.
    func testClear() {
        guard isOpen else { return }
        if let ed = field.currentEditor() as? NSTextView { ed.selectAll(nil); ed.deleteBackward(nil) } else { field.stringValue = "" }
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    /// A real key event through the bubble's panel — `esc` | `return` | `shift-return` | `tab` | `up` | `down` | `cmd-0`…`cmd-9`:
    /// the same path a key press takes.
    func testKey(_ name: String) {
        guard let p = panel, isOpen else { return }
        let (code, chars, mods): (Int, String, NSEvent.ModifierFlags) = {
            if name.hasPrefix("cmd-"), let d = Int(name.dropFirst(4)), (0...9).contains(d) {
                let top = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
                return (top[d], "\(d)", [.command])
            }
            // cmd-return (⌘↩) · cmd-shift-z (⇧⌘Z) · cmd-L, cmd-T… (a tool's letter)
            if name == "cmd-return" { return (kVK_Return, "\r", [.command]) }
            if name == "cmd-shift-z" { return (kVK_ANSI_Z, "Z", [.command, .shift]) }
            if name.hasPrefix("cmd-"), name.count == 5, let c = name.last?.lowercased() {
                let codes: [String: Int] = ["p": kVK_ANSI_P, "r": kVK_ANSI_R, "o": kVK_ANSI_O, "l": kVK_ANSI_L, "t": kVK_ANSI_T,
                                            "m": kVK_ANSI_M, "a": kVK_ANSI_A]
                return (codes[c] ?? kVK_ANSI_P, c, [.command])
            }
            switch name {
            case "esc": return (kVK_Escape, "\u{1B}", [])
            case "tab": return (kVK_Tab, "\t", [])
            case "shift-return": return (kVK_Return, "\r", [.shift])
            case "up": return (kVK_UpArrow, "\u{F700}", [])
            case "down": return (kVK_DownArrow, "\u{F701}", [])
            default: return (kVK_Return, "\r", [])
            }
        }()
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: p.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: UInt16(code)) else { return }
        // (as NSApp does: a ⌘ key is a key equivalent first — the panel's, before the main menu's ⌘1–⌘4)
        if mods.contains(.command), p.performKeyEquivalent(with: e) { return }
        p.sendEvent(e)
    }

    /// The type chip: `open` | `close` | `click` (the chip itself) | `row N` (a click on row N: 0–3 the kinds, 4 not set)
    /// | `hover` | `unhover` — then its state ("note_kind_state").
    func testKind(_ arg: String) {
        let a = arg.split(separator: " ").map(String.init)
        switch a.first ?? "" {
        case "open": openKinds()
        case "close": closeKinds()
        case "click": kindChip?.performClick(nil)
        case "row": if pickingKind, let i = a.count > 1 ? Int(a[1]) : nil { kindPick.pick(i) }
        case "hover": kindChip?.testHover(true)
        case "unhover": kindChip?.testHover(false)
        default: break
        }
        emit(["event": "note_kind_state", "open": pickingKind, "kind": chosenKind?.rawValue ?? NSNull(), "selected": kindPick.selected,
              "chip": kindChip?.label ?? "", "shot_kind": shot?.itemKind?.rawValue ?? NSNull()])
    }

    /// The words heard so far while it listens (test commands only): as the live stream shows them, grey in the
    /// field's place — `noteheard TEXT` (a "|" splits the final part from the part still being said).
    func testHeard(_ text: String) {
        guard isOpen, mode == .listen, voice?.running == true else { return }
        let parts = text.components(separatedBy: "|")
        heard = (parts[0], parts.count > 1 ? parts[1] : "")
        speechStarted = true
        refreshStatus()
        layout()
    }

    /// A click into the note's field through the panel (down, with its up queued first so the field editor's tracking
    /// loop ends at once): the same path a click takes — after the last word, where a fix usually starts.
    func testClickField() {
        guard let p = panel, isOpen else { return }
        let at = bg.convert(NSPoint(x: field.frame.maxX - 3, y: field.frame.maxY - 9), to: nil)
        func ev(_ t: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: t, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0)
        }
        guard let down = ev(.leftMouseDown), let up = ev(.leftMouseUp) else { return }
        p.postEvent(up, atStart: false)
        p.sendEvent(down)
    }

    /// A stroke on the picture through the pen's own mouse handlers — the frozen picture's in place, else the bubble's:
    /// `down` | `move` | `up` (normalised x,y), with `mods` held ("shift", "option").
    func testInk(_ phase: String, x: Double, y: Double, mods: NSEvent.ModifierFlags = []) {
        let c = ink
        guard isOpen, let w = c.window, c.editable else { return }
        let local = NSPoint(x: c.bounds.width * x, y: c.bounds.height * y)
        let inWin = c.convert(local, to: nil)
        let type: NSEvent.EventType = phase == "down" ? .leftMouseDown : phase == "up" ? .leftMouseUp : .leftMouseDragged
        guard let e = NSEvent.mouseEvent(with: type, location: inWin, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        switch phase {
        case "down": c.mouseDown(with: e)
        case "up": c.mouseUp(with: e)
        default: c.mouseDragged(with: e)
        }
    }

    /// The markup tools (test commands only): `tool NAME` / `color NAME` / `undo` / `copy` — a click on the strip's control
    /// (in place) or, without a strip (Edit Note), the same choice; `text X,Y TEXT` — a text box there, typed, ↩;
    /// `textopen X,Y TEXT` — the same left open (being typed); `redo` — ⇧⌘Z. Then the stage's state ("stage_state").
    func testTool(_ arg: String) {
        guard isOpen else { return }
        let a = arg.split(separator: " ", maxSplits: 2).map(String.init)
        let what = a.first ?? ""
        switch what {
        case "tool", "color", "undo", "copy":
            if staged { InkStage.shared.strip.testClick(what, a.count > 1 ? a[1] : "") }
            else if what == "tool", let t = InkPick(rawValue: a.count > 1 ? a[1] : "") { ink.pick = t }
            else if what == "color", let c = InkColor(rawValue: a.count > 1 ? a[1] : "") { ink.color = c }
            else if what == "undo" { undoInk() }
        case "text", "textopen":
            let xy = (a.count > 1 ? a[1] : "0.5,0.5").split(separator: ",").compactMap { Double($0) }
            ink.pick = .text
            ink.testText(at: CGPoint(x: xy.first ?? 0.5, y: xy.count > 1 ? xy[1] : 0.5), a.count > 2 ? a[2] : "", end: what == "text")
        case "redo": testKey("cmd-shift-z")
        default: break
        }
        emit(["event": "stage_state"].merging(InkStage.shared.testState) { $1 }.merging(["note_status": status.stringValue,
              "first_responder": "\(type(of: panel?.firstResponder as Any))"]) { $1 })
    }

    /// A click on the undo button by the bin (in place), when it shows.
    func testUndoButton() {
        guard isOpen, let b = undoBtn, !b.isHidden else { emit(["event": "note_undo_button", "shown": false]); return }
        b.performClick(nil)
        emit(["event": "note_undo_button", "shown": true, "strokes": ink.strokes.count])
    }

    /// ⌘Z as the key press arrives; `redo`: ⇧⌘Z of the typing.
    func testUndo(redo: Bool = false) {
        guard let p = panel, isOpen,
              let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: p.windowNumber, context: nil, characters: "z", charactersIgnoringModifiers: "z",
                                       isARepeat: false, keyCode: UInt16(kVK_ANSI_Z)) else { return }
        // a real ⌘Z is a key equivalent first: the bubble's (a stroke), else the Edit menu's Undo, which goes to the key
        // window's text — here to the field's editor directly, as a test may keep the keyboard from the bubble
        if !redo, NoteBubble.claimsBeforeTheMenu(e), key(e) { return }
        let um = (field.currentEditor() as? NSTextView)?.undoManager
        let could = (redo ? um?.canRedo : um?.canUndo) ?? false
        let t0 = CACurrentMediaTime()
        // AppKit tells the field about an undone change through the key window's text, or the text's layout manager: a test's
        // bubble isn't key, so the layout manager it is (without it the undo would go by unheard, unlike a person's)
        _ = (field.currentEditor() as? NSTextView)?.layoutManager
        if could { redo ? um?.redo() : um?.undo() }
        emit(["event": redo ? "note_redone" : "note_undone", "could": could, "text": field.stringValue, "ms": Int((CACurrentMediaTime() - t0) * 1000)])
    }

    /// The chip: `open` | `close` | `type TEXT` (into its filter) | `down` | `up` | `return` | `pick ID|inbox`.
    func testChip(_ arg: String) {
        let a = arg.split(separator: " ", maxSplits: 1).map(String.init)
        switch a.first ?? "" {
        case "open": openPick()
        case "close": closePick()
        case "type":
            // through the field editor, as keys arrive: a caret after the letters, never a selection over them
            let q = a.count > 1 ? a[1] : ""
            if let ed = pick.filter.currentEditor() as? NSTextView {
                ed.selectAll(nil); ed.insertText(q, replacementRange: ed.selectedRange())
            } else { pick.filter.stringValue = q }
            pick.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: pick.filter))
        case "hover": chip.testHover(true)
        case "unhover": chip.testHover(false)
        case "down": _ = pick.control(pick.filter, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveDown(_:)))
        case "up": _ = pick.control(pick.filter, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveUp(_:)))
        case "return": pick.pick()
        case "pick":
            let id = a.count > 1 ? a[1] : "inbox"         // inbox (or the older "card"): Unassigned
            picked(id == "inbox" || id == "card" ? nil : ProjectStore.shared.project(id: id))
        default: break
        }
        emit(["event": "note_chip_state", "open": picking, "rows": pick.rows.map { $0?.id ?? "inbox" }, "selected": pick.selected,
              "chip": chip?.title ?? "", "project": shot?.project ?? NSNull()])
    }

    /// The pointer on the bubble or off it, as its tracking area tells (the hover tools show).
    func testHover(_ on: Bool) {
        hover(on)
        emit(["event": "note_hover", "on": hovering, "discard": !(discardBtn?.isHidden ?? true), "undo": !(undoBtn?.isHidden ?? true),
              "tools": hoverTools.filter { !$0.isHidden }.map { $0.toolTip ?? "" }])
    }

    /// The bubble's microphone states, for the shots of each (test commands only): `busy` (a ⌥V voice note has the
    /// mic), `gone` (it went before anything was said), `off` (it never started) — as their own paths leave them.
    func testMic(_ what: String) {
        guard isOpen, mode == .listen else { return }
        voice?.stop(keep: false)
        voice = nil
        dropStream()
        switch what {
        case "busy": voiceBusy = true
        case "gone": micGone = true; voiceDone = true
        default: voiceDone = false
        }
        refreshStatus()
        layout()
        emit(["event": "note_mic", "state": what, "placeholder": field.placeholderAttributedString?.string ?? field.placeholderString ?? ""])
    }

    /// The mic stopped after speech and the final words came in (test commands only): grey, waiting for ↩ or Tab — or,
    /// taken with Tab already, in the field — as wordsIn shows them.
    func testWords(_ said: String) {
        guard isOpen, mode == .listen else { return }
        voice?.stop(keep: true)
        voice = nil
        voiceKept = true
        speechStarted = true
        voiceDone = true
        dropStream()
        shot?.said = CardNote.clean(said)          // (as Snapper.fetchWords leaves it)
        wordsIn(said)
    }

    /// The microphone stops delivering mid-note (a headset gone): the watchdog ends the note.
    func testStall() { voice?.testStall() }

    /// What the bubble shows now (scripted checks).
    var testState: [String: Any] {
        ["open": isOpen, "visible": panel?.isVisible == true, "alpha": Double(panel?.alphaValue ?? 0), "mode": "\(mode)",
         "field": field.stringValue, "placeholder": field.placeholderAttributedString?.string ?? field.placeholderString ?? "",
         "status": status.stringValue, "listening": isListening, "typed": typed, "words_in_field": wordsInField ?? NSNull(),
         "voice_busy": voiceBusy, "strokes": ink.strokes.count, "drawing": ink.isDrawing, "generation": generation,
         "in_place": staged, "dock": dockSide?.rawValue ?? NSNull(), "chip": chip?.isHidden == false ? chip.title : "", "picking": picking,
         "filing": filing, "undo_button": undoBtn.map { !$0.isHidden } ?? false,
         "project": shot?.project ?? NSNull(), "kind": chosenKind?.rawValue ?? NSNull(), "picking_kind": pickingKind,
         "kind_chip": kindChip?.isHidden == false ? kindChip.label : "", "frame": panel.map { [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height] } ?? [],
         "voice_done": voiceDone, "waiting_words": waitingWords, "voice_kept": voiceKept, "taken": accepted,
         "heard": heard.committed + heard.pending, "keys": "\(keyState.voice)", "mic_gone": micGone,
         "recording_paused": island.rec.map { $0.isPaused as Any } ?? NSNull(), "resume_on_close": recordingResume as Any? ?? NSNull()]
    }

    // MARK: close

    /// Save what's there (↩, Done, ⌥A again, a click outside the picture, another app taking over) — the grey words as
    /// they are. A spoken note shows "Saved" for a moment; a typed one (or the words taken with Tab) just goes.
    func commit() { if isOpen { close(save: true, flash: voice?.running == true || (voiceKept && !accepted && !typed)) } }

    /// Blurt is quitting: saved now, no "Saved" moment.
    func commitNow() { if isOpen { close(save: true, flash: false) } }

    /// ⌘↩ (NoteKeys .copyAndFinish, the strip's copy button): saved as ↩ saves it, then onto the clipboard and done —
    /// no card under the notch (Snapper.copyAndDone: History has it).
    private var copyOut = false
    private var canCopyOut: Bool { staged && mode == .listen && shot?.batch?.inRecording == false }
    func copyAndFinish() {
        guard isOpen, canCopyOut else { return }
        copyOut = true
        close(save: true, flash: false)
    }

    /// Esc on a shot with nothing typed, the bin: a fresh shot is discarded (with Undo); an edit puts things back.
    func cancel() { if isOpen { close(save: false, flash: false) } }

    private func saveText(_ s: Shot) {
        let t = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        s.text = t.isEmpty ? nil : t
        s.itemKind = chosenKind
        s.batch?.save(s)
    }

    private func close(save: Bool, flash: Bool) {
        guard let s = shot else { return }
        showWork?.cancel()
        resignWork?.cancel()
        ticker?.invalidate()
        player?.stop()
        ink.flush()                             // a stroke still being drawn is part of the note
        if picking { picking = false; pick.isHidden = true }
        if pickingKind { pickingKind = false; kindPick.isHidden = true }
        // the type goes with the note: saved (or kept with a discarded snap, for its Undo); Esc on an edit or a
        // recording's note leaves it as it was
        if save || (!save && mode == .listen) { s.itemKind = chosenKind }
        // (the chip beside it already says where it goes)
        let savedLine = Loc.t("capture.note.saved", table: "Capture")
        // Esc on a fresh shot discards it; what was said, typed and drawn goes with it, and comes back with Undo
        let discard = !save && mode == .listen
        let rel = takeRel ?? canonicalVoice(s)
        // a typed note, or the words heard all deleted (a fresh shot only: in an edit the text was there before the
        // re-record; the words taken with Tab are not typing)
        let hadTyping = erased || mode == .listen && !accepted && wordsInField == nil && typed
            && !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let v = voice {
            // kept: something was said (words seen count), and not deleted again
            let said = speechStarted || !(heard.committed + heard.pending).isEmpty
            let keep = (save || discard) && said && !hadTyping
            emit(["event": "note_voice_close", "n": s.n, "kept": keep, "speech": (v.speechSeconds * 100).rounded() / 100, "typed": hadTyping])
            v.stop(keep: keep)                  // (an edit's retake: not kept = only the retake goes)
            if mode == .edit {
                if keep { retakeKept = true; retakeSeconds = v.elapsed }
            } else if keep {
                s.voice = rel
                s.said = nil
                if let st = stream { snapper.attach(st, to: s) }    // its words are mostly in already
                stream = nil
            } else if s.voice == rel { s.voice = nil; s.said = nil }
            voice = nil
        } else if voiceKept, hadTyping, save || discard {
            // the mic had stopped (typing over the words stopped it, or it ended by itself), and the note was typed:
            // the text replaces the words, the recording goes
            if let u = s.voiceURL { try? FileManager.default.removeItem(at: u) }
            snapper.forgetWords(s)
            s.voice = nil
            s.said = nil
            emit(["event": "note_voice_close", "n": s.n, "kept": false, "typed": true])
        }
        dropStream()
        if save, mode == .edit, let o = original {
            var retaken = false
            if retakeKept, let u = retakeURL, let dir = s.batch?.dir {
                // the re-record takes the original's place; its words are to come
                let target = canonicalVoice(s)
                let ok = VoiceRetake.commit(u, over: dir.appendingPathComponent(target))
                emit(["event": "note_retake", "n": s.n, "kept": ok])
                if ok {
                    retaken = true
                    s.voice = target
                    s.transcription = .idle
                    if s.kind == .voice { s.duration = retakeSeconds }
                }
            }
            // the field held the whole note: an edit of spoken words replaces them (NoteEdit)
            let note = NoteEdit.apply(openedTyped: o.text, openedSaid: o.said, currentSaid: s.said, field: field.stringValue,
                                      fieldHoldsSaid: fieldHoldsSaid, retaken: retaken)
            s.text = note.typed
            s.said = note.said
            if retaken { snapper.voiceReplaced(s) }     // words still coming for the old take are not the new take's
            applyInk(s)
            s.batch?.save(s)
        } else if save || discard, let w = wordsInField {
            // the words taken with Tab were in the field: an edit of them replaces them (an emptied field keeps them).
            // Committed before their final words came, the field is the note as it stands: those words are dropped.
            if s.said == nil, s.voice != nil { snapper.forgetWords(s) }
            let note = NoteEdit.apply(openedTyped: nil, openedSaid: w, currentSaid: s.said ?? w, field: field.stringValue,
                                      fieldHoldsSaid: true, retaken: false)
            if s.voice == nil {
                // (no recording behind them any more: the words are typed text)
                s.text = CardNote.clean(field.stringValue) ?? w
                s.said = nil
            } else {
                s.text = note.typed
                s.said = note.said
            }
            if mode != .recording { applyInk(s) }
            s.batch?.save(s)
        } else if save || discard {
            let t = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            s.text = t.isEmpty ? nil : t
            s.polishSaid = save && mode == .listen && s.said != nil
            if mode != .recording { applyInk(s) }
            s.batch?.save(s)
        } else if mode == .edit, let o = original {
            // Esc: as it was — a re-record goes, the note it would have replaced was never touched
            if let u = retakeURL { VoiceRetake.discard(u) }
            emit(["event": "note_edit_cancel", "n": s.n, "retake": retakeKept])
            s.text = o.text; s.voice = o.voice; s.said = o.said; s.strokes = o.strokes
        } else if mode == .recording {
            // Esc = resume without saving the edit in the field
        }
        shot = nil
        VoiceInput.shared.yieldEsc(false)
        if let sel = dock {
            // in place: the marked picture flies from the selection up to the notch and becomes the card (discarded:
            // the stage just fades)
            dock = nil
            // (Cards off — a take's snap: no card catches it, the picture fades with the stage)
            InkStage.shared.close(flying: !discard && Capability.cards.isOn && !copyOut)
            if !discard && copyOut {
                copyOut = false
                snapper.copyAndDone(s)                  // ⌘↩: the clipboard, no card
            } else if !discard {
                // the marked picture as it is on the screen (full size: it starts at the selection's size)
                let img = s.markedURL.flatMap { FileManager.default.fileExists(atPath: $0.path) ? loadCGImage($0) : nil } ?? s.image()
                hanging.catchCapture(s, from: sel, image: img)
            }
        }
        if mode != .recording {
            hanging.update(s)
            if heldCards { hanging.hold(false); heldCards = false }
            if discard { snapper.discard(s) } else { snapper.settled(s) }
            // Edit Note: a place picked in its chip's list — the card goes there now (Move To's own path)
            if save, mode == .edit, editPicked, let id = editProject, id != s.project, s.isCard { snapper.assign([s], to: id) }
        }
        let p = panel
        let g = generation
        let cb = onClose
        onClose = nil
        // a note offered after a drop that never took the keyboard has no focus to hand back (the app remembered may
        // be one from a snap hours ago)
        let hadKey = !passive
        passive = false
        // only the newest open may hide the panel and hand the focus back (a bubble opened meanwhile owns them)
        let done = { [weak self] in
            if self?.generation == g, self?.isOpen == false {
                p?.orderOut(nil)
                if hadKey { snapper.restoreFocus() }
            }
            cb?()
        }
        if flash, let p = p {
            // the moment it is saved: no "Listening…" next to it, no bars still standing
            bars.isHidden = true
            icon.isHidden = false
            plainPlaceholder("")
            if !(heard.committed + heard.pending).isEmpty || wordsInField != nil { livePlaceholder("") }
            icon.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
            // "Saved": the check in the brand's ok colour, the line secondary — short, as the user pressed ⏎ and is going on
            icon.contentTintColor = BrandColor.ok
            status.attributedStringValue = NoteBubble.keyLine(savedLine, alignment: .right)
            let w = DispatchWorkItem { [weak self] in
                guard let self = self, self.generation == g else { return }
                self.fadeOut(p, generation: g, then: done)
            }
            closeWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
        } else if let p = p {
            fadeOut(p, generation: g, then: done)
        } else { done() }
    }

    private func fadeOut(_ p: NSPanel, generation g: Int, then: @escaping () -> Void) {
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.16
            p.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // a bubble opened meanwhile brought the alpha back up: leave it as it is
            if self?.generation != g { p.alphaValue = 1 }
            then()
        })
    }

    /// Strokes changed → (re)write NNN.marked.png, or drop it when the ink was undone.
    private func applyInk(_ s: Shot) {
        let marks = ink.marks
        guard marks != s.marks || (s.marked == nil && !marks.isEmpty) else { return }
        s.marks = marks
        s.strokes = InkMark.strokes(marks)
        guard let dir = s.batch?.dir else { return }
        let rel = "shots/\(ShotBatch.name(s.n)).marked.png"
        let url = dir.appendingPathComponent(rel)
        if marks.isEmpty {
            try? FileManager.default.removeItem(at: url)
            s.marked = nil
            s.markedThumb = nil
            return
        }
        guard let img = s.image() else { return }
        // the line as wide in the picture as it was drawn (in place: the display's width at the picture's scale)
        let lw = ink.lineWidth * CGFloat(img.width) / max(1, ink.bounds.width)
        guard let m = renderMarks(img, marks: marks, lineWidthPx: lw, pixelsPerPoint: s.scale), let d = pngData(m, scale: s.scale) else { return }
        try? d.write(to: url)
        s.marked = rel
        s.markedThumb = thumbnail(m, maxPixels: 520)
    }
}
