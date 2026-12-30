// Settings → Models: speech recognition in the cloud with a key of its own (v1.0.4; one place since 1.1, system.md §3.4).
// The keys live where every other key does — the Cloud services list:
//   CloudSpeechLines  in that list, one line per speech-only connection that has its key (an OpenAI-compatible service —
//                     OpenAI, Groq or any other address —, and a Model Studio key set for speech alone before Cloud
//                     services existed): the cloud glyph, "Vendor · Model", one line (what uses it, its address) and
//                     Edit…. Nothing stands there while none is set: Add Cloud Model…'s Service list ends with
//                     "OpenAI-compatible speech recognition…", which opens this sheet (CloudSpeech.addRequest).
//   the sheet         the service (OpenAI, Groq or another OpenAI-compatible API: base URL and model; or DashScope) and
//                     the API key (kept in the login Keychain, service "Blurt Cloud Speech", account = the model's id; the
//                     field never shows it back). The recognition menu's Custom Model… opens it for Model Studio. How fast
//                     the audio is sent is Advanced's (SpeechPane speedRow): it is every service's.
// A Model Studio or OpenAI key connected under Cloud services (CloudStore) recognises speech too, with nothing to set
// here. Before, these keys only came from the user's shell profile (`export GROQ_API_KEY=…`), which a person who
// doesn't live in a terminal could not set; those variables still work when nothing is set here.
// Which company a recording and a key may go to: docs/design/dictation.md §Who may hear a recording.
//
// transcribe.py still reads the environment: every script the app starts (ScriptRunner) gets the keys set here as
// BLURT_ASR_API_KEY / BLURT_ASR_BASE_URL / BLURT_ASR_MODEL (the OpenAI-compatible service) and DASHSCOPE_API_KEY —
// over whatever the shell exports. Nothing is written to a file or a log.
import AppKit
import Security
import SwiftUI
import BlurtCore

enum CloudSpeech {
    /// the registry's two cloud entries (asr_models.json)
    static let openAIModel = "openai-compatible"
    static let dashScopeModel = "qwen3-asr-flash"

    /// Add Cloud Model…'s "OpenAI-compatible speech recognition…": its sheet closes, this one opens (CloudSpeechLines)
    static let addRequest = Notification.Name("BlurtCloudSpeechAdd")
    /// the Service list's item for it (a value no preset has)
    static let addChoice = "\u{1}speech"
    static var addChoiceTitle: String { Loc.string("speech.cloud.add.choice", table: "Speech") }
    /// offered while no OpenAI-compatible speech key is set (there is one such connection: its Edit… changes it)
    static var addOffered: Bool { !Key.has(openAIModel) }

    enum Service: String, CaseIterable, Identifiable {
        case openai, groq, custom
        var id: String { rawValue }
        var defaultBaseURL: String {
            switch self {
            case .openai: return "https://api.openai.com/v1"
            case .groq: return "https://api.groq.com/openai/v1"
            case .custom: return ""
            }
        }
        /// transcribe.py's own defaults for these services
        var defaultModel: String {
            switch self {
            case .openai: return "gpt-transcribe"      // whisper-1 stops on 2027-02-26
            case .groq: return "whisper-large-v3-turbo"
            case .custom: return ""
            }
        }
        var keyPage: URL? {
            switch self {
            case .openai: return URL(string: "https://platform.openai.com/api-keys")
            case .groq: return URL(string: "https://console.groq.com/keys")
            case .custom: return nil
            }
        }
    }

    /// The OpenAI-compatible service's choices (asr.cloud.openai-compatible = {"service", "base_url", "model"}).
    struct Setup: Equatable {
        var service: Service = .groq
        var baseURL = ""
        var model = ""
        var effectiveBaseURL: String { trimmed(baseURL).isEmpty ? service.defaultBaseURL : trimmed(baseURL) }
        var effectiveModel: String { trimmed(model).isEmpty ? service.defaultModel : trimmed(model) }
        /// enough to send a request: "Other" needs its address and its model
        var complete: Bool { !effectiveBaseURL.isEmpty && !effectiveModel.isEmpty }
    }

    /// the user set one up (its key may be gone since)
    static var configured: Bool { (Config.shared["asr.cloud"] as? [String: Any])?[openAIModel] is [String: Any] }

    /// OpenAI connected under Cloud model APIs: its key recognises speech too, at its own address.
    static var connectedOpenAI: CloudService? { CloudStore.setup.services.first { $0.preset == "openai" } }

