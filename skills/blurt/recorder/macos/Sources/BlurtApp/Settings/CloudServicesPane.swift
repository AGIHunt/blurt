// Settings → Models: Cloud services and the text jobs' rows (2026-10-31; docs/design/system.md §3.4). CloudStore holds the
// data, BlurtCore's CloudServices and CloudCurated the rules.
//
//   Cloud services   one line per connected service — its name, what uses it, where it is (China / International, a custom
//                    service's host), "Not tested" for a service the curated list doesn't use — and Edit…; then the add
//                    row: Add Cloud Model… (Set Up with Agent… in its ⋯ on hover). Empty: "No cloud services yet", what a
//                    key is for, and DeepSeek's price as the footnote under the box.
//   the window       Add Cloud Model… and Edit…: CloudServiceSheet.swift, the one window for every job
//   the job rows     Polish, Translate, Copy Text from Screen: This Mac, then the connected services' models (the measured
//                    ones, then those added), Add Cloud Model… (the row then uses it) and Choose Automatically — the
//                    recognition rows' menu, item for item (SpeechPane). The line under says where the content goes; on a
//                    model Blurt didn't measure, "Recommended: DeepSeek V4.1 Flash" with Switch.
//   feature pages    one row per job they use: "Uses DeepSeek V4.1 Flash · cloud" (CloudText.uses) with Change…
//                    (JobChangeButton), which opens the job's row here.
// Test hooks: `settings speech/speech.services` (the section), `dictation settings-scroll cloud_sheet` or
// BLURT_TEST_CLOUD_SHEET=add[:<preset>[:speech|polish|translate|vision]] opens the add window (on that service, as that row
// opens it), BLURT_TEST_CLOUD_SHEET=<service id> that service's, BLURT_TEST_CLOUD_ASK=<service id> Use for Dictation's question.
import AppKit
import SwiftUI
import BlurtCore

/// Re-draws the cloud rows when CloudStore changes (a key, a service, a job, a model list).
@MainActor
final class CloudModelsUI: ObservableObject {
    static let shared = CloudModelsUI()
    @Published private(set) var tick = 0
    private var token: NSObjectProtocol?
    init() {
        token = NotificationCenter.default.addObserver(forName: CloudStore.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick += 1 }
        }
    }
    func bump() { tick += 1 }
}

// MARK: - text

enum CloudText {
    static func region(_ r: CloudRegion) -> String { r == .china ? M("models.region.china") : M("models.region.global") }

    /// A curated option's measured line ("Accurate, about 0.8 s"), nil when it has none (or this build lacks it).
    static func note(_ o: CuratedOption) -> String? {
        guard let k = o.noteKey, Loc.has(k, table: "Dictation") else { return nil }
        return Loc.string(k, table: "Dictation")
    }

    /// Whether a service is one the curated list uses (else: "Not tested by Blurt").
    static func curated(_ s: CloudService) -> Bool { CuratedModels.list.services.contains(s.preset) }

    /// What runs a job on this Mac (its name), nil: nothing yet.
    @MainActor static func localModel(_ job: CloudJob) -> String? {
        switch job {
        case .polish, .translate:
            let d = DictationModels.shared
            guard d.polish?.supported != false, let id = d.polish?.selected ?? Dictation.shared.polishModel,
                  d.polish?.models.first(where: { $0.id == id })?.installed ?? true else { return nil }
            return d.polishName(id)
        case .vision: return "PaddleOCR-VL"
        }
    }

    /// The row's line: where the job's content goes — or, on a model Blurt didn't measure, the one it recommends.
    @MainActor static func line(_ job: CloudJob) -> String {
        if job == .vision && !ScreenTextRefine.on { return M("models.job.vision.off") }
        if let r = CloudStore.recommendation(job) { return M("models.job.recommend", r.option.name) }
        if let c = CloudStore.cloudModel(job) {
            return ChoiceText.tight(job == .vision ? M("models.job.goes.images", c.service) : M("models.job.goes.text", c.service), c.service)
        }
        return localModel(job) == nil ? M("models.job.none") : M("models.job.local")
    }

