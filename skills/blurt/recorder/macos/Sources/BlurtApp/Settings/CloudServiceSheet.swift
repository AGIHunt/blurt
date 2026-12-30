// The one window that adds a cloud model (2026-12-31; docs/design/system.md §3.4), and a service's Edit…. A service is
// connected once, with one key, whatever it is for; each job picks a model on it.
//
//   Service      the services added already, then the ones measured (Recommended marked), then every other one that can do the
//                job, then the user's own address. Opened from a job's row (`use`) only services that can do that job.
//   Region, Base URL, API key   a new service's, or one whose key is gone (Volcengine Speech: App ID and Access Token)
//   Use for      opened from the services' list: what a service Blurt never measured is for
//   Model        the measured or known models of the job, then Custom… with a field for any id
//
// Connect / Add runs the job itself first (polish_cloud.py check, transcribe.py check-cloud) and saves only when it passes;
// then the row it was opened from uses it, and no other job moves (CuratedPin).
import AppKit
import SwiftUI
import BlurtCore

/// Which speech jobs a choice is for: the one Speech recognition row, dictation's, or one of the others'.
enum SpeechUse: Hashable { case every, dictation, purpose(ASRPurpose) }

/// The row the add window was opened from.
enum CloudUse: Hashable {
    case speech(SpeechUse), text(CloudJob)
    var job: CuratedJob {
        switch self {
        case .speech: return .speech
        case .text(let j): return CuratedJob(j)
        }
    }
}

/// A model from the pop-up, or typed under Custom….
struct CloudModelPick: Equatable {
    static let custom = "\u{1}custom"
    var picked = custom
    var typed = ""
    var id: String { picked == Self.custom ? typed.trimmingCharacters(in: .whitespaces) : picked }
}

@MainActor
final class CloudServiceSheetModel: ObservableObject {
    enum Check: Equatable { case idle, running, ok(Int), failed(String) }

    let editing: CloudService?
    let use: CloudUse?
    /// "svc:<id>" (added already) or "new:<preset>"
    @Published private(set) var choice: String
    @Published var region: CloudRegion
    @Published var baseURL = ""
    @Published var name = ""
    @Published var key = ""
    /// Volcengine Speech: the App ID typed (or the saved one, when editing); `key` is then its Access Token
    @Published var appID = ""
    @Published var stored = false
    @Published var check: Check = .idle
    /// Model Studio / OpenAI: the speech check's line
    @Published var speech: String?
    @Published var connecting = false
    /// a pasted key another service's (by its start), which can't be picked for it: the line that says so
    @Published var otherService: String?
    /// what an untested service is for, when no row asked
    @Published var jobs: Set<CloudJob> = CloudServiceUse.defaultJobs
    @Published var forSpeech = false
    @Published var textModel = CloudModelPick()
    @Published var speechModel = CloudModelPick()

    /// The measured services (the curated list's), DeepSeek first — Volcengine Speech only where it can serve.
    static var curated: [String] {
        let l = CuratedModels.list.services.filter { $0 != VolcengineSpeech.preset || volcengineOffered }
        return l.isEmpty ? ["dashscope", "deepseek"] : l
    }
    static var volcengineOffered: Bool {
        VolcengineSpeech.offered(regionCode: Locale.current.region?.identifier, languages: Locale.preferredLanguages)
    }
    private static func measured(_ job: CuratedJob) -> [String] {
        var out: [String] = []
        for o in CuratedModels.list.options(job) where !out.contains(o.service) && (o.service != VolcengineSpeech.preset || volcengineOffered) { out.append(o.service) }
        // the founder: DeepSeek leads the text jobs
        return job == .speech ? out : out.sorted { ($0 == "deepseek" ? 0 : 1) < ($1 == "deepseek" ? 0 : 1) }
    }

