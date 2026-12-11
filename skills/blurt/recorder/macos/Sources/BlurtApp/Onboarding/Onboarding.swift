// The setup assistant (docs/design/desktop-app.md §2.2, docs/design/capabilities.md) — four steps at most, every one
// skippable (BlurtCore OnboardingFlow):
//   1. what do you want to use — the five capabilities (BlurtCore Capabilities: Dictation, Cards, Text & Translation,
//      Recording & Items, Remote Control) as one rounded list, System Settings' inset group (visual gate 2026-11-21):
//      a row is its glyph, its name with its keys after it as quiet labelled hints ("⌥ A Snap  ⌥ V Voice note": which
//      key does what, never four caps that read as one chord), one line that never wraps, and exactly one control on
//      the right, its switch. Every row one height; the list in the middle of the space under the subtitle; a 12 pt
//      footnote under it links to Settings → Shortcuts. All on: a new user just presses Next; one who wants less turns
//      the rest off here (Capability.set — the same switches as Home's and Settings → General's, so the keys are given
//      back at once). The phone's pairing is the phone row's tooltip (it happens on the Remote Control page). Steps
//      2–4 are dictation's: with Dictation switched off this step is the whole assistant — its primary is Done and
//      "Open Blurt at login" is the footer's checkbox where the step dots were (a row added under the list would move
//      the list under the pointer as Dictation's switch flips). On the first run nothing of dictation's is read
//      until this step is left with Dictation on (`startDictationSetup`: macOS's language files, the model list), and
//      no model downloads unasked (the founder, 2026-11-21): the models step offers the recogniser with its size and
//      the free space;
//   2. dictation — two groups as Settings draws them (OnbGroup: a 12 pt heading, the rows in a box), Keyboard and
//      Permissions; the lead says what the step is for, the rows carry the status. The key first (a pop-up as wide as
//      its longest choice, ChoicePopup as the language row; it decides which lines the list below has, so changing it
//      never moves the control under the pointer), with Fn macOS's own globe-key setting as a line of the key's row
//      (a check, or what's wrong and Turn Off… — not a permission, not a row of its own), then
//      the permissions it needs: the microphone and Accessibility, live; Input Monitoring only when it is needed
//      (still missing with Accessibility on or after a walk, or a key other than Fn). "Set Up Permissions…" is the
//      footer's primary while anything is missing: the permission guide's dictation walk (PermissionGuide.swift) with
//      the helper panel next to System Settings; a row's own Allow… shows under the pointer. The step moves on by
//      itself when the walk ends with everything on. Screen Recording is not asked here: the first snap or recording
//      asks for it (the toast's Allow… / the alert start the guide for it);
//   3. models — with macOS 26's own recogniser in the user's language (ModelSetup.startNow,
//      docs/design/first-minute-speech.md): "Dictation works now. Two optional extras…" in Settings' grammar
//      (system.md §3.4, visual gate 2026-11-21): one box with macOS Speech Recognition — ✓ Ready before its line, the
//      language it hears as its one control —, then "Optional" over one box of two rows: this Mac's speech model
//      (Download with its size; the free space only when it is short, always in the tooltip with the model's name) and
//      cloud polish (Add Key… opens the cloud polish sheet: polish, voice notes, Copy Text from Screen — a Model Studio
//      key is cloud speech's too; Set Up with Agent… is on its chevron), and the footnote under that box. Next stays
//      the primary. Only the recogniser comes down here; the polish model is offered later (Home's Dictation row, with
//      its size).
//      Without it (macOS 13–15, a language it doesn't speak): two groups — Cloud (the Model Studio speech key, the AI
//      service key; the line under the title says both ways, never "nothing is uploaded" over them) and On this Mac:
//      this Mac's recogniser (ModelSetup.swift) as a plain row (what it does; the model's name is the tooltip), the
//      size to download and the free space, then one progress bar (and Stop); it
//      carries on in the background. "Download Models" is the footer's primary; offline it waits, and a line says the
//      Mac is offline before anything was tried (NetworkWatch). uv is found, or — one sentence, Install uv as the
//      primary — installed into ~/.blurt/bin with the user's consent (the official installer); the scripts'
//      dependencies are warmed up in the background as soon as uv is there. Speech tools that didn't install and a
//      model list that couldn't be read are one state (BlurtCore SpeechSetup .blocked — offline, a proxy): one
//      notice and Try Again as the primary (the warm-up, the list, then the download), tried again by itself when the
//      Mac comes back online. Its sentence blames the network only when macOS says the Mac is offline
//      (SpeechSetup.Cause; online it points at a proxy or VPN), Try Again shows Checking… for at least a second with
//      the footer kept, and a retry still blocked says when it tried;
//   4. try it — a practice card that hugs what it holds: the box the words land in, then a short checklist under a
//      hairline — what to do (the key as a keycap by a hollow ring), swapped in place for "It works" with the ok check
//      once the first dictation lands, then (double-tap send on) the second item: the double tap as two keycaps and
//      what it does in a chat, checked once the double tap came (Dictation.sendAttempts; no Return goes into Blurt's
//      own window). A soft accent ring only while the empty box waits; after, the neutral edge, so Done is the one
//      colour left. While dictation can't be tried, the card is a notice that says why (permissions, the recogniser
//      still coming down with its bar, no model, the tools) and the footer's primary is the fix — never a button that
//      does nothing; with the recogniser in and polish still downloading it says dictation works already. While Cards
//      is on, one quiet line under the card teaches the card: ⌥A as keycaps, snap, drag it into a chat (the gesture
//      new users missed) — a tip, not a row. "Open Blurt at login" is the step's one row, a plain setting right under
//      the practice (on the first time: dictation needs Blurt running; reopened later, as it is now); Done applies it and
//      closes.
// The headline is the welcome on the first step, then the step's own name and one line. Wherever the dictation key is
// explained, so is the double tap (it presses Return). The models' downloads are the app's one download manager's
// (App/ModelDownloads.swift): closing the assistant mid-download says they carry on, and where to see them. Sizes:
// modelSize, as everywhere.
// Connecting agents (the blurt skill + MCP) is not in the assistant: Settings → Agents.
// Shown once on first launch (config app.onboarded), again from Settings → General or blurt://onboarding. Closing it
// counts as Skip; quitting Blurt doesn't (App.terminating): the next launch opens it again on the step it was on
// (app.onboarding_step), and no "the models carry on" line is said for downloads the quit stopped.
//
// Look (docs/design/system.md §3.4): a fixed-width hero panel on the left — the field (light) / deep (dark) with grain,
// a soft still spectrum glow behind the mascot (none with Reduce Transparency; the one place the spectrum appears) —
// then the steps: the title in gradient text and one line, the step's rows (OnboardingKit.swift: one row language,
// rows over hairlines as in Settings, a neutral glyph column, one trailing element on one right edge), and the footer:
// the step dots, one quiet way past, Back, and one brand primary: the step's own action while it is still to do, with
// "Skip This Step" beside it (going on without it; the window's close button ends the whole assistant), else Next /
// Done with "Skip Setup" (dogfood 2026-11-21: Skip Setup and Not Now side by side couldn't be told apart). Every row's glyph is the line family (BlurtIcon: the text cursor is dictation, the
// keyboard only Input Monitoring; globe, mic, accessibility, screen, cloud, power), one weight on every step. Done closes
// (Peep already peeps and hops on the last step; no bloom). The window is sized before it is centred (it opened
// against the menu bar, its left edge on the screen's middle, when centred at zero size).
// Test builds never register a login item (an event says what would have happened) and never ask macOS for anything
// (SystemAccess.swift); BLURT_TEST_WARM_FAIL names a script that stands in for the warm-up's first one (a failure).
import AppKit
import ServiceManagement
import SwiftUI
import BlurtCore

@MainActor
final class OnboardingModel: ObservableObject {
    @Published var step = 0
    @Published var uv: String? = ScriptRunner.shared.uvPath
    @Published var installingUV = false
    @Published var uvFailed = false
    @Published var warm: String?            // nil | "running" | "done" | "failed" (the script's output: the event only)
    /// Try Again runs: the warm-up, the list, then the download (the step shows "Checking…" meanwhile)
    @Published var retrying = false
    /// The last Try Again ended still blocked, at this time ("Tried again at 14:32: still offline")
    @Published var retriedAt: Date?
    @Published var dictationKey = Dictation.key
    /// how the key starts a take (the Try-it line says the gesture of this mode: a Hold-only user is never told to tap)
    @Published var dictationMode = Dictation.mode
    /// a dictation walk started here (Input Monitoring's row shows once Accessibility stays off after it)
    @Published var walked = false
    /// "Open Blurt at login" on the last step: on the first time (dictation needs Blurt running); opened again later,
    /// as it is now — Done never turns back on what the user turned off in Settings → General
    @Published var openAtLogin = Onboarding.needed ? true : LoginItem.enabled
    @Published var tryText = ""
    /// the first dictation landed while the last step showed
    @Published var tried = false
    /// the second exercise once a dictation landed: the double tap that sends (only while double-tap send is on)
    @Published var sendTried = false
    private var sendBaseline = 0
    private var tryTimer: Timer?
    private var tryBaseline: String?
    /// what macOS says of the network (NetworkWatch, read every second while the window shows): offline, the models'
    /// download can't start — the step says so before the button is pressed, not after it failed
    @Published var online: Bool? = NetworkWatch.shared.isOnline
    private var netTimer: Timer?