    /// A feature page's line: "DeepSeek V4.1 Flash · cloud", "Gemma 4 E2B · this Mac", "No model yet".
    @MainActor static func uses(_ job: CloudJob) -> String {
        if let c = CloudStore.cloudModel(job) { return M(CloudStore.onThisMac(job) ? "models.uses.local" : "models.uses.cloud", c.model) }
        return localModel(job).map { M("models.uses.local", $0) } ?? M("models.uses.none")
    }

    static func sentences(_ parts: [String]) -> String { parts.joined(separator: Loc.isChinese ? "" : " ") }

    /// `regional`: the service has a region to choose, so a refused key may be one for the other region.
    static func checkFailure(_ code: String, regional: Bool = false) -> String {
        switch code {
        case "auth": return M(regional ? "models.check.auth_region" : "models.check.auth")
        case "balance": return M("models.check.balance")
        case "denied": return M("models.check.denied")
        case "network", "timeout": return M("models.check.network")
        case "rate_limited": return M("models.check.rate")
        case "no_key": return M("models.check.no_key")
        case "no_model": return M("models.check.no_model")
        case "model": return M("models.check.model")
        case "vision": return M("models.check.vision")
        case "empty": return M("models.check.empty")
        default: return M("models.check.other")
        }
    }

    /// A speech-only service's Test (CloudSpeechCheck's sentence key) in the sheet's words: no base URL to check there.
    static func speechFailure(_ key: String) -> String {
        switch key {
        case "speech.cloud.check.auth": return M("models.check.pair_auth")
        case "speech.cloud.check.network": return M("models.check.offline")
        case "speech.cloud.check.quota": return M("models.check.rate")
        case "speech.cloud.check.privacy": return Loc.string(key, table: "Speech")
        case "speech.cloud.check.bad_key": return M("models.token.invalid")
        case "speech.cloud.check.no_key": return M("models.check.no_token")
        default: return M("models.check.error")
        }
    }

    static func keyProblem(_ p: CloudKeyCheck.Problem) -> String {
        switch p {
        case .empty: return M("models.check.no_key")
        case .spaces: return M("models.key.spaces")
        case .characters: return M("models.key.characters")
        }
    }
}

// MARK: - Cloud services

struct CloudServicesSection: View {
    /// open Add Service (the dictation reminder; the job rows' Add Service…)
    static let addRequest = Notification.Name("BlurtCloudServiceAdd")
    /// Add Cloud Model… is the page's gradient primary: only while the list is empty and nothing else is (Speech's
    /// recommended Download comes first; system.md §9: one per view)
    var primary = false
    @ObservedObject var ui = CloudModelsUI.shared
    @ObservedObject var d = DictationModels.shared
    @ObservedObject private var m = SpeechModel.shared
    @State private var adding = ProcessInfo.processInfo.environment["BLURT_TEST_CLOUD_SHEET"]?.hasPrefix("add") == true
    /// Set Up with Agent's sheet (the add row's ⋯ and context menu)
    @State private var agent = false
    @State private var hoveringAdd = false
    @State private var editing: CloudService?
    /// the services there when Add Cloud Model opened: one new after it closes may be asked about dictation
    @State private var before: Set<String> = []
    /// Use for Dictation's question: from the row's button, or once right after the service was connected
    @State private var asking: Ask?

    private static var testSheet: (preset: String?, use: CloudUse?) {
        let p = (ProcessInfo.processInfo.environment["BLURT_TEST_CLOUD_SHEET"] ?? "").components(separatedBy: ":")
        guard p.first == "add" else { return (nil, nil) }
        let use = p.count > 2 ? p[2] == "speech" ? CloudUse.speech(.every) : CloudJob(rawValue: p[2]).map(CloudUse.text) : nil
        return (p.count > 1 && !p[1].isEmpty ? p[1] : nil, use)
    }

    struct Ask: Identifiable {
        let service: CloudService
        let afterConnect: Bool
        var id: String { service.id }
    }