    init(editing: CloudService?, preset: String? = nil, use: CloudUse? = nil) {
        self.editing = editing
        self.use = use
        region = editing?.region ?? editing?.endpoint?.region ?? CloudRegion.forSystem(Locale.current.region?.identifier)
        choice = ""
        if let e = editing { choice = "svc:" + e.id }
        else if let p = preset { choice = CloudStore.setup.services.first { $0.preset == p }.map { "svc:" + $0.id } ?? "new:" + p }
        else {
            // the first measured service that isn't there yet, else one that is, else any
            let measured = use.map { Self.measured($0.job) } ?? Self.curated.sorted { ($0 == "deepseek" ? 0 : 1) < ($1 == "deepseek" ? 0 : 1) }
            choice = (presets.first { measured.contains($0.id) }.map { "new:" + $0.id }) ?? (use == nil ? nil : added.first.map { "svc:" + $0.id })
                ?? "new:" + (presets.first?.id ?? "custom-openai")
        }
        fill()
    }

    // MARK: the service

    var existing: CloudService? { choice.hasPrefix("svc:") ? CloudStore.setup.service(String(choice.dropFirst(4))) ?? editing : nil }
    var preset: String { existing?.preset ?? String(choice.dropFirst(4)) }
    var info: CloudPreset { CloudPreset.preset(preset) ?? CloudPreset.all.last! }

    /// Added already, and another model can be put on it.
    var added: [CloudService] {
        CloudStore.setup.services.filter { s in
            switch use {
            case .speech: return CloudSpeechModels.hears(s.info)
            case .text: return !s.info.speechOnly
            case nil: return !s.info.speechOnly || !CloudStore.hasKey(s)
            }
        }
    }
    var presets: [CloudPreset] {
        let taken = Set(CloudStore.setup.services.map(\.preset))
        guard let u = use else { return CloudServiceUse.offered(curated: Self.curated, taken: taken) }
        return CloudServiceUse.offered(for: u.job, measured: Self.measured(u.job), taken: taken)
            .filter { $0.id != VolcengineSpeech.preset || Self.volcengineOffered }
    }
    /// The pop-up: added services, then new ones; dividers between the groups.
    var choices: [(String, String)] {
        added.map { ("svc:" + $0.id, CloudStore.name($0)) }
            + presets.map { p in ("new:" + p.id, recommended(p) ? M("models.preset.recommended", CloudStore.presetName(p.id)) : CloudStore.presetName(p.id)) }
    }
    var dividers: Set<Int> {
        let n = added.count, list = presets
        let groups = CloudServiceUse.dividers(list, curated: use.map { Self.measured($0.job) } ?? Self.curated)
        return Set(groups.map { $0 + n }).union(n > 0 && !list.isEmpty ? [n] : [])
    }
    private func recommended(_ p: CloudPreset) -> Bool { use?.job == .speech ? p.id == Self.measured(.speech).first : p.recommended }

    func pick(_ c: String) {
        guard c != choice else { return }
        choice = c
        key = ""; appID = ""; otherService = nil
        fill()
    }

    /// The choice's address, whether its key is there, and its first model.
    private func fill() {
        check = .idle; speech = nil
        baseURL = existing?.effectiveBaseURL ?? info.endpoint(region)?.baseURL ?? ""
        name = existing?.name ?? ""
        stored = existing.map(CloudStore.hasKey) ?? false
        textModel = CloudModelPick(picked: textChoices.first?.0 ?? CloudModelPick.custom)
        speechModel = CloudModelPick(picked: speechChoices.first?.0 ?? CloudModelPick.custom)
        guard let e = existing, e.info.pairCredential else { return }
        Task.detached(priority: .userInitiated) {
            // the App ID is no secret: shown again, so a new token can go with it
            guard let id = VolcengineSpeech.split(CloudStore.key(e))?.appID else { return }
            await MainActor.run { if self.existing?.id == e.id, self.appID.isEmpty { self.appID = id } }
        }
    }

    func pickRegion(_ r: CloudRegion) {
        // the address follows the region unless the user typed their own
        let wasDefault = baseURL.isEmpty || info.endpoints.contains { $0.baseURL == baseURL }
        region = r
        if wasDefault { baseURL = info.endpoint(r)?.baseURL ?? "" }
        check = .idle; speech = nil
    }