    static var setup: Setup {
        let all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        let o = all[openAIModel] as? [String: Any] ?? [:]
        return Setup(service: Service(rawValue: o["service"] as? String ?? "") ?? .groq,
                     baseURL: o["base_url"] as? String ?? "", model: o["model"] as? String ?? "")
    }

    /// DashScope's model (asr.cloud["qwen3-asr-flash"].model; "" = qwen3-asr-flash, the one measured: CloudModels)
    static var dashScopeChoice: String {
        ((Config.shared["asr.cloud"] as? [String: Any])?[dashScopeModel] as? [String: Any])?["model"] as? String ?? ""
    }
    /// Model Studio's speech model by its name ("Qwen3-ASR Flash"; a custom id as typed).
    static var dashScopeTitle: String {
        let id = dashScopeChoice.trimmingCharacters(in: .whitespaces)
        return dashScopeName(id.isEmpty ? CloudModels.defaultID(.speech, provider: "dashscope") : id)
    }

    /// The OpenAI-compatible recogniser as the scripts get it: the service by name ("OpenAI", "Groq"), another address by
    /// its host, and the model it runs.
    static var openAIService: String {
        serviceName(environment()["BLURT_ASR_BASE_URL"] ?? CloudSpeechKeys.shellService(ShellEnv.agentEnvironment()) ?? "")
    }
    static func serviceName(_ address: String) -> String {
        let host = URL(string: address)?.host ?? ""
        let known = Service.allCases.first { !$0.defaultBaseURL.isEmpty && URL(string: $0.defaultBaseURL)?.host == host }
        return known.map { Loc.string("speech.cloud.service.\($0.rawValue)", table: "Speech") } ?? (host.isEmpty ? Loc.string("speech.cloud.service.custom", table: "Speech") : host)
    }
    static var openAIRuns: String { environment()["BLURT_ASR_MODEL"] ?? setup.effectiveModel }

    /// The Model Studio model it runs, by its API's id (the default's when none was picked).
    static var dashScopeRuns: String {
        let id = trimmed(dashScopeChoice)
        return id.isEmpty ? CloudModels.defaultID(.speech, provider: "dashscope") : id
    }

    /// A Model Studio model by its id, as people know it.
    static func dashScopeName(_ id: String) -> String {
        CloudModels.choices(.speech, provider: "dashscope").first { $0.id == id }?.title ?? id
    }

    /// Model Studio is connected under Cloud services: its key is the one speech sends (environment()).
    static var dashScopeConnected: Bool { CloudStore.setup.services.contains { $0.preset == "dashscope" } }

    static func saveDashScope(model: String) {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        let t = trimmed(model) == CloudModels.defaultID(.speech, provider: "dashscope") ? "" : trimmed(model)
        all[dashScopeModel] = t.isEmpty ? nil : ["model": t]
        Config.shared.set("asr.cloud", all)
        invalidate()
    }

    static func save(_ s: Setup) {
        var o: [String: Any] = ["service": s.service.rawValue]
        if !trimmed(s.baseURL).isEmpty { o["base_url"] = trimmed(s.baseURL) }
        if !trimmed(s.model).isEmpty { o["model"] = trimmed(s.model) }
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        all[openAIModel] = o
        Config.shared.set("asr.cloud", all)
        invalidate()
    }

    /// How fast every cloud service hears the audio (asr.cloud.speed; transcribe.py `cloud_speed`): billing is per
    /// second sent. 1x is the default since dictation sends the whole take (2026-10-31: Qwen3-ASR Flash on the
    /// founder's 95 takes, whole, 2.0 % errors at 1x against 3.3 % at 1.5x — docs/design/dictation.md §Cloud
    /// recognition; $0.11 an hour of speech); 1.5x is a third cheaper, 2x halves the cost but errs a lot more
    /// (docs/design/first-minute-speech.md §2.4).
    static let speeds: [Double] = [1.0, 1.5, 2.0]
    static let defaultSpeed = 1.0
    static var speed: Double {
        let v = (Config.shared["asr.cloud"] as? [String: Any])?["speed"] as? Double ?? defaultSpeed
        return speeds.min { abs($0 - v) < abs($1 - v) } ?? defaultSpeed
    }
    /// Its key was removed and no job is on it: the connection goes with it (a job still on it keeps it, without a key,
    /// so its recordings don't move to another company).
    static func forget() {
        Key.write(openAIModel, "")
        if !inUse { clear() }
    }