    var body: some View {
        let setup = CloudStore.setup
        // the one price on the page, outside the box and only while nothing is connected (yuan in mainland China)
        let price = setup.services.isEmpty ? ChoiceText.cloudPolishPrice.map { M("models.price.deepseek", $0.per, $0.amount) } : nil
        SettingsGroup("speech.services", footer: price) {
            ForEach(setup.services) { s in serviceLine(s) }
            // always there: the curated services, then every other one and the compatible endpoints (2026-11-16)
            addLine(empty: setup.services.isEmpty)
            // what an agent set up (Set Up with Agent…, or one the user allowed), as it happens
            AgentSetupProgressView(look: .settings)
        }
        .sheet(isPresented: $adding, onDismiss: offerAfterConnect) {
            CloudServiceSheet(editing: nil, preset: Self.testSheet.preset, use: Self.testSheet.use) { adding = false }.buttonStyle(.automatic)
        }
        .onChange(of: adding) { open in if open { before = Set(CloudStore.setup.services.map(\.id)) } }
        .alert(asking.map { M("models.speech.ask.title", CloudStore.name($0.service)) } ?? "",
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { a in
            Button(M("models.speech.ask.use")) { Self.useForDictation(a.service) }
            Button(M(a.afterConnect ? "models.speech.ask.later" : "models.cancel"), role: .cancel) {}
        } message: { a in
            Text(M("models.speech.ask.message", CloudStore.name(a.service)))
        }
        .sheet(item: $editing) { s in
            CloudServiceSheet(editing: s) { editing = nil }.buttonStyle(.automatic)
        }
        .onReceive(NotificationCenter.default.publisher(for: CloudServicesSection.addRequest)) { _ in adding = true }
        // tests: `dictation settings-scroll cloud_sheet` (what opened cloud polish's sheet before)
        .onReceive(NotificationCenter.default.publisher(for: DictationPane.scrollRequest)) { n in
            if n.object as? String == "cloud_sheet" { adding = true }
        }
        .onAppear {
            CloudStore.refreshStale()
            if let id = ProcessInfo.processInfo.environment["BLURT_TEST_CLOUD_SHEET"], let s = setup.service(id) { editing = s }
            // tests: BLURT_TEST_CLOUD_ASK=<service id> asks Use for Dictation's question
            if let id = ProcessInfo.processInfo.environment["BLURT_TEST_CLOUD_ASK"], let s = setup.service(id) {
                asking = Ask(service: s, afterConnect: true)
            }
        }
    }

    /// What uses it first ("Used for Polish, Translation" / "Not in use"), then where it is and whether Blurt tested it.
    func detail(_ s: CloudService) -> (String, Bool) {
        guard CloudStore.hasKey(s) else { return (M("models.service.no_key"), true) }
        let uses = CloudServiceUse.uses(serviceID: s.id, preset: s.preset,
                                        // ⌥C asks a model only with its second reading on: off, no picture goes anywhere
                                        routes: Dictionary(uniqueKeysWithValues: CloudJob.allCases.filter { $0 != .vision || ScreenTextRefine.on }
                                            .map { ($0, CloudStore.route($0)) }),
                                        recognizer: d.asr?.selected)
        let hears = Self.hearing(s)
        let names = hears + uses.filter { $0 != .dictation }.map(Self.name)
        var parts = [names.isEmpty ? M("models.service.unused")
                     : M("models.service.uses", CloudServiceUse.list(names, chinese: Loc.isChinese))]
        if s.info.custom { parts.append(s.host) }
        else if s.info.regional, let r = s.region ?? s.endpoint?.region { parts.append(CloudText.region(r)) }
        if !s.baseURL.isEmpty && !s.info.custom { parts.append(s.host) }
        // its Use for Dictation button says it, or dictation is on it already
        if s.info.speech && !offersDictation(s) && hears.isEmpty { parts.append(M("models.service.speech")) }
        if !CloudText.curated(s) { parts.append(M("models.untested")) }
        return (parts.joined(separator: " · "), false)
    }

    /// The speech jobs on it, by their rows: all of them are one, Speech recognition.
    static func hearing(_ s: CloudService) -> [String] {
        let on: (String?) -> Bool = { CloudServiceUse.recognizes(serviceID: s.id, preset: s.preset, recognizer: $0) }
        let state = SpeechModel.shared.state
        let jobs = [(on(DictationModels.shared.asr?.selected), name(.dictation))]
            + ASRPurpose.allCases.map { (on(state?.selected[$0.rawValue] ?? nil), $0.title) }
        return jobs.allSatisfy(\.0) ? [Loc.string("speech.purpose.recognition", table: "Speech")] : jobs.filter(\.0).map(\.1)
    }

    /// A use's name: its row's title on this page.
    static func name(_ u: CloudServiceUse.Use) -> String {
        let id: String
        switch u {
        case .dictation: id = "speech.dictation"
        case .job(let j): id = j.rowID
        }
        return SettingsCatalog.entry(id).map(SettingsCatalog.title) ?? id
    }

    /// The row offers Use for Dictation (CloudServiceUse.offersDictation, with its key in).
    func offersDictation(_ s: CloudService) -> Bool {
        CloudStore.hasKey(s) && CloudServiceUse.offersDictation(preset: s.preset, recognizer: d.asr?.selected,
                                                                 localOnly: Config.shared["privacy.local_asr"] as? Bool ?? false)
    }

    /// Add Cloud Model closed: a service it connected that recognises speech asks once whether dictation should use it.
    func offerAfterConnect() {
        guard let s = CloudStore.connected.first(where: { !before.contains($0.id) }), offersDictation(s) else { return }
        // nothing on this Mac hears: CloudSpeechAsk asks, for every job
        guard d.asr?.ready != false else { return }
        asking = Ask(service: s, afterConnect: true)
    }

    /// Dictation on the service's recogniser — only from the question's Use It (the recording leaves the Mac).
    static func useForDictation(_ s: CloudService) {
        guard let id = CloudServiceUse.recognizer(preset: s.preset), let c = DictationChoice(rawValue: id) else { return }
        emit(["event": "cloud_service", "action": "use_dictation", "preset": s.preset])
        let go = { DictationChoiceAction.use(c, now: .read()) }
        // a key just added: its recogniser joins the list once the list is read again
        if DictationModels.shared.asr?.models.contains(where: { $0.id == id }) == true { go() }
        else { Dictation.shared.refreshSpeechModels(then: { MainActor.assumeIsolated { go() } }) }
    }

    func serviceLine(_ s: CloudService) -> some View {
        let (text, warn) = detail(s)
        // a settings row, as the add row under it (Raycast's providers: name, one status line, Edit…): no glyph — the
        // same cloud on every row said nothing, and one box never mixes rows with and without one
        return SettingsLine(flashID: "speech_service_" + s.id) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(CloudStore.name(s)).font(.system(size: SettingsMetrics.titleSize))
                            .gridProbe(.text, CloudStore.name(s))
                    }
                    Text(text).font(.system(size: SettingsMetrics.detailSize))
                        .foregroundStyle(warn ? AnyShapeStyle(Color.brandAttnInk) : AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if offersDictation(s) {
                        Button(M("models.service.use_dictation")) { asking = Ask(service: s, afterConnect: false) }
                            .buttonStyle(SettingsOutlinedButtonStyle())
                    }
                    Button(M("models.service.edit")) { editing = s }
                        .buttonStyle(SettingsOutlinedButtonStyle())
                }
                .gridProbe(.trailing, CloudStore.name(s))
            }
        }
    }

    /// The box's last row: what a key is for while nothing is connected ("No cloud services yet"), else what more can
    /// be added — and Add Cloud Model…, the one button at rest. Set Up with Agent… (the user's own agent does it,
    /// agent-setup.md §4) is the rarer way in: the row's ⋯ on hover and its context menu.
    func addLine(empty: Bool) -> some View {
        SettingsLine(flashID: "speech_service_add") {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(M(empty ? "models.services.none.title" : "models.services.more.title"))
                        .font(.system(size: SettingsMetrics.titleSize))
                        .gridProbe(.text, "add service")
                    Text(M(empty ? "models.services.none.detail" : "models.services.more.detail"))
                        .font(.system(size: SettingsMetrics.detailSize)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    RowMenu(label: M("models.services.menu"), visible: hoveringAdd) { addItems }
                    if empty && primary {
                        Button(M("models.services.add")) { adding = true }.buttonStyle(.brand)
                    } else {
                        Button(M("models.services.add")) { adding = true }.buttonStyle(SettingsOutlinedButtonStyle())
                    }
                }
                .gridProbe(.trailing, "add service")
            }
            .contentShape(Rectangle())
            .onHover { hoveringAdd = $0 }
            .contextMenu { addItems }
        }
        .sheet(isPresented: $agent) { AgentSetupSheet { agent = false }.buttonStyle(.automatic) }
    }

    @ViewBuilder var addItems: some View {
        Button(M("models.services.add")) { adding = true }
        Button(M("models.agent.button")) { agent = true }
    }
}