    /// A pasted key: its service when its start says so.
    func keyChanged(_ k: String) {
        key = k
        check = .idle; speech = nil
        otherService = nil
        guard editing == nil, existing == nil, let p = CloudPreset.detect(key: k), p != preset else { return }
        if presets.contains(where: { $0.id == p }) {
            pick("new:" + p)
            key = k
        } else if added.contains(where: { $0.preset == p }) {
            otherService = M("models.key.custom", CloudStore.presetName(p))
        } else if use?.job == .speech, let q = CloudPreset.preset(p), !CloudSpeechModels.hears(q) {
            otherService = M("models.key.not_speech", CloudStore.presetName(p))
        }
    }

    /// The address, region, name and key are asked for: a new service, one being edited, one whose key is gone.
    var asksService: Bool { editing != nil || existing == nil || !stored }

    /// The service as it would be saved.
    var service: CloudService {
        if let e = existing, !asksService { return e }
        let id = existing?.id ?? CloudService.newID(preset: preset, taken: CloudSpeech.takenIDs)
        let b = baseURL.trimmingCharacters(in: .whitespaces)
        let own = b == info.endpoint(info.regional ? region : nil)?.baseURL ? "" : b
        return CloudService(id: id, preset: preset, region: info.regional ? region : nil, baseURL: own,
                            name: info.custom ? name.trimmingCharacters(in: .whitespaces) : "", models: existing?.models ?? [:])
    }

    // MARK: the key