    /// A job is on the OpenAI-compatible recogniser.
    static var inUse: Bool {
        let models = (Config.shared["asr.models"] as? [String: Any] ?? [:]).values.compactMap { $0 as? String }
        return (models + [Dictation.settings["asr_model"] as? String ?? ""]).contains(openAIModel)
    }

    private static func clear() {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        all[openAIModel] = nil
        Config.shared.set("asr.cloud", all)
        invalidate()
    }

    /// The jobs stay with the company they are on when the services change: OpenAI is about to be removed (its address stays,
    /// without a key), or added while the shell's key serves another company (that one's address is kept).
    static func keepService(removing: CloudService) {
        guard removing.preset == "openai", !configured, inUse else { return }
        let own = removing.effectiveBaseURL
        save(Setup(service: .openai, baseURL: own == Service.openai.defaultBaseURL ? "" : own))
    }
    static func keepService(adding: CloudService) {
        guard adding.preset == "openai", connectedOpenAI == nil, !configured, inUse,
              let now = CloudSpeechKeys.shellService(ShellEnv.agentEnvironment()),
              !CloudSpeechKeys.sameService(now, adding.effectiveBaseURL) else { return }
        save(now == Service.groq.defaultBaseURL ? Setup(service: .groq) : Setup(service: .custom, baseURL: now))
    }

    /// A job is on a connection whose key is gone, and OpenAI is connected or the shell has a key: until 1.5.2 the recordings
    /// went there in its place. Asked once (CloudSpeechAsk); a yes makes it so (`useReplacement`).
    static var displaced: Bool {
        guard configured, inUse, environment()["BLURT_ASR_API_KEY"] == nil, let other = replacement else { return false }
        let now = setup.effectiveBaseURL
        return !CloudSpeechKeys.sameService(now, other)
            && !(CloudSpeechKeys.shellService(ShellEnv.agentEnvironment()).map { CloudSpeechKeys.sameService($0, now) } ?? false)
    }
    /// Who hears the recordings once that connection is gone.
    static var replacement: String? {
        connectedOpenAI.flatMap { CloudStore.hasKey($0) ? $0.effectiveBaseURL : nil } ?? CloudSpeechKeys.shellService(ShellEnv.agentEnvironment())
    }
    static func useReplacement() {
        clear()
        Dictation.shared.refreshSpeechModels()
    }

    static func setSpeed(_ v: Double) {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        all["speed"] = v
        Config.shared.set("asr.cloud", all)
    }
    /// "1" / "1.5" / "2": the strings' suffix
    static func speedKey(_ v: Double) -> String { v == 1.5 ? "15" : String(Int(v)) }

    // MARK: what the scripts get

    /// For a process that may run transcribe.py without the keys (an agent): the one company it may use.
    static var only: [String: String] { environment().filter { $0.key == "BLURT_ASR_ONLY" } }

    private static let lock = NSLock()
    private static var cached: [String: String]?