// MARK: - the job rows (Polish, Translate, Copy Text from Screen)

extension CloudJob {
    /// its row on Settings → Models
    var rowID: String {
        switch self {
        case .polish: return "speech.polish"
        case .translate: return "speech.translate"
        case .vision: return "speech.vision"
        }
    }
    var symbol: String {
        switch self {
        case .polish: return "wand.and.stars"
        case .translate: return "character.bubble"
        case .vision: return "text.viewfinder"
        }
    }
}

/// Re-draws its content when CloudStore changes: a row whose line says where a job goes.
struct CloudObserving<Content: View>: View {
    @ObservedObject var ui = CloudModelsUI.shared
    @ObservedObject var d = DictationModels.shared
    @ViewBuilder var content: () -> Content
    var body: some View {
        _ = ui.tick
        return content()
    }
}

/// A job row's control (Settings → Models): Switch while the job is on a model Blurt didn't measure, the pop-up, and the
/// sheets they open.
struct JobModelControl: View {
    let job: CloudJob
    /// the model library (Get More Models…)
    var library: () -> Void
    @ObservedObject var ui = CloudModelsUI.shared
    @ObservedObject var d = DictationModels.shared
    /// the add window, for this job: on the service recommended, or any
    @State private var adding: Adding?

    struct Adding: Identifiable { var preset: String?; var id: String { preset ?? "" } }

