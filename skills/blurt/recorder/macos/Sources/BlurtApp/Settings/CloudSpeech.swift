// Speech recognition in the cloud: which service hears each job, and what the scripts are given for it. The services and
// their keys are Settings → Models & API's one list (CloudStore; the add window: CloudServicesPane), whatever they are for:
//   Model Studio, Volcengine Speech   recognisers of their own ("qwen3-asr-flash", "volcengine-seedasr")
//   any OpenAI-compatible service     a model id that names it, "cloud:<service id>:<model>" (BlurtCore CloudSpeechModels),
//                                     so each job has its own and none moves another's recordings
//   "openai-compatible"               the keys a shell profile exports (`export GROQ_API_KEY=…`); until 1.5.2 also the app's
//                                     one speech-only connection, which `moveToServices` puts in the list
// Which company a recording and a key may go to: docs/design/dictation.md §Who may hear a recording.
//
// transcribe.py reads the environment: every script the app starts (ScriptRunner) gets the services as BLURT_ASR_SERVICES,
// DASHSCOPE_API_KEY and Volcengine's pair, over whatever the shell exports. Nothing is written to a file or a log.
import AppKit
import Security
import BlurtCore

enum CloudSpeech {
    /// the registry's two cloud entries (asr_models.json)
    static let openAIModel = "openai-compatible"
    static let dashScopeModel = "qwen3-asr-flash"

    enum Service: String, CaseIterable {
        case openai, groq, custom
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
    }

    /// The OpenAI-compatible service's choices (asr.cloud.openai-compatible = {"service", "base_url", "model"}).
    struct Setup: Equatable {
        var service: Service = .groq
        var baseURL = ""
        var model = ""
        var effectiveBaseURL: String { trimmed(baseURL).isEmpty ? service.defaultBaseURL : trimmed(baseURL) }
        var effectiveModel: String { trimmed(model).isEmpty ? service.defaultModel : trimmed(model) }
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
    /// Who hears the audio of a model by its id ("cloud:groq:…"): the service's name; nil: it was removed.
    static func service(of id: String) -> String? {
        CloudSpeechModels.parts(id).flatMap { p in CloudStore.setup.service(p.service) }.map(CloudStore.name)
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
        return id.isEmpty ? CloudModels.dashScopeDefault : id
    }

    /// A Model Studio model by its id, as people know it.
    static func dashScopeName(_ id: String) -> String {
        CloudModels.dashScope.first { $0.id == id }?.title ?? id
    }

    /// Model Studio is connected under Cloud services: its key is the one speech sends (environment()).
    static var dashScopeConnected: Bool { CloudStore.setup.services.contains { $0.preset == "dashscope" } }