    func watchNetwork() {
        online = NetworkWatch.shared.isOnline
        netTimer?.invalidate()
        netTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                let now = NetworkWatch.shared.isOnline
                if now != self.online { self.online = now }
            }
        }
    }
    func stopNetwork() { netTimer?.invalidate(); netTimer = nil }

    func setKey(_ k: DictationTrigger.Key) {
        dictationKey = k
        Dictation.set("key", k.rawValue)
        Dictation.shared.apply()
        emit(["event": "dictation_setting", "key": "key", "value": k.rawValue, "via": "onboarding"])
    }

    private var settingsWatch: Any?
    /// The key and the mode follow Settings while this window is open (Dictation.settingsChanged).
    func watchSettings() {
        guard settingsWatch == nil else { return }
        settingsWatch = NotificationCenter.default.addObserver(forName: Dictation.settingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                if self.dictationKey != Dictation.key { self.dictationKey = Dictation.key }
                if self.dictationMode != Dictation.mode { self.dictationMode = Dictation.mode }
            }
        }
    }

    /// The capabilities switched off: the first step's switches (and Home's or Settings', flipped while this is open).
    @Published var off = Capability.off
    var dictationOn: Bool { !off.contains(.dictation) }
    /// Four with Dictation (the first step, then its permissions, its speech model, try it); one without.
    var steps: Int { OnboardingFlow.steps(off: off) }
    /// this is the first run (as it opened): its first step asks what to use before anything of dictation's is fetched
    let firstRun = Onboarding.needed
    /// dictation's setup was started (macOS's language files asked for, the model list read): once per opening
    private(set) var dictationSetUp = false

    /// A switch of the first step: written as Home's and Settings' are (CapabilityWatch re-registers the shortcuts,
    /// stops or starts dictation and the phone server).
    func setCapability(_ c: Capability, on: Bool) {
        guard Capability.set(c, on: on) else { return }
        off = Capability.off
        emit(["event": "onboarding_capability", "id": c.rawValue, "on": on, "steps": steps])
    }

    private var capabilityWatch: Any?
    func watchCapabilities() {
        guard capabilityWatch == nil else { return }
        capabilityWatch = NotificationCenter.default.addObserver(forName: Capability.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                let now = Capability.off
                if now != self.off { self.off = now }
                // dictation's steps went with its switch
                if self.step > self.steps - 1 { self.step = self.steps - 1 }
            }
        }
    }

    var close: () -> Void = {}
    func finish() {
        // skipped on the first step: dictation, left on, still gets what the assistant would have started for it
        startDictationSetup(leaving: true)
        Config.shared.set("app.onboarded", true)
        Config.shared.set(Onboarding.stepKey, nil)
        close()
    }

    /// Done on the last step: "Open Blurt at login" as set, then close.
    func done() {
        if openAtLogin != LoginItem.enabled { LoginItem.set(openAtLogin, via: "onboarding") }
        emit(["event": "onboarding", "done": true, "login": openAtLogin, "tried": tried])
        finish()
    }

    /// The assistant opened (or uv just arrived): the dependencies warm up and the models are read, in the background —
    /// each time, so models installed from Settings meanwhile show as installed (load() skips while a download runs).
    func appear() {
        uv = ScriptRunner.shared.uvPath
        // dictation's own: macOS's language files (no uv needed) and, with uv, the models — once dictation is wanted
        startDictationSetup()
        guard uv != nil else {
            // installed quietly (UVSetup); the step says it is coming, Install uv stays for a failure
            if !uvFailed { installUV(via: "onboarding") }
            return
        }
        warmUp()
    }

    /// Dictation is on and — on the first run — the step that asks about it is behind (BlurtCore OnboardingFlow).
    var wantsDictationSetup: Bool { OnboardingFlow.setsUpDictation(off: Capability.off, firstRun: firstRun, step: step) }

    /// Dictation's own setup: macOS's language files, the model list (ModelSetup.load; nothing downloads until the
    /// user asks on the models step). Not before the first run's first step is
    /// answered, and never with Dictation off. `leaving`: the assistant is closing from that first step (Skip Setup,
    /// the close button) with Dictation still on — as if it had been passed.
    func startDictationSetup(leaving: Bool = false) {
        guard leaving ? Capability.dictation.isOn && !dictationSetUp : wantsDictationSetup else { return }
        dictationSetUp = true
        ModelSetup.shared.prepareSystem()
        guard uv != nil else { return }         // (uv arriving calls appear() again)
        Task { await ModelSetup.shared.load() }
    }

    static let heroWidth: CGFloat = 200
    static let contentWidth: CGFloat = 640
    static let height: CGFloat = 560

    static let uvInstallCommand = UVSetup.installCommand

    /// Only after the user pressed Install uv (its tooltip shows this exact command).
    /// uv through UVSetup (one install at a time, nothing when a usable one is there); the step follows it.
    func installUV(via: String = "button") {
        installingUV = true
        uvFailed = false
        if uvObserver == nil {
            uvObserver = NotificationCenter.default.addObserver(forName: UVSetup.finished, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self = self else { return }
                    self.installingUV = false
                    self.uv = ScriptRunner.shared.uvPath
                    self.uvFailed = self.uv == nil
                    if self.uv != nil { self.appear() }
                }
            }
        }
        if ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1" { installingUV = false; uvFailed = true; return }
        UVSetup.ensure(via: via)
        // a uv already there answers without an install (no notification): look again shortly
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self = self, self.installingUV, !UVSetup.installing else { return }
            self.installingUV = false
            self.uv = ScriptRunner.shared.uvPath
            self.uvFailed = self.uv == nil
            if self.uv != nil { self.appear() }
        }
    }
    private var uvObserver: NSObjectProtocol?

    /// Pre-installs the scripts' dependencies (numpy, sherpa-onnx…) and builds the search index — quietly: only the
    /// speech tools' failure shows (on the models step, as SpeechSetup .blocked; the script's output goes to the
    /// event). The index is built on the way and logged; it has nothing to do with speech and never blocks the step.
    func warmUp() {
        Task { await warmUpNow() }
    }

    func warmUpNow() async {
        guard warm != "running", warm != "done" else { return }
        warm = "running"
        var error: String?
        do {
            let test = ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1"
            let fail = test ? ProcessInfo.processInfo.environment["BLURT_TEST_WARM_FAIL"] : nil
            let a = try await SkillCLI.shared.run(fail ?? "transcribe.py", ["backends"], timeout: 600)
            if !a.ok { error = a.errorText }
        } catch let e { error = "\(e)" }
        warm = error == nil ? "done" : "failed"
        emit(["event": "onboarding_warm", "result": warm ?? NSNull(), "error": error ?? NSNull()])
        if warm == "done" {
            let b = try? await SkillCLI.shared.run("index.py", ["scan"], timeout: 300)
            if b?.ok != true { emit(["event": "onboarding_index", "result": "failed", "error": b?.errorText ?? NSNull()]) }
        }
    }

    /// Where the models step stands (BlurtCore SpeechSetup): one state for "the tools or the list can't be set up".
    var speechStep: SpeechSetup.Step {
        let ms = ModelSetup.shared
        if retrying { return .checking }
        return SpeechSetup.step(uv: uv != nil, warm: warm, loaded: ms.loaded, listRead: ms.listRead,
                                downloading: ms.downloading, failed: ms.failed, ready: ms.ready)
    }

    /// The one Try Again (the models step, the Try-it step, back online): the speech tools again if they didn't
    /// install, the model list, then the download — what was asked for is carried through, not half of it.
    /// "Checking…" lasts at least SpeechSetup.minimumCheck (offline it fails in a blink), and a retry that is still
    /// blocked says when it tried.
    func retrySetup(via: String) {
        guard !retrying, uv != nil else { return }
        retrying = true
        retriedAt = nil
        if warm == "failed" { warm = nil }
        emit(["event": "onboarding_retry", "via": via])
        let started = Date()
        Task {
            await warmUpNow()
            await ModelSetup.shared.load()
            let left = SpeechSetup.minimumCheck - Date().timeIntervalSince(started)
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1e9)) }
            retrying = false
            if speechStep == .blocked { retriedAt = Date() }
            emit(["event": "onboarding_retry_done", "via": via, "step": "\(speechStep)", "cause": "\(blockedCause)"])
            // carried through: a download the user asked for that broke off — never one nobody asked for
            let ms = ModelSetup.shared
            if warm == "done", ms.listRead, ms.failed, !ms.pending.isEmpty, !ms.downloading { ms.start() }
        }
    }

    /// "14:32:05": a retry's time to the second (a second Try Again within the minute still changes the line).
    static func retriedTime(_ d: Date) -> String { d.formatted(date: .omitted, time: .standard) }

    /// What a blocked setup is put down to: the network only when macOS says the Mac is offline.
    var blockedCause: SpeechSetup.Cause { SpeechSetup.cause(online: NetworkWatch.shared.isOnline) }

    /// The Mac is online again (NetworkWatch): a blocked or failed setup is tried again by itself.
    func backOnline() {
        guard wantsDictationSetup else { return }
        switch speechStep {
        case .blocked, .failed: retrySetup(via: "online")
        default: break
        }
    }

    // MARK: try it

    /// The last step shows: watch for the next dictation to land.
    func startTry() {
        tryBaseline = Dictation.shared.lastResult?["id"] as? String
        tryTimer?.invalidate()
        tryTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTry() }
        }
    }
    func stopTry() { tryTimer?.invalidate(); tryTimer = nil }

    private func checkTry() {
        if tried {
            // the second exercise: a double tap asked for Return (in Blurt's own window it isn't pressed — the line says
            // what it does elsewhere)
            guard Dictation.shared.sendAttempts > sendBaseline else { return }
            sendTried = true
            stopTry()
            emit(["event": "onboarding_try_send"])
            return
        }
        guard let r = Dictation.shared.lastResult, r["ok"] as? Bool == true,
              let id = r["id"] as? String, id != tryBaseline else { return }
        tried = true
        emit(["event": "onboarding_try", "id": id])
        // a first dictation came in: now the double tap that sends, when it is on
        if Dictation.doubleTapSend { sendBaseline = Dictation.shared.sendAttempts } else { stopTry() }
    }
}

/// "Open Blurt at login" — the one switch behind Settings → General's row and the assistant's. Test builds never
/// register (a scratch bundle would land in the user's Login Items): the event says what would have happened, and the
/// switch remembers it in memory so the row still flips.
enum LoginItem {
    private static var testState: Bool?
    static var enabled: Bool { SystemAccess.testMode ? testState ?? false : SMAppService.mainApp.status == .enabled }

    @discardableResult
    static func set(_ on: Bool, via: String) -> String? {
        emit(["event": "login_item", "on": on, "via": via, "test_mode": SystemAccess.testMode])
        if SystemAccess.testMode { testState = on; return nil }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch { return error.localizedDescription }
    }
}