    private static let add = "add", auto = "auto", more = "more", unset = "unset", download = "download"

    var body: some View {
        _ = ui.tick
        return HStack(spacing: 8) {
            if let r = CloudStore.recommendation(job) {
                Button(M("models.job.switch")) { use(r.option, on: r.service) }
                    .help(M("models.job.recommend", r.option.name))
            }
            if job != .vision, d.polish == nil, CloudStore.setup.services.isEmpty {
                BrandSpinnerView(size: 12)
            } else {
                ModelMenuPopup(label: SettingsCatalog.entry(job.rowID).map(SettingsCatalog.title) ?? "", items: items,
                               current: current, ticked: automatic ? Self.auto : nil) { pick($0) }
            }
        }
        .sheet(item: $adding) { a in
            CloudServiceSheet(editing: nil, preset: a.preset, use: .text(job), saved: {
                if job == .vision { ScreenTextRefine.modeChanged() }
            }) { adding = nil }
            .buttonStyle(.automatic)
        }
    }

    /// Nothing picked: a measured model of a connected service, else this Mac's.
    var automatic: Bool {
        guard CloudStore.setup.choice(job) == .auto else { return false }
        if job == .polish, case .local = CloudStore.route(job) { return d.polishAuto }
        return true
    }

    /// The pop-up's value now: where the job runs (Auto shows the option it took) — always one of its items: a job on
    /// this Mac with no model here yet is "Not Set" (never the raw "local:" in the button).
    var current: String {
        switch CloudStore.route(job) {
        case .local:
            let v = "local:" + (job == .polish ? d.polish?.selected ?? "" : "")
            return localItems.contains { $0.value == v } ? v : Self.unset
        case .cloud(let s, let m): return "cloud:\(s)\t\(m)"
        }
    }