    /// A new service's key as typed, or a new address's — none is needed for a server on this Mac.
    var typedKey: String {
        existing == nil || !info.pairCredential && !keyFits ? CloudCustom.key(typed: key, baseURL: service.effectiveBaseURL)
            : key.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var keyOptional: Bool { CloudCustom.onThisMac(service.effectiveBaseURL) }

    /// The saved key may go to the address shown: the same service, or another of the preset's own (its other region).
    var keyFits: Bool {
        guard stored, let e = existing else { return false }
        let (a, b) = (e.effectiveBaseURL, service.effectiveBaseURL)
        func own(_ x: String) -> Bool { info.endpoints.contains { CloudSpeechKeys.sameService($0.baseURL, x) } }
        return info.speechOnly || CloudSpeechKeys.sameService(a, b) || own(a) && own(b)
    }

    /// The key to use: typed, else saved. nil + the sentence when there is none or it can't be a key. Volcengine
    /// Speech: the App ID with the token typed, else with the saved one, as the pair's one item.
    func keyToUse() async -> (String?, String?) {
        let typed = typedKey
        if info.pairCredential {
            let id = appID.trimmingCharacters(in: .whitespacesAndNewlines)
            var token = typed
            if token.isEmpty, let e = existing {
                token = await Task.detached { VolcengineSpeech.split(CloudStore.key(e))?.token }.value ?? ""
            }
            guard !token.isEmpty else { return (nil, M(VolcengineSpeech.validAppID(id) ? "models.check.no_token" : "models.check.app_id")) }
            switch VolcengineSpeech.problem(appID: id, token: token) {
            case .appID?: return (nil, M("models.check.app_id"))
            case .token?: return (nil, M("models.token.invalid"))
            case nil: return (VolcengineSpeech.credential(appID: id, token: token), nil)
            }
        }
        if !typed.isEmpty {
            if let p = CloudKeyCheck.problem(typed) { return (nil, CloudText.keyProblem(p)) }
            return (typed, nil)
        }
        guard let e = existing, keyFits else { return (nil, CloudText.checkFailure("no_key")) }
        let saved = await Task.detached { CloudStore.key(e) }.value
        guard let k = saved else { return (nil, CloudText.checkFailure("no_key")) }
        if let p = CloudKeyCheck.problem(k) { return (nil, CloudText.keyProblem(p)) }
        return (k, nil)
    }

    // MARK: the models

    /// Use for: what a service without a measured model is for, or one that is there already.
    var asksUses: Bool { editing == nil && use == nil && !info.speechOnly && (existing != nil || CloudServiceUse.needsModel(preset, curated: Self.curated)) }
    var canHear: Bool { CloudSpeechModels.hears(info) }

    /// The text jobs whose model is asked for.
    var askedJobs: [CloudJob] {
        if case .text(let j)? = use { return [j] }
        return asksUses ? CloudJob.allCases.filter(jobs.contains) : []
    }
    /// A speech model is asked for (Volcengine Speech has the one).
    var asksSpeech: Bool {
        if case .speech? = use { return true }
        return asksUses && forSpeech && canHear
    }

    var textChoices: [(String, String)] {
        guard case .text(let j)? = use else { return [] }
        let s = service
        return CuratedModels.list.options(j).filter { $0.runs(on: s) }.map { ($0.model, $0.name) }
    }
    var speechChoices: [(String, String)] {
        switch preset {
        case "dashscope": return CloudModels.dashScope.map { ($0.id, $0.title) }
        case VolcengineSpeech.preset: return []
        default: return CloudSpeechModels.known(service).map { ($0, $0) }
        }
    }

    /// The model Test asks on a service with nothing else to ask: the service's curated model (polish's first), else one a
    /// job uses on it.
    var testModel: String? {
        let svc = service
        for job in CloudJob.allCases {
            if let o = CuratedModels.list.options(job).first(where: { $0.runs(on: svc) }) { return o.model }
        }
        for (_, c) in CloudStore.setup.jobs { if case .cloud(let id, let m) = c, id == svc.id, !m.isEmpty { return m } }
        return svc.added(.polish).last ?? svc.added(.translate).last
    }

    var canSave: Bool {
        if !askedJobs.isEmpty, textModel.id.isEmpty { return false }
        if asksSpeech, !info.speechOnly, speechModel.id.isEmpty { return false }
        if asksUses, askedJobs.isEmpty, !asksSpeech { return false }
        guard asksService else { return true }
        if info.pairCredential {
            return !appID.trimmingCharacters(in: .whitespaces).isEmpty && (stored || !key.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        return !service.effectiveBaseURL.isEmpty && (keyFits || !typedKey.isEmpty)
    }
    var canTest: Bool {
        canSave && (info.speechOnly || !askedJobs.isEmpty || asksSpeech || testModel != nil || !CloudSpeechModels.listed(service).isEmpty)
    }

    // MARK: Test

    /// One tiny request per job asked for — a sentence, a small picture with text, a short spoken clip —, in the rows' order;
    /// the first that fails says which and why. Nothing asked for: the service's own model, and its speech beside it.
    @discardableResult
    func test() async -> Bool {
        check = .running; speech = nil
        let (k, problem) = await keyToUse()
        guard let key = k else { check = .failed(problem ?? CloudText.checkFailure("no_key")); return false }
        let svc = service, texts = askedJobs
        if !info.pairCredential, !CloudCustom.validAddress(svc.effectiveBaseURL) { check = .failed(M("models.check.address")); return false }
        emit(["event": "cloud_service", "action": "test", "preset": svc.preset, "use": use.map { "\($0.job)" } ?? "none"])
        var slowest = 0
        for job in texts {
            guard CloudCustom.validModelID(textModel.id) else { check = .failed(M("models.check.model_id")); return false }
            switch await ask(svc, model: textModel.id, key: key, job: job) {
            case .ok(let ms): slowest = max(slowest, ms)
            case .failed(let s): check = .failed(use == nil ? M("models.check.job_failed", CloudServicesSection.name(.job(job)), s) : s); return tested(false)
            default: return tested(false)
            }
        }
        if asksSpeech || info.speechOnly {
            guard info.speechOnly || CloudCustom.validModelID(speechModel.id) else { check = .failed(M("models.check.model_id")); return false }
            switch await hear(svc, model: speechModel.id, key: key) {
            case .ok(let ms): slowest = max(slowest, ms)
            case .failed(let s): check = .failed(texts.isEmpty ? s : M("models.check.speech_failed", s)); return tested(false)
            default: return tested(false)
            }
        } else if texts.isEmpty {
            if let m = testModel {
                check = await ask(svc, model: m, key: key, job: nil)
                guard case .ok(let ms) = check else { return tested(false) }
                slowest = ms
                if let own = preset == "dashscope" ? CloudSpeech.dashScopeRuns : CloudSpeechModels.listed(svc).first { alsoSpeech(svc, own, key) }
            } else if let own = CloudSpeechModels.listed(svc).first {
                check = await hear(svc, model: own, key: key)
                guard case .ok(let ms) = check else { return tested(false) }
                slowest = ms
            } else { check = .failed(CloudText.checkFailure("no_model")); return false }
        }
        check = .ok(slowest)
        return tested(true)
    }

    private func tested(_ ok: Bool) -> Bool {
        emit(["event": "cloud_service", "action": "tested", "preset": preset, "ok": ok])
        return ok
    }

    private func ask(_ svc: CloudService, model: String, key: String, job: CloudJob?) async -> Check {
        var given: [String: Any] = ["cloud": CloudStore.payload(svc, model: model, key: key)]
        if let j = job { given["job"] = j.rawValue }
        let body = try? JSONSerialization.data(withJSONObject: given), regional = info.regional
        return await withCheckedContinuation { c in
            Scripts.call("polish_cloud.py", ["check"], stdin: body, timeout: job == nil ? 30 : 45) { r in
                switch r {
                case .success(let o):
                    if case .refuse(let code) = CloudCustom.outcome(o) { c.resume(returning: .failed(CloudText.checkFailure(code, regional: regional))) }
                    else { c.resume(returning: .ok(o["ms"] as? Int ?? 0)) }
                case .failure(let f): c.resume(returning: .failed(CloudText.checkFailure(f.code, regional: regional)))
                }
            }
        }
    }

    /// An answer with no words for a clip that has some isn't a recogniser: a failure.
    private func hear(_ svc: CloudService, model: String, key: String) async -> Check {
        let r: CloudSpeechCheck.Result = await withCheckedContinuation { c in CloudSpeech.check(svc, model: model, key: key) { c.resume(returning: $0) } }
        switch r {
        case .ok(let ms, let heard): return heard ? .ok(ms) : .failed(M(info.speechOnly ? "models.check.error" : "models.check.not_heard"))
        case .failed(let k): return .failed(info.pairCredential ? CloudText.speechFailure(k) : Loc.string(k, table: "Speech"))
        }
    }

    private func alsoSpeech(_ svc: CloudService, _ model: String, _ key: String) {
        CloudSpeech.check(svc, model: model, key: key) { [weak self] r in
            switch r {
            case .ok(let ms, _): self?.speech = M("models.check.speech_ok", Loc.number(ms))
            case .failed(let k): self?.speech = M("models.check.speech_failed", Loc.string(k, table: "Speech"))
            }
        }
    }

    // MARK: Save

    /// The key (when typed), the service and what it is used for. Anything new is tested first, and saved when it works.
    func save(then done: @escaping () -> Void) {
        guard !connecting else { return }
        Task {
            var typed = typedKey
            if info.pairCredential {
                // the pair as one item: saved when the token or the App ID changed
                let (k, problem) = await keyToUse()
                guard let pair = k else { check = .failed(problem ?? M("models.check.no_token")); return }
                let e = existing
                let saved = await Task.detached { e.flatMap { CloudStore.key($0) } }.value
                typed = pair == saved ? "" : pair
            } else if !typed.isEmpty, let p = CloudKeyCheck.problem(typed) { check = .failed(CloudText.keyProblem(p)); return }
            let asked = form
            // Edit… too, for a new key or address, where there is something to ask
            let moved = editing != nil && canTest && (!typed.isEmpty || existing?.effectiveBaseURL != service.effectiveBaseURL)
            if editing == nil || moved {
                connecting = true
                let ok = await test()
                connecting = false
                guard ok else { return }
            }
            // only what was tested is saved, and nothing once the window is closed
            guard !closed, form == asked else { check = .idle; return }
            if commit(typed) { done() }
        }
    }

    /// Cancel, or the window gone: a test still running saves nothing.
    var closed = false
    private var form: [String] {
        [choice, baseURL, region.rawValue, name, key, appID, textModel.id, speechModel.id, "\(asksSpeech)"] + askedJobs.map(\.rawValue)
    }

    private func commit(_ typed: String) -> Bool {
        var svc = service
        let texts = askedJobs, hears = asksSpeech, m = textModel.id, before = CloudSpeech.environment()
        for j in texts where CuratedModels.list.option(j, on: svc, model: m) == nil { svc.add(m, for: CuratedJob(j)) }
        if hears, CloudSpeechModels.byService(svc.info) { svc.add(speechModel.id, for: .speech) }
        // the row asked for this key: no other job on Automatic starts sending its text or pictures there; added for everything,
        // the jobs kept from another key take it up
        var kept = CloudStore.setup
        if editing == nil, asksService {
            var job: CloudJob?
            if case .text(let j)? = use { job = j }
            kept = use == nil ? asksUses ? kept : CuratedPin.lift(kept, adding: svc, list: CuratedModels.list)
                : CuratedPin.others(kept, adding: svc, except: job, connected: CloudStore.connected, list: CuratedModels.list)
        }
        guard CloudStore.connect(svc, key: typed.isEmpty ? nil : typed) else {
            check = .failed(Loc.string("speech.cloud.check.keychain", table: "Speech"))
            return false
        }
        var now = CloudStore.setup
        if (now.jobs, now.pinned) != (kept.jobs, kept.pinned) { now.jobs = kept.jobs; now.pinned = kept.pinned; CloudStore.save(now) }
        for j in texts { CloudStore.setChoice(.cloud(service: svc.id, model: CuratedModels.list.option(j, on: svc, model: m) == nil ? m : ""), for: j) }
        if hears {
            if svc.preset == "dashscope" { CloudSpeech.saveDashScope(model: speechModel.id) }
            var to = SpeechUse.every
            if case .speech(let u)? = use { to = u }
            SpeechModel.shared.use(CloudServiceUse.recognizer(preset: svc.preset) ?? CloudSpeechModels.id(service: svc.id, model: speechModel.id), for: to)
        }
        key = ""
        Self.afterChange(speechBefore: before)
        CloudModelsUI.shared.bump()
        return true
    }

    func remove(then done: () -> Void) {
        guard let e = editing else { return done() }
        let before = CloudSpeech.environment()
        CloudStore.remove(e)
        Self.afterChange(speechBefore: before)
        done()
    }

    /// The jobs follow: polish and translate on their next request, ⌥C's server, the speech jobs' list.
    static func afterChange(speechBefore: [String: String]) {
        Dictation.shared.apply()
        ScreenTextRefine.modeChanged()
        if CloudSpeech.environment() != speechBefore {
            // a speech job already on this service started with the old key: the next take starts a new server
            _ = VoiceInput.endUnresponsiveServer(why: "cloud_key")
            Task { await SpeechModel.shared.load() }
            Dictation.shared.refreshSpeechModels()
        }
    }
}

struct CloudServiceSheet: View {
    @StateObject var m: CloudServiceSheetModel
    /// the setup assistant: the key first, its service found from it
    var keyFirst = false
    /// Connect or Done, before `close`; not Cancel or Remove
    var saved: () -> Void
    var close: () -> Void
    @State private var confirmRemove = false
    private static let field: CGFloat = 300

    init(editing: CloudService?, preset: String? = nil, use: CloudUse? = nil, keyFirst: Bool = false, saved: @escaping () -> Void = {}, close: @escaping () -> Void) {
        self.saved = saved
        _m = StateObject(wrappedValue: CloudServiceSheetModel(editing: editing, preset: preset, use: use))
        self.keyFirst = keyFirst
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(m.editing.map(CloudStore.name) ?? M(keyFirst ? "models.sheet.paste_title" : "models.sheet.add_title"))
                .font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(note).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            form.disabled(m.connecting).padding(.top, 16)
            footer.padding(.top, 18)
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .frame(width: 540)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { m.closed = true }
        .alert(M("models.remove.title", m.editing.map(CloudStore.name) ?? ""), isPresented: $confirmRemove) {
            Button(M("models.remove.confirm"), role: .destructive) { m.remove(then: close) }
            Button(M("models.cancel"), role: .cancel) {}
        } message: { Text(M("models.remove.message")) }
    }

    /// What goes to the service, by what it is for (an added one's Edit… doesn't say), and where the key is kept.
    var note: String {
        let key = M(m.info.pairCredential ? "models.sheet.note.pair" : "models.sheet.note")
        guard m.editing == nil, !m.keyOptional else { return key }
        let speech = m.asksSpeech || m.info.speechOnly
        var jobs = m.askedJobs
        // added for everything: the jobs that then run on it; no screenshot is sent while "More accurate recognition" is off
        if jobs.isEmpty, !m.asksUses, !speech {
            jobs = CuratedPin.taken(CloudStore.setup, by: m.service, connected: CloudStore.connected, list: CuratedModels.list).filter { $0 != .vision || ScreenTextRefine.on }
        }
        let images = jobs.contains(.vision), text = jobs.contains { $0 != .vision }
        guard speech || text || images else { return key }
        let what = speech ? (text ? images ? "all" : "audio_text" : images ? "audio_images" : "audio") : text ? images ? "text_images" : "text" : "images"
        return CloudText.sentences([M("models.sheet.sends." + what), key])
    }

    var form: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            if keyFirst, m.asksService { keyRow }
            if m.editing == nil {
                GridRow {
                    label(M("models.sheet.service"))
                    VStack(alignment: .leading, spacing: 5) {
                        ChoicePopup(label: M("models.sheet.service"), choices: m.choices,
                                    selection: Binding(get: { m.choice }, set: { m.pick($0) }), width: Self.field, dividers: m.dividers)
                        if m.info.recommended, m.use == nil, m.existing == nil {
                            detail((ChoiceText.cloudPolishPrice.map { M("models.price.deepseek", $0.per, $0.amount) } ?? ""))
                        }
                    }
                }
            }
            if m.asksService {
                if m.info.regional {
                    GridRow {
                        label(M("models.sheet.region"))
                        ChoicePopup(label: M("models.sheet.region"), choices: CloudRegion.allCases.map { ($0, CloudText.region($0)) },
                                    selection: Binding(get: { m.region }, set: { m.pickRegion($0) }), width: Self.field)
                    }
                }
                if m.info.custom {
                    GridRow {
                        label(M("models.sheet.name"))
                        TextField(M("models.sheet.name.placeholder"), text: $m.name).textFieldStyle(.roundedBorder)
                    }
                }
                if (!keyFirst || m.info.custom) && !m.info.speechOnly {
                    GridRow {
                        label(M("models.sheet.base_url"))
                        TextField("https://…/v1", text: Binding(get: { m.baseURL }, set: { m.baseURL = $0; m.check = .idle }))
                            .textFieldStyle(.roundedBorder)
                    }
                }
                if !keyFirst { keyRow }
            }
            if m.asksUses { usesRow }
            // two models at once (text and speech): each row says which
            let both = !m.askedJobs.isEmpty && m.asksSpeech
            if !m.askedJobs.isEmpty {
                modelRow(M(!both ? "models.sheet.model" : m.askedJobs == [.vision] ? "models.sheet.model.images" : "models.sheet.model.text"), m.textChoices, $m.textModel)
            }
            if m.asksSpeech, !m.info.speechOnly {
                modelRow(M(both ? "models.sheet.model.speech" : "models.sheet.model"), m.speechChoices, $m.speechModel)
            }
        }
    }

    func modelRow(_ title: String, _ choices: [(String, String)], _ pick: Binding<CloudModelPick>) -> some View {
        GridRow {
            label(title)
            VStack(alignment: .leading, spacing: 6) {
                if !choices.isEmpty {
                    ChoicePopup(label: title, choices: choices + [(CloudModelPick.custom, M("models.sheet.model.custom"))],
                                selection: Binding(get: { pick.wrappedValue.picked }, set: { pick.wrappedValue.picked = $0; m.check = .idle }),
                                width: Self.field, dividers: [choices.count])
                }
                if pick.wrappedValue.picked == CloudModelPick.custom {
                    TextField(M("models.other.placeholder"), text: Binding(get: { pick.wrappedValue.typed }, set: { pick.wrappedValue.typed = $0; m.check = .idle }))
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    /// What the service is for (Polish and Translate checked): each is tested on its model.
    var usesRow: some View {
        GridRow {
            label(M("models.sheet.use_for"))
            VStack(alignment: .leading, spacing: 6) {
                if m.canHear {
                    Toggle(Loc.string("speech.purpose.recognition", table: "Speech"), isOn: Binding(get: { m.forSpeech }, set: { m.forSpeech = $0; m.check = .idle }))
                        .toggleStyle(.checkbox)
                }
                ForEach(CloudJob.allCases, id: \.self) { j in
                    Toggle(CloudServicesSection.name(.job(j)), isOn: Binding(get: { m.jobs.contains(j) }, set: { on in
                        if on { m.jobs.insert(j) } else { m.jobs.remove(j) }
                        m.check = .idle
                    }))
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    @ViewBuilder var keyRow: some View {
        if m.info.pairCredential { pairRows } else { apiKeyRow }
    }

    /// Volcengine Speech: App ID, then Access Token (Keychain, never shown back), then where to get them.
    @ViewBuilder var pairRows: some View {
        GridRow {
            label(M("models.sheet.app_id"))
            TextField(M("models.sheet.app_id.placeholder"), text: Binding(get: { m.appID }, set: { m.appID = $0; m.check = .idle }))
                .textFieldStyle(.roundedBorder)
        }
        GridRow {
            label(M("models.sheet.token"))
            VStack(alignment: .leading, spacing: 5) {
                SecureField(m.stored ? M("models.sheet.token.stored") : M("models.sheet.token.placeholder"),
                            text: Binding(get: { m.key }, set: { m.key = $0; m.check = .idle }))
                    .textFieldStyle(.roundedBorder)
                keyPage(m.info.endpoint(nil)?.keyPage)
            }
        }
    }

    @ViewBuilder var apiKeyRow: some View {
        GridRow {
            label(M("models.sheet.key"))
            VStack(alignment: .leading, spacing: 5) {
                SecureField(m.keyFits ? M("models.sheet.key.stored") : M(m.keyOptional ? "models.sheet.key.optional" : "models.sheet.key.placeholder"),
                            text: Binding(get: { m.key }, set: { m.keyChanged($0) }))
                    .textFieldStyle(.roundedBorder)
                if let other = m.otherService {
                    detail(other)
                }
                keyPage(m.info.endpoint(m.region)?.keyPage)
            }
        }
    }

    @ViewBuilder func keyPage(_ page: String?) -> some View {
        if let u = page.flatMap(URL.init(string:)) {
            TextLinkButton(M("models.sheet.key.get")) { NSWorkspace.shared.open(u) }
                .font(.system(size: SettingsMetrics.detailSize))
                .padding(.leading, SettingsMetrics.fieldTextInset)
        }
    }

    func label(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.trailing) }

    func detail(_ s: String) -> some View {
        Text(s).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.leading, SettingsMetrics.fieldTextInset)
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Button(M("models.sheet.test")) { Task { await m.test() } }
                    .disabled(m.check == .running || !m.canTest)
                result
                Spacer()
                if m.editing != nil {
                    Button(M("models.remove.button")) { confirmRemove = true }
                }
                Button(M("models.cancel")) { m.closed = true; close() }.keyboardShortcut(.cancelAction)
                Button(M(m.editing != nil ? "models.sheet.done" : m.existing == nil ? "models.sheet.connect" : "models.sheet.add")) { m.save(then: { saved(); close() }) }
                    .keyboardShortcut(.defaultAction).disabled(!m.canSave || m.connecting)
            }
            if let s = m.speech {
                Text(s).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder var result: some View {
        switch m.check {
        case .idle: EmptyView()
        case .running: BrandSpinnerView(size: 12)
        case .ok(let ms):
            Text(M("models.check.ok", Loc.number(ms))).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(Color.brandOk)
        case .failed(let s):
            Text(s).font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(Color.brandErr).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