struct OnboardingView: View {
    @ObservedObject var m: OnboardingModel
    @StateObject var perms = Permissions()
    @ObservedObject var guide = PermissionGuide.shared
    @ObservedObject var keys = HotkeySettings.shared
    @ObservedObject var models = ModelSetup.shared
    @FocusState private var tryFocused: Bool
    /// the API key's sheet (Settings → Models' Add Service, the key first), and the service it connected
    @State private var keySheet = false
    @State private var connected = CloudRouting.ranked(CloudStore.connected).first
    /// the cloud speech key (Model Studio) for a Mac without macOS's recogniser
    @State private var speechSheet = false
    @State private var speechKey = CloudStore.connected.contains { $0.preset == "dashscope" } || CloudSpeech.Key.has(CloudSpeech.dashScopeModel)
    /// Set Up with Agent…'s sheet, from the cloud polish row's chevron
    @State private var agentSheet = false

    var body: some View {
        HStack(spacing: 0) {
            OnboardingHero(m: m)
                .frame(width: OnboardingModel.heroWidth)
                .ignoresSafeArea()          // up under the transparent title bar
            content
                .frame(width: OnboardingModel.contentWidth)
        }
        .frame(width: OnboardingModel.heroWidth + OnboardingModel.contentWidth, height: OnboardingModel.height)
        .onAppear { perms.start(); models.shown = true; m.appear(); m.watchNetwork() }
        .onDisappear { perms.stop(); models.shown = false; m.stopTry(); m.stopNetwork() }
        .onChange(of: guide.finished) { f in
            // the walk ended with everything dictation needs: on to the models
            guard f != nil, m.step == 1, guide.missing(.dictation).isEmpty else { return }
            emit(["event": "onboarding", "step": 2, "via": "permissions_done"])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if m.step == 1 { m.step = 2 } }
        }
        .onChange(of: m.step) { s in
            emit(["event": "onboarding", "step": s])
            // the first run: where it is, so a quit brings it back here
            if Onboarding.needed { Config.shared.set(Onboarding.stepKey, s) }
            // past "what do you want to use" with Dictation on: its setup starts now (the models, in the background)
            if s > 0, !m.dictationSetUp { m.startDictationSetup() }
        }
        // a model came down: the network works — speech tools that failed earlier are set up again quietly
        .onChange(of: models.finished.count) { _ in if m.warm == "failed" { m.warm = nil; m.warmUp() } }
    }

    /// The step's own action is still to do: it is the footer's one primary (Return), and Next / Done sits beside it,
    /// plain — going on without it. The footer never has a second skip.
    var pending: Bool { action != nil }

    /// The step's own action, while it is still to do (nil: the step is done, Next / Done is the primary).
    struct StepAction {
        var title: String
        var enabled = true
        var help: String?
        var run: () -> Void
    }

    var action: StepAction? {
        switch m.step {
        case 1:
            guard !guide.missing(.dictation).isEmpty else { return nil }
            return StepAction(title: guide.running ? T("settings.perm.setup_running") : T("settings.perm.setup")) { startWalk() }
        case 2:
            // dictation works already (macOS's recogniser, or the cloud key on macOS 13–15): the local models are an
            // upgrade, Next is the primary
            if models.startNow || models.dictationReady { return nil }
            guard SpeechSetup.pending(m.speechStep, settled: models.settled, retrying: m.retrying) else { return nil }
            switch m.speechStep {
            case .needsUV:
                return StepAction(title: T("onboarding.install_uv"), enabled: !m.installingUV, help: OnboardingModel.uvInstallCommand) { m.installUV() }
            case .offer:
                // offline, the download can't start: the line above says so and the button waits for the network
                // the size on the button: what Download fetches, or what is left of it
                return StepAction(title: downloadTitle, enabled: m.online != false) { models.start() }
            default:
                return StepAction(title: T("onboarding.models.retry"), enabled: !m.retrying) { m.retrySetup(via: "models") }
            }
        case 3:
            switch tryBlock {
            case .permissions?: return StepAction(title: T("settings.perm.setup")) { startWalk() }
            case .noModel?: return StepAction(title: T("onboarding.try.download"), enabled: m.online != false) { models.start() }
            case .tools?: return StepAction(title: T("onboarding.models.retry")) { m.step = 2; m.retrySetup(via: "try") }
            default: return nil
            }
        default:
            return nil
        }
    }

    func startWalk() {
        m.walked = true
        guide.start(.dictation, source: .onboarding)
    }

    var last: Bool { OnboardingFlow.isLast(m.step, off: m.off) }

    func advance() { if last { m.done() } else { m.step += 1 } }

    var content: some View {
        VStack(spacing: 0) {
            // a large headline in gradient text (flat brand ink with Increase Contrast) and one line under it
            let h = heading
            VStack(alignment: .leading, spacing: 6) {
                Text(h.title).font(.system(size: 24, weight: .bold)).brandGradientText()
                    .accessibilityAddTraits(.isHeader)
                Text(h.detail).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, OnbMetrics.inset).padding(.top, 22)

            Group {
                switch m.step {
                case 0: welcome
                case 1: permissions
                case 2: modelsStep
                default: tryIt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, OnbMetrics.inset).padding(.top, 20).padding(.bottom, 16)

            // the models this Mac gets coming down in the background (the first run starts them without asking): said
            // on whatever step this is, with Stop — not on the steps that show their own bar
            if showsDownloadLine {
                downloadLine
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, OnbMetrics.inset).padding(.bottom, 12)
            }
            // the footer's rule on the content column, as the rows' hairlines (not from the hero's edge to the window's)
            OnbHairline().padding(.horizontal, OnbMetrics.inset)
            footer
        }
    }

    /// Where you are (the dots), the one way out of the whole assistant, Back, and the one primary.
    var footer: some View {
        HStack(spacing: 8) {
            // (one step — Dictation off — has nothing to count: "Open Blurt at login" takes the place, as a Mac
            // assistant's checkbox, so the first step's list never moves when Dictation is switched)
            if m.steps > 1 {
                StepDots(step: m.step, count: m.steps).padding(.trailing, 10)
            } else {
                Toggle(T("settings.general.login"), isOn: $m.openAtLogin)
                    .toggleStyle(.checkbox).font(.system(size: 12))
                    .help(T("onboarding.login.detail_keys"))
            }
            let nextTitle = last ? T("onboarding.done") : T("onboarding.next")
            // the one quiet way past sits on the left with the dots — the right keeps Back and the one primary
            // (macOS Setup Assistant)
            quietSkip
            Spacer(minLength: 12)
            if m.step > 0 { Button(T("onboarding.back")) { m.step -= 1 } }
            if let a = action {
                // one forward action: the step's own
                Button(a.title) { a.run() }
                    .buttonStyle(.brand).keyboardShortcut(.defaultAction)
                    .disabled(!a.enabled).help(a.help ?? "")
            } else {
                Button(nextTitle) { advance() }
                    .buttonStyle(.brand).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, OnbMetrics.inset).padding(.top, 14).padding(.bottom, 18)
    }

    /// The footer's one quiet way past, a plain 12 pt text button: while the step's own action is the primary, going on
    /// without it ("Skip This Step"; the whole assistant ends with the window's close button), else "Skip Setup" —
    /// never two grey skips side by side. None on the last step: Done says the same.
    @ViewBuilder var quietSkip: some View {
        if pending {
            Button(T("onboarding.skip_step")) { advance() }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
        } else if !last {
            Button(T("onboarding.skip_setup")) { m.finish() }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    // MARK: the download under every step

    /// A download runs and this step has no bar of its own for it (BlurtCore ModelDownloadNotice.assistantLine).
    var showsDownloadLine: Bool {
        var bar = false
        if m.step == 3, case .downloading? = tryBlock { bar = true }
        return ModelDownloadNotice.assistantLine(downloading: ModelDownloads.shared.active, modelsStep: m.step == 2, tryShowsBar: bar)
    }

    /// "Downloading speech models in the background · 1.2 of 5.9 GB · Stop", and — only while macOS's recogniser
    /// dictates now — what they are for. Quiet: a fact, not a question.
    var downloadLine: some View {
        let dl = ModelDownloads.shared, p = dl.progress
        let text = dl.unpacking ? T("app.models.menu_unpacking") : T("onboarding.background_download", size(p.done), size(p.total))
        return HStack(alignment: .top, spacing: 8) {
            BrandSpinnerView(size: 10).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text(text).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    Text(" · ").foregroundStyle(.tertiary).accessibilityHidden(true)
                    Button(T("onboarding.models.stop")) { dl.stop() }
                        .buttonStyle(.plain).foregroundStyle(Color.brandInk)
                        .onHover { NSCursor.pointingHand.set(); if !$0 { NSCursor.arrow.set() } }
                        .help(T("onboarding.models.stop"))
                }
                .font(.system(size: 12))
                if ModelDownloadNotice.saysPurpose(systemReady: models.systemReady, dictationReady: DictationModels.shared.dictationReady) {
                    // "You can dictate now" only once dictation is allowed (the microphone, Accessibility…)
                    Text(T(guide.missing(.dictation).isEmpty ? "onboarding.background_download.why" : "onboarding.background_download.why_later"))
                        .font(.system(size: 12)).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The headline and its line for the step showing.
    var heading: (title: String, detail: String) {
        switch m.step {
        case 0: return (T("onboarding.welcome_blurt"), T("onboarding.subtitle"))
        // what the step is for, in both states: the rows carry the status (and Next says it is done)
        case 1: return (T("onboarding.dictation.title"), T("onboarding.dictation.detail"))
        // "on this Mac, nothing uploaded" only while that is true (not with the cloud key dictating on macOS 13–15)
        // without macOS's recogniser the step leads with the cloud keys: the line says both ways, not "nothing is uploaded"
        // start now: "Dictation works now. Two optional extras…", the step's two boxes say which two
        case 2: return (T("onboarding.models"), T(models.startNow ? "onboarding.start.lead"
                                                  : speechKey && models.dictationReady ? "onboarding.start.detail"
                                                  : "onboarding.models.detail_cloud"))
        default: return (T("onboarding.try"), T("onboarding.try.subtitle"))
        }
    }

    func check(_ text: String) -> some View {
        HStack(spacing: 8) {
            StatusDot(tone: .good)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: 1 welcome

    /// The dictation key as keycaps.
    static func dictationCaps(_ k: DictationTrigger.Key) -> [String] {
        switch k {
        case .fn: return [Dictation.keyName(.fn)]          // "Fn", as on Home, Shortcuts and the menus
        case .rightOption: return [T("onboarding.cap.right_option")]
        case .eitherOption: return ["⌥"]
        case .rightCommand: return [T("onboarding.cap.right_command")]
        case .rightControl: return [T("onboarding.cap.right_control")]
        case .combo(let c): return Keycaps.keys(c)
        }
    }

    var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            // the list (and its footnote) in the middle of the space between the subtitle and the footer: never pressed
            // up under the subtitle with an empty band over the footer
            Spacer(minLength: 6)
            OnbGroup(title: nil) {
                ForEach(Array(Capability.allCases.enumerated()), id: \.element) { i, c in
                    capabilityRow(c, first: i == 0)
                }
            }
            // the keys are changed in Settings: a footnote of the list (12 pt secondary, the link in brand ink)
            Text(keysNote).font(.system(size: 12)).foregroundStyle(.secondary).tint(Color.brandInk)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, OnbMetrics.boxInset).padding(.top, 8)
                .environment(\.openURL, OpenURLAction { _ in
                    AppEnvironment.settings?.show(pane: SettingsPane.shortcuts.rawValue)
                    return .handled
                })
            // (Dictation off, this step is the whole assistant: "Open Blurt at login" is the footer's checkbox, so turning
            // Dictation off or on never moves the list under the pointer)
            Spacer(minLength: 6)
        }
    }

    /// "You can change these keys in Settings → Shortcuts.", the pane's name a link to it.
    var keysNote: AttributedString {
        let mark = "\u{FFFC}"
        let parts = T("onboarding.use.keys_note", mark).components(separatedBy: mark)
        var a = AttributedString(parts.first ?? "")
        var link = AttributedString(T("onboarding.use.keys_note.link"))
        link.link = URL(string: "blurt-onboarding:shortcuts")
        link.foregroundColor = Color.brandInk
        a += link
        if parts.count > 1 { a += AttributedString(parts.dropFirst().joined(separator: mark)) }
        return a
    }

    /// The capability's glyph (the line family, as the rest of the assistant).
    static func capabilityIcon(_ c: Capability) -> BlurtIcon {
        switch c {
        // the metaphors Home, General and the sidebars use (character.cursor.ibeam, text.viewfinder), in our line family
        case .dictation: return .characterCursor
        case .cards: return .cards
        case .screenText: return .textViewfinder
        case .recording: return .record
        case .phone: return .phone
        }
    }

    /// Its keys, each with what it does (a shortcut that isn't set has none): Fn Tap or hold to talk · ⌥ A Snap,
    /// ⌥ V Voice note · ⌥ C Copy text, ⌥ T Translate · ⌥ R Record · —.
    func capabilityKeys(_ c: Capability) -> [(caps: [String], label: String)] {
        func key(_ a: HotAction, _ label: String) -> (caps: [String], label: String)? {
            let caps = KeyCaps.split(hk(a))
            return caps.isEmpty ? nil : (caps, T(label))
        }
        switch c {
        case .dictation:
            let gesture: String
            switch m.dictationMode {
            case .hold: gesture = "onboarding.use.key.hold"
            case .tap: gesture = "onboarding.use.key.tap"
            case .auto: gesture = "onboarding.use.key.auto"
            }
            return [(OnboardingView.dictationCaps(m.dictationKey), T(gesture))]
        case .cards: return [key(.snap, "onboarding.use.key.snap"), key(.voice, "onboarding.use.key.voice")].compactMap { $0 }
        case .screenText: return [key(.text, "onboarding.use.key.text"), key(.translateText, "onboarding.use.key.translate")].compactMap { $0 }
        case .recording: return [key(.toggleRecord, "onboarding.use.key.record")].compactMap { $0 }
        case .phone: return []
        }
    }

    /// What it does, in one line that fits the row: Home's line where it fits and names no key, else the assistant's
    /// own (the keys are on the title's line, so the line never names them).
    func capabilityWhat(_ c: Capability) -> String {
        switch c {
        case .screenText, .phone: return T("feature.\(c.rawValue).what")
        default: return T("onboarding.use.\(c.rawValue).line")
        }
    }

    /// One capability: its glyph, its name with its keys after it, one line, its switch. Off: the glyph, the name and
    /// the keys step back (the keys are given back to the other apps), the line stays readable.
    func capabilityRow(_ c: Capability, first: Bool) -> some View {
        let on = !m.off.contains(c), name = T("feature.\(c.rawValue)")
        // the phone's pairing is said where it happens (the Remote Control page): here it is the tooltip
        let help = c == .phone ? T("onboarding.use.phone.help", T("feature.phone")) : nil
        return OnbListRow(image: OnboardingView.capabilityIcon(c).image(size: 16), title: name, detail: capabilityWhat(c),
                          first: first, help: help, muted: !on) {
            // two shortcuts well apart, so ⌥ A Snap and ⌥ V Voice note never read as one chord
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                ForEach(Array(capabilityKeys(c).enumerated()), id: \.offset) { _, k in OnbKeyHint(caps: k.caps, label: k.label) }
            }
        } trailing: {
            Toggle(name, isOn: Binding(get: { !m.off.contains(c) }, set: { m.setCapability(c, on: $0) })).labelsHidden()
                .toggleStyle(BrandSwitchStyle(label: name))
                .accessibilityHint(capabilityWhat(c))
        }
    }

    /// "Open Blurt at login": the last row of the last step, Try it (with Dictation off the first step is the whole
    /// assistant, and it is the footer's checkbox there): a setting as in Settings, no glyph tile, no hairline over it.
    var loginRow: some View {
        OnbRow(image: nil, title: T("settings.general.login"),
               detail: T(m.dictationOn ? "onboarding.login.detail" : "onboarding.login.detail_keys"), first: true) {
            Toggle(T("settings.general.login"), isOn: $m.openAtLogin).labelsHidden()
                .toggleStyle(BrandSwitchStyle(label: T("settings.general.login")))
        }
    }

    // MARK: 2 dictation: the key, then the permissions

    /// The microphone and Accessibility; Input Monitoring only when dictation needs it: a key other than Fn, or it still
    /// isn't satisfied once Accessibility is on or a walk got past it (with Fn, Accessibility alone hears the key —
    /// Input Monitoring is what's left when Accessibility was turned down or its tap was refused). The 🌐 key (with
    /// Fn) is the key's own line above, not a permission. So whatever the walk still asks for has its row here.
    var permissionKinds: [PermissionKind] {
        let pastAccessibility = (m.walked || perms.accessibility == .granted) && !(guide.running && guide.current == .accessibility)
        let im = !guide.satisfied(.inputMonitoring) && (m.dictationKey != .fn || pastAccessibility)
        return [.microphone, .accessibility] + (im ? [.inputMonitoring] : [])
    }

    /// The picker's names, all of one form ("Fn", "Right Option", "Either Option").
    static func keyLabel(_ k: DictationTrigger.Key) -> String {
        switch k {
        case .fn: return T("onboarding.key.fn")
        case .rightOption: return T("onboarding.key.right_option")
        case .eitherOption: return T("onboarding.key.either_option")
        case .rightCommand: return T("onboarding.key.right_command")
        case .rightControl: return T("onboarding.key.right_control")
        case .combo(let c): return c.label
        }
    }

    var keyGesture: String {
        let send = Dictation.doubleTapSend ? T("onboarding.key.gesture_send") : ""
        return (m.dictationMode == .hold ? T("onboarding.key.gesture_hold") : T("onboarding.key.gesture")) + send
    }

    /// The pop-up's width: its longest choice and the chevron, no wider (the step's one bordered control stays small).
    static var keyPopupWidth: CGFloat {
        let f = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let w = (DictationTrigger.Key.modifiers + [Dictation.key]).map { (keyLabel($0) as NSString).size(withAttributes: [.font: f]).width }.max() ?? 80
        return ceil(w) + 2 * DownChevronPopUpCell.inset + 18
    }

    /// Two groups of one kind (Settings' grid: a heading outside, the rows in a box): the key, then what macOS has to
    /// allow. The key first: it decides which rows the permissions have, so changing it never moves this row.
    var permissions: some View {
        VStack(alignment: .leading, spacing: 0) {
            OnbGroup(title: T("onboarding.keyboard")) {
                // a setting, not a thing: no glyph (Settings: only lists of things carry one)
                OnbRow(image: nil, title: T("onboarding.dictation_key"), detail: keyGesture, first: true,
                       note: keyNote ?? (m.dictationKey == .fn ? AnyView(fnLines) : nil)) {
                    // the same pop-up as the language row and Settings, as wide as its longest choice
                    KeyPopup(slot: .dictationKey, label: T("onboarding.dictation_key"),
                             choices: (DictationTrigger.Key.modifiers + (m.dictationKey.combo == nil ? [] : [m.dictationKey]))
                                .map { ($0, OnboardingView.keyLabel($0)) },
                             selection: Binding(get: { m.dictationKey }, set: { m.setKey($0) }), width: OnboardingView.keyPopupWidth)
                }
            }

            OnbGroup(title: T("onboarding.permissions"), footnote: T("onboarding.permissions.screen_later")) {
                ForEach(Array(permissionKinds.enumerated()), id: \.element) { i, k in
                    OnbPermissionRow(kind: k, state: perms.state(k), first: i == 0, slot: statusSlot)
                }
            }
            .padding(.top, OnbMetrics.groupGap)
        }
        .padding(.top, 6)
    }

    /// The status column's width: the longest word the rows say now — every disc at one x, and the words flush with
    /// the pop-up's edge above while they are all one word ("Allowed").
    var statusSlot: CGFloat {
        OnbStatus.width(permissionKinds.compactMap { OnbPermissionRow.word(kind: $0, state: perms.state($0), guide: guide) })
    }

    /// The recorder's refusal, a conflict or the swap question, as Dictation → Settings shows them.
    var keyNote: AnyView? {
        if let p = keys.swap, p.slot == .dictationKey { return AnyView(SwapLine(m: keys, p: p)) }
        guard let n = keys.note(.dictationKey), n.line else { return nil }
        return AnyView(Text(n.text).font(.system(size: 12)).foregroundStyle(Color.brandAttnInk).fixedSize(horizontal: false, vertical: true))
    }

    /// With Fn: macOS's own "Press 🌐 key to" — a state of the key, not a permission and not a row of its own (the walk
    /// sets it with the rest). Done: a small check and what it is set to; still to do: what happens, in attention ink,
    /// and the way to fix it; another app on Fn: one more line.
    @ViewBuilder var fnLines: some View {
        VStack(alignment: .leading, spacing: 3) {
            if guide.running && guide.current == .fnKey {
                waiting
            } else if guide.satisfied(.fnKey) {
                HStack(alignment: .top, spacing: 6) {
                    StatusDot(tone: .good).padding(.top, 3)
                    Text(T("onboarding.fn.ok")).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            } else {
                HStack(alignment: .top, spacing: 6) {
                    StatusDot(tone: .warn).padding(.top, 3)
                    Text(T("onboarding.fn.clash")).font(.system(size: 12)).foregroundStyle(Color.brandAttnInk)
                        .fixedSize(horizontal: false, vertical: true)
                    // the walk to macOS's own setting, with the helper panel (Blurt never changes it)
                    Button(T("onboarding.fn.fix")) { guide.start(.dictation, only: [.fnKey], source: .onboarding) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.brandInk)
                        .onHover { NSCursor.pointingHand.set(); if !$0 { NSCursor.arrow.set() } }
                        .fixedSize()
                }
            }
            if !SystemAccess.fnClashApps.isEmpty {
                Text(T("dictation.settings.fn_clash", SystemAccess.fnClashApps.joined(separator: T("settings.perm.list_sep"))))
                    .font(.system(size: 12)).foregroundStyle(Color.brandAttnInk).fixedSize(horizontal: false, vertical: true)
                    .help(T("dictation.settings.fn_clash.help"))
            }
        }
    }

    var waiting: some View {
        HStack(spacing: 6) {
            BrandSpinnerView(size: 10)
            Text(T("onboarding.perm.waiting")).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    // MARK: 3 models

    /// The same size format as Settings (modelSize).
    func size(_ mb: Double) -> String { modelSize(mb) }

    var modelsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            if models.startNow {
                // a short step: its two boxes and their footnote sit at the column's optical centre (a third of the
                // spare height above, two thirds below), beside Peep — not hanging from the top over an empty band
                Spacer(minLength: 0)
                startNowRows
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            } else {
                classicModels
                Spacer(minLength: 12)
                Text(T("onboarding.models.later")).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $keySheet) {
            // one question: the key; its service is found from it (or picked), and every job stays on Auto
            CloudServiceSheet(editing: connected, keyFirst: true) {
                keySheet = false
                keyConnected()
            }
            .buttonStyle(.automatic)
        }
    }

    /// Start now (docs/design/first-minute-speech.md): "you're set, plus two optional extras", in Settings' grammar
    /// (system.md §3.4: boxes with one control per row, the heading and the footnote outside them).
    ///   the box on top    what dictates now: macOS's recogniser, how it stands before its line (✓ Ready, or a spinner
    ///                     while macOS checks or fetches its files) and the language it listens for as its one control
    ///   Optional          this Mac's speech model (Download with its size; the free space only when it is short) and
    ///                     cloud polish (Add Key…, the agent's way in on the chevron's menu)
    ///   the footnote      where all of it is changed later, under the box it is about
    @ViewBuilder var startNowRows: some View {
        OnbBox { recogniserRow }
        OnbHeading(text: T("onboarding.optional")).padding(.horizontal, OnbMetrics.boxInset)
            .padding(.top, OnbMetrics.sectionGap).padding(.bottom, 4)
        OnbBox {
            localRow
            polishRow
            // an agent at work through the endpoint: its live list, in the box under the row it fills
            AgentSetupProgressView(look: .onboarding).padding(.bottom, 10)
                .onReceive(NotificationCenter.default.publisher(for: CloudStore.changed)) { _ in
                    // an agent connected a key: the row says so as it happens
                    if AgentSetupProgress.shared.active { keyConnected() }
                }
        }
        upgradeStatus.padding(.horizontal, OnbMetrics.boxInset).padding(.top, 10)
        Text(T("onboarding.models.later")).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, OnbMetrics.boxInset).padding(.top, 7)
    }

    /// macOS's recogniser and the one language it hears (no detection), on one row: how it stands before its line,
    /// the language as its one control. The longer word on the language is the row's tooltip.
    var recogniserRow: some View {
        let now = AppleSpeech.code(AppleSpeech.locale())
        let mixed = now.map { AppleSpeech.mixed.contains($0) } ?? false
        let line: (mark: OnbMark, text: String) = {
            switch models.system {
            case .installed?: return (.state(.good), T(mixed ? "onboarding.start.ready.mixed" : "onboarding.start.ready.one"))
            case nil: return (.working, T("onboarding.models.checking"))
            default: return (.working, T("onboarding.start.assets.line"))
            }
        }()
        return OnbRow(image: GlyphTile.brand(.waveform), title: T("onboarding.start.ready.title"), detail: line.text, first: true,
                      help: T(mixed ? "onboarding.start.language.mixed" : "onboarding.start.language.one"), mark: line.mark) {
            if let now {
                ChoicePopup(label: T("onboarding.start.language.title"), choices: models.systemLanguages.map { ($0, endonym($0)) },
                            selection: Binding(get: { now }, set: { models.chooseLanguage($0) }), width: OnbMetrics.control)
            }
        }
    }

    /// This Mac's own speech model, the optional upgrade: what it gets you and the free space in one line, the size once
    /// (on Download) — the founder, 2026-11-21: the size and the free space before anything starts; the free space in
    /// attention ink when it is short. The tooltip names the model and its size.
    var localRow: some View {
        let low = lowSpace
        let free = models.freeMB.map { T("onboarding.models.free", size($0)) }
        return OnbRow(image: GlyphTile.brand(.cpu), title: T("onboarding.local.title"), detail: low ?? localDetail,
                      detailColor: low == nil ? nil : .brandAttnInk, first: true,
                      help: (models.parts.map { "\($0.name) · \(size($0.sizeMB))" } + [free].compactMap { $0 }).joined(separator: "\n"),
                      mark: localMark) {
            upgradeState
        }
    }

    /// "More accurate than macOS, works offline", or what stands in its way (uv, the check, a blocked setup), or that
    /// it is coming down.
    var localDetail: String {
        switch m.speechStep {
        case .needsUV: return T("onboarding.upgrade.needs_uv")
        case .checking: return T("onboarding.models.checking")
        case .blocked: return T(m.blockedCause == .offline ? "onboarding.setup.blocked.title_offline" : "onboarding.setup.blocked.title")
        default:
            guard let p = models.parts.first(where: { $0.kind == .dictation }) else { return T("onboarding.upgrade.detail") }
            let have = p.installed || models.finished.contains(p.id)
            if models.downloading && !have { return T("onboarding.local.downloading") }
            // "than macOS" only where the eval measured it (BlurtCore DictationChoices): every local model it measured beats it
            let what = T(DictationChoice(rawValue: p.id)?.localModel == true ? "onboarding.local.detail" : "onboarding.upgrade.detail")
            // still to come: the room for it on the same line, before anything starts
            if !have, let free = models.freeMB { return T("onboarding.local.with_free", what, size(free)) }
            return what
        }
    }

    /// "Only 3.1 GB free on this Mac", in attention ink: only while the model is still to come and the disk has less
    /// than about twice what is left to fetch, plus the 2 GB the download manager keeps spare (ModelDownloads).
    var lowSpace: String? {
        guard let free = models.freeMB, models.loaded, !models.ready, !models.downloading, models.leftMB > 0,
              free < 2 * models.leftMB + 2048 else { return nil }
        return T("onboarding.local.low_space", size(free))
    }

    /// Cloud polish: what it does and that only text leaves the Mac; the price is its tooltip and the key sheet's.
    /// One control: Add Key… (Change Key… once one is in), the agent's way in on its chevron.
    var polishRow: some View {
        let detail = connected.map { T("onboarding.key.on", CloudStore.name($0)) } ?? T("onboarding.polish.detail")
        let price = ChoiceText.cloudPolishPrice.map { T("onboarding.polish.price", $0.per, $0.amount) }
        return OnbRow(image: GlyphTile.brand(.cloud), title: T("onboarding.polish.title"), detail: detail,
                      help: [T("onboarding.polish.help"), price].compactMap { $0 }.joined(separator: " ")) {
            OnbSplitButton(title: T(connected != nil ? "onboarding.polish.change" : "onboarding.polish.add"),
                           more: T("onboarding.polish.more"), action: { keySheet = true }) {
                // the user's own agent sets it up (agent-setup.md §4): the instruction to copy into it
                Button(M("models.agent.button")) { agentSheet = true }
            }
            .sheet(isPresented: $agentSheet) { AgentSetupSheet { agentSheet = false }.buttonStyle(.automatic) }
        }
    }

    /// The AI service key: the cloud glyph, as in Settings. Connected: which service ("On · DeepSeek").
    var keyRow: some View {
        let detail = connected.map { T("onboarding.key.on", CloudStore.name($0)) } ?? keyCompare
        return VStack(alignment: .leading, spacing: 0) {
            OnbRow(image: GlyphTile.brand(.cloud), title: T("onboarding.key.title"), detail: detail) {
                HStack(spacing: 8) {
                    // the user's own agent sets it up (agent-setup.md §4): the instruction to copy into it
                    AgentSetupButton(look: .onboarding)
                    Button(T(connected != nil ? "onboarding.key.change" : "onboarding.key.add")) { keySheet = true }.controlSize(.small)
                }
            }
            AgentSetupProgressView(look: .onboarding)
                .onReceive(NotificationCenter.default.publisher(for: CloudStore.changed)) { _ in
                    // an agent connected a key: the rows say so as it happens
                    if AgentSetupProgress.shared.active { keyConnected() }
                }
        }
    }

    /// A key was connected (or changed): the rows say so; a Model Studio key recognises speech too, so dictation's model
    /// is read again (macOS 13–15 dictate now).
    func keyConnected() {
        connected = CloudRouting.ranked(CloudStore.connected).first
        speechKey = CloudStore.connected.contains { $0.preset == "dashscope" } || CloudSpeech.Key.has(CloudSpeech.dashScopeModel)
        emit(["event": "onboarding_key", "ready": connected != nil, "service": connected?.preset ?? ""])
        Task { await ModelSetup.shared.load() }
        Dictation.shared.refreshSpeechModels()
    }

    /// The cloud model row's line before a key is in: what a cloud model is used for, what it adds and costs.
    var keyCompare: String {
        ChoiceText.cloudPolishPrice.map { T("onboarding.key.compare", $0.per, $0.amount) } ?? T("onboarding.key.detail")
    }

    /// This Mac's model's one trailing control, in the box's column (outlined, the pop-up's width): Install uv, Try Again,
    /// Download 2.5 GB (Resume with what is left), or Installed; nothing while it is checked or comes down (the line
    /// says so before it, and the bar under the box has Stop).
    @ViewBuilder var upgradeState: some View {
        switch m.speechStep {
        case .needsUV:
            Button { m.installUV() } label: { OnbButtonLabel(T("onboarding.install_uv")) }
                .buttonStyle(SettingsOutlinedButtonStyle()).disabled(m.installingUV)
                .help(OnboardingModel.uvInstallCommand)
        case .checking:
            EmptyView()
        case .blocked:
            Button { m.retrySetup(via: "models") } label: { OnbButtonLabel(T("onboarding.models.retry")) }
                .buttonStyle(SettingsOutlinedButtonStyle()).disabled(m.retrying)
        default:
            if models.ready {
                StateLabel(tone: .good, text: T("onboarding.models.installed"))
            } else if models.downloading || !models.loaded || models.totalMB <= 0 {
                EmptyView()
            } else {
                Button { models.start() } label: {
                    OnbButtonLabel(models.resumable ? T("onboarding.upgrade.resume", size(models.leftMB))
                                                    : T("onboarding.local.download", size(models.totalMB)))
                }
                .buttonStyle(SettingsOutlinedButtonStyle()).disabled(m.online == false)
            }
        }
    }

    /// The local model row's state before its line: a spinner while the Mac is checked or the list is read.
    var localMark: OnbMark? {
        if m.speechStep == .checking { return .working }
        if case .offer = m.speechStep, !models.loaded { return .working }
        return nil
    }

    /// The local models' Download: the whole size, or — with part of it kept from a stopped download — what is left.
    var downloadTitle: String {
        models.resumable ? T("onboarding.upgrade.resume", size(models.leftMB)) : T("onboarding.upgrade.download", size(models.totalMB))
    }

    /// Under the rows, only while it says something: the download's bar, a failure, uv installing.
    @ViewBuilder var upgradeStatus: some View {
        if m.speechStep == .needsUV, m.installingUV {
            HStack(spacing: 6) { BrandSpinnerView(size: 10); Text(T("onboarding.uv.installing")).font(.system(size: 12)).foregroundStyle(.secondary) }
        } else if m.speechStep == .needsUV, m.uvFailed {
            Text(T("onboarding.uv.failed")).font(.system(size: 12)).foregroundStyle(Color.brandErr)
        } else if models.downloading || models.failed {
            modelStatus
        } else if m.speechStep == .blocked, let at = m.retriedAt {
            // Try Again ran and it is still blocked: when (to the second, so a second try visibly refreshes it)
            Text(T(m.blockedCause == .offline ? "onboarding.setup.retried_offline" : "onboarding.setup.retried_error", OnboardingModel.retriedTime(at)))
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    /// No macOS recogniser for this user (macOS 13–15, or a language it doesn't speak): the one key first — with it the
    /// cloud recognises speech, nothing to download (transcribe.py `select`) — then the models to download.
    var classicModels: some View {
        VStack(alignment: .leading, spacing: 0) {
            // two groups, so "nothing is uploaded" and the cloud keys never sit under one line: the cloud first —
            // speech with Aliyun's key (the cloud speech sheet; the founder: Aliyun first for speech, DeepSeek first
            // for polish), then the polish key —, then what downloads to this Mac
            OnbHeading(text: T("onboarding.section.cloud"))
            OnbRow(image: GlyphTile.brand(.waveform), title: T("onboarding.key.cloud.title"),
                   detail: speechKey ? T("onboarding.key.on", CloudStore.presetName("dashscope")) : T("onboarding.key.cloud.detail"),
                   first: true) {
                Button(T(speechKey ? "onboarding.key.change" : "onboarding.key.add")) { speechSheet = true }.controlSize(.small)
            }
            keyRow
            OnbHeading(text: T("onboarding.section.local")).padding(.top, OnbMetrics.sectionGap - 8)
            .sheet(isPresented: $speechSheet) {
                // Model Studio, connected as any service (its key recognises speech): the key first
                CloudServiceSheet(editing: CloudStore.setup.services.first { $0.preset == "dashscope" }, preset: "dashscope", keyFirst: true) {
                    speechSheet = false
                    keyConnected()
                }
                .buttonStyle(.automatic)
            }
            switch m.speechStep {
            case .needsUV:
                OnbNotice(kind: .attention, title: T("onboarding.uv.title"), detail: T("onboarding.uv.needed")) {
                    if m.installingUV {
                        HStack(spacing: 6) { BrandSpinnerView(size: 10); Text(T("onboarding.uv.installing")).font(.system(size: 12)).foregroundStyle(.secondary) }
                            .padding(.top, 2)
                    }
                    if m.uvFailed { Text(T("onboarding.uv.failed")).font(.system(size: 12)).foregroundStyle(Color.brandErr) }
                }
            case .checking:
                OnbNotice(kind: .working, title: T("onboarding.models.checking"), detail: nil)
            case .blocked:
                // the tools or the list: one cause, one sentence; the footer's Try Again (the rows wait for it)
                let offline = m.blockedCause == .offline
                OnbNotice(kind: offline ? .offline : .error,
                          title: T(offline ? "onboarding.setup.blocked.title_offline" : "onboarding.setup.blocked.title"),
                          detail: T(offline ? "onboarding.setup.blocked" : "onboarding.setup.blocked_error")) {
                    if let at = m.retriedAt {
                        Text(T(offline ? "onboarding.setup.retried_offline" : "onboarding.setup.retried_error",
                               OnboardingModel.retriedTime(at)))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
            default:
                modelRows
                modelStatus.padding(.top, 14)
                // dictating in the cloud already: the download is the upgrade, its own button (Next is the primary)
                if models.dictationReady, !models.downloading, !models.ready, models.totalMB > 0 {
                    HStack {
                        Spacer()
                        Button(downloadTitle) { models.start() }
                            .controlSize(.small).disabled(m.online == false)
                    }
                    .padding(.top, 8)
                }
            }
        }
    }

    func kindIcon(_ k: ModelBundle.Kind) -> NSImage {
        switch k {
        case .dictation: return GlyphTile.brand(.characterCursor)
        case .polish: return GlyphTile.brand(.wand)
        case .note: return GlyphTile.brand(.mic)
        case .screenText: return GlyphTile.brand(.textViewfinder)
        }
    }

    /// A model's role in plain words and what it does (its own name is the row's tooltip).
    func kindWords(_ k: ModelBundle.Kind) -> (title: String, what: String) {
        switch k {
        case .dictation: return (T("onboarding.models.kind.dictation"), T("onboarding.models.what.dictation"))
        case .polish: return (T("onboarding.models.kind.polish"), T("onboarding.models.what.polish"))
        case .note: return (T("onboarding.models.kind.note"), T("onboarding.models.what.note"))
        case .screenText: return (T("settings.general.screen_text"), T("settings.general.screen_text.local"))
        }
    }

    @ViewBuilder var modelRows: some View {
        ForEach(Array(models.parts.enumerated()), id: \.element.id) { i, p in
            let have = p.installed || models.finished.contains(p.id)
            // the model's own name is detail: the tooltip, not the row
            let words = kindWords(p.kind)
            OnbRow(image: kindIcon(p.kind), title: words.title, detail: words.what, first: i == 0, help: p.name) {
                modelState(p, have: have)
            }
            .accessibilityElement(children: .combine)
        }
        // what is still to come down, in the sizes' column
        if !models.ready, !models.downloading, models.totalMB > 0 {
            HStack(spacing: 8) {
                Spacer()
                if models.resumable {
                    // a stopped download kept what came down: what is on disk, then what is left
                    Text(T("onboarding.models.kept", size(models.keptMB), size(models.totalMB))).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(T("onboarding.models.left_label")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 8)
                    Text(size(models.leftMB)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                } else {
                    Text(T("onboarding.models.total_label")).font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(size(models.totalMB)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                // and the room for it, before anything starts
                if let free = models.freeMB {
                    Text(T("onboarding.models.free", size(free))).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary).padding(.leading, 8)
                }
            }
            .padding(.top, 8)
            .overlay(alignment: .top) { Divider() }
        }
    }

    /// One trailing element per model: its size while it is to come, a spinner while it comes down, a check once in.
    @ViewBuilder func modelState(_ p: ModelBundle.Part, have: Bool) -> some View {
        if have {
            StateLabel(tone: .good, text: T("onboarding.models.installed"))
        } else if models.current == p.id {
            HStack(spacing: 6) {
                BrandSpinnerView(size: 10)
                Text(size(p.sizeMB)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            .fixedSize()
        } else {
            Text(size(p.sizeMB)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    /// Under the rows: the one bar while the set downloads, the done line, a stop that failed, the Mac offline.
    @ViewBuilder var modelStatus: some View {
        if models.downloading {
            let pr = models.progress
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    if pr.done <= 0 {
                        // nothing has arrived yet (it can take a while to start): a moving bar and "Connecting…",
                        // never a bar stuck at 0
                        ProgressView().progressViewStyle(.linear).tint(Color.brandInk)
                        Text(T("onboarding.models.connecting")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize()
                    } else {
                        ProgressView(value: min(pr.done, pr.total), total: max(pr.total, 1)).tint(Color.brandInk)
                        Text(T("onboarding.models.progress", size(pr.done), size(pr.total)))
                            .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                    Button(T("onboarding.models.stop")) { models.cancel() }.controlSize(.small)
                }
                Text(T("onboarding.models.background")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else if models.ready {
            check(T("onboarding.models.ready"))
        } else if models.failed, let room = models.parts.compactMap({ ModelDownloads.shared.failedText($0.id) }).first {
            // not enough space: how much is needed and free, nothing started; Show Storage
            HStack(spacing: 8) {
                Text(room).font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.brandErr)
                    .fixedSize(horizontal: false, vertical: true)
                Button(T("app.models.show_storage")) { ModelDownloads.showStorage() }.controlSize(.small)
            }
        } else if models.failed {
            VStack(alignment: .leading, spacing: 8) {
                Text(T("onboarding.models.failed")).font(.system(size: 12)).foregroundStyle(Color.brandErr)
                    .fixedSize(horizontal: false, vertical: true)
                if let f = models.fallback {
                    Button(T("onboarding.models.small", size(f.sizeMB))) { models.start(only: [f]) }
                        .controlSize(.small).help(T("onboarding.models.small.help"))
                }
            }
        } else if m.online == false {
            OnbNotice(kind: .offline, title: T("onboarding.models.offline.title"), detail: T("onboarding.models.offline"))
        } else if models.settled {
            // the small model is in: the full set stays on offer, no longer the step's primary
            Button(T("onboarding.models.download")) { models.start() }
        }
    }

    // MARK: 4 try it

    /// Why dictation can't be tried yet (nil: it can).
    enum TryBlock { case permissions, downloading(done: Double, total: Double), noModel, tools, system }

    var tryBlock: TryBlock? {
        if m.tried { return nil }
        if !guide.missing(.dictation).isEmpty { return .permissions }
        // macOS's recogniser: only its language files can still be coming
        if models.startNow, !models.dictationReady, !models.systemReady { return .system }
        // only the recogniser itself blocks trying it: its own bar
        if let p = models.dictationProgress { return .downloading(done: p.done, total: p.total) }
        if models.dictationReady { return nil }
        guard models.loaded || m.speechStep == .blocked else { return nil }        // the list is still being read
        switch SpeechSetup.tryState(dictationReady: false, dictationDownloading: false, step: m.speechStep,
                                    pendingDownloads: !models.pending.isEmpty) {
        case .download: return .noModel
        default: return .tools
        }
    }

    var tryIt: some View {
        VStack(alignment: .leading, spacing: 0) {
            // one place for the practice: the card, or (while it can't be tried) why, in about the card's own size
            if let b = tryBlock {
                tryNotice(b).frame(height: OnboardingView.tryHeight)
            } else {
                practice
            }
            if tryBlock == nil, !m.tried, models.downloading, models.dictationReady, !showsDownloadLine {
                // dictation works already; polish (and the voice-note model) are still coming
                Text(T("onboarding.try.polish_coming", size(models.restMB))).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            // the card, while Cards is on: the one gesture new users missed — one quiet line under the practice (a tip,
            // not a row: the one row of this step is a setting)
            if OnboardingFlow.teachesCard(off: m.off, step: m.step) {
                let caps = KeyCaps.split(hk(.snap))
                HStack(alignment: .center, spacing: 8) {
                    if !caps.isEmpty { KeyCaps(caps) }
                    Text(T("onboarding.try.card.detail")).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14)
                .accessibilityElement(children: .combine)
            }
            // the one setting of the step follows the practice (one column, top down; the room left is under it, not
            // a hole between the card and a row pushed down to the footer)
            loginRow.padding(.top, 18)
            Spacer(minLength: 0)
        }
        .onAppear {
            m.startTry()
            if tryBlock == nil { DispatchQueue.main.async { tryFocused = true } }
        }
        .onDisappear { m.stopTry() }
    }

    /// A notice standing in for the practice card (permissions, the recogniser coming down…): about the card's height.
    static let tryHeight: CGFloat = 150
    /// The card's text inset: the words and the checklist start on one column.
    static let tryInset: CGFloat = 14

    @ViewBuilder func tryNotice(_ b: TryBlock) -> some View {
        switch b {
        case .permissions:
            let names = ListFormatter.localizedString(byJoining: guide.missing(.dictation).map(PermissionGuide.name))
            OnbNotice(kind: .attention, title: T("onboarding.try.needs_permissions"), detail: T("onboarding.try.needs_permissions.detail", names),
                      centered: true)
        case .downloading(let done, let total):
            OnbNotice(kind: .working, title: T("onboarding.try.asr_downloading"), detail: T("onboarding.try.asr_downloading.detail"),
                      centered: true) {
                HStack(spacing: 12) {
                    ProgressView(value: min(done, total), total: max(total, 1)).tint(Color.brandInk)
                    Text(T("onboarding.models.progress", size(done), size(total))).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary).fixedSize()
                }
                .padding(.top, 4)
            }
        case .noModel:
            OnbNotice(kind: .attention, title: T("onboarding.try.no_model"), detail: T("onboarding.try.no_model.detail"), centered: true)
        case .tools:
            OnbNotice(kind: .error, title: T("onboarding.try.blocked"), detail: T("onboarding.try.blocked.detail"), centered: true)
        case .system:
            OnbNotice(kind: .working, title: T("onboarding.start.assets.title"), detail: T("onboarding.start.assets.detail"), centered: true)
        }
    }

    /// The practice card: the box the words land in, then a short checklist under a hairline — first what to do (the
    /// key as a keycap by a hollow ring), swapped in place for "It works" with the ok check once the first dictation
    /// lands; then (double-tap send on) the second item, the double tap as two keycaps, checked once it came. The card
    /// hugs what it holds. Its edge is the inset box's neutral one (Settings' boxes); a soft accent ring only while the
    /// empty box waits for the first dictation, so after it the one coloured thing left is Done.
    var practice: some View {
        let caps = OnboardingView.dictationCaps(m.dictationKey)
        let ringed = tryFocused && !m.tried
        return VStack(alignment: .leading, spacing: 0) {
            TextField(T("onboarding.try.placeholder"), text: $m.tryText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(m.tried ? 1...5 : 2...5)
                .focused($tryFocused)
                .padding(.horizontal, OnboardingView.tryInset).padding(.vertical, 12)
            OnbHairline().padding(.horizontal, 12)
            VStack(alignment: .leading, spacing: 8) {
                if m.tried {
                    tryItem(done: true, caps: nil, text: T("onboarding.try.works"))
                    // the second exercise: the double tap that sends (taught here, before it surprises in a chat)
                    if Dictation.doubleTapSend {
                        tryItem(done: m.sendTried, caps: caps + caps, text: T("onboarding.try.send"))
                    }
                } else {
                    tryItem(done: false, caps: caps,
                            text: T(m.dictationMode == .hold ? "onboarding.try.how.hold" : "onboarding.try.how"))
                }
            }
            .padding(.horizontal, OnboardingView.tryInset).padding(.vertical, 11)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)         // its own height, never stretched to the login row
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        // the focus ring, as macOS draws one: a soft accent halo just outside the edge
        .overlay(RoundedRectangle(cornerRadius: 11.5, style: .continuous).stroke(Color.brandAccent.opacity(0.4), lineWidth: 3)
            .padding(-1.5).opacity(ringed ? 1 : 0))
        .contentShape(Rectangle())
        .onTapGesture { tryFocused = true }
    }

    /// One item of the practice checklist: a hollow ring that becomes the ok check (the shape twin), the keys as
    /// keycaps, one line. Done reads in the primary ink, what is still to do in the secondary.
    func tryItem(done: Bool, caps: [String]?, text: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            StatusDot(tone: done ? .good : .off, diameter: 13)
            if let c = caps, !c.isEmpty { KeyCaps(c) }
            Text(text).font(.system(size: 13)).foregroundStyle(done ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .combine)
        .accessibilityValue(T(done ? "onboarding.try.item_done" : "onboarding.try.item_todo"))
    }
}

/// One permission of the dictation step: its glyph, name and why, then one trailing element — Allowed (with the ok
/// dot), Not allowed (the attention dot; Allow… under the pointer: the footer's Set Up Permissions… is the way for
/// all of them), Turned off with System Settings… (macOS won't ask again), Not needed, or the guide waiting on it.
struct OnbPermissionRow: View {
    var kind: PermissionKind
    var state: Permissions.State
    var first: Bool
    /// the status column's width (OnbStatus): the same on every row of the list
    var slot: CGFloat = OnbStatus.width([])
    @ObservedObject var guide = PermissionGuide.shared
    @State private var hover = false

    /// The word a row says at rest (nil: a button says it — macOS won't ask again).
    static func word(kind: PermissionKind, state: Permissions.State, guide: PermissionGuide) -> String? {
        if guide.running && guide.current == kind { return T("onboarding.perm.waiting") }
        if state == .granted { return T("settings.kit.allowed") }
        if guide.satisfied(kind) { return T("settings.perm.not_needed") }
        return state == .denied ? nil : T("onboarding.perm.missing")
    }

    /// The family's own line glyphs, as every other row of the assistant (one family per surface).
    var icon: BlurtIcon {
        switch kind {
        case .microphone: return .mic
        case .accessibility: return .accessibility
        case .inputMonitoring: return .keyboard
        case .screen: return .screen
        case .fnKey: return .globe
        }
    }

    var why: String {
        switch kind {
        case .microphone: return T("onboarding.perm.why.microphone")
        case .accessibility: return T("onboarding.perm.why.accessibility")
        case .inputMonitoring: return T("onboarding.perm.why.input_monitoring", Dictation.keyInline)
        case .screen: return T("onboarding.perm.why.screen")
        case .fnKey: return T("onboarding.fn.detail")
        }
    }

    var missing: Bool { state != .granted && !guide.satisfied(kind) }

    func allow() { PermissionGuide.shared.start(.all, only: [kind], source: .onboarding) }

    /// the trailing element is a state word (a disc and its word), not a button
    var words: Bool {
        if guide.running && guide.current == kind { return true }
        if state == .granted || guide.satisfied(kind) { return true }
        return state != .denied && !hover
    }

    var body: some View {
        OnbRow(image: GlyphTile.brand(icon), title: PermissionGuide.name(kind), detail: why, first: first) {
            // one status column: a word in the slot's width, its disc at one x on every row; a button ends on the edge
            if words { trailing.frame(width: slot, alignment: .leading) } else { trailing.frame(minWidth: slot, alignment: .trailing) }
        }
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: T("settings.kit.allow")) { if missing { allow() } }
    }

    @ViewBuilder var trailing: some View {
        if guide.running && guide.current == kind {
            HStack(spacing: 6) {
                BrandSpinnerView(size: 10)
                Text(T("onboarding.perm.waiting")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .fixedSize()
        } else if state == .granted {
            StateLabel(tone: .good, text: T("settings.kit.allowed"))
        } else if guide.satisfied(kind) {
            StateLabel(tone: .off, text: T("settings.perm.not_needed"))
        } else if state == .denied {
            // macOS won't ask again: the way back is System Settings, said on the button itself
            HStack(spacing: 8) {
                Text(T("settings.kit.not_allowed")).font(.system(size: 12)).foregroundStyle(Color.brandAttnInk)
                Button(T("settings.kit.system_settings")) { allow() }.controlSize(.small)
            }
            .fixedSize()
        } else if hover {
            Button(T("settings.kit.allow")) { allow() }.controlSize(.small)
        } else {
            StateLabel(tone: .warn, text: T("onboarding.perm.missing"), color: .brandAttnInk)
        }
    }
}

/// The hero side panel (§3.4): Peep on paper (night in dark mode) with a soft mint light behind it — never on the brand
/// gradient (Peep's own body is the gradient: no gradient on gradient). Peep, the 3D clay render in the light set for
/// the panel, turns to say hello on the first steps, then idles (a breath and a blink), and peeps and hops on the last
/// step. It sits a little above the middle, where the eye puts the centre. Flat paper with Reduce Transparency.
struct OnboardingHero: View {
    @ObservedObject var m: OnboardingModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { g in
            ZStack {
                // paper #F3EFE8 → #EDE8E0 (the brand book's backdrop); night #1D1C1B → #151413, the temperature of the
                // dark window beside it (a blue-grey night read as a second, colder surface next to the warm grey page)
                LinearGradient(colors: dark ? [Color(red: 0.114, green: 0.110, blue: 0.106), Color(red: 0.082, green: 0.078, blue: 0.075)]
                                            : [Color(red: 0.953, green: 0.937, blue: 0.910), Color(red: 0.929, green: 0.910, blue: 0.878)],
                               startPoint: .top, endPoint: .bottom)
                if !reduceTransparency {
                    // the mint light has to be seen on paper (at a quarter it was the paper's own colour): the panel is
                    // Peep's place, not an empty margin
                    RadialGradient(colors: [Color(nsColor: BrandColor.srgb(0x61DBBD)).opacity(dark ? 0.20 : 0.42), .clear],
                                   center: .center, startRadius: 0, endRadius: 140)
                        .frame(width: 300, height: 300)
                        .position(x: g.size.width / 2, y: g.size.height * 0.45)
                }
                // (the first step always says hello — also when, with Dictation off, it is the last)
                MascotImage(clip: m.step > 0 && m.step == m.steps - 1 ? .done : .hello, then: .idle, size: 108, backdrop: dark ? .dark : .light)
                    .frame(width: 108, height: 108)
                    .position(x: g.size.width / 2, y: g.size.height * 0.45)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

final class Onboarding: NSObject, NSWindowDelegate {
    static let shared = Onboarding()
    private var window: NSWindow?
    private var model: OnboardingModel?

    /// A config.json that can't be read says nothing about a first run: the assistant isn't shown again for it.
    static var needed: Bool { Config.shared.readable && Config.shared["app.onboarded"] as? Bool != true }

    /// The step the first-run assistant was on when Blurt quit (config app.onboarding_step): the next launch opens it
    /// there. Gone once it is done, skipped or closed.
    static let stepKey = "app.onboarding_step"
    static var resumeStep: Int { min(max(Config.shared[stepKey] as? Int ?? 0, 0), 3) }

    func show(step: Int = 0) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.present(step) } }
    }

    @MainActor
    private func present(_ step: Int) {
        // (a step that isn't there — dictation's, with Dictation off — is the first)
        let step = OnboardingFlow.clamp(step, off: Capability.off)
        if let w = window {
            model?.step = step
            activateApp(); w.makeKeyAndOrderFront(nil); return
        }
        let m = OnboardingModel()
        m.step = step
        m.watchSettings()
        m.watchCapabilities()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: OnboardingModel.heroWidth + OnboardingModel.contentWidth,
                                             height: OnboardingModel.height), styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = T("onboarding.set_up_blurt")
        w.isReleasedWhenClosed = false
        w.delegate = self
        // an ordinary window: screenshots (yours or ours) can show it; our own recordings leave it out by their filter
        m.close = { [weak w] in w?.close() }
        let host = NSHostingController(rootView: OnboardingView(m: m))
        host.sizingOptions = []         // the window keeps its size: centred at that size, not at zero
        w.contentViewController = host
        // the content view sits under the transparent title bar, but the SwiftUI layout keeps out of it (safe area):
        // the window is that much taller, so the whole layout — the footer's buttons included — fits inside it
        let probe = NSRect(x: 0, y: 0, width: 100, height: 100)
        let titleBar = NSWindow.frameRect(forContentRect: probe, styleMask: [.titled, .closable]).height - probe.height
        w.setContentSize(NSSize(width: OnboardingModel.heroWidth + OnboardingModel.contentWidth,
                                height: OnboardingModel.height + titleBar))
        w.center()
        window = w
        model = m
        activateApp()
        w.makeKeyAndOrderFront(nil)
        emit(["event": "onboarding", "step": step])
    }

    func windowWillClose(_ notification: Notification) {
        // a quit closes it too: that is no skip — the next launch opens the assistant again, on the step it was on —
        // and the downloads stop with the app (no "they carry on" line)
        if App.terminating {
            MainActor.assumeIsolated { ModelSetup.shared.shown = false; model?.stopTry() }
            window = nil
            model = nil
            return
        }
        Config.shared.set("app.onboarded", true)     // closing it counts as "skip"
        Config.shared.set(Onboarding.stepKey, nil)
        // the view's onDisappear doesn't come when the window closes: from now on the island says how the models went
        MainActor.assumeIsolated {
            // closed on the first step with Dictation on: what the assistant would have started for it starts now
            model?.startDictationSetup(leaving: true)
            ModelSetup.shared.shown = false
            ModelSetup.shared.closedWhileDownloading()       // "the models carry on in the background · Show"
            // closed while speech couldn't be set up: the one line that says dictation won't work yet, and the way back
            if model?.speechStep == .blocked { Dictation.shared.notSetUp(from: "onboarding_closed") }
            model?.stopTry()
        }
        window = nil
        model = nil
    }

    var windowNumber: Int? { window?.windowNumber }

    /// The Mac is online again (NetworkWatch): an open assistant whose speech setup was blocked tries again.
    func backOnline() { MainActor.assumeIsolated { model?.backOnline() } }

    /// Tests (wp6 `onboardingdone`): Done on the last step — the window closes.
    @MainActor
    func testDone() {
        guard let m = model else { return }
        m.step = m.steps - 1
        m.done()
    }

    /// Tests (`onboarding …` of the test channel): the assistant's buttons, then an "onboarding_state" event.
    @MainActor
    func testCommand(_ arg: String) {
        let a = arg.split(separator: " ").map(String.init)
        guard let m = model else { return emit(["event": "onboarding_state", "shown": false]) }
        switch a.first ?? "state" {
        case "step": m.step = OnboardingFlow.clamp(Int(a.count > 1 ? a[1] : "") ?? m.step, off: m.off)
        // use ID on|off: a switch of the first step
        case "use": if a.count > 2, let c = Capability(rawValue: a[1]) { m.setCapability(c, on: a[2] != "off") }
        case "setup": m.walked = true; PermissionGuide.shared.start(.dictation, source: .onboarding)
        case "download": ModelSetup.shared.start()
        case "stop": ModelSetup.shared.cancel()
        case "warm": m.warmUp()
        case "retry": m.retrySetup(via: "test")
        case "small": if let f = ModelSetup.shared.fallback { ModelSetup.shared.start(only: [f]) }
        case "reload": Task { await ModelSetup.shared.load() }
        case "login": m.openAtLogin = a.count > 1 && a[1] == "on"
        // tried [TEXT…]: as if the first dictation had landed in the Try-it box (TEXT: what it typed there)
        case "tried": m.tried = true; m.tryText = a.dropFirst().joined(separator: " ")
        // sent: as if the double tap that sends came after it (the second item checked)
        case "sent": m.sendTried = true
        case "done": m.done()
        default: break
        }
        let ms = ModelSetup.shared, pr = ms.progress
        emit(["event": "onboarding_state", "shown": true, "step": m.step, "steps": m.steps, "off": m.off.map(\.rawValue).sorted(),
              "dictation_setup": m.dictationSetUp, "uv": m.uv ?? NSNull(), "warm": m.warm ?? NSNull(),
              "missing": PermissionGuide.shared.missing(.dictation).map(\.rawValue), "walked": m.walked, "tried": m.tried, "send_tried": m.sendTried,
              "login": m.openAtLogin, "models": ms.parts.map { "\($0.kind.rawValue):\($0.id):\($0.installed ? "installed" : "missing")" },
              "total_mb": ms.totalMB, "kept_mb": Int(ms.keptMB), "downloading": ms.current ?? NSNull(), "progress": [pr.done, pr.total].map { Double(Int($0)) },
              "failed": ms.failed, "ready": ms.ready, "dictation_ready": ms.dictationReady, "step_state": "\(m.speechStep)",
              "skip_for_now": m.step == 2 && SpeechSetup.pending(m.speechStep, settled: ms.settled, retrying: m.retrying), "list_read": ms.listRead,
              "dictation_progress": ms.dictationProgress.map { [Int($0.done), Int($0.total)] } ?? NSNull(),
              "retrying": m.retrying, "cause": "\(m.blockedCause)", "retried_at": m.retriedAt.map { $0.timeIntervalSince1970 } ?? NSNull()])
    }

    /// Back to the front as it was (the permission guide finished), without changing the step.
    @MainActor
    func bringToFront() {
        guard let w = window else { return }
        activateApp()
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()        // even when macOS keeps the focus on System Settings
    }
}