    /// The variables transcribe.py reads, for the keys set here (empty when none is).
    static func environment() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        var env: [String: String] = [:]
        let services = CloudStore.setup.services
        // a key no request can carry (stray "ç" from ⌥C, a space) is never sent: the other key, if any, is
        func usable(_ k: String?) -> String? { k.flatMap { CloudKeyCheck.problem($0) == nil ? $0 : nil } }
        let own = usable(Key.read(openAIModel)), openAI = connectedOpenAI, openAIKey = openAI.flatMap { usable(CloudStore.key($0)) }
        let source = CloudSpeechKeys.source(own: configured ? setup.effectiveBaseURL : nil, ownKey: own != nil,
                                            openAI: openAIKey == nil ? nil : openAI?.effectiveBaseURL)
        // one company at a time: no other company's key in the user's shell takes its place either (transcribe.py env_keys)
        if let only = configured || own != nil ? setup.effectiveBaseURL : openAI?.effectiveBaseURL { env["BLURT_ASR_ONLY"] = only }
        if source == .own, let k = own {
            let s = setup
            env["BLURT_ASR_API_KEY"] = k
            if !s.effectiveBaseURL.isEmpty { env["BLURT_ASR_BASE_URL"] = s.effectiveBaseURL }
            if !s.effectiveModel.isEmpty { env["BLURT_ASR_MODEL"] = s.effectiveModel }
        } else if source == .openAI, let o = openAI, let k = openAIKey {
            // OpenAI connected under Settings → Models → Cloud services: its key recognises speech too (its own
            // address; the model picked here for OpenAI, else its default — whisper-1 through a relay)
            let s = setup
            env["BLURT_ASR_API_KEY"] = k
            env["BLURT_ASR_BASE_URL"] = o.effectiveBaseURL
            env["BLURT_ASR_MODEL"] = s.service == .openai && !s.model.trimmingCharacters(in: .whitespaces).isEmpty
                ? s.effectiveModel
                : CloudSpeechKeys.sameService(o.effectiveBaseURL, Service.openai.defaultBaseURL) ? Service.openai.defaultModel : "whisper-1"
        }
        // Volcengine Speech: its App ID and Access Token, one Keychain item (VolcengineSpeech) — only a pair that can be
        // sent; a value that isn't one is left out (the model then isn't offered: transcribe.py needs both)
        if let v = services.first(where: { $0.preset == VolcengineSpeech.preset }),
           let pair = VolcengineSpeech.split(CloudStore.Key.read(v.id)),
           VolcengineSpeech.problem(appID: pair.appID, token: pair.token) == nil {
            env[VolcengineSpeech.appIDVariable] = pair.appID
            env[VolcengineSpeech.tokenVariable] = pair.token
        }
        // DashScope: Model Studio's key under Cloud services (one key: first-minute-speech.md §4.3), else the key set
        // for speech alone, at that service's address (Singapore for an international account). Cloud services first:
        // the key the user last pasted and tested there must be the one dictation sends (2026-10-31: an older
        // speech-only key with stray characters won, so Test passed and every take failed)
        let ms = services.first { $0.preset == "dashscope" }
        if let k = usable(ms.flatMap({ CloudStore.Key.read($0.id) })) ?? usable(Key.read(dashScopeModel)) {
            env["DASHSCOPE_API_KEY"] = k
            if !dashScopeChoice.isEmpty { env["DASHSCOPE_ASR_MODEL"] = dashScopeChoice }
            if let m = ms, m.effectiveBaseURL != CloudPreset.preset("dashscope")?.endpoint(.china)?.baseURL {
                env["DASHSCOPE_BASE_URL"] = m.effectiveBaseURL
            }
        }
        cached = env
        return env
    }

    /// The keys changed (saved, removed, a service connected): read again next time. A speech server Blurt started
    /// already holds the old ones in its environment — when what it would get now differs, it is ended and warmed
    /// again, so the next take sends the key the user just saved (2026-10-31: Test passed on the new key while the
    /// server kept sending the old one).
    static func invalidate() {
        lock.lock(); let before = cached; cached = nil; lock.unlock()
        guard let before else { return }
        DispatchQueue.global(qos: .utility).async {
            guard environment() != before else { return }
            DispatchQueue.main.async { VoiceInput.restartForNewKeys() }
        }
    }

    // MARK: Test (CloudSpeechCheck)

    /// Settings' Test: `transcribe.py check-cloud` — a short spoken clip to the service as dictation would send it,
    /// with these choices; a key typed and not saved yet goes on stdin (never on the command line or in a log), else
    /// the saved one (from the environment, as every script gets it). `done` on the main queue. UI-free: the cloud
    /// settings can move without it.
    static func check(modelID: String, typedKey: String, setup: Setup, dsModel: String, inherited: Bool = false,
                      done: @escaping (CloudSpeechCheck.Result) -> Void) {
        guard let typed = CloudSpeechCheck.clean(typedKey) else { return done(.failed("speech.cloud.check.bad_key")) }
        guard typed.isEmpty else { return run(modelID, ["key": typed], setup, dsModel, done) }
        // the saved key goes only to the service it was typed for
        if modelID == openAIModel, !CloudSpeechKeys.sameService(self.setup.effectiveBaseURL, setup.effectiveBaseURL) {
            return done(.failed("speech.cloud.check.no_key"))
        }
        // the key is Cloud services' (Model Studio connected there): the scripts already have it
        if inherited { return run(modelID, [:], setup, dsModel, done) }
        // the saved key: read off the main thread (a Keychain read can wait for macOS to ask)
        DispatchQueue.global(qos: .userInitiated).async {
            let saved = Key.read(modelID) ?? (modelID == dashScopeModel ? DictationCloud.Key.read(.dashscope) : nil) ?? ""
            DispatchQueue.main.async {
                if saved.isEmpty { return done(.failed("speech.cloud.check.no_key")) }
                if CloudSpeechCheck.clean(saved) == nil { return done(.failed("speech.cloud.check.bad_key")) }
                run(modelID, [:], setup, dsModel, done)
            }
        }
    }

    private static func run(_ modelID: String, _ key: [String: String], _ setup: Setup, _ dsModel: String,
                            _ done: @escaping (CloudSpeechCheck.Result) -> Void) {
        var given = key
        if modelID == openAIModel {
            given["base_url"] = setup.effectiveBaseURL
            given["model"] = setup.effectiveModel
        } else if !dsModel.trimmingCharacters(in: .whitespaces).isEmpty {
            given["model"] = dsModel.trimmingCharacters(in: .whitespaces)
        }
        let body = try? JSONSerialization.data(withJSONObject: given)
        Scripts.call("transcribe.py", ["check-cloud", "--model-id", modelID], stdin: body, timeout: 45) { r in
            switch r {
            case .success(let o): done(CloudSpeechCheck.result(o))
            case .failure(let f): done(.failed(CloudSpeechCheck.sentence(f.code)))
            }
        }
    }

    /// Settings' Test for Volcengine Speech: the same short clip through `transcribe.py check-cloud`, with an App ID and
    /// Access Token typed and not saved yet on stdin (never on the command line or in a log), else the saved pair (from
    /// the environment, as every script gets it). `done` on the main queue.
    static func checkVolcengine(appID: String, token: String, done: @escaping (CloudSpeechCheck.Result) -> Void) {
        let given: [String: String] = token.isEmpty ? [:] : ["app_id": appID, "token": token]
        let body = try? JSONSerialization.data(withJSONObject: given)
        Scripts.call("transcribe.py", ["check-cloud", "--model-id", VolcengineSpeech.modelID], stdin: body, timeout: 45) { r in
            switch r {
            case .success(let o): done(CloudSpeechCheck.result(o))
            case .failure(let f): done(.failed(CloudSpeechCheck.sentence(f.code)))
            }
        }
    }

    /// At launch: every script the app starts gets the keys (ScriptRunner.extraEnvironment).
    static func install() { ScriptRunner.extraEnvironment = { CloudSpeech.environment() } }

    // MARK: the key (login Keychain)

    enum Key {
        static let service = "Blurt Cloud Speech"
        /// test builds (test commands) keep keys in memory: they never touch the login Keychain
        private static var testKeys: [String: String] = [:]
        private static var testing: Bool { ProcessInfo.processInfo.environment["BLURT_TEST_COMMANDS"] == "1" }

        private static func query(_ account: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        }

        static func read(_ account: String) -> String? {
            if testing { return testKeys[account] }
            var q = query(account)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
                  let k = String(data: d, encoding: .utf8), !k.isEmpty else { return nil }
            return k
        }

        @discardableResult
        static func write(_ account: String, _ key: String) -> Bool {
            defer { CloudSpeech.invalidate() }
            let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if testing { testKeys[account] = k.isEmpty ? nil : k; return true }
            // deleted only when asked to (an empty key); a new key replaces the old one in place, so a failed write
            // (a locked Keychain, an item another signature made) never loses the key that was there
            guard !k.isEmpty else {
                let r = SecItemDelete(query(account) as CFDictionary)
                return r == errSecSuccess || r == errSecItemNotFound
            }
            let update = SecItemUpdate(query(account) as CFDictionary, [kSecValueData as String: Data(k.utf8)] as CFDictionary)
            guard update == errSecItemNotFound else { return update == errSecSuccess }
            var q = query(account)
            q[kSecValueData as String] = Data(k.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecAttrLabel as String] = "Blurt Cloud Speech (\(account))"
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }

        static func has(_ account: String) -> Bool { read(account) != nil }
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
}