    /// This Mac's models for the job (polish and translate: the polish models downloaded; Copy Text from Screen: its OCR).
    var localItems: [ModelMenuPopup.Item] {
        switch job {
        case .polish:
            guard d.polish?.supported == true else { return [] }
            return (d.polish?.models ?? []).filter(\.installed).map { .init(value: "local:" + $0.id, title: $0.name) }
        case .translate:
            return CloudText.localModel(.translate).map { [.init(value: "local:", title: $0)] } ?? []
        case .vision:
            return [.init(value: "local:", title: "PaddleOCR-VL")]
        }
    }

    /// The polish model this Mac would download for the job (the recommended one), while none is here.
    var downloadable: PolishModel? {
        guard job != .vision, localItems.isEmpty, let p = d.recommendedPolish, !p.installed else { return nil }
        return p
    }

    var items: [ModelMenuPopup.Item] {
        var out: [ModelMenuPopup.Item] = []
        // nothing to run on yet: the button says so, the items under it say how to get something
        if current == Self.unset { out.append(.init(value: Self.unset, title: M("models.job.unset"))) }
        // this Mac: its models, or the one to download
        var local = localItems
        if let p = downloadable {
            local = [.init(value: Self.download, title: p.found.map { Loc.t("speech.copy.one", table: "Speech", p.name, $0.source) } ?? M("models.job.download", p.name),
                           note: p.found == nil ? modelSize(p.sizeMB) : "")]
        }
        if !local.isEmpty { out.append(.header(M("models.job.this_mac"))); out += local }
        // the connected services' models: the measured ones, then those the user added
        let connected = CloudStore.connected
        out.append(.header(M("models.section.services")))
        for o in CuratedModels.list.options(job) {
            guard let s = connected.first(where: o.runs(on:)) else { continue }
            out.append(.init(value: "cloud:\(s.id)\t\(o.model)", title: o.name, note: [CloudStore.name(s), CloudText.note(o)].compactMap { $0 }.joined(separator: " · ")))
        }
        for s in connected {
            var own = s.added(CuratedJob(job)).filter { CuratedModels.list.option(job, on: s, model: $0) == nil }
            // the one in use from before the added ones were kept
            if case .cloud(let id, let m) = CloudStore.route(job), id == s.id, CuratedModels.list.option(job, on: s, model: m) == nil, !own.contains(m) { own.append(m) }
            out += own.map { .init(value: "cloud:\(s.id)\t\($0)", title: $0, note: CloudStore.name(s) + " · " + M("models.untested")) }
        }
        out.append(.init(value: Self.add, title: M("models.services.add"), note: M("models.services.add.hint.text")))
        out.append(.divider)
        if job == .polish && d.polish?.supported == true { out.append(.init(value: Self.more, title: M("models.job.more"))) }
        out.append(.init(value: Self.auto, title: Loc.string("speech.auto.check", table: "Speech")))
        return out
    }

    func pick(_ v: String) {
        switch v {
        case Self.add: adding = Adding()
        case Self.auto:
            set(.auto)
            if job == .polish { d.unpinPolish() }
        case Self.more: library()
        case Self.unset: break
        case Self.download:
            // the recommended polish model, used once it is in (the download manager; Speech's row shows its bar)
            if let p = downloadable { d.install(p) }
        default:
            if v.hasPrefix("local:") {
                set(.local)
                let id = String(v.dropFirst("local:".count))
                if job == .polish, let x = d.polish?.models.first(where: { $0.id == id }) { d.choose(x) }
            } else if v.hasPrefix("cloud:") {
                let parts = v.dropFirst("cloud:".count).split(separator: "\t", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { return }
                // a curated model is kept as the service alone: a better one in the list reaches the user
                let svc = CloudStore.setup.service(parts[0])
                let curated = svc.flatMap { CuratedModels.list.option(job, on: $0, model: parts[1]) } != nil
                set(.cloud(service: parts[0], model: curated ? "" : parts[1]))
            }
        }
    }

    /// Switch: the recommended model on its connected service, or its key first.
    func use(_ o: CuratedOption, on s: CloudService?) {
        if let s = s { set(.cloud(service: s.id, model: "")) } else { adding = Adding(preset: o.service) }
        emit(["event": "cloud_job", "action": "switch", "job": job.rawValue, "to": o.service + ":" + o.model])
    }

    func set(_ c: CloudJobChoice) {
        CloudStore.setChoice(c, for: job)
        Dictation.shared.apply()
        if job == .vision { ScreenTextRefine.modeChanged() }
        ui.bump()
    }
}

/// A feature page's Change… for a job (its row: "Uses DeepSeek V4.1 Flash · cloud", CloudText.uses): opens Settings → Models
/// at the job's row.
struct JobChangeButton: View {
    let job: CloudJob
    var body: some View {
        Button(M("models.uses.change")) { AppEnvironment.settings?.show(pane: "speech/\(job.rowID)") }
    }
}

// MARK: - a pop-up with headings

/// The jobs' pop-up: values with section headings (This Mac, each service) and a muted note after a title (the
/// measured line). A pull-down whose title is the chosen item's plain title, so a note never shows in the button.
struct ModelMenuPopup: NSViewRepresentable {
    struct Item {
        var value: String?
        var title: String
        var note: String?
        var isHeader = false
        var isDivider = false
        init(value: String, title: String, note: String? = nil) { self.value = value; self.title = title; self.note = note }
        private init(header: String) { value = nil; title = header; isHeader = true }
        private init(divider: Bool) { value = nil; title = ""; isDivider = true }
        static func header(_ t: String) -> Item { Item(header: t) }
        static var divider: Item { Item(divider: true) }
    }