    static func saveDashScope(model: String) {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        let t = trimmed(model) == CloudModels.dashScopeDefault ? "" : trimmed(model)
        all[dashScopeModel] = t.isEmpty ? nil : ["model": t]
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
    /// A job is on the OpenAI-compatible recogniser.
    static var inUse: Bool {
        let models = (Config.shared["asr.models"] as? [String: Any] ?? [:]).values.compactMap { $0 as? String }
        return (models + [Dictation.settings["asr_model"] as? String ?? ""]).contains(openAIModel) || backendOpenAI
    }
    /// asr.backend "openai", set by hand in config.json: every job without a model of its own is on it (transcribe.py is_auto).
    private static var backendOpenAI: Bool { Config.shared["asr.backend"] as? String == "openai" && Config.shared["asr.auto"] as? Bool != true }

    /// The ids a new service can't have: the services there, and those a speech job still names after its service was
    /// removed — its recordings must not go to whoever is added next.
    static var takenIDs: Set<String> {
        let jobs = (Config.shared["asr.models"] as? [String: Any] ?? [:]).values.compactMap { $0 as? String } + [Dictation.settings["asr_model"] as? String ?? ""]
        return Set(CloudStore.setup.services.map(\.id) + jobs.compactMap { CloudSpeechModels.parts($0)?.service })
    }

    private static func clear() {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        all[openAIModel] = nil
        Config.shared.set("asr.cloud", all)
        invalidate()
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
    /// → the recogniser the jobs are on now
    static func useReplacement() -> String {
        clear()
        var id = openAIModel
        if let o = connectedOpenAI, CloudStore.hasKey(o) {
            id = CloudSpeechModels.id(service: o.id, model: openAISpeech(o))
            moveJobs(to: id)
        }
        settled()       // also on the shell's key: a yes to that one is not taken back once OpenAI's can be read
        Dictation.shared.refreshSpeechModels()
        return id
    }

    /// The model speech used on the connected OpenAI: the one picked for it, else its default (whisper-1 through a relay).
    private static func openAISpeech(_ o: CloudService) -> String {
        if backendOpenAI, let m = Config.shared["asr.model"] as? String, CloudCustom.validModelID(trimmed(m)) { return trimmed(m) }
        let s = setup
        return s.service == .openai && !trimmed(s.model).isEmpty ? s.effectiveModel : CloudSpeechModels.known(o).first ?? "whisper-1"
    }

    /// The jobs on "openai-compatible" go on this model.
    private static func moveJobs(to id: String) {
        if Dictation.settings["asr_model"] as? String == openAIModel { Dictation.set("asr_model", id) }
        var models = Config.shared["asr.models"] as? [String: Any] ?? [:]
        guard backendOpenAI || models.values.contains(where: { $0 as? String == openAIModel }) else { return }
        models = models.mapValues { $0 as? String == openAIModel ? id : $0 }
        if backendOpenAI { for p in ASRPurpose.allCases where models[p.rawValue] == nil { models[p.rawValue] = id } }
        Config.shared.set("asr.models", models)
    }

    /// Once: the speech-only connections of 1.5.2 and before become services of the list, with their keys, and the jobs on them
    /// follow. At launch, and again before a script runs while a key couldn't be read (a locked Keychain).
    static func moveToServices() {
        pending = false
        guard Config.shared.readable else { return }
        if let k = usable(Key.read(dashScopeModel)) {
            if let there = CloudStore.setup.services.first(where: { $0.preset == "dashscope" }) {
                // listed already, by this key or one of its own: one item, so Remove removes it
                if CloudStore.Key.read(there.id) != nil || CloudStore.Key.write(there.id, k) && CloudStore.Key.read(there.id) == k { Key.write(dashScopeModel, "") }
            } else {
                // it was for speech alone: no text job starts using it
                let added = CloudService(id: "dashscope", preset: "dashscope", region: .china)
                var s = CuratedPin.others(CloudStore.setup, adding: added, except: nil, connected: CloudStore.connected, list: CuratedModels.list)
                s.services.append(added)
                if CloudStore.Key.write("dashscope", k), CloudStore.Key.read("dashscope") == k {
                    CloudStore.save(s)
                    CloudStore.invalidateKeys()
                    Key.write(dashScopeModel, "")
                    emit(["event": "speech_cloud", "action": "moved", "service": "dashscope"])
                }
            }
        }
        guard configured || oldOpenAI != nil else { return settled() }
        let key = configured ? usable(Key.read(openAIModel)) : nil, old = setup
        // a connection without its key isn't moved to another company (`displaced` asks)
        let o = (configured ? connectedOpenAI.flatMap { CloudSpeechKeys.sameService(old.effectiveBaseURL, $0.effectiveBaseURL) ? $0 : nil } : oldOpenAI)
            .flatMap { CloudStore.key($0) != nil ? $0 : nil }
        guard let plan = CloudSpeechMove.plan(own: key.map { _ in (old.effectiveBaseURL, old.effectiveModel) }, sameKey: { CloudStore.key($0) == key },
                                              openAI: o, openAIModel: o.map(openAISpeech) ?? "", inUse: inUse, setup: CloudStore.setup) else {
            pending = true
            return
        }
        var svc = plan.service
        svc.add(plan.model, for: .speech)
        if plan.new, let key { guard CloudStore.Key.write(svc.id, key), CloudStore.Key.read(svc.id) == key else { return } }
        CloudStore.put(svc)
        CloudStore.invalidateKeys()
        moveJobs(to: CloudSpeechModels.id(service: svc.id, model: plan.model))
        clear()
        if key != nil { Key.write(openAIModel, "") }
        settled()
        emit(["event": "speech_cloud", "action": "moved", "service": svc.id])
    }
    private static var pending = false

    /// Until 1.5.2 a connected OpenAI's key went before the shell's: a job still on "openai-compatible" is then on this OpenAI.
    /// nil once that is settled (asr.cloud.moved): from then on such a job is on the shell's key, which may be another company's.
    private static var oldOpenAI: CloudService? {
        guard inUse, !configured, (Config.shared["asr.cloud"] as? [String: Any])?["moved"] as? Bool != true else { return nil }
        return connectedOpenAI
    }
    /// Written only where it says something: with an OpenAI connected (or being connected: CloudStore.connect).
    private static func settled() { if connectedOpenAI != nil { openAIAdded() } }
    static func openAIAdded() {
        var all = Config.shared["asr.cloud"] as? [String: Any] ?? [:]
        guard all["moved"] as? Bool != true else { return }
        all["moved"] = true
        Config.shared.set("asr.cloud", all)
    }
    /// Its jobs name it, with or without its key: it is about to be removed.
    static func nameOldOpenAI() {
        guard let o = oldOpenAI else { return }
        moveJobs(to: CloudSpeechModels.id(service: o.id, model: openAISpeech(o)))
        settled()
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

    /// a key no request can carry (stray "ç" from ⌥C, a space) is never sent
    private static func usable(_ k: String?) -> String? { k.flatMap { CloudKeyCheck.problem($0) == nil ? $0 : nil } }

    private static let lock = NSLock()
    private static var cached: [String: String]?

    /// The variables transcribe.py reads, for the keys set here (empty when none is).
    static func environment() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        if let c = cached { return c }
        var env: [String: String] = [:]
        let services = CloudStore.setup.services
        // each with its own address and key: a model goes nowhere but to the service in its id
        let heard: [[String: Any]] = services.filter { CloudSpeechModels.byService($0.info) }.compactMap { s in
            usable(CloudStore.key(s)).map { ["id": s.id, "base_url": s.effectiveBaseURL, "key": $0, "models": CloudSpeechModels.listed(s)] }
        }
        if !heard.isEmpty, let d = try? JSONSerialization.data(withJSONObject: heard) { env["BLURT_ASR_SERVICES"] = String(decoding: d, as: UTF8.self) }
        // an OpenAI of 1.5.2 whose key can't be read now: its jobs wait for it, on no other company's key
        if let o = oldOpenAI { env["BLURT_ASR_ONLY"] = o.effectiveBaseURL }
        // a connection of 1.5.2 or before that couldn't be moved: its company only, no other key in the user's shell takes its
        // place (transcribe.py env_keys)
        if configured {
            let s = setup
            env["BLURT_ASR_ONLY"] = s.effectiveBaseURL
            if let k = usable(Key.read(openAIModel)) {
                env["BLURT_ASR_API_KEY"] = k
                if !s.effectiveBaseURL.isEmpty { env["BLURT_ASR_BASE_URL"] = s.effectiveBaseURL }
                if !s.effectiveModel.isEmpty { env["BLURT_ASR_MODEL"] = s.effectiveModel }
            }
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

    /// A short spoken clip to a service's model, as a take sends it (`transcribe.py check-cloud`), with this key — for
    /// Volcengine its App ID and Access Token as one (VolcengineSpeech.credential). It goes on stdin, never on the command
    /// line or in a log. `done` on the main queue.
    static func check(_ s: CloudService, model: String, key: String, done: @escaping (CloudSpeechCheck.Result) -> Void) {
        var id = openAIModel, given = ["key": key, "base_url": s.effectiveBaseURL, "model": trimmed(model)]
        if s.preset == "dashscope" { id = dashScopeModel }
        if s.info.pairCredential {
            guard let pair = VolcengineSpeech.split(key) else { return done(.failed("speech.cloud.check.no_key")) }
            id = VolcengineSpeech.modelID
            given = ["app_id": pair.appID, "token": pair.token]
        }
        let body = try? JSONSerialization.data(withJSONObject: given)
        Scripts.call("transcribe.py", ["check-cloud", "--model-id", id], stdin: body, timeout: 45) { r in
            switch r {
            case .success(let o): done(CloudSpeechCheck.result(o))
            case .failure(let f): done(.failed(CloudSpeechCheck.sentence(f.code)))
            }
        }
    }

    /// At launch: every script the app starts gets the keys (ScriptRunner.extraEnvironment).
    static func install() {
        moveToServices()
        ScriptRunner.extraEnvironment = {
            if pending { DispatchQueue.main.async { if pending { moveToServices() } } }
            return CloudSpeech.environment()
        }
    }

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