/// Loc.t for the Speech table
private func S(_ key: String, _ args: CVarArg...) -> String {
    let fmt = Loc.string(key, table: "Speech")
    return args.isEmpty ? fmt : String(format: fmt, locale: Loc.locale, arguments: args)
}

/// One cloud service's sheet: the OpenAI-compatible one has a service, an address and a model; DashScope a model and a
/// key — none when Model Studio is connected under Cloud services, whose key it uses (then it is the recognition menu's
/// Custom Model…). Nothing changes until Done; Done with a new key restarts the recognition server when a job uses this
/// service.
struct CloudSpeechSheet: View {
    let modelID: String
    let title: String
    /// the recognition menu's Custom Model…: a Model Studio model by its ID, typed (the menu has the listed ones)
    let byID: Bool
    var close: (_ saved: Bool) -> Void
    /// the pop-ups' width: a model with its "(default)" ("whisper-large-v3-turbo (default)") whole, in both languages
    static let field: CGFloat = 300
    @State private var setup = CloudSpeech.setup
    @State private var dsModel: String
    @State private var key = ""
    @State private var stored: Bool
    /// Test's answer (nil: not run); `testing` while it runs
    @State private var checked: CloudSpeechCheck.Result?
    @State private var testing = false

    init(modelID: String, title: String, byID: Bool = false, close: @escaping (_ saved: Bool) -> Void) {
        self.modelID = modelID
        self.title = title
        self.byID = byID
        let now = CloudSpeech.dashScopeChoice
        let listed = CloudModels.choices(.speech, provider: "dashscope").contains { $0.id == now }
        _dsModel = State(initialValue: byID && listed ? "" : now)
        self.close = close
        _stored = State(initialValue: CloudSpeech.Key.has(modelID))
    }