    var label: String
    var items: [Item]
    var current: String
    /// the item with the tick, when it isn't the one the button names (Choose Automatically: the button says the model it took)
    var ticked: String? = nil
    var width: CGFloat = SettingsMetrics.controlWidth
    var pick: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let b = OutlinedPopUpButton(frame: .zero, pullsDown: true)
        let cell = DownChevronPopUpCell(textCell: "", pullsDown: true)
        cell.arrowPosition = .noArrow
        b.cell = cell
        b.isBordered = false
        let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) ?? NSImage())
        chevron.contentTintColor = .secondaryLabelColor
        chevron.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(chevron)
        NSLayoutConstraint.activate([chevron.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -DownChevronPopUpCell.inset),
                                     chevron.centerYAnchor.constraint(equalTo: b.centerYAnchor)])
        b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return b
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView b: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: width, height: OutlinedPopUpButton.height)
    }

    func updateNSView(_ b: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let menu = NSMenu()
        menu.autoenablesItems = false
        // the pull-down's own title: the chosen item, plainly
        let chosen = items.first { $0.value == current }
        // a value with no item of its own: a kept cloud model by its id; this Mac with no model in yet ("local:", or a
        // model since removed) says Not set, never the raw value
        let title = chosen.map { $0.title }
            ?? (current.hasPrefix("local:") ? M("models.uses.none") : current.split(separator: "\t").last.map(String.init) ?? "")
        menu.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        for (i, it) in items.enumerated() {
            if it.isDivider { menu.addItem(.separator()); continue }
            let m = NSMenuItem(title: it.title, action: #selector(Coordinator.picked(_:)), keyEquivalent: "")
            m.target = context.coordinator
            m.tag = i
            if it.isHeader {
                m.isEnabled = false
                m.attributedTitle = NSAttributedString(string: it.title, attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
                    .foregroundColor: NSColor.secondaryLabelColor])
            } else {
                m.state = it.value == (ticked ?? current) ? .on : .off
                m.indentationLevel = 0
                if let n = it.note {
                    let a = NSMutableAttributedString(string: it.title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
                    a.append(NSAttributedString(string: "   " + n, attributes: [
                        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor]))
                    m.attributedTitle = a
                }
            }
            menu.addItem(m)
        }
        b.menu = menu
        b.isEnabled = context.environment.isEnabled
        b.setAccessibilityLabel(label)
        b.setAccessibilityValueDescription(title)
    }

    final class Coordinator: NSObject {
        var parent: ModelMenuPopup?
        @MainActor @objc func picked(_ m: NSMenuItem) {
            guard let p = parent, p.items.indices.contains(m.tag), let v = p.items[m.tag].value, v != p.ticked ?? p.current else { return }
            DispatchQueue.main.async { p.pick(v) }
        }
    }
}