    private var openAI: Bool { modelID == CloudSpeech.openAIModel }
    /// Model Studio connected under Cloud services: its key is the one sent (CloudSpeech.environment)
    private var keyElsewhere: Bool { modelID == CloudSpeech.dashScopeModel && CloudSpeech.dashScopeConnected }
    /// The saved key is this service's: another service or address needs its own.
    private var keyFits: Bool {
        stored && (!openAI || CloudSpeechKeys.sameService(CloudSpeech.setup.effectiveBaseURL, setup.effectiveBaseURL))
    }
    /// OpenAI connected under Cloud model APIs, and OpenAI picked here: that key is used.
    private var connected: CloudService? {
        guard openAI, !keyFits, let s = CloudSpeech.connectedOpenAI, CloudStore.hasKey(s),
              CloudSpeechKeys.sameService(s.effectiveBaseURL, setup.effectiveBaseURL) else { return nil }
        return s
    }
    private var hasKey: Bool { keyFits || keyElsewhere || connected != nil }
    private var typed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var keyPage: URL? {
        openAI ? setup.service.keyPage : URL(string: "https://bailian.console.aliyun.com/")
    }
    /// a Model Studio model typed under Custom… (not one of the picker's)
    private var customDashScope: Bool {
        let m = dsModel.trimmingCharacters(in: .whitespaces)
        return !openAI && !m.isEmpty && !CloudModels.choices(.speech, provider: "dashscope").contains { $0.id == m }
    }
    private var noID: Bool { byID && dsModel.trimmingCharacters(in: .whitespaces).isEmpty }
    private var canSave: Bool { !noID && (hasKey || !typed.isEmpty) && (!openAI || setup.complete) }
    private var note: String {
        if byID { return S("speech.cloud.custom.note") }
        return S("speech.cloud.sheet.note")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(note)
                .font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            form.padding(.top, 16)
            HStack(spacing: 10) {
                Button(T("dictation.cloud.test")) { test() }
                    .disabled(testing || noID || (!hasKey && typed.isEmpty) || (openAI && !setup.complete))
                if testing { BrandSpinnerView(size: 12) }
                if let c = checked, !testing {
                    Group {
                        switch c {
                        case .ok(let ms, let heard):
                            Text(heard ? T("dictation.cloud.check.ok", String(format: "%.1f", Double(ms) / 1000))
                                       : S("speech.cloud.check.ok_silent", String(format: "%.1f", Double(ms) / 1000)))
                                .foregroundStyle(Color.brandOk)
                        case .failed(let k):
                            Text(S(k)).foregroundStyle(Color.brandErr)
                        }
                    }
                    .font(.system(size: SettingsMetrics.detailSize)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(T("dictation.cloud.cancel")) { close(false) }.keyboardShortcut(.cancelAction)
                Button(byID ? M("models.custom.save") : T("dictation.cloud.done")) { save() }.keyboardShortcut(.defaultAction).disabled(!canSave || testing)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    var form: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            if openAI {
                GridRow {
                    label("dictation.cloud.service")
                    ChoicePopup(label: T("dictation.cloud.service"),
                                choices: CloudSpeech.Service.allCases.map { ($0, S("speech.cloud.service.\($0.rawValue)")) },
                                selection: Binding(get: { setup.service }, set: {
                                    // that service's own default and address; the last answer was another's
                                    if $0 != setup.service { setup.model = ""; setup.baseURL = ""; checked = nil }
                                    setup.service = $0
                                }), width: Self.field)
                }
                GridRow {
                    label("dictation.cloud.base_url")
                    TextField(setup.service.defaultBaseURL.isEmpty ? "https://…/v1" : setup.service.defaultBaseURL, text: $setup.baseURL)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    label("dictation.cloud.model")
                    CloudModelPicker(label: T("dictation.cloud.model"), job: .speech, provider: setup.service.rawValue, model: $setup.model, width: Self.field)
                        .id("speech-\(setup.service.rawValue)")
                }
            } else {
                GridRow {
                    label("dictation.cloud.model")
                    if byID {
                        TextField(T("dictation.cloud.model.custom.placeholder"), text: $dsModel).textFieldStyle(.roundedBorder)
                    } else {
                        CloudModelPicker(label: T("dictation.cloud.model"), job: .speech, provider: "dashscope", model: $dsModel, width: Self.field)
                    }
                }
            }
            if !keyElsewhere, connected == nil { keyRow }
        }
    }

    var keyRow: some View {
        GridRow {
            label("dictation.cloud.key")
            VStack(alignment: .leading, spacing: 5) {
                SecureField(keyFits ? T("dictation.cloud.key.stored") : T("dictation.cloud.key.placeholder"), text: $key)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 12) {
                    if let u = keyPage { TextLinkButton(S("speech.cloud.key.get")) { NSWorkspace.shared.open(u) } }
                    if keyFits {
                        TextLinkButton(T("dictation.cloud.key.forget"), tint: .secondary) {
                            if openAI { CloudSpeech.forget() } else { CloudSpeech.Key.write(modelID, "") }
                            stored = false
                            key = ""
                            emit(["event": "speech_cloud", "action": "forget_key", "model": modelID])
                        }
                    }
                }
                .font(.system(size: SettingsMetrics.detailSize))
                .padding(.leading, SettingsMetrics.fieldTextInset)      // under the field's text, not its outline
            }
        }
    }

    func label(_ k: String) -> some View { Text(T(k)).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.trailing) }

    func test() {
        testing = true
        emit(["event": "speech_cloud", "action": "test", "model": modelID])
        check { r in
            testing = false
            checked = r
            emit(["event": "speech_cloud", "action": "tested", "model": modelID, "ok": { if case .ok = r { return true }; return false }()])
        }
    }

    /// With the key typed here, else the one it would run with.
    private func check(_ done: @escaping (CloudSpeechCheck.Result) -> Void) {
        CloudSpeech.check(modelID: modelID, typedKey: typed.isEmpty ? connected.flatMap { CloudStore.key($0) } ?? key : key, setup: setup,
                          dsModel: dsModel, inherited: keyElsewhere && !stored, done: done)
    }

    func save() {
        // a key with characters no key has (what ⌥C types, "ç", after the founder's key): not kept, said here
        guard let k = CloudSpeechCheck.clean(key) else { checked = .failed("speech.cloud.check.bad_key"); return }
        // a service or model Blurt didn't test (OpenAI, Groq, another address; a Model Studio id typed under Custom…):
        // saved only once its clip comes back (Settings → Models' Custom Model rule, docs/design/first-minute-speech.md
        // §10.5) — a model the service won't take this way says so here, not at the first dictation
        if (openAI || byID || customDashScope) && (!k.isEmpty || hasKey) {
            testing = true
            check { r in
                testing = false
                checked = r
                emit(["event": "speech_cloud", "action": "save_tested", "model": modelID, "ok": { if case .ok = r { return true }; return false }()])
                // an answer with no words for a clip that has some isn't a recogniser: said, not saved
                if case .ok(_, heard: true) = r { commit(k) }
            }
            return
        }
        commit(k)
    }

    private func commit(_ k: String) {
        // another service: the saved key goes before the address changes, so it is never sent there
        if openAI, stored, !keyFits, !CloudSpeech.Key.write(modelID, "") { checked = .failed("speech.cloud.check.keychain"); return }
        if openAI { CloudSpeech.save(setup) }
        if !openAI, dsModel != CloudSpeech.dashScopeChoice { CloudSpeech.saveDashScope(model: dsModel) }
        if !k.isEmpty, !CloudSpeech.Key.write(modelID, k) { stored = CloudSpeech.Key.has(modelID); checked = .failed("speech.cloud.check.keychain"); return }
        emit(["event": "speech_cloud", "action": "save", "model": modelID, "service": openAI ? setup.service.rawValue : "dashscope",
              "key": !k.isEmpty])
        close(true)
    }
}

// MARK: - In the Cloud services list

/// The speech-only connections, as lines of the Cloud services list (CloudServicesSection puts them after the services):
/// one per connection whose key is set here — an OpenAI-compatible service, and a Model Studio key set for speech alone
/// while Model Studio isn't connected there —, each like a service's line: the cloud glyph, "Vendor · Model", one line
/// (what uses it, its address) and Edit…. None while none is set: Add Cloud Model…'s last item adds one.
struct CloudSpeechLines: View {
    @ObservedObject private var speech = SpeechModel.shared
    @ObservedObject private var d = DictationModels.shared
    @ObservedObject private var ui = CloudModelsUI.shared
    /// the connections whose key is set here (read off the main thread: a Keychain read can wait)
    @State private var own: Set<String> = []
    @State private var editing: SheetID?

    var body: some View {
        _ = ui.tick
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown, id: \.self) { line($0) }
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: CloudSpeech.addRequest)) { _ in
            // after Add Cloud Model's sheet has gone: one sheet at a time
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { editing = SheetID(id: CloudSpeech.openAIModel) }
        }
        .onAppear {
            // screenshots: open one connection's sheet with the page
            if let id = ProcessInfo.processInfo.environment["BLURT_TEST_SPEECH_CLOUD_SHEET"] { editing = SheetID(id: id) }
        }
        .sheet(item: $editing) { s in
            CloudSpeechSheet(modelID: s.id, title: own.contains(s.id) ? title(s.id) : S("speech.cloud.add.title")) { saved in
                editing = nil
                Task { await refresh() }
                guard saved else { return }
                // a job already on this service: its server started with the old key — the next take starts a new one
                let m = SpeechModel.shared
                let inUse = ASRPurpose.allCases.contains { (m.state?.selected[$0.rawValue] ?? nil) == s.id }
                    || DictationModels.shared.asr?.selected == s.id
                if inUse { VoiceInput.endUnresponsiveServer(why: "cloud_key") }
                Task { await m.load() }
            }
            .buttonStyle(.automatic)
        }
    }

    var shown: [String] {
        var out: [String] = []
        if own.contains(CloudSpeech.openAIModel) { out.append(CloudSpeech.openAIModel) }
        if own.contains(CloudSpeech.dashScopeModel) && !CloudSpeech.dashScopeConnected { out.append(CloudSpeech.dashScopeModel) }
        return out
    }

    func refresh() async {
        let ids = [CloudSpeech.openAIModel, CloudSpeech.dashScopeModel]
        let set = await Task.detached(priority: .userInitiated) { Set(ids.filter { CloudSpeech.Key.has($0) }) }.value
        own = set
    }

    /// "Groq · whisper-large-v3-turbo", "Alibaba Cloud Model Studio · Qwen3-ASR Flash": the vendor, then the model.
    func title(_ id: String) -> String {
        if id == CloudSpeech.dashScopeModel { return S("speech.cloud.line.title", CloudStore.presetName("dashscope"), CloudSpeech.dashScopeTitle) }
        let s = CloudSpeech.setup
        let vendor = s.service == .custom ? (URL(string: s.effectiveBaseURL)?.host ?? S("speech.cloud.service.custom"))
            : S("speech.cloud.service.\(s.service.rawValue)")
        return s.effectiveModel.isEmpty ? vendor : S("speech.cloud.line.title", vendor, s.effectiveModel)
    }

    /// What uses it ("Used for Dictation" / "Not in use"), then where the audio goes (its host), and that it only
    /// recognises speech.
    func detail(_ id: String) -> String {
        var uses: [String] = []
        if d.asr?.selected == id { uses.append(SettingsCatalog.entry("speech.dictation").map(SettingsCatalog.title) ?? "") }
        for p in ASRPurpose.allCases where (speech.state?.selected[p.rawValue] ?? nil) == id { uses.append(p.title) }
        var parts = [uses.isEmpty ? M("models.service.unused")
                     : M("models.service.uses", CloudServiceUse.list(uses.filter { !$0.isEmpty }, chinese: Loc.isChinese))]
        if id == CloudSpeech.openAIModel, let h = URL(string: CloudSpeech.setup.effectiveBaseURL)?.host { parts.append(h) }
        parts.append(S("speech.cloud.line.only"))
        if speech.localOnly { parts = [S("speech.cloud.off")] }
        return parts.joined(separator: " · ")
    }

    func line(_ id: String) -> some View {
        SettingsLine(flashID: "speech_cloud_" + id) {
            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .center, spacing: SettingsMetrics.iconGap) {
                    SettingsIcon("cloud")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(id)).font(.system(size: SettingsMetrics.titleSize)).lineLimit(1).truncationMode(.middle)
                            .gridProbe(.iconText, title(id))
                        Text(detail(id)).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(M("models.service.edit")) { editing = SheetID(id: id) }
                    .buttonStyle(SettingsOutlinedButtonStyle())
                    .gridProbe(.trailing, title(id))
            }
        }
    }
}
